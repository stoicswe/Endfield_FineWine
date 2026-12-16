import XCTest
@testable import FineWineCore

final class RedistributableInstallerTests: XCTestCase {

    private func makeFakePE(is32Bit: Bool = true) -> Data {
        var data = Data(count: 128)
        data[0] = 0x4D // 'M'
        data[1] = 0x5A // 'Z'
        data[0x3C] = 0x40 // PE header offset = 64
        data[0x40] = 0x50 // 'P'
        data[0x41] = 0x45 // 'E'
        let machine: [UInt8] = is32Bit ? [0x4C, 0x01] : [0x64, 0x86]
        data[0x44] = machine[0]
        data[0x45] = machine[1]
        return data
    }

    private func make32BitCapableRuntime(in sandbox: Sandbox, id: String = "rt-32") -> WineRuntime {
        let manifest = RuntimeManifest(
            id: id, name: "FineWine Test", version: "1.0",
            wineVersion: "11.0", architecture: "arm64",
            graphics: ["dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: ["d3d11": "n"])]
        )
        let dir = sandbox.makeRuntime(manifest: manifest)
        sandbox.write(Data(), to: dir.appendingPathComponent("lib/wine/i386-windows/ntdll.dll"))
        sandbox.write(Data(), to: dir.appendingPathComponent("lib/wine/aarch64-windows/xtajit.dll"))
        let store = RuntimeStore(paths: sandbox.paths)
        return try! store.installManaged(from: dir)
    }

    private func make64BitOnlyRuntime(in sandbox: Sandbox, id: String = "rt-64") -> WineRuntime {
        let manifest = RuntimeManifest(
            id: id, name: "64-bit Only", version: "1.0",
            wineVersion: "11.0", architecture: "arm64",
            graphics: ["dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: ["d3d11": "n"])]
        )
        let dir = sandbox.makeRuntime(manifest: manifest)
        let store = RuntimeStore(paths: sandbox.paths)
        return try! store.installManaged(from: dir)
    }

    func testDetectsProvidedRedistributablesAndVCRedist() {
        XCTAssertTrue(RedistributableInstaller.isProvidedRedistributable(URL(fileURLWithPath: "/tmp/VC_redist.x64.exe")))
        XCTAssertTrue(RedistributableInstaller.isProvidedRedistributable(URL(fileURLWithPath: "/tmp/vcredist_x86.EXE")))
        XCTAssertTrue(RedistributableInstaller.isProvidedRedistributable(URL(fileURLWithPath: "/tmp/dxsetup.exe")))
        XCTAssertFalse(RedistributableInstaller.isProvidedRedistributable(URL(fileURLWithPath: "/tmp/game_setup.exe")))
        XCTAssertFalse(RedistributableInstaller.isProvidedRedistributable(URL(fileURLWithPath: "/tmp/vc_redist.x64.msi")))

        XCTAssertTrue(RedistributableInstaller.isVCRedist(URL(fileURLWithPath: "/tmp/VC_redist.x64.exe")))
        XCTAssertTrue(RedistributableInstaller.isVCRedist(URL(fileURLWithPath: "/tmp/vcredist_x86.exe")))
        XCTAssertFalse(RedistributableInstaller.isVCRedist(URL(fileURLWithPath: "/tmp/dxsetup.exe")))
    }

    func testLaunchPlanSetsNoStandInForRedistributableExecutable() throws {
        let sandbox = Sandbox()
        let runtime = make32BitCapableRuntime(in: sandbox)
        let service = PrefixService(paths: sandbox.paths, runner: RecordingRunner())
        let prefix = try service.createPrefix(name: "Game", runtime: runtime)
        let planner = LaunchPlanner(runtime: runtime, prefix: prefix)

        let redistPlan = try planner.plan(forExecutableAt: URL(fileURLWithPath: "/tmp/vc_redist.x64.exe"))
        XCTAssertEqual(redistPlan.environment[RedistributableInstaller.noStandInVariable], "1")

        let normalPlan = try planner.plan(forExecutableAt: URL(fileURLWithPath: "/tmp/game_installer.exe"))
        XCTAssertNil(normalPlan.environment[RedistributableInstaller.noStandInVariable])
    }

    func testEnsureDownloadedCachesValidExecutableAndRejectsInvalid() throws {
        let sandbox = Sandbox()
        let cacheDir = sandbox.root.appendingPathComponent("Cache", isDirectory: true)
        final class Counter: @unchecked Sendable { var value = 0 }
        let downloadCount = Counter()
        let pe = makeFakePE()

        let installer = RedistributableInstaller { _, destination in
            downloadCount.value += 1
            try pe.write(to: destination)
        }

        let first = try installer.ensureDownloaded(.vcRedistX64, cacheDirectory: cacheDir)
        XCTAssertEqual(downloadCount.value, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))

        // Second call reuses the cached file without downloading again.
        let second = try installer.ensureDownloaded(.vcRedistX64, cacheDirectory: cacheDir)
        XCTAssertEqual(downloadCount.value, 1)
        XCTAssertEqual(first, second)

        let badInstaller = RedistributableInstaller { _, destination in
            try Data("not-an-exe".utf8).write(to: destination)
        }
        XCTAssertThrowsError(try badInstaller.ensureDownloaded(.vcRedistX86, cacheDirectory: cacheDir))
    }

    func testInstallRedistributableRunsQuietlyWithStandInDisabledAndPreservesOverrides() throws {
        let sandbox = Sandbox()
        let runtime = make32BitCapableRuntime(in: sandbox)
        let runner = RecordingRunner()
        var service = PrefixService(paths: sandbox.paths, runner: runner)
        let pe = makeFakePE()
        service.redistributableInstaller = RedistributableInstaller { _, destination in
            try pe.write(to: destination)
        }

        var prefix = try service.createPrefix(name: "Game", runtime: runtime)
        // Existing user overrides should be preserved, and Wine's ARM64EC builtins should not
        // be forced to native,builtin (which would fail to load in x64 processes).
        prefix.metadata.settings.dllOverrides = [DLLOverride(name: "msvcp140", order: .native)]
        try service.prefixes.save(prefix)

        runner.ran.removeAll()
        let updated = try service.installRedistributable(.vcRedistX64, in: prefix)

        let installPlan = try XCTUnwrap(runner.ran.first)
        XCTAssertEqual(installPlan.environment[RedistributableInstaller.noStandInVariable], "1")
        XCTAssertTrue(installPlan.arguments.contains("/install"))
        XCTAssertTrue(installPlan.arguments.contains("/quiet"))
        XCTAssertTrue(installPlan.arguments.contains("/norestart"))

        XCTAssertEqual(updated.metadata.settings.dllOverrides.count, 2)
        XCTAssertEqual(updated.metadata.settings.dllOverrides.first {
            DLLOverride.normalizedName($0.name) == "msvcp140"
        }?.order, .native)
        XCTAssertEqual(updated.metadata.settings.dllOverrides.first {
            DLLOverride.normalizedName($0.name) == "vcruntime140_1"
        }?.order, .nativeThenBuiltin)
    }

    func testInstallRedistributableAcceptsRebootAndAlreadyInstalledExitCodes() throws {
        let sandbox = Sandbox()
        let runtime = make32BitCapableRuntime(in: sandbox)
        let runner = RecordingRunner()
        var service = PrefixService(paths: sandbox.paths, runner: runner)
        let pe = makeFakePE()
        service.redistributableInstaller = RedistributableInstaller { _, destination in
            try pe.write(to: destination)
        }

        let prefix = try service.createPrefix(name: "Game", runtime: runtime)

        runner.status = { plan in plan.arguments.contains("/install") ? 3010 : 0 }
        XCTAssertNoThrow(try service.installRedistributable(.vcRedistX64, in: prefix))

        runner.status = { plan in plan.arguments.contains("/install") ? 1638 : 0 }
        XCTAssertNoThrow(try service.installRedistributable(.vcRedistX64, in: prefix))

        runner.status = { plan in plan.arguments.contains("/install") ? 1 : 0 }
        XCTAssertThrowsError(try service.installRedistributable(.vcRedistX64, in: prefix))
    }

    func testInstallRedistributableRejects64BitOnlyRuntime() throws {
        let sandbox = Sandbox()
        let runtime = make64BitOnlyRuntime(in: sandbox)
        var service = PrefixService(paths: sandbox.paths, runner: RecordingRunner())
        let pe = makeFakePE()
        service.redistributableInstaller = RedistributableInstaller { _, destination in
            try pe.write(to: destination)
        }
        let prefix = try service.createPrefix(name: "Game", runtime: runtime)

        XCTAssertThrowsError(try service.installRedistributable(.vcRedistX64, in: prefix))
    }

    func testIsInstalledReadsSystemRegistry() throws {
        let sandbox = Sandbox()
        let runtime = make32BitCapableRuntime(in: sandbox)
        let service = PrefixService(paths: sandbox.paths, runner: RecordingRunner())
        let prefix = try service.createPrefix(name: "Game", runtime: runtime)

        XCTAssertFalse(service.isRedistributableInstalled(.vcRedistX64, in: prefix))

        let reg = """
        WINE REGISTRY Version 2

        [Software\\\\Microsoft\\\\VisualStudio\\\\14.0\\\\VC\\\\Runtimes\\\\X64] 1700000000
        "Installed"=dword:00000001
        """
        sandbox.write(reg, to: prefix.directory.appendingPathComponent("system.reg"))
        XCTAssertTrue(service.isRedistributableInstalled(.vcRedistX64, in: prefix))
        XCTAssertFalse(service.isRedistributableInstalled(.vcRedistX86, in: prefix))
    }
}
