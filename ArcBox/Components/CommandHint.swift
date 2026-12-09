import SwiftUI

/// Monospaced command + description for empty state quick-start hints
struct CommandHint: View {
    let command: String
    let description: String

    @State private var copied = false
    @State private var isHovered = false
    @FocusState private var isCopyButtonFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 0) {
                Text(command)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                Spacer(minLength: 8)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10))
                        .foregroundStyle(copied ? .green : AppColors.textSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($isCopyButtonFocused)
                .accessibilityLabel(L10n.text("Copy command: \(command)"))
                .help("Copy command")
                .opacity(isHovered || copied || isCopyButtonFocused ? 1 : 0)
            }
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(AppColors.background)
            )
            .onHover { hovering in
                isHovered = hovering
            }
            Text(L10n.display(description))
                .font(.system(size: 11))
                .foregroundStyle(AppColors.textSecondary)
        }
        .environment(\.locale, AppLanguage.current.locale)
    }
}
