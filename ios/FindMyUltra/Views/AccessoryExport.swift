import SwiftUI
import LocalAuthentication
import UniformTypeIdentifiers

private struct AccessoryDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

struct AccessoryExport: View {
    let device: Device
    @Environment(AppModel.self) private var model
    @State private var confirm = false
    @State private var busy = false
    @State private var present = false
    @State private var document: AccessoryDocument?
    @State private var failure: String?

    var body: some View {
        Button {
            confirm = true
        } label: {
            Label(busy ? "Export wird vorbereitet …" : "Schlüssel als JSON exportieren",
                  systemImage: "key.viewfinder").frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .disabled(busy || present)
        .confirmationDialog("Schlüssel von „\(device.name)“ exportieren?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Bestätigen und speichern") { Task { await prepare() } }
        } message: {
            Text("Die unverschlüsselte FindMy.py-Datei kann anderen die Ortung ermöglichen. Speichere sie nur an einem geschützten Ort.")
        }
        .fileExporter(isPresented: $present, document: document, contentType: .json,
                      defaultFilename: "FindMy-\(device.id.prefix(8))") { result in
            document = nil
            if case .failure(let error) = result { failure = error.localizedDescription }
        }
        .onChange(of: present) { _, visible in
            if !visible { document = nil }
        }
        .alert("Export fehlgeschlagen", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") { failure = nil }
            } message: { Text(failure ?? "") }
    }

    @MainActor private func prepare() async {
        guard !busy, let api = model.api else { return }
        guard api.baseURL.scheme?.lowercased() == "https" else {
            failure = "Verbinde dich für den Schlüssel-Export über HTTPS mit deinem Server."
            return
        }
        busy = true
        defer { busy = false }
        do {
            let context = LAContext()
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason: "Private Zubehörschlüssel exportieren"), model.api === api else { return }
            let bytes = try await api.raw("GET", "/api/devices/\(APIClient.seg(device.id))/keys")
            guard model.api === api, !Task.isCancelled else { return }
            guard let obj = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  !obj.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            document = AccessoryDocument(bytes: bytes)
            present = true
        } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
            return
        } catch {
            failure = error.localizedDescription
        }
    }
}
