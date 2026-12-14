// fighter_art.sv - draws one fighter (used twice, for P1 and P2).
//
// Each fighter is a puppet made of simple shapes (circles and boxes with
// light and dark shading): back arm, back leg, body (the logic symbol),
// head, front leg, front arm. Arms and legs are chains of circles.
//
// Stage 1 (pose): from the fighter's state and timer, work out where the
//   body, head, fists and feet go. Registered, changes once per frame.
// Stage 2 (pixel): is this pixel on one of the parts, and what color is it?
//
// Local coordinates: u = pixels in front of the fighter (it faces +u),
//                    v = pixels above its feet.

module fighter_art import kk_pkg::*; (
  input  logic        clk,
  input  player_t     P,
  input  logic [7:0]  fcnt,
  input  logic signed [11:0] sx, sy,     // screen pixel
  output logic        on,
  output logic [23:0] col
);
  import kk_draw_pkg::*;

  // colors: light (front / lit), dark (back / shade), accent
  logic [23:0] cL, cD, cA;
  always_comb
    case (P.ch)
      C_AND:     begin cL = 24'h4F86E8; cD = 24'h2C56B0; cA = 24'hFFE45A; end
      C_OR:      begin cL = 24'hF29A38; cD = 24'hB8661A; cA = 24'hFFF0C0; end
      C_MEALY:   begin cL = 24'hA86BD8; cD = 24'h6E3FA0; cA = 24'hFFFFFF; end
      C_MOORE:   begin cL = 24'h5CC46A; cD = 24'h2F8A3E; cA = 24'hFFF07A; end
      C_FF:      begin cL = 24'h3EC1C9; cD = 24'h1E8189; cA = 24'hFF6FAE; end
      C_LFSR:    begin cL = 24'hE8D24A; cD = 24'hA8931E; cA = 24'hFFF7A0; end
      C_ALU:     begin cL = 24'hE85A5A; cD = 24'hA82E36; cA = 24'hFFFFFF; end
      default:   begin cL = 24'hB8C0CC; cD = 24'h6E7686; cA = 24'hFF3B30; end
    endcase

  // Stage 1: the pose
  typedef struct packed {
    logic signed [8:0] tx, ty;     // torso center
    logic signed [8:0] hx, hy;     // head center
    logic signed [8:0] ffx, ffy;   // front fist
    logic signed [8:0] bfx, bfy;   // back fist
    logic signed [8:0] fkx, fky;   // front foot
    logic signed [8:0] bkx, bky;   // back foot
    logic [4:0]        fr;         // fist radius
    logic              spin;       // drawn mirrored (spinning)
    logic              ghost;      // OR flurry after-images
    logic              glow;       // hands glow (charging)
    logic              charge;     // AND: input pins lit "1 1"
  } pose_t;

  function automatic int fist_r(input char_t c);
    case (c)
      C_AND:          return 9;
      C_ALU:          return 8;
      C_MOORE, C_LFSR, C_COUNTER: return 7;
      default:        return 6;
    endcase
  endfunction

  function automatic pose_t pose_of(input player_t p, input logic [7:0] fc);
    logic signed [8:0] o_tx, o_ty, o_hx, o_hy, o_ffx, o_ffy, o_bfx, o_bfy, o_fkx, o_fky, o_bkx, o_bky;
    logic [4:0] o_fr;
    logic o_spin, o_ghost, o_glow, o_charge;
    atk_t    a;
    int      t, h, sw, bob;
    logic    wind, strike;
    a   = atk_info(p.ch, p.akind);
    t   = int'(p.tmr);
    h   = int'(a.hit);
    wind   = (t < h - 1);
    strike = (t >= h - 1) && (t < h + 7);
    bob = fc[5] ? 1 : 0;
    sw  = (fc[3] ? (15 - int'(fc[3:0])) : int'(fc[3:0])) * 2 - 8;   // walk swing -8..6

    // standing guard
    o_tx = 9'sd0;  o_ty = 9'(52 + bob);  o_hx = 9'sd2;  o_hy = 9'(82 + bob);
    o_ffx = 9'sd20; o_ffy = 9'(60 + bob); o_bfx = 9'sd12; o_bfy = 9'(66 + bob);
    o_fkx = 9'sd10; o_fky = 9'sd4;        o_bkx = -9'sd10; o_bky = 9'sd4;
    o_fr = 5'(fist_r(p.ch));
    o_spin = 1'b0; o_ghost = 1'b0; o_glow = 1'b0; o_charge = 1'b0;

    // base body position for the state
    case (p.st)
      S_IDLE:
        if (p.moving) begin
          o_ty = 9'sd52; o_hy = 9'sd82;
          o_fkx = 9'(10 + sw);  o_bkx = 9'(-10 - sw);
          o_fky = 9'((sw > 2) ? 8 : 4); o_bky = 9'((sw < -2) ? 8 : 4);
          o_ffy = 9'sd60; o_bfy = 9'sd66;
          o_ffx = 9'(20 - sw / 2); o_bfx = 9'(12 + sw / 2);
        end
      S_DUCK, S_DUCKATK: begin
        o_ty = 9'sd30; o_hy = 9'sd58; o_hx = 9'sd6;
        o_ffx = 9'sd18; o_ffy = 9'sd38; o_bfx = 9'sd12; o_bfy = 9'sd44;
        o_fkx = 9'sd16; o_bkx = -9'sd14;
      end
      S_BLOCK: begin
        o_ty = 9'sd50; o_hy = 9'sd79; o_hx = 9'sd0;
        o_ffx = 9'sd16; o_ffy = 9'sd76; o_bfx = 9'sd14; o_bfy = 9'sd66;
        o_fkx = 9'sd12; o_bkx = -9'sd12;
      end
      S_AIR, S_AIRATK: begin
        o_ty = 9'sd56; o_hy = 9'sd86;
        o_ffx = 9'sd14; o_ffy = 9'sd72; o_bfx = -9'sd6; o_bfy = 9'sd70;
        o_fkx = 9'sd10; o_fky = 9'sd26; o_bkx = -9'sd8; o_bky = 9'sd22;
      end
      S_STUN, S_LOCKED: begin
        o_tx = -9'sd4; o_ty = 9'sd50; o_hx = -9'sd8; o_hy = 9'sd78;
        o_ffx = -9'sd2; o_ffy = 9'sd66; o_bfx = -9'sd14; o_bfy = 9'sd58;
        o_fkx = 9'sd12; o_bkx = -9'sd12;
        if (p.st == S_STUN && p.tmr[2]) begin o_hx = -9'sd10; o_hy = 9'sd77; end
      end
      S_KO: begin
        o_tx = -9'sd14; o_ty = 9'sd18; o_hx = -9'sd40; o_hy = 9'sd14;
        o_ffx = 9'sd14; o_ffy = 9'sd8; o_bfx = -9'sd26; o_bfy = 9'sd6;
        o_fkx = 9'sd26; o_fky = 9'sd6; o_bkx = 9'sd18; o_bky = 9'sd4;
      end
      S_WIN: begin
        o_ffx = 9'sd8;  o_ffy = 9'(104 + bob * 3); o_bfx = -9'sd8; o_bfy = 9'(100 + bob * 3);
      end
      default: ;
    endcase

    // the moves: every fighter and every move has its own animation
    if (p.st == S_ATTACK || p.st == S_AIRATK || p.st == S_DUCKATK || p.st == S_ULT) begin
      case (p.ch)
        // AND: slow, heavy, two inputs
        C_AND: case (p.akind)
          K_C0:  if (wind) o_ffx = 9'sd6;  else if (strike) begin o_ffx = 9'sd46; o_ffy = 9'sd62; o_tx = 9'sd3; end
          K_C1:  if (wind) o_bfx = 9'sd0;  else if (strike) begin o_bfx = 9'sd46; o_bfy = 9'sd64; o_ffx = 9'sd14; o_ffy = 9'sd68; o_tx = 9'sd3; end
          K_C2:  if (wind) begin o_ffx = 9'sd8; o_ffy = 9'sd98; o_bfx = 9'sd2; o_bfy = 9'sd96; o_ty = 9'sd55; end
                 else if (strike) begin o_ffx = 9'sd50; o_ffy = 9'sd42; o_bfx = 9'sd44; o_bfy = 9'sd50;
                                        o_tx = 9'sd5; o_ty = 9'sd48; o_fr = 5'd12; end
          K_AIR: if (wind) begin o_ffx = 9'sd10; o_ffy = 9'sd92; o_bfx = 9'sd4; o_bfy = 9'sd90; end
                 else begin o_ffx = 9'sd26; o_ffy = -9'sd4; o_bfx = 9'sd18; o_bfy = 9'sd2; o_fr = 5'd11; end
          K_DUCK: if (wind) begin o_ffx = 9'sd14; o_ffy = 9'sd16; o_bfx = 9'sd8; o_bfy = 9'sd14; end
                  else if (strike) begin o_ffx = 9'sd36; o_ffy = 9'sd62; o_bfx = 9'sd30; o_bfy = 9'sd56; end
          default: if (t < 44) begin                                  // ALL ONES: charge
                     o_ffx = 9'sd6; o_ffy = 9'(104 + (t[1] ? 2 : 0)); o_bfx = -9'sd4; o_bfy = 9'(102 + (t[1] ? 0 : 2));
                     o_ty = 9'sd54; o_charge = 1'b1;
                   end else if (t < 60) begin                          // the slam
                     o_ffx = 9'sd64; o_ffy = 9'sd34; o_bfx = 9'sd58; o_bfy = 9'sd42;
                     o_tx = 9'sd8; o_ty = 9'sd44; o_fr = 5'd16; o_charge = 1'b1;
                   end
        endcase

        // OR: fast, either fist
        C_OR: case (p.akind)
          K_C0, K_C2: if (wind) o_ffx = 9'sd10; else if (strike) begin o_ffx = 9'sd44; o_ffy = 9'sd64; o_tx = 9'sd2; end
          K_C1, K_C3: if (wind) o_bfx = 9'sd2;  else if (strike) begin o_bfx = 9'sd44; o_bfy = 9'sd58; o_tx = 9'sd2; end
          K_AIR: if (!wind) begin o_fkx = 9'sd44; o_fky = 9'sd26; o_bkx = -9'sd6; o_bky = 9'sd30; o_ffx = 9'sd8; o_ffy = 9'sd72; end
          K_DUCK: if (t >= 4 && t < 10) begin o_ffx = 9'sd42; o_ffy = 9'sd32; end
                  else if (t >= 12 && t < 18) begin o_bfx = 9'sd42; o_bfy = 9'sd26; end
          default: if (t >= 8) begin                                  // ANY HIGH flurry
                     o_ghost = 1'b1; o_tx = 9'sd3;
                     if (t[1]) begin o_ffx = 9'sd50; o_ffy = 9'sd70; o_bfx = 9'sd20; o_bfy = 9'sd60; end
                     else      begin o_bfx = 9'sd50; o_bfy = 9'sd54; o_ffx = 9'sd20; o_ffy = 9'sd66; end
                   end else begin o_ffx = 9'sd4; o_bfx = -9'sd4; end
        endcase

        // MEALY: casts x/y bits
        C_MEALY: case (p.akind)
          K_AIR:  if (!wind) begin o_ffx = 9'sd30; o_ffy = 9'sd26; end
          K_DUCK: if (!wind) begin o_ffx = 9'sd36; o_ffy = 9'sd22; end
          K_ULT:  begin
                    o_glow = 1'b1;
                    if (wind) begin o_ffx = 9'sd14; o_ffy = 9'sd72; o_bfx = 9'sd10; o_bfy = 9'sd60; end
                    else begin o_ffx = 9'sd40; o_ffy = 9'sd70; o_bfx = 9'sd38; o_bfy = 9'sd58; o_tx = 9'sd3; end
                  end
          default: if (wind) begin o_ffx = 9'sd4; o_ffy = 9'sd72; o_glow = 1'b1; end
                   else if (strike) begin o_ffx = 9'sd40; o_ffy = 9'sd68; o_bfx = -9'sd6; o_bfy = 9'sd56; end
        endcase

        // MOORE: S0 jab, S1 kick, S2 spin
        C_MOORE: case (p.akind)
          K_C0:  if (strike) begin o_ffx = 9'sd46; o_ffy = 9'sd64; o_tx = 9'sd2; end
          K_C1:  if (strike) begin o_fkx = 9'sd48; o_fky = 9'sd54; o_bkx = -9'sd8; o_tx = -9'sd3; o_ty = 9'sd55;
                                   o_ffx = 9'sd8; o_ffy = 9'sd72; o_bfx = -9'sd12; o_bfy = 9'sd66; end
          K_C2:  if (strike || (t >= h - 4 && t < h + 10)) begin
                   o_ffx = 9'sd44; o_ffy = 9'sd62; o_bfx = -9'sd44; o_bfy = 9'sd62;
                   o_fkx = 9'sd14; o_bkx = -9'sd14; o_spin = t[1];
                 end
          K_AIR: begin o_ffx = 9'sd12; o_ffy = 9'sd62; o_bfx = -9'sd10; o_bfy = 9'sd62;     // rolls into a ball
                       o_fkx = 9'sd10; o_fky = 9'sd40; o_bkx = -9'sd10; o_bky = 9'sd40; o_spin = t[2]; end
          K_DUCK: if (strike) begin o_fkx = 9'sd58; o_fky = 9'sd6; o_bkx = -9'sd12; o_ty = 9'sd28;
                                    o_ffx = 9'sd16; o_ffy = 9'sd40; o_bfx = -9'sd12; o_bfy = 9'sd34; end
          default: begin o_ffx = 9'sd34; o_ffy = 9'sd80; o_bfx = 9'sd34; o_bfy = 9'sd44; o_glow = !wind; end
        endcase

        // FLIP-FLOP: throws its sandals
        C_FF: case (p.akind)
          K_C0:  if (wind) begin o_ffx = -9'sd12; o_ffy = 9'sd92; end
                 else if (strike) begin o_ffx = 9'sd42; o_ffy = 9'sd78; o_tx = 9'sd3; end
          K_C1:  if (wind) begin o_bfx = -9'sd14; o_bfy = 9'sd86; end
                 else if (strike) begin o_bfx = 9'sd42; o_bfy = 9'sd72; o_tx = 9'sd3; end
          K_C2:  if (strike) begin o_fkx = 9'sd48; o_fky = 9'sd54; o_bkx = -9'sd6;
                                   o_ffx = 9'sd20; o_ffy = 9'sd72; o_bfx = -9'sd22; o_bfy = 9'sd72; o_spin = t[1]; end
          K_AIR: if (!wind) begin o_ffx = 9'sd32; o_ffy = 9'sd22; end
          K_DUCK: if (!wind) begin o_ffx = 9'sd40; o_ffy = 9'sd10; end
          default: begin                                              // conducting the clock
                     o_ffx = 9'sd10; o_ffy = 9'(fc[3] ? 106 : 92); o_bfx = -9'sd10; o_bfy = 9'(fc[3] ? 92 : 106);
                   end
        endcase

        // LFSR: random hits
        C_LFSR: case (p.akind)
          K_C0:  if (strike) begin o_ffx = 9'sd46; o_ffy = 9'sd62; end
          K_C1:  if (wind) begin o_ffx = -9'sd6; o_ffy = 9'sd78; end
                 else if (strike) begin o_ffx = 9'sd36; o_ffy = 9'sd82; o_tx = 9'sd2; end
          K_C2:  if (strike) begin o_ffx = 9'sd42; o_ffy = 9'sd56; o_bfx = 9'sd42; o_bfy = 9'sd70; o_tx = 9'sd4; end
          K_AIR: if (!wind) begin o_ffx = 9'sd26; o_ffy = -9'sd2; o_bfx = 9'sd18; o_bfy = 9'sd4; end
          K_DUCK: if (!wind) begin o_ffx = 9'sd40; o_ffy = 9'sd14; end
          default: begin o_ffx = 9'sd2; o_ffy = 9'sd106; o_bfx = -9'sd8; o_bfy = 9'sd100; o_glow = fc[2]; end
        endcase

        // ALU: ADD / SUB / XOR
        C_ALU: case (p.akind)
          K_C0:  if (strike) begin o_ffx = 9'sd48; o_ffy = 9'sd62; o_fr = 5'd10; o_tx = 9'sd3; end
          K_C1:  if (strike) begin o_bfx = 9'sd42; o_bfy = 9'sd56; o_ffx = 9'sd12; o_ffy = 9'sd70; end
          K_C2:  if (strike) begin o_ffx = 9'sd40; o_ffy = 9'sd74; o_bfx = 9'sd40; o_bfy = 9'sd50; end
          K_AIR: if (!wind) begin o_ffx = 9'sd14; o_ffy = -9'sd10; o_bfx = 9'sd6; o_bfy = -9'sd6; end
          K_DUCK: if (strike) begin o_fkx = 9'sd58; o_fky = 9'sd6; o_ty = 9'sd28; end
          default: if (wind) begin o_ffx = 9'sd6; o_ffy = 9'sd70; end
                   else begin o_ffx = 9'sd36; o_ffy = 9'sd62; o_bfx = 9'sd36; o_bfy = 9'sd66; o_glow = 1'b1; end
        endcase

        // COUNTER: counts its hits
        default: case (p.akind)
          K_C0:  if (strike) begin o_ffx = 9'sd46; o_ffy = 9'sd62; end
          K_C1:  if (strike) begin o_bfx = 9'sd46; o_bfy = 9'sd58; end
          K_C2:  if (wind) begin o_ffx = 9'sd16; o_ffy = 9'sd30; o_ty = 9'sd48; end
                 else if (strike) begin o_ffx = 9'sd34; o_ffy = 9'sd98; o_ty = 9'sd56; o_hy = 9'sd86; end
          K_AIR: if (!wind) begin o_fkx = 9'sd6; o_fky = -9'sd12; o_bkx = -9'sd6; o_bky = -9'sd12;
                                  o_ffx = 9'sd14; o_ffy = 9'sd78; o_bfx = -9'sd14; o_bfy = 9'sd78; end
          K_DUCK: if (strike) begin o_fkx = 9'sd54; o_fky = 9'sd10; o_ty = 9'sd28; end
          default: begin o_ffx = 9'sd10; o_ffy = 9'sd110; o_bfx = -9'sd6; o_bfy = 9'sd70; end
        endcase
      endcase
    end
    return {o_tx, o_ty, o_hx, o_hy, o_ffx, o_ffy, o_bfx, o_bfy, o_fkx, o_fky, o_bkx, o_bky, o_fr, o_spin, o_ghost, o_glow, o_charge};
  endfunction

  // registered pose + the circle centers along each limb
  pose_t ps;
  logic signed [8:0] fa1x, fa1y, fa2x, fa2y, fa3x, fa3y;   // front arm
  logic signed [8:0] ba1x, ba1y, ba2x, ba2y, ba3x, ba3y;   // back arm
  logic signed [8:0] fl1x, fl1y, fl2x, fl2y, fl3x, fl3y;   // front leg
  logic signed [8:0] bl1x, bl1y, bl2x, bl2y, bl3x, bl3y;   // back leg

  always_ff @(posedge clk) begin : pose_reg
    pose_t n;
    logic signed [8:0] sx0, sy0, mx, my;
    n  = pose_of(P, fcnt);
    ps <= n;
    // front arm: shoulder (tx+6, ty+14) -> fist
    sx0 = n.tx + 9'sd6;  sy0 = n.ty + 9'sd14;
    mx = (sx0 + n.ffx) >>> 1; my = (sy0 + n.ffy) >>> 1;
    fa2x <= mx; fa2y <= my;
    fa1x <= (sx0 + mx) >>> 1; fa1y <= (sy0 + my) >>> 1;
    fa3x <= (mx + n.ffx) >>> 1; fa3y <= (my + n.ffy) >>> 1;
    // back arm
    sx0 = n.tx - 9'sd6;  sy0 = n.ty + 9'sd14;
    mx = (sx0 + n.bfx) >>> 1; my = (sy0 + n.bfy) >>> 1;
    ba2x <= mx; ba2y <= my;
    ba1x <= (sx0 + mx) >>> 1; ba1y <= (sy0 + my) >>> 1;
    ba3x <= (mx + n.bfx) >>> 1; ba3y <= (my + n.bfy) >>> 1;
    // front leg: hip (tx+6, ty-18) -> foot
    sx0 = n.tx + 9'sd6;  sy0 = n.ty - 9'sd18;
    mx = (sx0 + n.fkx) >>> 1; my = (sy0 + n.fky) >>> 1;
    fl2x <= mx; fl2y <= my;
    fl1x <= (sx0 + mx) >>> 1; fl1y <= (sy0 + my) >>> 1;
    fl3x <= (mx + n.fkx) >>> 1; fl3y <= (my + n.fky) >>> 1;
    // back leg
    sx0 = n.tx - 9'sd6;  sy0 = n.ty - 9'sd18;
    mx = (sx0 + n.bkx) >>> 1; my = (sy0 + n.bky) >>> 1;
    bl2x <= mx; bl2y <= my;
    bl1x <= (sx0 + mx) >>> 1; bl1y <= (sy0 + my) >>> 1;
    bl3x <= (mx + n.bkx) >>> 1; bl3y <= (my + n.bky) >>> 1;
  end

  // Stage 2: the pixel
  int  ox, oy, u, v, tu, tv;
  logic inbox;

  // chest text for MEALY / MOORE / ALU
  function automatic logic [8*3-1:0] chest_txt(input player_t p);
    logic busy;
    busy = (p.st == S_ATTACK) || (p.st == S_AIRATK) || (p.st == S_DUCKATK);
    case (p.ch)
      C_MEALY: return (p.st == S_ULT) ? "1/1" : busy ? "1/0" : "0/0";
      C_MOORE: return (p.st == S_ULT) ? "S:L" : busy ? {"S", dig(int'(p.step)), " "} : "S0 ";
      default: begin                                                  // ALU
        if (!busy) return "ALU";
        case (p.akind)
          K_C1:    return "SUB";
          K_C2:    return "XOR";
          K_AIR:   return "C:1";
          K_DUCK:  return "SHL";
          default: return "ADD";
        endcase
      end
    endcase
  endfunction

  always_comb begin : pixel
    logic        fsand, sq_head, in_t;
    logic [23:0] c, tc;
    logic        hit;
    int          frad, hu, hv, ci, hh, au, su, stu;

    ox    = int'(P.x);
    oy    = FLOOR_Y - int'(P.h);
    u     = P.face ? (int'(sx) - ox) : (ox - int'(sx));
    v     = oy - int'(sy);
    inbox = (u >= -96) && (u <= 96) && (v >= -24) && (v <= 140);
    if (ps.spin) u = 2 * int'(ps.tx) - u;            // spinning: mirror around the torso
    tu    = u - int'(ps.tx);
    tv    = v - int'(ps.ty);
    frad    = int'(ps.fr);
    fsand = (P.ch == C_FF);
    sq_head = (P.ch == C_LFSR) || (P.ch == C_ALU) || (P.ch == C_COUNTER);
    su    = P.face ? u : -u;                         // screen-oriented (for text)
    stu   = P.face ? tu : -tu;
    hu    = u - int'(ps.hx);
    hv    = v - int'(ps.hy);
    hit   = 1'b0;
    c     = 24'h000000;
    in_t  = 1'b0;
    tc    = 24'h000000;
    ci    = 0;
    hh    = 0;
    au    = 0;

    if (inbox) begin
      // front arm (top layer)
      if (circ(u, v, ps.ffx, ps.ffy, frad)) begin
        hit = 1'b1;
        c = ps.glow && fcnt[1] ? cA : (fsand && P.st == S_ATTACK && P.akind <= K_C1 && int'(P.tmr) < 9) ? 24'hFF6FAE : cL;
      end else if (circ(u, v, fa3x, fa3y, 4) || circ(u, v, fa2x, fa2y, 4) || circ(u, v, fa1x, fa1y, 4)) begin
        hit = 1'b1; c = cL;
      end
      // OR flurry after-images
      else if (ps.ghost && (circ(u, v, ps.ffx - 14, ps.ffy + 8, frad) || circ(u, v, ps.bfx - 14, ps.bfy - 8, frad) ||
                            circ(u, v, ps.ffx - 26, ps.ffy - 4, frad - 1))) begin
        hit = 1'b1; c = cA;
      end
      // front leg
      else if (fsand && box(u, v, ps.fkx - 10, ps.fky - 5, ps.fkx + 10, ps.fky - 2)) begin
        hit = 1'b1; c = 24'hFF6FAE;                         // flip-flop sole
      end else if (circ(u, v, ps.fkx, ps.fky, 6) || circ(u, v, fl3x, fl3y, 5) ||
                   circ(u, v, fl2x, fl2y, 5) || circ(u, v, fl1x, fl1y, 5)) begin
        hit = 1'b1; c = fsand && circ(u, v, ps.fkx, ps.fky, 6) ? 24'hD94F8E : cL;
      end
      // head
      else if (sq_head ? box(hu, hv, -10, -10, 10, 10) &&
                         !(P.ch == C_ALU && hu >= -3 && hu <= 3 && hv > 5)      // ALU: notch on top
                       : circ(hu, hv, 0, 0, 11) && !(P.ch == C_AND && hv > 7)) begin  // AND: flat helmet
        hit = 1'b1;
        if (circ(hu, hv, 6, 2, 2))                     c = cA;                    // eye
        else if (hv >= -1 && hv <= 4 && hu >= -3)      c = 24'h1A1A24;            // visor
        else if (P.ch == C_FF && hv >= 5 && hv <= 7)   c = 24'hFF6FAE;            // headband
        else                                           c = (hu + hv >= 0) ? cL : cD;
      end
      // head extras
      else if (P.ch == C_OR && hv >= 9 && hv <= 22 && (hu < 0 ? -hu : hu) * 2 <= 22 - hv) begin
        hit = 1'b1; c = cL;                                  // OR: spike
      end else if (P.ch == C_MEALY && (circ(hu, hv, -6, 21, 3) || box(hu, hv, -7, 10, -6, 19))) begin
        hit = 1'b1; c = (hv > 18) ? cA : cD;                 // MEALY: antenna
      end else if (P.ch == C_MOORE && box(hu, hv, -10, 16, 10, 18)) begin
        hit = 1'b1; c = cA;                                  // MOORE: halo
      end else if (ps.charge && txt(su, -v, P.face ? int'(ps.hx) - 21 : (0 - int'(ps.hx)) - 21, -(int'(ps.hy) + 46), 1, 3, "1 1")) begin
        hit = 1'b1; c = 24'hFFE45A;                          // AND: "1 1"
      end
      // torso: the logic symbol
      else begin : torso
        tc   = (tu + tv >= 0) ? cL : cD;
        case (P.ch)
          C_AND: begin                                       // AND gate: D shape
            in_t = box(tu, tv, -16, -20, 2, 20) || (tu > 2 && circ(tu, tv, 2, 0, 20));
            if (!in_t && (box(tu, tv, -25, 6, -16, 9) || box(tu, tv, -25, -9, -16, -6))) begin
              in_t = 1'b1; tc = ps.charge ? 24'hFFF07A : 24'h303040;          // inputs A, B
            end
            if (!in_t && box(tu, tv, 22, -1, 29, 2)) begin in_t = 1'b1; tc = 24'h303040; end   // output
          end
          C_OR: begin                                        // OR gate: curved back, pointed front
            in_t = circ(tu, tv, -14, -26, 46) && circ(tu, tv, -14, 26, 46) &&
                   !circ(tu, tv, -46, 0, 34) && tu >= -24 && tv <= 22 && tv >= -22;
            if (!in_t && (box(tu, tv, -24, 6, -12, 9) || box(tu, tv, -24, -9, -12, -6))) begin
              in_t = 1'b1; tc = 24'h303040;
            end
            if (!in_t && box(tu, tv, 23, -1, 30, 2)) begin in_t = 1'b1; tc = 24'h303040; end
          end
          C_MEALY, C_MOORE: begin                            // state bubble
            in_t = circ(tu, tv, 0, 0, 21);
            if (in_t) begin
              if (!circ(tu, tv, 0, 0, 19)) tc = cD;                               // outline
              else if (P.ch == C_MOORE && !circ(tu, tv, 0, 0, 16) && circ(tu, tv, 0, 0, 17)) tc = cD; // double ring
              else if (txt(stu, -tv, -11, -3, 0, 3, chest_txt(P))) tc = cA;
            end
            if (!in_t && P.ch == C_MEALY && circ(tu, tv, -12, 24, 9) && !circ(tu, tv, -12, 24, 6) && tv > 20) begin
              in_t = 1'b1; tc = cD;                                               // self-loop x/y arc
            end
          end
          C_FF: begin                                        // D flip-flop box
            in_t = box(tu, tv, -15, -21, 15, 21);
            if (in_t) begin
              if (tu <= -15 + 7 && ((tv + 13 < 0) ? -(tv + 13) : (tv + 13)) <= tu + 15) tc = 24'h1A1A24;   // clock >
              else if (txt(stu, -tv, P.face ? -12 : 8, -16, 0, 1, "D")) tc = cA;
              else if (txt(stu, -tv, P.face ? 5 : -9, -16, 0, 1, "Q")) tc = cA;
              else if (tu <= -14 || tu >= 14 || tv <= -20 || tv >= 20) tc = cD;
            end
          end
          C_LFSR: begin                                      // 4 shift-register cells
            in_t = box(tu, tv, -12, -22, 12, 22);
            if (in_t) begin
              ci = (tv < -11) ? 0 : (tv < 0) ? 1 : (tv < 11) ? 2 : 3;
              if (tu <= -11 || tu >= 11 || tv <= -21 || tv >= 21 || tv == -11 || tv == 0 || tv == 11) tc = 24'h3A3210;
              else tc = P.rbits[ci] ? cA : cD;
            end
            if (!in_t && (circ(tu, tv, -20, 16, 5) || box(tu, tv, -20, 4, -19, 11))) begin   // XOR feedback tap
              in_t = 1'b1;
              tc = (box(tu, tv, -21, 15, -19, 17) || box(tu, tv, -24, 16, -16, 16) || box(tu, tv, -20, 12, -20, 20)) ? 24'h3A3210 : cA;
            end
          end
          C_ALU: begin                                       // ALU trapezoid with the input notch
            hh = 24 - (((tu + 16) * 5) >>> 4);
            au = (tv < 0) ? -tv : tv;
            in_t = (tu >= -16) && (tu <= 16) && (au <= hh) && !(tu + 16 < 8 - au);
            if (in_t && txt(stu, -tv, -11, -3, 0, 3, chest_txt(P))) tc = cA;
          end
          default: begin                                     // COUNTER: 7-segment display
            in_t = box(tu, tv, -15, -21, 15, 21);
            if (in_t) begin
              if (box(tu, tv, -9, -14, 9, 14)) tc = seg_on(stu, tv, P.cnt, 12, 11, 3) ? cA : 24'h22262E;
              else if (tu <= -14 || tu >= 14 || tv <= -20 || tv >= 20) tc = cD;
            end
          end
        endcase
        if (in_t) begin hit = 1'b1; c = tc; end
        // back leg and back arm (bottom layers)
        else if (fsand && box(u, v, ps.bkx - 10, ps.bky - 5, ps.bkx + 10, ps.bky - 2)) begin
          hit = 1'b1; c = 24'hD94F8E;
        end else if (circ(u, v, ps.bkx, ps.bky, 6) || circ(u, v, bl3x, bl3y, 5) ||
                     circ(u, v, bl2x, bl2y, 5) || circ(u, v, bl1x, bl1y, 5)) begin
          hit = 1'b1; c = cD;
        end else if (circ(u, v, ps.bfx, ps.bfy, frad)) begin
          hit = 1'b1; c = ps.glow && fcnt[1] ? cA : cD;
        end else if (circ(u, v, ba3x, ba3y, 4) || circ(u, v, ba2x, ba2y, 4) || circ(u, v, ba1x, ba1y, 4)) begin
          hit = 1'b1; c = cD;
        end
      end
    end

    // hit flash, locked tint
    if (hit && P.flash != 0 && fcnt[1]) c = 24'hFFFFFF;
    else if (hit && P.st == S_LOCKED)  c = mix(c, 24'h9CF0A8);
    on  = hit;
    col = c;
  end

endmodule
