import SwiftUI
import MapKit

enum MapSel: Hashable {
    case device(String)
    case report(Int)
    case stay(String)
    case apple(String)
}

struct Pin: Identifiable {
    let device: Device
    let report: Report
    var id: String { device.id }
}

/// Vollbild-Karte mit dauerhaftem Sheet – Aufbau wie Apples „Wo ist?“.
struct MapScreen: View {
    @Environment(AppModel.self) private var model
    @Namespace private var mapScope

    @State private var position: MapCameraPosition = .automatic
    @State private var style: MapStyleChoice = MapStyleChoice(rawValue: UserDefaults.standard.string(forKey: "mapStyle") ?? "") ?? .standard
    @State private var fitted = false
    @State private var showStyleMenu = false

    @State private var pinSpacing: Double = 42

    private var target: (CLLocationCoordinate2D, Double)? {
        if let d = focused, let p = model.position(d) { return (p.coordinate, Double(p.accuracy ?? 5)) }
        if let id = model.focusedAppleID, let b = model.appleDevice(id)?.best { return (b.coordinate, b.accuracy ?? 5) }
        return nil
    }

    private func obscures(_ coordinate: CLLocationCoordinate2D, radius: Double) -> Bool {
        guard let (center, accuracy) = target else { return false }
        let circles = model.circleMode == .off ? 0 : max(accuracy, 5) + max(radius, 5)
        return distance(center, coordinate) < max(pinSpacing, circles)
    }

    private var applePins: [AppleDevice] {
        model.mapAppleDevices.filter { d in
            guard let b = d.best else { return false }
            return d.id == model.focusedAppleID || !obscures(b.coordinate, radius: b.accuracy ?? 5)
        }
    }

    private var pins: [Pin] {
        model.mapItems.compactMap { d in model.position(d).map { Pin(device: d, report: $0) } }
            .filter { $0.id == model.focusedID || !obscures($0.report.coordinate, radius: Double($0.report.accuracy ?? 5)) }
    }

    private var focused: Device? { model.focusedID.flatMap { model.device($0) } }

    private var dots: [(index: Int, report: Report)] {
        let t = model.track
        var indices = t.displayIndices(limit: model.circleMode == .all ? 55 : 110)
        if let c = model.cursor, t.indices.contains(c), !indices.contains(c) { indices.append(c) }
        return indices.map { ($0, t[$0]) }
    }

    private var visibleStays: [Stay] {
        let stays = model.stays
        guard stays.count > 50 else { return stays }
        var result = Array(stays.suffix(50))
        if let id = model.selectedStayID, !result.contains(where: { $0.id == id }),
           let selected = stays.first(where: { $0.id == id }) { result.append(selected) }
        return result
    }

