import SwiftUI

struct TrackerFolder: Identifiable, Codable, Hashable {
    var id = UUID().uuidString
    var name: String
    var members: [String] = []
}

struct HomeLayout: Codable, Hashable {
    var revision = 0
    var pins: [String] = []
    var folders: [TrackerFolder] = []

    mutating func toggle(_ key: String, folder: String? = nil) {
        if let folder {
            guard let index = folders.firstIndex(where: { $0.id == folder }) else { return }
            if folders[index].members.contains(key) { folders[index].members.removeAll { $0 == key } }
            else { folders[index].members.append(key) }
        } else if pins.contains(key) { pins.removeAll { $0 == key } }
        else { pins.append(key) }
    }
}

extension AppModel {
    func busy(_ key: String) -> Bool {
        if key.hasPrefix("apple:") {
            return isRefreshingApple && (refreshingDevice == nil || refreshingDevice == String(key.dropFirst(6)))
        }
        return isRefreshing && (refreshingItem == nil || refreshingItem == String(key.dropFirst(5)))
    }

    func acceptDashboard(_ value: HomeLayout) {
        guard !dashboardReady || value.revision >= dashboard.revision else { return }
        dashboard = value
        dashboardReady = true
    }

    func loadDashboard() async {
        guard let api else { return }
        if let result: HomeLayout = try? await api.get("/api/dashboard"), self.api === api {
            acceptDashboard(result)
        }
    }

    func changeHome(_ edit: (inout HomeLayout) -> Void) {
        guard let api, dashboardReady, !savingDashboard else {
            showToast(savingDashboard ? "Speichern läuft …" : "Server 1.15 verbinden und Start neu laden")
            return
        }
        var copy = dashboard
        edit(&copy)
        guard copy != dashboard else { return }
        savingDashboard = true
        Task {
            defer { savingDashboard = false }
            do {
                let value: HomeLayout = try await api.sendEncodable("PUT", "/api/dashboard", body: copy)
                guard self.api === api else { return }
                acceptDashboard(value)
                Haptics.success()
            } catch {
                guard self.api === api else { return }
                await loadDashboard()
                showToast(error.localizedDescription)
            }
        }
    }

    var homeEntries: [HomeEntry] {
        items.map { d in
            HomeEntry(id: "item:" + d.id, name: d.name, glyph: d.symbol, tint: d.tint,
                      date: position(d)?.date, battery: d.battery.map { BatteryLevel.label($0) },
                      low: ["low", "critical"].contains(d.battery ?? ""), guarded: d.isGuarded,
                      lost: d.lost.enabled, network: d.net.label)
        } + appleDevices.map { a in
            HomeEntry(id: "apple:" + a.id, name: a.name, glyph: a.symbol, tint: .blue,
                      date: a.best?.date, battery: a.batteryText, low: (a.batteryLevel ?? 1) <= 0.2,
                      guarded: false, lost: false, network: "Apple")
        }
    }
}

struct HomeEntry: Identifiable {
    let id: String
    let name: String
    let glyph: String
    let tint: Color
    let date: Date?
    let battery: String?
    let low: Bool
    let guarded: Bool
    let lost: Bool
    let network: String
    var apple: Bool { id.hasPrefix("apple:") }
    var trackerID: String { String(id.dropFirst(apple ? 6 : 5)) }
}

struct SearchSpinner: View {
    @Environment(AppModel.self) private var model
    let key: String
    var body: some View {
        if model.busy(key) {
            ProgressView().controlSize(.small).tint(.green).accessibilityLabel("Standort wird aktualisiert")
        }
    }
}

struct OrganizeActions: View {
    @Environment(AppModel.self) private var model
    let key: String
    var body: some View {
        let pinned = model.dashboard.pins.contains(key)
        Button { model.changeHome { $0.toggle(key) } } label: {
            Label(pinned ? "Von Start entfernen" : "Zu Start hinzufügen", systemImage: pinned ? "star.slash" : "star")
        }
        ForEach(model.dashboard.folders) { folder in
            Button { model.changeHome { $0.toggle(key, folder: folder.id) } } label: {
                Label(folder.name, systemImage: folder.members.contains(key) ? "checkmark.circle.fill" : "folder")
            }
        }
    }
}

