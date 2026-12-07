import SwiftUI
import UIKit

struct PrintPreviewCanvas: View {
    let previewImage: UIImage?
    let isRendering: Bool
    let settings: PrintSettings
    let currentSheet: Int
    let totalSheets: Int
    let onPreviousSheet: () -> Void
    let onNextSheet: () -> Void
    let onRotate: () -> Void
    let onToggleScaleMode: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                if let uiImage = previewImage {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.12), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 8)
                        .padding(10)
                        .transition(.opacity)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.85))
                        .aspectRatio(settings.paperSize.widthMM / settings.paperSize.heightMM, contentMode: .fit)
                        .overlay {
                            ProgressView("Подготовка макета…")
                                .font(.caption)
                        }
                        .padding(10)
                }

                if isRendering {
                    ProgressView()
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 320)

            HStack(spacing: 10) {
                Button(action: onRotate) {
                    Label("Повернуть", systemImage: "rotate.right")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .liquidGlassSurface(cornerRadius: 14, intensity: .subtle)

                Button(action: onToggleScaleMode) {
                    Label(
                        settings.scaleMode == .fit ? "Вписать" : "Заполнить",
                        systemImage: settings.scaleMode == .fit ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                    )
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .liquidGlassSurface(cornerRadius: 14, intensity: .subtle)

                Spacer()

                if totalSheets > 1 {
                    HStack(spacing: 6) {
                        Button(action: onPreviousSheet) {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.bold))
                                .frame(width: 28, height: 28)
                        }
                        .disabled(currentSheet <= 0)

                        Text("\(currentSheet + 1) / \(totalSheets)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .frame(minWidth: 38)

                        Button(action: onNextSheet) {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .frame(width: 28, height: 28)
                        }
                        .disabled(currentSheet >= totalSheets - 1)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .liquidGlassSurface(cornerRadius: 14, intensity: .subtle)
                }
            }

            if settings.marginMode == .borderless && !settings.paperSize.supportsBorderlessOnL3250 {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                    Text("Epson L3250 аппаратно печатает без полей на фотобумаге 10×15 см. Для \(settings.paperSize.shortName) возможны тонкие поля.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
        }
        .padding(14)
        .liquidGlassSurface(cornerRadius: 26, intensity: .regular)
    }
}
