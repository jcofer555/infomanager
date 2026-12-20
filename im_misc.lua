-- InfoManager: odds and ends.
--  * Mouse pointer: draws a pointer while the mouse is over any addon window, so it doesn't vanish.
--  * Controller mouse: on an Xbox controller, click the right stick (R3) while the Character Info
--    window is showing to drive the mouse with the controller: left stick / D-pad move the pointer,
--    A = click, X = right click, right stick = scroll, LB / RB = previous / next tab, B = back to the
--    game. While it is on, those buttons don't reach the game.
--    Works whether the game reads the controller through XInput or DirectInput (the game's
--    gamepad setting decides which one Ashita reports).
--  * Quick logout / shutdown (off by default, Settings > Controller & mouse): LB three times
--    quickly or Ctrl three times quickly asks "Log out?"; RB or Alt three times quickly asks
--    "Shut down?". Nothing is sent until you pick Yes (click it, or press A; B or No cancels).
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
if (S.quit == nil) then S.quit = false end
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

-- ----- quick logout / shutdown -----
local quit = { ask = nil, presses = { logout = {}, shutdown = {} }, down = {} }
local function Triple(kind)
    local now, keep = os.clock(), {}
    for _, t in ipairs(quit.presses[kind]) do if (now - t <= 0.8) then keep[#keep + 1] = t end end
    keep[#keep + 1] = now
    if (#keep >= 3) then
        keep = {}
        quit.ask = kind
        quit.focus = true
    end
    quit.presses[kind] = keep
end
local function Answer(yes)
    if (yes and quit.ask ~= nil) then C.Queue('/' .. quit.ask) end
    quit.ask = nil
end
-- Returns true if the button press was used by the prompt (so it doesn't reach the game).
local function QuitButton(b, down)
    if (not S.quit) then return false end
    if (quit.ask ~= nil and (b == 12 or b == 13)) then
        if (down) then Answer(b == 12) end
        return true
    end
    if ((b == 8 or b == 9) and down and not quit.down[b]) then Triple(b == 8 and 'logout' or 'shutdown') end
    quit.down[b] = down
    return false
end
local function DrawQuit()
    if (quit.ask == nil) then return end
    local io = imgui.GetIO()
    local ok, dw, dh = pcall(function() local d = io.DisplaySize; return d.x or d[1], d.y or d[2] end)
    if (ok and dw) then imgui.SetNextWindowPos({ dw / 2 - 130, dh / 2 - 50 }, ImGuiCond_Always) end
    if (quit.focus) then quit.focus = false; pcall(imgui.SetNextWindowFocus) end
    local flags = bit.bor(ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoSavedSettings)
    local open = { true }
    local title = (quit.ask == 'logout') and 'Log out?##imquit' or 'Shut down?##imquit'
    if (C.Begin(title, open, flags)) then
        imgui.Text(quit.ask == 'logout' and 'Log out of this character?' or 'Shut down the game?')
        if (imgui.Button('Yes (A)', { 120, 0 })) then Answer(true) end
        imgui.SameLine()
        if (imgui.Button('No (B)', { 120, 0 })) then Answer(false) end
    end
    C.End()
    if (not open[1]) then quit.ask = nil end
end
function M.key(e)
    if (not S.quit) then return end
    local vk = e.wparam
    local kind = ((vk == 0x11 or vk == 0xA2 or vk == 0xA3) and 'logout') or ((vk == 0x12 or vk == 0xA4 or vk == 0xA5) and 'shutdown') or nil
    if (kind == nil) then return end
    local lp = tonumber(e.lparam) or 0
    if (lp < 0) then lp = lp + 4294967296 end
    local up = lp >= 2147483648
    local wasDown = (lp % 2147483648) >= 1073741824
    if (up or wasDown) then return end
    Triple(kind)
end

local function SwitchTab(step)
    local list = {}
    for _, n in ipairs(info.settings.Order()) do if (info.settings.Tab(n)) then list[#list + 1] = n end end
    list[#list + 1] = 'Settings'
    pad.tabIdx = ((pad.tabIdx - 1 + step) % #list) + 1
    local name = list[pad.tabIdx]
    if (name == 'Settings') then info.selectSettings = 'general' else info.selectTab = name end
end

function M.xinput_button(e)
    local b, down = e.button, (e.state == 1)
    if (QuitButton(b, down)) then e.blocked = true; return end
    if (not S.pad or user32 == nil) then return end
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

-- DirectInput: buttons start at 48 and read 128 when pressed; the d-pad (32) is an angle; the
-- sticks are axes 0 / 4 (left) and 12 / 16 (right). Translated to the XInput ids used above.
local DBTN = { [48] = 12, [49] = 13, [50] = 14, [51] = 15, [52] = 8, [53] = 9, [54] = 5, [55] = 4, [56] = 6, [57] = 7 }
local DPAD = { [0] = 0, [9000] = 3, [18000] = 1, [27000] = 2 }
local dpadDir = nil
local axes = { min = 0, max = 0 }
function M.dinput_button(e)
    local b = e.button
    if (b == 32) then
        local dir = DPAD[e.state]
        if (dpadDir ~= nil and dpadDir ~= dir) then
            local f = { button = dpadDir, state = 0 }
            M.xinput_button(f)
            if (f.blocked) then e.blocked = true end
        end
        if (dir ~= nil and dir ~= dpadDir) then
            local f = { button = dir, state = 1 }
            M.xinput_button(f)
            if (f.blocked) then e.blocked = true end
        end
        dpadDir = dir
        return
    end
    if (DBTN[b] ~= nil) then
        local f = { button = DBTN[b], state = (e.state == 128) and 1 or 0 }
        M.xinput_button(f)
        if (f.blocked) then e.blocked = true end
        return
    end
    if (b == 0 or b == 4 or b == 12 or b == 16) then
        local v = tonumber(e.state) or 0
        axes[b] = v
        if (v < axes.min) then axes.min = v end
        if (v > axes.max) then axes.max = v end
        if (pad.on) then e.blocked = true end
    end
end
-- -1..1 from a DirectInput axis (range is learned from what it reports).
local function DAxis(b)
    local v = axes[b]
    if (v == nil) then return 0 end
    local center, span
    if (axes.min >= 0) then center, span = 32767, 32767 else center, span = 0, math.max(math.abs(axes.min), axes.max, 1000) end
    local f = (v - center) / span
    if (math.abs(f) < 0.22) then return 0 end
    local g = (math.abs(f) - 0.22) / 0.78
    return (f < 0 and -1 or 1) * math.min(1, g * g)
end
local function DInputMouse()
    if (not pad.on or axes[0] == nil) then return end
    local sp = 22 * S.padSpeed
    MoveBy(DAxis(0) * sp, DAxis(4) * sp)
    local wy = -DAxis(16)
    if (wy ~= 0 and os.clock() - pad.lastWheel > 0.06) then
        pad.lastWheel = os.clock()
        Mouse(0x0800, math.floor(wy * 120))
    end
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
    pcall(DrawQuit)
    pcall(DInputMouse)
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
    imgui.TextDisabled('Works with the game\'s gamepad set to XInput or DirectInput. If another addon (like xmacro) uses')
    imgui.TextDisabled('the same button, both react to it.')
    imgui.Separator()
    imgui.Text('Quick logout / shutdown')
    v = { S.quit == true }
    if (imgui.Checkbox('LB or Ctrl three times quickly: Log out?   RB or Alt three times quickly: Shut down?', v)) then S.quit = v[1]; quit.ask = nil; Save() end
    C.Tip('Opens a Yes / No prompt in the middle of the screen. Nothing is sent until you pick Yes\n(click it or press A). B or No cancels. Then the game runs /logout or /shutdown as usual.')
end

local function DrawCredits()
    imgui.TextWrapped('InfoManager by jcofer555. Thanks to the people whose work it uses or learned from:')
    imgui.Spacing()
    local rows = {
        { 'Metrics', 'by Metra of HorizonXI (BSD license). Runs inside the Metrics tab; its license is in metrics\\LICENSE.txt.' },
        { 'XIUI', 'by Team XIUI (github.com/tirem/XIUI). The gil session tracking and bag fullness colors follow how XIUI does them.' },
        { 'Find', 'by MalRD, zombie343 and sippius (Ashita v4 port). The Items tab and /find work the same way and use its storage slip list.' },
        { 'TrueFPS', 'by SQLCommit (MIT license, github.com/SQLCommit/TrueFPS). A separate plugin; Settings > TrueFPS has buttons for it.' },
        { 'HorizonXI wiki', 'horizonffxi.wiki (CC BY-SA 4.0): quests, missions, battlefields, HAAP, abilities, airship times, weather forecast.' },
        { 'boussole', 'map addon by loonsies (github.com/loonsies/boussole). The clock\'s map grid square (J-5) reads the game\'s map table the same way.' },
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
