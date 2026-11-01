//==================================================================
// input.asm - keyboard (KERNAL matrix code) and joystick 2 input, with key repeat
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Turns "what is held right now" into ONE event code per call, left in inputResult.
// The keyboard is scanned by the KERNAL's own IRQ ($ea31, chained from irq1 in
// sound.asm), which leaves the matrix code of the held key in $cb. This file only
// reads $cb, and joystick port 2 ($dc00) when no key event was found. Joystick
// directions are mapped onto the SAME codes as the keys, so every mode update just
// compares inputResult against LEFT, RIGHT, DOWN, ...
//
// Imported by: main.asm (not assemblable on its own)   Depends on: nothing at assembly time
// Called from: main.asm main loop (GetInput once per frame, at raster line 251)
// Consumers of inputResult: main.asm (RUNSTOP, F3/F5 via COLOR_CHANGES), play.asm,
//   attract.asm, levelselect.asm, gameover.asm, entername.asm (and AutoPlay, which
//   overwrites inputResult in the test build)       Mode(s): all (input is global)
//
// ROUTINES
//   GetInput     keyboard first, joystick only if the keyboard gave NOINPUT
//                (in: -  out: inputResult, also in A for the keyboard path only
//                 clobbers: A, X)
//   GetKeyInput  reads $cb, applies the 10-frame repeat delay  (out: inputResult, A)
//   GetJoyInput  reads $dc00 (joystick port 2), same delay scheme  (out: inputResult)
//
// DATA / STATE
//   inputResult      event of this frame: a key code below, or NOINPUT ($fd)
//   keyDelayCounter / previousKey   repeat state for the keyboard (frames / last $cb)
//   joyDelayCounter / previousJoy   repeat state for the joystick (frames / last $dc00)
//
// MEMORY / ZERO PAGE
//   $cb   KERNAL "current key" = matrix code row*8+column of the held key (0-63),
//         64 = no key. Written by the KERNAL IRQ keyboard scan, read-only here.
//   $dc00 CIA1 port A = joystick 2 (bit0 up, bit1 down, bit2 left, bit3 right,
//         bit4 fire; a 0 bit means pressed). The KERNAL scan also drives this port.
//
// INVARIANTS  inputResult is exactly one of the constants below. NOINPUT is $fd so it
//             can never collide with a matrix code (0-64). It is the initial
//             previousKey, so the first scan always counts as "a different key".
//             Fire/up are the joystick's rotate buttons; there is no pause or reset
//             on the joystick, and RUNSTOP and name entry are keyboard only.
// TIMING      GetInput is a few dozen cycles (estimate); negligible against 17095/frame.
//==================================================================

.const keyPressed = $cb 	// scnkey puts code of held key here.
.const INPUTDELAY = 10	 	// update delay between input checks. in frames


// keycodes to check for in inputResult values
// valid controls are also used for joystick results.
// A key code is the KERNAL keyboard matrix code row*8+column ($cb), NOT PETSCII:
//   row 0: DEL RETURN CRSR-R F7 F1 F3 F5 CRSR-D     (codes 0-7)
//   row 1: 3 W A 4 Z S E LSHIFT                     (8-15)
//   row 5: + P L - . : @ ,                          (40-47)
//   row 7: 1 <- CTRL 2 SPACE C= Q RUN/STOP          (56-63)
// F2/F4/F6/F8 are the same keys with SHIFT: same code, so they act like F1/F3/F5/F7.
// The joystick sends only the codes marked (joy).
.const LEFT = 47 			// , <   key ',' (row 5 col 7); also joystick left (joy)
.const RIGHT = 44	 		// . >   key '.' (row 5 col 4); also joystick right (joy)
.const TURNCOUNTER = 10		// A  rotate counter-clockwise; also joystick up (joy)
.const TURNCLOCK = 13	 	// S  rotate clockwise; also joystick fire (joy)
.const DOWN = 1 			// ENTER (RETURN key) soft drop; also joystick down (joy). In the menus
							// this is also the "start / continue" key
.const PAUSE = 41 			// P  toggles pause (play mode)
.const RESET = 4	 		// F1 abandon the game, back to the title (play mode only)
.const CHANGEBACKGROUND = 5 // F3 next border/background colour (any mode, main.asm)
.const CHANGECOLOUR = 6 	// F5 next text colour, kept 1-7 (any mode, main.asm)
.const RUNSTOP = 63 		// RUN/STOP: leaves the game (main.asm jumps to exit_game)
.const NOKEY = 64			// value of $cb when no key is held
.const NOINPUT = 253		// no input detected (inputResult value, not a key code)

// ------------------------------------------------------

//------------------------------------------------------------------
// GetInput - keyboard first, then the joystick only if the keyboard had nothing
//   In:  -                  Out: inputResult (A holds it only after a keyboard-only exit)
//   Clobbers: A, X (flags)
//   Notes: a held key therefore masks the joystick. Call once per frame.
//------------------------------------------------------------------
GetInput:
	jsr GetKeyInput
	lda inputResult
	cmp #NOINPUT
	bne !skip+
	jsr GetJoyInput
