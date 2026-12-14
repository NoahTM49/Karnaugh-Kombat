// kk_pkg.sv - shared types, constants and every fighter's move table.
//
// Each fighter is based on a digital-logic idea (ultimate in brackets):
//   AND        slow and heavy, both fists together hit hardest   [ALL ONES]
//   OR         fast and light, lots of quick hits                [ANY HIGH]
//   MEALY      output depends on state and input, shoots x/y bits [1/1 beam]
//   MOORE      output depends on state only, S0/S1/S2 combo      [STATE LOCK]
//   FLIP-FLOP  throws its flip-flops (sandals)                   [CLOCK EDGE]
//   LFSR       random damage from its own shift register         [SHIFT STORM]
//   ALU        ADD / SUB / XOR moves                             [OVERFLOW]
//   COUNTER    hits harder the more hits in a row                [TERMINAL COUNT]
//
// The screen is 640 x 480. Fighters stand with their feet on FLOOR_Y.
// A fighter's height h is in pixels above the floor (up is positive).

package kk_pkg;

  // arena
  localparam int FLOOR_Y   = 440;   // screen y of the fighters' feet
  localparam int WALL_L    = 36;    // fighter center x limits
  localparam int WALL_R    = 604;
  localparam int BODY_HW   = 18;    // hurtbox half width
  localparam int MIN_GAP   = 44;    // closest two fighters can stand
  localparam int HP_MAX    = 100;
  localparam int METER_MAX = 100;
  localparam int ROUND_SECS = 60;
  localparam int JUMP_V    = 13;    // jump speed (pixels/frame), gravity is 1
  localparam int INTRO_LEN = 120;   // "ROUND n" + "FIGHT!" frames
  localparam int END_LEN   = 180;   // "K.O." / "TIME" frames

  // controller bits (one byte per controller)
  // byte = 1 x {ult, block, attack, down, up, right, left}
  localparam int B_LEFT = 0, B_RIGHT = 1, B_UP = 2, B_DOWN = 3,
                 B_ATK = 4,  B_BLK = 5,   B_ULT = 6;

  typedef enum logic [2:0] {C_AND, C_OR, C_MEALY, C_MOORE,
                            C_FF, C_LFSR, C_ALU, C_COUNTER} char_t;

  typedef enum logic [3:0] {S_IDLE, S_ATTACK, S_AIR, S_AIRATK, S_DUCK, S_DUCKATK,
                            S_BLOCK, S_STUN, S_ULT, S_LOCKED, S_KO, S_WIN} pstate_t;

  typedef enum logic [2:0] {G_SELECT, G_INTRO, G_FIGHT, G_ROUNDEND, G_MATCHEND} gstate_t;

  // attack kinds
  localparam logic [2:0] K_C0 = 3'd0, K_C1 = 3'd1, K_C2 = 3'd2, K_C3 = 3'd3,
                         K_AIR = 3'd4, K_DUCK = 3'd5, K_ULT = 3'd6;

  typedef enum logic [3:0] {PR_NONE, PR_B00, PR_B10, PR_B11, PR_SANDAL, PR_BIT,
                            PR_RING, PR_NUM, PR_BOMB, PR_BOOM} pkind_t;

  // one fighter
  typedef struct packed {
    char_t             ch;       // which fighter
    pstate_t           st;       // what it is doing
    logic [7:0]        tmr;      // frames in this state
    logic [2:0]        akind;    // which attack (K_*)
    logic [1:0]        step;     // combo step
    logic              queued;   // next combo step buffered
    logic [3:0]        hitk;     // hits of this swing already landed
    logic [9:0]        x;        // center x (screen)
    logic [7:0]        h;        // height above the floor
    logic signed [5:0] vy;       // vertical speed
    logic              face;     // 1 = facing right
    logic              moving;   // walked this frame (walk animation)
    logic [6:0]        hp;
    logic [6:0]        meter;    // ult meter, ult at 100
    logic [3:0]        cnt;      // COUNTER: consecutive hits 0..9
    logic [6:0]        stun;     // length of the current stun / lock
    logic [3:0]        flash;    // white hit flash frames
    logic [1:0]        wins;     // rounds won
    logic              ready;    // locked in on the select screen
    logic              used_air; // already attacked during this jump
    logic [7:0]        rbits;    // the fighter's own 8-bit LFSR
  } player_t;

  // one projectile
  typedef struct packed {
    logic               on;
    pkind_t             kind;
    logic               ult;     // came from an ult (unblockable, long rumble)
    logic               bit1;    // BIT shows '1' (else '0')
    logic signed [10:0] x;       // center x (screen)
    logic signed [9:0]  h;       // center height above the floor
    logic signed [5:0]  vx;
    logic signed [5:0]  vy;
    logic [5:0]         dmg;
    logic [6:0]         stun;
    logic [7:0]         t;       // age in frames
  } proj_t;

  // one move
  typedef struct packed {
    logic [7:0]        len;      // total frames
    logic [7:0]        hit;      // first active frame (or projectile launch)
    logic [5:0]        win;      // frames the hitbox stays active
    logic [3:0]        nhits;    // number of separate hits
    logic [3:0]        gap;      // frames between hits
    logic [7:0]        reach;    // melee reach in front of the center (0 = none)
    logic              back;     // also hits behind (spins)
    logic signed [8:0] lo, hi;   // hitbox height band, relative to the attacker
    logic [5:0]        dmg;
    logic [6:0]        stun;
    logic [5:0]        kb;       // knockback
    pkind_t            proj;     // projectile launched at 'hit'
    logic signed [5:0] pvx, pvy;
    logic [7:0]        ph;       // launch height (relative to the attacker)
  } atk_t;

  // Moves are built by concatenating the fields in struct order (old Quartus
  // can't assign to struct fields inside a function).
  function automatic atk_t mkall(input int m_len, m_hit, m_win, m_nhits, m_gap, m_reach, m_back,
                                 m_lo, m_hi, m_dmg, m_stun, m_kb,
                                 input pkind_t m_proj, input int m_pvx, m_pvy, m_ph);
    return {8'(m_len), 8'(m_hit), 6'(m_win), 4'(m_nhits), 4'(m_gap), 8'(m_reach),
            (m_back != 0), 9'(m_lo), 9'(m_hi), 6'(m_dmg), 7'(m_stun), 6'(m_kb),
            m_proj, 6'(m_pvx), 6'(m_pvy), 8'(m_ph)};
  endfunction

  // melee move
  function automatic atk_t mk(input int m_len, m_hit, m_win, m_nhits, m_gap, m_reach, m_back,
                              m_lo, m_hi, m_dmg, m_stun, m_kb);
    return mkall(m_len, m_hit, m_win, m_nhits, m_gap, m_reach, m_back,
                 m_lo, m_hi, m_dmg, m_stun, m_kb, PR_NONE, 0, 0, 0);
  endfunction

  // projectile move
  function automatic atk_t mkp(input int m_len, m_hit, m_win, m_nhits, m_gap, m_reach, m_back,
                               m_lo, m_hi, m_dmg, m_stun, m_kb,
                               input pkind_t m_proj, input int m_pvx, m_pvy, m_ph);
    return mkall(m_len, m_hit, m_win, m_nhits, m_gap, m_reach, m_back,
                 m_lo, m_hi, m_dmg, m_stun, m_kb, m_proj, m_pvx, m_pvy, m_ph);
  endfunction

  // The move table.         len hit win n gap reach back  lo  hi dmg stun kb
  function automatic atk_t atk_info(input char_t c, input logic [2:0] k);
    case (c)
      C_AND: case (k)                      // slow, heavy
        K_C0:    return mk(22, 10, 3, 1, 0,  52, 0,  48, 78,  6, 14,  6);    // left jab
        K_C1:    return mk(22, 10, 3, 1, 0,  52, 0,  48, 78,  6, 14,  6);    // right jab
        K_C2:    return mk(34, 18, 4, 1, 0,  62, 0,  28, 86, 14, 26, 22);    // both fists: A AND B
        K_AIR:   return mk(30,  4,20, 1, 0,  44, 0, -30, 44, 10, 22, 10);    // double-fist dive
        K_DUCK:  return mk(26, 11, 4, 1, 0,  46, 0,   0, 60,  8, 18,  8);    // low double uppercut
        default: return mk(64, 44, 4, 1, 0, 150, 0,   0,130, 28, 40, 40);    // ULT: ALL ONES
      endcase
      C_OR: case (k)                       // fast, light, 4-hit combo
        K_C0, K_C1, K_C2:
                 return mk(12,  5, 3, 1, 0,  46, 0,  50, 78,  4, 10,  4);    // quick jabs
        K_C3:    return mk(14,  5, 3, 1, 0,  48, 0,  50, 78,  4, 16, 16);    // last jab pushes
        K_AIR:   return mk(26,  4,20, 1, 0,  58, 0, -24, 40,  7, 16,  8);    // flying kick
        K_DUCK:  return mk(22,  5, 3, 2, 8,  52, 0,   0, 40,  3, 10,  3);    // two low jabs
        default: return mk(64, 10, 3, 8, 6,  84, 0,  20, 92,  3, 14,  1);    // ULT: ANY HIGH (8 hits)
      endcase
      C_MEALY: case (k)                    // ranged: shoots its transitions
        K_C0:    return mkp(20,  8, 0, 1, 0,   0, 0,   0,  0,  5, 12,  4, PR_B00,  7,  0, 70);
        K_C1:    return mkp(20,  8, 0, 1, 0,   0, 0,   0,  0,  6, 12,  4, PR_B10,  8,  0, 70);
        K_C2:    return mkp(22,  9, 0, 1, 0,   0, 0,   0,  0,  6, 14,  8, PR_B10, 10,  0, 70);
        K_AIR:   return mkp(22,  6, 0, 1, 0,   0, 0,   0,  0,  5, 12,  4, PR_B00,  5, -5, 40);
        K_DUCK:  return mkp(22,  8, 0, 1, 0,   0, 0,   0,  0,  6, 12,  4, PR_B10,  8,  0, 14);
        default: return mkp(40, 16, 0, 1, 0,   0, 0,   0,  0, 20, 30, 16, PR_B11, 10,  0, 56);  // ULT 1/1
      endcase
      C_MOORE: case (k)                    // S0 -> S1 -> S2
        K_C0:    return mk(18,  8, 3, 1, 0,  50, 0,  50, 78,  6, 12,  6);    // S0 jab
        K_C1:    return mk(22, 10, 4, 1, 0,  58, 0,  28, 64,  8, 16,  8);    // S1 kick
        K_C2:    return mk(28, 10, 8, 1, 0,  56, 1,  30, 82, 12, 24, 18);    // S2 spin (both sides)
        K_AIR:   return mk(30,  4,20, 1, 0,  40, 0, -30, 50,  9, 18,  8);    // bubble dive
        K_DUCK:  return mk(24, 10, 4, 1, 0,  62, 0,   0, 26,  7, 24,  6);    // sweep
        default: return mkp(40, 16, 0, 1, 0,   0, 0,   0,  0, 15, 90,  0, PR_RING, 7, 0, 60); // ULT: STATE LOCK
      endcase
      C_FF: case (k)                       // throws its flip-flops
        K_C0:    return mkp(20,  9, 0, 1, 0,   0, 0,   0,  0,  5, 12,  4, PR_SANDAL, 8,  0, 72);
        K_C1:    return mkp(20,  9, 0, 1, 0,   0, 0,   0,  0,  5, 12,  4, PR_SANDAL, 8,  0, 64);
        K_C2:    return mk(26, 10, 6, 1, 0,  56, 0,  30, 72, 10, 20, 16);    // Q / Q-bar spin kick
        K_AIR:   return mkp(22,  6, 0, 1, 0,   0, 0,   0,  0,  5, 12,  4, PR_SANDAL, 6, -6, 40);
        K_DUCK:  return mkp(22,  8, 0, 1, 0,   0, 0,   0,  0,  5, 12,  4, PR_SANDAL, 9,  0,  6);
        default: return mk(100, 16, 0, 1, 0,  0, 0,   0,  0,  5, 14,  4);    // ULT: CLOCK EDGE (special)
      endcase
      C_LFSR: case (k)                     // damage comes from its LFSR
        K_C0:    return mk(18,  8, 3, 1, 0,  52, 0,  50, 78,  0, 12,  6);
        K_C1:    return mk(18,  8, 3, 1, 0,  50, 0,  56, 88,  0, 12,  6);
        K_C2:    return mk(22, 10, 4, 1, 0,  54, 0,  40, 78,  0, 16, 14);
        K_AIR:   return mk(30,  4,20, 1, 0,  40, 0, -30, 46,  0, 18,  8);    // random-height dive
        K_DUCK:  return mkp(22,  8, 0, 1, 0,   0, 0,   0,  0,  0, 12,  4, PR_BIT, 8, 0, 8);
        default: return mk(90, 12, 0, 1, 0,   0, 0,   0,  0,  3, 10,  2);    // ULT: SHIFT STORM (special)
      endcase
      C_ALU: case (k)                      // opcode moves
        K_C0:    return mk(20,  9, 3, 1, 0,  54, 0,  50, 78, 10, 14,  8);    // ADD punch
        K_C1:    return mk(22, 10, 3, 1, 0,  50, 0,  44, 76,  6, 14,  4);    // SUB drain (+4 HP)
        K_C2:    return mk(24, 11, 4, 1, 0,  52, 0,  40, 82,  7, 18, 12);    // XOR (steals meter)
        K_AIR:   return mk(30,  4,20, 1, 0,  38, 0, -30, 40,  9, 20,  6);    // carry-out drop
        K_DUCK:  return mk(24, 10, 4, 1, 0,  62, 0,   0, 28,  7, 20, 10);    // SHIFT sweep
        default: return mkp(40, 14, 0, 1, 0,   0, 0,   0,  0, 30, 40, 24, PR_NUM, 12, 0, 60); // ULT: OVERFLOW
      endcase
      default: case (k)                    // C_COUNTER: hits grow with the count
        K_C0:    return mk(16,  7, 3, 1, 0,  50, 0,  50, 78,  4, 12,  5);
        K_C1:    return mk(16,  7, 3, 1, 0,  50, 0,  50, 78,  4, 12,  5);
        K_C2:    return mk(18,  8, 3, 1, 0,  48, 0,  60, 98,  4, 16, 14);    // uppercut
        K_AIR:   return mk(30,  4,20, 1, 0,  34, 1, -30, 20,  8, 20,  6);    // digit stomp
        K_DUCK:  return mk(22,  9, 3, 1, 0,  54, 0,   0, 30,  5, 14,  6);    // tally kick
        default: return mk(40, 10, 0, 1, 0,   0, 0,   0,  0,  8, 40, 20);    // ULT: TERMINAL COUNT (special)
      endcase
    endcase
  endfunction

  function automatic logic [1:0] max_step(input char_t c);   // last combo step
    return (c == C_OR) ? 2'd3 : 2'd2;
  endfunction

  function automatic int walk_speed(input char_t c);
    case (c)
      C_AND, C_ALU: return 2;
      C_OR:         return 4;
      default:      return 3;
    endcase
  endfunction

  // fighters that dive down during their jump attack
  function automatic logic dives(input char_t c);
    return (c == C_AND) || (c == C_MOORE) || (c == C_LFSR) ||
           (c == C_ALU) || (c == C_COUNTER);
  endfunction

  // projectile half-sizes (hitbox)
  function automatic int p_hw(input pkind_t k);
    case (k)
      PR_B00, PR_B10: return 28;
      PR_B11:         return 48;
      PR_SANDAL:      return 13;
      PR_BIT:         return 10;
      PR_RING:        return 18;
      PR_NUM:         return 40;
      PR_BOMB:        return 18;
      PR_BOOM:        return 60;
      default:        return 0;
    endcase
  endfunction

  function automatic int p_hh(input pkind_t k);
    case (k)
      PR_B00, PR_B10: return 12;
      PR_B11:         return 20;
      PR_SANDAL:      return 7;
      PR_BIT:         return 10;
      PR_RING:        return 18;
      PR_NUM:         return 14;
      PR_BOMB:        return 22;
      PR_BOOM:        return 60;
      default:        return 0;
    endcase
  endfunction

  // top of the hurtbox, above the fighter's h
  function automatic int hurt_top(input pstate_t s);
    case (s)
      S_DUCK, S_DUCKATK: return 54;
      S_AIR, S_AIRATK:   return 76;
      S_KO:              return 30;
      default:           return 92;
    endcase
  endfunction

  // strings
  function automatic logic [8*9-1:0] char_name(input char_t c);   // 9 chars, centered-ish
    case (c)
      C_AND:     return "   AND   ";
      C_OR:      return "   OR    ";
      C_MEALY:   return "  MEALY  ";
      C_MOORE:   return "  MOORE  ";
      C_FF:      return "FLIP-FLOP";
      C_LFSR:    return "  LFSR   ";
      C_ALU:     return "   ALU   ";
      default:   return " COUNTER ";
    endcase
  endfunction

  function automatic logic [8*14-1:0] char_desc(input char_t c);  // 14 chars
    case (c)
      C_AND:     return " SLOW + HEAVY ";
      C_OR:      return " FAST + LIGHT ";
      C_MEALY:   return " SHOOTS X/Y   ";
      C_MOORE:   return " STATE COMBOS ";
      C_FF:      return "THROWS SANDALS";
      C_LFSR:    return " RANDOM DAMAGE";
      C_ALU:     return " ADD SUB XOR  ";
      default:   return " COUNTS HITS  ";
    endcase
  endfunction

  function automatic logic [8*10-1:0] ult_name(input char_t c);   // 10 chars
    case (c)
      C_AND:     return " ALL ONES ";
      C_OR:      return " ANY HIGH ";
      C_MEALY:   return "  1/1 OUT ";
      C_MOORE:   return "STATE LOCK";
      C_FF:      return "CLOCK EDGE";
      C_LFSR:    return "SHIFTSTORM";
      C_ALU:     return " OVERFLOW ";
      default:   return " TERMINAL ";
    endcase
  endfunction

endpackage
