import Foundation
import Observation
import SwiftUI
import Synchronization

nonisolated enum AppLanguage: String, CaseIterable, Sendable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    static let preferenceKey = "appLanguage"

    static var current: Self { AppLanguagePreferences.shared.currentLanguage }

    var locale: Locale { Locale(identifier: rawValue) }
}

/// Shared by the independent hosting controllers and by AppKit strings resolved outside a view.
@Observable
nonisolated final class AppLanguagePreferences: Sendable {
    static let shared = AppLanguagePreferences()

    private let selected: Mutex<AppLanguage>
    private let suiteName: String?

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
        let saved = Self.defaults(for: suiteName)?.string(forKey: AppLanguage.preferenceKey)
        selected = Mutex(saved.flatMap(AppLanguage.init(rawValue:)) ?? .english)
    }

    private static func defaults(for suiteName: String?) -> UserDefaults? {
        if let suiteName { return UserDefaults(suiteName: suiteName) }
        // Isolate the test host from the preferences of a running copy of ArcBox.
        return AppDelegate.isTestHost ? nil : .standard
    }

    var currentLanguage: AppLanguage {
        access(keyPath: \.currentLanguage)
        return selected.withLock { $0 }
    }

    /// Settings writes on the main actor. Package and AppKit readers can resolve text on any thread.
    @MainActor var language: AppLanguage {
        get { currentLanguage }
        set {
            guard newValue != currentLanguage else { return }
            withMutation(keyPath: \.currentLanguage) {
                selected.withLock { $0 = newValue }
                Self.defaults(for: suiteName)?.set(newValue.rawValue, forKey: AppLanguage.preferenceKey)
            }
        }
    }
}

nonisolated enum L10n {
    /// Localize the whole template so translators can reorder interpolated values.
    static func text(_ value: String.LocalizationValue) -> String {
        String(localized: LocalizedStringResource(value, locale: AppLanguage.current.locale))
    }

    /// Looks up an app-owned runtime label, such as an enum's display name.
    static func display(_ key: String) -> String {
        display(key, language: .current)
    }

    static func display(_ key: String, language: AppLanguage) -> String {
        guard language != .english else { return key }
        return chineseBundle?.localizedString(forKey: key, value: key, table: nil) ?? key
    }

    private static let chineseBundle = Bundle.main.url(forResource: "zh-Hans", withExtension: "lproj")
        .flatMap(Bundle.init(url:))
}

extension View {
    func appLanguageEnvironment(_ preferences: AppLanguagePreferences = .shared) -> some View {
        modifier(AppLanguageEnvironment(preferences: preferences))
    }
}

private struct AppLanguageEnvironment: ViewModifier {
    let preferences: AppLanguagePreferences

    func body(content: Content) -> some View {
        content.environment(\.locale, preferences.language.locale)
    }
}
