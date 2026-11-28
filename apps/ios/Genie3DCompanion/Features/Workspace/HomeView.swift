import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@MainActor public struct HomeView: View {
    private static let promptSuggestions: [String] = [
        "Stylized sci-fi drone with brushed titanium panels",
        "Mossy stone lantern with warm weathered detail",
        "Vintage brass compass with clean beveled edges",
        "Low-poly alpine cabin with snow roof",
        "Ceramic espresso cup with matte glaze",
        "Mechanical watch movement with exposed gears"
    ]

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var networkService = NetworkService.shared
    @ObservedObject private var model = DesktopWorkspaceModel.shared
    @Binding var selectedTab: Int

    @FocusState private var composerFocused: Bool
    @State private var prompt = ""
    @State private var promptRevision = ""
    @State private var promptDirty = false
    @State private var downloadFile: WorkspaceFile?
    @State private var downloadName = "model.glb"
    @State private var savingDownload = false
    @State private var showCascadeSheet = false
    @State private var showDesktopMediaSheet = false
    @State private var showPhotoPicker = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var importError = ""
    @State private var connectionDetails = false
    @State private var resolvedPreviewURL: URL?

    #if DEBUG
    @State private var uiTestWorkspace: WorkspaceDocument?
    @State private var uiTestResultFixture = false
    @State private var uiTestEditState = PreviewEditState.defaultState
    #endif

    public init(selectedTab: Binding<Int>) {
        _selectedTab = selectedTab
    }

    private var isFixtureActive: Bool {
        #if DEBUG
        return uiTestWorkspace != nil
        #else
        return false
        #endif
    }

    private var canEdit: Bool {
        if isFixtureActive { return true }
        return model.synchronized
            && !model.pending
            && networkService.connectionState.isConnected
            && model.workspace?.busy != true
    }

    private var displayedWorkspace: WorkspaceDocument? {
        #if DEBUG
        return uiTestWorkspace ?? model.workspace
        #else
        return model.workspace
        #endif
    }

    private var activeEditState: PreviewEditState {
        #if DEBUG
        if uiTestResultFixture { return uiTestEditState }
        #endif
        return model.effectivePreviewEditState ?? displayedWorkspace?.preview3d?.editState ?? .defaultState
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    headerCard

                    if !networkService.connectionState.isConnected || !model.synchronized {
                        statusNoticeBanner
                    }

                    if let workspace = displayedWorkspace {
                        stageHeader(workspace)

                        if workspace.stage == "Input" {
                            composer(workspace)
                        } else {
                            resultOrStageSection(workspace)
                        }

                        if workspace.inputs.contains(where: { $0.role == "received" }) {
                            receivedPhotosSection(workspace)
                        }

                        if workspace.stage != "Input" && !workspace.fields.isEmpty {
                            compactFieldsCard(workspace)
                        }

                        if workspace.actions.contains(where: { $0.id == "mask_stroke" && $0.enabled }),
                           let input = workspace.inputs.first(where: { $0.selected }),
                           let data = input.imageData,
                           let image = UIImage(data: data) {
                            TouchMaskCanvasView(image: image, canEdit: canEdit) { points, erase in
                                send([
                                    "type": "workspace_action",
                                    "action": "mask_stroke",
                                    "value": ["points": points, "erase": erase, "radius": 0.035]
                                ])
                            }
                        }

                        if let job = workspace.job {
                            jobCard(job)
                        }

                        actionsSection(workspace)

                        if let file = workspace.download {
                            downloadCard(file)
                        }

                        if !workspace.notice.isEmpty {
                            Text(workspace.notice)
                                .font(.footnote)
                                .foregroundStyle(GenieTokens.Colors.textSecondary)
                        }

                        Text(model.pending ? "Syncing with desktop…" : model.message)
                            .font(.caption)
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                            .accessibilityAddTraits(.updatesFrequently)
                    } else if networkService.connectionState.isConnected {
                        HStack(spacing: 12) {
                            ProgressView()
                                .tint(GenieTokens.Colors.blueLight)
                            Text("Synchronizing desktop workspace…")
                                .font(.subheadline)
                                .foregroundStyle(GenieTokens.Colors.textSecondary)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .obsidianPanel()
                    }

                    Button {
                        selectedTab = 3
                    } label: {
                        HStack {
                            Label("Transfer & job activity", systemImage: "waveform.path")
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(GenieTokens.Colors.blueSoft)
                        .padding(.horizontal, 14)
                        .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                        .smokedGlass(cornerRadius: GenieTokens.Radius.row)
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
                .frame(maxWidth: horizontalSizeClass == .regular ? 860 : .infinity)
                .frame(maxWidth: .infinity)
            }
            .background(GenieTokens.Colors.bgBase.ignoresSafeArea())
            #if DEBUG
            .onAppear {
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-workspace-result-fixture") {
                    uiTestWorkspace = Self.makeResultFixtureWorkspace()
                    uiTestResultFixture = true
                } else if args.contains("-workspace-ui-fixture") {
                    uiTestWorkspace = Self.makeUITestWorkspace()
                    uiTestResultFixture = false
                }
            }
            #endif
            .navigationTitle("Workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(GenieTokens.Colors.bgPanel, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $connectionDetails) {
                connectionSheet
            }
            .sheet(isPresented: $showCascadeSheet) {
                if let workspace = displayedWorkspace {
                    ModelCascadeSheet(
                        workspace: workspace,
                        canEdit: canEdit,
                        onEditField: { fieldId, value in
                            send(["type": "workspace_edit", "field": fieldId, "value": value, "revision": workspace.revision])
                        },
                        onDismiss: { showCascadeSheet = false }
                    )
                    .presentationDetents([.medium, .large])
                }
            }
            .sheet(isPresented: $showDesktopMediaSheet) {
                desktopMediaPickerSheet
            }
            .photosPicker(
                isPresented: $showPhotoPicker,
                selection: $selectedPhotos,
                maxSelectionCount: 20,
                matching: .images
            )
            .onChange(of: model.workspace?.revision) { _, _ in
                if !promptDirty {
                    prompt = model.workspace?.prompt ?? ""
                    promptRevision = model.workspace?.revision ?? ""
                }
            }
            .fileExporter(
                isPresented: $savingDownload,
                document: downloadFile,
                contentType: UTType(filenameExtension: "glb") ?? .data,
                defaultFilename: downloadName
            ) { result in
                switch result {
                case .success:
                    model.message = "GLB saved to your chosen phone location."
                case .failure(let error):
                    model.message = error.localizedDescription
                }
                downloadFile = nil
            }
            .onChange(of: selectedPhotos) { _, photos in
                guard !photos.isEmpty else { return }
                Task {
                    importError = ""
                    for photo in photos {
                        do {
                            guard let data = try await photo.loadTransferable(type: Data.self) else {
                                importError = "Photo unavailable."
                                continue
                            }
                            guard networkService.uploadQueue.count < 20 else {
                                importError = "The queue supports up to 20 photos."
                                break
                            }
                            let prepared = try CompanionPhotoImport.prepare(data)
                            networkService.enqueuePhoto(
                                fileURL: prepared.url,
                                filename: prepared.name,
                                metadata: nil,
                                uploadMetadata: prepared.uploadMetadata
                            )
                        } catch {
                            importError = error.localizedDescription
                        }
                    }
                    selectedPhotos = []
                }
            }
        }
    }

    private var headerCard: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(networkService.currentDesktop == nil
                    ? "Your desktop workspace"
                    : (model.workspace?.project.isEmpty == false ? model.workspace!.project : "Untitled project"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                Text(networkService.currentDesktop?.name ?? "No desktop paired")
                    .font(.caption)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
            }

            Spacer(minLength: 8)

            Button {
                connectionDetails = true
            } label: {
                ConnectionRouteBadge(
                    state: networkService.connectionState,
                    route: networkService.connectionRoute
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Desktop connection details")
        }
    }

    @ViewBuilder
    private var statusNoticeBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(model.message, systemImage: "exclamationmark.circle")
                .font(.callout)
                .foregroundStyle(GenieTokens.Colors.textSecondary)
            if networkService.currentDesktop == nil {
                Button("Pair with desktop") {
                    selectedTab = 4
                }
                .buttonStyle(.borderedProminent)
                .tint(GenieTokens.Colors.bluePrimary)
                .minTouchTarget()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.md)
    }

    private func stageHeader(_ workspace: WorkspaceDocument) -> some View {
        HStack {
            Text(workspace.mode)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(GenieTokens.Colors.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(GenieTokens.Colors.bluePrimary.opacity(0.18), in: Capsule())

            Spacer()

            Text(workspace.stage)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(GenieTokens.Colors.textSecondary)
        }
    }

    private func composer(_ workspace: WorkspaceDocument) -> some View {
        let actions = workspace.actions.filter {
            $0.id != "mask_stroke"
                && $0.id != "preview_edit"
                && !$0.id.hasPrefix("select:")
                && !$0.id.hasPrefix("include:")
                && !$0.id.hasPrefix("remove:")
        }
        let modelField = workspace.fields.first(where: { $0.id == "model" })
        let modelTitle = modelField?.options?.first(where: { $0.id == modelField?.value.display })?.label
            ?? modelField?.value.display
            ?? "Model"
        let isOmniboxActive = composerFocused || workspace.busy || workspace.job?.state == "running"

        return VStack(alignment: .leading, spacing: 12) {
            if workspace.inputs.contains(where: { $0.role != "received" }) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(workspace.inputs.filter { $0.role != "received" }) { input in
                            compactInput(input, workspace: workspace)
                        }
                    }
                    .padding(3)
                }
                .accessibilityLabel("Desktop staged inputs")
            }

            TextField("Drop an image or describe your 3D model", text: $prompt, axis: .vertical)
                .focused($composerFocused)
                .foregroundStyle(GenieTokens.Colors.textPrimary)
                .tint(GenieTokens.Colors.blueLight)
                .lineLimit(2...6)
                .disabled(!canEdit)
                .onChange(of: prompt) { _, text in
                    if text != workspace.prompt && !promptDirty {
                        promptRevision = workspace.revision
                        promptDirty = true
                    }
                }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.promptSuggestions, id: \.self) { idea in
                        Button {
                            prompt = idea
                            promptRevision = workspace.revision
                            promptDirty = true
                        } label: {
                            Text(idea)
                                .font(.caption2)
                                .foregroundStyle(GenieTokens.Colors.textSecondary)
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(GenieTokens.Colors.bgElevated.opacity(0.75), in: Capsule())
                                .overlay(Capsule().stroke(GenieTokens.Colors.borderSubtle, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canEdit)
                    }
                }
            }

            if promptDirty {
                HStack {
                    Text("Unsaved changes")
                        .font(.caption)
                        .foregroundStyle(GenieTokens.Colors.textMuted)
                    Spacer()
                    Button("Save prompt") { savePrompt(workspace) }
                        .disabled(!canEdit)
                }
                if promptRevision != workspace.revision {
                    Text("Desktop changed. Your draft is preserved; review before saving.")
                        .font(.caption)
                        .foregroundStyle(GenieTokens.Colors.statusConnecting)
                }
            }

            HStack(spacing: 8) {
                Menu {
                    Button {
                        selectedTab = 1
                    } label: {
                        Label("Take photo", systemImage: "camera")
                    }
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label("Photo Library", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        showDesktopMediaSheet = true
                    } label: {
                        Label("Desktop Media", systemImage: "folder.badge.plus")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.headline)
                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                        .frame(width: GenieTokens.Layout.minTouchTarget, height: GenieTokens.Layout.minTouchTarget)
                        .background(GenieTokens.Colors.bgElevated, in: Circle())
                }
                .accessibilityLabel("Add input")

                Button {
                    selectedTab = 1
                } label: {
                    Image(systemName: "camera")
                        .frame(width: GenieTokens.Layout.minTouchTarget, height: GenieTokens.Layout.minTouchTarget)
                        .foregroundStyle(GenieTokens.Colors.textSecondary)
                }
                .accessibilityLabel("Take photo")

                PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 20, matching: .images) {
                    Image(systemName: "photo.on.rectangle")
                        .frame(width: GenieTokens.Layout.minTouchTarget, height: GenieTokens.Layout.minTouchTarget)
                        .foregroundStyle(GenieTokens.Colors.textSecondary)
                }
                .accessibilityLabel("Choose photos")

                Button {
                    showCascadeSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                        Text(modelTitle)
                            .lineLimit(1)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                    .background(GenieTokens.Colors.bgElevated.opacity(0.85), in: Capsule())
                    .overlay(Capsule().stroke(GenieTokens.Colors.borderSubtle, lineWidth: 1))
                }
                .accessibilityLabel("Generation settings")
                .accessibilityIdentifier("model-cascade-button")

                Spacer(minLength: 4)

                if let primary = actions.first {
                    Button {
                        send(["type": "workspace_action", "action": primary.id])
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: GenieTokens.Layout.minTouchTarget, height: GenieTokens.Layout.minTouchTarget)
                            .background(
                                LinearGradient(
                                    colors: [GenieTokens.Colors.bluePrimary, GenieTokens.Colors.violet],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canEdit || !primary.enabled || promptDirty)
                    .opacity((!canEdit || !primary.enabled || promptDirty) ? 0.5 : 1.0)
                    .accessibilityLabel(primary.label)
                }
            }
            .buttonStyle(.plain)

            if let primary = actions.first, !primary.enabled, let reason = primary.reason {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
            }
            if !importError.isEmpty {
                Text(importError)
                    .font(.caption)
                    .foregroundStyle(GenieTokens.Colors.statusError)
            }
        }
        .padding(16)
        .background(GenieTokens.Colors.bgPanel, in: RoundedRectangle(cornerRadius: GenieTokens.Radius.omnibox, style: .continuous))
        .overlay {
            OmniboxBorderView(isActive: isOmniboxActive, cornerRadius: GenieTokens.Radius.omnibox)
        }
        .frame(maxWidth: horizontalSizeClass == .regular ? GenieTokens.Layout.omniboxMaxWidth : .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop-composer")
    }

    @ViewBuilder
    private func resultOrStageSection(_ workspace: WorkspaceDocument) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(workspace.stage == "Result" ? "Result" : workspace.stage)
                    .font(.headline)
                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                Spacer()
                Text("\(workspace.inputs.filter { $0.role != "received" && $0.selected }.count) selected")
                    .font(.caption)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
            }

            if !workspace.prompt.isEmpty {
                Text(workspace.prompt)
                    .font(.callout)
                    .foregroundStyle(GenieTokens.Colors.textSecondary)
            }

            if let preview = workspace.preview3d {
                Preview3DCanvasView(
                    preview: preview,
                    editState: activeEditState,
                    isFixtureMode: isFixtureActive,
                    onResolvedFileURL: { url in
                        resolvedPreviewURL = url
                    }
                )

                PreviewEditToolbar(
                    editState: activeEditState,
                    canEdit: canEdit && workspace.actions.contains(where: { $0.id == "preview_edit" && $0.enabled }),
                    canExport: workspace.download != nil || resolvedPreviewURL != nil,
                    onSendEdit: { payload in
                        #if DEBUG
                        if uiTestResultFixture {
                            uiTestEditState = payload.applyingOptimistically(to: uiTestEditState)
                            return
                        }
                        #endif
                        Task { await model.sendPreviewEdit(payload) }
                    },
                    onExportGLB: {
                        exportModel(workspace)
                    }
                )
            } else if workspace.stage == "Result",
                      let input = workspace.inputs.first(where: { $0.selected }),
                      let data = input.imageData,
                      let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: GenieTokens.Radius.md))
                    .accessibilityLabel("Current result preview: \(input.name)")
            }

            if workspace.inputs.contains(where: { $0.role != "received" }) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(workspace.inputs.filter { $0.role != "received" }) { input in
                            inputTile(input, workspace: workspace)
                        }
                    }
                    .padding(3)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
    }

    private func receivedPhotosSection(_ workspace: WorkspaceDocument) -> some View {
        DisclosureGroup {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(workspace.inputs.filter { $0.role == "received" }) { input in
                        inputTile(input, workspace: workspace)
                    }
                }
                .padding(3)
            }
        } label: {
            Label("Received photos · not staged", systemImage: "tray.and.arrow.down")
                .font(.subheadline)
                .foregroundStyle(GenieTokens.Colors.textPrimary)
        }
        .padding(14)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.md)
    }

    private func compactFieldsCard(_ workspace: WorkspaceDocument) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(workspace.fields.filter {
                $0.readOnly == true || $0.id == "model" || $0.id == "octree_resolution" || $0.id == "octreeResolution"
            }) { field in
                HStack {
                    Text(field.label)
                        .foregroundStyle(GenieTokens.Colors.textMuted)
                    Spacer()
                    Text(field.options?.first(where: { $0.id == field.value.display })?.label ?? field.value.display)
                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                        .multilineTextAlignment(.trailing)
                }
                .font(.subheadline)
            }
            Button {
                showCascadeSheet = true
            } label: {
                HStack {
                    Text(workspace.stage == "Result" ? "Export settings" : "Generation settings")
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .foregroundStyle(GenieTokens.Colors.blueLight)
                .frame(minHeight: GenieTokens.Layout.minTouchTarget)
            }
        }
        .padding(16)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
    }

    private func jobCard(_ job: WorkspaceJob) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Generation", systemImage: "cube")
                .font(.headline)
                .foregroundStyle(GenieTokens.Colors.textPrimary)
            Text(job.stage ?? job.state)
                .foregroundStyle(GenieTokens.Colors.textSecondary)
            Text("Job \(job.id)")
                .font(.caption)
                .foregroundStyle(GenieTokens.Colors.textMuted)
            if let error = job.error {
                Text(error)
                    .foregroundStyle(GenieTokens.Colors.statusError)
            }
            if let progress = job.progress {
                ProgressView(value: progress)
                    .tint(GenieTokens.Colors.bluePrimary)
                Text("\(Int(progress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(GenieTokens.Colors.blueSoft)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
    }

    @ViewBuilder
    private func actionsSection(_ workspace: WorkspaceDocument) -> some View {
        let actions = workspace.actions.filter {
            $0.id != "mask_stroke"
                && $0.id != "preview_edit"
                && !$0.id.hasPrefix("select:")
                && !$0.id.hasPrefix("include:")
                && !$0.id.hasPrefix("remove:")
        }
        if workspace.stage != "Input", let primary = actions.first {
            actionButton(primary)
                .buttonStyle(.borderedProminent)
                .tint(GenieTokens.Colors.bluePrimary)
                .controlSize(.large)
        }
        if actions.count > 1 {
            DisclosureGroup("More actions") {
                VStack(spacing: 8) {
                    ForEach(Array(actions.dropFirst())) { action in
                        actionButton(action)
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.top, 8)
            }
            .padding(14)
            .obsidianPanel(cornerRadius: GenieTokens.Radius.md)
        }
    }

    private func downloadCard(_ file: WorkspaceDownload) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Download to phone")
                .font(.headline)
                .foregroundStyle(GenieTokens.Colors.textPrimary)
            Text("\(file.name) · \(String(format: "%.1f", Double(file.size) / 1_048_576)) MiB")
                .font(.caption)
                .foregroundStyle(GenieTokens.Colors.textMuted)
            Button("Save GLB to phone") {
                Task {
                    do {
                        downloadFile = WorkspaceFile(data: try await model.download(file))
                        downloadName = file.name
                        savingDownload = true
                    } catch {
                        model.message = error.localizedDescription
                    }
                }
            }
            .disabled(model.downloading || !canEdit)
            .buttonStyle(.borderedProminent)
            .tint(GenieTokens.Colors.bluePrimary)
            .minTouchTarget()

            if model.downloading {
                ProgressView("Downloading GLB…")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
    }

    private var connectionSheet: some View {
        NavigationStack {
            Form {
                LabeledContent("Desktop", value: networkService.currentDesktop?.name ?? "Not paired")
                LabeledContent("Connection", value: networkService.connectionState.rawValue)
                LabeledContent("Route", value: networkService.connectionRoute.rawValue)
                Text(model.message)
                    .font(.footnote)
                Button("Refresh workspace") {
                    Task { await model.refresh() }
                }
                Button("Pairing & settings") {
                    connectionDetails = false
                    selectedTab = 4
                }
            }
            .navigationTitle("Desktop connection")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { connectionDetails = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var desktopMediaPickerSheet: some View {
        NavigationStack {
            List {
                if model.mediaLoading {
                    ProgressView("Loading desktop media…")
                } else if model.mediaItems.isEmpty {
                    Text("No desktop media items returned yet.")
                        .foregroundStyle(GenieTokens.Colors.textMuted)
                } else {
                    ForEach(model.mediaItems) { item in
                        Button {
                            send(["type": "workspace_edit", "field": "stage_received", "value": item.id])
                            showDesktopMediaSheet = false
                        } label: {
                            HStack {
                                Image(systemName: item.kind == .mesh ? "cube" : "photo")
                                    .foregroundStyle(GenieTokens.Colors.blueLight)
                                VStack(alignment: .leading) {
                                    Text(item.name)
                                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                                    Text(item.kind.rawValue.capitalized)
                                        .font(.caption)
                                        .foregroundStyle(GenieTokens.Colors.textMuted)
                                }
                                Spacer()
                                Text("Stage")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(GenieTokens.Colors.blueSoft)
                            }
                            .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                        }
                    }
                }
            }
            .navigationTitle("Desktop Media")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showDesktopMediaSheet = false }
                }
            }
            .task {
                await model.loadMediaList(kind: "image")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func exportModel(_ workspace: WorkspaceDocument) {
        if let file = workspace.download {
            Task {
                do {
                    downloadFile = WorkspaceFile(data: try await model.download(file))
                    downloadName = file.name
                    savingDownload = true
                } catch {
                    model.message = error.localizedDescription
                }
            }
        } else if let previewURL = resolvedPreviewURL,
                  let data = try? Data(contentsOf: previewURL) {
            downloadFile = WorkspaceFile(data: data)
            downloadName = "\(workspace.preview3d?.id ?? "preview").glb"
            savingDownload = true
        }
    }

    private func savePrompt(_ workspace: WorkspaceDocument) {
        let text = prompt
        let revision = promptRevision.isEmpty ? workspace.revision : promptRevision
        Task {
            await model.send(["type": "workspace_edit", "field": "prompt", "value": text, "revision": revision])
            if model.workspace?.prompt == text { promptDirty = false }
        }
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
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "photo")
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                    }
                }
                .frame(width: 72, height: 72)
                .background(GenieTokens.Colors.bgElevated)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(input.selected ? GenieTokens.Colors.bluePrimary : .clear, lineWidth: 2)
                }
            }
            .buttonStyle(.plain)
            .disabled(selection == nil || !canEdit || selection?.enabled == false || promptDirty)
            .accessibilityLabel("\(input.name), \(input.selected ? "selected" : "not selected")")

            if let action = removal {
                Button {
                    send(["type": "workspace_action", "action": action.id])
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white, .black.opacity(0.75))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .disabled(!canEdit || !action.enabled || promptDirty)
                .accessibilityLabel("Remove \(input.name)")
            }
        }
        .frame(width: 72, height: 72)
    }

    private func inputTile(_ input: WorkspaceInput, workspace: WorkspaceDocument) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Group {
                if let data = input.imageData, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    Label("Preview unavailable", systemImage: "photo")
                        .font(.caption)
                        .foregroundStyle(GenieTokens.Colors.textMuted)
                }
            }
            .frame(width: 126, height: 116)
            .background(GenieTokens.Colors.bgElevated, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(input.selected ? GenieTokens.Colors.bluePrimary : .clear, lineWidth: 2)
            }
            .accessibilityLabel(input.name)

            Text(input.name)
                .font(.caption)
                .foregroundStyle(GenieTokens.Colors.textPrimary)
                .lineLimit(2)

            Text(input.role == "received" ? "Received · not staged" : input.selected ? "Selected" : "Not selected")
                .font(.caption2)
                .foregroundStyle(GenieTokens.Colors.textMuted)

            if input.role == "received" && workspace.stage == "Input" {
                Button("Stage") {
                    send(["type": "workspace_edit", "field": "stage_received", "value": input.id])
                }
                .buttonStyle(.bordered)
                .disabled(!canEdit)
            }
            ForEach(workspace.actions.filter {
                $0.id == "select:\(input.id)" || $0.id == "include:\(input.id)" || $0.id == "remove:\(input.id)"
            }) { action in
                actionButton(action).buttonStyle(.bordered)
            }
        }
        .frame(width: 126, alignment: .leading)
    }

    private func send(_ command: [String: Any]) {
        Task { await model.send(command) }
    }

    private func actionButton(_ action: WorkspaceAction) -> some View {
        VStack(alignment: .leading) {
            Button {
                send(["type": "workspace_action", "action": action.id])
            } label: {
                Text(action.label)
                    .frame(maxWidth: .infinity, minHeight: GenieTokens.Layout.minTouchTarget)
            }
            .disabled(!canEdit || !action.enabled || promptDirty)
            if !action.enabled, let reason = action.reason {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
            }
        }
    }

    #if DEBUG
    private static func makeUITestWorkspace() -> WorkspaceDocument? {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 72, height: 72))
        let image = renderer.image { context in
            UIColor.systemBlue.setFill()
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 72, height: 72))
            UIColor.systemPurple.setFill()
            context.cgContext.fill(CGRect(x: 25, y: 12, width: 30, height: 48))
        }
        guard let png = image.pngData() else { return nil }
        let dataURL = "data:image/png;base64," + png.base64EncodedString()
        let object: [String: Any] = [
            "protocol": 1,
            "revision": "fixture",
            "project": "Example project",
            "mode": "Image to 3D",
            "stage": "Input",
            "prompt": "",
            "inputs": [
                ["id": "one", "name": "Example 1.png", "selected": true, "role": "staged", "order": 0, "previewData": dataURL],
                ["id": "two", "name": "Example 2.png", "selected": false, "role": "staged", "order": 1, "previewData": dataURL]
            ],
            "fields": [["id": "model", "label": "Model", "value": "Hunyuan3D 2.1", "readOnly": true]],
            "actions": [["id": "continue", "label": "Continue", "enabled": false, "reason": "Fixture only"]],
            "notice": "",
            "busy": false
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? JSONDecoder().decode(WorkspaceDocument.self, from: data)
    }

    private static func makeResultFixtureWorkspace() -> WorkspaceDocument? {
        let object: [String: Any] = [
            "protocol": 1,
            "revision": "result-fixture",
            "project": "Preview Fixture",
            "mode": "Image to 3D",
            "stage": "Result",
            "prompt": "Stylized alpine lantern",
            "inputs": [],
            "fields": [["id": "model", "label": "Model", "value": "Hunyuan3D 2.1", "readOnly": true]],
            "actions": [["id": "preview_edit", "label": "Edit Preview", "enabled": true]],
            "notice": "",
            "busy": false,
            "preview3d": [
                "id": "mesh_fixture",
                "revision": 1,
                "sha256": String(repeating: "a", count: 64),
                "size": 1024,
                "triangles": 12400,
                "format": "glb",
                "editState": [
                    "pitchDeg": 0,
                    "yawDeg": 0,
                    "rollDeg": 0,
                    "autoLeveled": false,
                    "textures": true,
                    "wireframe": false,
                    "spin": false,
                    "lighting": "studio",
                    "materialPreset": "original"
                ]
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? JSONDecoder().decode(WorkspaceDocument.self, from: data)
    }
    #endif
}
