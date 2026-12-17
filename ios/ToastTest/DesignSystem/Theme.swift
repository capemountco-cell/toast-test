import SwiftUI
import UIKit
import POSCore

/// Design tokens. Layout and hierarchy follow common restaurant-POS conventions
/// (dark command bar, color-coded tiles, check on the left); visual assets are Toast Test's own.
enum Theme {
    enum Palette {
        static let accent = Color(hex: 0xF26722)
        static let accentPressed = Color(hex: 0xC94F12)
        static let commandBar = Color(hex: 0x23272F)
        static let commandBarText = Color.white
        static let canvas = Color(hex: 0xEEF0F3)
        static let surface = Color.white
        static let ticket = Color.white
        static let divider = Color(hex: 0xD9DCE1)
        static let textPrimary = Color(hex: 0x1B1E24)
        static let textSecondary = Color(hex: 0x5D6470)
        static let success = Color(hex: 0x1E8E4F)
        static let danger = Color(hex: 0xD2312B)
        static let warning = Color(hex: 0xE5A50A)
        static let training = Color(hex: 0xF2B705)
        static let selected = Color(hex: 0x2563EB)
    }

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let tile: CGFloat = 6
        static let button: CGFloat = 8
        static let card: CGFloat = 12
    }

    /// Minimum touch target (HIG 44pt); POS tiles are larger for speed.
    static let minTouch: CGFloat = 44
    static let tileHeight: CGFloat = 76

    enum Font {
        static let tile = SwiftUI.Font.system(size: 15, weight: .semibold)
        static let ticketItem = SwiftUI.Font.system(size: 16, weight: .semibold)
        static let ticketMod = SwiftUI.Font.system(size: 14)
        static let money = SwiftUI.Font.system(size: 16, weight: .semibold).monospacedDigit()
        static let total = SwiftUI.Font.system(size: 22, weight: .bold).monospacedDigit()
        static let keypad = SwiftUI.Font.system(size: 26, weight: .medium).monospacedDigit()
        static let display = SwiftUI.Font.system(size: 40, weight: .bold).monospacedDigit()
        static let sectionHeader = SwiftUI.Font.system(size: 13, weight: .bold)
    }

    static func color(_ tile: TileColor) -> Color {
        switch tile {
        case .orange: return Color(hex: 0xE8772E)
        case .red: return Color(hex: 0xC8423B)
        case .pink: return Color(hex: 0xD0517E)
        case .purple: return Color(hex: 0x7E57C2)
        case .indigo: return Color(hex: 0x4A55A2)
        case .blue: return Color(hex: 0x2F7BD3)
        case .teal: return Color(hex: 0x16928A)
        case .green: return Color(hex: 0x3E9C47)
        case .olive: return Color(hex: 0x7D8B2F)
        case .brown: return Color(hex: 0x8A5A3C)
        case .gray: return Color(hex: 0x6B7280)
        case .slate: return Color(hex: 0x41586E)
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255, opacity: opacity)
    }
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

extension Money {
    var display: String { formatted() }
}

// MARK: - Buttons

enum POSButtonKind { case primary, secondary, destructive, success, dark, ghost }

struct POSButtonStyle: ButtonStyle {
    var kind: POSButtonKind = .secondary
    var height: CGFloat = 52
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let (bg, fg): (Color, Color) = {
            switch kind {
            case .primary: return (Theme.Palette.accent, .white)
            case .secondary: return (Theme.Palette.surface, Theme.Palette.textPrimary)
            case .destructive: return (Theme.Palette.danger, .white)
            case .success: return (Theme.Palette.success, .white)
            case .dark: return (Theme.Palette.commandBar, .white)
            case .ghost: return (.clear, Theme.Palette.accent)
            }
        }()
        return configuration.label
            .font(.system(size: 17, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: max(Theme.minTouch, height))
            .padding(.horizontal, Theme.Space.s)
            .foregroundStyle(fg)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.button).fill(bg))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button)
                .stroke(kind == .secondary ? Theme.Palette.divider : .clear, lineWidth: 1))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            .contentShape(Rectangle())
    }
}

extension View {
    func posButton(_ kind: POSButtonKind = .secondary, height: CGFloat = 52) -> some View {
        buttonStyle(POSButtonStyle(kind: kind, height: height))
    }
}

/// A color-coded menu tile.
struct MenuTile: View {
    var title: String
    var subtitle: String?
    var color: Color
    var isSelected: Bool = false
    var isDisabled: Bool = false
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Font.tile)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if let subtitle {
                    Text(subtitle).font(.system(size: 13, weight: .medium).monospacedDigit()).opacity(0.9)
                }
            }
            .foregroundStyle(.white)
            .padding(Theme.Space.s)
            .frame(maxWidth: .infinity, minHeight: Theme.tileHeight, maxHeight: Theme.tileHeight, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.tile).fill(isDisabled ? Color.gray.opacity(0.5) : color))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile).stroke(isSelected ? Color.black : .clear, lineWidth: 3))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(subtitle.map { "\(title), \($0)" } ?? title)
        .accessibilityIdentifier("tile.\(title)")
    }
}

/// Persistent training-mode stripe shown on every POS screen.
struct TrainingBanner: View {
    var text: String = "TRAINING MODE — Toast Test simulator · No real payments"
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .heavy))
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 22)
            .background(Theme.Palette.training)
            .accessibilityIdentifier("trainingBanner")
    }
}

struct EmptyStateView: View {
    var systemImage: String
    var title: String
    var message: String
    var body: some View {
        VStack(spacing: Theme.Space.m) {
            Image(systemName: systemImage).font(.system(size: 40)).foregroundStyle(Theme.Palette.textSecondary)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(Theme.Palette.textSecondary).multilineTextAlignment(.center)
        }
        .padding(Theme.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SectionHeader: View {
    var title: String
    var body: some View {
        Text(title.uppercased())
            .font(Theme.Font.sectionHeader)
            .foregroundStyle(Theme.Palette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Inline error / info toast.
struct ToastMessage: Identifiable, Equatable {
    enum Style { case info, success, error }
    let id = UUID()
    var text: String
    var style: Style
}

struct ToastMessageView: View {
    var message: ToastMessage
    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: message.style == .error ? "exclamationmark.triangle.fill" : (message.style == .success ? "checkmark.circle.fill" : "info.circle.fill"))
            Text(message.text).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
        .background(Capsule().fill(message.style == .error ? Theme.Palette.danger : (message.style == .success ? Theme.Palette.success : Theme.Palette.commandBar)))
        .shadow(radius: 6)
        .padding()
        .accessibilityIdentifier("toastMessage")
    }
}
