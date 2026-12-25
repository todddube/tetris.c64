//==================================================================
// TETRIS64 - Tetris for the Commodore 64 in 6502 assembly
// KickAssembler v5.25 / Commodore 64 (6502)
//
// Original game (c) Wiebo de Wit 2015/16/17 (MIT, see README.md).
// 2026 remaster by Todd Dube (RetroDubTRVA): full 40x25 screens, centred well, colour
// classes, multicolor block tiles, bug fixes, RUN/STOP exit and documentation.
// The "(c) WDW" credits in the game stay.
//
// Build:  python3 ~/.claude/skills/c64-toolchain/scripts/c64.py build main.asm
//         (or: java -jar /Applications/KickAssembler/KickAss.jar main.asm -odir bin)
//         -> bin/tetris64.prg   (the name comes from the segment below)
// Run:    python3 ~/.claude/skills/c64-toolchain/scripts/c64.py run bin/tetris64.prg
//         (VICE x64sc, NTSC by default; add --pal for PAL)
// Test:   add `-- -define AUTOPLAY` to the build: a scripted key sequence
//         (see AutoPlay below) drives the game headless. `-define AUTOEXIT`
//         as well makes it press RUN/STOP to test exit_game. Never ship these.
//
// Target: NTSC first (6567R8: 263 lines x 65 cycles = 17095 cycles a frame,
// 59.83 Hz), PAL second. DetectVideo (sound.asm) picks the standard at
// start-up; the PAL tune is held at its tempo on NTSC by skipping every
// sixth music.play call. Game speed is per frame, so it runs at the frame
// rate of the machine: 20% faster on NTSC than on PAL, on purpose.
//
// Files:  main.asm              this file: start-up, main loop, mode dispatch,
//                               exit, data placement
//         kernal.asm            KERNAL jump-table labels
//         sound.asm             raster IRQ + SID player, sound effects, DetectVideo
//         tiles.asm             tile character codes (constants only)
//         blocks.asm            piece frames, print/erase/collide, move, rotate, drop
//         input.asm             keyboard and joystick 2 -> inputResult
//         screens.asm           screen/well drawing, clear screen, text colour
//         multicolor.asm        multicolor mode setup and colour RAM follow-up
//         lines.asm             made-line detection, flash, removal
//         scores.asm            BCD score, level and line counters
//         random.asm            16-bit LFSR random numbers
//         play.asm              play mode (start, per-frame update, levels, pause)
//         hi-scores.asm         hi-score table, compare and insert
//         attract.asm           title / credits / keys / hi-score cycle
//         entername.asm         name entry after a hi-score
//         gameover.asm          game over mode
//         levelselect.asm       level select mode
//         controlled_input.asm  line editor used by name entry
//         file_load.asm, file_save.asm   HISCORES file on device 8
//         All of them are imported below; none assembles on its own.
//         Data: charset.bin (2 KB charset incl. the piece tiles), screens.bin (all
//         screens and overlays), audio.sid (music). The two .bin files are BUILT by
//         tools/make_assets.py from assets/font.raw and the layouts in that script:
//         run it after changing a layout or a tile; `--check` tells if they are stale.
//
//------------------------------------------------------------------
// HOW THE GAME IS BUILT
//------------------------------------------------------------------
// * One main loop, one game mode at a time (gameMode). Each frame it waits
//   for raster line 251, reads input once into inputResult, handles
//   RUN/STOP and the F3/F5 colour keys, then calls the Update<Mode> routine.
//   Modes: ATTRACT -> SELECTLEVEL -> PLAY -> GAMEOVER -> ENTERNAME -> ATTRACT.
// * The text screen at $0400 IS the playfield. There is no board array:
//   a cell is empty when it holds $20, anything else is a wall or a locked
//   piece cell. Collision, line detection and line removal read and write
//   screen RAM. Keep it that way (a second board would have to be synced).
// * Multicolor: $d016 bit 4 is on for the whole game. A cell is multicolor
//   when its colour RAM value is 8-15, hires when 0-7. Text and art are
//   hires (text colour 1-7 only), the 7 piece tiles (chars 232-238) are
//   multicolor. The character on screen decides the colour: colourTable
//   maps char -> colour RAM, so nothing else has to track colours.
//   See multicolor.asm.
// * One raster IRQ at line $80 plays the SID tune and chains to the KERNAL
//   ($ea31) for the keyboard scan. BASIC and the KERNAL stay in.
//
//------------------------------------------------------------------
// MEMORY MAP (VIC bank 0)
//------------------------------------------------------------------
//   $0318-$0319  NMI vector -> NMI_RTI (RESTORE does nothing)
//   $0347        NMI_RTI: one rti byte in the unused tape buffer
//   $0400-$07e7  text screen = playfield (full 40x25, well at WELL_X/WELL_Y); colour RAM $d800-$dbe7
//   $0801        BASIC stub: SYS to START
//   $1000-$1d26  audio.sid: the SID player and its music/sound effects
//                (PSID, PAL tune, loaded at its own address)
//   $3800-$3f3f  character set part 1: font, title art, frame tiles (chars 0-231)
//   $3f40-$3f77  the 7 multicolor piece tiles (chars 232-238, 8 bytes each)
//   $3f78-$3f7f  FLOOR brick (char 239);  $3f80-$3fff free (chars 240-255)
//                (all of $3800-$3fff is one file, charset.bin)
//   $5000-$63xx  all code and variables (.pc = $5000; must end below SCREENS)
//   $6400-$79ff  screens.bin: 5 screens x $400, then the 2 well overlays x $100
//                (raw screen codes, no colour data)
//
// ZERO PAGE
//   $cb          KERNAL: matrix code of the key held (input.asm)
//   $fb-$fc      screenPointer  (blocks.asm)
//   $fd-$fe      screenPointer2 (blocks.asm, multicolor.asm, lines.asm)
//   $fe-$ff      file_save's startsave (only while saving; overlaps $fe)
//                The SID player uses $fb-$fe too, so irq1 saves and
//                restores all four around music.play.
//   $0291, $cc   KERNAL: SHIFT+C= charset switch locked, cursor blink off
//
// INVARIANTS
//   * charColor stays 1-7 (8-15 would turn text cells multicolor).
//   * Screen data files contain no code >= 232 (those are the piece tiles).
//   * Code must not run past the line-251 wait for long: a long routine
//     (ColourAll, PRINT_SCREEN) just spans into the next frame.
//   * The IRQ never touches the game's variables; it only saves/restores
//     $fb-$fe around music.play.
//==================================================================

