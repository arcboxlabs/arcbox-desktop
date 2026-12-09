import SwiftUI

struct SettingsView: View {
    var preferences = AppLanguagePreferences.shared

    @Environment(AppViewModel.self) private var appVM

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            settingsContent
                .navigationTitle(
                    Text(verbatim: L10n.display(appVM.settingsTab?.rawValue ?? "", language: preferences.language)))
        }
        .frame(minWidth: 700, minHeight: 580)
    }

    private var sidebar: some View {
        @Bindable var vm = appVM

        return List(SettingsTab.allCases, selection: $vm.settingsTab) { tab in
            Label(LocalizedStringKey(tab.rawValue), systemImage: tab.sfSymbol)
                .tag(tab)
        }
        .listStyle(.sidebar)
        .accessibilityLabel("Settings navigation")
        .navigationSplitViewColumnWidth(180)
    }

    @ViewBuilder
    private var settingsContent: some View {
        switch appVM.settingsTab {
        case .general:
            GeneralSettingsView()
        case .system:
            SystemSettingsView()
        case .storage:
            StorageSettingsView()
        case .languages:
            @Bindable var preferences = preferences
            Form {
                Picker("App language", selection: $preferences.language) {
                    Text(verbatim: "English").tag(AppLanguage.english)
                    Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese)
                }
                .pickerStyle(.radioGroup)
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        case nil:
            EmptyView()
        }
    }
}
