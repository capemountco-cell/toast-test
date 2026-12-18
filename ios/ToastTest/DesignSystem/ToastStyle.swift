import SwiftUI
import POSCore

/// Visual tokens matching the Toast POS "new POS experience" (dark and light modes), so trainees
/// see the same layout, colors, and button placement they will use on the floor.
/// See docs/toast-pos-reference.md for the source screens.
enum POSAppearance: String, CaseIterable, Identifiable {
    case dark, light
    var id: String { rawValue }
    var label: String { self == .dark ? "Dark" : "Light" }
    static let storageKey = "pos.appearance"
}

struct POSColors {
    var isDark: Bool
    var screen: Color          // full-screen background behind panes
    var pane: Color            // check-details card / list cards
    var paneHeader: Color      // group header rows inside the check ("Entree")
    var chip: Color            // pill buttons (Set tab name, Dining option, Hold/Stay/Send)
    var tile: Color            // neutral tiles / keypad keys
    var tileAlt: Color         // quick-cash keys, secondary keys
    var text: Color
    var textDim: Color
    var divider: Color
    var primary: Color         // app accent (Pay, Done, Go, Card)
    var primaryText: Color
    var outline: Color         // outlined buttons (Fast $$, Discount, Print)
    var selectedRow: Color
    var unpaidRow: Color       // check items on the payment screen
    var sentRow: Color         // handheld: sent items tint
    var testMode: Color
    var success: Color
    var danger: Color

    static let dark = POSColors(
        isDark: true, screen: Color(hex: 0x000000), pane: Color(hex: 0x24272E), paneHeader: Color(hex: 0x2E323A),
        chip: Color(hex: 0x353A44), tile: Color(hex: 0x5C5F66), tileAlt: Color(hex: 0x2C2F35),
        text: .white, textDim: Color(hex: 0xB4B8C0), divider: Color(hex: 0x3A3F48),
        primary: Color(hex: 0xF26722), primaryText: .white, outline: Color(hex: 0xF5874D),
        selectedRow: Color(hex: 0x5A3A26), unpaidRow: Color(hex: 0x4A4320), sentRow: Color(hex: 0x2F4A2A),
        testMode: Color(hex: 0xA2423D), success: Color(hex: 0x5BBE6A), danger: Color(hex: 0xE5675F))

    static let light = POSColors(
        isDark: false, screen: Color(hex: 0xE2E2E2), pane: .white, paneHeader: Color(hex: 0xF1F1F1),
        chip: Color(hex: 0xEDEDED), tile: .white, tileAlt: Color(hex: 0xC9C9C9),
        text: Color(hex: 0x1F1F1F), textDim: Color(hex: 0x6B6B6B), divider: Color(hex: 0xDADADA),
        primary: Color(hex: 0xD9561A), primaryText: .white, outline: Color(hex: 0xC94F12),
        selectedRow: Color(hex: 0xFCE3D3), unpaidRow: Color(hex: 0xFBF0B5), sentRow: Color(hex: 0xC9EBB8),
        testMode: Color(hex: 0xA2423D), success: Color(hex: 0x2E8B3A), danger: Color(hex: 0xC33B33))

    /// Menu / group tile colors. Dark mode uses deep muted fills with white text ,
    /// light mode uses pastel fills with dark text .
    func tileFill(_ c: TileColor) -> Color {
        if isDark {
            switch c {
            case .orange: return Color(hex: 0x9A5A22)
            case .red: return Color(hex: 0x6E2C24)
            case .pink: return Color(hex: 0x7A3556)
            case .purple: return Color(hex: 0x4B2C6B)
            case .indigo: return Color(hex: 0x3A3A7A)
            case .blue: return Color(hex: 0x2C3E66)
            case .teal: return Color(hex: 0x1F5A57)
            case .green: return Color(hex: 0x3D5A2A)
            case .olive: return Color(hex: 0x55592A)
            case .brown: return Color(hex: 0x5C3B28)
            case .gray: return Color(hex: 0x5A5A5A)
            case .slate: return Color(hex: 0x2E3440)
            }
        }
        switch c {
        case .orange: return Color(hex: 0xF6D9B8)
        case .red: return Color(hex: 0xE57D70)
        case .pink: return Color(hex: 0xF6E1E4)
        case .purple: return Color(hex: 0xE6DCF5)
        case .indigo: return Color(hex: 0xD3D6F2)
        case .blue: return Color(hex: 0x86A8DF)
        case .teal: return Color(hex: 0xCDEBE8)
        case .green: return Color(hex: 0xDDF2CF)
        case .olive: return Color(hex: 0xF7F2B5)
        case .brown: return Color(hex: 0xE9D3BF)
        case .gray: return Color(hex: 0xD3D3D3)
        case .slate: return Color(hex: 0xDDE9F5)
        }
    }
}

