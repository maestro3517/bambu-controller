import SwiftUI
import ServiceManagement
import BambuControllerCore

@main
struct BambuControllerApp: App {
    @State private var store = Printers()

    init() {
        // first run only, so turning the toggle off sticks
        if Bundle.main.bundleIdentifier != nil, !UserDefaults.standard.bool(forKey: "didAutoRegister") {
            UserDefaults.standard.set(true, forKey: "didAutoRegister")
            try? SMAppService.mainApp.register()
        }
    }

    // One menu bar item per printer (up to 3), so a click opens that printer. Declared right to left:
    // macOS puts each new item left of the ones before it. The last slot also carries printers 4+.
    var body: some Scene {
        slot(2); slot(1); slot(0)
    }
    func slot(_ i: Int) -> some Scene {
        MenuBarExtra(isInserted: Binding(get: { i == 0 || store.list.count > i }, set: { _ in })) {
            PopoverView(store: store, slot: i)
        } label: {
            MenuBarLabel(store: store, slot: i)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The live printers; Settings adds and removes them at runtime.
@MainActor @Observable final class Printers {
    var list: [Printer] = [] { didSet { list.forEach { $0.showName = list.count > 1 } } }
    let island = Island()
    init() { Printer.loadConfigs().forEach { let p = Printer(config: $0); attach(p); list.append(p) } }
    func attach(_ p: Printer) {
        p.onEvent = { [weak self, weak p] e in
            guard let self, let p else { return }
            island.show(e, from: p)
        }
        p.start()
    }
}

/// First tap arms for 3 s, second tap inside that window runs the action.
struct ConfirmButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: (Bool) -> Label
    @State private var armed = false
    @State private var reset: Task<Void, Never>?

    var body: some View {
        Button {
            if armed {
                reset?.cancel(); armed = false; action()
            } else {
                armed = true
                reset = Task {
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { armed = false }
                }
            }
        } label: { label(armed) }
    }
}

extension ConfirmButton where Label == Text {
    init(title: String, action: @escaping () -> Void) {
        self.init(action: action) { Text($0 ? "Confirm?" : title) }
    }
}

private struct RingWedge: Shape {
    var center: Double, span: Double, inner: Double, outer: Double
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        func pt(_ a: Double, _ r: Double) -> CGPoint {
            CGPoint(x: c.x + r * cos(a * .pi / 180), y: c.y + r * sin(a * .pi / 180))
        }
        let a0 = center - span / 2, steps = 29
        let angles = (0...steps).map { a0 + span * Double($0) / Double(steps) }
        var p = Path()
        p.move(to: pt(angles[0], outer))
        for a in angles.dropFirst() { p.addLine(to: pt(a, outer)) }
        for a in angles.reversed() { p.addLine(to: pt(a, inner)) }
        p.closeSubpath()
        return p
    }
}

private struct RemoteButtonStyle: ButtonStyle {
    let shape: AnyShape
    func makeBody(configuration: Configuration) -> some View { Inner(configuration: configuration, shape: shape) }
    struct Inner: View {
        let configuration: ButtonStyleConfiguration
        let shape: AnyShape
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .background(shape.fill(configuration.isPressed ? Color.accentColor.opacity(0.35) : Color.secondary.opacity(0.15)))
                .opacity(enabled ? 1 : 0.4)
        }
    }
}

extension Color {
    /// Untrusted MQTT input: 6 or 8 hex digits (RRGGBB or RRGGBBAA), else nil.
    init?(hex s: String) {
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let n = s.count == 8 ? v : v << 8 | 0xFF
        self.init(.sRGB, red: Double(n >> 24 & 0xFF) / 255, green: Double(n >> 16 & 0xFF) / 255,
                  blue: Double(n >> 8 & 0xFF) / 255, opacity: Double(n & 0xFF) / 255)
    }
}

private func heatColor(_ h: Printer.Heat) -> Color {
    switch h { case .off: .secondary; case .heating: .orange; case .ready: .red }
}

