import AppKit
import ArcBoxClient
import DockerClient
import Foundation
import OSLog
import Observation
import Sparkle
import SwiftUI

@MainActor
final class ApplicationCoordinator: NSObject {
    let appVM = AppViewModel()
    let daemonManager = DaemonManager()
    let containersVM = ContainersViewModel()
    let imagesVM = ImagesViewModel()
    let networksVM = NetworksViewModel()
    let volumesVM = VolumesViewModel()
    let systemVmBackendVM = SystemVmBackendModel()

    private let eventMonitor = DockerEventMonitor()
    private let sandboxEventMonitor = SandboxEventMonitor()
    private let machineEventMonitor = MachineEventMonitor()
    private let sleepWakeManager = SleepWakeManager()
    private let deepLinkRouter = DeepLinkRouter()
    private lazy var notifications = NotificationCoordinator(
        isUserWatching: { [weak self] in self?.isUserWatching($0) ?? false },
        openDestination: { [weak self] in self?.deepLinkRouter.handle($0) },
        isDaemonRunning: { [weak self] in self?.daemonManager.state.isRunning ?? false }
    )
    private let updaterDelegate = UpdaterDelegate()
    private let updaterController: SPUStandardUpdaterController
    private let updaterSettings: UpdaterSettingsModel

    private(set) var arcboxClient: ArcBoxClient?
    private(set) var dockerClient: DockerClient?
    private(set) var startupOrchestrator: StartupOrchestrator?

    private var mainWindowController: MainWindowController?
    private var onboardingWindowController: OnboardingWindowController?
    private var gettingStartedWindowController: OnboardingWindowController?
    private var migrationWindowController: OnboardingWindowController?
    private var settingsWindowController: SettingsWindowController?
    private var statusItemController: StatusItemController?
    private var quitWindowController: QuitWindowController?
    private var mainHost: NSHostingController<AnyView>?
    private var settingsHost: NSHostingController<AnyView>?
    private var menuBarHost: NSHostingController<AnyView>?
    private var startupTask: Task<Void, Never>?
    private var connectionTask: Task<Void, Never>?
    private lazy var migration = OnboardingMigrationModel(
        clientProvider: { [weak self] in self?.arcboxClient }
    )
    private lazy var storageRecovery = RuntimeStorageRecoveryModel(
        clientProvider: { [weak self] in self?.arcboxClient },
        migrationIsRunning: { [weak self] in self?.migration.migrationMayBeRunning ?? false }
    )
    private var lastDaemonState: DaemonState?
    private var lastShowInMenuBar: Bool
    private var lastUpdateChannel: String
    private var lastTelemetryEnabled: Bool
    private var isOnboarding: Bool
    private var deepLinksConfigured = false
    private var started = false
    private(set) var isTerminating = false

