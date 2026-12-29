-- InfoManager: the Quests tab (info.DrawQuests), laid out like the Missions tab: your quest log by area with
-- what you have done and are on, Mark done, and each quest's walkthrough from the HorizonXI wiki (log_guides.lua)
-- next to the list. Every quest with a wiki page is listed, started or not.
return function(info, ctx)
local imgui = require('imgui')
local M = {}

local GOLD, GREEN, ORANGE = { 1.0, 0.85, 0.4, 1 }, { 0.4, 1.0, 0.4, 1 }, { 1.0, 0.65, 0.1, 1 }
local STATUS = { 'All', 'Current', 'Completed', 'Not started' }
-- S.area: an area's key, or nil for all of them. S.sel: the quest being read, '<area key>_<number in the log>'.
local S = { char = nil, area = nil, status = 1, search = { '' }, sel = nil, title = nil, lines = {}, toTop = false,
    d = nil, at = nil, list = {} }

-- info.QuestList, read again once a second.
local function List(d)
    if (S.d ~= d or S.at == nil or math.abs(os.clock() - S.at) > 1) then S.d, S.at, S.list = d, os.clock(), info.QuestList(d) end
    return S.list
end

local function Id(a, q) return a.key .. '_' .. q.id end
local function Select(a, q)
    S.sel, S.toTop = Id(a, q), true
    if (S.area ~= nil) then S.area = a.key end
end

-- Shows a wiki page's quest in this tab (the area being read first); false if it isn't listed here.
local function Show(d, title)
    local fa, fq
    for _, a in ipairs(List(d)) do
        for _, q in ipairs(a.quests) do
            if (q.title == title and (fq == nil or (S.sel or ''):match('^[^_]*') == a.key)) then fa, fq = a, q end
        end
    end
    if (fq == nil) then return false end
    Select(fa, fq)
    return true
end

