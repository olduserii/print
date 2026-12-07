import SwiftUI

struct PrintSettingsSheet: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var isShowingSavePresetAlert = false
    @State private var newPresetName = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Бумага и носитель") {
                    Picker("Формат бумаги", selection: $viewModel.settings.paperSize) {
                        ForEach(PaperSize.allCases) { size in
                            Text(size.displayName).tag(size)
                        }
                    }

                    Picker("Тип носителя", selection: $viewModel.settings.mediaType) {
                        ForEach(MediaType.allCases) { media in
                            Text(media.displayName).tag(media)
                        }
                    }

                    Picker("Поля", selection: $viewModel.settings.marginMode) {
                        ForEach(MarginMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    if viewModel.settings.marginMode == .borderless {
                        Label(
                            viewModel.settings.paperSize.supportsBorderlessOnL3250
                                ? "Формат 10×15 см идеально подходит для печати без полей на Epson L3250."
                                : "Подсказка: Epson L3250 аппаратно поддерживает печать без полей только для 10×15 см (4×6\").",
                            systemImage: viewModel.settings.paperSize.supportsBorderlessOnL3250 ? "checkmark.seal.fill" : "info.circle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(viewModel.settings.paperSize.supportsBorderlessOnL3250 ? .green : .orange)
                    }
                }

                Section("Качество и цвет") {
                    Picker("Качество печати", selection: $viewModel.settings.quality) {
                        ForEach(PrintQuality.allCases) { q in
                            Text(q.displayName).tag(q)
                        }
                    }

                    Picker("Цвет", selection: $viewModel.settings.colorMode) {
                        ForEach(PrintColorMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Компоновка и масштаб") {
                    Picker("Страниц на лист", selection: $viewModel.settings.pagesPerSheet) {
                        ForEach(PagesPerSheet.allCases) { n in
                            Text(n.displayName).tag(n)
                        }
                    }

                    Picker("Ориентация", selection: $viewModel.settings.orientation) {
                        ForEach(PageOrientation.allCases) { orient in
                            Text(orient.displayName).tag(orient)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Масштабирование", selection: $viewModel.settings.scaleMode) {
                        ForEach(ContentScaleMode.allCases) { scale in
                            Text(scale.displayName).tag(scale)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Копии и диапазон страниц") {
                    Stepper("Копии: \(viewModel.settings.copies)", value: $viewModel.settings.copies, in: 1...99)

                    Picker("Страницы", selection: $viewModel.settings.pageRangeSelection) {
                        ForEach(PageRangeSelection.allCases) { rangeMode in
                            Text(rangeMode.displayName).tag(rangeMode)
                        }
                    }
                    .pickerStyle(.segmented)

                    if viewModel.settings.pageRangeSelection == .custom {
                        TextField("Например: 1-3, 5", text: $viewModel.settings.customPageRange)
                            .keyboardType(.numbersAndPunctuation)
                            .autocorrectionDisabled()
                    }
                }

                Section("Сетевой протокол Epson L3250") {
                    Picker("Транспорт", selection: $viewModel.settings.transportMode) {
                        ForEach(PrintTransportMode.allCases) { transport in
                            Text(transport.displayName).tag(transport)
                        }
                    }

                    Toggle("Растровый режим ESC i (совместимость)", isOn: $viewModel.settings.useESCPiRasterMode)
                }

                Section("Пресеты") {
                    Button {
                        newPresetName = ""
                        isShowingSavePresetAlert = true
                    } label: {
                        Label("Сохранить текущие настройки как пресет", systemImage: "bookmark.fill")
                    }
                }
            }
            .navigationTitle("Настройки печати")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        viewModel.schedulePreviewRender()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onChange(of: viewModel.settings) { _, _ in
                viewModel.schedulePreviewRender()
            }
            .alert("Новый пресет", isPresented: $isShowingSavePresetAlert) {
                TextField("Название (например, Договор A4)", text: $newPresetName)
                Button("Сохранить") {
                    viewModel.saveCurrentAsPreset(name: newPresetName)
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Пресет появится на главном экране для быстрого переключения в 1 касание.")
            }
        }
    }
}
