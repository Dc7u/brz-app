import SwiftUI
import CoreBluetooth
import Combine

// MARK: - App Entry Point
@main
struct JaydenBRZTunerApp: App {
    @StateObject private var bleManager = FarDriverBLEManager()

    var body: some Scene {
        WindowGroup {
            MainTunerRootView()
                .environmentObject(bleManager)
                .preferredColorScheme(.dark)
        }
    }
}

// MARK: - FarDriver Protocol & CRC16 Engine
enum FarDriverProtocol {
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
            id: "brz_neon_h90",
            displayName: "BRZ Neon Thunder Pro (72V 5000W)",
            modelCode: "WN72V85A_17_2KH90",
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
            displayName: "FarDriver ND72260 (72V)",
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
            displayName: "FarDriver ND72360 (72V)",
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
            displayName: "FarDriver ND72450 (72V)",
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
            displayName: "FarDriver ND72530 (72V)",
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
            displayName: "FarDriver ND96680 (96V)",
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
        if upper.contains("WN72") || upper.contains("BRZ") || upper.contains("H90") {
            return presets[0]
        }
        if voltage > 88.0 || upper.contains("96680") {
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
        if firmwareWord == 90 || (lineAmps >= 82 && lineAmps <= 90 && phaseAmps >= 250 && phaseAmps <= 270) {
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

// MARK: - Live Telemetry & Battery/BMS Model
struct LiveTelemetry {
    var batteryVoltage: Double = 0.0
    var restingVoltage: Double = 0.0
    var minObservedVoltage: Double = 999.0
    var batteryCurrent: Double = 0.0
    var phaseCurrent: Double = 0.0
    var powerWatts: Double = 0.0
    var peakPowerWatts: Double = 0.0
    var totalAmpHoursUsed: Double = 0.0
    var totalWattHoursUsed: Double = 0.0
    var rpm: Int = 0
    var speedKmh: Double = 0.0
    var speedMph: Double = 0.0
    var controllerTempC: Int = 0
    var motorTempC: Int = 0
    var throttleVoltage: Double = 0.0
    var throttlePercent: Int = 0
    var stateOfCharge: Int = 0
    var gearMode: Int = 1
    var dnrState: String = "N"
    var brakeActive: Bool = false
    var regenActive: Bool = false
    var cruiseActive: Bool = false
    var boostActive: Bool = false
    var faultCode: UInt16 = 0
    var detectedFirmware: String = "Auto-Detecting..."
    var detectedModel: String = "WN72V85A_17_2KH90"
    var autoDetectedBadge: String = "Scanning"
    var packetsReceived: Int = 0
    var lastUpdate: Date = .distantPast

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

// MARK: - Tunable Controller Configuration & Calibration Parameters
struct ControllerTuneConfig: Codable, Equatable {
    // Power & Current
    var maxLineCurrentA: Double = 85.0          // Reg 0x02
    var maxPhaseCurrentA: Double = 260.0        // Reg 0x03
    var boostLineCurrentA: Double = 95.0        // Reg 0x04
    var boostPhaseCurrentA: Double = 290.0      // Reg 0x05
    var boostDurationSec: Double = 10.0         // Reg 0x06

    // 3-Speed & RPM
    var lowSpeedRatioPct: Double = 45.0         // Reg 0x08
    var lowPhaseRatioPct: Double = 50.0         // Reg 0x09
    var midSpeedRatioPct: Double = 75.0         // Reg 0x0A
    var midPhaseRatioPct: Double = 80.0         // Reg 0x0B
    var highSpeedRatioPct: Double = 100.0       // Reg 0x0C
    var highPhaseRatioPct: Double = 100.0       // Reg 0x0D
    var reverseSpeedRatioPct: Double = 25.0     // Reg 0x0E
    var maxRPM: Double = 6500.0                 // Reg 0x10

    // Field Weakening
    var fieldWeakeningEnabled: Bool = true      // Reg 0x14
    var fieldWeakeningLevel: Int = 2
    var weakStartRPM: Double = 3200.0           // Reg 0x15
    var maxWeakCurrentA: Double = 45.0          // Reg 0x16

    // Throttle Calibration
    var throttleLowV: Double = 1.15             // Reg 0x1E
    var throttleHighV: Double = 4.10            // Reg 0x1F
    var throttleFaultV: Double = 4.70           // Reg 0x20
    var throttleCurveMode: Int = 1              // Reg 0x21
    var accSensitivity: Double = 96.0           // Reg 0x22

    // Regen & Braking
    var eabsEnabled: Bool = true                // Reg 0x28
    var brakeRegenCurrentA: Double = 35.0       // Reg 0x29
    var releaseThrottleRegenA: Double = 12.0    // Reg 0x2A
    var maxRegenVoltageCutoffV: Double = 84.5   // Reg 0x2B

    // Battery & BMS Protection
    var batterySeriesCells: Int = 20
    var batteryCapacityAh: Double = 40.0
    var batteryCycleCount: Int = 45
    var overVoltageLimitV: Double = 86.0        // Reg 0x30
    var underVoltageCutoffV: Double = 60.0      // Reg 0x31
    var softUnderVoltageV: Double = 63.0        // Reg 0x32
    var controllerTempLimitC: Double = 85.0     // Reg 0x34
    var motorTempLimitC: Double = 125.0         // Reg 0x35
    var motorTempSensorType: Int = 1            // Reg 0x36

    // Motor & FOC
    var polePairs: Int = 16                     // Reg 0x3C
    var hallAngleOffsetDeg: Double = 0.0        // Reg 0x3D
    var hallSensorType: Int = 0                 // Reg 0x3E
    var startKP: Double = 40.0                  // Reg 0x42
    var startKI: Double = 4.0                   // Reg 0x43
    var midKP: Double = 80.0                    // Reg 0x44
    var midKI: Double = 8.0                     // Reg 0x45
    var maxKP: Double = 120.0                   // Reg 0x46
    var maxKI: Double = 12.0                    // Reg 0x47
    var motorAN: Double = 18.0                  // Reg 0x48
    var motorLM: Double = 24.0                  // Reg 0x49

    // Calibration & Geometry
    var wheelCircumferenceM: Double = 1.58      // Reg 0x50
    var speedCalibrationFactor: Double = 1.00
    var voltageOffsetV: Double = 0.0
    var gearRatio: Double = 1.0
    var cruiseControlEnabled: Bool = true       // Reg 0x52
    var autoParkSeconds: Int = 15               // Reg 0x53
}

// MARK: - FarDriver Controller-Only BLE Manager
final class FarDriverBLEManager: NSObject, ObservableObject {
    @Published var isBluetoothPoweredOn = false
    @Published var isScanning = false
    @Published var isConnected = false
    @Published var isHandshaked = false
    @Published var discoveredControllers: [DiscoveredController] = []
    @Published var connectedDeviceName: String = "Not Connected"
    @Published var selectedProfile: ControllerHardwareProfile = ControllerHardwareProfile.presets[0]
    @Published var didAutoDetectController = false

    @Published var telemetry = LiveTelemetry()
    @Published var config = ControllerTuneConfig()
    @Published var rawRegisters: [UInt8: UInt16] = [:]

    @Published var isWriting = false
    @Published var writeProgress: Double = 0.0
    @Published var statusBanner: String = "Tap Connect to find your FarDriver controller"
    @Published var isDemoMode = false

    private var centralManager: CBCentralManager!
    private var connectedPeripheral: CBPeripheral?
    private var txCharacteristic: CBCharacteristic?
    private var rxCharacteristic: CBCharacteristic?

    private var rxBuffer: [UInt8] = []
    private var keepAliveTimer: Timer?
    private var demoSimulationTimer: Timer?
    private var lastEnergySampleDate: Date?

    private let fardriverServiceUUIDs: [CBUUID] = [
        CBUUID(string: "FFE0"),
        CBUUID(string: "FFF0"),
        CBUUID(string: "0000FFE0-0000-1000-8000-00805F9B34FB"),
        CBUUID(string: "0000FFF0-0000-1000-8000-00805F9B34FB")
    ]

    private let validControllerNamePrefixes: [String] = [
        "YUANQU", "FARDRIVER", "BRZ", "WN72", "WN96", "ND72", "ND96", "JD-BLE", "YQFOC", "FOC"
    ]

    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: .main)
        applyHardwareProfileDefaults(selectedProfile, markAutoDetected: false)
    }

    private func isFarDriverController(peripheral: CBPeripheral, advertisementData: [String: Any]) -> (isMatch: Bool, hint: String) {
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let upperName = localName.uppercased()

        let advertisedServices = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let hasFarDriverUUID = advertisedServices.contains { uuid in
            fardriverServiceUUIDs.contains(uuid)
        }

        let matchedPrefix = validControllerNamePrefixes.first { upperName.contains($0) }

        if hasFarDriverUUID || matchedPrefix != nil {
            let hint: String
            if upperName.contains("BRZ") || upperName.contains("WN72") || upperName.contains("H90") {
                hint = "BRZ / WN72 H90 Controller"
            } else if upperName.contains("ND96") {
                hint = "FarDriver 96V Controller"
            } else if upperName.contains("ND72") {
                hint = "FarDriver 72V Controller"
            } else {
                hint = "FarDriver FOC UART Dongle"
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
        telemetry.autoDetectedBadge = markAutoDetected ? "Auto-Detected: \(profile.modelCode)" : profile.modelCode
    }

    func startScan() {
        stopDemoMode()
        guard centralManager.state == .poweredOn else {
            statusBanner = "Turn on Bluetooth in iOS Settings"
            return
        }
        discoveredControllers.removeAll()
        isScanning = true
        statusBanner = "Searching for FarDriver controllers only..."

        centralManager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )

        DispatchQueue.main.asyncAfter(deadline: .now() + 12.0) { [weak self] in
            guard let self = self, self.isScanning else { return }
            self.stopScan()
            if self.discoveredControllers.isEmpty && !self.isConnected {
                self.statusBanner = "No FarDriver controller found. Check bike key is ON."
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

    func sendRawPacket(_ data: Data) {
        guard let peripheral = connectedPeripheral, let tx = txCharacteristic else { return }
        let writeType: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse)
            ? .withoutResponse
            : .withResponse
        peripheral.writeValue(data, for: tx, type: writeType)
    }

    func startHandshakeAndKeepAlive() {
        sendRawPacket(FarDriverProtocol.loginWakePacket())
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.sendRawPacket(FarDriverProtocol.loginWakePacket())
        }

        keepAliveTimer?.invalidate()
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, self.isConnected else { return }
            self.sendRawPacket(FarDriverProtocol.keepAlivePacket())
        }
    }

    func writeAllParametersToController() {
        let registerMap = encodeConfigToRegisterMap(config)

        if isDemoMode {
            isWriting = true
            writeProgress = 0.0
            for (idx, entry) in registerMap.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.015) { [weak self] in
                    guard let self = self else { return }
                    self.rawRegisters[entry.addr] = entry.val
                    self.writeProgress = Double(idx + 1) / Double(registerMap.count)
                    if idx == registerMap.count - 1 {
                        self.isWriting = false
                        self.statusBanner = "Saved to Controller Flash (Demo)"
                    }
                }
            }
            return
        }

        guard isConnected, txCharacteristic != nil else {
            statusBanner = "Connect to your controller first"
            return
        }

        isWriting = true
        writeProgress = 0.0
        statusBanner = "Writing tune to controller..."

        sendRawPacket(FarDriverProtocol.nonFollowingModePacket(enable: true))

        for (index, entry) in registerMap.enumerated() {
            let delay = 0.12 + (Double(index) * 0.045)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self else { return }
                let pkt = FarDriverProtocol.buildRegisterWrite(registerAddress: entry.addr, value: entry.val)
                self.sendRawPacket(pkt)
                self.rawRegisters[entry.addr] = entry.val
                self.writeProgress = Double(index + 1) / Double(registerMap.count + 2)
            }
        }

        let finalDelay = 0.12 + (Double(registerMap.count) * 0.045) + 0.12
        DispatchQueue.main.asyncAfter(deadline: .now() + finalDelay) { [weak self] in
            self?.sendRawPacket(FarDriverProtocol.saveToFlashPacket())
            self?.writeProgress = 0.96
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + finalDelay + 0.25) { [weak self] in
            guard let self = self else { return }
            self.sendRawPacket(FarDriverProtocol.nonFollowingModePacket(enable: false))
            self.writeProgress = 1.0
            self.isWriting = false
            self.statusBanner = "Tune written & saved permanently!"
        }
    }

