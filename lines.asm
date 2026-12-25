
//==================================================================
// LINES.ASM - made-line detection, flash, removal and the LINES counter
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Like blocks.asm, this works directly on screen RAM: the well is 10 wide x 20 high
// from WELL_X/WELL_Y (tiles.asm; row numbers below are well rows 0-19), and a cell is empty only if it holds $20. After a piece
// lands, CheckLines looks for rows with no $20 in them and copies them into a buffer.
// For flashTime frames FlashLines then hides/shows those rows from the buffer, and
// when the flash is over RemoveLines deletes the rows by shifting everything above
// them down one row. There is no separate board array to keep in sync.
//
// Imported by: main.asm (not assemblable on its own)
// Depends on: kernal.asm (PLOT, PRINT = CHROUT), blocks.asm (SetScreenPointer,
//             DownOneRow, screenPointer $fb/$fc, screenPointer2 $fd/$fe)
// Called from: play.asm   (DoLogic -> CheckLines; UpdatePlayMode -> UpdateLineFlash ->
//              FlashLines, then AddLinesTotal, PrintTotalLinesMade, RemoveLines)
//              Mode(s): MODE_PLAY.  scores.asm and play.asm also read linesMade.
//
// FLOW  1. DoLogic: piece landed -> CheckLines. linesMade = 0: NewBlock at once.
//       2. linesMade > 0: totalFlashDelay = flashTime. UpdatePlayMode now calls
//          UpdateLineFlash every frame (linesMade != 0 doubles as the "flashing"
//          state) and ignores input and gravity.
//       3. FlashLines runs once per frame: totalFlashDelay counts down 60..0; every
//          flashDelay (10) frames it toggles the rows between hidden and shown, so
//          they flash 3 times (6 toggles, ends shown).
//       4. At totalFlashDelay = 0: count lines, score, RemoveLines, linesMade = 0,
//          level check, NewBlock (all in play.asm).
//
// ROUTINES
//   ResetLinesMade        linesTotal = 0 (new game)
//   AddLinesTotal         linesTotal += linesMade, BCD (sed window)
//   PrintTotalLinesMade   print the 3-digit total at LINES_X/LINES_Y
//   CheckLines            find full rows (max 4), fill linesMade, lineRowNumbers, madeLinesData
//   FlashLines            per-frame flash step (see FLOW)
//   RemoveLines           delete every made row, top to bottom
//   SetLinePointers       helper: screenPointer = well row Y, screenPointer2 = well row Y-1
//   MoveLineData          helper: shift all rows above a made row down by one
//
// DATA / STATE   linesMade (0-4), linesTotal (2-byte BCD, LSB first, max 999 shown),
//   lineRowNumbers[4] (row 0-19 of each made line, ascending), madeLinesData[40]
//   (the 10 chars of each made line, in the same order), currentRow, currentLineIndex,
//   currentFlashDelay, lineFlashFlag, totalFlashDelay, rowsToCheck (unused).
// MEMORY / ZERO PAGE  Screen RAM $0400 + row*40 + 12..21 read and written through
//   (screenPointer),y and (screenPointer2),y. $fb-$fe are shared with the SID player;
//   irq1 saves them, so these routines may be interrupted safely. No colour RAM access:
//   colours follow the tile chars via ColourWell, which runs every frame.
// INVARIANTS
//   - lineRowNumbers is filled in ascending row order. RemoveLines depends on it:
//     removing the upper line first does not move the rows below it, so the later
//     row numbers stay valid. Do not change the scan direction without fixing that.
//   - The 4-line cap: CheckLines stops at 4 because lineRowNumbers (4 bytes) and
//     madeLinesData (40 bytes) cannot hold more (and one piece cannot complete more
//     than 4 rows anyway).
//   - RemoveLines must not be called for row 0 (would run off the top, see MoveLineData);
//     NewBlock ends the game before a piece can sit there.
// TIMING (NTSC, estimate)  CheckLines about 3,500 cycles (20 rows, early out at the first
//   $20 of a row). FlashLines about 200-500 cycles on a toggle frame, about 15 otherwise.
//   RemoveLines about 430 cycles per row moved (a line on row 19 is about 8,000 cycles;
//   4 low lines about 25,000+), so it can span into a second frame; the main loop copes.
//==================================================================

// flash timing, in frames. The mainloop gives FlashLines one call per frame.
// flashDelay: frames between two toggles (hide, show, ...). flashTime: 6 x flashDelay = 60
// frames in total = 3 hide/show cycles; CheckLines loads it into totalFlashDelay.
			.const flashDelay = 10 				// delay in frames.
			.const flashTime = flashDelay * 6 	// how long to flash. 3 times.

