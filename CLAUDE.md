# Elektron SysEx Inspector

Native macOS (SwiftUI) app that explains what an Analog Rytm MKII `.syx` backup contains. Read-only: it never
writes a file and never sends MIDI. Built with `swiftc` only (Command Line Tools; SwiftPM manifests don't link
without Xcode here).

## Commands

| Task | Command |
|---|---|
| Build app + CLI | `scripts/build.sh` → `build/Elektron SysEx Inspector.app`, `build/syx-inspect` |
| Build + install to /Applications | `scripts/build.sh --install` |
| Tests | `scripts/test.sh` (prints `N checks PASS` or the failures) |
| Format check / lint | `swift format lint --strict -r Sources tests` |
| Auto-format | `swift format -i -r Sources tests` |
| Inspect from the terminal | `build/syx-inspect [--slots] file.syx` · `build/syx-inspect --compare a.syx b.syx` |

`build.sh` pins `MacOSX26.5.sdk`: the macOS 27 SDK makes `@State` a SwiftUI macro whose plugin ships only with Xcode.

## Structure

- `Sources/Core/`: pure parsing and analysis, no UI and no I/O except `BackupAnalysis.load`/`FileMetadata` (read-only).
  - `SysExFraming` splits a file into messages; `SysExMessage` parses headers and checks checksum + length.
  - `RytmProtocol` holds constants; `RytmObjects` decodes documented fields of Sound/Kit/Pattern/Song/Settings.
  - `BackupAnalysis` builds the inventory and identification; `SoundLibraryReport` and `BackupAssessment` give the
    verdict; `BackupComparison` diffs two backups; `TextReport` renders text for the CLI and "Copy report".
- `Sources/App/`: SwiftUI views (`InspectorApp` is the thin entry).
- `Sources/CLI/main.swift`: `syx-inspect`.
- `tests/`: self-contained runner (`main.swift`) plus a test-only dump encoder in `TestSupport.swift`.
- `docs/PROTOCOL.md`: the protocol facts, their sources and what stays unverified. Read it before changing rules.

## Conventions

- Every user-facing statement is a `Finding` with a `Certainty` (confirmed / inferred / unknown) and a basis.
- Never interpret undocumented bytes as data. Never call anything "complete" unless every documented slot is present
  once in verified messages. Empty Sound slots count as backed up.
- No write paths: no file output, no CoreMIDI. Keep it that way.
