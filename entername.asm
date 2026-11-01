//==================================================================
// entername.asm - MODE_ENTERNAME: high-score check and name entry after game over
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Entered from gameover.asm when the player dismisses the game over text. It shows the
// hi-score screen (SCREEN_LEVELSELECT, the same art as the level select), copies the final
// score into the hi-score code, and asks PROCESS_NEW_SCORE whether it earned a place.
//   Yes: the score is already inserted in the table (blank name); the player types a
//        7-character name with CONTROLLED_INPUT, then the table is written to disk.
//   No:  a "too bad / game over" message; DOWN (RETURN) or joystick fire continues.
// Either way the mode ends by going back to the attract cycle.
//
// Imported by: main.asm (not assemblable on its own)
// Depends on: hi-scores.asm (PROCESS_NEW_SCORE, PRINT_HISCORE_TABLE, new_score, new_hiscore,
//   entry_offset, hiscore_table_start, TABLE_NAMELENGTH), controlled_input.asm
//   (CONTROLLED_INPUT, PRINT_CURSOR, input_len, input_buffer), scores.asm (score),
//   file_save.asm (SAVE_FILE), screens.asm (PRINT_SCREEN), attract.asm (StartAttractMode)
// Called from: gameover.asm EndGameOverMode (Start), main.asm loop (Update)
// Mode(s): MODE_ENTERNAME (5). Next mode: MODE_ATTRACT, set in EndEnterNameMode.
//
// ROUTINES
//   StartEnterNameMode   build the screen, test for a hi-score, prepare the name field
//   UpdateEnterNameMode  per frame: edit the name, or wait for a key when no hi-score
//   EndEnterNameMode     gameMode = MODE_ATTRACT, StartAttractMode
//   PrintHappyMessage / PrintSadMessage   17x2 characters straight into screen RAM
//
// DATA / STATE  no variables of its own. new_hiscore (hi-scores.asm) is both the result
//   (0 = no hi-score, 1-3 = place in the table) and the mode's sub-state flag.
// MEMORY / ZERO PAGE
//   $0400+52 and $0400+92  screen rows 1 and 2, columns 12-28: the message lines (the text
//     bytes are stored raw into screen RAM, no PETSCII conversion)
//   $c6  KERNAL keyboard queue length: zeroed so keys typed during game over are dropped
//   name field: screen column 21, row 13 + place (the table prints one entry per row from
//     row 14 at column 14: 6 score digits, a space, then the name at column 21)
// INVARIANTS  input_buffer is dot-padded before the first CONTROLLED_INPUT call, and the
//   copy to the table is exactly TABLE_NAMELENGTH bytes. SAVE_FILE is slow KERNAL
//   disk I/O and blocks the main loop (many frames) at the end of name entry.
//==================================================================

// ------------------------------------------------

//------------------------------------------------------------------
// StartEnterNameMode - show the hi-score screen and prepare name entry (or the sad message)
//   In:  score (3-byte BCD, scores.asm, msB first as new_score expects)
//   Out: new_hiscore = 0 (no place) or 1-3; when non-zero input_len = 0, input_buffer =
//        7 dots, the cursor is drawn on the player's table row at column 21
//   Clobbers: A, X, Y, screen pointers (PRINT_SCREEN / PLOT)
//   Notes: PROCESS_NEW_SCORE inserts the entry into the table already; only the name is
//          still missing. A score of 0 never qualifies.
//------------------------------------------------------------------
StartEnterNameMode:
	ldy #SCREEN_LEVELSELECT
	jsr PRINT_SCREEN

	// see if we have a high score
	// copy player score to the hiscore new_score variable
	lda score
	sta new_score
	lda score+1
	sta new_score+1
	lda score+2
	sta new_score+2
	jsr PROCESS_NEW_SCORE

	ldx #14
	ldy #14
	jsr PRINT_HISCORE_TABLE

	// this is not zero when a score has been added
	lda new_hiscore // new_score_entry
	beq noNewHiScore

	// print the hiscore message
	jsr PrintHappyMessage

	// reset input len counter and pad the name buffer with dots
	ldx #0
	stx input_len
	lda #$2e
