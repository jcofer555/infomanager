-- InfoManager: who near you has the Seeking party flag up (shown on the LFP tab).
-- The game only sends other players' details while they are near you (the players your client
-- draws), and each player's update packet (0x00D) carries their flags: byte 0x21, bit 0x08 is the
-- Seeking party flag (the same flag that puts the icon by their name). Nothing is sent; this only
-- reads what the game already received. Players elsewhere in the zone, or found with /sea, can't
-- be seen this way.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local seek = {} -- [index] = { id, name, at }
local tell = { to = nil, msg = { '' } }

local function U32(d, off)
    local a, b, c, e = d:byte(off + 1, off + 4)
    return (a or 0) + (b or 0) * 256 + (c or 0) * 65536 + (e or 0) * 16777216
end

M.packet_in = function(e)
    if (e.id == 0x00A or e.id == 0x00B) then seek = {}; return end -- zoned
    if (e.id ~= 0x00D) then return end
    if (not info.settings.Tab('LFP')) then return end
    local d = e.data_modified or e.data
    local mask = d:byte(0x0A + 1) or 0
    local idx = (d:byte(0x08 + 1) or 0) + (d:byte(0x08 + 2) or 0) * 256
    if (bit.band(mask, 0x20) ~= 0) then seek[idx] = nil; return end -- went out of range
    if (bit.band(mask, 0x04) == 0) then return end                  -- no flags in this update
    local flags = d:byte(0x21 + 1) or 0
    if (bit.band(flags, 0x08) ~= 0) then
        seek[idx] = { id = U32(d, 0x04), at = os.time() }
    else
        seek[idx] = nil
    end
end

