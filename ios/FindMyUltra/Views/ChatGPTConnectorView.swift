import SwiftUI
import UIKit

struct ChatGPTConnectorView: View {
    @Environment(AppModel.self) private var model
    @State private var status: ConnectorStatus?
    @State private var error: String?
    @State private var busy = true
    @State private var copied = false
    @State private var confirmingRevoke = false

    var body: some View {
        Form {
            if let status {
                Section("Verbindung") {
                    LabeledContent("Konnektor", value: status.enabled ? "Aktiviert" : "Ausgeschaltet")
                    if status.enabled {
                        LabeledContent("Freigaben", value: status.activeConnections.formatted())
                        if let endpoint = status.endpoint {
                            LabeledContent("MCP-Adresse") {
                                Text(endpoint.absoluteString)
                                    .multilineTextAlignment(.trailing)
                                    .textSelection(.enabled)
                            }
                            Button {
                                UIPasteboard.general.url = endpoint
                                copied = true
                            } label: {
                                Label(copied ? "MCP-Adresse kopiert" : "MCP-Adresse kopieren",
                                      systemImage: copied ? "checkmark" : "doc.on.doc")
                            }
                        }
                    }
                }
                if status.enabled {
                    Section {
                        if let url = URL(string: "https://chatgpt.com/plugins") {
                            Link(destination: url) {
                                Label("ChatGPT im Web öffnen", systemImage: "arrow.up.right.square")
                            }
                        }
                        Text("Füge in ChatGPT einen benutzerdefinierten MCP-Server mit der kopierten Adresse hinzu. Wähle OAuth oder keine Authentifizierung und die Option für ein Client-ID-Metadatendokument (CIMD).")
                        Text("Melde dich bei der ersten Abfrage mit deinem FindMy-Ultra-Konto an und erlaube den Lesezugriff. Danach kannst du FindMy Ultra im Chat auswählen.")
                    } header: {
                        Text("Einrichtung")
                    } footer: {
                        Text("ChatGPT kann Tracker, Verläufe, Aufenthalte und Alarme über die Freigabe lesen.")
                    }
                    Section {
                        Button("ChatGPT-Zugriff widerrufen", role: .destructive) { confirmingRevoke = true }
                            .disabled(busy || status.activeConnections == 0)
                    }
                } else {
                    Section {
                        Text("Aktiviere MCP auf deinem FindMy-Ultra-Server mit einer öffentlichen HTTPS-Adresse. Die Adresse erscheint anschließend hier.")
                    }
                }
            } else if busy {
                ProgressView("Konnektor wird geladen …")
            }
            if let error {
                Section {
                    Text(error).foregroundStyle(.secondary)
                    Button("Erneut laden") { Task { await load() } }
                        .disabled(busy)
                }
            }
        }
        .navigationTitle("ChatGPT")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.serverURLString) { await load() }
        .refreshable { await load() }
        .confirmationDialog("Alle ChatGPT-Freigaben widerrufen?", isPresented: $confirmingRevoke,
                            titleVisibility: .visible) {
            Button("Freigaben widerrufen", role: .destructive) { Task { await load(revoke: true) } }
        }
    }

    private func load(revoke: Bool = false) async {
        guard let api = model.api else {
            busy = false
            status = nil
            error = "Verbinde FindMy Ultra zuerst mit deinem Server."
            return
        }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let response: ConnectorStatus
            if revoke {
                response = try await api.send("DELETE", "/api/chatgpt")
            } else {
                response = try await api.get("/api/chatgpt")
            }
            guard model.api === api, !Task.isCancelled else { return }
            status = response
        } catch APIError.http(404, _, _) {
            status = nil
            error = "Dieser Server benötigt ein Update auf FindMy Ultra 1.8.0."
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}

private struct ConnectorStatus: Decodable {
    let enabled: Bool
    let endpoint: URL?
    let activeConnections: Int
}
