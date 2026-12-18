import SwiftUI
import AppKit
import FineWineCore

// FineWine's look: Liquid Glass surfaces over a plain frosted window. Controls that float
// (cards, pills, buttons) are glass; content inside them stays plain so it reads clearly.

enum Look {
    static let cardRadius: CGFloat = 20
    /// The app-level colour choice, independently persisted from macOS's system accent.
    /// Keeping it here means the glass tints and prominent controls all change together rather
    /// than only recolouring one kind of button.
    static var palette: AccentPalette { AccentPalette.stored }
    static var wine: Color { palette.primary }
    static var rose: Color { palette.secondary }
    /// For symbols and small accents: wine on light backgrounds, a lighter rose on dark ones,
    /// where wine itself is too dim to read.
    static var accent: Color { Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? palette.darkAccent
            : palette.lightAccent
    }) }
}

/// FineWine's own palette. Unlike `NSColor.controlAccentColor`, this only changes FineWine and
/// does not alter the user's macOS-wide preference.
///
/// Wine is FineWine's own and the default. The others are the accent colours of Minimalist
/// (the same author's editor), by the same names. Each is one base colour there; here every
/// use needs a deep tone (a button's fill under white text, symbols on a light window) and a
/// light one (symbols on a dark window), so both are worked out from the base.
enum AccentPalette: String, CaseIterable, Identifiable {
    case wine, matcha, sakura, ai, kintsugi, hinoki, yugen, shibui, sumi, ataraxia

    static let defaultsKey = "FineWineAccentPalette"
    /// A stored name that is no longer a palette (the first set had other names) gives Wine.
    static var stored: AccentPalette {
        AccentPalette(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .wine
    }

    var id: String { rawValue }
    var name: String {
        switch self {
        case .wine: return "Wine"
        case .matcha: return "Matcha"
        case .sakura: return "Sakura"
        case .ai: return "Ai"
        case .kintsugi: return "Kintsugi"
        case .hinoki: return "Hinoki"
        case .yugen: return "Yūgen"
        case .shibui: return "Shibui"
        case .sumi: return "Sumi"
        case .ataraxia: return "Ataraxia"
        }
    }

    /// The colour as Minimalist has it (Wine: the tone its two accents are drawn from).
    var base: NSColor {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        switch self {
        case .wine: return rgb(0.62, 0.13, 0.29)
        case .matcha: return rgb(0.55, 0.72, 0.42)
        case .sakura: return rgb(0.91, 0.65, 0.71)
        case .ai: return rgb(0.36, 0.49, 0.65)
        case .kintsugi: return rgb(0.83, 0.63, 0.33)
        case .hinoki: return rgb(0.79, 0.57, 0.37)
        case .yugen: return rgb(0.48, 0.42, 0.58)
        case .shibui: return rgb(0.43, 0.64, 0.59)
        case .sumi: return rgb(0.30, 0.32, 0.36)
        case .ataraxia: return rgb(0.50, 0.62, 0.72)
        }
    }

    /// What a picker shows for the palette.
    var swatch: Color { Color(nsColor: base) }
    var primary: Color { Color(nsColor: lightAccent) }
    var secondary: Color { Color(nsColor: darkAccent) }

    private func toned(saturation: (CGFloat) -> CGFloat, brightness: (CGFloat) -> CGFloat, hueShift: CGFloat = 0) -> NSColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let hue = (h + hueShift).truncatingRemainder(dividingBy: 1)
        return NSColor(colorSpace: .sRGB, hue: hue, saturation: min(max(saturation(s), 0), 1),
                       brightness: min(max(brightness(b), 0), 1), alpha: 1)
    }

    /// Deep enough for white text on it and to read on a light window.
    var lightAccent: NSColor {
        if self == .wine { return base }
        return toned(saturation: { $0 * 1.45 }, brightness: { min($0, 0.50) })
    }
    /// Light enough to read on a dark window.
    var darkAccent: NSColor {
        if self == .wine { return NSColor(srgbRed: 0.96, green: 0.52, blue: 0.62, alpha: 1) }
        // Sumi is an ink grey: it stays a grey rather than turning into a pale blue
        if self == .sumi { return toned(saturation: { $0 }, brightness: { _ in 0.80 }) }
        return toned(saturation: { min($0, 0.50) }, brightness: { _ in 0.92 })
    }
}

