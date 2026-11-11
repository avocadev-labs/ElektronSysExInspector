# Elektron SysEx Inspector

Drop an Analog Rytm MKII `.syx` backup into the window and see what it holds: Projects, Sounds, Sound Pool slots,
kits (with their 12 track Sounds), patterns, songs, settings and globals. You also get the file's macOS dates, the
device and firmware evidence, and a verdict: complete Sound Library / partial Sound Library / project-specific /
unknown. Every statement is tagged CONFIRMED, INFERRED or UNKNOWN, with its basis.

- Select two files in the sidebar to compare them: slots added, missing or changed, and Sound names on one side only.
- The **Technical inspector** lists every message: offset, header bytes, manufacturer, product, type, object, payload
  size and checksum/length result, with a hex view.
- Read-only. No file is ever written, and the app has no MIDI code.

Build: `scripts/build.sh` (see `CLAUDE.md`). Protocol notes and sources: `docs/PROTOCOL.md`.
