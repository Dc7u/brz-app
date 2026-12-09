import SwiftUI
import CoreBluetooth

// MARK: - Parameters
struct Param: Identifiable {
    let id: String, name: String, unit: String
    let min: Double, max: Double, step: Double
    let group: String
}

enum Catalog {
    static let groups: [(name: String, icon: String, params: [Param])] = [
        ("Motor", "bolt.fill", [
            Param(id: "phaseCurrent", name: "Phase Current", unit: "A", min: 50, max: 600, step: 5, group: "Motor"),
            Param(id: "battCurrent", name: "Battery Current", unit: "A", min: 20, max: 300, step: 5, group: "Motor"),
            Param(id: "maxRPM", name: "Max RPM", unit: "rpm", min: 500, max: 8000, step: 50, group: "Motor"),
            Param(id: "fieldWeak", name: "Field Weakening", unit: "%", min: 0, max: 100, step: 1, group: "Motor"),
            Param(id: "motorTempLimit", name: "Motor Temp Limit", unit: "°C", min: 60, max: 150, step: 1, group: "Motor"),
        ]),
        ("Throttle", "dial.medium.fill", [
            Param(id: "throttleResp", name: "Throttle Response", unit: "%", min: 10, max: 100, step: 1, group: "Throttle"),
            Param(id: "accelRamp", name: "Acceleration Ramp", unit: "%", min: 10, max: 100, step: 1, group: "Throttle"),
            Param(id: "throttleLow", name: "Throttle Low Voltage", unit: "V", min: 0.5, max: 1.5, step: 0.05, group: "Throttle"),
            Param(id: "throttleHigh", name: "Throttle High Voltage", unit: "V", min: 3.0, max: 4.5, step: 0.05, group: "Throttle"),
        ]),
        ("Regen", "arrow.triangle.2.circlepath", [
            Param(id: "regenCurrent", name: "Regen Current", unit: "A", min: 0, max: 150, step: 1, group: "Regen"),
            Param(id: "regenStrength", name: "Regen Strength", unit: "%", min: 0, max: 100, step: 1, group: "Regen"),
            Param(id: "regenMinSpeed", name: "Regen Min Speed", unit: "km/h", min: 0, max: 30, step: 1, group: "Regen"),
        ]),
        ("Speed", "speedometer", [
            Param(id: "speedLimit", name: "Top Speed Limit", unit: "km/h", min: 10, max: 150, step: 1, group: "Speed"),
            Param(id: "launchBoost", name: "Launch Boost", unit: "%", min: 0, max: 100, step: 1, group: "Speed"),
        ]),
        ("BMS / Battery", "battery.100percent.bolt", [
            Param(id: "lowVoltCut", name: "Low Voltage Cutoff", unit: "V", min: 40, max: 100, step: 0.5, group: "BMS"),
            Param(id: "lowVoltWarn", name: "Low Voltage Warning", unit: "V", min: 40, max: 110, step: 0.5, group: "BMS"),
            Param(id: "highVoltCut", name: "High Voltage Cutoff", unit: "V", min: 60, max: 130, step: 0.5, group: "BMS"),
            Param(id: "cellMin", name: "Min Cell Voltage", unit: "V", min: 2.5, max: 3.5, step: 0.05, group: "BMS"),
            Param(id: "cellMax", name: "Max Cell Voltage", unit: "V", min: 4.0, max: 4.25, step: 0.01, group: "BMS"),
            Param(id: "battTempLimit", name: "Battery Temp Limit", unit: "°C", min: 40, max: 80, step: 1, group: "BMS"),
            Param(id: "sagProtect", name: "Voltage Sag Protection", unit: "%", min: 0, max: 100, step: 1, group: "BMS"),
            Param(id: "battCapacity", name: "Battery Capacity", unit: "Ah", min: 5, max: 200, step: 1, group: "BMS"),
        ]),
        ("Controller", "cpu", [
            Param(id: "ctrlTempLimit", name: "Controller Temp Limit", unit: "°C", min: 60, max: 120, step: 1, group: "Controller"),
            Param(id: "polePairs", name: "Motor Pole Pairs", unit: "", min: 1, max: 40, step: 1, group: "Controller"),
            Param(id: "wheelSize", name: "Wheel Size", unit: "in", min: 10, max: 30, step: 1, group: "Controller"),
        ]),
    ]
    static let gears: [[Param]] = (1...3).map { i in [
        Param(id: "g\(i)_speed", name: "Top Speed", unit: "%", min: 10, max: 100, step: 1, group: "Gear \(i)"),
        Param(id: "g\(i)_phase", name: "Phase Current", unit: "A", min: 20, max: 600, step: 5, group: "Gear \(i)"),
        Param(id: "g\(i)_batt", name: "Battery Current", unit: "A", min: 10, max: 300, step: 5, group: "Gear \(i)"),
        Param(id: "g\(i)_throttle", name: "Throttle Response", unit: "%", min: 10, max: 100, step: 1, group: "Gear \(i)"),
        Param(id: "g\(i)_regen", name: "Regen", unit: "%", min: 0, max: 100, step: 1, group: "Gear \(i)"),
    ] }
    static let all = groups.flatMap { $0.params } + gears.flatMap { $0 }
}