!skip:
	rts

// ------------------------------------------------------

//------------------------------------------------------------------
// GetKeyInput - one key event per call, with a repeat delay
//   In:  $cb (held key matrix code, 64 = none)
//   Out: inputResult = key code or NOINPUT; A holds the same value on every path
//   Clobbers: A, X, keyDelayCounter, previousKey
//   Notes: a CHANGED key is reported at once and reloads the delay to INPUTDELAY
//          (10 frames). The SAME key is reported again only when keyDelayCounter
//          counts down to 0, i.e. every INPUTDELAY frames (auto-repeat); in between
//          NOINPUT is returned. Releasing the key stores NOKEY as previousKey and
//          returns NOINPUT, so the next press is immediate. DOWN reloads the delay
//          with 4 instead, so a soft drop repeats every 4 frames. Only one key is seen
//          (the KERNAL keeps one code in $cb). The delay is counted in frames, so
//          it is 10/60 s on NTSC.
//------------------------------------------------------------------

GetKeyInput:
	lda keyPressed 			// get held key code
	cmp previousKey 		// is it a different key than before?
	bne !skip+ 				// yes. dont use key delay

	// key is the same. update delay counter
	dec keyDelayCounter
	beq !skip+
	lda #NOINPUT
	sta inputResult
	rts
!skip:
	// restore key delay counter
	ldx #INPUTDELAY
	stx keyDelayCounter
	// save key code for next update
	sta previousKey

	cmp #NOKEY
	bne !skip+
	lda #NOINPUT 			// NOKEY: key released, no event
	sta inputResult
	rts

!skip:
	cmp #DOWN
	bne !skip+

	// if we press down, the delay is shorter
	ldx #4 // INPUTDELAY / 2
	stx keyDelayCounter

!skip:
	sta inputResult 	// store input result

	rts

// -------------------------------------------------

//------------------------------------------------------------------
// GetJoyInput - joystick port 2 as key codes, same repeat scheme as GetKeyInput
//   In:  $dc00 (bits 0-4 = up, down, left, right, fire; 0 = pressed)
//   Out: inputResult = TURNCOUNTER (up) / DOWN / LEFT / RIGHT / TURNCLOCK (fire) / NOINPUT
//   Clobbers: A, X, joyDelayCounter, previousJoy
//   Notes: the whole port byte is compared with previousJoy (bits 5-7 are not masked).
//          Directions are tested by shifting the byte right: the first pressed bit
//          wins, so with several pressed the priority is up, down, left, right, fire.
//          DOWN reloads the delay with 4 (fast soft drop). We have only one fire button,
//          so UP rotates counter-clockwise and fire clockwise.
//------------------------------------------------------------------

.const CIAPRA = $dc00 				// joystick port 2 input register
.const NOJOY  = $ff 				// value for no joy input

GetJoyInput:
	lda CIAPRA 				// load the input byte
	cmp previousJoy 		// same as previous input?
	bne !skip+ 				// no, so skip delay

	// key is the same. update delay counter
	dec joyDelayCounter
	beq !skip+
	lda #NOINPUT
	sta inputResult
	rts

!skip:
	ldx #INPUTDELAY 		// reset the delay counter
	stx joyDelayCounter

	sta previousJoy 		// save this input value


	cmp #NOJOY 				// same as noinput?
	bne !nextjoy+ 			// no, so go check the possiblities

	lda #NOINPUT 			// there is no input, store it
	sta inputResult 		// in result
	rts
!nextjoy:
	clc 					// clear the carry bit
	lsr 					// check bit 0: joy up
	bcs !nextjoy+

	lda #TURNCOUNTER 		// store the correct code ...
	sta inputResult 		// as result
	rts
!nextjoy:
	lsr 					// check bit 1: joy down
	bcs !nextjoy+ 			// bit set means not pressed
	lda #DOWN
	sta inputResult
	ldx #4					// force shorter delay
	stx joyDelayCounter
	rts
!nextjoy:
	lsr 					// check bit 2: joy left
	bcs !nextjoy+
	lda #LEFT
	sta inputResult
	rts
!nextjoy:
	lsr 					// check bit 3: joy right
	bcs !nextjoy+
	lda #RIGHT
	sta inputResult
	rts
!nextjoy:
	lsr 					// check bit 4: joy fire button
	bcs !exit+
	lda #TURNCLOCK
	sta inputResult
!exit:
	rts 					// those were all the relevant bits.
							// if we get to this, NOINPUT is still
							// stored in inputResult.

// ------------------------------------------------

// this byte holds the result of the input query
// (a key code from the constants above, or NOINPUT)
inputResult:
	.byte 0

keyDelayCounter:
	.byte INPUTDELAY			// frames until the held key repeats

previousKey:
	.byte NOINPUT			// previous key held

joyDelayCounter:
	.byte INPUTDELAY			// frames until the held joystick direction repeats

previousJoy:
	.byte 255 				// previous $dc00 value (255 = NOJOY: nothing held)

