-- InfoManager: Friends tab (friends list and blacklist) and Ready Check tab.
-- Blacklist: blocks your /tell and party invites to them, hides their tells and declines their
-- party invites. Friends: quick Tell / Invite buttons and, if the eventtracker addon is
-- installed, a button to add them to its open event (/et add <name>).
-- Ready checks work like XIUI's: the message starts with "Ready Check!" (so XIUI users get their
-- popup too), answers are Yes, No or "/". You can save several wordings.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local S = C.Load('social.lua') or {}
S.friends = S.friends or {}   -- list of { name, note }
S.black = S.black or {}       -- list of { name, note }
S.checks = S.checks or { { name = 'Ready', text = 'Are you ready?' }, { name = 'Pull', text = 'Ready to pull?' }, { name = 'Buffs', text = 'Buffs up, ready to go?' } }
S.rc = S.rc or { respond = true, seconds = 30 }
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
    if (cmd == 'readycheck' or cmd == 'rc') and (args[2] == nil or args[2] == '') then
        M.StartCheck(S.checks[1])
        return true
    end
    return false
end

local function PacketName(data, off, len)
    local s = data:sub(off + 1, off + len)
    return (s:gsub('%z.*', ''))
end
local rc = { tracking = false, members = {}, deadline = 0, prompt = false, promptFrom = nil, promptText = '', promptDeadline = 0 }

M.packet_in = function(e)
    local data = e.data_modified or e.data
    if (e.id == 0x017) then
        -- Incoming chat: mode 3 = tell.
        local mode = data:byte(0x04 + 1)
        local from = PacketName(data, 0x08, 15)
        if (mode == 3 and Blocked(from)) then e.blocked = true end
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

