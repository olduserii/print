import Foundation

enum PrintContentSource: Sendable {
    case images([Data])
    case pdf(Data)
    case plainText(String)
    case nozzleTestPage(printerName: String, printerIP: String)

    var sourceKindTag: String {
        switch self {
        case .images: return "images"
        case .pdf: return "pdf"
        case .plainText: return "text"
        case .nozzleTestPage: return "nozzle_test"
        }
    }
}

struct PrintDocumentItem: Identifiable, Sendable {
    let id: UUID
    let title: String
    let source: PrintContentSource
    let pageCount: Int
    let createdAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        source: PrintContentSource,
        pageCount: Int,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.source = source
        self.pageCount = max(1, pageCount)
        self.createdAt = createdAt
    }
}

enum PrintJobPhase: Sendable, Equatable {
    case idle
    case preparing
    case rasterizing(current: Int, total: Int)
    case encoding
    case connecting(transport: String)
    case sending(progress: Double, sentBytes: Int64, totalBytes: Int64, transport: String)
    case completed(transport: String)
    case failed(String)
    case cancelled

    var isActive: Bool {
        switch self {
        case .preparing, .rasterizing, .encoding, .connecting, .sending:
            return true
        case .idle, .completed, .failed, .cancelled:
            return false
        }
    }

    var progressValue: Double {
        switch self {
        case .idle: return 0
        case .preparing: return 0.05
        case .rasterizing(let current, let total):
            let ratio = total > 0 ? Double(current) / Double(total) : 0
            return 0.08 + ratio * 0.27
        case .encoding: return 0.42
        case .connecting: return 0.48
        case .sending(let progress, _, _, _):
            return 0.50 + min(max(progress, 0), 1) * 0.50
        case .completed: return 1.0
        case .failed, .cancelled: return 0
        }
    }

    var statusTitle: String {
        switch self {
        case .idle: return "Готово"
        case .preparing: return "Подготовка задания…"
        case .rasterizing(let current, let total):
            return "Растеризация листа \(current) из \(total)…"
        case .encoding: return "Формирование потока ESC/P-R…"
        case .connecting(let transport): return "Подключение (\(transport))…"
        case .sending(_, _, _, let transport): return "Отправка на Epson L3250 (\(transport))…"
        case .completed(let transport): return "Отправлено через \(transport)"
        case .failed: return "Ошибка печати"
        case .cancelled: return "Печать отменена"
        }
    }
}

enum PrintHistoryStatus: String, Codable, Sendable {
    case completed
    case failed
    case cancelled

    var displayName: String {
        switch self {
        case .completed: return "Напечатано"
        case .failed: return "Ошибка"
        case .cancelled: return "Отменено"
        }
    }
}

struct PrintHistoryRecord: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let title: String
    let timestamp: Date
    let printerName: String
    let printerIP: String
    let pageCount: Int
    let copies: Int
    let settings: PrintSettings
    let transportUsed: String
    let status: PrintHistoryStatus
    let errorMessage: String?
    let cachedPayloadFileName: String?
    let sourceKindTag: String
}
