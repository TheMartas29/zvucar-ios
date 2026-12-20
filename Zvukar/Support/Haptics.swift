import UIKit

/// Hmatová odezva. Generátory jsou sdílené a připravené (vytváření nového při každém dotyku stojí čas),
/// volání jde jen z hlavního vlákna a nic nečeká. Na iPhonu SE 1. gen (bez Taptic Engine) nic neudělá.
enum Haptics {
    static var enabled = true
    private static let selectionGen = UISelectionFeedbackGenerator()
    private static let lightGen = UIImpactFeedbackGenerator(style: .light)
    private static let mediumGen = UIImpactFeedbackGenerator(style: .medium)
    private static let notifyGen = UINotificationFeedbackGenerator()

    private static func run(_ body: @escaping () -> Void) {
        guard enabled else { return }
        if Thread.isMainThread { body() } else { DispatchQueue.main.async(execute: body) }
    }

    static func selection() { run { selectionGen.selectionChanged(); selectionGen.prepare() } }
    static func tap() { run { lightGen.impactOccurred(); lightGen.prepare() } }
    static func press() { run { mediumGen.impactOccurred(); mediumGen.prepare() } }
    static func success() { run { notifyGen.notificationOccurred(.success) } }
    static func warning() { run { notifyGen.notificationOccurred(.warning) } }
}
