import Foundation

/// Five named Sounds in slots 0–4, a kit in slot 2, one other-manufacturer message and one corrupt dump.
func restoreSource() -> BackupAnalysis {
    var corrupt = makeDump(.sound, number: 9, raw: soundRecord(name: "BAD"))
    corrupt[30] ^= 0x01
    let sounds = (0..<5).map { makeDump(.sound, number: $0, raw: soundRecord(name: "S\($0)", machine: 1)) }
    return analyse(sounds + [makeDump(.kit, number: 2, raw: kitRecord(name: "KIT", trackNames: ["BD"])), [0xF0, 0x41, 0x10, 0xF7], corrupt])
}

func planTests() {
    let source = restoreSource()
    let sounds = Set(source.objects(.sound).map(\.messageIndex))
    expectEqual(RestorePlan.sendableObjects(source).count, 6, "5 Sounds + 1 kit are sendable; corrupt dump is not")

    guard let original = try? RestorePlan(analysis: source, selected: sounds, destinations: [:], deviceID: 0) else {
        return expect(false, "original-slot plan")
    }
    expectEqual(original.items.map { $0.destination?.number }, [0, 1, 2, 3, 4], "original slots")
    expectEqual(original.overwriteCount, 5, "every stored slot write counts as an overwrite")
    expectEqual(original.excluded.count, 2, "other-manufacturer + corrupt dump excluded")
    expect(original.excluded.allSatisfy { $0.reason.contains("never sent") }, "excluded reasons")

    let moved = try? RestorePlan(analysis: source, selected: sounds, destinations: [.sound: .slots(startingAt: 100)], deviceID: 0)
    expectEqual(moved?.items.map { $0.destination?.label ?? "" }, ["Sound 101", "Sound 102", "Sound 103", "Sound 104", "Sound 105"], "slots from 101")
    expectThrows(RestorePlanError.outOfRange(.sound, needed: 5, available: 3), "start too late") {
        try RestorePlan(analysis: source, selected: sounds, destinations: [.sound: .slots(startingAt: 125)], deviceID: 0)
    }
    let tracks = try? RestorePlan(analysis: source, selected: sounds, destinations: [.sound: .workBuffer(startingAt: 7)], deviceID: 0)
    expectEqual(tracks?.items.first?.destination, RytmAddress(.sound, 7, workBuffer: true), "first Sound → track 8 work buffer")
    expectEqual(tracks?.items.first?.risk, .replacesWorkBuffer, "work buffer risk")
    expectThrows(RestorePlanError.outOfRange(.sound, needed: 5, available: 4), "only 12 tracks") {
        try RestorePlan(analysis: source, selected: sounds, destinations: [.sound: .workBuffer(startingAt: 8)], deviceID: 0)
    }

    let drive = try? RestorePlan(analysis: source, selected: sounds, destinations: [.sound: .driveBank("C")], deviceID: 0)
    expect(drive?.items.allSatisfy { $0.destination == nil && $0.risk == .addsToDriveBank } == true, "+Drive items have no address")
    expectEqual(drive?.overwriteCount, 0, "+Drive receive overwrites nothing")
    expectThrows(RestorePlanError.invalidBank("Q"), "bank Q") {
        try RestorePlan(analysis: source, selected: sounds, destinations: [.sound: .driveBank("Q")], deviceID: 0)
    }
    let kitIndex = Set(source.objects(.kit).map(\.messageIndex))
    expectThrows(RestorePlanError.destinationNotAllowed(.kit, "only Sounds can go to a +Drive bank"), "kit to +Drive") {
        try RestorePlan(analysis: source, selected: kitIndex, destinations: [.kit: .driveBank("A")], deviceID: 0)
    }
    expectThrows(RestorePlanError.nothingSelected, "empty selection") {
        try RestorePlan(analysis: source, selected: [999], destinations: [:], deviceID: 0)
    }
    let twice = analyse([makeDump(.kit, number: 4, raw: blankRecord(.kit)), makeDump(.kit, number: 4, raw: blankRecord(.kit))])
    expectThrows(RestorePlanError.collision(RytmAddress(.kit, 4)), "two dumps for one slot") {
        try RestorePlan(analysis: twice, selected: [0, 1], destinations: [:], deviceID: 0)
    }
}

