-- InfoManager: item lookup (Lookup tab, "Items"). Search any item in the game by name and see its
-- details from the game's own item data: description, level, jobs (your current job in green),
-- equipment slot, stack size, Rare / Ex, weapon damage and delay, and how many you own (this
-- character live, per bag, and your other characters from the Items tab's saved bags).
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}
local MAX_ID = 30000

local L = { index = nil, next = 1, search = { '' }, sel = nil, ownedOnly = { false }, equipOnly = { false }, jobOnly = { false } }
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
            if (n ~= nil and n ~= '' and n ~= '.') then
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
    if (imgui.SmallButton('Copy name##lkcopy')) then pcall(imgui.SetClipboardText, name) end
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

-- Open the lookup on an item: /lookup <name>
function M.command(cmd, args)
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