/// Per-printer colours: the saved one, else one by position so printers never share a colour by default.
let printerColors = ["0A84FF", "FF9F0A", "BF5AF2", "30D158", "FF375F", "64D2FF"]
@MainActor func printerTint(_ p: Printer, _ i: Int) -> Color {
    Color(hex: p.config?.color ?? "") ?? Color(hex: printerColors[i % printerColors.count])!
}

@ViewBuilder private func stateIcon(_ s: String) -> some View {
    switch s {
    case "PAUSE": Image(systemName: "pause.circle.fill").foregroundStyle(.yellow)
    case "FINISH": Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
    case "FAILED": Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
    default: EmptyView()
    }
}

private struct MenuBarContent: View {
    let printer: Printer
    var name: String? = nil   // set when several printers share the bar
    var tint: Color? = nil
    /// Everything sits inside one capsule; while printing the capsule itself fills with progress.
    var body: some View {
        HStack(spacing: 5) {
            if let name { Text(name).fontWeight(.bold).foregroundStyle(tint ?? .primary) }
            if !printer.connected {
                Image(systemName: "printer.fill").foregroundStyle(.gray)
                Text("—")
            } else {
                if let c = Color(hex: printer.loadedColor) {   // spool in the feeder, always shown
                    Circle().fill(c).overlay(Circle().stroke(.primary.opacity(0.6), lineWidth: 1)).frame(width: 9, height: 9)
                }
                stateIcon(printer.gcodeState)
                Image(systemName: "flame.fill").foregroundStyle(heatColor(printer.nozzleHeat))
                Text("\(Int(printer.nozzle.rounded()))°")
                Image(systemName: "square.3.layers.3d.bottom.filled").foregroundStyle(heatColor(printer.bedHeat))
                Text("\(Int(printer.bed.rounded()))°")
                if printer.isPrinting {
                    Image(systemName: "square.stack.3d.up.fill").foregroundStyle(.blue)
                    Text(printer.totalLayers > 0 ? "\(printer.layer)/\(printer.totalLayers)" : "\(printer.percent)%")
                    if let n = printer.nextPause { Image(systemName: "pause.fill").foregroundStyle(.orange); Text("\(n)") }
                    if printer.remainingMinutes > 0 {
                        let m = printer.remainingMinutes
                        Image(systemName: "clock.fill").foregroundStyle(.teal)
                        Text(m >= 60 ? "\(m / 60)h\(String(format: "%02d", m % 60))m" : "\(m)m")
                    }
                }
            }
        }
        .font(.system(size: 13, weight: .medium)).monospacedDigit().imageScale(.small)
        .foregroundStyle(.primary)
        .padding(.horizontal, 9)
        .frame(height: 20)
        .background(alignment: .leading) {
            GeometryReader { g in
                Capsule().fill(Color.gray.opacity(0.25))
                    .overlay(alignment: .leading) {
                        Capsule().fill(fill.opacity(0.55)).frame(width: g.size.width * progress)
                    }
                    .clipShape(Capsule())
                    .overlay { if let tint { Capsule().strokeBorder(tint, lineWidth: 1.5) } }
            }
        }
        .fixedSize()
    }
    var progress: Double {
        switch printer.gcodeState {
        case "FINISH", "FAILED": 1
        case _ where printer.isPrinting: min(max(Double(printer.percent) / 100, 0), 1)
        default: 0
        }
    }
    var fill: Color {
        switch printer.gcodeState { case "PAUSE": .yellow; case "FAILED": .red; default: Color(hex: printer.loadedColor) ?? .green }
    }
}

