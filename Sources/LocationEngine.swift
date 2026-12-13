import Foundation
import SwiftUI
import CoreLocation

@MainActor
final class LocationEngine: ObservableObject {
    enum Phase { case stopped, connecting, live }

    // MARK: State shown in the UI
    @Published var phase: Phase = .stopped
    @Published var coordinate: Coord?
    @Published var elapsed: TimeInterval = 0
    @Published var status = "Location stopped"
    @Published var errorText: String?
    @Published var hasPairingFile = false
    @Published var pace: Pace = .walk
    @Published var speedKmh: Double = 45
    @Published var joyKmh: Double = 5
    @Published var liveName: String?
    @Published var restoreMinutes = 0 { didSet { UserDefaults.standard.set(restoreMinutes, forKey: "restoreMinutes") } }
    @Published var saved: [Place] = []
    @Published var recent: [Place] = []
    @Published private(set) var routeDistance = 0.0
    @Published private(set) var routeLength = 0.0
    @Published var playingRoute = false
    @Published var routes: [SavedRoute] = []
    @Published var schedule: [ScheduledMove] = []

    // MARK: Private
    private let tunnelIP = "10.7.0.1" // LocalDevVPN loopback address
    private let keepAlive = KeepAlive()
    private var startedAt: Date?
    private var ticker: Timer?
    private var pushing = false

    // Joystick: x = east, y = north, each -1...1
    var joystick = CGVector.zero

    // Route playback
    private var routePath: [Coord] = []
    private var routeLoop = false
    private var restoring = false

