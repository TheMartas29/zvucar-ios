import SwiftUI

/// Záložka "zvuk": profily, hlasitost, auto shora (balance, fader, repráky), tón, poslechová pozice.
struct MainView: View {
    @EnvironmentObject var store: DSPStore
    @State private var openSpeaker: SpeakerRef?

    var body: some View {
        NavigationView {
            List {
                LinkHeader()
                if let s = store.state {
                    Section {
                        ProfileChips()
                            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    }
                    Section {
                        VolumeControl()
                    }
                    Section(footer: Text("táhni kroužek pro balance a fader, dvojklik vrátí na střed. klepnutí na repro ho ztlumí, podržení otevře nastavení")) {
                        CarSection(openSpeaker: $openSpeaker)
                        if Profiles.profile("ridic") != nil {
                            PositionPicker()
                        }
                    }
                    Section(header: Text("tón")) {
                        ParamSlider(label: "basy", path: "global.bass_db")
                        ParamSlider(label: "výšky", path: "global.treble_db")
                        if s.hasLoudness {
                            ParamToggle(label: "loudness", path: "global.loudness")
                        }
                    }
                } else if store.link.isUsable {
                    Section { HStack { ProgressView(); Text("načítám stav") } }
                }
            }
            .listStyle(.insetGrouped)
            .refreshable { await store.refreshAsync() }
            .navigationTitle("zvuCar")
            .sheet(item: $openSpeaker) { ref in
                SpeakerSheet(channelId: ref.id).environmentObject(store)
            }
        }
        .navigationViewStyle(.stack)
    }
}

/// Poslechová pozice všichni / řidič (mění zpoždění a úrovně, EQ zůstává).
struct PositionPicker: View {
    @EnvironmentObject var store: DSPStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("poslech pro").font(.subheadline)
            Picker("poslech pro", selection: Binding(get: { store.currentPosition ?? "" },
                                                     set: { store.setPosition($0) })) {
                Text("všechny").tag("vsichni")
                Text("řidiče").tag("ridic")
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("position")
        }
        .padding(.vertical, 4)
        .disabled(!store.link.isUsable)
    }
}

struct SpeakerRef: Identifiable { let id: String }

/// Napojení pohledu na auto (Views/Car/CarTopView) na stav.
/// Při tažení poslechového bodu drží polohu lokálně a do store posílá jen `drag` (bez publikace stavu).
struct CarSection: View {
    @EnvironmentObject var store: DSPStore
    @Binding var openSpeaker: SpeakerRef?
    @State private var liveBalance: Double?
    @State private var liveFader: Double?
    @State private var settle: DispatchWorkItem?

    var body: some View {
        CarTopView(
            balance: Binding(get: { liveBalance ?? store.double("global.balance") },
                             set: { liveBalance = $0; store.drag("global.balance", $0); settleLater() }),
            fader: Binding(get: { liveFader ?? store.double("global.fader") },
                           set: { liveFader = $0; store.drag("global.fader", $0); settleLater() }),
            speakers: CarSection.speakers(store.state),
            listening: store.currentPosition == "ridic" ? .driver : .all,
            onToggleSpeaker: { store.toggleSpeaker($0) },
            onOpenSpeaker: { id in
                Haptics.tap()
                openSpeaker = SpeakerRef(id: id)
            })
            .frame(maxWidth: .infinity)
            .frame(height: 340)
            .disabled(!store.link.isUsable)
    }

    /// Po ukončení tažení zapsat stav jednou a vrátit se k hodnotám ze store.
    private func settleLater() {
        settle?.cancel()
        let item = DispatchWorkItem {
            store.endDrag("global.balance")
            store.endDrag("global.fader")
            liveBalance = nil
            liveFader = nil
        }
        settle = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    static func speakers(_ s: DSPState?) -> [CarSpeaker] {
        (s?.channels ?? []).map { ch in
            CarSpeaker(id: ch.id, name: ch.name, isOn: !ch.mute, isAvailable: ch.isAvailable,
                       level: min(max((ch.gainDb + 30) / 36, 0), 1))
        }
    }
}

struct VolumeControl: View {
    @EnvironmentObject var store: DSPStore
    @State private var live: Double?

