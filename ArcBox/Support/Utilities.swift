import Foundation

nonisolated enum ArgumentList {
    static var inputHelp: String {
        L10n.text(
            "Parsed as arguments, not run by a shell. Quotes preserve spaces; outside single quotes, backslash escapes the next character."
        )
    }

    enum ParseError: LocalizedError, Equatable {
        case danglingEscape
        case unterminatedQuote(Character)

        var errorDescription: String? {
            switch self {
            case .danglingEscape:
                L10n.text("A trailing backslash must escape a character.")
            case .unterminatedQuote(let quote):
                L10n.text("Missing the closing \(String(quote)) quote.")
            }
        }
    }

    /// Parses argv-style input without shell expansion or command evaluation.
    static func parse(_ input: String) throws(ParseError) -> [String] {
        var arguments: [String] = []
        var argument = ""
        var quote: Character?
        var isEscaping = false
        var hasArgument = false

        for character in input {
            if isEscaping {
                argument.append(character)
                isEscaping = false
                hasArgument = true
            } else if quote == "'" {
                if character == "'" {
                    quote = nil
                } else {
                    argument.append(character)
                }
                hasArgument = true
            } else if character == "\\" {
                isEscaping = true
                hasArgument = true
            } else if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                } else {
                    argument.append(character)
                }
                hasArgument = true
            } else if character == "'" || character == "\"" {
                quote = character
                hasArgument = true
            } else if character.isWhitespace {
                if hasArgument {
                    arguments.append(argument)
                    argument = ""
                    hasArgument = false
                }
            } else {
                argument.append(character)
                hasArgument = true
            }
        }

        if isEscaping { throw ParseError.danglingEscape }
        if let quote { throw ParseError.unterminatedQuote(quote) }
        if hasArgument { arguments.append(argument) }
        return arguments
    }
}

/// Parse an ISO 8601 date string with automatic fallback from fractional seconds
/// to plain `.withInternetDateTime`. Returns `.distantPast` when the input is nil
/// or unparseable.
func parseISO8601Date(_ string: String?) -> Date {
    guard let string else { return .distantPast }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let parsed = formatter.date(from: string) {
        return parsed
    }
    // Retry without fractional seconds
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: string) ?? .distantPast
}

/// Formats a byte count, always as a numeral.
///
/// `ByteCountFormatStyle` — and `ByteCountFormatter` before it — spell zero out
/// by default: "Zero kB". That reads as a word dropped into a column of
/// numbers, breaks the digit alignment those columns depend on, and is the one
/// value a live counter sits at most of the time. Every byte figure in the app
/// goes through here so the default cannot creep back in one call site at a
/// time.
/// `nonisolated` because this is pure formatting and its callers are not all on
/// the main actor — file-size columns resolve off it.
nonisolated func formattedBytes(_ count: Int64, style: ByteCountFormatStyle.Style = .file) -> String {
    count.formatted(.byteCount(style: style, spellsOutZero: false).locale(AppLanguage.current.locale))
}

/// List rows share a formatter for their current language.
private let relativeTimeFormatter = RelativeDateTimeFormatter()

/// Shared utility for relative time display
func relativeTime(from date: Date) -> String {
    let interval = Date().timeIntervalSince(date)
    let days = Int(interval / 86400)
    let hours = Int(interval / 3600)
    let minutes = Int(interval / 60)

    var components = DateComponents()
    if days >= 30 {
        components.month = -(days / 30)
    } else if days >= 7 {
        components.weekOfMonth = -(days / 7)
    } else if days > 0 {
        components.day = -days
    } else if hours > 0 {
        components.hour = -hours
    } else if minutes > 0 {
        components.minute = -minutes
    } else {
        return L10n.text("just now")
    }
    let locale = AppLanguage.current.locale
    if relativeTimeFormatter.locale != locale {
        relativeTimeFormatter.locale = locale
    }
    return relativeTimeFormatter.localizedString(from: components)
}
