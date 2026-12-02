import Testing
@testable import BambuControllerCore

struct SpoolTests {
    @Test func pausesOnly() {
        let g = "  M73 L5\n; PAUSE_PRINTING\nM400\nM400 U2\nM73 L45\nM400 U1\n M73 L45\n; PAUSE_PRINTING\nM73 L10\nM400 U1\n"
        let p = Printer.plan(in: g, colours: [], types: [])
        #expect(p.pauses == [5, 10, 45] && p.filaments.isEmpty)
        #expect(Printer.plan(in: "M73 L3\nM400\nM400 U2\n", colours: [], types: []).pauses.isEmpty)
    }

    @Test func toolSwitch() {
        let g = "T0\nM73 L20\n;FilamentChangeGCodeStart\nT1\n;FilamentChangeGCodeEnd\nT255\n"
        let p = Printer.plan(in: g, colours: ["#FF0000", "#00FF00"], types: ["PLA", "PETG"])
        #expect(p.pauses == [20])
        #expect(p.filaments == [Filament(name: "PLA", color: "FF0000", type: "PLA"), Filament(name: "PETG", color: "00FF00", type: "PETG")])
    }

    @Test func pauseAndSwitchSameLayer() {
        let p = Printer.plan(in: "T0\nM73 L7\n; PAUSE_PRINTING\nT1\n", colours: ["FF0000", "00FF00"], types: ["PLA", "PETG"])
        #expect(p.pauses == [7] && p.filaments.count == 2)
    }

    @Test func pauseThenLaterSwitch() {
        let p = Printer.plan(in: "T0\nM73 L5\n; PAUSE_PRINTING\nM73 L9\nT1\n", colours: ["FF0000", "00FF00"], types: ["PLA", "PETG"])
        #expect(p.pauses == [5, 9] && p.filaments.count == 3 && p.filaments[1] == p.filaments[0])
    }

    @Test func hexParsing() {
        #expect(Printer.hex("#ff00aa80") == "FF00AA")
        #expect(Printer.hex("zz") == nil)
    }

    @Test @MainActor func displayNames() {
        let f = Filament(name: "", color: "FF0000", type: "PLA")
        #expect(Printer.displayName(f, spools: [Filament(name: "Red Wol", color: "FF0000", type: "PLA")]) == "Red Wol")
        #expect(Printer.displayName(f, spools: []) == "PLA")
    }
}
