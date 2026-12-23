-- InfoManager: ticks the Warps tab for you (user's ask, Dec 23).
--   * Gate crystals (Holla, Dem, Mea, Altepa, Yhoator, Vahzl) are permanent key items (HorizonXI
--     wiki, e.g. "Holla Gate Crystal"): holding one ticks that teleport. Read from the server's key
--     item list packets (0x055) and the saved key item list.
--   * Outpost warps open when you deliver a supply run's "<Region> supplies" key item to that
--     region's outpost overseer (wiki "Supply Run Mission"). When that key item goes away while you
--     are in the region's outpost zone, the outpost is ticked. (Stale supplies are thrown away by a
--     guard in your nation's city, so that doesn't count.)
--   * Your nation's gate guards (", R.K." / ", T.K." / ", I.M." / ", W.W.") send the full list of
--     outposts you have when you talk to them (event parameter 5, one bit per region, region + 5,
--     as the LandSandBoat server HorizonXI is built on does it). Talking to one sets the whole
--     Outpost list from the game. The outpost teleporter's menu also lists the ones you can use now.
-- RetroAchievements: they are kept by the site, not sent to the game client, so they can't be read
-- here; the key items above are what the achievements are based on.
return function(info, ctx)
local C = info.C
local M = {}

local CRYSTALS = { holla = 'holla', dem = 'dem', mea = 'mea', altepa = 'altep', yhoator = 'yhoat', vahzl = 'vahzl' }
-- region index (LSB xi.region) -> Warps tab key, outpost zone, region name as the key item spells it
local REGIONS = {
    [0] = { 'ronfaure', 'west ronfaure', 'ronfaure' },
    [1] = { 'zulkheim', 'valkurm dunes', 'zulkheim' },
    [2] = { 'norvallen', 'jugner forest', 'norvallen' },
    [3] = { 'gustaberg', 'north gustaberg', 'gustaberg' },
    [4] = { 'derfland', 'pashhow marshlands', 'derfland' },
    [5] = { 'sarutabaruta', 'west sarutabaruta', 'sarutabaruta' },
    [6] = { 'kolshushu', 'buburimu peninsula', 'kolshushu' },
    [7] = { 'aragoneu', 'meriphataud mountains', 'aragoneu' },
    [8] = { 'fauregandi', 'beaucedine glacier', 'fauregandi' },
    [9] = { 'valdeaunia', 'xarcabard', 'valdeaunia' },
    [10] = { 'qufim', 'qufim island', 'qufim' },
    [11] = { 'litelor', 'the sanctuary of zitah', 'litelor' },
    [12] = { 'kuzotz', 'eastern altepa desert', 'kuzotz' },
    [13] = { 'vollbow', 'cape teriggan', 'vollbow' },
    [14] = { 'elshimolow', 'yuhtunga jungle', 'elshimolowlands' },
    [15] = { 'elshimoup', 'yhoator jungle', 'elshimouplands' },
    [18] = { 'tavnazian', 'lufaise meadows', 'tavnazianarchipelago' },
}
local function Plain(s) return (tostring(s or ''):lower():gsub('[^%a]', '')) end

-- Key item ids by name, looked up once from the game's own list.
local ids = nil -- { crystal = { [id] = warpKey }, supply = { [id] = regionIndex } }
local function Ids()
    if (ids ~= nil) then return ids end
    ids = { crystal = {}, supply = {} }
    local byRegion = {}
    for r, v in pairs(REGIONS) do byRegion[v[3]] = r end
    pcall(function()
        local rm = AshitaCore:GetResourceManager()
        for id = 1, 3500 do
            local n = rm:GetString('keyitems.names', id)
            if (type(n) == 'string' and n ~= '') then
                local low = n:lower()
                local g = low:match('^(%a+) gate crystal$')
                if (g ~= nil and CRYSTALS[g] ~= nil) then ids.crystal[id] = CRYSTALS[g] end
                local sup = low:match('^(.-) supplies$')
                if (sup ~= nil and byRegion[Plain(sup)] ~= nil) then ids.supply[id] = byRegion[Plain(sup)] end
            end
        end
    end)
    return ids
end

local function On()
    if (info.settings == nil or info.settings.Tab == nil) then return true end
    local ok, v = pcall(info.settings.Tab, 'Warps')
    return (not ok) or v ~= false
end
local function Say(note) if (note ~= nil and note ~= '') then ctx.say(note) end end

-- Key items held, from 0x055 (table number at 0x84, owned bits from 0x04; 512 ids per table).
local held, tables = {}, {}
local owner = C.MyServerId() -- whose they are
local function Holds(id)
    local t = math.floor(id / 512)
    if (tables[t] == nil) then return nil end
    return held[id] == true
end

