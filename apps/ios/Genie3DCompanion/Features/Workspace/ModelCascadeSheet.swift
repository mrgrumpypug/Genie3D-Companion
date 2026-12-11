import SwiftUI

public struct ModelViewPreset: Identifiable, Hashable {
    public let id: String
    public let title: String
    public let subtitle: String

    public static let allOptions: [ModelViewPreset] = [
        ModelViewPreset(id: "auto", title: "Auto (3/4)", subtitle: "Default three-quarter view"),
        ModelViewPreset(id: "three_quarter", title: "Front 3/4", subtitle: "View the front and one side"),
        ModelViewPreset(id: "front", title: "Front", subtitle: "Look straight at the front"),
        ModelViewPreset(id: "side", title: "Side Profile", subtitle: "Look straight at the side"),
        ModelViewPreset(id: "rear_three_quarter", title: "Rear 3/4", subtitle: "View the rear and one side")
    ]
}

public struct ModelCascadeSheet: View {
    public let workspace: WorkspaceDocument
    public let canEdit: Bool
    public let onEditField: (String, Any) -> Void
    public let onDismiss: () -> Void

    @AppStorage("genie.preferred_view_mode") private var storedViewId = "auto"
    @State private var selectedModelId = ""
    @State private var selectedToolId = "standard"
    @State private var selectedViewId = "auto"
    @State private var showStageSettings = false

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

    private var modelField: WorkspaceField? { workspace.fields.first { $0.id == "model" } }
    private var toolField: WorkspaceField? { workspace.fields.first { $0.id == "tool" } }
    private var viewField: WorkspaceField? {
        workspace.fields.first { $0.id == "view_mode" || $0.id == "viewMode" }
    }

    private var toolFields: [WorkspaceField] {
        ["batch_mode", "photogrammetry_mode", "cookie_cutter_mode"].compactMap { id in
            workspace.fields.first { $0.id == id }
        }
    }

    private var modeOptions: [WorkspaceOption] {
        if let options = toolField?.options, !options.isEmpty { return options }
        guard !toolFields.isEmpty else { return [] }
        return [WorkspaceOption(id: "standard", label: "Standard")] + toolFields.map {
            WorkspaceOption(id: $0.id, label: $0.label)
        }
    }

    private var viewOptions: [WorkspaceOption] {
        if let options = viewField?.options, !options.isEmpty { return options }
        return ModelViewPreset.allOptions.map { WorkspaceOption(id: $0.id, label: $0.title) }
    }

