-- InfoManager: login countdown (user's ask). After a crash or a lost connection the server keeps the
-- character online for a while, and the game won't let it back in until then (POL-3301 / 3305).
-- A small window, on the character select screen only, counts down to when it's worth trying again.
-- Settings > Login timer.
-- The wait is 75 seconds unless changed (user's pick). The HorizonXI wiki (POL - 3301/3305) says 10
-- minutes, that trying sooner will likely start the wait over, and that past 20 minutes it takes a GM.
-- The server never says how long is left, so this is an estimate.
-- While you play, login_timer.txt is rewritten every second with the full wait and the time of writing
-- (user's ask). After a crash, how long ago it was last written tells how much of the wait is left.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local FILE, LAST = 'login_wait.lua', 'login_timer.txt'
local EVERY = 1            -- seconds between writes while playing
local GM_AFTER = 20 * 60   -- the wiki's "ask a GM" point
local KEEP = 60 * 60       -- the window goes away by itself this long after the crash
local MIN_WAIT, MAX_WAIT = 10, 1200 -- seconds
-- 0x00B logout states sent for /logout and /shutdown (the others are zoning, timeouts and the like).
local CLEAN = { [1] = true, [5] = true, [7] = true }

local DEF = { on = true, normal = false, secs = 75, bg = 0.75 }
local S = C.Load(FILE) or {}
for k, v in pairs(DEF) do if (type(S[k]) ~= type(v)) then S[k] = v end end
S.secs = math.max(MIN_WAIT, math.min(MAX_WAIT, math.floor(S.secs)))
S.wait = nil -- the first version's setting, in minutes
if (S.v == nil and S.secs == 65) then S.secs = DEF.secs end -- 65 was the default before; picked again later, it stays
S.v = 2
local function Save() C.Save(FILE, S) end

-- L.at = os.time() last seen in the world, L.name = who, L.clean = left with /logout or /shutdown
local L = {}
local function ReadLast(path)
    local f = io.open(path, 'r')
    if (f == nil) then return nil end
    local s = f:read('*a') or ''
    f:close()
    local at, out = tonumber(s:match('written=(%d+)')), s:match('logged_out=(%a+)') -- the last line: the file is whole
    if (at == nil or (out ~= 'yes' and out ~= 'no')) then return nil end
    return { at = at, name = s:match('character=(%S+)'), clean = out == 'yes' }
end
local function SaveLast()
    pcall(function()
        if (L.at == nil) then return end
        ashita.fs.create_dir(ctx.dir)
        local p = C.Path(LAST)
        -- Written to a new file and swapped in, so a crash halfway through can't lose it.
        local f = io.open(p .. '.tmp', 'w')
        if (f == nil) then return end
        f:write(string.format('seconds=%d\nwritten=%d\ntime=%s\ncharacter=%s\nlogged_out=%s\n', S.secs, L.at,
            os.date('%Y-%m-%d %H:%M:%S', L.at), L.name or '', L.clean and 'yes' or 'no'))
        f:close()
        os.remove(p)
        os.rename(p .. '.tmp', p)
    end)
end
pcall(function() -- the first version's file
    os.remove(C.Path('login_last.lua'))
    os.remove(C.Path('login_last.lua.bak'))
end)
L = ReadLast(C.Path(LAST)) or ReadLast(C.Path(LAST) .. '.tmp') or L

local session = false   -- a character is in the world, or zoning
local left = false      -- logged out normally; the client still says "in the world" for a moment
local hidden = nil      -- the L.at that Hide was pressed for
local preview = false   -- shown from Settings, to put it in place
local nextSave = 0

local function Status()
    local ok, v = pcall(function() return C.Mem():GetPlayer():GetLoginStatus() end)
    return ok and tonumber(v) or nil
end

local function Track(st)
    if (st == 0) then
        if (session) then SaveLast() end -- lost connection: keep the exact time
        session, left = false, false
    elseif (st == 2 and not left) then
        session = true
        L.at, L.clean = os.time(), false
        L.name = C.PlayerName() or L.name
        hidden = nil
        if (os.clock() >= nextSave) then
            nextSave = os.clock() + EVERY
            SaveLast()
        end
    end
end

function M.packet_in(e)
    if (e.id == 0x00A) then
        session, left = true, false
    elseif (e.id == 0x00B and CLEAN[e.data:byte(0x04 + 1)]) then
        session, left = false, true
        L.at, L.clean = os.time(), true
        SaveLast()
    end
end

-- Seconds until the wait is over (below 0: over for that long), or nil when there is nothing to count.
local function Left()
    if (L.at == nil or (L.clean and not S.normal) or hidden == L.at) then return nil end
    local gone = os.time() - L.at
    if (gone < 0 or gone > KEEP) then return nil end
    return S.secs - gone, gone
end

-- ----- the window -----
local GREEN, YELLOW = { 0.45, 1.0, 0.45, 1.0 }, { 1.0, 0.85, 0.35, 1.0 }
local place, dirty = true, false
local function Window(sec, gone)
    if (place) then imgui.SetNextWindowPos({ S.x or 300, S.y or 200 }, ImGuiCond_Always); place = false end
    local th = info.theme.Push()
    imgui.SetNextWindowBgAlpha(S.bg)
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoResize, ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings,
        ImGuiWindowFlags_NoFocusOnAppearing, ImGuiWindowFlags_NoNav or 0, C.Layer('loginwait'))
    pcall(info.snap.Before, 'infomanager:loginwait')
    C.TextBegin('loginwait')
    if (imgui.Begin('Login timer##imloginwait', { true }, flags)) then
        pcall(info.snap.After, 'infomanager:loginwait')
        imgui.Text((L.name or 'Your character') .. (L.clean and ' logged out' or ' was cut off') .. (preview and ' (preview)' or ''))
        if (sec > 0) then
            imgui.TextColored(YELLOW, string.format('Try logging in in %d:%02d', math.floor(sec / 60), sec % 60))
            imgui.TextDisabled('Trying sooner may start the wait over.')
        else
            imgui.TextColored(GREEN, 'You can try logging in now')
            if (gone >= GM_AFTER) then imgui.TextDisabled('Still blocked? The wiki says to open a GM ticket.') end
        end
        if (imgui.SmallButton('Restart##lwrs') and not preview) then
            L.at, L.clean = os.time(), false
            SaveLast()
        end
        C.Tip('Start the countdown over, for when you tried too soon and were turned away.')
        imgui.SameLine()
        if (imgui.SmallButton('Hide##lwhide')) then
            if (preview) then preview = false else hidden = L.at end
        end
        local ok, wx, wy = pcall(imgui.GetWindowPos)
        if (ok) then
            if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
            if (wx ~= nil and (math.abs(wx - (S.x or 300)) > 0.5 or math.abs(wy - (S.y or 200)) > 0.5)) then
                S.x, S.y = wx, wy
                dirty = true
            end
        end
    end
    if (dirty and not imgui.IsMouseDown(0)) then dirty = false; Save() end
    imgui.End()
    C.TextEnd()
    info.theme.Pop(th)
end

function M.present()
    if (not S.on) then preview = false; return end
    local st = Status()
    if (st == nil) then return end
    Track(st)
    -- Status 1 is loading: on the way in from character select, but also while zoning.
    if (st == 0 or (st == 1 and not session)) then
        preview = false
        local sec, gone = Left()
        if (sec ~= nil) then Window(sec, gone) else place = true end
    elseif (preview) then
        Window(S.secs, 0)
    else
        place = true
    end
end
function M.unload()
    if (dirty) then Save() end
    if (session) then SaveLast() end
end

-- ----- Settings > Login timer -----
local function Check(label, key, tip)
    local v = { S[key] == true }
    if (imgui.Checkbox(label .. '##lw' .. key, v)) then S[key] = v[1] == true; Save() end
    if (tip) then C.Tip(tip) end
end
local function DrawSettings()
    Check('Show a login countdown on the character select screen', 'on',
        'After a crash or a lost connection, counts down to when the server should let you back in.\nIt never shows while you are in the game.')
    if (not S.on) then return end
    imgui.TextDisabled('An estimate: the server doesn\'t say how long is left. If you still get turned away, raise it:')
    imgui.TextDisabled('the HorizonXI wiki says to wait 10 minutes (600 seconds).')
    local w = { S.secs }
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.SliderInt('Seconds to wait##lwwait', w, MIN_WAIT, MAX_WAIT)) then
        S.secs = math.max(MIN_WAIT, math.min(MAX_WAIT, w[1]))
        Save()
    end
    Check('Count down after a normal /logout or /shutdown too', 'normal', 'Off: only after a crash or a lost connection.')
    local p = { preview }
    if (imgui.Checkbox('Show it now, to put it where you want it##lwprev', p)) then preview = p[1] == true end
    imgui.TextDisabled('Drag the window to move it.')
    C.TextSlider('loginwait', 'Text size')
    local bg = { S.bg }
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.SliderFloat('Background##lwbg', bg, 0.0, 1.0, '%.2f')) then S.bg = bg[1]; Save() end
    C.ResetButton('loginwait', function()
        for k, v in pairs(DEF) do S[k] = v end
        C.SetTextScale('loginwait', 1)
        Save()
    end, 'the login timer')
end
M.settings = { { name = 'Login timer', draw = DrawSettings } }
return M
end
