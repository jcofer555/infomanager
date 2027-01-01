-- InfoManager: Abilities history (History tab, "Abilities"). What the Combat history leaves out:
-- a spell, item or TP move is listed as soon as it starts, and its row then says how it ended
-- (finished, interrupted, paralyzed, intimidated) and what it did to each target (effects gained and
-- removed, resists, no effect, MP / TP, drains, magic bursts, skillchains). Also what the monsters
-- you fight cast and use, the TP moves of jug pets and automatons, and effects wearing off.
-- One row per action. Melee and ranged attacks stay in Combat only.
-- Saved per character in ability_log.lua, only on this computer.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}
local MAX_ROWS = 5000   -- per character; the oldest go first
local FOE_TIME = 90     -- a monster counts as yours this long after it and your party last acted on each other
local PEND_TIME = 60    -- no ending seen after this long: the row stops saying Casting

-- Message ids of the action packet, by what they mean.
local function Set(...) local t = {}; for _, v in ipairs({ ... }) do t[v] = true end; return t end
local DAMAGE = Set(1, 2, 67, 77, 110, 157, 185, 197, 252, 264, 265, 317, 352, 353, 379, 413, 522, 576, 577, 648, 650)
local HP_DRAIN, MP_DRAIN, TP_DRAIN = Set(187, 227, 274, 281), Set(225, 228, 275, 366), Set(226, 454)
local HEAL = Set(7, 24, 102, 103, 122, 238, 263, 306, 318, 357, 367, 373, 587, 651)
local MP_HEAL, TP_HEAL = Set(25, 224, 276, 358, 451, 588), Set(452)
local GAIN = Set(82, 127, 141, 186, 194, 203, 205, 230, 236, 237, 242, 243, 266, 267, 268, 269, 270, 271, 272, 277, 278,
    279, 280, 319, 320, 375, 412, 645) -- the value is the effect's id
local LOSE = Set(64, 83, 123, 159, 204, 206, 321, 322, 341, 342, 343, 344, 350, 378, 531, 647)
local LOSE_N = Set(231, 400, 401, 405, 570, 571, 607, 644) -- the value is how many effects
local NO_EFFECT = Set(75, 114, 156, 189, 283, 323, 336, 408, 422, 423, 425, 659)
local RESIST = Set(85, 197, 284, 653, 654, 655, 656)
local MISS = Set(15, 63, 158, 188, 245, 282, 324, 354, 658)
local BURST = Set(252, 265, 268, 269, 271, 272, 274, 275, 379, 650)
local TEXT = { [31] = 'Absorbed by shadows', [86] = 'Out of range', [93] = 'Teleported', [113] = 'Defeated', [273] = 'Teleported', [406] = 'Defeated',
    [646] = 'Defeated', [136] = 'Charmed', [137] = 'Charm failed', [139] = 'Found nothing', [153] = 'Steal failed', [244] = 'Mug failed' }
local STOPPED = { [16] = 'Interrupted', [29] = 'Paralyzed', [84] = 'Paralyzed', [106] = 'Intimidated' }
-- A job ability that the game sends as a weapon skill (Jump, Shield Bash...) has one of these messages.
local JA_MSG = Set(100, 102, 110, 119, 122, 127, 141, 156, 158, 306, 317, 318, 319, 320, 321, 322, 323, 324, 326, 522, 658)
local CHAINS = { 'Light', 'Darkness', 'Gravitation', 'Fragmentation', 'Distortion', 'Fusion', 'Compression', 'Liquefaction',
    'Induration', 'Reverberation', 'Transfixion', 'Scission', 'Detonation', 'Impaction' } -- 288 and up (damage), 385 and up (healed)
local WORE_OFF = Set(64, 204, 206, 350, 531) -- battle messages (0x029)

