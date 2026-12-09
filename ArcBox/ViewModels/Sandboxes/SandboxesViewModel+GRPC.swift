import ArcBoxClient
import Foundation
import GRPCCore
import OSLog

extension SandboxesViewModel {
    // MARK: - gRPC Lifecycle Operations

    /// Load sandboxes from the daemon via gRPC List.
    func loadSandboxes(client: ArcBoxClient?) async {
        guard let client else {
            Log.sandbox.debug("No ArcBox client available")
            return
        }

        await listLoadGate.run {
            await self.performLoadSandboxes(client: client)
        }
    }

    private func performLoadSandboxes(client: ArcBoxClient) async {
        let isRefresh = listLoadPhase.beginLoading()
        let transitioning = transitioningIDs
        let existingByID = Dictionary(uniqueKeysWithValues: sandboxes.map { ($0.id, $0) })
        let metadata = SandboxMetadata.forMachine(activeMachineID)
        do {
            var summaries: [Arcbox_Sandbox_V1_SandboxSummary] = []
            var pageToken = ""
            repeat {
                var request = Arcbox_Sandbox_V1_ListSandboxesRequest()
                request.pageSize = 1_000
                request.pageToken = pageToken
                let response = try await client.sandboxes.list(
                    request,
                    metadata: metadata,
                    options: ArcBoxClient.defaultCallOptions
                )
                summaries.append(contentsOf: response.sandboxes)
                pageToken = response.nextPageToken
            } while !pageToken.isEmpty

            var viewModels = summaries.map { summary -> SandboxViewModel in
                var vm = SandboxViewModel(from: summary)
                // Preserve detail fields loaded by a prior Inspect so the list
                // refresh does not wipe data the summary endpoint doesn't return.
                if let existing = existingByID[vm.id] {
                    vm.preserveDetailFrom(existing)
                }
                return vm
            }
            for i in viewModels.indices where transitioning.contains(viewModels[i].id) {
                viewModels[i].isTransitioning = true
            }
            sandboxes = viewModels
            listLoadPhase = .loaded
            unsupportedReason = nil
            refreshError = nil
            lastSuccessfulListLoad = ContinuousClock().now
        } catch {
            if listLoadPhase.cancelLoading(for: error, retainingLoadedContent: isRefresh) {
                return
            }
            unsupportedReason = await Self.unsupportedReason(after: error, client: client)
            if let unsupportedReason {
                // Not a fault: no retry changes it, so it reaches neither Sentry nor PostHog.
                Log.sandbox.info("Sandboxes cannot run on this host: \(unsupportedReason, privacy: .private)")
                sandboxes = []
                listLoadPhase = .failed(.verbatim(unsupportedReason))
                refreshError = nil
                return
            }
            let message = reportError(error, operation: "list", surface: false)
            refreshError =
                listLoadPhase.fail(
                    message,
                    retainingLoadedContent: isRefresh
                )?.text
        }
    }

    /// Why this Mac cannot run sandboxes, when `error` is the daemon refusing for that reason.
    ///
    /// The refusal is `FAILED_PRECONDITION`, which also covers transient states, and arcbox
    /// v0.11.2 relays the guest's missing-KVM error, whose message names the wrong fix on a
    /// Mac without hardware virtualization. The daemon's capabilities, answered on the host
    /// for the current backend, decide and give the reason.
    private static func unsupportedReason(
        after error: any Error,
        client: ArcBoxClient
    ) async -> String? {
        guard (error as? RPCError)?.code == .failedPrecondition,
            let capabilities = try? await client.sandboxes.getCapabilities(
                Arcbox_Sandbox_V1_GetCapabilitiesRequest(),
                options: ArcBoxClient.defaultCallOptions
            ),
            capabilities.hasNestedVirt, !capabilities.nestedVirt.supported
        else { return nil }
        return capabilities.nestedVirt.reason
    }

    /// Load full details of one sandbox via Inspect.
    func loadSandboxDetails(_ id: String, client: ArcBoxClient?) async {
        guard let client else { return }
        let metadata = SandboxMetadata.forMachine(activeMachineID)
        var request = Arcbox_Sandbox_V1_InspectSandboxRequest()
        request.id = id
        do {
            let info = try await client.sandboxes.inspect(
                request,
                metadata: metadata,
                options: ArcBoxClient.defaultCallOptions
            )
            updateSandbox(id) { sandbox in
                sandbox.applyDetails(from: info)
            }
        } catch is CancellationError {
            return
        } catch {
            reportError(error, operation: "inspect", surface: false)
        }
    }

