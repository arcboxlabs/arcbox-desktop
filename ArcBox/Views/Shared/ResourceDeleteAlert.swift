import AppKit
import Foundation

/// A resource deletion sheet can stay open while the user changes language in Settings.
@MainActor
final class ResourceDeleteAlert: NSAlert {
    private let localizedTitle: String.LocalizationValue
    private let localizedMessage: String.LocalizationValue
    private let localizedConfirmation: String.LocalizationValue

    init(
        title: String.LocalizationValue,
        message: String.LocalizationValue,
        confirmation: String.LocalizationValue = "Delete"
    ) {
        localizedTitle = title
        localizedMessage = message
        localizedConfirmation = confirmation
        super.init()
        alertStyle = .warning
        addButton(withTitle: L10n.text(confirmation)).hasDestructiveAction = true
        addButton(withTitle: L10n.text("Cancel"))
        updateLanguage()
    }

    func updateLanguage() {
        messageText = L10n.text(localizedTitle)
        informativeText = L10n.text(localizedMessage)
        buttons[0].title = L10n.text(localizedConfirmation)
        buttons[1].title = L10n.text("Cancel")
    }
}
