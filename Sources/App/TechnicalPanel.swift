import SwiftUI

/// Every message's header fields and check result, plus a hex dump of the selected one.
struct TechnicalPanel: View {
    let analysis: BackupAnalysis
    @State private var selection: SysExMessage.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(analysis.truncated.count) cut-off message(s) · \(analysis.strayBytes) byte(s) outside SysEx")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(analysis.truncated, id: \.offset) { cut in
                Text("Cut off at offset \(cut.offset), \(cut.length) bytes: \(cut.reason)").font(.caption).foregroundStyle(.red)
            }
            Table(analysis.messages, selection: $selection) {
                TableColumn("#") { Text("\($0.index + 1)").monospacedDigit() }.width(44)
                TableColumn("Offset") { Text("\($0.offset)").monospacedDigit() }.width(64)
                TableColumn("Header") { Text($0.headerHex).font(.caption.monospaced()) }.width(min: 220)
                TableColumn("Manufacturer", value: \.manufacturer).width(120)
                TableColumn("Product") { Text($0.product.map { String(format: "%02X", $0) } ?? "—") }.width(56)
                TableColumn("Type", value: \.typeLabel).width(min: 150)
                TableColumn("Object") { message in
                    Text(objectLabel(message)).monospacedDigit()
                }.width(64)
                TableColumn("Payload") { Text("\($0.packedPayloadSize) → \($0.raw.count) B").monospacedDigit() }.width(100)
                TableColumn("Check") { message in
                    Text(message.check.label + (message.hasUnexpectedSize ? " · size \(message.bytes.count)" : ""))
                        .foregroundStyle(message.check == .verified ? Color.green : (message.check == .notApplicable ? Color.secondary : Color.red))
                }.width(min: 110)
            }
            .frame(height: 300)
            if let selection, let message = analysis.messages.first(where: { $0.id == selection }) {
                ScrollView {
                    Text(hexDump(message.bytes))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 220)
            } else {
                Text("Select a message to see its bytes.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func objectLabel(_ message: SysExMessage) -> String {
        guard let number = message.objectNumber else { return "—" }
        guard let dump = message.dump, !dump.workBuffer else { return "\(number)" }
        return rytmSlotLabel(dump.kind, number)
    }
}
