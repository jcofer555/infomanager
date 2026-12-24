-- InfoManager: Chat history (shown in the History tab, "Chat"). Say, tell, party, linkshell,
-- linkshell 2, shout and yell lines (yours and other players') are saved as they show in your chat
-- log: when, which character saw them, the channel and the line itself. The game's own system lines
-- (loot and lots, server messages, errors, conquest...) are saved as System. Search and filter them by
-- character, channel and date. Saved per character in chat_history.lua, only on this computer.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}
local MAX_ROWS = 5000 -- per character; the oldest lines go first
local MAX_SYSTEM = 3000 -- System lines have their own limit, so they never push out what people said

-- Chat modes in text_in (incoming = other players, outgoing = you), same ids as the game's chat log.
local MODES = {
    [1] = 'Say', [9] = 'Say',
    [4] = 'Tell', [12] = 'Tell',
    [5] = 'Party', [13] = 'Party',
    [6] = 'Linkshell', [14] = 'Linkshell',
    [213] = 'Linkshell 2', [214] = 'Linkshell 2',
    [2] = 'Shout', [10] = 'Shout',
    [3] = 'Yell', [11] = 'Yell',
}
-- The game's system lines. Left out on purpose: combat (Combat history), EXP and skill-ups (129,
-- 131: EXP history and the Skills tab) and what NPCs say (141, 144, 150-152).
local SYSTEM_MODES = {}
for _, id in ipairs({
    81, 89,             -- learned a spell and the like
    121,                -- items found, lots, synthesis results
    123, 157,           -- errors ("You cannot use that command...")
    127, 132, 133, 135, 136, 139, 142, 146, 209, -- general system messages, items received, level down
    138,                -- trades
    140,                -- /clock
    148,                -- fishing and other activity messages
    161,                -- conquest update
    200,                -- server message
    202, 204, 206, 208, -- equipment sets, search comments, /echo, being examined
}) do SYSTEM_MODES[id] = true end
local CHANNELS = { 'Say', 'Tell', 'Party', 'Linkshell', 'Linkshell 2', 'Shout', 'Yell', 'System' }
local COLORS = {
    ['Say'] = { 1, 1, 1, 1 }, ['Tell'] = { 0.95, 0.55, 0.95, 1 }, ['Party'] = { 0.45, 0.85, 1, 1 },
    ['Linkshell'] = { 0.55, 1, 0.55, 1 }, ['Linkshell 2'] = { 0.75, 1, 0.45, 1 },
    ['Shout'] = { 1, 0.6, 0.55, 1 }, ['Yell'] = { 0.95, 0.38, 0.38, 1 }, -- two reds, like the game's
    ['System'] = { 1, 0.95, 0.7, 1 },
}

local H = { all = nil, dirty = false, sysDirty = false, counts = {}, saveAt = 0, fChar = nil, fCh = nil, fDate = 0, fMonth = nil, search = { '' } }

local LineText
-- After an auto-translate phrase the game's closing mark left a stray "(" ("{Selbina}("), and
-- linkshell lines start with [1] / [2] (the channel column already says which).
function M.Tidy(s)
    s = s:gsub('}%(', '}')
    s = s:gsub('^%[[12]%]%s*', '')
    s = s:gsub('^(%S+) : ', '%1: ') -- say / shout: "Name: hi", not "Name : hi"
    s = s:gsub('^<([^>%s]+)>%s*', '%1: ') -- linkshell / linkshell 2: "Name: hi", not "<Name> hi"
    s = s:gsub('^%((%a+)%)%s*', '%1: ') -- party: "Name: hi", not "(Name) hi"
    return s
end
local function Load()
    H.all = C.Load('chat_history.lua') or {}
    -- Lines saved before names were cleaned: clean them now.
    for _, e in pairs(H.all) do
        for _, r in ipairs(e.rows or {}) do
            if (r.m ~= nil) then
                local m = M.Tidy((r.m:gsub('[\127-\255]', '')))
                if (m ~= r.m) then r.m = m; H.dirty = true end
            end
        end
    end
end
local function Save()
    if (H.all == nil) then return end
    C.Save('chat_history.lua', H.all)
    H.dirty = false
    H.sysDirty = false
end

