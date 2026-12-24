-- InfoManager: Synthesis tab. Pick recipes from the HorizonXI wiki (synth_data.lua, built by
-- tools/update_synth.py) with search filters and a dropdown; the ones you add are listed in their own
-- small window with what you have of each ingredient. Saved for all your characters in synth.lua.
-- The window's Synth button sends the game's own /lastsynth once per click, and only when your last synth
-- was that same recipe. Nothing here builds a synth itself, repeats, queues or runs on a timer
-- (HorizonXI rule VII: actions must come from the player).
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
-- The wiki uses an item's full name; the game shortens long ones ("Chocobo Fltchgs."), so names it doesn't
-- know are looked up by the long name in the item's log text. That index is made once, when first needed.
local logIndex = nil
local function LogIndex()
    if (logIndex ~= nil) then return logIndex end
    logIndex = {}
    pcall(function()
        local rm = C.Res()
        for id = 1, 29695 do
            local it = rm:GetItemById(id)
            if (it ~= nil) then
                for _, f in ipairs({ 'LogNameSingular', 'LogNamePlural' }) do
                    pcall(function()
                        local s = it[f][1]
                        if (type(s) ~= 'string' or s == '') then return end
                        s = s:lower()
                        logIndex[s] = logIndex[s] or id
                        local tail = s:match('^%a+ of (.+)$') -- "bag of chocobo fletchings"
                        if (tail ~= nil) then logIndex[tail] = logIndex[tail] or id end
                    end)
                end
            end
        end
    end)
    return logIndex
end
local ids = {}
local function ItemId(name)
    local id = ids[name]
    if (id == nil) then
        local el = name:match('^(%a+) Crystal$')
        if (el ~= nil and CRYSTAL[el] ~= nil) then id = CRYSTAL[el][1]
        else
            local it = C.ItemByName(name)
            id = (it ~= nil and it.Id) or LogIndex()[name:lower()] or false
        end
        ids[name] = id
    end
    return id or nil
end

-- What is in your bags, read at most once a second: inv = the inventory (a synth only uses that one),
-- all = every bag together.
local bags = { at = -10, inv = {}, all = {} }
local function Bags()
    if (os.clock() - bags.at < 1) then return bags end
    local b = { at = os.clock(), inv = {}, all = {} }
    pcall(function()
        local inv = C.Mem():GetInventory()
        for _, bag in ipairs(C.BAGS) do
            for j = 1, inv:GetContainerCountMax(bag.id) do
                local e = inv:GetContainerItem(bag.id, j)
                if (e ~= nil and e.Id ~= 0 and e.Id ~= 65535) then
                    local n = math.max(e.Count or 1, 1)
                    b.all[e.Id] = (b.all[e.Id] or 0) + n
                    if (bag.id == 0) then b.inv[e.Id] = (b.inv[e.Id] or 0) + n end
                end
            end
        end
    end)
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
        local id = ItemId(e[1])
        n = math.min(n, math.floor(((id and set[id]) or 0) / math.max(e[2], 1)))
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

