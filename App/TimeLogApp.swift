import SwiftUI
import SwiftData

@main
struct TimeLogApp: App {
    let container = ModelContainerFactory.makeShared()

    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
        .modelContainer(container)
    }
}
