# Analog Rytm object SysEx: what the inspector relies on

Sources: bsp2/libanalogrytm (`sysex.h`, `sound.h`, `kit.h`, `pattern.h`, `settings.h`, `global.h`), algonormative/rytm-rs
(`song.rs`, MKII OS 1.72 fixtures), the Analog Rytm MKII manual (OS 1.71, §10.1, §10.5.2, §13.5), the local research
package `~/Documents/Research/AnalogRytm/RYTM_PROTOCOL_RESEARCH.md`, and the user's own dumps (OS 1.73 + Modwerk 2.0a).

## Message layout (confirmed)

`F0 00 20 3C 07 <dev> <id> <ver hi> <ver lo> <nr> <7-bit packed payload> <chk hi> <chk lo> <len hi> <len lo> F7`

| Field | Meaning |
|---|---|
| `00 20 3C` | Elektron manufacturer id |
| `07` | Analog Rytm product, shared by MKI and MKII. The model can't be told apart from a dump |
| `dev` | MIDI device id (0–15) |
| `id` | 0x52–0x57 stored kit/sound/pattern/song/settings/global; 0x58–0x5D work buffer; 0x62–0x6D requests |
| `ver` | container version, `01 01` for every documented OS |
| `nr` | object number: kit/sound/pattern 0–127, song 0–15, global 0–3; track 0–11 for a work-buffer Sound |
| `chk` | sum of packed payload bytes & 0x3FFF. libanalogrytm/rytm-rs never check it; this app does |
| `len` | message size − 10 |

Packing: each group = one MSB byte + up to 7 data bytes; bit 6 of the MSB byte belongs to the first data byte.

FW 1.70+ sizes (wire / decoded / version word): kit 2998/2610/6, sound 201/162/`BEEFBACE`+4, pattern 14988/13101/5,
song 1506/1304/–, settings 2401/2087/3, global 107/80/2. A matching size + version word means "OS 1.70 or later"
(inferred). Object dumps carry no OS version string and **no timestamp**.

## Decoded fields used

- Sound: name @0x0C (15 B ASCIIZ), machine @0x7C. A blank name with machine 0xFF is shown as an empty slot
  (inferred: no "used" flag is documented; matches every empty pool slot on the user's unit).
- Kit: name @0x04, 12 track Sounds × 162 B @0x2E. Kits carry full Sound parameter data.
- Pattern: kit link @0x3325 (0xFF = not saved). Trig data = non-zero `trig_bits` per track (inferred).
- Song: name @0x04. Settings: project BPM @0x04 (÷120).

## Sound Pool vs +Drive Sound library

- The pool has 128 slots per project; the +Drive library holds 16 banks (A–P) × 256 = 4096 (manual §10.1).
- SYSEX SEND › ALL SOUNDS / WHOLE PROJECT send the pool (§13.5.1). SOUND MANAGER › SEND SYSEX can send selected
  Sounds from the pool or the +Drive (§10.5.2).
- **A Sound dump stores no bank letter or +Drive slot.** Its only position is the 7-bit `nr`. So no `.syx` can prove
  a complete Sound Library, and the app never claims one. Elektron Transfer's Sound bank download (`.arsnd` per Sound,
  per bank) is the route that keeps bank/slot identity.
- WHOLE PROJECT = 128 kits + 128 sounds + 128 patterns + 16 songs + 1 settings + 4 globals = 405 (manual + `AR_NUM_*`).
  The order and exact composition of a real WHOLE PROJECT capture have not been verified on hardware.

## Modwerk

Modwerk/core-ar2 keeps sizes and checksums, so parsing is unaffected. It writes a layout id `19 2F 03 85` plus a
generation byte into Sound spare bytes 0x6F–0x7B (and kit equivalents). On the user's dumps from 2026-11-11 the id sits
at Sound offset 0x73 followed by `01`, in every Sound record (pool and kit tracks). Stock MKII fixtures (rytm-rs) and
the user's own kit dumps from 2026-10-31 don't contain it. The app reports it as "Modwerk layout marker" (inferred).
Pattern dumps may carry Modwerk marker rows and global dumps drop Modwerk settings on receive; neither is decoded here.

## Not decoded

Other Elektron products (e.g. 0x0C / 0x15 OS images, 0x10 transfer protocol), other manufacturers, global fields,
settings beyond BPM, pattern trig details, and every `__unknown` byte.
