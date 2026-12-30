-- InfoManager: walkthroughs as checklists (info.steps) for the Quests tab, the Missions tab and the Walkthrough
-- window. The steps of a wiki page (log_guides.lua) get a box; a done step is green and ticked.
-- While you are on a quest or mission its steps tick themselves from what the game shows this addon: the quest log,
-- key items, items in your bags, the zone you are in, who you talk or trade to, and what your party defeats. The
-- server doesn't say which step you are on, so steps with nothing to see (waiting, a choice in a menu) are ticked
-- when a later step is, or by clicking the box. Saved per character in quest_steps.lua.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local GOLD, GREEN, ORANGE, BLUE = { 1.0, 0.85, 0.4, 1 }, { 0.4, 1.0, 0.4, 1 }, { 1.0, 0.65, 0.1, 1 }, { 0.55, 0.8, 1.0, 1 }
local FILE = 'quest_steps.lua'

local function Set(s) local t = {}; for w in s:gmatch('%S+') do t[w] = true end; return t end
-- ----- reading a page -----
-- What a verb asks for: talk (a person), obj (a thing to click), trade, kill, move (a zone), get (an item).
local KIND = {}
for k, words in pairs({
    talk = 'talk speak visit consult see', obj = 'examine re-examine check click touch inspect investigate select open interact target',
    trade = 'trade give deliver hand bring', kill = 'defeat kill fight slay beat', move = 'go head travel enter return proceed zone reach way',
    get = 'obtain get acquire receive collect buy purchase farm gather retrieve',
}) do for w in words:gmatch('%S+') do KIND[w] = k end end
-- Other verbs that make a line something to do.
local DO = Set('take use exit leave make continue follow wait win choose find search light harvest fish cast equip place put ride ' ..
    'teleport warp accept complete climb cross drop walk run move pass turn step press pick mine dig log craft synthesize ' ..
    'look clear spawn pop repeat answer say wear unequip escort lead protect locate drain fill plant pay watch finish start ' ..
    'begin gain level sail board descend ascend jump fall work navigate approach stand sneak grab loot steal ask tell show')
local FILLER = Set('you must now need to will next first finally simply just again should have then and or also lastly afterwards ' ..
    'after that immediately both everyone each once more optionally back please quickly')
-- Sections that aren't the steps themselves. MAYBE: they are if at least two lines send you to someone or something.
local INFO = { 'note', 'related', 'game description', 'reward', 'mobs', 'see also', 'changes', 'npcs', 'mechanics', 'background', 'overview',
    'hint', 'repeat', 'fails', 'prereq', 'prerequ', 'spoiler', 'enem', 'general', ' to bastok$', ' to windurst$', ' to san d\'oria$', 'information', 'tips', 'spell pools', 'weapon skills' }
local MAYBE = { 'battlefield', 'strateg', 'fight', 'battle', 'details', 'preparation', 'location', 'bcnm', 'optional', 'route', 'travel',
    'direction', '^via ', 'soulflayer' }
local function Any(name, list) for _, p in ipairs(list) do if (name:find(p)) then return true end end; return false end
local NOT_STEP = { '^note', '^tip', '^warning', '^this quest', '^this mission', '^this is', '^you can ', '^you may ', '^it is ', '^it takes',
    '^there ', '^if ', '^see ', '^be ', '^;', '^optional:', '^%*' }

-- The first action word of a line (lowercase), or nil.
local function FirstVerb(low)
    for w in low:gmatch('[%a%-\']+') do
        if (KIND[w] or DO[w]) then return w end
        if (not FILLER[w]) then return nil end
    end
end
local function InfoSection(name, lines, at)
    local n = name:lower()
    if (n:find('^after the ') or n:find('^traveling to ')) then return false end
    if (Any(n, INFO)) then return true end
    if (not Any(n, MAYBE)) then return false end
    local sends = 0
    for i = at + 1, #lines do
        if (lines[i]:sub(1, 1) == '#') then break end
        local low = lines[i]:sub(1, 2) == '- ' and lines[i]:sub(3):lower() or ''
        local v = FirstVerb(low)
        local k = v and KIND[v]
        if (k == 'talk' or k == 'obj' or k == 'trade' or (k == 'move' and v ~= 'enter') or low:find(' and check ') or low:find(' talk to ')) then sends = sends + 1 end
    end
    return sends < 2
