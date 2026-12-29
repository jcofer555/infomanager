-- InfoManager: Timers tab. Your own named countdowns, as many as you like (plus Highwind's from the
-- Resets tab). They show in this tab and in a small on-screen list of running timers, keep counting while the game or the addon is closed, and are saved for all
-- your characters in timers.lua. Each one can start, pause, resume, restart and repeat.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local S = C.Load('timers.lua') or {}
S.list = S.list or {} -- { name, dur (seconds), ends (os.time) | nil, left (seconds while paused) | nil, rep, note, chat, vday, vhour }
-- vday = goes off once every Vana'diel day, at game hour vhour (0 = midnight, when the day changes).
local function Save() C.Save('timers.lua', S) end
-- Every timer has its own options (user's ask): alert (flash / sound), chat (message when it ends), hide
-- (not in the on-screen list). Your own timers keep them on the timer; ones owned by another tab keep
-- them in S.autoOpts by id, so they survive the timer being removed and made again.
-- S.alert was one alert shared by all; it is only what a new timer starts with now.
S.alert = C.AlertDefaults(S.alert)
S.autoOpts = S.autoOpts or {}
local function CopyAlert(a)
    local o = {}
    for k, v in pairs(a or {}) do
        if (type(v) == 'table') then o[k] = { v[1], v[2], v[3], v[4] } else o[k] = v end
    end
    o.chat = nil -- the timer's own chat option is used instead
    return C.AlertDefaults(o)
end
for _, t in ipairs(S.list) do if (t.auto == nil) then t.alert = t.alert and C.AlertDefaults(t.alert) or CopyAlert(S.alert) end end
for _, o in pairs(S.autoOpts) do o.alert = C.AlertDefaults(o.alert) end
local function OptsOf(t)
    if (t.auto == nil) then
        t.alert = t.alert or CopyAlert(S.alert)
        return t
    end
    local o = S.autoOpts[t.auto]
    if (o == nil) then
        o = { alert = CopyAlert(S.alert) }
        if (t.from == nil) then S.autoOpts[t.auto] = o end -- reminders' are made in info.timers.Repeat
    end
    return o
end
-- The options of one timer; returns true if something changed.
local function DrawOpts(o, id)
    local changed = false
    local v = { o.chat == true }
    if (imgui.Checkbox('Message in chat when it ends##tmoc' .. id, v)) then o.chat = v[1] or nil; changed = true end
    if (C.AlertSettings(o.alert, 'tm' .. id)) then changed = true end
    v = { not o.hide }
    if (imgui.Checkbox('Show it in the on-screen timers##tmoh' .. id, v)) then o.hide = (not v[1]) or nil; changed = true end
    return changed
end
-- On-screen list of running timers (its own small window).
S.overlay = S.overlay or {}
if (S.overlay.on == nil) then S.overlay.on = true end
if (S.overlay.paused == nil) then S.overlay.paused = false end
-- Shown / hidden from the Show / Hide bar (infomanager.lua). Same switch as "Show running timers on screen".
info.timersWin = {
    IsShown = function() return S.overlay.on == true end,
    Toggle = function() S.overlay.on = not S.overlay.on; Save() end,
}

local F = { name = { '' }, h = { 0 }, m = { 10 }, s = { 0 }, note = { '' }, rep = { false }, opt = { alert = CopyAlert(S.alert) }, vday = { false }, vhour = { 0 }, edit = nil, sort = 1 }
local VDAY = 3456 -- real seconds in one Vana'diel day (57 min 36 s)
local PRESETS = { { '5m', 300 }, { '10m', 600 }, { '30m', 1800 }, { '1h', 3600 }, { '2h', 7200 }, { '4h', 14400 }, { '21h', 75600 }, { '24h', 86400 } }

local function Left(t, now)
    if (t.ends ~= nil) then return t.ends - now end
    if (t.left ~= nil) then return t.left end
    return t.dur
end
-- When a timer started now ends: its full time, or the next time the game clock reaches its hour.
local function NextEnds(t, now)
    if (t.vday) then return now + math.max(1, math.ceil(C.SecondsUntilVana(t.vhour or 0, 0, now))) end
    return now + t.dur
end
local function State(t, now)
    if (t.ends ~= nil) then return (t.ends > now) and 'running' or 'done' end
    if (t.left ~= nil) then return 'paused' end
    return 'stopped'
end
local function Fmt(sec)
    sec = math.max(0, math.floor(sec))
    local d = math.floor(sec / 86400)
    local h, m, s = math.floor((sec % 86400) / 3600), math.floor((sec % 3600) / 60), sec % 60
    if (d > 0) then return string.format('%dd %02d:%02d:%02d', d, h, m, s) end
    return string.format('%02d:%02d:%02d', h, m, s)
end

-- For other tabs (Highwind on the Resets tab): a timer they own, found by its id (t.auto).
-- Their name and time are changed only from there; their options work like any other timer's.
info.timers = {
    Set = function(id, name, ends, dur)
        for _, t in ipairs(S.list) do
            if (t.auto == id) then
                if (t.ends ~= ends or t.name ~= name or t.dur ~= dur) then
                    if (t.ends ~= ends) then t.told = (ends <= os.time()) or nil; t.alerted = t.told end
                    t.ends, t.name, t.dur, t.left = ends, name, dur, nil
                    Save()
                end
                return
            end
        end
        S.list[#S.list + 1] = { name = name, dur = dur, ends = ends, auto = id, alerted = (ends <= os.time()) or nil, told = (ends <= os.time()) or nil }
        Save()
    end,
    Remove = function(id)
        for i, t in ipairs(S.list) do
            if (t.auto == id) then
                table.remove(S.list, i)
                if (F.edit == i) then F.edit = nil elseif (F.edit and F.edit > i) then F.edit = F.edit - 1 end
                Save()
                return
            end
        end
    end,
    -- A repeating timer owned by the Reminders tab (Effects Reminders set to "Use as a timer"). Call it
    -- about once a second: it makes the timer, starts it over when its time is changed, and tells you
    -- when it goes off (not when that happened while the game was closed). alert = the reminder's own
    -- alert, which the timer's options start as a copy of.
    Repeat = function(id, name, dur, vday, vhour, alert)
        local now = os.time()
        if (S.autoOpts[id] == nil) then
            S.autoOpts[id] = { alert = CopyAlert(alert or S.alert), chat = C.AlertChat(alert) or nil }
            Save()
        end
        vday = vday and true or nil
        vhour = vday and (tonumber(vhour) or 0) or nil
        dur = vday and VDAY or math.max(1, dur)
        local t = nil
        for _, x in ipairs(S.list) do if (x.auto == id) then t = x; break end end
        if (t == nil) then
            t = { auto = id, from = 'Reminders' }
            S.list[#S.list + 1] = t
        end
        if (t.ends == nil or t.dur ~= dur or t.vday ~= vday or t.vhour ~= vhour) then
            t.name, t.dur, t.vday, t.vhour, t.left = name, dur, vday, vhour, nil
            t.ends = NextEnds(t, now)
            Save()
            return false
        end
        if (t.name ~= name) then t.name = name; Save() end
        if (t.ends > now) then return false end
        local late = now - t.ends
        t.ends = t.ends + (math.floor(late / dur) + 1) * dur
        t.told, t.alerted = nil, nil
        Save()
        if (late >= 60) then return false end
        local o = S.autoOpts[id]
        if (o.chat) then pcall(ctx.say, 'Reminder: ' .. name .. '.') end
        pcall(C.Alert, o.alert)
        return true
    end,
    -- Draws an owned timer's options (for the tab that owns it).
    DrawOptions = function(id)
        local o = S.autoOpts[id]
        if (o ~= nil and DrawOpts(o, id)) then Save() end
    end,
    -- Back to the starting options (the owner's Reset to defaults).
    ForgetOptions = function(id)
        if (S.autoOpts[id] ~= nil) then S.autoOpts[id] = nil; Save() end
    end,
    -- Removes the owned timers whose id starts with prefix and isn't in keep.
    Keep = function(prefix, keep)
        local gone = false
        for i = #S.list, 1, -1 do
            local id = S.list[i].auto
            if (type(id) == 'string' and id:sub(1, #prefix) == prefix and not keep[id]) then
                table.remove(S.list, i)
                if (F.edit and F.edit > i) then F.edit = F.edit - 1 end
                gone = true
            end
        end
        if (gone) then Save() end
    end,
    -- Seconds left on an owned timer (nil = no such timer). Used by the Lists tab.
    Left = function(id)
        for _, t in ipairs(S.list) do
            if (t.auto == id) then return Left(t, os.time()) end
        end
        return nil
    end,
}

-- Repeating timers roll over; "tell me in chat" timers say so once when they finish.
function M.present()
    if (not info.settings.Tab('Timers')) then return end -- Timers tab off: no overlay, alerts or chat lines
    local now = os.time()
    local changed = false
    for _, t in ipairs(S.list) do
        if (t.ends ~= nil and t.ends <= now) then
            -- Only alert for a timer that just ended (not one that ended while the game was closed).
            if (not t.alerted and now - t.ends < 60) then
                t.alerted = true
                if (t.from == nil) then pcall(C.Alert, OptsOf(t).alert) end -- reminders tell you in Repeat
            elseif (not t.alerted) then
                t.alerted = true
            end
            if (t.from == nil and not t.told) then
                t.told = true
                changed = true
                if (OptsOf(t).chat) then pcall(ctx.say, 'Timer done: ' .. t.name) end
            end
            if (t.rep and t.dur > 0) then
                while (t.ends <= now) do t.ends = t.ends + t.dur end
                t.told, t.alerted = nil, nil
                changed = true
            end
        end
    end
    if (changed) then Save() end
    pcall(C.AlertPresent)
    local ok, err = pcall(M.DrawOverlay)
    if (not ok) then info.modErrors = info.modErrors or {}; info.modErrors['im_timers.lua:overlay'] = tostring(err) end
end

-- Running timers on screen: every running one (and paused ones if picked), soonest first.
-- Drag it anywhere; it keeps its spot. Turn it off in the Timers tab.
local ovFirst = true
if (info.RegisterPos ~= nil) then
    info.RegisterPos('timers', function() return { S.overlay.x, S.overlay.y } end, function(t)
        if (not tonumber(t[1]) or not tonumber(t[2])) then return end
        S.overlay.x, S.overlay.y = t[1], t[2]
        ovFirst = true
        Save()
    end)
end
local ovMoving = false
local ovDirty = false
function M.DrawOverlay()
    if (not S.overlay.on or not C.InGame()) then return end
    local now = os.time()
    local rows = {}
    for _, t in ipairs(S.list) do
        local st = State(t, now)
        if (not OptsOf(t).hide and (st == 'running' or (st == 'paused' and S.overlay.paused) or (st == 'done' and now - t.ends < 30))) then
            rows[#rows + 1] = { t = t, st = st, left = Left(t, now) }
        end
    end
    if (#rows == 0) then ovMoving = false; return end -- nothing to list: no window
    table.sort(rows, function(a, b) return a.left < b.left end)
    -- Shift + drag to move it; a drag started with Shift keeps going. Without Shift it is pinned
    -- to its spot every frame, so a plain drag can't move it.
    local okS, shift = pcall(function() return imgui.GetIO().KeyShift end)
    ovMoving = (okS and shift == true) or (ovMoving and imgui.IsMouseDown(0))
    if (ovFirst or not ovMoving) then imgui.SetNextWindowPos({ S.overlay.x or 300, S.overlay.y or 140 }, ImGuiCond_Always) end
    ovFirst = false
    local th = info.theme.Push()
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoResize, ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoFocusOnAppearing)
    if (not ovMoving) then flags = bit.bor(flags, ImGuiWindowFlags_NoMove or 4) end
    flags = bit.bor(flags, C.Layer('timers'))
    pcall(info.snap.Before, 'infomanager:timers')
    C.TextBegin('timers')
    if (imgui.Begin('Timers##imtimersov', { true }, flags)) then
        pcall(info.snap.After, 'infomanager:timers')
        -- Each row's text first, so the Share buttons can line up in one column on the right.
        local texts = {}
        for i, r in ipairs(rows) do
            local txt = string.format('%s  %s', Fmt(math.max(0, r.left)), r.t.name)
            if (r.st == 'done') then txt = 'done  ' .. r.t.name
            elseif (r.st == 'paused') then txt = txt .. '  (paused)' end
            texts[i] = txt
        end
        local okX, startX = pcall(imgui.GetCursorPosX)
        local shareX = ((okX and type(startX) == 'number') and startX or 8) + C.FitWidth(texts, 0) + 10
        for i, r in ipairs(rows) do
            local txt = texts[i]
            if (r.st == 'done') then C.Green(txt)
            elseif (r.st == 'paused') then imgui.TextDisabled(txt)
            elseif (r.left <= 60) then C.Orange(txt)
            else imgui.Text(txt) end
            -- Highwind timers (from the Resets tab) get a small Share button: the same text and
            -- channel as Share there ("HW {Airship} available in 1h 05m").
            local ship = type(r.t.auto) == 'string' and r.t.auto:match('^hw:(.+)$') or nil
            if (ship ~= nil and info.hwShareButton ~= nil) then
                imgui.SameLine(shareX)
                info.hwShareButton(ship, 'ovhw' .. ship, function(err) ctx.say(tostring(err)) end)
            end
        end
        -- Follows the window while a Shift drag moves it; written to the file once the mouse is up.
        if (ovMoving) then
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            if (okP) then
                if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
                if (wx ~= nil and (math.abs(wx - (S.overlay.x or 0)) > 0.5 or math.abs(wy - (S.overlay.y or 0)) > 0.5)) then
                    S.overlay.x, S.overlay.y = wx, wy
                    ovDirty = true
                end
            end
        end
        if (ovDirty and not imgui.IsMouseDown(0)) then ovDirty = false; Save() end
    end
    imgui.End()
    C.TextEnd()
    info.theme.Pop(th)
end

local function FormDuration()
    if (F.vday[1]) then return VDAY end
    return (F.h[1] or 0) * 3600 + (F.m[1] or 0) * 60 + (F.s[1] or 0)
end
-- The form's options on a timer (a game day one always repeats).
local function FormInto(t)
    t.vday = F.vday[1] or nil
    t.vhour = F.vday[1] and F.vhour[1] or nil
    t.rep = (F.rep[1] or F.vday[1]) or nil
    t.chat, t.hide, t.alert = F.opt.chat, F.opt.hide, CopyAlert(F.opt.alert)
    return t
end
local function ClearForm()
    F.name[1], F.note[1], F.h[1], F.m[1], F.s[1], F.rep[1], F.edit = '', '', 0, 10, 0, false, nil
    F.opt = { alert = CopyAlert(S.alert) }
    F.vday[1], F.vhour[1] = false, 0
end

local function DrawForm()
    imgui.SetNextItemWidth(info.Px(180))
    imgui.InputText('Name##tmname', F.name, 48)
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('Note##tmnote', F.note, 96)
    imgui.Checkbox('Once every Vana\'diel day##tmvday', F.vday)
    C.Tip('Goes off once per game day (every 57 min 36 s of real time) at the game hour you pick, and keeps repeating.\n0 = midnight, when the day changes.')
    if (F.vday[1]) then
        imgui.SameLine(); imgui.SetNextItemWidth(info.Px(160))
        imgui.SliderInt('game hour (0-23)##tmvhour', F.vhour, 0, 23)
    else
    imgui.SetNextItemWidth(info.Px(70)); imgui.InputInt('h##tmh', F.h, 1, 1)
    imgui.SameLine(); imgui.SetNextItemWidth(info.Px(70)); imgui.InputInt('m##tmm', F.m, 1, 5)
    imgui.SameLine(); imgui.SetNextItemWidth(info.Px(70)); imgui.InputInt('s##tms', F.s, 1, 10)
    F.h[1] = math.max(0, math.min(999, F.h[1])); F.m[1] = math.max(0, math.min(59, F.m[1])); F.s[1] = math.max(0, math.min(59, F.s[1]))
    imgui.SameLine()
    imgui.TextDisabled('Quick:')
    for _, p in ipairs(PRESETS) do
        imgui.SameLine()
        if (imgui.SmallButton(p[1] .. '##tmp' .. p[2])) then
            F.h[1], F.m[1], F.s[1] = math.floor(p[2] / 3600), math.floor((p[2] % 3600) / 60), p[2] % 60
        end
    end
    imgui.Checkbox('Repeat when it ends##tmrep', F.rep)
    C.Tip('Starts again by itself each time it reaches zero.')
    end
    DrawOpts(F.opt, 'form')
    local dur = FormDuration()
    local name = F.name[1]:gsub('^%s+', ''):gsub('%s+$', '')
    if (F.edit) then
        if (imgui.Button('Save changes##tmsave')) then
            local t = S.list[F.edit]
            if (t ~= nil and name ~= '' and dur > 0) then
                local wasRunning = t.ends ~= nil and t.ends > os.time()
                local oldDay, oldHour = t.vday, t.vhour
                t.name, t.note = name, F.note[1]
                FormInto(t)
                if (t.dur ~= dur or t.vday ~= oldDay or t.vhour ~= oldHour) then
                    t.dur = dur
                    t.told, t.alerted = nil, nil
                    if (wasRunning) then t.ends = NextEnds(t, os.time()) else t.ends, t.left = nil, nil end
                end
                Save()
            end
            ClearForm()
        end
        imgui.SameLine()
        if (imgui.Button('Cancel##tmcancel')) then ClearForm() end
    else
        if (imgui.Button('Add and start##tmaddgo')) then
            if (name ~= '' and dur > 0) then
                local t = FormInto({ name = name, note = F.note[1], dur = dur })
                t.ends = NextEnds(t, os.time())
                S.list[#S.list + 1] = t
                Save(); ClearForm()
            else ctx.say('Give the timer a name and a time first.') end
        end
        imgui.SameLine()
        if (imgui.Button('Add (start later)##tmadd')) then
            if (name ~= '' and dur > 0) then
                S.list[#S.list + 1] = FormInto({ name = name, note = F.note[1], dur = dur })
                Save(); ClearForm()
            else ctx.say('Give the timer a name and a time first.') end
        end
    end
end

local SORTS = { 'My order', 'Time left', 'Name' }
-- The Options button of one timer: a popup with its own options.
local function OptionsButton(t, i)
    if (imgui.SmallButton('Options##tmo' .. i)) then imgui.OpenPopup('##tmopop' .. i) end
    C.Tip('This timer\'s own chat message, flash, sound and on-screen options.')
    if (imgui.BeginPopup('##tmopop' .. i)) then
        imgui.Text(t.name)
        if (DrawOpts(OptsOf(t), 'r' .. i)) then
            if (F.edit == i) then ClearForm() end -- the form still has the old options
            Save()
        end
        imgui.EndPopup()
    end
end
local function TimerActions(t, i, st, now)
    -- One main button (Start / Pause / Resume), Restart, and the rest under "...".
    if (t.from == 'Reminders') then
        OptionsButton(t, i)
        imgui.SameLine()
        imgui.TextDisabled(tostring(t.auto):sub(1, 3) == 'it:' and 'from Reminders > Items' or 'from Reminders > Effects')
        if (not t.vday) then
            imgui.SameLine()
            if (imgui.SmallButton('Restart##tmrs' .. i)) then t.ends = NextEnds(t, now); t.told = nil; t.alerted = nil; Save() end
        end
        return nil, nil
    end
    if (t.auto ~= nil) then
        OptionsButton(t, i)
        imgui.SameLine()
        imgui.TextDisabled('from the Resets tab')
        return nil, nil
    end
    local remove, move = nil, nil
    if (st == 'running') then
        if (imgui.SmallButton('Pause##tmp' .. i)) then t.left = t.ends - now; t.ends = nil; Save() end
    elseif (st == 'paused') then
        if (imgui.SmallButton('Resume##tmr' .. i)) then t.ends = t.vday and NextEnds(t, now) or (now + t.left); t.left = nil; t.told = nil; t.alerted = nil; Save() end
    else
        if (imgui.SmallButton('Start##tms' .. i)) then t.ends = NextEnds(t, now); t.left = nil; t.told = nil; t.alerted = nil; Save() end
    end
    imgui.SameLine()
    if (imgui.SmallButton('Restart##tmrs' .. i)) then t.ends = NextEnds(t, now); t.left = nil; t.told = nil; t.alerted = nil; Save() end
    imgui.SameLine()
    OptionsButton(t, i)
    imgui.SameLine()
    if (imgui.SmallButton('...##tmmore' .. i)) then imgui.OpenPopup('##tmpop' .. i) end
    if (imgui.BeginPopup('##tmpop' .. i)) then
        if (imgui.Selectable('Edit##tme' .. i)) then
            F.edit = i; F.name[1] = t.name; F.note[1] = t.note or ''
            F.h[1], F.m[1], F.s[1] = math.floor(t.dur / 3600), math.floor((t.dur % 3600) / 60), t.dur % 60
            F.rep[1] = t.rep == true and not t.vday
            F.opt = { chat = t.chat, hide = t.hide, alert = CopyAlert(OptsOf(t).alert) }
            F.vday[1], F.vhour[1] = t.vday == true, t.vhour or 0
            F.formOpen = true
        end
        if (imgui.Selectable('Stop (back to full time)##tmst' .. i)) then t.ends, t.left, t.told, t.alerted = nil, nil, nil, nil; Save() end
        if (F.sort == 1) then
            if (i > 1 and imgui.Selectable('Move to top##tmt' .. i)) then move = { i, 1, true } end
            if (imgui.Selectable('Move up##tmu' .. i)) then move = { i, -1 } end
            if (imgui.Selectable('Move down##tmd' .. i)) then move = { i, 1 } end
            if (i < #S.list and imgui.Selectable('Move to bottom##tmb' .. i)) then move = { i, #S.list, true } end
        end
        if (imgui.Selectable('Delete##tmx' .. i)) then remove = i end
        imgui.EndPopup()
    end
    return remove, move
end
local function Draw()
    local now = os.time()
    -- Timers first; adding one and the options are folded away underneath.
    if (#S.list == 0) then
        imgui.TextDisabled('No timers yet. Add one below.')
        info.EmptyTable('##timers', 'timers', { 'Timer', 'Time left', 'Ends', '' })
    else
        imgui.TextDisabled('Sort:')
        for i, n in ipairs(SORTS) do
            imgui.SameLine()
            if (imgui.RadioButton(n .. '##tmsort' .. i, F.sort == i)) then F.sort = i; info.sorts['timers'] = nil end
        end
        local rows = {}
        for i, t in ipairs(S.list) do rows[#rows + 1] = { i = i, t = t } end
        if (F.sort == 2) then
            table.sort(rows, function(a, b)
                local la, lb = Left(a.t, now), Left(b.t, now)
                if (la ~= lb) then return la < lb end
                return a.i < b.i
            end)
        elseif (F.sort == 3) then
            table.sort(rows, function(a, b) return a.t.name:lower() < b.t.name:lower() end)
        end
        local remove, move = nil, nil
        if (imgui.BeginTable('##timers', 4, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_BordersInnerH or ImGuiTableFlags_Borders))) then
            imgui.TableSetupColumn('Timer'); imgui.TableSetupColumn('Time left'); imgui.TableSetupColumn('Ends')
            imgui.TableSetupColumn('')
            info.SortRows(rows, info.SortHeader('timers', { 'Timer', 'Time left', 'Ends', '' }),
                { function(r) return r.t.name end, function(r) return Left(r.t, now) end, function(r) return r.t.ends end })
            for _, r in ipairs(rows) do
                local t, i = r.t, r.i
                local st = State(t, now)
                local left = Left(t, now)
                imgui.TableNextRow()
                imgui.TableNextColumn()
                if (st == 'done') then C.Green(t.name) else imgui.Text(t.name) end
                if (t.vday) then imgui.SameLine(); imgui.TextDisabled(string.format('(every game day at %02d:00)', t.vhour or 0))
                elseif (t.rep or t.from ~= nil) then imgui.SameLine(); imgui.TextDisabled('(repeats)') end
                if (t.note and t.note ~= '') then C.Tip(t.note) end
                imgui.TableNextColumn()
                -- The bar fills up as it runs; the time left is written on it.
                local label
                if (st == 'done') then label = 'done ' .. Fmt(-left) .. ' ago'
                elseif (st == 'paused') then label = Fmt(left) .. ' paused'
                elseif (st == 'stopped') then label = Fmt(left) .. ' not started'
                else label = Fmt(left) end
                local frac = (t.dur > 0) and math.min(1, math.max(0, 1 - left / t.dur)) or 1
                local col = nil
                if (st == 'done') then col = { 0.3, 0.7, 0.3, 1 } elseif (st == 'running' and left <= 60) then col = { 0.9, 0.55, 0.15, 1 } end
                if (col and ImGuiCol_PlotHistogram == nil) then col = nil end
                if (col) then imgui.PushStyleColor(ImGuiCol_PlotHistogram, col) end
                pcall(imgui.ProgressBar, frac, { 170, 0 }, label)
                if (col) then imgui.PopStyleColor() end
                imgui.TableNextColumn()
                if (t.ends ~= nil) then imgui.Text((os.date('%a %I:%M %p', t.ends):gsub(' 0', ' '))) else imgui.TextDisabled('-') end
                imgui.TableNextColumn()
                local rm, mv = TimerActions(t, i, st, now)
                remove, move = remove or rm, move or mv
            end
            imgui.EndTable()
        end
        if (move ~= nil) then
            local a, b = move[1], move[3] and move[2] or (move[1] + move[2])
            if (S.list[b] ~= nil and C.MoveTo(S.list, a, b)) then if (F.edit) then ClearForm() end; Save() end
        end
        if (remove ~= nil) then
            table.remove(S.list, remove)
            if (F.edit == remove) then ClearForm() elseif (F.edit and F.edit > remove) then F.edit = F.edit - 1 end
            Save()
        end
    end
    imgui.Spacing()
    if (F.formOpen or F.edit) then pcall(imgui.SetNextItemOpen, true) ; F.formOpen = nil end
    if (imgui.CollapsingHeader((F.edit and 'Edit timer' or 'New timer') .. '##tmform', (#S.list == 0) and ImGuiTreeNodeFlags_DefaultOpen or 0)) then
        DrawForm()
    end
    if (imgui.CollapsingHeader('On-screen timers##tmopts')) then
        local ov = { S.overlay.on == true }
        if (imgui.Checkbox('Show running timers on screen##tmov', ov)) then S.overlay.on = ov[1]; Save() end
        C.Tip('A small window listing every running timer, soonest first. It only shows while there is one to list. Shift + drag it anywhere.')
        imgui.SameLine()
        local ovp = { S.overlay.paused == true }
        if (imgui.Checkbox('Paused ones too##tmovp', ovp)) then S.overlay.paused = ovp[1]; Save() end

        imgui.TextDisabled('Timers keep counting while the game is closed and are shared by all your characters.\nHighwind timers are an option on the Resets tab (off by default). Each timer\'s Options button has its own chat message, flash and sound.')
    end
end

M.tabs = { { name = 'Timers', draw = Draw } }
return M
end
