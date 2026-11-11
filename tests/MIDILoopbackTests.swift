import CoreMIDI
import Foundation

/// A mock MIDI device: a virtual CoreMIDI source + destination pair whose far end is a `SimulatedRytm`. The app's
/// real `CoreMIDITransport` talks to it through the MIDI server exactly as it would to the Rytm's USB ports.
/// The names avoid "rytm" so the app never auto-selects them.
final class VirtualLoopback: @unchecked Sendable {
    let device: SimulatedRytm
    let sourceName = "SysEx Inspector Loopback Out \(UUID().uuidString.prefix(6))"
    let destinationName = "SysEx Inspector Loopback In \(UUID().uuidString.prefix(6))"
    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()
    private var destination = MIDIEndpointRef()
    private let assembler = LockedAssembler()

    init?(device: SimulatedRytm) {
        self.device = device
        guard MIDIClientCreateWithBlock("Loopback test" as CFString, &client, nil) == noErr,
            MIDISourceCreateWithProtocol(client, sourceName as CFString, ._1_0, &source) == noErr
        else { return nil }
        let assembler = assembler
        let created = MIDIDestinationCreateWithProtocol(client, destinationName as CFString, ._1_0, &destination) { list, _ in
            for case .message(let message) in assembler.receive(CoreMIDITransport.words(list)) {
                Task { try? await device.send(message, pacing: .immediate) }
            }
        }
        guard created == noErr else { return nil }
        let source = source
        _ = device.subscribe { reply in
            try? CoreMIDITransport.withEventList(UMPSysExEncoder.words(for: reply)) { MIDIReceivedEventList(source, $0) }
        }
    }

    deinit {
        MIDIEndpointDispose(source)
        MIDIEndpointDispose(destination)
        MIDIClientDispose(client)
    }
}

func midiLoopbackTests() async {
    let pool = (0..<128).map { makeDump(.sound, number: $0, raw: soundRecord(name: "P\($0)", machine: UInt8($0 % 30))) }
    let pattern = makeDump(.pattern, number: 5, raw: blankRecord(.pattern))
    let device = SimulatedRytm(seed: pool + [pattern])
    guard let loopback = VirtualLoopback(device: device), let hub = try? MIDIClientHub(onChange: {}),
        let source = hub.sources.first(where: { $0.name == loopback.sourceName }),
        let destination = hub.destinations.first(where: { $0.name == loopback.destinationName })
    else {
        print("skip: CoreMIDI virtual endpoints unavailable")
        return
    }
    guard let transport = try? CoreMIDITransport(hub: hub, source: source, destination: destination, onBroken: { _ in }) else {
        return expect(false, "open CoreMIDI transport on the loopback")
    }
    var pacing = TransferPacing.immediate
    pacing.replyTimeoutMS = 2000
    let engine = TransferEngine(transport: transport, pacing: pacing, deviceID: 0) { _ in }

    let fetched = await engine.fetch(RytmAddress.allStored(.sound) + [RytmAddress(.pattern, 5)])
    expect(fetched.isComplete, "CoreMIDI: 128 Sounds + 1 pattern (14,988 B) requested and received")
    expectEqual(fetched.messages.map(\.bytes), pool + [pattern], "CoreMIDI: replies byte-identical after UMP round trip")

    // A kit sent in 256-byte chunks arrives whole and verified.
    let kit = makeDump(.kit, number: 9, raw: kitRecord(name: "LOOP", trackNames: ["BD", "SD"]))
    var chunked = pacing
    chunked.chunkSize = 256
    chunked.chunkGapMS = 1
    let message = SysExMessage(FramedMessage(offset: 0, bytes: kit), index: 0)
    do {
        try await transport.send(try retargetedDump(message, to: RytmAddress(.kit, 9), deviceID: 0), pacing: chunked)
    } catch {
        expect(false, "CoreMIDI chunked send threw \(error)")
    }
    try? await Task.sleep(for: .milliseconds(300))
    expectEqual(device.stored(RytmAddress(.kit, 9)), kit, "CoreMIDI: chunked kit stored intact")

    // Full restore over CoreMIDI: pre-restore backup, send to slots 101–105, readback.
    let restoreFile = restoreSource()
    let sounds = Set(restoreFile.objects(.sound).map(\.messageIndex))
    if let plan = try? RestorePlan(analysis: restoreFile, selected: sounds, destinations: [.sound: .slots(startingAt: 100)], deviceID: 0) {
        var options = RestoreOptions()
        options.dryRun = false
        options.settleMS = 50
        let backedUp = LockedBox(0)
        let report = await RestoreRunner(engine: engine, options: options) { current in
            backedUp.mutate { $0 = current.received.count }
            return "/loopback"
        }
        .run(plan)
        expectEqual(backedUp.value, 5, "CoreMIDI: destinations backed up first")
        let verified = report.outcomes.values.allSatisfy { $0.isVerified }
        expect(verified, "CoreMIDI restore verified by readback: \(report.summary)")
    }
    withExtendedLifetime(loopback) {}
}
