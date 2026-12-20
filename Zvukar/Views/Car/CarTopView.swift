import SwiftUI
import UIKit

/// Pohled na auto shora: repráky na skutečných místech a táhnutelný poslechový bod
/// (balance a fader). Tap na repro = zapnout/vypnout, dlouhý stisk = detail kanálu,
/// dvojklik na auto = střed. Throttling změn řeší volající.
struct CarTopView: View {
    @Binding var balance: Double
    @Binding var fader: Double
    let speakers: [CarSpeaker]
    /// Pro koho je poslech naladěný (zpoždění a úrovně): celá kabina, nebo řidič.
    let listening: Listening
    let onToggleSpeaker: (String) -> Void
    let onOpenSpeaker: (String) -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var dragging = false
    @State private var wasSnapped = true
    /// Během tažení se bod i úrovně kreslí z lokální hodnoty; binding (a tím store a Pi) dostává
    /// změny nejvýš `Self.maxSendRate` za sekundu a na konci gesta vždy finální hodnotu.
    @State private var dragValue: DragValue?
    @State private var lastSend: TimeInterval = 0

    struct DragValue: Equatable { var balance: Double; var fader: Double }
    static let maxSendRate: Double = 30

    #if DEBUG
    /// Počítadla vyhodnocení body (jen pro testy výkonu).
    static var debugBodyCount = 0
    #endif

    private var curBalance: Double { dragValue?.balance ?? balance }
    private var curFader: Double { dragValue?.fader ?? fader }

    enum Listening: Equatable { case all, driver }

    init(balance: Binding<Double>, fader: Binding<Double>, speakers: [CarSpeaker], listening: Listening = .all,
         onToggleSpeaker: @escaping (String) -> Void, onOpenSpeaker: @escaping (String) -> Void) {
        _balance = balance
        _fader = fader
        self.speakers = speakers
        self.listening = listening
        self.onToggleSpeaker = onToggleSpeaker
        self.onOpenSpeaker = onOpenSpeaker
    }

    static let accent = Color(red: 1.0, green: 0.69, blue: 0.18)