// the build writes bin/tetris64.prg: a named segment carries the output file
// name (the predefined Default segment cannot be redefined)
.segmentdef Tetris [outPrg="tetris64.prg"]
.segment Tetris

#import "kernal.asm"

// get music data: LoadSid reads the PSID header (load address, init and
// play entry points, size). music.init / music.play are the player entries,
// music.location is where the player must live ($1000: it cannot be moved)
.var music = LoadSid("audio.sid")

// game modes: the values of gameMode. main loop dispatches on them.
.const MODE_ATTRACT = 1
.const MODE_SELECTLEVEL = 2
.const MODE_PLAY = 3
.const MODE_GAMEOVER = 4
.const MODE_ENTERNAME = 5

// display debug info or not. true paints the border: light grey while the
// game logic runs, white while the music IRQ runs (a raster-time meter).
// false for a clean picture.
.const DEBUG = false

:BasicUpstart2(START)

// ------------------------------------------------

.pc = $5000 "maincode"

// import game source files.
// ORDER MATTERS: KickAssembler needs a .const before its first use, so
// tiles.asm (SP, T0..T6) comes before blocks.asm, and screens.asm
// (wellWidth, wellHeight) before multicolor.asm. sound.asm comes first
// because it defines SND_* used by the modes.

.import source "sound.asm"
.import source "tiles.asm"
.import source "blocks.asm"
.import source "input.asm"
.import source "screens.asm"
.import source "multicolor.asm"
.import source "lines.asm"
.import source "scores.asm"
.import source "random.asm"
.import source "play.asm"
.import source "hi-scores.asm"
.import source "attract.asm"
.import source "entername.asm"
.import source "gameover.asm"
.import source "levelselect.asm"
.import source "controlled_input.asm"
.import source "file_load.asm"
.import source "file_save.asm"