/// A runner on a simulator, collecting the log.
func simulatedRunner(_ device: SimulatedRytm, options: RestoreOptions, saved: LockedBox<[FetchResult]>) -> (RestoreRunner, LockedBox<[LogEntry]>) {
    let log = LockedBox<[LogEntry]>([])
    let engine = TransferEngine(transport: device, pacing: .immediate, deviceID: 0) { event in
        if case .log(let entry) = event { log.mutate { $0.append(entry) } }
    }
    let runner = RestoreRunner(engine: engine, options: options) { result in
        saved.mutate { $0.append(result) }
        return "/backup.syx"
    }
    return (runner, log)
}

func faults(_ change: (inout SimulatedRytm.Faults) -> Void) -> SimulatedRytm.Faults {
    var faults = SimulatedRytm.Faults()
    change(&faults)
    return faults
}

func engineTests() async {
    let pool = (0..<128).map { makeDump(.sound, number: $0, raw: soundRecord(name: $0 < 3 ? "OLD\($0)" : nil)) }
    let device = SimulatedRytm(seed: pool)
    let engine = TransferEngine(transport: device, pacing: .immediate, deviceID: 0) { _ in }
    let fetched = await engine.fetch(RytmAddress.allStored(.sound))
    expect(fetched.isComplete, "all 128 pool slots fetched")
    expectEqual(fetched.messages.map(\.bytes), pool, "fetched bytes equal the device's")
    expectEqual(fetched.messages.map(\.index), Array(0..<128), "fetched messages numbered in arrival order")

    let missing = await engine.fetch([RytmAddress(.kit, 0)])
    expectEqual(missing.missing.first?.reason, "no reply", "unseeded kit times out")
    device.setFaults(faults { $0.corruptReplies = true })
    let corrupt = await engine.fetch([RytmAddress(.sound, 0)])
    expect(corrupt.missing.first?.reason.contains("check") == true, "corrupt reply is rejected")
    device.setFaults(SimulatedRytm.Faults())

    let source = restoreSource()
    let sounds = Set(source.objects(.sound).map(\.messageIndex))
    guard let plan = try? RestorePlan(analysis: source, selected: sounds, destinations: [:], deviceID: 0) else { return expect(false, "plan") }

    // Dry run: nothing reaches the device, not even requests.
    let before = device.receivedMessages.count
    let saved = LockedBox<[FetchResult]>([])
    let (dry, _) = simulatedRunner(device, options: RestoreOptions(), saved: saved)
    let dryReport = await dry.run(plan)
    expectEqual(device.receivedMessages.count, before, "dry run sends nothing")
    expect(dryReport.dryRun && dryReport.summary.hasPrefix("Dry run"), "dry-run summary")

    // Real run: back up the destinations, send, read back, verify.
    var options = RestoreOptions()
    options.dryRun = false
    options.settleMS = 0
    let (runner, log) = simulatedRunner(device, options: options, saved: saved)
    let report = await runner.run(plan)
    expectEqual(saved.value.first?.messages.compactMap { $0.objectNumber }, [0, 1, 2, 3, 4], "pre-restore backup holds the 5 destinations")
    expectEqual(saved.value.first?.messages.first.flatMap { DecodedObject($0)?.sound?.name }, "OLD0", "backup holds the old contents")
    expect(report.outcomes.values.allSatisfy(\.isVerified), "all 5 verified by readback")
    expect(report.summary.hasPrefix("Restore verified"), "verified summary")
    expectEqual(device.stored(RytmAddress(.sound, 4)), plan.items[4].outgoing, "device holds the sent bytes")
    expect(log.value.contains { $0.level == .sent }, "sends are logged")

    // A device that changes data on store: sent but never called verified.
    device.setFaults(faults { $0.alterOnStore = true })
    let altered = await runner.run(plan)
    expect(altered.outcomes.values.allSatisfy { if case .unconfirmed = $0 { true } else { false } }, "altered readback is unconfirmed")
    expect(altered.summary.hasPrefix("Restore NOT fully confirmed"), "unconfirmed summary")

    // Dropped replies during the pre-restore backup abort before any dump is sent.
    device.setFaults(faults { $0.dropEveryNth = 2 })
    let dumpsBefore = device.receivedMessages.filter { $0.count > RytmRequest.messageSize }.count
    var noRetry = TransferPacing.immediate
    noRetry.retries = 0
    let abortRunner = RestoreRunner(engine: TransferEngine(transport: device, pacing: noRetry, deviceID: 0) { _ in }, options: options) { _ in "/never" }
    let aborted = await abortRunner.run(plan)
    expect(aborted.aborted?.contains("incomplete") == true, "incomplete backup aborts")
    expectEqual(device.receivedMessages.filter { $0.count > RytmRequest.messageSize }.count, dumpsBefore, "no dump sent after a failed backup")

    // +Drive receive: the device files Sounds into the bank; the app never claims verification.
    device.setFaults(SimulatedRytm.Faults())
    device.setDriveReceive(bank: "C")
    if let drivePlan = try? RestorePlan(analysis: source, selected: sounds, destinations: [.sound: .driveBank("C")], deviceID: 0) {
        let driveReport = await runner.run(drivePlan)
        expectEqual(device.driveBank("C").count, 5, "5 Sounds land in bank C")
        expect(driveReport.outcomes.values.allSatisfy { $0 == .notVerifiable }, "+Drive sends are not verifiable")
        expect(!driveReport.summary.hasPrefix("Restore verified"), "+Drive summary never says verified")
    }
    device.setDriveReceive(bank: nil)

    // Cancellation stops the send loop.
    let slow = SimulatedRytm()
    var slowPacing = TransferPacing.immediate
    slowPacing.messageGapMS = 200
    let slowEngine = TransferEngine(transport: slow, pacing: slowPacing, deviceID: 0) { _ in }
    var noBackup = options
    noBackup.backupDestinationsFirst = false
    let task = Task { await RestoreRunner(engine: slowEngine, options: noBackup) { _ in "" }.run(plan) }
    try? await Task.sleep(for: .milliseconds(250))
    task.cancel()
    let cancelled = await task.value
    expect(cancelled.cancelled, "cancelled report")
    expect(slow.receivedMessages.count < plan.items.count, "cancel stopped the sends")
    expect(cancelled.outcomes.values.contains { if case .notSent = $0 { true } else { false } }, "unsent items reported")
}

