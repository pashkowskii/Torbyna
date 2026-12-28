import Foundation

/// Downloads the pictures of copied texts. This is the only place in the app that uses the internet.
/// No cookies, passwords or page addresses are sent, nothing is written to the disk, and local addresses are never opened.
public struct PictureDownloader: Sendable {
    private let session: URLSession
    private let allowsLocal: Bool

    public init() { self.init(allowsLocal: false) }

    /// - Parameter allowsLocal: only for tests with their own server
    init(allowsLocal: Bool, timeout: TimeInterval = 15) {
        self.allowsLocal = allowsLocal
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.urlCredentialStorage = nil
        settings.timeoutIntervalForRequest = timeout
        settings.timeoutIntervalForResource = timeout * 4
        settings.httpMaximumConnectionsPerHost = 4
        // The usual one would tell the name of this app and the languages of the user.
        settings.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)",
            "Accept": "image/*,*/*;q=0.5", "Accept-Language": "en"
        ]
        session = URLSession(configuration: settings)
    }

    /// `nil` if there is no picture at this address or it is too large.
    public func download(_ url: URL) async -> Data? {
        guard let address = await allowed(url) else { return nil }
        var request = URLRequest(url: address)
        request.httpShouldHandleCookies = false
        let task = session.dataTask(with: request)
        let data = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                task.delegate = Receiver(check: allowed) { continuation.resume(returning: $0) }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
        guard let data, PictureDecoder.size(of: data) != nil else { return nil }
        return data
    }

    // MARK: Addresses

    /// The same address, always with encryption
    @Sendable private func allowed(_ url: URL) async -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true), let scheme = parts.scheme?.lowercased(),
            ["http", "https"].contains(scheme)
        else { return nil }
        (parts.user, parts.password, parts.fragment) = (nil, nil, nil)
        if allowsLocal { return parts.url }
        parts.scheme = "https"
        if parts.port == 80 { parts.port = nil }
        guard let host = parts.host, Self.isPublicName(host), let result = parts.url else { return nil }
        return await Task.detached(priority: .utility) { Self.hasPublicAddress(host) }.value ? result : nil
    }

    static func isPublicName(_ host: String) -> Bool {
        let name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        return name.contains { ".:".contains($0) }
            && ![".local", ".localhost", ".internal", ".lan", ".home", ".corp", ".intranet", ".home.arpa"].contains(where: name.hasSuffix)
    }

    /// A public name may still belong to a computer in the local network. A name that this Mac does not know may be known to its proxy.
    static func hasPublicAddress(_ host: String) -> Bool {
        var hints = addrinfo()
        var list: UnsafeMutablePointer<addrinfo>?
        hints.ai_socktype = SOCK_STREAM
        guard getaddrinfo(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), nil, &hints, &list) == 0 else { return true }
        defer { freeaddrinfo(list) }
        var next = list
        while let current = next {
            let address: [UInt8] =
                switch current.pointee.ai_family {
                case AF_INET:
                    current.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                        withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) }
                    }
                case AF_INET6:
                    current.pointee.ai_addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                        withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) }
                    }
                default: []
                }
            guard isPublic(address) else { return false }
            next = current.pointee.ai_next
        }
        return true
    }

    static func isPublic(_ address: [UInt8]) -> Bool {
        if address.count == 4 {
            switch (address[0], address[1]) {
            case (0, _), (10, _), (127, _), (169, 254), (172, 16...31), (192, 168), (100, 64...127), (224..., _): return false
            case (192, 0): return address[2] != 0
            default: return true
            }
        }
        guard address.count == 16 else { return false }
        // An address of version 4 inside version 6
        if address.prefix(10).allSatisfy({ $0 == 0 }), address[10] == address[11], [0, 0xFF].contains(address[10]) {
            return isPublic(Array(address.suffix(4)))
        }
        // The same through a gateway, NAT64 and 6to4
        if address.starts(with: [0, 0x64, 0xFF, 0x9B] + [UInt8](repeating: 0, count: 8)) { return isPublic(Array(address.suffix(4))) }
        if address.starts(with: [0x20, 2]) { return isPublic(Array(address[2..<6])) }
        return address[0] & 0xFE != 0xFC && address[0] != 0xFF && !(address[0] == 0xFE && address[1] & 0xC0 >= 0x80)
    }

    // MARK: Answer

    /// Collects the data in memory and stops as soon as it cannot be a picture.
    private final class Receiver: NSObject, URLSessionDataDelegate {
        private let check: @Sendable (URL) async -> URL?
        /// The answer is accepted before its data comes, so these are never used at the same time.
        nonisolated(unsafe) private var data = Data(), finish: ((Data?) -> Void)?, isRefused = false

        init(check: @escaping @Sendable (URL) async -> URL?, finish: @escaping (Data?) -> Void) {
            (self.check, self.finish) = (check, finish)
        }

        func urlSession(_: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest request: URLRequest)
            async -> URLRequest?
        {
            guard let url = request.url, let address = await check(url) else { return nil }
            var request = request
            request.url = address
            request.setValue(nil, forHTTPHeaderField: "Referer")
            return request
        }

        /// A site that asks for a name and a password does not get them.
        func urlSession(_: URLSession, task _: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async -> (
            URLSession.AuthChallengeDisposition, URLCredential?
        ) {
            challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                ? (.performDefaultHandling, nil) : (.cancelAuthenticationChallenge, nil)
        }

        func urlSession(_: URLSession, dataTask _: URLSessionDataTask, didReceive response: URLResponse) async
            -> URLSession.ResponseDisposition
        {
            isRefused =
                (response as? HTTPURLResponse)?.statusCode != 200 || response.expectedContentLength > Int64(PictureDecoder.largestFile)
                || response.mimeType?.hasPrefix("text/html") == true
            return isRefused ? .cancel : .allow
        }

        func urlSession(_: URLSession, dataTask task: URLSessionDataTask, didReceive part: Data) {
            data.append(part)
            guard data.count > PictureDecoder.largestFile else { return }
            isRefused = true
            data = Data()
            task.cancel()
        }

        func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: (any Error)?) {
            finish?(error == nil && !isRefused ? data : nil)
            finish = nil
        }
    }
}
