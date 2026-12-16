# Photoshop Flowery encounter

A compact platform-combat arena built for tiny-engine.

## Controls
- Move: A / D or left / right arrows.
- Jump: Space / W / Up (hold for a higher jump).
- Slash: X / J / Z. Ground slashes alternate between two combo sheets; airborne slashes use the aerial sheet.
- Touch: on-screen move, jump and slash controls.

## Arena layout
- World size: 1320 × 660 units (70% smaller in each dimension than the previous 4400 × 2200 layout).
- Main battlefield floor: y = 520.
- Highest platform: y = 445, 75 units above the floor.
- No staircase climb; platforms are sparse cover and short ledges across a mostly flat floor.

## Jump clearance calculation
Current movement constants are JUMP_SPEED = 650, GRAVITY = 1700, JUMP_HOLD_TIME = 0.27 seconds and JUMP_HOLD_GRAVITY = 0.43.

With the jump held for the full hold window, upward travel during reduced gravity is about 148.9 units, followed by about 60.3 units of normal-gravity rise, for a maximum apex of approximately **209.1 units**. Releasing early invokes the short-jump cut (upward speed is reduced to 235), so the highest platform is deliberately only 75 units up; it takes roughly **0.13 seconds of hold** before release to clear that ledge. This leaves a generous margin instead of placing a platform near the theoretical apex.

## Boss
**Photoshop Flowery** uses a single generated high-resolution character image assembled into a three-frame, subtle idle animation sheet in `spr/photoshop_flowery.png`. The fight includes a camera-shard fan, a full-width scanline, radial petal bursts, and falling photo-card lanes. At half health it enters a faster corrupted phase.

## Assets
The supplied player sprites are retained. Ground slash combos use the provided 5–9 frames, and aerial slash uses frames 10–16. The new boss sheet was stitched from one generated transparent character image to keep the image-generation asset count low.

Audio is not included. The supplied tiny-engine build does not expose an audio API.


### Jump forgiveness

- **Coyote time:** 0.12 seconds after leaving any platform.
- **Jump buffering:** 0.14 seconds; a jump press just before landing triggers on touchdown.