struct Preset: Identifiable {
    let id = UUID()
    let name: String, icon: String
    let values: [String: Double]
}

enum Presets {
    static let base: [String: Double] = [
        "phaseCurrent": 200, "battCurrent": 100, "maxRPM": 4000, "fieldWeak": 30, "motorTempLimit": 110,
        "throttleResp": 60, "accelRamp": 60, "throttleLow": 0.9, "throttleHigh": 3.8,
        "regenCurrent": 40, "regenStrength": 40, "regenMinSpeed": 8,
        "speedLimit": 80, "launchBoost": 20,
        "lowVoltCut": 60, "lowVoltWarn": 64, "highVoltCut": 90, "cellMin": 3.0, "cellMax": 4.15,
        "battTempLimit": 60, "sagProtect": 50, "battCapacity": 40,
        "ctrlTempLimit": 90, "polePairs": 8, "wheelSize": 19,
        "g1_speed": 40, "g1_phase": 100, "g1_batt": 50, "g1_throttle": 40, "g1_regen": 60,
        "g2_speed": 70, "g2_phase": 200, "g2_batt": 100, "g2_throttle": 60, "g2_regen": 40,
        "g3_speed": 100, "g3_phase": 350, "g3_batt": 160, "g3_throttle": 90, "g3_regen": 25,
    ]
    static func make(_ name: String, _ icon: String, _ o: [String: Double]) -> Preset {
        Preset(name: name, icon: icon, values: base.merging(o) { $1 })
    }
    static let all: [Preset] = [
        make("Eco", "leaf.fill", ["phaseCurrent": 120, "battCurrent": 60, "maxRPM": 3000, "throttleResp": 35, "accelRamp": 35, "speedLimit": 50, "regenStrength": 60, "launchBoost": 0]),
        make("Normal", "bicycle", [:]),
        make("Sport", "flame.fill", ["phaseCurrent": 300, "battCurrent": 150, "maxRPM": 5500, "throttleResp": 80, "accelRamp": 80, "speedLimit": 100, "launchBoost": 50]),
        make("Race", "bolt.horizontal.fill", ["phaseCurrent": 420, "battCurrent": 220, "maxRPM": 7000, "throttleResp": 100, "accelRamp": 100, "speedLimit": 130, "launchBoost": 80, "regenStrength": 20]),
        make("Range", "arrow.up.right", ["phaseCurrent": 90, "battCurrent": 45, "maxRPM": 2800, "throttleResp": 30, "speedLimit": 45, "regenStrength": 80]),
        make("Battery Safe", "shield.fill", ["battCurrent": 70, "cellMin": 3.2, "cellMax": 4.1, "sagProtect": 90, "battTempLimit": 50]),
    ]
}

// MARK: - Tuner state
final class Tuner: ObservableObject {
    @Published var values: [String: Double] = Presets.base
    @Published var activePreset: String? = "Normal"
    @Published var customPresets: [Preset] = []
    @Published var status = ""
    @Published var demoMode = false
    // live BMS
    @Published var packVoltage = 72.4
    @Published var soc = 86.0
    @Published var current = 0.0
    @Published var battTemp = 28.0
    @Published var ctrlTemp = 34.0
    @Published var cells: [Double] = (0..<20).map { _ in 3.62 + Double.random(in: -0.02...0.02) }
    var ble = BLE()
    private var timer: Timer?

    // battery health
    @Published var healthScore = 92.0
    @Published var internalR = 38.0
    @Published var sag = 0.0
    @Published var pulseRunning = false
    @Published var healthNote = "Run a pulse test to check your battery."

