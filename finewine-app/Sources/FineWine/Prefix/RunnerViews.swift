import FineWineCore
import SwiftUI

/// Picks the target (VM) a prefix on a runner runs its programs in, from `runner targets`.
struct RunnerTargetPicker: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let runtime: WineRuntime
    @Binding var selection: String?
    @State private var targets: [RunnerTarget]?
    @State private var error: String?

    var body: some View {
        Row(label: l10n.tr("runner.target_label"), detail: error ?? l10n.tr("runner.target_help")) {
            if let targets {
                Picker(l10n.tr("runner.target_label"), selection: $selection) {
                    if selection == nil { Text(l10n.tr("runner.target_none")).tag(String?.none) }
                    ForEach(targets) { target in
                        Text(target.isAvailable ? target.name : l10n.tr("runner.target_unavailable", target.name, target.note ?? target.state))
                            .tag(Optional(target.id))
                    }
                    // A target the runner no longer lists stays shown, so the choice isn't lost silently.
                    if let selection, !targets.contains(where: { $0.id == selection }) {
                        Text(selection).tag(Optional(selection))
                    }
                }
                .labelsHidden()
                .fixedSize()
            } else {
                ProgressView().controlSize(.small).help(l10n.tr("runner.target_loading", runtime.name))
            }
        }
        .task(id: runtime.id) {
            targets = nil
            switch await model.runnerTargets(for: runtime) {
            case .success(let list):
                targets = list
                error = nil
                // The only usable target is taken for a prefix that has none yet.
                let usable = list.filter(\.isAvailable)
                if selection == nil, usable.count == 1 { selection = usable[0].id }
            case .failure(let failure):
                targets = []
                error = l10n.tr("runner.targets_err") + ": " + failure.localizedDescription
            }
        }
    }
}

/// Lists the programs installed in a runner prefix's VM and adds the ones chosen.
struct RunnerProgramsSheet: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Environment(\.dismiss) private var dismiss
    let prefixID: UUID
    @State private var programs: [RunnerProgram]?
    @State private var chosen: Set<String> = []
    @State private var error: String?
    @State private var target: String?

    private var prefix: Prefix? { model.prefix(prefixID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l10n.tr("runner.programs_title", prefix?.name ?? "")).font(.title2.weight(.semibold))
            if let prefix, let runtime = model.runtimes.first(where: { $0.id == prefix.metadata.runtimeID && $0.isRunner }) {
                RunnerTargetPicker(runtime: runtime, selection: Binding(get: { target ?? prefix.metadata.runnerTarget }, set: { new in
                    target = new
                    if new != prefix.metadata.runnerTarget { model.setRunnerTarget(new, for: prefix) }
                }))
            }
            Group {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let programs {
                    if programs.isEmpty {
                        Text(l10n.tr("runner.programs_none")).foregroundStyle(.secondary)
                    } else {
                        List(programs) { program in
                            Toggle(isOn: Binding(get: { chosen.contains(program.key) },
                                                 set: { if $0 { chosen.insert(program.key) } else { chosen.remove(program.key) } })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(program.name)
                                    Text(program.path.isEmpty ? l10n.tr("runner.programs_store") : program.path)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                            }
                        }
                        .frame(minHeight: 260)
                    }
                } else if prefix?.metadata.runnerTarget != nil {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(l10n.tr("runner.programs_loading")).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                Spacer()
                Button(l10n.tr("app.cancel")) { dismiss() }
                    .fwButton()
                    .keyboardShortcut(.cancelAction)
                Button(l10n.tr("runner.programs_add")) {
                    if let prefix, let programs { model.addRunnerPrograms(programs.filter { chosen.contains($0.key) }, to: prefix) }
                    dismiss()
                }
                .fwProminentButton()
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 520)
        .task(id: prefix?.metadata.runnerTarget) {
            guard let prefix, prefix.metadata.runnerTarget != nil else { return }
            programs = nil
            error = nil
            switch await model.runnerPrograms(in: prefix) {
            case .success(let list):
                programs = list
                let known = Set(prefix.metadata.programs.compactMap(\.runnerKey))
                chosen = Set(list.map(\.key)).subtracting(known).intersection(chosen)
            case .failure(let failure):
                error = l10n.tr("runner.programs_err") + ": " + failure.localizedDescription
            }
        }
    }
}
