import SwiftUI

struct PrinterDashboardView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    connectedPrinterCard

                    maintenanceActionsCard

                    wifiDiscoverySection

                    manualIPConnectionCard

                    savedPresetsSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .navigationTitle("Принтер")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await viewModel.scanForPrinters()
                        }
                    } label: {
                        if viewModel.isScanningPrinters {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .fontWeight(.semibold)
                        }
                    }
                }
            }
        }
    }

    private var connectedPrinterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let printer = viewModel.activePrinter {
                HStack(alignment: .top, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.accentColor.opacity(0.16))
                            .frame(width: 58, height: 58)
                        Image(systemName: "printer.filled.and.paper")
                            .font(.title.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(printer.displayTitle)
                            .font(.headline)
                        Text(printer.ipAddress)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Image(systemName: printer.status.systemImage)
                                .foregroundStyle(printer.status.tintColor)
                            Text(printer.status.localizedTitle)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(printer.status.tintColor)
                        }
                    }

                    Spacer()

                    Button {
                        Task {
                            await viewModel.refreshActivePrinterStatus()
                        }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .padding(10)
                            .liquidGlassSurface(cornerRadius: 14, intensity: .subtle)
                    }
                    .buttonStyle(.plain)
                }

                Divider()

                HStack(spacing: 12) {
                    metricChip(
                        title: "Пинг",
                        value: printer.latencyMs.map { "\($0) мс" } ?? "—",
                        icon: "bolt.horizontal.fill"
                    )
                    metricChip(
                        title: "IPP :631",
                        value: printer.ippSupported ? "Доступен" : "Закрыт",
                        icon: "network"
                    )
                    metricChip(
                        title: "Raw :9100",
                        value: printer.rawTCPSupported ? "Доступен" : "Закрыт",
                        icon: "cable.connector"
                    )
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text("Epson L3250 пока не выбран")
                        .font(.headline)
                    Text("Запустите автопоиск по локальному Wi-Fi (Bonjour + Epson ENPC) или укажите IP-адрес вручную.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        }
        .padding(16)
        .liquidGlassSurface(cornerRadius: 26, intensity: .prominent)
    }

    private func metricChip(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .liquidGlassSurface(cornerRadius: 14, intensity: .subtle)
    }

    private var maintenanceActionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Обслуживание L3250")
                .font(.headline)

            HStack(spacing: 10) {
                Button {
                    viewModel.printNozzleCheckImmediately()
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: "paintpalette.fill")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                        Text("Тест дюз CMYK")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("Быстрая печать")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .liquidGlassSurface(cornerRadius: 20, intensity: .subtle)
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.loadNozzleTestPage()
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: "eye.fill")
                            .font(.title3)
                            .foregroundStyle(.teal)
                        Text("Макет теста")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("Предпросмотр")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .liquidGlassSurface(cornerRadius: 20, intensity: .subtle)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .liquidGlassSurface(cornerRadius: 24, intensity: .regular)
    }

    private var wifiDiscoverySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Поиск по Wi-Fi")
                        .font(.headline)
                    Text("Bonjour mDNS + Epson ENPC (UDP 3289)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task {
                        await viewModel.scanForPrinters()
                    }
                } label: {
                    Label(viewModel.isScanningPrinters ? "Поиск…" : "Найти", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isScanningPrinters)
            }

            if viewModel.discoveredPrinters.isEmpty {
                Text(viewModel.isScanningPrinters
                     ? "Сканируем локальную сеть…"
                     : "Принтеры пока не обнаружены. Нажмите «Найти» или введите IP вручную ниже.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(viewModel.discoveredPrinters) { printer in
                    let isActive = viewModel.activePrinter?.ipAddress == printer.ipAddress
                    Button {
                        viewModel.selectPrinter(printer)
                        Task { await viewModel.refreshActivePrinterStatus(printer: printer) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isActive ? "checkmark.circle.fill" : "printer")
                                .font(.title3)
                                .foregroundStyle(isActive ? Color.accentColor : .secondary)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(printer.displayTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("\(printer.ipAddress) · \(printer.sourceSummary)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if let ms = printer.latencyMs {
                                Text("\(ms) мс")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(12)
                        .liquidGlassSurface(cornerRadius: 18, intensity: isActive ? .prominent : .subtle)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .liquidGlassSurface(cornerRadius: 24, intensity: .regular)
    }

    private var manualIPConnectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ручное подключение по IP")
                .font(.headline)

            HStack(spacing: 10) {
                TextField("Например: 192.168.1.42", text: $viewModel.manualIPInput)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .liquidGlassSurface(cornerRadius: 16, intensity: .subtle)

                Button {
                    Task {
                        await viewModel.connectManualIP()
                    }
                } label: {
                    if viewModel.isProbingManualIP {
                        ProgressView()
                            .frame(width: 44, height: 44)
                    } else {
                        Text("Пинг")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isProbingManualIP || viewModel.manualIPInput.isEmpty)
            }

            if let msg = viewModel.manualIPStatusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .liquidGlassSurface(cornerRadius: 24, intensity: .regular)
    }

    private var savedPresetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Профили печати")
                .font(.headline)

            ForEach(viewModel.presets) { preset in
                HStack {
                    Image(systemName: preset.iconName)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.name)
                            .font(.subheadline.weight(.semibold))
                        Text(preset.settings.summaryLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !preset.isBuiltIn {
                        Button(role: .destructive) {
                            viewModel.deletePreset(preset)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                    }
                }
                .padding(12)
                .liquidGlassSurface(cornerRadius: 16, intensity: .subtle)
            }
        }
        .padding(16)
        .liquidGlassSurface(cornerRadius: 24, intensity: .regular)
    }
}
