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

    /// Opens a real connection to the phone's own tunnel address. This is what makes iOS show the permission
    /// prompt when it has not been answered yet, and it tells us whether the connection works at all.
    /// Returns nil when reachable, otherwise a plain-language reason.
    static func probe(host: String, port: UInt16 = 62078) async -> String? {
        await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            let lock = NSLock()
            var done = false
            func finish(_ r: String?) {
                lock.lock(); defer { lock.unlock() }
                if done { return }
                done = true
                conn.cancel()
                cont.resume(returning: r)
            }
            conn.stateUpdateHandler = { st in
                switch st {
                case .ready: finish(nil)
                case .failed(let e): finish("\(e)")
                case .waiting(let e): finish("waiting: \(e)")
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 25) { finish("timed out") }
        }
    }
}