    func writeSingleCalibrationRegister(address: UInt8, value: UInt16, message: String) {
        if isDemoMode {
            rawRegisters[address] = value
            statusBanner = message
            return
        }
        guard isConnected else {
            statusBanner = "Connect to controller to save calibration"
            return
        }
        sendRawPacket(FarDriverProtocol.nonFollowingModePacket(enable: true))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.sendRawPacket(FarDriverProtocol.buildRegisterWrite(registerAddress: address, value: value))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.sendRawPacket(FarDriverProtocol.saveToFlashPacket())
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
            self?.sendRawPacket(FarDriverProtocol.nonFollowingModePacket(enable: false))
            self?.statusBanner = message
        }
    }

    func triggerMotorAutoLearn() {
        if isDemoMode {
            statusBanner = "Demo: Auto-Learn command sent"
            return
        }
        guard isConnected else {
            statusBanner = "Connect to controller first"
            return
        }
        sendRawPacket(FarDriverProtocol.autoLearnPacket(enable: true))
        statusBanner = "Auto-Learn active — twist throttle slightly until beep stops"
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
            statusBanner = "Eco Mode selected — tap Save Tune to write"
        case 1:
            config.maxLineCurrentA = hw.maxBatteryAmpsHardware * 0.90
            config.maxPhaseCurrentA = hw.maxPhaseAmpsHardware * 0.90
            config.throttleCurveMode = 1
            config.accSensitivity = 96
            config.fieldWeakeningEnabled = true
            config.fieldWeakeningLevel = 2
            statusBanner = "Sport Mode selected — tap Save Tune to write"
        default:
            config.maxLineCurrentA = hw.maxBatteryAmpsHardware
            config.maxPhaseCurrentA = hw.maxPhaseAmpsHardware
            config.boostLineCurrentA = hw.maxBatteryAmpsHardware * 1.12
            config.boostPhaseCurrentA = hw.maxPhaseAmpsHardware * 1.15
            config.throttleCurveMode = 2
            config.accSensitivity = 160
            config.fieldWeakeningEnabled = true
            config.fieldWeakeningLevel = 3
            statusBanner = "Race Mode selected — tap Save Tune to write"
        }
    }

    private func encodeConfigToRegisterMap(_ c: ControllerTuneConfig) -> [(addr: UInt8, val: UInt16)] {
        let effectiveCircumferenceM = c.wheelCircumferenceM * c.speedCalibrationFactor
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
            (0x0E, UInt16(max(5, min(60, c.reverseSpeedRatioPct)))),
            (0x10, UInt16(max(500, min(15000, c.maxRPM)))),

            (0x14, UInt16(c.fieldWeakeningEnabled ? c.fieldWeakeningLevel : 0)),
            (0x15, UInt16(max(500, min(12000, c.weakStartRPM)))),
            (0x16, UInt16(max(0, min(250, c.maxWeakCurrentA)))),

            (0x1E, UInt16(max(200, min(3000, c.throttleLowV * 1000.0)))),
            (0x1F, UInt16(max(2000, min(4900, c.throttleHighV * 1000.0)))),
            (0x20, UInt16(max(3500, min(5000, c.throttleFaultV * 1000.0)))),
            (0x21, UInt16(c.throttleCurveMode)),
            (0x22, UInt16(max(16, min(224, c.accSensitivity)))),

            (0x28, UInt16(c.eabsEnabled ? 1 : 0)),
            (0x29, UInt16(max(0, min(150, c.brakeRegenCurrentA)))),
            (0x2A, UInt16(max(0, min(100, c.releaseThrottleRegenA)))),
            (0x2B, UInt16(max(300, min(1400, c.maxRegenVoltageCutoffV * 10.0)))),

            (0x30, UInt16(max(300, min(1400, c.overVoltageLimitV * 10.0)))),
            (0x31, UInt16(max(200, min(1200, c.underVoltageCutoffV * 10.0)))),
            (0x32, UInt16(max(200, min(1200, c.softUnderVoltageV * 10.0)))),
            (0x34, UInt16(max(50, min(120, c.controllerTempLimitC)))),
            (0x35, UInt16(max(60, min(180, c.motorTempLimitC)))),
            (0x36, UInt16(c.motorTempSensorType)),

            (0x3C, UInt16(max(1, min(64, c.polePairs)))),
            (0x3D, UInt16(bitPattern: Int16(max(-180, min(180, c.hallAngleOffsetDeg))))),
            (0x3E, UInt16(c.hallSensorType)),
            (0x42, UInt16(max(1, min(500, c.startKP)))),
            (0x43, UInt16(max(1, min(200, c.startKI)))),
            (0x44, UInt16(max(1, min(500, c.midKP)))),
            (0x45, UInt16(max(1, min(200, c.midKI)))),
            (0x46, UInt16(max(1, min(500, c.maxKP)))),
            (0x47, UInt16(max(1, min(200, c.maxKI)))),
            (0x48, UInt16(max(1, min(200, c.motorAN)))),
            (0x49, UInt16(max(1, min(200, c.motorLM)))),

            (0x50, UInt16(max(500, min(3500, effectiveCircumferenceM * 1000.0)))),
            (0x52, UInt16(c.cruiseControlEnabled ? 1 : 0)),
            (0x53, UInt16(max(0, min(120, c.autoParkSeconds))))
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
            if FarDriverProtocol.verifyPacket(packet) {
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
        guard frameID < FarDriverProtocol.flashReadAddr.count else { return }
        let baseAddr = FarDriverProtocol.flashReadAddr[frameID]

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

            if let last = lastEnergySampleDate {
                let dtHours = now.timeIntervalSince(last) / 3600.0
                if dtHours > 0 && dtHours < 0.05 && telemetry.batteryCurrent > 0 {
                    telemetry.totalAmpHoursUsed += telemetry.batteryCurrent * dtHours
                    telemetry.totalWattHoursUsed += telemetry.powerWatts * dtHours
                }
            }
            lastEnergySampleDate = now

        case 0xE8:
            let throttleMV = Double(words[0])
            telemetry.throttleVoltage = throttleMV / 1000.0
            let span = max(0.2, config.throttleHighV - config.throttleLowV)
            let pct = ((telemetry.throttleVoltage - config.throttleLowV) / span) * 100.0
            telemetry.throttlePercent = Int(max(0, min(100, pct)))

            let mosTemp = Int(Int16(bitPattern: words[1]))
            if mosTemp > -40 && mosTemp < 200 { telemetry.controllerTempC = mosTemp }

            let motTemp = Int(Int16(bitPattern: words[2]))
            if motTemp > -40 && motTemp < 250 { telemetry.motorTempC = motTemp }

            let soc = Int(words[3] & 0xFF)
            if soc > 0 && soc <= 100 {
                telemetry.stateOfCharge = soc
            } else if telemetry.batteryVoltage > 20.0 {
                let minV = Double(config.batterySeriesCells) * 3.10
                let maxV = Double(config.batterySeriesCells) * 4.20
                let est = ((telemetry.batteryVoltage - minV) / max(1.0, maxV - minV)) * 100.0
                telemetry.stateOfCharge = Int(max(0, min(100, est)))
            }

        case 0xEE:
            let fwNum = words[0]
            if fwNum > 0 {
                telemetry.detectedFirmware = "H\(fwNum)"
            }
            runControllerAutoDetection(fwWord: fwNum)

        default:
            if !isWriting {
                syncUIWithReceivedRegisterBlock(baseAddr: baseAddr, words: words)
            }
        }

        telemetry.lastUpdate = now
    }

    private func runControllerAutoDetection(fwWord: UInt16) {
        guard !didAutoDetectController else { return }
        let lineA = Double(rawRegisters[0x02] ?? 85)
        let phaseA = Double(rawRegisters[0x03] ?? 260)
        let detected = ControllerHardwareProfile.autoDetect(
            bleName: connectedDeviceName,
            voltage: telemetry.batteryVoltage,
            lineAmps: lineA,
            phaseAmps: phaseA,
            firmwareWord: fwWord
        )
        selectedProfile = detected
        didAutoDetectController = true
        telemetry.detectedModel = detected.modelCode
        telemetry.autoDetectedBadge = "Auto-Detected: \(detected.modelCode)"
        statusBanner = "Auto-detected \(detected.displayName)"
    }

    private func syncUIWithReceivedRegisterBlock(baseAddr: UInt8, words: [UInt16]) {
        for (i, word) in words.enumerated() {
            let addr = baseAddr &+ UInt8(i)
            switch addr {
            case 0x02 where word >= 10 && word <= 600: config.maxLineCurrentA = Double(word)
            case 0x03 where word >= 20 && word <= 1200: config.maxPhaseCurrentA = Double(word)
            case 0x08 where word >= 10 && word <= 120: config.lowSpeedRatioPct = Double(word)
            case 0x0A where word >= 10 && word <= 120: config.midSpeedRatioPct = Double(word)
            case 0x0C where word >= 10 && word <= 130: config.highSpeedRatioPct = Double(word)
            case 0x10 where word >= 500 && word <= 15000: config.maxRPM = Double(word)
            case 0x1E where word >= 200 && word <= 3000: config.throttleLowV = Double(word) / 1000.0
            case 0x1F where word >= 2000 && word <= 4900: config.throttleHighV = Double(word) / 1000.0
            case 0x22 where word >= 16 && word <= 224: config.accSensitivity = Double(word)
            case 0x29 where word <= 150: config.brakeRegenCurrentA = Double(word)
            case 0x30 where word >= 300 && word <= 1400: config.overVoltageLimitV = Double(word) / 10.0
            case 0x31 where word >= 200 && word <= 1200: config.underVoltageCutoffV = Double(word) / 10.0
            case 0x3C where word >= 1 && word <= 64: config.polePairs = Int(word)
            case 0x50 where word >= 500 && word <= 3500:
                config.wheelCircumferenceM = (Double(word) / 1000.0) / max(0.5, config.speedCalibrationFactor)
            default: break
            }
        }
    }

    func startDemoMode() {
        disconnect()
        isDemoMode = true
        isConnected = true
        isHandshaked = true
        didAutoDetectController = true
        connectedDeviceName = "WN72V85A_17_2KH90 [Demo]"
        telemetry.detectedModel = selectedProfile.modelCode
        telemetry.detectedFirmware = selectedProfile.firmwareTag
        telemetry.autoDetectedBadge = "Auto-Detected: \(selectedProfile.modelCode)"
        telemetry.restingVoltage = selectedProfile.nominalVoltage + 10.2
        statusBanner = "Demo Mode Active — Auto-Detected \(selectedProfile.modelCode)"

        var phase: Double = 0
        demoSimulationTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            phase += 0.06
            let wave = (sin(phase) + 1.0) / 2.0

            self.telemetry.batteryVoltage = (self.selectedProfile.nominalVoltage + 10.2 - (wave * 3.1)) + self.config.voltageOffsetV
            self.telemetry.throttlePercent = Int(wave * 100)
            self.telemetry.throttleVoltage = self.config.throttleLowV + wave * (self.config.throttleHighV - self.config.throttleLowV)
            self.telemetry.batteryCurrent = wave * self.config.maxLineCurrentA
            self.telemetry.phaseCurrent = wave * self.config.maxPhaseCurrentA
            self.telemetry.powerWatts = self.telemetry.batteryVoltage * self.telemetry.batteryCurrent
            self.telemetry.peakPowerWatts = max(self.telemetry.peakPowerWatts, self.telemetry.powerWatts)
            self.telemetry.rpm = Int(wave * self.config.maxRPM * 0.72)

            let wheelRPM = Double(self.telemetry.rpm) / max(0.1, self.config.gearRatio)
            let effectiveCirc = self.config.wheelCircumferenceM * self.config.speedCalibrationFactor
            self.telemetry.speedKmh = (wheelRPM * effectiveCirc * 60.0) / 1000.0
            self.telemetry.speedMph = self.telemetry.speedKmh * 0.621371
            self.telemetry.controllerTempC = 32 + Int(wave * 18)
            self.telemetry.motorTempC = 38 + Int(wave * 26)
            self.telemetry.stateOfCharge = 89
            self.telemetry.gearMode = 3
            self.telemetry.dnrState = "D"
            self.telemetry.packetsReceived += 1
            self.telemetry.lastUpdate = Date()
        }
    }

    func stopDemoMode() {
        demoSimulationTimer?.invalidate()
        demoSimulationTimer = nil
        if isDemoMode {
            isDemoMode = false
            isConnected = false
            isHandshaked = false
            connectedDeviceName = "Not Connected"
        }
    }
}