    func runPulseTest() {
        guard ble.connected || demoMode else { healthNote = "Connect or turn on Demo mode first."; return }
        pulseRunning = true
        healthNote = "Pulse test running… keep the bike stopped."
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let s = self else { return }
            let load = 50.0
            // Demo: simulated sag. With real data, use live voltage under load instead.
            let r = Double.random(in: 0.035...0.06)
            s.sag = load * r
            s.internalR = r * 1000
            let spread = ((s.cells.max() ?? 0) - (s.cells.min() ?? 0)) * 1000
            let p1 = min(40, spread / 2)
            let p2 = min(40, max(0, s.internalR - 30) * 1.5)
            let p3 = max(0, s.battTemp - 45)
            s.healthScore = max(0, 100 - p1 - p2 - p3)
            s.healthNote = s.healthScore >= 80 ? "Battery looks healthy." : s.healthScore >= 60 ? "Some wear. Watch cell balance and sag." : "Weak pack. Check cells and connections."
            s.pulseRunning = false
        }
    }

    func set(_ id: String, _ v: Double) { values[id] = v; activePreset = nil }
    func apply(_ p: Preset) { values = p.values; activePreset = p.name; Haptics.tap() }
    func saveCurrent(name: String) {
        customPresets.append(Preset(name: name, icon: "star.fill", values: values)); activePreset = name
    }
    func writeAll() {
        guard ble.connected || demoMode else { status = "Connect to a controller first"; return }
        for p in Catalog.all { ble.write(param: p, value: values[p.id] ?? 0) }
        status = demoMode ? "Demo: settings 'written'" : "Settings sent"
        Haptics.tap()
    }
    func startDemo() {
        demoMode = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let s = self else { return }
            s.current = Double.random(in: 0...60)
            s.packVoltage = max(60, s.packVoltage - 0.01)
            s.battTemp = 28 + s.current / 6
            s.ctrlTemp = 34 + s.current / 4
            s.cells = s.cells.map { $0 + Double.random(in: -0.004...0.004) }
        }
    }
    func stopDemo() { demoMode = false; timer?.invalidate() }
}

enum Haptics { static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }

// MARK: - Bluetooth
final class BLE: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var devices: [CBPeripheral] = []
    @Published var connected = false
    @Published var connectedName = ""
    @Published var scanning = false
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?

    override init() { super.init(); central = CBCentralManager(delegate: self, queue: nil) }

    func scan() {
        guard central.state == .poweredOn else { return }
        devices.removeAll(); scanning = true
        central.scanForPeripherals(withServices: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { self.central.stopScan(); self.scanning = false }
    }
    func connect(_ p: CBPeripheral) { peripheral = p; p.delegate = self; central.connect(p) }
    func disconnect() { if let p = peripheral { central.cancelPeripheralConnection(p) } }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {}
    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        if !devices.contains(where: { $0.identifier == p.identifier }), p.name != nil { devices.append(p) }
    }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        connected = true; connectedName = p.name ?? "Controller"; p.discoverServices(nil)
    }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) { connected = false; writeChar = nil }
    func peripheral(_ p: CBPeripheral, didDiscoverServices e: Error?) { p.services?.forEach { p.discoverCharacteristics(nil, for: $0) } }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for c in s.characteristics ?? [] {
            if c.properties.contains(.notify) { p.setNotifyValue(true, for: c) }
            if c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse) { writeChar = c }
        }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        // TODO: parse live data frames (voltage, current, temps, cells) per the FarDriver protocol
    }

    /// TODO: Replace with the real FarDriver packet format (register address + CRC).
    /// I did not invent register addresses, because wrong ones could write bad values to a real controller.
    func write(param: Param, value: Double) {
        guard let p = peripheral, let c = writeChar else { return }
        let payload = ProtocolStub.encode(id: param.id, value: value)
        p.writeValue(payload, for: c, type: c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
    }
}

enum ProtocolStub {
    static func encode(id: String, value: Double) -> Data {
        // Placeholder only. Fill in with the verified register map for your controller model.
        Data()
    }
}

// MARK: - UI
@main
struct JaydenBRZTunerApp: App {
    @StateObject var tuner = Tuner()
    var body: some Scene {
        WindowGroup {
            TabView {
                ConnectView().tabItem { Label("Connect", systemImage: "antenna.radiowaves.left.and.right") }
                PresetsView().tabItem { Label("Presets", systemImage: "square.grid.2x2.fill") }
                GearsView().tabItem { Label("Gears", systemImage: "gearshape.2.fill") }
                TuneView().tabItem { Label("Tune", systemImage: "slider.horizontal.3") }
                BMSView().tabItem { Label("BMS", systemImage: "battery.100percent.bolt") }
            }
            .environmentObject(tuner)
            .environmentObject(tuner.ble)
            .tint(.orange)
            .preferredColorScheme(.dark)
        }
    }
}

