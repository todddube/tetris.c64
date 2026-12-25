

//==================================================================
// BLOCKS.ASM - tetromino data, print/erase/collision, move, rotate, drop
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Everything that moves the falling piece lives here. The screen IS the
// playfield: there is no board array. A piece is drawn by writing its tile
// chars into screen RAM ($0400 + row*40 + col) and erased by writing $20
// (SP) back. Collision is "is the screen cell under a piece cell != $20",
// so walls (cols 11 and 22), the floor (row 20) and locked cells all count
// as "occupied" without any extra bookkeeping. lines.asm works the same way.
//
// Imported by: main.asm (not assemblable on its own)
// Depends on: tiles.asm (SP, T0..T6; must be imported BEFORE this file because
//             KickAssembler consts must be defined before use), random.asm
//             (GetRandom), scores.asm (AddScore, PrintScore, addition).
//             blocks.asm itself defines screenPointer/screenPointer2, so it
//             must come before multicolor/screens/lines.
// Called from: play.asm (NewBlock, DropBlock, BlockLeft/Right/Down/RotateCW/CCW),
//              lines.asm, screens.asm and multicolor.asm (SetScreenPointer,
//              DownOneRow)                               Mode(s): MODE_PLAY
//
// PIECE ENCODING
//   7 pieces, id 0-6 in the order L, T, J, S, Z, I, O. Each piece has 1, 2
//   or 4 rotation frames, 19 frames in all (4+4+4+2+2+2+1). A frame is 16
//   bytes = a 4x4 grid, row by row (row 0 first), each cell SP ($20) for
//   empty or the piece's tile char: T0..T6 = TILE0+id = chars 232-238
//   (multicolor tiles, see tiles.asm / multicolor.asm). Because the char on
//   screen says which piece a cell belongs to, the colour of a locked cell
//   is recovered from the char alone (colourTable[char] -> colour RAM).
//   Frame numbers run 0-18 across all pieces; blockFrameStart/End[id] give
//   the first and last frame of piece id: 0-3, 4-7, 8-11, 12-13, 14-15,
//   16-17, 18. frameArrayLo/Hi[frame] point at the 16 bytes of that frame.
//   Rotation just steps currentFrame inside firstFrame..lastFrame (wrapping).
//   A frame's 4x4 box may overhang a wall as long as the overhanging cells
//   are SP, because SP cells are neither printed nor checked.
//
// ROUTINES
//   SetScreenPointer  screenPointer = $0400 + Y*40 + X  (in: X col, Y row)
//   DownOneRow        screenPointer += 40
//   UpOneRow          screenPointer -= 40   (currently unused)
//   PrintBlock        draw current piece at blockX/Y (only non-SP cells)
//   CheckBlockSpace   does the piece fit?  Z=1 / A=0 fits, Z=0 / A=1 blocked
//   EraseBlock        remove the piece (writes SP over its non-SP cells)
//   SelectBlock       A = piece id -> currentBlockID, currentFrame, first/lastFrame
//   AnimateBlock      A=0 next frame (CW), A=1 previous frame (CCW), wrapping
//   DropBlock         gravity tick; A = 0 nothing, 1 fell a row, 2 landed
//   NewBlock          promote nextBlockID to the player piece, draw a new
//                     preview; A = 0 fits, 1 does not (game over)
//   BlockLeft/Right/Down, BlockRotateCW/CCW   player actions (erase, try, revert, print)
//
// DATA / STATE   blockXposition/blockYposition (screen col/row of the 4x4
//   box's top-left cell; the player piece spawns at SPAWN_X, SPAWN_Y),
//   currentBlockID, nextBlockID (0-6), currentFrame, firstFrame, lastFrame
//   (0-18), fallDelay (frames per row for this level), fallDelayTimer
//   (counts down to the next drop).
// MEMORY / ZERO PAGE
//   Screen RAM $0400-$07e7 (well = WELL_X.., WELL_Y.. 10x20, see tiles.asm; the
//   next-piece preview at PREVIEW_X/PREVIEW_Y). Zero page $fb/$fc = screenPointer and $fd/$fe =
//   screenPointer2 (lines.asm MoveLineData and multicolor.asm use the
//   second one). The SID player also uses $fb-$fe, so irq1 in sound.asm saves
//   and restores them around music.play; do not add other users of $fb-$fe.
// INVARIANTS
//   - $20 = empty, anything else = occupied. The well must never hold a
//     stray non-$20 char.
//   - EraseBlock must run before the position or frame changes, and before
//     CheckBlockSpace, or the piece would collide with its own old cells.
//   - Print/Check/Erase patch their own lda operand (self-modifying code),
//     so they are not re-entrant and must run from RAM (they do: $5000+).
//   - Callers rely on the Z flag set by the last lda in CheckBlockSpace.
// TIMING (NTSC, estimate)  PrintBlock/EraseBlock/CheckBlockSpace about 600-
//   800 cycles each (16 cells at ~30 cycles + three DownOneRow + one
//   SetScreenPointer, which costs ~12 cycles per row of Y). A player action
//   is erase + check + print, so about 2000 cycles: well inside a frame.
//==================================================================

