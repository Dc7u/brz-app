import SwiftUI
import CoreBluetooth
import Combine

// ============================================================================
//  Fardriver Tuner  (iOS 17+)  — simplified
//
//  Built on the community-documented Fardriver protocol (jackhumbert/fardriver-controllers):
//   - Status frames:  AA <0x80|id> <12 data bytes = 6 little-endian words> <crc lo> <crc hi>
//   - CRC16:          poly 0xA001 (reflected), init 0x7F3C, low byte first.
//   - Word writes:    AA C6 <addr> <addr> <value lo> <value hi> <crc lo> <crc hi>
//
//  The app READS the controller's real settings first, shows them, and only writes
//  the 16-bit words that you actually changed. Each word is re-read after writing.
//
//  NOT verified (no hardware here): whether writes persist across a power cycle
//  without an extra "commit" command. Power-cycle once to confirm.
//
//  Add NSBluetoothAlwaysUsageDescription to Info.plist.
// ============================================================================

// MARK: - App Entry Point
@main
struct FardriverTunerApp: App {
    @StateObject private var ble = ControllerBLEManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(ble)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

// MARK: - Theme & helpers
enum Theme {
    static let accent = Color(red: 0.25, green: 0.86, blue: 0.76)
    static let warn = Color.orange
    static let bad = Color(red: 1.0, green: 0.35, blue: 0.35)
}

extension View {
    func card() -> some View {
        self
            .padding(14)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

func parseNumber(_ s: String) -> Double? {
    let cleaned = s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
    guard let v = Double(cleaned), v.isFinite else { return nil }
    return v
}

func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}

/// Small (i) button that explains an option in plain language.
struct InfoButton: View {
    let title: String
    let text: String
    @State private var show = false

    var body: some View {
        Button { show = true } label: {
            Image(systemName: "info.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .alert(title, isPresented: $show) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(text)
        }
    }
}

// MARK: - Animated Background
struct AnimatedBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Blob {
        let color: Color
        let fx: Double
        let fy: Double
        let px: Double
        let py: Double
        let scale: Double
    }

    private let blobs: [Blob] = [
        Blob(color: Color(red: 0.10, green: 0.75, blue: 0.70), fx: 0.11, fy: 0.07, px: 0.0, py: 1.0, scale: 0.75),
        Blob(color: Color(red: 0.25, green: 0.35, blue: 0.95), fx: 0.08, fy: 0.12, px: 2.0, py: 0.3, scale: 0.85),
        Blob(color: Color(red: 0.65, green: 0.20, blue: 0.85), fx: 0.06, fy: 0.09, px: 4.0, py: 2.5, scale: 0.70)
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let w = Double(size.width)
                let h = Double(size.height)

                for blob in blobs {
                    let cx = w * (0.5 + 0.38 * sin(t * blob.fx * 2.0 + blob.px))
                    let cy = h * (0.5 + 0.38 * cos(t * blob.fy * 2.0 + blob.py))
                    let r = max(w, h) * blob.scale
                    let rect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
                    ctx.fill(
                        Path(ellipseIn: rect),
                        with: .radialGradient(
                            Gradient(colors: [blob.color.opacity(0.30), blob.color.opacity(0.0)]),
                            center: CGPoint(x: cx, y: cy),
                            startRadius: 0,
                            endRadius: r
                        )
                    )
                }
            }
        }
        .background(Color(red: 0.03, green: 0.04, blue: 0.07))
        .ignoresSafeArea()
    }
}

// MARK: - Protocol
enum ControllerProtocol {
    /// Frame id (0..54) -> first word address of the 6 words carried by that frame.
    static let flashReadAddr: [UInt8] = [
        0xE2, 0xE8, 0xEE, 0x00, 0x06, 0x0C, 0x12,
        0xE2, 0xE8, 0xEE, 0x18, 0x1E, 0x24, 0x2A,
        0xE2, 0xE8, 0xEE, 0x30, 0x5D, 0x63, 0x69,
        0xE2, 0xE8, 0xEE, 0x7C, 0x82, 0x88, 0x8E,
        0xE2, 0xE8, 0xEE, 0x94, 0x9A, 0xA0, 0xA6,
        0xE2, 0xE8, 0xEE, 0xAC, 0xB2, 0xB8, 0xBE,
        0xE2, 0xE8, 0xEE, 0xC4, 0xCA, 0xD0,
        0xE2, 0xE8, 0xEE, 0xD6, 0xDC, 0xF4, 0xFA
    ]

    static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0x7F3C
        for b in bytes {
            crc ^= UInt16(b)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xA001 : crc >> 1
            }
        }
        return crc
    }

    static func verifyFrame(_ f: [UInt8]) -> Bool {
        guard f.count == 16, f[0] == 0xAA else { return false }
        let c = crc16(Array(f[0..<14]))
        return f[14] == UInt8(c & 0xFF) && f[15] == UInt8(c >> 8)
    }

    static func buildWordWrite(addr: UInt8, value: UInt16) -> Data {
        var f: [UInt8] = [0xAA, 0xC6, addr, addr, UInt8(value & 0xFF), UInt8(value >> 8)]
        let c = crc16(f)
        f.append(UInt8(c & 0xFF))
        f.append(UInt8(c >> 8))
        return Data(f)
    }

    static func buildSysCommand(_ cmd: UInt8) -> Data {
        buildWordWrite(addr: 0xA0, value: 0x88 | (UInt16(cmd) << 8))
    }

    static func buildLegacyCommand(cmd: UInt8, sub: UInt8, v1: UInt8, v2: UInt8) -> Data {
        let body: [UInt8] = [0xAA, cmd, ~cmd, sub, v1, v2]
        var sum: UInt8 = 0
        for b in body { sum = sum &+ b }
        return Data(body + [sum, ~sum])
    }

    static func wakePacket() -> Data { buildLegacyCommand(cmd: 0x13, sub: 0x07, v1: 0x01, v2: 0xF1) }
    static func keepAlivePacket() -> Data { buildLegacyCommand(cmd: 0x13, sub: 0x07, v1: 0x00, v2: 0x00) }

    static func selfTest() -> Bool {
        let a = [UInt8](buildSysCommand(0x05)) == [0xAA, 0xC6, 0xA0, 0xA0, 0x88, 0x05, 0x04, 0xCC]
        let b = [UInt8](buildSysCommand(0x0F)) == [0xAA, 0xC6, 0xA0, 0xA0, 0x88, 0x0F, 0x84, 0xCB]
        let c = [UInt8](buildSysCommand(0x08)) == [0xAA, 0xC6, 0xA0, 0xA0, 0x88, 0x08, 0xC5, 0x09]
        let d = [UInt8](buildLegacyCommand(cmd: 0x04, sub: 0x01, v1: 0x55, v2: 0x55)) == [0xAA, 0x04, 0xFB, 0x01, 0x55, 0x55, 0x54, 0xAB]
        return a && b && c && d
    }
}

// MARK: - Parameter catalog

struct ParamSpec: Identifiable {
    struct Choice {
        let raw: Int
        let label: String
    }
    enum Kind {
        case number
        case choice([Choice])
    }

    let id: String
    let title: String
    let unit: String
    let addr: Int
    let shift: Int
    let bits: Int
    let scale: Double
    let signed: Bool
    let lo: Double
    let hi: Double
    let step: Double
    let decimals: Int
    let info: String
    let kind: Kind
    let capMultiple: Double?
    let warnMultiple: Double?

    init(_ id: String, _ title: String, unit: String = "", addr: Int, shift: Int = 0, bits: Int = 16,
         scale: Double = 1, signed: Bool = false, lo: Double, hi: Double, step: Double = 1,
         decimals: Int = 0, info: String, kind: Kind = .number,
         capMultiple: Double? = nil, warnMultiple: Double? = nil) {
        self.id = id
        self.title = title
        self.unit = unit
        self.addr = addr
        self.shift = shift
        self.bits = bits
        self.scale = scale
        self.signed = signed
        self.lo = lo
        self.hi = hi
        self.step = step
        self.decimals = decimals
        self.info = info
        self.kind = kind
        self.capMultiple = capMultiple
        self.warnMultiple = warnMultiple
    }

    private var mask: Int { (1 << bits) - 1 }

    func raw(in w: [UInt16]) -> Int {
        var r = (Int(w[addr]) >> shift) & mask
        if signed && (r & (1 << (bits - 1))) != 0 { r -= (1 << bits) }
        return r
    }

    func display(raw: Int) -> Double { Double(raw) / scale }

    func rawFromDisplay(_ v: Double) -> Int {
        guard v.isFinite else { return 0 }
        let r = Int((v * scale).rounded())
        if signed {
            return min(max(r, -(1 << (bits - 1))), (1 << (bits - 1)) - 1)
        }
        return min(max(r, 0), mask)
    }

