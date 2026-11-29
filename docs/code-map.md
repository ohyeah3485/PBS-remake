# Code map

```
game/
├── project.godot          main scene, autoloads, physics + render settings
├── scenes/main.tscn       one node, one script (the world is built in code)
├── maps/arena.txt         the level as ASCII -- edit this
├── assets/                GENERATED, see tools/ (do not hand-edit)
│   ├── char/              part_*.png + rig.json
│   ├── weapons/           *.png + guns.json + muzzle_flash.png
│   ├── map/tiles.png      tile atlas + tiles.json
│   ├── bg/                parallax city / fog
│   ├── fx/                light blob, tracer
│   └── sfx/               20 synthesized .wav files
└── src/
    ├── autoload/
    │   ├── game_settings.gd   every tunable + the input map (built in code)
    │   └── sfx.gd             pooled positional audio
    ├── core/
    │   ├── ragdoll.gd         parts, pin joints, damage, death, dismemberment
    │   └── balancer.gd        muscles: balance, gait, arms, recoil, jump
    ├── actors/
    │   ├── character.gd       health/weapons/facing; player and bots share it
    │   ├── player_controller.gd  input -> intent
    │   ├── bot_brain.gd       perception + strafing + bursts
    │   └── character_visual.gd   aim laser, player marker
    ├── weapons/
    │   ├── weapon.gd          gun behaviour (reads guns.json)
    │   └── weapon_pickup.gd   a gun lying on the ground
    ├── combat/
    │   └── projectile.gd      raycast bullets, knockback, sparks
    ├── fx/
    │   └── fx.gd              sparks, dust, blood, stains, gibs, shells, light
    ├── world/
    │   ├── main.gd            spawns + the feedback bus (shake/hitstop/gibs)
    │   ├── level.gd           ASCII -> TileMapLayer + merged collision
    │   └── debris_cleanup.gd  bounds, lifetime and count limits
    └── ui/
        ├── hud.gd             health, ammo, crosshair, hit markers, banners
        ├── shake_camera.gd    trauma shake + hitstop + slow-mo + world<->screen
        └── tuning_panel.gd    F1 sliders bound to GameSettings
```

## The flow of one bullet

```
PlayerController   reads mouse          -> Character.aim_point / is_firing
Character          runs Balancer        -> hands are servoed to the aim point
Weapon             snaps to the hand    -> fires Projectile from the muzzle
Projectile         ray cast per frame   -> hit: Ragdoll.damage()
                                        ->    world.blood()/spark()/hitmarker()
                                        ->    Sfx.play()
                                        ->    Balancer.apply_recoil() (in Weapon)
Ragdoll            health <= 0          -> die(): joints tear, parts go debris
Character          reacts to died       -> drop gun, sound, corpse, kill count
Main               bumps HUD, shake, respawns the player
```

## Adding a gun

1. Add a row to `GUNS` in `tools/cut_assets.py` (atlas x, y, w, h + stats).
2. `python3 tools/cut_assets.py` -- it measures the grip (lowest pixel) and
   muzzle (rightmost pixel on the barrel row) for you.
3. The new gun automatically shows up in the pickup table, the Q-cycle list and
   the spawns.

## Adding a tile type

1. Paint it in `tools/make_map.py` (or edit `game/maps/arena.txt` directly).
2. Add it to `TILE_FOR` / `SOLID` in `src/world/level.gd`.
3. Add the graphic in `build_tiles()` in `tools/cut_assets.py` if it is new art.
