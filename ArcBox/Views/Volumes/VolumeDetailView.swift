import SwiftUI

/// Column 3: volume detail with tab-based toolbar
struct VolumeDetailView: View {
    @Environment(VolumesViewModel.self) private var vm

    var body: some View {
        @Bindable var vm = vm
        let volume = vm.selectedVolume

        VStack(spacing: 0) {
            if let volume {
                switch vm.activeTab {
                case .info:
                    ScrollView {
                        VStack(spacing: 0) {
                            InfoRow(label: L10n.text("Name"), value: volume.name)
                            InfoRow(label: L10n.text("Driver"), value: volume.driver)
                            InfoRow(label: L10n.text("Size"), value: volume.sizeDisplay)
                            InfoRow(label: L10n.text("Created"), value: volume.createdAgo)
                        }
                        .infoSectionStyle()
                        .padding(16)
                    }
                case .files:
                    VolumeFilesTab(volume: volume)
                }
            } else {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 32))
                        .foregroundStyle(AppColors.textMuted)
                        .accessibilityHidden(true)
                    Text("No Selection")
                        .foregroundStyle(AppColors.textSecondary)
                        .font(.system(size: 15))
                }
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            DetailTabPicker(selection: $vm.activeTab)
        }
    }
}
