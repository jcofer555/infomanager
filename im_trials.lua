-- InfoManager: Trials tab. Weapon skill quest points (Weapon Skill Points with the "of Trials"
-- weapon equipped) and the Dark Knight unlock (Blade of Darkness: 100 kills with Chaosbringer).
-- Points per the HorizonXI wiki: 1 per weapon skill landed, +1 / +2 / +4 for closing a level 1 /
-- 2 / 3 skillchain. 300 points break the weapon's latent effect.
-- The "Unlocking a Myth" quests (Nyzul Isle weapons) earn points the same way, but how many they
-- need depends on the floor saved on your Runic Disc: 16000 at floor 0 down to 250 with a Runic Key.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local QUESTS = {
    { ws = 'Asuran Fists',  weapon = 'Knuckles of Trials', quest = 'The Walls of Your Mind', npc = 'Oggbi (Port Bastok)', skill = 'Hand-to-Hand 250' },
    { ws = 'Evisceration',  weapon = 'Dagger of Trials',   quest = 'Cloak and Dagger', npc = 'Jakoh Wahcondalo (Kazham)', skill = 'Dagger 230' },
    { ws = 'Savage Blade',  weapon = 'Sapara of Trials',   quest = 'Old Wounds', npc = 'Curilla (Chateau d\'Oraguille)', skill = 'Sword 240' },
    { ws = 'Ground Strike', weapon = 'Sword of Trials',    quest = 'Inheritance', npc = 'Gumbah (Bastok Mines)', skill = 'Great Sword 250' },
    { ws = 'Decimation',    weapon = 'Pick of Trials',     quest = 'Axe the Competition', npc = 'Brutus (Upper Jeuno)', skill = 'Axe 240' },
    { ws = 'Steel Cyclone', weapon = 'Axe of Trials',      quest = 'The Weight of Your Limits', npc = 'Iron Eater (Metalworks)', skill = 'Great Axe 240' },
    { ws = 'Spiral Hell',   weapon = 'Scythe of Trials',   quest = 'Souls in Shadow', npc = 'Novalmauge (Bostaunieux Oubliette)', skill = 'Scythe 240' },
    { ws = 'Impulse Drive', weapon = 'Spear of Trials',    quest = 'Methods Create Madness', npc = 'Balasiel (Southern San d\'Oria)', skill = 'Polearm 240' },
    { ws = 'Blade: Ku',     weapon = 'Kodachi of Trials',  quest = 'Bugi Soden', npc = 'Ryoma (Norg)', skill = 'Katana 250' },
    { ws = 'Tachi: Kasha',  weapon = 'Tachi of Trials',    quest = 'The Potential Within', npc = 'Jaucribaix (Norg)', skill = 'Great Katana 250' },
    { ws = 'Black Halo',    weapon = 'Club of Trials',     quest = 'Orastery Woes', npc = 'Kuroido-Moido (Port Windurst)', skill = 'Club 230' },
    { ws = 'Retribution',   weapon = 'Pole of Trials',     quest = 'Blood and Glory', npc = 'Shantotto (Windurst Walls)', skill = 'Staff 230' },
    { ws = 'Empyreal Arrow', weapon = 'Bow of Trials',     quest = 'From Saplings Grow', npc = 'Perih Vashai (Windurst Woods)', skill = 'Archery 250', ranged = true },
    { ws = 'Detonator',     weapon = 'Gun of Trials',      quest = 'Shoot First, Ask Questions Later', npc = 'Cid (Metalworks)', skill = 'Marksmanship 250', ranged = true },
}
-- Unlocking a Myth: the base Nyzul Isle weapons, by item id. All 18 are Zalsuhm's.
local ZALSUHM = 'Zalsuhm (Lower Jeuno)'
local MYTHS = {
    { job = 'WAR', ws = 'King\'s Justice',    weapon = 'Sturdy Axe',     id = 18492, quest = 'Unlocking a Myth (Warrior)' },
    { job = 'MNK', ws = 'Ascetic\'s Fury',    weapon = 'Burning Fists',  id = 18753, quest = 'Unlocking a Myth (Monk)' },
    { job = 'WHM', ws = 'Mystic Boon',        weapon = 'Werebuster',     id = 18851, quest = 'Unlocking a Myth (White Mage)' },
    { job = 'BLM', ws = 'Vidohunir',          weapon = 'Mage\'s Staff',  id = 18589, quest = 'Unlocking a Myth (Black Mage)' },
    { job = 'RDM', ws = 'Death Blossom',      weapon = 'Vorpal Sword',   id = 17742, quest = 'Unlocking a Myth (Red Mage)' },
    { job = 'THF', ws = 'Mandalic Stab',      weapon = 'Swordbreaker',   id = 18003, quest = 'Unlocking a Myth (Thief)' },
    { job = 'PLD', ws = 'Atonement',          weapon = 'Brave Blade',    id = 17744, quest = 'Unlocking a Myth (Paladin)' },
    { job = 'DRK', ws = 'Insurgency',         weapon = 'Death Sickle',   id = 18944, quest = 'Unlocking a Myth (Dark Knight)' },
    { job = 'BST', ws = 'Primal Rend',        weapon = 'Double Axe',     id = 17956, quest = 'Unlocking a Myth (Beastmaster)' },
    { job = 'BRD', ws = 'Mordant Rime',       weapon = 'Dancing Dagger', id = 18034, quest = 'Unlocking a Myth (Bard)' },
    { job = 'RNG', ws = 'Trueflight',         weapon = 'Killer Bow',     id = 18719, quest = 'Unlocking a Myth (Ranger)', ranged = true },
    { job = 'SAM', ws = 'Tachi: Rana',        weapon = 'Windslicer',     id = 18443, quest = 'Unlocking a Myth (Samurai)' },
    { job = 'NIN', ws = 'Blade: Kamu',        weapon = 'Sasuke Katana',  id = 18426, quest = 'Unlocking a Myth (Ninja)' },
    { job = 'DRG', ws = 'Drakesbane',         weapon = 'Radiant Lance',  id = 18120, quest = 'Unlocking a Myth (Dragoon)' },
    { job = 'SMN', ws = 'Garland of Bliss',   weapon = 'Scepter Staff',  id = 18590, quest = 'Unlocking a Myth (Summoner)' },
    { job = 'BLU', ws = 'Expiacion',          weapon = 'Wightslayer',    id = 17743, quest = 'Unlocking a Myth (Blue Mage)' },
    { job = 'COR', ws = 'Leaden Salute',      weapon = 'Quicksilver',    id = 18720, quest = 'Unlocking a Myth (Corsair)', ranged = true },
    { job = 'PUP', ws = 'Stringing Pummel',   weapon = 'Inferno Claws',  id = 18754, quest = 'Unlocking a Myth (Puppetmaster)' },
}
for _, q in ipairs(MYTHS) do q.myth = true; q.npc = ZALSUHM end
local NEED = 300
local BOD = { weapon = 'Chaosbringer', need = 100 }

