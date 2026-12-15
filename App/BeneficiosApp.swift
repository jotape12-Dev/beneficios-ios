import SwiftUI
import BeneficiosCore

@main
struct BeneficiosApp: App {
    @State private var root = RootViewModel.live()

    var body: some Scene {
        WindowGroup {
            RootView(root: root)
        }
    }
}
