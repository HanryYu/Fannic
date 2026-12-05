import AppKit
import Foundation
import Observation
import Security
import FanlineCore

enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate(Date)
    case available(AppReleaseUpdate)
    case downloading(AppReleaseUpdate, progress: Double)
    case verifying(AppReleaseUpdate)
    case installing(AppReleaseUpdate)
    case failed(String, fallbackURL: URL?)

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing: true
        case .idle, .upToDate, .available, .failed: false
        }
    }

    var availableUpdate: AppReleaseUpdate? {
        switch self {
        case .available(let update),
             .downloading(let update, _),
             .verifying(let update),
             .installing(let update):
            return update
        case .idle, .checking, .upToDate, .failed:
            return nil
        }
    }
}

@MainActor protocol AppUpdating: AnyObject {
    var state: UpdateState { get }
    var currentVersion: String { get }
    var downloadedDMGURL: URL? { get }
    func checkForUpdates(userInitiated: Bool) async
    func downloadAndInstall(_ update: AppReleaseUpdate) async
    func cancelDownload()
    func openReleasePage(_ url: URL)
    func openDownloadedDMG()
}

@MainActor @Observable final class AppUpdater: AppUpdating {
    static let latestReleaseEndpoint = URL(string: "https://api.github.com/repos/HanryYu/Fannic/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/HanryYu/Fannic/releases")!
    static let automaticCheckInterval: TimeInterval = 24 * 60 * 60

    private(set) var state: UpdateState = .idle
    private(set) var downloadedDMGURL: URL?
    let currentVersion: String

    private let endpoint: URL
    private let session: URLSession
    private var downloadTask: Task<Void, Never>?

