--[[
    akacross.pad - direct CPad access via FFI.

    WHY THIS EXISTS
    ---------------
    MoonLoader's setGameKeyState / getPadState / isButtonPressed go through the
    opcode layer for what are, in the game, plain int16 loads and stores inside
    CPad. For an input spammer that runs every frame the call overhead is real,
    but the bigger problem is that setGameKeyState can only touch NewState.

    Half of GTA's input API is edge based:

        BUTTON_IS_DOWN(b)    == NewState.b
        BUTTON_IS_PRESSED(b) == NewState.b && !OldState.b     <- the edge

    and CPad::Update (0x541C40) begins each frame with `OldState = NewState`.
    So if you hold a button by writing NewState every frame, the next frame's
    OldState copies your held value and the edge never fires again. That is why
    scripts that spam sprint have to write 255, wait a frame or ten, write 0,
    wait again: they are manufacturing the edge out of NewState alone, and they
    pay one or more frames per tap for it.

    Writing OldState directly removes that. Clear OldState[b] and set
    NewState[b] in the same tick and the button reads as "just pressed" on that
    frame, every frame, with no off-frame in between. That is the fastest tap
    rate the game can observe, and it costs one store extra.

    LAYOUT SOURCE
    -------------
    All offsets come from gta-reversed (source/game_sa/Pad.h,
    ControllerState.h, Scripts/RunningScript.cpp):

        CPad::Pads              0xB73458   (CPad[2], sizeof(CPad) == 0x134)
        CPad::NewState          +0x000     CControllerState, 0x30 bytes
        CPad::OldState          +0x030
        CPad::Mode              +0x10A
        CPad::DisablePlayerControls +0x10E
        CPad::JustOutOfFrontEnd +0x117

    CControllerState is 24 consecutive int16 fields, and eButtonId (the key
    argument of opcodes 00E1 / 00E2 and of setGameKeyState) indexes the first
    20 of them in order, so button id N is simply the Nth int16. That is
    literally what CRunningScript::GetPadState (0x485B10) does with a switch.

    A pressed button is 255 in vanilla (ControllerConfigManager writes 255);
    anything non zero works, since the game only tests for truth.
]]

local ffi = require 'ffi'

local M = { _VERSION = '0.1.1' }

if not pcall(ffi.typeof, 'acp_Pad') then
    ffi.cdef[[
        typedef union {
            struct {
                int16_t LeftStickX;      // 0x00
                int16_t LeftStickY;      // 0x02
                int16_t RightStickX;     // 0x04
                int16_t RightStickY;     // 0x06
                int16_t LeftShoulder1;   // 0x08
                int16_t LeftShoulder2;   // 0x0A
                int16_t RightShoulder1;  // 0x0C
                int16_t RightShoulder2;  // 0x0E
                int16_t DPadUp;          // 0x10
                int16_t DPadDown;        // 0x12
                int16_t DPadLeft;        // 0x14
                int16_t DPadRight;       // 0x16
                int16_t Start;           // 0x18
                int16_t Select;          // 0x1A
                int16_t ButtonSquare;    // 0x1C
                int16_t ButtonTriangle;  // 0x1E
                int16_t ButtonCross;     // 0x20
                int16_t ButtonCircle;    // 0x22
                int16_t ShockButtonL;    // 0x24
                int16_t ShockButtonR;    // 0x26
                int16_t m_bChatIndicated;      // 0x28
                int16_t m_bPedWalk;            // 0x2A
                int16_t m_bVehicleMouseLook;   // 0x2C
                int16_t m_bRadioTrackSkip;     // 0x2E
            };
            int16_t btn[24];
        } acp_ControllerState;

        typedef struct {
            acp_ControllerState NewState;          // 0x000
            acp_ControllerState OldState;          // 0x030
            int16_t  SteeringLeftRightBuffer[10];  // 0x060
            int32_t  DrunkDrivingBufferUsed;       // 0x074
            acp_ControllerState PCTempKeyState;    // 0x078
            acp_ControllerState PCTempJoyState;    // 0x0A8
            acp_ControllerState PCTempMouseState;  // 0x0D8
            char     Phase;                        // 0x108
            int16_t  Mode;                         // 0x10A
            int16_t  ShakeDur;                     // 0x10C
            uint16_t DisablePlayerControls;        // 0x10E
            char     ShakeFreq;                    // 0x110
            char     bHornHistory[5];              // 0x111
            char     iCurrHornHistory;             // 0x116
            char     JustOutOfFrontEnd;            // 0x117
            char     bApplyBrakes;                 // 0x118
            char     bDisablePlayerEnterCar;       // 0x119
            char     bDisablePlayerDuck;           // 0x11A
            char     bDisablePlayerFireWeapon;     // 0x11B
            char     bDisablePlayerFireWeaponWithL1; // 0x11C
            char     bDisablePlayerCycleWeapon;    // 0x11D
            char     bDisablePlayerJump;           // 0x11E
            char     bDisablePlayerDisplayVitalStats; // 0x11F
            uint32_t LastTimeTouched;              // 0x120
            int32_t  AverageWeapon;                // 0x124
            int32_t  AverageEntries;               // 0x128
            float    NoShakeBeforeThis;            // 0x12C
            char     NoShakeFreq;                  // 0x130
            char     _pad131[3];
        } acp_Pad;                                 // 0x134
    ]]
