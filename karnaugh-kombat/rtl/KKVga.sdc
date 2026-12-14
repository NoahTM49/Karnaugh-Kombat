# KKVga.sdc - timing constraints for the DE2-115.

# 50 MHz board clock, and the 25 MHz pixel clock made by dividing it by 2
create_clock -name CLOCK_50 -period 20.000 [get_ports CLOCK_50]
create_generated_clock -name vgaclk -source [get_ports CLOCK_50] -divide_by 2 \
    [get_registers {vgaclk}]
derive_clock_uncertainty

# kk_game updates once per frame, on "tick". Its inputs only change on a tick,
# so its logic has a whole frame to settle. Allow these paths up to 8 clocks
# so Quartus doesn't report them as timing failures.
set game_src [get_registers {*game|pl* *game|pj* *game|in* *game|prev* *game|lfsr[*] \
                             *game|gstate* *game|gtimer* *game|sub* *game|secs* \
                             *game|round* *game|fcnt* *game|rwin* *game|end_time*}]
set_multicycle_path -setup -end 8 -from $game_src -to [get_registers {*game|*}]
set_multicycle_path -hold  -end 7 -from $game_src -to [get_registers {*game|*}]

# Controller inputs and switches are slow and synced in logic, so skip timing on them
set_false_path -from [get_ports {GPIO[*] SW[*] KEY[*]}]
set_false_path -to   [get_ports {GPIO[*] LEDR[*] LEDG[*]}]