// MARK: - CoreBluetooth Delegates
extension FarDriverBLEManager: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        isBluetoothPoweredOn = (central.state == .poweredOn)
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let check = isFarDriverController(peripheral: peripheral, advertisementData: advertisementData)
        guard check.isMatch else { return }

        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "FarDriver Controller"
        if !discoveredControllers.contains(where: { $0.id == peripheral.identifier }) {
            discoveredControllers.append(
                DiscoveredController(
                    id: peripheral.identifier,
                    peripheral: peripheral,
                    name: name,
                    rssi: RSSI.intValue,
                    detectedHint: check.hint
                )
            )
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        isConnected = true
        connectedDeviceName = peripheral.name ?? "FarDriver Controller"
        statusBanner = "Connected — Initializing telemetry..."
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        keepAliveTimer?.invalidate()
        isConnected = false
        isHandshaked = false
        didAutoDetectController = false
        connectedDeviceName = "Not Connected"
        statusBanner = "Controller Disconnected"
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let characteristics = service.characteristics else { return }
        for char in characteristics {
            if char.properties.contains(.notify) || char.properties.contains(.indicate) {
                rxCharacteristic = char
                peripheral.setNotifyValue(true, for: char)
            }
            if char.properties.contains(.writeWithoutResponse) || char.properties.contains(.write) {
                if txCharacteristic == nil || char.uuid.uuidString.contains("FFE") || char.uuid.uuidString.contains("FFF") {
                    txCharacteristic = char
                }
            }
        }
        if txCharacteristic != nil && rxCharacteristic != nil {
            startHandshakeAndKeepAlive()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value, !data.isEmpty else { return }
        processIncomingData(data)
    }
}

