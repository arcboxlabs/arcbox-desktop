import Foundation
import Observation

/// Main application state
@MainActor
@Observable
class AppViewModel {
    enum DockerContextRetry {
        case lifecycle(useArcBox: Bool)
        case preference(enabled: Bool)

        var useArcBox: Bool {
            switch self {
            case let .lifecycle(useArcBox): useArcBox
            case let .preference(enabled): enabled
            }
        }
    }

    struct DockerContextFailure {
        let retry: DockerContextRetry
        let underlyingError: any Error

        var message: String {
            switch retry {
            case .lifecycle:
                L10n.text(
                    """
                    The Docker context was not updated: \(underlyingError.localizedDescription) \
                    Check that the Docker CLI is installed and ~/.docker/config.json is writable, then try again.
                    """)
            case .preference:
                L10n.text(
                    """
                    The Docker context setting was not changed: \(underlyingError.localizedDescription) \
                    Check that the Docker CLI is installed and ~/.docker/config.json is writable, then try again.
                    """)
            }
        }
    }

    enum DeepLinkFailure {
        case resourceNotFound(id: String, section: NavItem)
        case unsupportedResourceID(section: NavItem)

        var message: String {
            switch self {
            case .resourceNotFound(let id, let section):
                L10n.text("Resource “\(id)” wasn’t found in \(section.label).")
            case .unsupportedResourceID(let section):
                L10n.text("\(section.label) links don’t support resource IDs.")
            }
        }
    }

    struct ResourceDeepLink: Equatable {
        let section: NavItem
        let id: String
        let requestedAt: ContinuousClock.Instant
    }

    var currentNav: NavItem? = .containers
    /// Selected Settings tab, shared by the coordinator and Settings window.
    var settingsTab: SettingsTab? = .general
    var pendingResourceDeepLink: ResourceDeepLink?
    var deepLinkFailure: DeepLinkFailure?
    var deepLinkError: String? { deepLinkFailure?.message }
    var dockerContextFailure: DockerContextFailure?

    func navigate(to item: NavItem) {
        currentNav = item
    }

    func requestResourceDeepLink(section: NavItem, id: String) {
        pendingResourceDeepLink = ResourceDeepLink(
            section: section,
            id: id,
            requestedAt: ContinuousClock().now
        )
        deepLinkFailure = nil
    }

    func clearResourceDeepLink() {
        pendingResourceDeepLink = nil
        deepLinkFailure = nil
    }

    @discardableResult
    func resolveResourceDeepLink(
        availableIDs: Set<String>,
        isLoaded: Bool
    ) -> ResourceDeepLink? {
        guard let request = pendingResourceDeepLink else { return nil }
        guard isLoaded else { return nil }
        if availableIDs.contains(request.id) {
            pendingResourceDeepLink = nil
            return request
        }
        pendingResourceDeepLink = nil
        deepLinkFailure = .resourceNotFound(id: request.id, section: request.section)
        return nil
    }
}
