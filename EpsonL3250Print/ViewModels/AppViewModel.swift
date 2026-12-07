import Foundation
import Observation
import PDFKit
import PhotosUI
import SwiftUI
import UIKit

@MainActor
@Observable
final class AppViewModel {
    var selectedTab: AppTab = .print

    var activePrinter: DiscoveredPrinter?
    var discoveredPrinters: [DiscoveredPrinter] = []
    var isScanningPrinters: Bool = false
    var isProbingManualIP: Bool = false
    var manualIPInput: String = ""
    var manualIPStatusMessage: String?

    var currentDocument: PrintDocumentItem?
    var settings: PrintSettings = PrintSettings()
    var previewSheetIndex: Int = 0
    var previewImage: UIImage?
    var isRenderingPreview: Bool = false

    var jobPhase: PrintJobPhase = .idle
    var isPrintingOverlayVisible: Bool = false
    var alertMessage: String?

    var presets: [PrintPreset] = PrintPreset.builtInDefaults
    var history: [PrintHistoryRecord] = []

    private let connectivityService = PrinterConnectivityService()
    private let rasterizer = DocumentRasterizer()
    private let escprEncoder = ESCPRStreamEncoder()
    private let ippClient = IPPPrintClient()
    private let rawTCPClient = RawTCPPrintClient()

    private var activePrintTask: Task<Void, Never>?
    private var previewRenderTask: Task<Void, Never>?

    private enum StorageKey {
        static let savedPrinter = "epson_l3250_saved_printer_v1"
        static let savedPresets = "epson_l3250_presets_v1"
        static let savedHistory = "epson_l3250_history_v1"
    }

    init() {
        loadPersistedState()
    }

    // MARK: - Bootstrap & Auto-Reconnect

    func bootstrapOnLaunch() async {
        if let saved = activePrinter {
            await refreshActivePrinterStatus(printer: saved)
        } else {
            await scanForPrinters(autoSelectBest: true)
        }
    }

    func scanForPrinters(autoSelectBest: Bool = false) async {
        guard !isScanningPrinters else { return }
        isScanningPrinters = true
        defer { isScanningPrinters = false }

        let found = await connectivityService.discoverAllPrinters()
        discoveredPrinters = found

        if autoSelectBest || activePrinter == nil, let best = found.first {
            selectPrinter(best)
        } else if let current = activePrinter,
                  let updated = found.first(where: { $0.ipAddress == current.ipAddress }) {
            selectPrinter(updated)
        }
    }

    func refreshActivePrinterStatus(printer: DiscoveredPrinter? = nil) async {
        guard var target = printer ?? activePrinter else { return }
        let probe = await connectivityService.probePrinter(
            ipAddress: target.ipAddress,
            ippPort: target.ippPort,
            rawPort: target.rawPort
        )
        target.status = probe.status
        target.latencyMs = probe.latencyMs
        target.ippSupported = probe.ippAvailable
        target.rawTCPSupported = probe.rawTCPAvailable
        if let model = probe.enpcModelName, !model.isEmpty {
            target.model = model
            if target.name.isEmpty || target.name.contains(target.ipAddress) {
                target.name = model
            }
        }
        target.lastSeen = Date()
        selectPrinter(target)
    }

    func selectPrinter(_ printer: DiscoveredPrinter) {
        activePrinter = printer
        persistSavedPrinter(printer)
        if let idx = discoveredPrinters.firstIndex(where: { $0.ipAddress == printer.ipAddress }) {
            discoveredPrinters[idx] = printer
        } else {
            discoveredPrinters.insert(printer, at: 0)
        }
    }

