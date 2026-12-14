// uart_rx.sv - serial (UART) receiver: 8 data bits, no parity, 1 stop bit.
//
// One byte on the wire looks like this:
//   idle (1) | start (0) | 8 data bits, lowest bit first | stop (1)
// Each bit lasts CLKS_PER_BIT clocks (25 MHz / 115200 baud = 217).
//
// How it works:
//   - Two flip-flops sync the wire to our clock.
//   - A state machine steps IDLE -> START -> DATA -> STOP -> IDLE.
//   - A counter times each bit and a shift register collects them.
// START checks the line again half a bit later to ignore short glitches,
// so every data bit is read in the middle of its time slot.

module uart_rx #(
  parameter int CLKS_PER_BIT = 434
) (
  input  logic       clk,
  input  logic       rst,         // synchronous, active high
  input  logic       rx,          // serial line from the controller
  output logic [7:0] data,        // last byte received
  output logic       valid,       // 1-clock pulse: data holds a new byte
  output logic       frame_err    // 1-clock pulse: stop bit was missing
);
  localparam int CW = $clog2(CLKS_PER_BIT);

  typedef enum logic [1:0] {IDLE, START, DATA, STOP} state_t;
  state_t        state;
  logic          rx_s1, rx_s2;    // synchronizer stages (idle line = 1)
  logic [CW-1:0] clk_cnt;         // clocks spent in the current bit
  logic [2:0]    bit_idx;         // which data bit is being received
  logic [7:0]    shift;           // bits collected so far, LSB first

  // 2-FF synchronizer
  always_ff @(posedge clk) begin
    if (rst) begin
      rx_s1 <= 1'b1;
      rx_s2 <= 1'b1;
    end else begin
      rx_s1 <= rx;
      rx_s2 <= rx_s1;
    end
  end

  // receiver FSM
  always_ff @(posedge clk) begin
    if (rst) begin
      state     <= IDLE;
      clk_cnt   <= '0;
      bit_idx   <= '0;
      shift     <= '0;
      data      <= '0;
      valid     <= 1'b0;
      frame_err <= 1'b0;
    end else begin
      valid     <= 1'b0;
      frame_err <= 1'b0;

      case (state)
        IDLE: begin
          clk_cnt <= '0;
          if (!rx_s2) state <= START;                 // falling edge = start bit
        end

        START: begin                                  // wait to the middle of the start bit
          if (clk_cnt == CW'((CLKS_PER_BIT - 1) / 2)) begin
            clk_cnt <= '0;
            bit_idx <= '0;
            state   <= rx_s2 ? IDLE : DATA;           // still low? real start bit
          end else begin
            clk_cnt <= clk_cnt + 1'b1;
          end
        end

        DATA: begin                                   // one full bit later = middle of next bit
          if (clk_cnt == CW'(CLKS_PER_BIT - 1)) begin
            clk_cnt <= '0;
            shift   <= {rx_s2, shift[7:1]};           // LSB arrives first
            if (bit_idx == 3'd7) state <= STOP;
            else                 bit_idx <= bit_idx + 1'b1;
          end else begin
            clk_cnt <= clk_cnt + 1'b1;
          end
        end

        STOP: begin
          if (clk_cnt == CW'(CLKS_PER_BIT - 1)) begin
            clk_cnt <= '0;
            state   <= IDLE;
            if (rx_s2) begin                          // stop bit must be 1
              data  <= shift;
              valid <= 1'b1;
            end else begin
              frame_err <= 1'b1;                      // byte thrown away
            end
          end else begin
            clk_cnt <= clk_cnt + 1'b1;
          end
        end

        default: state <= IDLE;
      endcase
    end
  end
endmodule