/// Frosted glass that shows what is behind the window (an `NSVisualEffectView` blending behind
/// the window, as Finder's and Music's sidebars do).
struct WindowFrost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .underWindowBackground
        // Stays frosted when the window is not the key window, rather than turning opaque grey.
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The window background: plain frosted glass showing what is behind the window, with no
/// colour of its own (the user's decision, 2026-12-17: the accent glows that used to be drawn
/// here are gone). The accent stays on the glass controls and prominent buttons.
struct Backdrop: View {
    var body: some View {
        WindowFrost()
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

// MARK: Liquid Glass
//
// FineWine runs on macOS 26 and later (the user's decision, 2026-11-17), so it uses Liquid Glass
// throughout. Every use of glass goes through these few helpers, so its look is set in one place.

extension View {
    /// A glass card around the view.
    func glassCard(padding: CGFloat = 16, tint: Color? = nil, interactive: Bool = false) -> some View {
        self
            .padding(padding)
            .fwGlass(tint: tint.map { $0.opacity(0.22) }, interactive: interactive,
                     in: RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous))
    }

    /// Liquid Glass in `shape`.
    func fwGlass<S: Shape>(tint: Color? = nil, interactive: Bool = false, in shape: S) -> some View {
        self.glassEffect(Self.fwGlassKind(tint: tint, interactive: interactive), in: shape)
    }

    private static func fwGlassKind(tint: Color?, interactive: Bool) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }

    /// A glass button. Plain glass whatever the accent: the window's tint would fill it with
    /// the accent's light tone, next to prominent buttons in its deep one.
    func fwButton() -> some View { self.buttonStyle(.glass).tint(nil) }

    /// A prominent glass button, in the accent's deep tone everywhere.
    func fwProminentButton() -> some View { self.buttonStyle(.glassProminent).tint(Look.wine) }
}

/// Groups glass shapes so they blend into each other.
struct FWGlassContainer<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        GlassEffectContainer(spacing: spacing) { content() }
    }
}

/// A titled glass card, used for each group of settings.
struct Card<Content: View>: View {
    let title: String
    var symbol: String?
    var footnote: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(title).font(.headline)
            } icon: {
                if let symbol { Image(systemName: symbol).foregroundStyle(Look.accent) }
            }
            content()
            if let footnote {
                Text(footnote).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

/// A label on the left and a control on the right. When the control is so wide that the label
/// would be squeezed into a narrow column (a menu showing a long choice, a long translation),
/// the control goes on a line of its own under the label, at the trailing edge.
struct Row<Content: View>: View {
    let label: String
    var detail: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        LabelControlLayout {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            content()
        }
    }
}

/// Lays out a label (first subview) and a control (second): side by side, baselines aligned,
/// while the label keeps a readable width; otherwise the control under the label.
struct LabelControlLayout: Layout {
    /// The narrowest the label column may get beside the control (less when the label needs less).
    var minimumLabelWidth: CGFloat = 240
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 8

    private struct Plan {
        var sideBySide: Bool
        var labelSize: CGSize
        var controlSize: CGSize
        var labelBaseline: CGFloat
        var controlBaseline: CGFloat
    }