    override init() {
        let hasCompletedOnboarding = AppPreferences.hasCompletedOnboarding()
        updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: updaterDelegate,
            userDriverDelegate: nil
        )
        updaterSettings = UpdaterSettingsModel(updater: updaterController.updater)
        lastShowInMenuBar = UserDefaults.standard.bool(forKey: "showInMenuBar")
        lastUpdateChannel = UserDefaults.standard.string(forKey: "updateChannel") ?? "stable"
        lastTelemetryEnabled = UserDefaults.standard.bool(forKey: "telemetryEnabled")
        isOnboarding = !hasCompletedOnboarding
        super.init()
    }

    var canCheckForUpdates: Bool {
        updaterController.updater.canCheckForUpdates
    }

    var canUseMainInterface: Bool {
        !isTerminating && !isOnboarding
    }

    func start() {
        guard !started else { return }
        started = true

        let orchestrator = StartupOrchestrator(
            daemonManager: daemonManager,
            onClientsNeeded: { [unowned self] in try initClientsAndReturn() }
        )
        startupOrchestrator = orchestrator
        observeStartupPhase()

        installWindows()
        if !isOnboarding {
            configureDeepLinks()
        }
        observeDaemonState()
        storageRecovery.observe(daemonManager)
        observeStorageHealth()
        containersVM.storageWriteFailure = { [weak self] in self?.daemonManager.storageWriteFailureMessage }
        imagesVM.storageWriteFailure = { [weak self] in self?.daemonManager.storageWriteFailureMessage }
        volumesVM.storageWriteFailure = { [weak self] in self?.daemonManager.storageWriteFailureMessage }
        configureNotifications()
        _ = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.defaultsDidChange()
            }
        }

        if !isOnboarding {
            startRuntimeIfNeeded()
        }
    }

    func handleDeepLink(_ url: URL) {
        guard !isTerminating else { return }
        deepLinkRouter.handle(url)
    }

    func showMainWindow() {
        guard !isTerminating else { return }
        guard !isOnboarding else {
            showOnboarding()
            return
        }
        activate()
        mainWindowController?.window?.deminiaturize(nil)
        mainWindowController?.showWindow(nil)
        mainWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    func showSettings(tab: SettingsTab? = nil) {
        guard !isTerminating else { return }
        guard !isOnboarding else {
            showOnboarding()
            return
        }
        if let tab {
            appVM.settingsTab = tab
        }
        Analytics.capture(.settingsOpened, properties: ["tab": appVM.settingsTab?.rawValue ?? "none"])
        if settingsWindowController == nil {
            let screen =
                NSApp.keyWindow?.screen
                ?? NSApp.mainWindow?.screen
                ?? mainWindowController?.window?.screen
                ?? NSScreen.main
            let host = NSHostingController(rootView: makeSettingsRoot())
            host.sceneBridgingOptions = .all
            settingsHost = host
            settingsWindowController = SettingsWindowController(
                contentViewController: host,
                screen: screen
            )
        }
        activate()
        settingsWindowController?.window?.deminiaturize(nil)
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    func refreshWindowLanguage() {
        onboardingWindowController?.refreshLanguage()
        gettingStartedWindowController?.refreshLanguage()
        migrationWindowController?.refreshLanguage()
    }

    func showAbout() {
        guard !isTerminating else { return }
        activate()
        showAboutWindow()
    }

    func showThirdPartyNotices() {
        guard !isTerminating else { return }
        activate()
        showThirdPartyNoticesWindow()
    }

    func checkForUpdates() {
        guard !isTerminating else { return }
        updaterController.updater.checkForUpdates()
    }

    @discardableResult
    func beginTermination() -> Bool {
        guard !isTerminating else { return false }
        isTerminating = true
        migration.beginTermination()
        storageRecovery.beginTermination()

        notifications.stop()
        statusItemController?.closePopover()
        statusItemController?.setVisible(false)
        let screen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ?? NSScreen.main

        if NSApp.modalWindow != nil {
            NSApp.abortModal()
        }
        for window in NSApp.windows {
            window.orderOut(nil)
        }

        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = nil
        NSApp.windowsMenu = nil
        let controller = QuitWindowController(screen: screen)
        quitWindowController = controller
        controller.show()
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func requestQuit() {
        NSApp.terminate(nil)
    }

    func shutdown() async {
        await migration.waitForCompletion()
        await storageRecovery.waitForCompletion()

        startupTask?.cancel()
        await startupOrchestrator?.cancelForTermination()
        await startupTask?.value
        startupTask = nil
        eventMonitor.stop()
        sandboxEventMonitor.stop()
        machineEventMonitor.stop()
        sleepWakeManager.stop()
        await updateDockerContext(useArcBox: false).value
        arcboxClient?.close()
        connectionTask?.cancel()
        connectionTask = nil
        daemonManager.stopWatching()
        if migration.migrationMayBeRunning || storageRecovery.mayBeRunning {
            Log.daemon.warning("Leaving the runtime running because maintenance completion could not be confirmed")
        } else {
            await daemonManager.disableDaemon()
        }
    }

    private func installWindows() {
        let mainHost = NSHostingController(rootView: makeMainRoot())
        mainHost.sceneBridgingOptions = .all
        let menuBarHost = NSHostingController(rootView: makeMenuBarRoot())

        self.mainHost = mainHost
        self.menuBarHost = menuBarHost
        mainWindowController = MainWindowController(contentViewController: mainHost)
        statusItemController = StatusItemController(contentViewController: menuBarHost)
        statusItemController?.setVisible(!isOnboarding && lastShowInMenuBar)
    }

    private func configureDeepLinks() {
        guard !deepLinksConfigured else { return }
        deepLinksConfigured = true
        deepLinkRouter.configure(
            .init(
                appVM: appVM,
                openMainWindow: { [weak self] in self?.showMainWindow() },
                openSettingsWindow: { [weak self] in self?.showSettings() }
            ))
    }

    private func configureNotifications() {
        sandboxEventMonitor.onEvent = { [weak self] event in
            self?.notifications.handleSandboxEvent(event)
        }
        eventMonitor.onEvent = { [weak self] event in
            self?.notifications.handleDockerEvent(event)
        }
        notifications.start()
    }

    /// Whether what a notification would announce is already on screen. A
    /// closed or backgrounded window means the user is not watching, whatever
    /// the last selected section was.
    private func isUserWatching(_ destination: DeepLink) -> Bool {
        guard NSApp.isActive, mainWindowController?.window?.isVisible == true else { return false }
        switch destination {
        case .main, .settings:
            return true
        case .section(let item, _):
            return appVM.currentNav == item
        }
    }

    private func startRuntimeIfNeeded(allowingAdministratorPrompt: Bool = false) {
        guard !isTerminating, startupTask == nil, let orchestrator = startupOrchestrator else {
            return
        }

        startupTask = Task { [weak self] in
            guard let self else { return }
            let startedAt = CFAbsoluteTimeGetCurrent()
            await orchestrator.start(
                allowingAdministratorPrompt: allowingAdministratorPrompt
            )
            captureStartupResult(orchestrator, startedAt: startedAt)
            startupTask = nil
        }
    }

    private func showOnboarding(startingAt initialStep: OnboardingStep? = nil) {
        guard !isTerminating, let orchestrator = startupOrchestrator else { return }

        let screen =
            NSApp.keyWindow?.screen
            ?? NSApp.mainWindow?.screen
            ?? mainWindowController?.window?.screen
            ?? NSScreen.main
        isOnboarding = true
        mainWindowController?.window?.orderOut(nil)
        settingsWindowController?.window?.orderOut(nil)
        gettingStartedWindowController?.window?.orderOut(nil)
        gettingStartedWindowController = nil
        migrationWindowController?.window?.orderOut(nil)
        migrationWindowController = nil
        statusItemController?.setVisible(false)

        if onboardingWindowController == nil {
            let host = NSHostingController(
                rootView: OnboardingView(
                    orchestrator: orchestrator,
                    initialStep: initialStep ?? .welcome,
                    migration: migration,
                    onStart: { [weak self] in
                        self?.startRuntimeIfNeeded(allowingAdministratorPrompt: true)
                    },
                    onComplete: { [weak self] in
                        self?.completeOnboarding()
                    },
                    onQuit: { [weak self] in
                        self?.requestQuit()
                    }
                ).appLanguageEnvironment())
            onboardingWindowController = OnboardingWindowController(
                contentViewController: host,
                screen: screen,
                onClose: { [weak self] in
                    self?.requestQuit()
                }
            )
        }

        activate()
        onboardingWindowController?.show()
    }

    private func completeOnboarding() {
        guard
            !isTerminating,
            !migration.state.isExecuting,
            startupOrchestrator?.isRuntimeReady == true
        else { return }

        AppPreferences.markOnboardingCompleted()
        isOnboarding = false
        onboardingWindowController?.window?.orderOut(nil)
        onboardingWindowController = nil

        statusItemController?.setVisible(lastShowInMenuBar)
        showMainWindow()
        configureDeepLinks()
    }

    private func observeStartupPhase() {
        guard let orchestrator = startupOrchestrator else { return }
        withObservationTracking {
            _ = orchestrator.phase
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.startupPhaseDidChange()
            }
        }
    }

    private func startupPhaseDidChange() {
        guard !isTerminating else { return }
        observeStartupPhase()
        guard startupOrchestrator?.phase == .requiresAdministratorApproval else { return }
        showOnboarding(startingAt: .permission)
    }

    private func observeDaemonState() {
        lastDaemonState = daemonManager.state
        trackDaemonState()
    }

    private func trackDaemonState() {
        withObservationTracking {
            _ = daemonManager.state
            _ = daemonManager.isDockerReady
            _ = daemonManager.effectiveBackend
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.daemonStateDidChange()
            }
        }
    }

    private func daemonStateDidChange() {
        guard !isTerminating else { return }
        trackDaemonState()
        // After the state handling below, which creates the Docker client. One observer
        // covers state, readiness and backend, so readiness never arrives before the client.
        defer {
            eventMonitor.follow(daemonManager, docker: dockerClient)
            sandboxEventMonitor.follow(daemonManager, client: arcboxClient, machineID: "default")
        }
        let state = daemonManager.state
        guard state != lastDaemonState else { return }
        let previousState = lastDaemonState
        lastDaemonState = state

        notifications.handleDaemonState(from: previousState, to: state)

        if state.isRunning {
            if dockerClient == nil {
                dockerClient = DockerClient()
                refreshHostedRoots()
            }
            if let dockerClient {
                sleepWakeManager.dockerClientRef = dockerClient
                sleepWakeManager.start()
            }
            if let arcboxClient {
                machineEventMonitor.start(client: arcboxClient)
            }
            if UserDefaults.standard.bool(forKey: "switchDockerContextAutomatically") {
                updateDockerContext(useArcBox: true)
            }
        } else {
            machineEventMonitor.stop()
            sleepWakeManager.stop()
            notifications.runtimeStopped()
            updateDockerContext(useArcBox: false)
        }
    }

    @discardableResult
    private func updateDockerContext(useArcBox: Bool) -> Task<Void, Never> {
        DockerContextManager.update(useArcBox: useArcBox) { [self] result in
            switch result {
            case .success:
                if case .preference? = appVM.dockerContextFailure?.retry {
                    return
                }
                appVM.dockerContextFailure = nil
            case let .failure(error):
                Log.context.error(
                    "Failed to update Docker context: \(error.localizedDescription, privacy: .private)"
                )
                if case .preference? = appVM.dockerContextFailure?.retry {
                    return
                }
                appVM.dockerContextFailure = .init(retry: .lifecycle(useArcBox: useArcBox), underlyingError: error)
            }
        }
    }

    private func initClientsAndReturn() throws -> ArcBoxClient {
        if let arcboxClient {
            Log.startup.info("Reusing existing ArcBoxClient")
            return arcboxClient
        }

        connectionTask?.cancel()
        let client = try ArcBoxClient()
        connectionTask = Task {
            do {
                Log.startup.info("runConnections starting")
                try await client.runConnections()
                Log.startup.info("runConnections ended")
            } catch {
                Log.startup.error(
                    "runConnections failed: \(error.localizedDescription, privacy: .private)")
            }
        }
        arcboxClient = client
        refreshHostedRoots()
        return client
    }

    private func refreshHostedRoots() {
        mainHost?.rootView = makeMainRoot()
        settingsHost?.rootView = makeSettingsRoot()
        menuBarHost?.rootView = makeMenuBarRoot()
    }

    private func makeMainRoot() -> AnyView {
        return AnyView(
            ContentView(onStorage: { [weak self] in self?.showSettings(tab: .storage) })
                .environment(appVM)
                .environment(daemonManager)
                .environment(containersVM)
                .environment(imagesVM)
                .environment(networksVM)
                .environment(volumesVM)
                .environment(sandboxEventMonitor)
                .environment(\.arcboxClient, arcboxClient)
                .environment(\.dockerClient, dockerClient)
                .environment(\.startupOrchestrator, startupOrchestrator)
                .frame(minWidth: 900, minHeight: 600)
                .appLanguageEnvironment()
        )
    }

    private func makeSettingsRoot() -> AnyView {
        AnyView(
            SettingsView()
                .environment(storageRecovery)
                .environment(appVM)
                .environment(daemonManager)
                .environment(containersVM)
                .environment(imagesVM)
                .environment(systemVmBackendVM)
                .environment(updaterSettings)
                .environment(\.arcboxClient, arcboxClient)
                .environment(\.dockerClient, dockerClient)
                .appLanguageEnvironment()
        )
    }

    private func makeMenuBarRoot() -> AnyView {
        AnyView(
            MenuBarView()
                .environment(appVM)
                .environment(daemonManager)
                .environment(containersVM)
                .environment(imagesVM)
                .environment(networksVM)
                .environment(volumesVM)
                .environment(\.arcboxClient, arcboxClient)
                .environment(\.dockerClient, dockerClient)
                .environment(\.startupOrchestrator, startupOrchestrator)
                .appLanguageEnvironment()
        )
    }

    private func activate() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func captureStartupResult(
        _ orchestrator: StartupOrchestrator,
        startedAt: CFAbsoluteTime
    ) {
        let duration = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
        if orchestrator.isReady {
            Analytics.capture(
                .startupCompleted,
                properties: ["duration_ms": duration]
            )
        } else if case .failed(let step, _) = orchestrator.phase {
            Analytics.capture(
                .startupFailed,
                properties: [
                    "duration_ms": duration,
                    "step": step.label,
                ]
            )
        } else if orchestrator.phase == .virtualizationUnavailable {
            // Counts the Macs a software-emulated runtime would serve.
            Analytics.capture(
                .startupFailed,
                properties: [
                    "duration_ms": duration,
                    "step": "virtualization",
                ]
            )
        }
    }

    private func defaultsDidChange() {
        guard !isTerminating else { return }
        let defaults = UserDefaults.standard
        let showInMenuBar = defaults.bool(forKey: "showInMenuBar")
        if showInMenuBar != lastShowInMenuBar {
            lastShowInMenuBar = showInMenuBar
            statusItemController?.setVisible(!isOnboarding && showInMenuBar)
        }

        let updateChannel = defaults.string(forKey: "updateChannel") ?? "stable"
        if updateChannel != lastUpdateChannel {
            lastUpdateChannel = updateChannel
            updaterController.updater.resetUpdateCycle()
            Analytics.register(["update_channel": updateChannel])
        }

        let telemetryEnabled = defaults.bool(forKey: "telemetryEnabled")
        if telemetryEnabled != lastTelemetryEnabled {
            lastTelemetryEnabled = telemetryEnabled
            telemetryPreferenceDidChange(enabled: telemetryEnabled)
        }
    }

    /// Applies the Privacy toggle to anonymous product analytics.
    private func telemetryPreferenceDidChange(enabled: Bool) {
        #if DEBUG
            // Development builds never send telemetry; see `initPostHog`.
            return
        #else
            if enabled {
                Analytics.optIn()
            } else {
                Analytics.optOut()
            }
        #endif
    }
}

