import Testing
@testable import BambuControllerCore

// Foundation-free, like PrinterTests.
@MainActor struct ConfigTests {
    @Test func oldJSONDecodesWithDefaultName() {
        let cs = Printer.decodeConfigs(json: "[{\"ip\":\"1.2.3.4\",\"serial\":\"01S00A\",\"accessCode\":\"abc\"}]")
        #expect(cs == [PrinterConfig(name: "Printer", ip: "1.2.3.4", serial: "01S00A", accessCode: "abc")])
    }
    @Test func roundTrip() {
        let cs = [PrinterConfig(name: "A", ip: "1", serial: "s1", accessCode: "x"), PrinterConfig(name: "B", ip: "2", serial: "s2", accessCode: "y")]
        #expect(Printer.encodeConfigs(cs).flatMap { Printer.decodeConfigs($0) } == cs)
    }
    @Test func colorKey() { #expect(Printer.colorKey("01S00A") == "loadedColor.01S00A") }
}
