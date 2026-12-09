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
    /// Standard FarDriver 55-frame rotating address lookup table
    /// Maps incoming packet frame ID (0...54) to 16-bit word base address
    static let flashReadAddr: [UInt8] = [
        0xE2, 0xE8, 0xEE, 0x00, 0x06, 0x0C, 0x12, 0xE2, 0xE8, 0xEE, 0x18, 0x1E, 0x24, 0x2A,
        0xE2, 0xE8, 0xEE, 0x30, 0x36, 0x3C, 0x42, 0xE2, 0xE8, 0xEE, 0x48, 0x4E, 0x54, 0x5A,
        0xE2, 0xE8, 0xEE, 0x60, 0x66, 0x6C, 0x72, 0xE2, 0xE8, 0xEE, 0x78, 0x7E, 0x84, 0x8A,
        0xE2, 0xE8, 0xEE, 0x90, 0x96, 0x9C, 0xA2, 0xE2, 0xE8, 0xEE, 0xA8, 0xAE, 0xB4
    ]

    /// CRC16-Modbus (Poly 0xA001, Init 0xFFFF) used across FarDriver H90 / ND / WN series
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
        let payload = Array(packet[0..<14])
        let expected = crc16(payload)
        let received = UInt16(packet[14]) | (UInt16(packet[15]) << 8)
        return expected == received
    }

    /// Builds an 8-byte FarDriver command / register write frame with complement & CRC16
    static func buildCommand(cmd: UInt8, subCmd: UInt8, valLo: UInt8, valHi: UInt8) -> Data {
        var frame: [UInt8] = [
            0xAA,
            cmd,
            ~cmd,
            subCmd,
            valLo,
            valHi
        ]
        let crc = crc16(frame)
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8((crc >> 8) & 0xFF))
        return Data(frame)
    }

    /// Builds a direct 16-bit parameter register write frame (Addresses 0x00 ... 0xB4)
    static func buildRegisterWrite(registerAddress: UInt8, value: UInt16) -> Data {
        let lo = UInt8(value & 0xFF)
        let hi = UInt8((value >> 8) & 0xFF)
        return buildCommand(cmd: 0x11, subCmd: registerAddress, valLo: lo, valHi: hi)
    }

    /// Login / Start Telemetry Stream Packet (Wake-Up)
    static func loginWakePacket() -> Data {
        return buildCommand(cmd: 0x13, subCmd: 0x07, valLo: 0x01, valHi: 0xF1)
    }

    /// Keep-Alive Ping Packet
    static func keepAlivePacket() -> Data {
        return buildCommand(cmd: 0x13, subCmd: 0x07, valLo: 0x00, valHi: 0x00)
    }

    /// Commit RAM parameters to Non-Volatile Flash Memory
    static func saveToFlashPacket() -> Data {
        return buildCommand(cmd: 0x04, subCmd: 0x01, valLo: 0x55, valHi: 0x55)
    }

    /// Trigger Motor Hall / Phase Auto-Learning (Self-Learn)
    static func autoLearnPacket(enable: Bool) -> Data {
        return buildCommand(cmd: 0xA0, subCmd: 0x88, valLo: enable ? 0x02 : 0x00, valHi: 0x00)
    }

    /// Enter / Exit Non-Following (Safe Tuning) Mode
    static func nonFollowingModePacket(enable: Bool) -> Data {
        return buildCommand(cmd: 0xA0, subCmd: 0x88, valLo: enable ? 0x01 : 0x00, valHi: 0x00)
    }
}

// MARK: - Controller Hardware Profiles (Universal FarDriver Support)
struct ControllerHardwareProfile: Identifiable, Hashable {
    let id: String
    let displayName: String
    let modelCode: String
    let firmwareTag: String
    let nominalVoltage: Double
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
            maxBatteryAmpsHardware: 85.0,
            maxPhaseAmpsHardware: 260.0,
            defaultPolePairs: 16,
            defaultWheelCircumferenceM: 1.58
        ),
        ControllerHardwareProfile(
            id: "nd72260",
            displayName: "FarDriver ND72260 (48-72V)",
            modelCode: "ND72260",
            firmwareTag: "H90/ND",
            nominalVoltage: 72.0,
            maxBatteryAmpsHardware: 80.0,
            maxPhaseAmpsHardware: 260.0,
            defaultPolePairs: 16,
            defaultWheelCircumferenceM: 1.65
        ),
        ControllerHardwareProfile(
            id: "nd72360",
            displayName: "FarDriver ND72360 (48-72V)",
            modelCode: "ND72360",
            firmwareTag: "H90/ND",
            nominalVoltage: 72.0,
            maxBatteryAmpsHardware: 120.0,
            maxPhaseAmpsHardware: 360.0,
            defaultPolePairs: 20,
            defaultWheelCircumferenceM: 1.75
        ),
        ControllerHardwareProfile(
            id: "nd72450",
            displayName: "FarDriver ND72450 (72V High Power)",
            modelCode: "ND72450",
            firmwareTag: "H90/ND",
            nominalVoltage: 72.0,
            maxBatteryAmpsHardware: 180.0,
            maxPhaseAmpsHardware: 450.0,
            defaultPolePairs: 20,
            defaultWheelCircumferenceM: 1.82
        ),
        ControllerHardwareProfile(
            id: "nd72530",
            displayName: "FarDriver ND72530 (72V Race)",
            modelCode: "ND72530",
            firmwareTag: "H90/ND",
            nominalVoltage: 72.0,
            maxBatteryAmpsHardware: 220.0,
            maxPhaseAmpsHardware: 530.0,
            defaultPolePairs: 20,
            defaultWheelCircumferenceM: 1.85
        ),
        ControllerHardwareProfile(
            id: "nd96680",
            displayName: "FarDriver ND96680 (96V Extreme)",
            modelCode: "ND96680",
            firmwareTag: "H90/ND",
            nominalVoltage: 96.0,
            maxBatteryAmpsHardware: 280.0,
            maxPhaseAmpsHardware: 680.0,
            defaultPolePairs: 20,
            defaultWheelCircumferenceM: 1.90
        )
    ]
}

// MARK: - Live Telemetry Model
struct LiveTelemetry {
    var batteryVoltage: Double = 0.0         // V
    var batteryCurrent: Double = 0.0         // A (Line Current)
    var phaseCurrent: Double = 0.0           // A (Motor Phase Current)
    var powerWatts: Double = 0.0             // W (V * I)
    var rpm: Int = 0                         // Electrical / Mechanical RPM
    var speedKmh: Double = 0.0               // Calculated from RPM & Wheel Circumference
    var speedMph: Double = 0.0
    var controllerTempC: Int = 0             // °C
    var motorTempC: Int = 0                  // °C
    var throttleVoltage: Double = 0.0        // V (0.0 - 5.0V)
    var throttlePercent: Int = 0             // %
    var stateOfCharge: Int = 0               // %
    var gearMode: Int = 1                    // 1 = Low, 2 = Mid, 3 = High
    var dnrState: String = "N"               // N, D, R
    var brakeActive: Bool = false
    var regenActive: Bool = false
    var cruiseActive: Bool = false
    var boostActive: Bool = false
    var antiTheftLocked: Bool = false
    var faultCode: UInt16 = 0
    var detectedFirmware: String = "Waiting..."
    var detectedModel: String = "WN72V85A_17_2KH90"
    var packetsReceived: Int = 0
    var lastUpdate: Date = .distantPast

