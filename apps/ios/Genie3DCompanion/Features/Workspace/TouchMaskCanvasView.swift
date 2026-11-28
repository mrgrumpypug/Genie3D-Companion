import SwiftUI
import UIKit

public struct TouchMaskCanvasView: View {
    public let image: UIImage
    public let canEdit: Bool
    public let onCommitStroke: (_ points: [[String: Double]], _ erase: Bool) -> Void
    public let onDone: (() -> Void)?

    @State private var eraseMode = false
    @State private var activeStroke: [CGPoint] = []
    @State private var committedStrokes: [(points: [CGPoint], erase: Bool)] = []
    @State private var zoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero

    public init(
        image: UIImage,
        canEdit: Bool,
        onCommitStroke: @escaping (_ points: [[String: Double]], _ erase: Bool) -> Void,
        onDone: (() -> Void)? = nil
    ) {
        self.image = image
        self.canEdit = canEdit
        self.onCommitStroke = onCommitStroke
        self.onDone = onDone
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Review & refine mask")
                    .font(.headline)
                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                Spacer()
                Text("1 finger draw · 2 fingers zoom")
                    .font(.caption2)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
            }

            GeometryReader { geometry in
                let size = geometry.size
                ZStack {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .overlay {
                            Canvas { context, canvasSize in
                                for stroke in committedStrokes {
                                    draw(points: stroke.points, erase: stroke.erase, in: &context, size: canvasSize)
                                }
                                if !activeStroke.isEmpty {
                                    draw(points: activeStroke, erase: eraseMode, in: &context, size: canvasSize)
                                }
                            }
                        }
                        .scaleEffect(zoomScale)
                        .offset(panOffset)

                    TouchMaskGestureOverlay(
                        enabled: canEdit,
                        onStrokeChanged: { location in
                            guard size.width > 0, size.height > 0, activeStroke.count < 127 else { return }
                            let normalized = Self.normalizedPoint(
                                location,
                                imageSize: image.size,
                                containerSize: size,
                                zoomScale: zoomScale,
                                panOffset: panOffset
                            )
                            activeStroke.append(normalized)
                        },
                        onStrokeEnded: {
                            guard !activeStroke.isEmpty else { return }
                            let stroke = activeStroke
                            activeStroke = []
                            committedStrokes.append((points: stroke, erase: eraseMode))
                            let payload = stroke.map { ["x": Double($0.x), "y": Double($0.y)] }
                            onCommitStroke(payload, eraseMode)
                        },
                        onPinchScale: { deltaScale in
                            zoomScale = min(4.0, max(1.0, zoomScale * deltaScale))
                            if zoomScale <= 1.01 {
                                zoomScale = 1.0
                                panOffset = .zero
                            }
                        },
                        onTwoFingerPan: { deltaTranslation in
                            guard zoomScale > 1.0 else { return }
                            panOffset = CGSize(
                                width: panOffset.width + deltaTranslation.x,
                                height: panOffset.height + deltaTranslation.y
                            )
                        }
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(GenieTokens.Colors.bgBase)
                .clipShape(RoundedRectangle(cornerRadius: GenieTokens.Radius.md, style: .continuous))
            }
            .frame(height: 280)
            .accessibilityLabel("Mask brush preview")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    pillButton("Add", icon: "paintbrush.pointed", active: !eraseMode) {
                        eraseMode = false
                    }
                    pillButton("Erase", icon: "eraser", active: eraseMode) {
                        eraseMode = true
                    }
                    pillButton("Undo", icon: "arrow.uturn.backward", active: false) {
                        if !committedStrokes.isEmpty {
                            committedStrokes.removeLast()
                        }
                    }
                    .disabled(committedStrokes.isEmpty)

                    pillButton("Reset Zoom", icon: "arrow.up.left.and.arrow.down.right", active: false) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            zoomScale = 1.0
                            panOffset = .zero
                        }
                    }
                    .disabled(zoomScale == 1.0 && panOffset == .zero)

