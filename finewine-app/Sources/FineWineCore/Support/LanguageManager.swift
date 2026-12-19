import Foundation
import Combine

/// Supported languages for FineWine.
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case en = "en"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case ko = "ko"
    case ja = "ja"
    case ar = "ar"
    case es = "es"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system:
            // In the language FineWine is shown in; the others are each in their own language.
            return tr("settings.language_system")
        case .en:
            return "English"
        case .zhHans:
            return "简体中文"
        case .zhHant:
            return "繁體中文"
        case .ko:
            return "한국어"
        case .ja:
            return "日本語"
        case .ar:
            return "العربية"
        case .es:
            return "Español"
        }
    }
}

/// Global observable manager for app-wide localization and dynamic language switching.
public final class LanguageManager: ObservableObject, @unchecked Sendable {
    public static let shared = LanguageManager()

    private let storageKey = "finewine_language"
    private let lock = NSLock()

    @Published public var selectedLanguage: AppLanguage {
        didSet {
            UserDefaults.standard.set(selectedLanguage.rawValue, forKey: storageKey)
            updateActiveBundle()
        }
    }

    @Published public private(set) var activeLanguageCode: String = "en"
    private var _activeBundle: Bundle = Bundle.main
    private var _englishBundle: Bundle = Bundle.main

    public init() {
        let saved = UserDefaults.standard.string(forKey: storageKey) ?? AppLanguage.system.rawValue
        let initialLang = AppLanguage(rawValue: saved) ?? .system
        self.selectedLanguage = initialLang
        updateActiveBundle()
    }

    /// Automatically detects the user's preferred system language, falling back to English.
    public static func detectSystemLanguageCode() -> String {
        let preferred = Locale.preferredLanguages
        for lang in preferred {
            let lower = lang.lowercased()
            if lower.hasPrefix("zh-hans") || lower.hasPrefix("zh-cn") || lower.hasPrefix("zh-sg") {
                return "zh-Hans"
            }
            if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") || lower.hasPrefix("zh-mo") {
                return "zh-Hant"
            }
            if lower.hasPrefix("ko") {
                return "ko"
            }
            if lower.hasPrefix("ja") {
                return "ja"
            }
            if lower.hasPrefix("ar") {
                return "ar"
            }
            if lower.hasPrefix("es") {
                return "es"
            }
            if lower.hasPrefix("en") {
                return "en"
            }
        }
        return "en"
    }

    private func updateActiveBundle() {
        let code: String
        if selectedLanguage == .system {
            code = Self.detectSystemLanguageCode()
        } else {
            code = selectedLanguage.rawValue
        }

        let bundle = Self.bundle(for: code) ?? Bundle.main
        let enBundle = Self.bundle(for: "en") ?? Bundle.main

        lock.lock()
        self._activeBundle = bundle
        self._englishBundle = enBundle
        lock.unlock()

        DispatchQueue.main.async { [weak self] in
            self?.activeLanguageCode = code
        }
    }

    /// Folders that may hold the `<code>.lproj` folders: the app's Resources, where
    /// build-app.sh copies them, and SwiftPM's resource bundle under `swift run` and `swift test`.
    /// Looked up by hand: `Bundle.module` stops the app with a fatal error when that bundle is
    /// missing, and the built app does not ship it.
    static let resourceRoots: [URL] = {
        var roots = [Bundle.main.resourceURL].compactMap { $0 }
        let homes = [Bundle.main.resourceURL, Bundle.main.bundleURL,
                     Bundle(for: LanguageManager.self).bundleURL.deletingLastPathComponent()]
        for home in homes.compactMap({ $0 }) {
            if let resources = Bundle(url: home.appendingPathComponent("FineWine_FineWineCore.bundle"))?.resourceURL,
               !roots.contains(resources) {
                roots.append(resources)
            }
        }
        return roots
    }()

    /// The strings of language `code`, or nil when no root has a `<code>.lproj` (callers then
    /// use English).
    static func bundle(for code: String, in roots: [URL] = resourceRoots) -> Bundle? {
        guard !code.isEmpty else { return nil }
        for root in roots {
            if let bundle = Bundle(url: root.appendingPathComponent("\(code).lproj", isDirectory: true)) {
                return bundle
            }
        }
        return nil
    }

    /// The code of the language FineWine itself is shown in (the setting, or the Mac's).
    public var currentLanguageCode: String {
        lock.lock(); defer { lock.unlock() }
        return selectedLanguage == .system ? Self.detectSystemLanguageCode() : selectedLanguage.rawValue
    }

    /// Whether FineWine has strings for a language (an `<code>.lproj` in its resources). Any
    /// language added as a folder of strings counts, not only those in `AppLanguage`.
    public static func hasStrings(for code: String) -> Bool { bundle(for: code) != nil }

    /// Translates `key` into the language `code`, whatever FineWine itself is shown in: for text
    /// that is shown elsewhere (Steam's pages). A key that language lacks comes in English.
    public func tr(_ key: String, language code: String, args: [CVarArg] = []) -> String {
        let bundle = Self.bundle(for: code)
        var str = bundle?.localizedString(forKey: key, value: nil, table: nil) ?? key
        if str == key {
            str = (Self.bundle(for: "en") ?? Bundle.main).localizedString(forKey: key, value: key, table: nil)
        }
        if args.isEmpty { return str }
        return String(format: str, locale: Locale(identifier: code), arguments: args)
    }

    /// Translates the given key with optional format arguments.
    public func tr(_ key: String, args: [CVarArg]) -> String {
        lock.lock()
        let bundle = _activeBundle
        let fallback = _englishBundle
        let code = selectedLanguage == .system ? Self.detectSystemLanguageCode() : selectedLanguage.rawValue
        lock.unlock()

        var str = bundle.localizedString(forKey: key, value: nil, table: nil)
        if str == key {
            str = fallback.localizedString(forKey: key, value: key, table: nil)
        }
        if args.isEmpty {
            return str
        }
        return String(format: str, locale: Locale(identifier: code), arguments: args)
    }

    public func tr(_ key: String, _ args: CVarArg...) -> String {
        tr(key, args: args)
    }

    /// Whether the currently active language requires a Right-to-Left (RTL) layout direction (e.g. Arabic).
    public var isRTL: Bool {
        let code = selectedLanguage == .system ? Self.detectSystemLanguageCode() : selectedLanguage.rawValue
        return Self.isRightToLeft(languageCode: code)
    }

    /// Determines whether a language code represents a Right-to-Left script direction.
    public static func isRightToLeft(languageCode: String) -> Bool {
        if #available(macOS 13, iOS 16, tvOS 16, watchOS 9, *) {
            return Locale.Language(identifier: languageCode).characterDirection == .rightToLeft
        } else {
            return Locale.characterDirection(forLanguage: languageCode) == .rightToLeft
        }
    }

    /// Wraps intrinsically LTR text (paths, URLs, commands, code) in Unicode Left-to-Right Isolates (LRI...PDI)
    /// to avoid bidirectional reordering artifacts in RTL text, per Apple HIG.
    public static func bidiIsolated(_ string: String) -> String {
        "\u{2066}\(string)\u{2069}"
    }
}

/// Convenience global translation function.
public func tr(_ key: String, _ args: CVarArg...) -> String {
    LanguageManager.shared.tr(key, args: args)
}

#if canImport(SwiftUI)
import SwiftUI

extension LanguageManager {
    /// SwiftUI LayoutDirection matching the active language's script direction per Apple HIG.
    public var layoutDirection: LayoutDirection {
        isRTL ? .rightToLeft : .leftToRight
    }
}
#endif


