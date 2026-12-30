"""Generate original procedural effects as unsigned 8-bit mono PCM."""
from pathlib import Path
import math
import shutil
import wave

ROOT = Path(__file__).resolve().parents[1]
RATE = 22050
# Each segment sets duration, initial frequency and final frequency.
effects = {
    "tap_blip": [(0.055, 610, 930)],
    "menu_swoosh": [(0.14, 240, 1260)],
    "coin_income": [(0.07, 655, 732), (0.12, 1110, 1260)],
    "expense_boop": [(0.10, 420, 268), (0.13, 272, 125)],
    "camera_powerup": [(0.17, 180, 1470)],
    "event_victory": [(0.09, 410, 450), (0.07, 625, 641), (0.16, 935, 1120)],
    "export_save": [(0.08, 930, 641), (0.14, 773, 800)],
    "error_buzzer": [(0.1, 121, 99), (0.11, 140, 85)],
    "logout_bye": [(0.08, 753, 700), (0.09, 547, 500), (0.12, 491, 340)],
    "alarm_soft": [(0.13, 465, 490), (0.17, 710, 725)],
    "alarm_important": [(0.15, 740, 740), (0.09, 0, 0), (0.15, 980, 980), (0.28, 0, 0)],
    "alarm_urgent": [(0.32, 420, 985), (0.32, 985, 420)],
}
out = ROOT / "assets/sounds"
out.mkdir(parents=True, exist_ok=True)
for name, segments in effects.items():
    samples = bytearray()
    for duration, low, high in segments:
        count = round(RATE * duration)
        phase = 0
        for i in range(count):
            phase += (low + (high-low)*i/count) / RATE
            env = min(1, i/90, (count-1-i)/175)
            samples.append(round(128 + (36 if phase%1 < 0.32 else -18)*env*bool(low)))
    with wave.open(str(out / (name+".wav")), "wb") as wav:
        wav.setparams((1, 1, RATE, len(samples), "NONE", "not compressed"))
        wav.writeframes(samples)
raw = ROOT / "android/app/src/main/res/raw"
raw.mkdir(parents=True, exist_ok=True)
shutil.copyfile(out / "alarm_urgent.wav", raw / "alarm_urgent.wav")