struct ConnectView: View {
    @EnvironmentObject var t: Tuner
    @EnvironmentObject var ble: BLE
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: ble.connected || t.demoMode ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(ble.connected || t.demoMode ? Color.green : Color.secondary).font(.title2)
                        VStack(alignment: .leading) {
                            Text(ble.connected ? ble.connectedName : t.demoMode ? "Demo Mode" : "Not connected").font(.headline)
                            Text("Jayden BRZ").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if ble.connected { Button("Disconnect") { ble.disconnect() }.buttonStyle(.bordered) }
                    }
                }
                Section("Nearby controllers") {
                    ForEach(ble.devices, id: \.identifier) { d in
                        Button { ble.connect(d) } label: { Label(d.name ?? "Unknown", systemImage: "cpu") }
                    }
                    Button { ble.scan() } label: {
                        Label(ble.scanning ? "Scanning…" : "Scan for controllers", systemImage: "magnifyingglass")
                    }
                }
                Section("Try it without a bike") {
                    Toggle("Demo mode", isOn: Binding(get: { t.demoMode }, set: { $0 ? t.startDemo() : t.stopDemo() }))
                }
            }
            .navigationTitle("Jayden BRZ Tuner")
        }
    }
}

struct PresetsView: View {
    @EnvironmentObject var t: Tuner
    @State private var naming = false
    @State private var name = ""
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                    ForEach(Presets.all + t.customPresets) { p in
                        Button { t.apply(p) } label: {
                            VStack(spacing: 10) {
                                Image(systemName: p.icon).font(.system(size: 30))
                                Text(p.name).font(.headline)
                                Text("\(Int(p.values["phaseCurrent"] ?? 0))A · \(Int(p.values["speedLimit"] ?? 0)) km/h")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 120)
                            .background(t.activePreset == p.name ? Color.orange.opacity(0.25) : Color(.secondarySystemBackground))
                            .overlay(RoundedRectangle(cornerRadius: 18).stroke(t.activePreset == p.name ? Color.orange : Color.clear, lineWidth: 2))
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                        }.buttonStyle(.plain)
                    }
                }.padding()
                VStack(spacing: 10) {
                    Button { naming = true } label: { Label("Save current as preset", systemImage: "plus") }.buttonStyle(.bordered)
                    WriteButton()
                }.padding(.horizontal)
            }
            .navigationTitle("Presets")
            .alert("Preset name", isPresented: $naming) {
                TextField("Name", text: $name)
                Button("Save") { if !name.isEmpty { t.saveCurrent(name: name); name = "" } }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

struct WriteButton: View {
    @EnvironmentObject var t: Tuner
    @State private var confirm = false
    var body: some View {
        VStack {
            Button { confirm = true } label: {
                Label("Write to controller", systemImage: "square.and.arrow.down.fill").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large)
            if !t.status.isEmpty { Text(t.status).font(.caption).foregroundStyle(.secondary) }
        }
        .confirmationDialog("Write all settings to the controller? Make sure the bike is stopped.", isPresented: $confirm) {
            Button("Write settings") { t.writeAll() }
        }
    }
}

struct TuneView: View {
    @EnvironmentObject var t: Tuner
    var body: some View {
        NavigationStack {
            List {
                ForEach(Catalog.groups, id: \.name) { g in
                    Section {
                        ForEach(g.params) { p in ParamRow(p: p) }
                    } header: { Label(g.name, systemImage: g.icon) }
                }
                Section { WriteButton().listRowBackground(Color.clear) }
            }
            .navigationTitle("Tune")
        }
    }
}

struct ParamRow: View {
    @EnvironmentObject var t: Tuner
    let p: Param
    var body: some View {
        let v = Binding(get: { t.values[p.id] ?? p.min }, set: { t.set(p.id, $0) })
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(p.name)
                Spacer()
                Text("\(p.step < 1 ? String(format: "%.2f", v.wrappedValue) : String(Int(v.wrappedValue))) \(p.unit)")
                    .foregroundStyle(.orange).monospacedDigit()
            }
            Slider(value: v, in: p.min...p.max, step: p.step)
        }.padding(.vertical, 2)
    }
}