private struct MenuBarLabel: View {
    let store: Printers
    let slot: Int
    @Environment(\.colorScheme) private var scheme
    // 0 or 1 printers render as before; the empty label still shows
    private static let blank = Printer(loadConfig: false)
    var body: some View {
        let list = store.list.count < 2 ? store.list : slot < 2 ? [store.list[slot]] : Array(store.list.dropFirst(2))
        // ImageRenderer reads these in its own graph; touch them here so Observation re-renders the label
        let _ = (list.count, list.map { ($0.config, $0.connected, $0.nozzle, $0.bed, $0.nozzleHeat, $0.bedHeat, $0.gcodeState, $0.percent, $0.layer, $0.totalLayers, $0.pauseLayers, $0.nextPause, $0.loadedColor, $0.remainingMinutes) })
        let text = list.map(\.menuBarText).joined(separator: ", ")
        if let img = render(list) {
            Image(nsImage: img).accessibilityLabel(text)
        } else {
            Text(text)
        }
    }
    func render(_ list: [Printer]) -> NSImage? {
        let i = slot, p = list.first ?? Self.blank
        let content: AnyView = store.list.count < 2
            ? AnyView(MenuBarContent(printer: p))
            : AnyView(HStack(spacing: 4) {
                MenuBarContent(printer: p, name: p.config?.name ?? "Printer", tint: printerTint(p, i))
                if list.count > 1 { Text("+\(list.count - 1)").font(.system(size: 13, weight: .medium)) }
            })
        let r = ImageRenderer(content: content.environment(\.colorScheme, scheme))
        r.scale = NSScreen.main?.backingScaleFactor ?? 2
        let img = r.nsImage
        img?.isTemplate = false
        return img
    }
}

struct PopoverView: View {
    let store: Printers
    @State private var selected: Int
    @State private var showSettings: Bool
    @State private var colorRow: Int?
    @State private var nozzleText = ""
    @State private var bedText = ""
    @State private var fan = 0.0
    @State private var drafts: [PrinterConfig]
    @State private var loginError: String?
    @State private var launchAtLogin = PopoverView.loginOn
    @State private var spools: [Filament] = []
    @State private var registry = Printer.spools()  // read once, not per render
    // requiresApproval = registered, waiting for the user in System Settings > Login Items
    static var loginOn: Bool { [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) }

    private static let blank = Printer(loadConfig: false)
    /// clamped, so removing printers can't leave it out of range
    var printer: Printer { store.list.isEmpty ? Self.blank : store.list[min(selected, store.list.count - 1)] }

