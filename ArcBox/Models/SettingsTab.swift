enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case system = "System"
    case storage = "Storage"
    case languages = "Languages"

    var id: String { rawValue }

    var sfSymbol: String {
        switch self {
        case .general: "gearshape"
        case .system: "square.grid.2x2"
        case .storage: "externaldrive"
        case .languages: "globe"
        }
    }
}
