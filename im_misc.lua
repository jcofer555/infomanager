-- InfoManager: odds and ends.
--  * Mouse pointer: draws a pointer while the mouse is over any addon window, so it doesn't vanish.
--  * Quick logout / shutdown (off by default, Settings > Mouse & quick logout): LB three times
--    quickly or Ctrl three times quickly asks "Log out?"; RB or Alt three times quickly asks
--    "Shut down?". Nothing is sent until you pick Yes (click it, or press Start; B, Back or No
--    cancels). A is left alone: xmacro's palette (opened by the same bumper) runs its macro on A.
--    Works whether the game reads the controller through XInput or DirectInput.
--  (The controller mouse for the Character Info window was removed at the user's request; B x3 / X x3
--  to hide / show it is in infomanager.lua.)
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
S.tfps = S.tfps or {}
if (S.quit == nil) then S.quit = false end
local function Save() C.Save('misc_settings.lua', S) end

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
    -- Start = Yes, B or Back = No. (Not A: with xmacro, the bumper presses leave its palette open
    -- and A would run the highlighted macro too.)
    if (quit.ask ~= nil and (b == 4 or b == 5 or b == 13)) then
        if (down) then Answer(b == 4) end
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
        if (imgui.Button('Yes (Start)', { 120, 0 })) then Answer(true) end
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

