# Photoshop Flowery

A large two-phase platform-combat boss encounter built for tiny-engine.

## Controls
- Move: A / D or left / right arrows.
- Jump: Space / W / Up (hold for a higher jump).
- Slash: X / J / Z. Ground slashes alternate between two combo sheets; airborne slashes use the aerial sheet.
- Restart (after Game Over / Victory): R, Space, or tap.
- Touch: on-screen move, jump and slash controls.

## Battlefield
- World size: **2500 × 1050** units.
- Main battlefield floor: y = 860.
- Highest cover platform: y = 790, 70 units above the floor.
- Broad, mostly flat combat floor with a few low cover blocks and short ledges.

## Jump clearance
The movement constants are `JUMP_SPEED = 650`, `GRAVITY = 1700`, `JUMP_HOLD_TIME = 0.27`, and `JUMP_HOLD_GRAVITY = 0.43`.

Holding jump until the apex gives a theoretical rise of about **209.1 units**. The short-jump cut reduces upward speed to 235 units/second when jump is released early, so the exact short-hop height depends on release timing. The 70-unit cover ledge is reachable with approximately **0.087 seconds** of jump hold (about three 30-FPS frames), while remaining far below the maximum held-jump apex.

Coyote time is 0.12 seconds after walking off a platform. Jump input is buffered for 0.14 seconds before landing.

## Lives, health and damage
- **3 lives**, **100 HP** per life. Losing a life respawns you at the arena checkpoint with full HP and 2 seconds of invulnerability; boss health and phase are kept. Losing the third life shows the **Game Over** screen (R / Space / tap to retry, after a short delay so button-mashing can't skip it). Beating the boss shows a Victory screen.
- Enemy damage uses a 14 x 14 centred hurtbox, not the full 28 x 46 sprite.
- A hit still gives knockback, the airborne hit pose and a landing skid, but knockback is gentler than before and you now get **0.9 s of extra invulnerability after landing**, so you can't be chain-hit while recovering. You can also slash during those grace frames.
- Damage per hit (phase 1 / phase 2): eye shots 5 / 6, petals 4 / 5, vines 9 / 11, claw sweep 13 / 15, bomb blasts 16 / 20.
- **Difficulty knob:** `DAMAGE_SCALE` near the top of `main.luau` multiplies every hit taken (1.0 default; try 1.5 for harder, 0.7 for easier). Boss attack pacing was also relaxed slightly (1.9 s / 1.4 s between attacks, up from 1.65 s / 1.18 s).

## Mechanics
- **Jump pads** (3, cyan, on the floor at x = 640, 1350, 2140). Walk or fall onto one for a launch of about 390 units, roughly twice a full jump. Landing back on a pad bounces you again.
- **CRITS:** a slash while pad-launched hits the exposed core for x1.6 damage (air slash 48 -> 76), with a gold burst and a "CRIT" popup.
- **Healing Brush drops:** a balloon-borne heal (+30 HP) floats down every ~16 s (every ~6 s while you are under 40% HP), and one is guaranteed when the boss enters phase 2. It lands on whatever platform is under it, glows with a beam so you can find it, blinks and expires after 14 s. It only picks up when you are actually hurt, so at full HP you can leave it for later.
- **Claw warning arrow:** the claw sweep can start off-screen with the closer camera, so a pulsing arrow appears on the screen edge it is coming from.

## Camera
The boss fight is framed at **0.82x zoom** (was 0.40x), so the player and attacks are roughly twice as large on screen. The camera leans toward the player with a little look-ahead, keeps the floor and the boss core in frame, and guarantees the player is never off-screen. Hits, crits, pad launches and damage add a brief zoom punch-in.

## Photoshop Flowery
The boss is a giant, mobile biomechanical CRT flower with multiple eyes, coiled metal hoses, green clawed appendages, and hanging roots. It spans roughly two-thirds of the battlefield width and moves continuously across the arena.

Five attack patterns, each with a visible windup:
1. Falling photo-nukes that mark their landing lanes before detonating.
2. Delayed vine eruptions that leave time to jump or move out of the marked lanes.
3. A giant claw sweep across the battlefield.
4. Aimed CRT-eye projectile salvos.
5. Gapped radial petal bursts.

At 52% health the boss enters a faster corrupted phase. The player can hit the vulnerable central core with the provided ground and aerial slash animations (ground 38 / 46, air 48, pad-launched CRIT 76). Boss health is 2200 HP.

## Art assets
Four reusable transparent sprites were cropped from one generated 2×2 asset atlas with Pillow:
- `spr/flowery_core.png`: three-frame breathing idle strip.
- `spr/flowery_claw.png`: independent claw/tendril used by both arms and sweep attack.
- `spr/flowery_nuke.png`: falling bomb sprite.
- `spr/flowery_vines.png`: delayed floor eruption / root sprite.

All supplied player sprites and numbered sprites 1–16 are retained. The obsolete single-flower boss portrait was removed because it is no longer used.

Audio is not included. The supplied tiny-engine build does not expose an audio API.
