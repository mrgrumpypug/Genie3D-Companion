import SwiftUI

public struct ModelViewPreset: Identifiable, Hashable {
    public let id: String
    public let title: String
    public let subtitle: String

    public static let allOptions: [ModelViewPreset] = [
        ModelViewPreset(id: "auto", title: "Auto (3/4)", subtitle: "Balanced default perspective"),
        ModelViewPreset(id: "three_quarter", title: "Front 3/4", subtitle: "Primary hero three-quarter angle"),
        ModelViewPreset(id: "front", title: "Front", subtitle: "Orthographic-style front elevation"),
        ModelViewPreset(id: "side", title: "Side Profile", subtitle: "Lateral profile silhouette"),
        ModelViewPreset(id: "rear_three_quarter", title: "Rear 3/4", subtitle: "Back three-quarter coverage")
    ]
}

public struct ModelCascadeSheet: View {
    public let workspace: WorkspaceDocument
    public let canEdit: Bool
    public let onEditField: (String, Any) -> Void
    public let onDismiss: () -> Void

    @AppStorage("genie.preferred_view_mode") private var selectedViewId: String = "auto"

    public init(
        workspace: WorkspaceDocument,
        canEdit: Bool,
        onEditField: @escaping (String, Any) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.workspace = workspace
        self.canEdit = canEdit
        self.onEditField = onEditField
        self.onDismiss = onDismiss
    }

    private var modelField: WorkspaceField? {
        workspace.fields.first(where: { $0.id == "model" })
    }

    private var viewField: WorkspaceField? {
        workspace.fields.first(where: { $0.id == "view_mode" || $0.id == "viewMode" })
    }

    private var otherFields: [WorkspaceField] {
        workspace.fields.filter {
            $0.id != "model" && $0.id != "view_mode" && $0.id != "viewMode"
        }
    }

    private var activeViewId: String {
        viewField?.value.display ?? selectedViewId
    }

    public var body: some View {
        NavigationStack {
            List {
                Section("Model") {
                    if let field = modelField {
                        if let options = field.options, !options.isEmpty, field.readOnly != true {
                            ForEach(options) { option in
                                Button {
                                    onEditField(field.id, option.id)
                                    onDismiss()
                                } label: {
                                    HStack {
                                        Text(option.label)
                                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                                        Spacer()
                                        if field.value.display == option.id {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(GenieTokens.Colors.blueLight)
                                        }
                                    }
                                    .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                                }
                                .disabled(!canEdit)
                            }
                        } else {
                            HStack {
                                Text(field.label)
                                    .foregroundStyle(GenieTokens.Colors.textSecondary)
                                Spacer()
                                Text(field.options?.first(where: { $0.id == field.value.display })?.label ?? field.value.display)
                                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                            }
                            .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                        }
                    } else {
                        Text("Using desktop active model")
                            .foregroundStyle(GenieTokens.Colors.textSecondary)
                    }
                }
                .listRowBackground(GenieTokens.Colors.bgPanel)

                Section("Drill-Down") {
                    NavigationLink {
                        instructionsLevel
                    } label: {
                        HStack {
                            Label("Instructions", systemImage: "text.alignleft")
                            Spacer()
                            Text("View & guidance")
                                .font(.caption)
                                .foregroundStyle(GenieTokens.Colors.textMuted)
                        }
                        .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                    }
                    .accessibilityIdentifier("Instructions")
                }
                .listRowBackground(GenieTokens.Colors.bgPanel)

                if !otherFields.isEmpty {
                    Section("Generation Parameters") {
                        ForEach(otherFields) { field in
                            WorkspaceSettingRow(field: field, enabled: canEdit) { value in
                                onEditField(field.id, value)
                                onDismiss()
                            }
                        }
                    }
                    .listRowBackground(GenieTokens.Colors.bgPanel)
                }
            }
            .scrollContentBackground(.hidden)
            .background(GenieTokens.Colors.bgBase)
            .navigationTitle("Model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDismiss)
                }
            }
        }
    }

    private var instructionsLevel: some View {
        List {
            Section("Camera & Framing") {
                NavigationLink {
                    viewLevel
                } label: {
                    HStack {
                        Label("View", systemImage: "viewfinder")
                        Spacer()
                        Text(ModelViewPreset.allOptions.first(where: { $0.id == activeViewId })?.title ?? activeViewId)
                            .font(.caption)
                            .foregroundStyle(GenieTokens.Colors.blueSoft)
                    }
                    .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                }
                .accessibilityIdentifier("View")
            }
            .listRowBackground(GenieTokens.Colors.bgPanel)

            Section("Custom Instructions") {
                Text("Use the main workspace composer prompt to guide silhouette, materials, and surface style. Desktop manages custom system instruction presets.")
                    .font(.footnote)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
            }
            .listRowBackground(GenieTokens.Colors.bgPanel)
        }
        .scrollContentBackground(.hidden)
        .background(GenieTokens.Colors.bgBase)
        .navigationTitle("Instructions")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var viewLevel: some View {
        List {
            Section("Generation View") {
                ForEach(ModelViewPreset.allOptions) { option in
                    Button {
                        selectedViewId = option.id
                        if let field = viewField, canEdit, field.readOnly != true {
                            onEditField(field.id, option.id)
                        }
                        onDismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                                Text(option.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(GenieTokens.Colors.textMuted)
                            }
                            Spacer()
                            if activeViewId == option.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(GenieTokens.Colors.bluePrimary)
                            }
                        }
                        .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                    }
                    .accessibilityIdentifier(option.title)
                }
            }
            .listRowBackground(GenieTokens.Colors.bgPanel)
        }
        .scrollContentBackground(.hidden)
        .background(GenieTokens.Colors.bgBase)
        .navigationTitle("View")
        .navigationBarTitleDisplayMode(.inline)
    }
}
