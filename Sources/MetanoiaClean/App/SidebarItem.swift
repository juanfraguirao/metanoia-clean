import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case smartScan, systemJunk, trash, largeFiles, spaceLens, duplicates
    case uninstaller, loginItems, privacy, maintenance, monitor

    var id: String { rawValue }

    var titleKey: String { "sidebar.\(rawValue)" }

    var icon: String {
        switch self {
        case .smartScan: return "sparkles"
        case .systemJunk: return "externaldrive.badge.minus"
        case .trash: return "trash"
        case .largeFiles: return "doc.zipper"
        case .spaceLens: return "chart.pie"
        case .duplicates: return "doc.on.doc"
        case .uninstaller: return "square.and.arrow.down.on.square"
        case .loginItems: return "power"
        case .privacy: return "hand.raised"
        case .maintenance: return "wrench.and.screwdriver"
        case .monitor: return "gauge.with.dots.needle.33percent"
        }
    }
}

struct SidebarGroup: Identifiable {
    let id: String
    /// nil = no header (Smart Scan).
    let titleKey: String?
    let items: [SidebarItem]

    static let all: [SidebarGroup] = [
        .init(id: "top", titleKey: nil, items: [.smartScan]),
        .init(id: "cleanup", titleKey: "group.cleanup", items: [.systemJunk, .trash]),
        .init(id: "space", titleKey: "group.space", items: [.largeFiles, .spaceLens, .duplicates]),
        .init(id: "apps", titleKey: "group.apps", items: [.uninstaller, .loginItems]),
        .init(id: "protection", titleKey: "group.protection", items: [.privacy]),
        .init(id: "speed", titleKey: "group.speed", items: [.maintenance, .monitor]),
    ]
}

/// Shared navigation state. Modules can jump to other sections with `router.selection = .trash`.
@MainActor
final class Router: ObservableObject {
    @Published var selection: SidebarItem = Router.launchSection() ?? .smartScan
    @Published var showAbout = false

    /// Optional `--section <name>` launch argument (e.g. `--section spaceLens`),
    /// handy for screenshots and testing.
    private static func launchSection() -> SidebarItem? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--section"), i + 1 < args.count else { return nil }
        return SidebarItem(rawValue: args[i + 1])
    }
}
