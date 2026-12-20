import Foundation

/// Vestavěné zvukové profily a odhady geometrie z rešerše (docs/zvukar_profily.json, kopie v Resources).
/// Na Pi jsou profily stejné; appka je potřebuje pro demo režim, poslechovou pozici a výchozí vzdálenosti.
struct ProfileFile: Decodable {
    struct Meta: Decodable {
        let distancesCmDriver: [String: Double]
        enum CodingKeys: String, CodingKey { case distancesCmDriver = "distances_cm_driver" }
    }
    struct ProfileGlobal: Decodable {
        let balance, fader, subDb, bassDb, trebleDb: Double
        enum CodingKeys: String, CodingKey {
            case balance, fader, subDb = "sub_db", bassDb = "bass_db", trebleDb = "treble_db"
        }
    }
    struct ProfileChannel: Decodable {
        let gainDb: Double
        let delayMs: Double
        let hpf: Filter?
        let lpf: Filter?
        let mute: Bool?
        enum CodingKeys: String, CodingKey { case gainDb = "gain_db", delayMs = "delay_ms", hpf, lpf, mute }
    }
    struct Profile: Decodable {
        let id: String
        let name: String
        let eq10: [Double]
        let loudness: Bool
        let global: ProfileGlobal?
        let channels: [String: ProfileChannel]?
    }
    let meta: Meta
    let profiles: [Profile]
}

enum Profiles {
    static let file: ProfileFile? = {
        guard let url = Bundle(for: BundleToken.self).url(forResource: "zvukar_profily", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ProfileFile.self, from: data)
    }()

    static var all: [ProfileFile.Profile] { file?.profiles ?? [] }
    static func profile(_ id: String) -> ProfileFile.Profile? { all.first { $0.id == id } }

    /// Poslechové pozice (přepínač všichni / řidič): mění jen úrovně a zpoždění kanálů, EQ zůstává.
    static let positionIds = ["vsichni", "ridic"]

    static var builtinPresets: [BuiltinPreset] { all.map { BuiltinPreset(id: $0.id, name: $0.name) } }
}

private final class BundleToken {}
