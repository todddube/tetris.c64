//==================================================================
// play.asm - MODE_PLAY: game start, per-frame input and gravity, levels, pause
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// The game proper. StartPlayMode sets up a new game (drop speed, level, score, first
// two pieces). UpdatePlayMode runs once per frame (main loop, raster line 251, then
// main.asm calls ColourWell) and does exactly ONE of, in priority order:
//   1. pauseFlag set        -> UpdatePause (only P matters)
//   2. linesMade != 0       -> UpdateLineFlash (completed rows are flashing; input ignored)
//   3. an input event       -> move / rotate / soft drop / pause / reset (one action per frame)
//   4. no event             -> DoLogic: gravity (DropBlock) and, when a piece lands,
//                              line check and the next piece
// The well is the screen itself (see CLAUDE.md), so all collision work is in blocks.asm
// and lines.asm; this file only sequences it.
//
// Imported by: main.asm (not assemblable on its own)
// Depends on: blocks.asm (NewBlock, DropBlock, BlockLeft/Right/Down/RotateCW/CCW, fallDelay,
//   fallDelayTimer, nextBlockID), lines.asm (CheckLines, FlashLines, RemoveLines, linesMade,
//   totalFlashDelay, AddLinesTotal, ResetLinesMade, PrintTotalLinesMade), scores.asm
//   (ResetScore, AddLineValue, PrintScore, PrintLevel), screens.asm (PRINT_SCREEN,
//   PRINT_WELLDATA, SavePlayArea, RestorePlayArea, playAreaErase), random.asm, sound.asm
//   (playsound, SND_*, sounddelayCounter), input.asm (inputResult and key codes)
// Called from: levelselect.asm EndLevelSelectMode (StartPlayMode), main.asm loop
//   (UpdatePlayMode)
// Mode(s): MODE_PLAY (3). Leaves to MODE_GAMEOVER (EndPlayMode, when NewBlock does not
//   fit) or MODE_ATTRACT (RESET_GAME, F1).
//
// ROUTINES
//   StartPlayMode     new game: level, drop delay, screen, score, first pieces
//   UpdatePlayMode    per-frame dispatcher (above)
//   DoLogic           gravity + landing: DropBlock, CheckLines, NewBlock
//   EndPlayMode       gameMode = MODE_GAMEOVER, StartGameOverMode
//   AddLevel          level up: counters, BCD level, shorter drop delay
//   UpdateLineFlash   hand-off from CheckLines: flash, then score, remove, next piece
//   SetPause / UpdatePause   pause on / off
//   RESET_GAME        F1: back to the attract cycle
//
// LEVEL AND SPEED MATHS
//   fallDelay (blocks.asm) = frames between automatic one-row drops. Starts at
//   DEFAULT_DROP_DELAY (70) and each AddLevel subtracts delayChange (4): level 0 = 70
//   frames (about 1.17 s/row NTSC), level 9 = 34, and the 17th level reaches 2. It is
//   clamped at 2 (SBC borrow -> 2), so the fastest drop is a row every 2 frames. 70 is
//   not a multiple of 4, so it never reaches 0. Frames, not time: the game runs at
//   59.83 Hz on NTSC, 50 Hz on PAL.
//   currentLevel = binary level (also the score multiplier, see AddLineValue). gameLevel
//   = the same count as 2-byte packed BCD, LSB first, for PrintLevel. levelLinesCounter
//   = lines made since the last level up; reaching linesPerLevel (10) levels up, and the
//   excess carries over (AddLevel subtracts 10).
//
// DATA / STATE  currentLevel, gameLevel, levelLinesCounter (end of file); pauseFlag and
//   gameMode live in main.asm; inputResult in input.asm.
// MEMORY / ZERO PAGE  $d012 (raster, only to stir the random seed); the well through
//   Save/RestorePlayArea (screen RAM only; colour RAM follows via ColourWell, which main.asm
//   runs after every UpdatePlayMode, so pause and line flashing never touch it).
// INVARIANTS  decimal mode is set only inside AddLevel (sed ... cld). Exactly one new
//   piece is created per landed piece: DoLogic does it when no line was made, otherwise
//   UpdateLineFlash does it after the flash. NewBlock returns A=0 if the piece fits.
//==================================================================

.const linesPerLevel = 10		// level advance threshold: lines made at one level before the next
.const delayChange = 4 			// game goes this much faster each level: fallDelay -= 4 frames
.const DEFAULT_DROP_DELAY = 70	// frames per automatic row drop at level 0 (about 1.17 s NTSC)

// --------------------------------------------