    func insert(raw: Int, into w: inout [UInt16]) {
        let fieldMask = mask << shift
        let field = (raw & mask) << shift
        w[addr] = UInt16(truncatingIfNeeded: (Int(w[addr]) & ~fieldMask) | field)
    }
}

enum Params {
    // Power
    static let maxLine = ParamSpec("maxLine", "Battery current limit", unit: "A", addr: 0x19, scale: 4,
                                   lo: 5, hi: 400, step: 1, decimals: 1,
                                   info: "The most current the controller may pull from the battery. Higher = more power and faster acceleration, but more heat and stress on the battery and its BMS. Lower = more range and a gentler pack.",
                                   capMultiple: 1.5, warnMultiple: 1.25)
    static let maxPhase = ParamSpec("maxPhase", "Motor current limit", unit: "A", addr: 0x2D, scale: 4,
                                    lo: 10, hi: 800, step: 5, decimals: 1,
                                    info: "The most current sent to the motor windings. This sets torque, so it controls how hard the bike launches and climbs. Higher = more punch but more heat in the motor and controller.",
                                    capMultiple: 1.5, warnMultiple: 1.25)
    static let lowLineGear = ParamSpec("lowLineGear", "Low gear — battery current", unit: "%", addr: 0x32, bits: 8,
                                       scale: 1.28, lo: 5, hi: 150,
                                       info: "Percentage of the battery current limit available in Low gear. Lower it for a calmer, longer-range Low mode.")
    static let midLineGear = ParamSpec("midLineGear", "Mid gear — battery current", unit: "%", addr: 0x32, shift: 8, bits: 8,
                                       scale: 1.28, lo: 5, hi: 150,
                                       info: "Percentage of the battery current limit available in Mid gear.")
    static let lowPhaseGear = ParamSpec("lowPhaseGear", "Low gear — motor current", unit: "%", addr: 0x33, bits: 8,
                                        scale: 1.28, lo: 5, hi: 150,
                                        info: "Percentage of the motor current (torque) limit in Low gear. Lower = softer launches.")
    static let midPhaseGear = ParamSpec("midPhaseGear", "Mid gear — motor current", unit: "%", addr: 0x33, shift: 8, bits: 8,
                                        scale: 1.28, lo: 5, hi: 150,
                                        info: "Percentage of the motor current (torque) limit in Mid gear.")

    // Speed
    static let maxSpeed = ParamSpec("maxSpeed", "Max motor speed", unit: "RPM", addr: 0x15,
                                    lo: 500, hi: 15000, step: 50,
                                    info: "Highest motor speed the controller allows. This is your top speed. Raising it only helps if the battery voltage and current can actually reach it. Assumed to be RPM — compare with the live RPM reading.")
    static let lowSpeed = ParamSpec("lowSpeed", "Low gear speed limit", unit: "raw", addr: 0x29,
                                    lo: 0, hi: 30000, step: 10,
                                    info: "Speed cap while in Low gear. Unit isn't documented, so change it in small steps and watch the result.",
                                    capMultiple: 2.0)
    static let midSpeed = ParamSpec("midSpeed", "Mid gear speed limit", unit: "raw", addr: 0x2A,
                                    lo: 0, hi: 30000, step: 10,
                                    info: "Speed cap while in Mid gear. Unit isn't documented, so change it in small steps and watch the result.",
                                    capMultiple: 2.0)
    static let rateRatio = ParamSpec("rateRatio", "Speedometer calibration", addr: 0xD4,
                                     lo: 50, hi: 30000,
                                     info: "Scales the speed shown on the display and in this app. It does not change real speed. Higher number = lower displayed speed. Use Quick calibrate below instead of guessing.")

    // Throttle
    static let throttleLow = ParamSpec("throttleLow", "Zero throttle voltage", unit: "V", addr: 0x08, bits: 8,
                                       scale: 20, lo: 0.2, hi: 3.0, step: 0.05, decimals: 2,
                                       info: "Throttle signal voltage treated as 'no throttle'. Set it just above the resting voltage so the bike doesn't creep, but low enough that it responds as soon as you twist.")
    static let throttleHigh = ParamSpec("throttleHigh", "Full throttle voltage", unit: "V", addr: 0x08, shift: 8, bits: 8,
                                        scale: 20, lo: 2.0, hi: 4.9, step: 0.05, decimals: 2,
                                        info: "Throttle signal voltage treated as 'full throttle'. Set it just below what you read with the throttle fully open so you reach 100% before the end of the twist.")
    static let throttleResponse = ParamSpec("throttleResponse", "Throttle response", addr: 0x1A, shift: 2, bits: 2,
                                            lo: 0, hi: 2,
                                            info: "How throttle travel maps to power. Linear = proportional. Sport = sharper and more aggressive. ECO = softer and smoother, which saves energy.",
                                            kind: .choice([ParamSpec.Choice(raw: 0, label: "Linear"),
                                                           ParamSpec.Choice(raw: 1, label: "Sport"),
                                                           ParamSpec.Choice(raw: 2, label: "ECO")]))
    static let maxAcc = ParamSpec("maxAcc", "Acceleration ramp", unit: "raw", addr: 0x2F,
                                  lo: 0, hi: 60000, step: 5,
                                  info: "How quickly power is allowed to build when you open the throttle. Unit isn't documented, so change in small steps. Higher generally means a snappier response.",
                                  capMultiple: 2.0)
    static let maxDec = ParamSpec("maxDec", "Deceleration ramp", unit: "raw", addr: 0x2B,
                                  lo: 0, hi: 60000, step: 5,
                                  info: "How quickly power is allowed to drop when you close the throttle. Unit isn't documented, so change in small steps.",
                                  capMultiple: 2.0)

    // Battery
    static let lowVolProtect = ParamSpec("lowVolProtect", "Low-voltage cutoff", unit: "V", addr: 0x1F, scale: 10,
                                         lo: 20, hi: 140, step: 0.5, decimals: 1,
                                         info: "When the pack drops to this voltage under load the controller cuts power to protect the cells. Too low can over-discharge the battery; too high wastes usable range and causes early cut-outs.")
    static let highVolProtect = ParamSpec("highVolProtect", "Over-voltage limit", unit: "V", addr: 0x25, scale: 10,
                                          lo: 30, hi: 150, step: 0.5, decimals: 1,
                                          info: "If the pack voltage goes above this (for example from strong regen on a full battery) the controller stops regen to protect the cells and itself. Keep it above your fully-charged voltage.")
    static let emptyVolt = ParamSpec("emptyVolt", "Battery gauge: 0% voltage", unit: "V", addr: 0x0D, scale: 10, signed: true,
                                     lo: 20, hi: 140, step: 0.5, decimals: 1,
                                     info: "Resting pack voltage that the battery percentage shows as 0%. Only affects the gauge, not performance.")
    static let fullVolt = ParamSpec("fullVolt", "Battery gauge: 100% voltage", unit: "V", addr: 0x0E, scale: 10, signed: true,
                                    lo: 20, hi: 150, step: 0.5, decimals: 1,
                                    info: "Resting pack voltage that the battery percentage shows as 100%. Only affects the gauge, not performance.")
    static let followConfig = ParamSpec("followConfig", "Regen mode", addr: 0x1A, bits: 2, lo: 0, hi: 3,
                                        info: "How the bike brakes with the motor when you let off the throttle. Follow = regen follows throttle. No follow = coast. EABS modes add stronger electronic braking. Regen puts energy back into the battery.",
                                        kind: .choice([ParamSpec.Choice(raw: 0, label: "Follow"),
                                                       ParamSpec.Choice(raw: 1, label: "No follow"),
                                                       ParamSpec.Choice(raw: 2, label: "EABS brake"),
                                                       ParamSpec.Choice(raw: 3, label: "EABS release")]))

    static let all: [ParamSpec] = [
        maxLine, maxPhase, lowLineGear, midLineGear, lowPhaseGear, midPhaseGear,
        maxSpeed, lowSpeed, midSpeed, rateRatio,
        throttleLow, throttleHigh, throttleResponse, maxAcc, maxDec,
        lowVolProtect, highVolProtect, emptyVolt, fullVolt, followConfig
    ]

    /// Wheel words are read (for the live speed and km/h conversion) but not shown as options.
    static let wheelWords: [Int] = [0xD2, 0xD3, 0xD4]

    static let requiredAddrs: Set<Int> = {
        var s = Set(all.map { $0.addr })
        for a in wheelWords { s.insert(a) }
        for a in 0x88...0x9B { s.insert(a) }
        return s
    }()

    static let ratioFirstWord = 0x88
    static let regenFirstWord = 0x92
    static let curvePoints = 20
}

// MARK: - Models
struct DiscoveredController: Identifiable {
    let id: UUID
    let peripheral: CBPeripheral
    let name: String
    let rssi: Int
}

