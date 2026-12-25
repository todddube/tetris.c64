//==================================================================
// multicolor.asm - multicolor block tiles: colour RAM derived from screen RAM
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// The game runs in character mode with multicolor switched on ($d016 bit 4) for
// the whole game. VIC-II rule: a cell is multicolor when its colour RAM value is
// 8-15, hires when 0-7. So text and title art stay hires (colour 1-7) and only the
// seven piece tiles (chars 232-238, tiles.asm) are multicolor.
//
// Multicolor pixel pairs (2 bits per double-wide pixel):
//   00 = $d021 background   01 = $d022 MC_HILIGHT (light grey, tile highlight)
//   10 = $d023 MC_SHADOW (black, tile shadow)
//   11 = low 3 bits of the cell's colour RAM value = the piece's body colour
// $d022/$d023 are global, so the highlight/shadow are the same for every piece and
// only the 11 pairs change colour from piece to piece.
//
// Why the char decides the colour: the screen is the playfield (no board array),
// so the char in a cell already says which piece it belongs to (TILE0+k = piece k).
// colourTable maps char -> colour RAM value, and colour RAM is always rebuilt from
// screen RAM through it. Line clears, pause and the save/restore of the well only
// move chars and never need to know about colour. Never write colour RAM for the
// well directly.
//
// Imported by: main.asm (not assemblable on its own)
// Depends on: tiles.asm (TILE0, TILECOUNT, FLOOR, WELL_*, PREVIEW_*, MC_*), main.asm (charColor),
//             screens.asm (wellWidth, wellHeight), blocks.asm (SetScreenPointer, DownOneRow,
//             screenPointer/screenPointer2). Labels are resolved by KickAssembler, so
//             import order only matters for the consts used before their definition.
// Called from: main.asm (SETUP_MULTICOLOR at start-up, ColourWell once per play frame),
//              screens.asm (ColourAll after a screen is drawn; BuildColourTable +
//              ColourAll when the text colour changes)       Mode(s): all; ColourWell = play
//
// ROUTINES
//   SETUP_MULTICOLOR  set $d022/$d023, turn multicolor mode on   (clobbers: A)
//   BuildColourTable  fill colourTable from charColor, colourClasses, tileColour (clobbers: A, X, Y)
//   ColourAll         colour all 1000 cells from screen RAM        (clobbers: A, X, Y)
//   ColourWell        colour the well and the next-piece preview   (clobbers: A, X, Y,
//                     screenPointer/2, colourWidth/Rows)
//   ColourRegion      colour colourRows x colourWidth cells at screenPointer
//
// DATA / STATE
//   colourTable       256 bytes: colour RAM value for each screen code
//   tileColour        body colour per piece (7 bytes, 1-7 only)
//   colourWidth/Rows  parameters of ColourRegion (also used as loop counters)
//
// MEMORY / ZERO PAGE
//   $0400-$07e7       screen RAM (read); $d800-$dbe7 colour RAM (written)
//   $d016 bit 4       multicolor on; $d022/$d023 the two shared MC colours
//   screenPointer ($fb/$fc) = screen cell, screenPointer2 ($fd/$fe) = colour cell
//
// INVARIANTS
//   - charColor must be 1-7: with bit 3 set every text glyph would turn into
//     multicolor garbage. Only the TILECOUNT piece entries have bit 3 set.
//   - BuildColourTable must run after charColor changes; main.asm's colour
//     change goes through SET_CHAR_COLOR, which rebuilds and re-colours.
//   - TILE0+TILECOUNT-1 <= 255 (the piece chars live in the free tail of the charset).
//
// TIMING (NTSC, 17095 cycles/frame)
//   ColourAll about 14000 cycles (4 pages x 256 x ~14), most of a frame, so the
//   mode that calls it spans into the next frame (CLAUDE.md figure).
//   ColourWell: 200 + 16 cells at ~26 cycles + row steps, estimate 6500 cycles.
//==================================================================

// well position and the next-block preview: WELL_X/WELL_Y, PREVIEW_X/PREVIEW_Y are in tiles.asm
// (the layout constants), FLOOR and the colour class table are below.

// ----------------------------------------------------------

//------------------------------------------------------------------
// SETUP_MULTICOLOR - loads the two shared multicolor colours and switches
// multicolor mode on. Called once from main.asm. In: -  Out: -  Clobbers: A, flags
//------------------------------------------------------------------
SETUP_MULTICOLOR:
	lda #MC_HILIGHT
	sta $d022
	lda #MC_SHADOW
	sta $d023
	lda $d016
	ora #%00010000 			// multicolor mode on (only cells with colour RAM 8-15 use it)
	sta $d016
	rts

// ----------------------------------------------------------

//------------------------------------------------------------------
// BuildColourTable - builds colourTable in three passes: every character gets the
// text colour (charColor, 1-7 = hires); then the ranges of colourClasses (frames,
// walls, backdrop, logo) overwrite theirs, in table order; last the piece tiles get
// their colour with bit 3 set (8-15 = multicolor).
//   In:  charColor, colourClasses, tileColour    Out: colourTable    Clobbers: A, X, Y, flags
//   Notes: the first loop fills all 256 entries (X wraps 255 -> 0 to end); the
//          bne !fill- also stops a range that would run past char $ff; the tile loop
//          counts X down from 6 (bpl ends when X goes to $ff). Call again after
//          charColor changes: only the unclassed characters follow it.
//------------------------------------------------------------------
BuildColourTable:
	ldx #0
	lda charColor
!loop:
	sta colourTable,x
	inx
	bne !loop-
	ldy #0 					// walk colourClasses: (first, last, colour) triples, $ff ends
