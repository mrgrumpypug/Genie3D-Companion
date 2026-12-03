import SwiftUI

@MainActor public struct SidebarDrawerView: View {
    @ObservedObject private var workspaceModel = DesktopWorkspaceModel.shared
    @ObservedObject private var networkService = NetworkService.shared

    @Binding var selectedTab: Int
    let onClose: () -> Void
    let onOpenPairing: () -> Void

    @State private var searchQuery = ""
    @State private var showNewProjectAlert = false
    @State private var newProjectName = ""

    public init(
        selectedTab: Binding<Int>,
        onClose: @escaping () -> Void,
        onOpenPairing: @escaping () -> Void
    ) {
        _selectedTab = selectedTab
        self.onClose = onClose
        self.onOpenPairing = onOpenPairing
    }

    private var filteredProjects: [WorkspaceProjectSummary] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return workspaceModel.projects }
        return workspaceModel.projects.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Search + New project header
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(GenieTokens.Colors.textMuted)
                    TextField("Search projects", text: $searchQuery)
                        .font(.subheadline)
                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(GenieTokens.Colors.bgPanel, in: Capsule())
                .overlay(Capsule().stroke(GenieTokens.Colors.borderSubtle, lineWidth: 1))

                Button {
                    if networkService.connectionState.isConnected {
                        showNewProjectAlert = true
                    } else {
                        onClose()
                        onOpenPairing()
                    }
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(GenieTokens.Colors.bgPanel, in: Circle())
                        .overlay(Circle().stroke(GenieTokens.Colors.borderSubtle, lineWidth: 1))
                }
                .frame(minWidth: GenieTokens.Layout.minTouchTarget, minHeight: GenieTokens.Layout.minTouchTarget)
                .accessibilityLabel("New project")
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Quick workspace sections
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(CompanionSection.allCases) { section in
                            let active = selectedTab == section.rawValue
                            Button {
                                selectedTab = section.rawValue
                                onClose()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: section.systemImage)
                                        .font(.subheadline)
                                        .foregroundStyle(active ? GenieTokens.Colors.blueLight : GenieTokens.Colors.textSecondary)
                                        .frame(width: 20)
                                    Text(section.title)
                                        .font(.subheadline.weight(active ? .semibold : .medium))
                                        .foregroundStyle(active ? GenieTokens.Colors.textPrimary : GenieTokens.Colors.textSecondary)
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                                .background(
                                    active ? GenieTokens.Colors.bgElevated.opacity(0.8) : .clear,
                                    in: RoundedRectangle(cornerRadius: GenieTokens.Radius.row, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("drawer-nav-\(section.title.lowercased())")
                        }
                    }

                    // Projects list
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Projects")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                            .padding(.horizontal, 12)

                        if filteredProjects.isEmpty {
                            Text(networkService.currentDesktop == nil
                                ? "Pair with desktop to sync projects."
                                : (searchQuery.isEmpty ? "No projects yet." : "No matching projects."))
                                .font(.caption)
                                .foregroundStyle(GenieTokens.Colors.textMuted)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(filteredProjects.prefix(15)) { project in
                                Button {
                                    Task {
                                        await workspaceModel.openProject(id: project.id)
                                        selectedTab = CompanionSection.workspace.rawValue
                                        onClose()
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(project.name)
                                                .font(.subheadline.weight(project.isActive == true ? .semibold : .regular))
                                                .foregroundStyle(GenieTokens.Colors.textPrimary)
                                                .lineLimit(1)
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
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                                    .background(
                                        project.isActive == true ? GenieTokens.Colors.bgPanel.opacity(0.6) : .clear,
                                        in: RoundedRectangle(cornerRadius: GenieTokens.Radius.row, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }

            Divider()
                .overlay(GenieTokens.Colors.borderSubtle)

            // Footer: active mini-player + consolidated pairing / settings row
            VStack(spacing: 10) {
                GenerationMiniPlayer(selectedTab: $selectedTab)

                HStack(spacing: 10) {
                    Button {
                        onClose()
                        onOpenPairing()
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(statusDotColor)
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(networkService.currentDesktop?.name ?? "Pair with desktop")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                                    .lineLimit(1)
                                Text(networkService.currentDesktop == nil ? "Tap to scan QR or enter code" : networkService.connectionState.rawValue)
                                    .font(.caption2)
                                    .foregroundStyle(GenieTokens.Colors.textMuted)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                    }
                    .buttonStyle(.plain)

                    Button {
                        selectedTab = CompanionSection.settings.rawValue
                        onClose()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.subheadline)
                            .foregroundStyle(GenieTokens.Colors.textSecondary)
                            .frame(width: GenieTokens.Layout.minTouchTarget, height: GenieTokens.Layout.minTouchTarget)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Settings")
                }
            }
            .padding(14)
        }
        .background(GenieTokens.Colors.bgHub)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(GenieTokens.Colors.borderSubtle)
                .frame(width: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sidebar-drawer")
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

    private var statusDotColor: Color {
        if networkService.connectionState.isConnected {
            return GenieTokens.Colors.statusOnline
        }
        if networkService.currentDesktop != nil {
            return GenieTokens.Colors.statusConnecting
        }
        return GenieTokens.Colors.textMuted
    }
}