    let slot: Int
    init(store: Printers, slot: Int) {
        self.store = store; self.slot = slot
        _selected = State(initialValue: slot)
        _showSettings = State(initialValue: store.list.isEmpty)
        let cs = store.list.compactMap(\.config)
        _drafts = State(initialValue: cs.isEmpty ? [PrinterConfig(ip: "", serial: "", accessCode: "")] : cs)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if slot == 2 && store.list.count > 3 { tabs }  // printers 4+ share the last menu bar item
            header
            tiles.disabled(printer.controlsLocked)
            Toggle("Lamp", isOn: Binding(get: { printer.lightOn }, set: { _ in printer.toggleLight() }))
            if printer.isPrinting { printControls.disabled(printer.controlsLocked) }
            remote.disabled(printer.movementLocked)
            if printer.isPrinting && !printer.signingRequired {
                Text("Movement is locked while printing.").font(.caption).foregroundStyle(.secondary)
            }
            if printer.signingRequired {
                Text("Controls need LAN-only + Developer Mode on the printer. Status and lamp still work.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            footer
            if showSettings { settings }
        }
        .padding()
        .frame(width: 360)
        .overlay {  // selected printer's colour around the whole window
            if store.list.count > 1 {
                let i = min(selected, store.list.count - 1)
                RoundedRectangle(cornerRadius: 10).strokeBorder(printerTint(store.list[i], i), lineWidth: 3)
            }
        }
        .background(PinTop())
    }

    var tabs: some View {
        HStack(spacing: 6) {
            ForEach(store.list.indices, id: \.self) { i in
                let p = store.list[i]
                let on = i == min(selected, store.list.count - 1), c = printerTint(p, i)
                Button { selected = i; nozzleText = ""; bedText = ""; fan = Double(p.fanPercent) } label: {
                    HStack(spacing: 5) {
                        Circle().fill(on ? .white : c).frame(width: 8, height: 8)
                        Text(p.config?.name ?? "Printer").fontWeight(on ? .bold : .regular).lineLimit(1)
                        if !p.connected { Image(systemName: "wifi.slash").imageScale(.small) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .foregroundStyle(on ? .white : .primary)
                    .background(Capsule().fill(on ? c : c.opacity(0.12)))
                    .overlay(Capsule().strokeBorder(c, lineWidth: on ? 0 : 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if store.list.count > 1 {
                    let i = min(selected, store.list.count - 1)
                    Text(printer.config?.name ?? "Printer").font(.headline).foregroundStyle(printerTint(printer, i))
                }
                Text(!printer.connected ? "Offline" : printer.gcodeState.isEmpty ? "Connecting…" : printer.gcodeState == "PAUSE" ? (printer.pauseReason ?? "Paused") : printer.gcodeState.capitalized)
                    .font(.headline)
                Spacer()
                if printer.isPrinting {
                    Text("Layer \(printer.layer)/\(printer.totalLayers)")
                    Text("\(printer.remainingMinutes / 60)h \(printer.remainingMinutes % 60)m left")
                }
            }
            if printer.connected, ["RUNNING", "PREPARE", "PAUSE"].contains(printer.gcodeState), !printer.pauseLayers.isEmpty {
                let left = printer.pauseLayers.filter { $0 >= printer.layer }
                if printer.gcodeState == "PAUSE", printer.nextPause != nil, let n = printer.insertNext {
                    HStack(spacing: 6) {
                        Text("Insert").font(.headline)
                        Circle().fill(Color(hex: n.color) ?? .gray).frame(width: 14, height: 14)
                        Text(Printer.displayName(n, spools: registry)).font(.headline).lineLimit(1).truncationMode(.tail)
                    }
                }
                HStack(spacing: 4) {
                    Text(left.first.map { "Next pause: layer \($0) · \(left.count) planned" } ?? "All planned pauses done")
                    if let n = printer.insertNext {
                        Circle().fill(Color(hex: n.color) ?? .gray).frame(width: 8, height: 8)
                        Text(Printer.displayName(n, spools: registry)).lineLimit(1).truncationMode(.tail)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            if printer.isPrinting { ProgressView(value: Double(printer.percent) / 100) }
        }
    }

    var tiles: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                tempTile("Nozzle", cur: Int(printer.nozzle.rounded()), target: Int(printer.nozzleTarget), text: $nozzleText) { printer.setNozzle($0) }
                tempTile("Bed", cur: Int(printer.bed.rounded()), target: Int(printer.bedTarget), text: $bedText) { printer.setBed($0) }
            }
            GridRow {
                VStack(alignment: .leading) {
                    Text("Part fan \(Int(fan))%").font(.caption)
                    Slider(value: $fan, in: 0...100, step: 10) { editing in
                        if !editing { printer.setFan(percent: Int(fan)) }
                    }
                }
                .onAppear { fan = Double(printer.fanPercent) }
                .onChange(of: printer.fanPercent) { fan = Double($1) }
                VStack(alignment: .leading) {
                    Text("Speed").font(.caption)
                    Picker("Speed", selection: Binding(get: { printer.speedLevel }, set: { printer.setSpeed($0) })) {
                        Text("Silent").tag(1); Text("Standard").tag(2)
                        Text("Sport").tag(3); Text("Ludicrous").tag(4)
                    }.labelsHidden()
                }
            }
        }
    }

    func tempTile(_ name: String, cur: Int, target: Int, text: Binding<String>, set: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading) {
            Text("\(name) \(cur) / \(target) °C").font(.caption)
            HStack {
                TextField("°C", text: text).frame(width: 50)
                Button("Set") { if let v = Int(text.wrappedValue) { set(v) } }
            }
        }
    }

    var printControls: some View {
        HStack {
            Button(printer.gcodeState == "PAUSE" ? "Resume" : "Pause") { printer.gcodeState == "PAUSE" ? printer.resume() : printer.pause() }
            ConfirmButton(title: "Stop") { printer.stop() }
        }
        .disabled(printer.controlsLocked)
    }

    var remote: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                xyPad
                zColumn
                extruderColumn
            }
            spoolRow
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.06)))
    }

