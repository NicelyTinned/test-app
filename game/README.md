# Bloomfall

A Luau game for the supplied tiny-engine project.

## Controls

- **Move:** A / D or left / right arrow keys; touch the left joystick on mobile.
- **Jump:** Space / W / Up; touch the JUMP button on mobile. Hold to jump higher.
- **Sword slash:** X / J / Z; touch the SLASH button on mobile.

The grounded sword attacks alternate between the two supplied three-frame slash sequences. In the air, the seven-frame aerial slash is used.

## Assets

The original `spr/` artwork is preserved. Numbered sprites 1–4 are assembled into hit, stunned-slide, and stationary-landing sheets; sprites 5–9 are assembled into the two grounded slash sheets; sprites 10–16 are assembled into the aerial slash sheet. `boss_bloom.png` is the animated three-frame boss sprite.

Audio is not included because this tiny-engine version does not expose an audio API.

## Run

From the tiny-engine repository root:

```sh
cargo run -- --game game
```
