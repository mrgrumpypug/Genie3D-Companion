import SwiftUI

public struct DesktopProjectItem: Identifiable, Decodable {
    public let id: String
    public let name: String
    public let updatedAt: String
    public let photoCount: Int
}

public struct ProjectsView: View {
    @ObservedObject var networkService = NetworkService.shared
    @State private var projects: [DesktopProjectItem] = []
    @State private var isLoading: Bool = false
    
    public init() {}
    
    public var body: some View {
        NavigationView {
            ZStack {
                Color(red: 11/255, green: 16/255, blue: 32/255)
                    .edgesIgnoringSafeArea(.all)
                
                if !networkService.connectionState.isConnected {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.slash")
                            .font(.system(size: 48))
                            .foregroundColor(.gray)
                        Text("Desktop Not Connected")
                            .font(.headline)
                            .foregroundColor(.white)
                        Text("Connect your phone to Genie3D desktop on the same Wi-Fi network to browse and select projects.")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .foregroundColor(.gray)
                            .padding(.horizontal, 32)
                    }
                } else if isLoading {
                    ProgressView("Loading projects...")
                        .foregroundColor(.white)
                } else if projects.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.system(size: 40))
                            .foregroundColor(.gray)
                        Text("No projects found on desktop.")
                            .font(.subheadline)
                            .foregroundColor(.gray)
                    }
                } else {
                    List(projects) { project in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(project.name)
                                .font(.headline)
                                .foregroundColor(.white)
                            Text("\(project.photoCount) photos · Updated \(project.updatedAt)")
                                .font(.caption)
                                .foregroundColor(.gray)
                        }
                        .listRowBackground(Color(red: 17/255, green: 24/255, blue: 46/255))
                    }
                    .listStyle(PlainListStyle())
                }
            }
            .navigationTitle("Projects")
            .onAppear(perform: loadProjects)
        }
    }
    
    private func loadProjects() {
        if networkService.currentDesktop?.remote == true { projects = []; isLoading = false; return }
        guard let desktop = networkService.currentDesktop,
              let url = URL(string: "\(desktop.endpoint)/api/v1/projects") else { return }
        
        isLoading = true
        var request = URLRequest(url: url)
        request.setValue("Bearer \(desktop.token)", forHTTPHeaderField: "Authorization")
        
        URLSession.shared.dataTask(with: request) { data, _, _ in
            DispatchQueue.main.async {
                self.isLoading = false
                guard let data = data,
                      let decoded = try? JSONDecoder().decode([DesktopProjectItem].self, from: data) else {
                    return
                }
                self.projects = decoded
            }
        }.resume()
    }
}