//------------------------------------------------------------------
// StartPlayMode - begin a new game at the level chosen in level select
//   In:  currentLevel = start level 0-9 (set by levelselect.asm)
//   Out: screen drawn, score/lines/level reset, first piece falling, next piece shown
//   Clobbers: A, X, Y, screen pointers, zero page $fb-$fe (via PRINT_SCREEN / NewBlock)
//   Notes: the old comment "level and drop delay have already been set" is wrong for the
//          delay: it is reset to DEFAULT_DROP_DELAY here, then AddLevel is called
//          currentLevel times, so currentLevel is re-counted from 0 by AddLevel.
//          The levelLinesCounter that AddLevel disturbs is cleared further down.
//          Two GetRandom calls (here and in NewBlock) give the first two pieces.
//------------------------------------------------------------------
StartPlayMode:
	lda #0
	sta sounddelayCounter
	lda #SND_TETRIS
	jsr playsound

	// reset drop delay (both the reload value and the running timer)
	lda #DEFAULT_DROP_DELAY
	sta fallDelay
	sta fallDelayTimer

	// stir the random seed with the raster line: time spent in the menus varies
	lda rndseed+1
	eor $d012
	ora #$01 				// an all-zero seed would never move
	sta rndseed+1

	// add the levels
	// currentLevel has been set by levelselect.asm. AddLevel counts it up
	// itself, so start the count at 0 and clear the displayed level too.
	// AddLevel will modify the drop delay
	ldx currentLevel		// X = levels to add (0-9)
	lda #0
	sta currentLevel
	sta gameLevel
	sta gameLevel+1
	cpx #0					// level 0: nothing to add
	beq !skip+
!loop:
	jsr AddLevel			// (preserves X)
	dex
	bne !loop-
!skip:
	ldy #SCREEN_PLAY
	jsr PRINT_SCREEN
	jsr PrintLevel			// show the starting level (BCD digits)
	jsr PrintHiScore 		// and the score to beat

    // set up player stats
    jsr ResetScore 			// reset player score...
    jsr ResetLinesMade		// and total lines made

    // reset play stats
    lda #$00 				// reset the lines counter...
    sta levelLinesCounter 	// which is used to go up levels.
    sta linesMade 			// and no lines made

	// set the next block value
	// NewBlock will use this value for a new block
	// and set the nextBlockID again for the next call
	jsr GetRandom			// A = 0-6
	sta nextBlockID 		// this will be printed as the next block
							// to fall
    jsr NewBlock 			// get a new player block (A=0 fits; not checked: the well is empty)
	rts

//------------------------------------------------------------------
// UpdatePlayMode - one frame of play (called from the main loop after GetInput)
//   In:  inputResult (this frame's event), pauseFlag, linesMade
//   Out: none; may call EndPlayMode / RESET_GAME / SetPause
//   Clobbers: A, X, Y, flags, screen pointers
//   Notes: ONE action per frame. A handled move/rotate/drop plays its sound and returns
//          WITHOUT running gravity that frame; NOINPUT, or an event not listed here
//          (F3/F5/RUNSTOP are handled in main.asm), falls to DoLogic. Soft drop (DOWN)
//          sets fallDelayTimer = 1 when the piece lands (BlockDown), so DropBlock locks
//          it on the next gravity frame. Dispatch is a cpx/bne chain on the key codes.
//          UpdateRandom runs every frame (also while paused) so the seed depends on
//          timing; sounddelayCounter (sound effect retrigger delay) counts down here.
//------------------------------------------------------------------
UpdatePlayMode:
	jsr UpdateRandom

	lda sounddelayCounter
	beq !skip+
	dec sounddelayCounter
!skip:
	// check to see if we are in pause mode
	lda pauseFlag
	beq !skip+
	jsr UpdatePause			// paused: nothing else moves, gravity is frozen
	rts
!skip:
	// check if we are flashing made lines
	// (CheckLines sets linesMade and totalFlashDelay when a piece lands; input is ignored
	// until UpdateLineFlash clears linesMade again)
	lda linesMade
	beq !skip+
	jsr UpdateLineFlash
	rts
!skip:
	// check input and react
	// we only allow one action per update.
//	jsr GetInput
	ldx inputResult
	cpx #NOINPUT
	bne !nextControl+
	// no input, so forward game: gravity runs only on frames without an event
	jmp DoLogic

!nextControl:
	cpx #RESET				// F1
	bne !nextControl+
	jmp RESET_GAME

!nextControl:
	cpx #PAUSE				// P
	bne !nextControl+
	jmp SetPause

!nextControl:
	cpx #LEFT
	bne !nextControl+
	jsr BlockLeft
	lda #SND_MOVE_BLOCK
	jsr playsound
	rts
