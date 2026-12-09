import AppKit

extension AboutViewController {
    var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? L10n.text("Unknown")
    }

    var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    var daemonVersion: String {
        guard let url = Bundle.main.url(forResource: "arcbox", withExtension: "version"),
            let content = try? String(contentsOf: url, encoding: .utf8)
        else {
            return L10n.text("Unknown")
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var macOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    var architecture: String {
        #if arch(arm64)
            return "Apple Silicon (arm64)"
        #elseif arch(x86_64)
            return "Intel (x86_64)"
        #else
            return L10n.text("Unknown")
        #endif
    }

    var systemInfo: String {
        L10n.text(
            """
            Desktop App: \(appVersion) (\(buildNumber))
            ArcBox Daemon: \(daemonVersion)
            macOS: \(macOSVersion)
            Architecture: \(architecture)
            """)
    }

    @objc func copySystemInfo() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(systemInfo, forType: .string)
    }
}
