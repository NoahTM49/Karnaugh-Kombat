// Karnaugh Kombat - Player 1 controller (Arduino Nano)
//
// Every 15 ms, sends one byte to the FPGA on the TX pin (115200 baud, 8N1):
//   bit 7 = always 1 (so the FPGA can ignore anything else)
//   bit 6 = ULT (stick click)
//   bit 5 = BLOCK
//   bit 4 = ATTACK
//   bit 3 = DOWN (duck)
//   bit 2 = UP (jump)
//   bit 1 = RIGHT
//   bit 0 = LEFT
//
// Wiring:
//   Joystick:  VRx -> A7, VRy -> A6, SW -> A5, +5V -> 5V, GND -> GND
//   Buttons:   Attack -> D2, Block -> D3 (other leg -> GND)
//   Motors:    D5 (PWM) -> 470 ohm -> 2N2222 base (both motors on one transistor)
//   To FPGA:   TX (D1) -> 1k -> GPIO[11], and GPIO[11] -> 2k -> GND (5 V to 3.3 V divider)
//   From FPGA: GPIO[10] -> D7, with 10k from D7 to GND (HIGH = rumble)
//   Power:     header pin 11 (5 V) -> Nano 5V, pin 12 (GND) -> Nano GND
//
// TX (D1) is shared with USB, so unplug the TX wire while uploading.

const int ATK_BTN = 2;
const int BLK_BTN = 3;
const int JOY_X   = A7;
const int JOY_Y   = A6;
const int JOY_SW  = A5;
const int RUMBLE_IN = 7;
const int MOTOR     = 5;

// Stick thresholds (0-1023, center is about 512)
const int LO = 300;
const int HI = 700;
// Flip these if your stick is mounted turned around
const bool SWAP_LR = true;
const bool SWAP_UD = true;

// Motor strength: 150/255 of 5 V is about 3 V for 3 V coin motors. Never 255.
const int RUMBLE_PWM = 150;

void setup() {
  pinMode(ATK_BTN, INPUT_PULLUP);
  pinMode(BLK_BTN, INPUT_PULLUP);
  pinMode(JOY_SW,  INPUT_PULLUP);
  pinMode(RUMBLE_IN, INPUT);          // the 10k to GND keeps it LOW when unplugged
  pinMode(MOTOR, OUTPUT);
  analogWrite(MOTOR, 0);
  Serial.begin(115200);

  // two short buzzes at power-up so you know the motors work
  for (int i = 0; i < 2; i++) {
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

  bool atk = digitalRead(ATK_BTN) == LOW;   // LOW = pressed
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
  Serial.write(state);

  // The FPGA holds the rumble wire HIGH for as long as the buzz should last
  // (short on a hit, long when an ult lands), so just follow it.
  analogWrite(MOTOR, digitalRead(RUMBLE_IN) == HIGH ? RUMBLE_PWM : 0);

  delay(15);
}