    init(
        currentVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0",
        endpoint: URL = AppUpdater.latestReleaseEndpoint,
        session: URLSession = .shared
    ) {
        self.currentVersion = currentVersion
        self.endpoint = endpoint
        self.session = session
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard !state.isBusy else { return }
        let previousState = state
        state = .checking

        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Fannic/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw UpdateError.message(L10n.tr("Unexpected server response while checking for updates."))
            }
            if http.statusCode == 404 {
                // No published release yet.
                state = userInitiated ? .upToDate(Date()) : previousState
                return
            }
            guard (200...299).contains(http.statusCode) else {
                throw UpdateError.message(L10n.tr("GitHub returned status %@.", String(http.statusCode) as NSString))
            }
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            let arch = Self.currentArchitecture
            if let update = AppUpdateSelector.selectUpdate(currentVersion: currentVersion, release: release, architecture: arch) {
                state = .available(update)
            } else {
                state = .upToDate(Date())
            }
        } catch is CancellationError {
            state = previousState
        } catch {
            if userInitiated {
                state = .failed(L10n.tr("Could not check for updates: %@", error.localizedDescription as NSString), fallbackURL: Self.releasesPageURL)
            } else {
                state = previousState
            }
        }
    }

    func downloadAndInstall(_ update: AppReleaseUpdate) async {
        guard !state.isBusy else { return }
        guard let downloadURL = update.downloadURL, AppUpdateSelector.isTrustedURL(downloadURL) else {
            openReleasePage(update.releaseURL)
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            await self.performDownloadAndInstall(update: update, downloadURL: downloadURL)
        }
        downloadTask = task
        await task.value
        downloadTask = nil
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        if let update = state.availableUpdate {
            state = .available(update)
        }
    }

    func openReleasePage(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func openDownloadedDMG() {
        guard let dmg = downloadedDMGURL, FileManager.default.fileExists(atPath: dmg.path) else { return }
        NSWorkspace.shared.open(dmg)
    }

    private func performDownloadAndInstall(update: AppReleaseUpdate, downloadURL: URL) async {
        state = .downloading(update, progress: 0)
        downloadedDMGURL = nil

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Fannic-Update-\(UUID().uuidString)", isDirectory: true)
        let dmgName = update.assetName ?? "Fannic-\(update.version.description).dmg"
        let dmgURL = workDir.appendingPathComponent(dmgName)

        do {
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

            var request = URLRequest(url: downloadURL)
            request.timeoutInterval = 300
            request.setValue("Fannic/\(currentVersion)", forHTTPHeaderField: "User-Agent")

            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw UpdateError.message(L10n.tr("Could not download the update package."))
            }
            let expectedBytes = max(http.expectedContentLength, update.assetSize ?? 0)

            FileManager.default.createFile(atPath: dmgURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: dmgURL)
            defer { try? handle.close() }

            var buffer = Data()
            buffer.reserveCapacity(65_536)
            var received: Int64 = 0
            var lastProgress = -1.0

            for try await byte in bytes {
                try Task.checkCancellation()
                buffer.append(byte)
                if buffer.count >= 65_536 {
                    try handle.write(contentsOf: buffer)
                    received += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    if expectedBytes > 0 {
                        let progress = min(1, Double(received) / Double(expectedBytes))
                        if progress - lastProgress >= 0.01 {
                            lastProgress = progress
                            state = .downloading(update, progress: progress)
                        }
                    }
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
                received += Int64(buffer.count)
            }
            try handle.synchronize()
            downloadedDMGURL = dmgURL

            state = .verifying(update)
            let expectedTeam = HelperConnection.signingTeam()
            let stagedApp = try await Task.detached(priority: .userInitiated) {
                try Self.extractAndVerifyApp(from: dmgURL, into: workDir, expectedTeam: expectedTeam)
            }.value

            state = .installing(update)
            let targetApp = Self.installDestinationURL()
            try Self.launchInstallerAndTerminate(stagedApp: stagedApp, destinationApp: targetApp, workDir: workDir)
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: workDir)
            state = .available(update)
        } catch {
            state = .failed(error.localizedDescription, fallbackURL: update.releaseURL)
        }
    }

    private static var currentArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "arm64"
        #endif
    }

    private static func installDestinationURL() -> URL {
        let current = Bundle.main.bundleURL.standardizedFileURL
        if ServiceManager.isInstalledInApplications(bundleURL: current), current.pathExtension == "app" {
            return current
        }
        return URL(fileURLWithPath: "/Applications/Fannic.app")
    }

    private nonisolated static func extractAndVerifyApp(from dmgURL: URL, into workDir: URL, expectedTeam: String?) throws -> URL {
        let attachResult = try runProcess(
            "/usr/bin/hdiutil",
            arguments: ["attach", "-nobrowse", "-readonly", "-plist", dmgURL.path]
        )
        guard attachResult.status == 0 else {
            throw UpdateError.message(L10n.tr("Could not mount the downloaded update image."))
        }
        guard let plist = try PropertyListSerialization.propertyList(from: attachResult.stdout, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mountPath = entities.compactMap({ $0["mount-point"] as? String }).first else {
            throw UpdateError.message(L10n.tr("Could not locate the mounted update volume."))
        }
        defer {
            _ = try? runProcess("/usr/bin/hdiutil", arguments: ["detach", mountPath, "-quiet"])
        }

        let mountedApp = URL(fileURLWithPath: mountPath).appendingPathComponent("Fannic.app")
        guard FileManager.default.fileExists(atPath: mountedApp.path) else {
            throw UpdateError.message(L10n.tr("The update image does not contain Fannic.app."))
        }

        let verifyResult = try runProcess(
            "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", mountedApp.path]
        )
        guard verifyResult.status == 0 else {
            throw UpdateError.message(L10n.tr("The downloaded app failed code-signing verification."))
        }

        if let expectedTeam, !expectedTeam.isEmpty {
            let candidateTeam = signingTeam(for: mountedApp)
            guard candidateTeam == expectedTeam else {
                throw UpdateError.message(L10n.tr("The downloaded app was signed by a different developer team and was rejected."))
            }
        }

        let stagedApp = workDir.appendingPathComponent("Staged-Fannic.app")
        try? FileManager.default.removeItem(at: stagedApp)
        let copyResult = try runProcess("/usr/bin/ditto", arguments: [mountedApp.path, stagedApp.path])
        guard copyResult.status == 0 else {
            throw UpdateError.message(L10n.tr("Could not prepare the updated app for installation."))
        }
        return stagedApp
    }

    private nonisolated static func signingTeam(for appURL: URL) -> String? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(appURL as CFURL, [], &staticCode) == errSecSuccess,
              let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let values = info as? [String: Any] else { return nil }
        return values[kSecCodeInfoTeamIdentifier as String] as? String
    }

    private static func launchInstallerAndTerminate(stagedApp: URL, destinationApp: URL, workDir: URL) throws {
        let parentDir = destinationApp.deletingLastPathComponent()
        let needsElevation = !FileManager.default.isWritableFile(atPath: parentDir.path)
            || (FileManager.default.fileExists(atPath: destinationApp.path) && !FileManager.default.isWritableFile(atPath: destinationApp.path))

        let pid = ProcessInfo.processInfo.processIdentifier
        let scriptURL = workDir.appendingPathComponent("install-update.sh")
        let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

        let script = """
        #!/bin/bash
        set -euo pipefail
        PID="\(pid)"
        SRC="\(shellEscape(stagedApp.path))"
        DST="\(shellEscape(destinationApp.path))"
        WORK="\(shellEscape(workDir.path))"
        BACKUP="$WORK/Fannic-previous.app"

        for _ in $(seq 1 60); do
            if ! kill -0 "$PID" 2>/dev/null; then break; fi
            sleep 0.25
        done

        if [[ -d "$DST" ]]; then
            rm -rf "$BACKUP"
            mv "$DST" "$BACKUP"
        fi
        if /usr/bin/ditto "$SRC" "$DST"; then
            rm -rf "$BACKUP"
        else
            if [[ -d "$BACKUP" && ! -d "$DST" ]]; then mv "$BACKUP" "$DST"; fi
            exit 1
        fi
        "\(lsregister)" -f "$DST" >/dev/null 2>&1 || true
        /usr/bin/touch "$DST" || true
        /usr/bin/open -n "$DST"
        rm -rf "$WORK" >/dev/null 2>&1 || true
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        if needsElevation {
            let escaped = scriptURL.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let appleScript = "do shell script \"/bin/bash \\\"\(escaped)\\\" >/dev/null 2>&1 &\" with administrator privileges"
            let result = try Self.runProcess("/usr/bin/osascript", arguments: ["-e", appleScript])
            guard result.status == 0 else {
                throw UpdateError.message(L10n.tr("Administrator permission is required to replace Fannic in Applications."))
            }
        } else {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", "\"\(shellEscape(scriptURL.path))\" >/dev/null 2>&1 &"]
            try process.run()
        }

        NSApp.terminate(nil)
    }

    private nonisolated static func shellEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "`", with: "\\`")
    }

    private nonisolated static func runProcess(_ path: String, arguments: [String]) throws -> (status: Int32, stdout: Data, stderr: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        let stdout = outPipe.fileHandleForReading.readDataToEndOfFile()
        let stderr = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, stdout, stderr)
    }
}

private enum UpdateError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}
