-- InfoManager: HP/MP tick countdown (user's ask). A number on screen with the seconds until resting
-- (/heal) next gives you HP and MP. Off by default; Settings > HP/MP ticks.
-- HorizonXI wiki (Tick, Healing): the first healing tick comes 20 seconds after you kneel, then one
-- every 10 seconds. The server doesn't say when a tick is due, so the countdown starts when your
-- character kneels and lines itself up again with each HP / MP gain that looks like a healing tick.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local RESTING = 33      -- entity status while /heal is on
local FIRST = 21        -- the first tick shows up about a second late on our side
local EVERY = 10
local NEAR = 2          -- a gain this close to the expected tick is taken as the tick
local MIN_GAIN = 10     -- healing ticks give at least this much; Regen / Refresh ticks give less
local REGEN, REFRESH = 42, 43

local FILE = 'ticks_settings.lua'
local DEF = { on = false, always = false, label = false, bg = 0.35, color = { 1.0, 1.0, 1.0, 1.0 }, soon = { 0.45, 1.0, 0.45, 1.0 } }
local TEXT = 1.6 -- text size it starts with
local function Fresh(k)
    local v = DEF[k]
    if (type(v) == 'table') then return { v[1], v[2], v[3], v[4] } end
    return v
end
local S = C.Load(FILE) or {}
for k in pairs(DEF) do if (type(S[k]) ~= type(DEF[k])) then S[k] = Fresh(k) end end
local function Save() C.Save(FILE, S) end
C.textFallback['ticks'] = function() return TEXT end

-- ----- the countdown -----
local R = { nextAt = nil, hp = nil, mp = nil } -- nextAt = os.clock() of the next tick, nil = not resting
local function Stop() R.nextAt, R.hp, R.mp = nil, nil, nil end
local function Vitals()
    local ok, hp, mp = pcall(function()
        local p = C.Mem():GetParty()
        return p:GetMemberHP(0), p:GetMemberMP(0)
    end)
    if (ok) then return tonumber(hp), tonumber(mp) end
    return nil, nil
end
local function Resting()
    local ok, st = pcall(function() return GetPlayerEntity().Status end)
    return ok and st == RESTING
end
-- Seconds until the next tick, or nil while not resting.
local function Left(now)
    if (not Resting()) then Stop(); return nil end
    if (R.nextAt == nil) then R.nextAt = now + FIRST end
    if (R.nextAt <= now) then R.nextAt = R.nextAt + (math.floor((now - R.nextAt) / EVERY) + 1) * EVERY end
    local hp, mp = Vitals()
    if (hp ~= nil and mp ~= nil) then
        if (R.hp ~= nil) then
            local up, mup = hp - R.hp, mp - R.mp
            if (up > 0 or mup > 0) then
                local buffs = C.Buffs()
                local tick = (up >= MIN_GAIN and not buffs[REGEN]) or (mup >= MIN_GAIN and not buffs[REFRESH])
                local left = R.nextAt - now
                -- Just before the expected tick, or just after it (the countdown has started over by then).
                if (tick and (left <= NEAR or (left >= EVERY - NEAR and left <= EVERY))) then R.nextAt = now + EVERY end
            end
        end
        R.hp, R.mp = hp, mp
    end
    return R.nextAt - now
end

-- ----- the number on screen -----
local first, moving, dirty = true, false, false
if (info.RegisterPos ~= nil) then
    info.RegisterPos('ticks', function() return { S.x or false, S.y or false } end, function(t)
        if (not tonumber(t[1]) or not tonumber(t[2])) then return end
        S.x, S.y = t[1], t[2]
        first = true
        Save()
    end)
end
function M.present()
    if (not S.on or not C.InGame()) then Stop(); moving = false; return end
    local left = Left(os.clock())
    if (left == nil and not S.always) then moving = false; return end
    -- Pinned to its spot, and clicks go through it, unless a Shift drag is moving it.
    local okS, shift = pcall(function() return imgui.GetIO().KeyShift end)
    moving = (okS and shift == true) or (moving and imgui.IsMouseDown(0))
    if (first or not moving) then imgui.SetNextWindowPos({ S.x or 300, S.y or 300 }, ImGuiCond_Always) end
    first = false
    local th = info.theme.Push()
    imgui.SetNextWindowBgAlpha(S.bg)
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoResize, ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoFocusOnAppearing,
        ImGuiWindowFlags_NoNav or 0)
    if (not moving) then flags = bit.bor(flags, ImGuiWindowFlags_NoMove or 4, ImGuiWindowFlags_NoInputs or 0) end
    flags = bit.bor(flags, C.Layer('ticks'))
    pcall(info.snap.Before, 'infomanager:ticks')
    C.TextBegin('ticks')
    if (imgui.Begin('HP/MP tick##imticks', { true }, flags)) then
        pcall(info.snap.After, 'infomanager:ticks')
        local pre = S.label and 'Tick ' or ''
        if (left == nil) then
            imgui.TextDisabled(pre .. '--')
        else
            local n = math.max(1, math.min(20, math.ceil(left - 0.01))) -- 0.01: 10.0000001 is 10, not 11
            -- Two characters wide at all times, so the window doesn't change size at 9.
            imgui.TextColored((n <= 3) and S.soon or S.color, pre .. string.format('%2d', n))
        end
        if (moving) then
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            if (okP) then
                if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
                if (wx ~= nil and (math.abs(wx - (S.x or 300)) > 0.5 or math.abs(wy - (S.y or 300)) > 0.5)) then
                    S.x, S.y = wx, wy
                    dirty = true
                end
            end
        end
    end
    if (dirty and not imgui.IsMouseDown(0)) then dirty = false; Save() end
    imgui.End()
    C.TextEnd()
    info.theme.Pop(th)
end
function M.unload() if (dirty) then Save() end end

-- ----- Settings > HP/MP ticks -----
local function Check(label, key, tip)
    local v = { S[key] == true }
    if (imgui.Checkbox(label .. '##tick' .. key, v)) then S[key] = v[1] == true; Save() end
    if (tip) then C.Tip(tip) end
end
local function DrawSettings()
    Check('Show a countdown to the next HP/MP tick while resting', 'on',
        'A number on screen with the seconds until /heal next gives you HP and MP:\n20 seconds for the first tick, then every 10.')
    if (not S.on) then return end
    imgui.TextDisabled('Hold Shift and drag the number to move it.')
    Check('Keep it on screen when not resting', 'always', 'Shows -- until you rest. Handy for putting it where you want it.')
    Check('Show the word "Tick" in front of the number', 'label')
    C.TextSlider('ticks', 'Text size')
    local bg = { S.bg }
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.SliderFloat('Background##tickbg', bg, 0.0, 1.0, '%.2f')) then S.bg = bg[1]; Save() end
    local cf = ImGuiColorEditFlags_NoInputs or 32
    if (imgui.ColorEdit4('Number##tickc', S.color, cf)) then Save() end
    imgui.SameLine()
    if (imgui.ColorEdit4('Last 3 seconds##ticks', S.soon, cf)) then Save() end
    C.ResetButton('ticks', function()
        for k in pairs(DEF) do S[k] = Fresh(k) end
        C.SetTextScale('ticks', TEXT)
        Save()
    end, 'the HP/MP tick countdown')
end
M.settings = { { name = 'HP/MP ticks', draw = DrawSettings } }
return M
end