// zero page pointers into screen RAM (see the header: $fb-$fe are shared with the SID player,
// irq1 saves/restores them). screenPointer = $fb/$fc is the "current cell" pointer used with
// (screenPointer),y; screenPointer2 = $fd/$fe is the second pointer (line moves, colour RAM copy).
.const screenPointer = $fb		// zero page pointer to a screen memory position
.const screenPointer2 = $fd 	// 2nd pointer to move data


//------------------------------------------------------------------
// SetScreenPointer - screenPointer = $0400 + Y*40 + X
//   In:  X = column (0-39), Y = row (0-24)   Out: screenPointer ($fb/$fc) set
//   Clobbers: A, Y (ends 0, or not touched when Y was 0), flags. X is preserved.
//   Notes: multiplies by repeated addition (40 per row, ~12 cycles per row of Y);
//          the carry out of each add bumps the high byte. Screen base $0400 is hard coded.
//          Used by every file that addresses the well.
//------------------------------------------------------------------
SetScreenPointer:
			stx screenPointer		// set low byte. use x immediately...

			lda #4
			sta screenPointer+1 	// set hi byte

			cpy #0					// at top of the screen?
			beq !exit+				// then no change is needed
			txa 					// get the current low byte of screen pointer
!loop:
			clc
			adc #40					// add a row (screen is 40 chars wide)
			bcc !skip+ 				// no page boundery passed? then skip next instruction
			inc screenPointer+1 	// page boundery passed, increment screen memory hi byte
!skip:
			dey						// decrement the y count
			bne !loop-				// do next row if more needed
			sta screenPointer		// store the screen memory low byte
!exit:
			rts


//------------------------------------------------------------------
// DownOneRow - screenPointer += 40 (one screen row down)
//   In/Out: screenPointer ($fb/$fc)   Clobbers: A, flags
//------------------------------------------------------------------
DownOneRow:
			lda screenPointer 		// add 40 to the screen memory pointer
			clc
			adc #40
			bcc !skip+ 				// skip next instruction if page boundery was not passed
			inc screenPointer+1 	// inc hi byte of the screen address
!skip:
			sta screenPointer 		// store new lo byte
			rts


//------------------------------------------------------------------
// UpOneRow - screenPointer -= 40 (one screen row up). Currently unused by any file.
//   In/Out: screenPointer ($fb/$fc)   Clobbers: A, flags
//------------------------------------------------------------------
UpOneRow:
			lda screenPointer 		// dec 40 from the screen memory pointer
			sec
			sbc #40
			bcs !skip+ 				// skip next instruction if page boundery was not passed
			dec screenPointer+1 	// dec hi byte of the screen address
!skip:
			sta screenPointer 		// store new lo byte
			rts


//------------------------------------------------------------------
// PrintBlock - draw the current piece into screen RAM at (blockXposition, blockYposition)
//   In:  blockXposition/blockYposition, currentFrame (set by SelectBlock/AnimateBlock)
//   Out: -   Clobbers: A, X, Y, flags, screenPointer
//   Notes: SELF-MODIFYING: the operand of "lda $1010,x" at printLoop (printLoop+1 lo,
//          printLoop+2 hi) is patched with the frame's address from frameArrayLo/Hi, so
//          $1010 is only a placeholder. X walks the 16 frame bytes, Y the column 0-3;
//          after 4 columns DownOneRow moves to the next row. SP cells are skipped, so the
//          4x4 box never overwrites walls or locked cells that it overlaps. The rts in
//          the middle of the loop is the exit after the 16th cell.
//------------------------------------------------------------------

