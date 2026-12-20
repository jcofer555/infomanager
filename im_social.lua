-- InfoManager: Friends tab (friends list and blacklist).
-- Blacklist: blocks your /tell and party invites to them, hides their tells and declines their
-- party invites. Friends: quick Tell / Invite buttons and, if the eventtracker addon is
-- installed, a button to add them to its open event (/et add <name>).
-- Zone: the game only tells an addon where another player is when they're in your party or
-- alliance, or close enough to be loaded around you. Both are checked every few seconds and the
-- last place you saw each friend is saved. (/sea results come from a separate search server
-- connection that addons can't read.)
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local S = C.Load('social.lua') or {}
S.friends = S.friends or {}   -- list of { name, note }
S.black = S.black or {}       -- list of { name, note }
S.checks, S.rc = nil, nil      -- the Ready Check tab was removed
S.seen = S.seen or {}          -- [lowercase name] = { zone = id, t = os.time(), how = 'party' | 'nearby' }
-- Location sharing over in-game tells (friends who also run InfoManager).
S.share = S.share or {}
S.share.url, S.share.key = nil, nil -- (the server version was replaced by tells)
if (S.share.on == nil) then S.share.on = false end
if (S.share.auto == nil) then S.share.auto = true end
if (S.share.every == nil) then S.share.every = 300 end
S.peers = S.peers or {}        -- [lowercase name] = true once they've answered (they run InfoManager)
local function Save() C.Save('social.lua', S) end
local function Norm(n) return (n or ''):gsub('[^%a]', ''):lower() end
local function InList(list, name)
    local k = Norm(name)
    if (k == '') then return nil end
    for i, e in ipairs(list) do if (Norm(e.name) == k) then return i end end
    return nil
end
local function Blocked(name) return InList(S.black, name) ~= nil end
local function Cap(n) n = (n or ''):gsub('[^%a]', ''); return n:sub(1, 1):upper() .. n:sub(2):lower() end

-- ----- blocking -----
M.command = function(cmd, args, e)
    -- /tell name, /t name
    if ((cmd == 'tell' or cmd == 't') and args[2] and Blocked(args[2])) then
        ctx.say('Not sent: ' .. Cap(args[2]) .. ' is on your blacklist.')
        return true
    end
    -- /pcmd add name, /acmd add name
    if ((cmd == 'pcmd' or cmd == 'acmd') and args[2] and args[2]:lower() == 'add' and args[3] and Blocked(args[3])) then
        ctx.say('Invite not sent: ' .. Cap(args[3]) .. ' is on your blacklist.')
        return true
    end
    return false
end

local function PacketName(data, off, len)
    local s = data:sub(off + 1, off + len)
    return (s:gsub('%z.*', ''))
end

M.packet_in = function(e)
    local data = e.data_modified or e.data
    if (e.id == 0x017) then
        -- Incoming chat: mode 3 = tell.
        local mode = data:byte(0x04 + 1)
        local from = PacketName(data, 0x08, 15)
        if (mode == 3 and Blocked(from)) then e.blocked = true; return end
        if (mode == 3) then
            local msg = (data:sub(0x17 + 1):gsub('%z.*', ''))
            if (msg:sub(1, 5) == 'IMLOC') then
                local ok, hide = pcall(M.OnShareTell, from, msg) -- (defined further down)
                if (ok and hide) then e.blocked = true end
            end
        end
    elseif (e.id == 0x0DC) then
        -- Party / alliance invite.
        local from = PacketName(data, 0x0C, 16)
        if (Blocked(from)) then
            C.Queue('/decline')
            ctx.say('Declined a party invite from ' .. from .. ' (blacklisted).')
        end
    end
end
M.packet_out = function(e)
    if (e.id == 0x0B6) then
        local data = e.data_modified or e.data
        local to = PacketName(data, 0x06, 15)
        if (Blocked(to)) then e.blocked = true end
    end
end

-- ----- where friends are -----
local where = { t = 0, now = {} } -- now[lowercase name] = { zone, how }
local function ScanWhere()
    if (os.clock() - where.t < 3) then return end
    where.t = os.clock()
    if (#S.friends == 0 or not C.InGame()) then return end
    local want = {}
    for _, f in ipairs(S.friends) do want[Norm(f.name)] = true end
    local now, changed = {}, false
    local myZone = C.ZoneId()
    pcall(function()
        local p = C.Mem():GetParty()
        for i = 1, 17 do
            if (p:GetMemberIsActive(i) == 1) then
                local n = Norm(p:GetMemberName(i))
                if (want[n]) then now[n] = { zone = p:GetMemberZone(i), how = 'party' } end
            end
        end
    end)
    pcall(function()
        local ent = C.Mem():GetEntity()
        for idx = 0x400, 0x6FF do -- player characters are loaded in this index range
            local nm = ent:GetName(idx)
            if (nm ~= nil and nm ~= '') then
                local n = Norm(nm)
                if (want[n] and now[n] == nil and ent:GetRenderFlags0(idx) ~= 0) then now[n] = { zone = myZone, how = 'nearby' } end
            end
        end
    end)
    for n, w in pairs(now) do
        if (w.zone ~= nil and w.zone > 0) then
            local old = S.seen[n]
            if (old == nil or old.zone ~= w.zone or os.time() - (old.t or 0) > 60) then changed = true end
            S.seen[n] = { zone = w.zone, t = os.time(), how = w.how }
        end
    end
    where.now = now
    if (changed) then Save() end
end
-- ----- shared locations over tells (friends who also run InfoManager) -----
-- Asking sends a tell "IMLOC? ..." to a friend. Their InfoManager hides it and, if they share and
-- you are on their friends list, answers with a tell "IMLOC <zone id> <map square>", which yours
-- hides and shows in the Zone column. Both sides hide these tells and their echoes. A friend
-- without InfoManager just sees one readable request line. Auto-ask only goes to friends who
-- have answered before, and only while sharing is on.
local share = { list = {}, replied = {}, queue = {}, sentAt = -10, autoAt = os.clock(), errHideUntil = -10 }
local ASK = 'IMLOC? (InfoManager location request)'
local function MyGrid()
    local grid = nil
    pcall(function()
        local e, i = C.Mem():GetEntity(), C.Mem():GetParty():GetMemberTargetIndex(0)
        local x, y, z = e:GetLocalPositionX(i), e:GetLocalPositionY(i), e:GetLocalPositionZ(i)
        if (info.MapGrid ~= nil and x ~= nil) then grid = info.MapGrid(x, y, z) end
    end)
    return grid or '-'
end
local function Ask(name, auto)
    share.queue[#share.queue + 1] = { to = Cap(name), msg = ASK, auto = auto }
end
-- Tells go out one every 3 seconds so the game never drops one.
local function ShareTick()
    if (#share.queue > 0 and os.clock() - share.sentAt >= 3 and C.InGame()) then
        local q = table.remove(share.queue, 1)
        share.sentAt = os.clock()
        if (q.auto) then share.errHideUntil = os.clock() + 5 end
        C.Queue('/tell ' .. q.to .. ' ' .. q.msg)
    end
    if (S.share.on and S.share.auto and os.clock() - share.autoAt >= (tonumber(S.share.every) or 300) and C.InGame()) then
        share.autoAt = os.clock()
        for _, f in ipairs(S.friends) do
            if (S.peers[Norm(f.name)]) then Ask(f.name, true) end
        end
    end
end
-- An incoming tell that starts with IMLOC. Returns true to hide it.
local function OnShareTell(from, msg)
    local n = Norm(from)
    if (msg:find('^IMLOC%?')) then
        if (S.share.on and InList(S.friends, from) and os.time() - (share.replied[n] or 0) >= 10) then
            share.replied[n] = os.time()
            share.queue[#share.queue + 1] = { to = Cap(from), msg = string.format('IMLOC %d %s', tonumber(C.ZoneId()) or 0, MyGrid()) }
        end
        return true
    end
    local z, g = msg:match('^IMLOC (%d+) (%S+)')
    if (z ~= nil) then
        share.list[n] = { zone = tonumber(z), grid = (g ~= '-') and g or '', t = os.time() }
        if (not S.peers[n]) then S.peers[n] = true; Save() end
        return true
    end
    return false
end
M.OnShareTell = OnShareTell

local function Ago(t)
    local d = os.time() - (t or 0)
    if (d < 120) then return 'just now' end
    if (d < 7200) then return math.floor(d / 60) .. 'm ago' end
    if (d < 172800) then return math.floor(d / 3600) .. 'h ago' end
    return math.floor(d / 86400) .. 'd ago'
end
local function DrawWhere(name)
    local n = Norm(name)
    local sh = share.list[n]
    if (sh and sh.zone and sh.zone > 0 and os.time() - (sh.t or 0) <= 600) then
        C.Green((C.ZoneName(sh.zone) or ('Zone ' .. sh.zone)) .. ((sh.grid ~= '' and (' (' .. sh.grid .. ')')) or ''))
        C.Tip('From their InfoManager, ' .. Ago(sh.t) .. '.')
        return
    end
    local w = where.now[n]
    if (w and w.zone and w.zone > 0) then
        C.Green(C.ZoneName(w.zone) or ('Zone ' .. w.zone))
        C.Tip(w.how == 'party' and 'In your party or alliance' or 'Near you')
        return
    end
    local s = S.seen[n]
    if (s and s.zone) then
        imgui.TextDisabled((C.ZoneName(s.zone) or ('Zone ' .. s.zone)) .. ' (' .. Ago(s.t) .. ')')
        C.Tip('Last place you saw them (' .. os.date('%m/%d %H:%M', s.t) .. '). The game only shares where players are\nwhen they are in your party / alliance or near you.')
    else
        imgui.TextDisabled('unknown')
        C.Tip('The game only shares where players are when they are in your party / alliance or near you.')
    end
end

-- ----- tabs -----
local F = { add = { '' }, note = { '' }, msg = { '' }, list = 1 }
local function EventTracker()
    return ashita.fs.exists(AshitaCore:GetInstallPath() .. 'addons\\eventtracker\\eventtracker.lua')
end
local function DrawList(list, isFriends)
    if (#list == 0) then imgui.TextDisabled('Nobody yet.'); return end
    local et = isFriends and EventTracker()
    if (imgui.BeginTable(isFriends and '##frtbl' or '##bltbl', isFriends and 4 or 3, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
        imgui.TableSetupColumn('Name')
        if (isFriends) then imgui.TableSetupColumn('Zone') end
        imgui.TableSetupColumn('Note'); imgui.TableSetupColumn('')
        imgui.TableHeadersRow()
        local remove = nil
        for i, e in ipairs(list) do
            imgui.TableNextRow()
            imgui.TableNextColumn(); imgui.Text(e.name)
            if (isFriends) then imgui.TableNextColumn(); DrawWhere(e.name) end
            imgui.TableNextColumn(); imgui.Text(e.note or '')
            imgui.TableNextColumn()
            local id = (isFriends and 'f' or 'b') .. i
            if (isFriends) then
                if (imgui.SmallButton('Tell##' .. id)) then
                    if (F.msg[1] ~= '') then C.Queue('/tell ' .. e.name .. ' ' .. F.msg[1]) else ctx.say('Type a message in the box above first.') end
                end
                C.Tip('Sends the message in the box above as a /tell')
                imgui.SameLine()
                if (imgui.SmallButton('Invite##' .. id)) then C.Queue('/pcmd add ' .. e.name) end
                imgui.SameLine()
                if (imgui.SmallButton('Where?##' .. id)) then Ask(e.name, false) end
                C.Tip('Asks their InfoManager where they are (a tell). If they run InfoManager with sharing on\nand you are on their friends list, the Zone column shows their zone and map square.')
                if (et) then
                    imgui.SameLine()
                    if (imgui.SmallButton('Add to event##' .. id)) then C.Queue('/et add ' .. e.name) end
                    C.Tip('Adds them to the event open in eventtracker (/et add)')
                end
                imgui.SameLine()
            end
            if (imgui.SmallButton('Remove##' .. id)) then remove = i end
        end
        imgui.EndTable()
        if (remove) then table.remove(list, remove); Save() end
    end
end
local function DrawFriends()
    ScanWhere()
    imgui.SetNextItemWidth(140)
    imgui.InputText('Name##fradd', F.add, 32)
    imgui.SameLine()
    imgui.SetNextItemWidth(160)
    imgui.InputText('Note##frnote', F.note, 64)
    imgui.SameLine()
    local function add(list, other)
        local n = Cap(F.add[1])
        if (#n < 3) then ctx.say('Type a character name first.'); return end
        if (InList(list, n)) then return end
        local o = InList(other, n)
        if (o) then table.remove(other, o) end
        list[#list + 1] = { name = n, note = F.note[1] }
        table.sort(list, function(a, b) return a.name < b.name end)
        F.add[1], F.note[1] = '', ''
        Save()
    end
    if (imgui.Button('Add friend')) then add(S.friends, S.black) end
    imgui.SameLine()
    if (imgui.Button('Blacklist')) then add(S.black, S.friends) end
    imgui.SameLine()
    if (imgui.Button('Use target')) then
        pcall(function()
            local t = C.Mem():GetTarget()
            local idx = t:GetTargetIndex(t:GetIsSubTargetActive())
            local n = C.Mem():GetEntity():GetName(idx)
            if (n and n ~= '') then F.add[1] = n end
        end)
    end
    imgui.Separator()
    imgui.Text('Friends')
    imgui.SetNextItemWidth(300)
    imgui.InputText('Message for Tell##frmsg', F.msg, 120)
    DrawList(S.friends, true)
    if (imgui.CollapsingHeader('Share locations with friends##frshare')) then
        imgui.TextWrapped('Friends who also run InfoManager can see each other\'s zone and map square (like J-5) through tells; no server needed. Click Where? next to a friend to ask. You answer only friends on your list, and only while sharing is on. These tells are hidden on both sides.')
        local v = { S.share.on == true }
        if (imgui.Checkbox('Share my location with my friends##shon', v)) then S.share.on = v[1]; Save() end
        local au = { S.share.auto == true }
        if (imgui.Checkbox('Ask again every##shauto', au)) then S.share.auto = au[1]; Save() end
        imgui.SameLine(); imgui.SetNextItemWidth(120)
        local m = { math.floor((tonumber(S.share.every) or 300) / 60) }
        if (imgui.SliderInt('minutes##shevery', m, 2, 30)) then S.share.every = m[1] * 60; Save() end
        C.Tip('Only friends who have answered before (they run InfoManager) are asked, one tell every few seconds.')
    end
    imgui.Spacing()
    imgui.Text('Blacklist')
    imgui.TextDisabled('Their tells are hidden, their party invites are declined, and your /tell and invites to them are blocked.')
    DrawList(S.black, false)
end

-- Keep "last seen" current even while the tab is closed.
M.present = function() pcall(ScanWhere); pcall(ShareTick) end
-- Hide our own tell echoes ("Me>>Pal : IMLOC...") and the "not received" line after an auto-ask.
M.text_in = function(e)
    local msg = e.message_modified or e.message
    if (type(msg) ~= 'string') then return end
    if (msg:find('IMLOC', 1, true) and msg:find('>>', 1, true)) then e.blocked = true; return end
    if (os.clock() < share.errHideUntil and msg:lower():find('tell was not received', 1, true)) then e.blocked = true end
end

M.tabs = { { name = 'Friends', draw = DrawFriends } }
return M
end
