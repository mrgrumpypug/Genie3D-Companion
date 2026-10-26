import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@MainActor public struct HomeView: View {
    @ObservedObject var networkService = NetworkService.shared
    @ObservedObject private var model = DesktopWorkspaceModel.shared
    @Binding var selectedTab: Int
    @State private var prompt = ""
    @State private var promptRevision = ""
    @State private var promptDirty = false
    @State private var downloadFile: WorkspaceFile?
    @State private var downloadName = "model.glb"
    @State private var savingDownload = false
    @State private var settings: WorkspaceDocument?
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var importError = ""
    @State private var connectionDetails = false
    @State private var erase = false
    @State private var points: [[String: Double]] = []
    #if DEBUG
    @State private var uiTestWorkspace: WorkspaceDocument?
    #endif
    public init(selectedTab: Binding<Int>) { _selectedTab = selectedTab }
    private var canEdit: Bool { model.synchronized && !model.pending && networkService.connectionState.isConnected && model.workspace?.busy != true }
    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(networkService.currentDesktop == nil ? "Your desktop workspace" : model.workspace?.project.isEmpty == false ? model.workspace!.project : "Untitled project").font(.title2.bold())
                            Text(networkService.currentDesktop?.name ?? "No desktop paired").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button { connectionDetails = true } label: {
                            Label(networkService.connectionState.isConnected ? "Connected" : "Offline", systemImage: networkService.connectionState.isConnected ? "checkmark.shield" : "wifi.slash")
                                .font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 8)
                        }.buttonStyle(.bordered).accessibilityLabel("Desktop connection details")
                    }
                    if !networkService.connectionState.isConnected || !model.synchronized {
                        Label(model.message, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.secondary)
                        if networkService.currentDesktop == nil { Button("Pair with desktop") { selectedTab = 4 }.buttonStyle(.borderedProminent) }
                    }
                    if let workspace = displayedWorkspace {
                        HStack {
                            Text(workspace.mode).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(workspace.stage).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if workspace.stage == "Input" {
                            composer(workspace)
                        } else {
                            workspaceCard {
                                HStack { Text(workspace.stage == "Result" ? "Result" : workspace.stage).font(.headline); Spacer(); Text("\(workspace.inputs.filter { $0.role != "received" && $0.selected }.count) selected").font(.caption).foregroundStyle(.secondary) }
                                if !workspace.prompt.isEmpty { Text(workspace.prompt).font(.callout) }
                                if workspace.stage == "Result", let input = workspace.inputs.first(where: { $0.selected }), let data = input.imageData, let image = UIImage(data: data) {
                                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 300).accessibilityLabel("Current result preview: \(input.name)")
                                }
                                if workspace.inputs.contains(where: { $0.role != "received" }) {
                                    ScrollView(.horizontal) {
                                        HStack(alignment: .top, spacing: 12) {
                                            ForEach(workspace.inputs.filter { $0.role != "received" }) { input in inputTile(input, workspace: workspace) }
                                        }.padding(3)
                                    }
                                }
                            }
                        }
                        if workspace.inputs.contains(where: { $0.role == "received" }) {
                            DisclosureGroup {
                                ScrollView(.horizontal) {
                                    HStack(alignment: .top, spacing: 12) {
                                        ForEach(workspace.inputs.filter { $0.role == "received" }) { input in inputTile(input, workspace: workspace) }
                                    }.padding(3)
                                }
                            } label: { Label("Received photos · not staged", systemImage: "tray.and.arrow.down").font(.subheadline) }
                        }
                        if workspace.stage != "Input" && !workspace.fields.isEmpty {
                            workspaceCard {
                                ForEach(workspace.fields.filter { $0.readOnly == true || $0.id == "model" || $0.id == "octree_resolution" || $0.id == "octreeResolution" }) { field in
                                    HStack { Text(field.label).foregroundStyle(.secondary); Spacer(); Text(field.options?.first(where: { $0.id == field.value.display })?.label ?? field.value.display).multilineTextAlignment(.trailing) }.font(.subheadline)
                                }
                                Button { settings = workspace } label: { HStack { Text(workspace.stage == "Result" ? "Export settings" : "Generation settings"); Spacer(); Image(systemName: "chevron.right") } }
                            }
                        }
                        if workspace.actions.contains(where: { $0.id == "mask_stroke" && $0.enabled }), let input = workspace.inputs.first(where: { $0.selected }), let data = input.imageData, let image = UIImage(data: data) {
                            workspaceCard {
                                Text("Review & refine mask").font(.headline)
                                Toggle("Erase", isOn: $erase)
                                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                                    .overlay { GeometryReader { geometry in
                                        Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0)
                                            .onChanged { value in
                                                guard canEdit, points.count < 127, geometry.size.width > 0, geometry.size.height > 0 else { return }
                                                points.append(["x": Double(min(1, max(0, value.location.x / geometry.size.width))), "y": Double(min(1, max(0, value.location.y / geometry.size.height)))])
                                            }
                                            .onEnded { _ in
                                                guard !points.isEmpty else { return }
                                                let stroke = points; points = []
                                                send(["type": "workspace_action", "action": "mask_stroke", "value": ["points": stroke, "erase": erase, "radius": 0.035]])
                                            })
                                    }}.accessibilityLabel("Mask brush preview")
                            }
                        }
                        if let job = workspace.job {
                            workspaceCard {
                                Label("Generation", systemImage: "cube").font(.headline)
                                Text(job.stage ?? job.state)
                                Text("Job \(job.id)").font(.caption).foregroundStyle(.secondary)
                                if let error = job.error { Text(error).foregroundStyle(.red) }
                                if let progress = job.progress { ProgressView(value: progress); Text("\(Int(progress * 100))%").font(.caption) }
                            }
                        }
                        let actions = workspace.actions.filter { $0.id != "mask_stroke" && !$0.id.hasPrefix("select:") && !$0.id.hasPrefix("include:") && !$0.id.hasPrefix("remove:") }
                        if workspace.stage != "Input", let primary = actions.first {
                            actionButton(primary).buttonStyle(.borderedProminent).controlSize(.large)
                        }
                        if actions.count > 1 {
                            DisclosureGroup("More actions") { ForEach(Array(actions.dropFirst())) { action in actionButton(action).buttonStyle(.bordered) } }
                        }
                        if let file = workspace.download {
                            workspaceCard {
                                Text("Download to phone").font(.headline)
                                Text("\(file.name) · \(String(format: "%.1f", Double(file.size) / 1048576)) MiB").font(.caption)
                                Button("Save GLB to phone") { Task { do { downloadFile = WorkspaceFile(data: try await model.download(file)); downloadName = file.name; savingDownload = true } catch { model.message = error.localizedDescription } } }.disabled(model.downloading || !canEdit).buttonStyle(.bordered)
                                if model.downloading { ProgressView("Downloading GLB…") }
                            }
                        }
                        if !workspace.notice.isEmpty { Text(workspace.notice).font(.footnote).foregroundStyle(.secondary) }
                        Text(model.pending ? "Syncing with desktop…" : model.message).font(.caption).foregroundStyle(.secondary).accessibilityAddTraits(.updatesFrequently)
                    } else if networkService.connectionState.isConnected { ProgressView("Synchronizing desktop workspace…") }
                    Button("Transfer & job activity") { selectedTab = 3 }.font(.subheadline)
                }.padding(20)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            #if DEBUG
            .onAppear { if ProcessInfo.processInfo.arguments.contains("-workspace-ui-fixture") { uiTestWorkspace = Self.makeUITestWorkspace() } }
            #endif
            .navigationTitle("Workspace")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $connectionDetails) {
                NavigationStack {
                    Form {
                        LabeledContent("Desktop", value: networkService.currentDesktop?.name ?? "Not paired")
                        LabeledContent("Connection", value: networkService.connectionState.rawValue)
                        Text(model.message).font(.footnote)
                        Button("Refresh workspace") { Task { await model.refresh() } }
                        Button("Pairing & settings") { connectionDetails = false; selectedTab = 4 }
                    }.navigationTitle("Desktop connection")
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { connectionDetails = false } } }
                }.presentationDetents([.medium, .large])
            }
            .onChange(of: model.workspace?.revision) { _, _ in if !promptDirty { prompt = model.workspace?.prompt ?? ""; promptRevision = model.workspace?.revision ?? "" } }
            .fileExporter(isPresented: $savingDownload, document: downloadFile, contentType: UTType(filenameExtension: "glb") ?? .data, defaultFilename: downloadName) { result in
                switch result { case .success: model.message = "GLB saved to your chosen phone location."; case .failure(let error): model.message = error.localizedDescription }
                downloadFile = nil
            }
            .sheet(item: $settings) { workspace in
                NavigationStack {
                    Form { ForEach(workspace.fields) { field in WorkspaceSettingRow(field: field, enabled: canEdit) { value in send(["type": "workspace_edit", "field": field.id, "value": value, "revision": workspace.revision]); settings = nil } } }
                        .navigationTitle("Settings")
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { settings = nil } } }
                }
            }
            .onChange(of: selectedPhotos) { _, photos in
                Task {
                    importError = ""
                    for photo in photos {
                        do {
                            guard let data = try await photo.loadTransferable(type: Data.self) else { importError = "Photo unavailable."; continue }
                            guard networkService.uploadQueue.count < 20 else { importError = "The queue supports up to 20 photos."; break }
                            let prepared = try CompanionPhotoImport.prepare(data)
                            networkService.enqueuePhoto(fileURL: prepared.url, filename: prepared.name, metadata: nil)
                        } catch { importError = error.localizedDescription }
                    }
                    selectedPhotos = []
                }
            }
        }
    }
    private var displayedWorkspace: WorkspaceDocument? {
        #if DEBUG
        return uiTestWorkspace ?? model.workspace
        #else
        return model.workspace
        #endif
    }
    #if DEBUG
    private static func makeUITestWorkspace() -> WorkspaceDocument? {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 72, height: 72))
        let image = renderer.image { context in
            UIColor.systemBlue.setFill(); context.cgContext.fill(CGRect(x: 0, y: 0, width: 72, height: 72))
            UIColor.systemPurple.setFill(); context.cgContext.fill(CGRect(x: 25, y: 12, width: 30, height: 48))
        }
        guard let png = image.pngData() else { return nil }
        let dataURL = "data:image/png;base64," + png.base64EncodedString()
        let object: [String: Any] = [
            "revision": "fixture", "project": "Example project", "mode": "Image to 3D", "stage": "Input", "prompt": "",
            "inputs": [
                ["id": "one", "name": "Example 1.png", "selected": true, "role": "staged", "order": 0, "previewData": dataURL],
                ["id": "two", "name": "Example 2.png", "selected": false, "role": "staged", "order": 1, "previewData": dataURL]
            ],
            "fields": [["id": "model", "label": "Model", "value": "Hunyuan3D 2.1", "readOnly": true]],
            "actions": [["id": "continue", "label": "Continue", "enabled": false, "reason": "Fixture only"]],
            "notice": "", "busy": false
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? JSONDecoder().decode(WorkspaceDocument.self, from: data)
    }
    #endif
    private func savePrompt(_ workspace: WorkspaceDocument) {
        let text = prompt, revision = promptRevision.isEmpty ? workspace.revision : promptRevision
        Task { await model.send(["type": "workspace_edit", "field": "prompt", "value": text, "revision": revision]); if model.workspace?.prompt == text { promptDirty = false } }
    }
    private func composer(_ workspace: WorkspaceDocument) -> some View {
        let actions = workspace.actions.filter { $0.id != "mask_stroke" && !$0.id.hasPrefix("select:") && !$0.id.hasPrefix("include:") && !$0.id.hasPrefix("remove:") }
        return VStack(alignment: .leading, spacing: 12) {
            if workspace.inputs.contains(where: { $0.role != "received" }) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(workspace.inputs.filter { $0.role != "received" }) { input in
                            compactInput(input, workspace: workspace)
                        }
                    }.padding(3)
                }.accessibilityLabel("Desktop staged inputs")
            }
            TextField("Drop an image or describe your 3D model", text: $prompt, axis: .vertical)
                .lineLimit(2...6)
                .disabled(!canEdit)
                .onChange(of: prompt) { _, text in
                    if text != workspace.prompt && !promptDirty { promptRevision = workspace.revision; promptDirty = true }
                }
            if promptDirty {
                HStack {
                    Text("Unsaved changes").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Save prompt") { savePrompt(workspace) }.disabled(!canEdit)
                }
                if promptRevision != workspace.revision { Text("Desktop changed. Your draft is preserved; review before saving.").font(.caption).foregroundStyle(.orange) }
            }
            if let field = workspace.fields.first(where: { $0.id == "model" }) {
                Text(field.options?.first(where: { $0.id == field.value.display })?.label ?? field.value.display)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 10) {
                Button { selectedTab = 1 } label: { Image(systemName: "camera").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Take photo")
                PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 20, matching: .images) {
                    Image(systemName: "photo.on.rectangle").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("Choose photos")
                if !workspace.fields.isEmpty {
                    Button { settings = workspace } label: { Image(systemName: "slider.horizontal.3").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Generation settings")
                }
                Spacer(minLength: 0)
                if let primary = actions.first {
                    Button { send(["type": "workspace_action", "action": primary.id]) } label: {
                        Image(systemName: "arrow.up").font(.headline).frame(width: 44, height: 44)
                    }.buttonStyle(.borderedProminent).clipShape(Circle())
                        .disabled(!canEdit || !primary.enabled || promptDirty)
                        .accessibilityLabel(primary.label)
                }
            }.buttonStyle(.plain)
            if let primary = actions.first, !primary.enabled, let reason = primary.reason { Text(reason).font(.caption).foregroundStyle(.secondary) }
            if !importError.isEmpty { Text(importError).font(.caption).foregroundStyle(.red) }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).stroke(LinearGradient(colors: [.blue.opacity(0.75), .purple.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5) }
        .accessibilityIdentifier("desktop-composer")
    }
    private func compactInput(_ input: WorkspaceInput, workspace: WorkspaceDocument) -> some View {
        let selection = workspace.actions.first { $0.id == "select:\(input.id)" || $0.id == "include:\(input.id)" }
        let removal = workspace.actions.first { $0.id == "remove:\(input.id)" }
        return ZStack(alignment: .topTrailing) {
            Button {
                if let action = selection { send(["type": "workspace_action", "action": action.id]) }
            } label: {
                Group {
                    if let data = input.imageData, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else { Image(systemName: "photo").foregroundStyle(.secondary) }
                }.frame(width: 72, height: 72).background(Color(uiColor: .tertiarySystemFill))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(input.selected ? Color.accentColor : .clear, lineWidth: 2) }
            }.buttonStyle(.plain).disabled(selection == nil || !canEdit || selection?.enabled == false || promptDirty)
                .accessibilityLabel("\(input.name), \(input.selected ? "selected" : "not selected")")
            if let action = removal {
                Button { send(["type": "workspace_action", "action": action.id]) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black.opacity(0.75)).frame(width: 36, height: 36)
                }.buttonStyle(.plain).disabled(!canEdit || !action.enabled || promptDirty)
                    .accessibilityLabel("Remove \(input.name)")
            }
        }.frame(width: 72, height: 72)
    }
    private func workspaceCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14, content: content).frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }
    private func inputTile(_ input: WorkspaceInput, workspace: WorkspaceDocument) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Group {
                if let data = input.imageData, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else { Label("Preview unavailable", systemImage: "photo").font(.caption).foregroundStyle(.secondary) }
            }.frame(width: 126, height: 116).background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).stroke(input.selected ? Color.accentColor : .clear, lineWidth: 2) }
                .accessibilityLabel(input.name)
            Text(input.name).font(.caption).lineLimit(2)
            Text(input.role == "received" ? "Received · not staged" : input.selected ? "Selected" : "Not selected").font(.caption2).foregroundStyle(.secondary)
            if input.role == "received" && workspace.stage == "Input" { Button("Stage") { send(["type": "workspace_edit", "field": "stage_received", "value": input.id]) }.buttonStyle(.bordered).disabled(!canEdit) }
            ForEach(workspace.actions.filter { $0.id == "select:\(input.id)" || $0.id == "include:\(input.id)" || $0.id == "remove:\(input.id)" }) { action in actionButton(action).buttonStyle(.bordered) }
        }.frame(width: 126, alignment: .leading)
    }
    private func send(_ command: [String: Any]) { Task { await model.send(command) } }
    private func actionButton(_ action: WorkspaceAction) -> some View {
        VStack(alignment: .leading) {
            Button { send(["type": "workspace_action", "action": action.id]) } label: { Text(action.label).frame(maxWidth: .infinity) }.disabled(!canEdit || !action.enabled || promptDirty)
            if !action.enabled, let reason = action.reason { Text(reason).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
extension WorkspaceDocument: Identifiable { var id: String { revision } }
private struct WorkspaceSettingRow: View {
    let field: WorkspaceField; let enabled: Bool; let changed: (Any) -> Void
    @State private var text = ""
    var body: some View {
        Group {
            if field.readOnly == true { LabeledContent(field.label, value: field.value.display) }
            else if let options = field.options {
                Picker(field.label, selection: Binding(get: { field.value.display }, set: { changed($0) })) { ForEach(options) { Text($0.label).tag($0.id) } }
            } else if case .bool(let value) = field.value { Toggle(field.label, isOn: Binding(get: { value }, set: { changed($0) })) }
            else {
                TextField(field.label, text: $text).keyboardType(field.value.isNumber ? .decimalPad : .default).onAppear { text = field.value.display }
                Button("Apply \(field.label)") { if case .number = field.value { if let value = Double(text) { changed(value) } } else { changed(text) } }
            }
        }.disabled(!enabled)
    }
}

private struct WorkspaceFile: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