    var body: some View {
        @Bindable var model = model
        mapView
            .onMapCameraChange(frequency: .onEnd) { context in
                let region = context.region
                let width = region.span.longitudeDelta * 111320 * cos(region.center.latitude * .pi / 180)
                pinSpacing = max(4, width * 62 / Double(max(1, UIScreen.main.bounds.width)))
            }
            .mapStyle(style.style)
            .mapControls {
                MapCompass(scope: mapScope)
                MapScaleView(scope: mapScope)
            }
            .mapScope(mapScope)
            .ignoresSafeArea()
            .overlay(alignment: .topLeading) {
                StatusPill().padding(.leading, 16).padding(.top, 4)
            }
            .overlay(alignment: .topTrailing) { controls.padding(.trailing, 14).padding(.top, 4) }
            .sheet(isPresented: .constant(true)) {
                FindSheet()
                    .environment(model)
                    .presentationDetents([.peek, .medium, .large], selection: $model.detent)
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .presentationDragIndicator(.visible)
                    .interactiveDismissDisabled()
                    .presentationContentInteraction(.scrolls)
            }
            .onAppear {
                LocationPermission.request()
                fitIfNeeded()
            }
            .onChange(of: model.devices.count) { _, _ in fitIfNeeded() }
            .onChange(of: model.appleDevices.count) { _, _ in fitIfNeeded() }
            .onChange(of: model.section) { _, s in
                // Geräte-Tab: Apple-Geräte sofort in den Blick nehmen
                if s == .devices, model.sheetPath.isEmpty {
                    let coords = model.mapAppleDevices.compactMap(\.best).map(\.coordinate)
                    if let r = region(fitting: coords, padding: 1.6) { model.show(region: r) }
                }
            }
            .onChange(of: model.cameraTick) { _, _ in
                if let r = model.cameraRegion {
                    let duration = model.historyVisible ? 0.21 : 0.4
                    withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .smooth(duration: duration)) {
                        position = .region(r)
                    }
                }
            }
            .task(id: model.cursor) {
                guard model.historyVisible, model.followCursor, !model.loadingTrack,
                      let r = model.cursorReport else { return }
                try? await Task.sleep(for: .milliseconds(85))
                guard !Task.isCancelled, model.historyVisible, model.followCursor else { return }
                model.show(center: r.coordinate, meters: max(500, Double(r.accuracy ?? 0) * 8))
            }
            .onChange(of: model.detent) { _, _ in Haptics.light() }
            .sensoryFeedback(.impact(weight: .light), trigger: model.isRefreshing)
    }

    // MARK: Karte

    private var mapView: some View {
        let selection = Binding<MapSel?>(
            get: { nil },
            set: { sel in
                switch sel {
                case .device(let id): model.openDevice(id)
                case .report(let rid): model.select(reportID: rid)
                case .stay(let sid): if let st = model.stays.first(where: { $0.id == sid }) { model.select(stay: st) }
                case .apple(let aid): model.openApple(aid)
                case nil: break
                }
            }
        )
        return Map(position: $position, selection: selection, scope: mapScope) {
            UserAnnotation()

            ForEach(model.settings?.zones ?? []) { z in
                MapCircle(center: z.coordinate, radius: z.radius)
                    .foregroundStyle(.blue.opacity(0.07))
                    .stroke(.blue.opacity(0.45), lineWidth: 1)
            }

            // Wache-Radius
            if let d = focused, d.isGuarded, let gl = d.alerts.guardMode.lat, let gn = d.alerts.guardMode.lon {
                MapCircle(center: .init(latitude: gl, longitude: gn), radius: d.alerts.guardMode.radiusM)
                    .foregroundStyle(.orange.opacity(0.08))
                    .stroke(.orange, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }

            // Verlauf nur, wenn eingeblendet
            if let tint = model.trackTint, model.historyVisible {
                // Aufenthalte (gelb)
                if model.showStays {
                    ForEach(visibleStays) { st in
                        MapCircle(center: st.coordinate, radius: st.radius)
                            .foregroundStyle(Color.yellow.opacity(st.id == model.selectedStayID ? 0.32 : 0.2))
                            .stroke(Color.yellow, lineWidth: st.id == model.selectedStayID ? 3 : 2)
                    }
                }
                // Genauigkeitskreise (blau)
                if model.circleMode == .all {
                    ForEach(dots, id: \.report.id) { item in
                        MapCircle(center: item.report.coordinate, radius: CLLocationDistance(max(item.report.accuracy ?? 5, 5)))
                            .foregroundStyle(Color.blue.opacity(0.06))
                            .stroke(Color.blue.opacity(0.4), lineWidth: 0.8)
                    }
                }
                if model.circleMode != .off, let r = model.cursorReport {
                    MapCircle(center: r.coordinate, radius: CLLocationDistance(max(r.accuracy ?? 5, 5)))
                        .foregroundStyle(Color.blue.opacity(0.16))
                        .stroke(Color.blue, lineWidth: 1.5)
                }
                // Spur
                if model.track.count > 1 {
                    MapPolyline(coordinates: model.track.sampled(limit: 1600).map(\.coordinate))
                        .stroke(tint.opacity(0.7), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                // Punkte (antippbar)
                ForEach(dots, id: \.report.id) { item in
                    Annotation("", coordinate: item.report.coordinate, anchor: .center) {
                        HistoryDot(color: item.report.isOnline ? Color.green : tint,
                                   progress: Double(item.index) / Double(max(model.track.count - 1, 1)),
                                   selected: item.index == model.cursor)
                    }
                    .tag(MapSel.report(item.report.id))
                    .annotationTitles(.hidden)
                }
                // Aufenthalts-Etiketten (antippbar)
                if model.showStays {
                    ForEach(visibleStays) { st in
                        Annotation("", coordinate: st.coordinate, anchor: .center) {
                            StayLabel(stay: st, selected: st.id == model.selectedStayID)
                        }
                        .tag(MapSel.stay(st.id))
                        .annotationTitles(.hidden)
                    }
                }
            }

            // Apple-Geräte (bester Standort: online oder offline)
                ForEach(applePins) { a in
                    if let b = a.best {
                        if model.circleMode != .off {
                            MapCircle(center: b.coordinate, radius: CLLocationDistance(max(b.accuracy ?? 5, 5)))
                                .foregroundStyle(Color.blue.opacity(0.1))
                                .stroke(Color.blue.opacity(0.45), lineWidth: 1)
                        }
                        Annotation(a.name, coordinate: b.coordinate, anchor: .bottom) {
                            ApplePin(device: a, selected: a.id == model.focusedAppleID)
                        }
                        .tag(MapSel.apple(a.id))
                        .annotationTitles(a.id == model.focusedAppleID ? .visible : .automatic)
                    }
                }
            // AirPods/Teile des ausgewählten Geräts einzeln (links/rechts/Case/online)
            if !model.isolating, let a = model.focusedAppleID.flatMap({ model.appleDevice($0) }) {
                ForEach(a.parts.filter { $0.last != nil && !(a.best?.role == $0.role && a.best?.isOnline == false) }) { p in
                    if let l = p.last, let role = PartRole(rawValue: p.role), !obscures(l.coordinate, radius: Double(l.accuracy ?? 5)) {
                        Annotation(role.short, coordinate: l.coordinate, anchor: .bottom) {
                            ApplePin(device: a, selected: false, symbolOverride: role == .main ? nil : role.symbol,
                                     label: role == .main ? "OFF" : role.short.uppercased())
                                .scaleEffect(0.8, anchor: .bottom)
                        }
                    }
                }
                if let o = a.online, a.best?.isOnline == false, !obscures(o.coordinate, radius: o.accuracy ?? 5) {
                    Annotation("Online", coordinate: o.coordinate, anchor: .bottom) {
                        ApplePin(device: a, selected: false, label: "ON").scaleEffect(0.8, anchor: .bottom)
                    }
                }
            }

            // Objekte (AirTag-Pins)
            ForEach(pins) { p in
                if model.circleMode != .off && (p.device.id != model.focusedID || !model.historyVisible) {
                    MapCircle(center: p.report.coordinate, radius: CLLocationDistance(max(p.report.accuracy ?? 5, 5)))
                        .foregroundStyle(Color.blue.opacity(0.1))
                        .stroke(Color.blue.opacity(0.45), lineWidth: 1)
                }
                Annotation(p.device.name, coordinate: p.report.coordinate, anchor: .bottom) {
                    AirTagPin(device: p.device,
                              selected: p.device.id == model.focusedID,
                              stale: findMyTime(p.report.date).old)
                }
                .tag(MapSel.device(p.device.id))
                .annotationTitles(p.device.id == model.focusedID ? .visible : .automatic)
            }
        }
    }

    // MARK: Bedienelemente (oben rechts, wie „Wo ist?“)

    private var controls: some View {
        VStack(spacing: 10) {
            VStack(spacing: 0) {
                Menu {
                    Picker("Karte", selection: $style) {
                        ForEach(MapStyleChoice.allCases) { s in
                            Label(s.label, systemImage: s.icon).tag(s)
                        }
                    }
                    Picker("Genauigkeitskreise", selection: Binding(get: { model.circleMode }, set: { model.circleMode = $0 })) {
                        ForEach(CircleMode.allCases) { Text("Kreise: \($0.label)").tag($0) }
                    }
                    Section("Netze") {
                        ForEach(TrackerNetwork.allCases) { n in
                            Toggle(isOn: Binding(get: { model.isShown(n) }, set: { _ in model.toggleFilter(n) })) {
                                Label(n.longLabel, systemImage: n.symbol)
                            }
                        }
                    }
                    Toggle("Apple-Geräte anzeigen", isOn: Binding(get: { model.showAppleOnMap }, set: { model.showAppleOnMap = $0; Haptics.light() }))
                    Toggle("Aufenthalte anzeigen", isOn: Binding(get: { model.showStays }, set: { model.showStays = $0; Haptics.light() }))
                } label: {
                    Image(systemName: style == .standard ? "map" : "map.fill")
                        .frame(width: 46, height: 44)
                        .contentShape(Rectangle())
                }
                Divider().frame(width: 28)
                Button {
                    Haptics.light()
                    if let c = LocationPermission.manager.location?.coordinate {
                        model.show(center: c, meters: 1200)
                    } else {
                        LocationPermission.request()
                    }
                } label: {
                    Image(systemName: "location")
                        .frame(width: 46, height: 44)
                        .contentShape(Rectangle())
                }
                Divider().frame(width: 28)
                Button {
                    Haptics.light()
                    if model.historyVisible, !model.track.isEmpty { model.fitTrack() }
                    else if let id = model.focusedID, let r = model.device(id).flatMap({ model.position($0) }) { model.show(center: r.coordinate, meters: 900) }
                    else if let id = model.focusedAppleID, let b = model.appleDevice(id)?.best { model.show(center: b.coordinate, meters: 900) }
                    else { model.fitAll() }
                } label: {
                    Image(systemName: "scope")
                        .frame(width: 46, height: 44)
                        .contentShape(Rectangle())
                }
            }
            .glassEffect(.regular.interactive(), in: .capsule)

            Button {
                Task {
                    if let id = model.focusedID, let d = model.device(id) { await model.locate(d) }
                    else { await model.refresh() }
                }
            } label: {
                Group {
                    if model.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .frame(width: 46, height: 46)
                .contentShape(Circle())
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .disabled(model.isRefreshing)
        }
        .buttonStyle(.plain)
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(.primary)
        .onChange(of: style) { _, s in
            Haptics.selection()
            UserDefaults.standard.set(s.rawValue, forKey: "mapStyle")
        }
    }

    private func fitIfNeeded() {
        guard !fitted, model.sheetPath.isEmpty, !pins.isEmpty || !applePins.isEmpty else { return }
        fitted = true
        model.fitAll()
    }
}