    private func plan(_ width: CGFloat?, _ subviews: Subviews) -> Plan? {
        guard subviews.count >= 2 else { return nil }
        let label = subviews[0], control = subviews[1]
        let controlSize = control.sizeThatFits(.unspecified)
        let labelIdeal = label.sizeThatFits(.unspecified).width
        let total = width ?? (labelIdeal + spacing + controlSize.width)
        let room = total - controlSize.width - spacing
        if room >= min(labelIdeal, minimumLabelWidth) {
            let proposal = ProposedViewSize(width: room, height: nil)
            let labelSize = label.sizeThatFits(proposal)
            return Plan(sideBySide: true, labelSize: labelSize, controlSize: controlSize,
                        labelBaseline: label.dimensions(in: proposal)[.firstTextBaseline],
                        controlBaseline: control.dimensions(in: .unspecified)[.firstTextBaseline])
        }
        let proposal = ProposedViewSize(width: total, height: nil)
        return Plan(sideBySide: false, labelSize: label.sizeThatFits(proposal),
                    controlSize: CGSize(width: min(controlSize.width, total), height: controlSize.height),
                    labelBaseline: 0, controlBaseline: 0)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let p = plan(proposal.width, subviews) else { return .zero }
        if p.sideBySide {
            let shift = p.labelBaseline - p.controlBaseline
            let top = min(0, shift), bottom = max(p.labelSize.height, shift + p.controlSize.height)
            return CGSize(width: proposal.width ?? p.labelSize.width + spacing + p.controlSize.width,
                          height: bottom - top)
        }
        return CGSize(width: proposal.width ?? max(p.labelSize.width, p.controlSize.width),
                      height: p.labelSize.height + lineSpacing + p.controlSize.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let p = plan(bounds.width, subviews) else { return }
        let label = subviews[0], control = subviews[1]
        if p.sideBySide {
            let shift = p.labelBaseline - p.controlBaseline
            let top = min(0, shift)
            label.place(at: CGPoint(x: bounds.minX, y: bounds.minY - top), anchor: .topLeading,
                        proposal: ProposedViewSize(width: bounds.width - p.controlSize.width - spacing, height: nil))
            control.place(at: CGPoint(x: bounds.maxX, y: bounds.minY - top + shift), anchor: .topTrailing,
                          proposal: .unspecified)
        } else {
            label.place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading,
                        proposal: ProposedViewSize(width: bounds.width, height: nil))
            control.place(at: CGPoint(x: bounds.maxX, y: bounds.minY + p.labelSize.height + lineSpacing),
                          anchor: .topTrailing, proposal: ProposedViewSize(width: p.controlSize.width, height: nil))
        }
    }
}

/// A small capsule for a state such as "Running", and every chip in a prefix's header.
/// One shape for all of them: the same font, icon size, padding and height, so a row of
/// pills lines up whatever the symbol. Colour only tints the capsule and its text.
struct Pill: View {
    let text: String
    var symbol: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text).lineLimit(1)
        }
        .foregroundStyle(tint)
        .pillChrome(tint: tint)
    }
}

extension View {
    /// The capsule every pill is drawn in. Shared so pills with a symbol, a tag's colour dot
    /// or a menu behind them stay the same height and shape.
    func pillChrome(tint: Color) -> some View {
        modifier(PillChrome(tint: tint))
    }
}

private struct PillChrome: ViewModifier {
    let tint: Color
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .frame(minHeight: height)
            .fwGlass(tint: tint.opacity(0.18), in: Capsule())
    }
}

/// A pill that opens a menu, such as where a prefix is kept or its runtime. It looks like
/// the pills beside it; only the pointer shows it can be clicked: a light wash on hover and
/// a darker one while pressed.
struct PillMenu<Items: View>: View {
    let text: String
    var symbol: String?
    var tint: Color = .secondary
    @ViewBuilder var items: () -> Items

