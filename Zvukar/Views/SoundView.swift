import SwiftUI

/// Záložka "eq": 10pásmový ekvalizér, předzesílení, subwoofer.
struct SoundView: View {
    @EnvironmentObject var store: DSPStore
    @State private var confirmReset = false

    var body: some View {
        NavigationView {
            List {
                LinkHeader()
                if let s = store.state {
                    if s.hasEQ {
                        Section(footer: Text("táhni nahoru a dolů, dvojklik vrátí pásmo na nulu. předzesílení se samo sníží, aby se zvuk nepřebudil")) {
                            EQ10View()
                            HStack {
                                Text("předzesílení")
                                Spacer()
                                Text(store.preampDb == 0 ? "0 db" : String(format: "%.1f db", store.preampDb)).monospacedDigit().foregroundColor(.secondary)
                            }
                            Button(store.lastBuiltin.flatMap { id in s.builtinPresets?.first { $0.id == id }?.displayName }
                                    .map { "zpět na profil \($0)" } ?? "vynulovat ekvalizér") {
                                confirmReset = true
                            }
                            .disabled(!store.link.isUsable)
                        }
                    } else {
                        Section { Text("ekvalizér tahle verze pi neumí, aktualizuj pi").foregroundColor(.secondary) }
                    }
                    subSection(s)
                } else if store.link.isUsable {
                    Section { HStack { ProgressView(); Text("načítám stav") } }
                }
            }
            .listStyle(.insetGrouped)
            .refreshable { await store.refreshAsync() }
            .navigationTitle("ekvalizér")
            .alert(isPresented: $confirmReset) {
                Alert(title: Text(store.lastBuiltin == nil ? "vynulovat ekvalizér?" : "vrátit ekvalizér na profil?"),
                      primaryButton: .destructive(Text("vrátit")) { Haptics.tap(); store.resetEQToProfile() },
                      secondaryButton: .cancel(Text("zrušit")))
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private func subSection(_ s: DSPState) -> some View {
        let available = s.channels.first { $0.id == "sub_center" }?.isAvailable ?? true
        Section(header: Text("subwoofer"), footer: available ? nil : Text("sub zatím není zapojený, připravujeme")) {
            ParamSlider(label: "sub", path: "global.sub_db")
                .disabled(!available)
                .opacity(available ? 1 : 0.4)
        }
    }
}

/// Matematika svislého posuvníku (testovaná).
enum VerticalSliderMath {
    /// y = 0 nahoře. Vrací hodnotu v rozsahu zaokrouhlenou na krok.
    static func value(y: CGFloat, height: CGFloat, range: ClosedRange<Double>, step: Double) -> Double {
        guard height > 0 else { return range.lowerBound }
        let frac = 1 - Double(min(max(y / height, 0), 1))
        let v = range.lowerBound + frac * (range.upperBound - range.lowerBound)
        return min(max((v / step).rounded() * step, range.lowerBound), range.upperBound)
    }

    static func y(of value: Double, height: CGFloat, range: ClosedRange<Double>) -> CGFloat {
        let frac = (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound)
        return height * CGFloat(1 - frac)
    }
}

struct EQ10View: View {
    @EnvironmentObject var store: DSPStore

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<10, id: \.self) { i in
                EQBandView(index: i)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 8)
        .disabled(!store.link.isUsable)
    }
}

/// Jedno pásmo: během tažení lokální hodnota, do store jen `drag` a na konci `endDrag`.
struct EQBandView: View {
    @EnvironmentObject var store: DSPStore
    let index: Int
    @State private var live: Double?

    var body: some View {
        let path = "global.eq10.\(index)"
        let v = live ?? store.double(path)
        VStack(spacing: 4) {
            Text(v == 0 ? "0" : String(format: "%+.0f", v))
                .font(.system(size: 10).monospacedDigit())
                .foregroundColor(v == 0 ? .secondary : .accentColor)
            VerticalSlider(value: Binding(get: { v }, set: { nv in
                if live == nil { store.set(path, nv) } else { live = nv; store.drag(path, nv) }
            }), range: -12...12, step: 0.5, onEditingChanged: { began in
                if began { live = store.double(path) } else { store.endDrag(path); live = nil }
            })
                .frame(height: 170)
                .accessibilityLabel("pásmo \(GlobalParams.eqLabels[index]) hz")
            Text(GlobalParams.eqLabels[index])
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

struct VerticalSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var onEditingChanged: (Bool) -> Void = { _ in }
    @State private var dragging = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            let knobY = VerticalSliderMath.y(of: value, height: h, range: range)
            let zeroY = VerticalSliderMath.y(of: 0, height: h, range: range)
            ZStack(alignment: .top) {
                Capsule().fill(Color(.tertiarySystemFill)).frame(width: 4)
                Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 12, height: 1).offset(y: zeroY)
                Capsule().fill(Color.accentColor)
                    .frame(width: 4, height: abs(knobY - zeroY))
                    .offset(y: min(knobY, zeroY))
                Circle()
                    .fill(Color(.systemBackground))
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .frame(width: 20, height: 20)
                    .offset(y: knobY - 10)
            }
            .frame(width: g.size.width, height: h)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 1).onChanged { d in
                if !dragging { dragging = true; onEditingChanged(true) }
                let nv = VerticalSliderMath.value(y: d.location.y, height: h, range: range, step: step)
                if nv != value {
                    if nv == 0 || (nv.truncatingRemainder(dividingBy: 3) == 0) { Haptics.selection() }
                    value = nv
                }
            }.onEnded { _ in
                dragging = false
                onEditingChanged(false)
            })
            .onTapGesture(count: 2) {
                Haptics.tap()
                value = 0
            }
            .opacity(enabled ? 1 : 0.4)
        }
        .accessibilityElement()
        .accessibilityValue(String(format: "%.1f db", value))
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: value = min(value + 1, range.upperBound)
            case .decrement: value = max(value - 1, range.lowerBound)
            @unknown default: break
            }
        }
    }
}