    func connectManualIP() async {
        let cleaned = manualIPInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard BonjourDiscoveryService.isValidIPv4(cleaned) else {
            manualIPStatusMessage = PrinterNetworkError.invalidIPAddress.localizedDescription
            return
        }

        isProbingManualIP = true
        manualIPStatusMessage = "Проверка портов 631 и 9100…"
        defer { isProbingManualIP = false }

        let result = await connectivityService.probePrinter(ipAddress: cleaned)
        if result.isReachable {
            let model = result.enpcModelName ?? "Epson EcoTank L3250"
            let printer = DiscoveredPrinter(
                name: model,
                model: model,
                ipAddress: cleaned,
                ippPort: 631,
                rawPort: 9100,
                status: result.status,
                latencyMs: result.latencyMs,
                sources: [.manual],
                ippSupported: result.ippAvailable,
                rawTCPSupported: result.rawTCPAvailable,
                lastSeen: Date()
            )
            selectPrinter(printer)
            let pingText = result.latencyMs.map { "\($0) мс" } ?? "ок"
            manualIPStatusMessage = "Подключено: \(model) (пинг \(pingText))"
            manualIPInput = ""
        } else {
            manualIPStatusMessage = PrinterNetworkError.printerUnreachable(cleaned).localizedDescription
        }
    }

    // MARK: - Content Import

