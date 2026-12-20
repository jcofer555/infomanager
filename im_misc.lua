-- InfoManager: odds and ends.
--  * Mouse pointer: draws a pointer while the mouse is over any addon window, so it doesn't vanish.
--  * Controller mouse: on an Xbox controller, click the right stick (R3) while the Character Info
--    window is showing to drive the mouse with the controller: left stick / D-pad move the pointer,
--    A = click, X = right click, right stick = scroll, LB / RB = previous / next tab, B = back to the
--    game. While it is on, those buttons don't reach the game.
--  * TrueFPS (a separate plugin by SQLCommit): buttons for it in Settings, and optional load with
--    InfoManager.
--  * Credits page.
return function(info, ctx)
local imgui = require('imgui')
local ffi = require('ffi')
local C = info.C
local M = {}

local S = C.Load('misc_settings.lua') or {}
if (S.cursor == nil) then S.cursor = true end
if (S.pad == nil) then S.pad = true end
if (S.padSpeed == nil) then S.padSpeed = 1.0 end
S.tfps = S.tfps or {}
local function Save() C.Save('misc_settings.lua', S) end

-- ----- Windows mouse functions -----
pcall(ffi.cdef, [[
    typedef struct { long x; long y; } IM_POINT;
    int GetCursorPos(IM_POINT* p);
    int SetCursorPos(int x, int y);
    void mouse_event(uint32_t flags, uint32_t dx, uint32_t dy, int32_t data, uintptr_t extra);
    typedef struct { uint16_t wButtons; uint8_t bLeftTrigger; uint8_t bRightTrigger; int16_t sThumbLX; int16_t sThumbLY; int16_t sThumbRX; int16_t sThumbRY; } IM_XGAMEPAD;
    typedef struct { uint32_t dwPacketNumber; IM_XGAMEPAD Gamepad; } IM_XSTATE;
]])
local okU, user32 = pcall(ffi.load, 'user32')
if (not okU) then user32 = nil end
local pt = user32 and ffi.new('IM_POINT[1]') or nil

local function MoveBy(dx, dy)
    if (user32 == nil or (dx == 0 and dy == 0)) then return end
    pcall(function()
        user32.GetCursorPos(pt)
        user32.SetCursorPos(math.floor(pt[0].x + dx + 0.5), math.floor(pt[0].y + dy + 0.5))
    end)
end
local function Mouse(flags, data)
    if (user32 ~= nil) then pcall(user32.mouse_event, flags, 0, 0, data or 0, 0) end
end

-- ----- controller mouse -----
local pad = { on = false, tabIdx = 1, lastWheel = 0, held = {} }
local BLOCK = { [0] = true, [1] = true, [2] = true, [3] = true, [7] = true, [8] = true, [9] = true, [12] = true, [13] = true, [14] = true }

local function WindowShowing() return not info.windowHidden end

