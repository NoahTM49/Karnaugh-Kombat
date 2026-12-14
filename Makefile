# Karnaugh Kombat - Verilator flows (Linux / WSL / macOS)
#   make tb      -> run both self-checking testbenches (prints PASS / FAIL)
#   make test    -> scripted best-of-3 match, saves frames to test_frames/ and prints HP
#   make lint    -> check the whole design, including the DE2-115 top level

RTL = rtl/kk_font_pkg.sv rtl/kk_pkg.sv rtl/kk_draw_pkg.sv rtl/background.sv rtl/vga.sv \
      rtl/kk_game.sv rtl/fighter_art.sv rtl/proj_art.sv rtl/kk_render.sv rtl/kk_core.sv

VFLAGS = --cc --exe --build -j 0 -O3 --top-module kk_core \
         -Wno-WIDTH -Wno-fatal -Wno-lint -Wno-style --x-assign fast --x-initial fast \
         -CFLAGS "-O2"

TBFLAGS = --binary --timing -Wno-fatal -Wno-WIDTH -Wno-lint -Wno-style

.PHONY: tb test lint clean

tb:
	verilator $(TBFLAGS) --top-module tb_controller_rx --Mdir obj_tb_rx \
	  rtl/uart_rx.sv rtl/controller_rx.sv tb/tb_controller_rx.sv
	./obj_tb_rx/Vtb_controller_rx
	verilator $(TBFLAGS) --top-module tb_kk_game --Mdir obj_tb_game \
	  rtl/kk_font_pkg.sv rtl/kk_pkg.sv rtl/kk_game.sv tb/tb_kk_game.sv
	./obj_tb_game/Vtb_kk_game

obj_test/Vkk_core: $(RTL) sim/headless.cpp
	verilator $(VFLAGS) --Mdir obj_test $(RTL) sim/headless.cpp

test: obj_test/Vkk_core
	mkdir -p test_frames
	./obj_test/Vkk_core test_frames sim/script_demo.txt

lint:
	verilator --lint-only --top-module KKVga -Wno-WIDTH -Wno-lint -Wno-style $(RTL) rtl/uart_rx.sv rtl/controller_rx.sv rtl/KKVga.sv

clean:
	rm -rf obj_test obj_tb_rx obj_tb_game test_frames *.vcd
