import Foundation

public enum DeepLinkAction: Sendable, Equatable {
    case importLocalArchive(URL)
    case importRemoteArchive(URL)
    case launchInstance(id: String)
    case openModrinthProject(slugOrID: String)
    case openCurseForgeProject(addonID: String, fileID: String?)
}

public enum DeepLinkRouter {
    public static func parse(_ url: URL) -> DeepLinkAction? {
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            if ext == "mrpack" || ext == "zip" {
                return .importLocalArchive(url)
            }
            return nil
        }

        let scheme = url.scheme?.lowercased() ?? ""
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = comps?.queryItems ?? []

        switch scheme {
        case "prismlauncher":
            let host = url.host?.lowercased() ?? ""
            if host == "launch", let id = queryItems.first(where: { $0.name == "instance" || $0.name == "id" })?.value, !id.isEmpty {
                return .launchInstance(id: id)
            }
            if host == "install" || host == "import",
               let rawURL = queryItems.first(where: { $0.name == "url" })?.value,
               let remote = URL(string: rawURL) {
                return .importRemoteArchive(remote)
            }
            return nil

        case "modrinth":
            let parts = url.pathComponents.filter { $0 != "/" }
            if let slug = parts.last, !slug.isEmpty {
                return .openModrinthProject(slugOrID: slug)
            }
            if let host = url.host, !host.isEmpty {
                return .openModrinthProject(slugOrID: host)
            }
            return nil

        case "curseforge":
            if let addonID = queryItems.first(where: { $0.name == "addonId" || $0.name == "projectId" })?.value, !addonID.isEmpty {
                let fileID = queryItems.first(where: { $0.name == "fileId" })?.value
                return .openCurseForgeProject(addonID: addonID, fileID: fileID)
            }
            return nil

        default:
            return nil
        }
    }
}