private struct POSColorsKey: EnvironmentKey { static let defaultValue = POSColors.dark }

extension EnvironmentValues {
    var pos: POSColors {
        get { self[POSColorsKey.self] }
        set { self[POSColorsKey.self] = newValue }
    }
}

/// Injects the chosen POS appearance (dark by default, like most Toast terminals).
struct POSAppearanceModifier: ViewModifier {
    @AppStorage(POSAppearance.storageKey) private var appearance = POSAppearance.dark.rawValue
    func body(content: Content) -> some View {
        let isDark = appearance != POSAppearance.light.rawValue
        content
            .environment(\.pos, isDark ? .dark : .light)
            .preferredColorScheme(isDark ? .dark : .light)
    }
}

extension View {
    func posAppearance() -> some View { modifier(POSAppearanceModifier()) }
}

// MARK: - Building blocks

/// Rounded rectangular button used throughout the Toast UI (Hold/Stay/Send, keypad keys, payment types).
struct POSKey: ButtonStyle {
    enum Kind { case neutral, alt, primary, outline, chip, clear, danger, key }
    var kind: Kind = .neutral
    var height: CGFloat = 52
    var alignment: Alignment = .center
    @Environment(\.pos) private var c
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = {
            switch kind {
            case .neutral: return c.chip
            case .alt: return c.tileAlt
            case .primary: return c.primary
            case .outline, .clear: return .clear
            case .chip: return c.chip
            case .danger: return c.danger
            case .key: return c.tile
            }
        }()
        let fg: Color = {
            switch kind {
            case .primary: return c.primaryText
            case .outline: return c.outline
            case .danger: return .white
            default: return c.text
            }
        }()
        return configuration.label
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(fg)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: height, alignment: alignment)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(kind == .outline ? c.outline : .clear, lineWidth: 1.5))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

extension View {
    func posKey(_ kind: POSKey.Kind = .neutral, height: CGFloat = 52, alignment: Alignment = .center) -> some View {
        buttonStyle(POSKey(kind: kind, height: height, alignment: alignment))
    }
}

/// Small rounded "pill" used in the check header (Set tab name, Dining option, server, guests).
struct POSPill: View {
    var icon: String?
    var title: String
    var action: () -> Void
    @Environment(\.pos) private var c
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 14)) }
                Text(title).font(.system(size: 15)).lineLimit(1)
            }
            .foregroundStyle(c.text)
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 6).fill(c.chip))
        }
        .buttonStyle(.plain)
    }
}