    /// Wedge button: outer ring jogs 10 mm, inner ring 1 mm. Gaps between wedges form a diagonal X.
    func wedge(_ deg: Double, inner: Bool, _ axis: Character, _ mm: Double, _ name: String) -> some View {
        let shape = RingWedge(center: deg, span: 87, inner: inner ? 27 : 50, outer: inner ? 48 : 75)
        let r = inner ? 37.5 : 62.5
        let off = CGSize(width: cos(deg * .pi / 180) * r, height: sin(deg * .pi / 180) * r)
        return Button { printer.jog(axis, mm) } label: {
            ZStack {
                Color.clear
                if inner {
                    Text("1").font(.system(size: 8)).foregroundStyle(.secondary).offset(off)
                } else {
                    VStack(spacing: 0) {
                        Text(name).font(.caption2)
                        Text("10").font(.system(size: 7)).foregroundStyle(.secondary)
                    }.offset(off)
                }
            }.frame(width: 150, height: 150)
        }
        .buttonStyle(RemoteButtonStyle(shape: AnyShape(shape)))
        .contentShape(shape)
    }

    var xyPad: some View {
        ZStack {
            wedge(-90, inner: false, "Y", 10, "Y"); wedge(0, inner: false, "X", 10, "X")
            wedge(90, inner: false, "Y", -10, "-Y"); wedge(180, inner: false, "X", -10, "-X")
            wedge(-90, inner: true, "Y", 1, ""); wedge(0, inner: true, "X", 1, "")
            wedge(90, inner: true, "Y", -1, ""); wedge(180, inner: true, "X", -1, "")
            ConfirmButton(action: { printer.home() }) { armed in
                ZStack {
                    if armed { Circle().fill(.orange) }
                    Image(systemName: armed ? "checkmark" : "house.fill").foregroundStyle(armed ? .white : .green)
                }.frame(width: 46, height: 46)
                .help(armed ? "Tap again to home" : "Home")
            }
            .buttonStyle(RemoteButtonStyle(shape: AnyShape(Circle())))
        }
        .frame(width: 150, height: 150)
    }

    func zButton(_ icon: String, _ mm: Double, _ tag: String) -> some View {
        Button { printer.jog("Z", mm) } label: {
            HStack(spacing: 2) {
                Image(systemName: icon)
                Text(tag).font(.system(size: 8)).foregroundStyle(.secondary)
            }.frame(width: 44, height: 28)
        }
        .buttonStyle(RemoteButtonStyle(shape: AnyShape(Capsule())))
    }

    var zColumn: some View {
        VStack(spacing: 4) {
            zButton("chevron.up.2", 10, "10"); zButton("chevron.up", 1, "1")
            Text("Z").font(.caption).foregroundStyle(.secondary)
            zButton("chevron.down", -1, "1"); zButton("chevron.down.2", -10, "10")
        }
    }

