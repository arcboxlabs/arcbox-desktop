import AppKit
import ArcBoxClient
import DockerClient
import SwiftUI
import os

/// Files tab showing image layer filesystem browser
struct ImageFilesTab: View {
    let image: ImageViewModel
    @Environment(\.dockerClient) private var docker
    @Environment(\.arcboxClient) private var arcboxClient

    @State private var selectedPath: String?
    @State private var stack = LayerStack()
    @State private var resolvedRootFSMountPath: String?
    @State private var errorMessage: FileBrowserFailure?
    @State private var isLoadingRoot = false
    @State private var refreshToken = UUID()
    @State private var showHiddenFiles = LocalRootFSService.finderDefaultShowHiddenFiles()

    private var resolveTaskID: String {
        // Client availability is part of the key: the environment clients
        // are nil during app startup, and resolution must re-run once they
        // are injected — `.task(id:)` only restarts on an id change.
        "\(image.id)|\(docker != nil)|\(arcboxClient != nil)|\(refreshToken.uuidString)"
    }

    private var outlineReloadID: String {
        "\(image.id)|\(resolvedRootFSMountPath ?? "")|\(showHiddenFiles)|\(refreshToken.uuidString)"
    }

    private var selectedURL: URL? {
        guard let selectedPath else { return nil }
        return URL(filePath: selectedPath, directoryHint: .inferFromPath)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.background)
        .task(id: resolveTaskID) {
            await resolveRootPath(requestID: resolveTaskID)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder")
                .font(.system(size: 12))
                .foregroundStyle(AppColors.textSecondary)
                .accessibilityHidden(true)

            Text("/")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(AppColors.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityLabel("Path: /")

            LayerMergeBadge(stack: stack)

            Spacer()

            Button(
                action: { showHiddenFiles.toggle() },
                label: {
                    Image(systemName: showHiddenFiles ? "eye.slash" : "eye")
                        .font(.system(size: 12))
                }
            )
            .buttonStyle(.plain)
            .help(showHiddenFiles ? L10n.text("Hide hidden files") : L10n.text("Show hidden files"))
            .accessibilityLabel(showHiddenFiles ? L10n.text("Hide hidden files") : L10n.text("Show hidden files"))

            Button(action: refresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .help("Refresh")
            .accessibilityLabel("Refresh files")

            Button(action: revealSelectedInFinder) {
                Image(systemName: "finder")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .disabled(selectedURL == nil)
            .help("Reveal selected in Finder")
            .accessibilityLabel("Reveal selected in Finder")
        }
        .foregroundStyle(AppColors.textSecondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var content: some View {
        if isLoadingRoot {
            VStack {
                Spacer()
                ProgressView(L10n.text("Loading files..."))
                    .font(.system(size: 13))
                    .foregroundStyle(AppColors.textSecondary)
                Spacer()
            }
        } else if let errorMessage {
            errorState(errorMessage.text)
        } else if let rootURL = stack.rootURL {
            LocalRootFSOutlineView(
                rootURL: rootURL,
                layers: stack.layers,
                displayRootPath: "/",
                showHiddenFiles: showHiddenFiles,
                reloadID: outlineReloadID,
                selectedPath: $selectedPath,
                onOpenURL: { url in
                    _ = NSWorkspace.shared.open(url)
                },
                onExcludedLayers: { stack.exclude($0) }
            )
        } else {
            errorState(L10n.text("Image has no configured rootfs mount path."))
        }
    }

    @ViewBuilder
    private func errorState(_ message: String) -> some View {
        VStack(spacing: 10) {
            Spacer()

            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 24))
                .foregroundStyle(AppColors.textMuted)
                .accessibilityHidden(true)

            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(AppColors.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)

            Text("Image layers are browsed through the read-only ~/ArcBox/docker export.")
                .font(.system(size: 12))
                .foregroundStyle(AppColors.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)

            Button(L10n.display(FilesTabPathResolution.retryTitle)) {
                refresh()
            }
            .buttonStyle(.bordered)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func refresh() {
        refreshToken = UUID()
    }

    private func resolveRootPath(requestID: String) async {
        guard requestID == resolveTaskID, !Task.isCancelled else { return }
        errorMessage = nil
        isLoadingRoot = true
        selectedPath = nil
        stack = LayerStack()
        defer {
            if requestID == resolveTaskID, !Task.isCancelled {
                isLoadingRoot = false
            }
        }

        // The layer directories are guest paths; browse them via ~/ArcBox/docker.
        let resolution = await resolveImageLayerPaths()
        guard requestID == resolveTaskID, !Task.isCancelled else { return }
        switch resolution {
        case .resolved(let mountPoints):
            resolvedRootFSMountPath = mountPoints.first
            let resolvedStack = await LayerStack.resolve(guestPaths: mountPoints)
            guard requestID == resolveTaskID, !Task.isCancelled else { return }
            // Later directory listings can report further exclusions to this stack.
            stack = resolvedStack
            guard stack.rootURL != nil else {
                errorMessage = Self.unresolvedMessage(guestPaths: mountPoints)
                return
            }
        case .failed(let failure):
            resolvedRootFSMountPath = nil
            errorMessage = failure
        case .cancelled:
            return
        }
    }

    private static func unresolvedMessage(guestPaths: [String]) -> FileBrowserFailure {
        switch LayerStack.unresolved(guestPaths: guestPaths) {
        case .noPaths, .outsideExport:
            return .message(.localized("Image layer path is outside the guest data root."))
        case .exportUnavailable:
            return .exportUnavailable(subject: "This image's layers")
        }
    }

    private func resolveImageLayerPaths() async -> FilesTabPathResolution {
        guard let docker else {
            return .failed(.message(.localized("Docker client is unavailable.")))
        }
        let snapshot: ImageInspectSnapshot
        do {
            snapshot = try await docker.inspectImageSnapshot(id: image.dockerId)
        } catch is CancellationError {
            return .cancelled
        } catch {
            guard !Task.isCancelled else { return .cancelled }
            Log.image.error(
                "Failed to inspect image: \(error.localizedDescription, privacy: .private)")
            return .failed(.message(.localized("Failed to inspect image: \(error.localizedDescription)")))
        }
        if let resolvedPath = ImageViewModel.inferRootFSMountPath(
            explicitPath: snapshot.rootfsMountPath,
            labels: snapshot.labels
        ) {
            return .resolved([resolvedPath])
        }
        // Containerd image store: inspect carries no layer paths; ask the
        // daemon to resolve the layer chain in overlay precedence order.
        let resolution = await resolveViaDaemon(diffIDs: snapshot.rootfsLayers)
        if case .resolved(let paths) = resolution, paths.isEmpty {
            return .failed(.message(.localized("Image has no resolvable filesystem path.")))
        }
        return resolution
    }

    /// Resolves the image's layer directories via the daemon, keyed by the
    /// layer chain ID computed from the inspect diff IDs. The daemon returns
    /// them in overlay precedence order, topmost layer first.
    private func resolveViaDaemon(diffIDs: [String]) async -> FilesTabPathResolution {
        guard let topChainID = ImageLayerChain.topChainID(diffIDs: diffIDs) else {
            return .resolved([])
        }
        guard let arcboxClient else {
            return .failed(.message(.localized("ArcBox daemon is unavailable.")))
        }
        var request = Arcbox_V1_ResolveImageFsRequest()
        request.topChainID = topChainID
        return await FilesTabPathResolution.resolve(
            subject: "image",
            operation: {
                let response = try await arcboxClient.system.resolveImageFs(
                    request, options: ArcBoxClient.defaultCallOptions)
                return response.lowerDirs.filter { !$0.isEmpty }
            },
            onFailure: { error in
                Log.daemon.error(
                    "Failed to resolve image fs: \(error.localizedDescription, privacy: .private)")
            }
        )
    }

    private func revealSelectedInFinder() {
        guard let url = selectedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