local lower = {} -- page title -> its fields and steps in lowercase, for the search
local function Matches(q, text)
    if (S.status == 2 and not q.current) or (S.status == 3 and not q.done) or (S.status == 4 and (q.current or q.done)) then return false end
    if (text == '' or q.label:lower():find(text, 1, true)) then return true end
    if (q.title == nil) then return false end
    if (lower[q.title] == nil) then
        local p = info.guides.Page(q.title) or {}
        local t = { p.b or '' }
        for _, f in ipairs(p.h or {}) do t[#t + 1] = f[2] end
        lower[q.title] = table.concat(t, '\n'):lower()
    end
    return lower[q.title]:find(text, 1, true) ~= nil
end

local function DrawList(d)
    local text, shown = S.search[1]:lower(), 0
    for _, a in ipairs(List(d)) do
        local header = false
        for _, q in ipairs((S.area == nil or S.area == a.key) and a.quests or {}) do
            if (Matches(q, text)) then
                shown = shown + 1
                if (not header) then
                    header = true
                    if (shown > 1) then imgui.Spacing() end
                    imgui.TextColored(GOLD, a.label .. ' (' .. a.done .. ' of ' .. #a.quests .. ')')
                    imgui.Separator()
                end
                local col = (q.current and ORANGE) or (q.done and GREEN) or nil
                if (col) then imgui.PushStyleColor(ImGuiCol_Text, col) end
                if (imgui.Selectable(q.label .. '##qu' .. Id(a, q), S.sel == Id(a, q))) then Select(a, q) end
                if (col) then imgui.PopStyleColor(1) end
                if (col and imgui.IsItemHovered()) then
                    imgui.SetTooltip(q.current and 'You are on this quest' or q.marked and 'Completed (marked)' or 'Completed')
                end
            end
        end
    end
    if (shown == 0) then imgui.TextDisabled(text ~= '' and 'No matches.' or 'Nothing to show for this filter.') end
end

local function DrawQuest(d)
    if (S.toTop) then S.toTop = false; imgui.SetScrollY(0) end
    local area, quest
    for _, a in ipairs(List(d)) do
        for _, q in ipairs(a.quests) do if (Id(a, q) == S.sel) then area, quest = a, q end end
    end
    if (quest == nil) then imgui.TextWrapped('Click a quest in the list to read its walkthrough.'); return end
    if (quest.current) then imgui.TextColored(ORANGE, quest.done and 'Current (completed before)' or 'Current')
    elseif (quest.done) then imgui.TextColored(GREEN, quest.marked and 'Completed (marked)' or 'Completed')
    else imgui.TextDisabled('Not started') end
    -- For quests done before the addon could see the log.
    if (not quest.done or quest.marked) then
        imgui.SameLine()
        if (imgui.SmallButton((quest.marked and 'Unmark' or 'Mark done') .. '##qumark')) then
            info.MarkLog(d, 'quests', area.key, { quest.id }, not quest.marked)
            S.at = nil
        end
    end
    imgui.Separator()
    if (quest.title == nil) then
        imgui.TextColored(GOLD, quest.label)
        imgui.TextWrapped('No HorizonXI wiki walkthrough found for this quest.')
        return
    end
    if (S.title ~= quest.title) then S.title, S.lines = quest.title, info.guides.PageLines(quest.title) end
    -- Previous / Next: pages that aren't in this list (missions) open in the Walkthrough window.
    info.guides.DrawPage(d, quest.title, S.lines, function(t) if (not Show(d, t)) then info.guides.Open(t, t) end end)
end

local function Draw(d)
    local list = List(d)
    -- Another character: open the first quest they are on.
    local char = info.HistChar() or ''
    if (S.char ~= char) then
        S.char, S.sel = char, nil
        for _, a in ipairs(list) do
            for _, q in ipairs((S.area == nil or S.area == a.key) and a.quests or {}) do
                if (q.current and S.sel == nil) then Select(a, q) end
            end
        end
    end
    -- A quest clicked in the Key item window.
    local jump = info.guides.TakePage('quests')
    if (jump ~= nil and Show(d, jump)) then S.status, S.search[1] = 1, '' end

    local LX = 110
    imgui.Text('Status:'); imgui.SameLine(info.Px(LX)); imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('##qustatus', STATUS[S.status])) then
        for i, x in ipairs(STATUS) do
            if (imgui.Selectable(x .. '##qus' .. i, i == S.status)) then S.status = i end
        end
        imgui.EndCombo()
    end
    local label, done, total = 'All', 0, 0
    for _, a in ipairs(list) do
        if (S.area == a.key) then label = a.label end
        if (S.area == nil or S.area == a.key) then done, total = done + a.done, total + #a.quests end
    end
    imgui.Text('Nation / Area:'); imgui.SameLine(info.Px(LX)); imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('##quarea', label)) then
        if (imgui.Selectable('All##qua', S.area == nil)) then S.area = nil end
        for _, a in ipairs(list) do
            if (imgui.Selectable(a.label .. '##qua' .. a.key, S.area == a.key)) then S.area = a.key end
        end
        imgui.EndCombo()
    end
    imgui.Text('Search:'); imgui.SameLine(info.Px(LX)); imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##qusearch', S.search, 64)
    imgui.SameLine(); imgui.TextDisabled('names, places, rewards and steps')
    if (not list.known) then
        imgui.TextDisabled('No quest log yet: open Main Menu > Quests on this character, or zone.')
    else
        imgui.Text('Completed ' .. done .. ' of ' .. total .. '.')
    end
    imgui.Separator()
    -- List on the left, walkthrough on the right; one above the other in a narrow window.
    local w = imgui.GetContentRegionAvail()
    if (type(w) == 'table') then w = w.x or w[1] end
    local wide = (tonumber(w) or 0) >= info.Px(560)
    if (info.BeginChild('##qulist', wide and { info.Px(250), 0 } or { 0, info.Px(170) }, true)) then DrawList(d) end
    imgui.EndChild()
    if (wide) then imgui.SameLine() end
    if (info.BeginChild('##qupage', { 0, 0 }, true)) then DrawQuest(d) end
    imgui.EndChild()
end

info.DrawQuests = Draw -- the Quests tab in infomanager.lua
return M
end
