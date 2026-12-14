// kk_game.sv - the game rules. Updates once per frame, on `tick`.
//
// Round state machine:
//   SELECT   -> INTRO     when both players lock in
//   INTRO    -> FIGHT     after 120 frames
//   FIGHT    -> ROUNDEND  on a K.O. or when the clock hits 0
//   ROUNDEND -> INTRO     if nobody has 2 wins yet
//   ROUNDEND -> MATCHEND  when someone has 2 wins
//   MATCHEND -> SELECT    when a player presses attack
//
// Each fighter also has its own state machine:
//   IDLE -> ATTACK (combo) -> IDLE
//   IDLE -> AIR (jump) -> AIRATK (one attack per jump) -> IDLE when it lands
//   IDLE -> DUCK (hold down) -> DUCKATK -> DUCK
//   IDLE -> BLOCK (hold block)
//   IDLE -> ULT (meter full + stick click)
//   Any state -> STUN or LOCKED when hit (except during ULT)
//   KO / WIN at the end of a round
//
// Projectiles: 16 slots. Slots 0-7 belong to P1, slots 8-15 to P2.

module kk_game import kk_pkg::*; #(
  parameter bit DEBUG_FULL_METER = 1'b0     // simulation only: ult always ready
) (
  input  logic               clk,
  input  logic               rst,
  input  logic               tick,        // one clock per frame, during vertical blanking
  input  logic [6:0]         pad0,        // P1 {ult, block, attack, down, up, right, left}
  input  logic [6:0]         pad1,        // P2
  output gstate_t            gstate,
  output logic [8:0]         gtimer,      // frames spent in this game state
  output logic [7:0]         fcnt,        // free-running frame counter (animations)
  output logic [2:0]         round,
  output logic [5:0]         secs,        // round clock
  output logic               end_time,    // round ended on time (else K.O.)
  output logic [1:0]         rwin,        // round / match winner: 0 = P1, 1 = P2, 2 = draw
  output player_t [1:0]      pl,
  output proj_t   [15:0]     pj,
  output logic signed [3:0]  shake,       // screen shake offset
  output logic               regen,       // ask the background for a new scene
  output logic [1:0]         rumble       // controller vibration
);

  // inputs, edges, randomness
  // The whole game update below is one big block of logic that runs once per
  // frame (on tick). Everything it reads is captured on the PREVIOUS tick, so
  // its inputs sit still for a full frame (16.7 ms) before they are used.
  logic [1:0][6:0] in, prev;
  logic [15:0] lfsr_run = 16'hACE1;                   // free running: x^16+x^14+x^13+x^11+1
  logic [15:0] lfsr;                                   // copy taken once per frame
  always_ff @(posedge clk) begin
    lfsr_run <= {lfsr_run[14:0], lfsr_run[15] ^ lfsr_run[13] ^ lfsr_run[12] ^ lfsr_run[10]};
    if (tick) begin
      in[0] <= pad0;
      in[1] <= pad1;
      lfsr  <= lfsr_run;
    end
  end

  logic [5:0] sub;                                     // frames within the current second
  logic [6:0] rum [2];                                 // rumble frames left
  assign rumble = {rum[1] != 0, rum[0] != 0};
  assign regen  = (gstate == G_INTRO) && (gtimer == 9'd0);

  // Combat resolution for this frame (combinational, from the current state)
  atk_t        A      [2];      // the move each fighter is doing
  logic        swing  [2];      // fighter is in an attack / ult state
  logic        mhit   [2];      // fighter p's melee connects with the other fighter
  logic        mblk   [2];      // ... but it was blocked
  logic [2:0]  mk_idx [2];      // which hit of a multi-hit move
  int          mdmg   [2];      // melee damage of fighter p
  logic [15:0] phit;            // projectile i hit its target
  logic [15:0] pblk;            // ... but was blocked
  // per target fighter q
  int          dmg_in  [2];
  int          stun_in [2];
  int          kb_in   [2];     // signed push
  logic        got     [2];     // took a real hit
  logic        ult_in  [2];     // the hit came from an ult
  logic        lock_in [2];     // hit by Moore's STATE LOCK ring
  logic        blk_any [2];     // blocked something
  int          push_in [2];     // block pushback
  // per attacker p
  logic        land    [2];     // landed something
  logic        heal    [2];     // ALU SUB heals 4
  logic        steal   [2];     // ALU XOR steals 15 meter

  function automatic logic attacking(input pstate_t s);
    return (s == S_ATTACK) || (s == S_AIRATK) || (s == S_DUCKATK);
  endfunction

  always_comb begin
    for (int p = 0; p < 2; p++) begin
      A[p] = atk_info(pl[p].ch, pl[p].akind);
      swing[p] = attacking(pl[p].st) || (pl[p].st == S_ULT);
      mhit[p] = 1'b0; mblk[p] = 1'b0; mk_idx[p] = 3'd0; mdmg[p] = 0;
      dmg_in[p] = 0; stun_in[p] = 0; kb_in[p] = 0; got[p] = 1'b0; ult_in[p] = 1'b0;
      lock_in[p] = 1'b0; blk_any[p] = 1'b0; push_in[p] = 0;
      land[p] = 1'b0; heal[p] = 1'b0; steal[p] = 1'b0;
    end
    phit = '0; pblk = '0;

    if (tick && gstate == G_FIGHT) begin
      // melee
      for (int p = 0; p < 2; p++) begin : melee
        int  q, dxf, s, blo, bhi, qlo, qhi;
        logic act, horiz, vert;
        q   = 1 - p;
        act = 1'b0;
        if (swing[p] && A[p].reach != 8'd0)
          for (int k = 0; k < 8; k++)
            if (k < int'(A[p].nhits)) begin
              s = int'(A[p].hit) + k * int'(A[p].gap);
              if (int'(pl[p].tmr) >= s && int'(pl[p].tmr) < s + int'(A[p].win)) begin
                act = 1'b1; mk_idx[p] = 3'(k);
              end
            end
        dxf   = pl[p].face ? (int'(pl[q].x) - int'(pl[p].x)) : (int'(pl[p].x) - int'(pl[q].x));
        horiz = (dxf >= -BODY_HW && dxf - BODY_HW <= int'(A[p].reach)) ||
                (A[p].back && dxf < 0 && -dxf - BODY_HW <= int'(A[p].reach));
        blo   = int'(pl[p].h) + int'(A[p].lo);
        bhi   = int'(pl[p].h) + int'(A[p].hi);
        qlo   = int'(pl[q].h);
        qhi   = int'(pl[q].h) + hurt_top(pl[q].st);
        vert  = (blo <= qhi) && (bhi >= qlo);
        mhit[p] = act && (pl[p].hitk <= {1'b0, mk_idx[p]}) && horiz && vert && (pl[q].st != S_KO);
        mblk[p] = mhit[p] && (pl[q].st == S_BLOCK) && (pl[p].akind != K_ULT) &&
                  (pl[q].face == (pl[p].x > pl[q].x));

        // damage of this hit
        case (pl[p].ch)
          C_LFSR:    mdmg[p] = 4 + int'(pl[p].rbits[2:0]) + int'(pl[p].rbits[3]);   // 4..12
          C_COUNTER: mdmg[p] = int'(A[p].dmg) + int'(pl[p].cnt);
          default:   mdmg[p] = int'(A[p].dmg);
        endcase

        if (mhit[p] && !mblk[p]) begin
          dmg_in[q]  += mdmg[p];
          stun_in[q]  = int'(A[p].stun);
          kb_in[q]    = (pl[q].x >= pl[p].x) ? int'(A[p].kb) : (0 - int'(A[p].kb));
          got[q]      = 1'b1;
          ult_in[q]   = (pl[p].akind == K_ULT);
          land[p]     = 1'b1;
          heal[p]     = (pl[p].ch == C_ALU) && (pl[p].akind == K_C1);
          steal[p]    = (pl[p].ch == C_ALU) && (pl[p].akind == K_C2);
        end else if (mblk[p]) begin
          blk_any[q]  = 1'b1;
          push_in[q]  = (pl[q].x >= pl[p].x) ? 6 : -6;
        end
      end

      // projectiles
      for (int i = 0; i < 16; i++) begin : proj_hits
        int  o, q, dx, d;
        logic hurt, live;
        o    = i >> 3;
        q    = 1 - o;
        live = pj[i].on && (pj[i].kind != PR_BOMB) &&
               !((pj[i].kind == PR_BOOM) && (pj[i].t != 8'd0)) && (pl[q].st != S_KO);
        dx   = int'(pj[i].x) - int'(pl[q].x);
        if (dx < 0) dx = -dx;
        hurt = live && (dx <= p_hw(pj[i].kind) + BODY_HW) &&
               (int'(pj[i].h) - p_hh(pj[i].kind) <= int'(pl[q].h) + hurt_top(pl[q].st)) &&
               (int'(pj[i].h) + p_hh(pj[i].kind) >= int'(pl[q].h));
        if (hurt) begin
          phit[i] = 1'b1;
          if (!pj[i].ult && pj[i].vx != 6'sd0 && pl[q].st == S_BLOCK &&
              pl[q].face == (int'(pj[i].x) > int'(pl[q].x))) begin
            pblk[i]    = 1'b1;
            blk_any[q] = 1'b1;
            push_in[q] = (pj[i].vx > 0) ? 4 : -4;
          end else begin
            d = int'(pj[i].dmg);
            if (pl[o].ch == C_MEALY && attacking(pl[q].st)) d = 2 * d;   // Mealy: output depends on input
            dmg_in[q]  += d;
            if (int'(pj[i].stun) > stun_in[q]) stun_in[q] = int'(pj[i].stun);
            kb_in[q]    = (pj[i].vx > 0) ? 6 : (pj[i].vx < 0) ? -6 :
                          ((int'(pl[q].x) >= int'(pj[i].x)) ? 6 : -6);
            got[q]      = 1'b1;
            ult_in[q]   = ult_in[q] | pj[i].ult;
            lock_in[q]  = lock_in[q] | (pj[i].kind == PR_RING);
            land[o]     = 1'b1;
          end
        end
      end
    end
  end

  // Projectile spawns (at most one per fighter per frame)
  logic  spawn  [2];
  proj_t sproj  [2];
  int    sslot  [2];

  always_comb begin
    for (int p = 0; p < 2; p++) begin : spawns
      int q, dir, t, kk;
      q        = 1 - p;
      dir      = pl[p].face ? 1 : -1;
      t        = int'(pl[p].tmr);
      spawn[p] = 1'b0;
      sproj[p] = '0;
      sproj[p].on   = 1'b1;
      sproj[p].bit1 = lfsr[p];
      sproj[p].dmg  = A[p].dmg;
      sproj[p].stun = A[p].stun;
      sproj[p].ult  = (pl[p].akind == K_ULT);

      if (swing[p] && A[p].proj != PR_NONE && t == int'(A[p].hit)) begin
        spawn[p]      = 1'b1;
        sproj[p].kind = A[p].proj;
        sproj[p].x    = 11'(int'(pl[p].x) + dir * 30);
        sproj[p].h    = 10'(int'(pl[p].h) + int'(A[p].ph));
        sproj[p].vx   = 6'(dir * int'(A[p].pvx));
        sproj[p].vy   = A[p].pvy;
        if (A[p].proj == PR_NUM) begin                          // OVERFLOW fires BACKWARD, wraps, hits from behind
          sproj[p].x  = 11'(int'(pl[p].x) - dir * 30);
          sproj[p].vx = 6'(-dir * int'(A[p].pvx));
        end
        if (pl[p].ch == C_LFSR)                                 // random bit damage 4..8
          sproj[p].dmg = 6'(4 + int'(pl[p].rbits[1:0]) + int'(pl[p].rbits[4]));
      end else if (pl[p].st == S_ULT) begin
        case (pl[p].ch)
          C_FF:                                                 // a sandal on every clock edge
            if (t == 16 || t == 30 || t == 44 || t == 58 || t == 72 || t == 86) begin
              spawn[p]      = 1'b1;
              sproj[p].kind = PR_SANDAL;
              sproj[p].x    = 11'(int'(pl[q].x) + int'(lfsr[3:0]) - 8);
              sproj[p].h    = 10'd300;
              sproj[p].vy   = -6'sd8;
            end
          C_LFSR:                                               // 10 bits rain around the foe
            for (kk = 0; kk < 10; kk++)
              if (t == 12 + 7 * kk) begin
                spawn[p]      = 1'b1;
                sproj[p].kind = PR_BIT;
                sproj[p].x    = 11'(int'(pl[q].x) + int'(lfsr[5:0]) - 32);
                sproj[p].h    = 10'd320;
                sproj[p].vy   = -6'sd7;
              end
          C_COUNTER:                                            // 3-2-1 bomb over the foe
            if (t == 10) begin
              spawn[p]      = 1'b1;
              sproj[p].kind = PR_BOMB;
              sproj[p].x    = 11'(pl[q].x);
              sproj[p].h    = 10'd150;
              sproj[p].dmg  = 6'(8 + 4 * int'(pl[p].cnt));
            end
          default: ;
        endcase
      end

      // first free slot of this fighter
      sslot[p] = -1;
      for (int i = 7; i >= 0; i--)
        if (!pj[p * 8 + i].on) sslot[p] = p * 8 + i;
      if (sslot[p] < 0) spawn[p] = 1'b0;
    end
  end

  // Screen shake: AND's ALL ONES slam and Counter's explosion
  always_comb begin
    shake = 4'sd0;
    for (int p = 0; p < 2; p++)
      if (pl[p].st == S_ULT && pl[p].ch == C_AND && pl[p].tmr >= 8'd44 && pl[p].tmr < 8'd62)
        shake = pl[p].tmr[1] ? 4'sd4 : -4'sd4;
    for (int i = 0; i < 16; i++)
      if (pj[i].on && pj[i].kind == PR_BOOM && pj[i].t < 8'd10)
        shake = pj[i].t[1] ? 4'sd3 : -4'sd3;
  end

  // Per-frame update
  function automatic int clampi(input int v, lo, hi);
    return (v < lo) ? lo : (v > hi) ? hi : v;
  endfunction

  always_ff @(posedge clk) begin
    if (rst) begin
      gstate <= G_SELECT;
      gtimer <= '0;
      fcnt   <= '0;
      round  <= 3'd1;
      secs   <= 6'(ROUND_SECS);
      sub    <= '0;
      end_time <= 1'b0;
      rwin   <= 2'd0;
      prev   <= '0;
      rum[0] <= '0; rum[1] <= '0;
      pj     <= '0;
      for (int p = 0; p < 2; p++) begin
        pl[p]       <= '0;
        pl[p].ch    <= (p == 0) ? C_AND : C_OR;
        pl[p].x     <= (p == 0) ? 10'd170 : 10'd470;
        pl[p].face  <= (p == 0);
        pl[p].hp    <= 7'(HP_MAX);
        pl[p].rbits <= (p == 0) ? 8'hB5 : 8'h3C;
      end
    end else if (tick) begin : frame
      player_t P [2];
      player_t Q;
      proj_t   J;
      logic [6:0] ed;
      int      nx, nh, nvy, dir, sp, mt, q;
      logic    end_now;

      fcnt <= fcnt + 8'd1;
      if (gtimer != 9'h1FF) gtimer <= gtimer + 9'd1;
      prev <= in;
      for (int p = 0; p < 2; p++) if (rum[p] != 0) rum[p] <= rum[p] - 7'd1;

      for (int p = 0; p < 2; p++) begin
        P[p] = pl[p];
        // every fighter's own 8-bit LFSR shifts every 4 frames (x^8+x^6+x^5+x^4+1)
        if (fcnt[1:0] == 2'b00)
          P[p].rbits = {P[p].rbits[6:0], P[p].rbits[7] ^ P[p].rbits[5] ^ P[p].rbits[4] ^ P[p].rbits[3]};
        if (P[p].flash != 0) P[p].flash = P[p].flash - 4'd1;
      end

      case (gstate)
        // character select
        G_SELECT: begin
          for (int p = 0; p < 2; p++) begin
            ed = in[p] & ~prev[p];
            P[p].st  = P[p].ready ? S_WIN : S_IDLE;
            P[p].tmr = P[p].tmr + 8'd1;
            P[p].x   = (p == 0) ? 10'd170 : 10'd470;
            P[p].face = (p == 0);
            if (!P[p].ready) begin
              if (ed[B_LEFT])  P[p].ch = char_t'(P[p].ch - 3'd1);
              if (ed[B_RIGHT]) P[p].ch = char_t'(P[p].ch + 3'd1);
              if (ed[B_ATK])   begin P[p].ready = 1'b1; P[p].tmr = '0; end
            end else if (ed[B_BLK]) P[p].ready = 1'b0;
          end
          if (P[0].ready && P[1].ready) begin
            gstate <= G_INTRO;
            gtimer <= '0;
            round  <= 3'd1;
            for (int p = 0; p < 2; p++) begin
              begin P[p].st = S_IDLE; P[p].tmr = '0; P[p].akind = '0; P[p].step = '0; P[p].queued = 1'b0; P[p].hitk = '0; P[p].x = 10'((p == 0) ? 200 : 440); P[p].h = '0; P[p].vy = '0; P[p].face = (p == 0); P[p].moving = 1'b0; P[p].hp = 7'(HP_MAX); P[p].cnt = '0; P[p].stun = '0; P[p].flash = '0; P[p].used_air = 1'b0; end
              P[p].wins = '0; P[p].meter = '0; P[p].ready = 1'b0;
            end
            pj <= '0;
          end
        end

        // "ROUND n" / "FIGHT!"
        G_INTRO: begin
          for (int p = 0; p < 2; p++) P[p].tmr = P[p].tmr + 8'd1;
          if (gtimer >= 9'(INTRO_LEN)) begin
            gstate <= G_FIGHT;
            gtimer <= '0;
            secs   <= 6'(ROUND_SECS);
            sub    <= '0;
          end
        end

        // fight
        G_FIGHT: begin
          for (int p = 0; p < 2; p++) begin
            q   = 1 - p;
            Q   = pl[q];
            ed  = in[p] & ~prev[p];
            dir = P[p].face ? 1 : -1;
            sp  = walk_speed(P[p].ch);
            P[p].moving = 1'b0;

            // meter and side effects from this frame's combat
            mt = int'(P[p].meter);
            if (land[p])  mt += 8;
            if (got[p])   mt += 5;
            if (blk_any[p]) mt += 2;
            if (steal[p]) mt += 15;
            if (steal[q]) mt -= 15;
            P[p].meter = 7'(clampi(mt, 0, METER_MAX));
            if (DEBUG_FULL_METER && P[p].st != S_ULT) P[p].meter = 7'(METER_MAX);
            if (heal[p]) P[p].hp = 7'(clampi(int'(P[p].hp) + 4, 0, HP_MAX));
            if (land[p] && P[p].ch == C_COUNTER && P[p].st != S_ULT && P[p].cnt < 4'd9)
              P[p].cnt = P[p].cnt + 4'd1;
            if (spawn[p] && sproj[p].kind == PR_BOMB) P[p].cnt = '0;  // the count is spent
            if (mhit[p]) P[p].hitk = {1'b0, mk_idx[p]} + 4'd1;       // this hit of the swing is used up

            if (got[p]) begin
              // took a hit
              P[p].hp    = 7'(clampi(int'(P[p].hp) - dmg_in[p], 0, HP_MAX));
              P[p].flash = 4'd8;
              if (P[p].ch == C_COUNTER) P[p].cnt = '0;
              if (P[p].st != S_ULT) begin                     // ults have armor
                P[p].step = '0; P[p].queued = 1'b0; P[p].tmr = '0;
                if (lock_in[p]) begin
                  P[p].st = S_LOCKED; P[p].stun = 7'd90;
                end else begin
                  P[p].st   = S_STUN;
                  P[p].stun = 7'(clampi(stun_in[p], 8, 120));
                  P[p].x    = 10'(clampi(int'(P[p].x) + kb_in[p], WALL_L, WALL_R));
                end
              end
              rum[p] <= ult_in[p] ? 7'd45 : 7'd10;
            end else begin
              if (blk_any[p])
                P[p].x = 10'(clampi(int'(P[p].x) + push_in[p], WALL_L, WALL_R));

              // this fighter's own state machine
              case (P[p].st)
                S_IDLE: begin
                  if (Q.x != P[p].x) P[p].face = (Q.x > P[p].x);
                  if (in[p][B_ULT] && !prev[p][B_ULT] && P[p].meter == 7'(METER_MAX)) begin
                    begin P[p].st = S_ULT; P[p].akind = K_ULT; P[p].tmr = '0; P[p].hitk = '0; P[p].queued = 1'b0; end
                    P[p].meter = '0;
                    if (P[p].ch == C_ALU) P[p].hp = 7'(clampi(int'(P[p].hp) - 6, 1, HP_MAX)); // overflow costs HP
                  end else if (ed[B_UP]) begin
                    P[p].st = S_AIR; P[p].tmr = '0; P[p].vy = 6'(JUMP_V); P[p].used_air = 1'b0;
                  end else if (in[p][B_DOWN]) begin
                    P[p].st = S_DUCK; P[p].tmr = '0;
                  end else if (ed[B_ATK]) begin
                    begin P[p].st = S_ATTACK; P[p].akind = K_C0; P[p].tmr = '0; P[p].hitk = '0; P[p].queued = 1'b0; end
                    P[p].step = '0;
                  end else if (in[p][B_BLK]) begin
                    P[p].st = S_BLOCK; P[p].tmr = '0;
                  end else begin
                    P[p].tmr = P[p].tmr + 8'd1;
                    nx = int'(P[p].x);
                    if (in[p][B_LEFT])       nx = nx - sp;
                    else if (in[p][B_RIGHT]) nx = nx + sp;
                    nx = clampi(nx, WALL_L, WALL_R);
                    if (nx != int'(P[p].x)) begin
                      // don't walk into the other fighter (unless one of you is high up)
                      if (!((nx - int'(Q.x) < MIN_GAP) && (int'(Q.x) - nx < MIN_GAP) &&
                            (Q.h < 8'd60) && ((nx > int'(P[p].x)) == (Q.x > P[p].x)))) begin
                        P[p].x = 10'(nx);
                        P[p].moving = 1'b1;
                      end
                    end
                  end
                end

                S_ATTACK: begin
                  if (ed[B_ATK] && P[p].tmr >= A[p].hit) P[p].queued = 1'b1;   // buffer the next hit
                  if (P[p].tmr + 8'd1 >= A[p].len) begin
                    if (P[p].queued && P[p].step < max_step(P[p].ch)) begin
                      P[p].step = P[p].step + 2'd1;
                      begin P[p].st = S_ATTACK; P[p].akind = 3'(P[p].step); P[p].tmr = '0; P[p].hitk = '0; P[p].queued = 1'b0; end
                    end else begin
                      P[p].st = S_IDLE; P[p].tmr = '0; P[p].step = '0; P[p].queued = 1'b0;
                    end
                  end else
                    P[p].tmr = P[p].tmr + 8'd1;
                end

                S_AIR, S_AIRATK: begin
                  P[p].tmr = P[p].tmr + 8'd1;
                  // air control
                  nx = int'(P[p].x);
                  if (in[p][B_LEFT])       nx = nx - sp;
                  else if (in[p][B_RIGHT]) nx = nx + sp;
                  if (P[p].st == S_AIRATK && dives(P[p].ch) && P[p].tmr >= A[p].hit)
                    nx = nx + dir * 3;                         // dive forward
                  P[p].x = 10'(clampi(nx, WALL_L, WALL_R));
                  if (P[p].st == S_AIR && ed[B_ATK] && !P[p].used_air) begin
                    begin P[p].st = S_AIRATK; P[p].akind = K_AIR; P[p].tmr = '0; P[p].hitk = '0; P[p].queued = 1'b0; end
                    P[p].used_air = 1'b1;
                  end
                  // gravity (divers drop faster once the attack is out)
                  nvy = int'(P[p].vy) - 1;
                  if (P[p].st == S_AIRATK && dives(P[p].ch) && P[p].tmr >= A[p].hit && nvy > -6) nvy = -6;
                  if (nvy < -12) nvy = -12;
                  nh = int'(P[p].h) + int'(P[p].vy);
                  if (nh <= 0) begin                           // landed
                    P[p].h = '0; P[p].vy = '0; P[p].st = S_IDLE; P[p].tmr = '0;
                  end else begin
                    P[p].h = 8'(nh); P[p].vy = 6'(nvy);
                  end
                end

                S_DUCK: begin
                  P[p].tmr = P[p].tmr + 8'd1;
                  if (Q.x != P[p].x) P[p].face = (Q.x > P[p].x);
                  if (!in[p][B_DOWN])  begin P[p].st = S_IDLE; P[p].tmr = '0; end
                  else if (ed[B_ATK])  begin P[p].st = S_DUCKATK; P[p].akind = K_DUCK; P[p].tmr = '0; P[p].hitk = '0; P[p].queued = 1'b0; end
                end

                S_DUCKATK: begin
                  if (P[p].tmr + 8'd1 >= A[p].len) begin
                    P[p].st = in[p][B_DOWN] ? S_DUCK : S_IDLE; P[p].tmr = '0;
                  end else
                    P[p].tmr = P[p].tmr + 8'd1;
                end

                S_BLOCK: begin
                  P[p].tmr = P[p].tmr + 8'd1;
                  if (Q.x != P[p].x) P[p].face = (Q.x > P[p].x);
                  if (!in[p][B_BLK]) begin P[p].st = S_IDLE; P[p].tmr = '0; end
                end

                S_STUN: begin
                  P[p].tmr = P[p].tmr + 8'd1;
                  if (P[p].h != 0) begin                       // knocked out of the air: fall
                    nh = int'(P[p].h) - 6;
                    P[p].h = (nh < 0) ? 8'd0 : 8'(nh);
                  end
                  if (P[p].tmr >= 8'(P[p].stun) && P[p].h == 0) begin
                    P[p].st = S_IDLE; P[p].tmr = '0;
                  end
                end

                S_LOCKED: begin                                // frozen in place (even mid-air)
                  P[p].tmr = P[p].tmr + 8'd1;
                  if (P[p].tmr >= 8'(P[p].stun)) begin
                    P[p].st = (P[p].h != 0) ? S_AIR : S_IDLE; P[p].tmr = '0; P[p].vy = '0;
                  end
                end

                S_ULT: begin
                  if (P[p].tmr + 8'd1 >= A[p].len) begin
                    P[p].st = S_IDLE; P[p].tmr = '0;
                  end else
                    P[p].tmr = P[p].tmr + 8'd1;
                end

                default: P[p].tmr = P[p].tmr + 8'd1;
              endcase
            end
          end

          // keep the two bodies apart
          if (P[0].h < 8'd60 && P[1].h < 8'd60) begin : separate
            int gap, need;
            gap = int'(P[1].x) - int'(P[0].x);
            if (gap < 0) gap = -gap;
            if (gap < MIN_GAP) begin
              need = (MIN_GAP - gap + 1) / 2;
              if (P[0].x <= P[1].x) begin
                P[0].x = 10'(clampi(int'(P[0].x) - need, WALL_L, WALL_R));
                P[1].x = 10'(clampi(int'(P[1].x) + need, WALL_L, WALL_R));
              end else begin
                P[0].x = 10'(clampi(int'(P[0].x) + need, WALL_L, WALL_R));
                P[1].x = 10'(clampi(int'(P[1].x) - need, WALL_L, WALL_R));
              end
            end
          end

          // round clock
          if (sub == 6'd59) begin
            sub <= '0;
            if (secs != 0) secs <= secs - 6'd1;
          end else
            sub <= sub + 6'd1;

          // round over?
          end_now = (P[0].hp == 0) || (P[1].hp == 0) || (secs == 0);
          if (end_now) begin
            gstate   <= G_ROUNDEND;
            gtimer   <= '0;
            end_time <= (P[0].hp != 0) && (P[1].hp != 0);
            if (P[0].hp > P[1].hp) begin
              rwin <= 2'd0; P[0].wins = P[0].wins + 2'd1;
              P[0].st = S_WIN; P[1].st = (P[1].hp == 0) ? S_KO : S_STUN;
            end else if (P[1].hp > P[0].hp) begin
              rwin <= 2'd1; P[1].wins = P[1].wins + 2'd1;
              P[1].st = S_WIN; P[0].st = (P[0].hp == 0) ? S_KO : S_STUN;
            end else begin
              rwin <= 2'd2;                                    // draw: nobody scores
              P[0].st = (P[0].hp == 0) ? S_KO : S_STUN;
              P[1].st = (P[1].hp == 0) ? S_KO : S_STUN;
            end
            P[0].tmr = '0; P[1].tmr = '0;
            P[0].stun = 7'd127; P[1].stun = 7'd127;
          end
        end

        // "K.O." / "TIME"
        G_ROUNDEND: begin
          for (int p = 0; p < 2; p++) begin
            P[p].tmr = P[p].tmr + 8'd1;
            if (P[p].h != 0) begin                             // drop anyone still in the air
              nh = int'(P[p].h) - 6;
              P[p].h = (nh < 0) ? 8'd0 : 8'(nh);
            end
          end
          if (gtimer >= 9'(END_LEN)) begin
            gtimer <= '0;
            pj     <= '0;
            if (P[0].wins == 2'd2 || P[1].wins == 2'd2) begin
              gstate <= G_MATCHEND;
              rwin   <= (P[0].wins == 2'd2) ? 2'd0 : 2'd1;
              P[0].st = (P[0].wins == 2'd2) ? S_WIN : S_KO;
              P[1].st = (P[1].wins == 2'd2) ? S_WIN : S_KO;
            end else begin
              gstate <= G_INTRO;
              round  <= round + 3'd1;
              for (int p = 0; p < 2; p++) begin P[p].st = S_IDLE; P[p].tmr = '0; P[p].akind = '0; P[p].step = '0; P[p].queued = 1'b0; P[p].hitk = '0; P[p].x = 10'((p == 0) ? 200 : 440); P[p].h = '0; P[p].vy = '0; P[p].face = (p == 0); P[p].moving = 1'b0; P[p].hp = 7'(HP_MAX); P[p].cnt = '0; P[p].stun = '0; P[p].flash = '0; P[p].used_air = 1'b0; end
            end
          end
        end

        // "P1 WINS"
        default: begin  // G_MATCHEND
          for (int p = 0; p < 2; p++) P[p].tmr = P[p].tmr + 8'd1;
          if (gtimer >= 9'd90 && ((in[0][B_ATK] && !prev[0][B_ATK]) ||
                                  (in[1][B_ATK] && !prev[1][B_ATK]))) begin
            gstate <= G_SELECT;
            gtimer <= '0;
            for (int p = 0; p < 2; p++) begin
              begin P[p].st = S_IDLE; P[p].tmr = '0; P[p].akind = '0; P[p].step = '0; P[p].queued = 1'b0; P[p].hitk = '0; P[p].x = 10'((p == 0) ? 170 : 470); P[p].h = '0; P[p].vy = '0; P[p].face = (p == 0); P[p].moving = 1'b0; P[p].hp = 7'(HP_MAX); P[p].cnt = '0; P[p].stun = '0; P[p].flash = '0; P[p].used_air = 1'b0; end
              P[p].ready = 1'b0;
            end
          end
        end
      endcase

      pl[0] <= P[0];
      pl[1] <= P[1];

      // projectiles: move, expire, spawn
      if (gstate == G_FIGHT || gstate == G_ROUNDEND) begin
        for (int i = 0; i < 16; i++) begin : proj_move
          int tq;
          J  = pj[i];
          tq = 1 - (i >> 3);
          if (J.on) begin
            if (phit[i] && J.kind != PR_BOOM) J.on = 1'b0;     // used up
            J.t = J.t + 8'd1;
            case (J.kind)
              PR_BOMB: begin                                   // follows the target, 3-2-1 ...
                J.x = 11'(pl[tq].x);
                if (J.t == 8'd90) begin J.kind = PR_BOOM; J.t = '0; J.h = 10'd40; end
              end
              PR_BOOM: if (J.t == 8'd16) J.on = 1'b0;
              PR_NUM: begin                                    // OVERFLOW wraps around the screen
                J.x = J.x + 11'(J.vx);
                if (J.x > 11'sd700)  J.x = -11'sd60;
                if (J.x < -11'sd60)  J.x = 11'sd700;
                if (J.t == 8'd170) J.on = 1'b0;
              end
              default: begin
                J.x = J.x + 11'(J.vx);
                J.h = J.h + 10'(J.vy);
                if (J.x < -11'sd60 || J.x > 11'sd700) J.on = 1'b0;
                if (J.h < 10'sd4 && J.vy < 0) J.on = 1'b0;     // hit the ground
                if (J.t == 8'd200) J.on = 1'b0;
              end
            endcase
          end
          if (gstate == G_ROUNDEND && gtimer >= 9'(END_LEN)) J = '0;   // clear the stage for the next round
          if (gstate == G_FIGHT) begin
            if (spawn[0] && sslot[0] == i) J = sproj[0];
            if (spawn[1] && sslot[1] == i) J = sproj[1];
          end
          pj[i] <= J;
        end
      end
    end
  end

endmodule
