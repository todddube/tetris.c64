//==================================================================
// SCREENS - drawing whole screens and well overlays, clearing, saving the well
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Every screen of the game (title, credits, keys, level select / hi-scores, play
// field) is a block of RAW SCREEN CODES in screens.bin, loaded at SCREENS (main.asm,
// tiles.asm). tools/make_assets.py draws them; it is the source, not the .bin.
//   full screen  40 x 25 = 1000 bytes, one byte per cell, row after row, in a 1024-byte
//                slot that starts on a page boundary: slot k is at SCREENS + k*$400, so
//                the whole screen is four page copies and only high bytes are tabled.
//                Copied to screen RAM $0400 as it is (the last 24 bytes of a slot are
//                zero and land on $07e8-$07ff: the unused sprite pointers).
//   well overlay 10 x 20 = 200 bytes (pause / game over text) in a 256-byte slot after
//                the screens. Copied onto the well at WELL_ADDR.
// The files hold ONLY screen codes: no CharPad header, no colour data, no
// width/height bytes. Colour RAM is derived from the characters afterwards: both print
// routines end by jumping to ColourAll (multicolor.asm), which looks every cell up in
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
//   PRINT_SCREEN      copy a 40x25 screen to screen RAM      (in: Y = SCREEN_x)
//   PRINT_WELLDATA    copy a 10x20 overlay onto the well    (in: Y = WELL_x)
//   ClearScreen       fill $0400-$07e7 with spaces, set border/background
//   SET_CHAR_COLOR    rebuild colourTable, recolour, send the colour code
//   SavePlayArea      copy the 10x20 well to playAreaBuffer (optionally blank it)
//   RestorePlayArea   copy playAreaBuffer back to the well
//
// DATA / STATE
//   screenDataHigh      page address table indexed by SCREEN_x (slots are page aligned)
//   wellDataLow/High    address table indexed by WELL_x
//   dataWidth/dataHeight  copy-loop counters (loaded from the constants)
//   playAreaErase       1 = SavePlayArea also blanks the well (play.asm only sets it to 1)
//   playAreaBuffer      200 bytes, row after row, 10 per row (WELL_WIDTH x WELL_HEIGHT)
//   chrColorCodes       PETSCII colour code for each of the 16 colours
//
// MEMORY / ZERO PAGE
//   $0400-$07ff  screen RAM = the playfield (see CLAUDE.md); written directly
//   $fb/$fc      screenPointer, used by Save/RestorePlayArea (via SetScreenPointer, DownOneRow)
//   $07e8-$07ff  overwritten with zeros by PRINT_SCREEN (the sprite pointers; the game uses no sprites)
//   $d020/$d021  border / background, set by ClearScreen
//
// INVARIANTS
//   - Data layout must match tools/make_assets.py: 1024-byte page-aligned screen slots, 200-byte overlays.
//   - The PRINT_* routines patch their own operands, so this code must stay in RAM.
//   - Y (the index) is clobbered; both PRINT_* routines return through ColourAll's rts.
//   - $20 is "empty": the well buffer round-trips raw screen codes, so line state survives a pause.
//
// TIMING (NTSC 17095 cycles/frame; estimates)
//   PRINT_SCREEN   about 10.5k cycles of copying + ColourAll (about 14k) = roughly 1.5 frames
//   PRINT_WELLDATA about 5.3k + ColourAll = roughly 1.1 frames
//   SavePlayArea   about 7k (with erase), RestorePlayArea about 4.6k
//==================================================================

// the well is WELL_WIDTH x WELL_HEIGHT at WELL_X/WELL_Y (tiles.asm)
.const wellWidth = WELL_WIDTH
.const wellHeight = WELL_HEIGHT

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
// PRINT_SCREEN - copy one 40x25 screen of screen codes to screen RAM, then colour it
//   In:  Y = SCREEN_x index          Out: -   (returns through ColourAll's rts)
//   Clobbers: A, X, Y, flags
//   Notes: SELF-MODIFYING. The high bytes of the four "lda $ff00,x" operands are
//          patched to the four pages of the screen's slot (screenDataHigh, +1, +2, +3);
//          the low bytes are 0 because the slots are page aligned. One pass of X over
//          0-255 copies a page from each. The fourth page is only 232 bytes of screen:
//          the 24 bytes after it come from the slot's zero padding and land on the
//          unused sprite pointers. The patched operands are rewritten on every call.
//          Ends with "jmp ColourAll" so colour RAM matches the new chars.
//------------------------------------------------------------------
PRINT_SCREEN:
	lda screenDataHigh,y 		// first page of the slot
	sta readScreen0+2
	clc
	adc #1
	sta readScreen1+2
	adc #1
	sta readScreen2+2
	adc #1
	sta readScreen3+2

	ldx #0
readScreen0:
	lda $ff00,x 			// operand patched above (page; low byte 0)
	sta $0400,x
readScreen1:
	lda $ff00,x
	sta $0500,x
readScreen2:
	lda $ff00,x
	sta $0600,x
readScreen3:
	lda $ff00,x
	sta $0700,x
	inx
	bne readScreen0
	jmp ColourAll 			// colour RAM follows the new characters (tail call: ColourAll's rts returns to our caller)

//------------------------------------------------------------------
// PRINT_WELLDATA - copy a 10x20 overlay (pause / game over text) onto the well
//   In:  Y = WELL_x index            Out: -   (returns through ColourAll's rts)
//   Clobbers: A, X, Y, flags, dataWidth, dataHeight
//   Notes: self-modifying row copy (operands of wellRead and wellWrite are
//          patched): the destination is WELL_ADDR (the well's top-left cell),
//          10 bytes per row, 20 rows, 200 bytes in all. The overlay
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
	// reset screen address: the well's top-left cell
	lda #<WELL_ADDR
	sta wellWrite+1
	lda #>WELL_ADDR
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
//          sprite pointers at $07f8 (the game uses no sprites). PRINT_SCREEN clears
//          them to zero instead. Colour RAM is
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
//   Notes: reads raw screen codes straight from screen RAM, the 10x20 cells at
//          WELL_X/WELL_Y. Only screen RAM is touched: colour RAM is derived from
//          the characters (ColourWell, once a frame in play mode), so blanking
//          the well here is enough and no colour is saved.
//          About 7k cycles with erase (estimate).
//------------------------------------------------------------------
SavePlayArea:
	// point to the beginning of the first row

	ldx #WELL_X 			// first well cell
	ldy #WELL_Y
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
	ldx #WELL_X
	ldy #WELL_Y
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
// in the "screens" segment at SCREENS, main.asm). Only the page is stored: slots are page aligned.
screenDataHigh:
	.byte >titleScreenData, >creditsScreenData, >keysScreenData
	.byte >selectScreenData, >playscreen

// well text mapped to memory locations (index = WELL_x; WELL_TEMP has no entry)
wellDataLow:
	.byte <pauseText, <gameoverText
wellDataHigh:
	.byte >pauseText, >gameoverText

// loop counters of PRINT_WELLDATA (loaded from wellWidth / wellHeight, counted down)
dataWidth:
			.byte 0
dataHeight:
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