PrintBlock:
			ldx blockXposition 		// print to the correct place on screen
			ldy blockYposition
			jsr SetScreenPointer

			// get pointer to the start of block data

			ldx currentFrame 		// this has been set by calling SelectBlock or AnimateBlock

			lda frameArrayLo,x 		// get the lo byte
			sta printLoop+1			// store in lda instruction
			lda frameArrayHi,x 		// same for hi byte
			sta printLoop+2 		// and store

			// print the block

			ldx #$00 				// reset the block data counter
			ldy #$00 				// reset the print counter
printLoop:
			lda $1010,x 		   	// get block data. the adress is modified at the start of this subroutine
			cmp #$20 				// is it a space?
		    beq !skip+ 				// then skip printing it
			sta (screenPointer),y    // put it on the screen
!skip:
			inx 					// inc the block data pointer
			cpx #16 				// done 16 characters? (4x4)
			bne !skip+ 				// continue printing if not
			rts
!skip:
			iny						// inc the print counter
			cpy #$04 				// each block is 4 characters wide, done for this row?
			bne printLoop 			// continue this row

			jsr DownOneRow 			// go down one row

			ldy #$00 				// reset the counter for a new row
			jmp printLoop 			// do the next row


//------------------------------------------------------------------
// CheckBlockSpace - test whether the current piece fits at its current position/frame
//   In:  blockXposition/blockYposition, currentFrame
//   Out: A = 0 and Z=1: fits.  A = 1 and Z=0: blocked (some non-SP piece cell lies on a
//        screen cell that is not $20: wall, floor or locked block).
//   Clobbers: X, Y, screenPointer. Nothing is drawn.
//   Notes: SELF-MODIFYING like PrintBlock: the lda operand at spaceLoop+1/+2 is patched.
//          The Z-FLAG RETURN CONVENTION: the final instruction before each rts is
//          "lda #imm", so callers branch straight after the jsr with beq (fits) or bne
//          (blocked) and need no cmp. Always call it with the piece erased (EraseBlock),
//          otherwise the piece collides with itself.
//------------------------------------------------------------------

CheckBlockSpace:
			ldx blockXposition
			ldy blockYposition
			jsr SetScreenPointer

			// first, get pointer to the start of block data

			ldx currentFrame
			lda frameArrayLo,x 		// get the lo byte
			sta spaceLoop+1			// store in lda instruction
			lda frameArrayHi,x 		// same for hi byte
			sta spaceLoop+2 		// and store

			// check the space

			ldx #$00 				// reset the block data counter
			ldy #$00 				// reset the print counter
spaceLoop:
			lda $1010,x 		   	// get block data.
			cmp #$20 				// is it a space?
		    beq !skip+ 				// then skip the check it

		    // check the position where data must be printed

			lda (screenPointer),y    // load the data on this position
			cmp #$20 				// is it a space?
			beq !skip+ 				// yes. no problem. continue check

			lda #$01 				// no space for block. set flag
			rts
!skip:
			inx 					// inc the block data pointer
			cpx #16 				// done 16 characters? (4x4)
			bne !skip+ 				// continue printing if not
			lda #$00 				// all locations checked. done. clear flag
			rts
!skip:
			iny
			cpy #$04
			bne spaceLoop
			jsr DownOneRow
			ldy #$00
			jmp spaceLoop


//------------------------------------------------------------------
// EraseBlock - remove the current piece from the screen (same walk as PrintBlock)
//   In:  blockXposition/blockYposition, currentFrame   Out: -
//   Clobbers: A, X, Y, flags, screenPointer
//   Notes: SELF-MODIFYING: the operand at eraseLoop+1/+2 is patched. Only the piece's own
//          non-SP cells are overwritten with $20, so locked cells under empty parts of the
//          4x4 box survive. Also used to wipe the next-piece preview in NewBlock.
//------------------------------------------------------------------
EraseBlock:
			ldx blockXposition
			ldy blockYposition
			jsr SetScreenPointer

			// first, get pointer to the start of block data

			ldx currentFrame 		// this has been set by calling SelectBlock or AnimateBlock

			lda frameArrayLo,x 		// get the lo byte
			sta eraseLoop+1			// store in lda instruction
			lda frameArrayHi,x 		// same for hi byte
			sta eraseLoop+2 		// and store

			// erase the block

			ldx #$00 				// reset the block data counter
			ldy #$00 				// reset the columns counter
