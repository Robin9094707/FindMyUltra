import Foundation
import SwiftProtobuf

extension GoogleTrackerStore {
    // Catalog entries are matched only against this account. Never expose a tracker's personal name.
    public func catalogProduct(_ id: String) -> String? {
        guard hasCredentials, let device = Settings.sharedInstance.devicesList?.first(where: {
            $0.id == id && $0.belongsToCurrentAccount && !$0.isCustomTracker
        }) else { return nil }
        let parts = [device.manufacturer, device.model].map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty && $0.lowercased() != "model number" }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// Read-only metadata request, using the caller's authorized Nearby client access.
// Reference: google/nearby fastpair/server_access/fast_pair_client_impl.cc
public enum ObservedModel {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public static func lookup(id: String, clientKey: String) async throws -> String {
        guard id.utf8.count == 6, let number = Int32(id, radix: 16), number > 0,
              !clientKey.isEmpty, clientKey.utf8.count <= 256,
              clientKey.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
              let url = URL(string: "https://nearbydevices-pa.googleapis.com/v1/device/\(number)?mode=MODE_RELEASE&alt=proto")
        else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue(clientKey, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue("OSType.IOS", forHTTPHeaderField: "X-FastPair-Platform-Type")
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count <= 2_000_000 else { throw URLError(.badServerResponse) }
        let info = try FastPairGetObservedDeviceResponse(serializedBytes: data).deviceInformation
        let parts = [info.manufacturerName, info.modelName].map {
            String($0.components(separatedBy: .controlCharacters).joined(separator: " ").prefix(80))
        }.filter { !$0.isEmpty }
        guard info.fastPairModelID == number, !parts.isEmpty else { throw URLError(.cannotParseResponse) }
        return parts.joined(separator: " · ")
    }
}