struct OrganizeBar: View {
    @Environment(AppModel.self) private var model
    let key: String
    var body: some View {
        HStack {
            let pinned = model.dashboard.pins.contains(key)
            Button { model.changeHome { $0.toggle(key) } } label: {
                Label(pinned ? "Auf Start" : "Zu Start", systemImage: pinned ? "star.fill" : "star")
            }.tint(pinned ? Color.orange : Color.blue)
            Menu {
                if model.dashboard.folders.isEmpty { Text("Lege unter Start einen Ordner an.") }
                else { OrganizeActions(key: key) }
            } label: {
                let count = model.dashboard.folders.filter { $0.members.contains(key) }.count
                Label(count == 0 ? "Ordner" : "Ordner · \(count)", systemImage: "folder")
            }
        }.buttonStyle(.glass).font(.subheadline).disabled(model.savingDashboard)
    }
}

private struct HomeCard: View {
    @Environment(AppModel.self) private var model
    let entry: HomeEntry
    var body: some View {
        Button {
            if entry.apple { model.openApple(entry.trackerID) } else { model.openDevice(entry.trackerID) }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Group {
                        if entry.apple { Image(systemName: entry.glyph).foregroundStyle(entry.tint) }
                        else { Text(entry.glyph) }
                    }.font(.title2).frame(width: 38, height: 38).background(entry.tint.opacity(0.14), in: Circle())
                    Spacer()
                    if entry.guarded { Image(systemName: "shield.fill").foregroundStyle(.green) }
                    if entry.lost { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                    SearchSpinner(key: entry.id)
                }
                Text(entry.name).font(.headline).lineLimit(1)
                if let date = entry.date { AgeText(date: date).font(.subheadline) }
                else { Text("Kein Standort").font(.subheadline).foregroundStyle(.secondary) }
                HStack(spacing: 4) {
                    if let battery = entry.battery {
                        Image(systemName: entry.low ? "battery.25percent" : "battery.75percent")
                        Text(battery)
                    } else { Text("Akku unbekannt") }
                }.lineLimit(1).font(.caption).foregroundStyle(entry.low ? Color.orange : Color.secondary)
                Text(entry.network).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .glassEffect(.regular.tint(entry.tint.opacity(0.06)).interactive(), in: .rect(cornerRadius: 24))
        }.buttonStyle(.plain)
        .contextMenu {
            Button {
                Task {
                    if entry.apple { await model.refreshApple(entry.trackerID) }
                    else if let d = model.device(entry.trackerID) { await model.locate(d) }
                }
            } label: { Label("Orten", systemImage: "location") }
            OrganizeActions(key: entry.id)
        }
    }
}

private struct HomeEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folderID: String?
    @State var revision: Int
    @State var name: String
    @State var selection: [String]
    @State private var query = ""
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            List {
                if folderID != nil { TextField("Ordnername", text: $name) }
                Section("Auswahl · Zum Sortieren ziehen") {
                    ForEach(selection, id: \.self) { key in
                        Button {
                            selection.removeAll { $0 == key }
                        } label: {
                            Label(model.homeEntries.first { $0.id == key }?.name ?? "Nicht verfügbar", systemImage: "minus.circle.fill")
                        }.tint(.red)
                    }.onMove { selection.move(fromOffsets: $0, toOffset: $1) }
                }
                Section("Hinzufügen") {
                    ForEach(model.homeEntries.filter { !selection.contains($0.id) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }) { d in
                        Button { selection.append(d.id) } label: {
                            Label(d.name + " · " + d.network, systemImage: "plus.circle.fill")
                        }
                    }
                }
                if let folderID, model.dashboard.folders.contains(where: { $0.id == folderID }) {
                    Button("Ordner löschen", role: .destructive) { confirmDelete = true }
                }
            }
            .environment(\.editMode, .constant(.active))
            .searchable(text: $query, prompt: "Tracker suchen")
            .navigationTitle(folderID == nil ? "Start bearbeiten" : "Ordner bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { save() }
                        .disabled(model.savingDashboard || (folderID != nil && !(1...60).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count)))
                }
            }
            .confirmationDialog("Nur den Ordner löschen? Alle Tracker bleiben erhalten.", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Ordner löschen", role: .destructive) { save(delete: true) }
            }
        }
    }

    private func save(delete: Bool = false) {
        guard model.dashboard.revision == revision else {
            dismiss()
            model.showToast("Auf einem anderen Gerät geändert. Bitte erneut öffnen.")
            return
        }
        model.changeHome { layout in
            if let folderID {
                let folder = TrackerFolder(id: folderID, name: name, members: selection)
                if delete { layout.folders.removeAll { $0.id == folderID } }
                else if let i = layout.folders.firstIndex(where: { $0.id == folderID }) { layout.folders[i] = folder }
                else { layout.folders.append(folder) }
            } else { layout.pins = selection }
        }
        dismiss()
    }
}

