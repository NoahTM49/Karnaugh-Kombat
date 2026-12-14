#!/usr/bin/env python3
"""
wave_plot.py - draws a waveform figure (like a ModelSim wave window) from a VCD.

    python3 wave_plot.py tb_controller_rx.vcd rx_wave.png
    python3 wave_plot.py tb_kk_game.vcd game_wave.png

Each testbench has a signal list below: (full VCD path, label, how to print it).
"""
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Polygon

def parse_vcd(path, wanted):
    ids, tscale, changes, t = {}, 1, {w: [] for w in wanted}, 0
    scope = []
    with open(path) as f:
        for line in f:
            tok = line.split()
            if not tok: continue
            if tok[0] == "$scope": scope.append(tok[2])
            elif tok[0] == "$upscope": scope.pop()
            elif tok[0] == "$var":
                name = ".".join(scope[1:] + [tok[4]])
                if name in wanted: ids.setdefault(tok[3], []).append(name)
            elif tok[0] == "$timescale":
                pass
            elif tok[0].startswith("#"):
                t = int(tok[0][1:])
            elif tok[0][0] in "01xz" and len(tok) == 1:
                v, i = tok[0][0], tok[0][1:]
                for n in ids.get(i, []): changes[n].append((t, v))
            elif tok[0][0] == "b":
                v, i = tok[0][1:], tok[1]
                for n in ids.get(i, []): changes[n].append((t, v))
    return changes, t

def to_int(v):
    try: return int(v, 2)
    except ValueError: return None

def plot(changes, t_end, sigs, out, xscale, xlabel, title, windows=None):
    n = len(sigs)
    fig, ax = plt.subplots(figsize=(11, 0.40 * n + 1.0), dpi=200)
    ink, trace, bus = "#1a1a1a", "#0b6e3c", "#1f4e9c"
    for row, (name, label, fmt) in enumerate(sigs):
        y0 = n - 1 - row
        ax.text(-0.006, y0 + 0.4, label, ha="right", va="center", fontsize=9.5, family="monospace",
                transform=ax.get_yaxis_transform(), color=ink)
        ax.axhline(y0 - 0.1, color="#e4e4e4", lw=0.6, zorder=0)
        ch = changes[name]
        if not ch: continue
        segs = []
        for k, (t, v) in enumerate(ch):
            t2 = ch[k + 1][0] if k + 1 < len(ch) else t_end
            if t2 > t: segs.append((t * xscale, t2 * xscale, v))
        if fmt == "bit":
            xs, ys = [], []
            for a, b, v in segs:
                h = y0 + (0.75 if v == "1" else 0.05)
                xs += [a, b]; ys += [h, h]
            ax.plot(xs, ys, color=trace, lw=1.1, drawstyle="default")
        else:
            for a, b, v in segs:
                iv = to_int(v)
                txt = fmt(iv) if iv is not None else "X"
                d = min(0.0035 * (t_end * xscale), (b - a) / 2)
                poly = [(a, y0 + 0.4), (a + d, y0 + 0.75), (b - d, y0 + 0.75), (b, y0 + 0.4), (b - d, y0 + 0.05), (a + d, y0 + 0.05)]
                ax.add_patch(Polygon(poly, closed=True, fill=True, fc="#eef3fb", ec=bus, lw=0.9))
                if (b - a) > 0.035 * t_end * xscale * len(txt) / 6:
                    ax.text((a + b) / 2, y0 + 0.4, txt, ha="center", va="center", fontsize=8, color=ink, family="monospace")
    if windows:
        for a, b, lab in windows:
            ax.axvspan(a, b, color="#ffd84a", alpha=0.18, lw=0)
            ax.text((a + b) / 2, n - 0.05, lab, ha="center", va="bottom", fontsize=8.5, color="#7a5a00")
    ax.set_xlim(0, t_end * xscale)
    ax.set_ylim(-0.2, n + 0.35)
    ax.set_yticks([])
    for s in ("left", "right", "top"): ax.spines[s].set_visible(False)
    ax.set_xlabel(xlabel, fontsize=10)
    ax.tick_params(axis="x", labelsize=9)
    ax.set_title(title, fontsize=11.5, loc="left", fontweight="bold", pad=14)
    fig.subplots_adjust(left=0.17, right=0.99, top=0.9, bottom=0.12)
    fig.savefig(out, dpi=200)

RX = "tb_controller_rx"
GAME = "tb_kk_game"
GSTATE = ["SELECT", "INTRO", "FIGHT", "ROUNDEND", "MATCHEND"]
PSTATE = ["IDLE", "ATTACK", "AIR", "AIRATK", "DUCK", "DUCKATK", "BLOCK", "STUN", "ULT", "LOCKED", "KO", "WIN"]
CHAR = ["AND", "OR", "MEALY", "MOORE", "FF", "LFSR", "ALU", "CNT"]

if __name__ == "__main__":
    vcd, out = sys.argv[1], sys.argv[2]
    if RX in vcd:
        sigs = [(f"{RX}.rx", "rx (serial in)", "bit"),
                (f"{RX}.dut.u_rx.state", "uart_rx.state", lambda v: ["IDLE", "START", "DATA", "STOP"][v]),
                (f"{RX}.dut.u_rx.bit_idx", "uart_rx.bit_idx", lambda v: str(v)),
                (f"{RX}.dut.u_rx.valid", "uart_rx.valid", "bit"),
                (f"{RX}.dut.u_rx.data", "uart_rx.data", lambda v: f"{v:02X}"),
                (f"{RX}.buttons", "buttons[6:0]", lambda v: f"{v:07b}"),
                (f"{RX}.link_ok", "link_ok", "bit")]
        ch, tend = parse_vcd(vcd, [s[0] for s in sigs])
        # VCD time unit is 1 ps here -> microseconds
        plot(ch, tend, sigs, out, 1e-6, "time (µs)",
             "Figure 4. tb_controller_rx: 0x95 and 0xC2 set the buttons, 0x3A is ignored, silence times out")
    else:
        sigs = [(f"{GAME}.gstate", "gstate", lambda v: GSTATE[v] if v < 5 else str(v)),
                (f"{GAME}.regen", "regen", "bit"),
                (f"{GAME}.secs", "secs", lambda v: str(v)),
                (f"{GAME}.p1_char", "P1 fighter", lambda v: CHAR[v]),
                (f"{GAME}.p1_state", "P1 state", lambda v: PSTATE[v] if v < 12 else str(v)),
                (f"{GAME}.p1_x", "P1 x", lambda v: str(v)),
                (f"{GAME}.p2_state", "P2 state", lambda v: PSTATE[v] if v < 12 else str(v)),
                (f"{GAME}.p2_hp", "P2 HP", lambda v: str(v)),
                (f"{GAME}.rumble", "rumble[1:0]", lambda v: f"{v:02b}")]
        ch, tend = parse_vcd(vcd, [s[0] for s in sigs])
        frame_ps = 16 * 40_000          # 16 clocks of 40 ns per game frame (ps)
        plot(ch, tend, sigs, out, 1 / frame_ps, "game frame (tick)",
             "Figure 5. tb_kk_game: select → intro → fight, P1 walks in and attacks, P2 is hit")
