import SwiftUI
import MapKit
import UniformTypeIdentifiers

// MARK: - Joystick
struct JoystickPanel: View {
    @EnvironmentObject var engine: LocationEngine
    @State private var knob = CGSize.zero
    private let radius: CGFloat = 60

    private let speeds: [SpeedChoice] = [
        SpeedChoice(id: "Walk", icon: "figure.walk", kmh: 5),
        SpeedChoice(id: "Run", icon: "figure.run", kmh: 11),
        SpeedChoice(id: "Bike", icon: "bicycle", kmh: 16),
        SpeedChoice(id: "Drive", icon: "car.fill", kmh: 45),
    ]

    var body: some View {
        VStack(spacing: 12) {
            SpeedSeg(choices: speeds, value: $engine.joyKmh)
            ZStack {
                Circle().fill(Color.white.opacity(0.06)).frame(width: radius * 2, height: radius * 2)
                    .overlay(Circle().stroke(Theme.stroke2, lineWidth: 1))
                Circle().fill(Theme.grad).frame(width: 52, height: 52).offset(knob)
                    .shadow(color: Theme.accent.opacity(0.5), radius: 8, y: 4)
                    .gesture(
                        DragGesture()
                            .onChanged { g in
                                let dx = g.translation.width, dy = g.translation.height
                                let len = max(1, sqrt(dx * dx + dy * dy))
                                let k = min(len, radius)
                                knob = CGSize(width: dx / len * k, height: dy / len * k)
                                engine.joystick = CGVector(dx: knob.width / radius, dy: -knob.height / radius)
                            }
                            .onEnded { _ in
                                knob = .zero
                                engine.joystick = .zero
                            }
                    )
            }
            .frame(height: radius * 2 + 8)
        }
        .padding(14)
        .background(Theme.glass.opacity(0.92), in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.stroke, lineWidth: 1))
    }
}

// MARK: - Setup
struct SetupSheet: View {
    @EnvironmentObject var engine: LocationEngine
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Setup").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                        Spacer()
                        Button { dismiss() } label: {
                            Text("Done").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.white)
                                .padding(.horizontal, 16).padding(.vertical, 8)
                                .background(Theme.grad, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 8)

                    step(1, "LocalDevVPN",
                         "Install LocalDevVPN from the App Store and tap Connect. Keep it connected while you set a location.")
                    step(2, "Developer Mode",
                         "Settings › Privacy & Security › Developer Mode (very bottom). Turn it on and restart.")

                    card {
                        HStack(spacing: 10) {
                            badge(3)
                            Text("Pairing file").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                            Spacer()
                            HStack(spacing: 6) {
                                Circle().fill(engine.hasPairingFile ? Theme.ok : Theme.dim).frame(width: 7, height: 7)
                                Text(engine.hasPairingFile ? "Imported" : "Not yet")
                                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                            }
                        }
                        Text("iOS 26 needs an RPPairing file (not the old lockdown .plist). Make one with iloader or idevice_pair on a computer (choose RPPairing), then import it here.")
                            .font(.system(size: 13)).foregroundStyle(Theme.muted)
                        Button { picking = true } label: {
                            Text(engine.hasPairingFile ? "Replace pairing file…" : "Import pairing file…")
                                .font(.system(size: 14, weight: .bold)).foregroundStyle(Color.white)
                                .frame(maxWidth: .infinity).frame(height: 46)
                                .background(Theme.grad, in: RoundedRectangle(cornerRadius: 13))
                        }
                        .buttonStyle(.plain)
                    }

                    Text("This only changes the location your own iPhone reports, using Apple's developer location simulation. Don't use it to deceive people or break an app's rules.")
                        .font(.system(size: 12)).foregroundStyle(Theme.dim)
                        .padding(.top, 4)
                }
                .padding(16)
            }
        }
        .preferredColorScheme(.dark)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { engine.importPairingFile(from: url) }
        }
    }

    private func badge(_ n: Int) -> some View {
        Text("\(n)").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.white)
            .frame(width: 24, height: 24)
            .background(Theme.grad, in: RoundedRectangle(cornerRadius: 8))
    }

    private func step(_ n: Int, _ title: String, _ body: String) -> some View {
        card {
            HStack(spacing: 10) {
                badge(n)
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
            }
            Text(body).font(.system(size: 13)).foregroundStyle(Theme.muted)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.stroke, lineWidth: 1))
    }
}

// MARK: - Schedule
struct ScheduleSheet: View {
    @EnvironmentObject var engine: LocationEngine
    @Environment(\.dismiss) private var dismiss
    let pin: Coord?
    let pinName: String
    @State private var date = Date().addingTimeInterval(600)

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Schedule").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                        Spacer()
                        Button { dismiss() } label: {
                            Text("Done").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.white)
                                .padding(.horizontal, 16).padding(.vertical, 8)
                                .background(Theme.grad, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 8)

                    card {
                        SectionLabel("New move")
                        if let pin = pin {
                            Text(pinName.isEmpty ? pin.label : pinName)
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                            DatePicker("When", selection: $date, in: Date()...)
                                .foregroundStyle(Theme.text)
                            Button {
                                engine.addSchedule(ScheduledMove(date: date,
                                                                 name: pinName.isEmpty ? pin.label : pinName,
                                                                 target: pin))
                            } label: {
                                Text("Add to schedule")
                                    .font(.system(size: 14, weight: .bold)).foregroundStyle(Color.white)
                                    .frame(maxWidth: .infinity).frame(height: 46)
                                    .background(Theme.grad, in: RoundedRectangle(cornerRadius: 13))
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text("Pick a place on the Teleport tab first, then open Schedule.")
                                .font(.system(size: 13)).foregroundStyle(Theme.muted)
                        }
                    }

                    card {
                        SectionLabel("Upcoming")
                        if engine.schedule.isEmpty {
                            Text("Nothing scheduled").font(.system(size: 13)).foregroundStyle(Theme.dim)
                        }
                        ForEach(engine.schedule) { s in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                                    Text(s.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.system(size: 12)).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                IconButton(system: "trash") {
                                    if let i = engine.schedule.firstIndex(where: { $0.id == s.id }) {
                                        engine.deleteSchedule(at: IndexSet(integer: i))
                                    }
                                }
                            }
                        }
                    }

                    Text("Scheduled moves only run while the app is open or running in the background with LocalDevVPN connected.")
                        .font(.system(size: 12)).foregroundStyle(Theme.dim)
                }
                .padding(16)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.stroke, lineWidth: 1))
    }
}
