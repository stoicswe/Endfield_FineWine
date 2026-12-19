import AppKit
import FineWineCore
import SwiftUI

/// What Play does with a Steam game and the tool it should start with: play at once when the
/// tool stays, ask before quitting Steam to change it, or stop when Steam could not start the
/// game with FineWine because of its launch options.
@MainActor
final class SteamPlayController: ObservableObject {
    struct Change: Identifiable {
        let appID: String
        let name: String
        let tool: String
        var id: String { "\(appID)|\(tool)" }
    }

    @Published var confirming: Change?
    @Published var blocked: SteamClient.LaunchOptionProblem?

    func play(appID: String, name: String, tool: String, model: AppModel) {
        let client = model.steamClient
        let current = SteamToolChoice(client: client).tool(for: appID) ?? ""
        if tool == SteamTool.name, let problem = client.launchOptionProblem(appID: appID) {
            blocked = problem
        } else if tool == current {
            model.playInSteam(appID: appID, tool: tool.isEmpty ? nil : tool)
        } else {
            confirming = Change(appID: appID, name: name, tool: tool)
        }
    }
}

/// The "Play with" submenu of a Steam game's tile: Steam's default and each compatibility
/// tool, the game's current one ticked. The same choice as the game's Properties →
/// Compatibility in Steam, without going there.
struct SteamPlayWithMenu: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let appID: String
    let name: String
    @ObservedObject var controller: SteamPlayController

    var body: some View {
        let client = model.steamClient
        let current = SteamToolChoice(client: client).tool(for: appID) ?? ""
        let tools = client.compatibilityTools
        Menu(l10n.tr("steam.play_with")) {
            item(l10n.tr("steam.games_default"), tool: "", current: current)
            ForEach(tools, id: \.name) { item($0.displayName, tool: $0.name, current: current) }
            if !current.isEmpty, !tools.contains(where: { $0.name == current }) { item(current, tool: current, current: current) }
        }
        .disabled(model.steamBusy)
    }

    private func item(_ label: String, tool: String, current: String) -> some View {
        Toggle(label, isOn: Binding(get: { tool == current },
                                    set: { _ in controller.play(appID: appID, name: name, tool: tool, model: model) }))
    }
}

extension View {
    /// The questions Play may ask about a Steam game: quitting Steam to change its tool, or why
    /// it would not start with FineWine.
    func steamPlayDialogs(_ controller: SteamPlayController) -> some View {
        modifier(SteamPlayDialogs(controller: controller))
    }
}

private struct SteamPlayDialogs: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @ObservedObject var controller: SteamPlayController

    func body(content: Content) -> some View {
        content
            .alert(l10n.tr("steam.play_blocked_title", controller.blocked?.name ?? ""),
                   isPresented: Binding(get: { controller.blocked != nil }, set: { if !$0 { controller.blocked = nil } })) {
                Button(l10n.tr("app.ok")) { controller.blocked = nil }
            } message: {
                let first = controller.blocked?.options.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
                Text(l10n.tr("steam.play_blocked_message", first))
            }
            .confirmationDialog(l10n.tr("steam.play_confirm_title", controller.confirming?.name ?? ""),
                                isPresented: Binding(get: { controller.confirming != nil }, set: { if !$0 { controller.confirming = nil } })) {
                Button(l10n.tr("steam.play_confirm_ok")) {
                    if let change = controller.confirming {
                        model.playInSteam(appID: change.appID, tool: change.tool.isEmpty ? nil : change.tool)
                    }
                }
            } message: {
                let change = controller.confirming
                let name = model.steamClient.compatibilityTools.first { $0.name == change?.tool }?.displayName
                let setsAside = change.map {
                    SteamToolChoice(client: model.steamClient).setsAsideOtherPrefix(for: $0.appID, to: $0.tool.isEmpty ? nil : $0.tool)
                } ?? false
                Text(l10n.tr("steam.play_confirm_message", name ?? l10n.tr("steam.games_default"))
                     + (setsAside ? "\n\n" + l10n.tr("steam.play_confirm_set_aside") : ""))
            }
    }
}

/// A Steam game on Home that has no FineWine prefix yet (it gets one, and a program tile, on
/// its first FineWine launch). Looks and behaves like a program tile: a click plays it from
/// Steam with its current tool; the right-click menu picks another tool.
struct SteamGameTile: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let game: SteamClient.InstalledGame
    @StateObject private var controller = SteamPlayController()
    @State private var hovering = false

    var body: some View {
        let client = model.steamClient
        let current = SteamToolChoice(client: client).tool(for: game.appID) ?? ""
        let toolName = current.isEmpty ? l10n.tr("steam.games_default")
            : client.compatibilityTools.first { $0.name == current }?.displayName ?? current
        Button {
            controller.play(appID: game.appID, name: game.name, tool: current, model: model)
        } label: {
            VStack(spacing: 6) {
                SteamArtwork(url: client.artwork(appID: game.appID), size: 64)
                    .overlay(alignment: .bottomTrailing) {
                        if hovering {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 22))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Look.wine)
                                .shadow(radius: 3)
                                .offset(x: 6, y: 6)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                Text(game.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.vertical, 10).padding(.horizontal, 6)
            .background(hovering ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(.snappy(duration: 0.15)) { hovering = inside } }
        .help(l10n.tr("steam.tile_help", game.name, toolName))
        .disabled(model.steamBusy)
        .contextMenu {
            Button(l10n.tr("app.play")) { controller.play(appID: game.appID, name: game.name, tool: current, model: model) }
            SteamPlayWithMenu(appID: game.appID, name: game.name, controller: controller)
        }
        .steamPlayDialogs(controller)
    }
}

/// A Steam game's picture from Steam's own cache, cut to the shape of a program icon; the
/// program placeholder when Steam has none.
private struct SteamArtwork: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        if let url, let image = NSImage(contentsOf: url) {
            // Inset like a Mac app icon's artwork (about 80 % of its square), so it lines up
            // with the program icons beside it.
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: size * 0.8, height: size * 0.8, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
                .frame(width: size, height: size)
        } else {
            ProgramIcon(shortcutPath: nil, size: size)
        }
    }
}
