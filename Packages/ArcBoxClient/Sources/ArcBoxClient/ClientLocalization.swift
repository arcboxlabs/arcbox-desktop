import Foundation
import Synchronization

/// The host supplies its interface language and the matching strings in its main bundle.
public enum ClientLocalization {
    private static let provider = Mutex<@Sendable () -> Locale>({ Locale(identifier: "en") })

    public static func useLocale(_ value: @escaping @Sendable () -> Locale) {
        provider.withLock { $0 = value }
    }

    static var locale: Locale { provider.withLock { $0 }() }

    static func text(_ value: String.LocalizationValue) -> String {
        String(localized: LocalizedStringResource(value, locale: locale))
    }
}
