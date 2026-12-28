-- InfoManager: Synthesis tab. Pick recipes from the HorizonXI wiki (synth_data.lua, built by
-- tools/update_synth.py) with search filters and a dropdown; the ones you add are listed in their own
-- small window with what you have of each ingredient. Saved for all your characters in synth.lua.
-- The Recipe finder is a second window that comes up with the game's synthesis menu (im_synthmenu.lua) and
-- shows the recipes that use what you put in. It only shows things: you make the synth in the game's menu.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local S = C.Load('synth.lua') or {}
S.list = S.list or {} -- copies of the recipes added: { n, y, c, l, x, i, s, h, t, d, u } (see synth_data.lua)
S.win = S.win or {}
if (S.win.on == nil) then S.win.on = false end     -- turned on when the first recipe is added
if (S.win.ing == nil) then S.win.ing = true end    -- ingredient lines
if (S.win.info == nil) then S.win.info = true end  -- craft and level next to the name
if (S.win.have == nil) then S.win.have = false end -- only the recipes there are ingredients for
S.find = S.find or {} -- the Recipe finder: { auto, x, y, w, h }
if (S.find.auto == nil) then S.find.auto = true end
local function Save() C.Save('synth.lua', S) end

info.synthWin = {
    IsShown = function() return S.win.on == true and info.settings.Tab('Synthesis') end,
    Toggle = function() S.win.on = not S.win.on; Save() end,
}

local CRAFTS = { 'Alchemy', 'Bonecraft', 'Clothcraft', 'Cooking', 'Goldsmithing', 'Leathercraft', 'Smithing', 'Woodworking' }
local SKILL = { Woodworking = 1, Smithing = 2, Goldsmithing = 3, Clothcraft = 4, Leathercraft = 5, Bonecraft = 6, Alchemy = 7, Cooking = 8 }
-- Crystal item ids: the normal one and its high-quality one (Inferno Crystal...).
local CRYSTAL = { Fire = { 4096, 4238 }, Ice = { 4097, 4239 }, Wind = { 4098, 4240 }, Earth = { 4099, 4241 },
    Lightning = { 4100, 4242 }, Water = { 4101, 4243 }, Light = { 4102, 4244 }, Dark = { 4103, 4245 } }
local CRYSTALS = { 'Fire', 'Ice', 'Wind', 'Earth', 'Lightning', 'Water', 'Light', 'Dark' }
local CRYSTAL_COLOR = { Fire = { 1, 0.45, 0.4, 1 }, Ice = { 0.6, 0.9, 1, 1 }, Wind = { 0.5, 1, 0.5, 1 }, Earth = { 0.95, 0.8, 0.4, 1 },
    Lightning = { 0.85, 0.6, 1, 1 }, Water = { 0.45, 0.65, 1, 1 }, Light = { 1, 1, 0.9, 1 }, Dark = { 0.7, 0.6, 0.75, 1 } }

local keys = setmetatable({}, { __mode = 'k' }) -- kept apart from the recipes, so it isn't saved with them
local function Key(r)
    if (keys[r] == nil) then
        local t = {}
        for i, e in ipairs(r.i) do t[i] = e[1]:lower() .. '*' .. e[2] end
        table.sort(t)
        keys[r] = (r.n .. '|' .. r.c .. '|' .. r.x .. '|' .. table.concat(t, ',')):lower()
    end
    return keys[r]
end

-- ----- items -----
-- The wiki uses an item's full name; the game shortens long ones ("Chocobo Fltchgs."), so an item goes by
-- its name and by the long names in its log text ("bag of chocobo fletchings"), all in lower case.
local itemNames = {}
local function NamesOf(id)
    local t = itemNames[id]
    if (t ~= nil) then return t end
    t = {}
    pcall(function()
        local it = C.Res():GetItemById(id)
        if (it == nil) then return end
        for _, f in ipairs({ 'Name', 'LogNameSingular', 'LogNamePlural' }) do
            pcall(function()
                local s = it[f][1]
                if (type(s) ~= 'string' or s == '') then return end
                s = s:lower()
                t[s] = true
                local tail = (f ~= 'Name') and s:match('^%a+ of (.+)$') or nil
                if (tail ~= nil) then t[tail] = true end
            end)
        end
    end)
    itemNames[id] = t
    return t
end

