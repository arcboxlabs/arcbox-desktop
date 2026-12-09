import ArcBoxClient
import Foundation

/// An app-authored message keeps its arguments until it is displayed. Diagnostics
/// supplied by a runtime, file importer, or external tool retain their original text.
nonisolated enum ResourceMessage: Equatable, Sendable, ExpressibleByStringLiteral {
    case localized(String.LocalizationValue)
    case verbatim(String)

    init(clientError error: Error) {
        switch ArcBoxClient.userMessageContent(for: error) {
        case .localized(let value): self = .localized(value)
        case .verbatim(let value): self = .verbatim(value)
        }
    }

    init(stringLiteral value: String) {
        self = .verbatim(value)
    }

    var text: String {
        switch self {
        case .localized(let value): L10n.text(value)
        case .verbatim(let value): value
        }
    }
}
