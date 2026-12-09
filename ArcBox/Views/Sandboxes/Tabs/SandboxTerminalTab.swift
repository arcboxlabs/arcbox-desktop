import ArcBoxClient
import SwiftTerm
import SwiftUI

/// Terminal tab providing an interactive shell into a sandbox.
struct SandboxTerminalTab: View {
    let sandboxID: String
    let canStartExecution: Bool
    let session: SandboxTerminalSession

    @Environment(SandboxesViewModel.self) private var vm
    @Environment(\.arcboxClient) private var client

    @AppStorage("terminalTheme") private var terminalTheme = "system"
    @State private var selectedShell = "/bin/sh"
    @State private var terminalToken = UUID()
    @State private var hasConnected = false

    private let availableShells = ["/bin/sh", "/bin/bash", "/bin/zsh"]

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: 8) {
                Picker("Shell", selection: $selectedShell) {
                    ForEach(availableShells, id: \.self) { shell in
                        Text(shell).tag(shell)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: AppMetrics.shellPickerWidth)
                .disabled(session.state == .connected || session.state == .connecting)

                Spacer()

                if session.state == .connected {
                    Button(
                        action: { session.disconnect() },
                        label: {
                            Image(systemName: "xmark.circle")
                                .font(.system(size: 12))
                                .foregroundStyle(AppColors.textSecondary)
                        }
                    )
                    .buttonStyle(.plain)
                    .help("Disconnect")
                    .accessibilityLabel("Disconnect terminal")
                } else if session.state == .disconnected || session.state == .idle {
                    Button(action: reconnect) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12))
                            .foregroundStyle(AppColors.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("Reconnect")
                    .accessibilityLabel("Reconnect terminal")
                    .disabled(!canStartExecution)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            Divider()

            // Terminal content — keep SwiftTermView alive to avoid recreation loops
            if case .error(let message) = session.state {
                errorView(message.text)
            } else {
                ZStack {
                    terminalContent
                        .id(terminalToken)

                    if session.state == .connecting {
                        VStack {
                            Spacer()
                            ProgressView(L10n.text("Connecting…"))
                                .progressViewStyle(.circular)
                                .foregroundStyle(AppColors.textSecondary)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(AppColors.background)
                    } else if !canStartExecution, !hasConnected {
                        ProgressView(L10n.text("Waiting for sandbox to become ready…"))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(AppColors.background)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.background)
        .onAppear {
            if case .error = session.state {
                reconnect()
            }
        }
        .onDisappear {
            session.disconnect()
        }
        .onChange(of: canStartExecution) { _, canStartExecution in
            guard canStartExecution, !hasConnected else { return }
            terminalToken = UUID()
        }
    }

    private var terminalContent: some View {
        SwiftTermView(
            delegate: TerminalSessionBridge(session: session),
            onTerminalCreated: { terminalView in
                guard canStartExecution, !hasConnected, let client else { return }
                let sandboxID = sandboxID
                let shell = selectedShell
                let machineID = vm.activeMachineID
                // Defer state modifications out of the view update cycle.
                Task { @MainActor in
                    hasConnected = true
                    session.connect(
                        sandboxID: sandboxID,
                        command: [shell],
                        machineID: machineID,
                        client: client,
                        terminalView: terminalView
                    )
                }
            },
            theme: terminalTheme
        )
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 32))
                .foregroundStyle(AppColors.textMuted)
                .accessibilityHidden(true)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(AppColors.textSecondary)
            Button("Retry") {
                reconnect()
            }
            .buttonStyle(.bordered)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reconnect() {
        session.disconnect()
        session.state = .idle
        hasConnected = false
        terminalToken = UUID()
    }
}
