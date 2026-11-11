import Foundation

// syx-inspect: prints the inspector's report for .syx files (read-only). Two files plus --compare prints a comparison.
// --plan prints what restoring every object to its original slot would send (nothing is sent); --midi-ports lists
// CoreMIDI endpoints (nothing is sent).
let arguments = Array(CommandLine.arguments.dropFirst())
let listSlots = arguments.contains("--slots")
let compare = arguments.contains("--compare")
let showPlan = arguments.contains("--plan")
let paths = arguments.filter { !$0.hasPrefix("--") }

if arguments.contains("--midi-ports") {
    do {
        let hub = try MIDIClientHub {}
        for (title, endpoints) in [("Sources", hub.sources), ("Destinations", hub.destinations)] {
            print("\(title):")
            endpoints.forEach { print("  \($0.name)\($0.offline ? " (offline)" : "")\($0.looksLikeRytm ? "  ← Rytm" : "")") }
        }
    } catch {
        FileHandle.standardError.write(Data("syx-inspect: \(error)\n".utf8))
        exit(1)
    }
    exit(0)
}
guard !paths.isEmpty else {
    FileHandle.standardError.write(Data("usage: syx-inspect [--slots] [--compare] [--plan] <file.syx>… | --midi-ports\n".utf8))
    exit(2)
}
do {
    let analyses = try paths.map { try BackupAnalysis.load(URL(fileURLWithPath: $0)) }
    if compare, analyses.count == 2 {
        print(TextReport.render(BackupComparison(analyses[0], analyses[1]), left: analyses[0].metadata.name, right: analyses[1].metadata.name))
    } else if showPlan {
        print(analyses.map(TextReport.renderPlan).joined(separator: "\n\n"))
    } else {
        print(analyses.map { TextReport.render($0, listSlots: listSlots) }.joined(separator: "\n\n"))
    }
} catch {
    FileHandle.standardError.write(Data("syx-inspect: \(error.localizedDescription)\n".utf8))
    exit(1)
}