// MARK: - Simplified 4-Tab Root View
struct MainTunerRootView: View {
    @EnvironmentObject var ble: FarDriverBLEManager

    var body: some View {
        TabView {
            RideDashboardView()
                .tabItem { Label("Ride", systemImage: "speedometer") }

            SimpleTuningView()
                .tabItem { Label("Tune", systemImage: "slider.horizontal.3") }

            BatteryAndBMSView()
                .tabItem { Label("Battery", systemImage: "battery.100percent.bolt") }

            CalibrationView()
                .tabItem { Label("Calibrate", systemImage: "scope") }
        }
        .accentColor(.cyan)
    }
}

// MARK: - Tab 1: Simple Ride Dashboard & One-Tap Controller Connect
struct RideDashboardView: View {
    @EnvironmentObject var ble: FarDriverBLEManager
    @State private var useMph = true
    @State private var showConnectSheet = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    Button {
                        if ble.isConnected {
                            ble.disconnect()
                        } else {
                            ble.startScan()
                            showConnectSheet = true
                        }
                    } label: {
                        HStack {
                            Circle()
                                .fill(ble.isConnected ? Color.green : Color.orange)
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ble.isConnected ? ble.connectedDeviceName : "Tap to Connect Controller")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.primary)
                                Text(ble.didAutoDetectController ? ble.telemetry.autoDetectedBadge : ble.statusBanner)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(ble.isConnected ? "Disconnect" : "Connect")
                                .font(.caption.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(ble.isConnected ? Color.red.opacity(0.2) : Color.cyan.opacity(0.2))
                                .foregroundColor(ble.isConnected ? .red : .cyan)
                                .cornerRadius(8)
                        }
                        .padding()
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(14)
                    }

                    VStack(spacing: 10) {
                        HStack {
                            BadgePill(text: ble.telemetry.dnrState, color: .cyan)
                            BadgePill(text: "GEAR \(ble.telemetry.gearMode)", color: .purple)
                            if ble.telemetry.brakeActive { BadgePill(text: "BRAKE", color: .red) }
                            if ble.telemetry.regenActive { BadgePill(text: "REGEN", color: .green) }
                            Spacer()
                            Button(useMph ? "MPH" : "KM/H") { useMph.toggle() }
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.12))
                                .cornerRadius(8)
                        }

                        Text(String(format: "%.1f", useMph ? ble.telemetry.speedMph : ble.telemetry.speedKmh))
                            .font(.system(size: 72, weight: .heavy, design: .rounded))

                        Text("\(ble.telemetry.rpm) RPM  •  \(Int(ble.telemetry.powerWatts)) W")
                            .font(.headline.monospacedDigit())
                            .foregroundColor(.cyan)

                        VStack(spacing: 4) {
                            HStack {
                                Text("Throttle")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text("\(ble.telemetry.throttlePercent)% (\(String(format: "%.2fV", ble.telemetry.throttleVoltage)))")
                                    .font(.caption.monospacedDigit())
                            }
                            ProgressView(value: Double(ble.telemetry.throttlePercent), total: 100.0)
                                .tint(.cyan)
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(18)

                    HStack(spacing: 10) {
                        QuickModeButton(title: "Eco", subtitle: "60% Power", color: .green) { ble.applyQuickRideMode(0) }
                        QuickModeButton(title: "Sport", subtitle: "90% Power", color: .cyan) { ble.applyQuickRideMode(1) }
                        QuickModeButton(title: "Race", subtitle: "100% + Boost", color: .orange) { ble.applyQuickRideMode(2) }
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        SimpleGaugeCard(title: "Battery", value: String(format: "%.1f V", ble.telemetry.batteryVoltage), detail: "\(ble.telemetry.stateOfCharge)% Charge", color: .green)
                        SimpleGaugeCard(title: "Line / Phase", value: "\(Int(ble.telemetry.batteryCurrent))A / \(Int(ble.telemetry.phaseCurrent))A", detail: "Peak \(Int(ble.telemetry.peakPowerWatts))W", color: .cyan)
                        SimpleGaugeCard(title: "Controller Temp", value: "\(ble.telemetry.controllerTempC) °C", detail: "Limit \(Int(ble.config.controllerTempLimitC))°C", color: ble.telemetry.controllerTempC > 75 ? .red : .blue)
                        SimpleGaugeCard(title: "Motor Temp", value: "\(ble.telemetry.motorTempC) °C", detail: ble.telemetry.faultDescription, color: ble.telemetry.faultCode == 0 ? .mint : .red)
                    }
                }
                .padding()
            }
            .navigationTitle("BRZ Tuner")
            .sheet(isPresented: $showConnectSheet) {
                ControllerScannerSheet(isPresented: $showConnectSheet)
            }
        }
    }
}