//------------------------------------------------------------------
// START - entry from the BASIC stub. Runs once.
// Sets up the VIC bank and charset, takes the NMI, locks two KERNAL
// features, detects NTSC/PAL, clears the screen, switches multicolor on,
// loads the hi-scores, starts the music IRQ and enters attract mode.
// Falls into the main loop; never returns.
//------------------------------------------------------------------
START:
	// initial setup
	// set the used video bank to bank 0 ($0000-$3fff)
	// bits 0-1 control bank selection
	// (the ORs rely on the KERNAL defaults for the other bits; bank 0 is
	// %11 in the inverted $dd00 bank bits)

	lda $dd00	 			// get data port register A
	ora #%00000011			// select bank 0
	sta $dd00 				// and set register

	// select the memory in bank 0 where our character set data resides
	// in the selected video bank. this is controlled by bits 1-3

	lda $d018 				// get chip memory control register
							// 1110 = 14, so 14*1024=14336 ($3800 in hex)
    ora #%00001110          // use char set at $3800
    sta $d018 				// set register (screen stays at $0400)

    // RESTORE is wired straight to /NMI and the KERNAL's handler would
    // warm-start BASIC over the game: point the NMI vector at an rti instead.
    // NMI_RTI shares the vector's default low byte ($47), so one store of the
    // high byte switches it atomically (a freezer cartridge may have moved
    // the vector: then fix the low byte too).
    lda #$40 				// rti
    sta NMI_RTI
    lda $0318
    cmp #<NMI_RTI
    beq !skip+
    lda #<NMI_RTI
    sta $0318
!skip:
    lda #>NMI_RTI
    sta $0319

    lda #$80
    sta $0291 				// the KERNAL must not switch charsets on SHIFT+C=
    lda #1
    sta $cc 				// and not blink the cursor
    jsr DetectVideo 		// NTSC or PAL: the music is a PAL tune
    jsr SetupRandom 		// set the rnd seed
    jsr ClearScreen 		// clear the screen and set colors (also builds colourTable)
    jsr SETUP_MULTICOLOR 	// multicolor mode for the block tiles

    jsr RESET_HISCORE_TABLE 	// defaults first: a failed LOAD keeps them

    // load the hiscores (HISCORES on device 8; silently keeps the defaults
    // if there is no drive, no file, or a file of the wrong length)
    jsr LOAD_FILE

    // setup interrupt to play the sound
    lda #SND_MUSIC_TITLE
    jsr music.init 			// start the title tune (sub-tune number in A)
    jsr SETUP_MUSIC_IRQ 	// from here on the raster IRQ plays it

	// initial setup done
	// select mode and call mode entry routine
	lda #MODE_ATTRACT
	sta gameMode
	jsr StartAttractMode

//------------------------------------------------------------------
// MAIN LOOP - once per frame.
// Waits for raster line 251 ($d012 low byte; the 9th raster bit does not
// matter because 251 occurs once per frame on both NTSC and PAL). Line 251
// is in the bottom border, so screen RAM and colour RAM can be rewritten
// before the picture starts again at line 51: about 4000 cycles of unseen
// time on NTSC. Work that takes longer simply runs on into the next frame
// (a missed line-251 match just skips that frame; nothing breaks).
// Frame budget: 17095 cycles NTSC. Typical play-mode frame: ColourWell
// (about 7k, estimate) plus game logic. ColourAll plus PRINT_SCREEN (about
// 22k, estimate) deliberately span two frames on a screen change.
// Each pass: input -> RUN/STOP check -> F3/F5 -> one Update<Mode>.
//------------------------------------------------------------------
loopstart:

	lda $d012 			// get raster line position
	cmp #251			// wait for the bottom border, so the screen is updated unseen
	bne loopstart

.if (DEBUG) {
	lda #LIGHT_GREY
	sta $d020
}

	jsr GetInput 		// keyboard first, then joystick 2: result in inputResult
#if AUTOPLAY
	jsr AutoPlay 		// test build only: scripted input
#endif
	lda inputResult
	cmp #RUNSTOP
	bne !skip+
	jmp exit_game 		// RUN/STOP: hand the machine back
!skip:
	jsr COLOR_CHANGES

