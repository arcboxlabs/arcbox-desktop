import SwiftUI

/// Column geometry for the main three-column split.
///
/// The toolbar reserves one section for the content column — its
/// navigation title and subtitle plus its `.primaryAction` items — ending at
/// the split-view tracking separator. AppKit will not compress that section
/// below its intrinsic width. If the column is allowed to be narrower, the
/// separator stops following the split divider and the list's toolbar buttons
/// render over the detail column instead of over the list they act on.
///
/// The section's intrinsic width is driven by the item count, not by the title
/// text (measured identical for a one-character, a 39-character and a CJK
/// title). On macOS 26: one item 212pt, two items 270pt, three items 316pt.
/// `contentMin` clears the two-item case the widest list columns ship today.
///
/// Adding a third `.primaryAction` item to any list column would exceed
/// `contentMin` — raise it alongside. Full-width destinations use a separate
/// two-column split; features keep AppKit controllers only where native tables
/// or terminals add value.
enum ColumnWidth {
    static let sidebar: CGFloat = 180
    static let contentMin: CGFloat = 280
    static let contentIdeal: CGFloat = 320
    static let contentMax: CGFloat = 600
}

struct ContentView: View {
    var onStorage: () -> Void = {}

    @Environment(AppViewModel.self) private var appVM
    @Environment(\.arcboxClient) private var arcboxClient
    @Environment(\.dockerClient) private var dockerClient

    // Shared ViewModels (owned by ApplicationCoordinator, shared with the menu bar)
    @Environment(ContainersViewModel.self) private var containersVM
    @Environment(VolumesViewModel.self) private var volumesVM
    @Environment(ImagesViewModel.self) private var imagesVM
    @Environment(NetworksViewModel.self) private var networksVM

    // Feature ViewModels -- local to main window
    @State private var activityVM = ActivityViewModel()
    // Owns the Kubernetes client, refresh loop, and the pod/service models it feeds.
    @State private var k8sState = KubernetesState()
    @State private var machinesVM = MachinesViewModel()
    @State private var sandboxesVM = SandboxesViewModel()

    @ViewBuilder
    var body: some View {
        Group {
            if usesFullWidthDetail {
                NavigationSplitView {
                    sidebar
                } detail: {
                    detailColumn
                }
            } else {
                threeColumnLayout
            }
        }
        .task(id: appVM.pendingResourceDeepLink) {
            await refreshVisibleResourceListIfNeeded()
        }
        .onChange(of: resourceDeepLinkAvailability, initial: true) { _, availability in
            guard
                let availability,
                let request = appVM.resolveResourceDeepLink(
                    availableIDs: availability.ids,
                    isLoaded: availability.isLoaded
                )
            else { return }
            selectResource(request)
        }
        .errorToast(
            message: Binding(get: { appVM.deepLinkError }, set: { if $0 == nil { appVM.deepLinkFailure = nil } }))
    }

    private var threeColumnLayout: some View {
        NavigationSplitView {
            sidebar
        } content: {
            // `ideal` only applies on a first launch: afterwards the split
            // position is restored from the window's autosaved state, so `min`
            // is what actually guarantees toolbar alignment. See `ColumnWidth`.
            contentColumn
                .background(AppColors.background)
                .toolbarSeparator()
                .navigationSplitViewColumnWidth(
                    min: ColumnWidth.contentMin,
                    ideal: ColumnWidth.contentIdeal,
                    max: ColumnWidth.contentMax
                )
        } detail: {
            detailColumn
        }
    }

