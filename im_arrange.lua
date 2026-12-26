--[[
    InfoManager: Settings > General > Arrange tabs.
    - Tabs: show / hide each tab (and combined tab) and set their order in the tab bar.
    - Combined tabs: a combined tab sits in the tab bar like any tab and holds copies of the tabs you
      put in it, in the order you choose (they show as a row of tabs inside it). A tab stays on its
      own too unless you untick it in the Tabs list.
    - Order inside tabs: the parts of a tab (for example Teleports and Outpost Warps on Warps) can be
      put in another order. Lists come from info.SECTIONS in infomanager.lua.
    - Rename any tab, pick the tab the window opens on, show every tab again.
    Saved in window_settings.lua: hiddenTabs, tabOrder, tabGroups, sectionOrder, tabLabels, startTab, tabsPerRow.
]]--

local imgui = require('imgui')

return function(info, ctx)
local C = info.C
local M = {}

local F = { newName = { '' }, newStyle = 'subtabs', rename = {}, msg = nil, tabName = { '' }, tabMsg = nil }

local function WS()
    info.windowSettings = info.windowSettings or {}
    return info.windowSettings
end
local function L(n) return info.TabLabel and info.TabLabel(n) or n end
local function Save() info.SaveWindowSettings(); if (info.TabsChanged ~= nil) then info.TabsChanged() end end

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

local function NameTaken(name, except, exceptTab)
    local low = name:lower()
    if (low == 'settings') then return true end
    for _, n in ipairs(AllTabs()) do if (n ~= exceptTab and L(n):lower() == low) then return true end end
    for _, g in ipairs(Groups()) do if (g ~= except and g.name:lower() == low) then return true end end
    return false
end

local function InGroup(g, tab)
    for _, t in ipairs(g.tabs) do if (t == tab) then return true end end
    return false
end

