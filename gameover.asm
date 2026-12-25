//==================================================================
// gameover.asm - MODE_GAMEOVER: fill-then-clear animation of the well, "game over" text
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Entered when NewBlock reports that a new piece does not fit. A three-step state machine
// (currentStep) runs one well row per frame:
//   STEP_FILLWELL      fill the 20 well rows with drawCharacter (105), bottom row first
//   STEP_CLEARWELL     overwrite them with spaces, bottom row first
//   STEP_GAMEOVERTEXT  print WELL_GAMEOVER text and wait for RETURN / joystick fire
// then hand over to the name entry mode.
//
// Imported by: main.asm (not assemblable on its own)
// Depends on: kernal.asm (PLOT, PRINT), screens.asm (PRINT_WELLDATA, WELL_GAMEOVER),
//   sound.asm (playsound, SND_MUSIC_GAMEOVER, sounddelayCounter), input.asm (DOWN,
//   TURNCLOCK, inputResult), entername.asm (StartEnterNameMode)
// Called from: play.asm EndPlayMode (Start), main.asm loop (Update)
// Mode(s): MODE_GAMEOVER (4). Next mode: MODE_ENTERNAME, set in EndGameOverMode.
//
// ROUTINES
//   StartGameOverMode   game over tune, step = FILLWELL, 20 rows to do
//   UpdateGameOverMode  per frame: run the current step
//   DrawLine            print one 10-character row of drawCharacter in the well
//   EndGameOverMode     gameMode = MODE_ENTERNAME, StartEnterNameMode
//
// DATA / STATE
//   currentStep   0-2 (STEP_*)       drawCharacter  char for DrawLine: 105, then $20
//   linesLeft     row to draw next, counts 19 down to 0; the step ends when it goes negative
//
// MEMORY  draws through the KERNAL (PLOT + CHROUT), so the cursor's colour (charColor)
//   is used; the well is the 10x20 cells at WELL_X/WELL_Y. The pieces' colour RAM follows the
//   screen characters (ColourWell is NOT run in this mode, so the filled rows take
//   whatever colour RAM already holds; unverified how it looks).
// TIMING  one row per frame: 20 frames for the fill, 20 for the clear (about 0.7 s each at
//   59.83 Hz). The step 2 wait has no timeout.
//==================================================================

// code concerning the game over mode

// states of the game over mode (values of currentStep)
.const STEP_FILLWELL = 0		// animating: fill rows with drawCharacter
.const STEP_CLEARWELL = 1		// animating: blank rows again
.const STEP_GAMEOVERTEXT = 2	// text shown, waiting for DOWN / TURNCLOCK

// ------------------------------------------------

//------------------------------------------------------------------
// StartGameOverMode - set up the fill animation and start the game over music
//   In:  -   Out: currentStep = STEP_FILLWELL, drawCharacter = 105, linesLeft = 19
//   Clobbers: A (playsound: X, Y)
//   Notes: sounddelayCounter is zeroed first so the tune is never suppressed by a still-
//          running effect delay. Called from EndPlayMode right after gameMode is set.
//------------------------------------------------------------------
StartGameOverMode:
	// play game over music
	lda #0
	sta sounddelayCounter
	lda #SND_MUSIC_GAMEOVER
	jsr playsound

	// prepare for the first step
	lda #STEP_FILLWELL
	sta currentStep
	// we will render this block (PETSCII 105 through CHROUT; the glyph is in the game's charset)
	lda #105
	sta drawCharacter
	// and we need to do 20 lines (rows 19..0: the counter is tested with bmi after dec)
	lda #19
	sta linesLeft
	rts

// ---------------------------------------------------

//------------------------------------------------------------------
// UpdateGameOverMode - per frame: one row of the current step, or wait for input
//   In:  currentStep, linesLeft, inputResult   Out: may call EndGameOverMode
//   Clobbers: A, X, Y (DrawLine / PRINT_WELLDATA)
//   Notes: each animation step draws one row, then `dec linesLeft; bmi` ends the step
//          when it wraps below 0 (20 rows done). FILLWELL ends by switching drawCharacter
//          to space and restarting the count; CLEARWELL ends by printing the game over text.
//------------------------------------------------------------------
UpdateGameOverMode:
	lda currentStep 		// which step to ...

	cmp #STEP_FILLWELL 		// perform?
	bne !otherStep+

	jsr DrawLine
	dec linesLeft
	bmi !skip+
	rts
!skip:
	inc currentStep
	lda #$20
	sta drawCharacter
	lda #19
	sta linesLeft
	rts

!otherStep:
	cmp #STEP_CLEARWELL
	bne !otherStep+

	jsr DrawLine
	dec linesLeft
	bmi !skip+
	rts
!skip:
	// done clearing
	// print text and go to next mode
	ldy #WELL_GAMEOVER
	jsr PRINT_WELLDATA
	inc currentStep
	rts
!otherStep:
	// STEP_GAMEOVERTEXT: waiting for a key or fire button
	lda inputResult
	cmp #DOWN
	beq !exit+
	cmp #TURNCLOCK
	beq !exit+
	rts
!exit:
	jmp EndGameOverMode
	//rts

// ----------------------------------------------------

//------------------------------------------------------------------
// DrawLine - print 10 copies of drawCharacter on well row linesLeft (0-19, from WELL_Y)
//   In:  linesLeft (row 0-19), drawCharacter   Out: -   Clobbers: A, X, Y, carry
//   Notes: PLOT takes row in X and column in Y; carry clear = set position. CHROUT keeps
//          Y, so Y is the 10-character loop counter.
//------------------------------------------------------------------
DrawLine:
	lda linesLeft
	clc
	adc #WELL_Y 			// well row -> screen row
	tax
	ldy #WELL_X
	clc 					// carry clear = set the cursor
	jsr PLOT

	lda drawCharacter
	ldy #10
!loop:
	jsr PRINT
	dey
	bne !loop-
	rts

// ---------------------------------------------------

//------------------------------------------------------------------
// EndGameOverMode - leave for the high-score / name entry mode
//   Clobbers: A, X, Y (StartEnterNameMode)
//------------------------------------------------------------------
EndGameOverMode:
	lda #MODE_ENTERNAME
	sta gameMode
	jsr StartEnterNameMode
	rts

// ---------------------------------------------------


// the character to fill the well with
drawCharacter:
	.byte 0				// 105 while filling, $20 (space) while clearing
// the mode step variable
currentStep:
	.byte 0				// STEP_FILLWELL / STEP_CLEARWELL / STEP_GAMEOVERTEXT
// the amount of lines left to fill
linesLeft:
	.byte 0				// next row to draw: 19 down to 0, $ff when the step is done