!class:
	lda colourClasses,y 		// first char of the range
	cmp #$ff
	beq !tiles+
	tax
	lda colourClasses+1,y 		// last char of the range (cpx has no ,y mode)
	sta classLast
	lda colourClasses+2,y 		// its colour (hires, 0-7)
!fill:
	sta colourTable,x
	cpx classLast 			// reached the last char of the range?
	beq !next+
	inx
	bne !fill-
!next:
	iny
	iny
	iny
	bne !class- 			// (the table is far shorter than 85 rows: always taken)
!tiles:
	ldx #TILECOUNT-1
!loop:
	lda tileColour,x
	ora #%00001000 			// bit 3 = multicolor cell; low 3 bits = body colour
	sta colourTable+TILE0,x
	dex
	bpl !loop-
	rts

//------------------------------------------------------------------
// ColourAll - colours the whole screen from screen RAM. Used when a screen is drawn.
//   In:  screen RAM $0400-$07ff, colourTable    Out: colour RAM $d800-$dbff
//   Clobbers: A, X, Y, flags
//   Notes: four pages of 256 per pass, so the last page also copies 24 bytes
//          past the 1000 cells ($07e8-$07ff -> $dbe8-$dbff); colour RAM there
//          is unused, so the overrun is harmless. About 14000 cycles (estimate).
//------------------------------------------------------------------
ColourAll:
	ldx #0
!loop:
	ldy $0400,x
	lda colourTable,y
	sta $d800,x
	ldy $0500,x
	lda colourTable,y
	sta $d900,x
	ldy $0600,x
	lda colourTable,y
	sta $da00,x
	ldy $0700,x
	lda colourTable,y
	sta $db00,x
	inx
	bne !loop-
	rts

//------------------------------------------------------------------
// ColourWell - colours the well (10x20) and the next-block preview (4x4)
//   In:  screen RAM    Out: colour RAM of those cells    Clobbers: A, X, Y, screenPointer/2
//   Notes: called once a frame in play mode (main.asm), so a moved or locked
//          piece is coloured by the next frame's call; it falls through into
//          ColourRegion for the preview.
//------------------------------------------------------------------
ColourWell:
	ldx #WELL_X
	ldy #WELL_Y
	jsr SetScreenPointer
	lda #wellWidth
	sta colourWidth
	lda #wellHeight
	sta colourRows
	jsr ColourRegion

	ldx #PREVIEW_X
	ldy #PREVIEW_Y
	jsr SetScreenPointer
	lda #4
	sta colourWidth
	sta colourRows
	// falls through

//------------------------------------------------------------------
// ColourRegion - colours colourRows rows of colourWidth cells starting at screenPointer
//   In:  screenPointer = top-left screen cell, colourWidth, colourRows (both > 0)
//   Out: colour RAM; colourRows = 0, screenPointer = last row    Clobbers: A, X, Y, screenPointer/2
//   Notes: DownOneRow (blocks.asm) steps screenPointer one 40-column row.
//          The colour pointer is derived per row: the same offset in colour RAM
//          (high byte + $d4: $04 -> $d8 ... $07 -> $db).
//------------------------------------------------------------------
ColourRegion:
!row:
	lda screenPointer 		// colour pointer: same offset, colour RAM page
	sta screenPointer2
	lda screenPointer+1
	clc
	adc #$d4 				// $04xx -> $d8xx
	sta screenPointer2+1
	ldy #0
!cell:
	lda (screenPointer),y 		// the char on screen...
	tax
	lda colourTable,x 		// ...decides the colour
	sta (screenPointer2),y
	iny
	cpy colourWidth
	bne !cell-
	dec colourRows
	beq !done+
	jsr DownOneRow
	jmp !row-
!done:
	rts

classLast:
	.byte 0 			// last char of the colourClasses row being applied
colourWidth:
	.byte 0 			// cells per row for ColourRegion
colourRows:
	.byte 0 			// rows left (counted down by ColourRegion)

// colour classes: (first char, last char, colour) per row; later rows overwrite earlier
// ones. Every character not listed here (the font, digits, ...) takes charColor. Colours
// must be 1-7 (hires): 8-15 would turn the cell multicolor. $ff ends the table.
// tools/make_assets.py reads these rows to colour its previews: keep the layout.
colourClasses:
	.byte $24,$25,BLUE 		// backdrop dither of the menus
	.byte $4b,$57,CYAN 		// panel boxes, value strips, side shade, brick wall ...
	.byte $4b,$4b,BLUE 		// ... but the side shade is backdrop,
	.byte $50,$50,BLUE 		// ... like the panel fill
	.byte $4c,$4c,WHITE 		// well wall
	.byte FLOOR,FLOOR,WHITE 	// well floor
	.byte $60,$65,CYAN 		// title poster frame and logo box
	.byte $66,$8f,YELLOW 		// the TETRIS logo
	.byte $90,$95,CYAN 		// logo box bottom
	.byte $96,$96,BLUE 		// sky
	.byte $97,$b6,WHITE 		// moon, tower, rocket
	.byte $b7,$be,CYAN 		// outer frame
	.byte $c0,$da,CYAN 		// menu label boxes and tables
	.byte $dd,$e4,CYAN 		// pause / game over box
	.byte $e7,$e7,WHITE 		// (old floor char)
	.byte $ff

// body colour (pixel pair 11) per piece, indexed 0-6 like the tiles T0-T6; 1-7 only
// (see header). BuildColourTable ORs in bit 3.
//              L      T       J     S      Z    I     O
tileColour:
	.byte WHITE, PURPLE, BLUE, GREEN, RED, CYAN, YELLOW

// colour RAM value for every screen code: charColor for text (hires),
// tileColour|8 at TILE0..TILE0+6 (multicolor). Filled by BuildColourTable.
colourTable:
	.fill 256, 0
