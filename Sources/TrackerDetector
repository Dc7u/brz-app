import SwiftUI
import CoreBluetooth

enum ConfidenceLevel: String {
    case high = "High"
    case medium = "Medium"
    case low = "Low"
}

struct TrackedBLEItem: Identifiable {
    let id: UUID
    var name: String
    var rssi: Int
    var score: Int
    var confidence: ConfidenceLevel
    var reasons: [String]
    var firstSeen: Date
    var lastSeen: Date
    var sightings: Int
    var isFlagged: Bool
}

@MainActor
final class StrongTrackerScanner: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published var items: [TrackedBLEItem] = []
    @Published var isScanning = false
    @Published var onlySuspicious = false
    @Published var statusText = "Idle"

    private var centralManager: CBCentralManager!

    // Common tracker / Find My / accessory service UUIDs seen in BLE advertisements
    private static let knownServiceUUIDs: [CBUUID: String] = [
        CBUUID(string: "FD6F"): "Exposure/Tracker Service (FD6F)",
        CBUUID(string: "FEED"): "Tile Service (FEED)",
        CBUUID(string: "FEAA"): "Eddystone Beacon (FEAA)",
        CBUUID(string: "180F"): "Battery Service (180F)"
    ]

    private static let trackerKeywords = [
        "airtag", "tile", "chipolo", "smarttag", "pebblebee", "find my", "tracker", "tag"
    ]

    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: nil)
    }

    func toggleScan() {
        isScanning ? stopScan() : startScan()
    }

    func startScan() {
        guard centralManager.state == .poweredOn else {
            statusText = "Turn on Bluetooth to scan"
            return
        }
        items.removeAll()
        isScanning = true
        statusText = "Scanning BLE advertisements..."
        centralManager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    func stopScan() {
        centralManager.stopScan()
        isScanning = false
        statusText = "Stopped (\(items.count) devices)"
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            switch central.state {
            case .poweredOn:
                statusText = "Bluetooth ready"
            case .poweredOff:
                isScanning = false
                statusText = "Bluetooth is off"
            case .unauthorized:
                isScanning = false
                statusText = "Bluetooth permission denied"
            default:
                isScanning = false
                statusText = "Bluetooth unavailable"
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let rssiValue = RSSI.intValue
        guard rssiValue < 127, rssiValue > -120 else { return }

        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawName = (advName?.isEmpty == false ? advName : nil) ?? peripheral.name ?? "Unnamed BLE Device"
        let serviceUUIDs = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let mfgData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data

        let analysis = Self.evaluate(
            name: rawName,
            serviceUUIDs: serviceUUIDs,
            mfgData: mfgData
        )

        Task { @MainActor in
            let now = Date()
            if let index = items.firstIndex(where: { $0.id == peripheral.identifier }) {
                var existing = items[index]
                existing.name = rawName
                existing.rssi = rssiValue
                existing.lastSeen = now
                existing.sightings += 1

                let persistenceBonus = existing.sightings >= 15 ? 15 : (existing.sightings >= 5 ? 8 : 0)
                let totalScore = min(100, analysis.baseScore + persistenceBonus)
                var updatedReasons = analysis.reasons
                if persistenceBonus > 0 {
                    updatedReasons.append("Seen \(existing.sightings)x")
                }

                existing.score = totalScore
                existing.confidence = Self.confidence(for: totalScore)
                existing.reasons = updatedReasons
                existing.isFlagged = totalScore >= 40
                items[index] = existing
            } else {
                let score = min(100, analysis.baseScore)
                let item = TrackedBLEItem(
                    id: peripheral.identifier,
                    name: rawName,
                    rssi: rssiValue,
                    score: score,
                    confidence: Self.confidence(for: score),
                    reasons: analysis.reasons,
                    firstSeen: now,
                    lastSeen: now,
                    sightings: 1,
                    isFlagged: score >= 40
                )
                items.append(item)
            }

            items.sort {
                if $0.isFlagged != $1.isFlagged {
                    return $0.isFlagged && !$1.isFlagged
                }
                if $0.score != $1.score {
                    return $0.score > $1.score
                }
                return $0.rssi > $1.rssi
            }
        }
    }

    private static func evaluate(
        name: String,
        serviceUUIDs: [CBUUID],
        mfgData: Data?
    ) -> (baseScore: Int, reasons: [String]) {
        var score = 0
        var reasons: [String] = []

        let lowerName = name.lowercased()
        if let keyword = trackerKeywords.first(where: { lowerName.contains($0) }) {
            score += 55
            reasons.append("Name: \(keyword)")
        }

        for uuid in serviceUUIDs {
            if let label = knownServiceUUIDs[uuid] {
                score += 35
                reasons.append(label)
            }
        }

        // Apple manufacturer ID is 0x004C (bytes 0x4C, 0x00)
        if let data = mfgData, data.count >= 2, data[0] == 0x4C, data[1] == 0x00 {
            score += 20
            reasons.append("Apple 0x004C")

            // Apple Find My / accessory payloads often appear with type 0x12 or 0x16 at offset 2
            if data.count >= 3 && (data[2] == 0x12 || data[2] == 0x16) {
                score += 25
                reasons.append(String(format: "FindMy payload 0x%02X", data[2]))
            }
        }

        if reasons.isEmpty {
            reasons.append("Standard BLE broadcast")
        }

        return (score, reasons)
    }

    private static func confidence(for score: Int) -> ConfidenceLevel {
        switch score {
        case 65...: return .high
        case 40..<65: return .medium
        default: return .low
        }
    }
}

struct ContentView: View {
    @StateObject private var scanner = StrongTrackerScanner()

    private var visibleItems: [TrackedBLEItem] {
        scanner.onlySuspicious ? scanner.items.filter(\.isFlagged) : scanner.items
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                // Simple top status & filter bar
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(scanner.statusText)
                            .font(.subheadline.weight(.semibold))
                        Text("\(scanner.items.filter(\.isFlagged).count) suspicious • \(visibleItems.count) shown")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Toggle("Flagged Only", isOn: $scanner.onlySuspicious)
                        .labelsHidden()
                    Text("Flagged")
                        .font(.caption.weight(.medium))
                }
                .padding(.horizontal)

                List(visibleItems) { item in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(color(for: item.confidence))
                            .frame(width: 10, height: 10)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(item.name)
                                    .font(.headline)
                                    .lineLimit(1)

                                if item.isFlagged {
                                    Text("\(item.confidence.rawValue) (\(item.score))")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(color(for: item.confidence).opacity(0.18), in: Capsule())
                                        .foregroundStyle(color(for: item.confidence))
                                }
                            }

                            Text(item.reasons.joined(separator: " • "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(item.rssi) dBm")
                                .font(.subheadline.monospacedDigit().bold())
                            Text("\(item.sightings)x seen")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.plain)

                Button {
                    scanner.toggleScan()
                } label: {
                    Label(
                        scanner.isScanning ? "Stop Scan" : "Start Scan",
                        systemImage: scanner.isScanning ? "stop.fill" : "antenna.radiowaves.left.and.right"
                    )
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(scanner.isScanning ? Color.red : Color.blue, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .navigationTitle("Tracker Detector")
        }
    }

    private func color(for confidence: ConfidenceLevel) -> Color {
        switch confidence {
        case .high: return .red
        case .medium: return .orange
        case .low: return .blue
        }
    }
}

#Preview {
    ContentView()
}
