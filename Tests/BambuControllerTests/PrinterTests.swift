import Testing
@testable import BambuControllerCore

@MainActor struct PrinterTests {
    func feed(_ p: Printer, _ print: [String: Any]) { p.apply(print: print) }
    func dict(_ s: String) -> String { Printer.normalized(s) }

    @Test func deltaKeepsOldFields() {
        let p = Printer(loadConfig: false)
        feed(p, ["nozzle_temper": 200])
        feed(p, ["bed_temper": 60])
        #expect(p.nozzle == 200 && p.bed == 60)
    }

    @Test func packedBedTemp() {
        let p = Printer(loadConfig: false)
        feed(p, ["bed_temp": (65 << 16) | 53])
        #expect(p.bed == 53 && p.bedTarget == 65)
    }

    @Test func signingFlag() {
        let p = Printer(loadConfig: false)
        feed(p, ["mc_percent": 1])
        #expect(!p.signingRequired)
        feed(p, ["fun": "20000000"])
        #expect(p.signingRequired && p.controlsLocked && p.movementLocked)
        feed(p, ["fun": "0"])
        #expect(!p.signingRequired)
        // cloud-mode A1 mini: fun bit clear, but the firmware rejects the command with this HMS
        feed(p, ["hms": [["attr": 0x05000500, "code": 0x00010007]]])
        #expect(p.signingRequired && p.controlsLocked)
        feed(p, ["fun": "0"])
        #expect(p.signingRequired)
    }

    @Test func failResultSetsError() {
        let p = Printer(loadConfig: false)
        feed(p, ["result": "FAIL", "reason": "nope"])
        #expect(p.lastError == "nope")
    }

    @Test func menuBarText() {
        let p = Printer(loadConfig: false)
        feed(p, ["nozzle_temper": 215.2, "bed_temper": 60, "mc_percent": 42, "gcode_state": "RUNNING"])
        #expect(p.menuBarText == "—")
        p.connected = true
        #expect(p.menuBarText == "215° 60° 42%")
        feed(p, ["gcode_state": "IDLE"])
        #expect(p.menuBarText == "215° 60°")
    }

    @Test func vtTray() {
        let p = Printer(loadConfig: false)
        feed(p, ["vt_tray": ["tray_type": "PLA", "tray_color": "FF6A13FF"]])
        #expect(p.spoolType == "PLA" && p.spoolColor == "FF6A13FF")
        feed(p, ["nozzle_temper": 200])
        #expect(p.spoolType == "PLA" && p.spoolColor == "FF6A13FF")
    }

    @Test func heat() {
        #expect(Printer.heat(30, 0) == .off)
        #expect(Printer.heat(100, 220) == .heating)
        #expect(Printer.heat(214, 220) == .heating)
        #expect(Printer.heat(215, 220) == .ready)
        #expect(Printer.heat(220, 220) == .ready)
        let p = Printer(loadConfig: false)
        feed(p, ["nozzle_temper": 100, "nozzle_target_temper": 220])
        #expect(p.nozzleHeat == .heating)
    }

