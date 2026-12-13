import SwiftUI
import MapKit
import CoreLocation

enum RootTab { case teleport, drive }
enum RootField { case tele, from, to }
enum Detent { case low, mid, full }

struct RootView: View {
    @EnvironmentObject var engine: LocationEngine

    @StateObject private var search = PlaceSearch()
    @StateObject private var searchFrom = PlaceSearch()
    @StateObject private var searchTo = PlaceSearch()
    @StateObject private var planner = RoutePlanner()

    @State private var camera: MapCameraPosition = .automatic
    @State private var mapCenter = Coord(lat: 37.7749, lon: -122.4194)
    @State private var tab: RootTab = .teleport
    @State private var detent: Detent = .mid
    @State private var dragY: CGFloat = 0
    @State private var pick: Place?
    @State private var query = ""
    @State private var fromPlace: Place?
    @State private var toPlace: Place?
    @State private var qFrom = ""
    @State private var qTo = ""
    @State private var armedTo = false
    @State private var backAndForth = false
    @State private var showSetup = false
    @State private var showSchedule = false
    @State private var joystickOn = false
    @FocusState private var focus: RootField?

    private let speeds: [SpeedChoice] = [
        SpeedChoice(id: "Walk", icon: "figure.walk", kmh: 5),
        SpeedChoice(id: "Bike", icon: "bicycle", kmh: 16),
        SpeedChoice(id: "City", icon: "car.fill", kmh: 45),
        SpeedChoice(id: "Highway", icon: "road.lanes", kmh: 100),
    ]

    private var walking: Bool { engine.speedKmh <= 10 }

    private var searchCenter: Coord {
        if engine.phase == .live, let c = engine.coordinate { return c }
        return mapCenter
    }