-- ----- ready check -----
local TRIGGER = 'Ready Check!'
local function PartyNames()
    local out = {}
    pcall(function()
        local p = C.Mem():GetParty()
        for i = 0, 5 do
            if (p:GetMemberIsActive(i) == 1) then
                local n = p:GetMemberName(i)
                if (n and n ~= '') then out[#out + 1] = n end
            end
        end
    end)
    return out
end
function M.StartCheck(chk)
    chk = chk or S.checks[1]
    rc.tracking = true
    rc.members = {}
    local me = C.PlayerName()
    for _, n in ipairs(PartyNames()) do rc.members[#rc.members + 1] = { name = n, status = (n == me) and 'ready' or nil } end
    rc.deadline = os.clock() + (S.rc.seconds or 30)
    rc.label = chk and chk.name or 'Ready'
    C.Queue('/p ' .. TRIGGER .. ' ' .. ((chk and chk.text) or 'Are you ready?') .. ' Answer Yes, No, or /')
end
local function Strip(s) return C.CleanText(s or '') end
local function Sender(clean)
    local s, b = clean:match('^%(([%a][%w_%-]+)%)%s*(.*)$')
    if (s) then return s, b end
    s, b = clean:match('^<([%a][%w_%-]+)>%s*(.*)$')
    if (s) then return s, b end
    s, b = clean:match('^([%a][%w_%-]+)%s*:%s*(.*)$')
    return s, b or clean
end
M.text_in = function(e)
    local mode = bit.band(e.mode_modified or e.mode or 0, 0xFF)
    if (mode ~= 13 and mode ~= 215 and mode ~= 5) then return end
    local clean = Strip(e.message_modified or e.message):gsub('^%s*%[%d%d:%d%d:?%d?%d?%]%s*', '')
    local who, body = Sender(clean)
    local me = C.PlayerName()
    if (clean:find(TRIGGER, 1, true)) then
        if (who ~= nil and me ~= nil and who:lower() == me:lower()) then return end
        if (rc.tracking or not S.rc.respond) then return end
        rc.prompt = true
        rc.promptFrom = who
        rc.promptText = (body or clean):gsub('^.-' .. TRIGGER:gsub('!', '%%!'), ''):gsub('Answer Yes, No, or /%s*$', '')
        rc.promptDeadline = os.clock() + (S.rc.seconds or 30)
        return
    end
    if (not rc.tracking or who == nil) then return end
    local b = (body or ''):lower():match('^%s*(.-)%s*$')
    local status = nil
    if (b == 'yes' or b == 'y' or b == 'r' or b == 'rdy' or b == 'ready' or b:match('[/\\]$')) then status = 'ready'
    elseif (b == 'no' or b == 'n' or b == 'not ready' or b == 'wait') then status = 'not' end
    if (status) then
        for _, m in ipairs(rc.members) do if (m.name:lower() == who:lower()) then m.status = status end end
    end
end

local function DrawPopups()
    if (rc.prompt) then
        if (os.clock() > rc.promptDeadline) then rc.prompt = false end
        imgui.SetNextWindowSize({ 300, 0 }, ImGuiCond_Always)
        -- Bring the prompt to the front once when it appears.
        if (not rc.promptShown) then rc.promptShown = true; pcall(imgui.SetNextWindowFocus) end
        local flags = bit.bor(ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoSavedSettings)
        if (C.Begin('Ready Check##imprompt', { true }, flags)) then
            imgui.Text((rc.promptFrom or 'Party') .. ' asks:')
            imgui.TextWrapped(rc.promptText ~= '' and rc.promptText or 'Are you ready?')
            imgui.TextDisabled(string.format('Closes in %ds', math.max(0, math.ceil(rc.promptDeadline - os.clock()))))
            if (imgui.Button('Ready (/)', { 130, 0 })) then C.Queue('/p Yes'); rc.prompt = false end
            imgui.SameLine()
            if (imgui.Button('Not ready', { 130, 0 })) then C.Queue('/p No'); rc.prompt = false end
        end
        C.End()
    else
        rc.promptShown = false
    end
    if (rc.tracking) then
        local left = rc.deadline - os.clock()
        local all = true
        for _, m in ipairs(rc.members) do if (m.status ~= 'ready') then all = false end end
        local flags = bit.bor(ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoSavedSettings)
        local open = { true }
        if (C.Begin('Ready Check: ' .. (rc.label or '') .. '##imtracker', open, flags)) then
            for _, m in ipairs(rc.members) do
                if (m.status == 'ready') then C.Green('[Yes] ' .. m.name)
                elseif (m.status == 'not') then C.Red('[No]  ' .. m.name)
                else imgui.TextDisabled('[ ? ] ' .. m.name) end
            end
            if (all) then C.Green('Everyone is ready!')
            elseif (left > 0) then imgui.TextDisabled(string.format('%ds left', math.ceil(left)))
            else C.Orange('Time is up.') end
            if (imgui.Button('Close##rcclose')) then rc.tracking = false end
        end
        C.End()
        if (not open[1]) then rc.tracking = false end
        if (left < -30) then rc.tracking = false end
    end
end
M.present = DrawPopups

-- ----- tabs -----
local F = { add = { '' }, note = { '' }, msg = { '' }, list = 1 }
local function EventTracker()
    return ashita.fs.exists(AshitaCore:GetInstallPath() .. 'addons\\eventtracker\\eventtracker.lua')
end
local function DrawList(list, isFriends)
    if (#list == 0) then imgui.TextDisabled('Nobody yet.'); return end
    local et = isFriends and EventTracker()
    if (imgui.BeginTable(isFriends and '##frtbl' or '##bltbl', 3, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
        imgui.TableSetupColumn('Name'); imgui.TableSetupColumn('Note'); imgui.TableSetupColumn('')
        imgui.TableHeadersRow()
        local remove = nil
        for i, e in ipairs(list) do
            imgui.TableNextRow()
            imgui.TableNextColumn(); imgui.Text(e.name)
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
    imgui.Spacing()
    imgui.Text('Blacklist')
    imgui.TextDisabled('Their tells are hidden, their party invites are declined, and your /tell and invites to them are blocked.')
    DrawList(S.black, false)
end

local RC = { name = { '' }, text = { '' }, edit = nil }
local function DrawReady()
    imgui.TextWrapped('Click a ready check to send it to party chat. Party members answer Yes, No or / (XIUI users get their Ready / Not Ready popup). A window shows who is ready. /readycheck sends the first one.')
    for i, c in ipairs(S.checks) do
        if (imgui.Button(c.name .. '##rcgo' .. i, { 120, 0 })) then M.StartCheck(c) end
        imgui.SameLine()
        imgui.Text(c.text)
        imgui.SameLine()
        if (imgui.SmallButton('Edit##rced' .. i)) then RC.edit = i; RC.name[1] = c.name; RC.text[1] = c.text end
        imgui.SameLine()
        if (imgui.SmallButton('Delete##rcdel' .. i)) then table.remove(S.checks, i); Save(); break end
    end
    imgui.Separator()
    imgui.Text(RC.edit and 'Edit ready check' or 'New ready check')
    imgui.SetNextItemWidth(120)
    imgui.InputText('Button name##rcname', RC.name, 32)
    imgui.SetNextItemWidth(300)
    imgui.InputText('Wording##rctext', RC.text, 100)
    if (imgui.Button(RC.edit and 'Save changes##rcsave' or 'Add##rcadd')) then
        if (RC.name[1] ~= '' and RC.text[1] ~= '') then
            if (RC.edit and S.checks[RC.edit]) then S.checks[RC.edit] = { name = RC.name[1], text = RC.text[1] }
            else S.checks[#S.checks + 1] = { name = RC.name[1], text = RC.text[1] } end
            RC.edit, RC.name[1], RC.text[1] = nil, '', ''
            Save()
        end
    end
    if (RC.edit) then imgui.SameLine(); if (imgui.Button('Cancel##rccancel')) then RC.edit, RC.name[1], RC.text[1] = nil, '', '' end end
    imgui.Separator()
    local r = { S.rc.respond ~= false }
    if (imgui.Checkbox('Show a Ready / Not ready popup when someone else starts a ready check', r)) then S.rc.respond = r[1]; Save() end
    C.Tip('Turn this off if XIUI\'s ready check popup already does this for you.')
    local sec = { S.rc.seconds or 30 }
    imgui.SetNextItemWidth(120)
    if (imgui.SliderInt('Seconds to answer', sec, 10, 120)) then S.rc.seconds = sec[1]; Save() end
end

M.tabs = { { name = 'Friends', draw = DrawFriends }, { name = 'Ready Check', draw = DrawReady } }
return M
end
