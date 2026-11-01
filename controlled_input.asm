//==================================================================
// controlled_input.asm - line editor for the high-score name (GETIN + on-screen cursor)
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// CONTROLLED_INPUT is polled once per frame by UpdateEnterNameMode. Each call fetches
// at most one character from the KERNAL keyboard queue (GETIN, PETSCII), edits
// input_buffer, and echoes it on screen with the KERNAL CHROUT (PRINT). It does NOT
// use inputResult / the matrix codes of input.asm; the keyboard is the only device.
// The cursor is a reverse-video underscore drawn by PRINT_CURSOR at the print position.
//
// Imported by: main.asm (not assemblable on its own)   Depends on: kernal.asm (GETIN, PRINT)
// Called from: entername.asm UpdateEnterNameMode        Mode(s): MODE_ENTERNAME
//
// ROUTINES
//   CONTROLLED_INPUT  one keystroke of editing (in: screen cursor already at the first
//                     name column  out: A, Z flag, see below  clobbers: A, X, Y)
//   PRINT_CURSOR      draws the cursor at the print position, leaves the print position
//                     on it (in: -  out: -  clobbers: A)
//
// Z-FLAG / RETURN CONVENTION (the caller does `jsr CONTROLLED_INPUT / beq notDone`)
//   The caller tests the Z FLAG, not A. The flag is whatever the last instruction before
//   the rts left behind:
//   Z set    not done: keep calling, once per frame. This includes every exit through the
//            shared `!exit` label: each of those branches is a `beq` taken with Z = 1
//            (empty queue, filtered key, DEL on an empty buffer, buffer full), so the
//            flag is still set at the rts even though A may hold a key code.
//   Z clear  done: only input_done, which returns A = 1 (RETURN with a non-empty name).
//   Do not add an instruction between a `beq !exit+` and its rts target, and do not
//   `lda #0` on the done path: either would change what the caller sees.
//
// DATA / STATE
//   input_len      characters typed so far, 0..MAX_INPUT_CHARS (7)
//   input_buffer   MAX_INPUT_CHARS bytes, PETSCII uppercase / digits / space. Filled with
//                  dots ($2e) by StartEnterNameMode before the first call: unused
//                  and deleted positions stay '.', so the buffer is always exactly
//                  7 printable bytes and can be copied into the hi-score table as is.
//   input_filter   GETIN codes ignored outright (cursor keys, HOME, CLR, INST, quote)
//
// MEMORY / ZERO PAGE  none directly; the KERNAL keyboard queue ($c6 = count) is cleared by
//                     StartEnterNameMode so typing ahead from the game is discarded.
// INVARIANTS  MAX_INPUT_CHARS == TABLE_NAMELENGTH (hi-scores.asm), entername.asm copies
//             that many bytes. Accepted characters are PETSCII $20-$5A (space, digits,
//             punctuation, unshifted A-Z). The on-screen dot at each free slot matches
//             the '.' in the buffer, and the screen cursor must always sit on slot
//             input_len (PRINT/157 moves keep it there).
// TIMING      Idle (no key): GETIN only, well under 100 cycles. A keystroke: a few
//             CHROUT calls, each far below a frame (estimate).
//==================================================================

.const MAX_INPUT_CHARS = 7		// name length; must equal TABLE_NAMELENGTH (hi-scores.asm)

//------------------------------------------------------------------
// CONTROLLED_INPUT - handle one keystroke of name entry
//   In:  the screen print position (CHROUT cursor) is on slot input_len of the name
//        field; input_buffer is dot-padded; input_len = chars typed so far
//   Out: Z set: not done. Z clear (A = 1): done, RETURN pressed with a non-empty name.
//        The caller tests Z; A is only meaningful on the done path. See the file header.
//   Clobbers: A, X, Y, flags
//   Notes: GETIN returns 0 when the queue is empty, which becomes "not done" (A=0).
//------------------------------------------------------------------
CONTROLLED_INPUT:
	jsr GETIN
	beq !exit+ //input		// queue empty: A=0, not done

	// skip unwanted character codes: all 8 entries of input_filter (X = 7..0)
	ldx #7
!loop:
	cmp input_filter,x
	beq !exit+ //input		// filtered key: ignored. leaves with Z set (we got here through this beq): not done
	dex
	bpl !loop-

	// return pressed? an empty name is not accepted
	cmp #13
	bne !skip+
	ldy input_len			// (LDY sets Z from the length)
	beq reject
	jmp input_done
!skip:

	// delete pressed?
	cmp #20
	bne valid_character
delete:
	ldy input_len
	beq !exit+ //input		// nothing to delete: ignored. leaves with Z set: not done
	dec input_len
	dey					// Y = index of the slot being cleared
	lda #$2e          	// set dot
	jsr PRINT  			// on screen
	lda #$2e 			// dot, same as on screen
	sta input_buffer,y 	// in buffer

	lda #157			// move cursor back twice: the dot (over the old cursor cell) advanced
	jsr PRINT			// the position by one, so this lands on the deleted character's slot
	jsr PRINT
	jsr PRINT_CURSOR

	lda #0
	rts

// a valid character was entered
// add it to the buffer if space left.
valid_character:
	cmp #$20 			// only space .. Z: no colour codes, reverse or
	bcc reject 			// graphics characters in a name
	cmp #$5b
	bcs reject
	ldy input_len
	cpy #MAX_INPUT_CHARS
	beq !exit+ //input		// buffer full: key ignored. leaves with Z set: not done
	sta input_buffer,y
	jsr PRINT
	jsr PRINT_CURSOR
	inc input_len

	lda #0
	rts // jmp input

reject:
	lda #0 				// not done
	rts

input_done:
	lda #1				// RETURN with at least one character: done
!exit:						// shared exit: A is whatever the branch left in it
	rts

// ---- helper functions

//------------------------------------------------------------------
// PRINT_CURSOR - draw the cursor on the current print position
//   In: -   Out: print position unchanged (moved back left after drawing)   Clobbers: A
//   Notes: PETSCII 18 = reverse on, 126 (the charset's underscore glyph), 146 = reverse
//          off, 157 = cursor left. Used by StartEnterNameMode and the editor above.
//------------------------------------------------------------------
PRINT_CURSOR:
	lda #18 	//rvs on, we need inverse pi
	jsr PRINT
	lda #126 	// print underscore
	jsr PRINT
	lda #146
	jsr PRINT
	lda #157 	// move cursor left
	jsr PRINT
	rts

// ---- data

// no cursor movement, home, quotation mark
// clear screen, insert
// PETSCII: 17 CRSR down, 19 HOME, 29 CRSR right, 34 quote, 145 CRSR up, 147 CLR,
// 148 INST, 157 CRSR left. Eight entries: the scan loop starts at X=7.
input_filter:
	.byte 17,19,29,34,145,147,148,157

input_len:
	.byte 0					// characters typed, 0..MAX_INPUT_CHARS

// the name being typed, PETSCII. Dot-padded by StartEnterNameMode (the 0 fill is only
// the power-on value). Indexed by input_len.
input_buffer:
	.fill MAX_INPUT_CHARS,0

