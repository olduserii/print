import CoreGraphics
import Foundation
import UIKit

/// Генератор нативного бинарного потока ESC/P-R и совместимых растровых команд `ESC i` для Epson EcoTank L3250
struct ESCPRStreamEncoder: Sendable {

    func encodeJob(
        pages: [CGImage],
        settings: PrintSettings,
        jobName: String
    ) throws -> Data {
        guard !pages.isEmpty else {
            throw PrinterNetworkError.emptyPrintDocument
        }

        var stream = Data()
        stream.reserveCapacity(pages.count * 260_000)

        stream.append(contentsOf: Self.ejlHeaderBytes())

        if settings.useESCPiRasterMode {
            stream.append(contentsOf: Self.escPRemoteInitBytes(settings: settings))
            for _ in 0..<max(1, settings.copies) {
                for pageImage in pages {
                    let pageData = encodeESCPiRasterPage(image: pageImage, settings: settings)
                    stream.append(pageData)
                }
            }
            stream.append(contentsOf: Self.ejlFooterBytes())
            return stream
        }

        stream.append(contentsOf: Self.enterESCPRModeBytes())
        stream.append(buildSetQualityPacket(settings: settings))

        let firstSize = CGSize(width: pages[0].width, height: pages[0].height)
        stream.append(buildSetJobPacket(settings: settings, pagePixelSize: firstSize))

        for _ in 0..<max(1, settings.copies) {
            for pageImage in pages {
                stream.append(buildStartPagePacket())

                let jpegData = try encodeJPEGPayload(
                    from: pageImage,
                    compressionQuality: settings.quality.jpegCompressionQuality
                )

                stream.append(
                    buildSendImageDataPacket(
                        width: UInt32(pageImage.width),
                        height: UInt32(pageImage.height),
                        jpegPayload: jpegData
                    )
                )

                stream.append(buildEndPagePacket())
            }
        }

        stream.append(buildEndJobPacket())
        stream.append(contentsOf: Self.ejlFooterBytes())

        return stream
    }

    // MARK: - ESC/P-R Packet Builders

    private static func ejlHeaderBytes() -> [UInt8] {
        var bytes: [UInt8] = [0x1B, 0x01]
        bytes.append(contentsOf: "@EJL 1284.4\n@EJL     \n".utf8)
        bytes.append(contentsOf: [0x1B, 0x40])
        return bytes
    }

    private static func ejlFooterBytes() -> [UInt8] {
        var bytes: [UInt8] = [0x1B, 0x40]
        bytes.append(contentsOf: [0x1B, 0x01])
        bytes.append(contentsOf: "@EJL 1284.4\n@EJL     \n".utf8)
        return bytes
    }

    private static func enterESCPRModeBytes() -> [UInt8] {
        var bytes: [UInt8] = [0x1B, 0x28, 0x52, 0x08, 0x00, 0x00]
        bytes.append(contentsOf: "REMOTE1".utf8)
        bytes.append(contentsOf: [0x1B, 0x00, 0x00, 0x00])
        bytes.append(contentsOf: [0x1B, 0x40])
        return bytes
    }

    private static func escPRemoteInitBytes(settings: PrintSettings) -> [UInt8] {
        var bytes: [UInt8] = [0x1B, 0x28, 0x47, 0x01, 0x00, 0x01]
        bytes.append(contentsOf: [0x1B, 0x28, 0x55, 0x05, 0x00, 0x10, 0x10, 0x10, 0x40, 0x0B])
        let colorFlag: UInt8 = settings.colorMode == .grayscale ? 0x01 : 0x02
        bytes.append(contentsOf: [0x1B, 0x28, 0x4B, 0x02, 0x00, 0x00, colorFlag])
        return bytes
    }

    private func makeESCPRPacket(classByte: UInt8, tag: String, body: Data) -> Data {
        var packet = Data()
        packet.append(0x1B)
        packet.append(classByte)
        var lengthLE = UInt32(body.count).littleEndian
        withUnsafeBytes(of: &lengthLE) { packet.append(contentsOf: $0) }
        packet.append(contentsOf: tag.utf8.prefix(4))
        packet.append(body)
        return packet
    }

    private func buildSetQualityPacket(settings: PrintSettings) -> Data {
        var body = Data()
        body.append(settings.mediaType.escprMediaCode)
        body.append(settings.quality.escprQualityCode)
        body.append(settings.colorMode.escprColorCode)
        body.append(0x00)
        body.append(0x00)
        body.append(0x00)
        body.append(0x01)
        body.append(0x00)
        body.append(0x00)
        return makeESCPRPacket(classByte: 0x63, tag: "setq", body: body)
    }

    private func buildSetJobPacket(settings: PrintSettings, pagePixelSize: CGSize) -> Data {
        let dpi = Double(settings.quality.dpi)
        let paperWidthDots = UInt32(((settings.paperSize.widthMM / 25.4) * dpi).rounded())
        let paperHeightDots = UInt32(((settings.paperSize.heightMM / 25.4) * dpi).rounded())

        let marginDots: Int32 = settings.effectiveBorderless ? 0 : Int32(((3.0 / 25.4) * dpi).rounded())
        let printableW = UInt32(max(1, Int(pagePixelSize.width)))
        let printableH = UInt32(max(1, Int(pagePixelSize.height)))

        var body = Data()
        appendLE(paperWidthDots, to: &body)
        appendLE(paperHeightDots, to: &body)
        appendLE(marginDots, to: &body)
        appendLE(marginDots, to: &body)
        appendLE(printableW, to: &body)
        appendLE(printableH, to: &body)
        body.append(settings.paperSize.escprPaperCode)
        body.append(settings.effectiveBorderless ? 0x01 : 0x00)
        body.append(dpi >= 360 ? 0x01 : 0x00)
        return makeESCPRPacket(classByte: 0x63, tag: "setj", body: body)
    }

