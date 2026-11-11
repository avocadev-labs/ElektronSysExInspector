import Foundation

func requestTests() {
    // Request bytes exactly as libanalogrytm `ar_sysex_request` builds them.
    expectEqual(
        RytmRequest.message(for: RytmAddress(.sound, 16), deviceID: 0),
        [0xF0, 0x00, 0x20, 0x3C, 0x07, 0x00, 0x63, 0x01, 0x01, 0x10, 0x00, 0x00, 0x00, 0x05, 0xF7], "stored Sound 017 request")
    expectEqual(RytmRequest.message(for: RytmAddress(.pattern, 0, workBuffer: true), deviceID: 3)?[5...6], [0x03, 0x6A][...], "work-buffer pattern request id")
    expect(RytmRequest.message(for: RytmAddress(.song, 16), deviceID: 0) == nil, "song 17 doesn't exist")
    expect(RytmRequest.message(for: RytmAddress(.sound, 12, workBuffer: true), deviceID: 0) == nil, "work-buffer sound track 13 doesn't exist")
    expect(RytmRequest.message(for: RytmAddress(.kit, 0), deviceID: 16) == nil, "device id 16 is out of range")
    expectEqual(RytmAddress.wholeProject.count, 405, "WHOLE PROJECT addresses")
    expectEqual(Set(RytmAddress.wholeProject).count, 405, "WHOLE PROJECT addresses are distinct")
    expectEqual(RytmAddress(.pattern, 18).label, "Pattern B03", "pattern label")

    // Retargeting changes header bytes 5, 6, 9 only; the payload and checksum stay valid.
    let original = makeDump(.sound, number: 3, raw: soundRecord(name: "KICK", machine: 1))
    let message = SysExMessage(FramedMessage(offset: 0, bytes: original), index: 0)
    if let moved = try? retargetedDump(message, to: RytmAddress(.sound, 9), deviceID: 2) {
        expectEqual(Array(moved[10...]), Array(original[10...]), "payload + trailer unchanged")
        expectEqual([moved[5], moved[6], moved[9]], [2, 0x53, 9], "device id, dump id, number")
        expect(SysExMessage(FramedMessage(offset: 0, bytes: moved), index: 0).isVerifiedDump, "retargeted dump still verifies")
    } else {
        expect(false, "retarget to Sound 010")
    }
    if let toTrack = try? retargetedDump(message, to: RytmAddress(.sound, 4, workBuffer: true), deviceID: 0) {
        expectEqual(toTrack[6], 0x59, "work-buffer sound dump id")
    } else {
        expect(false, "retarget to track 5 work buffer")
    }
    expectThrows(RetargetError.kindMismatch(source: .sound, target: .kit), "Sound as kit") {
        try retargetedDump(message, to: RytmAddress(.kit, 0), deviceID: 0)
    }
    expectThrows(RetargetError.invalidAddress(RytmAddress(.sound, 128)), "slot 129") {
        try retargetedDump(message, to: RytmAddress(.sound, 128), deviceID: 0)
    }
    var corrupt = original
    corrupt[20] ^= 0x01
    expectThrows(RetargetError.notAVerifiedDump, "corrupt dump") {
        try retargetedDump(SysExMessage(FramedMessage(offset: 0, bytes: corrupt), index: 0), to: RytmAddress(.sound, 0), deviceID: 0)
    }

    // OS 1.73 settings: 2748 B, layout 4 (measured on Untitled-4.syx) count as a known layout.
    var settings = [UInt8](repeating: 0, count: 2391)
    settings.replaceSubrange(0..<4, with: [0, 0, 0, 4])
    let settingsDump = makeDump(.settings, number: 0, raw: settings)
    expectEqual(settingsDump.count, 2748, "OS 1.73 settings size")
    let analysis = analyse([settingsDump])
    expect(!analysis.messages[0].hasUnexpectedSize, "2748 B settings is a known size")
    expectEqual(analysis.identification.first { $0.title == "Firmware" }?.certainty, .inferred, "firmware inferred, not 'differs'")
}

func sampleTests() {
    var settings = [UInt8](repeating: 0xFF, count: 2391)
    settings.replaceSubrange(0..<4, with: [0, 0, 0, 4])
    let slot5 = 0x1F + 5 * 16
    settings.replaceSubrange(slot5..<(slot5 + 12), with: [0, 0, 0, 0, 0x96, 0x4F, 0xFC, 0x8F, 0, 0x04, 0x3B, 0x52])
    var sampled = soundRecord(name: "SNARE", machine: 3)
    sampled[0x30] = 5
    var missing = soundRecord(name: "HAT", machine: 9)
    missing[0x30] = 7
    let kit = kitRecord(name: "K", trackNames: ["BD"])
    let withSettings = analyse([
        makeDump(.sound, number: 0, raw: sampled), makeDump(.sound, number: 1, raw: missing), makeDump(.kit, number: 0, raw: kit),
        makeDump(.settings, number: 0, raw: settings),
    ])
    let report = SampleDependencyReport(objects: withSettings.objects)
    expectEqual(report.references.count, 2, "two Sounds reference samples; kit track has none")
    expectEqual(report.projectSlots?[5]?.fileHash, 0x964F_FC8F, "slot 5 file hash")
    expectEqual(report.projectSlots?[5]?.fileSize, 0x043B52 - 16, "slot 5 file size")
    expect(report.references.first { $0.sampleNumber == 7 }?.status == .emptyInProjectList, "slot 7 is empty in the project")
    expect(SampleDependencyReport.warnings(for: report.references).contains { $0.title == "Missing samples" }, "missing-sample warning")

    let alone = SampleDependencyReport(objects: analyse([makeDump(.sound, number: 0, raw: sampled)]).objects)
    expect(alone.references.first?.status == .projectListNotIncluded, "no settings in file")
    expect(SampleDependencyReport.warnings(for: alone.references).contains { $0.certainty == .unknown }, "can't-confirm warning")
}

func umpTests() {
    for size in [2, 8, 9, 15, 201, 2998] {
        let message = [0xF0] + (0..<(size - 2)).map { UInt8($0 % 128) } + [0xF7]
        var assembler = UMPSysExAssembler()
        expectEqual(assembler.receive(UMPSysExEncoder.words(for: message)), [.message(message)], "UMP round trip, \(size) B")
    }
    let message = makeDump(.sound, number: 0, raw: soundRecord(name: "X"))
    var words = UMPSysExEncoder.words(for: message)
    words.insert(0x10F8_0000, at: 4)  // a one-word timing clock between SysEx packets
    var assembler = UMPSysExAssembler()
    expectEqual(assembler.receive(words), [.message(message)], "clock interleaved with SysEx")
    expectEqual(UMPSysExEncoder.words(for: message).count, ((message.count - 2) + 5) / 6 * 2, "two words per 6 data bytes")
    var broken = UMPSysExAssembler()
    let continueOnly = Array(UMPSysExEncoder.words(for: message)[2...3])
    expectEqual(broken.receive(continueOnly).count, 1, "continue without start is reported")
}