    var body: some View {
        #if DEBUG
        Self.debugBodyCount += 1
        #endif
        return GeometryReader { geo in
            let rect = bodyRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                CarDrawing(size: rect.size, dark: scheme == .dark)
                    .equatable()
                    .offset(x: rect.minX, y: rect.minY)
                    .contentShape(Rectangle())
                    .gesture(dragGesture(rect))
                    .onTapGesture(count: 2) { center() }
                    .accessibilityHidden(true)
                ListenerMarker(listening: listening, size: rect.size, dark: scheme == .dark,
                               speakerSpots: CarGeometry.spots
                                .filter { s in speakers.contains { $0.id == s.id && $0.isAvailable && $0.isOn } }
                                .map(\.point))
                    .equatable()
                    .offset(x: rect.minX, y: rect.minY)
                    .allowsHitTesting(false)
                listenPointView(rect)
                ForEach(Array(CarGeometry.spots.enumerated()), id: \.offset) { _, spot in
                    speakerView(spot, rect)
                }
            }
            .coordinateSpace(name: "car")
        }
        .aspectRatio(CarGeometry.canvasAspect, contentMode: .fit)
    }

    // MARK: geometrie

    private func bodyRect(in size: CGSize) -> CGRect {
        let h = min(size.height / 1.04, size.width / CarGeometry.canvasAspect / 1.04)
        let w = h * CarGeometry.bodyAspect
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private func pt(_ u: CGPoint, _ r: CGRect) -> CGPoint {
        CGPoint(x: r.minX + u.x * r.width, y: r.minY + u.y * r.height)
    }

    // MARK: kresba auta

    // MARK: poslechový bod

    private func listenPointView(_ r: CGRect) -> some View {
        let b = curBalance, f = curFader
        let p = pt(CarGeometry.listenPoint(balance: b, fader: f), r)
        let d = max(22, r.width * 0.15)
        let atCenter = b == 0 && f == 0
        return ZStack {
            Circle().fill(Self.accent.opacity(0.18)).frame(width: d * 2.1, height: d * 2.1)
            Circle().fill(Self.accent).frame(width: d, height: d)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            Circle().stroke(Color.white, lineWidth: 2).frame(width: d, height: d)
            // zaměřovač, ne postava: postava značí posluchače (řidič nebo celá kabina)
            Image(systemName: atCenter ? "scope" : "circle.circle")
                .font(.system(size: d * 0.45, weight: .semibold))
                .foregroundColor(.white)
        }
        .scaleEffect(dragging ? 1.15 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: dragging)
        .position(p)
        .gesture(dragGesture(r))
        .onTapGesture(count: 2) { center() }
        .accessibilityElement()
        .accessibilityLabel("poslechový bod")
        .accessibilityValue(CarGeometry.listenDescription(balance: b, fader: f))
        .accessibilityHint("táhni pro balance a fader, dvojklik na střed")
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: fader = min(1, ((fader + 0.1) * 10).rounded() / 10)
            case .decrement: fader = max(-1, ((fader - 0.1) * 10).rounded() / 10)
            @unknown default: break
            }
        }
        .accessibilityAction(named: "víc vlevo") { balance = max(-1, ((balance - 0.1) * 10).rounded() / 10) }
        .accessibilityAction(named: "víc vpravo") { balance = min(1, ((balance + 0.1) * 10).rounded() / 10) }
        .accessibilityAction(named: "na střed") { center() }
    }

    private func dragGesture(_ r: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("car"))
            .onChanged { g in
                if !dragging { dragging = true; Haptics.tap() }
                let u = CGPoint(x: (g.location.x - r.minX) / r.width, y: (g.location.y - r.minY) / r.height)
                let v = CarGeometry.values(at: u)
                if v.snapped && !wasSnapped { Haptics.selection() }
                wasSnapped = v.snapped
                let nv = DragValue(balance: v.balance, fader: v.fader)
                if dragValue != nv { dragValue = nv }
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastSend >= 1 / Self.maxSendRate {
                    lastSend = now
                    commit(nv)
                }
            }
            .onEnded { _ in
                if let v = dragValue { commit(v) }
                dragValue = nil
                dragging = false
            }
    }

    /// Pošle hodnotu do bindingu jen když se opravdu změnila.
    private func commit(_ v: DragValue) {
        if balance != v.balance { balance = v.balance }
        if fader != v.fader { fader = v.fader }
    }

    private func center() {
        Haptics.selection()
        wasSnapped = true
        dragValue = nil
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
            balance = 0
            fader = 0
        }
    }

    // MARK: repráky

    @ViewBuilder
    private func speakerView(_ spot: CarGeometry.Spot, _ r: CGRect) -> some View {
        if let s = speakers.first(where: { $0.id == spot.id }) {
            speakerBadge(s, spot, r)
        }
    }

    private func speakerLevel(_ s: CarSpeaker) -> Double {
        // kvantizace na 5 %: při tažení bodu se repro překreslí jen při viditelné změně
        let raw: Double = CarGeometry.effectiveLevel(id: s.id, base: s.level, isOn: s.isOn, isAvailable: s.isAvailable,
                                                     balance: curBalance, fader: curFader)
        return (raw * 20).rounded() / 20
    }

    private func speakerLabel(_ s: CarSpeaker, _ spot: CarGeometry.Spot) -> String {
        if spot.symbolKey == "center" { return "\(s.name), centr" }
        return spot.isSub ? "\(s.name), sub" : s.name
    }

    private func speakerBadge(_ s: CarSpeaker, _ spot: CarGeometry.Spot, _ r: CGRect) -> some View {
        let d: CGFloat = max(20, r.width * (spot.isSub ? 0.17 : 0.13))
        let hit: CGFloat = max(44, d * 1.6)
        let badge = SpeakerBadge(speaker: s, isSub: spot.isSub, symbolKey: spot.symbolKey, level: speakerLevel(s),
                                 diameter: d, showsCaption: !s.isAvailable && spot.isSub, accent: Self.accent)
        let value: String = !s.isAvailable ? "připravujeme" : (s.isOn ? "zapnuto" : "vypnuto")
        let hint: String = s.isAvailable ? "dvojklik zapne nebo vypne, akce detail otevře nastavení" : ""
        let id = s.id
        let available = s.isAvailable
        return badge
            .equatable()
            .frame(width: hit, height: hit)
            .contentShape(Circle())
            .position(pt(spot.point, r))
            .onTapGesture {
                guard available else { return }
                Haptics.tap()
                onToggleSpeaker(id)
            }
            .onLongPressGesture(minimumDuration: 0.45) {
                Haptics.tap()
                onOpenSpeaker(id)
            }
            .accessibilityElement()
            .accessibilityLabel(speakerLabel(s, spot))
            .accessibilityValue(value)
            .accessibilityHint(hint)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "detail") { onOpenSpeaker(id) }
    }
}

/// Statická kresba karoserie. Equatable: překreslí se jen při změně velikosti nebo světlého/tmavého
/// režimu; drawingGroup ji jednou vyrastruje (stín a desítky cest), takže tažení bodu ani změny
/// hlasitosti auto znovu nekreslí.
struct CarDrawing: View, Equatable {
    let size: CGSize
    let dark: Bool
    #if DEBUG
    static var debugBodyCount = 0
    #endif

