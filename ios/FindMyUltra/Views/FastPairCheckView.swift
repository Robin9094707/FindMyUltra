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
    private let infoService = CBUUID(string: "180A")
    private let modelCharacteristic = CBUUID(string: "FE2C1233-8366-4814-8EB0-01DE32100BEA")
    private let fields = ["2A29": "Hersteller", "2A24": "Modell", "2A26": "Firmware", "2A27": "Hardware"]
    private var pending = Set<CBUUID>()
    private var rows = [String]()
    private var complete = false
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
        pending.removeAll()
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
              let bytes = data[service], let model = FastPairModel.decode(bytes),
              !candidates.contains(where: { $0.id == peripheral.identifier }) else { return }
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
        rows = ["Modell-ID " + candidate.model]
        complete = false
        target = candidate.peripheral
        candidate.peripheral.delegate = self
        status = "Prüfe Bluetooth-Dienste …"
        timeout(12, "Zeitüberschreitung. Kopplungsmodus prüfen und erneut suchen.")
        central.connect(candidate.peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, peripheral === target else { return }
        peripheral.discoverServices([service, infoService])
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
        peripheral.discoverCharacteristics(roles + [modelCharacteristic], for: found)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === target else { return }
        if service.uuid == self.service {
            guard error == nil, let list = service.characteristics else {
                stop("Dienstprüfung fehlgeschlagen.")
                return
            }
            complete = roles.allSatisfy { id in list.contains { $0.uuid == id } }
            for (name, id) in zip(["Fast Pair", "Kontoschlüssel-Schnittstelle", "Beacon Actions"], roles) {
                guard let c = list.first(where: { $0.uuid == id }) else {
                    rows.append(name + " nicht sichtbar")
                    continue
                }
                var flags: [String] = []
                if c.properties.contains(.read) { flags.append("Lesen") }
                if c.properties.contains(.write) { flags.append("Schreiben") }
                if c.properties.contains(.writeWithoutResponse) { flags.append("Schreiben ohne Antwort") }
                if c.properties.contains(.notify) { flags.append("Meldungen") }
                if c.properties.contains(.indicate) { flags.append("Bestätigte Meldungen") }
                rows.append(name + " vorhanden" + (flags.isEmpty ? "" : " · " + flags.joined(separator: ", ")))
            }
            report = rows.joined(separator: "\n")
            if let model = list.first(where: { $0.uuid == modelCharacteristic && $0.properties.contains(.read) }) {
                pending.insert(model.uuid)
                peripheral.readValue(for: model)
            }
            if let info = peripheral.services?.first(where: { $0.uuid == infoService }) {
                pending.insert(infoService)
                peripheral.discoverCharacteristics(fields.keys.map { CBUUID(string: $0) }, for: info)
            }
        } else if service.uuid == infoService {
            pending.remove(infoService)
            if error == nil {
                for c in service.characteristics ?? [] where c.properties.contains(.read) && fields[c.uuid.uuidString] != nil {
                    pending.insert(c.uuid)
                    peripheral.readValue(for: c)
                }
            }
        }
        finishIfReady()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard peripheral === target, pending.remove(c.uuid) != nil else { return }
        defer { finishIfReady() }
        guard error == nil, let value = c.value else { return }
        if c.uuid == modelCharacteristic {
            guard value.count == 3, let model = FastPairModel.decode(value) else { return }
            let matches = candidates.first(where: { $0.id == peripheral.identifier })?.model == model
            rows.append(matches ? "Modell-ID per GATT bestätigt" : "Abweichende GATT-Modell-ID " + model)
        } else if let title = fields[c.uuid.uuidString], let raw = String(data: value, encoding: .utf8) {
            let clean = raw.components(separatedBy: .controlCharacters).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { rows.append(title + " · " + String(clean.prefix(64))) }
        }
    }

    private func finishIfReady() {
        report = rows.joined(separator: "\n")
        if pending.isEmpty {
            stop(complete ? "Alle drei Schnittstellen sichtbar." : "Merkmale unvollständig.")
        } else {
            status = "Lese optionale Modellinformationen …"
        }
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
            if !probe.busy && probe.candidates.isEmpty {
                Section("Hinweis") {
                    Text("Lege einen Tracker in die Nähe und aktiviere den Google-Kopplungsmodus laut Anleitung. Geräte ohne Modell-ID im Fast-Pair-Signal werden nicht angezeigt.")
                }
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
                    Text("Geräteangaben vor dem Teilen prüfen. Die sichtbaren Schnittstellen bestätigen weder einen gespeicherten Schlüssel noch die Registrierung.").font(.footnote)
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
                            VStack(alignment: .leading) {
                                LabeledContent(tracker.name, value: model)
                                if probe.candidates.contains(where: { $0.id == probe.selected && $0.model == model }) {
                                    Label("Gleiche Modell-ID", systemImage: "tag").font(.caption)
                                }
                            }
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
