import Foundation

// syx-inspect: prints the inspector's report for .syx files (read-only). Two files plus --compare prints a comparison.
let arguments = Array(CommandLine.arguments.dropFirst())
let listSlots = arguments.contains("--slots")
let compare = arguments.contains("--compare")
let paths = arguments.filter { !$0.hasPrefix("--") }

guard !paths.isEmpty else {
    FileHandle.standardError.write(Data("usage: syx-inspect [--slots] [--compare] <file.syx>…\n".utf8))
    exit(2)
}
do {
    let analyses = try paths.map { try BackupAnalysis.load(URL(fileURLWithPath: $0)) }
    if compare, analyses.count == 2 {
        print(TextReport.render(BackupComparison(analyses[0], analyses[1]), left: analyses[0].metadata.name, right: analyses[1].metadata.name))
    } else {
        print(analyses.map { TextReport.render($0, listSlots: listSlots) }.joined(separator: "\n\n"))
    }
} catch {
    FileHandle.standardError.write(Data("syx-inspect: \(error.localizedDescription)\n".utf8))
    exit(1)
}
