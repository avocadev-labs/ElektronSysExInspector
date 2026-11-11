import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Port selection, connection status, the send policy and pacing: shown above Backup and Restore.
struct DeviceBar: View {
    @Bindable var device: DeviceModel
    @State private var showPacing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Circle().fill(device.isConnected ? Color.green : Color.secondary).frame(width: 9, height: 9)
                Toggle("Simulator", isOn: $device.useSimulator).toggleStyle(.switch).controlSize(.small)
                if device.useSimulator {
                    SimulatorControls(device: device)
                } else {
                    Picker("Out", selection: $device.destinationID) {
                        Text("—").tag(Int32?.none)
                        ForEach(device.destinations) { Text($0.name).tag(Int32?.some($0.uniqueID)) }
                    }
                    .frame(maxWidth: 260)
                    Picker("In", selection: $device.sourceID) {
                        Text("—").tag(Int32?.none)
                        ForEach(device.sources) { Text($0.name).tag(Int32?.some($0.uniqueID)) }
                    }
                    .frame(maxWidth: 260)
                    Button("Rescan", systemImage: "arrow.clockwise") { device.refresh() }.labelStyle(.iconOnly)
                }
                Spacer()
                Button("Pacing…") { showPacing = true }
                    .popover(isPresented: $showPacing, arrowEdge: .bottom) { PacingForm(device: device).padding().frame(width: 360) }
            }
            HStack(spacing: 12) {
                Text(device.statusText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if device.inputProblems > 0 {
                    Text("\(device.inputProblems) cut-off input message(s)").font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                Text("MIDI output").font(.caption).foregroundStyle(.secondary)
                Picker("MIDI output", selection: $device.policy) {
                    ForEach(OutputPolicy.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 330)
                .help(device.policy.help)
            }
        }
        .padding(12)
        .background(.bar)
    }
}

private struct SimulatorControls: View {
    @Bindable var device: DeviceModel

    var body: some View {
        Button("Load project…") {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "syx") ?? .data]
            if panel.runModal() == .OK, let url = panel.url, let analysis = try? BackupAnalysis.load(url) { device.seedSimulator(analysis) }
        }
        .help("Fill the simulated Rytm with the objects of a .syx file. The file is only read.")
        Picker("+DRIVE SOUND receive", selection: $device.simulatorDriveBank) {
            Text("off").tag("")
            ForEach(driveBankLetters, id: \.self) { Text("bank \($0)").tag($0) }
        }
        .frame(maxWidth: 240)
        .help("Models the Rytm sitting on SYSEX RECEIVE › +DRIVE SOUND › bank.")
    }
}

let driveBankLetters = (0..<RytmProtocol.driveBanks).map { String(UnicodeScalar(UInt8(65 + $0))) }

private struct PacingForm: View {
    @Bindable var device: DeviceModel

    var body: some View {
        Form {
            Picker("Preset", selection: preset) {
                Text("USB safe (750 ms)").tag("safe")
                Text("DIN MIDI").tag("din")
                Text("Custom").tag("custom")
            }
            Picker("Link", selection: $device.pacing.link) {
                ForEach(MIDILink.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Stepper("Gap after each dump: \(device.pacing.messageGapMS) ms", value: $device.pacing.messageGapMS, in: 0...5000, step: 50)
            Stepper("Gap between requests: \(device.pacing.requestGapMS) ms", value: $device.pacing.requestGapMS, in: 0...2000, step: 10)
            Stepper(
                "Chunk size: \(device.pacing.chunkSize == 0 ? "whole message" : "\(device.pacing.chunkSize) B")", value: $device.pacing.chunkSize,
                in: 0...4096, step: 64)
            Stepper("Gap between chunks: \(device.pacing.chunkGapMS) ms", value: $device.pacing.chunkGapMS, in: 0...500, step: 5)
            Stepper("Reply timeout: \(device.pacing.replyTimeoutMS) ms", value: $device.pacing.replyTimeoutMS, in: 500...20000, step: 500)
            Stepper("Retries: \(device.pacing.retries)", value: $device.pacing.retries, in: 0...5)
            Stepper("Device ID: \(device.deviceID)", value: $device.deviceID, in: 0...15)
            Text("0.25 s per Sound dropped 16 of 128 on this Rytm; 0.75 s delivered all (2026-10-13). DIN adds 320 µs per byte.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var preset: Binding<String> {
        Binding {
            switch device.pacing {
            case .safe: "safe"
            case .din: "din"
            default: "custom"
            }
        } set: { value in
            if value == "safe" { device.pacing = .safe }
            if value == "din" { device.pacing = .din }
        }
    }
}

/// Progress, cancel and the log of a transfer.
struct TransferConsole: View {
    let session: TransferSession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if session.isRunning {
                    ProgressView(value: Double(session.done), total: Double(max(session.total, 1))) {
                        Text("\(session.phase) \(session.done)/\(session.total)").font(.caption)
                    }
                    Button("Cancel", role: .cancel) { session.cancel() }
                } else {
                    Text("Log").font(.headline)
                    Spacer()
                }
                Button("Copy log", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.logText, forType: .string)
                }
                .disabled(session.log.isEmpty)
                Button("Clear", systemImage: "trash") { session.clearLog() }.disabled(session.log.isEmpty || session.isRunning)
            }
            // A lazy stack, not a List: a table scrolled on every line warns about reentrant delegate calls.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(session.log) { entry in
                        Text(entry.line)
                            .font(.caption.monospaced())
                            .foregroundStyle(color(entry.level))
                            .textSelection(.enabled)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func color(_ level: LogEntry.Level) -> Color {
        switch level {
        case .info: .primary
        case .sent: .blue
        case .received: .green
        case .warning: .orange
        case .error: .red
        }
    }
}
