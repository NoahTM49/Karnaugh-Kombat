// kk_render.sv - works out the color of every pixel: background, shadows,
// fighters, projectiles, effects, HUD and text.
//
// Two pipeline stages:
//   Stage A: work out every layer for this pixel and register it
//   Stage B: the top visible layer wins (registered output)
// The color comes out 2 clocks after (x, y), so kk_core delays the
// syncs by 2 clocks too.

module kk_render import kk_pkg::*; (
  input  logic               clk,
  input  logic [9:0]         x, y,          // pixel being drawn
  input  logic [23:0]        bg,            // background scene color at (x, y)
  input  gstate_t            gstate,
  input  logic [8:0]         gtimer,
  input  logic [7:0]         fcnt,
  input  logic [2:0]         round,
  input  logic [5:0]         secs,
  input  logic               end_time,
  input  logic [1:0]         rwin,
  input  player_t [1:0]      pl,
  input  proj_t   [15:0]     pj,
  input  logic signed [3:0]  shake,
  output logic [23:0]        rgb
);
  import kk_draw_pkg::*;

  // screen position (fighters shake, the HUD does not)
  logic signed [11:0] sx, sy, ssy;
  assign sx  = $signed({2'b00, x});
  assign sy  = $signed({2'b00, y});
  assign ssy = sy - 12'(shake);

  // fighters
  logic        f_on [2];
  logic [23:0] f_c  [2];
  fighter_art fa0 (.clk(clk), .P(pl[0]), .fcnt(fcnt), .sx(sx), .sy(ssy), .on(f_on[0]), .col(f_c[0]));
  fighter_art fa1 (.clk(clk), .P(pl[1]), .fcnt(fcnt), .sx(sx), .sy(ssy), .on(f_on[1]), .col(f_c[1]));

  // projectiles
  logic [15:0] p_on;
  logic [23:0] p_c [16];
  genvar i;
  generate
    for (i = 0; i < 16; i = i + 1) begin : g_proj
      proj_art pa (.J(pj[i]), .fcnt(fcnt), .sx(sx), .sy(ssy), .on(p_on[i]), .col(p_c[i]));
    end
  endgenerate

  // HUD, text and effects
  function automatic logic [23:0] hp_color(input logic [6:0] hp);
    return (hp > 7'd50) ? 24'h4CD964 : (hp > 7'd25) ? 24'hFFD84A : 24'hFF3B30;
  endfunction

  logic        hud_on, dim;
  logic [23:0] hud_c;

  always_comb begin : hud
    int   xi, yi, w, xc, tmp, bx0, bx1, fillw, mx0, mx1, mw;
    logic fight_hud;
    xi = int'(x);
    yi = int'(y);
    hud_on = 1'b0;
    hud_c  = 24'h000000;
    dim    = 1'b0;
    w = 0; xc = 0; tmp = 0; bx0 = 0; bx1 = 0; fillw = 0; mx0 = 0; mx1 = 0; mw = 0;
    fight_hud = (gstate != G_SELECT);

    if (gstate == G_SELECT) begin
      // character select
      if (yi >= 18 && yi <= 100) dim = 1'b1;
      if (txt(xi, yi, 86, 26, 2, 15, "KARNAUGH KOMBAT"))      begin hud_on = 1'b1; hud_c = 24'hFFD84A; end
      else if (txt(xi, yi, 89, 29, 2, 15, "KARNAUGH KOMBAT")) begin hud_on = 1'b1; hud_c = 24'h101018; end
      else if (txt(xi, yi, 171, 76, 1, 19, "SELECT YOUR FIGHTER")) begin hud_on = 1'b1; hud_c = 24'hFFFFFF; end
      for (int p = 0; p < 2; p++) begin
        xc = (p == 0) ? 170 : 470;
        if (xi >= xc - 128 && xi <= xc + 128 && yi >= 106 && yi <= 214) dim = 1'b1;
        if (txt(xi, yi, xc - 11, 112, 1, 2, (p == 0) ? "P1" : "P2")) begin
          hud_on = 1'b1; hud_c = (p == 0) ? 24'hFF6060 : 24'h60C0FF;
        end
        // name (2x), description (2x), ult (1x)
        if (!hud_on && txt(xi, yi, xc - 69, 136, 1, 9, char_name(pl[p].ch))) begin
          hud_on = 1'b1; hud_c = 24'hFFFFFF;
        end else if (!hud_on && txt(xi, yi, xc - 109, 164, 1, 14, char_desc(pl[p].ch))) begin
          hud_on = 1'b1; hud_c = 24'hFFE45A;
        end else if (!hud_on && txt(xi, yi, xc - 59, 192, 0, 4, "ULT:")) begin
          hud_on = 1'b1; hud_c = 24'h9CF0A8;
        end else if (!hud_on && txt(xi, yi, xc - 23, 192, 0, 10, ult_name(pl[p].ch))) begin
          hud_on = 1'b1; hud_c = 24'h9CF0A8;
        end else if (!hud_on && pl[p].ready && txt(xi, yi, xc - 67, 232, 2, 6, "READY!")) begin
          hud_on = 1'b1; hud_c = fcnt[3] ? 24'h4CD964 : 24'hB8FFB8;
        end else if (!hud_on && !pl[p].ready && (txt(xi, yi, xc - 120, 360, 2, 1, "<") ||
                                                 txt(xi, yi, xc + 100, 360, 2, 1, ">"))) begin
          hud_on = 1'b1; hud_c = fcnt[4] ? 24'hFFFFFF : 24'hFFD84A;
        end
      end
      if (yi >= 462) dim = 1'b1;
      if (!hud_on && txt(xi, yi, 93, 466, 0, 57, "JOYSTICK: PICK FIGHTER   ATTACK: LOCK IN   BLOCK: GO BACK")) begin
        hud_on = 1'b1; hud_c = 24'hFFFFFF;
      end
    end

    if (fight_hud) begin
      // bars
      if (yi >= 8 && yi <= 68) dim = 1'b1;
      for (int p = 0; p < 2; p++) begin
        bx0 = (p == 0) ? 20 : 360;
        bx1 = bx0 + 260;
        fillw = (int'(pl[p].hp) * 13) / 5;                  // 100 HP = 260 px
        mx0 = (p == 0) ? 20 : 420;
        mx1 = mx0 + 200;
        mw  = int'(pl[p].meter) * 2;
        if (!hud_on && box(xi, yi, bx0 - 2, 12, bx1 + 2, 34)) begin
          hud_on = 1'b1;
          if (!box(xi, yi, bx0, 14, bx1, 32)) hud_c = 24'h101018;
          else if ((p == 0 && xi < bx0 + fillw) || (p == 1 && xi > bx1 - fillw))
            hud_c = (yi < 20) ? mix(hp_color(pl[p].hp), 24'hFFFFFF) : hp_color(pl[p].hp);
          else hud_c = 24'h5A1A1A;
        end
        else if (!hud_on && box(xi, yi, mx0 - 1, 55, mx1 + 1, 64)) begin
          hud_on = 1'b1;
          if (!box(xi, yi, mx0, 56, mx1, 63)) hud_c = 24'h101018;
          else if ((p == 0 && xi < mx0 + mw) || (p == 1 && xi > mx1 - mw))
            hud_c = (pl[p].meter == 7'(METER_MAX) && fcnt[2]) ? 24'hFFFFFF : 24'h3EC1FF;
          else hud_c = 24'h1A2A3A;
        end
        else if (!hud_on && pl[p].meter == 7'(METER_MAX) &&
                 txt(xi, yi, (p == 0) ? 226 : 390, 56, 0, 3, "ULT")) begin
          hud_on = 1'b1; hud_c = fcnt[2] ? 24'hFFFFFF : 24'h3EC1FF;
        end
        else if (!hud_on && txt(xi, yi, (p == 0) ? 20 : 474, 38, 1, 9, char_name(pl[p].ch))) begin
          hud_on = 1'b1; hud_c = 24'hFFFFFF;
        end
        // round win pips
        else if (!hud_on && (circ(xi, yi, (p == 0) ? 280 : 360, 56, 6) ||
                             circ(xi, yi, (p == 0) ? 264 : 376, 56, 6))) begin
          hud_on = 1'b1;
          if ((circ(xi, yi, (p == 0) ? 280 : 360, 56, 6) && pl[p].wins >= 2'd1) ||
              (circ(xi, yi, (p == 0) ? 264 : 376, 56, 6) && pl[p].wins >= 2'd2)) hud_c = 24'hFFD84A;
          else if (circ(xi, yi, (p == 0) ? 280 : 360, 56, 4) || circ(xi, yi, (p == 0) ? 264 : 376, 56, 4))
            hud_c = 24'h2A2A34;
          else hud_c = 24'h101018;
        end
      end
      // timer
      if (!hud_on && box(xi, yi, 294, 8, 346, 46)) begin
        hud_on = 1'b1;
        if (txt(xi, yi, 298, 16, 2, 2, {dig(int'(secs) / 10), dig(int'(secs) % 10)}))
          hud_c = (secs <= 6'd10 && fcnt[4]) ? 24'hFF3B30 : 24'hFFFFFF;
        else if (!box(xi, yi, 296, 10, 344, 44)) hud_c = 24'hFFD84A;
        else hud_c = 24'h1A1A24;
      end

      // center messages
      if (!hud_on) begin
        case (gstate)
          G_INTRO:
            if (gtimer < 9'd80) begin
              if (txt(xi, yi, 214, 170, 2, 7, {"ROUND ", dig(int'(round))}))      begin hud_on = 1'b1; hud_c = 24'hFFFFFF; end
              else if (txt(xi, yi, 217, 173, 2, 7, {"ROUND ", dig(int'(round))})) begin hud_on = 1'b1; hud_c = 24'h101018; end
            end else begin
              if (txt(xi, yi, 140, 160, 3, 6, "FIGHT!"))                         begin hud_on = 1'b1; hud_c = fcnt[2] ? 24'hFFD84A : 24'hFF9A2A; end
              else if (txt(xi, yi, 144, 164, 3, 6, "FIGHT!"))                    begin hud_on = 1'b1; hud_c = 24'h101018; end
            end
          G_ROUNDEND: begin
            if (txt(xi, yi, 204, 150, 3, 4, end_time ? "TIME" : "K.O."))          begin hud_on = 1'b1; hud_c = 24'hFF3B30; end
            else if (txt(xi, yi, 208, 154, 3, 4, end_time ? "TIME" : "K.O."))     begin hud_on = 1'b1; hud_c = 24'h101018; end
            else if (gtimer >= 9'd60 &&
                     txt(xi, yi, 219, 228, 1, 13, (rwin == 2'd0) ? "P1 WINS ROUND" :
                                                  (rwin == 2'd1) ? "P2 WINS ROUND" : "    DRAW     ")) begin
              hud_on = 1'b1; hud_c = 24'hFFFFFF;
            end
          end
          G_MATCHEND: begin
            if (txt(xi, yi, 76, 150, 3, 8, (rwin == 2'd0) ? "P1 WINS!" : "P2 WINS!"))       begin hud_on = 1'b1; hud_c = 24'hFFD84A; end
            else if (txt(xi, yi, 80, 154, 3, 8, (rwin == 2'd0) ? "P1 WINS!" : "P2 WINS!"))  begin hud_on = 1'b1; hud_c = 24'h101018; end
            else if (txt(xi, yi, 251, 214, 1, 9, char_name(pl[rwin[0]].ch)))                begin hud_on = 1'b1; hud_c = 24'hFFFFFF; end
            else if (gtimer >= 9'd90 && fcnt[4] && txt(xi, yi, 227, 262, 1, 12, "PRESS ATTACK"))
              begin hud_on = 1'b1; hud_c = 24'hFFFFFF; end
          end
          default: begin                                   // G_FIGHT: ult name pop-up
            for (int p = 0; p < 2; p++)
              if (!hud_on && pl[p].st == S_ULT && pl[p].tmr < 8'd50) begin
                if (txt(xi, yi, 243, 78, 1, 10, ult_name(pl[p].ch))) begin
                  hud_on = 1'b1; hud_c = fcnt[1] ? 24'hFFFFFF : 24'hFFD84A;
                end else if (txt(xi, yi, 245, 80, 1, 10, ult_name(pl[p].ch))) begin
                  hud_on = 1'b1; hud_c = 24'h101018;          // drop shadow so it shows on clouds
                end
              end
          end
        endcase
      end
    end
  end

  // effects: shadows, STATE LOCK box, CLOCK EDGE waveform
  logic        fx_on, shadow;
  logic [23:0] fx_c;
  always_comb begin : effects
    int xi, yi, dx, dy, sw, ph, bx0, bx1, by0, by1;
    xi = int'(x);
    yi = int'(y);
    fx_on  = 1'b0;
    fx_c   = 24'h000000;
    shadow = 1'b0;
    dx = 0; dy = 0; sw = 0; ph = 0; bx0 = 0; bx1 = 0; by0 = 0; by1 = 0;
    for (int p = 0; p < 2; p++) begin
      // ground shadow, smaller when jumping
      dx = xi - int'(pl[p].x);
      dy = yi - (FLOOR_Y + 2);
      sw = 26 - (int'(pl[p].h) >>> 3);
      if (dx < 0) dx = -dx;
      if (dy < 0) dy = -dy;
      if (dy <= 4 && dx <= sw - dy * 2) shadow = 1'b1;
      // STATE LOCK: green box around the locked fighter
      if (pl[p].st == S_LOCKED) begin
        bx0 = int'(pl[p].x) - 36; bx1 = int'(pl[p].x) + 36;
        by1 = FLOOR_Y - int'(pl[p].h) + 8 + int'(shake); by0 = by1 - 112;
        if (box(xi, yi, bx0, by0, bx1, by1) && !box(xi, yi, bx0 + 3, by0 + 3, bx1 - 3, by1 - 3)) begin
          fx_on = 1'b1; fx_c = fcnt[2] ? 24'h5CC46A : 24'h9CF0A8;
        end else if (txt(xi, yi, int'(pl[p].x) - 22, by0 - 12, 0, 6, "LOCKED")) begin
          fx_on = 1'b1; fx_c = 24'h9CF0A8;
        end
      end
      // CLOCK EDGE: a clock waveform runs across the sky
      if (pl[p].st == S_ULT && pl[p].ch == C_FF && yi >= 94 && yi <= 110 && xi >= 40 && xi <= 600) begin
        ph = (xi + 2 * int'(pl[p].tmr)) % 28;
        if ((ph < 14 && yi <= 96) || (ph >= 14 && yi >= 108) || ph == 0 || ph == 14) begin
          fx_on = 1'b1; fx_c = 24'hFF6FAE;
        end
      end
    end
  end

  // stage A: register every layer
  logic        a_f0, a_f1, a_p, a_hud, a_fx, a_sh, a_dim, a_top1;
  logic [23:0] a_bg, a_f0c, a_f1c, a_pc, a_hudc, a_fxc;
  logic [9:0]  a_x;

  always_ff @(posedge clk) begin : stage_a
    logic        pon;
    logic [23:0] pc;
    pon = 1'b0;
    pc  = 24'h000000;
    for (int i = 15; i >= 0; i--)
      if (p_on[i]) begin pon = 1'b1; pc = p_c[i]; end
    a_bg   <= bg;
    a_x    <= x;
    a_f0   <= f_on[0]; a_f0c <= f_c[0];
    a_f1   <= f_on[1]; a_f1c <= f_c[1];
    a_p    <= pon;     a_pc  <= pc;
    a_hud  <= hud_on;  a_hudc <= hud_c;
    a_fx   <= fx_on;   a_fxc <= fx_c;
    a_sh   <= shadow;
    a_dim  <= dim;
    // the fighter who is attacking is drawn in front
    a_top1 <= (pl[1].st == S_ATTACK || pl[1].st == S_ULT || pl[1].st == S_AIRATK || pl[1].st == S_DUCKATK) &&
              !(pl[0].st == S_ATTACK || pl[0].st == S_ULT || pl[0].st == S_AIRATK || pl[0].st == S_DUCKATK);
  end

  // stage B: top layer wins
  // A 1-pixel dark outline around the fighters keeps them readable on any
  // scene: compare each pixel with the one to its left and the one above it
  // (the line above is kept in a 1-bit-per-pixel line buffer).
  logic        line_mask [0:799];
  logic        left_mask;

  always_ff @(posedge clk) begin : stage_b
    logic [23:0] c;
    logic        cur, up, edge_px;
    cur = a_f0 | a_f1;
    up  = line_mask[a_x];
    line_mask[a_x] <= cur;
    left_mask      <= cur;
    edge_px = (cur && (!left_mask || !up)) || (!cur && (left_mask || up));

    c = a_bg;
    if (a_sh)  c = darken(c);
    if (a_dim) c = darken(c);
    if (a_top1) begin
      if (a_f0) c = a_f0c;
      if (a_f1) c = a_f1c;
    end else begin
      if (a_f1) c = a_f1c;
      if (a_f0) c = a_f0c;
    end
    if (edge_px) c = 24'h141420;
    if (a_p)   c = a_pc;
    if (a_fx)  c = a_fxc;
    if (a_hud) c = a_hudc;
    rgb <= c;
  end

endmodule