!nextControl:
	cpx #RIGHT
	bne !nextControl+
	jsr BlockRight
	lda #SND_MOVE_BLOCK
	jsr playsound
	rts
!nextControl:
	cpx #TURNCOUNTER		// A / joystick up
	bne !nextControl+
	jsr BlockRotateCCW
	lda #SND_ROTATE_BLOCK
	jsr playsound
	rts
!nextControl:
	cpx #TURNCLOCK			// S / joystick fire
	bne !nextControl+
	jsr BlockRotateCW
	lda #SND_ROTATE_BLOCK
	jsr playsound
	rts
!nextControl:
	cpx #DOWN				// RETURN / joystick down: anything else falls to DoLogic
	bne DoLogic
	jsr BlockDown
	lda #SND_MOVE_BLOCK
	jsr playsound
	rts

//------------------------------------------------------------------
// DoLogic - gravity step and what follows a landing
//   In:  -   Out: -   Clobbers: A, X, Y, flags
//   Notes: DropBlock returns A = 0 nothing (timer running), 1 fell one row, 2 landed.
//          On a landing: drop sound, CheckLines. If lines were made (linesMade != 0)
//          return at once: the NEXT piece is created by UpdateLineFlash after the flash.
//          Otherwise NewBlock now; it returns A=0 if the piece fits, non-zero = game over.
//------------------------------------------------------------------
DoLogic:
	// ---- execute game logic

	jsr DropBlock 			// move play block down if delay has passed
	cmp #$02 				// Acc=2 means that a new block is needed
	beq !skip+
	rts 					// block still in play, no line check needed
!skip:
	lda #SND_DROP_BLOCK
	jsr playsound

	jsr CheckLines 			// block has dropped, so check
	lda linesMade 			// are lines made?
	beq !skip+ 				// no, place new block
	rts 					// yes. do not create a new block now
							// UpdateLineFlash will do that later on
!skip:
	jsr NewBlock 			// Acc=0 means the new block fits
	beq !skip+ 				// fits. so exit
	jmp EndPlayMode 		// no fit!
!skip:
	rts

//------------------------------------------------------------------
// EndPlayMode - the new piece does not fit: game over
//   Out: gameMode = MODE_GAMEOVER; jsr StartGameOverMode returns here, then rts to the main loop
//------------------------------------------------------------------
EndPlayMode:
	lda #MODE_GAMEOVER
	sta gameMode
	jsr StartGameOverMode
	rts

// -------------------------------------------------

//------------------------------------------------------------------
// AddLevel - go up one level: counters, BCD level, shorter drop delay
//   In:  -   Out: currentLevel +1, gameLevel +1 (BCD), levelLinesCounter -= linesPerLevel,
//        fallDelay -= delayChange (clamped at 2), fallDelayTimer = fallDelay
//   Clobbers: A, flags (X, Y untouched: StartPlayMode loops on X)
//   Notes: decimal mode window: sed ... cld around the gameLevel add only. The caller
//          decides WHEN to level up (UpdateLineFlash: levelLinesCounter >= linesPerLevel);
//          StartPlayMode calls it currentLevel times and then resets levelLinesCounter.
//------------------------------------------------------------------
AddLevel:
	inc currentLevel		// go up a level

	// update the level values
	// so we can print it later

	sed 					// set decimal mode
	clc 					// clear the carry bit
	lda gameLevel+0  		// get current total lines value
	adc #$01   				// go up a level
	sta gameLevel+0 		// store it.

	lda gameLevel+1 		// and the 2nd byte.
	adc #$00 				// only adds the BCD carry out of the low byte (99 -> 100)
	sta gameLevel+1
	cld 					// clear decimal mode

	// reset the 'lines made this level' counter

	lda levelLinesCounter
	sec
	sbc #linesPerLevel		// restart count ... (keeps the excess; wraps below 0 at game start,
							// where StartPlayMode clears it afterwards)
	sta levelLinesCounter 	// ... so we can restart this check.

	// decrease the game delay

	lda fallDelay 			// get the current delay (frames per row)
	sec
	sbc #delayChange		// make delay shorter
	bcs !skip+ 				// is delay lower than 0?
	lda #2 					// yes: clamp at the shortest delay.
!skip:
	sta fallDelay 			// store the new delay value
	sta fallDelayTimer 		// reset the current delay counter
	rts


// --------------------------------------------------

