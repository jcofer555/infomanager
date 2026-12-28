-- InfoManager: item lookup (Lookup tab, "Items"). Search any item in the game by name and see its
-- details from the game's own item data: description, level, jobs (your current job in green),
-- equipment slot, stack size, Rare / Ex, weapon damage and delay, and how many you own (this
-- character live, per bag, and your other characters from the Items tab's saved bags). Share in chat
-- sends the item as an auto-translate phrase.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}
local MAX_ID = 30719 -- the last id in the game's item files

local L = { index = nil, dots = {}, dotSearch = { '' }, dotPage = 1, dotSel = nil, next = 1, search = { '' }, sel = nil, ownedOnly = { false }, equipOnly = { false }, jobOnly = { false } }
local SLOTS = { 'Main', 'Sub', 'Ranged', 'Ammo', 'Head', 'Body', 'Hands', 'Legs', 'Feet', 'Neck', 'Waist', 'Ear', 'Ear', 'Ring', 'Ring', 'Back' }
local GREEN = { 0.45, 1.0, 0.45, 1 }

local function Str(v)
    if (type(v) == 'string') then return v end
    if (v ~= nil) then
        local ok, s = pcall(function() return v[1] end)
        if (ok and type(s) == 'string') then return s end
    end
    return nil
end

-- Builds the name index a slice at a time so the game never stutters.
local function BuildStep()
    if (L.index == nil) then L.index = {} end
    if (L.next > MAX_ID) then return true end
    local stop = math.min(L.next + 1500, MAX_ID)
    local res = C.Res()
    for id = L.next, stop do
        local ok, it = pcall(function() return res:GetItemById(id) end)
        if (ok and it ~= nil) then
            local n = Str(it.Name)
            if (n == '.') then
                -- The game's thousands of unused item slots are all named ".": they have their own section
                -- (user's ask). Id 0 means "no item" and can't be sent as a phrase.
                if (id > 0) then L.dots[#L.dots + 1] = id end
            elseif (n ~= nil and n ~= '') then
                L.index[#L.index + 1] = { id = id, n = n, l = n:lower(), slots = tonumber(it.Slots) or 0, jobs = tonumber(it.Jobs) or 0 }
            end
        end
    end
    L.next = stop + 1
    return L.next > MAX_ID
end

local function SlotText(mask)
    local t, seen = {}, {}
    for i, n in ipairs(SLOTS) do
        if (bit.band(mask, bit.lshift(1, i - 1)) ~= 0 and not seen[n]) then t[#t + 1] = n; seen[n] = true end
    end
    return table.concat(t, ', ')
end

local function DrawJobs(mask)
    local mj, _, sj = C.Jobs()
    local all = true
    for j = 1, 15 do if (bit.band(mask, bit.lshift(1, j)) == 0) then all = false end end
    if (all) then
        imgui.SameLine(); imgui.TextColored(GREEN, 'All jobs')
        return
    end
    local any = false
    for j = 1, #C.JOB do
        if (bit.band(mask, bit.lshift(1, j)) ~= 0) then
            any = true
            imgui.SameLine()
            if (j == mj or j == sj) then imgui.TextColored(GREEN, C.JOB[j]) else imgui.Text(C.JOB[j]) end
        end
    end
    if (not any) then imgui.SameLine(); imgui.TextDisabled('-') end
end

-- ----- Share an item in chat -----
-- An item as an auto-translate phrase, the way the game writes it: 0xFD 0x07 0x02 <id high> <id low> 0xFD.
-- A 0 byte would end the chat text early, so an id byte of 0 is sent as 0xFF and the type byte says
-- which one it was: 0x09 = the high byte, 0x0A = the low byte. (0x02 = English.)
local function ItemPhrase(id)
    local kind, hi, lo = 0x07, math.floor(id / 256), id % 256
    if (hi == 0) then kind, hi = 0x09, 0xFF elseif (lo == 0) then kind, lo = 0x0A, 0xFF end
    return string.char(0xFD, kind, 0x02, hi, lo, 0xFD)
end

local SHARE_GAP = 2 -- seconds between shares, so a double click does not send twice
local share = { last = nil, status = nil, id = nil }

local function DrawShare(id, name)
    C.ShareButton('Share in chat', 'lkshare', function(prefix)
        share.id = id
        if (not C.InGame()) then share.status = 'Log in (or finish zoning) first.'; return end
        if (share.last ~= nil and os.time() - share.last < SHARE_GAP) then share.status = 'Wait a moment before sharing again.'; return end
        share.last = os.time()
        C.Queue(prefix .. ' ' .. ItemPhrase(id))
        share.status = 'Sent ' .. name .. ' (' .. prefix .. ').'
    end)
    if (share.status ~= nil and share.id == id) then imgui.TextDisabled(share.status) end
end

-- ----- Copy an item to paste into the chat line -----
-- The clipboard holds text, which can't keep the phrase's bytes, so it gets the item's name. When Ctrl+V
-- (Ashita's /paste) is used in the open chat line while that name is still on the clipboard, the phrase is
-- added instead, the way /paste adds text: at the end of the line.
local copied = nil -- { id, name } of the last Copy for chat

local function CopyForChat(id, name)
    share.id = id
    if (pcall(imgui.SetClipboardText, name)) then
        copied = { id = id, name = name }
        share.status = 'Copied ' .. name .. '. Press Ctrl+V in the chat line to add it.'
    else
        share.status = 'Could not use the clipboard.'
    end
end

-- Adds an item to the end of the open chat line. Returns true, or nil and why not.
local function AddToChatLine(id, name)
    local chat = AshitaCore:GetChatManager()
    if ((tonumber(chat:IsInputOpen()) or 0) == 0) then return nil, 'Open the chat line first, then add ' .. name .. '.' end
    local line, phrase = chat:GetInputTextParsed() or '', ItemPhrase(id)
    local max = tonumber(chat:GetInputTextParsedLengthMax()) or 0
    if (max > 0 and #line + #phrase > max) then return nil, 'No room left in the chat line for ' .. name .. '.' end
    chat:SetInputText(line .. phrase)
    return true
end

-- Is the item from Copy for chat still what's on the clipboard?
local function CopiedItem()
    if (copied == nil) then return false end
    local ok, clip = pcall(imgui.GetClipboardText)
    return ok and clip == copied.name
end
-- True when the paste was for the copied item, whether or not it could be added. With the chat line closed
-- one Ctrl+V can get here twice (Ashita's bind works then), so the reason is said once.
local saidAt = -1
local function PasteItem()
    if (not CopiedItem()) then return false end
    local ok, done, why = pcall(AddToChatLine, copied.id, copied.name)
    if (ok and done) then return true end
    if (os.clock() - saidAt > 0.5) then
        saidAt = os.clock()
        ctx.say(ok and why or ('Could not paste the item: ' .. tostring(done)))
    end
    return true
end

-- Ctrl+V in the chat line. Ashita's own "/bind ^v /paste" does nothing while you type when its
-- keyboard.blockbindsduringinput setting is on, and key events may not reach addons while an addon window
-- has the keyboard (it does right after clicking Copy for chat), so the keys are read directly each frame.
local KeyDown, GameInFront = nil, nil
do
    local okF, ffi = pcall(require, 'ffi')
    if (okF) then
        pcall(ffi.cdef, 'short __stdcall GetAsyncKeyState(int vKey);')
        pcall(ffi.cdef, 'uint32_t GetCurrentProcessId(void);')
        pcall(ffi.cdef, 'void* __stdcall GetForegroundWindow(void);')
        pcall(ffi.cdef, 'uint32_t __stdcall GetWindowThreadProcessId(void* hWnd, uint32_t* pid);')
        local okU, user32 = pcall(ffi.load, 'user32')
        if (okU) then
            KeyDown = function(vk) return bit.band(user32.GetAsyncKeyState(vk), 0x8000) ~= 0 end
            GameInFront = function()
                local hwnd = user32.GetForegroundWindow()
                if (hwnd == nil) then return false end
                local pid = ffi.new('uint32_t[1]')
                user32.GetWindowThreadProcessId(hwnd, pid)
                return pid[0] == ffi.C.GetCurrentProcessId()
            end
        end
    end
end
local vWasDown = false
function M.present()
    if (KeyDown == nil) then return end
    local v = KeyDown(0x56)
    local pressed = v and not vWasDown
    vWasDown = v
    if (not pressed or not KeyDown(0x11) or KeyDown(0x12) or not GameInFront()) then return end -- Ctrl, not Alt
    local ok, typing = pcall(function() return imgui.GetIO().WantTextInput end)
    if (ok and typing == true) then return end -- a text box in an addon window has the keyboard
    local open = (tonumber(AshitaCore:GetChatManager():IsInputOpen()) or 0) ~= 0
    if (open) then
        local okB, off = pcall(function() return AshitaCore:GetInputManager():GetKeyboard():GetBlockBindsDuringInput() end)
        if (okB and off == false) then return end -- Ashita's own bind works
    end
    if (PasteItem()) then return end
    if (open) then C.Queue('/paste') end -- ordinary text: Ashita's paste
end

local function DrawDetails(id)
    local it = C.Item(id)
    if (it == nil) then imgui.TextDisabled('Item #' .. id .. ' not found.'); return end
    local name = Str(it.Name) or ('Item #' .. id)
    imgui.TextColored({ 1.0, 0.85, 0.4, 1.0 }, name)
    imgui.SameLine(); imgui.TextDisabled('(id ' .. id .. ')')
    local flags = tonumber(it.Flags) or 0
    local tags = {}
    if (bit.band(flags, 0x8000) ~= 0) then tags[#tags + 1] = 'Rare' end
    if (bit.band(flags, 0x4000) ~= 0) then tags[#tags + 1] = 'Ex' end
    if (#tags > 0) then imgui.SameLine(); imgui.TextColored({ 1.0, 0.6, 0.3, 1 }, table.concat(tags, ' ')) end

    -- Owned
    local total, per = C.CountItem(id)
    if (total > 0) then
        local bags = {}
        for b, n in pairs(per) do bags[#bags + 1] = b .. ' ' .. n end
        table.sort(bags)
        imgui.TextColored(GREEN, string.format('You own %d  (%s)', total, table.concat(bags, ', ')))
    else
        imgui.TextDisabled('You do not have this on this character.')
    end
    local me = C.PlayerName()
    local others = {}
    for n, t in pairs(C.OwnedAll()) do
        if (n ~= me and (t[id] or 0) > 0) then others[#others + 1] = n .. ': ' .. t[id] end
    end
    if (#others > 0) then
        table.sort(others)
        imgui.TextColored({ 0.6, 0.9, 1.0, 1 }, 'Other characters: ' .. table.concat(others, '   '))
    end
    imgui.Separator()

    local desc = Str(it.Description)
    if (desc ~= nil and desc ~= '') then
        imgui.PushTextWrapPos(0)
        imgui.Text(desc)
        imgui.PopTextWrapPos()
        local mj, _, sj = C.Jobs()
        for _, j in ipairs({ mj, sj }) do
            local ab = C.JOB[j]
            if (ab ~= nil and desc:find('%f[%a]' .. ab .. '%f[%A]')) then imgui.TextColored(GREEN, 'Mentions ' .. ab .. ' (your job).') end
        end
    end
    local slots = tonumber(it.Slots) or 0
    if (slots ~= 0) then
        imgui.TextDisabled('Slot:'); imgui.SameLine(); imgui.Text(SlotText(slots))
        local lv = tonumber(it.Level) or 0
        if (lv > 0) then imgui.TextDisabled('Level:'); imgui.SameLine(); imgui.Text(tostring(lv)) end
        imgui.TextDisabled('Jobs:')
        DrawJobs(tonumber(it.Jobs) or 0)
        local dmg, delay = tonumber(it.Damage) or 0, tonumber(it.Delay) or 0
        if (dmg > 0) then imgui.TextDisabled('Damage / delay:'); imgui.SameLine(); imgui.Text(dmg .. ' / ' .. delay) end
    end
    local stack = tonumber(it.StackSize) or 1
    imgui.TextDisabled('Stack:'); imgui.SameLine(); imgui.Text(tostring(stack))
    local charges = tonumber(it.MaxCharges) or 0
    if (charges > 0) then imgui.SameLine(); imgui.TextDisabled('  Charges:'); imgui.SameLine(); imgui.Text(tostring(charges)) end
    if (imgui.SmallButton('Copy name##lkcopy')) then copied = nil; pcall(imgui.SetClipboardText, name) end
    imgui.SameLine()
    if (imgui.SmallButton('Copy for chat##lkcopychat')) then CopyForChat(id, name) end
    C.Tip('Copies this item so Ctrl+V adds it to the chat line you are typing, as an auto-translate phrase.\nPasted anywhere else it is just the name.')
    imgui.SameLine()
    if (imgui.SmallButton('Add to chat line##lkaddchat')) then
        local ok, done, why = pcall(AddToChatLine, id, name)
        share.id = id
        share.status = (ok and done and 'Added ' .. name .. ' to the chat line.') or (ok and why) or ('Could not add it: ' .. tostring(done))
    end
    C.Tip('Adds this item to the end of the chat line you have open. No keys needed.')
    imgui.SameLine(); DrawShare(id, name)
end

function M.Draw()
    local done = BuildStep()
    local LX = 110
    imgui.Text('Item name:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(240))
    imgui.InputText('##lksearch', L.search, 64)
    imgui.SameLine(); imgui.TextDisabled('part of a name, like "sushi" or "haubergeon"')
    imgui.Checkbox('Only items I own##lkown', L.ownedOnly)
    imgui.SameLine(); imgui.Checkbox('Only equipment##lkeq', L.equipOnly)
    imgui.SameLine(); imgui.Checkbox('Usable by my job##lkjob', L.jobOnly)
    if (not done) then imgui.TextDisabled(string.format('Reading the item list... %d%%', math.floor(L.next / MAX_ID * 100))) end
    imgui.Separator()

    local q = L.search[1]:lower()
    local rows = {}
    if (q ~= '' or L.ownedOnly[1]) then
        local own = nil
        if (L.ownedOnly[1]) then
            own = {}
            for _, t in pairs(C.OwnedAll()) do for id in pairs(t) do own[id] = true end end
            pcall(function()
                local inv = C.Mem():GetInventory()
                for _, b in ipairs(C.BAGS) do
                    for j = 1, inv:GetContainerCountMax(b.id) or 0 do
                        local e = inv:GetContainerItem(b.id, j)
                        if (e ~= nil and e.Id ~= 0 and e.Id ~= 65535) then own[e.Id] = true end
                    end
                end
            end)
        end
        local mj = C.Jobs()
        for _, e in ipairs(L.index or {}) do
            if ((q == '' or e.l:find(q, 1, true)) and (own == nil or own[e.id])
                and (not L.equipOnly[1] or e.slots ~= 0)
                and (not L.jobOnly[1] or (e.slots ~= 0 and bit.band(e.jobs, bit.lshift(1, mj)) ~= 0))) then
                rows[#rows + 1] = e
                if (#rows >= 400) then break end
            end
        end
        table.sort(rows, function(a, b) return a.l < b.l end)
    end
    imgui.Text(#rows >= 400 and '400+ found (type more to narrow it down)' or (#rows .. ' found'))

    local avail = imgui.GetContentRegionAvail()
    local aw = (type(avail) == 'table') and (avail.x or avail[1]) or avail or 600
    if (info.BeginChild('##lklist', { math.floor(aw * 0.4), -4 }, true)) then
        for i, e in ipairs(rows) do
            if (imgui.Selectable(e.n .. '##lk' .. i, L.sel == e.id)) then L.sel = e.id end
        end
        if (q == '' and not L.ownedOnly[1]) then imgui.TextDisabled('Type part of an item name.') end
    end
    imgui.EndChild()
    imgui.SameLine()
    if (info.BeginChild('##lkdetail', { 0, -4 }, true)) then
        if (L.sel ~= nil) then DrawDetails(L.sel) else imgui.TextDisabled('Click an item to see its details.') end
    end
    imgui.EndChild()
end

-- The Placeholders section: every unused item slot (all named "."), told apart by item number.
local DOTS_PER_PAGE = 250
function M.DrawPlaceholders()
    local done = BuildStep()
    imgui.Text('Item number:'); imgui.SameLine(info.Px(110))
    imgui.SetNextItemWidth(info.Px(100))
    imgui.InputText('##lkdotsearch', L.dotSearch, 8)
    imgui.SameLine(); imgui.TextDisabled('The game\'s unused items. They are all named "."')
    if (not done) then imgui.TextDisabled(string.format('Reading the item list... %d%%', math.floor(L.next / MAX_ID * 100))) end
    imgui.Separator()

    local q = L.dotSearch[1]:gsub('%D', '')
    local rows = L.dots
    if (q ~= '') then
        rows = {}
        for _, id in ipairs(L.dots) do if (tostring(id):find(q, 1, true)) then rows[#rows + 1] = id end end
    end
    local pages = math.max(1, math.ceil(#rows / DOTS_PER_PAGE))
    L.dotPage = math.max(1, math.min(pages, L.dotPage))
    imgui.Text(#rows .. ' found')
    if (pages > 1) then
        imgui.SameLine()
        if (imgui.SmallButton('< Previous##lkdotprev')) then L.dotPage = math.max(1, L.dotPage - 1) end
        imgui.SameLine(); imgui.Text(string.format('Page %d of %d', L.dotPage, pages)); imgui.SameLine()
        if (imgui.SmallButton('Next >##lkdotnext')) then L.dotPage = math.min(pages, L.dotPage + 1) end
    end

    local avail = imgui.GetContentRegionAvail()
    local aw = (type(avail) == 'table') and (avail.x or avail[1]) or avail or 600
    if (info.BeginChild('##lkdotlist', { math.floor(aw * 0.4), -4 }, true)) then
        local first = (L.dotPage - 1) * DOTS_PER_PAGE
        for i = first + 1, math.min(first + DOTS_PER_PAGE, #rows) do
            local id = rows[i]
            if (imgui.Selectable('.   (id ' .. id .. ')##lkdot' .. id, L.dotSel == id)) then L.dotSel = id end
        end
    end
    imgui.EndChild()
    imgui.SameLine()
    if (info.BeginChild('##lkdotdetail', { 0, -4 }, true)) then
        if (L.dotSel ~= nil) then DrawDetails(L.dotSel) else imgui.TextDisabled('Click an item to see its details and share it.') end
    end
    imgui.EndChild()
end

-- Open the lookup on an item: /lookup <name>
function M.command(cmd, args)
    if (cmd == 'paste') then
        return PasteItem()
    end
    if (cmd ~= 'lookup') then return false end
    if (not info.settings.Tab('Lookup')) then ctx.say('The Lookup tab is turned off.'); return true end
    local q = table.concat(args, ' ', 2)
    L.search[1] = q
    info.lookupKind = 'Items'
    ctx.showWindow('Lookup')
    return true
end

info.itemLookup = M
return M
end