local START = { [7] = true, [8] = true, [9] = true }          -- TP move, spell, item
local ENDS = { [3] = 7, [11] = 7, [13] = 7, [4] = 8, [5] = 9 } -- the start each ending belongs to
local HANDLED = Set(3, 4, 5, 6, 7, 8, 9, 11, 13, 14, 15)
local INTERRUPT = 28787 -- in place of the start code when a cast, item or TP move is interrupted
local MOB = 0x01000000  -- server ids from here on are monsters, NPCs and pets; players are below

local H = { all = nil, dirty = false, saveAt = 0, pend = {}, foes = {}, last = {}, view = nil, rev = 0,
    fWho = nil, fSide = nil, fType = nil, fTarget = nil, fDate = 0, fMonth = nil, search = { '' } }

local saver = C.RowSaver('ability_log.lua')
local function Load() H.all = C.Load('ability_log.lua') or {} end
local function Save()
    if (H.all == nil) then return end
    C.Save('ability_log.lua', H.all)
    H.dirty = false
end

-- ----- names -----
local function Members() return info.battleWho.Members() end
local function NameOf(id)
    local m = Members()[id]
    return m and m.n or info.battleWho.NameOf(id)
end
local function BuffName(id)
    local ok, n = pcall(function() return C.Res():GetString('buffs.names', id) end)
    if (ok and type(n) == 'string' and n ~= '') then return (n:gsub('%z.*', '')) end
    return 'Effect #' .. tostring(id)
end
local LABEL = { [4] = 'Spell', [8] = 'Spell', [5] = 'Item', [9] = 'Item' }
local function ActionName(cat, id, msg)
    local ok, n = pcall(function()
        local res, name = C.Res(), info.battleWho.ResName
        if (cat == 4 or cat == 8) then return name(res:GetSpellById(id)) end
        if (cat == 5 or cat == 9) then return C.ItemName(id) end
        if (cat == 6 or cat == 13 or cat == 14 or cat == 15 or JA_MSG[msg]) then return name(res:GetAbilityById(id + 512)) end
        if (id < 256) then return name(res:GetAbilityById(id)) end
        return res:GetString('monsters.abilities', id - 256)
    end)
    if (ok and type(n) == 'string') then
        n = n:gsub('%z.*', '')
        if (n ~= '') then return n end
    end
    return (LABEL[cat] or 'Ability') .. ' #' .. tostring(id)
end
local function TypeOf(cat, actor, member, msg)
    if (LABEL[cat]) then return LABEL[cat] end
    if (actor >= MOB) then return member and 'Pet ability' or 'Monster ability' end
    if ((cat == 3 or cat == 7) and not JA_MSG[msg]) then return 'Weapon skill' end
    return 'Ability'
end

