import SwiftUI

@main
struct MusicBridgeCoreApp: App {
    @StateObject private var controller = MusicController.shared
    @StateObject private var network = NetworkEngine.shared

    init() {
        NetworkEngine.shared.start()
    }

    var body: some Scene {
        MenuBarExtra("metoo", systemImage: "music.note.house.fill") {
            MenuBarView(controller: controller, network: network)
        }
        .menuBarExtraStyle(.window)
    }
}
