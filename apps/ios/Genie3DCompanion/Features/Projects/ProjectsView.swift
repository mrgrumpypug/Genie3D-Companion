import SwiftUI

public struct DesktopProjectItem: Identifiable, Decodable {
    public let id: String
    public let name: String
    public let updatedAt: String
    public let photoCount: Int
}

@MainActor public struct ProjectsView: View {
    public enum Scope: String, CaseIterable, Identifiable {
        case projects = "Projects"
        case media = "Media Library"

        public var id: String { rawValue }
    }

    @ObservedObject private var workspaceModel = DesktopWorkspaceModel.shared
    @ObservedObject var networkService = NetworkService.shared
    @Binding var selectedTab: Int
    private var externalScope: Binding<Scope>?

    @State private var localScope: Scope = .projects
    @State private var searchQuery = ""
    @State private var isGrid = false
    @State private var lanProjects: [DesktopProjectItem] = []
    @State private var isLoadingLAN = false
    @State private var showNewProjectSheet = false
    @State private var newProjectName = ""
    @State private var newProjectMode = "Image to 3D"
    @State private var thumbnails: [String: Data] = [:]

    public init(selectedTab: Binding<Int> = .constant(2), scope: Binding<Scope>? = nil) {
        _selectedTab = selectedTab
        self.externalScope = scope
    }

    private var scopeBinding: Binding<Scope> {
        externalScope ?? $localScope
    }

