import AppKit
import ArcBoxClient
import SwiftUI

/// Progress view shown during the startup sequence.
/// Replaces DaemonLoadingView for the initial startup phase.
/// After startup completes, DaemonLoadingView handles daemon disconnect/stop.
struct StartupProgressView: View {
    let orchestrator: StartupOrchestrator
    var allowingAdministratorPrompt = false

    var body: some View {
        VStack(spacing: 16) {
            // Onboarding hosts this in a 190 pt frame, where a spacer's default
            // minimum length is what pushed the fatal message down to one line.
            Spacer(minLength: 0)

            if case .fatalError(let message) = orchestrator.phase {
                fatalErrorView(title: "Daemon Cannot Start", message: message)
            } else if orchestrator.phase == .virtualizationUnavailable || lacksHardwareVirtualization {
                fatalErrorView(title: "Virtualization Unavailable", message: Self.virtualizationUnavailableMessage)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(StartupStep.allCases) { step in
                        stepRow(step)
                    }

                    if orchestrator.isReady, !orchestrator.isRuntimeReady,
                        orchestrator.runtimeFailureMessage == nil
                    {
                        // With autostart off nothing is starting, so a spinner would wait
                        // forever.
                        if case .disabled(let reason) = orchestrator.daemonManager.systemRuntimeIssue {
                            Label(
                                reason.isEmpty ? SystemRuntimeStatusView.disabledMessage : reason,
                                systemImage: "pause.circle"
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(AppColors.textSecondary)
                            .padding(.top, 4)
                        } else {
                            RuntimeProgressDetail(daemon: orchestrator.daemonManager)
                                .padding(.top, 4)
                        }
                    }
                }
                .padding(.horizontal, 40)

                if let message = retryableErrorMessage {
                    VStack(spacing: 8) {
                        // System runtime causes run long; unpadded, they overran
                        // onboarding's 420 pt frame instead of wrapping.
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(AppColors.error)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)

                        StartupRetryButton(
                            orchestrator: orchestrator,
                            allowingAdministratorPrompt: allowingAdministratorPrompt
                        )
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!orchestrator.canRetry)
                    }
                    .padding(.top, 4)
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func fatalErrorView(title: LocalizedStringKey, message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 36))
                .foregroundStyle(AppColors.error)
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 14, weight: .semibold))

            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(AppColors.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.regular)
        }
    }

    @ViewBuilder
    private func stepRow(_ step: StartupStep) -> some View {
        let status = orchestrator.stepStatuses[step] ?? .pending

        HStack(alignment: .top, spacing: 8) {
            statusIcon(status)
                .frame(width: 14, height: 14)
                .padding(.top, 1)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.display(step.label))
                    .font(.system(size: 12))
                    .foregroundStyle(textColor(for: status))
                if let detail = step.detail, case .failed = status {
                    Text(L10n.display(detail))
                        .font(.system(size: 11))
                        .foregroundStyle(AppColors.textMuted)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(statusDescription(status))
    }

    @ViewBuilder
    private func statusIcon(_ status: StepStatus) -> some View {
        switch status {
        case .pending:
            Image(systemName: "circle")
                .font(.system(size: 10))
                .foregroundStyle(AppColors.textMuted)
        case .running:
            ProgressView()
                .controlSize(.mini)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(AppColors.running)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(AppColors.error)
        case .skipped:
            Image(systemName: "minus.circle")
                .font(.system(size: 12))
                .foregroundStyle(AppColors.textMuted)
        }
    }

    private func statusDescription(_ status: StepStatus) -> LocalizedStringKey {
        switch status {
        case .pending: "Pending"
        case .running: "In progress"
        case .completed: "Completed"
        case .failed: "Failed"
        case .skipped: "Skipped"
        }
    }

    private func textColor(for status: StepStatus) -> Color {
        switch status {
        case .pending, .skipped: return AppColors.textMuted
        case .running: return AppColors.textSecondary
        case .completed: return AppColors.textSecondary
        case .failed: return AppColors.error
        }
    }

    static var virtualizationUnavailableMessage: String {
        L10n.text(
            """
            ArcBox needs hardware virtualization, which this Mac doesn't provide. \
            It can't run inside a macOS virtual machine.
            """)
    }

    /// The daemon came up but reports that this Mac cannot run its System VM. Startup
    /// normally stops before registering it (``StartupPhase/virtualizationUnavailable``);
    /// this covers a daemon that disagrees with the app's own check.
    private var lacksHardwareVirtualization: Bool {
        orchestrator.isReady && orchestrator.daemonManager.systemRuntimeIssue == .hardwareVirtualizationUnavailable
    }

    private var retryableErrorMessage: String? {
        if case .failed(_, let message) = orchestrator.phase {
            return message
        }
        return orchestrator.runtimeFailureMessage
    }
}
