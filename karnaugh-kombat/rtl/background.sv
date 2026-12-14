// background.sv - random background scene (640x480 VGA).
//
// Every reset or regen makes a new scene, choosing:
//   - day (sun) or night (moon and stars, darker colors)
//   - which mountains show up and their shapes
//   - snow on the peaks, and how far down it goes
//   - whether there is a river, and its path
//   - sky and mountain colors, sun or moon position, moon phase
//   - cloud heights, positions, speeds and wind direction
//
// Layers, back to front:
//   sky, stars, sun or moon, back clouds, mountains, front clouds, ground, river
// Each cloud is randomly in front of or behind the mountains.
//
// Coordinates: y points up. Visible x = 48 to 687, y = 13 to 492.

package gfx_pkg;

  // Map an 8-bit random value r (0..255) evenly onto the range lo..hi.
  function automatic int pick(input logic [7:0] r, input int lo, hi);
    return lo + ((r * (hi - lo + 1)) >> 8);
  endfunction

  // 1 if (px, py) is inside the circle centered at (cx, cy) with radius rad.
  function automatic logic in_circle(input logic signed [11:0] px, py,
                                     input int cx, cy, rad);
    int dx, dy;
    dx = px - cx;
    dy = py - cy;
    return (dx*dx + dy*dy) <= rad*rad;
  endfunction

endpackage


