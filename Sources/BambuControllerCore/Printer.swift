import Foundation
import Observation
import Security
import UserNotifications

package struct PrinterConfig: Codable, Equatable {
    package var name: String
    /// Hex colour that tells printers apart in the menu bar and tabs; "" = by position.
    package var color: String
    package var ip: String
    package var serial: String
    package var accessCode: String
    package init(name: String = "Printer", color: String = "", ip: String, serial: String, accessCode: String) {
        self.name = name; self.color = color; self.ip = ip; self.serial = serial; self.accessCode = accessCode
    }
    package init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Printer"
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        ip = try c.decode(String.self, forKey: .ip)
        serial = try c.decode(String.self, forKey: .serial)
        accessCode = try c.decode(String.self, forKey: .accessCode)
    }
}

@MainActor @Observable
package final class Printer {
    package var config: PrinterConfig?
    package internal(set) var connected = false  // internal setter: tests override it
    package private(set) var nozzle = 0.0
    package private(set) var nozzleTarget = 0.0
    package private(set) var bed = 0.0
    package private(set) var bedTarget = 0.0
    package private(set) var percent = 0
    package private(set) var remainingMinutes = 0
    package private(set) var gcodeState = ""
    package private(set) var layer = 0
    package private(set) var totalLayers = 0
    package private(set) var fanPercent = 0
    package private(set) var speedLevel = 0
    package private(set) var lightOn = false
    package private(set) var signingRequired = false
    package private(set) var lastError: String?
    package private(set) var spoolType = ""
    package private(set) var spoolColor = ""
    package private(set) var gcodeFile = ""
    package private(set) var subtaskName = ""
    package private(set) var preparePercent = 0
    package private(set) var stgCur = 0
    package internal(set) var pauseLayers: [Int] = []  // internal setter: tests override it
    /// Colour (RRGGBB) of the spool in the feeder. Follows the AMS tray in use, else the job's spool list while a
    /// print runs, else the spool picked by hand; kept after the print.
    package private(set) var loadedColor = ""
    package private(set) var amsTrays: [Filament?] = []  // flat: index = ams * 4 + tray
    package private(set) var trayNow = 255  // 254 = external spool, 255 = none
    package var hasAMS: Bool { !amsTrays.isEmpty }
    package internal(set) var jobFilaments: [Filament] = []  // internal setter: tests override it
    /// The spool to put in at the next pause.
    package var insertNext: Filament? {
        let i = Self.colorIndex(pauses: pauseLayers, layer: layer, state: gcodeState) + 1
        return jobFilaments.indices.contains(i) ? jobFilaments[i] : nil
    }
    package struct PrinterEvent: Equatable, Identifiable {
        package enum Kind { case started, paused, resumed, finished, failed, error }
        package let id = UUID()
        package let kind: Kind
        package let title: String
        package let message: String
        package let filament: Filament?
        package init(kind: Kind, title: String, message: String, filament: Filament? = nil) {
            self.kind = kind; self.title = title; self.message = message; self.filament = filament
        }
    }
    package private(set) var event: PrinterEvent?
    @ObservationIgnored package var onEvent: ((PrinterEvent?) -> Void)?
    @ObservationIgnored private var lastPrintError = 0
    @ObservationIgnored private var seenHMS = Set<String>()
    @ObservationIgnored private var funSigned = false
    @ObservationIgnored private var rejected = false  // firmware said "MQTT Command verification failed"; cleared on new settings
    @ObservationIgnored private var hmsTable: [String: String] = [:]
    @ObservationIgnored private var hmsRequested = false
    @ObservationIgnored private var persist = false
    @ObservationIgnored package var showName = false
    @ObservationIgnored package var jobColors: (String, String) -> [String]? = { Printer.registryColors(subtaskName: $0, gcodeFile: $1) }
    @ObservationIgnored private var jobLooked = false
    @ObservationIgnored private var jobCols: [String] = []

    @ObservationIgnored private var client: MQTTClient?
    @ObservationIgnored private var lightNode: String?
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var jobKey = "|"
    @ObservationIgnored private var fetchedJob = ""

    package init(loadConfig: Bool = true) {
        if loadConfig, let c = Self.loadConfigs().first { config = c; persist = true; loadedColor = Self.loadLoadedColor(serial: c.serial) }
    }

    package convenience init(config: PrinterConfig) {
        self.init(loadConfig: false)
        self.config = config
        persist = true
        loadedColor = Self.loadLoadedColor(serial: config.serial)
    }

    package static func colorKey(_ serial: String) -> String { "loadedColor.\(serial)" }

    private static func loadLoadedColor(serial: String) -> String {
        let k = colorKey(serial), d = UserDefaults.standard
        if let c = d.string(forKey: k) { return c }
        // One-time move of the single legacy colour (also from the pre-rename defaults domain) to the first printer that loads.
        let old = UserDefaults(suiteName: "local.bambubar")
        guard let c = d.string(forKey: "loadedColor") ?? old?.string(forKey: "loadedColor") else { return "" }
        d.set(c, forKey: k)
        d.removeObject(forKey: "loadedColor")
        old?.removeObject(forKey: "loadedColor")
        return c
    }

    // MARK: derived

    package var isPrinting: Bool { ["RUNNING", "PREPARE", "PAUSE"].contains(gcodeState) }
    package var nextPause: Int? {
        if pauseLayers.isEmpty { return nil }
        if gcodeState == "PAUSE" { return pauseLayers.contains(layer) ? layer : nil }
        if gcodeState == "RUNNING" || gcodeState == "PREPARE" { return pauseLayers.first { $0 >= layer } }
        return nil
    }
    package var pauseReason: String? { gcodeState == "PAUSE" ? Printer.pauseReason(stg: stgCur) : nil }
    package var movementLocked: Bool { signingRequired || isPrinting }
    package var controlsLocked: Bool { signingRequired }
    package var menuBarText: String {
        guard connected else { return "—" }
        let t = "\(Int(nozzle.rounded()))° \(Int(bed.rounded()))°"
        return isPrinting ? "\(t) \(percent)%" : t
    }
    package enum Heat { case off, heating, ready }
    package static func heat(_ current: Double, _ target: Double) -> Heat { target < 1 ? .off : current < target - 5 ? .heating : .ready }
    package var nozzleHeat: Heat { Self.heat(nozzle, nozzleTarget) }
    package var bedHeat: Heat { Self.heat(bed, bedTarget) }

    // MARK: connection

    package func start() {
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        connect()
    }

    package func save(_ c: PrinterConfig) {
        config = c
        seenHMS = []; lastPrintError = 0; rejected = false; signingRequired = funSigned
        disconnect()
        connect()
    }

    private func connect() {
        guard let c = config else { stopped = true; return }
        stopped = false
        loadHMS()
        let m = MQTTClient(host: c.ip, serial: c.serial, accessCode: c.accessCode)
        client = m
        m.onMessage = { [weak self, weak m] d in MainActor.assumeIsolated { if let self, let m, self.client === m { self.apply(d) } } }
        m.onState = { [weak self, weak m] up in
            MainActor.assumeIsolated { if let self, let m, self.client === m { self.onState(up) } }
        }
        m.connect()
    }

    package func shutdown() { stopped = true; disconnect() }  // not stop(): that cancels the print

    private func disconnect() {
        stopped = true
        client?.disconnect()
        client = nil
        connected = false
    }

    private func onState(_ up: Bool) {
        connected = up
        if up {
            lastError = nil
            send(#"{"pushing":{"sequence_id":"0","command":"pushall","version":1,"push_target":1}}"#)
            send(#"{"info":{"sequence_id":"0","command":"get_version"}}"#)
        } else if !stopped {
            let m = client
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                MainActor.assumeIsolated { if let self, !self.stopped, self.client === m { self.connect() } }
            }
        }
    }

    private func send(_ s: String) { client?.publish(Data(s.utf8)) }

    // MARK: state merge (printer sends deltas on the A1 mini: only touch keys that are present)

    func apply(_ data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let p = root["print"] as? [String: Any] else { return }
        func num(_ k: String) -> Double? {
            if let n = p[k] as? NSNumber { return n.doubleValue }
            if let s = p[k] as? String { return Double(s) }
            return nil
        }
        if let v = num("nozzle_temper") { nozzle = v }
        if let v = num("nozzle_target_temper") { nozzleTarget = v }
        if let v = num("bed_temper") { bed = v }
        if let v = num("bed_target_temper") { bedTarget = v }
        if let v = (p["bed_temp"] as? NSNumber)?.intValue {
            bed = Double(v & 0xFFFF); bedTarget = Double(v >> 16)
        }
        if let v = num("mc_percent") { percent = Int(v) }
        if let v = num("mc_remaining_time") { remainingMinutes = Int(v) }
        if let v = num("layer_num") { layer = Int(v) }
        if let v = num("total_layer_num") { totalLayers = Int(v) }
        if let v = num("cooling_fan_speed") { fanPercent = Int((v * 100 / 15).rounded()) }
        if let v = num("spd_lvl") { speedLevel = Int(v) }
        if let v = p["gcode_file"] as? String { gcodeFile = v }
        if let v = p["subtask_name"] as? String { subtaskName = v }
        if let v = num("gcode_file_prepare_percent") { preparePercent = Int(v) }
        if let v = num("stg_cur") { stgCur = Int(v) }
        if let t = p["vt_tray"] as? [String: Any] {
            if let s = t["tray_type"] as? String { spoolType = s }
            if let c = t["tray_color"] as? String { spoolColor = c }
        }
        if let a = p["ams"] as? [String: Any] {
            if let s = a["tray_now"] as? String, let v = Int(s) { trayNow = v }
            if let units = a["ams"] as? [[String: Any]] {
                var t: [Filament?] = []
                for (ui, u) in units.enumerated() {
                    for (ti, tr) in ((u["tray"] as? [[String: Any]]) ?? []).enumerated() {
                        let i = (Int(u["id"] as? String ?? "") ?? ui) * 4 + (Int(tr["id"] as? String ?? "") ?? ti)
                        while t.count <= i { t.append(nil) }
                        let (ty, col) = (tr["tray_type"] as? String ?? "", tr["tray_color"] as? String ?? "")
                        guard !ty.isEmpty || !col.isEmpty else { continue }
                        let sub = tr["tray_sub_brands"] as? String ?? ""
                        t[i] = Filament(name: sub.isEmpty ? ty : sub, color: Self.hex(col) ?? "", type: ty)
                    }
                }
                amsTrays = t
            }
            if trayNow < 254, trayNow < amsTrays.count, let f = amsTrays[trayNow], !f.color.isEmpty { setLoaded(f.color) }
        }
        if let v = num("print_error"), Int(v) != lastPrintError {
            lastPrintError = Int(v)
            if lastPrintError != 0 {
                let code = Self.errorCode(lastPrintError)
                raise(.init(kind: .error, title: "Printer error", message: errorText(code)))
            }
        }
        if let h = p["hms"] as? [[String: Any]] {
            for e in h {
                guard let a = (e["attr"] as? NSNumber)?.intValue, let c = (e["code"] as? NSNumber)?.intValue else { continue }
                let code = Self.hmsCode(attr: a, code: c)
                // The firmware rejected an unsigned command: the `fun` bit is not always set (cloud-mode A1 mini), so lock here too.
                let verify = code == "0500_0500_0001_0007"
                if verify { rejected = true; signingRequired = true }
                if seenHMS.insert(code).inserted {
                    raise(verify ? .init(kind: .error, title: "Command rejected",
                                         message: "The printer only accepts controls in LAN-only mode with Developer Mode on. Status still works.")
                                 : .init(kind: .error, title: "Printer alert", message: errorText(code)))
                }
            }
        }
        if let l = (p["lights_report"] as? [[String: Any]])?.first(where: { $0["node"] is String }) {
            lightNode = lightNode ?? (l["node"] as? String)
            lightOn = (l["mode"] as? String) == "on"
        }
        if let f = p["fun"] as? String, let v = UInt64(f, radix: 16) { funSigned = v & 0x20000000 != 0; signingRequired = funSigned || rejected }
        if let r = (p["result"] as? String)?.lowercased(), r == "fail" || r == "failed" {
            lastError = (p["reason"] as? String) ?? "Command failed"
        }
        var transition: (old: String, new: String)?
        if let s = p["gcode_state"] as? String {
            if !gcodeState.isEmpty, gcodeState != s { transition = (gcodeState, s) }
            gcodeState = s
        }
        let key = subtaskName + "|" + gcodeFile
        if key != jobKey { jobKey = key; pauseLayers = []; jobFilaments = []; fetchedJob = ""; jobLooked = false; jobCols = [] }
        if isPrinting {
            if !jobLooked {
                jobLooked = true
                jobCols = jobColors(subtaskName, gcodeFile) ?? []
                if case let cols = jobCols, !cols.isEmpty {
                    let sp = persist ? Self.spools() : []
                    jobFilaments = cols.map { c in
                        let h = Self.hex(c) ?? c
                        let m = sp.first { $0.color == h }
                        return Filament(name: m?.name ?? "", color: h, type: m?.type ?? "")
                    }
                }
            }
            if !(hasAMS && trayNow < 254), !jobFilaments.isEmpty,
               case let c = jobFilaments[min(Self.colorIndex(pauses: pauseLayers, layer: layer, state: gcodeState), jobFilaments.count - 1)].color,
               !c.isEmpty { setLoaded(c) }
        }
        if let (old, s) = transition { raiseTransition(old, s) }
        // only for a live job (not the last finished one at launch); while PREPARE wait until the file is on the printer
        if let c = config, key != "|", fetchedJob != key, isPrinting, gcodeState != "PREPARE" || preparePercent >= 99 {
            fetchedJob = key
            let (file, task) = (gcodeFile, subtaskName)
            Task.detached { [weak self] in
                let plan = await Self.fetchPauseLayers(c, gcodeFile: file, subtaskName: task)
                await MainActor.run { [weak self] in
                    guard let self, !self.stopped, self.jobKey == key, let plan else { return }
                    self.pauseLayers = plan.pauses
                    if self.jobCols.isEmpty { self.jobFilaments = plan.filaments }  // registry colours win
                }
            }
        }
    }

    // MARK: loaded spool

    package func setLoaded(_ hex: String) {
        let h = hex.replacingOccurrences(of: "#", with: "").uppercased()
        guard h != loadedColor else { return }
        loadedColor = h
        if persist { UserDefaults.standard.set(h, forKey: Self.colorKey(config?.serial ?? "")) }
    }
    /// Which colour of a job is in the nozzle: one step per pause already passed (a pause at layer L is passed once it resumes).
    package static func colorIndex(pauses: [Int], layer: Int, state: String) -> Int {
        pauses.filter { $0 < layer || ($0 == layer && state != "PAUSE") }.count
    }
    static func key(_ s: String) -> String {
        var n = (s as NSString).lastPathComponent.lowercased()
        for e in [".gcode.3mf", ".3mf", ".gcode"] where n.hasSuffix(e) { n.removeLast(e.count) }
        return n.replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: " ", with: "-")
    }

    // Test seams: the CLT Testing module cannot be imported next to Foundation, so test files stay Foundation-free.
    func apply(print p: [String: Any]) { apply(Self.data(["print": p])) }
    static func data(_ d: [String: Any]) -> Data { Data(json(d).utf8) }
    /// Decode then re-encode with sorted keys, so equal dictionaries compare equal as strings.
    static func normalized(_ s: String) -> String {
        json((try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any]) ?? [:])
    }

    package func dismissEvent() { event = nil; onEvent?(nil) }

    private func raise(_ e: PrinterEvent) {
        var e = e
        if showName { e = .init(kind: e.kind, title: "\(config?.name ?? "Printer") · " + e.title, message: e.message, filament: e.filament) }
        event = e
        onEvent?(e)
        let ins = e.filament.map { " · insert " + Self.displayName($0, spools: persist ? Self.spools() : []) } ?? ""
        if [.paused, .finished, .failed, .error].contains(e.kind) { notify(e.title, e.message + ins) }
    }

    private func raiseTransition(_ old: String, _ s: String) {
        switch s {
        case "RUNNING" where old == "PAUSE": raise(.init(kind: .resumed, title: "Print resumed", message: subtaskName))
        case "RUNNING" where ["PREPARE", "IDLE", "FINISH", "FAILED"].contains(old): raise(.init(kind: .started, title: "Print started", message: subtaskName))
        case "PAUSE" where old == "RUNNING":
            let next = nextPause != nil ? insertNext : nil
            raise(.init(kind: .paused, title: pauseReason ?? "Paused", message: "Layer \(layer)/\(totalLayers)", filament: next))
        case "FINISH": raise(.init(kind: .finished, title: "Print finished", message: subtaskName))
        case "FAILED": raise(.init(kind: .failed, title: "Print failed", message: subtaskName))
        default: break
        }
    }

    // MARK: error text (Bambu's public HMS table, cached for a week)

    nonisolated static func errorCode(_ v: Int) -> String { String(format: "%04lX_%04lX", v >> 16, v & 0xFFFF) }
    nonisolated static func hmsCode(attr: Int, code: Int) -> String {
        String(format: "%04lX_%04lX_%04lX_%04lX", attr >> 16, attr & 0xFFFF, code >> 16, code & 0xFFFF)
    }
    private func errorText(_ code: String) -> String {
        hmsTable[code.replacingOccurrences(of: "_", with: "")] ?? "Code \(code)"
    }
    private static func hmsFile(_ model: Substring) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "BambuController/hms_\(model)_en.json")
    }
    nonisolated private static func parseHMS(_ d: Data) -> [String: String] {
        guard let data = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["data"] as? [String: Any] else { return [:] }
        var t: [String: String] = [:]
        for k in ["device_hms", "device_error"] {
            for e in ((data[k] as? [String: Any])?["en"] as? [[String: Any]]) ?? [] {
                if let c = e["ecode"] as? String, let i = e["intro"] as? String, !i.isEmpty { t[c.uppercased()] = i }
            }
        }
        return t
    }
    private func loadHMS() {
        guard persist, !hmsRequested, let c = config else { return }
        hmsRequested = true
        let f = Self.hmsFile(c.serial.prefix(3))
        let cached = try? Data(contentsOf: f)
        let age = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).flatMap { $0 }
        let fresh = age.map { $0.timeIntervalSinceNow > -7 * 86400 } ?? false
        // only the first 3 serial characters (the model) are sent
        let url = URL(string: "https://e.bambulab.com/query.php?lang=en&d=\(c.serial.prefix(3))")
        // parse off the main actor: the table is several MB
        Task.detached { [weak self] in
            let old = cached.map(Self.parseHMS) ?? [:]
            if !old.isEmpty { await MainActor.run { [weak self] in self?.hmsTable = old } }
            guard !(fresh && !old.isEmpty), let url, let (d, _) = try? await URLSession.shared.data(from: url) else { return }
            let t = Self.parseHMS(d)
            guard !t.isEmpty else { return }
            try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: f)
            await MainActor.run { [weak self] in self?.hmsTable = t }
        }
    }

    private func notify(_ title: String, _ body: String = "") {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    // MARK: command builders (pure, so tests compare exact strings)

    static func json(_ dict: [String: Any]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }

    static func gcodeLine(_ lines: [String]) -> String {
        #"{"print":{"sequence_id":"0","command":"gcode_line","param":"# + jsonString(lines.joined(separator: "\n") + "\n") + "}}"
    }

    static func pauseReason(stg: Int) -> String {
        switch stg {
        case 5, 30: "Planned pause"
        case 16: "Paused by you"
        case 6: "Filament ran out"
        default: "Paused"
        }
    }

    /// Raw (unencoded) FTPS paths where the printer may keep the job's 3mf.
    nonisolated static func pausePaths(gcodeFile: String, subtaskName: String) -> [String] {
        var all: [String] = []
        if gcodeFile.hasSuffix(".3mf") { all.append("/cache/" + gcodeFile) }
        if !subtaskName.isEmpty { all += ["/cache/\(subtaskName).3mf", "/cache/\(subtaskName).gcode.3mf"] }
        if !gcodeFile.isEmpty { all.append("/" + gcodeFile) }
        if !subtaskName.isEmpty { all.append("/\(subtaskName).gcode.3mf") }
        var seen = Set<String>()
        return all.filter { seen.insert($0).inserted }
    }

    private static func jsonString(_ s: String) -> String {
        let d = try? JSONSerialization.data(withJSONObject: [s], options: [.withoutEscapingSlashes])
        let a = String(decoding: d ?? Data(), as: UTF8.self)  // ["..."]
        return String(a.dropFirst().dropLast())
    }

    static func nozzleCommand(_ t: Int) -> String { gcodeLine(["M104 S\(min(max(t, 0), 300))"]) }
    static func bedCommand(_ t: Int) -> String { gcodeLine(["M140 S\(min(max(t, 0), 80))"]) }
    static func fanCommand(_ p: Int) -> String {
        gcodeLine(["M106 P1 S\(Int((Double(min(max(p, 0), 100)) * 255 / 100).rounded()))"])
    }
    static func speedCommand(_ l: Int) -> String {
        json(["print": ["sequence_id": "0", "command": "print_speed", "param": "\(min(max(l, 1), 4))"]])
    }
    static func lightCommand(node: String, on: Bool) -> String {
        json(["system": ["sequence_id": "0", "command": "ledctrl", "led_node": node, "led_mode": on ? "on" : "off",
                         "led_on_time": 500, "led_off_time": 500, "loop_times": 1, "interval_time": 1000]])
    }
    static func jogGcode(axis: Character, mm: Double) -> String {
        let a = String(axis).uppercased()
        // NEEDS ON-DEVICE CHECK: Bambu Studio inverts Y and Z jogs on non-CoreXY printers (A1 mini).
        // This is the single place the sign flips; remove it if the A1 mini moves the wrong way.
        let signed = (a == "Y" || a == "Z") ? -mm : mm
        let feed = a == "Z" ? 1200 : 3000
        return "M211 S \nM211 X1 Y1 Z1\nM1002 push_ref_mode\nG91 \nG1 \(a)\(String(format: "%.1f", signed)) F\(feed)\nM1002 pop_ref_mode\nM211 R\n"
    }
    static func extrudeGcode(_ mm: Double) -> String { "M83 \nG0 E\(String(format: "%.1f", mm)) F900\n" }
    static func filamentCommand(slot: Int) -> String {
        json(["print": ["sequence_id": "0", "command": "ams_change_filament", "ams_id": 255, "slot_id": slot,
                        "target": 255, "curr_temp": 220, "tar_temp": 220]])
    }
    static func printCommand(_ c: String) -> String { json(["print": ["sequence_id": "0", "command": c]]) }

    // gcode_line wants lines, jogGcode/extrudeGcode are already newline-terminated blocks
    private static func block(_ g: String) -> String { gcodeLine([String(g.dropLast())]) }

    // MARK: commands

    package func setNozzle(_ t: Int) { if !controlsLocked { send(Self.nozzleCommand(t)) } }
    package func setBed(_ t: Int) { if !controlsLocked { send(Self.bedCommand(t)) } }
    package func setFan(percent p: Int) { if !controlsLocked { send(Self.fanCommand(p)) } }
    package func setSpeed(_ level: Int) { if !controlsLocked { send(Self.speedCommand(level)) } }
    package func toggleLight() {
        guard connected else { return }
        send(Self.lightCommand(node: lightNode ?? "chamber_light", on: !lightOn))
        lightOn.toggle()
    }
    package func jog(_ axis: Character, _ mm: Double) {
        if !movementLocked { send(Self.block(Self.jogGcode(axis: axis, mm: mm))) }
    }
    package func home() { if !movementLocked { send(Self.gcodeLine(["G28 "])) } }
    package func extrude(_ mm: Double) { if !movementLocked { send(Self.block(Self.extrudeGcode(mm))) } }
    package func loadExternal() { if !movementLocked { send(Self.filamentCommand(slot: 0)) } }
    package func unloadExternal() { if !movementLocked { send(Self.filamentCommand(slot: 255)) } }
    package func pause() { if !controlsLocked { send(Self.printCommand("pause")) } }
    package func resume() { if !controlsLocked { send(Self.printCommand("resume")) } }
    package func stop() { if !controlsLocked { send(Self.printCommand("stop")) } }

    // MARK: pause fetch (FTPS over curl, verified against the pinned CA, never -k)

    nonisolated private static func run(_ args: [String], stdin: String?) -> (Int32, Data) {
        let p = Process(), out = Pipe(), inp = Pipe()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = inp
        guard (try? p.run()) != nil else { return (-1, Data()) }
        signal(SIGPIPE, SIG_IGN)  // curl may exit before reading stdin
        if let stdin { try? inp.fileHandleForWriting.write(contentsOf: Data(stdin.utf8)) }
        try? inp.fileHandleForWriting.close()
        let d = out.fileHandleForReading.readDataToEndOfFile()  // read before wait, or big output deadlocks
        p.waitUntilExit()
        return (p.terminationStatus, d)
    }

    nonisolated private static func fetchPauseLayers(_ c: PrinterConfig, gcodeFile: String, subtaskName: String) async -> (pauses: [Int], filaments: [Filament])? {
        let tmp = FileManager.default.temporaryDirectory
        let ca = tmp.appendingPathComponent(UUID().uuidString + ".pem").path
        let out = tmp.appendingPathComponent(UUID().uuidString + ".3mf").path
        defer { try? FileManager.default.removeItem(atPath: ca); try? FileManager.default.removeItem(atPath: out) }
        guard (try? MQTTClient.caPEMs.joined(separator: "\n").write(toFile: ca, atomically: true, encoding: .utf8)) != nil else { return nil }
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(20)) }
            for path in pausePaths(gcodeFile: gcodeFile, subtaskName: subtaskName) {
                guard let enc = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { continue }
                try? FileManager.default.removeItem(atPath: out)
                let (st, _) = run(["/usr/bin/curl", "-sS", "--ssl-reqd", "--tlsv1.2", "--tls-max", "1.2", "--disable-epsv", "--connect-timeout", "10", "--max-time", "120",
                                   "--cacert", ca, "-K", "-", "-o", out],
                                  // serial, IP and code go via stdin so they never show in the process list
                                  stdin: "user = \"bblp:\(c.accessCode)\"\nresolve = \"\(c.serial):990:\(c.ip)\"\nurl = \"ftps://\(c.serial):990\(enc)\"\n")
                guard st == 0, ((try? FileManager.default.attributesOfItem(atPath: out)[.size] as? Int) ?? 0) > 0 else { continue }
                let names = String(decoding: run(["/usr/bin/unzip", "-Z1", out], stdin: nil).1, as: UTF8.self)
                guard let entry = names.split(whereSeparator: \.isNewline).first(where: {
                    $0.hasPrefix("Metadata/plate_") && $0.hasSuffix(".gcode")
                        && !$0.dropFirst(15).dropLast(6).isEmpty && $0.dropFirst(15).dropLast(6).allSatisfy(\.isNumber)
                }) else { continue }
                let (ust, g) = run(["/usr/bin/unzip", "-p", out, String(entry)], stdin: nil)
                guard ust == 0, !g.isEmpty else { continue }
                let cfg = (try? JSONSerialization.jsonObject(with: run(["/usr/bin/unzip", "-p", out, "Metadata/project_settings.config"], stdin: nil).1)
                    as? [String: Any]) ?? [:]
                return plan(in: String(decoding: g, as: UTF8.self), colours: cfg["filament_colour"] as? [String] ?? [],
                            types: cfg["filament_type"] as? [String] ?? [])
            }
        }
        return nil
    }

    // MARK: Keychain (one generic-password item holding the JSON config)

    private static func query(_ service: String = "BambuController", account: String = "config") -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    package static func loadConfigs() -> [PrinterConfig] {
        if let d = read(query(account: "printers")), let cs = decodeConfigs(d) { return cs }
        guard let c = loadKeychain() else { return [] }
        saveConfigs([c])  // old "config" item stays as a fallback
        return [c]
    }

    package static func decodeConfigs(_ d: Data) -> [PrinterConfig]? { try? JSONDecoder().decode([PrinterConfig].self, from: d) }
    static func decodeConfigs(json: String) -> [PrinterConfig]? { decodeConfigs(Data(json.utf8)) }  // test seam
    package static func encodeConfigs(_ cs: [PrinterConfig]) -> Data? { try? JSONEncoder().encode(cs) }

    package static func saveConfigs(_ cs: [PrinterConfig]) {
        guard let d = encodeConfigs(cs) else { return }
        let q = query(account: "printers")
        let st = SecItemUpdate(q as CFDictionary, [kSecValueData as String: d] as CFDictionary)
        if st == errSecItemNotFound { SecItemAdd(q.merging([kSecValueData as String: d]) { $1 } as CFDictionary, nil) }
    }

    private static func loadKeychain() -> PrinterConfig? {
        if let d = read(query()), let c = try? JSONDecoder().decode(PrinterConfig.self, from: d) { return c }
        // One-time move from the pre-rename "BambuBar" item.
        guard let d = read(query("BambuBar")), let c = try? JSONDecoder().decode(PrinterConfig.self, from: d) else { return nil }
        if let n = try? JSONEncoder().encode(c) { SecItemAdd(query().merging([kSecValueData as String: n]) { $1 } as CFDictionary, nil) }
        SecItemDelete(query("BambuBar") as CFDictionary)
        return c
    }

    private static func read(_ q: [String: Any]) -> Data? {
        var out: AnyObject?
        let q = q.merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }
}
