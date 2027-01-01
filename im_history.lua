-- InfoManager: Item history (shown in the History tab, "Items"). Every time the total count of an
-- item on this character goes up or down, a row is saved: when, which item, how many came or went,
-- and the likely source (trade with who, NPC shop, Auction House, delivery box, NPC, monster drop)
-- taken from the same clues the Gil history uses. Moving an item between your own bags is not a
-- change (totals over every bag are compared). Saved per character in item_history.lua.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}
local MAX_ROWS = 3000

local H = { all = nil, snap = nil, snapChar = nil, pending = nil, nextAt = 0, zoneAt = 0, zoning = false,
    recent = {}, fChar = nil, fDir = 0, fSrc = nil, fDate = 0, fMonth = nil, search = { '' } }

local function Load() H.all = C.Load('item_history.lua') or {} end
local function Save() C.Save('item_history.lua', H.all) end

-- Total count of every item over all bags: { [id] = count }, or nil while bags look unloaded.
local function Snapshot()
    local t, any = {}, false
    local ok = pcall(function()
        local inv = C.Mem():GetInventory()
        for _, b in ipairs(C.BAGS) do
            local max = inv:GetContainerCountMax(b.id) or 0
            for j = 1, max do
                local e = inv:GetContainerItem(b.id, j)
                if (e ~= nil and e.Id ~= 0 and e.Id ~= 65535) then
                    t[e.Id] = (t[e.Id] or 0) + ((e.Count ~= nil and e.Count > 0) and e.Count or 1)
                    any = true
                end
            end
        end
    end)
    if (not ok or not any) then return nil end
    return t
end

