import SwiftUI

/// Záložka "víc": pro režim (kanály, časové sladění, přiřazení), profily, stav Pi, o appce.
struct StatusView: View {
    @EnvironmentObject var store: DSPStore
    @AppStorage("zvukar.pro") private var pro = false
    @State private var confirmReset = false

    var body: some View {
        NavigationView {
            Form {
                LinkHeader()
                Section(footer: Text(pro ? "pro režim ukazuje kanály, ekvalizér po kanálech, zpoždění, filtry a přiřazení repráků"
                                         : "běžný režim je jednoduchý. pro režim zpřístupní podrobné ladění jednotlivých repráků")) {
                    Toggle("pro režim", isOn: Binding(get: { pro }, set: { Haptics.selection(); pro = $0 }))
                        .accessibilityIdentifier("toggle-pro")
                }
                if pro {
                    Section(header: Text("ladění")) {
                        NavigationLink(destination: ChannelsView().environmentObject(store)) {
                            Label("kanály a přiřazení repráků", systemImage: "hifispeaker.2")
                        }
                        .accessibilityIdentifier("link-channels")
                        NavigationLink(destination: TimeAlignView().environmentObject(store)) {
                            Label("časové sladění", systemImage: "timer")
                        }
                        .accessibilityIdentifier("link-timealign")
                    }
                }
                Section {
                    NavigationLink(destination: PresetsView().environmentObject(store)) {
                        Label("moje profily", systemImage: "person.crop.circle")
                    }
                    .accessibilityIdentifier("link-presets")
                }
                if let st = store.state, st.hasChimes || st.hasPriorityDevice {
                    CarSettingsSection(state: st)
                }
                Section(header: Text("pi")) {
                    PiStatusRows(info: store.deviceInfo)
                }
                Section {
                    Button("načíst stav znovu") { store.refresh() }
                        .disabled(!store.link.isUsable)
                    Button("výchozí nastavení zvuku") { confirmReset = true }
                        .foregroundColor(.red)
                        .disabled(!store.link.isUsable)
                }
                Section(footer: Text("demo režim zkouší appku bez pi, nic se neposílá do auta")) {
                    Toggle("demo režim", isOn: Binding(get: { store.demo }, set: { store.setDemo($0) }))
                        .accessibilityIdentifier("toggle-demo")
                }
                #if DEBUG
                Section(header: Text("ladění spojení")) {
                    Button("simulovat výpadek spojení") { store.simulateDrop() }
                        .accessibilityIdentifier("debug-drop")
                }
                #endif
                Section(header: Text("o appce")) {
                    row("zvuCar", version)
                    Text("ovládání zvuku v audi q7 přes raspberry pi").foregroundColor(.secondary)
                }
            }
            .refreshable { await store.refreshAsync() }
            .navigationTitle("víc")
            .alert(isPresented: $confirmReset) {
                Alert(title: Text("vrátit výchozí nastavení zvuku?"),
                      message: Text("vlastní profily zůstanou"),
                      primaryButton: .destructive(Text("vrátit")) { store.resetDefaults() },
                      secondaryButton: .cancel(Text("zrušit")))
            }
        }
        .navigationViewStyle(.stack)
    }

    private var version: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] as? String ?? "?") (\(i?["CFBundleVersion"] as? String ?? "?"))"
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k); Spacer(); Text(v).foregroundColor(.secondary) }
    }

    private func yesNo(_ b: Bool?) -> String {
        guard let b = b else { return "?" }
        return b ? "připojená" : "chybí"
    }
}

/// Znělky a prioritní telefon. Starší Pi tato nastavení nezná, pak se sekce neukáže.
struct CarSettingsSection: View {
    @EnvironmentObject var store: DSPStore
    let state: DSPState

    var body: some View {
        Section(header: Text("auto"),
                footer: Text("prioritní telefon se po startu připojí jako první a hraje přednostně. po zrušení se jím stane první telefon, který se připojí")) {
            if let chimes = state.options?.chimes {
                Toggle("znělky", isOn: Binding(get: { chimes }, set: { store.setChimes($0) }))
                    .accessibilityIdentifier("toggle-chimes")
            }
            if let bt = state.bt {
                HStack {
                    Text("prioritní telefon")
                    Spacer()
                    Text(bt.priorityDevice ?? "první připojený")
                        .font(bt.priorityDevice == nil ? .body : .system(.body, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("row-priority")
                if bt.priorityDevice != nil {
                    Button("zrušit prioritní telefon") {
                        Haptics.selection()
                        store.clearPriorityDevice()
                    }
                    .foregroundColor(.red)
                    .accessibilityIdentifier("clear-priority")
                }
            }
        }
        .disabled(!store.link.isUsable)
    }
}

/// Správa vlastních profilů.
struct PresetsView: View {
    @EnvironmentObject var store: DSPStore
    @State private var saving = false
    @State private var editMode: EditMode = .inactive

    var body: some View {
        List {
            Section(footer: Text("profil uloží ekvalizér, tón, repráky a zpoždění, hlasitost ne. smazání tažením doleva")) {
                if (store.state?.presets ?? []).isEmpty {
                    Text("zatím žádný vlastní profil").foregroundColor(.secondary)
                }
                ForEach(store.state?.presets ?? [], id: \.self) { name in
                    Button {
                        Haptics.selection()
                        store.loadPreset(name)
                    } label: {
                        HStack {
                            Text(name).foregroundColor(.primary)
                            Spacer()
                            if store.state?.activePreset == name { Image(systemName: "checkmark") }
                        }
                    }
                }
                .onDelete { idx in
                    let names = store.state?.presets ?? []
                    idx.map { names[$0] }.forEach(store.deletePreset)
                }
                Button {
                    saving = true
                } label: {
                    Label("uložit aktuální nastavení", systemImage: "plus")
                }
            }
            .disabled(!store.link.isUsable)
        }
        .navigationTitle("moje profily")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.editMode, $editMode)
        .toolbar {
            if !(store.state?.presets ?? []).isEmpty {
                Button(editMode.isEditing ? "hotovo" : "upravit") {
                    withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                }
            }
        }
        .sheet(isPresented: $saving) { SavePresetSheet().environmentObject(store) }
    }
}

/// Stav Pi: sleduje jen DeviceInfo, takže status event každých 10 s překreslí jen tyto řádky.
struct PiStatusRows: View {
    @ObservedObject var info: DeviceInfo

    var body: some View {
        let d = info.status
        row("telefon v bluetooth", d.btAudio ?? "nic")
        row("hlavní zvukovka", yesNo(d.cards?.startech))
        row("malá zvukovka", yesNo(d.cards?.small))
        row("teplota cpu", d.cpuTemp.map { String(format: "%.0f °c", $0) } ?? "?")
        row("napájení", d.throttled.map { $0 ? "podpětí nebo přehřátí" : "v pořádku" } ?? "?")
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k); Spacer(); Text(v).foregroundColor(.secondary) }
    }

    private func yesNo(_ b: Bool?) -> String {
        guard let b = b else { return "?" }
        return b ? "připojená" : "chybí"
    }
}
