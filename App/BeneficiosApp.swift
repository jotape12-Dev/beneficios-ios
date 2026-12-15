import SwiftUI
import BeneficiosCore

@main
struct BeneficiosApp: App {
    @State private var boot = RootViewModel.live()

    var body: some Scene {
        WindowGroup {
            switch boot {
            case .success(let root):
                RootView(root: root)
            case .failure(let error):
                ConfigErrorView(error: error)
            }
        }
    }
}
