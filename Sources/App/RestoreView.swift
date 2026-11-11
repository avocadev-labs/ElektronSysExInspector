import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Restore tab: choose objects from a .syx, preview every effect, then dry-run or send with readback.
struct RestoreView: View {
    @Bindable var model: RestoreModel
    @Bindable var device: DeviceModel
    @State private var confirmSend = false
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            DeviceBar(device: device)
            if let analysis = model.analysis {
                HSplitView {
                    VStack(alignment: .leading, spacing: 10) {
                        fileHeader(analysis)
                        ObjectPicker(objects: model.sendable, selected: $model.selected, onChange: model.selectionChanged)
                        DestinationsForm(model: model)
                    }
                    .padding(12)
                    .frame(minWidth: 460)
                    RestorePreview(model: model, device: device, confirmSend: $confirmSend)
                        .frame(minWidth: 460)
                }
            } else {
                ContentUnavailableView {
                    Label("Open a .syx file to restore from", systemImage: "square.and.arrow.down.on.square")
                } description: {
                    Text(model.loadError ?? "Drop a file here or click Open. The file is only read; nothing is sent until you confirm.")
                } actions: {
                    Button("Open…") { openPanel() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            model.load(url)
            return true
        } isTargeted: {
            targeted = $0
        }
        .overlay { if targeted { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3).padding(4) } }
        .alert(confirmTitle, isPresented: $confirmSend) {
            Button(model.options.dryRun ? "Run dry run" : "Send to Rytm", role: model.options.dryRun ? nil : .destructive) { startRun() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
    }

    private var currentPlan: RestorePlan? {
        if case .success(let plan) = model.plan(deviceID: device.deviceID) { plan } else { nil }
    }

    private var confirmTitle: String {
        guard let plan = currentPlan else { return "Nothing to send" }
        return model.options.dryRun ? "Dry run \(plan.items.count) object(s)?" : "Send \(plan.items.count) object(s) to the Rytm?"
    }

    private var confirmMessage: String {
        guard let plan = currentPlan else { return "" }
        if model.options.dryRun { return "Nothing will be sent. The log shows exactly what would go out." }
        var lines = ["To: \(device.useSimulator ? "the simulator" : device.destination?.name ?? "—")."]
        if plan.overwriteCount > 0 {
            lines.append(
                "\(plan.overwriteCount) stored slot(s) will be REPLACED\(model.options.backupDestinationsFirst ? " (backed up first)" : " with NO backup").")
        }
        if !plan.driveItems.isEmpty {
            lines.append(
                "\(plan.driveItems.count) Sound(s) go to +Drive bank \(plan.driveItems.first?.driveBank ?? ""): the Rytm must be on SYSEX RECEIVE › +DRIVE SOUND › that bank, or these overwrite Sound Pool slots."
            )
        }
        lines.append("Success is only reported after readback.")
        return lines.joined(separator: " ")
    }

    private func startRun() {
        guard let plan = currentPlan else { return }
        model.run(plan, on: device)
    }

    private func fileHeader(_ analysis: BackupAnalysis) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(analysis.metadata.name).font(.headline)
                Text("\(analysis.messages.count) messages · \(analysis.assessment.scope)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open…") { openPanel() }
        }
    }

    private func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "syx") ?? .data, .data]
        if panel.runModal() == .OK, let url = panel.url { model.load(url) }
    }
}

private struct DestinationsForm: View {
    @Bindable var model: RestoreModel

    var body: some View {
        if !model.selectedKinds.isEmpty {
            GroupBox("Destinations") {
                Grid(alignment: .leading, verticalSpacing: 6) {
                    ForEach(model.selectedKinds, id: \.self) { kind in
                        GridRow {
                            Text(kind.plural).frame(width: 70, alignment: .leading)
                            Picker("", selection: mode(kind)) {
                                ForEach(DestinationChoice.modes(for: kind)) { Text($0.rawValue).tag($0) }
                            }
                            .labelsHidden()
                            .frame(width: 220)
                            detail(kind)
                        }
                    }
                }
                .padding(4)
            }
        }
    }

