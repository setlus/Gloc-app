import SwiftUI

/// LocationSim's look: dark glass, violet to cyan gradient.
enum Theme {
    static let bg = Color(red: 7 / 255, green: 8 / 255, blue: 12 / 255)
    static let glass = Color(red: 16 / 255, green: 18 / 255, blue: 26 / 255)
    static let raised = Color(red: 18 / 255, green: 20 / 255, blue: 28 / 255)
    static let fill = Color.white.opacity(0.04)
    static let inset = Color.black.opacity(0.28)
    static let stroke = Color.white.opacity(0.08)
    static let stroke2 = Color.white.opacity(0.14)
    static let text = Color(red: 242 / 255, green: 244 / 255, blue: 248 / 255)
    static let muted = Color(red: 139 / 255, green: 147 / 255, blue: 167 / 255)
    static let dim = Color(red: 93 / 255, green: 100 / 255, blue: 118 / 255)
    static let accent = Color(red: 124 / 255, green: 92 / 255, blue: 255 / 255)
    static let accent2 = Color(red: 34 / 255, green: 211 / 255, blue: 238 / 255)
    static let live = Color(red: 255 / 255, green: 92 / 255, blue: 138 / 255)
    static let ok = Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255)
    static let gold = Color(red: 255 / 255, green: 209 / 255, blue: 102 / 255)
    static let grad = LinearGradient(
        colors: [Color(red: 124 / 255, green: 92 / 255, blue: 255 / 255),
                 Color(red: 79 / 255, green: 123 / 255, blue: 255 / 255),
                 Color(red: 34 / 255, green: 211 / 255, blue: 238 / 255)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

enum Fmt {
    /// "0.4 mi" or "650 m" depending on the phone's region.
    static func distance(_ meters: Double) -> String {
        if Locale.current.usesMetricSystem {
            if meters >= 1000 { return String(format: meters >= 10_000 ? "%.0f km" : "%.1f km", meters / 1000) }
            return "\(Int(meters.rounded())) m"
        }
        let miles = meters / 1609.344
        if miles < 0.1 { return "\(Int((meters * 3.28084).rounded())) ft" }
        return String(format: miles >= 10 ? "%.0f mi" : "%.1f mi", miles)
    }

    static func duration(_ seconds: Double) -> String {
        let s = Int(max(0, seconds.rounded()))
        let h = s / 3600, m = (s % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m" }
        return "\(s)s"
    }
}

// MARK: - Small building blocks

struct SectionLabel: View {
    let text: String
    var trailing: String?
    init(_ text: String, trailing: String? = nil) {
        self.text = text
        self.trailing = trailing
    }

    var body: some View {
        HStack {
            Text(text.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.9)
                .foregroundStyle(Theme.dim)
            Spacer()
            if let t = trailing {
                Text(t).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.dim)
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 8)
    }
}

struct PulseRing: View {
    let color: Color
    @State private var go = false
    var body: some View {
        Circle().stroke(color, lineWidth: 2)
            .frame(width: 16, height: 16)
            .scaleEffect(go ? 1.6 : 0.5)
            .opacity(go ? 0 : 1)
            .onAppear {
                withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { go = true }
            }
    }
}

struct PulseDot: View {
    let color: Color
    let ring: Bool

    var body: some View {
        ZStack {
            if ring { PulseRing(color: color) }
            Circle().fill(color).frame(width: 8, height: 8)
        }
        .frame(width: 16, height: 16)
    }
}

struct Pill: View {
    let label: String
    let value: String
    var body: some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(Theme.muted)
            Text(value).fontWeight(.semibold).foregroundStyle(Theme.text)
        }
        .font(.system(size: 11.5))
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Color.white.opacity(0.06), in: Capsule())
    }
}

struct IconButton: View {
    let system: String
    var tint: Color = Theme.muted
    var border: Color = Theme.stroke
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// The rounded text field with a leading icon.
struct FieldBox<Lead: View>: View {
    let lead: Lead
    @Binding var text: String
    let prompt: String
    var focus: FocusState<RootField?>.Binding
    let tag: RootField
    var highlight: Color?

    var body: some View {
        HStack(spacing: 10) {
            lead
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.dim))
                .focused(focus, equals: tag)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .foregroundStyle(Theme.text)
                .tint(Theme.accent2)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.dim)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(highlight ?? (focus.wrappedValue == tag ? Theme.accent.opacity(0.6) : Theme.stroke), lineWidth: 1)
        )
    }
}