struct LiveTelemetry {
    var voltage: Double = 0
    var lineCurrent: Double = 0
    var powerWatts: Double = 0
    var rpm: Int = 0
    var speedKmh: Double = 0
    var speedMph: Double = 0
    var throttleVoltage: Double = 0
    var soc: Int? = nil
    var errorWord: UInt16 = 0

    var faultDescription: String {
        let names: [(UInt16, String)] = [
            (0x0001, "Motor hall"), (0x0002, "Throttle"), (0x0004, "Current protect"), (0x0008, "Phase surge"),
            (0x0010, "Voltage protect"), (0x0020, "Alarm protect"), (0x0040, "Motor hot"), (0x0080, "Controller hot"),
            (0x0100, "Phase overflow"), (0x0200, "Phase zero"), (0x0400, "Phase protect"), (0x0800, "Line zero"),
            (0x1000, "MOSFET high-side"), (0x2000, "MOSFET low-side"), (0x4000, "MOE current")
        ]
        let active = names.filter { (errorWord & $0.0) != 0 }.map { $0.1 }
        return active.isEmpty ? "No faults" : active.joined(separator: " • ")
    }

    var hasFault: Bool { (errorWord & 0x7FFF) != 0 }
}

struct TuneIssue: Identifiable {
    let isError: Bool
    let text: String
    var id: String { text }
}

struct TuneProfile: Identifiable, Codable {
    let id: UUID
    var name: String
    var createdAt: Date
    var values: [String: Double]
    var taperStartRPM: Double
    var taperPct: Double
    var regenScalePct: Double
}

enum RidePreset: String, CaseIterable, Identifiable {
    case stock = "Stock", range = "Range", eco = "Eco", sport = "Sport"
    var id: String { rawValue }
}

// MARK: - BLE Manager
final class ControllerBLEManager: NSObject, ObservableObject {
    // Connection
    @Published var isBluetoothPoweredOn = false
    @Published var isScanning = false
    @Published var isConnected = false
    @Published var discoveredControllers: [DiscoveredController] = []
    @Published var connectedDeviceName = "Not connected"
    @Published var showAllDevices = false
    @Published var statusBanner = "Tap Connect, or try Demo Mode"
    @Published var isDemoMode = false

    // Data
    @Published var telemetry = LiveTelemetry()
    @Published var baseline: [UInt16] = Array(repeating: 0, count: 256)
    @Published var isLoaded = false
    @Published var loadProgress: Double = 0
    @Published var edits: [String: Double] = [:]
    @Published var ratioTaperStartRPM: Double = 4000
    @Published var ratioTaperPct: Double = 0
    @Published var regenScalePct: Double = 100
    @Published var seriesCells: Int = 20 {
        didSet { UserDefaults.standard.set(seriesCells, forKey: cellsKey) }
    }
    @Published var savedProfiles: [TuneProfile] = []

    // Writing
    @Published var isWriting = false
    @Published var writeProgress: Double = 0
    @Published var lastWriteResult: String? = nil

    // Diagnostics
    private(set) var framesOK = 0
    private(set) var framesBad = 0
    private(set) var protocolLog: [String] = []

    // Internals
    private var words: [UInt16] = Array(repeating: 0, count: 256)
    private var have: [Bool] = Array(repeating: false, count: 256)
    private var centralManager: CBCentralManager!
    private var connectedPeripheral: CBPeripheral?
    private var txCharacteristic: CBCharacteristic?
    private var rxBuffer: [UInt8] = []
    private var keepAliveTimer: Timer?
    private var demoTimer: Timer?
    private var pendingWrites: [DispatchWorkItem] = []
    private var watchdog: DispatchWorkItem?
    private var lastTelemetryPublish = Date.distantPast
    private var badLogBudget = 25

    private let profilesKey = "FardriverTuner.Profiles.v3"
    private let cellsKey = "FardriverTuner.SeriesCells"

    private let serviceUUIDs: [CBUUID] = [
        CBUUID(string: "FFE0"), CBUUID(string: "FFF0"),
        CBUUID(string: "0000FFE0-0000-1000-8000-00805F9B34FB"),
        CBUUID(string: "0000FFF0-0000-1000-8000-00805F9B34FB")
    ]
    private let namePrefixes: [String] = [
        "YUANQU", "FARDRIVER", "WN72", "WN96", "ND72", "ND84", "ND96", "JD-BLE", "YQFOC", "FOC", "BRZ", "CONTROL"
    ]

    override init() {
        super.init()
        let c = UserDefaults.standard.integer(forKey: cellsKey)
        if c > 0 { seriesCells = c }
        loadProfiles()
        centralManager = CBCentralManager(delegate: self, queue: .main)
    }

    private func log(_ s: String) {
        protocolLog.append(s)
        if protocolLog.count > 80 { protocolLog.removeFirst(protocolLog.count - 80) }
    }

    // MARK: Parameter access
    func baselineValue(_ s: ParamSpec) -> Double {
        s.display(raw: s.raw(in: baseline))
    }

    func value(_ s: ParamSpec) -> Double {
        edits[s.id] ?? baselineValue(s)
    }

    func upperLimit(_ s: ParamSpec) -> Double {
        if let m = s.capMultiple, isLoaded {
            return min(s.hi, max(s.lo + s.step, baselineValue(s) * m))
        }
        return s.hi
    }

    func warnThreshold(_ s: ParamSpec) -> Double? {
        guard let m = s.warnMultiple, isLoaded else { return nil }
        return baselineValue(s) * m
    }

    func isModified(_ s: ParamSpec) -> Bool { edits[s.id] != nil }

    func setValue(_ s: ParamSpec, _ v: Double) {
        guard isLoaded, v.isFinite else { return }
        let clamped = min(max(v, s.lo), upperLimit(s))
        let snapped = s.display(raw: s.rawFromDisplay(clamped))
        if abs(snapped - baselineValue(s)) < 1e-9 {
            edits.removeValue(forKey: s.id)
        } else {
            edits[s.id] = snapped
        }
    }

    func binding(_ s: ParamSpec) -> Binding<Double> {
        Binding(get: { [unowned self] in self.value(s) }, set: { [unowned self] in self.setValue(s, $0) })
    }

    // MARK: Curves
    private func bytes(from w: [UInt16], firstWord: Int) -> [UInt8] {
        var out: [UInt8] = []
        for k in 0..<(Params.curvePoints / 2) {
            let word = w[firstWord + k]
            out.append(UInt8(word & 0xFF))
            out.append(UInt8(word >> 8))
        }
        return out
    }

    private func store(_ b: [UInt8], into w: inout [UInt16], firstWord: Int) {
        for k in 0..<(Params.curvePoints / 2) {
            w[firstWord + k] = UInt16(b[2 * k]) | (UInt16(b[2 * k + 1]) << 8)
        }
    }

    private func taperedRatio(_ old: [UInt8]) -> [UInt8] {
        guard ratioTaperPct > 0 else { return old }
        let s = min(max(Int((ratioTaperStartRPM / 500.0).rounded()), 1), Params.curvePoints - 1)
        var out = old
        for i in 0..<old.count where i >= s {
            let denom = max(1, (Params.curvePoints - 1) - s)
            let frac = min(1.0, Double(i - s) / Double(denom))
            let factor = 1.0 - (ratioTaperPct / 100.0) * (s == Params.curvePoints - 1 ? 1.0 : frac)
            out[i] = UInt8(min(255.0, max(0.0, (Double(old[i]) * factor).rounded())))
        }
        return out
    }

    private func scaledRegen(_ old: [UInt8]) -> [UInt8] {
        guard abs(regenScalePct - 100) > 0.001 else { return old }
        return old.map { b in
            let signedVal = Double(Int8(bitPattern: b))
            let scaled = min(127.0, max(-128.0, (signedVal * regenScalePct / 100.0).rounded()))
            return UInt8(bitPattern: Int8(scaled))
        }
    }

    var ratioPreview: (before: [Double], after: [Double]) {
        let old = bytes(from: baseline, firstWord: Params.ratioFirstWord)
        return (old.map { Double($0) }, taperedRatio(old).map { Double($0) })
    }

    var regenPreview: (before: [Double], after: [Double]) {
        let old = bytes(from: baseline, firstWord: Params.regenFirstWord)
        return (old.map { Double(Int8(bitPattern: $0)) }, scaledRegen(old).map { Double(Int8(bitPattern: $0)) })
    }

    func resetCurveEdits() {
        ratioTaperPct = 0
        regenScalePct = 100
    }

