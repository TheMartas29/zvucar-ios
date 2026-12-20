import SwiftUI

struct ChannelsView: View {
    @EnvironmentObject var store: DSPStore

    var body: some View {
            List {
                LinkHeader()
                Section(header: Text("repráky")) {
                    ForEach(store.state?.channels ?? []) { ch in
                        NavigationLink(destination: ChannelDetailView(channelId: ch.id).environmentObject(store)) {
                            HStack {
                                Text(ch.name).foregroundColor(ch.isAvailable ? .primary : .secondary)
                                Spacer()
                                if !ch.isAvailable { Text("připravujeme").font(.caption).foregroundColor(.secondary) }
                                if store.testToneChannel == ch.id { Image(systemName: "speaker.wave.2.fill").foregroundColor(.orange).accessibilityIdentifier("tone-on.\(ch.id)") }
                                if ch.mute { Image(systemName: "speaker.slash").foregroundColor(.secondary) }
                                Text(String(format: "%.1f db", ch.gainDb)).monospacedDigit().foregroundColor(.secondary)
                            }
                        }
                        .accessibilityIdentifier("channel.\(ch.id)")
                    }
                }
                if store.state?.hasMapping == true {
                    MappingSection()
                }
            }
            .refreshable { await store.refreshAsync() }
            .navigationTitle("kanály")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct ChannelDetailView: View {
    @EnvironmentObject var store: DSPStore
    let channelId: String
    @State private var sineFreq: Double = 1000

    private var base: String { "channels.\(channelId)" }
    private var channel: ChannelParams? { store.state?.channels.first { $0.id == channelId } }

    var body: some View {
        Form {
            LinkHeader()
            Section(header: Text("úroveň")) {
                ParamSlider(label: "zesílení", path: "\(base).gain_db")
                ParamToggle(label: "ztlumit", path: "\(base).mute")
                ParamToggle(label: "otočit polaritu", path: "\(base).invert")
                ParamSlider(label: "zpoždění", path: "\(base).delay_ms", unit: "ms", format: Fmt.ms)
            }
            Section(header: Text("horní propust hpf"), footer: Text("ořízne basy pod frekvencí")) {
                ParamToggle(label: "zapnuto", path: "\(base).hpf.on")
                ParamSlider(label: "frekvence", path: "\(base).hpf.freq", unit: "hz", logScale: true, format: Fmt.hz)
            }
            Section(header: Text("dolní propust lpf"), footer: Text("ořízne výšky nad frekvencí")) {
                ParamToggle(label: "zapnuto", path: "\(base).lpf.on")
                ParamSlider(label: "frekvence", path: "\(base).lpf.freq", unit: "hz", logScale: true, format: Fmt.hz)
            }
            ForEach(0..<3, id: \.self) { i in
                Section(header: Text("ekvalizér pásmo \(i + 1)")) {
                    ParamSlider(label: "frekvence", path: "\(base).peq.\(i).freq", unit: "hz", logScale: true, format: Fmt.hz)
                    ParamSlider(label: "zesílení", path: "\(base).peq.\(i).gain_db")
                    ParamSlider(label: "šířka q", path: "\(base).peq.\(i).q", unit: "", logScale: true, format: Fmt.q)
                }
            }
            Section(header: Text("testovací tón"), footer: Text("tiše, jen do tohoto kanálu, sám se vypne po 30 s")) {
                Button("růžový šum") { store.testTone(channel: channelId, kind: "pink") }
                    .accessibilityIdentifier("tone-pink")
                VStack(alignment: .leading) {
                    Button("sinus \(Fmt.hz(sineFreq)) hz") { store.testTone(channel: channelId, kind: "sine", freq: sineFreq) }
                        .accessibilityIdentifier("tone-sine")
                    Slider(value: Binding(get: { LogScale.position(of: sineFreq, in: 20...20000) },
                                          set: { sineFreq = LogScale.value(at: $0, in: 20...20000).rounded() }), in: 0...1)
                }
                Button("zastavit tón") { store.testTone(channel: nil) }
                    .foregroundColor(.red)
                    .disabled(store.testToneChannel == nil)
                    .accessibilityIdentifier("tone-stop")
            }
            .disabled(!store.link.isUsable)
        }
        .navigationTitle(channel?.name ?? channelId)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Přiřazení kanálů k výstupům zvukovky (když repráky nejsou zapojené podle plánu).
struct MappingSection: View {
    @EnvironmentObject var store: DSPStore
    @State private var confirmReset = false

    var body: some View {
        Section(header: Text("přiřazení repráků"),
                footer: Text("který jack zvukovky hraje do kterého repráku. změna prohodí dva kanály. tlačítkem s repráčkem pustíš test tón")) {
            ForEach(store.state?.channels.filter { $0.output != nil } ?? []) { ch in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ch.name)
                        if ch.id == "sub_center" {
                            Text(CardOutput.label(ch.output ?? "")).font(.caption).foregroundColor(.secondary)
                        } else {
                            Menu {
                                ForEach(CardOutput.all, id: \.self) { o in
                                    Button {
                                        store.setOutput(channel: ch.id, to: o)
                                    } label: {
                                        if o == ch.output { Label(CardOutput.label(o), systemImage: "checkmark") } else { Text(CardOutput.label(o)) }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(CardOutput.label(ch.output ?? ""))
                                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                                }
                            }
                            .accessibilityIdentifier("output.\(ch.id)")
                        }
                    }
                    Spacer()
                    Button {
                        if store.testToneChannel == ch.id { store.testTone(channel: nil) } else { store.testTone(channel: ch.id) }
                    } label: {
                        Image(systemName: store.testToneChannel == ch.id ? "stop.circle.fill" : "speaker.wave.2")
                            .imageScale(.large)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("map-tone.\(ch.id)")
                }
            }
            Button("výchozí přiřazení") { confirmReset = true }
                .foregroundColor(.red)
                .accessibilityIdentifier("reset-mapping")
        }
        .disabled(!store.link.isUsable)
        .alert(isPresented: $confirmReset) {
            Alert(title: Text("vrátit výchozí přiřazení repráků?"),
                  message: Text("podle plánu zapojení"),
                  primaryButton: .destructive(Text("vrátit")) { store.resetMapping() },
                  secondaryButton: .cancel(Text("zrušit")))
        }
    }
}
