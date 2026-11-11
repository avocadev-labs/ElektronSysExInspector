import Foundation

/// The user's real SysEx Librarian captures. They stay outside the repo; checks are skipped when absent (e.g. on CI).
let fixtureDirectory = URL(
    fileURLWithPath: ProcessInfo.processInfo.environment["RYTM_SYX_FIXTURES"] ?? NSHomeDirectory() + "/Documents/SysEx Librarian")

func fixture(_ name: String) -> BackupAnalysis? {
    let url = fixtureDirectory.appendingPathComponent(name)
    guard FileManager.default.fileExists(atPath: url.path) else {
        print("skip: \(name) not found in \(fixtureDirectory.path)")
        return nil
    }
    return try? BackupAnalysis.load(url)
}

func fixtureTests() async {
    if let project = fixture("Untitled-4.syx") {
        expectEqual(project.messages.count, 405, "Untitled-4: 405 messages")
        expect(project.assessment.completeProject, "Untitled-4: complete project")
        expect(!project.rytmDumps.contains(where: \.hasUnexpectedSize), "Untitled-4: every size is a known OS layout (settings 2748 B)")
        let firmware = project.identification.first { $0.title == "Firmware" }?.value
        expectEqual(firmware, "Data layout of OS 1.70 or later; exact OS not stored", "Untitled-4 firmware")

        let samples = SampleDependencyReport(objects: project.objects)
        expectEqual(samples.projectSlots?.count, 11, "Untitled-4: 11 sample slots in the project list")
        let kit1 = samples.references.filter { $0.owner.hasPrefix("Kit 001") }
        expectEqual(kit1.map(\.sampleNumber), [5, 2, 5, 3, 6], "Kit 001 track samples")
        expect(kit1.allSatisfy { if case .inProjectList = $0.status { true } else { false } }, "Kit 001 samples are in the project list")

        guard let plan = try? RestorePlan(analysis: project, selected: Set(project.messages.map(\.index)), destinations: [:], deviceID: 0) else {
            return expect(false, "Untitled-4: whole-project plan")
        }
        expectEqual(plan.items.count, 405, "Untitled-4: all 405 objects sendable")
        expect(plan.excluded.isEmpty, "Untitled-4: nothing excluded")
        expect(zip(plan.items, project.messages).allSatisfy { $0.outgoing == $1.bytes }, "original-slot plan sends the file bytes unchanged")

        // Round trip: a simulator holding this project answers a WHOLE PROJECT request run with the same bytes.
        let device = SimulatedRytm(seed: project.messages.map(\.bytes))
        let fetched = await TransferEngine(transport: device, pacing: .immediate, deviceID: 0) { _ in }.fetch(RytmAddress.wholeProject)
        expect(fetched.isComplete, "simulated WHOLE PROJECT request complete")
        expectEqual(fetched.messages.map(\.bytes), project.messages.map(\.bytes), "requested project == captured file, byte for byte")
    }
    if let pool = fixture("Untitled-1.syx") {
        expectEqual(pool.objects(.sound).count, 128, "Untitled-1: 128 pool Sounds")
        expect(pool.objects.allSatisfy { $0.sound?.looksEmpty == true }, "Untitled-1: all pool slots empty")
    }
    if let kit = fixture("Untitled.syx") {
        expectEqual(kit.objects.first?.kit?.name, "KIT 1", "Untitled.syx: kit 001 KIT 1")
    }
    if let pattern = fixture("Untitled-2.syx") {
        expectEqual(pattern.objects.first?.kind, .pattern, "Untitled-2.syx: a pattern dump")
    }
}
