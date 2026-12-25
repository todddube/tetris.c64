# CLAUDE.md

Guidance for Claude Code in this directory: **Tetris for the C64**, 6502 assembly
(KickAssembler), originally by **Wiebo de Wit** (MIT, see `README.md`; his "(c) WdW"
credits in the game stay). Reworked here by Todd Dube: cleanups, multicolor block tiles,
bug fixes from a full review, then a 2026 remaster: every screen fills the full 40x25, the
well is centred, colour classes, generated assets.

This directory is its own git repo (branch `master`) inside the `C64-Projects` tree. The
repo-wide C64 tooling and conventions in `../../CLAUDE.md` apply: `c64-agent-kit` skills,
**NTSC first** (263 lines, 65 cycles/line, 17095 cycles/frame), the `c64-reviewer`
subagent after any assembly change.

## Build, run, test

```sh
C64PY=~/.claude/skills/c64-toolchain/scripts/c64.py
python3 $C64PY build main.asm                 # -> bin/tetris64.prg
python3 $C64PY run bin/tetris64.prg           # VICE, NTSC (default); --pal for PAL
python3 $C64PY shot bin/tetris64.prg --seconds 4 --out /tmp/x.png
python3 $C64PY peek bin/tetris64.prg --seconds 3 --mem 5082 5083   # plain hex, no 0x
```

- The output name comes from `.segmentdef Tetris [outPrg="tetris64.prg"]` at the top of
  `main.asm`. Do not rename `main.asm`: the build, `/build` and the old pipeline look for it.
- `bin/` is git-ignored (`.gitignore`), so `tetris64.prg` is a build product, not committed.
- **Assets:** `charset.bin` and `screens.bin` are BUILT by `python3 tools/make_assets.py`
  (from `assets/font.raw` + the layouts in that script; also writes `assets/preview/*.png`).
  Edit the script, rerun it, rebuild. `--check` exits 1 if the .bin files are stale. Never
  hand-edit the .bin files. The layout constants (WELL_X ...) exist twice, in `tiles.asm` and
  at the top of the script: change both.
- **Test build:** `python3 $C64PY build main.asm --odir <dir> -- -define AUTOPLAY` compiles in
  `AutoPlay` (end of the data section of `main.asm`): after about 200 frames it feeds a fixed
  key script (RETURN, RETURN, then moves and drops) so the game can be driven headless. Use
  it with `shot`: about 3 s title, 12 s in play, 45 s game over / name entry.
  Add `-define AUTOEXIT` too and it presses RUN/STOP right after starting a game, to test
  `exit_game` (expect the BASIC `READY.` screen). Never ship these; the normal build excludes them.
- `.const DEBUG = false` in `main.asm`. `true` paints the border grey while the game logic
  runs and white during the music IRQ (a raster-time meter). Leave it off for clean rendering.
- VICE screenshots can come out blank if they land mid-boot: retake with a longer `--seconds`.

## Memory map

| Range | Content |
|---|---|
| `$0801` | BASIC stub (`BasicUpstart2(START)`) |
| `$1000-$1d26` | SID music + sound effects (`audio.sid`, PSID, **PAL tune**, `LoadSid`) |
| `$3800-$3fff` | `charset.bin` (2 KB): chars 0-231 font, title art, frame tiles; 232-238 piece tiles; 239 `FLOOR`; 240-255 free |
| `$6400-$79ff` | `screens.bin`: 5 full 40x25 screens in 1 KB page-aligned slots, then the pause and game over overlays (10x20, 256-byte slots). Raw screen codes |
| `$5000-$63xx` | all code and variables (`.pc = $5000`; `.errorif` fails the build if it reaches `SCREENS`) |
| `$0400` | text screen, **also the playfield** |

VIC bank 0, KERNAL and BASIC stay in (the game uses KERNAL `PLOT`, `CHROUT`, `GETIN`,
`SETLFS/SETNAM/OPEN/LOAD/SAVE` and the KERNAL IRQ keyboard scan). Zero page: `$fb/$fc`
`screenPointer`, `$fd/$fe` `screenPointer2`, `$cb` held key (KERNAL), `$fe/$ff` also the SAVE
start pointer (`startsave`, only while saving). **The SID player uses `$fc/$fd` itself**, so `irq1` saves and restores them.

## Source map

