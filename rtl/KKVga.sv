// KKVga.sv - top level for the DE2-115 board.
//
// Controller wiring (GPIO header JP5):
//   GPIO[11] (pin 14) <- P1 Nano TX, through a 1k/2k voltage divider
//   GPIO[10] (pin 13) -> P1 rumble (Nano D7, 10k pull-down to GND)
//   GPIO[27] (pin 32) <- P2 XIAO TX (already 3.3 V, no divider)
//   GPIO[26] (pin 31) -> P2 rumble (XIAO D9)
//   Power: Nano uses pins 11 (5 V) and 12 (GND), XIAO uses pins 29 (3.3 V) and 30 (GND)
//
// Board controls:
//   KEY[0] = reset (back to character select)
//   SW[17] = play without controllers: P1 on SW[6:0], P2 on SW[13:7]
//            (order: ult, block, attack, down, up, right, left)
//
// LEDs:
//   LEDG[0], LEDG[1] = P1 / P2 controller connected
//   LEDR[6:0] = P1 buttons, LEDR[13:7] = P2 buttons, LEDR[17:16] = rumble

module KKVga(input  logic        CLOCK_50,
             input  logic [3:0]  KEY,           // push buttons: 0 when pressed
             input  logic [17:0] SW,
             output logic [17:0] LEDR,
             output logic [8:0]  LEDG,
             output logic        VGA_CLK,
             output logic        VGA_HS, VGA_VS,
             output logic        VGA_SYNC_N, VGA_BLANK_N,
             output logic [7:0]  VGA_R, VGA_G, VGA_B,
             inout  wire  [35:0] GPIO);

  // 25 MHz pixel clock (50 MHz divided by 2)
  logic vgaclk = 1'b0;
  always_ff @(posedge CLOCK_50) vgaclk <= ~vgaclk;
  assign VGA_CLK = vgaclk;

  // reset: KEY[0], synchronized to the pixel clock
  logic [1:0] rst_s = 2'b11;
  always_ff @(posedge vgaclk) rst_s <= {rst_s[0], ~KEY[0]};
  logic reset;
  assign reset = rst_s[1];

  // controllers
  logic [6:0] pad_rx0, pad_rx1, pad0, pad1;
  logic       link0, link1;

  controller_rx #(.CLKS_PER_BIT(217), .TIMEOUT_CLKS(2_500_000)) p1_rx (
    .clk(vgaclk), .rst(reset), .rx(GPIO[11]), .buttons(pad_rx0), .link_ok(link0));
  controller_rx #(.CLKS_PER_BIT(217), .TIMEOUT_CLKS(2_500_000)) p2_rx (
    .clk(vgaclk), .rst(reset), .rx(GPIO[27]), .buttons(pad_rx1), .link_ok(link1));

  // switches as a backup controller (2-flip-flop synchronized)
  logic [13:0] sw_s1, sw_s2;
  always_ff @(posedge vgaclk) begin
    sw_s1  <= SW[13:0];
    sw_s2  <= sw_s1;
  end
  assign pad0 = SW[17] ? sw_s2[6:0]  : pad_rx0;
  assign pad1 = SW[17] ? sw_s2[13:7] : pad_rx1;

  // the game
  logic [1:0] rumble;
  kk_pkg::gstate_t gstate;

  kk_core core (
    .vgaclk(vgaclk), .reset(reset), .pad0(pad0), .pad1(pad1),
    .hsync(VGA_HS), .vsync(VGA_VS), .sync_b(VGA_SYNC_N), .blank_b(VGA_BLANK_N),
    .r(VGA_R), .g(VGA_G), .b(VGA_B),
    .rumble(rumble), .gstate(gstate),
    .dbg_hp0(), .dbg_hp1(), .dbg_st0(), .dbg_st1()
  );

  // GPIO: 2 inputs, 2 rumble outputs, the rest unused
  assign GPIO[9:0]   = 10'bz;
  assign GPIO[10]    = rumble[0];          // P1 rumble out
  assign GPIO[11]    = 1'bz;               // P1 TX in
  assign GPIO[25:12] = 14'bz;
  assign GPIO[26]    = rumble[1];          // P2 rumble out
  assign GPIO[27]    = 1'bz;               // P2 TX in
  assign GPIO[35:28] = 8'bz;

  // LEDs
  assign LEDG = {7'b0, link1, link0};
  assign LEDR = {rumble, 2'b00, pad1, pad0};

endmodule
