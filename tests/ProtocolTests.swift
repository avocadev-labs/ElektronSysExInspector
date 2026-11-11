import Foundation

func protocolTests() {
    // Framing: two messages, stray bytes between, and a message cut off at the end.
    let sound = makeDump(.sound, number: 3, raw: soundRecord(name: "KICK", machine: 1))
    let file = SysExFile(data: [0x00, 0x00] + sound + [0xF8] + sound + [0xF0, 0x00, 0x20])
    expectEqual(file.messages.count, 2, "framed messages")
    expectEqual(file.messages[1].offset, 2 + sound.count + 1, "second message offset")
    expectEqual(file.strayBytes, 3, "stray bytes (2 padding + 1 clock)")
    expectEqual(file.truncated.count, 1, "cut-off message")

    // 7-bit packing round trip over every byte value.
    let raw = (0..<300).map { UInt8($0 % 256) }
    expectEqual(decodeSevenBit(encodeSevenBit(raw)), raw, "7-bit round trip")

    // Header and checks.
    let message = SysExMessage(FramedMessage(offset: 0, bytes: sound), index: 0)
    expectEqual(message.check, .verified, "checksum + length of a good dump")
    expectEqual(message.objectNumber, 3, "object number")
    expectEqual(message.bytes.count, RytmObjectKind.sound.messageSize, "sound message size matches FW 1.70+")
    expect(message.dump?.kind == .sound && message.dump?.workBuffer == false, "stored sound dump")

    var badChecksum = sound
    badChecksum[20] ^= 0x01
    if case .badChecksum = SysExMessage(FramedMessage(offset: 0, bytes: badChecksum), index: 0).check {
    } else {
        expect(false, "flipped payload bit must fail the checksum")
    }
    var badLength = sound
    badLength[badLength.count - 2] ^= 0x01
    if case .badLength = SysExMessage(FramedMessage(offset: 0, bytes: badLength), index: 0).check {
    } else {
        expect(false, "wrong length field must fail")
    }

    let request = SysExMessage(FramedMessage(offset: 0, bytes: [0xF0, 0x00, 0x20, 0x3C, 0x07, 0x00, 0x63, 0x01, 0x01, 0x00, 0, 0, 0, 5, 0xF7]), index: 0)
    expectEqual(request.messageClass, .rytmRequest(kind: .sound, workBuffer: false), "request id 0x63")
    let firmware = SysExMessage(FramedMessage(offset: 0, bytes: [0xF0, 0x00, 0x20, 0x3C, 0x0C, 0x00, 0x7F, 0xF7]), index: 0)
    expectEqual(firmware.messageClass, .elektronOther(product: 0x0C), "other Elektron product is not decoded")
    let foreign = SysExMessage(FramedMessage(offset: 0, bytes: [0xF0, 0x7D, 0x03, 0x01, 0xF7]), index: 0)
    expectEqual(foreign.messageClass, .otherManufacturer, "other manufacturer")
    expectEqual(foreign.manufacturer, "7D", "one-byte manufacturer id")

    expectEqual(rytmSlotLabel(.pattern, 0), "A01", "first pattern")
    expectEqual(rytmSlotLabel(.pattern, 127), "H16", "last pattern")
    expectEqual(rytmSlotLabel(.kit, 0), "001", "first kit")
    expectEqual(numberRanges([0, 1, 2, 5, 7, 8]), "1–3, 6, 8–9", "slot ranges are 1-based")
}

func objectTests() {
    let named = RytmSound(raw: soundRecord(name: "CONCRETE", machine: 28)[...])
    expectEqual(named.name, "CONCRETE", "sound name")
    expectEqual(named.machineName, "SY DUAL VCO", "machine 28")
    expect(named.hasMagic, "BEEFBACE magic")
    expectEqual(named.layoutVersion, 4, "sound layout version")
    expect(!named.looksEmpty, "named sound is not empty")
    expect(!named.hasModwerkMarker, "no marker on a stock record")

    let empty = RytmSound(raw: soundRecord(name: nil)[...])
    expect(empty.looksEmpty, "blank name + machine 0xFF looks empty")
    expectEqual(empty.displayName, "(empty slot)", "empty slot label")
    expect(RytmSound(raw: soundRecord(name: nil, modwerk: true)[...]).hasModwerkMarker, "Modwerk layout id in spare bytes")

    let names = (1...12).map { "TRACK \($0)" }
    let kit = RytmKit(raw: kitRecord(name: "DARK KIT", trackNames: names))
    expectEqual(kit.name, "DARK KIT", "kit name")
    expectEqual(kit.tracks.map { $0.name ?? "" }, names, "12 embedded track sounds")
    expectEqual(makeDump(.kit, number: 0, raw: kitRecord(name: "K", trackNames: [])).count, RytmObjectKind.kit.messageSize, "kit message size")
}