eraseLoop:
			lda $1010,x 		   	// get block data. the adress is modified at the start of this subroutine
			cmp #$20 				// is it a space?
		    beq !skip+ 				// then skip erasing it.
		    lda #$20 				// use a space
			sta (screenPointer),y    // and erase this block character.
!skip:
			inx 					// inc the block data pointer
			cpx #16 				// done 16 characters? (4x4)
			bne !skip+ 				// continue printing if not
			rts 					// done!
!skip:
			iny						// inc the columns counter
			cpy #$04 				// each block is 4 columns wide, done for this row?
			bne eraseLoop 			// continue this row

			jsr DownOneRow 			// go down one row

			ldy #$00 				// reset the counter for a new row
			jmp eraseLoop 			// do the next row


//------------------------------------------------------------------
// SelectBlock - make piece A the current one
//   In:  A = piece id 0-6 (0 L, 1 T, 2 J, 3 S, 4 Z, 5 I, 6 O)
//   Out: currentBlockID, currentFrame = firstFrame = blockFrameStart[id], lastFrame = blockFrameEnd[id]
//   Clobbers: X, flags (A is changed). Does not draw anything.
//------------------------------------------------------------------
SelectBlock:
			sta currentBlockID 		// store the block id
			tax
			lda blockFrameStart,x 	// get begin frame number for this block
			sta currentFrame 		// and store it for display
			sta firstFrame 			// and for AnimateBlock routine
			lda blockFrameEnd,x 	// get last frame number for this block
			sta lastFrame 			// and store it for AnimateBlock routine
			rts


//------------------------------------------------------------------
// AnimateBlock - step the rotation frame, wrapping inside firstFrame..lastFrame
//   In:  A = 0 forward (clockwise by the author's naming: frame+1)
//            1 backward (counter clockwise: frame-1)     SelectBlock must have run first.
//   Out: currentFrame   Clobbers: A, flags
//   Notes: it only changes the frame number; the caller redraws. A one-frame piece (O)
//          wraps onto itself, so rotating it is a harmless no-op. Because the two directions
//          are exact inverses, calling it with the other value REVERTS a rotation.
//------------------------------------------------------------------

AnimateBlock:
			cmp #1 					// see if we need to move the animation
			beq doBackward	 		// forward or backward
doForward:
			lda currentFrame 		// get the current frame number
			cmp lastFrame 			// already done the last frame?
			beq !skip+ 				// yes. go set to first frame
			inc currentFrame 		// no. go one frame forward
			rts 					// done!
!skip:
			lda firstFrame 			// reset the frame
			sta currentFrame 		// to the first frame
			rts 					// done!
doBackward:
			lda currentFrame 		// get the current frame.
			cmp firstFrame 			// already at the first frame?
			beq !skip+ 				// then reset to last frame
			dec currentFrame 		// no. go back one frame
			rts 					// done!
!skip:
			lda lastFrame 			// reset the animation to
			sta currentFrame 		// the last frame.
			rts 					// done!


//------------------------------------------------------------------
// DropBlock - gravity: count down fallDelayTimer and drop the piece one row when it hits 0
//   In:  fallDelay (reload value), fallDelayTimer   Out: A = 0 nothing happened (timer still running)
//        A = 1 the piece fell one row,  A = 2 it could not fall: it has landed, the caller
//        must run CheckLines and then NewBlock.   Clobbers: X, Y, flags, screenPointer. blockYposition
//        ends one row lower on A=1 and unchanged on A=2
//   Notes: erase, blockY+1, check, then print at the new row (A=1) or step back and print
//          where it was (A=2). BlockDown sets fallDelayTimer=1 on a blocked soft drop so the
//          very next call lands the piece without waiting out the delay.
//------------------------------------------------------------------
DropBlock:
			dec fallDelayTimer 	// update the delay timer
			beq !skip+ 			// drop the block if 0 is reached
			lda #$00 			// return 0 = nothing happened
			rts