!checkMode:

	// determine game mode and update accordingly. every Update<Mode>
	// returns to loopend; the mode routines switch modes themselves by
	// storing a new gameMode and calling the new mode's Start routine.
	lda gameMode
	cmp #MODE_ATTRACT
	bne !nextmode+
	jsr UpdateAttractMode
	jmp loopend
!nextmode:
	cmp #MODE_SELECTLEVEL
	bne !nextmode+
	jsr UpdateLevelSelectMode
	jmp loopend
!nextmode:
	cmp #MODE_PLAY
	bne !nextmode+
	jsr UpdatePlayMode
	jsr ColourWell 		// block colours follow the characters on screen
	jmp loopend
!nextmode:
	cmp #MODE_GAMEOVER
	bne !nextmode+
	jsr UpdateGameOverMode
	jmp loopend
!nextmode:
	cmp #MODE_ENTERNAME
	bne loopend
	jsr UpdateEnterNameMode
loopend:

.if (DEBUG) {
	lda screenColor
	sta $d020
}
	jmp loopstart

//------------------------------------------------------------------
// COLOR_CHANGES - the F3 and F5 keys, in every mode.
//   F3: next background/border colour. screenColor is a plain inc with no
//       wrap or filter, so it can reach a colour equal to the text or to a
//       tile's shadow colour (cosmetic; $d022/$d023 stay light grey/black).
//   F5: next text colour, counting down 7..1 and wrapping (colour 0 would
//       be invisible on black and 8-15 would turn text multicolor).
//       SET_CHAR_COLOR rebuilds colourTable and recolours the screen.
//   In: inputResult   Out: -   Clobbers: A
//------------------------------------------------------------------
COLOR_CHANGES:
	lda inputResult
	cmp #NOINPUT
	beq !exit+

	cmp #CHANGEBACKGROUND
	bne !skip+

	inc screenColor
	lda screenColor
	sta $d020
	sta $d021
	rts
!skip:
	cmp #CHANGECOLOUR
	bne !exit+

	dec charColor
	bne !skip+
	lda #7
	sta charColor
!skip:
	jsr SET_CHAR_COLOR
!exit:
	rts

//------------------------------------------------------------------
// NMI_RTI - swallow every NMI.
// $0318 points here (set in START), so RESTORE reaches an rti instead of the
// KERNAL's handler, which would warm-start BASIC over the game. RUN/STOP on
// its own is unaffected: it is read from the keyboard matrix (input.asm).
// $0347 is in the unused tape buffer; the byte is written by START.
//------------------------------------------------------------------
.label NMI_RTI = $0347
.errorif (<NMI_RTI) != $47, "NMI_RTI must share the KERNAL NMI vector's low byte $47"

//------------------------------------------------------------------
// exit_game - RUN/STOP leaves the game. Never returns.
// the game owns the raster IRQ and has overwritten what
// BASIC keeps in zero page, so an rts back to BASIC is not safe: put the
// hardware back and go through the KERNAL RESET vector. no cli: $fffc does
// its own sei, and an IRQ in between would run the KERNAL handler on a
// half-restored machine.
// The reset vector re-initialises the VIC, CIAs, SID and BASIC, so this
// only has to stop what the game started: raster IRQ, SID voices, sprites,
// multicolor, the CPU port.
//------------------------------------------------------------------
exit_game:
	sei
	lda #$00
	sta $d01a 				// no raster IRQ
	lda #$ff
	sta $d019 				// ack anything pending
	lda #$00
	ldx #$18
!silence:
	sta $d400,x 			// silence the SID
	dex
	bpl !silence-
	sta $d015 				// no sprites
	lda #$1b
	sta $d011 				// display on, 25 rows, text mode
	lda #$c8
	sta $d016 				// multicolor off
	lda #$2f
	sta $00 				// default CPU port direction
	lda #$37
	sta $01 				// default ROM banking
	lda #$ff
	sta $dc00 				// no keyboard row selected
	jmp ($fffc)

