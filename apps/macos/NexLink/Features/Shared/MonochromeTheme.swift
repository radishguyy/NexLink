import SwiftUI
import NexLinkCore

/// Minimal monochrome design helpers aligned with `packages/design-system/tokens.json`.
public enum MonochromeTheme {
    public static let cardRadius: CGFloat = 8
    public static let controlRadius: CGFloat = 6
    public static let borderOpacity: Double = 0.16
    public static let subtleFillOpacity: Double = 0.04
}

public struct StatusBadge: View {
    public let state: ConnectionState

    public init(state: ConnectionState) {
        self.state = state
    }

    public var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(indicatorColor)
                .frame(width: 6, height: 6)
            Text(state.displayName)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(textColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                .fill(Color.primary.opacity(state == .connected ? 0.10 : 0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                .strokeBorder(Color.primary.opacity(borderOpacity), lineWidth: 1)
        )
    }

    private var indicatorColor: Color {
        switch state {
        case .connected: .primary
        case .connecting, .discovered: .secondary
        case .unauthorized, .offline, .error: .primary.opacity(0.65)
        case .disconnected: .secondary.opacity(0.5)
        }
    }

    private var textColor: Color {
        state == .connected ? .primary : .secondary
    }

    private var borderOpacity: Double {
        state == .connected ? 0.35 : MonochromeTheme.borderOpacity
    }
}

public struct MonochromeCard<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                    .fill(Color.primary.opacity(MonochromeTheme.subtleFillOpacity))
            )
            .overlay(
                RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                    .strokeBorder(Color.primary.opacity(MonochromeTheme.borderOpacity), lineWidth: 1)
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
                .foregroundStyle(isError ? Color.primary : Color.secondary)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
            Spacer()
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                .fill(Color.primary.opacity(isError ? 0.08 : 0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                .strokeBorder(Color.primary.opacity(isError ? 0.35 : MonochromeTheme.borderOpacity), lineWidth: 1)
        )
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
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
    }
}
