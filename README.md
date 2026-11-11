# Elektron SysEx Inspector

One macOS app to inspect, back up, export and restore Analog Rytm MKII (OS 1.73) SysEx. Three tabs:

- **Inspect** (read-only): drop `.syx` files and see what they hold: Sounds, Sound Pool slots, kits (with their 12
  track Sounds), patterns, songs, settings, globals and the samples each Sound needs. You also get the file's dates,
  device and firmware evidence, and a verdict. Every statement is tagged CONFIRMED, INFERRED or UNKNOWN. Select two
  files to compare them. **Export objects…** copies chosen dumps of a file into a new `.syx` (bytes unchanged, plus a
  manifest of their original slots). **Restore from this file…** hands the file to the Restore tab.
- **Backup** (retrieval from the device): request a whole project, the Sound Pool, ranges of Sounds, kits, patterns or
  songs, settings, globals or the work buffer. Or listen while the Rytm sends (SYSEX SEND, SOUND MANAGER › SEND SYSEX
  for +Drive banks). Saves a new `.syx` plus a `.syx.json` manifest, then re-reads the file to verify it.
- **Restore** (sending to the device): pick objects, choose destinations (original slots, slots from N, the work
  buffer, or a +Drive bank in receive mode), and read the import preview: compatibility, destinations, overwrites,
  what isn't sent, and sample warnings. Then dry-run, or send. By default the app first backs up every destination
  slot, then sends, then reads each object back. Only an identical readback counts as success.

Safety: MIDI output is **Off** at every launch (Off / Requests only / Requests + Restore). Dry run is on by default,
every send needs a confirmation, overwrites need an extra acknowledgement, and only documented, checksum-verified
messages can be sent. Source files are never modified, and backups never replace an existing file.

A **Simulator** (device bar) stands in for the Rytm, so every flow can be tried without hardware. Use "Load project…"
to fill it from a `.syx`.

Build: `scripts/build.sh` (see `CLAUDE.md`). Protocol notes: `docs/PROTOCOL.md`. What is confirmed on hardware and
what isn't yet: `docs/HARDWARE_STATUS.md`.
