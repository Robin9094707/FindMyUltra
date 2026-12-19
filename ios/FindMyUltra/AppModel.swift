import Foundation
import SwiftUI
import UIKit
import Observation
import Security
import UserNotifications
import CoreLocation
import MapKit

enum SheetSection: String, CaseIterable, Identifiable {
    case home, items, devices, alerts, me
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "Start"
        case .items: "Objekte"
        case .devices: "Geräte"
        case .alerts: "Mitteilungen"
        case .me: "Ich"
        }
    }
    var short: String {
        switch self {
        case .home: "Start"
        case .items: "Objekte"
        case .devices: "Geräte"
        case .alerts: "Alarme"
        case .me: "Ich"
        }
    }
    var icon: String {
        switch self {
        case .home: "house.fill"
        case .items: "circle.grid.2x2.fill"
        case .devices: "iphone.gen3"
        case .alerts: "bell.fill"
        case .me: "person.crop.circle.fill"
        }
    }
}
struct DeviceRoute: Hashable, Codable {
    let id: String
    var apple: Bool = false
    var recording: Bool = false
}

enum CircleMode: String, CaseIterable, Identifiable {
    case off, selected, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: "Aus"
        case .selected: "Auswahl"
        case .all: "Alle"
        }
    }
}

extension PresentationDetent {
    static let peek = PresentationDetent.height(150)
}

@MainActor
@Observable
final class AppModel {
    // Verbindung
    var serverURLString: String = UserDefaults.standard.string(forKey: "serverURL") ?? ""
    var isConnected: Bool = false
    var isBooting: Bool = true
    var liveConnected: Bool = false
    var api: APIClient?