    // MARK: Proposed state
    func proposedWords() -> [UInt16] {
        var w = baseline
        for spec in Params.all {
            if let v = edits[spec.id] {
                spec.insert(raw: spec.rawFromDisplay(v), into: &w)
            }
        }
        let ratioOld = bytes(from: baseline, firstWord: Params.ratioFirstWord)
        store(taperedRatio(ratioOld), into: &w, firstWord: Params.ratioFirstWord)
        let regenOld = bytes(from: baseline, firstWord: Params.regenFirstWord)
        store(scaledRegen(regenOld), into: &w, firstWord: Params.regenFirstWord)
        return w
    }

    var changedAddresses: [Int] {
        guard isLoaded else { return [] }
        let p = proposedWords()
        return (0..<256).filter { p[$0] != baseline[$0] }
    }

    func discardChanges() {
        edits.removeAll()
        resetCurveEdits()
        statusBanner = "Changes discarded"
    }

    // MARK: Presets
    func applyPreset(_ preset: RidePreset) {
        guard isLoaded else {
            statusBanner = "Waiting for controller data…"
            return
        }
        edits.removeAll()
        resetCurveEdits()
        switch preset {
        case .stock:
            break
        case .range:
            setValue(Params.maxLine, baselineValue(Params.maxLine) * 0.85)
            setValue(Params.maxPhase, baselineValue(Params.maxPhase) * 0.85)
            setValue(Params.throttleResponse, 2)
        case .eco:
            setValue(Params.maxLine, baselineValue(Params.maxLine) * 0.70)
            setValue(Params.maxPhase, baselineValue(Params.maxPhase) * 0.70)
            setValue(Params.throttleResponse, 2)
        case .sport:
            setValue(Params.throttleResponse, 1)
        }
        statusBanner = "\(preset.rawValue) preset staged — review, then write"
    }

    // MARK: Battery helpers (use the pack size to set voltages per cell)
    func setCutoffPerCell(_ v: Double) {
        setValue(Params.lowVolProtect, v * Double(max(1, seriesCells)))
    }

    func setGaugeFromPack(emptyPerCell: Double, fullPerCell: Double) {
        let n = Double(max(1, seriesCells))
        setValue(Params.emptyVolt, emptyPerCell * n)
        setValue(Params.fullVolt, fullPerCell * n)
    }

    // MARK: Checks
    func issues() -> [TuneIssue] {
        guard isLoaded else { return [] }
        var out: [TuneIssue] = []
        func err(_ t: String) { out.append(TuneIssue(isError: true, text: t)) }
        func warn(_ t: String) { out.append(TuneIssue(isError: false, text: t)) }
        let cells = Double(max(1, seriesCells))

        let thrLow = value(Params.throttleLow), thrHigh = value(Params.throttleHigh)
        if thrLow > thrHigh - 0.3 { err("Zero-throttle voltage must be at least 0.3 V below full-throttle voltage.") }

        let lowV = value(Params.lowVolProtect), highV = value(Params.highVolProtect)
        if lowV >= highV - 5 { err("Low-voltage cutoff is too close to the over-voltage limit.") }
        if value(Params.emptyVolt) >= value(Params.fullVolt) { err("Gauge 0% voltage must be below gauge 100% voltage.") }

        if lowV / cells < 2.8 { warn(String(format: "Low-voltage cutoff is %.2f V per cell — risks over-discharging Li-ion cells.", lowV / cells)) }
        if highV / cells > 4.25 { warn(String(format: "Over-voltage limit is %.2f V per cell — high for Li-ion.", highV / cells)) }

        for s in [Params.maxLine, Params.maxPhase] {
            if let t = warnThreshold(s), value(s) > t {
                warn("\(s.title) is more than 25% above what the controller currently has.")
            }
        }
        if value(Params.lowLineGear) > value(Params.midLineGear) { warn("Low-gear battery current is above mid-gear.") }
        if value(Params.lowPhaseGear) > value(Params.midPhaseGear) { warn("Low-gear motor current is above mid-gear.") }
        return out
    }

    // MARK: Speed conversion (km/h per motor RPM, from the documented speedometer formula)
    func kmhPerRPM() -> Double? {
        guard isLoaded else { return nil }
        let rate = value(Params.rateRatio)
        guard rate > 0 else { return nil }
        let ratio = Double(baseline[0xD2] & 0xFF)
        let radius = Double(baseline[0xD2] >> 8)
        let width = Double(baseline[0xD3] >> 8)
        guard radius > 0 else { return nil }
        return 0.00376991136 * (radius * 1270.0 + width * ratio) / rate
    }