                    if let onDone {
                        pillButton("Done", icon: "checkmark", active: true, action: onDone)
                    }
                }
            }
        }
        .padding(16)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
    }

    public static func fittedImageRect(imageSize: CGSize, containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let fittedWidth = imageSize.width * scale
        let fittedHeight = imageSize.height * scale
        let originX = (containerSize.width - fittedWidth) * 0.5
        let originY = (containerSize.height - fittedHeight) * 0.5
        return CGRect(x: originX, y: originY, width: fittedWidth, height: fittedHeight)
    }

    public static func normalizedPoint(
        _ location: CGPoint,
        imageSize: CGSize,
        containerSize: CGSize,
        zoomScale: CGFloat = 1.0,
        panOffset: CGSize = .zero
    ) -> CGPoint {
        let fittedRect = fittedImageRect(imageSize: imageSize, containerSize: containerSize)
        guard fittedRect.width > 0, fittedRect.height > 0, zoomScale > 0 else {
            return .zero
        }
        let center = CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.5)
        let unpanned = CGPoint(x: location.x - panOffset.width, y: location.y - panOffset.height)
        let unscaled = CGPoint(
            x: (unpanned.x - center.x) / zoomScale + center.x,
            y: (unpanned.y - center.y) / zoomScale + center.y
        )
        return CGPoint(
            x: min(1, max(0, (unscaled.x - fittedRect.minX) / fittedRect.width)),
            y: min(1, max(0, (unscaled.y - fittedRect.minY) / fittedRect.height))
        )
    }

    private func draw(points: [CGPoint], erase: Bool, in context: inout GraphicsContext, size: CGSize) {
        guard let first = points.first else { return }
        var path = Path()
        path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
        for pt in points.dropFirst() {
            path.addLine(to: CGPoint(x: pt.x * size.width, y: pt.y * size.height))
        }
        let color = erase ? Color.red.opacity(0.65) : GenieTokens.Colors.blueLight.opacity(0.70)
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
    }

    private func pillButton(
        _ title: String,
        icon: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(active ? GenieTokens.Colors.textPrimary : GenieTokens.Colors.textSecondary)
            .padding(.horizontal, 12)
            .frame(minWidth: GenieTokens.Layout.minTouchTarget, minHeight: GenieTokens.Layout.minTouchTarget)
            .background(
                Capsule().fill(active ? GenieTokens.Colors.bluePrimary.opacity(0.32) : GenieTokens.Colors.bgElevated.opacity(0.85))
            )
            .overlay(
                Capsule().stroke(active ? GenieTokens.Colors.blueLight.opacity(0.65) : GenieTokens.Colors.borderSubtle, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct TouchMaskGestureOverlay: UIViewRepresentable {
    let enabled: Bool
    let onStrokeChanged: (CGPoint) -> Void
    let onStrokeEnded: () -> Void
    let onPinchScale: (CGFloat) -> Void
    let onTwoFingerPan: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            enabled: enabled,
            onStrokeChanged: onStrokeChanged,
            onStrokeEnded: onStrokeEnded,
            onPinchScale: onPinchScale,
            onTwoFingerPan: onTwoFingerPan
        )
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true

        let drawPan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDrawPan(_:)))
        drawPan.minimumNumberOfTouches = 1
        drawPan.maximumNumberOfTouches = 1

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        let twoFingerPan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTwoFingerPan(_:)))
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2

        drawPan.require(toFail: twoFingerPan)
        pinch.delegate = context.coordinator
        twoFingerPan.delegate = context.coordinator

        view.addGestureRecognizer(drawPan)
        view.addGestureRecognizer(pinch)
        view.addGestureRecognizer(twoFingerPan)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.enabled = enabled
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled: Bool
        let onStrokeChanged: (CGPoint) -> Void
        let onStrokeEnded: () -> Void
        let onPinchScale: (CGFloat) -> Void
        let onTwoFingerPan: (CGPoint) -> Void

        init(
            enabled: Bool,
            onStrokeChanged: @escaping (CGPoint) -> Void,
            onStrokeEnded: @escaping () -> Void,
            onPinchScale: @escaping (CGFloat) -> Void,
            onTwoFingerPan: @escaping (CGPoint) -> Void
        ) {
            self.enabled = enabled
            self.onStrokeChanged = onStrokeChanged
            self.onStrokeEnded = onStrokeEnded
            self.onPinchScale = onPinchScale
            self.onTwoFingerPan = onTwoFingerPan
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            let isNavA = gestureRecognizer is UIPinchGestureRecognizer || (gestureRecognizer as? UIPanGestureRecognizer)?.minimumNumberOfTouches == 2
            let isNavB = otherGestureRecognizer is UIPinchGestureRecognizer || (otherGestureRecognizer as? UIPanGestureRecognizer)?.minimumNumberOfTouches == 2
            return isNavA && isNavB
        }

        @objc func handleDrawPan(_ recognizer: UIPanGestureRecognizer) {
            guard enabled else { return }
            let location = recognizer.location(in: recognizer.view)
            switch recognizer.state {
            case .began, .changed:
                onStrokeChanged(location)
            case .ended, .cancelled:
                onStrokeEnded()
            default:
                break
            }
        }

        @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            if recognizer.state == .changed {
                onPinchScale(recognizer.scale)
                recognizer.scale = 1.0
            }
        }

        @objc func handleTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
            if recognizer.state == .changed {
                let translation = recognizer.translation(in: recognizer.view)
                onTwoFingerPan(translation)
                recognizer.setTranslation(.zero, in: recognizer.view)
            }
        }
    }
}
