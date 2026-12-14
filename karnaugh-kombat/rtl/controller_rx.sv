// controller_rx.sv - turns one controller's serial bytes into 7 button bits.
//
// The controller sends one byte about every 15 ms (115200 baud, 8N1):
//   bit 7    = always 1 (marks a button byte)
//   bits 6:0 = ult, block, attack, down, up, right, left (1 = pressed)
// Bytes with bit 7 = 0 (Arduino debug text) are ignored.
// If no byte arrives for TIMEOUT_CLKS clocks, every button is released,
// so an unplugged controller can't leave a button stuck on.

module controller_rx #(
  parameter int CLKS_PER_BIT = 217,        // 25 MHz / 115200 baud
  parameter int TIMEOUT_CLKS = 2_500_000   // 100 ms at 25 MHz
) (
  input  logic       clk,
  input  logic       rst,
  input  logic       rx,
  output logic [6:0] buttons,              // {ult, block, attack, down, up, right, left}
  output logic       link_ok               // a button byte arrived recently
);
  logic [7:0] data;
  logic       valid, frame_err;

  uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
    .clk, .rst, .rx, .data, .valid, .frame_err
  );

  localparam int TW = $clog2(TIMEOUT_CLKS + 1);
  logic [TW-1:0] idle_cnt;

  always_ff @(posedge clk) begin
    if (rst) begin
      buttons  <= '0;
      link_ok  <= 1'b0;
      idle_cnt <= '0;
    end else if (valid && data[7]) begin                 // a button byte
      buttons  <= data[6:0];
      link_ok  <= 1'b1;
      idle_cnt <= '0;
    end else if (idle_cnt == TW'(TIMEOUT_CLKS)) begin    // controller went quiet
      buttons  <= '0;
      link_ok  <= 1'b0;
    end else begin
      idle_cnt <= idle_cnt + 1'b1;
    end
  end
endmodule