!skip:
			lda fallDelay 		// reset the block fall delay
			sta fallDelayTimer

			// drop the block

			jsr EraseBlock 		// erase from screen
			inc blockYposition 	// move 1 row down
			jsr CheckBlockSpace // will it fit?
			bne !skip+ 			// A is set to 1, so no.
			jsr PrintBlock 		// yes. print it
			lda #$01 			// status is block fell
			rts
!skip:
			dec blockYposition 	// no. move back.
			jsr PrintBlock 		// print it
			lda #$02 			// new block needed
			rts


//------------------------------------------------------------------
// NewBlock - turn the queued piece into the player piece and queue/draw the next one
//   In:  nextBlockID = the piece already shown in the preview box (PREVIEW_X/Y)
//   Out: A = 0 the new piece fits at SPAWN_X/SPAWN_Y and is drawn;
//        A = 1 it does not fit (stack reached the top: game over). It is still drawn.
//   Clobbers: A, X, Y, flags, screenPointer, current* and block position variables
//   Notes: order matters: the old preview is erased using the OLD nextBlockID's frames
//          (SelectBlock+EraseBlock at PREVIEW_X/Y), then GetRandom picks the new nextBlockID and
//          the new preview is drawn; only then is the saved id (kept on the stack) made the
//          player piece. fallDelayTimer is reloaded so the new piece gets a full delay.
//   Callers: StartPlayMode, DoLogic, UpdateLineFlash (all test the result with beq/bne).
//------------------------------------------------------------------
NewBlock:
	// reset the block fall delay
	lda fallDelay
	sta fallDelayTimer

	// nextBlockID was printed as the next block.
	// set location to remove from screen

	ldx #PREVIEW_X 			// erase block from the preview box
	ldy #PREVIEW_Y
	stx blockXposition 		// save the position
	sty blockYposition
	jsr SetScreenPointer

	// select and save the ID
	// because we will create the block later on
	lda nextBlockID
	pha

	jsr SelectBlock 		// select it
	jsr EraseBlock 			// remove it

	// get the id of the NEW block
	// and print it on the bottomright of the screen
	jsr GetRandom
	sta nextBlockID 		// save next block id
	// (this call is redundant: X/Y are garbage after GetRandom and PrintBlock sets the
	// pointer itself from blockXposition/blockYposition. Harmless, kept as is.)
	jsr SetScreenPointer 	// restore screenpointer to the preview box
							// as set previously
	lda nextBlockID
	jsr SelectBlock
	jsr PrintBlock 			// print it.

	// done.
	// create the new player block
	ldx #SPAWN_X 			// put new block at the top of the well
	ldy #SPAWN_Y
	stx blockXposition 		// save the position
	sty blockYposition
	jsr SetScreenPointer

	pla 					// restore the player block id
	sta currentBlockID 		// put in current id address
	jsr SelectBlock 		// select it

	jsr CheckBlockSpace 	// will it fit?
	bne !skip+ 				// A is set to 1, so no
	jsr PrintBlock 			// print it.
	lda #$00 				// notify all is well.
	rts
!skip:
	jsr PrintBlock 			// print it
	lda #$01 				// notify that it doesnt fit!!!
	rts


// ---------------------------------------------------------------------------------------------
// PLAYER ACTIONS. All five share one pattern ("try it and revert"):
//   1. EraseBlock       (so the piece does not collide with itself)
//   2. change position or frame (blockX/Y, or AnimateBlock)
//   3. CheckBlockSpace  (Z=1 fits)
//   4. if it does not fit, undo step 2 (opposite move, or AnimateBlock the other way)
//   5. PrintBlock       (draws the new or the restored state)
// So a refused move or rotation leaves the piece exactly where it was. In: nothing.
// Out: nothing (BlockDown has two exits). Clobbers: A, X, Y, flags, screenPointer.
// There is no wall kick: a rotation that does not fit simply fails.
// ---------------------------------------------------------------------------------------------

// BlockLeft - move the piece one column left if it fits

BlockLeft:
	jsr EraseBlock 			// remove block on this position
	dec blockXposition 		// alter block position
	jsr CheckBlockSpace 	// will it fit?
	beq !skip+ 				// yes. print it
	inc blockXposition 		// no. move it back