    @ViewBuilder private func detail(_ kind: RytmObjectKind) -> some View {
        let choice = model.choice(kind)
        switch choice.mode {
        case .slots:
            Stepper("from \(rytmSlotLabel(kind, choice.start - 1))", value: start(kind), in: 1...kind.projectSlots)
        case .workBuffer where kind == .sound:
            Stepper("from track \(choice.start)", value: start(kind), in: 1...12)
        case .drive:
            Picker("bank", selection: bank(kind)) { ForEach(driveBankLetters, id: \.self) { Text($0).tag($0) } }.frame(width: 90)
        default:
            Text("")
        }
    }

    private func mode(_ kind: RytmObjectKind) -> Binding<DestinationChoice.Mode> {
        Binding {
            model.choice(kind).mode
        } set: { mode in
            var choice = model.choice(kind)
            choice.mode = mode
            choice.start = 1
            model.setChoice(choice, for: kind)
        }
    }

    private func start(_ kind: RytmObjectKind) -> Binding<Int> {
        Binding {
            model.choice(kind).start
        } set: { value in
            var choice = model.choice(kind)
            choice.start = value
            model.setChoice(choice, for: kind)
        }
    }

    private func bank(_ kind: RytmObjectKind) -> Binding<String> {
        Binding {
            model.choice(kind).bank
        } set: { value in
            var choice = model.choice(kind)
            choice.bank = value
            model.setChoice(choice, for: kind)
        }
    }
}

