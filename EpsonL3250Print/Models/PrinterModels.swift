import Foundation
import SwiftUI

enum DiscoverySource: String, Codable, Sendable, Hashable {
    case bonjour = "Bonjour"
    case enpc = "Epson ENPC"
    case manual = "Вручную"
    case saved = "Сохранённый"
}

enum PrinterStatusKind: String, Codable, Sendable, Hashable {
    case ready
    case printing
    case sleeping
    case attention
    case offline
    case unknown

    var localizedTitle: String {
        switch self {
        case .ready: return "Готов к печати"
        case .printing: return "Идёт печать"
        case .sleeping: return "Спящий режим"
        case .attention: return "Требует внимания"
        case .offline: return "Не в сети"
        case .unknown: return "Проверка статуса"
        }
    }

    var systemImage: String {
        switch self {
        case .ready: return "checkmark.circle.fill"
        case .printing: return "printer.dotmatrix.filled.and.paper"
        case .sleeping: return "moon.zzz.fill"
        case .attention: return "exclamationmark.triangle.fill"
        case .offline: return "wifi.slash"
        case .unknown: return "questionmark.circle.fill"
        }
    }

    var tintColor: Color {
        switch self {
        case .ready: return .green
        case .printing: return .blue
        case .sleeping: return .indigo
        case .attention: return .orange
        case .offline: return .red
        case .unknown: return .secondary
        }
    }
}

enum PrintTransportMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case auto = "auto"
    case ipp = "ipp"
    case rawTCP = "raw_tcp"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Авто (IPP → Raw 9100)"
        case .ipp: return "IPP (порт 631)"
        case .rawTCP: return "Raw TCP (порт 9100)"
        }
    }
}

struct DiscoveredPrinter: Identifiable, Codable, Sendable, Equatable, Hashable {
    var id: String { ipAddress }
    var name: String
    var model: String
    var ipAddress: String
    var ippPort: UInt16
    var rawPort: UInt16
    var status: PrinterStatusKind
    var latencyMs: Int?
    var sources: Set<DiscoverySource>
    var ippSupported: Bool
    var rawTCPSupported: Bool
    var lastSeen: Date

    var isEpsonL3250: Bool {
        let combined = "\(name) \(model)".lowercased()
        return combined.contains("3250") || combined.contains("epson")
    }

    var displayTitle: String {
        if model.lowercased().contains("l3250") {
            return "Epson EcoTank L3250"
        }
        return name.isEmpty ? "Epson L3250 (\(ipAddress))" : name
    }

    var sourceSummary: String {
        sources.map(\.rawValue).sorted().joined(separator: " + ")
    }
}

struct PrinterReachabilityResult: Sendable {
    let isReachable: Bool
    let ippAvailable: Bool
    let rawTCPAvailable: Bool
    let enpcModelName: String?
    let status: PrinterStatusKind
    let latencyMs: Int?
}

enum PrinterNetworkError: LocalizedError, Sendable {
    case localNetworkPermissionDenied
    case printerUnreachable(String)
    case differentSubnetOrTimeout(String)
    case ippProtocolError(code: UInt16, message: String)
    case tcpTransmissionFailed(String)
    case invalidIPAddress
    case emptyPrintDocument
    case cancelled

    var isCancelled: Bool {
        if case .cancelled = self { return true }
        return false
    }

    var errorDescription: String? {
        switch self {
        case .localNetworkPermissionDenied:
            return "Нет доступа к локальной сети. Откройте Настройки iPhone → Конфиденциальность → Локальная сеть и включите доступ для L3250 Print."
        case .printerUnreachable(let ip):
            return "Принтер \(ip) не отвечает. Убедитесь, что Epson L3250 включён, не находится в глубоком сне и подключён к тому же Wi-Fi."
        case .differentSubnetOrTimeout(let ip):
            return "Превышено время ожидания ответа от \(ip). Возможно, iPhone и Epson L3250 находятся в разных подсетях Wi-Fi (например, гостевой сети или VPN)."
        case .ippProtocolError(let code, let message):
            return "Ошибка IPP (0x\(String(format: "%04X", code))): \(message)"
        case .tcpTransmissionFailed(let detail):
            return "Сбой передачи данных на принтер: \(detail)"
        case .invalidIPAddress:
            return "Некорректный IPv4-адрес. Введите адрес вида 192.168.1.50."
        case .emptyPrintDocument:
            return "Нет страниц для печати. Проверьте выбранный диапазон страниц или загруженный файл."
        case .cancelled:
            return "Задание печати отменено пользователем."
        }
    }
}
