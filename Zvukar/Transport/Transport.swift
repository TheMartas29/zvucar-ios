import Foundation

enum LinkStatus: Equatable {
    case bluetoothOff
    case unauthorized
    case scanning
    case connecting
    case ready
    case demo

    var text: String {
        switch self {
        case .bluetoothOff: return "bluetooth je vypnutý"
        case .unauthorized: return "appka nemá povolený bluetooth"
        case .scanning: return "hledám pi"
        case .connecting: return "připojuji"
        case .ready: return "připojeno"
        case .demo: return "demo režim bez pi"
        }
    }

    var isUsable: Bool { self == .ready || self == .demo }
}

/// Přenos celých JSON zpráv (rámování řeší implementace). Všechny callbacky chodí na hlavním vlákně.
protocol DSPTransport: AnyObject {
    var onMessage: ((Data) -> Void)? { get set }
    var onStatus: ((LinkStatus) -> Void)? { get set }
    /// Spustí nebo obnoví připojení. Smí se volat opakovaně (např. při návratu appky do popředí).
    func start()
    func stop()
    func send(_ message: Data)
}
