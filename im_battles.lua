-- InfoManager: Battlefields tab (BCNM / KSNM details from the HorizonXI wiki) with a "who drops
-- this item" search and owned markers on the rewards, and the HAAP tab (Horizon Adventuring
-- Assistance Program: which fights give HAAP points, whether you can earn them, your point total).
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

-- ----- Battlefields -----
local B = { data = nil, err = nil, search = { '' }, item = { '' }, kind = 1, sel = nil, owned = { false } }
local function Data()
    if (B.data == nil and B.err == nil) then
        B.data = C.LoadData('battles_data.lua')
        if (B.data == nil) then B.err = 'battles_data.lua was not found next to infomanager.lua.' end
    end
    return B.data
end
local function Drops(b, q)
    for _, g in ipairs(b.loot or {}) do
        for _, it in ipairs(g.i) do
            if (it[1]:lower():find(q, 1, true)) then return it[1] end
        end
    end
    return nil
end
local function OwnedLine(name)
    local it = C.ItemByName(name)
    if (it == nil) then return nil end
    return C.OwnedText(it.Id)
end
-- The "Item tooltips" option on this tab (on by default), saved with the window settings.
local function TipsOn() return not (info.windowSettings and info.windowSettings.battleTips == false) end
local function DrawDetails(b)
    imgui.Text(b.n)
    imgui.TextDisabled(string.format('%s  |  %s  |  Level %s  |  %s members  |  %s  |  Entry: %s', b.type, b.zone,
        b.lvl ~= '' and b.lvl or 'none', b.mem, b.time, b.orb))
    if (#(b.mobs or {}) > 0) then imgui.TextWrapped('Enemies: ' .. table.concat(b.mobs, ', ')) end
    imgui.Separator()
    if (#(b.loot or {}) == 0) then imgui.TextDisabled('No reward list on the wiki.') end
    for gi, g in ipairs(b.loot or {}) do
        imgui.Text(g.k ~= '' and g.k or 'Rewards')
        imgui.Indent(12)
        for _, it in ipairs(g.i) do
            local own = OwnedLine(it[1])
            local over = C.HoverLine()
            if (own) then C.Green(it[1]) else imgui.Text(it[1]) end
            if (it[2] ~= '') then imgui.SameLine(); imgui.TextDisabled(it[2]) end
            if (own) then imgui.SameLine(); C.Green('(have: ' .. own .. ')') end
            if (over and TipsOn() and info.ItemTooltip ~= nil) then
                local item = C.ItemByName(it[1])
                if (item ~= nil) then pcall(info.ItemTooltip, item.Id, it[1]) end
            end
        end
        imgui.Unindent(12)
    end
    imgui.TextDisabled('Green = you (or one of your characters) already have it. Data: HorizonXI wiki, CC BY-SA 4.0.')
end
local function DrawBattles()
    local data = Data()
    if (data == nil) then imgui.TextColored({ 1, 0.4, 0.4, 1 }, B.err); return end
    B.kind = C.Combo('Type##bfkind', B.kind, { 'All', 'BCNM', 'KSNM' }, 90)
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(160))
    imgui.InputText('Name / zone##bfsearch', B.search, 64)
    imgui.SetNextItemWidth(info.Px(200))
    imgui.InputText('Drops item##bfitem', B.item, 64)
    C.Tip('Type part of an item name to list the battles that can drop it.')
    imgui.SameLine()
    imgui.Checkbox('Only ones with rewards I have##bfown', B.owned)
    local tv = { TipsOn() }
    if (imgui.Checkbox('Item tooltips##bftips', tv)) then
        info.windowSettings = info.windowSettings or {}
        info.windowSettings.battleTips = (not tv[1]) and false or nil
        info.SaveWindowSettings()
    end
    C.Tip('Hover a reward to see the item: its description, stats, level and jobs.')
    local q = B.search[1]:lower()
    local iq = B.item[1]:lower()
    local kinds = { nil, 'BCNM', 'KSNM' }
    local w = imgui.GetWindowWidth()
    if (info.BeginChild('##bflist', { math.max(w * 0.42, 200), 0 }, true)) then
        for i, b in ipairs(data) do
            local ok = (kinds[B.kind] == nil or b.type == kinds[B.kind])
                and (q == '' or b.n:lower():find(q, 1, true) or b.zone:lower():find(q, 1, true))
            local hit = nil
            if (ok and iq ~= '') then hit = Drops(b, iq); ok = hit ~= nil end
            if (ok and B.owned[1]) then
                local any = false
                for _, g in ipairs(b.loot or {}) do for _, it in ipairs(g.i) do if (not any and OwnedLine(it[1])) then any = true end end end
                ok = any
            end
            if (ok) then
                local label = string.format('%s  (%s %s)', b.n, b.type, b.lvl ~= '' and ('Lv' .. b.lvl) or '')
                if (imgui.Selectable(label .. '##bf' .. i, B.sel == i)) then B.sel = i end
                if (hit) then imgui.SameLine(); imgui.TextDisabled('- ' .. hit) end
            end
        end
    end
    imgui.EndChild()
    imgui.SameLine()
    if (info.BeginChild('##bfdetail', { 0, 0 }, true)) then
        if (B.sel and data[B.sel]) then DrawDetails(data[B.sel]) else imgui.TextDisabled('Pick a battle on the left.') end
    end
    imgui.EndChild()
end

-- ----- HAAP -----
-- need: how to tell you have done it yourself (you earn points helping people who haven't).
--   rank = N        your nation rank is at least N
--   mission = name  that mission is completed (name as in the mission log)
--   cop = id        Chains of Promathia progress is past that mission id
--   quest = name    that quest is completed
local HAAP = {
    { 'Nation Missions', {
        { 'City Mission 2-3 (dragon fight)', 2, { rank = 3 } },
        { 'City Mission 5-1', 2, { rank = 6, alt = 'Rank 5 with 5-1 done also counts' } },
        { 'City Mission 5-2', 2, { rank = 6 } },
        { 'City Mission 6-2 (Windurst)', 2, { rank = 7 } },
        { 'City Mission 7-2 (Bastok, San d\'Oria)', 2, { rank = 8 } },
        { 'City Mission 9-2', 4, { rank = 10 } },
    } },
    { 'Zilart Missions', {
        { 'ZM 4 The Temple of Uggalepih', 2, { mission = 'The Temple of Uggalepih' } },
        { 'ZM 6 Through the Quicksand Caves', 2, { mission = 'Through the Quicksand Caves' } },
        { 'ZM 8 Return to Delkfutt\'s Tower', 2, { mission = 'Return to Delkfutts Tower' } },
        { 'ZM 14 Ark Angels', '5 (1 per fight)', { mission = 'Ark Angels' } },
        { 'ZM 16 The Celestial Nexus', 4, { mission = 'The Celestial Nexus' } },
    } },
    { 'Chains of Promathia', {
        { 'CoP 1-3 The Mothercrystals (each Promyvion)', '4 + 1500 xp each', { cop = 128 } },
        { 'CoP 2-5 Ancient Vows', 4, { cop = 248 } },
        { 'CoP 3-5 Darkness Named', '2 + 1000 xp', { cop = 358 } },
        { 'CoP 4-2 The Savage', '2 + 1500 xp', { cop = 418 } },
        { 'CoP 5-2 Desires of Emptiness (final fight)', 6, { cop = 518 } },
        { 'CoP 5-3 Ulmia\'s Path (Head Wind + Flames for the Dead)', '2 + 2', { cop = 530 } },
        { 'CoP 5-3 Louverance\'s Path (Past Sins)', 2, { cop = 530 } },
        { 'CoP 6-4 One to Be Feared', '2 + 1500 xp', { cop = 638 } },
        { 'CoP 7-5 The Warrior\'s Path', 2, { cop = 748 } },
        { 'CoP 8-3 When Angels Fall', 4, { cop = 828 } },
        { 'CoP 8-4 Dawn', 2, { cop = 840 } },
    } },
    { 'Quests', {
        { 'Apocalypse Nigh', 4, { quest = 'Apocalypse Nigh' } },
        { 'Divine Might', 6, { quest = 'Divine Might' } },
        { 'Storms of Fate', 6, { quest = 'Storms of Fate' } },
        { 'Tango with a Tracker', 2, { quest = 'Tango with a Tracker' } },
        { 'The Holy Crest (DRG unlock)', 1, { quest = 'The Holy Crest' } },
        { 'SMN AF1 The Puppet Master', 1, { quest = 'The Puppet Master' } },
        { 'SMN AF2 Class Reunion', 2, { quest = 'Class Reunion' } },
        { 'SMN AF3 Carbuncle Debacle', '4 (2 per fight)', { quest = 'Carbuncle Debacle' } },
        { 'SAM AF3 A Thief in Norg!?', 2, { quest = 'A Thief in Norg' } },
    } },
}
local H = C.Load('haap.lua') or {}
local function SaveH() C.Save('haap.lua', H) end
local function Squash(s) return (s or ''):lower():gsub('[^%a]', '') end

local function Eligible(d, need, quests, missions, cop)
    if (need.rank) then
        local r = d and d.rank and tonumber(d.rank.rank) or 0
        if (r == 0) then return nil end
        return r >= need.rank
    end
    if (need.cop) then
        if (cop == nil) then return nil end
        return cop > need.cop
    end
    local map = need.quest and quests or missions
    local want = Squash(need.quest or need.mission)
    if (next(map) == nil) then return nil end
    for n, st in pairs(map) do
        if (Squash(n) == want) then return st == 'done' end
    end
    return false
end

-- HAAP.I rewards and their point prices (HorizonXI wiki, HAAP.I page). The mounts are left out:
-- they aren't inventory items we can count.
local HAAP_SHOP = {
    { "Beastmen's Seal", 1 }, { "Kindred's Seal", 2 }, { "Ginuva's Theory", 1 }, { 'Schultz Stratagems', 2 },
    { 'Dragon Chronicles', 2 }, { "Miratete's Memoirs", 4 }, { 'Aern Axe II', 250 }, { 'Aern Spear II', 250 },
    { 'Aern Dagger II', 250 }, { 'Aern Staff II', 250 }, { 'Aern Sword II', 250 }, { 'Carbie Cap', 1500 },
}
-- After HAAP.I tells you your total, watch the inventory for 1 minute (talking to HAAP.I again or buying starts it over): each reward that shows up
-- takes its price off your points.
local shop = { untilT = 0, counts = nil, checkAt = 0, ids = nil }
local function ShopIds()
    if (shop.ids ~= nil) then return shop.ids end
    local ids = {}
    for _, r in ipairs(HAAP_SHOP) do
        local it = C.ItemByName(r[1])
        if (it ~= nil) then ids[it.Id] = r end
    end
    shop.ids = ids
    return ids
end
local function ShopCounts()
    local ids, out = ShopIds(), {}
    local ok = pcall(function()
        local inv = C.Mem():GetInventory()
        for j = 0, inv:GetContainerCountMax(0) do
            local e = inv:GetContainerItem(0, j)
            if (e ~= nil and ids[e.Id] ~= nil) then
                out[e.Id] = (out[e.Id] or 0) + ((e.Count ~= nil and e.Count > 0) and e.Count or 1)
            end
        end
    end)
    return ok and out or nil
end
local function ShopStart()
    shop.counts = ShopCounts()
    shop.untilT = os.clock() + 60
end
M.present = function()
    if (not info.settings.Tab('HAAP')) then shop.counts = nil; return end
    if (shop.counts == nil or os.clock() > shop.untilT or os.clock() - shop.checkAt < 1) then return end
    shop.checkAt = os.clock()
    if (not C.InGame()) then shop.counts = nil; return end
    local now = ShopCounts()
    if (now == nil) then return end
    local me = C.PlayerName()
    local spent, bought = 0, {}
    for id, r in pairs(ShopIds()) do
        local d = (now[id] or 0) - (shop.counts[id] or 0)
        if (d > 0) then
            spent = spent + d * r[2]
            bought[#bought + 1] = (d > 1) and (d .. ' ' .. r[1]) or r[1]
        end
    end
    shop.counts = now
    if (spent == 0 or me == nil or H[me] == nil or H[me].points == nil) then return end
    local old = H[me].points
    H[me].points = math.max(0, old - spent)
    H[me].seen = os.time()
    SaveH()
    ctx.say(string.format('HAAP points updated: %d (was %d, bought %s for %d).', H[me].points, old, table.concat(bought, ', '), spent))
    shop.untilT = os.clock() + 60 -- a purchase starts the minute over too
end

M.text_in = function(e)
    if (not info.settings.Tab('HAAP')) then return end
    if (info.ChatModes[(e.mode or 0) % 256]) then return end -- players talking
    local line = C.CleanText(e.message_modified or e.message or '')
    -- Talking to HAAP.I in Selbina: "HAAP.I : You currently have 4 Points!" is your total.
    local total = line:find('HAAP', 1, true) and line:match('[Yy]ou currently have%s+(%d[%d,]*)%s+[Pp]oints?')
    if (total ~= nil) then
        local me = C.PlayerName()
        total = tonumber((total:gsub(',', '')))
        if (me == nil or total == nil) then return end
        H[me] = H[me] or {}
        local old = H[me].points
        H[me].points, H[me].seen = total, os.time()
        SaveH()
        -- Shown only in your own chat log (not sent anywhere).
        if (old == nil or old == total) then
            ctx.say(string.format('HAAP points updated: %d.', total))
        else
            ctx.say(string.format('HAAP points updated: %d (was %d).', total, old))
        end
        ShopStart()
        return
    end
    local n = line:match('(%d[%d,]*)%s+HAAP [Pp]oints?') or line:match('HAAP [Pp]oints?[^%d]*(%d[%d,]*)')
    if (n == nil) then return end
    n = tonumber((n:gsub(',', '')))
    local me = C.PlayerName()
    if (n == nil or me == nil) then return end
    H[me] = H[me] or {}
    local low = line:lower()
    if (low:find('earn') or low:find('obtain') or low:find('receive') or low:find('award')) then
        if (H[me].points ~= nil and not low:find('total') and not low:find('you have%s+%d')) then H[me].points = H[me].points + n end
        H[me].last = os.time()
    else
        H[me].points = n
        H[me].seen = os.time()
    end
    SaveH()
end

local function DrawHaap(d)
    local me = ctx.selected and ctx.selected() or C.PlayerName()
    H[me or '?'] = H[me or '?'] or {}
    local h = H[me or '?']
    imgui.TextWrapped('HAAP points are earned by helping someone who has NOT done the fight yet, after you have done it yourself. Spend them with HAAP.I in Selbina (H-8).')
    imgui.Text('HAAP points: ')
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(80))
    local pv = { h.points or 0 }
    if (imgui.InputInt('##haappts', pv)) then h.points = math.max(0, pv[1]); h.seen = os.time(); SaveH() end
    imgui.SameLine()
    imgui.TextDisabled(h.seen and ('updated ' .. os.date('%m/%d %H:%M', h.seen)) or 'talk to HAAP.I to read your total, or type it')
    local quests = info.LogStatusMap and info.LogStatusMap(d, 'quests') or {}
    local missions, cop = {}, nil
    if (info.LogStatusMap) then missions, cop = info.LogStatusMap(d, 'missions') end
    -- Every section's table uses the same column widths (the widest text in any section), so the
    -- columns line up from one section to the next.
    local w1, w2 = C.TextW('Fight'), C.TextW('HAAP')
    for _, grp in ipairs(HAAP) do
        for _, row in ipairs(grp[2]) do w1, w2 = math.max(w1, C.TextW(row[1])), math.max(w2, C.TextW(tostring(row[2]))) end
    end
    for gi, grp in ipairs(HAAP) do
        if (imgui.CollapsingHeader(grp[1] .. '##haapg' .. gi, ImGuiTreeNodeFlags_DefaultOpen)) then
            if (imgui.BeginTable('##haapt' .. gi, 3, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
                imgui.TableSetupColumn('Fight', ImGuiTableColumnFlags_WidthFixed, w1)
                imgui.TableSetupColumn('HAAP', ImGuiTableColumnFlags_WidthFixed, w2)
                imgui.TableSetupColumn('Can you earn it?', ImGuiTableColumnFlags_WidthStretch or 0)
                local rows = {}
                for ri, row in ipairs(grp[2]) do rows[ri] = row end
                info.SortRows(rows, info.SortHeader('haapt' .. gi, { 'Fight', 'HAAP', 'Can you earn it?' }), {
                    function(r) return r[1] end, function(r) return tonumber(r[2]) or r[2] end,
                    function(r)
                        local ok = Eligible(d, r[3], quests, missions, cop)
                        if (ok == true) then return 1 elseif (ok == false) then return 2 end
                        return 3
                    end })
                for _, row in ipairs(rows) do
                    imgui.TableNextRow()
                    imgui.TableNextColumn(); imgui.Text(row[1])
                    imgui.TableNextColumn(); imgui.Text(tostring(row[2]))
                    imgui.TableNextColumn()
                    local ok = Eligible(d, row[3], quests, missions, cop)
                    if (ok == true) then C.Green('Yes (you have done it)')
                    elseif (ok == false) then C.Orange('Not yet: finish it yourself first')
                    else imgui.TextDisabled('Unknown (open your quest / mission log or check rank)') end
                    if (row[3].alt) then C.Tip(row[3].alt) end
                end
                imgui.EndTable()
            end
        end
    end
    imgui.TextDisabled('List from the HorizonXI wiki (Horizon Adventuring Assistance Program).')
end

M.tabs = { { name = 'Battlefields', draw = DrawBattles }, { name = 'HAAP', draw = DrawHaap } }
return M
end
