-- InfoManager: low MP alert (user's ask). Type the name of someone in your party (your healer, say)
-- and it tells you not to pull when their MP is too low: words on screen, a chat line only you see,
-- a screen flash and / or a sound. Off by default; Settings > Low MP alert.
-- MP comes from the game's own party list. It has no MP for someone in another zone, so they only
-- count while in yours. Nothing is ever sent to the party.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local FILE = 'lowmp_settings.lua'
local TEXT = 2.0 -- text size it starts with
local DEF = { on = false, name = '', low = 30, ok = 50, again = 0, town = false, screen = true, chat = true,
    text = 'Don\'t pull! {name} is at {mp}% MP', bg = 0.35, color = { 1.0, 0.35, 0.3, 1.0 } }
local function Fresh(k)
    local v = DEF[k]
    if (type(v) == 'table') then return { v[1], v[2], v[3], v[4] } end
    return v
end
local S = C.Load(FILE) or {}
for k in pairs(DEF) do if (type(S[k]) ~= type(DEF[k])) then S[k] = Fresh(k) end end
S.alert = C.AlertDefaults(type(S.alert) == 'table' and S.alert or nil)
local function Save() C.Save(FILE, S) end
C.textFallback['lowmp'] = function() return TEXT end

-- ----- their MP -----
-- R.low = told that it's low and not back up yet; R.hits = low reads in a row
local R = { at = -10, low = false, hits = 0, told = 0, name = nil, mp = nil, why = nil }
local function Forget() R.low, R.hits, R.name, R.mp = false, 0, nil, nil end
local function Want() return (S.name:gsub('^%s+', ''):gsub('%s+$', '')) end
-- Name and MP percent of the one being watched, or nil and why there is none.
local function Read()
    local want = Want():lower()
    if (want == '') then return nil, 'Type a name first.' end
    local p = C.Mem():GetParty()
    local zone = p:GetMemberZone(0)
    for i = 0, 17 do -- your party, then the rest of the alliance
        if (p:GetMemberIsActive(i) == 1) then
            local n = p:GetMemberName(i)
            if (type(n) == 'string' and n:lower() == want) then
                if (p:GetMemberZone(i) ~= zone) then return nil, n .. ' is in another zone.' end
                local hp, mp = p:GetMemberHPPercent(i), p:GetMemberMPPercent(i)
                -- Both 0: just zoned in and not filled in yet, or knocked out with nothing left.
                if (hp == 0 and mp == 0) then return nil, 'No HP or MP known for ' .. n .. ' right now.' end
                return n, mp
            end
        end
    end
    return nil, 'Nobody with that name is in your party or alliance.'
end
local function Words(name, mp) return (S.text:gsub('{name}', name):gsub('{mp}', tostring(mp))) end
local function Tell()
    R.told = os.clock()
    if (S.chat) then ctx.say(Words(R.name, R.mp)) end
    pcall(C.Alert, S.alert)
end
local function Tick()
    if (os.clock() - R.at < 0.5) then return end
    R.at = os.clock()
    local ok, name, mp = pcall(Read)
    if (not ok) then name, mp = nil, 'The party list could not be read.' end
    if (name == nil) then Forget(); R.why = mp; return end
    if (name ~= R.name) then R.low, R.hits = false, 0 end
    R.name, R.mp, R.why = name, mp, nil
    if (not S.town and C.InTown()) then R.low, R.hits = false, 0; return end
    if (R.low) then
        if (mp >= math.max(S.low, S.ok)) then R.low, R.hits = false, 0
        elseif (S.again > 0 and os.clock() - R.told >= S.again) then Tell() end
    elseif (mp < S.low) then
        R.hits = R.hits + 1
        if (R.hits >= 2) then R.low = true; Tell() end -- two reads in a row: zoning can show a wrong one
    else
        R.hits = 0
    end
end

-- ----- the words on screen -----
local first, moving, dirty, preview = true, false, false, false
if (info.RegisterPos ~= nil) then
    info.RegisterPos('lowmp', function() return { S.x or false, S.y or false } end, function(t)
        if (not tonumber(t[1]) or not tonumber(t[2])) then return end
        S.x, S.y = t[1], t[2]
        first = true
        Save()
    end)
end
local function Window(text)
    -- Pinned to its spot, and clicks go through it, unless a Shift drag is moving it.
    local okS, shift = pcall(function() return imgui.GetIO().KeyShift end)
    moving = (okS and shift == true) or (moving and imgui.IsMouseDown(0))
    if (first or not moving) then imgui.SetNextWindowPos({ S.x or 400, S.y or 250 }, ImGuiCond_Always) end
    first = false
    local th = info.theme.Push()
    imgui.SetNextWindowBgAlpha(S.bg)
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoResize, ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoFocusOnAppearing,
        ImGuiWindowFlags_NoNav or 0)
    if (not moving) then flags = bit.bor(flags, ImGuiWindowFlags_NoMove or 4, ImGuiWindowFlags_NoInputs or 0) end
    flags = bit.bor(flags, C.Layer('lowmp'))
    pcall(info.snap.Before, 'infomanager:lowmp')
    C.TextBegin('lowmp')
    if (imgui.Begin('Low MP alert##imlowmp', { true }, flags)) then
        pcall(info.snap.After, 'infomanager:lowmp')
        imgui.PushStyleColor(ImGuiCol_Text, S.color)
        imgui.TextUnformatted(text) -- as it is: the text has a % in it
        imgui.PopStyleColor()
        if (moving) then
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            if (okP) then
                if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
                if (wx ~= nil and (math.abs(wx - (S.x or 400)) > 0.5 or math.abs(wy - (S.y or 250)) > 0.5)) then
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
function M.present()
    pcall(C.AlertPresent)
    if (not S.on or not C.InGame()) then Forget(); moving, preview = false, false; return end
    Tick()
    if (S.screen and R.low) then Window(Words(R.name, R.mp))
    elseif (S.screen and preview) then Window(Words(Want() ~= '' and Want() or 'Name', math.max(0, S.low - 1)))
    else moving = false end