-- The line as you read it: auto-translate phrases in { }, no color codes, no [hh:mm:ss] stamp.
function LineText(s)
    s = s or ''
    -- Auto-translate phrases come as codes: turn them into their words first (Ashita's own parser).
    local ok, at = pcall(function() return AshitaCore:GetChatManager():ParseAutoTranslate(s, true) end)
    if (ok and type(at) == 'string' and at ~= '') then s = at end
    s = s:gsub('\239\39', '{'):gsub('\239\40', '}')
    s = C.CleanText(s)
    s = s:gsub('^%s*%[%d+:%d+:?%d*%]%s*', ''):gsub('[\r\n]+', ' '):gsub('%s+$', '')
    -- The game marks player names (and some symbols) with bytes that aren't text: they showed as
    -- ?? around names like <??Zenshi??>. Keep plain text only.
    s = s:gsub('[\127-\255]', '')
    return M.Tidy(s)
end
M.LineText = LineText

-- Adds a line, dropping the oldest one of its kind (System or player chat) once that kind is full.
local function AddRow(me, ch, text)
    if (H.all == nil) then Load() end
    local box = H.all[me] or { rows = {} }
    H.all[me] = box
    box.rows = box.rows or {}
    local n = H.counts[me]
    if (n == nil) then
        n = { sys = 0, chat = 0 }
        for _, r in ipairs(box.rows) do
            local k = (r.c == 'System') and 'sys' or 'chat'
            n[k] = n[k] + 1
        end
        H.counts[me] = n
    end
    local sys = (ch == 'System')
    local kind = sys and 'sys' or 'chat'
    box.rows[#box.rows + 1] = { t = os.time(), c = ch, m = text }
    n[kind] = n[kind] + 1
    if (n[kind] > (sys and MAX_SYSTEM or MAX_ROWS)) then
        for i, r in ipairs(box.rows) do
            if ((r.c == 'System') == sys) then
                table.remove(box.rows, i)
                n[kind] = n[kind] - 1
                break
            end
        end
    end
    if (sys) then H.sysDirty = true else H.dirty = true end
end

-- The game's system lines. Called by infomanager.lua after its other text handlers, so lines the
-- addon hides (its own /checkparam) are already marked blocked and aren't saved.
function M.SystemText(e)
    if (not info.settings.Tab('History')) then return end
    if (e.injected or e.blocked) then return end
    if (not SYSTEM_MODES[(e.mode or 0) % 256]) then return end
    local me = C.PlayerName()
    if (me == nil or me == '') then return end
    local text = LineText(((e.message_modified or e.message or ''):gsub('\7', ' '))) -- \7: a line break inside a message
    if (text:match('%S') == nil) then return end
    AddRow(me, 'System', text)
end

function M.text_in(e)
    if (not info.settings.Tab('History')) then return end
    if (e.injected or e.blocked) then return end -- addon messages, and tells the blacklist blocked
    local ch = MODES[(e.mode or 0) % 256]
    if (ch == nil) then return end
    local me = C.PlayerName()
    if (me == nil or me == '') then return end
    local text = LineText(e.message_modified or e.message)
    if (text == '') then return end
    AddRow(me, ch, text)
end

function M.present()
    if (H.dirty and os.clock() >= H.saveAt) then
        H.saveAt = os.clock() + 10 -- at most 10 seconds of chat lost if the game closes or crashes
        pcall(Save)
    elseif (H.sysDirty and os.clock() >= H.saveAt + 50) then
        H.saveAt = os.clock() + 10 -- System lines come often: on their own they save once a minute
        pcall(Save)
    end
end

function M.unload()
    if (H.dirty or H.sysDirty) then pcall(Save) end
end

-- ---------- drawing ----------
local AT_COLOR = { 1.0, 0.55, 0.55, 1.0 } -- auto-translate phrases: light red
-- A line with its {auto-translate} phrases in light red, wrapped by hand to the column width.
-- The speaker's name at the start of a line, in its spellings per channel:
-- "Name: hi" (say, shout, linkshell), "Name[Zone]: hi" (yell: the zone isn't part of the name),
-- "(Name) hi" (party), "Name>> hi" (tell from them), ">>Name : hi" (your tell to them).
local NAME_FORMS = {
    { '^()(%a+)()%[[^%]]*%]:' },
    { '^()(%a+)():' },
    { '^%(()(%a+)()%)' },
    { '^()(%a+)()>>' },
    { '^>>()(%a+)()' },
}
function M.SplitName(m)
    for _, f in ipairs(NAME_FORMS) do
        local a, name, b = m:match(f[1])
        if (a ~= nil) then return m:sub(1, a - 1), name, m:sub(b) end
    end
    return nil
end
local function DrawLine(m, nameColor)
    local words = {}
    local pos = 1
    -- The name gets the channel's color; what's before it ("(", ">>") and after it ("[Zone]:", ":") doesn't.
    local pre, name, rest = M.SplitName(m)
    if (name ~= nil and nameColor ~= nil) then
        if (pre ~= '') then words[#words + 1] = { pre, false, glue = true } end
        words[#words + 1] = { name, nameColor, glue = (pre ~= '') }
        local tail = rest:match('^(%S*)')
        if (tail ~= '') then words[#words + 1] = { tail, false, glue = true } end
        m = rest:sub(#tail + 1)
    end
    while (pos <= #m) do
        local a, b = m:find('%b{}', pos)
        local plain = m:sub(pos, (a or (#m + 1)) - 1)
        for w in plain:gmatch('%S+') do words[#words + 1] = { w, false } end
        if (a == nil) then break end
        for w in m:sub(a, b):gmatch('%S+') do words[#words + 1] = { w, true } end
        pos = b + 1
    end
    local maxW = imgui.GetContentRegionAvail()
    if (type(maxW) ~= 'number' or maxW < 50) then maxW = 50 end
    local space = imgui.CalcTextSize(' ')
    local used = 0
    for _, w in ipairs(words) do
        local width = imgui.CalcTextSize(w[1])
        if (w.glue and used > 0) then
            imgui.SameLine(0, 0) -- part of the same word (no space between "(", the name and ")")
            used = used + width
        elseif (used > 0 and used + space + width <= maxW) then
            imgui.SameLine(0, space)
            used = used + space + width
        else
            used = width
        end
        if (type(w[2]) == 'table') then imgui.TextColored(w[2], w[1])
        elseif (w[2]) then imgui.TextColored(AT_COLOR, w[1]) else imgui.TextUnformatted(w[1]) end
    end
    if (#words == 0) then imgui.Text('') end
end

function M.Draw()
    if (H.all == nil) then Load() end
    H.fChar = info.HistChar and info.HistChar() or nil -- the character picked at the top of the window
    local gh = info.gilhist
    local rows, months = {}, {}
    for char, e in pairs(H.all) do
        if (H.fChar == nil or H.fChar == char) then
            for i, r in ipairs(e.rows or {}) do
                rows[#rows + 1] = { char = char, r = r, i = i } -- i: saved order, for lines in the same second
                months[os.date('%Y-%m', r.t or 0)] = true
            end
        end
    end

    local LX = 110
    local p, list
    imgui.Text('Channel:'); imgui.SameLine(LX)
    list = { { 'All channels' } }
    for _, c in ipairs(CHANNELS) do list[#list + 1] = { c, c } end
    p = gh.Combo('##chch', 'Channel', H.fCh or 'All channels', list)
    if (p) then H.fCh = p[2] end
    imgui.Text('Date:'); imgui.SameLine(LX)
    gh.DateCombo('##chdate', H, months)
    imgui.Text('Search:'); imgui.SameLine(LX)
    imgui.SetNextItemWidth(220)
    imgui.InputText('##chsearch', H.search, 64)
    imgui.SameLine(); imgui.TextDisabled('a name or words')
    if (imgui.Button('Clear filters##ch')) then H.fChar, H.fCh, H.fDate, H.fMonth, H.search[1] = nil, nil, 0, nil, '' end
    imgui.Separator()

    local q = H.search[1]:lower()
    local shown = {}
    for _, x in ipairs(rows) do
        local r = x.r
        local ok = (H.fCh == nil or r.c == H.fCh) and gh.DateOk(H, r.t or 0)
        if (ok and q ~= '') then ok = (r.m or ''):lower():find(q, 1, true) ~= nil end
        if (ok) then shown[#shown + 1] = x end
    end
    local total = #shown
    -- Newest first; lines in the same second keep the order they came in.
    table.sort(shown, function(a, b)
        if ((a.r.t or 0) ~= (b.r.t or 0)) then return (a.r.t or 0) > (b.r.t or 0) end
        return a.i > b.i
    end)
    -- Only the newest 1500 are listed, picked BEFORE a header sort: sorting by Date and time
    -- oldest-first used to list the oldest 1500 lines, so new chat never showed up.
    for k = #shown, 1501, -1 do shown[k] = nil end
    imgui.Text(string.format('%d lines', total))
    if (total > 1500) then imgui.SameLine(); imgui.TextDisabled('(the newest 1500 are listed; search or filter to find older lines)') end
    if (#rows == 0) then imgui.TextDisabled('No chat saved yet. Say, tell, party, linkshell, shout, yell and system lines are saved from now on while the addon runs.') end

    local cols = { 'Date and time', 'Channel', 'Line' }
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable, ImGuiTableFlags_SizingFixedFit or 0x2000) -- columns fit their text
    if (imgui.BeginTable('##chathist', #cols, flags, { 0, -4 })) then
        imgui.TableSetupScrollFreeze(0, 1)
        for i, c in ipairs(cols) do
            if (i == #cols) then imgui.TableSetupColumn(c, ImGuiTableColumnFlags_WidthStretch or 0) else imgui.TableSetupColumn(c) end
        end
        local st = info.SortHeader('chathist', cols)
        info.SortRows(shown, st, {
            function(x) return x.r.t or 0 end,
            function(x) return x.r.c end,
            function(x) return x.r.m end,
        })
        local limit = math.min(#shown, 1500)
        for i = 1, limit do
            local x = shown[i]
            local r = x.r
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0); imgui.Text(os.date('%Y-%m-%d %H:%M:%S', r.t or 0))
            imgui.TableSetColumnIndex(1); imgui.TextColored(COLORS[r.c] or { 1, 1, 1, 1 }, r.c or '?')
            imgui.TableSetColumnIndex(2); DrawLine(r.m or '', (r.c ~= 'System') and (COLORS[r.c] or { 1, 1, 1, 1 }) or nil) -- system lines have no speaker
        end
        imgui.EndTable()
    end
end

info.chathist = M
return M
end
