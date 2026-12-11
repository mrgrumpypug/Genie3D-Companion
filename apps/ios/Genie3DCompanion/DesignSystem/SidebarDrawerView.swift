import SwiftUI

@MainActor public struct SidebarDrawerView: View {
    @ObservedObject private var workspaceModel = DesktopWorkspaceModel.shared
    @ObservedObject private var networkService = NetworkService.shared

    @Binding var selectedTab: Int
    let onClose: () -> Void
    let onOpenPairing: () -> Void
    let onUploadToLibrary: () -> Void
    let onOpenMediaLibrary: (() -> Void)?

    @AppStorage("genie.pinned_project_ids") private var pinnedIdsRaw: String = ""
    @State private var searchQuery = ""
    @State private var isSearching = false
    @State private var showAllPinned = false
    @State private var showNewProjectAlert = false
    @State private var newProjectName = ""
    @FocusState private var searchFocused: Bool

    #if DEBUG
    @State private var fixtureProjects: [WorkspaceProjectSummary] = []
    @State private var fixturePinnedIds: Set<String> = []
    #endif

    public init(
        selectedTab: Binding<Int>,
        onClose: @escaping () -> Void,
        onOpenPairing: @escaping () -> Void,
        onUploadToLibrary: @escaping () -> Void = {},
        onOpenMediaLibrary: (() -> Void)? = nil
    ) {
        _selectedTab = selectedTab
        self.onClose = onClose
        self.onOpenPairing = onOpenPairing
        self.onUploadToLibrary = onUploadToLibrary
        self.onOpenMediaLibrary = onOpenMediaLibrary
    }

    private var isSidebarFixtureActive: Bool {
        #if DEBUG
        return !fixtureProjects.isEmpty
        #else
        return false
        #endif
    }

    private var allProjects: [WorkspaceProjectSummary] {
        #if DEBUG
        if !fixtureProjects.isEmpty { return fixtureProjects }
        #endif
        return workspaceModel.projects
    }

    private var pinnedIdSet: Set<String> {
        #if DEBUG
        if !fixtureProjects.isEmpty { return fixturePinnedIds }
        #endif
        return Set(pinnedIdsRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }

    private func isPinned(_ id: String) -> Bool {
        pinnedIdSet.contains(id)
    }

    private func togglePin(_ id: String) {
        #if DEBUG
        if !fixtureProjects.isEmpty {
            if fixturePinnedIds.contains(id) {
                fixturePinnedIds.remove(id)
            } else {
                fixturePinnedIds.insert(id)
            }
            return
        }
        #endif
        var current = pinnedIdSet
        if current.contains(id) {
            current.remove(id)
        } else {
            current.insert(id)
        }
        pinnedIdsRaw = current.sorted().joined(separator: ",")
    }

    private var filteredProjects: [WorkspaceProjectSummary] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return allProjects }
        return allProjects.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var pinnedProjects: [WorkspaceProjectSummary] {
        filteredProjects.filter { isPinned($0.id) }
    }

    private var unpinnedProjects: [WorkspaceProjectSummary] {
        filteredProjects.filter { !isPinned($0.id) }
    }

