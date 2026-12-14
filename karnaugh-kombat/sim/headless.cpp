// headless.cpp - runs the game in simulation (no window) and saves frames.
//   Usage: ./obj_test/Vkk_core <out_dir> <script.txt>
// Each script line: <frames> <p1 bits> <p2 bits> [snap name]
//   Bits are 7 characters for ult, block, attack, down, up, right, left
//   (for example 0010000 = attack). A snap name saves that frame as an image.

#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <vector>
#include <string>
#include <fstream>
#include <sstream>
#include <chrono>
#include "Vkk_core.h"
#include "verilated.h"

static const int W = 640, H = 480;

struct Sim {
  Vkk_core* top;
  std::vector<uint8_t> fb;
  int idx = 0;
  int prev_vs = 1;
  long frames = 0;
  Sim() : top(new Vkk_core), fb(W * H * 3, 0) {}
  void cycle() {
    top->vgaclk = 0; top->eval();
    top->vgaclk = 1; top->eval();
    if (top->blank_b) {
      if (idx < W * H) {
        fb[idx * 3 + 0] = top->r; fb[idx * 3 + 1] = top->g; fb[idx * 3 + 2] = top->b;
      }
      idx++;
    }
    if (prev_vs && !top->vsync) { idx = 0; frames++; }   // start of vertical sync
    prev_vs = top->vsync;
  }
  void frame() { long f = frames; while (frames == f) cycle(); }
  void save(const std::string& path) {
    FILE* f = std::fopen(path.c_str(), "wb");
    std::fprintf(f, "P6\n%d %d\n255\n", W, H);
    std::fwrite(fb.data(), 1, fb.size(), f);
    std::fclose(f);
  }
};

// '1' = held, '0' = released, 't' = tapped (pressed every other frame)
static uint8_t bits(const std::string& s, long frame = 0) {
  uint8_t v = 0;
  for (char c : s) v = (v << 1) | (c == '1' || (c == 't' && (frame & 1) == 0));
  return v;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  std::string out = argc > 1 ? argv[1] : "frames";
  std::string script = argc > 2 ? argv[2] : "";
  Sim s;
  s.top->reset = 1; s.top->pad0 = 0; s.top->pad1 = 0;
  for (int i = 0; i < 10; i++) s.cycle();
  s.top->reset = 0;
  auto t0 = std::chrono::steady_clock::now();
  std::ifstream in(script);
  std::string line;
  int snap = 0;
  FILE* rec = nullptr;                     // "rec <name>" ... "stop" = record every frame to <name>.mp4
  std::string rec_name;
  auto finish = [&]() { pclose(rec); rec = nullptr; };   // close the video file
  auto step = [&](const std::string& a, const std::string& b) {
    s.top->pad0 = bits(a, s.frames);
    s.top->pad1 = bits(b, s.frames);
    s.frame();
    if (rec) std::fwrite(s.fb.data(), 1, s.fb.size(), rec);
  };
  while (std::getline(in, line)) {
    if (line.empty() || line[0] == '#') continue;
    std::istringstream ls(line);
    // "<frames> <p1> <p2> [tag]"  or  "until <game state> <p1> <p2> [tag]"
    // (game states: 0 select, 1 intro, 2 fight, 3 round end, 4 match end)
    std::string first, a, b, tag;
    ls >> first >> a >> b >> tag;
    if (first == "rec") {
      if (rec) finish();
      rec_name = out + "/" + a;
      // real VGA frame rate is 25 MHz / (800 x 525) = 1250/21 fps
      std::string cmd = "ffmpeg -y -loglevel error -f rawvideo -pix_fmt rgb24 -s 640x480 -r 1250/21 -i - "
                        "-vf scale=1280:960:flags=neighbor -c:v libx264 -preset veryfast -crf 14 "
                        "-pix_fmt yuv420p " + rec_name + ".mp4";
      rec = popen(cmd.c_str(), "w");
      continue;
    }
    if (first == "stop") { if (rec) finish(); continue; }
    if (first == "until") {
      int want = std::stoi(a);
      a = b; b = tag; tag.clear(); ls >> tag;
      for (int i = 0; i < 20000 && s.top->gstate != want; i++) step(a, b);
    } else {
      int n = std::stoi(first);
      for (int i = 0; i < n; i++) step(a, b);
    }
    if (!tag.empty()) {
      char name[256];
      std::snprintf(name, sizeof name, "%s/%03d_%s.ppm", out.c_str(), snap++, tag.c_str());
      s.save(name);
      std::printf("frame %5ld %-12s P1 hp=%3d st=%2d | P2 hp=%3d st=%2d | state=%d\n", s.frames, tag.c_str(),
                  s.top->dbg_hp0, s.top->dbg_st0, s.top->dbg_hp1, s.top->dbg_st1, s.top->gstate);
      std::fflush(stdout);
    }
  }
  if (rec) finish();
  double secs = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
  std::printf("simulated %ld frames in %.1f s = %.1f fps\n", s.frames, secs, s.frames / secs);
  s.top->final();
  delete s.top;
  return 0;
}