struct ControllerScannerSheet: View {
    @EnvironmentObject var ble: FarDriverBLEManager
    @Binding var isPresented: Bool

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Detected FarDriver Controllers")) {
                    if ble.discoveredControllers.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(ble.isScanning ? "Scanning for FarDriver BLE dongles..." : "No controllers found nearby.")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else {
                        ForEach(ble.discoveredControllers) { ctrl in
                            Button {
                                ble.connect(to: ctrl)
                                isPresented = false
                            } label: {
                                HStack {
                                    Image(systemName: "bolt.shield.fill")
                                        .font(.title2)
                                        .foregroundColor(.cyan)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(ctrl.name)
                                            .font(.headline)
                                        Text("\(ctrl.detectedHint) • Signal \(ctrl.rssi) dBm")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Text("Connect")
                                        .font(.subheadline.bold())
                                        .foregroundColor(.cyan)
                                }
                            }
                        }
                    }
                }

                Section {
                    Button {
                        ble.startScan()
                    } label: {
                        Label("Scan Again", systemImage: "arrow.clockwise")
                    }

                    Button {
                        ble.startDemoMode()
                        isPresented = false
                    } label: {
                        Label("Launch Bench Simulator (No Bike Needed)", systemImage: "waveform.path.ecg")
                            .foregroundColor(.cyan)
                    }
                }
            }
            .navigationTitle("Select Controller")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        ble.stopScan()
                        isPresented = false
                    }
                }
            }
        }
    }
}

