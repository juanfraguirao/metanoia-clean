import Foundation
import AppKit
import Security

enum InstallError: Error { case download, mount, appNotFound, verification, stage }

/// Download, verification and replacement of the running app. Never installs an unverified build.
enum UpdateInstaller {
    static var requirementString: String {
        "identifier \"\(AppConfig.bundleIdentifier)\" and certificate root = H\"\(AppConfig.signingCertificateSHA1)\""
    }

    /// False when launched from the DMG, a `.build` debug path, or outside an .app bundle.
    static func canSelfInstall(bundlePath: String = Bundle.main.bundlePath) -> Bool {
        bundlePath.hasSuffix(".app") && !bundlePath.hasPrefix("/Volumes/") && !bundlePath.contains("/.build/")
    }

    // MARK: Process

    @discardableResult
    static func run(_ path: String, _ args: [String]) async throws -> Int32 {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { cont.resume(returning: $0.terminationStatus) }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }

    // MARK: Download

    private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
        let progress: @Sendable (Int64, Int64) -> Void
        let expected: Int64
        var cont: CheckedContinuation<URL, Error>?
        var task: URLSessionDownloadTask?
        init(expected: Int64, progress: @escaping @Sendable (Int64, Int64) -> Void) { self.expected = expected; self.progress = progress }

        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) {
            progress(w, t > 0 ? t : expected)
        }
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { finish(.failure(InstallError.download)); return }
            let dest = location.deletingLastPathComponent().appendingPathComponent("MetanoiaClean-update-\(UUID().uuidString).dmg")
            do { try FileManager.default.moveItem(at: location, to: dest); finish(.success(dest)) } catch { finish(.failure(error)) }
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error { finish(.failure(error)) }
        }
        private func finish(_ r: Result<URL, Error>) {
            guard let c = cont else { return }
            cont = nil
            c.resume(with: r)
        }
    }

    static func download(from url: URL, expectedSize: Int64, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        let delegate = DownloadDelegate(expected: expectedSize, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("MetanoiaClean-Updater", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: request)
        delegate.task = task
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                delegate.cont = cont
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    // MARK: Mount / verify

    static func mount(dmg: URL) async throws -> URL {
        let mp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("MetanoiaClean-mount-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mp, withIntermediateDirectories: true)
        let status = try await run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-mountpoint", mp.path, dmg.path])
        guard status == 0 else { try? FileManager.default.removeItem(at: mp); throw InstallError.mount }
        return mp
    }

    static func detach(_ mountPoint: URL) async {
        if let s = try? await run("/usr/bin/hdiutil", ["detach", "-quiet", mountPoint.path]), s != 0 {
            _ = try? await run("/usr/bin/hdiutil", ["detach", "-force", "-quiet", mountPoint.path])
        }
        try? FileManager.default.removeItem(at: mountPoint)   // only succeeds when empty
    }

    static func findApp(in mountPoint: URL) -> URL? {
        let app = mountPoint.appendingPathComponent("\(AppConfig.appName).app")
        return FileManager.default.fileExists(atPath: app.path) ? app : nil
    }

    static func verify(app: URL, expectedVersion: String) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        var req: SecRequirement?
        guard SecRequirementCreateWithString(requirementString as CFString, [], &req) == errSecSuccess, let req else { return false }
        let flags = SecCSFlags(rawValue: UInt32(kSecCSCheckAllArchitectures | kSecCSCheckNestedCode))
        guard SecStaticCodeCheckValidity(code, flags, req) == errSecSuccess else { return false }
        guard let v = Bundle(url: app)?.infoDictionary?["CFBundleShortVersionString"] as? String,
              let a = SemanticVersion(v), let b = SemanticVersion(expectedVersion), a == b else { return false }
        return true
    }

    // MARK: Install

    static func isFolderWritable(bundlePath: String = Bundle.main.bundlePath) -> Bool {
        FileManager.default.isWritableFile(atPath: (bundlePath as NSString).deletingLastPathComponent)
    }

    /// Copies the verified app next to the current bundle, re-verifies the copy, and launches the
    /// detached replace script. The caller must terminate the app right after.
    static func stageAndLaunchReplace(verifiedApp: URL, expectedVersion: String) async throws {
        let current = Bundle.main.bundlePath
        guard current.hasSuffix(".app") else { throw InstallError.stage }
        let fm = FileManager.default
        let stage = URL(fileURLWithPath: (current as NSString).deletingLastPathComponent)
            .appendingPathComponent(".MetanoiaClean-update-\(UUID().uuidString)")
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        let staged = stage.appendingPathComponent("\(AppConfig.appName).app")
        guard try await run("/usr/bin/ditto", [verifiedApp.path, staged.path]) == 0,
              verify(app: staged, expectedVersion: expectedVersion) else {
            try? fm.removeItem(at: stage)
            throw InstallError.verification
        }
        let script = fm.temporaryDirectory.appendingPathComponent("metanoia-update-\(UUID().uuidString).sh")
        let body = """
        #!/bin/bash
        PID="$1"; OLD="$2"; NEW="$3"; STAGE="$4"
        while kill -0 "$PID" 2>/dev/null; do sleep 0.3; done
        case "$OLD" in *.app) ;; *) rm -rf "$STAGE"; rm -f "$0"; exit 1;; esac
        # Keep the old bundle aside until the new one is in place, so a failure never leaves the user without an app.
        mv "$OLD" "$STAGE/old.app" || { rm -rf "$STAGE"; rm -f "$0"; exit 1; }
        if ditto "$NEW" "$OLD"; then
          xattr -dr com.apple.quarantine "$OLD" 2>/dev/null
        else
          rm -rf "$OLD"; mv "$STAGE/old.app" "$OLD"
        fi
        open "$OLD"
        rm -rf "$STAGE"; rm -f "$0"
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), current, staged.path, stage.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try p.run()
    }
}
