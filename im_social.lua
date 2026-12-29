-- InfoManager: Friends tab (friends list and blacklist).
-- Blacklist: blocks your /tell and party invites to them, hides their tells and declines their
-- party invites. Friends: quick Tell / Invite buttons and, while the Events tab is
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
-- Location sharing through the relay server (see the README).
S.share = S.share or {}
if (S.share.on == nil) then S.share.on = true end
if (S.share.url == nil or S.share.url == '') then S.share.url = 'https://infomanager.jonshome.us' end
-- Each friend has their own location key (e.key on their Friends row); both of you enter the same one.
S.share.key, S.share.keys = nil, nil -- (from the single key and group key versions)
if (S.share.auto == nil) then S.share.auto = true end
S.share.every, S.peers = nil, nil -- (from the tell version)
S.blockLog = S.blockLog or {} -- tells / invites the blacklist stopped: { t = os.time(), from, msg }
-- Friend location keys are saved encrypted (Windows DPAPI, your Windows account only) as e.ekey;
-- e.key holds the plain key only while the addon runs.
local ekCache = {} -- plain key -> encrypted form
local function Protected(k)
    if (ekCache[k] == nil) then ekCache[k] = C.Protect(k) end
    return ekCache[k]
end
local function Save()
    local plain, locked = {}, {}
    for i, fr in ipairs(S.friends) do
        plain[i] = fr.key
        -- A key that couldn't be decrypted here is kept as it was (never thrown away).
        if (fr.key ~= nil and fr.key ~= '') then fr.ekey = Protected(fr.key)
        elseif (not fr.locked) then fr.ekey = nil end
        fr.key = nil
        locked[i], fr.locked = fr.locked, nil
    end
    C.Save('social.lua', S)
    for i, fr in ipairs(S.friends) do fr.key, fr.locked = plain[i], locked[i] end
end
do
    local plainLeft = false
    for _, fr in ipairs(S.friends) do
        if (fr.ekey ~= nil) then
            fr.key = C.Unprotect(fr.ekey)
            if (fr.key ~= nil) then ekCache[fr.key] = fr.ekey else fr.locked = true end
        elseif (fr.key ~= nil) then plainLeft = true end
    end
    -- Someone on the blacklist is never also a friend.
    for i = #S.friends, 1, -1 do
        local n = (S.friends[i].name or ''):gsub('[^%a]', ''):lower()
        for _, b in ipairs(S.black) do
            if ((b.name or ''):gsub('[^%a]', ''):lower() == n) then table.remove(S.friends, i); plainLeft = true; break end
        end
    end
    if (plainLeft) then pcall(Save) end -- encrypt keys saved by older versions