// MARK: - Tab 2: Clean Parameter Tuning
struct SimpleTuningView: View {
    @EnvironmentObject var ble: FarDriverBLEManager

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                VStack(spacing: 6) {
                    Button {
                        ble.writeAllParametersToController()
                    } label: {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                            Text(ble.isWriting ? "Saving to Flash..." : "Save Tune to Controller")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.cyan)
                    .disabled(ble.isWriting)

                    if ble.isWriting {
                        ProgressView(value: ble.writeProgress)
                            .tint(.cyan)
                    }
                    Text(ble.statusBanner)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding()
                .background(Color(.secondarySystemBackground))

                Form {
                    Section(header: Text("Controller Hardware (Auto-Detected)")) {
                        Picker("Model", selection: $ble.selectedProfile) {
                            ForEach(ControllerHardwareProfile.presets) { profile in
                                Text(profile.displayName).tag(profile)
                            }
                        }
                        .onChange(of: ble.selectedProfile) { newProfile in
                            ble.applyHardwareProfileDefaults(newProfile, markAutoDetected: false)
                        }
                    }

                    Section(header: Text("Power & Acceleration")) {
                        SimpleSlider(title: "Battery Line Current", value: $ble.config.maxLineCurrentA, range: 15...450, step: 1, unit: "A")
                        SimpleSlider(title: "Motor Phase Current", value: $ble.config.maxPhaseCurrentA, range: 30...1000, step: 5, unit: "A")
                        SimpleSlider(title: "Boost Line Current", value: $ble.config.boostLineCurrentA, range: 15...500, step: 1, unit: "A")
                        SimpleSlider(title: "Boost Phase Current", value: $ble.config.boostPhaseCurrentA, range: 30...1100, step: 5, unit: "A")
                        Picker("Throttle Feel", selection: $ble.config.throttleCurveMode) {
                            Text("Eco (Smooth)").tag(0)
                            Text("Linear").tag(1)
                            Text("Sport (Punchy)").tag(2)
                        }
                        SimpleSlider(title: "Launch Response", value: $ble.config.accSensitivity, range: 16...224, step: 4, unit: "")
                    }

                    Section(header: Text("Speed Gears & Field Weakening")) {
                        SimpleSlider(title: "Gear 1 Speed", value: $ble.config.lowSpeedRatioPct, range: 15...100, step: 1, unit: "%")
                        SimpleSlider(title: "Gear 2 Speed", value: $ble.config.midSpeedRatioPct, range: 20...105, step: 1, unit: "%")
                        SimpleSlider(title: "Gear 3 Speed", value: $ble.config.highSpeedRatioPct, range: 50...125, step: 1, unit: "%")
                        SimpleSlider(title: "Max Motor RPM", value: $ble.config.maxRPM, range: 1500...12000, step: 100, unit: "RPM")
                        Toggle("Field Weakening (Top Speed)", isOn: $ble.config.fieldWeakeningEnabled)
                        if ble.config.fieldWeakeningEnabled {
                            SimpleSlider(title: "Weakening Current", value: $ble.config.maxWeakCurrentA, range: 5...180, step: 5, unit: "A")
                        }
                    }

                    Section(header: Text("Regenerative Braking")) {
                        Toggle("Electronic Brake Regen", isOn: $ble.config.eabsEnabled)
                        if ble.config.eabsEnabled {
                            SimpleSlider(title: "Brake Lever Regen", value: $ble.config.brakeRegenCurrentA, range: 0...120, step: 1, unit: "A")
                            SimpleSlider(title: "Coasting Drag Regen", value: $ble.config.releaseThrottleRegenA, range: 0...60, step: 1, unit: "A")
                        }
                    }

                    Section(header: Text("Advanced Motor PID")) {
                        SimpleSlider(title: "Start KP", value: $ble.config.startKP, range: 5...250, step: 1, unit: "")
                        SimpleSlider(title: "Mid KP", value: $ble.config.midKP, range: 5...300, step: 1, unit: "")
                        SimpleSlider(title: "Max KP", value: $ble.config.maxKP, range: 5...350, step: 1, unit: "")
                    }
                }
            }
            .navigationTitle("Tune Controller")
        }
    }
}

