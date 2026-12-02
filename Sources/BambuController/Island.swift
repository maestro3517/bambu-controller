import AppKit
import SwiftUI
import BambuControllerCore

/// Floating glass panel under the menu bar for print status changes and errors.
@MainActor final class Island {
    private let printer: Printer
    private var panel: NSPanel?

    init(printer: Printer) { self.printer = printer }

    func show(_ e: Printer.PrinterEvent?) {
        guard let e else { panel?.orderOut(nil); return }
        let host = NSHostingView(rootView: IslandView(event: e, printer: printer))
        let p = panel ?? makePanel()
        panel = p
        p.contentView = host
        let size = host.fittingSize
        p.setContentSize(size)
        if let f = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.maxY - size.height - 8))
        }
        p.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.ignoresMouseEvents = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        return p
    }
}

private struct IslandView: View {
    let event: Printer.PrinterEvent
    let printer: Printer
    @State private var shown = false

    var body: some View {
        let content = HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon.0).font(.title2).foregroundStyle(icon.1)
            VStack(alignment: .leading, spacing: 4) {
                Text(event.title).font(.headline)
                Text(event.message).font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if let f = event.filament {
                    HStack(spacing: 6) {
                        Text("Insert").font(.caption.bold())
                        Circle().fill(Color(hex: f.color) ?? .gray).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(.secondary.opacity(0.5), lineWidth: 0.5))
                        Text(Printer.displayName(f)).font(.caption)
                    }
                }
            }
            Spacer(minLength: 0)
            Button { printer.dismissEvent() } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).accessibilityLabel("Dismiss")
        }
        .padding(14)
        .frame(width: 340)
        Group {
            if #available(macOS 26, *) {
                content.glassEffect(.regular, in: .rect(cornerRadius: 22))
            } else {
                content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
            }
        }
        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
        .padding(12)
        .scaleEffect(shown ? 1 : 0.9)
        .offset(y: shown ? 0 : -12)
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { shown = true } }
    }

    private var icon: (String, Color) {
        switch event.kind {
        case .paused: ("pause.circle.fill", .yellow)
        case .finished: ("checkmark.circle.fill", .green)
        case .failed, .error: ("xmark.octagon.fill", .red)
        case .started, .resumed: ("play.circle.fill", .blue)
        }
    }
}
