// tb_controller_rx.sv - testbench for controller_rx (and the uart_rx inside it).
//
// Acts like a controller: sends bytes at 115200 baud (25 MHz clock),
// then checks the button bits that come out.
//
//   1. 0x95 -> button byte: attack, up and left pressed
//   2. 0x3A -> top bit is 0 (debug text), so it must be ignored
//   3. 0xC2 -> button byte: ult and right pressed
//   4. silence -> after the timeout, the link drops and every button is released
//
// The timeout is shortened to 9000 clocks (360 us) so it fits in the waveform.
// On the board it is 2,500,000 clocks (100 ms).

`timescale 1ns / 1ps
module tb_controller_rx;
  localparam int CLKS_PER_BIT = 217;            // 25 MHz / 115200
  localparam int TIMEOUT_CLKS = 9000;
  localparam real CLK_NS = 40.0;                // 25 MHz
  localparam real BIT_NS = CLKS_PER_BIT * CLK_NS;

  logic       clk = 1'b0, rst = 1'b1, rx = 1'b1;
  logic [6:0] buttons;
  logic       link_ok;
  int         errors = 0;

  controller_rx #(.CLKS_PER_BIT(CLKS_PER_BIT), .TIMEOUT_CLKS(TIMEOUT_CLKS)) dut (
    .clk(clk), .rst(rst), .rx(rx), .buttons(buttons), .link_ok(link_ok));

  always #(CLK_NS / 2) clk = ~clk;

  // send one byte the way the Arduino's UART does
  task automatic send_byte(input logic [7:0] b);
    rx = 1'b0;  #(BIT_NS);                      // start bit
    for (int i = 0; i < 8; i++) begin
      rx = b[i]; #(BIT_NS);                     // data, LSB first
    end
    rx = 1'b1;  #(BIT_NS);                      // stop bit
  endtask

  task automatic check(input string what, input logic [6:0] want_buttons, input logic want_link);
    if (buttons !== want_buttons || link_ok !== want_link) begin
      $display("FAIL %-28s buttons=%b link_ok=%b (expected %b %b)", what, buttons, link_ok, want_buttons, want_link);
      errors++;
    end else
      $display("PASS %-28s buttons=%b link_ok=%b", what, buttons, link_ok);
  endtask

  initial begin
    $dumpfile("tb_controller_rx.vcd");
    $dumpvars(0, tb_controller_rx);

    #(10 * CLK_NS) rst = 1'b0;
    #(20 * CLK_NS);
    check("after reset", 7'b0000000, 1'b0);

    send_byte(8'h95);                            // attack + up + left
    #(10 * CLK_NS);
    check("0x95 attack+up+left", 7'b0010101, 1'b1);

    #(8 * BIT_NS);
    send_byte(8'h3A);                            // debug byte, top bit 0
    #(10 * CLK_NS);
    check("0x3A ignored", 7'b0010101, 1'b1);

    #(8 * BIT_NS);
    send_byte(8'hC2);                            // ult + right
    #(10 * CLK_NS);
    check("0xC2 ult+right", 7'b1000010, 1'b1);

    #((TIMEOUT_CLKS + 200) * CLK_NS);           // controller goes quiet
    check("timeout releases buttons", 7'b0000000, 1'b0);

    if (errors == 0) $display("tb_controller_rx: ALL TESTS PASSED");
    else             $display("tb_controller_rx: %0d TEST(S) FAILED", errors);
    $finish;
  end
endmodule
