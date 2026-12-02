import Foundation

package struct Filament: Codable, Equatable, Hashable {
    package var name: String
    package var color: String  // RRGGBB, uppercase, no '#'
    package var type: String
    package init(name: String, color: String, type: String) { self.name = name; self.color = color; self.type = type }
}

/// ~/Library/Application Support/BambuController/spools.json: {"spools": [Filament], "jobs": {"job-name": ["RRGGBB", ...]}}
private struct Registry: Codable {
    var spools: [Filament] = []
    var jobs: [String: [String]] = [:]

    static let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "BambuController/spools.json")
    static func load() -> Registry {
        var r = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Registry.self, from: $0) } ?? Registry()
        r.spools = r.spools.compactMap { s in Printer.hex(s.color).map { Filament(name: s.name, color: $0, type: s.type) } }
        r.jobs = r.jobs.mapValues { $0.compactMap(Printer.hex) }
        return r
    }
}

extension Printer {
    /// RRGGBB uppercase from "#rrggbb" / "rrggbbaa"; nil when not 6 or 8 hex digits. Use on all untrusted input.
    nonisolated static func hex(_ s: String) -> String? {
        let h = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard h.count == 6 || h.count == 8, h.allSatisfy(\.isHexDigit) else { return nil }
        return String(h.prefix(6)).uppercased()
    }

    nonisolated package static func spools() -> [Filament] { Registry.load().spools }

    package static func saveSpools(_ s: [Filament]) {
        var r = Registry.load()
        r.spools = s
        try? FileManager.default.createDirectory(at: Registry.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(r) { try? d.write(to: Registry.url, options: .atomic) }
    }

    static func registryColors(subtaskName: String, gcodeFile: String) -> [String]? {
        let jobs = Dictionary(Registry.load().jobs.map { (key($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        return [subtaskName, gcodeFile].lazy.filter { !$0.isEmpty }.compactMap { jobs[key($0)] }.first
    }

    package static func displayName(_ f: Filament, spools: [Filament] = Printer.spools()) -> String {
        spools.first { $0.color == f.color }?.name ?? f.type
    }

    /// One pass over the sliced gcode: pause layers (1-based) plus layers where the tool changes (T<n>).
    /// filaments = [initial] + the filament after each step, or [] when no tool change happened.
    nonisolated static func plan(in gcode: String, colours: [String], types: [String]) -> (pauses: [Int], filaments: [Filament]) {
        func fil(_ n: Int) -> Filament {
            let t = types.indices.contains(n) ? types[n] : ""
            return Filament(name: t, color: colours.indices.contains(n) ? hex(colours[n]) ?? "" : "", type: t)
        }
        var current = 0, pauses = Set<Int>(), initial: Int?, active = 0, switches = [Int: Int]()
        for raw in gcode.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("M73 L") { current = Int(line.dropFirst(5).prefix { $0.isNumber }) ?? current }
            else if line == "; PAUSE_PRINTING" || line == "M400 U1" { pauses.insert(current) }
            else if line.hasPrefix("T"), let n = Int(line.dropFirst()), line.dropFirst().allSatisfy(\.isNumber), n != 255 {
                if initial == nil { initial = n; active = n }
                else if n != active { switches[current] = n; active = n }
            }
        }
        let steps = pauses.union(switches.keys).sorted()
        guard let initial, !switches.isEmpty else { return (steps, []) }
        var now = initial
        return (steps, [fil(initial)] + steps.map { now = switches[$0] ?? now; return fil(now) })
    }
}
