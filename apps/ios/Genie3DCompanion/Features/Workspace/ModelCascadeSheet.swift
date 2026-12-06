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

private struct ToolChoice: Identifiable {
    let id: String
    let fieldId: String
    let label: String
    let isSelected: Bool
}

public struct ModelCascadeSheet: View {
    public let workspace: WorkspaceDocument
    public let canEdit: Bool
    public let onEditField: (String, Any) -> Void
    public let onDismiss: () -> Void

    @AppStorage("genie.preferred_view_mode") private var storedViewId: String = "auto"
    @State private var selectedModelId: String = ""
    @State private var selectedToolId: String = "standard"
    @State private var selectedViewId: String = "auto"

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

    private var toolField: WorkspaceField? {
        workspace.fields.first(where: { $0.id == "tool" })
    }

    private var toolChoices: [ToolChoice] {
        let defs: [(fieldId: String, label: String)] = [
            ("batch_mode", "Batch processing"),
            ("photogrammetry_mode", "Advanced photogrammetry"),
            ("cookie_cutter_mode", "Cookie cutter")
        ]
        return defs.compactMap { def in
            guard let field = workspace.fields.first(where: { $0.id == def.fieldId }) else { return nil }
            let isOn: Bool
            if case .bool(let flag) = field.value {
                isOn = flag
            } else {
                isOn = false
            }
            return ToolChoice(id: def.fieldId, fieldId: def.fieldId, label: field.label, isSelected: isOn)
        }
    }

    private var hasModePicker: Bool {
        toolField != nil || !toolChoices.isEmpty
    }

    private var stageSettingsFields: [WorkspaceField] {
        workspace.fields.filter { $0.id != "session_mode" }
    }

    private var currentModelLabel: String {
        guard let field = modelField else { return "Desktop active" }
        let targetId = selectedModelId.isEmpty ? field.value.display : selectedModelId
        return field.options?.first(where: { $0.id == targetId })?.label ?? targetId
    }

    private var currentModeLabel: String {
        if let field = toolField, let opts = field.options {
            return opts.first(where: { $0.id == selectedToolId })?.label ?? selectedToolId
        }
        return toolChoices.first(where: { $0.id == selectedToolId })?.label ?? "Standard"
    }

    private var viewOptions: [WorkspaceOption] {
        if let opts = viewField?.options, !opts.isEmpty {
            return opts
        }
        return ModelViewPreset.allOptions.map { WorkspaceOption(id: $0.id, label: $0.title) }
    }

