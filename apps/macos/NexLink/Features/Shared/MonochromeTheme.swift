import AppKit
import SwiftUI
import NexLinkCore

/// User-selectable monochrome appearance mode persisted in `UserDefaults`.
public enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Pure black & white Notion-inspired adaptive color tokens (zero blue/color bleed).
public enum NotionPalette {
    public static let canvas = adaptive(light: 0xFFFFFF, dark: 0x191919)
    public static let sidebar = adaptive(light: 0xFBFBFA, dark: 0x202020)
    public static let surface = adaptive(light: 0xF7F7F5, dark: 0x222222)
    public static let hover = adaptive(light: 0xF1F1EF, dark: 0x2A2A2A)
    public static let activeRow = adaptive(light: 0xEBEBEA, dark: 0x2E2E2E)
    public static let border = adaptive(light: 0xE9E9E7, dark: 0x2F2F2F)
    public static let strongBorder = adaptive(light: 0xCFCFCC, dark: 0x454545)
    public static let ink = adaptive(light: 0x191919, dark: 0xFFFFFF)
    public static let muted = adaptive(light: 0x787774, dark: 0x9B9A97)
    public static let subtle = adaptive(light: 0xA3A29E, dark: 0x6B6A67)
    public static let primaryBg = adaptive(light: 0x191919, dark: 0xFFFFFF)
    public static let primaryFg = adaptive(light: 0xFFFFFF, dark: 0x191919)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        })
    }
}

/// Shared layout geometry constants.
public enum MonochromeTheme {
    public static let cardRadius: CGFloat = 10
    public static let controlRadius: CGFloat = 7
    public static let borderOpacity: Double = 0.16
    public static let subtleFillOpacity: Double = 0.04
}

// MARK: - Tactile Notion Button Styles

public enum NotionButtonVariant {
    case primary
    case secondary
    case ghost
}

public struct NotionButtonStyle: ButtonStyle {
    private let variant: NotionButtonVariant
    private let compact: Bool

    public init(_ variant: NotionButtonVariant = .secondary, compact: Bool = false) {
        self.variant = variant
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        NotionButtonBody(configuration: configuration, variant: variant, compact: compact)
    }
}

private struct NotionButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let variant: NotionButtonVariant
    let compact: Bool

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .font(compact ? .caption.weight(.medium) : .callout.weight(.medium))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.vertical, compact ? 6 : 8)
            .background(
                RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                    .strokeBorder(borderColor, lineWidth: variant == .secondary ? 1 : 0)
            )
            .opacity(isEnabled ? 1.0 : 0.42)
            .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.97 : 1.0))
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
            .onHover { hovering in
                isHovering = hovering
            }
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary: NotionPalette.primaryFg
        case .secondary: NotionPalette.ink
        case .ghost: isHovering ? NotionPalette.ink : NotionPalette.muted
        }
    }

    private var backgroundColor: Color {
        switch variant {
        case .primary:
            return NotionPalette.primaryBg.opacity(isHovering ? 0.86 : 1.0)
        case .secondary:
            return isHovering ? NotionPalette.hover : NotionPalette.canvas
        case .ghost:
            return isHovering ? NotionPalette.hover : Color.clear
        }
    }

    private var borderColor: Color {
        switch variant {
        case .secondary:
            return isHovering ? NotionPalette.strongBorder : NotionPalette.border
        default:
            return .clear
        }
    }
}

// MARK: - Subtle Animated Live Status Dot

public struct LiveStatusDot: View {
    public let isActive: Bool
    public let isPulsing: Bool

    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(isActive: Bool, isPulsing: Bool = false) {
        self.isActive = isActive
        self.isPulsing = isPulsing
    }

    public var body: some View {
        ZStack {
            if isPulsing && !reduceMotion {
                Circle()
                    .stroke(NotionPalette.ink.opacity(pulse ? 0.0 : 0.35), lineWidth: 1.5)
                    .frame(width: 7, height: 7)
                    .scaleEffect(pulse ? 2.1 : 1.0)
                    .onAppear {
                        withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) {
                            pulse = true
                        }
                    }
                    .onDisappear {
                        pulse = false
                    }
            }

            if isActive {
                Circle()
                    .fill(NotionPalette.ink)
                    .frame(width: 7, height: 7)
            } else {
                Circle()
                    .strokeBorder(NotionPalette.subtle, lineWidth: 1.2)
                    .frame(width: 7, height: 7)
            }
        }
        .frame(width: 12, height: 12)
    }
}

// MARK: - Cards, Disclosures, Toasts & Empty States

public struct MonochromeCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    public init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                    .fill(NotionPalette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                    .strokeBorder(NotionPalette.border, lineWidth: 1)
            )
    }
}

public struct NotionDisclosure<Content: View>: View {
    private let title: String
    private let subtitle: String?
    @Binding private var isExpanded: Bool
    private let content: Content

    @State private var isHovering = false

    public init(
        _ title: String,
        subtitle: String? = nil,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self._isExpanded = isExpanded
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(NotionPalette.muted)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12)

                    Text(title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(NotionPalette.ink)

                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(NotionPalette.muted)
                    }

                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                        .fill(isHovering ? NotionPalette.hover : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovering = hovering
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    content
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 14)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                .fill(NotionPalette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                .strokeBorder(NotionPalette.border, lineWidth: 1)
        )
    }
}

public struct NotionSegmentedControl<Option: Identifiable & Hashable>: View {
    public let options: [Option]
    @Binding public var selection: Option
    public let title: (Option) -> String

    public init(
        options: [Option],
        selection: Binding<Option>,
        title: @escaping (Option) -> String
    ) {
        self.options = options
        self._selection = selection
        self.title = title
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let selected = selection == option
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selection = option
                    }
                } label: {
                    Text(title(option))
                        .font(.caption.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? NotionPalette.primaryFg : NotionPalette.muted)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(selected ? NotionPalette.primaryBg : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                .fill(NotionPalette.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                .strokeBorder(NotionPalette.border, lineWidth: 1)
        )
    }
}

public struct FeedbackBanner: View {
    public let icon: String
    public let message: String
    public let isError: Bool
    public let onDismiss: (() -> Void)?

    public init(icon: String, message: String, isError: Bool = false, onDismiss: (() -> Void)? = nil) {
        self.icon = icon
        self.message = message
        self.isError = isError
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isError ? NotionPalette.ink : NotionPalette.muted)
            Text(message)
                .font(.callout)
                .foregroundStyle(NotionPalette.ink)
                .textSelection(.enabled)
            Spacer()
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(NotionPalette.muted)
                        .padding(4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                .fill(NotionPalette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                .strokeBorder(isError ? NotionPalette.strongBorder : NotionPalette.border, lineWidth: 1)
        )
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

public struct EmptyStateView: View {
    public let symbol: String
    public let title: String
    public let message: String

    public init(symbol: String, title: String, message: String) {
        self.symbol = symbol
        self.title = title
        self.message = message
    }

    public var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(NotionPalette.muted)
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(NotionPalette.ink)
            Text(message)
                .font(.callout)
                .foregroundStyle(NotionPalette.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
    }
}

public struct StatusBadge: View {
    public let state: ConnectionState

    public init(state: ConnectionState) {
        self.state = state
    }

    public var body: some View {
        HStack(spacing: 6) {
            LiveStatusDot(isActive: state == .connected, isPulsing: state == .connecting)
            Text(state.displayName)
                .font(.caption.weight(.medium))
                .foregroundStyle(state == .connected ? NotionPalette.ink : NotionPalette.muted)
        }
    }
}
