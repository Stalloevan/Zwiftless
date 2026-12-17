import Foundation
import CoreBluetooth

// MARK: - UUIDs

enum ZwiftUUID {
    /// Service used by Zwift controllers and Zwift-shifting trainers (newer firmware).
    static let rideService = CBUUID(string: "FC82")
    /// Older name of the same custom service.
    static let customService = CBUUID(string: "00000001-19CA-4651-86E5-FA29DCDD09D1")
    /// Notifications from the device (button presses, riding data).
    static let async = CBUUID(string: "00000002-19CA-4651-86E5-FA29DCDD09D1")
    /// Commands to the device.
    static let syncRx = CBUUID(string: "00000003-19CA-4651-86E5-FA29DCDD09D1")
    /// Replies from the device (indications).
    static let syncTx = CBUUID(string: "00000004-19CA-4651-86E5-FA29DCDD09D1")

    static let services = [rideService, customService]
}

enum FTMSUUID {
    static let service = CBUUID(string: "1826")
    static let indoorBikeData = CBUUID(string: "2AD2")
    static let controlPoint = CBUUID(string: "2AD9")
}

/// Zwift, Inc. Bluetooth company identifier (0x094A), little endian in advertisements.
let zwiftCompanyID: UInt16 = 0x094A

// MARK: - Protobuf helpers

struct ProtoWriter {
    private(set) var data = Data()

    mutating func varint(_ value: UInt64) {
        var v = value
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            data.append(byte)
        } while v != 0
    }

    mutating func uint(_ field: Int, _ value: UInt32) {
        varint(UInt64(field << 3))
        varint(UInt64(value))
    }

    mutating func sint(_ field: Int, _ value: Int32) {
        varint(UInt64(field << 3))
        let zigzag = UInt32(bitPattern: (value << 1) ^ (value >> 31))
        varint(UInt64(zigzag))
    }

    mutating func message(_ field: Int, _ body: Data) {
        varint(UInt64((field << 3) | 2))
        varint(UInt64(body.count))
        data.append(body)
    }
}

/// Minimal protobuf reader: returns varint fields and skips everything else.
struct ProtoReader {
    private let bytes: [UInt8]
    private var index = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    private mutating func readVarint() -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while index < bytes.count && shift < 64 {
            let byte = bytes[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        return nil
    }

    /// All varint fields at the top level, as (field number, value).
    mutating func varintFields() -> [(Int, UInt64)] {
        var out: [(Int, UInt64)] = []
        while index < bytes.count {
            guard let tag = readVarint() else { break }
            let field = Int(tag >> 3)
            switch tag & 7 {
            case 0:
                guard let value = readVarint() else { return out }
                out.append((field, value))
            case 1:
                index += 8
            case 2:
                guard let length = readVarint(), Int(length) <= bytes.count - index else { return out }
                index += Int(length)
            case 5:
                index += 4
            default:
                return out
            }
        }
        return out
    }
}

// MARK: - Zwift trainer ("hub") commands

enum ZwiftHub {
    /// Handshake Zwift sends to a trainer: "RideOn" + 0x02 0x01.
    static let rideOn = Data([0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E, 0x02, 0x01])
    /// Device info request.
    static let infoRequest = Data([0x41, 0x08, 0x05])
    /// HubRequest(DataId = 520): asks the trainer to report the gear ratio; Zwift sends it after each shift.
    static let gearRequest = Data([0x00, 0x08, 0x88, 0x04])

    /// The 24 virtual gears Zwift uses with the Zwift Cog, as gear ratio x 10000 (0.75 ... 5.49).
    static let gearRatios: [UInt32] = [
        7500, 8700, 9900, 11100, 12300, 13800, 15300, 16800, 18600, 20400, 22200, 24000,
        26099, 28200, 30300, 32400, 34900, 37400, 39900, 42399, 45400, 48400, 51400, 54899,
    ]

    private static func command(_ body: (inout ProtoWriter) -> Void) -> Data {
        var writer = ProtoWriter()
        body(&writer)
        return Data([0x04]) + writer.data
    }

    /// HubCommand { physical: PhysicalParam { gearRatioX10000 } }
    static func gear(_ ratioX10000: UInt32) -> Data {
        var physical = ProtoWriter()
        physical.uint(2, ratioX10000)
        return command { $0.message(5, physical.data) }
    }

    /// HubCommand { physical: { gearRatio, bikeWeight x100, riderWeight x100 } }
    static func physical(ratioX10000: UInt32, bikeKg: Double, riderKg: Double) -> Data {
        var physical = ProtoWriter()
        physical.uint(2, ratioX10000)
        physical.uint(4, UInt32(max(0, bikeKg * 100).rounded()))
        physical.uint(5, UInt32(max(0, riderKg * 100).rounded()))
        return command { $0.message(5, physical.data) }
    }

    /// HubCommand { simulation: { wind 0, incline x100, CWa 0.51, Crr 0.004 } } (what Zwift sends at the start).
    static func fullSimulation(gradePercent: Double) -> Data {
        var sim = ProtoWriter()
        sim.sint(1, 0)
        sim.sint(2, Int32((gradePercent * 100).rounded()))
        sim.uint(3, 5100)
        sim.uint(4, 400)
        return command { $0.message(4, sim.data) }
    }

    /// HubCommand { simulation: { incline x100 } }
    static func incline(gradePercent: Double) -> Data {
        var sim = ProtoWriter()
        sim.sint(2, Int32((gradePercent * 100).rounded()))
        return command { $0.message(4, sim.data) }
    }