end

assert(ffi.sizeof('acp_ControllerState') == 0x30, 'acp_ControllerState size mismatch')
assert(ffi.sizeof('acp_Pad') == 0x134, 'acp_Pad size mismatch')

-- CPad::Pads, 0xB73458
local pads = ffi.cast('acp_Pad*', 0xB73458)

M.MAX_PADS = 2
M.PRESSED  = 255

-- eButtonId, from Scripts/RunningScript.h. These are the values the 00E1 /
-- 00E2 opcodes and setGameKeyState take.
M.BUTTON = {
    LEFT_STICK_X    = 0,
    LEFT_STICK_Y    = 1,
    RIGHT_STICK_X   = 2,
    RIGHT_STICK_Y   = 3,
    LEFT_SHOULDER1  = 4,
    LEFT_SHOULDER2  = 5,
    RIGHT_SHOULDER1 = 6,
    RIGHT_SHOULDER2 = 7,
    DPAD_UP         = 8,
    DPAD_DOWN       = 9,
    DPAD_LEFT       = 10,
    DPAD_RIGHT      = 11,
    START           = 12,
    SELECT          = 13,
    SQUARE          = 14,
    TRIANGLE        = 15,
    CROSS           = 16,
    CIRCLE          = 17,
    LEFTSHOCK       = 18,
    RIGHTSHOCK      = 19,
}

--- CPad::GetPad (0x53FB70). Returns the raw cdata pad, for callers that want
--- to poke fields this module does not wrap.
---@param index number|nil pad index, 0 or 1 (default 0)
---@return ffi.cdata* acp_Pad*
function M.getPad(index)
    index = index or 0
    if index < 0 or index >= M.MAX_PADS then index = 0 end
    return pads + index
end

--- CRunningScript::GetPadState (0x485B10), the 00E2 opcode.
--- Raw NewState read, no control-disable filtering, exactly like the game.
---@param player number player index (pad index)
---@param key number eButtonId
---@return number int16 state
function M.getPadState(player, key)
    if key < 0 or key > M.BUTTON.RIGHTSHOCK then return 0 end
    return M.getPad(player).NewState.btn[key]
end

--- Previous frame's value of a button. CPad::Update opens each frame with
--- `OldState = NewState`, so this is what NewState held when the last pad
--- refresh happened, and it doubles as a way to tell whether a refresh has
--- happened since you last wrote NewState yourself.
---@param player number player index (pad index)
---@param key number eButtonId
---@return number int16 state
function M.getPadOldState(player, key)
    if key < 0 or key > M.BUTTON.RIGHTSHOCK then return 0 end
    return M.getPad(player).OldState.btn[key]
end

--- COMMAND_IS_BUTTON_PRESSED (0x00E1). Despite the name this is "is button
--- down", not "just pressed": GetPadState(...) && !GetPad(0)->JustOutOfFrontEnd.
---@param player number player index (pad index)
---@param key number eButtonId
---@return boolean
function M.isButtonPressed(player, key)
    return M.getPadState(player, key) ~= 0 and pads[0].JustOutOfFrontEnd == 0
