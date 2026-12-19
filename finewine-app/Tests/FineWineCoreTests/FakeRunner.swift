import XCTest
@testable import FineWineCore

/// A stand-in for Seemless's `seemless-finewine-runner`, as a bash script inside a folder laid
/// out like Seemless.app. It answers the runner contract v1 (Seemless docs/spikes/finewine-runner.md
/// §2A) the way the real runner does, and records every call. A runner reads no environment
/// variable (§2A.3), so what it does is chosen by files beside it and by the program asked for:
///
/// - `exit7.exe`: "seven" on stdout, exit 7. `crash.exe`: exit code 0xC0000005 (status 5).
/// - `denied.exe`: refused (126). `vmfail.exe`: the VM doesn't start (125, `failed vm:`).
/// - `toolsold.exe`: guest tools too old (125). `noresult.exe`: 126 with no result file.
/// - `unknown.exe`: started, exit code not observed (0, `exit unknown`).
/// - `wait.exe`: runs until SIGTERM (143, `terminated`). `cold.exe`: a cold start's `vm:` lines.
/// - anything else: exit 0.
struct FakeRunner {
    let root: URL
    let executable: URL
    var callsFile: URL { root.appendingPathComponent("calls.log") }

    static let relativePath = "Contents/Helpers/fake-runner"

    init(in sandbox: Sandbox, hello: String = #"{"protocol":1,"runner":"seemless","version":"0.1.0","features":["channel.v1","play.v1"]}"#,
         helloStatus: Int = 0) {
        root = sandbox.root.appendingPathComponent("Fake Seemless-\(UUID().uuidString.prefix(6)).app", isDirectory: true)
        executable = root.appendingPathComponent(Self.relativePath)
        sandbox.write(Self.script, to: executable)
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        sandbox.write(hello, to: root.appendingPathComponent("hello.json"))
        sandbox.write(String(helloStatus), to: root.appendingPathComponent("hello-status"))
        // A 1×1 PNG for `programs --icons`.
        sandbox.write(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!,
                      to: root.appendingPathComponent("icon.png"))
    }

    /// The runtime.json Seemless writes (§2A.1), pointing at this runner.
    func manifestJSON(id: String = "seemless", format: Int = 3, extra: String = "", runner: String? = nil,
                      runnerProtocol: Int = 1) -> String {
        #"{"formatVersion":\#(format),"id":"\#(id)","kind":"runner","name":"Seemless VM","root":"\#(root.path)","runner":"\#(runner ?? Self.relativePath)","runnerProtocol":\#(runnerProtocol),"version":"0.1.0"\#(extra)}"#
    }

    /// Installs the description into the sandbox's Runtimes folder, as Seemless does.
    @discardableResult
    func install(in sandbox: Sandbox, json: String? = nil, id: String = "seemless") -> URL {
        let folder = sandbox.paths.runtimes.appendingPathComponent(id, isDirectory: true)
        sandbox.write(json ?? manifestJSON(id: id), to: folder.appendingPathComponent(RuntimeStore.manifestName))
        return folder
    }

