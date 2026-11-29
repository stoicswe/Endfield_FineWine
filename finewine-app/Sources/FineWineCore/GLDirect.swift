import CryptoKit
import Foundation

/// GLDirect: OpenGL 1.x on Direct3D 9, for 32-bit OpenGL games of the Quake III era (Call of
/// Duty and United Offensive among them), with DXVK's Direct3D 9 in the same process, so on
/// Metal. A per-program choice (`Program.openGLThroughDirect3D9`); see
/// docs/project-information/36-*.md, "How the app should turn it on".
///
/// The runtime has `opengl32.dll` and `gldirect.ini` in the folder its `gldirect` graphics entry
/// names. Wine takes a native `opengl32` only from beside the program, so the two files are
/// copied there while the choice is on, and taken away again when it is turned off, but only
/// while they are still what FineWine put there. What was placed is recorded in the prefix
/// (`recordName`), so that nothing of the user's or the game's is ever removed.
public enum GLDirect {
    /// The runtime's graphics entry for GLDirect (scripts/build-gldirect.sh).
    public static let runtimeKey = "gldirect"
    public static let dllName = "opengl32.dll"
    public static let configName = "gldirect.ini"
    /// The variable naming the folder GLDirect keeps its compiled effects in.
    public static let cacheVariable = "GLD_SHADER_CACHE"
    /// The record of the files placed beside programs, in the prefix.
    public static let recordName = ".finewine-gldirect.json"

    /// Whether a runtime has what the choice needs: GLDirect, and DXVK's Direct3D 9, which
    /// must draw in the same process.
    public static func runtimeOffers(_ runtime: WineRuntime) -> Bool {
        runtime.manifest.graphics[runtimeKey] != nil && runtime.direct3D9OnVulkanSpec != nil
    }

    /// The runtime's folder of GLDirect files, when the runtime has the entry.
    public static func sourceDirectory(in runtime: WineRuntime) -> URL? {
        guard let spec = runtime.manifest.graphics[runtimeKey], RuntimeManifest.isInsidePath(spec.dllPath) else { return nil }
        return runtime.root.appendingPathComponent(spec.dllPath, isDirectory: true)
    }

    /// Whether, and how, the choice is offered for an executable.
    public enum Offer: Equatable, Sendable {
        /// The runtime lacks GLDirect or DXVK's Direct3D 9.
        case runtimeLacksIt
        /// Not a 32-bit x86 executable (or not one at all): GLDirect is 32-bit code.
        case not32Bit
        /// A 32-bit program that imports `opengl32.dll`.
        case importsOpenGL
        /// A 32-bit program that does not import OpenGL; it may load it while it runs.
        case mayLoadOpenGL

        public var isOffered: Bool { self == .importsOpenGL || self == .mayLoadOpenGL }
    }

    public static func offer(forExecutableAt exe: URL?, runtime: WineRuntime?) -> Offer {
        guard let runtime, runtimeOffers(runtime) else { return .runtimeLacksIt }
        guard let exe, WindowsExecutable.is32BitProgram(exe) else { return .not32Bit }
        return PEImports.importedDLLs(at: exe).contains(dllName) ? .importsOpenGL : .mayLoadOpenGL
    }

