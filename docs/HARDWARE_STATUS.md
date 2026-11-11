# What is confirmed, and what still needs the real Rytm

Status as of 2026-11-11 (branch `feat/import-export-manager`). During development **nothing was sent to the Rytm**.
The only CoreMIDI call that touched the real ports was `syx-inspect --midi-ports`, which lists endpoints and found
"Elektron Analog Rytm MKII" in and out. Transfer logic was tested against `SimulatedRytm` and a virtual CoreMIDI
loopback device (`tests/MIDILoopbackTests.swift`).

## Confirmed

| What | Evidence |
|---|---|
| Parsing of the user's captures (`Untitled.syx`, `-1`, `-2`, `-4`) | `tests/FixtureTests.swift` (skipped when the files are absent) |
| WHOLE PROJECT = 405 dumps; OS 1.73 settings are 2748 B, layout 4 | `Untitled-4.syx` (hardware capture 2026-11-11); the old "layout differs" warning was a false alarm |
| WHOLE PROJECT send order: kits, sounds, patterns, songs, globals, settings | `Untitled-4.syx`; `RytmAddress.wholeProject` uses it |
| Sound `sample_nr` @0x30 ↔ settings sample list entry N @0x1F + 16·N | Kit 001–003 tracks in `Untitled-4.syx` reference 2, 3, 5, 6, all listed |
| Sound receive in SYSEX RECEIVE › +DRIVE SOUND files into free slots of the chosen bank, ignoring the object number | Hardware, 2026-10-13 (memory note *rytm-sound-sysex-pipeline*) |
| 0.75 s per Sound dump delivered 128/128; 0.25 s dropped 16 | Hardware, 2026-10-13 (default pacing "USB safe") |
| UMP SysEx7 encode/decode, chunking, packets over 64 words, replies up to 14,988 B | CoreMIDI loopback test |
| Backup writer: never overwrites, bytes re-read identical, manifest round-trips | `writerTests` |

## Implemented, NOT yet tested on hardware

| Operation | Basis | What to check first |
|---|---|---|
| Dump **requests** (0x62–0x6D), stored and work buffer | libanalogrytm `sysex.h` (`AR_SYSEX_REQUEST_MSG_SZ`); the USB Instrument Monitor app already sends 0x62/0x6A | Backup › Settings (1 request, MIDI output "Requests only"): expect 2748 B with checksum OK |
| Whole project via 405 requests | as above | Compare the result with `Untitled-4.syx` in Inspect (select both) |
| Readback verification after a restore | requests above | A restore to an unused kit slot, then confirm "VERIFIED by readback" |
| Restore of stored objects to original or moved slots | libanalogrytm dump format; header bytes 6/9 rewritten, payload untouched | Send one kit to an empty slot, with the pre-restore backup on |
| Restore to the work buffer (0x58+type, Sound = track 0–11) | libanalogrytm | Send a Sound to a track; it should play without saving |
| Restore of a whole project (405 objects) | same | Only after the single-object tests pass; takes ~5 min at 750 ms |
| +Drive bank restore | hardware behaviour above, but never from this app | 2 Sounds into an empty bank; the device counter must rise by 2. Not verifiable over SysEx |
| Passive receive (Listen) of SYSEX SEND / SOUND MANAGER › SEND SYSEX | CoreMIDI input, Transfer chatter (product 0x10) filtered | SOUND MANAGER › SEND SYSEX of a few +Drive Sounds |
| DIN MIDI pacing (320 µs/byte + chunk gaps) | MIDI 1.0 wire speed | Requests over a DIN interface before any send |
| Device ID other than 0 | header byte 5 | Only if the Rytm's SysEx device id was changed |

## Not possible over SysEx (by design, documented in the UI)

- Requesting +Drive Sound banks A–P: the request protocol only addresses the active project and the work buffer.
  Use Listen while the Rytm sends, or Elektron Transfer (`.arsnd` keeps bank and slot).
- Sample audio: object dumps hold only a sample slot number. Samples go via Elektron Transfer.
- Proving a +Drive restore: there is no readback for +Drive slots, so the app reports "can't be verified".
- Project names: not in any object dump.

## Before the first real restore

Run Elektron Transfer's project backup (`.arprj`) first. Close Transfer while this app talks to the Rytm.