-- Skillchain add-effect messages -> level.
local SC = {}
for i, lv in ipairs({ 3, 3, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1 }) do
    SC[287 + i] = lv -- 288 Light .. 301 Impaction
    SC[384 + i] = lv -- 385 .. 398 (same order)
end
SC[767], SC[768], SC[769], SC[770] = 4, 4, 4, 4
local SC_BONUS = { 1, 2, 4, 4 }
local MISS = { [188] = true, [189] = true, [31] = true, [75] = true }

local D = C.Load('trials.lua') or {}
local function Save() C.Save('trials.lua', D) end
local function Char()
    local n = C.PlayerName()
    if (n == nil) then return nil end
    D[n] = D[n] or { pts = {}, bod = 0, log = {} }
    D[n].pts = D[n].pts or {}
    D[n].log = D[n].log or {}
    D[n].done = D[n].done or {} -- [weapon or 'bod'] = os.time() it was marked complete (stays done)
    return D[n]
end

-- A trial counts as complete once its points are reached, its quest shows as completed in your
-- quest log, or you marked it done. Once complete it stays complete, even if the points are reset.
local function Squash(n) return (n or ''):lower():gsub('[^%a]', '') end
local questDone = { t = 0, map = {} } -- d = the character record it was read from
local function QuestsDone(d)
    if (questDone.d == d and os.clock() - questDone.t < 5) then return questDone.map end
    questDone.t, questDone.d = os.clock(), d
    local map = {}
    pcall(function()
        local st = info.LogStatusMap(d, 'quests')
        for name, v in pairs(st or {}) do if (v == 'done') then map[Squash(name)] = true end end
    end)
    questDone.map = map
    return map
end
local function MarkDone(c, key)
    if (c.done[key] == nil) then c.done[key] = os.time(); Save() end
end