    private var currentViewLabel: String {
        viewOptions.first(where: { $0.id == selectedViewId })?.label
            ?? ModelViewPreset.allOptions.first(where: { $0.id == selectedViewId })?.title
            ?? selectedViewId
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                GenieTokens.Colors.bgBase.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 14) {
                        if workspace.stage == "Input" {
                            inputOptionsCard
                        } else {
                            stageSettingsCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 20)
                }
            }
            .navigationTitle(workspace.stage == "Input" ? "Options" : "Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDismiss)
                        .fontWeight(.semibold)
                }
            }
            .onAppear { syncFromWorkspace() }
            .onChange(of: workspace.revision) { _, _ in syncFromWorkspace() }
        }
    }

    private var inputOptionsCard: some View {
        VStack(spacing: 0) {
            modelRow

            if hasModePicker {
                rowDivider
                modeRow
            }

            if viewField != nil {
                rowDivider
                viewRow
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
    }

    private var modelRow: some View {
        HStack(spacing: 12) {
            Label("Model", systemImage: "cube")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(GenieTokens.Colors.textPrimary)

            Spacer(minLength: 8)

            if let field = modelField, let options = field.options, !options.isEmpty, field.readOnly != true {
                Menu {
                    ForEach(options) { option in
                        Button {
                            selectedModelId = option.id
                            onEditField(field.id, option.id)
                        } label: {
                            HStack {
                                Text(option.label)
                                if selectedModelId == option.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    dropdownPill(text: currentModelLabel)
                }
                .disabled(!canEdit)
                .accessibilityIdentifier("composer-model-picker")
            } else {
                Text(currentModelLabel)
                    .font(.subheadline)
                    .foregroundStyle(GenieTokens.Colors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("composer-model-value")
            }
        }
        .frame(minHeight: 48)
    }

    private var modeRow: some View {
        HStack(spacing: 12) {
            Label("Mode", systemImage: "wrench.and.screwdriver")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(GenieTokens.Colors.textPrimary)

            Spacer(minLength: 8)

            Menu {
                if let field = toolField, let opts = field.options {
                    ForEach(opts) { option in
                        Button {
                            selectedToolId = option.id
                            onEditField(field.id, option.id)
                        } label: {
                            HStack {
                                Text(option.label)
                                if selectedToolId == option.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } else {
                    Button {
                        let active = toolChoices.first(where: { $0.isSelected })?.fieldId ?? selectedToolId
                        selectedToolId = "standard"
                        if active != "standard" {
                            onEditField(active, false)
                        }
                    } label: {
                        HStack {
                            Text("Standard")
                            if selectedToolId == "standard" {
                                Image(systemName: "checkmark")
                            }
                        }
                    }

                    ForEach(toolChoices) { choice in
                        Button {
                            selectedToolId = choice.id
                            onEditField(choice.fieldId, true)
                        } label: {
                            HStack {
                                Text(choice.label)
                                if selectedToolId == choice.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            } label: {
                dropdownPill(text: currentModeLabel)
            }
            .disabled(!canEdit)
            .accessibilityIdentifier("composer-mode-picker")
        }
        .frame(minHeight: 48)
    }

    @ViewBuilder
    private var viewRow: some View {
        if let field = viewField {
            HStack(spacing: 12) {
                Label("View", systemImage: "viewfinder")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(GenieTokens.Colors.textPrimary)

                Spacer(minLength: 8)

                Menu {
                    ForEach(viewOptions) { option in
                        Button {
                            selectedViewId = option.id
                            storedViewId = option.id
                            if field.readOnly != true {
                                onEditField(field.id, option.id)
                            }
                        } label: {
                            HStack {
                                Text(option.label)
                                if selectedViewId == option.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    dropdownPill(text: currentViewLabel)
                }
                .disabled(!canEdit || field.readOnly == true)
                .accessibilityIdentifier("composer-view-picker")
            }
            .frame(minHeight: 48)
        }
    }

    private var stageSettingsCard: some View {
        VStack(spacing: 0) {
            if stageSettingsFields.isEmpty {
                Text("No editable settings in this stage.")
                    .font(.subheadline)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            } else {
                ForEach(Array(stageSettingsFields.enumerated()), id: \.element.id) { index, field in
                    if index > 0 {
                        rowDivider
                    }
                    WorkspaceSettingRow(field: field, enabled: canEdit) { value in
                        onEditField(field.id, value)
                    }
                    .padding(.vertical, 10)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
    }

    private func dropdownPill(text: String) -> some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(GenieTokens.Colors.blueSoft)
                .lineLimit(1)
                .truncationMode(.tail)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(GenieTokens.Colors.textMuted)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.06), in: Capsule())
        .overlay(
            Capsule()
                .stroke(Color.white.opacity(0.12), lineWidth: 0.75)
        )
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(GenieTokens.Colors.borderSubtle)
            .frame(height: 0.75)
    }

    private func syncFromWorkspace() {
        selectedModelId = modelField?.value.display ?? ""
        if let field = toolField {
            selectedToolId = field.value.display
        } else if let active = toolChoices.first(where: { $0.isSelected }) {
            selectedToolId = active.id
        } else {
            selectedToolId = "standard"
        }
        selectedViewId = viewField?.value.display ?? storedViewId
    }
}