    private var visiblePinnedProjects: [WorkspaceProjectSummary] {
        if showAllPinned || pinnedProjects.count <= 3 {
            return pinnedProjects
        }
        return Array(pinnedProjects.prefix(3))
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            // Full-bleed translucent frosted backdrop over the blurred live app
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .ignoresSafeArea()
                Color.black.opacity(0.68)
                    .ignoresSafeArea()
                RadialGradient(
                    colors: [
                        Color(hex: 0x0E3A54).opacity(0.26),
                        Color(hex: 0x091A2B).opacity(0.10),
                        .clear
                    ],
                    center: UnitPoint(x: 0.92, y: 0.30),
                    startRadius: 10,
                    endRadius: 300
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }

            // Main scrollable typography-first navigation & projects list
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    // Compact desktop-parity quick links (larger borderless style)
                    VStack(alignment: .leading, spacing: 8) {
                        quickNavRow(
                            title: "Workspace",
                            systemImage: "square.grid.2x2",
                            active: selectedTab == CompanionSection.workspace.rawValue,
                            identifier: "drawer-nav-workspace"
                        ) {
                            selectedTab = CompanionSection.workspace.rawValue
                            onClose()
                        }

                        quickNavRow(
                            title: "Media Library",
                            systemImage: "photo.on.rectangle",
                            active: false,
                            identifier: "drawer-nav-media"
                        ) {
                            if let onOpenMediaLibrary {
                                onOpenMediaLibrary()
                            } else {
                                selectedTab = CompanionSection.projects.rawValue
                            }
                            onClose()
                        }

                        quickNavRow(title: "Upload to Library", systemImage: "square.and.arrow.up", active: false, identifier: "drawer-upload-library", action: onUploadToLibrary)

                        quickNavRow(title: "Projects", systemImage: "folder", active: selectedTab == CompanionSection.projects.rawValue, identifier: "drawer-nav-projects") {
                            selectedTab = CompanionSection.projects.rawValue
                            onClose()
                        }

                        quickNavRow(title: "Activity", systemImage: "waveform.path", active: selectedTab == CompanionSection.activity.rawValue, identifier: "drawer-nav-activity") {
                            selectedTab = CompanionSection.activity.rawValue
                            onClose()
                        }
                    }

                    // Pinned section (shown when pinned projects exist)
                    if !pinnedProjects.isEmpty {
                        sectionHeader("Pinned")
                            .padding(.top, 28)
                            .padding(.bottom, 10)

                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(visiblePinnedProjects) { project in
                                projectRow(project, pinned: true)
                            }

                            if pinnedProjects.count > 3 || isSidebarFixtureActive {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        if pinnedProjects.count > 3 {
                                            showAllPinned.toggle()
                                        } else {
                                            selectedTab = CompanionSection.projects.rawValue
                                            onClose()
                                        }
                                    }
                                } label: {
                                    Text(showAllPinned && pinnedProjects.count > 3 ? "Show less" : "See all")
                                        .font(.system(size: 16, weight: .regular))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                        .frame(maxWidth: .infinity, minHeight: GenieTokens.Layout.minTouchTarget, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Projects section (matches desktop Project Hub & reference Chats list)
                    sectionHeader("Projects")
                        .padding(.top, 28)
                        .padding(.bottom, 10)

                    if !unpinnedProjects.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(unpinnedProjects.prefix(16)) { project in
                                projectRow(project, pinned: false)
                            }

                            Button {
                                selectedTab = CompanionSection.projects.rawValue
                                onClose()
                            } label: {
                                Text("See all")
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.45))
                                    .frame(maxWidth: .infinity, minHeight: GenieTokens.Layout.minTouchTarget, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } else if networkService.currentDesktop == nil && !isSidebarFixtureActive {
                        Button {
                            onClose()
                            onOpenPairing()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "link")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(GenieTokens.Colors.blueLight)
                                Text("Pair with desktop to sync projects")
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(GenieTokens.Colors.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: GenieTokens.Layout.minTouchTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(searchQuery.isEmpty ? "No projects yet" : "No matching projects")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.45))
                            .padding(.vertical, 8)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 140)
            }