//------------------------------------------------------------------
// ResetLinesMade - clear the LINES total (2 bytes). Called by StartPlayMode.
//   Clobbers: A, flags. (Does not clear linesMade; the caller does.)
//------------------------------------------------------------------
ResetLinesMade:
			lda #$00
			sta linesTotal
			sta linesTotal+1
			rts


//------------------------------------------------------------------
// AddLinesTotal - linesTotal += linesMade, in BCD. Called once per flash, before RemoveLines.
//   In:  linesMade (1-4, itself a valid BCD digit)   Out: linesTotal (LSB first)
//   Clobbers: A, flags. Notes: decimal mode is on only between sed and cld, with no
//   calls inside it (the IRQ also does cld first).
//------------------------------------------------------------------
AddLinesTotal:
			sed 					// set decimal mode
			clc 					// clear the carry bit
			lda linesTotal+0  		// get current total lines value
			adc linesMade   		// add the made lines.
			sta linesTotal+0 		// store it.
			lda linesTotal+1 		// and the 2nd byte.
			adc #$00 				// always 0, we can add 4 lines max.
			sta linesTotal+1
			cld 					// clear decimal mode
			rts


//------------------------------------------------------------------
// PrintTotalLinesMade - print linesTotal as 3 digits at LINES_X/LINES_Y
//   Clobbers: A, X, Y, flags.  Notes: PLOT with carry clear SETS the KERNAL cursor
//   (X = row, Y = column); PRINT is CHROUT, which also colours the cell from the KERNAL
//   text colour. Digits are '0'+n = $30+n (PETSCII and screen code agree for 0-9).
//   linesTotal+1 holds only the hundreds digit (low nibble); linesTotal holds tens (high
//   nibble) and ones (low nibble).
//------------------------------------------------------------------
PrintTotalLinesMade:

			clc 					// position cursor
			ldx #LINES_Y
			ldy #LINES_X
			jsr PLOT

			// do 1st byte.
			// only do the first 4 bits of this byte

			lda linesTotal+1
			and #%00001111 			// get rid of leftmost bits
			clc
			adc #$30 				// create a screen code
			jsr PRINT 				// print it

			// do 2nd byte

			lda linesTotal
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



//------------------------------------------------------------------
// CheckLines - find the complete rows in the well
//   In:  the well in screen RAM (the piece that just landed is already printed there)
//   Out: linesMade = number of full rows (0-4); lineRowNumbers[i] = row of the i-th line
//        (ascending); madeLinesData = their chars, 10 per line, back to back;
//        totalFlashDelay = flashTime if linesMade > 0, else untouched.
//   Clobbers: A, X, Y, flags, screenPointer, currentRow.
//   Notes: called by DoLogic when DropBlock returns 2, "before a new block is created".
//          Scans well rows 0 to 19 top to bottom, 10 columns. A row is full if none of its
//          10 cells is $20. X is the buffer index into madeLinesData and keeps running
//          across rows (it is only reset at the start). Stops early after the 4th line
//          (the 4-line cap) without scanning the remaining rows.
//------------------------------------------------------------------

CheckLines:
			lda #$00
			sta linesMade 			// reset the score
			sta currentRow 			// reset the row counter

			// point to the beginning of the first row

			ldx #WELL_X 			// first well cell
			ldy #WELL_Y
			jsr SetScreenPointer 	// set screen memory pointer

			ldx #$00 				// reset memory buffer pointer
readStart:
			ldy #$00				// reset row character counter
!loop:
			lda (screenPointer),y 	// get row character
			cmp #$20 				// is it a space?
			beq nextRow 			// yes, this row is not complete so go to the next
			iny 					// no, so update row character counter
			cpy #10 				// checked all 10 characters in a row?
			bne !loop-				// no, continue this row

			// whole row checked and no space found: we made a line!

			ldy linesMade 			// get index for this made line
			lda currentRow 			// save the row number in ...
			sta lineRowNumbers,y 	// memory, using this index

			// lets save the row screen data into a buffer

			ldy #$00 				// start at begin of line
!loop:
			lda (screenPointer),y 	// get screen data
			sta madeLinesData,x 	// store it in the buffer
			inx 					// update buffer pointer
			iny  					// update row character counter
			cpy #10 				// stored all 10 characters?
			bne !loop- 				// no, keep reading the line

			inc linesMade 			// add line to score
			lda linesMade 			// get amount of lines made so far
			cmp #4 					// have we done 4?
			beq readDone			// yes. all done.