    func roundButton(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 32, height: 32) }
            .buttonStyle(RemoteButtonStyle(shape: AnyShape(Circle())))
            .help(help)
    }

    var extruderColumn: some View {
        VStack(spacing: 4) {
            roundButton("chevron.up", "Retract") { printer.extrude(-10) }
            Rectangle().fill(Color(hex: printer.spoolColor) ?? .secondary).frame(width: 2, height: 14)
            RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4)))
                .overlay(Circle().fill(printer.connected ? .green : .gray).frame(width: 12, height: 12))
                .frame(width: 30, height: 38)
            roundButton("chevron.down", "Extrude") { printer.extrude(10) }
            Text("Extruder").font(.caption2).foregroundStyle(.secondary)
        }
    }

    var spoolRow: some View {
        HStack {
            Circle().fill(Color(hex: printer.loadedColor) ?? Color(hex: printer.spoolColor) ?? .gray).frame(width: 28, height: 28)
                .overlay(Circle().stroke(Color.secondary.opacity(0.5)))
                .overlay(Circle().fill(Color(nsColor: .windowBackgroundColor)).frame(width: 10, height: 10))
            if printer.hasAMS {
                HStack(spacing: 6) {
                    ForEach(Array(printer.amsTrays.enumerated()), id: \.offset) { i, t in
                        Group {
                            if let t { Circle().fill(Color(hex: t.color) ?? .gray) } else { Circle().strokeBorder(Color.secondary) }
                        }
                        .frame(width: 14, height: 14)
                        .padding(3)
                        .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: i == printer.trayNow ? 2 : 0))
                        .help(t.map { "Slot \(i + 1): \($0.name) \($0.type)" } ?? "Slot \(i + 1): empty")
                    }
                }
            } else {
                Menu(registry.first { $0.color == printer.loadedColor }?.name ?? "Which spool is loaded?") {
                    ForEach(registry.indices, id: \.self) { i in let sp = registry[i];  Button(sp.name) { printer.setLoaded(sp.color) } }
                    if !registry.isEmpty { Divider() }
                    Button("Edit spools…") { showSettings = true }
                }
                .font(.caption).lineLimit(1)
            }
            Spacer()
            ConfirmButton(title: "Unload") { printer.unloadExternal() }.buttonStyle(.bordered).fixedSize()
            ConfirmButton(title: "Load") { printer.loadExternal() }.buttonStyle(.bordered).fixedSize()
        }
    }

    var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(printer.connected ? .green : .gray).frame(width: 8, height: 8)
                Text(printer.connected ? "Connected · LAN" : "Offline").font(.caption)
                Spacer()
                Button("Settings") { showSettings.toggle() }
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            if let e = printer.lastError { Text(e).font(.caption).foregroundStyle(.red) }
        }
    }

    var settings: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(drafts.indices, id: \.self) { i in
                let d = $drafts[i]
                HStack {
                    TextField("Name", text: d.name)
                    TextField("IP", text: d.ip)
                    Button { drafts.remove(at: i) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                }
                HStack {
                    TextField("Serial", text: d.serial)
                    SecureField("Access code", text: d.accessCode)
                }
                HStack(spacing: 4) {
                    let cur = d.wrappedValue.color.isEmpty ? printerColors[i % printerColors.count] : d.wrappedValue.color
                    ForEach(printerColors, id: \.self) { h in
                        Button { d.wrappedValue.color = h } label: {
                            Circle().fill(Color(hex: h)!).frame(width: 16, height: 16)
                                .overlay(Circle().stroke(.primary, lineWidth: h == cur ? 2 : 0).padding(-2))
                        }.buttonStyle(.plain)
                    }
                }.padding(.bottom, 4)
            }
            Button("Add printer") { drafts.append(PrinterConfig(name: "Printer \(drafts.count + 1)", color: printerColors[drafts.count % printerColors.count], ip: "", serial: "", accessCode: "")) }
            Toggle("Launch at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in
                    guard on != Self.loginOn else { return }  // also stops the write-back below from looping
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { loginError = error.localizedDescription }
                    launchAtLogin = Self.loginOn
                }
            if let e = loginError { Text(e).font(.caption).foregroundStyle(.red) }
            Text("Spools").font(.caption).foregroundStyle(.secondary)
            ForEach(spools.indices, id: \.self) { i in
                let sp = $spools[i]
                HStack(spacing: 6) {
                    TextField("Name", text: sp.name)
                    Button { colorRow = colorRow == i ? nil : i } label: {
                        RoundedRectangle(cornerRadius: 4).fill(Color(hex: sp.wrappedValue.color) ?? .gray)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.secondary.opacity(0.6)))
                            .frame(width: 38, height: 20)
                    }.buttonStyle(.plain).help("Spool colour")
                    TextField("Type", text: sp.type).frame(width: 70)
                    Button { spools.remove(at: i) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                }
                if colorRow == i { palette(i) }
            }
            Button("Add spool") { spools.append(Filament(name: "", color: "888888", type: "PLA")) }
            let cs = drafts.map { d in
                let t = { (s: String) in s.trimmingCharacters(in: .whitespaces) }
                return PrinterConfig(name: t(d.name).isEmpty ? "Printer" : t(d.name), color: d.color, ip: t(d.ip), serial: t(d.serial), accessCode: t(d.accessCode))
            }.filter { !$0.ip.isEmpty && !$0.serial.isEmpty && !$0.accessCode.isEmpty }
            Button("Save") {
                var seen = Set<String>()
                let cs = cs.filter { seen.insert($0.serial).inserted }
                Printer.saveConfigs(cs)
                let old = store.list
                var new: [Printer] = []
                for c in cs {
                    if let p = old.first(where: { $0.config?.serial == c.serial }) {
                        if p.config != c { if var o = p.config, { o.name = c.name; o.color = c.color; return o == c }() { p.config = o } else { p.save(c) } }
                        new.append(p)
                    } else { let p = Printer(config: c); store.attach(p); new.append(p) }
                }
                old.filter { p in !new.contains { $0 === p } }.forEach { $0.shutdown() }
                store.list = new
                drafts = cs.isEmpty ? [PrinterConfig(ip: "", serial: "", accessCode: "")] : cs
                Printer.saveSpools(spools.filter { !$0.name.isEmpty })
                registry = Printer.spools()
                showSettings = false
            }.disabled(cs.isEmpty)
        }
        .onAppear { spools = Printer.spools() }
    }

    /// Inline colours: the system colour panel can't be used from a menu bar window (it opens behind it, and clicking
    /// it closes the window). Hex must match the slicer's colour exactly for the spool name to show at a pause.
    static let swatches = ["000000", "FFFFFF", "8E9089", "C12E1F", "FF6A13", "F4EE2A", "00AE42", "0A2989", "5E43B7", "F55A74"]
    func palette(_ i: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(Self.swatches, id: \.self) { h in
                Button { if spools.indices.contains(i) { spools[i].color = h } } label: {
                    Circle().fill(Color(hex: h) ?? .gray).overlay(Circle().stroke(.secondary.opacity(0.6))).frame(width: 16, height: 16)
                }.buttonStyle(.plain)
            }
            TextField("Hex", text: Binding(
                get: { spools.indices.contains(i) ? spools[i].color : "" },
                set: { v in if spools.indices.contains(i) { spools[i].color = String(v.uppercased().filter(\.isHexDigit).prefix(6)) } }
            )).frame(width: 64)
        }
    }
}

