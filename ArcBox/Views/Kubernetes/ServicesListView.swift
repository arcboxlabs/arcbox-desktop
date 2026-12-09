import ArcBoxClient
import SwiftUI

/// Transitional SwiftUI toolbar and lifecycle host for the native Services list.
struct ServicesListView: View {
    @Environment(KubernetesState.self) private var k8s
    @Environment(ServicesViewModel.self) private var vm
    @Environment(DaemonManager.self) private var daemonManager
    @Environment(\.startupOrchestrator) private var orchestrator
    @Environment(\.arcboxClient) private var arcboxClient

    var body: some View {
        Group {
            if let orchestrator, !orchestrator.isReady {
                StartupProgressView(orchestrator: orchestrator)
            } else if !daemonManager.state.isRunning {
                DaemonLoadingView(state: daemonManager.state)
            } else if !daemonManager.isDockerReady {
                SystemRuntimeStatusView()
            } else if arcboxClient == nil {
                DaemonLoadingView(state: .registered)
            } else {
                ServicesListControllerView(
                    state: k8s,
                    viewModel: vm,
                    canControl: true,
                    onCheckStatus: {
                        Task { await k8s.checkStatus(client: arcboxClient) }
                    },
                    onStart: {
                        Task { await k8s.start(client: arcboxClient) }
                    },
                    onStop: {
                        Task { await k8s.stop(client: arcboxClient) }
                    },
                    onRetryStreams: {
                        k8s.retryStreams(client: arcboxClient)
                    }
                )
            }
        }
        .navigationTitle(L10n.text("Services"))
        .navigationSubtitle(navigationSubtitle)
        .searchable(text: Bindable(vm).searchText, isPresented: Bindable(vm).isSearching)
        .onChange(of: vm.isSearching) { _, newValue in
            if !newValue {
                vm.searchText = ""
            }
        }
        .task(id: daemonManager.isDockerReady && arcboxClient != nil) {
            guard daemonManager.isDockerReady, arcboxClient != nil else { return }
            await k8s.checkStatus(client: arcboxClient)
        }
    }

    private var navigationSubtitle: String {
        if case .error = daemonManager.state {
            return L10n.text("Unavailable")
        }
        if orchestrator?.isReady == false || !daemonManager.state.isRunning
            || !daemonManager.isDockerReady
        {
            return L10n.text("Starting…")
        }
        guard arcboxClient != nil else { return L10n.text("Unavailable") }
        return switch k8s.lifecycle {
        case .checking: L10n.text("Checking")
        case .disabled: L10n.text("Disabled")
        case .starting: L10n.text("Starting")
        case .ready: L10n.text("\(vm.serviceCount) total")
        case .stopping: L10n.text("Stopping")
        case .failed: L10n.text("Unavailable")
        }
    }
}

private struct ServicesListControllerView: NSViewControllerRepresentable {
    let state: KubernetesState
    let viewModel: ServicesViewModel
    let canControl: Bool
    let onCheckStatus: @MainActor () -> Void
    let onStart: @MainActor () -> Void
    let onStop: @MainActor () -> Void
    let onRetryStreams: @MainActor () -> Void

    func makeNSViewController(context _: Context) -> ServicesListViewController {
        ServicesListViewController(
            state: state,
            viewModel: viewModel,
            canControl: canControl,
            onCheckStatus: onCheckStatus,
            onStart: onStart,
            onStop: onStop,
            onRetryStreams: onRetryStreams
        )
    }

    func updateNSViewController(
        _ controller: ServicesListViewController,
        context: Context
    ) {
        controller.updateLocale(context.environment.locale)
        controller.update(
            canControl: canControl,
            onCheckStatus: onCheckStatus,
            onStart: onStart,
            onStop: onStop,
            onRetryStreams: onRetryStreams
        )
    }
}
