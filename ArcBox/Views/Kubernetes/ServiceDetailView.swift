import SwiftUI

/// Column 3: service detail
struct ServiceDetailView: View {
    @Environment(ServicesViewModel.self) private var vm

    var body: some View {
        let service = vm.selectedService

        VStack(spacing: 0) {
            if let service {
                ScrollView {
                    VStack(spacing: 0) {
                        InfoRow(label: L10n.text("Name"), value: service.name)
                        InfoRow(label: L10n.text("Namespace"), value: service.namespace)
                        InfoRow(label: L10n.text("Type"), value: service.type.rawValue)
                        InfoRow(label: L10n.text("Cluster IP"), value: service.clusterIP ?? L10n.text("None"))
                        InfoRow(
                            label: L10n.text("Ports"),
                            value: service.portsDisplay.isEmpty ? L10n.text("None") : service.portsDisplay
                        )
                        InfoRow(label: L10n.text("Created"), value: service.createdAgo)
                    }
                    .infoSectionStyle()
                    .padding(16)
                }
            } else {
                Spacer()
                Text("No Selection")
                    .foregroundStyle(AppColors.textSecondary)
                    .font(.system(size: 15))
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
