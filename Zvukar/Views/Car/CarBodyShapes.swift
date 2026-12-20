import SwiftUI

/// Vektorové tvary půdorysu SUV (styl dlouhého sedmimístného SUV, bez značky).
/// Všechny tvary kreslí v obdélníku karoserie: x 0...1 zleva doprava, y 0...1 od předku dozadu.
private extension CGRect {
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: minX + x * width, y: minY + y * height) }
    func r(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
        CGRect(x: minX + x0 * width, y: minY + y0 * height, width: (x1 - x0) * width, height: (y1 - y0) * height)
    }
}

/// Obrys karoserie s mírnými výdutěmi nad koly.
struct CarBodyOutline: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: r.p(0.5, 0.0))
        // pravá půlka: předek → bok → záď
        p.addQuadCurve(to: r.p(0.90, 0.012), control: r.p(0.78, 0.0))
        p.addQuadCurve(to: r.p(0.99, 0.075), control: r.p(0.985, 0.02))
        p.addQuadCurve(to: r.p(0.99, 0.25), control: r.p(1.005, 0.16))
        p.addLine(to: r.p(0.985, 0.62))
        p.addQuadCurve(to: r.p(0.99, 0.90), control: r.p(1.005, 0.76))
        p.addQuadCurve(to: r.p(0.90, 0.99), control: r.p(0.985, 0.98))
        p.addQuadCurve(to: r.p(0.5, 1.0), control: r.p(0.76, 1.0))
        // levá půlka zrcadlově
        p.addQuadCurve(to: r.p(0.10, 0.99), control: r.p(0.24, 1.0))
        p.addQuadCurve(to: r.p(0.01, 0.90), control: r.p(0.015, 0.98))
        p.addQuadCurve(to: r.p(0.015, 0.62), control: r.p(-0.005, 0.76))
        p.addLine(to: r.p(0.01, 0.25))
        p.addQuadCurve(to: r.p(0.01, 0.075), control: r.p(-0.005, 0.16))
        p.addQuadCurve(to: r.p(0.10, 0.012), control: r.p(0.015, 0.02))
        p.addQuadCurve(to: r.p(0.5, 0.0), control: r.p(0.22, 0.0))
        p.closeSubpath()
        return p
    }
}

/// Zrcátka (obě).
struct CarMirrors: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.addRoundedRect(in: r.r(-0.085, 0.272, 0.025, 0.300), cornerSize: CGSize(width: r.width * 0.03, height: r.width * 0.03))
        p.addRoundedRect(in: r.r(0.975, 0.272, 1.085, 0.300), cornerSize: CGSize(width: r.width * 0.03, height: r.width * 0.03))
        return p
    }
}

/// Pneumatiky vykukující zpod karoserie.
struct CarWheels: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGSize(width: r.width * 0.025, height: r.width * 0.025)
        for (y0, y1) in [(0.125, 0.205), (0.725, 0.805)] as [(CGFloat, CGFloat)] {
            p.addRoundedRect(in: r.r(-0.02, y0, 0.05, y1), cornerSize: c)
            p.addRoundedRect(in: r.r(0.95, y0, 1.02, y1), cornerSize: c)
        }
        return p
    }
}

/// Prolisy na kapotě a spáry dveří.
struct CarBodyLines: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        // prolisy kapoty
        p.move(to: r.p(0.30, 0.035)); p.addQuadCurve(to: r.p(0.33, 0.225), control: r.p(0.29, 0.13))
        p.move(to: r.p(0.70, 0.035)); p.addQuadCurve(to: r.p(0.67, 0.225), control: r.p(0.71, 0.13))
        // maska chladiče (jen náznak)
        p.move(to: r.p(0.36, 0.012)); p.addLine(to: r.p(0.64, 0.012))
        // spáry dveří na bocích
        for y in [0.345, 0.505, 0.665] as [CGFloat] {
            p.move(to: r.p(0.012, y)); p.addLine(to: r.p(0.075, y))
            p.move(to: r.p(0.988, y)); p.addLine(to: r.p(0.925, y))
        }
        // páté dveře
        p.move(to: r.p(0.14, 0.965)); p.addQuadCurve(to: r.p(0.86, 0.965), control: r.p(0.5, 0.98))
        return p
    }
}

