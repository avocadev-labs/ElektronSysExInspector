import SwiftUI

/// The Sounds, kits and other objects in a backup, one section each, only for kinds the file contains.
struct ObjectSections: View {
    let analysis: BackupAnalysis

    var body: some View {
        let sounds = analysis.objects(.sound)
        if !sounds.isEmpty {
            Section {
                SoundsTable(objects: sounds)
            } header: {
                SectionTitle("Sounds (\(sounds.count))")
            } footer: {
                Text("Slot = Sound Pool position from the dump header. +Drive bank letters and slots are not stored in Sound SysEx.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        let kits = analysis.objects(.kit)
        if !kits.isEmpty {
            Section {
                ForEach(kits) { KitRow(object: $0) }
            } header: {
                SectionTitle("Kits (\(kits.count))")
            }
        }
        let rest = analysis.objects.filter { $0.kind != .sound && $0.kind != .kit }
        if !rest.isEmpty {
            Section {
                ForEach(rest) { object in
                    LabeledContent(object.slotLabel, value: object.summary)
                }
            } header: {
                SectionTitle("Patterns, songs, settings, globals (\(rest.count))")
            }
        }
    }
}

private struct SoundRow: Identifiable {
    let id: Int
    let slot: String
    let name: String
    let machine: String
    let state: String
}

private struct SoundsTable: View {
    let rows: [SoundRow]

    init(objects: [DecodedObject]) {
        rows = objects.compactMap { object in
            guard let sound = object.sound else { return nil }
            return SoundRow(
                id: object.id, slot: object.workBuffer ? "WB T\(object.number + 1)" : rytmSlotLabel(.sound, object.number),
                name: sound.displayName, machine: sound.looksEmpty ? "—" : sound.machineName,
                state: sound.looksEmpty ? "empty (backed up)" : "holds a Sound")
        }
    }

    var body: some View {
        Table(rows) {
            TableColumn("Slot", value: \.slot).width(70)
            TableColumn("Name", value: \.name)
            TableColumn("Machine", value: \.machine).width(130)
            TableColumn("State", value: \.state).width(140)
        }
        .frame(height: min(CGFloat(rows.count) * 24 + 32, 360))
    }
}

private struct KitRow: View {
    let object: DecodedObject

    var body: some View {
        DisclosureGroup {
            ForEach(Array((object.kit?.tracks ?? []).enumerated()), id: \.offset) { track, sound in
                LabeledContent("Track \(track + 1)", value: "\(sound.displayName) · \(sound.machineName)")
            }
        } label: {
            Text("\(object.slotLabel): \(object.summary)")
        }
    }
}