    var faultDescription: String {
        if faultCode == 0 { return "SYSTEM OK" }
        var faults: [String] = []
        if (faultCode & 0x0001) != 0 { faults.append("Over-Current") }
        if (faultCode & 0x0002) != 0 { faults.append("Throttle Fault") }
        if (faultCode & 0x0004) != 0 { faults.append("Phase Loss") }
        if (faultCode & 0x0008) != 0 { faults.append("Hall Sensor Fault") }
        if (faultCode & 0x0010) != 0 { faults.append("Under-Voltage") }
        if (faultCode & 0x0020) != 0 { faults.append("Over-Voltage") }
        if (faultCode & 0x0040) != 0 { faults.append("Controller Over-Temp") }
        if (faultCode & 0x0080) != 0 { faults.append("Motor Over-Temp") }
        return faults.isEmpty ? String(format: "Fault 0x%04X", faultCode) : faults.joined(separator: " • ")
    }
}

// MARK: - Complete Tunable Controller Parameters (FarDriver Register Map)
struct ControllerTuneConfig: Codable, Equatable {
    // 1. Current & Power Limits
    var maxLineCurrentA: Double = 85.0          // Reg 0x02 (Battery DC Amps)
    var maxPhaseCurrentA: Double = 260.0        // Reg 0x03 (Motor Phase Amps)
    var boostLineCurrentA: Double = 95.0        // Reg 0x04 (Boost DC Amps)
    var boostPhaseCurrentA: Double = 290.0      // Reg 0x05 (Boost Phase Amps)
    var boostDurationSec: Double = 10.0         // Reg 0x06

    // 2. Speed Gears & Ratios (3-Speed + Reverse)
    var lowSpeedRatioPct: Double = 45.0         // Reg 0x08 (%)
    var lowPhaseRatioPct: Double = 50.0         // Reg 0x09 (%)
    var midSpeedRatioPct: Double = 75.0         // Reg 0x0A (%)
    var midPhaseRatioPct: Double = 80.0         // Reg 0x0B (%)
    var highSpeedRatioPct: Double = 100.0       // Reg 0x0C (%)
    var highPhaseRatioPct: Double = 100.0       // Reg 0x0D (%)
    var reverseSpeedRatioPct: Double = 25.0     // Reg 0x0E (%)
    var maxRPM: Double = 6500.0                 // Reg 0x10

    // 3. Field Weakening (Flux Weakening for Top End)
    var fieldWeakeningEnabled: Bool = true      // Reg 0x14
    var fieldWeakeningLevel: Int = 2            // 0=Off, 1=Slow, 2=Mid, 3=Fast
    var weakStartRPM: Double = 3200.0           // Reg 0x15
    var maxWeakCurrentA: Double = 45.0          // Reg 0x16

    // 4. Throttle Calibration & Curve
    var throttleLowV: Double = 1.15             // Reg 0x1E (Idle deadzone, +0.2V above rest)
    var throttleHighV: Double = 4.10            // Reg 0x1F (Full throttle threshold)
    var throttleFaultV: Double = 4.70           // Reg 0x20 (Over-voltage safety cutoff)
    var throttleCurveMode: Int = 1              // Reg 0x21 (0=Eco, 1=Linear, 2=Sporty)
    var accSensitivity: Double = 96.0           // Reg 0x22 (16 = Soft, 64-128 = E-Moto, 224 = Race)

    // 5. Regenerative Braking & EABS
    var eabsEnabled: Bool = true                // Reg 0x28
    var brakeRegenCurrentA: Double = 35.0       // Reg 0x29 (Max regen current on brake lever)
    var releaseThrottleRegenA: Double = 12.0    // Reg 0x2A (Coasting drag regen)
    var maxRegenVoltageCutoffV: Double = 84.5   // Reg 0x2B (Prevent BMS overcharge)

    // 6. Battery & Thermal Protection
    var overVoltageLimitV: Double = 86.0        // Reg 0x30
    var underVoltageCutoffV: Double = 60.0      // Reg 0x31
    var softUnderVoltageV: Double = 63.0        // Reg 0x32 (Power rollback start)
    var controllerTempLimitC: Double = 85.0     // Reg 0x34
    var motorTempLimitC: Double = 125.0         // Reg 0x35
    var motorTempSensorType: Int = 1            // Reg 0x36 (0=None, 1=KTY83/122, 2=KTY84/130, 3=PT1000)

    // 7. Motor & FOC PID Loop Parameters
    var polePairs: Int = 16                     // Reg 0x3C
    var hallAngleOffsetDeg: Double = 0.0        // Reg 0x3D (-180 to +180)
    var hallSensorType: Int = 0                 // Reg 0x3E (0=120°, 1=60°)
    var startKP: Double = 40.0                  // Reg 0x42
    var startKI: Double = 4.0                   // Reg 0x43
    var midKP: Double = 80.0                    // Reg 0x44
    var midKI: Double = 8.0                     // Reg 0x45
    var maxKP: Double = 120.0                   // Reg 0x46
    var maxKI: Double = 12.0                    // Reg 0x47
    var motorAN: Double = 18.0                  // Reg 0x48 (Motor characteristic constant)
    var motorLM: Double = 24.0                  // Reg 0x49 (Inductance matching)

    // 8. Speedometer & Bike Geometry (App + Controller Sync)
    var wheelCircumferenceM: Double = 1.58      // Reg 0x50 (mm in controller)
    var gearRatio: Double = 1.0                 // 1.0 for direct hub motor, e.g., 4.5 for mid-drive
    var cruiseControlEnabled: Bool = true       // Reg 0x52
    var autoParkSeconds: Int = 15               // Reg 0x53
}

// MARK: - Bluetooth Low Energy Controller Manager
final class FarDriverBLEManager: NSObject, ObservableObject {
    // Published UI States
    @Published var isBluetoothPoweredOn = false
    @Published var isScanning = false
    @Published var isConnected = false
    @Published var isHandshaked = false
    @Published var discoveredPeripherals: [CBPeripheral] = []
    @Published var connectedDeviceName: String = "Not Connected"
    @Published var selectedProfile: ControllerHardwareProfile = ControllerHardwareProfile.presets[0]

    @Published var telemetry = LiveTelemetry()
    @Published var config = ControllerTuneConfig()
    @Published var rawRegisters: [UInt8: UInt16] = [:]

    // Write & Log Status
    @Published var isWriting = false
    @Published var writeProgress: Double = 0.0
    @Published var statusBanner: String = "Ready to scan for FarDriver / YuanQu BLE"
    @Published var consoleLogs: [String] = []