module videoGen(input  logic       vgaclk, reset,
                input  logic [9:0] x, y,
                input  logic       regen,         // 1 while button held = new scene
                output logic [7:0] r, g, b);

  import gfx_pkg::*;

  // coordinate conversion (controller -> notes)
  logic signed [11:0] nx, ny;
  assign nx = $signed({2'b00, x}) + 12'sd48;
  assign ny = 12'sd492 - $signed({2'b00, y});

  logic frame_tick;                               // one pulse per frame
  assign frame_tick = (x == 10'd0) && (y == 10'd0);

  // 1. Random number generator (xorshift32)
  //    Steps every pixel clock and is never reset, so its value at the
  //    moment a person presses a button is unpredictable.
  logic [31:0] rng = 32'h1234_5678;               // power-up value (must not be 0)

  always_ff @(posedge vgaclk) begin
    logic [31:0] s;
    s   = rng;
    s   = s ^ (s << 13);
    s   = s ^ (s >> 17);
    s   = s ^ (s << 5);
    rng <= s;
  end

  // 2. Regen button: synchronize to vgaclk, then detect the press
  logic [2:0] btn = 3'b000;
  logic       regen_pulse;

  always_ff @(posedge vgaclk) btn <= {btn[1:0], regen};
  assign regen_pulse = btn[1] & ~btn[2];          // 0 -> 1 edge

  // 3. Capture NW random words, then apply them at the next frame start
  //    so the scene never changes halfway down the screen.
  localparam int NW = 11;

  logic [31:0] stage [0:NW-1];                    // words being collected
  logic [31:0] w     [0:NW-1];                   // live scene words
  logic [3:0]  fill    = 4'd0;                    // 0..NW-1 collecting, NW = done
  logic        pending = 1'b0;                    // a new scene is waiting
  logic        apply;

  assign apply = frame_tick && pending;

  always_ff @(posedge vgaclk, posedge reset)
    if (reset) begin
      fill    <= 4'd0;                            // new scene after reset
      pending <= 1'b0;
    end else if (regen_pulse) begin
      fill    <= 4'd0;                            // new scene after button
      pending <= 1'b0;
    end else if (fill < NW) begin
      fill <= fill + 4'd1;
      if (fill == NW - 1) pending <= 1'b1;
    end else if (apply)
      pending <= 1'b0;

  always_ff @(posedge vgaclk) begin
    if (fill < NW) stage[fill] <= rng;            // one new word per clock
    if (apply)                                    // swap in the whole scene
      for (int i = 0; i < NW; i++) w[i] <= stage[i];
  end

  // Word layout:
  //   w[0]..w[4] : mountains A..E  {base, peak, half-width, x}, 8 bits each
  //   w[5]       : [1:0] sky palette, [3:2] mountain palette, [4] wind, [7:5] snow depth,
  //                [15:8] sun/moon height, [23:16] river horizon x, [31:24] river bends
  //   w[6]..w[8] : clouds A..C     {in front[18], speed[17:16], start x[15:8], height[7:0]}
  //   w[9]       : [1:0] any mountains, [11:2] mountain A..E on (2 bits each),
  //                [13:12] river on, [14] night, [15] snow, [23:16] moon phase, [31:24] moon x
  //   w[10]      : [7:0] river x at bottom, [15:8] river width at bottom, [23:16] star pattern

  // 4. Scene settings from w[5]
  //    Registered: they only change once per scene, so the slow
  //    multiply in pick() stays out of the per-pixel path.
  logic [23:0] sky_low, sky_top;
  logic [23:0] near_l, near_d, far_l, far_d;
  logic        wind_right;
  logic        night;                     // 1 = moon, stars, darker landscape
  int          obj_x, obj_y, moon_off;    // sun/moon position, moon phase
  logic        mtn_any;                   // 0 = no mountains at all
  logic [4:0]  mtn_en;                    // which mountains appear
  logic        snow;                      // 1 = snow caps on the peaks
  int          cap;                       // how far below the peak the snow reaches
  logic        river_en;
  int          r_hx, r_bx, r_hw;          // river x at horizon, x and half-width at bottom
  logic [7:0]  r_ph, star_seed;

  always_ff @(posedge vgaclk) begin
    night <= w[9][14];

    case ({w[9][14], w[5][1:0]})                             // sky palette
      3'd0: begin sky_low <= 24'hFF8C28; sky_top <= 24'h3C1E6E; end  // sunset
      3'd1: begin sky_low <= 24'hFF5E5B; sky_top <= 24'h1B1F4B; end  // dusk
      3'd2: begin sky_low <= 24'hFFC85A; sky_top <= 24'h4A7BD0; end  // golden
      3'd3: begin sky_low <= 24'hFF9AA2; sky_top <= 24'h5B3A8C; end  // pink
      3'd4: begin sky_low <= 24'h1E2A5E; sky_top <= 24'h05081A; end  // night blue
      3'd5: begin sky_low <= 24'h2A2050; sky_top <= 24'h0A0618; end  // night violet
      3'd6: begin sky_low <= 24'h16384F; sky_top <= 24'h020A14; end  // night teal
      3'd7: begin sky_low <= 24'h3B2B55; sky_top <= 24'h0B0B1E; end  // night plum
    endcase
    case (w[5][3:2])                                         // mountain palette
      2'd0: begin near_l <= 24'h6E4428; near_d <= 24'h4A2C18;        // brown
                  far_l  <= 24'hA0704C; far_d  <= 24'h7A5236; end
      2'd1: begin near_l <= 24'h4B3B6B; near_d <= 24'h2F2448;        // violet
                  far_l  <= 24'h7A6A9C; far_d  <= 24'h5A4C7A; end
      2'd2: begin near_l <= 24'h3E6B3A; near_d <= 24'h274826;        // green
                  far_l  <= 24'h6F9A6A; far_d  <= 24'h527A4E; end
      2'd3: begin near_l <= 24'h6A6A72; near_d <= 24'h45454C;        // gray
                  far_l  <= 24'h9A9AA4; far_d  <= 24'h7A7A84; end
    endcase
    wind_right <= w[5][4];

    // Sun: fixed x in the no-mountain zone, low in the sky.
    // Moon: anywhere across, high enough to clear the tallest peak (300).
    if (w[9][14]) begin
      obj_x <= pick(w[9][31:24], 120, 600);
      obj_y <= pick(w[5][15:8],  350, 440);
    end else begin
      obj_x <= 275;
      obj_y <= pick(w[5][15:8],  205, 240);
    end
    moon_off <= pick(w[9][23:16], 15, 95);   // 15 = thin crescent, 70+ = full moon

    mtn_any   <= (w[9][1:0]   != 2'd0);      // 3 in 4 scenes have mountains
    mtn_en[0] <= (w[9][3:2]   != 2'd0);      // each one then appears 3 in 4 times
    mtn_en[1] <= (w[9][5:4]   != 2'd0);
    mtn_en[2] <= (w[9][7:6]   != 2'd0);
    mtn_en[3] <= (w[9][9:8]   != 2'd0);
    mtn_en[4] <= (w[9][11:10] != 2'd0);

    snow      <= w[9][15];                   // 1 in 2 scenes have snow
    cap       <= 20 + int'({w[5][7:5], 2'b00}); // 20..48 pixels of snow

    river_en  <= (w[9][13:12] != 2'd0);      // 3 in 4 scenes have a river
    r_hx      <= pick(w[5][23:16],  180, 560);
    r_ph      <= w[5][31:24];
    r_bx      <= pick(w[10][7:0],   120, 600);
    r_hw      <= pick(w[10][15:8],  25,  50);
    star_seed <= w[10][23:16];
  end

  // Layer: sky gradient
  localparam logic [9:0] HORIZON = 10'd175;

  function automatic logic [7:0] lerp(input logic [7:0] a, c, k);
    logic [15:0] s;
    s = a * (8'd255 - k) + c * k;
    return s[15:8];
  endfunction

  logic [9:0]  sky_h;
  logic [17:0] sky_p;
  logic [7:0]  t;
  logic [23:0] sky_c;
  assign sky_h = (ny > $signed({2'b00, HORIZON})) ? (ny[9:0] - HORIZON) : 10'd0;
  assign sky_p = sky_h * 8'd206;
  assign t     = sky_p[15:8];
  assign sky_c = {lerp(sky_low[23:16], sky_top[23:16], t),
                  lerp(sky_low[15:8],  sky_top[15:8],  t),
                  lerp(sky_low[7:0],   sky_top[7:0],   t)};

  // Layer: stars (night only)
  // A hash scrambles each pixel's coordinates; about 1 pixel in 1024 is a star.
  logic [15:0] h1, h2;
  logic        star_on;
  assign h1      = (nx[9:0] * 16'd40503) ^ (ny[9:0] * 16'd25171) ^ {star_seed, star_seed};
  assign h2      = (h1 ^ (h1 >> 7)) * 16'd31321;
  assign star_on = night && (ny > 200) && (h2[15:6] == 10'd0);

  // Layer: sun or moon
  logic        obj_on;
  logic [23:0] obj_c;
  always_comb begin
    if (night) begin
      // Crescent: inside the moon, but outside a second circle shifted right
      obj_on = in_circle(nx, ny, obj_x, obj_y, 35) &&
              !in_circle(nx, ny, obj_x + moon_off, obj_y + 6, 35);
      obj_c  = 24'hEDEDF2;
    end else begin
      obj_on = in_circle(nx, ny, obj_x, obj_y, 45);
      obj_c  = (ny > obj_y) ? 24'hFFD84A : 24'hFFB03A;
    end
  end

  // Layer: mountains (front to back)
  // X and half-width ranges keep every foot out of the 230-320 sun zone.
  logic        mA_on, mB_on, mC_on, mD_on, mE_on;
  logic [23:0] mA_c,  mB_c,  mC_c,  mD_c,  mE_c;

  mountain #(.PX_LO(470), .PX_HI(533), .HW_LO(60), .HW_HI(90),
             .BASE_LO(125), .BASE_HI(149), .LIT_LEFT(1'b1))   // near, right
    mtA (vgaclk, mtn_any & mtn_en[0], snow, cap, nx, ny, w[0], near_l, near_d, mA_on, mA_c);
  mountain #(.PX_LO(110), .PX_HI(150), .HW_LO(50), .HW_HI(75),
             .BASE_LO(125), .BASE_HI(149), .LIT_LEFT(1'b0))   // near, left
    mtB (vgaclk, mtn_any & mtn_en[1], snow, cap, nx, ny, w[1], near_l, near_d, mB_on, mB_c);
  mountain #(.PX_LO(400), .PX_HI(450), .HW_LO(40), .HW_HI(55),
             .BASE_LO(150), .BASE_HI(175), .LIT_LEFT(1'b1))   // far, middle-right
    mtC (vgaclk, mtn_any & mtn_en[2], snow, cap, nx, ny, w[2], far_l, far_d, mC_on, mC_c);
  mountain #(.PX_LO(60),  .PX_HI(120), .HW_LO(30), .HW_HI(50),
             .BASE_LO(150), .BASE_HI(175), .LIT_LEFT(1'b0))   // far, left
    mtD (vgaclk, mtn_any & mtn_en[3], snow, cap, nx, ny, w[3], far_l, far_d, mD_on, mD_c);
  mountain #(.PX_LO(570), .PX_HI(650), .HW_LO(30), .HW_HI(60),
             .BASE_LO(150), .BASE_HI(175), .LIT_LEFT(1'b1))   // far, right
    mtE (vgaclk, mtn_any & mtn_en[4], snow, cap, nx, ny, w[4], far_l, far_d, mE_on, mE_c);

  // Layer: clouds
  logic        cA_on, cB_on, cC_on;              // cloud has a pixel here
  logic        cA_f,  cB_f,  cC_f;               // cloud is in front of the mountains
  logic [23:0] cA_c,  cB_c,  cC_c;

  cloud cldA (vgaclk, reset, frame_tick, apply, wind_right, w[6], nx, ny, cA_on, cA_f, cA_c);
  cloud cldB (vgaclk, reset, frame_tick, apply, wind_right, w[7], nx, ny, cB_on, cB_f, cB_c);
  cloud cldC (vgaclk, reset, frame_tick, apply, wind_right, w[8], nx, ny, cC_on, cC_f, cC_c);

  // Split the clouds into two layers: in front of and behind the mountains
  logic        front_on, back_on;
  logic [23:0] front_c,  back_c;

  always_comb begin
    front_on = 1'b1;
    if      (cA_on && cA_f) front_c = cA_c;
    else if (cB_on && cB_f) front_c = cB_c;
    else if (cC_on && cC_f) front_c = cC_c;
    else begin front_on = 1'b0; front_c = 24'h000000; end

    back_on = 1'b1;
    if      (cA_on && !cA_f) back_c = cA_c;
    else if (cB_on && !cB_f) back_c = cB_c;
    else if (cC_on && !cC_f) back_c = cC_c;
    else begin back_on = 1'b0; back_c = 24'h000000; end
  end

  // Layer: ground
  localparam int GROUND_TOP = 147;                 // horizon line
  logic        ground_on;
  logic [23:0] ground_c;
  assign ground_on = (ny <= GROUND_TOP);
  assign ground_c  = (ny > GROUND_TOP - 12) ? 24'h3FA048 : 24'h2E8B3A;

  // Layer: river (winds from the bottom of the screen to the horizon)
  // depth = 0 at the horizon, 134 at the bottom of the screen. Everything about
  // the river scales with depth, so it narrows and its bends shrink into the distance.
  int          depth, frac, sway, rcx, rhw, rdx;
  logic [7:0]  s8;
  logic [6:0]  tri7;
  logic        river_on;
  logic [23:0] river_c;

  always_comb begin
    depth = GROUND_TOP - ny;
    frac  = depth * 489;                           // depth/134 in 1/65536 units
    s8    = ny[7:0] * 8'd3 + r_ph;                 // position along the river
    tri7  = s8[7] ? ~s8[6:0] : s8[6:0];           // triangle wave, 0..127
    sway  = int'(tri7) - 64;                       // centered: -64..63
    rcx   = r_hx + (((r_bx - r_hx + sway) * frac) >>> 16);  // center x on this row
    rhw   = 2 + ((r_hw * frac) >>> 16);            // half-width on this row
    rdx   = (nx >= rcx) ? (nx - rcx) : (rcx - nx);
    river_on = river_en && ground_on && (rdx <= rhw);
    river_c  = (rdx <= (rhw >>> 2)) ? 24'h7FB2FF : 24'h2A6FD6;  // light center streak
  end

  // Priority mux: first visible layer wins
  logic [23:0] out, shown;
  logic        landscape;                          // 1 = gets darker at night
  always_comb begin
    landscape = 1'b1;
    if      (river_on)                 out = river_c;
    else if (ground_on)                out = ground_c;
    else if (front_on)                 out = front_c;   // front clouds
    else if (mA_on)                    out = mA_c;
    else if (mB_on)                    out = mB_c;
    else if (mC_on)                    out = mC_c;
    else if (mD_on)                    out = mD_c;
    else if (mE_on)                    out = mE_c;
    else if (back_on)                  out = back_c;    // back clouds
    else begin
      landscape = 1'b0;                            // sky, stars and sun/moon keep their colors
      if      (obj_on)  out = obj_c;
      else if (star_on) out = 24'hFFFFFF;
      else              out = sky_c;
    end
  end

  // At night, halve each channel of the landscape: (c >> 1) with each byte's top bit cleared
  assign shown = (night && landscape) ? ((out >> 1) & 24'h7F7F7F) : out;

  assign {r, g, b} = shown;

endmodule


// Random triangle mountain. rnd = {base, peak, half-width, x}, 8 bits each.
// Peak is always 250..300 and base BASE_LO..BASE_HI, as in the notes.
module mountain #(parameter int PX_LO = 110, PX_HI = 150,
                  parameter int HW_LO = 50,  HW_HI = 75,
                  parameter int BASE_LO = 125, BASE_HI = 149,
                  parameter logic LIT_LEFT = 1'b0)
                 (input  logic               vgaclk,
                  input  logic               en,        // 0 = this mountain is hidden
                  input  logic               snow,      // 1 = draw a snow cap
                  input  int                 cap,       // snow depth below the peak
                  input  logic signed [11:0] nx, ny,
                  input  logic [31:0]        rnd,
                  input  logic [23:0]        light, dark,
                  output logic               on,
                  output logic [23:0]        col);

  import gfx_pkg::*;

  int px, hw, peak, base;

  // Shape settings, registered (they change only once per scene)
  always_ff @(posedge vgaclk) begin
    px   <= pick(rnd[7:0],   PX_LO,   PX_HI);
    hw   <= pick(rnd[15:8],  HW_LO,   HW_HI);
    peak <= pick(rnd[23:16], 250,     300);
    base <= pick(rnd[31:24], BASE_LO, BASE_HI);
  end

  int         adx;
  logic [2:0] zig;
  logic       lit, snow_on;
  always_comb begin
    adx = (nx >= px) ? (nx - px) : (px - nx);
    on  = en && (ny <= peak) && (adx * (peak - base) <= hw * (peak - ny));
    lit = ((nx < px) == LIT_LEFT);                 // sunlit face?

    // Snow: the top 'cap' pixels, with a jagged lower edge
    zig     = nx[3] ? ~nx[2:0] : nx[2:0];          // zigzag 0..7, every 16 px
    snow_on = snow && (ny >= peak - cap + zig);

    if (snow_on) col = lit ? 24'hF4F6FA : 24'hC8D0E0;   // white / blue-gray shade
    else         col = lit ? light : dark;
  end

endmodule


// Random cloud. rnd = {..., in front[18], speed[17:16], start x[15:8], height[7:0]}.
// Restarts at a new random spot on 'apply', then drifts with the wind.
module cloud(input  logic               vgaclk, reset, frame_tick, apply,
             input  logic               wind_right,
             input  logic [31:0]        rnd,
             input  logic signed [11:0] nx, ny,
             output logic               on,
             output logic               front,     // 1 = in front of mountains
             output logic [23:0]        col);

  import gfx_pkg::*;

  assign front = rnd[18];                        // random: 1 in 2 clouds are in front

  int                 cy;
  logic signed [11:0] cx;
  logic [1:0]         div;

  always_ff @(posedge vgaclk)
    cy <= pick(rnd[7:0], 280, 480);              // center height (notes: 280..493)

  always_ff @(posedge vgaclk, posedge reset)
    if (reset) begin
      cx  <= 12'sd0;
      div <= 2'd0;
    end else if (apply) begin
      cx  <= 12'(pick(rnd[15:8], 48, 687));       // random start across the screen
      div <= 2'd0;
    end else if (frame_tick) begin
      if (div == rnd[17:16]) begin               // move every 1..4 frames
        div <= 2'd0;
        if (wind_right) cx <= (cx > 740)  ? -12'sd40 : cx + 12'sd1;
        else            cx <= (cx < -40)  ? 12'sd740 : cx - 12'sd1;
      end else
        div <= div + 2'd1;
    end

  assign on  = (in_circle(nx, ny, cx,      cy,     22) ||
                in_circle(nx, ny, cx - 20, cy - 6, 16) ||
                in_circle(nx, ny, cx + 20, cy - 6, 16)) &&
               (ny >= cy - 14);
  assign col = (ny < cy - 4) ? 24'hD8C0C8 : 24'hFFF0EA;

endmodule
