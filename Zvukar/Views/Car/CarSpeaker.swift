import CoreGraphics
import Foundation

/// Jeden reproduktorový kanál v pohledu na auto shora.
/// `level` je základní úroveň 0...1 od volajícího (např. z gainu kanálu);
/// skutečná síla v náhledu se z ní dopočítá přes balance, fader a `isOn`.
struct CarSpeaker: Identifiable, Equatable {
    let id: String
    let name: String
    var isOn: Bool
    var isAvailable: Bool
    var level: Double
}

/// Geometrie a výpočty pohledu na auto (čisté funkce, testovatelné bez UI).
/// Souřadnice v karoserii: x 0...1 zleva doprava, y 0...1 od předku dozadu (předek nahoře).
enum CarGeometry {
    /// Poměr šířka/délka karoserie (Q7 4L: 1,98 × 5,09 m).
    static let bodyAspect: CGFloat = 1.98 / 5.09
    /// Poměr celého plátna (karoserie + zrcátka a okraje).
    static let canvasAspect: CGFloat = bodyAspect * 1.24 / 1.04

    /// Symboly repráků. Kanál sub_center má dva symboly (centr na palubce a sub v rezervě).
    struct Spot: Equatable {
        let id: String
        let symbolKey: String
        let point: CGPoint
        let isSub: Bool
    }

    static let spots: [Spot] = [
        Spot(id: "dash_l", symbolKey: "dash_l", point: CGPoint(x: 0.16, y: 0.322), isSub: false),
        Spot(id: "dash_r", symbolKey: "dash_r", point: CGPoint(x: 0.84, y: 0.322), isSub: false),
        Spot(id: "sub_center", symbolKey: "center", point: CGPoint(x: 0.5, y: 0.318), isSub: false),
        Spot(id: "front_door_l", symbolKey: "front_door_l", point: CGPoint(x: 0.06, y: 0.43), isSub: false),
        Spot(id: "front_door_r", symbolKey: "front_door_r", point: CGPoint(x: 0.94, y: 0.43), isSub: false),
        Spot(id: "rear_door_l", symbolKey: "rear_door_l", point: CGPoint(x: 0.06, y: 0.585), isSub: false),
        Spot(id: "rear_door_r", symbolKey: "rear_door_r", point: CGPoint(x: 0.94, y: 0.585), isSub: false),
        Spot(id: "pillar_l", symbolKey: "pillar_l", point: CGPoint(x: 0.12, y: 0.805), isSub: false),
        Spot(id: "pillar_r", symbolKey: "pillar_r", point: CGPoint(x: 0.88, y: 0.805), isSub: false),
        Spot(id: "sub_center", symbolKey: "sub", point: CGPoint(x: 0.5, y: 0.888), isSub: true),
    ]

    // Poslechový bod: rozsah v kabině.
    static let listenCenter = CGPoint(x: 0.5, y: 0.56)
    static let listenSpanX: CGFloat = 0.30
    static let listenSpanY: CGFloat = 0.17
    /// Pod tímto poloměrem (v jednotkách balance/fader) bod skočí do středu.
    static let snapRadius: Double = 0.07

    /// Bod v karoserii pro dané balance (-1 vlevo ... +1 vpravo) a fader (-1 vzadu ... +1 vpředu).
    static func listenPoint(balance: Double, fader: Double) -> CGPoint {
        CGPoint(x: listenCenter.x + CGFloat(clamp(balance)) * listenSpanX,
                y: listenCenter.y - CGFloat(clamp(fader)) * listenSpanY)
    }

    /// Opačný převod: bod v karoserii → (balance, fader), oříznuto, zaokrouhleno na 0,01, se snapem do středu.
    static func values(at p: CGPoint) -> (balance: Double, fader: Double, snapped: Bool) {
        var b = clamp(Double((p.x - listenCenter.x) / listenSpanX))
        var f = clamp(Double((listenCenter.y - p.y) / listenSpanY))
        b = (b * 100).rounded() / 100
        f = (f * 100).rounded() / 100
        if (b * b + f * f).squareRoot() < snapRadius { return (0, 0, true) }
        return (b, f, false)
    }

    /// Síla repráku 0...1 v náhledu: stejná logika jako DSP v Pi (balance a fader jen ztlumují).
    static func effectiveLevel(id: String, base: Double, isOn: Bool, isAvailable: Bool,
                               balance: Double, fader: Double) -> Double {
        guard isOn, isAvailable else { return 0 }
        var g = max(0, min(1, base))
        let b = clamp(balance), f = clamp(fader)
        if id.hasSuffix("_l"), b > 0 { g *= 1 - b }
        if id.hasSuffix("_r"), b < 0 { g *= 1 + b }
        if id.hasPrefix("dash") || id.hasPrefix("front_door") {
            if f < 0 { g *= 1 + f }
        } else if id.hasPrefix("rear_door") || id.hasPrefix("pillar") {
            if f > 0 { g *= 1 - f }
        }
        return max(0, min(1, g))
    }

    /// Text pro VoiceOver k poslechovému bodu.
    static func listenDescription(balance: Double, fader: Double) -> String {
        func side(_ v: Double, _ neg: String, _ pos: String) -> String {
            let pct = Int((abs(v) * 100).rounded())
            if pct == 0 { return "střed" }
            return "\(v < 0 ? neg : pos) \(pct) procent"
        }
        return "do stran \(side(balance, "vlevo", "vpravo")), předek zadek \(side(fader, "vzadu", "vpředu"))"
    }

    static func clamp(_ v: Double) -> Double { max(-1, min(1, v.isFinite ? v : 0)) }
}