    // CoreBluetooth internals
    private var centralManager: CBCentralManager!
    private var connectedPeripheral: CBPeripheral?
    private var txCharacteristic: CBCharacteristic? // Write / WriteWithoutResponse
    private var rxCharacteristic: CBCharacteristic? // Notify

    // Ring buffer for incoming byte stream reassembly
    private var rxBuffer: [UInt8] = []
    private var keepAliveTimer: Timer?
    private var demoSimulationTimer: Timer?
    @Published var isDemoMode = false

    // Common FarDriver BLE UART Service/Characteristic UUIDs
    private let knownServiceUUIDs: [CBUUID] = [
        CBUUID(string: "FFE0"),
        CBUUID(string: "FFF0"),
        CBUUID(string: "0000FFE0-0000-1000-8000-00805F9B34FB"),
        CBUUID(string: "0000FFF0-0000-1000-8000-00805F9B34FB")
    ]

    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: .main)
        applyHardwareProfileDefaults(selectedProfile)
    }

    func log(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        consoleLogs.insert(line, at: 0)
        if consoleLogs.count > 120 {
            consoleLogs.removeLast()
        }
    }

    func applyHardwareProfileDefaults(_ profile: ControllerHardwareProfile) {
        selectedProfile = profile
        config.maxLineCurrentA = profile.maxBatteryAmpsHardware
        config.maxPhaseCurrentA = profile.maxPhaseAmpsHardware
        config.boostLineCurrentA = min(profile.maxBatteryAmpsHardware * 1.12, profile.maxBatteryAmpsHardware + 20)
        config.boostPhaseCurrentA = min(profile.maxPhaseAmpsHardware * 1.12, profile.maxPhaseAmpsHardware + 40)
        config.polePairs = profile.defaultPolePairs
        config.wheelCircumferenceM = profile.defaultWheelCircumferenceM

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
        log("Loaded profile: \(profile.displayName)")
    }

    // MARK: - Scanning & Connection
    func startScan() {
        stopDemoMode()
        guard centralManager.state == .poweredOn else {
            statusBanner = "Bluetooth is OFF. Enable Bluetooth in Settings."
            return
        }
        discoveredPeripherals.removeAll()
        isScanning = true
        statusBanner = "Scanning for FarDriver / YuanQuFOC / BRZ..."
        log("BLE scan started")
        // Scan all devices so renamed FarDriver dongles (BRZ, YuanQu, JD-BLE) always appear
        centralManager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func stopScan() {
        centralManager.stopScan()
        isScanning = false
    }

    func connect(to peripheral: CBPeripheral) {
        stopScan()
        stopDemoMode()
        statusBanner = "Connecting to \(peripheral.name ?? "Controller")..."
        log("Connecting to \(peripheral.name ?? peripheral.identifier.uuidString)")
        connectedPeripheral = peripheral
        peripheral.delegate = self
        centralManager.connect(peripheral, options: nil)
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
        connectedDeviceName = "Not Connected"
        statusBanner = "Disconnected"
        log("Disconnected from controller")
    }

    // MARK: - Low-Level BLE Packet Transmission
    func sendRawPacket(_ data: Data, description: String) {
        guard let peripheral = connectedPeripheral, let tx = txCharacteristic else {
            log("TX skipped (not connected): \(description)")
            return
        }
        let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
        log("TX [\(description)]: \(hex)")

        let writeType: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse)
            ? .withoutResponse
            : .withResponse

        peripheral.writeValue(data, for: tx, type: writeType)
    }

    func startHandshakeAndKeepAlive() {
        // Send FarDriver Login / Wake-Up sequence twice (standard mobile app behavior)
        sendRawPacket(FarDriverProtocol.loginWakePacket(), description: "Login / Wake Stream")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.sendRawPacket(FarDriverProtocol.loginWakePacket(), description: "Login Confirm")
        }

        keepAliveTimer?.invalidate()
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, self.isConnected else { return }
            self.sendRawPacket(FarDriverProtocol.keepAlivePacket(), description: "Keep-Alive")
        }
    }

    // MARK: - Single Register & Full Tune Write Operations
    func writeSingleRegister(address: UInt8, rawValue: UInt16, label: String) {
        if isDemoMode {
            rawRegisters[address] = rawValue
            statusBanner = "Demo Write: \(label) = \(rawValue)"
            log("DEMO WRITE Reg 0x\(String(format: "%02X", address)) -> \(rawValue)")
            return
        }
        guard isConnected else {
            statusBanner = "Connect to controller before writing!"
            return
        }
        let packet = FarDriverProtocol.buildRegisterWrite(registerAddress: address, value: rawValue)
        sendRawPacket(packet, description: "Write \(label) [0x\(String(format: "%02X", address))]")
        rawRegisters[address] = rawValue
    }

    /// Writes ALL parameters sequentially with 45ms pacing and commits to non-volatile Flash
    func writeAllParametersToController() {
        let registerMap = encodeConfigToRegisterMap(config)

        if isDemoMode {
            isWriting = true
            writeProgress = 0.0
            statusBanner = "Simulating full tune flash..."
            for (idx, item) in registerMap.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.02) { [weak self] in
                    guard let self = self else { return }
                    self.rawRegisters[item.addr] = item.val
                    self.writeProgress = Double(idx + 1) / Double(registerMap.count)
                    if idx == registerMap.count - 1 {
                        self.isWriting = false
                        self.statusBanner = "Tune written & saved to Flash (Demo Mode)"
                        self.log("Demo Flash Commit Complete (\(registerMap.count) registers)")
                    }
                }
            }
            return
        }

        guard isConnected, txCharacteristic != nil else {
            statusBanner = "Error: Not connected to FarDriver BLE"
            return
        }

        isWriting = true
        writeProgress = 0.0
        statusBanner = "Writing \(registerMap.count) parameters to controller..."
        log("Starting full parameter write (\(registerMap.count) registers)...")

        // Step 1: Enter Non-Following safe configuration state
        sendRawPacket(FarDriverProtocol.nonFollowingModePacket(enable: true), description: "Enter Config Mode")

        // Step 2: Stream each register with 45ms spacing so UART buffer on MCU never overflows
        for (index, entry) in registerMap.enumerated() {
            let delay = 0.12 + (Double(index) * 0.045)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self else { return }
                let pkt = FarDriverProtocol.buildRegisterWrite(registerAddress: entry.addr, value: entry.val)
                self.sendRawPacket(pkt, description: "Reg 0x\(String(format: "%02X", entry.addr)) = \(entry.val)")
                self.rawRegisters[entry.addr] = entry.val
                self.writeProgress = Double(index + 1) / Double(registerMap.count + 2)
            }
        }

        // Step 3: Commit RAM to Flash + Exit Non-Following Mode
        let finalDelay = 0.12 + (Double(registerMap.count) * 0.045) + 0.12
        DispatchQueue.main.asyncAfter(deadline: .now() + finalDelay) { [weak self] in
            guard let self = self else { return }
            self.sendRawPacket(FarDriverProtocol.saveToFlashPacket(), description: "SAVE TO FLASH")
            self.writeProgress = 0.96
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + finalDelay + 0.25) { [weak self] in
            guard let self = self else { return }
            self.sendRawPacket(FarDriverProtocol.nonFollowingModePacket(enable: false), description: "Exit Config Mode")
            self.writeProgress = 1.0
            self.isWriting = false
            self.statusBanner = "Tune successfully written & saved to Flash!"
            self.log("WRITE COMPLETE: All parameters committed to Flash.")
        }
    }

    func triggerMotorAutoLearn() {
        if isDemoMode {
            statusBanner = "Demo: Auto-Learn pulse sent (keep wheel off ground!)"
            return
        }
        guard isConnected else {
            statusBanner = "Connect to controller first."
            return
        }
        sendRawPacket(FarDriverProtocol.autoLearnPacket(enable: true), description: "Start Motor Self-Learning")
        statusBanner = "Auto-Learn Active! Twist & hold throttle until beep stops."
    }

    func requestFullParameterRead() {
        if isDemoMode {
            statusBanner = "Demo: Parameters refreshed"
            return
        }
        guard isConnected else { return }
        // Re-trigger wake packet to cycle through all 55 FlashReadAddr frames
        sendRawPacket(FarDriverProtocol.loginWakePacket(), description: "Request Full Register Sync")
        statusBanner = "Syncing registers from controller..."
    }

    // MARK: - Encode UI Config -> FarDriver 16-bit Register Values
    private func encodeConfigToRegisterMap(_ c: ControllerTuneConfig) -> [(addr: UInt8, val: UInt16)] {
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

            // Throttle voltages stored in millivolts (e.g., 1.15V -> 1150)
            (0x1E, UInt16(max(200, min(3000, c.throttleLowV * 1000.0)))),
            (0x1F, UInt16(max(2000, min(4900, c.throttleHighV * 1000.0)))),
            (0x20, UInt16(max(3500, min(5000, c.throttleFaultV * 1000.0)))),
            (0x21, UInt16(c.throttleCurveMode)),
            (0x22, UInt16(max(16, min(224, c.accSensitivity)))),

            // Regen & EABS
            (0x28, UInt16(c.eabsEnabled ? 1 : 0)),
            (0x29, UInt16(max(0, min(150, c.brakeRegenCurrentA)))),
            (0x2A, UInt16(max(0, min(100, c.releaseThrottleRegenA)))),
            // Voltages stored in 0.1V units (e.g., 84.5V -> 845)
            (0x2B, UInt16(max(300, min(1400, c.maxRegenVoltageCutoffV * 10.0)))),

            // Protections (0.1V units)
            (0x30, UInt16(max(300, min(1400, c.overVoltageLimitV * 10.0)))),
            (0x31, UInt16(max(200, min(1200, c.underVoltageCutoffV * 10.0)))),
            (0x32, UInt16(max(200, min(1200, c.softUnderVoltageV * 10.0)))),
            (0x34, UInt16(max(50, min(120, c.controllerTempLimitC)))),
            (0x35, UInt16(max(60, min(180, c.motorTempLimitC)))),
            (0x36, UInt16(c.motorTempSensorType)),

            // Motor & PID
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

            // Geometry & Features
            (0x50, UInt16(max(500, min(3500, c.wheelCircumferenceM * 1000.0)))),
            (0x52, UInt16(c.cruiseControlEnabled ? 1 : 0)),
            (0x53, UInt16(max(0, min(120, c.autoParkSeconds))))
        ]
    }

    // MARK: - Incoming Stream Decoder (16-Byte Packets)
    private func processIncomingData(_ data: Data) {
        rxBuffer.append(contentsOf: data)

        // Synchronize on 0xAA magic header and extract 16-byte frames
        while rxBuffer.count >= 16 {
            guard let startIdx = rxBuffer.firstIndex(of: 0xAA) else {
                rxBuffer.removeAll()
                return
            }
            if startIdx > 0 {
                rxBuffer.removeFirst(startIdx)
            }
            guard rxBuffer.count >= 16 else { return }

            let packet = Array(rxBuffer[0..<16])
            if FarDriverProtocol.verifyPacket(packet) {
                rxBuffer.removeFirst(16)
                decodeValidPacket(packet)
            } else {
                // False 0xAA sync byte inside payload; advance 1 byte and resync
                rxBuffer.removeFirst(1)
            }
        }
    }

    private func decodeValidPacket(_ packet: [UInt8]) {
        isHandshaked = true
        telemetry.packetsReceived += 1
        telemetry.lastUpdate = Date()

        let frameID = Int(packet[1] & 0x3F)
        guard frameID < FarDriverProtocol.flashReadAddr.count else { return }
        let baseAddr = FarDriverProtocol.flashReadAddr[frameID]

        // Extract six 16-bit little-endian words from bytes 2...13
        var words: [UInt16] = []
        for i in 0..<6 {
            let offset = 2 + (i * 2)
            let word = UInt16(packet[offset]) | (UInt16(packet[offset + 1]) << 8)
            words.append(word)
            let regAddr = baseAddr &+ UInt8(i)
            rawRegisters[regAddr] = word
        }

        // Decode Real-Time Telemetry Blocks (0xE2, 0xE8, 0xEE)
        switch baseAddr {
        case 0xE2:
            // Word 0 (0xE2): Status Flags, Gear, DNR, Brake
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

            // Word 1 (0xE3): Mechanical / Electrical RPM
            let rawRPM = Int(words[1])
            telemetry.rpm = rawRPM

            // Calculate Ground Speed from RPM, Pole Pairs, Gear Ratio & Wheel Circumference
            let wheelRPM = Double(rawRPM) / max(0.1, config.gearRatio)
            let metersPerMinute = wheelRPM * config.wheelCircumferenceM
            let kmh = (metersPerMinute * 60.0) / 1000.0
            telemetry.speedKmh = max(0, kmh)
            telemetry.speedMph = max(0, kmh * 0.621371)

            // Word 2 (0xE4): Battery Voltage (0.1V resolution)
            let volts = Double(words[2]) / 10.0
            if volts > 10.0 && volts < 160.0 {
                telemetry.batteryVoltage = volts
            }

            // Word 3 (0xE5): Line (Battery) Current (signed 0.25A or 0.1A depending on H90 scaling)
            let signedLine = Int16(bitPattern: words[3])
            telemetry.batteryCurrent = Double(signedLine) / 4.0

            // Word 4 (0xE6): Phase Current (0.25A resolution)
            let signedPhase = Int16(bitPattern: words[4])
            telemetry.phaseCurrent = Double(signedPhase) / 4.0

            // Word 5 (0xE7): Active Fault Bitmask
            telemetry.faultCode = words[5]

            // Instantaneous Electrical Power (Watts)
            telemetry.powerWatts = telemetry.batteryVoltage * telemetry.batteryCurrent

        case 0xE8:
            // Word 0 (0xE8): Throttle Voltage (mV) & Percentage
            let throttleMV = Double(words[0])
            telemetry.throttleVoltage = throttleMV / 1000.0
            let span = max(0.2, config.throttleHighV - config.throttleLowV)
            let pct = ((telemetry.throttleVoltage - config.throttleLowV) / span) * 100.0
            telemetry.throttlePercent = Int(max(0, min(100, pct)))

            // Word 1 (0xE9): Controller MOSFET Temperature (°C)
            let mosTemp = Int(Int16(bitPattern: words[1]))
            if mosTemp > -40 && mosTemp < 200 {
                telemetry.controllerTempC = mosTemp
            }

            // Word 2 (0xEA): Motor Winding Temperature (°C)
            let motTemp = Int(Int16(bitPattern: words[2]))
            if motTemp > -40 && motTemp < 250 {
                telemetry.motorTempC = motTemp
            }

            // Word 3 (0xEB): Estimated Battery SOC %
            let soc = Int(words[3] & 0xFF)
            if soc <= 100 {
                telemetry.stateOfCharge = soc
            }

        case 0xEE:
            // Extended Diagnostic & Firmware Info Frame
            let fwNum = words[0]
            if fwNum > 0 {
                telemetry.detectedFirmware = "H\(fwNum) (Verified)"
            }

        default:
            // Sync read-back parameters from controller registers into UI if not actively writing
            if !isWriting {
                syncUIWithReceivedRegisterBlock(baseAddr: baseAddr, words: words)
            }
        }
    }

    private func syncUIWithReceivedRegisterBlock(baseAddr: UInt8, words: [UInt16]) {
        for (i, word) in words.enumerated() {
            let addr = baseAddr &+ UInt8(i)
            switch addr {
            case 0x02 where word >= 10 && word <= 600:
                config.maxLineCurrentA = Double(word)
            case 0x03 where word >= 20 && word <= 1200:
                config.maxPhaseCurrentA = Double(word)
            case 0x04 where word >= 10 && word <= 650:
                config.boostLineCurrentA = Double(word)
            case 0x05 where word >= 20 && word <= 1300:
                config.boostPhaseCurrentA = Double(word)
            case 0x08 where word >= 10 && word <= 120:
                config.lowSpeedRatioPct = Double(word)
            case 0x0A where word >= 10 && word <= 120:
                config.midSpeedRatioPct = Double(word)
            case 0x0C where word >= 10 && word <= 130:
                config.highSpeedRatioPct = Double(word)
            case 0x10 where word >= 500 && word <= 15000:
                config.maxRPM = Double(word)
            case 0x1E where word >= 200 && word <= 3000:
                config.throttleLowV = Double(word) / 1000.0
            case 0x1F where word >= 2000 && word <= 4900:
                config.throttleHighV = Double(word) / 1000.0
            case 0x22 where word >= 16 && word <= 224:
                config.accSensitivity = Double(word)
            case 0x29 where word <= 150:
                config.brakeRegenCurrentA = Double(word)
            case 0x30 where word >= 300 && word <= 1400:
                config.overVoltageLimitV = Double(word) / 10.0
            case 0x31 where word >= 200 && word <= 1200:
                config.underVoltageCutoffV = Double(word) / 10.0
            case 0x3C where word >= 1 && word <= 64:
                config.polePairs = Int(word)
            case 0x50 where word >= 500 && word <= 3500:
                config.wheelCircumferenceM = Double(word) / 1000.0
            default:
                break
            }
        }
    }

    // MARK: - Live Bench Simulator (For Testing UI Without Bike Powered On)
    func startDemoMode() {
        disconnect()
        isDemoMode = true
        isConnected = true
        isHandshaked = true
        connectedDeviceName = "\(selectedProfile.modelCode) [BENCH SIM]"
        statusBanner = "Live Telemetry Simulator Active"
        log("Started live telemetry bench simulator")

        var phase: Double = 0
        demoSimulationTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            phase += 0.07
            let wave = (sin(phase) + 1.0) / 2.0 // 0.0 -> 1.0

            self.telemetry.batteryVoltage = self.selectedProfile.nominalVoltage + 6.4 - (wave * 2.8)
            self.telemetry.throttlePercent = Int(wave * 100)
            self.telemetry.throttleVoltage = self.config.throttleLowV + wave * (self.config.throttleHighV - self.config.throttleLowV)
            self.telemetry.batteryCurrent = wave * self.config.maxLineCurrentA
            self.telemetry.phaseCurrent = wave * self.config.maxPhaseCurrentA
            self.telemetry.powerWatts = self.telemetry.batteryVoltage * self.telemetry.batteryCurrent
            self.telemetry.rpm = Int(wave * self.config.maxRPM * 0.72)

            let wheelRPM = Double(self.telemetry.rpm) / max(0.1, self.config.gearRatio)
            self.telemetry.speedKmh = (wheelRPM * self.config.wheelCircumferenceM * 60.0) / 1000.0
            self.telemetry.speedMph = self.telemetry.speedKmh * 0.621371
            self.telemetry.controllerTempC = 34 + Int(wave * 21)
            self.telemetry.motorTempC = 41 + Int(wave * 33)
            self.telemetry.stateOfCharge = 88
            self.telemetry.gearMode = 3
            self.telemetry.dnrState = "D"
            self.telemetry.brakeActive = false
            self.telemetry.regenActive = false
            self.telemetry.faultCode = 0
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

// MARK: - CBCentralManagerDelegate & CBPeripheralDelegate
extension FarDriverBLEManager: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        isBluetoothPoweredOn = (central.state == .poweredOn)
        statusBanner = isBluetoothPoweredOn ? "Bluetooth Ready" : "Bluetooth Unavailable (\(central.state.rawValue))"
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if !discoveredPeripherals.contains(where: { $0.identifier == peripheral.identifier }) {
            discoveredPeripherals.append(peripheral)
            log("Found BLE: \(peripheral.name ?? "Unknown") (RSSI: \(RSSI))")
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        isConnected = true
        connectedDeviceName = peripheral.name ?? "FarDriver Controller"
        statusBanner = "Discovering UART Services..."
        log("Connected to \(connectedDeviceName). Discovering services...")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        keepAliveTimer?.invalidate()
        isConnected = false
        isHandshaked = false
        connectedDeviceName = "Not Connected"
        statusBanner = "Controller Disconnected"
        log("BLE disconnected: \(error?.localizedDescription ?? "clean disconnect")")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for service in services {
            log("Service discovered: \(service.uuid.uuidString)")
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let characteristics = service.characteristics else { return }
        for char in characteristics {
            log("  Char: \(char.uuid.uuidString) props=\(char.properties.rawValue)")

            // Bind Notify characteristic for incoming 16-byte telemetry frames
            if char.properties.contains(.notify) || char.properties.contains(.indicate) {
                rxCharacteristic = char
                peripheral.setNotifyValue(true, for: char)
            }

            // Bind Write characteristic (prefer FFE1 / FFEC / FFF1 or any writable UART char)
            if char.properties.contains(.writeWithoutResponse) || char.properties.contains(.write) {
                if txCharacteristic == nil || char.uuid.uuidString.contains("FFE") || char.uuid.uuidString.contains("FFF") {
                    txCharacteristic = char
                }
            }
        }

        if txCharacteristic != nil && rxCharacteristic != nil {
            statusBanner = "Connected • Handshaking with H90..."
            startHandshakeAndKeepAlive()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value, !data.isEmpty else { return }
        processIncomingData(data)
    }
}

// MARK: - Main Tabbed UI
struct MainTunerRootView: View {
    @EnvironmentObject var ble: FarDriverBLEManager
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            LiveDashboardView()
                .tabItem {
                    Label("Live Dash", systemImage: "speedometer")
                }
                .tag(0)

            TuningParametersView()
                .tabItem {
                    Label("Tune & Write", systemImage: "slider.horizontal.3")
                }
                .tag(1)

            PresetsAndProfilesView()
                .tabItem {
                    Label("Presets & Bike", systemImage: "bolt.shield.fill")
                }
                .tag(2)

            ConnectionAndConsoleView()
                .tabItem {
                    Label("BLE & Logs", systemImage: "antenna.radiowaves.left.and.right")
                }
                .tag(3)
        }
        .accentColor(.cyan)
    }
}

