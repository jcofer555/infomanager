-- InfoManager: Guides tab. Crafting, fishing / clamming and equipment guides from the HorizonXI
-- wiki (guides_data.lua), readable in game. Items the guides name that you own (this character
-- live, or any saved character) are marked in green with how many you have.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local G = { data = nil, group = 1, page = 1, search = { '' }, ownedOnly = { false }, live = {}, liveAt = -99 }
local GOLD, GREEN = { 1.0, 0.85, 0.4, 1 }, { 0.45, 1.0, 0.45, 1 }

-- One scan of this character's bags: { [itemId] = count }, refreshed every 5 seconds.
local function Live()
    if (os.clock() - G.liveAt < 5) then return G.live end
    G.liveAt = os.clock()
    local t = {}
    pcall(function()
        local inv = C.Mem():GetInventory()
        for _, b in ipairs(C.BAGS) do
            for j = 1, inv:GetContainerCountMax(b.id) or 0 do
                local e = inv:GetContainerItem(b.id, j)
                if (e ~= nil and e.Id ~= 0 and e.Id ~= 65535) then
                    t[e.Id] = (t[e.Id] or 0) + ((e.Count ~= nil and e.Count > 0) and e.Count or 1)
                end
            end
        end
    end)
    G.live = t
    return t
end

