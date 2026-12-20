-- InfoManager: extras for the Items window panel (the on-screen Gil / items panel).
--  * Bag fullness column to the right of the panel, with the bags to show and XIUI-style
--    color steps set in Settings > Bags & reminders.
--  * Gil session tracking (gain since the session started and gil per hour), like XIUI's gil tracker.
--  * Item reminders: a small toggle next to each item row; while it is on and you have none of
--    that item outside town, a popup says so. Warp is special: Instant Warp, a Warp Cudgel, or
--    Black Mage (main or sub) level 17+ with the Warp spell all count as having warp.
--  * Bag sort: click a bag in the fullness column to sort it (the same request as the game's
--    own Sort), and an optional sort of the chosen bags after each zone.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local WARP_SPELL = 262
local WARP_KEYS = { instantwarp = true, warpcudgel = true }
local SORTABLE = { 0, 5, 6, 7, 8, 10, 11, 12 } -- bags you carry (sorting in a Mog House bag also works there)

local S = C.Load('panel_extras.lua') or {}
local function Def(t, k, v) if (t[k] == nil) then t[k] = v end end
S.bags = S.bags or {}
Def(S.bags, 'on', true)
Def(S.bags, 'show', { [0] = true, [5] = true, [6] = true, [7] = true, [8] = true })
Def(S.bags, 't1', 75)
Def(S.bags, 't2', 90)
Def(S.bags, 'c0', { 1, 1, 1, 1 })
Def(S.bags, 'c1', { 1.0, 0.75, 0.3, 1 })
Def(S.bags, 'c2', { 1.0, 0.35, 0.35, 1 })
Def(S.bags, 'free', false)
S.gil = S.gil or {}
Def(S.gil, 'on', true)
Def(S.gil, 'perHour', true)
Def(S.gil, 'resetOnLoad', false)
Def(S.gil, 'sessions', {})
S.remind = S.remind or {}
Def(S.remind, 'icons', true)
Def(S.remind, 'items', {})
S.sort = S.sort or {}
Def(S.sort, 'click', true)
Def(S.sort, 'auto', false)
Def(S.sort, 'bags', { [0] = true })
local function Save() C.Save('panel_extras.lua', S) end

-- ----- gil session -----
local seenThisLoad = {}
local function Session()
    local name = C.PlayerName()
    if (name == nil or not C.InGame()) then return nil end
    local gil = C.Gil()
    local s = S.gil.sessions[name]
    if (s == nil or (S.gil.resetOnLoad and not seenThisLoad[name])) then
        s = { start = os.time(), gil = gil }
        S.gil.sessions[name] = s
        Save()
    end
    seenThisLoad[name] = true
    return s, gil
end
function M.ResetSession()
    local name = C.PlayerName()
    if (name == nil) then return end
    S.gil.sessions[name] = { start = os.time(), gil = C.Gil() }
    Save()
end