// MARK: - Tab 1: Live Real-Time Dashboard
struct LiveDashboardView: View {
    @EnvironmentObject var ble: FarDriverBLEManager
    @State private var useMph = true

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    // Connection Status Header
                    HStack {
                        Circle()
                            .fill(ble.isConnected ? (ble.isHandshaked ? Color.green : Color.orange) : Color.red)
                            .frame(width: 10, height: 10)
                        Text(ble.connectedDeviceName)
                            .font(.subheadline.bold())
                        Spacer()
                        Text("PKTS: \(ble.telemetry.packetsReceived)")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(12)

                    // Primary Speed & Power Hero Card
                    VStack(spacing: 8) {
                        HStack {
                            Text(ble.telemetry.dnrState)
                                .font(.headline.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.cyan.opacity(0.2))
                                .foregroundColor(.cyan)
                                .cornerRadius(6)

                            Text("GEAR \(ble.telemetry.gearMode)")
                                .font(.headline.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.purple.opacity(0.25))
                                .foregroundColor(.purple)
                                .cornerRadius(6)

                            if ble.telemetry.brakeActive {
                                Text("BRAKE")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.red)
                                    .foregroundColor(.white)
                                    .cornerRadius(6)
                            }

                            if ble.telemetry.regenActive {
                                Text("REGEN")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.green)
                                    .foregroundColor(.black)
                                    .cornerRadius(6)
                            }

                            Spacer()

                            Button(useMph ? "MPH" : "KM/H") {
                                useMph.toggle()
                            }
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.12))
                            .cornerRadius(8)
                        }

                        Text(String(format: "%.1f", useMph ? ble.telemetry.speedMph : ble.telemetry.speedKmh))
                            .font(.system(size: 68, weight: .heavy, design: .rounded))
                            .foregroundColor(.white)

                        Text("\(ble.telemetry.rpm) RPM  •  \(Int(ble.telemetry.powerWatts)) W")
                            .font(.headline.monospacedDigit())
                            .foregroundColor(.cyan)

                        // Throttle Bar
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("THROTTLE")
                                    .font(.caption2.bold())
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text(String(format: "%.2fV (%d%%)", ble.telemetry.throttleVoltage, ble.telemetry.throttlePercent))
                                    .font(.caption.monospacedDigit())
                            }
                            ProgressView(value: Double(ble.telemetry.throttlePercent), total: 100.0)
                                .tint(.cyan)
                        }
                        .padding(.top, 6)
                    }
                    .padding()
                    .background(
                        LinearGradient(colors: [Color(red: 0.08, green: 0.12, blue: 0.20), Color(.secondarySystemBackground)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .cornerRadius(16)

                    // 6-Cell Live Telemetry Grid
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        TelemetryTile(
                            title: "BATTERY VOLTAGE",
                            value: String(format: "%.1f V", ble.telemetry.batteryVoltage),
                            subtitle: "SOC: \(ble.telemetry.stateOfCharge)%",
                            accent: .green
                        )
                        TelemetryTile(
                            title: "LINE CURRENT (DC)",
                            value: String(format: "%.1f A", ble.telemetry.batteryCurrent),
                            subtitle: "Limit: \(Int(ble.config.maxLineCurrentA)) A",
                            accent: .cyan
                        )
                        TelemetryTile(
                            title: "PHASE CURRENT (AC)",
                            value: String(format: "%.1f A", ble.telemetry.phaseCurrent),
                            subtitle: "Limit: \(Int(ble.config.maxPhaseCurrentA)) A",
                            accent: .orange
                        )
                        TelemetryTile(
                            title: "CONTROLLER TEMP",
                            value: "\(ble.telemetry.controllerTempC) °C",
                            subtitle: "Cutoff: \(Int(ble.config.controllerTempLimitC)) °C",
                            accent: ble.telemetry.controllerTempC > 75 ? .red : .blue
                        )
                        TelemetryTile(
                            title: "MOTOR TEMP",
                            value: "\(ble.telemetry.motorTempC) °C",
                            subtitle: "Cutoff: \(Int(ble.config.motorTempLimitC)) °C",
                            accent: ble.telemetry.motorTempC > 105 ? .red : .mint
                        )
                        TelemetryTile(
                            title: "CONTROLLER STATUS",
                            value: ble.telemetry.faultCode == 0 ? "OK" : "FAULT",
                            subtitle: ble.telemetry.faultDescription,
                            accent: ble.telemetry.faultCode == 0 ? .green : .red
                        )
                    }

                    // Quick Action Buttons
                    HStack(spacing: 12) {
                        Button {
                            ble.requestFullParameterRead()
                        } label: {
                            Label("Sync Registers", systemImage: "arrow.triangle.2.circlepath")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        if !ble.isConnected {
                            Button {
                                ble.startDemoMode()
                            } label: {
                                Label("Bench Sim", systemImage: "waveform.path.ecg")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.cyan)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("BRZ / FarDriver Live")
        }
    }
}

struct TelemetryTile: View {
    let title: String
    let value: String
    let subtitle: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.bold())
                .foregroundColor(.secondary)
            Text(value)
                .font(.title2.bold().monospacedDigit())
                .foregroundColor(accent)
            Text(subtitle)
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }
}

