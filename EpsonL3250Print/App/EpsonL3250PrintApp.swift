import SwiftUI

@main
struct EpsonL3250PrintApp: App {
    @State private var viewModel = AppViewModel()

    var body: some Scene {
        WindowGroup {
            RootTabView(viewModel: viewModel)
                .onOpenURL { url in
                    viewModel.handleIncomingURL(url)
                }
                .task {
                    await viewModel.bootstrapOnLaunch()
                }
        }
    }
}