/// Menu / group / item tile: label bottom-left, no price, colored fill, thick outline when selected.
struct POSTile: View {
    var title: String
    var fill: Color
    var selected = false
    var badge: String? = nil
    var disabled = false
    var height: CGFloat = 64
    var action: () -> Void
    @Environment(\.pos) private var c

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 5).fill(disabled ? c.tileAlt : fill)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(disabled ? c.textDim : c.text)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                if let badge {
                    Text(badge).font(.system(size: 11, weight: .bold)).foregroundStyle(c.text)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(c.screen.opacity(0.6)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(4)
                }
            }
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? c.text.opacity(0.85) : .clear, lineWidth: 3))
            .shadow(color: .black.opacity(c.isDark ? 0 : 0.12), radius: 1, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tile.\(title)")
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// "All checks · Switch user · ⋮" bar that sits at the top right of every terminal screen.
struct POSTopActions: View {
    var showAllChecks = true
    var showNewOrder = false
    var onNewOrder: () -> Void = {}
    @Environment(POSStore.self) private var store
    @Environment(Navigator.self) private var nav
    @Environment(\.pos) private var c

    var body: some View {
        HStack(spacing: 22) {
            if showNewOrder {
                Button(action: onNewOrder) { Label("New order", systemImage: "plus") }
                    .accessibilityIdentifier("top.newOrder")
            }
            if showAllChecks {
                Button { nav.go(.checks) } label: { Label("All checks", systemImage: "list.bullet.rectangle.portrait") }
                    .accessibilityIdentifier("top.allChecks")
            }
            Button { nav.switchUser(store) } label: { Label("Switch user", systemImage: "arrow.left.arrow.right") }
                .accessibilityIdentifier("top.switchUser")
            POSMainMenu()
        }
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(c.text)
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
    }
}

/// The main overflow menu (⋮, top-right): modes and back-office screens.
struct POSMainMenu: View {
    @Environment(POSStore.self) private var store
    @Environment(Navigator.self) private var nav
    @Environment(\.pos) private var c
    @AppStorage(POSAppearance.storageKey) private var appearance = POSAppearance.dark.rawValue

    var body: some View {
        Menu {
            Section {
                Button { nav.go(.order) } label: { Label("Quick Order", systemImage: "square.grid.3x3") }
                    .accessibilityIdentifier("menu.order")
                Button { nav.go(.checks) } label: { Label("All checks", systemImage: "list.bullet.rectangle.portrait") }
                    .accessibilityIdentifier("menu.checks")
                Button { nav.go(.drawer) } label: { Label("Cash drawer", systemImage: "dollarsign.square") }
                    .accessibilityIdentifier("menu.drawer")
                Button { nav.go(.shiftReview) } label: { Label("Shift review", systemImage: "checklist") }
                    .accessibilityIdentifier("menu.shiftReview")
            }
            Section("Training") {
                Button { nav.go(.training) } label: { Label("Training", systemImage: "graduationcap") }
                    .accessibilityIdentifier("menu.training")
                Button { nav.go(.reports) } label: { Label("Reports", systemImage: "chart.bar.doc.horizontal") }
                    .accessibilityIdentifier("menu.reports")
            }
            Section("Setup") {
                Button { nav.go(.admin) } label: { Label("Back office (Admin)", systemImage: "gearshape") }
                    .accessibilityIdentifier("menu.admin")
                Button { nav.go(.printers) } label: { Label("Device setup · Printers", systemImage: "printer") }
                    .accessibilityIdentifier("menu.printers")
                Picker("Appearance", selection: $appearance) {
                    ForEach(POSAppearance.allCases) { Text($0.label).tag($0.rawValue) }
                }
            }
            Section {
                Button { nav.switchUser(store) } label: { Label("Switch user", systemImage: "arrow.left.arrow.right") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(c.text)
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("top.more")
        .accessibilityLabel("More")
    }
}

/// Red "TEST MODE" stripe that Toast shows in the check pane while payments are simulated.
struct POSTestModeBar: View {
    @Environment(\.pos) private var c
    var body: some View {
        Text("TRAINING MODE: PAYMENTS WILL NOT BE PROCESSED")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 3).fill(c.testMode))
            .accessibilityIdentifier("trainingBanner")
    }
}

/// Header used by back-office screens opened from the ⋮ menu (Reports, Admin, Printers…).
struct POSScreenHeader: View {
    var title: String
    @Environment(Navigator.self) private var nav
    @Environment(\.pos) private var c
    var body: some View {
        HStack(spacing: 14) {
            Button { nav.go(.order) } label: { Image(systemName: "arrow.left").font(.system(size: 20, weight: .semibold)) }
                .accessibilityIdentifier("screen.back")
                .accessibilityLabel("Back")
            Text(title).font(.system(size: 20, weight: .semibold)).lineLimit(1)
            Spacer()
            POSTopActions(showAllChecks: true)
        }
        .foregroundStyle(c.text)
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
        .background(c.screen)
    }
}