// MARK: - Tab 3: Battery Health & BMS Monitor
struct BatteryAndBMSView: View {
    @EnvironmentObject var ble: FarDriverBLEManager

    private var avgCellVoltage: Double {
        let cells = Double(max(1, ble.config.batterySeriesCells))
        guard ble.telemetry.batteryVoltage > 10.0 else { return 0.0 }
        return ble.telemetry.batteryVoltage / cells
    }

    private var estimatedHealthPercent: Int {
        let cycleDegradation = Double(ble.config.batteryCycleCount) * 0.025
        let sagPenalty = ble.telemetry.voltageSag > 5.5 ? (ble.telemetry.voltageSag - 5.5) * 1.5 : 0.0
        let health = 100.0 - cycleDegradation - sagPenalty
        return Int(max(50, min(100, health)))
    }

    private var estimatedRemainingRangeMiles: Double {
        let remainingFraction = Double(ble.telemetry.stateOfCharge) / 100.0
        let totalPackWh = Double(ble.config.batterySeriesCells) * 3.6 * ble.config.batteryCapacityAh
        let usableWh = totalPackWh * remainingFraction * (Double(estimatedHealthPercent) / 100.0)
        return max(0.0, usableWh / 32.0)
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    VStack(spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("PACK VOLTAGE")
                                    .font(.caption.bold())
                                    .foregroundColor(.secondary)
                                Text(String(format: "%.2f V", ble.telemetry.batteryVoltage))
                                    .font(.system(size: 38, weight: .heavy, design: .rounded))
                                    .foregroundColor(.green)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text("\(ble.telemetry.stateOfCharge)% SOC")
                                    .font(.title2.bold())
                                    .foregroundColor(.cyan)
                                Text("~\(String(format: "%.1f", estimatedRemainingRangeMiles)) mi left")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                        }

                        ProgressView(value: Double(ble.telemetry.stateOfCharge), total: 100.0)
                            .tint(ble.telemetry.stateOfCharge > 25 ? .green : .red)

                        HStack {
                            Label(ble.telemetry.bmsStatusText, systemImage: "shield.checkered")
                                .font(.caption.bold())
                                .foregroundColor(.cyan)
                            Spacer()
                            Text("\(ble.config.batterySeriesCells)S Li-Ion")
                                .font(.caption.bold())
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section(header: Text("Battery Health & Cell Balance")) {
                    HStack {
                        Text("Estimated Pack Health (SOH)")
                        Spacer()
                        Text("\(estimatedHealthPercent)%")
                            .bold()
                            .foregroundColor(estimatedHealthPercent >= 85 ? .green : .orange)
                    }
                    HStack {
                        Text("Avg Cell Voltage (\(ble.config.batterySeriesCells)S)")
                        Spacer()
                        Text(String(format: "%.3f V / cell", avgCellVoltage))
                            .monospacedDigit()
                            .foregroundColor(.cyan)
                    }
                    HStack {
                        Text("Live Voltage Sag (Under Load)")
                        Spacer()
                        Text(String(format: "%.2f V", ble.telemetry.voltageSag))
                            .monospacedDigit()
                            .foregroundColor(ble.telemetry.voltageSag > 4.5 ? .orange : .primary)
                    }
                    HStack {
                        Text("Lowest Pack Voltage Seen")
                        Spacer()
                        Text(ble.telemetry.minObservedVoltage < 500 ? String(format: "%.1f V", ble.telemetry.minObservedVoltage) : "--")
                            .monospacedDigit()
                    }
                    HStack {
                        Text("Session Energy Used")
                        Spacer()
                        Text(String(format: "%.2f Ah  •  %.0f Wh", ble.telemetry.totalAmpHoursUsed, ble.telemetry.totalWattHoursUsed))
                            .monospacedDigit()
                    }
                }

                Section(header: Text("Pack Specs & BMS Cutoffs (Synced to Controller)")) {
                    Stepper("Series Cell Count: \(ble.config.batterySeriesCells)S (\(Int(Double(ble.config.batterySeriesCells) * 3.6))V)", value: $ble.config.batterySeriesCells, in: 13...30)
                    SimpleSlider(title: "Pack Capacity", value: $ble.config.batteryCapacityAh, range: 15...100, step: 1, unit: "Ah")
                    Stepper("Logged Charge Cycles: \(ble.config.batteryCycleCount)", value: $ble.config.batteryCycleCount, in: 0...1500, step: 5)

                    SimpleSlider(title: "BMS Over-Voltage Cutoff", value: $ble.config.overVoltageLimitV, range: 50...125, step: 0.5, unit: "V", format: "%.1f")
                    SimpleSlider(title: "Soft Low-Volt Rollback", value: $ble.config.softUnderVoltageV, range: 38...105, step: 0.5, unit: "V", format: "%.1f")
                    SimpleSlider(title: "Hard Low-Volt Cutoff", value: $ble.config.underVoltageCutoffV, range: 35...100, step: 0.5, unit: "V", format: "%.1f")
                    SimpleSlider(title: "Max Regen Charge Voltage", value: $ble.config.maxRegenVoltageCutoffV, range: 50...120, step: 0.5, unit: "V", format: "%.1f")
                }
            }
            .navigationTitle("Battery & BMS")
        }
    }
}