-- ----- controller: pick a tab in the Character Info window -----
-- While the window is showing: D-pad Left / Right moves a highlight over the tabs (shown at the top
-- of the window) and A opens that tab. Only those presses are kept from the game, and A only while
-- a highlight is up (it goes away 4 seconds after the last press). Like xmacro, a blocked press
-- also has its release blocked. Settings > Tabs and checks > "Controller: D-pad picks a tab".
local pad = { idx = nil, at = -10, blocked = {}, rep = nil, dpad = nil }
local function PadTabs()
    local out = {}
    if (info.settings == nil or info.settings.Order == nil) then return out end
    for _, n in ipairs(info.settings.Order()) do
        if (info.settings.Tab == nil or info.settings.Tab(n) ~= false) then out[#out + 1] = n end
    end
    out[#out + 1] = 'Settings'
    return out
end
local function MainShown()
    if (info.WindowBarStates == nil) then return false end
    local ok, st = pcall(info.WindowBarStates)
    return ok and st[1] ~= nil and st[1].key == 'main' and st[1].shown == true
end
local function PadActive() return pad.idx ~= nil and os.clock() - pad.at < 4 end
local function PadMove(dir)
    local tabs = PadTabs()
    if (#tabs == 0) then return end
    local i = PadActive() and pad.idx or (pad.last or 1)
    if (PadActive()) then i = ((i - 1 + dir) % #tabs) + 1 end
    pad.idx, pad.at, pad.tabs = math.min(i, #tabs), os.clock(), tabs
end
local function PadOpen()
    local name = pad.tabs and pad.tabs[pad.idx]
    if (name == nil) then return end
    if (name == 'Items') then info.selectItemsTab = true
    elseif (name == 'Settings') then info.selectSettings = true
    else info.selectTab = name end
    pad.last, pad.idx = pad.idx, nil
end
-- 0 Up, 1 Down, 2 Left, 3 Right, 12 A (XInput ids).
local function PadTabButton(b, down)
    if (not down) then
        local was = pad.blocked[b]; pad.blocked[b] = nil
        if (b == 2 or b == 3) then pad.rep = nil end
        return was == true
    end
    if (info.settings == nil or info.settings.On('padtabs') == false or not C.InGame() or not MainShown()) then return false end
    if (b == 2 or b == 3) then
        PadMove(b == 2 and -1 or 1)
        pad.rep = { b = b, next = os.clock() + 0.35 }
        pad.blocked[b] = true
        return true
    end
    if (b == 12 and PadActive()) then
        PadOpen()
        pad.blocked[b] = true
        return true
    end
    return false
end
-- Holding Left / Right keeps moving (0.35 s, then every 0.12 s).
local function PadRepeat()
    if (pad.rep ~= nil and os.clock() >= pad.rep.next) then
        PadMove(pad.rep.b == 2 and -1 or 1)
        pad.rep.next = os.clock() + 0.12
    end
end
-- Drawn at the top of the Character Info window while a highlight is up.
function info.DrawPadHint()
    PadRepeat()
    if (not PadActive() or pad.tabs == nil) then return end
    local n = #pad.tabs
    local prev = pad.tabs[((pad.idx - 2) % n) + 1]
    local nxt = pad.tabs[(pad.idx % n) + 1]
    imgui.TextDisabled('Controller:  ' .. prev .. '  <')
    imgui.SameLine()
    C.Green('[ ' .. pad.tabs[pad.idx] .. ' ]')
    imgui.SameLine()
    imgui.TextDisabled('>  ' .. nxt .. '      A opens it')
end

function M.xinput_button(e)
    local b, down = e.button, (e.state == 1)
    if (PadTabButton(b, down)) then e.blocked = true; return end
    if (QuitButton(b, down)) then e.blocked = true end
end

-- DirectInput: buttons start at 48 and read 128 when pressed. Translated to the XInput ids used above.
local DBTN = { [48] = 12, [49] = 13, [50] = 14, [51] = 15, [52] = 8, [53] = 9, [54] = 5, [55] = 4, [56] = 6, [57] = 7 }
local DPAD = { [0] = 0, [9000] = 3, [18000] = 1, [27000] = 2 }
function M.dinput_button(e)
    local b = e.button
    if (b == 32) then -- D-pad, reported as an angle
        local dir = DPAD[e.state]
        local block = false
        if (pad.dpad ~= nil and pad.dpad ~= dir) then block = PadTabButton(pad.dpad, false) or block end
        if (dir ~= nil and dir ~= pad.dpad) then block = PadTabButton(dir, true) or block end
        pad.dpad = dir
        if (block) then e.blocked = true end
        return
    end
    if (DBTN[b] ~= nil) then
        local f = { button = DBTN[b], state = (e.state == 128) and 1 or 0 }
        M.xinput_button(f)
        if (f.blocked) then e.blocked = true end
        return
    end
end

-- ----- Eco Warrior from Eeko-Weeko -----
-- Talking to Eeko-Weeko in Windurst, she says which consulates you've helped:
-- "...it coming from the direction of the Windurst Consulate and Bastok Consulate."
-- Those nations are marked done on the Resets tab (info.EcoSync in infomanager.lua).
-- Getting the Eco Warrior reward key item records that nation, like its button on the Resets tab:
-- Indigested Stalagmite = San d'Oria, Indigested Meat = Windurst, Indigested Ore = Bastok.
local ECO_ITEMS = { stalagmite = 'sandoria', meat = 'windurst', ore = 'bastok' }
local ecoSeen = -10
local function EcoItem(msg)
    local low = C.CleanText(msg):lower()
    -- They are key items: "Obtained key item: Indigested stalagmite." (only ever your own).
    -- A normal "<name> obtains an ..." line counts too, if it's you.
    local what = low:match('obtained key item:?%s*an?%s*indigested (%a+)') or low:match('obtained key item:?%s*indigested (%a+)')
    if (what == nil) then
        what = low:match('obtains? an? indigested (%a+)')
        local me = (C.PlayerName() or ''):lower()
        local who = low:match('(%S+)%s+obtains? an? indigested') -- (a timestamp addon can put [12:34] in front)
        if (who ~= 'you' and who ~= me) then return end
    end
    local nation = what and ECO_ITEMS[what]
    if (nation == nil) then return end
    if (os.clock() - ecoSeen < 2) then return end -- the same drop can show twice
    ecoSeen = os.clock()
    if (info.RecordReset ~= nil) then pcall(info.RecordReset, 'eco', true, nation) end
end

function M.text_in(e)
    local msg = e.message_modified or e.message
    if (type(msg) == 'string' and msg:lower():find('indigested', 1, true)) then pcall(EcoItem, msg); return end
    if (type(msg) ~= 'string' or not msg:find('Eeko%-Weeko')) then return end
    local low = msg:gsub('[\30\31].', ''):lower()
    local part = low:match('from the direction of (.*)')
    if (part == nil) then return end
    local done = {}
    if (part:find('windurst', 1, true)) then done.windurst = true end
    if (part:find('bastok', 1, true)) then done.bastok = true end
    if (part:find('san d', 1, true) or part:find('sandoria', 1, true)) then done.sandoria = true end
    if (next(done) ~= nil and info.EcoSync ~= nil) then pcall(info.EcoSync, done) end
end

-- ----- no food reminder -----
-- Outside town for 3 minutes in a row (zoning starts the count again) with no food effect on:
-- say so once (chat + the alert you pick). Eating re-arms it for when the food wears off.
S.food = S.food or {}
if (S.food.on == nil) then S.food.on = true end
S.food.alert = C.AlertDefaults(S.food.alert)
local food = { zone = nil, since = nil, told = false, checkAt = -10 }
local function FoodTick()
    if (not S.food.on or os.clock() - food.checkAt < 1) then return end
    food.checkAt = os.clock()
    if (not C.InGame()) then food.zone, food.since = nil, nil; return end
    local z = C.ZoneId()
    if (z ~= food.zone) then food.zone, food.since, food.told = z, os.clock(), false end
    if (C.InTown(z)) then food.since = os.clock(); return end
    if (C.Buffs()[C.BUFF_FOOD]) then food.told = false; return end
    if (not food.told and os.clock() - food.since >= 180) then
        food.told = true
        ctx.say('No food effect on. Time to eat?')
        pcall(C.Alert, S.food.alert)
    end
end
local function DrawFood()
    local v = { S.food.on == true }
    if (imgui.Checkbox('Remind me when I have no food effect##foodon', v)) then S.food.on = v[1]; Save() end
    C.Tip('Only outside town, after 3 minutes there in a row. Zoning starts the 3 minutes again.\nIt says so once; after you eat, it reminds you again when the food wears off.')
    if (S.food.on) then
        imgui.TextDisabled('Besides the chat line:')
        if (C.AlertSettings(S.food.alert, 'food')) then Save() end
    end
end

-- ----- every frame -----
local cursorSet = false
function M.present()
    pcall(DrawQuit)
    pcall(FoodTick)
    local io = imgui.GetIO()
    local want = false
    if (S.cursor) then
        local ok, cap = pcall(function() return io.WantCaptureMouse end)
        want = (ok and cap == true)
    end
    if (want or cursorSet) then
        pcall(function() io.MouseDrawCursor = want end)
        cursorSet = want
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
    imgui.Separator()
    imgui.Text('Quick logout / shutdown')
    v = { S.quit == true }
    if (imgui.Checkbox('LB or Ctrl three times quickly: Log out?   RB or Alt three times quickly: Shut down?', v)) then S.quit = v[1]; quit.ask = nil; Save() end
    C.Tip('Opens a Yes / No prompt in the middle of the screen. Nothing is sent until you pick Yes\n(click it or press Start). B, Back or No cancels. Then the game runs /logout or /shutdown as usual.')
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
    { name = 'Mouse & quick logout', draw = DrawPad },
    { name = 'TrueFPS', draw = DrawTrueFPS },
    { name = 'Food reminder', draw = DrawFood },
    { name = 'Window layers', draw = function() C.LayerSettings() end },
    { name = 'Credits', draw = DrawCredits },
}
return M
end