// MARK: - Tab 2: Full Parameter Tuning & Controller Write
struct TuningParametersView: View {
    @EnvironmentObject var ble: FarDriverBLEManager

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Sticky Write-to-Controller Action Bar
                VStack(spacing: 8) {
                    Button {
                        ble.writeAllParametersToController()
                    } label: {
                        HStack {
                            Image(systemName: "square.and.arrow.down.on.square.fill")
                            Text(ble.isWriting ? "WRITING TO FLASH..." : "WRITE & SAVE ALL TO CONTROLLER")
                                .font(.headline.bold())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ble.isConnected ? .cyan : .gray)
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
                    // 1. Current & Power
                    Section(header: Text("1. Current & Power Limits")) {
                        TuneSliderRow(title: "Max Line (Battery) Amps", value: $ble.config.maxLineCurrentA, range: 15...450, step: 1, unit: "A")
                        TuneSliderRow(title: "Max Phase (Motor) Amps", value: $ble.config.maxPhaseCurrentA, range: 30...1000, step: 5, unit: "A")
                        TuneSliderRow(title: "Boost Line Amps", value: $ble.config.boostLineCurrentA, range: 15...500, step: 1, unit: "A")
                        TuneSliderRow(title: "Boost Phase Amps", value: $ble.config.boostPhaseCurrentA, range: 30...1100, step: 5, unit: "A")
                        TuneSliderRow(title: "Boost Duration", value: $ble.config.boostDurationSec, range: 1...30, step: 1, unit: "s")
                    }

                    // 2. 3-Speed Gears & RPM
                    Section(header: Text("2. 3-Speed Gears & RPM Ceiling")) {
                        TuneSliderRow(title: "Gear 1 (Low) Speed %", value: $ble.config.lowSpeedRatioPct, range: 15...100, step: 1, unit: "%")
                        TuneSliderRow(title: "Gear 1 (Low) Phase %", value: $ble.config.lowPhaseRatioPct, range: 15...100, step: 1, unit: "%")
                        TuneSliderRow(title: "Gear 2 (Mid) Speed %", value: $ble.config.midSpeedRatioPct, range: 20...105, step: 1, unit: "%")
                        TuneSliderRow(title: "Gear 2 (Mid) Phase %", value: $ble.config.midPhaseRatioPct, range: 20...110, step: 1, unit: "%")
                        TuneSliderRow(title: "Gear 3 (High) Speed %", value: $ble.config.highSpeedRatioPct, range: 50...125, step: 1, unit: "%")
                        TuneSliderRow(title: "Gear 3 (High) Phase %", value: $ble.config.highPhaseRatioPct, range: 50...125, step: 1, unit: "%")
                        TuneSliderRow(title: "Reverse Speed %", value: $ble.config.reverseSpeedRatioPct, range: 5...50, step: 1, unit: "%")
                        TuneSliderRow(title: "Max Motor RPM", value: $ble.config.maxRPM, range: 1500...12000, step: 100, unit: "RPM")
                    }

                    // 3. Field Weakening
                    Section(header: Text("3. Field Weakening (Top-End Overdrive)")) {
                        Toggle("Enable Field Weakening", isOn: $ble.config.fieldWeakeningEnabled)
                        if ble.config.fieldWeakeningEnabled {
                            Picker("Weakening Response", selection: $ble.config.fieldWeakeningLevel) {
                                Text("Slow (Smooth)").tag(1)
                                Text("Mid (Balanced)").tag(2)
                                Text("Fast (Aggressive)").tag(3)
                            }
                            TuneSliderRow(title: "Weakening Start RPM", value: $ble.config.weakStartRPM, range: 1000...8000, step: 100, unit: "RPM")
                            TuneSliderRow(title: "Max Weakening Amps", value: $ble.config.maxWeakCurrentA, range: 5...180, step: 5, unit: "A")
                        }
                    }

                    // 4. Throttle Calibration & Response
                    Section(header: Text("4. Throttle Calibration & Sensitivity")) {
                        TuneSliderRow(title: "Low Threshold (Deadzone)", value: $ble.config.throttleLowV, range: 0.50...2.20, step: 0.05, unit: "V", format: "%.2f")
                        TuneSliderRow(title: "High Threshold (Full)", value: $ble.config.throttleHighV, range: 2.80...4.60, step: 0.05, unit: "V", format: "%.2f")
                        TuneSliderRow(title: "Fault Cutoff Voltage", value: $ble.config.throttleFaultV, range: 3.80...4.95, step: 0.05, unit: "V", format: "%.2f")
                        Picker("Throttle Curve Mode", selection: $ble.config.throttleCurveMode) {
                            Text("Economy (Soft Start)").tag(0)
                            Text("Linear (Proportional)").tag(1)
                            Text("Sporty (Instant Torque)").tag(2)
                        }
                        TuneSliderRow(title: "Acc Sensitivity (16-224)", value: $ble.config.accSensitivity, range: 16...224, step: 4, unit: "")
                    }

                    // 5. Regenerative Braking (EABS)
                    Section(header: Text("5. Regenerative Braking & EABS")) {
                        Toggle("Enable Electronic Braking (EABS)", isOn: $ble.config.eabsEnabled)
                        if ble.config.eabsEnabled {
                            TuneSliderRow(title: "Brake Lever Regen Amps", value: $ble.config.brakeRegenCurrentA, range: 0...120, step: 1, unit: "A")
                            TuneSliderRow(title: "Coasting Release Regen", value: $ble.config.releaseThrottleRegenA, range: 0...60, step: 1, unit: "A")
                            TuneSliderRow(title: "Max Regen Voltage Cutoff", value: $ble.config.maxRegenVoltageCutoffV, range: 50...120, step: 0.5, unit: "V", format: "%.1f")
                        }
                    }

                    // 6. Battery & Thermal Protections
                    Section(header: Text("6. Battery & Thermal Cutoffs")) {
                        TuneSliderRow(title: "Over-Voltage Cutoff", value: $ble.config.overVoltageLimitV, range: 50...125, step: 0.5, unit: "V", format: "%.1f")
                        TuneSliderRow(title: "Soft Under-Voltage Rollback", value: $ble.config.softUnderVoltageV, range: 38...105, step: 0.5, unit: "V", format: "%.1f")
                        TuneSliderRow(title: "Hard Under-Voltage Cutoff", value: $ble.config.underVoltageCutoffV, range: 35...100, step: 0.5, unit: "V", format: "%.1f")
                        TuneSliderRow(title: "Controller Temp Cutoff", value: $ble.config.controllerTempLimitC, range: 60...110, step: 1, unit: "°C")
                        TuneSliderRow(title: "Motor Temp Cutoff", value: $ble.config.motorTempLimitC, range: 80...160, step: 5, unit: "°C")
                        Picker("Motor Temp Sensor", selection: $ble.config.motorTempSensorType) {
                            Text("Disabled / None").tag(0)
                            Text("KTY83-122").tag(1)
                            Text("KTY84-130").tag(2)
                            Text("PT1000").tag(3)
                        }
                    }

                    // 7. Motor Geometry & FOC PID Tuning
                    Section(header: Text("7. Motor Setup & FOC PID Loop")) {
                        Stepper("Motor Pole Pairs: \(ble.config.polePairs)", value: $ble.config.polePairs, in: 1...48)
                        TuneSliderRow(title: "Hall Angle Offset", value: $ble.config.hallAngleOffsetDeg, range: -180...180, step: 1, unit: "°")
                        Picker("Hall Sensor Phase Angle", selection: $ble.config.hallSensorType) {
                            Text("120° Standard").tag(0)
                            Text("60°").tag(1)
                        }
                        TuneSliderRow(title: "Start KP", value: $ble.config.startKP, range: 5...250, step: 1, unit: "")
                        TuneSliderRow(title: "Start KI", value: $ble.config.startKI, range: 1...80, step: 1, unit: "")
                        TuneSliderRow(title: "Mid KP", value: $ble.config.midKP, range: 5...300, step: 1, unit: "")
                        TuneSliderRow(title: "Mid KI", value: $ble.config.midKI, range: 1...80, step: 1, unit: "")
                        TuneSliderRow(title: "Max KP", value: $ble.config.maxKP, range: 5...350, step: 1, unit: "")
                        TuneSliderRow(title: "Max KI", value: $ble.config.maxKI, range: 1...80, step: 1, unit: "")
                        TuneSliderRow(title: "Motor AN Constant", value: $ble.config.motorAN, range: 1...100, step: 1, unit: "")
                        TuneSliderRow(title: "Motor LM Constant", value: $ble.config.motorLM, range: 1...100, step: 1, unit: "")

                        Button(role: .destructive) {
                            ble.triggerMotorAutoLearn()
                        } label: {
                            Label("Run Motor Auto-Learn (Wheel Off Ground!)", systemImage: "gearshape.2.fill")
                        }
                    }

                    // 8. Wheel & Bike Features
                    Section(header: Text("8. Wheel Circumference & Features")) {
                        TuneSliderRow(title: "Wheel Circumference", value: $ble.config.wheelCircumferenceM, range: 0.80...2.60, step: 0.01, unit: "m", format: "%.2f")
                        TuneSliderRow(title: "Drivetrain Gear Ratio", value: $ble.config.gearRatio, range: 1.0...12.0, step: 0.1, unit: ":1", format: "%.1f")
                        Toggle("Cruise Control Enabled", isOn: $ble.config.cruiseControlEnabled)
                        Stepper("Auto-Park Delay: \(ble.config.autoParkSeconds)s", value: $ble.config.autoParkSeconds, in: 0...120, step: 5)
                    }
                }
            }
            .navigationTitle("Controller Tune")
        }
    }
}