    // MARK: Profiles
    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(savedProfiles) {
            UserDefaults.standard.set(data, forKey: profilesKey)
        }
    }

    private func loadProfiles() {
        if let data = UserDefaults.standard.data(forKey: profilesKey),
           let decoded = try? JSONDecoder().decode([TuneProfile].self, from: data) {
            savedProfiles = decoded
        }
    }

    private func snapshotValues() -> [String: Double] {
        var v: [String: Double] = [:]
        for s in Params.all { v[s.id] = value(s) }
        return v
    }

    func saveCurrentAsProfile(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isLoaded else { return }
        savedProfiles.insert(TuneProfile(id: UUID(), name: trimmed, createdAt: .now, values: snapshotValues(),
                                         taperStartRPM: ratioTaperStartRPM, taperPct: ratioTaperPct,
                                         regenScalePct: regenScalePct), at: 0)
        persistProfiles()
        statusBanner = "Saved profile \"\(trimmed)\""
    }

    private func autoBackup() {
        var values: [String: Double] = [:]
        for s in Params.all { values[s.id] = baselineValue(s) }
        if let last = savedProfiles.first(where: { $0.name.hasPrefix("Backup") }), last.values == values { return }
        let f = DateFormatter()
        f.dateFormat = "d MMM HH:mm"
        savedProfiles.insert(TuneProfile(id: UUID(), name: "Backup \(f.string(from: .now))", createdAt: .now,
                                         values: values, taperStartRPM: 4000, taperPct: 0, regenScalePct: 100), at: 0)
        if savedProfiles.count > 40 { savedProfiles.removeLast(savedProfiles.count - 40) }
        persistProfiles()
    }

    func applyProfile(_ p: TuneProfile) {
        guard isLoaded else {
            statusBanner = "Connect and read the controller first"
            return
        }
        edits.removeAll()
        for s in Params.all {
            if let v = p.values[s.id] { setValue(s, v) }
        }
        ratioTaperStartRPM = p.taperStartRPM
        ratioTaperPct = p.taperPct
        regenScalePct = p.regenScalePct
        statusBanner = "Loaded \"\(p.name)\" — review, then write"
    }

    func deleteProfile(_ p: TuneProfile) {
        savedProfiles.removeAll { $0.id == p.id }
        persistProfiles()
    }

    // MARK: Scanning / connecting
    private func matchController(_ peripheral: CBPeripheral, _ adv: [String: Any]) -> (Bool, String) {
        let name = (adv[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        if showAllDevices { return (!name.isEmpty, name) }
        let upper = name.uppercased()
        let services = (adv[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let hasService = services.contains { serviceUUIDs.contains($0) }
        let prefix = namePrefixes.contains { upper.contains($0) }
        return (hasService || prefix, name)
    }

    func startScan() {
        stopDemoMode()
        guard centralManager.state == .poweredOn else {
            statusBanner = "Turn on Bluetooth in iOS Settings"
            return
        }
        discoveredControllers.removeAll()
        isScanning = true
        statusBanner = "Scanning…"
        centralManager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self = self, self.isScanning else { return }
            self.stopScan()
            if self.discoveredControllers.isEmpty && !self.isConnected {
                self.statusBanner = "No controller found. Try “Show all devices”."
            }
        }
    }

    func stopScan() {
        centralManager.stopScan()
        isScanning = false
    }

    func connect(to controller: DiscoveredController) {
        stopScan()
        stopDemoMode()
        resetData()
        statusBanner = "Connecting to \(controller.name)…"
        connectedPeripheral = controller.peripheral
        controller.peripheral.delegate = self
        centralManager.connect(controller.peripheral, options: nil)
    }

    func disconnect() {
        cancelPendingWrites()
        watchdog?.cancel()
        isWriting = false
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        stopDemoMode()
        if let p = connectedPeripheral { centralManager.cancelPeripheralConnection(p) }
        connectedPeripheral = nil
        txCharacteristic = nil
        rxBuffer.removeAll()
        isConnected = false
        connectedDeviceName = "Not connected"
        resetData()
        statusBanner = "Disconnected"
    }

    private func resetData() {
        words = Array(repeating: 0, count: 256)
        have = Array(repeating: false, count: 256)
        baseline = Array(repeating: 0, count: 256)
        isLoaded = false
        loadProgress = 0
        edits.removeAll()
        resetCurveEdits()
        telemetry = LiveTelemetry()
        lastWriteResult = nil
        framesOK = 0
        framesBad = 0
    }

    // MARK: Demo mode
    func enableDemoMode() {
        disconnect()
        isDemoMode = true
        isConnected = true
        connectedDeviceName = "Demo controller"
        statusBanner = "Demo mode — no hardware is touched"

        var w = [UInt16](repeating: 0, count: 256)
        let demo: [String: Double] = [
            "maxLine": 85, "maxPhase": 260, "lowLineGear": 50, "midLineGear": 75, "lowPhaseGear": 50, "midPhaseGear": 75,
            "maxSpeed": 6500, "lowSpeed": 2500, "midSpeed": 4500, "rateRatio": 5000,
            "throttleLow": 1.15, "throttleHigh": 4.1, "throttleResponse": 1, "maxAcc": 300, "maxDec": 300,
            "lowVolProtect": 60, "highVolProtect": 86, "emptyVolt": 62, "fullVolt": 84, "followConfig": 2
        ]
        for s in Params.all {
            if let v = demo[s.id] { s.insert(raw: s.rawFromDisplay(v), into: &w) }
        }
        w[0xD2] = (17 << 8) | 80      // radius 17, ratio 80
        w[0xD3] = UInt16(110) << 8    // width 110
        for k in 0..<10 {
            w[Params.ratioFirstWord + k] = 0x6464
            w[Params.regenFirstWord + k] = 0x3232
        }
        words = w
        have = Array(repeating: true, count: 256)
        baseline = w
        loadProgress = 1
        isLoaded = true

        var tick = 0
        demoTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            tick += 1
            let wave = sin(Double(tick) * 0.12)
            let rpm = max(0, Int(2600 + wave * 900))
            let amps = max(0, 18.0 + wave * 12.0)
            self.words[0xE5] = UInt16(rpm)
            self.words[0xE8] = UInt16(bitPattern: Int16((73.0 - amps * 0.05) * 10))
            self.words[0xEA] = UInt16(bitPattern: Int16(amps * 4))
            self.words[0xF5] = UInt16(84) << 8
            self.words[0x82] = UInt16(115 + (wave + 1) * 150)
            self.refreshTelemetry(force: true)
        }
    }

    func stopDemoMode() {
        demoTimer?.invalidate()
        demoTimer = nil
        if isDemoMode {
            isDemoMode = false
        }
    }

    // MARK: Sending
    func sendRawPacket(_ data: Data) {
        guard let peripheral = connectedPeripheral, let tx = txCharacteristic else { return }
        let type: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(data, for: tx, type: type)
    }

    private func startHandshakeAndKeepAlive() {
        sendRawPacket(ControllerProtocol.wakePacket())
        log("TX wake \(hex([UInt8](ControllerProtocol.wakePacket())))")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.sendRawPacket(ControllerProtocol.wakePacket())
        }
        keepAliveTimer?.invalidate()
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, self.isConnected, !self.isDemoMode, !self.isWriting else { return }
            self.sendRawPacket(ControllerProtocol.keepAlivePacket())
        }
        watchdog?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.isConnected, !self.isDemoMode, self.framesOK == 0 else { return }
            self.statusBanner = "Connected, but no valid frames yet — open Diagnostics"
        }
        watchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: item)
    }

    private func schedule(after delay: TimeInterval, _ block: @escaping () -> Void) {
        let item = DispatchWorkItem(block: block)
        pendingWrites.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func cancelPendingWrites() {
        pendingWrites.forEach { $0.cancel() }
        pendingWrites.removeAll()
    }

    // MARK: Writing
    var issuesBlockWriting: Bool { issues().contains { $0.isError } }

    var isStationary: Bool {
        isDemoMode || (telemetry.rpm == 0 && abs(telemetry.lineCurrent) < 3)
    }

    var canWrite: Bool {
        isConnected && isLoaded && !isWriting && !changedAddresses.isEmpty && !issuesBlockWriting && isStationary
    }

    func writeChanges() {
        guard canWrite else { return }
        let proposed = proposedWords()
        let addrs = changedAddresses
        var expected: [Int: UInt16] = [:]
        for a in addrs { expected[a] = proposed[a] }

        cancelPendingWrites()
        isWriting = true
        writeProgress = 0
        lastWriteResult = nil
        statusBanner = "Writing \(addrs.count) word(s)…"

        for (i, a) in addrs.enumerated() {
            schedule(after: 0.1 + Double(i) * 0.12) { [weak self] in
                guard let self = self else { return }
                let pkt = ControllerProtocol.buildWordWrite(addr: UInt8(a), value: proposed[a])
                self.log("TX write 0x\(String(format: "%02X", a)) = 0x\(String(format: "%04X", proposed[a])): \(hex([UInt8](pkt)))")
                if self.isDemoMode {
                    self.words[a] = proposed[a]
                } else {
                    self.sendRawPacket(pkt)
                }
                self.writeProgress = Double(i + 1) / Double(addrs.count + 1)
            }
        }
        let verifyStart = 0.1 + Double(addrs.count) * 0.12 + 0.3
        schedule(after: verifyStart) { [weak self] in
            self?.statusBanner = "Verifying…"
            self?.verify(expected: expected, attempt: 0)
        }
    }

    private func verify(expected: [Int: UInt16], attempt: Int) {
        let missing = expected.filter { words[$0.key] != $0.value }
        if missing.isEmpty {
            var b = baseline
            for (a, v) in expected { b[a] = v }
            baseline = b
            edits.removeAll()
            resetCurveEdits()
            writeProgress = 1
            isWriting = false
            lastWriteResult = "Controller confirmed \(expected.count) word(s). Power-cycle it once to confirm they persist."
            statusBanner = "Write confirmed"
        } else if attempt >= 20 {
            isWriting = false
            let list = missing.keys.sorted().map { String(format: "0x%02X", $0) }.joined(separator: ", ")
            lastWriteResult = "Not confirmed: \(list). The controller may not have accepted these writes — see Diagnostics."
            statusBanner = "Write NOT confirmed"
        } else {
            schedule(after: 0.5) { [weak self] in
                self?.verify(expected: expected, attempt: attempt + 1)
            }
        }
    }

    // MARK: Incoming data
    private func processIncomingData(_ data: Data) {
        rxBuffer.append(contentsOf: data)
        if rxBuffer.count > 4096 { rxBuffer.removeAll() }

        while rxBuffer.count >= 16 {
            guard let start = rxBuffer.firstIndex(of: 0xAA) else {
                rxBuffer.removeAll()
                return
            }
            if start > 0 { rxBuffer.removeFirst(start) }
            guard rxBuffer.count >= 16 else { return }

            let frame = Array(rxBuffer[0..<16])
            if ControllerProtocol.verifyFrame(frame) {
                rxBuffer.removeFirst(16)
                framesOK += 1
                handleFrame(frame)
            } else {
                framesBad += 1
                if badLogBudget > 0 {
                    badLogBudget -= 1
                    log("RX bad CRC/sync: \(hex(frame))")
                }
                rxBuffer.removeFirst(1)
            }
        }
    }

    private func handleFrame(_ f: [UInt8]) {
        let flags = f[1] >> 6
        let id = Int(f[1] & 0x3F)
        guard flags == 2, id < ControllerProtocol.flashReadAddr.count else {
            if badLogBudget > 0 {
                badLogBudget -= 1
                log("RX other frame: \(hex(f))")
            }
            return
        }
        let base = Int(ControllerProtocol.flashReadAddr[id])
        var newlySeen = false
        for i in 0..<6 {
            let a = base + i
            guard a < 256 else { continue }
            words[a] = UInt16(f[2 + 2 * i]) | (UInt16(f[3 + 2 * i]) << 8)
            if !have[a] {
                have[a] = true
                newlySeen = true
            }
        }
        if newlySeen && !isLoaded { updateLoadState() }
        refreshTelemetry(force: false)
    }

    private func updateLoadState() {
        let required = Params.requiredAddrs
        let missing = required.filter { !have[$0] }
        loadProgress = 1.0 - Double(missing.count) / Double(required.count)
        if missing.isEmpty {
            baseline = words
            isLoaded = true
            statusBanner = "Read settings from controller"
            autoBackup()
        }
    }

    private func refreshTelemetry(force: Bool) {
        let now = Date()
        guard force || now.timeIntervalSince(lastTelemetryPublish) > 0.1 else { return }
        lastTelemetryPublish = now

        var t = telemetry
        t.rpm = Int(words[0xE5])
        let volts = Double(Int16(bitPattern: words[0xE8])) / 10.0
        let amps = Double(Int16(bitPattern: words[0xEA])) / 4.0
        if have[0xE8] { t.voltage = volts }
        t.lineCurrent = amps
        t.powerWatts = t.voltage * t.lineCurrent
        t.throttleVoltage = Double(words[0x82]) * 0.01
        t.errorWord = words[0xE3]

        if have[0xD2] && have[0xD3] && have[0xD4] && words[0xD4] > 0 {
            let ratio = Double(words[0xD2] & 0xFF)
            let radius = Double(words[0xD2] >> 8)
            let width = Double(words[0xD3] >> 8)
            let factor = 0.00376991136 * (radius * 1270.0 + width * ratio) / Double(words[0xD4])
            t.speedKmh = Double(t.rpm) * factor
            t.speedMph = t.speedKmh * 0.621371
        }

        let socByte = Int(Int8(bitPattern: UInt8(words[0xF5] >> 8)))
        if have[0xF5] && socByte >= 0 && socByte <= 100 {
            t.soc = socByte
        } else if have[0x0D] && have[0x0E] {
            let zero = Double(Int16(bitPattern: words[0x0D]))
            let full = Double(Int16(bitPattern: words[0x0E]))
            if full > zero {
                t.soc = Int(max(0, min(100, 100.0 * (volts * 10.0 - zero) / (full - zero))))
            }
        }
        telemetry = t
    }

    // MARK: Diagnostics
    func rawDump() -> String {
        var lines: [String] = []
        for a in 0..<256 where have[a] {
            lines.append(String(format: "0x%02X: 0x%04X", a, words[a]))
        }
        return lines.joined(separator: "\n")
    }

    var missingRequired: [Int] {
        Params.requiredAddrs.filter { !have[$0] }.sorted()
    }
}