    func loadPickedPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        var loadedData: [Data] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               UIImage(data: data) != nil {
                loadedData.append(data)
            }
        }
        guard !loadedData.isEmpty else {
            alertMessage = "Не удалось загрузить выбранные фотографии."
            return
        }

        let title = loadedData.count == 1 ? "Фотография" : "Фотографии (\(loadedData.count) шт.)"
        setDocument(PrintDocumentItem(
            title: title,
            source: .images(loadedData),
            pageCount: loadedData.count
        ))
    }

    func handleImportedFileURL(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }

        do {
            let data = try Data(contentsOf: url)
            let ext = url.pathExtension.lowercased()
            let title = url.lastPathComponent

            if ext == "pdf" {
                guard let pdf = PDFDocument(data: data) else {
                    alertMessage = "Файл PDF повреждён или защищён паролем."
                    return
                }
                setDocument(PrintDocumentItem(
                    title: title,
                    source: .pdf(data),
                    pageCount: max(1, pdf.pageCount)
                ))
            } else if ["jpg", "jpeg", "png", "heic", "heif", "webp", "tiff"].contains(ext) {
                guard UIImage(data: data) != nil else {
                    alertMessage = "Не удалось декодировать изображение."
                    return
                }
                setDocument(PrintDocumentItem(
                    title: title,
                    source: .images([data]),
                    pageCount: 1
                ))
            } else if ["txt", "md", "log", "csv", "json"].contains(ext) {
                let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                let count = rasterizer.countSourcePages(for: .plainText(text))
                setDocument(PrintDocumentItem(
                    title: title,
                    source: .plainText(text),
                    pageCount: count
                ))
            } else {
                alertMessage = "Формат .\(ext) не поддерживается. Выберите PDF, фото (JPEG/PNG/HEIC) или текст."
            }
        } catch {
            alertMessage = "Ошибка чтения файла: \(error.localizedDescription)"
        }
    }

    func handleIncomingURL(_ url: URL) {
        selectedTab = .print
        handleImportedFileURL(url)
    }

    func handleScannedImages(_ images: [UIImage]) {
        guard !images.isEmpty else { return }
        let pdfDoc = PDFDocument()
        for (idx, img) in images.enumerated() {
            if let page = PDFPage(image: img) {
                pdfDoc.insert(page, at: idx)
            }
        }
        if let pdfData = pdfDoc.dataRepresentation() {
            let formatter = DateFormatter()
            formatter.dateFormat = "dd.MM HH-mm"
            setDocument(PrintDocumentItem(
                title: "Скан документа \(formatter.string(from: Date())).pdf",
                source: .pdf(pdfData),
                pageCount: images.count
            ))
        }
    }

    func loadNozzleTestPage() {
        let name = activePrinter?.displayTitle ?? "Epson EcoTank L3250"
        let ip = activePrinter?.ipAddress ?? "Не подключён"
        settings.paperSize = .a4
        settings.mediaType = .plain
        settings.colorMode = .color
        settings.quality = .normal
        settings.marginMode = .standard
        settings.pagesPerSheet = .one
        settings.copies = 1

        setDocument(PrintDocumentItem(
            title: "Тест дюз CMYK (L3250)",
            source: .nozzleTestPage(printerName: name, printerIP: ip),
            pageCount: 1
        ))
        selectedTab = .print
    }

    func clearDocument() {
        currentDocument = nil
        previewImage = nil
        previewSheetIndex = 0
    }

    func setDocument(_ item: PrintDocumentItem) {
        currentDocument = item
        previewSheetIndex = 0
        settings.pageRangeSelection = .all
        settings.customPageRange = ""
        settings.rotationDegrees = 0
        schedulePreviewRender()
    }

    // MARK: - Live Print Preview

    var totalPreviewSheets: Int {
        guard let doc = currentDocument else { return 0 }
        return rasterizer.effectiveSheetCount(for: doc, settings: settings)
    }

    func schedulePreviewRender() {
        previewRenderTask?.cancel()
        guard let doc = currentDocument else {
            previewImage = nil
            return
        }

        let maxSheet = max(0, rasterizer.effectiveSheetCount(for: doc, settings: settings) - 1)
        if previewSheetIndex > maxSheet {
            previewSheetIndex = maxSheet
        }

        let currentSettings = settings
        let targetIndex = previewSheetIndex
        let localRasterizer = rasterizer
        isRenderingPreview = true

        previewRenderTask = Task {
            let rendered = await Task.detached(priority: .userInitiated) {
                localRasterizer.renderPreviewSheet(
                    item: doc,
                    sheetIndex: targetIndex,
                    settings: currentSettings,
                    maxDimension: 1000
                )
            }.value

            guard !Task.isCancelled else { return }
            self.previewImage = rendered
            self.isRenderingPreview = false
        }
    }

    func rotateDocument90() {
        settings.rotationDegrees = (settings.rotationDegrees + 90) % 360
        schedulePreviewRender()
    }

    // MARK: - Printing Execution

    func startPrintJob() {
        guard let doc = currentDocument else {
            alertMessage = "Сначала выберите фото, PDF-документ или отсканируйте страницу."
            return
        }
        guard let printer = activePrinter else {
            alertMessage = "Принтер Epson L3250 не выбран. Перейдите во вкладку «Принтер» для поиска по Wi-Fi."
            selectedTab = .printer
            return
        }

        executePrint(document: doc, settings: settings, printer: printer)
    }

    func printNozzleCheckImmediately() {
        guard let printer = activePrinter else {
            alertMessage = "Подключите Epson L3250 перед отправкой тестовой страницы."
            return
        }
        let testDoc = PrintDocumentItem(
            title: "Тест дюз CMYK (L3250)",
            source: .nozzleTestPage(printerName: printer.displayTitle, printerIP: printer.ipAddress),
            pageCount: 1
        )
        var testSettings = PrintSettings()
        testSettings.paperSize = .a4
        testSettings.mediaType = .plain
        testSettings.quality = .normal
        testSettings.colorMode = .color
        testSettings.marginMode = .standard
        executePrint(document: testDoc, settings: testSettings, printer: printer)
    }

    func repeatHistoryJob(_ record: PrintHistoryRecord) {
        guard let printer = activePrinter else {
            alertMessage = "Подключите принтер Epson L3250 для повторной печати."
            selectedTab = .printer
            return
        }
        guard let fileName = record.cachedPayloadFileName,
              let cachedSource = loadCachedSource(fileName: fileName, sourceKind: record.sourceKindTag, printer: printer) else {
            alertMessage = "Кэш файла для этого задания был очищен системой. Выберите документ заново."
            return
        }

        let item = PrintDocumentItem(
            title: record.title,
            source: cachedSource,
            pageCount: record.pageCount
        )
        executePrint(document: item, settings: record.settings, printer: printer)
    }

    func cancelActivePrintJob() {
        activePrintTask?.cancel()
        Task {
            await ippClient.cancelCurrentJob()
            await rawTCPClient.cancelCurrentJob()
        }
        jobPhase = .cancelled
    }

    func dismissPrintOverlay() {
        if !jobPhase.isActive {
            isPrintingOverlayVisible = false
            jobPhase = .idle
        }
    }

    private func executePrint(
        document: PrintDocumentItem,
        settings: PrintSettings,
        printer: DiscoveredPrinter
    ) {
        activePrintTask?.cancel()
        isPrintingOverlayVisible = true
        jobPhase = .preparing

        let localRasterizer = rasterizer
        let localEncoder = escprEncoder
        let localIPP = ippClient
        let localTCP = rawTCPClient

        activePrintTask = Task {
            var usedTransport = "IPP :\(printer.ippPort)"
            let cachedFile = saveSourceToCache(source: document.source, jobID: document.id)

            do {
                let sheets = try await Task.detached(priority: .userInitiated) {
                    try localRasterizer.rasterizeAllSheetsForPrint(
                        item: document,
                        settings: settings
                    ) { current, total in
                        Task { @MainActor in
                            self.jobPhase = .rasterizing(current: current, total: total)
                        }
                    }
                }.value

                try Task.checkCancellation()

                jobPhase = .encoding
                let escprPayload = try await Task.detached(priority: .userInitiated) {
                    try localEncoder.encodeJob(
                        pages: sheets,
                        settings: settings,
                        jobName: document.title
                    )
                }.value

                try Task.checkCancellation()

                let attemptIPP = (settings.transportMode == .auto || settings.transportMode == .ipp)
                let allowRawFallback = (settings.transportMode == .auto || settings.transportMode == .rawTCP)

                var sentSuccessfully = false
                var lastError: Error?

                if attemptIPP {
                    usedTransport = "IPP :\(printer.ippPort)"
                    jobPhase = .connecting(transport: usedTransport)
                    do {
                        try await localIPP.sendPrintJob(
                            printerIP: printer.ipAddress,
                            port: printer.ippPort,
                            jobName: document.title,
                            copies: settings.copies,
                            payload: escprPayload
                        ) { sent, total in
                            let ratio = total > 0 ? Double(sent) / Double(total) : 0
                            Task { @MainActor in
                                self.jobPhase = .sending(
                                    progress: ratio,
                                    sentBytes: sent,
                                    totalBytes: total,
                                    transport: "IPP :\(printer.ippPort)"
                                )
                            }
                        }
                        sentSuccessfully = true
                    } catch let err as PrinterNetworkError where err.isCancelled {
                        throw err
                    } catch {
                        lastError = error
                    }
                }

                if !sentSuccessfully && allowRawFallback {
                    try Task.checkCancellation()
                    usedTransport = "Raw TCP :\(printer.rawPort)"
                    jobPhase = .connecting(transport: usedTransport)

                    try await localTCP.sendRawStream(
                        printerIP: printer.ipAddress,
                        port: printer.rawPort,
                        payload: escprPayload
                    ) { sent, total in
                        let ratio = total > 0 ? Double(sent) / Double(total) : 0
                        Task { @MainActor in
                            self.jobPhase = .sending(
                                progress: ratio,
                                sentBytes: sent,
                                totalBytes: total,
                                transport: "Raw TCP :\(printer.rawPort)"
                            )
                        }
                    }
                    sentSuccessfully = true
                }

                if !sentSuccessfully {
                    throw lastError ?? PrinterNetworkError.printerUnreachable(printer.ipAddress)
                }

                jobPhase = .completed(transport: usedTransport)
                appendHistory(
                    document: document,
                    printer: printer,
                    settings: settings,
                    transport: usedTransport,
                    status: .completed,
                    errorMessage: nil,
                    cachedFileName: cachedFile
                )
            } catch is CancellationError {
                jobPhase = .cancelled
                appendHistory(
                    document: document,
                    printer: printer,
                    settings: settings,
                    transport: usedTransport,
                    status: .cancelled,
                    errorMessage: nil,
                    cachedFileName: cachedFile
                )
            } catch let netError as PrinterNetworkError where netError.isCancelled {
                jobPhase = .cancelled
                appendHistory(
                    document: document,
                    printer: printer,
                    settings: settings,
                    transport: usedTransport,
                    status: .cancelled,
                    errorMessage: nil,
                    cachedFileName: cachedFile
                )
            } catch {
                let message = error.localizedDescription
                jobPhase = .failed(message)
                appendHistory(
                    document: document,
                    printer: printer,
                    settings: settings,
                    transport: usedTransport,
                    status: .failed,
                    errorMessage: message,
                    cachedFileName: cachedFile
                )
            }
        }
    }

    // MARK: - Presets & History Persistence

    func applyPreset(_ preset: PrintPreset) {
        let existingRotation = settings.rotationDegrees
        let existingRange = settings.customPageRange
        let existingRangeMode = settings.pageRangeSelection
        settings = preset.settings
        settings.rotationDegrees = existingRotation
        settings.customPageRange = existingRange
        settings.pageRangeSelection = existingRangeMode
        schedulePreviewRender()
    }

    func saveCurrentAsPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = PrintPreset(
            id: UUID(),
            name: trimmed,
            iconName: settings.paperSize == .photo10x15 ? "photo" : "slider.horizontal.3",
            settings: settings,
            isBuiltIn: false
        )
        presets.append(preset)
        persistPresets()
    }

    func deletePreset(_ preset: PrintPreset) {
        guard !preset.isBuiltIn else { return }
        presets.removeAll { $0.id == preset.id }
        persistPresets()
    }

    func clearHistory() {
        history.removeAll()
        persistHistory()
        if let dir = historyCacheDirectory() {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func appendHistory(
        document: PrintDocumentItem,
        printer: DiscoveredPrinter,
        settings: PrintSettings,
        transport: String,
        status: PrintHistoryStatus,
        errorMessage: String?,
        cachedFileName: String?
    ) {
        let record = PrintHistoryRecord(
            id: UUID(),
            title: document.title,
            timestamp: Date(),
            printerName: printer.displayTitle,
            printerIP: printer.ipAddress,
            pageCount: document.pageCount,
            copies: settings.copies,
            settings: settings,
            transportUsed: transport,
            status: status,
            errorMessage: errorMessage,
            cachedPayloadFileName: cachedFileName,
            sourceKindTag: document.source.sourceKindTag
        )
        history.insert(record, at: 0)
        if history.count > 40 {
            history = Array(history.prefix(40))
        }
        persistHistory()
    }

    private func loadPersistedState() {
        let defaults = UserDefaults.standard
        if let printerData = defaults.data(forKey: StorageKey.savedPrinter),
           var saved = try? JSONDecoder().decode(DiscoveredPrinter.self, from: printerData) {
            saved.sources.insert(.saved)
            saved.status = .unknown
            activePrinter = saved
            discoveredPrinters = [saved]
        }

        if let presetsData = defaults.data(forKey: StorageKey.savedPresets),
           let decoded = try? JSONDecoder().decode([PrintPreset].self, from: presetsData),
           !decoded.isEmpty {
            presets = decoded
        }

        if let historyData = defaults.data(forKey: StorageKey.savedHistory),
           let decoded = try? JSONDecoder().decode([PrintHistoryRecord].self, from: historyData) {
            history = decoded
        }
    }

    private func persistSavedPrinter(_ printer: DiscoveredPrinter) {
        if let data = try? JSONEncoder().encode(printer) {
            UserDefaults.standard.set(data, forKey: StorageKey.savedPrinter)
        }
    }

    private func persistPresets() {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: StorageKey.savedPresets)
        }
    }

    private func persistHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: StorageKey.savedHistory)
        }
    }

    private func historyCacheDirectory() -> URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("PrintHistoryCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func saveSourceToCache(source: PrintContentSource, jobID: UUID) -> String? {
        guard let dir = historyCacheDirectory() else { return nil }
        let fileName = "\(jobID.uuidString).bin"
        let url = dir.appendingPathComponent(fileName)

        switch source {
        case .pdf(let data):
            try? data.write(to: url)
            return fileName
        case .plainText(let text):
            try? Data(text.utf8).write(to: url)
            return fileName
        case .images(let images):
            if let encoded = try? JSONEncoder().encode(images) {
                try? encoded.write(to: url)
                return fileName
            }
            return nil
        case .nozzleTestPage:
            return "nozzle_test"
        }
    }

    private func loadCachedSource(
        fileName: String,
        sourceKind: String,
        printer: DiscoveredPrinter
    ) -> PrintContentSource? {
        if sourceKind == "nozzle_test" || fileName == "nozzle_test" {
            return .nozzleTestPage(printerName: printer.displayTitle, printerIP: printer.ipAddress)
        }
        guard let dir = historyCacheDirectory() else { return nil }
        let url = dir.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }

        switch sourceKind {
        case "pdf":
            return .pdf(data)
        case "text":
            return .plainText(String(decoding: data, as: UTF8.self))
        case "images":
            if let list = try? JSONDecoder().decode([Data].self, from: data), !list.isEmpty {
                return .images(list)
            }
            return nil
        default:
            return nil
        }
    }
}