struct LetterTag: View {
    let letter: String
    let color: Color
    var body: some View {
        Text(letter)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(color)
            .frame(width: 22, height: 22)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct SpeedChoice: Identifiable {
    let id: String
    let icon: String
    let kmh: Double
}

/// The four-button speed picker.
struct SpeedSeg: View {
    let choices: [SpeedChoice]
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 6) {
            ForEach(choices) { c in
                let on = abs(value - c.kmh) < 0.5
                Button { value = c.kmh } label: {
                    VStack(spacing: 4) {
                        Image(systemName: c.icon).font(.system(size: 17))
                        Text(c.id).font(.system(size: 11.5))
                    }
                    .foregroundStyle(on ? Theme.text : Theme.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 9).padding(.bottom, 8)
                    .background(on ? Theme.accent.opacity(0.14) : Theme.fill, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .stroke(on ? Theme.accent.opacity(0.55) : Theme.stroke, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Map markers

struct PickMarker: View {
    var body: some View {
        Circle().fill(Color.white)
            .frame(width: 16, height: 16)
            .overlay(Circle().stroke(Theme.accent, lineWidth: 4).frame(width: 24, height: 24))
            .shadow(color: Theme.accent.opacity(0.6), radius: 7, y: 3)
    }
}

struct LiveMarker: View {
    @State private var go = false
    var body: some View {
        ZStack {
            Circle().fill(Theme.accent.opacity(0.35))
                .frame(width: 60, height: 60)
                .scaleEffect(go ? 1.3 : 0.25)
                .opacity(go ? 0 : 0.9)
            Circle().fill(Theme.grad)
                .frame(width: 22, height: 22)
                .overlay(Circle().stroke(Color.white, lineWidth: 3))
                .shadow(color: Theme.accent.opacity(0.9), radius: 10)
        }
        .frame(width: 60, height: 60)
        .onAppear {
            withAnimation(.easeOut(duration: 2).repeatForever(autoreverses: false)) { go = true }
        }
    }
}

struct ABMarker: View {
    let letter: String
    let color: Color
    var body: some View {
        Text(letter)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Color(red: 11 / 255, green: 13 / 255, blue: 18 / 255))
            .frame(width: 28, height: 28)
            .background(color, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white, lineWidth: 2))
            .shadow(color: Color.black.opacity(0.5), radius: 5, y: 3)
    }
}

// MARK: - Wrapping row of chips

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, w: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW {
                y += rowH + spacing
                x = 0
                rowH = 0
            }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            w = max(w, x - spacing)
        }
        return CGSize(width: w, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX {
                y += rowH + spacing
                x = bounds.minX
                rowH = 0
            }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

// MARK: - Draggable bottom sheet

enum Detent { case low, mid, full }

struct SheetMetrics {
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

/// Owns its drag offset, so dragging never re-renders the map or the panel contents.
/// Holds the live finger offset. Only SheetOffset observes it, so dragging moves the sheet without
/// re-evaluating the sheet's content (map, lists, text fields) on every touch event.
final class SheetDrag: ObservableObject {
    @Published var dy: CGFloat = 0
}

struct SheetOffset: ViewModifier {
    @ObservedObject var drag: SheetDrag
    let m: SheetMetrics
    let detent: Detent

    func body(content: Content) -> some View {
        // Rubber-band past the lowest position (like Apple Maps); hard stop at fully open.
        let raw = m.visible(detent) - drag.dy
        let lo = m.visible(.low) - 14
        let shown = raw < lo ? lo - (lo - raw) * 0.25 : min(m.hFull, raw)
        content.offset(y: m.hFull - shown)
    }
}

struct DraggableSheet<Handle: View, Inner: View>: View {
    @Binding var detent: Detent
    let m: SheetMetrics
    let onDragStart: () -> Void
    let handle: Handle
    let content: Inner
    @State private var model = SheetDrag()

    var body: some View {
        VStack(spacing: 0) {
            handle
                .contentShape(Rectangle())
                .gesture(drag(1))
            content
        }
        .gesture(drag(6), including: detent == .full ? .subviews : .all)
        .background {
            ZStack {
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24).fill(Theme.glass.opacity(0.96))
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24).stroke(Theme.stroke, lineWidth: 1)
            }
        }
        .frame(height: m.hFull)
        .modifier(SheetOffset(drag: model, m: m, detent: detent))
    }

    private func drag(_ minimum: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: minimum)
            .onChanged { v in
                onDragStart()
                model.dy = v.translation.height
            }
            .onEnded { v in
                // Project where the finger's momentum would carry the sheet, then snap to the nearest stop.
                let projected = m.visible(detent) - (v.translation.height + v.velocity.height * 0.22)
                let options: [Detent] = [.low, .mid, .full]
                let target = options.min(by: { abs(m.visible($0) - projected) < abs(m.visible($1) - projected) }) ?? detent
                if target != detent { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                    detent = target
                    model.dy = 0
                }
            }
    }
}

// MARK: - Vanta logo

/// A "V" whose centre holds a location dot. The same shape is the app icon.
struct VantaMark: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let h = g.size.height
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: w * 0.26, y: h * 0.31))
                    p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.77))
                    p.addLine(to: CGPoint(x: w * 0.74, y: h * 0.31))
                }
                .stroke(Color.white, style: StrokeStyle(lineWidth: w * 0.125, lineCap: .round, lineJoin: .round))
                Circle().fill(Color.white)
                    .frame(width: w * 0.12, height: w * 0.12)
                    .position(x: w * 0.5, y: h * 0.36)
            }
        }
    }
}
