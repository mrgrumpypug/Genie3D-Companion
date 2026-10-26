import SwiftUI

public struct ContentView: View {
    @State private var selectedTab: Int = 0
    
    public init() {}
    
    public var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(selectedTab: $selectedTab)
                .tabItem {
                    Label("Workspace", systemImage: "square.grid.2x2")
                }
                .tag(0)
            
            CaptureView()
                .tabItem {
                    Label("Capture", systemImage: "camera.fill")
                }
                .tag(1)
            
            ProjectsView()
                .tabItem {
                    Label("Projects", systemImage: "folder.fill")
                }
                .tag(2)
            
            TransfersView(selectedTab: $selectedTab)
                .tabItem {
                    Label("Activity", systemImage: "waveform.path")
                }
                .tag(3)
            
            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gearshape.fill")
                }
                .tag(4)
        }
        .tint(.blue)
        .task { while !Task.isCancelled { await DesktopWorkspaceModel.shared.refresh(); try? await Task.sleep(nanoseconds: 2_500_000_000) } }
    }
}
