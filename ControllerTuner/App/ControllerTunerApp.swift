import SwiftUI
import CoreBluetooth
import Combine

// MARK: - App Entry Point
@main
struct ControllerTunerApp: App {
    @StateObject private var bleManager = ControllerBLEManager()

    var body: some Scene {
        WindowGroup {
            MainTunerRootView()
                .environmentObject(bleManager)
                .preferredColorScheme(.dark)
        }
    }
}

// MARK: - Controller Protocol & CRC16 Engine
enum ControllerProtocol {
    static let flashReadAddr: [UInt8] = [
        0xE2, 0xE8, 0xEE, 0x00, 0x06, 0x0C, 0x12, 0xE2, 0xE8, 0xEE, 0x18, 0x1E, 0x24, 0x2A,
        0xE2, 0xE8, 0xEE, 0x30, 0x36, 0x3C, 0x42, 0xE2, 0xE8, 0xEE, 0x48, 0x4E, 0x54, 0x5A,
        0xE2, 0xE8, 0xEE, 0x60, 0x66, 0x6C, 0x72, 0xE2, 0xE8, 0xEE, 0x78, 0x7E, 0x84, 0x8A,
        0xE2, 0xE8, 0xEE, 0x90, 0x96, 0x9C, 0xA2, 0xE2, 0xE8, 0xEE, 0xA8, 0xAE, 0xB4
    ]

    static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    static func verifyPacket(_ packet: [UInt8]) -> Bool {
        guard packet.count == 16, packet[0] == 0xAA else { return false }
        let expected = crc16(Array(packet[0..<14]))
        let received = UInt16(packet[14]) | (UInt16(packet[15]) << 8)
        return expected == received
    }

    static func buildCommand(cmd: UInt8, subCmd: UInt8, valLo: UInt8, valHi: UInt8) -> Data {
        var frame: [UInt8] = [0xAA, cmd, ~cmd, subCmd, valLo, valHi]
        let crc = crc16(frame)
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8((crc >> 8) & 0xFF))
        return Data(frame)
    }

    static func buildRegisterWrite(registerAddress: UInt8, value: UInt16) -> Data {
        buildCommand(
            cmd: 0x11,
            subCmd: registerAddress,
            valLo: UInt8(value & 0xFF),
            valHi: UInt8((value >> 8) & 0xFF)
        )
    }

    static func loginWakePacket() -> Data {
        buildCommand(cmd: 0x13, subCmd: 0x07, valLo: 0x01, valHi: 0xF1)
    }

    static func keepAlivePacket() -> Data {
        buildCommand(cmd: 0x13, subCmd: 0x07, valLo: 0x00, valHi: 0x00)
    }

    static func saveToFlashPacket() -> Data {
        buildCommand(cmd: 0x04, subCmd: 0x01, valLo: 0x55, valHi: 0x55)
    }

    static func autoLearnPacket(enable: Bool) -> Data {
        buildCommand(cmd: 0xA0, subCmd: 0x88, valLo: enable ? 0x02 : 0x00, valHi: 0x00)
    }

    static func nonFollowingModePacket(enable: Bool) -> Data {
        buildCommand(cmd: 0xA0, subCmd: 0x88, valLo: enable ? 0x01 : 0x00, valHi: 0x00)
    }
}

// MARK: - Controller Hardware Profiles & Auto-Detection
struct ControllerHardwareProfile: Identifiable, Hashable {
    let id: String
    let displayName: String
    let modelCode: String
    let firmwareTag: String
    let nominalVoltage: Double
    let seriesCells: Int
    let maxBatteryAmpsHardware: Double
    let maxPhaseAmpsHardware: Double
    let defaultPolePairs: Int
    let defaultWheelCircumferenceM: Double

    static let presets: [ControllerHardwareProfile] = [
        ControllerHardwareProfile(
            id: "controller_72v_85a_h90",
            displayName: "FOC Controller 72V 85A (H90)",
            modelCode: "FOC-72V85A-H90",
            firmwareTag: "H90",
            nominalVoltage: 72.0,
            seriesCells: 20,
            maxBatteryAmpsHardware: 85.0,
            maxPhaseAmpsHardware: 260.0,
            defaultPolePairs: 16,
            defaultWheelCircumferenceM: 1.58
        ),
        ControllerHardwareProfile(
            id: "nd72260",
            displayName: "Controller 72260 (72V)",
            modelCode: "ND72260",
            firmwareTag: "H90/ND",
            nominalVoltage: 72.0,
            seriesCells: 20,
            maxBatteryAmpsHardware: 80.0,
            maxPhaseAmpsHardware: 260.0,
            defaultPolePairs: 16,
            defaultWheelCircumferenceM: 1.65
        ),
        ControllerHardwareProfile(
            id: "nd72360",
            displayName: "Controller 72360 (72V)",
            modelCode: "ND72360",
            firmwareTag: "H90/ND",
            nominalVoltage: 72.0,
            seriesCells: 20,
            maxBatteryAmpsHardware: 120.0,
            maxPhaseAmpsHardware: 360.0,
            defaultPolePairs: 20,
            defaultWheelCircumferenceM: 1.75
        ),
        ControllerHardwareProfile(
            id: "nd72450",
            displayName: "Controller 72450 (72V)",
            modelCode: "ND72450",
            firmwareTag: "H90/ND",
            nominalVoltage: 72.0,
            seriesCells: 20,
            maxBatteryAmpsHardware: 180.0,
            maxPhaseAmpsHardware: 450.0,
            defaultPolePairs: 20,
            defaultWheelCircumferenceM: 1.82
        ),
        ControllerHardwareProfile(
            id: "nd72530",
            displayName: "Controller 72530 (72V)",
            modelCode: "ND72530",
            firmwareTag: "H90/ND",
            nominalVoltage: 72.0,
            seriesCells: 20,
            maxBatteryAmpsHardware: 220.0,
            maxPhaseAmpsHardware: 530.0,
            defaultPolePairs: 20,
            defaultWheelCircumferenceM: 1.85
        ),
        ControllerHardwareProfile(
            id: "nd96680",
            displayName: "Controller 96680 (96V)",
            modelCode: "ND96680",
            firmwareTag: "H90/ND",
            nominalVoltage: 96.0,
            seriesCells: 26,
            maxBatteryAmpsHardware: 280.0,
            maxPhaseAmpsHardware: 680.0,
            defaultPolePairs: 20,
            defaultWheelCircumferenceM: 1.90
        )
    ]

    static func autoDetect(bleName: String, voltage: Double, lineAmps: Double, phaseAmps: Double, firmwareWord: UInt16) -> ControllerHardwareProfile {
        let upper = bleName.uppercased()
        if voltage > 88.0 || upper.contains("96680") || upper.contains("WN96") {
            return presets[5]
        }
        if phaseAmps >= 490 || lineAmps >= 200 || upper.contains("530") {
            return presets[4]
        }
        if phaseAmps >= 400 || lineAmps >= 150 || upper.contains("450") {
            return presets[3]
        }
        if phaseAmps >= 310 || lineAmps >= 100 || upper.contains("360") {
            return presets[2]
        }
        if upper.contains("WN72") || upper.contains("H90") || firmwareWord == 90 || (lineAmps >= 82 && lineAmps <= 90 && phaseAmps >= 250 && phaseAmps <= 270) {
            return presets[0]
        }
        return presets[1]
    }
}

// MARK: - Discovered Controller Item
struct DiscoveredController: Identifiable {
    let id: UUID
    let peripheral: CBPeripheral
    let name: String
    let rssi: Int
    let detectedHint: String
}

// MARK: - Live Telemetry & BMS Model
struct LiveTelemetry {
    var batteryVoltage: Double = 71.4
    var restingVoltage: Double = 72.2
    var minObservedVoltage: Double = 68.9
    var batteryCurrent: Double = 14.2
    var phaseCurrent: Double = 42.0
    var powerWatts: Double = 1014.0
    var peakPowerWatts: Double = 4850.0
    var totalAmpHoursUsed: Double = 3.4
    var totalWattHoursUsed: Double = 242.0
    var rpm: Int = 2450
    var speedKmh: Double = 42.0
    var speedMph: Double = 26.1
    var controllerTempC: Int = 34
    var motorTempC: Int = 46
    var throttleVoltage: Double = 2.15
    var throttlePercent: Int = 34
    var stateOfCharge: Int = 84
    var gearMode: Int = 2
    var dnrState: String = "D"
    var brakeActive: Bool = false
    var regenActive: Bool = false
    var cruiseActive: Bool = false
    var boostActive: Bool = false
    var faultCode: UInt16 = 0
    var detectedFirmware: String = "H90"
    var detectedModel: String = "FOC-72V85A-H90"
    var autoDetectedBadge: String = "Ready"
    var packetsReceived: Int = 0
    var lastUpdate: Date = .now

    var voltageSag: Double {
        guard restingVoltage > 10.0, batteryVoltage > 10.0 else { return 0.0 }
        return max(0.0, restingVoltage - batteryVoltage)
    }