    @Test func jog() {
        #expect(Printer.jogGcode(axis: "X", mm: 10).contains("G1 X10.0 F3000\n"))
        #expect(Printer.jogGcode(axis: "Y", mm: 1).contains("G1 Y-1.0 F3000\n"))
        #expect(Printer.jogGcode(axis: "Z", mm: -10).contains("G1 Z10.0 F1200\n"))
        #expect(Printer.jogGcode(axis: "X", mm: 10)
            == "M211 S \nM211 X1 Y1 Z1\nM1002 push_ref_mode\nG91 \nG1 X10.0 F3000\nM1002 pop_ref_mode\nM211 R\n")
    }

    @Test func clamps() {
        #expect(Printer.nozzleCommand(400).contains("M104 S300\\n"))
        #expect(Printer.bedCommand(100).contains("M140 S80\\n"))
        #expect(Printer.bedCommand(-5).contains("M140 S0\\n"))
    }

    @Test func fan() {
        #expect(Printer.fanCommand(100).contains("M106 P1 S255\\n"))
        #expect(Printer.fanCommand(50).contains("M106 P1 S128\\n"))
        #expect(Printer.fanCommand(0).contains("M106 P1 S0\\n"))
    }

    @Test func ams() {
        func exp(_ slot: Int) -> String {
            Printer.json(["print": ["sequence_id": "0", "command": "ams_change_filament", "ams_id": 255, "slot_id": slot,
                       "target": 255, "curr_temp": 220, "tar_temp": 220]])
        }
        #expect(dict(Printer.filamentCommand(slot: 0)) == exp(0))
        #expect(dict(Printer.filamentCommand(slot: 255)) == exp(255))
        #expect(dict(Printer.gcodeLine(["G28 "])) == Printer.json(["print": ["sequence_id": "0", "command": "gcode_line", "param": "G28 \n"]]))
    }

    @Test func pauseReasonMapping() {
        #expect(Printer.pauseReason(stg: 5) == "Planned pause" && Printer.pauseReason(stg: 30) == "Planned pause")
        #expect(Printer.pauseReason(stg: 16) == "Paused by you")
        #expect(Printer.pauseReason(stg: 6) == "Filament ran out")
        #expect(Printer.pauseReason(stg: 0) == "Paused")
        let p = Printer(loadConfig: false)
        feed(p, ["gcode_state": "RUNNING", "stg_cur": 5])
        #expect(p.pauseReason == nil)
        feed(p, ["gcode_state": "PAUSE"])
        #expect(p.pauseReason == "Planned pause")
    }

    @Test func jobFields() {
        let p = Printer(loadConfig: false)
        feed(p, ["gcode_file": "a.3mf", "subtask_name": "a", "gcode_file_prepare_percent": "100", "stg_cur": 5])
        #expect(p.gcodeFile == "a.3mf" && p.subtaskName == "a" && p.preparePercent == 100 && p.stgCur == 5)
        feed(p, ["nozzle_temper": 200])
        #expect(p.gcodeFile == "a.3mf" && p.subtaskName == "a" && p.preparePercent == 100 && p.stgCur == 5)
    }

    @Test func nextPause() {
        let p = Printer(loadConfig: false)
        p.pauseLayers = [5, 45, 90]
        feed(p, ["gcode_state": "RUNNING", "layer_num": 10])
        #expect(p.nextPause == 45)
        feed(p, ["layer_num": 91])
        #expect(p.nextPause == nil)
        feed(p, ["gcode_state": "PAUSE", "layer_num": 45])
        #expect(p.nextPause == 45)
        feed(p, ["gcode_state": "IDLE"])
        #expect(p.nextPause == nil)
    }

    @Test func jobChangeClearsPauses() {
        let p = Printer(loadConfig: false)
        feed(p, ["subtask_name": "a"])
        p.pauseLayers = [5]
        feed(p, ["nozzle_temper": 1])
        #expect(p.pauseLayers == [5])
        feed(p, ["subtask_name": "b"])
        #expect(p.pauseLayers.isEmpty)
    }

    @Test func pausePaths() {
        #expect(Printer.pausePaths(gcodeFile: "x.3mf", subtaskName: "x")
            == ["/cache/x.3mf", "/cache/x.gcode.3mf", "/x.3mf", "/x.gcode.3mf"])
        #expect(Printer.pausePaths(gcodeFile: "", subtaskName: "").isEmpty)
    }

    @Test func loadedSpoolFollowsPauses() {
        #expect(Printer.colorIndex(pauses: [10, 20], layer: 5, state: "RUNNING") == 0)
        #expect(Printer.colorIndex(pauses: [10, 20], layer: 10, state: "PAUSE") == 0)   // still swapping
        #expect(Printer.colorIndex(pauses: [10, 20], layer: 10, state: "RUNNING") == 1)
        #expect(Printer.colorIndex(pauses: [10, 20], layer: 30, state: "FINISH") == 2)
        let p = Printer(loadConfig: false)
        p.jobColors = { name, _ in name == "ya-hussain" ? ["#ff0000", "#ffffff"] : nil }
        feed(p, ["subtask_name": "other", "gcode_state": "RUNNING"])
        #expect(p.loadedColor == "")   // not one of our jobs: leave it alone
        feed(p, ["subtask_name": "ya-hussain", "gcode_state": "RUNNING", "layer_num": 3])
        #expect(p.loadedColor == "FF0000")
        p.pauseLayers = [5]
        feed(p, ["layer_num": 6])
        #expect(p.loadedColor == "FFFFFF")
        feed(p, ["gcode_state": "FINISH"])
        #expect(p.loadedColor == "FFFFFF")   // stays after the print
        #expect(Printer.key("/sdcard/Ya_Hussain.gcode.3mf") == "ya-hussain")
    }

    @Test func amsTrays() {
        let p = Printer(loadConfig: false)
        feed(p, ["ams": ["ams": [["id": "0", "tray": [["id": "0", "tray_type": "PLA", "tray_color": "FF0000FF", "tray_sub_brands": "PLA Basic"], ["id": "1"]]]],
                         "tray_now": "0"]])
        #expect(p.hasAMS && p.amsTrays[1] == nil && p.amsTrays[0]?.name == "PLA Basic" && p.loadedColor == "FF0000")
        feed(p, ["ams": ["tray_now": "254"]])
        #expect(p.loadedColor == "FF0000")
    }

    @Test func events() {
        let p = Printer(loadConfig: false)
        let a = Filament(name: "A", color: "FF0000", type: "PLA"), b = Filament(name: "B", color: "FFFFFF", type: "PETG")
        feed(p, ["gcode_state": "RUNNING"])
        #expect(p.event == nil)
        p.jobFilaments = [a, b]; p.pauseLayers = [5]
        feed(p, ["gcode_state": "PAUSE", "layer_num": 5])
        #expect(p.event?.kind == .paused && p.event?.message == "Layer 5/0" && p.event?.filament?.type == "PETG")
        feed(p, ["gcode_state": "FINISH"])
        #expect(p.event?.kind == .finished)
        p.dismissEvent()
        #expect(p.event == nil)
    }

    @Test func unplannedPause() {
        let p = Printer(loadConfig: false)
        feed(p, ["gcode_state": "RUNNING"])
        p.jobFilaments = [Filament(name: "A", color: "FF0000", type: "PLA"), Filament(name: "B", color: "FFFFFF", type: "PETG")]; p.pauseLayers = [50]
        feed(p, ["gcode_state": "PAUSE", "layer_num": 10])
        #expect(p.event?.kind == .paused && p.event?.filament == nil)
    }

    @Test func errors() {
        #expect(Printer.errorCode(117473286) == "0700_8006")
        #expect(Printer.hmsCode(attr: 0x03000200, code: 0x00010001) == "0300_0200_0001_0001")
        let p = Printer(loadConfig: false)
        feed(p, ["print_error": 117473286])
        #expect(p.event?.kind == .error && p.event?.message.hasSuffix("0700_8006") == true)
        p.dismissEvent()
        feed(p, ["print_error": 117473286])
        #expect(p.event == nil)
    }
}
