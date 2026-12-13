import SwiftUI
import Network
import CFNetwork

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

    /// True when the phone currently has a VPN-style network interface up (LocalDevVPN creates one).
    static func vpnLooksActive() -> Bool {
        guard let raw = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
              let scoped = raw["__SCOPED__"] as? [String: Any] else { return false }
        return scoped.keys.contains { k in
            ["tap", "tun", "ppp", "ipsec"].contains { k.lowercased().contains($0) }
        }
    }

    /// Opens a real connection to the phone's own tunnel address. This is what makes iOS show the permission
    /// prompt when it has not been answered yet, and it tells us whether the connection works at all.
    /// Returns nil when reachable, otherwise a plain-language reason.
    static func probe(host: String, port: UInt16 = 62078, timeout: Double = 25) async -> String? {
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
                case .ready:
                    // Ask lockdownd a real question (QueryType) to see whether the phone answers.
                    let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\"><plist version=\"1.0\"><dict><key>Label</key><string>vanta</string><key>Request</key><string>QueryType</string></dict></plist>"
                    let body = Data(xml.utf8)
                    var len = UInt32(body.count).bigEndian
                    var packet = Data(bytes: &len, count: 4)
                    packet.append(body)
                    conn.send(content: packet, completion: .contentProcessed { err in
                        if let err { finish("sending to the phone failed: \(err)") }
                    })
                    conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, err in
                        if let err { finish("reading the phone's reply failed: \(err)") }
                        else if let data, !data.isEmpty { finish(nil) }
                        else { finish("the phone closed the connection without replying") }
                    }
                case .failed(let e): finish("\(e)")
                case .waiting(let e): finish("waiting: \(e)")
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish("timed out") }
        }
    }
}