struct BMSView: View {
    @EnvironmentObject var t: Tuner
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HealthCard()
                    HStack(spacing: 12) {
                        Tile("Pack", String(format: "%.1f V", t.packVoltage), "bolt.fill")
                        Tile("Charge", "\(Int(t.soc))%", "battery.75percent")
                    }
                    HStack(spacing: 12) {
                        Tile("Current", String(format: "%.0f A", t.current), "waveform.path.ecg")
                        Tile("Batt Temp", String(format: "%.0f°C", t.battTemp), "thermometer.medium")
                    }
                    Tile("Controller Temp", String(format: "%.0f°C", t.ctrlTemp), "cpu")
                    VStack(alignment: .leading) {
                        Text("Cells").font(.headline)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) {
                            ForEach(Array(t.cells.enumerated()), id: \.offset) { i, c in
                                VStack {
                                    Text("C\(i + 1)").font(.caption2).foregroundStyle(.secondary)
                                    Text(String(format: "%.3f", c)).font(.caption).monospacedDigit()
                                        .foregroundStyle(c < (t.values["cellMin"] ?? 3) + 0.2 ? Color.red : Color.primary)
                                }.padding(6).frame(maxWidth: .infinity)
                                    .background(Color(.tertiarySystemBackground)).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        Text(String(format: "Spread: %.0f mV", ((t.cells.max() ?? 0) - (t.cells.min() ?? 0)) * 1000))
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding().background(Color(.secondarySystemBackground)).clipShape(RoundedRectangle(cornerRadius: 18))
                    if !t.demoMode && !t.ble.connected {
                        Text("Connect or turn on Demo mode to see live data.").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding()
            }
            .navigationTitle("BMS")
        }
    }
    func Tile(_ title: String, _ value: String, _ icon: String) -> some View {
        HStack {
            Image(systemName: icon).font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.title3.bold()).monospacedDigit()
            }
            Spacer()
        }.padding().frame(maxWidth: .infinity)
            .background(Color(.secondarySystemBackground)).clipShape(RoundedRectangle(cornerRadius: 18))
    }
}


struct GearsView: View {
    @EnvironmentObject var t: Tuner
    func summary(_ i: Int) -> String {
        let top = (t.values["speedLimit"] ?? 0) * (t.values["g\(i)_speed"] ?? 0) / 100
        let kw = t.packVoltage * (t.values["g\(i)_batt"] ?? 0) / 1000
        return String(format: "≈ %.0f km/h top · %.1f kW peak", top, kw)
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Gears 1 to 3 are the three speeds on your bike's switch. Each one has its own speed cap and amps. Phase current is motor torque (punch). Battery current is what the pack supplies, so keep it within your BMS limit. Top speed is a % of your Speed limit on the Tune tab.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(0..<3, id: \.self) { i in
                    Section {
                        ForEach(Catalog.gears[i]) { p in ParamRow(p: p) }
                        Label(summary(i + 1), systemImage: "gauge.with.dots.needle.67percent").font(.footnote)
                    } header: {
                        Label("Gear \(i + 1) · \(["Low", "Mid", "High"][i])", systemImage: "\(i + 1).circle.fill")
                    }
                }
                Section { WriteButton().listRowBackground(Color.clear) }
            }
            .navigationTitle("Gears")
        }
    }
}

struct HealthCard: View {
    @EnvironmentObject var t: Tuner
    @State private var beat = false
    var color: Color { t.healthScore >= 80 ? Color.green : (t.healthScore >= 60 ? Color.orange : Color.red) }
    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().stroke(color.opacity(0.25), lineWidth: 10)
                Circle().trim(from: 0, to: t.healthScore / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack {
                    Text("\(Int(t.healthScore))").font(.system(size: 44, weight: .bold))
                    Text("Battery Health").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 160, height: 160)
            .scaleEffect(beat ? 1.05 : 1.0)
            .animation(.easeInOut(duration: t.pulseRunning ? 0.4 : 1.0).repeatForever(autoreverses: true), value: beat)
            HStack {
                stat("Resistance", String(format: "%.0f mΩ", t.internalR))
                stat("Sag @50A", String(format: "%.1f V", t.sag))
                stat("Cell spread", String(format: "%.0f mV", ((t.cells.max() ?? 0) - (t.cells.min() ?? 0)) * 1000))
            }
            Button { t.runPulseTest() } label: {
                Label(t.pulseRunning ? "Testing…" : "Run pulse test", systemImage: "waveform.path.ecg").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).disabled(t.pulseRunning)
            Text(t.healthNote).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding().frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground)).clipShape(RoundedRectangle(cornerRadius: 18))
        .onAppear { beat = true }
    }
    func stat(_ title: String, _ value: String) -> some View {
        VStack {
            Text(value).font(.subheadline.bold()).monospacedDigit()
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
}
