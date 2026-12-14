// kk_draw_pkg.sv - small drawing helpers used by the fighters, projectiles
// and HUD: circles, text, 7-segment digits and color shading.

package kk_draw_pkg;
  import kk_font_pkg::*;

  localparam int MAXL = 64;   // longest string txt() accepts

  // inside a circle of radius r centered at (cx, cy)?
  function automatic logic circ(input int px, py, cx, cy, r);
    int dx, dy;
    dx = px - cx;
    dy = py - cy;
    return (dx * dx + dy * dy) <= r * r;
  endfunction

  // inside a box?
  function automatic logic box(input int px, py, x0, y0, x1, y1);
    return (px >= x0) && (px <= x1) && (py >= y0) && (py <= y1);
  endfunction

  // Text: is pixel (px, py) lit for string s (len chars, first char in the
  // most significant byte) drawn with its top-left corner at (x0, y0)?
  // y grows downward. Cells are (8 << sh) wide; glyphs are 5x7 scaled by 1 << sh.
  function automatic logic txt(input int px, py, x0, y0, sh, len,
                               input logic [8*MAXL-1:0] s);
    int rx, ry, idx, col, row;
    logic [4:0] bits;
    if (px < x0 || py < y0) return 1'b0;
    rx  = px - x0;
    ry  = py - y0;
    idx = rx >>> (3 + sh);
    if (idx >= len) return 1'b0;
    col = (rx >>> sh) & 7;
    row = ry >>> sh;
    if (row > 6 || col > 4) return 1'b0;
    bits = glyph_row(s[8 * (len - 1 - idx) +: 8], row[2:0]);
    // pick column col (0 = leftmost = bit 4); done with a case because old
    // Quartus mis-sized the computed index and lost the leftmost column
    case (col)
      0:       return bits[4];
      1:       return bits[3];
      2:       return bits[2];
      3:       return bits[1];
      default: return bits[0];
    endcase
  endfunction

  // width in pixels of a len-character string at scale sh
  function automatic int txt_w(input int len, sh);
    return (len << (3 + sh)) - (3 << sh);
  endfunction

  function automatic logic [7:0] dig(input int n);
    return 8'h30 + 8'(n);
  endfunction

  // 7-segment pattern {a,b,c,d,e,f,g}
  function automatic logic [6:0] seg7(input logic [3:0] d);
    case (d)
      4'd0: return 7'b1111110;
      4'd1: return 7'b0110000;
      4'd2: return 7'b1101101;
      4'd3: return 7'b1111001;
      4'd4: return 7'b0110011;
      4'd5: return 7'b1011011;
      4'd6: return 7'b1011111;
      4'd7: return 7'b1110000;
      4'd8: return 7'b1111111;
      default: return 7'b1111011;
    endcase
  endfunction

  // Is (u, v) on a lit segment of digit d? The digit is w wide and 2*hh tall,
  // centered at (0, 0); v grows UP. t = segment thickness.
  function automatic logic seg_on(input int u, v, input logic [3:0] d, input int w, hh, t);
    logic [6:0] s;
    int hw;
    s  = seg7(d);
    hw = w / 2;
    return (s[6] && u >= -hw && u <= hw && v >= hh - t && v <= hh)          ||  // a (top)
           (s[5] && u >= hw - t && u <= hw && v >= 0 && v <= hh)             ||  // b
           (s[4] && u >= hw - t && u <= hw && v <= 0 && v >= -hh)            ||  // c
           (s[3] && u >= -hw && u <= hw && v <= -hh + t && v >= -hh)         ||  // d (bottom)
           (s[2] && u >= -hw && u <= -hw + t && v <= 0 && v >= -hh)          ||  // e
           (s[1] && u >= -hw && u <= -hw + t && v >= 0 && v <= hh)           ||  // f
           (s[0] && u >= -hw && u <= hw && v >= -(t / 2) - 1 && v <= t / 2);      // g (middle)
  endfunction

  // halve each channel (shadows, night)
  function automatic logic [23:0] darken(input logic [23:0] c);
    return (c >> 1) & 24'h7F7F7F;
  endfunction

  // average of two colors
  function automatic logic [23:0] mix(input logic [23:0] a, b);
    return ((a >> 1) & 24'h7F7F7F) + ((b >> 1) & 24'h7F7F7F);
  endfunction

endpackage