info.tallyRows = function(lines, scale)
    if (not S.gil.on) then return end
    local s, gil = Session()
    if (s == nil) then return end
    local diff = gil - (s.gil or gil)
    local col = (diff > 0) and { 0.4, 1.0, 0.4, 1 } or ((diff < 0) and { 1.0, 0.4, 0.4, 1 } or { 0.85, 0.85, 0.85, 1 })
    local sign = (diff > 0) and '+' or ''
    lines[#lines + 1] = { 'Session: ' .. sign .. ctx.fmt(diff) .. '  (' .. C.FmtDuration(os.time() - s.start) .. ')', col, nil, 0, 2.5, scale }
    if (S.gil.perHour) then
        local hrs = math.max(os.time() - s.start, 60) / 3600
        local ph = math.floor(diff / hrs)
        lines[#lines + 1] = { 'Gil/hr: ' .. ((ph > 0) and '+' or '') .. ctx.fmt(ph), col, nil, 0, 2.6, scale }
    end
end

-- ----- item reminders -----
local dismissZone, dismissLoad = {}, {}
local cache = { t = 0, missing = {} }

local function CanCastWarp()
    local mj, ml, sj, sl = C.Jobs()
    if (not ((mj == 4 and ml >= 17) or (sj == 4 and sl >= 17))) then return false end
    return C.HasSpell(WARP_SPELL)
end
local function CountByName(name)
    local it = C.ItemByName(name)
    if (it == nil) then return 0 end
    return (C.CountItem(it.Id))
end
local function DefByKey(key)
    for _, d in ipairs(info.tallycfg.Defs()) do if (d.key == key) then return d end end
    return nil
end
local function ItemName(d) return d.name or d.label end

-- Items with a reminder on that you have none of (a warp row is one "Warp" entry).
local function Missing()
    if (os.clock() - cache.t < 3) then return cache.missing end
    cache.t = os.clock()
    local out = {}
    local warpDone = false
    for key, on in pairs(S.remind.items) do
        if (on and not dismissZone[key] and not dismissLoad[key]) then
            if (WARP_KEYS[key]) then
                if (not warpDone) then
                    warpDone = true
                    if (CountByName('Instant Warp') == 0 and CountByName('Warp Cudgel') == 0 and not CanCastWarp()) then
                        out[#out + 1] = { key = key, label = 'a way to warp (Instant Warp, Warp Cudgel, or BLM 17+ with the Warp spell)' }
                    end
                end
            else
                local d = DefByKey(key)
                if (d ~= nil and CountByName(ItemName(d)) == 0) then out[#out + 1] = { key = key, label = d.label } end
            end
        end
    end
    table.sort(out, function(a, b) return a.label < b.label end)
    cache.missing = out
    return out
end

local function AllKeysFor(m)
    if (WARP_KEYS[m.key]) then return { 'instantwarp', 'warpcudgel' } end
    return { m.key }
end

local function DrawReminder()
    if (not C.InGame() or C.InTown()) then return end
    local miss = Missing()
    if (#miss == 0) then return end
    local n = info.theme.Push()
    imgui.SetNextWindowSize({ 360, 0 }, ImGuiCond_FirstUseEver or 4)
    local flags = bit.bor(ImGuiWindowFlags_NoCollapse or 32, ImGuiWindowFlags_AlwaysAutoResize or 64)
    if (imgui.Begin('Item reminder##imremind', nil, flags)) then
        for i, m in ipairs(miss) do
            imgui.TextColored({ 1.0, 0.75, 0.3, 1 }, 'You have no ' .. m.label .. '.')
            if (imgui.SmallButton('Until I zone##rz' .. i)) then
                for _, k in ipairs(AllKeysFor(m)) do dismissZone[k] = true end
                cache.t = 0
            end
            imgui.SameLine()
            if (imgui.SmallButton('Until reload##rl' .. i)) then
                for _, k in ipairs(AllKeysFor(m)) do dismissLoad[k] = true end
                cache.t = 0
            end
            imgui.SameLine()
            if (imgui.SmallButton('Turn off##ro' .. i)) then
                for _, k in ipairs(AllKeysFor(m)) do S.remind.items[k] = nil end
                Save()
                cache.t = 0
            end
            C.Tip('Turns this reminder off for good. Turn it back on with the dot next to the item on the panel.')
        end
        imgui.TextDisabled('Shown outside town. Get one before heading out.')
    end
    imgui.End()
    info.theme.Pop(n)
end

info.tallyIconW = function() return S.remind.icons and 16 or 0 end

-- ----- bag sort -----
local sortQueue, nextSortAt, lastSort = {}, 0, {}
local function QueueSort(bag)
    for _, b in ipairs(sortQueue) do if (b == bag) then return end end
    sortQueue[#sortQueue + 1] = bag
end
local function SortTick()
    if (#sortQueue == 0 or os.clock() < nextSortAt or not C.InGame()) then return end
    local bag = table.remove(sortQueue, 1)
    -- The server ignores (and can flag) two sorts of one bag within a second, so keep them apart.
    if (lastSort[bag] ~= nil and os.clock() - lastSort[bag] < 3) then return end
    lastSort[bag] = os.clock()
    nextSortAt = os.clock() + 1.5
    pcall(function()
        AshitaCore:GetPacketManager():AddOutgoingPacket(0x3A, { 0x3A, 0x04, 0x00, 0x00, bag, 0x00, 0x00, 0x00 })
    end)
end

local function BagName(id)
    for _, b in ipairs(C.BAGS) do if (b.id == id) then return b.name end end
    return 'Bag ' .. id
end

-- ----- drawing next to the panel -----
local function U32(c) return imgui.GetColorU32(c) end
local function In(mx, my, r) return mx ~= nil and mx >= r[1] and mx <= r[3] and my >= r[2] and my <= r[4] end

info.tallyAfter = function(p)
    local dl = p.dl
    -- Reminder toggles: a dot at the right of each item row (filled = reminder on).
    if (S.remind.icons and not p.collapsed) then
        for i, l in ipairs(p.lines) do
            local key = l[7]
            if (key ~= nil) then
                local h = p.LH(l)
                local r = 4.5
                local cx, cy = p.x + p.w - 6, p.rowY[i] + h / 2 - 1
                local rect = { cx - 7, cy - 7, cx + 7, cy + 7 }
                local on = S.remind.items[key] == true
                local hover = In(p.mx, p.my, rect)
                if (on) then
                    dl:AddCircleFilled({ cx, cy }, r, U32({ 1.0, 0.8, 0.2, 1 }))
                else
                    dl:AddCircle({ cx, cy }, r, U32(hover and { 1, 1, 1, 0.9 } or { 1, 1, 1, 0.35 }), 12, 1.2)
                end
                if (hover) then
                    pcall(imgui.SetTooltip, on and 'Reminder on: a popup tells you when you have none outside town. Click to turn off.'
                        or 'Click to get a popup when you have none of this outside town.')
                end
                p.clicks[#p.clicks + 1] = { rect[1], rect[2], rect[3], rect[4], function()
                    S.remind.items[key] = (not on) or nil
                    dismissZone[key], dismissLoad[key] = nil, nil
                    cache.t = 0
                    Save()
                end }
            end
        end
    end

    -- Bag fullness column.
    if (not S.bags.on or p.collapsed) then return end
    local rows = {}
    for _, b in ipairs(C.BAGS) do
        if (S.bags.show[b.id]) then
            local used, max = C.BagUsage(b.id)
            if (max > 0) then rows[#rows + 1] = { id = b.id, name = b.name, used = used, max = max } end
        end
    end
    if (#rows == 0) then return end
    local lh = imgui.GetTextLineHeightWithSpacing()
    local texts, w = {}, imgui.CalcTextSize('Bags')
    if (type(w) == 'table') then w = w.x or w[1] end
    for i, r in ipairs(rows) do
        local t = S.bags.free and string.format('%s: %d free', r.name, r.max - r.used) or string.format('%s: %d/%d', r.name, r.used, r.max)
        texts[i] = t
        local tw = imgui.CalcTextSize(t)
        if (type(tw) == 'table') then tw = tw.x or tw[1] end
        w = math.max(w, tw)
    end
    local bx, by = p.x + p.w + 6 + 8, p.y
    local bh = lh * (#rows + 1) + 4
    dl:AddRectFilled({ bx - 6, by - 4 }, { bx + w + 6, by + bh - 2 }, U32(p.bg), 4)
    dl:AddText({ bx, by }, U32({ 1, 1, 1, 0.7 }), 'Bags')
    for i, r in ipairs(rows) do
        local pct = (r.used / r.max) * 100
        local col = S.bags.c0
        if (r.used >= r.max or pct >= (tonumber(S.bags.t2) or 90)) then col = S.bags.c2
        elseif (pct >= (tonumber(S.bags.t1) or 75)) then col = S.bags.c1 end
        local ry = by + lh * i + 4
        local rect = { bx - 4, ry - 1, bx + w + 4, ry + lh - 2 }
        local hover = S.sort.click and In(p.mx, p.my, rect)
        if (hover) then
            dl:AddRectFilled({ rect[1], rect[2] }, { rect[3], rect[4] }, U32(p.btnColH), 3)
            pcall(imgui.SetTooltip, 'Click to sort ' .. r.name .. ' (same as the game\'s Sort).')
        end
        dl:AddText({ bx, ry }, U32(col), texts[i])
        if (S.sort.click) then
            local id = r.id
            p.clicks[#p.clicks + 1] = { rect[1], rect[2], rect[3], rect[4], function() QueueSort(id) end }
        end
    end
end

-- ----- events -----
local autoAt = nil
function M.present()
    if (info.settings.On('tally')) then
        local ok, err = pcall(DrawReminder)
        if (not ok) then info.modErrors['im_items.lua:reminder'] = tostring(err) end
    end
    if (autoAt ~= nil and os.clock() >= autoAt and C.InGame()) then
        autoAt = nil
        for _, id in ipairs(SORTABLE) do if (S.sort.bags[id]) then QueueSort(id) end end
    end
    SortTick()
end

function M.packet_in(e)
    if (e.id == 0x00A) then -- zone in
        dismissZone = {}
        cache.t = 0
        if (S.sort.auto) then autoAt = os.clock() + 12 end
    end
end

function M.command(cmd, args)
    if (cmd ~= 'imgil' and cmd ~= 'bagsort') then return false end
    if (cmd == 'imgil') then
        if (args[2] == 'reset') then M.ResetSession(); ctx.say('Gil session reset.') else ctx.say('/imgil reset - start a new gil session') end
        return true
    end
    for _, id in ipairs(SORTABLE) do if (S.sort.bags[id]) then QueueSort(id) end end
    ctx.say('Sorting the bags ticked in Settings > Bags & reminders.')
    return true
end

-- ----- settings page -----
local function Check(label, t, k, tip)
    local v = { t[k] == true }
    if (imgui.Checkbox(label, v)) then t[k] = v[1]; Save() end
    if (tip) then C.Tip(tip) end
end

local function DrawSettings()
    imgui.Text('Bag fullness column')
    Check('Show the bag column next to the Items window panel', S.bags, 'on')
    Check('Show free slots instead of used / max', S.bags, 'free')
    imgui.Text('Bags to show:')
    for i, b in ipairs(C.BAGS) do
        if (b.id ~= 3) then
            if ((i - 1) % 5 ~= 0) then imgui.SameLine() end
            local v = { S.bags.show[b.id] == true }
            if (imgui.Checkbox(b.name .. '##bs' .. b.id, v)) then S.bags.show[b.id] = v[1] or nil; Save() end
        end
    end
    imgui.PushItemWidth(120)
    local t1, t2 = { tonumber(S.bags.t1) or 75 }, { tonumber(S.bags.t2) or 90 }
    if (imgui.SliderInt('Warning from % full', t1, 1, 100)) then S.bags.t1 = t1[1]; Save() end
    if (imgui.SliderInt('Danger from % full', t2, 1, 100)) then S.bags.t2 = t2[1]; Save() end
    imgui.PopItemWidth()
    local flags = ImGuiColorEditFlags_NoInputs or 32
    if (imgui.ColorEdit4('Normal##bc0', S.bags.c0, flags)) then Save() end
    imgui.SameLine()
    if (imgui.ColorEdit4('Warning##bc1', S.bags.c1, flags)) then Save() end
    imgui.SameLine()
    if (imgui.ColorEdit4('Danger / full##bc2', S.bags.c2, flags)) then Save() end
    imgui.Separator()

    imgui.Text('Gil session')
    Check('Show gil gained this session on the panel', S.gil, 'on')
    Check('Also show gil per hour', S.gil, 'perHour')
    Check('Start a new session each time the addon loads', S.gil, 'resetOnLoad', 'Off: the session keeps going across reloads until you press Reset.')
    if (imgui.Button('Reset session now')) then M.ResetSession() end
    C.Tip('Also: /imgil reset')
    imgui.Separator()

    imgui.Text('Item reminders')
    Check('Show the reminder dots on the panel', S.remind, 'icons')
    imgui.TextDisabled('Click the dot next to an item on the panel. While it is on, a popup shows when you have')
    imgui.TextDisabled('none of that item outside town. Warp counts Instant Warp, Warp Cudgel, and BLM 17+ with Warp.')
    local any = false
    for key, on in pairs(S.remind.items) do
        if (on) then
            local d = DefByKey(key)
            any = true
            imgui.BulletText(d and d.label or key)
            imgui.SameLine()
            if (imgui.SmallButton('Turn off##rmo' .. key)) then S.remind.items[key] = nil; Save(); cache.t = 0 end
        end
    end
    if (not any) then imgui.TextDisabled('No reminders on.') end
    imgui.Separator()

    imgui.Text('Bag sorting')
    Check('Click a bag in the bag column to sort it', S.sort, 'click')
    Check('Sort the bags below a few seconds after each zone', S.sort, 'auto',
        'Sends the same request as the game\'s Sort button, one bag at a time, 1.5 seconds apart.\nIt is sent without a click, so leave it off if you would rather not automate anything.')
    for i, id in ipairs(SORTABLE) do
        if ((i - 1) % 4 ~= 0) then imgui.SameLine() end
        local v = { S.sort.bags[id] == true }
        if (imgui.Checkbox(BagName(id) .. '##sb' .. id, v)) then S.sort.bags[id] = v[1] or nil; Save() end
    end
    if (imgui.Button('Sort these bags now')) then
        for _, id in ipairs(SORTABLE) do if (S.sort.bags[id]) then QueueSort(id) end end
    end
    C.Tip('Also: /bagsort')
end

M.settings = { { name = 'Bags & reminders', draw = DrawSettings } }
return M
end
