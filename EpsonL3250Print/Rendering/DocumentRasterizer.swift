import CoreGraphics
import Foundation
import PDFKit
import UIKit

/// Нативный движок растеризации и компоновки (CoreGraphics + UIGraphicsImageRenderer + PDFKit)
struct DocumentRasterizer: Sendable {

    func countSourcePages(for source: PrintContentSource) -> Int {
        switch source {
        case .images(let list):
            return max(1, list.count)
        case .pdf(let data):
            return max(1, PDFDocument(data: data)?.pageCount ?? 1)
        case .plainText(let text):
            return max(1, paginatePlainText(text, pageSize: CGSize(width: 595, height: 842)).count)
        case .nozzleTestPage:
            return 1
        }
    }

    func effectiveSheetCount(for item: PrintDocumentItem, settings: PrintSettings) -> Int {
        let selectedIndices = selectedSourceIndices(for: item, settings: settings)
        let perSheet = max(1, settings.pagesPerSheet.rawValue)
        return max(1, Int(ceil(Double(selectedIndices.count) / Double(perSheet))))
    }

    func renderPreviewSheetCGImage(
        item: PrintDocumentItem,
        sheetIndex: Int,
        settings: PrintSettings,
        maxDimension: CGFloat = 1100
    ) -> CGImage? {
        renderPreviewSheet(
            item: item,
            sheetIndex: sheetIndex,
            settings: settings,
            maxDimension: maxDimension
        )?.cgImage
    }

    func renderPreviewSheet(
        item: PrintDocumentItem,
        sheetIndex: Int,
        settings: PrintSettings,
        maxDimension: CGFloat = 1100
    ) -> UIImage? {
        let selectedIndices = selectedSourceIndices(for: item, settings: settings)
        guard !selectedIndices.isEmpty else { return nil }

        let perSheet = settings.pagesPerSheet.rawValue
        let start = sheetIndex * perSheet
        guard start < selectedIndices.count else { return nil }
        let slice = Array(selectedIndices[start..<min(start + perSheet, selectedIndices.count)])

        let sourceImages = slice.compactMap { renderSourcePage(item.source, pageIndex: $0, targetLongEdge: maxDimension) }
        guard !sourceImages.isEmpty else { return nil }

        let isLandscape = resolveSheetLandscape(settings: settings, sampleImage: sourceImages[0])
        let basePaper = settings.paperSize.pixelSize(dpi: 150, landscape: isLandscape)
        let scale = min(maxDimension / max(basePaper.width, basePaper.height), 1.0)
        let canvasSize = CGSize(
            width: max(120, (basePaper.width * scale).rounded()),
            height: max(120, (basePaper.height * scale).rounded())
        )

        return composeSheet(
            sourceImages: sourceImages,
            canvasSize: canvasSize,
            dpi: 150 * scale,
            settings: settings
        )
    }

    func rasterizeAllSheetsForPrint(
        item: PrintDocumentItem,
        settings: PrintSettings,
        onPageProgress: @Sendable (Int, Int) -> Void
    ) throws -> [CGImage] {
        let selectedIndices = selectedSourceIndices(for: item, settings: settings)
        guard !selectedIndices.isEmpty else {
            throw PrinterNetworkError.emptyPrintDocument
        }

        let perSheet = settings.pagesPerSheet.rawValue
        let sheetCount = Int(ceil(Double(selectedIndices.count) / Double(perSheet)))
        let dpi = settings.quality.dpi
        var renderedSheets: [CGImage] = []
        renderedSheets.reserveCapacity(sheetCount)

        for sheetIdx in 0..<sheetCount {
            if Task.isCancelled {
                throw PrinterNetworkError.cancelled
            }
            onPageProgress(sheetIdx + 1, sheetCount)

            let start = sheetIdx * perSheet
            let slice = Array(selectedIndices[start..<min(start + perSheet, selectedIndices.count)])
            let targetLongEdge = CGFloat(max(
                settings.paperSize.pixelSize(dpi: dpi).width,
                settings.paperSize.pixelSize(dpi: dpi).height
            ))

            let sourceImages = slice.compactMap { renderSourcePage(item.source, pageIndex: $0, targetLongEdge: targetLongEdge) }
            guard !sourceImages.isEmpty else { continue }

            let isLandscape = resolveSheetLandscape(settings: settings, sampleImage: sourceImages[0])
            let canvasSize = settings.paperSize.pixelSize(dpi: dpi, landscape: isLandscape)

            if let sheetImage = composeSheet(
                sourceImages: sourceImages,
                canvasSize: canvasSize,
                dpi: CGFloat(dpi),
                settings: settings
            ), let cg = sheetImage.cgImage {
                renderedSheets.append(cg)
            }
        }

        guard !renderedSheets.isEmpty else {
            throw PrinterNetworkError.emptyPrintDocument
        }
        return renderedSheets
    }