    /// Every call, as its argv after argv[0].
    func calls() -> [[String]] {
        guard let text = try? String(contentsOf: callsFile, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map { line in
            line.split(separator: "\u{1F}", omittingEmptySubsequences: false).dropLast().map(String.init)
        }
    }

    func calls(_ command: String) -> [[String]] { calls().filter { $0.first == command } }

    /// What the runner saw of its environment and working folder at its last `command`.
    func environment(of command: String) -> [String: String] {
        guard let text = try? String(contentsOf: root.appendingPathComponent("env-\(command).txt"), encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            out[String(line[..<eq])] = String(line[line.index(after: eq)...])
        }
        return out
    }

    func workingDirectory(of command: String) -> String? {
        (try? String(contentsOf: root.appendingPathComponent("pwd-\(command).txt"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let script = #"""
    #!/bin/bash
    DIR="$(cd "$(dirname "$0")/../.." && pwd)"
    for a in "$@"; do printf '%s\037' "$a"; done >> "$DIR/calls.log"
    printf '\n' >> "$DIR/calls.log"
    cmd="$1"; shift
    env | /usr/bin/grep -v '^_=' | /usr/bin/grep -v '^SHLVL=' | /usr/bin/grep -v '^PWD=' | /usr/bin/grep -v '^OLDPWD=' > "$DIR/env-$cmd.txt"
    /bin/pwd -P > "$DIR/pwd-$cmd.txt"
    prefix=""; target=""; path=""; key=""; result=""; file=""; tool=""; icons=""; force=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --prefix) prefix="$2"; shift 2;;
        --target) target="$2"; shift 2;;
        --path) path="$2"; shift 2;;
        --app-key) key="$2"; shift 2;;
        --result) result="$2"; shift 2;;
        --file) file="$2"; shift 2;;
        --tool) tool="$2"; shift 2;;
        --icons) icons="$2"; shift 2;;
        --cwd|--arg|--wait|--name) shift 2;;
        --force) force=1; shift;;
        *) echo "seemless: failed usage: unknown option $1" >&2; exit 127;;
      esac
    done
    write_result() { # status exitCode hex failure reason
      [ -n "$result" ] || return 0
      printf '{"protocol":1,"status":"%s","exitCode":%s,"exitCodeHex":%s,"pid":4312,"failure":%s,"reason":%s,"started":"2026-12-14T18:00:00Z","ended":"2026-12-14T18:00:01Z"}' "$1" "$2" "$3" "$4" "$5" > "$result.tmp"
      chmod 600 "$result.tmp"; mv "$result.tmp" "$result"
    }
    case "$cmd" in
      hello)
        cat "$DIR/hello.json"; echo; exit "$(cat "$DIR/hello-status")";;
      targets)
        echo '{"targets":[{"id":"Windows 11","name":"Windows 11","state":"running","note":null},{"id":"Old Mac VM","name":"Old Mac VM","state":"unavailable","note":"a WacOS VM"}]}'; exit 0;;
      check)
        if [ "$target" = "Windows 11" ]; then echo '{"ok":true}'; exit 0; fi
        echo "{\"ok\":false,\"reason\":\"no VM named '$target'\"}"; exit 1;;
      programs)
        echo 'seemless: vm: ready' >&2
        cp "$DIR/icon.png" "$icons/3f2a.png"
        echo '{"programs":[{"key":"notepad","name":"Notepad","path":"C:\\Windows\\System32\\notepad.exe","source":"start_menu","icon":"3f2a.png"},{"key":"Microsoft.Photos_8wekyb3d8bbwe!App","name":"Photos","path":"","source":"store","icon":null}]}'
        exit 0;;
      stop)
        echo '{"stopped":1}'; exit 0;;
      running)
        echo '{"running":[]}'; exit 0;;
      launch|run-file|tool)
        what="$path$key$file$tool"
        case "$what" in
          *exit7.exe)
            echo 'seemless: vm: ready' >&2; printf 'seven'
            write_result exited 7 '"0x00000007"' null null
            echo 'seemless: exit 7 (0x00000007)' >&2; exit 7;;
          *crash.exe)
            write_result exited 3221225477 '"0xC0000005"' null null
            echo 'seemless: exit 3221225477 (0xC0000005)' >&2; exit 5;;
          *denied.exe)
            write_result failed null null '"refused"' '"access is denied"'
            echo 'seemless: failed refused: access is denied' >&2; exit 126;;
          *vmfail.exe)
            echo "seemless: vm: starting \"$target\"" >&2
            write_result failed null null '"vm"' null
            echo "seemless: failed vm: couldn't start \"$target\": its disk is in use by another program" >&2; exit 125;;
          *toolsold.exe)
            echo 'seemless: vm: ready' >&2
            write_result failed null null '"vm"' null
            echo 'seemless: failed vm: the guest tools are too old for channels (needs 0.0.20 or later; run seemlessctl tools update)' >&2; exit 125;;
          *noresult.exe)
            echo 'seemless: failed refused: C:\Tests\noresult.exe was not found' >&2; exit 126;;
          *unknown.exe)
            write_result exited null null null null
            echo 'seemless: exit unknown' >&2; exit 0;;
          *cold.exe)
            echo 'seemless: vm: starting Seemless' >&2
            echo "seemless: vm: starting \"$target\"" >&2
            echo 'seemless: vm: waiting for Windows' >&2
            echo 'seemless: vm: ready' >&2
            write_result exited 0 '"0x00000000"' null null
            echo 'seemless: exit 0 (0x00000000)' >&2; exit 0;;
          *wait.exe)
            trap 'write_result terminated null null null null; echo "seemless: terminated" >&2; exit 143' TERM INT HUP
            echo 'seemless: vm: ready' >&2
            echo 'started' > "$DIR/started"
            for i in $(seq 1 300); do sleep 0.1 & wait $!; done
            write_result exited 0 '"0x00000000"' null null; echo 'seemless: exit 0 (0x00000000)' >&2; exit 0;;
          *)
            echo 'seemless: vm: ready' >&2
            write_result exited 0 '"0x00000000"' null null
            echo 'seemless: exit 0 (0x00000000)' >&2; exit 0;;
        esac;;
      *)
        echo "seemless: failed usage: unknown command $cmd" >&2; exit 127;;
    esac
    """#
}

/// Waits until `condition` holds or `seconds` pass.
func waitUntil(_ seconds: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if condition() { return true }
        Thread.sleep(forTimeInterval: 0.05)
    }
    return condition()
}
