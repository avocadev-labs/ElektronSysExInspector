# Elektron SysEx Inspector

Native macOS (SwiftUI) app to inspect, back up, export and restore Analog Rytm MKII `.syx` data. Tabs: Inspect
(read-only), Backup (retrieve from the Rytm), Restore (send to the Rytm). Built with `swiftc` only (Command Line Tools;
SwiftPM manifests don't link without Xcode here).

## Commands

| Task | Command |
|---|---|
| Build app + CLI | `scripts/build.sh` → `build/Elektron SysEx Inspector.app`, `build/syx-inspect` |
| Build + install to /Applications | `scripts/build.sh --install` |
| Tests | `scripts/test.sh` (prints `N checks PASS` or the failures; includes a CoreMIDI loopback test) |
| Format check / lint | `swift format lint --strict -r Sources tests` |
| Auto-format | `swift format -i -r Sources tests` |
| Inspect from the terminal | `build/syx-inspect [--slots] file.syx` · `--compare a.syx b.syx` · `--plan file.syx` (dry-run restore plan) |
| List MIDI ports (sends nothing) | `build/syx-inspect --midi-ports` |
| Launch on a tab / simulator | `open -a "build/Elektron SysEx Inspector.app" --args -tab restore -restoreFile x.syx -simulatorSeed y.syx` |

`build.sh` pins `MacOSX26.5.sdk`: the macOS 27 SDK makes `@State` a SwiftUI macro whose plugin ships only with Xcode.
Fixture tests read the user's captures from `~/Documents/SysEx Librarian` (override with `RYTM_SYX_FIXTURES`) and are
skipped when absent.

## Structure

- `Sources/Core/`: pure logic, no UI, no CoreMIDI.
  - Parsing: `SysExFraming`, `SysExMessage`, `RytmProtocol`, `RytmObjects`, `DecodedObject`, `BackupAnalysis`,
    `SoundLibraryReport`, `BackupAssessment`, `BackupComparison`, `SampleDependencies`, `TextReport`.
  - Sending: `RytmAddress` (addresses, request builder, `retargetedDump`), `RestorePlan` (selection → items, overwrites,
    exclusions), `Transport` (`SysExTransport`, pacing, inbox, log types), `TransferEngine` (fetch / send / readback),
    `RestoreRunner` (dry run, pre-restore backup, send, verify), `UMPSysEx` (SysEx7 UMP codec), `SimulatedRytm`.
  - Files: `BackupArchive` (`BackupWriter` + `.syx.json` manifest; never overwrites, verifies by re-reading).
  - Window: `WindowPlacement` (window sizes + fitting a frame inside the screen's visible area with a margin).
- `Sources/MIDI/`: CoreMIDI client, endpoint discovery and `CoreMIDITransport` (event-list API, UMP SysEx7).
- `Sources/App/`: SwiftUI. `InspectorApp` (thin entry + launch options), `RootView` (tabs), `DeviceModel`/`DeviceViews`
  (ports, simulator, output policy, pacing, transfer console), `Backup*`, `Restore*`, `ObjectPicker`, `ExportSheet`,
  `WindowConfigurator` (applies `WindowPlacement` at launch: clear of menu bar and Dock, movable), and the inspector
  views.
- `Sources/CLI/main.swift`: `syx-inspect`.
- `tests/`: self-contained runner (`main.swift`), test-only dump encoder (`TestSupport.swift`), simulator and CoreMIDI
  loopback tests.
- `docs/PROTOCOL.md`: protocol facts and sources. `docs/HARDWARE_STATUS.md`: what is confirmed on hardware and what
  isn't. Read both before changing send rules.

## Conventions

- Every user-facing statement is a `Finding` with a `Certainty` (confirmed / inferred / unknown) and a basis.
- Never interpret undocumented bytes as data. Never call anything "complete" unless every documented slot is present
  once in verified messages. Empty Sound slots count as backed up.
- Sending: only messages built by `RytmRequest` or `retargetedDump` from verified dumps of a known size. MIDI output
  starts Off every launch. Restores need a confirmation (plus an acknowledgement for overwrites), default to dry run,
  back up destinations first, and count as successful only after an identical readback. Never report success from
  transmission alone.
- Files: source files are only read. Writes go to new files only (`BackupWriter`), under
  `~/Documents/Elektron SysEx Inspector/` (Backups, Pre-restore backups, Exports).
- Don't test against the real Rytm from a session unless the user asks; use `SimulatedRytm` or the loopback test.