-- What is in your bags, read at most once a second: inv = the inventory (a synth only uses that one),
-- all = every bag together, both by item id and by item name; rev goes up when something changed.
local bags = { at = -10, inv = {}, all = {}, rev = 0, sig = '' }
local function Bags()
    if (os.clock() - bags.at < 1) then return bags end
    local ci, ca = {}, {}
    pcall(function()
        local inv = C.Mem():GetInventory()
        for _, bag in ipairs(C.BAGS) do
            for j = 1, inv:GetContainerCountMax(bag.id) do
                local e = inv:GetContainerItem(bag.id, j)
                if (e ~= nil and e.Id ~= 0 and e.Id ~= 65535) then
                    local n = math.max(e.Count or 1, 1)
                    ca[e.Id] = (ca[e.Id] or 0) + n
                    if (bag.id == 0) then ci[e.Id] = (ci[e.Id] or 0) + n end
                end
            end
        end
    end)
    local sig = {}
    for id, n in pairs(ca) do sig[#sig + 1] = id .. ':' .. n .. ':' .. (ci[id] or 0) end
    table.sort(sig)
    sig = table.concat(sig, ',')
    bags.at = os.clock()
    if (sig == bags.sig) then return bags end
    local b = { at = bags.at, inv = {}, all = {}, rev = bags.rev + 1, sig = sig }
    for set, from in pairs({ [b.inv] = ci, [b.all] = ca }) do
        for id, n in pairs(from) do
            set[id] = n
            for name in pairs(NamesOf(id)) do set[name] = (set[name] or 0) + n end
        end
    end
    bags = b
    return b
end
local function CrystalCount(set, el)
    local c = CRYSTAL[el]
    return c and ((set[c[1]] or 0) + (set[c[2]] or 0)) or 0
end
-- How many synths of r the items in this set are enough for.
local function CanMake(r, set)
    local n = CrystalCount(set, r.x)
    for _, e in ipairs(r.i) do
        if (n <= 0) then return 0 end
        n = math.min(n, math.floor((set[e[1]:lower()] or 0) / math.max(e[2], 1)))
    end
    return n
end
-- Your level in a craft (nil = not known).
local function Skill(craft)
    local ok, v = pcall(function()
        local s = C.Mem():GetPlayer():GetCraftSkill(SKILL[craft])
        local ok2, n = pcall(function() return s:GetSkill() end)
        return ok2 and n or s.Skill
    end)
    return ok and tonumber(v) or nil
end
local function Level(l) return tonumber(tostring(l):match('%d+')) end

-- ----- text -----
local function CraftText(r)
    local t = r.c .. ' ' .. r.l
    for _, s in ipairs(r.s or {}) do t = t .. ', ' .. s[1] .. ' ' .. s[2] end
    return t
end
local function Title(r)
    return ((r.d) and (r.i[1][1] .. ' > ' .. r.n) or r.n) .. ((r.y > 1) and (' x' .. r.y) or '')
end
local function Need(e) return (e[2] > 1) and (e[1] .. ' x' .. e[2]) or e[1] end
local function Details(r)
    local t = { Title(r), CraftText(r) .. (r.d and '  (desynthesis)' or ''), r.x .. ' Crystal' }
    for _, e in ipairs(r.i) do t[#t + 1] = '  ' .. Need(e) end
    if (r.t) then t[#t + 1] = 'Needs: ' .. r.t end
    for i, h in ipairs(r.h or {}) do t[#t + 1] = 'HQ' .. i .. ': ' .. ((h[1] == '?') and 'unknown' or h[1]) .. ((h[2] > 1) and (' x' .. h[2]) or '') end
    if (r.u) then t[#t + 1] = (r.u == '?') and 'Not on HorizonXI yet (the wiki marks it as upcoming)' or ('Not on HorizonXI yet: coming in patch ' .. r.u) end
    return (table.concat(t, '\n'):gsub('%%', '%%%%'))
end
local function CountColor(inv, all, need)
    if (inv >= need) then return { 0.45, 1.0, 0.45, 1.0 } end
    if (all >= need) then return { 1.0, 0.75, 0.3, 1.0 } end
    return { 1.0, 0.45, 0.45, 1.0 }
end

-- ----- recipes -----
local data, dataErr = nil, nil
local function Data()
    if (data == nil and dataErr == nil) then
        data = C.LoadData('synth_data.lua')
        if (data == nil) then dataErr = 'synth_data.lua was not found next to infomanager.lua.'; return nil end
        for _, r in ipairs(data) do
            local t = { r.n }
            for _, e in ipairs(r.i) do t[#t + 1] = e[1] end
            r.find = table.concat(t, '\n'):lower()   -- result and ingredients
            r.made = r.n:lower()
            for _, h in ipairs(r.h or {}) do r.made = r.made .. '\n' .. h[1]:lower() end -- result and HQ results
            r.lv = Level(r.l)
        end
    end
    return data
end
local KINDS = { 'Synthesis', 'Desynthesis', 'Both' }
local WHERE = { 'Name or ingredient', 'Name', 'Ingredient' }
-- Two sets of filters: the tab's and the Recipe finder's.
local function NewFilters()
    return { q = { '' }, where = 1, craft = 1, crystal = 1, lo = { 0 }, hi = { 110 }, kind = 1, skill = { false }, have = { false },
        found = { sig = nil, list = {}, total = 0 } }
end
local F = NewFilters()
local CRAFT_LIST, CRYSTAL_LIST = { 'All crafts' }, { 'All crystals' }
for _, c in ipairs(CRAFTS) do CRAFT_LIST[#CRAFT_LIST + 1] = c end
for _, c in ipairs(CRYSTALS) do CRYSTAL_LIST[#CRYSTAL_LIST + 1] = c end

local MAX = 300 -- rows in the dropdown at once
-- Does r use everything in put (a list of { names = NamesOf(id), n = how many }), alone or with more?
local function Uses(r, put)
    for _, p in ipairs(put) do
        local ok = false
        for _, e in ipairs(r.i) do if (p.names[e[1]:lower()] and e[2] >= p.n) then ok = true; break end end
        if (not ok) then return false end
    end
    return true
end
-- Fl = filters; for the finder also with = { put = items in the menu, sig = text that changes with them, crystal = 'Fire' or nil }.
local function Search(Fl, with)
    local b = (with ~= nil or Fl.have[1]) and Bags() or nil
    local skills = {}
    if (Fl.skill[1]) then for i, c in ipairs(CRAFTS) do skills[i] = Skill(c) or 0 end end
    local crystal = Fl.crystal > 1 and CRYSTAL_LIST[Fl.crystal] or (with and with.crystal) or nil
    local sig = table.concat({ Fl.q[1], Fl.where, Fl.craft, crystal or '', Fl.lo[1], Fl.hi[1], Fl.kind, tostring(Fl.skill[1]), tostring(Fl.have[1]),
        b and b.rev or 0, table.concat(skills, ','), with and with.sig or '' }, '|')
    if (sig == Fl.found.sig) then return Fl.found end
    local mine = {}
    for i, c in ipairs(CRAFTS) do mine[c] = skills[i] end
    local q = Fl.q[1]:lower():gsub('^%s+', ''):gsub('%s+$', '')
    local craft = Fl.craft > 1 and CRAFT_LIST[Fl.craft] or nil
    local out, later, total = {}, {}, 0 -- recipes that make what you typed come first, then ones that use it
    local cap = with and math.huge or MAX
    for _, r in ipairs(Data()) do
        local ok = (craft == nil or r.c == craft) and (crystal == nil or r.x == crystal)
            and (Fl.kind == 3 or (r.d == true) == (Fl.kind == 2))
        -- Recipes with no known level only show while the level range is left open.
        if (ok and (Fl.lo[1] > 0 or Fl.hi[1] < 110)) then ok = r.lv ~= nil and r.lv >= Fl.lo[1] and r.lv <= Fl.hi[1] end
        if (ok and with ~= nil) then ok = Uses(r, with.put) end
        local inMade = true
        if (ok and q ~= '') then
            inMade = r.made:find(q, 1, true) ~= nil
            local inIng = false
            if (Fl.where ~= 2 and not (Fl.where == 1 and inMade)) then
                for _, e in ipairs(r.i) do if (e[1]:lower():find(q, 1, true)) then inIng = true; break end end
            end
            ok = (Fl.where == 1 and (inMade or inIng)) or (Fl.where == 2 and inMade) or (Fl.where == 3 and inIng)
        end
        if (ok and Fl.skill[1]) then
            ok = r.lv ~= nil and r.lv <= (mine[r.c] or 0)
            for _, s in ipairs(r.s or {}) do ok = ok and (Level(s[2]) or 999) <= (mine[s[1]] or 0) end
        end
        -- A synth only uses the inventory, so the finder counts that; the tab counts every bag.
        if (ok and Fl.have[1]) then ok = CanMake(r, with and b.inv or b.all) > 0 end
        if (ok) then
            total = total + 1
            local t = inMade and out or later
            if (#t < cap) then t[#t + 1] = r end
        end
    end
    if (with ~= nil) then
        -- What you can make now first, then by level.
        local can, at = {}, {}
        for _, t in ipairs({ out, later }) do for i, r in ipairs(t) do can[r] = CanMake(r, b.inv) > 0; at[r] = i end end
        local function Order(x, y)
            if (can[x] ~= can[y]) then return can[x] end
            if ((x.lv or 999) ~= (y.lv or 999)) then return (x.lv or 999) < (y.lv or 999) end
            return at[x] < at[y]
        end
        table.sort(out, Order); table.sort(later, Order)
    end
    local list = {}
    for _, t in ipairs({ out, later }) do for _, r in ipairs(t) do if (#list < (with and 100 or MAX)) then list[#list + 1] = r end end end
    Fl.found = { sig = sig, list = list, total = total }
    return Fl.found
end

local function InList(r)
    local k = Key(r)
    for i, e in ipairs(S.list) do if (Key(e) == k) then return i end end
    return nil
end
local function Add(r)
    if (InList(r)) then return end
    if (#S.list == 0) then S.win.on = true end
    local e = { n = r.n, y = r.y, c = r.c, l = r.l, x = r.x, i = {}, t = r.t, d = r.d, u = r.u }
    for i, v in ipairs(r.i) do e.i[i] = { v[1], v[2] } end
    if (r.s) then e.s = {}; for i, v in ipairs(r.s) do e.s[i] = { v[1], v[2] } end end
    if (r.h) then e.h = {}; for i, v in ipairs(r.h) do e.h[i] = { v[1], v[2] } end end
    S.list[#S.list + 1] = e
    Save()
end

-- ----- the tab -----
-- The filter boxes, for the tab ('syn') and the Recipe finder ('syf').
local function DrawFilters(Fl, id, haveTip)
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##' .. id .. 'q', Fl.q, 64)
    imgui.SameLine()
    Fl.where = C.Combo('Search in##' .. id .. 'where', Fl.where, WHERE, 150)
    Fl.craft = C.Combo('##' .. id .. 'craft', Fl.craft, CRAFT_LIST, 130)
    imgui.SameLine()
    Fl.crystal = C.Combo('##' .. id .. 'crystal', Fl.crystal, CRYSTAL_LIST, 120)
    imgui.SameLine()
    Fl.kind = C.Combo('Type##' .. id .. 'kind', Fl.kind, KINDS, 120)
    imgui.SetNextItemWidth(info.Px(150))
    if (imgui.SliderInt('to##' .. id .. 'lo', Fl.lo, 0, 110) and Fl.lo[1] > Fl.hi[1]) then Fl.hi[1] = Fl.lo[1] end
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(150))
    if (imgui.SliderInt('Level##' .. id .. 'hi', Fl.hi, 0, 110) and Fl.hi[1] < Fl.lo[1]) then Fl.lo[1] = Fl.hi[1] end
    imgui.Checkbox('Within my skill##' .. id .. 'skill', Fl.skill)
    C.Tip('Only recipes whose craft and subcraft levels you have reached.')
    imgui.SameLine()
    imgui.Checkbox('I have the ingredients##' .. id .. 'have', Fl.have)
    C.Tip(haveTip)
    imgui.SameLine()
    if (imgui.SmallButton('Clear filters##' .. id .. 'clr')) then
        Fl.q[1], Fl.where, Fl.craft, Fl.crystal, Fl.kind = '', 1, 1, 1, 1
        Fl.lo[1], Fl.hi[1], Fl.skill[1], Fl.have[1] = 0, 110, false, false
        return true
    end
end
local function DrawPicker()
    DrawFilters(F, 'syn', 'Only recipes you have the crystal and every ingredient for, counting all your bags.')
    local res = Search(F)
    imgui.SetNextItemWidth(info.Px(460))
    local label = (res.total == 0) and 'No recipe matches these filters' or string.format('Pick a recipe to add (%d found)', res.total)
    if (imgui.BeginCombo('##synpick', label, ImGuiComboFlags_HeightLarge or 8)) then
        for i, r in ipairs(res.list) do
            local have = InList(r) ~= nil
            -- The list stays open after a pick, so several can be added in a row.
            if (imgui.Selectable(string.format('%s   %s, %s%s##synr%d', Title(r), CraftText(r), r.x, r.u and '  (not out yet)' or '', i), have,
                ImGuiSelectableFlags_DontClosePopups or ImGuiSelectableFlags_NoAutoClosePopups or 1)) then
                if (have) then table.remove(S.list, InList(r)); Save() else Add(r) end
            end
            if (imgui.IsItemHovered()) then C.DataTip(Details(r) .. (have and '\n\nOn your list. Click to take it off.' or '\n\nClick to add it to your list.')) end
        end
        if (res.total > #res.list) then imgui.TextDisabled(string.format('%d more: narrow the search to see them.', res.total - #res.list)) end
        imgui.EndCombo()
    end
end
local COLS = { 'Recipe', 'Craft', 'Crystal', 'Ingredients', 'Can make', '' }
local function DrawList()
    if (#S.list == 0) then
        imgui.TextDisabled('No recipes on your list yet. Pick them from the dropdown above.')
        info.EmptyTable('##synlist', 'synlist', COLS)
        return
    end
    local b = Bags()
    local move, del = nil, nil
    if (imgui.BeginTable('##synlist', #COLS, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable or 1))) then
        for i, c in ipairs(COLS) do imgui.TableSetupColumn(c ~= '' and c or '##synbtn', 0, (i == 4) and 2.2 or ((i == 1) and 1.5 or 1)) end
        local rows = {}
        for i, r in ipairs(S.list) do rows[i] = { i = i, r = r, can = CanMake(r, b.inv), all = CanMake(r, b.all) } end
        info.SortRows(rows, info.SortHeader('synlist', COLS), { function(x) return Title(x.r) end, function(x) return x.r.c .. string.format('%04d', Level(x.r.l) or 0) end,
            function(x) return x.r.x end, function(x) return x.r.i[1][1] end, function(x) return x.can end })
        for _, x in ipairs(rows) do
            local r, i = x.r, x.i
            imgui.TableNextRow()
            imgui.TableNextColumn()
            imgui.Text(Title(r))
            if (imgui.IsItemHovered()) then C.DataTip(Details(r)) end
            imgui.TableNextColumn(); imgui.TextWrapped(CraftText(r))
            imgui.TableNextColumn(); imgui.TextColored(CRYSTAL_COLOR[r.x] or { 1, 1, 1, 1 }, r.x)
            imgui.TableNextColumn()
            local t = {}
            for k, e in ipairs(r.i) do t[k] = Need(e) end
            imgui.TextWrapped(table.concat(t, ', '))
            imgui.TableNextColumn()
            if (x.can > 0) then C.Green(tostring(x.can)) else imgui.TextDisabled('0') end
            if (x.all > x.can) then imgui.SameLine(); C.Orange('(' .. x.all .. ')') end
            if (imgui.IsItemHovered()) then C.DataTip('With what is in your inventory' .. ((x.all > x.can) and ' (and counting your other bags)' or '') .. '.') end
            imgui.TableNextColumn()
            if (imgui.SmallButton('...##synm' .. i)) then imgui.OpenPopup('synmenu' .. i) end
            if (imgui.BeginPopup('synmenu' .. i)) then
                if (i > 1 and imgui.Selectable('Move to top##syn' .. i)) then move = { i, 1 } end
                if (i > 1 and imgui.Selectable('Move up##syn' .. i)) then move = { i, i - 1 } end
                if (i < #S.list and imgui.Selectable('Move down##syn' .. i)) then move = { i, i + 1 } end
                if (i < #S.list and imgui.Selectable('Move to bottom##syn' .. i)) then move = { i, #S.list } end
                if (imgui.Selectable('Remove##syn' .. i)) then del = i end
                imgui.EndPopup()
            end
        end
        imgui.EndTable()
    end
    if (move ~= nil and C.MoveTo(S.list, move[1], move[2])) then info.sorts['synlist'] = nil; Save() end
    if (del ~= nil) then table.remove(S.list, del); Save() end
end
local function Check(label, field, tip)
    local v = { S.win[field] == true }
    if (imgui.Checkbox(label .. '##synw' .. field, v)) then S.win[field] = v[1]; Save() end
    if (tip) then C.Tip(tip) end
end
local function Draw()
    if (Data() == nil) then imgui.TextColored({ 1, 0.4, 0.4, 1 }, dataErr); return end
    DrawPicker()
    if (imgui.Button((info.synthFind.IsShown() and 'Close the Recipe finder' or 'Open the Recipe finder') .. '###synfindbtn')) then info.synthFind.Toggle() end
    C.Tip('A window that shows the recipes for the items you pick, or the ones you put in the game\'s synthesis menu.')
    imgui.SameLine()
    local auto = { S.find.auto == true }
    if (imgui.Checkbox('Open it with the game\'s synthesis menu##synauto', auto)) then S.find.auto = auto[1]; Save() end
    imgui.Separator()
    DrawList()
    imgui.Spacing()
    if (imgui.CollapsingHeader('Synthesis window##synopts', ImGuiTreeNodeFlags_DefaultOpen or 32)) then
        Check('Show the Synthesis window', 'on', 'Your recipes in a small window of their own. It only shows while there is a recipe to list. Shift + drag it anywhere.')
        Check('Ingredients', 'ing', 'A line for the crystal and each ingredient: how many are in your inventory / how many one synth takes.')
        imgui.SameLine()
        Check('Craft and level', 'info')
        imgui.SameLine()
        Check('Only what I can make now', 'have', 'Hides recipes you don\'t have the ingredients for in your inventory.')
        C.TextSlider('synth', 'Text size')
    end
    if (imgui.CollapsingHeader('Recipe finder##synfopts')) then
        C.TextSlider('synfind', 'Text size##f')
        if (imgui.SmallButton('Put it back in its place##synfpos')) then S.find.x, S.find.y, S.find.w, S.find.h = nil, nil, nil, nil; info.synthFind.first = true; Save() end
        imgui.SameLine()
        if (imgui.SmallButton('Learn the synthesis menu again##synflearn')) then info.synthMenu.Forget() end
        C.Tip('If the finder shows the wrong items for what you put in: click this, then make any synth with 2 or more items.')
    end
    imgui.TextDisabled('Recipes: HorizonXI wiki, CC BY-SA 4.0.')
end

-- ----- the window -----
local first, moving, dirty = true, false, false
if (info.RegisterPos ~= nil) then
    info.RegisterPos('synth', function() return { S.win.x or false, S.win.y or false } end, function(t)
        if (not tonumber(t[1]) or not tonumber(t[2])) then return end
        S.win.x, S.win.y = t[1], t[2]
        first = true
        Save()
    end)
end
local function IngLine(name, have, all, need)
    imgui.TextColored(CountColor(have, all, need), string.format('%d/%d', have, need))
    imgui.SameLine()
    imgui.Text(name)
    if (all > have) then imgui.SameLine(); imgui.TextDisabled(string.format('(+%d in other bags)', all - have)) end
end
local function DrawWindow()
    if (not info.synthWin.IsShown() or not C.InGame()) then return end
    local b
    local rows, names = {}, {}
    local okR, errR = pcall(function()
        if (#S.list == 0) then return end
        b = Bags()
        for i, r in ipairs(S.list) do
            local can = CanMake(r, b.inv)
            if (can > 0 or not S.win.have) then
                rows[#rows + 1] = { i = i, r = r, can = can }
                names[#names + 1] = Title(r) .. '  x' .. can
            end
        end
    end)
    if (not okR) then info.modErrors['im_synth.lua:window'] = tostring(errR); return end
    if (#rows == 0) then moving = false; return end -- nothing to list: no window
    -- Shift + drag to move it (like the other windows); a drag started with Shift keeps going.
    local okS, shift = pcall(function() return imgui.GetIO().KeyShift end)
    moving = (okS and shift == true) or (moving and imgui.IsMouseDown(0))
    if (first or not moving) then imgui.SetNextWindowPos({ S.win.x or 340, S.win.y or 220 }, ImGuiCond_Always) end
    first = false
    local th = info.theme.Push()
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoResize, ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoFocusOnAppearing)
    if (not moving) then flags = bit.bor(flags, ImGuiWindowFlags_NoMove or 4) end
    flags = bit.bor(flags, C.Layer('synth'))
    pcall(info.snap.Before, 'infomanager:synth')
    C.TextBegin('synth')
    if (imgui.Begin('Synthesis##imsynthwin', { true }, flags)) then
        pcall(info.snap.After, 'infomanager:synth')
        -- An error in a row must not skip End and the pops below.
        local ok, err = pcall(function()
            for k, x in ipairs(rows) do
                local r = x.r
                if (k > 1 and S.win.ing) then imgui.Separator() end
                local txt = names[k]
                if (x.can > 0) then C.Green(txt) else imgui.Text(txt) end
                if (imgui.IsItemHovered()) then C.DataTip(Details(r)) end
                if (S.win.info) then imgui.TextDisabled(CraftText(r)) end
                if (S.win.ing) then
                    imgui.Indent(10)
                    IngLine(r.x .. ' Crystal', CrystalCount(b.inv, r.x), CrystalCount(b.all, r.x), 1)
                    for _, e in ipairs(r.i) do
                        local n = e[1]:lower()
                        IngLine(e[1], b.inv[n] or 0, b.all[n] or 0, e[2])
                    end
                    imgui.Unindent(10)
                end
            end
        end)
        if (not ok) then info.modErrors['im_synth.lua:window'] = tostring(err) end
        if (moving) then
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            if (okP) then
                if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
                if (wx ~= nil and (math.abs(wx - (S.win.x or 0)) > 0.5 or math.abs(wy - (S.win.y or 0)) > 0.5)) then
                    S.win.x, S.win.y = wx, wy
                    dirty = true
                end
            end
        end
        if (dirty and not imgui.IsMouseDown(0)) then dirty = false; Save() end
    end
    imgui.End()
    C.TextEnd()
    info.theme.Pop(th)
end

-- ----- the Recipe finder -----
-- Comes up when the game's synthesis menu opens and goes when it closes; opened by hand it stays until you
-- close it. Items count from two places: what you put in the game's menu, and what you add here.
local G = NewFilters()
local W = { open = false, byHand = false, seen = false, goneAt = nil, hand = {}, noCrystal = nil, drag = false }
info.synthFind = {
    first = true,
    IsShown = function() return W.open and info.settings.Tab('Synthesis') end,
    Toggle = function() W.open = not W.open; W.byHand = W.open end,
}
if (info.RegisterPos ~= nil) then
    info.RegisterPos('synfind', function() return { S.find.x or false, S.find.y or false } end, function(t)
        S.find.x, S.find.y = tonumber(t[1]) and t[1] or nil, tonumber(t[2]) and t[2] or nil
        info.synthFind.first = true
        Save()
    end)
end
local EL = {}
for el, c in pairs(CRYSTAL) do EL[c[1]], EL[c[2]] = el, el end
local usedIn = nil -- every ingredient name of every recipe
local function IsIngredient(id)
    if (usedIn == nil) then
        usedIn = {}
        for _, r in ipairs(Data()) do for _, e in ipairs(r.i) do usedIn[e[1]:lower()] = e[1] end end
    end
    for n in pairs(NamesOf(id)) do if (usedIn[n]) then return usedIn[n] end end
    return nil
end
local function FollowMenu()
    local up = info.synthMenu ~= nil and info.synthMenu.IsOpen()
    if (up) then
        W.goneAt = nil
        if (not W.seen) then
            W.seen, W.noCrystal = true, nil
            if (S.find.auto and not W.open) then W.open, W.byHand = true, false end
        end
    elseif (W.seen) then
        -- The menu also goes away while the synth is being made; wait a moment before closing.
        W.goneAt = W.goneAt or os.clock()
        if (os.clock() - W.goneAt > 1.5) then
            W.seen, W.goneAt = false, nil
            if (not W.byHand) then W.open, W.hand = false, {} end
        end
    end
    return up
end
-- Everything the recipes must use: { put = {...}, list = { { name, n, hand } }, sig, crystal }.
local function PutIn(up)
    local n, order, hand = {}, {}, {}
    for _, id in ipairs(up and info.synthMenu.Items() or {}) do
        if (n[id] == nil) then n[id] = 0; order[#order + 1] = id end
        n[id] = n[id] + 1
    end
    for id, c in pairs(W.hand) do
        hand[#hand + 1] = id
        if (n[id] == nil) then n[id] = 0 end
        n[id] = math.max(n[id], c)
    end
    table.sort(hand)
    for _, id in ipairs(hand) do
        local dup = false
        for _, o in ipairs(order) do dup = dup or o == id end
        if (not dup) then order[#order + 1] = id end
    end
    local t = { put = {}, list = {}, sig = '', crystal = nil }
    for i, id in ipairs(order) do
        t.put[i] = { names = NamesOf(id), n = n[id] }
        t.list[i] = { id = id, name = IsIngredient(id) or next(NamesOf(id)) or ('Item ' .. id), n = n[id], hand = W.hand[id] ~= nil }
        t.sig = t.sig .. id .. '*' .. n[id] .. ','
    end
    local cr = up and info.synthMenu.Crystal() or nil
    if (cr ~= nil and cr ~= W.noCrystal) then t.crystal = EL[cr]; t.crystalId = cr end
    return t
end
local function DrawPut(up, with, b)
    if (up and not info.synthMenu.Learned()) then
        if (info.synthMenu.Tried() >= 3) then
            imgui.TextDisabled('The items in the game\'s menu can\'t be read. Add them here instead.')
        else
            imgui.TextDisabled('To follow what you put in, this needs to see one synth of 2 or more items first. Until then, add them here.')
        end
    end
    imgui.Text('Items:')
    if (#with.list == 0) then imgui.SameLine(); imgui.TextDisabled('none') end
    for k, e in ipairs(with.list) do
        if (k % 4 ~= 1 or k == 1) then imgui.SameLine() end
        local txt = e.name .. ((e.n > 1) and (' x' .. e.n) or '')
        if (e.hand) then
            if (imgui.SmallButton(txt .. '  x##syfrm' .. e.id)) then W.hand[e.id] = nil end
            if (imgui.IsItemHovered()) then C.DataTip('Added here. Click to take it off.') end
        else C.Green(txt) end
    end
    if (with.crystal ~= nil and G.crystal == 1) then
        imgui.TextColored(CRYSTAL_COLOR[with.crystal], with.crystal .. ' Crystal')
        imgui.SameLine()
        if (imgui.SmallButton('Any crystal##syfcr')) then W.noCrystal = with.crystalId end
    end
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('##syfadd', 'Add an item you have', ImGuiComboFlags_HeightLarge or 8)) then
        local rows = {}
        for id in pairs(b.inv) do
            if (type(id) == 'number') then
                local name = IsIngredient(id)
                if (name ~= nil) then rows[#rows + 1] = { id, name } end
            end
        end
        table.sort(rows, function(x, y) if (x[2] ~= y[2]) then return x[2] < y[2] end return x[1] < y[1] end)
        for _, r in ipairs(rows) do
            local c = W.hand[r[1]] or 0
            -- Another click asks for one more of it.
            if (imgui.Selectable(string.format('%s (%d)%s##syfa%d', r[2], b.inv[r[1]], c > 0 and ('   x' .. c) or '', r[1]), c > 0,
                ImGuiSelectableFlags_DontClosePopups or ImGuiSelectableFlags_NoAutoClosePopups or 1)) then
                W.hand[r[1]] = math.min(c + 1, 8)
            end
        end
        if (#rows == 0) then imgui.TextDisabled('Nothing in your inventory is used in a recipe.') end
        imgui.EndCombo()
    end
end
local function DrawFound(with, b)
    local res = Search(G, with)
    imgui.TextDisabled((res.total == 0) and 'No recipe matches.' or string.format('%d recipe%s%s', res.total, res.total == 1 and '' or 's',
        res.total > #res.list and string.format(' (the first %d shown)', #res.list) or ''))
    info.BeginChild('##syflist', { 0, 0 }, true)
    local ok, err = pcall(function()
        for i, r in ipairs(res.list) do
            if (i > 1) then imgui.Separator() end
            local have = InList(r)
            if (imgui.SmallButton((have and '-' or '+') .. '##syfr' .. i)) then
                if (have) then table.remove(S.list, have); Save() else Add(r) end
            end
            if (imgui.IsItemHovered()) then C.DataTip(have and 'Take it off your Synthesis window.' or 'Add it to your Synthesis window.') end
            imgui.SameLine()
            local can = CanMake(r, b.inv)
            local txt = Title(r) .. (can > 0 and ('  (can make ' .. can .. ')') or '') .. (r.u and '  (not out yet)' or '')
            if (can > 0) then C.Green(txt) else imgui.Text(txt) end
            if (imgui.IsItemHovered()) then C.DataTip(Details(r)) end
            imgui.TextDisabled(CraftText(r))
            imgui.Indent(10)
            IngLine(r.x .. ' Crystal', CrystalCount(b.inv, r.x), CrystalCount(b.all, r.x), 1)
            for _, e in ipairs(r.i) do
                local n = e[1]:lower()
                IngLine(e[1], b.inv[n] or 0, b.all[n] or 0, e[2])
            end
            imgui.Unindent(10)
        end
    end)
    imgui.EndChild()
    if (not ok) then error(err, 0) end
end
local function DrawFinder()
    if (not info.settings.Tab('Synthesis') or not C.InGame()) then return end
    local up = FollowMenu()
    if (not W.open or Data() == nil) then return end
    local okD, dw, dh = pcall(function() local d = imgui.GetIO().DisplaySize; return d.x or d[1], d.y or d[2] end)
    if (not okD or type(dw) ~= 'number') then dw, dh = 1920, 1080 end
    if (info.synthFind.first) then
        local w, h = S.find.w or 470, S.find.h or math.min(620, dh - 80)
        imgui.SetNextWindowPos({ S.find.x or math.min(dw * 0.5 + 170, math.max(dw - w - 10, 0)), S.find.y or math.max((dh - h) * 0.5, 0) }, ImGuiCond_Always)
        imgui.SetNextWindowSize({ w, h }, ImGuiCond_Always)
        info.synthFind.first = false
    end
    local th = info.theme.Push()
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoFocusOnAppearing)
    flags = bit.bor(flags, C.Layer('synfind'))
    pcall(info.snap.Before, 'infomanager:synfind')
    C.TextBegin('synfind')
    if (imgui.Begin('Recipe finder##imsynfind', { true }, flags)) then
        pcall(info.snap.After, 'infomanager:synfind')
        local ok, err = pcall(function()
            imgui.Text('Recipe finder')
            imgui.SameLine()
            if (imgui.SmallButton('x##syfclose')) then W.open, W.byHand, W.hand = false, false, {} end
            local b = Bags()
            if (DrawFilters(G, 'syf', 'Only recipes you have the crystal and every ingredient for in your inventory.')) then W.hand = {} end
            imgui.Separator()
            DrawPut(up, PutIn(up), b)
            DrawFound(PutIn(up), b)
        end)
        if (not ok) then info.modErrors['im_synth.lua:finder'] = tostring(err) end
        -- Remember where it was dragged to and its size, once the mouse is let go.
        if (imgui.IsMouseDown(0)) then W.drag = true
        elseif (W.drag) then
            W.drag = false
            local function Two(f)
                local okP, a, c = pcall(f)
                if (not okP) then return nil end
                if (type(a) == 'table') then a, c = a.x or a[1], a.y or a[2] end
                return tonumber(a) and math.floor(a), tonumber(c) and math.floor(c)
            end
            local x, y = Two(imgui.GetWindowPos)
            local w, h = Two(imgui.GetWindowSize)
            if (x and y and w and h and w > 60 and h > 60 and (x ~= S.find.x or y ~= S.find.y or w ~= S.find.w or h ~= S.find.h)) then
                S.find.x, S.find.y, S.find.w, S.find.h = x, y, w, h
                Save()
            end
        end
    end
    imgui.End()
    C.TextEnd()
    info.theme.Pop(th)
end

function M.present()
    local ok, err = pcall(DrawWindow)
    if (not ok) then info.modErrors['im_synth.lua:present'] = tostring(err) end
    ok, err = pcall(DrawFinder)
    if (not ok) then info.modErrors['im_synth.lua:findpresent'] = tostring(err) end
end
M.unload = function() if (dirty) then Save() end end

M.tabs = { { name = 'Synthesis', draw = Draw } }
return M
end
