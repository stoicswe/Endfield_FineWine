import Foundation

// The two additive runner features Steam games in a VM need (Seemless finewine-runner.md):
// named byte channels (`channel.v1`, §2A.9) and running a game from its Mac folder (`play.v1`,
// §2A.11). Neither is Steam-specific.

extension RunnerClient {
    public static let channelFeature = "channel.v1"
    public static let playFeature = "play.v1"

    /// A channel's two ends: the Unix socket on the Mac and the port name in the guest.
    public struct Channel: Decodable, Equatable, Sendable {
        public var socket: String
        public var port: String
    }

    /// `[a-z0-9-]{1,32}` (§2A.9).
    public static func isChannelName(_ name: String) -> Bool {
        (1...32).contains(name.utf8.count) && name.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 }
    }

    /// `channel --prefix P --target T --name N`. May start the VM, so it has no time limit;
    /// `onLine` gets its progress. Call it before every launch (§2A.9: a Windows restart takes
    /// the port's access away again). Checks what comes back: an absolute socket path that fits
    /// a Unix socket address, and the port named after `name`.
    public func channel(prefix: URL, target: String, name: String,
                        onLine: (@Sendable (String) -> Void)? = nil) throws -> Channel {
        guard Self.isChannelName(name) else {
            throw QueryError(command: "channel", status: 127, finalLine: "bad channel name \(name)", timedOut: false)
        }
        let channel = try decodeQuery(Channel.self, ["channel", "--prefix", prefix.path, "--target", target, "--name", name],
                                      in: prefix, timeout: nil, onLine: onLine)
        guard channel.socket.hasPrefix("/"), channel.socket.utf8.count < 104, channel.port == "app.seemless.chan.\(name)" else {
            throw QueryError(command: "channel", status: 0, finalLine: "unexpected answer \(channel.socket) \(channel.port)", timedOut: false)
        }
        return channel
    }

    /// `play --prefix P --target T --folder M --mount-at W --path G [--cwd G] [--arg A]… --deps D --wait tree --result F`.
    /// `{game}` in `path`, `workingDirectory` and `arguments` is the mount path; pass words that
    /// come from elsewhere through `playLiteral` first.
    public static func playArguments(prefix: URL, target: String, folder: URL, mountAt: String, path: String,
                                     workingDirectory: String? = nil, arguments: [String] = [], installDependencies: Bool = true,
                                     result: URL?) -> [String] {
        var out = ["play", "--prefix", prefix.path, "--target", target, "--folder", folder.path, "--mount-at", mountAt, "--path", path]
        if let workingDirectory, !workingDirectory.isEmpty { out += ["--cwd", workingDirectory] }
        for argument in arguments { out += ["--arg", argument] }
        out += ["--deps", installDependencies ? "auto" : "none", "--wait", "tree"]
        if let result { out += ["--result", result.path] }
        return out
    }

    /// A word for `play` that must reach the program as written: `{game}` becomes `{{game}}`.
    public static func playLiteral(_ word: String) -> String {
        word.replacingOccurrences(of: "{game}", with: "{{game}}")
    }
}
