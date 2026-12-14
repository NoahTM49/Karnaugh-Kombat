// proj_art.sv - draws one projectile (16 copies, one per slot):
//   MEALY's "0/0" and "1/0" bits and "1/1" beam, FLIP-FLOP's sandals,
//   LFSR's bits, MOORE's STATE LOCK ring, ALU's OVERFLOW number,
//   and COUNTER's 3-2-1 bomb and explosion.

module proj_art import kk_pkg::*; (
  input  proj_t       J,
  input  logic [7:0]  fcnt,
  input  logic signed [11:0] sx, sy,
  output logic        on,
  output logic [23:0] col
);
  import kk_draw_pkg::*;
  always_comb begin : pixel
    int   du, dv, adu, adv, r, dir, d, a, b;
    logic hit;
    logic [23:0] c;
    du  = int'(sx) - int'(J.x);
    dv  = (FLOOR_Y - int'(J.h)) - int'(sy);           // up = positive
    adu = (du < 0) ? -du : du;
    adv = (dv < 0) ? -dv : dv;
    dir = (J.vx < 0) ? -1 : 1;
    hit = 1'b0;
    c   = 24'h000000;
    r   = 0;
    d   = 0;
    a   = 0;
    b   = 0;

    if (J.on && adu <= 240 && adv <= 70) begin
      case (J.kind)
        PR_B00, PR_B10: begin                          // Mealy transition bubble
          if (box(du, dv, -20, -12, 20, 12) || circ(du, dv, -20, 0, 12) || circ(du, dv, 20, 0, 12)) begin
            hit = 1'b1;
            if (txt(du, -dv, -21, -7, 1, 3, (J.kind == PR_B00) ? "0/0" : "1/0")) c = 24'hFFFFFF;
            else if (!box(du, dv, -20, -10, 20, 10) && !circ(du, dv, -20, 0, 10) && !circ(du, dv, 20, 0, 10))
              c = 24'h4A2070;
            else c = 24'hA86BD8;
          end
        end
        PR_B11: begin                                  // big "1/1" + beam behind it
          if (box(du, dv, -30, -20, 30, 20) || circ(du, dv, -30, 0, 20) || circ(du, dv, 30, 0, 20)) begin
            hit = 1'b1;
            if (txt(du, -dv, -34, -10, 2, 3, "1/1")) c = 24'h4A2070;
            else c = fcnt[1] ? 24'hFFD84A : 24'hFFE88A;
          end else if (dir * du < -40 && dir * du > -230 && adv <= (fcnt[0] ? 9 : 7)) begin
            hit = 1'b1;
            c = (adv <= 3) ? 24'hFFFFFF : 24'hFFF2B0;
          end
        end
        PR_SANDAL: begin                               // a flip-flop, tumbling
          if (J.t[2]) begin a = dv; b = du; end else begin a = du; b = dv; end   // rotate 90 deg every 4 frames
          if (box(a, b, -9, -4, 9, 3) || circ(a, b, -9, 0, 4) || circ(a, b, 9, 0, 4)) begin
            hit = 1'b1; c = 24'hFF6FAE;
          end else if (box(a, b, 2, 3, 3, 8) || box(a, b, -4, 6, 8, 7)) begin
            hit = 1'b1; c = 24'h7A1E4A;                 // strap
          end
        end
        PR_BIT: begin                                  // LFSR bit
          if (box(du, dv, -10, -10, 10, 10)) begin
            hit = 1'b1;
            if (txt(du, -dv, -5, -7, 1, 1, J.bit1 ? "1" : "0")) c = 24'h3A3210;
            else if (adu >= 9 || adv >= 9) c = 24'hA8931E;
            else c = 24'hE8D24A;
          end
        end
        PR_RING: begin                                 // STATE LOCK ring
          if (circ(du, dv, 0, 0, 18) && !circ(du, dv, 0, 0, 13)) begin
            hit = 1'b1; c = fcnt[1] ? 24'h5CC46A : 24'h9CF0A8;
          end else if (txt(du, -dv, -5, -7, 1, 1, "S")) begin
            hit = 1'b1; c = 24'hFFF07A;
          end
        end
        PR_NUM: begin                                  // OVERFLOW: FFFF + 1 wraps around
          if (box(du, dv, -40, -14, 40, 14)) begin
            hit = 1'b1;
            if (txt(du, -dv, -29, -7, 1, 4, "FFFF")) c = 24'hFFFFFF;
            else if (adu >= 38 || adv >= 12) c = 24'hFFB0B0;
            else c = fcnt[2] ? 24'hA82E36 : 24'h7A1020;
          end else if (dir * du < -40 && dir * du > -70 && txt(dir > 0 ? du + 70 : du - 46, -dv, 0, -7, 1, 2, "+1")) begin
            hit = 1'b1; c = 24'hFF6060;
          end
        end
        PR_BOMB: begin                                 // 3 .. 2 .. 1
          d = (J.t < 8'd30) ? 3 : (J.t < 8'd60) ? 2 : 1;
          if (box(du, dv, -18, -22, 18, 22)) begin
            hit = 1'b1;
            if (seg_on(du, dv, 4'(d), 16, 15, 4)) c = (J.t > 8'd70 && fcnt[1]) ? 24'hFFFFFF : 24'hFF3B30;
            else if (adu >= 16 || adv >= 20) c = 24'h6E7686;
            else c = 24'h1A1A22;
          end else if (circ(du, dv, 8, 28, 3) && fcnt[1]) begin
            hit = 1'b1; c = 24'hFFE45A;                 // fuse spark
          end
        end
        PR_BOOM: begin                                 // explosion
          r = 14 + 4 * int'(J.t);
          if (r > 60) r = 60;
          if (circ(du, dv, 0, 0, r)) begin
            hit = 1'b1;
            if (circ(du, dv, 0, 0, r / 2))          c = 24'hFFF07A;
            else if (circ(du, dv, 0, 0, (r * 3) / 4)) c = 24'hFF9A2A;
            else                                     c = 24'hE8402A;
          end
        end
        default: ;
      endcase
    end
    on  = hit;
    col = c;
  end
endmodule
