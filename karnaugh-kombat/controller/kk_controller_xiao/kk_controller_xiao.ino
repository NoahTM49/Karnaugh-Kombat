// Karnaugh Kombat - Player 2 controller (Seeed XIAO RP2040)
//
// Sends the same byte as the Nano controller every 15 ms, on TX pin D6:
//   bit 7 = 1, bit 6 = ULT, bit 5 = BLOCK, bit 4 = ATTACK,
//   bit 3 = DOWN, bit 2 = UP, bit 1 = RIGHT, bit 0 = LEFT
//   115200 baud, 8N1.
//
// Wiring:
//   Joystick:  VRx -> A0, VRy -> A1, SW -> D4, +V -> 3V3, GND -> GND
//   Buttons:   Attack -> D2, Block -> D3 (other leg -> GND)
//   Motors:    D10 (PWM) -> 470 ohm -> 2N2222 base
//   To FPGA:   TX (D6) -> GPIO[27] directly (already 3.3 V, no divider)
//   From FPGA: GPIO[26] -> D9 (HIGH = rumble)
//   Power:     header pin 29 (3.3 V) -> XIAO 3V3, pin 30 (GND) -> XIAO GND
//
// In the Arduino IDE, pick the "Seeed XIAO RP2040" board.
// Serial1 (D6/D7) talks to the FPGA and Serial is USB, so uploads never conflict.

const int ATK_BTN   = D2;
const int BLK_BTN   = D3;
const int JOY_SW    = D4;
const int JOY_X     = A0;
const int JOY_Y     = A1;
const int RUMBLE_IN = D9;
const int MOTOR     = D10;

// Stick thresholds (0-1023 with the stick on 3V3, center is about 512)
const int LO = 300;
const int HI = 700;
const bool SWAP_LR = true;
const bool SWAP_UD = true;

// Motor strength. Motors' red wire on 5V: keep 150-170. On 3V3: use about 220.
const int RUMBLE_PWM = 150;

void setup() {
  pinMode(ATK_BTN, INPUT_PULLUP);
  pinMode(BLK_BTN, INPUT_PULLUP);
  pinMode(JOY_SW,  INPUT_PULLUP);
  pinMode(RUMBLE_IN, INPUT_PULLDOWN);   // LOW when the FPGA wire is unplugged
  pinMode(MOTOR, OUTPUT);
  analogWrite(MOTOR, 0);
  Serial1.begin(115200);

  for (int i = 0; i < 2; i++) {         // two buzzes at power-up
    analogWrite(MOTOR, RUMBLE_PWM); delay(120);
    analogWrite(MOTOR, 0);          delay(150);
  }
}

void loop() {
  int x = analogRead(JOY_X);
  int y = analogRead(JOY_Y);

  bool left  = x < LO;
  bool right = x > HI;
  bool up    = y < LO;
  bool down  = y > HI;
  if (SWAP_LR) { bool t = left; left = right; right = t; }
  if (SWAP_UD) { bool t = up;   up   = down;  down  = t; }

  bool atk = digitalRead(ATK_BTN) == LOW;
  bool blk = digitalRead(BLK_BTN) == LOW;
  bool ult = digitalRead(JOY_SW)  == LOW;

  byte state = 0x80
             | (ult   ? 0x40 : 0)
             | (blk   ? 0x20 : 0)
             | (atk   ? 0x10 : 0)
             | (down  ? 0x08 : 0)
             | (up    ? 0x04 : 0)
             | (right ? 0x02 : 0)
             | (left  ? 0x01 : 0);
  Serial1.write(state);

  analogWrite(MOTOR, digitalRead(RUMBLE_IN) == HIGH ? RUMBLE_PWM : 0);

  delay(15);
}
