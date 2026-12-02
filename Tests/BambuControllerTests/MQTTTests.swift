import Testing
@testable import BambuControllerCore

struct MQTTTests {
    @Test func remainingLengthRoundTrip() {
        for (n, size) in [(0, 1), (127, 1), (128, 2), (16383, 2), (16384, 3), (2097151, 3)] {
            let enc = MQTTClient.encodeRemainingLength(n)
            #expect(enc.count == size)
            let dec = MQTTClient.decodeRemainingLength(enc, from: 0)
            #expect(dec?.value == n && dec?.size == size)
        }
    }

    @Test func truncatedVarintIsNil() {
        #expect(MQTTClient.decodeRemainingLength([0x80], from: 0) == nil)
        #expect(MQTTClient.decodeRemainingLength([], from: 0) == nil)
    }

    @Test func connectPacketShape() {
        let b = Array(MQTTClient.connectPacket(clientId: "c", username: "bblp", password: "12345678", keepAlive: 30))
        #expect(b[0] == 0x10)
        #expect(Array(b[2..<8]) == [0, 4] + Array("MQTT".utf8))
        #expect(b[8] == 0x04)
        #expect(b[9] & 0xC0 == 0xC0)
    }

    @Test func publishSplitAcrossChunks() {
        // Data is never named: importing Foundation breaks swift-testing's overlay under CLT.
        let p = Array(#"{"print":{"gcode_state":"RUNNING"}}"#.utf8)
        let full = MQTTClient.publishPacket(topic: "device/00M00A000000000/report", payload: .init(p))
        var buf = full
        buf.removeLast(5)
        #expect(MQTTClient.parseFrame(&buf) == nil)
        buf.append(contentsOf: full.suffix(5))
        let f = MQTTClient.parseFrame(&buf)
        #expect(f?.type == 3)
        #expect(Array(MQTTClient.publishPayload(f!.body, flags: f!.flags)!) == p)
        #expect(buf.isEmpty)
    }

    @Test func twoFramesInOneBuffer() {
        var buf = MQTTClient.publishPacket(topic: "t", payload: .init([1])) + MQTTClient.publishPacket(topic: "t", payload: .init([2, 3]))
        let f1 = MQTTClient.parseFrame(&buf), f2 = MQTTClient.parseFrame(&buf)
        #expect(Array(MQTTClient.publishPayload(f1!.body, flags: f1!.flags)!) == [1])
        #expect(Array(MQTTClient.publishPayload(f2!.body, flags: f2!.flags)!) == [2, 3])
        #expect(MQTTClient.parseFrame(&buf) == nil)
    }
}
