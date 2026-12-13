import SwiftUI
import CoreBluetooth
import SpotIntegration

// Foreground only. Keep the candidate list separate from persisted Google devices.
private final class FastPairProbe: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    struct Candidate: Identifiable {
        let peripheral: CBPeripheral
        let model: String
        let signal: Int
        var id: UUID { peripheral.identifier }
    }

    private let service = CBUUID(string: "FE2C")
    private let roles = ["1234", "1236", "1238"].map {
        CBUUID(string: "FE2C\($0)-8366-4814-8EB0-01DE32100BEA")
    }
    private var central: CBCentralManager?
    private var deadline: Timer?
    private var target: CBPeripheral?
    @Published private(set) var candidates: [Candidate] = []
    @Published private(set) var status = "Schalte einen eigenen Tracker in den Google-Kopplungsmodus."
    @Published private(set) var report: String?
    @Published private(set) var busy = false
    @Published private(set) var selected: UUID?

    func scan() {
        stop()
        candidates.removeAll()
        report = nil
        selected = nil
        busy = true
        status = "Bluetooth wird vorbereitet …"
        central = CBCentralManager(delegate: self, queue: .main)
        timeout(25, "Suche beendet.")
    }

    private func timeout(_ seconds: TimeInterval, _ message: String) {
        deadline?.invalidate()
        deadline = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.stop(message)
        }
    }

    func stop(_ message: String = "Prüfung beendet.") {
        deadline?.invalidate()
        deadline = nil
        if let central, central.state == .poweredOn {
            if central.isScanning { central.stopScan() }
            if let target { central.cancelPeripheralConnection(target) }
        }
        target?.delegate = nil
        target = nil
        busy = false
        status = message
    }

    func close() {
        stop()
        central?.delegate = nil
        central = nil
        candidates.removeAll()
        selected = nil
        report = nil
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        switch central.state {
        case .poweredOn:
            guard busy, target == nil else { return }
            status = "Suche nach Fast-Pair-Modellnummern …"
            // Service data need not be advertised in the service UUID list.
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        case .unknown: break
        case .unauthorized: stop("Erlaube Bluetooth für FindMy Ultra in den iOS-Einstellungen.")
        case .poweredOff: stop("Bitte Bluetooth einschalten und erneut suchen.")
        default: stop("Bluetooth ist nicht verfügbar. Bitte erneut suchen.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central, busy, target == nil,
              let data = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data],
              let bytes = data[service], bytes.count == 3,
              !candidates.contains(where: { $0.id == peripheral.identifier }) else { return }
        let model = bytes.map { String(format: "%02X", $0) }.joined()
        candidates.append(Candidate(peripheral: peripheral, model: model, signal: RSSI.intValue))
    }

    func inspect(_ candidate: Candidate) {
        guard target == nil, let central, central.state == .poweredOn else {
            status = "Bitte die Suche neu starten."
            return
        }
        central.stopScan()
        busy = true
        selected = candidate.id
        report = nil
        target = candidate.peripheral
        candidate.peripheral.delegate = self
        status = "Prüfe Bluetooth-Dienste …"
        timeout(12, "Zeitüberschreitung. Kopplungsmodus prüfen und erneut suchen.")
        central.connect(candidate.peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, peripheral === target else { return }
        peripheral.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if central === self.central, peripheral === target { stop("Verbindung fehlgeschlagen.") }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if central === self.central, peripheral === target { stop("Verbindung unterbrochen.") }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === target else { return }
        guard error == nil, let found = peripheral.services?.first(where: { $0.uuid == service }) else {
            stop("Fast-Pair-Dienst nicht erreichbar.")
            return
        }
        peripheral.discoverCharacteristics(roles, for: found)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === target, service.uuid == self.service else { return }
        guard error == nil, let characteristics = service.characteristics,
              let item = candidates.first(where: { $0.id == peripheral.identifier }) else {
            stop("Dienstprüfung fehlgeschlagen.")
            return
        }
        let ids = characteristics.map(\.uuid)
        let rows = zip(["Fast Pair", "Kontoschlüssel", "Beacon Actions"], roles).map { label, uuid in
            label + (ids.contains(uuid) ? " vorhanden" : " nicht sichtbar")
        }
        report = (["Modell-ID " + item.model] + rows).joined(separator: "\n")
        stop(roles.allSatisfy { ids.contains($0) } ? "Alle drei Merkmale sichtbar." : "Merkmale unvollständig.")
    }
}

struct FastPairCheckView: View {
    @StateObject private var probe = FastPairProbe()
    @ObservedObject private var google = GoogleTrackerStore.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            Section {
                Label(probe.status, systemImage: "antenna.radiowaves.left.and.right")
                if probe.busy {
                    Button("Stoppen") { probe.stop() }
                } else {
                    Button("25 Sekunden suchen") { probe.scan() }
                }
            } footer: {
                Text("Nur eigene Geräte auswählen. Die Prüfung schreibt keine Schlüssel und registriert nichts bei Google. Auch Kopfhörer können Fast Pair senden.")
            }
            if !probe.candidates.isEmpty {
                Section("Fast Pair in der Nähe") {
                    ForEach(probe.candidates) { item in
                        Button {
                            probe.inspect(item)
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text("Modell " + item.model).monospaced()
                                    Text("Dienste prüfen").font(.caption)
                                }
                                Spacer()
                                if item.signal != 127 { Text("\(item.signal) dBm").foregroundStyle(.secondary) }
                            }
                        }.disabled(probe.busy && probe.selected != nil)
                    }
                }
            }
            if let report = probe.report {
                Section("Lokaler Prüfbericht") {
                    Text(report).textSelection(.enabled)
                    ShareLink(item: report) { Label("Modellbericht teilen", systemImage: "square.and.arrow.up") }
                }
            }
            Section {
                if google.hasCredentials {
                    Button("Google-Geräteliste aktualisieren") {
                        Task { await google.refresh(requestLocations: false) }
                    }.disabled(google.isRefreshing)
                    if google.isRefreshing { ProgressView() }
                    if let error = google.errorMessage { Text(error).foregroundStyle(.orange) }
                    ForEach(google.trackers) { tracker in
                        if let model = google.catalogModelID(tracker.id), !model.isEmpty {
                            LabeledContent(tracker.name, value: model)
                        }
                    }
                } else {
                    Text("Melde dich für den Modellvergleich auf diesem iPhone bei Google an.")
                }
            } header: {
                Text("Zuletzt geladene Google-Modelle")
            } footer: {
                Text("Eine Modell-ID gilt für eine ganze Baureihe. Sie bestätigt keine Zuordnung zum einzelnen Tracker.")
            }
        }
        .navigationTitle("Tracker prüfen")
        .onDisappear { probe.close() }
        .onChange(of: phase) { _, value in
            if value == .background { probe.close() }
        }
    }
}
