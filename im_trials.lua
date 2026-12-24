-- InfoManager: Trials tab. Weapon skill quest points (Weapon Skill Points with the "of Trials"
-- weapon equipped) and the Dark Knight unlock (Blade of Darkness: 100 kills with Chaosbringer).
-- Points per the HorizonXI wiki: 1 per weapon skill landed, +1 / +2 / +4 for closing a level 1 /
-- 2 / 3 skillchain. 300 points break the weapon's latent effect.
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
local function ActiveQuest()
    local main, rng = EquippedName(0), EquippedName(2)
    for _, q in ipairs(QUESTS) do
        if ((q.ranged and rng == q.weapon) or ((not q.ranged) and main == q.weapon)) then return q end
    end
    return nil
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
        local q = ActiveQuest()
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
        if (c.pts[q.weapon] >= NEED and c.pts[q.weapon] - add < NEED) then
            MarkDone(c, q.weapon)
            ctx.say(q.weapon .. ': ' .. NEED .. ' points reached. Check the weapon, then return to ' .. q.npc .. '.')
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
    local q = ActiveQuest()
    local bod = q == nil and EquippedName(0) == BOD.weapon
    if (q == nil and not bod) then return nil end
    local c = Char()
    if (c == nil) then return nil end
    -- Turned in already (the quest log says completed): nothing is going on any more.
    if (QuestsDone((ctx.current()))[Squash(q and q.quest or 'Blade of Darkness')]) then return nil end
    if (q ~= nil) then
        wCache.v = { weapon = q.weapon, goal = q.ws, n = c.pts[q.weapon] or 0, need = NEED, unit = 'points', npc = q.npc }
    else
        wCache.v = { weapon = BOD.weapon, goal = 'Blade of Darkness', n = c.bod or 0, need = BOD.need, unit = 'kills', npc = 'Zeid (Bastok Mines)' }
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
    if (imgui.BeginTable('##trials', 6, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
        imgui.TableSetupColumn('Weapon skill'); imgui.TableSetupColumn('Weapon'); imgui.TableSetupColumn('Points')
        imgui.TableSetupColumn('Quest'); imgui.TableSetupColumn('Done'); imgui.TableSetupColumn('Adjust')
        local rows = {}
        for i, q in ipairs(QUESTS) do rows[i] = { i = i, q = q } end
        local function Points(r) return c.pts[r.q.weapon] or 0 end
        info.SortRows(rows, info.SortHeader('trials', { 'Weapon skill', 'Weapon', 'Points', 'Quest', 'Done', 'Adjust' }), { function(r) return r.q.ws end,
            function(r) return r.q.weapon end, Points, function(r) return r.q.quest end, function(r) return c.done[r.q.weapon] and 1 or 0 end, Points })
        for _, r in ipairs(rows) do
            local i, q = r.i, r.q
            local v = c.pts[q.weapon] or 0
            local done = c.done[q.weapon]
            imgui.TableNextRow()
            if (done) then pcall(imgui.TableSetBgColor, ImGuiTableBgTarget_RowBg1 or 2, imgui.GetColorU32({ 0.2, 0.55, 0.2, 0.35 })) end
            imgui.TableNextColumn()
            if (done) then C.Green('[Done] ' .. q.ws) elseif (active == q) then C.Green(q.ws) else imgui.Text(q.ws) end
            imgui.TableNextColumn(); imgui.Text(q.weapon)
            local cnt = C.CountItem((C.ItemByName(q.weapon) or {}).Id or -1)
            if (cnt > 0) then imgui.SameLine(); imgui.TextDisabled('(owned)') end
            imgui.TableNextColumn()
            if (done and v < NEED) then C.Green('Complete') else Bar(v, NEED) end
            imgui.TableNextColumn(); imgui.Text(q.quest)
            C.Tip(q.npc .. '\nNeeds ' .. q.skill .. ' skill')
            imgui.TableNextColumn()
            local dv = { done ~= nil }
            if (imgui.Checkbox('##trdone' .. i, dv)) then c.done[q.weapon] = dv[1] and os.time() or nil; Save() end
            if (done) then C.Tip('Complete since ' .. os.date('%m/%d/%Y', done) .. '. Untick to clear.') else C.Tip('Tick when you have finished this trial. It also ticks itself at ' .. NEED .. ' points or when the quest shows as completed.') end
            imgui.TableNextColumn()
            local pv = { v }
            imgui.SetNextItemWidth(info.Px(110))
            if (imgui.InputInt('##trn' .. i, pv)) then c.pts[q.weapon] = math.max(0, pv[1]); Save() end
            imgui.SameLine()
            if (imgui.SmallButton('Reset##tr' .. i)) then c.pts[q.weapon] = nil; Save() end
        end
        imgui.EndTable()
    end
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