    private var scope: Scope {
        scopeBinding.wrappedValue
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                GenieTokens.Colors.bgHub.ignoresSafeArea()

                VStack(spacing: 12) {
                    stickyControlBar

                    if !networkService.connectionState.isConnected {
                        offlineEmptyState
                    } else if networkService.currentDesktop?.remote == true {
                        if scope == .projects {
                            remoteProjectsContent
                        } else {
                            remoteMediaContent
                        }
                    } else {
                        lanProjectsContent
                    }
                }
            }
            .navigationTitle("Projects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if networkService.currentDesktop?.remote == true && networkService.connectionState.isConnected {
                        Button {
                            showNewProjectSheet = true
                        } label: {
                            Label("New project", systemImage: "plus")
                        }
                    }
                }
            }
            .sheet(isPresented: $showNewProjectSheet) {
                newProjectSheet
            }
            .onAppear { refreshData() }
            .onChange(of: scope) { _, _ in refreshData() }
            .onChange(of: networkService.connectionState) { _, state in
                if state.isConnected { refreshData() }
            }
        }
    }

    private var stickyControlBar: some View {
        VStack(spacing: 10) {
            if networkService.currentDesktop?.remote == true {
                Picker("Scope", selection: scopeBinding) {
                    ForEach(Scope.allCases) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .pickerStyle(.segmented)
            }

            GenieGlassGroup(spacing: 10) {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                        TextField(scope == .projects ? "Search projects" : "Search media", text: $searchQuery)
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                            .onSubmit { refreshData() }
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                    .genieGlassSurface(in: Capsule(), interactive: true)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isGrid.toggle()
                        }
                    } label: {
                        Image(systemName: isGrid ? "list.bullet" : "square.grid.2x2")
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                            .frame(width: 24, height: 24)
                    }
                    .genieGlassButton(prominent: false, circular: true)
                    .frame(width: GenieTokens.Layout.minTouchTarget, height: GenieTokens.Layout.minTouchTarget)
                    .accessibilityLabel(isGrid ? "Switch to list view" : "Switch to grid view")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var offlineEmptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "wifi.slash")
                .font(.system(size: 44))
                .foregroundStyle(GenieTokens.Colors.textMuted)
            Text("Desktop Not Connected")
                .font(.headline)
                .foregroundStyle(GenieTokens.Colors.textPrimary)
            Text("Connect your phone to Genie3D desktop to browse projects and media.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(GenieTokens.Colors.textMuted)
                .padding(.horizontal, 32)
            Spacer()
        }
    }

    @ViewBuilder
    private var remoteProjectsContent: some View {
        let filtered = workspaceModel.projects.filter {
            searchQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(searchQuery)
        }
        if workspaceModel.projectsLoading && filtered.isEmpty {
            Spacer()
            ProgressView("Loading projects…")
                .foregroundStyle(GenieTokens.Colors.textSecondary)
            Spacer()
        } else if filtered.isEmpty {
            ScrollView {
                VStack(spacing: 12) {
                    if let workspace = workspaceModel.workspace {
                        activeWorkspaceFallbackCard(workspace)
                    } else {
                        Text(workspaceModel.projectsError ?? "No projects found on desktop.")
                            .font(.subheadline)
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                            .padding(.top, 36)
                    }
                }
                .padding(16)
            }
            .refreshable { await workspaceModel.loadProjects(query: searchQuery) }
        } else {
            ScrollView {
                if isGrid {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(filtered) { project in
                            projectCard(project)
                        }
                    }
                    .padding(16)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filtered) { project in
                            projectRow(project)
                        }
                    }
                    .padding(16)
                }
            }
            .refreshable { await workspaceModel.loadProjects(query: searchQuery) }
        }
    }

    @ViewBuilder
    private var remoteMediaContent: some View {
        let filtered = workspaceModel.mediaItems.filter {
            searchQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(searchQuery)
        }
        if workspaceModel.mediaLoading && filtered.isEmpty {
            Spacer()
            ProgressView("Loading media library…")
                .foregroundStyle(GenieTokens.Colors.textSecondary)
            Spacer()
        } else if filtered.isEmpty {
            Spacer()
            Text(workspaceModel.mediaError ?? "No media found on desktop.")
                .font(.subheadline)
                .foregroundStyle(GenieTokens.Colors.textMuted)
            Spacer()
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 12)], spacing: 12) {
                    ForEach(filtered) { item in
                        mediaCard(item)
                    }
                }
                .padding(16)
            }
            .refreshable { await workspaceModel.loadMediaList(query: searchQuery) }
        }
    }

    @ViewBuilder
    private var lanProjectsContent: some View {
        let filtered = lanProjects.filter {
            searchQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(searchQuery)
        }
        if isLoadingLAN {
            Spacer()
            ProgressView("Loading projects…")
                .foregroundStyle(GenieTokens.Colors.textSecondary)
            Spacer()
        } else if filtered.isEmpty {
            Spacer()
            Text("No projects found on desktop.")
                .font(.subheadline)
                .foregroundStyle(GenieTokens.Colors.textMuted)
            Spacer()
        } else {
            List(filtered) { project in
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name)
                        .font(.headline)
                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                    Text("\(project.photoCount) photos · Updated \(project.updatedAt)")
                        .font(.caption)
                        .foregroundStyle(GenieTokens.Colors.textMuted)
                }
                .listRowBackground(GenieTokens.Colors.bgPanel)
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func projectRow(_ project: WorkspaceProjectSummary) -> some View {
        Button {
            Task {
                await workspaceModel.openProject(id: project.id)
                selectedTab = 0
            }
        } label: {
            HStack(spacing: 12) {
                thumbnailView(assetId: project.thumbnailAsset, inlineData: nil, fallbackIcon: project.hasPreview3d == true ? "cube.fill" : "folder.fill")
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: GenieTokens.Radius.sm))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(project.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                            .lineLimit(1)
                        if project.isActive == true {
                            Text("Active")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(GenieTokens.Colors.statusOnline)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(GenieTokens.Colors.statusOnline.opacity(0.15), in: Capsule())
                        }
                    }
                    Text("\(project.photoCount) photos · \(project.stage ?? "Input") · \(project.updatedAt)")
                        .font(.caption)
                        .foregroundStyle(GenieTokens.Colors.textMuted)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
            }
            .padding(12)
            .frame(minHeight: GenieTokens.Layout.minTouchTarget)
            .obsidianPanel(
                cornerRadius: GenieTokens.Radius.row,
                borderColor: project.isActive == true ? GenieTokens.Colors.borderBright : GenieTokens.Colors.borderSubtle
            )
        }
        .buttonStyle(.plain)
    }

    private func projectCard(_ project: WorkspaceProjectSummary) -> some View {
        Button {
            Task {
                await workspaceModel.openProject(id: project.id)
                selectedTab = 0
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                thumbnailView(assetId: project.thumbnailAsset, inlineData: nil, fallbackIcon: project.hasPreview3d == true ? "cube.fill" : "folder.fill")
                    .frame(height: 110)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: GenieTokens.Radius.sm))

                Text(project.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                    .lineLimit(1)

                Text("\(project.photoCount) photos · \(project.stage ?? "Input")")
                    .font(.caption2)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
                    .lineLimit(1)
            }
            .padding(10)
            .obsidianPanel(
                cornerRadius: GenieTokens.Radius.md,
                borderColor: project.isActive == true ? GenieTokens.Colors.borderBright : GenieTokens.Colors.borderSubtle
            )
        }
        .buttonStyle(.plain)
    }

    private func mediaCard(_ item: WorkspaceMediaItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            thumbnailView(assetId: item.preview, inlineData: item.imageData, fallbackIcon: item.kind == .mesh ? "cube" : "photo")
                .frame(height: 108)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: GenieTokens.Radius.sm))

            Text(item.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(GenieTokens.Colors.textPrimary)
                .lineLimit(1)

            HStack {
                Text(item.kind.rawValue.capitalized)
                    .font(.caption2)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
                Spacer()
                Button("Stage") {
                    Task {
                        await workspaceModel.send(["type": "workspace_edit", "field": "stage_received", "value": item.id])
                        selectedTab = 0
                    }
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.bordered)
            }
        }
        .padding(10)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.md)
    }

    private func activeWorkspaceFallbackCard(_ workspace: WorkspaceDocument) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(workspace.project.isEmpty ? "Untitled project" : workspace.project)
                .font(.headline)
                .foregroundStyle(GenieTokens.Colors.textPrimary)
            Text("\(workspace.mode) · \(workspace.stage)")
                .font(.subheadline)
                .foregroundStyle(GenieTokens.Colors.textSecondary)
            Button("Open Workspace") {
                selectedTab = 0
            }
            .buttonStyle(.borderedProminent)
            .minTouchTarget()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .obsidianPanel(cornerRadius: GenieTokens.Radius.lg)
    }

    @ViewBuilder
    private func thumbnailView(assetId: String?, inlineData: Data?, fallbackIcon: String) -> some View {
        let data = inlineData ?? assetId.flatMap { thumbnails[$0] }
        ZStack {
            GenieTokens.Colors.bgElevated
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: fallbackIcon)
                    .font(.title3)
                    .foregroundStyle(GenieTokens.Colors.blueLight)
            }
        }
        .task(id: assetId) {
            guard inlineData == nil, let assetId, !assetId.isEmpty, thumbnails[assetId] == nil else { return }
            if let fetched = await workspaceModel.fetchAssetData(id: assetId) {
                thumbnails[assetId] = fetched
            }
        }
    }

    private var newProjectSheet: some View {
        NavigationStack {
            Form {
                Section("Project Details") {
                    TextField("Project Name", text: $newProjectName)
                    Picker("Workflow Mode", selection: $newProjectMode) {
                        Text("Image to 3D").tag("Image to 3D")
                        Text("Photogrammetry").tag("Photogrammetry")
                        Text("Concept").tag("Concept")
                    }
                }
            }
            .navigationTitle("New Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showNewProjectSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let name = newProjectName
                        let mode = newProjectMode
                        showNewProjectSheet = false
                        newProjectName = ""
                        Task {
                            await workspaceModel.createProject(name: name.isEmpty ? nil : name, mode: mode)
                            selectedTab = 0
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func refreshData() {
        if networkService.currentDesktop?.remote == true {
            Task {
                if scope == .projects {
                    await workspaceModel.loadProjects(query: searchQuery)
                } else {
                    await workspaceModel.loadMediaList(query: searchQuery)
                }
            }
            return
        }
        loadLANProjects()
    }

    private func loadLANProjects() {
        guard let desktop = networkService.currentDesktop,
              let url = URL(string: "\(desktop.endpoint)/api/v1/projects") else { return }

        isLoadingLAN = true
        var request = URLRequest(url: url)
        request.setValue("Bearer \(desktop.token)", forHTTPHeaderField: "Authorization")

        URLSession.shared.dataTask(with: request) { data, _, _ in
            DispatchQueue.main.async {
                self.isLoadingLAN = false
                guard let data,
                      let decoded = try? JSONDecoder().decode([DesktopProjectItem].self, from: data) else {
                    return
                }
                self.lanProjects = decoded
            }
        }.resume()
    }
}