!skip:
	jsr PrintBlock
	rts

// BlockRight - move the piece one column right if it fits
BlockRight:
	jsr EraseBlock
	inc blockXposition
	jsr CheckBlockSpace
	beq !skip+
	dec blockXposition
!skip:
	jsr PrintBlock
	rts


// BlockDown - player soft drop: one row down if it fits.
//   fits:      piece moves, and 1 point is added to the score (AddScore with addition = +1,
//              BCD, most significant byte first) and PrintScore refreshes it.
//   blocked:   piece stays; fallDelayTimer = 1 so the next DropBlock call lands it at once.
BlockDown:
	jsr EraseBlock
	inc blockYposition
	jsr CheckBlockSpace
	beq !skip+

	// block doesn't fit
	dec blockYposition
	jsr PrintBlock

	lda #1 					// we made block drop
	sta fallDelayTimer 		// so create new one without delay
	rts
!skip:
	jsr PrintBlock

	// moving the block down gives points
	lda #1
	sta addition+2
	lda #0
	sta addition+1
	sta addition
	jsr AddScore
	jsr PrintScore
	rts

// BlockRotateCCW - rotate counter clockwise (frame-1); if it does not fit, rotate back (frame+1)
BlockRotateCCW:
	jsr EraseBlock 			// remove block on this position
	lda #$01 				// yes. 1 means counter clock wise
	jsr AnimateBlock 		// rotate it
	jsr CheckBlockSpace 	// will it fit?
	beq !skip+ 				// yes, print it
	lda #$00 				// no
	jsr AnimateBlock 		// turn it back
!skip:
	jsr PrintBlock
	rts

// BlockRotateCW - rotate clockwise (frame+1); if it does not fit, rotate back (frame-1)
BlockRotateCW:
	jsr EraseBlock
	lda #$00
	jsr AnimateBlock
	jsr CheckBlockSpace
	beq !skip+
	lda #$01
	jsr AnimateBlock
!skip:
	jsr PrintBlock
	rts

// ---------------------------------------------------------------------------------------------

// registers to store information in
// (all one byte; screen coordinates are of the 4x4 box's top-left cell, which may itself be an
//  empty cell. currentFrame/firstFrame/lastFrame are frame numbers 0-18, ids are 0-6.)

blockXposition:
	.byte 0 				// current player block x position
blockYposition:
	.byte 0 				// current player block y position
currentBlockID:
	.byte 0 				// current block ID
nextBlockID:
	.byte 0 				// this is the next block to fall

currentFrame:
	.byte 0  				// frame of current block
firstFrame:
	.byte 0					// first animation frame for current block
lastFrame:
	.byte 0					// last animation frame for current block

fallDelay:
	.byte 0 				// delay between block drops for this level
fallDelayTimer:
	.byte 0 				// current timer for delay


// ---------------------------------------------------------------------------------------------

// arrays of block start and end animation frames, indexed by piece id 0-6 (L,T,J,S,Z,I,O).
// example: block 0 animation starts at frame 0 and ends at frame 3. Start/end = 0-3, 4-7,
// 8-11, 12-13, 14-15, 16-17, 18-18: 4,4,4,2,2,2,1 frames = 19 frames.

//                0 1  2  3  4  5  6
blockFrameStart:
	.byte 0,4, 8,12,14,16,18

blockFrameEnd:
	.byte 3,7,11,13,15,17,18

// these lo and hi byte pointers refer to the block data adress values
// (indexed by frame number 0-18, as copied into the patched lda operand by Print/Check/Erase)

frameArrayLo:
	.byte <frame00, <frame01, <frame02, <frame03 		// block 0
	.byte <frame04, <frame05, <frame06, <frame07 		// block 1
	.byte <frame08, <frame09, <frame10, <frame11 		// block 2
	.byte <frame12, <frame13					 		// block 3
	.byte <frame14, <frame15					 		// block 4
	.byte <frame16, <frame17					 		// block 5
	.byte <frame18								 		// block 6