struct TrackerHome: View {
    @Environment(AppModel.self) private var model
    @State private var editor: TrackerFolder?
    @State private var selected: String?
    @State private var showPeople = false
    private var folder: TrackerFolder? { model.dashboard.folders.first { $0.id == selected } }
    private var entries: [HomeEntry] {
        let all = model.homeEntries
        return (folder?.members ?? model.dashboard.pins).compactMap { key in all.first { $0.id == key } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(folder?.name ?? "Start").font(.title.bold()).lineLimit(1)
                    Spacer()
                    if model.savingDashboard { ProgressView() }
                    Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Alle orten").disabled(model.isRefreshing || model.isRefreshingApple)
                    Button { edit() } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Auswahl bearbeiten").disabled(!model.dashboardReady)
                }.buttonStyle(.glass)
                folders
                if !model.dashboardReady {
                    Button("Server 1.15 verbinden · Erneut laden") { Task { await model.loadDashboard() } }
                } else if entries.isEmpty {
                    Button { edit() } label: {
                        Label("Tracker auswählen", systemImage: "plus.circle.fill").frame(maxWidth: .infinity).padding()
                    }.buttonStyle(.glassProminent)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 144), spacing: 12)], spacing: 12) {
                        ForEach(entries) { entry in HomeCard(entry: entry) }
                    }
                }
                hints
                SharedItemButton()
                Button {
                    if let url = URL(string: "fmf1://") {
                        UIApplication.shared.open(url, options: [:]) { success in
                            if !success { showPeople = true }
                        }
                    }
                } label: { Label("Personen in „Wo ist?“ öffnen", systemImage: "person.2.fill") }
                .buttonStyle(.glass)
            }.padding(16)
        }
        .refreshable { await refresh() }
        .task { await model.loadDashboard() }
        .sheet(item: $editor) { draft in
            HomeEditor(folderID: draft.id.isEmpty ? nil : draft.id, revision: model.dashboard.revision,
                       name: draft.name, selection: draft.members)
        }
        .alert("Personen", isPresented: $showPeople) {
            Button("OK") {}
        } message: { Text("Öffne „Wo ist?“ und wähle „Personen“, um Live-Standorte und Freigaben zu verwalten.") }
    }

    private var folders: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                Button { selected = nil } label: { Label("Favoriten", systemImage: "star.fill") }
                    .tint(folder == nil ? Color.orange : Color.secondary)
                ForEach(model.dashboard.folders) { f in
                    Button { selected = f.id } label: { Label(f.name, systemImage: "folder.fill") }
                        .tint(selected == f.id ? Color.blue : Color.secondary)
                        .contextMenu { Button("Bearbeiten") { editor = f } }
                }
                Button { editor = TrackerFolder(name: "") } label: { Label("Neuer Ordner", systemImage: "folder.badge.plus") }
            }.buttonStyle(.glass).disabled(!model.dashboardReady)
        }
    }

    private var hints: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Hinweise", systemImage: "bell.badge").font(.headline)
            let low = entries.filter { $0.low }
            if !low.isEmpty {
                Text("Akku schwach · " + low.map(\.name).joined(separator: ", ")).foregroundStyle(.orange)
            }
            let guards = entries.filter { $0.guarded }.count
            if guards > 0 { Label("\(guards) unter Wache", systemImage: "shield.fill").foregroundStyle(.green) }
            if model.notifications.isEmpty { Text("Keine Meldungen").foregroundStyle(.secondary) }
            ForEach(model.notifications.prefix(3)) { note in
                Button { model.section = .alerts; model.unreadAlerts = 0 } label: {
                    HStack {
                        Text(note.title).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer()
                        Text(note.date, style: .relative).font(.caption).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
            }
        }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private func edit() { editor = folder ?? TrackerFolder(id: "", name: "", members: model.dashboard.pins) }

    private func refresh() async {
        async let items = model.refresh()
        async let devices: Void = model.refreshApple()
        _ = await (items, devices)
        await model.loadDashboard()
        await model.reloadNotifications()
    }
}
