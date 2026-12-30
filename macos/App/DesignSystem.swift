import SwiftUI

/// Design tokens and reusable UI components following the Linear × Apple HIG hybrid design guide.
enum DS {
    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let control: CGFloat = 6
        static let card: CGFloat = 8
    }

    enum Palette {
        static let border = Color.primary.opacity(0.08)
        static let divider = Color.primary.opacity(0.07)
        static let rowHover = Color.primary.opacity(0.035)
        static let controlFill = Color.primary.opacity(0.055)
        static let controlHover = Color.primary.opacity(0.095)
        static let pillFill = Color.primary.opacity(0.07)
    }
}

/// Flat card container with a 1pt hairline border and subtle surface elevation (no heavy drop shadows).
struct SurfaceCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(surfaceColor, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(DS.Palette.border, lineWidth: 1)
            )
    }

    private var surfaceColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.04) : Color(nsColor: .controlBackgroundColor)
    }
}

/// Subtle 1pt hairline separator matching Linear's quiet row dividers.
struct HairlineDivider: View {
    var body: some View {
        Rectangle()
            .fill(DS.Palette.divider)
            .frame(height: 1)
    }
}

/// Quiet section header with an optional trailing control slot.
struct SectionHeader<Trailing: View>: View {
    let title: Text
    @ViewBuilder let trailing: Trailing

    init(_ title: Text, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: DS.Space.sm) {
            title
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: Text) {
        self.title = title
        self.trailing = EmptyView()
    }
}

/// Standard single-line list row with consistent padding and quiet hover feedback.
struct InteractiveRow<Content: View>: View {
    var verticalPadding: CGFloat = 9
    var horizontalPadding: CGFloat = 12
    @ViewBuilder let content: Content
    @State private var hovered = false

    var body: some View {
        content
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered ? DS.Palette.rowHover : .clear)
            .onHover { hovered = $0 }
    }
}

/// 8pt semantic status indicator dot.
struct StatusDot: View {
    let color: Color
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
    }
}

/// Compact tabular-numeral count capsule.
struct CountPill: View {
    let text: String
    var tint: Color? = nil

    init(_ value: Int, tint: Color? = nil) {
        self.text = value.formatted(.number)
        self.tint = tint
    }

    init(text: String, tint: Color? = nil) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(tint ?? .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(tint?.opacity(0.14) ?? DS.Palette.pillFill, in: Capsule())
            .fixedSize()
    }
}

/// Unified button hierarchy: primary (accent fill), secondary (hairline surface), ghost (quiet link), destructive.
struct LinearButtonStyle: ButtonStyle {
    enum Variant { case primary, secondary, ghost, destructive }
    enum Size { case regular, small }

    let variant: Variant
    var size: Size = .regular
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(size == .small ? .callout.weight(.medium) : .callout.weight(.medium))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, size == .small ? 10 : 12)
            .padding(.vertical, size == .small ? 4 : 6)
            .background(backgroundColor(pressed: configuration.isPressed), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: variant == .secondary ? 1 : 0)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            .onHover { hovered = $0 }
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary, .destructive: .white
        case .secondary: .primary
        case .ghost: hovered ? .primary : .secondary
        }
    }

    private func backgroundColor(pressed: Bool) -> Color {
        switch variant {
        case .primary:
            Color.accentColor.opacity(pressed ? 0.85 : (hovered ? 0.92 : 1))
        case .destructive:
            Color.red.opacity(pressed ? 0.85 : (hovered ? 0.92 : 1))
        case .secondary:
            pressed ? DS.Palette.controlHover : (hovered ? DS.Palette.controlHover : DS.Palette.controlFill)
        case .ghost:
            hovered || pressed ? DS.Palette.controlFill : .clear
        }
    }

    private var borderColor: Color {
        variant == .secondary ? DS.Palette.border : .clear
    }
}

extension ButtonStyle where Self == LinearButtonStyle {
    static var linearPrimary: LinearButtonStyle { LinearButtonStyle(variant: .primary) }
    static var linearSecondary: LinearButtonStyle { LinearButtonStyle(variant: .secondary) }
    static var linearSmallSecondary: LinearButtonStyle { LinearButtonStyle(variant: .secondary, size: .small) }
    static var linearGhost: LinearButtonStyle { LinearButtonStyle(variant: .ghost) }
    static var linearDestructive: LinearButtonStyle { LinearButtonStyle(variant: .destructive) }
}
