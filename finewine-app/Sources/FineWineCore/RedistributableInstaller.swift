import Foundation

/// Microsoft runtime redistributable packages that FineWine can download and install into a prefix.
public enum RedistributablePackage: String, CaseIterable, Identifiable, Sendable {
    case vcRedistX64 = "vc_redist_x64"
    case vcRedistX86 = "vc_redist_x86"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vcRedistX64: return tr("redist.vcredist_x64")
        case .vcRedistX86: return tr("redist.vcredist_x86")
        }
    }

    public var shortName: String {
        switch self {
        case .vcRedistX64: return tr("redist.vcredist_x64_short")
        case .vcRedistX86: return tr("redist.vcredist_x86_short")
        }
    }

    public var fileName: String {
        switch self {
        case .vcRedistX64: return "vc_redist.x64.exe"
        case .vcRedistX86: return "vc_redist.x86.exe"
        }
    }

    public var downloadURL: URL {
        switch self {
        case .vcRedistX64: return URL(string: "https://aka.ms/vs/17/release/vc_redist.x64.exe")!
        case .vcRedistX86: return URL(string: "https://aka.ms/vs/17/release/vc_redist.x86.exe")!
        }
    }

    /// Arguments for a silent, unattended WiX Burn installation with no simulated reboot.
    public var silentArguments: [String] { ["/install", "/quiet", "/norestart"] }

    /// Arguments for repairing/reinstalling an already-registered WiX Burn package.
    public var repairArguments: [String] { ["/repair", "/quiet", "/norestart"] }

    /// Arguments for a passive (progress-only) WiX Burn installation with no simulated reboot.
    public var passiveArguments: [String] { ["/install", "/passive", "/norestart"] }

    /// Exit codes that mean the redistributable is installed (0 = ok, 3010 = reboot requested,
    /// 1638 = same or newer version already installed).
    public static let acceptableExitCodes: Set<Int32> = [0, 3010, 1638]

    /// Visual C++ 2015–2022 DLLs that should prefer the installed Microsoft copy (`native,builtin`)
    /// so version checks (such as Unreal Engine's `vcruntime140_1.dll` check) see Microsoft's
    /// version info, while keeping core `msvcp140`/`vcruntime140` on Wine's ARM64EC builtins.
    public var dllOverrideNames: [String] {
        ["vcruntime140_1"]
    }

    /// Core VC++ DLLs where Wine's ARM64EC built-in copies should be kept in `system32`.
    public var builtinRetainedDLLNames: [String] {
        [
            "concrt140",
            "msvcp140",
            "msvcp140_1",
            "msvcp140_2",
            "msvcp140_atomic_wait",
            "msvcp140_codecvt_ids",
            "vcomp140",
            "vcruntime140",
        ]
    }

    /// Registry keys under `HKLM` (`system.reg`) where the Visual C++ installer records `Installed = 1`.
    var registryMarkerKeys: [String] {
        switch self {
        case .vcRedistX64:
            return [
                #"Software\Microsoft\VisualStudio\14.0\VC\Runtimes\X64"#,
                #"Software\Wow6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\X64"#,
            ]
        case .vcRedistX86:
            return [
                #"Software\Wow6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x86"#,
                #"Software\Microsoft\VisualStudio\14.0\VC\Runtimes\x86"#,
            ]
        }
    }
}

/// Downloads, validates, and tracks Windows runtime redistributables for FineWine prefixes.
public struct RedistributableInstaller: Sendable {
    /// Environment variable that disables FineWine runtime patch 0014's do-nothing stand-in
    /// (`dpnsvr.exe`) for 32-bit redistributable installers, so the real installer runs.
    public static let noStandInVariable = "FINEWINE_NO_REDIST_STANDIN"

    private static let providedRedistPrefixes = [
        "vc_redist", "vcredist", "dxsetup", "dxwebsetup", "directx_", "ue4prereqsetup", "ueprereqsetup"
    ]

