import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case print = "Печать"
    case printer = "Принтер"
    case history = "История"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .print: return "printer.filled.and.paper"
        case .printer: return "wifi.router"
        case .history: return "clock.arrow.trianglehead.counterclockwise.rotate.90"
        }
    }
}

struct RootTabView: View {
    @Bindable var viewModel: AppViewModel
    @Namespace private var tabNamespace

    var body: some View {
        ZStack(alignment: .bottom) {
            LiquidGlassBackdrop()
                .ignoresSafeArea()

            Group {
                switch viewModel.selectedTab {
                case .print:
                    PrintWorkspaceView(viewModel: viewModel)
                case .printer:
                    PrinterDashboardView(viewModel: viewModel)
                case .history:
                    PrintHistoryView(viewModel: viewModel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: 84)
            }

            floatingTabBar
                .padding(.horizontal, 20)
                .padding(.bottom, 8)

            if viewModel.isPrintingOverlayVisible {
                PrintProgressOverlay(
                    phase: viewModel.jobPhase,
                    printerName: viewModel.activePrinter?.displayTitle ?? "Epson L3250",
                    onCancel: {
                        viewModel.cancelActivePrintJob()
                    },
                    onDismiss: {
                        viewModel.dismissPrintOverlay()
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .zIndex(50)
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.84), value: viewModel.selectedTab)
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: viewModel.isPrintingOverlayVisible)
        .alert("Уведомление", isPresented: Binding(
            get: { viewModel.alertMessage != nil },
            set: { if !$0 { viewModel.alertMessage = nil } }
        )) {
            Button("Понятно", role: .cancel) {
                viewModel.alertMessage = nil
            }
        } message: {
            Text(viewModel.alertMessage ?? "")
        }
        .sensoryFeedback(.selection, trigger: viewModel.selectedTab)
    }

    private var floatingTabBar: some View {
        HStack(spacing: 6) {
            ForEach(AppTab.allCases) { tab in
                let isSelected = viewModel.selectedTab == tab
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                        viewModel.selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 16, weight: isSelected ? .semibold : .medium))
                        Text(tab.rawValue)
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.75))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 8)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.accentColor.opacity(0.16))
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1)
                                )
                                .matchedGeometryEffect(id: "ActiveTabCapsule", in: tabNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .liquidGlassSurface(cornerRadius: 30, intensity: .prominent)
    }
}
