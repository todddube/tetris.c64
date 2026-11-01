//==================================================================
// SCREENS - drawing whole screens and well overlays, clearing, saving the well
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Every screen of the game (title, credits, keys, level select / hi-scores,
// play field) is a block of RAW SCREEN CODES stored in the "screen data"
// segment at $4000 (main.asm). Two block sizes exist:
//   full screen  21 x 21 = 441 bytes, one byte per cell, row after row, NO
//                row padding. Copied to screen RAM at column 10, row 0
//                ($040a), so it occupies columns 10-30, rows 0-20.
//   well overlay 10 x 20 = 200 bytes (pause / game over text). Copied to
//                column 12, row 0 ($040c), exactly on top of the well
//                (columns 12-21, rows 0-19).
// The files hold ONLY screen codes: no CharPad header, no colour data, no
// width/height bytes (the sizes are the constants below). Colour RAM is
// derived from the characters afterwards: both print routines end by
// jumping to ColourAll (multicolor.asm), which looks every cell up in
// colourTable. Never store colour in the data files.
//
// Also here: ClearScreen / SET_CHAR_COLOR (blank the 40x25 screen, apply the
// text colour) and SavePlayArea / RestorePlayArea (keep the well in a buffer
// while the pause text covers it).
//
// Imported by: main.asm (not assemblable on its own)
//   Depends on: blocks.asm (SetScreenPointer, DownOneRow, screenPointer),
//     multicolor.asm (ColourAll, BuildColourTable), kernal.asm (PRINT),
//     main.asm (screenColor, charColor, the data labels playscreen,
//     titleScreenData, ... pauseText, gameoverText; forward references)
// Called from: attract.asm, levelselect.asm, entername.asm, play.asm,
//   gameover.asm, main.asm (start-up, F5 text colour)
//
// ROUTINES
//   PRINT_SCREEN      copy a 21x21 screen to column 10      (in: Y = SCREEN_x)
//   PRINT_WELLDATA    copy a 10x20 overlay onto the well    (in: Y = WELL_x)
//   ClearScreen       fill $0400-$07e7 with spaces, set border/background
//   SET_CHAR_COLOR    rebuild colourTable, recolour, send the colour code
//   SavePlayArea      copy the 10x20 well to playAreaBuffer (optionally blank it)
//   RestorePlayArea   copy playAreaBuffer back to the well
//
// DATA / STATE
//   screenDataLow/High  address table indexed by SCREEN_x
//   wellDataLow/High    address table indexed by WELL_x
//   dataWidth/dataHeight  copy-loop counters (loaded from the constants)
//   playAreaErase       1 = SavePlayArea also blanks the well (play.asm only sets it to 1)
//   playAreaBuffer      200 bytes, row after row, 10 per row
//   chrColorCodes       PETSCII colour code for each of the 16 colours
//
// MEMORY / ZERO PAGE
//   $0400-$07ff  screen RAM = the playfield (see CLAUDE.md); written directly
//   $fb/$fc      screenPointer, used by Save/RestorePlayArea (via SetScreenPointer, DownOneRow)
//   $d020/$d021  border / background, set by ClearScreen
//
// INVARIANTS
//   - Data layout must match the constants: 441-byte files for 21x21, 200 for 10x20.
//   - The PRINT_* routines patch their own operands, so this code must stay in RAM.
//   - Y (the index) is clobbered; both PRINT_* routines return through ColourAll's rts.
//   - $20 is "empty": the well buffer round-trips raw screen codes, so line state survives a pause.
//
// TIMING (NTSC 17095 cycles/frame; estimates)
//   PRINT_SCREEN   about 11k cycles of copying + ColourAll (about 14k) = roughly 1.5 frames
//   PRINT_WELLDATA about 5.3k + ColourAll = roughly 1.1 frames
//   SavePlayArea   about 7k (with erase), RestorePlayArea about 4.6k
//==================================================================

// well dimensions
.const wellWidth = 10 			// columns of the well (screen columns 12-21)
.const wellHeight = 20 			// rows of the well (screen rows 0-19)

// screen dimensions
.const screenWidth = 21 		// columns
.const screenHeight = 21		// rows

// screen id: index into screenDataLow/High (pass in Y to PRINT_SCREEN)
.const SCREEN_TITLE = 0
.const SCREEN_CREDITS = 1
.const SCREEN_KEYS = 2
.const SCREEN_LEVELSELECT = 3 	// also the hi-score screen (the table is printed over it)
.const SCREEN_PLAY = 4

// well data id: index into wellDataLow/High (pass in Y to PRINT_WELLDATA)
.const WELL_PAUSE = 0
.const WELL_GAMEOVER = 1
.const WELL_TEMP = 2 			// no table entry and no user found: unused

//------------------------------------------------------------------
// PRINT_SCREEN - copy one 21x21 screen of screen codes to screen RAM at column 10
//   In:  Y = SCREEN_x index          Out: -   (returns through ColourAll's rts)
//   Clobbers: A, X, Y, flags, dataWidth, dataHeight
//   Notes: SELF-MODIFYING. The operands of "lda $ffff,x" (readScreen+1/+2)
//          and "sta $ffff,y" (writeScreen+1/+2) are patched: read = the
//          screen's data address, write = $040a. X is the read index and
//          runs straight through the 441 bytes (a wrap to 0 bumps the high
//          byte of the read address); Y is the column inside the current
//          row. After 21 bytes the write address moves down 40 (one screen
//          row, 16-bit add with page carry) and Y restarts. The patched
//          operands are reset on every call, so repeated calls are fine.
//          Ends with "jmp ColourAll" so colour RAM matches the new chars.
//------------------------------------------------------------------
PRINT_SCREEN:
	// get source address and patch it into the lda below (self-modifying)
	lda screenDataLow,y
	sta readScreen+1
	lda screenDataHigh,y
	sta readScreen+2
	// reset screen address: $040a = row 0, column 10
	lda #10
	sta writeScreen+1
	lda #04
	sta writeScreen+2
	// set the data counters
	lda #screenWidth
	sta dataWidth
	lda #screenHeight
	sta dataHeight

	ldx #0 					// reset read index
	ldy #0 					// reset write index
readScreen:
	lda $ffff,x 			// get data ($ffff is a placeholder: operand patched above)
writeScreen:
	sta $ffff,y 			// store at destination (operand patched, moves a row at a time)
	inx 					// update read counter
	bne !skip+ 				// roll over?
	inc readScreen+2  		// yes. go to next memory page (source is not page aligned)
!skip:
	iny 					// update row counter
	cpy dataWidth			// this row done?
	bne readScreen 	 			// no, continue
	ldy #$00 				// reset the row counter
	lda writeScreen+1 			// get lo byte of current screen position
	clc
	adc #40 				// add 40 to that, goto next row (screen is 40 wide; the data is 21)
	bcc !skip+ 				// overflow?
	inc writeScreen+2  			// then go to next memory page
!skip:
	sta writeScreen+1 			// store lo byte

	dec dataHeight 			// update counter
	bne readScreen 				// not all rows done yet
	jmp ColourAll 				// colour RAM follows the new characters (tail call: ColourAll's rts returns to our caller)

//------------------------------------------------------------------
// PRINT_WELLDATA - copy a 10x20 overlay (pause / game over text) onto the well
//   In:  Y = WELL_x index            Out: -   (returns through ColourAll's rts)
//   Clobbers: A, X, Y, flags, dataWidth, dataHeight
//   Notes: same self-modifying loop as PRINT_SCREEN (operands of wellRead and
//          wellWrite are patched) but the destination is $040c (row 0,
//          column 12), 10 bytes per row, 20 rows, 200 bytes in all. The overlay
//          replaces whatever is in the well; use SavePlayArea first if the
//          well must come back (pause does, game over does not).
//          Ends with "jmp ColourAll", like PRINT_SCREEN.
//------------------------------------------------------------------
PRINT_WELLDATA:
	// get source address and patch it into wellRead (self-modifying)
	lda wellDataLow,y
	sta wellRead+1
	lda wellDataHigh,y
	sta wellRead+2
	// reset screen address: $040c = row 0, column 12 (first well column)
	lda #12
	sta wellWrite+1
	lda #04
	sta wellWrite+2
	// set the data counters
	lda #wellWidth
	sta dataWidth
	lda #wellHeight
	sta dataHeight

	ldx #0 					// reset read index
	ldy #0 					// reset write index
wellRead:
	lda $ffff,x 			// get data (operand patched above)
wellWrite:
	sta $ffff,y 			// store at destination (operand patched, moves a row at a time)

	inx 					// update read counter
	bne !skip+ 				// roll over?
	inc wellRead+2  		// yes. go to next memory page (data may straddle a page)
!skip:
	iny 					// update write counter
	cpy dataWidth			// this row done?
	bne wellRead 	 		// no, continue
	ldy #$00 				// reset the row counter
	lda wellWrite+1 		// get lo byte of current screen position
	clc
	adc #40 				// add 40 to that, goto next row (data rows are 10 wide, screen rows 40)
	bcc !skip+ 				// overflow?
	inc wellWrite+2 		// then go to next memory page
!skip:
	sta wellWrite+1 		// store lo byte

	dec dataHeight 			// update counter
//	lda dataHeight
	bne wellRead 			// not all rows done yet
	jmp ColourAll 			// colour RAM follows the new characters

// -----------------------------------------

//------------------------------------------------------------------
// ClearScreen - blank the whole text screen and set border / background
//   In:  screenColor (main.asm) = colour for $d020 and $d021
//   Out: -     Clobbers: A, X, Y, flags (via SET_CHAR_COLOR / ColourAll)
//   Notes: writes $20 to all four pages $0400-$07ff, so it also wipes the
//          sprite pointers at $07f8 (the game uses no sprites). Colour RAM is
//          then rebuilt from the (now blank) screen by SET_CHAR_COLOR.
//          About 7.4k cycles for the fill + SET_CHAR_COLOR (estimate).
//------------------------------------------------------------------
ClearScreen:
	lda screenColor
	sta $d020 			// set border color
	sta $d021 			// set screen color
	ldx #$00 			// reset offset register
!loop:
	lda #$20			// #$20 is space
	sta $0400,x 		// store in screen ram
	sta $0500,x
	sta $0600,x
	sta $0700,x
	inx 				// increment counter
	bne !loop- 			// continue?
	jsr SET_CHAR_COLOR
	rts

//------------------------------------------------------------------
// SET_CHAR_COLOR - apply the current text colour everywhere
//   In:  charColor (must be 1-7, see main.asm)   Out: -
//   Clobbers: A, X, Y, flags
//   Notes: rebuilds colourTable (every ordinary char -> charColor), recolours
//          all of colour RAM (about 14k cycles) and sends the matching PETSCII
//          colour code through CHROUT so KERNAL-printed text (score, hi-score
//          table) comes out in the same colour. Called from ClearScreen and
//          from main.asm when F5 changes the text colour.
//------------------------------------------------------------------
SET_CHAR_COLOR:
	jsr BuildColourTable 	// text colour changed: rebuild colours and
	jsr ColourAll 			// apply them

	ldx charColor
	lda chrColorCodes,x // get correct chr$ code
	jsr PRINT 				// CHROUT: a colour code only sets the cursor colour
	rts


// ---------------------------------------------

//------------------------------------------------------------------
// SavePlayArea - copy the well (10 x 20 cells) into playAreaBuffer
//   In:  playAreaErase = 1 to blank the well while saving, 0 to just copy
//   Out: playAreaBuffer filled, row after row, 10 bytes per row (200 total)
//   Clobbers: A, X, Y, flags, screenPointer ($fb/$fc), currentRow (lines.asm)
//   Notes: reads raw screen codes straight from screen RAM, columns 12-21 of
//          rows 0-19. Only screen RAM is touched: colour RAM is derived from
//          the characters (ColourWell, once a frame in play mode), so blanking
//          the well here is enough and no colour is saved.
//          About 7k cycles with erase (estimate).
//------------------------------------------------------------------
SavePlayArea:
	// point to the beginning of the first row

	ldx #12 				// x position is set to 12
	ldy #0 					// y position to 0
	jsr SetScreenPointer 	// set screen memory pointer

	ldx #$00				// reset buffer pointer
	stx currentRow 			// reset the row counter
!loop:
	lda (screenPointer),y 	// get screen data
	sta playAreaBuffer,x 	// store it in the buffer
	lda playAreaErase 		// erase it as well?
	beq !skip+ 				// no
	lda #$20 				// write a space
	sta (screenPointer),y
!skip:
	inx 					// update buffer pointer
	iny  					// update row character counter
	cpy #10 				// stored whole line?
	bne !loop- 				// no, keep reading

	inc currentRow 			// go to the next row
	lda currentRow 			// what value is it now?
	cmp #20 				// all 20 rows checked?
	beq !skip+	 			// yes, exit
	jsr DownOneRow 			// no, go one row down
	ldy #$00 				// reset row character counter
	jmp !loop-	 			// do next row
!skip:
	rts

// ---------------------------------------------

//------------------------------------------------------------------
// RestorePlayArea - write playAreaBuffer back into the well
//   In:  playAreaBuffer from an earlier SavePlayArea      Out: -
//   Clobbers: A, X, Y, flags, screenPointer ($fb/$fc), currentRow (lines.asm)
//   Notes: mirror image of SavePlayArea. Screen RAM only; the next
//          ColourWell recolours the cells. About 4.6k cycles (estimate).
//------------------------------------------------------------------
RestorePlayArea:
	ldx #12
	ldy #0
	jsr SetScreenPointer

	ldx #$00 				// reset buffer counter
	stx currentRow 			// and row index
!loop:
	lda playAreaBuffer,x 	// get buffer data
	sta (screenPointer),y 	// store on screen
!skip:
	inx 					// update buffer pointer
	iny  					// update row character counter
	cpy #10 				// done whole line?
	bne !loop- 				// no

	inc currentRow 			// go to the next row
	lda currentRow 			// what value is it now?
	cmp #20 				// all 20 rows checked?
	beq !skip+	 			// yes, exit
	jsr DownOneRow 			// no, go one row down
	ldy #$00 				// reset row character counter
	jmp !loop-	 			// do next row
!skip:
	rts

// ------------------------------------------------

// screens mapped to their memory positions (index = SCREEN_x; the labels are
// in the "screen data" segment at $4000, main.asm)
screenDataLow:
	.byte <titleScreenData, <creditsScreenData, <keysScreenData
	.byte <selectScreenData, <playscreen
screenDataHigh:
	.byte >titleScreenData, >creditsScreenData, >keysScreenData
	.byte >selectScreenData, >playscreen

// well text mapped to memory locations (index = WELL_x; WELL_TEMP has no entry)
wellDataLow:
	.byte <pauseText, <gameoverText
wellDataHigh:
	.byte >pauseText, >gameoverText

// dataSourceHi/Lo and dataDestinationHi/Lo are not referenced anywhere (the
// copy loops patch their own operands instead). Kept as they were.
// where is the screen data coming from?
dataSourceHi:
			.byte 0
dataSourceLo:
			.byte 0

// what is the data size?
// also used as counters! (PRINT_SCREEN / PRINT_WELLDATA load them from
// screenWidth/Height or wellWidth/Height and count them down)
dataWidth:
			.byte 0
dataHeight:
			.byte 0

// where does it need to go?
// this is a screen memory location
dataDestinationHi:
			.byte 0
dataDestinationLo:
			.byte 0


// -----------------------------------------------

// chr$ codes needed for cursor when the character color is changed
// indexed by C64 colour number 0-15 (the same value as charColor): PETSCII
// colour control codes, e.g. 5 = white, 30 = green, 158 = yellow
chrColorCodes:
//        0	  1	2  3   4   5  6  7   8   9   10  11  12  13  14  15
	.byte 144,5,28,159,156,30,31,158,129,149,150,151,152,153,154,155

// 1 = SavePlayArea blanks the well as it copies (pause sets it to 1)
playAreaErase:
		.byte 0

// the saved well: 20 rows x 10 columns of raw screen codes, row after row
playAreaBuffer:
		.fill wellWidth * wellHeight, 0