| File | Role |
|---|---|
| `main.asm` | start-up, main loop (waits for raster line 251, then input and one `Update*Mode`), game modes, output name, data placement, `AutoPlay` |
| `kernal.asm` | KERNAL jump-table labels |
| `tiles.asm` | tile char codes `SP`, `T0..T6` (consts only; imported before `blocks.asm`) |
| `blocks.asm` | tetromino frames (19 frames of 4x4 cells), print/erase/collision, move/rotate/drop, `NewBlock` |
| `multicolor.asm` | `SETUP_MULTICOLOR`, `colourTable`, `BuildColourTable`, `ColourAll`, `ColourWell` |
| `lines.asm` | line detection, flash, removal (all by reading/writing screen RAM) |
| `play.asm` | play mode: start, per-frame input and gravity, levels, pause |
| `input.asm` | keyboard (`$cb`) then joystick 2 (`$dc00`) into `inputResult`, 10-frame repeat |
| `controlled_input.asm`, `entername.asm` | high-score name entry |
| `hi-scores.asm`, `scores.asm` | 3-entry table (3-byte BCD score + 7-char name), score/level/lines |
| `file_save.asm`, `file_load.asm` | `HISCORES` on device 8 |
| `screens.asm` | `PRINT_SCREEN` (4-page copy of a 40x25 slot), `PRINT_WELLDATA` (10x20 at `WELL_ADDR`), `ClearScreen`, `SET_CHAR_COLOR`, save/restore of the well |
| `attract.asm`, `levelselect.asm`, `gameover.asm` | the other modes |
| `sound.asm` | raster IRQ at line `$80`, `playsound`, `DetectVideo` |
| `random.asm` | 16-bit LFSR, `GetRandom` = 0-6 |
| `tools/make_assets.py` | generates `charset.bin`, `screens.bin` and the previews; the SOURCE of every layout. Pillow only for the previews |
| `assets/font.raw` | the original 232-char font (input of the generator) |

Modes: `MODE_ATTRACT` (title, credits, keys, hi-scores in a cycle of 4 screens x 254
frames) -> `MODE_SELECTLEVEL` -> `MODE_PLAY` -> `MODE_GAMEOVER` -> `MODE_ENTERNAME` -> back
to attract. Controls: `,` `.` move, `A` / `S` rotate, RETURN soft drop, `P` pause, F1 reset,
F3 background, F5 text colour; joystick 2 up/fire rotate, down drops.

## How it works

- **The screen is the playfield.** There is no board array. The well is columns 15-24 x rows
  2-21 of screen RAM (`WELL_X`/`WELL_Y` in `tiles.asm`; all well code uses them), walls at
  14 and 25, floor on row 22. `$20` is empty, anything else is a
  locked cell. Collision, line detection and line removal all read and write screen RAM
  through `(screenPointer),y`. Keep it that way; a second board would have to be synced.
- **Pieces** are 19 frames of 16 bytes (4x4, `SP` = empty). `blockFrameStart/End` give each of
  the 7 pieces' frame range; rotating steps `currentFrame` inside it and reverts if
  `CheckBlockSpace` fails. Order: L, T, J, S, Z, I, O.
- **Multicolor.** `$d016` bit 4 is on for the whole game. A cell is multicolor when its colour
  RAM value is 8-15, hires when 0-7. So text and title art are hires with `charColor`
  **1-7 only** (default green; a text colour of 8-15 would turn every glyph into
  multicolor garbage), and only the 7 piece tiles are multicolor. Pixel pairs: 00 `$d021`,
  01 `$d022` (light grey, highlight), 10 `$d023` (black, shadow), 11 the cell's colour RAM
  low 3 bits (piece colour: L white, T purple, J blue, S green, Z red, I cyan, O yellow).
  Tile char `TILE0+k` = piece k, so **the char on screen determines the colour**:
  `colourTable[char]` -> colour RAM. `ColourAll` (about 14k cycles) runs after a screen is
  drawn, `ColourWell` (well + next-piece preview) once per frame in play mode. Line clears,
  pause and the save/restore of the well therefore never touch colour RAM themselves.
  Do not write colour RAM directly for anything in the well.
- **Charset limit.** Chars 240-255 are free ($3f80-$3fff). 232-238 are the piece tiles, 239
  `FLOOR`. Screens place tiles only on purpose (banner, margin pieces, mosaic).
- **Colour classes.** `colourClasses` in `multicolor.asm` gives char ranges their own hires
  colour (frames cyan, walls white, dither blue, logo yellow); everything unlisted takes
  `charColor` (F5). Rows apply in order, later wins; colours 1-7 only. The generator reads the
  table to colour its previews.
