import SwiftUI
import Network

@main
struct GlocApp: App {
    @StateObject private var engine = LocationEngine()

    init() { LocalNetwork.ask() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(engine)
                .preferredColorScheme(.dark)
        }
    }
}

/// Browsing for a Bonjour service makes iOS show the Local Network permission prompt, and lists the app in
/// Settings > Privacy & Security > Local Network. Without that permission the connection to the phone is cut.
enum LocalNetwork {
    private static var browser: NWBrowser?

    static func ask() {
        let params = NWParameters()
        params.includePeerToPeer = true
        let b = NWBrowser(for: .bonjour(type: "_gloc._tcp", domain: nil), using: params)
        b.stateUpdateHandler = { _ in }
        b.browseResultsChangedHandler = { _, _ in }
        b.start(queue: .main)
        browser = b
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            b.cancel()
            browser = nil
        }
    }
}
