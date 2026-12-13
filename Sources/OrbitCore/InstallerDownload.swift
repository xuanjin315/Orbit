import Foundation
import Darwin

/// Discovery reads only the selected page. Callers must confirm a different host
/// before fetching a linked file, then verify its contents before installation.
public enum InstallerDownload {
    enum Failure: LocalizedError {
        case invalidSource, ambiguous, diskImage, redirect, response, size, http(Int)
        var errorDescription: String? {
            switch self {
            case .invalidSource: return "请提供不含账号、密码、参数或锚点的 HTTPS 下载页或 Mac 安装包直链。"
            case .ambiguous: return "无法确定唯一的 Cisco 5.x Mac 安装包。请提供机构授权的 .pkg 或 .pkg.zip 直链。"
            case .diskImage: return "磁盘映像需按机构说明手动安装。自动安装支持 .pkg 或 .pkg.zip。"
            case .redirect: return "来源尝试跳转到其他域名或不受支持的地址。请核对后直接填写最终下载地址。"
            case .response: return "来源没有返回预期的网页或安装包，请核对地址及访问权限。"
            case .size: return "下载内容超出限制。网页最大为 4 MB，安装包最大为 512 MiB。"
            case .http(let code): return "下载来源返回 HTTP \(code)，请核对地址及访问权限。"
            }
        }
    }

    public static func isValidSource(_ url: URL) -> Bool {
        guard url.absoluteString.utf8.count < 2048,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              parts.scheme?.lowercased() == "https", (parts.port ?? 443) == 443,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let host = parts.host, host.count <= 253, host.contains("."),
              host.lowercased() == url.host?.lowercased(),
              host.range(of: #"\A[A-Za-z0-9.-]+\z"#, options: .regularExpression) != nil,
              parts.path.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        return host.components(separatedBy: ".").allSatisfy {
            (1...63).contains($0.count) && !$0.hasPrefix("-") && !$0.hasSuffix("-")
        }
    }

    static func allowsRedirect(from source: URL, to candidate: URL?) -> Bool {
        guard let url = candidate, isValidSource(source), isValidSource(url) else { return false }
        return source.host?.lowercased() == url.host?.lowercased()
    }

    static func fileSuffix(_ url: URL) -> String? {
        guard isValidSource(url), !url.hasDirectoryPath else { return nil }
        if let version = UpdateChecker.packageVersion(url), !version.hasPrefix("5.") { return nil }
        return [".pkg.zip", ".pkg"].first { url.lastPathComponent.lowercased().hasSuffix($0) }
    }

    static func isDiskImage(_ url: URL) -> Bool {
        let file = url.lastPathComponent.lowercased()
        return file.hasSuffix(".dmg") || file.hasSuffix(".dmg.zip")
    }

    static func package(in html: String, at page: URL) throws -> URL {
        guard isValidSource(page) else { throw Failure.invalidSource }
        let links = UpdateChecker.releaseLinks(in: html, url: page).filter {
            UpdateChecker.packageVersion($0)?.hasPrefix("5.") == true
        }
        let candidates = Set(links.filter { fileSuffix($0) != nil })
        if candidates.isEmpty, links.contains(where: isDiskImage) { throw Failure.diskImage }
        guard candidates.count == 1, let result = candidates.first else { throw Failure.ambiguous }
        return result
    }

    public static func resolve(_ source: URL) async throws -> URL {
        try Task.checkCancellation()
        guard isValidSource(source) else { throw Failure.invalidSource }
        if fileSuffix(source) != nil { return source }
        if isDiskImage(source) { throw Failure.diskImage }
        guard !["pkg", "zip", "dmg", "exe", "msi", "gz"].contains(source.pathExtension.lowercased()) else {
            throw Failure.ambiguous
        }
        let page = Transfer(source: source, output: nil, progress: { _ in })
        let finalURL = try await page.run()
        guard let html = String(data: page.html, encoding: .utf8) else { throw Failure.response }
        return try package(in: html, at: finalURL)
    }

    /// The caller supplies an empty private directory. Never use a server-provided filename.
    public static func fetch(_ remote: URL, to folder: URL,
                             progress: @escaping @Sendable (Double?) -> Void) async throws -> URL {
        try Task.checkCancellation()
        guard let suffix = fileSuffix(remote), folder.isFileURL else { throw Failure.invalidSource }
        let destination = folder.appendingPathComponent("client" + suffix)
        let fd = open(destination.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            _ = try await Transfer(source: remote, output: file, progress: progress).run()
            try file.close()
            try Task.checkCancellation()
            return destination
        } catch {
            try? file.close()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// One transfer per ephemeral session. All mutable transfer state is confined
    /// to the default serial delegate queue between task start and completion.
    private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let source: URL
        let output: FileHandle?
        let progress: @Sendable (Double?) -> Void
        let limit: Int64
        var html = Data()
        var received: Int64 = 0
        var lastPercent = -1
        var failure: Error?
        var completion: CheckedContinuation<URL, Error>?

        init(source: URL, output: FileHandle?, progress: @escaping @Sendable (Double?) -> Void) {
            self.source = source
            self.output = output
            self.progress = progress
            self.limit = output == nil ? 4_000_000 : 512 * 1024 * 1024
        }

        func run() async throws -> URL {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 25
            config.timeoutIntervalForResource = output == nil ? 40 : 600
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.httpShouldSetCookies = false
            config.httpCookieStorage = nil
            config.urlCache = nil
            config.urlCredentialStorage = nil
            config.waitsForConnectivity = false
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            do {
                let url = try await withTaskCancellationHandler(operation: {
                    try await withCheckedThrowingContinuation { (token: CheckedContinuation<URL, Error>) in
                        completion = token
                        let task = session.dataTask(with: source)
                        if Task.isCancelled { task.cancel() } else { task.resume() }
                    }
                }, onCancel: {
                    session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
                })
                try Task.checkCancellation()
                return url
            } catch {
                try Task.checkCancellation()
                throw error
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            guard allowsRedirect(from: source, to: request.url) else {
                failure = Failure.redirect
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let tls = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
            completionHandler(tls ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            do {
                guard let http = response as? HTTPURLResponse, allowsRedirect(from: source, to: http.url) else {
                    throw Failure.response
                }
                guard http.statusCode == 200 else { throw Failure.http(http.statusCode) }
                guard http.expectedContentLength <= limit else { throw Failure.size }
                let isHTML = http.mimeType == "text/html" || http.mimeType == "application/xhtml+xml"
                guard isHTML == (output == nil) else { throw Failure.response }
                progress(http.expectedContentLength > 0 ? 0 : nil)
                completionHandler(.allow)
            } catch {
                failure = failure ?? error
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard failure == nil else { return }
            do {
                received += Int64(data.count)
                guard received <= limit else { throw Failure.size }
                if let output = output {
                    try output.write(contentsOf: data)
                    let expected = dataTask.countOfBytesExpectedToReceive
                    if expected > 0 {
                        let percent = min(99, Int(100 * received / expected))
                        if percent > lastPercent {
                            progress(Double(percent) / 100)
                            lastPercent = percent
                        }
                    }
                } else {
                    html.append(data)
                }
            } catch {
                failure = error
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            defer { completion = nil }
            if let error = failure ?? error {
                completion?.resume(throwing: error)
            } else if received > 0, let url = task.response?.url {
                progress(1)
                completion?.resume(returning: url)
            } else {
                completion?.resume(throwing: Failure.response)
            }
        }
    }
}