    var body: some View {
        Menu(content: items) {
            Pill(text: text, symbol: symbol, tint: tint)
        }
        .menuStyle(.button)
        .buttonStyle(PillButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// The hover and pressed states of a clickable pill, drawn inside the pill's own capsule.
struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PillButtonBody(configuration: configuration)
    }

    private struct PillButtonBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .overlay {
                    Capsule().fill(.primary.opacity(configuration.isPressed ? 0.16 : hovering ? 0.08 : 0))
                        .allowsHitTesting(false)
                }
                .contentShape(Capsule())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// The icon for a program: its shortcut app's icon when there is one, otherwise a placeholder.
struct ProgramIcon: View {
    let shortcutPath: String?
    var size: CGFloat = 36
    // Read so the icon is looked up again when a shortcut app is made again.
    @ObservedObject private var model = AppModel.shared

    var body: some View {
        if let shortcutPath, FileManager.default.fileExists(atPath: shortcutPath) {
            Image(nsImage: ProgramIcon.image(ofShortcut: shortcutPath))
                .resizable()
                .frame(width: size, height: size)
                .id(model.iconRevision)
        } else {
            Image(systemName: "macwindow")
                .font(.system(size: size * 0.5, weight: .medium))
                .foregroundStyle(Look.accent)
                .frame(width: size, height: size)
                .fwGlass(tint: Look.wine.opacity(0.2), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
        }
    }
}

extension ProgramIcon {
    /// The shortcut app's own icon file when it has one: the system's icon for the app can
    /// be a remembered one for a while after the app was made again.
    static func image(ofShortcut path: String) -> NSImage {
        NSImage(contentsOfFile: path + "/Contents/Resources/AppIcon.icns") ?? NSWorkspace.shared.icon(forFile: path)
    }
}

/// Shown where there is nothing to list yet.
struct EmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(Look.accent)
                .frame(width: 76, height: 76)
                .fwGlass(tint: Look.wine.opacity(0.2), in: Circle())
            Text(title).font(.title2.weight(.semibold))
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .fixedSize(horizontal: false, vertical: true)
            actions()
        }
        .padding(32)
        // The sizes are stated: asked how tall it would like to be at a narrow width, the
        // message (one word a line) answered some 1650 points, a split view took that as the
        // height of its columns, and what sits at the bottom of the sidebar was pushed out
        // of the window (2026-11-21).
        .frame(minWidth: 0, idealWidth: 480, maxWidth: .infinity, minHeight: 0, idealHeight: 360, maxHeight: .infinity)
    }
}

// MARK: Tags

extension TagColor {
    /// The system colour, which adapts to light and dark mode.
    var nsColor: NSColor {
        switch self {
        case .red: return .systemRed
        case .orange: return .systemOrange
        case .yellow: return .systemYellow
        case .green: return .systemGreen
        case .mint: return .systemMint
        case .teal: return .systemTeal
        case .blue: return .systemBlue
        case .indigo: return .systemIndigo
        case .purple: return .systemPurple
        case .pink: return .systemPink
        case .brown: return .systemBrown
        case .gray: return .systemGray
        }
    }

    var color: Color { Color(nsColor: nsColor) }

    /// A filled circle for menus, which draw SwiftUI shapes and tinted symbols in one colour;
    /// an image that is not a template keeps its own.
    var menuDot: Image { menuDot(size: 10) }

    func menuDot(size side: CGFloat) -> Image {
        let size = NSSize(width: side, height: side)
        let color = nsColor
        let image = NSImage(size: size, flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = localizedName
        return Image(nsImage: image)
    }
}

/// The colour dot of a tag. Decorative: the tag's name is always beside it.
struct TagDot: View {
    let color: TagColor
    var size: CGFloat = 8

    var body: some View {
        Circle().fill(color.color).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// A tag in the prefix's header, next to the other pills. The text keeps the primary colour:
/// yellow or mint text on a light window would be hard to read.
struct TagPill: View {
    let tag: PrefixTag

    var body: some View {
        HStack(spacing: 4) {
            TagDot(color: tag.color)
            Text(tag.name).lineLimit(1)
        }
        .foregroundStyle(.primary)
        .pillChrome(tint: tag.color.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("tags.a11y_tag", tag.name))
    }
}

/// A small tag capsule for a sidebar row, where there is little room.
struct TagBadge: View {
    let tag: PrefixTag

    var body: some View {
        HStack(spacing: 3) {
            TagDot(color: tag.color, size: 6)
            Text(tag.name).lineLimit(1).truncationMode(.tail)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(maxWidth: 84, alignment: .leading)
        .background(tag.color.color.opacity(0.15), in: Capsule())
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Lays its views out in rows, starting a new row when the next view doesn't fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), anchor: .topLeading,
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct FlowRow { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [FlowRow] {
        var rows: [FlowRow] = []
        var current = FlowRow()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.items.isEmpty ? size.width : current.width + spacing + size.width
            if !current.items.isEmpty, needed > width {
                rows.append(current)
                current = FlowRow()
            }
            current.width = current.items.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.items.append(index)
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}
