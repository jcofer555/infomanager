-- InfoManager: Nation Missions tab. Every San d'Oria, Bastok and Windurst mission in order, rank 1 to
-- rank 10, with what you have done, the one you are on, and each mission's walkthrough from the
-- HorizonXI wiki (log_guides.lua, the same pages the Missions tab opens).
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local GOLD, GREEN, ORANGE = { 1.0, 0.85, 0.4, 1 }, { 0.4, 1.0, 0.4, 1 }, { 1.0, 0.65, 0.1, 1 }
local NATIONS = {
    { key = 'sandoria', label = 'San d\'Oria' },
    { key = 'bastok',   label = 'Bastok' },
    { key = 'windurst', label = 'Windurst' },
}
-- { mission, its numbers in the game's log }. The numbers are the same for all three nations; 2-3 has
-- one for the mission itself (5) and four for its two journeys.
local ORDER = {
    { '1-1', 0 }, { '1-2', 1 }, { '1-3', 2 }, { '2-1', 3 }, { '2-2', 4 }, { '2-3', 5, 6, 7, 8, 9 },
    { '3-1', 10 }, { '3-2', 11 }, { '3-3', 12 }, { '4-1', 13 }, { '5-1', 14 }, { '5-2', 15 },
    { '6-1', 16 }, { '6-2', 17 }, { '7-1', 18 }, { '7-2', 19 }, { '8-1', 20 }, { '8-2', 21 },
    { '9-1', 22 }, { '9-2', 23 },
}
local START = 0 -- the "How missions work" page at the top of the list
-- S.sel is an index in ORDER (or START); S.auto is the character and nation it was picked for.
local S = { nation = nil, char = nil, sel = START, auto = nil, search = { '' }, page = nil, lines = {}, toTop = false }

local function Title(n, i) return NATIONS[n].label .. ' Mission ' .. ORDER[i][1] end
local function Name(n, i)
    local p = info.guides.Page(Title(n, i))
    return ORDER[i][1] .. '  ' .. ((p and p.n) or '')
end

-- 'done', 'current' or nil for each mission of ORDER, and which one is current.
local function Progress(d, n)
    local log = info.NationMissions(d, NATIONS[n].key)
    local st, cur, count, top = {}, nil, 0, log.cur or -1
    for id in pairs(log.done) do if (id < 24 and id > top) then top = id end end
    for i, m in ipairs(ORDER) do
        if (log.done[m[2]]) then st[i] = 'done' end
        -- 2-3 can't be skipped, so anything after it means it was finished.
        if (m[1] == '2-3' and top > 9) then st[i] = 'done' end
        for k = 2, #m do if (log.cur == m[k] and st[i] == nil) then st[i] = 'current'; cur = i end end
        if (st[i] == 'done') then count = count + 1 end
    end
    return st, cur, count, log
end

local function Select(i) S.sel = i; S.toTop = true end

-- Previous / Next inside a page: stay in this tab for nation missions, else the Walkthrough window.
local function GoTo(title)
    for n = 1, #NATIONS do
        for i = 1, #ORDER do
            if (Title(n, i) == title) then S.nation = n; S.auto = S.char .. n; Select(i); return end
        end
    end
    info.guides.Open(title, title)
end

local function Matches(n, i, q)
    if (q == '') then return true end
    if (Name(n, i):lower():find(q, 1, true)) then return true end
    local p = info.guides.Page(Title(n, i))
    return p ~= nil and p.b ~= nil and p.b:lower():find(q, 1, true) ~= nil
end

local function Line(text)
    imgui.Bullet(); imgui.SameLine()
    imgui.PushTextWrapPos(0); imgui.Text(text); imgui.PopTextWrapPos()
end

local function DrawStart(n)
    imgui.TextColored(GOLD, NATIONS[n].label .. ' missions: how they work')
    imgui.Separator()
    Line('Missions raise your rank from 1 to 10. You can only do the missions of the nation you belong to.')
    Line('Take a mission from one of your nation\'s gate guards, unless its page says to start somewhere else (Start).')
    Line('Later missions need Rank Points. You get them from finishing missions, or by trading crystals to a Conquest Overseer in your nation or in Jeuno.')
    Line('Light and Dark Crystals give twice as many Rank Points as other crystals. Once the bar is full, the extra turns into Conquest Points.')
    Line('Mission 4-1 (Magicite) and the Fei\'Yin fight in 5-1 are the same for all three nations.')
    imgui.Spacing()
    imgui.TextColored(GOLD, 'What each rank gives')
    imgui.Separator()
    for i = 1, #ORDER do
        local p = info.guides.Page(Title(n, i))
        for _, f in ipairs((p and p.h) or {}) do
            if (f[1] == 'Rewards' and f[2]:match('Rank %d')) then Line(Name(n, i) .. ': ' .. f[2]) end
        end
    end
    imgui.Spacing()
    imgui.TextDisabled('From the HorizonXI wiki (CC BY-SA 4.0).')
end

local function DrawList(n, st)
    local q = S.search[1]:lower()
    if (imgui.Selectable('How missions work##nm0', S.sel == START)) then Select(START) end
    local rank, shown = nil, 0
    for i, m in ipairs(ORDER) do
        if (Matches(n, i, q)) then
            shown = shown + 1
            local r = m[1]:sub(1, 1)
            if (r ~= rank) then rank = r; imgui.Spacing(); imgui.TextColored(GOLD, 'Rank ' .. r) end
            local col = (st[i] == 'done' and GREEN) or (st[i] == 'current' and ORANGE) or nil
            if (col) then imgui.PushStyleColor(ImGuiCol_Text, col) end
            if (imgui.Selectable(Name(n, i) .. '##nm' .. i, S.sel == i)) then Select(i) end
            if (col) then imgui.PopStyleColor(1) end
            if (st[i] and imgui.IsItemHovered()) then imgui.SetTooltip(st[i] == 'done' and 'Completed' or 'You are on this mission') end
        end
    end
    if (shown == 0) then imgui.TextDisabled('No matches.') end
end

local function DrawMission(d, n)
    if (S.toTop) then S.toTop = false; imgui.SetScrollY(0) end
    if (S.sel == START) then DrawStart(n); return end
    local title = Title(n, S.sel)
    if (info.guides.Page(title) == nil) then
        imgui.TextWrapped('No walkthrough for ' .. title .. ' in log_guides.lua.')
        return
    end
    if (S.page ~= title) then S.page, S.lines = title, info.guides.PageLines(title) end
    info.guides.DrawPage(d, title, S.lines, GoTo)
end

local function Draw(d)
    -- Another character: back to their own nation.
    local char = info.HistChar() or ''
    if (S.char ~= char) then S.char, S.nation, S.auto = char, nil, nil end
    if (S.nation == nil) then
        S.nation = 1
        local home = info.NationMissions(d, 'sandoria').home
        for i, x in ipairs(NATIONS) do if (x.key == home) then S.nation = i end end
    end
    imgui.Text('Nation:'); imgui.SameLine(info.Px(90))
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('##nmnation', NATIONS[S.nation].label)) then
        for i, x in ipairs(NATIONS) do
            if (imgui.Selectable(x.label .. '##nmn' .. i, i == S.nation)) then S.nation = i end
        end
        imgui.EndCombo()
    end
    local n = S.nation
    local st, cur, count, log = Progress(d, n)
    -- First look at a nation: open the mission you are on, else the start page.
    if (S.auto ~= char .. n) then S.auto = char .. n; Select(cur or START) end
    imgui.Text('Search:'); imgui.SameLine(info.Px(90))
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##nmsearch', S.search, 64)
    imgui.SameLine(); imgui.TextDisabled('names and steps')
    if (not log.known) then
        imgui.TextDisabled('No mission log yet: open Main Menu > Missions on this character, or zone.')
    else
        imgui.Text('Completed ' .. count .. ' of ' .. #ORDER .. '.')
        if (cur) then
            imgui.SameLine(); imgui.TextColored(ORANGE, 'On ' .. Name(n, cur))
            imgui.SameLine()
            if (imgui.SmallButton('Show it##nmcur')) then Select(cur) end
        elseif (log.home ~= nil and log.home ~= NATIONS[n].key) then
            imgui.SameLine(); imgui.TextDisabled('Not this character\'s nation.')
        end
    end
    imgui.Separator()
    -- List on the left, walkthrough on the right; one above the other in a narrow window.
    local w = imgui.GetContentRegionAvail()
    if (type(w) == 'table') then w = w.x or w[1] end
    local wide = (tonumber(w) or 0) >= info.Px(560)
    if (info.BeginChild('##nmlist', wide and { info.Px(250), 0 } or { 0, info.Px(170) }, true)) then DrawList(n, st) end
    imgui.EndChild()
    if (wide) then imgui.SameLine() end
    if (info.BeginChild('##nmpage', { 0, 0 }, true)) then DrawMission(d, S.nation) end
    imgui.EndChild()
end

M.tabs = { { name = 'Nation Missions', draw = Draw } }
return M
end
