import SwiftUI

/// One permission step in first-run setup: icon, explanation, status, the
/// request / open-settings buttons, optional numbered steps and a repair link.
struct PermissionStepView: View {
    let icon: String
    let title: String
    let description: String
    let status: PermissionStatus
    /// nil when there is no separate request (e.g. macOS 27.3's override
    /// pane): the settings button then becomes the primary action.
    let requestLabel: String?
    let requestAction: () -> Void
    let action: () -> Void
    let actionLabel: String
    var guide: [String] = []
    var note: String?
    var repairLabel: String?
    var repairAction: (() -> Void)?

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 48))
                .foregroundStyle(.blue)

            Text(title)
                .font(.title2)
                .fontWeight(.bold)

            Text(description)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            buttons

            if status != .granted, !guide.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(guide.enumerated()), id: \.offset) { index, line in
                        Text("\(index + 1). \(line)")
                            .font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if status != .granted, let repairLabel, let repairAction {
                Button(repairLabel, action: repairAction)
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
    }

    private var buttons: some View {
        HStack {
            statusLabel
            Spacer()
            if status != .granted, let requestLabel {
                Button(requestLabel, action: requestAction)
                    .buttonStyle(.borderedProminent)
            }
            if requestLabel == nil, status != .granted {
                Button(actionLabel, action: action)
                    .buttonStyle(.borderedProminent)
            } else {
                Button(actionLabel, action: action)
            }
        }
        .padding()
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch status {
        case .granted:
            Label("Granted", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .notGranted:
            Label("Not Granted", systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
        case .unknown:
            Label("Check Required", systemImage: "questionmark.circle.fill")
                .foregroundStyle(.secondary)
        }
    }
}