    // MARK: - Sheet Composition

    private func composeSheet(
        sourceImages: [UIImage],
        canvasSize: CGSize,
        dpi: CGFloat,
        settings: PrintSettings
    ) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        let composed = renderer.image { context in
            let cgCtx = context.cgContext
            UIColor.white.setFill()
            cgCtx.fill(CGRect(origin: .zero, size: canvasSize))

            let marginPx: CGFloat = settings.effectiveBorderless ? -(min(canvasSize.width, canvasSize.height) * 0.015) : (3.0 / 25.4) * dpi
            let printableRect = CGRect(
                x: marginPx,
                y: marginPx,
                width: canvasSize.width - marginPx * 2,
                height: canvasSize.height - marginPx * 2
            )

            let cellRects = layoutCellRects(
                in: printableRect,
                pagesPerSheet: settings.pagesPerSheet,
                gutter: settings.effectiveBorderless ? 0 : (3.0 / 25.4) * dpi
            )

            for (idx, image) in sourceImages.enumerated() where idx < cellRects.count {
                let rotated = rotateImage(image, degrees: settings.rotationDegrees)
                let cell = cellRects[idx]

                cgCtx.saveGState()
                cgCtx.clip(to: cell)

                let drawRect = aspectRect(
                    for: rotated.size,
                    in: cell,
                    scaleMode: settings.scaleMode
                )
                rotated.draw(in: drawRect)
                cgCtx.restoreGState()
            }
        }