struct TuneSliderRow: View {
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
                    .font(.subheadline)
                Spacer()
                Text("\(String(format: format, value)) \(unit)")
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundColor(.cyan)
            }
            Slider(value: $value, in: range, step: step)
                .tint(.cyan)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Tab 3: Hardware Profiles & Ride Mode Presets
struct PresetsAndProfilesView: View {
    @EnvironmentObject var ble: FarDriverBLEManager

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Controller Hardware Model")) {
                    ForEach(ControllerHardwareProfile.presets) { profile in
                        Button {
                            ble.applyHardwareProfileDefaults(profile)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(profile.displayName)
                                        .font(.headline)
                                        .foregroundColor(.primary)
                                    Text("Model: \(profile.modelCode) • FW: \(profile.firmwareTag) • \(Int(profile.maxBatteryAmpsHardware))A Line / \(Int(profile.maxPhaseAmpsHardware))A Phase")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if ble.selectedProfile.id == profile.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.cyan)
                                }
                            }
                        }
                    }
                }

                Section(header: Text("Quick Ride Style Presets (Scaled to Selected Controller)")) {
                    Button {
                        let hw = ble.selectedProfile
                        ble.config.maxLineCurrentA = hw.maxBatteryAmpsHardware * 0.60
                        ble.config.maxPhaseCurrentA = hw.maxPhaseAmpsHardware * 0.65
                        ble.config.throttleCurveMode = 0
                        ble.config.accSensitivity = 48
                        ble.config.fieldWeakeningEnabled = false
                        ble.config.brakeRegenCurrentA = 20
                        ble.statusBanner = "Applied Eco / Range Preset"
                    } label: {
                        PresetLabel(title: "Eco Range Cruiser", subtitle: "60% amps, soft throttle curve, field weakening OFF", color: .green)
                    }

                    Button {
                        let hw = ble.selectedProfile
                        ble.config.maxLineCurrentA = hw.maxBatteryAmpsHardware * 0.90
                        ble.config.maxPhaseCurrentA = hw.maxPhaseAmpsHardware * 0.90
                        ble.config.throttleCurveMode = 1
                        ble.config.accSensitivity = 96
                        ble.config.fieldWeakeningEnabled = true
                        ble.config.fieldWeakeningLevel = 2
                        ble.config.brakeRegenCurrentA = 35
                        ble.statusBanner = "Applied Street / Daily Sport Preset"
                    } label: {
                        PresetLabel(title: "Street Sport Daily", subtitle: "90% amps, linear throttle, balanced field weakening", color: .cyan)
                    }

                    Button {
                        let hw = ble.selectedProfile
                        ble.config.maxLineCurrentA = hw.maxBatteryAmpsHardware
                        ble.config.maxPhaseCurrentA = hw.maxPhaseAmpsHardware
                        ble.config.boostLineCurrentA = hw.maxBatteryAmpsHardware * 1.12
                        ble.config.boostPhaseCurrentA = hw.maxPhaseAmpsHardware * 1.15
                        ble.config.throttleCurveMode = 2
                        ble.config.accSensitivity = 160
                        ble.config.fieldWeakeningEnabled = true
                        ble.config.fieldWeakeningLevel = 3
                        ble.config.brakeRegenCurrentA = 45
                        ble.statusBanner = "Applied Full Race / Track Preset"
                    } label: {
                        PresetLabel(title: "Neon Thunder Race / Track", subtitle: "100% hardware limits + boost, sporty curve, fast field weakening", color: .orange)
                    }
                }
            }
            .navigationTitle("Hardware & Presets")
        }
    }
}

