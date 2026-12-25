# sprint

Maximum sprint speed on foot and in water for GTA San Andreas / SA-MP, by
tapping the sprint button once per frame straight into `CPad`.

Hold your normal sprint key. That is the whole interface: no menu, no config,
no extra keybind. It reads the game's own sprint input, so a rebound key or a
gamepad works - `CControllerConfigManager` funnels every physical key and button
into the same `CControllerState` field, so there is nothing to configure per
input device.

## Install

Drop the files into your MoonLoader folder, keeping the paths:

```
moonloader/sprint.lua
moonloader/lib/akacross/pad.lua
moonloader/lib/akacross/platform.lua
```

Both library files are required. `pad.lua` is the FFI layer that talks to
`CPad`, and `platform.lua` tells it which game it runs in.

In ReSAMP, the 64-bit game, the same files go in `moonloader/lib64/akacross/`
instead of `moonloader/lib/akacross/`.

## Why one tap per frame

GTA's sprint accumulator is fed by an *edge*, not by a held button:

```
BUTTON_IS_PRESSED(b) == NewState.b && !OldState.b
```

`CPlayerPed::ControlButtonSprint` (0x60A610) adds to
`CPlayerPedData::m_fMoveSpeed` on every counted edge and lets it decay
otherwise. `GetButtonSprintResults` (0x60A820) turns that accumulator into the
run animation rate, capped by `PLAYER_SPRINT_SET[SPRINT_GROUND].field_10` at
10.0, which is a rate of 1.3x.

`CPad::Update` (0x541C40) opens each frame with `OldState = NewState`, so a
held button yields exactly one edge, ever. MoonLoader's `setGameKeyState` can
only reach `NewState`, which is why the usual sprint scripts write 255, wait,
write 0, wait: they buy each extra edge with a released frame. The script this
replaces spent `wait(10)` on a single tap.

`lib/akacross/pad.lua` writes `OldState` too, so one call per frame is a
complete tap with no released frame in between.

## Dropping out of sprint on release

Letting go of the sprint key does not, on its own, leave the sprint move state.
`CTaskSimplePlayerOnFoot` enters it with:

```c
else if (player->ControlButtonSprint(SPRINT_GROUND) >= 1.0f)
    player->m_nMoveState = PEDMOVE_SPRINT;
```

and `GetButtonSprintResults` returns `1.0f` for *any* accumulator above zero,
only reaching `0.0f` at exactly zero:

```c
if (m_fMoveSpeed <= PLAYER_SPRINT_THRESHOLD)   // 5.0
    return m_fMoveSpeed <= 0.0f ? 0.0f : 1.0f;
```

So the accumulator has to decay all the way down before you leave `PEDMOVE_SPRINT`,
and you are stuck sprinting - unable to settle, aim and shoot - for that whole
tail. Tapping makes this worse than stock, because it pins the accumulator at
the 10.0 cap, which is the longest decay available.

sprint zeroes `m_fMoveSpeed` the moment the key comes up, so the sprint state
ends on the very next frame: movement drops off at once and the weapon comes up.
A re-press ramps from zero again, costing about three frames at 144 fps.

The write is behind the same on-foot / controls-available gate as the tapping.
In a vehicle Cross is the throttle, so an ungated reset would fire every time
you lifted off.

The idea and the `0xB7CDB8` address are Alex's, from HZ.

## Measurements

Tap rate swept against the accumulator floor over a sprint burst at 144 fps,
ignoring ramp-up:

| taps/s | accumulator floor | frames at cap | mean anim rate |
| -----: | ----------------: | ------------: | -------------: |
|    144 |         **10.00** |     99 - 100% |     **1.300x** |
|     72 |              9.61 |           50% |         1.290x |
|     48 |              9.51 |           33% |         1.278x |
|     36 |              9.16 |           25% |         1.273x |
|     24 |              8.67 |           16% |         1.257x |
|     18 |              8.18 |           12% |         1.242x |

Only one tap per frame holds the accumulator at the cap; anything thinner lets
it sag between taps. 10.0 is the game's own ceiling, so this is as fast as the
input path goes - it does not exceed the cap, it just stops leaving frames on
the table.

`getCharSpeed` is useless as a metric here: it pulses between roughly 9 and
15.6 with each footfall of the run animation, which swamps the effect being
measured. The sweep reads `m_fMoveSpeed` directly instead
(`CPed::m_pPlayerData` +0x480, `CPlayerPedData::m_fMoveSpeed` +0x1C).

Also confirmed over ~3500 frames: MoonLoader's tick lands after
`CPad::UpdatePads`, so the `NewState` write survives to ped processing. The
script still carries a guard against the opposite case, since a stale read
there would latch sprint on permanently.

## Credits

Offsets and behaviour taken from
[gta-reversed](https://github.com/gta-reversed/gta-reversed)
(`Pad.h`, `ControllerState.h`, `PlayerPed.cpp`, `Scripts/RunningScript.cpp`).

The release reset - both the idea and the `0xB7CDB8` address - is Alex's, from HZ.

Descended from checkdasound's AutoBicycleRunSwimOnMaxSpeed, which used the
`setGameKeyState` on/off/wait pattern.
