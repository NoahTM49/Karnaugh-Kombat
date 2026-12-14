// kk_core.sv - the whole game without the board-specific parts.
// Everything runs on the 25 MHz pixel clock.
//
//   vgaController (vga.sv)    -> x, y and sync signals
//   videoGen (background.sv)  -> random background scene
//   kk_game                   -> rounds, fighters, projectiles (once per frame)
//   kk_render                 -> draws fighters, effects and HUD over the scene
//
// The renderer takes 2 clocks, so the sync signals are delayed 2 clocks
// to stay lined up with the color.

module kk_core import kk_pkg::*; #(
  parameter bit DEBUG_FULL_METER = 1'b0,    // simulation only: ult always ready
  parameter bit CHROMA_BG = 1'b0            // simulation only: solid magenta background (for cutting out art)
) (
  input  logic       vgaclk,
  input  logic       reset,
  input  logic [6:0] pad0,          // P1 {ult, block, attack, down, up, right, left}
  input  logic [6:0] pad1,          // P2
  output logic       hsync, vsync,
  output logic       sync_b, blank_b,
  output logic [7:0] r, g, b,
  output logic [1:0] rumble,
  output gstate_t    gstate,
  output logic [6:0] dbg_hp0, dbg_hp1,  // for the simulator printout (unused on the board)
  output pstate_t    dbg_st0, dbg_st1
);

  // VGA timing
  logic [9:0] x, y;
  logic       hs0, vs0, sb0, bb0;
  vgaController vgaCont(vgaclk, reset, hs0, vs0, sb0, bb0, x, y);

  // background scene (new one every round)
  logic       regen;
  logic [7:0] bg_r, bg_g, bg_b;
  videoGen scene(vgaclk, reset, x, y, regen, bg_r, bg_g, bg_b);

  // game: one update per frame, at the start of vertical blanking
  logic               tick;
  logic [8:0]         gtimer;
  logic [7:0]         fcnt;
  logic [2:0]         round;
  logic [5:0]         secs;
  logic               end_time;
  logic [1:0]         rwin;
  player_t [1:0]      pl;
  proj_t   [15:0]     pj;
  logic signed [3:0]  shake;

  assign tick = (x == 10'd0) && (y == 10'd480);

  kk_game #(.DEBUG_FULL_METER(DEBUG_FULL_METER)) game (
    .clk(vgaclk), .rst(reset), .tick(tick), .pad0(pad0), .pad1(pad1),
    .gstate(gstate), .gtimer(gtimer), .fcnt(fcnt), .round(round), .secs(secs), .end_time(end_time), .rwin(rwin),
    .pl(pl), .pj(pj), .shake(shake), .regen(regen), .rumble(rumble)
  );

  // drawing
  logic [23:0] rgb;
  kk_render render (
    .clk(vgaclk), .x(x), .y(y), .bg(CHROMA_BG ? 24'hFF00FF : {bg_r, bg_g, bg_b}),
    .gstate(gstate), .gtimer(gtimer), .fcnt(fcnt), .round(round), .secs(secs), .end_time(end_time), .rwin(rwin),
    .pl(pl), .pj(pj), .shake(shake), .rgb(rgb)
  );
  assign {r, g, b} = rgb;
  assign dbg_hp0 = pl[0].hp;
  assign dbg_hp1 = pl[1].hp;
  assign dbg_st0 = pl[0].st;
  assign dbg_st1 = pl[1].st;

  // line the syncs up with the 2-clock renderer
  logic [1:0] hs_d, vs_d, bb_d;
  always_ff @(posedge vgaclk) begin
    hs_d <= {hs_d[0], hs0};
    vs_d <= {vs_d[0], vs0};
    bb_d <= {bb_d[0], bb0};
  end
  assign hsync   = hs_d[1];
  assign vsync   = vs_d[1];
  assign blank_b = bb_d[1];
  assign sync_b  = 1'b0;          // "should be 0 for newer monitors" (from vga.sv)

endmodule