//------------------------------------------------------------------
// UpdateLineFlash - per frame while linesMade != 0: flash, then finish the clear
//   In:  linesMade (1-4), totalFlashDelay (counts down; set to flashTime by CheckLines)
//   Out: when the flash is over: lines removed, score/lines/level updated, linesMade = 0,
//        next piece created (or EndPlayMode if it does not fit)
//   Clobbers: A, X, Y, flags, screen pointers
//   Notes: hand-off from DoLogic -> CheckLines (marks rows, copies them to madeLinesData,
//          sets totalFlashDelay) -> this routine on each following frame. FlashLines counts
//          totalFlashDelay down and toggles the rows; only when it reaches 0 does the
//          clear run. Order matters: lines total and score use linesMade and the CURRENT
//          level (before AddLevel), RemoveLines uses the marked rows, and linesMade is
//          cleared last (the sound choice reads it first: 4 lines = SND_TETRIS).
//------------------------------------------------------------------
UpdateLineFlash:
	jsr FlashLines
	lda totalFlashDelay 	// flashed long enough?
	// sta $0400
	beq exitflash			// yes. remove the lines and update score
	rts 					// not yet. do this again on next update

exitflash:
	// flashing is all done

	jsr AddLinesTotal 		// add the made lines to total
	jsr PrintTotalLinesMade // and print these

	jsr AddLineValue		// add score made by lines
	jsr PrintScore 			// show the score

	jsr RemoveLines 		// then remove lines from screen

	lda levelLinesCounter 	// get lines made so far in this level
	clc
	adc linesMade 			// add the made lines
	sta levelLinesCounter

	lda #SND_LINE
	ldx linesMade 			// determine sound to play
	cpx #4
	bne !skip+
	lda #SND_TETRIS
!skip:
	jsr playsound 			// play it

	lda #$00				// reset the lines made
	sta linesMade

	// go up a level?

	lda levelLinesCounter	// get lines made so far at this level
	cmp #linesPerLevel 		// did we make enough to go up a level?
	bcc !skip+ 				// no: If the C flag is 0, then A (unsigned) < NUM (unsigned)
							// and BCC will branch
	jsr AddLevel 			// go up 1 level
	jsr PrintLevel 			// print it
!skip:
	// add a new block to play with

	jsr NewBlock 			// create a new block
	beq !skip+ 				// fits. so exit
	jmp EndPlayMode 		// no fit!
!skip:
	rts

// --------------------------------------------------

//------------------------------------------------------------------
// SetPause - freeze the game and show the PAUSED text in the well
//   In: -   Out: pauseFlag = 1, well contents saved to playAreaBuffer, well blanked, text printed
//   Clobbers: A, X, Y, screen pointers (jmp target of UpdatePlayMode: its rts returns)
//   Notes: sounddelayCounter is zeroed so the pause sound is never suppressed. The saved
//          well includes the falling piece; UpdatePause puts it all back.
//------------------------------------------------------------------
SetPause:
	lda #1
	sta pauseFlag
	lda #0
	sta sounddelayCounter
	lda #SND_PAUSE_ON
	jsr playsound

	// save the well data
	lda #1 					// set the erase flag
	sta playAreaErase
	jsr SavePlayArea

	// print the pause text
	ldy #WELL_PAUSE
	jsr PRINT_WELLDATA
	rts

// ----------------------------------------------

//------------------------------------------------------------------
// UpdatePause - while paused: wait for the P key event, then restore the well
//   In: inputResult   Out: pauseFlag = 0 and the well restored when P is seen
//   Clobbers: A, screen pointers
//   Notes: only PAUSE is looked at (F1 does nothing while paused). A held P repeats
//          every INPUTDELAY frames (10), so holding it past that un-pauses again.
//------------------------------------------------------------------
UpdatePause:
//	jsr GetInput
	lda inputResult
	cmp #PAUSE
	bne !exit+
	lda #0
	sta pauseFlag
	sta sounddelayCounter
	lda #SND_PAUSE_OFF
	jsr playsound
	jsr RestorePlayArea
!exit:
	rts

// ----------------------------------------------

//------------------------------------------------------------------
// RESET_GAME - F1 during play: abandon the game and return to the attract cycle
//   Out: gameMode = MODE_ATTRACT; jmp StartAttractMode (its rts returns to the main loop)
//   Notes: no score is entered in the hi-score table on this path.
//------------------------------------------------------------------
RESET_GAME:
	lda #MODE_ATTRACT
	sta gameMode
	jmp StartAttractMode

// -----------------------------------------------------

// current player level: binary, 0-9 from level select then +1 per level up. Score
// multiplier (AddLineValue runs AddScore currentLevel+1 times). levelselect.asm also
// uses this variable for the cursor selection before StartPlayMode re-counts it.
currentLevel:
	.byte 0
// values for printing the current level. LSB first. packed BCD, 2 bytes.
gameLevel:
	.byte 0,0

// this byte holds lines made after last
// level increase. threshold is declared on top of file.
levelLinesCounter:
	.byte 0				// 0-13 in practice (<10 after a level up)

