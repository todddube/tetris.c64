//==================================================================
// random.asm - 16-bit LFSR pseudo-random generator: GetRandom returns a piece 0-6
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Picks the next tetromino. A 16-bit linear feedback shift register is stepped
// 8 times per request (see GetRandom for why) and 3 bits of it are used, with
// 7 rejected. The seed is fixed at start-up and stirred with the raster line
// when a game starts and once per frame during play.
//
// Imported by: main.asm (not assemblable on its own)   Depends on: nothing
// Called from: main.asm (SetupRandom), blocks.asm/play.asm (GetRandom),
//              play.asm (UpdateRandom, rndseed)         Mode(s): play, start-up
//
// ROUTINES
//   SetupRandom   load the start seed        (in: -  out: rndseed  clobbers: X)
//   GetRandom     piece number 0-6           (in: -  out: A  clobbers: X, flags)
//   UpdateRandom  one LFSR step              (in: -  out: rndseed  clobbers: A, carry)
//
// DATA / STATE
//   rndseed   2 bytes: [0] high byte, [1] low byte of the 16-bit LFSR. Must never be $0000.
//   rndtemp   scratch byte
//
// INVARIANTS
//   - rndseed must not be $0000 (an LFSR with zero state stays at zero).
//     StartPlayMode ORs 1 into rndseed+1 after stirring it.
//   - GetRandom returns 0-6 only (the piece index into blockFrameStart/End).
//
// TIMING (NTSC): UpdateRandom ~40 cycles; GetRandom ~8*(40+8)+20 = about 400 cycles
//   per attempt (estimate), +1/8 chance of a repeat attempt.
//==================================================================
// generate random number code

//------------------------------------------------------------------
// SetupRandom - loads the fixed start seed $8988 (rndseed = $89, rndseed+1 = $88)
//   In: -   Out: rndseed   Clobbers: X, flags
//   Notes: called once at start-up (main.asm). Every game starts from the same
//          state; play.asm's StartPlayMode stirs rndseed+1 with $d012 so the
//          piece order still differs between games.
//------------------------------------------------------------------
SetupRandom:
			// set the 16 bit rnd seed

			ldx #$89
			stx rndseed
			dex
			stx rndseed+1
			rts

//------------------------------------------------------------------
// GetRandom - returns a piece number 0-6
//   In: -   Out: A = 0-6   Clobbers: X, flags (and the seed)
//   Notes: steps the LFSR 8 times, then takes bits 0-2 of rndseed (the high
//          byte). One LFSR step is only a 1-bit right shift, so after a single
//          step the next value would be the previous one shifted by one bit
//          (bits 0-2 become old bits 1-3): successive pieces would be nearly
//          identical (the old bug: first two pieces equal). 8 steps shift all
//          8 bits of the high byte out and replace them with 8 new feedback
//          bits, so each call yields a fresh byte. Value 7 does not exist, so
//          it is rejected by retrying (another 8 steps): rejection sampling
//          keeps 0-6 uniform (1 in 8 retries). Called from blocks.asm (NewBlock)
//          and play.asm (StartPlayMode).
//------------------------------------------------------------------
GetRandom:
			// get random number 0-6
			// it's in accumulator when returning

			// the LFSR moves one bit per step, so step it 8 times:
			// otherwise two calls in a row return the same piece
			ldx #8
!step:
			jsr UpdateRandom
			dex
			bne !step-

			lda rndseed 		// load seed high byte (all 8 bits are fresh after 8 steps)
			and #%00000111 		// keep values 0-7
			cmp #$07 			// we can only use 0-6
			bne !skip+ 			// valid number!
			jmp GetRandom 		// retry (tail-jump: 8 more steps, then rts back to our caller)
!skip:
			rts

//------------------------------------------------------------------
// UpdateRandom - one step of a 16-bit Galois-style shift-right LFSR
//   In: rndseed   Out: rndseed shifted right one bit   Clobbers: A, carry, rndtemp
//   Notes: feedback = bit 1 of rndseed (the high byte) XOR bit 1 of rndseed+1
//          (the low byte), i.e. taps at bits 9 and 1 of the 16-bit word. The
//          feedback goes into the carry and `ror rndseed` puts it in bit 7 of
//          the high byte; that byte's bit 0 drops into the carry and `ror
//          rndseed+1` moves it into bit 7 of the low byte. So rndseed is the
//          HIGH byte and rndseed+1 the LOW byte, despite the order in memory.
//          An all-zero seed stays zero forever (hence the `ora #$01` in
//          StartPlayMode). Simulated: from the start seed the
//          cycle is 32767 states, every non-zero state once.
//          Also called once per frame by UpdatePlayMode (play.asm): that
//          stirs the sequence by how long the player takes.
//------------------------------------------------------------------
UpdateRandom:
			lda rndseed 		// get first byte of rnd seed
			and #%00000010 		// extract bit 1
			sta rndtemp			// save it
			lda rndseed+1 		// get 2nd byte of rnd seed
			and #%00000010 		// extract bit 1
			eor rndtemp 		// one or the other but not both.
			clc 				// clear carry bit in case result was 0
			beq !skip+
			sec 				// set carry bit if result was 1
!skip:
			// shift the 16 bit seed value to the right
			// feeds the carry bit value into the msb

			ror rndseed 		// rotate 1st byte
			ror rndseed+1 		// rotate 2nd byte
			rts

rndseed:
			.byte 0,0 			// 16-bit LFSR state: [0] = high byte, [1] = low byte
rndtemp:
			.byte 0 			// scratch: bit 1 of rndseed
