import Foundation
import MapKit
import CoreLocation

struct Hit: Identifiable {
    let id = UUID()
    let name: String
    let sub: String
    let coord: Coord
    let meters: Double
    let kind: String
}

/// Place search that ranks the closest matches first, like LocationSim.
@MainActor
final class PlaceSearch: ObservableObject {
    @Published var hits: [Hit] = []
    @Published var busy = false
    @Published var message: String?
    @Published var byDistance = false
    private var task: Task<Void, Never>?

    static func parseCoords(_ q: String) -> Coord? {
        let nums = q.split(whereSeparator: { $0 == "," || $0 == " " || $0 == ";" }).compactMap { Double($0) }
        guard nums.count == 2, abs(nums[0]) <= 90, abs(nums[1]) <= 180 else { return nil }
        return Coord(lat: nums[0], lon: nums[1])
    }

    func clear() {
        task?.cancel()
        hits = []
        busy = false
        message = nil
    }

    func search(_ q: String, near center: Coord) {
        task?.cancel()
        let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count < 2 {
            clear()
            return
        }
        if let c = Self.parseCoords(text) {
            hits = [Hit(name: "Coordinates", sub: c.label, coord: c,
                        meters: Geo.distance(c, center), kind: "Pin")]
            byDistance = false
            busy = false
            message = nil
            return
        }
        busy = true
        message = nil
        let isAddress = text.first.map { $0.isNumber } ?? false
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            let req = MKLocalSearch.Request()
            req.naturalLanguageQuery = text
            req.region = MKCoordinateRegion(center: center.cl,
                                            latitudinalMeters: 40_000, longitudinalMeters: 40_000)
            var items: [MKMapItem] = []
            do {
                let response = try await MKLocalSearch(request: req).start()
                items = response.mapItems
            } catch {
                items = []
            }
            if Task.isCancelled { return }
            var mapped: [Hit] = items.map { it in
                let c = Coord(it.placemark.coordinate)
                return Hit(name: it.name ?? "Place",
                           sub: it.placemark.title ?? "",
                           coord: c,
                           meters: Geo.distance(c, center),
                           kind: it.pointOfInterestCategory != nil ? "Place" : "Address")
            }
            if !isAddress { mapped.sort { $0.meters < $1.meters } }
            let top = Array(mapped.prefix(8))
            guard let self = self else { return }
            self.hits = top
            self.byDistance = !isAddress
            self.busy = false
            self.message = top.isEmpty ? "No matches nearby" : nil
        }
    }
}

/// Plans a drive between two points along real roads (Apple Maps), with a straight-line fallback.
@MainActor
final class RoutePlanner: ObservableObject {
    @Published var coords: [Coord] = []
    @Published var meters = 0.0
    @Published var busy = false
    @Published var note: String?
    private var task: Task<Void, Never>?

    func reset() {
        task?.cancel()
        coords = []
        meters = 0
        busy = false
        note = nil
    }

    func plan(from a: Coord?, to b: Coord?, walking: Bool) {
        reset()
        guard let a = a, let b = b else { return }
        busy = true
        task = Task { [weak self] in
            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: a.cl))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b.cl))
            req.transportType = walking ? .walking : .automobile
            var path: [Coord] = []
            var dist = 0.0
            var note: String?
            do {
                let response = try await MKDirections(request: req).calculate()
                if let r = response.routes.first {
                    let poly = r.polyline
                    let n = poly.pointCount
                    var arr = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(latitude: 0, longitude: 0), count: n)
                    poly.getCoordinates(&arr, range: NSRange(location: 0, length: n))
                    path = arr.map { Coord($0) }
                    dist = r.distance
                }
            } catch {
                path = []
            }
            if Task.isCancelled { return }
            if path.count < 2 {
                path = [a, b]
                dist = Geo.distance(a, b)
                note = "No road route found, using a straight line"
            }
            guard let self = self else { return }
            self.coords = path
            self.meters = dist
            self.note = note
            self.busy = false
        }
    }
}