frameArrayHi:
	.byte >frame00, >frame01, >frame02, >frame03 		// block 0
	.byte >frame04, >frame05, >frame06, >frame07 		// block 1
	.byte >frame08, >frame09, >frame10, >frame11 		// block 2
	.byte >frame12, >frame13					 		// block 3
	.byte >frame14, >frame15					 		// block 4
	.byte >frame16, >frame17					 		// block 5
	.byte >frame18								 		// block 6

// block frames. each cell is SP (empty) or the tile of the piece (TILE0+id),
// so the character on screen says which colour the cell has (see ColourWell in multicolor.asm).
// 19 frames x 16 bytes, 4 rows of 4 cells, row 0 at the top. The first frame of a piece is
// its spawn orientation.

// block0 = L (T0), 4 frame(s)
frame00:
	.byte SP,T0,T0,SP
	.byte SP,SP,T0,SP
	.byte SP,SP,T0,SP
	.byte SP,SP,SP,SP
frame01:
	.byte SP,SP,SP,T0
	.byte SP,T0,T0,T0
	.byte SP,SP,SP,SP
	.byte SP,SP,SP,SP
frame02:
	.byte SP,T0,SP,SP
	.byte SP,T0,SP,SP
	.byte SP,T0,T0,SP
	.byte SP,SP,SP,SP
frame03:
	.byte SP,SP,SP,SP
	.byte SP,T0,T0,T0
	.byte SP,T0,SP,SP
	.byte SP,SP,SP,SP

// block1 = T (T1), 4 frame(s)
frame04:
	.byte SP,SP,T1,SP
	.byte SP,T1,T1,SP
	.byte SP,SP,T1,SP
	.byte SP,SP,SP,SP
frame05:
	.byte SP,SP,T1,SP
	.byte SP,T1,T1,T1
	.byte SP,SP,SP,SP
	.byte SP,SP,SP,SP
frame06:
	.byte SP,SP,T1,SP
	.byte SP,SP,T1,T1
	.byte SP,SP,T1,SP
	.byte SP,SP,SP,SP
frame07:
	.byte SP,SP,SP,SP
	.byte SP,T1,T1,T1
	.byte SP,SP,T1,SP
	.byte SP,SP,SP,SP

// block2 = J (T2), 4 frame(s)
frame08:
	.byte SP,T2,T2,SP
	.byte SP,T2,SP,SP
	.byte SP,T2,SP,SP
	.byte SP,SP,SP,SP
frame09:
	.byte SP,SP,SP,SP
	.byte T2,T2,T2,SP
	.byte SP,SP,T2,SP
	.byte SP,SP,SP,SP
frame10:
	.byte SP,T2,SP,SP
	.byte SP,T2,SP,SP
	.byte T2,T2,SP,SP
	.byte SP,SP,SP,SP
frame11:
	.byte T2,SP,SP,SP
	.byte T2,T2,T2,SP
	.byte SP,SP,SP,SP
	.byte SP,SP,SP,SP

// block3 = S (T3), 2 frame(s)
frame12:
	.byte SP,T3,SP,SP
	.byte SP,T3,T3,SP
	.byte SP,SP,T3,SP
	.byte SP,SP,SP,SP
frame13:
	.byte SP,T3,T3,SP
	.byte T3,T3,SP,SP
	.byte SP,SP,SP,SP
	.byte SP,SP,SP,SP

// block4 = Z (T4), 2 frame(s)
frame14:
	.byte SP,SP,T4,SP
	.byte SP,T4,T4,SP
	.byte SP,T4,SP,SP
	.byte SP,SP,SP,SP
frame15:
	.byte T4,T4,SP,SP
	.byte SP,T4,T4,SP
	.byte SP,SP,SP,SP
	.byte SP,SP,SP,SP

// block5 = I (T5), 2 frame(s): vertical, horizontal
frame16:
	.byte SP,T5,SP,SP
	.byte SP,T5,SP,SP
	.byte SP,T5,SP,SP
	.byte SP,T5,SP,SP
frame17:
	.byte SP,SP,SP,SP
	.byte T5,T5,T5,T5
	.byte SP,SP,SP,SP
	.byte SP,SP,SP,SP

// block6 = O (T6), 1 frame(s): the square never changes
frame18:
	.byte SP,SP,SP,SP
	.byte SP,T6,T6,SP
	.byte SP,T6,T6,SP
	.byte SP,SP,SP,SP
