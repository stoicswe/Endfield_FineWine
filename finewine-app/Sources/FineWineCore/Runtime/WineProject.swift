import Foundation

/// The upstream Wine project that FineWine is built on.
public enum WineProject {
    /// WineHQ's donation page (the Wine Development Fund, managed by the Software Freedom
    /// Conservancy). The menu bar panel's heart button opens it after asking.
    public static let donationURL = URL(string: "https://www.winehq.org/donate")!
}
