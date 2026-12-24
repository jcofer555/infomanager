-- InfoManager: Party history (History tab, "Parties"). Who you partied with: every time a player
-- joins or leaves your party or alliance it is saved with the time, their name, job and level, and
-- which party of the alliance they were in (your party, Party 2 or Party 3). Read from the game's
-- party list every 2 seconds; a change has to hold for 2 reads in a row so zoning doesn't count.
-- Saved per character in party_history.lua, only on this computer.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}
local MAX_ROWS = 5000 -- per character; the oldest go first
local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN',
    'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
local PARTY_NAMES = { 'My party', 'Party 2', 'Party 3' }

local H = { all = nil, dirty = false, saveAt = 0, at = 0, last = nil, pending = nil, me = nil,
    fEv = nil, fParty = nil, fDate = 0, fMonth = nil, search = { '' }, view = 'Joins and leaves' }

local function Load() H.all = C.Load('party_history.lua') or {} end
local function Save()
    if (H.all == nil) then return end
    C.Save('party_history.lua', H.all)
    H.dirty = false
end

-- Party list now: name -> { p = party 1-3, job = 'WAR 75/NIN 37' }, or nil while zoning.
local function Snapshot()
    local snap = {}
    local ok = pcall(function()
        local p = C.Mem():GetParty()
        for i = 1, 17 do
            if (p:GetMemberIsActive(i) == 1) then
                local n = p:GetMemberName(i)
                if (n ~= nil and n ~= '') then
                    local mj, ml = p:GetMemberMainJob(i) or 0, p:GetMemberMainJobLevel(i) or 0
                    local sj, sl = p:GetMemberSubJob(i) or 0, p:GetMemberSubJobLevel(i) or 0
                    local job = ''
                    if (mj > 0 and ml > 0) then
                        job = (JOBS[mj] or '?') .. ' ' .. ml
                        if (sj > 0 and sl > 0) then job = job .. '/' .. (JOBS[sj] or '?') .. ' ' .. sl end
                    end
                    snap[n] = { p = math.floor(i / 6) + 1, job = job }
                end
            end
        end
    end)
    return ok and snap or nil
end

local function Same(a, b)
    for n, v in pairs(a) do if (b[n] == nil or b[n].p ~= v.p) then return false end end
    for n in pairs(b) do if (a[n] == nil) then return false end end
    return true
end

