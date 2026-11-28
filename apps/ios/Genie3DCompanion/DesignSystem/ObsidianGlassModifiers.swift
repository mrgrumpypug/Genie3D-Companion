import SwiftUI

public struct ObsidianPanelModifier: ViewModifier {
    let cornerRadius: CGFloat
    let borderColor: Color

    public func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(GenieTokens.Colors.bgPanel.opacity(0.88))
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .opacity(0.32)
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
    }
}

public struct PopupGlassModifier: ViewModifier {
    let cornerRadius: CGFloat

    public func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [GenieTokens.Colors.popupGlassTop, GenieTokens.Colors.popupGlassBottom],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.regularMaterial)
                        .opacity(0.22)
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(GenieTokens.Colors.borderPopup, lineWidth: 1)
            )
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(GenieTokens.Colors.popupHighlight, lineWidth: 1)
                    .mask(
                        LinearGradient(
                            colors: [.white, .clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.45), radius: 24, x: 0, y: 12)
    }
}

public struct SmokedGlassModifier: ViewModifier {
    let cornerRadius: CGFloat

    public func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(GenieTokens.Colors.bgSmokedGlass)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(GenieTokens.Colors.borderSubtle, lineWidth: 1)
            )
    }
}

public struct StudioBackdropModifier: ViewModifier {
    public func body(content: Content) -> some View {
        content.background(
            RadialGradient(
                colors: [GenieTokens.Viewport.bgCenter, GenieTokens.Viewport.bgEdge],
                center: .center,
                startRadius: 20,
                endRadius: 500
            )
        )
    }
}

public extension View {
    func obsidianPanel(
        cornerRadius: CGFloat = GenieTokens.Radius.lg,
        borderColor: Color = GenieTokens.Colors.borderSubtle
    ) -> some View {
        modifier(ObsidianPanelModifier(cornerRadius: cornerRadius, borderColor: borderColor))
    }

    func popupGlassSurface(cornerRadius: CGFloat = GenieTokens.Radius.popup) -> some View {
        modifier(PopupGlassModifier(cornerRadius: cornerRadius))
    }

    func smokedGlass(cornerRadius: CGFloat = GenieTokens.Radius.row) -> some View {
        modifier(SmokedGlassModifier(cornerRadius: cornerRadius))
    }

    func studioBackdrop() -> some View {
        modifier(StudioBackdropModifier())
    }

    func minTouchTarget() -> some View {
        frame(minWidth: GenieTokens.Layout.minTouchTarget, minHeight: GenieTokens.Layout.minTouchTarget)
    }
}

public struct ConnectionRouteBadge: View {
    public let state: ConnectionState
    public let route: ConnectionRoute

    public init(state: ConnectionState, route: ConnectionRoute) {
        self.state = state
        self.route = route
    }

    private var tint: Color {
        if state.isConnected { return GenieTokens.Colors.statusOnline }
        if state == .connecting || state == .reconnecting || state == .authenticating {
            return GenieTokens.Colors.statusConnecting
        }
        return GenieTokens.Colors.statusOffline
    }

    private var labelText: String {
        if state.isConnected {
            return route == .offline ? state.userDisplayLabel : route.rawValue
        }
        return state.userDisplayLabel
    }

    public var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
            Image(systemName: state.isConnected ? route.symbolName : "wifi.slash")
                .font(.caption2.weight(.semibold))
            Text(labelText)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(GenieTokens.Colors.textPrimary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 36)
        .smokedGlass(cornerRadius: GenieTokens.Radius.pill)
        .overlay(
            Capsule()
                .stroke(tint.opacity(0.38), lineWidth: 1)
        )
    }
}