    /// Whether the program runs with GLDirect: the choice is on and offered.
    public static func isActive(for program: Program, in prefix: Prefix, runtime: WineRuntime) -> Bool {
        guard program.openGLThroughDirect3D9 else { return false }
        return offer(forExecutableAt: WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory),
                     runtime: runtime).isOffered
    }

    // MARK: Cache

    /// Where GLDirect keeps its compiled effects for a prefix, next to DXVK's cache.
    public static func cacheDirectory(inPrefix prefix: URL) -> URL {
        prefix.appendingPathComponent(".finewine-gldirect-cache", isDirectory: true)
    }

    /// The runtime the cache was last filled with. GLDirect's effect files are named by the
    /// effect alone, not by Wine's version, so they are cleared when the runtime changes.
    static func cacheRuntimeFile(inPrefix prefix: URL) -> URL {
        prefix.appendingPathComponent(".finewine-gldirect-cache-runtime")
    }

    static func runtimeStamp(_ runtime: WineRuntime) -> String {
        [runtime.id, runtime.manifest.version, runtime.manifest.wineVersion].joined(separator: "\n")
    }

    /// Makes the cache folder ready for `runtime`: emptied when it was filled with another
    /// runtime. Returns whether something was cleared.
    @discardableResult
    public static func prepareCache(inPrefix prefix: URL, runtime: WineRuntime) -> Bool {
        let fm = FileManager.default
        let folder = cacheDirectory(inPrefix: prefix), stampFile = cacheRuntimeFile(inPrefix: prefix)
        let stamp = runtimeStamp(runtime)
        let recorded = try? String(contentsOf: stampFile, encoding: .utf8)
        var cleared = false
        if recorded != stamp {
            if fm.fileExists(atPath: folder.path) {
                cleared = (try? fm.removeItem(at: folder)) != nil
            }
            // Stamped only once the old effects are gone, so that a cache that could not be
            // cleared is tried again at the next start.
            if !fm.fileExists(atPath: folder.path) {
                try? stamp.write(to: stampFile, atomically: true, encoding: .utf8)
            }
        }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return cleared
    }

    // MARK: Placing the files

    /// One file FineWine put beside a program.
    public struct Placement: Codable, Equatable, Sendable {
        public var programID: UUID
        /// The file as Windows sees it, so that it is found again on any drive of the prefix.
        public var windowsPath: String
        /// SHA-256 of what was placed, hex.
        public var sha256: String
    }

    static func recordFile(inPrefix prefix: URL) -> URL { prefix.appendingPathComponent(recordName) }

    public static func placements(inPrefix prefix: URL) -> [Placement] {
        guard let data = try? Data(contentsOf: recordFile(inPrefix: prefix)) else { return [] }
        return (try? JSONDecoder().decode([Placement].self, from: data)) ?? []
    }

    static func savePlacements(_ placements: [Placement], inPrefix prefix: URL) throws {
        let file = recordFile(inPrefix: prefix)
        if placements.isEmpty {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(placements).write(to: file, options: .atomic)
    }

    static func sha256(of url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// What happened to the files of one program, for the launch log.
    public struct Outcome: Equatable, Sendable {
        public var placed: [URL] = []
        public var removed: [URL] = []
        /// Files left where they are, though FineWine would have removed them: they changed.
        public var keptChanged: [URL] = []
        public var notes: [String] {
            placed.map { "FineWine: GLDirect placed \($0.path)" }
                + removed.map { "FineWine: GLDirect removed \($0.path)" }
                + keptChanged.map { "FineWine: GLDirect left \($0.path), which was changed after it was placed" }
        }
    }

    /// Brings the GLDirect files beside `program` in line with its choice: placed when it is
    /// on and offered, removed (as far as that is safe) otherwise, and removed from a folder the
    /// program no longer starts from. Throws, and changes nothing beside the program, when an
    /// `opengl32.dll` that is not FineWine's is there already.
    @discardableResult
    public static func sync(_ program: Program, in prefix: Prefix, runtime: WineRuntime?) throws -> Outcome {
        let active = runtime.map { isActive(for: program, in: prefix, runtime: $0) } ?? false
        let wanted: [String]
        if active {
            let folder = WindowsPath.directory(program.windowsPath)
            let separator = folder.hasSuffix("\\") ? "" : "\\"
            wanted = [dllName, configName].map { folder + separator + $0 }
        } else {
            wanted = []
        }
        var outcome = Outcome()
        var records = placements(inPrefix: prefix.directory)
        // Files of this program that are not wanted any more.
        for record in records where record.programID == program.id
        && !wanted.contains(where: { same($0, record.windowsPath) }) {
            removeIfSafe(record, records: &records, prefix: prefix, runtime: runtime, outcome: &outcome)
        }
        if active, let runtime, let source = sourceDirectory(in: runtime) {
            try place(program, wanted: wanted, from: source, records: &records, prefix: prefix, outcome: &outcome)
        }
        try savePlacements(records, inPrefix: prefix.directory)
        return outcome
    }

    /// Takes away what FineWine placed for a program that is being removed from the prefix.
    @discardableResult
    public static func removeAll(for programID: UUID, in prefix: Prefix, runtime: WineRuntime?) -> Outcome {
        var outcome = Outcome()
        var records = placements(inPrefix: prefix.directory)
        for record in records where record.programID == programID {
            removeIfSafe(record, records: &records, prefix: prefix, runtime: runtime, outcome: &outcome)
        }
        try? savePlacements(records, inPrefix: prefix.directory)
        return outcome
    }

    /// Takes away what FineWine placed for every program of a prefix that is being deleted:
    /// files beside a game on another drive (a Steam library, say) would outlive the prefix.
    @discardableResult
    public static func removeAll(in prefix: Prefix, runtime: WineRuntime?) -> Outcome {
        var outcome = Outcome()
        for id in Set(placements(inPrefix: prefix.directory).map(\.programID)) {
            let one = removeAll(for: id, in: prefix, runtime: runtime)
            outcome.removed += one.removed
            outcome.keptChanged += one.keptChanged
        }
        return outcome
    }

    static func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    private static func place(_ program: Program, wanted: [String], from source: URL,
                              records: inout [Placement], prefix: Prefix, outcome: inout Outcome) throws {
        let fm = FileManager.default
        // Check first, so that nothing is copied when the start is going to be refused.
        var plan: [(windowsPath: String, source: URL, target: URL, hash: String)] = []
        for windowsPath in wanted {
            let name = WindowsPath.lastComponent(windowsPath)
            let file = source.appendingPathComponent(name)
            guard let hash = sha256(of: file),
                  let target = WindowsPath.macURL(for: windowsPath, inPrefix: prefix.directory) else {
                throw FineWineError(tr("gldirect.err_runtime_files", name))
            }
            plan.append((windowsPath, file, target, hash))
        }
        for item in plan where WindowsPath.lastComponent(item.windowsPath).lowercased() == dllName
        && fm.fileExists(atPath: item.target.path) {
            let present = sha256(of: item.target)
            let ours = present == item.hash || records.contains { same($0.windowsPath, item.windowsPath) && $0.sha256 == present }
            if !ours {
                throw FineWineError(tr("gldirect.err_foreign_dll", WindowsPath.directory(program.windowsPath)))
            }
        }
        for item in plan {
            let present = fm.fileExists(atPath: item.target.path) ? sha256(of: item.target) : nil
            let placedBefore = records.contains { same($0.windowsPath, item.windowsPath) && $0.sha256 == present }
            if present != item.hash {
                // A gldirect.ini the user changed (neither the runtime's nor one FineWine put
                // there) is theirs: it stays, and is not recorded, so it is never removed.
                if present != nil, !placedBefore { continue }
                if present != nil { try fm.removeItem(at: item.target) }
                try fm.copyItem(at: item.source, to: item.target)
                outcome.placed.append(item.target)
            }
            // The record says what is there now, for this program; an older one for the same
            // file (another runtime's copy) is brought up to date.
            for index in records.indices where same(records[index].windowsPath, item.windowsPath) {
                records[index].sha256 = item.hash
            }
            if !records.contains(where: { $0.programID == program.id && same($0.windowsPath, item.windowsPath) }) {
                records.append(Placement(programID: program.id, windowsPath: item.windowsPath, sha256: item.hash))
            }
        }
    }

    /// Removes a placed file if it is still what was placed (or the runtime's), and no other
    /// program's record still needs it; the record goes either way.
    private static func removeIfSafe(_ record: Placement, records: inout [Placement], prefix: Prefix,
                                     runtime: WineRuntime?, outcome: inout Outcome) {
        records.removeAll { $0.programID == record.programID && same($0.windowsPath, record.windowsPath) }
        // Another program in the same folder (a game's single and multiplayer executables)
        // still has the choice on: the file stays for it.
        guard !records.contains(where: { same($0.windowsPath, record.windowsPath) }) else { return }
        let fm = FileManager.default
        guard let target = WindowsPath.macURL(for: record.windowsPath, inPrefix: prefix.directory),
              fm.fileExists(atPath: target.path) else { return }
        let present = sha256(of: target)
        let runtimeHash = runtime.flatMap(sourceDirectory(in:))
            .flatMap { sha256(of: $0.appendingPathComponent(WindowsPath.lastComponent(record.windowsPath))) }
        if present == record.sha256 || (present != nil && present == runtimeHash) {
            if (try? fm.removeItem(at: target)) != nil { outcome.removed.append(target) }
        } else {
            outcome.keptChanged.append(target)
        }
    }
}
