import SwiftUI

struct PrintProgressOverlay: View {
    let phase: PrintJobPhase
    let printerName: String
    let onCancel: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()
                .onTapGesture {
                    if !phase.isActive {
                        onDismiss()
                    }
                }

            VStack(spacing: 18) {
                statusHeaderIcon

                VStack(spacing: 6) {
                    Text(phase.statusTitle)
                        .font(.headline)
                        .multilineTextAlignment(.center)

                    Text(printerName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if phase.isActive {
                    VStack(spacing: 8) {
                        ProgressView(value: phase.progressValue)
                            .tint(.accentColor)
                            .progressViewStyle(.linear)

                        if case let .sending(progress, sent, total, _) = phase {
                            HStack {
                                Text("\(Int((progress * 100).rounded()))%")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                Spacer()
                                Text("\(formatBytes(sent)) / \(formatBytes(total))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Button(role: .destructive, action: onCancel) {
                        Text("Отменить печать")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red.opacity(0.85))
                } else {
                    if case let .failed(errorMessage) = phase {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 4)
                    }

                    Button(action: onDismiss) {
                        Text("Готово")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .frame(maxWidth: 340)
            .liquidGlassSurface(cornerRadius: 28, intensity: .prominent)
            .padding(.horizontal, 24)
        }
        .sensoryFeedback(.success, trigger: isCompletedTrigger)
        .sensoryFeedback(.error, trigger: isErrorTrigger)
    }

    private var isCompletedTrigger: Bool {
        if case .completed = phase { return true }
        return false
    }

    private var isErrorTrigger: Bool {
        if case .failed = phase { return true }
        return false
    }

    @ViewBuilder
    private var statusHeaderIcon: some View {
        switch phase {
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 46))
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.orange)
        case .cancelled:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
        default:
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 64, height: 64)
                Image(systemName: "printer.filled.and.paper")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .symbolEffect(.pulse, options: .repeating)
            }
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