local function SwitchTab(step)
    local list = {}
    for _, n in ipairs(info.settings.Order()) do if (info.settings.Tab(n)) then list[#list + 1] = n end end
    list[#list + 1] = 'Settings'
    pad.tabIdx = ((pad.tabIdx - 1 + step) % #list) + 1
    local name = list[pad.tabIdx]
    if (name == 'Settings') then info.selectSettings = 'general' else info.selectTab = name end
end

function M.xinput_button(e)
    if (not S.pad or user32 == nil) then return end
    local b, down = e.button, (e.state == 1)
    if (not pad.on) then
        if (b == 7 and down and WindowShowing()) then
            pad.on = true
            e.blocked = true
        end
        return
    end
    if (not WindowShowing()) then pad.on = false; return end
    if (b == 12) then Mouse(down and 0x0002 or 0x0004)        -- A: left button
    elseif (b == 14) then Mouse(down and 0x0008 or 0x0010)    -- X: right button
    elseif (down and (b == 13 or b == 7)) then pad.on = false  -- B or R3: back to the game
    elseif (down and b == 8) then SwitchTab(-1)
    elseif (down and b == 9) then SwitchTab(1)
    elseif (b >= 0 and b <= 3) then
        -- One step on press; holding keeps moving (handled with the stick).
        pad.held[b] = down or nil
        if (down) then
            local s = 6 * S.padSpeed
            MoveBy((b == 2 and -s) or (b == 3 and s) or 0, (b == 0 and -s) or (b == 1 and s) or 0)
        end
    end
    if (BLOCK[b]) then e.blocked = true end
end

function M.xinput_state(e)
    if (not pad.on or e.state == nil) then return end
    if (not WindowShowing()) then pad.on = false; return end
    pcall(function()
        local st = ffi.cast('IM_XSTATE*', e.state)
        local g = st.Gamepad
        local function Axis(v)
            v = tonumber(v) or 0
            if (math.abs(v) < 7000) then return 0 end
            local f = (math.abs(v) - 7000) / (32767 - 7000)
            return (v < 0 and -1 or 1) * f * f
        end
        local sp = 22 * S.padSpeed
        local dx, dy = Axis(g.sThumbLX) * sp, -Axis(g.sThumbLY) * sp
        local d = 4 * S.padSpeed
        if (pad.held[2]) then dx = dx - d end
        if (pad.held[3]) then dx = dx + d end
        if (pad.held[0]) then dy = dy - d end
        if (pad.held[1]) then dy = dy + d end
        MoveBy(dx, dy)
        local wy = Axis(g.sThumbRY)
        if (wy ~= 0 and os.clock() - pad.lastWheel > 0.06) then
            pad.lastWheel = os.clock()
            Mouse(0x0800, math.floor(wy * 120))
        end
        -- The sticks don't move the character while the controller drives the mouse.
        g.sThumbLX, g.sThumbLY, g.sThumbRX, g.sThumbRY = 0, 0, 0, 0
    end)
end

-- ----- every frame -----
local cursorSet = false
function M.present()
    local io = imgui.GetIO()
    local want = false
    if (S.cursor) then
        local ok, cap = pcall(function() return io.WantCaptureMouse end)
        want = (ok and cap == true) or pad.on
    end
    if (want or cursorSet) then
        pcall(function() io.MouseDrawCursor = want end)
        cursorSet = want
    end
    if (pad.on) then
        pcall(function()
            local mx, my = C.MousePos()
            if (mx ~= nil) then
                local dl = imgui.GetForegroundDrawList()
                local t = 'Controller mouse: A click, X right click, LB/RB tabs, B back to game'
                local tw = imgui.CalcTextSize(t)
                if (type(tw) == 'table') then tw = tw.x or tw[1] end
                dl:AddRectFilled({ mx + 14, my + 18 }, { mx + 18 + tw, my + 36 }, 0xC0000000, 3)
                dl:AddText({ mx + 16, my + 20 }, 0xFFFFFFFF, t)
            end
        end)
    end
end

function M.unload()
    if (cursorSet) then pcall(function() imgui.GetIO().MouseDrawCursor = false end) end
end

-- ----- TrueFPS -----
local TFPS_URL = 'https://github.com/SQLCommit/TrueFPS'
local function TfpsInstalled()
    return ashita.fs.exists(AshitaCore:GetInstallPath() .. 'plugins\\truefps.dll')
end
local function TfpsLoaded()
    local ok, v = pcall(function()
        local pm = AshitaCore:GetPluginManager()
        if (pm.IsLoaded ~= nil) then return pm:IsLoaded('truefps') end
        return pm:Get('truefps') ~= nil
    end)
    if (ok) then return v == true end
    return nil
end
if (S.tfps.autoload and TfpsInstalled() and TfpsLoaded() ~= true) then C.Queue('/load truefps') end

local function DrawTrueFPS()
    imgui.TextWrapped('TrueFPS by SQLCommit plays FFXI at high frame rates with normal game speed, faster cutscenes and automatic recovery from cutscene freezes. It is its own Ashita plugin (MIT license); these buttons just send its commands.')
    imgui.TextDisabled(TFPS_URL)
    if (imgui.SmallButton('Copy link##tfpslink')) then pcall(imgui.SetClipboardText, TFPS_URL) end
    imgui.Separator()
    local inst, loaded = TfpsInstalled(), TfpsLoaded()
    if (not inst) then
        C.Orange('Not installed: put truefps.dll in Ashita\'s plugins folder (download the release that matches your Ashita plugin interface).')
        return
    end
    if (loaded == true) then C.Green('Installed and loaded.') elseif (loaded == false) then imgui.Text('Installed, not loaded.') else imgui.Text('Installed.') end
    if (imgui.Button('Load##tfps')) then C.Queue('/load truefps') end
    imgui.SameLine()
    if (imgui.Button('Unload##tfps')) then C.Queue('/unload truefps') end
    imgui.SameLine()
    if (imgui.Button('Open TrueFPS settings##tfps')) then C.Queue('/truefps') end
    imgui.SameLine()
    if (imgui.Button('Status##tfps')) then C.Queue('/truefps status') end
    local v = { S.tfps.autoload == true }
    if (imgui.Checkbox('Load TrueFPS when InfoManager loads', v)) then S.tfps.autoload = v[1] or nil; Save() end
    imgui.Spacing()
    imgui.Text('Frame limit:')
    for _, r in ipairs({ '30', '60', 'max', 'off' }) do
        imgui.SameLine()
        if (imgui.SmallButton((r == 'off' and 'uncapped' or r) .. '##tfl' .. r)) then C.Queue('/truefps limit ' .. r) end
    end
    imgui.Text('Cutscene speed:')
    for _, r in ipairs({ 'off', '2', '3', '4', '5', '6' }) do
        imgui.SameLine()
        if (imgui.SmallButton((r == 'off' and 'normal' or (r .. 'x')) .. '##tfc' .. r)) then C.Queue('/truefps cutscene ' .. r) end
    end
    imgui.Text('Smooth mode:')
    imgui.SameLine(); if (imgui.SmallButton('On##tfsm')) then C.Queue('/truefps smooth on') end
    imgui.SameLine(); if (imgui.SmallButton('Off##tfsm')) then C.Queue('/truefps smooth off') end
    imgui.Text('FPS counter:')
    imgui.SameLine(); if (imgui.SmallButton('Show##tfov')) then C.Queue('/truefps overlay on') end
    imgui.SameLine(); if (imgui.SmallButton('Hide##tfov')) then C.Queue('/truefps overlay off') end
end

-- ----- settings pages -----
local function DrawPad()
    local v = { S.cursor == true }
    if (imgui.Checkbox('Draw a mouse pointer over addon windows', v)) then S.cursor = v[1]; Save() end
    C.Tip('Fixes the pointer disappearing while it is over InfoManager (or any other addon) windows.')
    v = { S.pad == true }
    if (imgui.Checkbox('Controller mouse (click the right stick while the window is showing)', v)) then S.pad = v[1]; pad.on = false; Save() end
    imgui.TextDisabled('Left stick / D-pad: move   A: click   X: right click   Right stick: scroll')
    imgui.TextDisabled('LB / RB: previous / next tab   B or right stick click: back to the game')
    imgui.SetNextItemWidth(160)
    local sp = { S.padSpeed or 1 }
    if (imgui.SliderFloat('Pointer speed', sp, 0.3, 3.0, '%.1f')) then S.padSpeed = sp[1]; Save() end
    if (user32 == nil) then C.Orange('Windows mouse functions are not available, so the controller mouse cannot work.') end
end

local function DrawCredits()
    imgui.TextWrapped('InfoManager by jcofer555. Thanks to the people whose work it uses or learned from:')
    imgui.Spacing()
    local rows = {
        { 'Metrics', 'by Metra of HorizonXI (BSD license). Runs inside the Metrics tab; its license is in metrics\\LICENSE.txt.' },
        { 'XIUI', 'by Team XIUI (github.com/tirem/XIUI). The ready check works with XIUI\'s, and the gil session tracking and bag fullness colors follow how XIUI does them.' },
        { 'Find', 'by MalRD, zombie343 and sippius (Ashita v4 port). The Items tab and /find work the same way and use its storage slip list.' },
        { 'TrueFPS', 'by SQLCommit (MIT license, github.com/SQLCommit/TrueFPS). A separate plugin; Settings > TrueFPS has buttons for it.' },
        { 'HorizonXI wiki', 'horizonffxi.wiki (CC BY-SA 4.0): quests, missions, battlefields, HAAP, abilities, airship times, weather forecast.' },
        { 'LandSandBoat', 'the open FFXI server project (GPL): weather patterns and guild hours.' },
        { 'pyogenes.com', 'Vana\'diel time, moon phase and timer formulas.' },
    }
    if (imgui.BeginTable('##credits', 2, ImGuiTableFlags_RowBg)) then
        imgui.TableSetupColumn('Name', ImGuiTableColumnFlags_WidthFixed, 120)
        imgui.TableSetupColumn('Credit')
        for _, r in ipairs(rows) do
            imgui.TableNextRow()
            imgui.TableNextColumn(); imgui.TextColored({ 1.0, 0.85, 0.4, 1 }, r[1])
            imgui.TableNextColumn(); imgui.TextWrapped(r[2])
        end
        imgui.EndTable()
    end
end

M.settings = {
    { name = 'Controller & mouse', draw = DrawPad },
    { name = 'TrueFPS', draw = DrawTrueFPS },
    { name = 'Credits', draw = DrawCredits },
}
return M
end
