-- InfoManager: odds and ends.
--  * Mouse pointer: keeps a pointer showing while the mouse is over any addon window (the Windows one, or
--    a drawn one when that isn't showing).
--  * Quick logout / shutdown (off by default, Bindings tab > Mouse & quick logout): LB three times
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
    flags = bit.bor(flags, C.Layer('quit'))
    C.TextBegin('quit')
    if (C.Begin(title, open, flags)) then
        imgui.Text(quit.ask == 'logout' and 'Log out of this character?' or 'Shut down the game?')
        if (imgui.Button('Yes (Start)', { 120, 0 })) then Answer(true) end
        imgui.SameLine()
        if (imgui.Button('No (B)', { 120, 0 })) then Answer(false) end
    end
    C.End()
    C.TextEnd()
    if (not open[1]) then quit.ask = nil end
end
-- Outpost menu cursor from the keyboard (key down and held-key repeats, like the menu itself).
local OP_KEYS = { [0x26] = 'up', [0x68] = 'up', [0x28] = 'down', [0x62] = 'down', [0x0D] = 'ok', [0x1B] = 'cancel' }
local function OutpostKey(e)
    if (info.OutpostMenuMove == nil) then return end
    local what = OP_KEYS[e.wparam]
    if (what == nil) then return end
    local lp = tonumber(e.lparam) or 0
    if (lp < 0) then lp = lp + 4294967296 end
    if (lp >= 2147483648) then return end -- key up
    if ((what == 'ok' or what == 'cancel') and (lp % 2147483648) >= 1073741824) then return end -- held Enter / Esc doesn't repeat
    info.OutpostMenuMove(what)
end
function M.key(e)
    pcall(OutpostKey, e)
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
-- also has its release blocked. Bindings tab > Built-in shortcuts > "Controller: D-pad picks a tab".
local pad = { idx = nil, at = -10, blocked = {}, rep = nil, dpad = nil }
local function PadTabs()
    local out = {}
    if (info.settings == nil or info.settings.Order == nil) then return out end
    for _, n in ipairs((info.settings.TopOrder or info.settings.Order)()) do
        local sh = info.settings.Shown or info.settings.Tab
        if (sh == nil or sh(n) ~= false) then out[#out + 1] = n end
    end
    out[#out + 1] = 'Settings'
    return out
end
local function PadLabel(n)
    if (type(n) == 'string' and n:sub(1, 6) == 'group:') then return n:sub(7) end
    return info.TabLabel and info.TabLabel(n) or n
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
    local prev = PadLabel(pad.tabs[((pad.idx - 2) % n) + 1])
    local nxt = PadLabel(pad.tabs[(pad.idx % n) + 1])
    imgui.TextDisabled('Controller:  ' .. prev .. '  <')
    imgui.SameLine()
    C.Green('[ ' .. PadLabel(pad.tabs[pad.idx]) .. ' ]')
    imgui.SameLine()
    imgui.TextDisabled('>  ' .. nxt .. '      A opens it')
end

function M.xinput_button(e)
    local b, down = e.button, (e.state == 1)
    if (down and info.OutpostMenuMove ~= nil) then
        if (b == 0) then info.OutpostMenuMove('up') elseif (b == 1) then info.OutpostMenuMove('down') elseif (b == 12) then info.OutpostMenuMove('ok') elseif (b == 13) then info.OutpostMenuMove('cancel') end
    end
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
        if (dir ~= nil and dir ~= pad.dpad) then
            block = PadTabButton(dir, true) or block
            if (info.OutpostMenuMove ~= nil and (dir == 0 or dir == 1)) then info.OutpostMenuMove(dir == 0 and 'up' or 'down') end
        end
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

-- ----- level up: "Ding!" button (user's ask) -----
-- When you attain a new level, a button shows for 10 seconds (or your own time). Clicking it says
-- "Ding! WAR70/NIN35" in linkshell and linkshell 2, with your true levels. Nothing is sent unless you click.
-- How long the Ding! button and the "wore off" popup stay, in seconds: your own number, 0 = until clicked.
local DING_STAY, EF_STAY = 10, 30
local function DingStay() return math.max(0, tonumber(S.dingStay) or DING_STAY) end
local function EfStay() return math.max(0, tonumber(S.efStay) or EF_STAY) end
local ding = nil -- { text, send, at }
local dingPlaced = false
-- "WAR70/NIN35" with the levels you really have. The game's own <job> and GetMainJobLevel give the
-- synced level while level synced; GetJobLevel doesn't. It can still be the old level at the moment
-- of leveling, so the level from the "attains level" line counts too.
local function TrueJobs(attained)
    local job, synced, sub, subSynced = C.Jobs()
    local player = C.Mem():GetPlayer()
    local function Real(id)
        local ok, v = pcall(function() return player:GetJobLevel(id) end)
        return (ok and type(v) == 'number') and v or 0
    end
    local main = math.max(Real(job), attained or 0)
    if (main <= 0) then main = synced end
    local mainText = (C.JOB[job] or '') .. main
    local text = mainText
    if (sub > 0 and info.HasSubJob(player)) then
        local realSub = Real(sub)
        -- The sub job is capped at half the main, never below 1.
        if (realSub <= 0) then realSub = subSynced else realSub = math.max(1, math.min(realSub, math.floor(main / 2))) end
        text = text .. '/' .. (C.JOB[sub] or '') .. realSub
    end
    return text, mainText
end
local function DingCheck(msg)
    if (S.dingOff) then return end
    local me = C.PlayerName()
    if (me == nil or me == '') then return end
    local plain = msg:gsub('[\30\31].', '')
    local lv = plain:match('%f[%w]' .. me:gsub('%p', '%%%0') .. ' attains level (%d+)')
    if (lv == nil) then return end
    -- The levels are written out instead of sending <job>, which would show the synced level (user's ask).
    local jobs, main = TrueJobs(tonumber(lv))
    ding = { text = 'Ding! ' .. main, send = 'Ding! ' .. jobs, at = os.clock() }
end
local function DrawDing()
    if (ding == nil) then return end
    local stay = DingStay()
    local left = stay - (os.clock() - ding.at)
    if ((stay > 0 and left <= 0) or not C.InGame()) then ding = nil; return end
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoCollapse,
        ImGuiWindowFlags_NoFocusOnAppearing)
    local pos = S.dingPos or { 400, 260 }
    imgui.SetNextWindowPos({ pos[1], pos[2] }, dingPlaced and (ImGuiCond_FirstUseEver or 4) or (ImGuiCond_Always or 1))
    dingPlaced = true
    flags = bit.bor(flags, C.Layer('ding'))
    C.TextBegin('ding')
    if (C.Begin('Ding##imding', { true }, flags)) then
        if (imgui.Button(ding.text .. '##dingbtn')) then
            local msg = ding.send or ding.text
            if (ding.test) then ctx.say('(Preview: this would say "' .. msg .. '" in linkshell and linkshell 2.)')
            else
                C.Queue('/l ' .. msg)
                -- 2 seconds apart, like the other multi-line sends, so the game doesn't drop the second one.
                info.After(2, function() C.Queue('/l2 ' .. msg) end)
            end
            ding = nil
        elseif (imgui.IsItemHovered()) then
            imgui.SetTooltip('Says "' .. (ding.send or ding.text) .. '" in linkshell and linkshell 2.')
        end
        imgui.SameLine()
        if (stay > 0) then
            imgui.TextDisabled(string.format('%ds', math.ceil(left)))
            imgui.SameLine()
        end
        if (imgui.SmallButton('x##dingx')) then ding = nil end
        -- Remember where it was dragged to.
        if (imgui.IsWindowHovered() and imgui.IsMouseReleased ~= nil and imgui.IsMouseReleased(0)) then
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            if (okP) then
                if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
                if (wx ~= nil and (S.dingPos == nil or S.dingPos[1] ~= math.floor(wx) or S.dingPos[2] ~= math.floor(wy))) then
                    S.dingPos = { math.floor(wx), math.floor(wy) }; Save()
                end
            end
        end
    end
    C.End()
    C.TextEnd()
end
info.dingTest = function() ding = { text = 'Ding! WAR75', send = 'Ding! WAR75/NIN37', at = os.clock(), test = true } end

function M.text_in(e)
    if (info.ChatModes[(e.mode or 0) % 256]) then return end -- players talking
    local msg = e.message_modified or e.message
    if (type(msg) == 'string' and msg:find('attains level', 1, true)) then pcall(DingCheck, msg) end
    if (not info.settings.Tab('Resets')) then return end -- Eco Warrior is on the Resets tab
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

-- ----- old food reminder settings -----
-- Food is now the first entry of the effects list below; these old values only seed that entry once.
S.food = S.food or {}
if (S.food.on == nil) then S.food.on = true end
if (S.food.wait == nil) then S.food.wait = 3 end
if (S.food.again == nil) then S.food.again = 0 end
if (S.food.zoneReset == nil) then S.food.zoneReset = true end
if (S.food.town == nil) then S.food.town = false end
if (S.food.before == nil) then S.food.before = 0 end
S.food.alert = C.AlertDefaults(S.food.alert)
-- ----- other effects to keep up (same rules as food) -----
-- S.effects = { { name, ids = { buff ids }, on, wait, again, before, zoneReset, town, alert } }
-- An ability, spell or anything else that puts a status effect on you: pick the effect by name
-- (the game's own list), and it is reminded the same way as food when that effect isn't on.
S.effects = S.effects or {}
-- Food used to have its own section; it is now the first entry of the same list (user's ask).
if (not S.food.inList) then
    table.insert(S.effects, 1, { name = 'Food', ids = { C.BUFF_FOOD }, on = S.food.on ~= false, wait = S.food.wait or 3,
        again = S.food.again or 0, before = S.food.before or 0, zoneReset = S.food.zoneReset ~= false, town = S.food.town == true,
        alert = S.food.alert })
    S.food.inList = true
    S.food.on = false -- the old food check stays off; the list entry does the work
    pcall(Save)
end
for _, ef in ipairs(S.effects) do ef.alert = C.AlertDefaults(ef.alert) end
local buffNames = nil -- { { id, name } } from the game's resources
local function BuffNames()
    if (buffNames ~= nil) then return buffNames end
    buffNames = {}
    pcall(function()
        local rm = AshitaCore:GetResourceManager()
        for id = 1, 1023 do
            local n = rm:GetString('buffs.names', id)
            if (type(n) == 'string' and n ~= '' and n ~= '.') then buffNames[#buffNames + 1] = { id, n } end
        end
    end)
    return buffNames
end
-- Effects that come in variants count as one: "Copy Image", "Copy Image (2)", "Copy Image (3)",
-- "Copy Image (4+)" are all Copy Image, so it's only reminded when none of them is on.
local function BaseName(n) return ((n or ''):gsub('%s*%b()%s*$', '')) end
local function IdsFor(name)
    local want, ids = BaseName(name):lower(), {}
    for _, b in ipairs(BuffNames()) do if (BaseName(b[2]):lower() == want) then ids[#ids + 1] = b[1] end end
    return ids
end
-- The effects matching what was typed: effect names with it in them, and for a spell's own name the
-- effect that spell gives ("Protect III" and "Protectra" give Protect, "Utsusemi: Ni" gives Copy Image,
-- "Mage's Ballad II" gives Ballad). Returns up to `most` names.
local SPELL_EFFECT = { utsusemi = 'copy image', tonko = 'invisible', monomi = 'sneak', protectra = 'protect', shellra = 'shell',
    barfira = 'barfire', barblizzara = 'barblizzard', baraera = 'baraero', barstonra = 'barstone', barthundra = 'barthunder',
    barwatera = 'barwater', barsleepra = 'barsleep', barpoisonra = 'barpoison', barparalyzra = 'barparalyze', barblindra = 'barblind',
    barsilencera = 'barsilence', barpetra = 'barpetrify', barvira = 'barvirus' }
local function EffectsLike(typed, most)
    local q = (typed or ''):lower():gsub('^%s+', ''):gsub('%s+$', '')
    local out, seen = {}, {}
    local function Look(test)
        for _, b in ipairs(BuffNames()) do
            local bn = BaseName(b[2])
            if (#out < most and not seen[bn:lower()] and test(bn:lower())) then seen[bn:lower()] = true; out[#out + 1] = bn end
        end
    end
    if (#q < 2) then return out end
    local spell = q:gsub(':.*$', ''):gsub('%s+[ivx]+$', '') -- "utsusemi: ni" / "protect iii" without the end
    local gives = SPELL_EFFECT[spell]
    if (gives == nil) then
        for s, e in pairs(SPELL_EFFECT) do if (#spell >= 4 and s:sub(1, #spell) == spell) then gives = e end end
    end
    if (gives ~= nil) then Look(function(n) return n == gives end) end
    Look(function(n) return n == spell end)
    Look(function(n) return n:find(q, 1, true) ~= nil end)
    if (#out == 0) then
        local last = spell:match('(%S+)$') or spell -- songs: the effect is named after the last word
        Look(function(n) return n == last end)
    end
    return out
end
-- Entries added before variants were merged: pick up the other variants too.
local efMerged = false
local function MergeVariants()
    if (efMerged) then return end
    efMerged = true
    for _, ef in ipairs(S.effects) do
        if (ef.name ~= 'Food' and not ef.pinned) then -- pinned = the effects were picked by hand
            local ids = IdsFor(ef.name)
            if (#ids > 0) then ef.ids, ef.name = ids, BaseName(ef.name) end
        end
    end
end
local efState = {}
local efWho = nil -- the character efState is about
local efPending = {} -- effects that just wore off with "offer a party message" on: { name, at }
local efPlaced, efDrag = false, false
if (info.RegisterPos ~= nil) then
    info.RegisterPos('effectpopup', function() return S.efPos and { S.efPos[1], S.efPos[2] } or { false } end, function(t)
        S.efPos = tonumber(t[1]) and { t[1], t[2] } or nil
        efPlaced = false
        Save()
    end)
end
local function SendEffectParty()
    local p = table.remove(efPending, 1)
    if (p == nil) then return false end
    if (p.test) then return true end
    C.Queue('/p ' .. p.name .. ' wore off.')
    return true
end
info.SendEffectParty = SendEffectParty
-- Small window with one Tell party button per effect that wore off (gone after EfStay() seconds or a click).
local function DrawEffectPending()
    local stay = EfStay()
    for i = #efPending, 1, -1 do if (stay > 0 and os.clock() - efPending[i].at > stay) then table.remove(efPending, i) end end
    if (#efPending == 0 or not C.InGame()) then return end
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoCollapse,
        ImGuiWindowFlags_NoFocusOnAppearing)
    -- Where it was last dragged to (S.efPos), else near the top left.
    local pos = S.efPos or { 400, 200 }
    imgui.SetNextWindowPos({ pos[1], pos[2] }, efPlaced and (ImGuiCond_FirstUseEver or 4) or (ImGuiCond_Always or 1))
    efPlaced = true
    flags = bit.bor(flags, C.Layer('efpend'))
    C.TextBegin('efpend')
    if (C.Begin('Effect wore off##imefpend', { true }, flags)) then
        if (imgui.IsMouseDown(0) and imgui.IsWindowHovered()) then efDrag = true end
        if (efDrag and not imgui.IsMouseDown(0)) then
            efDrag = false
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            if (okP) then
                if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
                if (wx ~= nil) then S.efPos = { math.floor(wx), math.floor(wy) }; Save() end
            end
        end
        local drop = nil
        -- The buttons line up in one column (user's ask): they start after the longest line.
        local textW = 0
        for _, p in ipairs(efPending) do textW = math.max(textW, C.TextW(p.name .. ' wore off.')) end
        local okX, x0 = pcall(imgui.GetCursorPosX)
        x0 = (okX and tonumber(x0)) or 8
        for i, p in ipairs(efPending) do
            imgui.Text(p.name .. ' wore off.')
            imgui.SameLine(x0 + textW + 12)
            if (p.test) then
                if (imgui.SmallButton('Tell party##efp' .. i)) then ctx.say('(Preview: this would say "' .. p.name .. ' wore off." in party chat.)'); drop = i end
            elseif (imgui.SmallButton('Tell party##efp' .. i)) then C.Queue('/p ' .. p.name .. ' wore off.'); drop = i end
            imgui.SameLine()
            if (imgui.SmallButton('x##efx' .. i)) then drop = i end
        end
        if (drop) then table.remove(efPending, drop) end
    end
    C.End()
    C.TextEnd()
end
-- "Also use as a timer" (ef.timer): on top of its effect reminder, the entry goes off every ef.tmEvery
-- minutes / seconds, or once per Vana'diel day at game hour ef.tmHour (ef.tmDay), whether the effect is
-- on or not. One made with "Add as a timer" has no effect ids, so it is only a timer. The countdown itself
-- is a timer in im_timers.lua (id 'ef:<tid>'), so it shows on the Timers tab and in the on-screen list.
local function EveryOf(ef) return math.max(ef.secs and 10 or 1, tonumber(ef.tmEvery) or (ef.secs and 1800 or 30)) end
local function TimerReminders()
    if (info.timers == nil or info.timers.Repeat == nil) then return end
    local keep = {}
    for _, ef in ipairs(S.effects) do
        if (ef.timer and ef.on) then
            if (ef.tid == nil) then S.efTid = (S.efTid or 0) + 1; ef.tid = S.efTid; Save() end
            local id = 'ef:' .. ef.tid
            keep[id] = true
            info.timers.Repeat(id, ef.name, EveryOf(ef) * (ef.secs and 1 or 60), ef.tmDay, ef.tmHour, ef.alert)
        end
    end
    info.timers.Keep('ef:', keep)
end
local function EffectTick(ef, st)
    if (not ef.on or #(ef.ids or {}) == 0) then return end
    local z = C.ZoneId()
    if (z ~= st.zone) then
        st.zone = z
        if (ef.zoneReset ~= false or st.since == nil) then st.since, st.lastTold = os.clock(), nil end
    end
    if (not ef.town and C.InTown(z)) then st.since, st.lastTold = os.clock(), nil; return end
    local have = C.Buffs()
    local activeId = nil
    for _, id in ipairs(ef.ids) do if (have[id]) then activeId = id; break end end
    local function Tell(msg) if (C.AlertChat(ef.alert)) then ctx.say(msg) end; pcall(C.Alert, ef.alert) end
    if (activeId == nil and st.wasOn and (ef.instant or ef.dropOnly)) then
        -- Tell right away when it drops (shadows stripped, etc.), not after the wait.
        Tell(ef.name .. ' just wore off.')
        st.since, st.lastTold = os.clock(), os.clock()
    end
    if (activeId == nil and st.wasOn and ef.party) then
        -- Just wore off: offer a one-click party message (never sent on its own).
        -- One line per effect: with a long time set, the same one wearing off again would pile up.
        for k = #efPending, 1, -1 do if (efPending[k].name == ef.name and not efPending[k].test) then table.remove(efPending, k) end end
        efPending[#efPending + 1] = { name = ef.name, at = os.clock() }
    end
    st.wasOn = (activeId ~= nil)
    if (activeId ~= nil) then
        st.since, st.lastTold = os.clock(), nil
        local before = (tonumber(ef.before) or 0) * (ef.secs and 1 or 60)
        if (before > 0 and C.BuffSeconds ~= nil) then
            local left = C.BuffSeconds(activeId)
            if (left ~= nil and left >= 0 and left <= before) then
                if (not st.warnedEnd) then
                    st.warnedEnd = true
                    Tell(string.format('%s wears off in %s.', ef.name, left >= 60 and (math.ceil(left / 60) .. ' min') or (math.floor(left) .. ' s')))
                end
            else st.warnedEnd = false end
        end
        return
    end
    st.warnedEnd = false
    -- "Only when it wears off": the moment it drops was told above; no "is not on" reminders.
    if (ef.dropOnly) then return end
    if (st.since == nil) then st.since = os.clock() end
    local unit = ef.secs and 1 or 60 -- times are in seconds or minutes, per entry
    local wait = (tonumber(ef.wait) or 1) * unit
    local again = (tonumber(ef.again) or 0) * unit
    if (st.lastTold == nil) then
        if (os.clock() - st.since >= wait) then st.lastTold = os.clock(); Tell(ef.name .. ' is not on.') end
    elseif (again > 0 and os.clock() - st.lastTold >= again) then
        st.lastTold = os.clock(); Tell(ef.name .. ' is still not on.')
    end
end
local efCheckAt = -10
local function EffectsTick()
    if (os.clock() - efCheckAt < 1) then return end
    pcall(MergeVariants)
    efCheckAt = os.clock()
    if (not C.InGame()) then
        -- Zoning: keep each effect's count ("Zoning starts the count again" decides in EffectTick), but
        -- don't take the buff list being empty for a moment as the effect wearing off.
        for _, st in pairs(efState) do st.wasOn, st.zone = false, nil end
        return
    end
    local who = C.PlayerName()
    if (who ~= efWho) then efState, efWho = {}, who end
    pcall(TimerReminders)
    for i, ef in ipairs(S.effects) do
        efState[i] = efState[i] or {}
        pcall(EffectTick, ef, efState[i])
    end
end
local EF = { add = { '' }, find = {} }

-- Which spells / effects count as a reminder being on (user's ask): the ones it has now, each with a
-- Remove button, and a box to add more. ef.pinned = picked by hand, so nothing changes them on its own.
local function DrawCounts(ef, i)
    imgui.Text('Spells and effects that count as ' .. ef.name .. ' being on:')
    C.Tip('The reminder is quiet while you have any one of these. For example, add Shell to a Protect reminder\nso that either one is enough. To be reminded about an effect on its own, add it as its own entry below.')
    imgui.Indent(12)
    local nameOf, drop = {}, nil
    for _, b in ipairs(BuffNames()) do nameOf[b[1]] = b[2] end
    -- Effects with the same name (the game has some twice) are one line.
    local lines, at = {}, {}
    for _, id in ipairs(ef.ids or {}) do
        local n = (id == C.BUFF_FOOD) and 'Food' or nameOf[id] or ('Effect ' .. id)
        if (at[n] == nil) then lines[#lines + 1] = { n = n, ids = {} }; at[n] = lines[#lines] end
        at[n].ids[id] = true
    end
    if (#lines == 0) then imgui.TextDisabled(ef.timer and 'None: it is only a timer.' or 'None, so this one never reminds you. Add one here.') end
    for k, l in ipairs(lines) do
        if (imgui.SmallButton('Remove##efrm' .. i .. '_' .. k)) then drop = l.ids end
        imgui.SameLine()
        imgui.TextUnformatted(l.n)
    end
    if (drop ~= nil) then
        local keep = {}
        for _, id in ipairs(ef.ids) do if (not drop[id]) then keep[#keep + 1] = id end end
        ef.ids, ef.pinned = keep, true
        Save()
    end
    local box = EF.find[ef] or { '' }
    EF.find[ef] = box
    imgui.SetNextItemWidth(info.Px(200))
    imgui.InputText('Add a spell or effect##effind' .. i, box, 48)
    C.Tip('Type part of a name (Haste, Protect III, Utsusemi, Ballad...) and click the one to add.')
    local function AddTo(name)
        local has = {}
        ef.ids = ef.ids or {}
        for _, id in ipairs(ef.ids) do has[id] = true end
        for _, id in ipairs(IdsFor(name)) do if (not has[id]) then ef.ids[#ef.ids + 1] = id end end
        ef.pinned = true
        box[1] = ''
        Save()
    end
    if (#(box[1] or '') >= 2) then
        local list = EffectsLike(box[1], 12)
        for k, n in ipairs(list) do
            if (k % 4 ~= 1) then imgui.SameLine() end
            if (imgui.SmallButton(n .. '##efpick' .. i .. '_' .. k)) then AddTo(n) end
        end
        if (#list == 0) then imgui.TextDisabled('No spell or effect by that name.') end
    end
    if (ef.pinned) then
        local usual = (ef.name == 'Food') and { C.BUFF_FOOD } or IdsFor(ef.name)
        if (#usual > 0) then
            if (imgui.SmallButton('Back to just ' .. ef.name .. '##efusual' .. i)) then ef.ids, ef.pinned = usual, nil; Save() end
        end
    end
    imgui.Unindent(12)
    imgui.Separator()
end

local function DrawEffects()
    imgui.TextWrapped('Reminds you when an effect isn\'t on: food, or anything an ability or spell puts on you (Protect, Haste, Berserk, Reraise...). Add one by name below.')
    if (imgui.SmallButton('Show the Tell party popup now##efprev')) then
        efPending[#efPending + 1] = { name = 'Protect', at = os.clock(), test = true }
        efPlaced = false
    end
    C.Tip('A preview of the popup that appears when an effect with "offer a Tell party button" wears off.\nDrag it where you want it; it opens there from then on. The preview\'s Tell party sends nothing.')
    imgui.SameLine()
    if (imgui.SmallButton('Put the popup back##efpos')) then S.efPos = nil; efPlaced = false; Save() end
    local st = C.NumSlider('seconds the popup stays (0 = until I click it)##efstay', EfStay(), 0, 120, 86400)
    if (st ~= nil) then S.efStay = st; Save() end
    C.Tip('How long each "wore off" line with its Tell party button stays on screen. Normally ' .. EF_STAY .. ' seconds.\nIts x closes it at any time.')
    local del = nil
    for i, ef in ipairs(S.effects) do
        local v = { ef.on ~= false }
        if (imgui.Checkbox('##efon' .. i, v)) then ef.on = v[1]; Save() end
        imgui.SameLine()
        local noIds = #(ef.ids or {}) == 0
        local open = imgui.TreeNode(ef.name .. (ef.timer and (noIds and ' (timer)' or ' (+ timer)') or (noIds and ' (no effects picked)' or '')) .. '###eftree' .. i)
        imgui.SameLine()
        if (imgui.SmallButton('Remove##efdel' .. i)) then del = i end
        if (open) then
            DrawCounts(ef, i)
            noIds = #(ef.ids or {}) == 0
            imgui.Text('Times in:')
            imgui.SameLine()
            if (imgui.RadioButton('minutes##efum' .. i, not ef.secs) and ef.secs) then
                ef.secs = nil
                ef.wait = math.floor((tonumber(ef.wait) or 0) / 60 + 0.5); ef.again = math.floor((tonumber(ef.again) or 0) / 60 + 0.5)
                ef.before = math.floor((tonumber(ef.before) or 0) / 60 + 0.5)
                if (ef.tmEvery) then ef.tmEvery = math.max(1, math.floor(ef.tmEvery / 60 + 0.5)) end
                Save()
            end
            imgui.SameLine()
            if (imgui.RadioButton('seconds##efus' .. i, ef.secs == true) and not ef.secs) then
                ef.secs = true
                ef.wait = (tonumber(ef.wait) or 0) * 60; ef.again = (tonumber(ef.again) or 0) * 60; ef.before = (tonumber(ef.before) or 0) * 60
                if (ef.tmEvery) then ef.tmEvery = ef.tmEvery * 60 end
                Save()
            end
            local un = ef.secs and 'seconds' or 'minutes'
            local mx, mxb = ef.secs and 600 or 30, ef.secs and 300 or 10
            local hi = ef.secs and 86400 or 1440 -- the most you can type
            -- The effect's own options (left out for a plain timer whose name isn't an effect).
            if (not noIds or not ef.timer or #IdsFor(ef.name) > 0) then
            local dro = { ef.dropOnly == true }
            if (imgui.Checkbox('Only tell me when it wears off##efdo' .. i, dro)) then ef.dropOnly = dro[1] or nil; Save() end
            C.Tip('Says "' .. ef.name .. ' just wore off." (and flashes / beeps if set) the moment it goes away, and nothing else:\nno "' .. ef.name .. ' is not on." reminders while it stays off.')
            if (not ef.dropOnly) then
                local w = C.NumSlider(un:gsub('^%l', string.upper) .. ' without it before the first reminder##efw' .. i, tonumber(ef.wait) or 1, 0, mx, hi)
                if (w ~= nil) then ef.wait = w; Save() end
                local ag = C.NumSlider('Remind again every (' .. un .. ', 0 = only once)##efa' .. i, tonumber(ef.again) or 0, 0, mx, hi)
                if (ag ~= nil) then ef.again = ag; Save() end
            end
            local bf = C.NumSlider('Warn before it wears off (' .. un .. ', 0 = off)##efb' .. i, tonumber(ef.before) or 0, 0, mxb, hi)
            if (bf ~= nil) then ef.before = bf; Save() end
            local zr = { ef.zoneReset ~= false }
            if (imgui.Checkbox('Zoning starts the count again##efz' .. i, zr)) then ef.zoneReset = zr[1]; Save() end
            local tw = { ef.town == true }
            if (imgui.Checkbox('Remind me in town too##eft' .. i, tw)) then ef.town = tw[1]; Save() end
            local ins = { ef.instant == true or ef.dropOnly == true }
            if (not ef.dropOnly and imgui.Checkbox('Tell me the moment it drops##efi' .. i, ins)) then ef.instant = ins[1] or nil; Save() end
            if (not ef.dropOnly) then C.Tip('Says "' .. ef.name .. ' just wore off." (and flashes / beeps if set) as soon as it goes away,\ne.g. when all your shadows are taken at once, instead of waiting for the first reminder.') end
            local pt = { ef.party == true }
            if (imgui.Checkbox('When it wears off, offer a "Tell party" button##efp' .. i, pt)) then ef.party = pt[1] or nil; Save() end
            C.Tip('A small window pops up with a Tell party button ("' .. ef.name .. ' wore off.").\nNothing is said unless you click it (or press a Bindings shortcut set to "Send the wore-off party message").')
            imgui.TextDisabled('How it tells you:')
            if (C.AlertSettings(ef.alert, 'ef' .. i, true)) then Save() end
            imgui.Separator()
            end
            local tm = { ef.timer == true }
            if (imgui.Checkbox('Also use as a timer##eftm' .. i, tm)) then ef.timer = tm[1] or nil; Save() end
            C.Tip('On top of the options above, it also goes off again and again on a set time, whether the effect is on or not.\nThe countdown shows on the Timers tab and in the on-screen timers.')
            if (ef.timer) then
                imgui.Indent(24)
                if (imgui.RadioButton('Every so often##eftme' .. i, not ef.tmDay)) then ef.tmDay = nil; Save() end
                imgui.SameLine()
                if (imgui.RadioButton('Once every Vana\'diel day##eftmd' .. i, ef.tmDay == true)) then ef.tmDay = true; Save() end
                C.Tip('Once per game day (every 57 min 36 s of real time), at the game hour you pick.')
                if (ef.tmDay) then
                    local hr = C.NumSlider('game hour (0-23, 0 = when the day changes)##eftmh' .. i, tonumber(ef.tmHour) or 0, 0, 23, 23)
                    if (hr ~= nil) then ef.tmHour = hr; Save() end
                else
                    local ev = C.NumSlider(un .. ' between reminders##eftmn' .. i, EveryOf(ef), ef.secs and 10 or 1, ef.secs and 600 or 120, hi)
                    if (ev ~= nil) then ef.tmEvery = ev; Save() end
                end
                local left = ef.on and ef.tid and info.timers ~= nil and info.timers.Left('ef:' .. ef.tid) or nil
                if (left) then imgui.TextDisabled('Next in ' .. C.FmtDuration(left) .. '.') end
                -- The timer has its own options, separate from the effect reminder's (same as its Options button on the Timers tab).
                if (ef.tid and info.timers ~= nil) then
                    imgui.TextDisabled('How the timer tells you:')
                    info.timers.DrawOptions('ef:' .. ef.tid)
                end
                imgui.Unindent(24)
            end
            imgui.TreePop()
        end
    end
    if (del and S.effects[del].tid and info.timers ~= nil) then info.timers.ForgetOptions('ef:' .. S.effects[del].tid) end
    if (del) then table.remove(S.effects, del); table.remove(efState, del); Save() end
    imgui.SetNextItemWidth(info.Px(200))
    imgui.InputText('##efadd', EF.add, 48)
    imgui.SameLine()
    local function Add(name, asTimer)
        local ids = IdsFor(name)
        if (#ids == 0 and not asTimer) then -- a spell's name: use the effect it gives
            local like = EffectsLike(name, 1)[1]
            if (like ~= nil) then ids = IdsFor(like) end
        end
        local nm = name
        for _, b in ipairs(BuffNames()) do if (b[1] == ids[1]) then nm = BaseName(b[2]) end end
        if (asTimer) then ids = {} end -- only a timer; an effect can still be ticked for it later
        S.effects[#S.effects + 1] = { name = nm, ids = ids, on = true, wait = 1, again = 0, before = 0, zoneReset = true, town = false,
            alert = C.AlertDefaults(nil), timer = asTimer or nil, pinned = asTimer or nil }
        EF.add[1] = ''
        Save()
    end
    if (imgui.Button('Add effect##efaddbtn')) then
        local n = (EF.add[1] or ''):gsub('^%s+', ''):gsub('%s+$', '')
        if (n ~= '') then Add(n) end
    end
    imgui.SameLine()
    if (imgui.Button('Add as a timer##efaddtm')) then
        local n = (EF.add[1] or ''):gsub('^%s+', ''):gsub('%s+$', '')
        if (n ~= '') then Add(n, true) end
    end
    C.Tip('Any name you like (it doesn\'t have to be an effect). Open it in the list to set how often it goes off.')
    -- Suggestions from the game's effect names while typing.
    local q = (EF.add[1] or ''):lower()
    if (#q >= 2) then
        local shown = 0
        for k, bn in ipairs(EffectsLike(q, 12)) do
            if (imgui.SmallButton(bn .. '##efsug' .. k)) then Add(bn) end
            shown = shown + 1
            if (shown % 4 ~= 0) then imgui.SameLine() end
        end
        if (shown % 4 ~= 0) then imgui.NewLine() end
        if (shown == 0) then imgui.TextDisabled('No effect by that name.') end
    end
end

-- The level-up Ding! button's option, drawn on Settings > Exp.
info.ResetDing = function() S.dingOff, S.dingPos, S.dingStay = nil, nil, nil; dingPlaced = false; Save() end
info.DrawDingOption = function()
    local dv = { not S.dingOff }
    if (imgui.Checkbox('When I level up, show a "Ding!" button##dingon', dv)) then S.dingOff = (not dv[1]) or nil; Save() end
    C.Tip('Clicking it says "Ding!" with your job and level in linkshell and linkshell 2.\nIt is always your true level, even while level synced.\nNothing is said unless you click it. Drag the button to move it.')
    imgui.SameLine()
    if (imgui.SmallButton('Test##dingtest')) then info.dingTest() end
    if (S.dingOff) then return end
    local st = C.NumSlider('seconds it stays (0 = until I click it)##dingstay', DingStay(), 0, 120, 86400)
    if (st ~= nil) then S.dingStay = st; Save() end
    C.Tip('How long the Ding! button stays on screen. Normally ' .. DING_STAY .. ' seconds. Its x closes it at any time.')
end

-- ----- outpost warp helper -----
-- Talking to an outpost teleporter (Jeanvirgaud in Northern San d'Oria, Conrad in Metalworks,
-- Rottata in Port Windurst, and on HorizonXI Twinkstix / Burnstix / Sprinkstix in Lower / Port /
-- Upper Jeuno, which have their own prices and levels) opens a small window: each region, its zone, level, who controls it,
-- whether you have the warp, and what it costs you in gil and conquest points.
if (S.outpost == nil) then S.outpost = true end
local TELEPORTERS = { ['jeanvirgaud'] = 'home', ['conrad'] = 'home', ['rottata'] = 'home',
    ['twinkstix'] = 'jeuno', ['burnstix'] = 'jeuno', ['sprinkstix'] = 'jeuno' }
local op = { open = false, at = 0, jeuno = false }
if (info.RegisterPos ~= nil) then
    info.RegisterPos('outpost', function() return S.outpostPos and { S.outpostPos[1], S.outpostPos[2] } or { false } end, function(t)
        S.outpostPos = tonumber(t[1]) and { t[1], t[2] } or nil
        op.placed = false
        Save()
    end)
end
local function OutpostNpc(index)
    if (index == nil or index == 0) then return false end
    local ok, n = pcall(function() return C.Mem():GetEntity():GetName(index) end)
    if (not ok or type(n) ~= 'string') then return nil end
    return TELEPORTERS[n:lower()]
end
-- Following the teleporter's own menu cursor. The game doesn't tell anyone where the cursor is, so
-- it is counted from your presses: Up / Down (arrow keys, numpad 8 / 2, D-pad) move it, Enter /
-- numpad Enter / A picks the line. The menu (as the user read it off Conrad): 3 regions a page, then
-- "Next Page", in this order; the last page ends with "Go Back" (back to page 1). Regions you don't
-- have the warp for, or are too high level for, are left out and the rest move up. Vollbow is last
-- (user confirmed). Up / Down stop at the first and last line. B / Esc closes; after a region is picked
-- the Yes / No question's A / Enter (either answer) or B / Esc closes this window too.
-- That guess is only the fallback now. The server makes these menus itself and sends each page as a
-- "GM prompt" chat packet (0x017 kind 12, sender _CUSTOM_MENU: "title""option""option"...), and the
-- game answers with a tell to _CUSTOM_MENU holding the option picked. LiveMenu / LiveAnswer below use
-- those, so the pages are the NPC's real ones and every answer puts the highlight back in step. Only
-- Up / Down inside a page is counted. (Format from LandSandBoat, which HorizonXI is built on.)
local MENU_ORDER = { 'ronfaure', 'norvallen', 'kuzotz', 'litelor', 'qufim', 'valdeaunia', 'fauregandi', 'aragoneu',
    'zulkheim', 'kolshushu', 'sarutabaruta', 'derfland', 'gustaberg', 'tavnazian', 'elshimolow', 'elshimoup',
    'vollbow' }
local MENU_POS = {}
for i, k in ipairs(MENU_ORDER) do MENU_POS[k] = i end
-- Region keys by display name (rows carry names; OutpostRows sorts by name).
-- The menu leaves out regions you don't have the warp for and ones your level is too low for.
local function MyLevel()
    local ok, lv = pcall(function() return C.Mem():GetPlayer():GetMainJobLevel() end)
    return (ok and tonumber(lv)) or nil
end
local function MenuPages(rows)
    local have = {}
    local lv = MyLevel()
    local function LevelOk(r) return lv == nil or (tonumber(r.level) or 0) <= lv end
    for _, r in ipairs(rows) do if (r.have and LevelOk(r)) then have[r.key] = true end end
    if (next(have) == nil) then for _, r in ipairs(rows) do if (LevelOk(r)) then have[r.key] = true end end end -- nothing marked: assume all
    local list = {}
    for _, k in ipairs(MENU_ORDER) do if (have[k]) then list[#list + 1] = k end end
    local pages = {}
    for i = 1, #list, 3 do
        local pg = {}
        for j = i, math.min(i + 2, #list) do pg[#pg + 1] = list[j] end
        pages[#pages + 1] = pg
    end
    if (#pages == 0) then pages[1] = {} end
    for i, pg in ipairs(pages) do pg[#pg + 1] = (i < #pages) and '#next' or '#back' end
    return pages
end
op.page, op.line = 1, 1
-- What the last teleporter visit sent and what was made of it, for finding out why the highlight is
-- off: config\addons\infomanager\outpost_log.txt, started over at each visit.
local function OpLog(msg, fresh)
    pcall(function()
        local f = io.open(ctx.dir .. '\\outpost_log.txt', fresh and 'w' or 'a')
        if (f == nil) then return end
        f:write(os.date('%H:%M:%S ') .. msg .. '\n')
        f:close()
    end)
end
local function Letters(t) return (tostring(t or ''):lower():gsub('[^%a]', '')) end
-- A menu line's text -> region key, '#next', '#back', or '?' for anything else.
local function OptionKey(text)
    local t = Letters(text)
    if (t == '') then return '?' end
    for _, by in ipairs({ 'region', 'zone' }) do
        local hit = nil
        for _, r in ipairs(info.OutpostRows(op.jeuno)) do
            local n = Letters(r[by])
            if (t:find(n, 1, true) or (#t >= 5 and n:find(t, 1, true))) then
                if (hit ~= nil) then hit = nil; break end -- fits two: can't tell
                hit = r.key
            end
        end
        if (hit ~= nil) then return hit end
    end
    if (t:find('^next')) then return '#next' end
    if (t:find('back', 1, true) or t:find('^prev')) then return '#back' end
    return '?'
end
local function MenuCur()
    if (op.live ~= nil) then return op.live[op.line] end
    local pages = op.pages
    if (pages == nil) then return nil end
    local pg = pages[op.page] or pages[1]
    return pg and pg[op.line] or nil
end
local function MenuMove(what)
    if (not op.open or op.manual) then return end
    -- B / Esc closes the teleporter menu (or its Yes / No question). After a region is picked, the
    -- Yes / No question comes up: A / Enter on either answer (or B / Esc) ends it, so close then.
    if (what == 'cancel') then op.open = false; return end
    if (op.live ~= nil) then
        -- The real page is known: only Up / Down is counted. What gets picked comes from the game's
        -- answer, so a press the game didn't take (too early, still loading) changes nothing.
        if (op.confirm) then
            if (what == 'ok' and not op.answers) then op.open = false end
        elseif (op.chosen == nil and op.turn == nil and S.outpostFollow ~= false) then
            if (what == 'up') then op.line = math.max(1, op.line - 1)
            elseif (what == 'down') then op.line = math.min(#op.live, op.line + 1) end
        end
        return
    end
    if (op.chosen) then
        if (what == 'ok') then op.open = false end
        return
    end
    if (op.pages == nil or S.outpostFollow == false) then return end
    local pg = op.pages[op.page] or op.pages[1]
    -- Like the game's cursor: it stops at the first and last option of the page (no wrapping).
    -- Each page has its regions (3, fewer on a short last page) plus Next Page / Go Back.
    if (what == 'up') then op.line = math.max(1, op.line - 1)
    elseif (what == 'down') then op.line = math.min(#pg, op.line + 1)
    elseif (what == 'ok') then
        local cur = pg[op.line]
        -- Like the game: the cursor starts on the top line of the new page.
        if (cur == '#next') then
            op.page = math.min(op.page + 1, #op.pages)
            op.line = 1
        elseif (cur == '#back') then op.page = 1; op.line = 1
        elseif (cur ~= nil) then op.chosen = cur end
    end
end
info.OutpostMenuMove = MenuMove

-- Drawn to look like the game's own menus (dark blue glass, light frame, white text), with no title
-- bar, next to the teleporter's menu. You still pick the warp in the game's menu; this only shows
-- what each choice is. Drag it once to where you like it and it stays there (S.outpostPos).
local function DrawOutpost()
    if (not op.open) then return end
    if (os.clock() - op.at > 180 or not C.InGame()) then op.open = false; return end
    if (info.OutpostRows == nil) then return end
    local io = imgui.GetIO()
    local okD, dw, dh = pcall(function() local d = io.DisplaySize; return d.x or d[1], d.y or d[2] end)
    if (not okD or dw == nil) then dw, dh = 1920, 1080 end
    local pos = S.outpostPos
    if (pos ~= nil) then imgui.SetNextWindowPos({ pos[1], pos[2] }, op.placed and (ImGuiCond_FirstUseEver or 4) or (ImGuiCond_Always or 1))
    else imgui.SetNextWindowPos({ dw * 0.5 + 170, dh * 0.5 }, op.placed and (ImGuiCond_FirstUseEver or 4) or (ImGuiCond_Always or 1), { 0, 0.5 }) end
    op.placed = true
    local GOLD = { 0.93, 0.85, 0.62, 1 }
    local GREY = { 0.62, 0.64, 0.72, 1 }
    imgui.PushStyleColor(ImGuiCol_WindowBg, { 0.03, 0.06, 0.20, 0.86 })
    imgui.PushStyleColor(ImGuiCol_Border, { 0.80, 0.82, 0.92, 0.85 })
    imgui.PushStyleColor(ImGuiCol_Text, { 1, 1, 1, 1 })
    imgui.PushStyleColor(ImGuiCol_TableRowBg, { 0, 0, 0, 0 })
    imgui.PushStyleColor(ImGuiCol_TableRowBgAlt, { 1, 1, 1, 0.04 })
    imgui.PushStyleColor(ImGuiCol_TableBorderLight, { 1, 1, 1, 0.08 })
    imgui.PushStyleColor(ImGuiCol_Button, { 0.15, 0.20, 0.42, 0.9 })
    imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.25, 0.32, 0.60, 0.9 })
    imgui.PushStyleColor(ImGuiCol_ButtonActive, { 0.30, 0.40, 0.70, 0.9 })
    imgui.PushStyleVar(ImGuiStyleVar_WindowRounding, 7)
    imgui.PushStyleVar(ImGuiStyleVar_WindowBorderSize, 2)
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 10, 8 })
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoCollapse,
        ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoFocusOnAppearing)
    flags = bit.bor(flags, C.Layer('outpost'))
    C.TextBegin('outpost')
    if (imgui.Begin('Outpost warps##imoutpost', { true }, flags)) then
        imgui.PushStyleColor(ImGuiCol_Text, GOLD)
        imgui.Text(op.jeuno and 'Outpost Teleport (Jeuno)' or 'Outpost Teleport')
        imgui.PopStyleColor(1)
        imgui.SameLine()
        if (imgui.SmallButton(op.jeuno and 'Switch to nation prices##opsw' or 'Switch to Jeuno prices##opsw')) then op.jeuno = not op.jeuno; op.pages = nil end
        imgui.SameLine()
        if (imgui.SmallButton('x##opx')) then op.open = false; op.at = -1000 end -- closed by hand: stays closed
        if (S.outpostFollow ~= false and not op.manual and op.pages ~= nil) then
            local c = MenuCur()
            local where = 'Page ' .. op.page .. (op.live == nil and (' of ' .. #op.pages) or '')
            if (op.chosen) then where = where .. ' - picked'
            elseif (c == '#next') then where = where .. ' - on Next Page'
            elseif (c == '#back') then where = where .. ' - on Go Back' end
            imgui.TextColored(GREY, where)
        end
        if (imgui.BeginTable('##optbl', 5, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_BordersInnerH))) then
            local rows = info.OutpostRows(op.jeuno)
            local rw = 0 -- room for the longest region with the "> " mark
            for _, r in ipairs(rows) do rw = math.max(rw, C.TextW('> ' .. r.region)) end
            imgui.TableSetupColumn('Region', ImGuiTableColumnFlags_WidthFixed or 16, rw); imgui.TableSetupColumn('Zone'); imgui.TableSetupColumn('Lv')
            imgui.TableSetupColumn('Gil'); imgui.TableSetupColumn('CP')
            imgui.PushStyleColor(ImGuiCol_Text, GOLD)
            local st = info.SortHeader('optbl', { 'Region', 'Zone', 'Lv', 'Gil', 'CP' })
            imgui.PopStyleColor(1)
            table.sort(rows, function(x, y)
                if (x.have ~= y.have) then return x.have end
                return (MENU_POS[x.key] or 99) < (MENU_POS[y.key] or 99)
            end)
            if (op.pages == nil) then op.pages = MenuPages(rows) end
            info.SortRows(rows, st, { function(r) return r.region end, function(r) return r.zone end, function(r) return tonumber(r.level) or r.level end,
                function(r) return tonumber(r.known and r.gil or r.own) end, function(r) return r.known and tonumber(r.cp) or nil end })
            local follow = (S.outpostFollow ~= false and not op.manual)
            local cur = follow and (op.chosen or MenuCur()) or nil
            for _, r in ipairs(rows) do
                imgui.TableNextRow()
                local hl = (cur == r.key)
                if (hl) then pcall(function() imgui.TableSetBgColor(ImGuiTableBgTarget_RowBg1 or 2, imgui.GetColorU32({ 0.85, 0.72, 0.30, 0.45 })) end) end
                imgui.TableNextColumn()
                local label = (hl and '> ' or '') .. r.region
                if (hl) then imgui.TextColored(GOLD, label)
                elseif (r.have) then imgui.Text(label) else imgui.TextColored(GREY, label) end
                if (follow and imgui.IsItemClicked()) then
                    -- Put the highlight back in step: jump to this region's place in the menu.
                    if (op.live ~= nil) then
                        for li, k in ipairs(op.live) do if (k == r.key and not op.confirm) then op.line, op.chosen = li, nil end end
                    else for pi, pg in ipairs(op.pages) do
                        for li, k in ipairs(pg) do if (k == r.key) then op.page, op.line, op.chosen = pi, li, nil end end
                    end end
                end
                if (imgui.IsItemHovered()) then
                    imgui.SetTooltip(r.region .. ': held by ' .. r.owner .. (r.mine and ' (your nation)' or '') ..
                        (r.have and '' or '\nNot marked as unlocked on the Warps tab.'))
                end
                imgui.TableNextColumn(); if (r.have) then imgui.Text(r.zone) else imgui.TextColored(GREY, r.zone) end
                imgui.TableNextColumn(); imgui.Text(r.level)
                imgui.TableNextColumn()
                if (r.known) then
                    if (r.mine) then imgui.TextColored({ 0.55, 0.95, 0.55, 1 }, tostring(r.gil)) else imgui.Text(tostring(r.gil)) end
                else imgui.Text(r.own .. '/' .. r.other) end
                imgui.TableNextColumn(); imgui.Text(r.known and tostring(r.cp) or '?')
            end
            imgui.EndTable()
        end
        imgui.TextColored(GREY, 'Green = your nation holds it (lower price). Grey = no warp yet.')
        if (S.outpostFollow ~= false and not op.manual) then
            imgui.TextColored(GREY, 'The highlight follows your arrow keys / D-pad. If it slips, click the row you\'re on.')
        end
        -- Remember where it was dragged to.
        if (imgui.IsMouseDown(0) and imgui.IsWindowHovered()) then op.drag = true end
        if (op.drag and not imgui.IsMouseDown(0)) then
            op.drag = false
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            if (okP) then
                if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
                if (wx ~= nil) then S.outpostPos = { math.floor(wx), math.floor(wy) }; Save() end
            end
        end
    end
    imgui.End()
    C.TextEnd()
    imgui.PopStyleVar(3)
    imgui.PopStyleColor(9)
end
-- Opening: the outgoing "talk" action (0x01A, category 0) names the NPC you clicked; the incoming
-- event packets (0x034 / 0x032) and your current target are checked too, in case one is missed.
-- Closing: when your character leaves the event state (status 4) after being in it, when you zone,
-- or after 3 minutes. (0x052 isn't used: the server sends it at the start of some menus too.)
local function OpenFor(kind, idx)
    if (kind == nil) then return end
    op.npc = idx
    if (op.open and not op.manual and os.clock() - op.at < 2) then return end
    op.open, op.at, op.jeuno, op.placed, op.manual, op.inEvent = true, os.clock(), (kind == 'jeuno'), false, false, false
    op.pages, op.page, op.line, op.chosen = nil, 1, 1, nil
    op.live, op.confirm, op.answers, op.turn = nil, false, false, nil
    OpLog('opened (' .. kind .. ')', true)
end
local function TargetKind()
    local ok, idx = pcall(function() return C.Mem():GetTarget():GetTargetIndex(0) end)
    if (ok) then return OutpostNpc(idx) end
    return nil
end
local CUSTOM_MENU = '_CUSTOM_MENU'
local function PacketStr(data, off, len)
    return (data:sub(off + 1, len and (off + len) or -1):match('^[^%z]*')) or ''
end
-- A menu from the server while at a teleporter: a page of regions, or the question after a pick.
local function LiveMenu(data)
    if (data:byte(0x04 + 1) ~= 12 or PacketStr(data, 0x08, 15) ~= CUSTOM_MENU) then return end
    local mes = PacketStr(data, 0x17)
    local texts, keys, regions, paging = {}, {}, 0, false
    for q in mes:gmatch('"([^"]*)"') do texts[#texts + 1] = q end
    table.remove(texts, 1) -- the title
    if (#texts == 0) then return end
    for i, q in ipairs(texts) do
        keys[i] = OptionKey(q)
        if (keys[i] == '#next' or keys[i] == '#back') then paging = true elseif (keys[i] ~= '?') then regions = regions + 1 end
    end
    if (not op.open) then
        -- "No" can bring the list back after this window closed.
        if (regions == 0 or os.clock() - op.at > 180 or op.manual) then return end
        op.open, op.live, op.turn = true, nil, nil
    end
    OpLog('menu ' .. mes .. ' = ' .. table.concat(keys, ', '))
    if (regions == 0 and not paging and op.live ~= nil) then -- the Yes / No question
        local c = op.chosen or MenuCur()
        if (c ~= nil and c:find('^%a')) then op.chosen, op.confirm = c, true; return end
    end
    -- Every page starts with the game's cursor on the top line. (It was put on the bottom line after
    -- Next Page once; the user saw Down then not followed until an Up, so that was wrong.)
    local was = op.turn or ((op.live ~= nil and not op.confirm) and MenuCur() or nil)
    op.page = (was == '#next') and op.page + 1 or 1
    op.line = 1
    op.live, op.texts, op.chosen, op.confirm, op.turn = keys, texts, nil, false, nil
end
-- The game's answer to that menu: "GMTELL(...): Question(...): Result (<option>)".
local function LiveAnswer(data)
    if (PacketStr(data, 0x06, 15) ~= CUSTOM_MENU or not op.open or op.live == nil) then return end
    local mes = PacketStr(data, 0x15)
    local got = mes:match('Result%s*%((.*)%)')
    OpLog('answer ' .. mes .. ' (highlight was on ' .. tostring(op.chosen or MenuCur()) .. ')')
    if (got == nil) then return end
    op.answers = true
    if (op.confirm or got:find('^Cancel')) then op.open = false; return end
    for i, q in ipairs(op.texts) do
        if (q == got) then
            op.line = i
            if (op.live[i]:find('^%a')) then op.chosen = op.live[i]
            elseif (op.live[i] ~= '?') then op.turn = op.live[i] end -- the next page is on its way
            return
        end
    end
end
function M.packet_out(e)
    if (not S.outpost) then return end
    if (e.id == 0x0B6) then pcall(LiveAnswer, e.data_modified or e.data); return end
    if (e.id ~= 0x01A) then return end
    local data = e.data_modified or e.data
    local cat = (data:byte(0x0A + 1) or 255) + (data:byte(0x0A + 2) or 0) * 256
    if (cat ~= 0) then return end
    local idx = (data:byte(0x08 + 1) or 0) + (data:byte(0x08 + 2) or 0) * 256
    local k = OutpostNpc(idx)
    if (k ~= nil) then OpenFor(k, idx) else OpenFor(TargetKind(), nil) end
end
-- ----- last food eaten (shown under the job line on every tab) -----
-- Using an item (action category 5 by you) and then the Food effect starting within 10 s = food.
local foodLog = nil
local function FoodLog()
    if (foodLog == nil) then foodLog = C.Load('last_food.lua') or {} end
    return foodLog
end
-- The Food effect starting (or starting over) and an item you used within 10 s of it, in either
-- order (the server can send the effect before or after the item use), = that item was food.
local foodUse = nil      -- { id, t } last item you used
local foodStart = -100   -- os.clock() when the Food effect last started
-- What was seen last: on = nil until known (just loaded, or another character), ends = os.time() when
-- the effect runs out (nil if it can't be read).
local foodPrev = { on = nil, ends = nil, who = nil }
local foodIn = nil -- os.clock() when you came into the game or the zone
local function FoodSave(id)
    local nm = C.Mem():GetParty():GetMemberName(0)
    local item = C.ItemName(id)
    if (nm == nil or nm == '' or item == nil or item == '') then return end
    FoodLog()[nm] = { item = item, time = os.time() }
    C.Save('last_food.lua', foodLog) -- kept in config\addons\infomanager, so it survives reloads and restarts
end
local function FoodPacket(e)
    if (e.id ~= 0x028) then return end
    local data = e.data_modified or e.data
    local a = C.ParseAction(data)
    if (a.cat ~= 5) then return end
    local me = C.Mem():GetParty():GetMemberServerId(0)
    if (a.actor ~= me or (a.param or 0) <= 0) then return end
    foodUse = { id = a.param, t = os.clock() }
    if (os.clock() - foodStart <= 10) then FoodSave(a.param); foodUse = nil end
end
local function FoodTick()
    if (not C.InGame()) then foodIn = nil; return end
    foodIn = foodIn or os.clock()
    local who = C.PlayerName()
    if (who ~= foodPrev.who) then foodPrev = { who = who } end
    local on = C.Buffs()[C.BUFF_FOOD] == true
    -- The buff list is empty for a moment after zoning: that isn't the food running out.
    if (not on and os.clock() - foodIn < 10) then return end
    local left = (on and C.BuffSeconds ~= nil) and C.BuffSeconds(C.BUFF_FOOD) or nil
    local ends = (left ~= nil and left >= 0) and (os.time() + left) or nil
    -- Started: it was off before, or it now ends later than it did (food eaten over food). Food that
    -- was already on when the addon loaded, or before a zone line, doesn't count.
    local started = on and (foodPrev.on == false or (foodPrev.on == true and ends ~= nil and foodPrev.ends ~= nil and ends > foodPrev.ends + 30))
    foodPrev.on, foodPrev.ends = on, ends or (on and foodPrev.ends or nil)
    if (not started) then return end
    foodStart = os.clock()
    if (foodUse ~= nil and os.clock() - foodUse.t <= 10) then FoodSave(foodUse.id); foodUse = nil end
end
function info.DrawLastFood(name)
    local f = name and FoodLog()[name]
    if (f == nil) then return end
    imgui.TextDisabled('Last food: ' .. tostring(f.item) .. '  (' .. os.date('%b %d %I:%M %p', f.time or 0):gsub(' 0', ' ') .. ')')
end

function M.packet_in(e)
    if (info.SleepPacket ~= nil) then pcall(info.SleepPacket, e) end
    pcall(FoodPacket, e)
    if (not S.outpost) then return end
    local data = e.data_modified or e.data
    if (e.id == 0x034 or e.id == 0x032) then
        local lo, hi
        if (e.id == 0x034) then lo, hi = data:byte(0x28 + 1), data:byte(0x28 + 2) else lo, hi = data:byte(0x08 + 1), data:byte(0x08 + 2) end
        local idx = (lo or 0) + (hi or 0) * 256
        local kind = OutpostNpc(idx)
        if (kind == nil) then kind, idx = TargetKind(), nil end
        if (kind ~= nil and not (op.open and not op.manual)) then OpenFor(kind, idx) end
    elseif (e.id == 0x017) then
        pcall(LiveMenu, data)
    elseif (e.id == 0x00A) then
        op.open, op.at = false, -1000 -- zoned
    end
end
local function OutpostTick()
    if (not op.open or op.manual) then return end
    local ok, st = pcall(function()
        local idx = C.Mem():GetParty():GetMemberTargetIndex(0)
        return C.Mem():GetEntity():GetStatus(idx)
    end)
    if (not ok or st == nil) then return end
    if (st == 4) then op.inEvent = true
    elseif (op.inEvent and op.live == nil) then op.open = false end -- the menu closed
    -- Walked away from the teleporter (covers a game where the event state isn't seen).
    if (op.npc ~= nil and op.npc > 0) then
        local okD, d2 = pcall(function() return C.Mem():GetEntity():GetDistance(op.npc) end)
        if (okD and type(d2) == 'number' and d2 > 100) then op.open = false end -- squared yalms: 10 yalms
    end
end

-- ----- asleep monsters (for the aggro tint) -----
-- A monster put to sleep (Sleep, Sleep II, Sleepga, Lullaby, Repose...: status 2 or 19) shows up in
-- the action packet as "<target> is asleep" / "receives the effect of". It wakes when it takes
-- damage, when "<target> is no longer asleep" comes, or at the longest sleep time (90 s) at most.
local asleep = {}
local SLEEP_MSG = { [236] = true, [237] = true, [268] = true, [271] = true }
local DMG_MSG = { [1] = true, [2] = true, [67] = true, [77] = true, [110] = true, [157] = true, [185] = true,
    [196] = true, [197] = true, [252] = true, [264] = true, [265] = true, [274] = true, [317] = true, [352] = true,
    [353] = true, [576] = true, [577] = true }
function info.MobAsleep(id)
    local t = id and asleep[id]
    if (t == nil) then return false end
    if (os.clock() > t) then asleep[id] = nil; return false end
    return true
end
local function SleepPacket(e)
    local data = e.data_modified or e.data
    if (e.id == 0x028) then
        local a = C.ParseAction(data)
        for _, t in ipairs(a.targets) do
            for _, r in ipairs(t.acts) do
                if (SLEEP_MSG[r.msg] and (r.value == 2 or r.value == 19)) then asleep[t.id] = os.clock() + 90
                elseif (DMG_MSG[r.msg] and (r.value or 0) > 0) then asleep[t.id] = nil end
                if (r.addMsg ~= nil and DMG_MSG[r.addMsg] and (r.addValue or 0) > 0) then asleep[t.id] = nil end
            end
        end
    elseif (e.id == 0x029) then
        local msg = C.U16(data, 0x18)
        local p1 = C.U32(data, 0x0C)
        if ((msg == 204 or msg == 206) and (p1 == 2 or p1 == 19)) then
            asleep[C.U32(data, 0x04)] = nil
            asleep[C.U32(data, 0x08)] = nil
        end
    elseif (e.id == 0x00A) then
        asleep = {}
    end
end
info.SleepPacket = SleepPacket

-- ----- every frame -----
local cursorSet = false
-- The pointer imgui draws only moves when the game draws a frame, so it trails behind the mouse. The
-- Windows pointer doesn't, so that one is used over addon windows whenever it is really showing there.
-- The drawn one is the fallback: when the Windows pointer is hidden, or something keeps taking it away.
local wp = { misses = 0, failed = 0, drawn = false, over = false }
local function WinPointerInit()
    wp.tried = true
    pcall(ffi.cdef, [[
        typedef struct { uint32_t cbSize; uint32_t flags; void* hCursor; int32_t x; int32_t y; } IMWP_CURSORINFO;
        int __stdcall GetCursorInfo(IMWP_CURSORINFO* pci);
        void* __stdcall LoadCursorA(void* hInstance, const char* name);
        void* __stdcall SetCursor(void* hCursor);
    ]])
    pcall(function()
        local lib = ffi.load('user32')
        local ci = ffi.new('IMWP_CURSORINFO')
        ci.cbSize = ffi.sizeof('IMWP_CURSORINFO')
        local shapes = {}
        -- Arrow, text, the resize arrows, no entry and hand: the ones imgui switches between.
        for _, id in ipairs({ 32512, 32513, 32642, 32643, 32644, 32645, 32646, 32648, 32649 }) do
            local h = lib.LoadCursorA(nil, ffi.cast('const char*', id))
            if (h ~= nil) then shapes[tostring(h)] = true end
        end
        local arrow = lib.LoadCursorA(nil, ffi.cast('const char*', 32512))
        if (arrow == nil or lib.GetCursorInfo(ci) == 0) then return end
        wp.lib, wp.ci, wp.shapes, wp.arrow = lib, ci, shapes, arrow
    end)
end
-- Called each frame while the mouse is over an addon window: true = the pointer has to be drawn.
local function NeedDrawn()
    if (S.cursorDraw) then return true end
    if (not wp.tried) then WinPointerInit() end
    if (wp.lib == nil or wp.failed >= 3) then return true end -- not available, or it failed on 3 visits
    if (not wp.over) then wp.over, wp.misses, wp.drawn = true, 0, false end
    if (wp.drawn) then return true end -- already failed since the mouse came over the windows
    local ok, showing, shape = pcall(function()
        if (wp.lib.GetCursorInfo(wp.ci) == 0) then return false, false end
        return wp.ci.flags == 1, wp.shapes[tostring(wp.ci.hCursor)] == true
    end)
    if (ok and showing and shape) then wp.misses = math.max(wp.misses - 1, 0); return false end
    wp.misses = wp.misses + 3 -- one good frame takes 1 off, so a flickering pointer fails too
    if (not ok or wp.misses > 9) then
        wp.drawn, wp.failed = true, wp.failed + 1
        return true
    end
    pcall(wp.lib.SetCursor, wp.arrow)
    return false
end
function M.present()
    pcall(DrawQuit)
    pcall(FoodTick)
    pcall(EffectsTick)
    pcall(DrawEffectPending)
    pcall(DrawDing)
    pcall(OutpostTick)
    pcall(DrawOutpost)
    local io = imgui.GetIO()
    local want = false
    if (S.cursor) then
        local ok, cap = pcall(function() return io.WantCaptureMouse end)
        want = (ok and cap == true)
        if (want and not cursorSet) then
            -- Another addon (xmacro) is already drawing the pointer: leave it, or there would be two.
            local ok2, on = pcall(function() return io.MouseDrawCursor end)
            if (ok2 and on == true) then return end
        end
        if (want) then want = NeedDrawn() else wp.over = false end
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

-- Bundled copies: InfoManager ships both plugin DLLs in its own plugins\ folder (MIT, by SQLCommit,
-- see plugins\README.md) and copies one into Ashita's plugins folder when asked, so they don't
-- have to be downloaded separately.
local function BundledPath(dll)
    if (addon == nil or type(addon.path) ~= 'string') then return nil end
    local p = addon.path .. 'plugins\\' .. dll
    if (ashita.fs.exists(p)) then return p end
    return nil
end
local function InstallBundled(dll)
    local src = BundledPath(dll)
    if (src == nil) then return false, 'bundled copy not found' end
    local dst = AshitaCore:GetInstallPath() .. 'plugins\\' .. dll
    local fi = io.open(src, 'rb'); if (fi == nil) then return false, 'cannot read ' .. src end
    local data = fi:read('*a'); fi:close()
    local fo = io.open(dst, 'wb'); if (fo == nil) then return false, 'cannot write ' .. dst .. ' (is it loaded?)' end
    fo:write(data); fo:close()
    return true
end
local function DrawInstall(dll, label)
    if (BundledPath(dll) == nil) then
        C.Orange('Not installed: put ' .. dll .. ' in Ashita\'s plugins folder.')
        return
    end
    C.Orange(label .. ' is not in Ashita\'s plugins folder yet.')
    if (imgui.Button('Install the copy that comes with InfoManager##inst' .. dll)) then
        local ok, err = InstallBundled(dll)
        if (ok) then ctx.say(label .. ' installed. Use Load to start it.') else ctx.say('Could not install ' .. label .. ': ' .. tostring(err)) end
    end
end

-- ----- TrueFont -----
local TFONT_URL = 'https://github.com/SQLCommit/TrueFont'
S.tfont = S.tfont or {}
local function TfontInstalled() return ashita.fs.exists(AshitaCore:GetInstallPath() .. 'plugins\\truefont.dll') end
local function TfontLoaded()
    local ok, v = pcall(function()
        local pm = AshitaCore:GetPluginManager()
        if (pm.IsLoaded ~= nil) then return pm:IsLoaded('truefont') end
        return pm:Get('truefont') ~= nil
    end)
    if (ok) then return v == true end
    return nil
end
if (S.tfont.enabled) then
    if (not TfontInstalled()) then InstallBundled('truefont.dll') end
    if (TfontInstalled() and TfontLoaded() ~= true) then C.Queue('/load truefont') end
end

local function DrawTrueFont()
    imgui.TextWrapped('TrueFont by SQLCommit draws FFXI\'s own text with TrueType fonts you choose (chat, menus, nameplates, damage numbers and more), without DAT swaps. It is its own Ashita plugin (MIT license); InfoManager ships a copy and these buttons send its commands.')
    imgui.TextDisabled(TFONT_URL)
    if (imgui.SmallButton('Copy link##tfontlink')) then pcall(imgui.SetClipboardText, TFONT_URL) end
    imgui.Separator()
    local v = { S.tfont.enabled == true }
    if (imgui.Checkbox('Use TrueFont (load it when InfoManager loads)##tfonton', v)) then
        S.tfont.enabled = v[1] or nil; Save()
        if (v[1]) then
            if (not TfontInstalled()) then InstallBundled('truefont.dll') end
            if (TfontInstalled()) then C.Queue('/load truefont') end
        elseif (TfontLoaded() == true) then C.Queue('/unload truefont') end
    end
    C.Tip('On: installs the bundled truefont.dll if needed and loads it. Off: unloads it.\nTrueFont starts with every font group off: open its settings and tick TrueFont on the tabs you want.')
    if (not TfontInstalled()) then DrawInstall('truefont.dll', 'TrueFont'); return end
    local loaded = TfontLoaded()
    if (loaded == true) then C.Green('Installed and loaded.') elseif (loaded == false) then imgui.Text('Installed, not loaded.') else imgui.Text('Installed.') end
    if (imgui.Button('Load##tfont')) then C.Queue('/load truefont') end
    imgui.SameLine(); if (imgui.Button('Unload##tfont')) then C.Queue('/unload truefont') end
    imgui.SameLine(); if (imgui.Button('Open TrueFont settings##tfont')) then C.Queue('/truefont') end
    imgui.SameLine(); if (imgui.Button('Status##tfont')) then C.Queue('/tfont status') end
    imgui.Text('TrueFont:')
    imgui.SameLine(); if (imgui.SmallButton('On##tfonton2')) then C.Queue('/tfont on') end
    imgui.SameLine(); if (imgui.SmallButton('Off##tfontoff2')) then C.Queue('/tfont off') end
    imgui.SameLine(); if (imgui.SmallButton('Show original text##tfontorig')) then C.Queue('/tfont original') end
    imgui.SameLine(); if (imgui.SmallButton('Rebuild##tfontreb')) then C.Queue('/tfont rebuild') end
    imgui.SameLine(); if (imgui.SmallButton('Rescan fonts##tfontscan')) then C.Queue('/tfont fonts rescan') end
    imgui.TextDisabled('Extra fonts can go in Ashita\\config\\truefont\\fonts\\ (.ttf/.otf) without installing them in Windows.')
end

local function DrawTrueFPS()
    imgui.TextWrapped('TrueFPS by SQLCommit plays FFXI at high frame rates with normal game speed, faster cutscenes and automatic recovery from cutscene freezes. It is its own Ashita plugin (MIT license); InfoManager ships a copy and these buttons send its commands.')
    imgui.TextDisabled(TFPS_URL)
    if (imgui.SmallButton('Copy link##tfpslink')) then pcall(imgui.SetClipboardText, TFPS_URL) end
    imgui.Separator()
    local inst, loaded = TfpsInstalled(), TfpsLoaded()
    if (not inst) then DrawInstall('truefps.dll', 'TrueFPS'); return end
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
    C.Tip('Fixes the pointer disappearing while it is over InfoManager (or any other addon) windows.\nUses the normal Windows pointer when it can, which keeps up with the mouse.')
    if (S.cursor) then
        imgui.Indent(20)
        v = { S.cursorDraw == true }
        if (imgui.Checkbox('Always use the drawn pointer (slower)##curdraw', v)) then S.cursorDraw = v[1] or nil; wp.failed, wp.over = 0, false; Save() end
        C.Tip('The drawn pointer only moves when the game draws a frame, so it trails behind the mouse.\nTurn this on only if the pointer flickers or disappears over addon windows.')
        imgui.Unindent(20)
    end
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
        imgui.TableSetupColumn('Name', ImGuiTableColumnFlags_WidthFixed, info.Px(120))
        imgui.TableSetupColumn('Credit')
        for _, r in ipairs(rows) do
            imgui.TableNextRow()
            imgui.TableNextColumn(); imgui.TextColored({ 1.0, 0.85, 0.4, 1 }, r[1])
            imgui.TableNextColumn(); imgui.TextWrapped(r[2])
        end
        imgui.EndTable()
    end
end

-- Show / Hide bar: which buttons it has (ws.barHide[key] = true removes one) and their order
-- (ws.barOrder = list of keys; buttons not in it keep their default place at the end).
function info.BarSorted(list)
    local ws = info.windowSettings or {}
    local order = type(ws.barOrder) == 'table' and ws.barOrder or {}
    local pos = {}
    for i, k in ipairs(order) do pos[k] = i end
    local def = {}
    for i, b in ipairs(list) do def[b.key] = i end
    local out = {}
    for _, b in ipairs(list) do out[#out + 1] = b end
    table.sort(out, function(x, y)
        local px, py = pos[x.key] or (1000 + def[x.key]), pos[y.key] or (1000 + def[y.key])
        return px < py
    end)
    return out
end
-- A button is off the bar when removed (ws.barHide[key]); the extra ones (Clock, Recipe finder) start
-- off the bar until added (ws.barAdd[key]).
function info.BarHidden(b)
    local ws = info.windowSettings or {}
    if (b.extra) then return not (type(ws.barAdd) == 'table' and ws.barAdd[b.key]) end
    return type(ws.barHide) == 'table' and ws.barHide[b.key] == true
end
-- Tab buttons (ws.barTabs) follow a combined tab's new name (new = nil: it was deleted).
function info.BarTabRenamed(old, new)
    local ws = info.windowSettings or {}
    if (type(ws.barTabs) == 'table') then
        for i = #ws.barTabs, 1, -1 do
            if (ws.barTabs[i] == old) then
                if (new ~= nil) then ws.barTabs[i] = new else table.remove(ws.barTabs, i) end
            end
        end
        if (#ws.barTabs == 0) then ws.barTabs = nil end
    end
    local ok, nk = 't:' .. old, new ~= nil and ('t:' .. new) or nil
    if (type(ws.barOrder) == 'table') then
        for i = #ws.barOrder, 1, -1 do
            if (ws.barOrder[i] == ok) then
                if (nk ~= nil) then ws.barOrder[i] = nk else table.remove(ws.barOrder, i) end
            end
        end
    end
    if (type(ws.barLabels) == 'table' and ws.barLabels[ok] ~= nil) then
        local l = ws.barLabels[ok]
        ws.barLabels[ok] = nil
        if (nk ~= nil) then ws.barLabels[nk] = l end
        if (next(ws.barLabels) == nil) then ws.barLabels = nil end
    end
end
-- "Add a tab": every tab that can be opened and has no button yet; picking one puts its button on the bar.
local function DrawBarTabPick(ws, SaveWs)
    local has, list = {}, {}
    for _, n in ipairs(type(ws.barTabs) == 'table' and ws.barTabs or {}) do has[n] = true end
    for _, n in ipairs(info.OpenableTabs()) do
        if (not has[n]) then
            local label = (n:sub(1, 6) == 'group:') and n:sub(7) or info.TabLabel(n)
            if (n:sub(1, 6) ~= 'group:' and n ~= 'Settings' and not info.settings.Shown(n)) then
                for _, g in ipairs(info.TabGroupsWith(n)) do
                    if (info.settings.Shown('group:' .. g.name)) then label = label .. '  (in ' .. g.name .. ')'; break end
                end
            end
            list[#list + 1] = { n, label }
        end
    end
    imgui.Text('Add a tab:')
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('##bartabpick', (#list > 0) and 'Pick a tab...' or 'Every tab has a button')) then
        for _, p in ipairs(info.ABC(list, function(e) return e[2] end)) do local e = p[2]
            if (imgui.Selectable(e[2] .. '##bartab' .. e[1], false)) then
                ws.barTabs = type(ws.barTabs) == 'table' and ws.barTabs or {}
                ws.barTabs[#ws.barTabs + 1] = e[1]
                SaveWs()
            end
        end
        imgui.EndCombo()
    end
    C.Tip('Puts a button on the bar that opens the Character Info window on that tab.\nClicking it again while that tab is open hides the window.')
end
local barNew = { label = { '' }, cmd = { '' }, watch = { '' } }
-- Is another addon's window up? Addons that share winsnap.lua (xmacro, eventtracker, mapnotes...)
-- report their windows every frame in Ashita's shared config store (alias 'winsnap'): a key like
-- 'xmacro:editor' with a time stamp, gone after a second without a report. A custom button follows
-- the window its command toggles (BAR_WINDOWS). For a command not listed there it follows any of that
-- addon's windows, leaving out the ones that are always on screen (BAR_ALWAYS).
-- nil = that addon isn't known and never reported a window, so the button follows clicks.
local BAR_SHORT = { et = 'eventtracker', xm = 'xmacro', mn = 'mapnotes', info = 'infomanager' }
local BAR_WINDOWS = {
    eventtracker = { [''] = 'main' },
    xmacro = { [''] = 'editor', edit = 'editor', editor = 'editor' },
    mapnotes = { [''] = 'manager', map = 'viewer', view = 'viewer', mini = 'minimap', minimap = 'minimap',
        search = 'search', find = 'search', partylist = 'party', pl = 'party',
        nm = 'nm', nms = 'nm', timers = 'nm', tod = 'nm' },
    infomanager = { [''] = 'main' },
    xiui = { [''] = 'config' },
}
local BAR_ALWAYS = { ['xmacro:bar'] = true, ['xmacro:extra'] = true, ['mapnotes:minimap'] = true,
    ['infomanager:winbar'] = true, ['infomanager:lvlbar'] = true }
local snapIdx = { t = -10, keys = {} }
local function SnapUp(cfg, key)
    local ok, v = pcall(function() return cfg:GetString('winsnap', 'rects', key) end)
    local t = ok and type(v) == 'string' and tonumber(v:match(',([%d%.]+)$')) or nil
    return t ~= nil and math.abs(os.clock() - t) < 1.0
end
function info.BarCustomShown(c)
    local head, sub = (c.cmd or ''):lower():match('^%s*/?(%S+)%s*(%S*)')
    local name = ((c.watch ~= nil and c.watch ~= '') and c.watch or head or ''):lower():gsub('^/', '')
    name = BAR_SHORT[name] or name
    if (name == '') then return nil end
    local cfg = AshitaCore:GetConfigurationManager()
    local win = BAR_WINDOWS[name] and BAR_WINDOWS[name][sub or '']
    -- /et opens the Events tab now (the separate eventtracker addon may still be the one loaded).
    if (name == 'eventtracker' and info.events ~= nil and info.events.On()) then return info.events.Showing() or SnapUp(cfg, 'eventtracker:main') end
    if (win ~= nil) then return SnapUp(cfg, name .. ':' .. win) end
    if (os.clock() - snapIdx.t > 2) then
        snapIdx.t = os.clock()
        local ok, list = pcall(function() return cfg:GetString('winsnap', 'index', 'names') end)
        snapIdx.keys = {}
        if (ok and type(list) == 'string') then for k in list:gmatch('[^|]+') do snapIdx.keys[#snapIdx.keys + 1] = k end end
    end
    local any = false
    for _, k in ipairs(snapIdx.keys) do
        local lk = k:lower()
        if (lk:sub(1, #name + 1) == name .. ':' and not BAR_ALWAYS[lk]) then
            any = true
            if (SnapUp(cfg, k)) then return true end
        end
    end
    if (any) then return false end
    return nil
end
-- The entry being edited on the settings page: { key, custom, label, cmd, watch } (text boxes).
local barEdit = nil
local function Trim(s) return ((s or ''):gsub('^%s+', ''):gsub('%s+$', '')) end
local function DrawBarEdit(b, ws, SaveWs)
    imgui.Indent(20)
    imgui.PushItemWidth(info.Px(120)); imgui.InputText('Label##bared_l', barEdit.label, 24); imgui.PopItemWidth()
    if (barEdit.custom) then
        imgui.SameLine()
        imgui.PushItemWidth(info.Px(200)); imgui.InputText('Command##bared_c', barEdit.cmd, 120); imgui.PopItemWidth()
        imgui.PushItemWidth(info.Px(120)); imgui.InputText('Addon name (optional)##bared_w', barEdit.watch, 40); imgui.PopItemWidth()
        C.Tip('Whose window Show / Hide should follow. Leave it empty to use the command\'s own addon.')
    else
        C.Tip('Leave it empty to go back to "' .. tostring(b.name) .. '".')
    end
    imgui.SameLine()
    local done = false
    if (imgui.SmallButton('Save##bared_ok')) then
        local l = Trim(barEdit.label[1])
        if (barEdit.custom) then
            local c = type(ws.barCustom) == 'table' and ws.barCustom[tonumber(b.key:sub(3))] or nil
            local cmd, w = Trim(barEdit.cmd[1]), (barEdit.watch[1] or ''):gsub('%s', '')
            if (c ~= nil and l ~= '' and cmd ~= '') then
                if (cmd ~= c.cmd) then c.shown = nil end
                c.label, c.cmd, c.watch = l, cmd, (w ~= '') and w or nil
                done = true
            end
        else
            ws.barLabels = type(ws.barLabels) == 'table' and ws.barLabels or {}
            ws.barLabels[b.key] = (l ~= '' and l ~= b.name) and l or nil
            if (next(ws.barLabels) == nil) then ws.barLabels = nil end
            done = true
        end
        if (done) then SaveWs() end
    end
    if (barEdit.custom) then C.Tip('A button needs a label and a command.') end
    imgui.SameLine()
    if (imgui.SmallButton('Cancel##bared_no')) then done = true end
    imgui.Unindent(20)
    if (done) then barEdit = nil end
end
local function DrawBarSettings()
    imgui.TextDisabled('Add, edit, remove and reorder the Show / Hide bar\'s buttons.')
    local ws = info.windowSettings or {}
    info.windowSettings = ws
    local function SaveWs()
        if (ws.barHide ~= nil and next(ws.barHide) == nil) then ws.barHide = nil end
        if (ws.barAdd ~= nil and next(ws.barAdd) == nil) then ws.barAdd = nil end
        if (info.SaveWindowSettings) then pcall(info.SaveWindowSettings) end
    end
    local function SetOn(b, on)
        if (b.extra) then ws.barAdd = ws.barAdd or {}; ws.barAdd[b.key] = on or nil
        else ws.barHide = ws.barHide or {}; ws.barHide[b.key] = (not on) or nil end
        SaveWs()
    end
    local ok, list = pcall(info.WindowBarStates)
    list = info.BarSorted(ok and list or {})
    DrawBarTabPick(ws, SaveWs)
    imgui.Spacing()
    local move, del = nil, nil
    imgui.Text('On the bar:')
    local shownN = 0
    for i, b in ipairs(list) do
        if (not info.BarHidden(b)) then
            shownN = shownN + 1
            imgui.Bullet(); imgui.SameLine(); imgui.Text(b.label)
            imgui.SameLine(info.Px(170))
            if (imgui.SmallButton('Top##bartop' .. b.key)) then move = { i, 'top' } end
            imgui.SameLine()
            if (imgui.SmallButton('Up##barup' .. b.key)) then move = { i, -1 } end
            imgui.SameLine()
            if (imgui.SmallButton('Down##bardn' .. b.key)) then move = { i, 1 } end
            imgui.SameLine()
            if (imgui.SmallButton('Bottom##barbot' .. b.key)) then move = { i, 'bottom' } end
            imgui.SameLine()
            if (imgui.SmallButton('Edit##bared' .. b.key)) then
                if (barEdit ~= nil and barEdit.key == b.key) then barEdit = nil
                else
                    local c = b.cmd ~= nil and ws.barCustom[tonumber(b.key:sub(3))] or {}
                    barEdit = { key = b.key, custom = b.cmd ~= nil, label = { b.label }, cmd = { c.cmd or '' }, watch = { c.watch or '' } }
                end
            end
            C.Tip(b.cmd ~= nil and 'Change this button\'s label, command or addon.' or 'Change this button\'s label.')
            imgui.SameLine()
            if (imgui.SmallButton('Remove##barrm' .. b.key)) then
                if (b.tab ~= nil) then
                    info.BarTabRenamed(b.tab, nil)
                    if (barEdit ~= nil and barEdit.key == b.key) then barEdit = nil end
                    SaveWs()
                elseif (b.cmd ~= nil) then del = tonumber(b.key:sub(3)) else SetOn(b, false) end
            end
            if (b.cmd ~= nil and imgui.IsItemHovered()) then imgui.SetTooltip('Deletes this button you made (' .. b.cmd .. ').') end
            if (b.tab ~= nil) then
                imgui.SameLine(); imgui.TextDisabled(b.missing and 'tab is hidden (Arrange tabs)' or 'opens a tab')
            elseif (b.cmd ~= nil and b.live) then
                imgui.SameLine(); C.Green('follows the window')
            elseif (b.cmd ~= nil) then
                imgui.SameLine()
                if (imgui.SmallButton((b.shown and 'Set to Show' or 'Set to Hide') .. '##barflip' .. b.key)) then
                    local c = ws.barCustom and ws.barCustom[tonumber(b.key:sub(3))]
                    if (c ~= nil) then c.shown = (not c.shown) or nil; SaveWs() end
                end
                C.Tip('The button reads Show / Hide by your clicks, since the other addon can\'t be asked.\nIf it\'s the wrong way round, this flips it without sending the command.')
            end
            if (barEdit ~= nil and barEdit.key == b.key) then DrawBarEdit(b, ws, SaveWs) end
        end
    end
    if (shownN == 0) then imgui.TextDisabled('  (no buttons)') end
    imgui.Spacing()
    imgui.Text('Not on the bar:')
    local hiddenN = 0
    for _, b in ipairs(list) do
        if (info.BarHidden(b)) then
            hiddenN = hiddenN + 1
            imgui.Bullet(); imgui.SameLine(); imgui.TextDisabled(b.label)
            imgui.SameLine(info.Px(170))
            if (imgui.SmallButton('Add##baradd' .. b.key)) then SetOn(b, true) end
        end
    end
    if (hiddenN == 0) then imgui.TextDisabled('  (none: every button is on the bar)') end
    if (move ~= nil) then
        -- Swap with the nearest button that is on the bar, in the move's direction.
        local i, dir = move[1], move[2]
        local j
        if (dir == 'top') then j = 1
        elseif (dir == 'bottom') then j = #list
        else
            j = i + dir
            while (list[j] ~= nil and info.BarHidden(list[j])) do j = j + dir end
        end
        if (list[j] ~= nil and j ~= i) then
            if (type(dir) == 'number') then list[i], list[j] = list[j], list[i] else C.MoveTo(list, i, j) end
            ws.barOrder = {}
            for _, b in ipairs(list) do ws.barOrder[#ws.barOrder + 1] = b.key end
            SaveWs()
        end
    end
    if (del ~= nil and type(ws.barCustom) == 'table' and ws.barCustom[del] ~= nil) then
        table.remove(ws.barCustom, del)
        barEdit = nil
        if (#ws.barCustom == 0) then ws.barCustom = nil end
        ws.barOrder = nil -- custom keys are numbered, so the saved order no longer fits
        SaveWs()
    end
    imgui.Separator()
    imgui.Text('Make your own button')
    imgui.TextDisabled('It sends a command when clicked, e.g. another addon\'s show/hide: /xmacro, /eventtracker, /mapnotes.')
    imgui.PushItemWidth(info.Px(120)); imgui.InputText('Label##barnewl', barNew.label, 24); imgui.PopItemWidth()
    imgui.SameLine()
    imgui.PushItemWidth(info.Px(200)); imgui.InputText('Command##barnewc', barNew.cmd, 120); imgui.PopItemWidth()
    imgui.PushItemWidth(info.Px(120)); imgui.InputText('Addon name (optional)##barneww', barNew.watch, 40); imgui.PopItemWidth()
    C.Tip('Whose window Show / Hide should follow, if it isn\'t the command\'s name (e.g. eventtracker for /et).\n/xmacro, /eventtracker (/et), /mapnotes (/mn) and /info are known already.\nWorks for addons that report their windows the way those do;\nfor others the button follows your clicks.')
    imgui.SameLine()
    if (imgui.Button('Add button##barnew')) then
        local l, c = (barNew.label[1] or ''):gsub('^%s+', ''):gsub('%s+$', ''), (barNew.cmd[1] or ''):gsub('^%s+', ''):gsub('%s+$', '')
        if (l ~= '' and c ~= '') then
            ws.barCustom = type(ws.barCustom) == 'table' and ws.barCustom or {}
            local w = (barNew.watch[1] or ''):gsub('%s', '')
            ws.barCustom[#ws.barCustom + 1] = { label = l, cmd = c, watch = (w ~= '') and w or nil }
            barNew.label[1], barNew.cmd[1], barNew.watch[1] = '', '', ''
            SaveWs()
        end
    end
    imgui.Spacing()
    if (imgui.SmallButton('Default buttons and order##bardef')) then
        ws.barOrder, ws.barHide, ws.barAdd, ws.barLabels, barEdit = nil, nil, nil, nil, nil; SaveWs()
    end
    C.Tip('Puts back the built-in buttons, their names and their order. Tab buttons and buttons you made stay (Remove deletes them).')
end

-- Mouse & quick logout is drawn at the bottom of the Bindings tab (im_binds).
info.DrawPadSettings = function()
    DrawPad()
    C.ResetButton('pad', function() S.cursor, S.cursorDraw, S.quit = true, nil, false; Save() end, 'the mouse and quick logout options')
end
M.settings = {
    { name = 'TrueFont', draw = function()
        DrawTrueFont()
        C.ResetButton('tfont', function() S.tfont = {}; Save() end, 'InfoManager\'s TrueFont option (TrueFont\'s own settings are untouched)')
    end },
    { name = 'TrueFPS', draw = function()
        DrawTrueFPS()
        C.ResetButton('tfps', function() S.tfps = {}; Save() end, 'InfoManager\'s TrueFPS option (TrueFPS\'s own settings are untouched)')
    end },
    { name = 'Effects Reminders', draw = function()
        DrawEffects()
        C.ResetButton('effects', function()
            for _, ef in ipairs(S.effects) do
                ef.on, ef.wait, ef.again, ef.before, ef.zoneReset, ef.town = true, (ef.name == 'Food') and 3 or 1, 0, 0, true, false
                ef.secs, ef.instant, ef.party, ef.dropOnly, ef.alert = nil, nil, nil, nil, C.AlertDefaults(nil)
                ef.tmEvery, ef.tmDay, ef.tmHour = nil, nil, nil
                if (ef.tid and info.timers ~= nil) then info.timers.ForgetOptions('ef:' .. ef.tid) end
                if (#(ef.ids or {}) > 0) then ef.timer = nil end -- one that isn't an effect can only be a timer
            end
            S.efPos, S.efStay = nil, nil; efPlaced = false
            Save()
        end, 'every effect\'s options (the effects in your list are kept)')
    end },
    { name = 'Window layers', draw = function()
        -- Show / hide each window from here too (user's ask), same as the Show / Hide bar's buttons.
        imgui.Text('Show / hide')
        if (info.WindowBarStates ~= nil and info.ToggleWindow ~= nil) then
            local n = 0
            for _, b in ipairs(info.WindowBarStates()) do
                if (not b.missing and b.key:sub(1, 2) ~= 'c:' and b.tab == nil) then
                    local v = { b.shown == true }
                    if (n % 4 ~= 0) then imgui.SameLine(info.Px(n % 4 * 150)) end
                    if (imgui.Checkbox((b.name or b.label) .. '##winshow' .. b.key, v)) then pcall(info.ToggleWindow, b.key) end
                    n = n + 1
                end
            end
        end
        for _, k in ipairs({ { 'winbar', 'Show / Hide bar' }, { 'bar', 'Exp Bar' } }) do
            local v = { info.settings.On(k[1]) }
            imgui.SameLine(0, 20)
            if (imgui.Checkbox(k[2] .. '##winshow' .. k[1], v)) then info.settings.Set('off', k[1], v[1]) end
        end
        imgui.Separator()
        imgui.Text('Layers')
        C.LayerSettings()
        imgui.Separator()
        imgui.Text('Grow direction')
        C.GrowSettings()
        C.ResetButton('layers', function()
            local ws = info.windowSettings or {}
            ws.layer, ws.onTop, ws.grow = nil, nil, nil
            info.windowSettings = ws
            info.SaveWindowSettings()
        end)
    end },
    { name = 'Outpost warps', draw = function()
        local v = { S.outpost == true }
        if (imgui.Checkbox('Show regions, zones and prices when I talk to an outpost teleporter##opon', v)) then S.outpost = v[1]; Save() end
        imgui.TextDisabled('Jeanvirgaud (Northern San d\'Oria), Conrad (Metalworks), Rottata (Port Windurst),')
        imgui.TextDisabled('and the Jeuno ones: Twinkstix (Lower Jeuno), Burnstix (Port Jeuno), Sprinkstix (Upper Jeuno).')
        if (imgui.SmallButton('Show it now##opnow')) then op.open, op.at, op.placed, op.manual = true, os.clock(), false, true end
        imgui.SameLine()
        local fv = { S.outpostFollow ~= false }
        if (imgui.Checkbox('Highlight follows the menu cursor (arrow keys, numpad, D-pad)##opfollow', fv)) then S.outpostFollow = fv[1] and nil or false; Save() end
        C.Tip('Counted from your Up / Down / Enter (A) presses, since the game doesn\'t share where the cursor is.\nMouse clicks can\'t be followed: click the row you\'re on in the window to get back in step.')
        if (imgui.SmallButton('Put it back next to the menu##oppos')) then S.outpostPos = nil; op.placed = false; Save() end
        imgui.TextDisabled('It looks like the game\'s menus and sits beside the teleporter\'s menu. Drag it once to move it; it stays there.')
        C.ResetButton('outpost', function() S.outpost, S.outpostFollow, S.outpostPos = true, nil, nil; op.placed = false; Save() end)
    end },
    { name = 'Show / Hide bar', draw = DrawBarSettings },
    { name = 'Credits', draw = DrawCredits },
}
return M
end
