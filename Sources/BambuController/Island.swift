import AppKit
import SwiftUI
import BambuControllerCore

/// Glass panel that grows out of the menu bar item for print status changes and errors.
/// Closes on its cross or when the menu bar item is clicked (the popover becoming key).
@MainActor final class Island {
    private var source: Printer?
    private var panel: NSPanel?
    private var keyObs: NSObjectProtocol?

    init() {
        keyObs = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] n in
            MainActor.assumeIsolated {
                guard let self, self.panel?.isVisible == true, (n.object as? NSWindow) !== self.panel else { return }
                self.source?.dismissEvent()
            }
        }
    }

    func show(_ e: Printer.PrinterEvent?, from p: Printer) {
        guard let e else {
            guard p === source, let panel, panel.isVisible else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.18; panel.animator().alphaValue = 0 }) { panel.orderOut(nil) }
            return
        }
        source = p
        let host = NSHostingView(rootView: IslandView(event: e, printer: p))
        let p = panel ?? makePanel()
        panel = p
        p.contentView = host
        p.alphaValue = 1
        let size = host.fittingSize
        p.setContentSize(size)
        if let s = NSScreen.main ?? NSScreen.screens.first {
            let f = s.visibleFrame
            // MenuBarExtra's status item lives in an NSStatusBarWindow; centre under it so the island comes out of the icon
            let item = NSApp.windows.first { $0.className == "NSStatusBarWindow" && $0.screen == s }
            let x = (item?.frame.midX ?? f.midX) - size.width / 2
            p.setFrameOrigin(NSPoint(x: min(max(x, f.minX), f.maxX - size.width), y: f.maxY - size.height))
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
                    .lineLimit(6).fixedSize(horizontal: false, vertical: true)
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
        .padding([.horizontal, .bottom], 12)
        .padding(.top, 4)
        // grow out of the menu bar item: starts as a small pill pinned to the top edge
        .scaleEffect(x: shown ? 1 : 0.15, y: shown ? 1 : 0.08, anchor: .top)
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) { shown = true } }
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