    var body: some View {
        let muted = store.bool("global.mute")
        let volume = live ?? store.double("global.volume_db")
        VStack(spacing: 8) {
            HStack {
                Text("hlasitost").font(.headline)
                Spacer()
                Text(muted ? "ztlumeno" : String(format: "%.0f db", volume))
                    .monospacedDigit()
                    .foregroundColor(muted ? .red : .secondary)
            }
            HStack(spacing: 12) {
                Button {
                    Haptics.tap()
                    store.set("global.mute", !muted)
                } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.fill")
                        .font(.title2)
                        .frame(width: 36, height: 36)
                        .foregroundColor(muted ? .red : .accentColor)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(muted ? "zapnout zvuk" : "ztlumit")
                // během tažení lokální hodnota, do Pi throttlovaně jen poslední (store.drag)
                Slider(value: Binding(get: { volume }, set: { v in
                    let r = (v * 2).rounded() / 2
                    if live == nil { store.set("global.volume_db", r) } else if live != r { live = r; store.drag("global.volume_db", r) }
                }), in: -60...0, step: 0.5, onEditingChanged: { began in
                    if began { live = store.double("global.volume_db") } else { store.endDrag("global.volume_db"); live = nil }
                })
                    .accessibilityIdentifier("slider.global.volume_db")
                Image(systemName: "speaker.wave.3.fill").foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 6)
        .disabled(!store.link.isUsable)
    }
}

/// Vodorovný řádek profilů (vestavěné bez poslechových pozic + vlastní + uložit).
struct ProfileChips: View {
    @EnvironmentObject var store: DSPStore
    @State private var saving = false

    var body: some View {
        let s = store.state
        let builtins = (s?.builtinPresets ?? []).filter { !Profiles.positionIds.contains($0.id) }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(builtins) { p in
                    chip(p.displayName, active: s?.activePreset == p.id) { store.loadPreset(p.id) }
                }
                ForEach(s?.presets ?? [], id: \.self) { name in
                    chip(name, active: s?.activePreset == name, custom: true) { store.loadPreset(name) }
                }
                Button {
                    Haptics.tap()
                    saving = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("uložit")
                    }
                        .font(.subheadline)
                        .fixedSize()
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .overlay(Capsule().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4])))
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 16)
        }
        // jemné zprůhlednění okrajů naznačí, že řádek jde posunout
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04),
                                     .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .disabled(!store.link.isUsable)
        .sheet(isPresented: $saving) { SavePresetSheet().environmentObject(store) }
    }

    private func chip(_ title: String, active: Bool, custom: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 4) {
                if custom { Image(systemName: "person.fill").imageScale(.small) }
                Text(title).font(.subheadline.weight(active ? .semibold : .regular)).lineLimit(1)
            }
            .foregroundColor(active ? .white : .primary)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(active ? Color.accentColor : Color(.tertiarySystemFill)))
        }
        .buttonStyle(.borderless)
        .accessibilityValue(active ? "aktivní" : "")
    }
}

struct SavePresetSheet: View {
    @EnvironmentObject var store: DSPStore
    @Environment(\.presentationMode) private var presentation
    @State private var name = ""

    var body: some View {
        NavigationView {
            Form {
                Section(footer: Text("uloží ekvalizér, tón, repráky a zpoždění. hlasitost se neukládá")) {
                    TextField("název profilu", text: $name)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .submitLabel(.done)
                        .onSubmit(save)
                }
            }
            .navigationTitle("nový profil")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("zrušit") { presentation.wrappedValue.dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("uložit", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Haptics.success()
        store.savePreset(name)
        presentation.wrappedValue.dismiss()
    }
}

/// Jednoduché nastavení jednoho repráku (z pohledu na auto).
struct SpeakerSheet: View {
    @EnvironmentObject var store: DSPStore
    @Environment(\.presentationMode) private var presentation
    @AppStorage("zvukar.pro") private var pro = false
    let channelId: String

    var body: some View {
        let ch = store.state?.channels.first { $0.id == channelId }
        let base = "channels.\(channelId)"
        NavigationView {
            Form {
                if ch?.isAvailable == false {
                    Section { Text("tenhle repro zatím není zapojený, připravujeme").foregroundColor(.secondary) }
                } else {
                    Section {
                        Toggle("hraje", isOn: Binding(get: { !(ch?.mute ?? false) }, set: { Haptics.selection(); store.set("\(base).mute", !$0) }))
                        ParamSlider(label: "úroveň", path: "\(base).gain_db")
                    }
                    Section(header: Text("vyzkoušet"), footer: Text("tichý šum jen z tohoto repráku, sám se vypne po 30 s")) {
                        if store.testToneChannel == channelId {
                            Button("zastavit tón") { store.testTone(channel: nil) }.foregroundColor(.red)
                        } else {
                            Button("pustit testovací šum") { Haptics.tap(); store.testTone(channel: channelId, kind: "pink") }
                        }
                    }
                    if pro {
                        Section {
                            NavigationLink("podrobné nastavení", destination: ChannelDetailView(channelId: channelId).environmentObject(store))
                        }
                    }
                }
            }
            .disabled(!store.link.isUsable)
            .navigationTitle(ch?.name ?? channelId)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("hotovo") { presentation.wrappedValue.dismiss() } }
            }
        }
    }
}