    var bmsStatusText: String {
        if (faultCode & 0x0010) != 0 { return "BMS LOW-VOLTAGE CUTOFF" }
        if (faultCode & 0x0020) != 0 { return "BMS OVER-VOLTAGE PROTECT" }
        if regenActive { return "CHARGING / REGEN ACTIVE" }
        if batteryCurrent > 1.0 { return "DISCHARGING" }
        return "IDLE / BALANCED"
    }

    var faultDescription: String {
        if faultCode == 0 { return "All Systems Normal" }
        var faults: [String] = []
        if (faultCode & 0x0001) != 0 { faults.append("Over-Current") }
        if (faultCode & 0x0002) != 0 { faults.append("Throttle Fault") }
        if (faultCode & 0x0004) != 0 { faults.append("Phase Loss") }
        if (faultCode & 0x0008) != 0 { faults.append("Hall Sensor") }
        if (faultCode & 0x0010) != 0 { faults.append("Under-Voltage") }
        if (faultCode & 0x0020) != 0 { faults.append("Over-Voltage") }
        if (faultCode & 0x0040) != 0 { faults.append("Controller Hot") }
        if (faultCode & 0x0080) != 0 { faults.append("Motor Hot") }
        return faults.isEmpty ? String(format: "Code 0x%04X", faultCode) : faults.joined(separator: " • ")
    }
}

// MARK: - Saved Profile Snapshot
struct SavedTuneProfile: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var createdAt: Date
    var config: ControllerTuneConfig
}

// MARK: - Tunable Controller Configuration & Calibration Parameters
struct ControllerTuneConfig: Codable, Equatable {
    // Core Tune: Power & Current (Reg 0x02–0x06)
    var maxLineCurrentA: Double = 85.0
    var maxPhaseCurrentA: Double = 260.0
    var boostLineCurrentA: Double = 95.0
    var boostPhaseCurrentA: Double = 290.0
    var boostDurationSec: Double = 10.0

    // Core Tune: 3-Speed & RPM (Reg 0x08–0x10)
    var lowSpeedRatioPct: Double = 45.0
    var lowPhaseRatioPct: Double = 50.0
    var midSpeedRatioPct: Double = 75.0
    var midPhaseRatioPct: Double = 80.0
    var highSpeedRatioPct: Double = 100.0
    var highPhaseRatioPct: Double = 100.0
    var reverseSpeedRatioPct: Double = 25.0
    var maxRPM: Double = 6500.0

    // Core Tune: Field Weakening (Reg 0x14–0x16)
    var fieldWeakeningEnabled: Bool = true
    var fieldWeakeningLevel: Int = 2
    var weakStartRPM: Double = 3200.0
    var maxWeakCurrentA: Double = 45.0

    // Core Tune: Throttle & Traction (Reg 0x1E–0x23)
    var throttleLowV: Double = 1.15
    var throttleHighV: Double = 4.10
    var throttleFaultV: Double = 4.70
    var throttleCurveMode: Int = 1 // 0 Linear, 1 Progressive, 2 Aggressive
    var accSensitivity: Double = 96.0
    var tractionControlEnabled: Bool = false
    var tractionSlipLimitPct: Double = 15.0

    // Core Tune: Regenerative Braking (Reg 0x28–0x2B)
    var eabsEnabled: Bool = true
    var brakeRegenCurrentA: Double = 35.0
    var releaseThrottleRegenA: Double = 12.0
    var maxRegenVoltageCutoffV: Double = 84.5

    // Riding: Reverse, Cruise, Park, Push Assist, Boost, Speed Limit, Hill Hold
    var reverseEnabled: Bool = true
    var cruiseControlEnabled: Bool = true
    var cruiseMinSpeedKmh: Double = 15.0
    var autoParkSeconds: Int = 15
    var pushAssistEnabled: Bool = true
    var pushAssistMaxKmh: Double = 6.0
    var boostButtonEnabled: Bool = true
    var speedRestrictionEnabled: Bool = false
    var speedLimitKmh: Double = 45.0
    var hillHoldEnabled: Bool = true
    var hillDescentEnabled: Bool = false

    // Setup / BMS & Protection
    var batterySeriesCells: Int = 20
    var batteryCapacityAh: Double = 40.0
    var batteryCycleCount: Int = 45
    var overVoltageLimitV: Double = 86.0
    var underVoltageCutoffV: Double = 60.0
    var softUnderVoltageV: Double = 63.0
    var controllerTempLimitC: Double = 85.0
    var motorTempLimitC: Double = 125.0
    var motorTempSensorType: Int = 1

    // Setup: Motor & FOC
    var polePairs: Int = 16
    var hallAngleOffsetDeg: Double = 0.0
    var hallSensorType: Int = 0
    var startKP: Double = 40.0
    var startKI: Double = 4.0
    var midKP: Double = 80.0
    var midKI: Double = 8.0
    var maxKP: Double = 120.0
    var maxKI: Double = 12.0
    var motorAN: Double = 18.0
    var motorLM: Double = 24.0

    // Setup: Calibration & Display
    var wheelCircumferenceM: Double = 1.58
    var speedCalibrationFactor: Double = 1.00
    var voltageOffsetV: Double = 0.0
    var gearRatio: Double = 1.0
    var useImperialUnits: Bool = false
    var showCoreTuneTab: Bool = true
    var showRidingTab: Bool = true
    var showSetupTab: Bool = true
}

// MARK: - Controller BLE Manager
final class ControllerBLEManager: NSObject, ObservableObject {
    @Published var isBluetoothPoweredOn = false
    @Published var isScanning = false
    @Published var isConnected = false
    @Published var isHandshaked = false
    @Published var discoveredControllers: [DiscoveredController] = []
    @Published var connectedDeviceName: String = "Not Connected"
    @Published var selectedProfile: ControllerHardwareProfile = ControllerHardwareProfile.presets[0]
    @Published var didAutoDetectController = false

    @Published var telemetry = LiveTelemetry()
    @Published var config = ControllerTuneConfig() {
        didSet { saveLocalConfig() }
    }
    @Published var savedProfiles: [SavedTuneProfile] = []
    @Published var rawRegisters: [UInt8: UInt16] = [:]

    @Published var isWriting = false
    @Published var writeProgress: Double = 0.0
    @Published var lastSaveSucceeded: Bool? = nil
    @Published var statusBanner: String = "Tap Connect or enable Demo Mode"
    @Published var isDemoMode = false

    private var centralManager: CBCentralManager!
    private var connectedPeripheral: CBPeripheral?
    private var txCharacteristic: CBCharacteristic?
    private var rxCharacteristic: CBCharacteristic?

    private var rxBuffer: [UInt8] = []
    private var keepAliveTimer: Timer?
    private var demoSimulationTimer: Timer?
    private var lastEnergySampleDate: Date?

    private let configStorageKey = "ControllerTuner.SavedConfig.v1"
    private let profilesStorageKey = "ControllerTuner.SavedProfiles.v1"

    private let controllerServiceUUIDs: [CBUUID] = [
        CBUUID(string: "FFE0"),
        CBUUID(string: "FFF0"),
        CBUUID(string: "0000FFE0-0000-1000-8000-00805F9B34FB"),
        CBUUID(string: "0000FFF0-0000-1000-8000-00805F9B34FB")
    ]

    private let validControllerNamePrefixes: [String] = [
        "YUANQU", "FARDRIVER", "WN72", "WN96", "ND72", "ND96", "JD-BLE", "YQFOC", "FOC", "BRZ"
    ]

    override init() {
        super.init()
        loadLocalConfig()
        loadSavedProfiles()
        centralManager = CBCentralManager(delegate: self, queue: .main)
    }

