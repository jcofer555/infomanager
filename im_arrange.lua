--[[
    InfoManager: Settings > Arrange tabs.
    - Tabs: show / hide each tab (and combined tab) and set their order in the tab bar.
    - Combined tabs: a combined tab sits in the tab bar like any tab and holds copies of the tabs you
      put in it, in the order you choose (they show as a row of tabs inside it). A tab stays on its
      own too unless you untick it in the Tabs list.
    - Order inside tabs: the parts of a tab (for example Teleports and Outpost Warps on Warps) can be
      put in another order. Lists come from info.SECTIONS in infomanager.lua.
    Saved in window_settings.lua: hiddenTabs, tabOrder, tabGroups, sectionOrder.
]]--

local imgui = require('imgui')

return function(info, ctx)
local C = info.C
local M = {}

local F = { newName = { '' }, newStyle = 'subtabs', rename = {}, msg = nil }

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

local function NameTaken(name, except)
    local low = name:lower()
    if (low == 'settings') then return true end
    for _, n in ipairs(AllTabs()) do if (L(n):lower() == low) then return true end end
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
    g.name = new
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

local function DrawTabs(locked)
    imgui.Text('Tabs')
    imgui.TextDisabled('Untick a tab to take it off the tab bar (it still shows inside any combined tab it is in).')
    imgui.TextDisabled('Settings always stays last.')
    local order = info.settings.TopOrder()
    local to, from = nil, nil
    local work = info.settings.TAB_WORK or {}
    if (imgui.BeginTable('##arrtabs', 2, ImGuiTableFlags_RowBg)) then
        imgui.TableSetupColumn('Tab')
        imgui.TableSetupColumn('Order', ImGuiTableColumnFlags_WidthFixed, 210)
        for i, name in ipairs(order) do
            imgui.TableNextRow()
            imgui.TableNextColumn()
            local g = (name:sub(1, 6) == 'group:') and info.TabGroupByKey(name) or nil
            local shownNames = {}
            if (g ~= nil) then for _, t in ipairs(g.tabs) do shownNames[#shownNames + 1] = L(t) end end
            local label = (g ~= nil) and (g.name .. '  (holds: ' .. table.concat(shownNames, ', ') .. ')') or L(name)
            local v = { info.settings.Shown(name) }
            if (imgui.Checkbox(label .. '##arrshow' .. name, v)) then info.settings.Set('hiddenTabs', name, v[1]) end
            if (g == nil and work[name] and imgui.IsItemHovered()) then
                imgui.SetTooltip('Hiding this tab (and keeping it out of every combined tab) also stops ' .. work[name] .. '.')
            end
            imgui.TableNextColumn()
            if (locked) then
                imgui.TextDisabled('locked')
            else
                local t = C.MoveButtons(i, #order, 'tab' .. i)
                if (t) then to, from = t, i end
            end
        end
        imgui.EndTable()
    end
    if (to ~= nil and C.MoveTo(order, from, to)) then info.settings.SetTopOrder(order) end
    if (not locked and WS().tabOrder ~= nil and imgui.SmallButton('Default tab order##arrdef')) then
        WS().tabOrder = nil
        Save()
    end
end

local function DrawGroups(locked)
    imgui.Text('Combined tabs')
    imgui.TextDisabled('A combined tab holds other tabs, either as a row of tabs inside it (subtabs) or all on one page,')
    imgui.TextDisabled('one under another, each with its tab name as a header (sections). Either way you set the order.')
    if (not locked) then
        imgui.Text('Show the tabs in it as:')
        imgui.SameLine()
        if (imgui.RadioButton('Subtabs##arrns', F.newStyle == 'subtabs')) then F.newStyle = 'subtabs' end
        imgui.SameLine()
        if (imgui.RadioButton('Sections on one page##arrnc', F.newStyle == 'sections')) then F.newStyle = 'sections' end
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
                gs[#gs + 1] = { name = nm, tabs = {}, style = (F.newStyle == 'sections') and 'sections' or nil }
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
        local kind = (g.style == 'sections') and 'sections' or 'subtabs'
        local head = g.name .. ((#g.tabs == 0) and '  (empty: not shown yet)' or ('  (' .. #g.tabs .. ' tabs as ' .. kind .. ')'))
        if (imgui.CollapsingHeader(head .. '###arrgh' .. gi)) then
            imgui.Indent(10)
            if (#g.tabs == 0) then imgui.TextDisabled('Add a tab to show it in the tab bar.') end
            if (locked) then
                imgui.TextDisabled('Shown as ' .. kind .. '.')
            else
                imgui.Text('Show as:')
                imgui.SameLine()
                if (imgui.RadioButton('Subtabs##arrgs', g.style ~= 'sections')) then g.style = nil; Save() end
                imgui.SameLine()
                if (imgui.RadioButton('Sections on one page##arrgc', g.style == 'sections')) then g.style = 'sections'; Save() end
                C.Tip('Sections: every tab in it shows on one page under a header with its name\n(click a header to fold it). The order below is the order of the sections.')
            end
            local to, from, out, moveTo = nil, nil, nil, nil
            for i, t in ipairs(g.tabs) do
                imgui.Text(i .. '. ' .. L(t))
                if (not locked) then
                    imgui.SameLine(200)
                    local m = C.MoveButtons(i, #g.tabs, 'g' .. i)
                    if (m) then to, from = m, i end
                    imgui.SameLine()
                    if (imgui.SmallButton('Take out##go' .. i)) then out = i end
                    C.Tip('Takes ' .. L(t) .. ' out of this combined tab (it goes back on the tab bar on its own).')
                    if (#gs > 1) then
                        imgui.SameLine()
                        imgui.SetNextItemWidth(130)
                        if (imgui.BeginCombo('##gmv' .. i, 'Move to...')) then
                            for _, p in ipairs(info.ABC(gs)) do local og = p[2]
                                if (og ~= g and not InGroup(og, t) and imgui.Selectable(og.name .. '##gmvt' .. og.name)) then moveTo = { i, og } end
                            end
                            imgui.EndCombo()
                        end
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
            if (not locked) then
                imgui.SetNextItemWidth(180)
                if (imgui.BeginCombo('##arradd', 'Add a tab...')) then
                    for _, p in ipairs(info.ABC(AllTabs(), function(t) return L(t) end)) do local t = p[2]
                        if (not InGroup(g, t) and imgui.Selectable(L(t) .. '##arra' .. t)) then AddToGroup(g, t) end
                    end
                    imgui.EndCombo()
                end
                C.Tip('The tab stays on its own too; untick it in the Tabs list above if you only want it in here.')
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
            end
            imgui.Unindent(10)
        end
        imgui.PopID()
    end
    if (remove) then DeleteGroup(remove) end
end

local function DrawSectionOrder(locked)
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
                if (not locked) then
                    imgui.SameLine(320)
                    local m = C.MoveButtons(i, #order, 's' .. i)
                    if (m) then to, from = m, i end
                end
            end
            local ws = WS()
            if (to ~= nil and C.MoveTo(order, from, to)) then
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
    if (ws.layoutLock ~= nil) then ws.layoutLock = nil; info.SaveWindowSettings() end -- the lock was removed
    local locked = false
    DrawTabs(locked)
    imgui.Spacing()
    imgui.Separator()
    DrawGroups(locked)
    imgui.Spacing()
    imgui.Separator()
    DrawSectionOrder(locked)
    if (not locked) then
        C.ResetButton('arrange', function()
            ws.tabGroups, ws.sectionOrder, ws.tabOrder, ws.hiddenTabs = nil, nil, nil, nil
            F.rename = {}
            Save()
        end, 'the tabs (all shown, default order), combined tabs and the order inside tabs')
    end
end

M.settings = { { name = 'Arrange tabs', draw = DrawArrange } }
return M
end
