# Karnaugh Kombat

**A two-player fighting game built entirely in FPGA hardware: no processor, no software, just SystemVerilog.**

🏆 **1st place of 56 teams, UNLV ECE Junior Design Competition (December 2026)**

<p align="center"><img src="media/gameplay.gif" width="560" alt="Karnaugh Kombat running on the DE2-115"></p>

▶️ **[Watch the full 1-minute demo on YouTube](https://www.youtube.com/watch?v=oIcZQGN9OkA)**

Eight fighters, each based on a digital-logic concept, battle in best-of-3 rounds on a 640×480 VGA display. Every round gets a new randomly generated background. Two homemade microcontroller controllers send their buttons to the FPGA over serial and buzz when their player gets hit.

Built by **Noah Morgan** and **Truss Erb** for CPE 200L (Digital Logic Design Lab) at the University of Nevada, Las Vegas, on a Terasic DE2-115 (Intel Cyclone IV E).

---

## Highlights

| | |
|---|---|
| **All hardware** | The game is state machines, counters and datapaths running on the FPGA. Nothing runs on a CPU. |
| **Pixels computed on the fly** | No frame buffer and no stored sprites. A 2-stage pipelined renderer works out every pixel's color 25 million times a second and draws each fighter from geometry. |
| **Custom controllers** | An Arduino Nano and a Seeed XIAO RP2040, each with a joystick, two buttons and rumble motors in a 3D-printed case, talking to the FPGA over UART at 115,200 baud. |
| **Verified** | Two self-checking SystemVerilog testbenches, 14/14 checks passing. |

### At a glance

| Spec | Value |
|---|---|
| Board | Terasic DE2-115 (Intel Cyclone IV E, EP4CE115F29C7) |
| Language | SystemVerilog (Quartus II 13.1 compatible) |
| Clock | 25 MHz (board's 50 MHz divided by 2) |
| Video | 640 × 480 VGA at 60 Hz |
| Game update | Once per frame (60 Hz) |
| Controller link | UART, 115,200 baud 8N1, 1 byte every 15 ms, 100 ms timeout |
| Match | 8 fighters, best of 3, 60-second rounds, 16 projectile slots |

![The DE2-115 with both controllers](media/setup.jpg)

---

## How it works

### System overview

![System block diagram](docs/fig1_system.png)

Each controller connects to the DE2-115's 40-pin GPIO header with four wires: power, ground, TX (buttons in) and rumble (out). The Nano is a 5 V part, so its TX passes through a 1 kΩ / 2 kΩ voltage divider down to 3.3 V. The XIAO is already 3.3 V. Inside the FPGA, two `controller_rx` blocks turn the serial bytes into 7 button bits each, and `kk_core` produces the VGA output and the two rumble signals.

### Inside `kk_core`

![Submodules of kk_core](docs/fig2_kk_core.png)

| Module | Job |
|---|---|
| `vgaController` | Counts through all 800 × 525 positions per frame and outputs the pixel `x, y` and sync pulses |
| `videoGen` | Draws the random scenery (sun or moon, mountains, snow, river, clouds) and makes a new scene when asked |
| `kk_game` | The rules. Once per frame: round state machine, both player state machines, hit detection, 16 projectiles, health, ult meters, the clock and rumble |
| `kk_render` | Stage A works out every layer for the current pixel (background, 2 fighters, 16 projectiles, HUD). Stage B picks the top one and adds an outline |
| `fighter_art`, `proj_art` | Draw one fighter or one projectile from shapes and math (2 and 16 copies) |

The renderer takes two clocks, so the sync signals are delayed two clocks to match.

### Game logic

![Round and player state machines](docs/fig3_fsms.png)

| Part | How it works |
|---|---|
| **Round FSM** | SELECT → INTRO → FIGHT → ROUNDEND, looping until someone wins two rounds, then MATCHEND |
| **Player FSM** | One per fighter. States include IDLE, ATTACK, AIR, DUCK, BLOCK, STUN and ULT |
| **Move table** | Attack states count frames against that fighter's entry in `kk_pkg.sv` (timing, reach, damage, stun, projectiles). One state machine runs all eight fighters; only the table entries change |
| **Timing** | The game updates once per frame on a `tick` pulse at the start of vertical blanking, so its logic has a whole frame to settle. The `.sdc` file tells Quartus this with multicycle constraints |

| Round state | Moves on when |
|---|---|
| SELECT | Both players lock in a fighter |
| INTRO | 120 frames of "ROUND n … FIGHT!" have passed |
| FIGHT | A fighter is knocked out or the clock reaches 0 |
| ROUNDEND | 180 frames pass; back to INTRO, or MATCHEND if someone has 2 wins |
| MATCHEND | A player presses attack (back to SELECT) |

---

## The controllers

<p align="center"><img src="media/controller.jpg" width="380" alt="A controller in its 3D-printed case"></p>

| | P1: Arduino Nano | P2: Seeed XIAO RP2040 |
|---|---|---|
| Logic level | 5 V (TX goes through a divider) | 3.3 V (direct) |
| Attack / Block | D2 / D3 | D2 / D3 |
| Stick X / Y / click (ult) | A7 / A6 / A5 | A0 / A1 / D4 |
| TX → FPGA | TX (D1) → 1 kΩ → `GPIO[11]`, 2 kΩ to GND | D6 → `GPIO[27]` |
| Rumble ← FPGA | `GPIO[10]` → D7 (10 kΩ pull-down) | `GPIO[26]` → D9 |
| Motors | D5 PWM → 470 Ω → 2N2222 | D10 PWM → 470 Ω → 2N2222 |

Every 15 ms the firmware reads the inputs and sends one byte:

```
bit   7   6     5      4       3     2    1      0
      1   ULT   BLOCK  ATTACK  DOWN  UP   RIGHT  LEFT
```

Bit 7 is always 1, so the FPGA ignores any stray debug text, since ASCII characters have bit 7 = 0. If no byte arrives for 100 ms, the link drops and that player's buttons are released, so a pulled cable can't leave a button stuck on.

---

## The fighters

| Fighter | Style | Ultimate |
|---|---|---|
| **AND** | Slow and heavy: both fists together hit hardest | **ALL ONES:** a giant screen-shaking slam |
| **OR** | Fast and light: quick alternating punches | **ANY HIGH:** an 8-punch flurry |
| **MEALY** | Shoots `x/y` transition labels; extra damage against an attacking opponent | **1/1 OUT:** a big beam |
| **MOORE** | S0 → S1 → S2 state combo shown on its body | **STATE LOCK:** freezes the opponent |
| **FLIP-FLOP** | Throws its flip-flops (sandals) | **CLOCK EDGE:** sandals rain down on each clock edge |
| **LFSR** | Random damage from its own shift register | **SHIFT STORM:** random bits rain down |
| **ALU** | ADD, SUB (heals) and XOR (steals ult meter) | **OVERFLOW:** fires `FFFF` that wraps around the screen |
| **COUNTER** | Each hit in a row does more damage | **TERMINAL COUNT:** a 3-2-1 bomb |

### Controls

| Input | Standing | In the air | Ducking |
|---|---|---|---|
| Stick left / right | Walk | Drift | |
| Stick up / down | Jump / duck | | |
| Attack | Combo (tap again mid-hit to chain) | Air attack (one per jump) | Low attack |
| Block (hold) | Block, facing the attacker | | |
| Stick click | **Ultimate** when the meter is full | | |

Landing hits, taking hits and blocking all fill the ult meter. Ultimates can't be blocked.

<p align="center"><img src="media/select_screen.jpg" width="560" alt="Character select on the real monitor"></p>

---

## Verification

### ModelSim: UART bring-up test

![ModelSim waveform of the UART receiver test](docs/modelsim_uart_test.png)

Our first test of the controller link, run in ModelSim (`tb_rp2040_led_test.sv`). A simulated RP2040 sends a walking-1 pattern (`01`, `02`, `04` … `40`) and then a few mixed bytes on `rp_rx`. For every byte you can see `uart_state` step through the receiver states while `bit_index` counts the 8 data bits, then `rx_byte` latches the value and `LEDR` shows it on the board's LEDs.

### Self-checking testbenches

Two self-checking testbenches print PASS or FAIL for every check. The waveforms below come from running them in Verilator; `tb/wave_plot.py` draws each figure from the simulator's waveform (VCD) output.

| Testbench | Checks | What it proves |
|---|---|---|
| `tb_controller_rx` | 5 / 5 pass | Valid button bytes set the right buttons, a debug byte (bit 7 = 0) is ignored, and silence times the link out and releases every button |
| `tb_kk_game` | 9 / 9 pass | Both players lock in, the intro lasts exactly 120 frames, P1 walks over and attacks, and P2 loses health, gets stunned and its rumble turns on |

**`tb_controller_rx`** plays the role of a controller at 115,200 baud.

![tb_controller_rx waveform](docs/fig4_tb_controller_rx.png)

**`tb_kk_game`** speeds up the frame tick so a whole match sequence simulates quickly.

![tb_kk_game waveform](docs/fig5_tb_kk_game.png)

---

## Build and run

### FPGA (Quartus II 13.1 or newer)

`rtl/` is a complete Quartus project. `KKVga.qsf` sets the device (EP4CE115F29C7), the file order and every DE2-115 pin used.

1. Open `rtl/KKVga.qpf` in Quartus.
2. **Processing → Start Compilation.**
3. **Tools → Programmer**, then load `output_files/KKVga.sof` onto the board.

The board works without controllers too: flip **SW[17]** up and use SW[6:0] for P1 and SW[13:7] for P2. The green LEDs show each controller's link, and the red LEDs show the buttons the FPGA sees. Press **KEY[0]** to reset.

### Controllers (Arduino IDE)

| Controller | Sketch | Notes |
|---|---|---|
| Nano (P1) | `controller/kk_controller_nano/` | Unplug the TX wire while uploading, since it shares the USB serial line |
| XIAO RP2040 (P2) | `controller/kk_controller_xiao/` | Select the *Seeed XIAO RP2040* board |

If a stick's directions are reversed, set `SWAP_LR` / `SWAP_UD` at the top of the sketch.

| GPIO header pin | Signal |
|---|---|
| 14 (`GPIO[11]`) | P1 TX in, through the divider |
| 13 (`GPIO[10]`) | P1 rumble out |
| 32 (`GPIO[27]`) | P2 TX in |
| 31 (`GPIO[26]`) | P2 rumble out |
| 11 / 12 | 5 V / GND for the Nano |
| 29 / 30 | 3.3 V / GND for the XIAO |

### Simulation (Verilator)

| Command | What it does |
|---|---|
| `make tb` | Runs both self-checking testbenches |
| `make lint` | Lints the full design, including the board top level |
| `make test` | Simulates a scripted best-of-3 match and saves frames to `test_frames/` |

---

## Repository layout

| Folder | Contents |
|---|---|
| `rtl/` | SystemVerilog design + Quartus project (`.qpf`, `.qsf`, `.sdc`) |
| `tb/` | Self-checking testbenches + waveform plotting script |
| `sim/` | Frame-by-frame Verilator simulator and demo script |
| `controller/` | Arduino firmware for both controllers |
| `docs/` | Block diagrams and testbench waveforms |
| `media/` | Photos and gameplay GIF |

| File (`rtl/`) | Purpose |
|---|---|
| `KKVga.sv` | Top level: clock, reset, GPIO, LEDs, switch fallback |
| `controller_rx.sv` | Serial byte → 7 button bits, 100 ms link timeout |
| `uart_rx.sv` | 115,200-baud 8N1 receiver |
| `kk_core.sv` | Connects video timing, background, game and renderer |
| `kk_game.sv` | Game rules, updated once per frame |
| `kk_render.sv` | 2-stage pixel pipeline |
| `fighter_art.sv` | Fighter drawing |
| `proj_art.sv` | Projectile drawing |
| `kk_pkg.sv` | Types, constants and the move table |
| `kk_draw_pkg.sv` | Circle, text and 7-segment helpers |
| `kk_font_pkg.sv` | 5×7 font |
| `vga.sv` | VGA timing controller (from the course lab) |
| `background.sv` | Random scenery generator (from our earlier lab) |

---

## What we learned

| Problem | Fix | Lesson |
|---|---|---|
| Quartus II 13.1 rejected newer SystemVerilog constructs | Rewrote each one in an older form | Check your tool's language support early |
| Every letter lost a column on the board, but not in simulation | Quartus sized a computed bit index differently; a `case` statement fixed it | Simulation isn't synthesis: test on hardware early |
| The game update is far too slow for one 40 ns clock | Capture inputs once per frame and declare multicycle paths | Give slow logic the time it really has |
| 5 V Nano TX into 3.3 V FPGA pins; a floating rumble input buzzed | 1 kΩ / 2 kΩ voltage divider; 10 kΩ pull-down | Mind your voltages and never leave inputs floating |

---

*Karnaugh Kombat: Noah Morgan and Truss Erb, CPE 200L, University of Nevada, Las Vegas, Fall 2026.*