    // MARK: Body
    var body: some View {
        GeometryReader { geo in
            let m = Metrics(height: geo.size.height, bottom: geo.safeAreaInsets.bottom)
            let shown = min(m.hFull, max(m.visible(.low) - 14, m.visible(detent) - dragY))
            ZStack(alignment: .bottom) {
                mapView.ignoresSafeArea()
                if joystickOn && engine.phase == .live {
                    JoystickPanel().environmentObject(engine)
                        .padding(.horizontal, 12)
                        .padding(.bottom, shown + 10)
                }
                panel(m: m)
                    .frame(height: m.hFull)
                    .offset(y: m.hFull - shown)
                footerBar(bottom: m.bottom)
            }
            .overlay(alignment: .top) { toast }
            .overlay(alignment: .topLeading) { livePill }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .background(Theme.bg)
        .sheet(isPresented: $showSetup) { SetupSheet().environmentObject(engine) }
        .sheet(isPresented: $showSchedule) {
            ScheduleSheet(pin: pick?.coord, pinName: pick?.name ?? "").environmentObject(engine)
        }
        .onAppear { if !engine.hasPairingFile { showSetup = true } }
        .onChange(of: query) { _, new in
            search.search(new, near: searchCenter)
        }
        .onChange(of: qFrom) { _, new in
            if new == fromPlace?.name { searchFrom.clear(); return }
            searchFrom.search(new, near: searchCenter)
        }
        .onChange(of: qTo) { _, new in
            if new == toPlace?.name { searchTo.clear(); return }
            searchTo.search(new, near: searchCenter)
        }
        .onChange(of: focus) { _, new in
            if new != nil {
                withAnimation(.interpolatingSpring(stiffness: 260, damping: 28)) { detent = .full }
            }
        }
        .onChange(of: fromPlace) { _, _ in replan() }
        .onChange(of: toPlace) { _, _ in replan() }
        .onChange(of: walking) { _, _ in replan() }
        .onChange(of: engine.coordinate) { _, c in
            if let c = c, engine.playingRoute || joystickOn {
                camera = .camera(MapCamera(centerCoordinate: c.cl, distance: 2500))
            }
        }
    }

    private func replan() {
        planner.plan(from: fromPlace?.coord, to: toPlace?.coord, walking: walking)
    }

    // MARK: Map
    private var mapView: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if tab == .teleport, let p = pick {
                    Annotation("", coordinate: p.coord.cl) { PickMarker() }
                }
                if tab == .drive {
                    if planner.coords.count > 1 {
                        MapPolyline(coordinates: planner.coords.map { $0.cl })
                            .stroke(Theme.accent.opacity(0.35), lineWidth: 11)
                        MapPolyline(coordinates: planner.coords.map { $0.cl })
                            .stroke(Theme.accent2, lineWidth: 4)
                    }
                    if let a = fromPlace {
                        Annotation("", coordinate: a.coord.cl) { ABMarker(letter: "A", color: Theme.ok) }
                    }
                    if let b = toPlace {
                        Annotation("", coordinate: b.coord.cl) { ABMarker(letter: "B", color: Theme.live) }
                    }
                }
                if engine.phase == .live, let c = engine.coordinate {
                    Annotation("", coordinate: c.cl) { LiveMarker() }
                }
            }
            .mapStyle(.standard)
            .onMapCameraChange(frequency: .onEnd) { ctx in
                mapCenter = Coord(ctx.region.center)
            }
            .onTapGesture(count: 1, coordinateSpace: .local) { point in
                guard let c = proxy.convert(point, from: .local) else { return }
                focus = nil
                tapMap(Coord(c))
            }
        }
    }

    private func tapMap(_ c: Coord) {
        let rough = Place(name: "Dropped pin", sub: c.label, coord: c)
        switch tab {
        case .teleport:
            pick = rough
            nameFor(c) { name, sub in
                if pick?.coord == c { pick = Place(name: name, sub: sub, coord: c) }
            }
        case .drive:
            if armedTo {
                toPlace = rough
                qTo = rough.name
                nameFor(c) { name, sub in
                    if toPlace?.coord == c { qTo = name; toPlace = Place(name: name, sub: sub, coord: c) }
                }
            } else {
                fromPlace = rough
                qFrom = rough.name
                nameFor(c) { name, sub in
                    if fromPlace?.coord == c { qFrom = name; fromPlace = Place(name: name, sub: sub, coord: c) }
                }
            }
            armedTo.toggle()
        }
    }

    private func nameFor(_ c: Coord, apply: @escaping (String, String) -> Void) {
        Task { @MainActor in
            let loc = CLLocation(latitude: c.lat, longitude: c.lon)
            if let marks = try? await CLGeocoder().reverseGeocodeLocation(loc), let pm = marks.first {
                let name = pm.name ?? pm.thoroughfare ?? "Dropped pin"
                let sub = [pm.locality, pm.administrativeArea].compactMap { $0 }.joined(separator: ", ")
                apply(name, sub.isEmpty ? c.label : sub)
            }
        }
    }

    private func fly(to c: Coord) {
        camera = .region(MKCoordinateRegion(center: c.cl, latitudinalMeters: 1500, longitudinalMeters: 1500))
    }

    // MARK: Toast
    @ViewBuilder private var toast: some View {
        if let err = engine.errorText {
            HStack(alignment: .top, spacing: 10) {
                Circle().fill(Theme.live).frame(width: 8, height: 8).padding(.top, 6)
                Text(err).font(.system(size: 13.5)).foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Theme.raised.opacity(0.96), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.live.opacity(0.45), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.5), radius: 14, y: 8)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .onTapGesture { engine.errorText = nil }
            .task(id: err) {
                try? await Task.sleep(nanoseconds: 9_000_000_000)
                if engine.errorText == err { engine.errorText = nil }
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    // MARK: Panel
    private struct Metrics {
        let height: CGFloat
        let bottom: CGFloat
        var headerH: CGFloat { 66 }
        var footerH: CGFloat { 76 + bottom }
        var hFull: CGFloat { height - 8 }
        func visible(_ d: Detent) -> CGFloat {
            switch d {
            case .low: return headerH + footerH
            case .mid: return min(hFull, max(headerH + footerH + 190, height * 0.5))
            case .full: return hFull
            }
        }
    }

    private func panel(m: Metrics) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                grabber
                header
            }
            .contentShape(Rectangle())
            .gesture(sheetDrag(m))

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    statusCard
                    tabs
                    if tab == .teleport { teleportSection } else { driveSection }
                    SectionLabel("Auto-restore real location")
                    restoreMenu
                    toolsRow
                }
                .padding(.horizontal, 16)
            }
            .contentMargins(.bottom, (m.hFull - m.visible(detent)) + m.footerH + 16, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
        }
        .background {
            ZStack {
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24).fill(.ultraThinMaterial)
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24).fill(Theme.glass.opacity(0.86))
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24).stroke(Theme.stroke, lineWidth: 1)
            }
        }
    }

    /// Drag the top bar: the sheet follows your finger and snaps to the nearest height, flicks included.
    private func sheetDrag(_ m: Metrics) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                dragY = v.translation.height
                if focus != nil { focus = nil }
            }
            .onEnded { v in
                let current = m.visible(detent) - v.predictedEndTranslation.height
                let options: [Detent] = [.low, .mid, .full]
                let target = options.min(by: { abs(m.visible($0) - current) < abs(m.visible($1) - current) }) ?? detent
                withAnimation(.interpolatingSpring(stiffness: 260, damping: 28)) {
                    detent = target
                    dragY = 0
                }
            }
    }

    private var grabber: some View {
        Capsule().fill(Color.white.opacity(0.22))
            .frame(width: 40, height: 5)
            .padding(.top, 8).padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.interpolatingSpring(stiffness: 260, damping: 28)) {
                    detent = (detent == .low) ? .mid : .low
                }
            }
    }

    @ViewBuilder private var livePill: some View {
        if engine.phase == .live && engine.errorText == nil {
            HStack(spacing: 8) {
                PulseDot(color: Theme.live, ring: true)
                Text(engine.liveName ?? "Simulating")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(Geo.format(engine.elapsed))
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Theme.stroke2, lineWidth: 1))
            .padding(.leading, 12).padding(.top, 8)
        }
    }

    private var header: some View {
        HStack {
            HStack(spacing: 10) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 30, height: 30)
                    .background(Theme.grad, in: RoundedRectangle(cornerRadius: 10))
                    .shadow(color: Theme.accent.opacity(0.45), radius: 8, y: 4)
                Text("LocationSim").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
            }
            Spacer()
            Button { showSetup = true } label: {
                HStack(spacing: 7) {
                    Circle().fill(deviceOn ? Theme.ok : Theme.dim).frame(width: 7, height: 7)
                    Text(deviceText).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.fill, in: Capsule())
                .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 6).padding(.bottom, 12)
    }

    private var deviceOn: Bool { engine.hasPairingFile }
    private var deviceText: String {
        if !engine.hasPairingFile { return "Setup needed" }
        return engine.phase == .live ? "This iPhone · live" : "This iPhone · ready"
    }

    // MARK: Status
    private struct StatusInfo {
        var tag: String
        var title: String
        var sub: String
        var live: Bool
        var meta: [(String, String)]
    }

    private var statusInfo: StatusInfo {
        switch engine.phase {
        case .stopped:
            return StatusInfo(tag: "Real location", title: "Your iPhone is showing its true location",
                              sub: "Pick a place to teleport, or plan a drive.", live: false, meta: [])
        case .connecting:
            return StatusInfo(tag: "Connecting", title: "Connecting to your iPhone…",
                              sub: "LocalDevVPN needs to be connected.", live: false, meta: [])
        case .live:
            var meta: [(String, String)] = [("Elapsed", Geo.format(engine.elapsed))]
            if engine.restoreMinutes > 0 {
                let left = max(0, Double(engine.restoreMinutes) * 60 - engine.elapsed)
                meta.append(("Restores in", Geo.format(left)))
            }
            if engine.playingRoute {
                let pct = engine.routeLength > 0 ? min(1, engine.routeDistance / engine.routeLength) : 0
                let leftM = max(0, engine.routeLength - engine.routeDistance)
                return StatusInfo(tag: "Driving", title: engine.liveName ?? "Simulated drive",
                                  sub: "\(Int(pct * 100))% · \(Fmt.distance(leftM)) to go", live: true, meta: meta)
            }
            return StatusInfo(tag: "Location simulated", title: engine.liveName ?? "Dropped pin",
                              sub: engine.coordinate?.label ?? "", live: true, meta: meta)
        }
    }

    private var statusCard: some View {
        let s = statusInfo
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PulseDot(color: s.live ? Theme.live : Theme.ok, ring: s.live)
                Text(s.tag.uppercased())
                    .font(.system(size: 11, weight: .semibold)).tracking(0.9)
                    .foregroundStyle(Theme.muted)
            }
            Text(s.title)
                .font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.text)
                .lineLimit(2).padding(.top, 8).padding(.bottom, 2)
            Text(s.sub).font(.system(size: 12.5)).foregroundStyle(Theme.muted)
            if !s.meta.isEmpty {
                HStack(spacing: 8) {
                    ForEach(s.meta, id: \.0) { Pill(label: $0.0, value: $0.1) }
                }
                .padding(.top, 12)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if s.live {
                RoundedRectangle(cornerRadius: 18)
                    .fill(LinearGradient(colors: [Theme.accent.opacity(0.16), Theme.accent2.opacity(0.08)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                RoundedRectangle(cornerRadius: 18).fill(Theme.fill)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 18)
            .stroke(s.live ? Theme.accent.opacity(0.45) : Theme.stroke, lineWidth: 1))
        .padding(.bottom, 16)
        .animation(.easeInOut(duration: 0.3), value: s.live)
    }

    // MARK: Tabs
    private var tabs: some View {
        ZStack {
            GeometryReader { g in
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.white.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.stroke2, lineWidth: 1))
                    .frame(width: g.size.width / 2)
                    .offset(x: tab == .teleport ? 0 : g.size.width / 2)
                    .animation(.spring(response: 0.3, dampingFraction: 0.85), value: tab)
            }
            HStack(spacing: 0) {
                tabButton("Teleport", "mappin.and.ellipse", .teleport)
                tabButton("Drive", "car.fill", .drive)
            }
        }
        .frame(height: 38)
        .padding(4)
        .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.stroke, lineWidth: 1))
        .padding(.bottom, 4)
    }

    private func tabButton(_ title: String, _ icon: String, _ t: RootTab) -> some View {
        Button {
            tab = t
            focus = nil
        } label: {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                Text(title).font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(tab == t ? Theme.text : Theme.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Teleport
    private var teleportSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel("Destination")
            FieldBox(lead: Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(Theme.dim),
                     text: $query, prompt: "Address, place or coordinates",
                     focus: $focus, tag: .tele, highlight: nil)
            results(search) { h in
                query = ""
                search.clear()
                focus = nil
                setPick(Place(name: h.name, sub: h.sub, coord: h.coord))
            }
            pickedCard
            SectionLabel("Saved")
            chips(engine.saved, icon: "star.fill", removable: true, remove: { engine.removeSaved($0) })
            SectionLabel("Recent")
            chips(engine.recent, icon: "clock", removable: true, remove: { engine.removeRecent($0) })
        }
    }

    private func setPick(_ p: Place) {
        pick = p
        fly(to: p.coord)
    }

    @ViewBuilder private var pickedCard: some View {
        if let p = pick {
            HStack(spacing: 12) {
                Image(systemName: "mappin")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(red: 169 / 255, green: 150 / 255, blue: 1))
                    .frame(width: 36, height: 36)
                    .background(Theme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(p.sub.isEmpty ? p.coord.label : p.sub).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                IconButton(system: engine.isSaved(p) ? "star.fill" : "star",
                           tint: engine.isSaved(p) ? Theme.gold : Theme.muted,
                           border: engine.isSaved(p) ? Theme.gold.opacity(0.35) : Theme.stroke) {
                    engine.toggleSaved(p)
                }
            }
            .padding(12)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.stroke, lineWidth: 1))
            .padding(.top, 10)
        } else {
            Text("Tap anywhere on the map, or search above")
                .font(.system(size: 13)).foregroundStyle(Theme.dim)
                .frame(maxWidth: .infinity).padding(12)
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .padding(.top, 10)
        }
    }

    // MARK: Drive
    private var driveSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel("Route", trailing: "Follows real roads")
            FieldBox(lead: LetterTag(letter: "A", color: Theme.ok),
                     text: $qFrom, prompt: "Start: search or tap the map",
                     focus: $focus, tag: .from, highlight: (!armedTo && focus == nil) ? Theme.accent2.opacity(0.55) : nil)
            results(searchFrom) { h in
                let p = Place(name: h.name, sub: h.sub, coord: h.coord)
                qFrom = p.name
                searchFrom.clear()
                focus = nil
                fromPlace = p
                armedTo = true
                fly(to: p.coord)
            }
            HStack {
                Spacer()
                Button { swapEnds() } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 30, height: 30)
                        .background(Color(red: 22 / 255, green: 25 / 255, blue: 36 / 255), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.stroke2, lineWidth: 1))
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.vertical, 2)
            FieldBox(lead: LetterTag(letter: "B", color: Theme.live),
                     text: $qTo, prompt: "End: search or tap the map",
                     focus: $focus, tag: .to, highlight: (armedTo && focus == nil) ? Theme.accent2.opacity(0.55) : nil)
            results(searchTo) { h in
                let p = Place(name: h.name, sub: h.sub, coord: h.coord)
                qTo = p.name
                searchTo.clear()
                focus = nil
                toPlace = p
                armedTo = false
                fly(to: p.coord)
            }

            SectionLabel("Speed")
            SpeedSeg(choices: speeds, value: $engine.speedKmh)
            HStack(spacing: 12) {
                Slider(value: $engine.speedKmh, in: 3...130, step: 1).tint(Theme.accent)
                Text("\(Int(engine.speedKmh)) km/h")
                    .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(Theme.text)
                    .frame(minWidth: 74, alignment: .trailing)
            }
            .padding(.top, 10)

            if planner.busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Theme.accent2)
                    Text("Finding the route…").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                }
                .padding(.top, 12)
            } else if planner.coords.count > 1 {
                let secs = planner.meters / max(0.5, engine.speedKmh / 3.6)
                HStack(spacing: 8) {
                    stat("Distance", Fmt.distance(planner.meters))
                    stat("Duration", Fmt.duration(secs))
                    stat("Arrive", Date().addingTimeInterval(secs).formatted(date: .omitted, time: .shortened))
                }
                .padding(.top, 12)
                if let n = planner.note {
                    Text(n).font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 8)
                }
            }

            SectionLabel("After arriving")
            Menu {
                Button("Stay at destination") { backAndForth = false }
                Button("Drive back and forth") { backAndForth = true }
            } label: {
                selectLabel(backAndForth ? "Drive back and forth" : "Stay at destination")
            }
        }
    }

    private func swapEnds() {
        let p = fromPlace, q = toPlace
        fromPlace = q
        toPlace = p
        qFrom = q?.name ?? ""
        qTo = p?.name ?? ""
    }

    private func stat(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(Theme.dim)
            Text(v).font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.stroke, lineWidth: 1))
    }

    // MARK: Shared pieces
    private func selectLabel(_ text: String) -> some View {
        HStack {
            Text(text).font(.system(size: 14)).foregroundStyle(Theme.text)
            Spacer()
            Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.stroke, lineWidth: 1))
    }

    private var restoreMenu: some View {
        let options: [(String, Int)] = [("Never", 0), ("After 15 minutes", 15), ("After 30 minutes", 30),
                                        ("After 1 hour", 60), ("After 2 hours", 120),
                                        ("After 4 hours", 240), ("After 8 hours", 480)]
        let current = options.first(where: { $0.1 == engine.restoreMinutes })?.0 ?? "Never"
        return Menu {
            ForEach(options, id: \.1) { o in
                Button(o.0) { engine.restoreMinutes = o.1 }
            }
        } label: {
            selectLabel(current)
        }
    }

    private var toolsRow: some View {
        HStack(spacing: 8) {
            toolButton("Joystick", "gamecontroller", on: joystickOn) {
                joystickOn.toggle()
                if joystickOn && engine.phase != .live {
                    engine.errorText = "Teleport somewhere first, then the joystick can move you."
                    joystickOn = false
                }
            }
            toolButton("Schedule", "calendar", on: false) { showSchedule = true }
            toolButton("Setup", "gearshape", on: false) { showSetup = true }
        }
        .padding(.top, 16)
    }

    private func toolButton(_ title: String, _ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(on ? Theme.text : Theme.muted)
            .frame(maxWidth: .infinity).frame(height: 42)
            .background(on ? Theme.accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13)
                .stroke(on ? Theme.accent.opacity(0.55) : Theme.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func results(_ s: PlaceSearch, onPick: @escaping (Hit) -> Void) -> some View {
        if s.busy || !s.hits.isEmpty || s.message != nil {
            VStack(spacing: 0) {
                if s.busy && s.hits.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Theme.accent2)
                        Text("Searching near you…").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                        Spacer()
                    }
                    .padding(10)
                }
                if let m = s.message {
                    Text(m).font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                ForEach(Array(s.hits.enumerated()), id: \.element.id) { i, h in
                    Button { onPick(h) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(h.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                                if i == 0 && s.byDistance {
                                    tag("Nearest", Theme.ok)
                                }
                                Spacer(minLength: 0)
                                tag(h.kind, Theme.muted)
                            }
                            (Text(Fmt.distance(h.meters)).foregroundColor(Theme.accent).fontWeight(.semibold)
                                + Text(h.sub.isEmpty ? "" : " · " + h.sub).foregroundColor(Theme.muted))
                                .font(.system(size: 12)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.stroke2, lineWidth: 1))
            .padding(.top, 6)
        }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold)).tracking(0.4)
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color == Theme.ok ? Theme.ok.opacity(0.16) : Color.white.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private func chips(_ list: [Place], icon: String, removable: Bool, remove: @escaping (Place) -> Void) -> some View {
        if list.isEmpty {
            Text("Nothing here yet").font(.system(size: 12.5)).foregroundStyle(Theme.dim)
        } else {
            FlowLayout(spacing: 6) {
                ForEach(list) { p in
                    HStack(spacing: 6) {
                        Image(systemName: icon).font(.system(size: 11)).foregroundStyle(Theme.muted)
                        Text(p.name).font(.system(size: 12.5)).foregroundStyle(Theme.text)
                            .lineLimit(1).frame(maxWidth: 150)
                        if removable {
                            Button { remove(p) } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted.opacity(0.7))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(Theme.fill, in: Capsule())
                    .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
                    .contentShape(Capsule())
                    .onTapGesture {
                        if tab == .teleport {
                            setPick(p)
                        }
                    }
                }
            }
        }
    }

    // MARK: Footer
    private var canGo: Bool {
        if engine.phase == .connecting { return false }
        switch tab {
        case .teleport: return pick != nil
        case .drive: return engine.playingRoute || planner.coords.count > 1
        }
    }

    private var goTitle: String {
        if engine.phase == .connecting { return "Connecting…" }
        switch tab {
        case .teleport: return "Teleport here"
        case .drive: return engine.playingRoute ? "Stop driving" : "Start driving"
        }
    }

    private var goIcon: String {
        switch tab {
        case .teleport: return "mappin.and.ellipse"
        case .drive: return engine.playingRoute ? "stop.fill" : "play.fill"
        }
    }

    private func footerBar(bottom: CGFloat) -> some View {
        HStack(spacing: 8) {
            Button(action: go) {
                HStack(spacing: 9) {
                    Image(systemName: goIcon).font(.system(size: 16, weight: .bold))
                    Text(goTitle).font(.system(size: 15, weight: .bold))
                }
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity).frame(height: 52)
                .background(Theme.grad, in: RoundedRectangle(cornerRadius: 15))
                .shadow(color: Color(red: 92 / 255, green: 110 / 255, blue: 1).opacity(0.4), radius: 14, y: 8)
            }
            .buttonStyle(.plain)
            .disabled(!canGo)
            .opacity(canGo ? 1 : 0.45)

            Button {
                Task { await engine.stop() }
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 52, height: 52)
                    .overlay(RoundedRectangle(cornerRadius: 15).stroke(Theme.stroke, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(engine.phase != .live)
            .opacity(engine.phase == .live ? 1 : 0.4)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 12 + bottom)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(Theme.glass.opacity(0.97))
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }

    private func go() {
        focus = nil
        switch tab {
        case .teleport:
            guard let p = pick else { return }
            Task { @MainActor in
                await engine.move(to: p.coord, name: p.name)
                if engine.phase == .live {
                    engine.addRecent(p)
                    fly(to: p.coord)
                }
            }
        case .drive:
            if engine.playingRoute {
                engine.stopRoute()
                return
            }
            guard planner.coords.count > 1 else { return }
            let route = SavedRoute(name: toPlace?.name ?? "Simulated drive", points: planner.coords)
            Task { @MainActor in await engine.play(route: route, loop: backAndForth) }
        }
    }
}
