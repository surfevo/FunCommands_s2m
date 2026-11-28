# FunCommands_s2m

Fun commands for CS2 servers as one [Source2Mod](https://source2mod.net) SourcePawn plugin: beacon, freeze, burn, the time, fire and freeze bombs, gravity, blind and noclip — what SourceMod's funcommands does, as far as CS2 lets a server do it. The plugin is `fun_commands` (`fun_commands.smx`).

## Install

Drop the release's `addons/source2mod` next to the other Source2Mod files:

- `plugins/fun_commands.smx`
- `translations/fun_commands.phrases.txt`

Then give your admins the permissions below in `addons/source2mod/configs/permissions.json` (Source2Mod's permissions).

On the first start Source2Mod writes `addons/source2mod/configs/fun_commands/config.json`; a change to it is picked up while the server runs.

| Key | Default | |
|---|---|---|
| `Beacon/Sound` | `UI.PlayerPingUrgent` | the sound event a beacon plays every second (`""` for none) |
| `Beacon/Particle` | `particles/ambient_fx/aircraft_navred.vpcf` | the particle it shows every second (`""` for none) |
| `Freeze/Seconds` | `10` | how long `freeze` freezes without a time, and a freeze bomb |
| `Burn/Seconds` | `20` | how long `burn` burns without a time, and a fire bomb |
| `Burn/DamagePerSecond` | `5` | what burning takes each second |
| `Burn/Particle` | `particles/explosions_fx/explosion_basic.vpcf` | the particle on a burning player every second |
| `Bomb/Ticks` | `10` | seconds a bomb counts down |
| `Bomb/Radius` | `600.0` | units around the target an explosion reaches |
| `Bomb/Damage` | `220` | a time bomb's damage at its center, less with distance |
| `Bomb/Sound` | `UI.PlayerPing` | the sound of each countdown tick |
| `Bomb/Particle` | `particles/explosions_fx/explosion_basic.vpcf` | the particle of the explosion |
| `Activity/Enabled` | `true` | tell everybody in chat what an admin did |
| `Activity/ShowNames` | `true` | name the admin in it; `false` shows `ADMIN` |

The sounds and particles are CS2's own; any sound event or `.vpcf` the clients have works, a Workshop addon's too.

## Commands

Each command is its name on the console and `!<name>` / `/<name>` in chat. The engine already has `noclip`, so on the console that one is `sm_noclip`; in chat it is `!noclip` all the same (Source2Mod v1.0.70 or newer, which takes a chat command without its `sm_` prefix; an older core wants `!sm_noclip`).

| Command | | Permission |
|---|---|---|
| `beacon <target>` | a beep and a particle every second, on and off | `admin.fun` |
| `freeze <target> [seconds]` | the player cannot move; `0` thaws | `admin.fun` |
| `burn <target> [seconds]` | damage every second; `0` puts the fire out | `admin.fun` |
| `timebomb <target>` | counts down, then explodes: the target dies, everybody in range takes damage | `admin.fun` |
| `firebomb <target>` | counts down, then everybody in range burns | `admin.fun` |
| `freezebomb <target>` | counts down, then everybody in range freezes | `admin.fun` |
| `gravity <target> [scale]` | `1` is normal, `0.5` half, up to `10` | `admin.fun` |
| `blind <target> [0-255]` | a white screen; `0` gives the sight back | `admin.fun` |
| `sm_noclip <target>` | fly through walls, on and off | `admin.noclip` |

Targets are the core's (`@all`, `@t`, `@ct`, `#userid`, part of a name, a SteamID, ...) with its immunity; only alive players are affected. The toggles (beacon, the bombs, noclip) switch for each target on its own. A bomb's countdown shows in the center of everybody's screen.

Damage (burning, the bombs) is the game's own: armor, the kill feed and the scoreboard see it, and a time bomb's kills go to its carrier. Timed effects end at death and at the start of a round; one timer a second drives them all.

## Build

Against the Source2Mod SDK (`SOURCE2MOD_SDK`), same as the other Source2Mod plugins:

```bash
export SOURCE2MOD_SDK=/path/to/source2mod-sdk
# CMake
cmake -S . -B build -G Ninja && cmake --build build
# AMBuild (what the CI uses)
mkdir build && cd build && python ../configure.py && ambuild
```

The include set and spcomp come from the SDK (`SPCOMP` overrides spcomp). The plugin lands in `build/addons/source2mod/plugins/fun_commands.smx`, the phrases next to it in `translations/`.

A line appended to `pushbuild.txt` on `main` makes the CI cut the next tag and publish the release (one archive: a `.smx` is the same on Linux and Windows).

## Translations

`translations/fun_commands.phrases.txt` has every language of the core's `configs/languages.cfg` — the 32 SourceMod shipped for CS:GO, English and Czech included — in that one file; the targeting errors come from the core's `common.phrases`. A language of your own goes next to them in each phrase; a phrase it lacks falls back to English.

## License

GPLv3, with the same linking exception as Source2Mod. See `LICENSE`.
