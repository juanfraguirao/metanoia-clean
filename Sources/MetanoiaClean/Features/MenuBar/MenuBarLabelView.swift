import SwiftUI
import AppKit

/// Metanoia glyph (window outline, title bar, two text lines) drawn as a monochrome template image.
enum MenuBarGlyph {
    static let image: NSImage = {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: true) { _ in
            NSColor.black.setStroke(); NSColor.black.setFill()
            let frame = NSBezierPath(roundedRect: NSRect(x: 2, y: 3, width: 14, height: 12), xRadius: 3.2, yRadius: 3.2)
            frame.lineWidth = 1.5
            frame.stroke()
            let bar = NSBezierPath()
            bar.move(to: NSPoint(x: 2, y: 6.6)); bar.line(to: NSPoint(x: 16, y: 6.6))
            bar.lineWidth = 1.2
            bar.stroke()
            for (y, w) in [(9.2, 6.0), (11.8, 3.8)] {
                NSBezierPath(roundedRect: NSRect(x: 8.2, y: y, width: w, height: 1.3), xRadius: 0.65, yRadius: 0.65).fill()
            }
            NSBezierPath(roundedRect: NSRect(x: 4.4, y: 9.2, width: 2.6, height: 3.6), xRadius: 0.8, yRadius: 0.8).fill()
            return true
        }
        img.isTemplate = true
        return img
    }()
}

/// Status item label: template glyph plus optional CPU % (`menuBarShowCPU`).
/// While the CPU text is on, it samples every 2 s with the same lightweight adapter.
struct MenuBarLabelView: View {
    @AppStorage("menuBarShowCPU") private var showCPU = false
    @StateObject private var adapter = MenuBarMetricsAdapter()

    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: MenuBarGlyph.image)
            if showCPU { Text(MenuBarFormat.percent(adapter.metrics.cpu)).monospacedDigit() }
        }
        .task(id: showCPU) {
            guard showCPU else { adapter.stop(); return }
            adapter.start()
            // The label is always on screen: keep the watchdog fed while the task lives.
            while !Task.isCancelled {
                adapter.markRendered()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            adapter.stop()
        }
    }
}
