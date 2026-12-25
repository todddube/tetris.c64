//==================================================================
// SCORES - 24-bit BCD score and the on-screen score / level read-outs
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// The player's score is 3 bytes of packed BCD (two decimal digits a byte,
// 000000-999999). BYTE ORDER FOR EVERYTHING IN THIS FILE: MSB FIRST in
// memory, i.e. score+0 = ten-thousands/hundred-thousands, score+1 =
// hundreds/thousands, score+2 = ones/tens. The same order is used by
// `addition`, by new_score and by the hi-score table (hi-scores.asm). AddScore
// therefore starts at +2 and works towards +0. Only gameLevel (2 bytes, level
// display, play.asm) is LSB first: gameLevel+0 = tens/ones.
// Scoring: soft drop step = 1 point (blocks.asm), a line clear = lineValue *
// (level + 1), where lineValue is 40 / 100 / 300 / 1200 for 1-4 lines.
//
// Imported by: main.asm (not assemblable on its own)
//   Depends on: kernal.asm (PLOT, PRINT); play.asm (gameLevel, currentLevel);
//     lines.asm (linesMade); forward references are fine in KickAssembler
// Called from: play.asm (ResetScore, AddLineValue, PrintScore, PrintLevel),
//   blocks.asm (AddScore, PrintScore after a soft-drop step)
// Mode(s): MODE_PLAY (entername.asm copies `score` into new_score afterwards)
//
// ROUTINES
//   ResetScore    zero the score                               (clobbers A)
//   AddScore      score += addition, in decimal mode           (clobbers A, flags)
//   PrintScore    print 6 digits at SCORE_X/SCORE_Y            (clobbers A, X, Y)
//   PrintHiScore  print the best table score at TOP_X/TOP_Y      (clobbers A, X, Y)
//   AddLineValue  addition = lineValue[linesMade-1]; AddScore (currentLevel+1) times
//   PrintLevel    print the 3-digit level at LEVEL_X/LEVEL_Y   (clobbers A, X, Y)
//
// DATA / STATE
//   score      3 bytes packed BCD, MSB first
//   addition   3 bytes packed BCD, MSB first; set by the caller before AddScore
//   lineValue1/2/3  per line count (1-4), the BCD bytes of the line bonus,
//              split into three arrays: lineValue1 = MSB (+0), lineValue2 =
//              middle (+1), lineValue3 = LSB (+2)
//
// MEMORY / ZERO PAGE  none directly; text is printed through KERNAL PLOT/CHROUT
//   at fixed screen positions inside the play screen's side panel.
//
// INVARIANTS
//   - Decimal mode (sed) is on only inside AddScore; cld before rts, since the
//     SID/IRQ code and everything else assume binary mode.
//   - Every byte in score / addition must be valid BCD (no digit above 9).
//   - PrintScore / PrintLevel add $30 to a nibble, so the output is the
//     PETSCII/screen-code digit; the text goes through CHROUT so the cursor
//     colour (SET_CHAR_COLOR) applies.
//
// TIMING  AddScore about 45 cycles. The Print* routines are dominated by the
//   KERNAL PLOT and CHROUT calls (several hundred cycles each; estimate).
//==================================================================

//------------------------------------------------------------------
// ResetScore - set the player score to 000000 (does not touch the lines counters)
//   In: -   Out: score = 0,0,0   Clobbers: A
//------------------------------------------------------------------
ResetScore:
			lda #$00
			sta score+0
			sta score+1
			sta score+2
			rts

//------------------------------------------------------------------
// AddScore - score = score + addition (3 bytes BCD; 999999 + 1 wraps to 000000)
//   In:  addition+0..2 (MSB first)   Out: score updated   Clobbers: A, carry; decimal flag cleared
//   Notes: the carry ripples from the LSB (+2) up to the MSB (+0). The
//          final carry out of +0 is dropped, so the score wraps at a million.
//------------------------------------------------------------------
AddScore:
			sed 					// set decimal mode
			clc 					// clear the carry bit
			lda score+2 			// get this score
			adc addition+2 			// add the first byte
			sta score+2 			// store it.
			lda score+1 			// and the 2nd byte
			adc addition+1
			sta score+1
			lda score+0				// and the 3rd byte
			adc addition+0
			sta score+0
			cld 					// clear decimal mode
			rts

//------------------------------------------------------------------
// PrintScore - print the 6 score digits (leading zeros included) at SCORE_X/SCORE_Y
//   In:  score (MSB first)   Out: -   Clobbers: A, X, Y, flags
//   Notes: PLOT with carry clear SETS the cursor (X = row, Y = column). The
//          loop walks score+0..+2, splitting each byte into its two BCD
//          digits and printing high nibble then low nibble. Relies on CHROUT
//          preserving X.
//------------------------------------------------------------------
PrintScore:
			// set cursor position
			clc 					// clear carry bit so we set cursor
			ldx #SCORE_Y
			ldy #SCORE_X
			jsr PLOT 				// move cursor so we can use PRINT

			ldx #0					// start with left most byte (MSB)
