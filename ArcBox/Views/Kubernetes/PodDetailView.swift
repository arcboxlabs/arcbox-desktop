import SwiftUI

/// Column 3: pod detail with tab-based toolbar
struct PodDetailView: View {
    @Environment(PodsViewModel.self) private var vm

    var body: some View {
        let pod = vm.selectedPod

        VStack(spacing: 0) {
            if let pod {
                ScrollView {
                    VStack(spacing: 0) {
                        InfoRow(label: L10n.text("Name"), value: pod.name)
                        InfoRow(label: L10n.text("Namespace"), value: pod.namespace)
                        InfoRow(label: L10n.text("Phase"), value: L10n.display(pod.phase.rawValue))
                        InfoRow(label: L10n.text("Ready"), value: pod.readyDisplay)
                        InfoRow(label: L10n.text("Restarts"), value: "\(pod.restartCount)")
                        InfoRow(label: L10n.text("Created"), value: pod.createdAgo)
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
