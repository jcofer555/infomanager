-- InfoManager: extras for the Items window panel (the on-screen Gil / items panel).
--  * Bags window: how full each bag you pick is, with XIUI-style color steps (Settings > Bags).
--  * Gil session tracking (gain since the session started and gil per hour), like XIUI's gil tracker.
--  * Item reminders: a small toggle next to each item row; while it is on and you have none of
--    that item outside town, a popup says so. Warp is special: Instant Warp, a Warp Cudgel, or
--    Black Mage (main or sub) level 17+ with the Warp spell all count as having warp.
--    Each reminder can follow the panel row's jobs, be on for every job, or for jobs you pick.
--    The popup can stay open until you answer it or close itself after a set time, and it can be
--    snoozed for a while, until you zone, until reload, or turned off.
--  * The Bags window is its own window: drag it anywhere. It shows or hides from the Show / Hide bar,
--    next to the Gil and Items windows.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local WARP_SPELL = 262
local WARP_KEYS = { instantwarp = true, warpcudgel = true }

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
Def(S.bags, 'x', 0)            -- 0 = not placed yet (starts next to the panel)
Def(S.bags, 'y', 0)
Def(S.bags, 'hidden', false)   -- the Bags window's own Show / Hide
S.gil = S.gil or {}
Def(S.gil, 'on', true)
Def(S.gil, 'perHour', true)
Def(S.gil, 'resetOnLoad', false)
Def(S.gil, 'sessions', {})
S.remind = S.remind or {}
Def(S.remind, 'icons', true)
Def(S.remind, 'items', {})
Def(S.remind, 'jobs', {})      -- [key] = { mode = 'row' | 'any' | 'pick', set = { [jobId] = true } }
Def(S.remind, 'stay', 0)       -- seconds the popup stays before it hides until you zone; 0 = until answered
Def(S.remind, 'chars', {})     -- per character: [name] = { items = {}, jobs = {}, opts = {} }
S.sort = nil                   -- bag sorting was removed
local function Save() C.Save('panel_extras.lua', S) end

-- Reminders are per character. A character seen for the first time starts with a copy of the
-- reminders from before they were per character.
local function Copy(t)
    if (type(t) ~= 'table') then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = Copy(v) end
    return o
end
local noChar = { items = {}, jobs = {}, opts = {} }
local function R()
    local name = C.PlayerName()
    if (name == nil or name == '') then return noChar end
    local r = S.remind.chars[name]
    if (r == nil) then
        r = { items = Copy(S.remind.items) or {}, jobs = Copy(S.remind.jobs) or {} }
        S.remind.chars[name] = r
        Save()
    end
    r.items, r.jobs, r.opts = r.items or {}, r.jobs or {}, r.opts or {}
    return r
end

-- ----- gil session -----
local seenThisLoad = {}
local function Session()
    local name = C.PlayerName()
    if (name == nil or not C.InGame()) then return nil end
    local gil = C.Gil()
    local s = S.gil.sessions[name]
    -- Right after login the bags aren't loaded yet and gil reads 0: don't start a session from that.
    if ((gil or 0) <= 0 and not seenThisLoad[name]) then return nil end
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
local dismissZone, dismissLoad, snoozeUntil = {}, {}, {}
local cache = { t = 0, missing = {} }
local closed = {}   -- popup closed by itself: hidden until you zone or the next "remind again"
local state = {}    -- per reminder: { since, lastTold (os.clock), zone }
local stateWho = nil
local popup = { since = nil, holdUntil = nil, zone = nil } -- since: when the popup appeared; holdUntil: wait after zoning/login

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
local function ItemName(d) return d.name or d.item or d.label end

-- Each reminder's own options (the two warp items are one reminder, so they share theirs).
-- wait / again are in minutes, or seconds with secs set; low = remind at this many or fewer.
local function OptKey(key) return WARP_KEYS[key] and 'warp' or key end
local function Opt(key)
    local k, all = OptKey(key), R().opts
    local o = all[k]
    if (o == nil) then o = {}; all[k] = o end
    if (o.alert == nil) then o.alert = { chat = false, flash = false, sound = false } end -- only the popup until you pick more
    C.AlertDefaults(o.alert)
    return o
end
local function EveryOf(o) return math.max(o.secs and 10 or 1, tonumber(o.tmEvery) or (o.secs and 1800 or 30)) end
local function TimerId(key) return 'it:' .. (C.PlayerName() or '') .. ':' .. OptKey(key) end

-- Is this reminder on for the jobs you're on now? 'row' = the jobs the panel row is set to show
-- for (Item options), 'any' = every job, 'pick' = the jobs ticked for it (main or sub job counts).
local function JobMode(key)
    local j = R().jobs[key]
    if (j == nil) then j = { mode = 'row', set = {} }; R().jobs[key] = j end
    j.set = j.set or {}
    return j
