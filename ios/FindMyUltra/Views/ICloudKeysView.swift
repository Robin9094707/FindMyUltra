import SwiftUI

/// „AirTags aus iCloud holen“ – liest die Schlüssel direkt aus dem iCloud-Konto (ohne Mac)
/// und importiert die ausgewählten als Objekte. Der Ablauf läuft komplett auf dem Server
/// (nach dem Vorbild von OpenTagViewer); die App zeigt nur den jeweiligen Schritt an.
struct ICloudKeysView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var status: KeychainStatus?
    @State private var appleID = ""
    @State private var password = ""
    @State private var code = ""
    @State private var passcode = ""
    @State private var selected: Set<String> = []
    @State private var names: [String: String] = [:]
    @State private var busy = false
    @State private var message: String?
    @State private var lastState = ""
    @State private var confirmForget = false
    var showsDone = false

    var body: some View {
        Form {
            if let s = status {
                switch s.state {
                case "installing", "running": progress(s)
                case "waiting": waiting(s)
                case "ready": selection(s)
                default: start(s)
                }
            } else {
                Section { HStack { Spacer(); ProgressView(); Spacer() } }
            }
            if let message {
                Section { Text(message).font(.footnote) }
            }
        }
        .navigationTitle("AirTags aus iCloud")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        .disabled(busy)
        .animation(.smooth, value: status?.state)
        .task { await pollLoop() }
        .safeAreaInset(edge: .bottom) { importBar }
        .confirmationDialog("Geräte-Identität zurücksetzen?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Zurücksetzen", role: .destructive) { Task { await forget() } }
        } message: {
            Text("Beim nächsten Abruf meldet sich der Server als neuer Mac an. Das erzeugt einen weiteren Eintrag in deiner Apple-Geräteliste. Nur nötig, wenn die Anmeldung dauerhaft scheitert.")
        }
    }

    // MARK: Start

    @ViewBuilder
    private func start(_ s: KeychainStatus) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "key.icloud.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: .rect(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ohne Mac importieren").font(.headline)
                        Text("Schlüssel direkt aus deinem iCloud-Schlüsselbund lesen").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                step("1", "Mit deiner Apple-ID anmelden (mit 2FA-Code)")
                step("2", "Gerät wählen und dessen Code eingeben (iPhone-PIN oder Mac-Passwort)")
                step("3", "AirTags auswählen – sie erscheinen sofort in der App")
            }
            .padding(.vertical, 4)
        }

        if let e = s.error {
            Section {
                Label {
                    Text(e).font(.footnote)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            } header: { Text("Letzter Versuch") }
        }

        Section {
            TextField("Apple-ID (E-Mail)", text: $appleID)
                .textContentType(.username).keyboardType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField(usesSavedPassword(s) ? "Passwort (leer = vom Server)" : "Passwort", text: $password)
                .textContentType(.password)
            Button {
                Task { await begin() }
            } label: {
                Label(s.demo == true ? "Demo starten" : "Aus iCloud abrufen", systemImage: "arrow.down.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(appleID.trimmingCharacters(in: .whitespaces).isEmpty || (password.isEmpty && !usesSavedPassword(s)))
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } header: {
            Text("Apple-Account")
        } footer: {
            Text("Das Konto, in dem deine AirTags registriert sind. Die Daten gehen nur an deinen eigenen Server und werden dort nicht gespeichert.")
        }

        Section {
            info("macbook", "Der Server meldet sich als emulierter Mac an. In deiner Apple-Geräteliste erscheint ein „MacBook Pro“ mit Seriennummer 0PENTAGX… – das ist FindMy Ultra. Entfernen jederzeit unter account.apple.com.")
            info("lock.shield", "Nur lesend: Es wird nichts in deinem Konto geändert, kein Gerät dem Schlüsselbund hinzugefügt.")
            info("airtag", "Geteilte AirTags enthalten keine Schlüssel – nur eigene lassen sich übernehmen.")
            if s.installed != true && s.demo != true {
                info("arrow.down.app", "Beim ersten Mal lädt der Server einmalig die nötigen Bausteine (ca. 50 MB, 1–3 Minuten).")
            }
        } header: {
            Text("Gut zu wissen")
        } footer: {
            Text("Basiert auf OpenTagViewer (wanderdev0/OpenTagViewer) und FindMy.py.")
        }

        if s.demo != true {
            Section {
                Button("Geräte-Identität zurücksetzen", role: .destructive) { confirmForget = true }
            }
        }
    }

    private func usesSavedPassword(_ s: KeychainStatus) -> Bool {
        guard s.savedPassword == true, let saved = s.savedAppleId else { return false }
        return saved.caseInsensitiveCompare(appleID.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(n).font(.caption.bold()).frame(width: 20, height: 20)
                .background(Color.accentColor.opacity(0.18), in: .circle)
            Text(text).font(.subheadline)
        }
    }

    private func info(_ icon: String, _ text: String) -> some View {
        Label {
            Text(text).font(.footnote)
        } icon: {
            Image(systemName: icon).foregroundStyle(.secondary)
        }
    }

    // MARK: Fortschritt

    @ViewBuilder
    private func progress(_ s: KeychainStatus) -> some View {
        Section {
            VStack(spacing: 16) {
                ProgressView().controlSize(.large)
                Text(s.text ?? "Bitte warten …")
                    .font(.subheadline).multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                if s.state == "installing" {
                    Text("Einmalige Einrichtung auf dem Server").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        }
        cancelSection
    }

    private var cancelSection: some View {
        Section {
            Button("Abbrechen", role: .destructive) { Task { await cancel() } }
        }
    }

    // MARK: Eingaben

    @ViewBuilder
    private func waiting(_ s: KeychainStatus) -> some View {
        let need = s.need
        switch need?.what ?? "" {
        case "factor":
            Section {
                ForEach(Array((need?.options ?? []).enumerated()), id: \.offset) { i, o in
                    Button {
                        Task { await answer(i) }
                    } label: {
                        Label(factorLabel(o.label), systemImage: o.label.lowercased().contains("sms") ? "message.fill" : "iphone.gen3")
                    }
                }
            } header: {
                Text("Wie soll Apple den Code senden?")
            }
        case "code":
            Section {
                if let e = need?.error { errorRow(e) }
                TextField("6-stelliger Code", text: $code)
                    .textContentType(.oneTimeCode).keyboardType(.numberPad)
                    .font(.title2.monospacedDigit())
                Button("Bestätigen") {
                    let c = code.trimmingCharacters(in: .whitespaces)
                    code = ""
                    Task { await answer(["code": c]) }
                }
                .disabled(code.trimmingCharacters(in: .whitespaces).count < 6)
                if need?.error != nil {
                    Button("Neuen Code senden") { Task { await answer(["resend": true]) } }
                }
            } header: {
                Text("Zwei-Faktor-Code")
            } footer: {
                Text("Der Code erscheint auf deinem iPhone, iPad oder Mac (ggf. zuerst „Erlauben“ tippen) bzw. per SMS.")
            }
        case "credentials":
            Section {
                if let e = need?.error { errorRow(e) }
                TextField("Apple-ID (E-Mail)", text: $appleID)
                    .textContentType(.username).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Passwort", text: $password).textContentType(.password)
                Button("Erneut anmelden") {
                    let body: [String: Any] = ["apple_id": appleID.trimmingCharacters(in: .whitespaces), "password": password]
                    password = ""
                    Task { await answer(body) }
                }
                .disabled(appleID.isEmpty || password.isEmpty)
            } header: {
                Text("Versuch \(need?.attempt ?? 2) von \(need?.max ?? 3)")
            } footer: {
                Text("Apple sperrt Konten nach zu vielen Fehlversuchen. Bitte die Daten genau prüfen.")
            }
        case "device":
            Section {
                ForEach(Array((need?.options ?? []).enumerated()), id: \.offset) { i, o in
                    Button {
                        Haptics.light()
                        Task { await answer(i) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: deviceIcon(o.model ?? o.label))
                                .font(.title2).frame(width: 36)
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(o.name ?? o.label).font(.headline).foregroundStyle(.primary)
                                Text([o.model, o.serial.map { "SN \($0)" }].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                                if let d = o.date {
                                    Text("Schlüsselbund gesichert \(Date(timeIntervalSince1970: d).formatted(date: .abbreviated, time: .omitted))")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                    }
                }
            } header: {
                Text("Von welchem Gerät kennst du den Code?")
            } footer: {
                Text("Mit dem Bildschirm-Code dieses Geräts (iPhone/iPad-PIN oder Mac-Anmeldepasswort) wird dein iCloud-Schlüsselbund entsperrt – nicht mit dem Apple-ID-Passwort.")
            }
        case "passcode":
            Section {
                if let d = need?.device {
                    Label(d, systemImage: deviceIcon(d)).font(.subheadline)
                }
                if let e = need?.error { errorRow(e) }
                SecureField("Gerätecode / Mac-Passwort", text: $passcode)
                    .textContentType(.password)
                    .font(.title3)
                Button("Schlüsselbund entsperren") {
                    let p = passcode
                    passcode = ""
                    Task { await answer(p) }
                }
                .disabled(passcode.isEmpty)
            } header: {
                Text("Code eingeben · Versuch \(need?.attempt ?? 1) von \(need?.max ?? 3)")
            } footer: {
                Text("Die Zahl der Versuche ist bei Apple begrenzt. Der Code wird nur einmal weitergereicht und nicht gespeichert.")
            }
        default:
            Section { Text("Unbekannter Schritt: \(need?.what ?? "–")") }
        }
        cancelSection
    }

    private func errorRow(_ e: String) -> some View {
        Label {
            Text(e).font(.footnote)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        }
    }

    private func factorLabel(_ s: String) -> String {
        if s == "a trusted device" { return "Vertrauenswürdiges Gerät" }
        if s.hasPrefix("SMS to ") { return "SMS an " + s.dropFirst(7) }
        return s
    }

    private func deviceIcon(_ s: String) -> String {
        let l = s.lowercased()
        if l.contains("mac") { return "laptopcomputer" }
        if l.contains("ipad") { return "ipad" }
        if l.contains("watch") { return "applewatch" }
        return "iphone"
    }

    // MARK: Auswahl

    @ViewBuilder
    private func selection(_ s: KeychainStatus) -> some View {
        let cands = s.candidates ?? []
        let open = cands.filter { !$0.isImported }
        Section {
            if cands.isEmpty {
                ContentUnavailableView("Keine AirTags gefunden", systemImage: "airtag",
                                       description: Text("In diesem Konto wurden keine eigenen AirTags oder Zubehörteile mit Schlüsseln gefunden."))
            }
            ForEach(cands) { c in
                candidateRow(c)
            }
        } header: {
            HStack {
                Text("\(cands.count) gefunden")
                Spacer()
                if !open.isEmpty {
                    Button(selected.count == open.count ? "Keine" : "Alle") {
                        Haptics.selection()
                        selected = selected.count == open.count ? [] : Set(open.map(\.id))
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
        } footer: {
            if let exp = s.expiresAt {
                Text("Die Schlüssel liegen nur im Arbeitsspeicher des Servers und verfallen \(Date(timeIntervalSince1970: exp), style: .relative).")
            }
        }

        if let imp = s.imported, !imp.isEmpty {
            Section("Importiert") {
                ForEach(imp, id: \.id) { a in
                    Label(a.name + (a.new ? "" : " (aktualisiert)"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
        }

        let skipped = s.skipped ?? []
        if !skipped.isEmpty || (s.undecryptable ?? 0) > 0 {
            Section {
                DisclosureGroup("Übersprungen (\(skipped.count + (s.undecryptable ?? 0)))") {
                    ForEach(Array(skipped.enumerated()), id: \.offset) { _, k in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(k.reason ?? "–").font(.footnote)
                            if let b = k.beaconId { Text(b).font(.caption2.monospaced()).foregroundStyle(.secondary) }
                        }
                    }
                    if let u = s.undecryptable, u > 0 {
                        Text("\(u) Einträge ließen sich nicht entschlüsseln (z. B. Einträge anderer Personen).")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Eigene iPhones, Macs usw. haben keinen privaten Schlüssel und werden über „Geräte“ (iCloud-Online-Ortung) angezeigt.")
            }
        }

        Section {
            Button("Neu abrufen") { Task { await cancel() } }
            if showsDone {
                Button("Fertig") { dismiss() }
            }
        }
    }

    @ViewBuilder
    private func candidateRow(_ c: KeychainCandidate) -> some View {
        let isOn = selected.contains(c.id)
        VStack(alignment: .leading, spacing: 8) {
            Button {
                guard !c.isImported else { return }
                Haptics.selection()
                if isOn { selected.remove(c.id) } else { selected.insert(c.id) }
            } label: {
                HStack(spacing: 12) {
                    Text(c.emoji ?? (c.isAirPods ? "🎧" : "🏷️"))
                        .font(.system(size: 26))
                        .frame(width: 46, height: 46)
                        .background(Color(.tertiarySystemFill), in: .circle)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.title).font(.headline).foregroundStyle(.primary).lineLimit(1)
                        Text([c.hardware, c.serialNumber.map { "SN \($0)" }].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        HStack(spacing: 6) {
                            if let p = c.pairedAt {
                                Text("gekoppelt \(Date(timeIntervalSince1970: p).formatted(date: .abbreviated, time: .omitted))")
                            }
                            if c.hasAlignment == true {
                                Text("· schnelle Ortung").foregroundStyle(.green)
                            }
                        }
                        .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if c.isImported {
                        Text(c.existingCategory == "apple_device" ? "Gerät" : "Importiert")
                            .font(.caption2.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.green.opacity(0.18), in: .capsule).foregroundStyle(.green)
                    } else {
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
            }
            .buttonStyle(.plain)
            if isOn && c.name == nil {
                TextField("Name vergeben", text: Binding(get: { names[c.id] ?? "" }, set: { names[c.id] = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .font(.subheadline)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var importBar: some View {
        if status?.state == "ready", !selected.isEmpty {
            Button {
                Task { await importSelected() }
            } label: {
                Label("\(selected.count) importieren", systemImage: "square.and.arrow.down.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Server

    private func pollLoop() async {
        await reload()
        if appleID.isEmpty, let saved = status?.savedAppleId { appleID = saved }
        while !Task.isCancelled {
            let active = status?.isActive ?? false
            try? await Task.sleep(for: .seconds(active ? 1 : 4))
            await reload()
        }
    }

    private func reload() async {
        guard let api = model.api else { return }
        if let s: KeychainStatus = try? await api.get("/api/icloud-keys") { apply(s) }
    }

    private func apply(_ s: KeychainStatus) {
        if s.state != lastState {
            if s.state == "ready" {
                selected = Set((s.candidates ?? []).filter { !$0.isImported }.map(\.id))
                Haptics.success()
            } else if s.state == "waiting" {
                Haptics.soft()
            } else if s.state == "error" {
                Haptics.warning()
            }
            lastState = s.state
        }
        status = s
    }

    private func run(_ op: () async throws -> Void) async {
        busy = true; message = nil
        defer { busy = false }
        do { try await op() } catch {
            Haptics.warning()
            message = "❌ \(error.localizedDescription)"
        }
    }

    private func begin() async {
        await run {
            let body: [String: Any] = ["apple_id": appleID.trimmingCharacters(in: .whitespaces), "password": password]
            let s: KeychainStatus = try await model.api!.send("POST", "/api/icloud-keys/start", json: body, timeout: 60)
            password = ""
            apply(s)
        }
    }

    private func answer(_ value: Any) async {
        await run {
            let s: KeychainStatus = try await model.api!.send("POST", "/api/icloud-keys/answer", json: ["answer": value])
            apply(s)
        }
    }

    private func cancel() async {
        await run {
            let s: KeychainStatus = try await model.api!.send("POST", "/api/icloud-keys/cancel")
            selected = []; names = [:]
            apply(s)
        }
    }

    private func forget() async {
        await run {
            let s: KeychainStatus = try await model.api!.send("POST", "/api/icloud-keys/forget")
            apply(s)
            message = "Geräte-Identität zurückgesetzt."
        }
    }

    private func importSelected() async {
        let ids = Array(selected)
        var named: [String: String] = [:]
        for (k, v) in names where selected.contains(k) && !v.trimmingCharacters(in: .whitespaces).isEmpty {
            named[k] = v.trimmingCharacters(in: .whitespaces)
        }
        await run {
            let r: KeychainImportResult = try await model.api!.send("POST", "/api/icloud-keys/import",
                                                                     json: ["ids": ids, "names": named], timeout: 60)
            if let s = r.status { status = s }
            selected = []
            let added = r.added ?? []
            let failed = (r.errors ?? []).map { "❌ \($0.name ?? $0.id ?? "?"): \($0.error)" }
            if !added.isEmpty {
                Haptics.success()
                model.showToast("\(added.count) AirTag(s) importiert")
            }
            message = failed.isEmpty ? nil : failed.joined(separator: "\n")
            await model.reloadDevices()
        }
    }
}
