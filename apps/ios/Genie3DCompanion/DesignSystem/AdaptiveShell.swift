import SwiftUI

public enum CompanionSection: Int, CaseIterable, Identifiable {
    case workspace = 0
    case capture = 1
    case projects = 2
    case activity = 3
    case settings = 4

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .workspace: return "Workspace"
        case .capture: return "Capture"
        case .projects: return "Projects"
        case .activity: return "Activity"
        case .settings: return "Settings"
        }
    }

    public var systemImage: String {
        switch self {
        case .workspace: return "square.grid.2x2"
        case .capture: return "camera.fill"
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
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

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
        .task {
            while !Task.isCancelled {
                await DesktopWorkspaceModel.shared.refresh()
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
    }

    private var compactTabShell: some View {
        TabView(selection: $selectedTab) {
            HomeView(selectedTab: $selectedTab)
                .safeAreaInset(edge: .bottom) {
                    miniPlayerInset
                }
                .tabItem {
                    Label(CompanionSection.workspace.title, systemImage: CompanionSection.workspace.systemImage)
                }
                .tag(CompanionSection.workspace.rawValue)

            CaptureView()
                .tabItem {
                    Label(CompanionSection.capture.title, systemImage: CompanionSection.capture.systemImage)
                }
                .tag(CompanionSection.capture.rawValue)

            ProjectsView(selectedTab: $selectedTab)
                .safeAreaInset(edge: .bottom) {
                    miniPlayerInset
                }
                .tabItem {
                    Label(CompanionSection.projects.title, systemImage: CompanionSection.projects.systemImage)
                }
                .tag(CompanionSection.projects.rawValue)

            TransfersView(selectedTab: $selectedTab)
                .tabItem {
                    Label(CompanionSection.activity.title, systemImage: CompanionSection.activity.systemImage)
                }
                .tag(CompanionSection.activity.rawValue)

            SettingsView()
                .safeAreaInset(edge: .bottom) {
                    miniPlayerInset
                }
                .tabItem {
                    Label(CompanionSection.settings.title, systemImage: CompanionSection.settings.systemImage)
                }
                .tag(CompanionSection.settings.rawValue)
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
                    ConnectionRouteBadge(
                        state: networkService.connectionState,
                        route: networkService.connectionRoute
                    )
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
                    HomeView(selectedTab: $selectedTab)
                case .capture:
                    CaptureView()
                case .projects:
                    ProjectsView(selectedTab: $selectedTab)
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