nextRow:
			inc currentRow 			// go to the next row
			lda currentRow 			// what value is it now?
			cmp #20 				// all 20 rows checked?
			beq readDone 			// yes, exit
			jsr DownOneRow 			// no, go one row down. adjust screenPointer.
			jmp readStart 			// do next row
readDone:
			lda linesMade 			// did we make lines?
			beq !skip+ 				// no, then exit

			lda #flashTime 			// yes. so set flash delay ...
			sta totalFlashDelay 	// counter which we check in the mainloop.
!skip:
			rts


//------------------------------------------------------------------
// FlashLines - one frame of the line-clear flash. Called every frame by UpdateLineFlash.
//   In:  totalFlashDelay (frames left), currentFlashDelay (frames to the next toggle),
//        lineFlashFlag (0 = lines shown, 1 = hidden), linesMade, lineRowNumbers, madeLinesData
//   Out: totalFlashDelay-1; every flashDelay-th call also toggles the rows on screen
//   Clobbers: A, X, Y, flags, screenPointer, currentLineIndex.
//   Notes: the caller treats totalFlashDelay = 0 as "flash finished". The sixth toggle
//          lands exactly on that frame and leaves the rows shown (flag back to 0), and
//          currentFlashDelay is reloaded with flashDelay at every toggle, so the next
//          flash starts clean. Hide writes $20 over the 10 cells; show restores them from
//          madeLinesData (X, the buffer index, is parked on the stack while
//          SetScreenPointer, which needs X for the column, runs).
//------------------------------------------------------------------

FlashLines:
			dec totalFlashDelay		// update total flash time counter.

			dec currentFlashDelay 	// update flash delay counter
			beq !skip+				// ready to update?
			rts 					// no
!skip:
			lda #flashDelay			// restore the flash delay counter ...
			sta currentFlashDelay   // ... to its default value

			lda #$00				// reset the line/row count
			sta currentLineIndex 	// this is the index of the line we're currently handling

			lda lineFlashFlag 		// get line display flag
			eor #%00000001 			// toggle bit 0
			sta lineFlashFlag 		// store flag

			// start modifying screen data to show the lines flashing

			ldx #$00 				// reset screen buffer memory pointer
updateLine:
			txa 					// save mem buffer index to
			pha 					// the stack

			ldy currentLineIndex 	// get the index if the line we are going to show/hide
			lda lineRowNumbers,y 	// get row number of made line
			clc
			adc #WELL_Y 			// well row -> screen row
			tay 					// set y register
			ldx #WELL_X 			// set x position
			jsr SetScreenPointer 	// set screenpointer to this position

			pla 					// retrieve mem buffer index from
			tax 					// the stack

			ldy #$00 				// reset line character counter

			lda lineFlashFlag 		// show or hide the lines?
			bne hide 				// branch to hide

show:
			lda madeLinesData,x 	// get screen data from memory
			sta (screenPointer),y 	// store on screen
			inx 					// update screen data pointer
			iny 					// update character counter
			cpy #10 				// 10 chars done?
			bne show 				// no, keep printing
			jmp gotoNextLine 		// line is complete. continue to next line
hide:
			lda #$20 				// load a space
			sta (screenPointer),y 	// store on screen
			iny 					// update character counter
			cpy #10 				// 10 chars done?
			bne hide 				// not yet.

			// line is complete. continue to next line

gotoNextLine:
			inc currentLineIndex 		// update counter
			lda currentLineIndex 		// how many lines did we do?
			cmp linesMade 				// same as total made?
			beq exitFlashLines			// yes. all done!
			jmp updateLine 		 		// start next line

exitFlashLines:
			rts


//------------------------------------------------------------------
// RemoveLines - delete all made rows from the well, one line at a time, ascending
//   In:  linesMade, lineRowNumbers (ascending)   Out: well closed up, empty rows at the top
//   Clobbers: A, X, Y, flags, screenPointer(2), currentLineIndex.
//   Notes: for each made row R it copies row R-1 into R, R-2 into R-1, ... row 0 into row 1,
//          then clears row 0 (MoveLineData). Going top-down is what keeps the remaining
//          row numbers valid: the rows below R do not move.
//------------------------------------------------------------------
RemoveLines:
			lda #$00 				// reset the index to the line
			sta currentLineIndex 	// we are modifying

			// get the row number of the line we need to remove