local function Rows()
    local out = {}
    local ok, ent = pcall(function() return C.Mem():GetEntity() end)
    if (not ok or ent == nil) then return out end
    for idx, s in pairs(seek) do
        local okN, name = pcall(function() return ent:GetName(idx) end)
        local okI, sid = pcall(function() return ent:GetServerId(idx) end)
        if (okN and type(name) == 'string' and name ~= '' and (not okI or sid == s.id)) then
            local okD, d2 = pcall(function() return ent:GetDistance(idx) end)
            out[#out + 1] = { name = name, dist = (okD and type(d2) == 'number') and math.sqrt(d2) or nil }
        else
            seek[idx] = nil -- gone, or that slot is someone else now
        end
    end
    table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
    return out
end

-- The game refuses a /sea while one of its windows is open ("You must close the currently open
-- window to use that command."), e.g. the Search Results from the other button. So on your click,
-- any open game window is closed first (Esc, at most twice), then the search is typed.
local escKey = nil
do
    local okF, ffi = pcall(require, 'ffi')
    if (okF) then
        pcall(ffi.cdef, 'void __stdcall keybd_event(unsigned char bVk, unsigned char bScan, unsigned long dwFlags, uintptr_t dwExtraInfo);')
        local okU, user32 = pcall(ffi.load, 'user32')
        if (okU) then
            escKey = function()
                pcall(user32.keybd_event, 0x1B, 0x01, 0, 0)
                pcall(user32.keybd_event, 0x1B, 0x01, 2, 0) -- key up
            end
        end
    end
end
local function MenuOpen()
    local m = info.MenuShort and info.MenuShort() or ''
    return m ~= '' and m ~= 'inline'
end
-- After a search click the /info window steps aside (user's ask): it goes see-through and lets
-- clicks pass to the game, so the game's Search Results window can be seen and used. A click
-- where /info sits (or the game window closing) puts it back as your settings have it.
local dim = nil -- { at = os.clock(), seen = menu was open }
local rect = nil
-- Ashita's imgui gives positions as two numbers (x, y); some builds give one table {x, y}.
-- Never index a number (Ashita's math sugar turns that into an error).
local function Pair(a, b)
    if (type(a) == 'table') then return a.x or a[1], a.y or a[2] end
    if (type(a) == 'number' and type(b) == 'number') then return a, b end
    return nil, nil
end
local function MouseIn()
    if (rect == nil) then return false end
    local ok, mx, my = pcall(function() return Pair(imgui.GetMousePos()) end)
    return ok and mx ~= nil and my ~= nil and mx >= rect[1] and my >= rect[2] and mx <= rect[3] and my <= rect[4]
end
function info.MainDimFlags(flags)
    if (dim == nil) then return flags end
    local t = os.clock() - dim.at
    local open = MenuOpen()
    if (open) then dim.seen = true end
    if ((t > 0.4 and imgui.IsMouseClicked(0) and MouseIn())
        or (dim.seen and not open) or (not dim.seen and t > 6)) then
        dim = nil
        return flags
    end
    imgui.PushStyleVar(ImGuiStyleVar_Alpha or 0, 0.2)
    dim.pushed = true
    return bit.bor(flags, ImGuiWindowFlags_NoInputs or 512, ImGuiWindowFlags_NoBringToFrontOnFocus or 8192,
        ImGuiWindowFlags_NoFocusOnAppearing or 4096)
end
function info.MainDimRect()
    local okP, x, y = pcall(function() return Pair(imgui.GetWindowPos()) end)
    if (not okP or x == nil or y == nil) then return end
    rect = { x, y, x + imgui.GetWindowWidth(), y + imgui.GetWindowHeight() }
end
function info.MainDimEnd()
    if (dim ~= nil and dim.pushed) then dim.pushed = nil; imgui.PopStyleVar(1) end
end

local function Search(cmd, tries)
    tries = tries or 0
    if (MenuOpen() and escKey ~= nil and tries < 2) then -- never 3 (Esc x3 hides the Character Info window)
        escKey()
        info.After(0.35, function() Search(cmd, tries + 1) end)
        return
    end
    C.Queue(cmd)
    dim = { at = os.clock() }
end

function info.DrawSeekers()
    -- The game's own member search: /sea with "inv" finds players with the Seeking party (invite)
    -- flag and opens its Search Results window, the same list as Party > Find Member. One click =
    -- one search, typed for you.
    if (imgui.Button('Find members seeking a party (all areas)##lfpseaall')) then Search('/sea all inv') end
    C.Tip('Runs /sea all inv: the game\'s Search Results window opens with everyone who has the Seeking party flag up, in any area you have been to.')
    imgui.SameLine()
    if (imgui.Button('This area##lfpseahere')) then Search('/sea inv') end
    C.Tip('Runs /sea inv: only players in your area.\nAn open game window (like the other search\'s results) is closed first.')
    local rows = Rows()
    local title = string.format('Seeking a party near you (%d)###lfpseek', #rows)
    if (not imgui.CollapsingHeader(title)) then return end
    imgui.TextDisabled('Players near you with the Seeking party flag up. Only players close enough for your')
    imgui.TextDisabled('game to show them count, not the whole zone or /sea results.')
    if (#rows == 0) then imgui.TextDisabled('Nobody near you has it up right now.'); return end
    for i, r in ipairs(rows) do
        imgui.Text(r.name)
        if (r.dist ~= nil) then imgui.SameLine(info.Px(130)); imgui.TextDisabled(string.format('%.0f yalms', r.dist)) end
        imgui.SameLine(info.Px(210))
        if (imgui.SmallButton('Tell##sktell' .. i)) then tell.to, tell.msg[1] = r.name, ''; imgui.OpenPopup('##sktellpop') end
        C.Tip('Type a /tell to ' .. r.name .. ' and send it.')
        imgui.SameLine()
        if (imgui.SmallButton('Invite##skinv' .. i)) then C.Queue('/pcmd add ' .. r.name) end
        C.Tip('Invites ' .. r.name .. ' to your party (/pcmd add).')
        imgui.SameLine()
        if (info.IsFriend ~= nil and info.IsFriend(r.name)) then
            imgui.TextDisabled('Friend')
        elseif (info.AddFriend ~= nil and imgui.SmallButton('Add friend##skfr' .. i)) then
            if (info.AddFriend(r.name)) then ctx.say(r.name .. ' added to your Friends list.') end
        end
        C.Tip('Adds ' .. r.name .. ' to the Friends tab (Lists > Friends).')
    end
    if (imgui.BeginPopup('##sktellpop')) then
        imgui.Text('Tell ' .. (tell.to or '?') .. ':')
        imgui.SetNextItemWidth(info.Px(320))
        if (imgui.IsWindowAppearing()) then imgui.SetKeyboardFocusHere() end
        local enter = imgui.InputText('##sktellmsg', tell.msg, 120, ImGuiInputTextFlags_EnterReturnsTrue or 32)
        if ((enter or imgui.Button('Send##sktellsend')) and tell.to ~= nil and tell.msg[1]:gsub('%s', '') ~= '') then
            C.Queue('/tell ' .. tell.to .. ' ' .. tell.msg[1])
            imgui.CloseCurrentPopup()
        end
        imgui.SameLine()
        if (imgui.Button('Cancel##sktellno')) then imgui.CloseCurrentPopup() end
        imgui.EndPopup()
    end
    imgui.Separator()
end

return M
end