end

local function Squash(s) return (tostring(s or ''):lower():gsub('[^%w]', '')) end
local function Sentences(text)
    local out = {}
    for s in (text .. ' '):gmatch('(.-[%.!;%?]+)%s') do out[#out + 1] = s end
    local rest = (text .. ' '):match('[%.!;%?]+%s([^%.!;]*)$') or (#out == 0 and text) or ''
    if (rest:find('%a')) then out[#out + 1] = rest end
    return out
end
local function IsStep(text)
    local low = text:lower()
    -- One or two words ("Zone", "Head Butt") are bits of a table.
    if (not low:find('%S+%s+%S+%s+%S') and not low:find('%s%S+%.$')) then return false end
    for _, p in ipairs(NOT_STEP) do if (low:find(p)) then return false end end
    for _, s in ipairs(Sentences((low:gsub('%b()', '')))) do
        s = s:gsub(' and ', ', '):gsub(' then ', ', '):gsub(':', ',')
        for part in (s .. ','):gmatch('([^,]*),') do
            if (FirstVerb(part)) then return true end
        end
    end
    return false
end

-- Zone names, longest first, so "Ru'Aun Gardens" isn't read as something shorter.
local zones = nil
local function Zones()
    if (zones ~= nil) then return zones end
    local list, seen = {}, {}
    for id = 1, 299 do
        local n = C.ZoneName(id)
        if (type(n) == 'string' and #n > 3 and not n:find('^Zone ') and not n:find('^[Uu]nknown') and not seen[n]) then
            seen[n] = true
            list[#list + 1] = n:lower():gsub('^the ', '')
        end
    end
    table.sort(list, function(a, b) return #a > #b end)
    if (#list > 0) then zones = list end
    return list
end
-- text (lowercase) with its zone names cut out, and the names found.
local function CutZones(low, orig)
    local found = {}
    for _, z in ipairs(Zones()) do
        local at = 1
        while true do
            local a, b = low:find(z, at, true)
            if (a == nil) then break end
            if (not low:sub(a - 1, a - 1):find('%w') and not low:sub(b + 1, b + 1):find('%w')) then
                -- "Map of Caedarva Mire" is an item.
                if (not low:sub(1, a - 1):find('map of %a* ?$')) then found[#found + 1] = { z, a } end
                low = low:sub(1, a - 1) .. (' '):rep(#z) .. low:sub(b + 1)
                orig = orig:sub(1, a - 1) .. (' '):rep(#z) .. orig:sub(b + 1)
            end
            at = b + 1
        end
    end
    table.sort(found, function(x, y) return x[2] < y[2] end)
    return found, orig
end
local NO_NAME = Set('KI NPC NPCs NM NMs BC BCNM Map The This That Once After When Then You Your Note Any North South East West Level Key Item Vana\'diel Vana\'Diel')
local function HasName(text)
    if (text:find('???', 1, true)) then return true end
    for w in text:gmatch('%f[%w]%u[%w\'%-]+') do if (not NO_NAME[w]) then return true end end
    return false
end
-- Whole words only, so "Aeka" isn't found inside another name.
local function Names(low, name)
    local at = 1
    while true do
        local a, b = low:find(name, at, true)
        if (a == nil) then return nil end
        if (not low:sub(a - 1, a - 1):find('%w') and (low:sub(b + 1, b + 1) == '' or not low:sub(b + 1, b + 1):find('%w'))) then return a, b end
        at = b + 1
    end
end

local STORY = { '^if ', '^he ', '^she ', '^they ', '^it ', '^he\'', '^she\'' } -- sentences about someone else
-- Where a sentence stops being about what you do.
local CUT = { ' who ', ' which ', ' where ', ' because ', ' will tell', ' tells you', ' sends you', ' asks you', ' in case ', ' if ', ' unless ', ' until ', ' tell you', ' ask you', ' asks for' }
local NUMBERS = { two = 2, three = 3, four = 4, five = 5, six = 6, both = 2, several = 2, all = 2, some = 2 }
-- The things a step asks for, in order: { kind, verb, text (lowercase, what it names), zone, n }.
local PRONOUN = Set('him her them')
local function Goals(text, start)
    local out = {}
    for _, s in ipairs(Sentences((text:gsub('%b()', '')))) do
        local low = s:lower()
        if (not Any(low, STORY)) then
            for _, c in ipairs(CUT) do
                local a = low:find(c, 1, true)
                if (a ~= nil) then s, low = s:sub(1, a - 1), low:sub(1, a - 1) end
            end
            local a = low:match('^(.*%a) will ')
            if (a ~= nil and not a:find('you$')) then s, low = s:sub(1, #a), low:sub(1, #a) end
            local at = {}
            for a, w, b in low:gmatch('()([%a%-]+)()') do if (KIND[w] and (a == 1 or low:sub(a - 1, a - 1) ~= '\'')) then at[#at + 1] = { a, b, w } end end
            for i, v in ipairs(at) do
                local stop = at[i + 1] and at[i + 1][1] - 1 or #s
                local seg = s:sub(v[2], stop)
                local found, rest = CutZones(seg:lower(), seg)
                local named = HasName(rest)
                local g = { kind = KIND[v[3]], verb = v[3], text = rest:lower(), orig = rest }
                if (g.kind == 'move') then
                    for _, z in ipairs(found) do
                        local pre = seg:sub(1, z[2] - 1):lower()
                        -- The first place, or a later one it says to go into: "to Jugner Forest and exit into Carpenters' Landing".
                        if (not pre:find('from %a* ?$') and (g.zone == nil or pre:find('into $') or pre:find('into the $') or pre:find('entrance to $'))) then g.zone = z[1] end
                    end
                    -- "Return to Raimbert": a person, not a place.
                    if (named and (v[3] == 'return' or g.zone == nil)) then g.kind = 'talk'; g.place = v[3] ~= 'return' or nil elseif (g.zone == nil) then g = nil end
                elseif (g.kind == 'kill') then
                    local many = rest:find(' and [%a ]*%u') or rest:find(', %u')
                    for w in g.text:gmatch('%w+') do if ((tonumber(w) or NUMBERS[w] or 1) > 1) then many = true end end
                    -- More than one to kill: one of them doesn't finish it.
                    if (not named) then g = nil elseif (many) then g.many = true end
                elseif (g.kind == 'talk' or g.kind == 'trade') then
                    -- "trade her the letter", "talk to him again": the person named last, else whoever starts the quest.
                    local who, prev = nil, out[#out]
                    for w in g.text:gmatch('%a+') do if (PRONOUN[w]) then who = (prev and prev.who) or start end end
                    if (who and who ~= '' and (g.kind == 'trade' or not named)) then
                        g.text, named = g.text .. ' ' .. who, true
                        if (g.kind == 'trade' and prev and prev.kind == 'talk' and prev.who == who) then out[#out] = nil end
                    end
                    if (not named) then g = nil end
                elseif (g.kind == 'obj') then
                    g.unnamed = not named
                    if (v[3] == 'select' and not rest:find('???', 1, true)) then g = nil end -- a menu choice
                end
                if (g ~= nil and g.kind == 'talk') then g.who = g.text end
                if (g ~= nil) then
                    -- What you are given for talking or trading isn't something more to do.
                    local after = false
                    for _, x in ipairs(out) do if (x.kind == 'talk' or x.kind == 'obj' or x.kind == 'trade') then after = true end end
                    if (g.kind ~= 'get' or not after) then out[#out + 1] = g end
                end
            end
        end
    end
    return out
end

-- Key items and items a step has you get: { all = needs every one, { ki = squashed name } or { item = id, n = how many } }.
local function Wants(page, text, start)
    local low = text:lower()
    local from = nil
    for a, w, b in low:gmatch('()([%a%-]+)()') do if (KIND[w] == 'get' or w == 'gives' or w == 'grants') then from = b; break end end
    if (from == nil) then from = low:match(' for the ki:()') or low:match(' for ki:()') end
    if (from == nil) then return nil end
    local rest = text:sub(from)
    local out = { all = rest:find(' or ', 1, true) == nil }
    -- "Get a hatchet and go to ...": having the hatchet isn't all of it.
    local more = false
    for _, g in ipairs(Goals(rest, start)) do if (g.kind ~= 'get') then more = true end end
    local rl = rest:lower()
    for _, k in ipairs(page.k or {}) do
        local n = k[1]:gsub('%s*%b()%s*$', ''):gsub('^"(.*)"$', '%1')
        local a = Names(rl, n:lower())
        if (a ~= nil) then
            rl = rl:sub(1, a - 1) .. ('_'):rep(#n) .. rl:sub(a + #n)
            rest = rest:sub(1, a - 1) .. ('_'):rep(#n) .. rest:sub(a + #n)
            -- A reward can be left from doing the quest before.
            if (not k[2]) then out[#out + 1] = { ki = Squash(n), name = k[1] } end
        end
    end
    local rewards = ''
    for _, f in ipairs(page.h or {}) do if (f[1] == 'Rewards') then rewards = f[2]:lower() end end
    rest = (rest:gsub('%b()', ''):match('^(.-[%.;])%s') or rest:gsub('%b()', '')):gsub(' from .*', ''):gsub(' to .*', ''):gsub(' in .*', '')
    for a, phrase in (more and '' or rest):gmatch('()(%f[%w]%u[%w\'%-]*[%a\'%- ]*)') do
        -- "Giant Shell Bugs and": the longest part that is an item's name.
        local words = {}
        for w in phrase:gmatch('%S+') do if (#words > 0 and w == 'and' or w == 'or') then break end; words[#words + 1] = w end
        for k = #words, 1, -1 do
            local n = table.concat(words, ' ', 1, k)
            local it = C.ItemByName(n) or (n:find('s$') and C.ItemByName((n:gsub('s$', '')))) or nil
            if (it ~= nil) then
                if (not rewards:find(n:lower(), 1, true)) then
                    local before = rest:sub(1, a - 1):lower():match('(%w+)%s*$')
                    if (before == 'several' or before == 'some' or before == 'all' or before == 'both') then before = nil end
                    out[#out + 1] = { item = it.Id, n = tonumber(before) or NUMBERS[before] or 1 }
                end
                break
            end
        end
    end
    if (#out == 0) then return nil end
    return out
end

-- One page as rows: { type = 'head' / 'text' / 'step', text, depth, key }; steps also have goals, wants, zones and
-- sub = true for one inside another step. P.steps = the steps in order. P.start = the step that takes the quest.
local pages = {}
local function Parse(title)
    if (pages[title] ~= nil) then return pages[title] end
    local page = info.guides.Page(title)
    if (page == nil) then return nil end
    local P = { rows = {}, steps = {}, start = nil }
    local lines = info.guides.PageLines(title)
    local function Read(all)
        P.rows, P.steps = {}, {}
        local section, keys = false, {}
        for li, line in ipairs(lines) do
            local row
            if (line:sub(1, 1) == '#') then
                section = InfoSection(line:sub(2), lines, li)
                row = { type = 'head', text = line:sub(2), depth = 0 }
            else
                local sp = #(line:match('^( *)') or '')
                local body = line:sub(sp + 1)
                local bullet = body:sub(1, 2) == '- '
                local text = bullet and body:sub(3) or body
                row = { type = 'text', text = body, plain = text, depth = math.floor(sp / 2) }
                local first = text:lower():match('^[%a%-]+')
                if (not section and ((row.depth == 0 and (IsStep(text) or (all and bullet and text:find('%S+%s+%S+%s+%S')))) or
                    (row.depth == 1 and KIND[first or ''] and IsStep(text)))) then
                    row.type, row.sub = 'step', row.depth > 0 or nil
                    row.text = text
                    local k = Squash(text):sub(1, 48)
                    keys[k] = (keys[k] or 0) + 1
                    row.key = keys[k] > 1 and (k .. '_' .. keys[k]) or k
                    P.steps[#P.steps + 1] = row
                    row.i = #P.steps
                end
            end
            P.rows[#P.rows + 1] = row
        end
    end
    Read(false)
    if (#P.steps == 0) then Read(true) end -- only told as a story: every line gets a box
    -- Who starts the quest.
    local who
    for _, f in ipairs(page.h or {}) do if (f[1] == 'Start' or (f[1] == 'Client' and who == nil)) then who = f[2] end end
    who = who and who:lower():gsub('%b()', ''):gsub('^any ', '') or ''
    who = who:find('gate guard', 1, true) and 'gate guard' or (who:match('^(.-)%s+%-%s') or who:match('^([^,\n]*)') or ''):gsub('%s+$', '')
    for _, s in ipairs(P.steps) do
        s.low = s.text:lower()
        s.zones = {}
        for _, z in ipairs((CutZones(s.low, s.text))) do s.zones[z[1]] = true end
        s.goals = Goals(s.text, who)
        s.wants = Wants(page, s.text, who)
        s.optional = s.low:find('optional', 1, true) ~= nil
        -- Can this addon see it being done? The next steps then wait for it.
        local last = s.goals[#s.goals]
        s.seen = not s.sub and not s.optional and last ~= nil and not last.many and not last.unnamed and not last.place
            and (last.kind ~= 'get' or (s.wants ~= nil and s.wants[1].ki ~= nil)) or false
    end
    -- The step where you take the quest: done as soon as the log has it.
    if (#who > 2 and who ~= '???' and who ~= 'none' and who ~= 'n/a') then
        for i = 1, math.min(3, #P.steps) do
            for gi, g in ipairs(P.steps[i].goals) do
                if (P.start == nil and g.verb ~= 'return' and (g.kind == 'talk' or g.kind == 'obj') and Names(g.text, who)) then P.start, P.startGoal = i, gi end
                -- Talking to them twice to take it.
                if (P.start == i and P.startGoal == gi - 1 and g.kind == 'talk' and Names(g.text, who)) then P.startGoal = gi end
            end
        end
    end
    for i = 1, math.min(3, #P.steps) do
        for _, w in ipairs({ 'to start the quest', 'to start this quest', 'to begin the quest', 'to begin this quest', 'accept the quest', 'accept this quest', 'to accept', 'accept the mission' }) do
            if (P.start == nil and P.steps[i].low:find(w, 1, true)) then P.start, P.startGoal = i, #P.steps[i].goals end
        end
    end
    if (P.start == #P.steps) then P.start = nil end -- the only step also finishes it
    pages[title] = P
    return P
end

-- ----- what is ticked -----
local saved, dirty = nil, false
local function Saved(char, title, make)
    saved = saved or C.Load(FILE) or {}
    if (saved[char] == nil) then if (not make) then return nil end; saved[char] = {} end
    if (saved[char][title] == nil) then if (not make) then return nil end; saved[char][title] = { s = {}, g = {} } end
    local t = saved[char][title]
    t.s, t.g = t.s or {}, t.g or {}
    return t
end
local function Ticked(t, step) return t ~= nil and t.s[step.key] == true end
-- Ticks step i. above: the ones before it too, except those unticked by hand (force: those as well).
local function Tick(char, title, P, i, above, force)
    local t = Saved(char, title, true)
    for k = above and 1 or i, i do
        local key = P.steps[k].key
        if (t.s[key] ~= true and (k == i or force or t.s[key] == nil)) then t.s[key] = true; dirty = true end
    end
end

-- Page title -> { state = 'done' / 'current', again = on it again after finishing it, marked } for every quest and mission.
local function States(d)
    local out = info.MissionStates and info.MissionStates(d) or {}
    for _, a in ipairs(info.QuestList(d)) do
        for _, q in ipairs(a.quests) do
            if (q.title and (q.current or (q.done and out[q.title] == nil))) then
                out[q.title] = { state = q.current and 'current' or 'done', marked = q.marked }
            end
        end
    end
    return out
end
local seen = { d = nil, at = -10, map = {} }
local function StateOf(d, title)
    if (seen.d ~= d or math.abs(os.clock() - seen.at) > 1) then seen.d, seen.at, seen.map = d, os.clock(), States(d) end
    return seen.map[title]
end
local function Tracked(title) return title ~= nil and not title:find('^Promathia Mission 5%-3') end -- 5-3 has its own list

-- ----- watching the game -----
local W = { who = nil, build = 0, list = {}, ki = 0, items = 0, nextAt = 0, act = nil, zone = nil }
local function On() return info.settings.Tab('Quests') or info.settings.Tab('Missions') end

-- The quests and missions you are on.
local function Rebuild(d, char)
    W.list = {}
    local map = States(d)
    for title, s in pairs(map) do
        if (s.state == 'current' and Tracked(title)) then
            local P = Parse(title)
            if (P ~= nil and #P.steps > 0) then
                W.list[#W.list + 1] = { title = title, P = P }
                if (P.start ~= nil) then
                    local st = P.steps[P.start]
                    local t = Saved(char, title, true)
                    if (t.s[st.key] == nil) then
                        if (P.startGoal >= #st.goals) then Tick(char, title, P, P.start, true)
                        elseif ((t.g[st.key] or 0) < P.startGoal) then t.g[st.key] = P.startGoal; dirty = true end
                    end
                end
            end
        end
    end
    -- Finished: the whole page is green from the log, and doing it again starts with empty boxes.
    for title in pairs(saved and saved[char] or {}) do
        local s = map[title]
        if (s ~= nil and s.state == 'done' and not s.marked) then saved[char][title] = nil; dirty = true end
    end
    W.ki, W.items = 0, 0
end

-- Every zone has a ???: is this the place for step i (its own zones, else the last ones named before it)?
local function InPlace(P, i, zone)
    for k = i, 1, -1 do if (next(P.steps[k].zones) ~= nil) then return P.steps[k].zones[zone] == true end end
    return true
end
local FITS = { talk = { talk = true, obj = true }, click = { obj = true }, trade = { trade = true, talk = true, obj = true }, kill = { kill = true }, zone = { move = true } }
-- "examine the headstone" also means Jazaraat's Headstone.
local function Called(g, name)
    if (Names(g.text, name)) then return true end
    local last = name:match('(%a+)$')
    return (g.kind == 'obj' or g.kind == 'trade') and last ~= nil and #last > 4 and Names(g.text, last) ~= nil
end
-- Does this event meet a goal of step i that isn't met yet? Returns the goal's number.
local function Meets(P, i, t, ev)
    local s = P.steps[i]
    local hit = nil
    for gi = (t and t.g[s.key] or 0) + 1, #s.goals do
        local g = s.goals[gi]
        if (FITS[ev.kind][g.kind] and not g.many) then
            if (ev.kind == 'zone') then if (g.zone == ev.name) then return gi end
            elseif (Called(g, ev.name) and (ev.name ~= '???' or InPlace(P, i, ev.zone))) then
                if (ev.kind ~= 'trade' or g.kind == 'trade') then return gi end
                hit = hit or gi
            end
        end
    end
    return hit
end
local function Handle(char, ev)
    for _, q in ipairs(W.list) do
        local P, t = q.P, Saved(char, q.title)
        if (not (ev.used and ev.used[q.title])) then
            local waiting = 0
            for i, s in ipairs(P.steps) do
                if (not Ticked(t, s)) then
                    local gi = Meets(P, i, t, ev)
                    if (gi ~= nil and waiting > 0) then
                        -- One step was missed: only believe it for a name that comes up here for the first time.
                        if (ev.kind == 'zone' or ev.name == '???') then gi = nil end
                        for k = 1, i - 1 do if (gi ~= nil and Names(P.steps[k].low, ev.name)) then gi = nil end end
                    end
                    if (gi ~= nil) then
                        t = Saved(char, q.title, true)
                        if (gi >= #s.goals) then t.g[s.key] = nil; Tick(char, q.title, P, i, true, true)
                        else t.g[s.key] = gi; if (i > 1) then Tick(char, q.title, P, i - 1, true, true) end end
                        dirty = true
                        if (ev.used) then ev.used[q.title] = true end
                        break
                    end
                    if (s.seen) then waiting = waiting + 1 end
                    if (waiting > 1) then break end
                end
            end
        end
    end
end

-- Key items and items you have now. A key item only this quest names also proves the steps before it.
local function CheckOwned(char, d, ki, items)
    local have = ki and info.guides.OwnedNow(d) or nil
    local bags, need = nil, false
    for _, q in ipairs(items and W.list or {}) do
        local t = Saved(char, q.title)
        for _, s in ipairs(q.P.steps) do
            for _, w in ipairs((t == nil or t.s[s.key] == nil) and s.wants or {}) do if (w.item) then need = true end end
        end
    end
    if (need) then
        bags = {}
        pcall(function()
            local inv = C.Mem():GetInventory()
            for _, b in ipairs(C.BAGS) do
                for j = 1, inv:GetContainerCountMax(b.id) do
                    local e = inv:GetContainerItem(b.id, j)
                    if (e ~= nil and e.Id ~= nil and e.Id > 0 and e.Id < 65535) then bags[e.Id] = (bags[e.Id] or 0) + math.max(1, e.Count or 1) end
                end
            end
        end)
    end
    for _, q in ipairs(W.list) do
        local t = Saved(char, q.title)
        for i = #q.P.steps, 1, -1 do
            local s = q.P.steps[i]
            if (s.wants ~= nil and (t == nil or t.s[s.key] == nil)) then
                local got, proof = 0, false
                for _, w in ipairs(s.wants) do
                    if (w.ki and have and have[w.ki]) then
                        got = got + 1
                        if (#info.guides.KIUses(w.name) <= 3) then proof = true end
                    elseif (w.item and bags and (bags[w.item] or 0) >= w.n) then got = got + 1 end
                end
                if (got > 0 and (got == #s.wants or not s.wants.all)) then
                    Tick(char, q.title, q.P, i, proof)
                    t = Saved(char, q.title)
                end
            end
        end
    end
end

local function Name(idx)
    if (idx == nil or idx == 0) then return nil end
    local ok, n = pcall(function() return C.Mem():GetEntity():GetName(idx) end)
    n = ok and type(n) == 'string' and n:gsub('%z.*', ''):lower() or ''
    return #n > 2 and n or nil
end
local function ZoneNow() return (C.ZoneName(C.ZoneId()):lower():gsub('^the ', '')) end
local function Event(kind, idx, used)
    local char, n = C.PlayerName(), Name(idx)
    if (char == nil or n == nil or #W.list == 0) then return end
    Handle(char, { kind = kind, name = n, zone = ZoneNow(), used = used })
end

function M.packet_out(e)
    if (e.id ~= 0x01A and e.id ~= 0x036) then return end
    if (not On()) then return end
    local data = e.data_modified or e.data
    if (e.id == 0x01A) then
        if (C.U16(data, 0x0A) ~= 0) then return end -- 0 = talk to / click on
        W.act = { idx = C.U16(data, 0x08), kind = 'talk', used = {} }
        Event('click', W.act.idx, W.act.used)
    else
        W.act = { idx = C.U16(data, 0x3A), kind = 'trade', used = {} }
        if (Name(W.act.idx) == '???') then Event('trade', W.act.idx, W.act.used) end
    end
end
function M.packet_in(e)
    local id = e.id
    if (id == 0x056) then W.build = os.clock() + 3 -- saved 2 seconds after it comes in
    elseif (id == 0x055) then W.ki = os.clock() + 1
    elseif (id == 0x01E or id == 0x01F or id == 0x020) then W.items = os.clock() + 1
    elseif (id == 0x032 or id == 0x033 or id == 0x034) then
        -- A cutscene or menu. Plain chat lines don't count: those don't move a quest on.
        if (not On()) then return end
        local data = e.data_modified or e.data
        local idx = C.U16(data, id == 0x034 and 0x28 or 0x08)
        if (W.act == nil or W.act.idx ~= idx) then W.act = { idx = idx, kind = 'talk', used = {} } end
        Event(W.act.kind, idx, W.act.used)
    elseif (id == 0x029) then
        if (#W.list == 0 or not On()) then return end
        local data = e.data_modified or e.data
        local msg = C.U16(data, 0x18)
        if (msg ~= 6 and msg ~= 20) then return end -- defeated / falls to the ground
        local actor, mine = C.U32(data, 0x04), msg == 20
        for i = 0, 17 do
            local ok, sid = pcall(function() return C.Mem():GetParty():GetMemberServerId(i) end)
            if (ok and sid == actor and sid ~= 0) then mine = true end
        end
        if (mine) then Event('kill', C.U16(data, 0x16)) end
    end
end

function M.present()
    local now = os.clock()
    if (now < W.nextAt and W.nextAt - now <= 1) then return end
    W.nextAt = now + 1
    if (not On() or not C.InGame()) then return end
    local d, char = ctx.current()
    if (d == nil or char == nil) then return end
    if (W.who ~= char) then W.who, W.build, W.list = char, 0, {} end
    if (W.build ~= nil and now >= W.build) then W.build = nil; Rebuild(d, char) end
    if (#W.list > 0) then
        local ki, items = W.ki ~= nil and now >= W.ki, W.items ~= nil and now >= W.items
        if (ki) then W.ki = nil end
        if (items) then W.items = nil end
        if (ki or items) then CheckOwned(char, d, ki, items) end
        Handle(char, { kind = 'zone', name = ZoneNow() })
    end
    if (dirty) then dirty = false; C.Save(FILE, saved) end
end
function M.unload() if (dirty) then dirty = false; C.Save(FILE, saved) end end

-- ----- drawing -----
-- A box with its text next to it; true when it was clicked.
local function Box(id, on, col, text, tip)
    imgui.PushStyleVar(ImGuiStyleVar_FramePadding, { 0, 0 })
    local v = { on }
    local hit = imgui.Checkbox('##' .. id, v)
    imgui.PopStyleVar(1)
    if (tip and imgui.IsItemHovered()) then imgui.SetTooltip(tip) end
    imgui.SameLine()
    imgui.PushTextWrapPos(0)
    if (col) then imgui.TextColored(col, (text:gsub('%%', '%%%%'))) else imgui.TextUnformatted(text) end
    imgui.PopTextWrapPos()
    return hit
end

-- The steps of a page. false: draw it as plain text (5-3, or a page with nothing to tick).
local function Draw(d, title)
    local char = info.HistChar()
    if (char == nil or not Tracked(title)) then return false end
    local P = Parse(title)
    if (P == nil or #P.steps == 0) then return false end
    local st = StateOf(d, title)
    local all = st ~= nil and st.state == 'done'
    local on = st ~= nil and st.state == 'current'
    local t = Saved(char, title)
    local count, nextStep = 0, nil
    for i, s in ipairs(P.steps) do
        if (all or Ticked(t, s)) then count = count + 1 elseif (on and nextStep == nil and not s.optional) then nextStep = i end
    end
    imgui.TextColored(all and GREEN or GOLD, 'Steps done: ' .. count .. ' of ' .. #P.steps)
    if (not all and count > 0) then
        imgui.SameLine()
        if (imgui.SmallButton('Clear##stclear')) then
            -- Kept as unticked by hand, so what you own doesn't tick them straight back.
            t = Saved(char, title, true)
            t.g = {}
            for _, s in ipairs(P.steps) do if (t.s[s.key]) then t.s[s.key] = false end end
            dirty = true
        end
    end
    local green = {} -- depth -> the step above at that depth is done
    for _, r in ipairs(P.rows) do
        if (r.type == 'head') then
            green = {}
            imgui.Spacing()
            imgui.TextColored(BLUE, (r.text:gsub('%%', '%%%%')))
            imgui.Separator()
        else
            if (r.depth > 0) then imgui.Indent(r.depth * info.Px(14)) end
            if (r.type == 'step') then
                local done = all or Ticked(t, r)
                local isNext = r.i == nextStep
                for k = r.depth, 6 do green[k] = done end
                if (Box('st' .. r.i, done, done and GREEN or isNext and ORANGE or nil, r.text .. (isNext and '  (next)' or ''),
                    not all and (done and 'Click to untick this step.' or 'Click to tick this step and the ones above it.') or nil) and not all) then
                    if (done) then
                        t = Saved(char, title, true)
                        t.s[r.key], t.g[r.key] = false, nil
                    else Tick(char, title, P, r.i, true, true); t = Saved(char, title) end
                    dirty = true
                end
            else
                local g = r.depth > 0 and green[r.depth - 1]
                for k = r.depth, 6 do green[k] = g end
                imgui.PushTextWrapPos(0)
                if (g) then imgui.TextColored(GREEN, (r.text:gsub('%%', '%%%%'))) else imgui.TextUnformatted(r.text) end
                imgui.PopTextWrapPos()
            end
            if (r.depth > 0) then imgui.Unindent(r.depth * info.Px(14)) end
        end
    end
    if (not all) then
        imgui.Spacing()
        imgui.TextDisabled(on and 'Steps tick themselves as you do them. Click a box to fix one.' or 'Steps tick themselves once you are on this. You can also click a box.')
    end
    return true
end

info.steps = { Draw = Draw, Box = Box, Parse = Parse, Changed = function() W.build, seen.at = 0, -10 end }
return M
end
