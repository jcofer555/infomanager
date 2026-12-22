-- InfoManager: Lists tab. Your own to-do lists, as many as you like, saved for all your
-- characters in lists.lua. Each line can be ticked off, moved, edited or removed.
-- Lines that name something the addon knows are linked:
--   * an item ("Silent Oil", "12 Silent Oil" or "Silent Oil x12"): shows how many you have (and of how
--     many you want), and Find opens the Items tab searching for it;
--   * a key item: shows whether this character has it;
--   * a Highwind airship ("Highwind Bastok"): shows its countdown from the Resets tab.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local S = C.Load('lists.lua') or {}
S.lists = S.lists or {} -- { { name, items = { { text, done } } } }
if (#S.lists == 0) then S.lists[1] = { name = 'To do', items = {} } end
S.cur = math.min(math.max(tonumber(S.cur) or 1, 1), #S.lists)
local function Save() C.Save('lists.lua', S) end

local F = { add = { '' }, newName = { '' }, rename = { '' }, edit = nil, editText = { '' } }

-- "12 Silent Oil", "Silent Oil x12", "Silent Oil" -> name, wanted (or nil)
local function SplitCount(text)
    local t = (text or ''):gsub('^%s+', ''):gsub('%s+$', '')
    local n, rest = t:match('^(%d+)%s*[xX]?%s+(.+)$')
    if (n ~= nil) then return rest, tonumber(n) end
    rest, n = t:match('^(.-)%s*[xX]%s*(%d+)$')
    if (rest ~= nil and rest ~= '') then return rest, tonumber(n) end
    return t, nil
end

-- Counts are read at most once a second per item (reading every bag each frame is slow).
local counts = {}
local function Count(id)
    local c = counts[id]
    if (c == nil or os.clock() - c.at > 1) then
        local total = C.CountItem(id)
        c = { n = total or 0, at = os.clock() }
        counts[id] = c
    end
    return c.n
end

-- Key items this character has, by lower-case name (rebuilt when the saved list changes).
local kiFor, kiOwned = nil, {}
local function KeyItemOwned(d, name)
    local ki = d and d.keyitems
    if (kiFor ~= ki) then
        kiFor, kiOwned = ki, {}
        for _, id in ipairs((ki and ki.ids) or {}) do
            local ok, n = pcall(function() return AshitaCore:GetResourceManager():GetString('keyitems.names', id) end)
            if (ok and type(n) == 'string' and n ~= '') then kiOwned[n:lower()] = true end
        end
    end
    local key = name:lower()
    if (kiOwned[key]) then return true end
    if (d and type(d.kiManual) == 'table') then
        for k, v in pairs(d.kiManual) do if (v and tostring(k):lower() == key) then return true end end
    end
    return nil
end
-- Is this a key item name at all? (checked once per name)
local kiNames = nil
local function IsKeyItem(name)
    if (kiNames == nil) then
        kiNames = {}
        pcall(function()
            local rm = AshitaCore:GetResourceManager()
            for id = 1, 3200 do
                local n = rm:GetString('keyitems.names', id)
                if (type(n) == 'string' and n ~= '') then kiNames[n:lower()] = true end
            end
        end)
    end
    return kiNames[name:lower()] == true
end

local AIRSHIPS = { 'Bastok', 'San d\'Oria', 'Windurst', 'Kazham' }

-- The linked part shown after a line.
local function DrawLink(d, text, li, i)
    local name, want = SplitCount(text)
    if (name == '') then return end
    -- Highwind airship
    local hw = name:lower():match('^highwind%s+(.+)$')
    if (hw ~= nil) then
        for _, a in ipairs(AIRSHIPS) do
            if (a:lower():gsub('\'', '') == hw:gsub('\'', '')) then
                imgui.SameLine()
                local left = info.timers and info.timers.Left and info.timers.Left('hw:' .. a)
                if (left == nil) then imgui.TextDisabled('(no kill time)')
                elseif (left <= 0) then C.Green('(can spawn now)')
                else C.Orange('(in ' .. C.FmtDuration(left) .. ')') end
                return
            end
        end
    end
    -- Item
    local it = C.ItemByName(name)
    if (it ~= nil) then
        local have = Count(it.Id)
        imgui.SameLine()
        local txt = want and string.format('(have %d/%d)', have, want) or string.format('(have %d)', have)
        if (want and have >= want) or (not want and have > 0) then C.Green(txt) else C.Orange(txt) end
        imgui.SameLine()
        if (imgui.SmallButton('Find##lsf' .. li .. '_' .. i)) then
            if (ctx.items and ctx.items.SetSearch) then pcall(ctx.items.SetSearch, it.Name and it.Name[1] or name) end
            info.selectItemsTab = true
        end
        C.Tip('Open the Items tab searching for ' .. name .. ' (where it is on every character).')
        return
    end
    -- Key item
    if (IsKeyItem(name)) then
        imgui.SameLine()
        if (KeyItemOwned(d, name)) then C.Green('(key item: have it)') else C.Orange('(key item: missing)') end
    end
end

local function Draw(d)
    local L = S.lists[S.cur]
    -- Which list
    imgui.SetNextItemWidth(180)
    if (imgui.BeginCombo('List##lscur', L.name)) then
        for i, l in ipairs(S.lists) do
            local open = 0
            for _, e in ipairs(l.items) do if (not e.done) then open = open + 1 end end
            if (imgui.Selectable(l.name .. ' (' .. open .. ')##lsl' .. i, i == S.cur)) then S.cur = i; F.edit = nil; Save() end
        end
        imgui.EndCombo()
    end
    imgui.SameLine()
    imgui.SetNextItemWidth(130)
    imgui.InputText('##lsnew', F.newName, 40)
    imgui.SameLine()
    if (imgui.Button('New list##lsnewb')) then
        local n = F.newName[1]:gsub('^%s+', ''):gsub('%s+$', '')
        if (n == '') then n = 'List ' .. (#S.lists + 1) end
        S.lists[#S.lists + 1] = { name = n, items = {} }
        S.cur = #S.lists; F.newName[1] = ''; Save()
        L = S.lists[S.cur]
    end
    if (imgui.CollapsingHeader('Rename or delete this list##lsopts')) then
        imgui.SetNextItemWidth(180)
        if (F.rename.for_ ~= S.cur) then F.rename[1] = L.name; F.rename.for_ = S.cur end
        imgui.InputText('##lsren', F.rename, 40)
        imgui.SameLine()
        if (imgui.SmallButton('Rename##lsrenb') and F.rename[1]:gsub('%s', '') ~= '') then L.name = F.rename[1]; Save() end
        imgui.SameLine()
        if (imgui.SmallButton('Remove done lines##lsclr')) then
            for i = #L.items, 1, -1 do if (L.items[i].done) then table.remove(L.items, i) end end
            Save()
        end
        imgui.SameLine()
        if (#S.lists > 1) then
            if (imgui.SmallButton('Delete list##lsdel')) then imgui.OpenPopup('lsdelq') end
            if (imgui.BeginPopup('lsdelq')) then
                imgui.Text('Delete "' .. L.name .. '" and its ' .. #L.items .. ' lines?')
                if (imgui.Button('Delete##lsdely')) then
                    table.remove(S.lists, S.cur); S.cur = math.max(1, S.cur - 1); Save()
                    imgui.CloseCurrentPopup()
                end
                imgui.SameLine()
                if (imgui.Button('Keep##lsdeln')) then imgui.CloseCurrentPopup() end
                imgui.EndPopup()
            end
        end
        L = S.lists[S.cur]
    end

    -- Add a line
    imgui.SetNextItemWidth(300)
    local entered = imgui.InputText('##lsadd', F.add, 120, ImGuiInputTextFlags_EnterReturnsTrue or 32)
    imgui.SameLine()
    if ((imgui.Button('Add##lsaddb') or entered) and F.add[1]:gsub('%s', '') ~= '') then
        L.items[#L.items + 1] = { text = F.add[1], done = false }
        F.add[1] = ''; Save()
    end
    C.Tip('Items link up: "Silent Oil", "12 Silent Oil" or "Silent Oil x12" show how many you have.\nKey item names show if you have it. "Highwind Bastok" shows its countdown.')
    imgui.Separator()

    if (#L.items == 0) then imgui.TextDisabled('Nothing on this list yet. Type a line above and press Add.') end
    local move, del = nil, nil
    for i, e in ipairs(L.items) do
        imgui.PushID('lsrow' .. S.cur .. '_' .. i)
        local v = { e.done == true }
        if (imgui.Checkbox('##done', v)) then e.done = v[1]; Save() end
        imgui.SameLine()
        if (F.edit == i) then
            imgui.SetNextItemWidth(260)
            local ok = imgui.InputText('##edit', F.editText, 120, ImGuiInputTextFlags_EnterReturnsTrue or 32)
            imgui.SameLine()
            if ((imgui.SmallButton('Save') or ok) and F.editText[1]:gsub('%s', '') ~= '') then e.text = F.editText[1]; F.edit = nil; Save() end
            imgui.SameLine()
            if (imgui.SmallButton('Cancel')) then F.edit = nil end
        else
            if (e.done) then imgui.TextDisabled(e.text) else imgui.Text(e.text) end
            if (imgui.IsItemHovered() and imgui.IsMouseDoubleClicked(0)) then F.edit = i; F.editText[1] = e.text end
            if (not e.done) then pcall(DrawLink, d, e.text, S.cur, i) end
            imgui.SameLine()
            if (imgui.SmallButton('...')) then imgui.OpenPopup('lsrowmenu') end
            if (imgui.BeginPopup('lsrowmenu')) then
                if (imgui.Selectable('Edit')) then F.edit = i; F.editText[1] = e.text end
                if (i > 1 and imgui.Selectable('Move to top')) then move = { i, 1 } end
                if (i > 1 and imgui.Selectable('Move up')) then move = { i, i - 1 } end
                if (i < #L.items and imgui.Selectable('Move down')) then move = { i, i + 1 } end
                if (i < #L.items and imgui.Selectable('Move to bottom')) then move = { i, #L.items } end
                if (#S.lists > 1 and imgui.BeginMenu('Move to list')) then
                    for li, l in ipairs(S.lists) do
                        if (li ~= S.cur and imgui.MenuItem(l.name .. '##mv' .. li)) then
                            l.items[#l.items + 1] = e; del = i
                        end
                    end
                    imgui.EndMenu()
                end
                if (imgui.Selectable('Delete')) then del = i end
                imgui.EndPopup()
            end
        end
        imgui.PopID()
    end
    if (move ~= nil and C.MoveTo(L.items, move[1], move[2])) then Save() end
    if (del ~= nil) then table.remove(L.items, del); F.edit = nil; Save() end
end

-- The Lists tab: To-Do (the lists above), Friends and Blacklist (im_social) as subtabs.
-- info.selectTab = 'To-Do' / 'Friends' / 'Blacklist' opens that one.
local SUBS = { { 'To-Do', function(d) Draw(d) end },
    { 'Friends', function(d) if (info.DrawFriendsTab) then info.DrawFriendsTab(d) end end },
    { 'Blacklist', function(d) if (info.DrawBlacklistTab) then info.DrawBlacklistTab(d) end end } }
local function DrawLists(d)
    if (imgui.BeginTabBar('##liststabs')) then
        for _, sub in ipairs(SUBS) do
            local open
            if (info.selectTab == sub[1]) then
                info.selectTab = nil
                open = imgui.BeginTabItem(sub[1] .. '##lsub', nil, ImGuiTabItemFlags_SetSelected or 2)
            else
                open = imgui.BeginTabItem(sub[1] .. '##lsub')
            end
            if (open) then
                local ok, err = pcall(sub[2], d)
                if (not ok) then imgui.TextColored({ 1, 0.4, 0.4, 1 }, 'Error: ' .. tostring(err)) end
                imgui.EndTabItem()
            end
        end
        imgui.EndTabBar()
    end
end
M.tabs = { { name = 'Lists', draw = DrawLists, subs = { 'To-Do', 'Friends', 'Blacklist' } } }
return M
end