    /// Create a sandbox. Returns the new sandbox ID on success.
    @discardableResult
    func createSandbox(
        _ spec: SandboxCreateSpec,
        client: ArcBoxClient?
    ) async -> String? {
        lastError = nil
        guard let client else {
            operationFailure = .localized("ArcBox daemon is unavailable.")
            return nil
        }
        let metadata = SandboxMetadata.forMachine(activeMachineID)
        var request = Arcbox_Sandbox_V1_CreateSandboxRequest()
        request.id = UUID().uuidString
        request.labels = spec.labels
        if spec.vcpus > 0 || spec.memoryMiB > 0 {
            request.limits.vcpus = spec.vcpus
            request.limits.memoryMib = spec.memoryMiB
        }
        request.cmd = spec.cmd
        request.env = spec.env
        request.workingDir = spec.workingDir
        request.user = spec.user
        if spec.networkMode != .unspecified {
            request.network.mode = spec.networkMode
        }
        request.ttlSeconds = spec.ttlSeconds
        request.template = spec.template

        for attempt in 0..<3 {
            do {
                let response = try await client.sandboxes.create(
                    request,
                    metadata: metadata,
                    options: ArcBoxClient.sandboxCreateCallOptions
                )
                Log.sandbox.info("Created sandbox \(response.id, privacy: .private(mask: .hash))")
                return response.id
            } catch is CancellationError {
                return nil
            } catch {
                if attempt > 0,
                    let rpcError = error as? RPCError,
                    rpcError.code == .alreadyExists
                {
                    Log.sandbox.warning(
                        "Sandbox create outcome is uncertain for ID \(request.id, privacy: .private(mask: .hash))"
                    )
                    operationFailure =
                        .localized(
                            "Sandbox creation may still be completing. Close this sheet and check the list before retrying."
                        )
                    return nil
                }

                guard attempt < 2, Self.isRetryableTransportError(error) else {
                    reportError(error, operation: "create")
                    return nil
                }
                do {
                    try await Task.sleep(for: .milliseconds(250))
                } catch {
                    return nil
                }
            }
        }
        return nil
    }

    /// Stop a sandbox gracefully. The event monitor delivers the final state.
    func stopSandbox(_ id: String, client: ArcBoxClient?) async {
        guard let client else { return }
        let metadata = SandboxMetadata.forMachine(activeMachineID)
        setTransitioning(id, true)
        // Reflect the in-flight drain immediately. Stop returns only once the
        // workload has drained and the VM is down, so the terminal .stopped
        // state arrives via the event stream — setting .stopping after the
        // await would clobber it and could wedge the row at "Stopping".
        updateSandbox(id) { $0.state = .stopping }
        var request = Arcbox_Sandbox_V1_StopSandboxRequest()
        request.id = id
        do {
            // No per-call timeout: Stop drains the active workload server-side.
            _ = try await client.sandboxes.stop(request, metadata: metadata)
        } catch is CancellationError {
            // The view initiating the operation went away.
        } catch {
            reportError(error, operation: "stop")
            // Stop failed — the optimistic .stopping is stale; resync from the daemon.
            await loadSandboxes(client: client)
        }
        setTransitioning(id, false)
    }

    /// Forcibly remove a sandbox and all its resources.
    func removeSandbox(_ id: String, force: Bool = false, client: ArcBoxClient?) async {
        guard let client else { return }
        let metadata = SandboxMetadata.forMachine(activeMachineID)
        setTransitioning(id, true)
        var request = Arcbox_Sandbox_V1_RemoveSandboxRequest()
        request.id = id
        request.force = force
        do {
            _ = try await client.sandboxes.remove(
                request,
                metadata: metadata,
                options: ArcBoxClient.defaultCallOptions
            )
            removeSandboxLocally(id)
        } catch is CancellationError {
            setTransitioning(id, false)
        } catch {
            reportError(error, operation: "remove")
            setTransitioning(id, false)
        }
    }
}

extension SandboxesViewModel {
    fileprivate static func isRetryableTransportError(_ error: Error) -> Bool {
        guard let rpcError = error as? RPCError else { return true }
        switch rpcError.code {
        case .cancelled, .deadlineExceeded, .unavailable:
            return true
        default:
            return false
        }
    }
}
