import SwiftUI
import SafariServices

struct CloudDiagnostics: View {
    let status: KeychainStatus
    private var skipped: [KeychainSkipped] { status.skipped ?? [] }
    private var unread: Int { status.undecryptable ?? 0 }
    private let reasons = ["missing": "Kein passender Schlüssel", "failed": "Nicht lesbar",
                           "untyped": "Kein Datensatztyp", "other": "Weitere Datensatztypen"]
    @State private var filter = ""
    var body: some View {
        List {
            Section("Ergebnis dieses Abrufs") {
                LabeledContent("Erkanntes Zubehör", value: String(status.candidates?.count ?? 0))
                LabeledContent("Übersprungene Objekte", value: String(skipped.count))
                LabeledContent("Weitere Datensätze", value: String(unread))
            }
            if unread > 0 {
                Section {
                    if let counts = status.breakdown, counts.values.reduce(0, +) == unread {
                        ForEach(counts.keys.sorted(), id: \.self) { key in
                            LabeledContent(reasons[key] ?? "Sonstige", value: String(counts[key] ?? 0))
                        }
                    } else { Text("Der Exporter meldet nur die Gesamtzahl.") }
                } header: {
                    Label("Ohne Objektzuordnung", systemImage: "lock.icloud")
                } footer: {
                    Text("Mehrere Datensätze können zu einem Objekt gehören. Für diese Einträge sind weder Name noch Standort oder Eigentümer bekannt. Die Anzahl sagt nichts darüber aus, wie viele AirTags mit dir geteilt wurden.")
                }
            }
            if !skipped.isEmpty {
                Section("Lesbare Einträge") {
                    ForEach(Array(skipped.enumerated()), id: \.offset) { _, entry in
                        let fields = [entry.name, entry.hardware, entry.model, entry.reason, entry.beaconId].compactMap { $0 }
                        if filter.isEmpty || fields.joined(separator: " ").localizedCaseInsensitiveContains(filter) {
                            DisclosureGroup(entry.name ?? entry.hardware ?? entry.model ?? entry.beaconId ?? "Objekt") {
                                Text(entry.reason ?? "Kein Grund mitgeliefert").font(.footnote)
                                if let model = entry.model { LabeledContent("Modell", value: model) }
                                if let ts = entry.pairedAt { Text(Date(timeIntervalSince1970: ts), style: .date) }
                                if let id = entry.beaconId { Text(id).font(.caption.monospaced()).textSelection(.enabled) }
                            }
                        }
                    }
                }
            }
            Section("Geteilte AirTags") {
                Text("Dauerhafte Freigaben bleiben in „Wo ist?“ unter „Objekte“. Die aktuelle Importschnittstelle liefert dafür keinen vollständigen Tracker.")
                NavigationLink("Apple-Standortlink öffnen") { SharedItemsView() }
            }
        }
        .searchable(text: $filter, prompt: "Name, Modell oder Kennung")
        .navigationTitle("Importdetails").navigationBarTitleDisplayMode(.inline)
    }
}

struct AccessoryInfo: View {
    let item: KeychainCandidate
    var body: some View {
        Form {
            Section("Zubehör") {
                LabeledContent("Name", value: item.title)
                if let hardware = item.hardware { LabeledContent("Gerätetyp", value: hardware) }
                if let model = item.model, !model.isEmpty { LabeledContent("Modell", value: model) }
                if let serial = item.serialNumber { LabeledContent("Seriennummer", value: serial).textSelection(.enabled) }
                if let t = item.pairedAt {
                    LabeledContent("Gekoppelt", value: Date(timeIntervalSince1970: t).formatted(date: .long, time: .shortened))
                }
            }
            Section("FindMy Ultra") {
                LabeledContent("Status", value: item.isImported ? "Importiert" : "Verfügbar")
                if let name = item.existingName { LabeledContent("Gespeichert als", value: name) }
                LabeledContent("Schnelle Ortung", value: item.hasAlignment == true ? "Verfügbar" : "Unbekannt")
            }
            Section("Objektkennung") { Text(item.id).font(.footnote.monospaced()).textSelection(.enabled) }
        }.navigationTitle("Objektdetails").navigationBarTitleDisplayMode(.inline)
    }
}