local function EquippedName(slot)
    local id = C.Equipped(slot)
    if (id == 0) then return nil end
    return C.ItemName(id)
end
-- The trial of the weapon in the main hand (ranged = false) or the ranged slot (true); nil = either.
local function ActiveQuest(ranged)
    for _, r in ipairs({ false, true }) do
        local id = (ranged == nil or ranged == r) and C.Equipped(r and 2 or 0) or 0
        if (id ~= 0) then
            for _, q in ipairs(MYTHS) do if (q.id == id) then return q end end
            local name = C.ItemName(id)
            for _, q in ipairs(QUESTS) do if ((q.ranged == true) == r and q.weapon == name) then return q end end
        end
    end
    return nil
end

-- Holding a Runic Key (from the saved key items, looked at every 5 seconds).
local rkey = { t = -10 }
local function HasRunicKey()
    if (os.clock() - rkey.t < 5) then return rkey.has end
    rkey.t, rkey.has = os.clock(), false
    pcall(function()
        if (rkey.id == nil) then
            rkey.id = false
            local rm = AshitaCore:GetResourceManager()
            for id = 1, 3500 do
                local n = rm:GetString('keyitems.names', id)
                if (type(n) == 'string' and n:lower() == 'runic key') then rkey.id = id; break end
            end
        end
        local d = ctx.current()
        for _, id in ipairs((d and d.keyitems and d.keyitems.ids) or {}) do
            if (id == rkey.id) then rkey.has = true end
        end
    end)
    return rkey.has
end
-- Points an Unlocking a Myth weapon needs at a Runic Disc floor. Matches the wiki's amounts (95 = 580,
-- 80 = 880, 60 = 1760, 40 = 3520, 20 = 7040, 0 = 16000, Runic Key = 250); the steps for the floors
-- in between are LandSandBoat's.
local function MythNeed(floor)
    if (floor >= 100) then return 250 end
    if (floor >= 80) then return 500 + 20 * (99 - floor) end
    if (floor >= 60) then return 1000 + 40 * (79 - floor) end
    if (floor >= 40) then return 2000 + 80 * (59 - floor) end
    if (floor >= 20) then return 4000 + 160 * (39 - floor) end
    if (floor > 0) then return 8000 + 320 * (19 - floor) end
    return 16000
end
local function NeedOf(q, c)
    if (not q.myth) then return NEED end
    return MythNeed(HasRunicKey() and 100 or (c.floor or 0))
end

