import Foundation

/// Gathers what is useful for looking into a problem with a prefix into one zip file, so that
/// it can be attached to a bug report.
///
/// What goes in:
/// - `summary.txt`: the versions of FineWine, macOS and the runtime, the Mac's model, the
///   prefix's programs, what `PrefixHealth` finds wrong with the prefix, and the list of files
///   that follow.
/// - `prefix-settings.json`: the prefix's `finewine.json`.
/// - `finewine/`: FineWine's logs of the most recent launches (Wine's and the graphics layers'
///   output), and the Steam tool's log for a prefix Steam made. With Debug logging on
///   (`PrefixSettings.debugLogging`), the layers' own logs of the last launches, in
///   `finewine/<timestamp> <name> debug/`. Other `.log` files in the prefix's log folder (a
///   layer's log the user's own variables put there) are in `finewine/layers/`.
/// - `macos-unified.log`: with Debug logging on, the lines of macOS' unified log from the
///   prefix's processes that are errors or come from Metal and the GPU, and the GPU driver's
///   own, over the time of the last launch. macOS hides some details as `<private>`.
/// - `programs/`: the logs the Windows programs wrote themselves, found in the prefix's
///   `AppData` folders and beside its programs. A launcher or a game that catches its own
///   crashes writes them here and nothing reaches Wine.
/// - `crash-reports/`: macOS' reports of crashed Wine processes.
/// - `hang-snapshots/`: the newest hang snapshots (`HangSnapshot`) and their macOS samples.
///
/// What stays out: anything that is not text (crash dumps hold a program's memory), browser
/// storage of embedded web views (it has sign-in data, in files named `.log`), files older
/// than `maximumAge`, and all but the end of a long file. The user's account name in paths is
/// replaced, since the result is meant for a public page. What a game writes into its own logs
/// (an account id, for one) is not known here and stays; the app says so beside the button.
public struct LogCollector {
    public var paths: FineWinePaths
    /// The user's account name, replaced in `/Users/<name>` and `\users\<name>`.
    public var userName: String
    /// `~/Library/Logs/DiagnosticReports`, or nil to leave crash reports out.
    public var diagnosticReports: URL?
    public var now: Date

    /// How many of FineWine's own launch logs are taken, newest first.
    public var launchLogLimit = 8
    /// How many other `.log` files in the prefix's log folder are taken, newest first.
    public var layerLogLimit = 10
    /// How many launches' Debug logging folders are taken, newest first, and how many files
    /// of each.
    public var debugFolderLimit = 4
    public var debugFolderFileLimit = 60
    /// Of those files, how many may be shaders KosmicKrisp could not compile (`.metal`): the
    /// layers' logs are taken first, so dozens of failed shaders cannot push them out.
    public var debugFolderShaderLimit = 20
    /// The most that is kept of a shader KosmicKrisp could not compile: its start.
    public var maximumShaderSize = 256 * 1024
    /// Whether macOS' unified log is read (with Debug logging on). Off in tests.
    public var unifiedLog = true
    /// How long reading the unified log may take before it is given up.
    public var unifiedLogTimeout: TimeInterval = 120
    /// How many logs of the programs are taken, newest first.
    public var programLogLimit = 40
    /// How many crash reports are taken, newest first.
    public var crashReportLimit = 10
    /// How many hang snapshots go in (each with its macOS sample).
    public var hangSnapshotLimit = 2
    /// Files changed longer ago than this are left out (launch logs excepted).
    public var maximumAge: TimeInterval = 14 * 24 * 3600
    /// The most that is kept of one file: its end, and for a launch log also its start.
    public var maximumFileSize = 32 * 1024 * 1024
    /// The checks whose findings `summary.txt` lists.
    public var health = PrefixHealth()