    private var stageSettingsFields: [WorkspaceField] {
        workspace.fields.filter { $0.id != "session_mode" }
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if workspace.stage == "Input" {
                        inputOptions
                    } else {
                        stageSettings
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(GenieTokens.Colors.bgBase.opacity(0.45))
            .navigationTitle(workspace.stage == "Input" ? "Options" : "Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDismiss)
                }
            }
            .onAppear(perform: syncFromWorkspace)
            .onChange(of: workspace.revision) { _, _ in syncFromWorkspace() }
            .onChange(of: workspace.stage) { _, _ in showStageSettings = false }
        }
        .presentationBackground(.regularMaterial)
    }

    private var inputOptions: some View {
        VStack(spacing: 0) {
            let modelOptions = modelField?.options ?? []
            if modelField?.readOnly != true && !modelOptions.isEmpty {
                optionMenu("Model", icon: "cube", selection: selectedModelId, options: modelOptions) { id in
                    selectedModelId = id
                    onEditField("model", id)
                }
                .accessibilityIdentifier("composer-model-picker")
            } else {
                optionLabel("Model", icon: "cube", value: selectedLabel(selectedModelId, in: modelOptions, fallback: "Desktop active"), opensMenu: false)
                    .accessibilityIdentifier("composer-model-value")
            }

            if !modeOptions.isEmpty {
                rowDivider
                optionMenu(
                    "Mode", icon: "wrench.and.screwdriver", selection: selectedToolId,
                    options: modeOptions, detail: modeDetail, isOptionEnabled: canChooseMode, select: chooseMode
                )
                    .disabled(toolField?.readOnly == true)
                    .accessibilityIdentifier("composer-mode-picker")
            }

            if let viewField {
                rowDivider
                optionMenu("View", icon: "viewfinder", selection: selectedViewId, options: viewOptions, detail: viewDetail) { id in
                    selectedViewId = id
                    storedViewId = id
                    onEditField(viewField.id, id)
                }
                .disabled(viewField.readOnly == true)
                .accessibilityIdentifier("composer-view-picker")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
    }

    private var stageSettings: some View {
        Group {
            if stageSettingsFields.isEmpty {
                Text("No settings in this stage.")
                    .font(.subheadline)
                    .foregroundStyle(GenieTokens.Colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                DisclosureGroup(isExpanded: $showStageSettings) {
                    VStack(spacing: 0) {
                        ForEach(stageSettingsFields) { field in
                            rowDivider
                            WorkspaceSettingRow(field: field, enabled: canEdit) { value in
                                onEditField(field.id, value)
                            }
                            .pickerStyle(.menu)
                            .padding(.vertical, 10)
                        }
                    }
                } label: {
                    Text(workspace.stage == "Result" ? "Export settings" : "Generation settings")
                        .font(.body.weight(.medium))
                        .frame(minHeight: 44)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
    }

    private func optionMenu(
        _ title: String, icon: String, selection: String, options: [WorkspaceOption],
        detail: @escaping (String) -> String? = { _ in nil },
        isOptionEnabled: @escaping (String) -> Bool = { _ in true },
        select: @escaping (String) -> Void
    ) -> some View {
        let value = selectedLabel(selection, in: options, fallback: "Choose")
        return Menu {
            ForEach(options) { option in
                Toggle(isOn: Binding(
                    get: { selection == option.id },
                    set: { if $0 { select(option.id) } }
                )) {
                    Text(option.label)
                    if let subtitle = detail(option.id) { Text(subtitle) }
                }
                .disabled(!isOptionEnabled(option.id))
                .menuActionDismissBehavior(.enabled)
            }
        } label: {
            optionLabel(title, icon: icon, value: value, opensMenu: true)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .disabled(!canEdit)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private func optionLabel(_ title: String, icon: String, value: String, opensMenu: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(GenieTokens.Colors.blueSoft)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(GenieTokens.Colors.textSecondary)
            }
            Spacer(minLength: 8)
            if opensMenu {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(GenieTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }

    private var rowDivider: some View {
        Divider().padding(.leading, 38)
    }

    private func selectedLabel(_ id: String, in options: [WorkspaceOption], fallback: String) -> String {
        options.first { $0.id == id }?.label ?? (id.isEmpty ? fallback : id)
    }

    private func modeDetail(_ id: String) -> String? {
        switch id {
        case "standard": return "Work on one model at a time"
        case "batch", "batch_mode": return "Process multiple inputs as a batch"
        case "photogrammetry", "photogrammetry_mode": return "Reconstruct from several angles"
        case "cookie_cutter", "cookie_cutter_mode": return "Turn an image into a cutter"
        default: return nil
        }
    }

    private func viewDetail(_ id: String) -> String? {
        ModelViewPreset.allOptions.first { $0.id == id }?.subtitle
    }

    private func canChooseMode(_ id: String) -> Bool {
        guard toolField?.options?.isEmpty != false else { return toolField?.readOnly != true }
        let target = id == "standard" ? selectedToolId : id
        return toolFields.first(where: { $0.id == target })?.readOnly != true
    }

    private func chooseMode(_ id: String) {
        if let field = toolField, field.options?.contains(where: { $0.id == id }) == true {
            onEditField(field.id, id)
        } else if id == "standard", selectedToolId != "standard" {
            onEditField(selectedToolId, false)
        } else if let field = toolFields.first(where: { $0.id == id }), field.readOnly != true {
            onEditField(field.id, true)
        }
        selectedToolId = id
    }

    private func syncFromWorkspace() {
        selectedModelId = modelField?.value.display ?? ""
        if let field = toolField, field.options?.isEmpty == false {
            selectedToolId = field.value.display
        } else {
            selectedToolId = toolFields.first { $0.value == .bool(true) }?.id ?? "standard"
        }
        selectedViewId = viewField?.value.display ?? storedViewId
    }
}
