-- InfoManager: the Missions tab (info.DrawMissions). The San d'Oria, Bastok and Windurst missions and the Rise of
-- the Zilart, Chains of Promathia and Treasures of Aht Urhgan missions, in order, with what you have done, the one
-- you are on, Mark done, and each mission's walkthrough from the HorizonXI wiki (log_guides.lua).
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local GOLD, GREEN, ORANGE, BLUE = { 1.0, 0.85, 0.4, 1 }, { 0.4, 1.0, 0.4, 1 }, { 1.0, 0.65, 0.1, 1 }, { 0.55, 0.8, 1.0, 1 }

-- LINES: every mission line. items = its missions in order: { no (shown number), title (wiki page), group (gold
-- heading above it), ids (its numbers in the game's log), quest = { area, id } (a quest, not a mission),
-- side (a part of the mission above it) }. Quests and parts don't count in "Completed x of y".
local LINES = {}

-- The numbers are the same for all three nations; 2-3 has one for the mission itself (5) and four for its journeys.
local NATION = {
    { '1-1', 0 }, { '1-2', 1 }, { '1-3', 2 }, { '2-1', 3 }, { '2-2', 4 }, { '2-3', 5, 6, 7, 8, 9 },
    { '3-1', 10 }, { '3-2', 11 }, { '3-3', 12 }, { '4-1', 13 }, { '5-1', 14 }, { '5-2', 15 },
    { '6-1', 16 }, { '6-2', 17 }, { '7-1', 18 }, { '7-2', 19 }, { '8-1', 20 }, { '8-2', 21 },
    { '9-1', 22 }, { '9-2', 23 },
}
for _, n in ipairs({ { 'sandoria', 'San d\'Oria' }, { 'bastok', 'Bastok' }, { 'windurst', 'Windurst' } }) do
    local items = {}
    for _, m in ipairs(NATION) do
        local ids = {}
        for k = 2, #m do ids[#ids + 1] = m[k] end
        items[#items + 1] = { no = m[1], title = n[2] .. ' Mission ' .. m[1], group = 'Rank ' .. m[1]:sub(1, 1), ids = ids }
    end
    LINES[#LINES + 1] = { key = n[1], label = n[2], nation = true, items = items, intro = {
        'Missions raise your rank from 1 to 10. You can only do the missions of the nation you belong to.',
        'Take a mission from one of your nation\'s gate guards, unless its page says to start somewhere else (Start).',
        'Later missions need Rank Points. You get them from finishing missions, or by trading crystals to a Conquest Overseer in your nation or in Jeuno.',
        'Light and Dark Crystals give twice as many Rank Points as other crystals. Once the bar is full, the extra turns into Conquest Points.',
        'Mission 4-1 (Magicite) and the Fei\'Yin fight in 5-1 are the same for all three nations.',
    } }
end

-- The quests that finish the Zilart and Promathia stories, then The Last Verse.
local function AddEpilogue(items, no, id)
    for _, q in ipairs({ { 'Storms of Fate', 86 }, { 'Shadows of the Departed', 88 }, { 'Apocalypse Nigh', 89 } }) do
        items[#items + 1] = { no = 'Quest', title = q[1], group = 'Epilogue', quest = { 'jeuno', q[2] } }
    end
    items[#items + 1] = { no = no, title = 'The Last Verse', group = 'Epilogue', ids = { id } }
end

local zilart = {}
for i, id in ipairs({ 0, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 23, 24, 26, 27, 28, 30 }) do
    zilart[i] = { no = tostring(i), title = 'Zilart Mission ' .. i, group = 'Missions', ids = { id } }
end
AddEpilogue(zilart, '18', 31)
LINES[#LINES + 1] = { key = 'zilart', label = 'Rise of the Zilart', linear = true, items = zilart, intro = {
    'Open to every nation. It starts when you enter Norg after finishing your nation\'s mission 5-2 (rank 6).',
    'The missions are done in order. Mission 13 opens Tu\'Lia (Sky).',
    'The epilogue quests need both this story and Chains of Promathia finished.',
} }

-- Promathia's log only has the mission you are on; its number goes up as the story does, so each mission is
-- listed with the number it starts at (chapter openings belong to the chapter's first mission).
local cop = {}
for _, ch in ipairs({
    { 'Chapter 1: Ancient Flames Beckon', { '1-1', 101, 110 }, { '1-2', 118 }, { '1-3', 128 } },
    { 'Chapter 2: The Isle of Forgotten Saints', { '2-1', 138 }, { '2-2', 218 }, { '2-3', 228 }, { '2-4', 238 }, { '2-5', 248 } },
    { 'Chapter 3: A Transient Dream', { '3-1', 257, 258 }, { '3-2', 318 }, { '3-3', 325 }, { '3-4', 350 }, { '3-5', 358 } },
    { 'Chapter 4: The Cradles of Children Lost', { '4-1', 368 }, { '4-2', 418 }, { '4-3', 428 }, { '4-4', 438 } },
    { 'Chapter 5: The Return Home', { '5-1', 448 }, { '5-2', 518 }, { '5-3', 530 }, { 'Louverance\'s Path' }, { 'Tenzen\'s Path' }, { 'Ulmia\'s Path' } },
    { 'Chapter 6: Echoes of Time', { '6-1', 578 }, { '6-2', 618 }, { '6-3', 628 }, { '6-4', 638 } },
    { 'Chapter 7: In the Light of the Crystal', { '7-1', 648 }, { '7-2', 718 }, { '7-3', 728 }, { '7-4', 738 }, { '7-5', 748 } },
    { 'Chapter 8: Emptiness Bleeds', { '8-1', 758, 800 }, { '8-2', 818 }, { '8-3', 828 }, { '8-4', 840 } },
}) do
    for k = 2, #ch do
        local m = ch[k]
        if (m[2] == nil) then cop[#cop + 1] = { no = '5-3', name = m[1], title = 'Promathia Mission 5-3/' .. m[1], group = ch[1], side = true }
        else cop[#cop + 1] = { no = m[1], title = 'Promathia Mission ' .. m[1], group = ch[1], ids = { m[2], m[3] } } end
    end
end
AddEpilogue(cop, '8-5', 850)
LINES[#LINES + 1] = { key = 'cop', label = 'Chains of Promathia', linear = true, items = cop, intro = {
    'Open to every nation. It starts when you enter Lower Delkfutt\'s Tower.',
    'The missions are done in order. In 5-3 (Three Paths) you finish all three paths, in any order; its page ticks off the steps you have done.',
    'Many fights have a level cap: check Level and the steps on each page. 7-5 opens Al\'Taieu (Sea) and Limbus.',
    'The epilogue quests need both this story and Rise of the Zilart finished.',
} }

local toau = { { no = 'Quest', title = 'The Road to Aht Urhgan', group = 'Getting there', quest = { 'jeuno', 91 } } }
for i, t in ipairs({
    "Land of Sacred Serpents", "Immortal Sentries", "President Salaheem", "Knight of Gold",
    "Confessions of Royalty", "Easterly Winds", "Westerly Winds", "A Mercenary Life",
    "Undersea Scouting", "Astral Waves", "Imperial Schemes", "Royal Puppeteer",
    "Lost Kingdom", "The Dolphin Crest", "The Black Coffin", "Aht Urhgan Mission 16: Ghosts of the Past",
    "Guests of the Empire", "Passing Glory", "Sweets for the Soul", "Teahouse Tumult",
    "Finders Keepers", "Shield of Diplomacy", "Social Graces", "Foiled Ambition",
    "Playing the Part", "Seal of the Serpent", "Misplaced Nobility", "Bastion of Knowledge",
    "Puppet in Peril", "Prevalence of Pirates", "Shades of Vengeance", "In the Blood",
    "Sentinels' Honor", "Testing the Waters", "Legacy of the Lost", "Gaze of the Saboteur",
    "Path of Blood", "Stirrings of War", "Allied Rumblings", "Unraveling Reason",
    "Light of Judgment", "Path of Darkness", "Fangs of the Lion", "Nashmeira's Plea",
    "Aht Urhgan Mission 45: Ragnarok", "Imperial Coronation", "The Empress Crowned", "Eternal Mercenary",
}) do
    toau[#toau + 1] = { no = tostring(i), title = t, group = 'Missions', ids = { i - 1 } }
end
LINES[#LINES + 1] = { key = 'toau', label = 'Treasures of Aht Urhgan', linear = true, items = toau, intro = {
    'Open to every nation. First do the quest The Road to Aht Urhgan for a Boarding Permit, then sail from Mhaura.',
    'The missions are done in order, starting at Salaheem\'s Sentinels in Aht Urhgan Whitegate.',
    'HorizonXI released this expansion on August 7th, 2026 and its wiki pages are still being filled in, so some steps may change.',
} }

-- The steps of each 5-3 path. The game keeps a number from 0 to 14 for each path (slot = which one in the log's
-- status word): a step is done once the number reaches its first value, and 14 is the whole path.
local PATHS = {
    { name = 'Louverance\'s Path', slot = 2, steps = {
        { 2, 'Talk to Despachiaire in Tavnazian Safehold (top floor, K-10).' },
        { 3, 'Talk to Perih Vashai in Windurst Woods (K-7).' },
        { 6, 'Take the Manaclipper from Bibiki Bay (H-7) to Purgonorgo Isle and examine the ??? Warmachine (H-11).' },
        { 8, 'Zone into Oldton Movalpolos for a cutscene.' },
        { 9, 'Win A Century of Hardship at Mine Shaft #2716 (level 60 cap).', {
            'Easiest way there: trade a Snow Lily to Tarnotik in Oldton Movalpolos (K-10). It works once you are on 5-3.',
            'Or trade 2,000 gil to Twinkbrix in Oldton Movalpolos (E-13). You need the key item Shaft Gate Operating Dial, won by gambling with him (10,000 gil is about a 1 in 2 chance).',
            'Or walk through Newton Movalpolos to L-8: it takes 4 people for the rusty levers, and Firesand for the furnaces.',
            'A Shaft 2716 Operating Lever key item is lost if Twinkbrix or Tarnotik teleports you.' } },
        { 11, 'Talk to Cid in the Metalworks (H-8).' },
        { 12, 'Trade a Gold Key to the Mine Shaft #2716 entrance for a cutscene.', {
            'Gold Keys drop from the lower level Moblins in Newton Movalpolos. Each person needs one, and another way back to the entrance.' } },
        { 14, 'Talk to Cid again to finish this path.' },
    } },
    { name = 'Tenzen\'s Path', slot = 3, steps = {
        { 2, 'Check the ??? in La Theine Plateau (G-6) until you see the cutscene with Tenzen.' },
        { 3, 'Enter Pso\'Xja from the Beaucedine Glacier tower at J-8 (level 50 cap), pass the 16 stone doors and check the Avatar Gate (H-8).' },
        { 5, 'Talk to Monberaux in Upper Jeuno (G-10) for the Envelope from Monberaux.' },
        { 6, 'Talk to Pherimociel in Ru\'Lude Gardens (G-6).' },
        { 8, 'Check the ??? just outside Upper Jeuno in Batallia Downs twice, for the Delkfutt Recognition Device.' },
        { 9, 'Lower Delkfutt\'s Tower, first floor: touch the north Cermet Door (H-5), beat Disaster Idol, then check the door again.' },
        { 11, 'Enter Pso\'Xja from the Beaucedine Glacier tower at H-10 (no level cap) for a cutscene.' },
        { 12, 'Take the elevator in the middle of the maze down and check the Avatar Gate.' },
        { 14, 'Talk to Cid in the Metalworks (H-8) to finish this path.' },
    } },
    { name = 'Ulmia\'s Path', slot = 4, steps = {
        { 2, 'Talk to Hinaree in Southern San d\'Oria (B-6, upstairs in the manor, door on the right).' },
        { 3, 'Zone into Port San d\'Oria for a cutscene.' },
        { 4, 'Talk to Chasalvige in Northern San d\'Oria (L-6, first door on the left in the cathedral).' },
        { 6, 'Talk to Kerutoto in Windurst Waters (south map, J-8).' },
        { 7, 'Talk to Yoran-Oran in Windurst Walls (E-5) until he mentions Attohwa Chasm.' },
        { 8, 'Win Head Wind in Boneyard Gully, from Attohwa Chasm (level 50 cap).' },
        { 9, 'Win Flames for the Dead in Bearclaw Pinnacle, from Uleguerand Range J-9 (level 60 cap).' },
        { 14, 'Talk to Cid in the Metalworks (H-8) to finish this path.' },
    } },
}
-- A path's number: 14 once 6-1 is reached, 0 before 5-3, nil when the log doesn't say.
local function PathStatus(log, p)
    if (log.cur == nil) then return nil end
    if (log.cur ~= 530) then return log.cur >= 578 and 14 or 0 end
    if (log.status == nil) then return nil end
    return math.floor(log.status / 16 ^ p.slot) % 16
end

local START = 0 -- the "How these missions work" page at the top of the list
-- S.sel is an index in the line's items (or START); S.auto is the character and line it was picked for.
-- S.all: the list shows every line; S.line is then the line of the page being read. S.status: index in STATUS.
local S = { line = nil, char = nil, sel = START, auto = nil, search = { '' }, page = nil, lines = {}, toTop = false,
    all = false, status = 1, prog = {} }
local STATUS = { 'All', 'Current', 'Completed', 'Not started' }

local function Title(n, i) return LINES[n].items[i].title end
local function Name(n, i)
    local m = LINES[n].items[i]
    local p = info.guides.Page(m.title)
    return m.no .. '  ' .. (m.name or (p and p.n ~= '' and p.n) or m.title)
end

-- 'done', 'current' or nil for each item, which one is current, how many missions are done and how many there are,
-- the log, and which items are only done because of Mark done.
local function ReadProgress(d, n)
    local line = LINES[n]
    local log = info.MissionLog(d, line.key)
    local st, cur, count, total, marked = {}, nil, 0, 0, {}
    local top = log.cur or -1 -- the furthest number reached
    for id in pairs(log.done) do if (id < 65535 and id > top) then top = id end end
    if (line.key == 'cop') then
        for i, m in ipairs(line.items) do if (m.ids and log.cur ~= nil and log.cur >= m.ids[1]) then cur = i end end
    end
    for i, m in ipairs(line.items) do
        if (m.quest) then st[i], marked[i] = info.QuestState(d, m.quest[1], m.quest[2])
        elseif (m.side) then
            for _, p in ipairs(PATHS) do
                local v = (p.name == m.name) and PathStatus(log, p) or 0
                if (v >= 14) then st[i] = 'done' elseif (v > 0) then st[i] = 'current' end
            end
        else
            total = total + 1
            local first, last = m.ids[1], m.ids[#m.ids]
            if (log.done[first] or (line.key == 'cop' and log.done[last])) then st[i] = 'done' end
            if (line.key == 'cop') then
                if (cur ~= nil and i < cur) then st[i] = 'done' elseif (i == cur and st[i] == nil) then st[i] = 'current' end
            else
                -- Expansion missions and 2-3 can't be skipped, so anything after them means they were finished.
                if ((line.linear or m.no == '2-3') and top > last) then st[i] = 'done' end
                for _, id in ipairs(m.ids) do if (log.cur == id and st[i] == nil) then st[i] = 'current'; cur = i end end
            end
            if (st[i] == 'done') then count = count + 1 end
            for _, id in ipairs(m.ids) do if (log.marks[id]) then marked[i] = true end end
        end
    end
    -- Missions before the one you are on are done with or without a mark.
    if (line.linear and cur ~= nil) then for i = 1, cur - 1 do if (line.items[i].ids) then marked[i] = nil end end end
    if (cur ~= nil and st[cur] ~= 'current') then cur = nil end
    return { st = st, cur = cur, count = count, total = total, log = log, marked = marked }
end
-- Read again once a second (the All list needs every line).
local function Progress(d, n)
    local c = S.prog
    if (c.d ~= d or c.at == nil or math.abs(os.clock() - c.at) > 1) then c = { d = d, at = os.clock() }; S.prog = c end
    c[n] = c[n] or ReadProgress(d, n)
    return c[n]
end

-- For the walkthrough steps (im_steps.lua): wiki page -> { state = 'done' / 'current', marked } of every mission.
function info.MissionStates(d)
    local out = {}
    for n, line in ipairs(LINES) do
        local pr = ReadProgress(d, n)
        for i, m in ipairs(line.items) do
            if (pr.st[i] and not m.quest) then out[m.title] = { state = pr.st[i], marked = pr.marked[i] } end
        end
    end
    return out
end

-- Opens item i of line n (the line being read when n is nil).
local function Select(i, n)
    S.line = n or S.line
    S.auto = (S.char or '') .. S.line
    S.sel = i; S.toTop = true
end

-- Shows a wiki page's mission in this tab; false if it isn't listed here.
local function Show(title)
    -- The line being read first: the epilogue quests are in two of them.
    for k = 0, #LINES do
        local n = (k == 0) and S.line or k
        for i = 1, #LINES[n].items do
            if (Title(n, i) == title) then Select(i, n); return true end
        end
    end
    return false
end
-- Previous / Next inside a page: other pages open in the Walkthrough window.
local function GoTo(title) if (not Show(title)) then info.guides.Open(title, title) end end

local lower = {} -- page title -> its steps in lowercase, for the search
local function Matches(n, i, q, st)
    if (S.status == 2 and st ~= 'current') or (S.status == 3 and st ~= 'done') or (S.status == 4 and st ~= nil) then return false end
    if (q == '') then return true end
    if (Name(n, i):lower():find(q, 1, true)) then return true end
    local t = Title(n, i)
    if (lower[t] == nil) then local p = info.guides.Page(t); lower[t] = (p and p.b or ''):lower() end
    return lower[t]:find(q, 1, true) ~= nil
end

local function Line(text)
    imgui.Bullet(); imgui.SameLine()
    imgui.PushTextWrapPos(0); imgui.Text(text); imgui.PopTextWrapPos()
end

local function DrawStart(n)
    local line = LINES[n]
    imgui.TextColored(GOLD, line.label .. ' missions: how they work')
    imgui.Separator()
    for _, t in ipairs(line.intro) do Line(t) end
    imgui.Spacing()
    imgui.TextColored(GOLD, line.nation and 'What each rank gives' or 'Rewards')
    imgui.Separator()
    for i = 1, #line.items do
        local p = info.guides.Page(Title(n, i))
        for _, f in ipairs((p and p.h) or {}) do
            if (f[1] == 'Rewards' and f[2] ~= '' and f[2]:sub(1, 4) ~= 'None' and (not line.nation or f[2]:match('Rank %d'))) then
                Line(Name(n, i) .. ': ' .. f[2]:gsub('^%* ', ''):gsub('%s*\n%*? *', ', '))
            end
        end
    end
    imgui.Spacing()
    imgui.TextDisabled('From the HorizonXI wiki (CC BY-SA 4.0).')
end

-- One line's missions; returns how many are shown.
local function DrawLine(d, n)
    local pr, q, hits = Progress(d, n), S.search[1]:lower(), {}
    local st = pr.st
    for i = 1, #LINES[n].items do if (Matches(n, i, q, st[i])) then hits[#hits + 1] = i end end
    if (S.all) then
        if (#hits == 0) then return 0 end
        imgui.Spacing()
        imgui.TextColored(BLUE, LINES[n].label .. ' (' .. pr.count .. ' of ' .. pr.total .. ')')
        imgui.Separator()
    end
    if (imgui.Selectable('How these missions work##nm' .. n .. '_0', S.line == n and S.sel == START)) then Select(START, n) end
    local group = nil
    for _, i in ipairs(hits) do
        local m = LINES[n].items[i]
        if (m.group ~= group) then group = m.group; imgui.Spacing(); imgui.TextColored(GOLD, group) end
        local col = (st[i] == 'done' and GREEN) or (st[i] == 'current' and ORANGE) or nil
        if (col) then imgui.PushStyleColor(ImGuiCol_Text, col) end
        if (imgui.Selectable((m.side and '    ' or '') .. Name(n, i) .. '##nm' .. n .. '_' .. i, S.line == n and S.sel == i)) then Select(i, n) end
        if (col) then imgui.PopStyleColor(1) end
        if (st[i] and imgui.IsItemHovered()) then imgui.SetTooltip(st[i] == 'done' and (pr.marked[i] and 'Completed (marked)' or 'Completed') or (m.quest and 'You are on this quest' or m.side and 'You have started this path' or 'You are on this mission')) end
    end
    return #hits
end

local function DrawList(d)
    local shown = 0
    for n = 1, #LINES do if (S.all or n == S.line) then shown = shown + DrawLine(d, n) end end
    if (shown == 0) then imgui.TextDisabled(S.search[1] ~= '' and 'No matches.' or 'Nothing to show for this status.') end
end

-- Above a page: its status, with Mark done / Unmark for things done before the addon could see the log.
local function DrawStatus(d, n)
    local line, i = LINES[n], S.sel
    local m, pr = line.items[i], Progress(d, n)
    if (m.side) then return end
    local st, marked = pr.st[i], pr.marked[i]
    if (st == 'done') then imgui.TextColored(GREEN, marked and 'Completed (marked)' or 'Completed')
    elseif (st == 'current') then imgui.TextColored(ORANGE, 'Current')
    else imgui.TextDisabled('Not started') end
    if (st ~= 'done' or marked) then
        imgui.SameLine()
        if (imgui.SmallButton((marked and 'Unmark' or 'Mark done') .. '##nmmark')) then
            if (m.quest) then info.MarkLog(d, 'quests', m.quest[1], { m.quest[2] }, not marked)
            else info.MarkLog(d, 'missions', line.key, m.ids, not marked) end
            S.prog = {}
        end
    end
    imgui.Separator()
end

local function Wrapped(col, text)
    imgui.PushTextWrapPos(0)
    if (col) then imgui.TextColored(col, text) else imgui.Text(text) end
    imgui.PopTextWrapPos()
end

-- Above the wiki page of 5-3 and its paths: every step, with the ones the game says you have done.
local function DrawPaths(n, log)
    local item = LINES[n].items[S.sel]
    if (LINES[n].key ~= 'cop' or item.no ~= '5-3') then return end
    for _, p in ipairs(PATHS) do
        if (not item.side or item.name == p.name) then
            local v = PathStatus(log, p)
            local on = log.cur == 530 and v ~= nil
            local word = (v == nil and 'progress not known yet') or (v >= 14 and 'done') or (v > 0 and 'started') or 'not started'
            imgui.TextColored((v or 0) >= 14 and GREEN or (v or 0) > 0 and ORANGE or GOLD, p.name .. ': ' .. word)
            if (not item.side) then
                imgui.SameLine()
                if (imgui.SmallButton('Open##nmpath' .. p.slot)) then
                    for i, m in ipairs(LINES[n].items) do if (m.name == p.name) then Select(i) end end
                end
            end
            imgui.Separator()
            local nextShown = false
            for _, s in ipairs(p.steps) do
                local done = (v or 0) >= s[1]
                local isNext = on and not done and not nextShown
                if (isNext) then nextShown = true end
                local col, text = done and GREEN or isNext and ORANGE or nil, s[2] .. (isNext and '  (next)' or '')
                if (info.steps) then info.steps.Box('nmp' .. p.slot .. '_' .. s[1], done, col, text, 'Ticked from the game\'s mission log.')
                else Wrapped(col, (done and '[x] ' or '[  ] ') .. text) end
                if (s[3] and item.side) then
                    imgui.Indent(info.Px(24))
                    for _, t in ipairs(s[3]) do Line(t) end
                    imgui.Unindent(info.Px(24))
                end
            end
            imgui.Spacing()
        end
    end
    imgui.TextDisabled('Steps are ticked from the game\'s mission log.')
    imgui.Spacing(); imgui.Separator()
end

local function DrawMission(d)
    local n = S.line
    if (S.toTop) then S.toTop = false; imgui.SetScrollY(0) end
    if (S.sel == START) then DrawStart(n); return end
    local title = Title(n, S.sel)
    DrawStatus(d, n)
    if (info.guides.Page(title) == nil) then
        imgui.TextWrapped('No walkthrough for ' .. title .. ' in log_guides.lua.')
        return
    end
    if (S.page ~= title) then S.page, S.lines = title, info.guides.PageLines(title) end
    DrawPaths(n, Progress(d, n).log)
    if (Title(n, S.sel) ~= title) then return end -- Open was pressed: the path is drawn next frame
    info.guides.DrawPage(d, title, S.lines, GoTo)
end

local function Draw(d)
    -- Another character: back to their own nation.
    local char = info.HistChar() or ''
    if (S.char ~= char) then S.char, S.line, S.auto = char, nil, nil end
    if (S.line == nil) then
        S.line = 1
        local home = info.MissionLog(d, 'sandoria').home
        for i, x in ipairs(LINES) do if (x.key == home) then S.line = i end end
    end
    -- A mission clicked in the Key item window.
    local jump = info.guides.TakePage('missions')
    if (jump ~= nil and Show(jump)) then S.status, S.search[1] = 1, '' end
    -- The same three boxes as the Quests tab.
    local LX = 110
    imgui.Text('Status:'); imgui.SameLine(info.Px(LX)); imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('##nmstatus', STATUS[S.status])) then
        for i, x in ipairs(STATUS) do
            if (imgui.Selectable(x .. '##nms' .. i, i == S.status)) then S.status = i end
        end
        imgui.EndCombo()
    end
    imgui.Text('Nation / Area:'); imgui.SameLine(info.Px(LX)); imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('##nmnation', S.all and 'All' or LINES[S.line].label)) then
        if (imgui.Selectable('All##nmn0', S.all)) then S.all = true end
        for i, x in ipairs(LINES) do
            if (imgui.Selectable(x.label .. '##nmn' .. i, not S.all and i == S.line)) then S.all, S.line = false, i end
        end
        imgui.EndCombo()
    end
    local n = S.line
    local pr = Progress(d, n)
    -- First look at a mission line: open the mission you are on, else the start page.
    if (S.auto ~= char .. n) then Select(pr.cur or START) end
    imgui.Text('Search:'); imgui.SameLine(info.Px(LX)); imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##nmsearch', S.search, 64)
    imgui.SameLine(); imgui.TextDisabled('names and steps')
    if (not pr.log.known) then
        imgui.TextDisabled('No mission log yet: open Main Menu > Missions on this character, or zone.')
    elseif (not S.all) then
        imgui.Text('Completed ' .. pr.count .. ' of ' .. pr.total .. '.')
        if (pr.cur) then
            imgui.SameLine(); imgui.TextColored(ORANGE, 'On ' .. Name(n, pr.cur))
            imgui.SameLine()
            if (imgui.SmallButton('Show it##nmcur')) then Select(pr.cur) end
        elseif (LINES[n].nation and pr.log.home ~= nil and pr.log.home ~= LINES[n].key) then
            imgui.SameLine(); imgui.TextDisabled('Not this character\'s nation.')
        end
    end
    imgui.Separator()
    -- List on the left, walkthrough on the right; one above the other in a narrow window.
    local w = imgui.GetContentRegionAvail()
    if (type(w) == 'table') then w = w.x or w[1] end
    local wide = (tonumber(w) or 0) >= info.Px(560)
    if (info.BeginChild('##nmlist', wide and { info.Px(250), 0 } or { 0, info.Px(170) }, true)) then DrawList(d) end
    imgui.EndChild()
    if (wide) then imgui.SameLine() end
    if (info.BeginChild('##nmpage', { 0, 0 }, true)) then DrawMission(d) end
    imgui.EndChild()
end

info.DrawMissions = Draw -- the Missions tab in infomanager.lua
return M
end