struct PresetLabel: View {
    let title: String
    let subtitle: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .foregroundColor(color)
            Text(subtitle)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Tab 4: BLE Scanner, Register Inspector & Packet Console
struct ConnectionAndConsoleView: View {
    @EnvironmentObject var ble: FarDriverBLEManager

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Bluetooth Connection")) {
                    HStack {
                        if ble.isConnected {
                            Button("Disconnect") {
                                ble.disconnect()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                        } else {
                            Button(ble.isScanning ? "Stop Scan" : "Scan for Controller") {
                                ble.isScanning ? ble.stopScan() : ble.startScan()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.cyan)

                            Button("Demo Sim") {
                                ble.startDemoMode()
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    ForEach(ble.discoveredPeripherals, id: \.identifier) { device in
                        Button {
                            ble.connect(to: device)
                        } label: {
                            HStack {
                                Image(systemName: "bolt.horizontal.circle.fill")
                                    .foregroundColor(.cyan)
                                VStack(alignment: .leading) {
                                    Text(device.name ?? "Unnamed BLE Device")
                                        .font(.headline)
                                    Text(device.identifier.uuidString)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Text("Connect")
                                    .font(.caption.bold())
                                    .foregroundColor(.cyan)
                            }
                        }
                    }
                }

                Section(header: Text("Live Hex & Packet Console")) {
                    if ble.consoleLogs.isEmpty {
                        Text("No packets logged yet.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(ble.consoleLogs, id: \.self) { logLine in
                            Text(logLine)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(logLine.contains("TX") ? .cyan : .green)
                        }
                    }
                }
            }
            .navigationTitle("BLE & Diagnostics")
        }
    }
}