    /// The detail panel under the status banners. They sit in the detail column, the only
    /// one both layouts have that is wide enough for them: inset on the whole split view,
    /// they covered the first section of macOS 26's floating sidebar, which ignores it.
    /// The panel fills the column first; a `ContentUnavailableView` is only as tall as its
    /// text and the column centers it, so an inset on it sat mid-window.
    private var detailColumn: some View {
        detailPanel
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    SoftwareEmulationBanner()
                    RuntimeStorageBanner(onDetails: onStorage)
                }
            }
            .background(AppColors.sidebar)
            .toolbarSeparator()
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        @Bindable var vm = appVM

        return List(selection: $vm.currentNav) {
            ForEach(NavItem.Section.allCases) { section in
                Section(L10n.display(section.rawValue.capitalized)) {
                    ForEach(section.items) { item in
                        Label(item.label, systemImage: item.sfSymbol)
                            .tag(item)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityLabel(L10n.display("Main navigation"))
        .navigationSplitViewColumnWidth(ColumnWidth.sidebar)
    }

    /// Full-width destinations use a real two-column hierarchy. Keeping a
    /// zero-width middle pane in the three-column split leaves two internal
    /// dividers stacked beside the sidebar.
    private var usesFullWidthDetail: Bool {
        appVM.currentNav == .activity
    }

    private var resourceDeepLinkAvailability: ResourceDeepLinkAvailability? {
        guard let request = appVM.pendingResourceDeepLink else { return nil }
        switch request.section {
        case .activity:
            return nil
        case .containers:
            return ResourceDeepLinkAvailability(
                request: request,
                ids: Set(containersVM.containers.map(\.id)),
                isLoaded: containersVM.loadState == .loaded
                    && wasLoadedAfterRequest(
                        containersVM.lastSuccessfulListLoad,
                        request: request
                    )
            )
        case .volumes:
            return ResourceDeepLinkAvailability(
                request: request,
                ids: Set(volumesVM.volumes.map(\.id)),
                isLoaded: volumesVM.loadState == .loaded
                    && wasLoadedAfterRequest(
                        volumesVM.lastSuccessfulListLoad,
                        request: request
                    )
            )
        case .images:
            return ResourceDeepLinkAvailability(
                request: request,
                ids: Set(imagesVM.images.map(\.id)),
                isLoaded: imagesVM.loadState == .loaded
                    && wasLoadedAfterRequest(
                        imagesVM.lastSuccessfulListLoad,
                        request: request
                    )
            )
        case .networks:
            return ResourceDeepLinkAvailability(
                request: request,
                ids: Set(networksVM.networks.map(\.id)),
                isLoaded: networksVM.loadState == .loaded
                    && wasLoadedAfterRequest(
                        networksVM.lastSuccessfulListLoad,
                        request: request
                    )
            )
        case .pods:
            return ResourceDeepLinkAvailability(
                request: request,
                ids: Set(k8sState.podsModel.pods.map(\.id)),
                isLoaded: k8sState.podsModel.streamPhase == .live
                    && wasLoadedAfterRequest(
                        k8sState.podsModel.lastStreamUpdate,
                        request: request
                    )
            )
        case .services:
            return ResourceDeepLinkAvailability(
                request: request,
                ids: Set(k8sState.servicesModel.services.map(\.id)),
                isLoaded: k8sState.servicesModel.streamPhase == .live
                    && wasLoadedAfterRequest(
                        k8sState.servicesModel.lastStreamUpdate,
                        request: request
                    )
            )
        case .machines:
            return ResourceDeepLinkAvailability(
                request: request,
                ids: Set(machinesVM.machines.map(\.id)),
                isLoaded: machinesVM.loadState == .loaded
                    && wasLoadedAfterRequest(
                        machinesVM.lastSuccessfulListLoad,
                        request: request
                    )
            )
        case .sandboxes:
            return ResourceDeepLinkAvailability(
                request: request,
                ids: Set(sandboxesVM.sandboxes.map(\.id)),
                isLoaded: sandboxesVM.loadState == .loaded
                    && wasLoadedAfterRequest(
                        sandboxesVM.lastSuccessfulListLoad,
                        request: request
                    )
            )
        }
    }

    private func wasLoadedAfterRequest(
        _ lastSuccessfulLoad: ContinuousClock.Instant?,
        request: AppViewModel.ResourceDeepLink
    ) -> Bool {
        guard let lastSuccessfulLoad else { return false }
        return lastSuccessfulLoad >= request.requestedAt
    }

    private func refreshVisibleResourceListIfNeeded() async {
        guard let request = appVM.pendingResourceDeepLink else { return }

        switch request.section {
        case .activity:
            break
        case .containers:
            await containersVM.loadContainersFromDocker(
                docker: dockerClient,
                iconClient: arcboxClient
            )
        case .volumes:
            await volumesVM.loadVolumes(docker: dockerClient)
        case .images:
            await imagesVM.loadImages(docker: dockerClient, iconClient: arcboxClient)
        case .networks:
            await networksVM.loadNetworks(docker: dockerClient)
        case .pods, .services:
            k8sState.retryStreams(client: arcboxClient)
        case .machines:
            await machinesVM.loadMachines(client: arcboxClient)
        case .sandboxes:
            await sandboxesVM.loadSandboxes(client: arcboxClient)
        }
    }

    private func selectResource(_ request: AppViewModel.ResourceDeepLink) {
        switch request.section {
        case .activity:
            break
        case .containers:
            containersVM.searchText = ""
            if let project = containersVM.containers.first(where: { $0.id == request.id })?
                .composeProject
            {
                containersVM.expandedGroups.insert(project)
            }
            Task {
                await containersVM.selectContainer(
                    request.id,
                    client: arcboxClient,
                    docker: dockerClient
                )
            }
        case .volumes:
            volumesVM.searchText = ""
            volumesVM.selectVolume(request.id)
        case .images:
            imagesVM.searchText = ""
            imagesVM.selectImage(request.id)
        case .networks:
            networksVM.searchText = ""
            networksVM.selectNetwork(request.id)
        case .pods:
            k8sState.podsModel.searchText = ""
            k8sState.podsModel.selectedID = request.id
        case .services:
            k8sState.servicesModel.searchText = ""
            k8sState.servicesModel.selectedID = request.id
        case .machines:
            machinesVM.searchText = ""
            machinesVM.selectMachine(request.id)
        case .sandboxes:
            sandboxesVM.selectSandbox(request.id)
        }
    }

    // MARK: - Content column

    @ViewBuilder
    private var contentColumn: some View {
        switch appVM.currentNav {
        case .activity:
            // Rendered by the two-column branch.
            Color.clear
                .navigationTitle(L10n.display("Activity"))
        case .containers:
            ContainersListView()
                .environment(containersVM)
        case .volumes:
            VolumesListView()
                .environment(volumesVM)
        case .images:
            ImagesListView()
                .environment(imagesVM)
        case .networks:
            NetworksListView()
                .environment(networksVM)
        case .pods:
            PodsListView()
                .environment(k8sState)
                .environment(k8sState.podsModel)
        case .services:
            ServicesListView()
                .environment(k8sState)
                .environment(k8sState.servicesModel)
        case .machines:
            MachinesView()
                .environment(machinesVM)
        case .sandboxes:
            SandboxesListView()
                .environment(sandboxesVM)
        case nil:
            ContainersListView()
                .environment(containersVM)
        }
    }

    // MARK: - Detail panel

    @ViewBuilder
    private var detailPanel: some View {
        switch appVM.currentNav {
        case .activity:
            ActivityView()
                .environment(activityVM)
        case .containers:
            ContainerDetailView()
                .environment(containersVM)
        case .volumes:
            VolumeDetailView()
                .environment(volumesVM)
        case .images:
            ImageDetailView()
                .environment(imagesVM)
        case .networks:
            NetworkDetailView()
                .environment(networksVM)
                .environment(containersVM)
        case .pods:
            PodDetailView()
                .environment(k8sState)
                .environment(k8sState.podsModel)
        case .services:
            ServiceDetailView()
                .environment(k8sState)
                .environment(k8sState.servicesModel)
        case .machines:
            MachineDetailView()
                .environment(machinesVM)
        case .sandboxes:
            SandboxDetailView()
                .environment(sandboxesVM)
        case nil:
            ContainerDetailView()
                .environment(containersVM)
        }
    }
}

private struct ResourceDeepLinkAvailability: Equatable {
    let request: AppViewModel.ResourceDeepLink
    let ids: Set<String>
    let isLoaded: Bool
}