// MARK: - Tab 4: Calibration Studio (Speed, Throttle, Voltage, Motor)
struct CalibrationView: View {
    @EnvironmentObject var ble: FarDriverBLEManager
    @State private var displayedSpeedInput: String = "30.0"
    @State private var actualGpsSpeedInput: String = "28.5"

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("1. Speedometer & Tire Calibration"),
                        footer: Text("Compare your dash speed against a phone GPS app at steady speed, then tap Apply GPS Correction to sync the exact wheel circumference to Register 0x50.")) {
                    SimpleSlider(
                        title: "Tire Circumference",
                        value: $ble.config.wheelCircumferenceM,
                        range: 0.80...2.60,
                        step: 0.01,
                        unit: "m",
                        format: "%.2f"
                    )
                    SimpleSlider(
                        title: "Speed Trim Multiplier",
                        value: $ble.config.speedCalibrationFactor,
                        range: 0.80...1.20,
                        step: 0.01,
                        unit: "x",
                        format: "%.2f"
                    )
                    SimpleSlider(
                        title: "Drivetrain Gear Ratio",
                        value: $ble.config.gearRatio,
                        range: 1.0...12.0,
                        step: 0.1,
                        unit: ":1",
                        format: "%.1f"
                    )

                    HStack {
                        Text("Dash Speed")
                        Spacer()
                        TextField("30.0", text: $displayedSpeedInput)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }
                    HStack {
                        Text("Actual GPS Speed")
                        Spacer()
                        TextField("28.5", text: $actualGpsSpeedInput)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }

                    Button {
                        if let dash = Double(displayedSpeedInput), let gps = Double(actualGpsSpeedInput), dash > 1.0, gps > 1.0 {
                            let ratio = gps / dash
                            ble.config.speedCalibrationFactor = max(0.80, min(1.20, ble.config.speedCalibrationFactor * ratio))
                            let regVal = UInt16(ble.config.wheelCircumferenceM * ble.config.speedCalibrationFactor * 1000.0)
                            ble.writeSingleCalibrationRegister(address: 0x50, value: regVal, message: "Speed calibrated (\(String(format: "%.2fx", ble.config.speedCalibrationFactor))) & saved!")
                        }
                    } label: {
                        Label("Apply GPS Speed Correction & Save", systemImage: "speedometer")
                            .foregroundColor(.cyan)
                    }
                }

                Section(header: Text("2. Live Throttle Calibration"),
                        footer: Text("Release the throttle completely and tap Capture Idle (+0.15V deadzone added automatically). Then hold full twist and tap Capture Full.")) {
                    HStack {
                        Text("Live Throttle Sensor")
                        Spacer()
                        Text(String(format: "%.2f V (%d%%)", ble.telemetry.throttleVoltage, ble.telemetry.throttlePercent))
                            .bold()
                            .monospacedDigit()
                            .foregroundColor(.cyan)
                    }

                    SimpleSlider(title: "Idle Start Voltage", value: $ble.config.throttleLowV, range: 0.50...2.20, step: 0.05, unit: "V", format: "%.2f")
                    SimpleSlider(title: "Full Twist Voltage", value: $ble.config.throttleHighV, range: 2.80...4.60, step: 0.05, unit: "V", format: "%.2f")

                    HStack {
                        Button("Capture Idle") {
                            let liveV = ble.telemetry.throttleVoltage > 0.3 ? ble.telemetry.throttleVoltage : 0.95
                            ble.config.throttleLowV = min(2.20, liveV + 0.15)
                            ble.writeSingleCalibrationRegister(address: 0x1E, value: UInt16(ble.config.throttleLowV * 1000), message: "Throttle Idle calibrated to \(String(format: "%.2fV", ble.config.throttleLowV))")
                        }
                        .buttonStyle(.bordered)

                        Spacer()

                        Button("Capture Full") {
                            let liveV = ble.telemetry.throttleVoltage > 2.5 ? ble.telemetry.throttleVoltage : 4.15
                            ble.config.throttleHighV = max(2.80, liveV - 0.10)
                            ble.writeSingleCalibrationRegister(address: 0x1F, value: UInt16(ble.config.throttleHighV * 1000), message: "Throttle Full calibrated to \(String(format: "%.2fV", ble.config.throttleHighV))")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.cyan)
                    }
                }

                Section(header: Text("3. Voltmeter Offset Trim")) {
                    HStack {
                        Text("Calibrated Pack Voltage")
                        Spacer()
                        Text(String(format: "%.2f V", ble.telemetry.batteryVoltage))
                            .bold()
                            .foregroundColor(.green)
                    }
                    SimpleSlider(title: "Voltmeter Offset", value: $ble.config.voltageOffsetV, range: -2.5...2.5, step: 0.05, unit: "V", format: "%+.2f")
                }

                Section(header: Text("4. Motor Geometry & Hall Auto-Learn")) {
                    Stepper("Motor Pole Pairs: \(ble.config.polePairs)", value: $ble.config.polePairs, in: 1...48)
                    SimpleSlider(title: "Hall Angle Offset", value: $ble.config.hallAngleOffsetDeg, range: -180...180, step: 1, unit: "°")

                    Button(role: .destructive) {
                        ble.triggerMotorAutoLearn()
                    } label: {
                        Label("Run Motor Hall Auto-Learn (Lift Rear Wheel)", systemImage: "gearshape.2.fill")
                    }
                }
            }
            .navigationTitle("Calibration")
        }
    }
}

// MARK: - Reusable Clean UI Helpers
struct BadgePill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.bold())
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.22))
            .foregroundColor(color)
            .cornerRadius(6)
    }
}

struct QuickModeButton: View {
    let title: String
    let subtitle: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(title)
                    .font(.subheadline.bold())
                    .foregroundColor(color)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemBackground))
            .cornerRadius(12)
        }
    }
}

struct SimpleGaugeCard: View {
    let title: String
    let value: String
    let detail: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .foregroundColor(color)
            Text(detail)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(14)
    }
}

struct SimpleSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    var format: String = "%.0f"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(String(format: format, value)) \(unit)")
                    .bold()
                    .monospacedDigit()
                    .foregroundColor(.cyan)
            }
            Slider(value: $value, in: range, step: step)
                .tint(.cyan)
        }
    }
}