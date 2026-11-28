import SwiftUI

public struct OmniboxBorderView: View {
    public let isActive: Bool
    public let cornerRadius: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()

    public init(isActive: Bool, cornerRadius: CGFloat = GenieTokens.Radius.omnibox) {
        self.isActive = isActive
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(GenieTokens.Colors.borderOmniboxNeutral, lineWidth: 1.5)

            if isActive {
                if reduceMotion {
                    animatedGradientBorder(angleDegrees: 35, opacity: 0.80)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        let elapsed = context.date.timeIntervalSince(startDate)
                        let angle = (elapsed / 18.0).truncatingRemainder(dividingBy: 1.0) * 360.0
                        let breathePhase = sin((elapsed / 5.6) * .pi * 2.0) * 0.5 + 0.5
                        let opacity = 0.50 + breathePhase * 0.38
                        animatedGradientBorder(angleDegrees: angle, opacity: opacity)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .shadow(
            color: isActive ? GenieTokens.Colors.violetLight.opacity(0.16) : .clear,
            radius: 18,
            x: 0,
            y: 4
        )
        .shadow(
            color: isActive ? GenieTokens.Colors.blueLight.opacity(0.13) : .clear,
            radius: 10,
            x: 0,
            y: 2
        )
    }

    @ViewBuilder
    private func animatedGradientBorder(angleDegrees: Double, opacity: Double) -> some View {
        let gradient = AngularGradient(
            colors: [
                GenieTokens.Colors.blueLight,
                GenieTokens.Colors.violetLight,
                GenieTokens.Colors.cyanAmbient,
                GenieTokens.Colors.violetLight,
                GenieTokens.Colors.blueLight
            ],
            center: .center,
            angle: .degrees(angleDegrees)
        )

        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(gradient, lineWidth: 1.5)
                .opacity(opacity)

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(gradient, lineWidth: 2.5)
                .blur(radius: 5)
                .opacity(opacity * 0.65)
        }
    }
}
