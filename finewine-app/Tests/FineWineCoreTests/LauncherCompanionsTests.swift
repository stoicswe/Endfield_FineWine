import XCTest
@testable import FineWineCore

final class LauncherCompanionsTests: XCTestCase {
    let wine = [
        "C:\\windows\\system32\\services.exe ",
        "C:\\windows\\system32\\explorer.exe /desktop ",
        "C:\\windows\\system32\\svchost.exe -k netsvcs ",
        "/Applications/FineWine.app/Contents/Resources/Runtime/bin/wineserver",
        "/usr/bin/perl -e use POSIX;",
    ]
    let ubisoft = [
        "C:\\Program Files (x86)\\Ubisoft\\Ubisoft Game Launcher\\upc.exe -upc_uplay_id 1835 -uplay_steam_mode -upc_game_starter ",
        "C:\\Program Files (x86)\\Ubisoft\\Ubisoft Game Launcher\\UplayWebCore.exe --type=renderer --user-data-dir=C:\\users\\a b\\x.exe",
    ]

    func testOnlyUbisoftConnectLeft() {
        XCTAssertEqual(LauncherCompanions.onlyCompanionsLeft(commands: wine + ubisoft), ["upc.exe", "uplaywebcore.exe"])
    }

    func testGameStillRunning() {
        let game = "Z:\\Users\\me\\Library\\Application Support\\Steam\\steamapps\\common\\Tom Clancy's The Division\\TheDivision.exe "
        XCTAssertEqual(LauncherCompanions.onlyCompanionsLeft(commands: wine + ubisoft + [game]), [])
    }

    func testGameStarterKeepsThePrefix() {
        let starter = "C:\\Program Files (x86)\\Ubisoft\\Ubisoft Game Launcher\\UbisoftGameLauncher.exe -gamelauncher_wait_handle 1648"
        XCTAssertEqual(LauncherCompanions.onlyCompanionsLeft(commands: ubisoft + [starter]), [])
    }

    func testSteamHelperKeepsThePrefix() {
        let helper = "C:\\Program Files (x86)\\Steam\\steam.exe Z:\\games\\thedivision.exe -uplay_steam_mode "
        XCTAssertEqual(LauncherCompanions.onlyCompanionsLeft(commands: ubisoft + [helper]), [])
    }

    func testNothingButWine() {
        XCTAssertEqual(LauncherCompanions.onlyCompanionsLeft(commands: wine), [])
    }

    func testCommonNamesNeedTheirFolder() {
        XCTAssertEqual(LauncherCompanions.onlyCompanionsLeft(commands: ["C:\\Games\\Foo\\launcher.exe"]), [])
        XCTAssertEqual(LauncherCompanions.onlyCompanionsLeft(
            commands: ["C:\\Program Files\\Rockstar Games\\Launcher\\Launcher.exe -minmodeApp=rdr2"]), ["launcher.exe"])
    }
}