    private var paint: (body: Color, edge: Color, glass: Color, interior: Color, seat: Color, seatBack: Color, line: Color, tire: Color) {
        if dark {
            return (Color(white: 0.22), Color(white: 0.42), Color(red: 0.32, green: 0.42, blue: 0.52).opacity(0.75),
                    Color(white: 0.12), Color(white: 0.27), Color(white: 0.34), Color(white: 0.36), Color(white: 0.05))
        }
        return (Color(white: 0.95), Color(white: 0.62), Color(red: 0.60, green: 0.73, blue: 0.85).opacity(0.85),
                Color(white: 0.885), Color.white, Color(white: 0.80), Color(white: 0.72), Color(white: 0.18))
    }

    var body: some View {
        #if DEBUG
        Self.debugBodyCount += 1
        #endif
        let r = CGRect(origin: .zero, size: size)
        let c = paint
        let lw = max(0.8, r.width * 0.006)
        return ZStack(alignment: .topLeading) {
            CarWheels().fill(c.tire)
            CarMirrors().fill(c.body)
            CarMirrors().stroke(c.edge, lineWidth: lw)
            CarBodyOutline().fill(c.body)
                .shadow(color: .black.opacity(dark ? 0.5 : 0.18), radius: r.width * 0.04, y: r.width * 0.02)
            CarBodyOutline().stroke(c.edge, lineWidth: lw * 1.4)
            CarBodyLines().stroke(c.line, style: StrokeStyle(lineWidth: lw, lineCap: .round))
            CarInterior().fill(c.interior)
            CarInterior().stroke(c.edge.opacity(0.6), lineWidth: lw)
            CarWindshield().fill(c.glass)
            CarDashboard().fill(c.seatBack)
            CarConsole().fill(c.seatBack.opacity(0.8))
            CarSeats().fill(c.seat)
            CarSeats().stroke(c.edge.opacity(0.45), lineWidth: lw * 0.8)
            CarSeatBacks().fill(c.seatBack)
            CarSteeringWheel().stroke(c.edge, lineWidth: lw * 1.6)
            CarTrunk().stroke(c.edge.opacity(0.55), style: StrokeStyle(lineWidth: lw, dash: [lw * 3, lw * 2]))
        }
        .frame(width: r.width, height: r.height)
        .drawingGroup()
    }
}

/// Kde sedí posluchač: u řidiče (vlevo vpředu) postava se září a čárkované čáry od hrajících
/// repráků (zpoždění se počítá k jeho hlavě), u celé kabiny skupina uprostřed. Statické, Equatable.
private struct ListenerMarker: View, Equatable {
    let listening: CarTopView.Listening
    let size: CGSize
    let dark: Bool
    let speakerSpots: [CGPoint]

    static let driverHead = CGPoint(x: 0.295, y: 0.415)
    static let cabin = CGPoint(x: 0.5, y: 0.497)

