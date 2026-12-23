script_name("sprint")
script_author("akacross")
script_version("1.3")
script_url("https://gitlab.com/akacross/sprint")

-- /perf (akacross.perf): first, so it sees this script's waits and handlers. Inert until /perf.
do local ok, perf = pcall(require, 'akacross.perf'); if ok then perf.setup{env = getfenv(1)} end end

--[[
    Maximum sprint speed on foot and in water, by tapping the sprint button
    once per frame straight into CPad.

    WHY ONE TAP PER FRAME
    ---------------------
    GTA's sprint accumulator is fed by an edge, not by a held button:

        BUTTON_IS_PRESSED(b) == NewState.b && !OldState.b

    CPlayerPed::ControlButtonSprint (0x60A610) adds to
    CPlayerPedData::m_fMoveSpeed on every counted edge and lets it decay
    otherwise; GetButtonSprintResults (0x60A820) turns that into the run
    animation rate, capped by PLAYER_SPRINT_SET[SPRINT_GROUND].field_10 at 10.0
    for a rate of 1.3x.

    CPad::Update (0x541C40) opens each frame with `OldState = NewState`, so a
    held button yields exactly one edge ever. setGameKeyState can only reach
    NewState, which is why the usual scripts write 255, wait, write 0, wait:
    they buy each extra edge with a released frame. akacross.pad writes OldState
    too, so one call per frame is a complete tap with no released frame.

    Measured at 144 fps, sweeping the tap rate (accumulator floor over a burst,
    ignoring ramp-up):

        144/s   floor 10.00   at cap 99-100%   anim 1.300x
         72/s   floor  9.61   at cap 50%       anim 1.290x
         48/s   floor  9.51   at cap 33%       anim 1.278x
         36/s   floor  9.16   at cap 25%       anim 1.273x
         24/s   floor  8.67   at cap 16%       anim 1.257x
         18/s   floor  8.18   at cap 12%       anim 1.242x

    Only one tap per frame holds the accumulator at the cap; anything thinner
    lets it sag between taps. 10.0 is the game's own ceiling, so this is as fast
    as the input path goes.

    DROPPING OUT OF SPRINT ON RELEASE
    ---------------------------------
    CTaskSimplePlayerOnFoot enters the sprint move state like this:

        else if (player->ControlButtonSprint(SPRINT_GROUND) >= 1.0f)
            player->m_nMoveState = PEDMOVE_SPRINT;

    and GetButtonSprintResults returns 1.0f for ANY accumulator above zero:

        if (m_fMoveSpeed <= PLAYER_SPRINT_THRESHOLD)   // 5.0
            return m_fMoveSpeed <= 0.0f ? 0.0f : 1.0f;

    So letting go of the key does not leave PEDMOVE_SPRINT. The accumulator has
    to decay all the way to exactly 0 first, and you stay locked in the sprint
    state - unable to settle, aim and shoot - for the whole of that tail. This
    script makes that worse than stock by pinning the accumulator at the 10.0
    cap, which is the longest decay there is.

    Zeroing it the moment the key comes up ends the sprint state on the very
    next frame, so movement drops off immediately and the weapon comes up.
    A re-press ramps from zero again, which costs about three frames at 144 fps.

    The idea and the 0xB7CDB8 address are Alex's, from HZ.
]]

local ffi = require 'ffi'
local pad = require 'akacross.pad'

-- CWorld::Players (0xB7CD98) + CPlayerInfo::m_PlayerData (0x04, embedded right
-- after CPlayerPed* m_pPed) + CPlayerPedData::m_fMoveSpeed (0x1C). Static, so
-- there is no pointer to walk and nothing to null-check. GTA SA 1.0 US, same as
-- the CPad address akacross.pad is built on.
local moveSpeed = require('akacross.platform').ptr('float*', 0xB7CDB8)

-- Set on the tick after we write the sprint button, so the stale-read guard
-- below knows there is a write of ours sitting in NewState.
local wroteLastTick = false

-- Whether sprint was actually held during the previous script tick.
local wasHeldLastTick = false

function main()
    if not isSampLoaded() or not isSampfuncsLoaded() then return end

    while not isSampAvailable() do wait(100) end

    while true do
        wait(0)

        -- Ask CPad which button sprint is on rather than assuming Cross.
        -- CPad::GetSprint (0x5407A0) reads Circle under Mode 2, though in SA
        -- that branch is unreachable - see the note in akacross.pad.
        local sprint = pad.sprintButton()

        -- Activation is the player's own sprint input, whatever it is bound to
        -- on keyboard or pad, because that is exactly what the game funnels
        -- into this button.
        local held = pad.getPadState(0, sprint) ~= 0

        -- Stale-read guard. Our write sets NewState to 255 and OldState to 0.
        -- If CPad::Update has run since, it will have copied that 255 into
        -- OldState, so OldState still reading 0 means no pad refresh happened
        -- and `held` is our own value echoed back, not the player's. This never
        -- tripped across ~3500 measured frames, since MoonLoader's tick lands
        -- after CPad::UpdatePads, but it is three compares against a permanent
        -- self-latch if that ever stops holding.
        if wroteLastTick and pad.getPadOldState(0, sprint) == 0 then
            held = false
        end

        local releasing = wasHeldLastTick and not held
        local tapped = false

        -- Both the tap and the release reset sit behind the same gate. In a
        -- vehicle Cross is the throttle, so an ungated reset would fire every
        -- time the player lifts off, writing player state in exactly the
        -- situations this script otherwise declines to touch. The gate is only
        -- evaluated when there is something to do, to keep the idle path to two
        -- memory reads.
        if held or releasing then
            local onFoot = isCharOnFoot(playerPed) or isCharInWater(playerPed)
            if onFoot and not pad.areControlsDisabled() then
                if held then
                    pad.setKeyJustDown(sprint)
                    tapped = true
                else
                    moveSpeed[0] = 0.0
                end
            end
        end

        wroteLastTick = tapped
        wasHeldLastTick = held
    end
end
