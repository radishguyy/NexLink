import AppKit
import SwiftUI
import NexLinkCore

/// Shared preference keys used across macOS UI and window controllers.
public enum NexLinkPreferences {
    public static let appAppearanceKey = "nexlink.appAppearance"
    public static let autoHideWhileMirroringKey = "nexlink.autoHideWhileMirroring"
}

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
    public static let canvasSubtle = adaptive(light: 0xF9F9F8, dark: 0x1D1D1D)
    public static let sidebar = adaptive(light: 0xFBFBFA, dark: 0x202020)
    public static let surface = adaptive(light: 0xF7F7F5, dark: 0x222222)
    public static let hover = adaptive(light: 0xF1F1EF, dark: 0x2A2A2A)
    public static let activeRow = adaptive(light: 0xE8E8E6, dark: 0x303030)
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
    public static let floatingRadius: CGFloat = 14
    public static let cardRadius: CGFloat = 11
    public static let controlRadius: CGFloat = 7
    public static let borderOpacity: Double = 0.16
    public static let subtleFillOpacity: Double = 0.04
}

// MARK: - Native macOS Frosted Glass / Vibrancy

public struct VibrancyView: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode

    public init(
        material: NSVisualEffectView.Material = .sidebar,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

// MARK: - CleanMyMac-Style Hero Stage Primitives

/// Centered monochrome hero illustration emblem with layered depth and optional live pulse ring.
public struct HeroGlyphBadge: View {
    public let symbol: String
    public let isConnected: Bool
    public let isPulsing: Bool

    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(symbol: String, isConnected: Bool = false, isPulsing: Bool = false) {
        self.symbol = symbol
        self.isConnected = isConnected
        self.isPulsing = isPulsing
    }

    public var body: some View {
        ZStack {
            // Subtle outer ambient ring
            Circle()
                .strokeBorder(NotionPalette.border.opacity(0.7), lineWidth: 1)
                .frame(width: 128, height: 128)

            if isPulsing && !reduceMotion {
                Circle()
                    .stroke(NotionPalette.ink.opacity(pulse ? 0.0 : 0.24), lineWidth: 1.5)
                    .frame(width: 98, height: 98)
                    .scaleEffect(pulse ? 1.48 : 1.0)
                    .onAppear {
                        withAnimation(.easeOut(duration: 2.0).repeatForever(autoreverses: false)) {
                            pulse = true
                        }
                    }
                    .onDisappear {
                        pulse = false
                    }
            }

            // Inner frosted monochrome squircle/circle
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(NotionPalette.surface)
                .frame(width: 96, height: 96)
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(isConnected ? NotionPalette.strongBorder : NotionPalette.border, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.06), radius: 14, x: 0, y: 6)

            Image(systemName: symbol)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(isConnected ? NotionPalette.ink : NotionPalette.muted)
        }
        .frame(width: 136, height: 136)
    }
}

/// CleanMyMac X-inspired centered circular primary CTA button with soft monochrome halo and spring press.
public struct HeroActionButton: View {
    public let title: String
    public let symbol: String?
    public let isActiveStop: Bool
    public let isDisabled: Bool
    public let action: () -> Void

    @State private var isHovering = false
    @State private var haloBreathe = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        title: String,
        symbol: String? = nil,
        isActiveStop: Bool = false,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.isActiveStop = isActiveStop
        self.isDisabled = isDisabled
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack {
                // Soft ambient outer halo ring (CleanMyMac "Scan" ring)
                Circle()
                    .fill(NotionPalette.ink.opacity(isHovering && !isDisabled ? 0.08 : 0.04))
                    .frame(width: 96, height: 96)
                    .scaleEffect(haloBreathe && !reduceMotion && !isDisabled ? 1.06 : 0.98)

                Circle()
                    .strokeBorder(
                        isHovering && !isDisabled ? NotionPalette.strongBorder : NotionPalette.border,
                        lineWidth: 1.2
                    )
                    .frame(width: 90, height: 90)

                // Core circular button
                Circle()
                    .fill(isActiveStop ? NotionPalette.canvas : NotionPalette.primaryBg)
                    .frame(width: 76, height: 76)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isActiveStop ? NotionPalette.ink : NotionPalette.primaryBg,
                                lineWidth: isActiveStop ? 1.5 : 0
                            )
                    )
                    .shadow(color: Color.black.opacity(isDisabled ? 0.03 : 0.14), radius: 12, x: 0, y: 5)

                VStack(spacing: 3) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(isActiveStop ? NotionPalette.ink : NotionPalette.primaryFg)
            }
        }
        .buttonStyle(HeroCirclePressStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1.0)
        .scaleEffect(reduceMotion || isDisabled ? 1.0 : (isHovering ? 1.03 : 1.0))
        .animation(.easeOut(duration: 0.16), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                haloBreathe = true
            }
        }
    }
}

private struct HeroCirclePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.94 : 1.0))
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Sleek capsule action pill used below the hero stage for secondary actions (`Camera`, `Files`, `Options`).
public struct HeroPillButton: View {
    public let title: String
    public let symbol: String?
    public let isSelected: Bool
    public let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    public init(
        _ title: String,
        symbol: String? = nil,
        isSelected: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .medium))
                }
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(isSelected ? NotionPalette.primaryFg : NotionPalette.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(isSelected ? NotionPalette.primaryBg : (isHovering ? NotionPalette.hover : NotionPalette.surface))
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isSelected ? NotionPalette.primaryBg : (isHovering ? NotionPalette.strongBorder : NotionPalette.border),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1.0 : 0.42)
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
    }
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