    private func saveLocalConfig() {
        if let encoded = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(encoded, forKey: configStorageKey)
        }
    }

    private func loadLocalConfig() {
        if let data = UserDefaults.standard.data(forKey: configStorageKey),
           let decoded = try? JSONDecoder().decode(ControllerTuneConfig.self, from: data) {
            config = decoded
        } else {
            applyHardwareProfileDefaults(selectedProfile, markAutoDetected: false)
        }
    }

    private func loadSavedProfiles() {
        if let data = UserDefaults.standard.data(forKey: profilesStorageKey),
           let decoded = try? JSONDecoder().decode([SavedTuneProfile].self, from: data),
           !decoded.isEmpty {
            savedProfiles = decoded
        } else {
            savedProfiles = [
                SavedTuneProfile(id: UUID(), name: "Daily Street", createdAt: .now, config: config),
                SavedTuneProfile(id: UUID(), name: "Track / Max", createdAt: .now, config: {
                    var c = config
                    c.maxLineCurrentA = selectedProfile.maxBatteryAmpsHardware
                    c.maxPhaseCurrentA = selectedProfile.maxPhaseAmpsHardware
                    c.throttleCurveMode = 2
                    c.accSensitivity = 150
                    return c
                }())
            ]
        }
    }

    func saveCurrentAsProfile(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let item = SavedTuneProfile(id: UUID(), name: trimmed, createdAt: .now, config: config)
        savedProfiles.insert(item, at: 0)
        if let encoded = try? JSONEncoder().encode(savedProfiles) {
            UserDefaults.standard.set(encoded, forKey: profilesStorageKey)
        }
        statusBanner = "Saved profile \"\(trimmed)\""
    }

    func loadProfile(_ profile: SavedTuneProfile) {
        config = profile.config
        statusBanner = "Loaded profile \"\(profile.name)\" — tap Save to Controller"
    }

    func deleteProfile(_ profile: SavedTuneProfile) {
        savedProfiles.removeAll { $0.id == profile.id }
        if let encoded = try? JSONEncoder().encode(savedProfiles) {
            UserDefaults.standard.set(encoded, forKey: profilesStorageKey)
        }
    }

    private func isTargetController(peripheral: CBPeripheral, advertisementData: [String: Any]) -> (isMatch: Bool, hint: String) {
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let upperName = localName.uppercased()

        let advertisedServices = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let hasServiceUUID = advertisedServices.contains { controllerServiceUUIDs.contains($0) }
        let matchedPrefix = validControllerNamePrefixes.first { upperName.contains($0) }

        if hasServiceUUID || matchedPrefix != nil {
            let hint: String
            if upperName.contains("WN96") || upperName.contains("ND96") {
                hint = "96V FOC Controller"
            } else if upperName.contains("WN72") || upperName.contains("ND72") || upperName.contains("H90") {
                hint = "72V FOC Controller"
            } else {
                hint = "FOC UART Dongle"
            }
            return (true, hint)
        }
        return (false, "")
    }

    func applyHardwareProfileDefaults(_ profile: ControllerHardwareProfile, markAutoDetected: Bool) {
        selectedProfile = profile
        didAutoDetectController = markAutoDetected
        config.maxLineCurrentA = profile.maxBatteryAmpsHardware
        config.maxPhaseCurrentA = profile.maxPhaseAmpsHardware
        config.boostLineCurrentA = min(profile.maxBatteryAmpsHardware * 1.12, profile.maxBatteryAmpsHardware + 20)
        config.boostPhaseCurrentA = min(profile.maxPhaseAmpsHardware * 1.12, profile.maxPhaseAmpsHardware + 40)
        config.polePairs = profile.defaultPolePairs
        config.wheelCircumferenceM = profile.defaultWheelCircumferenceM
        config.batterySeriesCells = profile.seriesCells

        if profile.nominalVoltage >= 90 {
            config.overVoltageLimitV = 112.0
            config.underVoltageCutoffV = 80.0
            config.softUnderVoltageV = 84.0
            config.maxRegenVoltageCutoffV = 110.0
        } else {
            config.overVoltageLimitV = 86.0
            config.underVoltageCutoffV = 60.0
            config.softUnderVoltageV = 63.0
            config.maxRegenVoltageCutoffV = 84.5
        }

        telemetry.detectedModel = profile.modelCode
        telemetry.detectedFirmware = profile.firmwareTag
        telemetry.autoDetectedBadge = markAutoDetected ? "Auto: \(profile.modelCode)" : profile.modelCode
    }

    func startScan() {
        stopDemoMode()
        guard centralManager.state == .poweredOn else {
            statusBanner = "Turn on Bluetooth in iOS Settings"
            return
        }
        discoveredControllers.removeAll()
        isScanning = true
        statusBanner = "Scanning for controller BLE..."

        centralManager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )

        DispatchQueue.main.asyncAfter(deadline: .now() + 12.0) { [weak self] in
            guard let self = self, self.isScanning else { return }
            self.stopScan()
            if self.discoveredControllers.isEmpty && !self.isConnected {
                self.statusBanner = "No controller found. Check power is ON."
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
        statusBanner = "Connecting to \(controller.name)..."
        connectedPeripheral = controller.peripheral
        controller.peripheral.delegate = self
        centralManager.connect(controller.peripheral, options: nil)
    }

    func disconnect() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        stopDemoMode()
        if let peripheral = connectedPeripheral {
            centralManager.cancelPeripheralConnection(peripheral)
        }
        connectedPeripheral = nil
        txCharacteristic = nil
        rxCharacteristic = nil
        isConnected = false
        isHandshaked = false
        didAutoDetectController = false
        connectedDeviceName = "Not Connected"
        statusBanner = "Disconnected"
    }

    func enableDemoMode() {
        disconnect()
        isDemoMode = true
        isConnected = true
        isHandshaked = true
        connectedDeviceName = "Controller (Demo)"
        statusBanner = "Demo Mode active — saving simulates flash write"
        lastEnergySampleDate = .now

        demoSimulationTimer?.invalidate()
        demoSimulationTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.telemetry.packetsReceived += 1
            self.telemetry.lastUpdate = .now
            let wave = sin(Double(self.telemetry.packetsReceived) * 0.25)
            self.telemetry.rpm = max(0, Int(2600 + wave * 900))
            let kmh = (Double(self.telemetry.rpm) / max(0.1, self.config.gearRatio) * self.config.wheelCircumferenceM * 60.0) / 1000.0
            self.telemetry.speedKmh = kmh
            self.telemetry.speedMph = kmh * 0.621371
            self.telemetry.batteryCurrent = max(0, 18.0 + wave * 12.0)
            self.telemetry.phaseCurrent = max(0, self.telemetry.batteryCurrent * 2.8)
            self.telemetry.powerWatts = self.telemetry.batteryVoltage * self.telemetry.batteryCurrent
            self.telemetry.peakPowerWatts = max(self.telemetry.peakPowerWatts, self.telemetry.powerWatts)
            self.telemetry.throttlePercent = min(100, max(0, Int(35 + wave * 25)))
            self.telemetry.throttleVoltage = 1.15 + Double(self.telemetry.throttlePercent) * 0.0295
        }
    }

    func stopDemoMode() {
        demoSimulationTimer?.invalidate()
        demoSimulationTimer = nil
        isDemoMode = false
    }

    func sendRawPacket(_ data: Data) {
        guard let peripheral = connectedPeripheral, let tx = txCharacteristic else { return }
        let writeType: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse)
            ? .withoutResponse
            : .withResponse
        peripheral.writeValue(data, for: tx, type: writeType)
    }

    func startHandshakeAndKeepAlive() {
        sendRawPacket(ControllerProtocol.loginWakePacket())
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.sendRawPacket(ControllerProtocol.loginWakePacket())
        }

        keepAliveTimer?.invalidate()
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, self.isConnected, !self.isDemoMode else { return }
            self.sendRawPacket(ControllerProtocol.keepAlivePacket())
        }
    }

    /// Writes all tunable registers and commits `0x04 0x01 0x55 0x55` to controller flash.
    func writeAllParametersToController() {
        let registerMap = encodeConfigToRegisterMap(config)
        lastSaveSucceeded = nil

        if isDemoMode {
            isWriting = true
            writeProgress = 0.0
            statusBanner = "Writing to controller flash (Demo)..."
            for (idx, entry) in registerMap.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.012) { [weak self] in
                    guard let self = self else { return }
                    self.rawRegisters[entry.addr] = entry.val
                    self.writeProgress = Double(idx + 1) / Double(registerMap.count)
                    if idx == registerMap.count - 1 {
                        self.isWriting = false
                        self.lastSaveSucceeded = true
                        self.statusBanner = "Saved \(registerMap.count) registers to controller (Demo)"
                    }
                }
            }
            return
        }

        guard isConnected, connectedPeripheral != nil, txCharacteristic != nil else {
            lastSaveSucceeded = false
            statusBanner = "Not connected — connect controller first to save"
            return
        }

        isWriting = true
        writeProgress = 0.0
        statusBanner = "Unlocking & writing to controller..."

        sendRawPacket(ControllerProtocol.nonFollowingModePacket(enable: true))

        let stepInterval = 0.045
        for (index, entry) in registerMap.enumerated() {
            let delay = 0.12 + (Double(index) * stepInterval)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self else { return }
                let pkt = ControllerProtocol.buildRegisterWrite(registerAddress: entry.addr, value: entry.val)
                self.sendRawPacket(pkt)
                self.rawRegisters[entry.addr] = entry.val
                self.writeProgress = Double(index + 1) / Double(registerMap.count + 2)
            }
        }

        let commitDelay = 0.12 + (Double(registerMap.count) * stepInterval) + 0.14
        DispatchQueue.main.asyncAfter(deadline: .now() + commitDelay) { [weak self] in
            guard let self = self else { return }
            self.statusBanner = "Committing EEPROM / Flash save..."
            self.sendRawPacket(ControllerProtocol.saveToFlashPacket())
            self.writeProgress = 0.96
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + commitDelay + 0.28) { [weak self] in
            guard let self = self else { return }
            self.sendRawPacket(ControllerProtocol.nonFollowingModePacket(enable: false))
            self.writeProgress = 1.0
            self.isWriting = false
            self.lastSaveSucceeded = true
            self.statusBanner = "Saved to controller flash!"
        }
    }

    func writeSingleCalibrationRegister(address: UInt8, value: UInt16, message: String) {
        if isDemoMode {
            rawRegisters[address] = value
            lastSaveSucceeded = true
            statusBanner = "\(message) (Demo)"
            return
        }
        guard isConnected, txCharacteristic != nil else {
            lastSaveSucceeded = false
            statusBanner = "Connect to controller to save calibration"
            return
        }
        sendRawPacket(ControllerProtocol.nonFollowingModePacket(enable: true))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.sendRawPacket(ControllerProtocol.buildRegisterWrite(registerAddress: address, value: value))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.sendRawPacket(ControllerProtocol.saveToFlashPacket())
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
            self?.sendRawPacket(ControllerProtocol.nonFollowingModePacket(enable: false))
            self?.lastSaveSucceeded = true
            self?.statusBanner = message
        }
    }

    func triggerMotorAutoLearn() {
        if isDemoMode {
            statusBanner = "Demo: Auto-Learn sequence started"
            return
        }
        guard isConnected, txCharacteristic != nil else {
            statusBanner = "Connect to controller first"
            return
        }
        sendRawPacket(ControllerProtocol.autoLearnPacket(enable: true))
        statusBanner = "Auto-Learn sent — apply light throttle until motor settles"
    }

    func applyQuickRideMode(_ mode: Int) {
        let hw = selectedProfile
        switch mode {
        case 0:
            config.maxLineCurrentA = hw.maxBatteryAmpsHardware * 0.60
            config.maxPhaseCurrentA = hw.maxPhaseAmpsHardware * 0.65
            config.throttleCurveMode = 0
            config.accSensitivity = 48
            config.fieldWeakeningEnabled = false
            config.speedRestrictionEnabled = true
            config.speedLimitKmh = 35
            statusBanner = "Eco preset applied — tap Save to Controller"
        case 1:
            config.maxLineCurrentA = hw.maxBatteryAmpsHardware * 0.90
            config.maxPhaseCurrentA = hw.maxPhaseAmpsHardware * 0.90
            config.throttleCurveMode = 1
            config.accSensitivity = 96
            config.fieldWeakeningEnabled = true
            config.fieldWeakeningLevel = 2
            config.speedRestrictionEnabled = false
            statusBanner = "Sport preset applied — tap Save to Controller"
        default:
            config.maxLineCurrentA = hw.maxBatteryAmpsHardware
            config.maxPhaseCurrentA = hw.maxPhaseAmpsHardware
            config.boostLineCurrentA = hw.maxBatteryAmpsHardware * 1.12
            config.boostPhaseCurrentA = hw.maxPhaseAmpsHardware * 1.15
            config.throttleCurveMode = 2
            config.accSensitivity = 160
            config.fieldWeakeningEnabled = true
            config.fieldWeakeningLevel = 3
            config.speedRestrictionEnabled = false
            statusBanner = "Max preset applied — tap Save to Controller"
        }
    }

    private func encodeConfigToRegisterMap(_ c: ControllerTuneConfig) -> [(addr: UInt8, val: UInt16)] {
        let effectiveCircumferenceM = c.wheelCircumferenceM * c.speedCalibrationFactor
        let effectiveMaxRPM = c.speedRestrictionEnabled
            ? min(c.maxRPM, (c.speedLimitKmh * 1000.0 / max(0.2, effectiveCircumferenceM) / 60.0) * max(0.1, c.gearRatio))
            : c.maxRPM

        return [
            (0x02, UInt16(max(10, min(600, c.maxLineCurrentA)))),
            (0x03, UInt16(max(20, min(1200, c.maxPhaseCurrentA)))),
            (0x04, UInt16(max(10, min(650, c.boostLineCurrentA)))),
            (0x05, UInt16(max(20, min(1300, c.boostPhaseCurrentA)))),
            (0x06, UInt16(max(1, min(60, c.boostDurationSec)))),

            (0x08, UInt16(max(10, min(120, c.lowSpeedRatioPct)))),
            (0x09, UInt16(max(10, min(120, c.lowPhaseRatioPct)))),
            (0x0A, UInt16(max(10, min(120, c.midSpeedRatioPct)))),
            (0x0B, UInt16(max(10, min(120, c.midPhaseRatioPct)))),
            (0x0C, UInt16(max(10, min(130, c.highSpeedRatioPct)))),
            (0x0D, UInt16(max(10, min(130, c.highPhaseRatioPct)))),
            (0x0E, UInt16(c.reverseEnabled ? max(5, min(60, c.reverseSpeedRatioPct)) : 0)),
            (0x10, UInt16(max(500, min(15000, effectiveMaxRPM)))),

            (0x14, UInt16(c.fieldWeakeningEnabled ? c.fieldWeakeningLevel : 0)),
            (0x15, UInt16(max(500, min(12000, c.weakStartRPM)))),
            (0x16, UInt16(max(0, min(250, c.maxWeakCurrentA)))),

            (0x1E, UInt16(max(200, min(3000, c.throttleLowV * 1000.0)))),
            (0x1F, UInt16(max(2000, min(4900, c.throttleHighV * 1000.0)))),
            (0x20, UInt16(max(3500, min(5000, c.throttleFaultV * 1000.0)))),
            (0x21, UInt16(max(0, min(2, c.throttleCurveMode)))),
            (0x22, UInt16(max(16, min(224, c.accSensitivity)))),
            (0x23, UInt16(c.tractionControlEnabled ? max(1, min(50, c.tractionSlipLimitPct)) : 0)),

            (0x28, UInt16(c.eabsEnabled ? 1 : 0)),
            (0x29, UInt16(max(0, min(150, c.brakeRegenCurrentA)))),
            (0x2A, UInt16(max(0, min(100, c.releaseThrottleRegenA)))),
            (0x2B, UInt16(max(300, min(1400, c.maxRegenVoltageCutoffV * 10.0)))),

            (0x30, UInt16(max(300, min(1400, c.overVoltageLimitV * 10.0)))),
            (0x31, UInt16(max(200, min(1200, c.underVoltageCutoffV * 10.0)))),
            (0x32, UInt16(max(200, min(1200, c.softUnderVoltageV * 10.0)))),
            (0x34, UInt16(max(50, min(120, c.controllerTempLimitC)))),
            (0x35, UInt16(max(60, min(180, c.motorTempLimitC)))),
            (0x36, UInt16(max(0, min(3, c.motorTempSensorType)))),

            (0x3C, UInt16(max(1, min(64, c.polePairs)))),
            (0x3D, UInt16(bitPattern: Int16(max(-180, min(180, c.hallAngleOffsetDeg))))),
            (0x3E, UInt16(max(0, min(2, c.hallSensorType)))),
            (0x42, UInt16(max(1, min(500, c.startKP)))),
            (0x43, UInt16(max(1, min(200, c.startKI)))),
            (0x44, UInt16(max(1, min(500, c.midKP)))),
            (0x45, UInt16(max(1, min(200, c.midKI)))),
            (0x46, UInt16(max(1, min(500, c.maxKP)))),
            (0x47, UInt16(max(1, min(200, c.maxKI)))),
            (0x48, UInt16(max(1, min(200, c.motorAN)))),
            (0x49, UInt16(max(1, min(200, c.motorLM)))),

            (0x50, UInt16(max(500, min(3500, effectiveCircumferenceM * 1000.0)))),
            (0x51, UInt16(c.pushAssistEnabled ? max(1, min(15, c.pushAssistMaxKmh)) : 0)),
            (0x52, UInt16(c.cruiseControlEnabled ? 1 : 0)),
            (0x53, UInt16(max(0, min(120, c.autoParkSeconds)))),
            (0x54, UInt16((c.hillHoldEnabled ? 1 : 0) | (c.hillDescentEnabled ? 2 : 0)))
        ]
    }

    private func processIncomingData(_ data: Data) {
        rxBuffer.append(contentsOf: data)

        while rxBuffer.count >= 16 {
            guard let startIdx = rxBuffer.firstIndex(of: 0xAA) else {
                rxBuffer.removeAll()
                return
            }
            if startIdx > 0 { rxBuffer.removeFirst(startIdx) }
            guard rxBuffer.count >= 16 else { return }

            let packet = Array(rxBuffer[0..<16])
            if ControllerProtocol.verifyPacket(packet) {
                rxBuffer.removeFirst(16)
                decodeValidPacket(packet)
            } else {
                rxBuffer.removeFirst(1)
            }
        }
    }

    private func decodeValidPacket(_ packet: [UInt8]) {
        isHandshaked = true
        telemetry.packetsReceived += 1
        let now = Date()

        let frameID = Int(packet[1] & 0x3F)
        guard frameID < ControllerProtocol.flashReadAddr.count else { return }
        let baseAddr = ControllerProtocol.flashReadAddr[frameID]

        var words: [UInt16] = []
        for i in 0..<6 {
            let offset = 2 + (i * 2)
            let word = UInt16(packet[offset]) | (UInt16(packet[offset + 1]) << 8)
            words.append(word)
            rawRegisters[baseAddr &+ UInt8(i)] = word
        }

        switch baseAddr {
        case 0xE2:
            let statusWord = words[0]
            let lowByte = UInt8(statusWord & 0xFF)
            let highByte = UInt8((statusWord >> 8) & 0xFF)

            let dnrBits = lowByte & 0x03
            telemetry.dnrState = dnrBits == 1 ? "D" : (dnrBits == 2 ? "R" : "N")

            let gearBits = (lowByte >> 2) & 0x03
            telemetry.gearMode = gearBits == 0 ? 3 : (gearBits == 3 ? 2 : 1)
            telemetry.brakeActive = ((lowByte >> 7) & 0x01) == 1 || ((highByte >> 7) & 0x01) == 1
            telemetry.regenActive = ((lowByte >> 4) & 0x01) == 1
            telemetry.cruiseActive = ((highByte >> 2) & 0x01) == 1
            telemetry.boostActive = ((highByte >> 3) & 0x01) == 1

            let rawRPM = Int(words[1])
            telemetry.rpm = rawRPM
            let wheelRPM = Double(rawRPM) / max(0.1, config.gearRatio)
            let effectiveCirc = config.wheelCircumferenceM * config.speedCalibrationFactor
            let kmh = (wheelRPM * effectiveCirc * 60.0) / 1000.0
            telemetry.speedKmh = max(0, kmh)
            telemetry.speedMph = max(0, kmh * 0.621371)

            let rawVolts = (Double(words[2]) / 10.0) + config.voltageOffsetV
            if rawVolts > 10.0 && rawVolts < 160.0 {
                telemetry.batteryVoltage = rawVolts
                if abs(telemetry.batteryCurrent) < 2.5 {
                    telemetry.restingVoltage = rawVolts
                }
                if rawVolts < telemetry.minObservedVoltage {
                    telemetry.minObservedVoltage = rawVolts
                }
            }

            let signedLine = Int16(bitPattern: words[3])
            telemetry.batteryCurrent = Double(signedLine) / 4.0

            let signedPhase = Int16(bitPattern: words[4])
            telemetry.phaseCurrent = Double(signedPhase) / 4.0
            telemetry.faultCode = words[5]

            telemetry.powerWatts = telemetry.batteryVoltage * telemetry.batteryCurrent
            if telemetry.powerWatts > telemetry.peakPowerWatts {
                telemetry.peakPowerWatts = telemetry.powerWatts
            }

            if let prev = lastEnergySampleDate {
                let dtHours = now.timeIntervalSince(prev) / 3600.0
                if dtHours > 0 && dtHours < 0.1 && telemetry.batteryCurrent > 0 {
                    telemetry.totalAmpHoursUsed += telemetry.batteryCurrent * dtHours
                    telemetry.totalWattHoursUsed += telemetry.powerWatts * dtHours
                }
            }
            lastEnergySampleDate = now
            telemetry.lastUpdate = now

            if !didAutoDetectController && telemetry.batteryVoltage > 15.0 {
                let detected = ControllerHardwareProfile.autoDetect(
                    bleName: connectedDeviceName,
                    voltage: telemetry.batteryVoltage,
                    lineAmps: config.maxLineCurrentA,
                    phaseAmps: config.maxPhaseCurrentA,
                    firmwareWord: words[5]
                )
                applyHardwareProfileDefaults(detected, markAutoDetected: true)
            }

        case 0xE8:
            telemetry.controllerTempC = Int(Int16(bitPattern: words[0]))
            telemetry.motorTempC = Int(Int16(bitPattern: words[1]))
            let thrV = Double(words[2]) / 1000.0
            telemetry.throttleVoltage = thrV
            let span = max(0.2, config.throttleHighV - config.throttleLowV)
            let pct = Int(((thrV - config.throttleLowV) / span) * 100.0)
            telemetry.throttlePercent = max(0, min(100, pct))
            if words[3] <= 100 {
                telemetry.stateOfCharge = Int(words[3])
            }

        default:
            break
        }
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

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let match = isTargetController(peripheral: peripheral, advertisementData: advertisementData)
        guard match.isMatch else { return }

        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? "Controller BLE"
        let rssiValue = RSSI.intValue

        if let idx = discoveredControllers.firstIndex(where: { $0.id == peripheral.identifier }) {
            discoveredControllers[idx] = DiscoveredController(
                id: peripheral.identifier,
                peripheral: peripheral,
                name: name,
                rssi: rssiValue,
                detectedHint: match.hint
            )
        } else {
            discoveredControllers.append(
                DiscoveredController(
                    id: peripheral.identifier,
                    peripheral: peripheral,
                    name: name,
                    rssi: rssiValue,
                    detectedHint: match.hint
                )
            )
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        isConnected = true
        connectedDeviceName = peripheral.name ?? "Controller"
        lastEnergySampleDate = .now
        statusBanner = "Connected — discovering UART service..."
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        isConnected = false
        statusBanner = "Connection failed: \(error?.localizedDescription ?? "Unknown error")"
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        isConnected = false
        isHandshaked = false
        txCharacteristic = nil
        rxCharacteristic = nil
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

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristics error: Error?, for service: CBService) {
        guard error == nil, let characteristics = service.characteristics else { return }
        for char in characteristics {
            if char.properties.contains(.writeWithoutResponse) || char.properties.contains(.write) {
                txCharacteristic = char
            }
            if char.properties.contains(.notify) || char.properties.contains(.indicate) {
                rxCharacteristic = char
                peripheral.setNotifyValue(true, for: char)
            }
        }
        if txCharacteristic != nil {
            statusBanner = "Connected to \(connectedDeviceName)"
            startHandshakeAndKeepAlive()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value else { return }
        processIncomingData(value)
    }
}

// MARK: - Modern UI & Navigation
struct MainTunerRootView: View {
    @EnvironmentObject var ble: ControllerBLEManager
    @State private var selectedTab = 0 // 0: Core Tune, 1: Riding, 2: Setup
    @State private var searchText = ""
    @State private var showConnectSheet = false
    @State private var showProfilesSheet = false
    @State private var showAutoLearnSheet = false
    @State private var showDiagnosticsSheet = false
    @State private var showBackupSheet = false

    private let cardBg = Color(red: 0.11, green: 0.11, blue: 0.12)
    private let screenBg = Color(red: 0.06, green: 0.06, blue: 0.07)

    var body: some View {
        NavigationStack {
            ZStack {
                screenBg.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16) {
                        connectionHeaderCard

                        // Search bar matching modern dark tuner layout
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Search settings, inputs, or setup...", text: $searchText)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if !searchText.isEmpty {
                                Button {
                                    searchText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(cardBg, in: RoundedRectangle(cornerRadius: 12))

                        // Segmented tabs: Core Tune | Riding | Setup
                        Picker("Mode", selection: $selectedTab) {
                            if ble.config.showCoreTuneTab {
                                Text("Core Tune").tag(0)
                            }
                            if ble.config.showRidingTab {
                                Text("Riding").tag(1)
                            }
                            if ble.config.showSetupTab {
                                Text("Setup").tag(2)
                            }
                        }
                        .pickerStyle(.segmented)

                        if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                            filteredSettingsCard
                        } else {
                            switch selectedTab {
                            case 0: coreTuneSection
                            case 1: ridingSection
                            default: setupSection
                            }
                        }

                        // Quick 3-tile bar: Parameters | Auto Learn | Profiles
                        quickActionTiles

                        // Backup & Diagnostics card
                        utilityLinksCard

                        // Integration settings list
                        integrationSettingsSection

                        // Save to Controller action card
                        saveToControllerCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
            .navigationTitle("Controller")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showConnectSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(ble.isConnected ? Color.green : Color.orange)
                                .frame(width: 8, height: 8)
                            Text(ble.isConnected ? "Linked" : "Connect")
                                .font(.subheadline.weight(.semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(cardBg, in: Capsule())
                    }
                }
            }
            .sheet(isPresented: $showConnectSheet) { ConnectControllerSheet() }
            .sheet(isPresented: $showProfilesSheet) { ProfilesSheet() }
            .sheet(isPresented: $showAutoLearnSheet) { AutoLearnSheet() }
            .sheet(isPresented: $showDiagnosticsSheet) { DiagnosticsSheet() }
            .sheet(isPresented: $showBackupSheet) { BackupRestoreSheet() }
        }
    }

    private var connectionHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ble.connectedDeviceName)
                        .font(.headline)
                    Text(ble.statusBanner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Text(ble.selectedProfile.modelCode)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }

            if ble.isWriting {
                ProgressView(value: ble.writeProgress)
                    .tint(.blue)
            }

            // Compact live strip
            HStack(spacing: 12) {
                statPill(title: "Speed", value: ble.config.useImperialUnits
                    ? String(format: "%.0f mph", ble.telemetry.speedMph)
                    : String(format: "%.0f km/h", ble.telemetry.speedKmh))
                statPill(title: "Batt", value: String(format: "%.1fV", ble.telemetry.batteryVoltage))
                statPill(title: "Line", value: String(format: "%.0fA", ble.telemetry.batteryCurrent))
                statPill(title: "Phase", value: String(format: "%.0fA", ble.telemetry.phaseCurrent))
            }
        }
        .padding(14)
        .background(cardBg, in: RoundedRectangle(cornerRadius: 16))
    }

    private func statPill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.footnote.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Core Tune Tab
    private var coreTuneSection: some View {
        VStack(spacing: 10) {
            NavigationLink {
                ThreeSpeedDetailView()
            } label: {
                menuRow(icon: "square.3.layers.3d", title: "3-speed settings", trailing: "\(Int(ble.config.lowSpeedRatioPct))/\(Int(ble.config.midSpeedRatioPct))/\(Int(ble.config.highSpeedRatioPct))%")
            }
            .buttonStyle(.plain)

            NavigationLink {
                ThrottleResponseDetailView()
            } label: {
                menuRow(icon: "gauge.with.dots.needle.67percent", title: "Throttle response", trailing: curveName(ble.config.throttleCurveMode))
            }
            .buttonStyle(.plain)

            NavigationLink {
                ThrottleVoltagesDetailView()
            } label: {
                menuRow(icon: "slider.horizontal.below.rectangle", title: "Throttle voltages", trailing: String(format: "%.2f–%.2fV", ble.config.throttleLowV, ble.config.throttleHighV))
            }
            .buttonStyle(.plain)

            NavigationLink {
                PowerDeliveryDetailView()
            } label: {
                menuRow(icon: "chart.line.uptrend.xyaxis", title: "Power delivery", trailing: "\(Int(ble.config.maxLineCurrentA))A / \(Int(ble.config.maxPhaseCurrentA))A")
            }
            .buttonStyle(.plain)

            NavigationLink {
                RegenBrakingDetailView()
            } label: {
                menuRow(icon: "arrow.counterclockwise", title: "Regenerative braking", trailing: ble.config.eabsEnabled ? "\(Int(ble.config.brakeRegenCurrentA))A" : "Off")
            }
            .buttonStyle(.plain)

            NavigationLink {
                TractionResponseDetailView()
            } label: {
                menuRow(icon: "point.topleft.down.curvedto.point.bottomright.up", title: "Traction & power response", trailing: ble.config.tractionControlEnabled ? "TC On" : "Acc \(Int(ble.config.accSensitivity))")
            }
            .buttonStyle(.plain)

            NavigationLink {
                FieldWeakeningDetailView()
            } label: {
                menuRow(icon: "wind", title: "Field weakening", trailing: ble.config.fieldWeakeningEnabled ? "Lv.\(ble.config.fieldWeakeningLevel)" : "Off")
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Riding Tab
    private var ridingSection: some View {
        VStack(spacing: 10) {
            toggleRow(icon: "arrow.uturn.backward", title: "Reverse", isOn: $ble.config.reverseEnabled, detail: "Ratio \(Int(ble.config.reverseSpeedRatioPct))%")
            toggleRow(icon: "timer", title: "Cruise control", isOn: $ble.config.cruiseControlEnabled, detail: "Min \(Int(ble.config.cruiseMinSpeedKmh)) km/h")
            stepperRow(icon: "p.circle", title: "Auto park delay", valueText: "\(ble.config.autoParkSeconds)s", value: $ble.config.autoParkSeconds, range: 0...120, step: 5)
            toggleRow(icon: "figure.walk", title: "Push assist", isOn: $ble.config.pushAssistEnabled, detail: "Max \(Int(ble.config.pushAssistMaxKmh)) km/h")
            toggleRow(icon: "bolt", title: "Boost", isOn: $ble.config.boostButtonEnabled, detail: "+\(Int(ble.config.boostLineCurrentA))A / \(Int(ble.config.boostDurationSec))s")
            toggleRow(icon: "speedometer", title: "Speed restriction", isOn: $ble.config.speedRestrictionEnabled, detail: "Cap \(Int(ble.config.speedLimitKmh)) km/h")
            toggleRow(icon: "mountain.2", title: "Hill hold & descent", isOn: $ble.config.hillHoldEnabled, detail: ble.config.hillDescentEnabled ? "Hold + Descent" : "Hold Only")
        }
    }

    // MARK: - Setup Tab
    private var setupSection: some View {
        VStack(spacing: 10) {
            NavigationLink {
                ControllerHardwarePickerView()
            } label: {
                menuRow(icon: "cpu", title: "Controller hardware profile", trailing: ble.selectedProfile.modelCode)
            }
            .buttonStyle(.plain)

            NavigationLink {
                BMSProtectionDetailView()
            } label: {
                menuRow(icon: "battery.100", title: "BMS & voltage / temp limits", trailing: "\(Int(ble.config.underVoltageCutoffV))–\(Int(ble.config.overVoltageLimitV))V")
            }
            .buttonStyle(.plain)

            NavigationLink {
                MotorFOCDetailView()
            } label: {
                menuRow(icon: "waveform.path.ecg", title: "Motor & FOC PID", trailing: "\(ble.config.polePairs) poles")
            }
            .buttonStyle(.plain)

            NavigationLink {
                SpeedCalibrationDetailView()
            } label: {
                menuRow(icon: "ruler", title: "Speed & wheel calibration", trailing: String(format: "%.2fm", ble.config.wheelCircumferenceM))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Search Filter
    private var filteredSettingsCard: some View {
        let q = searchText.lowercased()
        let items: [(String, String, () -> Void)] = [
            ("3-speed settings", "Low / Mid / High speed & phase ratios", { selectedTab = 0 }),
            ("Throttle response", "Curve mode & acceleration sensitivity", { selectedTab = 0 }),
            ("Throttle voltages", "Low, high & fault voltage thresholds", { selectedTab = 0 }),
            ("Power delivery", "Line amps, phase amps, boost & max RPM", { selectedTab = 0 }),
            ("Regenerative braking", "EABS, brake regen & release regen", { selectedTab = 0 }),
            ("Traction & power response", "Traction slip control & response", { selectedTab = 0 }),
            ("Field weakening", "High-RPM flux weakening", { selectedTab = 0 }),
            ("Reverse", "Enable reverse & reverse speed limit", { selectedTab = 1 }),
            ("Cruise control", "Speed lock & minimum speed", { selectedTab = 1 }),
            ("Park", "Auto-park timeout", { selectedTab = 1 }),
            ("Push assist", "Walk/push speed assist", { selectedTab = 1 }),
            ("Boost", "Temporary over-current boost", { selectedTab = 1 }),
            ("Speed restriction", "Top speed limiter", { selectedTab = 1 }),
            ("Hill hold & descent", "Slope holding & descent control", { selectedTab = 1 }),
            ("BMS", "Cell count, capacity & voltage cutoffs", { selectedTab = 2 }),
            ("Speed calibration", "Wheel circumference & calibration factor", { selectedTab = 2 }),
            ("Diagnostics", "Live telemetry, temps & fault codes", { showDiagnosticsSheet = true }),
            ("Backup, restore & firmware", "Save/load profiles & flash backup", { showBackupSheet = true })
        ].filter { $0.0.lowercased().contains(q) || $0.1.lowercased().contains(q) }

        return VStack(spacing: 8) {
            if items.isEmpty {
                Text("No matching settings for \"\(searchText)\"")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                ForEach(items, id: \.0) { item in
                    Button {
                        item.2()
                        searchText = ""
                    } label: {
                        menuRow(icon: "magnifyingglass", title: item.0, trailing: "Open")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Quick Tiles (Parameters | Auto Learn | Profiles)
    private var quickActionTiles: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    selectedTab = 0
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.title3)
                        Text("Parameters")
                            .font(.caption.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                }
                .buttonStyle(.plain)

                Divider().frame(height: 44)

                Button {
                    showAutoLearnSheet = true
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "viewfinder")
                            .font(.title3)
                        Text("Auto Learn")
                            .font(.caption.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                }
                .buttonStyle(.plain)

                Divider().frame(height: 44)

                Button {
                    showProfilesSheet = true
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "square.3.layers.3d.down.right")
                            .font(.title3)
                        Text("Profiles")
                            .font(.caption.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                }
                .buttonStyle(.plain)
            }
            .background(cardBg)

            Divider()

            Button {
                showBackupSheet = true
            } label: {
                menuRow(icon: "arrow.counterclockwise.circle", title: "Backup, restore & firmware", trailing: ble.selectedProfile.firmwareTag)
            }
            .buttonStyle(.plain)

            Divider()

            Button {
                showDiagnosticsSheet = true
            } label: {
                menuRow(icon: "waveform.path.ecg", title: "Diagnostics", trailing: ble.telemetry.faultCode == 0 ? "OK" : "Fault")
            }
            .buttonStyle(.plain)
        }
        .background(cardBg, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Utility & Integration Settings
    private var utilityLinksCard: some View {
        HStack(spacing: 8) {
            ForEach(["Eco", "Sport", "Max"].indices, id: \.self) { idx in
                let label = ["Eco", "Sport", "Max"][idx]
                Button {
                    ble.applyQuickRideMode(idx)
                } label: {
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var integrationSettingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Integration settings")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            VStack(spacing: 10) {
                NavigationLink {
                    ProfileDataSettingsView()
                } label: {
                    menuRow(icon: "gearshape", title: "Profile & data", trailing: "\(ble.savedProfiles.count) saved")
                }
                .buttonStyle(.plain)

                NavigationLink {
                    BMSProtectionDetailView()
                } label: {
                    menuRow(icon: "battery.75", title: "BMS", trailing: "\(ble.config.batterySeriesCells)S \(Int(ble.config.batteryCapacityAh))Ah")
                }
                .buttonStyle(.plain)

                Button {
                    showDiagnosticsSheet = true
                } label: {
                    menuRow(icon: "arrow.up.left.and.arrow.down.right", title: "Fullscreen display", trailing: "Live")
                }
                .buttonStyle(.plain)

                NavigationLink {
                    SpeedCalibrationDetailView()
                } label: {
                    menuRow(icon: "waveform", title: "Speed calibration", trailing: String(format: "%.2fx", ble.config.speedCalibrationFactor))
                }
                .buttonStyle(.plain)

                NavigationLink {
                    CustomizeTabsView()
                } label: {
                    menuRow(icon: "slider.horizontal.2.square", title: "Customize tabs", trailing: "Edit")
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Save to Controller Button
    private var saveToControllerCard: some View {
        VStack(spacing: 10) {
            Button {
                ble.writeAllParametersToController()
            } label: {
                HStack(spacing: 8) {
                    if ble.isWriting {
                        ProgressView()
                            .tint(.black)
                    } else {
                        Image(systemName: "externaldrive.badge.checkmark")
                    }
                    Text(ble.isWriting ? "Saving to Controller..." : "Save All Settings to Controller")
                        .font(.headline)
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
            }
            .disabled(ble.isWriting)

            if let ok = ble.lastSaveSucceeded {
                Text(ok ? "Flash write command sent & committed." : "Connect controller or start Demo Mode first.")
                    .font(.caption)
                    .foregroundStyle(ok ? .green : .orange)
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Reusable Row Helpers
    private func menuRow(icon: String, title: String, trailing: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            Text(title)
                .font(.body)
            Spacer()
            Text(trailing)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(cardBg, in: RoundedRectangle(cornerRadius: 12))
    }

    private func toggleRow(icon: String, title: String, isOn: Binding<Bool>, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(cardBg, in: RoundedRectangle(cornerRadius: 12))
    }

    private func stepperRow(icon: String, title: String, valueText: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            Text(title)
                .font(.body)
            Spacer()
            Text(valueText)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            Stepper("", value: value, in: range, step: step)
                .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(cardBg, in: RoundedRectangle(cornerRadius: 12))
    }

    private func curveName(_ mode: Int) -> String {
        switch mode {
        case 0: return "Linear"
        case 1: return "Progressive"
        default: return "Aggressive"
        }
    }
}

// MARK: - Detail Views
struct ThreeSpeedDetailView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        Form {
            Section("Gear 1 (Low)") {
                SliderRow(label: "Speed Limit", value: $ble.config.lowSpeedRatioPct, range: 10...120, unit: "%")
                SliderRow(label: "Phase Current Ratio", value: $ble.config.lowPhaseRatioPct, range: 10...120, unit: "%")
            }
            Section("Gear 2 (Mid)") {
                SliderRow(label: "Speed Limit", value: $ble.config.midSpeedRatioPct, range: 10...120, unit: "%")
                SliderRow(label: "Phase Current Ratio", value: $ble.config.midPhaseRatioPct, range: 10...120, unit: "%")
            }
            Section("Gear 3 (High)") {
                SliderRow(label: "Speed Limit", value: $ble.config.highSpeedRatioPct, range: 10...130, unit: "%")
                SliderRow(label: "Phase Current Ratio", value: $ble.config.highPhaseRatioPct, range: 10...130, unit: "%")
            }
            Section("Reverse & Max RPM") {
                SliderRow(label: "Reverse Speed", value: $ble.config.reverseSpeedRatioPct, range: 5...60, unit: "%")
                SliderRow(label: "Max Motor RPM", value: $ble.config.maxRPM, range: 500...15000, step: 50, unit: " RPM")
            }
        }
        .navigationTitle("3-Speed Settings")
    }
}

struct ThrottleResponseDetailView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        Form {
            Section("Throttle Curve") {
                Picker("Response Curve", selection: $ble.config.throttleCurveMode) {
                    Text("Linear").tag(0)
                    Text("Progressive").tag(1)
                    Text("Aggressive").tag(2)
                }
                .pickerStyle(.segmented)
            }
            Section("Acceleration Sensitivity") {
                SliderRow(label: "Accel Sensitivity", value: $ble.config.accSensitivity, range: 16...224, unit: "")
            }
        }
        .navigationTitle("Throttle Response")
    }
}

struct ThrottleVoltagesDetailView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        Form {
            Section("Live Input") {
                LabeledContent("Throttle Signal", value: String(format: "%.2f V (%d%%)", ble.telemetry.throttleVoltage, ble.telemetry.throttlePercent))
            }
            Section("Calibration Thresholds") {
                SliderRow(label: "Zero Throttle Low", value: $ble.config.throttleLowV, range: 0.2...2.5, step: 0.05, unit: "V")
                SliderRow(label: "Full Throttle High", value: $ble.config.throttleHighV, range: 2.5...4.8, step: 0.05, unit: "V")
                SliderRow(label: "Fault Cutoff High", value: $ble.config.throttleFaultV, range: 3.8...5.0, step: 0.05, unit: "V")
            }
        }
        .navigationTitle("Throttle Voltages")
    }
}

struct PowerDeliveryDetailView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        Form {
            Section("Continuous Current") {
                SliderRow(label: "Max Battery (Line) Current", value: $ble.config.maxLineCurrentA, range: 10...350, unit: "A")
                SliderRow(label: "Max Phase Current", value: $ble.config.maxPhaseCurrentA, range: 20...750, step: 5, unit: "A")
            }
            Section("Boost Current") {
                SliderRow(label: "Boost Line Current", value: $ble.config.boostLineCurrentA, range: 10...400, unit: "A")
                SliderRow(label: "Boost Phase Current", value: $ble.config.boostPhaseCurrentA, range: 20...850, step: 5, unit: "A")
                SliderRow(label: "Boost Duration", value: $ble.config.boostDurationSec, range: 1...60, unit: "s")
            }
        }
        .navigationTitle("Power Delivery")
    }
}

struct RegenBrakingDetailView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        Form {
            Section("EABS & Regen Current") {
                Toggle("Enable EABS Braking", isOn: $ble.config.eabsEnabled)
                SliderRow(label: "Brake Lever Regen", value: $ble.config.brakeRegenCurrentA, range: 0...150, unit: "A")
                SliderRow(label: "Release Throttle Regen", value: $ble.config.releaseThrottleRegenA, range: 0...100, unit: "A")
                SliderRow(label: "Max Regen Voltage Limit", value: $ble.config.maxRegenVoltageCutoffV, range: 40...120, step: 0.5, unit: "V")
            }
        }
        .navigationTitle("Regenerative Braking")
    }
}

struct TractionResponseDetailView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        Form {
            Section("Traction Control") {
                Toggle("Traction Control", isOn: $ble.config.tractionControlEnabled)
                if ble.config.tractionControlEnabled {
                    SliderRow(label: "Max Wheel Slip", value: $ble.config.tractionSlipLimitPct, range: 2...50, unit: "%")
                }
            }
            Section("Response") {
                SliderRow(label: "Acceleration Sensitivity", value: $ble.config.accSensitivity, range: 16...224, unit: "")
            }
        }
        .navigationTitle("Traction & Power Response")
    }
}

struct FieldWeakeningDetailView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        Form {
            Section("Flux Weakening") {
                Toggle("Enable Field Weakening", isOn: $ble.config.fieldWeakeningEnabled)
                Stepper("Weakening Level: \(ble.config.fieldWeakeningLevel)", value: $ble.config.fieldWeakeningLevel, in: 1...5)
                SliderRow(label: "Start RPM", value: $ble.config.weakStartRPM, range: 500...12000, step: 100, unit: " RPM")
                SliderRow(label: "Max Weakening Amps", value: $ble.config.maxWeakCurrentA, range: 0...250, unit: "A")
            }
        }
        .navigationTitle("Field Weakening")
    }
}

struct ControllerHardwarePickerView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        List {
            ForEach(ControllerHardwareProfile.presets) { profile in
                Button {
                    ble.applyHardwareProfileDefaults(profile, markAutoDetected: false)
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(profile.displayName)
                                .font(.body.weight(.medium))
                            Text("\(profile.modelCode) • \(Int(profile.maxBatteryAmpsHardware))A Batt / \(Int(profile.maxPhaseAmpsHardware))A Phase")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if ble.selectedProfile.id == profile.id {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.blue)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("Controller Hardware")
    }
}

struct BMSProtectionDetailView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        Form {
            Section("Battery Pack") {
                Stepper("Series Cells: \(ble.config.batterySeriesCells)S", value: $ble.config.batterySeriesCells, in: 6...36)
                SliderRow(label: "Pack Capacity", value: $ble.config.batteryCapacityAh, range: 5...150, unit: "Ah")
                Stepper("Cycle Count: \(ble.config.batteryCycleCount)", value: $ble.config.batteryCycleCount, in: 0...5000)
                LabeledContent("BMS Status", value: ble.telemetry.bmsStatusText)
            }
            Section("Voltage & Thermal Limits") {
                SliderRow(label: "Over-Voltage Limit", value: $ble.config.overVoltageLimitV, range: 35...130, step: 0.5, unit: "V")
                SliderRow(label: "Soft Under-Voltage", value: $ble.config.softUnderVoltageV, range: 25...110, step: 0.5, unit: "V")
                SliderRow(label: "Hard Under-Voltage Cutoff", value: $ble.config.underVoltageCutoffV, range: 20...105, step: 0.5, unit: "V")
                SliderRow(label: "Controller Temp Limit", value: $ble.config.controllerTempLimitC, range: 50...120, unit: "°C")
                SliderRow(label: "Motor Temp Limit", value: $ble.config.motorTempLimitC, range: 60...180, unit: "°C")
            }
        }
        .navigationTitle("BMS & Protection")
    }
}

struct MotorFOCDetailView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        Form {
            Section("Motor & Hall") {
                Stepper("Pole Pairs: \(ble.config.polePairs)", value: $ble.config.polePairs, in: 1...64)
                SliderRow(label: "Hall Angle Offset", value: $ble.config.hallAngleOffsetDeg, range: -180...180, unit: "°")
                Picker("Hall Sensor Type", selection: $ble.config.hallSensorType) {
                    Text("120° Hall").tag(0)
                    Text("60° Hall").tag(1)
                    Text("Sensorless / Encoder").tag(2)
                }
            }
            Section("FOC PID Gains") {
                SliderRow(label: "Start KP", value: $ble.config.startKP, range: 1...300, unit: "")
                SliderRow(label: "Start KI", value: $ble.config.startKI, range: 1...100, unit: "")
                SliderRow(label: "Mid KP", value: $ble.config.midKP, range: 1...400, unit: "")
                SliderRow(label: "Mid KI", value: $ble.config.midKI, range: 1...150, unit: "")
                SliderRow(label: "Max KP", value: $ble.config.maxKP, range: 1...500, unit: "")
                SliderRow(label: "Max KI", value: $ble.config.maxKI, range: 1...200, unit: "")
            }
        }
        .navigationTitle("Motor & FOC PID")
    }
}

