//==================================================================
// sound.asm - music/sound-effect IRQ, NTSC/PAL detection, playsound
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Everything audible goes through one SID file (audio.sid, loaded with LoadSid in
// main.asm as `music`). Its numbered sub-tunes are both the music (title, game
// over) and the sound effects (move, rotate, drop, line, ...). A raster IRQ at
// line $80 calls music.play once per frame; playsound starts a sub-tune with
// music.init. The tune is a PAL (50 Hz) tune, so on NTSC the IRQ skips every
// 6th play call to keep the tempo right (60 * 5/6 = 50 calls a second).
//
// Imported by: main.asm (not assemblable on its own)
// Depends on: main.asm (`music` = LoadSid result, DEBUG, screenColor), kernal.asm
//             is not needed here. Imported FIRST so SND_* consts exist for later files.
// Called from: main.asm (DetectVideo, SETUP_MUSIC_IRQ), play.asm, attract.asm,
//              gameover.asm (playsound)         Mode(s): all (the IRQ never stops)
//
// ROUTINES
//   SETUP_MUSIC_IRQ  hook irq1 into the KERNAL IRQ vector, raster line $80
//                    (in: music.init already called   out: -   clobbers: A, flags; ends with cli)
//   irq1             raster IRQ: ack, save $fb-$fe, music.play (5 of 6 calls on NTSC),
//                    restore $fb-$fe, chain to $ea31 (KERNAL keyboard scan)
//   DetectVideo      isNTSC = 1 (263-line machine) or 0 (PAL, 312 lines)
//                    (in: -   out: isNTSC   clobbers: A, X, Y, flags)
//   playsound        start sub-tune A unless the sound delay counter is running
//                    (in: A = SND_*   out: -   clobbers: A, X, Y, flags)
//
// DATA / STATE
//   isNTSC           1 = NTSC, 0 = PAL (set once by DetectVideo)
//   tempoCounter     0-5, counts IRQs on NTSC; the 6th call is skipped
//   sounddelayCounter  frames before the next playsound is accepted. Counted down
//                    once per frame in UpdatePlayMode (play.asm) only; the mode
//                    start/pause routines zero it to force their sound.
//   sounddelay       per-SND_* lock time in frames (table at the end of this file)
//
// MEMORY / ZERO PAGE / HARDWARE
//   $0314/$0315      KERNAL IRQ vector, pointed at irq1
//   $d011 ($1b)      raster bit 8 = 0, screen on, 25 rows; $d012 = $80 raster compare
//   $d01a ($81)      only the raster IRQ is enabled in the VIC
//   $dc0d/$dd0d ($7f) CIA1 and CIA2 interrupts masked (the raster IRQ replaces CIA1's
//                    timer tick; reads clear anything pending); $d019 acked with $ff
//   $fb-$fe          the SID player uses these, but they are the game's screenPointer
//                    and screenPointer2 (also file_save's start pointer): irq1 saves them
//
// INVARIANTS
//   - irq1 does `cld`: a main-loop decimal window (score BCD add) must not reach the player.
//   - irq1 saves and restores $fb-$fe around music.play; remove that and long copies
//     (clears, pause) get corrupted pointers.
//   - music.init/music.play are never re-entered: playsound runs them under sei.
//   - audio.sid is a PAL tune; do not "fix" the 6-call skip without changing the tune.
//   - SND_* values are sub-tune numbers of audio.sid and index sounddelay directly.
//
// TIMING (NTSC, 17095 cycles/frame)
//   irq1 runs at line $80 (about the middle of the screen); its cost is dominated by
//   music.play (not measured here). With DEBUG = true the border is white during it.
//   DetectVideo spins about 36000 cycles worst case (about 2 frames), once at start-up.
//==================================================================

// sub-tune numbers of audio.sid (passed in A to music.init via playsound).
// 0-7 are short sound effects, 8 and 9 are the two music tracks. The numbers
// also index the sounddelay table below.
.const SND_MOVE_BLOCK = 0 			// piece moved left/right/down
.const SND_ROTATE_BLOCK = 1
.const SND_DROP_BLOCK = 2 			// piece locked
.const SND_LINE = 3 				// 1-3 lines cleared
.const SND_TETRIS = 4 				// 4 lines cleared; also the game-start sound
.const SND_PAUSE_ON = 5
.const SND_PAUSE_OFF = 6
.const SND_OPTION = 7 				// not used by any caller (grep)
.const SND_MUSIC_TITLE = 9 			// title tune, started in main.asm and attract.asm
.const SND_MUSIC_GAMEOVER = 8 		// game over tune (sounddelay 0: never locked)


//------------------------------------------------------------------
// SETUP_MUSIC_IRQ - installs irq1 as the raster interrupt at line $80
//   In:  -    Out: -    Clobbers: A, flags (leaves interrupts enabled: cli)
//   Notes: uses the KERNAL RAM vector at $0314, so the KERNAL (banked in) does
//          the register push and our irq1 ends by chaining to $ea31. The
//          commented-out $01 writes are leftovers from a banked-out variant.
//          Called once from main.asm after music.init for the title tune.
//------------------------------------------------------------------
SETUP_MUSIC_IRQ:
	sei
//	lda #$35
//	sta $01
	lda #<irq1
	sta $0314 //fffe
	lda #>irq1
	sta $0315 //ffff
	lda #$1b 				// text mode, screen on, 25 rows, scroll 3; raster bit 8 = 0
	sta $d011
	lda #$80 				// interrupt on raster line $80
	sta $d012
	lda #$81 				// VIC: enable the raster IRQ only
	sta $d01a
	lda #$7f 				// mask all CIA1 and CIA2 interrupt sources
	sta $dc0d
	sta $dd0d

	lda $dc0d 				// reading clears any pending CIA interrupt
	lda $dd0d
	lda #$ff 				// ack any pending VIC interrupt
	sta $d019

//	lda #$37
//	sta $01


	cli
	rts //jmp *
//------------------------------------------------------------------
// irq1 - raster IRQ at line $80, once per frame
//   In:  entered through the KERNAL IRQ (A, X, Y already pushed)
//   Out: -    Clobbers: nothing visible to the interrupted code (the KERNAL pops its pushes)
//   Notes: 1. cld, ack the VIC ($d019).
//          2. save $fb-$fe: the SID player uses them, the game uses them as
//             screenPointer/screenPointer2.
//          3. PAL: music.play every call. NTSC: the tune is 50 Hz, so
//             tempoCounter counts 1-5 and the 6th call is skipped (and the
//             counter reset), giving 5 of 6 = 50 plays per second at 60 Hz.
//             isNTSC = 0 never touches tempoCounter.
//          4. restore $fb-$fe (reverse order), then jmp $ea31: the KERNAL IRQ
//             body (keyboard scan into $cb, which input.asm reads), which
//             pops the registers and does the rti. The `rti` after the jmp
//             is unreachable. The pha/txa/... lines below are unused
//             leftovers from a standalone IRQ.
//------------------------------------------------------------------
irq1:
	cld 					// a main-loop decimal window must not reach the player
	// pha
	// txa
	// pha
	// tya
	// pha
	lda #$ff 				// ack the raster interrupt (writing 1s clears the flags)
	sta	$d019

.if (DEBUG) {
	lda #1
	sta $d020
}
	// the SID player uses zero page $fb-$fe, which is the game's
	// screenPointer/screenPointer2 (and file_save's startsave). keep it intact.
	lda $fb
	pha
	lda $fc
	pha
	lda $fd
	pha
	lda $fe
	pha
	// audio.sid is a PAL tune (50 Hz): on NTSC (60 Hz) skip every sixth
	// call so the tempo stays right
	lda isNTSC
	beq !play+ 				// PAL: play every time
	inc tempoCounter
	lda tempoCounter
	cmp #6
	bne !play+
	lda #0
	sta tempoCounter
	beq !skipplay+ 			// always taken (A = 0): skip this call
!play:
	jsr music.play
!skipplay:
	pla
	sta $fe
	pla
	sta $fd
	pla
	sta $fc
	pla
	sta $fb

.if (DEBUG) {
	lda screenColor
	sta $d020
}
	// pla
	// tay
	// pla
	// tax
	// pla
	jmp $ea31 				// KERNAL: keyboard scan, pop registers, rti
	rti 					// never reached



//------------------------------------------------------------------
// DetectVideo - finds out if this is an NTSC machine (263 lines) or PAL (312 lines)
//   In:  -    Out: isNTSC = 1 (NTSC) or 0 (PAL)    Clobbers: A, X, Y, flags
//   Notes: raster lines 272-311 exist only on PAL, where bit 8 of the raster
//          ($d011 bit 7) is set and the low byte ($d012) is $10 or more. NTSC
//          lines 256-262 have bit 8 set but a low byte below 7, so they do not
//          count. Polls 12*256 iterations of 12 cycles (about 36000 cycles,
//          longer than a PAL frame of 19656 and an NTSC one of 17095), so a PAL
//          machine is sure to show a late line. $d011 and $d012 are read
//          separately; a race at the bit-8 rollover is possible but harmless
//          because the poll repeats. Called once at start-up (main.asm).
//------------------------------------------------------------------
DetectVideo:
	lda #1
	sta isNTSC
	ldx #0
	ldy #0
!loop:
	lda $d011
	bpl !next+
	lda $d012
	cmp #$10
	bcc !next+
	lda #0 					// seen a line past 271: PAL
	sta isNTSC
	rts
!next:
	inx
	bne !loop-
	iny
	cpy #12 				// about 36000 cycles, longer than a frame
	bne !loop-
	rts

isNTSC:
	.byte 1 				// 1 = NTSC, 0 = PAL
tempoCounter:
	.byte 0 				// NTSC only: IRQs since the last skipped music.play (0-5)

//------------------------------------------------------------------
// playsound - starts sub-tune A of the SID (a sound effect or a music track)
//   In:  A = SND_* number (0-9)    Out: -    Clobbers: A, X, Y, flags
//   Notes: ignored while sounddelayCounter is not 0 (so a burst of moves does
//          not retrigger the effect every frame). Otherwise the counter is
//          loaded from sounddelay[A] and music.init(A) runs, followed by one
//          music.play so the new tune starts at once. php/sei/plp makes the
//          init+play pair atomic: the raster IRQ also calls music.play and
//          the player is not re-entrant. Callers that must always sound
//          (pause, game over, game start) zero sounddelayCounter first.
//          `play:` is an unreferenced label (same code, entry past the lock).
//          X and Y are zeroed for music.init (the PSID init expects A only).
//------------------------------------------------------------------
playsound:
		// dont play if counter is not 0
		ldx sounddelayCounter
		bne !skip+
		tax
		lda sounddelay,x
		sta sounddelayCounter
		txa
play:
		ldx #0
		ldy #0
		php 				// the raster IRQ calls music.play too:
		sei 				// do not let it re-enter the player
        jsr music.init
        jsr music.play
		plp
!skip:
		rts

sounddelayCounter:
	.byte 0 				// frames left until playsound accepts a new sound

// lock time in frames after starting each sub-tune, indexed by SND_* (0-9);
// 0 for the two music tracks (8, 9) means they never block anything
sounddelay:
//		  0  1  2  3  4  5  6  7  8 9
	.byte 10,10,10,35,35,25,25,10,0,0