-- ----- what an action did to one target -----
local function ResultText(t)
    local out, dmg, heal, miss, stop = {}, 0, 0, 0, nil
    local function Put(s) for _, v in ipairs(out) do if (v == s) then return end end; out[#out + 1] = s end
    for _, r in ipairs(t.acts) do
        local m, v = r.msg, r.value or 0
        if (BURST[m]) then Put('Magic Burst!') end
        if (DAMAGE[m]) then dmg = dmg + v
        elseif (HEAL[m]) then heal = heal + v
        elseif (HP_DRAIN[m]) then Put(v .. ' HP drained')
        elseif (MP_DRAIN[m]) then Put(v .. ' MP drained')
        elseif (TP_DRAIN[m]) then Put(v .. ' TP drained')
        elseif (MP_HEAL[m]) then Put(v .. ' MP restored')
        elseif (TP_HEAL[m]) then Put(v .. ' TP restored')
        elseif (GAIN[m]) then Put('Gained ' .. BuffName(v))
        elseif (LOSE[m]) then Put('Removed ' .. BuffName(v))
        elseif (LOSE_N[m]) then Put(v .. (v == 1 and ' effect removed' or ' effects removed'))
        elseif (NO_EFFECT[m]) then Put('No effect')
        elseif (MISS[m]) then miss = miss + 1
        elseif (m == 420 or m == 424) then Put('Total ' .. v) -- Corsair rolls
        elseif (m == 426 or m == 427) then Put('Bust')
        elseif (m == 125) then Put('Stole ' .. (C.ItemName(v) or 'an item'))
        elseif (m == 129) then Put('Mugged ' .. v .. ' gil')
        elseif (TEXT[m]) then Put(TEXT[m])
        elseif (STOPPED[m]) then stop = STOPPED[m] end
        if (RESIST[m]) then Put('Resisted') end
        local am, av = r.addMsg, r.addValue or 0
        if (am ~= nil and am > 0) then
            if (CHAINS[am - 287]) then Put('Skillchain ' .. CHAINS[am - 287] .. ': ' .. av .. ' damage')
            elseif (CHAINS[am - 384]) then Put('Skillchain ' .. CHAINS[am - 384] .. ': ' .. av .. ' healed')
            elseif (am == 163 or am == 229) then Put('+' .. av .. ' damage')
            elseif (am == 160 or am == 164) then Put('Gained ' .. BuffName(av)) end
        end
    end
    if (miss > 0 and dmg == 0) then Put('Missed') end
    if (heal > 0) then table.insert(out, 1, heal .. ' HP restored') end
    if (dmg > 0) then table.insert(out, 1, dmg .. ' damage') end
    return table.concat(out, ', '), stop
end

info.battleText = { ActionName = ActionName, TypeOf = TypeOf, ResultText = ResultText } -- also used by im_combatlog.lua

-- All targets of an action: their names, the result (per name when it isn't the same for all), and
-- why it was stopped, if it was.
local function Targets(a)
    local names, texts, same, stop = {}, {}, true, nil
    for i, t in ipairs(a.targets) do
        local s, st = ResultText(t)
        names[i], texts[i], stop = NameOf(t.id), s, stop or st
        if (s ~= texts[1]) then same = false end
    end
    if (same) then return table.concat(names, ', '), texts[1] or '', stop end
    local parts = {}
    for i, n in ipairs(names) do if (texts[i] ~= '') then parts[#parts + 1] = n .. ': ' .. texts[i] end end
    return table.concat(names, ', '), table.concat(parts, '; '), stop
end

-- ----- rows -----
-- { t time, w who, p side (1-3 party, 0 enemy, 4 other player), k type, a action, g targets,
--   s how it ended (nil while it is going on), r result }
local function Add(me, row)
    if (H.all == nil) then Load() end
    local box = H.all[me] or { rows = {} }
    H.all[me] = box
    box.rows = box.rows or {}
    box.rows[#box.rows + 1] = row
    if (#box.rows > MAX_ROWS) then table.remove(box.rows, 1) end
    H.dirty, H.rev = true, H.rev + 1
    return row
end
local function Ended(actor, how)
    local p = H.pend[actor]
    if (p == nil) then return false end
    p.row.s = how
    H.pend[actor] = nil
    H.dirty, H.rev = true, H.rev + 1
    return true
end

-- Whose side the actor is on, or nil when it has nothing to do with you. Also remembers which
-- monsters are fighting your party.
local function Side(a)
    local m, now = Members(), os.clock()
    local who = m[a.actor]
    if (who ~= nil) then
        for _, t in ipairs(a.targets) do
            if (t.id >= MOB and m[t.id] == nil) then H.foes[t.id] = now end
        end
        return who.p, who.n
    end
    local onUs = false
    for _, t in ipairs(a.targets) do if (m[t.id] ~= nil) then onUs = true; break end end
    if (a.actor < MOB) then
        if (onUs) then return 4, NameOf(a.actor) end -- someone outside the party cured you...
        return nil
    end
    if (onUs) then H.foes[a.actor] = now end
    if (H.foes[a.actor] ~= nil and now - H.foes[a.actor] <= FOE_TIME) then return 0, NameOf(a.actor) end
    return nil
end

local function OnAction(data)
    local a = C.ParseAction(data)
    local side, name = Side(a)
    if (side == nil or not HANDLED[a.cat]) then return end
    local me = C.PlayerName()
    if (me == nil or me == '') then return end
    -- The game sends a packet again when the connection drops one.
    local now, last = os.clock(), H.last[a.actor]
    if (last ~= nil and last.d == data and now - last.t < 1.5) then return end
    H.last[a.actor] = { d = data, t = now }
    local first = a.targets[1] and a.targets[1].acts[1] or {}
    local member, pend = Members()[a.actor] ~= nil, H.pend[a.actor]

    if (START[a.cat]) then
        local id = first.value or 0
        local stopped = (a.param % 65536 == INTERRUPT) or (a.cat == 7 and (first.msg or 0) == 0)
            or (a.cat == 8 and (first.msg or 0) == 0 and pend ~= nil and pend.cat == 8 and pend.id == id)
        if (stopped) then
            if (pend ~= nil and pend.cat == a.cat) then Ended(a.actor, 'Interrupted') end
            return
        end
        local row = Add(me, { t = os.time(), w = name, p = side, k = TypeOf(a.cat, a.actor, member, first.msg),
            a = ActionName(a.cat, id, first.msg), g = (Targets(a)), r = '' })
        H.pend[a.actor] = { row = row, cat = a.cat, id = id, t = now }
        return
    end

    local g, r, stop = Targets(a)
    local mine = (pend ~= nil and pend.cat == ENDS[a.cat]) and pend or nil
    local row = mine and mine.row or { t = os.time(), w = name, p = side }
    -- A spell that ends with no spell number didn't go off: keep the name it started with.
    local none = (a.cat == 4 and a.param == 0)
    if (none and mine == nil) then return end
    if (not none) then row.a = ActionName(a.cat, a.param, first.msg) end
    row.k = TypeOf(a.cat, a.actor, member, first.msg)
    if (g ~= '') then row.g = g end
    row.r, row.s = r, stop or (none and 'Interrupted') or 'Finished'
    if (mine ~= nil) then H.pend[a.actor] = nil; H.dirty, H.rev = true, H.rev + 1 else Add(me, row) end
end

-- Battle messages: a cast that broke, and effects wearing off you, your party or the monsters you fight.
local function OnMessage(data)
    local actor, target, value = C.U32(data, 0x04), C.U32(data, 0x08), C.U32(data, 0x0C)
    local msg = C.U16(data, 0x18) % 32768
    if (STOPPED[msg]) then Ended(actor, STOPPED[msg]); return end
    if (not WORE_OFF[msg]) then return end
    local who, foe = Members()[target], H.foes[target]
    if (who == nil and (foe == nil or os.clock() - foe > FOE_TIME)) then return end
    local me = C.PlayerName()
    if (me == nil or me == '') then return end
    local now, last = os.clock(), H.last.msg
    if (last ~= nil and last.d == data and now - last.t < 1.5) then return end
    H.last.msg = { d = data, t = now }
    local n = NameOf(target)
    Add(me, { t = os.time(), w = n, p = who and who.p or 0, k = 'Effect', a = BuffName(value), g = n, s = 'Wore off', r = '' })
end

function M.packet_in(e)
    if (e.id == 0x00A) then H.pend, H.foes, H.last = {}, {}, {}; H.rev = H.rev + 1; return end -- zoned
    if ((e.id ~= 0x028 and e.id ~= 0x029) or not info.settings.Tab('History') or info.battleWho == nil) then return end
    -- e.data, not data_modified: other addons (SimpleLog) blank the messages there.
    if (e.id == 0x028) then OnAction(e.data) else OnMessage(e.data) end
end

function M.present()
    if (saver.Busy()) then
        if (saver.Step() == false) then H.dirty = true end -- try again next time
    elseif (H.dirty and os.clock() >= H.saveAt) then
        H.saveAt = os.clock() + 30 -- at most 30 seconds lost if the game closes or crashes
        if (saver.Start(H.all)) then H.dirty = false end
    end
end
function M.unload() if (H.dirty or saver.Busy()) then saver.Cancel(); pcall(Save) end end

-- ----- the page -----
local SIDES = { [0] = 'Enemy', [1] = 'My party', [2] = 'Party 2', [3] = 'Party 3', [4] = 'Other player' }
local COLS = { 'Date and time', 'Who', 'Side', 'Type', 'Action', 'Target', 'Outcome', 'Result' }
local BAD = { Interrupted = true, Paralyzed = true, Intimidated = true }

-- Still going on, or its ending was never seen (out of range, zoned, addon reloaded).
local function Outcome(r, live)
    if (r.s ~= nil) then return r.s end
    if (live[r]) then return (r.k == 'Spell') and 'Casting' or 'Started' end
    return 'Not seen'
end

-- The rows the filters let through and the choices for the dropdowns.
local function Build(char, gh)
    local rows = (char and H.all[char] and H.all[char].rows) or {}
    local v = { at = os.clock(), count = #rows, whos = {}, types = {}, targets = {}, months = {}, live = {}, shown = {} }
    for _, p in pairs(H.pend) do if (v.at - p.t <= PEND_TIME) then v.live[p.row] = true end end
    local q = H.search[1]:lower()
    for _, r in ipairs(rows) do
        if (r.w) then v.whos[r.w] = true end
        if (r.k) then v.types[r.k] = true end
        local hit = (H.fTarget == nil)
        for n in (r.g or ''):gmatch('[^,]+') do
            n = n:gsub('^%s+', '')
            v.targets[n] = true
            if (n == H.fTarget) then hit = true end
        end
        v.months[gh.MonthOf(r.t)] = true
        local ok = hit and (H.fWho == nil or r.w == H.fWho) and (H.fType == nil or r.k == H.fType)
            and (H.fSide == nil or SIDES[r.p] == H.fSide) and gh.DateOk(H, r.t or 0)
        if (ok and q ~= '') then
            ok = table.concat({ r.w or '', r.a or '', r.g or '', r.k or '', Outcome(r, v.live), r.r or '' }, ' '):lower():find(q, 1, true) ~= nil
        end
        if (ok) then v.shown[#v.shown + 1] = r end
    end
    v.total = #v.shown
    v.shown = gh.Newest(v.shown, 2000)
    return v
end
-- Worked out again when a filter or a row changed, and every 5 seconds ("Casting" runs out).
local function View(char, gh)
    return gh.View(H, { n = 8, char, H.fWho, H.fSide, H.fType, H.fTarget, H.fDate, H.fMonth, H.search[1] },
        H.rev .. ' ' .. math.floor(os.clock() / 5), function() return Build(char, gh) end)
end

function M.Draw()
    if (H.all == nil) then Load() end
    local char = info.HistChar and info.HistChar() or C.PlayerName()
    local gh = info.gilhist
    local v = View(char, gh)
    local LX = 110
    local function SetCombo(label, id, allLabel, set, cur)
        imgui.Text(label .. ':'); imgui.SameLine(info.Px(LX))
        local list = { { allLabel } }
        for _, s in ipairs(gh.SortedSet(set)) do list[#list + 1] = { s, s } end
        local p = gh.Combo(id, label, cur or allLabel, list)
        if (p) then return p[2] end
        return cur
    end
    local sides = {}
    for _, s in pairs(SIDES) do sides[s] = true end
    H.fWho = SetCombo('Who', '##abwho', 'Everyone', v.whos, H.fWho)
    H.fSide = SetCombo('Side', '##abside', 'All sides', sides, H.fSide)
    H.fType = SetCombo('Type', '##abtype', 'All types', v.types, H.fType)
    H.fTarget = SetCombo('Target', '##abtarget', 'All targets', v.targets, H.fTarget)
    imgui.Text('Date:'); imgui.SameLine(info.Px(LX))
    gh.DateCombo('##abdate', H, v.months)
    imgui.Text('Search:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##absearch', H.search, 64)
    imgui.SameLine(); imgui.TextDisabled('a name, spell, effect, interrupted...')
    if (imgui.Button('Clear filters##ab')) then
        H.fWho, H.fSide, H.fType, H.fTarget, H.fDate, H.fMonth, H.search[1] = nil, nil, nil, nil, 0, nil, ''
    end
    imgui.Separator()
    if (v.count == 0) then
        imgui.TextDisabled('Nothing saved yet. Spells, abilities, items and effects of your party / alliance and the monsters you fight are saved from now on while the addon runs.')
        info.EmptyTable('##abhist', 'abhist', COLS)
        return
    end
    v = View(char, gh) -- a filter may just have changed
    imgui.Text(string.format('%d actions', v.total))
    if (v.total > #v.shown) then imgui.SameLine(); imgui.TextDisabled('(the newest 2000 are listed)') end
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable, ImGuiTableFlags_SizingFixedFit or 0x2000) -- columns fit their text
    if (#v.shown == 0) then info.EmptyTable('##abhist', 'abhist', COLS)
    elseif (imgui.BeginTable('##abhist', #COLS, flags, { 0, -4 })) then
        imgui.TableSetupScrollFreeze(0, 1)
        for i, c in ipairs(COLS) do
            if (i == #COLS) then imgui.TableSetupColumn(c, ImGuiTableColumnFlags_WidthStretch or 0) else imgui.TableSetupColumn(c) end
        end
        local st = info.SortHeader('abhist', COLS)
        local shown = gh.Sorted(v, st, {
            function(r) return r.t or 0 end, function(r) return (r.w or ''):lower() end, function(r) return SIDES[r.p] or '' end,
            function(r) return r.k or '' end, function(r) return r.a or '' end, function(r) return (r.g or ''):lower() end,
            function(r) return Outcome(r, v.live) end, function(r) return r.r or '' end,
        })
        gh.DrawRows('abhist', shown, function(r)
            local how, g = Outcome(r, v.live), r.g or ''
            imgui.TableSetColumnIndex(0); imgui.Text(os.date('%Y-%m-%d %H:%M:%S', r.t or 0))
            imgui.TableSetColumnIndex(1); imgui.Text(r.w or '?')
            imgui.TableSetColumnIndex(2); imgui.Text(SIDES[r.p] or '')
            imgui.TableSetColumnIndex(3); imgui.Text(r.k or '')
            imgui.TableSetColumnIndex(4); imgui.Text(r.a or '')
            -- A long list of targets would push the result out of sight: the rest is in the tooltip.
            local cut = #g > 40
            imgui.TableSetColumnIndex(5); imgui.Text(cut and (g:sub(1, 38) .. '...') or g)
            if (cut and imgui.IsItemHovered()) then (C.DataTip or imgui.SetTooltip)((g:gsub(', ', '\n'))) end
            imgui.TableSetColumnIndex(6)
            if (BAD[how]) then imgui.TextColored({ 1.0, 0.5, 0.45, 1.0 }, how)
            elseif (how == 'Not seen') then imgui.TextDisabled(how)
            else imgui.Text(how) end
            imgui.TableSetColumnIndex(7); imgui.Text(r.r or '')
            if ((r.r or '') ~= '' and imgui.IsItemHovered()) then (C.DataTip or imgui.SetTooltip)((r.r:gsub('; ', '\n'))) end
        end)
        imgui.EndTable()
    end
end

info.historyViews = info.historyViews or {}
info.historyViews['Abilities'] = M.Draw
return M
end
