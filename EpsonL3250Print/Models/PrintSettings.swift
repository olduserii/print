import CoreGraphics
import Foundation

enum PaperSize: String, Codable, Sendable, CaseIterable, Identifiable {
    case a4
    case photo10x15
    case photo13x18
    case letter
    case a5
    case a6
    case b5
    case envelopeDL

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .a4: return "A4 (210×297 мм)"
        case .photo10x15: return "10×15 см (4×6\")"
        case .photo13x18: return "13×18 см (5×7\")"
        case .letter: return "Letter (216×279 мм)"
        case .a5: return "A5 (148×210 мм)"
        case .a6: return "A6 (105×148 мм)"
        case .b5: return "B5 (176×250 мм)"
        case .envelopeDL: return "Конверт DL (110×220 мм)"
        }
    }

    var shortName: String {
        switch self {
        case .a4: return "A4"
        case .photo10x15: return "10×15"
        case .photo13x18: return "13×18"
        case .letter: return "Letter"
        case .a5: return "A5"
        case .a6: return "A6"
        case .b5: return "B5"
        case .envelopeDL: return "DL"
        }
    }

    var widthMM: Double {
        switch self {
        case .a4: return 210.0
        case .photo10x15: return 101.6
        case .photo13x18: return 127.0
        case .letter: return 215.9
        case .a5: return 148.0
        case .a6: return 105.0
        case .b5: return 176.0
        case .envelopeDL: return 110.0
        }
    }

    var heightMM: Double {
        switch self {
        case .a4: return 297.0
        case .photo10x15: return 152.4
        case .photo13x18: return 177.8
        case .letter: return 279.4
        case .a5: return 210.0
        case .a6: return 148.0
        case .b5: return 250.0
        case .envelopeDL: return 220.0
        }
    }

    var escprPaperCode: UInt8 {
        switch self {
        case .a4: return 0x00
        case .letter: return 0x01
        case .photo10x15: return 0x0A
        case .photo13x18: return 0x0D
        case .a5: return 0x03
        case .a6: return 0x04
        case .b5: return 0x05
        case .envelopeDL: return 0x16
        }
    }

    var supportsBorderlessOnL3250: Bool {
        self == .photo10x15
    }

    func pixelSize(dpi: Int, landscape: Bool = false) -> CGSize {
        let w = (widthMM / 25.4) * Double(dpi)
        let h = (heightMM / 25.4) * Double(dpi)
        return landscape ? CGSize(width: h.rounded(), height: w.rounded()) : CGSize(width: w.rounded(), height: h.rounded())
    }
}

enum MediaType: String, Codable, Sendable, CaseIterable, Identifiable {
    case plain
    case epsonMatte
    case photoGlossy
    case premiumGlossy
    case ultraGlossy

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .plain: return "Обычная бумага"
        case .epsonMatte: return "Epson Matte (матовая)"
        case .photoGlossy: return "Фотобумага Глянцевая"
        case .premiumGlossy: return "Премиум Глянцевая"
        case .ultraGlossy: return "Ультраглянцевая"
        }
    }

    var escprMediaCode: UInt8 {
        switch self {
        case .plain: return 0x00
        case .epsonMatte: return 0x08
        case .photoGlossy: return 0x0B
        case .premiumGlossy: return 0x0C
        case .ultraGlossy: return 0x0F
        }
    }
}

enum PrintQuality: String, Codable, Sendable, CaseIterable, Identifiable {
    case draft
    case normal
    case high

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .draft: return "Черновик (Draft)"
        case .normal: return "Стандарт (Normal)"
        case .high: return "Высокое / Фото (High)"
        }
    }

    var shortName: String {
        switch self {
        case .draft: return "Черновик"
        case .normal: return "Стандарт"
        case .high: return "Высокое"
        }
    }

    var dpi: Int {
        switch self {
        case .draft: return 180
        case .normal: return 360
        case .high: return 360
        }
    }

    var escprQualityCode: UInt8 {
        switch self {
        case .draft: return 0x00
        case .normal: return 0x01
        case .high: return 0x02
        }
    }

    var jpegCompressionQuality: CGFloat {
        switch self {
        case .draft: return 0.72
        case .normal: return 0.86
        case .high: return 0.96
        }
    }
}

enum PrintColorMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case color
    case grayscale

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .color: return "Цветная"
        case .grayscale: return "Чёрно-белая"
        }
    }

    var escprColorCode: UInt8 {
        switch self {
        case .color: return 0x00
        case .grayscale: return 0x01
        }
    }
}

enum MarginMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case standard
    case borderless

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return "С полями (3 мм)"
        case .borderless: return "Без полей"
        }
    }
}

