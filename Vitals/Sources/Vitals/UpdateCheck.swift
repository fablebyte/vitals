import Foundation
import CryptoKit

/// Local update-pipeline failures (downloaded payload mismatch, staging
/// problems). Displayed verbatim in the settings UI.

// MARK: - Update manifest

enum UpdateError: Error, CustomStringConvertible {
    case badPayload
    case stagingFailed
    case shaMismatch
    case versionMismatch

    var description: String {
        switch self {
        case .badPayload: return "更新数据无效"
        case .stagingFailed: return "更新包展开失败"
        case .shaMismatch: return "更新包校验失败"
        case .versionMismatch: return "更新包版本不符"
        }
    }
}

struct UpdateManifest: Codable, Equatable {
    var version: String
    var url: String
    var mirror: String?
    var sha256: String?
    var notes: String?
    var date: String?
}

/// Self-hosted auto-update: manifest lives in the repo (jsDelivr CDN first,
/// raw.githubusercontent as fallback), the zip is verified by SHA256 and its
/// embedded version before replacing /Applications/Vitals.app in place.
enum UpdateCheck {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(UpdateManifest)
        case downloading
        case installing
        case error(String)
    }

    static let currentVersion =
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"

    private static let manifestSources = [
        "https://cdn.jsdelivr.net/gh/hepengcodes/vitals@master/update.json",
        "https://raw.githubusercontent.com/hepengcodes/vitals/master/update.json"
    ]

    // MARK: Version compare

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0) ?? 0 } }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: Networking helpers

    /// Binary-safe fetch: file URLs read directly, network via URLSession.
    private static func fetchData(from urlString: String, timeout: TimeInterval = 15,
                                  completion: @escaping (Result<Data, Error>) -> Void) {
        guard let url = URL(string: urlString) else {
            completion(.failure(URLError(.badURL))); return
        }
        if url.isFileURL {
            do { completion(.success(try Data(contentsOf: url))) }
            catch { completion(.failure(error)) }
            return
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { data, _, error in
            if let error { completion(.failure(error)); return }
            guard let data else { completion(.failure(URLError(.badServerResponse))); return }
            completion(.success(data))
        }.resume()
    }

    private static func firstAvailable(_ urls: [String],
                                       completion: @escaping (Result<(Data, String), Error>) -> Void) {
        // Try each source in order; report the first success (content + source).
        func attempt(_ index: Int, lastError: Error?) {
            guard index < urls.count else {
                completion(.failure(lastError ?? URLError(.cannotFindHost))); return
            }
            fetchData(from: urls[index]) { result in
                switch result {
                case .success(let data): completion(.success((data, urls[index])))
                case .failure(let error): attempt(index + 1, lastError: error)
                }
            }
        }
        attempt(0, lastError: nil)
    }

    // MARK: Manifest

    static func fetchManifest(completion: @escaping (Result<UpdateManifest, Error>) -> Void) {
        firstAvailable(manifestSources) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let data, _):
                guard let manifest = try? JSONDecoder().decode(UpdateManifest.self, from: data) else {
                    completion(.failure(UpdateError.badPayload)); return
                }
                completion(.success(manifest))
            }
        }
    }

    // MARK: Download + verify

    static func downloadAndVerify(_ manifest: UpdateManifest,
                                  completion: @escaping (Result<URL, Error>) -> Void) {
        var sources = [manifest.url]
        if let mirror = manifest.mirror { sources.append(mirror) }

        firstAvailable(sources) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let data, _):
                // Integrity: the server must not hand us something other than
                // the release we pinned in the manifest.
                if let expected = manifest.sha256?.lowercased(), !expected.isEmpty {
                    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    guard digest == expected else {
                        completion(.failure(UpdateError.badPayload)); return
                    }
                }
                let dir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("vitals-update", isDirectory: true)
                try? FileManager.default.removeItem(at: dir)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let zip = dir.appendingPathComponent("Vitals-update.zip")
                do {
                    try data.write(to: zip)
                    completion(.success(zip))
                } catch {
                    completion(.failure(error))
                }
            }
        }
    }

    // MARK: Install

    static var applicationURL: URL {
        if Bundle.main.bundlePath.hasPrefix("/Applications/") {
            return URL(fileURLWithPath: Bundle.main.bundlePath)
        }
        return URL(fileURLWithPath: "/Applications/Vitals.app")
    }

    /// Expand, sanity-check, un-quarantine and swap in the new bundle, then
    /// relaunch. Called on a background queue.
    static func install(zipURL: URL, expectedVersion: String,
                        completion: @escaping (Result<Void, Error>) -> Void) {
        let fm = FileManager.default
        let staging = zipURL.deletingLastPathComponent().appendingPathComponent("staged")

        func fail(_ error: Error) {
            completion(.failure(error))
        }

        do {
            try? fm.removeItem(at: staging)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)

            let expand = Process()
            expand.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            expand.arguments = ["-x", "-k", zipURL.path, staging.path]
            try expand.run()
            expand.waitUntilExit()
            guard expand.terminationStatus == 0 else {
                fail(UpdateError.shaMismatch); return
            }

            let stagedApp = staging.appendingPathComponent("Vitals.app")
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: stagedApp.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                fail(UpdateError.stagingFailed); return
            }

            // Trust but verify: the staged bundle must carry the advertised version.
            let info = Bundle(url: stagedApp)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            guard info == expectedVersion else {
                fail(UpdateError.badPayload); return
            }

            // Downloads inherit the quarantine attribute; the updater itself
            // performs the install, so strip it (files are user-owned).
            let xattr = Process()
            xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            xattr.arguments = ["-dr", "com.apple.quarantine", stagedApp.path]
            try xattr.run()
            xattr.waitUntilExit()

            // Swap. The running binary stays alive on its inode, so removing
            // and replacing the bundle directory is safe; the detached
            // relaunch script takes over once this process exits.
            let target = applicationURL
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.moveItem(at: stagedApp, to: target)

            // Detached relaunch: wait out this process, kill leftovers, reopen.
            let script = """
            sleep 1
            /usr/bin/killall Vitals 2>/dev/null
            sleep 0.5
            /usr/bin/open /Applications/Vitals.app
            """
            let bash = Process()
            bash.executableURL = URL(fileURLWithPath: "/bin/bash")
            bash.arguments = ["-c", script]
            bash.standardOutput = FileHandle.nullDevice
            bash.standardError = FileHandle.nullDevice
            try bash.run()

            completion(.success(()))
        } catch {
            fail(error)
        }
    }
}