// MARK: - CoreBluetooth Delegates
extension ControllerBLEManager: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        isBluetoothPoweredOn = (central.state == .poweredOn)
        if !isBluetoothPoweredOn {
            isScanning = false
            statusBanner = "Bluetooth is off"
        } else if !isConnected && !isDemoMode {
            statusBanner = "Bluetooth ready — tap Connect"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let match = matchController(peripheral, advertisementData)
        guard match.0 else { return }
        let name = match.1.isEmpty ? "Controller BLE" : match.1
        let item = DiscoveredController(id: peripheral.identifier, peripheral: peripheral, name: name, rssi: RSSI.intValue)
        if let idx = discoveredControllers.firstIndex(where: { $0.id == peripheral.identifier }) {
            discoveredControllers[idx] = item
        } else {
            discoveredControllers.append(item)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        isConnected = true
        connectedDeviceName = peripheral.name ?? "Controller"
        statusBanner = "Connected — discovering UART service…"
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        isConnected = false
        statusBanner = "Connection failed: \(error?.localizedDescription ?? "unknown error")"
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        cancelPendingWrites()
        isWriting = false
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        isConnected = false
        txCharacteristic = nil
        statusBanner = error == nil ? "Disconnected from controller" : "Lost connection: \(error!.localizedDescription)"
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let services = peripheral.services else {
            statusBanner = "Service discovery failed"
            return
        }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, let characteristics = service.characteristics else { return }
        for ch in characteristics {
            if ch.properties.contains(.writeWithoutResponse) || ch.properties.contains(.write) {
                txCharacteristic = ch
            }
            if ch.properties.contains(.notify) || ch.properties.contains(.indicate) {
                peripheral.setNotifyValue(true, for: ch)
            }
        }
        if txCharacteristic != nil && keepAliveTimer == nil {
            statusBanner = "Connected — reading settings…"
            startHandshakeAndKeepAlive()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value else { return }
        processIncomingData(value)
    }
}

// MARK: - Reusable Controls

/// A parameter you can drag, nudge with +/- or type exactly. Has an (i) button.
struct ParamRow: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    let decimals: Int
    let info: String?
    let hint: String?
    let original: Double?
    let warnAbove: Double?

    @State private var text = ""
    @FocusState private var focused: Bool

    init(label: String, value: Binding<Double>, range: ClosedRange<Double>,
         step: Double = 1, unit: String = "", decimals: Int = 0,
         info: String? = nil, hint: String? = nil, original: Double? = nil, warnAbove: Double? = nil) {
        self.label = label
        self._value = value
        self.range = range
        self.step = step
        self.unit = unit
        self.decimals = decimals
        self.info = info
        self.hint = hint
        self.original = original
        self.warnAbove = warnAbove
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if original != nil {
                    Circle().fill(Theme.accent).frame(width: 6, height: 6)
                }
                Text(label).font(.subheadline)
                if let info { InfoButton(title: label, text: info) }
                Spacer()
                TextField("", text: $text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .frame(width: 80)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(focused ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 8))
                    .focused($focused)
                    .onSubmit { commit() }
                    .onChange(of: focused) { _, isFocused in
                        if !isFocused { commit() }
                    }
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 28, alignment: .leading)
                }
            }

            HStack(spacing: 10) {
                nudgeButton(systemName: "minus", delta: -step)
                Slider(value: sliderBinding, in: range)
                nudgeButton(systemName: "plus", delta: step)
            }

            if let w = warnAbove, value > w {
                Text("More than 25% above the controller's current value")
                    .font(.caption2)
                    .foregroundStyle(Theme.warn)
            } else if let o = original {
                Text("Controller has \(String(format: "%.\(decimals)f", o))\(unit.isEmpty ? "" : " \(unit)")")
                    .font(.caption2)
                    .foregroundStyle(Theme.accent)
            } else if let hint = hint {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { syncText() }
        .onChange(of: value) { _, _ in
            if !focused { syncText() }
        }
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { min(max(value, range.lowerBound), range.upperBound) },
            set: { newValue in
                let snapped = step > 0 ? (newValue / step).rounded() * step : newValue
                value = clamp(snapped)
            }
        )
    }

    private func nudgeButton(systemName: String, delta: Double) -> some View {
        Button {
            value = clamp(((value + delta) / step).rounded() * step)
        } label: {
            Image(systemName: systemName)
                .font(.caption.weight(.bold))
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(0.09), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func clamp(_ x: Double) -> Double {
        let c = min(max(x, range.lowerBound), range.upperBound)
        return (c * 10000).rounded() / 10000
    }

    private func syncText() { text = String(format: "%.\(decimals)f", value) }

    private func commit() {
        if let parsed = parseNumber(text) { value = clamp(parsed) }
        syncText()
    }
}

/// Row for any catalog parameter (number or choice).
struct SpecRow: View {
    @EnvironmentObject var ble: ControllerBLEManager
    let spec: ParamSpec
    let extraHint: String?

    init(_ spec: ParamSpec, extraHint: String? = nil) {
        self.spec = spec
        self.extraHint = extraHint
    }

    var body: some View {
        switch spec.kind {
        case .number:
            let upper = max(spec.lo + spec.step, ble.upperLimit(spec))
            ParamRow(label: spec.title, value: ble.binding(spec), range: spec.lo...upper,
                     step: spec.step, unit: spec.unit, decimals: spec.decimals,
                     info: spec.info, hint: extraHint,
                     original: ble.isModified(spec) ? ble.baselineValue(spec) : nil,
                     warnAbove: ble.warnThreshold(spec))
        case .choice(let choices):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    if ble.isModified(spec) { Circle().fill(Theme.accent).frame(width: 6, height: 6) }
                    Text(spec.title).font(.subheadline)
                    InfoButton(title: spec.title, text: spec.info)
                }
                Picker(spec.title, selection: Binding(
                    get: { Int(ble.value(spec).rounded()) },
                    set: { ble.setValue(spec, Double($0)) }
                )) {
                    ForEach(choices, id: \.raw) { c in
                        Text(c.label).tag(c.raw)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    let icon: String
    let content: Content

    init(_ title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title.uppercased(), systemImage: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.accent)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

struct MiniBars: View {
    let before: [Double]
    let after: [Double]

    var body: some View {
        GeometryReader { geo in
            let maxV = max(1.0, (before + after).map { abs($0) }.max() ?? 1.0)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<before.count, id: \.self) { i in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.white.opacity(0.18))
                            .frame(height: max(1, geo.size.height * CGFloat(abs(before[i]) / maxV)))
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Theme.accent.opacity(0.85))
                            .frame(height: max(1, geo.size.height * CGFloat(abs(after[i]) / maxV)))
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: 70)
    }
}

// MARK: - Root View
enum TuneTab: String, CaseIterable, Identifiable {
    case speed = "Speed", throttle = "Throttle", power = "Power", battery = "Battery"
    var id: String { rawValue }
}

struct RootView: View {
    @EnvironmentObject var ble: ControllerBLEManager
    @AppStorage("useImperial") private var useImperial = false
    @State private var tab: TuneTab = .speed
    @State private var showConnect = false
    @State private var showProfiles = false
    @State private var showDiagnostics = false
    @State private var confirmWrite = false

    var body: some View {
        NavigationStack {
            ZStack {
                AnimatedBackground()

                ScrollView {
                    VStack(spacing: 14) {
                        header
                        liveCard
                        if !ble.isLoaded {
                            loadingCard
                        }
                        presetsRow

                        Picker("Section", selection: $tab) {
                            ForEach(TuneTab.allCases) { t in
                                Text(t.rawValue).tag(t)
                            }
                        }
                        .pickerStyle(.segmented)

                        Group {
                            switch tab {
                            case .speed: SpeedTab()
                            case .throttle: ThrottleTab()
                            case .power: PowerTab()
                            case .battery: BatteryTab()
                            }
                        }
                        .disabled(!ble.isLoaded)
                        .opacity(ble.isLoaded ? 1 : 0.4)

                        IssuesCard(issues: ble.issues())
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .safeAreaInset(edge: .bottom) { saveBar }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { dismissKeyboard() }
                }
            }
        }
        .sheet(isPresented: $showConnect) { ConnectSheet() }
        .sheet(isPresented: $showProfiles) { ProfilesSheet() }
        .sheet(isPresented: $showDiagnostics) { DiagnosticsSheet() }
        .alert("Write to controller?", isPresented: $confirmWrite) {
            Button("Cancel", role: .cancel) {}
            Button("Write") { ble.writeChanges() }
        } message: {
            Text("This writes \(ble.changedAddresses.count) word(s) to the controller. Lift the drive wheel first. Your original settings are saved as a Backup in Profiles. Power-cycle the controller afterwards to confirm the changes persist.")
        }
    }

    // MARK: Header
    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tuner").font(.title.bold())
                Text(ble.connectedDeviceName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            circleButton("waveform.path.ecg") { showDiagnostics = true }
            circleButton("tray.full") { showProfiles = true }
            Button { showConnect = true } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(ble.isConnected ? Color.green : Theme.warn)
                        .frame(width: 8, height: 8)
                    Text(ble.isConnected ? (ble.isDemoMode ? "Demo" : "Linked") : "Connect")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Color.white.opacity(0.09), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func circleButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.09), in: Circle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Live
    private var liveCard: some View {
        let t = ble.telemetry
        let speedText = String(format: "%.0f", useImperial ? t.speedMph : t.speedKmh)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(speedText)
                    .font(.system(size: 54, weight: .bold, design: .rounded).monospacedDigit())
                Text(useImperial ? "mph" : "km/h")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(t.soc.map { "\($0)%" } ?? "--")
                        .font(.title3.weight(.semibold).monospacedDigit())
                    Text("battery").font(.caption2).foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                statPill("Volts", String(format: "%.1f", t.voltage))
                statPill("Amps", String(format: "%.1f", t.lineCurrent))
                statPill("Watts", String(format: "%.0f", t.powerWatts))
                statPill("RPM", "\(t.rpm)")
            }

            if t.hasFault {
                Label(t.faultDescription, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.bad)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func statPill(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.footnote.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
    }

    private var loadingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(ble.isConnected ? "Reading settings from controller…" : "Not connected", systemImage: "arrow.down.circle")
                .font(.subheadline.weight(.semibold))
            if ble.isConnected {
                ProgressView(value: ble.loadProgress).tint(Theme.accent)
                Text("Settings unlock once every value has been read. This can take several seconds.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("Connect to your controller (or start Demo mode) to read and edit its real settings.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    // MARK: Presets
    private var presetsRow: some View {
        HStack(spacing: 8) {
            ForEach(RidePreset.allCases) { preset in
                Button { ble.applyPreset(preset) } label: {
                    Text(preset.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(!ble.isLoaded)
            }
        }
    }

    // MARK: Save bar
    private var saveBar: some View {
        let count = ble.changedAddresses.count
        let canWrite = ble.canWrite

        return VStack(spacing: 6) {
            if ble.isWriting {
                ProgressView(value: ble.writeProgress).tint(Theme.accent)
            }
            HStack(spacing: 10) {
                if count > 0 && !ble.isWriting {
                    Button("Discard") { ble.discardChanges() }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                        .buttonStyle(.plain)
                }
                Button {
                    dismissKeyboard()
                    confirmWrite = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.down")
                        Text(saveTitle(count: count)).font(.headline)
                    }
                    .foregroundStyle(canWrite ? Color.black : Color.white.opacity(0.6))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(canWrite ? Theme.accent : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                }
                .disabled(!canWrite)
            }

            Text(ble.lastWriteResult ?? ble.statusBanner)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.ultraThinMaterial)
    }

    private func saveTitle(count: Int) -> String {
        if ble.isWriting { return "Writing…" }
        if !ble.isConnected { return "Connect controller" }
        if !ble.isLoaded { return "Reading settings…" }
        if count == 0 { return "No changes" }
        if ble.issuesBlockWriting { return "Fix errors to write" }
        if !ble.isStationary { return "Stop the bike to write" }
        return "Write \(count) change\(count == 1 ? "" : "s")"
    }
}

// MARK: - Speed Tab
struct SpeedTab: View {
    @EnvironmentObject var ble: ControllerBLEManager
    @AppStorage("useImperial") private var useImperial = false

    var body: some View {
        VStack(spacing: 14) {
            SectionCard("Top speed", icon: "speedometer") {
                TopSpeedRow()
                Toggle("Show mph", isOn: $useImperial)
                    .font(.subheadline)
            }

            SectionCard("Gear speed limits", icon: "square.3.layers.3d") {
                SpecRow(Params.lowSpeed)
                SpecRow(Params.midSpeed)
            }

            SectionCard("Speedometer", icon: "ruler") {
                SpecRow(Params.rateRatio)
                SpeedCalibrationHelper()
            }
        }
    }
}

/// Top speed in km/h or mph; converts to the controller's max-speed word using the speedometer formula.
struct TopSpeedRow: View {
    @EnvironmentObject var ble: ControllerBLEManager
    @AppStorage("useImperial") private var useImperial = false

    private let info = "The fastest the bike is allowed to go. Raising it only helps if your battery voltage and current can actually reach it, and it uses more power at speed. This is converted to the controller's motor-speed limit using your wheel settings, so it follows the speedometer calibration."

    var body: some View {
        if let k = ble.kmhPerRPM() {
            let f = k * (useImperial ? 0.621371 : 1.0)
            let lo = Params.maxSpeed.lo * f
            let hi = max(lo + 1, ble.upperLimit(Params.maxSpeed) * f)
            ParamRow(
                label: "Top speed",
                value: Binding(
                    get: { ble.value(Params.maxSpeed) * f },
                    set: { ble.setValue(Params.maxSpeed, $0 / f) }
                ),
                range: lo...hi, step: 1, unit: useImperial ? "mph" : "km/h", decimals: 0,
                info: info,
                original: ble.isModified(Params.maxSpeed) ? ble.baselineValue(Params.maxSpeed) * f : nil
            )
        } else {
            SpecRow(Params.maxSpeed)
        }
    }
}

struct SpeedCalibrationHelper: View {
    @EnvironmentObject var ble: ControllerBLEManager
    @State private var trueSpeed = ""
    @State private var shownSpeed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Quick calibrate").font(.subheadline)
                InfoButton(title: "Quick calibrate",
                           text: "Ride at a steady speed and note your real speed (GPS) and what this app shows at the same moment. Enter both and tap Apply — the speedometer calibration is adjusted to match. This only changes the displayed speed, not real speed.")
            }
            HStack(spacing: 8) {
                field("Real speed", text: $trueSpeed)
                field("App shows", text: $shownSpeed)
                Button("Apply") {
                    guard let r = parseNumber(trueSpeed), let s = parseNumber(shownSpeed), r > 0, s > 0 else { return }
                    ble.setValue(Params.rateRatio, ble.value(Params.rateRatio) * s / r)
                    trueSpeed = ""
                    shownSpeed = ""
                    dismissKeyboard()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text)
            .keyboardType(.decimalPad)
            .font(.subheadline.monospacedDigit())
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Throttle Tab
struct ThrottleTab: View {
    @EnvironmentObject var ble: ControllerBLEManager

    private var livePercent: Double {
        let low = ble.value(Params.throttleLow)
        let high = ble.value(Params.throttleHigh)
        let span = max(0.2, high - low)
        return min(100, max(0, (ble.telemetry.throttleVoltage - low) / span * 100.0))
    }

    var body: some View {
        VStack(spacing: 14) {
            SectionCard("Response", icon: "gauge.with.dots.needle.67percent") {
                SpecRow(Params.throttleResponse)
                SpecRow(Params.maxAcc)
                SpecRow(Params.maxDec)
            }

            SectionCard("Throttle range", icon: "slider.horizontal.below.rectangle") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Live signal").font(.subheadline)
                        Spacer()
                        Text(String(format: "%.2f V · %.0f%%", ble.telemetry.throttleVoltage, livePercent))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: livePercent, total: 100)
                }

                SpecRow(Params.throttleLow)
                SpecRow(Params.throttleHigh)

                HStack(spacing: 8) {
                    Button("Set zero from live") {
                        let v = ble.telemetry.throttleVoltage + 0.1
                        ble.setValue(Params.throttleLow, (v * 20).rounded() / 20)
                    }
                    Button("Set full from live") {
                        let v = ble.telemetry.throttleVoltage - 0.1
                        ble.setValue(Params.throttleHigh, (v * 20).rounded() / 20)
                    }
                    InfoButton(title: "Set from live",
                               text: "Release the throttle and tap “zero”, then hold it fully open and tap “full”. This copies the live throttle voltage (with a small safety margin) into the range settings.")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!ble.isConnected)
            }
        }
    }
}

// MARK: - Power Tab
struct PowerTab: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        VStack(spacing: 14) {
            SectionCard("Current limits", icon: "bolt.fill") {
                SpecRow(Params.maxLine)
                SpecRow(Params.maxPhase)
            }

            SectionCard("Gear currents", icon: "square.3.layers.3d") {
                SpecRow(Params.lowLineGear)
                SpecRow(Params.midLineGear)
                SpecRow(Params.lowPhaseGear)
                SpecRow(Params.midPhaseGear)
            }

            SectionCard("High-speed power taper", icon: "chart.line.downtrend.xyaxis") {
                let p = ble.ratioPreview
                MiniBars(before: p.before, after: p.after)
                HStack {
                    Text("0 RPM").font(.system(size: 9)).foregroundStyle(.secondary)
                    Spacer()
                    Text("9500 RPM").font(.system(size: 9)).foregroundStyle(.secondary)
                }

                ParamRow(label: "Taper starts at", value: $ble.ratioTaperStartRPM, range: 500...9000, step: 500, unit: "RPM",
                         info: "The motor speed where power starts to be reduced. Below this, nothing changes.")
                ParamRow(label: "Reduction at top", value: $ble.ratioTaperPct, range: 0...60, step: 1, unit: "%",
                         info: "How much power is cut at the very top of the speed range. The cut ramps in gradually from the start RPM. Reduces battery draw and heat at high speed and improves range. 0% leaves the controller's curve unchanged.")
            }
        }
    }
}

// MARK: - Battery Tab
struct BatteryTab: View {
    @EnvironmentObject var ble: ControllerBLEManager

    private func perCell(_ spec: ParamSpec) -> String {
        String(format: "%.2f V per cell (at %dS)", ble.value(spec) / Double(max(1, ble.seriesCells)), ble.seriesCells)
    }

    var body: some View {
        VStack(spacing: 14) {
            SectionCard("Voltage protection", icon: "bolt.shield") {
                HStack(spacing: 6) {
                    Stepper("Pack size: \(ble.seriesCells)S", value: $ble.seriesCells, in: 6...40)
                        .font(.subheadline)
                    InfoButton(title: "Pack size",
                               text: "Number of cells in series in your battery (for example 20S). Used for the per-cell voltage hints and the quick-set buttons below. It is not written to the controller.")
                }
                SpecRow(Params.lowVolProtect, extraHint: perCell(Params.lowVolProtect))
                SpecRow(Params.highVolProtect, extraHint: perCell(Params.highVolProtect))

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("Quick cutoff per cell").font(.subheadline)
                        InfoButton(title: "Quick cutoff per cell",
                                   text: "Sets the low-voltage cutoff to a voltage per cell times your pack size. Higher (3.2 V) is gentler on the cells and cuts out earlier. Lower (2.8 V) gives more range but is harder on Li-ion cells. Check your cell's datasheet.")
                    }
                    HStack(spacing: 8) {
                        ForEach([3.2, 3.0, 2.8], id: \.self) { v in
                            Button(String(format: "%.1f V", v)) { ble.setCutoffPerCell(v) }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            SectionCard("Battery gauge", icon: "battery.75") {
                SpecRow(Params.emptyVolt, extraHint: perCell(Params.emptyVolt))
                SpecRow(Params.fullVolt, extraHint: perCell(Params.fullVolt))
                HStack(spacing: 8) {
                    Button("Set from pack size") {
                        ble.setGaugeFromPack(emptyPerCell: 3.3, fullPerCell: 4.15)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    InfoButton(title: "Set from pack size",
                               text: "Fills in typical Li-ion values: 3.3 V per cell for 0% and 4.15 V per cell for 100%, multiplied by your pack size. Adjust if your cells are different.")
                }
            }

            SectionCard("Regenerative braking", icon: "arrow.triangle.2.circlepath") {
                SpecRow(Params.followConfig)

                let p = ble.regenPreview
                MiniBars(before: p.before, after: p.after)
                ParamRow(label: "Regen strength", value: $ble.regenScalePct, range: 0...150, step: 5, unit: "%",
                         info: "Scales how hard the motor brakes and charges the battery when you slow down. 100% = unchanged. Lower = gentler braking and less charge current into the pack. Higher = stronger braking but more stress on the battery and BMS.")
            }
        }
    }
}

// MARK: - Issues
struct IssuesCard: View {
    let issues: [TuneIssue]

    var body: some View {
        SectionCard("Checks", icon: "checkmark.shield") {
            if issues.isEmpty {
                Label("Settings look consistent", systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.green)
            } else {
                ForEach(issues) { issue in
                    Label {
                        Text(issue.text).font(.caption)
                    } icon: {
                        Image(systemName: issue.isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(issue.isError ? Theme.bad : Theme.warn)
                    }
                }
            }
        }
    }
}

// MARK: - Sheets
struct ConnectSheet: View {
    @EnvironmentObject var ble: ControllerBLEManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        ble.enableDemoMode()
                        dismiss()
                    } label: {
                        Label("Start demo mode (no hardware)", systemImage: "play.circle.fill")
                    }
                    if ble.isConnected {
                        Button(role: .destructive) {
                            ble.disconnect()
                        } label: {
                            Label("Disconnect", systemImage: "xmark.circle")
                        }
                    }
                }

                Section("Controllers") {
                    if ble.discoveredControllers.isEmpty {
                        Text(ble.isScanning ? "Scanning…" : "Tap Scan to search for your controller.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(ble.discoveredControllers) { ctrl in
                            Button {
                                ble.connect(to: ctrl)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(ctrl.name).font(.headline)
                                    Spacer()
                                    Text("\(ctrl.rssi) dBm")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section {
                    Toggle("Show all devices", isOn: $ble.showAllDevices)
                } footer: {
                    Text("Newer Fardriver Bluetooth modules may advertise names this app doesn't recognise. Turn this on to list every named device.")
                }
            }
            .navigationTitle("Connect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(ble.isScanning ? "Stop" : "Scan") {
                        if ble.isScanning { ble.stopScan() } else { ble.startScan() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct ProfilesSheet: View {
    @EnvironmentObject var ble: ControllerBLEManager
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Profile name (e.g. Rain, Range)", text: $name)
                        Button("Save") {
                            ble.saveCurrentAsProfile(name: name)
                            name = ""
                            dismissKeyboard()
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || !ble.isLoaded)
                    }
                } header: {
                    Text("Save current values")
                } footer: {
                    Text("A “Backup” of your controller's original settings is saved automatically each time they are read.")
                }

                Section("Saved profiles") {
                    ForEach(ble.savedProfiles) { item in
                        Button {
                            ble.applyProfile(item)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                    if let line = item.values["maxLine"], let phase = item.values["maxPhase"] {
                                        Text(String(format: "%.0f A battery · %.0f A motor", line, phase))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text("Stage").foregroundStyle(Theme.accent)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        let targets = offsets.map { ble.savedProfiles[$0] }
                        targets.forEach { ble.deleteProfile($0) }
                    }
                }
            }
            .navigationTitle("Profiles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct DiagnosticsSheet: View {
    @EnvironmentObject var ble: ControllerBLEManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 1.0)) { _ in
                List {
                    Section("Protocol") {
                        LabeledContent("CRC self-test", value: ControllerProtocol.selfTest() ? "Passed" : "FAILED")
                        LabeledContent("Valid frames", value: "\(ble.framesOK)")
                        LabeledContent("Bad frames", value: "\(ble.framesBad)")
                        LabeledContent("Settings read", value: String(format: "%.0f%%", ble.loadProgress * 100))
                        if !ble.isLoaded {
                            let missing = ble.missingRequired
                            if !missing.isEmpty {
                                Text("Missing: " + missing.prefix(20).map { String(format: "0x%02X", $0) }.joined(separator: " "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        LabeledContent("Faults", value: ble.telemetry.faultDescription)
                    }

                    Section {
                        Button("Copy raw word dump") {
                            UIPasteboard.general.string = ble.rawDump()
                        }
                    } footer: {
                        Text("Copies every word read from the controller. Useful for comparing with the official app or sharing when something doesn't match.")
                    }

                    Section("Log") {
                        if ble.protocolLog.isEmpty {
                            Text("Nothing logged yet").foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(ble.protocolLog.suffix(40).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 10, design: .monospaced))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
