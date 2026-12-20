import SwiftUI

/// Pomocník časového sladění: vzdálenost repráků od hlavy řidiče → zpoždění kanálů.
struct TimeAlignView: View {
    @EnvironmentObject var store: DSPStore
    @State private var distances: [String: Double] = TimeAlignStorage.load()
    @State private var applied = false

    var body: some View {
        let channels = (store.state?.channels ?? []).filter(\.isAvailable)
        let delays = TimeAlign.delays(distancesCm: distances.filter { id, _ in channels.contains { $0.id == id } })
        Form {
            LinkHeader()
            Section(header: Text("vzdálenost od hlavy řidiče"),
                    footer: Text("změř metrem od středu hlavy (opěrka) ke středu repráku. předvyplněné jsou odhady pro q7. vzdálenější repro hraje hned, bližší se o kousek zpozdí, aby zvuk dorazil ze všech stran naráz")) {
                ForEach(channels) { ch in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(ch.name)
                            Spacer()
                            Text(String(format: "%.0f cm", distances[ch.id] ?? 100)).monospacedDigit()
                        }
                        HStack {
                            Text(String(format: "zpoždění %.2f ms", delays[ch.id] ?? 0))
                                .font(.caption).foregroundColor(.secondary).monospacedDigit()
                            Spacer()
                            Stepper(value: Binding(get: { distances[ch.id] ?? 100 },
                                                   set: { distances[ch.id] = $0; applied = false; TimeAlignStorage.save(distances) }),
                                    in: 10...400, step: 5) { EmptyView() }
                                .labelsHidden()
                                .accessibilityLabel("vzdálenost \(ch.name)")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            Section {
                Button(applied ? "použito" : "použít zpoždění") {
                    Haptics.success()
                    store.applyDelays(delays)
                    applied = true
                }
                .disabled(!store.link.isUsable || channels.isEmpty)
                Button("vypnout sladění (vše 0 ms)") {
                    Haptics.tap()
                    store.applyDelays(Dictionary(uniqueKeysWithValues: channels.map { ($0.id, 0.0) }))
                    applied = false
                }
                .foregroundColor(.red)
                .disabled(!store.link.isUsable)
                Button("vrátit odhady vzdáleností") {
                    distances = TimeAlign.defaultDistancesCm
                    TimeAlignStorage.save(distances)
                    applied = false
                }
            }
        }
        .navigationTitle("časové sladění")
        .navigationBarTitleDisplayMode(.inline)
    }
}

enum TimeAlignStorage {
    static let key = "zvukar.distances"

    static func load(_ defaults: UserDefaults = .standard) -> [String: Double] {
        guard let d = defaults.data(forKey: key),
              let m = try? JSONDecoder().decode([String: Double].self, from: d) else { return TimeAlign.defaultDistancesCm }
        return TimeAlign.defaultDistancesCm.merging(m) { _, new in new }
    }

    static func save(_ m: [String: Double], _ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(m), forKey: key)
    }
}