- **Layout.** Screens are 40x25. Menu screens keep the original 19-wide windows at columns
  11-29 (rows 1-17), so the hi-score table (14,14), level digits, name-entry cell and the two
  message lines keep their coordinates; the generator adds the frame, the margin pieces and a
  footer. Play screen: symmetric panels (left: TOP-SCORE, LEVEL, LINES; right: SCORE, NEXT,
  keys); the printed digit positions are the `*_X/*_Y` constants in `tiles.asm`.
- **Music.** One raster IRQ at line `$80` calls `music.play` and chains to `$ea31`
  (keyboard scan). Sound effects are sub-tunes of the same SID (`playsound(A)` ->
  `music.init` + `music.play` inside `php/sei/plp`). The tune is PAL (50 Hz): `DetectVideo`
  sets `isNTSC` and `irq1` skips every 6th `music.play` on NTSC. Game timing (gravity, key
  repeat) is per frame and so runs at 60 Hz on NTSC; that is intentional.
- **Frame loop.** Waits for raster line 251 (bottom border, so screen writes are unseen),
  reads input, runs one mode update. A mode update that runs long (`ColourAll`, `PRINT_SCREEN`)
  simply spans into the next frame.

## 2026 remaster (this session's work)

Full-screen 40x25 layouts, centred well (was column 12, row 0), generated assets
(replacing 7 screen files, the charset raw and the CharPad sources, all in git history),
colour classes, floor brick char, TOP-SCORE display (`PrintHiScore`), page-aligned screens.
Tested in VICE NTSC and PAL: title, attract cycle, play, a forced line clear (row offset
and shifting), pause overlay, name entry, RUN/STOP exit. Not hardware-tested.

## Review status

Full STATIC review done with `c64-reviewer` (three chunks), then a FOLLOW-UP of the fixes.
Fixed: SID player clobbering `$fc/$fd` during long copies (multi-line clears, pause), missing
`#` on `LIGHT_GREY` and `ora #$00000011` hex/binary slip, PAL tune at NTSC speed, SHIFT+C=
charset switch and cursor blink, race between `playsound` and the IRQ, `SAVE` never
overwriting (`S0:` scratch first), signed compare in the hi-score table (`bpl` -> `bcs`),
score 0 qualifying as a hi-score, stale/ragged name buffer and control codes in names, empty
name accepted, unvalidated `LOAD`, start level counted twice and displayed level never reset
(`StartPlayMode`), first two pieces identical (LFSR advanced only one bit), `AddLevel` delay
clamp, decimal flag leaking into the IRQ (`cld` in `irq1`).

RUN/STOP leaves the game (`exit_game` in `main.asm`: IRQ, SID, sprites and multicolor off, then
`jmp ($fffc)` with no `cli`, the repo convention). RESTORE is swallowed by `NMI_RTI` at `$0347`.
Tested in VICE with `-define AUTOEXIT`.

Known and left alone:
- `ColourAll` plus `PRINT_SCREEN` (about 22k cycles, estimate) overrun one NTSC frame on every
  screen change; it is a one-off and harmless. F3 has no wrap or colour filter.
- `file_load.asm` checks the loaded end address and clamps names, but cannot stop an oversized
  `HISCORES` file from running past the 30-byte table while it loads. File save/load were not
  exercised against a drive in VICE.
- Name entry needs the keyboard; a joystick-only player cannot finish it.
- No wall kick: a vertical I at the well edge cannot rotate.
- `RemoveLines` on row 0 would run wild; unreachable because `NewBlock` ends the game first.
- `.import source` is the deprecated spelling of `#import`; left for consistency.

## Documentation standard

Every file starts with a banner header (purpose, imported-by, routines, state, memory and zero
page, invariants, timing) in the style of `../../spritemove/main.asm`; every routine has a block
comment with In / Out / Clobbers. `main.asm` holds the master header, memory map and the list of
files. Keep these accurate when you change code: a stale comment is worse than none. A comments-only
edit must leave the PRG byte-identical: build before and after and `cmp` them.

## Conventions

- Match the existing style: tabs, `//` comments, `!skip+` / `!loop-` local labels, comments
  at the end of the instruction line.
- KickAssembler consts must be defined before use: put shared consts in `tiles.asm` or earlier
  imports, not in a file imported later (`blocks.asm` needs `SP`/`Tn` before `screens.asm`).
- After any assembly change: build, `shot` it in NTSC, run `c64-reviewer`.
- Safety copy before this rework: `~/Documents/Backups/tetris.c64-2026-11-01-original.tar.gz`.
