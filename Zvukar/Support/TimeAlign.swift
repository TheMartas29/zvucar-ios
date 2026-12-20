import Foundation

/// Časové sladění: repro blíž k hlavě řidiče se zpozdí, aby zvuk ze všech dorazil naráz.
enum TimeAlign {
    /// Rychlost zvuku ve vzduchu při ~20 °C, cm za milisekundu.
    static let speedCmPerMs = 34.3
    static let maxDelayMs = 20.0

    /// Odhad vzdáleností repráků od hlavy řidiče v Q7 4L (levostranné řízení), cm.
    /// Z docs/zvukar_profily.json (meta.distances_cm_driver), stejné jako na Pi.
    static let defaultDistancesCm: [String: Double] = Profiles.file?.meta.distancesCmDriver ?? [
        "dash_l": 90, "dash_r": 135, "front_door_l": 85, "front_door_r": 140,
        "rear_door_l": 95, "rear_door_r": 140, "pillar_l": 215, "pillar_r": 235, "sub_center": 240,
    ]

    /// Zpoždění v ms (zaokrouhlené na 0,05 ms, max 20 ms). Nejvzdálenější repro má 0.
    static func delays(distancesCm: [String: Double]) -> [String: Double] {
        let valid = distancesCm.filter { $0.value.isFinite && $0.value >= 0 }
        guard let far = valid.values.max() else { return [:] }
        var out: [String: Double] = [:]
        for (id, d) in valid {
            let ms = min((far - d) / speedCmPerMs, maxDelayMs)
            out[id] = (ms / 0.05).rounded() * 0.05
        }
        return out
    }
}