            // Top soft scroll fade
            VStack {
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.72),
                        Color.black.opacity(0.35),
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 60)
                .ignoresSafeArea(edges: .top)
                Spacer()
            }
            .allowsHitTesting(false)

            // Bottom soft scroll fade
            LinearGradient(
                colors: [
                    .clear,
                    Color.black.opacity(0.65),
                    Color.black.opacity(0.90)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 150)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)

            // Floating bottom Liquid Glass dock
            VStack(spacing: 10) {
                GenerationMiniPlayer(selectedTab: $selectedTab)

                if isSearching {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline)
                            .foregroundStyle(GenieTokens.Colors.textSecondary)
                        TextField("Search projects", text: $searchQuery)
                            .font(.subheadline)
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                            .focused($searchFocused)
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                                searchQuery = ""
                                isSearching = false
                                searchFocused = false
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(GenieTokens.Colors.textMuted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .genieGlassSurface(in: Capsule(), interactive: true)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                GenieGlassGroup(spacing: 12) {
                    HStack(spacing: 12) {
                        Button {
                            if networkService.connectionState.isConnected {
                                showNewProjectAlert = true
                            } else {
                                onClose()
                                onOpenPairing()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "square.and.pencil")
                                    .font(.system(size: 16, weight: .semibold))
                                Text("New")
                                    .font(.system(size: 17, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                        }
                        .genieGlassButton(prominent: true, tint: Color(hex: 0x1DA1F2))
                        .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                        .accessibilityLabel("New project")
                        .accessibilityIdentifier("sidebar-new-button")

                        Spacer(minLength: 12)

                        HStack(spacing: 2) {
                            Button {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                                    isSearching.toggle()
                                    if isSearching {
                                        searchFocused = true
                                    } else {
                                        searchQuery = ""
                                        searchFocused = false
                                    }
                                }
                            } label: {
                                Image(systemName: isSearching ? "xmark" : "magnifyingglass")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(.white)
                                    .frame(width: 48, height: 48)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Search projects")
                            .accessibilityIdentifier("sidebar-search-button")

                            Button {
                                selectedTab = CompanionSection.settings.rawValue
                                onClose()
                            } label: {
                                Image(systemName: "gearshape")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(.white)
                                    .frame(width: 48, height: 48)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Settings")
                            .accessibilityIdentifier("sidebar-settings-button")
                        }
                        .padding(.horizontal, 4)
                        .genieGlassSurface(in: Capsule(), interactive: true)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("sidebar-utility-pill")
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sidebar-drawer")
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-sidebar-fixture") && fixtureProjects.isEmpty {
                let items = Self.makeFixtureProjects()
                fixtureProjects = items
                fixturePinnedIds = Set(items.prefix(2).map(\.id))
            }
            #endif
        }
        .task {
            if networkService.connectionState.isConnected && workspaceModel.projects.isEmpty {
                await workspaceModel.loadProjects()
            }
        }
        .alert("New Project", isPresented: $showNewProjectAlert) {
            TextField("Project name", text: $newProjectName)
            Button("Create") {
                let name = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                newProjectName = ""
                Task {
                    await workspaceModel.createProject(name: name, mode: "Image to 3D")
                    selectedTab = CompanionSection.workspace.rawValue
                    onClose()
                }
            }
            Button("Cancel", role: .cancel) {
                newProjectName = ""
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.95))
    }

    private func quickNavRow(
        title: String,
        systemImage: String,
        active: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 18) {
                Image(systemName: systemImage)
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.95))
                    .frame(width: 28)
                Text(title)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.95))
                    .lineLimit(1)
                Spacer()
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func projectRow(_ project: WorkspaceProjectSummary, pinned: Bool) -> some View {
        let active = project.isActive == true
        return Button {
            #if DEBUG
            if isSidebarFixtureActive {
                selectedTab = CompanionSection.workspace.rawValue
                onClose()
                return
            }
            #endif
            Task {
                await workspaceModel.openProject(id: project.id)
                selectedTab = CompanionSection.workspace.rawValue
                onClose()
            }
        } label: {
            HStack(spacing: 10) {
                Text(project.name)
                    .font(.system(size: 17, weight: active ? .medium : .regular))
                    .foregroundStyle(Color.white.opacity(0.95))
                    .lineLimit(1)
                Spacer()
                if active {
                    Circle()
                        .fill(GenieTokens.Colors.blueLight)
                        .frame(width: 6, height: 6)
                }
            }
            .frame(minHeight: GenieTokens.Layout.minTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                #if DEBUG
                if isSidebarFixtureActive {
                    selectedTab = CompanionSection.workspace.rawValue
                    onClose()
                    return
                }
                #endif
                Task {
                    await workspaceModel.openProject(id: project.id)
                    selectedTab = CompanionSection.workspace.rawValue
                    onClose()
                }
            } label: {
                Label("Open", systemImage: "arrow.up.right.square")
            }

            Button {
                togglePin(project.id)
            } label: {
                Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin")
            }
        }
    }

    #if DEBUG
    private static func makeFixtureProjects() -> [WorkspaceProjectSummary] {
        let names = [
            ("pin-1", "Create Genie Icon", true),
            ("pin-2", "3/4 view optimization", false),
            ("proj-1", "Alpine Lantern", false),
            ("proj-2", "Sci-Fi Drone", false),
            ("proj-3", "Vintage Brass Compass", false),
            ("proj-4", "Ceramic Espresso Cup", false),
            ("proj-5", "Car Photogrammetry", false),
            ("proj-6", "Mechanical Watch", false),
            ("proj-7", "Low-Poly Cabin", false)
        ]
        return names.map { id, name, active in
            WorkspaceProjectSummary(
                id: id,
                name: name,
                updatedAt: "2026-12-04T00:00:00Z",
                photoCount: 4,
                stage: "Input",
                mode: "Image to 3D",
                hasPreview3d: false,
                isActive: active,
                thumbnailAsset: nil
            )
        }
    }
    #endif
}
