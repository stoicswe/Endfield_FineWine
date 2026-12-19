import AppKit
import FineWineCore

/// The "Add Programs from the VM" sheet, for one prefix on a runner.
struct RunnerProgramsRequest: Identifiable {
    let id: UUID
}

/// The loading window of one run command on a runner, touched on the main actor only.
@MainActor
private final class RunnerLaunchStatus: @unchecked Sendable {
    var window = RunnerLoadingWindow()
    var token: UUID?
}

/// Prefixes on a runner runtime (a Seemless VM; runner contract §2A).
extension AppModel {
    /// Whether the prefix runs its programs through a runner, from the runtimes already listed.
    func isOnRunner(_ prefix: Prefix) -> Bool {
        guard let id = prefix.metadata.runtimeID else { return false }
        if let runtime = runtimes.first(where: { $0.id == id }) { return runtime.isRunner }
        return prefix.metadata.runnerTarget != nil || prefix.metadata.programs.contains { $0.runnerKey != nil }
    }

    /// Usable Wine runtimes only: for what needs Wine (a prefix made for an opened file, a bottle).
    var usableWineRuntimes: [WineRuntime] { usableRuntimes.filter { !$0.isRunner } }

    /// What a run command on a runner says while it runs: the loading window while the VM gets
    /// ready (§2A.12: only for a `vm:` line other than `ready`; closed at `ready` or the end),
    /// and an alert when the runner could not run it.
    func runnerEvents(starting name: String) -> @Sendable (RunnerEvent) -> Void {
        let status = RunnerLaunchStatus()
        let title = tr("runner.starting_title", name)
        let alertTitle = tr("dialog.err_prog_start", name)
        return { event in
            Task { @MainActor in
                switch event {
                case .progress(let progress):
                    switch status.window.take(progress) {
                    case .show(let message): status.token = StatusSplash.shared.show(title: title, message: message)
                    case .update(let message): StatusSplash.shared.update(status.token, message: message)
                    case .close: StatusSplash.shared.hide(status.token)
                    case .none: break
                    }
                case .ended(_, let message):
                    if status.window.end() == .close { StatusSplash.shared.hide(status.token) }
                    if let message {
                        AppModel.shared.alert = AppAlert(title: alertTitle, message: message)
                        AppModel.shared.openMainWindow()
                    }
                }
            }
        }
    }

    /// The targets (VMs) a runner offers, asked off the main thread.
    func runnerTargets(for runtime: WineRuntime) async -> Result<[RunnerTarget], Error> {
        let service = UncheckedBox(service)
        return await Task.detached(priority: .userInitiated) {
            Result { try service.value.runnerTargets(for: runtime) }
        }.value
    }

    func setRunnerTarget(_ target: String?, for prefix: Prefix) {
        do { replace(try service.setRunnerTarget(target, for: self.prefix(prefix.id) ?? prefix)) }
        catch { show(error, title: tr("dialog.err_settings_save")) }
    }

    /// The programs installed in the prefix's VM (may start it), asked off the main thread.
    func runnerPrograms(in prefix: Prefix) async -> Result<[RunnerProgram], Error> {
        let service = UncheckedBox(service)
        return await Task.detached(priority: .userInitiated) {
            Result { try service.value.runnerPrograms(in: prefix) }
        }.value
    }

    func addRunnerPrograms(_ programs: [RunnerProgram], to prefix: Prefix) {
        do {
            let result = try service.addRunnerPrograms(programs, to: self.prefix(prefix.id) ?? prefix)
            replace(result.prefix)
            iconRevision += 1
        } catch { show(error, title: tr("runner.programs_err")) }
    }
}