        if settings.colorMode == .grayscale {
            return convertToGrayscale(composed) ?? composed
        }
        return composed
    }

    private func layoutCellRects(in rect: CGRect, pagesPerSheet: PagesPerSheet, gutter: CGFloat) -> [CGRect] {
        switch pagesPerSheet {
        case .one:
            return [rect]
        case .two:
            if rect.width >= rect.height {
                let w = (rect.width - gutter) / 2
                return [
                    CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height),
                    CGRect(x: rect.minX + w + gutter, y: rect.minY, width: w, height: rect.height)
                ]
            } else {
                let h = (rect.height - gutter) / 2
                return [
                    CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h),
                    CGRect(x: rect.minX, y: rect.minY + h + gutter, width: rect.width, height: h)
                ]
            }
        case .four:
            let w = (rect.width - gutter) / 2
            let h = (rect.height - gutter) / 2
            return [
                CGRect(x: rect.minX, y: rect.minY, width: w, height: h),
                CGRect(x: rect.minX + w + gutter, y: rect.minY, width: w, height: h),
                CGRect(x: rect.minX, y: rect.minY + h + gutter, width: w, height: h),
                CGRect(x: rect.minX + w + gutter, y: rect.minY + h + gutter, width: w, height: h)
            ]
        }
    }

    private func aspectRect(for imageSize: CGSize, in bounds: CGRect, scaleMode: ContentScaleMode) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let widthRatio = bounds.width / imageSize.width
        let heightRatio = bounds.height / imageSize.height
        let ratio = (scaleMode == .fit) ? min(widthRatio, heightRatio) : max(widthRatio, heightRatio)
        let targetW = imageSize.width * ratio
        let targetH = imageSize.height * ratio
        return CGRect(
            x: bounds.midX - targetW / 2,
            y: bounds.midY - targetH / 2,
            width: targetW,
            height: targetH
        )
    }

    private func resolveSheetLandscape(settings: PrintSettings, sampleImage: UIImage) -> Bool {
        switch settings.orientation {
        case .portrait: return false
        case .landscape: return true
        case .auto:
            let rotated = rotateImage(sampleImage, degrees: settings.rotationDegrees)
            if settings.pagesPerSheet == .two {
                return true
            }
            return rotated.size.width > rotated.size.height
        }
    }

    private func selectedSourceIndices(for item: PrintDocumentItem, settings: PrintSettings) -> [Int] {
        let total = max(1, item.pageCount)
        switch settings.pageRangeSelection {
        case .all:
            return Array(0..<total)
        case .custom:
            return PrintSettings.parsePageIndices(rangeString: settings.customPageRange, totalPages: total)
        }
    }

    // MARK: - Source Page Renderers

    private func renderSourcePage(_ source: PrintContentSource, pageIndex: Int, targetLongEdge: CGFloat) -> UIImage? {
        switch source {
        case .images(let imagesData):
            guard pageIndex < imagesData.count else { return nil }
            return UIImage(data: imagesData[pageIndex])

        case .pdf(let pdfData):
            guard let doc = PDFDocument(data: pdfData),
                  let page = doc.page(at: pageIndex) else { return nil }
            let box = page.bounds(for: .mediaBox)
            guard box.width > 0, box.height > 0 else { return nil }
            let scale = targetLongEdge / max(box.width, box.height)
            let renderSize = CGSize(width: (box.width * scale).rounded(), height: (box.height * scale).rounded())

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: renderSize, format: format)
            return renderer.image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: renderSize))
                ctx.cgContext.translateBy(x: 0, y: renderSize.height)
                ctx.cgContext.scaleBy(x: scale, y: -scale)
                ctx.cgContext.translateBy(x: -box.origin.x, y: -box.origin.y)
                page.draw(with: .mediaBox, to: ctx.cgContext)
            }

        case .plainText(let text):
            let pageSize = CGSize(width: 1240, height: 1754)
            let chunks = paginatePlainText(text, pageSize: pageSize)
            guard pageIndex < chunks.count else { return nil }
            return renderTextPageImage(chunks[pageIndex], pageSize: pageSize, pageNumber: pageIndex + 1, totalPages: chunks.count)

        case .nozzleTestPage(let printerName, let printerIP):
            return generateNozzleTestImage(
                size: CGSize(width: 1488, height: 2104),
                printerName: printerName,
                printerIP: printerIP
            )
        }
    }

    private func paginatePlainText(_ text: String, pageSize: CGSize) -> [String] {
        let cleaned = text.isEmpty ? " " : text
        let charsPerPage = 2400
        var pages: [String] = []
        var start = cleaned.startIndex
        while start < cleaned.endIndex {
            let end = cleaned.index(start, offsetBy: charsPerPage, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
            pages.append(String(cleaned[start..<end]))
            start = end
        }
        return pages.isEmpty ? [" "] : pages
    }

    private func renderTextPageImage(_ text: String, pageSize: CGSize, pageNumber: Int, totalPages: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: pageSize, format: format)
        return renderer.image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: pageSize))

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 8
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 28, weight: .regular),
                .foregroundColor: UIColor.black,
                .paragraphStyle: paragraph
            ]
            let insetRect = CGRect(x: 90, y: 90, width: pageSize.width - 180, height: pageSize.height - 200)
            (text as NSString).draw(in: insetRect, withAttributes: attrs)

            let footer = "Страница \(pageNumber) из \(totalPages)"
            let footerAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 20, weight: .medium),
                .foregroundColor: UIColor.darkGray
            ]
            (footer as NSString).draw(at: CGPoint(x: 90, y: pageSize.height - 76), withAttributes: footerAttrs)
        }
    }

    func generateNozzleTestImage(size: CGSize, printerName: String, printerIP: String) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { context in
            let cg = context.cgContext
            UIColor.white.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            let margin: CGFloat = size.width * 0.07
            let contentWidth = size.width - margin * 2

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size.width * 0.036, weight: .bold),
                .foregroundColor: UIColor.black
            ]
            ("Тест дюз и цветопередачи CMYK — \(printerName)" as NSString).draw(
                at: CGPoint(x: margin, y: margin),
                withAttributes: titleAttrs
            )

            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ru_RU")
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: size.width * 0.02, weight: .regular),
                .foregroundColor: UIColor.darkGray
            ]
            ("IP: \(printerIP)   •   Протокол: ESC/P-R   •   Дата: \(formatter.string(from: Date()))" as NSString).draw(
                at: CGPoint(x: margin, y: margin + size.width * 0.055),
                withAttributes: subAttrs
            )

            let channelDefs: [(name: String, color: UIColor)] = [
                ("BLACK (BK)", UIColor.black),
                ("CYAN (C)", UIColor(red: 0.0, green: 0.68, blue: 0.94, alpha: 1.0)),
                ("MAGENTA (M)", UIColor(red: 0.93, green: 0.0, blue: 0.55, alpha: 1.0)),
                ("YELLOW (Y)", UIColor(red: 1.0, green: 0.88, blue: 0.0, alpha: 1.0))
            ]

            var currentY = margin + size.width * 0.12
            let bandHeight = size.height * 0.14

            for (name, color) in channelDefs {
                let labelAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: size.width * 0.022, weight: .semibold),
                    .foregroundColor: UIColor.black
                ]
                (name as NSString).draw(at: CGPoint(x: margin, y: currentY), withAttributes: labelAttrs)

                let barY = currentY + size.width * 0.035
                let barH = bandHeight * 0.42
                let steps = 5
                let stepW = (contentWidth * 0.52) / CGFloat(steps)
                for step in 0..<steps {
                    let alpha = 1.0 - (CGFloat(step) * 0.18)
                    color.withAlphaComponent(alpha).setFill()
                    cg.fill(CGRect(x: margin + CGFloat(step) * stepW, y: barY, width: stepW - 4, height: barH))
                }

                let gridX = margin + contentWidth * 0.56
                let gridW = contentWidth * 0.44
                let stepsCount = 12
                let segW = gridW / CGFloat(stepsCount)
                cg.setStrokeColor(color.cgColor)
                cg.setLineWidth(max(2.0, size.width * 0.0022))

                for row in 0..<4 {
                    for s in 0..<stepsCount {
                        let x0 = gridX + CGFloat(s) * segW
                        let y0 = barY + CGFloat(row) * (barH / 4.0) + CGFloat(s % 3) * 5.0
                        cg.move(to: CGPoint(x: x0 + 2, y: y0))
                        cg.addLine(to: CGPoint(x: x0 + segW - 4, y: y0))
                    }
                }
                cg.strokePath()

                currentY += bandHeight + size.height * 0.03
            }

            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(2)
            cg.stroke(CGRect(x: margin, y: size.height - margin - size.height * 0.1, width: contentWidth, height: size.height * 0.08))
            let footAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size.width * 0.02, weight: .regular),
                .foregroundColor: UIColor.darkGray
            ]
            ("Если в цветных линиях есть пропуски, выполните прочистку печатающей головки на Epson L3250." as NSString).draw(
                at: CGPoint(x: margin + 20, y: size.height - margin - size.height * 0.07),
                withAttributes: footAttrs
            )
        }
    }

    // MARK: - Image Transforms

    private func rotateImage(_ image: UIImage, degrees: Int) -> UIImage {
        let normalized = ((degrees % 360) + 360) % 360
        guard normalized != 0 else { return image }

        let radians = CGFloat(normalized) * .pi / 180.0
        let swapAxes = (normalized == 90 || normalized == 270)
        let newSize = swapAxes
            ? CGSize(width: image.size.height, height: image.size.width)
            : image.size

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { ctx in
            ctx.cgContext.translateBy(x: newSize.width / 2, y: newSize.height / 2)
            ctx.cgContext.rotate(by: radians)
            image.draw(in: CGRect(
                x: -image.size.width / 2,
                y: -image.size.height / 2,
                width: image.size.width,
                height: image.size.height
            ))
        }
    }

    private func convertToGrayscale(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width
        let height = cg.height
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let grayCG = ctx.makeImage() else { return nil }
        return UIImage(cgImage: grayCG)
    }
}
