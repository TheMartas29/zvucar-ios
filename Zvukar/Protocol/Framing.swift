import Foundation

/// Rámování zpráv přes BLE (pi/dsp/PROTOKOL.md).
/// Každý paket: 1 bajt hlavička (bit7 = poslední paket zprávy, bity 0-6 = pořadí paketu 0,1,2.. mod 128) + payload.
enum Framing {
    static let lastFlag: UInt8 = 0x80

    /// Rozdělí zprávu na pakety o velikosti nejvýš `maxPacket` bajtů (včetně hlavičky).
    /// `maxPacket` = ATT MTU - 3 (na iOS `maximumWriteValueLength(for: .withoutResponse)`).
    static func chunk(_ message: Data, maxPacket: Int) -> [Data] {
        let payload = max(1, maxPacket - 1)
        var packets: [Data] = []
        var offset = message.startIndex
        var seq: UInt8 = 0
        repeat {
            let end = min(offset + payload, message.endIndex)
            var p = Data([seq & 0x7F])
            p.append(message[offset..<end])
            offset = end
            if offset >= message.endIndex { p[p.startIndex] |= lastFlag }
            packets.append(p)
            seq = (seq &+ 1) & 0x7F
        } while offset < message.endIndex
        return packets
    }
}

/// Skládá pakety zpět do zpráv. Při díře v pořadí zahodí rozpracovanou zprávu a čeká na další paket s pořadím 0.
struct Reassembler {
    private var buffer = Data()
    private var expected: UInt8 = 0
    private var active = false
    private(set) var droppedMessages = 0

    /// Vrátí celou zprávu, když tímto paketem skončila; jinak nil.
    mutating func feed(_ packet: Data) -> Data? {
        guard let header = packet.first else { return nil }
        let seq = header & 0x7F
        let last = header & Framing.lastFlag != 0
        let body = packet.dropFirst()

        if active && seq == expected {
            // pokračování (včetně přetečení indexu 127 -> 0 u dlouhých zpráv)
            buffer.append(body)
        } else if seq == 0 {
            if active { droppedMessages += 1 }
            buffer = Data(body)
            active = true
        } else {
            if active { droppedMessages += 1 }
            active = false
            buffer.removeAll()
            return nil
        }
        expected = (seq &+ 1) & 0x7F
        if last {
            active = false
            let msg = buffer
            buffer = Data()
            return msg
        }
        return nil
    }
}