!loop:
			lda score,x 			// get value
			pha 					// push to stack
			lsr 					// shift 4 times to right
			lsr
			lsr
			lsr
			clc
			adc #$30 				// add #$30 to it to get a screencode
			jsr PRINT 				// print it
			pla 					// restore value
			and #%00001111 			// get rid of leftmost bits
			clc
			adc #$30 				// create a screen code
			jsr PRINT 				// print it
			inx 					// update counter
			cpx #3
			bne !loop- 				// continue
			rts

//------------------------------------------------------------------
// PrintHiScore - print the best score of the hi-score table in the TOP-SCORE strip
//   In:  hiscore_table_start (hi-scores.asm): entry 1, 3 BCD bytes MSB first
//   Out: -   Clobbers: A, X, Y, flags
//   Notes: same digit loop as PrintScore, reading the table instead of `score`. The
//          table is kept best-first by INSERT_HISCORE_ENTRY, so entry 1 is the top
//          score. Called once when a game starts: the table cannot change in play.
//------------------------------------------------------------------
PrintHiScore:
			clc 					// set cursor
			ldx #TOP_Y
			ldy #TOP_X
			jsr PLOT

			ldx #0					// start with the most significant byte
!loop:
			lda hiscore_table_start,x
			pha
			lsr 					// high nibble
			lsr
			lsr
			lsr
			clc
			adc #$30 				// screen code of the digit
			jsr PRINT
			pla
			and #%00001111 			// low nibble
			clc
			adc #$30
			jsr PRINT
			inx
			cpx #3
			bne !loop-
			rts

//------------------------------------------------------------------
// AddLineValue - add the line-clear bonus: lineValue[linesMade] * (currentLevel + 1)
//   In:  linesMade = lines cleared at once (1-4), currentLevel (0-based)
//   Out: score updated   Clobbers: A, X, Y, flags, addition
//   Notes: linesMade must be 1-4 (Y = linesMade-1 indexes the arrays). The
//          bonus is copied into `addition` (lineValue1 -> +0 MSB ... lineValue3
//          -> +2 LSB) and AddScore is repeated currentLevel+1 times (dex/bpl
//          counts X down through 0).
//------------------------------------------------------------------
AddLineValue:
			ldy linesMade 			// get made lines amount
			dey 					// minus 1 to get currect offset to lineValue array
			lda lineValue1,y 		// get 1st byte
			sta addition+0 			// put in addition
			lda lineValue2,y 		// same for middle byte
			sta addition+1
			lda lineValue3,y 		// and last byte
			sta addition+2

			ldx currentLevel 		// get the current player level
									// this is how many times the score is added
!loop:
			jsr AddScore 			// add the score
			dex
			bpl !loop- 				// keep doing this until all levels have been added
			rts


//------------------------------------------------------------------
// PrintLevel - print the 3-digit level at LEVEL_X/LEVEL_Y
//   In:  gameLevel+0/+1 (packed BCD, LSB FIRST: the opposite of score)
//   Out: -   Clobbers: A, X, Y, flags
//   Notes: prints the low nibble of gameLevel+1 (hundreds), then the high and
//          low nibble of gameLevel+0 (tens, ones). gameLevel is kept by play.asm.
//------------------------------------------------------------------
PrintLevel:
			clc 					// position cursor in the LEVEL box
			ldx #LEVEL_Y
			ldy #LEVEL_X
			jsr PLOT

			// do 1st byte.
			// only do the first 4 bits of this byte

			lda gameLevel+1
			and #%00001111 			// get rid of leftmost bits
			clc
			adc #$30 				// create a screen code
			jsr PRINT 				// print it

			// do 2nd byte

			lda gameLevel+0
			pha 					// push to stack
			lsr 					// shift 4 times to right
			lsr
			lsr
			lsr
			clc
			adc #$30 				// add #$30 to it to get a screencode
			jsr PRINT 				// print it

			pla 					// restore value
			and #%00001111 			// get rid of leftmost bits
			clc
			adc #$30 				// create a screen code
			jsr PRINT 				// print it
			rts



// ---------------------------

score:
			.byte 0,0,0 		// 24 bits score value, packed BCD (6 digits), MSB first.
addition:
			.byte 0,0,0 		// score to add goes here (packed BCD, MSB first)


// http://tetris.wikia.com/wiki/Scoring
// indexed by lines cleared - 1. Packed BCD, one array per score byte, so the
// bonuses are: 1 line = 000040, 2 = 000100, 3 = 000300, 4 = 001200 points.
// (the original labels said lineValue1 was the LSB; the code copies it to
// addition+0, which AddScore treats as the MSB, so lineValue1 is the MSB)
// lines:          1   2   3   4
lineValue1:
			.byte  00, 00, 00, 00 	// left most byte of score (MSB, addition+0)
lineValue2:
			.byte  00, 01, 03,$12	// middle byte (addition+1)
lineValue3:
			.byte $40, 00, 00, 00   // right most byte of score (LSB, addition+2)

