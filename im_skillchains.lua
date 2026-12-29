-- InfoManager: Skillchains tab. A skillchain calculator (like hxisc.com) using HorizonXI's weapon
-- skills, the avatars' Blood Pacts and their skillchain properties (sc_data.lua, from the HorizonXI
-- wiki). Level 70 Blood Pacts are not in it: HorizonXI removed their skillchain properties.
--  * "After a weapon skill": pick the opener, see every weapon skill that closes a skillchain off
--    it, the skillchain made and its level, and what could continue it.
--  * "Make a skillchain": pick a skillchain (Light, Fusion, ...) and see every opener / closer pair.
-- Filters: weapon type (or Blood Pact) for each side, the skillchain made, and only the ones this
-- character knows.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

-- { result, opener property, closer property }
local COMBOS = {
    { 'Light', 'Light', 'Light' }, { 'Light', 'Fragmentation', 'Fusion' }, { 'Light', 'Fusion', 'Fragmentation' },
    { 'Darkness', 'Darkness', 'Darkness' }, { 'Darkness', 'Distortion', 'Gravitation' }, { 'Darkness', 'Gravitation', 'Distortion' },
    { 'Fusion', 'Liquefaction', 'Impaction' }, { 'Fusion', 'Distortion', 'Fusion' },
    { 'Gravitation', 'Detonation', 'Compression' }, { 'Gravitation', 'Fusion', 'Gravitation' },
    { 'Distortion', 'Transfixion', 'Scission' }, { 'Distortion', 'Fragmentation', 'Distortion' },
    { 'Fragmentation', 'Induration', 'Reverberation' }, { 'Fragmentation', 'Gravitation', 'Fragmentation' },
    { 'Liquefaction', 'Impaction', 'Liquefaction' }, { 'Liquefaction', 'Scission', 'Liquefaction' },
    { 'Scission', 'Liquefaction', 'Scission' }, { 'Scission', 'Detonation', 'Scission' },
    { 'Reverberation', 'Scission', 'Reverberation' }, { 'Reverberation', 'Transfixion', 'Reverberation' },
    { 'Detonation', 'Scission', 'Detonation' }, { 'Detonation', 'Impaction', 'Detonation' }, { 'Detonation', 'Compression', 'Detonation' },
    { 'Induration', 'Reverberation', 'Induration' },
    { 'Impaction', 'Reverberation', 'Impaction' }, { 'Impaction', 'Induration', 'Impaction' },
    { 'Transfixion', 'Compression', 'Transfixion' },
    { 'Compression', 'Transfixion', 'Compression' }, { 'Compression', 'Induration', 'Compression' },
}
local LEVEL = { Light = 3, Darkness = 3, Fusion = 2, Fragmentation = 2, Gravitation = 2, Distortion = 2 }
local RESULTS = { 'Light', 'Darkness', 'Fusion', 'Fragmentation', 'Gravitation', 'Distortion', 'Liquefaction', 'Scission',
    'Reverberation', 'Detonation', 'Induration', 'Impaction', 'Transfixion', 'Compression' }
local ELEM = { Light = 'Fire Wind Thunder Light', Darkness = 'Earth Water Ice Dark', Fusion = 'Fire Light', Fragmentation = 'Wind Thunder',
    Gravitation = 'Earth Dark', Distortion = 'Water Ice', Liquefaction = 'Fire', Scission = 'Earth', Reverberation = 'Water',
    Detonation = 'Wind', Induration = 'Ice', Impaction = 'Thunder', Transfixion = 'Light', Compression = 'Dark' }

local WS, TYPES = nil, nil
local UI = { mode = 1, opener = nil, result = 'Light', only = nil, tOpen = nil, tClose = nil, known = { false }, search = { '' } }

