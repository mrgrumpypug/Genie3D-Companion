import Photos
import SwiftUI

enum WorkspaceInputSource {
    case photos
    case camera
    case files
    case desktopMedia
    case recentPhotos([String])
}

@MainActor struct WorkspaceInputPicker: View {
    let desktopConnected: Bool
    let availableQueueSlots: Int
    let onSelect: (WorkspaceInputSource) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 96
    @State private var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var recentPhotos: [PHAsset] = []
    @State private var selection: [String] = []
    @State private var showPermissionExplanation = false
    @State private var requestingAccess = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Add input")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 20)

                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        sourceTile("Photos", icon: "photo.on.rectangle", source: .photos, id: "add-input-photos")
                        sourceTile("Camera", icon: "camera", source: .camera, id: "add-input-camera")

                        ForEach(Array(recentPhotos.enumerated()), id: \.element.localIdentifier) { index, asset in
                            recentPhotoTile(asset, position: index + 1)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)

                VStack(spacing: 0) {
                    sourceRow("Files", detail: "Browse for images", icon: "folder") {
                        onSelect(.files)
                    }
                    if desktopConnected {
                        Divider().padding(.leading, 50)
                        sourceRow("Desktop Media", detail: "Choose from your paired desktop", icon: "desktopcomputer") {
                            onSelect(.desktopMedia)
                        }
                    }
                }
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
                .padding(.horizontal, 20)

                photoAccessControl
                    .padding(.horizontal, 20)
            }
            .padding(.vertical, 20)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !selection.isEmpty {
                Button {
                    onSelect(.recentPhotos(selection))
                } label: {
                    Text(selection.count == 1 ? "Add 1 photo" : "Add \(selection.count) photos")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(GenieTokens.Colors.bluePrimary)
                .disabled(selection.count > availableQueueSlots)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(.regularMaterial)
                .accessibilityIdentifier("add-recent-photos")
            } else if availableQueueSlots == 0 && !recentPhotos.isEmpty {
                Text("The queue supports up to 20 photos.")
                    .font(.footnote)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial)
            }
        }
        .foregroundStyle(GenieTokens.Colors.textPrimary)
        .presentationBackground(.regularMaterial)
        .presentationDragIndicator(.visible)
        .onAppear(perform: refreshRecentPhotos)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshRecentPhotos() }
        }
        .alert("Show recent photos?", isPresented: $showPermissionExplanation) {
            Button("Continue") {
                requestingAccess = true
                Task {
                    _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                    refreshRecentPhotos()
                    requestingAccess = false
                }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Allow Genie3D to show recent photos here. Only the photos you add enter your transfer queue. You can also choose individual images with Photos.")
        }
    }

    @ViewBuilder private var photoAccessControl: some View {
        switch authorization {
        case .notDetermined:
            Button {
                showPermissionExplanation = true
            } label: {
                Label("Show recent photos", systemImage: "photo.badge.plus")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(requestingAccess)
            .accessibilityIdentifier("request-recent-photo-access")
        case .limited, .denied:
            Button {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                openURL(url)
            } label: {
                Label("Manage photo access", systemImage: "gearshape")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        default:
            EmptyView()
        }
    }

    private func sourceTile(_ title: String, icon: String, source: WorkspaceInputSource, id: String) -> some View {
        Button {
            onSelect(source)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.title2)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .frame(width: tileSize, height: tileSize)
            .genieGlassSurface(in: RoundedRectangle(cornerRadius: 22), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func sourceRow(_ title: String, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.caption).foregroundStyle(GenieTokens.Colors.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(GenieTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func recentPhotoTile(_ asset: PHAsset, position: Int) -> some View {
        let id = asset.localIdentifier
        let isSelected = selection.contains(id)
        return Button {
            if isSelected {
                selection.removeAll { $0 == id }
            } else if selection.count < availableQueueSlots {
                selection.append(id)
            }
        } label: {
            RecentPhotoThumbnail(asset: asset, size: tileSize)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(.black.opacity(0.5), in: Circle())
                        .padding(5)
                }
        }
        .disabled(!isSelected && selection.count >= availableQueueSlots)
        .buttonStyle(.plain)
        .accessibilityLabel("Recent photo \(position)")
        .accessibilityIdentifier("recent-photo-\(position)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func refreshRecentPhotos() {
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard authorization == .authorized || authorization == .limited else {
            recentPhotos = []
            selection = []
            return
        }

        let options = PHFetchOptions()
        options.fetchLimit = 24
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        recentPhotos = (0..<assets.count).map { assets.object(at: $0) }
        let visibleIDs = Set(recentPhotos.map(\.localIdentifier))
        selection.removeAll { !visibleIDs.contains($0) }
    }
}

@MainActor private struct RecentPhotoThumbnail: View {
    let asset: PHAsset
    let size: CGFloat

    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?

    var body: some View {
        ZStack {
            Rectangle().fill(.white.opacity(0.06))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(GenieTokens.Colors.textSecondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .onAppear {
            let pixelSize = size * displayScale
            let options = PHImageRequestOptions()
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            request = PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: pixelSize, height: pixelSize),
                contentMode: .aspectFill,
                options: options
            ) { thumbnail, _ in
                DispatchQueue.main.async {
                    if request != nil, let thumbnail { image = thumbnail }
                }
            }
        }
        .onDisappear {
            if let request { PHImageManager.default().cancelImageRequest(request) }
            request = nil
        }
    }
}