local function AddToGroup(g, tab)
    if (#g.tabs == 0) then
        -- The combined tab first shows up right after the first tab put in it.
        local top = info.settings.TopOrder()
        local key = 'group:' .. g.name
        local out = {}
        for _, n in ipairs(top) do
            out[#out + 1] = n
            if (n == tab) then out[#out + 1] = key end
        end
        g.tabs[1] = tab
        info.settings.SetTopOrder(out)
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
    if (ws.startTab == old) then ws.startTab = key end -- "Open on this tab" follows the new name
    if (info.BarTabRenamed ~= nil) then info.BarTabRenamed(old, key) end -- so does its Show / Hide bar button
    g.name = new
    F.rename = {}
    Save()
end

local function DeleteGroup(gi)
    local gs = Groups()
    local g = gs[gi]
    if (g == nil) then return end
    local key = 'group:' .. g.name
    local ws = WS()
    if (ws.hiddenTabs) then ws.hiddenTabs[key] = nil; if (next(ws.hiddenTabs) == nil) then ws.hiddenTabs = nil end end
    if (ws.tabOrder) then
        for i = #ws.tabOrder, 1, -1 do if (ws.tabOrder[i] == key) then table.remove(ws.tabOrder, i) end end
    end
    if (ws.startTab == key) then ws.startTab = nil end
    if (info.BarTabRenamed ~= nil) then info.BarTabRenamed(key, nil) end
    table.remove(gs, gi)
    -- Its tabs come back on their own if no other combined tab holds them (so none goes missing).
    for _, t in ipairs(g.tabs or {}) do
        local elsewhere = false
        for _, o in ipairs(gs) do for _, x in ipairs(o.tabs or {}) do if (x == t) then elsewhere = true end end end
        if (not elsewhere and ws.hiddenTabs) then ws.hiddenTabs[t] = nil end
    end
    if (ws.hiddenTabs and next(ws.hiddenTabs) == nil) then ws.hiddenTabs = nil end
    F.rename = {}
    Save()
end

-- Your own name for a tab (shown in the tab bar, inside combined tabs and on the controller highlight).
local function SetTabLabel(name, label)
    local ws = WS()
    ws.tabLabels = (type(ws.tabLabels) == 'table') and ws.tabLabels or {}
    ws.tabLabels[name] = (label ~= nil and label ~= '' and label ~= name) and label or nil
    if (next(ws.tabLabels) == nil) then ws.tabLabels = nil end
    Save()
end

-- Rename popup for one row of the Tabs list (a tab, or a combined tab).
local function RenamePopup(name, g)
    local pid = 'arrrenpop' .. name
    if (imgui.SmallButton('Rename##arrrb' .. name)) then
        F.tabName[1] = (g ~= nil) and g.name or L(name)
        F.tabMsg = nil
        imgui.OpenPopup(pid)
    end
    C.Tip((g ~= nil) and 'Give this combined tab another name.' or 'Give this tab your own name (it keeps working the same).')
    if (imgui.BeginPopup(pid)) then
        imgui.Text((g ~= nil) and 'New name for this combined tab:' or ('New name for the ' .. name .. ' tab:'))
        imgui.SetNextItemWidth(info.Px(200))
        imgui.InputText('##arrrnin' .. name, F.tabName, 40)
        local nm = (F.tabName[1] or ''):gsub('^%s+', ''):gsub('%s+$', '')
        if (imgui.Button('Save##arrrns' .. name)) then
            if (nm == '') then F.tabMsg = 'Type a name first.'
            elseif (nm:find('##', 1, true) or nm:find(':', 1, true)) then F.tabMsg = 'Leave out ## and : in the name.'
            elseif (NameTaken(nm, g, (g == nil) and name or nil)) then F.tabMsg = 'There is already a tab called ' .. nm .. '.'
            else
                if (g ~= nil) then RenameGroup(g, nm) else SetTabLabel(name, nm) end
                imgui.CloseCurrentPopup()
            end
        end
        if (g == nil and L(name) ~= ((info.TAB_LABELS or {})[name] or name)) then
            imgui.SameLine()
            if (imgui.Button('Original name##arrrno' .. name)) then SetTabLabel(name, nil); imgui.CloseCurrentPopup() end
        end
        imgui.SameLine()
        if (imgui.Button('Cancel##arrrnc' .. name)) then imgui.CloseCurrentPopup() end
        if (F.tabMsg) then imgui.TextDisabled(F.tabMsg) end
        imgui.EndPopup()
    end
end

-- "Open on this tab": which tab /info opens on (default: the one you had open last).
local function DrawStartTab()
    local ws = WS()
    local list = { { '', 'The one I had open last' } }
    for _, n in ipairs(info.settings.TopOrder()) do
        local g = (n:sub(1, 6) == 'group:') and info.TabGroupByKey(n) or nil
        if (info.settings.Shown(n)) then list[#list + 1] = { n, (g ~= nil) and g.name or L(n) } end
    end
    list[#list + 1] = { 'Settings', 'Settings' }
    local cur = list[1][2]
    for _, e in ipairs(list) do if (e[1] == (ws.startTab or '')) then cur = e[2] end end
    imgui.Text('Open on this tab:')
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(200))
    if (imgui.BeginCombo('##arrstart', cur)) then
        if (imgui.Selectable(list[1][2] .. '##arrst0', (ws.startTab or '') == '')) then ws.startTab = nil; info.SaveWindowSettings() end
        local rest = {}
        for i = 2, #list do rest[#rest + 1] = list[i] end
        for _, p in ipairs(info.ABC(rest, function(e) return e[2] end)) do local e = p[2]
            if (imgui.Selectable(e[2] .. '##arrst' .. e[1], ws.startTab == e[1])) then ws.startTab = e[1]; info.SaveWindowSettings() end
        end
        imgui.EndCombo()
    end
    C.Tip('The tab the Character Info window shows when you open it.')
end

-- "Tabs per row": how many tabs of the main window go in a row before the next one starts.
local function DrawPerRow()
    imgui.Text('Tabs per row:')
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(200))
    local v = { info.TabsPerRow() }
    if (imgui.SliderInt('##arrperrow', v, 1, info.TABS_PER_ROW_MAX)) then
        WS().tabsPerRow = (v[1] ~= info.TABS_PER_ROW) and v[1] or nil
        info.SaveWindowSettings()
    end
    if (WS().tabsPerRow ~= nil) then
        imgui.SameLine()
        if (imgui.SmallButton('Default##arrperrowdef')) then WS().tabsPerRow = nil; info.SaveWindowSettings() end
    end
end

local function DrawTabs()
    imgui.Text('Tabs')
    imgui.TextDisabled('Untick a tab to take it off the tab bar (it still shows inside any combined tab it is in).')
    imgui.TextDisabled('Settings always stays last. Rename gives a tab your own name.')
    DrawStartTab()
    DrawPerRow()
    local order = info.settings.TopOrder()
    local to, from = nil, nil
    local work = info.settings.TAB_WORK or {}
    if (imgui.BeginTable('##arrtabs', 3, ImGuiTableFlags_RowBg)) then
        imgui.TableSetupColumn('Tab')
        imgui.TableSetupColumn('Order', ImGuiTableColumnFlags_WidthFixed, info.Px(210))
        imgui.TableSetupColumn('Name', ImGuiTableColumnFlags_WidthFixed, info.Px(60))
        for i, name in ipairs(order) do
            imgui.TableNextRow()
            imgui.TableNextColumn()
            local g = (name:sub(1, 6) == 'group:') and info.TabGroupByKey(name) or nil
            local shownNames = {}
            if (g ~= nil) then for _, t in ipairs(g.tabs) do shownNames[#shownNames + 1] = L(t) end end
            local label = (g ~= nil) and (g.name .. '  (holds: ' .. table.concat(shownNames, ', ') .. ')') or L(name)
            if (g == nil) then
                -- Say which combined tabs it is also in, and its original name if you renamed it.
                local inG = {}
                for _, og in ipairs(info.TabGroupsWith and info.TabGroupsWith(name) or {}) do inG[#inG + 1] = og.name end
                if (L(name) ~= ((info.TAB_LABELS or {})[name] or name)) then label = label .. '  (' .. name .. ')' end
                if (#inG > 0) then label = label .. '  (also in ' .. table.concat(inG, ', ') .. ')' end
            end
            local v = { info.settings.Shown(name) }
            if (imgui.Checkbox(label .. '##arrshow' .. name, v)) then info.settings.Set('hiddenTabs', name, v[1]) end
            if (g == nil and work[name] and imgui.IsItemHovered()) then
                imgui.SetTooltip('Hiding this tab (and keeping it out of every combined tab) also stops ' .. work[name] .. '.')
            end
            imgui.TableNextColumn()
            local t = C.MoveButtons(i, #order, 'tab' .. i)
            if (t) then to, from = t, i end
            imgui.TableNextColumn()
            RenamePopup(name, g)
        end
        imgui.EndTable()
    end
    if (to ~= nil and C.MoveTo(order, from, to)) then info.settings.SetTopOrder(order) end
    if (WS().tabOrder ~= nil and imgui.SmallButton('Default tab order##arrdef')) then
        WS().tabOrder = nil
        Save()
    end
    if (type(WS().hiddenTabs) == 'table') then
        if (WS().tabOrder ~= nil) then imgui.SameLine() end
        if (imgui.SmallButton('Show every tab##arrshowall')) then WS().hiddenTabs = nil; Save() end
        C.Tip('Ticks every tab and combined tab again (tabs inside combined tabs also show on their own).')
    end
    if (type(WS().tabLabels) == 'table') then
        imgui.SameLine()
        if (imgui.SmallButton('Original tab names##arrorignames')) then WS().tabLabels = nil; Save() end
        C.Tip('Puts back the original name of every tab you renamed.')
    end
end

local function DrawGroups()
    imgui.Text('Combined tabs')
    imgui.TextDisabled('A combined tab holds other tabs, either as a row of tabs inside it (subtabs) or all on one page,')
    imgui.TextDisabled('one under another, each with its tab name as a header (sections). Either way you set the order.')
    imgui.Text('Show the tabs in it as:')
    imgui.SameLine()
    if (imgui.RadioButton('Subtabs##arrns', F.newStyle == 'subtabs')) then F.newStyle = 'subtabs' end
    imgui.SameLine()
    if (imgui.RadioButton('Sections on one page##arrnc', F.newStyle == 'sections')) then F.newStyle = 'sections' end
    imgui.SetNextItemWidth(info.Px(180))
    imgui.InputText('##arrnew', F.newName, 40)
    imgui.SameLine()
    if (imgui.Button('Make a combined tab##arrmk')) then
        local nm = (F.newName[1] or ''):gsub('^%s+', ''):gsub('%s+$', '')
        if (nm == '') then F.msg = 'Type a name for it first.'
        elseif (nm:find('##', 1, true) or nm:find(':', 1, true)) then F.msg = 'Leave out ## and : in the name.'
        elseif (NameTaken(nm)) then F.msg = 'There is already a tab called ' .. nm .. '.'
        else
            local gs = Groups()
            gs[#gs + 1] = { name = nm, tabs = {}, style = (F.newStyle == 'sections') and 'sections' or nil }
            F.newName[1] = ''
            F.msg = 'Made ' .. nm .. '. Now add tabs to it below.'
            Save()
        end
    end
    if (F.msg) then imgui.TextDisabled(F.msg) end
    local gs = Groups()
    if (#gs == 0) then imgui.TextDisabled('No combined tabs yet.') end
    local remove = nil
    for gi, g in ipairs(gs) do
        g.tabs = (type(g.tabs) == 'table') and g.tabs or {}
        imgui.PushID('arrg' .. gi)
        local kind = (g.style == 'sections') and 'sections' or 'subtabs'
        local head = g.name .. ((#g.tabs == 0) and '  (empty: not shown yet)' or ('  (' .. #g.tabs .. ' tabs as ' .. kind .. ')'))
        if (imgui.CollapsingHeader(head .. '###arrgh' .. gi)) then
            imgui.Indent(10)
            if (#g.tabs == 0) then imgui.TextDisabled('Add a tab to show it in the tab bar.') end
            imgui.Text('Show as:')
            imgui.SameLine()
            if (imgui.RadioButton('Subtabs##arrgs', g.style ~= 'sections')) then g.style = nil; Save() end
            imgui.SameLine()
            if (imgui.RadioButton('Sections on one page##arrgc', g.style == 'sections')) then g.style = 'sections'; Save() end
            C.Tip('Sections: every tab in it shows on one page under a header with its name\n(click a header to fold it). The order below is the order of the sections.')
            local to, from, out, moveTo = nil, nil, nil, nil
            for i, t in ipairs(g.tabs) do
                imgui.Text(i .. '. ' .. L(t))
                imgui.SameLine(info.Px(200))
                local m = C.MoveButtons(i, #g.tabs, 'g' .. i)
                if (m) then to, from = m, i end
                imgui.SameLine()
                if (imgui.SmallButton('Take out##go' .. i)) then out = i end
                C.Tip('Takes ' .. L(t) .. ' out of this combined tab (it goes back on the tab bar on its own).')
                if (#gs > 1) then
                    imgui.SameLine()
                    imgui.SetNextItemWidth(info.Px(130))
                    if (imgui.BeginCombo('##gmv' .. i, 'Move to...')) then
                        for _, p in ipairs(info.ABC(gs)) do local og = p[2]
                            if (og ~= g and not InGroup(og, t) and imgui.Selectable(og.name .. '##gmvt' .. og.name)) then moveTo = { i, og } end
                        end
                        imgui.EndCombo()
                    end
                end
            end
            if (to ~= nil and C.MoveTo(g.tabs, from, to)) then Save() end
            if (out) then
                local t = table.remove(g.tabs, out)
                local inOther = false
                for _, og in ipairs(gs) do if (InGroup(og, t)) then inOther = true end end
                if (not inOther) then info.settings.Set('hiddenTabs', t, true) end
                Save()
            end
            if (moveTo) then
                local t = table.remove(g.tabs, moveTo[1])
                AddToGroup(moveTo[2], t)
                Save()
            end
            imgui.SetNextItemWidth(info.Px(180))
            if (imgui.BeginCombo('##arradd', 'Add a tab...')) then
                for _, p in ipairs(info.ABC(AllTabs(), function(t) return L(t) end)) do local t = p[2]
                    if (not InGroup(g, t) and imgui.Selectable(L(t) .. '##arra' .. t)) then AddToGroup(g, t) end
                end
                imgui.EndCombo()
            end
            C.Tip('The tab stays on its own too; untick it in the Tabs list above if you only want it in here.')
            F.rename[gi] = F.rename[gi] or { g.name }
            imgui.SetNextItemWidth(info.Px(180))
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
            if (imgui.SmallButton('Delete##arrdel')) then imgui.OpenPopup('arrdelpop') end
            C.Tip('Deletes this combined tab. The tabs in it are not deleted.')
            if (imgui.BeginPopup('arrdelpop')) then
                imgui.Text('Delete the combined tab ' .. g.name .. '?')
                imgui.TextDisabled('The tabs in it stay (tick them in the Tabs list if they are hidden).')
                if (imgui.Button('Yes, delete##arrdy')) then remove = gi; imgui.CloseCurrentPopup() end
                imgui.SameLine()
                if (imgui.Button('No##arrdn')) then imgui.CloseCurrentPopup() end
                imgui.EndPopup()
            end
            imgui.Unindent(10)
        end
        imgui.PopID()
    end
    if (remove) then DeleteGroup(remove) end
end

local function DrawSectionOrder()
    imgui.Text('Order inside tabs')
    imgui.TextDisabled('(The order of the sections in a combined tab is set in that combined tab above.)')
    imgui.TextDisabled('Put the parts of a tab in the order you like. Combined or not, it works the same.')
    for li, l in ipairs(info.SECTIONS or {}) do
        imgui.PushID('arrs' .. li)
        local title = (l.id == l.tab) and (l.tab .. ' tab') or (l.id .. '  (on the ' .. l.tab .. ' tab)')
        if (imgui.TreeNode(title .. '###arrst' .. li)) then
            local order = info.SectionOrder(l.id)
            local names = {}
            for _, e in ipairs(l.list) do names[e[1]] = e[2] end
            local to, from = nil, nil
            for i, k in ipairs(order) do
                imgui.Text(i .. '. ' .. (names[k] or k))
                imgui.SameLine(info.Px(320))
                local m = C.MoveButtons(i, #order, 's' .. i)
                if (m) then to, from = m, i end
            end
            local ws = WS()
            if (to ~= nil and C.MoveTo(order, from, to)) then
                ws.sectionOrder = (type(ws.sectionOrder) == 'table') and ws.sectionOrder or {}
                ws.sectionOrder[l.id] = order
                Save()
            end
            if (type(ws.sectionOrder) == 'table' and ws.sectionOrder[l.id] ~= nil) then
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
    if (ws.layoutLock ~= nil) then ws.layoutLock = nil; info.SaveWindowSettings() end -- the lock was removed
    DrawTabs()
    imgui.Spacing()
    imgui.Separator()
    DrawGroups()
    imgui.Spacing()
    imgui.Separator()
    DrawSectionOrder()
    C.ResetButton('arrange', function()
        ws.tabGroups, ws.sectionOrder, ws.tabOrder, ws.hiddenTabs, ws.tabLabels, ws.startTab, ws.tabsPerRow = nil, nil, nil, nil, nil, nil, nil
        -- The built-in combined tabs (Items, Lists) come back too, as on a fresh install.
        ws.defaultGroups = nil
        if (info.DefaultGroups ~= nil) then pcall(info.DefaultGroups) end
        F.rename = {}
        Save()
    end, 'the tabs (all shown, default order, original names, opening tab, tabs per row), combined tabs and the order inside tabs')
end

M.settings = { { name = 'Arrange tabs', draw = DrawArrange } }
return M
end