    static var pairingURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pairing.plist")
    }

    init() {
        hasPairingFile = FileManager.default.fileExists(atPath: Self.pairingURL.path)
        if let d = UserDefaults.standard.data(forKey: "routes"),
           let r = try? JSONDecoder().decode([SavedRoute].self, from: d) { routes = r }
        if let d = UserDefaults.standard.data(forKey: "schedule"),
           let s = try? JSONDecoder().decode([ScheduledMove].self, from: d) { schedule = s }
        if let d = UserDefaults.standard.data(forKey: "saved"),
           let s = try? JSONDecoder().decode([Place].self, from: d) { saved = s }
        if let d = UserDefaults.standard.data(forKey: "recent"),
           let s = try? JSONDecoder().decode([Place].self, from: d) { recent = s }
        restoreMinutes = UserDefaults.standard.integer(forKey: "restoreMinutes")
        startTicker()
        if !schedule.isEmpty { keepAlive.start() }
    }

    // MARK: Pairing file
    func importPairingFile(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            try data.write(to: Self.pairingURL, options: .atomic)
            hasPairingFile = true
            errorText = nil
        } catch {
            errorText = "Could not import the pairing file: \(error.localizedDescription)"
        }
    }

    // MARK: Connection
    private func connectIfNeeded() async -> Bool {
        if gloc_is_connected() == 1 { return true }
        guard let data = try? Data(contentsOf: Self.pairingURL) else {
            errorText = "Import your pairing file first (Setup)."
            return false
        }
        phase = .connecting
        status = "Connecting…"
        // Try the usual tunnel addresses and use whichever one the phone actually answers on.
        var chosen = tunnelIP
        var tried: [String] = []
        var found = false
        for cand in [tunnelIP, "10.7.1.1", "10.7.0.0", "127.0.0.1"] {
            if tried.contains(where: { $0.hasPrefix(cand + " ") }) { continue }
            let r = await LocalNetwork.probe(host: cand, timeout: cand == tunnelIP ? 12 : 5)
            if r == nil { chosen = cand; found = true; break }
            tried.append("\(cand) \(r ?? "")")
        }
        let ip = chosen
        if !found {
            let why = tried.joined(separator: " | ")
            if !LocalNetwork.vpnLooksActive() {
                errorText = "The phone reset the connection to the tunnel (\(why)). Vanta also cannot see a VPN network interface; if LocalDevVPN says Connected, ignore that part."
                phase = .stopped
                status = "Location stopped"
                return false
            }
            errorText = "TUNNEL TEST FAILED: \(why). (Vanta tried to talk to the phone at \(ip) before connecting. Check that LocalDevVPN is connected and that Local Network is allowed for Vanta.)"
            phase = .stopped
            status = "Location stopped"
            return false
        }
        let rc: Int32 = await Task.detached {
            data.withUnsafeBytes { raw -> Int32 in
                let p = raw.bindMemory(to: UInt8.self).baseAddress
                return gloc_connect(p, data.count, ip)
            }
        }.value
        if rc != 0 {
            errorText = "Could not connect (\(rc)): \(String(cString: gloc_last_error())). (Vanta's tunnel test passed, so the phone answered on \(ip); the failure is after that step.)"
            phase = .stopped
            status = "Location stopped"
            return false
        }
        return true
    }

    // MARK: Actions
    /// Jump to a coordinate and keep it simulated.
    func move(to target: Coord, name: String? = nil) async {
        guard await connectIfNeeded() else { return }
        let lat = target.lat, lon = target.lon
        let rc: Int32 = await Task.detached { gloc_set(lat, lon) }.value
        if rc != 0 {
            errorText = "Could not set location: \(String(cString: gloc_last_error()))"
            phase = .stopped
            status = "Location stopped"
            return
        }
        errorText = nil
        coordinate = target
        liveName = name
        if phase != .live {
            startedAt = Date()
            elapsed = 0
        }
        phase = .live
        status = "Location set"
        keepAlive.start()
    }

    func stop() async {
        stopRoute()
        joystick = .zero
        _ = await Task.detached { () -> Int32 in
            let rc = gloc_clear()
            gloc_disconnect()
            return rc
        }.value
        phase = .stopped
        status = "Location stopped"
        startedAt = nil
        coordinate = nil
        liveName = nil
        restoring = false
        if schedule.isEmpty { keepAlive.stop() }
    }

    // Fire-and-forget updates for continuous movement. Drops a tick if one is still in flight.
    private func push(_ c: Coord) {
        coordinate = c
        guard !pushing else { return }
        pushing = true
        let lat = c.lat, lon = c.lon
        Task.detached { [weak self] in
            let rc = gloc_set(lat, lon)
            await MainActor.run {
                self?.pushing = false
                if rc != 0 {
                    self?.errorText = "Lost connection: \(String(cString: gloc_last_error()))"
                    self?.phase = .stopped
                    self?.status = "Location stopped"
                }
            }
        }
    }

    // MARK: Routes
    func saveRoute(name: String, points: [Coord]) {
        routes.append(SavedRoute(name: name, points: points))
        persist()
    }

    func deleteRoutes(at offsets: IndexSet) {
        routes.remove(atOffsets: offsets)
        persist()
    }

    func play(route: SavedRoute, loop: Bool) async {
        guard route.points.count > 1 else { return }
        await move(to: route.points[0], name: route.name)
        guard phase == .live else { return }
        routePath = route.points
        routeLoop = loop
        routeDistance = 0
        routeLength = zip(route.points, route.points.dropFirst()).reduce(0) { $0 + Geo.distance($1.0, $1.1) }
        playingRoute = true
    }

    func stopRoute() {
        playingRoute = false
        routePath = []
    }

    private func position(at distance: Double) -> Coord {
        var remaining = distance
        for (a, b) in zip(routePath, routePath.dropFirst()) {
            let d = Geo.distance(a, b)
            if remaining <= d || d == 0 {
                let t = d == 0 ? 0 : remaining / d
                return Coord(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t)
            }
            remaining -= d
        }
        return routePath.last ?? Coord(lat: 0, lon: 0)
    }

    // MARK: Schedule
    func addSchedule(_ item: ScheduledMove) {
        schedule.append(item)
        schedule.sort { $0.date < $1.date }
        persist()
        keepAlive.start()
    }

    func deleteSchedule(at offsets: IndexSet) {
        schedule.remove(atOffsets: offsets)
        persist()
        if schedule.isEmpty && phase != .live { keepAlive.stop() }
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(routes) { UserDefaults.standard.set(d, forKey: "routes") }
        if let d = try? JSONEncoder().encode(schedule) { UserDefaults.standard.set(d, forKey: "schedule") }
        if let d = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(d, forKey: "saved") }
        if let d = try? JSONEncoder().encode(recent) { UserDefaults.standard.set(d, forKey: "recent") }
    }

    // MARK: Saved and recent places
    func isSaved(_ p: Place) -> Bool { saved.contains { $0.coord == p.coord } }

    func toggleSaved(_ p: Place) {
        if let i = saved.firstIndex(where: { $0.coord == p.coord }) { saved.remove(at: i) } else { saved.insert(p, at: 0) }
        persist()
    }

    func removeSaved(_ p: Place) {
        saved.removeAll { $0.id == p.id }
        persist()
    }

    func removeRecent(_ p: Place) {
        recent.removeAll { $0.id == p.id }
        persist()
    }

    func addRecent(_ p: Place) {
        recent.removeAll { $0.coord == p.coord }
        recent.insert(p, at: 0)
        if recent.count > 8 { recent = Array(recent.prefix(8)) }
        persist()
    }

    // MARK: Ticker (0.5 s)
    private func startTicker() {
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        if let s = startedAt, phase == .live { elapsed = Date().timeIntervalSince(s) }

        // Auto-restore the real location
        if restoreMinutes > 0, phase == .live, !restoring, elapsed >= Double(restoreMinutes) * 60 {
            restoring = true
            Task { await stop() }
            return
        }

        // Due scheduled moves
        if let first = schedule.first, first.date <= Date() {
            schedule.removeFirst()
            persist()
            Task { await move(to: first.target) }
        }

        guard phase == .live, var here = coordinate else { return }
        let dt = 0.5

        if playingRoute {
            routeDistance += (speedKmh / 3.6) * dt
            if routeDistance >= routeLength {
                if routeLoop {
                    routePath.reverse()
                    routeDistance = 0
                } else {
                    push(routePath.last ?? here)
                    stopRoute()
                    return
                }
            }
            push(position(at: routeDistance))
            return
        }

        let v = joystick
        if v.dx != 0 || v.dy != 0 {
            let step = (joyKmh / 3.6) * dt
            here = Geo.offset(here, east: Double(v.dx) * step, north: Double(v.dy) * step)
            push(here)
        }
    }
}