func writerTests() {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("syx-writer-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let dumps = (0..<3).map { makeDump(.sound, number: $0, raw: soundRecord(name: "S\($0)", machine: 2)) }
    let messages = dumps.enumerated().map { SysExMessage(FramedMessage(offset: 0, bytes: $1), index: $0) }
    let manifest = BackupManifest(
        origin: .deviceReceive, source: "test", deviceID: 0, note: "", requested: [], missing: [], messages: messages, driveBank: "D")
    do {
        let first = try BackupWriter.write(dumps, manifest: manifest, to: directory, baseName: "Rytm: test")
        expect(first.passed, "written backup verifies: \(first.summary)")
        expectEqual(first.syxURL.lastPathComponent, "Rytm- test.syx", "unsafe characters replaced")
        let second = try BackupWriter.write(dumps, manifest: manifest, to: directory, baseName: "Rytm: test")
        expectEqual(second.syxURL.lastPathComponent, "Rytm- test 2.syx", "never overwrites an existing backup")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let read = try decoder.decode(BackupManifest.self, from: Data(contentsOf: first.manifestURL))
        expectEqual(read.entries.map(\.drivePosition), [1, 2, 3], "+Drive positions in arrival order")
        expectEqual(read.entries.first?.slot, "Sound 001", "original slot in manifest")
    } catch {
        expect(false, "writer threw \(error)")
    }
}