end
local lastLogged = { from = nil, msg = nil, at = -10 }
local function LogBlocked(from, msg, kind)
    -- The same tell can be seen twice (as a packet and as a chat line): log it once.
    if (lastLogged.from == from and lastLogged.msg == msg and os.clock() - lastLogged.at < 3) then return end
    lastLogged.from, lastLogged.msg, lastLogged.at = from, msg, os.clock()
    table.insert(S.blockLog, 1, { t = os.time(), from = from, msg = msg, kind = kind })
    while (#S.blockLog > 200) do table.remove(S.blockLog) end
    Save()
end
local function Norm(n) return (n or ''):gsub('[^%a]', ''):lower() end
local function InList(list, name)
    local k = Norm(name)
    if (k == '') then return nil end
    for i, e in ipairs(list) do if (Norm(e.name) == k) then return i end end
    return nil
end
-- Optional reply to a blacklisted person who sends you a tell (off by default). Sent at most once
-- per person every 30 minutes; the blocker below lets just that one reply through.
if (S.blackReply == nil) then S.blackReply = false end
if (S.blackReplyText == nil) then S.blackReplyText = 'You are on my blacklist.' end
local replyPass, replyAt = {}, {}
local function ReplyPass(name)
    local t = replyPass[Norm(name)]
    return t ~= nil and os.clock() < t
end
local function BlockedIn(name) -- what they send you
    if (not info.settings.Tab('Blacklist')) then return false end -- Blacklist tab off: nothing is blocked
    return InList(S.black, name) ~= nil
end
local function Blocked(name) -- what you send them (the automatic reply may go out)
    return BlockedIn(name) and not ReplyPass(name)
end
local function MaybeReply(from)
    if (not S.blackReply or from == nil or from == '') then return end
    local k = Norm(from)
    if (replyAt[k] ~= nil and os.time() - replyAt[k] < 1800) then return end
    replyAt[k] = os.time()
    local txt = (S.blackReplyText or ''):gsub('[\r\n]', ' ')
    if (txt:gsub('%s', '') == '') then return end
    replyPass[k] = os.clock() + 5
    C.Queue('/t ' .. from .. ' ' .. txt)
end
local function Cap(n) n = (n or ''):gsub('[^%a]', ''); return n:sub(1, 1):upper() .. n:sub(2):lower() end
-- For other tabs (LFP's "seeking a party near you"): is this name a friend, and add one.
function info.IsFriend(name) return InList(S.friends, name) ~= nil end
function info.AddFriend(name, note)
    local n = Cap(name)
    if (#n < 3 or InList(S.friends, n)) then return false end
    local o = InList(S.black, n)
    if (o) then table.remove(S.black, o) end
    S.friends[#S.friends + 1] = { name = n, note = note or '' }
    table.sort(S.friends, function(a, b) return a.name < b.name end)
    Save()
    return true
end

-- ----- blocking -----
M.command = function(cmd, args, e)
    if (cmd == 'friendshare' and not info.settings.Tab('Friends')) then
        ctx.say('The Friends tab is turned off, so location sharing is off too.')
        return true
    end
    if (cmd == 'friendshare') then
        if (M.ToggleHelper) then M.ToggleHelper() end
        return true
    end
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
        if (mode == 3 and BlockedIn(from)) then
            e.blocked = true
            pcall(LogBlocked, from, C.CleanText(data:sub(0x17 + 1):match('^[^%z]*') or ''))
            pcall(MaybeReply, from)
        elseif (mode == 3 and M.OnKeyTell ~= nil) then
            -- Only real incoming tells can set a friend's location key (never say / shout / yell).
            local msg = data:sub(0x17 + 1):match('^[^%z]*') or ''
            pcall(M.OnKeyTell, from, msg)
        end
    elseif (e.id == 0x0DC) then
        -- Party / alliance invite.
        local from = PacketName(data, 0x0C, 16)
        if (BlockedIn(from)) then
            local what = 'party invite'
            C.Queue('/decline')
            ctx.say('Declined a ' .. what .. ' from ' .. from .. ' (blacklisted).')
            pcall(LogBlocked, from, 'Declined ' .. what, 'invite')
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
-- ----- shared locations (friends who also run InfoManager) -----
-- tools\friend_share.ps1 (started hidden from here) sends your zone and map square to the relay
-- you set (its im_friends.php) and saves everyone's from it to share_in.txt.
local share = { outAt = -100, inAt = -100, list = {}, status = nil, sentOff = true }
local SHARE_HELPER = 'share_watch'
local function WriteOut(on)
    local name, zone, grid = C.PlayerName(), C.ZoneId(), ''
    if (on) then
        pcall(function()
            local e, i = C.Mem():GetEntity(), C.Mem():GetParty():GetMemberTargetIndex(0)
            local x, y, z = e:GetLocalPositionX(i), e:GetLocalPositionY(i), e:GetLocalPositionZ(i)
            if (info.MapGrid ~= nil and x ~= nil) then grid = info.MapGrid(x, y, z) or '' end
        end)
    end
    local f = io.open(C.Path('share_out.txt'), 'w')
    if (f == nil) then return end
    local keys = {}
    for _, fr in ipairs(S.friends) do
        local k = (fr.key or ''):gsub('[%c%s]', '')
        if (#k >= 8) then keys[#keys + 1] = Protected(k) end
    end
    f:write(string.format('on=%s\nurl=%s\nkeys=%s\nname=%s\nzone=%d\ngrid=%s\nt=%d\n', on and '1' or '0',
        (S.share.url or ''):gsub('%s', ''), table.concat(keys, '\t'), name or '', tonumber(zone) or 0, grid, os.time()))
    f:close()
end
local function ShareTick()
    if (os.clock() - share.outAt >= 15) then
        share.outAt = os.clock()
        local on = S.share.on and C.InGame() and C.PlayerName() ~= nil
        if (on or not share.sentOff) then pcall(WriteOut, on); share.sentOff = not on end
    end
    if (os.clock() - share.inAt >= 5) then
        share.inAt = os.clock()
        local f = io.open(C.Path('share_in.txt'), 'rb')
        if (f ~= nil) then
            local txt = f:read('*a') or ''
            f:close()
            txt = txt:gsub('^\239\187\191', '') -- UTF-8 mark
            local list, first = {}, true
            for line in txt:gmatch('[^\r\n]+') do
                if (first) then
                    first = false
                    local st, t, err = line:match('^(%a+)\t(%d+)\t?(.*)')
                    local was = share.status
                    share.status = (st == 'error') and ((err ~= nil and err ~= '') and err or 'no answer') or nil
                    -- Say so in chat once when the server goes down and when it's back.
                    if (share.status ~= nil and was == nil) then
                        share.downSince = os.time()
                        if (S.share.on) then ctx.say('Friend location server can\'t be reached: ' .. share.status) end
                    elseif (share.status == nil and was ~= nil) then
                        share.downSince = nil
                        if (S.share.on) then ctx.say('Friend location server is reachable again.') end
                    end
                    share.checked = tonumber(t)
                else
                    local n, z, g, t = line:match('^(%a+)\t(%d+)\t([%w%-]*)\t(%d+)')
                    if (n) then list[Norm(n)] = { zone = tonumber(z), grid = g, t = tonumber(t) } end
                end
            end
            share.list = list
        end
    end
end
function M.ToggleHelper()
    if (C.HelperAlive(SHARE_HELPER)) then
        C.StopHelper(SHARE_HELPER)
        ctx.say('Friend location helper stopping.')
    else
        local ok, err = C.StartHelper('friend_share.ps1', SHARE_HELPER)
        ctx.say(ok and 'Friend location helper started.' or err)
    end
end
-- Start with the addon when sharing is on.
if (S.share.auto and S.share.on) then
    pcall(function() if (not C.HelperAlive(SHARE_HELPER)) then C.StartHelper('friend_share.ps1', SHARE_HELPER) end end)
end

local function Ago(t)
    local d = os.time() - (t or 0)
    if (d < 120) then return 'just now' end
    if (d < 7200) then return math.floor(d / 60) .. 'm ago' end
    if (d < 172800) then return math.floor(d / 3600) .. 'h ago' end
    return math.floor(d / 86400) .. 'd ago'
end
-- The zone shown for someone, for sorting by it.
local function WhereText(name)
    local n = Norm(name)
    local sh, w, s = share.list[n], where.now[n], S.seen[n]
    if (sh and sh.zone and sh.zone > 0 and os.time() - (sh.t or 0) <= 600) then return C.ZoneName(sh.zone) end
    if (w and w.zone and w.zone > 0) then return C.ZoneName(w.zone) end
    return s and s.zone and C.ZoneName(s.zone) or nil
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
local F = { add = { '' }, note = { '' }, msg = { '' }, list = 1, key = { '' }, keyFor = nil, badd = { '' }, bnote = { '' } }
local function DrawList(list, isFriends)
    if (#list == 0) then
        imgui.TextDisabled('Nobody yet.')
        info.EmptyTable(isFriends and '##frtbl' or '##bltbl', isFriends and 'frtbl' or 'bltbl', isFriends and { 'Name', 'Zone', 'Note', '' } or { 'Name', 'Note', '' })
        return
    end
    local et = isFriends and info.events ~= nil and info.events.On()
    if (imgui.BeginTable(isFriends and '##frtbl' or '##bltbl', isFriends and 4 or 3, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
        imgui.TableSetupColumn('Name')
        if (isFriends) then imgui.TableSetupColumn('Zone') end
        imgui.TableSetupColumn('Note'); imgui.TableSetupColumn('')
        local rows = {}
        for i, e in ipairs(list) do rows[i] = { i = i, e = e } end
        local function ByNote(r) return (r.e.note or '') ~= '' and r.e.note or nil end
        if (isFriends) then
            info.SortRows(rows, info.SortHeader('frtbl', { 'Name', 'Zone', 'Note', '' }), { function(r) return r.e.name end,
                function(r)
                    local ok, s = pcall(WhereText, r.e.name)
                    return ok and s or nil
                end, ByNote })
        else
            info.SortRows(rows, info.SortHeader('bltbl', { 'Name', 'Note', '' }), { function(r) return r.e.name end, ByNote })
        end
        local remove, blockFriend, makeFriend = nil, nil, nil
        for _, r in ipairs(rows) do
            local i, e = r.i, r.e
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
                if (imgui.SmallButton('Blacklist##' .. id)) then blockFriend = i end
                C.Tip('Moves them to the blacklist (and off your friends list)')
                imgui.SameLine()
                local hasKey = #(e.key or '') >= 8
                if (hasKey) then imgui.PushStyleColor(ImGuiCol_Text, { 0.4, 1.0, 0.4, 1.0 }) end
                if (imgui.SmallButton('Key##' .. id)) then
                    if (F.keyFor == e.name) then F.keyFor = nil else F.keyFor = e.name; F.key[1] = e.key or '' end
                end
                if (hasKey) then imgui.PopStyleColor() end
                C.Tip(hasKey and 'Location key set: you see each other\'s zone if they put the same key on your row.' or 'Set a location key for this friend (for Share locations)')
                if (et) then
                    imgui.SameLine()
                    if (imgui.SmallButton('Add to event##' .. id)) then info.events.Add(e.name) end
                    C.Tip('Adds them to the event open on the Events tab (/et add)')
                end
                imgui.SameLine()
                if (imgui.SmallButton('Remove##' .. id)) then remove = i end
            else
                if (imgui.SmallButton('Unblacklist##' .. id)) then remove = i end
                C.Tip('Takes them off the blacklist')
                imgui.SameLine()
                if (imgui.SmallButton('Make friend##' .. id)) then makeFriend = i end
                C.Tip('Takes them off the blacklist and adds them to your friends')
            end
        end
        imgui.EndTable()
        if (remove) then table.remove(list, remove); Save() end
        if (makeFriend) then
            local b = table.remove(S.black, makeFriend)
            if (b and not InList(S.friends, b.name)) then
                S.friends[#S.friends + 1] = { name = b.name, note = b.note }
                table.sort(S.friends, function(x, y) return x.name < y.name end)
            end
            Save()
        end
        if (blockFriend) then
            local fr = table.remove(S.friends, blockFriend)
            if (fr and not InList(S.black, fr.name)) then
                S.black[#S.black + 1] = { name = fr.name, note = fr.note }
                table.sort(S.black, function(a, b) return a.name < b.name end)
            end
            if (fr and F.keyFor == fr.name) then F.keyFor = nil end
            Save()
        end
    end
    if (isFriends and F.keyFor ~= nil) then
        local fi = InList(S.friends, F.keyFor)
        local fr = fi and S.friends[fi]
        if (fr == nil) then F.keyFor = nil; return end
        imgui.Text('Location key for ' .. fr.name .. ':')
        imgui.SameLine()
        imgui.SetNextItemWidth(info.Px(170))
        imgui.InputText('##frkey', F.key, 64, ImGuiInputTextFlags_Password or 0)
        imgui.SameLine()
        if (imgui.SmallButton('Make one##frkeymk')) then
            local cs, t = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789', {}
            math.randomseed(os.time() + math.floor(os.clock() * 1000))
            for _ = 1, 12 do local r = math.random(1, #cs); t[#t + 1] = cs:sub(r, r) end
            F.key[1] = table.concat(t)
        end
        imgui.SameLine()
        if (imgui.SmallButton('Save##frkeysv')) then
            local k = (F.key[1] or ''):gsub('[%c%s]', '')
            if (k ~= '' and #k < 8) then ctx.say('The key needs at least 8 characters.')
            else fr.key = (k ~= '') and k or nil; fr.locked = nil; F.keyFor = nil; share.sentOff = false; share.outAt = -100; Save() end
        end
        imgui.SameLine()
        if (imgui.SmallButton('Save and tell it to them##frkeytell')) then
            local k = (F.key[1] or ''):gsub('[%c%s]', '')
            if (#k < 8) then ctx.say('The key needs at least 8 characters (try Make one).')
            else
                fr.key = k; F.keyFor = nil; share.sentOff = false; share.outAt = -100; Save()
                C.Queue('/tell ' .. fr.name .. ' InfoManager location key: ' .. k)
            end
        end
        C.Tip('Sends it in a /tell. If they run InfoManager and have you on their friends list,\nit is filled in on your row for them automatically.')
        imgui.SameLine()
        if (imgui.SmallButton('Cancel##frkeyx')) then F.keyFor = nil end
        imgui.TextDisabled('8+ characters. Leave empty and Save to stop sharing with them.')
    end
end
local function DrawFriends()
    ScanWhere()
    -- Location server problems, shown at the top while sharing is on.
    if (S.share.on) then
        if (not C.HelperAlive(SHARE_HELPER)) then
            C.Orange('Location sharing is on but its helper isn\'t running (Settings > Helpers > Start helper).')
        elseif (share.status) then
            C.Orange('Location server can\'t be reached' .. (share.downSince and (' since ' .. os.date('%H:%M', share.downSince)) or '') .. ': ' .. share.status)
        end
    end
    imgui.SetNextItemWidth(info.Px(140))
    imgui.InputText('Name##fradd', F.add, 32)
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(160))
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
    C.Tip('Puts the name typed here on the blacklist (Blacklist tab)')
    imgui.SameLine()
    if (imgui.Button('Unblacklist')) then
        local n = Cap(F.add[1])
        local bi = InList(S.black, n)
        if (bi) then table.remove(S.black, bi); F.add[1], F.note[1] = '', ''; Save(); ctx.say(n .. ' is off the blacklist.')
        else ctx.say((n ~= '' and n or 'That name') .. ' isn\'t on the blacklist.') end
    end
    C.Tip('Takes the name typed here off the blacklist')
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
    imgui.SetNextItemWidth(info.Px(300))
    imgui.InputText('Message for Tell##frmsg', F.msg, 120)
    DrawList(S.friends, true)
    imgui.TextDisabled('Location sharing (server, helper): Settings > Helpers.')

end

-- Keep "last seen" current even while the tab is closed.
-- Backup for tells that reach the chat log anyway ("Name>> message", timestamps allowed):
-- hide them and log them when the sender is on the blacklist.
M.text_in = function(e)
    local line = C.CleanText(e.message_modified or e.message or '')
    local from, msg = line:match('(%a+)>>%s*(.*)$')
    if (from ~= nil and BlockedIn(from)) then
        e.blocked = true
        pcall(LogBlocked, from, msg or '')
        pcall(MaybeReply, from)
    end
end
-- A friend's tell "InfoManager location key: <key>" fills in their row (friends list only).
-- Called from packet_in for incoming tells (chat mode 3), so the sender name is the real one.
function M.OnKeyTell(from, msg)
    if (not info.settings.Tab('Friends')) then return end
    local k = C.CleanText(msg):match('^%s*InfoManager location key:%s*(%S+)%s*$')
    if (k == nil) then return end
    local fi = InList(S.friends, from)
    if (fi == nil or #k < 8 or #k > 64) then return end
    if (S.friends[fi].key ~= k) then
        S.friends[fi].key = k
        share.sentOff = false; share.outAt = -100
        Save()
        ctx.say('Location key from ' .. S.friends[fi].name .. ' saved on their Friends row.')
    end
end
local friendsWas = nil
M.present = function()
    local on = info.settings.Tab('Friends')
    if (on ~= friendsWas) then
        if (not on) then
            -- Friends tab off: tell the server you stopped sharing, then stop the helper.
            pcall(WriteOut, false); share.sentOff = true
            pcall(function() if (C.HelperAlive(SHARE_HELPER)) then C.StopHelper(SHARE_HELPER) end end)
        elseif (friendsWas ~= nil and S.share.auto and S.share.on) then
            pcall(function() if (not C.HelperAlive(SHARE_HELPER)) then C.StartHelper('friend_share.ps1', SHARE_HELPER) end end)
        end
        friendsWas = on
    end
    if (on) then pcall(ScanWhere); pcall(ShareTick) end
end
local function DrawBlacklist()
    imgui.SetNextItemWidth(info.Px(140))
    imgui.InputText('Name##bladd', F.badd, 32)
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(160))
    imgui.InputText('Note##blnote', F.bnote, 64)
    imgui.SameLine()
    if (imgui.Button('Blacklist##bladdbtn')) then
        local n = Cap(F.badd[1])
        if (#n < 3) then ctx.say('Type a character name first.')
        elseif (not InList(S.black, n)) then
            local o = InList(S.friends, n)
            if (o) then table.remove(S.friends, o) end
            S.black[#S.black + 1] = { name = n, note = F.bnote[1] }
            table.sort(S.black, function(x, y) return x.name < y.name end)
            F.badd[1], F.bnote[1] = '', ''
            Save()
        end
    end
    imgui.SameLine()
    if (imgui.Button('Use target##bltarget')) then
        pcall(function()
            local t = C.Mem():GetTarget()
            local idx = t:GetTargetIndex(t:GetIsSubTargetActive())
            local n = C.Mem():GetEntity():GetName(idx)
            if (n and n ~= '') then F.badd[1] = n end
        end)
    end
    imgui.Separator()
    imgui.TextDisabled('Their tells are hidden, their party invites are declined, and your /tell and invites to them are blocked.')
    DrawList(S.black, false)
    local rep = { S.blackReply == true }
    if (imgui.Checkbox('Tell them they are blacklisted##frblrep', rep)) then S.blackReply = rep[1]; Save() end
    C.Tip('When someone on your blacklist sends you a tell, send this back once\n(at most once every 30 minutes per person). Off by default.')
    if (S.blackReply) then
        imgui.SameLine()
        local bt = { S.blackReplyText or '' }
        imgui.SetNextItemWidth(info.Px(260))
        if (imgui.InputText('##frblreptxt', bt, 120)) then S.blackReplyText = bt[1]; Save() end
    end
    -- What the blacklist stopped, newest first (kept up to 200).
    if (imgui.CollapsingHeader('Blocked tells and declined invites (' .. #S.blockLog .. ')##frblog', ImGuiTreeNodeFlags_DefaultOpen or 32)) then
        if (#S.blockLog == 0) then
            imgui.TextDisabled('Nothing blocked yet.')
            info.EmptyTable('##frbltbl', 'frbltbl', { 'When', 'From', 'What', 'Message' })
        else
            if (imgui.SmallButton('Clear##frblclear')) then S.blockLog = {}; Save() end
            if (imgui.BeginTable('##frbltbl', 4, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
                imgui.TableSetupColumn('When'); imgui.TableSetupColumn('From'); imgui.TableSetupColumn('What'); imgui.TableSetupColumn('Message')
                local function Inv(b) return (b.kind == 'invite') or (b.msg or ''):find('invite', 1, true) ~= nil and (b.msg or ''):sub(1, 1) == '(' end
                local rows = {}
                for i, b in ipairs(S.blockLog) do rows[i] = b end
                info.SortRows(rows, info.SortHeader('frbltbl', { 'When', 'From', 'What', 'Message' }), { function(b) return b.t or 0 end,
                    function(b) return b.from end, function(b) return Inv(b) and 'Invite' or 'Tell' end, function(b) return b.msg end })
                for _, b in ipairs(rows) do
                    imgui.TableNextRow()
                    imgui.TableNextColumn(); imgui.Text(os.date('%m/%d %H:%M', b.t or 0))
                    imgui.TableNextColumn(); imgui.Text(b.from or '?')
                    local inv = Inv(b)
                    imgui.TableNextColumn(); imgui.Text(inv and 'Invite' or 'Tell')
                    imgui.TableNextColumn(); imgui.TextWrapped(inv and (b.kind == 'invite' and b.msg or 'Declined party invite') or (b.msg or ''))
                end
                imgui.EndTable()
            end
        end
    end
end

local function DrawShareSettings()
    imgui.TextWrapped('Friends who also run InfoManager can see each other\'s zone and map square (like J-5) here. Everyone uses the same server address. Each friend has their own key (Key on their row), so a friend only sees you if you both entered the same key on each other\'s row. The server is a small relay (see the README). It keeps only character name, zone, map square and time, for 15 minutes.')
    local v = { S.share.on == true }
    if (imgui.Checkbox('Share my location and show theirs##shon', v)) then S.share.on = v[1]; share.outAt = -100; Save() end
    local url = { S.share.url or '' }
    imgui.SetNextItemWidth(info.Px(360))
    if (imgui.InputText('Server address##shurl', url, 200)) then S.share.url = url[1]; share.sentOff = false; share.outAt = -100; Save() end
    C.Tip('Your server\'s address, like https://im.yourdomain.com (adding /im_friends.php is fine too)')
    imgui.TextDisabled('Each friend gets their own location key: click Key on their row on the Friends tab. They put the same key on your row.')
    local alive = C.HelperAlive(SHARE_HELPER)
    if (imgui.SmallButton((alive and 'Stop' or 'Start') .. ' helper##shhelp')) then
        if (alive) then C.StopHelper(SHARE_HELPER) else local ok, err = C.StartHelper('friend_share.ps1', SHARE_HELPER); if (not ok) then ctx.say(err) end end
    end
    C.Tip('Runs tools\\friend_share.ps1 hidden. It talks only to the server address above, every 20 seconds,\nand stops when the game closes. Also: /friendshare')
    imgui.SameLine()
    if (alive) then C.Green('helper running') else imgui.TextDisabled('helper off') end
    imgui.SameLine()
    local au = { S.share.auto == true }
    if (imgui.Checkbox('Start it with the addon##shauto', au)) then S.share.auto = au[1]; Save() end
    if (share.status) then C.Orange(share.status) end
    if (S.share.on) then
        local any = false
        for _, fr in ipairs(S.friends) do if (#(fr.key or '') >= 8) then any = true end end
        if (not any) then C.Orange('Give a friend a location key (Key on their row) to share with them.') end
    end
end
-- Shown inside the Lists combined tab by default (Settings > General > Arrange tabs).
M.tabs = { { name = 'Friends', draw = DrawFriends }, { name = 'Blacklist', draw = DrawBlacklist } }
local function DrawShareR()
    imgui.Text('Share Locations')
    imgui.Separator()
    DrawShareSettings()
    if (info.DrawHwHelperSettings ~= nil) then
        imgui.Spacing()
        imgui.Text('Highwind clipboard helper')
        imgui.Separator()
        local ok, err = pcall(info.DrawHwHelperSettings)
        if (not ok) then imgui.TextDisabled(tostring(err)) end
    end
    C.ResetButton('share', function()
        S.share.on, S.share.url, S.share.auto = true, 'https://infomanager.jonshome.us', true
        share.sentOff = false; share.outAt = -100
        Save()
        if (info.ResetHwHelper ~= nil) then info.ResetHwHelper() end
    end, 'location sharing (server address, sharing, helper) and the Highwind helper - friends\' keys are kept')
end
M.settings = { { name = 'Helpers', draw = DrawShareR } }
return M
end