-- ----- your last synth, and the Synth button -----
-- The game sends 0x096 when you start a synth; it is only read here, to know which recipe /lastsynth repeats.
local last = nil          -- { crystal = item id, items = { [id] = count }, n = how many }
local pressedAt = -10
function M.packet_out(e)
    if (e.id ~= 0x096 or e.blocked) then return end
    last = nil
    local d = e.data
    local n = (d ~= nil) and d:byte(0x09 + 1) or nil
    if (n == nil or n < 1 or n > 8 or #d < 0x0A + n * 2) then return end
    local l = { crystal = C.U16(d, 0x06), items = {}, n = n }
    for i = 0, n - 1 do
        local id = C.U16(d, 0x0A + i * 2)
        l.items[id] = (l.items[id] or 0) + 1
    end
    last = l
end
local lastMe = nil
function M.packet_in(e)
    if (e.id ~= 0x00A) then return end -- another character logged in: their last synth isn't known
    local me = C.ZoneInId(e.data)
    if (me ~= lastMe) then last = nil; lastMe = me end
end
local function IsLast(r)
    local c = CRYSTAL[r.x]
    if (last == nil or c == nil or (last.crystal ~= c[1] and last.crystal ~= c[2])) then return false end
    local n = 0
    for _, e in ipairs(r.i) do
        local id = ItemId(e[1])
        if (id == nil or last.items[id] ~= e[2]) then return false end
        n = n + e[2]
    end
    return n == last.n
end
-- 0 = standing still doing nothing; 44 = synthesizing.
local function MyStatus()
    local ok, v = pcall(function() return C.Mem():GetEntity():GetStatus(C.Mem():GetParty():GetMemberTargetIndex(0)) end)
    return ok and tonumber(v) or nil
end
-- Why the button can't be used right now, or nil when it can.
local function WhyNot(r)
    if (not IsLast(r)) then return 'Make this once yourself from the crystal first.\nAfter that this button repeats it, one synth for each click.' end
    local st = MyStatus()
    if (st == 44 or os.clock() - pressedAt < 3) then return 'Synthesizing...' end
    if (st ~= 0) then return 'You can\'t synthesize right now.' end
    if (CanMake(r, Bags().inv) < 1) then return 'Not enough ingredients in your inventory.' end
    return nil
end
local function SynthButton(r, id)
    local why = WhyNot(r)
    if (why ~= nil) then
        imgui.TextDisabled('Synth')
        if (imgui.IsItemHovered()) then C.DataTip(why) end
    else
        if (imgui.SmallButton('Synth##syn' .. id)) then
            pressedAt = os.clock()
            C.Queue('/lastsynth')
        end
        if (imgui.IsItemHovered()) then C.DataTip('Makes it once more (the game\'s /lastsynth).') end
    end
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
local F = { q = { '' }, where = 1, craft = 1, crystal = 1, lo = { 0 }, hi = { 110 }, kind = 1, skill = { false }, have = { false } }
local CRAFT_LIST, CRYSTAL_LIST = { 'All crafts' }, { 'All crystals' }
for _, c in ipairs(CRAFTS) do CRAFT_LIST[#CRAFT_LIST + 1] = c end
for _, c in ipairs(CRYSTALS) do CRYSTAL_LIST[#CRYSTAL_LIST + 1] = c end

local MAX = 300 -- rows in the dropdown at once
local found = { sig = nil, list = {}, total = 0 }
local function Search()
    local bagStamp = F.have[1] and Bags().at or 0
    local skills = {}
    if (F.skill[1]) then for i, c in ipairs(CRAFTS) do skills[i] = Skill(c) or 0 end end
    local sig = table.concat({ F.q[1], F.where, F.craft, F.crystal, F.lo[1], F.hi[1], F.kind, tostring(F.skill[1]), tostring(F.have[1]),
        bagStamp, table.concat(skills, ',') }, '|')
    if (sig == found.sig) then return found end
    local mine = {}
    for i, c in ipairs(CRAFTS) do mine[c] = skills[i] end
    local q = F.q[1]:lower():gsub('^%s+', ''):gsub('%s+$', '')
    local craft = F.craft > 1 and CRAFT_LIST[F.craft] or nil
    local crystal = F.crystal > 1 and CRYSTAL_LIST[F.crystal] or nil
    local out, later, total = {}, {}, 0 -- recipes that make what you typed come first, then ones that use it
    for _, r in ipairs(Data()) do
        local ok = (craft == nil or r.c == craft) and (crystal == nil or r.x == crystal)
            and (F.kind == 3 or (r.d == true) == (F.kind == 2))
        -- Recipes with no known level only show while the level range is left open.
        if (ok and (F.lo[1] > 0 or F.hi[1] < 110)) then ok = r.lv ~= nil and r.lv >= F.lo[1] and r.lv <= F.hi[1] end
        local inMade = true
        if (ok and q ~= '') then
            inMade = r.made:find(q, 1, true) ~= nil
            local inIng = false
            if (F.where ~= 2 and not (F.where == 1 and inMade)) then
                for _, e in ipairs(r.i) do if (e[1]:lower():find(q, 1, true)) then inIng = true; break end end
            end
            ok = (F.where == 1 and (inMade or inIng)) or (F.where == 2 and inMade) or (F.where == 3 and inIng)
        end
        if (ok and F.skill[1]) then
            ok = r.lv ~= nil and r.lv <= (mine[r.c] or 0)
            for _, s in ipairs(r.s or {}) do ok = ok and (Level(s[2]) or 999) <= (mine[s[1]] or 0) end
        end
        if (ok and F.have[1]) then ok = CanMake(r, Bags().all) > 0 end
        if (ok) then
            total = total + 1
            local t = inMade and out or later
            if (#t < MAX) then t[#t + 1] = r end
        end
    end
    for _, r in ipairs(later) do if (#out < MAX) then out[#out + 1] = r end end
    found = { sig = sig, list = out, total = total }
    return found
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
local function DrawPicker()
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##synq', F.q, 64)
    imgui.SameLine()
    F.where = C.Combo('Search in##synwhere', F.where, WHERE, 150)
    F.craft = C.Combo('##syncraft', F.craft, CRAFT_LIST, 130)
    imgui.SameLine()
    F.crystal = C.Combo('##syncrystal', F.crystal, CRYSTAL_LIST, 120)
    imgui.SameLine()
    F.kind = C.Combo('Type##synkind', F.kind, KINDS, 120)
    imgui.SetNextItemWidth(info.Px(150))
    if (imgui.SliderInt('to##synlo', F.lo, 0, 110) and F.lo[1] > F.hi[1]) then F.hi[1] = F.lo[1] end
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(150))
    if (imgui.SliderInt('Level##synhi', F.hi, 0, 110) and F.hi[1] < F.lo[1]) then F.lo[1] = F.hi[1] end
    imgui.Checkbox('Within my skill##synskill', F.skill)
    C.Tip('Only recipes whose craft and subcraft levels you have reached.')
    imgui.SameLine()
    imgui.Checkbox('I have the ingredients##synhave', F.have)
    C.Tip('Only recipes you have the crystal and every ingredient for, counting all your bags.')
    imgui.SameLine()
    if (imgui.SmallButton('Clear filters##synclr')) then
        F.q[1], F.where, F.craft, F.crystal, F.kind = '', 1, 1, 1, 1
        F.lo[1], F.hi[1], F.skill[1], F.have[1] = 0, 110, false, false
    end

    local res = Search()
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
    imgui.Separator()
    DrawList()
    imgui.Spacing()
    if (imgui.CollapsingHeader('Synthesis window##synopts', ImGuiTreeNodeFlags_DefaultOpen or 32)) then
        Check('Show the Synthesis window', 'on', 'Your recipes in a small window of their own. Shift + drag it anywhere.')
        Check('Ingredients', 'ing', 'A line for the crystal and each ingredient: how many are in your inventory / how many one synth takes.')
        imgui.SameLine()
        Check('Craft and level', 'info')
        imgui.SameLine()
        Check('Only what I can make now', 'have', 'Hides recipes you don\'t have the ingredients for in your inventory.')
        C.TextSlider('synth', 'Text size')
        imgui.TextDisabled('Its Synth button repeats your last synth (/lastsynth), one synth per click, on the recipe you made last.')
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
            local b = Bags()
            local rows, names = {}, {}
            for i, r in ipairs(S.list) do
                local can = CanMake(r, b.inv)
                if (can > 0 or not S.win.have) then
                    rows[#rows + 1] = { i = i, r = r, can = can }
                    names[#names + 1] = Title(r) .. '  x' .. can
                end
            end
            if (#S.list == 0) then imgui.TextDisabled('No recipes yet: add them on the Synthesis tab.')
            elseif (#rows == 0) then imgui.TextDisabled('No ingredients for any recipe on your list.') end
            local okX, x0 = pcall(imgui.GetCursorPosX)
            local btnX = ((okX and type(x0) == 'number') and x0 or 8) + C.FitWidth(names, 0) + 10
            for k, x in ipairs(rows) do
                local r = x.r
                if (k > 1 and S.win.ing) then imgui.Separator() end
                local txt = names[k]
                if (x.can > 0) then C.Green(txt) else imgui.Text(txt) end
                if (imgui.IsItemHovered()) then C.DataTip(Details(r)) end
                imgui.SameLine(btnX)
                SynthButton(r, x.i)
                if (S.win.info) then imgui.TextDisabled(CraftText(r)) end
                if (S.win.ing) then
                    imgui.Indent(10)
                    IngLine(r.x .. ' Crystal', CrystalCount(b.inv, r.x), CrystalCount(b.all, r.x), 1)
                    for _, e in ipairs(r.i) do
                        local id = ItemId(e[1])
                        IngLine(e[1], id and b.inv[id] or 0, id and b.all[id] or 0, e[2])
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

function M.present()
    local ok, err = pcall(DrawWindow)
    if (not ok) then info.modErrors['im_synth.lua:present'] = tostring(err) end
end
M.unload = function() if (dirty) then Save() end end

M.tabs = { { name = 'Synthesis', draw = Draw } }
return M
end
