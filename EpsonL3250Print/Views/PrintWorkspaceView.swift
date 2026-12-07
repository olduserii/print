import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct PrintWorkspaceView: View {
    @Bindable var viewModel: AppViewModel

    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var isShowingFileImporter = false
    @State private var isShowingScanner = false
    @State private var isShowingSettingsSheet = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    activePrinterBanner

                    sourcePickerGrid

                    presetsScrollStrip

                    if let doc = viewModel.currentDocument {
                        documentHeaderCard(doc)

                        PrintPreviewCanvas(
                            previewImage: viewModel.previewImage,
                            isRendering: viewModel.isRenderingPreview,
                            settings: viewModel.settings,
                            currentSheet: viewModel.previewSheetIndex,
                            totalSheets: viewModel.totalPreviewSheets,
                            onPreviousSheet: {
                                if viewModel.previewSheetIndex > 0 {
                                    viewModel.previewSheetIndex -= 1
                                    viewModel.schedulePreviewRender()
                                }
                            },
                            onNextSheet: {
                                if viewModel.previewSheetIndex + 1 < viewModel.totalPreviewSheets {
                                    viewModel.previewSheetIndex += 1
                                    viewModel.schedulePreviewRender()
                                }
                            },
                            onRotate: {
                                viewModel.rotateDocument90()
                            },
                            onToggleScaleMode: {
                                viewModel.settings.scaleMode = viewModel.settings.scaleMode == .fit ? .fill : .fit
                                viewModel.schedulePreviewRender()
                            }
                        )

                        quickSettingsAndPrintBar
                    } else {
                        emptyWorkspaceHint
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .navigationTitle("Epson L3250")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowingSettingsSheet = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.body.weight(.semibold))
                    }
                }
            }
            .onChange(of: selectedPhotoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                Task {
                    await viewModel.loadPickedPhotos(newItems)
                    selectedPhotoItems = []
                }
            }
            .fileImporter(
                isPresented: $isShowingFileImporter,
                allowedContentTypes: [.pdf, .image, .plainText],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        viewModel.handleImportedFileURL(first)
                    }
                case .failure(let error):
                    viewModel.alertMessage = "Не удалось открыть файл: \(error.localizedDescription)"
                }
            }
            .sheet(isPresented: $isShowingScanner) {
                DocumentScannerView(
                    onScanComplete: { images in
                        isShowingScanner = false
                        viewModel.handleScannedImages(images)
                    },
                    onCancel: {
                        isShowingScanner = false
                    }
                )
                .ignoresSafeArea()
            }
            .sheet(isPresented: $isShowingSettingsSheet) {
                PrintSettingsSheet(viewModel: viewModel)
            }
        }
    }

    private var activePrinterBanner: some View {
        Button {
            viewModel.selectedTab = .printer
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.accentColor.opacity(0.16))
                        .frame(width: 44, height: 44)
                    Image(systemName: "printer.filled.and.paper")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    if let printer = viewModel.activePrinter {
                        Text(printer.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        HStack(spacing: 6) {
                            Image(systemName: printer.status.systemImage)
                                .foregroundStyle(printer.status.tintColor)
                            Text("\(printer.status.localizedTitle) · \(printer.ipAddress)")
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    } else {
                        Text(viewModel.isScanningPrinters ? "Поиск Epson L3250 по Wi-Fi…" : "Принтер не подключён")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("Нажмите для поиска или ввода IP")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if viewModel.isScanningPrinters {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(14)
            .liquidGlassSurface(cornerRadius: 22, intensity: .regular)
        }
        .buttonStyle(.plain)
    }

    private var sourcePickerGrid: some View {
        HStack(spacing: 10) {
            PhotosPicker(
                selection: $selectedPhotoItems,
                maxSelectionCount: 20,
                matching: .images
            ) {
                sourceTile(title: "Фото", subtitle: "Пакетно", icon: "photo.on.rectangle.angled", tint: .blue)
            }
            .buttonStyle(.plain)

            Button {
                isShowingFileImporter = true
            } label: {
                sourceTile(title: "Файлы", subtitle: "PDF / IMG", icon: "doc.fill", tint: .indigo)
            }
            .buttonStyle(.plain)

            Button {
                if VNDocumentCameraViewController.isSupported {
                    isShowingScanner = true
                } else {
                    viewModel.alertMessage = "Сканер документов недоступен на этом устройстве."
                }
            } label: {
                sourceTile(title: "Скан", subtitle: "Камера", icon: "doc.viewfinder", tint: .teal)
            }
            .buttonStyle(.plain)
        }
    }

    private func sourceTile(title: String, subtitle: String, icon: String, tint: Color) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2.weight(.semibold))
                .foregroundStyle(tint)
            VStack(spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .liquidGlassSurface(cornerRadius: 22, intensity: .regular)
    }

    private var presetsScrollStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(viewModel.presets) { preset in
                    Button {
                        viewModel.applyPreset(preset)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: preset.iconName)
                                .font(.caption.weight(.semibold))
                            Text(preset.name)
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .liquidGlassSurface(cornerRadius: 16, intensity: .subtle)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func documentHeaderCard(_ doc: PrintDocumentItem) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("Страниц: \(doc.pageCount) · Листов к печати: \(viewModel.totalPreviewSheets)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(role: .destructive) {
                viewModel.clearDocument()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .liquidGlassSurface(cornerRadius: 20, intensity: .subtle)
    }

    private var quickSettingsAndPrintBar: some View {
        VStack(spacing: 12) {
            Button {
                isShowingSettingsSheet = true
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Параметры Epson L3250")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(viewModel.settings.summaryLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("Изменить")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .padding(14)
                .liquidGlassSurface(cornerRadius: 20, intensity: .subtle)
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                HStack(spacing: 10) {
                    Button {
                        if viewModel.settings.copies > 1 {
                            viewModel.settings.copies -= 1
                        }
                    } label: {
                        Image(systemName: "minus")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 32, height: 32)
                    }
                    .disabled(viewModel.settings.copies <= 1)

                    VStack(spacing: 0) {
                        Text("\(viewModel.settings.copies)")
                            .font(.headline.monospacedDigit())
                        Text("коп.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(minWidth: 34)

                    Button {
                        if viewModel.settings.copies < 99 {
                            viewModel.settings.copies += 1
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 32, height: 32)
                    }
                    .disabled(viewModel.settings.copies >= 99)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .liquidGlassSurface(cornerRadius: 20, intensity: .regular)

                Button {
                    viewModel.startPrintJob()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "printer.fill")
                            .font(.headline)
                        Text("Печатать")
                            .font(.headline)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.accentColor.gradient)
                    )
                    .shadow(color: Color.accentColor.opacity(0.35), radius: 12, x: 0, y: 6)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var emptyWorkspaceHint: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 40))
                .foregroundStyle(Color.accentColor.opacity(0.85))
            Text("Выберите фото, PDF или скан")
                .font(.headline)
            Text("Вы также можете отправлять файлы сюда напрямую через системное меню «Поделиться» → L3250 Print.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                viewModel.loadNozzleTestPage()
            } label: {
                Label("Открыть тестовую страницу CMYK", systemImage: "paintpalette")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .liquidGlassSurface(cornerRadius: 26, intensity: .subtle)
    }
}
