import Foundation
import AppKit
import Security

enum LaunchScope: String, Sendable, CaseIterable {
    case userAgent, globalAgent, globalDaemon
    var isUserOwned: Bool { self == .userAgent }
}

enum SigningStatus: Sendable, Equatable {
    case signed, unsigned, invalid, unknown
}

enum LoadState: Sendable, Equatable {
    case running, loaded, notLoaded, unknown
}

struct LaunchItem: Identifiable, Hashable, Sendable {
    var id: URL { plistURL }
    let plistURL: URL
    let scope: LaunchScope
    let label: String
    let program: String?
    let arguments: [String]
    let runAtLoad: Bool
    let usesBundleProgram: Bool
    var ownerName: String?
    var ownerPath: String?
    /// nil when the plist has no absolute program path to check.
    var programExists: Bool?
    var signing: SigningStatus = .unknown
    var loadState: LoadState = .unknown

    var isMissingProgram: Bool { programExists == false }
    var isUnsigned: Bool { signing == .unsigned || signing == .invalid }
    var needsAttention: Bool { isMissingProgram || isUnsigned }
}

/// Pure plist parsing, kept separate so it can be unit-tested.
enum LaunchPlistParser {
    struct Parsed: Equatable, Sendable {
        var label: String
        var program: String?
        var arguments: [String]
        var runAtLoad: Bool
        var usesBundleProgram: Bool
    }

    static func parse(data: Data, fileName: String) -> Parsed? {
        guard let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = obj as? [String: Any] else { return nil }
        return parse(dictionary: dict, fileName: fileName)
    }

    static func parse(dictionary dict: [String: Any], fileName: String) -> Parsed? {
        var label = (dict["Label"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        if label.isEmpty {
            label = fileName.hasSuffix(".plist") ? String(fileName.dropLast(6)) : fileName
        }
        let args = (dict["ProgramArguments"] as? [Any])?.compactMap { $0 as? String } ?? []
        let program = (dict["Program"] as? String) ?? args.first
        return Parsed(label: label, program: program?.isEmpty == true ? nil : program, arguments: args,
                      runAtLoad: (dict["RunAtLoad"] as? Bool) ?? false,
                      usesBundleProgram: dict["BundleProgram"] != nil)
    }

    static func parse(url: URL) -> Parsed? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return parse(data: data, fileName: url.lastPathComponent)
    }
}

/// Parses `launchctl list` output ("PID\tStatus\tLabel", PID is "-" when idle).
enum LaunchctlList {
    static func parse(_ output: String) -> [String: Bool] {
        var out: [String: Bool] = [:]   // label -> isRunning
        for line in output.split(separator: "\n").dropFirst() {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 3 else { continue }
            out[String(cols[2])] = cols[0] != "-"
        }
        return out
    }
}

enum Shell {
    /// Runs a tool and captures stdout+stderr. Never launched through a shell.
    static func run(_ executable: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

enum LaunchItemScanner {
    static func directories(home: URL) -> [(LaunchScope, URL)] {
        [(.userAgent, home.appendingPathComponent("Library/LaunchAgents")),
         (.globalAgent, URL(fileURLWithPath: "/Library/LaunchAgents")),
         (.globalDaemon, URL(fileURLWithPath: "/Library/LaunchDaemons"))]
    }

    /// Lists and parses plists (fast, no process spawning). `directories` is injectable for tests.
    static func list(directories: [(LaunchScope, URL)]) -> [LaunchItem] {
        var items: [LaunchItem] = []
        for (scope, dir) in directories {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for file in files.sorted() where file.hasSuffix(".plist") && !file.hasPrefix(".") {
                let url = dir.appendingPathComponent(file)
                guard let parsed = LaunchPlistParser.parse(url: url) else { continue }
                items.append(LaunchItem(plistURL: url, scope: scope, label: parsed.label, program: parsed.program,
                                        arguments: parsed.arguments, runAtLoad: parsed.runAtLoad,
                                        usesBundleProgram: parsed.usesBundleProgram))
            }
        }
        return items
    }

    static let enrichConcurrency = 5

    /// Adds owner, program existence, signature and loaded state. Cancellation-aware.
    static func enrich(_ items: [LaunchItem]) async -> [LaunchItem] {
        let listed = LaunchctlList.parse(Shell.run("/bin/launchctl", ["list"]).output)
        let enriched = await withTaskGroup(of: (Int, LaunchItem).self) { group -> [LaunchItem] in
            // Bounded concurrency: each item may spawn `launchctl` / read a code signature.
            var it = items.enumerated().makeIterator()
            func addNext() {
                guard !Task.isCancelled, let (i, item) = it.next() else { return }
                group.addTask { (i, enrichOne(item, listed: listed)) }
            }
            for _ in 0..<enrichConcurrency { addNext() }
            var out = items
            while let (i, item) = await group.next() {
                out[i] = item
                addNext()
            }
            return out
        }
        return enriched
    }

    static func enrichOne(_ item: LaunchItem, listed: [String: Bool]) -> LaunchItem {
        var it = item
        if let program = item.program, program.hasPrefix("/") {
            it.programExists = FileManager.default.fileExists(atPath: program)
            if it.programExists == true { it.signing = signing(ofPath: program) }
        }
        if let owner = owner(program: item.program, label: item.label) {
            it.ownerName = owner.name
            it.ownerPath = owner.path
        }
        switch item.scope {
        case .userAgent, .globalAgent:
            if let running = listed[item.label] { it.loadState = running ? .running : .loaded }
            else { it.loadState = .notLoaded }
        case .globalDaemon:
            let r = Shell.run("/bin/launchctl", ["print", "system/\(item.label)"])
            if r.status == 0 { it.loadState = r.output.contains("\n\tpid = ") ? .running : .loaded }
            else if r.output.contains("Could not find service") { it.loadState = .notLoaded }
            else { it.loadState = .unknown }
        }
        return it
    }

    static func signing(ofPath path: String) -> SigningStatus {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
              let code else { return .unknown }
        let status = SecStaticCodeCheckValidityWithErrors(code, [], nil, nil)
        switch status {
        case errSecSuccess: return .signed
        case errSecCSUnsigned: return .unsigned
        default: return .invalid
        }
    }

    /// The app a launch item belongs to: the enclosing .app of its program, else a registered app matching the label.
    static func owner(program: String?, label: String) -> (name: String, path: String)? {
        if let program {
            let parts = program.split(separator: "/", omittingEmptySubsequences: true)
            if let idx = parts.firstIndex(where: { $0.hasSuffix(".app") }) {
                let appPath = "/" + parts[...idx].joined(separator: "/")
                return (appName(at: appPath), appPath)
            }
        }
        var comps = label.split(separator: ".").map(String.init)
        while comps.count >= 3 {
            let id = comps.joined(separator: ".")
            if !id.lowercased().hasPrefix("com.apple."),
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return (appName(at: url.path), url.path)
            }
            comps.removeLast()
        }
        return nil
    }

    private static func appName(at path: String) -> String {
        let plist = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") as? [String: Any]
        return (plist?["CFBundleDisplayName"] as? String) ?? (plist?["CFBundleName"] as? String)
            ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }
}
