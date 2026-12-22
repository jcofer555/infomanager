--[[
    InfoManager: Settings > Arrange tabs.
    - Combine tabs: a combined tab sits in the tab bar like any tab and holds the tabs you put in it,
      in the order you choose (they show as a row of tabs inside it).
    - Order inside tabs: the parts of a tab (for example Teleports and Outpost Warps on Warps) can be
      put in another order. Lists come from info.SECTIONS in infomanager.lua.
    - Lock: stops any change to the tab layout (combining, tab order, order inside tabs) until unlocked.
    Saved in window_settings.lua: tabGroups, sectionOrder, layoutLock.
]]--

local imgui = require('imgui')

return function(info, ctx)
local C = info.C
local M = {}

local F = { newName = { '' }, rename = {}, msg = nil }

local function WS()
    info.windowSettings = info.windowSettings or {}
    return info.windowSettings
end
local function Save() info.SaveWindowSettings() end
local function Locked() return WS().layoutLock == true end

local function Groups()
    local ws = WS()
    if (type(ws.tabGroups) ~= 'table') then ws.tabGroups = {} end
    return ws.tabGroups
end

-- Every real tab name (no combined tabs), in tab order.
local function AllTabs()
    local out = {}
    for _, n in ipairs(info.settings.Order()) do
        if (n:sub(1, 6) ~= 'group:') then out[#out + 1] = n end
    end
    return out
end

local function NameTaken(name, except)
    local low = name:lower()
    if (low == 'settings') then return true end
    for _, n in ipairs(AllTabs()) do if (n:lower() == low) then return true end end
    for _, g in ipairs(Groups()) do if (g ~= except and g.name:lower() == low) then return true end end
    return false
end

local function Swap(t, i, j) t[i], t[j] = t[j], t[i] end

local function AddToGroup(g, tab)
    if (#g.tabs == 0) then
        -- The combined tab takes the place of the first tab put in it.
        local top = info.settings.TopOrder()
        for i, n in ipairs(top) do if (n == tab) then top[i] = 'group:' .. g.name end end
        g.tabs[1] = tab
        info.settings.SetTopOrder(top)
    else
        g.tabs[#g.tabs + 1] = tab
        Save()
    end
end

local function RenameGroup(g, new)
    local old = 'group:' .. g.name
    local key = 'group:' .. new
    local ws = WS()
    for i, n in ipairs(ws.tabOrder or {}) do if (n == old) then ws.tabOrder[i] = key end end
    if (ws.hiddenTabs and ws.hiddenTabs[old]) then ws.hiddenTabs[old] = nil; ws.hiddenTabs[key] = true end
    g.name = new
    Save()
end

local function DrawGroups(locked)
    imgui.Text('Combined tabs')
    imgui.TextDisabled('A combined tab holds other tabs: they show as a row of tabs inside it.')
    if (not locked) then
        imgui.SetNextItemWidth(180)
        imgui.InputText('##arrnew', F.newName, 40)
        imgui.SameLine()
        if (imgui.Button('Make a combined tab##arrmk')) then
            local nm = (F.newName[1] or ''):gsub('^%s+', ''):gsub('%s+$', '')
            if (nm == '') then F.msg = 'Type a name for it first.'
            elseif (nm:find('##', 1, true) or nm:find(':', 1, true)) then F.msg = 'Leave out ## and : in the name.'
            elseif (NameTaken(nm)) then F.msg = 'There is already a tab called ' .. nm .. '.'
            else
                local gs = Groups()
                gs[#gs + 1] = { name = nm, tabs = {} }
                F.newName[1] = ''
                F.msg = 'Made ' .. nm .. '. Now add tabs to it below.'
                Save()
            end
        end
        if (F.msg) then imgui.TextDisabled(F.msg) end
    end
    local gs = Groups()
    if (#gs == 0) then imgui.TextDisabled('No combined tabs yet.') end
    local remove = nil
    for gi, g in ipairs(gs) do
        g.tabs = (type(g.tabs) == 'table') and g.tabs or {}
        imgui.PushID('arrg' .. gi)
        local head = g.name .. ((#g.tabs == 0) and '  (empty: not shown yet)' or ('  (' .. #g.tabs .. ' tabs)'))
        if (imgui.CollapsingHeader(head .. '###arrgh' .. gi)) then
            imgui.Indent(10)
            if (#g.tabs == 0) then imgui.TextDisabled('Add a tab to show it in the tab bar.') end
            local mv, out = nil, nil
            for i, t in ipairs(g.tabs) do
                imgui.Text(i .. '. ' .. t)
                if (not locked) then
                    imgui.SameLine(220)
                    if (i > 1) then if (imgui.SmallButton('Up##gu' .. i)) then mv = { i, i - 1 } end else imgui.TextDisabled('  Up') end
                    imgui.SameLine()
                    if (i < #g.tabs) then if (imgui.SmallButton('Down##gd' .. i)) then mv = { i, i + 1 } end else imgui.TextDisabled('Down') end
                    imgui.SameLine()
                    if (imgui.SmallButton('Take out##go' .. i)) then out = i end
                    C.Tip('Puts ' .. t .. ' back in the tab bar on its own.')
                end
            end
            if (mv) then Swap(g.tabs, mv[1], mv[2]); Save() end
            if (out) then table.remove(g.tabs, out); Save() end
            if (not locked) then
                imgui.SetNextItemWidth(180)
                if (imgui.BeginCombo('##arradd', 'Add a tab...')) then
                    for _, t in ipairs(AllTabs()) do
                        if (info.TabGroupOf(t) == nil and imgui.Selectable(t .. '##arra' .. t)) then AddToGroup(g, t) end
                    end
                    imgui.EndCombo()
                end
                C.Tip('Only tabs that aren\'t in a combined tab yet are listed.')
                F.rename[gi] = F.rename[gi] or { g.name }
                imgui.SetNextItemWidth(180)
                imgui.InputText('##arrren', F.rename[gi], 40)
                imgui.SameLine()
                if (imgui.SmallButton('Rename##arrrn')) then
                    local nm = (F.rename[gi][1] or ''):gsub('^%s+', ''):gsub('%s+$', '')
                    if (nm ~= '' and nm ~= g.name and not nm:find('##', 1, true) and not nm:find(':', 1, true) and not NameTaken(nm, g)) then
                        RenameGroup(g, nm)
                    else
                        F.rename[gi][1] = g.name
                    end
                end
                imgui.SameLine()
                if (imgui.SmallButton('Split it up##arrdel')) then remove = gi end
                C.Tip('Removes this combined tab. Its tabs go back to the tab bar on their own.')
            end
            imgui.Unindent(10)
        end
        imgui.PopID()
    end
    if (remove) then table.remove(gs, remove); F.rename = {}; Save() end
end

local function DrawSectionOrder(locked)
    imgui.Text('Order inside tabs')
    imgui.TextDisabled('Put the parts of a tab in the order you like. Combined or not, it works the same.')
    for li, l in ipairs(info.SECTIONS or {}) do
        imgui.PushID('arrs' .. li)
        local title = (l.id == l.tab) and (l.tab .. ' tab') or (l.id .. '  (on the ' .. l.tab .. ' tab)')
        if (imgui.TreeNode(title .. '###arrst' .. li)) then
            local order = info.SectionOrder(l.id)
            local names = {}
            for _, e in ipairs(l.list) do names[e[1]] = e[2] end
            local mv = nil
            for i, k in ipairs(order) do
                imgui.Text(i .. '. ' .. (names[k] or k))
                if (not locked) then
                    imgui.SameLine(320)
                    if (i > 1) then if (imgui.SmallButton('Up##su' .. i)) then mv = { i, i - 1 } end else imgui.TextDisabled('  Up') end
                    imgui.SameLine()
                    if (i < #order) then if (imgui.SmallButton('Down##sd' .. i)) then mv = { i, i + 1 } end else imgui.TextDisabled('Down') end
                end
            end
            local ws = WS()
            if (mv) then
                Swap(order, mv[1], mv[2])
                ws.sectionOrder = (type(ws.sectionOrder) == 'table') and ws.sectionOrder or {}
                ws.sectionOrder[l.id] = order
                Save()
            end
            if (not locked and type(ws.sectionOrder) == 'table' and ws.sectionOrder[l.id] ~= nil) then
                if (imgui.SmallButton('Default order##sdef')) then ws.sectionOrder[l.id] = nil; Save() end
            end
            imgui.TreePop()
        end
        imgui.PopID()
    end
    imgui.TextDisabled('Tabs not listed here are one list or table, so there is nothing in them to reorder.')
end

local function DrawArrange()
    local ws = WS()
    local lk = { ws.layoutLock == true }
    if (imgui.Checkbox('Lock the tab layout##arrlock', lk)) then ws.layoutLock = lk[1] or nil; Save() end
    C.Tip('While it is on, combined tabs, the tab order (Tabs and checks) and the order inside tabs\ncan\'t be changed, so nothing gets moved by accident. Untick it to make changes.')
    local locked = Locked()
    if (locked) then imgui.TextColored({ 1.0, 0.75, 0.3, 1 }, 'Locked: untick the box above to make changes.') end
    imgui.Separator()
    DrawGroups(locked)
    imgui.Spacing()
    imgui.Separator()
    DrawSectionOrder(locked)
    if (not locked) then
        C.ResetButton('arrange', function()
            ws.tabGroups, ws.sectionOrder = nil, nil
            F.rename = {}
            Save()
        end, 'the combined tabs and the order inside tabs (every tab goes back on its own)')
    end
end

M.settings = { { name = 'Arrange tabs', draw = DrawArrange } }
return M
end