/// Everything that would happen, before anything happens; then the options, the run button, the result and the log.
private struct RestorePreview: View {
    @Bindable var model: RestoreModel
    @Bindable var device: DeviceModel
    @Binding var confirmSend: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.plan(deviceID: device.deviceID) {
            case .none:
                Text("Select objects to see the import preview.").foregroundStyle(.secondary)
            case .failure(let error):
                Label(error.description, systemImage: "xmark.octagon").foregroundStyle(.red)
            case .success(let plan):
                preview(plan)
                controls(plan)
            }
            if let report = model.report { ReportView(report: report, plan: model.plan(deviceID: device.deviceID)) }
            TransferConsole(session: model.session).frame(minHeight: 140)
        }
        .padding(12)
    }

    private func preview(_ plan: RestorePlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Import preview").font(.headline)
            LabeledContent("Source file", value: plan.sourceName)
            LabeledContent("Objects", value: "\(plan.items.count) · \(plan.totalBytes.formatted()) bytes · about \(estimate(plan)) s")
            LabeledContent("Overwrites", value: overwriteText(plan)).foregroundStyle(plan.overwriteCount > 0 ? .orange : .primary)
            ForEach(plan.compatibility, id: \.self) { finding in
                HStack {
                    Text(finding.title).foregroundStyle(.secondary)
                    Text(finding.value)
                    CertaintyBadge(certainty: finding.certainty)
                }
                .font(.caption)
            }
            ForEach(plan.sampleWarnings, id: \.self) { finding in
                Label("\(finding.value). \(finding.basis)", systemImage: "waveform.badge.exclamationmark")
                    .font(.caption).foregroundStyle(finding.title == "Missing samples" ? .red : .orange)
            }
            if !plan.driveItems.isEmpty {
                Label(
                    "Before sending: on the Rytm open SYSEX RECEIVE › +DRIVE SOUND › bank \(plan.driveItems.first?.driveBank ?? "") until it shows WAITING DATA. Otherwise these Sound dumps overwrite Sound Pool slots \(numberRanges(plan.driveItems.map(\.source.number)))."
                        + " +Drive slots can't be read back over SysEx.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption).foregroundStyle(.orange)
            }
            Table(plan.items) {
                TableColumn("From") { Text($0.source.label) }.width(min: 110)
                TableColumn("Content") { Text($0.summary) }
                TableColumn("To") { Text($0.destinationLabel) }.width(min: 120)
                TableColumn("Effect") { item in Text(item.risk.label).foregroundStyle(item.risk == .overwritesStoredSlot ? .orange : .secondary) }
                    .width(min: 120)
                TableColumn("On device now") { item in
                    Text(item.destination.flatMap { model.currentContents[$0] } ?? (item.destination == nil ? "n/a" : "not checked"))
                        .foregroundStyle(.secondary)
                }
                .width(min: 110)
            }
            .frame(minHeight: 150, maxHeight: 260)
            if !plan.excluded.isEmpty {
                DisclosureGroup("Not sent: \(plan.excluded.count) unsupported or unidentified message(s)") {
                    ForEach(plan.excluded.prefix(100)) { Text("\($0.label): \($0.reason)").font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func controls(_ plan: RestorePlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 16) {
                Toggle("Dry run (send nothing)", isOn: $model.options.dryRun)
                Toggle("Back up destinations first", isOn: $model.options.backupDestinationsFirst)
                Toggle("Verify by readback", isOn: $model.options.verifyReadback)
            }
            if plan.overwriteCount > 0 && !model.options.dryRun {
                Toggle("I understand \(plan.overwriteCount) stored slot(s) on the Rytm will be replaced", isOn: $model.acknowledgedOverwrites)
                    .foregroundStyle(.orange)
            }
            if !model.options.backupDestinationsFirst && plan.overwriteCount > 0 && !model.options.dryRun {
                Text("Without the pre-restore backup, the replaced slots can't be recovered.").font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("Check destinations on device") { model.checkDestinations(plan, on: device) }
                    .disabled(!device.policy.allowsRequests || model.session.isRunning || plan.items.allSatisfy { $0.destination == nil })
                    .help("Requests the destination slots (read-only) to show what they hold now.")
                Spacer()
                if !model.options.dryRun && !device.policy.allowsRestore {
                    Text("MIDI output must be \"Requests + Restore\".").font(.caption).foregroundStyle(.orange)
                }
                Button(model.options.dryRun ? "Dry run…" : "Send to Rytm…") { confirmSend = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canRun(plan))
            }
        }
    }

    private func canRun(_ plan: RestorePlan) -> Bool {
        guard !model.session.isRunning, !plan.items.isEmpty else { return false }
        if model.options.dryRun { return true }
        return device.policy.allowsRestore && device.isConnected && (plan.overwriteCount == 0 || model.acknowledgedOverwrites)
    }

    private func overwriteText(_ plan: RestorePlan) -> String {
        guard plan.overwriteCount > 0 else { return "none (work buffer / +Drive free slots only)" }
        let checked = plan.items.compactMap(\.destination).filter { model.currentContents[$0] != nil }.count
        return "\(plan.overwriteCount) stored slot(s) replaced" + (checked > 0 ? " · \(checked) checked on device" : " · current contents not checked")
    }

    private func estimate(_ plan: RestorePlan) -> Int64 {
        device.pacing.estimatedSendTime(messages: plan.items.count, bytes: plan.totalBytes).components.seconds
    }
}

private struct ReportView: View {
    let report: RestoreReport
    let plan: Result<RestorePlan, RestorePlanError>?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(report.summary, systemImage: report.outcomes.values.allSatisfy(\.isVerified) && !report.dryRun ? "checkmark.seal" : "info.circle")
                .font(.headline)
            if let path = report.preRestoreBackup {
                HStack {
                    Text("Pre-restore backup: \(path)").font(.caption).textSelection(.enabled)
                    Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }.controlSize(.small)
                }
            }
            if case .success(let plan) = plan {
                ForEach(plan.items.prefix(40)) { item in
                    Text("\(item.source.label) → \(item.destinationLabel): \(report.outcomes[item.messageIndex]?.label ?? "—")")
                        .font(.caption).foregroundStyle(report.outcomes[item.messageIndex]?.isVerified == true ? .green : .secondary)
                }
                if plan.items.count > 40 { Text("… \(plan.items.count - 40) more in the log").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }
}