    private func buildStartPagePacket() -> Data {
        makeESCPRPacket(classByte: 0x63, tag: "sttp", body: Data())
    }

    private func buildSendImageDataPacket(width: UInt32, height: UInt32, jpegPayload: Data) -> Data {
        var body = Data()
        appendLE(UInt16(0), to: &body)
        appendLE(UInt16(0), to: &body)
        appendLE(UInt16(min(width, UInt32(UInt16.max))), to: &body)
        appendLE(UInt16(min(height, UInt32(UInt16.max))), to: &body)
        body.append(0x02)
        body.append(0x00)
        appendLE(UInt32(jpegPayload.count), to: &body)
        body.append(jpegPayload)
        return makeESCPRPacket(classByte: 0x64, tag: "dsnd", body: body)
    }

    private func buildEndPagePacket() -> Data {
        var body = Data()
        body.append(0x00)
        return makeESCPRPacket(classByte: 0x63, tag: "endp", body: body)
    }

    private func buildEndJobPacket() -> Data {
        makeESCPRPacket(classByte: 0x63, tag: "endj", body: Data())
    }

    // MARK: - ESC i Raster Band Fallback Encoder

    private func encodeESCPiRasterPage(image: CGImage, settings: PrintSettings) -> Data {
        let width = image.width
        let height = image.height
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var rgba = [UInt8](repeating: 255, count: height * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        if let ctx = CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) {
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        var pageData = Data()
        let byteWidth = (width + 7) / 8
        let bandHeight = 24
        let channels: [UInt8] = settings.colorMode == .grayscale ? [0x00] : [0x00, 0x02, 0x01, 0x04]

        var y = 0
        while y < height {
            let rowsInBand = min(bandHeight, height - y)

            var advanceLE = UInt16(rowsInBand).littleEndian
            pageData.append(contentsOf: [0x1B, 0x28, 0x76, 0x02, 0x00])
            withUnsafeBytes(of: &advanceLE) { pageData.append(contentsOf: $0) }

            for channel in channels {
                var rawPlane = [UInt8](repeating: 0, count: byteWidth * rowsInBand)
                for rowOffset in 0..<rowsInBand {
                    let srcY = y + rowOffset
                    for x in 0..<width {
                        let px = srcY * bytesPerRow + x * 4
                        let r = Int(rgba[px])
                        let g = Int(rgba[px + 1])
                        let b = Int(rgba[px + 2])

                        let inkActive: Bool
                        switch channel {
                        case 0x00:
                            let lum = (299 * r + 587 * g + 114 * b) / 1000
                            inkActive = lum < 128
                        case 0x02:
                            inkActive = (255 - r) > 120 && r < g && r < b
                        case 0x01:
                            inkActive = (255 - g) > 120 && g < r && g < b
                        default:
                            inkActive = (255 - b) > 120 && b < r && b < g
                        }

                        if inkActive {
                            let idx = rowOffset * byteWidth + (x >> 3)
                            rawPlane[idx] |= (0x80 >> (x & 7))
                        }
                    }
                }

                let compressed = packBitsCompress(rawPlane)
                pageData.append(0x1B)
                pageData.append(0x69)
                pageData.append(channel)
                pageData.append(0x01)
                pageData.append(0x01)
                var nLE = UInt16(byteWidth).littleEndian
                var mLE = UInt16(rowsInBand).littleEndian
                withUnsafeBytes(of: &nLE) { pageData.append(contentsOf: $0) }
                withUnsafeBytes(of: &mLE) { pageData.append(contentsOf: $0) }
                pageData.append(contentsOf: compressed)
            }

            y += rowsInBand
        }

        pageData.append(0x0C)
        return pageData
    }

    private func packBitsCompress(_ input: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(input.count)
        var i = 0
        while i < input.count {
            var runLength = 1
            while i + runLength < input.count && runLength < 128 && input[i + runLength] == input[i] {
                runLength += 1
            }
            if runLength >= 3 {
                output.append(UInt8(bitPattern: Int8(1 - runLength)))
                output.append(input[i])
                i += runLength
            } else {
                let start = i
                var literalLength = 0
                while i < input.count && literalLength < 128 {
                    if i + 2 < input.count && input[i] == input[i + 1] && input[i] == input[i + 2] {
                        break
                    }
                    i += 1
                    literalLength += 1
                }
                output.append(UInt8(literalLength - 1))
                output.append(contentsOf: input[start..<(start + literalLength)])
            }
        }
        return output
    }

    private func encodeJPEGPayload(from cgImage: CGImage, compressionQuality: CGFloat) throws -> Data {
        let uiImage = UIImage(cgImage: cgImage)
        guard let data = uiImage.jpegData(compressionQuality: compressionQuality) else {
            throw PrinterNetworkError.tcpTransmissionFailed("Не удалось сжать растровую страницу в JPEG.")
        }
        return data
    }

    private func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
