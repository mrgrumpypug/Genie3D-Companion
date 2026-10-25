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
    @State private var erase = false
    @State private var points: [[String: Double]] = []
    public init(selectedTab: Binding<Int>) { _selectedTab = selectedTab }
    private var canEdit: Bool { model.synchronized && !model.pending && networkService.connectionState.isConnected && model.workspace?.busy != true }
    public var body: some View {
        NavigationStack {
            List {
                Section("Desktop connection") {
                    LabeledContent(networkService.currentDesktop?.name ?? "No desktop paired", value: networkService.connectionState.rawValue)
                    if networkService.currentDesktop == nil { Button("Pair with Desktop") { selectedTab = 4 } }
                    Text(model.message).font(.footnote).foregroundStyle(.secondary).accessibilityAddTraits(.updatesFrequently)
                    Button("Refresh workspace") { Task { await model.refresh() } }
                }
                if let workspace = model.workspace {
                    Section("Desktop workspace") {
                        Text(workspace.project.isEmpty ? "Untitled project" : workspace.project).font(.headline)
                        Text("\(workspace.mode) · \(workspace.stage)").font(.subheadline)
                        if workspace.stage == "Input" {
                            TextField("Prompt", text: $prompt, axis: .vertical).lineLimit(3...8)
                                .onChange(of: prompt) { _, text in
                                    if text != workspace.prompt && !promptDirty { promptRevision = workspace.revision; promptDirty = true }
                                }
                            Button("Apply prompt") { let text = prompt; let revision = promptRevision.isEmpty ? workspace.revision : promptRevision; Task { await model.send(["type": "workspace_edit", "field": "prompt", "value": text, "revision": revision]); if model.workspace?.prompt == text { promptDirty = false } } }.disabled(!canEdit)
                            if promptDirty && promptRevision != workspace.revision { Text("Desktop changed. Your draft is preserved; applying it requires review.").font(.footnote).foregroundStyle(.orange) }
                        } else if !workspace.prompt.isEmpty { Text(workspace.prompt) }
                        ForEach(workspace.inputs) { input in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top) {
                                    if let data = input.imageData, let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFit().frame(width: 80, height: 80).accessibilityLabel(input.name) }
                                    VStack(alignment: .leading) {
                                        Text(input.name)
                                        Text(input.role == "received" ? "Received on desktop · not staged" : input.selected ? "Staged / selected" : "Not selected").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                if input.role == "received" && workspace.stage == "Input" { Button("Stage in workspace") { send(["type": "workspace_edit", "field": "stage_received", "value": input.id]) }.disabled(!canEdit) }
                                ForEach(workspace.actions.filter { $0.id == "select:\(input.id)" || $0.id == "include:\(input.id)" }) { action in actionButton(action) }
                            }
                        }
                        if workspace.inputs.isEmpty { Text("No inputs staged in desktop workspace.").foregroundStyle(.secondary) }
                        HStack {
                            Button("Take photo") { selectedTab = 1 }
                            Spacer()
                            PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 20, matching: .images) { Text("Choose photos") }
                        }
                        Text("Photos arrive in desktop intake. Stage received photos explicitly above.").font(.footnote).foregroundStyle(.secondary)
                        if !importError.isEmpty { Text(importError).foregroundStyle(.red) }
                        if !workspace.fields.isEmpty { Button("Settings") { settings = workspace } }
                    }
                    if workspace.actions.contains(where: { $0.id == "mask_stroke" && $0.enabled }), let input = workspace.inputs.first(where: { $0.selected }), let data = input.imageData, let image = UIImage(data: data) {
                        Section("Refine mask") {
                            Toggle("Erase", isOn: $erase)
                            Text("Draw on the preview. Changes are applied to the desktop mask.").font(.caption)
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
                        Section("Generation") {
                            Text("Job \(job.id)").font(.caption)
                            Text(job.state)
                            if let stage = job.stage { Text(stage).font(.footnote) }
                            if let error = job.error { Text(error).foregroundStyle(.red) }
                            if let progress = job.progress { ProgressView(value: progress); Text("\(Int(progress * 100))%") }
                        }
                    }
                    if let file = workspace.download {
                        Section("Download to phone") {
                            Text("\(file.name) · \(String(format: "%.1f", Double(file.size) / 1048576)) MiB")
                            Button("Save GLB to phone") { Task { do { downloadFile = WorkspaceFile(data: try await model.download(file)); downloadName = file.name; savingDownload = true } catch { model.message = error.localizedDescription } } }.disabled(model.downloading || !canEdit)
                            if model.downloading { ProgressView("Downloading GLB…") }
                        }
                    }
                    Section(workspace.stage == "Result" ? "Result actions" : "Next step") {
                        if !workspace.notice.isEmpty { Text(workspace.notice).font(.footnote) }
                        ForEach(workspace.actions.filter { $0.id != "mask_stroke" && !$0.id.hasPrefix("select:") && !$0.id.hasPrefix("include:") }) { action in actionButton(action) }
                    }
                }
                Section { Button("Transfer activity") { selectedTab = 3 } }
            }
            .navigationTitle("Genie3D")
            .task { while !Task.isCancelled { await model.refresh(); try? await Task.sleep(nanoseconds: 2_500_000_000) } }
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
                            guard let data = try await photo.loadTransferable(type: Data.self), data.count <= 32 * 1024 * 1024, let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.95), jpeg.count <= 32 * 1024 * 1024 else { importError = "Choose images up to 32 MiB."; continue }
                            guard networkService.uploadQueue.count < 20 else { importError = "The queue supports up to 20 photos."; break }
                            let name = "gallery-\(UUID().uuidString).jpg", url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
                            try jpeg.write(to: url, options: .atomic); networkService.enqueuePhoto(fileURL: url, filename: name, metadata: nil)
                        } catch { importError = error.localizedDescription }
                    }
                    selectedPhotos = []
                }
            }
        }
    }
    private func send(_ command: [String: Any]) { Task { await model.send(command) } }
    private func actionButton(_ action: WorkspaceAction) -> some View {
        VStack(alignment: .leading) {
            Button(action.label) { send(["type": "workspace_action", "action": action.id]) }.disabled(!canEdit || !action.enabled)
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
                TextField(field.label, text: $text).keyboardType(.decimalPad).onAppear { text = field.value.display }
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