    /// Riding data the trainer notifies (0x03 + HubRidingData).
    static func parseRidingData(_ data: Data) -> (power: Int?, cadence: Int?)? {
        guard let first = data.first, first == 0x03 else { return nil }
        var reader = ProtoReader(data.dropFirst())
        var power: Int?
        var cadence: Int?
        for (field, value) in reader.varintFields() {
            if field == 1 { power = Int(clamping: value) }
            if field == 2 { cadence = Int(clamping: value) }
        }
        return (power, cadence)
    }
}

// MARK: - FTMS

enum FTMS {
    static let requestControl = Data([0x00])
    static let startResume = Data([0x07])

    static func targetPower(_ watts: Int) -> Data {
        let w = UInt16(clamping: max(0, watts))
        return Data([0x05, UInt8(w & 0xFF), UInt8(w >> 8)])
    }

    /// Parses Indoor Bike Data (0x2AD2) up to instantaneous power.
    static func parseIndoorBikeData(_ data: Data) -> (cadence: Double?, power: Int?) {
        let b = [UInt8](data)
        guard b.count >= 2 else { return (nil, nil) }
        let flags = UInt16(b[0]) | (UInt16(b[1]) << 8)
        var i = 2
        func u16() -> UInt16? {
            guard i + 1 < b.count else { i += 2; return nil }
            let v = UInt16(b[i]) | (UInt16(b[i + 1]) << 8)
            i += 2
            return v
        }
        var cadence: Double?
        var power: Int?
        if flags & 0x0001 == 0 { _ = u16() }            // instantaneous speed (present when bit 0 is clear)
        if flags & 0x0002 != 0 { _ = u16() }            // average speed
        if flags & 0x0004 != 0, let c = u16() { cadence = Double(c) / 2 }
        if flags & 0x0008 != 0 { _ = u16() }            // average cadence
        if flags & 0x0010 != 0 { i += 3 }               // total distance (uint24)
        if flags & 0x0020 != 0 { _ = u16() }            // resistance level
        if flags & 0x0040 != 0, let p = u16() { power = Int(Int16(bitPattern: p)) }
        return (cadence, power)
    }
}

// MARK: - Zwift controllers

enum Shift: Hashable {
    case up, down
    var opposite: Shift { self == .up ? .down : .up }
}

enum ControllerKind: Int {
    case click = 0x09
    case clickV2Right = 0x0A
    case clickV2Left = 0x0B
    case playRight = 0x02
    case playLeft = 0x03
    case playFw2 = 0x0E
    case rideRight = 0x07
    case rideLeft = 0x08

    var name: String {
        switch self {
        case .click: return "Zwift Click"
        case .clickV2Right: return "Zwift Click (right)"
        case .clickV2Left: return "Zwift Click (left)"
        case .playRight, .playLeft, .playFw2: return "Zwift Play"
        case .rideRight, .rideLeft: return "Zwift Ride"
        }
    }

    /// Click v2 pucks go to sleep about a minute after their last message unless reset.
    var needsKeepAlive: Bool { self == .clickV2Right || self == .clickV2Left }

    /// True for the Click v2 left puck, which Zwift locks to its own app.
    var isLockedToZwift: Bool { self == .clickV2Left }

    /// Reads the device type byte from advertised manufacturer data, if it is a Zwift controller.
    static func from(manufacturerData data: Data?) -> ControllerKind? {
        guard let data, data.count >= 3 else { return nil }
        let b = [UInt8](data)
        let company = UInt16(b[0]) | (UInt16(b[1]) << 8)
        guard company == zwiftCompanyID else { return nil }
        return ControllerKind(rawValue: Int(b[2]))
    }
}

enum ZwiftControls {
    static let rideOn = Data([0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E])
    /// Written to a Click v2 puck to reset it before it falls asleep.
    static let reset = Data([0x18])

    /// The shift buttons held down in a controller notification, or nil if it is not a button message.
    static func pressedShifts(_ data: Data, kind: ControllerKind) -> Set<Shift>? {
        guard let type = data.first else { return nil }
        let body = data.dropFirst()
        switch type {
        case 0x37:
            // ClickKeyPadStatus { plus = 1, minus = 2 }, 0 = pressed, 1 = released.
            var reader = ProtoReader(body)
            var plus = false
            var minus = false
            for (field, value) in reader.varintFields() {
                if field == 1 { plus = value == 0 }
                if field == 2 { minus = value == 0 }
            }
            var set = Set<Shift>()
            if plus { set.insert(.up) }
            if minus { set.insert(.down) }
            return set
        case 0x23:
            // RideKeyPadStatus { buttonMap = 1 }: a cleared bit means that button is pressed.
            var reader = ProtoReader(body)
            var map: UInt32 = 0xFFFF_FFFF
            for (field, value) in reader.varintFields() where field == 1 {
                map = UInt32(truncatingIfNeeded: value)
            }
            let pressed = ~map
            let upMask: UInt32
            let downMask: UInt32
            switch kind {
            case .rideLeft, .rideRight:
                upMask = 0x1000 | 0x0100    // right / left shift-up
                downMask = 0x2000 | 0x0200  // right / left shift-down
            default:
                // Click v2: "+" and Y shift up; B and "-" shift down.
                upMask = 0x1000 | 0x2000 | 0x0040
                downMask = 0x0020 | 0x0100 | 0x0200
            }
            var set = Set<Shift>()
            if pressed & upMask != 0 { set.insert(.up) }
            if pressed & downMask != 0 { set.insert(.down) }
            return set
        default:
            return nil
        }
    }
}
