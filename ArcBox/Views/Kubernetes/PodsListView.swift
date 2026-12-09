import ArcBoxClient
import SwiftUI

/// Transitional SwiftUI toolbar and lifecycle host for the native Pods list.
struct PodsListView: View {
    @Environment(KubernetesState.self) private var k8s
    @Environment(PodsViewModel.self) private var vm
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
                PodsListControllerView(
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
        .navigationTitle(L10n.text("Pods"))
        .navigationSubtitle(navigationSubtitle)
        .searchable(text: Bindable(vm).searchText, isPresented: Bindable(vm).isSearching)
        .onChange(of: vm.isSearching) { _, newValue in
            if !newValue {
                vm.searchText = ""
            }
        }
        .toolbar {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .primaryAction) {
                    Toggle(
                        "Kubernetes",
                        isOn: Binding(
                            get: { k8s.lifecycle.toggleIsOn },
                            set: { newValue in
                                toggleKubernetes(newValue)
                            }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(
                        arcboxClient == nil
                            || !daemonManager.state.isRunning
                            || orchestrator?.isReady == false
                            || !daemonManager.isDockerReady
                            || !k8s.lifecycle.canToggle
                    )
                    .help(k8s.lifecycle.toggleIsOn ? L10n.text("Stop Kubernetes") : L10n.text("Start Kubernetes"))
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .primaryAction) {
                    Toggle(
                        "Kubernetes",
                        isOn: Binding(
                            get: { k8s.lifecycle.toggleIsOn },
                            set: { newValue in
                                toggleKubernetes(newValue)
                            }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(
                        arcboxClient == nil
                            || !daemonManager.state.isRunning
                            || orchestrator?.isReady == false
                            || !daemonManager.isDockerReady
                            || !k8s.lifecycle.canToggle
                    )
                    .help(k8s.lifecycle.toggleIsOn ? L10n.text("Stop Kubernetes") : L10n.text("Start Kubernetes"))
                }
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
        case .ready: L10n.text("\(vm.podCount) total")
        case .stopping: L10n.text("Stopping")
        case .failed: L10n.text("Unavailable")
        }
    }

    private func toggleKubernetes(_ shouldEnable: Bool) {
        Task {
            if shouldEnable {
                await k8s.start(client: arcboxClient)
            } else {
                await k8s.stop(client: arcboxClient)
            }
        }
    }
}

private struct PodsListControllerView: NSViewControllerRepresentable {
    let state: KubernetesState
    let viewModel: PodsViewModel
    let canControl: Bool
    let onCheckStatus: @MainActor () -> Void
    let onStart: @MainActor () -> Void
    let onStop: @MainActor () -> Void
    let onRetryStreams: @MainActor () -> Void

    func makeNSViewController(context _: Context) -> PodsListViewController {
        PodsListViewController(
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
        _ controller: PodsListViewController,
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
