//==================================================================
// attract.asm - MODE_ATTRACT: the title / credits / keys / hi-score screen cycle
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// The idle mode: after start-up, after F1 during play, and after name entry. It shows
// four screens in turn, each for ATTRACT_DELAY frames, and starts the game when the
// player presses RETURN (DOWN) or the joystick fire button (TURNCLOCK).
//   attractStep 0 SCREEN_TITLE   1 SCREEN_CREDITS   2 SCREEN_KEYS   3 SCREEN_LEVELSELECT
//   (step 3 is the hi-score screen: PRINT_HISCORE_TABLE is drawn over it), then back to 0.
// The title tune (SND_MUSIC_TITLE) is (re)started on entry and keeps playing across the cycle.
//
// Imported by: main.asm (not assemblable on its own)
// Depends on: screens.asm (PRINT_SCREEN, SCREEN_* ids), hi-scores.asm (PRINT_HISCORE_TABLE),
//   sound.asm (playsound, SND_MUSIC_TITLE), input.asm (DOWN, TURNCLOCK, inputResult),
//   levelselect.asm (StartLevelSelectMode)
// Called from: main.asm START (Start), main.asm loop (Update), play.asm RESET_GAME and
//   entername.asm EndEnterNameMode (Start)
// Mode(s): MODE_ATTRACT (1). Next mode: MODE_SELECTLEVEL, set in EndAttractMode.
//
// ROUTINES
//   StartAttractMode   title tune + title screen, reset the cycle   (clobbers A, Y, ...)
//   UpdateAttractMode  per frame: count down, check start, rotate screens
//   EndAttractMode     gameMode = MODE_SELECTLEVEL, StartLevelSelectMode
//
// DATA / STATE
//   attractDelay  frames left on the current screen, counts down from ATTRACT_DELAY
//   attractStep   index of the screen on show (0-3), also the PRINT_SCREEN index
// TIMING  ATTRACT_DELAY = 254 frames = about 4.2 s per screen on NTSC (59.83 Hz), a full
//   cycle about 17 s. PRINT_SCREEN spans into the next frame (it ends in ColourAll,
//   about 14k cycles per the CLAUDE.md), which is harmless here.
//==================================================================

.const ATTRACT_DELAY = 254		// frames each attract screen stays up (about 4.2 s NTSC)

// -----------------------------------------

//------------------------------------------------------------------
// StartAttractMode - enter the attract cycle at the title screen
//   In:  -   Out: title screen drawn, attractStep = SCREEN_TITLE (0), attractDelay full
//   Clobbers: A, X, Y, screen pointers
//   Notes: ends with `jmp PRINT_SCREEN`, so PRINT_SCREEN's rts returns to our caller.
//          The tune restarts every time (also after RESET / name entry).
//------------------------------------------------------------------
StartAttractMode:
	lda #SND_MUSIC_TITLE
	jsr playsound
	lda #ATTRACT_DELAY
	sta attractDelay
	ldy #SCREEN_TITLE
	sty attractStep
	jmp PRINT_SCREEN

// -----------------------------------------

//------------------------------------------------------------------
// UpdateAttractMode - per frame: start the game on RETURN / fire, else rotate the screens
//   In:  inputResult   Out: none (may change gameMode via EndAttractMode)
//   Clobbers: A, X, Y
//   Notes: on the frame the delay hits 0 the screen swap runs and the key test is skipped.
//------------------------------------------------------------------
UpdateAttractMode:
	dec attractDelay
	beq triggered 			// swap screen when triggered

	// check for key or joy button press

	lda inputResult
	cmp #DOWN 				// enter pressed?
	beq !skip+ 				// yes
	cmp #TURNCLOCK 			// joy button pressed?
	beq !skip+ 				// yes
	rts
!skip:
	jmp EndAttractMode		// start the game

triggered:
	lda #ATTRACT_DELAY 		// reset the delay
	sta attractDelay

	inc attractStep 		// go to next screen
	lda attractStep
	cmp #4 					// have we done all 4 screens (steps 0-3)?
	bne !skip+				// no. continue cycle
	lda #SCREEN_TITLE 		// yes. reset cycle
	sta attractStep
!skip:
	ldy attractStep
	jsr PRINT_SCREEN

	lda attractStep
	cmp #3					// the hi-score screen (SCREEN_LEVELSELECT)?
	bne !exit+

	ldx #14					// row 14 (PRINT_HISCORE_TABLE: X = row ...
	ldy #14					// ... Y = column)
	jsr PRINT_HISCORE_TABLE
!exit:
	rts



// -----------------------------------------

//------------------------------------------------------------------
// EndAttractMode - RETURN / fire pressed: go to level select (only exit from this mode)
//   Clobbers: A, X, Y
//------------------------------------------------------------------
EndAttractMode:
	lda #MODE_SELECTLEVEL
	sta gameMode
	jsr StartLevelSelectMode
	rts

// -----------------------------------------

attractStep:
	.byte 0					// screen on show, 0-3 = SCREEN_TITLE..SCREEN_LEVELSELECT

attractDelay:
	.byte 0					// frames until the next screen, 254 down to 0
