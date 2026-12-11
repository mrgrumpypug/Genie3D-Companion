import PhotosUI
import SwiftUI

public enum CompanionSection: Int, CaseIterable, Identifiable {
    case workspace = 0
    case projects = 2
    case activity = 3
    case settings = 4

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .workspace: return "Workspace"
        case .projects: return "Projects"
        case .activity: return "Activity"
        case .settings: return "Settings"
        }
    }

    public var systemImage: String {
        switch self {
        case .workspace: return "square.grid.2x2"
        case .projects: return "folder.fill"
        case .activity: return "waveform.path"
        case .settings: return "gearshape.fill"
        }
    }
}

@MainActor public struct AdaptiveShell: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject private var workspaceModel = DesktopWorkspaceModel.shared
    @ObservedObject private var networkService = NetworkService.shared
    @State private var selectedTab: Int = 0
    @State private var projectsScope: ProjectsView.Scope = .projects
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var isSidebarOpen: Bool = false
    @State private var showPairingSheet: Bool = false
    @State private var showLibraryPicker = false
    @State private var libraryPhotos: [PhotosPickerItem] = []
    @State private var libraryImportError: String?
    @State private var importingLibraryPhotos = false

    public init() {}

    public var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                regularSplitShell
            } else {
                compactTabShell
            }
        }
        .tint(GenieTokens.Colors.bluePrimary)
        .sheet(isPresented: $showPairingSheet) {
            PairingSheetView()
        }
        .photosPicker(isPresented: $showLibraryPicker, selection: $libraryPhotos, maxSelectionCount: 20, matching: .images)
        .onChange(of: libraryPhotos) { _, photos in
            guard !photos.isEmpty else { return }
            libraryPhotos = []
            Task { await queueLibraryPhotos(photos) }
        }
        .alert("Upload to Library", isPresented: Binding(
            get: { libraryImportError != nil },
            set: { if !$0 { libraryImportError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(libraryImportError ?? "")
        }
        .task {
            while !Task.isCancelled {
                await DesktopWorkspaceModel.shared.refresh()
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
    }

    private var compactTabShell: some View {
        ZStack(alignment: .leading) {
            compactDestination
                .safeAreaInset(edge: .bottom) {
                    if selectedTab != CompanionSection.activity.rawValue { miniPlayerInset }
                }
            .blur(radius: isSidebarOpen ? 26 : 0)
            .scaleEffect(isSidebarOpen ? 0.97 : 1.0)
            .animation(.spring(response: 0.28, dampingFraction: 0.88), value: isSidebarOpen)
            .allowsHitTesting(!isSidebarOpen)

            if isSidebarOpen {
                SidebarDrawerView(
                    selectedTab: $selectedTab,
                    onClose: { closeSidebar() },
                    onOpenPairing: { showPairingSheet = true },
                    onUploadToLibrary: beginLibraryUpload,
                    onOpenMediaLibrary: {
                        projectsScope = .media
                        selectedTab = CompanionSection.projects.rawValue
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity.combined(with: .move(edge: .leading)))
                .zIndex(2)
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 24, coordinateSpace: .local)
                .onEnded { value in
                    if !isSidebarOpen && value.startLocation.x < 28 && value.translation.width > 56 {
                        openSidebar()
                    } else if isSidebarOpen && value.translation.width < -56 {
                        closeSidebar()
                    }
                }
        )
    }

    @ViewBuilder private var compactDestination: some View {
        switch CompanionSection(rawValue: selectedTab) ?? .workspace {
        case .workspace:
            HomeView(selectedTab: $selectedTab, onOpenSidebar: openSidebar, onOpenPairing: { showPairingSheet = true })
        case .projects:
            ProjectsView(selectedTab: $selectedTab, scope: $projectsScope)
                .safeAreaInset(edge: .top) { sidebarButton }
        case .activity:
            TransfersView(selectedTab: $selectedTab)
                .safeAreaInset(edge: .top) { sidebarButton }
        case .settings:
            SettingsView()
                .safeAreaInset(edge: .top) { sidebarButton }
        }
    }

    private var sidebarButton: some View {
        HStack {
            Button(action: openSidebar) {
                Image(systemName: "sidebar.left")
                    .frame(width: 44, height: 44)
            }
            .genieGlassButton()
            .accessibilityLabel("Open sidebar")
            .accessibilityIdentifier("sidebar-drawer-button")
            Spacer()
        }
        .padding(.horizontal, 12)
    }

    private func beginLibraryUpload() {
        closeSidebar()
        guard networkService.currentDesktop?.remote == true else {
            showPairingSheet = true
            return
        }
        guard !importingLibraryPhotos else { return }
        showLibraryPicker = true
    }

    private func queueLibraryPhotos(_ photos: [PhotosPickerItem]) async {
        importingLibraryPhotos = true
        defer { importingLibraryPhotos = false }
        selectedTab = CompanionSection.activity.rawValue
        var remaining = max(0, 20 - networkService.uploadQueue.count)
        for photo in photos {
            guard remaining > 0 else {
                libraryImportError = "The queue supports up to 20 photos."
                break
            }
            do {
                guard let data = try await photo.loadTransferable(type: Data.self) else {
                    libraryImportError = "A selected photo could not be opened."
                    continue
                }
                let prepared = try CompanionPhotoImport.prepare(data)
                networkService.enqueuePhoto(
                    fileURL: prepared.url, filename: prepared.name, metadata: nil,
                    uploadMetadata: prepared.uploadMetadata, saveToLibrary: true
                )
                remaining -= 1
            } catch {
                libraryImportError = error.localizedDescription
            }
        }
    }

    private func openSidebar() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            isSidebarOpen = true
        }
    }

    private func closeSidebar() {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.92)) {
            isSidebarOpen = false
        }
    }

    @ViewBuilder
    private var miniPlayerInset: some View {
        GenerationMiniPlayer(selectedTab: $selectedTab)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
    }

    private var regularSplitShell: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            VStack(spacing: 0) {
                List(selection: Binding<CompanionSection?>(
                    get: { CompanionSection(rawValue: selectedTab) ?? .workspace },
                    set: { if let section = $0 { selectedTab = section.rawValue } }
                )) {
                    Section("Genie3D Companion") {
                        ForEach(CompanionSection.allCases) { section in
                            Label(section.title, systemImage: section.systemImage)
                                .tag(section)
                                .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                                .accessibilityIdentifier("nav-\(section.title.lowercased())")
                        }
                        Button(action: beginLibraryUpload) {
                            Label("Upload to Library", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("drawer-upload-library")
                    }

                    if !workspaceModel.projects.isEmpty {
                        Section("Recent Projects") {
                            ForEach(workspaceModel.projects.prefix(6)) { project in
                                Button {
                                    Task {
                                        await workspaceModel.openProject(id: project.id)
                                        selectedTab = CompanionSection.workspace.rawValue
                                    }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(project.name)
                                                .font(.subheadline.weight(project.isActive == true ? .semibold : .regular))
                                                .foregroundStyle(GenieTokens.Colors.textPrimary)
                                            Text("\(project.photoCount) photos")
                                                .font(.caption2)
                                                .foregroundStyle(GenieTokens.Colors.textMuted)
                                        }
                                        Spacer()
                                        if project.isActive == true {
                                            Circle()
                                                .fill(GenieTokens.Colors.statusOnline)
                                                .frame(width: 7, height: 7)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)

                VStack(spacing: 10) {
                    Button {
                        showPairingSheet = true
                    } label: {
                        ConnectionRouteBadge(
                            state: networkService.connectionState,
                            route: networkService.connectionRoute
                        )
                    }
                    .buttonStyle(.plain)
                    GenerationMiniPlayer(selectedTab: $selectedTab)
                }
                .padding(12)
            }
            .background(GenieTokens.Colors.bgHub)
            .navigationSplitViewColumnWidth(
                min: 240,
                ideal: GenieTokens.Layout.drawerWidth,
                max: 320
            )
            .navigationTitle("Genie3D")
            .task {
                if networkService.connectionState.isConnected && workspaceModel.projects.isEmpty {
                    await workspaceModel.loadProjects()
                }
            }
        } detail: {
            Group {
                switch CompanionSection(rawValue: selectedTab) ?? .workspace {
                case .workspace:
                    HomeView(
                        selectedTab: $selectedTab,
                        onOpenSidebar: nil,
                        onOpenPairing: { showPairingSheet = true }
                    )
                case .projects:
                    ProjectsView(selectedTab: $selectedTab, scope: $projectsScope)
                case .activity:
                    TransfersView(selectedTab: $selectedTab)
                case .settings:
                    SettingsView()
                }
            }
        }
        .accessibilityIdentifier("adaptive-split-shell")
    }
}
