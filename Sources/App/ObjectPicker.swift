import SwiftUI

/// Checkbox list of a file's sendable objects. Shared by Restore and Inspect › Export.
struct ObjectPicker: View {
    let objects: [DecodedObject]
    @Binding var selected: Set<Int>
    var onChange: () -> Void = {}
    @State private var kindFilter: RytmObjectKind?

    private var shown: [DecodedObject] { objects.filter { kindFilter == nil || $0.kind == kindFilter } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("Show", selection: $kindFilter) {
                    Text("All types").tag(RytmObjectKind?.none)
                    ForEach(Set(objects.map(\.kind)).sorted(), id: \.self) { Text($0.plural).tag(RytmObjectKind?.some($0)) }
                }
                .frame(maxWidth: 200)
                Spacer()
                Button("Select shown") { update { $0.formUnion(shown.map(\.messageIndex)) } }
                Button("Only with data") { update { $0.formUnion(shown.filter(hasData).map(\.messageIndex)) } }
                Button("None") { update { $0.subtract(shown.map(\.messageIndex)) } }
            }
            Table(shown) {
                TableColumn("") { object in
                    Toggle("", isOn: binding(object.messageIndex)).labelsHidden()
                }
                .width(24)
                TableColumn("Object") { Text($0.slotLabel) }.width(min: 120, ideal: 150)
                TableColumn("Content") { Text($0.summary) }
                TableColumn("Samples") { object in
                    let samples = object.soundRecords.filter { !$0.looksEmpty }.compactMap(\.sampleNumber)
                    Text(samples.isEmpty ? "—" : Set(samples).sorted().map(String.init).joined(separator: ", ")).foregroundStyle(.secondary)
                }
                .width(80)
            }
            Text("\(selected.count) of \(objects.count) selected").font(.caption).foregroundStyle(.secondary)
        }
    }

    /// A Sound that isn't an empty slot, or any non-Sound object.
    private func hasData(_ object: DecodedObject) -> Bool { object.sound.map { !$0.looksEmpty } ?? true }

    private func update(_ change: (inout Set<Int>) -> Void) {
        change(&selected)
        onChange()
    }

    private func binding(_ index: Int) -> Binding<Bool> {
        Binding {
            selected.contains(index)
        } set: { isOn in
            update { if isOn { $0.insert(index) } else { $0.remove(index) } }
        }
    }
}
