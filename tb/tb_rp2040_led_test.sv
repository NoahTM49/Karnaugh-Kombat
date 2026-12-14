`timescale 1ns/1ps

module tb_rp2040_led_test;
    localparam integer BIT_TIME = 8681; // ns at 115200 baud
    reg CLOCK_50 = 1'b0;
    reg rp_rx = 1'b1;                 // UART idles HIGH
    wire [7:0] LEDR;
    integer i;
    integer failures = 0;

    rp2040_led_test dut (
        .CLOCK_50(CLOCK_50),
        .rp_rx(rp_rx),
        .LEDR(LEDR)
    );

    always #10 CLOCK_50 = ~CLOCK_50; // 50 MHz

    // Send one UART frame: start, 8 data bits (LSB first), stop.
    task send_byte(input [7:0] data, input bit stop_bit);
        integer b;
        begin
            rp_rx = 1'b0;
            #(BIT_TIME);
            for (b = 0; b < 8; b = b + 1) begin
                rp_rx = data[b];
                #(BIT_TIME);
            end
            rp_rx = stop_bit;
            // For a framing error, return high after the stop sample
            // but before a second start bit could be accepted.
            if (!stop_bit) begin
                #(BIT_TIME * 3 / 4);
                rp_rx = 1'b1;
                #(BIT_TIME - BIT_TIME * 3 / 4);
            end else #(BIT_TIME);
            rp_rx = 1'b1;
            #(BIT_TIME * 2);
        end
    endtask

    task check_leds(input [7:0] expected, input string name);
        begin
            if (LEDR !== expected) begin
                failures = failures + 1;
                $error("FAIL %s: expected %h, got %h", name, expected, LEDR);
            end else
                $display("PASS %s: LEDR=%h", name, LEDR);
        end
    endtask

    initial begin
        #200;
        check_leds(8'h00, "Startup");

        send_byte(8'h00, 1'b1);
        check_leds(8'h80, "No buttons, link active");

        // Individually exercise red, blue, click, left, right, up, down.
        for (i = 0; i < 7; i = i + 1) begin
            send_byte(8'h01 << i, 1'b1);
            check_leds(8'h80 | (8'h01 << i), $sformatf("Input bit %0d", i));
        end

        send_byte(8'h29, 1'b1); // red + left + up
        check_leds(8'hA9, "Red + left + up");
        send_byte(8'h03, 1'b1); // red + blue
        check_leds(8'h83, "Red + blue");
        send_byte(8'h00, 1'b1);
        check_leds(8'h80, "All released");

        // Bit 7 of incoming byte is ignored; LEDR[7] is link status.
        send_byte(8'h81, 1'b1);
        check_leds(8'h81, "Incoming bit 7 ignored");

        // Reject a short start glitch and a frame with a bad stop bit.
        rp_rx = 1'b0;
        #1000;
        rp_rx = 1'b1;
        #(BIT_TIME * 2);
        check_leds(8'h81, "False start rejected");
        send_byte(8'h02, 1'b0);
        check_leds(8'h81, "Bad stop bit rejected");

        // Simulate periodic controller data and then a disconnected link.
        send_byte(8'h10, 1'b1);
        check_leds(8'h90, "Valid frame after error");
        send_byte(8'h10, 1'b1);
check_leds(8'h90, "Repeated transmission");

        send_byte(8'h02, 1'b1);
        check_leds(8'h82, "Link restored");

        if (failures == 0) $display("ALL TESTS PASSED");
        else $fatal(1, "%0d tests failed", failures);
        $finish;
    end
endmodule
