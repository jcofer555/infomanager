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
local questDone = { t = 0, map = {} }
local function QuestsDone(d)
    if (os.clock() - questDone.t < 5) then return questDone.map end
    questDone.t = os.clock()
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

local function Draw(d)
    local c = Char()
    if (c == nil) then imgui.TextDisabled('Log in to track trials.'); return end
    local active = ActiveQuest()
    imgui.TextWrapped('Weapon skill quests: points count while the "of Trials" weapon is equipped. 1 per weapon skill landed, +1 / +2 / +4 for closing a level 1 / 2 / 3 skillchain. Only monsters that check Easy Prey or higher count in game, which the addon cannot see, so fix the count with - / + if needed.')
    if (active) then C.Green('Equipped now: ' .. active.weapon .. ' (' .. active.ws .. ')') else imgui.TextDisabled('No trial weapon equipped.') end
    local qd = QuestsDone(d)
    local nDone = 0
    for _, q in ipairs(QUESTS) do
        if ((c.pts[q.weapon] or 0) >= NEED or qd[Squash(q.quest)]) then MarkDone(c, q.weapon) end
        if (c.done[q.weapon]) then nDone = nDone + 1 end
    end
    imgui.Text(string.format('Complete: %d of %d', nDone, #QUESTS))
    if (imgui.BeginTable('##trials', 6, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
        imgui.TableSetupColumn('Weapon skill'); imgui.TableSetupColumn('Weapon'); imgui.TableSetupColumn('Points')
        imgui.TableSetupColumn('Quest'); imgui.TableSetupColumn('Done'); imgui.TableSetupColumn('Adjust')
        imgui.TableHeadersRow()
        for i, q in ipairs(QUESTS) do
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
            if (imgui.SmallButton('-##tr' .. i)) then c.pts[q.weapon] = math.max(0, v - 1); Save() end
            imgui.SameLine()
            if (imgui.SmallButton('+##tr' .. i)) then c.pts[q.weapon] = v + 1; Save() end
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
    if (imgui.SmallButton('-##bod')) then c.bod = math.max(0, bod - 1); Save() end
    imgui.SameLine()
    if (imgui.SmallButton('+##bod')) then c.bod = bod + 1; Save() end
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
