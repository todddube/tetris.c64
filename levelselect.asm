//==================================================================
// levelselect.asm - MODE_SELECTLEVEL: choose the start level 0-9, with a flashing digit
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Shows the level select / hi-score screen (SCREEN_LEVELSELECT) with the ten level digits laid
// out in two rows. The chosen digit blinks. LEFT / RIGHT (keys , and . or joystick) change it
// within 0-9, DOWN (RETURN) or TURNCLOCK (joystick fire) accepts and starts the game.
// The selection is left in currentLevel (play.asm) for StartPlayMode, which turns it into
// that many AddLevel calls (faster drop, level counter, score multiplier).
//
// Imported by: main.asm (not assemblable on its own)
// Depends on: screens.asm (PRINT_SCREEN, SCREEN_LEVELSELECT), hi-scores.asm
//   (PRINT_HISCORE_TABLE), kernal.asm (PLOT, PRINT), play.asm (currentLevel, StartPlayMode)
// Called from: attract.asm EndAttractMode (Start), main.asm loop (Update)
// Mode(s): MODE_SELECTLEVEL (2). Next mode: MODE_PLAY, set in EndLevelSelectMode.
//
// ROUTINES
//   StartLevelSelectMode   reset selection to 0, draw screen and hi-score table
//   UpdateLevelSelectMode  per frame: read input, redraw old digit, blink the new one
//   EndLevelSelectMode     gameMode = MODE_PLAY, StartPlayMode
//
// DATA / STATE
//   currentLevel (play.asm)  selected level 0-9, read by StartPlayMode
//   previousLevel   digit to redraw solid when the selection moves
//   levelDisplayFlag  0 = digit currently blanked, 1 = shown      levelFlashDelay  frame counter
//   levelX / levelY   screen column / row of each digit 0-9 (columns 16-24 step 2, rows 7 and 9)
// MEMORY  digits are printed through PLOT/CHROUT as screen digits ('0' + n = $30 + n).
// TIMING  FLASH_DELAY = 18 frames per blink phase = 0.3 s on NTSC.
//==================================================================

.const FLASH_DELAY = 18		// frames between blink toggles of the selected digit

// ----------------------------------

//------------------------------------------------------------------
// StartLevelSelectMode - draw the screen and reset the selection to level 0
//   In: -   Out: currentLevel = previousLevel = 0, levelDisplayFlag = 0, levelFlashDelay = 1
//   Clobbers: A, X, Y, screen pointers
//   Notes: levelFlashDelay = 1 makes the first Update toggle the digit on at once.
//------------------------------------------------------------------
StartLevelSelectMode:
	lda #$00
	sta currentLevel
	sta previousLevel
	sta levelDisplayFlag
	lda #1
	sta levelFlashDelay 		// and delay counter

	ldy #SCREEN_LEVELSELECT
	jsr PRINT_SCREEN

	// print the hi scores! (X = row 14, Y = column 14)
	ldx #14
	ldy #14
	jsr PRINT_HISCORE_TABLE

	rts

// --------------------------------------------------

//------------------------------------------------------------------
// UpdateLevelSelectMode - per frame: handle input, then blink the selected digit
//   In:  inputResult   Out: may call EndLevelSelectMode (jmp, so its rts returns to the caller)
//   Clobbers: A, X, Y, carry
//   Notes: input codes other than TURNCLOCK / DOWN / LEFT / RIGHT just fall into the blink.
//          At the limits (0 and 9) LEFT / RIGHT do nothing. A move redraws the old digit
//          solid and forces the new one to show next frame (levelDisplayFlag = 1,
//          levelFlashDelay = 1); traced: the same call's dec then reaches 0 and toggles the
//          flag 1 -> 0, so the new digit starts in its blank phase for FLASH_DELAY frames.
//------------------------------------------------------------------
UpdateLevelSelectMode:
//	jsr GetInput 				// check for input
	ldx inputResult
	cpx #NOINPUT
	beq doLevelFlash

	// there is input

	cpx #TURNCLOCK 				// hit fire?
	bne !skip+
	jmp EndLevelSelectMode
!skip:
	cpx #DOWN 					// hit return?
	bne !skip+
	jmp EndLevelSelectMode
!skip:
	cpx #LEFT
	bne !skip+
	lda currentLevel
	beq doLevelFlash 			// we cant go lower, goto flashing
	sta previousLevel 			// store level
	dec currentLevel 			// and change level
	jmp inputDone
!skip:
	cpx #RIGHT
	bne doLevelFlash  			// no further relevant input, goto flashing
	lda currentLevel
	cmp #9
	beq doLevelFlash 			// we cannot go higher, goto flashing
	sta previousLevel
	inc currentLevel
inputDone:
	// level select has changed
	// make sure previous level is showing

	ldx previousLevel
	lda levelY,x
	pha
	lda levelX,x
	tay
	pla
	tax
	clc						// carry clear = set cursor (and keeps the adc below a plain add)
	jsr PLOT

	lda previousLevel
	adc #$30  				// add #$30 to it to get a screencode
	jsr PRINT

	// make sure to show change asap

	lda #$01
	sta levelDisplayFlag
	sta levelFlashDelay

doLevelFlash:
	dec levelFlashDelay
	beq !skip+ 				// do flashing
	rts 					// nothing to do anymore
!skip:
	// we are going to flash the level indicator

	lda #FLASH_DELAY
	sta levelFlashDelay 	// reset the delay counter

	// set cursor to correct location

	ldx currentLevel
	lda levelY,x
	pha
	lda levelX,x
	tay
	pla
	tax
	clc
	jsr PLOT

	// flip the display flag

	lda levelDisplayFlag
	eor #%00000001
	sta levelDisplayFlag

	beq space 				// flag clear? then print space
	lda currentLevel 		// get the level value
	adc #$30 				// add #$30 to it to get a screencode (relies on PLOT leaving carry clear)
	jmp PRINT 				// print and exit
space:
	lda #$20
	jmp PRINT 				// and exit

// ----------------------------------

//------------------------------------------------------------------
// EndLevelSelectMode - start the game with the chosen level
//   In: currentLevel = 0-9   Clobbers: A, X, Y (StartPlayMode)
//------------------------------------------------------------------
EndLevelSelectMode:
	lda #MODE_PLAY
	sta gameMode
	jsr StartPlayMode
	rts

// ----------------------------------

// x/y positions of level numbers on screen (column / row), indexed by level 0-9
//        0  1  2  3  4  5  6  7  8  9
levelX:
	.byte 16,18,20,22,24,16,18,20,22,24
levelY:
	.byte 07,07,07,07,07,09,09,09,09,09

levelFlashDelay:
	.byte 0 				// counter
levelDisplayFlag:
	.byte 0					// render number or space
previousLevel:
	.byte 0