extension ApplicationCoordinator {
    private func observeStorageHealth() {
        withObservationTracking {
            _ = daemonManager.storageHealth
            _ = daemonManager.storageHealthIsCurrent
            _ = daemonManager.isDockerReady
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, !self.isTerminating else { return }
                self.observeStorageHealth()
                self.notifications.handleStorageHealth(self.daemonManager)
            }
        }
    }

    var canShowMigrationAssistant: Bool {
        canUseMainInterface && !storageRecovery.mayBeRunning && startupOrchestrator?.isRuntimeReady == true
    }

    func showGettingStarted() {
        guard canUseMainInterface, let orchestrator = startupOrchestrator else { return }

        if gettingStartedWindowController?.window?.isVisible != true {
            let host = NSHostingController(
                rootView: OnboardingView(
                    orchestrator: orchestrator,
                    initialStep: .welcome,
                    isReplay: true,
                    migration: migration,
                    onStart: {},
                    onComplete: { [weak self] in
                        self?.gettingStartedWindowController?.window?.performClose(nil)
                    },
                    onQuit: {}
                ).appLanguageEnvironment())
            gettingStartedWindowController = OnboardingWindowController(
                title: "Getting Started with ArcBox",
                contentViewController: host,
                allowsClosing: true,
                onClose: {}
            )
        }

        activate()
        gettingStartedWindowController?.show()
    }

    func showMigrationAssistant() {
        guard
            canUseMainInterface,
            !storageRecovery.mayBeRunning,
            let orchestrator = startupOrchestrator,
            orchestrator.isRuntimeReady
        else {
            return
        }

        if migrationWindowController == nil {
            let host = NSHostingController(
                rootView: OnboardingView(
                    orchestrator: orchestrator,
                    initialStep: .migration,
                    isReplay: true,
                    migration: migration,
                    onStart: {},
                    onComplete: { [weak self] in
                        self?.closeMigrationAssistant()
                    },
                    onQuit: {}
                ).appLanguageEnvironment())
            migrationWindowController = OnboardingWindowController(
                title: "Migrate to ArcBox",
                contentViewController: host,
                allowsClosing: false,
                onClose: { [weak self] in
                    self?.closeMigrationAssistant()
                }
            )
        }

        activate()
        migrationWindowController?.show()
    }

    private func closeMigrationAssistant() {
        guard !migration.state.isExecuting else {
            guard
                let window = migrationWindowController?.window,
                window.attachedSheet == nil
            else {
                return
            }

            let alert = NSAlert()
            alert.messageText = L10n.text("Migration in Progress")
            alert.informativeText = L10n.text(
                "Keep ArcBox open until the migration finishes to avoid leaving resources partially migrated."
            )
            alert.addButton(withTitle: L10n.text("Continue Migration"))
            alert.beginSheetModal(for: window)
            return
        }

        migrationWindowController?.window?.orderOut(nil)
        migrationWindowController = nil
    }
}