/// MenuBarExtra opens its window with a gap under the menu bar, and leaves one when the content shrinks
/// (a print finishing drops the progress rows); pin its top to the visible frame.
private struct PinTop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { V() }
    func updateNSView(_ v: NSView, context: Context) {}
    private final class V: NSView {
        private var observers: [NSObjectProtocol] = []
        private var timer: Timer?
        override func viewDidMoveToWindow() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            timer?.invalidate()
            guard let w = window else { return }
            var last: CGFloat = 0
            let pin = { [weak w, weak self] (settled: Bool) in
                guard let w, let self, w.isVisible, let s = w.screen ?? NSScreen.main else { return }
                let c = self.convert(self.bounds, to: nil)  // the popover content, in window coordinates
                // the window can stay taller than its content after the content shrinks, leaving empty space on top.
                // Shrink only once the content height held still for a whole timer tick: shrinking mid-animation
                // (a section collapsing) fights SwiftUI's own resize and the popover jumps and flickers.
                let shrink = settled && c.height == last && w.frame.height - c.maxY > 1 && c.height > 0
                if settled { last = c.height }
                let h = shrink ? c.height : w.frame.height
                let f = NSRect(x: w.frame.minX, y: s.visibleFrame.maxY - h, width: w.frame.width, height: h)
                if f != w.frame { w.setFrame(f, display: true) }
            }
            // ponytail: 10 Hz catch-all for frame changes no notification reports; only works while the window shows
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in pin(true) }
            // MenuBarExtra can set its own frame after these fire (reopen, animated resize), so pin again on the
            // next run loop pass; didUpdate (once per event) catches anything left
            for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { _ in
                    pin(false); DispatchQueue.main.async { pin(false) }
                })
            }
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: w, queue: .main) { _ in pin(false) })
            pin(false)
        }
    }
}
