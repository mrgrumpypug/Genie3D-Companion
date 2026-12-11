import SwiftUI
import Photos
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
    @ObservedObject private var telemetryStore = RemoteTelemetryStore.shared
    @Binding var selectedTab: Int
    private let onOpenSidebar: (() -> Void)?
    private let onOpenPairing: () -> Void

    @FocusState private var composerFocused: Bool
    @State private var prompt = ""
    @State private var promptDirty = false
    @State private var downloadFile: WorkspaceFile?
    @State private var downloadName = "model.glb"
    @State private var savingDownload = false
    @State private var showCascadeSheet = false
    @State private var showInputPicker = false
    @State private var pendingInputSource: WorkspaceInputSource?
    @State private var showDesktopMediaSheet = false
    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var importingPhotos = false
    @State private var importError = ""
    @State private var resolvedPreviewURL: URL?

    #if DEBUG
    @State private var uiTestWorkspace: WorkspaceDocument?
    @State private var uiTestResultFixture = false
    @State private var uiTestEditState = PreviewEditState.defaultState
    #endif

    public init(
        selectedTab: Binding<Int>,
        onOpenSidebar: (() -> Void)? = nil,
        onOpenPairing: @escaping () -> Void = {}
    ) {
        _selectedTab = selectedTab
        self.onOpenSidebar = onOpenSidebar
        self.onOpenPairing = onOpenPairing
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
            ZStack {
                GenieTokens.Colors.bgBase.ignoresSafeArea()
                studioWireframeGrid
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                VStack(spacing: 0) {
                    topBar

                    if !isFixtureActive && !networkService.connectionState.isConnected {
                        disconnectedToast
                    }

                    GeometryReader { scrollProxy in
                        let isComposerCentered = displayedWorkspace == nil || displayedWorkspace?.stage == "Input"
                        ScrollView {
                            VStack(spacing: 0) {
                                if isComposerCentered {
                                    Spacer(minLength: 16)
                                }

                                VStack(alignment: isComposerCentered ? .center : .leading, spacing: 16) {
                                    if let workspace = displayedWorkspace {
                                        if workspace.stage == "Input" {
                                            desktopWordmark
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

                                        if model.pending && !showCascadeSheet {
                                            HStack(spacing: 6) {
                                                ProgressView()
                                                    .controlSize(.mini)
                                                    .tint(GenieTokens.Colors.blueLight)
                                                Text("Syncing…")
                                                    .font(.caption)
                                                    .foregroundStyle(GenieTokens.Colors.textMuted)
                                            }
                                        }
                                    } else if networkService.connectionState.isConnected {
                                        HStack(spacing: 12) {
                                            ProgressView()
                                                .tint(GenieTokens.Colors.blueLight)
                                            Text("Synchronizing workspace…")
                                                .font(.subheadline)
                                                .foregroundStyle(GenieTokens.Colors.textSecondary)
                                        }
                                        .padding(16)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .obsidianPanel()
                                    } else {
                                        desktopWordmark
                                        composer(nil)
                                    }
                                }
                                .frame(maxWidth: horizontalSizeClass == .regular ? 860 : .infinity)
                                .frame(maxWidth: .infinity)

                                if isComposerCentered {
                                    Spacer(minLength: 24)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                            .padding(.bottom, 20)
                            .frame(minHeight: scrollProxy.size.height)
                            .background(
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if composerFocused {
                                            dismissKeyboard()
                                        }
                                    }
                            )
                        }
                        .scrollDismissesKeyboard(.interactively)
                    }
                }
            }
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
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        dismissKeyboard()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("keyboard-done-button")
                }
            }
            .sheet(isPresented: $showCascadeSheet, onDismiss: {
                DispatchQueue.main.async {
                    dismissKeyboard()
                }
            }) {
                if let workspace = displayedWorkspace {
                    ModelCascadeSheet(
                        workspace: workspace,
                        canEdit: canEdit,
                        onEditField: { fieldId, value in
                            send(["type": "workspace_edit", "field": fieldId, "value": value, "revision": workspace.revision])
                        },
                        onDismiss: { showCascadeSheet = false }
                    )
                    .presentationDetents(workspace.stage == "Input" ? [.height(320), .large] : [.medium, .large])
                    .presentationDragIndicator(.visible)
                }
            }
            .sheet(isPresented: $showInputPicker, onDismiss: openSelectedInputSource) {
                WorkspaceInputPicker(
                    desktopConnected: networkService.connectionState.isConnected,
                    availableQueueSlots: max(0, 20 - networkService.uploadQueue.count)
                ) { source in
                    pendingInputSource = source
                    showInputPicker = false
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showDesktopMediaSheet, onDismiss: {
                DispatchQueue.main.async {
                    dismissKeyboard()
                }
            }) {
                desktopMediaPickerSheet
            }
            .onChange(of: showPhotoPicker) { _, presented in
                if !presented {
                    DispatchQueue.main.async {
                        dismissKeyboard()
                    }
                }
            }
            .onChange(of: showFileImporter) { _, presented in
                if !presented {
                    DispatchQueue.main.async {
                        dismissKeyboard()
                    }
                }
            }
            .photosPicker(
                isPresented: $showPhotoPicker,
                selection: $selectedPhotos,
                maxSelectionCount: 20,
                matching: .images
            )
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.image],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    enqueueImageURLs(urls)
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            .onChange(of: model.workspace?.revision) { _, _ in
                if !promptDirty {
                    prompt = model.workspace?.prompt ?? ""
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
                selectedPhotos = []
                importingPhotos = true
                Task {
                    defer { importingPhotos = false }
                    importError = ""
                    for photo in photos {
                        do {
                            guard let data = try await photo.loadTransferable(type: Data.self) else {
                                importError = "Photo unavailable."
                                continue
                            }
                            if try !enqueueImage(data) { break }
                        } catch {
                            importError = error.localizedDescription
                        }
                    }
                }
            }
        }
    }

    private var studioWireframeGrid: some View {
        Canvas { context, size in
            let step: CGFloat = 48
            var path = Path()
            var x: CGFloat = 0
            while x <= size.width {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                x += step
            }
            var y: CGFloat = 0
            while y <= size.height {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
                y += step
            }
            context.stroke(path, with: .color(GenieTokens.Colors.bluePrimary.opacity(0.045)), lineWidth: 1)
        }
    }

    private var desktopWordmark: some View {
        Text("Genie 3D")
            .font(GenieTokens.Typography.wordmark(size: 46))
            .tracking(-2.0)
            .foregroundStyle(
                LinearGradient(
                    colors: [
                        GenieTokens.Colors.blueLight,
                        GenieTokens.Colors.violetLight,
                        GenieTokens.Colors.blueLight
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .shadow(color: GenieTokens.Colors.blueLight.opacity(0.28), radius: 10, x: 0, y: 0)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
            .onTapGesture {
                if composerFocused {
                    dismissKeyboard()
                }
            }
    }

    private var disconnectedToast: some View {
        Button(action: {
            dismissKeyboard()
            onOpenPairing()
        }) {
            HStack(spacing: 10) {
                Circle()
                    .fill(GenieTokens.Colors.statusConnecting)
                    .frame(width: 8, height: 8)
                    .shadow(color: GenieTokens.Colors.statusConnecting.opacity(0.7), radius: 5)

                Text(networkService.currentDesktop == nil ? "No desktop connected" : "Desktop offline")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text(networkService.currentDesktop == nil ? "Connect" : "Reconnect")
                        .font(.system(size: 12, weight: .semibold))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(GenieTokens.Colors.bluePrimary, in: Capsule())
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .genieGlassSurface(
                in: Capsule(),
                tint: GenieTokens.Colors.bluePrimary.opacity(0.10),
                interactive: true
            )
            .overlay(
                Capsule()
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.24),
                                GenieTokens.Colors.blueLight.opacity(0.18),
                                Color.white.opacity(0.06)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: .black.opacity(0.32), radius: 14, x: 0, y: 6)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .accessibilityLabel(networkService.currentDesktop == nil ? "No desktop connected. Connect" : "Desktop offline. Reconnect")
        .accessibilityIdentifier("disconnected-pairing-toast")
    }

    private var topBar: some View {
        GenieGlassGroup(spacing: 10) {
            HStack(spacing: 12) {
                if let onOpenSidebar, horizontalSizeClass != .regular {
                    Button(action: {
                        dismissKeyboard()
                        onOpenSidebar()
                    }) {
                        VStack(alignment: .leading, spacing: 5) {
                            Capsule()
                                .fill(GenieTokens.Colors.textPrimary)
                                .frame(width: 17, height: 2)
                            Capsule()
                                .fill(GenieTokens.Colors.textPrimary)
                                .frame(width: 12, height: 2)
                        }
                        .frame(width: 24, height: 24)
                    }
                    .genieGlassButton(prominent: false, circular: true)
                    .frame(minWidth: GenieTokens.Layout.minTouchTarget, minHeight: GenieTokens.Layout.minTouchTarget)
                    .accessibilityLabel("Open sidebar")
                    .accessibilityIdentifier("sidebar-drawer-button")
                }

                Spacer(minLength: 8)

                if let project = displayedWorkspace?.project, !project.isEmpty {
                    Text(project)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                }

                Button(action: {
                    dismissKeyboard()
                    onOpenPairing()
                }) {
                    if networkService.currentDesktop == nil {
                        HStack(spacing: 6) {
                            Image(systemName: "link")
                                .font(.caption.weight(.semibold))
                            Text("Pair")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(GenieTokens.Colors.blueSoft)
                        .padding(.horizontal, 4)
                    } else {
                        ConnectionRouteBadge(
                            state: networkService.connectionState,
                            route: networkService.connectionRoute,
                            embeddedInGlass: true
                        )
                        .padding(.horizontal, 4)
                    }
                }
                .genieGlassButton(prominent: false)
                .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                .accessibilityLabel("Desktop pairing and connection")
                .accessibilityIdentifier("pairing-status-pill")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private func composer(_ workspace: WorkspaceDocument?) -> some View {
        let actions = (workspace?.actions ?? []).filter {
            $0.id != "mask_stroke"
                && $0.id != "preview_edit"
                && !$0.id.hasPrefix("select:")
                && !$0.id.hasPrefix("include:")
                && !$0.id.hasPrefix("remove:")
        }
        let stagedInputs = (workspace?.inputs ?? []).filter { $0.role != "received" }
        let isOmniboxActive = composerFocused || workspace?.busy == true || workspace?.job?.state == "running"
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSubmitPrompt = !trimmedPrompt.isEmpty
            && workspace?.mode != "Advanced photogrammetry"
            && workspace?.busy != true
        let showSuggestions = trimmedPrompt.isEmpty && stagedInputs.isEmpty

        return VStack(alignment: .leading, spacing: 12) {
            if let workspace, !stagedInputs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(stagedInputs) { input in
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
                .disabled(workspace?.busy == true || (workspace != nil && !isFixtureActive && !networkService.connectionState.isConnected))
                .accessibilityIdentifier("composer-prompt-field")
                .onChange(of: prompt) { _, text in
                    guard let workspace else { return }
                    promptDirty = text != workspace.prompt
                }

            if showSuggestions {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.promptSuggestions, id: \.self) { idea in
                            Button {
                                prompt = idea
                                if let workspace {
                                    promptDirty = idea != workspace.prompt
                                }
                            } label: {
                                Text(idea)
                                    .font(.caption2)
                                    .foregroundStyle(GenieTokens.Colors.textSecondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .genieGlassSurface(in: Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)
                            .disabled(workspace != nil && !canEdit)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            GenieGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        dismissKeyboard()
                        DispatchQueue.main.async {
                            showInputPicker = true
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                            .frame(width: 42, height: 42)
                            .genieGlassSurface(in: Circle(), interactive: true)
                            .frame(width: GenieTokens.Layout.minTouchTarget, height: GenieTokens.Layout.minTouchTarget)
                    }
                    .buttonStyle(.plain)
                    .disabled(importingPhotos)
                    .accessibilityLabel("Add input")
                    .accessibilityIdentifier("add-input-button")

                    Button {
                        dismissKeyboard()
                        if displayedWorkspace != nil {
                            DispatchQueue.main.async {
                                showCascadeSheet = true
                            }
                        } else {
                            onOpenPairing()
                        }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                            .frame(width: 28, height: 28)
                    }
                    .genieGlassButton(prominent: false, circular: true)
                    .frame(width: GenieTokens.Layout.minTouchTarget, height: GenieTokens.Layout.minTouchTarget)
                    .accessibilityLabel("Workspace options")
                    .accessibilityIdentifier("model-cascade-button")

                    if let workspace, let tool = activeTool(in: workspace) {
                        HStack(spacing: 6) {
                            Text(tool.label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(GenieTokens.Colors.blueSoft)
                                .lineLimit(1)
                            Button {
                                dismissKeyboard()
                                send(["type": "workspace_edit", "field": tool.fieldId, "value": false])
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(GenieTokens.Colors.blueSoft)
                            }
                            .buttonStyle(.plain)
                            .disabled(!canEdit)
                            .accessibilityLabel("Clear \(tool.label) mode")
                            .accessibilityIdentifier("active-tool-clear-button")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .genieGlassSurface(in: Capsule(), tint: GenieTokens.Colors.bluePrimary.opacity(0.16), interactive: true)
                    }

                    Spacer(minLength: 4)

                    if let workspace, let primary = actions.first {
                        let canSendPrimary = canEdit && (primary.enabled || (canSubmitPrompt && workspace.stage == "Input"))
                        Button {
                            submitComposer(workspace, primary: primary)
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                        }
                        .genieGlassButton(prominent: true, tint: GenieTokens.Colors.bluePrimary, circular: true)
                        .frame(width: GenieTokens.Layout.minTouchTarget, height: GenieTokens.Layout.minTouchTarget)
                        .disabled(!canSendPrimary)
                        .opacity(canSendPrimary ? 1.0 : 0.45)
                        .accessibilityLabel(primary.label)
                        .accessibilityIdentifier("composer-send-button")
                    } else {
                        Button(action: {
                    dismissKeyboard()
                    onOpenPairing()
                }) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                        }
                        .genieGlassButton(prominent: true, tint: GenieTokens.Colors.bluePrimary, circular: true)
                        .frame(width: GenieTokens.Layout.minTouchTarget, height: GenieTokens.Layout.minTouchTarget)
                        .opacity(0.6)
                        .accessibilityLabel("Pair desktop to generate")
                        .accessibilityIdentifier("composer-send-button")
                    }
                }
            }

            if importingPhotos {
                ProgressView("Adding photos…")
                    .font(.footnote)
                    .controlSize(.small)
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
                if workspace.sessionMode == "headless" || telemetryStore.latest?.sessionMode == "headless" {
                    Text("Headless")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(GenieTokens.Colors.blueLight)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(GenieTokens.Colors.bluePrimary.opacity(0.18), in: Capsule())
                }
                Spacer()
                if let rtt = telemetryStore.rttMs {
                    Text("\(rtt) ms")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(GenieTokens.Colors.textMuted)
                }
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
        Button {
            dismissKeyboard()
            showCascadeSheet = true
        } label: {
            HStack {
                Label(workspace.stage == "Result" ? "Export settings" : "Generation settings", systemImage: "slider.horizontal.3")
                Spacer()
                Image(systemName: "chevron.down")
                    .accessibilityHidden(true)
            }
            .foregroundStyle(GenieTokens.Colors.blueLight)
            .frame(minHeight: GenieTokens.Layout.minTouchTarget)
            .contentShape(Rectangle())
            .padding(.horizontal, 16)
            .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
        }
        .buttonStyle(.plain)
    }

    private func jobCard(_ job: WorkspaceJob) -> some View {
        let liveJob = telemetryStore.latest?.job
        let stageText = liveJob?.stage ?? job.stage ?? job.state
        let progressVal = liveJob?.progress ?? job.progress
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Generation", systemImage: "cube")
                    .font(.headline)
                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                Spacer()
                if let eta = liveJob?.etaSec, eta > 0 {
                    Text("~\(eta)s")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(GenieTokens.Colors.textMuted)
                }
            }
            Text(stageText)
                .foregroundStyle(GenieTokens.Colors.textSecondary)
            if let host = telemetryStore.latest?.host, let gpuPct = host.gpuPct {
                HStack(spacing: 10) {
                    Text("GPU \(Int(gpuPct))%")
                    if let vramU = host.vramUsedMb, let vramT = host.vramTotalMb, vramT > 0 {
                        Text("VRAM \(String(format: "%.1f", Double(vramU) / 1024))/\(String(format: "%.0f", Double(vramT) / 1024)) GB")
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(GenieTokens.Colors.textMuted)
            }
            Text("Job \(job.id)")
                .font(.caption)
                .foregroundStyle(GenieTokens.Colors.textMuted)
            if let error = liveJob?.error ?? job.error {
                Text(error)
                    .foregroundStyle(GenieTokens.Colors.statusError)
            }
            if let progress = progressVal {
                ProgressView(value: progress)
                    .tint(GenieTokens.Colors.bluePrimary)
                HStack {
                    Text("\(Int(progress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(GenieTokens.Colors.blueSoft)
                    if let step = liveJob?.step, let total = liveJob?.totalSteps {
                        Text("Step \(step)/\(total)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                    }
                }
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
                .genieGlassButton(prominent: true, tint: GenieTokens.Colors.bluePrimary)
                .controlSize(.large)
        }
        if actions.count > 1 {
            DisclosureGroup("More actions") {
                VStack(spacing: 8) {
                    ForEach(Array(actions.dropFirst())) { action in
                        actionButton(action)
                            .genieGlassButton(prominent: false)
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
            .genieGlassButton(prominent: true, tint: GenieTokens.Colors.bluePrimary)
            .minTouchTarget()

            if model.downloading {
                ProgressView("Downloading GLB…")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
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

    private func openSelectedInputSource() {
        dismissKeyboard()
        guard let source = pendingInputSource else { return }
        pendingInputSource = nil
        switch source {
        case .photos:
            showPhotoPicker = true
        case .camera:
            selectedTab = 1
        case .files:
            showFileImporter = true
        case .desktopMedia:
            showDesktopMediaSheet = true
        case .recentPhotos(let identifiers):
            importingPhotos = true
            Task { await enqueueRecentPhotos(identifiers) }
        }
    }

    private func enqueueRecentPhotos(_ identifiers: [String]) async {
        defer { importingPhotos = false }
        importError = ""
        for id in identifiers {
            let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            guard access == .authorized || access == .limited else {
                importError = "Recent photos require photo access."
                return
            }
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
                importError = "A selected photo is no longer available."
                continue
            }
            do {
                let data: Data? = try await withCheckedThrowingContinuation { continuation in
                    let options = PHImageRequestOptions()
                    options.isNetworkAccessAllowed = true
                    PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                        if let error = info?[PHImageErrorKey] as? Error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume(returning: data)
                        }
                    }
                }
                guard let data else {
                    importError = "A selected photo is unavailable."
                    continue
                }
                if try !enqueueImage(data) { break }
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    private func enqueueImage(_ data: Data) throws -> Bool {
        guard networkService.uploadQueue.count < 20 else {
            importError = "The queue supports up to 20 photos."
            return false
        }
        let prepared = try CompanionPhotoImport.prepare(data)
        networkService.enqueuePhoto(
            fileURL: prepared.url,
            filename: prepared.name,
            metadata: nil,
            uploadMetadata: prepared.uploadMetadata
        )
        return true
    }

    private func enqueueImageURLs(_ urls: [URL]) {
        importError = ""
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            do {
                if try !enqueueImage(Data(contentsOf: url)) { break }
            } catch {
                importError = error.localizedDescription
            }
        }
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

    private func submitComposer(_ workspace: WorkspaceDocument, primary: WorkspaceAction) {
        composerFocused = false
        let text = prompt
        let needsSave = promptDirty || text != workspace.prompt

        Task {
            if needsSave {
                await model.send([
                    "type": "workspace_edit",
                    "field": "prompt",
                    "value": text,
                    "revision": workspace.revision
                ])
                guard let updated = model.workspace, updated.prompt == text else { return }
                promptDirty = false
                let refreshedPrimary = updated.actions.first(where: { $0.id == primary.id && $0.enabled })
                    ?? updated.actions.first(where: {
                        $0.enabled
                            && $0.id != "mask_stroke"
                            && $0.id != "preview_edit"
                            && !$0.id.hasPrefix("select:")
                            && !$0.id.hasPrefix("include:")
                            && !$0.id.hasPrefix("remove:")
                    })
                guard let targetAction = refreshedPrimary else { return }
                await model.send([
                    "type": "workspace_action",
                    "action": targetAction.id,
                    "revision": updated.revision
                ])
            } else {
                await model.send([
                    "type": "workspace_action",
                    "action": primary.id,
                    "revision": workspace.revision
                ])
            }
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
            .disabled(selection == nil || !canEdit || selection?.enabled == false)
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
                .disabled(!canEdit || !action.enabled)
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
                .genieGlassButton(prominent: false)
                .disabled(!canEdit)
            }
            ForEach(workspace.actions.filter {
                $0.id == "select:\(input.id)" || $0.id == "include:\(input.id)" || $0.id == "remove:\(input.id)"
            }) { action in
                actionButton(action).genieGlassButton(prominent: false)
            }
        }
        .frame(width: 126, alignment: .leading)
    }

    private func dismissKeyboard() {
        composerFocused = false
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }

    private func activeTool(in workspace: WorkspaceDocument) -> (fieldId: String, label: String)? {
        let defs: [(id: String, shortLabel: String)] = [
            ("batch_mode", "Batch"),
            ("photogrammetry_mode", "Photogrammetry"),
            ("cookie_cutter_mode", "Cookie Cutter")
        ]
        for def in defs {
            if let field = workspace.fields.first(where: { $0.id == def.id }),
               case .bool(true) = field.value {
                return (def.id, def.shortLabel)
            }
        }
        return nil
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
            .disabled(!canEdit || !action.enabled)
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
            "fields": [
                [
                    "id": "model",
                    "label": "Model",
                    "value": "flux2-klein-4b",
                    "options": [
                        ["id": "flux2-klein-4b", "label": "FLUX.2 klein 4B"],
                        ["id": "flux2-klein-9b", "label": "FLUX.2 klein 9B (Q4)"]
                    ],
                    "readOnly": false
                ],
                ["id": "batch_mode", "label": "Batch processing", "value": false],
                ["id": "photogrammetry_mode", "label": "Advanced photogrammetry", "value": false],
                ["id": "cookie_cutter_mode", "label": "Cookie cutter", "value": false],
                [
                    "id": "view_mode",
                    "label": "View",
                    "value": "auto",
                    "options": [
                        ["id": "auto", "label": "Auto (3/4)"],
                        ["id": "three_quarter", "label": "Front 3/4"],
                        ["id": "front", "label": "Front"],
                        ["id": "side", "label": "Side Profile"],
                        ["id": "rear_three_quarter", "label": "Rear 3/4"]
                    ]
                ]
            ],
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
            "fields": [
                [
                    "id": "model",
                    "label": "Model",
                    "value": "flux2-klein-4b",
                    "options": [
                        ["id": "flux2-klein-4b", "label": "FLUX.2 klein 4B"],
                        ["id": "flux2-klein-9b", "label": "FLUX.2 klein 9B (Q4)"]
                    ],
                    "readOnly": false
                ],
                ["id": "batch_mode", "label": "Batch processing", "value": false],
                ["id": "photogrammetry_mode", "label": "Advanced photogrammetry", "value": false],
                ["id": "cookie_cutter_mode", "label": "Cookie cutter", "value": false],
                [
                    "id": "view_mode",
                    "label": "View",
                    "value": "auto",
                    "options": [
                        ["id": "auto", "label": "Auto (3/4)"],
                        ["id": "three_quarter", "label": "Front 3/4"],
                        ["id": "front", "label": "Front"],
                        ["id": "side", "label": "Side Profile"],
                        ["id": "rear_three_quarter", "label": "Rear 3/4"]
                    ]
                ]
            ],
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
