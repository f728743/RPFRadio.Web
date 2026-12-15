import SwiftUI

@main
struct ImporterApp: App {
    @State private var session = ImportSession()

    var body: some Scene {
        WindowGroup { ImportView(session: session) }
    }
}