    var body: some View {
        let accent = CarTopView.accent
        let at = listening == .driver ? Self.driverHead : Self.cabin
        let p = CGPoint(x: at.x * size.width, y: at.y * size.height)
        let d = max(18, size.width * 0.12)
        ZStack(alignment: .topLeading) {
            if listening == .driver {
                Path { path in
                    for s in speakerSpots {
                        path.move(to: CGPoint(x: s.x * size.width, y: s.y * size.height))
                        path.addLine(to: p)
                    }
                }
                .stroke(accent.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            ZStack {
                Circle().fill(RadialGradient(colors: [accent.opacity(0.45), accent.opacity(0)],
                                             center: .center, startRadius: 0, endRadius: d * 1.1))
                    .frame(width: d * 2.2, height: d * 2.2)
                Image(systemName: listening == .driver ? "person.fill" : "person.3.fill")
                    .font(.system(size: d * (listening == .driver ? 0.62 : 0.5), weight: .semibold))
                    .foregroundColor(dark ? .white : Color(white: 0.25))
            }
            .position(p)
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement()
        .accessibilityLabel(listening == .driver ? "poslech pro řidiče" : "poslech pro všechny")
    }
}

/// Jeden reprák: kroužek s ikonou, vlnky podle síly, vypnutý přeškrtnutý, nedostupný čárkovaný.
struct SpeakerBadge: View, Equatable {
    #if DEBUG
    static var debugBodyCount = 0
    #endif
    let speaker: CarSpeaker
    let isSub: Bool
    let symbolKey: String
    let level: Double
    let diameter: CGFloat
    let showsCaption: Bool
    let accent: Color

    var body: some View {
        #if DEBUG
        Self.debugBodyCount += 1
        #endif
        return ZStack {
            if level > 0.01 {
                SpeakerWaves(level: level, color: accent, diameter: diameter)
            }
            Circle()
                .fill(fill)
                .frame(width: diameter, height: diameter)
            Circle()
                .stroke(stroke, style: StrokeStyle(lineWidth: speaker.isAvailable ? 1.5 : 1.2,
                                                   dash: speaker.isAvailable ? [] : [3, 2.5]))
                .frame(width: diameter, height: diameter)
            Image(systemName: icon)
                .font(.system(size: diameter * (isSub ? 0.46 : 0.42), weight: .semibold))
                .foregroundColor(iconColor)
            if showsCaption {
                Text("připravujeme")
                    .font(.system(size: max(8, diameter * 0.30), weight: .medium))
                    .foregroundColor(.secondary)
                    .fixedSize()
                    .offset(y: diameter * 0.80)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: speaker.isOn)
    }

    private var icon: String {
        if !speaker.isAvailable { return isSub ? "hifispeaker" : "speaker" }
        if !speaker.isOn { return "speaker.slash.fill" }
        return isSub ? "hifispeaker.fill" : "speaker.wave.2.fill"
    }
    private var fill: Color {
        if !speaker.isAvailable { return Color(.systemBackground).opacity(0.85) }
        return speaker.isOn ? accent : Color(.systemGray4)
    }
    private var stroke: Color {
        if !speaker.isAvailable { return Color.secondary }
        return speaker.isOn ? Color.white : Color(.systemGray)
    }
    private var iconColor: Color {
        if !speaker.isAvailable { return .secondary }
        return speaker.isOn ? .white : Color(.systemGray)
    }
}

/// Jemné kroužky kolem repra; síla = průhlednost a dosah. Statické: žádná nekonečná animace
/// (TimelineView na 30 fps u 9 repráků zahlcoval hlavní vlákno na iPhonu SE), změna úrovně se jen
/// krátce animuje. Kreslí se v jedné vrstvě (drawingGroup), aby to pro GPU byla jedna textura.
private struct SpeakerWaves: View {
    let level: Double
    let color: Color
    let diameter: CGFloat

    var body: some View {
        ZStack {
            ForEach(0..<2, id: \.self) { i in
                Circle()
                    .stroke(color, lineWidth: 1.5)
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(1 + CGFloat(0.25 + 0.3 * Double(i)) * CGFloat(0.4 + 0.6 * level))
                    .opacity((0.55 - 0.25 * Double(i)) * level)
            }
            Circle()
                .fill(color.opacity(0.22 * level))
                .frame(width: diameter * 1.45, height: diameter * 1.45)
        }
        .frame(width: diameter * 2, height: diameter * 2)
        .drawingGroup()
        .animation(.easeOut(duration: 0.2), value: level)
        .allowsHitTesting(false)
    }
}

#if DEBUG
struct CarTopView_Previews: PreviewProvider {
    struct Demo: View {
        @State var b = -0.25
        @State var f = 0.3
        @State var speakers = CarTopView_Previews.sample
        var body: some View {
            CarTopView(balance: $b, fader: $f, speakers: speakers,
                       onToggleSpeaker: { id in
                           if let i = speakers.firstIndex(where: { $0.id == id }) { speakers[i].isOn.toggle() }
                       },
                       onOpenSpeaker: { _ in })
            .padding()
        }
    }
    static let sample: [CarSpeaker] = [
        CarSpeaker(id: "dash_l", name: "palubka l", isOn: true, isAvailable: true, level: 1),
        CarSpeaker(id: "dash_r", name: "palubka p", isOn: true, isAvailable: true, level: 1),
        CarSpeaker(id: "front_door_l", name: "přední dveře l", isOn: true, isAvailable: true, level: 1),
        CarSpeaker(id: "front_door_r", name: "přední dveře p", isOn: true, isAvailable: true, level: 1),
        CarSpeaker(id: "rear_door_l", name: "zadní dveře l", isOn: true, isAvailable: true, level: 1),
        CarSpeaker(id: "rear_door_r", name: "zadní dveře p", isOn: false, isAvailable: true, level: 1),
        CarSpeaker(id: "pillar_l", name: "d sloupek l", isOn: true, isAvailable: true, level: 1),
        CarSpeaker(id: "pillar_r", name: "d sloupek p", isOn: true, isAvailable: true, level: 1),
        CarSpeaker(id: "sub_center", name: "sub a centr", isOn: false, isAvailable: false, level: 1),
    ]
    static var previews: some View {
        Group {
            Demo().previewLayout(.fixed(width: 320, height: 560))
            Demo().previewLayout(.fixed(width: 320, height: 560)).preferredColorScheme(.dark)
        }
    }
}
#endif