local function Diff(a, b)
    local out = {}
    for id, n in pairs(b) do
        local d = n - (a[id] or 0)
        if (d ~= 0) then out[#out + 1] = { id = id, d = d } end
    end
    for id, n in pairs(a) do
        if (b[id] == nil) then out[#out + 1] = { id = id, d = -n } end
    end
    return out
end

local function Same(a, b)
    for id, n in pairs(a) do if (b[id] ~= n) then return false end end
    for id, n in pairs(b) do if (a[id] ~= n) then return false end end
    return true
end

local function ChangeText(id, d)
    return string.format('%s%d %s', d > 0 and '+' or '', d, C.ItemName(id))
end

-- Item changes in the last `secs` seconds that no gil row has claimed yet, as text.
function M.RecentText(secs)
    local now, parts = os.time(), {}
    for _, r in ipairs(H.recent) do
        if (not r.claimed and now - r.t <= secs) then
            parts[#parts + 1] = ChangeText(r.id, r.d)
            r.claimed = true
        end
    end
    return table.concat(parts, ', ')
end

local function Commit(char, changes, srcOverride)
    if (H.all == nil) then Load() end
    local e = H.all[char] or { rows = {} }
    H.all[char] = e
    e.snap = H.snap -- kept in the file so changes while the addon is off show up after a reload
    local src, who = 'Other', nil
    if (srcOverride ~= nil) then src = srcOverride
    elseif (info.gilhist and info.gilhist.Explain) then
        local ok, s, w = pcall(info.gilhist.Explain)
        if (ok) then src, who = s or 'Other', w end
    end
    local now = os.time()
    local texts = {}
    for _, c in ipairs(changes) do
        e.rows[#e.rows + 1] = { t = now, id = c.id, n = C.ItemName(c.id), d = c.d, src = src, who = who }
        texts[#texts + 1] = ChangeText(c.id, c.d)
        H.recent[#H.recent + 1] = { t = now, id = c.id, d = c.d }
    end
    while (#e.rows > MAX_ROWS) do table.remove(e.rows, 1) end
    while (#H.recent > 50) do table.remove(H.recent, 1) end
    -- If a gil change was just recorded, these items belong to it (bought, sold, traded).
    if (info.gilhist and info.gilhist.Attach and #texts > 0) then
        local ok, done = pcall(info.gilhist.Attach, char, table.concat(texts, ', '), 15)
        if (ok and done) then
            for i = #H.recent - #changes + 1, #H.recent do H.recent[i].claimed = true end
        end
    end
    Save()
end

function M.present()
    if (not info.settings.Tab('History')) then H.snapChar = nil; return end
    local now = os.clock()
    if (now < H.nextAt) then return end
    H.nextAt = now + 2
    if (H.zoning or now - H.zoneAt < 6 or not C.InGame()) then return end
    local char = C.PlayerName()
    if (char == nil) then return end
    local snap = Snapshot()
    if (snap == nil) then return end
    if (H.snapChar ~= char or H.snap == nil) then
        H.snapChar, H.snap, H.pending = char, snap, nil
        -- Compare with the bags saved last time: what changed while the addon wasn't running.
        if (H.all == nil) then Load() end
        local e = H.all[char]
        if (e ~= nil and type(e.snap) == 'table') then
            local changes = Diff(e.snap, snap)
            if (#changes > 0 and #changes <= 80) then Commit(char, changes, 'While the addon was off'); return end
        end
        if (e == nil) then e = { rows = {} }; H.all[char] = e end
        if (e.snap == nil or not Same(e.snap, snap)) then e.snap = snap; Save() end
        return
    end
    if (Same(H.snap, snap)) then H.pending = nil; return end
    -- A change must hold for two reads in a row (bags can read half loaded for a moment).
    if (H.pending == nil or not Same(H.pending, snap)) then H.pending = snap; return end
    local changes = Diff(H.snap, snap)
    H.snap, H.pending = snap, nil
    if (#changes > 0 and #changes <= 80) then Commit(char, changes) end
end

function M.packet_in(e)
    if (e.id == 0x00B) then H.zoning = true
    elseif (e.id == 0x00A) then H.zoning = false; H.zoneAt = os.clock(); H.pending = nil end
end

-- ---------- drawing ----------
function M.Draw()
    if (H.all == nil) then Load() end
    H.fChar = info.HistChar and info.HistChar() or nil -- the character picked at the top of the window
    local gh = info.gilhist
    local pick = H.fChar
    local function Build()
    local rows, srcs, months = {}, {}, {}
    for char, e in pairs(H.all) do
        if (pick == nil or pick == char) then
            for i, r in ipairs(e.rows or {}) do
                rows[#rows + 1] = { char = char, r = r, i = i } -- i: saved order, for lines in the same second
                srcs[r.src or 'Other'] = true
                months[gh.MonthOf(r.t)] = true
            end
        end
    end
    local q = H.search[1]:lower()
    local shown = {}
    for _, x in ipairs(rows) do
        local r = x.r
        local ok = (H.fDir == 0 or (H.fDir == 1 and r.d > 0) or (H.fDir == 2 and r.d < 0))
            and (H.fSrc == nil or (r.src or 'Other') == H.fSrc) and gh.DateOk(H, r.t or 0)
        if (ok and q ~= '') then
            ok = ((r.n or '') .. ' ' .. (r.who or '') .. ' ' .. (r.src or '')):lower():find(q, 1, true) ~= nil
        end
        if (ok) then shown[#shown + 1] = x end
    end
    return { count = #rows, srcs = srcs, months = months, total = #shown, shown = gh.Newest(shown, 1500, function(x) return x.r end) }
    end
    local function Get()
        return gh.View(H, { n = 6, pick, H.fDir, H.fSrc, H.fDate, H.fMonth, H.search[1] }, gh.Sig(H.all, pick), Build)
    end
    local v = Get()
    local srcs, months = v.srcs, v.months

    local LX = 110
    local p, list
    imgui.Text('Direction:'); imgui.SameLine(info.Px(LX))
    local DIRS = { 'All', 'Came in', 'Went out' }
    list = {}
    for i, v in ipairs(DIRS) do list[i] = { v, i - 1 } end
    p = gh.Combo('##ihdir', 'Direction', DIRS[H.fDir + 1], list)
    if (p) then H.fDir = p[2] end
    imgui.Text('Source:'); imgui.SameLine(info.Px(LX))
    list = { { 'All sources' } }
    for _, s in ipairs(gh.SortedSet(srcs)) do list[#list + 1] = { s, s } end
    p = gh.Combo('##ihsrc', 'Source', H.fSrc or 'All sources', list)
    if (p) then H.fSrc = p[2] end
    imgui.Text('Date:'); imgui.SameLine(info.Px(LX))
    gh.DateCombo('##ihdate', H, months)
    imgui.Text('Item search:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##ihsearch', H.search, 64)
    imgui.SameLine(); imgui.TextDisabled('item, name or source')
    if (imgui.Button('Clear filters##ih')) then H.fChar, H.fDir, H.fSrc, H.fDate, H.fMonth, H.search[1] = nil, 0, nil, 0, nil, '' end
    imgui.Separator()

    v = Get() -- a filter may just have changed
    local shown = v.shown
    imgui.Text(string.format('%d rows', v.total))
    if (v.total > #shown) then
        imgui.SameLine(); imgui.TextDisabled('(the newest 1500 are listed; search or filter to find older rows)')
    end
    if (v.count == 0) then imgui.TextDisabled('No item changes recorded yet. Items that come and go are saved from now on while the addon runs.') end

    local cols = { 'Date and time', 'Item', 'Change', 'Source', 'From / to' }
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable, ImGuiTableFlags_SizingFixedFit or 0x2000) -- columns fit their text
    if (#shown == 0) then info.EmptyTable('##itemhist', 'itemhist', cols)
    elseif (imgui.BeginTable('##itemhist', #cols, flags, { 0, -4 })) then
        imgui.TableSetupScrollFreeze(0, 1)
        for _, c in ipairs(cols) do imgui.TableSetupColumn(c) end
        local st = info.SortHeader('itemhist', cols)
        shown = gh.Sorted(v, st, {
            function(x) return x.r.t or 0 end,
            function(x) return x.r.n end,
            function(x) return x.r.d end,
            function(x) return x.r.src or 'Other' end,
            function(x) return x.r.who end,
        })
        gh.DrawRows('itemhist', shown, function(x)
            local r = x.r
            imgui.TableSetColumnIndex(0); imgui.Text(os.date('%Y-%m-%d %H:%M:%S', r.t or 0))
            imgui.TableSetColumnIndex(1); imgui.Text(r.n or ('#' .. tostring(r.id)))
            imgui.TableSetColumnIndex(2)
            if (r.d > 0) then imgui.TextColored({ 0.45, 0.9, 0.45, 1 }, '+' .. r.d) else imgui.TextColored({ 1.0, 0.5, 0.45, 1 }, tostring(r.d)) end
            imgui.TableSetColumnIndex(3); imgui.Text(r.src or 'Other')
            imgui.TableSetColumnIndex(4); imgui.Text(r.who or '')
        end)
        imgui.EndTable()
    end
end

info.itemhist = M
return M
end
