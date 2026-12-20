import Foundation

// Keep only the shared file ID and resource key. The QR code and browser open
// the same preview, without passing any Anibel.Net account information.
struct DrivePreview: Sendable {
    let id: UInt64
    let title: String
    let url: URL

    static func url(for address: String?) -> URL? {
        guard let address, address.utf8.count <= 4096, let source = URLComponents(string: address),
              source.scheme?.lowercased() == "https", source.host?.lowercased() == "drive.google.com",
              source.user == nil, source.password == nil, source.port == nil || source.port == 443 else { return nil }
        let path = source.path.split(separator: "/")
        let fileID: String
        if (3...4).contains(path.count), path[0] == "file", path[1] == "d",
           path.count == 3 || ["preview", "view", "edit"].contains(path[3]) {
            fileID = String(path[2])
        } else if ["/open", "/uc"].contains(source.path),
                  let value = source.queryItems?.first(where: { $0.name == "id" })?.value {
            fileID = value
        } else { return nil }
        guard valid(fileID), var result = URLComponents(string: "https://drive.google.com/file/d/\(fileID)/preview") else { return nil }
        if let key = source.queryItems?.first(where: { $0.name.lowercased() == "resourcekey" })?.value {
            guard valid(key) else { return nil }
            result.queryItems = [URLQueryItem(name: "resourcekey", value: key)]
        }
        return result.url
    }

    private static func valid(_ text: String) -> Bool {
        (1...256).contains(text.utf8.count) && text.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-")
        }
    }
}

extension Episode {
    var sourceLabel: String? { DrivePreview.url(for: url) == nil ? nil : "Google Drive" }
}
