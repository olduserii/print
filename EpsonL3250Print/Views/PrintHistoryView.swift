import SwiftUI

struct PrintHistoryView: View {
    @Bindable var viewModel: AppViewModel

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.history.isEmpty {
                    ContentUnavailableView(
                        "История печати пуста",
                        systemImage: "clock.badge.questionmark",
                        description: Text("Здесь будут отображаться все задания, отправленные на Epson L3250, с возможностью повторить печать в 1 касание.")
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(viewModel.history) { record in
                                historyCard(record)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 28)
                    }
                }
            }
            .navigationTitle("История")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if !viewModel.history.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Очистить", role: .destructive) {
                            viewModel.clearHistory()
                        }
                    }
                }
            }
        }
    }

    private func historyCard(_ record: PrintHistoryRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(record.printerName) (\(record.printerIP)) · \(record.transportUsed)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                statusBadge(for: record.status)
            }

            HStack {
                Text(record.settings.summaryLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Копий: \(record.copies)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            if let err = record.errorMessage {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            Divider()

            HStack {
                Text(Self.dateFormatter.string(from: record.timestamp))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                Spacer()

                if record.cachedPayloadFileName != nil {
                    Button {
                        viewModel.repeatHistoryJob(record)
                    } label: {
                        Label("Повторить", systemImage: "arrow.clockwise.circle.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(14)
        .liquidGlassSurface(cornerRadius: 22, intensity: .regular)
    }

    private func statusBadge(for status: PrintHistoryStatus) -> some View {
        let color: Color = switch status {
        case .completed: .green
        case .failed: .red
        case .cancelled: .secondary
        }
        return Text(status.displayName)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
    }
}