local function Add(me, row)
    if (H.all == nil) then Load() end
    local box = H.all[me] or { rows = {} }
    H.all[me] = box
    box.rows = box.rows or {}
    box.rows[#box.rows + 1] = row
    if (#box.rows > MAX_ROWS) then table.remove(box.rows, 1) end
    H.dirty = true
end

local function Tick()
    if (os.clock() - H.at < 2) then return end
    H.at = os.clock()
    if (not info.settings.Tab('History') or not C.InGame()) then return end
    local me = C.PlayerName()
    if (me == nil or me == '') then return end
    if (H.me ~= me) then H.me, H.last, H.pending = me, nil, nil end -- another character: start over
    local snap = Snapshot()
    if (snap == nil) then return end
    if (H.all == nil) then Load() end
    if (H.last == nil) then
        -- First read after a load: compare with the party saved last time (if that was within the
        -- hour), so joins and leaves while the addon was reloading still show up.
        local box = H.all[me]
        if (box ~= nil and type(box.roster) == 'table' and os.time() - (box.rosterAt or 0) < 3600) then
            H.last = box.roster
        else
            H.last = snap
            if (box ~= nil or next(snap) ~= nil) then
                box = box or { rows = {} }; H.all[me] = box
                box.roster, box.rosterAt = snap, os.time(); H.dirty = true
            end
            return
        end
    end
    if (Same(snap, H.last)) then H.pending = nil; return end
    -- Wait one more read: zoning empties the list for a moment.
    if (H.pending == nil or not Same(snap, H.pending)) then H.pending = snap; return end
    local now = os.time()
    for n, v in pairs(H.last) do
        if (snap[n] == nil) then Add(me, { t = now, n = n, e = 'Left', p = v.p, j = v.job })
        elseif (snap[n].p ~= v.p) then Add(me, { t = now, n = n, e = 'Moved', p = snap[n].p, j = snap[n].job }) end
    end
    for n, v in pairs(snap) do
        if (H.last[n] == nil) then Add(me, { t = now, n = n, e = 'Joined', p = v.p, j = v.job }) end
    end
    H.last, H.pending = snap, nil
    local box = H.all[me] or { rows = {} }
    H.all[me] = box
    box.roster, box.rosterAt = snap, now -- the party as it is now, for the next load
    H.dirty, H.saveAt = true, 0 -- joins and leaves are rare: save right away
end

function M.present()
    pcall(Tick)
    -- Keep the saved party fresh (its time says whether it can be trusted after a reload).
    if (C.InGame() and H.me ~= nil and H.all ~= nil and H.all[H.me] ~= nil and os.time() - (H.all[H.me].rosterAt or 0) > 300 and H.last ~= nil) then
        H.all[H.me].roster, H.all[H.me].rosterAt = H.last, os.time(); H.dirty = true
    end
    if (H.dirty and os.clock() >= H.saveAt) then
        H.saveAt = os.clock() + 30
        pcall(Save)
    end
end
function M.unload() if (H.dirty) then pcall(Save) end end

local EV_COLORS = { Joined = { 0.45, 1, 0.45, 1 }, Left = { 1, 0.55, 0.45, 1 }, Moved = { 1, 0.85, 0.4, 1 } }

local function FmtDur(s)
    if (s == nil) then return '' end
    if (s < 3600) then return string.format('%dm', math.floor(s / 60)) end
    return string.format('%dh %02dm', math.floor(s / 3600), math.floor(s / 60) % 60)
end

function M.Draw()
    if (H.all == nil) then Load() end
    local who = info.HistChar and info.HistChar() or C.PlayerName()
    local gh = info.gilhist
    local box = (who and H.all[who]) or { rows = {} }
    local rows, months = {}, {}
    for _, r in ipairs(box.rows or {}) do
        rows[#rows + 1] = r
        months[os.date('%Y-%m', r.t or 0)] = true
    end

    local LX = 110
    local p, list
    imgui.Text('Show:'); imgui.SameLine(info.Px(LX))
    list = { { 'Joins and leaves' }, { 'People' } }
    p = gh.Combo('##ptview', 'Show', H.view, list)
    if (p) then H.view = p[1] end
    if (H.view == 'Joins and leaves') then
        imgui.Text('Event:'); imgui.SameLine(info.Px(LX))
        list = { { 'Joins, leaves and moves' }, { 'Joined', 'Joined' }, { 'Left', 'Left' }, { 'Moved', 'Moved' } }
        p = gh.Combo('##ptev', 'Event', H.fEv or 'Joins, leaves and moves', list)
        if (p) then H.fEv = p[2] end
    end
    imgui.Text('Party:'); imgui.SameLine(info.Px(LX))
    list = { { 'All parties' } }
    for i, n in ipairs(PARTY_NAMES) do list[#list + 1] = { n, i } end
    p = gh.Combo('##ptparty', 'Party', H.fParty and PARTY_NAMES[H.fParty] or 'All parties', list)
    if (p) then H.fParty = p[2] end
    imgui.Text('Date:'); imgui.SameLine(info.Px(LX))
    gh.DateCombo('##ptdate', H, months)
    imgui.Text('Search:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##ptsearch', H.search, 64)
    imgui.SameLine(); imgui.TextDisabled('a name or job')
    if (imgui.Button('Clear filters##pt')) then H.fEv, H.fParty, H.fDate, H.fMonth, H.search[1] = nil, nil, 0, nil, '' end
    imgui.Separator()
    if (#rows == 0) then
        imgui.TextDisabled('Nothing saved yet. Players joining and leaving your party or alliance are saved from now on while the addon runs.')
        if (H.view == 'People') then
            info.EmptyTable('##ptpeople', 'ptpeople', { 'Name', 'Times joined', 'Time together', 'Last job', 'Last party', 'Last seen' })
        else
            info.EmptyTable('##ptevents', 'ptevents', { 'Date and time', 'Name', 'Event', 'Party', 'Job' })
        end
        return
    end

    local q = H.search[1]:lower()
    local function Match(r)
        if (H.fParty ~= nil and r.p ~= H.fParty) then return false end
        if (not gh.DateOk(H, r.t or 0)) then return false end
        if (q ~= '' and not ((r.n or ''):lower():find(q, 1, true) or (r.j or ''):lower():find(q, 1, true))) then return false end
        return true
    end
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable, ImGuiTableFlags_SizingFixedFit or 0x2000) -- columns fit their text

    if (H.view == 'People') then
        -- One row per player: times joined, time spent together (join to leave), last job, last seen.
        local people, open = {}, {}
        local sorted = {}
        for _, r in ipairs(rows) do sorted[#sorted + 1] = r end
        table.sort(sorted, function(a, b) return (a.t or 0) < (b.t or 0) end)
        for _, r in ipairs(sorted) do
            if (Match(r)) then
                local x = people[r.n] or { n = r.n, times = 0, secs = 0, last = 0, job = '', p = r.p }
                people[r.n] = x
                if (r.e == 'Joined') then x.times = x.times + 1; open[r.n] = r.t end
                if (r.e == 'Left' and open[r.n]) then x.secs = x.secs + (r.t - open[r.n]); open[r.n] = nil end
                if ((r.j or '') ~= '') then x.job = r.j end
                x.last, x.p = math.max(x.last, r.t or 0), r.p
            end
        end
        local shown = {}
        for _, x in pairs(people) do shown[#shown + 1] = x end
        imgui.Text(string.format('%d players', #shown))
        local cols = { 'Name', 'Times joined', 'Time together', 'Last job', 'Last party', 'Last seen' }
        if (#shown == 0) then info.EmptyTable('##ptpeople', 'ptpeople', cols)
        elseif (imgui.BeginTable('##ptpeople', #cols, flags, { 0, -4 })) then
            imgui.TableSetupScrollFreeze(0, 1)
            for _, c in ipairs(cols) do imgui.TableSetupColumn(c) end
            local st = info.SortHeader('ptpeople', cols)
            info.SortRows(shown, st, {
                function(x) return x.n:lower() end, function(x) return x.times end, function(x) return x.secs end,
                function(x) return x.job end, function(x) return x.p or 0 end, function(x) return x.last end,
            })
            for _, x in ipairs(shown) do
                imgui.TableNextRow()
                imgui.TableSetColumnIndex(0); imgui.Text(x.n)
                imgui.TableSetColumnIndex(1); imgui.Text(tostring(x.times))
                imgui.TableSetColumnIndex(2); imgui.Text(FmtDur(x.secs))
                imgui.TableSetColumnIndex(3); imgui.Text(x.job)
                imgui.TableSetColumnIndex(4); imgui.Text(PARTY_NAMES[x.p] or '')
                imgui.TableSetColumnIndex(5); imgui.Text(os.date('%Y-%m-%d %H:%M', x.last))
            end
            imgui.EndTable()
        end
        return
    end

    local shown = {}
    for _, r in ipairs(rows) do
        if (Match(r) and (H.fEv == nil or r.e == H.fEv)) then shown[#shown + 1] = r end
    end
    local total = #shown
    shown = gh.Newest(shown, 2000)
    imgui.Text(string.format('%d entries', total))
    if (total > #shown) then imgui.SameLine(); imgui.TextDisabled('(the newest 2000 are listed)') end
    local cols = { 'Date and time', 'Name', 'Event', 'Party', 'Job' }
    if (#shown == 0) then info.EmptyTable('##ptevents', 'ptevents', cols)
    elseif (imgui.BeginTable('##ptevents', #cols, flags, { 0, -4 })) then
        imgui.TableSetupScrollFreeze(0, 1)
        for _, c in ipairs(cols) do imgui.TableSetupColumn(c) end
        local st = info.SortHeader('ptevents', cols)
        info.SortRows(shown, st, {
            function(r) return r.t or 0 end, function(r) return (r.n or ''):lower() end, function(r) return r.e or '' end,
            function(r) return r.p or 0 end, function(r) return r.j or '' end,
        })
        for _, r in ipairs(shown) do
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0); imgui.Text(os.date('%Y-%m-%d %H:%M:%S', r.t or 0))
            imgui.TableSetColumnIndex(1); imgui.Text(r.n or '?')
            imgui.TableSetColumnIndex(2); imgui.TextColored(EV_COLORS[r.e] or { 1, 1, 1, 1 }, r.e or '')
            imgui.TableSetColumnIndex(3); imgui.Text(PARTY_NAMES[r.p] or '')
            imgui.TableSetColumnIndex(4); imgui.Text(r.j or '')
        end
        imgui.EndTable()
    end
end

info.historyViews = info.historyViews or {}
info.historyViews['Parties'] = M.Draw
return M
end