end
local function ForMyJobs(key)
    local j = JobMode(key)
    if (j.mode == 'any') then return true end
    local mj, _, sj = C.Jobs()
    if (j.mode == 'pick') then
        if (next(j.set) == nil) then return true end
        return j.set[mj] == true or (sj ~= nil and sj > 0 and j.set[sj] == true)
    end
    local d = DefByKey(key)
    if (d == nil) then return true end
    local ok, r = pcall(function()
        local c = info.tallycfg.Get(d)
        return info.tallycfg.ForJobs(c, mj, sj)
    end)
    return (not ok) or r ~= false
end

-- Items with a reminder on that you have none (or too few) of (a warp row is one "Warp" entry).
local function Missing()
    if (os.clock() - cache.t < 3) then return cache.missing end
    cache.t = os.clock()
    local out = {}
    local warpDone = false
    for key, on in pairs(R().items) do
        if (on and ForMyJobs(key)) then
            if (WARP_KEYS[key]) then
                if (not warpDone) then
                    warpDone = true
                    if (CountByName('Instant Warp') == 0 and CountByName('Warp Cudgel') == 0 and not CanCastWarp()) then
                        local d = DefByKey(key)
                        out[#out + 1] = { key = key, count = 0, label = (d ~= nil and d.renamed) and d.label or 'way to warp (Instant Warp, Warp Cudgel, or BLM 17+ with the Warp spell)' }
                    end
                end
            else
                local d = DefByKey(key)
                local n = (d ~= nil) and CountByName(ItemName(d)) or 0
                if (d ~= nil and n <= (tonumber(Opt(key).low) or 0)) then out[#out + 1] = { key = key, label = d.label, count = n } end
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

local function Line(m)
    if ((m.count or 0) > 0) then return 'Only ' .. m.count .. ' ' .. m.label .. ' left.' end
    return 'You have no ' .. m.label .. '.'
end
-- The ones to show in the popup now: each has its own wait, repeat, zone and town options, and tells you
-- in chat / with a flash / sound when it is due.
local function Due()
    local who, z, now = C.PlayerName(), C.ZoneId(), os.clock()
    if (who ~= stateWho) then state, closed, stateWho, cache.t = {}, {}, who, 0 end
    local town = C.InTown()
    local out, seen = {}, {}
    for _, m in ipairs(Missing()) do
        local o, k = Opt(m.key), OptKey(m.key)
        seen[k] = true
        local st = state[k]
        if (st == nil) then st = {}; state[k] = st end
        if (st.zone ~= z) then
            st.zone = z
            if (o.zoneReset ~= false) then st.since, st.lastTold = nil, nil end
        end
        local snoozed = snoozeUntil[m.key] ~= nil and os.time() < snoozeUntil[m.key]
        if (town and not o.town) then
            st.since, st.lastTold = nil, nil
        elseif (snoozed) then
            st.lastTold = nil -- tells you again when the snooze is over
        elseif (not dismissZone[m.key] and not dismissLoad[m.key]) then
            st.since = st.since or now
            local unit = o.secs and 1 or 60
            local again = (tonumber(o.again) or 0) * unit
            if (now - st.since >= (tonumber(o.wait) or 0) * unit) then
                if (st.lastTold == nil or (again > 0 and now - st.lastTold >= again)) then
                    st.lastTold = now
                    closed[k] = nil
                    if (C.AlertChat(o.alert)) then pcall(ctx.say, Line(m)) end
                    pcall(C.Alert, o.alert)
                end
                if (o.noPopup ~= true and not closed[k]) then out[#out + 1] = m end
            end
        end
    end
    for k in pairs(state) do if (not seen[k]) then state[k] = nil; closed[k] = nil end end -- you have it again
    return out
end

-- "Also use as a timer": the reminder also goes off on a set time, whether you have the item or not.
-- The countdown is a timer in im_timers.lua, id 'it:<character>:<item>'.
local timerAt = -10
local function ItemTimers(on)
    if (os.clock() - timerAt < 1 or info.timers == nil or info.timers.Repeat == nil or not C.InGame()) then return end
    if ((C.PlayerName() or '') == '') then return end
    timerAt = os.clock()
    local keep = {}
    if (on) then
        for _, d in ipairs(info.tallycfg.Defs()) do
            local o = R().items[d.key] and Opt(d.key) or nil
            if (o ~= nil and o.timer and not keep[TimerId(d.key)]) then
                local id = TimerId(d.key)
                keep[id] = true
                info.timers.Repeat(id, (WARP_KEYS[d.key] and not d.renamed) and 'Warp' or d.label, EveryOf(o) * (o.secs and 1 or 60), o.tmDay, o.tmHour)
            end
        end
    end
    info.timers.Keep('it:', keep)
end

local SNOOZE = { { '5 min', 300 }, { '15 min', 900 }, { '30 min', 1800 }, { '1 hour', 3600 }, { '2 hours', 7200 } }
local function DrawReminder()
    if (not C.InGame()) then popup.since = nil; popup.zone = nil; return end
    -- Wait 3 seconds after zoning (or logging in) so inventory and buffs load before checking.
    local z = C.ZoneId()
    if (z ~= popup.zone) then popup.zone = z; popup.holdUntil = os.clock() + 3 end
    if (popup.holdUntil and os.clock() < popup.holdUntil) then popup.since = nil; return end
    local miss = Due()
    if (#miss == 0) then popup.since = nil; return end
    popup.since = popup.since or os.clock()
    local stay = tonumber(S.remind.stay) or 0
    if (stay > 0 and os.clock() - popup.since >= stay) then
        -- Closed by itself: stays away until the next zone (or its next "remind again").
        for _, m in ipairs(miss) do closed[OptKey(m.key)] = true end
        popup.since = nil
        return
    end
    imgui.SetNextWindowSize({ 360, 0 }, ImGuiCond_FirstUseEver or 4)
    local flags = bit.bor(ImGuiWindowFlags_NoCollapse or 32, ImGuiWindowFlags_AlwaysAutoResize or 64)
    flags = bit.bor(flags, C.Layer('remind'))
    C.TextBegin('remind')
    if (C.Begin('Item reminder##imremind', nil, flags)) then
        for i, m in ipairs(miss) do
            imgui.TextColored({ 1.0, 0.75, 0.3, 1 }, Line(m))
            imgui.SetNextItemWidth(info.Px(110))
            if (imgui.BeginCombo('##rsn' .. i, 'Snooze...')) then
                for _, sn in ipairs(SNOOZE) do
                    if (imgui.Selectable(sn[1] .. '##rsn' .. i .. sn[2])) then
                        for _, k in ipairs(AllKeysFor(m)) do snoozeUntil[k] = os.time() + sn[2] end
                        cache.t = 0
                    end
                end
                -- Or any number of minutes you type.
                local sm = C.NumSlider('min##rsnm' .. i, tonumber(S.remind.snoozeMin) or 10, 1, 120, 1440, 140)
                if (sm ~= nil) then S.remind.snoozeMin = sm; Save() end
                imgui.SameLine()
                if (imgui.SmallButton('Snooze##rsnb' .. i)) then
                    for _, k in ipairs(AllKeysFor(m)) do snoozeUntil[k] = os.time() + (tonumber(S.remind.snoozeMin) or 10) * 60 end
                    cache.t = 0
                    pcall(imgui.CloseCurrentPopup)
                end
                imgui.EndCombo()
            end
            imgui.SameLine()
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
                for _, k in ipairs(AllKeysFor(m)) do R().items[k] = nil end
                Save()
                cache.t = 0
            end
            C.Tip('Turns this reminder off for good. Turn it back on with the dot next to the item on the panel.')
        end
        if (stay > 0) then
            imgui.TextDisabled(string.format('Closes in %ds.', math.max(0, math.ceil(stay - (os.clock() - popup.since)))))
        else
            imgui.TextDisabled('Shown until you answer it.')
        end
    end
    C.End()
    C.TextEnd()
end

info.tallyIconW = function() return S.remind.icons and 16 or 0 end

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
                local on = R().items[key] == true
                local hover = In(p.mx, p.my, rect)
                if (on) then
                    dl:AddCircleFilled({ cx, cy }, r, U32({ 1.0, 0.8, 0.2, 1 }))
                else
                    dl:AddCircle({ cx, cy }, r, U32(hover and { 1, 1, 1, 0.9 } or { 1, 1, 1, 0.35 }), 12, 1.2)
                end
                if (hover) then
                    pcall(imgui.SetTooltip, on and 'Reminder on (its options are in Reminders > Items). Click to turn off.'
                        or 'Click to be reminded when you have none of this outside town.')
                end
                p.clicks[#p.clicks + 1] = { rect[1], rect[2], rect[3], rect[4], function()
                    R().items[key] = (not on) or nil
                    dismissZone[key], dismissLoad[key] = nil, nil
                    cache.t = 0
                    Save()
                end }
            end
        end
    end

end

-- ----- Bags window (its own window; Show / Hide is on the bar in infomanager.lua) -----
local bagsFirst = true
if (info.RegisterPos ~= nil) then
    info.RegisterPos('bags', function() return { S.bags.x, S.bags.y, S.bags.b or false } end, function(t)
        if (not tonumber(t[1]) or not tonumber(t[2])) then return end
        S.bags.x, S.bags.y = t[1], t[2]
        S.bags.b = tonumber(t[3]) or nil
        bagsFirst = true
        Save()
    end)
end
-- Bags in the order you set (Settings > Bags). S.bags.order = list of bag ids;
-- bags missing from it keep their normal order after the ones you placed.
local function BagOrder()
    local list, seen = {}, {}
    local byId = {}
    for _, b in ipairs(C.BAGS) do byId[b.id] = b end
    for _, id in ipairs(type(S.bags.order) == 'table' and S.bags.order or {}) do
        if (byId[id] ~= nil and not seen[id]) then list[#list + 1] = byId[id]; seen[id] = true end
    end
    for _, b in ipairs(C.BAGS) do if (not seen[b.id]) then list[#list + 1] = b end end
    return list
end
local function MoveBag(id, dir)
    local ids = {}
    for _, b in ipairs(BagOrder()) do if (S.bags.show[b.id]) then ids[#ids + 1] = b.id end end
    for i, v in ipairs(ids) do
        if (v == id) then
            C.MoveTo(ids, i, (dir <= -2) and 1 or ((dir >= 2) and #ids or (i + dir)))
            break
        end
    end
    S.bags.order = ids
    Save()
end
local function BagRows()
    local rows = {}
    for _, b in ipairs(BagOrder()) do
        if (S.bags.show[b.id]) then
            local used, max = C.BagUsage(b.id)
            -- Safe 2 is reported with slots even where it can't be used (it isn't in HorizonXI's era),
            -- so it only shows once something is actually in it.
            if (max > 0 and not (b.id == 9 and used == 0)) then rows[#rows + 1] = { id = b.id, name = b.name, used = used, max = max } end
        end
    end
    return rows
end
-- The window keeps its bottom edge where you put it (S.bags.b) and grows or shrinks upward, or its
-- top edge (S.bags.y) and grows downward (C.GrowsDown, picked in Settings).
-- It follows the window while you drag it (so letting go never snaps it back) and writes the
-- file once the mouse is up.
local bagsDirty = false
local bagsMoving = false
local bagsFrames = 0
local function SavePos()
    local ok, wx, wy = pcall(imgui.GetWindowPos)
    if (not ok) then return end
    if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
    local wh = imgui.GetWindowHeight()
    if (wx == nil or type(wh) ~= 'number') then return end
    local b = wy + wh
    -- Only a Shift drag changes the saved spot. (Before, a height change on the first frame after
    -- a reload could be saved as a new spot, so the window crept between reloads.)
    bagsFrames = bagsFrames + 1
    if (S.bags.b == nil and not bagsMoving and bagsFrames > 3) then S.bags.b = b; bagsDirty = true end
    local down = C.GrowsDown('bags')
    local edge, saved = down and wy or b, down and S.bags.y or S.bags.b
    if (bagsMoving) then
        if (math.abs(wx - (S.bags.x or 0)) > 0.5 or math.abs(edge - (saved or 0)) > 0.5) then
            S.bags.x, S.bags.y, S.bags.b = wx, wy, b
            bagsDirty = true
        end
    elseif (bagsFrames > 3) then
        -- The edge that moves is kept current, so changing the direction leaves the window in place.
        if (down) then S.bags.b = b else S.bags.y = wy end
    end
    if (bagsDirty and not imgui.IsMouseDown(0)) then bagsDirty = false; Save() end
end
local function DrawBags()
    if (not S.bags.on or S.bags.hidden or not C.InGame()) then return end
    if ((S.bags.x or 0) == 0 and (S.bags.y or 0) == 0) then S.bags.x, S.bags.y = 420, 300 end
    -- Shift + drag to move it (like the Gil and Items windows); a drag started with Shift keeps going.
    -- Without Shift it is pinned to its spot every frame, so a plain drag can't move it.
    local okS, shift = pcall(function() return imgui.GetIO().KeyShift end)
    bagsMoving = (okS and shift == true) or (bagsMoving and imgui.IsMouseDown(0))
    if (S.bags.b == nil or C.GrowsDown('bags')) then
        -- Growing down: the top edge stays put. (Older saves only have the top edge too: placed by
        -- it once, then the bottom edge is remembered.)
        if (bagsFirst or not bagsMoving) then imgui.SetNextWindowPos({ S.bags.x, S.bags.y }, ImGuiCond_Always) end
    elseif (bagsFirst or not bagsMoving) then
        imgui.SetNextWindowPos({ S.bags.x, S.bags.b }, ImGuiCond_Always, { 0, 1 })
    end
    bagsFirst = false
    local th = info.theme.Push()
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoResize, ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoFocusOnAppearing)
    if (not bagsMoving) then flags = bit.bor(flags, ImGuiWindowFlags_NoMove or 4) end
    flags = bit.bor(flags, C.Layer('bags'))
    pcall(info.snap.Before, 'infomanager:bags')
    C.TextBegin('bags')
    if (imgui.Begin('Bags##imbagswin', { true }, flags)) then
        pcall(info.snap.After, 'infomanager:bags')
        do
            for _, r in ipairs(BagRows()) do
                local pct = (r.used / r.max) * 100
                local col = S.bags.c0
                if (r.used >= r.max or pct >= (tonumber(S.bags.t2) or 90)) then col = S.bags.c2
                elseif (pct >= (tonumber(S.bags.t1) or 75)) then col = S.bags.c1 end
                local t = S.bags.free and string.format('%s: %d free', r.name, r.max - r.used) or string.format('%s: %d/%d', r.name, r.used, r.max)
                imgui.TextColored(col, t)
            end
        end
        SavePos()
    end
    imgui.End()
    C.TextEnd()
    info.theme.Pop(th)
end

-- Shown / hidden from the Show / Hide bar (infomanager.lua).
info.bags = {
    IsShown = function() return S.bags.on and not S.bags.hidden end,
    Toggle = function()
        if (not S.bags.on or S.bags.hidden) then S.bags.on, S.bags.hidden = true, false else S.bags.hidden = true end
        Save()
    end,
}

-- ----- gil goal -----
-- When this character's gil reaches the amount you set: a chat line (your text, {gil} = the amount)
-- and/or a screen flash and beep. Once per crossing: it re-arms after gil drops below again.
S.gilGoal = S.gilGoal or {}
Def(S.gilGoal, 'on', false)
Def(S.gilGoal, 'amount', 1000000)
Def(S.gilGoal, 'chat', true)
Def(S.gilGoal, 'text', 'Gil goal reached: {gil} gil!')
Def(S.gilGoal, 'told', {})     -- [character] = true once told (until gil drops below again)
S.gilGoal.alert = C.AlertDefaults(S.gilGoal.alert)
-- Gil falls below an amount (Settings > Gil).
S.gilLow = S.gilLow or {}
Def(S.gilLow, 'on', false)
Def(S.gilLow, 'amount', 100000)
Def(S.gilLow, 'chat', true)
Def(S.gilLow, 'text', 'Gil is below {amount}: {gil} gil.')
Def(S.gilLow, 'told', {})      -- [character] = true once told (until gil goes back up to the amount)
S.gilLow.alert = C.AlertDefaults(S.gilLow.alert)
local goalAt = -10
local function GilLowCheck(name, gil)
    local g = S.gilLow
    local amount = tonumber(g.amount) or 0
    if (not g.on or amount <= 0) then return end
    if (gil < amount) then
        if (not g.told[name]) then
            g.told[name] = true; Save()
            if (g.chat) then
                local fmt = (info.ctx and info.ctx.fmt) or tostring
                ctx.say((g.text or ''):gsub('{gil}', fmt(gil)):gsub('{amount}', fmt(amount)))
            end
            pcall(C.Alert, g.alert)
        end
    elseif (g.told[name]) then
        g.told[name] = nil; Save()
    end
end
local function GilGoalTick()
    if ((not S.gilGoal.on and not S.gilLow.on) or os.clock() - goalAt < 1 or not C.InGame()) then return end
    goalAt = os.clock()
    local name = C.Mem():GetParty():GetMemberName(0)
    local gil = C.Gil()
    -- 0 is also what it reads before the bags load after login, so it never counts.
    if (name == nil or name == '' or (gil or 0) <= 0) then return end
    GilLowCheck(name, gil)
    if (not S.gilGoal.on) then return end
    local amount = tonumber(S.gilGoal.amount) or 0
    if (amount <= 0) then return end
    if (gil >= amount) then
        if (not S.gilGoal.told[name]) then
            S.gilGoal.told[name] = true; Save()
            if (S.gilGoal.chat) then
                local fmt = (info.ctx and info.ctx.fmt) or tostring
                ctx.say((S.gilGoal.text or ''):gsub('{gil}', fmt(gil)))
            end
            pcall(C.Alert, S.gilGoal.alert)
        end
    elseif (S.gilGoal.told[name]) then
        S.gilGoal.told[name] = nil; Save()
    end
end
local function DrawGilGoal()
    local v = { S.gilGoal.on == true }
    if (imgui.Checkbox('Tell me when my gil goes above an amount##gg', v)) then S.gilGoal.on = v[1]; Save() end
    if (not S.gilGoal.on) then return end
    imgui.Indent(16)
    local a = { tonumber(S.gilGoal.amount) or 0 }
    imgui.SetNextItemWidth(info.Px(160))
    if (imgui.InputInt('Amount##ggamt', a, 10000, 100000)) then S.gilGoal.amount = math.max(0, a[1]); S.gilGoal.told = {}; Save() end
    local c = { S.gilGoal.chat == true }
    if (imgui.Checkbox('Chat message##ggchat', c)) then S.gilGoal.chat = c[1]; Save() end
    if (S.gilGoal.chat) then
        imgui.SameLine()
        local t = { S.gilGoal.text or '' }
        imgui.SetNextItemWidth(info.Px(260))
        if (imgui.InputText('##ggtext', t, 120)) then S.gilGoal.text = t[1]; Save() end
        C.Tip('{gil} becomes your gil amount.')
    end
    imgui.TextDisabled('It tells you once each time you go from below the amount to at or above it.')
    if (C.AlertSettings(S.gilGoal.alert, 'gilgoal')) then Save() end
    imgui.Unindent(16)
end
local function DrawGilLow()
    local g = S.gilLow
    local v = { g.on == true }
    if (imgui.Checkbox('Tell me when my gil falls below an amount##gl', v)) then g.on = v[1]; Save() end
    if (not g.on) then return end
    imgui.Indent(16)
    local a = { tonumber(g.amount) or 0 }
    imgui.SetNextItemWidth(info.Px(160))
    if (imgui.InputInt('Amount##glamt', a, 10000, 100000)) then g.amount = math.max(0, a[1]); g.told = {}; Save() end
    local c = { g.chat == true }
    if (imgui.Checkbox('Chat message##glchat', c)) then g.chat = c[1]; Save() end
    if (g.chat) then
        imgui.SameLine()
        local t = { g.text or '' }
        imgui.SetNextItemWidth(info.Px(260))
        if (imgui.InputText('##gltext', t, 120)) then g.text = t[1]; Save() end
        C.Tip('{gil} becomes your gil amount, {amount} the amount you set.')
    end
    imgui.TextDisabled('It tells you once each time you go from at or above the amount to below it.')
    if (C.AlertSettings(g.alert, 'gillow')) then Save() end
    imgui.Unindent(16)
end

function M.present()
    pcall(GilGoalTick)
    if (info.settings.On('tally')) then
        local ok, err = pcall(DrawReminder)
        if (not ok) then info.modErrors['im_items.lua:reminder'] = tostring(err) end
    end
    local okT, errT = pcall(ItemTimers, info.settings.On('tally'))
    if (not okT) then info.modErrors['im_items.lua:timers'] = tostring(errT) end
    local ok2, err2 = pcall(DrawBags)
    if (not ok2) then info.modErrors['im_items.lua:bags'] = tostring(err2) end
end

function M.packet_in(e)
    if (e.id == 0x00A) then -- zone in
        dismissZone, closed = {}, {}
        cache.t = 0
        popup.since = nil
        popup.holdUntil = os.clock() + 3
    end
end

function M.command(cmd, args)
    if (cmd ~= 'imgil') then return false end
    if (args[2] == 'reset') then M.ResetSession(); ctx.say('Gil session reset.') else ctx.say('/imgil reset - start a new gil session') end
    return true
end

-- ----- settings page -----
local function Check(label, t, k, tip)
    local v = { t[k] == true }
    if (imgui.Checkbox(label, v)) then t[k] = v[1]; Save() end
    if (tip) then C.Tip(tip) end
end

local function DrawSettings()
    imgui.Text('Bags window')
    Check('Use the Bags window', S.bags, 'on', 'Its own window: Shift + drag it anywhere. Show or hide it with the Show / Hide bar.')
    imgui.SameLine()
    if (imgui.SmallButton(S.bags.hidden and 'Show it##bagsset' or 'Hide it##bagsset')) then S.bags.hidden = not S.bags.hidden; Save() end
    imgui.SameLine()
    if (imgui.SmallButton('Reset position##bagspos')) then S.bags.x, S.bags.y, S.bags.b = 420, 300, nil; bagsFirst = true; bagsFrames = 0; Save() end
    Check('Show free slots instead of used / max', S.bags, 'free')
    C.GrowCombo('bags', 'Grow direction')
    C.Tip('Up: the bottom edge stays where you put it. Down: the top edge does.\nThe other windows are in Settings > General > Windows.')
    imgui.Text('Bags to show:')
    imgui.SameLine(); imgui.TextDisabled('(a bag you haven\'t unlocked is left out; Safe 2 shows only when something is in it)')
    for i, b in ipairs(C.BAGS) do
        if (b.id ~= 3) then
            if ((i - 1) % 5 ~= 0) then imgui.SameLine() end
            local v = { S.bags.show[b.id] == true }
            if (imgui.Checkbox(b.name .. '##bs' .. b.id, v)) then S.bags.show[b.id] = v[1] or nil; Save() end
        end
    end
    -- Order of the rows in the Bags window.
    if (imgui.TreeNode('Order in the Bags window##bagsorder')) then
        local shown = {}
        for _, b in ipairs(BagOrder()) do if (S.bags.show[b.id]) then shown[#shown + 1] = b end end
        for i, b in ipairs(shown) do
            local to = C.MoveButtons(i, #shown, 'bg' .. b.id)
            if (to ~= nil) then
                MoveBag(b.id, (to == 1 and i > 2) and -99 or ((to == #shown and i < #shown - 1) and 99 or (to - i)))
            end
            imgui.SameLine()
            imgui.Text(b.name)
        end
        if (imgui.SmallButton('Default order##bgdef')) then S.bags.order = nil; Save() end
        imgui.TreePop()
    end
    imgui.PushItemWidth(info.Px(120))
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
end

local function DrawGilSession()
    imgui.Text('Gil session')
    Check('Show gil gained this session on the panel', S.gil, 'on')
    Check('Also show gil per hour', S.gil, 'perHour')
    Check('Start a new session each time the addon loads', S.gil, 'resetOnLoad', 'Off: the session keeps going across reloads until you press Reset.')
    if (imgui.Button('Reset session now')) then M.ResetSession() end
    C.Tip('Also: /imgil reset')
end

-- One reminder's options, under its name in the list.
local MODES = { { 'row', 'Same jobs as the panel row' }, { 'any', 'Every job' }, { 'pick', 'Jobs I pick' } }
local function DrawReminderOptions(d)
    local key = d.key
    local o, j = Opt(key), JobMode(key)
    info.tallycfg.DrawName(d, 'r')
    if (WARP_KEYS[key]) then imgui.TextDisabled('Instant Warp and Warp Cudgel are one reminder: apart from the name and jobs, they share these options.') end
    local cur = 1
    for i, m in ipairs(MODES) do if (m[1] == j.mode) then cur = i end end
    imgui.SetNextItemWidth(info.Px(200))
    if (imgui.BeginCombo('Jobs##rjm' .. key, MODES[cur][2])) then
        for i, m in ipairs(MODES) do
            if (imgui.Selectable(m[2] .. '##rjm' .. key .. i, i == cur)) then j.mode = m[1]; Save(); cache.t = 0 end
        end
        imgui.EndCombo()
    end
    C.Tip('Which jobs this reminder is for. "Same jobs as the panel row" follows Item options (main job, and the sub job if that option is on).')
    if (j.mode == 'pick') then
        imgui.Indent(24)
        for id = 1, 15 do
            if ((id - 1) % 8 ~= 0) then imgui.SameLine() end
            local v = { j.set[id] == true }
            if (imgui.Checkbox(C.JobAbbr(id) .. '##rj' .. key .. id, v)) then j.set[id] = v[1] or nil; Save(); cache.t = 0 end
        end
        imgui.TextDisabled('Main or sub job counts. None ticked = every job.')
        imgui.Unindent(24)
    end
    if (not WARP_KEYS[key]) then
        local lo = C.NumSlider('Remind me at this many or fewer (0 = only when I have none)##rlow' .. key, tonumber(o.low) or 0, 0, 24, 999)
        if (lo ~= nil) then o.low = lo; Save(); cache.t = 0 end
    end
    imgui.Text('Times in:')
    imgui.SameLine()
    if (imgui.RadioButton('minutes##rum' .. key, not o.secs) and o.secs) then
        o.secs = nil
        o.wait, o.again = math.floor((tonumber(o.wait) or 0) / 60 + 0.5), math.floor((tonumber(o.again) or 0) / 60 + 0.5)
        if (o.tmEvery) then o.tmEvery = math.max(1, math.floor(o.tmEvery / 60 + 0.5)) end
        Save()
    end
    imgui.SameLine()
    if (imgui.RadioButton('seconds##rus' .. key, o.secs == true) and not o.secs) then
        o.secs = true
        o.wait, o.again = (tonumber(o.wait) or 0) * 60, (tonumber(o.again) or 0) * 60
        if (o.tmEvery) then o.tmEvery = o.tmEvery * 60 end
        Save()
    end
    local un, mx, hi = o.secs and 'seconds' or 'minutes', o.secs and 600 or 30, o.secs and 86400 or 1440
    local w = C.NumSlider(un:gsub('^%l', string.upper) .. ' without it before the first reminder (0 = right away)##rw' .. key, tonumber(o.wait) or 0, 0, mx, hi)
    if (w ~= nil) then o.wait = w; Save() end
    local ag = C.NumSlider('Remind again every (' .. un .. ', 0 = only once)##ra' .. key, tonumber(o.again) or 0, 0, mx, hi)
    if (ag ~= nil) then o.again = ag; Save() end
    local v = { o.zoneReset ~= false }
    if (imgui.Checkbox('Zoning starts the count again##rz' .. key, v)) then o.zoneReset = v[1]; Save() end
    v = { o.town == true }
    if (imgui.Checkbox('Remind me in town too##rt' .. key, v)) then o.town = v[1] or nil; Save() end
    imgui.TextDisabled('How it tells you:')
    v = { o.noPopup ~= true }
    if (imgui.Checkbox('Show the popup##rpop' .. key, v)) then o.noPopup = (not v[1]) or nil; Save() end
    C.Tip('The popup with Snooze, Until I zone, Until reload and Turn off.')
    if (C.AlertSettings(o.alert, 'it' .. key, true)) then Save() end
    imgui.Separator()
    v = { o.timer == true }
    if (imgui.Checkbox('Also use as a timer##rtm' .. key, v)) then o.timer = v[1] or nil; timerAt = -10; Save() end
    C.Tip('On top of the options above, it also goes off again and again on a set time, whether you have the item or not, on any job.\nThe countdown shows on the Timers tab and in the on-screen timers.')
    if (o.timer) then
        imgui.Indent(24)
        if (imgui.RadioButton('Every so often##rtme' .. key, not o.tmDay)) then o.tmDay = nil; Save() end
        imgui.SameLine()
        if (imgui.RadioButton('Once every Vana\'diel day##rtmd' .. key, o.tmDay == true)) then o.tmDay = true; Save() end
        C.Tip('Once per game day (every 57 min 36 s of real time), at the game hour you pick.')
        if (o.tmDay) then
            local hr = C.NumSlider('game hour (0-23, 0 = when the day changes)##rtmh' .. key, tonumber(o.tmHour) or 0, 0, 23, 23)
            if (hr ~= nil) then o.tmHour = hr; Save() end
        else
            local ev = C.NumSlider(un .. ' between reminders##rtmn' .. key, EveryOf(o), o.secs and 10 or 1, o.secs and 600 or 120, hi)
            if (ev ~= nil) then o.tmEvery = ev; Save() end
        end
        if (info.timers ~= nil) then
            local left = info.timers.Left(TimerId(key))
            if (left) then
                imgui.TextDisabled('Next in ' .. C.FmtDuration(left) .. '.')
                imgui.TextDisabled('How the timer tells you:')
                info.timers.DrawOptions(TimerId(key))
            end
        end
        imgui.Unindent(24)
    end
    imgui.Separator()
end

local function DrawReminderSettings()
    imgui.Text('Item reminders')
    Check('Show the reminder dots on the panel', S.remind, 'icons')
    imgui.TextDisabled('Tick an item below (or click its dot on the panel) to be reminded when you run out of it outside')
    imgui.TextDisabled('town, and click its name for its options. Warp counts Instant Warp, Warp Cudgel, and BLM 17+ with Warp.')
    imgui.Text('Popup stays open:')
    local STAY = { { 'Until I answer it', 0 }, { '10 seconds', 10 }, { '30 seconds', 30 }, { '1 minute', 60 }, { '5 minutes', 300 } }
    for i, o in ipairs(STAY) do
        imgui.SameLine()
        if (imgui.RadioButton(o[1] .. '##rstay' .. i, (tonumber(S.remind.stay) or 0) == o[2])) then S.remind.stay = o[2]; Save() end
    end
    C.Tip('A popup that closes by itself stays away until you zone or its next "Remind again". The popup also has Snooze (5 min to 2 hours, or minutes you type), Until I zone, Until reload and Turn off.')
    local st = C.NumSlider('seconds (0 = until I answer it)##rstayn', tonumber(S.remind.stay) or 0, 0, 600, 86400)
    if (st ~= nil) then S.remind.stay = st; Save() end
    if (next(snoozeUntil) ~= nil or next(dismissZone) ~= nil or next(dismissLoad) ~= nil) then
        if (imgui.SmallButton('Clear snoozes##rclr')) then snoozeUntil, dismissZone, dismissLoad, closed = {}, {}, {}, {}; cache.t = 0 end
    end
    imgui.TextDisabled('Reminders are saved per character. These are for ' .. (C.PlayerName() or 'the logged in character') .. '.')
    local any = false
    -- Every row of the Items window panel, in its order (food last); tick one to be reminded.
    local defs = (info.tallycfg ~= nil) and info.tallycfg.Defs() or {}
    for _, d in ipairs(defs) do
        local key = d.key
        any = true
        local on = { R().items[key] == true }
        if (imgui.Checkbox('##ron' .. key, on)) then R().items[key] = on[1] or nil; Save(); cache.t = 0 end
        C.Tip('Remind me when I run out of these.')
        imgui.SameLine()
        if (on[1]) then
            if (imgui.TreeNode((d.label or key) .. (Opt(key).timer and ' (+ timer)' or '') .. '###rtree' .. key)) then
                DrawReminderOptions(d)
                imgui.TreePop()
            end
        else
            imgui.Text(d.label or key)
        end
    end
    if (not any) then imgui.TextDisabled('No items on the Items window panel yet.') end

end

local function DrawBagsR()
    DrawSettings()
    C.ResetButton('bags', function()
        local b = S.bags
        b.on, b.show, b.t1, b.t2, b.free, b.order = true, { [0] = true, [5] = true, [6] = true, [7] = true, [8] = true }, 75, 90, false, nil
        b.c0, b.c1, b.c2 = { 1, 1, 1, 1 }, { 1.0, 0.75, 0.3, 1 }, { 1.0, 0.35, 0.35, 1 }
        C.SetGrow('bags', false)
        Save()
    end, 'the Bags window options')
end
local function DrawRemindersR()
    DrawReminderSettings()
    C.ResetButton('remind', function()
        S.remind.icons, S.remind.stay = true, 0
        local r = R()
        for key in pairs(r.items) do if (info.timers ~= nil and info.timers.ForgetOptions ~= nil) then info.timers.ForgetOptions(TimerId(key)) end end
        r.opts = {}
        state, closed = {}, {}
        Save()
    end, 'the reminder options, each item\'s too (your reminders, their names and jobs are kept)')
end
local function DrawGilR()
    local shown = { info.settings.On('tally') }
    if (imgui.Checkbox('Show the gil panel##setgilpanel', shown)) then info.settings.Set('off', 'tally', shown[1]) end
    C.Tip('The small Gil, Items and Cooldowns windows on screen. Each one also has its own Show / Hide button on the Show / Hide bar.')
    if (not shown[1]) then imgui.SameLine(); imgui.TextDisabled('(hidden: the settings below apply when it is shown)') end
    imgui.Separator()
    DrawGilSession()
    imgui.Separator()
    imgui.Text('Gil alerts')
    DrawGilGoal()
    DrawGilLow()
    C.ResetButton('gil', function()
        S.gil.on, S.gil.perHour, S.gil.resetOnLoad = true, true, false
        local g = S.gilGoal
        g.on, g.amount, g.chat, g.text, g.told = false, 1000000, true, 'Gil goal reached: {gil} gil!', {}
        g.alert = C.AlertDefaults(nil)
        local l = S.gilLow
        l.on, l.amount, l.chat, l.text, l.told = false, 100000, true, 'Gil is below {amount}: {gil} gil.', {}
        l.alert = C.AlertDefaults(nil)
        Save()
    end, 'the gil session options and both gil alerts')
end
M.settings = { { name = 'Bags', draw = DrawBagsR }, { name = 'Reminders', draw = DrawRemindersR }, { name = 'Gil', draw = DrawGilR } }
return M
end
