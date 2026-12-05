import Foundation
import notify

/// How much the shader-compile overlay shows (runtime patches 0098 and 0117): the capsule a
/// game's window gets while it compiles Metal shaders or builds pipelines.
public enum ShaderOverlayDetail: String, CaseIterable, Identifiable, Sendable {
    /// Nothing on screen.
    case off
    /// "Compiling shaders… N (M waiting)", as before there was a choice.
    case compact
    /// Whole pipelines when the graphics layer reports them (KosmicKrisp): how many, how many a
    /// second, how many came from the shader cache and how many are being built.
    case detailed

    public var id: String { rawValue }

    /// The state of the live switch for this level.
    public var notifyState: UInt64 {
        switch self { case .off: return 1; case .compact: return 2; case .detailed: return 3 }
    }
}

/// The app-wide choice for the overlay, and how it reaches programs.
///
/// A program reads `FINEWINE_SHADER_OVERLAY` when it starts and, on every tick of the overlay,
/// the state of the Darwin notification "finewine.shaderoverlay" (1 off, 2 compact, 3 detailed,
/// 0 not said), which this app sets, so a change shows in running games at once. The system
/// keeps a state only while something is registered for the name: `publish` keeps the app's
/// own registration open for as long as it runs.
public enum ShaderOverlay {
    public static let defaultsKey = "ShaderOverlayDetail"
    public static let environmentVariable = "FINEWINE_SHADER_OVERLAY"
    public static let notificationName = "finewine.shaderoverlay"
    /// Where the choice is read from. Tests use a suite of their own.
    nonisolated(unsafe) public static var defaults: UserDefaults = .standard

    public static var detail: ShaderOverlayDetail {
        get { defaults.string(forKey: defaultsKey).flatMap(ShaderOverlayDetail.init(rawValue:)) ?? .compact }
        set {
            defaults.set(newValue.rawValue, forKey: defaultsKey)
            if newValue != .off { defaults.set(newValue.rawValue, forKey: lastShownKey) }
        }
    }

    static let lastShownKey = "ShaderOverlayLastShownDetail"
    /// The level the overlay last had while shown: what turning it on again brings back.
    public static var lastShown: ShaderOverlayDetail {
        let stored = defaults.string(forKey: lastShownKey).flatMap(ShaderOverlayDetail.init(rawValue:))
        return stored == nil || stored == .off ? .compact : stored!
    }

    /// What a program is started with.
    public static var environment: [String: String] { [environmentVariable: detail.rawValue] }

    nonisolated(unsafe) private static var token: Int32 = NOTIFY_TOKEN_INVALID
    private static let lock = NSLock()

    /// Tells running programs the current choice. Returns whether the system took it.
    @discardableResult
    public static func publish() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if token == NOTIFY_TOKEN_INVALID {
            var t: Int32 = 0
            guard notify_register_check(notificationName, &t) == NOTIFY_STATUS_OK else { return false }
            token = t
        }
        return notify_set_state(token, detail.notifyState) == NOTIFY_STATUS_OK
    }

    /// The state running programs see now; 0 when nothing was said.
    public static func publishedState() -> UInt64 {
        var t: Int32 = 0
        guard notify_register_check(notificationName, &t) == NOTIFY_STATUS_OK else { return 0 }
        defer { notify_cancel(t) }
        var state: UInt64 = 0
        return notify_get_state(t, &state) == NOTIFY_STATUS_OK ? state : 0
    }
}
