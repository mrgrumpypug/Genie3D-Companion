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
                    if let workspace = model.workspace {
                        HStack {
                            Text(workspace.mode).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(workspace.stage).font(.subheadline).foregroundStyle(.secondary)
                        }
                        workspaceCard {
                            HStack { Text(workspace.stage == "Input" ? "Desktop omnibox" : workspace.stage == "Result" ? "Result" : workspace.stage).font(.headline); Spacer(); Text("\(workspace.inputs.filter { $0.role != "received" && $0.selected }.count) selected").font(.caption).foregroundStyle(.secondary) }
                            if workspace.stage == "Input" {
                                TextField("Drop an image or describe your 3D model", text: $prompt, axis: .vertical)
                                    .lineLimit(2...6).padding(.vertical, 10)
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
                            } else if !workspace.prompt.isEmpty { Text(workspace.prompt).font(.callout) }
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
                            if workspace.stage == "Input" {
                            Divider()
                            HStack {
                                Button { selectedTab = 1 } label: { Label("Camera", systemImage: "camera") }
                                Spacer()
                                PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 20, matching: .images) { Label("Photos", systemImage: "photo.on.rectangle") }
                            }.buttonStyle(.bordered)
                            }
                            if !importError.isEmpty { Text(importError).font(.caption).foregroundStyle(.red) }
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
                        if !workspace.fields.isEmpty {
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
                        if let primary = actions.first {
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
    private func savePrompt(_ workspace: WorkspaceDocument) {
        let text = prompt, revision = promptRevision.isEmpty ? workspace.revision : promptRevision
        Task { await model.send(["type": "workspace_edit", "field": "prompt", "value": text, "revision": revision]); if model.workspace?.prompt == text { promptDirty = false } }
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
