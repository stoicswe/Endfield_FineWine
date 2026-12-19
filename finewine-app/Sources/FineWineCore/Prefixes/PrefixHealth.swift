import Foundation

/// What can be told about a prefix's state from its folder alone, without starting Wine: the
/// things that make programs fail to start, or that are known to make one fail, put in words
/// for a bug report (`LogCollector`'s `summary.txt`). It only reads; nothing is repaired.
public struct PrefixHealth {
    public enum Severity: String, Sendable {
        /// Programs cannot start until it is dealt with.
        case problem
        /// Not wrong in itself, but known to go with a failure.
        case notice
    }

    public enum Kind: String, CaseIterable, Sendable {
        case notInitialized, missingDriveC, driveCLink, microsoftVisualCpp, lowDiskSpace
    }

    public struct Finding: Equatable, Sendable {
        public var kind: Kind
        public var severity: Severity
        public var detail: String
    }

    /// The free space on the volume that holds a folder, or nil when it cannot be read.
    public var freeBytes: (URL) -> Int64?

    public init(freeBytes: @escaping (URL) -> Int64? = PrefixHealth.volumeFreeBytes) {
        self.freeBytes = freeBytes
    }

    public static func volumeFreeBytes(_ url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    /// Wine writes this text at offset 0x40 of every DLL it puts in a prefix (the DOS stub of
    /// its placeholder files), so a DLL in system32 without it was copied there by an installer.
    static let wineDLLMarkers = ["Wine builtin DLL", "Wine placeholder DLL"]
    static let wineDLLMarkerOffset = 0x40

    /// The runtime patch that fixed the crash with Microsoft's Visual C++ libraries (doc 61).
    static let visualCppFixPatch = 155

    /// The newest runtime patch `runtime` was built with, from its `source` ("FineWine 1fce10b,
    /// runtime patches to 0145"); nil when that is not recorded or does not read.
    static func newestPatch(of runtime: WineRuntime) -> Int? {
        guard let source = runtime.manifest.source,
              let range = source.range(of: "runtime patches to ") else { return nil }
        let digits = source[range.upperBound...].prefix { $0.isASCII && $0.isNumber }
        return digits.count == 4 ? Int(digits) : nil
    }

    /// `runtime` is the one the prefix runs on, when there is one: it tells whether Microsoft's
    /// Visual C++ libraries are still a problem.
    public func check(_ prefix: Prefix, runtime: WineRuntime? = nil) -> [Finding] {
        var findings: [Finding] = []
        let fm = FileManager.default
        if !prefix.isInitialized {
            findings.append(Finding(kind: .notInitialized, severity: .problem,
                                    detail: "Wine has not set the prefix up: no system.reg or .update-timestamp."))
        }
        var isFolder: ObjCBool = false
        if !fm.fileExists(atPath: prefix.driveC.path, isDirectory: &isFolder) || !isFolder.boolValue {
            findings.append(Finding(kind: .missingDriveC, severity: .problem, detail: "drive_c is missing."))
        } else if let problem = driveCLinkProblem(prefix) {
            findings.append(Finding(kind: .driveCLink, severity: .problem, detail: problem))
        }
        // Doc 61 (issue 167): with these in system32, the Steam bridge's steam.exe and Wine's
        // own ARM64EC modules stopped with exit code 5 on a runtime without patch 0155.
        let microsoft = microsoftVisualCppLibraries(in: prefix)
        let patch = runtime.flatMap(Self.newestPatch(of:))
        if !microsoft.isEmpty, (patch ?? 0) < Self.visualCppFixPatch {
            let which = patch.map { "this runtime's patches end at \(String(format: "%04d", $0))" }
                ?? "whether this runtime has it is not recorded"
            findings.append(Finding(kind: .microsoftVisualCpp, severity: .notice,
                                    detail: "Microsoft's Visual C++ libraries are in system32 (\(microsoft.joined(separator: ", "))); "
                                        + "runtimes without patch 0155 crash in steam.exe with exit code 5 then (\(which))."))
        }
        if let free = freeBytes(prefix.directory), free < PrefixStore.minimumFreeBytes {
            findings.append(Finding(kind: .lowDiskSpace, severity: .problem,
                                    detail: "\(free / 1_000_000) MB free on the prefix's volume, under \(PrefixStore.minimumFreeBytes / 1_000_000) MB."))
        }
        return findings
    }

    /// Wine reaches drive C through `dosdevices/c:`, a link to `../drive_c`. A prefix copied
    /// without its links (some sync tools and zip programs drop them) loses drive C.
    func driveCLinkProblem(_ prefix: Prefix) -> String? {
        let link = prefix.directory.appendingPathComponent("dosdevices/c:")
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else {
            return "dosdevices/c: is not a link to drive_c."
        }
        let resolved = URL(fileURLWithPath: target, relativeTo: link.deletingLastPathComponent())
        guard resolved.standardizedFileURL.resolvingSymlinksInPath().path
                == prefix.driveC.standardizedFileURL.resolvingSymlinksInPath().path else {
            return "dosdevices/c: points to \(target), not to drive_c."
        }
        return nil
    }

    /// The Visual C++ libraries in system32 that are not Wine's.
    func microsoftVisualCppLibraries(in prefix: Prefix) -> [String] {
        let system32 = prefix.driveC.appendingPathComponent("windows/system32", isDirectory: true)
        return LaunchPlanner.visualCppLibraries.filter { name in
            let url = system32.appendingPathComponent(name + ".dll")
            guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
            defer { try? handle.close() }
            // Only a whole DOS header counts: a cut-off file is not taken for Microsoft's.
            guard let head = try? handle.read(upToCount: Self.wineDLLMarkerOffset + 32),
                  head.count == Self.wineDLLMarkerOffset + 32, head.starts(with: Data("MZ".utf8)) else { return false }
            let stub = head.dropFirst(Self.wineDLLMarkerOffset)
            return !Self.wineDLLMarkers.contains { stub.starts(with: Data($0.utf8)) }
        }
    }
}