!loop:
	sta input_buffer,x
	inx
	cpx #TABLE_NAMELENGTH 	// same as MAX_INPUT_CHARS
	bne !loop-
	ldx #0

	// put cursor in right position: row = 13 + place (1-3), so row 14-16
	lda #13
	clc
	adc new_hiscore // new_score_entry
	tax				// PLOT wants the row in X ...
	ldy #21 		// x pos: ... and the column in Y
	clc				// carry clear = set the position
	jsr PLOT
	jsr PRINT_CURSOR

	// clear input buffer: zero the KERNAL keyboard queue count so stale key presses
	// (from playing) do not end up in the name
	lda #0
	sta $c6
	rts

noNewHiScore:
	jsr PrintSadMessage
	rts

// ------------------------------------------------

//------------------------------------------------------------------
// UpdateEnterNameMode - per frame: name editing, or wait for a key
//   In:  new_hiscore (0 = no hi-score), inputResult (only used when new_hiscore = 0)
//   Out: none; may end the mode
//   Clobbers: A, X, Y
//   Notes: Z-flag convention of CONTROLLED_INPUT: Z set means "keep editing", Z clear
//          means done (RETURN pressed, name not empty; see controlled_input.asm). On done the 7 name bytes go to hiscore_table_start + 3 +
//          entry_offset (after the 3 score bytes), then SAVE_FILE writes the table.
//------------------------------------------------------------------
UpdateEnterNameMode:
	lda new_hiscore // new_score_entry
	bne waitForInput

	// wait for a button or key
	lda inputResult
	cmp #DOWN
	beq !exit+
	cmp #TURNCLOCK
	beq !exit+
	rts
!exit:
	jmp EndEnterNameMode

// player is entering name
waitForInput:

	// accumulator is 0 when input is not yet done
	jsr CONTROLLED_INPUT
	beq !exit+

	// done
	// copy name from buffer to score entry
	ldy entry_offset
	ldx #0
!loop:
	lda input_buffer,x
	sta hiscore_table_start+3,y
	iny
	inx
	cpx #TABLE_NAMELENGTH
	bne !loop-

	// save to disk
	jsr SAVE_FILE

	jmp EndEnterNameMode
!exit:
	rts

// ------------------------------------------------

//------------------------------------------------------------------
// EndEnterNameMode - back to the title cycle (the only way out of this mode)
//   Clobbers: A, X, Y (StartAttractMode prints the title screen)
//------------------------------------------------------------------
EndEnterNameMode:
	lda #MODE_ATTRACT
	sta gameMode
	jsr StartAttractMode
	rts

// ------------------------------------------------

// PrintHappyMessage / PrintSadMessage - copy two 17-character lines into rows 1 and 2
//   (screen RAM $0400+52 and $0400+92, column 12). Clobbers A, X, Y.
PrintHappyMessage:
	ldy #0
	ldx #17
!loop:
	lda hiscoremessage1,y
	sta $0400+52,y
	lda hiscoremessage2,y
	sta $0400+52+40,y
	iny
	dex
	bne !loop-
	rts

PrintSadMessage:
	ldy #0
	ldx #17
!loop:
	lda noHiscoremessage1,y
	sta $0400+52,y
	lda noHiscoremessage2,y
	sta $0400+52+40,y
	iny
	dex
	bne !loop-
	rts

// ------------------------------------------------

// 17 characters each; the message tables must stay exactly 17 bytes (loop counts X = 17)
hiscoremessage1:
	.text " a new hiscore!! "
hiscoremessage2:
	.text " enter your name "
noHiscoremessage1:
	.text "   too bad  :(   "
noHiscoremessage2:
	.text "    game over    "