end

--- True edge test, BUTTON_IS_PRESSED: down now and up last frame. This is what
--- the sprint / accelerate tap counters actually consume.
---@param player number player index (pad index)
---@param key number eButtonId
---@return boolean
function M.isButtonJustPressed(player, key)
    if key < 0 or key > M.BUTTON.RIGHTSHOCK then return false end
    local pad = M.getPad(player)
    return pad.NewState.btn[key] ~= 0 and pad.OldState.btn[key] == 0
end

--- setGameKeyState equivalent: writes NewState only. Same semantics as the
--- MoonLoader native, just without the opcode round trip.
---@param key number eButtonId
---@param state number int16 value, 255 for a normal press
---@param padIndex number|nil default 0
function M.setKeyState(key, state, padIndex)
    if key < 0 or key > M.BUTTON.RIGHTSHOCK then return end
    M.getPad(padIndex).NewState.btn[key] = state
end

--- Force a "just pressed" edge for this frame: NewState set, OldState cleared.
--- One call per frame gives one tap per frame, the fastest rate the game can
--- see, with no released frame in between. This is the reason this module
--- exists; setGameKeyState cannot express it.
---@param key number eButtonId
---@param state number|nil int16 value, default 255
---@param padIndex number|nil default 0
function M.setKeyJustDown(key, state, padIndex)
    if key < 0 or key > M.BUTTON.RIGHTSHOCK then return end
    local pad = M.getPad(padIndex)
    pad.OldState.btn[key] = 0
    pad.NewState.btn[key] = state or M.PRESSED
end

--- Release a button in both states so nothing reads it as down or as an edge.
---@param key number eButtonId
---@param padIndex number|nil default 0
function M.clearKey(key, padIndex)
    if key < 0 or key > M.BUTTON.RIGHTSHOCK then return end
    local pad = M.getPad(padIndex)
    pad.NewState.btn[key] = 0
    pad.OldState.btn[key] = 0
end

--- CPad::Mode, the control setup the player picked in the options menu.
---@param padIndex number|nil default 0
---@return number
function M.getMode(padIndex)
    return M.getPad(padIndex).Mode
end

--- CPad::DisablePlayerControls (0x10E). Non zero means GetSprint, GetAccelerate
--- and friends all return 0 no matter what is in NewState, so spamming input
--- during a cutscene or a garage transition is wasted work.
---@param padIndex number|nil default 0
---@return boolean
function M.areControlsDisabled(padIndex)
    return M.getPad(padIndex).DisablePlayerControls ~= 0
end

--- Which button CPad::GetSprint (0x5407A0) reads under the current Mode.
--- Modes 0, 1 and 3 use Cross; mode 2 uses Circle.
--- NOTE: in SA the mode 2 branch is unreachable. CPad::Mode is written in
--- exactly one place in the whole game, `pad.Mode = 0` in CPad::Initialise
--- (0x541D90), and nothing ever changes it - the switch is III/VC leftovers
--- from when the Controller Setup menu offered four button configurations.
--- Keyboard vs gamepad is CMenuManager::m_ControlMethod, which is unrelated:
--- CControllerConfigManager funnels every input device into the same
--- CControllerState field. This is kept because reading Mode costs one load
--- and makes the mapping explicit, not because it can currently fire.
---@param padIndex number|nil default 0
---@return number eButtonId
function M.sprintButton(padIndex)
    return M.getMode(padIndex) == 2 and M.BUTTON.CIRCLE or M.BUTTON.CROSS
end

--- Which button CPad::GetAccelerate (0x5403F0) reads under the current Mode.
--- Modes 0, 1 and 2 use Cross; mode 3 uses the right stick Y axis instead, in
--- which case there is no button to tap and this returns nil.
---@param padIndex number|nil default 0
---@return number|nil eButtonId
function M.accelerateButton(padIndex)
    if M.getMode(padIndex) == 3 then return nil end
    return M.BUTTON.CROSS
end

return M
