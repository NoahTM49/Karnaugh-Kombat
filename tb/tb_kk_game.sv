// tb_kk_game.sv - testbench for kk_game (round and player state machines, hits).
//
// On the board, kk_game updates once per frame: one tick every 420,000 clocks.
// Here a tick comes every 16 clocks so many frames simulate quickly.
// Frame counts are the same as on the board.
//
// What it does (pad bits are ult, block, attack, down, up, right, left):
//   1. P1 pushes right (AND -> OR), then both players press attack to lock in.
//      The game goes SELECT -> INTRO and regen pulses for a new background.
//   2. After the 120-frame intro the game goes to FIGHT and the clock reads 60.
//   3. P1 walks right to P2 and taps attack. P1 goes to ATTACK, P2 loses HP,
//      goes to STUN, and P2's rumble turns on.
// Each check prints PASS or FAIL.

`timescale 1ns / 1ps
module tb_kk_game;
  import kk_pkg::*;

  localparam int FRAME_CLKS = 16;              // clocks between ticks in this testbench

  logic clk = 1'b0, rst = 1'b1, tick = 1'b0;
  logic [6:0] pad0 = '0, pad1 = '0;

  gstate_t          gstate;
  logic [8:0]       gtimer;
  logic [7:0]       fcnt;
  logic [2:0]       round;
  logic [5:0]       secs;
  logic             end_time, regen;
  logic [1:0]       rwin, rumble;
  player_t [1:0]    pl;
  proj_t   [15:0]   pj;
  logic signed [3:0] shake;

  kk_game dut (.clk(clk), .rst(rst), .tick(tick), .pad0(pad0), .pad1(pad1),
               .gstate(gstate), .gtimer(gtimer), .fcnt(fcnt), .round(round), .secs(secs),
               .end_time(end_time), .rwin(rwin), .pl(pl), .pj(pj), .shake(shake),
               .regen(regen), .rumble(rumble));

  // fields pulled out of the player structs so they show up as their own waveforms
  char_t      p1_char, p2_char;
  pstate_t    p1_state, p2_state;
  logic [9:0] p1_x, p2_x;
  logic [6:0] p1_hp, p2_hp;
  assign p1_char  = pl[0].ch;   assign p2_char  = pl[1].ch;
  assign p1_state = pl[0].st;   assign p2_state = pl[1].st;
  assign p1_x     = pl[0].x;    assign p2_x     = pl[1].x;
  assign p1_hp    = pl[0].hp;   assign p2_hp    = pl[1].hp;

  int frame = 0, errors = 0;
  always #20 clk = ~clk;                       // 25 MHz

  // one tick every FRAME_CLKS clocks
  always @(posedge clk) begin
    if (rst) tick <= 1'b0;
    else begin
      tick <= ($time / 40) % FRAME_CLKS == 0;
      if (tick) frame <= frame + 1;
    end
  end

  task automatic frames(input int n);          // let n game frames go by
    repeat (n) @(posedge tick);
    @(posedge clk);
  endtask

  task automatic press(input int who, input logic [6:0] b);   // press for 1 frame, then release
    if (who == 0) pad0 = b; else pad1 = b;
    frames(2);
    if (who == 0) pad0 = '0; else pad1 = '0;
    frames(2);
  endtask

  task automatic expect_true(input string what, input logic ok);
    if (ok) $display("PASS frame %4d  %s", frame, what);
    else begin $display("FAIL frame %4d  %s", frame, what); errors++; end
  endtask

  logic saw_regen = 1'b0, saw_rumble = 1'b0;
  always @(posedge clk) begin
    if (regen)     saw_regen  <= 1'b1;
    if (rumble[1]) saw_rumble <= 1'b1;
  end

  initial begin
    $dumpfile("tb_kk_game.vcd");
    $dumpvars(0, tb_kk_game);

    #200 rst = 1'b0;
    frames(4);
    expect_true("starts on character select", gstate == G_SELECT);

    press(0, 7'b0000010);                      // P1 right: AND -> OR
    expect_true("P1 picked OR", p1_char == C_OR);
    pad0 = 7'b0010000; pad1 = 7'b0010000;      // both lock in
    frames(2);
    pad0 = '0; pad1 = '0;
    frames(3);
    expect_true("both locked in -> INTRO", gstate == G_INTRO);

    frames(INTRO_LEN + 2);
    expect_true("regen pulsed for a new background", saw_regen);
    expect_true("intro done -> FIGHT", gstate == G_FIGHT);
    expect_true("round clock starts at 60", secs == 6'd60);

    pad0 = 7'b0000010;                         // P1 walks right
    frames(45);
    expect_true("P1 walked right", p1_x > 10'd300);
    pad0 = '0;
    frames(2);

    for (int i = 0; i < 6; i++) begin          // tap attack
      pad0 = 7'b0010000; frames(2);
      pad0 = '0;         frames(2);
    end
    frames(10);
    expect_true("P2 took damage", p2_hp < 7'(HP_MAX));
    expect_true("P2 rumble fired on the hit", saw_rumble);

    frames(20);
    if (errors == 0) $display("tb_kk_game: ALL TESTS PASSED");
    else             $display("tb_kk_game: %0d TEST(S) FAILED", errors);
    $finish;
  end
endmodule
