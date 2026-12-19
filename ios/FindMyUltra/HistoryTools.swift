import SwiftUI
import UniformTypeIdentifiers

struct HistoryPager: View {
    let count: Int
    @Binding var page: Int
    private var last: Int { max(0, (count - 1) / 48) }
    var body: some View {
        if last > 0 {
            HStack {
                Button("Neuer") { page = max(0, page - 1) }.disabled(page == 0)
                Spacer()
                Menu {
                    Button("Neueste") { page = 0 }
                    Button("Aktuelle Auswahl") { page = selectedPage }
                    Button("Älteste") { page = last }
                } label: { Text("\(page + 1) / \(last + 1)").monospacedDigit() }
                Spacer()
                Button("Älter") { page = min(last, page + 1) }.disabled(page >= last)
            }.font(.subheadline).buttonStyle(.glass)
        }
    }
    @Environment(AppModel.self) private var model
    private var selectedPage: Int { min(last, max(0, count - 1 - (model.cursor ?? count - 1)) / 48) }
}

struct HistoryFile: Transferable {
    let name: String
    let reports: [Report]
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: UTType(filenameExtension: "gpx") ?? .xml) { item in
            let url = try await Task.detached(priority: .utility) { try item.export() }.value
            return SentTransferredFile(url)
        }
    }

    private func export() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Verlauf.gpx")
        let iso = ISO8601DateFormatter()
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><gpx version=\"1.1\" creator=\"FindMy Ultra\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><name>\(escape(name))</name><trkseg>"
        for r in reports {
            xml += "<trkpt lat=\"\(r.lat)\" lon=\"\(r.lon)\"><time>\(iso.string(from: r.date))</time>"
            if let source = r.source { xml += "<src>\(escape(source))</src>" }
            if let accuracy = r.accuracy { xml += "<hdop>\(accuracy)</hdop>" }
            xml += "</trkpt>\n"
        }
        xml += "</trkseg></trk></gpx>"
        try xml.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