/// Čelní sklo.
struct CarWindshield: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: r.p(0.17, 0.238))
        p.addQuadCurve(to: r.p(0.83, 0.238), control: r.p(0.5, 0.226))
        p.addLine(to: r.p(0.905, 0.300))
        p.addQuadCurve(to: r.p(0.095, 0.300), control: r.p(0.5, 0.292))
        p.closeSubpath()
        return p
    }
}

/// Interiér v řezu (kabina + kufr), jako by byla střecha průhledná.
struct CarInterior: Shape {
    func path(in r: CGRect) -> Path {
        Path(roundedRect: r.r(0.085, 0.296, 0.915, 0.955), cornerSize: CGSize(width: r.width * 0.09, height: r.width * 0.09))
    }
}

/// Palubní deska.
struct CarDashboard: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: r.p(0.10, 0.300))
        p.addQuadCurve(to: r.p(0.90, 0.300), control: r.p(0.5, 0.292))
        p.addLine(to: r.p(0.905, 0.335))
        p.addQuadCurve(to: r.p(0.095, 0.335), control: r.p(0.5, 0.348))
        p.closeSubpath()
        return p
    }
}

/// Volant (levostranné řízení).
struct CarSteeringWheel: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let rect = r.r(0.19, 0.338, 0.41, 0.356)
        p.addRoundedRect(in: rect, cornerSize: CGSize(width: rect.height / 2, height: rect.height / 2))
        return p
    }
}

/// Sedadla: 2 + 3 + 2 a středový tunel.
struct CarSeats: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGSize(width: r.width * 0.045, height: r.width * 0.045)
        // 1. řada
        p.addRoundedRect(in: r.r(0.165, 0.375, 0.425, 0.468), cornerSize: c)
        p.addRoundedRect(in: r.r(0.575, 0.375, 0.835, 0.468), cornerSize: c)
        // 2. řada (40/20/40)
        p.addRoundedRect(in: r.r(0.15, 0.528, 0.405, 0.615), cornerSize: c)
        p.addRoundedRect(in: r.r(0.415, 0.528, 0.585, 0.615), cornerSize: c)
        p.addRoundedRect(in: r.r(0.595, 0.528, 0.85, 0.615), cornerSize: c)
        // 3. řada
        p.addRoundedRect(in: r.r(0.20, 0.672, 0.46, 0.748), cornerSize: c)
        p.addRoundedRect(in: r.r(0.54, 0.672, 0.80, 0.748), cornerSize: c)
        return p
    }
}

/// Opěradla a opěrky (tmavší pruh na zadním okraji sedadel).
struct CarSeatBacks: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGSize(width: r.width * 0.03, height: r.width * 0.03)
        for (x0, x1, y0, y1) in [
            (0.165, 0.425, 0.452, 0.478), (0.575, 0.835, 0.452, 0.478),
            (0.15, 0.405, 0.600, 0.624), (0.415, 0.585, 0.600, 0.624), (0.595, 0.85, 0.600, 0.624),
            (0.20, 0.46, 0.734, 0.756), (0.54, 0.80, 0.734, 0.756),
        ] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            p.addRoundedRect(in: r.r(x0, y0, x1, y1), cornerSize: c)
        }
        return p
    }
}

/// Středový tunel mezi předními sedadly.
struct CarConsole: Shape {
    func path(in r: CGRect) -> Path {
        Path(roundedRect: r.r(0.455, 0.345, 0.545, 0.475), cornerSize: CGSize(width: r.width * 0.025, height: r.width * 0.025))
    }
}

/// Hrana kufru a prohlubeň pro rezervu (tam sedí sub).
struct CarTrunk: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: r.p(0.10, 0.785)); p.addLine(to: r.p(0.90, 0.785))
        let d = r.width * 0.30
        p.addEllipse(in: CGRect(x: r.minX + 0.5 * r.width - d / 2, y: r.minY + 0.888 * r.height - d / 2, width: d, height: d))
        return p
    }
}