struct SpeedCalibrationDetailView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        Form {
            Section("Wheel & Gear Ratio") {
                SliderRow(label: "Wheel Circumference", value: $ble.config.wheelCircumferenceM, range: 0.5...3.0, step: 0.01, unit: "m")
                SliderRow(label: "Gear Ratio", value: $ble.config.gearRatio, range: 0.5...12.0, step: 0.1, unit: "x")
                SliderRow(label: "Speed Calibration Factor", value: $ble.config.speedCalibrationFactor, range: 0.70...1.30, step: 0.01, unit: "x")
                SliderRow(label: "Voltage Offset", value: $ble.config.voltageOffsetV, range: -5.0...5.0, step: 0.1, unit: "V")
            }
            Section("Units") {
                Toggle("Use Imperial (mph)", isOn: $ble.config.useImperialUnits)
            }
        }
        .navigationTitle("Speed Calibration")
    }
}

struct ProfileDataSettingsView: View {
    @EnvironmentObject var ble: ControllerBLEManager
    @State private var newProfileName = ""

    var body: some View {
        Form {
            Section("Save Current Tune") {
                TextField("Profile name (e.g. Rain, Trail)", text: $newProfileName)
                Button("Save Profile") {
                    ble.saveCurrentAsProfile(name: newProfileName)
                    newProfileName = ""
                }
                .disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Section("Saved Profiles") {
                ForEach(ble.savedProfiles) { prof in
                    Button {
                        ble.loadProfile(prof)
                    } label: {
                        HStack {
                            Text(prof.name)
                            Spacer()
                            Text("Load")
                                .foregroundStyle(.blue)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Profile & Data")
    }
}

struct CustomizeTabsView: View {
    @EnvironmentObject var ble: ControllerBLEManager

    var body: some View {
        Form {
            Section("Visible Tabs") {
                Toggle("Core Tune", isOn: $ble.config.showCoreTuneTab)
                Toggle("Riding", isOn: $ble.config.showRidingTab)
                Toggle("Setup", isOn: $ble.config.showSetupTab)
            }
        }
        .navigationTitle("Customize Tabs")
    }
}

// MARK: - Sheets
struct ConnectControllerSheet: View {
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
                        Label("Start Demo Mode (No Hardware)", systemImage: "play.circle.fill")
                    }
                }

                Section("Discovered Controllers") {
                    if ble.discoveredControllers.isEmpty {
                        Text(ble.isScanning ? "Scanning..." : "Tap Scan to search for your controller.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(ble.discoveredControllers) { ctrl in
                            Button {
                                ble.connect(to: ctrl)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(ctrl.name).font(.headline)
                                        Text(ctrl.detectedHint).font(.caption).foregroundStyle(.secondary)
                                    }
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
            }
            .navigationTitle("Connect Controller")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(ble.isScanning ? "Stop" : "Scan") {
                        ble.isScanning ? ble.stopScan() : ble.startScan()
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
                Section("New Profile") {
                    HStack {
                        TextField("Profile name", text: $name)
                        Button("Save") {
                            ble.saveCurrentAsProfile(name: name)
                            name = ""
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section("Saved Profiles") {
                    ForEach(ble.savedProfiles) { item in
                        Button {
                            ble.loadProfile(item)
                            dismiss()
                        } label: {
                            HStack {
                                Text(item.name)
                                Spacer()
                                Text("Apply")
                                    .foregroundStyle(.blue)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            ble.deleteProfile(ble.savedProfiles[idx])
                        }
                    }
                }
            }
            .navigationTitle("Profiles")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct AutoLearnSheet: View {
    @EnvironmentObject var ble: ControllerBLEManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "viewfinder.circle")
                    .font(.system(size: 52))
                    .foregroundStyle(.blue)
                Text("Motor Hall & Phase Auto-Learn")
                    .font(.title3.weight(.semibold))
                Text("Lift the drive wheel off the ground. Tap Start Auto-Learn, then apply very light throttle until the controller finishes calibration.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                Button {
                    ble.triggerMotorAutoLearn()
                } label: {
                    Text("Start Auto-Learn")
                        .font(.headline)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(.horizontal)

                Spacer()
            }
            .padding(.top, 28)
            .navigationTitle("Auto Learn")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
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
            List {
                Section("Status & Faults") {
                    LabeledContent("Faults", value: ble.telemetry.faultDescription)
                    LabeledContent("BMS State", value: ble.telemetry.bmsStatusText)
                    LabeledContent("Packets", value: "\(ble.telemetry.packetsReceived)")
                }
                Section("Temperatures & Power") {
                    LabeledContent("Controller Temp", value: "\(ble.telemetry.controllerTempC) °C")
                    LabeledContent("Motor Temp", value: "\(ble.telemetry.motorTempC) °C")
                    LabeledContent("Power", value: String(format: "%.0f W (Peak %.0f W)", ble.telemetry.powerWatts, ble.telemetry.peakPowerWatts))
                    LabeledContent("Voltage Sag", value: String(format: "%.1f V", ble.telemetry.voltageSag))
                }
                Section("Motor & Speed") {
                    LabeledContent("RPM", value: "\(ble.telemetry.rpm)")
                    LabeledContent("Speed", value: String(format: "%.1f km/h / %.1f mph", ble.telemetry.speedKmh, ble.telemetry.speedMph))
                    LabeledContent("Gear / DNR", value: "G\(ble.telemetry.gearMode) • \(ble.telemetry.dnrState)")
                }
            }
            .navigationTitle("Diagnostics")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct BackupRestoreSheet: View {
    @EnvironmentObject var ble: ControllerBLEManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Controller Flash") {
                    Button("Write & Commit All Settings to Controller") {
                        ble.writeAllParametersToController()
                        dismiss()
                    }
                }
                Section("Hardware & Firmware") {
                    LabeledContent("Model", value: ble.selectedProfile.modelCode)
                    LabeledContent("Firmware", value: ble.selectedProfile.firmwareTag)
                    LabeledContent("Cached Registers", value: "\(ble.rawRegisters.count)")
                }
            }
            .navigationTitle("Backup & Restore")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct SliderRow: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1.0
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text(formattedValue + unit)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: step)
        }
    }

    private var formattedValue: String {
        if step < 1.0 {
            return String(format: "%.2f", value)
        }
        return String(format: "%.0f", value)
    }
}