local lastMelee = {} -- [target server id] = true when my last action on it was a melee swing
M.packet_in = function(e)
    if (not info.settings.Tab('Trials')) then return end
    if (e.id == 0x028) then
        local me = C.MyServerId()
        if (me == 0) then return end
        local data = e.data_modified or e.data
        local ok, a = pcall(C.ParseAction, data)
        if (not ok or a.actor ~= me) then return end
        for _, t in ipairs(a.targets) do lastMelee[t.id] = (a.cat == 1) end
        if (a.cat ~= 3 or #a.targets == 0) then return end
        -- Points go to the weapon that did the weapon skill (192 - 223 = archery and marksmanship).
        local q = ActiveQuest(a.param >= 192 and a.param <= 223)
        if (q == nil) then return end
        local r = a.targets[1].acts[1]
        if (r == nil or MISS[r.msg]) then return end
        local add = 1
        local lv = r.addMsg and SC[r.addMsg]
        if (lv) then add = add + SC_BONUS[lv] end
        local c = Char()
        if (c == nil) then return end
        c.pts[q.weapon] = (c.pts[q.weapon] or 0) + add
        table.insert(c.log, 1, { t = os.time(), w = q.weapon, n = add, sc = lv })
        while (#c.log > 30) do table.remove(c.log) end
        Save()
        local need = NeedOf(q, c)
        if (c.pts[q.weapon] >= need and c.pts[q.weapon] - add < need) then
            if (q.myth) then -- not marked done: the amount needed changes with the Runic Disc floor
                ctx.say(q.weapon .. ': ' .. need .. ' points reached. If ' .. q.ws .. ' is in your weapon skill list, trade the weapon to ' .. q.npc .. '.')
            else
                MarkDone(c, q.weapon)
                ctx.say(q.weapon .. ': ' .. need .. ' points reached. Check the weapon, then return to ' .. q.npc .. '.')
            end
        end
    elseif (e.id == 0x029) then
        local data = e.data_modified or e.data
        local actor, target = C.U32(data, 0x04), C.U32(data, 0x08)
        local msg = C.U16(data, 0x18)
        if (msg ~= 6 and msg ~= 20) then return end
        if (actor ~= C.MyServerId() or not lastMelee[target]) then return end
        lastMelee[target] = nil
        if (EquippedName(0) ~= BOD.weapon) then return end
        local c = Char()
        if (c == nil) then return end
        c.bod = (c.bod or 0) + 1
        Save()
        if (c.bod == BOD.need) then MarkDone(c, 'bod'); ctx.say('Chaosbringer: 100 kills reached. Return to Zeid in Bastok Mines (Blade of Darkness).') end
    elseif (e.id == 0x00A) then
        lastMelee = {}
    end
end

-- "Data up to and including Floor 45 has been recorded on your Runic Disc." keeps the floor current.
M.text_in = function(e)
    if (e.injected or not info.settings.Tab('Trials')) then return end
    local line = C.CleanText(e.message_modified or e.message or ''):lower()
    local floor = tonumber(line:match('up to and including floor (%d+) has been recorded'))
    if (floor == nil) then return end
    local c = Char()
    if (c ~= nil) then c.floor = math.min(floor, 100); Save() end
end

local function Bar(v, need)
    local f = math.min(v / need, 1)
    pcall(imgui.ProgressBar, f, { 120, 0 }, string.format('%d / %d', v, need))
end

-- On-screen counter for the trial weapon you have equipped ("of Trials" weapons and Chaosbringer).
-- Only shows while one is equipped; Shift + drag moves it. Turn it off in the Trials tab.
local W = C.Load('trials_window.lua') or {}
if (W.on == nil) then W.on = true end
local function SaveW() C.Save('trials_window.lua', W) end
local wFirst, wMoving, wDirty = true, false, false
if (info.RegisterPos ~= nil) then
    info.RegisterPos('trial', function() return { W.x or false, W.y or false } end, function(t)
        if (not tonumber(t[1]) or not tonumber(t[2])) then return end
        W.x, W.y = t[1], t[2]
        wFirst = true
        SaveW()
    end)
end
-- The equipped trial: { weapon, ws or quest to show, count, needed, unit, npc }, or nil.
local wCache = { t = -10 }
local function CurrentTrial()
    if (os.clock() - wCache.t < 0.25) then return wCache.v end
    wCache.t, wCache.v = os.clock(), nil
    -- Turned in already (the quest log says completed): nothing is going on any more.
    local function Over(quest) return QuestsDone((ctx.current()))[Squash(quest)] end
    for _, ranged in ipairs({ false, true }) do
        local q = ActiveQuest(ranged)
        local c = q ~= nil and Char() or nil
        if (c ~= nil and not Over(q.quest)) then
            wCache.v = { weapon = q.weapon, goal = q.ws, n = c.pts[q.weapon] or 0, need = NeedOf(q, c), unit = 'points', npc = q.npc }
            return wCache.v
        end
    end
    if (EquippedName(0) == BOD.weapon) then
        local c = Char()
        if (c ~= nil and not Over('Blade of Darkness')) then
            wCache.v = { weapon = BOD.weapon, goal = 'Blade of Darkness', n = c.bod or 0, need = BOD.need, unit = 'kills', npc = 'Zeid (Bastok Mines)' }
        end
    end
    return wCache.v
end
local function DrawWindow()
    if (not W.on or not info.settings.Tab('Trials') or not C.InGame()) then return end
    local t = CurrentTrial()
    if (t == nil) then wMoving = false; return end
    -- Pinned to its spot unless a Shift drag is moving it (same as the Timers window).
    local okS, shift = pcall(function() return imgui.GetIO().KeyShift end)
    wMoving = (okS and shift == true) or (wMoving and imgui.IsMouseDown(0))
    if (wFirst or not wMoving) then imgui.SetNextWindowPos({ W.x or 300, W.y or 240 }, ImGuiCond_Always) end
    wFirst = false
    local th = info.theme.Push()
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoResize, ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoFocusOnAppearing)
    if (not wMoving) then flags = bit.bor(flags, ImGuiWindowFlags_NoMove or 4) end
    flags = bit.bor(flags, C.Layer('trial'))
    pcall(info.snap.Before, 'infomanager:trial')
    C.TextBegin('trial')
    if (imgui.Begin('Trial##imtrialwin', { true }, flags)) then
        pcall(info.snap.After, 'infomanager:trial')
        imgui.Text(t.weapon)
        imgui.SameLine()
        imgui.TextDisabled('(' .. t.goal .. ')')
        pcall(imgui.ProgressBar, math.min(t.n / t.need, 1), { info.Px(200), 0 }, string.format('%d / %d %s', t.n, t.need, t.unit))
        if (t.n >= t.need) then C.Green('Complete: return to ' .. t.npc) end
        if (wMoving) then
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            if (okP) then
                if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
                if (wx ~= nil and (math.abs(wx - (W.x or 300)) > 0.5 or math.abs(wy - (W.y or 240)) > 0.5)) then
                    W.x, W.y = wx, wy
                    wDirty = true
                end
            end
        end
        if (wDirty and not imgui.IsMouseDown(0)) then wDirty = false; SaveW() end
    end
    imgui.End()
    C.TextEnd()
    info.theme.Pop(th)
end
M.present = DrawWindow

-- One table of weapon skill trials (list = QUESTS or MYTHS).
local function DrawTable(id, list, c, active)
    if (not imgui.BeginTable('##' .. id, 6, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then return end
    imgui.TableSetupColumn('Weapon skill'); imgui.TableSetupColumn('Weapon'); imgui.TableSetupColumn('Points')
    imgui.TableSetupColumn('Quest'); imgui.TableSetupColumn('Done'); imgui.TableSetupColumn('Adjust')
    local rows = {}
    for i, q in ipairs(list) do rows[i] = { i = i, q = q } end
    local function Points(r) return c.pts[r.q.weapon] or 0 end
    info.SortRows(rows, info.SortHeader(id, { 'Weapon skill', 'Weapon', 'Points', 'Quest', 'Done', 'Adjust' }), { function(r) return r.q.ws end,
        function(r) return r.q.weapon end, Points, function(r) return r.q.quest end, function(r) return c.done[r.q.weapon] and 1 or 0 end, Points })
    for _, r in ipairs(rows) do
        local i, q = id .. r.i, r.q
        local v = c.pts[q.weapon] or 0
        local need = NeedOf(q, c)
        local done = c.done[q.weapon]
        imgui.TableNextRow()
        if (done) then pcall(imgui.TableSetBgColor, ImGuiTableBgTarget_RowBg1 or 2, imgui.GetColorU32({ 0.2, 0.55, 0.2, 0.35 })) end
        imgui.TableNextColumn()
        if (done) then C.Green('[Done] ' .. q.ws) elseif (active == q) then C.Green(q.ws) else imgui.Text(q.ws) end
        imgui.TableNextColumn(); imgui.Text(q.weapon)
        local cnt = C.CountItem(q.id or (C.ItemByName(q.weapon) or {}).Id or -1)
        if (cnt > 0) then imgui.SameLine(); imgui.TextDisabled('(owned)') end
        imgui.TableNextColumn()
        if (done and v < need) then C.Green('Complete') else Bar(v, need) end
        imgui.TableNextColumn(); imgui.Text(q.quest)
        C.Tip(q.npc .. '\n' .. (q.myth and ('For ' .. q.job .. ', with the base weapon from Nyzul Isle') or ('Needs ' .. q.skill .. ' skill')))
        imgui.TableNextColumn()
        local dv = { done ~= nil }
        if (imgui.Checkbox('##trdone' .. i, dv)) then c.done[q.weapon] = dv[1] and os.time() or nil; Save() end
        if (done) then C.Tip('Complete since ' .. os.date('%m/%d/%Y', done) .. '. Untick to clear.')
        elseif (q.myth) then C.Tip('Tick when you have finished this trial. It also ticks itself when the quest shows as completed.')
        else C.Tip('Tick when you have finished this trial. It also ticks itself at ' .. need .. ' points or when the quest shows as completed.') end
        imgui.TableNextColumn()
        local pv = { v }
        imgui.SetNextItemWidth(info.Px(110))
        if (imgui.InputInt('##trn' .. i, pv)) then c.pts[q.weapon] = math.max(0, pv[1]); Save() end
        imgui.SameLine()
        if (imgui.SmallButton('Reset##tr' .. i)) then c.pts[q.weapon] = nil; Save() end
    end
    imgui.EndTable()
end

-- Unlocking a Myth: the Runic Disc floor (sets how many points are needed) and the 18 weapons.
local function DrawMyths(c, active, qd)
    imgui.Text('Mythic weapon skills: Unlocking a Myth')
    imgui.TextWrapped('Points are earned the same way, with the base Nyzul Isle weapon equipped. How many you need depends on the floor saved on your Runic Disc: 16000 at floor 0, 7040 at 20, 3520 at 40, 1760 at 60, 880 at 80, 580 at 95, and 250 with a Runic Key. The wiki says these quests are not on HorizonXI yet, so the amounts may change.')
    local key = HasRunicKey()
    local fv = { c.floor or 0 }
    imgui.SetNextItemWidth(info.Px(110))
    if (imgui.InputInt('Runic Disc floor##trfloor', fv)) then c.floor = math.max(0, math.min(100, fv[1])); Save() end
    C.Tip('The floor saved on your Runic Disc (100 = you have a Runic Key).\nIt updates itself when the game says a floor was recorded on your disc.')
    imgui.SameLine()
    imgui.Text(string.format('%d points needed%s', MythNeed(key and 100 or (c.floor or 0)), key and ' (you have a Runic Key)' or ''))
    local nDone = 0
    for _, q in ipairs(MYTHS) do
        if (qd[Squash(q.quest)]) then MarkDone(c, q.weapon) end
        if (c.done[q.weapon]) then nDone = nDone + 1 end
    end
    imgui.Text(string.format('Complete: %d of %d', nDone, #MYTHS))
    DrawTable('trialsmyth', MYTHS, c, active)
end

local function Draw(d)
    local c = Char()
    if (c == nil) then imgui.TextDisabled('Log in to track trials.'); return end
    local active = ActiveQuest()
    imgui.TextWrapped('Weapon skill quests: points count while the "of Trials" weapon is equipped. 1 per weapon skill landed, +1 / +2 / +4 for closing a level 1 / 2 / 3 skillchain. Only monsters that check Easy Prey or higher count in game, which the addon cannot see, so fix the count under Adjust if needed.')
    if (active) then C.Green('Equipped now: ' .. active.weapon .. ' (' .. active.ws .. ')') else imgui.TextDisabled('No trial weapon equipped.') end
    local won = { W.on == true }
    if (imgui.Checkbox('Show the counter on screen while a trial weapon is equipped##trwin', won)) then W.on = won[1]; SaveW() end
    C.Tip('A small window with the equipped weapon and its count. Hold Shift and drag to move it.')
    local qd = QuestsDone((ctx.current())) -- the counts are your logged-in character's, so its quest log too
    local nDone = 0
    for _, q in ipairs(QUESTS) do
        if ((c.pts[q.weapon] or 0) >= NEED or qd[Squash(q.quest)]) then MarkDone(c, q.weapon) end
        if (c.done[q.weapon]) then nDone = nDone + 1 end
    end
    imgui.Text(string.format('Complete: %d of %d', nDone, #QUESTS))
    DrawTable('trials', QUESTS, c, active)
    imgui.Separator()
    DrawMyths(c, active, qd)
    imgui.Separator()
    imgui.Text('Dark Knight unlock: Blade of Darkness')
    imgui.TextWrapped('Kill 100 enemies with Chaosbringer equipped; the finishing blow must be a regular or critical melee hit (weapon skills do not count). Any enemy counts, even Too Weak.')
    local bod = c.bod or 0
    if (bod >= BOD.need) then MarkDone(c, 'bod') end
    if (c.done.bod) then C.Green('[Done] Blade of Darkness kills complete'); imgui.SameLine() end
    Bar(bod, BOD.need)
    imgui.SameLine()
    local bv = { bod }
    imgui.SetNextItemWidth(info.Px(110))
    if (imgui.InputInt('##bodn', bv)) then c.bod = math.max(0, bv[1]); Save() end
    imgui.SameLine()
    if (imgui.SmallButton('Reset##bod')) then c.bod = 0; Save() end
    imgui.SameLine()
    local bdv = { c.done.bod ~= nil }
    if (imgui.Checkbox('Done##boddone', bdv)) then c.done.bod = bdv[1] and os.time() or nil; Save() end
    if (EquippedName(0) == BOD.weapon) then imgui.SameLine(); C.Green('Chaosbringer equipped') end
    if (#c.log > 0 and imgui.CollapsingHeader('Recent points')) then
        for _, l in ipairs(c.log) do
            imgui.Text(string.format('%s  %s  +%d%s', os.date('%H:%M:%S', l.t), l.w, l.n, l.sc and (' (level ' .. l.sc .. ' skillchain)') or ''))
        end
    end
end

M.tabs = { { name = 'Trials', draw = Draw } }
return M
end