-- "You 3, Alt 1" for an item name, or nil if nobody has it (or it isn't an item).
local ownCache = {}
local function Owned(name)
    local it = C.ItemByName(name)
    if (it == nil) then return nil end
    local c = ownCache[it.Id]
    if (c ~= nil and os.clock() - c.at < 5) then return c.text end
    local parts = {}
    local mine = Live()[it.Id] or 0
    if (mine > 0) then parts[#parts + 1] = 'you ' .. mine end
    local me = C.PlayerName()
    for n, t in pairs(C.OwnedAll()) do
        if (n ~= me and (t[it.Id] or 0) > 0) then parts[#parts + 1] = n .. ' ' .. t[it.Id] end
    end
    local text = (#parts > 0) and table.concat(parts, ', ') or nil
    ownCache[it.Id] = { at = os.clock(), text = text }
    return text
end

local function OwnedLine(l)
    for _, n in ipairs(l[3] or {}) do if (Owned(n)) then return true end end
    return false
end

local function DrawLine(l, i)
    local kind, text = l[1], l[2]
    if (kind == 'h') then
        imgui.Spacing()
        imgui.TextColored(GOLD, text)
        imgui.Separator()
    elseif (kind == 'h3') then
        imgui.TextColored({ 0.6, 0.9, 1.0, 1 }, text)
    elseif (kind == 'li') then
        imgui.Bullet()
        imgui.SameLine()
        imgui.PushTextWrapPos(0); imgui.Text(text); imgui.PopTextWrapPos()
    else
        imgui.PushTextWrapPos(0); imgui.Text(text); imgui.PopTextWrapPos()
    end
    -- Items on this line that you own.
    for _, n in ipairs(l[3] or {}) do
        local o = Owned(n)
        if (o) then
            imgui.Indent(20)
            imgui.TextColored(GREEN, 'Have ' .. n .. ': ' .. o)
            imgui.Unindent(20)
        end
    end
end

-- "Get the newest guides": tools\update_data.ps1 downloads guides_data.lua from GitHub (rebuilt
-- from the wiki every week); the result file tells us when it's done, then the guides reload.
local upd = { busy = false, msg = nil, at = 0 }
local function ResultPath()
    for _, d in ipairs({ (addon ~= nil and type(addon.path) == 'string') and addon.path or nil, AshitaCore:GetInstallPath() .. 'addons\\infomanager\\' }) do
        if (d ~= nil and ashita.fs.exists(d .. 'tools\\update_data.ps1')) then return d .. 'tools\\update_data.result' end
    end
    return nil
end
local function CheckUpdate()
    if (not upd.busy or os.clock() - upd.at < 1) then return end
    upd.at = os.clock()
    local p = ResultPath()
    local f = p and io.open(p, 'r')
    if (f == nil) then
        if (os.clock() - upd.started > 90) then upd.busy, upd.msg = false, 'No answer from the download. Try again later.' end
        return
    end
    local r = f:read('*l') or ''
    f:close()
    os.remove(p)
    upd.busy = false
    if (r:match('^ok')) then G.data = nil; G.group, G.page = 1, 1; upd.msg = 'Updated. Guides are ready; /addon reload infomanager loads the new quest, battle, weapon skill and monster data.'
    else upd.msg = 'Could not update: ' .. r:gsub('^error%s*', '') end
end
local function StartUpdate()
    local p = ResultPath()
    if (p) then os.remove(p) end
    local ok, err = C.StartHelper('update_data.ps1', 'update_data')
    if (ok) then upd.busy, upd.started, upd.msg = true, os.clock(), 'Downloading...' else upd.msg = err end
end

local function Draw()
    pcall(CheckUpdate)
    if (G.data == nil) then G.data = C.LoadData('guides_data.lua') or {} end
    if (C.WikiFrozen()) then
        imgui.TextDisabled('Wiki data updates are off (Settings > General).')
    else
        if (imgui.SmallButton(upd.busy and 'Downloading...##gdupd' or 'Get the newest wiki data##gdupd') and not upd.busy) then StartUpdate() end
        C.Tip('Downloads the newest guides, quest and mission walkthroughs, battles, weapon skills and aggressive monsters.\nThey are rebuilt from the HorizonXI wiki every week.')
    end
    if (upd.msg) then imgui.SameLine(); imgui.TextDisabled(upd.msg) end
    if (#G.data == 0) then imgui.Text('guides_data.lua was not found (it should be next to infomanager.lua).'); return end
    local grp = G.data[G.group] or G.data[1]
    imgui.Text('Kind:'); imgui.SameLine(info.Px(90))
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('##gdgroup', grp.group)) then
        for _, p in ipairs(info.ABC(G.data, function(g) return g.group end)) do local i, g = p[1], p[2]
            if (imgui.Selectable(g.group .. '##gdg' .. i, i == G.group)) then G.group, G.page = i, 1 end
        end
        imgui.EndCombo()
    end
    grp = G.data[G.group] or G.data[1]
    local page = grp.pages[G.page] or grp.pages[1]
    imgui.Text('Guide:'); imgui.SameLine(info.Px(90))
    imgui.SetNextItemWidth(info.Px(320))
    if (imgui.BeginCombo('##gdpage', page and page.title or '')) then
        for _, pp in ipairs(info.ABC(grp.pages)) do local i, p = pp[1], pp[2]
            if (imgui.Selectable(p.title .. '##gdp' .. i, i == G.page)) then G.page = i end
        end
        imgui.EndCombo()
    end
    imgui.Text('Search:'); imgui.SameLine(info.Px(90))
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##gdsearch', G.search, 64)
    imgui.SameLine()
    imgui.Checkbox('Only lines with items I have##gdown', G.ownedOnly)
    imgui.Separator()
    if (page == nil) then return end
    local q = G.search[1]:lower()
    if (info.BeginChild('##gdbody', { 0, -22 }, false)) then
        local heading = nil
        for i, l in ipairs(page.lines) do
            if (l[1] == 'h') then heading = l end
            local show = true
            if (q ~= '' and not l[2]:lower():find(q, 1, true)) then show = false end
            if (show and G.ownedOnly[1] and not OwnedLine(l)) then show = false end
            if (q == '' and not G.ownedOnly[1]) then show = true end
            if (show) then
                -- When filtering, show the section heading above the first match in it.
                if ((q ~= '' or G.ownedOnly[1]) and heading ~= nil and heading ~= l and not heading.shown) then
                    DrawLine(heading, i)
                end
                if (heading) then heading.shown = (q ~= '' or G.ownedOnly[1]) end
                DrawLine(l, i)
            end
        end
        for _, l in ipairs(page.lines) do l.shown = nil end
    end
    imgui.EndChild()
    imgui.TextDisabled('From the HorizonXI wiki (CC BY-SA 4.0): ' .. page.title)
end

M.tabs = { { name = 'Guides', draw = Draw } }
-- Settings > General > Wiki data: turn the wiki data updates off (keeps the files you have now).
local function DrawWikiSettings()
    local v = { not C.WikiFrozen() }
    if (imgui.Checkbox('Update wiki data##wkupd', v)) then
        info.windowSettings = info.windowSettings or {}
        if (v[1]) then
            info.windowSettings.wikiFrozen = nil
            C.UnfreezeWiki()
            upd.msg = nil
            G.wikiMsg = 'Updates are on. /addon reload infomanager loads the data in the addon folder.'
        else
            local n = C.FreezeWiki()
            info.windowSettings.wikiFrozen = true
            G.wikiMsg = 'Kept your ' .. n .. ' wiki data files as they are now.'
        end
        info.SaveWindowSettings()
    end
    -- The explanation sits behind a ? button (user's ask).
    imgui.SameLine()
    if (imgui.SmallButton('?##wkhelp')) then G.wikiHelp = not G.wikiHelp end
    if (G.wikiHelp) then
        imgui.TextDisabled('Guides, quest and mission walkthroughs, battles, weapon skills, aggressive monsters and synthesis recipes are')
        imgui.TextDisabled('rebuilt from the HorizonXI wiki every week; the Guides tab button downloads them.')
        imgui.TextDisabled('Off: the button is hidden, and the addon keeps using copies of the files you have now')
        imgui.TextDisabled('(saved in config\\addons\\infomanager\\data_frozen), even when the addon itself is updated.')
    end
    if (G.wikiMsg) then imgui.Text(G.wikiMsg) end
end
M.settings = { { name = 'Wiki data', draw = DrawWikiSettings } }

return M
end
