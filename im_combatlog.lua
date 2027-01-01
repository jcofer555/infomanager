-- InfoManager: Combat history (History tab, "Combat"). What you and your party / alliance members
-- did in battle, read from the game's action packets: melee rounds, ranged attacks, weapon skills,
-- spells, job abilities, items and pet abilities, with the target and the result (damage, misses,
-- critical hits, healing). Also what monsters do to you and your party / alliance: their melee and
-- ranged attacks, TP moves and spells (side "Enemy"). One row per action and target. Saved per character in combat_log.lua,
-- only on this computer.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}
local MAX_ROWS = 8000 -- per character; the oldest go first

local TYPES = { [1] = 'Melee', [2] = 'Ranged', [3] = 'Weapon skill', [4] = 'Spell', [5] = 'Item', [6] = 'Ability',
    [13] = 'Pet ability', [14] = 'Ability', [15] = 'Ability' }
-- Message ids: misses / evades, critical hits, healing (cures, regen, drain to self...).
local MISS = { [15] = true, [63] = true, [158] = true, [188] = true, [245] = true, [282] = true,
    [324] = true, [354] = true, [32] = true, [106] = true }
local CRIT = { [67] = true, [353] = true }
local AVOID = { [30] = 'anticipated', [31] = 'absorbed by shadows', [32] = 'dodged', [70] = 'parried' } -- melee / ranged swings
local COUNTER = 33      -- in the spikes part of a swing: the target countered it
local MOB = 0x01000000  -- server ids from here on are monsters, NPCs and pets; players are below
local HEAL = { [7] = true, [24] = true, [102] = true, [103] = true, [238] = true, [263] = true, [306] = true, [318] = true,
    [367] = true }
local RESIST = { [85] = true, [284] = true, [655] = true, [656] = true }
local DAMAGE = { [1] = true, [2] = true, [67] = true, [77] = true, [110] = true, [157] = true, [185] = true, [187] = true, [227] = true, [281] = true,
    [196] = true, [197] = true, [252] = true, [264] = true, [265] = true, [274] = true, [317] = true, [352] = true,
    [353] = true, [576] = true, [577] = true }

local H = { all = nil, dirty = false, saveAt = 0, members = {}, membersAt = -99, names = {},
    fWho = nil, fSide = nil, fType = nil, fTarget = nil, fDate = 0, fMonth = nil, search = { '' } }

local saver = C.RowSaver('combat_log.lua')
local function Load() H.all = C.Load('combat_log.lua') or {} end
local function Save()
    if (H.all == nil) then return end
    C.Save('combat_log.lua', H.all)
    H.dirty = false
end

-- Party / alliance members by server id: { name, party 1-3 }. Read every 2 seconds.
local function Members()
    if (os.clock() - H.membersAt < 2) then return H.members end
    H.membersAt = os.clock()
    local m = {}
    pcall(function()
        local p = C.Mem():GetParty()
        for i = 0, 17 do
            if (p:GetMemberIsActive(i) == 1) then
                local id, n = p:GetMemberServerId(i), p:GetMemberName(i)
                if (id ~= nil and id > 0 and n ~= nil and n ~= '') then
                    m[id] = { n = n, p = math.floor(i / 6) + 1 }
                    -- Their pet (avatar, wyvern, jug pet...), if it's here.
                    pcall(function()
                        local ent = C.Mem():GetEntity()
                        local pi = ent:GetPetTargetIndex(p:GetMemberTargetIndex(i))
                        if (pi ~= nil and pi > 0) then
                            local pid = ent:GetServerId(pi)
                            if (pid ~= nil and pid > 0) then m[pid] = { n = n .. '\'s ' .. (ent:GetName(pi) or 'pet'), p = math.floor(i / 6) + 1 } end
                        end
                    end)
                end
            end
        end
    end)
    H.members = m
    return m
end

-- Name of a monster / player by server id (remembered once found).
local function NameOf(id)
    local n = H.names[id]
    if (n ~= nil) then return n end
    n = C.EntityName(id)
    if (n ~= nil and n ~= '') then H.names[id] = n end
    return n or '?'
end

local function ResName(r)
    if (r == nil or r.Name == nil) then return nil end
    for _, i in ipairs({ 1, 2, 3 }) do
        local v = r.Name[i]
        if (type(v) == 'string' and v ~= '') then return v end
    end
    return nil