local function CheckCrystals(isHeld)
    local got = {}
    for id, key in pairs(Ids().crystal) do if (isHeld(id)) then got[#got + 1] = key end end
    if (#got == 0) then return end
    Say(info.UpdateWarps(function(d)
        local new = {}
        for _, key in ipairs(got) do
            if (d.warps[key] ~= true) then d.warps[key] = true; new[#new + 1] = key end
        end
        if (#new == 0) then return nil end
        return 'Warps tab: gate crystal key item seen, teleport ticked (' .. table.concat(new, ', ') .. ').'
    end))
end

local function MarkOutposts(list, why)
    Say(info.UpdateWarps(function(d)
        local new = {}
        for _, r in ipairs(list) do
            local key = REGIONS[r] and REGIONS[r][1]
            if (key ~= nil and d.outposts[key] ~= true) then d.outposts[key] = true; new[#new + 1] = key end
        end
        if (#new == 0) then return nil end
        return 'Warps tab: outpost warp ticked (' .. table.concat(new, ', ') .. ') - ' .. why .. '.'
    end))
end

local function OnKeyItems(data)
    if (#data < 0x85) then return end
    local t = data:byte(0x84 + 1)
    local before = {}
    for id in pairs(Ids().supply) do if (math.floor(id / 512) == t) then before[id] = (tables[t] ~= nil) and held[id] == true end end
    tables[t] = true
    for i = 0, 63 do
        local b = data:byte(0x04 + i + 1) or 0
        for k = 0, 7 do
            local id = t * 512 + i * 8 + k
            if (bit.band(b, bit.lshift(1, k)) ~= 0) then held[id] = true else held[id] = nil end
        end
    end
    CheckCrystals(function(id) return Holds(id) == true end)
    -- A supply key item that went away in its own outpost zone = delivered.
    local zone = Plain(C.ZoneName(C.ZoneId()))
    local done = {}
    for id, was in pairs(before) do
        local r = Ids().supply[id]
        if (was and not held[id] and REGIONS[r] ~= nil and Plain(REGIONS[r][2]) == zone) then done[#done + 1] = r end
    end
    if (#done > 0) then MarkOutposts(done, 'supplies delivered') end
end

local function U32(data, off)
    local a, b, c, d = data:byte(off + 1, off + 4)
    if (d == nil) then return nil end
    return a + b * 256 + c * 65536 + d * 16777216
end
local function Bit(v, n) return math.floor(v / (2 ^ n)) % 2 == 1 end
local GUARD_NATION = { ['r.k.'] = 0, ['t.k.'] = 0, ['i.m.'] = 1, ['w.w.'] = 2 } -- 0 San d'Oria, 1 Bastok, 2 Windurst

local function OnEvent(data)
    if (#data < 0x2A) then return end
    local p = {}
    for i = 1, 8 do p[i] = U32(data, 0x08 + (i - 1) * 4) or 0 end
    local idx = (data:byte(0x28 + 1) or 0) + (data:byte(0x28 + 2) or 0) * 256
    local okN, name = pcall(function() return C.Mem():GetEntity():GetName(idx) end)
    name = (okN and type(name) == 'string') and name:lower() or ''
    local okP, nation = pcall(function() return C.Mem():GetPlayer():GetNation() end)
    nation = okP and nation or nil

    -- Gate guard / embassy overseer of your nation: p4 = supply quest mask (its fixed bits
    -- 0x7F00001F are always set, or all ones), p5 = your outpost warps for that nation.
    local suffix = name:match(',%s*(%a%.%a%.)$')
    local gNation = suffix and GUARD_NATION[suffix] or nil
    local supplyMaskLooksRight = (p[4] == 0xFFFFFFFF) or (bit.band(p[4], 0x7F00001F) == 0x7F00001F)
    if (gNation ~= nil and nation ~= nil and gNation == nation and p[1] ~= 16 and supplyMaskLooksRight) then
        local mask = p[5]
        Say(info.UpdateWarps(function(d)
            local on, changed = {}, false
            for r, v in pairs(REGIONS) do
                local has = Bit(mask, r + 5)
                if ((d.outposts[v[1]] == true) ~= has) then changed = true end
                d.outposts[v[1]] = has or nil
                if (has) then on[#on + 1] = v[1] end
            end
            if (not changed) then return nil end
            return 'Warps tab: outpost warps set from the gate guard (' .. #on .. ' unlocked).'
        end))
        return
    end

    -- Outpost teleporter menu: p6 = your nation + teleporter nation * 256, p7 = your main job
    -- level, p8 = 0 bit (region + 5) = you can warp there now (so you have it).
    local okL, lvl = pcall(function() return C.Mem():GetPlayer():GetMainJobLevel() end)
    if (okL and lvl ~= nil and p[7] == lvl and p[6] < 0x400 and bit.band(p[8], 0x1F) == 0x1F and nation ~= nil and p[6] % 256 == nation) then
        local list = {}
        for r in pairs(REGIONS) do if (not Bit(p[8], r + 5)) then list[#list + 1] = r end end
        if (#list > 0 and #list < 17) then MarkOutposts(list, 'the outpost teleporter lists it') end
    end
end

function M.packet_in(e)
    local data = e.data_modified or e.data
    if (type(data) ~= 'string') then return end
    if (e.id == 0x00A) then -- another character logged in: forget the last one's key items
        local id = C.ZoneInId(data)
        if (id ~= owner) then held, tables, owner = {}, {}, id end
    end
    if (not On()) then return end
    if (e.id == 0x055) then pcall(OnKeyItems, data)
    elseif (e.id == 0x034) then pcall(OnEvent, data) end
end

-- At load: the saved key item list (Key Items tab) may already have a crystal.
local loadCheck = os.clock() + 8
function M.present()
    if (loadCheck == nil or os.clock() < loadCheck) then return end
    loadCheck = nil
    if (not On()) then return end
    local crystalIds = Ids().crystal
    Say(info.UpdateWarps(function(d)
        local list = d.keyitems and d.keyitems.ids
        if (type(list) ~= 'table') then return nil end
        local new = {}
        for _, id in ipairs(list) do
            local key = crystalIds[id]
            if (key ~= nil and d.warps[key] ~= true) then d.warps[key] = true; new[#new + 1] = key end
        end
        if (#new == 0) then return nil end
        return 'Warps tab: gate crystal key item seen, teleport ticked (' .. table.concat(new, ', ') .. ').'
    end))
end

return M
end
