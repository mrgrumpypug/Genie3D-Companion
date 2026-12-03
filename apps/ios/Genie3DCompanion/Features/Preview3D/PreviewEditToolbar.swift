import SwiftUI

public struct PreviewEditToolbar: View {
    public let editState: PreviewEditState
    public let canEdit: Bool
    public let canExport: Bool
    public let onSendEdit: (PreviewEditPayload) -> Void
    public let onExportGLB: () -> Void

    public init(
        editState: PreviewEditState,
        canEdit: Bool,
        canExport: Bool,
        onSendEdit: @escaping (PreviewEditPayload) -> Void,
        onExportGLB: @escaping () -> Void
    ) {
        self.editState = editState
        self.canEdit = canEdit
        self.canExport = canExport
        self.onSendEdit = onSendEdit
        self.onExportGLB = onExportGLB
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                GenieGlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        editPill("Pitch -15°", icon: "rotate.left") {
                            onSendEdit(.rotateX(degrees: -15))
                        }
                        editPill("Pitch +15°", icon: "rotate.right") {
                            onSendEdit(.rotateX(degrees: 15))
                        }
                        editPill("Yaw -90°", icon: "arrow.counterclockwise") {
                            onSendEdit(.rotateY(degrees: -90))
                        }
                        editPill("Yaw +90°", icon: "arrow.clockwise") {
                            onSendEdit(.rotateY(degrees: 90))
                        }
                        editPill("Roll 90°", icon: "rectangle.portrait.rotate") {
                            onSendEdit(.rotateZ(degrees: 90))
                        }
                        editPill("Auto-Level", icon: "level", active: editState.autoLeveled) {
                            onSendEdit(.autoLevel)
                        }
                        editPill("Reset", icon: "arrow.uturn.backward") {
                            onSendEdit(.resetOrientation)
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
            .accessibilityIdentifier("preview-orient-bar")

            ScrollView(.horizontal, showsIndicators: false) {
                GenieGlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        editPill("Textures", icon: "photo", active: editState.textures) {
                            onSendEdit(.toggleTextures(enabled: !editState.textures))
                        }
                        editPill("Wireframe", icon: "square.grid.3x3", active: editState.wireframe) {
                            onSendEdit(.toggleWireframe(enabled: !editState.wireframe))
                        }
                        editPill("Spin", icon: "gyroscope", active: editState.spin) {
                            onSendEdit(.toggleSpin(enabled: !editState.spin))
                        }

                        Menu {
                            ForEach(PreviewLightingPreset.allCases, id: \.self) { preset in
                                Button {
                                    onSendEdit(.setLighting(preset))
                                } label: {
                                    if preset == editState.lighting {
                                        Label(preset.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(preset.displayName)
                                    }
                                }
                            }
                        } label: {
                            pillLabel("Lighting: \(editState.lighting.displayName)", icon: "sun.max.fill", active: true)
                        }
                        .disabled(!canEdit)

                        Menu {
                            ForEach(PreviewMaterialPreset.allCases, id: \.self) { preset in
                                Button {
                                    onSendEdit(.setMaterial(preset, tintHex: editState.tintHex))
                                } label: {
                                    if preset == editState.materialPreset {
                                        Label(preset.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(preset.displayName)
                                    }
                                }
                            }
                        } label: {
                            pillLabel("Material: \(editState.materialPreset.displayName)", icon: "paintbrush.fill", active: editState.materialPreset != .original)
                        }
                        .disabled(!canEdit)

                        Button(action: onExportGLB) {
                            pillLabel("Save GLB", icon: "square.and.arrow.down", active: canExport)
                        }
                        .buttonStyle(.plain)
                        .disabled(!canExport)
                    }
                    .padding(.horizontal, 2)
                }
            }
            .accessibilityIdentifier("preview-look-bar")

            HStack(spacing: 6) {
                Image(systemName: "desktopcomputer")
                    .font(.caption2)
                    .foregroundStyle(GenieTokens.Colors.blueLight)
                Text("Continue sculpting / CADFit on Desktop")
                    .font(.caption2)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
            }
        }
    }

    private func editPill(
        _ title: String,
        icon: String,
        active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            pillLabel(title, icon: icon, active: active)
        }
        .buttonStyle(.plain)
        .disabled(!canEdit)
    }

    private func pillLabel(_ title: String, icon: String, active: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(active ? .white : GenieTokens.Colors.textSecondary)
        .padding(.horizontal, 12)
        .frame(minWidth: GenieTokens.Layout.minTouchTarget, minHeight: GenieTokens.Layout.minTouchTarget)
        .genieGlassSurface(
            in: Capsule(),
            tint: active ? GenieTokens.Colors.bluePrimary : nil,
            interactive: true
        )
    }
}