    public init(paths: FineWinePaths, userName: String = NSUserName(),
                diagnosticReports: URL? = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true),
                now: Date = Date()) {
        self.paths = paths
        self.userName = userName
        self.diagnosticReports = diagnosticReports
        self.now = now
    }

    /// One file that goes into the collection.
    public struct Item: Equatable {
        public var source: URL
        /// Where it goes inside the collection, e.g. `programs/AppData/Roaming/X/launcher.log`.
        public var path: String
    }

    // MARK: What is collected

    /// Folders whose `.log` files are a browser's storage, not logs.
    static let skippedFolders: Set<String> = [
        "cache", "code cache", "gpucache", "dawncache", "local storage", "session storage",
        "indexeddb", "leveldb", "service worker", "blob_storage", "fedata", "webcache", "cef_cache",
        "shadercache", "crashpad",
    ]
    /// Log files that do not end in `.log`: Unity's older player log.
    static let extraNames: Set<String> = ["output_log.txt", "output_log_prev.txt"]

    static func isLogName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".log") || extraNames.contains(lower)
    }

    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// The name FineWine gives a launch's log (`PrefixService.logFile`):
    /// `yyyy-MM-dd HH.mm.ss <name>.log`.
    static let launchLogPattern = #"^\d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.\d{2} .+\.log$"#

    static func isLaunchLogName(_ name: String) -> Bool {
        name.range(of: launchLogPattern, options: .regularExpression) != nil
    }

    /// The prefix's folder of FineWine's logs.
    func logFolder(for prefix: Prefix) -> URL {
        paths.logs.appendingPathComponent(prefix.directory.lastPathComponent, isDirectory: true)
    }

    private func size(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private func isRegularFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    /// Every launch log of the prefix, newest first, however short.
    private func allLaunchLogs(for prefix: Prefix) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: logFolder(for: prefix),
                                                                  includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return files.filter { Self.isLaunchLogName($0.lastPathComponent) && isRegularFile($0) }
            .sorted { modified($0) > modified($1) }
    }

    /// FineWine's logs of the prefix's launches, newest first.
    public func launchLogs(for prefix: Prefix) -> [URL] {
        // A log of a few bytes is a tool that ran and said nothing. "Shut down" is left out
        // however long it is: with Debug logging on Wine writes which DLLs it loads there too,
        // and it would take the places of the game's logs.
        Array(allLaunchLogs(for: prefix)
            .filter { size($0) >= 256 && Self.launchName(of: $0) != Self.shutDownName }
            .prefix(launchLogLimit))
    }

    /// The name of `PrefixService.shutDown`'s log.
    static let shutDownName = "Shut down"

    /// The program's name in a launch log's name (`<timestamp> <name>.log`).
    static func launchName(of log: URL) -> String {
        String(log.deletingPathExtension().lastPathComponent.dropFirst(20))
    }

    /// Whether a launch log is of one of Wine's tools, "Shut down" or the start-up question
    /// answerer rather than of a program or an installer.
    static func isToolLaunch(_ log: URL) -> Bool {
        let name = launchName(of: log)
        return name == shutDownName || name.hasSuffix("(start-up questions)")
            || WineTool.allCases.contains { $0.rawValue == name }
    }

    /// The other `.log` files directly in the prefix's log folder, newest first: a layer's log
    /// the prefix's own variables have it write there (`VKD3D_LOG_FILE`, `MESA_LOG_FILE`).
    public func layerLogs(for prefix: Prefix) -> [Item] {
        let files = (try? FileManager.default.contentsOfDirectory(at: logFolder(for: prefix),
                                                                  includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return files.filter {
            $0.pathExtension.lowercased() == "log" && !Self.isLaunchLogName($0.lastPathComponent) && isRegularFile($0)
                && size($0) > 0 && now.timeIntervalSince(modified($0)) <= maximumAge
        }
        .sorted { modified($0) > modified($1) }
        .prefix(layerLogLimit)
        .map { Item(source: $0, path: "finewine/layers/" + $0.lastPathComponent) }
    }

    /// The newest hang snapshots of the prefix that are not too old, each with its macOS
    /// sample: the files of the newest `hangSnapshotLimit` times in the folder.
    public func hangSnapshots(for prefix: Prefix) -> [URL] {
        let folder = logFolder(for: prefix).appendingPathComponent(HangSnapshot.folderName, isDirectory: true)
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { HangSnapshot.isSnapshotFileName($0.lastPathComponent) && isRegularFile($0)
                      && now.timeIntervalSince(modified($0)) <= maximumAge }
        let stamps = Set(files.map { String($0.lastPathComponent.prefix(19)) }).sorted(by: >).prefix(hangSnapshotLimit)
        return files.filter { stamps.contains(String($0.lastPathComponent.prefix(19))) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// The time in a launch log's or Debug logging folder's name (local time), if it has one.
    static func stamp(inName name: String) -> Date? {
        guard name.count >= 19 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.date(from: String(name.prefix(19)))
    }

    /// The Debug logging folders of the prefix's launches (`<timestamp> <name> debug`), newest
    /// first, by the time in their names.
    public func debugFolders(for prefix: Prefix) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(at: logFolder(for: prefix),
                                                                    includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey])) ?? []
        // A folder with nothing in it (a tool that loaded no graphics layer, a start still
        // under way) takes no place.
        let folders = entries.filter {
            $0.lastPathComponent.hasSuffix(" debug") && isDirectory($0) && !debugFolderFiles(in: $0).isEmpty
        }
        func date(_ url: URL) -> Date { Self.stamp(inName: url.lastPathComponent) ?? modified(url) }
        return Array(folders.sorted { date($0) > date($1) }.prefix(debugFolderLimit))
    }

    /// The files in one Debug logging folder, at most two folders deep: the logs newest first,
    /// then the newest failed shaders, in what the limits leave.
    private func debugFolderFiles(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                          options: [.skipsPackageDescendants]) else { return [] }
        var out: [URL] = []
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true { walker.skipDescendants(); continue }
            if values?.isRegularFile != true {
                if walker.level >= 2 { walker.skipDescendants() }
                continue
            }
            if (values?.fileSize ?? 0) > 0 { out.append(url) }
        }
        let sorted = out.sorted { modified($0) > modified($1) }
        let logs = sorted.filter { $0.pathExtension.lowercased() != "metal" }.prefix(debugFolderFileLimit)
        let shaders = sorted.filter { $0.pathExtension.lowercased() == "metal" }
            .prefix(min(debugFolderShaderLimit, debugFolderFileLimit - logs.count))
        return Array(logs) + Array(shaders)
    }

    /// What the Debug logging folders of the last launches hold.
    public func debugFolderItems(for prefix: Prefix) -> [Item] {
        debugFolders(for: prefix).flatMap { folder in
            debugFolderFiles(in: folder).map {
                Item(source: $0, path: "finewine/" + folder.lastPathComponent + "/" + Self.relativePath(of: $0, under: folder))
            }
        }
    }

    /// The log files under `root`, no deeper than `depth` folders, that are recent enough.
    private func logFiles(under root: URL, depth: Int) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                          options: [.skipsPackageDescendants]) else { return [] }
        var out: [URL] = []
        for case let url as URL in walker {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true { walker.skipDescendants(); continue }
            if values?.isRegularFile != true {
                if walker.level > depth || Self.skippedFolders.contains(name.lowercased()) || name.lowercased().hasSuffix(".leveldb") {
                    walker.skipDescendants()
                }
                continue
            }
            guard Self.isLogName(name), (values?.fileSize ?? 0) > 0,
                  name.range(of: #"^\d{6}\.log$"#, options: .regularExpression) == nil,   // a database's journal
                  let date = values?.contentModificationDate, now.timeIntervalSince(date) <= maximumAge else { continue }
            out.append(url)
        }
        return out
    }

    /// The logs the prefix's programs wrote: in the `AppData` folders of its users, and in the
    /// folders of the programs FineWine knows. Newest first.
    public func programLogs(for prefix: Prefix) -> [Item] {
        let fm = FileManager.default
        var found: [URL: String] = [:]
        let users = prefix.driveC.appendingPathComponent("users", isDirectory: true)
        for user in (try? fm.contentsOfDirectory(at: users, includingPropertiesForKeys: nil)) ?? [] {
            let appData = user.appendingPathComponent("AppData", isDirectory: true)
            for file in logFiles(under: appData, depth: 8) {
                found[file] = "AppData/" + Self.relativePath(of: file, under: appData)
            }
        }
        var folders = Set<URL>()
        for program in prefix.metadata.programs {
            guard let exe = WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory) else { continue }
            folders.insert(exe.deletingLastPathComponent().standardizedFileURL)
        }
        for folder in folders {
            for file in logFiles(under: folder, depth: 4) where found[file] == nil {
                found[file] = folder.lastPathComponent + "/" + Self.relativePath(of: file, under: folder)
            }
        }
        // mtld3d's, which FineWine has it write into the prefix (LaunchPlanner)
        for file in logFiles(under: LaunchPlanner.mtld3dLogDirectory(inPrefix: prefix.directory), depth: 0) where found[file] == nil {
            found[file] = "mtld3d/" + file.lastPathComponent
        }
        return found.sorted { modified($0.key) > modified($1.key) }
            .prefix(programLogLimit)
            .map { Item(source: $0.key, path: "programs/" + $0.value) }
    }

    /// macOS' reports of crashed Wine processes, newest first.
    public func crashReports() -> [URL] {
        guard let diagnosticReports else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: diagnosticReports, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return Array(files.filter { file in
            let name = file.lastPathComponent.lowercased()
            return (name.hasPrefix("wine") || name.hasPrefix("finewine")) && ["ips", "crash"].contains(file.pathExtension)
                && now.timeIntervalSince(modified(file)) <= maximumAge
        }
        .sorted { modified($0) > modified($1) }
        .prefix(crashReportLimit))
    }

    /// Every file that goes into the collection for `prefix`, apart from the two written here.
    public func items(for prefix: Prefix) -> [Item] {
        var out = launchLogs(for: prefix).map { Item(source: $0, path: "finewine/" + $0.lastPathComponent) }
        if prefix.metadata.steamAppID != nil {
            let steam = paths.logs.appendingPathComponent("steam-tool.log")
            if FileManager.default.fileExists(atPath: steam.path) { out.append(Item(source: steam, path: "finewine/steam-tool.log")) }
        }
        out += debugFolderItems(for: prefix)
        out += layerLogs(for: prefix)
        out += programLogs(for: prefix)
        // Streamline's, at the top of C: (PrefixSettings.streamlineLog)
        let streamline = prefix.driveC.appendingPathComponent(PrefixSettings.streamlineLogName)
        if size(streamline) > 0, !out.contains(where: { $0.source.standardizedFileURL == streamline.standardizedFileURL }) {
            out.append(Item(source: streamline, path: "programs/" + PrefixSettings.streamlineLogName))
        }
        out += crashReports().map { Item(source: $0, path: "crash-reports/" + $0.lastPathComponent) }
        out += hangSnapshots(for: prefix).map { Item(source: $0, path: "hang-snapshots/" + $0.lastPathComponent) }
        return out
    }

    static func relativePath(of file: URL, under root: URL) -> String {
        let base = root.standardizedFileURL.path, full = file.standardizedFileURL.path
        guard full.hasPrefix(base + "/") else { return file.lastPathComponent }
        return String(full.dropFirst(base.count + 1))
    }

    // MARK: Text

    /// The account name taken out of home folder paths, Mac and Windows.
    public func redacted(_ text: String) -> String {
        guard !userName.isEmpty else { return text }
        // "users", either slash (doubled in JSON), the name, and then nothing a longer name has
        let pattern = #"(?i)([/\\]users[/\\]{1,2})"# + NSRegularExpression.escapedPattern(for: userName) + #"(?![A-Za-z0-9_.-])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1USER")
    }

    /// The text of a log, cut to `maximumFileSize` and with the account name replaced, or nil
    /// for a file that is not text. `keepStart` keeps the beginning as well as the end, for
    /// logs whose first lines say what was started.
    public func text(of url: URL, keepStart: Bool = false) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: 0)
        var data: Data
        var note = ""
        if size > UInt64(maximumFileSize), keepStart,
           let session = sessionText(of: handle, size: size) {
            return session
        }
        try? handle.seek(toOffset: 0)
        if size > UInt64(maximumFileSize) {
            let head = keepStart ? maximumFileSize / 8 : 0
            let start = (try? handle.read(upToCount: head)) ?? Data()
            let tail = maximumFileSize - head
            try? handle.seek(toOffset: size - UInt64(tail))
            let end = (try? handle.readToEnd()) ?? Data()
            note = "\n[FineWine: \(size - UInt64(maximumFileSize)) bytes left out here; the file is \(size) bytes]\n"
            if head == 0 {
                data = end
                return decode(data).map { note + redacted($0) }
            }
            guard let first = decode(start), let last = decode(end) else { return nil }
            return redacted(first) + note + redacted(last)
        }
        data = (try? handle.readToEnd()) ?? Data()
        return decode(data).map(redacted)
    }

    /// A session log too long to keep whole, cut so that what matters survives: its start, the
    /// last lines of every process in it, and its end. A line that comes again and again (an
    /// ended server leaves thousands of the same error behind) is kept once, with a count, so it
    /// no longer pushes everything else out; a game that froze mid-session keeps its last lines
    /// even when other processes went on logging long after. Nil for a file that is not UTF-8
    /// text, which is then cut as any other.
    func sessionText(of handle: FileHandle, size: UInt64) -> String? {
        let headBudget = maximumFileSize / 8
        let processBudget = maximumFileSize / 4
        let linesPerProcess = 30
        let processLimit = 200
        var head: [String] = [], headBytes = 0, headDone = false
        var tail: [String] = [], tailStart = 0, tailBytes = 0
        var lastOfProcess: [String: [String]] = [:], processOrder: [String] = []
        var collapsed = 0, lineNumber = 0
        var previousKey: String?, repeats = 0

        // a Wine line is "time:pid:tid:class:channel:...": the process, and the line without
        // what changes from one copy to the next (the time and the thread)
        func split(_ line: Substring) -> (process: String?, key: String) {
            let parts = line.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, parts[0].contains("."), parts[0].allSatisfy({ $0.isNumber || $0 == "." }),
                  parts[1].count == 4, parts[2].count == 4,
                  parts[1].allSatisfy(\.isHexDigit), parts[2].allSatisfy(\.isHexDigit) else { return (nil, String(line)) }
            return (String(parts[1]), parts[1] + ":" + parts[3])
        }
        func keep(_ line: String, process: String?) {
            lineNumber += 1
            if !headDone {
                if headBytes + line.utf8.count + 1 <= headBudget {
                    head.append(line); headBytes += line.utf8.count + 1
                    return
                }
                headDone = true
            }
            tail.append(line); tailBytes += line.utf8.count + 1
            while tailBytes > maximumFileSize - headBudget - processBudget, tailStart < tail.count - 1 {
                tailBytes -= tail[tailStart].utf8.count + 1
                tailStart += 1
            }
            if tailStart > 4096 { tail.removeFirst(tailStart); tailStart = 0 }
            guard let process else { return }
            if lastOfProcess[process] == nil {
                if processOrder.count >= processLimit, let oldest = processOrder.first {
                    processOrder.removeFirst(); lastOfProcess[oldest] = nil
                }
                processOrder.append(process)
            }
            var lines = lastOfProcess[process] ?? []
            lines.append("\(lineNumber)\t\(line)")
            if lines.count > linesPerProcess { lines.removeFirst(lines.count - linesPerProcess) }
            lastOfProcess[process] = lines
        }
        func flushRepeats() {
            if repeats > 0 {
                keep("[FineWine: the line above came \(repeats) more time\(repeats == 1 ? "" : "s"), times and threads aside]", process: nil)
                collapsed += repeats
                repeats = 0
            }
        }
        func take(_ data: Data) -> Bool {
            if data.contains(0) { return false }
            let line = String(decoding: data, as: UTF8.self)
            let (process, key) = split(line[...])
            if key == previousKey { repeats += 1; return true }
            flushRepeats()
            previousKey = key
            keep(line, process: process)
            return true
        }

        try? handle.seek(toOffset: 0)
        var pending = Data()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            if pending.isEmpty && (chunk.starts(with: [0xFF, 0xFE]) || chunk.starts(with: [0xFE, 0xFF])) { return nil }
            pending.append(chunk)
            var start = pending.startIndex
            while let newline = pending[start...].firstIndex(of: 0x0A) {
                guard take(pending[start..<newline]) else { return nil }
                start = pending.index(after: newline)
            }
            pending = Data(pending[start...])
        }
        if !pending.isEmpty { guard take(pending) else { return nil } }
        flushRepeats()

        var out = head.joined(separator: "\n") + "\n"
        let kept = Array(tail[tailStart...])
        let firstTailLine = lineNumber - kept.count + 1
        out += "\n[FineWine: the file is \(size) bytes. Kept: its start, the last lines of each process, and its end"
            + (collapsed > 0 ? "; \(collapsed) repeated lines are counted instead of shown" : "") + "]\n"
        // every process gets the same share, filled from its last line backwards, so one chatty
        // process cannot crowd out the one that stopped
        let shown = processOrder.compactMap { process -> (String, [String])? in
            // only what the end of the file does not show anyway
            let lines = (lastOfProcess[process] ?? []).filter { (Int($0.prefix { $0 != "\t" }) ?? 0) < firstTailLine }
                .map { String($0.drop { $0 != "\t" }.dropFirst()) }
            return lines.isEmpty ? nil : (process, lines)
        }
        var section = ""
        if !shown.isEmpty {
            let share = processBudget / shown.count
            for (process, lines) in shown {
                let title = "\n[FineWine: the last lines of process \(process) before the end of the file]\n"
                var picked: [String] = [], bytes = title.utf8.count
                for line in lines.reversed() {
                    guard picked.isEmpty || bytes + line.utf8.count + 1 <= share else { break }
                    picked.insert(line, at: 0); bytes += line.utf8.count + 1
                }
                guard bytes <= share else { continue }
                section += title + picked.joined(separator: "\n") + "\n"
            }
        }
        out += section
        out += "\n[FineWine: the end of the file]\n" + kept.joined(separator: "\n") + "\n"
        return redacted(out)
    }

    /// The start of a text file, at most `limit` bytes, with the account name replaced; nil
    /// for a file that is not text. For shaders, whose start says what they are.
    func textStart(of url: URL, limit: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: 0)
        let data = (try? handle.read(upToCount: limit)) ?? Data()
        guard let text = decode(data) else { return nil }
        let note = size > UInt64(limit) ? "\n[FineWine: \(size - UInt64(limit)) bytes left out here; the file is \(size) bytes]\n" : ""
        return redacted(text) + note
    }

    /// UTF-8 (lossy), or UTF-16 with a byte order mark; nil for binary data.
    private func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        if data.prefix(4096).contains(0) { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Writing

    static func sysctlString(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return "?" }
        return String(cString: buffer)
    }

    func summary(for prefix: Prefix, runtime: WineRuntime?, appVersion: String, files: [(String, Int)]) -> String {
        let stamp = ISO8601DateFormatter().string(from: now)
        var lines = [
            "FineWine log collection, \(stamp)",
            "",
            "FineWine:  \(appVersion)",
            "macOS:     \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Mac:       \(Self.sysctlString("hw.model")), \(Self.sysctlString("machdep.cpu.brand_string")), "
                + "\(ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024)) GB",
        ]
        if let runtime {
            lines.append("Runtime:   \(runtime.name) \(runtime.manifest.version) (\(runtime.id)), Wine \(runtime.manifest.wineVersion)")
            // the id stays the same from one build to the next: where it is and what it was
            // built from tell two builds apart
            let place: String
            switch runtime.kind {
            case .bundled: place = "inside the app"
            case .managed: place = "downloaded, \(runtime.root.path)"
            case .external: place = "added by hand, \(runtime.root.path)"
            }
            lines.append("  from:    \(place); built \(runtime.manifest.built ?? "at an unknown time")"
                         + "; \(runtime.manifest.source ?? "source not recorded (built before FineWine recorded it)")")
            if prefix.metadata.runtimeID != nil, prefix.metadata.runtimeID != runtime.id {
                lines.append("  (the prefix names \(prefix.metadata.runtimeID!), which is not here; this one stands in)")
            }
        } else {
            lines.append("Runtime:   none found (\(prefix.metadata.runtimeID ?? "not set"))")
        }
        lines += ["Prefix:    \(prefix.name) (\(prefix.directory.lastPathComponent))",
                  "Graphics:  \(prefix.metadata.settings.graphicsBackend.rawValue)"
                    + ", Direct3D 9: \(prefix.metadata.settings.direct3D9Backend.rawValue)"
                    + ", Vulkan driver: \(prefix.metadata.settings.vulkanDriver.rawValue)"
                    + ", Direct3D 12: \(prefix.metadata.settings.direct3D12Backend.rawValue)",
                  "Debug logging: \(prefix.metadata.settings.debugLogging ? "on" : "off")"]
        if let runtime {
            let choice = LaunchPlanner(runtime: runtime, prefix: prefix).vulkanChoice()
            lines.append("Vulkan in use: \(choice.driver.rawValue), Direct3D 12 in use: \(choice.direct3D12.rawValue)")
            lines += choice.notes.map { "  " + $0 }
        }
        lines += ["", "Programs:"]
        lines += prefix.metadata.programs.map { "  \($0.name): \($0.windowsPath)" + ($0.arguments.isEmpty ? "" : " " + $0.arguments.joined(separator: " ")) }
        if prefix.metadata.programs.isEmpty { lines.append("  none") }
        lines += ["", "Prefix health:"]
        let findings = health.check(prefix, runtime: runtime)
        lines += findings.map { "  \($0.severity.rawValue): \($0.detail)" }
        if findings.isEmpty { lines.append("  nothing found") }
        lines += ["", "Files:"]
        lines += files.map { "  \($0.0) (\($0.1) bytes)" }
        if files.isEmpty { lines.append("  none: no logs were found for this prefix") }
        return redacted(lines.joined(separator: "\n")) + "\n"
    }

    /// Writes the collection for `prefix` as a folder at `folder` (which must not exist).
    /// Returns the paths written, relative to the folder.
    @discardableResult
    public func write(for prefix: Prefix, runtime: WineRuntime?, appVersion: String, to folder: URL) throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var written: [(String, Int)] = []
        var taken = Set<String>()
        for item in items(for: prefix) {
            let isShader = item.source.pathExtension.lowercased() == "metal"
            // A hang snapshot puts what matters first (the busy threads, the busiest stacks).
            let isSnapshot = item.path.hasPrefix("hang-snapshots/")
            guard let text = isShader ? textStart(of: item.source, limit: maximumShaderSize)
                           : isSnapshot ? textStart(of: item.source, limit: maximumFileSize)
                                        : text(of: item.source, keepStart: item.path.hasPrefix("finewine/")),
                  taken.insert(item.path.lowercased()).inserted else { continue }
            let target = folder.appendingPathComponent(item.path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = Data(text.utf8)
            try data.write(to: target)
            written.append((item.path, data.count))
        }
        let settings = prefix.directory.appendingPathComponent(PrefixStore.metadataName)
        if let text = text(of: settings) {
            try Data(text.utf8).write(to: folder.appendingPathComponent("prefix-settings.json"))
        }
        if unifiedLog, let text = unifiedLogText(for: prefix, runtime: runtime) {
            let data = Data(text.utf8)
            try data.write(to: folder.appendingPathComponent(Self.unifiedLogName))
            written.append((Self.unifiedLogName, data.count))
        }
        try Data(summary(for: prefix, runtime: runtime, appVersion: appVersion, files: written).utf8)
            .write(to: folder.appendingPathComponent("summary.txt"))
        return ["summary.txt", "prefix-settings.json"] + written.map(\.0)
    }

    // MARK: macOS' unified log

    static let unifiedLogName = "macos-unified.log"
    /// The longest stretch of the unified log that is read, ending with the launch.
    static let unifiedLogMaximumSpan: TimeInterval = 6 * 3600

    /// Whether a launch ran with Debug logging: its folder has files, or its log says so.
    private func ranWithDebugLogging(_ log: URL) -> Bool {
        let folder = debugFolder(forLog: log)
        if isDirectory(folder), !debugFolderFiles(in: folder).isEmpty { return true }
        return head(of: log, bytes: 64 * 1024).contains("FineWine: debug logging is on")
    }

    /// The first bytes of a file as text.
    private func head(of url: URL, bytes: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        return String(decoding: (try? handle.read(upToCount: bytes)) ?? Data(), as: UTF8.self)
    }

    /// The last bytes of a file as text.
    private func tail(of url: URL, bytes: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let end = try? handle.seekToEnd() else { return "" }
        defer { try? handle.close() }
        try? handle.seek(toOffset: end > UInt64(bytes) ? end - UInt64(bytes) : 0)
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }

    /// The stretch of time the unified log is read for: the last launch of a program (not one
    /// of Wine's tools) that ran with Debug logging, or else the last launch; nil when there is
    /// none or Debug logging was never on. It ends a minute after the program exited, which
    /// the launch log's last line says (`PrefixService.debugLoggingExitLine`, written when it
    /// was); a launch log without that line belongs to a program that still runs, or whose
    /// end FineWine did not see, and its stretch ends now. A game's log goes quiet long before
    /// it ends when its layers have nothing to say, so the time of its last line is no end.
    func unifiedLogWindow(for prefix: Prefix) -> (start: Date, end: Date)? {
        func started(_ log: URL) -> Date { Self.stamp(inName: log.lastPathComponent) ?? .distantPast }
        let logs = allLaunchLogs(for: prefix).sorted { started($0) > started($1) }
        let debugged = logs.filter(ranWithDebugLogging)
        let programs = logs.filter { !Self.isToolLaunch($0) }
        let chosen = debugged.first { !Self.isToolLaunch($0) } ?? debugged.first
            ?? (prefix.metadata.settings.debugLogging ? (programs.first ?? logs.first) : nil)
        guard let log = chosen, let stamp = Self.stamp(inName: log.lastPathComponent) else { return nil }
        var end = now
        if tail(of: log, bytes: 4096).contains(PrefixService.debugLoggingExitLine) {
            let folder = debugFolder(forLog: log)
            let last = ([modified(log)] + (isDirectory(folder) ? debugFolderFiles(in: folder).map(modified) : [])).max() ?? stamp
            end = min(now, last.addingTimeInterval(60))
        }
        end = max(end, stamp)
        let start = max(stamp.addingTimeInterval(-5), end.addingTimeInterval(-Self.unifiedLogMaximumSpan))
        return (start, end)
    }

    /// `PrefixService.debugLogFolder(forLog:)`.
    private func debugFolder(forLog log: URL) -> URL {
        log.deletingLastPathComponent()
            .appendingPathComponent(log.deletingPathExtension().lastPathComponent + " debug", isDirectory: true)
    }

    /// `log show`'s arguments: the stretch of time in local time, and the lines wanted: from
    /// the runtime's processes (and Wine's, by name) those that are errors or come from Metal
    /// and the GPU, and the kernel's GPU driver's.
    static func unifiedLogArguments(start: Date, end: Date, runtimeRoot: URL?) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var processes = [#"process == "wine-game""#, #"process BEGINSWITH "wine""#]
        if let runtimeRoot {
            let root = runtimeRoot.resolvingSymlinksInPath().path
                .replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            processes.insert(#"processImagePath BEGINSWITH ""# + root + #"/""#, at: 0)
        }
        let kinds = #"subsystem BEGINSWITH "com.apple.Metal" OR subsystem BEGINSWITH "com.apple.gpu" OR "#
            + #"subsystem BEGINSWITH "com.apple.AGX" OR messageType == error OR messageType == fault"#
        let kernel = #"process == "kernel" AND (senderImagePath CONTAINS[c] "AGX" OR senderImagePath CONTAINS[c] "IOGPU")"#
        let predicate = "((\(processes.joined(separator: " OR "))) AND (\(kinds))) OR (\(kernel))"
        return ["show", "--style", "compact", "--info",
                "--start", formatter.string(from: start), "--end", formatter.string(from: end),
                "--predicate", predicate]
    }

    /// What goes into `macos-unified.log`, or nil when it is not wanted. Never fails: a
    /// `log show` that fails or takes too long gives a line saying so.
    func unifiedLogText(for prefix: Prefix, runtime: WineRuntime?) -> String? {
        guard let window = unifiedLogWindow(for: prefix) else {
            return prefix.metadata.settings.debugLogging ? "# log show: not run, there is no launch of this prefix to take the time from\n" : nil
        }
        let arguments = Self.unifiedLogArguments(start: window.start, end: window.end, runtimeRoot: runtime?.root)
        let header = "# log show \(arguments[5]) to \(arguments[7]); message details macOS marks <private> are hidden by macOS\n"
        guard let result = Self.runLogShow(arguments: arguments, timeout: unifiedLogTimeout) else {
            return header + "# log show did not finish within \(Int(unifiedLogTimeout)) seconds and was stopped\n"
        }
        guard result.status == 0 else {
            let message = String(decoding: result.errors, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return header + "# log show failed (exit status \(result.status)): \(redacted(message))\n"
        }
        var output = result.output
        var note = ""
        if output.count > maximumFileSize {
            note = "\n[FineWine: \(output.count - maximumFileSize) bytes left out here; the output was \(output.count) bytes]\n"
            output = output.suffix(maximumFileSize)
        }
        return header + note + redacted(String(decoding: output, as: UTF8.self))
    }

    /// Runs `/usr/bin/log` and collects what it writes; nil when it ran longer than `timeout`
    /// (it is stopped then) or could not be started.
    static func runLogShow(arguments: [String], timeout: TimeInterval) -> (status: Int32, output: Data, errors: Data)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        // Process closes this side's copies of the write ends once it has started the child,
        // so the readers below see the end of the output when it exits.
        guard (try? process.run()) != nil else { return nil }
        let output = LockedBox(Data()), errors = LockedBox(Data())
        let read = DispatchGroup()
        // Read while it runs, so that a full pipe never stops it.
        for (pipe, box) in [(out, output), (err, errors)] {
            read.enter()
            DispatchQueue.global().async {
                box.set(pipe.fileHandleForReading.readDataToEndOfFile())
                read.leave()
            }
        }
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = exited.wait(timeout: .now() + 5)
            _ = read.wait(timeout: .now() + 5)
            return nil
        }
        _ = read.wait(timeout: .now() + 30)
        return (process.terminationStatus, output.get(), errors.get())
    }

    /// The name a collection's zip file gets: `FineWine logs <prefix> <date>.zip`.
    public func suggestedFileName(for prefix: Prefix) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return "FineWine logs \(ShortcutAppBuilder.sanitizedName(prefix.name)) \(formatter.string(from: now)).zip"
    }

    /// Collects for `prefix` and writes the zip file at `zip`, replacing a file that is there.
    /// Returns the paths inside it.
    @discardableResult
    public func collect(for prefix: Prefix, runtime: WineRuntime?, appVersion: String, into zip: URL) throws -> [String] {
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent("finewine-logs-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stage) }
        let folder = stage.appendingPathComponent(zip.deletingPathExtension().lastPathComponent, isDirectory: true)
        let written = try write(for: prefix, runtime: runtime, appVersion: appVersion, to: folder)

        let packed = stage.appendingPathComponent("logs.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", folder.path, packed.path]
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw FineWineError(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "ditto failed" : message)
        }
        if fm.fileExists(atPath: zip.path) { try fm.removeItem(at: zip) }
        try fm.moveItem(at: packed, to: zip)
        return written
    }
}