enum PagesPerSheet: Int, Codable, Sendable, CaseIterable, Identifiable {
    case one = 1
    case two = 2
    case four = 4

    var id: Int { rawValue }

    var displayName: String {
        switch self {
        case .one: return "1 на лист"
        case .two: return "2 на лист"
        case .four: return "4 на лист (коллаж)"
        }
    }
}

enum PageOrientation: String, Codable, Sendable, CaseIterable, Identifiable {
    case auto
    case portrait
    case landscape

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Авто"
        case .portrait: return "Книжная"
        case .landscape: return "Альбомная"
        }
    }
}

enum ContentScaleMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case fit
    case fill

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fit: return "Вписать"
        case .fill: return "Заполнить"
        }
    }
}

enum PageRangeSelection: String, Codable, Sendable, CaseIterable, Identifiable {
    case all
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: return "Все страницы"
        case .custom: return "Диапазон"
        }
    }
}

struct PrintSettings: Codable, Sendable, Equatable {
    var paperSize: PaperSize = .a4
    var mediaType: MediaType = .plain
    var quality: PrintQuality = .normal
    var colorMode: PrintColorMode = .color
    var marginMode: MarginMode = .standard
    var pagesPerSheet: PagesPerSheet = .one
    var orientation: PageOrientation = .auto
    var scaleMode: ContentScaleMode = .fit
    var rotationDegrees: Int = 0
    var copies: Int = 1
    var pageRangeSelection: PageRangeSelection = .all
    var customPageRange: String = ""
    var transportMode: PrintTransportMode = .auto
    var useESCPiRasterMode: Bool = false

    var effectiveBorderless: Bool {
        marginMode == .borderless
    }

    var summaryLine: String {
        let color = colorMode == .color ? "Цвет" : "Ч/Б"
        let margin = marginMode == .borderless ? "без полей" : "с полями"
        return "\(paperSize.shortName) · \(quality.shortName) · \(color) · \(margin)"
    }

    static func parsePageIndices(rangeString: String, totalPages: Int) -> [Int] {
        guard totalPages > 0 else { return [] }
        let trimmed = rangeString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Array(0..<totalPages) }

        var result = Set<Int>()
        let parts = trimmed.split(separator: ",")
        for part in parts {
            let token = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.contains("-") {
                let bounds = token.split(separator: "-", maxSplits: 1).map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if bounds.count == 2,
                   let start = Int(bounds[0]),
                   let end = Int(bounds[1]) {
                    let lo = max(1, min(start, end))
                    let hi = min(totalPages, max(start, end))
                    if lo <= hi {
                        for page in lo...hi {
                            result.insert(page - 1)
                        }
                    }
                }
            } else if let single = Int(token), single >= 1, single <= totalPages {
                result.insert(single - 1)
            }
        }
        return result.isEmpty ? Array(0..<totalPages) : result.sorted()
    }
}

struct PrintPreset: Identifiable, Codable, Sendable, Equatable {
    var id: UUID
    var name: String
    var iconName: String
    var settings: PrintSettings
    var isBuiltIn: Bool

    static let builtInDefaults: [PrintPreset] = [
        PrintPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID(),
            name: "Документ Ч/Б A4",
            iconName: "doc.text",
            settings: PrintSettings(
                paperSize: .a4,
                mediaType: .plain,
                quality: .normal,
                colorMode: .grayscale,
                marginMode: .standard,
                pagesPerSheet: .one,
                orientation: .auto,
                scaleMode: .fit,
                copies: 1
            ),
            isBuiltIn: true
        ),
        PrintPreset(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222") ?? UUID(),
            name: "Фото 10×15 без полей",
            iconName: "photo.on.rectangle.angled",
            settings: PrintSettings(
                paperSize: .photo10x15,
                mediaType: .premiumGlossy,
                quality: .high,
                colorMode: .color,
                marginMode: .borderless,
                pagesPerSheet: .one,
                orientation: .auto,
                scaleMode: .fill,
                copies: 1
            ),
            isBuiltIn: true
        ),
        PrintPreset(
            id: UUID(uuidString: "33333333-3333-3333-3333-333333333333") ?? UUID(),
            name: "Коллаж 4 фото на A4",
            iconName: "square.grid.2x2",
            settings: PrintSettings(
                paperSize: .a4,
                mediaType: .photoGlossy,
                quality: .high,
                colorMode: .color,
                marginMode: .standard,
                pagesPerSheet: .four,
                orientation: .portrait,
                scaleMode: .fill,
                copies: 1
            ),
            isBuiltIn: true
        )
    ]
}
