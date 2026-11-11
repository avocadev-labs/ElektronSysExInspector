import AppKit
import SwiftUI

/// Backup tab: retrieve data from the Rytm. Copying objects out of a file already on disk lives in Inspect › Export.
struct BackupView: View {
    @Bindable var model: BackupModel
    @Bindable var device: DeviceModel
    let openInInspector: (URL) -> Void
    @State private var confirmRequest = false

    var body: some View {
        VStack(spacing: 0) {
            DeviceBar(device: device)
            HSplitView {
                Form {
                    requestSection
                    receiveSection
                    Section("Not possible over SysEx") {
                        Text(
                            "+Drive Sound banks A–P can't be requested: the request protocol only addresses the active project and the work buffer. Let the Rytm send a bank (above), or use Elektron Transfer, whose .arsnd files keep bank and slot. Sample audio is never part of SysEx object data."
                        )
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .formStyle(.grouped)
                .frame(minWidth: 380, idealWidth: 430)
                VStack(alignment: .leading, spacing: 10) {
                    ResultsPanel(model: model, openInInspector: openInInspector)
                    TransferConsole(session: model.session).frame(minHeight: 180)
                }
                .padding(12)
                .frame(minWidth: 440)
            }
        }
        .alert("Send \(model.addresses.count) request(s) to the Rytm?", isPresented: $confirmRequest) {
            Button("Send requests") { model.request(on: device) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Destination: \(device.useSimulator ? "the simulator" : device.destination?.name ?? "—"). Requests are documented libanalogrytm messages that ask the Rytm to send data; they don't change anything on it. Close Elektron Transfer first."
            )
        }
    }

    private var requestSection: some View {
        Section {
            Picker("What", selection: $model.target) {
                ForEach(BackupTarget.allCases) { Text($0.rawValue).tag($0) }
            }
            if let kind = model.target.rangeKind {
                Stepper("From \(rytmSlotLabel(kind, model.rangeFirst - 1))", value: $model.rangeFirst, in: 1...kind.projectSlots)
                Stepper("To \(rytmSlotLabel(kind, model.rangeLast - 1))", value: $model.rangeLast, in: 1...kind.projectSlots)
            }
            if model.target == .workBuffer {
                ForEach([RytmObjectKind.kit, .pattern, .song, .settings, .global], id: \.self) { kind in
                    Toggle("Current \(kind.title.lowercased())", isOn: membership(kind))
                }
                Toggle("Track Sounds 1–12", isOn: $model.workBufferTracks)
            }
            HStack {
                Text("\(model.addresses.count) request(s)").foregroundStyle(.secondary)
                Spacer()
                Button("Request from Rytm") { confirmRequest = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(!device.policy.allowsRequests || model.addresses.isEmpty || model.session.isRunning || model.listening)
            }
            if !device.policy.allowsRequests {
                Text("MIDI output is Off. Set it to \"Requests only\" to ask the Rytm for data.").font(.caption).foregroundStyle(.orange)
            }
        } header: {
            Text("Request from device")
        } footer: {
            Text("Stored slots return what was last saved on the Rytm; unsaved edits live in the work buffer.").font(.caption)
        }
    }

    private var receiveSection: some View {
        Section {
            Picker("+Drive bank being sent", selection: $model.receiveBank) {
                Text("not a +Drive send").tag("")
                ForEach(driveBankLetters, id: \.self) { Text("Bank \($0)").tag($0) }
            }
            HStack {
                Text(model.listening ? "Listening… \(model.received.count) message(s)" : "Sends nothing; works with MIDI output Off.")
                    .foregroundStyle(.secondary)
                Spacer()
                if model.listening {
                    Button("Stop") { model.stopListening() }
                } else {
                    Button("Start listening") { model.startListening(on: device) }.disabled(model.session.isRunning)
                }
            }
        } header: {
            Text("Receive from device")
        } footer: {
            Text(
                "On the Rytm: SYSEX SEND (project objects) or SOUND MANAGER › SEND SYSEX (+Drive Sounds, manual §10.5.2). A Sound dump carries no bank or slot, so the bank you pick here and the arrival order are saved in the manifest as your statement, not as data."
            )
            .font(.caption)
        }
    }

    private func membership(_ kind: RytmObjectKind) -> Binding<Bool> {
        Binding {
            model.workBufferKinds.contains(kind)
        } set: { isOn in
            if isOn { model.workBufferKinds.insert(kind) } else { model.workBufferKinds.remove(kind) }
        }
    }
}

private struct ResultsPanel: View {
    @Bindable var model: BackupModel
    let openInInspector: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Retrieved: \(model.received.count) message(s), \(model.verifiedCount) verified").font(.headline)
                Spacer()
                TextField("Note for the manifest", text: $model.note).frame(maxWidth: 220)
                Button("Save backup") { model.save() }
                    .disabled(model.received.isEmpty || model.session.isRunning || model.listening)
            }
            if !model.missing.isEmpty {
                Text("Missing \(model.missing.count): \(model.missing.prefix(6).joined(separator: "; "))\(model.missing.count > 6 ? " …" : "")")
                    .font(.caption).foregroundStyle(.orange).lineLimit(3)
            }
            if let save = model.lastSave {
                HStack {
                    Label(save.summary, systemImage: save.passed ? "checkmark.seal" : "exclamationmark.triangle")
                        .foregroundStyle(save.passed ? .green : .red).font(.caption)
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([save.syxURL, save.manifestURL]) }
                    Button("Open in Inspect") { openInInspector(save.syxURL) }
                }
            }
            if let error = model.saveError { Text(error).font(.caption).foregroundStyle(.red) }
            Table(model.received) {
                TableColumn("#") { Text("\($0.index + 1)").monospacedDigit() }.width(40)
                TableColumn("Object") { message in Text(DecodedObject(message)?.slotLabel ?? message.typeLabel) }.width(min: 140)
                TableColumn("Content") { message in Text(DecodedObject(message)?.summary ?? "—") }
                TableColumn("Bytes") { Text("\($0.bytes.count)").monospacedDigit() }.width(60)
                TableColumn("Check") { message in
                    Text(message.check.label).foregroundStyle(message.check == .verified ? Color.green : Color.red)
                }
                .width(90)
            }
            .frame(minHeight: 200)
        }
    }
}
