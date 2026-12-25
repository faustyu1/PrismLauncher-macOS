import Foundation

/// Native Swift port of `launcher/macsandbox/SecurityBookmarkFileAccess.mm`.
public final class SecurityBookmarkStore: @unchecked Sendable {
    private let lock = NSLock()
    private let readOnly: Bool
    private var activeURLs: [String: URL] = [:]

    public init(readOnly: Bool = false) {
        self.readOnly = readOnly
    }

    deinit {
        stopAll()
    }

    public func createBookmark(for url: URL) throws -> Data {
        var options: URL.BookmarkCreationOptions = [.withSecurityScope]
        if readOnly {
            options.insert(.securityScopeAllowOnlyReadAccess)
        }
        return try url.standardizedFileURL.bookmarkData(
            options: options,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    public func resolveAndStartAccessing(bookmarkData: Data) throws -> (url: URL, refreshedData: Data?) {
        var isStale = false
        var options: URL.BookmarkResolutionOptions = [.withSecurityScope]
        if readOnly {
            options.insert(.withoutUI)
        }
        let url = try URL(
            resolvingBookmarkData: bookmarkData,
            options: options,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        let refreshed = isStale ? (try? createBookmark(for: url)) : nil
        if url.startAccessingSecurityScopedResource() {
            lock.lock()
            activeURLs[url.path] = url
            lock.unlock()
        }
        return (url, refreshed)
    }

    public func stopAccessing(path: String) {
        lock.lock()
        let url = activeURLs.removeValue(forKey: path)
        lock.unlock()
        url?.stopAccessingSecurityScopedResource()
    }

    public func stopAll() {
        lock.lock()
        let urls = Array(activeURLs.values)
        activeURLs.removeAll()
        lock.unlock()
        for url in urls {
            url.stopAccessingSecurityScopedResource()
        }
    }
}
