import Foundation

func assessmentTests() {
    // 128 empty pool slots (the shape of the user's 2026-11-11 ALL SOUNDS capture).
    let pool = analyse((0..<128).map { makeDump(.sound, number: $0, raw: soundRecord(name: nil)) })
    expectEqual(pool.assessment.verdict, .projectSpecific, "empty pool verdict")
    expectEqual(pool.assessment.certainty, .inferred, "pool shape is an inference")
    expectEqual(pool.assessment.scope, "Sound Pool of one project: 128/128 slots", "empty slots still count as backed up")
    expectEqual(pool.sounds.emptySlots, 128, "empty slots")
    expect(!pool.assessment.completeProject, "a pool alone is not a complete project")

    let whole = analyse(wholeProject())
    expectEqual(whole.objects.count, 405, "whole project objects")
    expect(whole.assessment.completeProject, "all 405 slots present once")
    expectEqual(whole.assessment.certainty, .confirmed, "complete project is confirmed by slot inventory")

    var damaged = wholeProject()
    damaged[200][30] ^= 0x01
    let broken = analyse(damaged)
    expect(!broken.assessment.completeProject, "a failed checksum never yields complete")
    expectEqual(broken.failedDumps.count, 1, "one failed dump")

    let partial = analyse(Array(wholeProject().prefix(300)))
    expect(partial.assessment.scope.hasPrefix("Partial project"), "missing slots → partial project")
    expect(partial.assessment.reasons.contains { $0.hasPrefix("Patterns missing") }, "names missing patterns")

    let repeated = analyse((0..<200).map { makeDump(.sound, number: $0 % 128, raw: soundRecord(name: "S\($0)", machine: 0)) })
    expectEqual(repeated.assessment.verdict, .partialSoundLibrary, "repeated numbers → not a single pool")

    let single = analyse([makeDump(.sound, number: 5, raw: soundRecord(name: "ONE", machine: 0))])
    expectEqual(single.assessment.verdict, .unknown, "a single Sound can't be placed")

    let kit = analyse([makeDump(.kit, number: 0, raw: kitRecord(name: "KIT 1", trackNames: ["A"]))])
    expectEqual(kit.assessment.scope, "A single kit dump", "single kit")
    expect(kit.sounds.answers.contains { $0.title == "Kits with Sound parameter data" && $0.value.hasPrefix("Yes") }, "kit carries sounds")

    let workBuffer = analyse([makeDump(.kit, number: 0, raw: blankRecord(.kit), workBuffer: true)])
    expectEqual(workBuffer.assessment.scope, "Work-buffer dumps only, no stored slots", "work buffer only")

    let nothing = analyse([[0xF0, 0x00, 0x20, 0x3C, 0x0C, 0x00, 0x7F, 0xF7]])
    expectEqual(nothing.assessment.verdict, .unknown, "no Rytm dumps")
    expectEqual(nothing.assessment.scope, "No verified stored Rytm objects", "non-Rytm file is not 'work buffer only'")

    let verdicts = [pool, whole, partial, repeated, single, kit].map(\.assessment.verdict)
    expect(!verdicts.contains(.completeSoundLibrary), "a complete Sound Library is never claimed from SysEx")
}

func comparisonTests() {
    let a = analyse([
        makeDump(.sound, number: 0, raw: soundRecord(name: "KICK", machine: 0)),
        makeDump(.sound, number: 1, raw: soundRecord(name: "SNARE", machine: 2)),
        makeDump(.kit, number: 0, raw: kitRecord(name: "K", trackNames: ["HAT"])),
    ])
    let b = analyse([
        makeDump(.sound, number: 0, raw: soundRecord(name: "KICK", machine: 0)),
        makeDump(.sound, number: 1, raw: soundRecord(name: "CLAP", machine: 6)),
        makeDump(.sound, number: 2, raw: soundRecord(name: "TOM", machine: 7)),
    ])
    let comparison = BackupComparison(a, b)
    expectEqual(comparison.rows[RytmObjectKind.sound.rawValue].identical, 1, "identical sound slot")
    expect(comparison.differences.contains { $0.number == 1 && $0.change == .changed }, "slot 2 changed")
    expect(comparison.differences.contains { $0.number == 2 && $0.change == .onlyRight }, "slot 3 added in B")
    expect(comparison.differences.contains { $0.kind == .kit && $0.change == .onlyLeft }, "kit only in A")
    expectEqual(comparison.soundNamesOnlyLeft, ["HAT", "SNARE"], "names missing in B include kit tracks")
    expectEqual(comparison.soundNamesOnlyRight, ["CLAP", "TOM"], "names added in B")
    expect(BackupComparison(a, a).isIdentical, "a backup equals itself")
}