#if AUTOPLAY
//------------------------------------------------------------------
// AutoPlay - TEST BUILD ONLY (-define AUTOPLAY). Not in the normal PRG.
// Feeds a fixed key sequence into inputResult every 12 frames, after a
// 200-frame wait on the title, so the game can be driven headless in VICE:
// two RETURNs (leave attract, start the game at level 0), then moves and
// drops, looping from index 2. Used with `c64.py shot` to look at play,
// game over and name entry. With -define AUTOEXIT a RUN/STOP follows the
// two RETURNs, to test exit_game.
//   In: apDelay/apIndex/apScript   Out: inputResult   Clobbers: A, X
//------------------------------------------------------------------
AutoPlay:
	dec apDelay
	beq !go+
	lda #NOINPUT
	sta inputResult
	rts
!go:
	lda #12
	sta apDelay
	ldx apIndex
	lda apScript,x
	sta inputResult
	inx
	cpx #apScriptEnd-apScript
	bne !skip+
	ldx #2 					// loop, past the two start RETURNs
!skip:
	stx apIndex
	rts
apDelay:	.byte 200 		// let the title show for a while first
apIndex:	.byte 0
apScript:
	.byte DOWN, DOWN
#if AUTOEXIT
	.byte RUNSTOP 			// -define AUTOEXIT: leave straight away, to test exit_game
#endif
	.byte LEFT, LEFT, TURNCLOCK, DOWN, DOWN, DOWN, DOWN, DOWN
	.byte RIGHT, RIGHT, RIGHT, TURNCOUNTER, DOWN, DOWN, DOWN, DOWN, DOWN, DOWN
	.byte RIGHT, RIGHT, RIGHT, RIGHT, TURNCLOCK, DOWN, DOWN, DOWN, DOWN, DOWN
apScriptEnd:
#endif

// ------------------------------------------
// game state owned by main.asm

// background and border colour (F3 changes it)
screenColor:
	.byte DARK_GRAY

// text colour. must stay 1-7: in multicolor mode a colour RAM
// value of 8-15 turns the cell into a multicolor cell
charColor:
	.byte GREEN

// current game mode: one of the MODE_* constants. START sets it to ATTRACT.
gameMode:
	.byte 0
// 1 while the game is paused, else 0 (set by play.asm SetPause)
pauseFlag:
	.byte 0 				// value is 1 when game is paused

// ------------------------------------------
// DATA PLACEMENT. These blocks are outside the code segment on purpose.
//
// The code must end below the screen data. (Everything the imported files define,
// variables included, is inside maincode, so * here is the end of it all.)
.errorif * > SCREENS, "code runs into the screen data: move SCREENS (tiles.asm, make_assets.py)"

// Screen data: pure screen codes, no CharPad header to skip, built by tools/make_assets.py.
// Five full screens of 40 x 25 = 1000 bytes, each in a page-aligned 1024-byte slot (so
// PRINT_SCREEN copies whole pages), then the pause and game over overlays of 10 x 20 =
// 200 bytes in 256-byte slots (drawn over the well by PRINT_WELLDATA). The order is the
// SCREEN_x / WELL_x numbering in screens.asm. No code >= 232 appears except where the
// layouts place a piece tile on purpose.
.pc = SCREENS "screens"
.label titleScreenData = SCREENS
.label creditsScreenData = SCREENS + $400
.label keysScreenData = SCREENS + $800
.label selectScreenData = SCREENS + $c00
.label playscreen = SCREENS + $1000
.label pauseText = SCREENS + $1400
.label gameoverText = SCREENS + $1500
.import binary "screens.bin"
.assert "screens.bin is 5 x 1 KB screens + 2 x 256 B overlays", *, SCREENS + $1600

// Character set: all 256 chars = 2048 bytes, $3800-$3fff. VIC bank 0 sees RAM here ($3800
// is not an area where the VIC reads the character ROM). Chars 0-231 are the original font,
// title art and frame tiles; 232-238 the multicolor piece tiles (pixel pairs: 01 highlight
// $d022, 10 shadow $d023, 11 body = the cell's colour RAM, 00 background; one shape for
// all pieces, colour RAM picks the body); 239 the floor brick; 240-255 free.
.pc = $3800 "character set"
.import binary "charset.bin"
.assert "charset.bin is the full 2048-byte set", *, $4000

// fill memory with music data: the SID player and tune, at the address it was
// assembled for. music.location = $1000, music.size bytes (to $1d26).
.pc = music.location "Music"
.fill music.size, music.getData(i)