end
info.battleWho = { Members = Members, NameOf = NameOf, ResName = ResName } -- also used by im_abilitylog.lua
local function ActionName(cat, param)
    local ok, n = pcall(function()
        local res = C.Res()
        if (cat == 3) then return ResName(res:GetAbilityById(param)) end
        if (cat == 4) then return ResName(res:GetSpellById(param)) end
        if (cat == 5) then return C.ItemName(param) end
        if (cat == 6 or cat == 14 or cat == 15 or cat == 13) then return ResName(res:GetAbilityById(param + 512)) end
        return nil
    end)
    if (ok and n) then return n end
    if (cat == 1) then return 'Attack' end
    if (cat == 2) then return 'Ranged attack' end
    return (TYPES[cat] or 'Action') .. ' #' .. tostring(param)
end

local function Add(me, row)
    if (H.all == nil) then Load() end
    local box = H.all[me] or { rows = {} }
    H.all[me] = box
    box.rows = box.rows or {}
    box.rows[#box.rows + 1] = row
    if (#box.rows > MAX_ROWS) then table.remove(box.rows, 1) end
    H.dirty = true
end

function M.packet_in(e)
    if (e.id ~= 0x028 or not info.settings.Tab('History')) then return end
    -- e.data, not data_modified: other addons (SimpleLog) blank the messages there.
    local a = C.ParseAction(e.data)
    local members = Members()
    local who = members[a.actor]
    local foe = (who == nil and a.actor >= MOB) -- a monster: only what it does to your side is saved
    if (who == nil and not foe) then return end
    if (TYPES[a.cat] == nil and not (foe and a.cat == 11)) then return end -- 11: a monster's TP move
    if (foe) then
        local onUs = false
        for _, t in ipairs(a.targets) do if (members[t.id] ~= nil) then onUs = true; break end end
        if (not onUs or (a.cat == 4 and a.param == 0)) then return end -- no spell number: it didn't go off
        who = { n = NameOf(a.actor), p = 0 }
    end
    local me = C.PlayerName()
    if (me == nil or me == '') then return end
    local name = (a.cat == 1 or a.cat == 2) and ((a.cat == 1) and 'Attack' or 'Ranged attack') or ActionName(a.cat, a.param)
    local swing, kind, bt = (a.cat == 1 or a.cat == 2), TYPES[a.cat], info.battleText
    if (foe and not swing and bt ~= nil) then
        local msg = a.targets[1] and a.targets[1].acts[1] and a.targets[1].acts[1].msg
        name, kind = bt.ActionName(a.cat, a.param, msg), bt.TypeOf(a.cat, a.actor, false, msg)
    end
    local now = os.time()
    for _, t in ipairs(a.targets) do
        local hits, crits, misses, dmg, heal, resist = 0, 0, 0, 0, 0, 0
        local avoided, buffs = {}, 0
        for _, r in ipairs(t.acts) do
            local av = swing and ((r.spMsg == COUNTER and 'countered') or AVOID[r.msg])
            if (r.msg == 230) then buffs = buffs + 1 end
            if (av) then avoided[av] = (avoided[av] or 0) + 1
            elseif (MISS[r.msg]) then misses = misses + 1
            elseif (HEAL[r.msg]) then heal = heal + (r.value or 0)
            else
                if (CRIT[r.msg]) then crits = crits + 1 else hits = hits + 1 end
                if (DAMAGE[r.msg]) then dmg = dmg + (r.value or 0) end
                if (RESIST[r.msg]) then resist = resist + 1 end
            end
            if (r.addMsg ~= nil and DAMAGE[r.addMsg]) then dmg = dmg + (r.addValue or 0) end
        end
        local res = {}
        if (dmg > 0) then res[#res + 1] = tostring(dmg) .. ' damage' end
        if (heal > 0) then res[#res + 1] = tostring(heal) .. ' healed' end
        if (a.cat == 1 or a.cat == 2) then
            local parts = {}
            if (hits > 0) then parts[#parts + 1] = hits .. (hits == 1 and ' hit' or ' hits') end
            if (crits > 0) then parts[#parts + 1] = crits .. (crits == 1 and ' crit' or ' crits') end
            if (misses > 0) then parts[#parts + 1] = misses .. (misses == 1 and ' miss' or ' misses') end
            for _, k in ipairs({ 'absorbed by shadows', 'dodged', 'parried', 'anticipated', 'countered' }) do
                if (avoided[k]) then parts[#parts + 1] = avoided[k] .. ' ' .. k end
            end
            if (#parts > 0) then res[#res + 1] = '(' .. table.concat(parts, ', ') .. ')' end
        elseif (misses > 0 and dmg == 0 and heal == 0) then res[#res + 1] = 'Missed'
        end
        if (resist > 0) then res[#res + 1] = 'resisted' end
        local text, target, skip = table.concat(res, ' '), members[t.id], false
        if (foe) then
            -- Not on your side, or a cure / buff from an NPC: not an attack on you.
            skip = target == nil or (not swing and dmg == 0 and (heal > 0 or (#t.acts > 0 and buffs == #t.acts)))
            if (not skip and not swing and bt ~= nil) then
                local s, stop = bt.ResultText(t) -- also the effects it put on you
                text = (s ~= '') and s or stop or text
            end
        end
        if (not skip) then
            Add(me, { t = now, w = who.n, p = who.p, k = kind, a = name,
                g = foe and target.n or NameOf(t.id), r = text, d = dmg, h = heal })
        end
    end
end

function M.present()
    if (saver.Busy()) then
        if (saver.Step() == false) then H.dirty = true end -- try again next time
    elseif (H.dirty and os.clock() >= H.saveAt) then
        H.saveAt = os.clock() + 20 -- at most 20 seconds lost if the game closes or crashes
        if (saver.Start(H.all)) then H.dirty = false end
    end
end
function M.unload() if (H.dirty or saver.Busy()) then saver.Cancel(); pcall(Save) end end

local SIDES = { [0] = 'Enemy', [1] = 'My party', [2] = 'Party 2', [3] = 'Party 3' }

function M.Draw()
    if (H.all == nil) then Load() end
    local char = info.HistChar and info.HistChar() or C.PlayerName()
    local gh = info.gilhist
    local box = (char and H.all[char]) or { rows = {} }
    local rows = box.rows or {}
    local function Build()
    local whos, types, targets, months = {}, {}, {}, {}
    for _, r in ipairs(rows) do
        if (r.w) then whos[r.w] = true end
        if (r.k) then types[r.k] = true end
        if (r.g) then targets[r.g] = true end
        months[gh.MonthOf(r.t)] = true
    end
    local q = H.search[1]:lower()
    local shown, dmg, taken, heal = {}, 0, 0, 0
    for _, r in ipairs(rows) do
        local ok = (H.fWho == nil or r.w == H.fWho) and (H.fSide == nil or SIDES[r.p] == H.fSide) and (H.fType == nil or r.k == H.fType) and (H.fTarget == nil or r.g == H.fTarget)
            and gh.DateOk(H, r.t or 0)
        if (ok and q ~= '') then
            ok = ((r.w or '') .. ' ' .. (r.a or '') .. ' ' .. (r.g or '') .. ' ' .. (r.k or '')):lower():find(q, 1, true) ~= nil
        end
        if (ok) then
            shown[#shown + 1] = r
            if (r.p == 0) then taken = taken + (r.d or 0) else dmg = dmg + (r.d or 0); heal = heal + (r.h or 0) end
        end
    end
    return { whos = whos, types = types, targets = targets, months = months, total = #shown, dmg = dmg, taken = taken, heal = heal,
        shown = gh.Newest(shown, 2000) }
    end
    local function Get()
        return gh.View(H, { n = 8, char, H.fWho, H.fSide, H.fType, H.fTarget, H.fDate, H.fMonth, H.search[1] }, gh.Sig(H.all, char or ''), Build)
    end
    local v = Get()
    local whos, types, targets, months = v.whos, v.types, v.targets, v.months

    local LX = 110
    local p, list
    local function SetCombo(id, label, allLabel, set, cur)
        list = { { allLabel } }
        for _, v in ipairs(gh.SortedSet(set)) do list[#list + 1] = { v, v } end
        return gh.Combo(id, label, cur or allLabel, list)
    end
    imgui.Text('Who:'); imgui.SameLine(info.Px(LX))
    p = SetCombo('##cbwho', 'Who', 'Everyone', whos, H.fWho); if (p) then H.fWho = p[2] end
    local sides = {}
    for _, s in pairs(SIDES) do sides[s] = true end
    imgui.Text('Side:'); imgui.SameLine(info.Px(LX))
    p = SetCombo('##cbside', 'Side', 'All sides', sides, H.fSide); if (p) then H.fSide = p[2] end
    imgui.Text('Type:'); imgui.SameLine(info.Px(LX))
    p = SetCombo('##cbtype', 'Type', 'All types', types, H.fType); if (p) then H.fType = p[2] end
    imgui.Text('Target:'); imgui.SameLine(info.Px(LX))
    p = SetCombo('##cbtarget', 'Target', 'All targets', targets, H.fTarget); if (p) then H.fTarget = p[2] end
    imgui.Text('Date:'); imgui.SameLine(info.Px(LX))
    gh.DateCombo('##cbdate', H, months)
    imgui.Text('Search:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##cbsearch', H.search, 64)
    imgui.SameLine(); imgui.TextDisabled('a name, spell, weapon skill...')
    if (imgui.Button('Clear filters##cb')) then H.fWho, H.fSide, H.fType, H.fTarget, H.fDate, H.fMonth, H.search[1] = nil, nil, nil, nil, 0, nil, '' end
    imgui.Separator()
    if (#rows == 0) then
        imgui.TextDisabled('Nothing saved yet. Your and your party / alliance members\' attacks, weapon skills, spells and abilities, and the monsters\' attacks on you, are saved from now on while the addon runs.')
        info.EmptyTable('##cblog', 'cblog', { 'Date and time', 'Who', 'Side', 'Type', 'Action', 'Target', 'Result' })
        return
    end

    v = Get() -- a filter may just have changed
    local shown, total, dmg, taken, heal = v.shown, v.total, v.dmg, v.taken, v.heal
    imgui.Text(string.format('%d actions   Damage: %d   Taken: %d   Healed: %d', total, dmg, taken, heal))
    if (total > #shown) then imgui.SameLine(); imgui.TextDisabled('(the newest 2000 are listed)') end
    local cols = { 'Date and time', 'Who', 'Side', 'Type', 'Action', 'Target', 'Result' }
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable, ImGuiTableFlags_SizingFixedFit or 0x2000) -- columns fit their text
    if (#shown == 0) then info.EmptyTable('##cblog', 'cblog', cols)
    elseif (imgui.BeginTable('##cblog', #cols, flags, { 0, -4 })) then
        imgui.TableSetupScrollFreeze(0, 1)
        for i, c in ipairs(cols) do
            if (i == #cols) then imgui.TableSetupColumn(c, ImGuiTableColumnFlags_WidthStretch or 0) else imgui.TableSetupColumn(c) end
        end
        local st = info.SortHeader('cblog', cols)
        shown = gh.Sorted(v, st, {
            function(r) return r.t or 0 end, function(r) return (r.w or ''):lower() end, function(r) return r.p or 9 end,
            function(r) return r.k or '' end, function(r) return r.a or '' end, function(r) return (r.g or ''):lower() end,
            function(r) return (r.d or 0) + (r.h or 0) end,
        })
        gh.DrawRows('cblog', shown, function(r)
            imgui.TableSetColumnIndex(0); imgui.Text(os.date('%Y-%m-%d %H:%M:%S', r.t or 0))
            imgui.TableSetColumnIndex(1); imgui.Text(r.w or '?')
            imgui.TableSetColumnIndex(2)
            if (r.p == 0) then imgui.TextColored({ 1.0, 0.5, 0.45, 1.0 }, SIDES[0]) else imgui.Text(SIDES[r.p] or '') end
            imgui.TableSetColumnIndex(3); imgui.Text(r.k or '')
            imgui.TableSetColumnIndex(4); imgui.Text(r.a or '')
            imgui.TableSetColumnIndex(5); imgui.Text(r.g or '')
            imgui.TableSetColumnIndex(6); imgui.Text(r.r or '')
        end)
        imgui.EndTable()
    end
end

info.historyViews = info.historyViews or {}
info.historyViews['Combat'] = M.Draw
return M
end