end
function M.unload() if (dirty) then Save() end end

-- ----- Settings > Low MP alert -----
local function Check(label, key, tip)
    local v = { S[key] == true }
    if (imgui.Checkbox(label .. '##lmp' .. key, v)) then S[key] = v[1] == true; Save() end
    if (tip) then C.Tip(tip) end
end
local function DrawSettings()
    Check('Tell me not to pull when someone\'s MP is low', 'on',
        'Watches the MP of one person in your party or alliance. Only you see or hear it.')
    if (not S.on) then return end
    local n = { S.name }
    imgui.SetNextItemWidth(info.Px(180))
    if (imgui.InputText('Name to watch##lmpname', n, 32)) then S.name = n[1]; Forget(); R.at = -10; Save() end
    C.Tip('The full character name. Capitals don\'t matter, and your own name works too.')
    if (R.name ~= nil) then
        imgui.TextUnformatted(string.format('%s: %d%% MP now', R.name, R.mp))
        if (not S.town and C.InTown()) then imgui.SameLine(); imgui.TextDisabled('(you are in town, so no alerts)') end
    elseif (R.why ~= nil) then
        imgui.TextDisabled(R.why)
    end
    imgui.Separator()
    local lo = { S.low }
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.SliderInt('Too low: below this##lmplow', lo, 1, 100, '%d%% MP')) then
        S.low = math.max(1, math.min(100, lo[1]))
        S.ok = math.max(S.ok, S.low)
        Save()
    end
    local up = { S.ok }
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.SliderInt('OK again: at or above this##lmpok', up, 1, 100, '%d%% MP')) then
        S.ok = math.max(S.low, math.min(100, up[1]))
        Save()
    end
    C.Tip('Once it has warned you, it counts as low until their MP is back up to this.\nThen the words go away and it can warn you again.')
    local ag = { S.again }
    imgui.SetNextItemWidth(info.Px(120))
    if (imgui.InputInt('Repeat every (seconds, 0 = tell me once)##lmpagain', ag, 5, 30)) then
        S.again = math.max(0, math.min(3600, ag[1]))
        Save()
    end
    C.Tip('The chat line, flash and sound again while their MP is still low.')
    Check('In town too', 'town')
    imgui.Separator()
    local t = { S.text }
    imgui.SetNextItemWidth(info.Px(320))
    if (imgui.InputText('Message##lmptext', t, 120)) then S.text = t[1]; Save() end
    C.Tip('{name} becomes their name and {mp} their MP percent.')
    Check('Message on screen while it\'s low', 'screen')
    if (S.screen) then
        imgui.Indent(16)
        local pv = { preview }
        if (imgui.Checkbox('Show it now to place it##lmppv', pv)) then preview = pv[1] == true end
        imgui.SameLine(); imgui.TextDisabled('Hold Shift and drag it to move it.')
        C.TextSlider('lowmp', 'Text size')
        local bg = { S.bg }
        imgui.SetNextItemWidth(info.Px(220))
        if (imgui.SliderFloat('Background##lmpbg', bg, 0.0, 1.0, '%.2f')) then S.bg = bg[1]; Save() end
        if (imgui.ColorEdit4('Text color##lmpc', S.color, ImGuiColorEditFlags_NoInputs or 32)) then Save() end
        imgui.Unindent(16)
    end
    Check('Message in chat', 'chat', 'A line in your own chat log. It is not sent to the party.')
    if (C.AlertSettings(S.alert, 'lowmp')) then Save() end
    C.ResetButton('lowmp', function()
        for k in pairs(DEF) do if (k ~= 'name') then S[k] = Fresh(k) end end
        S.alert = C.AlertDefaults(nil)
        C.SetTextScale('lowmp', TEXT)
        Forget()
        Save()
    end, 'the low MP alert (the name stays)')
end
M.settings = { { name = 'Low MP alert', draw = DrawSettings } }
return M
end