setPointers:
			ldx currentLineIndex	// get index of current line
			lda lineRowNumbers,x 	// get the row number of current line
			tay 					// put in .Y register
			jsr SetLinePointers 	// set screen memory pointers. assumes .Y has been set
			jsr MoveLineData 		// move the data. empty row is added at the top.

			// do the next line

			inc currentLineIndex 		// update the line index
			lda currentLineIndex 		// how many have we done?
			cmp linesMade  				// done all the made lines?
			bne setPointers 			// no. continue
			rts


//------------------------------------------------------------------
// SetLinePointers - point the two screen pointers at a row and the row above it
//   In:  Y = well row R (1-19)   Out: screenPointer2 = (WELL_X, screen row of R-1),
//        screenPointer = (WELL_X, screen row of R)
//   Clobbers: A, X (set to WELL_X), Y, flags.
//------------------------------------------------------------------

SetLinePointers:
			ldx #WELL_X 				// set horizontal position

			// first, set pointer2 to one row above the
			// the row number in .Y
			tya 						// well row R ...
			clc
			adc #WELL_Y-1 				// ... as the screen row above it
			tay
			jsr SetScreenPointer 		// set screen pointer
			lda screenPointer
			sta screenPointer2 			// copy values to pointer2
			lda screenPointer+1
			sta screenPointer2+1
			jsr DownOneRow 				// set pointer1 to the row below
			rts


//------------------------------------------------------------------
// MoveLineData - shift the rows above made line currentLineIndex down by one, clear row 0
//   In:  currentLineIndex, lineRowNumbers, pointers set by SetLinePointers for that row
//   Clobbers: A, X, Y, flags, screenPointer(2).
//   Notes: X is the row being filled: copy 10 chars from the row above, dex, and stop when
//          X hits 0 (row 0 is the source of the last copy, never a destination). The row
//          number is parked on the stack because SetLinePointers clobbers X. Row 0 is
//          finally filled with spaces. R = 0 would make the first dex wrap: never called so.
//------------------------------------------------------------------

MoveLineData:
			// get value of starting row

			ldy currentLineIndex 		// get index of line we're moving data into
			lda lineRowNumbers,y 		// and then get the start row number
			tax 						// move row value to .X

			// move the data
			// until top of screen has been reached.
!startLoop:
			ldy #0 						// reset line character counter
!loop:
			lda (screenPointer2),y 		// get data from row above made line
			sta (screenPointer),y 		// store it in the made line
			iny
			cpy #10
			bne !loop- 					// all 10 done? no, then go back

			// go up one row

			dex 						// update row number to the one above
			beq !skip+ 					// we don't need to do row 0
			txa 						// move the row number ...
			tay 						// to .Y

			pha 						// save row number as next call uses .X

			jsr SetLinePointers 		// update pointers

			pla 						// get row number back
			tax 						// and move to .X

			jmp !startLoop- 			// do the next row
!skip:
			// done moving data, clear the top row

			ldx #WELL_X
			ldy #WELL_Y
			jsr SetScreenPointer 		// point to the top row

			ldy #0 							// reset char counter
			lda #$20 					// load a space
!loop:
			sta (screenPointer),y 		// store on screen
			iny 						// update char counter
			cpy #10
			bne !loop- 					// all done? no continue
!exit:
			rts



// ---------------------------------------------------------
// variables (all RAM, initial values are at assembly time)

rowsToCheck:
			.byte 0 				// UNUSED: no code reads or writes this (CheckLines counts rows in currentRow up to 20)

linesMade:
			.byte 0 				// amount of lines made after dropping a block

linesTotal:
			.byte 0,0 				// total of lines made in this game so far, 2-byte BCD, LSB first (see PrintTotalLinesMade)

currentRow:
			.byte 0 				// we're currently at this row

currentLineIndex:
			.byte 0 				// index to the line we're currenly showing or hinding.

currentFlashDelay:
			.byte flashDelay 		// frames left until the next hide/show toggle; reloaded with flashDelay at each toggle

lineFlashFlag:
			.byte 0 				// 0 = lines are shown, 1 = lines are hidden; toggled by FlashLines

totalFlashDelay: 					// frames of flashing left; CheckLines loads flashTime (60), 0 = done. we flash 3 times.
			.byte 0

lineRowNumbers:
			.fill 4,0 				// row numbers (0-19) of made lines, ascending. 4 bytes = the 4-line cap.

madeLinesData:
			.fill 40,0 				// memory reservation to save line data. max 4 lines of 10 chars wide, in lineRowNumbers order