    private static let vcRedistPrefixes = ["vc_redist", "vcredist"]

    public var download: @Sendable (URL, URL) throws -> Void

    public init(download: @escaping @Sendable (URL, URL) throws -> Void = RedistributableInstaller.systemDownload) {
        self.download = download
    }

    /// True when `url` is a Windows runtime setup executable that FineWine's runtime patch 0014
    /// would normally replace with a do-nothing stand-in unless `FINEWINE_NO_REDIST_STANDIN=1` is set.
    public static func isProvidedRedistributable(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        guard name.hasSuffix(".exe") else { return false }
        return providedRedistPrefixes.contains { name.hasPrefix($0) }
    }

    /// True when `url` is a Microsoft Visual C++ Redistributable setup executable (`vc_redist*.exe`, `vcredist*.exe`).
    public static func isVCRedist(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        guard name.hasSuffix(".exe") else { return false }
        return vcRedistPrefixes.contains { name.hasPrefix($0) }
    }

    /// True when the file exists and starts with the Windows PE `MZ` header.
    public static func isValidExecutable(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 64), header.count >= 64 else { return false }
        return header[0] == 0x4D && header[1] == 0x5A
    }

    /// Returns a cached copy of `package`'s installer in `cacheDirectory`, downloading it if missing
    /// or if `forceRefresh` is true.
    public func ensureDownloaded(_ package: RedistributablePackage,
                                 cacheDirectory: URL,
                                 forceRefresh: Bool = false) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let target = cacheDirectory.appendingPathComponent(package.fileName)
        if !forceRefresh, Self.isValidExecutable(target) {
            return target
        }

        let staging = cacheDirectory.appendingPathComponent(package.fileName + ".part")
        try? fm.removeItem(at: staging)
        try download(package.downloadURL, staging)

        guard Self.isValidExecutable(staging) else {
            try? fm.removeItem(at: staging)
            throw FineWineError(tr("error.redist_invalid_download", package.displayName))
        }

        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: target)
        }
        return target
    }

    /// Adds `native,builtin` DLL overrides for `package`'s runtime libraries without overwriting
    /// any overrides the user already configured.
    public static func mergedDLLOverrides(_ existing: [DLLOverride],
                                          for package: RedistributablePackage) -> [DLLOverride] {
        var result = existing
        var known = Set(existing.map { DLLOverride.normalizedName($0.name) })
        for name in package.dllOverrideNames {
            let normalized = DLLOverride.normalizedName(name)
            guard !known.contains(normalized) else { continue }
            result.append(DLLOverride(name: normalized, order: .nativeThenBuiltin))
            known.insert(normalized)
        }
        return result
    }

    /// True when `prefix`'s `system.reg` records that `package` is installed.
    public static func isInstalled(_ package: RedistributablePackage, in prefix: Prefix) -> Bool {
        let regURL = prefix.directory.appendingPathComponent("system.reg")
        guard let reader = try? WineRegistryReader(contentsOf: regURL) else { return false }
        return package.registryMarkerKeys.contains { key in
            reader.dword(key: key, name: "Installed") == 1
        }
    }

    /// Downloads a file over HTTPS to `destination` using `URLSession`.
    @Sendable
    public static func systemDownload(from remote: URL, to destination: URL) throws {
        let semaphore = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable {
            var error: Error?
            var response: URLResponse?
            var tempURL: URL?
        }
        let box = Box()
        let task = URLSession.shared.downloadTask(with: remote) { tempURL, response, error in
            box.tempURL = tempURL
            box.response = response
            box.error = error
            semaphore.signal()
        }
        task.resume()
        semaphore.wait()

        if let error = box.error { throw error }
        if let http = box.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw FineWineError(tr("error.redist_download_http", http.statusCode))
        }
        guard let tempURL = box.tempURL else {
            throw FineWineError(tr("error.redist_download_empty"))
        }
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        try fm.moveItem(at: tempURL, to: destination)
    }
}
