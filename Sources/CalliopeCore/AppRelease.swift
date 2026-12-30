import Foundation

/// Version publiée sur GitHub, avec l'archive à installer.
public struct AppRelease: Sendable, Equatable {
    /// « 1.0.123 » ; le dernier nombre est le numéro de compilation.
    public var version: String
    public var build: Int
    public var notes: String
    public var archive: URL
    public var page: URL

    public static let latestURL = URL(string: "https://api.github.com/repos/Subcher/Calliope/releases/latest")!

    /// Lit la réponse de GitHub ; `nil` si cette publication ne contient pas de mise à jour utilisable.
    public static func parse(_ data: Data) throws -> AppRelease? {
        struct Response: Decodable {
            struct Asset: Decodable { var name: String; var browser_download_url: URL }
            var tag_name: String
            var body: String?
            var html_url: URL
            var assets: [Asset]
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        let version = response.tag_name.hasPrefix("v") ? String(response.tag_name.dropFirst()) : response.tag_name
        guard let build = version.split(separator: ".").last.flatMap({ Int($0) }),
              let archive = response.assets.first(where: { $0.name == "Calliope.zip" })?.browser_download_url,
              archive.scheme == "https", archive.host == "github.com"
        else { return nil }
        return AppRelease(version: version, build: build, notes: response.body ?? "", archive: archive, page: response.html_url)
    }
}
