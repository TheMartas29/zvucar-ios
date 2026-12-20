import SwiftUI

/// Posuvník napojený na cestu parametru. Během tažení drží vlastní lokální hodnotu (UI nečeká
/// na Pi ani na publikaci stavu), do store jde jen `drag` (throttlované odeslání poslední hodnoty)
/// a na konci jednou `endDrag`.
struct ParamSlider: View {
    @EnvironmentObject var store: DSPStore
    let label: String
    let path: String
    var unit: String = "db"
    var logScale = false
    var format: (Double) -> String = { String(format: "%.1f", $0) }

    @State private var live: Double?

    var body: some View {
        if case .number(let range, let step)? = ParamSpec.spec(for: path) {
            let shown = live ?? store.double(path)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(label)
                    Spacer()
                    Text("\(format(shown)) \(unit)")
                        .monospacedDigit()
                        .foregroundColor(.secondary)
                        .accessibilityIdentifier("value.\(path)")
                }
                if logScale {
                    Slider(value: Binding(
                        get: { LogScale.position(of: shown, in: range) },
                        set: { update(LogScale.value(at: $0, in: range).rounded()) }),
                           in: 0...1, onEditingChanged: editing)
                        .accessibilityIdentifier("slider.\(path)")
                } else {
                    Slider(value: Binding(get: { shown }, set: { update(($0 / step).rounded() * step) }),
                           in: range, step: step, onEditingChanged: editing)
                        .accessibilityIdentifier("slider.\(path)")
                }
            }
            .disabled(!store.link.isUsable)
        }
    }

    private func update(_ v: Double) {
        if live == nil {
            // změna bez tažení (VoiceOver, klepnutí do dráhy): rovnou do stavu
            store.set(path, v)
            return
        }
        guard live != v else { return }
        live = v
        store.drag(path, v)
    }

    private func editing(_ began: Bool) {
        if began {
            live = store.double(path)
        } else {
            store.endDrag(path)
            live = nil
        }
    }
}

struct ParamToggle: View {
    @EnvironmentObject var store: DSPStore
    let label: String
    let path: String

    var body: some View {
        Toggle(label, isOn: Binding(get: { store.bool(path) }, set: { store.set(path, $0) }))
            .accessibilityIdentifier("toggle.\(path)")
            .disabled(!store.link.isUsable)
    }
}

enum Fmt {
    static func hz(_ v: Double) -> String {
        v >= 1000 ? String(format: "%.1f k", v / 1000) : String(format: "%.0f", v)
    }
    static func ms(_ v: Double) -> String { String(format: "%.2f", v) }
    static func pct(_ v: Double) -> String { String(format: "%.0f", v * 100) }
    static func q(_ v: Double) -> String { String(format: "%.2f", v) }
}

/// Řádek se stavem připojení a chybou, ukazuje se nahoře na každé obrazovce.
struct LinkHeader: View {
    @EnvironmentObject var store: DSPStore

    var body: some View {
        Section {
            HStack {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(store.link.text).accessibilityIdentifier("link-status")
                Spacer()
                if store.link == .scanning || store.link == .connecting { ProgressView() }
            }
            if let e = store.lastError {
                Text(e).foregroundColor(.red).accessibilityIdentifier("last-error")
            }
        }
    }

    private var color: Color {
        switch store.link {
        case .ready: return .green
        case .demo: return .blue
        case .scanning, .connecting: return .orange
        default: return .red
        }
    }
}