    // Daten
    var devices: [Device] = []
    var items: [Device] { devices.filter(\.isItem) }
    var appleDevices: [AppleDevice] = []
    var onlineStatus: OnlineStatus?
    var focusedAppleID: String?
    var isRefreshingApple = false
    var showAppleOnMap: Bool = UserDefaults.standard.object(forKey: "showAppleOnMap") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showAppleOnMap, forKey: "showAppleOnMap") }
    }
    private var appleReloadTask: Task<Void, Never>?
    private var statusReloadTask: Task<Void, Never>?

    /// Netz-Filter (Apple, Google, Samsung) für Karte und Objektliste.
    var networkFilter: Set<TrackerNetwork> = {
        let raw = UserDefaults.standard.stringArray(forKey: "networkFilter") ?? TrackerNetwork.allCases.map(\.rawValue)
        let set = Set(raw.compactMap(TrackerNetwork.init(rawValue:)))
        return set.isEmpty ? Set(TrackerNetwork.allCases) : set
    }() {
        didSet { UserDefaults.standard.set(networkFilter.map(\.rawValue), forKey: "networkFilter") }
    }

    // Aufzeichnungen (Standortverlauf von Apple-Geräten)
    var recordings: [String: [Recording]] = [:]
    var focusedRecordingID: Int?
    var recording: Recording?
    private var recordingReloadTask: Task<Void, Never>?

    /// Farbe der aktuell angezeigten Spur (Objekt-Verlauf oder Aufzeichnung).
    var trackTint: Color? {
        if let id = focusedID, let d = device(id) { return d.tint }
        if focusedRecordingID != nil { return .blue }
        return nil
    }

    func loadRecordings(_ aid: String) async {
        guard let api else { return }
        if let r: RecordingsEnvelope = try? await api.get("/api/apple-devices/\(APIClient.seg(aid))/sessions") {
            recordings[aid] = r.sessions
        }
    }

    func openRecording(_ id: Int) {
        Haptics.selection()
        sheetPath.append(DeviceRoute(id: String(id), recording: true))
        if detent == .peek { detent = .medium }
    }

    func loadRecording(_ sid: Int, fit: Bool) async {
        guard let api else { return }
        focusedID = nil
        focusedRecordingID = sid
        guard let r: RecordingPoints = try? await api.get("/api/sessions/\(sid)/points"),
              focusedRecordingID == sid else { return }
        let wasAtEnd = cursor == nil || cursor == track.count - 1
        onlinePointCount = r.points.reduce(0) { $0 + ($1.isOnline ? 1 : 0) }
        recording = r.session
        track = r.points
        withAnimation(.smooth) {
            stays = r.stays
            places = r.places
            totalStayTime = r.totalStayTime
        }
        historyVisible = true
        if fit || wasAtEnd { cursor = r.points.isEmpty ? nil : r.points.count - 1 }
        if fit { fitTrack() }
    }

    func leaveRecording() {
        focusedRecordingID = nil
        recording = nil
        track = []; cursor = nil
        stays = []; places = []; totalStayTime = 0; selectedStayID = nil
        historyVisible = false
    }

    func scheduleRecordingReload() {
        guard let sid = focusedRecordingID else { return }
        recordingReloadTask?.cancel()
        recordingReloadTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { await loadRecording(sid, fit: false) }
        }
    }
    var status: ServerStatus?
    var settings: ServerSettings?
    var me: MeInfo?
    var notifications: [ServerNotification] = []
    var unreadAlerts: Int = 0
    var addresses: [String: String] = [:]

    // UI (Sheet wie in „Wo ist?“)
    var section: SheetSection = UserDefaults.standard.string(forKey: "launchSection") == "items" ? .items : .home
    var sheetPath: [DeviceRoute] = [] {
        didSet { if sheetPath.isEmpty { clearFocus() } }
    }
    var detent: PresentationDetent = .medium
    var dashboard = HomeLayout()
    var dashboardReady = false
    var savingDashboard = false
    var refreshingItem: String?
    var refreshingDevice: String?
    var isRefreshing = false

    // Karte & Verlauf des fokussierten Objekts
    var rawLocations: Set<String> = []

    func position(_ device: Device) -> Report? {
        if rawLocations.contains(device.id) || (historyVisible && focusedID == device.id) {
            return device.last
        }
        return device.estimate ?? device.last
    }

    var focusedID: String?
    var historyRange: HistoryRange = .h24
    /// Verlauf erst auf Knopfdruck zeigen – standardmäßig nur der aktuelle Standort.
    var historyVisible = false
    /// Verlaufspunkte – der Cursor wird immer im gültigen Bereich gehalten (sonst Absturz beim Zeichnen).
    var onlinePointCount = 0
    var trackVersion = 0
    var loadingTrack = false
    var trackError: String?
    private var trackRequest = UUID()
    private var arriving: [Report] = []
    var track: [Report] = [] {
        didSet {
            trackVersion &+= 1
            if let c = cursor, !track.indices.contains(c) { cursor = track.isEmpty ? nil : track.count - 1 }
        }
    }
    var cursor: Int? {
        didSet {
            if let c = cursor, !track.indices.contains(c) {
                cursor = track.isEmpty ? nil : min(max(c, 0), track.count - 1)
            }
        }
    }
    var circleMode: CircleMode = CircleMode(rawValue: UserDefaults.standard.string(forKey: "circleMode") ?? "") ?? .selected {
        didSet { UserDefaults.standard.set(circleMode.rawValue, forKey: "circleMode") }
    }
    var followCursor = true
    var stays: [Stay] = []
    var places: [Place] = []
    var totalStayTime: Double = 0
    var selectedStayID: String?
    var showStays: Bool = UserDefaults.standard.object(forKey: "showStays") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showStays, forKey: "showStays") }
    }
    private var staysTask: Task<Void, Never>?

    // „Seit dem letzten Öffnen“
    var newSince: NewSince?
    var sinceTs: Double? = UserDefaults.standard.object(forKey: "lastSeenTs") as? Double

    /// Beim Wechsel in den Hintergrund: jetzt als „zuletzt gesehen“ merken.
    func markBackground() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastSeenTs")
    }

    /// Beim Öffnen: Vergleichszeitpunkt = letztes Schließen.
    func markOpened() {
        sinceTs = UserDefaults.standard.object(forKey: "lastSeenTs") as? Double
        Task { await loadNewSince() }
    }

    func markAllSeen() {
        Haptics.light()
        let t = Date().timeIntervalSince1970
        UserDefaults.standard.set(t, forKey: "lastSeenTs")
        sinceTs = t
        withAnimation(.smooth) { newSince = nil }
    }

    func loadNewSince() async {
        guard let api, let since = sinceTs else { return }
        if let r: NewSince = try? await api.get("/api/new", query: [.init(name: "since", value: String(since))]) {
            withAnimation(.smooth) { newSince = r }
        }
    }

    func newCount(_ id: String) -> Int { newSince?.devices.first { $0.deviceId == id }?.n ?? 0 }
    var cameraRegion: MKCoordinateRegion?
    var cameraTick = 0
    var thoroughRefresh: Bool = UserDefaults.standard.object(forKey: "thoroughRefresh") as? Bool ?? true {
        didSet { UserDefaults.standard.set(thoroughRefresh, forKey: "thoroughRefresh") }
    }
    var toast: String?
    var lastError: String?
    var inAppNotifications: Bool = UserDefaults.standard.object(forKey: "inAppNotifications") as? Bool ?? true {
        didSet { UserDefaults.standard.set(inAppNotifications, forKey: "inAppNotifications") }
    }

    private var liveTask: Task<Void, Never>?
    private let geocoder = CLGeocoder()

    @ObservationIgnored private var lastFullLoad: Date = .distantPast
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?

    init() {
        if let url = APIClient.normalize(serverURLString), let token = Keychain.get("token") {
            api = APIClient(baseURL: url, token: token, pinnedFingerprint: UserDefaults.standard.string(forKey: "pin"))
            // Letzten Stand sofort zeigen – kein Splash, wenn iOS die App im Hintergrund beendet hat.
            if let snap = AppCache.load() {
                devices = snap.devices
                appleDevices = snap.appleDevices
                onlineStatus = snap.onlineStatus
                status = snap.status
                settings = snap.settings
                isConnected = true
                isBooting = false
            }
        }
    }

    /// Daten für den nächsten Start zwischenspeichern (gebündelt, im Hintergrund).
    func saveSnapshot() {
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, !Task.isCancelled, self.api != nil else { return }
            let snap = AppSnapshot(devices: devices, appleDevices: appleDevices, onlineStatus: onlineStatus,
                                   status: status, settings: settings, savedAt: Date().timeIntervalSince1970)
            Task.detached(priority: .utility) { AppCache.save(snap) }
        }
    }

    /// Beim Zurückkehren in die App nur neu laden, wenn der letzte volle Abgleich etwas her ist.
    func refreshOnActivate() async {
        guard isConnected else { return }
        if Date().timeIntervalSince(lastFullLoad) > 20 { try? await loadAll() }
        else { await reloadDevices() }
    }

    var pinnedFingerprint: String? { UserDefaults.standard.string(forKey: "pin") }

    // MARK: Start / Anmeldung

    func boot() async {
        defer { isBooting = false }
        guard api != nil else { return }
        do {
            try await loadAll()
            isConnected = true
            startLive()
            await loadNewSince()
            GoogleLink.shared.attach(self)
            await GoogleLink.shared.start()
        } catch let e as APIError where e.isUnauthorized {
            isConnected = false
        } catch {
            // Server evtl. nur kurz nicht erreichbar – trotzdem App zeigen
            isConnected = true
            lastError = error.localizedDescription
            startLive()
        }
    }

    func health(for urlString: String, pin: String? = nil) async throws -> HealthInfo {
        guard let url = APIClient.normalize(urlString) else { throw APIError.invalidURL }
        let c = APIClient(baseURL: url, pinnedFingerprint: pin ?? pinnedFingerprint)
        return try await c.get("/api/health")
    }

    func trust(fingerprint: String) {
        UserDefaults.standard.set(fingerprint, forKey: "pin")
        api?.pinnedFingerprint = fingerprint
    }

    func login(server: String, username: String, password: String, totp: String?) async throws {
        guard let url = APIClient.normalize(server) else { throw APIError.invalidURL }
        let c = APIClient(baseURL: url, pinnedFingerprint: pinnedFingerprint)
        var body: [String: Any] = ["username": username, "password": password,
                                   "label": "iPhone – \(UIDevice.current.name)"]
        if let totp, !totp.isEmpty { body["totp"] = totp }
        let r: LoginResult = try await c.send("POST", "/api/auth/login", json: body)
        guard let token = r.token else { throw APIError.http(401, r.error ?? "Anmeldung fehlgeschlagen", needTotp: r.needTotp ?? false) }
        try await finishLogin(url: url, token: token)
    }

    func finishLogin(url: URL, token: String) async throws {
        Keychain.set(token, for: "token")
        serverURLString = url.absoluteString
        UserDefaults.standard.set(serverURLString, forKey: "serverURL")
        api = APIClient(baseURL: url, token: token, pinnedFingerprint: pinnedFingerprint)
        try await loadAll()
        isConnected = true
        startLive()
        requestNotificationPermission()
        GoogleLink.shared.attach(self)
        Task { await GoogleLink.shared.start() }
    }

    func logout() async {
        _ = try? await api?.send("POST", "/api/auth/logout", as: OKResult.self)
        disconnect()
    }

    func disconnect() {
        stopLive()
        Keychain.delete("token")
        api = nil
        isConnected = false
        devices = []; status = nil; settings = nil; me = nil; notifications = []
        appleDevices = []
        sheetPath = []
        dashboard = HomeLayout()
        dashboardReady = false
        AppCache.clear()
    }

    // MARK: Laden

    func loadAll() async throws {
        guard let api else { return }
        async let d: DevicesEnvelope = api.get("/api/devices")
        async let s: ServerStatus = api.get("/api/status")
        async let st: ServerSettings = api.get("/api/settings")
        async let m: MeInfo = api.get("/api/auth/me")
        async let n: NotificationsEnvelope = api.get("/api/notifications", query: [.init(name: "limit", value: "150")])
        let (dd, ss, sett, mm, nn) = try await (d, s, st, m, n)
        devices = dd.devices
        status = ss
        settings = sett
        me = mm
        notifications = nn.notifications
        await reloadAppleDevices()
        await loadDashboard()
        lastFullLoad = .now
        // Wiederhergestellte Ansicht prüfen: Objekt gibt es evtl. nicht mehr
        if let r = sheetPath.last, !r.recording,
           (r.apple ? appleDevice(r.id) == nil : device(r.id) == nil) { sheetPath = [] }
        saveSnapshot()
    }

    func reloadDevices() async {
        guard let api else { return }
        if let d: DevicesEnvelope = try? await api.get("/api/devices") { devices = d.devices; saveSnapshot() }
    }

    func reloadStatus() async {
        guard let api else { return }
        if let s: ServerStatus = try? await api.get("/api/status") { status = s }
    }

    func reloadMe() async {
        guard let api else { return }
        if let m: MeInfo = try? await api.get("/api/auth/me") { me = m }
    }

    func reloadNotifications() async {
        guard let api else { return }
        if let n: NotificationsEnvelope = try? await api.get("/api/notifications", query: [.init(name: "limit", value: "150")]) {
            notifications = n.notifications
        }
    }

    func device(_ id: String) -> Device? { devices.first { $0.id == id } }

    func loadHistory(_ id: String, since: Double?) async throws -> [Report] {
        guard let api else { return [] }
        var q: [URLQueryItem] = []
        if let since { q.append(.init(name: "since", value: String(since))) }
        let r: ReportsEnvelope = try await api.get("/api/devices/\(id)/reports", query: q)
        return r.reports
    }

    // MARK: Aktionen

    /// Aktualisieren: standardmäßig gründlich (Schnell-Abruf + 24 h + 7 Tage in einer gebündelten Abfrage).
    @discardableResult
    func refresh(deviceID: String? = nil, full: Bool? = nil) async -> RefreshResult? {
        guard let api else { return nil }
        guard !isRefreshing else { return nil }
        Haptics.soft()
        refreshingItem = deviceID
        isRefreshing = true
        defer { isRefreshing = false; refreshingItem = nil }
        var body: [String: Any] = ["wait": true, "full": full ?? thoroughRefresh, "timeout": 110]
        if let deviceID { body["device_id"] = deviceID }
        do {
            let r: RefreshResult = try await api.send("POST", "/api/refresh", json: body, timeout: 120)
            await reloadDevices()
            await reloadStatus()
            if let id = focusedID { await reloadTrack(id, keepCursor: true) }
            if let e = r.error { Haptics.warning(); showToast("⚠️ \(e)") }
            else if r.timeout == true { Haptics.light(); showToast("Abruf läuft im Hintergrund weiter …") }
            else if (r.new ?? 0) > 0 { Haptics.success(); showToast("\(r.new ?? 0) neue Standorte") }
            else { Haptics.light(); showToast("Alles aktuell – keine neuen Standorte") }
            return r
        } catch {
            Haptics.warning()
            showToast("⚠️ \(error.localizedDescription)")
            return nil
        }
    }

    func patchDevice(_ id: String, _ body: [String: Any]) async throws {
        guard let api else { return }
        let d: Device = try await api.send("PATCH", "/api/devices/\(id)", json: body)
        replace(d)
    }

    func patchDevice<B: Encodable>(_ id: String, encodable: B) async throws {
        guard let api else { return }
        let d: Device = try await api.sendEncodable("PATCH", "/api/devices/\(id)", body: encodable)
        replace(d)
    }

    func deleteDevice(_ id: String) async throws {
        guard let api else { return }
        let _: OKResult = try await api.send("DELETE", "/api/devices/\(id)")
        devices.removeAll { $0.id == id }
    }

    func saveSettings(_ s: ServerSettings) async throws {
        guard let api else { return }
        settings = try await api.sendEncodable("PUT", "/api/settings", body: s)
    }

    private func replace(_ d: Device) {
        if let i = devices.firstIndex(where: { $0.id == d.id }) { devices[i] = d } else { devices.append(d) }
    }

    func showToast(_ s: String) {
        toast = s
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.5))
            if toast == s { toast = nil }
        }
    }

    // MARK: Apple-Geräte

    func appleDevice(_ id: String) -> AppleDevice? { appleDevices.first { $0.id == id } }

    func reloadAppleDevices() async {
        guard let api else { return }
        if let r: AppleDevicesEnvelope = try? await api.get("/api/apple-devices") {
            appleDevices = r.devices
            onlineStatus = r.online
            saveSnapshot()
        }
    }

    func scheduleAppleReload() {
        appleReloadTask?.cancel()
        appleReloadTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { await reloadAppleDevices() }
        }
    }

    func openApple(_ id: String) {
        Haptics.selection()
        if section != .home { section = .devices }
        navigate(to: DeviceRoute(id: id, apple: true))
    }

    func focusApple(_ id: String) {
        clearFocus()
        focusedAppleID = id
        if let b = appleDevice(id)?.best { show(center: b.coordinate, meters: max(180, (b.accuracy ?? 50) * 6)) }
    }

    func refreshApple(_ id: String? = nil) async {
        guard let api, !isRefreshingApple else { return }
        Haptics.soft()
        refreshingDevice = id
        isRefreshingApple = true
        defer { isRefreshingApple = false; refreshingDevice = nil }
        var body: [String: Any] = ["full": thoroughRefresh, "timeout": 90]
        if let id { body["id"] = id }
        do {
            let r: AppleRefreshResult = try await api.send("POST", "/api/apple-devices/refresh", json: body, timeout: 110)
            if let d = r.devices { appleDevices = d }
            onlineStatus = r.online ?? onlineStatus
            await reloadDevices()
            if r.onlineError != nil, onlineStatus?.enabled == true {
                Haptics.light()
                let n = r.newOffline ?? 0
                showToast(n > 0 ? "\(n) neue Offline-Standorte · Online nicht verfügbar" : "Aktualisiert · Online nicht verfügbar")
            } else {
                Haptics.success()
                let n = r.newOffline ?? 0
                showToast(n > 0 ? "Geräte aktualisiert · \(n) neue Offline-Standorte" : "Geräte aktualisiert")
            }
        } catch {
            Haptics.warning()
            showToast("⚠️ \(error.localizedDescription)")
        }
    }

    func openDevice(_ id: String) {
        if let d = device(id), !d.isItem,
           let a = appleDevices.first(where: { $0.parts.contains { $0.deviceId == id } }) {
            openApple(a.id)
            return
        }
        Haptics.selection()
        if section != .home { section = .items }
        navigate(to: DeviceRoute(id: id))
    }

    private func navigate(to route: DeviceRoute) {
        if detent != .medium { detent = .medium }
        guard sheetPath.last != route else { return }
        if UIAccessibility.isReduceMotionEnabled { sheetPath = [route] }
        else { withAnimation(.snappy(duration: 0.32)) { sheetPath = [route] } }
    }

    // MARK: Fokus, Verlauf & Kamera

    func focus(_ id: String) async {
        focusedAppleID = nil
        if focusedID != id {
            clearFocus()
            focusedID = id
            historyRange = .h24
        }
        if let r = device(id).flatMap({ position($0) }) { show(center: r.coordinate, meters: max(180, Double(r.accuracy ?? 45) * 6)) }
        try? await Task.sleep(for: .milliseconds(320))
        guard !Task.isCancelled, focusedID == id, !loadingTrack, track.isEmpty else { return }
        await reloadTrack(id, keepCursor: false)
    }

    func setHistoryVisible(_ on: Bool) {
        Haptics.soft()
        historyVisible = on
        if on {
            if cursor == nil, !track.isEmpty { cursor = track.count - 1 }
            fitTrack()
        } else if let id = focusedID, let r = device(id).flatMap({ position($0) }) {
            selectedStayID = nil
            cursor = track.isEmpty ? nil : track.count - 1
            show(center: r.coordinate, meters: max(180, Double(r.accuracy ?? 45) * 6))
        }
    }

    func clearFocus() {
        trackRequest = UUID()
        loadingTrack = false
        arriving = []
        trackError = nil
        staysTask?.cancel()
        focusedRecordingID = nil
        recording = nil
        focusedAppleID = nil
        focusedID = nil
        track = []
        cursor = nil
        stays = []; places = []; totalStayTime = 0; selectedStayID = nil
        historyVisible = false
    }

    /// Aufenthalte neu berechnen lassen (leicht verzögert, damit Live-Batches gesammelt werden).
    func reloadStays(delay: Double = 0) {
        guard let id = focusedID, let api else { return }
        staysTask?.cancel()
        let since: Double? = historyRange == .all ? nil : Date().timeIntervalSince1970 - historyRange.rawValue
        staysTask = Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            if Task.isCancelled { return }
            var q: [URLQueryItem] = []
            if let since { q.append(.init(name: "since", value: String(since))) }
            guard let r: StaysResponse = try? await api.get("/api/devices/\(id)/stays", query: q),
                  !Task.isCancelled, focusedID == id else { return }
            withAnimation(.smooth) {
                stays = r.stays
                places = r.places
                totalStayTime = r.totalStayTime
            }
        }
    }

    func select(stay: Stay) {
        Haptics.selection()
        selectedStayID = stay.id
        if let rid = stay.lastReportId, let i = track.firstIndex(where: { $0.id == rid }) {
            let follow = followCursor
            followCursor = false
            cursor = i
            followCursor = follow
        }
        show(center: stay.coordinate, meters: max(400, stay.radius * 6))
    }

    func address(lat: Double, lon: Double) async -> String? {
        let key = String(format: "%.4f,%.4f", lat, lon)
        if let a = addresses[key] { return a }
        guard let p = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon)).first
        else { return nil }
        let street = [p.thoroughfare, p.subThoroughfare].compactMap { $0 }.joined(separator: " ")
        let s = [p.areasOfInterest?.first ?? (street.isEmpty ? p.name : street), p.locality].compactMap { $0 }.joined(separator: ", ")
        addresses[key] = s
        return s
    }

    func reloadTrack(_ id: String, keepCursor: Bool) async {
        guard focusedID == id else { return }
        let range = historyRange
        let request = UUID()
        trackRequest = request
        loadingTrack = true
        trackError = nil
        if !keepCursor {
            staysTask?.cancel()
            stays = []; places = []; selectedStayID = nil
            track = []; cursor = nil
        }
        let since: Double? = range == .all ? nil : Date().timeIntervalSince1970 - range.rawValue
        defer {
            if trackRequest == request { loadingTrack = false; arriving = [] }
        }
        do {
            let reports = try await loadHistory(id, since: since)
            guard !Task.isCancelled, trackRequest == request, focusedID == id, historyRange == range else { return }
            let selected = keepCursor && cursor != track.count - 1 ? cursorReport?.id : nil
            let updates = arriving.filter { $0.deviceId == id && $0.ts >= (since ?? 0) }
            track = reports.mergingReports(updates)
            cursor = selected.flatMap { key in track.firstIndex { $0.id == key } } ?? track.indices.last
            if historyVisible && !keepCursor { fitTrack() }
            reloadStays()
        } catch {
            if !Task.isCancelled && trackRequest == request { trackError = error.localizedDescription }
        }
    }

    var cursorReport: Report? {
        guard let c = cursor, track.indices.contains(c) else { return nil }
        return track[c]
    }

    func select(reportID: Int) {
        if let i = track.firstIndex(where: { $0.id == reportID }) {
            Haptics.selection()
            cursor = i
        }
    }

    /// Verschiebt die Kamera so, dass der Punkt oberhalb des Sheets sichtbar ist.
    func show(center: CLLocationCoordinate2D, meters: Double) {
        let r = MKCoordinateRegion(center: center, latitudinalMeters: meters, longitudinalMeters: meters)
        show(region: r)
    }

    func show(region r: MKCoordinateRegion) {
        var r = r
        let shift: Double = switch detent {
        case .large: 0.0
        case .peek: 0.12
        default: 0.32
        }
        let grow = 1 + shift * 1.6
        r.span.latitudeDelta *= grow
        r.span.longitudeDelta *= grow
        r.center.latitude -= r.span.latitudeDelta * shift * 0.75
        cameraRegion = r
        cameraTick += 1
    }

    func fitTrack() {
        let coords = track.map(\.coordinate)
        if let r = region(fitting: coords, padding: 1.35, minSpan: 0.006) { show(region: r) }
    }

    func fitAll() {
        var coords = mapItems.compactMap { position($0) }.map(\.coordinate)
        coords += mapAppleDevices.compactMap(\.best).map(\.coordinate)
        if let r = region(fitting: coords, padding: 1.6) { show(region: r) }
    }

    func distanceFromUser(lat: Double, lon: Double) -> String? {
        guard let loc = LocationPermission.manager.location else { return nil }
        return formatDistance(loc.distance(from: CLLocation(latitude: lat, longitude: lon)))
    }

    func distanceFromUser(_ r: Report) -> String? {
        guard let loc = LocationPermission.manager.location else { return nil }
        return formatDistance(loc.distance(from: CLLocation(latitude: r.lat, longitude: r.lon)))
    }

    func handle(url: URL) {
        guard url.scheme == "findmyultra" else { return }
        if url.host == "apple" {
            let id = url.pathComponents.dropFirst().first ?? ""
            if !id.isEmpty { openApple(id.removingPercentEncoding ?? id) }
        }
        if url.host == "device" {
            let id = url.pathComponents.dropFirst().first ?? ""
            if !id.isEmpty { openDevice(id) }
        }
    }

    // MARK: Adressen

    func address(for r: Report) async -> String? {
        let key = String(format: "%.4f,%.4f", r.lat, r.lon)
        if let a = addresses[key] { return a }
        guard let p = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: r.lat, longitude: r.lon)).first
        else { return nil }
        let street = [p.thoroughfare, p.subThoroughfare].compactMap { $0 }.joined(separator: " ")
        let s = [street.isEmpty ? p.name : street, p.locality].compactMap { $0 }.joined(separator: ", ")
        addresses[key] = s
        return s
    }

    // MARK: Live

    func startLive() {
        guard liveTask == nil, api != nil else { return }
        liveTask = Task { [weak self] in
            var delay: Double = 1
            while !Task.isCancelled {
                guard let self, let api = self.api else { return }
                do {
                    for try await (event, data) in api.events() {
                        self.liveConnected = true
                        delay = 1
                        self.handleEvent(event, data)
                    }
                } catch {
                    if (error as? APIError)?.isUnauthorized == true {
                        self.liveConnected = false
                        self.isConnected = false
                        return
                    }
                }
                self.liveConnected = false
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 30)
            }
        }
    }

    func stopLive() {
        liveTask?.cancel()
        liveTask = nil
        liveConnected = false
    }

    private func handleEvent(_ event: String, _ data: Data) {
        guard let api else { return }
        switch event {
        case "status":
            if let s = try? api.decoder.decode(ServerStatus.self, from: data) { status = s }
        case "dashboard":
            if let value = try? api.decoder.decode(HomeLayout.self, from: data) { acceptDashboard(value) }
        case "devices":
            if let d = try? api.decoder.decode(DevicesEnvelope.self, from: data) { devices = d.devices }
        case "device":
            if let d = try? api.decoder.decode(Device.self, from: data) { replace(d) }
        case "reports":
            if let r = try? api.decoder.decode(ReportsEvent.self, from: data) {
                if sinceTs != nil {
                    Task { await loadNewSince() }
                }
                if appleDevices.contains(where: { $0.parts.contains { $0.deviceId == r.deviceId } }) {
                    scheduleAppleReload()
                    scheduleRecordingReload()
                }
                if r.deviceId == focusedID {
                    let atEnd = cursor == nil || cursor == track.count - 1
                    let since = historyRange == .all ? 0 : Date().timeIntervalSince1970 - historyRange.rawValue
                    if loadingTrack { arriving.append(contentsOf: r.reports) }
                    let selected = atEnd ? nil : cursorReport?.id
                    track = track.mergingReports(r.reports.filter { $0.ts >= since })
                    cursor = selected.flatMap { key in track.firstIndex { $0.id == key } } ?? track.indices.last
                    Haptics.light()
                    reloadStays(delay: 1.5)
                }
            }
        case "apple_devices":
            scheduleAppleReload()
            scheduleRecordingReload()
        case "networks":
            statusReloadTask?.cancel()
            statusReloadTask = Task {
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { await reloadStatus() }
            }
        case "settings":
            if let s = try? api.decoder.decode(ServerSettings.self, from: data) { settings = s }
        case "notification":
            if let n = try? api.decoder.decode(ServerNotification.self, from: data) {
                notifications.insert(n, at: 0)
                if section != .alerts { unreadAlerts += 1 }
                if n.level == "critical" { Haptics.warning() }
                if inAppNotifications { postLocal(n) }
            }
        default: break
        }
    }

    // MARK: Lokale Mitteilungen (zusätzlich zu Bark)

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func postLocal(_ n: ServerNotification) {
        let c = UNMutableNotificationContent()
        c.title = n.title
        c.body = n.body
        c.sound = n.level == "critical" ? .defaultCritical : .default
        c.interruptionLevel = switch n.level {
        case "critical", "timeSensitive": .timeSensitive
        case "passive": .passive
        default: .active
        }
        if let d = n.deviceId { c.userInfo = ["url": "findmyultra://device/\(d)"] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "n\(n.id)", content: c, trigger: nil))
    }
}

// MARK: - Keychain

enum Keychain {
    private static let service = "de.findmyultra.app"

    static func set(_ value: String, for key: String) {
        delete(key)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key, kSecValueData as String: Data(value.utf8),
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete(_ key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
    }
}
