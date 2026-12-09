import ArcBoxClient
import SwiftUI

/// A label key-value pair for use in InfoTableView
private struct LabelEntry: Identifiable {
    let key: String
    let value: String
    var id: String { key }
}

/// Info tab content showing container details
struct ContainerInfoTab: View {
    let container: ContainerViewModel
    @Environment(DaemonManager.self) private var daemonManager

    private var canUseDNS: Bool {
        daemonManager.dnsResolverInstalled && daemonManager.routeInstalled
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Basic info section
                VStack(spacing: 0) {
                    InfoRow(label: L10n.text("Name"), value: container.name)
                    InfoRow(label: "ID", value: container.id)
                    InfoRow(label: L10n.text("Image"), value: container.image)
                    InfoRow(
                        label: L10n.text("Status"),
                        value: container.isRunning
                            ? L10n.text("Up \(container.uptimeDisplay)")
                            : L10n.text("Stopped")
                    )
                }
                .infoSectionStyle()

                // Domain & IP section
                VStack(spacing: 0) {
                    InfoRow(
                        label: L10n.text("Domain"),
                        value: container.hostDomain,
                        link: canUseDNS ? container.domainURL(useDNS: true) : nil
                    )
                    if container.isCompose {
                        let domains = container.allDomains
                        if domains.count > 1 {
                            InfoRow(
                                label: L10n.text("Alias"),
                                value: domains[1]
                            )
                        }
                    }
                    if let domain = container.domain {
                        InfoRow(label: L10n.text("Container Domain"), value: domain)
                    }
                    if let ip = container.ipAddress {
                        InfoRow(label: "IP", value: ip)
                    }
                }
                .infoSectionStyle()

                // Port Forwards section
                if !container.ports.isEmpty {
                    InfoTableView(
                        title: L10n.text("Port Forwards"),
                        columns: [L10n.text("Host Port"), L10n.text("Container Port"), L10n.text("Protocol")],
                        items: container.ports
                    ) { port in
                        HStack {
                            Text(verbatim: "\(port.hostPort)")
                                .foregroundStyle(AppColors.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(verbatim: "\(port.containerPort)")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(port.protocol.uppercased())
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                // Mounts section
                if !container.mounts.isEmpty {
                    InfoTableView(
                        title: L10n.text("Mounts"),
                        columns: [L10n.text("Source"), L10n.text("Destination")],
                        items: container.mounts
                    ) { mount in
                        HStack(alignment: .top) {
                            Text(mount.source)
                                .foregroundStyle(AppColors.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(mount.destination)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .textSelection(.enabled)
                    }
                }

                // Labels section
                if !container.labels.isEmpty {
                    InfoTableView(
                        title: L10n.text("Labels"),
                        columns: [L10n.text("Key"), L10n.text("Value")],
                        items: container.labels.sorted(by: { $0.key < $1.key }).map {
                            LabelEntry(key: $0.key, value: $0.value)
                        }
                    ) { entry in
                        HStack(alignment: .top) {
                            Text(entry.key)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(entry.value)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .textSelection(.enabled)
                    }
                }
            }
            .padding(16)
        }
    }
}
