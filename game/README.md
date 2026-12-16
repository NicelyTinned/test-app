# Photoshop Flowery

A large two-phase platform-combat boss encounter built for tiny-engine.

## Controls
- Move: A / D or left / right arrows.
- Jump: Space / W / Up (hold for a higher jump).
- Slash: X / J / Z. Ground slashes alternate between two combo sheets; airborne slashes use the aerial sheet.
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

## Player health and damage
- Player health: **150 / 150 HP**.
- Enemy damage collision uses a **14 × 14 unit centered square hurtbox**, not the full 28 × 46 sprite rectangle.
- Damage triggers the existing knockback, airborne hit pose, translucent invincibility flash, and landing skid.
- Damage values are tuned by attack: eye shots and petals are light hits, vines and claw sweeps are medium hits, and bomb blasts are heavy hits.

## Photoshop Flowery
The boss is a giant, mobile biomechanical CRT flower with multiple eyes, coiled metal hoses, green clawed appendages, and hanging roots. It spans roughly two-thirds of the battlefield width and moves continuously across the arena.

Five attack patterns, each with a visible windup:
1. Falling photo-nukes that mark their landing lanes before detonating.
2. Delayed vine eruptions that leave time to jump or move out of the marked lanes.
3. A giant claw sweep across the battlefield.
4. Aimed CRT-eye projectile salvos.
5. Gapped radial petal bursts.

At 52% health the boss enters a faster corrupted phase. The player can hit the vulnerable central core with the provided ground and aerial slash animations. Boss health is 2200 HP.

## Art assets
Four reusable transparent sprites were cropped from one generated 2×2 asset atlas with Pillow:
- `spr/flowery_core.png`: three-frame breathing idle strip.
- `spr/flowery_claw.png`: independent claw/tendril used by both arms and sweep attack.
- `spr/flowery_nuke.png`: falling bomb sprite.
- `spr/flowery_vines.png`: delayed floor eruption / root sprite.

All supplied player sprites and numbered sprites 1–16 are retained. The obsolete single-flower boss portrait was removed because it is no longer used.

Audio is not included. The supplied tiny-engine build does not expose an audio API.