local function Cap(s) return (s:gsub('^%l', string.upper)) end
local function Load()
    WS = C.LoadData('sc_data.lua') or {}
    local set = {}
    for _, w in ipairs(WS) do
        for i, p in ipairs(w.p) do w.p[i] = Cap(p) end
        set[w.t] = true
    end
    TYPES = {}
    for t in pairs(set) do TYPES[#TYPES + 1] = t end
    table.sort(TYPES)
end

-- Skillchain made by an opener with props `a` followed by a closer with props `b` (first match
-- in the opener's property order, as the game checks them), or nil.
local function Chain(a, b)
    for _, pa in ipairs(a) do
        for _, pb in ipairs(b) do
            for _, c in ipairs(COMBOS) do
                if (c[2] == pa and c[3] == pb) then return c[1] end
            end
        end
    end
    return nil
end

-- The weapon, or whose Blood Pact it is.
local function TypeName(w) return w.a and (w.t .. ' (' .. w.a .. ')') or w.t end

-- A Blood Pact: Summoner (main or sub) at its level, and the avatar's spell learned. (The game itself
-- only says so while that avatar is out.)
local SMN = 15
local function KnownPact(w)
    local p, lv = C.Mem():GetPlayer(), 0
    if (p:GetMainJob() == SMN) then lv = p:GetMainJobLevel() elseif (p:GetSubJob() == SMN) then lv = p:GetSubJobLevel() end
    if (lv < (tonumber(w.l) or 1)) then return false end
    local s = C.Res():GetSpellByName(w.a, 0)
    if (s == nil) then return nil end
    return p:HasSpell(s.Index)
end

-- Does this character know the weapon skill / Blood Pact? true / false, or nil if it can't be told.
local knownCache, knownAt = {}, 0
local function Known(w)
    if (os.clock() - knownAt > 10) then knownCache, knownAt = {}, os.clock() end
    local k = knownCache[w.n]
    if (k ~= nil) then return k or nil end
    local ok, v = pcall(function()
        if (w.a ~= nil) then return KnownPact(w) end
        local a = C.Res():GetAbilityByName(w.n, 0)
        if (a == nil) then return nil end
        return C.Mem():GetPlayer():HasAbility(a.Id)
    end)
    if (ok and v ~= nil) then knownCache[w.n] = (v == true) else knownCache[w.n] = false end
    return knownCache[w.n] or nil
end

local function Pass(w, t)
    if (t ~= nil and w.t ~= t) then return false end
    if (UI.known[1] and Known(w) ~= true) then return false end
    return true
end

local function Props(p) return table.concat(p, ', ') end
local function LevelText(r) return 'Lv.' .. (LEVEL[r] or 1) end
local function ResultColor(r)
    local l = LEVEL[r] or 1
    if (l >= 3) then return { 1.0, 0.85, 0.4, 1 } elseif (l == 2) then return { 0.55, 0.85, 1.0, 1 } end
    return { 0.85, 0.85, 0.85, 1 }
end

local function TypeCombo(id, cur, label)
    imgui.Text(label); imgui.SameLine(info.Px(130))
    imgui.SetNextItemWidth(info.Px(170))
    local pick = cur
    if (imgui.BeginCombo(id, cur or 'Any')) then
        if (imgui.Selectable('Any##' .. id, cur == nil)) then pick = nil end
        for _, p in ipairs(info.ABC(TYPES)) do local t = p[2]
            if (imgui.Selectable(t .. '##' .. id .. t, cur == t)) then pick = t end
        end
        imgui.EndCombo()
    end
    return pick
end

-- The openers that some closer (of the picked closer weapon) turns into the skillchain in UI.only.
-- Worked out again only when a choice changes.
local function OpenersFor()
    local key = table.concat({ UI.only, UI.tClose or '', UI.known[1] and math.floor(os.clock() / 10) or 'all' }, '|')
    if (UI.onlyKey ~= key) then
        local set, closers = {}, {}
        for _, b in ipairs(WS) do
            if (Pass(b, UI.tClose)) then closers[#closers + 1] = b end
        end
        for _, a in ipairs(WS) do
            for _, b in ipairs(closers) do
                if (Chain(a.p, b.p) == UI.only) then set[a] = true; break end
            end
        end
        UI.onlyKey, UI.onlySet = key, set
    end
    return UI.onlySet
end

local function DrawAfter()
    UI.tOpen = TypeCombo('##scto', UI.tOpen, 'Opener weapon:')
    UI.tClose = TypeCombo('##sctc', UI.tClose, 'Closer weapon:')
    imgui.Text('Skillchain:'); imgui.SameLine(info.Px(130))
    imgui.SetNextItemWidth(info.Px(170))
    if (imgui.BeginCombo('##sconly', UI.only and (UI.only .. ' ' .. LevelText(UI.only)) or 'Any')) then
        if (imgui.Selectable('Any##sconlyany', UI.only == nil)) then UI.only = nil end
        for _, r in ipairs(RESULTS) do
            if (imgui.Selectable(r .. ' ' .. LevelText(r) .. '##scon' .. r, UI.only == r)) then UI.only = r end
        end
        imgui.EndCombo()
    end
    C.Tip('Shows only the openers that can make this skillchain, and only the closers that make it.')
    local can = UI.only and OpenersFor() or nil
    imgui.Text('Search:'); imgui.SameLine(info.Px(130))
    imgui.SetNextItemWidth(info.Px(170))
    imgui.InputText('##scsearch', UI.search, 48)
    local q = UI.search[1]:lower()
    local avail = imgui.GetContentRegionAvail()
    local aw = (type(avail) == 'table') and (avail.x or avail[1]) or avail or 600
    if (info.BeginChild('##scopen', { math.floor(aw * 0.33), -4 }, true)) then
        for i, w in ipairs(WS) do
            if (Pass(w, UI.tOpen) and (can == nil or can[w]) and (q == '' or w.n:lower():find(q, 1, true) or (w.a and w.a:lower():find(q, 1, true)))) then
                if (imgui.Selectable(w.n .. '##sco' .. i, UI.opener == w)) then UI.opener = w end
                C.Tip(TypeName(w) .. (w.a and ' SMN Lv.' or ' ') .. (w.l ~= '' and w.l or '?') .. '\n' .. Props(w.p))
            end
        end
    end
    imgui.EndChild()
    imgui.SameLine()
    if (info.BeginChild('##scclose', { 0, -4 }, true)) then
        local o = UI.opener
        if (o == nil) then
            imgui.TextDisabled('Pick the opening weapon skill or Blood Pact on the left.')
        else
            imgui.TextColored({ 1.0, 0.85, 0.4, 1 }, o.n)
            imgui.SameLine(); imgui.TextDisabled('(' .. TypeName(o) .. ': ' .. Props(o.p) .. ')')
            local rows = {}
            for _, w in ipairs(WS) do
                if (Pass(w, UI.tClose)) then
                    local r = Chain(o.p, w.p)
                    if (r and (UI.only == nil or r == UI.only)) then rows[#rows + 1] = { w = w, r = r } end
                end
            end
            table.sort(rows, function(a, b)
                local la, lb = LEVEL[a.r] or 1, LEVEL[b.r] or 1
                if (la ~= lb) then return la > lb end
                if (a.r ~= b.r) then return a.r < b.r end
                return a.w.n < b.w.n
            end)
            imgui.Text(#rows .. ' closers')
            if (#rows == 0) then info.EmptyTable('##scrows', 'scrows', { 'Closer', 'Weapon', 'Skillchain', 'Continue with' })
            elseif (imgui.BeginTable('##scrows', 4, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_ScrollY), { 0, -4 })) then
                imgui.TableSetupScrollFreeze(0, 1)
                imgui.TableSetupColumn('Closer'); imgui.TableSetupColumn('Weapon'); imgui.TableSetupColumn('Skillchain'); imgui.TableSetupColumn('Continue with')
                local cont = {}
                -- Third step: what chains off the skillchain just made.
                local function Next(res)
                    local cc = cont[res]
                    if (cc == nil) then
                        cc = { n = 0 }
                        for _, w3 in ipairs(WS) do
                            if (Pass(w3, UI.tClose)) then
                                local r3 = Chain({ res }, w3.p)
                                if (r3) then
                                    cc.n = cc.n + 1
                                    if (cc.best == nil or (LEVEL[r3] or 1) > (LEVEL[cc.best.r] or 1)) then cc.best = { w = w3, r = r3 } end
                                end
                            end
                        end
                        cont[res] = cc
                    end
                    return cc
                end
                info.SortRows(rows, info.SortHeader('scrows', { 'Closer', 'Weapon', 'Skillchain', 'Continue with' }), {
                    function(x) return x.w.n end, function(x) return TypeName(x.w) end,
                    function(x) return LevelText(x.r) .. x.r end,
                    function(x) local b = Next(x.r).best; return b and b.w.n or nil end })
                for i, x in ipairs(rows) do
                    imgui.TableNextRow()
                    imgui.TableNextColumn()
                    if (Known(x.w) == true) then C.Green(x.w.n) else imgui.Text(x.w.n) end
                    imgui.TableNextColumn(); imgui.Text(TypeName(x.w))
                    imgui.TableNextColumn(); imgui.TextColored(ResultColor(x.r), x.r .. ' ' .. LevelText(x.r))
                    C.Tip('Magic burst elements: ' .. (ELEM[x.r] or '?'))
                    imgui.TableNextColumn()
                    local cc = Next(x.r)
                    local n, best = cc.n, cc.best
                    if (best) then
                        imgui.Text(best.w.n .. ' > ' .. best.r)
                        C.Tip(n .. ' weapon skills and Blood Pacts continue this chain. Best: ' .. best.w.n .. ' makes ' .. best.r .. ' ' .. LevelText(best.r))
                    else
                        imgui.TextDisabled('-')
                    end
                end
                imgui.EndTable()
            end
        end
    end
    imgui.EndChild()
end

local function DrawMake()
    imgui.Text('Skillchain:'); imgui.SameLine(info.Px(130))
    imgui.SetNextItemWidth(info.Px(170))
    if (imgui.BeginCombo('##scres', UI.result .. ' ' .. LevelText(UI.result))) then
        for _, r in ipairs(RESULTS) do
            if (imgui.Selectable(r .. ' ' .. LevelText(r) .. '##scr' .. r, UI.result == r)) then UI.result = r end
        end
        imgui.EndCombo()
    end
    imgui.SameLine(); imgui.TextDisabled('bursts: ' .. (ELEM[UI.result] or ''))
    UI.tOpen = TypeCombo('##scto2', UI.tOpen, 'Opener weapon:')
    UI.tClose = TypeCombo('##sctc2', UI.tClose, 'Closer weapon:')
    -- Worked out again only when a choice changes (it is a lot of pairs).
    local key = table.concat({ UI.result, UI.tOpen or '', UI.tClose or '', tostring(UI.known[1]), tostring(math.floor(os.clock() / 10)) }, '|')
    if (UI.makeKey ~= key) then
        UI.makeKey = key
        local rows = {}
        for _, a in ipairs(WS) do
            if (Pass(a, UI.tOpen)) then
                for _, b in ipairs(WS) do
                    if (Pass(b, UI.tClose) and Chain(a.p, b.p) == UI.result) then rows[#rows + 1] = { a = a, b = b } end
                end
            end
            if (#rows > 1500) then break end
        end
        UI.makeRows = rows
    end
    local rows = UI.makeRows
    imgui.Text(#rows .. ' pairs' .. (#rows > 1500 and ' (pick weapons to narrow it down)' or ''))
    if (#rows == 0) then info.EmptyTable('##scmake', 'scmake', { 'Opener', 'Weapon', 'Closer', 'Weapon' })
    elseif (imgui.BeginTable('##scmake', 4, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_ScrollY), { 0, -4 })) then
        imgui.TableSetupScrollFreeze(0, 1)
        imgui.TableSetupColumn('Opener'); imgui.TableSetupColumn('Weapon'); imgui.TableSetupColumn('Closer'); imgui.TableSetupColumn('Weapon')
        local st = info.SortHeader('scmake', { 'Opener', 'Weapon', 'Closer', 'Weapon' })
        local how = tostring(st.col) .. tostring(st.asc)
        if (st.col ~= nil and (UI.sortedRows ~= rows or UI.sortedHow ~= how)) then -- a long list: sorted only when something changed
            UI.sortedRows, UI.sortedHow = rows, how
            info.SortRows(rows, st, { function(x) return x.a.n end, function(x) return TypeName(x.a) end, function(x) return x.b.n end, function(x) return TypeName(x.b) end })
        end
        for _, x in ipairs(rows) do
            imgui.TableNextRow()
            imgui.TableNextColumn(); if (Known(x.a) == true) then C.Green(x.a.n) else imgui.Text(x.a.n) end
            imgui.TableNextColumn(); imgui.Text(TypeName(x.a))
            imgui.TableNextColumn(); if (Known(x.b) == true) then C.Green(x.b.n) else imgui.Text(x.b.n) end
            imgui.TableNextColumn(); imgui.Text(TypeName(x.b))
        end
        imgui.EndTable()
    end
end

local function Draw()
    if (WS == nil) then Load() end
    if (#WS == 0) then imgui.Text('sc_data.lua was not found (it should be next to infomanager.lua).'); return end
    if (imgui.RadioButton('After a weapon skill##scm1', UI.mode == 1)) then UI.mode = 1 end
    imgui.SameLine()
    if (imgui.RadioButton('Make a skillchain##scm2', UI.mode == 2)) then UI.mode = 2 end
    imgui.SameLine()
    imgui.Checkbox('Only ones I know##sck', UI.known)
    C.Tip('Weapon skills this character has learned are shown in green, and so are Blood Pacts your Summoner level and avatars allow.')
    imgui.Separator()
    if (UI.mode == 1) then DrawAfter() else DrawMake() end
end

M.tabs = { { name = 'Skillchains', draw = Draw } }
return M
end