private struct AppleItemLink: Identifiable, Codable {
    var id = UUID()
    let title: String
    let url: URL
    let created: Date
    static func validate(_ string: String) -> URL? {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host?.lowercased() == "find.apple.com",
              url.user == nil, url.password == nil, url.port == nil,
              ["/item", "/item/", "/cn/item"].contains(url.path),
              !(url.query ?? "").isEmpty || !(url.fragment ?? "").isEmpty else { return nil }
        return url
    }
}

private struct AppleItemBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct SharedItemsView: View {
    @State private var links: [AppleItemLink] = []
    @State private var active: AppleItemLink?
    @State private var title = ""
    @State private var address = ""
    @State private var error: String?
    private let account = "sharedItemLinks.v1"

    var body: some View {
        Form {
            Section {
                Text("Von anderen Personen dauerhaft geteilte AirTags siehst du nach Annahme der Einladung in „Wo ist?“ unter „Objekte“.")
                Link("Anleitung von Apple", destination: URL(string: "https://support.apple.com/de-de/guide/iphone/iph419cc5f28/ios")!)
            } header: { Label("Mit mir geteilt", systemImage: "person.2.fill") }
            Section {
                TextField("Bezeichnung, z. B. Reisekoffer", text: $title)
                SecureField("https://find.apple.com/item?…", text: $address)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                Button("Link sichern und öffnen") { add() }.disabled(address.isEmpty)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            } header: { Label("Objektstandort per Link", systemImage: "link") }
            footer: {
                Text("Für zeitlich begrenzte Links aus „Objektstandort teilen“. Apple zeigt den Standort in einer Webansicht und kann eine Anmeldung verlangen. Links enden spätestens sieben Tage nach Erstellung. Die App speichert sie im lokalen Schlüsselbund und sendet sie nicht an deinen Server.")
            }
            if !links.isEmpty {
                Section("Gespeicherte Links") {
                    ForEach(links) { item in
                        Button { active = item } label: {
                            VStack(alignment: .leading) {
                                Label(item.title, systemImage: "airtag")
                                Text("Hinzugefügt " + item.created.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.onDelete { offsets in
                        var updated = links
                        updated.remove(atOffsets: offsets)
                        save(updated)
                    }
                }
            }
        }
        .navigationTitle("Geteilte AirTags").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let text = Keychain.get(account),
               let stored = try? JSONDecoder().decode([AppleItemLink].self, from: Data(text.utf8)) {
                links = stored.filter { AppleItemLink.validate($0.url.absoluteString) != nil }
            }
        }
        .sheet(item: $active) { item in AppleItemBrowser(url: item.url).ignoresSafeArea() }
    }

    private func add() {
        guard let url = AppleItemLink.validate(address) else {
            error = "Bitte den vollständigen Apple-Link für den Objektstandort einfügen."
            return
        }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = AppleItemLink(title: name.isEmpty ? "Geteiltes Objekt" : name, url: url, created: Date())
        save([item] + links.filter { $0.url != url })
        if error == nil { active = item; address = ""; title = "" }
    }

    private func save(_ items: [AppleItemLink]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        let value = String(decoding: data, as: UTF8.self)
        Keychain.set(value, for: account)
        guard Keychain.get(account) == value else { error = "Speichern im Schlüsselbund fehlgeschlagen."; return }
        links = items
        error = nil
    }
}

struct SharedItemButton: View {
    @State private var open = false
    var body: some View {
        Button { open = true } label: { Label("Geteilte AirTags", systemImage: "airtag.radiowaves.forward") }
            .buttonStyle(.glass)
            .sheet(isPresented: $open) {
                NavigationStack {
                    SharedItemsView().toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Fertig") { open = false } }
                    }
                }
            }
    }
}
