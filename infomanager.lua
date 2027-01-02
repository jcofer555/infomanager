addon.name    = 'infomanager'
addon.author  = 'jcofer555'
-- Raise the last number with every change that is pushed (1.2.1, 1.2.2, ... 1.2.10) and start the commit's title with
-- it ("v1.2.2: ..."): the updater's list of versions comes from those titles (tools\update_addon.ps1).
addon.version = '1.2.12'
addon.desc    = 'Character info window: status, skills, rank, currencies, reset timers and warps.'

require('common')
local chat = require('chat')
local imgui = require('imgui')
local struct = require('struct')

local info = {}
-- Runs fn once, sec seconds from now. Used instead of Ashita's own fn:once(sec): when an addon is
-- unloaded with one of those still waiting (a 10 second /checkparam retry), Ashita waits for it and
-- then reports the unload as timed out. These are simply dropped with the addon.
info.later = {}
function info.After(sec, fn) info.later[#info.later + 1] = { at = os.clock() + sec, fn = fn } end
function info.RunLater()
    if (#info.later == 0) then return end
    local now, due, keep = os.clock(), {}, {}
    for _, t in ipairs(info.later) do if (now >= t.at) then due[#due + 1] = t else keep[#keep + 1] = t end end
    if (#due == 0) then return end
    info.later = keep
    table.sort(due, function(a, b) return a.at < b.at end)
    for _, t in ipairs(due) do pcall(t.fn) end
end

-- Windows snap to each other while dragged, and to the windows of mapnotes, xmacro and
-- eventtracker (winsnap.lua, the same file in each addon).
do
    local ok, m = pcall(require, 'winsnap')
    info.snap = (ok and type(m) == 'table') and m or { Snap = function(_, x, y) return x, y end,
        Publish = function() end, Before = function() end, After = function() end }
end

-- Reset timers shown on the /info Resets tab. Typing /<command> records the current time for
-- the current character. An event is Available again either after `days` earth days, or, for
-- `weekly = true`, at the next conquest tally (the reward is once per conquest cycle).
-- ASSUMPTION: the weekly tally is Sunday 00:00 JST = Saturday 15:00 UTC. Change TALLY_OFFSET if
-- your server's tally differs. (Seconds after the Unix epoch of the first Saturday 15:00 UTC.)
local TALLY_OFFSET = 226800
local ResetEvents = {
    testyourmite = { label = 'Test Your Mite', days = 5 },
    pullingthestrings = { label = 'Pulling the Strings', days = 5 },
    pullingtheplug = { label = 'Pulling the Plug', days = 5 },
    eco          = { label = 'Eco Warrior', weekly = true },
    highwind     = { label = 'Highwind', weekly = true },
}
local ResetOrder = { 'testyourmite', 'pullingthestrings', 'pullingtheplug', 'eco', 'highwind' }

-- Eco Warrior is recorded per nation with /ecobastok, /ecosandoria or /ecowindurst. All three
-- share the one 'eco' timer above; the nation list under the Resets tab tracks the rotation.
local EcoCommands = { ecobastok = 'bastok', ecosandoria = 'sandoria', ecowindurst = 'windurst' }
local EcoOrder = { 'bastok', 'sandoria', 'windurst' }
local EcoNames = { bastok = 'Bastok', sandoria = 'San d\'Oria', windurst = 'Windurst' }
-- Note shown to the right of each nation.
local EcoNotes = { bastok = 'Ifrit with 2hr', sandoria = 'Ifrit no 2hr', windurst = 'Shiva with 2hr' }
local EcoSneak = { bastok = 'Silent only', sandoria = 'Silent and Invisible', windurst = 'Silent and Invisible' }

local function EcoAllDone(done)
    for _, n in ipairs(EcoOrder) do
        if (not done[n]) then return false end
    end
    return true
end

-- Unix time when the event recorded at `ts` becomes available again.
local function ResetAvailableAt(def, ts)
    if (def.weekly) then
        return ts - ((ts - TALLY_OFFSET) % 604800) + 604800
    end
    return ts + def.days * 86400
end

-- ===== /info popup =====
local infoDir = AshitaCore:GetInstallPath() .. 'config\\addons\\infomanager'
-- The addon was renamed from infoexporter: on the first load under the new name, saved data in
-- config\addons\infoexporter is copied over (the old folder is left alone).
do
    local old = AshitaCore:GetInstallPath() .. 'config\\addons\\infoexporter'
    local function copyDir(src, dst)
        ashita.fs.create_dir(dst)
        local ok, names = pcall(ashita.fs.get_directory, src, '.*')
        if (not ok or type(names) ~= 'table') then return end
        for _, n in pairs(names) do
            if (n ~= '.' and n ~= '..') then
                local f = io.open(src .. '\\' .. n, 'rb')
                if (f ~= nil) then
                    local data = f:read('*a')
                    f:close()
                    if (data ~= nil and not ashita.fs.exists(dst .. '\\' .. n)) then
                        local o = io.open(dst .. '\\' .. n, 'wb')
                        if (o ~= nil) then o:write(data); o:close() end
                    end
                else
                    copyDir(src .. '\\' .. n, dst .. '\\' .. n)
                end
            end
        end
    end
    if (not ashita.fs.exists(infoDir) and ashita.fs.exists(old)) then pcall(copyDir, old, infoDir) end
end
local infoFile = infoDir .. '\\char_info.lua'
local infoData = {}
local infoVisible = { false }
local infoSelected = nil
local lastInfoCmd = 0     -- os.clock() of the last accepted /info, used to ignore double-fires
local infoFocus = false   -- true right after opening, so the window is brought to the front
local lastAutoRefresh = 0 -- os.clock() of the last refresh; while the window is open it refreshes every 60 seconds
local AUTO_REFRESH_SECONDS = 60
local checkparam_hide_on_refresh = true -- true: the /checkparam lines from the 60 second refresh are hidden from chat (the one on /info open still prints). false: show them every time.
local checkparam_hide_on_info = true -- true: the /checkparam lines from opening /info are hidden from chat too. false: they print once on open.
local checkparam_on_info = true -- true: opening /info also runs /checkparam <me> and saves its output. Set to false to only capture when you type /checkparam yourself.

local JobNames = {
    [1]='WAR',[2]='MNK',[3]='WHM',[4]='BLM',[5]='RDM',[6]='THF',[7]='PLD',[8]='DRK',
    [9]='BST',[10]='BRD',[11]='RNG',[12]='SAM',[13]='NIN',[14]='DRG',[15]='SMN',
    [16]='BLU',[17]='COR',[18]='PUP' -- DNC, SCH, GEO and RUN don't exist on HorizonXI
}
local CombatSkills = {
    [1]='Hand-to-Hand',[2]='Dagger',[3]='Sword',[4]='Great Sword',[5]='Axe',[6]='Great Axe',
    [7]='Scythe',[8]='Polearm',[9]='Katana',[10]='Great Katana',[11]='Club',[12]='Staff',
    [25]='Archery',[26]='Marksmanship',[27]='Throwing',[28]='Guarding',[29]='Evasion',
    [30]='Shield',[31]='Parrying'
}
local MagicSkills = {
    [32]='Divine',[33]='Healing',[34]='Enhancing',[35]='Enfeebling',[36]='Elemental',
    [37]='Dark',[38]='Summoning',[39]='Ninjutsu',[40]='Singing',[41]='Stringed',
    [42]='Wind',[43]='Blue'
}
local CraftSkills = {
    [48]='Fishing',[49]='Woodworking',[50]='Smithing',[51]='Goldsmithing',[52]='Clothcraft',
    [53]='Leathercraft',[54]='Bonecraft',[55]='Alchemy',[56]='Cooking'
}
local CraftRanks = { [0]='Amateur','Recruit','Initiate','Novice','Apprentice','Journeyman','Craftsman','Artisan','Adept','Veteran','Expert' }

-- Currency layouts: { byte offset into the packet (header included), format, label }.
-- 'i' = int32, 'H' = uint16, 'B' = one byte. An optional 4th value is a 9 bit number that starts
-- that many bits in. Both follow the 0x113 / 0x118 packets as documented by XiPackets,
-- LandSandBoat and Windower (the same everywhere), in the order the game's menus list them.
local Currencies1 = {
    { 0x04, 'i', 'Conquest Points (San d\'Oria)' },
    { 0x08, 'i', 'Conquest Points (Bastok)' },
    { 0x0C, 'i', 'Conquest Points (Windurst)' },
    { 0x10, 'H', 'Beastmen\'s Seals' },
    { 0x12, 'H', 'Kindred\'s Seals' },
    { 0x14, 'H', 'Kindred\'s Crests' },
    { 0x16, 'H', 'High Kindred\'s Crests' },
    { 0x18, 'H', 'Sacred Kindred\'s Crests' },
    { 0x1A, 'H', 'Ancient Beastcoins' },
    { 0x1C, 'H', 'Valor Points' },
    { 0x1E, 'H', 'Scyld' },
    { 0x20, 'i', 'Guild Points (Fishing)' },
    { 0x24, 'i', 'Guild Points (Woodworking)' },
    { 0x28, 'i', 'Guild Points (Smithing)' },
    { 0x2C, 'i', 'Guild Points (Goldsmithing)' },
    { 0x30, 'i', 'Guild Points (Weaving)' },
    { 0x34, 'i', 'Guild Points (Leathercraft)' },
    { 0x38, 'i', 'Guild Points (Bonecraft)' },
    { 0x3C, 'i', 'Guild Points (Alchemy)' },
    { 0x40, 'i', 'Guild Points (Cooking)' },
    { 0x44, 'i', 'Cinders' },
    { 0x48, 'B', 'Synergy Fewell (Fire)' }, { 0x49, 'B', 'Synergy Fewell (Ice)' },
    { 0x4A, 'B', 'Synergy Fewell (Wind)' }, { 0x4B, 'B', 'Synergy Fewell (Earth)' },
    { 0x4C, 'B', 'Synergy Fewell (Lightning)' }, { 0x4D, 'B', 'Synergy Fewell (Water)' },
    { 0x4E, 'B', 'Synergy Fewell (Light)' }, { 0x4F, 'B', 'Synergy Fewell (Dark)' },
    { 0x50, 'i', 'Ballista Points' },
    { 0x54, 'i', 'Fellow Points' },
    { 0x58, 'H', 'Chocobucks (San d\'Oria)' }, { 0x5A, 'H', 'Chocobucks (Bastok)' }, { 0x5C, 'H', 'Chocobucks (Windurst)' },
    { 0x5E, 'H', 'Daily Tally' },
    { 0x60, 'i', 'Research Marks' },
    { 0x64, 'B', 'Wizened Tunnel Worms' }, { 0x65, 'B', 'Wizened Morion Worms' }, { 0x66, 'B', 'Wizened Phantom Worms' },
    { 0x68, 'i', 'Moblin Marbles' },
    { 0x6C, 'H', 'Infamy' }, { 0x6E, 'H', 'Prestige' },
    { 0x70, 'i', 'Legion Points' },
    { 0x74, 'i', 'Sparks of Eminence' },
    { 0x78, 'i', 'Shining Stars' },
    { 0x7C, 'i', 'Imperial Standing' }, -- confirmed with /info find
    { 0x80, 'i', 'Assault Points (Leujaoam Sanctum)' }, { 0x84, 'i', 'Assault Points (Mamool Ja Training Grounds)' },
    { 0x88, 'i', 'Assault Points (Lebros Cavern)' }, { 0x8C, 'i', 'Assault Points (Periqia)' },
    { 0x90, 'i', 'Assault Points (Ilrusi Atoll)' },
    { 0x94, 'i', 'Nyzul Tokens' },
    { 0x98, 'i', 'Zeni' },
    { 0x9C, 'i', 'Jettons' },
    { 0xA0, 'i', 'Therion Ichor' },
    { 0xA4, 'i', 'Allied Notes' },
    { 0xA8, 'H', 'Copper A.M.A.N. Vouchers' },
    { 0xAA, 'H', 'Login Points' },
    { 0xAC, 'i', 'Cruor' },
    { 0xB0, 'i', 'Resistance Credits' },
    { 0xB4, 'i', 'Dominion Notes' },
    { 0xB8, 'B', '5th Echelon Battle Trophies' }, { 0xB9, 'B', '4th Echelon Battle Trophies' },
    { 0xBA, 'B', '3rd Echelon Battle Trophies' }, { 0xBB, 'B', '2nd Echelon Battle Trophies' },
    { 0xBC, 'B', '1st Echelon Battle Trophies' },
    { 0xBD, 'B', 'Cave Conservation Points' },
    { 0xBE, 'B', 'Imperial Army I.D. Tags' },
    { 0xBF, 'B', 'Op Credits' },
    { 0xC0, 'i', 'Traverser Stones' },
    { 0xC4, 'i', 'Voidstones' },
    { 0xC8, 'i', 'Kupofried\'s Corundums' },
    { 0xCC, 'B', 'Moblin Pheromone Sacks' },
    { 0xCE, 'B', 'Rem\'s Tale Chapter 1' }, { 0xCF, 'B', 'Rem\'s Tale Chapter 2' }, { 0xD0, 'B', 'Rem\'s Tale Chapter 3' },
    { 0xD1, 'B', 'Rem\'s Tale Chapter 4' }, { 0xD2, 'B', 'Rem\'s Tale Chapter 5' }, { 0xD3, 'B', 'Rem\'s Tale Chapter 6' },
    { 0xD4, 'B', 'Rem\'s Tale Chapter 7' }, { 0xD5, 'B', 'Rem\'s Tale Chapter 8' }, { 0xD6, 'B', 'Rem\'s Tale Chapter 9' },
    { 0xD7, 'B', 'Rem\'s Tale Chapter 10' },
    { 0xD8, 'H', 'Bloodshed Plans', 0 }, { 0xD9, 'H', 'Umbrage Plans', 1 }, { 0xDA, 'H', 'Ritualistic Plans', 2 },
    { 0xDB, 'H', 'Tutelary Plans', 3 }, { 0xDC, 'H', 'Primacy Plans', 4 },
    { 0xE0, 'H', 'Reclamation Marks' },
    { 0xE4, 'i', 'Unity Accolades' },
    { 0xE8, 'H', 'Fire Crystals' }, { 0xEA, 'H', 'Ice Crystals' }, { 0xEC, 'H', 'Wind Crystals' }, { 0xEE, 'H', 'Earth Crystals' },
    { 0xF0, 'H', 'Lightning Crystals' }, { 0xF2, 'H', 'Water Crystals' }, { 0xF4, 'H', 'Light Crystals' }, { 0xF6, 'H', 'Dark Crystals' },
    { 0xF8, 'H', 'Deeds' },
}
local Currencies2 = (function()
    local t = {
        { 0x04, 'i', 'Bayld' }, { 0x08, 'H', 'Kinetic Units' }, { 0x0A, 'B', 'Coalition Imprimaturs' },
        { 0x0B, 'B', 'Mystical Canteens' }, { 0x0C, 'i', 'Obsidian Fragments' },
        { 0x10, 'H', 'Lebondopt Wings' }, { 0x12, 'H', 'Pulchridopt Wings' }, { 0x14, 'i', 'Mweya Plasm Corpuscles' },
    }
    -- One byte each from 0x18 on: every stone's normal, +1 and +2 count.
    local at = 0x18
    for _, n in ipairs({ 'Ghastly', 'Verdigris', 'Wailing', 'Snowslit', 'Snowtip', 'Snowdim', 'Snoworb', 'Leafslit', 'Leaftip',
        'Leafdim', 'Leaforb', 'Duskslit', 'Dusktip', 'Duskdim', 'Duskorb' }) do
        for _, plus in ipairs({ '', ' +1', ' +2' }) do t[#t + 1] = { at, 'B', n .. ' Stones' .. plus }; at = at + 1 end
    end
    for _, f in ipairs({
        { 0x45, 'B', 'Pellucid Stones' }, { 0x46, 'B', 'Fern Stones' }, { 0x47, 'B', 'Taupe Stones' },
        { 0x48, 'H', 'Mellidopt Wings' }, { 0x4A, 'H', 'Escha Beads' }, { 0x4C, 'i', 'Escha Silt' }, { 0x50, 'i', 'Potpourri' },
        { 0x54, 'i', 'Hallmarks' }, { 0x58, 'i', 'Total Hallmarks' }, { 0x5C, 'i', 'Badges of Gallantry' }, { 0x60, 'i', 'Crafter Points' },
    }) do t[#t + 1] = f end
    -- One byte each from 0x64 on.
    at = 0x64
    for _, n in ipairs({ 'Fire Crystals Set', 'Ice Crystals Set', 'Wind Crystals Set', 'Earth Crystals Set', 'Lightning Crystals Set',
        'Water Crystals Set', 'Light Crystals Set', 'Dark Crystals Set', 'MC-I-SR01s Set', 'MC-I-SR02s Set', 'MC-I-SR03s Set',
        'Liquefaction Spheres Set', 'Induration Spheres Set', 'Detonation Spheres Set', 'Scission Spheres Set', 'Impaction Spheres Set',
        'Reverberation Spheres Set', 'Transfixion Spheres Set', 'Compression Spheres Set', 'Fusion Spheres Set', 'Distortion Spheres Set',
        'Fragmentation Spheres Set', 'Gravitation Spheres Set', 'Light Spheres Set', 'Darkness Spheres Set' }) do
        t[#t + 1] = { at, 'B', n }; at = at + 1
    end
    for _, f in ipairs({
        { 0x80, 'i', 'Silver A.M.A.N. Vouchers' }, { 0x84, 'i', 'Domain Points' }, { 0x88, 'i', 'Domain Points Earned Today' },
        { 0x8C, 'i', 'Mog Segments' }, { 0x90, 'i', 'Gallimaufry' }, { 0x94, 'H', 'Imperial Standing Accolades' },
        { 0x98, 'i', 'Temenos Units' }, { 0x9C, 'i', 'Apollyon Units' },
    }) do t[#t + 1] = f end
    return t
end)()
-- One currency's amount out of a packet, or nil when the packet is too short for it.
function info.ReadCurrency(f, data)
    local ok, v = pcall(struct.unpack, f[2], data, f[1] + 1)
    if (not ok or type(v) ~= 'number') then return nil end
    if (f[4] ~= nil) then v = math.floor(v / 2 ^ f[4]) % 512 end
    return v
end
local CurrencyPackets = {
    [0x113] = { key = 'c1', layout = Currencies1 },
    [0x118] = { key = 'c2', layout = Currencies2 },
}
local currencyCache = {} -- latest values captured this session, keyed 'c1' / 'c2'
local currencyRaw = {}   -- latest raw packet bytes (hex) this session, keyed 'c1' / 'c2'

local fameSeen = {} -- last level saved per region this session, so multi-page dialogue saves once
local cacheOwner = nil -- character the session caches belong to

-- The addon stays loaded when you switch characters, so drop the previous character's cached data.
local function CheckCharacter()
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '' or name == cacheOwner) then return end
    if (cacheOwner ~= nil) then
        currencyCache, currencyRaw, fameSeen = {}, {}, {}
    end
    cacheOwner = name
end

local function SortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        if type(a) == type(b) then return a < b end
        return tostring(a) < tostring(b)
    end)
    return keys
end

local function Serialize(v)
    if type(v) == 'table' then
        local out = {}
        for _, k in ipairs(SortedKeys(v)) do
            local key = (type(k) == 'number') and ('[' .. k .. ']') or ('[' .. string.format('%q', k) .. ']')
            out[#out + 1] = key .. '=' .. Serialize(v[k])
        end
        return '{' .. table.concat(out, ',') .. '}'
    elseif type(v) == 'string' then
        return string.format('%q', v)
    end
    return tostring(v)
end

local infoLoadFailed = false -- true if the saved file exists but could not be read; blocks saving so it is never overwritten

local function FileExists(path)
    local f = io.open(path, 'r')
    if f then f:close() return true end
    return false
end

-- Returns the saved table, nil if the file does not exist, or false if it exists but is unreadable.
local function ReadInfo(path)
    if (not FileExists(path)) then return nil end
    local chunk = loadfile(path)
    if (chunk == nil) then return false end
    local ok, data = pcall(chunk)
    if (ok and type(data) == 'table') then return data end
    return false
end

local function LoadInfo()
    local data = ReadInfo(infoFile)
    if (data == nil or data == false) then
        -- main file missing or damaged: fall back to the backup from the previous save
        local backup = ReadInfo(infoFile .. '.bak')
        if (type(backup) == 'table') then data = backup end
    end
    if (data == false) then
        infoLoadFailed = true
        print(chat.header('InfoManager'):append(chat.message('char_info.lua could not be read; saving is paused so it is not overwritten.')))
        return
    end
    infoLoadFailed = false
    if (type(data) == 'table') then infoData = data end
    pcall(info.RestoreResets)
end

-- Writes to a temp file first, then swaps it in, keeping the previous save as char_info.lua.bak.
local function SaveInfo()
    if (infoLoadFailed) then return end
    ashita.fs.create_dir(infoDir)

    local tmp = infoFile .. '.tmp'
    local f = io.open(tmp, 'w')
    if (not f) then return end
    f:write('return ' .. Serialize(infoData))
    f:close()

    if (FileExists(infoFile)) then
        os.remove(infoFile .. '.bak')
        os.rename(infoFile, infoFile .. '.bak')
    end
    os.rename(tmp, infoFile)
    pcall(info.SaveResetStore)
end

-- Reset timers (Resets tab) and the Eco Warrior rotation are also kept in their own file,
-- resets.lua, so they survive even if a character's entry in char_info.lua is rebuilt or lost.
-- Each character's last known resets stay there until they change; on load any character whose
-- entry has no resets gets them back from it.
function info.DeepCopy(t)
    if (type(t) ~= 'table') then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = info.DeepCopy(v) end
    return o
end
function info.ResetStore()
    if (info.resetStore == nil) then
        local t = ReadInfo(infoDir .. '\\resets.lua')
        info.resetStore = (type(t) == 'table') and t or {}
    end
    return info.resetStore
end
function info.SaveResetStore()
    local store, changed = info.ResetStore(), false
    for name, d in pairs(infoData or {}) do
        if (type(d) == 'table' and (d.resets ~= nil or d.eco ~= nil)) then
            local old = store[name]
            local new = { resets = d.resets, eco = d.eco }
            -- A copy, so a later change to the character's own tables is seen as a change here.
            if (old == nil or Serialize(old) ~= Serialize(new)) then store[name] = info.DeepCopy(new); changed = true end
        end
    end
    if (not changed) then return end
    local f = io.open(infoDir .. '\\resets.lua', 'w')
    if (f) then f:write('return ' .. Serialize(store)); f:close() end
end
function info.RestoreResets()
    for name, r in pairs(info.ResetStore()) do
        local d = infoData[name]
        if (d == nil) then
            infoData[name] = { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time(), resets = info.DeepCopy(r.resets), eco = info.DeepCopy(r.eco) }
        else
            if (d.resets == nil) then d.resets = info.DeepCopy(r.resets) end
            if (d.eco == nil) then d.eco = info.DeepCopy(r.eco) end
        end
    end
end

local function ToHex(s)
    return (s:gsub('.', function(c) return string.format('%02X', c:byte()) end))
end

-- Saves the captured currencies into this character's entry in char_info.lua.
function info.SaveCurrencies()
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return end

    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    d.currencies = d.currencies or {}
    d.currencyRaw = d.currencyRaw or {}
    for key, vals in pairs(currencyCache) do d.currencies[key] = vals end
    for key, hex in pairs(currencyRaw) do d.currencyRaw[key] = hex end
    infoData[name] = d
    infoSelected = infoSelected or name
    SaveInfo()
    if (info.ItemsDirty) then info.ItemsDirty() end -- Items > Owned lists the stored ones too
end

-- packet_in handler: the server only sends 0x113 / 0x118 when the Currencies menus are opened.
local function OnCurrencyPacket(e)
    local def = CurrencyPackets[e.id]
    if (def == nil or type(e.data) ~= 'string') then return end

    CheckCharacter()
    local ok, err = pcall(function()
        local vals = {}
        for _, f in ipairs(def.layout) do
            vals[f[3]] = info.ReadCurrency(f, e.data)
        end
        currencyCache[def.key] = vals
        currencyRaw[def.key] = ToHex(e.data)
        info.SaveCurrencies()
    end)
    if (not ok) then
        print(chat.header('InfoManager'):append(chat.message('Currency capture failed: ' .. tostring(err))))
    end
end

-- /info dump : prints the saved raw currency packets in chat so the layout can be checked.
function info.DumpCurrencies()
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    LoadInfo()
    local d = infoData[name]
    local raw = d and d.currencyRaw
    if (raw == nil or (raw.c1 == nil and raw.c2 == nil)) then
        print(chat.header('InfoManager'):append(chat.message('No currency packets captured yet. Open Main Menu > Status > Currencies and Currencies 2.')))
        return
    end
    for _, key in ipairs({ 'c1', 'c2' }) do
        if (raw[key]) then
            print(chat.header('InfoManager'):append(chat.message(key .. ' (' .. (#raw[key] / 2) .. ' bytes):')))
            for i = 1, #raw[key], 64 do
                print(raw[key]:sub(i, i + 63))
            end
        end
    end
end

-- /info find <number> : searches the saved raw currency packets for a value you can see in the
-- Status > Currencies menu (e.g. your Imperial Standing) and prints the matching byte offsets,
-- so the layout table can be filled in with the right offset.
function info.FindCurrencyValue(n)
    n = tonumber(n)
    if (n == nil) then
        print(chat.header('InfoManager'):append(chat.message('Usage: /info find <number>')))
        return
    end
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    LoadInfo()
    local d = infoData[name]
    local raw = d and d.currencyRaw
    if (raw == nil) then
        print(chat.header('InfoManager'):append(chat.message('No currency packets captured yet. Open Status > Currencies and Currencies 2 first.')))
        return
    end
    local found = 0
    for _, key in ipairs({ 'c1', 'c2' }) do
        local hex = raw[key]
        if (hex) then
            local bytes = {}
            for i = 1, #hex, 2 do bytes[#bytes + 1] = tonumber(hex:sub(i, i + 1), 16) end
            for off = 0, #bytes - 2 do
                local u16 = bytes[off + 1] + bytes[off + 2] * 256
                if (u16 == n) then
                    found = found + 1
                    print(chat.header('InfoManager'):append(chat.message(string.format('%s: 0x%02X as uint16', key, off))))
                end
                if (off <= #bytes - 4) then
                    local i32 = bytes[off + 1] + bytes[off + 2] * 256 + bytes[off + 3] * 65536 + bytes[off + 4] * 16777216
                    if (i32 == n) then
                        found = found + 1
                        print(chat.header('InfoManager'):append(chat.message(string.format('%s: 0x%02X as int32', key, off))))
                    end
                end
            end
        end
    end
    if (found == 0) then
        print(chat.header('InfoManager'):append(chat.message('Value ' .. n .. ' not found. Re-open Status > Currencies on this character and try again.')))
    end
end

-- ===== /checkparam capture =====
-- The server answers /checkparam <me> with chat lines (Accuracy, Evasion, etc.). While a short
-- capture window is open, the non-chat lines that arrive are collected, cleaned and saved for
-- the current character, then shown on the Status tab exactly as the game printed them.
local captureUntil = 0
local captureLines = {}
local captureHide = false -- true while a periodic refresh capture is running: its lines are hidden from chat
-- Player chat modes (say, shout, tell, party, linkshell, yell and their outgoing versions) are skipped.
local ChatModes = { [1]=true,[2]=true,[3]=true,[4]=true,[5]=true,[6]=true,[9]=true,[10]=true,[11]=true,[12]=true,[13]=true,[14]=true,[15]=true,[27]=true,[28]=true,[213]=true,[214]=true }
info.ChatModes = ChatModes -- for the other files
-- Labels (lowercase) from /checkparam that are not captured or shown.
local CheckparamSkip = { ['defense'] = true, ['average item level'] = true }

local function CleanLine(s)
    s = s:gsub('[\30\31].', '')      -- color codes
    s = s:gsub('\127.', '')          -- end-of-line marker the game adds (this was the stray trailing "1")
    s = s:gsub('[^\32-\126]', '')    -- anything that isn't plain printable text
    s = s:gsub('^%s+', '')
    s = s:gsub('%s+$', '')
    return s
end

function info.FinishCheckparam()
    if (#captureLines == 0) then return end
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return end

    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    d.checkparam = { lines = captureLines, updated = os.time() }
    infoData[name] = d
    infoSelected = infoSelected or name
    SaveInfo()
end

local function BeginCapture(sendCommand, hideLines)
    if (os.clock() < captureUntil) then return end -- already capturing
    -- Not while zoning or for 20 seconds after zoning in: the game refuses it then or prints it late.
    if (sendCommand and (info.cpZoning or os.clock() - (info.cpZoneAt or -999) < 20)) then return end
    -- Not while a game window or the chat log is open (the game refuses it then): try again in 10 s.
    if (sendCommand and info.MenuShort ~= nil) then
        local okM, m = pcall(info.MenuShort)
        if (okM and m ~= nil and m ~= '' and m ~= 'inline') then
            info.cpMenuWaits = (info.cpMenuWaits or 0) + 1
            if (info.cpMenuWaits <= 30) then info.After(10, function() pcall(BeginCapture, true, hideLines) end) else info.cpMenuWaits = 0 end
            return
        end
        info.cpMenuWaits = 0
    end
    captureLines = {}
    captureHide = (hideLines == true)
    captureUntil = os.clock() + 2
    -- Lines that come in late are still hidden for a few more seconds.
    info.cpHideUntil = captureHide and (os.clock() + 7) or 0
    info.captureSent = (sendCommand == true) -- true when this addon sent the /checkparam itself
    info.cpRefuseUntil = sendCommand and (os.clock() + 6) or 0
    info.After(2.2, info.FinishCheckparam)
    if (sendCommand) then
        AshitaCore:GetChatManager():QueueCommand(-1, '/checkparam <me>')
    end
end

local function OnCheckparamText(e)
    -- The game's refusal of our own /checkparam is hidden whenever it comes (any chat mode, even
    -- after the 2 s capture), and the retry below still happens.
    if (os.clock() < (info.cpRefuseUntil or 0)) then
        local low = CleanLine(tostring(e.message or '')):lower()
        if (low:find('while viewing the chat log', 1, true) or low:find('close the currently open window', 1, true)
            or low:find('cannot use that command at this time', 1, true)) then
            e.blocked = true
            info.cpRefuseUntil = 0
            info.checkparamRetries = (info.checkparamRetries or 0) + 1
            if (info.checkparamRetries <= 6) then info.After(10, function() pcall(BeginCapture, true, true) end) else info.checkparamRetries = 0 end
            return
        end
    end
    if (os.clock() >= captureUntil) then
        -- After a hidden capture closes, keep hiding stragglers (stat lines and the name header).
        if (os.clock() < (info.cpHideUntil or 0) and not ChatModes[(e.mode or 0) % 256]) then
            local l = CleanLine(tostring(e.message or '')):gsub('%.$', '')
            local nm = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
            if (l:match('^[%a%s\']+:%s*%-?%d') or (nm ~= nil and l:lower() == (nm .. ':'):lower())) then e.blocked = true end
        end
        return
    end
    if (ChatModes[(e.mode or 0) % 256]) then return end
    local line = CleanLine(tostring(e.message or ''))
    line = line:gsub('%.$', '') -- the game ends these lines with a period

    -- The game refuses /checkparam while one of its menus or the chat log is open, or "at this
    -- time" (e.g. during a cutscene or zoning). When this
    -- addon sent the command, hide that refusal and quietly try again in 10 seconds (up to 6 times in a row).
    local lower = line:lower()
    if (info.captureSent and (lower:find('close the currently open window', 1, true)
        or lower:find('while viewing the chat log', 1, true)
        or lower:find('cannot use that command at this time', 1, true))) then
        e.blocked = true
        captureUntil = 0
        info.checkparamRetries = (info.checkparamRetries or 0) + 1
        if (info.checkparamRetries <= 6) then
            info.After(10, function() pcall(BeginCapture, true, true) end)
        else
            info.checkparamRetries = 0
        end
        return
    end

    -- /checkparam prints lines like "Primary Accuracy: 96 / Primary Attack: 120."
    -- Split on "/" and keep only "Label: number" pieces, so battle messages etc. are ignored.
    local matchedAny = false
    for seg in line:gmatch('[^/]+') do
        seg = seg:gsub('^%s+', '')
        seg = seg:gsub('%s+$', '')
        local label = seg:match('^([^:]+):')
        if (label ~= nil) then label = label:gsub('%s+$', ''):lower() end
        if (seg:match('^[%a%s\']+:%s*%-?%d')) then
            matchedAny = true
            info.checkparamRetries = 0 -- it went through
            if (not CheckparamSkip[label] and #captureLines < 30) then
                captureLines[#captureLines + 1] = seg
            end
        end
    end

    -- The "<CharacterName>:" header line that /checkparam prints before the stats.
    local isHeader = false
    do
        local nm = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
        local bare = CleanLine(tostring(e.message or '')):gsub('%.$', '')
        if (nm ~= nil and nm ~= '' and bare:lower() == (nm .. ':'):lower()) then isHeader = true end
    end

    -- When hiding is on, the /checkparam lines are kept out of chat (they are still captured).
    if ((matchedAny or isHeader) and captureHide) then
        e.blocked = true
    end
end

-- ===== end /checkparam capture =====

-- ===== Reputation (fame) capture =====
-- The client never stores fame as a number; the only way to read it is the fame-checker NPC in
-- each city, whose dialogue changes with your level. This watches chat while you talk to them
-- and records the level that matches what they said.
-- Labels note which other areas each fame covers (HorizonXI wiki, Reputation page): San d'Oria and
-- Bastok fame both feed Selbina/Rabao (one shared fame), Windurst fame equals Mhaura and Kazham,
-- Jeuno is about the average of the three nations, and Norg is Tenshodo fame only.
local FameRegions = {
    sandoria = 'San d\'Oria (also Selbina, Rabao)', bastok = 'Bastok (also Selbina, Rabao)',
    windurst = 'Windurst (also Mhaura, Kazham)', jeuno = 'Jeuno (avg of the 3 nations)',
    norg = 'Norg (Tenshodo)',
}
local FameOrder = { 'sandoria', 'bastok', 'windurst', 'jeuno', 'norg' }

-- Fame-checker NPC names (lowercase) -> region. NPC chat lines start with "Name : text".
local FameNPCs = {
    ['namonutice'] = 'sandoria', ['flaco'] = 'bastok', ['zabirego-hajigo'] = 'windurst',
    ['mendi'] = 'jeuno', ['vaultimand'] = 'norg',
}

-- { region, level, lowercase fragment of what the NPC says, safe to use without knowing who is speaking }
-- Fragments avoid the player name. A false in the last column means the same wording is shared with
-- another NPC, so it only counts when the speaker's name is on the line.
local FameLines = {
    -- San d'Oria (Namonutice)
    { 'sandoria', 1, 'expect me to learn the name of every recruit', true },
    { 'sandoria', 2, 'then again, maybe not', true },
    { 'sandoria', 3, 'that is a name i often hear', true },
    { 'sandoria', 4, 'you have become well known in these parts', false },
    { 'sandoria', 5, 'of you no ill is spoken', true },
    { 'sandoria', 6, 'reputation sparkles', true },
    { 'sandoria', 7, 'practically all of the kingdom has heard of you', true },
    { 'sandoria', 8, 'every infant in his cradle knows your name', true },
    { 'sandoria', 9, 'the people of san d\'oria, i humbly ask you', true },
    -- Bastok (Flaco)
    { 'bastok', 1, 'some kind of snail', true },
    { 'bastok', 2, 'sounds familiar', false },
    { 'bastok', 3, 'the people of bastok will come to recognize your efforts', true },
    { 'bastok', 4, 'quite a few people are talking about the things', true },
    { 'bastok', 5, 'a lot of people know', false },
    { 'bastok', 6, 'everyone in this country knows your name', true },
    { 'bastok', 7, 'very proud to have someone like you', true },
    { 'bastok', 8, 'a hero to the people of bastok', true },
    { 'bastok', 9, 'since you started off here in bastok', true },
    -- Windurst (Zabirego-Hajigo)
    { 'windurst', 1, 'try doing some missions for windurst', true },
    { 'windurst', 2, 'was that the name of the', true },
    { 'windurst', 3, 'that people are starting to talk about', true },
    { 'windurst', 4, 'heard some guys talking about you', true },
    { 'windurst', 5, 'aren\'t many windurstians who don\'t know that name', true },
    { 'windurst', 6, 'bards in the land are singing', true },
    { 'windurst', 7, 'tales of your feats', true },
    { 'windurst', 8, 'a day doesn\'t go by when i fail to hear a tale', true },
    { 'windurst', 9, 'hero of windurst in my presence', true },
    -- Jeuno (Mendi). Level 4 has no known distinctive wording, so it can't be detected.
    { 'jeuno', 1, 'you call yourself', true },
    { 'jeuno', 1, 'few in this town have heard of you', true },
    { 'jeuno', 2, 'travelers in a tavern', true },
    { 'jeuno', 3, 'you have become well known in these parts', false },
    { 'jeuno', 5, 'a good deal of people here in jeuno', true },
    { 'jeuno', 6, 'growing reputation precedes you', true },
    { 'jeuno', 7, 'literally everyone in jeuno knows your name', true },
    { 'jeuno', 8, 'saintlike service to jeuno', true },
    { 'jeuno', 9, 'emerged as a hero to the people of jeuno', true },
    -- Norg / Tenshodo (Vaultimand)
    { 'norg', 1, 'never heard of ya', true },
    { 'norg', 2, 'mighta hearda somebody', true },
    { 'norg', 3, 'wait a minute, i reme', true },
    { 'norg', 4, 'measly insect', true },
    { 'norg', 5, 'me mateys', true },
    { 'norg', 6, 'hardly a soul in norg', true },
}

-- Returns region, level for a cleaned, lowercased chat line, or nil.
local function MatchFame(lower)
    local speaker = lower:match('^%s*([^:]-)%s*:')
    local region = speaker and FameNPCs[speaker] or nil

    for _, f in ipairs(FameLines) do
        local allowed
        if (region ~= nil) then
            allowed = (f[1] == region)  -- speaker known: only that city's lines count
        else
            allowed = f[4]              -- speaker unknown: only wording that is unique to one city
        end
        if (allowed and lower:find(f[3], 1, true)) then
            return f[1], f[2]
        end
    end
    return nil
end

-- src: 'npc' (fame NPC wording, exact), 'achievement' (an "Achieve a fame level of N" line, a
-- minimum: only raises the level), 'manual' (typed on the Rank tab). Detection replaces a typed level.
function info.SaveFame(region, level, src)
    CheckCharacter()
    src = src or 'npc'
    if (src == 'npc' and fameSeen[region] == level) then return end
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return end

    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    d.fame = d.fame or {}
    local cur = d.fame[region]
    if (src == 'achievement' and cur ~= nil and cur.src ~= 'manual' and (cur.level or 0) >= level) then return end
    d.fame[region] = { level = level, updated = os.time(), src = src }
    infoData[name] = d
    infoSelected = infoSelected or name
    SaveInfo()
    fameSeen[region] = level
end

-- im_warps: fn(d) changes the logged-in character's gate crystals (d.warps) and outpost warps
-- (d.outposts) and returns a short note of what changed (or nil); saved only when it changed.
function info.UpdateWarps(fn)
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return nil end
    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    d.warps = d.warps or {}
    d.outposts = d.outposts or {}
    local okF, note = pcall(fn, d)
    if (okF and note ~= nil) then
        infoData[name] = d
        infoSelected = infoSelected or name
        SaveInfo()
        return note
    end
    return nil
end

-- Clamming skill (HorizonXI custom skill, same as the HXIClam addon reads it): the server only
-- reports it in chat, "Your clamming skill has increased by 0.1 raising it to 0.6." It is saved per
-- character as d.clamming and shown on the Crafting tab. /info clamming <value> sets it by hand.
function info.SaveClamming(value)
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '' or value == nil) then return end
    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    d.clamming = { skill = value, updated = os.time() }
    infoData[name] = d
    infoSelected = infoSelected or name
    SaveInfo()
end

local function OnFameText(e)
    if (ChatModes[(e.mode or 0) % 256]) then return end
    local line = CleanLine(tostring(e.message or ''))
    if (line == '') then return end
    local clam = line:lower():match('your clamming skill has increased by [%d%.]+ raising it to ([%d%.]+)')
    if (clam ~= nil) then
        local v = tonumber((clam:gsub('%.+$', ''))) -- "raising it to 1." keeps the sentence's period
        local up = tonumber(line:lower():match('increased by ([%d%.]+)'))
        if (v ~= nil) then pcall(info.SaveClamming, v) end
        if (info.skills) then pcall(info.skills.OnClam, v, (v and up) and (v - up) or nil) end
        return
    end
    local region, level = MatchFame(line:lower())
    if (region ~= nil) then
        pcall(info.SaveFame, region, level)
        return
    end
    -- HorizonXI achievement: "Achievement Unlocked: Achieve a fame level of 9 with the Tenshodo."
    local lv, who = line:lower():match('achieve a fame level of (%d+) with (.-)%.?%s*$')
    if (lv ~= nil) then
        who = who:gsub('^the ', '')
        local map = { { 'tenshodo', 'norg' }, { 'norg', 'norg' }, { 'san d', 'sandoria' }, { 'bastok', 'bastok' },
            { 'windurst', 'windurst' }, { 'jeuno', 'jeuno' }, { 'mhaura', 'windurst' }, { 'kazham', 'windurst' } }
        for _, m in ipairs(map) do
            if (who:find(m[1], 1, true)) then
                pcall(info.SaveFame, m[2], tonumber(lv), 'achievement')
                return
            end
        end
    end
end
-- ===== end reputation capture =====

local unpackFn = table.unpack or unpack

-- Items counted from your bags and added onto the matching stored currency.
-- Item IDs are from memory (Beastmen's Seal = 1126, Kindred's Seal = 1127); verify on first run.
local BagCurrencyItems = {
    [1126] = 'Beastmen\'s Seals',
    [1127] = 'Kindred\'s Seals',
}

-- Current gil: it sits in slot 0 of the inventory container. Returns nil if unavailable.
local function GetGil()
    local it = AshitaCore:GetMemoryManager():GetInventory():GetContainerItem(0, 0)
    if (it ~= nil and type(it.Count) == 'number') then return it.Count end
    return nil
end

-- Scans every bag the client exposes and returns { [currency label] = count }.
local function CountBagCurrencies()
    local inv = AshitaCore:GetMemoryManager():GetInventory()
    local found = {}
    for container = 0, 12 do
        if (container ~= 3) then -- skip the temporary container
            local max = inv:GetContainerCountMax(container)
            for slot = 0, max do
                local it = inv:GetContainerItem(container, slot)
                if (it ~= nil) then
                    local label = BagCurrencyItems[it.Id]
                    if (label ~= nil) then
                        found[label] = (found[label] or 0) + (it.Count or 0)
                    end
                end
            end
        end
    end
    return found
end

-- Calls the first working method from `names` on obj (with any extra args) and returns its
-- numeric result, or 0 if none work. A wrong method name never throws.
local function SafeCall(obj, names, ...)
    if (obj == nil) then return 0 end
    local args = { ... }
    for _, n in ipairs(names) do
        local ok, v = pcall(function()
            local m = obj[n]
            if (type(m) == 'function') then return m(obj, unpackFn(args)) end
            return nil
        end)
        if (ok and type(v) == 'number') then return v end
    end
    return 0
end

-- Reads a value from an Ashita skill object, trying each candidate name as a
-- method first and then as a plain field. Returns 0 if none work, so a wrong
-- name never throws and unloads the addon.
local function SkillField(obj, names)
    if (obj == nil) then return 0 end
    for _, n in ipairs(names) do
        local ok, v = pcall(function()
            local m = obj[n]
            if (type(m) == 'function') then return m(obj) end
            return m
        end)
        if (ok and v ~= nil) then
            if (type(v) == 'boolean') then return v and 1 or 0 end
            if (type(v) == 'number') then return v end
        end
    end
    return 0
end

-- ===== Warps =====
-- Gate crystals (obtained by examining the Telepoint once). The game gives addons no reliable way
-- to read these, so they are marked by hand: /crystal <name> toggles one, e.g. /crystal altep.
local GateCrystals = {
    { key = 'holla', level = 36,   label = 'Teleport-Holla',   tip = 'Examine the Telepoint in La Theine Plateau (K-8) once to get the Holla gate crystal.' },
    { key = 'dem', level = 36,     label = 'Teleport-Dem',     tip = 'Examine the Telepoint in Konschtat Highlands (I-7) once to get the Dem gate crystal.' },
    { key = 'mea', level = 36,     label = 'Teleport-Mea',     tip = 'Examine the Telepoint in Tahrongi Canyon (I-5) once to get the Mea gate crystal.' },
    { key = 'altep', level = 38,   label = 'Teleport-Altep',  tip = 'Examine the Telepoint in Eastern Altepa Desert (G-6) once to get the Altepa gate crystal.' },
    { key = 'yhoat', level = 38,   label = 'Teleport-Yhoat', tip = 'Examine the Telepoint in Yhoator Jungle (F-9) once to get the Yhoator gate crystal.' },
    { key = 'vahzl', level = 42,   label = 'Teleport-Vahzl',   tip = 'Examine the Telepoint in Xarcabard (H-8) once to get the Vahzl gate crystal.' },
}

-- Outpost warps. The game gives addons no way to read which supply runs are done, so these are
-- marked by hand: /outpost <region> toggles one. Region zones are from the BG wiki outpost list.
local OutpostRegions = {
    { key = 'aragoneu', index = 7,    region = 'Aragoneu',               zone = 'Meriphataud Mountains', level = '25 (Jeuno 15)' },
    { key = 'derfland', index = 4,    region = 'Derfland',               zone = 'Pashhow Marshlands', level = '25 (Jeuno 15)' },
    { key = 'elshimolow', index = 14,  region = 'Elshimo Lowlands',       zone = 'Yuhtunga Jungle', level = '35 (Jeuno 25)' },
    { key = 'elshimoup', index = 15,   region = 'Elshimo Uplands',        zone = 'Yhoator Jungle', level = '45 (Jeuno 35)' },
    { key = 'fauregandi', index = 8,  region = 'Fauregandi',             zone = 'Beaucedine Glacier', level = '35 (Jeuno 35)' },
    { key = 'gustaberg', index = 3,   region = 'Gustaberg',              zone = 'North Gustaberg', level = '20 (Jeuno 10)' },
    { key = 'kolshushu', index = 6,   region = 'Kolshushu',              zone = 'Buburimu Peninsula', level = '20 (Jeuno 10)' },
    { key = 'kuzotz', index = 12,      region = 'Kuzotz',                 zone = 'Eastern Altepa Desert', level = '40 (Jeuno 30)' },
    { key = 'litelor', index = 11,     region = 'Li\'Telor',              zone = 'The Sanctuary of Zi\'Tah', level = '35 (Jeuno 25)' },
    { key = 'norvallen', index = 2,   region = 'Norvallen',              zone = 'Jugner Forest', level = '25 (Jeuno 15)' },
    { key = 'qufim', index = 10,       region = 'Qufim',                  zone = 'Qufim Island', level = '25 (Jeuno 15)' },
    { key = 'ronfaure', index = 0,    region = 'Ronfaure',               zone = 'West Ronfaure', level = '20 (Jeuno 10)' },
    { key = 'sarutabaruta', index = 5,region = 'Sarutabaruta',           zone = 'West Sarutabaruta', level = '20 (Jeuno 10)' },
    { key = 'tavnazian', index = 18,   region = 'Tavnazian Archipelago',  zone = 'Lufaise Meadows', level = '30 (Jeuno 30)',
      tip = 'The supply run needs Promathia Mission 3-5 completed. Warping from Jeuno also needs the Sheltering Doubt quest.' },
    { key = 'valdeaunia', index = 9,  region = 'Valdeaunia',             zone = 'Xarcabard', level = '40 (Jeuno 40)' },
    { key = 'vollbow', index = 13,     region = 'Vollbow',                zone = 'Cape Teriggan', level = '65 (Jeuno 50)' },
    { key = 'zulkheim', index = 1,    region = 'Zulkheim',               zone = 'Valkurm Dunes', level = '20 (Jeuno 10)' },
}

-- ===== Conquest control =====
-- Who controls each region arrives in packet 0x05E (the map's Region Info). It is the same for
-- every character, so it is saved in its own file rather than in a character's entry.
local conquestFile = infoDir .. '\\conquest.lua'
local conquest = { owners = {}, updated = 0 }
local ControlNames = { [0] = 'Neutral', 'San d\'Oria', 'Bastok', 'Windurst', 'Beastmen', [255] = 'Jeuno' }

local function LoadConquest()
    local saved = ReadInfo(conquestFile)
    if (type(saved) == 'table' and type(saved.owners) == 'table') then conquest = saved end
end

local function SaveConquest()
    ashita.fs.create_dir(infoDir)
    local f = io.open(conquestFile, 'w')
    if (not f) then return end
    f:write('return ' .. Serialize(conquest))
    f:close()
end

local function OnConquestPacket(e)
    if (e.id ~= 0x05E or type(e.data) ~= 'string') then return end
    local owners, changed = {}, false
    for _, o in ipairs(OutpostRegions) do
        -- Region entries are 4 bytes each from 0x1A; the owner is the 4th byte.
        local v = e.data:byte(0x1A + o.index * 4 + 3 + 1)
        if (v == nil) then return end -- packet too short
        owners[o.key] = v
        if (conquest.owners[o.key] ~= v) then changed = true end
    end
    local now = os.time()
    -- This packet can repeat often, so only write when something changed or the save is 5 minutes old.
    local write = changed or (now - (conquest.updated or 0) > 300)
    if (write) then
        conquest = { owners = owners, updated = now }
        SaveConquest()
    end
end
-- For the outpost warp helper (im_misc): every region with its zone, level, who controls it, whether
-- this character has the warp, and the price for this character's nation. Prices and levels are the
-- HorizonXI wiki's Outpost Teleportation tables (rebase prices), one set for warping from your home
-- nation and one for the Jeuno teleporters: { level, own nation controls it, anyone else controls it }.
-- Conquest points = gil / 10 (not on the wiki; LandSandBoat's rule).
local OUTPOST_PRICE = {
    home = {
        gustaberg = { 20, 200, 800 }, ronfaure = { 20, 200, 800 }, sarutabaruta = { 20, 200, 800 }, zulkheim = { 20, 200, 800 },
        kolshushu = { 20, 200, 800 }, aragoneu = { 25, 250, 1000 }, derfland = { 25, 250, 1000 }, norvallen = { 25, 250, 1000 },
        qufim = { 25, 250, 1000 }, tavnazian = { 30, 300, 1200 }, elshimolow = { 35, 350, 1400 }, fauregandi = { 35, 350, 1400 },
        litelor = { 35, 350, 1400 }, kuzotz = { 40, 400, 1600 }, valdeaunia = { 40, 400, 1600 }, elshimoup = { 45, 450, 1800 },
        vollbow = { 65, 650, 2600 },
    },
    jeuno = {
        gustaberg = { 10, 250, 1000 }, ronfaure = { 10, 250, 1000 }, sarutabaruta = { 10, 250, 1000 }, zulkheim = { 10, 250, 1000 },
        kolshushu = { 10, 250, 1000 }, aragoneu = { 15, 300, 1200 }, derfland = { 15, 300, 1200 }, norvallen = { 15, 300, 1200 },
        qufim = { 15, 300, 1200 }, elshimolow = { 25, 400, 1600 }, litelor = { 25, 400, 1600 }, kuzotz = { 30, 450, 1800 },
        tavnazian = { 30, 350, 1750 }, fauregandi = { 35, 400, 1600 }, elshimoup = { 35, 500, 2000 }, valdeaunia = { 40, 450, 1800 },
        vollbow = { 50, 500, 3500 },
    },
}
function info.OutpostRows(fromJeuno)
    local P = fromJeuno and OUTPOST_PRICE.jeuno or OUTPOST_PRICE.home
    local okN, nation = pcall(function() return AshitaCore:GetMemoryManager():GetPlayer():GetNation() end)
    nation = okN and tonumber(nation) or nil
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    local d = (name ~= nil and name ~= '') and infoData[name] or nil
    local rows = {}
    for _, o in ipairs(OutpostRegions) do
        local owner = conquest.owners and conquest.owners[o.key]
        local mine = (nation ~= nil and owner ~= nil and owner == nation + 1)
        local p = P[o.key] or { 0, 0, 0 }
        local fee = mine and p[2] or p[3]
        rows[#rows + 1] = { key = o.key, region = o.region, zone = o.zone, level = tostring(p[1]), owner = owner and (ControlNames[owner] or '?') or '?',
            mine = mine, known = (owner ~= nil and nation ~= nil), have = (d and d.outposts and d.outposts[o.key]) == true,
            gil = fee, cp = math.floor(fee / 10), own = p[2], other = p[3] }
    end
    table.sort(rows, function(a, b) return a.region < b.region end)
    return rows
end
-- ===== end conquest control =====

-- /crystal <name> : toggles whether you have that gate crystal (teleport) unlocked.
function info.ToggleCrystal(words)
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return end
    local want = table.concat(words or {}, ''):lower():gsub('[^%a]', '')
    if (want == 'all') then
        LoadInfo()
        local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
        d.warps = d.warps or {}
        for _, c in ipairs(GateCrystals) do d.warps[c.key] = true end
        infoData[name] = d
        infoSelected = infoSelected or name
        SaveInfo()
        print(chat.header('InfoManager'):append(chat.message('All teleports marked Yes.')))
        return
    end
    local aliases = { altepa = 'altep', yhoator = 'yhoat' }
    want = aliases[want] or want
    local match
    for _, c in ipairs(GateCrystals) do
        if (want ~= '' and c.key == want) then match = c end
    end
    if (match == nil) then
        print(chat.header('InfoManager'):append(chat.message('Usage: /crystal <holla|dem|mea|altep|yhoat|vahzl|all>')))
        return
    end
    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    d.warps = d.warps or {}
    d.warps[match.key] = (not d.warps[match.key]) or nil
    infoData[name] = d
    infoSelected = infoSelected or name
    SaveInfo()
    print(chat.header('InfoManager'):append(chat.message(match.label .. ': ' .. (d.warps[match.key] and 'Yes' or 'No'))))
end

-- /outpost <region> : toggles whether you have that outpost warp unlocked.
function info.ToggleOutpost(words)
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return end
    local want = table.concat(words or {}, ''):lower():gsub('[^%a]', '')
    if (want == 'all') then
        LoadInfo()
        local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
        d.outposts = d.outposts or {}
        for _, o in ipairs(OutpostRegions) do d.outposts[o.key] = true end
        infoData[name] = d
        infoSelected = infoSelected or name
        SaveInfo()
        print(chat.header('InfoManager'):append(chat.message('All outpost warps marked Yes.')))
        return
    end
    local match, count = nil, 0
    for _, o in ipairs(OutpostRegions) do
        local full = o.region:lower():gsub('[^%a]', '')
        if (want ~= '' and (full == want or full:sub(1, #want) == want or o.key == want)) then
            match = match or o
            count = count + 1
            if (full == want or o.key == want) then match, count = o, 1; break end
        end
    end
    if (match == nil or count > 1) then
        print(chat.header('InfoManager'):append(chat.message('Usage: /outpost <region>   e.g. /outpost ronfaure, /outpost elshimo lowlands')))
        return
    end
    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    d.outposts = d.outposts or {}
    d.outposts[match.key] = (not d.outposts[match.key]) or nil
    infoData[name] = d
    infoSelected = infoSelected or name
    SaveInfo()
    print(chat.header('InfoManager'):append(chat.message(match.region .. ' outpost warp: ' .. (d.outposts[match.key] and 'Yes' or 'No'))))
end

local ScanKeyItems = nil -- defined with the Key Items tab below; CollectInfo calls it to save key items

function info.CollectInfo()
    CheckCharacter()
    local mem = AshitaCore:GetMemoryManager()
    local player = mem:GetPlayer()
    local name = mem:GetParty():GetMemberName(0)
    if (name == nil or name == '' or player:GetMainJobLevel() == 0) then return end

    local d = { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }

    for id in pairs(JobNames) do d.jobs[id] = player:GetJobLevel(id) end

    -- Status snapshot (stats include whatever gear/buffs are active right now).
    local st = {
        hp = SafeCall(player, { 'GetHPMax' }),
        mp = SafeCall(player, { 'GetMPMax' }),
        mainjob = SafeCall(player, { 'GetMainJob' }),
        mainlvl = SafeCall(player, { 'GetMainJobLevel' }),
        subjob = info.HasSubJob(player) and SafeCall(player, { 'GetSubJob' }) or 0,
        sublvl = SafeCall(player, { 'GetSubJobLevel' }),
        atk = SafeCall(player, { 'GetAttack' }),
        def = SafeCall(player, { 'GetDefense' }),
        exp = SafeCall(player, { 'GetExpCurrent' }),
        expmax = SafeCall(player, { 'GetExpNeeded' }),
        stats = {}, mods = {}, resist = {},
    }
    for i = 0, 6 do
        st.stats[i + 1] = SafeCall(player, { 'GetStat' }, i)
        st.mods[i + 1] = SafeCall(player, { 'GetStatsModifiers', 'GetStatModifier', 'GetStatMod' }, i)
    end
    for i = 0, 7 do
        st.resist[i + 1] = SafeCall(player, { 'GetResist' }, i)
    end
    d.status = st

    -- Home nation, rank (1-10) and rank points. Method names are from memory; see SafeCall.
    d.rank = {
        nation = SafeCall(player, { 'GetNation' }),
        rank = SafeCall(player, { 'GetRank' }),
        points = SafeCall(player, { 'GetRankPoints' }),
    }

    local okBags, bags = pcall(CountBagCurrencies)
    if (okBags) then d.bagSeals = bags end

    local okGil, gil = pcall(GetGil)
    if (okGil and type(gil) == 'number') then d.gil = gil end

    -- Which job the skill levels below were read on (the Maxed flag depends on the job).
    d.skillsJob = { main = st.mainjob, mainlvl = st.mainlvl, sub = st.subjob, sublvl = st.sublvl, time = d.updated }
    for id in pairs(CombatSkills) do
        local s = player:GetCombatSkill(id)
        d.combat[id] = { SkillField(s, { 'GetSkill', 'Skill' }), SkillField(s, { 'GetCapped', 'IsCapped', 'Capped' }) }
    end
    for id in pairs(MagicSkills) do
        local s = player:GetCombatSkill(id)
        d.magic[id] = { SkillField(s, { 'GetSkill', 'Skill' }), SkillField(s, { 'GetCapped', 'IsCapped', 'Capped' }) }
    end
    for id in pairs(CraftSkills) do
        local s = player:GetCraftSkill(id - 48)
        d.crafts[id] = { SkillField(s, { 'GetSkill', 'Skill' }), SkillField(s, { 'GetRank', 'Rank' }), SkillField(s, { 'GetCapped', 'IsCapped', 'Capped' }) }
    end

    LoadInfo() -- merge with other characters saved by other sessions

    -- Currencies only arrive via packets, so carry over whatever was saved/captured before.
    local prev = infoData[name]

    -- If the client returned empty status data (e.g. mid-zone), keep the last good snapshot.
    if (d.status.hp == 0 and prev and prev.status) then
        d.status = prev.status
    end

    -- If the bag scan failed this time, keep the last saved counts.
    if (d.bagSeals == nil and prev) then d.bagSeals = prev.bagSeals end
    if (d.gil == nil and prev) then d.gil = prev.gil end

    -- /checkparam output arrives asynchronously after this runs, so carry the last saved copy over.
    if (prev) then d.checkparam = prev.checkparam end

    -- Reputation is only learned from fame-checker NPC dialogue, so carry the saved levels over.
    if (prev) then d.fame = prev.fame end

    -- Key items / quests / missions marked by hand on their tabs.
    if (prev) then d.kiManual, d.logManual = prev.kiManual, prev.logManual end

    -- Reset timers (/testyourmite etc.) are only set by their commands, so always carry them over
    -- (from resets.lua if this character's entry was missing).
    if (prev) then d.resets, d.resetsHand = prev.resets, prev.resetsHand end

    -- Which Eco Warrior nations are done is also only set by commands.
    if (prev) then d.eco = prev.eco end
    do
        local r = info.ResetStore()[name]
        if (r ~= nil) then
            if (d.resets == nil) then d.resets = info.DeepCopy(r.resets) end
            if (d.eco == nil) then d.eco = info.DeepCopy(r.eco) end
        end
    end

    -- The EXP boost tracker is filled from packets, so carry it over.
    if (prev) then d.dedication = prev.dedication end

    -- Outpost warps are marked by hand, so always carry them over.
    if (prev) then d.outposts = prev.outposts end

    -- Clamming skill only arrives in chat, so always carry it over.
    if (prev) then d.clamming = prev.clamming end

    -- Skill decimals (from chat) carry over; highest-seen skill levels are raised from this capture.
    pcall(info.skills.AfterCapture, d, prev, st)

    -- Gate crystals are marked by hand, so always carry them over.
    if (prev) then d.warps = prev.warps end

    -- Quest/mission logs arrive by packet, so always carry them over.
    if (prev) then d.logFlags = prev.logFlags end

    -- Key items: scan now. If the scan finds nothing (client not ready yet), keep the last saved list.
    local okKi, kiIds = false, nil
    if (ScanKeyItems ~= nil) then okKi, kiIds = pcall(ScanKeyItems, prev and prev.keyitems and prev.keyitems.ids) end
    if (okKi and type(kiIds) == 'table' and #kiIds > 0) then
        d.keyitems = { ids = kiIds, updated = os.time() }
    elseif (prev) then
        d.keyitems = prev.keyitems
    end

    -- A rank of 0 means the lookup returned nothing, so keep the last good value.
    if (d.rank.rank == 0 and prev and prev.rank) then d.rank = prev.rank end

    d.currencies = {}
    d.currencyRaw = {}
    for _, key in ipairs({ 'c1', 'c2' }) do
        d.currencies[key] = currencyCache[key] or (prev and prev.currencies and prev.currencies[key]) or nil
        d.currencyRaw[key] = currencyRaw[key] or (prev and prev.currencyRaw and prev.currencyRaw[key]) or nil
    end

    infoData[name] = d
    infoSelected = infoSelected or name
    SaveInfo()
end

-- "Captured on WAR 30 / NIN 15" line for the Combat, Crafting and Magic tabs.
function info.DrawSkillsJob(d)
    local j = d.skillsJob
    if (j == nil) then
        imgui.TextDisabled('Job these were captured on: unknown (run /info to record it)')
        return
    end
    imgui.Text('Captured on: ' .. info.JobText(j.main, j.mainlvl, (info.SubUnlocked(d) ~= false) and j.sub or 0, j.sublvl))
    if (j.time ~= nil) then
        imgui.SameLine()
        imgui.TextDisabled('  ' .. os.date('%Y-%m-%d %H:%M', j.time))
    end
    if (imgui.IsItemHovered()) then
        imgui.SetTooltip('Skill levels and the Maxed column are from when you were on this job.')
    end
end

-- "Always on top" (Settings tab): our windows ask imgui to put them in front every frame, so they
-- stay above other addons' windows (XIUI and the like). Skipped while the mouse is held or any
-- widget is in use, so other windows can still be clicked, dragged and typed into.
-- Another addon's window can have its own "always on top" (xmacro, mapnotes, eventtracker) and take the
-- front straight back, over and over: both windows flashed. When that happens ours steps back
-- (info.topYield) and lets that window stay in front. Ours goes back to staying on top once it has the
-- focus again, or no window has it, for half a second (the other window was closed).
info.topGrabs = {} -- when ours last had to come forward, one time per frame
-- XIUI's settings window (/xiui) is up, or was just asked for. XIUI draws nothing at all while the
-- overlays are hidden, that window included, so they stay visible for as long as it is open.
info.xiuiUntil = -1
function info.XiuiUp()
    if (os.clock() < info.xiuiUntil) then return true end
    if (info.BarCustomShown == nil) then return false end
    local ok, up = pcall(info.BarCustomShown, { cmd = '/xiui' })
    return ok and up == true
end
-- A window that may stay in front of ours once it was opened or clicked: xmacro's editor, XIUI's settings.
function info.OtherTopUp()
    if (info.BarCustomShown ~= nil) then
        local ok, up = pcall(info.BarCustomShown, { cmd = '/xmacro' })
        if (ok and up == true) then return true end
    end
    return info.XiuiUp()
end
function info.TopFrame() -- once per frame, before our main window draws
    info.topGrabbed = false
    -- Clicking xmacro's editor or XIUI's settings brings it in front to stay, until ours is clicked.
    if (imgui.IsMouseDown(0) or imgui.IsMouseDown(1)) then
        info.topMouse = true
    elseif (info.topMouse) then
        info.topMouse = false
        if (info.windowSettings and info.windowSettings.onTop and not info.ourFocus) then
            local ok, any = pcall(imgui.IsWindowFocused, ImGuiFocusedFlags_AnyWindow or 4)
            if (ok and any and info.OtherTopUp()) then info.topYield, info.topFreeAt = true, nil end
        end
    end
    if (not info.topYield) then return end
    local free = info.ourFocus
    if (not free) then
        local ok, any = pcall(imgui.IsWindowFocused, ImGuiFocusedFlags_AnyWindow or 4)
        free = ok and any == false and not info.OtherTopUp()
    end
    if (not free or imgui.IsMouseDown(0) or imgui.IsMouseDown(1)) then info.topFreeAt = nil; return end
    info.topFreeAt = info.topFreeAt or os.clock()
    if (os.clock() - info.topFreeAt > 0.5) then info.topYield, info.topFreeAt, info.topGrabs = false, nil, {} end
end
function info.KeepOnTop()
    if (not (info.windowSettings and info.windowSettings.onTop)) then return end
    if (info.topYield) then return end
    if (imgui.SetNextWindowFocus == nil or imgui.IsMouseDown(0) or imgui.IsMouseDown(1)) then return end
    if (imgui.IsAnyItemActive ~= nil and imgui.IsAnyItemActive()) then return end
    -- Focusing a window closes every popup above it, so an open dropdown (combo) or other popup
    -- anywhere means: leave focus alone this frame.
    local any = (ImGuiPopupFlags_AnyPopupId or 128) + (ImGuiPopupFlags_AnyPopupLevel or 256)
    local ok, open = pcall(imgui.IsPopupOpen, '', any)
    if (not ok or open) then return end
    -- Already in front (one of ours was focused last frame): nothing to do.
    if (info.ourFocus) then return end
    if (not info.topGrabbed) then
        info.topGrabbed = true
        local now, keep = os.clock(), {}
        for _, t in ipairs(info.topGrabs) do if (now - t < 0.5) then keep[#keep + 1] = t end end
        keep[#keep + 1] = now
        info.topGrabs = keep
        if (#keep > 3) then info.topYield, info.topFreeAt = true, nil; return end
    end
    imgui.SetNextWindowFocus()
end

-- Called inside each of our windows: remembers whether one of them has focus.
function info.NoteFocus()
    if (imgui.IsWindowFocused ~= nil) then
        local ok, f = pcall(imgui.IsWindowFocused, ImGuiFocusedFlags_RootAndChildWindows or 3)
        if (ok and f) then info.ourFocusNext = true end
    end
end

-- BeginChild that works on every imgui build Ashita ships: newer builds take child flags (a
-- number) as the third argument, older ones a border boolean; a wrong type throws. The first form
-- that works is remembered. Borders are dropped only if neither form is accepted.
-- A fixed width or column spot (n pixels at the normal text size), sized to the text of the window being drawn.
function info.Px(n) return math.floor(n * (info.textScale or 1) + 0.5) end
function info.BeginChild(id, size, border)
    if (border and info.childArg ~= false) then
        local arg = info.childArg
        if (arg == nil) then
            for _, try in ipairs({ ImGuiChildFlags_Borders or ImGuiChildFlags_Border or 1, true }) do
                local ok, r = pcall(imgui.BeginChild, id, size, try)
                if (ok) then info.childArg = try; return r end
            end
            info.childArg = false
        else
            return imgui.BeginChild(id, size, arg)
        end
    end
    return imgui.BeginChild(id, size)
end

-- ===== Sortable table headers =====
-- A header row whose labels can be clicked: the first click sorts that column ascending, the
-- next descending, and so on. Drawn by hand (Selectables in a header row) so it works on any
-- imgui build. State per table id lives in info.sorts until the addon is reloaded.
info.sorts = {}
function info.SortHeader(id, labels)
    local st = info.sorts[id]
    if (st == nil) then st = {}; info.sorts[id] = st end
    imgui.TableNextRow(ImGuiTableRowFlags_Headers or 1)
    for i, label in ipairs(labels) do
        imgui.TableSetColumnIndex(i - 1)
        local mark = (st.col == i) and (st.asc and ' ^' or ' v') or ''
        if (label ~= '') then -- a column without a name holds buttons: nothing to sort
            if (imgui.Selectable(label .. mark .. '##' .. id .. '_h' .. i)) then
                if (st.col == i) then st.asc = not st.asc else st.col, st.asc = i, true end
            end
            if (imgui.IsItemHovered()) then imgui.SetTooltip('Click to sort by ' .. label .. ' (again to reverse).\nDrag the line between two columns to change their width.') end
        end
    end
    return st
end
-- For a table with nothing in it yet: only its header row, each column as wide as its name (user's
-- ask). It has its own id, so the real table still fits its columns to the first rows that come in.
-- sortId = the real table's SortHeader id, nil for a table whose headers don't sort.
function info.EmptyTable(id, sortId, labels)
    local flags = bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_SizingFixedFit or 0x2000, ImGuiTableFlags_NoSavedSettings or 16)
    if (not imgui.BeginTable(id .. '_none', #labels, flags)) then return end
    for i, l in ipairs(labels) do
        imgui.TableSetupColumn(l ~= '' and l or ('##e' .. i), ImGuiTableColumnFlags_WidthFixed or 16, (info.C and info.C.TextW(l .. ' v') or #l * 8) + info.Px(8))
    end
    if (sortId ~= nil) then info.SortHeader(sortId, labels) else imgui.TableHeadersRow() end
    imgui.EndTable()
end
-- Sorts rows in place by st.col using keys[col](row). Numbers come before text, missing values
-- last; ties keep the original order. With no column picked the order is left alone.
function info.SortRows(rows, st, keys)
    local f = st and st.col and keys[st.col]
    if (f == nil) then return rows end
    local function rank(v)
        if (type(v) == 'number') then return 0 end
        if (v == nil) then return 2 end
        return 1
    end
    local k = {}
    for i, r in ipairs(rows) do
        local v = f(r)
        if (type(v) == 'string') then v = v:lower() end
        if (type(v) == 'boolean') then v = v and 1 or 0 end
        k[r] = { v, i }
    end
    table.sort(rows, function(a, b)
        local x, y = k[a], k[b]
        local rx, ry = rank(x[1]), rank(y[1])
        if (rx ~= ry) then return rx < ry end
        if (rx == 2 or x[1] == y[1]) then return x[2] < y[2] end
        if (st.asc) then return x[1] < y[1] end
        return x[1] > y[1]
    end)
    return rows
end
-- ===== end Sortable table headers =====

-- ===== Skills tab helpers (info.skills) =====
-- Combat, Magic and Crafting skills share one Skills tab, each in its own collapsible section.
-- Extra tracking, all read from your own skill-up lines in chat:
--   * Decimals: "Name's sword skill rises 0.1 points." adds to a per-skill decimal, and
--     "Name's sword skill reaches level 12." resets it to 12.0. Saved per character as
--     d.skillFrac[id] = { v = 12.3, exact = true }. Until a "reaches level" line has been seen the
--     starting decimal is a guess (shown with ~).
--   * Highest: the best value each combat/magic skill has had on any job or level sync, saved as
--     d.skillMax[id] = { v, job, lvl, time } and shown next to the current (synced) value.
--   * Skill-ups per hour (combat, magic and crafting): tick a skill to time it. Counts reset on
--     reload; the ticks are saved in window_settings.lua (craftRate[id] = true, named from when only
--     crafts had it). Clamming (id 99) counts too.
info.skills = (function()
local M = { rate = {} } -- rate[id] = { start = os.time(), ups = 0, pts = 0 }

-- Lowercase skill names as the game writes them in chat -> skill id.
local ALIAS = {
    ['hand-to-hand'] = 1, ['divine magic'] = 32, ['healing magic'] = 33, ['enhancing magic'] = 34,
    ['enfeebling magic'] = 35, ['elemental magic'] = 36, ['dark magic'] = 37, ['summoning magic'] = 38,
    ['summoning'] = 38, ['ninjutsu'] = 39, ['singing'] = 40, ['string instrument'] = 41,
    ['stringed instrument'] = 41, ['wind instrument'] = 42, ['blue magic'] = 43, ['guard'] = 28,
}
for id, n in pairs(CombatSkills) do ALIAS[n:lower()] = ALIAS[n:lower()] or id end
for id, n in pairs(MagicSkills) do ALIAS[n:lower()] = ALIAS[n:lower()] or id end
for id, n in pairs(CraftSkills) do ALIAS[n:lower()] = id end

local function Round1(v) return math.floor(v * 10 + 0.5) / 10 end

local function MyData()
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return nil, nil end
    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    infoData[name] = d
    return d, name
end

-- Whole skill level the client reports right now (nil if it can't be read).
local function LiveSkill(id)
    local ok, v = pcall(function()
        local player = AshitaCore:GetMemoryManager():GetPlayer()
        local s = (id >= 48 and id <= 56) and player:GetCraftSkill(id - 48) or player:GetCombatSkill(id)
        if (type(s) == 'number') then return s end
        for _, m in ipairs({ 'GetSkill', 'Skill' }) do
            local f = s[m]
            if (type(f) == 'function') then return f(s) end
            if (type(f) == 'number') then return f end
        end
        return nil
    end)
    return ok and tonumber(v) or nil
end

local function Tracked(id)
    local t = info.windowSettings and info.windowSettings.craftRate
    return t ~= nil and t[id] == true
end
M.Tracked = Tracked

function M.SetTracked(id, on)
    info.windowSettings = info.windowSettings or {}
    local t = info.windowSettings.craftRate or {}
    t[id] = on and true or nil
    if (next(t) == nil) then t = nil end
    info.windowSettings.craftRate = t
    info.SaveWindowSettings()
    M.rate[id] = on and { start = os.time(), ups = 0, pts = 0 } or nil
end

-- Counts one skill-up toward the per-hour rate (ticked skills only).
function M.CountUp(id, pts)
    if (not Tracked(id)) then return end
    local r = M.rate[id]
    if (r == nil) then r = { start = os.time(), ups = 0, pts = 0 }; M.rate[id] = r end
    r.ups = r.ups + 1
    r.pts = r.pts + (pts or 0)
end

function M.OnText(e)
    if (ChatModes[(e.mode or 0) % 256]) then return end
    local line = CleanLine(tostring(e.message or ''))
    if (line == '' or not line:find(' skill ', 1, true)) then return end
    local who, skill, pts = line:match("^(.-)'s (.-) skill rises ([%d%.]+) points?")
    local lvl
    if (who == nil) then
        who, skill, lvl = line:match("^(.-)'s (.-) skill reaches level (%d+)")
    end
    if (who == nil) then return end
    local me = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (me == nil or who ~= me) then return end
    local id = ALIAS[skill:lower()]
    if (id == nil) then return end
    local d = MyData()
    if (d == nil) then return end
    d.skillFrac = d.skillFrac or {}
    local f = d.skillFrac[id]
    if (lvl ~= nil) then
        d.skillFrac[id] = { v = tonumber(lvl), exact = true, time = os.time() }
    else
        pts = tonumber((pts:gsub('%.+$', ''))) or 0
        if (f == nil) then
            -- First rise seen for this skill: start from the whole level the game shows.
            local base = LiveSkill(id) or 0
            d.skillFrac[id] = { v = Round1(base + pts), exact = false, time = os.time() }
        else
            f.v = Round1((tonumber(f.v) or 0) + pts)
            f.time = os.time()
        end
        M.CountUp(id, pts)
    end
    SaveInfo()
end

-- Clamming rises come from their own message (see OnFameText).
function M.OnClam(newValue, oldValue)
    local pts = (oldValue ~= nil and newValue ~= nil) and Round1(newValue - oldValue) or 0.1
    M.CountUp(99, pts > 0 and pts or 0.1)
end

-- Called while saving a /info capture: carry decimals over and raise the highest-seen values.
function M.AfterCapture(d, prev, st)
    if (prev) then d.skillFrac, d.skillMax = prev.skillFrac, prev.skillMax end
    d.skillMax = d.skillMax or {}
    for _, list in ipairs({ d.combat or {}, d.magic or {} }) do
        for id, e in pairs(list) do
            local v = tonumber(e[1])
            local m = d.skillMax[id]
            if (v ~= nil and v > 0 and (m == nil or v > (tonumber(m.v) or 0))) then
                d.skillMax[id] = { v = v, job = st and st.mainjob, lvl = st and st.mainlvl, time = os.time() }
            end
        end
    end
end

-- Level text for one skill: "12.3" when the decimal is known and matches the saved level.
function M.LevelText(d, id, e)
    if (e == nil) then return '-', nil end
    local whole = tonumber(e[1])
    local f = d and d.skillFrac and d.skillFrac[id]
    if (whole ~= nil and f ~= nil and tonumber(f.v)) then
        local v = tonumber(f.v)
        local fl = math.floor(v + 1e-6)
        if (fl == whole or fl == whole + 1) then
            local txt = string.format('%.1f', v)
            if (not f.exact) then
                return '~' .. txt, 'Decimal counted from skill-up messages. The starting decimal was not known, so it may be a little low until this skill reaches its next level.'
            end
            return txt, 'Decimal counted from your skill-up messages.'
        end
    end
    return tostring(e[1]), nil
end

-- "Highest" cell for combat/magic skills.
function M.HighestText(d, id, e)
    local m = d and d.skillMax and d.skillMax[id]
    if (m == nil) then return '-', nil end
    local tip = 'Highest seen: ' .. tostring(m.v)
    if (m.job ~= nil and JobNames[m.job]) then tip = tip .. ' on ' .. JobNames[m.job] .. ' ' .. tostring(m.lvl or '') end
    if (m.time) then tip = tip .. ' (' .. os.date('%Y-%m-%d', m.time) .. ')' end
    local cur = e and tonumber(e[1])
    if (cur ~= nil and cur < (tonumber(m.v) or 0)) then
        tip = tip .. '\nCurrent: ' .. tostring(cur) .. ' (lower on this job, level or level sync)'
    end
    return tostring(m.v), tip
end

-- "Per hour" cell for a tracked skill.
function M.RateText(id)
    if (not Tracked(id)) then return '-', 'Tick the box to count skill-ups per hour for this skill.' end
    local r = M.rate[id]
    if (r == nil) then return 'waiting', 'Counting starts now; it shows after your first skill-up.' end
    local secs = math.max(os.time() - r.start, 1)
    local mins = math.floor(secs / 60)
    local tip = string.format('%d skill-ups, +%.1f skill in %dh %02dm since tracking started.\nCounts reset on addon reload.',
        r.ups, r.pts, math.floor(mins / 60), mins % 60)
    if (secs < 60) then return tostring(r.ups) .. ' so far', tip end
    local hrs = secs / 3600
    return string.format('%.1f/hr (+%.1f/hr)', r.ups / hrs, r.pts / hrs), tip
end

-- On load, skills already ticked start counting from now.
function M.StartSaved()
    local t = info.windowSettings and info.windowSettings.craftRate
    for id in pairs(t or {}) do
        if (M.rate[id] == nil) then M.rate[id] = { start = os.time(), ups = 0, pts = 0 } end
    end
end

return M
end)()
-- ===== end Skills tab helpers =====

local function DrawSkillTable(id, names, data, isCraft, d)
    local labels = isCraft and { 'Skill', 'Level', 'Rank', 'Maxed', 'Per hour' } or { 'Skill', 'Level', 'Highest', 'Maxed', 'Per hour' }
    if (imgui.BeginTable(id, #labels, ImGuiTableFlags_RowBg)) then
        for _, l in ipairs(labels) do imgui.TableSetupColumn(l) end
        local st = info.SortHeader(id, labels)

        -- Alphabetical by default; a clicked header sorts by that column.
        local order = SortedKeys(names)
        table.sort(order, function(x, y) return names[x] < names[y] end)
        local capIdx = isCraft and 3 or 2
        local function cell(sid, i) local e = data and data[sid]; return e and e[i] end
        local function capKey(sid) local v = cell(sid, capIdx); if (v == nil) then return nil end return (v ~= 0) and 1 or 0 end
        local keys = {
            function(sid) return names[sid] end,
            function(sid) return cell(sid, 1) end,
        }
        if (isCraft) then
            keys[3] = function(sid) return cell(sid, 2) end
        else
            keys[3] = function(sid) local m = d and d.skillMax and d.skillMax[sid]; return m and tonumber(m.v) end
        end
        keys[4] = capKey
        keys[5] = function(sid) local r = info.skills.rate[sid]; return (info.skills.Tracked(sid) and r) and r.ups or nil end
        info.SortRows(order, st, keys)

        local function textTip(txt, tip)
            imgui.Text(txt)
            if (tip and imgui.IsItemHovered()) then imgui.SetTooltip(tip) end
        end
        for _, sid in ipairs(order) do
            local e = data and data[sid]
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0)
            imgui.Text(names[sid])
            imgui.TableSetColumnIndex(1)
            textTip(info.skills.LevelText(d, sid, e))
            if (isCraft) then
                imgui.TableSetColumnIndex(2)
                imgui.Text(e and CraftRanks[e[2]] or '-')
            else
                imgui.TableSetColumnIndex(2)
                local htxt, htip = info.skills.HighestText(d, sid, e)
                local m = d and d.skillMax and d.skillMax[sid]
                if (m and e and tonumber(e[1]) and tonumber(e[1]) < (tonumber(m.v) or 0)) then
                    imgui.TextColored({ 1.0, 0.8, 0.3, 1.0 }, htxt)
                    if (imgui.IsItemHovered()) then imgui.SetTooltip(htip) end
                else
                    textTip(htxt, htip)
                end
            end

            -- Capped flag is the last saved value: index 2 for combat/magic, 3 for crafts.
            imgui.TableSetColumnIndex(3) -- Maxed is the 4th column in both layouts
            if (e == nil) then
                imgui.Text('-')
            elseif ((e[capIdx] or 0) ~= 0) then
                imgui.TextColored({ 0.4, 1.0, 0.4, 1.0 }, 'Yes')
            else
                imgui.Text('No')
            end

            -- Skill-ups per hour, with a box to turn it on or off for this skill.
            imgui.TableSetColumnIndex(4)
            local on = { info.skills.Tracked(sid) }
            if (imgui.Checkbox('##rate' .. tostring(sid), on)) then info.skills.SetTracked(sid, on[1]) end
            if (imgui.IsItemHovered()) then imgui.SetTooltip('Count ' .. names[sid] .. ' skill-ups per hour') end
            imgui.SameLine()
            textTip(info.skills.RateText(sid))
        end
        imgui.EndTable()
    end
end

-- The Skills tab: Combat, Magic and Crafting skills, each in a section that opens and closes.
function info.DrawSkillsTab(d)
    info.DrawSkillsJob(d)
    imgui.TextDisabled('Per hour: tick a skill to count its skill-ups per hour (counts restart when the addon reloads).')
    local open = ImGuiTreeNodeFlags_DefaultOpen or 32
    if (imgui.CollapsingHeader('Combat skills##skcombat', open)) then
        DrawSkillTable('combat', CombatSkills, d.combat, false, d)
    end
    if (imgui.CollapsingHeader('Magic skills##skmagic', open)) then
        DrawSkillTable('magic', MagicSkills, d.magic, false, d)
    end
    if (imgui.CollapsingHeader('Crafting skills##skcraft', open)) then
        -- Clamming (HorizonXI's own skill) is listed with the crafts: ranks every 10 levels.
        local craftNames, craftData = CraftSkills, d.crafts
        if (d.clamming ~= nil and tonumber(d.clamming.skill)) then
            craftNames, craftData = {}, {}
            for k, v in pairs(CraftSkills) do craftNames[k] = v end
            for k, v in pairs(d.crafts or {}) do craftData[k] = v end
            local cs = tonumber(d.clamming.skill)
            craftNames[99] = 'Clamming'
            craftData[99] = { cs, math.min(math.floor(cs / 10), 10), 0 }
        end
        DrawSkillTable('crafts', craftNames, craftData, true, d)
        if (d.clamming == nil) then
            imgui.TextDisabled('Clamming: shows after your next clamming skill-up (or /info clamming <value>).')
        end
    end
end

local StatNames = { 'STR', 'DEX', 'VIT', 'AGI', 'INT', 'MND', 'CHR' }
local ResistNames = { 'Fire', 'Ice', 'Wind', 'Earth', 'Lightning', 'Water', 'Light', 'Dark' }

local function StatRow(label, value)
    imgui.TableNextRow()
    imgui.TableSetColumnIndex(0); imgui.Text(label)
    imgui.TableSetColumnIndex(1)
    -- "+5" parts are green and "-5" parts red (user's ask), the rest is the normal color.
    local at, first = 1, true
    local function Part(text, col)
        if (text == '') then return end
        if (not first) then imgui.SameLine(0, 0) end
        first = false
        if (col ~= nil) then imgui.PushStyleColor(ImGuiCol_Text, col) end
        imgui.TextUnformatted(text)
        if (col ~= nil) then imgui.PopStyleColor(1) end
    end
    value = tostring(value)
    while (true) do
        local a, b, sign = value:find('([%+%-])%d[%d%.,]*%%?', at)
        if (a == nil) then break end
        local before = value:sub(a - 1, a - 1)
        if (a == 1 or before == ' ' or before == '(') then
            Part(value:sub(at, a - 1))
            Part(value:sub(a, b), sign == '+' and { 0.4, 1.0, 0.4, 1 } or { 1.0, 0.4, 0.4, 1 })
        else
            Part(value:sub(at, b)) -- a range like 10-20
        end
        at = b + 1
    end
    Part(value:sub(at))
end

local function FormatNumber(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub('(%d%d%d)', '%1,'):reverse()
    return (out:gsub('^,', ''))
end

-- ===== EXP boost (Dedication) tracker =====
-- Works the same way as the Metrics addon (github.com/RaraProjects/metrics): the game does not
-- say how much bonus is left, so the item is noticed when you use it, and the bonus part of each
-- EXP / limit point message is added up until the item's cap. Item values are Metrics' values.
local DEDICATION_BUFF = 249
local DedicationItems = {
    [8191]  = { name = 'Tales', rate = 75,  max = 10000 },
    [15761] = { name = 'Chariot',     rate = 100, max = 4000 },
    [15762] = { name = 'Empress',     rate = 50,  max = 1000 },
    [15763] = { name = 'Emperor',     rate = 75,  max = 2250 },
    [15793] = { name = 'Anniversary', rate = 100, max = 3000 },
}
local ExpScrolls = { [4247] = true, [4248] = true, [4249] = true } -- scroll EXP is never boosted
local ExpMessages = { [8] = true, [253] = true, [371] = true, [372] = true }
local skipExpUntil = 0

-- EXP/hr for the bottom bar: everything gained since the streak began. A streak ends after
-- 10 minutes without a gain, or when you switch characters.
local rate = { total = 0, first = 0, last = 0, name = nil }

local function RecordExpGain(xp)
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    local now = os.time()
    if (rate.name ~= name or now - rate.last > 600) then
        rate.total, rate.first, rate.name = 0, now, name
    end
    rate.total = rate.total + xp
    rate.last = now
end

local function ExpPerHour()
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    local now = os.time()
    if (rate.name ~= name or now - rate.last > 600) then return 0 end
    return math.floor(rate.total / math.max(now - rate.first, 60) * 3600)
end
local buffMissingSince = nil
local lastBuffCheck = 0
local buffSettledAt = os.clock() + 60 -- buffs are not trusted until this time (load, login, zoning)

local function HasDedication()
    local ok, res = pcall(function()
        for _, b in pairs(AshitaCore:GetMemoryManager():GetPlayer():GetBuffs()) do
            if (b == DEDICATION_BUFF) then return true end
        end
        return false
    end)
    return ok and res == true
end

-- Reads `len` bits, least significant first, starting `pos` bits into the packet.
local function ReadBits(data, pos, len)
    local v = 0
    for i = 0, len - 1 do
        local p = pos + i
        local byte = data:byte(math.floor(p / 8) + 1) or 0
        if (math.floor(byte / 2 ^ (p % 8)) % 2 == 1) then v = v + 2 ^ i end
    end
    return v
end

-- Loads the file and returns the current character's entry and name.
local function CurrentEntry()
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return nil end
    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    return d, name
end

-- 0x028 = action (tells us which item you used), 0x02D = EXP / limit points gained.
local function OnExpBoostPacket(e)
    if (e.id == 0x00A or e.id == 0x00B) then -- zoning: give the buffs time to come back
        buffSettledAt = os.clock() + 60
        buffMissingSince = nil
        return
    end
    if ((e.id ~= 0x028 and e.id ~= 0x02D) or type(e.data) ~= 'string') then return end
    pcall(function()
        local me = AshitaCore:GetMemoryManager():GetParty():GetMemberServerId(0)
        if (e.id == 0x028) then
            if (ReadBits(e.data, 40, 32) ~= me or ReadBits(e.data, 82, 4) ~= 5) then return end -- 5 = item used
            local itemId = ReadBits(e.data, 86, 32)
            if (ExpScrolls[itemId]) then skipExpUntil = os.clock() + 5 end
            local item = DedicationItems[itemId]
            if (item == nil) then return end
            local d, name = CurrentEntry()
            if (d == nil) then return end
            d.dedication = { name = item.name, rate = item.rate, max = item.max, got = 0 }
            infoData[name] = d
            buffMissingSince = nil
            SaveInfo()
            return
        end

        if (ReadBits(e.data, 32, 32) ~= me and ReadBits(e.data, 64, 32) ~= me) then return end
        if (not ExpMessages[ReadBits(e.data, 192, 16)]) then return end
        if (os.clock() < skipExpUntil) then skipExpUntil = 0 return end
        local xp = ReadBits(e.data, 128, 32)
        RecordExpGain(xp)
        local d = CurrentEntry()
        local boost = d and d.dedication
        if (boost == nil) then return end
        local bonus = xp - math.floor(xp / (1 + boost.rate / 100))
        boost.got = math.min(boost.got + bonus, boost.max)
        SaveInfo()
    end)
end

-- The tracked item is saved in char_info.lua, so it is still there after logging off. It is only
-- forgotten when you have been fully in the world and the buff has stayed gone. Nothing is
-- forgotten at character select, while zoning, or in the first minute after logging in.
local function CheckDedicationBuff()
    if (os.clock() - lastBuffCheck < 1) then return end
    lastBuffCheck = os.clock()

    local mem = AshitaCore:GetMemoryManager()
    local ok, inWorld = pcall(function()
        return mem:GetPlayer():GetLoginStatus() == 2 and mem:GetPlayer():GetMainJobLevel() > 0
    end)
    if (not ok or not inWorld) then
        buffSettledAt = os.clock() + 60
        buffMissingSince = nil
        return
    end

    local name = mem:GetParty():GetMemberName(0)
    local d = name and infoData[name]
    if (os.clock() < buffSettledAt or d == nil or d.dedication == nil or HasDedication()) then
        buffMissingSince = nil
        return
    end
    if (buffMissingSince == nil or buffMissingSince.name ~= name) then
        buffMissingSince = { name = name, at = os.clock() }
    elseif (os.clock() - buffMissingSince.at > 30) then
        local cur = CurrentEntry()
        if (cur ~= nil and cur.dedication ~= nil) then
            cur.dedication = nil
            SaveInfo()
        end
        buffMissingSince = nil
    end
end

local DedicationShortNames = { tales = 8191, chariot = 15761, empress = 15762, emperor = 15763, anniversary = 15793 }

-- /info exp <item> <amount left> : sets the tracker by hand. /info exp clear : removes it.
function info.SetExpBoost(which, left)
    local function say(msg) print(chat.header('InfoManager'):append(chat.message(msg))) end
    which = (which or ''):lower()
    local item = DedicationItems[DedicationShortNames[which] or 0]
    local amount = tonumber(((left or ''):gsub(',', '')))
    if (which ~= 'clear' and (item == nil or amount == nil or amount < 0 or amount > item.max)) then
        if (item ~= nil) then
            say('Amount left for ' .. item.name .. ' must be from 0 to ' .. item.max .. '.')
        else
            say('Usage: /info exp <tales|chariot|empress|emperor|anniversary> <amount left>   or   /info exp clear')
        end
        return
    end
    local d, name = CurrentEntry()
    if (d == nil) then return end
    if (which == 'clear') then
        d.dedication = nil
    else
        d.dedication = { name = item.name, rate = item.rate, max = item.max, got = item.max - math.floor(amount) }
    end
    infoData[name] = d
    infoSelected = infoSelected or name
    buffMissingSince = nil
    SaveInfo()
    say(which == 'clear' and 'EXP boost tracker cleared.' or (item.name .. ' set: ' .. math.floor(amount) .. ' bonus EXP left.'))
end

-- Drawn on the Status tab under the job and level.
local function DrawExpBoost(d)
    local isMe = (infoSelected == AshitaCore:GetMemoryManager():GetParty():GetMemberName(0))
    local boost = d.dedication
    if (boost == nil) then
        if (isMe and HasDedication()) then
            imgui.TextDisabled('EXP boost active, item unknown (used while the addon was not loaded).')
            -- Pick the item to start tracking it (as if full; /info exp <item> <left> sets the amount left).
            imgui.TextDisabled('Which one is it?')
            for short, id in pairs(DedicationShortNames) do
                local it = DedicationItems[id]
                if (it ~= nil) then
                    imgui.SameLine()
                    if (imgui.SmallButton(it.name .. '##dedpick' .. short)) then info.SetExpBoost(short, tostring(it.max)) end
                end
            end
        end
        return
    end
    imgui.TextUnformatted(string.format('%s (+%d%% EXP)', boost.name, boost.rate))
    imgui.ProgressBar(boost.got / boost.max, { -1, 0 }, string.format('%s / %s bonus used, %s left',
        FormatNumber(boost.got), FormatNumber(boost.max), FormatNumber(boost.max - boost.got)))
end
-- ===== end EXP boost tracker =====

-- "WAR 30 / NIN 15" from saved job ids and levels.
-- True if the character has a sub job: one of the sub job quests is completed (see
-- info.SubUnlocked) and the game reports one set (job 0 / level 0 means none).
function info.HasSubJob(player)
    local ok, has = pcall(function()
        if (player:GetSubJob() <= 0 or player:GetSubJobLevel() <= 0) then return false end
        local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
        return info.SubUnlocked(name and infoData[name]) ~= false
    end)
    return ok and has == true
end

function info.JobText(main, mainlvl, sub, sublvl)
    local job = (JobNames[main] or '?') .. ' ' .. tostring(mainlvl or 0)
    if ((sub or 0) > 0 and (sublvl or 0) > 0) then -- no sub job: just the main job
        job = job .. ' / ' .. (JobNames[sub] or '?') .. ' ' .. tostring(sublvl or 0)
    end
    return job
end

-- The gil line under the job line: every saved character's total, or this character's gil.
-- Click it to switch between the two (saved).
function info.DrawGilLine(d)
    local wsG = info.windowSettings or {}
    if (wsG.headerGil == 'char') then
        imgui.Text(tostring(infoSelected) .. '\'s gil: ' .. FormatNumber(d.gil or 0))
    else
        local totalGil = 0
        for _, c in pairs(infoData) do totalGil = totalGil + (c.gil or 0) end
        imgui.Text('Total gil: ' .. FormatNumber(totalGil))
    end
    if (imgui.IsItemHovered()) then
        imgui.SetTooltip((wsG.headerGil == 'char') and 'Click to show the total gil of all your characters' or 'Click to show only this character\'s gil')
    end
    if (imgui.IsItemClicked(0)) then
        info.windowSettings = info.windowSettings or {}
        info.windowSettings.headerGil = (wsG.headerGil ~= 'char') and 'char' or nil
        info.SaveWindowSettings()
    end
end

-- Job, level, EXP / TNL, the gil line and the EXP boost line. Drawn above the tabs so it shows on every tab.
function info.DrawJobHeader(d)
    local s = d.status
    if (s == nil) then
        imgui.TextDisabled('No data yet. Run /info on this character.')
        info.DrawGilLine(d)
        return
    end
    local subOk = info.SubUnlocked(d) ~= false
    imgui.Text(info.JobText(s.mainjob, s.mainlvl, subOk and s.subjob or 0, s.sublvl))
    if ((s.expmax or 0) > 0) then
        imgui.SameLine()
        imgui.Text('   EXP ' .. tostring(s.exp or 0) .. '/' .. tostring(s.expmax) .. '  TNL ' .. tostring(s.expmax - (s.exp or 0)))
    end
    info.DrawGilLine(d)
    DrawExpBoost(d)
end

local function DrawStatus(d)
    local s = d.status
    if (s == nil) then
        imgui.TextDisabled('No data yet. Run /info on this character.')
        return
    end

    -- /checkparam <me> details (accuracy, evasion, etc.), shown to the right of the stats.
    local params = {}
    local cp = d.checkparam
    if (cp ~= nil and cp.lines ~= nil) then
        for _, line in ipairs(cp.lines) do
            local label, value = line:match('^(.-)%s*:%s*(.+)$')
            if (not (label ~= nil and CheckparamSkip[label:lower()])) then
                params[#params + 1] = { label = label, value = value, line = line }
            end
        end
    end

    -- Hit rates column (im_combat.lua) on the logged-in character's page.
    local nmNow = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    local combatCol = (info.DrawCombatCol ~= nil and nmNow ~= nil and infoData[nmNow] == d)
    local colFns = {}
    colFns.stats = function()
    if (imgui.BeginTable('status', 2, ImGuiTableFlags_RowBg)) then
        StatRow('HP', tostring(s.hp or 0))
        StatRow('MP', tostring(s.mp or 0))
        for i, n in ipairs(StatNames) do
            local base = (s.stats and s.stats[i]) or 0
            local mod = (s.mods and s.mods[i]) or 0
            local txt = tostring(base)
            if (mod ~= 0) then
                txt = txt .. (mod > 0 and ' +' or ' ') .. tostring(mod)
            end
            StatRow(n, txt)
        end
        StatRow('Attack', tostring(s.atk or 0))
        StatRow('Defense', tostring(s.def or 0))
        imgui.EndTable()
    end
    end
    if (#params > 0) then colFns.details = function()
        if (imgui.BeginTable('checkparam', 2, ImGuiTableFlags_RowBg)) then
            for _, p in ipairs(params) do
                if (p.label ~= nil and p.label ~= '' and p.value ~= nil) then
                    StatRow(p.label, p.value)
                else
                    StatRow(p.line, '')
                end
            end
            imgui.EndTable()
        end
    end end
    if (combatCol) then colFns.mob = function()
        local okC, errC = pcall(info.DrawCombatCol)
        if (not okC) then imgui.TextDisabled(tostring(errC)) end
    end end
    local cols = {}
    for _, k in ipairs(info.SectionOrder('Status columns')) do if (colFns[k] ~= nil) then cols[#cols + 1] = colFns[k] end end
    local fns = {}
    fns.cols = function()
        if (#cols > 0 and imgui.BeginTable('statuslayout', #cols)) then
            imgui.TableNextRow()
            for i, f in ipairs(cols) do
                imgui.TableSetColumnIndex(i - 1)
                local ok, err = pcall(f)
                if (not ok) then imgui.TextDisabled(tostring(err)) end
            end
            imgui.EndTable()
        end
    end
    fns.resist = function()
    imgui.Text('Resistances')
    imgui.Separator()
    if (imgui.BeginTable('resist', 2, ImGuiTableFlags_RowBg)) then
        for i, n in ipairs(ResistNames) do
            StatRow(n, tostring((s.resist and s.resist[i]) or 0))
        end
        imgui.EndTable()
    end
    end
    fns.share = function()
    local okShare, errShare = pcall(info.share.Draw, d)
    if (not okShare) then imgui.TextDisabled("Share error: " .. tostring(errShare)) end
    end
    if (info.DrawGearCopy ~= nil and nmNow ~= nil and infoData[nmNow] == d) then
        local okG, errG = pcall(info.DrawGearCopy)
        if (not okG) then imgui.TextDisabled(tostring(errG)) end
    end
    info.DrawSections('Status', fns)
end

-- ===== Share Status tab to chat (info.share) =====
-- A section at the bottom of the Status tab: pick which of its 3 sections to share (stats,
-- /checkparam details, resistances) and a chat channel, then click Share. Long sections are split
-- into several lines that go out 2 seconds apart. Sends only on click (HorizonXI's no-automation
-- rule); picks are saved in window_settings.lua as share = { parts, channel, tell }.
info.share = (function()
local M = { lastSend = 0, status = nil, tell = nil }
local PARTS = { { 'stats', 'Stats (HP, MP, STR..CHR, Attack, Defense)' }, { 'details', 'Details (/checkparam: accuracy, evasion...)' },
    { 'resist', 'Resistances' }, { 'mob', 'Last mob (hit and crit rates from the Status tab\'s Last mob column)' } }
local CHANNELS = { { 'Say', '/s' }, { 'Tell', '/t' }, { 'Party', '/p' }, { 'Linkshell', '/l' },
    { 'Linkshell2', '/l2' }, { 'Shout', '/sh' }, { 'Yell', '/yell' } }
local MAX_LEN = 110 -- characters per chat line
local GAP = 2       -- seconds between lines

local function Cfg()
    info.windowSettings = info.windowSettings or {}
    local c = info.windowSettings.share
    if (type(c) ~= 'table') then
        c = { parts = { stats = true }, channel = 3, tell = '' }
        info.windowSettings.share = c
    end
    c.parts = c.parts or {}
    return c
end

-- Packs "items" into lines no longer than MAX_LEN, the first line starting with `head`.
local function Pack(head, items, out)
    local line = head
    for _, it in ipairs(items) do
        local add = (line == head) and (' ' .. it) or (', ' .. it)
        if (#line + #add > MAX_LEN and line ~= head) then
            out[#out + 1] = line
            line = head .. ' ' .. it
        else
            line = line .. add
        end
    end
    if (line ~= head) then out[#out + 1] = line end
end

function M.Build(d, parts)
    local s, out = d.status, {}
    if (s == nil) then return out end
    if (parts.stats) then
        local items = { 'HP ' .. tostring(s.hp or 0), 'MP ' .. tostring(s.mp or 0) }
        for i, n in ipairs(StatNames) do
            local base = (s.stats and s.stats[i]) or 0
            local mod = (s.mods and s.mods[i]) or 0
            items[#items + 1] = n .. ' ' .. tostring(base) .. ((mod > 0) and ('+' .. mod) or (mod < 0 and tostring(mod) or ''))
        end
        items[#items + 1] = 'Atk ' .. tostring(s.atk or 0)
        items[#items + 1] = 'Def ' .. tostring(s.def or 0)
        local job = info.JobText(s.mainjob, s.mainlvl, (info.SubUnlocked(d) ~= false) and s.subjob or 0, s.sublvl)
        Pack('Stats (' .. job .. '):', items, out)
    end
    if (parts.details) then
        local items = {}
        local cp = d.checkparam
        for _, line in ipairs((cp and cp.lines) or {}) do
            local label, value = line:match('^(.-)%s*:%s*(.+)$')
            if (label ~= nil and label ~= '' and not CheckparamSkip[label:lower()]) then
                items[#items + 1] = label .. ' ' .. value
            elseif (label == nil and line ~= '') then
                items[#items + 1] = line
            end
        end
        if (#items > 0) then Pack('Details:', items, out) end
    end
    if (parts.resist) then
        local items = {}
        for i, n in ipairs(ResistNames) do items[#items + 1] = n .. ' ' .. tostring((s.resist and s.resist[i]) or 0) end
        Pack('Resist:', items, out)
    end
    if (parts.mob and info.CombatShareItems ~= nil) then
        local mob, items = info.CombatShareItems()
        if (mob ~= nil) then Pack('Last mob (' .. mob .. '):', items, out) end
    end
    return out
end

function M.Send(d)
    if (os.clock() < M.lastSend) then M.status = 'Wait a moment before sending again.'; return end
    local c = Cfg()
    local ch = CHANNELS[tonumber(c.channel) or 3] or CHANNELS[3]
    local prefix = ch[2]
    if (ch[1] == 'Tell') then
        local who = tostring(c.tell or ''):gsub('%s', '')
        if (who == '') then M.status = 'Type a name to send the tell to.'; return end
        prefix = '/t ' .. who
    end
    local lines = M.Build(d, c.parts)
    if (#lines == 0) then M.status = 'Tick at least one section (Details needs /checkparam data, Last mob needs a fight first).'; return end
    for i, l in ipairs(lines) do
        local cmd = prefix .. ' ' .. l
        if (i == 1) then
            AshitaCore:GetChatManager():QueueCommand(1, cmd)
        else
            info.After((i - 1) * GAP, function() AshitaCore:GetChatManager():QueueCommand(1, cmd) end)
        end
    end
    M.lastSend = os.clock() + (#lines - 1) * GAP + 3
    M.status = 'Sent ' .. #lines .. ' line' .. (#lines > 1 and ('s, ' .. GAP .. 's apart,') or '') .. ' to ' .. ch[1] .. ' at ' .. os.date('%H:%M:%S')
end

function M.Draw(d)
    imgui.Spacing()
    if (not imgui.CollapsingHeader('Share to chat##statusshare')) then return end
    local c = Cfg()
    local mine = (d == infoData[AshitaCore:GetMemoryManager():GetParty():GetMemberName(0) or ''])
    imgui.Text('Sections:')
    for _, p in ipairs(PARTS) do
        imgui.SameLine()
        local v = { c.parts[p[1]] == true }
        local nm = ({ stats = 'Stats', details = 'Details', resist = 'Resistances', mob = 'Last mob' })[p[1]]
        if (imgui.Checkbox(nm .. '##sharepart' .. p[1], v)) then
            c.parts[p[1]] = v[1] or nil
            info.SaveWindowSettings()
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip(p[2]) end
    end
    imgui.Text('Channel:')
    imgui.SameLine()
    imgui.PushItemWidth(info.Px(120))
    local cur = tonumber(c.channel) or 3
    if (imgui.BeginCombo('##sharechan', (CHANNELS[cur] or CHANNELS[3])[1])) then
        for _, p in ipairs(info.ABC(CHANNELS)) do local i, ch = p[1], p[2]
            if (imgui.Selectable(ch[1], i == cur)) then c.channel = i; info.SaveWindowSettings() end
        end
        imgui.EndCombo()
    end
    imgui.PopItemWidth()
    if ((CHANNELS[cur] or {})[1] == 'Tell') then
        imgui.SameLine()
        M.tell = M.tell or { tostring(c.tell or '') }
        imgui.PushItemWidth(info.Px(140))
        if (imgui.InputText('Name##sharetell', M.tell, 32)) then c.tell = M.tell[1]; info.SaveWindowSettings() end
        imgui.PopItemWidth()
    end
    local lines = M.Build(d, c.parts)
    imgui.TextDisabled('Preview (' .. #lines .. ' line' .. (#lines == 1 and '' or 's') .. '):')
    for _, l in ipairs(lines) do imgui.TextWrapped(l) end
    if (imgui.Button('Share##statusshare')) then M.Send(d) end
    if (imgui.IsItemHovered()) then imgui.SetTooltip('Sends once per click. Several lines go out ' .. GAP .. ' seconds apart.') end
    if (not mine) then
        imgui.SameLine()
        imgui.TextDisabled('(sharing the character picked above, not the one logged in)')
    end
    if (M.status) then imgui.TextDisabled(M.status) end
end

return M
end)()
-- ===== end Share Status tab =====

-- What kind of currency a name is, and the kind's color (Currencies tab).
function info.CurrencyKind(label)
    if (label == 'Gil') then return 'Gil', { 1.0, 0.85, 0.4, 1 } end
    if (label:find('Conquest', 1, true)) then
        if (label:find('Bastok', 1, true)) then return 'Conquest', { 0.5, 0.7, 1.0, 1 } end
        if (label:find('Windurst', 1, true)) then return 'Conquest', { 0.5, 0.95, 0.5, 1 } end
        return 'Conquest', { 1.0, 0.5, 0.5, 1 }
    end
    if (label:find('Guild Points', 1, true)) then return 'Guild', { 0.95, 0.7, 0.45, 1 } end
    if (label:find('Seal', 1, true) or label:find('Crests', 1, true)) then return 'Seals', { 0.8, 0.65, 1.0, 1 } end
    if (label:find('Imperial', 1, true) or label:find('Assault', 1, true) or label == 'Nyzul Tokens' or label == 'Zeni') then return 'Aht Urhgan', { 0.45, 0.9, 0.85, 1 } end
    if (label:find('Synergy', 1, true) or label == 'Cinders') then return 'Synergy', nil end
    if (label:find('Crystals', 1, true)) then return 'Crystals', nil end
    if (label:find(' Stones', 1, true) and label ~= 'Traverser Stones') then return 'Stones', nil end
    if (label:find('Spheres Set', 1, true) or label:find('^MC%-')) then return 'Mog Garden', nil end
    if (label:find('Rem\'s Tale', 1, true) or label:find(' Plans', 1, true)) then return 'Armor upgrades', nil end
    return 'Other', nil
end

-- True for items an NPC stores for you (Shami's seals and crests, ...). Points such as Imperial
-- Standing or Conquest Points are only a balance: the Stored column stays '-' for them (user's ask).
local StoredKinds = { Seals = true, Crystals = true, Stones = true, ['Armor upgrades'] = true }
function info.CurrencyIsStored(label, kind)
    return StoredKinds[kind] == true or label == 'Ancient Beastcoins' or label:find('^Wizened ') ~= nil
        or label:find('opt Wings', 1, true) ~= nil or label:find('A.M.A.N. Vouchers', 1, true) ~= nil
end

-- A character's currency amounts by name. Decoded again from the saved raw packets, so newly added
-- layout entries show immediately, without having to reopen the Currencies menu in game.
function info.CurrencyValues(d)
    local cur, raw, values = d.currencies or {}, d.currencyRaw or {}, {}
    for _, key in ipairs({ 'c1', 'c2' }) do
        for label, v in pairs(cur[key] or {}) do values[label] = v end
    end
    for key, lay in pairs({ c1 = Currencies1, c2 = Currencies2 }) do
        local hex = raw[key]
        if (hex) then
            pcall(function()
                local bin = hex:gsub('%x%x', function(h) return string.char(tonumber(h, 16)) end)
                for _, f in ipairs(lay) do
                    local v = info.ReadCurrency(f, bin)
                    if (v ~= nil) then values[f[3]] = v end
                end
            end)
        end
    end
    return values
end

-- Item ids of the stored currencies (from Windower's public resource data).
info.StoredItemIds = (function()
    local t = {
        ['Beastmen\'s Seals'] = 1126, ['Kindred\'s Seals'] = 1127, ['Kindred\'s Crests'] = 2955,
        ['High Kindred\'s Crests'] = 2956, ['Sacred Kindred\'s Crests'] = 2957, ['Ancient Beastcoins'] = 1875,
        ['Lebondopt Wings'] = 4036, ['Pulchridopt Wings'] = 3950, ['Mellidopt Wings'] = 9050,
        ['Copper A.M.A.N. Vouchers'] = 8711, ['Silver A.M.A.N. Vouchers'] = 9277,
        ['Pellucid Stones'] = 9210, ['Fern Stones'] = 9211, ['Taupe Stones'] = 9212,
    }
    for i, n in ipairs({ 'Fire', 'Ice', 'Wind', 'Earth', 'Lightning', 'Water', 'Light', 'Dark' }) do t[n .. ' Crystals'] = 4095 + i end
    for i, n in ipairs({ 'Bloodshed', 'Umbrage', 'Ritualistic', 'Tutelary', 'Primacy' }) do t[n .. ' Plans'] = 3879 + i end
    for i = 1, 10 do t['Rem\'s Tale Chapter ' .. i] = 4063 + i end
    for n, id in pairs({ Wailing = 3951, Ghastly = 3954, Verdigris = 4033, Snowslit = 8930, Leafslit = 8933, Duskslit = 8936,
        Snowtip = 8939, Leaftip = 8942, Dusktip = 8945, Snowdim = 8948, Leafdim = 8951, Duskdim = 8954,
        Snoworb = 8957, Leaforb = 8960, Duskorb = 8963 }) do
        t[n .. ' Stones'], t[n .. ' Stones +1'], t[n .. ' Stones +2'] = id, id + 1, id + 2
    end
    return t
end)()

-- For Items > Owned: what NPCs store for this character, as { location, id, count, name }. As current
-- as the last time the game's Currencies menus were opened. An item without a known id gets id 0.
info.STORED_PLACE = 'Stored (NPC)'
function info.StoredItems(name)
    local d, out = infoData[name], {}
    if (type(d) ~= 'table') then return out end
    for label, count in pairs(info.CurrencyValues(d)) do
        if (count > 0 and info.CurrencyIsStored(label, (info.CurrencyKind(label)))) then
            local id, itemName = info.StoredItemIds[label] or 0, nil
            if (id ~= 0) then
                pcall(function() itemName = AshitaCore:GetResourceManager():GetItemById(id).Name[1] end)
            end
            out[#out + 1] = { location = info.STORED_PLACE, id = id, count = count, name = itemName or label }
        end
    end
    return out
end

-- Draws the currency table: gil first, then every currency (the ones at 0 only when asked for).
-- Returns how many currencies aren't 0.
local function DrawCurrencyTable(id, layout, values, extra, gil, zeros)
    local shown, rows = 0, {}
    local function Add(name, stored, inBags)
        local kind, col = info.CurrencyKind(name)
        rows[#rows + 1] = { name = name, stored = info.CurrencyIsStored(name, kind) and stored or nil, bags = inBags, total = stored + inBags, kind = kind, col = col }
    end
    if (gil ~= nil) then Add('Gil', gil, 0) end
    for _, f in ipairs(layout) do
        local stored, inBags = values and values[f[3]] or 0, extra and extra[f[3]] or 0
        if (stored + inBags ~= 0) then shown = shown + 1 end
        if (zeros or stored + inBags ~= 0) then Add(f[3], stored, inBags) end
    end
    local cols = { 'Currency', 'Amount', 'Stored', 'In bags', 'Kind' }
    if (#rows == 0) then info.EmptyTable(id, id, cols); return shown end
    -- The name column is as wide as the longest name, so the amounts are right next to it.
    local w = { info.Px(180), info.Px(80), info.Px(70), info.Px(70) }
    if (info.C) then
        info.C.HoverTable(id) -- the row under the mouse lights up
        for _, f in ipairs(layout) do w[1] = math.max(w[1], info.C.TextW(f[3]) + info.Px(12)) end
        for _, r in ipairs(rows) do w[2] = math.max(w[2], info.C.TextW(FormatNumber(r.total)) + info.Px(16)) end
    end
    if (imgui.BeginTable(id, #cols, bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders), { 0, -info.Px(22) })) then
        imgui.TableSetupScrollFreeze(0, 1)
        for i, c in ipairs(cols) do
            if (w[i] ~= nil) then imgui.TableSetupColumn(c, ImGuiTableColumnFlags_WidthFixed or 16, w[i])
            else imgui.TableSetupColumn(c, ImGuiTableColumnFlags_WidthStretch or 8) end
        end
        info.SortRows(rows, info.SortHeader(id, cols), { function(r) return r.name end, function(r) return r.total end,
            function(r) return r.stored end, function(r) return r.bags end, function(r) return r.kind end })
        for _, r in ipairs(rows) do
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0)
            if (r.col ~= nil) then imgui.TextColored(r.col, r.name) else imgui.Text(r.name) end
            imgui.TableSetColumnIndex(1)
            if (r.total == 0) then imgui.TextDisabled('0') else imgui.Text(FormatNumber(r.total)) end
            if (r.kind ~= 'Gil') then
                imgui.TableSetColumnIndex(2)
                if ((r.stored or 0) == 0) then imgui.TextDisabled('-') else imgui.Text(FormatNumber(r.stored)) end
                imgui.TableSetColumnIndex(3)
                if (r.bags == 0) then imgui.TextDisabled('-') else imgui.Text(FormatNumber(r.bags)) end
            end
            imgui.TableSetColumnIndex(4); imgui.TextDisabled(r.kind)
        end
        imgui.EndTable()
    end
    return shown
end

local function DrawCurrencies(d)
    local raw = d.currencyRaw or {}

    local bags = d.bagSeals or {}

    -- Currencies 1 and Currencies 2 are shown together in one list, gil last.
    local layout, values = {}, info.CurrencyValues(d)
    for _, f in ipairs(Currencies1) do layout[#layout + 1] = f end
    for _, f in ipairs(Currencies2) do layout[#layout + 1] = f end

    local hasData = (raw.c1 ~= nil or raw.c2 ~= nil or next(bags) ~= nil)
    if (not hasData) then
        imgui.TextDisabled('No data yet. Open Main Menu > Status > Currencies and Currencies 2 on this character.')
    else
        if (raw.c1 == nil) then
            imgui.TextDisabled('Currencies menu not opened yet: showing bag items only.')
        end
    end

    local zv = { info.curZeros == true }
    if (imgui.Checkbox('Also show the ones at 0##curzero', zv)) then info.curZeros = zv[1] end
    if (info.curZeros and raw.c2 == nil) then
        imgui.SameLine(); imgui.TextDisabled('(open the Currencies 2 menu in game once to fill in that part)')
    end
    local shown = DrawCurrencyTable('cur3', layout, values, bags, d.gil, info.curZeros)
    if (hasData and shown == 0) then
        imgui.TextDisabled('Every currency is 0.')
    end

end

local NationNames = { [0] = 'San d\'Oria', [1] = 'Bastok', [2] = 'Windurst' }

local function DrawRank(d)
    local FAME_WHERE = {
        sandoria = 'Namonutice, Southern San d\'Oria (K-6), in the Lion Springs Tavern',
        bastok = 'Flaco, Port Bastok (E-6), in front of the Steaming Sheep Restaurant',
        windurst = 'Zabirego-Hajigo, Windurst Waters North (F-10), in the Timbre Timbers Tavern',
        jeuno = 'Mendi, Lower Jeuno (H-8), across from Waag-Deeg\'s Magic Shop',
        norg = 'Vaultimand, Norg (H-8)',
    }
    local fns = {}
    fns.rank = function()
    local r = d.rank
    -- Settings button: set nation, rank and rank points by hand (the game's numbers replace them
    -- the next time /info reads them).
    if (imgui.SmallButton('Settings##ranksettings')) then imgui.OpenPopup('##rankset') end
    if (imgui.BeginPopup('##rankset')) then
        d.rank = d.rank or { rank = 0, points = 0 }
        local rr = d.rank
        local changed = false
        imgui.Text('Nation'); imgui.SameLine(info.Px(110)); imgui.SetNextItemWidth(info.Px(160))
        if (imgui.BeginCombo('##ranknation', NationNames[rr.nation] or 'Unknown')) then
            for i = 0, 2 do
                if (imgui.Selectable(NationNames[i] .. '##rn' .. i, rr.nation == i)) then rr.nation = i; changed = true end
            end
            imgui.EndCombo()
        end
        imgui.Text('Rank'); imgui.SameLine(info.Px(110)); imgui.SetNextItemWidth(info.Px(160))
        local rv = { tonumber(rr.rank) or 0 }
        if (imgui.InputInt('##rankrank', rv)) then rr.rank = math.max(0, math.min(10, rv[1])); changed = true end
        imgui.Text('Rank points'); imgui.SameLine(info.Px(110)); imgui.SetNextItemWidth(info.Px(160))
        local pv = { tonumber(rr.points) or 0 }
        if (imgui.InputInt('##rankpoints', pv, 100, 1000)) then rr.points = math.max(0, pv[1]); changed = true end
        if (changed) then rr.src = 'manual'; rr.updated = os.time(); SaveInfo() end
        imgui.TextDisabled('The game\'s own numbers replace these the next time /info reads them.')
        imgui.EndPopup()
    end
    r = d.rank
    if (r == nil or (r.rank or 0) == 0) then
        imgui.SameLine(); imgui.TextDisabled('No rank data yet. Run /info on this character.')
    else
        -- Each nation in its own color, the rank as a 1-10 bar (user's ask: pretty up the Rank tab).
        local NATION_COLOR = { [0] = { 1.0, 0.45, 0.45, 1 }, [1] = { 0.5, 0.7, 1.0, 1 }, [2] = { 0.5, 0.95, 0.5, 1 } }
        imgui.Text('Nation and rank')
        imgui.Separator()
        local flags = bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_BordersInnerH or 0, ImGuiTableFlags_SizingFixedFit or 0x2000)
        if (imgui.BeginTable('rankp', 2, flags)) then
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0); imgui.Text('Nation')
            imgui.TableSetColumnIndex(1)
            imgui.TextColored(NATION_COLOR[r.nation] or { 1, 1, 1, 1 }, NationNames[r.nation] or ('Unknown (' .. tostring(r.nation) .. ')'))
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0); imgui.Text('Rank')
            imgui.TableSetColumnIndex(1)
            imgui.ProgressBar(math.min((tonumber(r.rank) or 0) / 10, 1), { 160, 0 }, tostring(r.rank) .. ' / 10')
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0); imgui.Text('Rank points')
            imgui.TableSetColumnIndex(1); imgui.Text(FormatNumber(tonumber(r.points) or 0))
            imgui.EndTable()
        end
    end
    end
    fns.fame = function()
    imgui.Text('Reputation')
    imgui.SameLine()
    local fame = d.fame or {}
    -- Settings button: the levels you type in by hand.
    if (imgui.SmallButton('Settings##famesettings')) then imgui.OpenPopup('##fameset') end
    if (imgui.BeginPopup('##fameset')) then
        for _, key in ipairs(FameOrder) do
            local f = fame[key]
            imgui.Text(FameRegions[key]); imgui.SameLine(info.Px(260)); imgui.SetNextItemWidth(info.Px(95))
            local v = { (f and f.level) or 0 }
            if (imgui.InputInt('##fame' .. key, v)) then
                local lvl = math.max(0, math.min(9, v[1]))
                d.fame = d.fame or {}
                d.fame[key] = (lvl > 0) and { level = lvl, updated = os.time(), src = 'manual' } or nil
                fame = d.fame
                fameSeen[key] = nil
                SaveInfo()
            end
        end
        imgui.TextDisabled('Type a level you know (0 = unknown). The fame NPC or a fame achievement in chat updates it.')
        imgui.EndPopup()
    end
    imgui.Separator()
    -- Type a level you already know; talking to the fame NPC or a fame achievement line replaces it.
    if (imgui.BeginTable('famep', 2, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_BordersInnerH or 0, ImGuiTableFlags_SizingFixedFit or 0x2000))) then
        imgui.TableSetupColumn('Area')
        imgui.TableSetupColumn('Level')
        local keys = {}
        for i, key in ipairs(FameOrder) do keys[i] = key end
        info.SortRows(keys, info.SortHeader('famep', { 'Area', 'Level' }), { function(k) return FameRegions[k] end,
            function(k) return fame[k] and fame[k].level or 0 end })
        for _, key in ipairs(keys) do
            local f = fame[key]
            imgui.TableNextRow()
            imgui.TableNextColumn(); imgui.Text(FameRegions[key])
            -- Hover: who to talk to for this reputation, and where (HorizonXI wiki NPC pages).
            if (imgui.IsItemHovered() and FAME_WHERE[key]) then imgui.SetTooltip('Check it with ' .. FAME_WHERE[key]) end
            -- A small bar for the level (fame goes up to 9).
            imgui.TableNextColumn()
            local lv = (f and f.level) or 0
            if (lv > 0) then imgui.ProgressBar(lv / 9, { 110, 0 }, lv .. ' / 9') else imgui.TextDisabled('unknown') end
            -- Hover the bar: where the level came from.
            if (f ~= nil and imgui.IsItemHovered()) then
                local from = (f.src == 'manual') and 'typed in' or ((f.src == 'achievement') and 'achievement (at least)' or 'fame NPC')
                imgui.SetTooltip('From: ' .. from .. (f.updated and (', ' .. os.date('%Y-%m-%d', f.updated)) or ''))
            end
        end
        imgui.EndTable()
    end
    if (next(fame) == nil) then
        imgui.TextDisabled('Talk to each city\'s reputation NPC to record it (hover an area for who and where).')
    end
    end
    info.DrawSections('Rank', fns)
end

local function DrawWarps(d)
    d.warps = d.warps or {}
    local warps = d.warps
    -- Owned can be ticked here (same as /crystal and /outpost), one at a time or All / None.
    -- Clicking anywhere on a row (or its checkbox) ticks / unticks it. The row's Selectable spans
    -- every column, so it and the checkbox can both see one click: toggle once per frame.
    local function Toggle(t, key)
        t[key] = (not t[key]) or nil
        SaveInfo()
    end
    local function Owned(t, key, id, rowClicked)
        local v = { t[key] == true }
        local boxClicked = imgui.Checkbox('##own' .. id, v)
        if (rowClicked or boxClicked) then Toggle(t, key) end
    end
    local fns = {}
    fns.tele = function()
    imgui.Text('Teleports')
    imgui.SameLine()
    if (imgui.SmallButton('All##warpall')) then for _, c in ipairs(GateCrystals) do warps[c.key] = true end; SaveInfo() end
    imgui.SameLine()
    if (imgui.SmallButton('None##warpnone')) then for _, c in ipairs(GateCrystals) do warps[c.key] = nil end; SaveInfo() end
    imgui.SameLine()
    imgui.TextDisabled('(ticked for you when you get the gate crystal key item)')
    if (imgui.BeginTable('warps', 3, ImGuiTableFlags_RowBg)) then
        imgui.TableSetupColumn('Name')
        imgui.TableSetupColumn('Level')
        imgui.TableSetupColumn('Owned')
        local st = info.SortHeader('warps', { 'Name', 'Level', 'Owned' })
        local list = {}
        for i, c in ipairs(GateCrystals) do list[i] = c end
        info.SortRows(list, st, {
            function(c) return c.label end,
            function(c) return c.level end,
            function(c) return warps[c.key] == true end,
        })
        for _, c in ipairs(list) do
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0)
            -- A Selectable that spans every column: the whole row is clickable and shows the tooltip.
            local rowClicked = imgui.Selectable(c.label .. '##wrow' .. c.key, false, bit.bor(ImGuiSelectableFlags_SpanAllColumns or 2, ImGuiSelectableFlags_AllowItemOverlap or 16))
            if (imgui.IsItemHovered()) then imgui.SetTooltip((c.tip and (c.tip .. '\n') or '') .. 'Click the row to tick or untick Owned') end
            imgui.TableSetColumnIndex(1); imgui.Text(tostring(c.level))
            imgui.TableSetColumnIndex(2); Owned(warps, c.key, 'w' .. c.key, rowClicked)
        end
        imgui.EndTable()
    end
    end
    fns.outpost = function()
    imgui.Text('Outpost Warps')
    imgui.SameLine()
    d.outposts = d.outposts or {}
    local outposts = d.outposts
    if (imgui.SmallButton('All##opall')) then for _, o in ipairs(OutpostRegions) do outposts[o.key] = true end; SaveInfo() end
    imgui.SameLine()
    if (imgui.SmallButton('None##opnone')) then for _, o in ipairs(OutpostRegions) do outposts[o.key] = nil end; SaveInfo() end
    imgui.SameLine()
    imgui.TextDisabled('(rank 3 is needed to use outpost warps from Jeuno)')
    imgui.TextDisabled('Ticked for you when you deliver supplies, and set from the game when you talk to a gate guard of your nation.')
    imgui.Separator()
    if (imgui.BeginTable('outposts', 5, ImGuiTableFlags_RowBg)) then
        imgui.TableSetupColumn('Region')
        imgui.TableSetupColumn('Zone')
        imgui.TableSetupColumn('Control')
        imgui.TableSetupColumn('Level')
        imgui.TableSetupColumn('Owned')
        local st = info.SortHeader('outposts', { 'Region', 'Zone', 'Control', 'Level', 'Owned' })
        local list = {}
        for i, o in ipairs(OutpostRegions) do list[i] = o end
        info.SortRows(list, st, {
            function(o) return o.region end,
            function(o) return o.zone end,
            function(o) local w = conquest.owners[o.key]; return w and (ControlNames[w] or tostring(w)) end,
            function(o) return tonumber(tostring(o.level or ''):match('%d+')) end,
            function(o) return outposts[o.key] == true end,
        })
        for _, o in ipairs(list) do
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0)
            local rowClicked = imgui.Selectable(o.region .. '##orow' .. o.key, false, bit.bor(ImGuiSelectableFlags_SpanAllColumns or 2, ImGuiSelectableFlags_AllowItemOverlap or 16))
            if (imgui.IsItemHovered()) then imgui.SetTooltip((o.tip and (o.tip .. '\n') or '') .. 'Click the row to tick or untick Owned') end
            imgui.TableSetColumnIndex(1); imgui.Text(o.zone)
            imgui.TableSetColumnIndex(2)
            local owner = conquest.owners[o.key]
            if (owner == nil) then
                imgui.TextDisabled('?')
            else
                imgui.Text(ControlNames[owner] or ('Unknown (' .. owner .. ')'))
            end
            imgui.TableSetColumnIndex(3); imgui.Text(o.level or '-')
            imgui.TableSetColumnIndex(4); Owned(outposts, o.key, 'o' .. o.key, rowClicked)
        end
        imgui.EndTable()
    end
    if (next(conquest.owners) == nil) then
        imgui.TextDisabled('Control unknown. Open the map and choose Region Info.')
    elseif (os.time() >= ResetAvailableAt({ weekly = true }, conquest.updated)) then
        imgui.TextDisabled('Control is from before the last tally. Open Region Info to update it.')
    end
    end
    info.DrawSections('Warps', fns)
end

local function DrawResets(d)
    local resets = d.resets or {}
    local rows = 0
    -- Entries are recorded automatically (key items, chat). Each row has Clear for one added by mistake
    -- (only on the logged-in character's page, since clearing works on that character).
    local nmR = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    local mineR = (nmR ~= nil and nmR ~= '' and infoData[nmR] == d)
    local fns = {}
    fns.list = function()
    local keys = {}
    for _, key in ipairs(ResetOrder) do if (resets[key] ~= nil and ResetEvents[key] ~= nil) then keys[#keys + 1] = key end end
    if (#keys == 0) then info.EmptyTable('resets', 'resets', { 'Event', 'Available', '' })
    elseif (imgui.BeginTable('resets', 3, ImGuiTableFlags_RowBg)) then
        imgui.TableSetupColumn('Event')
        imgui.TableSetupColumn('Available')
        imgui.TableSetupColumn('')
        info.SortRows(keys, info.SortHeader('resets', { 'Event', 'Available', '' }), { function(k) return ResetEvents[k].label end,
            function(k) return ResetAvailableAt(ResetEvents[k], resets[k]) end })
        for _, key in ipairs(keys) do
            local ts = resets[key]
            local def = ResetEvents[key]
            if (ts ~= nil and def ~= nil) then
                rows = rows + 1
                local stamp = os.date('%m/%d/%Y %I:%M%p', ts):gsub(' 0(%d:)', ' %1')
                local availableAt = ResetAvailableAt(def, ts)
                local ready = os.time() >= availableAt or (key == 'eco' and d.eco ~= nil and d.eco.ready == true)
                imgui.TableNextRow()
                if (d.resetsHand ~= nil and d.resetsHand[key] == ts) then stamp = 'added by hand' end
                imgui.TableSetColumnIndex(0); imgui.Text(def.label .. ' - ' .. stamp)
                imgui.TableSetColumnIndex(1)
                if (ready) then
                    imgui.TextColored({ 0.4, 1.0, 0.4, 1.0 }, 'Yes')
                else
                    imgui.Text('No')
                end
                imgui.TableSetColumnIndex(2)
                if (mineR) then
                    if (imgui.SmallButton('Clear##rsclr' .. key)) then info.ClearReset(key) end
                    if (imgui.IsItemHovered()) then imgui.SetTooltip('Removes this entry (if it was added by mistake).') end
                end
            end
        end
        imgui.EndTable()
    end
    if (rows == 0) then
        imgui.TextDisabled('Nothing recorded yet. Type /testyourmite, /pullingthestrings, /pullingtheplug, /ecobastok, /ecosandoria, /ecowindurst or /highwind when you do one.')
    end
    end
    fns.eco = function()


    -- Eco Warrior nations: bright = still to do, dark = done. The moment all three are recorded
    -- they all turn bright again.
    local done = (d.eco and d.eco.done) or {}
    if (EcoAllDone(done)) then done = {} end
    imgui.Text('Eco Warrior Nations')
    imgui.Separator()
    for _, n in ipairs(EcoOrder) do
        if (done[n]) then
            imgui.TextDisabled(EcoNames[n])
            imgui.SameLine(info.Px(120))
            imgui.TextDisabled(EcoNotes[n])
            imgui.SameLine(info.Px(250))
            imgui.TextDisabled(EcoSneak[n])
        else
            imgui.Text(EcoNames[n])
            imgui.SameLine(info.Px(120))
            imgui.Text(EcoNotes[n])
            imgui.SameLine(info.Px(250))
            imgui.Text(EcoSneak[n])
        end
        -- Yell for a party for this nation: {Summoner} {Looking for Party} Eco <nation> {/tell}
        -- ({...} are sent as auto-translate phrases).
        imgui.SameLine(info.Px(400))
        -- First click asks what you are: Summoner, Puller or both; that goes at the front of the yell.
        if (imgui.SmallButton('Yell LFP##ecoyell' .. n)) then imgui.OpenPopup('ecoyellpop' .. n) end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Yells: <{Summoner} / {Fisherman} / {Summoner} or {Fisherman}> {Looking for Party} Eco {' .. EcoNames[n] .. '} {/tell}\nClick to pick which.') end
        if (imgui.BeginPopup('ecoyellpop' .. n)) then
            imgui.TextDisabled('Yell that you are a...')
            for _, role in ipairs({ { 'Summoner', '{Summoner}' }, { 'Puller', '{Fisherman}' }, { 'Summoner or Puller', '{Summoner} or {Fisherman}' } }) do
                if (imgui.Selectable(role[1] .. '##ecorole' .. n .. role[1])) then
                    if (os.clock() - (info.ecoYellAt or -10) >= 3) then
                        info.ecoYellAt = os.clock()
                        local msg = info.autotrans.Convert(role[2] .. ' {Looking for Party} Eco {' .. EcoNames[n] .. '} {/tell}')
                        AshitaCore:GetChatManager():QueueCommand(1, '/yell ' .. msg)
                    end
                end
                if (imgui.IsItemHovered()) then imgui.SetTooltip('Yells: ' .. role[2] .. ' {Looking for Party} Eco {' .. EcoNames[n] .. '} {/tell}') end
            end
            imgui.EndPopup()
        end
    end
    end
    fns.enm = function() if (info.DrawEnmStatus ~= nil) then info.DrawEnmStatus() end end
    fns.hw = function() if (info.DrawResetsExtra ~= nil) then info.DrawResetsExtra(d) end end
    info.DrawSections('Resets', fns)
end

-- Records the time an event was done for the current character.
-- /eco reset : keeps the Eco Warrior line and its date but shows it as available again.
-- The nation list is not changed.
function info.MakeEcoAvailable()
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return end
    LoadInfo()
    local d = infoData[name]
    if (d == nil or d.resets == nil or d.resets.eco == nil) then
        print(chat.header('InfoManager'):append(chat.message('Eco Warrior has no entry to reset.')))
        return
    end
    d.eco = d.eco or { done = {} }
    d.eco.ready = true
    SaveInfo()
    print(chat.header('InfoManager'):append(chat.message('Eco Warrior is marked available again.')))
end

-- Lists an ENM as available now on the Resets tab (clicking its key item there): for one cleared by
-- mistake. The row says "added by hand" instead of a done date.
function info.ReadyReset(key)
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    local def = ResetEvents[key]
    if (name == nil or name == '' or def == nil) then return end
    LoadInfo()
    local d = infoData[name]
    if (d == nil) then return end
    d.resets = d.resets or {}
    local ts = os.time() - (def.days or 0) * 86400 - 60
    d.resets[key] = ts
    d.resetsHand = d.resetsHand or {}
    d.resetsHand[key] = ts
    SaveInfo()
    if (info.SaveResetStore ~= nil) then pcall(info.SaveResetStore) end
end

-- /<command> reset : removes the entry from the Resets tab for the current character.
-- For Eco Warrior, `nation` is the one whose command was typed; it turns bright again.
function info.ClearReset(key, nation)
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return end
    LoadInfo()
    local d = infoData[name]
    local def = ResetEvents[key]
    if (nation ~= nil) then
        if (d == nil or d.eco == nil or not d.eco.done[nation]) then
            -- An entry saved by the old /eco command has no nation, so any eco reset clears it.
            if (d == nil or d.resets == nil or d.resets[key] == nil or d.eco ~= nil) then
                print(chat.header('InfoManager'):append(chat.message(def.label .. ' (' .. EcoNames[nation] .. ') has no entry to clear.')))
                return
            end
            d.resets[key] = nil
        else
            d.eco.done[nation] = nil
            -- Only drop the timer if this nation is the one that started it.
            if (d.eco.last == nation) then
                d.eco.last = nil
                if (d.resets ~= nil) then d.resets[key] = nil end
            end
        end
    else
        if (d == nil or d.resets == nil or d.resets[key] == nil) then
            print(chat.header('InfoManager'):append(chat.message(def.label .. ' has no entry to clear.')))
            return
        end
        d.resets[key] = nil
    end
    SaveInfo()
    print(chat.header('InfoManager'):append(chat.message(def.label .. ' entry cleared.')))
end

-- Eeko-Weeko (Windurst) tells you which consulates you've helped this week ("...coming from the
-- direction of the Windurst Consulate and Bastok Consulate."). `done` = { nation = true } from that
-- line: the nation list is set to match, and the Eco timer is stamped if it wasn't running.
function info.EcoSync(done)
    if (not info.settings.Tab('Resets')) then return end
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '' or next(done) == nil) then return end
    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    d.resets = d.resets or {}
    d.eco = d.eco or { done = {} }
    local same = true
    for _, n in ipairs(EcoOrder) do
        if ((d.eco.done[n] == true) ~= (done[n] == true)) then same = false end
    end
    local old = d.resets.eco
    local running = old ~= nil and os.time() < ResetAvailableAt(ResetEvents.eco, old) and not d.eco.ready
    if (same and running) then return end
    d.eco.done = {}
    local list = {}
    for _, n in ipairs(EcoOrder) do
        if (done[n]) then d.eco.done[n] = true; list[#list + 1] = EcoNames[n] end
    end
    if (d.eco.last == nil or not done[d.eco.last]) then
        for _, n in ipairs(EcoOrder) do if (done[n]) then d.eco.last = n end end
    end
    d.eco.ready = nil
    if (not running) then d.resets.eco = os.time() end
    infoData[name] = d
    SaveInfo()
    print(chat.header('InfoManager'):append(chat.message('Eco Warrior updated from Eeko-Weeko: done ' .. table.concat(list, ', ') .. '.')))
end

local lastResetCmd = 0
function info.RecordReset(key, force, nation)
    if (not info.settings.Tab('Resets')) then -- Resets tab turned off: nothing is recorded
        if (not force) then print(chat.header('InfoManager'):append(chat.message('The Resets tab is turned off, so resets are not recorded.'))) end
        return
    end
    -- Ignore a second identical command arriving within 0.4s (the same double-fire /info guards against).
    local now = os.clock()
    if (now - lastResetCmd < 0.4) then return end
    lastResetCmd = now

    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return end
    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    d.resets = d.resets or {}

    -- An entry that is still on cooldown is never overwritten or removed by typing the command again.
    -- Use "/<command> now" to deliberately re-stamp it with the current time.
    local def0 = ResetEvents[key]
    local old = d.resets[key]
    local madeReady = (key == 'eco' and d.eco ~= nil and d.eco.ready == true)
    if (old ~= nil and not force and not madeReady and os.time() < ResetAvailableAt(def0, old)) then
        local left = ResetAvailableAt(def0, old) - os.time()
        print(chat.header('InfoManager'):append(chat.message(def0.label .. ' is already recorded. Available in ' .. math.floor(left / 3600) .. 'h. Use /' .. (nation and ('eco' .. nation) or key) .. ' now to re-stamp it.')))
        return
    end
    if (nation ~= nil) then
        d.eco = d.eco or { done = {} }
        -- A finished rotation starts over on the next eco. (The full set stays saved until then so
        -- "reset" can undo the third one; re-stamping that same one with "now" keeps the set.)
        -- Once all three are done, the next one recorded (any nation, even the one done last)
        -- starts a new rotation.
        if (EcoAllDone(d.eco.done)) then
            d.eco.done = {}
        end
        d.eco.done[nation] = true
        d.eco.last = nation
        d.eco.ready = nil
    end
    d.resets[key] = os.time()
    infoData[name] = d
    infoSelected = infoSelected or name
    SaveInfo()
    local def = ResetEvents[key]
    local hrs = math.floor((ResetAvailableAt(def, d.resets[key]) - os.time()) / 3600)
    print(chat.header('InfoManager'):append(chat.message(def.label .. ' recorded. Available again in about ' .. hrs .. ' hours.')))
end

-- True only while a character is actually in the world (false at the character select screen).
local function IsLoggedIn()
    local ok, res = pcall(function()
        local mem = AshitaCore:GetMemoryManager()
        -- Login status 2 means in the world; anything else (character select, logging out) is closed.
        -- The party name and job level can linger in memory after logging out, so check this first.
        local status = mem:GetPlayer():GetLoginStatus()
        if (type(status) == 'number' and status ~= 2) then return false end
        local name = mem:GetParty():GetMemberName(0)
        return name ~= nil and name ~= '' and mem:GetPlayer():GetMainJobLevel() > 0
    end)
    return ok and res == true
end

-- ===== Key Items tab =====
-- Lists each character's key items, split into Temporary and Permanent, with a search box.
-- Ownership is scanned from the client and saved in char_info.lua (see ScanKeyItems); names come
-- from Ashita's resource files.
-- ASSUMPTION: the client stores key items in tables of 512 ids, and ids from TEMP_KI_FIRST up to
-- TEMP_KI_LAST are the temporary ones. If an item shows in the wrong section, tell me its name
-- and I will fix the range (or add it to KeyItemOverride below as 'temp' or 'perm').
local KI_MAX_ID = 3583
local TEMP_KI_FIRST, TEMP_KI_LAST = 512, 1023
local KeyItemOverride = {} -- e.g. [1234] = 'temp'
local kiSearch = { '' }

local function KeyItemName(id)
    local ok, name = pcall(function()
        return AshitaCore:GetResourceManager():GetString('keyitems.names', id)
    end)
    if (ok and type(name) == 'string' and name ~= '') then return name end
    return nil
end

-- Name-based fixes, checked before the id range. Each entry is { lowercase name fragment, section }.
-- Add a line here for any key item that lands in the wrong section.
local KeyItemNameOverride = {
    { 'ferry ticket', 'temp' },
    { 'sealed dagger', 'temp' },
    { 'tuning fork', 'temp' },
    { 'cursed orb', 'temp' },
    { 'crimson orb', 'perm' },
    { 'boarding permit', 'perm' },
    { 'clamming kit', 'temp' },
    { 'gift token', 'temp' }, -- Starlight Celebration gift tokens (Star / Bell / Snow-themed)
}

local function KeyItemIsTemp(id)
    local o = KeyItemOverride[id]
    if (o ~= nil) then return o == 'temp' end
    local name = KeyItemName(id)
    if (name ~= nil) then
        local lower = name:lower()
        if (lower:find('supplies%s*$')) then return true end -- conquest "... supplies" are temporary
        for _, p in ipairs(KeyItemNameOverride) do
            if (lower:find(p[1], 1, true)) then return p[2] == 'temp' end
        end
    end
    return id >= TEMP_KI_FIRST and id <= TEMP_KI_LAST
end

-- Returns the ids of every key item the logged-in character has. CollectInfo saves them into
-- char_info.lua (on /info open and every 60 seconds while the window is open), so the tab shows
-- the last saved list for any character.
local kiLastError = nil -- last error the scan hit, shown by /info ki

-- The client's own HasKeyItem lookup returned nothing on this server, so key items are also read
-- from packet 0x055 (the server's key item list). Each packet holds one table of 512 ids: the
-- table number is the byte at 0x84 and the owned-bits are the 64 bytes starting at 0x04. The
-- server sends these at login/zone and when a key item changes, so it is only filled in after that.
local kiTables, kiTablesOwner = {}, nil

local function OnKeyItemPacket(e)
    if (e.id ~= 0x055 or type(e.data) ~= 'string' or #e.data < 0x85) then return end
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == '') then name = nil end
    if (name ~= nil and kiTablesOwner == nil) then
        kiTablesOwner = name
    elseif (name ~= kiTablesOwner) then
        kiTables, kiTablesOwner = {}, name -- a different character is logging in
    end
    kiTables[e.data:byte(0x84 + 1)] = e.data:sub(5, 68)
end

local function PacketKeyItemIds(name)
    local ids = {}
    if (kiTablesOwner ~= nil and kiTablesOwner ~= name) then return ids end
    for tableIndex, bytes in pairs(kiTables) do
        for i = 1, #bytes do
            local b = bytes:byte(i)
            if (b ~= 0) then
                for k = 0, 7 do
                    if (bit.band(b, bit.lshift(1, k)) ~= 0) then
                        ids[#ids + 1] = tableIndex * 512 + (i - 1) * 8 + k
                    end
                end
            end
        end
    end
    table.sort(ids)
    return ids
end

-- saved = the ids saved last time. Getting or losing a key item sends only the table it is in, so
-- right after a reload that one table can be all there is: ids from the tables that haven't come
-- yet are kept from the saved list. (Zoning sends every table.)
ScanKeyItems = function(saved)
    local mem = AshitaCore:GetMemoryManager()
    local name = mem:GetParty():GetMemberName(0)
    local fromPackets = PacketKeyItemIds(name)
    if (next(kiTables) ~= nil and (kiTablesOwner == nil or kiTablesOwner == name)) then
        for _, id in ipairs(saved or {}) do
            if (kiTables[math.floor(id / 512)] == nil) then fromPackets[#fromPackets + 1] = id end
        end
        table.sort(fromPackets)
    end
    if (#fromPackets > 0) then return fromPackets end

    local player = mem:GetPlayer()
    local ids = {}
    kiLastError = nil
    for id = 0, KI_MAX_ID do
        local okHas, has = pcall(player.HasKeyItem, player, id)
        if (not okHas) then
            kiLastError = tostring(has)
        elseif (has == true or has == 1) then
            ids[#ids + 1] = id
        end
    end
    return ids
end

-- /info ki : scans now and prints what was found, to find out why the tab is empty.
function info.KeyItemDiag()
    local function say(msg) print(chat.header('InfoManager'):append(chat.message(msg))) end
    local ok, ids = pcall(ScanKeyItems)
    if (not ok) then
        say('Key item scan failed: ' .. tostring(ids))
        return
    end
    say('Key items found: ' .. #ids .. (kiLastError and ('  (last error: ' .. kiLastError .. ')') or ''))
    local count, list = 0, {}
    for t in pairs(kiTables) do count = count + 1; list[#list + 1] = tostring(t) end
    table.sort(list)
    say('Packet 0x055 tables captured this session: ' .. count .. (count > 0 and (' (' .. table.concat(list, ',') .. ')') or ' (zone or log in again to receive them)'))
    local player = AshitaCore:GetMemoryManager():GetPlayer()
    local okT, v = pcall(player.HasKeyItem, player, 0)
    say('HasKeyItem(0) returned: ' .. tostring(v) .. ' (' .. type(v) .. ')' .. (okT and '' or '  [call failed]'))
    local sample = {}
    for i = 1, math.min(#ids, 5) do sample[#sample + 1] = tostring(ids[i]) .. '=' .. (KeyItemName(ids[i]) or '?') end
    if (#sample > 0) then say('First ids: ' .. table.concat(sample, ', ')) end
end

-- /info ki dump : writes key_items.txt (id, name, section) for the current character, so the real
-- temporary / permanent boundary can be worked out from the ids.
function info.KeyItemDump()
    local function say(msg) print(chat.header('InfoManager'):append(chat.message(msg))) end
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    LoadInfo()
    local ki = name and infoData[name] and infoData[name].keyitems
    if (ki == nil or ki.ids == nil) then
        say('No saved key items for this character yet. Run /info first.')
        return
    end
    ashita.fs.create_dir(infoDir)
    local path = infoDir .. '\\key_items.txt'
    local f = io.open(path, 'w')
    if (not f) then say('Could not write ' .. path) return end
    for _, id in ipairs(ki.ids) do
        f:write(id .. '\t' .. (KeyItemName(id) or '?') .. '\t' .. (KeyItemIsTemp(id) and 'temp' or 'perm') .. '\n')
    end
    f:close()
    say('Wrote ' .. #ki.ids .. ' key items to ' .. path)
end

-- The key item table: a colored row names each group, with its key items under it (sorted inside it).
-- groups = { { title, names, color, button } }, button = optional { label, fn(name), tip, isMarked(name) }.
local function DrawKeyItemTable(groups, filter)
    local C, cols = info.C, { 'Key item', 'Quests and missions', '' }
    if (C == nil) then return end
    local nameW, btnW, total = info.Px(220), 0, 0
    for _, g in ipairs(groups) do
        g.shown = {}
        for _, n in ipairs(g[2]) do
            if (filter == '' or n:lower():find(filter, 1, true)) then g.shown[#g.shown + 1] = { n = n } end
        end
        total = total + #g.shown
        if (g[1] ~= 'Not owned') then for i = 1, math.min(#g.shown, 400) do nameW = math.max(nameW, C.TextW(g.shown[i].n) + info.Px(12)) end end
    end
    if (total == 0) then
        imgui.TextDisabled(filter ~= '' and 'No matches.' or 'None.')
        info.EmptyTable('##kilist', 'kilist', cols)
        return
    end
    for _, t in ipairs({ 'Unmark', 'Have it' }) do btnW = math.max(btnW, C.TextW(t) + info.Px(12)) end
    nameW = math.min(nameW, info.Px(420))
    -- What the quests and missions column says: the first one, and how many more there are.
    if (info.kiUses == nil or os.clock() - info.kiUses.at > 30) then info.kiUses = { at = os.clock(), t = {} } end
    local known = info.kiUses.t
    local function Uses(r)
        if (known[r.n] == nil) then
            local list = info.guides.KIUses(r.n)
            known[r.n] = (#list == 0) and '' or (list[1].title .. ((#list > 1) and ('  +' .. (#list - 1) .. ' more') or ''))
        end
        return known[r.n]
    end
    C.HoverTable('##kilist') -- the row under the mouse lights up
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders)
    if (not imgui.BeginTable('##kilist', #cols, flags, { 0, -4 })) then return end
    imgui.TableSetupScrollFreeze(0, 1)
    imgui.TableSetupColumn(cols[1], ImGuiTableColumnFlags_WidthFixed or 16, nameW)
    imgui.TableSetupColumn(cols[2], ImGuiTableColumnFlags_WidthStretch or 8)
    imgui.TableSetupColumn('Mark', ImGuiTableColumnFlags_WidthFixed or 16, btnW)
    local st = info.SortHeader('kilist', cols)
    -- Rows scrolled out of view are only a blank line of text, so the long "Not owned" list stays quick.
    local okV, top, bottom = pcall(function()
        local _, y = imgui.GetWindowPos()
        local p = imgui.GetWindowPos()
        if (type(p) == 'table') then y = p.y or p[2] end
        return y - 40, y + imgui.GetWindowHeight() + 40
    end)
    local function InView()
        if (not okV or type(top) ~= 'number') then return true end
        local x, y = imgui.GetCursorScreenPos()
        if (type(x) == 'table') then y = x.y or x[2] end
        return type(y) ~= 'number' or (y >= top and y <= bottom)
    end
    for _, g in ipairs(groups) do
        if (#g.shown > 0) then
            local title, color, button = g[1], g[3], g[4]
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0)
            imgui.TextColored(color, title .. ' (' .. #g.shown .. ')')
            info.SortRows(g.shown, st, { function(r) return r.n end, function(r) local u = Uses(r); return u ~= '' and u or nil end })
            for _, r in ipairs(g.shown) do
                local n = r.n
                imgui.TableNextRow()
                imgui.TableSetColumnIndex(0)
                if (not InView()) then
                    imgui.Text(' ')
                else
                    -- Double-click lists the quests and missions that name this key item.
                    local grey = (title == 'Not owned')
                    if (grey) then imgui.PushStyleColor(ImGuiCol_Text, { 0.6, 0.6, 0.6, 1 }) end
                    local dbl = info.guides.DoubleClickRow(n, 'ki' .. title .. n, false, true)
                    if (grey) then imgui.PopStyleColor(1) end
                    if (dbl) then info.guides.OpenKI(n) end
                    if (imgui.IsItemHovered()) then imgui.SetTooltip('Double-click to see which quests and missions use it') end
                    imgui.TableSetColumnIndex(1)
                    local u = Uses(r)
                    if (u == '') then imgui.TextDisabled('-') else
                        imgui.TextUnformatted(u)
                        if (imgui.IsItemHovered()) then
                            local t = {}
                            for _, e in ipairs(info.guides.KIUses(n)) do t[#t + 1] = e.title .. (e.reward and '  (reward)' or '') end
                            imgui.SetTooltip((table.concat(t, '\n'):gsub('%%', '%%%%')))
                        end
                    end
                    imgui.TableSetColumnIndex(2)
                    if (button ~= nil and (button[4] == nil or button[4](n))) then
                        if (imgui.SmallButton(button[1] .. '##kib' .. title .. n)) then button[2](n) end
                        if (button[3] and imgui.IsItemHovered()) then imgui.SetTooltip(button[3]) end
                    end
                end
            end
        end
    end
    imgui.EndTable()
end

local function DrawKeyItems(d)
    local ki = d.keyitems
    if (ki == nil or ki.ids == nil) then
        imgui.TextDisabled('No key item data yet. Run /info on this character.')
        return
    end
    imgui.Text('Search:'); imgui.SameLine(info.Px(110)); imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##kisearch', kiSearch, 64)
    imgui.SameLine(); imgui.TextDisabled('a key item name')
    local filter = (kiSearch[1] or ''):lower()
    local show = { info.kiShowMissing == true }
    if (imgui.Checkbox('Also list key items I don\'t have', show)) then info.kiShowMissing = show[1] end
    if (imgui.IsItemHovered()) then imgui.SetTooltip('Adds a "Not owned" list at the bottom. Double-click any key item for its quests and missions.') end
    -- Which group to list.
    imgui.SameLine(0, 20)
    for i, t in ipairs({ 'All', 'Temporary', 'Permanent' }) do
        if (i > 1) then imgui.SameLine() end
        if (imgui.RadioButton(t .. '##kigroup' .. i, (info.kiGroup or 1) == i)) then info.kiGroup = i end
    end

    local temp, perm = {}, {}
    local have = {}
    for _, id in ipairs(ki.ids) do
        local name = KeyItemName(id) or ('Key item #' .. id)
        have[name] = true
        -- Map key items (e.g. "Map of the Valkurm Dunes") are left out of the lists.
        if (not name:lower():find('%f[%a]map%f[%A]')) then
            local list = KeyItemIsTemp(id) and temp or perm
            list[#list + 1] = name
        end
    end
    -- Key items marked as owned by hand (the "Have it" button), until the server list has them.
    d.kiManual = d.kiManual or {}
    for n in pairs(d.kiManual) do
        if (have[n]) then d.kiManual[n] = nil
        else
            local lower = n:lower()
            local isTemp = lower:find('supplies%s*$') ~= nil
            for _, o in ipairs(KeyItemNameOverride) do if (lower:find(o[1], 1, true)) then isTemp = (o[2] == 'temp') end end
            local list = isTemp and temp or perm
            list[#list + 1] = n
        end
    end
    local unmark = { 'Unmark', function(n) d.kiManual[n] = nil; SaveInfo() end, 'Marked by hand. Click to remove the mark.',
        function(n) return d.kiManual[n] == true end }
    -- A-Z, ignoring upper/lower case.
    local function ByName(a, b) return a:lower() < b:lower() end
    table.sort(temp, ByName)
    table.sort(perm, ByName)
    local groups, pick = {}, info.kiGroup or 1
    if (pick ~= 3) then groups[#groups + 1] = { 'Temporary', temp, { 0.55, 0.85, 1.0, 1 }, unmark } end
    if (pick ~= 2) then groups[#groups + 1] = { 'Permanent', perm, { 1.0, 0.8, 0.3, 1 }, unmark } end

    -- Key items you don't have yet that a quest or mission page names (search works here too).
    if (info.kiShowMissing) then
        local miss = {}
        local seen = {}
        for n in pairs(have) do seen[n:lower()] = true end
        for n in pairs(d.kiManual) do seen[n:lower()] = true end
        local function Add(n)
            if (type(n) == 'string' and n ~= '' and not seen[n:lower()]) then seen[n:lower()] = true; miss[#miss + 1] = n end
        end
        for _, n in ipairs(info.guides.MissingKIs(d)) do Add(n) end
        -- Every other key item in the game's own list too (e.g. ENM key items no quest names).
        if (info.allKiNames == nil) then
            info.allKiNames = {}
            pcall(function()
                local rm = AshitaCore:GetResourceManager()
                for id = 1, 3500 do
                    local n = rm:GetString('keyitems.names', id)
                    if (type(n) == 'string' and n ~= '' and n ~= '.' and not n:lower():find('%f[%a]map%f[%A]')) then info.allKiNames[#info.allKiNames + 1] = n end
                end
            end)
        end
        for _, n in ipairs(info.allKiNames) do Add(n) end
        table.sort(miss, function(x, y) return x:lower() < y:lower() end)
        groups[#groups + 1] = { 'Not owned', miss, { 0.8, 0.6, 0.6, 1 }, { 'Have it', function(n) d.kiManual[n] = true; SaveInfo() end,
            'Mark this key item as owned (the server list replaces the mark once it has it).' } }
    end
    DrawKeyItemTable(groups, filter)
end
-- ===== end Key Items tab =====

-- ===== Quests / Missions tabs =====
-- Packet 0x056 holds one area's log: 32 bytes of "ongoing" bits at 0x04, 32 bytes of "completed"
-- bits at 0x24, and the area's type word (uint16) at 0x84. It is sent at login and zoning, so zone
-- once after loading the addon. The raw bytes are saved per character in d.logFlags[typeWord].
-- Type words from the server's 0x056 packets: each quest area has one packet for quests in
-- progress (cur) and one for completed quests (done). Missions are different: completed nation and
-- Zilart missions come in packet 0xD0 (64 bits each), ToAU and WotG in 0xD8, and the current
-- missions are numbers in packet 0xFFFF.
local QuestAreas = {
    { key = 'sandoria', label = 'San d\'Oria', cur = 0x50,  done = 0x90 },
    { key = 'bastok',   label = 'Bastok',      cur = 0x58,  done = 0x98 },
    { key = 'windurst', label = 'Windurst',    cur = 0x60,  done = 0xA0 },
    { key = 'jeuno',    label = 'Jeuno',       cur = 0x68,  done = 0xA8 },
    { key = 'other',    label = 'Other Areas', cur = 0x70,  done = 0xB0 },
    { key = 'outlands', label = 'Outlands',    cur = 0x78,  done = 0xB8 },
    { key = 'toau',     label = 'Aht Urhgan',  cur = 0x80,  done = 0xC0, maxId = 127 },
    { key = 'wotg',     label = 'Crystal War', cur = 0x88,  done = 0xC8 },
    { key = 'abyssea',  label = 'Abyssea',     cur = 0xE0,  done = 0xE8 },
    { key = 'adoulin',  label = 'Adoulin',     cur = 0xF0,  done = 0xF8 },
    { key = 'coalition',label = 'Coalition',   cur = 0x100, done = 0x108 },
}
local MissionAreas = {
    { key = 'sandoria', label = 'San d\'Oria',          doneType = 0xD0, base = 0,   nation = 0 },
    { key = 'bastok',   label = 'Bastok',               doneType = 0xD0, base = 64,  nation = 1 },
    { key = 'windurst', label = 'Windurst',             doneType = 0xD0, base = 128, nation = 2 },
    { key = 'zilart',   label = 'Rise of the Zilart',   doneType = 0xD0, base = 192 },
    { key = 'cop',      label = 'Chains of Promathia' },
    { key = 'toau',     label = 'Treasures of Aht Urhgan', doneType = 0xD8, base = 0 },
    { key = 'wotg',     label = 'Wings of the Goddess',    doneType = 0xD8, base = 64 },
    { key = 'acp',      label = 'A Crystalline Prophecy' },
    { key = 'amk',      label = 'A Moogle Kupo d\'Etat' },
    { key = 'asa',      label = 'A Shantotto Ascension' },
    { key = 'soa',      label = 'Seekers of Adoulin' },
    { key = 'rov',      label = 'Rhapsodies of Vana\'diel' },
}

-- Optional names file: config\addons\infomanager\log_names.lua, in this form:
--   return { quests = { sandoria = { [0] = 'Name of quest 0', [1] = '...' } }, missions = { ... } }
local logNames = { quests = {}, missions = {} }
local function LoadLogNames()
    -- log_names.lua can sit in config\\addons\\infomanager or beside infomanager.lua.
    local paths = { infoDir .. '\\log_names.lua' }
    if (addon ~= nil and type(addon.path) == 'string') then paths[#paths + 1] = addon.path .. 'log_names.lua' end
    for _, path in ipairs(paths) do
        local saved = ReadInfo(path)
        if (type(saved) == 'table') then
            logNames.quests = saved.quests or {}
            logNames.missions = saved.missions or {}
            return
        end
    end
end

local logCache, logOwner, logSavePending = {}, nil, false

function info.SaveLogs()
    logSavePending = false
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name == nil or name == '') then return end
    LoadInfo()
    local d = infoData[name] or { jobs = {}, combat = {}, magic = {}, crafts = {}, updated = os.time() }
    d.logFlags = d.logFlags or {}
    for t, hex in pairs(logCache) do d.logFlags[t] = hex end
    infoData[name] = d
    infoSelected = infoSelected or name
    SaveInfo()
end

local logPackets = {} -- one summary line per 0x056 packet received this session (see /info log)

-- Counts set bits in bytes [from, to] (0-based, inclusive) of a packet string.
local function CountBitsRange(data, from, to)
    local n = 0
    for i = from, math.min(to, #data - 1) do
        local b = data:byte(i + 1)
        while (b > 0) do n = n + (b % 2); b = math.floor(b / 2) end
    end
    return n
end

local function HexRange(data, from, to)
    local parts = {}
    for i = from, math.min(to, #data - 1) do parts[#parts + 1] = string.format('%02X', data:byte(i + 1)) end
    return table.concat(parts, ' ')
end

local function OnLogPacket(e)
    if (e.id ~= 0x056 or type(e.data) ~= 'string') then return end
    if (#logPackets < 60 and #e.data >= 0x26) then
        logPackets[#logPackets + 1] = string.format('#%d type=0x%04X  bits=%d  flags[04-0B]=%s',
            #logPackets + 1, e.data:byte(0x24 + 1) + e.data:byte(0x25 + 1) * 256,
            CountBitsRange(e.data, 0x04, 0x23), HexRange(e.data, 0x04, 0x0B))
    end
    if (#e.data < 0x26) then return end
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (name ~= nil and name ~= '') then
        if (logOwner ~= nil and logOwner ~= name) then logCache = {} end
        logOwner = name
    end
    -- Each packet is 32 bytes of flags (0x04-0x23) for one log; the type word is at 0x24.
    local t = e.data:byte(0x24 + 1) + e.data:byte(0x25 + 1) * 256
    logCache[t] = ToHex(e.data:sub(5, 0x24))
    if (not logSavePending) then
        logSavePending = true
        info.After(2, info.SaveLogs) -- one save after the burst of log packets
    end
end

-- Returns the ids of the set bits in one 32-byte section (0 = ongoing, 1 = completed).
local function LogBits(hex, section)
    local ids = {}
    for i = 0, 31 do
        local p = (section * 32 + i) * 2 + 1
        local b = tonumber(hex:sub(p, p + 1), 16) or 0
        if (b ~= 0) then
            for k = 0, 7 do
                if (bit.band(b, bit.lshift(1, k)) ~= 0) then ids[#ids + 1] = i * 8 + k end
            end
        end
    end
    return ids
end

-- /info log : prints every log type word captured for this character, to check the tables above.
function info.LogDiag()
    local function say(msg) print(chat.header('InfoManager'):append(chat.message(msg))) end
    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    LoadInfo()
    say('Packets 0x056 received this session: ' .. #logPackets)
    for _, line in ipairs(logPackets) do say(line) end
    local raw = infoData[name] and infoData[name].logFlags
    if (raw == nil or next(raw) == nil) then
        say('No quest/mission logs captured yet. Zone or log in again.')
        return
    end
    for _, t in ipairs(SortedKeys(raw)) do
        say(string.format('type 0x%04X: %d bits set', t, #LogBits(raw[t], 0)))
    end
end

-- Sub job unlock: completing either sub job quest ("The Old Lady" = Other Areas quest 10, "Elder
-- Memories" = Other Areas quest 24) unlocks it. Returns true / false from the saved quest log, or
-- nil when the log hasn't been received yet (then the game's own report is used).
function info.SubUnlocked(d)
    local hex = d and d.logFlags and d.logFlags[0xB0] -- Other Areas, completed
    if (hex == nil) then return nil end
    for _, id in ipairs(LogBits(hex, 0)) do
        if (id == 10 or id == 24) then return true end
    end
    return false
end

local LogFilter = { quests = { status = 1, area = 1 }, missions = { status = 1, area = 1 } }
local LogSearch = { quests = { '' }, missions = { '' } }
local StatusOptions = { 'All', 'Current', 'Completed', 'Not started' }

-- History shows the character picked at the top of the Character Info window (else the one logged in).
function info.HistChar()
    if (infoSelected ~= nil and infoSelected ~= '') then return infoSelected end
    local ok, n = pcall(function() return AshitaCore:GetMemoryManager():GetParty():GetMemberName(0) end)
    return (ok and n ~= '' and n) or nil
end

-- Window positions kept per character (im_winpos.lua swaps them on a character change).
-- info.RegisterPos(key, get, set): get() returns a table of numbers, set(t) puts them back and
-- makes that window move there.
info.posFields = info.posFields or {}
function info.RegisterPos(key, get, set) info.posFields[#info.posFields + 1] = { key = key, get = get, set = set } end

-- Dropdown entries in A-Z order (user's ask): returns { {index, value}, ... } sorted by label.
-- label(v, i) gives the text (default: the string, or v[1] / v.name / v.title); keepFirst leaves
-- entry 1 (an "All ..." choice) at the top.
function info.ABC(list, label, keepFirst)
    local out = {}
    for i, v in ipairs(list or {}) do out[#out + 1] = { i, v } end
    local function L(p)
        local v = p[2]
        local t = label and label(v, p[1]) or ((type(v) == 'table') and (v[1] or v.name or v.title or v.label) or v)
        return tostring(t or ''):lower()
    end
    local first = (keepFirst and #out > 0) and table.remove(out, 1) or nil
    table.sort(out, function(a, b)
        local la, lb = L(a), L(b)
        if (la ~= lb) then return la < lb end
        return a[1] < b[1]
    end)
    if (first) then table.insert(out, 1, first) end
    return out
end

local function DrawFilterCombo(label, options, current)
    local picked = current
    if (imgui.BeginCombo(label, options[current])) then
        for _, p in ipairs(info.ABC(options, nil, true)) do local i, o = p[1], p[2]
            if (imgui.Selectable(o, i == current)) then picked = i end
        end
        imgui.EndCombo()
    end
    return picked
end

-- Reads values out of a saved log (hex of packet bytes 0x04-0x23). `off` is the packet offset.
local function LogU32(hex, off)
    if (hex == nil) then return nil end
    local v = 0
    for i = 3, 0, -1 do
        local p = (off - 4 + i) * 2 + 1
        local b = tonumber(hex:sub(p, p + 1), 16)
        if (b == nil) then return nil end
        v = v * 256 + b
    end
    return v
end

-- The current mission (a number) for one mission area, or nil if there isn't one.
-- Layout of packet 0xFFFF: nation 0x04, nation mission 0x08, Zilart 0x0C, CoP 0x10, ACP/AMK/ASA
-- (4 bits each) 0x18, SoA 0x1C, RoV 0x20. ToAU and WotG come in the ToAU quest packet (0x80).
local function CurrentMission(raw, area, hasDone)
    local m = raw[0xFFFF]
    local v
    if (area.key == 'toau' or area.key == 'wotg') then
        local q = raw[0x80]
        v = q and LogU32(q, area.key == 'toau' and 0x18 or 0x1C)
        if (v == nil or v == 0xFFFF or (v == 0 and not hasDone)) then return nil end
        return v
    end
    if (m == nil) then return nil end
    if (area.nation ~= nil) then
        if (LogU32(m, 0x04) ~= area.nation) then return nil end -- only your home nation has one
        v = LogU32(m, 0x08)
        if (v == nil or v == 0xFFFF) then return nil end
        return v
    elseif (area.key == 'zilart') then
        v = LogU32(m, 0x0C)
        if (v == nil or v == 0xFFFF or (v == 0 and not hasDone)) then return nil end
        return v
    elseif (area.key == 'cop') then
        v = LogU32(m, 0x10)
    elseif (area.key == 'acp' or area.key == 'amk' or area.key == 'asa') then
        local w = LogU32(m, 0x18)
        if (w == nil) then return nil end
        local shift = (area.key == 'acp') and 1 or ((area.key == 'amk') and 16 or 256)
        v = math.floor(w / shift) % 16
    elseif (area.key == 'soa') then
        v = LogU32(m, 0x1C)
        if (v ~= nil and v >= 0x6E) then v = math.floor((v - 0x6E) / 2) else v = nil end
        return v
    elseif (area.key == 'rov') then
        v = LogU32(m, 0x20)
        if (v ~= nil and v >= 0x6C) then v = v - 0x6C else v = nil end
        return v
    end
    if (v == nil or v == 0 or v == 0xFFFF) then return nil end
    return v
end

-- Returns the list of { name, done } for one area, following the Status filter (1 all, 2 current,
-- 3 completed, 4 not started).
local function AreaEntries(kind, area, raw, status)
    if (status == 4) then
        -- Not started: every named entry that isn't current or completed and has a HorizonXI wiki
        -- page (entries without one are from expansions that aren't on HorizonXI).
        local inLog = {}
        for _, en in ipairs(AreaEntries(kind, area, raw, 1)) do inLog[en.name] = true end
        local out, seen = {}, {}
        for _, n in pairs(logNames[kind][area.key] or {}) do
            if (n ~= 'None' and not inLog[n] and not seen[n] and info.guides.Find(kind, area.key, n) ~= nil) then
                seen[n] = true
                out[#out + 1] = { name = n, done = false, notStarted = true }
            end
        end
        table.sort(out, function(x, y) return x.name:lower() < y.name:lower() end)
        return out
    end
    local ids = {}
    local names = logNames[kind][area.key] or {}
    local prefix = (kind == 'quests') and 'Quest #' or 'Mission #'
    local function Add(id, done) ids[#ids + 1] = { name = names[id] or (prefix .. id), done = done } end

    if (kind == 'quests') then
        if (status ~= 3 and raw[area.cur]) then
            for _, id in ipairs(LogBits(raw[area.cur], 0)) do
                if (area.maxId == nil or id <= area.maxId) then Add(id, false) end
            end
        end
        if (status ~= 2 and raw[area.done]) then
            for _, id in ipairs(LogBits(raw[area.done], 0)) do
                if (area.maxId == nil or id <= area.maxId) then Add(id, true) end
            end
        end
    else
        local doneIds, hasDone = {}, false
        if (area.doneType ~= nil and raw[area.doneType]) then
            for _, bitIndex in ipairs(LogBits(raw[area.doneType], 0)) do
                if (bitIndex >= area.base and bitIndex < area.base + 64) then
                    doneIds[bitIndex - area.base] = true
                    hasDone = true
                end
            end
        end
        local cur = CurrentMission(raw, area, hasDone)
        if (status ~= 3 and cur ~= nil and not doneIds[cur]) then Add(cur, false) end
        if (status ~= 2) then
            for _, id in ipairs(SortedKeys(doneIds)) do Add(id, true) end
        end
    end
    table.sort(ids, function(x, y) return x.name:lower() < y.name:lower() end)
    return ids
end

-- Quests / missions marked completed by hand (the Mark done button): d.logManual[kind][areaKey][name] = true.
-- They count as completed until the server log shows them done.
local function ApplyMarks(d, entries, kind, area, status)
    local marks = d.logManual and d.logManual[kind] and d.logManual[kind][area.key]
    if (marks == nil or next(marks) == nil) then return entries end
    local out, seen = {}, {}
    for _, en in ipairs(entries) do
        seen[en.name] = true
        if (marks[en.name] and en.done) then
            marks[en.name] = nil -- the log has it now
            out[#out + 1] = en
        elseif (marks[en.name]) then
            if (status ~= 2 and status ~= 4) then out[#out + 1] = { name = en.name, done = true, marked = true } end
        else
            out[#out + 1] = en
        end
    end
    if (status == 1 or status == 3) then
        for n in pairs(marks) do
            if (not seen[n]) then out[#out + 1] = { name = n, done = true, marked = true } end
        end
    end
    table.sort(out, function(x, y) return x.name:lower() < y.name:lower() end)
    return out
end

-- For the extra modules: name -> 'done' or 'current' for every quest or mission in the saved log,
-- plus the current CoP mission id (CoP has no completed bits; ids increase as it goes on).
function info.LogStatusMap(d, kind)
    local raw, out = {}, {}
    for t, hex in pairs((d and d.logFlags) or {}) do raw[t] = hex end
    if (next(raw) == nil) then return out, nil end
    for _, area in ipairs(kind == 'quests' and QuestAreas or MissionAreas) do
        local ok, list = pcall(AreaEntries, kind, area, raw, 1)
        if (ok) then
            for _, en in ipairs(list) do
                if (en.done or out[en.name] == nil) then out[en.name] = en.done and 'done' or 'current' end
            end
        end
        local marks = d.logManual and d.logManual[kind] and d.logManual[kind][area.key]
        for n in pairs(marks or {}) do out[n] = 'done' end
    end
    local cop = nil
    if (kind == 'missions') then
        for _, area in ipairs(MissionAreas) do
            if (area.key == 'cop') then
                local ok, v = pcall(CurrentMission, raw, area, false)
                if (ok) then cop = v end
            end
        end
    end
    return out, cop
end

-- One mission line by its numbers in the game's log, for the Missions tab (im_missions.lua): done[id]
-- (Promathia has no completed list), marks[id] = only done because of Mark done, the current id, known = the log
-- has been received, home = your nation's key.
function info.MissionLog(d, key)
    local raw = (d and d.logFlags) or {}
    local r = { done = {}, marks = {}, cur = nil, known = false, home = nil }
    local nation = raw[0xFFFF] and LogU32(raw[0xFFFF], 0x04) or (d and d.rank and d.rank.nation)
    for _, a in ipairs(MissionAreas) do
        if (a.nation ~= nil and a.nation == nation) then r.home = a.key end
        if (a.key == key) then
            r.known = raw[a.doneType or 0xFFFF] ~= nil
            for _, b in ipairs((a.doneType and r.known) and LogBits(raw[a.doneType], 0) or {}) do
                if (b >= a.base and b < a.base + 64) then r.done[b - a.base] = true end
            end
            r.cur = CurrentMission(raw, a, next(r.done) ~= nil)
            -- Promathia: 4 bits for each path of a mission with several (3rd-5th = Louverance, Tenzen, Ulmia in 5-3).
            if (key == 'cop' and raw[0xFFFF]) then r.status = LogU32(raw[0xFFFF], 0x14) end
            local marks = d and d.logManual and d.logManual.missions and d.logManual.missions[key] or {}
            for id, n in pairs(logNames.missions[key] or {}) do
                if (marks[n] and not r.done[id]) then r.done[id], r.marks[id] = true, true end
            end
            if (a.doneType and r.cur ~= nil and r.done[r.cur]) then r.cur = nil end
        end
    end
    return r
end
-- One quest in the saved log: 'done', 'current' or nil, then true if it is only done because of Mark done.
function info.QuestState(d, key, id)
    local raw = (d and d.logFlags) or {}
    for _, a in ipairs(QuestAreas) do
        if (a.key == key) then
            local marks = d and d.logManual and d.logManual.quests and d.logManual.quests[key] or {}
            local name = logNames.quests[key] and logNames.quests[key][id]
            local state = nil
            for _, x in ipairs({ { a.done, 'done' }, { a.cur, 'current' } }) do
                for _, b in ipairs(raw[x[1]] and LogBits(raw[x[1]], 0) or {}) do if (b == id) then state = state or x[2] end end
            end
            if (state ~= 'done' and name ~= nil and marks[name]) then return 'done', true end
            return state
        end
    end
    return nil
end
-- The Quests tab's data (im_quests.lua): { known = the log has been received, { key, label, done = how many are
-- completed, quests = { { id, name, label, title = wiki page or nil, current, done, marked } } A-Z } }. Quests that
-- are neither in the log nor on the HorizonXI wiki (expansions that aren't out) are left out.
function info.QuestList(d)
    local raw = (d and d.logFlags) or {}
    local out = { known = false }
    info.questTitles = info.questTitles or {} -- wiki page (or false) of each quest: the wiki data doesn't change while loaded
    for _, a in ipairs(QuestAreas) do
        if (raw[a.cur] or raw[a.done]) then out.known = true end
        local cur, done, ids = {}, {}, {}
        for _, x in ipairs({ { a.cur, cur }, { a.done, done } }) do
            for _, b in ipairs(raw[x[1]] and LogBits(raw[x[1]], 0) or {}) do
                if (a.maxId == nil or b <= a.maxId) then x[2][b] = true; ids[b] = true end
            end
        end
        local names = logNames.quests[a.key] or {}
        for id, n in pairs(names) do if (n ~= 'None') then ids[id] = true end end
        local marks = d and d.logManual and d.logManual.quests and d.logManual.quests[a.key] or {}
        local titles = info.questTitles[a.key] or {}
        info.questTitles[a.key] = titles
        local g = { key = a.key, label = a.label, done = 0, quests = {} }
        for id in pairs(ids) do
            local n = names[id] or ('Quest #' .. id)
            if (titles[id] == nil) then titles[id] = info.guides.Find('quests', a.key, n) or false end
            local t = titles[id] or nil
            if (t or cur[id] or done[id] or marks[n]) then
                local q = { id = id, name = n, label = t or n, title = t, current = cur[id], done = done[id] or marks[n],
                    marked = marks[n] and not done[id] }
                if (q.marked) then q.current = nil end
                if (q.done) then g.done = g.done + 1 end
                g.quests[#g.quests + 1] = q
            end
        end
        table.sort(g.quests, function(x, y)
            local lx, ly = x.label:lower(), y.label:lower()
            if (lx ~= ly) then return lx < ly end
            return x.id < y.id
        end)
        if (#g.quests > 0) then out[#out + 1] = g end
    end
    return out
end
-- Mark done / Unmark for the Quests and Missions tabs. ids: the mission's (or quest's) numbers in the log; the first is marked.
function info.MarkLog(d, kind, key, ids, on)
    local names = logNames[kind][key] or {}
    local function N(id) return names[id] or ((kind == 'quests' and 'Quest #' or 'Mission #') .. id) end
    d.logManual = d.logManual or {}
    d.logManual[kind] = d.logManual[kind] or {}
    local marks = d.logManual[kind][key] or {}
    d.logManual[kind][key] = marks
    for _, id in ipairs(ids) do marks[N(id)] = nil end
    if (on) then marks[N(ids[1])] = true end
    SaveInfo()
    if (info.steps) then info.steps.Changed() end
end

local function DrawLog(d, kind, areas)
    info.guides.TakeJump(kind)
    local raw = {}
    for t, hex in pairs(d.logFlags or {}) do raw[t] = hex end
    if (next(raw) == nil) then
        imgui.TextDisabled('No data yet. Open Main Menu > Quests / Missions on this character to receive the logs.')
        info.EmptyTable('##loglist2' .. kind, 'loglist' .. kind, { kind == 'quests' and 'Quest' or 'Mission', 'Status', 'Mark' })
        return
    end
    local f = LogFilter[kind]
    local areaOptions = { 'All' }
    for _, a in ipairs(areas) do areaOptions[#areaOptions + 1] = a.label end

    -- Laid out like the History tab: label on the left, narrow boxes (user's ask).
    local LX = 110
    imgui.Text('Status:'); imgui.SameLine(info.Px(LX)); imgui.SetNextItemWidth(info.Px(220))
    f.status = DrawFilterCombo('##status' .. kind, StatusOptions, f.status)
    imgui.Text('Nation / Area:'); imgui.SameLine(info.Px(LX)); imgui.SetNextItemWidth(info.Px(220))
    f.area = DrawFilterCombo('##area' .. kind, areaOptions, f.area)
    imgui.Text('Search:'); imgui.SameLine(info.Px(LX)); imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##search' .. kind, LogSearch[kind], 64)
    imgui.SameLine(); imgui.TextDisabled('a name')
    local filter = (LogSearch[kind][1] or ''):lower()
    imgui.Separator()

    local total, groups = 0, {}
    for i, a in ipairs(areas) do
        if (f.area == 1 or f.area - 1 == i) then
            local entries = ApplyMarks(d, AreaEntries(kind, a, raw, f.status), kind, a, f.status)
            if (filter ~= '') then
                local kept = {}
                for _, en in ipairs(entries) do
                    if (en.name:lower():find(filter, 1, true)) then kept[#kept + 1] = en end
                end
                entries = kept
            end
            if (#entries > 0) then
                total = total + #entries
                groups[#groups + 1] = { a = a, entries = entries }
            end
        end
    end
    if (total == 0) then
        imgui.TextDisabled(filter ~= '' and 'No matches.' or 'Nothing to show for this filter.')
        info.EmptyTable('##loglist2' .. kind, 'loglist' .. kind, { kind == 'quests' and 'Quest' or 'Mission', 'Status', 'Mark' })
        return
    end
    -- One table for every area, so the columns line up all the way down (user's ask). A gold row
    -- names each area; clicking a header sorts the entries inside each area.
    local function StatusText(en)
        if (en.notStarted) then return 'Not started' end
        if (en.marked) then return 'Completed (marked)' end
        return en.done and 'Completed' or 'Current'
    end
    local id = '##loglist2' .. kind
    if (info.C) then info.C.HoverTable(id) end
    -- The name column is only as wide as the longest name, so Status sits right next to it (user's ask).
    local statusW, nameW = info.Px(130), info.Px(260)
    pcall(function()
        for _, t in ipairs({ 'Completed (marked)', 'Status v' }) do statusW = math.max(statusW, info.C.TextW(t) + info.Px(8)) end
        for _, g in ipairs(groups) do for _, en in ipairs(g.entries) do nameW = math.max(nameW, info.C.TextW(en.name) + info.Px(12)) end end
    end)
    nameW = math.min(nameW, info.Px(420))
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders)
    if (imgui.BeginTable(id, 3, flags, { 0, -4 })) then
        local cols = { kind == 'quests' and 'Quest' or 'Mission', 'Status', 'Mark' }
        imgui.TableSetupScrollFreeze(0, 1)
        imgui.TableSetupColumn(cols[1], ImGuiTableColumnFlags_WidthFixed or 16, nameW)
        imgui.TableSetupColumn(cols[2], ImGuiTableColumnFlags_WidthFixed or 16, statusW)
        imgui.TableSetupColumn(cols[3], ImGuiTableColumnFlags_WidthStretch or 8)
        local st = info.SortHeader('loglist' .. kind, cols)
        for _, g in ipairs(groups) do
            local a = g.a
            if (f.area == 1) then
                imgui.TableNextRow()
                imgui.TableSetColumnIndex(0)
                imgui.TextColored({ 1.0, 0.8, 0.3, 1.0 }, a.label .. ' (' .. #g.entries .. ')')
            end
            info.SortRows(g.entries, st, { function(en) return en.name end, StatusText, function(en) return (not en.done or en.marked) and 1 or 0 end })
            for _, en in ipairs(g.entries) do
                imgui.TableNextRow()
                imgui.TableSetColumnIndex(0)
                -- Double-click opens the walkthrough from the HorizonXI wiki.
                if (info.guides.DoubleClickRow(en.name, kind .. a.key .. en.name, info.guides.IsHighlighted(kind, en.name), true)) then
                    info.guides.OpenEntry(kind, a.key, en.name)
                end
                if (imgui.IsItemHovered()) then imgui.SetTooltip('Double-click for the walkthrough') end
                imgui.TableSetColumnIndex(1)
                if (en.notStarted) then imgui.TextDisabled(StatusText(en))
                elseif (en.done) then imgui.TextColored({ 0.4, 1.0, 0.4, 1.0 }, StatusText(en))
                else imgui.TextColored({ 1.0, 0.65, 0.1, 1.0 }, StatusText(en)) end
                imgui.TableSetColumnIndex(2)
                -- Mark done / Unmark by hand (for things done before the addon could see the log).
                if (not en.done or en.marked) then
                    local bid = '##lm' .. kind .. a.key .. en.name
                    if (en.marked) then
                        if (imgui.SmallButton('Unmark' .. bid)) then
                            d.logManual[kind][a.key][en.name] = nil
                            SaveInfo()
                        end
                    elseif (imgui.SmallButton('Mark done' .. bid)) then
                        d.logManual = d.logManual or {}
                        d.logManual[kind] = d.logManual[kind] or {}
                        d.logManual[kind][a.key] = d.logManual[kind][a.key] or {}
                        d.logManual[kind][a.key][en.name] = true
                        SaveInfo()
                    end
                end
            end
        end
        imgui.EndTable()
    end
end
-- ===== end Quests / Missions tabs =====

-- ===== Quest / mission walkthroughs =====
-- Double-click a quest or mission to open its walkthrough (from the HorizonXI wiki, bundled in
-- log_guides.lua). Double-click a key item to see the quests and missions that name it, and click
-- one to jump to it in the Quests or Missions tab. Wrapped in a function to stay under the
-- main chunk's local limit.
info.guides = (function()
    local G = { data = nil, title = nil, missing = nil, ki = nil, jump = nil, highlight = nil,
        lines = {}, logMap = nil, logMapFor = nil, logMapAt = 0, kiIndex = nil }

    local function Load()
        if (G.data ~= nil) then return G.data end
        local paths = {}
        local fz = info.C and info.C.Frozen and info.C.Frozen('log_guides.lua') -- "Keep my wiki data as it is"
        if (fz) then paths[#paths + 1] = fz end
        if (addon ~= nil and type(addon.path) == 'string') then paths[#paths + 1] = addon.path .. 'log_guides.lua' end
        paths[#paths + 1] = AshitaCore:GetInstallPath() .. 'addons\\infomanager\\log_guides.lua'
        for _, path in ipairs(paths) do
            local chunk = loadfile(path)
            if (chunk ~= nil) then
                local ok, t = pcall(chunk)
                if (ok and type(t) == 'table' and type(t.pages) == 'table') then
                    G.data = t
                    return t
                end
            end
        end
        G.data = false
        return false
    end

    -- Lowercase letters and digits only, so "A Sentrys Peril" matches "A Sentry's Peril".
    local function Squash(s) return (tostring(s or ''):lower():gsub('[^%w]', '')) end
    -- Key item names also drop a trailing "(...)" such as "Letter to the Consuls (Bastok)".
    local function SquashKI(s) return Squash((tostring(s or ''):gsub('%s*%b()%s*$', ''))) end

    -- Wiki page title for a log entry, or nil.
    local NATIONS = { sandoria = true, bastok = true, windurst = true }
    -- Quests whose name in the log doesn't lead to their own page.
    local PAGES = { cursesfoiledagain1 = 'Curses, Foiled Again!', themooglepicnic = 'The Moogle\'s Picnic!' }
    local function Find(kind, areaKey, name)
        local g = Load()
        if (not g) then return nil end
        local n = Squash(name)
        if (kind == 'quests' and PAGES[n] and g.pages[PAGES[n]]) then return PAGES[n] end
        local cands = {}
        if (kind == 'quests') then cands[#cands + 1] = n .. areaKey end
        cands[#cands + 1] = n
        cands[#cands + 1] = (n:gsub('%d+$', ''))
        for nat in pairs(NATIONS) do cands[#cands + 1] = (n:gsub(nat .. '%d*$', '')) end
        local prim = g.keys[kind == 'missions' and 'm' or 'q'] or {}
        local sec = g.keys[kind == 'missions' and 'q' or 'm'] or {}
        for _, c in ipairs(cands) do if (c ~= '' and prim[c]) then return prim[c] end end
        for _, c in ipairs(cands) do if (c ~= '' and sec[c]) then return sec[c] end end
        return nil
    end

    -- Squashed names of the key items this character has.
    local ownedFor, owned = nil, {}
    local function Owned(d)
        local ki = d and d.keyitems
        if (ownedFor ~= ki) then
            ownedFor, owned = ki, {}
            for _, id in ipairs((ki and ki.ids) or {}) do
                local n = KeyItemName(id)
                if (n ~= nil) then owned[SquashKI(n)] = true end
            end
        end
        return owned
    end

    -- The same, read from the game now (for the logged-in character's walkthrough steps).
    local function OwnedNow(d)
        local ok, ids = pcall(ScanKeyItems, d and d.keyitems and d.keyitems.ids)
        local out = {}
        for _, id in ipairs(ok and ids or {}) do
            local n = KeyItemName(id)
            if (n ~= nil) then out[SquashKI(n)] = true end
        end
        return out
    end

    -- One walkthrough window and one key item window: opening another quest / key item replaces
    -- what the window shows. Both can be resized (drag an edge or the corner).
    G.wins, G.kiWins, G.nextId = {}, {}, 0
    -- A page's walkthrough text as a list of lines.
    local function PageLines(title)
        local g, out = Load(), {}
        local p = g and title and g.pages[title]
        if (p and p.b) then
            for line in (p.b .. '\n'):gmatch('(.-)\n') do out[#out + 1] = line end
        end
        return out
    end
    local MAX_WINDOWS = 1
    local function Open(title, wantedName)
        local missing = (title == nil) and wantedName or nil
        for _, w in ipairs(G.wins) do
            if (w.title == title and w.missing == missing) then w.focus = true; return end
        end
        local w = { id = 1, title = title, missing = missing, lines = PageLines(title), focus = true }
        table.insert(G.wins, w)
        if (#G.wins > MAX_WINDOWS) then table.remove(G.wins, 1) end
    end
    local function OpenKI(name)
        for _, w in ipairs(G.kiWins) do
            if (w.ki == name) then w.focus = true; return end
        end
        table.insert(G.kiWins, { id = 2, ki = name, focus = true })
        if (#G.kiWins > MAX_WINDOWS) then table.remove(G.kiWins, 1) end
    end
    -- New windows open a little down and right of the last one; any window can be resized.
    local function PlaceNext(w, sizeW, sizeH)
        local k = (w.id - 1) % 8
        imgui.SetNextWindowPos({ 120 + k * 30, 90 + k * 30 }, ImGuiCond_FirstUseEver)
        imgui.SetNextWindowSize({ sizeW, sizeH }, ImGuiCond_FirstUseEver)
        if (imgui.SetNextWindowSizeConstraints ~= nil) then
            pcall(imgui.SetNextWindowSizeConstraints, { 260, 160 }, { 4000, 4000 })
        end
        if (w.focus) then
            w.focus = false
            if (imgui.SetNextWindowFocus ~= nil) then imgui.SetNextWindowFocus() end
        end
    end

    -- Page title for a Previous / Next name (a page title, mission name or quest name), or nil.
    local function Resolve(name)
        local g = Load()
        if (not g or name == nil) then return nil end
        if (g.pages[name]) then return name end
        local n = Squash(name)
        for _, c in ipairs({ n, (n:gsub('^the', '')), 'the' .. n }) do
            if (g.keys.q[c]) then return g.keys.q[c] end
            if (g.keys.m[c]) then return g.keys.m[c] end
        end
        return nil
    end

    -- Called by the Quests / Missions list when an entry is double-clicked.
    local function OpenEntry(kind, areaKey, name)
        Open(Find(kind, areaKey, name), name)
    end

    -- Every quest and mission in this character's log: page title -> { kind, name, done }.
    local function LogMap(d, areaLists)
        if (G.logMapFor == d and os.clock() - G.logMapAt < 2 and G.logMap) then return G.logMap end
        local map = {}
        local raw = d and d.logFlags or {}
        if (next(raw) ~= nil) then
            for kind, areas in pairs(areaLists) do
                for _, a in ipairs(areas) do
                    for _, en in ipairs(AreaEntries(kind, a, raw, 1)) do
                        local t = Find(kind, a.key, en.name)
                        if (t ~= nil and (map[t] == nil or en.done)) then
                            map[t] = { kind = kind, name = en.name, done = en.done }
                        end
                    end
                end
            end
        end
        G.logMap, G.logMapFor, G.logMapAt = map, d, os.clock()
        return map
    end

    -- Key item (squashed) -> list of { title, reward }.
    local function KIIndex()
        if (G.kiIndex ~= nil) then return G.kiIndex end
        local idx = {}
        local g = Load()
        if (g) then
            for title, p in pairs(g.pages) do
                for _, k in ipairs(p.k or {}) do
                    local key = SquashKI(k[1])
                    G.kiNames = G.kiNames or {}
                    G.kiNames[key] = G.kiNames[key] or (k[1]:gsub('%s*%b()%s*$', ''):gsub('^"(.*)"$', '%1'))
                    idx[key] = idx[key] or {}
                    table.insert(idx[key], { title = title, reward = k[2] == true })
                end
            end
            for _, list in pairs(idx) do table.sort(list, function(x, y) return x.title < y.title end) end
        end
        G.kiIndex = idx
        return idx
    end

    local function Green(t) imgui.TextColored({ 0.4, 1.0, 0.4, 1.0 }, t) end
    local function Orange(t) imgui.TextColored({ 1.0, 0.65, 0.1, 1.0 }, t) end

    -- A list row that reacts to a double click. Returns true when double-clicked.
    -- fill: it takes up its whole table cell, and leaves the lighting up to the table's own row highlight.
    local function DoubleClickRow(label, id, selected, fill)
        local w = imgui.CalcTextSize(label)
        if (type(w) == 'table') then w = w.x or w[1] end
        local clear = fill and selected ~= true
        if (clear) then
            imgui.PushStyleColor(ImGuiCol_HeaderHovered, { 0, 0, 0, 0 })
            imgui.PushStyleColor(ImGuiCol_HeaderActive, { 0, 0, 0, 0 })
        end
        imgui.Selectable(label .. '##' .. id, selected == true, ImGuiSelectableFlags_AllowDoubleClick or 4, { fill and 0 or ((w or 100) + 4), 0 })
        if (clear) then imgui.PopStyleColor(2) end
        return imgui.IsItemHovered() and imgui.IsMouseDoubleClicked(0)
    end

    -- One page: header fields, key items and the steps (the Walkthrough window and the Quests
    -- and Missions tabs). onGo(title) opens the page picked at Previous / Next.
    local function DrawPage(d, title, lines, onGo)
        local g = Load()
        if (not g) then return end
        local p = g.pages[title] or {}
        imgui.TextColored({ 1.0, 0.85, 0.4, 1.0 }, title .. (p.n and (': ' .. p.n) or ''))
        imgui.TextDisabled('horizonffxi.wiki/' .. title:gsub(' ', '_'))
        imgui.Separator()
        if (p.h and #p.h > 0 and imgui.BeginTable('guidehdr', 2, ImGuiTableFlags_RowBg)) then
            imgui.TableSetupColumn('Field', ImGuiTableColumnFlags_WidthFixed or 16, info.Px(110))
            imgui.TableSetupColumn('Value')
            local goTo = nil
            for fi, f in ipairs(p.h) do
                imgui.TableNextRow()
                imgui.TableSetColumnIndex(0); imgui.TextDisabled(f[1])
                imgui.TableSetColumnIndex(1)
                -- Previous / Next: each linked page is a button-like row that opens it.
                local links = (f[1] == 'Previous' and p.pv) or (f[1] == 'Next' and p.nx) or nil
                local shown = false
                if (links ~= nil) then
                    for li, name in ipairs(links) do
                        local t = Resolve(name)
                        if (t ~= nil) then
                            local lp = g.pages[t]
                            local label = t .. ((lp and lp.n) and (': ' .. lp.n) or '')
                            if (DoubleClickRow(label .. '  >', 'gl' .. fi .. '_' .. li)) then goTo = t end
                            if (imgui.IsItemHovered()) then imgui.SetTooltip('Double-click to open this walkthrough') end
                            shown = true
                        end
                    end
                end
                if (not shown) then imgui.TextWrapped(f[2]) end
            end
            imgui.EndTable()
            if (goTo ~= nil) then onGo(goTo) end
        end
        if (p.k and #p.k > 0) then
            imgui.Spacing()
            imgui.Text('Key items')
            imgui.Separator()
            local have = Owned(d)
            for i, k in ipairs(p.k) do
                imgui.Bullet()
                imgui.SameLine()
                if (DoubleClickRow(k[1], 'gki' .. i)) then OpenKI(k[1]) end
                if (imgui.IsItemHovered()) then imgui.SetTooltip('Double-click for every quest and mission that names this key item.') end
                imgui.SameLine()
                if (have[SquashKI(k[1])]) then Green('[You have it]') else imgui.TextDisabled('[Not owned]') end
                if (k[2]) then imgui.SameLine(); imgui.TextDisabled('(reward)') end
            end
        end
        imgui.Spacing()
        -- The steps with boxes (im_steps.lua); plain text for pages without any.
        local boxes = info.steps ~= nil and info.steps.Draw(d, title)
        for _, line in ipairs(boxes and {} or lines) do
            if (line:sub(1, 1) == '#') then
                imgui.Spacing()
                imgui.TextColored({ 0.55, 0.8, 1.0, 1.0 }, line:sub(2))
                imgui.Separator()
            else
                local sp = #(line:match('^( *)') or '')
                local depth = math.floor(sp / 2)
                if (depth > 0) then imgui.Indent(depth * 14) end
                imgui.TextWrapped(line:sub(sp + 1))
                if (depth > 0) then imgui.Unindent(depth * 14) end
            end
        end
        imgui.Spacing()
        imgui.TextDisabled('Text from the HorizonXI wiki (CC BY-SA 4.0).')
    end

    local function DrawOneGuide(d, w)
        G.title, G.missing, G.lines = w.title, w.missing, w.lines
        PlaceNext(w, 560, 520)
        local open = { true }
        local name = 'Walkthrough##infoguide'
        info.KeepOnTop()
        info.snap.Before('infomanager:guide')
        if (info.C) then info.C.TextBegin('guide') end
        if (imgui.Begin(name, open, (info.C and info.C.Layer) and info.C.Layer('guide') or 0)) then
            info.snap.After('infomanager:guide')
            info.NoteFocus()
          local okB, errB = pcall(function()
            local g = Load()
            if (not g) then
                imgui.TextWrapped('log_guides.lua was not found next to infomanager.lua.')
            elseif (G.title == nil) then
                imgui.TextWrapped('No HorizonXI wiki walkthrough found for "' .. tostring(G.missing) .. '".')
            else
                DrawPage(d, G.title, G.lines, function(t) Open(t, t) end)
            end
          end)
          if (not okB) then imgui.TextWrapped('Error: ' .. tostring(errB)) end
        end
        imgui.End()
        if (info.C) then info.C.TextEnd() end
        return open[1]
    end
    local function DrawGuideWindow(d)
        local keep = {}
        for _, w in ipairs(G.wins) do
            if (DrawOneGuide(d, w)) then keep[#keep + 1] = w end
        end
        -- Windows opened while drawing (Previous / Next) were added to G.wins; keep them too.
        for _, w in ipairs(G.wins) do
            local found = false
            for _, k in ipairs(keep) do if (k == w) then found = true end end
            if (not found and w.focus) then keep[#keep + 1] = w end
        end
        G.wins = keep
        while (#keep > MAX_WINDOWS) do table.remove(keep, 1) end
    end

    local function DrawOneKI(d, w, areaLists)
        G.ki = w.ki
        PlaceNext(w, 460, 320)
        local open = { true }
        info.KeepOnTop()
        info.snap.Before('infomanager:keyitem')
        if (info.C) then info.C.TextBegin('keyitem') end
        if (imgui.Begin('Key item##infokipop', open, (info.C and info.C.Layer) and info.C.Layer('keyitem') or 0)) then
            info.snap.After('infomanager:keyitem')
            info.NoteFocus()
          local okB, errB = pcall(function()
            imgui.TextColored({ 1.0, 0.85, 0.4, 1.0 }, G.ki)
            local have = Owned(d)[SquashKI(G.ki)]
            imgui.SameLine()
            if (have) then Green('[You have it]') else imgui.TextDisabled('[Not owned]') end
            imgui.Separator()
            local list = (Load() and KIIndex()[SquashKI(G.ki)]) or {}
            if (#list == 0) then
                imgui.TextWrapped('No quest or mission page on the HorizonXI wiki names this key item.')
                info.EmptyTable('kiquests', 'kiquests', { 'Quest / mission', 'Status' })
            else
                imgui.TextDisabled('Click one to find it in the Quests / Missions tab.')
                local map = LogMap(d, areaLists)
                if (imgui.BeginTable('kiquests', 2, ImGuiTableFlags_RowBg)) then
                    imgui.TableSetupColumn('Quest / mission')
                    imgui.TableSetupColumn('Status', ImGuiTableColumnFlags_WidthFixed or 16, info.Px(110))
                    local rows = {}
                    for i, e in ipairs(list) do rows[i] = { i = i, e = e } end
                    info.SortRows(rows, info.SortHeader('kiquests', { 'Quest / mission', 'Status' }), { function(r) return r.e.title end,
                        function(r) local m = map[r.e.title]; return (m == nil) and 'Not started' or (m.done and 'Completed' or 'Current') end })
                    for _, r in ipairs(rows) do
                        local i, e = r.i, r.e
                        local m = map[e.title]
                        local pg = Load().pages[e.title]
                        local label = e.title .. ((pg and pg.n) and (': ' .. pg.n) or '')
                        imgui.TableNextRow()
                        imgui.TableSetColumnIndex(0)
                        if (imgui.Selectable(label .. (e.reward and '  (reward)' or '') .. '##kiq' .. i)) then
                            if (m ~= nil) then
                                G.jump = { kind = m.kind, name = m.name, title = e.title }
                                G.highlight = { kind = m.kind, name = m.name }
                            end
                            Open(e.title, e.title) -- show its walkthrough too
                        end
                        imgui.TableSetColumnIndex(1)
                        if (m == nil) then imgui.TextDisabled('Not started')
                        elseif (m.done) then Green('Completed')
                        else Orange('Current') end
                    end
                    imgui.EndTable()
                end
            end
          end)
          if (not okB) then imgui.TextWrapped('Error: ' .. tostring(errB)) end
        end
        imgui.End()
        if (info.C) then info.C.TextEnd() end
        return open[1]
    end
    local function DrawKIWindow(d, areaLists)
        local keep = {}
        for _, w in ipairs(G.kiWins) do
            if (DrawOneKI(d, w, areaLists)) then keep[#keep + 1] = w end
        end
        for _, w in ipairs(G.kiWins) do
            local found = false
            for _, k in ipairs(keep) do if (k == w) then found = true end end
            if (not found and w.focus) then keep[#keep + 1] = w end
        end
        G.kiWins = keep
        while (#keep > MAX_WINDOWS) do table.remove(keep, 1) end
    end

    -- Tab flag for the Quests / Missions tab: selected once after a jump.
    local function TabFlags(kind)
        if (G.jump ~= nil and G.jump.kind == kind) then return ImGuiTabItemFlags_SetSelected or 2 end
        return 0
    end
    -- Called at the top of DrawLog: applies a pending jump to the filters.
    local function TakeJump(kind)
        if (G.jump == nil or G.jump.kind ~= kind) then return end
        LogSearch[kind][1] = G.jump.name
        LogFilter[kind].status, LogFilter[kind].area = 1, 1
        G.jump = nil
    end
    -- The version for the Quests and Missions tabs: the page title to show, or nil.
    local function TakePage(kind)
        if (G.jump == nil or G.jump.kind ~= kind) then return nil end
        local t = G.jump.title
        G.jump = nil
        return t
    end
    local function IsHighlighted(kind, name)
        return G.highlight ~= nil and G.highlight.kind == kind and G.highlight.name == name
    end

    return { OpenEntry = OpenEntry, DrawGuideWindow = DrawGuideWindow, DrawKIWindow = DrawKIWindow,
        OpenKI = OpenKI, TabFlags = TabFlags, TakeJump = TakeJump, TakePage = TakePage,
        IsHighlighted = IsHighlighted, DoubleClickRow = DoubleClickRow, Find = Find,
        -- For the Quests and Missions tabs: one page's data (nil if missing), its lines, drawing it, opening it in the window.
        Page = function(title) local g = Load(); return g and g.pages[title] or nil end,
        PageLines = PageLines, OwnedNow = OwnedNow, DrawPage = DrawPage, Open = Open,
        Has = function(name) return Load() and KIIndex()[SquashKI(name)] ~= nil end,
        -- The quest / mission pages naming a key item: { { title, reward }, ... }.
        KIUses = function(name) return (Load() and KIIndex()[SquashKI(name)]) or {} end,
        -- Key items named by quest / mission pages that this character doesn't have (display names).
        MissingKIs = function(d)
            if (not Load()) then return {} end
            local idx, have, out = KIIndex(), Owned(d), {}
            for key, name in pairs(G.kiNames or {}) do
                if (idx[key] ~= nil and not have[key]) then out[#out + 1] = name end
            end
            table.sort(out, function(x, y) return x:lower() < y:lower() end)
            return out
        end }
end)()
-- ===== end Quest / mission walkthroughs =====

-- ===== Items tab =====
-- Wrapped in its own function so its locals do not count toward the 200 local limit of the main chunk.
local Items = (function()
-- Works like the Find addon: every character's bags are saved to their own file (under
-- config\addons\infomanager\items\) and this tab searches them. The saved list is refreshed a few
-- seconds after your inventory changes and after zoning. Items stored on storage slips are listed
-- too, using the slips.lua that ships next to infomanager.lua.
local ITEMS_LANG = 1
local ITEMS_ALL = 'All Characters'
local ITEMS_SAVE_DELAY = 3  -- seconds without inventory packets before saving
local ITEMS_ZONE_DELAY = 15 -- seconds to let containers load after zoning
local ItemsStorages = {
    { id = 0, name = 'Inventory' }, { id = 1, name = 'Safe' }, { id = 2, name = 'Storage' },
    { id = 3, name = 'Temporary' }, { id = 4, name = 'Locker' }, { id = 5, name = 'Satchel' },
    { id = 6, name = 'Sack' }, { id = 7, name = 'Case' }, { id = 8, name = 'Wardrobe' },
    { id = 9, name = 'Safe 2' }, { id = 10, name = 'Wardrobe 2' }, { id = 11, name = 'Wardrobe 3' },
    { id = 12, name = 'Wardrobe 4' }, { id = 13, name = 'Wardrobe 5' }, { id = 14, name = 'Wardrobe 6' },
    { id = 15, name = 'Wardrobe 7' }, { id = 16, name = 'Wardrobe 8' },
}
local itemsDirBare = infoDir .. '\\items'
local itemsDir = itemsDirBare .. '\\'
local itemsIndexFile = itemsDir .. 'characters.txt'
local itemsSaveAt = nil -- os.clock() time of the next pending save

local ItemsUI = {
    search = { '' }, useDesc = { false }, job = 0, character = nil, slot = 0, level = { '' },
    characters = {}, cache = {}, results = {}, total = 0, dirty = true,
}

local itemSlips = nil -- table from slips.lua, or false if it could not be found
-- slips.lua ships in infomanager's own folder (no Find addon needed).
local function ItemsLoadSlips()
    if (itemSlips ~= nil) then return itemSlips end
    local paths = {}
    if (addon ~= nil and type(addon.path) == 'string') then paths[#paths + 1] = addon.path .. 'slips.lua' end
    paths[#paths + 1] = AshitaCore:GetInstallPath() .. 'addons\\infomanager\\slips.lua'
    for _, path in ipairs(paths) do
        local chunk = loadfile(path)
        if (chunk ~= nil) then
            local ok, t = pcall(chunk)
            if (ok and type(t) == 'table' and type(t.items) == 'table') then
                itemSlips = t
                return itemSlips
            end
        end
    end
    itemSlips = false
    return itemSlips
end

-- Returns the logged in character's name, or nil if not fully in game.
local function ItemsPlayerName()
    local ok, name = pcall(function()
        local mem = AshitaCore:GetMemoryManager()
        local player = mem:GetPlayer()
        if (player:GetLoginStatus() ~= 2 or player:GetIsZoning() ~= 0) then return nil end
        return mem:GetParty():GetMemberName(0)
    end)
    if (not ok or name == nil or name == '') then return nil end
    return name
end

local function ItemsReadCharacters()
    local list = {}
    local f = io.open(itemsIndexFile, 'r')
    if (f == nil) then return list end
    for line in f:lines() do
        if (line ~= '') then list[#list + 1] = line end
    end
    f:close()
    table.sort(list)
    return list
end

local function ItemsWriteFile(path, lines)
    local tmp = path .. '.tmp'
    local f = io.open(tmp, 'w')
    if (f == nil) then return false end
    f:write(table.concat(lines, '\n'), '\n')
    f:close()
    os.remove(path)
    return os.rename(tmp, path) ~= nil
end

local function ItemsRegisterCharacter(name)
    local list = ItemsReadCharacters()
    for _, v in ipairs(list) do
        if (v == name) then return end
    end
    list[#list + 1] = name
    table.sort(list)
    ItemsWriteFile(itemsIndexFile, list)
end

-- Byte `idx` (1-based) of an item's extra data, whether the client gives a string or a table.
local function ItemsExtraByte(extra, idx)
    if (type(extra) == 'string') then return extra:byte(idx) end
    if (type(extra) == 'table') then return extra[idx] or extra[idx - 1] end
    return nil
end

-- Reads every container (and storage slip) into a flat list of { location, id, count, name }.
local function ItemsScan()
    local inventory = AshitaCore:GetMemoryManager():GetInventory()
    local resources = AshitaCore:GetResourceManager()
    local slips = ItemsLoadSlips()
    local items, lookup, storageSlips = {}, {}, {}

    local function add(location, item, count)
        local key = location .. ':' .. item.Id
        if (lookup[key] == nil) then
            lookup[key] = { location = location, id = item.Id, count = 0, name = item.Name[ITEMS_LANG] or ('Item #' .. item.Id) }
            items[#items + 1] = lookup[key]
        end
        lookup[key].count = lookup[key].count + count
    end

    for _, v in ipairs(ItemsStorages) do
        for j = 0, inventory:GetContainerCountMax(v.id), 1 do
            local entry = inventory:GetContainerItem(v.id, j)
            if (entry ~= nil and entry.Id ~= 0 and entry.Id ~= 65535) then
                local item = resources:GetItemById(entry.Id)
                if (item ~= nil) then
                    local count = 1
                    if (entry.Count ~= nil and item.StackSize > 1) then count = entry.Count end
                    add(v.name, item, count)
                    if (slips and slips.items[item.Id] ~= nil) then
                        storageSlips[#storageSlips + 1] = { item = item, extra = entry.Extra, location = v.name }
                    end
                end
            end
        end
    end

    -- Items stored on slips are flagged as bits in the slip's extra data.
    for _, s in ipairs(storageSlips) do
        for i, slipItemID in ipairs(slips.items[s.item.Id]) do
            local byte = ItemsExtraByte(s.extra, math.floor((i - 1) / 8) + 1)
            if (byte ~= nil) then
                if (byte < 0) then byte = byte + 256 end
                if (math.floor(byte / 2 ^ ((i - 1) % 8)) % 2 == 1) then
                    local slipItem = resources:GetItemById(slipItemID)
                    if (slipItem ~= nil) then
                        add(string.format('%s (%s)', s.item.Name[ITEMS_LANG] or 'Slip', s.location), slipItem, 1)
                    end
                end
            end
        end
    end
    return items
end

-- File format: first line is the timestamp, then tab separated location, item id, count, item name.
local function ItemsSave()
    local name = ItemsPlayerName()
    if (name == nil) then return false end

    local ok, items = pcall(ItemsScan)
    -- Never overwrite a good file with an unloaded inventory.
    if (not ok or #items == 0) then return false end

    local lines = { '#updated\t' .. os.date('%Y-%m-%d %H:%M') }
    for _, v in ipairs(items) do
        lines[#lines + 1] = string.format('%s\t%d\t%d\t%s', v.location, v.id, v.count, v.name)
    end

    ashita.fs.create_dir(infoDir)
    ashita.fs.create_dir(itemsDirBare)
    if (not ItemsWriteFile(itemsDir .. name .. '.txt', lines)) then return false end
    ItemsRegisterCharacter(name)

    ItemsUI.cache[name] = nil
    ItemsUI.characters = ItemsReadCharacters()
    ItemsUI.dirty = true
    return true
end

local function ItemsLoadCharacter(name)
    if (ItemsUI.cache[name] ~= nil) then return ItemsUI.cache[name] end
    local data = { updated = 'never', items = {} }
    local f = io.open(itemsDir .. name .. '.txt', 'r')
    if (f ~= nil) then
        for line in f:lines() do
            local updated = line:match('^#updated\t(.*)$')
            if (updated ~= nil) then
                data.updated = updated
            else
                local location, id, count, itemName = line:match('^([^\t]*)\t(%d+)\t(%d+)\t(.*)$')
                if (location ~= nil) then
                    data.items[#data.items + 1] = { location = location, id = tonumber(id), count = tonumber(count), name = itemName }
                end
            end
        end
        f:close()
    end
    ItemsUI.cache[name] = data
    return data
end

-- ----- search -----
local function ItemsMatches(entry, query, useDescription)
    if (query == '') then return true end
    if (entry.name:lower():find(query, 1, true)) then return true end
    if (entry.id == 0) then return false end -- a stored item whose id isn't known

    local item = AshitaCore:GetResourceManager():GetItemById(entry.id)
    if (item == nil) then return false end

    local fields = { item.LogNameSingular, item.LogNamePlural }
    if (useDescription) then fields[#fields + 1] = item.Description end
    for _, field in pairs(fields) do
        local ok, text = pcall(function() return field[ITEMS_LANG] end)
        if (ok and text ~= nil and text:lower():find(query, 1, true)) then return true end
    end
    return false
end

local ItemJobs = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG',
    'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' } -- DNC, SCH, GEO and RUN don't exist on HorizonXI
local ItemSlots = { 'Main', 'Sub', 'Range', 'Ammo', 'Head', 'Body', 'Hands', 'Legs', 'Feet',
    'Neck', 'Waist', 'Ear', 'Ear', 'Ring', 'Ring', 'Back' }
local ItemElements = { 'Fire', 'Ice', 'Wind', 'Earth', 'Lightning', 'Water', 'Light', 'Dark' }

-- True if the item is equipment the given job can use (0 = no filter).
local function ItemsMatchesJob(entry, job)
    if (job == 0) then return true end
    local item = AshitaCore:GetResourceManager():GetItemById(entry.id)
    if (item == nil or item.Slots == 0) then return false end
    return bit.band(item.Jobs, bit.lshift(1, job)) ~= 0
end

-- Equipment slot filter: { label, slot bit mask } (bits match ItemSlots). 0 = no filter.
local ItemSlotFilters = {
    { 'Any equipment', 0xFFFF }, { 'Main', 0x1 }, { 'Sub', 0x2 }, { 'Range', 0x4 }, { 'Ammo', 0x8 },
    { 'Head', 0x10 }, { 'Body', 0x20 }, { 'Hands', 0x40 }, { 'Legs', 0x80 }, { 'Feet', 0x100 },
    { 'Neck', 0x200 }, { 'Waist', 0x400 }, { 'Ear', 0x1800 }, { 'Ring', 0x6000 }, { 'Back', 0x8000 },
}

-- Level range box: "30-40" or "75". Returns lo, hi, or nil when empty or unreadable.
local function ItemsLevelRange()
    local t = ItemsUI.level[1]
    local a, b = t:match('^%s*(%d+)%s*%-%s*(%d+)%s*$')
    if (a) then
        a, b = tonumber(a), tonumber(b)
        if (a > b) then a, b = b, a end
        return a, b
    end
    a = t:match('^%s*(%d+)%s*$')
    if (a) then return tonumber(a), tonumber(a) end
    return nil
end

-- True if the item passes the slot and level filters (both off = everything passes).
local function ItemsMatchesGear(entry, slot, lo, hi)
    if (slot == 0 and lo == nil) then return true end
    local item = AshitaCore:GetResourceManager():GetItemById(entry.id)
    if (item == nil or item.Slots == 0) then return false end
    if (slot ~= 0 and bit.band(item.Slots, ItemSlotFilters[slot][2]) == 0) then return false end
    if (lo ~= nil and (item.Level < lo or item.Level > hi)) then return false end
    return true
end

-- Bag location filter: nil = every bag, 'Slips' = items stored on storage slips, else a bag name or info.STORED_PLACE.
local function ItemsMatchesBag(entry, bag)
    if (bag == nil) then return true end
    local loc = entry.location or ''
    if (bag == 'Slips') then return loc ~= info.STORED_PLACE and loc:find('(', 1, true) ~= nil end
    return loc == bag
end

local function ItemsUpdateResults()
    local query = ItemsUI.search[1]:lower()
    local names = (ItemsUI.character == ITEMS_ALL) and ItemsUI.characters or { ItemsUI.character }
    local lo, hi = ItemsLevelRange()

    ItemsUI.results = {}
    ItemsUI.total = 0
    local function AddMatches(name, list)
        for _, entry in ipairs(list) do
            if (ItemsMatchesJob(entry, ItemsUI.job) and ItemsMatchesGear(entry, ItemsUI.slot, lo, hi)
                and ItemsMatchesBag(entry, ItemsUI.bag) and ItemsMatches(entry, query, ItemsUI.useDesc[1])) then
                ItemsUI.results[#ItemsUI.results + 1] = { character = name, entry = entry }
                ItemsUI.total = ItemsUI.total + entry.count
            end
        end
    end
    for _, name in ipairs(names) do
        AddMatches(name, ItemsLoadCharacter(name).items)
        AddMatches(name, info.StoredItems(name)) -- seals and the like stored with an NPC
    end

    table.sort(ItemsUI.results, function(a, b)
        if (a.entry.name ~= b.entry.name) then return a.entry.name < b.entry.name end
        if (a.character ~= b.character) then return a.character < b.character end
        return a.entry.location < b.entry.location
    end)
    ItemsUI.dirty = false
end

function info.ItemsDirty() ItemsUI.dirty = true end -- new currency amounts came in

local function ItemsRefresh()
    ItemsSave()
    ItemsUI.cache = {}
    ItemsUI.characters = ItemsReadCharacters()
    ItemsUI.dirty = true
end

-- ----- item tooltip -----
-- Replaces the game's element icons and strips bytes ImGui cannot draw.
local function ItemsCleanText(text)
    text = text:gsub('\239([\31-\38])', function(c) return ItemElements[c:byte() - 30] end)
    text = text:gsub('\129\96', '~')
    text = text:gsub('[\128-\255]+', '')
    return text
end

local ITEM_JOB_COLOR = { 0.30, 1.00, 0.35, 1.0 } -- your current job
local ITEM_RARE_COLOR = { 0.20, 0.72, 0.28, 1.0 }
local ITEM_EX_COLOR = { 0.90, 0.72, 0.10, 1.0 }

-- Lists the jobs for an item, lighting up your current main job.
local function ItemsDrawJobs(mask)
    local current = AshitaCore:GetMemoryManager():GetPlayer():GetMainJob()
    local list = {}
    for i, name in ipairs(ItemJobs) do
        if (bit.band(mask, bit.lshift(1, i)) ~= 0) then list[#list + 1] = { id = i, name = name } end
    end
    if (#list == #ItemJobs) then
        imgui.TextColored(ITEM_JOB_COLOR, 'All Jobs')
        return
    end

    -- Each job is its own text item, so wrap the line by hand.
    local maxWidth = imgui.GetFontSize() * 25
    local space = imgui.CalcTextSize(' ')
    local used = 0
    for _, job in ipairs(list) do
        local width = imgui.CalcTextSize(job.name)
        if (used > 0 and used + space + width <= maxWidth) then
            imgui.SameLine(0, space)
            used = used + space + width
        else
            used = width
        end
        if (job.id == current) then
            imgui.TextColored(ITEM_JOB_COLOR, job.name)
        else
            imgui.TextUnformatted(job.name)
        end
    end
end

local function ItemsSlotText(mask)
    local list, seen = {}, {}
    for i, name in ipairs(ItemSlots) do
        if (bit.band(mask, bit.lshift(1, i - 1)) ~= 0 and not seen[name]) then
            list[#list + 1] = name
            seen[name] = true
        end
    end
    return table.concat(list, ' / ')
end

-- Draws a round, glossy icon with a short label in the middle.
local function ItemsDrawOrb(label, color)
    local size = imgui.GetFontSize() + 5
    local radius = size / 2
    local x, y = imgui.GetCursorScreenPos()
    local cx, cy = x + radius, y + radius
    local draw = imgui.GetWindowDrawList()
    local rim = { color[1] * 0.45, color[2] * 0.45, color[3] * 0.45, 1.0 }

    draw:AddCircleFilled({ cx, cy }, radius, imgui.GetColorU32(rim), 24)
    draw:AddCircleFilled({ cx, cy }, radius - 1.5, imgui.GetColorU32(color), 24)
    draw:AddCircleFilled({ cx - radius * 0.2, cy - radius * 0.35 }, radius * 0.4, imgui.GetColorU32({ 1.0, 1.0, 1.0, 0.30 }), 16)

    local w, h = imgui.CalcTextSize(label)
    local tx, ty = math.floor(cx - w / 2 + 0.5), math.floor(cy - h / 2 + 0.5)
    draw:AddText({ tx + 1, ty + 1 }, imgui.GetColorU32({ 0.0, 0.0, 0.0, 0.9 }), label)
    draw:AddText({ tx, ty }, imgui.GetColorU32({ 1.0, 1.0, 1.0, 1.0 }), label)

    -- Reserve the space so the next line does not overlap the icon.
    imgui.Dummy({ size, size })
end

-- TextUnformatted is used so '%' in descriptions is shown as is.
local function ItemsDrawTooltip(entry)
    if (entry.id == 0) then return end
    local item = AshitaCore:GetResourceManager():GetItemById(entry.id)
    if (item == nil) then return end

    imgui.BeginTooltip()
    imgui.PushTextWrapPos(imgui.GetFontSize() * 25)
    imgui.TextColored({ 1.0, 0.85, 0.4, 1.0 }, entry.name)

    local isRare = (bit.band(item.Flags, 0x8000) ~= 0)
    local isEx = (bit.band(item.Flags, 0x4000) ~= 0)
    if (isRare) then ItemsDrawOrb('R', ITEM_RARE_COLOR) end
    if (isEx) then
        if (isRare) then imgui.SameLine() end
        ItemsDrawOrb('Ex', ITEM_EX_COLOR)
    end

    local isEquipment = (item.Slots ~= 0 and item.Jobs ~= 0)
    if (isEquipment) then imgui.TextUnformatted('Slot: ' .. ItemsSlotText(item.Slots)) end

    local description = item.Description ~= nil and item.Description[ITEMS_LANG] or nil
    if (description ~= nil and description ~= '') then
        imgui.Separator()
        imgui.TextUnformatted(ItemsCleanText(description))
    end

    if (isEquipment) then
        imgui.Separator()
        local level = string.format('Lv.%d', item.Level)
        if (item.ItemLevel ~= nil and item.ItemLevel > 0) then
            level = level .. string.format('  Item Level %d', item.ItemLevel)
        end
        imgui.TextUnformatted(level)
        ItemsDrawJobs(item.Jobs)
    elseif (item.StackSize > 1) then
        imgui.TextUnformatted(string.format('Stack size: %d', item.StackSize))
    end

    imgui.PopTextWrapPos()
    imgui.EndTooltip()
end

-- For the other tabs (Battlefields): the same item tooltip, by item id.
function info.ItemTooltip(id, name) ItemsDrawTooltip({ id = id, name = name }) end

-- A color for each place an item can be: the same kind of place gets the same color.
local LOCATION_COLORS = {
    { '^Inventory', { 0.50, 1.00, 0.50, 1 } }, { '^Safe', { 0.45, 0.75, 1.00, 1 } }, { '^Storage$', { 0.85, 0.68, 0.45, 1 } },
    { '^Locker', { 1.00, 0.62, 0.30, 1 } }, { '^Satchel', { 1.00, 0.90, 0.40, 1 } }, { '^Sack', { 0.78, 0.62, 1.00, 1 } },
    { '^Case', { 1.00, 0.60, 0.80, 1 } }, { '^Wardrobe', { 0.40, 0.92, 0.85, 1 } }, { '^Temporary', { 0.70, 0.70, 0.70, 1 } },
    { 'Slip', { 1.00, 0.50, 0.45, 1 } }, { '^Stored', { 0.95, 0.80, 0.60, 1 } },
}
local function LocationColor(location)
    for _, c in ipairs(LOCATION_COLORS) do if (tostring(location):find(c[1])) then return c[2] end end
    return { 1, 1, 1, 1 }
end

local function ItemsDrawResults()
    local padY = 2
    pcall(function() padY = tonumber(imgui.GetStyle().CellPadding.y) or 2 end)
    imgui.PushStyleVar(ImGuiStyleVar_CellPadding, { info.Px(8), padY }) -- a little room on both sides of each column
    local showCharacter = (ItemsUI.character == ITEMS_ALL)
    local columns = showCharacter and 4 or 3
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable, ImGuiTableFlags_SizingFixedFit or 0x2000) -- columns fit their text, like History

    -- Separate ids so each layout keeps its own column widths.
    if (#ItemsUI.results == 0) then info.EmptyTable('##items_resultsf' .. columns, 'itemsres' .. columns, showCharacter and { 'Item', 'Character', 'Location', 'Qty' } or { 'Item', 'Location', 'Qty' })
    elseif (imgui.BeginTable('##items_resultsf' .. columns, columns, flags, { 0, 0 })) then
        imgui.TableSetupScrollFreeze(0, 1)
        imgui.TableSetupColumn('Item')
        if (showCharacter) then imgui.TableSetupColumn('Character') end
        imgui.TableSetupColumn('Location')
        imgui.TableSetupColumn('Qty', ImGuiTableColumnFlags_WidthFixed, info.Px(40))
        local cols = { 'Item', 'Location', 'Qty' }
        local keys = { function(r) return r.entry.name end, function(r) return r.entry.location end, function(r) return tonumber(r.entry.count) end }
        if (showCharacter) then table.insert(cols, 2, 'Character'); table.insert(keys, 2, function(r) return r.character end) end
        local st = info.SortHeader('itemsres' .. columns, cols)
        local how = columns .. tostring(st.col) .. tostring(st.asc)
        if (st.col ~= nil and (ItemsUI.sortedList ~= ItemsUI.results or ItemsUI.sortedHow ~= how or ItemsUI.sortedN ~= #ItemsUI.results)) then
            ItemsUI.sortedList, ItemsUI.sortedHow, ItemsUI.sortedN = ItemsUI.results, how, #ItemsUI.results -- sorted only when something changed
            info.SortRows(ItemsUI.results, st, keys)
        end

        for i, row in ipairs(ItemsUI.results) do
            imgui.TableNextRow()
            imgui.TableNextColumn()
            imgui.Selectable(string.format('%s##itemrow%d', row.entry.name, i), false, ImGuiSelectableFlags_SpanAllColumns)
            if (imgui.IsItemHovered()) then pcall(ItemsDrawTooltip, row.entry) end
            if (showCharacter) then
                imgui.TableNextColumn()
                imgui.Text(row.character)
            end
            imgui.TableNextColumn()
            imgui.TextColored(LocationColor(row.entry.location), row.entry.location)
            imgui.TableNextColumn()
            imgui.Text(tostring(row.entry.count))
        end
        imgui.EndTable()
    end
    imgui.PopStyleVar(1)
end

-- Width for a character dropdown: the longest name in `names` plus room for the arrow and a little padding.
function info.NameWidth(names, extra)
    local w = 60
    for _, n in ipairs(names or {}) do
        local tw = imgui.CalcTextSize(tostring(n))
        if (type(tw) == 'table') then tw = tw.x or tw[1] end
        w = math.max(w, (tw or 0))
    end
    return math.floor(w + 34 + (extra or 0))
end

local function DrawItems()
    if (ItemsUI.character == nil) then
        ItemsUI.characters = ItemsReadCharacters()
        ItemsUI.character = ItemsPlayerName() or ITEMS_ALL
        ItemsUI.dirty = true
    end

    local cw = { ITEMS_ALL }
    for _, n in ipairs(ItemsUI.characters or {}) do cw[#cw + 1] = n end
    imgui.SetNextItemWidth(info.NameWidth(cw))
    if (imgui.BeginCombo('Character##itemschar', ItemsUI.character)) then
        if (imgui.Selectable(ITEMS_ALL, ItemsUI.character == ITEMS_ALL)) then ItemsUI.character = ITEMS_ALL; ItemsUI.dirty = true end
        for _, p in ipairs(info.ABC(ItemsUI.characters)) do local name = p[2]
            if (imgui.Selectable(name, ItemsUI.character == name)) then ItemsUI.character = name; ItemsUI.dirty = true end
        end
        imgui.EndCombo()
    end
    imgui.SameLine()
    if (imgui.Button('Refresh##items')) then ItemsRefresh() end

    imgui.SetNextItemWidth(info.Px(200))
    if (imgui.InputText('Search##items', ItemsUI.search, 256)) then ItemsUI.dirty = true end
    imgui.SameLine()
    if (imgui.Checkbox('Descriptions##items', ItemsUI.useDesc)) then ItemsUI.dirty = true end

    imgui.SetNextItemWidth(info.Px(200))
    if (imgui.BeginCombo('Job##items', ItemJobs[ItemsUI.job] or 'All')) then
        if (imgui.Selectable('All', ItemsUI.job == 0)) then ItemsUI.job = 0; ItemsUI.dirty = true end
        for _, p in ipairs(info.ABC(ItemJobs)) do local id, name = p[1], p[2]
            if (imgui.Selectable(name, ItemsUI.job == id)) then ItemsUI.job = id; ItemsUI.dirty = true end
        end
        imgui.EndCombo()
    end
    -- Slot and item level sit on their own row under Job.
    imgui.SetNextItemWidth(info.Px(140))
    if (imgui.BeginCombo('Slot##items', ItemsUI.slot == 0 and 'All items' or ItemSlotFilters[ItemsUI.slot][1])) then
        if (imgui.Selectable('All items##itemslotall', ItemsUI.slot == 0)) then ItemsUI.slot = 0; ItemsUI.dirty = true end
        for _, p in ipairs(info.ABC(ItemSlotFilters)) do local i, sf = p[1], p[2]
            if (imgui.Selectable(sf[1] .. '##itemslot' .. i, ItemsUI.slot == i)) then ItemsUI.slot = i; ItemsUI.dirty = true end
        end
        imgui.EndCombo()
    end
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(70))
    if (imgui.InputText('Item level##items', ItemsUI.level, 16)) then ItemsUI.dirty = true end

    imgui.SameLine()
    if (ItemsUI.level[1]:gsub('%s', '') ~= '' and ItemsLevelRange() == nil) then
        imgui.TextColored({ 1.0, 0.5, 0.4, 1.0 }, 'type like 30-40 or 75')
    else
        imgui.TextDisabled('like 30-40 or 75')
    end
    imgui.SetNextItemWidth(info.Px(120))
    if (imgui.BeginCombo('Bag##itemsbag', ItemsUI.bag or 'All bags')) then
        if (imgui.Selectable('All bags##itembagall', ItemsUI.bag == nil)) then ItemsUI.bag = nil; ItemsUI.dirty = true end
        for _, p in ipairs(info.ABC(ItemsStorages)) do local st = p[2]
            if (imgui.Selectable(st.name .. '##itembag', ItemsUI.bag == st.name)) then ItemsUI.bag = st.name; ItemsUI.dirty = true end
        end
        if (imgui.Selectable('Storage slips##itembagslips', ItemsUI.bag == 'Slips')) then ItemsUI.bag = 'Slips'; ItemsUI.dirty = true end
        if (imgui.Selectable(info.STORED_PLACE .. '##itembagnpc', ItemsUI.bag == info.STORED_PLACE)) then ItemsUI.bag = info.STORED_PLACE; ItemsUI.dirty = true end
        imgui.EndCombo()
    end
    if (ItemsUI.bag == info.STORED_PLACE) then
        imgui.SameLine()
        imgui.TextDisabled('(as of the last time you opened Status > Currencies in game)')
    end

    if (#ItemsUI.characters == 0) then
        imgui.TextDisabled('No item data saved yet. Click Refresh while logged in on a character.')
        return
    end
    if (ItemsUI.dirty) then ItemsUpdateResults() end

    local status = string.format('%d entries, %d items', #ItemsUI.results, ItemsUI.total)
    if (ItemsUI.character ~= ITEMS_ALL) then
        status = status .. '  |  saved ' .. ItemsLoadCharacter(ItemsUI.character).updated
    end
    imgui.Text(status)
    if (ItemsLoadSlips() == false) then
        imgui.TextDisabled('Items on storage slips are not listed: slips.lua was not found (it should be next to infomanager.lua).')
    end
    imgui.Separator()
    ItemsDrawResults()
end

-- ----- saving -----
local function ItemsOnLoad()
    ItemsUI.characters = ItemsReadCharacters()
    itemsSaveAt = os.clock() + ITEMS_SAVE_DELAY
end

local function ItemsOnPacket(e)
    if (e.id == 0x00A) then
        itemsSaveAt = os.clock() + ITEMS_ZONE_DELAY -- zone in
    elseif (e.id == 0x00B) then
        itemsSaveAt = nil -- zone out / logout: containers are about to be cleared
    elseif (e.id == 0x01D or e.id == 0x01E or e.id == 0x01F or e.id == 0x020) then
        -- Inventory changed. Never shorten a pending zone delay.
        itemsSaveAt = math.max(itemsSaveAt or 0, os.clock() + ITEMS_SAVE_DELAY)
    end
end

local function ItemsTick()
    if (itemsSaveAt ~= nil and os.clock() >= itemsSaveAt) then
        local ok, saved = pcall(ItemsSave)
        if (ok and saved) then itemsSaveAt = nil else itemsSaveAt = os.clock() + ITEMS_SAVE_DELAY end
    end
end

local function ItemsOnUnload()
    pcall(ItemsSave)
end

local function ItemsSetSearch(text)
    ItemsUI.search[1] = text or ''
    ItemsUI.dirty = true
end

return { Draw = DrawItems, SetSearch = ItemsSetSearch, OnLoad = ItemsOnLoad, OnPacket = ItemsOnPacket, Tick = ItemsTick, OnUnload = ItemsOnUnload }
end)()
-- ===== end Items tab =====

-- ===== Auto-translate =====
-- Auto-translate phrases for LFP messages, done the same way as xmacro: the game stores a phrase
-- as 6 bytes, 0xFD 0x02 0x02 <id high> <id low> 0xFD, and atlist.lua (the same file xmacro ships,
-- from Windower's public resource data) lists every English phrase with its id. In a message,
-- {Phrase} is sent as that phrase (case doesn't matter; {jobs} and {main} are filled in first).
info.autotrans = (function()
    local T = { list = nil, map = nil, cats = {}, search = { '' }, cat = 0, failed = nil }

    local function Code(id) return string.char(0xFD, 0x02, 0x02, math.floor(id / 256), id % 256, 0xFD) end

    local function Load()
        if (T.list ~= nil) then return T.list end
        T.list, T.map = {}, {}
        local paths = {}
        if (addon ~= nil and type(addon.path) == 'string') then paths[#paths + 1] = addon.path .. 'atlist.lua' end
        paths[#paths + 1] = AshitaCore:GetInstallPath() .. 'addons\\infomanager\\atlist.lua'
        for _, path in ipairs(paths) do
            local chunk = loadfile(path)
            if (chunk ~= nil) then
                local ok, data = pcall(chunk)
                if (ok and type(data) == 'table' and type(data.phrases) == 'table') then
                    T.cats = data.categories or {}
                    for _, e in ipairs(data.phrases) do
                        -- A low byte of 0 would end the chat text early, so those phrases are skipped.
                        if (e[1] % 256 ~= 0) then
                            T.list[#T.list + 1] = e
                            T.map[e[2]:lower()] = T.map[e[2]:lower()] or Code(e[1])
                        end
                    end
                    return T.list
                end
            end
        end
        T.failed = 'atlist.lua was not found next to infomanager.lua.'
        return T.list
    end

    -- Replaces each known {Phrase} with its auto-translate code. Unknown tags are left as typed.
    local function Convert(msg)
        if (not msg:find('{', 1, true)) then return msg end
        Load()
        return (msg:gsub('{([^{}\r\n]+)}', function(n)
            return T.map[n:lower():gsub('^%s+', ''):gsub('%s+$', '')]
        end))
    end

    -- Phrase picker for the LFP tab: pick a category and/or search, click a phrase to add it.
    local function DrawPicker(target)
        Load()
        imgui.Text('Auto-translate')
        imgui.SameLine()
        imgui.TextDisabled('(click a phrase to add it as {Phrase}; it is sent as auto-translate)')
        if (T.failed) then imgui.TextDisabled(T.failed) return end
        imgui.SetNextItemWidth(info.Px(170))
        if (imgui.BeginCombo('##lfpatcat', T.cat == 0 and 'All categories' or (T.cats[T.cat] or '?'))) then
            if (imgui.Selectable('All categories', T.cat == 0)) then T.cat = 0 end
            for _, p in ipairs(info.ABC(SortedKeys(T.cats), function(k) return T.cats[k] end)) do local k = p[2]
                if (imgui.Selectable(T.cats[k] .. '##lfpatc' .. k, T.cat == k)) then T.cat = k end
            end
            imgui.EndCombo()
        end
        imgui.SameLine()
        imgui.SetNextItemWidth(info.Px(200))
        imgui.InputText('Search phrases##lfpat', T.search, 64)
        local q = (T.search[1] or ''):lower()
        if (q == '' and T.cat == 0) then
            imgui.TextDisabled('Pick a category or type to search, e.g. "party", "looking", "level".')
            return
        end
        local shown = 0
        if (info.BeginChild('lfpatlist', { 0, 120 }, true)) then
            for _, e in ipairs(T.list) do
                if ((T.cat == 0 or e[3] == T.cat) and (q == '' or e[2]:lower():find(q, 1, true))) then
                    shown = shown + 1
                    if (imgui.Selectable(e[2] .. '##lfpat' .. e[1])) then
                        local cur = target[1] or ''
                        target[1] = cur .. ((cur ~= '' and not cur:find('%s$')) and ' ' or '') .. '{' .. e[2] .. '}'
                    end
                    if (shown >= 80) then break end
                end
            end
            if (shown == 0) then imgui.TextDisabled('No phrases match.') end
        end
        imgui.EndChild()
    end

    return { Convert = Convert, DrawPicker = DrawPicker }
end)()
-- ===== end Auto-translate =====

-- ===== Looking for Party tab =====
-- Builds a "looking for party" message from the jobs you pick (with their real levels) and sends it
-- to the chat channels you tick. A message is only ever sent when you click Send: there is no
-- auto-repeat or timer, so it stays within HorizonXI's rules against automation. Saved sets are kept
-- per character in lfp_settings.lua. Kept inside one table (not new locals) because the main chunk
-- is close to Lua's 200 local limit.
info.lfp = (function()
local LFP_FILE = infoDir .. '\\lfp_settings.lua'

-- Default common messages (you can add, edit and remove your own in the tab; those are saved
-- under '__templates' in lfp_settings.lua). {jobs} becomes the picked jobs with levels (e.g. WAR75/NIN37), {main} your current main job.
local TEMPLATES = {
    '{Looking for Party} {jobs} send me a /tell!', -- the default (your pick)
    '{jobs} LFP',
    '{jobs} looking for party, can join now',
    '{jobs} LFG for exp party, ready to go',
    'LFP {jobs}, send me a /tell!',
    '{jobs} LFG for missions / quests / NMs',
    '{jobs} LFG, can travel to you',
    'Hi! {jobs} here, do you have room in your party?',
    '{Hello!} do you need a {main}? Can join right away',
}

-- Separators to put between jobs in {jobs}: { label shown, text used }. The pick is saved under
-- '__separator' in lfp_settings.lua.
local SEPARATORS = {
    { 'Slash  (NIN28/THF16)', '/' }, { 'Space  (NIN28 THF16)', ' ' }, { 'Dash  (NIN28-THF16)', '-' },
    { 'Comma + or  (NIN28, THF16, or WAR75)', ', ', true }, { 'Spaced slash  (NIN28 / THF16)', ' / ' },
}

-- { label, command, key }
local CHANNELS = {
    { 'Say', '/s', 'say' }, { 'Party', '/p', 'party' }, { 'Linkshell', '/l', 'ls' },
    { 'Linkshell2', '/l2', 'ls2' }, { 'Shout', '/sh', 'shout' }, { 'Yell', '/yell', 'yell' },
    { 'Tell', '/t', 'tell' },
}

local S = {
    loaded = false, all = {},
    jobs = {},                -- [jobId] = true
    channels = {},            -- [key] = true
    template = 1,
    message = { TEMPLATES[1] },
    tellTarget = { '' },
    setName = { '' },
    lastSend = 0, -- os.clock() time when the next send is allowed
    status = nil,
}

local function CharName()
    local nm = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (nm == nil or nm == '') then return nil end
    return nm
end

local function Load()
    S.loaded = true
    local saved = ReadInfo(LFP_FILE)
    S.all = (type(saved) == 'table') and saved or {}
end

local function Save()
    ashita.fs.create_dir(infoDir)
    local f = io.open(LFP_FILE, 'w')
    if (not f) then S.status = 'Could not save lfp_settings.lua'; return end
    f:write('return ' .. Serialize(S.all))
    f:close()
end

-- The template list in use: your saved list, or a copy of the defaults.
local function Templates()
    if (type(S.all.__templates) ~= 'table') then
        local t = {}
        for i, v in ipairs(TEMPLATES) do t[i] = v end
        return t, false
    end
    -- The default used to be plain text; a saved list with the old wording (or the same phrase typed
    -- in another case) gets the auto-translate version in its place, once.
    if (not S.all.__defPhrase) then
        S.all.__defPhrase = true
        local t, has = {}, false
        for _, v in ipairs(S.all.__templates) do
            local plain = tostring(v):lower():gsub('[{}]', '')
            if (plain == 'looking for party jobs send me a /tell!') then
                if (not has) then t[#t + 1] = TEMPLATES[1]; has = true end
            else
                t[#t + 1] = v
            end
        end
        S.all.__templates = t
        Save()
    end
    -- Same for the "Hello, do you need a {main}?" template: Hello becomes the {Hello!} phrase, once.
    if (not S.all.__helloPhrase) then
        S.all.__helloPhrase = true
        for i, v in ipairs(S.all.__templates) do
            S.all.__templates[i] = tostring(v):gsub('^[Hh]ello,?%s+do you need', '{Hello!} do you need')
        end
        Save()
    end
    -- A saved list from before the new default: put the default at the top once.
    if (not S.all.__defAdded) then
        S.all.__defAdded = true
        local has = false
        for _, v in ipairs(S.all.__templates) do if (v == TEMPLATES[1]) then has = true end end
        if (not has) then table.insert(S.all.__templates, 1, TEMPLATES[1]) end
        Save()
    end
    return S.all.__templates, true
end

-- Picks the {Looking for Party} default, wherever it is in the list (the first one if it was removed).
local function PickDefault()
    local t = Templates()
    S.template = (#t > 0) and 1 or 0
    for i, v in ipairs(t) do if (v == TEMPLATES[1]) then S.template = i; break end end
    S.message[1] = t[S.template] or TEMPLATES[1]
end

local function SetTemplates(t)
    S.all.__templates = t
    Save()
end

local function CharSets(name)
    S.all[name] = S.all[name] or {}
    S.all[name].sets = S.all[name].sets or {}
    return S.all[name].sets
end

local function Levels()
    local player = AshitaCore:GetMemoryManager():GetPlayer()
    local out = {}
    for id in pairs(JobNames) do
        local ok, lv = pcall(function() return player:GetJobLevel(id) end)
        out[id] = (ok and tonumber(lv)) or 0
    end
    return out, player:GetMainJob()
end

-- Other saved characters whose jobs can go in the message too: S.altOn[name] = true when that
-- character is included, S.alts[name][jobId] = true for its ticked jobs. Their levels come from
-- their last /info save.
local function AltList()
    S.alts, S.altOn = S.alts or {}, S.altOn or {}
    local out = {}
    for _, n in ipairs(SortedKeys(S.altOn)) do
        local d = infoData[n]
        if (d ~= nil and type(d.jobs) == 'table' and n ~= CharName()) then out[#out + 1] = n end
    end
    return out
end

local function BuildMessage(levels, mainId)
    local picked = {} -- { job name, level }
    for _, id in ipairs(SortedKeys(JobNames)) do
        if (S.jobs[id] and (levels[id] or 0) > 0) then picked[#picked + 1] = { JobNames[id], levels[id] } end
    end
    -- Then each included character's ticked jobs.
    for _, n in ipairs(AltList()) do
        local picks, jl = S.alts[n] or {}, infoData[n].jobs
        for _, id in ipairs(SortedKeys(JobNames)) do
            local lv = tonumber(jl[id]) or 0
            if (picks[id] and lv > 0) then picked[#picked + 1] = { JobNames[id], lv } end
        end
    end
    -- Highest level first; same level = alphabetical.
    table.sort(picked, function(a, b)
        if (a[2] ~= b[2]) then return a[2] > b[2] end
        return a[1] < b[1]
    end)
    local parts = {}
    for i, p in ipairs(picked) do parts[i] = p[1] .. tostring(p[2]) end
    local sep = SEPARATORS[tonumber(S.all.__separator) or 1] or SEPARATORS[1]
    local jobs
    if (sep[3] and #parts == 2) then
        jobs = parts[1] .. ' or ' .. parts[2]           -- two jobs: "NIN28 or THF16"
    elseif (sep[3] and #parts > 2) then
        -- three or more: "NIN28, THF16, or WAR75"
        jobs = table.concat(parts, ', ', 1, #parts - 1) .. ', or ' .. parts[#parts]
    else
        jobs = table.concat(parts, sep[2])
    end
    local main = (JobNames[mainId] or '?') .. tostring(levels[mainId] or '')
    local msg = S.message[1]:gsub('{jobs}', function() return jobs end):gsub('{main}', function() return main end)
    -- {Level Sync} {All right!} at the end (user's ask; untick it on the tab), unless the text has it already.
    if (S.all.__lsync ~= false and not msg:find('{Level Sync}', 1, true)) then
        msg = msg:gsub('%s+$', '') .. ' {Level Sync} {All right!}'
    end
    return msg, #parts
end

-- Seconds between messages when one click sends to several channels, so the game doesn't drop
-- the later ones. Still one click = one message per channel: nothing repeats.
local SEND_GAP = 2

local function Send(msg)
    if (os.clock() < S.lastSend) then S.status = 'Wait a moment before sending again.'; return end
    if (msg == '') then S.status = 'The message is empty.'; return end
    local raw = msg
    msg = info.autotrans.Convert(msg) -- {Phrase} -> auto-translate phrase
    local cmds, sent, tellErr = {}, {}, false
    for _, c in ipairs(CHANNELS) do
        if (S.channels[c[3]]) then
            if (c[3] == 'tell') then
                local who = S.tellTarget[1]:gsub('%s', '')
                if (who == '') then
                    tellErr = true
                else
                    cmds[#cmds + 1] = '/t ' .. who .. ' ' .. msg
                    sent[#sent + 1] = 'Tell ' .. who
                end
            else
                cmds[#cmds + 1] = c[2] .. ' ' .. msg
                sent[#sent + 1] = c[1]
            end
        end
    end
    -- Also put the message in your search comment (/seacom), unless turned off on the tab.
    -- The game's syntax: /seacom <line 1-3> "<text>" (40 characters a line), then /seacomup <category>
    -- <sub> puts it in the Search menu; expparty 1 = EXP party, Seek Party. (A bare "/seacom text"
    -- gives "A command error occurred.")
    if (#cmds > 0 and S.all.__seacom ~= false) then
        local lines, cur = {}, ''
        local toks, pos = {}, 1
        while (pos <= #raw) do
            local a, b = raw:find('%b{}', pos)
            for w in raw:sub(pos, (a or (#raw + 1)) - 1):gmatch('%S+') do toks[#toks + 1] = w end
            if (a == nil) then break end
            toks[#toks + 1] = raw:sub(a, b) -- an auto-translate phrase stays in one piece
            pos = b + 1
        end
        for _, w in ipairs(toks) do
            local shown = w:gsub('[{}]', '')
            local curShown = cur:gsub('[{}]', '')
            if (cur ~= '' and #curShown + 1 + #shown > 40) then lines[#lines + 1] = cur; cur = w
            else cur = (cur == '') and w or (cur .. ' ' .. w) end
        end
        if (cur ~= '') then lines[#lines + 1] = cur end
        for i = 1, 3 do
            local t = lines[i] and info.autotrans.Convert(lines[i]):gsub('"', "'") or ' '
            cmds[#cmds + 1] = '/seacom ' .. i .. ' "' .. t .. '"'
        end
        cmds[#cmds + 1] = '/seacomup expparty 1'
        sent[#sent + 1] = 'search comment'
    end
    if (#cmds > 0) then
        for i, cmd in ipairs(cmds) do
            if (i == 1) then
                AshitaCore:GetChatManager():QueueCommand(1, cmd)
            else
                info.After((i - 1) * SEND_GAP, function() AshitaCore:GetChatManager():QueueCommand(1, cmd) end)
            end
        end
        -- Block another send until these have gone out, plus 3 seconds.
        S.lastSend = os.clock() + (#cmds - 1) * SEND_GAP + 3
        S.status = 'Sending to ' .. table.concat(sent, ', ') .. (#cmds > 1 and (' (' .. SEND_GAP .. 's apart)') or '') .. ' at ' .. os.date('%H:%M:%S')
        if (tellErr) then S.status = S.status .. ' (no tell: type a name to send it to)' end
    else
        S.status = tellErr and 'Type a name to send the tell to.' or 'Tick at least one channel.'
    end
end

local function ApplySet(set)
    S.jobs, S.channels = {}, {}
    for _, id in ipairs(set.jobs or {}) do S.jobs[id] = true end
    for _, k in ipairs(set.channels or {}) do S.channels[k] = true end
    S.message[1] = set.message or TEMPLATES[1]
    S.tellTarget[1] = set.tellTarget or ''
    -- Other characters' jobs in the set.
    S.alts, S.altOn = {}, {}
    for n, ids in pairs(set.alts or {}) do
        S.altOn[n] = true
        S.alts[n] = {}
        for _, id in ipairs(ids) do S.alts[n][id] = true end
    end
    S.template = 0
    for i, t in ipairs((Templates())) do if (t == S.message[1]) then S.template = i end end
end

local function MakeSet()
    local set = { jobs = {}, channels = {}, message = S.message[1], tellTarget = S.tellTarget[1], alts = {} }
    for _, n in ipairs(AltList()) do
        local ids = {}
        for _, id in ipairs(SortedKeys(S.alts[n] or {})) do ids[#ids + 1] = id end
        set.alts[n] = ids
    end
    for _, id in ipairs(SortedKeys(JobNames)) do if (S.jobs[id]) then set.jobs[#set.jobs + 1] = id end end
    for _, c in ipairs(CHANNELS) do if (S.channels[c[3]]) then set.channels[#set.channels + 1] = c[3] end end
    return set
end

local function Draw()
    if (not S.loaded) then Load(); PickDefault() end
    local name = CharName()
    if (name == nil) then imgui.Text('Log in to use this tab.'); return end
    local levels, mainId = Levels()
    if (info.DrawSeekers ~= nil) then pcall(info.DrawSeekers) end -- players near you with the Seeking party flag (im_seek.lua)

    -- Jobs show in alphabetical order (by their short name), not the game's job order.
    local jobOrder = SortedKeys(JobNames)
    table.sort(jobOrder, function(a, b) return JobNames[a] < JobNames[b] end)
    local function JobGrid(lvOf, picks, tag)
        local col = 0
        for _, id in ipairs(jobOrder) do
            local lv = lvOf(id)
            if (lv > 0) then
                if (col > 0) then imgui.SameLine(info.Px(col * 110)) end
                local v = { picks[id] == true }
                if (imgui.Checkbox(string.format('%s %d##lfpjob%s%d', JobNames[id], lv, tag, id), v)) then picks[id] = v[1] or nil end
                col = (col + 1) % 5
            end
        end
    end

    imgui.Text('Jobs (' .. name .. ')')
    imgui.Separator()
    JobGrid(function(id) return levels[id] or 0 end, S.jobs, 'me')

    -- Other saved characters: tick one to add its jobs (levels from its last /info save).
    S.alts, S.altOn = S.alts or {}, S.altOn or {}
    local others = {}
    for _, n in ipairs(SortedKeys(infoData)) do
        if (n ~= name and type(infoData[n].jobs) == 'table') then others[#others + 1] = n end
    end
    if (#others > 0) then
        imgui.Spacing()
        imgui.Text('Also include jobs from')
        imgui.SameLine()
        for i, n in ipairs(others) do
            if (i > 1) then imgui.SameLine() end
            local v = { S.altOn[n] == true }
            if (imgui.Checkbox(n .. '##lfpalt' .. n, v)) then S.altOn[n] = v[1] or nil end
        end
        for _, n in ipairs(AltList()) do
            S.alts[n] = S.alts[n] or {}
            imgui.Text('Jobs (' .. n .. ')')
            imgui.SameLine()
            imgui.TextDisabled('levels as of ' .. os.date('%Y-%m-%d', infoData[n].updated or 0))
            imgui.Separator()
            local jl = infoData[n].jobs
            JobGrid(function(id) return tonumber(jl[id]) or 0 end, S.alts[n], n)
        end
    end

    imgui.Spacing()
    imgui.Text('Message')
    imgui.Separator()
    local tpls = Templates()
    if (S.template > #tpls) then S.template = 0 end
    imgui.SetNextItemWidth(info.Px(360))
    if (imgui.BeginCombo('Template##lfp', tpls[S.template] or 'Custom')) then
        for _, p in ipairs(info.ABC(tpls)) do local i, t = p[1], p[2]
            if (imgui.Selectable(t .. '##lfptpl' .. i, i == S.template)) then S.template = i; S.message[1] = t end
        end
        imgui.EndCombo()
    end
    imgui.SetNextItemWidth(info.Px(360))
    imgui.InputText('Text##lfpmsg', S.message, 256)
    -- Template editing: add the text as a new template, overwrite the picked one, or remove it.
    if (imgui.Button('Add as template##lfp')) then
        local txt = S.message[1]
        if (txt:gsub('%s', '') == '') then
            S.status = 'Type the template text first.'
        else
            local t = Templates()
            t[#t + 1] = txt
            SetTemplates(t)
            S.template = #t
            S.status = 'Template added.'
        end
    end
    if (S.template > 0) then
        imgui.SameLine()
        if (imgui.Button('Save changes to template##lfp')) then
            local t = Templates()
            t[S.template] = S.message[1]
            SetTemplates(t)
            S.status = 'Template updated.'
        end
        imgui.SameLine()
        if (imgui.Button('Remove template##lfp')) then
            local t = Templates()
            table.remove(t, S.template)
            SetTemplates(t)
            S.template = 0
            S.status = 'Template removed.'
        end
    end
    local _, custom = Templates()
    if (custom) then
        imgui.SameLine()
        if (imgui.Button('Reset templates##lfp')) then
            SetTemplates(nil)
            PickDefault()
            S.status = 'Templates reset to the defaults.'
        end
    end
    local sepIdx = tonumber(S.all.__separator) or 1
    imgui.SetNextItemWidth(info.Px(360))
    if (imgui.BeginCombo('Job separator##lfp', (SEPARATORS[sepIdx] or SEPARATORS[1])[1])) then
        for i, sp in ipairs(SEPARATORS) do
            if (imgui.Selectable(sp[1] .. '##lfpsep' .. i, i == sepIdx)) then
                S.all.__separator = (i ~= 1) and i or nil
                Save()
            end
        end
        imgui.EndCombo()
    end
    imgui.TextDisabled('{jobs} = picked jobs with levels, {main} = your main job, {Phrase} = auto-translate')
    info.autotrans.DrawPicker(S.message)
    local msg, njobs = BuildMessage(levels, mainId)
    imgui.TextWrapped('Preview: ' .. msg)
    if (njobs == 0 and S.message[1]:find('{jobs}', 1, true)) then imgui.TextDisabled('Pick at least one job above.') end

    imgui.Spacing()
    imgui.Text('Send to')
    imgui.Separator()
    for i, c in ipairs(CHANNELS) do
        if (i > 1) then imgui.SameLine() end
        local v = { S.channels[c[3]] == true }
        if (imgui.Checkbox(c[1] .. '##lfpch', v)) then S.channels[c[3]] = v[1] or nil end
    end
    if (S.channels.tell) then
        imgui.SetNextItemWidth(info.Px(200))
        imgui.InputText('Tell name##lfptell', S.tellTarget, 32)
    end
    if (imgui.Button('Send##lfp')) then Send(msg) end
    imgui.SameLine()
    local ls = { S.all.__lsync ~= false }
    if (imgui.Checkbox('Add {Level Sync} {All right!}##lfplsync', ls)) then S.all.__lsync = ls[1] and nil or false; Save() end
    if (imgui.IsItemHovered()) then imgui.SetTooltip('Puts the auto-translate phrases {Level Sync} {All right!} at the end of the message\n(and so in the search comment too).') end
    imgui.SameLine()
    local sc = { S.all.__seacom ~= false }
    if (imgui.Checkbox('Also set my search comment##lfpseacom', sc)) then S.all.__seacom = sc[1] and nil or false; Save() end
    if (imgui.IsItemHovered()) then imgui.SetTooltip('Puts the same message in your search comment (up to 3 lines of 40 characters) and lists it\nin the Search menu under EXP party > Seek Party (/seacom 1-3, then /seacomup expparty 1).') end
    imgui.SameLine()
    imgui.TextDisabled('Sends once per click, to each ticked channel.')
    if (S.status) then imgui.Text(S.status) end

    imgui.Spacing()
    imgui.Text('Saved sets')
    imgui.Separator()
    imgui.SetNextItemWidth(info.Px(200))
    imgui.InputText('##lfpsetname', S.setName, 48)
    imgui.SameLine()
    if (imgui.Button('Save set##lfp')) then
        local sn = S.setName[1]:gsub('^%s+', ''):gsub('%s+$', '')
        if (sn == '') then
            S.status = 'Type a name for the set first.'
        else
            CharSets(name)[sn] = MakeSet()
            Save()
            S.status = 'Saved set "' .. sn .. '".'
        end
    end
    local sets = CharSets(name)
    local removeName = nil
    for _, sn in ipairs(SortedKeys(sets)) do
        -- Send: loads the set and sends its message once (one click = one send, like the main Send button).
        if (imgui.Button('Send##lfpsend' .. sn)) then
            ApplySet(sets[sn]); S.setName[1] = sn
            Send((BuildMessage(levels, mainId)))
        end
        imgui.SameLine()
        if (imgui.Button('Load##lfpload' .. sn)) then ApplySet(sets[sn]); S.setName[1] = sn; S.status = 'Loaded set "' .. sn .. '".' end
        imgui.SameLine()
        if (imgui.Button('Delete##lfpdel' .. sn)) then removeName = sn end
        imgui.SameLine()
        imgui.Text(sn)
    end
    if (removeName) then
        sets[removeName] = nil
        Save()
        S.status = 'Deleted set "' .. removeName .. '".'
    end
    if (next(sets) == nil) then imgui.TextDisabled('No saved sets yet. Pick jobs, a message and channels, name it and click Save set.') end
end

return { Draw = Draw }
end)()
-- ===== end Looking for Party tab =====

-- ===== Exp Camps tab =====
-- Lists EXP camps from the HorizonXI wiki (https://horizonffxi.wiki/EXP_Camps, plus BST burn and solo
-- camps from https://horizonffxi.wiki/Beastmaster_Leveling_Guide). The data lives in
-- exp_camps.lua next to this file (loaded on first use). Kept in the `info` table, not a new local.
info.expcamps = (function()
local C = { data = nil, err = nil, ctype = nil, section = 0, zone = nil, zones = nil, search = { '' }, range = { '' }, myLevel = { false } }

local function Load()
    local paths = {}
    if (addon ~= nil and type(addon.path) == 'string') then paths[#paths + 1] = addon.path .. 'exp_camps.lua' end
    paths[#paths + 1] = AshitaCore:GetInstallPath() .. 'addons\\infomanager\\exp_camps.lua'
    for _, p in ipairs(paths) do
        local chunk = loadfile(p)
        if (chunk ~= nil) then
            local ok, t = pcall(chunk)
            if (ok and type(t) == 'table') then C.data = t; return end
        end
    end
    C.data = {}
    C.err = 'exp_camps.lua was not found (it should be next to infomanager.lua).'
end

-- "28-32" -> 28, 32; "75+" -> 75, 99; anything else -> nil
local function LevelRange(s)
    local lo, hi = tostring(s or ''):match('(%d+)%s*%-%s*(%d+)')
    if (lo) then return tonumber(lo), tonumber(hi) end
    lo = tostring(s or ''):match('(%d+)%s*%+')
    if (lo) then return tonumber(lo), 99 end
    return nil
end

-- Camp types in the order the data first uses them (Party, Mana burn, Undead / cure burn, BST burn, BST solo).
local function Types()
    if (C.types) then return C.types end
    local seen, list = {}, {}
    for _, s in ipairs(C.data or {}) do
        local t = s.type or 'Party'
        if (not seen[t]) then seen[t] = true; list[#list + 1] = t end
    end
    C.types = list
    return list
end

local function TypeOk(s) return C.ctype == nil or (s.type or 'Party') == C.ctype end

-- Sorted list of every zone in the data, for the Zone dropdown.
local function Zones()
    if (C.zones) then return C.zones end
    local seen, list = {}, {}
    for _, s in ipairs(C.data or {}) do
        for _, row in ipairs(s.rows or {}) do
            local z = tostring(row.zone or '')
            if (z ~= '' and not seen[z]) then seen[z] = true; list[#list + 1] = z end
        end
    end
    table.sort(list, function(a, b) return a:lower() < b:lower() end)
    C.zones = list
    return list
end

-- Typed level range: "30-35" or a single level "30". Returns lo, hi or nil when empty/invalid.
local function TypedRange()
    local t = C.range[1]
    local a, b = t:match('^%s*(%d+)%s*%-%s*(%d+)%s*$')
    if (a) then
        a, b = tonumber(a), tonumber(b)
        if (a > b) then a, b = b, a end
        return a, b
    end
    a = t:match('^%s*(%d+)%s*$')
    if (a) then return tonumber(a), tonumber(a) end
    return nil
end

local function Matches(row, q, lvl, rlo, rhi)
    if (C.zone and row.zone ~= C.zone) then return false end
    if (rlo) then
        -- keep camps whose level range overlaps the typed range
        local lo, hi = LevelRange(row.level)
        if (lo == nil or lo > rhi or hi < rlo) then return false end
    end
    if (lvl) then
        local lo, hi = LevelRange(row.level)
        if (lo == nil or lvl < lo or lvl > hi) then return false end
    end
    if (q == '') then return true end
    for _, k in ipairs({ 'level', 'zone', 'camp', 'mobs', 'notes' }) do
        if (tostring(row[k] or ''):lower():find(q, 1, true)) then return true end
    end
    return false
end

local function Draw()
    if (C.data == nil) then Load() end
    if (C.err) then imgui.Text(C.err); return end
    local sections = C.data

    -- Filters, one per row with its label on the left so each box is easy to tell apart.
    local player = AshitaCore:GetMemoryManager():GetPlayer()
    local mainId = player:GetMainJob()
    local mainLvl = player:GetMainJobLevel()
    local LX = 130 -- x where every filter control starts

    imgui.Text('Camp type:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(300))
    if (imgui.BeginCombo('##campstype', C.ctype or 'All types')) then
        if (imgui.Selectable('All types##campstall', C.ctype == nil)) then C.ctype = nil end
        for _, p in ipairs(info.ABC(Types())) do local i, t = p[1], p[2]
            if (imgui.Selectable(t .. '##campst' .. i, C.ctype == t)) then
                C.ctype = t
                if (C.section > 0 and sections[C.section] and not TypeOk(sections[C.section])) then C.section = 0 end
            end
        end
        imgui.EndCombo()
    end

    imgui.Text('Section:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(300))
    local label = (C.section > 0 and sections[C.section]) and sections[C.section].title or 'All sections'
    if (imgui.BeginCombo('##campssection', label)) then
        if (imgui.Selectable('All sections##campsall', C.section == 0)) then C.section = 0 end
        for _, p in ipairs(info.ABC(sections)) do local i, s = p[1], p[2]
            if (TypeOk(s) and imgui.Selectable(s.title .. '##campsec' .. i, C.section == i)) then C.section = i end
        end
        imgui.EndCombo()
    end

    imgui.Text('Zone:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(300))
    if (imgui.BeginCombo('##campszone', C.zone or 'All zones')) then
        if (imgui.Selectable('All zones##campszall', C.zone == nil)) then C.zone = nil end
        for _, p in ipairs(info.ABC(Zones())) do local i, z = p[1], p[2]
            if (imgui.Selectable(z .. '##campz' .. i, C.zone == z)) then C.zone = z end
        end
        imgui.EndCombo()
    end

    imgui.Text('Text search:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(300))
    imgui.InputText('##campssearch', C.search, 64)
    imgui.SameLine(); imgui.TextDisabled('zone, camp, mob or notes')

    imgui.Text('Level range:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(80))
    imgui.InputText('##campsrange', C.range, 16)
    imgui.SameLine()
    if (C.range[1]:gsub('%s', '') ~= '' and TypedRange() == nil) then
        imgui.TextColored({ 1.0, 0.5, 0.4, 1.0 }, 'type like 30-35 or 30')
    else
        imgui.TextDisabled('like 30-35 or 30')
    end

    imgui.Text('My level:'); imgui.SameLine(info.Px(LX))
    imgui.Checkbox(string.format('Only camps for %s %d##campsmine', JobNames[mainId] or '?', mainLvl or 0), C.myLevel)

    if (imgui.Button('Clear filters##camps')) then
        C.ctype, C.section, C.zone, C.search[1], C.range[1], C.myLevel[1] = nil, 0, nil, '', '', false
    end
    imgui.Separator()

    if (C.section > 0 and sections[C.section] and (sections[C.section].intro or '') ~= '') then
        imgui.PushTextWrapPos(0)
        imgui.TextDisabled(sections[C.section].intro)
        imgui.PopTextWrapPos()
    end

    local q = C.search[1]:lower()
    local lvl = C.myLevel[1] and tonumber(mainLvl) or nil
    local rlo, rhi = TypedRange()
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable)
    local shown = 0
    if (imgui.BeginTable('##expcamps', 5, flags, { 0, -22 })) then
        imgui.TableSetupScrollFreeze(0, 1)
        imgui.TableSetupColumn('Level', ImGuiTableColumnFlags_WidthFixed, info.Px(50))
        imgui.TableSetupColumn('Zone')
        imgui.TableSetupColumn('Camp')
        imgui.TableSetupColumn('Mobs')
        imgui.TableSetupColumn('Notes')
        local st = info.SortHeader('expcamps', { 'Level', 'Zone', 'Camp', 'Mobs', 'Notes' }) -- sorts inside each section
        local function By(k) return function(r) return (r[k] ~= nil and r[k] ~= '') and tostring(r[k]) or nil end end
        local keys = { function(r) return tonumber(tostring(r.level or ''):match('%d+')) end, By('zone'), By('camp'), By('mobs'), By('notes') }
        for i, s in ipairs(sections) do
            if ((C.section == 0 or C.section == i) and TypeOk(s)) then
                local header = false
                local list = s.rows or {}
                if (st.col ~= nil) then
                    list = {}
                    for ri, row in ipairs(s.rows or {}) do list[ri] = row end
                    info.SortRows(list, st, keys)
                end
                for _, row in ipairs(list) do
                    if (Matches(row, q, lvl, rlo, rhi)) then
                        -- In "All sections", a gold row names each section before its camps.
                        if (C.section == 0 and not header) then
                            header = true
                            imgui.TableNextRow()
                            imgui.TableNextColumn()
                            imgui.TableNextColumn()
                            imgui.TextColored({ 1.0, 0.8, 0.3, 1.0 }, s.title)
                        end
                        shown = shown + 1
                        imgui.TableNextRow()
                        for _, k in ipairs({ 'level', 'zone', 'camp', 'mobs', 'notes' }) do
                            imgui.TableNextColumn()
                            imgui.TextWrapped(tostring(row[k] or ''))
                        end
                    end
                end
            end
        end
        imgui.EndTable()
    end
    imgui.TextDisabled(string.format('%d camps. From the HorizonXI wiki (EXP Camps and Beastmaster Leveling Guide), player guides: check camps in game.', shown))
end

return { Draw = Draw }
end)()
-- ===== Gil History tab =====
-- Every change to this character's gil is saved as a row: date and time, how much came in or went
-- out, the new balance, and where it came from or went to. The source is worked out from what
-- happened just before the change: a finished trade (with the other player's name), an NPC shop,
-- the Auction House, a bazaar (buyer or seller name), the delivery box, an NPC event, or a gil
-- drop in chat. Saved per character in gil_history.lua. Only changes seen while the addon runs.
info.gilhist = (function()
local FILE = infoDir .. '\\gil_history.lua'
local MAX_ROWS = 3000       -- per character; the oldest rows drop off past this
local CONTEXT_SECS = 20     -- how long a trade / shop / AH action can explain a gil change
local H = {
    all = nil,              -- { [char] = { last = balance, rows = { {t, d, b, src, who}, ... } } }
    seen = nil,             -- last committed balance this session
    seenChar = nil,
    pending = nil, pendingAt = 0,
    nextCheck = 0,
    zoning = false, zoneInAt = 0,
    ctx = {},               -- [kind] = { at = clock, src = 'Trade', who = 'Name' }
    lastKill = nil,         -- { at, name } from "X defeats the Y."
    -- filters
    fChar = nil, fDir = 0, fSrc = nil, fWho = nil, fDate = 0, fMonth = nil,
    search = { '' },
}
local DIRS = { 'All', 'Received', 'Sent' }
local DATES = { 'All dates', 'Today', 'Yesterday', 'Last 7 days', 'Last 30 days' }

local function Load()
    local saved = ReadInfo(FILE)
    -- A save cut short (game closed or crashed while writing): use the last good copy.
    if (type(saved) ~= 'table' and info.C ~= nil) then saved = info.C.Load('gil_history.lua') end
    H.all = (type(saved) == 'table') and saved or {}
end

local function Save()
    -- Written to a new file first and swapped in, keeping the old one as .bak (a crash can't wipe it).
    if (info.C ~= nil and info.C.Save('gil_history.lua', H.all)) then return end
    ashita.fs.create_dir(infoDir)
    local f = io.open(FILE, 'w')
    if (not f) then return end
    f:write('return ' .. Serialize(H.all))
    f:close()
end

local function CharName()
    local nm = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (nm == nil or nm == '') then return nil end
    return nm
end

local function EntityName(idx)
    if (idx == nil or idx <= 0) then return nil end
    local ok, nm = pcall(function() return AshitaCore:GetMemoryManager():GetEntity():GetName(idx) end)
    if (ok and type(nm) == 'string' and nm ~= '') then return nm end
    return nil
end

local function TargetName()
    local ok, idx = pcall(function() return AshitaCore:GetMemoryManager():GetTarget():GetTargetIndex(0) end)
    if (ok) then return EntityName(idx) end
    return nil
end

local function PacketName(data, offset)
    local s = data:sub(offset + 1, offset + 16):gsub('%z.*$', '')
    if (s == '') then return nil end
    return s
end

local function SetCtx(kind, src, who)
    H.ctx[kind] = { at = os.clock(), src = src, who = who }
end

-- What explains a gil change right now: the most recent action within CONTEXT_SECS. A gil drop or
-- reward line in chat, then an NPC event, only count when nothing more specific happened.
local function Explain()
    local now = os.clock()
    local best
    for kind, c in pairs(H.ctx) do
        if (now - c.at <= CONTEXT_SECS) then
            local weight = (kind == 'event') and 1 or ((kind == 'chat') and 2 or 3)
            if (best == nil or weight > best.w or (weight == best.w and c.at > best.c.at)) then
                best = { w = weight, c = c }
            end
        end
    end
    if (best == nil) then return 'Other', nil end
    return best.c.src, best.c.who
end

local function Record(char, old, new)
    local src, who = Explain()
    local e = H.all[char]
    e.rows = e.rows or {}
    e.rows[#e.rows + 1] = { t = os.time(), d = new - old, b = new, src = src, who = who }
    -- Items that came or went just before (shop purchase, trade, NPC reward ...), from im_history.lua.
    if (info.itemhist ~= nil) then
        local okI, txt = pcall(info.itemhist.RecentText, 15)
        if (okI and txt ~= nil and txt ~= '') then e.rows[#e.rows].items = txt end
    end
    while (#e.rows > MAX_ROWS) do table.remove(e.rows, 1) end
    -- A trade or purchase only explains one change.
    for kind, c in pairs(H.ctx) do
        if (kind ~= 'event') then H.ctx[kind] = nil end
    end
end

-- Called every frame: reads gil twice a second and commits a change once it has held steady
-- for a moment (a 0 must hold 5 seconds, since bags read empty for a moment while zoning).
local function Tick()
    local now = os.clock()
    if (now < H.nextCheck) then return end
    H.nextCheck = now + 0.5
    if (H.zoning or now - H.zoneInAt < 3) then return end
    local char = CharName()
    if (char == nil) then return end
    local ok, gil = pcall(GetGil)
    if (not ok or type(gil) ~= 'number') then return end
    if (H.all == nil) then Load() end
    local e = H.all[char]
    if (e == nil) then e = { rows = {} }; H.all[char] = e end

    if (H.seenChar ~= char) then
        -- Logged in or switched characters: start from the current balance.
        H.seenChar, H.seen, H.pending = char, gil, nil
        if (e.last ~= gil) then
            -- Gil changed while the addon wasn't running (reloaded, or turned off): one row for it.
            if (type(e.last) == 'number') then
                e.rows = e.rows or {}
                e.rows[#e.rows + 1] = { t = os.time(), d = gil - e.last, b = gil, src = 'While the addon was off' }
                while (#e.rows > MAX_ROWS) do table.remove(e.rows, 1) end
            end
            e.last = gil
            Save()
        end
        return
    end
    if (gil == H.seen) then H.pending = nil; return end
    if (H.pending ~= gil) then H.pending, H.pendingAt = gil, now; return end
    local hold = (gil == 0) and 5 or 1
    if (now - H.pendingAt < hold) then return end
    Record(char, H.seen, gil)
    H.seen, H.pending = gil, nil
    e.last = gil
    Save()
end

local function OnPacketIn(e)
    local id = e.id
    if (id == 0x00B) then H.zoning = true; return end
    if (id == 0x00A) then H.zoning = false; H.zoneInAt = os.clock(); return end
    local ok = pcall(function()
        if (id == 0x021) then
            -- Someone asked to trade with you.
            H.tradeWith = EntityName(struct.unpack('H', e.data, 0x08 + 1))
        elseif (id == 0x022) then
            local kind = struct.unpack('I', e.data, 0x08 + 1)
            local who = EntityName(struct.unpack('H', e.data, 0x0C + 1)) or H.tradeWith
            if (who) then H.tradeWith = who end
            if (kind == 9) then SetCtx('trade', 'Trade', H.tradeWith) end
        elseif (id == 0x106) then
            -- Your purchase from someone's bazaar went through.
            if (struct.unpack('I', e.data, 0x04 + 1) == 0) then
                SetCtx('bazaar', 'Bazaar', PacketName(e.data, 0x08) or H.bazaarOf)
            end
        elseif (id == 0x109) then
            -- Someone bought from your bazaar.
            SetCtx('bazaar', 'Bazaar', PacketName(e.data, 0x10))
        elseif (id == 0x04C) then
            SetCtx('ah', 'Auction House', nil)
        elseif (id == 0x04B) then
            SetCtx('dbox', 'Delivery box', nil)
        elseif (id == 0x032 or id == 0x033 or id == 0x034) then
            SetCtx('event', 'NPC', TargetName())
        end
    end)
    return ok
end

local function OnPacketOut(e)
    local id = e.id
    pcall(function()
        if (id == 0x032) then
            H.tradeWith = EntityName(struct.unpack('H', e.data, 0x08 + 1))
        elseif (id == 0x036) then
            SetCtx('npctrade', 'NPC trade', EntityName(struct.unpack('H', e.data, 0x3A + 1)) or TargetName())
        elseif (id == 0x083 or id == 0x085) then
            SetCtx('shop', 'NPC shop', TargetName())
        elseif (id == 0x04E) then
            SetCtx('ah', 'Auction House', nil)
        elseif (id == 0x04D) then
            SetCtx('dbox', 'Delivery box', nil)
        elseif (id == 0x105) then
            H.bazaarOf = EntityName(struct.unpack('H', e.data, 0x08 + 1))
        elseif (id == 0x106) then
            SetCtx('bazaar', 'Bazaar', H.bazaarOf)
        end
    end)
end

-- Gil drops and rewards in chat: "You obtain 120 gil." / "Name obtains 40 gil."
local function OnText(e)
    if (ChatModes[(e.mode or 0) % 256]) then return end -- players talking
    local line = CleanLine(tostring(e.message or ''))
    if (line == '') then return end
    local low = line:lower()
    local mob = line:match(' defeats the (.-)%.') or line:match(' defeat the (.-)%.')
    if (mob ~= nil) then H.lastKill = { at = os.clock(), name = mob }; return end
    if (low:find('obtains? [%d,]+ gil')) then
        local ev = H.ctx.event
        if (ev and os.clock() - ev.at <= CONTEXT_SECS) then
            SetCtx('chat', 'Quest / NPC reward', ev.who)
        elseif (H.lastKill and os.clock() - H.lastKill.at <= 120) then
            SetCtx('chat', 'Monster drop', H.lastKill.name)
        else
            SetCtx('chat', 'Found / reward', nil)
        end
    end
end

-- ---------- Drawing ----------
local function DayStart(t)
    local d = os.date('*t', t)
    d.hour, d.min, d.sec = 0, 0, 0
    return os.time(d)
end

-- 'YYYY-MM' of a time. Remembered per quarter hour: asking Windows for the date of thousands of rows
-- every frame was most of the History tab's lag.
local monthOf = {}
local function MonthOf(t)
    local k = math.floor((t or 0) / 900)
    local m = monthOf[k]
    if (m == nil) then m = os.date('%Y-%m', t or 0); monthOf[k] = m end
    return m
end
local todayAt, todayStart = nil, 0
local function Today()
    local now = os.time()
    if (todayAt ~= now) then todayAt, todayStart = now, DayStart(now) end
    return todayStart
end

local function DateOk(S, t)
    if (S.fMonth) then return MonthOf(t) == S.fMonth end
    if (S.fDate == 0) then return true end
    local today = Today()
    if (S.fDate == 1) then return t >= today end
    if (S.fDate == 2) then return t >= today - 86400 and t < today end
    if (S.fDate == 3) then return t >= today - 6 * 86400 end
    if (S.fDate == 4) then return t >= today - 29 * 86400 end
    return true
end

-- All rows, as saved, with their character name attached.
local function AllRows()
    local out = {}
    for char, e in pairs(H.all) do
        if (type(e) == 'table' and type(e.rows) == 'table' and (H.fChar == nil or H.fChar == char)) then
            for _, r in ipairs(e.rows) do out[#out + 1] = { char = char, r = r } end
        end
    end
    return out
end

local function Combo(id, label, current, list, width)
    local pick = nil
    imgui.SetNextItemWidth(width or 220)
    if (imgui.BeginCombo(id, current)) then
        local order = list.keep and info.ABC(list, function(_, i) return string.format('%05d', i) end) or info.ABC(list, nil, true)
        for _, p in ipairs(order) do local i, v = p[1], p[2]
            if (imgui.Selectable(v[1] .. '##' .. id .. i, v[1] == current)) then pick = v end
        end
        imgui.EndCombo()
    end
    return pick
end

-- The newest `max` rows, newest first. Rows are saved in the order they happened, so rows from the
-- same second keep that order (table.sort alone would shuffle them).
-- get(row) gives the saved row when `rows` holds wrappers around them.
local function Newest(rows, max, get)
    local inOrder, last = true, nil
    for _, r in ipairs(rows) do
        local t = (get and get(r) or r).t or 0
        if (last ~= nil and t < last) then inOrder = false; break end
        last = t
    end
    if (inOrder) then -- the usual case: no sort needed
        local out = {}
        for i = #rows, math.max(1, #rows - max + 1), -1 do out[#out + 1] = rows[i] end
        return out
    end
    local at = {}
    for i, r in ipairs(rows) do at[r] = i end
    table.sort(rows, function(a, b)
        local x, y = (get and get(a) or a).t or 0, (get and get(b) or b).t or 0
        if (x ~= y) then return x > y end
        return at[a] > at[b]
    end)
    for i = #rows, max + 1, -1 do rows[i] = nil end
    return rows
end
local sortedSets = setmetatable({}, { __mode = 'k' }) -- a set is complete before it is first sorted
local function SortedSet(set)
    if (sortedSets[set] ~= nil) then return sortedSets[set] end
    local t = {}
    for k in pairs(set) do t[#t + 1] = k end
    table.sort(t, function(a, b) return a:lower() < b:lower() end)
    sortedSets[set] = t
    return t
end

-- ----- shared by every History page, so they stay quick with thousands of rows -----
-- What a page shows (S.view) is worked out again only when a filter changes (key: a list of them) or
-- rows came in (sig), the latter at most twice a second. build() returns a table.
local function View(S, key, sig, build)
    for i = 1, key.n do key[i] = tostring(key[i]) end
    local k = table.concat(key, '\1', 1, key.n) .. '\1' .. tostring(Today())
    local v = S.view
    if (v ~= nil and v.key == k and (v.sig == sig or os.clock() - v.at < 0.5)) then return v end
    v = build()
    v.key, v.sig, v.at = k, sig, os.clock()
    S.view = v
    return v
end
-- Changes when rows are added to (or drop off) the saved rows of this character (nil: all of them).
local function Sig(all, char)
    local out = {}
    for c, e in pairs(all or {}) do
        if ((char == nil or c == char) and type(e) == 'table' and type(e.rows) == 'table') then
            out[#out + 1] = #e.rows .. tostring(e.rows[#e.rows])
        end
    end
    return table.concat(out, ' ')
end
-- v.shown in the order picked with the column headers, sorted once per choice.
local function Sorted(v, st, keys)
    if (st == nil or st.col == nil) then return v.shown end
    if (v.sorted == nil or v.sortCol ~= st.col or v.sortAsc ~= st.asc) then
        local t = {}
        for i, r in ipairs(v.shown) do t[i] = r end
        v.sorted, v.sortCol, v.sortAsc = info.SortRows(t, st, keys), st.col, st.asc
    end
    return v.sorted
end
-- Draws the rows of the open (scrolling) table: draw(row) fills in the columns. Only the rows in
-- sight are drawn, with one empty row as tall as all those above them and one for those below.
-- The first few times everything is drawn, so the columns fit their widest text and the height of
-- each row (chat lines wrap) is known.
local clips = {}
local function DrawRows(id, rows, draw)
    local function Num(f) local ok, n = pcall(f); return (ok and type(n) == 'number') and n or nil end
    local line = Num(imgui.GetTextLineHeight)
    local S = clips[id]
    if (S == nil or S.line ~= line) then S = { n = 0, line = line, h = setmetatable({}, { __mode = 'k' }) }; clips[id] = S end
    S.n = S.n + 1
    local function Key(x) return (type(x.r) == 'table') and x.r or x end
    local function Height(x) return S.h[Key(x)] or S.avg end
    local first, last, before, after = 1, #rows, 0, 0
    local top, view = Num(imgui.GetScrollY), Num(imgui.GetWindowHeight)
    if (S.n > 5 and S.avg ~= nil and top ~= nil and view ~= nil and #rows > 60) then
        local lo, hi, y = top - 300, top + view + 300, 0
        for i, x in ipairs(rows) do
            local h = Height(x)
            if (y + h < lo) then first, before = i + 1, y + h
            elseif (y > hi) then after = after + h
            else last = i end
            y = y + h
        end
        if (first > #rows) then first, last, before, after = 1, #rows, 0, 0 end -- the list just got shorter
        -- The empty row counts for the striped background: start on an even row to keep the stripes.
        if (first > 1 and first % 2 == 1) then first = first - 1; before = before - Height(rows[first]) end
    end
    if (before > 0) then imgui.TableNextRow(0, before) end
    local lastY, sum, count = nil, 0, 0
    for i = first, last do
        imgui.TableNextRow()
        imgui.TableSetColumnIndex(0)
        local ok, _, y = pcall(imgui.GetCursorScreenPos)
        if (not ok or type(y) ~= 'number') then y = nil end
        if (y ~= nil and lastY ~= nil and y > lastY) then
            S.h[Key(rows[i - 1])] = y - lastY
            sum, count = sum + y - lastY, count + 1
        end
        lastY = y
        draw(rows[i])
    end
    if (count > 0 and (S.avg == nil or S.n <= 5)) then S.avg = sum / count end
    if (after > 0) then imgui.TableNextRow(0, after) end
end

local function MonthLabel(ym)
    return os.date('%B %Y', os.time({ year = tonumber(ym:sub(1, 4)), month = tonumber(ym:sub(6, 7)), day = 1, hour = 12 }))
end

-- Date dropdown: All dates, Today, Yesterday, Last 7 / 30 days, then each month in `months`
-- (a set of 'YYYY-MM'), newest first. Keeps its choice in S.fDate / S.fMonth.
local function DateCombo(id, S, months)
    local list = { keep = true } -- dates stay in date order
    for i, v in ipairs(DATES) do list[#list + 1] = { v, i - 1 } end
    local mlist = SortedSet(months)
    for i = #mlist, 1, -1 do list[#list + 1] = { MonthLabel(mlist[i]), nil, mlist[i] } end
    local p = Combo(id, 'Date', S.fMonth and MonthLabel(S.fMonth) or DATES[(S.fDate or 0) + 1], list)
    if (p) then
        if (p[3]) then S.fMonth, S.fDate = p[3], 0 else S.fMonth, S.fDate = nil, p[2] end
    end
end

local function Draw()
    if (H.all == nil) then Load() end
    H.fChar = info.HistChar() -- the character picked at the top of the window
    local char = H.fChar
    local function Build()
    local rows = AllRows()

    -- Choices for the dropdowns come from the history itself.
    local srcs, whos, months = {}, {}, {}
    for _, x in ipairs(rows) do
        srcs[x.r.src or 'Other'] = true
        if (x.r.who) then whos[x.r.who] = true end
        months[MonthOf(x.r.t)] = true
    end
    local q = H.search[1]:lower():gsub(',', '')
    local shown, gotIn, gotOut = {}, 0, 0
    for _, x in ipairs(rows) do
        local r = x.r
        local d = r.d or 0
        local ok = (H.fDir == 0 or (H.fDir == 1 and d > 0) or (H.fDir == 2 and d < 0))
            and (H.fSrc == nil or (r.src or 'Other') == H.fSrc)
            and (H.fWho == nil or r.who == H.fWho)
            and DateOk(H, r.t or 0)
        if (ok and q ~= '') then
            local hay = ((r.who or '') .. ' ' .. (r.src or '') .. ' ' .. x.char .. ' ' .. tostring(math.abs(d)) .. ' ' .. (r.items or '')):lower()
            ok = hay:find(q, 1, true) ~= nil
        end
        if (ok) then
            shown[#shown + 1] = x
            if (d > 0) then gotIn = gotIn + d else gotOut = gotOut - d end
        end
    end
    return { count = #rows, srcs = srcs, whos = whos, months = months, gotIn = gotIn, gotOut = gotOut,
        shown = Newest(shown, #shown, function(x) return x.r end) }
    end
    local function Get()
        H.fChar = char
        return View(H, { n = 7, char, H.fDir, H.fSrc, H.fWho, H.fDate, H.fMonth, H.search[1] }, Sig(H.all, char), Build)
    end
    local v = Get()
    local srcs, whos, months = v.srcs, v.whos, v.months

    local LX = 110
    local p, list

    imgui.Text('Direction:'); imgui.SameLine(info.Px(LX))
    list = {}
    for i, v in ipairs(DIRS) do list[i] = { v, i - 1 } end
    p = Combo('##ghdir', 'Direction', DIRS[H.fDir + 1], list)
    if (p) then H.fDir = p[2] end

    imgui.Text('Source:'); imgui.SameLine(info.Px(LX))
    list = { { 'All sources' } }
    for _, s in ipairs(SortedSet(srcs)) do list[#list + 1] = { s, s } end
    p = Combo('##ghsrc', 'Source', H.fSrc or 'All sources', list)
    if (p) then H.fSrc = p[2] end

    imgui.Text('From / to:'); imgui.SameLine(info.Px(LX))
    list = { { 'Anyone' } }
    for _, s in ipairs(SortedSet(whos)) do list[#list + 1] = { s, s } end
    p = Combo('##ghwho', 'From / to', H.fWho or 'Anyone', list)
    if (p) then H.fWho = p[2] end

    imgui.Text('Date:'); imgui.SameLine(info.Px(LX))
    DateCombo('##ghdate', H, months)

    imgui.Text('Text search:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##ghsearch', H.search, 64)
    imgui.SameLine(); imgui.TextDisabled('name, source, item or amount')

    if (imgui.Button('Clear filters##gh')) then
        H.fChar, H.fDir, H.fSrc, H.fWho, H.fDate, H.fMonth, H.search[1] = nil, 0, nil, nil, 0, nil, ''
    end
    imgui.Separator()

    v = Get() -- a filter may just have changed
    local shown, gotIn, gotOut = v.shown, v.gotIn, v.gotOut

    imgui.Text(string.format('%d rows   Received: %s   Sent: %s   Net: %s%s', #shown,
        FormatNumber(gotIn), FormatNumber(gotOut), (gotIn - gotOut) < 0 and '-' or '+', FormatNumber(math.abs(gotIn - gotOut))))

    if (v.count == 0) then
        imgui.TextDisabled('No gil changes recorded yet. Changes are saved from now on while the addon runs.')
    end

    local cols = { 'Date and time', 'Amount', 'Source', 'From / to', 'Items', 'Balance' }
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable, ImGuiTableFlags_SizingFixedFit or 0x2000) -- columns fit their text
    if (#shown == 0) then info.EmptyTable('##gilhist', 'gilhist', cols)
    elseif (imgui.BeginTable('##gilhist', #cols, flags, { 0, -4 })) then
        imgui.TableSetupScrollFreeze(0, 1)
        for _, c in ipairs(cols) do imgui.TableSetupColumn(c) end
        local st = info.SortHeader('gilhist', cols)
        shown = Sorted(v, st, {
            function(x) return x.r.t or 0 end,
            function(x) return x.r.d or 0 end,
            function(x) return x.r.src or 'Other' end,
            function(x) return x.r.who end,
            function(x) return x.r.items end,
            function(x) return x.r.b or 0 end,
        })
        DrawRows('gilhist', shown, function(x)
            local r = x.r
            local d = r.d or 0
            imgui.TableSetColumnIndex(0); imgui.Text(os.date('%Y-%m-%d %H:%M:%S', r.t or 0))
            imgui.TableSetColumnIndex(1)
            if (d >= 0) then
                imgui.TextColored({ 0.45, 0.9, 0.45, 1.0 }, '+' .. FormatNumber(d))
            else
                imgui.TextColored({ 1.0, 0.5, 0.45, 1.0 }, '-' .. FormatNumber(-d))
            end
            imgui.TableSetColumnIndex(2); imgui.Text(r.src or 'Other')
            imgui.TableSetColumnIndex(3); imgui.Text(r.who or '')
            imgui.TableSetColumnIndex(4); imgui.Text(r.items or '')
            if (r.items and imgui.IsItemHovered()) then ((info.C and info.C.DataTip) or imgui.SetTooltip)(r.items) end
            imgui.TableSetColumnIndex(5); imgui.Text(FormatNumber(r.b or 0))
        end)
        imgui.EndTable()
    end
end

-- Adds item text to this character's latest gil row if it was recorded in the last `secs` seconds.
local function Attach(char, text, secs)
    if (H.all == nil) then Load() end
    local e = H.all[char]
    local r = e and e.rows and e.rows[#e.rows]
    if (r == nil or os.time() - (r.t or 0) > (secs or 15)) then return false end
    r.items = (r.items and r.items ~= '') and (r.items .. ', ' .. text) or text
    H.view = nil
    Save()
    return true
end

return { Tick = Tick, Draw = Draw, OnPacketIn = OnPacketIn, OnPacketOut = OnPacketOut, OnText = OnText, H = H,
    Combo = Combo, SortedSet = SortedSet, Newest = Newest, DateCombo = DateCombo, DateOk = DateOk, MonthOf = MonthOf, View = View, Sig = Sig, Sorted = Sorted, DrawRows = DrawRows, Explain = Explain, Attach = Attach }
end)()
-- ===== end Gil History tab =====
-- History tab: Gil, EXP and Item history in one tab, picked with a dropdown. Item history is
-- in im_history.lua (info.itemhist); without it only Gil and EXP are offered.
info.historyKind = 'Chat' -- History opens on Chat (user's ask)
function info.DrawHistory()
    local kinds = { 'Gil', 'EXP' }
    if (info.itemhist ~= nil) then kinds[#kinds + 1] = 'Items' end
    if (info.chathist ~= nil) then kinds[#kinds + 1] = 'Chat' end
    for k in pairs(info.historyViews or {}) do kinds[#kinds + 1] = k end -- Parties, Combat, Abilities (modules)
    table.sort(kinds)
    if (info.historyKind == nil or info.historyKind == '') then info.historyKind = (info.chathist ~= nil) and 'Chat' or 'Gil' end
    imgui.Text('History:'); imgui.SameLine(info.Px(110))
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('##histkind', info.historyKind)) then
        for _, k in ipairs(kinds) do
            if (imgui.Selectable(k .. '##hk' .. k, k == info.historyKind)) then info.historyKind = k end
        end
        imgui.EndCombo()
    end
    imgui.Separator()
    -- Some room between the columns (user's ask): wider cell padding for every History table.
    local padded = pcall(imgui.PushStyleVar, ImGuiStyleVar_CellPadding, { 12, 3 })
    local okD, errD = pcall(function()
        if (info.historyKind == 'EXP') then info.exphist.Draw()
        elseif (info.historyKind == 'Items' and info.itemhist ~= nil) then info.itemhist.Draw()
        elseif (info.historyKind == 'Chat' and info.chathist ~= nil) then info.chathist.Draw()
        elseif (info.historyViews ~= nil and info.historyViews[info.historyKind] ~= nil) then info.historyViews[info.historyKind]()
        else info.gilhist.Draw() end
    end)
    if (padded) then imgui.PopStyleVar(1) end
    if (not okD) then error(errD, 0) end
end
-- ===== Exp History tab =====
-- Every EXP or limit point gain (and EXP lost on death, and level ups) read from chat, saved as a
-- row: date and time, amount, type, EXP chain number, what it came from (the monster defeated just
-- before, or a training regime) and your job and level then. Saved per character in exp_history.lua.
info.exphist = (function()
local FILE = infoDir .. '\\exp_history.lua'
local MAX_ROWS = 5000
local G = info.gilhist
local X = {
    all = nil,              -- { [char] = { rows = { {t, a, k, c, src, job} } } }  k = kind
    lastKill = nil,         -- { at, name }
    regimeAt = -1000,
    dirty = false, saveAt = 0,
    fChar = nil, fKind = nil, fSrc = nil, fJob = nil, fDate = 0, fMonth = nil,
    search = { '' },
}
local KINDS = { 'EXP', 'Limit points', 'EXP lost', 'Level up', 'Level down' }

local function Load()
    local saved = ReadInfo(FILE)
    if (type(saved) ~= 'table' and info.C ~= nil) then saved = info.C.Load('exp_history.lua') end -- last good copy
    X.all = (type(saved) == 'table') and saved or {}
end

local function Save()
    X.dirty = false
    if (info.C ~= nil and info.C.Save('exp_history.lua', X.all)) then return end -- safe swap, old file kept as .bak
    ashita.fs.create_dir(infoDir)
    local f = io.open(FILE, 'w')
    if (not f) then return end
    f:write('return ' .. Serialize(X.all))
    f:close()
end

local function JobNow()
    local ok, txt = pcall(function()
        local p = AshitaCore:GetMemoryManager():GetPlayer()
        return (JobNames[p:GetMainJob()] or '?') .. tostring(p:GetMainJobLevel() or '')
    end)
    return ok and txt or nil
end

local function Add(kind, amount, chain)
    local me = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (me == nil or me == '') then return end
    if (X.all == nil) then Load() end
    local e = X.all[me]
    if (e == nil) then e = { rows = {} }; X.all[me] = e end
    e.rows = e.rows or {}
    local now = os.clock()
    local src
    if (kind == 'EXP lost' or kind == 'Level down') then
        src = 'Death'
    elseif (now - X.regimeAt <= 10) then
        src = 'Training regime'
    elseif (X.lastKill and now - X.lastKill.at <= 30) then
        src = X.lastKill.name
    else
        src = 'Other'
    end
    e.rows[#e.rows + 1] = { t = os.time(), a = amount, k = kind, c = chain, src = src, job = JobNow() }
    while (#e.rows > MAX_ROWS) do table.remove(e.rows, 1) end
    -- Saved a few seconds later so a burst of messages is written once.
    X.dirty, X.saveAt = true, now + 3
end

local function OnText(e)
    if (ChatModes[(e.mode or 0) % 256]) then return end -- players talking
    local line = CleanLine(tostring(e.message or ''))
    if (line == '') then return end
    local me = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    if (me == nil or me == '') then return end

    local mob = line:match(' defeats the (.-)%.') or line:match(' defeat the (.-)%.')
    if (mob ~= nil) then X.lastKill = { at = os.clock(), name = mob }; return end
    if (line:lower():find('training regime')) then X.regimeAt = os.clock() end

    local chain = tonumber(line:match('[Cc]hain #(%d+)'))
    local who, n = line:match('(%a+) gains? (%d+) experience points?')
    if (who == me) then Add('EXP', tonumber(n), chain); return end
    who, n = line:match('(%a+) gains? (%d+) limit points?')
    if (who == me) then Add('Limit points', tonumber(n), chain); return end
    who = line:match('(%a+) gains? a limit point')
    if (who == me) then Add('Limit points', 1, chain); return end
    who, n = line:match('(%a+) loses? (%d+) experience points?')
    if (who == me) then Add('EXP lost', -tonumber(n), nil); return end
    who, n = line:match('(%a+) attains? level (%d+)')
    if (who == me) then Add('Level up', tonumber(n), nil); return end
    who, n = line:match('(%a+) falls? to level (%d+)')
    if (who == me) then Add('Level down', tonumber(n), nil); return end
end

local function Tick()
    if (X.dirty and os.clock() >= X.saveAt) then Save() end
end

local function IsLevel(k) return k == 'Level up' or k == 'Level down' end

local function Draw()
    if (X.all == nil) then Load() end
    X.fChar = info.HistChar() -- the character picked at the top of the window
    local pick = X.fChar
    local function Build()
    local rows = {}
    local srcs, jobs, months = {}, {}, {}
    for char, e in pairs(X.all) do
        if (type(e) == 'table' and type(e.rows) == 'table' and (pick == nil or pick == char)) then
            for _, r in ipairs(e.rows) do
                rows[#rows + 1] = { char = char, r = r }
                srcs[r.src or 'Other'] = true
                if (r.job) then jobs[(r.job:match('^%a+'))] = true end
                months[G.MonthOf(r.t)] = true
            end
        end
    end
    local q = X.search[1]:lower():gsub(',', '')
    local shown, exp, lp, kills = {}, 0, 0, 0
    for _, x in ipairs(rows) do
        local r = x.r
        local ok = (X.fKind == nil or r.k == X.fKind)
            and (X.fSrc == nil or (r.src or 'Other') == X.fSrc)
            and (X.fJob == nil or (r.job or ''):match('^%a+') == X.fJob)
            and G.DateOk(X, r.t or 0)
        if (ok and q ~= '') then
            local hay = ((r.src or '') .. ' ' .. (r.job or '') .. ' ' .. (r.k or '') .. ' ' .. x.char .. ' ' .. tostring(r.a or '')):lower()
            ok = hay:find(q, 1, true) ~= nil
        end
        if (ok) then
            shown[#shown + 1] = x
            if (r.k == 'EXP' or r.k == 'EXP lost') then exp = exp + (r.a or 0) end
            if (r.k == 'Limit points') then lp = lp + (r.a or 0) end
            if (r.k == 'EXP' or r.k == 'Limit points') then kills = kills + 1 end
        end
    end
    return { count = #rows, srcs = srcs, jobs = jobs, months = months, exp = exp, lp = lp, kills = kills,
        shown = G.Newest(shown, #shown, function(x) return x.r end) }
    end
    local function Get()
        return G.View(X, { n = 7, pick, X.fKind, X.fSrc, X.fJob, X.fDate, X.fMonth, X.search[1] }, G.Sig(X.all, pick), Build)
    end
    local v = Get()
    local srcs, jobs, months = v.srcs, v.jobs, v.months

    local LX = 110
    local p, list

    imgui.Text('Type:'); imgui.SameLine(info.Px(LX))
    list = { { 'All types' } }
    for _, k in ipairs(KINDS) do list[#list + 1] = { k, k } end
    p = G.Combo('##xhkind', 'Type', X.fKind or 'All types', list)
    if (p) then X.fKind = p[2] end

    imgui.Text('From:'); imgui.SameLine(info.Px(LX))
    list = { { 'Anything' } }
    for _, s in ipairs(G.SortedSet(srcs)) do list[#list + 1] = { s, s } end
    p = G.Combo('##xhsrc', 'From', X.fSrc or 'Anything', list)
    if (p) then X.fSrc = p[2] end

    imgui.Text('Job:'); imgui.SameLine(info.Px(LX))
    list = { { 'All jobs' } }
    for _, s in ipairs(G.SortedSet(jobs)) do list[#list + 1] = { s, s } end
    p = G.Combo('##xhjob', 'Job', X.fJob or 'All jobs', list)
    if (p) then X.fJob = p[2] end

    imgui.Text('Date:'); imgui.SameLine(info.Px(LX))
    G.DateCombo('##xhdate', X, months)

    imgui.Text('Text search:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##xhsearch', X.search, 64)
    imgui.SameLine(); imgui.TextDisabled('monster, job or amount')

    if (imgui.Button('Clear filters##xh')) then
        X.fChar, X.fKind, X.fSrc, X.fJob, X.fDate, X.fMonth, X.search[1] = nil, nil, nil, nil, 0, nil, ''
    end
    imgui.Separator()

    v = Get() -- a filter may just have changed
    local shown, exp, lp, kills = v.shown, v.exp, v.lp, v.kills
    imgui.Text(string.format('%d rows   EXP: %s   Limit points: %s   Average per gain: %s', #shown,
        FormatNumber(exp), FormatNumber(lp), kills > 0 and FormatNumber(math.floor((exp + lp) / kills + 0.5)) or '0'))

    if (v.count == 0) then
        imgui.TextDisabled('No EXP recorded yet. Gains are saved from now on while the addon runs.')
    end

    local cols = { 'Date and time', 'Amount', 'Chain', 'From', 'Job' }
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable, ImGuiTableFlags_SizingFixedFit or 0x2000) -- columns fit their text
    if (#shown == 0) then info.EmptyTable('##exphist', 'exphist', cols)
    elseif (imgui.BeginTable('##exphist', #cols, flags, { 0, -4 })) then
        imgui.TableSetupScrollFreeze(0, 1)
        for _, c in ipairs(cols) do imgui.TableSetupColumn(c) end
        local st = info.SortHeader('exphist', cols)
        shown = G.Sorted(v, st, {
            function(x) return x.r.t or 0 end,
            function(x) return x.r.a or 0 end,
            function(x) return x.r.c end,
            function(x) return x.r.src or 'Other' end,
            function(x) return x.r.job end,
        })
        G.DrawRows('exphist', shown, function(x)
            local r = x.r
            imgui.TableSetColumnIndex(0); imgui.Text(os.date('%Y-%m-%d %H:%M:%S', r.t or 0))
            imgui.TableSetColumnIndex(1)
            if (IsLevel(r.k)) then
                imgui.Text('Lv ' .. tostring(r.a or '?'))
            elseif ((r.a or 0) < 0) then
                imgui.TextColored({ 1.0, 0.5, 0.45, 1.0 }, '-' .. FormatNumber(-(r.a or 0)))
            else
                imgui.TextColored({ 0.45, 0.9, 0.45, 1.0 }, '+' .. FormatNumber(r.a or 0))
            end
            imgui.TableSetColumnIndex(2); imgui.Text(r.c and ('#' .. r.c) or '')
            imgui.TableSetColumnIndex(3); imgui.Text(r.src or 'Other')
            imgui.TableSetColumnIndex(4); imgui.Text(r.job or '')
        end)
        imgui.EndTable()
    end
end

return { OnText = OnText, Tick = Tick, Draw = Draw, Save = Save, X = X }
end)()
-- ===== end Exp History tab =====
-- ===== Settings tab =====
-- Turns tabs and background checks on or off. Saved in window_settings.lua: hiddenTabs[name] and
-- off[key]. A hidden History or Metrics tab also stops that tab's recording.
info.settings = (function()
local TABS = { 'Status', 'Jobs', 'Skills', 'Rank', 'Currencies', 'Resets', 'Warps',
    'Key Items', 'Quests', 'Missions', 'Items', 'LFP', 'History', 'Lookup', 'Exp Camps', 'Metrics', 'Reminders' }
-- Tabs whose background work stops when the tab is hidden.
local TAB_WORK = {
    ['Items'] = 'saving bag contents for the Items tab and /find',
    ['History'] = 'recording gil, EXP and item changes',
    ['Metrics'] = 'the damage parser running in the background',
    ['Currencies'] = 'saving currencies from the Currencies menus',
    ['Key Items'] = 'saving key items (unless Resets, To-Do, Trials or Battlefields is still on)',
    ['Quests'] = 'saving the quest log (unless Missions, Jobs, Trials or Battlefields is still on)',
    ['Missions'] = 'saving the mission log (unless Quests, Jobs, Trials or Battlefields is still on)',
    ['Skills'] = 'reading skill-ups from chat',
    ['Rank'] = 'reading fame from chat (unless Skills is still on)',
    ['Status'] = 'the auto /checkparam and last-mob tracking',
    ['Resets'] = 'recording resets (ENM, Eco, Highwind), ENM chat lines, Highwind timers, and the Highwind clipboard helper',
    ['Timers'] = 'the timers overlay, timer alerts and timer chat lines',
    ['Synthesis'] = 'the Synthesis window and the Recipe finder',
    ['Friends'] = 'friend location sharing (the helper stops) and the Zone column scan',
    ['Blacklist'] = 'blocking tells and invites from blacklisted players and the auto-reply',
    ['Bindings'] = 'your button and key bindings',
    ['HAAP'] = 'reading your HAAP points and purchases',
    ['Trials'] = 'reading trial progress from the quest log',
    ['Lookup'] = 'the /lookup command',
    ['Character Check'] = 'the /charcheck command',
    ['LFP'] = 'watching for players near you with the Seeking party flag',
    ['Delivery Box'] = 'counting the items you take from your delivery box and posting them to Discord',
    ['Events'] = 'event invites, recording drops for event players, and syncs from other players',
}
local CHECKS = {
    { 'tally', 'Gil and Items windows', 'The small Gil window (Gil, Total gil, session) and Items window on screen. Each also has its own Show / Hide on the Show / Hide bar. Item rows are set on the Items window panel page.' },
    { 'winbar', 'Show the Show / Hide bar', 'A small bar with Show / Hide buttons for the Character Info (Main), Gil, Bags, Items, Timers, Synthesis and other windows.' },
    { 'bar', 'Exp Bar', 'The job, level and EXP bar at the bottom of the screen' },
    { 'expboost', 'EXP boost tracking', 'Watches for Dedication / EXP boost effects' },
    { 'currency', 'Currencies capture', 'Saves currencies when you open the Currencies menus' },
    { 'conquest', 'Conquest capture', 'Saves conquest region owners from the server' },
    { 'keyitems', 'Key item capture', 'Saves your key items from the server' },
    { 'log', 'Quest and mission log capture', 'Saves your quest and mission log from the server (also used to tell if subjob is unlocked)' },
    { 'fame', 'Fame and clamming from chat', 'Reads fame and clamming skill-up lines in chat' },
    { 'cpauto', 'Auto /checkparam every 60 seconds', 'While the Character Info window is showing, runs /checkparam <me> every minute (hidden from chat) to keep the details current. Never while zoning.' },
    { 'skillups', 'Skill-ups from chat', 'Reads your skill-up lines in chat for skill decimals (12.3) and skill-ups per hour' },
    { 'eschide', 'Keyboard: Esc x3 hides the window', 'Press Esc three times quickly to hide the Character Info window (Esc still reaches the game)' },
    { 'tips', 'Help tooltips', 'The help text that pops up when you hover buttons and options. Untick to turn it off everywhere. Item tooltips (hovering an item) still show.' },
    { 'padtabs', 'Controller: D-pad picks a tab', 'While the Character Info window is showing, D-pad Left / Right moves a highlight over the tabs (shown at the top of the window) and A opens that tab. Only those presses are kept from the game, and A only while the highlight is up.' },
    { 'padhide', 'Controller: B x3 hides, X x3 shows the window', 'On an Xbox controller, press B three times quickly to hide the Character Info window, or X three times quickly to show it (the presses still reach the game)' },
}

local function WS() return info.windowSettings or {} end

local function Tab(name)
    local h = WS().hiddenTabs
    if (h == nil or not h[name]) then return true end
    -- Hidden on its own, but still in use if a combined tab that is showing holds it.
    for _, g in ipairs(info.TabGroupsWith(name)) do
        if (not h['group:' .. g.name]) then return true end
    end
    return false
end
-- Shown in the tab bar itself (a tab on its own, or a combined tab).
local function Shown(name)
    local h = WS().hiddenTabs
    return not (h and h[name])
end

local function On(key)
    local o = WS().off
    return not (o and o[key])
end

-- True when at least one of these tabs is in use (shown on its own or inside a shown combined tab).
local function Any(...)
    for _, n in ipairs({ ... }) do if (Tab(n)) then return true end end
    return false
end
-- Background checks that only feed some tabs: they stop when none of those tabs is in use.
-- (Shared data keeps coming in while any tab that reads it is on.)
local CHECK_TABS = {
    currency = { 'Currencies' },
    keyitems = { 'Key Items', 'Resets', 'To-Do', 'Trials', 'Battlefields' },
    log = { 'Quests', 'Missions', 'Jobs', 'Trials', 'Battlefields' },
    fame = { 'Rank', 'Skills' },
    skillups = { 'Skills' },
    cpauto = { 'Status' },
}
-- A check is on and, if it only feeds some tabs, one of them is in use.
local function Run(key)
    if (not On(key)) then return false end
    local t = CHECK_TABS[key]
    return t == nil or Any(unpack(t))
end

-- Every tab name in the order chosen on Settings > General > Arrange tabs (new tabs go at the end).
local function Order()
    local all, known = {}, {}
    for _, n in ipairs(TABS) do all[#all + 1] = n end
    for _, mt in ipairs(info.ModTabs()) do all[#all + 1] = mt.name end
    for _, g in ipairs(info.TabGroups()) do all[#all + 1] = 'group:' .. g.name end
    for _, n in ipairs(all) do known[n] = true end
    local out, used = {}, {}
    for _, n in ipairs(WS().tabOrder or {}) do
        if (known[n] and not used[n]) then out[#out + 1] = n; used[n] = true end
    end
    for _, n in ipairs(all) do
        if (not used[n]) then out[#out + 1] = n; used[n] = true end
    end
    return out
end

-- The tabs as they sit in the tab bar: a combined tab ('group:<name>') stands in for the tabs inside it.
local function TopOrder()
    local out = {}
    for _, n in ipairs(Order()) do
        if (n:sub(1, 6) == 'group:') then
            local g = info.TabGroupByKey(n)
            if (g ~= nil and #g.tabs > 0) then out[#out + 1] = n end
        else
            out[#out + 1] = n
        end
    end
    return out
end
-- Saves a new tab bar order (top-level entries); the tabs inside combined tabs follow at the end.
local function SetTopOrder(top)
    local o, used = {}, {}
    for _, n in ipairs(top) do o[#o + 1] = n; used[n] = true end
    for _, n in ipairs(Order()) do if (not used[n]) then o[#o + 1] = n end end
    info.windowSettings = info.windowSettings or {}
    info.windowSettings.tabOrder = o
    info.SaveWindowSettings()
    info.TabsChanged()
end

local function Set(field, key, value)
    info.windowSettings = info.windowSettings or {}
    local t = info.windowSettings[field] or {}
    t[key] = (not value) and true or nil
    if (next(t) == nil) then t = nil end
    info.windowSettings[field] = t
    info.SaveWindowSettings()
end

-- Checks drawn on General itself or on the Bindings tab (user's ask), not on the Checks page.
local NOT_ON_CHECKS = { bar = true, winbar = true, tips = true, eschide = true, padtabs = true, padhide = true }
local function CheckRow(key)
    for _, c in ipairs(CHECKS) do
        if (c[1] == key) then
            local v = { On(c[1]) }
            if (imgui.Checkbox(c[2] .. '##setchk' .. c[1], v)) then Set('off', c[1], v[1]) end
            if (imgui.IsItemHovered()) then imgui.SetTooltip(c[3]) end
        end
    end
end
-- Settings > General (its own content, above its tabs): the window options, help tooltips and wiki data.
local function DrawGeneralTop(pages)
    info.theme.DrawOption()
    local top = { WS().onTop == true }
    if (imgui.Checkbox('Always on top##setontop', top)) then
        info.windowSettings = info.windowSettings or {}
        info.windowSettings.onTop = top[1] or nil
        info.SaveWindowSettings()
    end
    if (imgui.IsItemHovered()) then
        imgui.SetTooltip('Keeps the Character Info window and the walkthrough and key item windows\nin front of other addon windows (XIUI and others) and the game menus.\nOther windows still come forward while you click or drag them.')
    end
    -- On its own: works with Always on top on or off.
    local hide = { WS().hideOverlays == true }
    if (imgui.Checkbox('Hide XIUI and other overlays while the window is open##sethideov', hide)) then
        info.windowSettings = info.windowSettings or {}
        info.windowSettings.hideOverlays = hide[1] or nil
        info.SaveWindowSettings()
    end
    if (imgui.IsItemHovered()) then
        imgui.SetTooltip('XIUI draws on a layer that is always above every window, so it can only be kept\nout of the way by hiding it. They come back as soon as you hide this window,\nand while XIUI\'s own settings window (/xiui) is open.\nWorks with Always on top on or off.')
    end
    CheckRow('tips')
    if (pages['Wiki data'] ~= nil) then
        local ok, err = pcall(pages['Wiki data'])
        if (not ok) then imgui.TextColored({ 1, 0.4, 0.4, 1 }, 'Error: ' .. tostring(err)) end
    end
    if (pages['Addon updates'] ~= nil) then
        local ok, err = pcall(pages['Addon updates'])
        if (not ok) then imgui.TextColored({ 1, 0.4, 0.4, 1 }, 'Error: ' .. tostring(err)) end
    end
    if (info.C ~= nil and info.C.ResetButton ~= nil) then
        info.C.ResetButton('generaltop', function()
            local ws = info.windowSettings or {}
            ws.onTop, ws.hideOverlays, ws.noUpdateCheck = nil, nil, nil
            if (type(ws.off) == 'table') then ws.off.tips = nil end
            info.windowSettings = ws
            info.SaveWindowSettings()
        end, 'these general settings')
    end
    imgui.Separator()
end

-- Settings > General > Checks: the background checks.
local function DrawGeneral()
    imgui.TextDisabled('Untick to stop a check from running. Hover for what each one does.')
    local aggro = { WS().aggroTint == true }
    if (imgui.Checkbox('Aggro warning tint##setaggro', aggro)) then
        info.windowSettings = info.windowSettings or {}
        info.windowSettings.aggroTint = aggro[1] or nil
        info.SaveWindowSettings()
    end
    if (imgui.IsItemHovered()) then imgui.SetTooltip('Same as the Aggro checkbox above the tabs') end
    for _, c in ipairs(CHECKS) do
        if (not NOT_ON_CHECKS[c[1]]) then CheckRow(c[1]) end
    end
    if (info.C ~= nil and info.C.ResetButton ~= nil) then
        info.C.ResetButton('general', function()
            local ws = info.windowSettings or {}
            ws.aggroTint = nil
            if (type(ws.off) == 'table') then
                for _, c in ipairs(CHECKS) do if (not NOT_ON_CHECKS[c[1]]) then ws.off[c[1]] = nil end end
            end
            info.windowSettings = ws
            info.SaveWindowSettings()
        end, 'the background check settings')
    end
end

-- Settings > Show / Hide bar: the bar itself, its buttons, and the text size of every window.
local function DrawBarPage(buttons)
    CheckRow('winbar')
    local mid = { info.BarCentered() }
    if (imgui.Checkbox('Keep it in the middle at the top of the screen##setbarmid', mid)) then
        info.windowSettings = info.windowSettings or {}
        info.windowSettings.barFree = (not mid[1]) or nil
        info.SaveWindowSettings()
    end
    if (imgui.IsItemHovered()) then imgui.SetTooltip('It stays centered when buttons are added, removed or change size.\nTurn this off to drag the bar anywhere; it goes back to where you last had it.') end
    imgui.Separator()
    if (buttons ~= nil and imgui.CollapsingHeader('Buttons##setbarbtns', ImGuiTreeNodeFlags_DefaultOpen or 32)) then
        local ok, err = pcall(buttons)
        if (not ok) then imgui.TextColored({ 1, 0.4, 0.4, 1 }, 'Error: ' .. tostring(err)) end
    end
    if (info.C ~= nil and imgui.CollapsingHeader('Text size of each window##setbartext', ImGuiTreeNodeFlags_DefaultOpen or 32)) then
        imgui.TextDisabled('1.00 is the normal size. Each window has its own. Metrics\' own windows are sized in the Metrics settings.')
        for _, w in ipairs(info.C.LAYER_WINDOWS) do info.C.TextSlider(w[1], w[2]) end
        info.C.ResetButton('textsize', function()
            for _, w in ipairs(info.C.LAYER_WINDOWS) do info.C.SetTextScale(w[1], 1) end
        end, 'every window\'s text size')
    end
end

-- Reminders tab (on the main row, user's ask). Two tabs: Items (the Items window panel's rows, then the
-- item reminders) and Effects (Effects Reminders). The modules' settings lists still supply both pages.
-- info.selectReminders = 'Items' or 'Effects' opens that one once.
local function DrawReminders()
    local sub = info.selectReminders
    info.selectReminders = nil
    local remFn, effFn
    for _, m in ipairs(info.mods) do
        for _, pg in ipairs(m.settings or {}) do
            if (pg.name == 'Reminders') then remFn = pg.draw elseif (pg.name == 'Effects Reminders') then effFn = pg.draw end
        end
    end
    local function ItemsPage()
        if (imgui.CollapsingHeader('Items window panel##fdpanel', ImGuiTreeNodeFlags_DefaultOpen or 32)) then
            if (not On('tally')) then imgui.TextDisabled('The panel is off. Turn it on with Show the gil panel on Settings > Gil.') end
            info.tallycfg.DrawBody()
        end
        if (remFn ~= nil and imgui.CollapsingHeader('Reminders##fdrem', ImGuiTreeNodeFlags_DefaultOpen or 32)) then remFn() end
    end
    local function Page(name, fn)
        if (fn == nil) then return end
        local op
        if (sub == name) then op = imgui.BeginTabItem(name .. '##remtab', nil, ImGuiTabItemFlags_SetSelected or 2)
        else op = imgui.BeginTabItem(name .. '##remtab') end
        if (op) then
            local ok, err = pcall(fn)
            if (not ok) then imgui.TextColored({ 1, 0.4, 0.4, 1 }, 'Error: ' .. tostring(err)) end
            imgui.EndTabItem()
        end
    end
    if (imgui.BeginTabBar('##reminderstabs')) then
        Page('Items', ItemsPage)
        Page('Effects', effFn)
        imgui.EndTabBar()
    end
end

local pendingSub = nil -- a tab inside General to open: it can take a frame until General itself is open
local function Draw()
    local jump = info.selectSettings
    info.selectSettings = nil
    -- Pages shown as tabs inside General (in this order); every other page has its own tab.
    -- (User's layout, Dec 23: General holds the window options, help tooltips and wiki data itself,
    -- then these tabs. Reminders is a main tab.)
    local GENERAL = { 'Checks', 'Windows', 'Arrange tabs' }
    -- The other tabs, in the user's order. A page not named here (from a module) goes before LAST.
    local FIRST = { 'Show / Hide bar', 'Exp', 'Bags', 'Gil', 'Clock', 'HP/MP ticks', 'Low MP alert', 'Login timer', 'TrueFont', 'TrueFPS', 'Helpers', 'Aggro warning', 'Outpost warps' }
    local LAST = { 'Credits', 'Sync settings' }
    local pages, inGeneral = { ['Checks'] = DrawGeneral, ['Aggro warning'] = function() info.aggro.DrawSettings() end,
        ['Exp'] = function() info.DrawExpPage() end }, {}
    for _, n in ipairs(GENERAL) do inGeneral[n] = true end
    -- Pages drawn somewhere else: on the Reminders main tab or on General itself.
    local elsewhere = { ['Reminders'] = true, ['Effects Reminders'] = true, ['Wiki data'] = true, ['Addon updates'] = true, ['Window layers'] = true }
    for _, m in ipairs(info.mods) do
        for _, pg in ipairs(m.settings or {}) do pages[pg.name] = pg.draw end
    end
    pages['Windows'] = pages['Window layers']
    local buttons = pages['Show / Hide bar']
    pages['Show / Hide bar'] = function() DrawBarPage(buttons) end
    if (jump == 'general' or jump == 'Window & checks') then jump = 'Checks' end
    if (jump == 'Window layers') then jump = 'Windows' end
    if (jump == 'Exp Bar') then jump = 'Exp' end
    if (jump == 'Wiki data' or jump == 'Addon updates') then jump = 'General' end
    if (jump ~= nil) then pendingSub = inGeneral[jump] and jump or nil end
    local function Page(name, fn)
        local pf = (jump == name or pendingSub == name) and (ImGuiTabItemFlags_SetSelected or 2) or 0
        local op
        if (pf ~= 0) then op = imgui.BeginTabItem(name, nil, pf) else op = imgui.BeginTabItem(name) end
        if (op) then
            local ok, err = pcall(fn)
            if (not ok) then imgui.TextColored({ 1, 0.4, 0.4, 1 }, 'Error: ' .. tostring(err)) end
            imgui.EndTabItem()
        end
    end
    -- Every other page is its own tab.
    local rest, placed = {}, {}
    for _, n in ipairs(FIRST) do if (pages[n] ~= nil) then rest[#rest + 1] = n; placed[n] = true end end
    for _, n in ipairs(LAST) do placed[n] = true end
    for _, m in ipairs(info.mods) do
        for _, pg in ipairs(m.settings or {}) do
            if (not inGeneral[pg.name] and not elsewhere[pg.name] and not placed[pg.name]) then rest[#rest + 1] = pg.name; placed[pg.name] = true end
        end
    end
    for _, n in ipairs(LAST) do if (pages[n] ~= nil) then rest[#rest + 1] = n end end
    -- ImGui keeps a tab bar's order from when it was first shown, even after the addon is reloaded, so
    -- the bar's id has the order in it: a new order gets a fresh bar.
    if (imgui.BeginTabBar('##settingspages' .. table.concat(rest, '|'))) then
        local f = (jump ~= nil and (inGeneral[jump] or jump == 'General')) and (ImGuiTabItemFlags_SetSelected or 2) or 0
        local open
        if (f ~= 0) then open = imgui.BeginTabItem('General', nil, f) else open = imgui.BeginTabItem('General') end
        if (open) then
            local okT, errT = pcall(DrawGeneralTop, pages)
            if (not okT) then imgui.TextColored({ 1, 0.4, 0.4, 1 }, 'Error: ' .. tostring(errT)) end
            if (imgui.BeginTabBar('##settingsgeneral' .. table.concat(GENERAL, '|'))) then
                local want = pendingSub
                for _, n in ipairs(GENERAL) do
                    if (pages[n] ~= nil) then Page(n, pages[n]) end
                end
                if (pendingSub == want) then pendingSub = nil end
                imgui.EndTabBar()
            end
            imgui.EndTabItem()
        end
        for _, n in ipairs(rest) do Page(n, pages[n]) end
        imgui.EndTabBar()
    end
end

return { Tab = Tab, On = On, Run = Run, Any = Any, CHECK_TABS = CHECK_TABS, Draw = Draw, DrawReminders = DrawReminders, Order = Order, Set = Set, TopOrder = TopOrder, SetTopOrder = SetTopOrder, Shown = Shown, TAB_WORK = TAB_WORK }
end)()
-- ===== end Settings tab =====
-- ===== Abilities tab =====
-- Look up job abilities, spells, songs, ninjutsu, job traits, blood pacts, pet commands, wyvern
-- abilities and weapon skills: which jobs get each one and at what level, plus details from its
-- HorizonXI wiki page. Data in skills_data.lua next to this file (loaded on first use).
info.abilities = (function()
local A = { data = nil, err = nil, job = nil, cat = nil, search = { '' }, mine = { false }, sel = nil, cats = nil }
local JOB_ORDER = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN' }
local JOB_FULL = { WAR = 'Warrior', MNK = 'Monk', WHM = 'White Mage', BLM = 'Black Mage', RDM = 'Red Mage', THF = 'Thief',
    PLD = 'Paladin', DRK = 'Dark Knight', BST = 'Beastmaster', BRD = 'Bard', RNG = 'Ranger', SAM = 'Samurai', NIN = 'Ninja',
    DRG = 'Dragoon', SMN = 'Summoner' }

local function Load()
    local paths = {}
    if (addon ~= nil and type(addon.path) == 'string') then paths[#paths + 1] = addon.path .. 'skills_data.lua' end
    paths[#paths + 1] = AshitaCore:GetInstallPath() .. 'addons\\infomanager\\skills_data.lua'
    for _, p in ipairs(paths) do
        local chunk = loadfile(p)
        if (chunk ~= nil) then
            local ok, t = pcall(chunk)
            if (ok and type(t) == 'table') then
                A.data = t
                local set = {}
                for _, e in ipairs(t) do set[e.c] = true end
                A.cats = SortedKeys(set)
                return
            end
        end
    end
    A.data, A.cats = {}, {}
    A.err = 'skills_data.lua was not found (it should be next to infomanager.lua).'
end

-- This character's level in a job (live from the game, else from the last save).
local function MyLevel(abbr)
    local id
    for i, n in pairs(JobNames) do if (n == abbr) then id = i end end
    if (id == nil) then return 0 end
    local ok, lv = pcall(function() return AshitaCore:GetMemoryManager():GetPlayer():GetJobLevel(id) end)
    if (ok and tonumber(lv) and lv > 0) then return lv end
    local nm = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    local d = nm and infoData[nm]
    return (d and d.jobs and d.jobs[id]) or 0
end

local function DrawDetails()
    local e = A.sel
    if (e == nil) then
        imgui.TextDisabled('Click a row to see its details here.')
        return
    end
    imgui.TextColored({ 1.0, 0.85, 0.4, 1.0 }, e.n)
    imgui.SameLine(); imgui.TextDisabled('(' .. e.c .. ')')
    imgui.PushTextWrapPos(0)
    -- Your current main job (and sub job) are shown in green.
    imgui.Text(e.r and 'Jobs:' or 'Jobs and levels:')
    local mj, sj = 0, 0
    pcall(function()
        local pl = AshitaCore:GetMemoryManager():GetPlayer()
        mj, sj = pl:GetMainJob() or 0, pl:GetSubJob() or 0
    end)
    for _, j in ipairs(JOB_ORDER) do
        local lv = e.j[j]
        if (lv ~= nil) then
            imgui.SameLine()
            local t = (lv > 0) and (j .. ' ' .. lv) or j
            if (JobNames[mj] == j or JobNames[sj] == j) then imgui.TextColored({ 0.45, 1.0, 0.45, 1 }, t) else imgui.Text(t) end
        end
    end
    if (e.r) then imgui.Text('Needs: ' .. e.r) end
    for _, kv in ipairs(e.d or {}) do
        imgui.TextDisabled(kv[1] .. ':'); imgui.SameLine(); imgui.Text(kv[2])
    end
    imgui.PopTextWrapPos()
end

local function Draw()
    if (A.data == nil) then Load() end
    if (A.err) then imgui.Text(A.err); return end
    local LX = 110

    imgui.Text('Job:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('##abjob', A.job and (A.job .. ' - ' .. JOB_FULL[A.job]) or 'All jobs')) then
        if (imgui.Selectable('All jobs##aball', A.job == nil)) then A.job = nil end
        for _, p in ipairs(info.ABC(JOB_ORDER)) do local j = p[2]
            if (imgui.Selectable(j .. ' - ' .. JOB_FULL[j] .. '##abj' .. j, A.job == j)) then A.job = j end
        end
        imgui.EndCombo()
    end
    imgui.SameLine()
    local mainId = AshitaCore:GetMemoryManager():GetPlayer():GetMainJob()
    if (JobNames[mainId] and JOB_FULL[JobNames[mainId]] and imgui.SmallButton('My job##abmine')) then A.job = JobNames[mainId] end

    imgui.Text('Type:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('##abcat', A.cat or 'All types')) then
        if (imgui.Selectable('All types##aballc', A.cat == nil)) then A.cat = nil end
        for _, p in ipairs(info.ABC(A.cats)) do local i, c = p[1], p[2]
            if (imgui.Selectable(c .. '##abc' .. i, A.cat == c)) then A.cat = c end
        end
        imgui.EndCombo()
    end

    imgui.Text('Name:'); imgui.SameLine(info.Px(LX))
    imgui.SetNextItemWidth(info.Px(220))
    imgui.InputText('##absearch', A.search, 64)
    imgui.SameLine(); imgui.TextDisabled('part of a name, like "cure" or "blade"')

    imgui.Text('My level:'); imgui.SameLine(info.Px(LX))
    imgui.Checkbox('Only what I have now##abmy', A.mine)
    if (imgui.IsItemHovered()) then imgui.SetTooltip('Hides anything above your current level in each job (weapon skills are not level based, so they stay)') end

    if (imgui.Button('Clear filters##ab')) then A.job, A.cat, A.search[1], A.mine[1] = nil, nil, '', false end
    imgui.Separator()

    -- One row per job that gets it (Cure: WHM 1, RDM 3, PLD 5 are three rows).
    local q = A.search[1]:lower()
    local rows = {}
    local myLv = {}
    for _, e in ipairs(A.data) do
        if ((A.cat == nil or e.c == A.cat) and (q == '' or e.n:lower():find(q, 1, true))) then
            for j, lv in pairs(e.j) do
                if (A.job == nil or A.job == j) then
                    local ok = true
                    if (A.mine[1] and lv > 0) then
                        if (myLv[j] == nil) then myLv[j] = MyLevel(j) end
                        ok = lv <= myLv[j]
                    end
                    if (ok) then rows[#rows + 1] = { e = e, j = j, lv = lv } end
                end
            end
        end
    end
    local jobIdx = {}
    for i, j in ipairs(JOB_ORDER) do jobIdx[j] = i end
    table.sort(rows, function(a, b)
        if (a.j ~= b.j) then return (jobIdx[a.j] or 99) < (jobIdx[b.j] or 99) end
        if (a.lv ~= b.lv) then return a.lv < b.lv end
        return a.e.n < b.e.n
    end)
    imgui.Text(string.format('%d shown', #rows))

    local cols = { 'Name', 'Job', 'Level', 'Type', 'Needs' }
    local flags = bit.bor(ImGuiTableFlags_ScrollY, ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable, ImGuiTableFlags_SizingFixedFit or 0x2000) -- columns fit their text, like History
    if (#rows == 0) then info.EmptyTable('##abilitiesf', 'abilities', cols)
    elseif (imgui.BeginTable('##abilitiesf', #cols, flags, { 0, -190 })) then
        imgui.TableSetupScrollFreeze(0, 1)
        imgui.TableSetupColumn('Name')
        imgui.TableSetupColumn('Job', ImGuiTableColumnFlags_WidthFixed, info.Px(45))
        imgui.TableSetupColumn('Level', ImGuiTableColumnFlags_WidthFixed, info.Px(45))
        imgui.TableSetupColumn('Type')
        imgui.TableSetupColumn('Needs')
        local st = info.SortHeader('abilities', cols)
        info.SortRows(rows, st, {
            function(r) return r.e.n end,
            function(r) return jobIdx[r.j] end,
            function(r) return r.lv end,
            function(r) return r.e.c end,
            function(r) return r.e.r end,
        })
        for i, r in ipairs(rows) do
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0)
            if (imgui.Selectable(r.e.n .. '##abr' .. i, A.sel == r.e, ImGuiSelectableFlags_SpanAllColumns or 2)) then A.sel = r.e end
            imgui.TableSetColumnIndex(1); imgui.Text(r.j)
            imgui.TableSetColumnIndex(2); imgui.Text(r.lv > 0 and tostring(r.lv) or '-')
            imgui.TableSetColumnIndex(3); imgui.Text(r.e.c)
            imgui.TableSetColumnIndex(4); imgui.Text(r.e.r or '')
        end
        imgui.EndTable()
    end
    if (info.BeginChild('##abdetails', { 0, -22 }, true)) then
        DrawDetails()
    end
    imgui.EndChild()
    imgui.TextDisabled('Data from the HorizonXI wiki (CC BY-SA 4.0).')
end

return { Draw = Draw }
end)()
-- ===== end Abilities tab =====
-- Lookup tab: abilities / spells (above) and any item (im_lookup.lua, info.itemLookup).
info.lookupKind = 'Items'
function info.DrawLookup()
    if (info.itemLookup == nil) then info.abilities.Draw(); return end
    imgui.Text('Look up:'); imgui.SameLine(info.Px(110))
    for _, k in ipairs({ 'Items', 'Placeholders', 'Abilities and spells' }) do
        if (imgui.RadioButton(k .. '##lk', info.lookupKind == k)) then info.lookupKind = k end
        imgui.SameLine()
    end
    imgui.NewLine()
    imgui.Separator()
    if (info.lookupKind == 'Items') then info.itemLookup.Draw()
    elseif (info.lookupKind == 'Placeholders') then info.itemLookup.DrawPlaceholders()
    else info.abilities.Draw() end
end
-- ===== end Lookup tab =====

-- ===== Aggro warning tint =====
-- Optional (Status tab checkbox, saved in window_settings.lua as aggroTint). Tints the screen
-- light blue while you're within 13 yalms of a monster that can aggro you by sound, and light red
-- within 20 yalms of one that can aggro you by sight (both = both tints). Which monsters aggro and
-- how comes from aggro_mobs.lua (built from the HorizonXI wiki bestiary). Simplified on purpose:
-- walls are ignored. Sight only counts when the monster is facing you (the 90 degree cone the
-- LandSandBoat server code uses) and no closed door is right between you (both can be turned off).
info.aggro = (function()
local A = { data = nil, lastScan = -1, sound = false, sight = false, zoneId = nil, zoneName = nil }
local SOUND_RANGE, SIGHT_RANGE = 13, 20
local BUFF_INVISIBLE, BUFF_SNEAK = 69, 71

local function Load()
    A.data = {}
    A.zones = nil
    local paths = {}
    local fz = info.C and info.C.Frozen and info.C.Frozen('aggro_mobs.lua') -- "Keep my wiki data as it is"
    if (fz) then paths[#paths + 1] = fz end
    if (addon ~= nil and type(addon.path) == 'string') then paths[#paths + 1] = addon.path .. 'aggro_mobs.lua' end
    paths[#paths + 1] = AshitaCore:GetInstallPath() .. 'addons\\infomanager\\aggro_mobs.lua'
    for _, p in ipairs(paths) do
        local chunk = loadfile(p)
        if (chunk ~= nil) then
            local ok, t = pcall(chunk)
            if (ok and type(t) == 'table') then A.data = t; return end
        end
    end
end

local function Enabled()
    return info.windowSettings ~= nil and info.windowSettings.aggroTint == true
end

-- Highest entity slot to scan: all 2303 when this Ashita build allows it (some zones use slots
-- past 1023), else 1023.
local function MaxIndex(ent)
    if (A.maxIndex == nil) then
        local ok = pcall(function() return ent:GetRawEntity(2303) end)
        A.maxIndex = ok and 2303 or 1023
    end
    return A.maxIndex
end

-- Levels below you where a monster becomes "Too Weak" (no aggro): 7 at level 1, 20 at level 75.
local function TooWeakGap(lvl)
    return math.floor(7 + (math.max(lvl, 1) - 1) * 13 / 74 + 0.5)
end

-- The wiki row for this monster in this zone (or its first row if the zone isn't listed).
-- A monster with no row for a zone the bestiary does list (Clipper, Seeker Bats, the big Greater
-- Pugils in Qufim Island: not aggressive there) doesn't count; another zone's row is used only
-- when the bestiary has nothing for this zone at all.
local function Row(name, zoneName)
    local rows = A.data[(name:lower():gsub("^%s+", ""):gsub("%s+$", ""))]
    if (rows == nil) then return nil end
    for _, r in ipairs(rows) do
        if (r[1] == zoneName) then return r end
    end
    if (A.zones == nil) then
        A.zones = {}
        for _, rs in pairs(A.data) do for _, r in ipairs(rs) do A.zones[r[1]] = true end end
    end
    if (A.zones[zoneName]) then return nil end
    return rows[1]
end

-- Is the monster facing you? Yaw 0 is east and grows toward south; +Y is north. Sight reaches 45
-- degrees to each side of where it looks. Unknown facing counts as facing you.
local SIGHT_HALF = math.pi / 4
local function Facing(ent, i, myX, myY)
    local yaw, mx, my = ent:GetLocalPositionYaw(i), ent:GetLocalPositionX(i), ent:GetLocalPositionY(i)
    if (yaw == nil or mx == nil or my == nil or myX == nil or myY == nil) then return true end
    local dx, dy = myX - mx, myY - my
    if (dx * dx + dy * dy < 0.01) then return true end -- standing on top of it
    local diff = (math.atan2(-dy, dx) - yaw + math.pi) % (2 * math.pi) - math.pi
    return math.abs(diff) < SIGHT_HALF
end

-- Closed doors near you. Only doors use status 8 (open) and 9 (closed).
local DOOR_CLOSED, DOOR_REACH = 9, 1.5
local function ClosedDoors(ent, myX, myY, myZ, range)
    local doors = {}
    if (myX == nil or myY == nil) then return doors end
    for i = 1, MaxIndex(ent) do
        if (not (i >= 0x400 and i < 0x700) and ent:GetRawEntity(i) ~= nil and ent:GetStatus(i) == DOOR_CLOSED
            and bit.band(ent:GetSpawnFlags(i), 0x11) == 0) then
            local x, y, z = ent:GetLocalPositionX(i), ent:GetLocalPositionY(i), ent:GetLocalPositionZ(i)
            if (x ~= nil and y ~= nil and (x ~= 0 or y ~= 0) and (x - myX) ^ 2 + (y - myY) ^ 2 <= range * range
                and math.abs((z or 0) - (myZ or z or 0)) <= 5) then
                doors[#doors + 1] = { x, y }
            end
        end
    end
    return doors
end

-- Does the straight line between you and the monster pass within DOOR_REACH yalms of a closed door?
-- Kept narrow on purpose: a door in the side wall of a hallway shouldn't hide a real warning.
local function Blocked(ent, i, myX, myY, doors)
    local mx, my = ent:GetLocalPositionX(i), ent:GetLocalPositionY(i)
    if (mx == nil or my == nil or myX == nil or myY == nil) then return false end
    local dx, dy = mx - myX, my - myY
    local len2 = dx * dx + dy * dy
    if (len2 < 0.01) then return false end
    for _, d in ipairs(doors) do
        local t = ((d[1] - myX) * dx + (d[2] - myY) * dy) / len2
        if (t > 0 and t < 1) then
            local ox, oy = myX + t * dx - d[1], myY + t * dy - d[2]
            if (ox * ox + oy * oy <= DOOR_REACH * DOOR_REACH) then return true end
        end
    end
    return false
end

local function Scan()
    A.sound, A.sight = false, false
    A.soundWho, A.sightWho = nil, nil
    local mem = AshitaCore:GetMemoryManager()
    local player = mem:GetPlayer()
    local ent = mem:GetEntity()
    local party = mem:GetParty()
    local myLvl = player:GetMainJobLevel()
    if (myLvl == nil or myLvl == 0) then return end

    local zoneId = party:GetMemberZone(0)
    if (zoneId ~= A.zoneId) then
        A.zoneId = zoneId
        A.zoneName = AshitaCore:GetResourceManager():GetString('zones.names', zoneId)
    end

    -- Sneak stops normal sound aggro, Invisible stops normal sight aggro.
    local sneak, invis = false, false
    for _, b in pairs(player:GetBuffs()) do
        if (b == BUFF_SNEAK) then sneak = true elseif (b == BUFF_INVISIBLE) then invis = true end
    end
    -- Riding a chocobo: monsters can't aggro, so no tint until 1 minute is left on it.
    local ws = info.windowSettings or {}
    if (ws.aggroChoco ~= false and info.C and info.C.BuffSeconds) then
        local left = info.C.BuffSeconds(info.C.BUFF_MOUNTED)
        if (left ~= nil and (left < 0 or left > 60)) then return end
    end
    -- Monsters on another level (a floor above or below) don't count: height difference over this.
    local maxDz = tonumber(ws.aggroHeight) or 8
    -- How close counts (Settings > Aggro warning): sound (blue) and sight (red), in yalms.
    local soundR, sightR = tonumber(ws.aggroSound) or SOUND_RANGE, tonumber(ws.aggroSight) or SIGHT_RANGE
    local farR = math.max(soundR, sightR)
    -- Resting (status 33) makes even Too Weak monsters aggro.
    local myIndex = party:GetMemberTargetIndex(0)
    local myX, myY, myZ = ent:GetLocalPositionX(myIndex), ent:GetLocalPositionY(myIndex), ent:GetLocalPositionZ(myIndex)
    local doors = nil -- looked up only when a sight monster is close
    local resting = (ent:GetStatus(myIndex) == 33)
    local minLvl = resting and 0 or (myLvl - TooWeakGap(myLvl) + 1)

    for i = 1, MaxIndex(ent) do
        -- Monsters only: player slots (0x400-0x6FF) and anything flagged as a player never count.
        if (not (i >= 0x400 and i < 0x700) and ent:GetRawEntity(i) ~= nil and bit.band(ent:GetSpawnFlags(i), 0x10) ~= 0
            and bit.band(ent:GetSpawnFlags(i), 0x01) == 0
            and bit.band(ent:GetRenderFlags0(i), 0x200) ~= 0 and ent:GetHPPercent(i) > 0
            and ent:GetClaimStatus(i) == 0) then
            local dist = math.sqrt(ent:GetDistance(i))
            local dz = (maxDz > 0 and myZ ~= nil) and math.abs((ent:GetLocalPositionZ(i) or myZ) - myZ) or 0
            if (dist <= farR and (maxDz <= 0 or dz <= maxDz)) then
                local r = Row(ent:GetName(i) or '', A.zoneName)
                -- Only monsters the wiki marks aggressive ("a") count.
                -- Asleep (Sleep, Lullaby...: seen in action packets, im_misc) doesn't count either.
                if (r ~= nil and info.MobAsleep ~= nil and info.MobAsleep(ent:GetServerId(i))) then r = nil end
                if (r ~= nil and r[3] >= minLvl and r[4]:find('a', 1, true)) then
                    local f = r[4]
                    local who = string.format('%s (%.0f yalms)', ent:GetName(i) or '?', dist)
                    if (dist <= soundR and f:find('h', 1, true) and (not sneak or f:find('u', 1, true))) then A.sound = true; A.soundWho = A.soundWho or who end
                    if (not A.sight and dist <= sightR and f:find('s', 1, true) and (not invis or f:find('t', 1, true))
                        and (ws.aggroFacing == false or Facing(ent, i, myX, myY))) then
                        if (ws.aggroDoors ~= false and doors == nil) then doors = ClosedDoors(ent, myX, myY, myZ, sightR) end
                        if (ws.aggroDoors == false or not Blocked(ent, i, myX, myY, doors)) then A.sight = true; A.sightWho = who end
                    end
                end
            end
        end
        if (A.sound and A.sight) then break end
    end
end

local function Present()
    if (not Enabled()) then return end
    local now = os.clock()
    if (now - A.lastScan >= 0.25) then
        A.lastScan = now
        if (A.data == nil) then Load() end
        local ok = pcall(Scan)
        if (not ok) then A.sound, A.sight = false, false end
    end
    if (not (A.sound or A.sight)) then return end
    local io = imgui.GetIO()
    local w, h = io.DisplaySize.x, io.DisplaySize.y
    local dl = imgui.GetBackgroundDrawList()
    if (A.sound) then dl:AddRectFilled({ 0, 0 }, { w, h }, imgui.GetColorU32({ 0.3, 0.55, 1.0, 0.14 })) end
    if (A.sight) then dl:AddRectFilled({ 0, 0 }, { w, h }, imgui.GetColorU32({ 1.0, 0.3, 0.3, 0.14 })) end
    -- Which monster is causing it, at the top of the screen (option, on by default).
    if ((info.windowSettings or {}).aggroNames ~= false) then
        local y = 6
        for _, t in ipairs({ { A.sound and A.soundWho, 'Sound: ', { 0.55, 0.75, 1, 1 } }, { A.sight and A.sightWho, 'Sight: ', { 1, 0.6, 0.6, 1 } } }) do
            if (t[1]) then
                local txt = t[2] .. t[1]
                local tw = imgui.CalcTextSize(txt)
                local x = (w - (type(tw) == 'table' and tw.x or tonumber(tw) or 0)) / 2
                dl:AddText({ x + 1, y + 1 }, imgui.GetColorU32({ 0, 0, 0, 0.9 }), txt)
                dl:AddText({ x, y }, imgui.GetColorU32(t[3]), txt)
                y = y + 16
            end
        end
    end
end

-- Checkbox for the Status tab.
local function DrawOption()
    local v = { Enabled() }
    if (imgui.Checkbox('Aggro warning tint##aggro', v)) then
        info.windowSettings = info.windowSettings or {}
        info.windowSettings.aggroTint = v[1] or nil
        info.SaveWindowSettings()
    end
    if (imgui.IsItemHovered()) then
        imgui.SetTooltip('Light blue tint: close to an aggressive monster that aggros you by sound.\nLight red tint: close to an aggressive one that aggros you by sight and is facing you.\n(Distances and options: Settings > Aggro warning.)\nUses the HorizonXI wiki bestiary. Ignores walls.')
    end
    -- Its options are on Settings > Aggro warning (DrawAggroSettings).
end
local function DrawAggroSettings()
    local v = { Enabled() }
    if (imgui.Checkbox('Aggro warning tint##aggroset', v)) then
        info.windowSettings = info.windowSettings or {}
        info.windowSettings.aggroTint = v[1] or nil
        info.SaveWindowSettings()
    end
    do
        local ws = info.windowSettings or {}
        local snd, sgt = tonumber(ws.aggroSound) or SOUND_RANGE, tonumber(ws.aggroSight) or SIGHT_RANGE
        imgui.TextDisabled('Light blue tint: within ' .. snd .. ' yalms of an aggressive monster that aggros you by sound.')
        imgui.TextDisabled('Light red tint: within ' .. sgt .. ' yalms of one that aggros you by sight. Sleeping monsters don\'t count.')
        local sv = { snd }
        imgui.SetNextItemWidth(info.Px(140))
        if (imgui.SliderInt('Sound distance (blue), yalms##aggrosnd', sv, 1, 40)) then
            info.windowSettings = ws; ws.aggroSound = (sv[1] ~= SOUND_RANGE) and sv[1] or nil; info.SaveWindowSettings()
        end
        info.C.Tip('How close a monster that aggros by sound has to be before the screen turns blue (default ' .. SOUND_RANGE .. ').')
        local gv = { sgt }
        imgui.SetNextItemWidth(info.Px(140))
        if (imgui.SliderInt('Sight distance (red), yalms##aggrosgt', gv, 1, 40)) then
            info.windowSettings = ws; ws.aggroSight = (gv[1] ~= SIGHT_RANGE) and gv[1] or nil; info.SaveWindowSettings()
        end
        info.C.Tip('How close a monster that aggros by sight has to be before the screen turns red (default ' .. SIGHT_RANGE .. ').')
        local fc = { ws.aggroFacing ~= false }
        if (imgui.Checkbox('Sight: only monsters that are facing you##aggrofc', fc)) then
            info.windowSettings = ws; ws.aggroFacing = fc[1] and nil or false; info.SaveWindowSettings()
        end
        info.C.Tip('Monsters see 45 degrees to each side of where they look. One that is turned away can still turn around.\nUntick to warn whichever way they face. Sound warnings never look at facing.')
        local dr = { ws.aggroDoors ~= false }
        if (imgui.Checkbox('Sight: not through a closed door##aggrodr', dr)) then
            info.windowSettings = ws; ws.aggroDoors = dr[1] and nil or false; info.SaveWindowSettings()
        end
        info.C.Tip('No red tint when a closed door is right between you and the monster. Approximate: the game only gives the spot a door is at, not its width.\nWalls can\'t be checked. Sound warnings never look at doors.')
        local an = { ws.aggroNames ~= false }
        if (imgui.Checkbox('Show which monster causes the tint (top of the screen)##aggronm', an)) then
            info.windowSettings = ws; ws.aggroNames = an[1] and nil or false; info.SaveWindowSettings()
        end
        local ch = { ws.aggroChoco ~= false }
        if (imgui.Checkbox('Off while on a chocobo (back on with 1 minute left)##aggroch', ch)) then
            info.windowSettings = ws; ws.aggroChoco = ch[1] and nil or false; info.SaveWindowSettings()
        end
        local hz = { tonumber(ws.aggroHeight) or 8 }
        imgui.SetNextItemWidth(info.Px(140))
        if (imgui.SliderInt('Ignore monsters this many yalms above / below##aggrohz', hz, 0, 30)) then
            info.windowSettings = ws; ws.aggroHeight = hz[1]; info.SaveWindowSettings()
        end
        imgui.TextDisabled('A monster on a floor above or below you doesn\'t count. 0 = count every height.')
    end
    if (info.C ~= nil and info.C.ResetButton ~= nil) then
        info.C.ResetButton('aggro', function()
            local ws = info.windowSettings or {}
            ws.aggroChoco, ws.aggroHeight, ws.aggroSound, ws.aggroSight, ws.aggroNames, ws.aggroFacing, ws.aggroDoors = nil, nil, nil, nil, nil, nil, nil
            info.windowSettings = ws
            info.SaveWindowSettings()
        end, 'the aggro warning options')
    end
end
local function DrawOnTopOption()
    -- Always on top, right under it so every tab can toggle it (same setting as on the Settings tab).
    local top = { info.windowSettings ~= nil and info.windowSettings.onTop == true }
    if (imgui.Checkbox('Always on top##aggroontop', top)) then
        info.windowSettings = info.windowSettings or {}
        info.windowSettings.onTop = top[1] or nil
        info.SaveWindowSettings()
    end
    if (imgui.IsItemHovered()) then imgui.SetTooltip('Keeps this window in front of other addon windows and the game menus.\nSame as Settings > General > Always on top.') end
end

-- /info aggro : lists the monsters within 25 yalms and why each one does or doesn't tint.
local function Diag()
    local function say(msg) print(chat.header('InfoManager'):append(chat.message(msg))) end
    if (A.data == nil) then Load() end
    local n = 0
    for _ in pairs(A.data) do n = n + 1 end
    local mem = AshitaCore:GetMemoryManager()
    local player, ent, party = mem:GetPlayer(), mem:GetEntity(), mem:GetParty()
    local myLvl = player:GetMainJobLevel()
    local zoneId = party:GetMemberZone(0)
    local zoneName = AshitaCore:GetResourceManager():GetString('zones.names', zoneId)
    local sneak, invis = false, false
    for _, b in pairs(player:GetBuffs()) do
        if (b == BUFF_SNEAK) then sneak = true elseif (b == BUFF_INVISIBLE) then invis = true end
    end
    local minLvl = myLvl - TooWeakGap(myLvl) + 1
    say(string.format('Aggro tint %s. Monsters in data: %d. Zone %s = "%s". Level %d (Too Weak below %d). Sneak %s, Invisible %s.',
        Enabled() and 'ON' or 'OFF', n, tostring(zoneId), tostring(zoneName), myLvl or 0, minLvl, tostring(sneak), tostring(invis)))
    local ws = info.windowSettings or {}
    local me = party:GetMemberTargetIndex(0)
    local myX, myY, myZ = ent:GetLocalPositionX(me), ent:GetLocalPositionY(me), ent:GetLocalPositionZ(me)
    local doors = ClosedDoors(ent, myX, myY, myZ, 25)
    say(string.format('Closed doors within 25 yalms: %d. Sight checks: facing %s, doors %s.', #doors,
        ws.aggroFacing ~= false and 'ON' or 'OFF', ws.aggroDoors ~= false and 'ON' or 'OFF'))
    local shown = 0
    for i = 1, MaxIndex(ent) do
        if (ent:GetRawEntity(i) ~= nil and bit.band(ent:GetSpawnFlags(i), 0x10) ~= 0) then
            local dist = math.sqrt(ent:GetDistance(i))
            if (dist <= 25 and shown < 15) then
                shown = shown + 1
                local name = ent:GetName(i) or ''
                local r = Row(name, zoneName)
                local why = {}
                if (bit.band(ent:GetRenderFlags0(i), 0x200) == 0) then why[#why + 1] = 'not rendered' end
                if (ent:GetHPPercent(i) <= 0) then why[#why + 1] = 'dead' end
                if (ent:GetClaimStatus(i) ~= 0) then why[#why + 1] = 'claimed' end
                if (r == nil) then why[#why + 1] = 'not in aggro list'
                else
                    if (r[1] ~= zoneName) then why[#why + 1] = 'zone row not found, using ' .. r[1] end
                    if (not r[4]:find('a', 1, true)) then why[#why + 1] = 'not aggressive' end
                    if (r[3] < minLvl) then why[#why + 1] = 'too weak (max lvl ' .. r[3] .. ')' end
                    if (r[4]:find('s', 1, true)) then
                        if (ws.aggroFacing ~= false and not Facing(ent, i, myX, myY)) then why[#why + 1] = 'no sight: facing away' end
                        if (ws.aggroDoors ~= false and Blocked(ent, i, myX, myY, doors)) then why[#why + 1] = 'no sight: closed door between' end
                    end
                end
                say(string.format('  %s  %.1f yalms  flags=%s  %s', name, dist, r and r[4] or '-',
                    (#why > 0) and table.concat(why, ', ') or 'counts'))
            end
        end
    end
    if (shown == 0) then say('  No monsters within 25 yalms.') end
end

return { Present = Present, DrawOption = function() DrawOption(); DrawOnTopOption() end, DrawSettings = DrawAggroSettings, Diag = Diag }
end)()
-- ===== end Aggro warning tint =====

-- ===== Window color themes =====
-- A Theme dropdown (Status tab) recolors the Character Info window, the Show / Hide bar and the panels.
-- The choice is saved as windowSettings.theme. "Default" pushes nothing, so the normal Ashita
-- look stays. Each theme is built from a few base colors; hover / active shades are derived.
info.theme = (function()
    local function mix(c, f, a) -- lighten (f > 0) or darken (f < 0) a color
        local o = {}
        for i = 1, 3 do
            local v = c[i]
            o[i] = (f >= 0) and (v + (1 - v) * f) or (v * (1 + f))
        end
        o[4] = a or c[4] or 1
        return o
    end
    -- name, window background, frame (inputs / tabs), accent (buttons / headers), text
    local BASE = {
        { 'Default' },
        { 'Midnight', { 0.06, 0.06, 0.09, 0.96 }, { 0.14, 0.15, 0.22 }, { 0.30, 0.34, 0.55 }, { 0.90, 0.90, 0.95 } },
        { 'Crimson',  { 0.10, 0.05, 0.06, 0.96 }, { 0.26, 0.10, 0.12 }, { 0.62, 0.16, 0.20 }, { 0.96, 0.90, 0.90 } },
        { 'Forest',   { 0.05, 0.09, 0.06, 0.96 }, { 0.12, 0.22, 0.14 }, { 0.22, 0.50, 0.28 }, { 0.90, 0.96, 0.90 } },
        { 'Amethyst', { 0.08, 0.05, 0.11, 0.96 }, { 0.20, 0.12, 0.28 }, { 0.46, 0.28, 0.66 }, { 0.94, 0.90, 0.98 } },
        { 'Ocean',    { 0.04, 0.08, 0.11, 0.96 }, { 0.08, 0.20, 0.27 }, { 0.12, 0.46, 0.60 }, { 0.88, 0.95, 0.98 } },
        { 'Gold',     { 0.10, 0.08, 0.04, 0.96 }, { 0.25, 0.20, 0.09 }, { 0.62, 0.47, 0.14 }, { 0.98, 0.94, 0.84 } },
        { 'Slate',    { 0.11, 0.11, 0.12, 0.96 }, { 0.22, 0.23, 0.25 }, { 0.40, 0.42, 0.46 }, { 0.92, 0.92, 0.92 } },
        { 'Light',    { 0.93, 0.93, 0.95, 0.97 }, { 0.82, 0.83, 0.87 }, { 0.55, 0.65, 0.85 }, { 0.08, 0.08, 0.10 } },
    }
    local NAMES, COLORS = {}, {}
    for _, b in ipairs(BASE) do
        NAMES[#NAMES + 1] = b[1]
        if (b[2] ~= nil) then
            local bg, fr, ac, tx = b[2], b[3], b[4], b[5]
            local light = (bg[1] > 0.5)
            local up = light and -0.12 or 0.15
            COLORS[b[1]] = {
                { 'ImGuiCol_Text', mix(tx, 0, 1) },
                { 'ImGuiCol_TextDisabled', mix(tx, light and 0.45 or -0.45) },
                { 'ImGuiCol_WindowBg', bg },
                { 'ImGuiCol_ChildBg', { 0, 0, 0, 0 } },
                { 'ImGuiCol_PopupBg', mix(bg, 0, 0.98) },
                { 'ImGuiCol_Border', mix(ac, -0.3, 0.6) },
                { 'ImGuiCol_FrameBg', mix(fr, 0, 1) },
                { 'ImGuiCol_FrameBgHovered', mix(fr, up, 1) },
                { 'ImGuiCol_FrameBgActive', mix(fr, up * 2, 1) },
                { 'ImGuiCol_TitleBg', mix(fr, light and 0 or -0.2, 1) },
                { 'ImGuiCol_TitleBgActive', mix(ac, -0.25, 1) },
                { 'ImGuiCol_TitleBgCollapsed', mix(fr, 0, 0.7) },
                { 'ImGuiCol_ScrollbarBg', mix(bg, 0, 0.6) },
                { 'ImGuiCol_ScrollbarGrab', mix(fr, up, 1) },
                { 'ImGuiCol_ScrollbarGrabHovered', mix(ac, 0, 1) },
                { 'ImGuiCol_ScrollbarGrabActive', mix(ac, up, 1) },
                { 'ImGuiCol_CheckMark', mix(ac, light and -0.3 or 0.45, 1) },
                { 'ImGuiCol_SliderGrab', mix(ac, 0.1, 1) },
                { 'ImGuiCol_SliderGrabActive', mix(ac, 0.3, 1) },
                { 'ImGuiCol_Button', mix(ac, 0, 0.75) },
                { 'ImGuiCol_ButtonHovered', mix(ac, up, 1) },
                { 'ImGuiCol_ButtonActive', mix(ac, up * 2, 1) },
                { 'ImGuiCol_Header', mix(ac, 0, 0.55) },
                { 'ImGuiCol_HeaderHovered', mix(ac, up, 0.8) },
                { 'ImGuiCol_HeaderActive', mix(ac, up * 2, 1) },
                { 'ImGuiCol_Separator', mix(ac, -0.2, 0.6) },
                { 'ImGuiCol_Tab', mix(fr, 0, 1) },
                { 'ImGuiCol_TabHovered', mix(ac, up, 1) },
                { 'ImGuiCol_TabActive', mix(ac, 0, 1) },
                { 'ImGuiCol_TabSelected', mix(ac, 0, 1) },
                { 'ImGuiCol_TabUnfocused', mix(fr, 0, 1) },
                { 'ImGuiCol_TabUnfocusedActive', mix(ac, -0.2, 1) },
                { 'ImGuiCol_TabDimmed', mix(fr, 0, 1) },
                { 'ImGuiCol_TabDimmedSelected', mix(ac, -0.2, 1) },
                { 'ImGuiCol_TableHeaderBg', mix(fr, up, 1) },
                { 'ImGuiCol_TableBorderStrong', mix(ac, -0.3, 0.8) },
                { 'ImGuiCol_TableBorderLight', mix(ac, -0.3, 0.4) },
                { 'ImGuiCol_TableRowBgAlt', light and { 0, 0, 0, 0.05 } or { 1, 1, 1, 0.04 } },
                { 'ImGuiCol_PlotHistogram', mix(ac, 0.2, 1) },
                { 'ImGuiCol_TextSelectedBg', mix(ac, 0, 0.45) },
                { 'ImGuiCol_ResizeGrip', mix(ac, 0, 0.3) },
                { 'ImGuiCol_ResizeGripHovered', mix(ac, 0, 0.7) },
                { 'ImGuiCol_ResizeGripActive', mix(ac, up, 0.95) },
            }
        end
    end

    local function Current()
        local n = info.windowSettings and info.windowSettings.theme
        return (n ~= nil and COLORS[n] ~= nil) and n or 'Default'
    end

    -- Push the theme's colors; returns how many were pushed (pass it to Pop). Color names this
    -- imgui build doesn't have are skipped.
    local function Push()
        local list = COLORS[Current()]
        if (list == nil) then return 0 end
        local n = 0
        for _, e in ipairs(list) do
            local id = _G[e[1]]
            if (id ~= nil) then
                imgui.PushStyleColor(id, e[2])
                n = n + 1
            end
        end
        return n
    end
    local function Pop(n)
        if (n ~= nil and n > 0) then imgui.PopStyleColor(n) end
    end

    local function DrawOption()
        local cur = Current()
        imgui.PushItemWidth(info.Px(140))
        if (imgui.BeginCombo('Theme##infotheme', cur)) then
            for _, p in ipairs(info.ABC(NAMES)) do local n = p[2]
                if (imgui.Selectable(n, n == cur)) then
                    info.windowSettings = info.windowSettings or {}
                    info.windowSettings.theme = (n ~= 'Default') and n or nil
                    info.SaveWindowSettings()
                end
            end
            imgui.EndCombo()
        end
        imgui.PopItemWidth()
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Colors for this window. Saved for next time.') end
    end

    -- One color of the selected theme (e.g. 'ImGuiCol_WindowBg'), or nil for Default.
    local function Color(name)
        for _, e in ipairs(COLORS[Current()] or {}) do
            if (e[1] == name) then return e[2] end
        end
        return nil
    end

    return { Push = Push, Pop = Pop, DrawOption = DrawOption, Names = NAMES, Color = Color, Current = Current }
end)()
-- ===== end Window color themes =====

-- The Character Info window's spot and size (and most settings) are saved to
-- window_settings.lua so they survive an addon reload. Kept in the `info` table (not new locals)
-- because the main chunk is close to Lua's 200 local limit.
info.windowFile = infoDir .. '\\window_settings.lua'
function info.SaveWindowSettings()
    -- Never write before the saved settings were read (that would replace them, tab order and all).
    if (not info.windowLoaded) then return end
    ashita.fs.create_dir(infoDir)
    local f = io.open(info.windowFile, 'w')
    if (not f) then return end
    f:write('return ' .. Serialize(info.windowSettings or {}))
    f:close()
end
function info.LoadWindowSettings()
    local saved = ReadInfo(info.windowFile)
    if (saved == false) then return end -- the file is there but unreadable: keep it, don't save over it
    -- Anything set before the file was read (defaults) is kept unless the file has its own value.
    local early = info.windowSettings or {}
    info.windowSettings = (type(saved) == 'table') and saved or {}
    for k, v in pairs(early) do if (info.windowSettings[k] == nil) then info.windowSettings[k] = v end end
    info.windowLoaded = true
    local ws = info.windowSettings
    if (info.skills) then pcall(info.skills.StartSaved) end
    ws.showX, ws.showY = nil, nil -- the old Show button's spot
    -- Hiding the overlays used to be part of Always on top (on unless turned off). It is its own setting
    -- now: whoever had it working keeps it. hideOwn = already carried over.
    if (not ws.hideOwn) then
        ws.hideOverlays = (ws.onTop == true and ws.hideOverlays ~= false) or nil
        ws.hideOwn = true
    end
    info.windowApplied = false
end

info.autoOpen = true -- open the window by default once a character is logged in

local function DrawInfoWindow()
    if (info.C ~= nil and info.C.TextFrame ~= nil) then info.C.TextFrame() end
    info.ourFocus, info.ourFocusNext = info.ourFocusNext, false -- which of our windows had focus last frame (Always on top)
    info.TopFrame()
    -- Close the window if we're back at character select so it doesn't stay on screen; it opens
    -- again by itself once a character is logged in.
    if (not IsLoggedIn()) then
        infoVisible[1] = false
        info.autoOpen = true
        return
    end

    -- Open by default: on addon load and after every login, the window opens on its own
    -- (hidden until /info shows it).
    if (info.autoOpen) then
        info.autoOpen = false
        local nm = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
        if (nm ~= nil and nm ~= '') then infoSelected = nm end
        infoVisible[1] = true
        -- Starts hidden: /info shows it.
        info.windowHidden = true
        lastAutoRefresh = -AUTO_REFRESH_SECONDS -- refresh this character's data right away
    end

    if (not infoVisible[1]) then return end

    -- Refresh the current character's data every 60 seconds, but only while this window is open.
    local nowClock = os.clock()
    if (nowClock - lastAutoRefresh >= AUTO_REFRESH_SECONDS) then
        lastAutoRefresh = nowClock
        pcall(info.CollectInfo)
        if (checkparam_on_info and not info.windowHidden and info.settings.Run('cpauto')) then
            pcall(BeginCapture, true, checkparam_hide_on_refresh)
        end
    end

    if (infoFocus) then
        infoFocus = false
        if (imgui.SetNextWindowFocus ~= nil) then imgui.SetNextWindowFocus() end
    end
    -- No separate Show button any more: /info (or X x3 on a controller) shows the window.
    if (info.windowHidden or info.captureHide) then return end -- captureHide: the Events tab is taking a screenshot

    local ws = info.windowSettings or {}
    if (not info.windowApplied) then
        info.windowApplied = true
        if (tonumber(ws.winX) and tonumber(ws.winY)) then imgui.SetNextWindowPos({ ws.winX, ws.winY }, ImGuiCond_Always) end
        if (tonumber(ws.winW) and tonumber(ws.winH)) then
            imgui.SetNextWindowSize({ ws.winW, ws.winH }, ImGuiCond_Always)
        else
            imgui.SetNextWindowSize({ 480, 420 }, ImGuiCond_FirstUseEver)
        end
    end
    local themeCount = info.theme.Push()
    info.KeepOnTop()
    local mainFlags = (info.C and info.C.Layer) and info.C.Layer('main') or 0
    if (info.MainDimFlags ~= nil) then
        local okD, f = pcall(info.MainDimFlags, mainFlags)
        if (okD and type(f) == 'number') then mainFlags = f end
    end
    info.snap.Before('infomanager:main')
    if (info.C) then info.C.TextBegin('main') end
    if (imgui.Begin('Character Info', infoVisible, mainFlags)) then
        info.snap.After('infomanager:main')
        info.NoteFocus()
        if (info.MainDimRect ~= nil) then pcall(info.MainDimRect) end
        -- Save the window's spot and size once you let go after dragging or resizing it. Only a
        -- mouse press on this window counts, so nothing else (loading, the game resizing) moves it.
        if (imgui.IsMouseDown(0) and info.HoveredHere()) then info.mainDrag = true end
        if (info.mainDrag and not imgui.IsMouseDown(0)) then
            info.mainDrag = false
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            if (okP and type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
            local ww, wh = imgui.GetWindowWidth(), imgui.GetWindowHeight()
            if (okP and wx ~= nil and (wx ~= ws.winX or wy ~= ws.winY or ww ~= ws.winW or wh ~= ws.winH)) then
                info.windowSettings = ws
                ws.winX, ws.winY, ws.winW, ws.winH = wx, wy, ww, wh
                info.SaveWindowSettings()
            end
        end
        imgui.SetNextItemWidth(info.NameWidth(SortedKeys(infoData)))
        if (imgui.BeginCombo('Character', infoSelected or 'none')) then
            for _, p in ipairs(info.ABC(SortedKeys(infoData))) do local n = p[2]
                if (imgui.Selectable(n, n == infoSelected)) then infoSelected = n end
            end
            imgui.EndCombo()
        end

        -- Hide button right after the Character picker: hides the whole window (/info shows it again).
        do
            imgui.SameLine(0, 12)
            if (imgui.Button('Hide##infowindow')) then info.windowHidden = true end
            if (info.DrawUpdateRow ~= nil) then pcall(info.DrawUpdateRow) end -- version and update buttons, at the right edge (im_update.lua)
            if (info.DrawHeaderTime ~= nil) then pcall(info.DrawHeaderTime) end
        end

        local d = infoSelected and infoData[infoSelected]
        if (not d and info.DrawUpdateMsg ~= nil) then pcall(info.DrawUpdateMsg, false) end
        if (d) then
            imgui.TextDisabled('Last updated: ' .. os.date('%Y-%m-%d %H:%M', d.updated))
            if (info.DrawUpdateMsg ~= nil) then pcall(info.DrawUpdateMsg, true) end -- what the update check said, at the right edge
            info.aggro.DrawOption()
            info.DrawJobHeader(d)
            if (info.DrawLastFood ~= nil) then pcall(info.DrawLastFood, infoSelected) end
            if (info.DrawPadHint ~= nil) then pcall(info.DrawPadHint) end
            imgui.Separator()
            info.curTab, info.curTabFrame = info.curTabFrame, nil -- the tab that was open last frame
            -- Just opened (not drawn for a moment): go to the tab picked as "Open on this tab" (Arrange tabs).
            if (os.clock() - (info.mainDrawnAt or -99) > 1) then
                local st = (info.windowSettings or {}).startTab
                if (type(st) == 'string' and st ~= '' and info.selectTab == nil and not info.selectSettings and not info.selectItemsTab) then
                    if (st == 'Settings') then info.selectSettings = true else info.selectTab = st end
                end
            end
            info.mainDrawnAt = os.clock()
            do
                -- The tabs, in the order set on Settings > General > Arrange tabs, sit in rows
                -- (info.DrawTabRows). info.tabEntries[name] draws a built-in tab as a subtab of a combined tab
                -- (BeginTabItem ... EndTabItem); module tabs come from info.ModTabs().
                if (info.tabEntries == nil) then
                    -- info.tabContent[name] = the tab's contents alone (for the main tabs and combined tabs shown as sections).
                    info.tabContent = {}
                    local function Simple(name, fn)
                        info.tabContent[name] = fn
                        return function(dd)
                            if (info.selectTab == name) then
                                info.selectTab = nil
                                if (imgui.BeginTabItem(info.TabLabel(name) .. '###' .. name, nil, ImGuiTabItemFlags_SetSelected or 2)) then info.curTabFrame = name; info.subTab = name; fn(dd); imgui.EndTabItem() end
                            elseif (imgui.BeginTabItem(info.TabLabel(name) .. '###' .. name)) then
                                info.curTabFrame = name
                                info.subTab = name
                                fn(dd)
                                imgui.EndTabItem()
                            end
                        end
                    end
                    local function LogTab(name, kind, areas)
                        -- Drawn by im_quests.lua / im_missions.lua (the plain list is only for when that file is missing).
                        local function Body(dd)
                            local draw = (kind == 'missions') and info.DrawMissions or (kind == 'quests') and info.DrawQuests
                            if (draw) then draw(dd) else DrawLog(dd, kind, areas) end
                        end
                        info.tabContent[name] = Body
                        return function(dd)
                            local fl = info.guides.TabFlags(kind)
                            if (info.selectTab == name) then info.selectTab = nil; fl = bit.bor(fl, ImGuiTabItemFlags_SetSelected or 2) end
                            local open
                            if (fl ~= 0) then open = imgui.BeginTabItem(info.TabLabel(name) .. '###' .. name, nil, fl) else open = imgui.BeginTabItem(info.TabLabel(name) .. '###' .. name) end
                            if (open) then
                                info.subTab = name
                                Body(dd)
                                imgui.EndTabItem()
                            end
                        end
                    end
                    info.tabEntries = {
                        ['Status'] = Simple('Status', function(dd) DrawStatus(dd) end),
                        ['Jobs'] = Simple('Jobs', function(dd)
                            if (info.C ~= nil and info.C.ShareButton ~= nil) then
                                -- Share: unlocked jobs with levels, highest first, e.g. "Jobs (Name): WAR75 NIN37 ...".
                                info.C.ShareButton('Share', 'jobsshare', function(prefix)
                                    local ids = {}
                                    for id, lv in pairs(dd.jobs or {}) do if ((tonumber(lv) or 0) > 0 and JobNames[id]) then ids[#ids + 1] = id end end
                                    table.sort(ids, function(x, y)
                                        local lx, ly = tonumber(dd.jobs[x]) or 0, tonumber(dd.jobs[y]) or 0
                                        if (lx ~= ly) then return lx > ly end
                                        return JobNames[x] < JobNames[y]
                                    end)
                                    local who = infoSelected or ''
                                    local head = 'Jobs' .. ((who ~= '') and (' (' .. who .. ')') or '') .. ':'
                                    local lines, line = {}, head
                                    for _, id in ipairs(ids) do
                                        local it = ' ' .. JobNames[id] .. tostring(dd.jobs[id])
                                        if (#line + #it > 110 and line ~= head) then lines[#lines + 1] = line; line = head .. it else line = line .. it end
                                    end
                                    if (line ~= head) then lines[#lines + 1] = line end
                                    if (#lines == 0) then lines[1] = head .. ' none unlocked yet' end
                                    for i, l in ipairs(lines) do
                                        if (i == 1) then info.C.Queue(prefix .. ' ' .. l)
                                        else info.After((i - 1) * 2, function() info.C.Queue(prefix .. ' ' .. l) end) end
                                    end
                                end)
                                if (imgui.IsItemHovered()) then imgui.SetTooltip('Say your jobs and levels (highest first) in a chat channel you pick.') end
                            end
                            if (imgui.BeginTable('jobs', 2, ImGuiTableFlags_RowBg)) then
                                imgui.TableSetupColumn('Job')
                                imgui.TableSetupColumn('Level')
                                local st = info.SortHeader('jobs', { 'Job', 'Level' })
                                -- Jobs in alphabetical order (BLM, BLU, BRD, ...) unless a header was clicked.
                                local jobOrder = SortedKeys(JobNames)
                                table.sort(jobOrder, function(x, y) return JobNames[x] < JobNames[y] end)
                                info.SortRows(jobOrder, st, {
                                    function(id) return JobNames[id] end,
                                    function(id) return dd.jobs[id] or 0 end,
                                })
                                for _, id in ipairs(jobOrder) do
                                    imgui.TableNextRow()
                                    imgui.TableSetColumnIndex(0); imgui.Text(JobNames[id])
                                    imgui.TableSetColumnIndex(1); imgui.Text(tostring(dd.jobs[id] or 0))
                                end
                                imgui.EndTable()
                            end
                        end),
                        ['Skills'] = Simple('Skills', function(dd) info.DrawSkillsTab(dd) end),
                        ['Rank'] = Simple('Rank', function(dd) DrawRank(dd) end),
                        ['Currencies'] = Simple('Currencies', function(dd) DrawCurrencies(dd) end),
                        ['Resets'] = Simple('Resets', function(dd) DrawResets(dd) end),
                        ['Warps'] = Simple('Warps', function(dd) DrawWarps(dd) end),
                        ['Key Items'] = Simple('Key Items', function(dd) DrawKeyItems(dd) end),
                        ['Quests'] = LogTab('Quests', 'quests', QuestAreas),
                        ['Missions'] = LogTab('Missions', 'missions', MissionAreas),
                        ['Items'] = (function() info.tabContent['Items'] = function() Items.Draw() end; return nil end)() or function()
                            -- /find selects this tab on the frame after it is typed.
                            local itemsFlags = info.selectItemsTab and (ImGuiTabItemFlags_SetSelected or 2) or 0
                            info.selectItemsTab = false
                            local itemsOpen
                            local lbl = info.TabLabel('Items') .. '###Items'
                            if (itemsFlags ~= 0) then itemsOpen = imgui.BeginTabItem(lbl, nil, itemsFlags) else itemsOpen = imgui.BeginTabItem(lbl) end
                            if (itemsOpen) then
                                info.subTab = 'Items'
                                Items.Draw()
                                imgui.EndTabItem()
                            end
                        end,
                        ['LFP'] = Simple('LFP', function() info.lfp.Draw() end),
                        ['History'] = Simple('History', function() info.DrawHistory() end),
                        ['Lookup'] = Simple('Lookup', function() info.DrawLookup() end),
                        ['Exp Camps'] = Simple('Exp Camps', function() info.expcamps.Draw() end),
                        ['Metrics'] = Simple('Metrics', function() info.metrics.Draw() end),
                        ['Reminders'] = Simple('Reminders', function() info.settings.DrawReminders() end),
                    }
                end
                local modByName = {}
                for _, mt in ipairs(info.ModTabs()) do modByName[mt.name] = mt end
                -- A tab as a subtab inside a combined tab.
                local function DrawOne(name)
                    if (modByName[name] ~= nil) then
                        info.DrawModTab(modByName[name], d)
                    elseif (info.tabEntries[name] ~= nil and info.settings.Tab(name)) then
                        local okT, errT = pcall(info.tabEntries[name], d)
                        if (not okT) then info.modErrors['tab:' .. name] = tostring(errT) end
                    end
                end
                -- A tab's contents alone.
                local function DrawContent(name)
                    local fn = (modByName[name] ~= nil) and modByName[name].draw or info.tabContent[name]
                    if (name == 'Settings') then fn = info.settings.Draw end
                    if (fn == nil) then return end
                    local okT, errT = pcall(fn, d)
                    if (not okT) then
                        info.modErrors['tab:' .. name] = tostring(errT)
                        imgui.TextColored({ 1, 0.4, 0.4, 1 }, 'Error: ' .. tostring(errT))
                    end
                end
                local tabs = {}
                for _, name in ipairs(info.settings.TopOrder()) do
                    if (info.settings.Shown(name)) then
                        local g = (name:sub(1, 6) == 'group:') and info.TabGroupByKey(name) or nil
                        if (g ~= nil) then tabs[#tabs + 1] = { key = name, label = g.name, group = g }
                        elseif (modByName[name] ~= nil or info.tabContent[name] ~= nil) then
                            tabs[#tabs + 1] = { key = name, label = info.TabLabel(name) }
                        end
                    end
                end
                tabs[#tabs + 1] = { key = 'Settings', label = 'Settings' }
                local cur = info.PickMainTab(tabs)
                info.DrawTabRows(tabs, cur)
                info.curTabFrame = cur.key
                imgui.PushID('maintab' .. cur.key)
                -- A combined tab (Settings > General > Arrange tabs) holds its tabs in a tab bar of its own.
                if (cur.group ~= nil) then info.DrawTabGroup(cur.group, cur.key, DrawOne, DrawContent)
                else DrawContent(cur.key) end
                imgui.PopID()
            end
        else
            info.aggro.DrawOption()
            imgui.Text('No data saved yet.')
        end
    end
    imgui.End()
    if (info.C) then info.C.TextEnd() end
    if (info.MainDimEnd ~= nil) then pcall(info.MainDimEnd) end
    -- Walkthrough and key item windows (opened by double-clicking in the Quests, Missions and Key Items tabs).
    do
        local gd = infoSelected and infoData[infoSelected]
        info.guides.DrawGuideWindow(gd)
        info.guides.DrawKIWindow(gd, { quests = QuestAreas, missions = MissionAreas })
    end
    info.theme.Pop(themeCount)

    -- The window's X hides it like the Hide button instead of closing it (/info does the same).
    if (not infoVisible[1]) then
        infoVisible[1] = true
        info.windowHidden = true
    end
end
-- ===== end /info popup =====

-- ===== Bottom bar =====
-- A small always-on bar: job, EXP, EXP/hr, TNL and, only while the EXP boost buff is on, its
-- details. Drag it to move it, drag its lower right corner to size it.
local barFile = infoDir .. '\\bar_settings.lua'
local bar = { visible = true, x = 0, y = 600, w = 870, h = 24, v = 2 } -- v: the file's version (see LoadBar)
local barApply = false -- true: force the saved position and size on the next frame
-- What the bar shows and how it looks (Settings > Exp), saved in bar_settings.lua with its spot.
-- hide[part] = true leaves a part out; colors are only used with own = true.
info.BAR_PARTS = { { 'job', 'Job and level' }, { 'xp', 'XP (current / needed)' }, { 'pct', 'Percent' }, { 'rate', 'XP per hour' },
    { 'tnl', 'TNL (XP to next level)' }, { 'fill', 'EXP progress bar' }, { 'boost', 'Exp Buff (while an EXP ring or similar is on)' } }
info.BAR_COLORS = {
    { 'text', 'Text', { 1, 1, 1, 1 } }, { 'pct', 'Percent', { 1.0, 0.4, 0.4, 1 } },
    { 'fill', 'EXP bar', { 0.90, 0.70, 0.00, 1 } }, { 'boost', 'Exp Buff bar', { 0.90, 0.70, 0.00, 1 } },
    { 'empty', 'Empty part of the bars', { 0.16, 0.29, 0.48, 0.54 } }, { 'name', 'Exp Buff name', { 0.65, 0.65, 0.65, 1 } },
    { 'back', 'Background', { 0.06, 0.06, 0.06, 1 } },
}
function info.BarShows(part) return not (type(bar.hide) == 'table' and bar.hide[part]) end
-- Your color for a part of the bar, or nil / the usual one when your own colors are off.
function info.BarColor(key, usual)
    if (not bar.own) then return usual end
    local c = type(bar.colors) == 'table' and bar.colors[key] or nil
    if (type(c) == 'table') then return c end
    for _, d in ipairs(info.BAR_COLORS) do if (d[1] == key) then return d[3] end end
    return usual
end

local function SaveBar()
    ashita.fs.create_dir(infoDir)
    local f = io.open(barFile, 'w')
    if (not f) then return end
    f:write('return ' .. Serialize(bar))
    f:close()
end

-- Default place is the bottom left corner of the screen.
local function DefaultBarPosition()
    pcall(function() bar.y = imgui.GetIO().DisplaySize.y - bar.h end)
    bar.x = 0
end

local function LoadBar()
    DefaultBarPosition()
    local saved = ReadInfo(barFile)
    if (type(saved) == 'table') then
        for k, v in pairs(saved) do bar[k] = v end
        -- A bar saved at the old, taller size is shrunk, keeping its bottom edge where it was.
        -- (Not since the height can be picked: a file with v in it is left alone.)
        if (bar.h == 32 and saved.v == nil) then bar.y, bar.h = bar.y + 8, 24 end
    end
end

-- /info bar : show or hide.  /info bar width <n>  /info bar pos <x> <y>  /info bar reset
function info.BarCommand(what, a, b)
    local function say(msg) print(chat.header('InfoManager'):append(chat.message(msg))) end
    what = what and what:lower() or nil
    if (what == nil) then
        bar.visible = not bar.visible
        say('Bottom bar ' .. (bar.visible and 'shown.' or 'hidden.'))
    elseif (what == 'width' and tonumber(a) ~= nil) then
        bar.w = math.max(tonumber(a), 300)
    elseif (what == 'pos' and tonumber(a) ~= nil and tonumber(b) ~= nil) then
        bar.x, bar.y = tonumber(a), tonumber(b)
    elseif (what == 'reset') then
        bar.visible, bar.w = true, 870
        info.BarFit(true)
        DefaultBarPosition()
    else
        say('Usage: /info bar  |  /info bar width <n>  |  /info bar pos <x> <y>  |  /info bar reset')
        return
    end
    barApply = true
    SaveBar()
end

-- The bar uses its own bold Windows font, which stays sharp. Change BAR_FONT_SIZE to resize the
-- text (16 fits the bar's height), then reload the addon.
local BAR_FONT_FILE = 'C:\\Windows\\Fonts\\tahomabd.ttf'
local BAR_FONT_SIZE = 16
local barFont = nil

-- Called once from the load event, because fonts must not be added while a frame is being drawn.
local function LoadBarFont()
    local ok, font = pcall(function() return imgui.AddFontFromFileTTF(BAR_FONT_FILE, BAR_FONT_SIZE) end)
    if (ok) then barFont = font end
end

-- Returns true if the font was pushed and needs a PopFont.
local function PushBarFont()
    if (barFont == nil) then return false end
    -- Newer Ashita takes a size here; older versions only take the font.
    local size = BAR_FONT_SIZE * ((info.C ~= nil) and info.C.TextScale('lvlbar') or 1)
    return pcall(imgui.PushFont, barFont, size) or pcall(imgui.PushFont, barFont)
end
-- The bar's height for its text size, keeping the bottom edge where it is. quiet = don't save yet.
function info.BarFit(quiet)
    local h = math.ceil(BAR_FONT_SIZE * ((info.C ~= nil) and info.C.TextScale('lvlbar') or 1)) + 8
    bar.y, bar.h = bar.y + bar.h - h, h
    if (quiet) then return end
    barApply = true
    SaveBar()
end

local function BarText(text, y, color)
    if (color ~= nil) then imgui.PushStyleColor(ImGuiCol_Text, color) end
    imgui.SetCursorPos({ imgui.GetCursorPosX(), y })
    -- TextUnformatted: a % sign in Text would be read as a format code.
    imgui.TextUnformatted(text)
    if (color ~= nil) then imgui.PopStyleColor(1) end
    imgui.SameLine()
end

local function TextWidth(text)
    local ok, w = pcall(function()
        local size = imgui.CalcTextSize(text)
        if (type(size) == 'number') then return size end
        return size.x or size[1]
    end)
    return (ok and type(w) == 'number') and w or (#text * 7)
end

local function DrawBarContents()
    local player = AshitaCore:GetMemoryManager():GetPlayer()
    -- Real levels, not the synced ones: GetJobLevel is the level you have on that job, while
    -- GetMainJobLevel / GetSubJobLevel drop to the sync level. The sub job is capped at half the main.
    local mainId = player:GetMainJob()
    local realMain = SafeCall(player, { 'GetJobLevel' }, mainId)
    if (realMain <= 0) then realMain = player:GetMainJobLevel() end
    local job = (JobNames[mainId] or '?') .. tostring(realMain)
    -- No sub job (not unlocked or none set) shows just the main job, e.g. "THF1".
    local sub = player:GetSubJob()
    if (sub > 0 and info.HasSubJob(player)) then
        local realSub = SafeCall(player, { 'GetJobLevel' }, sub)
        -- Sub job level is half the main (rounded down) but never below 1, like the game shows.
        if (realSub <= 0) then realSub = player:GetSubJobLevel() else realSub = math.max(1, math.min(realSub, math.floor(realMain / 2))) end
        job = job .. ' / ' .. (JobNames[sub] or '?') .. tostring(realSub)
    end

    local cur = SafeCall(player, { 'GetExpCurrent' })
    local max = SafeCall(player, { 'GetExpNeeded' })
    local frac = (max > 0) and math.min(cur / max, 1) or 0

    local y = imgui.GetCursorPosY()
    local height = imgui.GetTextLineHeight()
    local function Progress(value, width, overlay, color)
        imgui.SetCursorPos({ imgui.GetCursorPosX(), y })
        if (color ~= nil) then
            imgui.PushStyleColor(ImGuiCol_PlotHistogram, color)
            imgui.PushStyleColor(ImGuiCol_FrameBg, info.BarColor('empty'))
        end
        imgui.ProgressBar(value, { width, height }, overlay or '')
        if (color ~= nil) then imgui.PopStyleColor(2) end
        imgui.SameLine()
    end

    -- The parts ticked on Settings > Exp, in this order.
    local Shows, textCol = info.BarShows, info.BarColor('text')
    local head = {}
    if (Shows('job')) then head[#head + 1] = job end
    if (Shows('xp')) then head[#head + 1] = string.format('XP: %d/%d', cur, max) end
    if (#head > 0) then BarText(table.concat(head, '   '), y, textCol) end
    if (Shows('pct')) then BarText(string.format('%d%%', math.floor(frac * 100)), y, info.BarColor('pct', { 1.0, 0.4, 0.4, 1.0 })) end
    local tail = {}
    if (Shows('rate')) then tail[#tail + 1] = '(' .. FormatNumber(ExpPerHour()) .. ' XP/hr)' end
    if (Shows('tnl')) then tail[#tail + 1] = string.format('TNL: %d', math.max(max - cur, 0)) end
    if (#tail > 0) then BarText(table.concat(tail, '  '), y, textCol) end

    -- Whatever width is left goes to the EXP bar, shared with the buff's while it is on.
    local left = math.max(imgui.GetWindowWidth() - imgui.GetCursorPosX() - 8, 50)
    if (not Shows('boost') or not HasDedication()) then
        if (Shows('fill')) then Progress(frac, left, nil, info.BarColor('fill')) end
        return
    end

    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    local boost = infoData[name] and infoData[name].dedication
    local label = 'Exp Buff: ' .. (boost and FormatNumber(boost.max - boost.got) or '?')
    local bars = math.max(left - TextWidth(label) - 20, 100)
    local xpWidth = math.floor(bars * 0.6)
    if (Shows('fill')) then Progress(frac, xpWidth, nil, info.BarColor('fill')) end
    BarText(label, y, textCol)
    -- This bar shows what is left, so it drains as you gain EXP.
    local width = math.max(imgui.GetWindowWidth() - imgui.GetCursorPosX() - 8, 40)
    -- The item's name goes inside the bar, dimmer than the rest. The long name is shortened if
    -- it does not fit.
    local title = boost and boost.name or 'item unknown'
    if (TextWidth(title) > width - 8) then title = title:gsub('^Tales of the ', '') end
    -- ImGui places a progress bar's own overlay text just past the fill, so it moves as the bar
    -- drains. Draw the bar empty of text and put the name over its middle instead.
    local barX = imgui.GetCursorPosX()
    Progress(boost and (boost.max - boost.got) / boost.max or 0, width, nil, info.BarColor('boost'))
    imgui.SetCursorPos({ barX + math.max((width - TextWidth(title)) / 2, 0), y })
    BarText(title, y, info.BarColor('name', { 0.65, 0.65, 0.65, 1.0 }))
end

-- Settings > Exp: the Exp Bar's options, then the level-up Ding! button (im_misc.lua).
function info.DrawExpPage()
    local C = info.C
    if (C == nil) then return end
    imgui.Text('Exp Bar')
    local on = { info.settings.On('bar') and bar.visible == true }
    if (imgui.Checkbox('Show the Exp Bar##expon', on)) then
        info.settings.Set('off', 'bar', on[1])
        if (on[1]) then bar.visible = true; SaveBar() end
    end
    C.Tip('The job, level and EXP bar. Drag it to move it, drag its lower right corner to size it. Also: /info bar')
    imgui.SameLine()
    local lock = { bar.lock == true }
    if (imgui.Checkbox('Lock it in place##explock', lock)) then bar.lock = lock[1] or nil; SaveBar() end
    C.Tip('It can\'t be dragged or sized with the mouse while this is on.')
    imgui.Text('What it shows:')
    imgui.Indent(12)
    for _, p in ipairs(info.BAR_PARTS) do
        local v = { info.BarShows(p[1]) }
        if (imgui.Checkbox(p[2] .. '##exppart' .. p[1], v)) then
            bar.hide = type(bar.hide) == 'table' and bar.hide or {}
            bar.hide[p[1]] = (not v[1]) or nil
            SaveBar()
        end
    end
    imgui.Unindent(12)
    imgui.Text('Size:')
    imgui.Indent(12)
    C.TextSlider('lvlbar', 'Text size')
    C.Tip('The same as Exp Bar on Settings > Show / Hide bar. The bar\'s height follows it.')
    local w = C.NumSlider('Width##expw', math.floor(bar.w + 0.5), 200, 2000, 4000, 220)
    if (w ~= nil) then bar.w = w; barApply = true; SaveBar() end
    local h = C.NumSlider('Height##exph', math.floor(bar.h + 0.5), 16, 80, 200, 220)
    if (h ~= nil) then bar.y, bar.h = bar.y + bar.h - h, h; barApply = true; SaveBar() end
    if (imgui.SmallButton('Put it back in the bottom left corner##exppos')) then DefaultBarPosition(); barApply = true; SaveBar() end
    imgui.Unindent(12)
    imgui.Text('Look:')
    imgui.Indent(12)
    local bg = { tonumber(bar.bg) or 0.94 }
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.SliderFloat('Background (0 = see-through)##expbg', bg, 0, 1, '%.2f')) then bar.bg = bg[1]; SaveBar() end
    local own = { bar.own == true }
    if (imgui.Checkbox('Use my own colors##expown', own)) then bar.own = own[1] or nil; SaveBar() end
    if (bar.own) then
        bar.colors = type(bar.colors) == 'table' and bar.colors or {}
        for i, d in ipairs(info.BAR_COLORS) do
            if (type(bar.colors[d[1]]) ~= 'table') then bar.colors[d[1]] = { d[3][1], d[3][2], d[3][3], d[3][4] } end
            if (i % 4 ~= 1) then imgui.SameLine() end
            if (imgui.ColorEdit4(d[2] .. '##expcol' .. d[1], bar.colors[d[1]], ImGuiColorEditFlags_NoInputs or 32)) then SaveBar() end
        end
    end
    imgui.Unindent(12)
    if (info.DrawDingOption ~= nil) then
        imgui.Separator()
        imgui.Text('Level up')
        info.DrawDingOption()
    end
    C.ResetButton('exp', function()
        bar.visible, bar.hide, bar.lock, bar.bg, bar.own, bar.colors, bar.w = true, nil, nil, nil, nil, nil, 870
        info.settings.Set('off', 'bar', true)
        C.SetTextScale('lvlbar', 1) -- sets the height too and saves
        if (info.ResetDing ~= nil) then info.ResetDing() end
    end, 'the Exp Bar and Ding! options (the bar stays where it is)')
end

local function DrawBar()
    if (not bar.visible or not IsLoggedIn()) then return end

    local cond = barApply and ImGuiCond_Always or ImGuiCond_FirstUseEver
    imgui.SetNextWindowPos({ bar.x, bar.y }, cond)
    imgui.SetNextWindowSize({ bar.w, bar.h }, cond)
    local applied = barApply
    barApply = false

    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoScrollbar,
        ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoFocusOnAppearing)
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 8, 4 })
    imgui.PushStyleVar(ImGuiStyleVar_WindowMinSize, { 100, 16 }) -- allow a bar shorter than the default minimum
    imgui.PushStyleVar(ImGuiStyleVar_FramePadding, { 4, 0 })      -- keeps text after a progress bar level
    if (info.C and info.C.Layer) then flags = bit.bor(flags, info.C.Layer('lvlbar')) end
    if (bar.lock) then flags = bit.bor(flags, ImGuiWindowFlags_NoMove or 4, ImGuiWindowFlags_NoResize or 2) end
    if (tonumber(bar.bg)) then imgui.SetNextWindowBgAlpha(bar.bg) end
    local back = info.BarColor('back')
    if (back ~= nil) then imgui.PushStyleColor(ImGuiCol_WindowBg, { back[1], back[2], back[3], tonumber(bar.bg) or 0.94 }) end
    if (not applied) then info.snap.Before('infomanager:lvlbar') end
    if (imgui.Begin('InfoManagerBar', { true }, flags)) then
        info.snap.After('infomanager:lvlbar')
        local pushed = PushBarFont()
        local ok, err = pcall(DrawBarContents)
        if (pushed) then imgui.PopFont() end
        if (not ok) then imgui.Text('Bar error: ' .. tostring(err)) end

        -- Remember where it was dragged or sized to, once the mouse is released.
        if (not applied and not imgui.IsMouseDown(0)) then
            local x, y = imgui.GetWindowPos()
            local w, h = imgui.GetWindowWidth(), imgui.GetWindowHeight()
            if (x ~= bar.x or y ~= bar.y or w ~= bar.w or h ~= bar.h) then
                bar.x, bar.y, bar.w, bar.h = x, y, w, h
                SaveBar()
            end
        end
    end
    imgui.End()
    if (back ~= nil) then imgui.PopStyleColor(1) end
    imgui.PopStyleVar(3)
end
-- ===== end bottom bar =====

-- ===== Gil / items window =====
-- Small window: this character's gil, gil across all saved characters, Silent Oil and Prism Powder
-- counts, the charges left on a Chariot Band, and the total charges left across all Warp Cudgels
-- and Reraise Earrings. /info gil shows or hides it.
-- Item IDs are from memory (Instant Warp = 4181, Instant Reraise = 4182); verify on first run.
-- Shihei = 1179, Shinobi-Tabi = 1194 (also from memory).
local TallyItems = { silentoil = 4165, prismpowder = 4164, instantwarp = 4181, instantreraise = 4182,
                     shihei = 1179, shinobitabi = 1194 }
-- EXP rings. A row (and its recast countdown) is shown only for the rings this character owns.
-- Charges per the HorizonXI wiki: Chariot 3, Emperor 5, Empress 10. Matched by id or by name.
local RINGS = {
    { key = 'chariot', id = 15761, name = 'chariot band', label = 'Chariot Band', max = 3 },
    { key = 'emperor', id = 15763, name = 'emperor band', label = 'Emperor Band', max = 5 },
    { key = 'empress', id = 15762, name = 'empress band', label = 'Empress Band', max = 10 },
}
-- Job food rows (Tuna Sushi, Wizard Cookie, ...) are set up in info.tallycfg (Item options).
-- Charged items that are added up across every copy you own. `max` is the charges one fresh item
-- holds, so 2 cudgels with 30 charges each show 60/60. Items are matched by their in-game name,
-- so no item ID is needed. Warp Cudgel holds 30 charges and Reraise Earring holds 10.
local CHARGE_ITEMS = {
    warpcudgel     = { name = 'warp cudgel',     max = 30, label = 'Warp Cudgel' },
    reraiseearring = { name = 'reraise earring', max = 10, label = 'Reraise Earring' },
    reraisehairpin = { name = 'reraise hairpin', max = 10, label = 'Reraise Hairpin' },
}
local itemNameCache = {} -- item id -> lowercase English name (false if it has none)
local function ItemNameLower(id)
    local c = itemNameCache[id]
    if (c ~= nil) then return c end
    local ok, name = pcall(function()
        local res = AshitaCore:GetResourceManager():GetItemById(id)
        if (res == nil) then return nil end
        local n = res.Name
        if (type(n) == 'string') then return n end
        if (type(n) == 'table' or type(n) == 'userdata') then return n[1] end
        return nil
    end)
    if (ok and type(name) == 'string' and name ~= '') then
        itemNameCache[id] = name:lower()
    else
        itemNameCache[id] = false
    end
    return itemNameCache[id]
end
-- ASSUMPTION: a charged item stores its remaining charges in byte 1 (0-based) of the item's extra
-- data. If the window shows the wrong number, run /info chariot and send me the bytes it prints.
local CHARGE_BYTE = 1
local tallyVisible = { true }
local tally = { gil = nil, silentoil = 0, prismpowder = 0, instantwarp = 0, instantreraise = 0, shihei = 0, shinobitabi = 0, charges = nil, rawExtra = nil, charged = {}, scanned = 0 }

-- Returns byte `i` (0-based) of an item's extra data, whether the client hands it over as a string or a table.
local function ExtraByte(it, i)
    local ok, v = pcall(function()
        local ex = it.Extra
        if (type(ex) == 'string') then return ex:byte(i + 1) end
        if (type(ex) == 'table') then return ex[i + 1] or ex[i] end
        return nil
    end)
    return ok and v or nil
end

local function ExtraHex(it)
    local parts = {}
    for i = 0, 23 do
        local b = ExtraByte(it, i)
        if (b == nil) then break end
        parts[#parts + 1] = string.format('%02X', b)
    end
    return table.concat(parts, ' ')
end

-- Charged items keep their next-use time in bytes 4-7 of the extra data (seconds since the
-- Vana'diel epoch, which is 1009810800 in Unix time). Returns the Unix time the item can be used
-- again, or nil if it can't be read.
-- ASSUMPTION: the layout was worked out from your /info charges dump; if a countdown looks wrong, send me the bytes.
local VANA_EPOCH = 1009810800
local function ReadyAt(it)
    local b0, b1, b2, b3 = ExtraByte(it, 4), ExtraByte(it, 5), ExtraByte(it, 6), ExtraByte(it, 7)
    if (b0 == nil or b1 == nil or b2 == nil or b3 == nil) then return nil end
    local v = b0 + b1 * 256 + b2 * 65536 + b3 * 16777216
    if (v == 0) then return nil end
    local t = v + VANA_EPOCH
    if (t > os.time() + 10 * 86400) then return nil end -- not a plausible time
    return t
end

-- Rescans the bags at most once a second (a full scan is ~1000 calls, too many to do every frame).
local function RefreshTally()
    if (os.clock() - tally.scanned < 1) then return end
    tally.scanned = os.clock()

    local ok, gil = pcall(GetGil)
    tally.gil = (ok and type(gil) == 'number') and gil or tally.gil

    local counts = { silentoil = 0, prismpowder = 0, instantwarp = 0, instantreraise = 0, shihei = 0, shinobitabi = 0 }
    local rings = {}
    for _, r in ipairs(RINGS) do rings[r.key] = { count = 0, charges = nil, raw = nil, coolAt = nil, readyCount = 0 } end
    -- Items counted by name (job food and items added in Item options).
    local nameList = info.tallycfg.Names()
    local nameSet = {}
    for _, n in ipairs(nameList) do nameSet[n] = true end
    local foodCount = {}
    local charged = {}
    for key in pairs(CHARGE_ITEMS) do charged[key] = { count = 0, left = 0, bad = false, raw = nil, coolAt = nil, readyCount = 0 } end
    pcall(function()
        local inv = AshitaCore:GetMemoryManager():GetInventory()
        for container = 0, 12 do
            if (container ~= 3) then -- skip the temporary container
                local max = inv:GetContainerCountMax(container)
                for slot = 0, max do
                    local it = inv:GetContainerItem(container, slot)
                    if (it ~= nil) then
                        for key, id in pairs(TallyItems) do
                            if (it.Id == id) then counts[key] = counts[key] + (it.Count or 0) end
                        end
                        local lname = ItemNameLower(it.Id)
                        if (lname and nameSet[lname]) then foodCount[lname] = (foodCount[lname] or 0) + (it.Count or 0) end
                        for _, r in ipairs(RINGS) do
                            if (it.Id == r.id or lname == r.name) then
                                local rr = rings[r.key]
                                rr.count = rr.count + 1
                                local b = ExtraByte(it, CHARGE_BYTE)
                                -- With several of the same band, show the one with the most charges.
                                if (b ~= nil and (rr.charges == nil or b > rr.charges)) then rr.charges = b end
                                rr.raw = rr.raw or ExtraHex(it)
                                -- A band that is cooling down sets the countdown (the longest one if several);
                                -- bands that can be used right now are counted as ready.
                                local ra = ReadyAt(it)
                                if (b == nil or b > 0) then
                                    if (ra ~= nil and ra > os.time()) then
                                        if (rr.coolAt == nil or ra > rr.coolAt) then rr.coolAt = ra end
                                    else
                                        rr.readyCount = rr.readyCount + 1
                                    end
                                end
                            end
                        end
                        for key, ci in pairs(CHARGE_ITEMS) do
                            if (lname == ci.name) then
                                local c = charged[key]
                                c.count = c.count + 1
                                local b = ExtraByte(it, CHARGE_BYTE)
                                if (b ~= nil and b <= ci.max) then
                                    c.left = c.left + b
                                else
                                    c.bad = true -- unreadable or out of range: the charge byte guess is off
                                end
                                c.raw = c.raw or ExtraHex(it)
                                local ra = ReadyAt(it)
                                if (b == nil or b > 0) then
                                    if (ra ~= nil and ra > os.time()) then
                                        if (c.coolAt == nil or ra > c.coolAt) then c.coolAt = ra end
                                    else
                                        c.readyCount = c.readyCount + 1
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end)
    tally.silentoil, tally.prismpowder = counts.silentoil, counts.prismpowder
    tally.instantwarp, tally.instantreraise = counts.instantwarp, counts.instantreraise
    tally.shihei, tally.shinobitabi = counts.shihei, counts.shinobitabi
    tally.rings = rings
    tally.foodCount = foodCount
    tally.charged = charged
end

-- /info chariot or /info charges : prints the raw extra data of the charged items, to check CHARGE_BYTE.
function info.PrintChariotExtra()
    RefreshTally()
    local function say(msg) print(chat.header('InfoManager'):append(chat.message(msg))) end
    for _, r in ipairs(RINGS) do
        local rr = tally.rings and tally.rings[r.key]
        say((rr and rr.raw) and (r.label .. ' extra data: ' .. rr.raw) or ('No ' .. r.label .. ' found in your bags.'))
    end
    for key, ci in pairs(CHARGE_ITEMS) do
        local c = tally.charged[key]
        if (c == nil or c.count == 0) then
            say('No ' .. ci.label .. ' found in your bags.')
        else
            say(ci.label .. ' x' .. c.count .. ' (first one) extra data: ' .. (c.raw or '?'))
        end
    end
end

-- ===== Item options =====
-- Which item rows the gil panel shows, for which jobs, the counts where their text changes color,
-- the colors, and the text size. Saved to tally_items.lua. Shown on Reminders > Items ("Items window panel"),
-- which /info item options opens. Gil and Total gil always show.
info.tallycfg = (function()
    local RED, ORANGE, GREEN = { 1.0, 0.3, 0.3, 1 }, { 1.0, 0.65, 0.1, 1 }, { 0.4, 1.0, 0.4, 1 }
    -- scheme: default color steps. red below t1, orange below t2, green from t2 up.
    local SCHEMES = { stock = { 3, 8 }, tool = { 6, 21 }, scroll = { 1, 1 }, ring = { 1, 2 } }
    -- kind: id = counted by item id (TallyItems), charged = CHARGE_ITEMS, ring = RINGS, name = by item name.
    -- food = true keeps the row at the bottom of the panel. subJobs: sub jobs that make the item
    -- usable (Shihei / Shinobi-Tabi for Utsusemi / Tonko as /NIN); most items only matter for the main job.
    local BUILTIN = {
        { key = 'silentoil',      label = 'Silent Oil',      kind = 'id',      scheme = 'stock' },
        { key = 'prismpowder',    label = 'Prism Powder',    kind = 'id',      scheme = 'stock' },
        { key = 'shihei',         label = 'Shihei',          kind = 'id',      scheme = 'tool', subJobs = { 13 } },
        { key = 'shinobitabi',    label = 'Shinobi-Tabi',    kind = 'id',      scheme = 'tool', subJobs = { 13 } },
        { key = 'instantwarp',    label = 'Instant Warp',    kind = 'id',      scheme = 'scroll', suffix = '/1' },
        { key = 'instantreraise', label = 'Instant Reraise', kind = 'id',      scheme = 'scroll', suffix = '/1' },
        { key = 'warpcudgel',     label = 'Warp Cudgel',     kind = 'charged', scheme = 'stock' },
        { key = 'reraiseearring', label = 'Reraise Earring', kind = 'charged', scheme = 'stock' },
        { key = 'reraisehairpin', label = 'Reraise Hairpin', kind = 'charged', scheme = 'stock' },
        { key = 'chariot',        label = 'Chariot Band',    kind = 'ring',    scheme = 'ring', hideNone = true },
        { key = 'emperor',        label = 'Emperor Band',    kind = 'ring',    scheme = 'ring', hideNone = true },
        { key = 'empress',        label = 'Empress Band',    kind = 'ring',    scheme = 'ring', hideNone = true },
        { key = 'tunasushi',      label = 'Tuna Sushi',      kind = 'name', name = 'tuna sushi',     scheme = 'stock', jobs = { 9 },     food = true },
        { key = 'ikragunkan',     label = 'Ikra Gunkan',     kind = 'name', name = 'ikra gunkan',    scheme = 'stock', jobs = { 7 },     food = true },
        { key = 'wizardcookie',   label = 'Wizard Cookie',   kind = 'name', name = 'wizard cookie',  scheme = 'tool',  jobs = { 3, 15 }, food = true },
        { key = 'meatjerky',      label = 'Meat Jerky',      kind = 'name', name = 'meat jerky',     scheme = 'stock', jobs = { 13 },    food = true },
        { key = 'selbinamilk',    label = 'Selbina Milk',    kind = 'name', name = 'selbina milk',   scheme = 'stock', jobs = { 13 },    food = true },
        { key = 'garliccracker',  label = 'Garlic Cracker',  kind = 'name', name = 'garlic cracker', scheme = 'tool',  jobs = { 13 },    food = true },
    }
    local file = infoDir .. '\\tally_items.lua'
    local S = nil -- saved settings: { includeSub, size, items = { [key] = {...} }, custom = { { key, label, name } } }
    local W = { newName = { '' }, newMsg = nil }

    -- Every game item by name: the short in-game name ("Wandering Tale") and the full names used in chat
    -- ("tale(s) of the Wandering Heroes"). Built the first time it is needed.
    -- A leading "the" / "a" doesn't matter.
    local function Plain(n)
        n = (n or ''):lower():gsub('^%s+', ''):gsub('%s+$', ''):gsub('%s+', ' ')
        n = n:gsub('^the ', ''):gsub('^an? ', '')
        return n
    end
    local index, indexAt = nil, -100
    local function Index()
        if (index ~= nil) then return index end
        if (os.clock() - indexAt < 30) then return nil end -- the game's item list wasn't there yet: try again later
        indexAt = os.clock()
        local byName, byLog, list = {}, {}, {}
        local function Str(v)
            if (type(v) == 'string') then return v end
            local ok, s = pcall(function() return v[1] end)
            return (ok and type(s) == 'string') and s or ''
        end
        pcall(function()
            local rm = AshitaCore:GetResourceManager()
            for id = 1, 29695 do
                local it = rm:GetItemById(id)
                local n = (it ~= nil) and Str(it.Name) or ''
                if (n ~= '' and n ~= '.') then
                    local one, many = Str(it.LogNameSingular), Str(it.LogNamePlural)
                    byName[Plain(n)] = byName[Plain(n)] or n
                    for _, l in ipairs({ one, many }) do if (l ~= '') then byLog[Plain(l)] = byLog[Plain(l)] or n end end
                    list[#list + 1] = { n, (n .. ' ' .. one .. ' ' .. many):lower() }
                end
            end
        end)
        if (#list == 0) then return nil end
        index = { byName = byName, byLog = byLog, list = list }
        return index
    end
    -- The in-game name of the item typed (nil = no such item, or the item list isn't there: second value false).
    local function FindItem(typed)
        local ix = Index()
        if (ix == nil) then return nil, false end
        local p = Plain(typed)
        return ix.byName[p] or ix.byLog[p], true
    end
    -- Up to 6 items that look most like what was typed.
    local function Suggest(typed)
        local ix = Index()
        if (ix == nil) then return {} end
        local words = {}
        for w in Plain(typed):gmatch('[%w\']+') do
            if (#w >= 3 and w ~= 'the') then words[#words + 1] = (#w > 3) and w:gsub('s$', '') or w end
        end
        local hits, seen = {}, {}
        for _, e in ipairs(ix.list) do
            local n = 0
            for _, w in ipairs(words) do if (e[2]:find(w, 1, true)) then n = n + 1 end end
            if (n > 0 and not seen[e[1]]) then seen[e[1]] = true; hits[#hits + 1] = { e[1], n } end
        end
        table.sort(hits, function(a, b)
            if (a[2] ~= b[2]) then return a[2] > b[2] end
            if (#a[1] ~= #b[1]) then return #a[1] < #b[1] end
            return a[1] < b[1]
        end)
        local out = {}
        for i = 1, math.min(6, #hits) do out[i] = hits[i][1] end
        return out
    end

    local function Copy(c) return { c[1], c[2], c[3], c[4] } end
    local function Default(def)
        local t = SCHEMES[def.scheme] or SCHEMES.stock
        local jobs, subJobs = {}, {}
        for _, j in ipairs(def.jobs or {}) do jobs[j] = true end
        for _, j in ipairs(def.subJobs or {}) do subJobs[j] = true end
        return { on = true, jobs = jobs, subJobs = subJobs, t1 = t[1], t2 = t[2], c1 = Copy(RED), c2 = Copy(ORANGE), c3 = Copy(GREEN),
            size = 0, hideNone = def.hideNone == true }
    end

    local function Save()
        if (S == nil) then return end
        ashita.fs.create_dir(infoDir)
        local f = io.open(file, 'w')
        if (not f) then return end
        f:write('return ' .. Serialize(S))
        f:close()
    end

    local function Load()
        if (S ~= nil) then return S end
        local saved = ReadInfo(file)
        S = (type(saved) == 'table') and saved or {}
        S.items = S.items or {}
        S.custom = S.custom or {}
        S.removed = S.removed or {} -- built-in rows you removed (key = true); Restore brings them back
        S.size = tonumber(S.size) or 1.0
        return S
    end

    -- Food names (a guess from the name, user can change it per item): sushi, cookies, jerky...
    local FOOD_WORDS = { 'sushi', 'gunkan', 'cookie', 'jerky', 'milk', 'cracker', 'pie', 'steak', 'soup', 'stew', 'juice',
        'rice ball', 'kebab', 'sandwich', 'risotto', 'tart', 'cake', 'bread', 'muffin', 'salad', 'omelet', 'roll', 'sub',
        'sautee', 'saute', 'kabob', 'pudding', 'crepe', 'pizza', 'dumpling', 'meuniere', 'pasta', 'spaghetti', 'stewpot',
        'mithkabob', 'popoto', 'carbonara', 'au lait', 'tea', 'cocktail', 'drink', 'cookie', 'biscuit', 'donut', 'doughnut',
        'candy', 'jelly', 'egg', 'bagel', 'porridge', 'curry', 'sole', 'herring', 'trout', 'bass', 'carp', 'eel', 'crab',
        'rarab', 'tortilla', 'shortbread', 'apple', 'orange', 'pamama', 'grape', 'yogurt' }
    local function LooksLikeFood(name)
        local n = ' ' .. (name or ''):lower() .. ' '
        for _, w in ipairs(FOOD_WORDS) do if (n:find('%f[%a]' .. w .. '%f[%A]')) then return true end end -- whole words only
        return false
    end
    local function MainJob()
        local ok, j = pcall(function() return AshitaCore:GetMemoryManager():GetPlayer():GetMainJob() end)
        return (ok and tonumber(j) and j > 0) and j or nil
    end

    -- Every row definition: built-ins, then custom items (counted by name). Food rows (built-in or
    -- your own marked as food) come last, like on the panel.
    -- d.item = the item's own name; d.label = what is shown (your own name for it, if you gave it one).
    local function Named(d)
        local own = S.items[d.key] and S.items[d.key].label
        if (type(own) ~= 'string' or own:match('^%s*$')) then return d end
        local o = {}
        for k, v in pairs(d) do o[k] = v end
        o.label, o.item, o.renamed = own, d.item or d.name or d.label, true
        o.was = d.label
        return o
    end
    -- A built-in row's Food tick can be changed too (items[key].food; nil = as it comes).
    local function WithFood(d)
        local f = S.items[d.key] and S.items[d.key].food
        if (f == nil or f == (d.food == true)) then return d end
        local o = {}
        for k, v in pairs(d) do o[k] = v end
        o.food = f
        return o
    end
    -- What a row's count is shown out of ("0/1"): your own number (items[key].outOf), else 1 for items
    -- you can only carry one of (the instant scrolls and anything the game marks Rare). 0 = just the
    -- count. Rows that count charges use the charges their items hold unless you set a number.
    local ONE_ONLY = { ['wandering tale'] = true }
    local function OutOf(def, c)
        local n = tonumber(c.outOf)
        if (n ~= nil) then return n end
        if (def.kind == 'charged' or def.kind == 'ring') then return 0 end
        if (def.suffix ~= nil or ONE_ONLY[def.name or '']) then return 1 end
        local it = (def.name ~= nil and info.C ~= nil) and info.C.ItemByName(def.name) or nil
        local ok, rare = pcall(function() return it ~= nil and bit.band(it.Flags, 0x8000) ~= 0 end)
        return (ok and rare) and 1 or 0
    end
    local function Defs()
        Load()
        local out, food = {}, {}
        for _, d in ipairs(BUILTIN) do
            if (not S.removed[d.key]) then
                d = WithFood(Named(d))
                if (d.food) then food[#food + 1] = d else out[#out + 1] = d end
            end
        end
        for _, c in ipairs(S.custom) do
            if (c.food == nil) then
                -- Added before food could be marked: guess from the name, and show it only on the
                -- job you're on now (like the other food), which the row's job picks can change.
                c.food = LooksLikeFood(c.name)
                local it = S.items[c.key]
                local mj = MainJob()
                if (c.food and mj ~= nil and (it == nil or next(it.jobs or {}) == nil)) then
                    S.items[c.key] = it or {}
                    S.items[c.key].jobs = { [mj] = true }
                    S.items[c.key].pickJobs = true
                end
                Save()
            end
            if (not c.checked) then
                -- Once per item: rows are counted by the short in-game name, so one typed with its full
                -- name ("Tales of the Wandering Heroes" is "Wandering Tale") is pointed at the right item.
                local real, sure = FindItem(c.name)
                if (sure) then
                    c.checked = true
                    c.unknown = (real == nil) or nil
                    if (real ~= nil) then c.name, c.itemName = real:lower(), real end
                    Save()
                end
            end
            local d = Named({ key = c.key, label = c.label, kind = 'name', name = c.name, item = c.itemName or c.name, scheme = 'stock',
                custom = true, food = c.food == true, unknown = c.unknown })
            if (d.food) then food[#food + 1] = d else out[#out + 1] = d end
        end
        for _, d in ipairs(food) do out[#out + 1] = d end
        return out
    end

    -- The settings of one row (defaults filled in, saved values on top).
    local function Get(def)
        Load()
        local c = S.items[def.key]
        if (c == nil) then
            c = Default(def)
            S.items[def.key] = c
        end
        local d = Default(def)
        for k, v in pairs(d) do if (c[k] == nil) then c[k] = v end end
        return c
    end

    -- Does this row show for the current jobs? No main job ticked = every job. With the sub job
    -- option on, it also shows when your sub job is one ticked under "sub jobs that can use it".
    local function ForJobs(c, mainId, subId)
        if (next(c.jobs or {}) == nil) then return true end
        if (c.jobs[mainId]) then return true end
        if (S.includeSub and subId ~= nil and subId > 0 and (c.subJobs or {})[subId]) then return true end
        return false
    end

    local function Color(c, n)
        if (n < (tonumber(c.t1) or 0)) then return c.c1 end
        if (n < (tonumber(c.t2) or 0)) then return c.c2 end
        return c.c3
    end

    local function Scale(c)
        local s = tonumber(c and c.size) or 0
        if (s <= 0) then s = (info.C ~= nil) and info.C.TextScale('itemswin') or 1 end
        return s
    end

    -- Item names (lowercase) counted by name, for RefreshTally.
    local function Names()
        local out = {}
        for _, d in ipairs(Defs()) do if (d.kind == 'name') then out[#out + 1] = d.name end end
        return out
    end

    local function Grid(set, tag)
        local ids = SortedKeys(JobNames)
        table.sort(ids, function(x, y) return JobNames[x] < JobNames[y] end)
        for i, id in ipairs(ids) do
            if ((i - 1) % 8 ~= 0) then imgui.SameLine(info.Px(((i - 1) % 8) * 62 + 8)) end
            local v = { set[id] == true }
            if (imgui.Checkbox(JobNames[id] .. '##' .. tag .. id, v)) then
                set[id] = v[1] or nil
                Save()
            end
        end
    end
    local function JobGrid(c, key)
        imgui.Text('Main jobs')
        imgui.SameLine()
        local all = { next(c.jobs) == nil and not c.pickJobs }
        if (imgui.Checkbox('All jobs##ja' .. key, all)) then
            if (all[1]) then c.jobs, c.pickJobs = {}, nil else c.pickJobs = true end
            Save()
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Untick to pick jobs. With none picked the row shows on every job.') end
        if (not all[1]) then Grid(c.jobs, 'j' .. key) end
        if (next(c.jobs) ~= nil) then
            c.subJobs = c.subJobs or {}
            imgui.Text('Sub jobs that can use it')
            if (imgui.IsItemHovered()) then imgui.SetTooltip('Used when "Also show rows for my sub job" is on, e.g. Shihei for /NIN (Utsusemi).') end
            Grid(c.subJobs, 's' .. key)
        end
    end

    -- Your own name for an item (the panel, the reminder popup, chat and the timer show it).
    local function DrawName(def, tag)
        local c = Get(def)
        local nm = { c.label or '' }
        imgui.SetNextItemWidth(info.Px(200))
        if (imgui.InputText('Name to show##nm' .. tag .. def.key, nm, 48)) then
            local n = (nm[1] or ''):gsub('#', '') -- # has a meaning in ImGui labels
            c.label = (not n:match('^%s*$')) and n or nil
            Save()
        end
        local item = def.item or def.name or def.label
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Your own name for it. Leave it empty to show "' .. (def.was or def.label) .. '".') end
        if (def.unknown) then
            imgui.TextColored({ 1.0, 0.6, 0.3, 1 }, 'No game item is called "' .. item .. '", so this always counts 0.')
        else
            imgui.TextDisabled('Item: ' .. item)
        end
    end

    local function DrawItem(def)
        local c = Get(def)
        local title = def.label .. (c.on and '' or '  (off)') .. '###hdr' .. def.key
        if (not imgui.CollapsingHeader(title)) then return end
        imgui.Indent(10)
        DrawName(def, 'p')
        local v = { c.on == true }
        if (imgui.Checkbox('Show this row##on' .. def.key, v)) then c.on = v[1]; Save() end
        imgui.SameLine()
        v = { c.hideNone == true }
        if (imgui.Checkbox('Hide when I have none##hn' .. def.key, v)) then c.hideNone = v[1]; Save() end
        -- The same options for every row, built-in or added by you (user's ask).
        v = { def.food == true }
        if (imgui.Checkbox('Food (listed at the bottom with the other food)##fd' .. def.key, v)) then
            if (def.custom) then
                for _, x in ipairs(S.custom) do if (x.key == def.key) then x.food = v[1] end end
            else
                c.food = v[1]
            end
            Save()
        end
        JobGrid(c, def.key)

        local charges = (def.kind == 'charged' or def.kind == 'ring')
        local oo = { OutOf(def, c) }
        imgui.SetNextItemWidth(info.Px(110))
        if (imgui.InputInt((charges and 'Show out of (0 = the charges they hold)##oo' or 'Show out of (0 = just the count)##oo') .. def.key, oo)) then
            c.outOf = math.max(0, oo[1])
            Save()
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('With 1 here the row reads "' .. def.label .. ': 0/1".') end
        imgui.PushItemWidth(info.Px(110))
        local t1, t2 = { tonumber(c.t1) or 0 }, { tonumber(c.t2) or 0 }
        if (imgui.InputInt('Low color below##t1' .. def.key, t1)) then c.t1 = math.max(0, t1[1]); Save() end
        imgui.SameLine()
        if (imgui.InputInt('Middle color below##t2' .. def.key, t2)) then c.t2 = math.max(0, t2[1]); Save() end
        imgui.PopItemWidth()
        imgui.TextDisabled('Count below the first number = low color, below the second = middle, else high.')
        local flags = ImGuiColorEditFlags_NoInputs or 32
        if (imgui.ColorEdit4('Low##c1' .. def.key, c.c1, flags)) then Save() end
        imgui.SameLine()
        if (imgui.ColorEdit4('Middle##c2' .. def.key, c.c2, flags)) then Save() end
        imgui.SameLine()
        if (imgui.ColorEdit4('High##c3' .. def.key, c.c3, flags)) then Save() end
        imgui.PushItemWidth(info.Px(160))
        local sz = { tonumber(c.size) or 0 }
        if (imgui.SliderFloat('Text size (0 = the Items window\'s size)##sz' .. def.key, sz, 0, 2.5, '%.2f')) then c.size = sz[1]; Save() end
        imgui.PopItemWidth()
        if (imgui.Button('Remove this item##rm' .. def.key)) then
            if (def.custom) then
                for i, cu in ipairs(S.custom) do
                    if (cu.key == def.key) then table.remove(S.custom, i) break end
                end
                S.items[def.key] = nil
            else
                S.removed[def.key] = true -- built-in: listed under "Removed items" to restore
            end
            Save()
        end
        imgui.SameLine()
        if (imgui.Button('Reset this row##rs' .. def.key)) then S.items[def.key] = Default(def); Save() end
        imgui.Unindent(10)
        imgui.Spacing()
    end

    -- The Item options controls, drawn on Reminders > Items (Items window panel).
    local function DrawBody()
        Load()
            local ok, err = pcall(function()
                local v = { S.includeSub == true }
                if (imgui.Checkbox('Also show rows my sub job can use', v)) then S.includeSub = v[1]; Save() end
                if (imgui.IsItemHovered()) then imgui.SetTooltip('Most items only matter for your main job. Each row lists the sub jobs that make it usable (Shihei and Shinobi-Tabi: NIN).') end
                imgui.TextDisabled('Click a row to open its settings. The window\'s text size is on Settings > Show / Hide bar.')
                imgui.Separator()
                for _, d in ipairs(Defs()) do DrawItem(d) end
                imgui.Separator()
                imgui.Text('Add an item (its in-game name or its full name)')
                imgui.PushItemWidth(info.Px(220))
                imgui.InputText('##newitem', W.newName, 64)
                imgui.PopItemWidth()
                imgui.SameLine()
                local function Add(n)
                    n = n:gsub('^%s+', ''):gsub('%s+$', ''):gsub('#', '')
                    W.suggest = nil
                    if (n == '') then
                        W.newMsg = 'Type an item name first.'
                    else
                        local real, sure = FindItem(n)
                        if (real == nil and sure) then
                            W.suggest = Suggest(n)
                            W.newMsg = 'No game item is called "' .. n .. '".' .. (#W.suggest > 0 and ' Did you mean:' or '')
                            return
                        end
                        local name = (real or n):lower()
                        local key = 'custom_' .. n:lower():gsub('[^%w]', '')
                        local exists = false
                        for _, d in ipairs(Defs()) do
                            if (d.key == key or (d.item or d.name or d.label):lower() == name) then exists = true end
                        end
                        if (exists) then
                            W.newMsg = n .. ' is already in the list.'
                        else
                            local food = LooksLikeFood(name)
                            S.custom[#S.custom + 1] = { key = key, label = n, name = name, itemName = real, checked = (real ~= nil) or nil, food = food }
                            local mj = MainJob()
                            if (food and mj ~= nil) then
                                -- Food shows only on the job you're on now, like the built-in food.
                                S.items[key] = { jobs = { [mj] = true }, pickJobs = true }
                            end
                            W.newName[1] = ''
                            W.newMsg = 'Added ' .. n .. (food and (' as food for ' .. (JobNames[mj] or 'this job') .. ' (change it in its row).') or '.')
                            Save()
                        end
                    end
                end
                if (imgui.Button('Add item')) then Add(W.newName[1] or '') end
                if (W.newMsg) then imgui.TextDisabled(W.newMsg) end
                for i, n in ipairs(W.suggest or {}) do
                    if (i % 3 ~= 1) then imgui.SameLine() end
                    if (imgui.SmallButton(n .. '##sug' .. i)) then Add(n) end
                end
                local gone = {}
                for _, d in ipairs(BUILTIN) do if (S.removed[d.key]) then gone[#gone + 1] = d end end
                if (#gone > 0) then
                    imgui.Spacing()
                    imgui.Text('Removed items')
                    for _, d in ipairs(gone) do
                        if (imgui.SmallButton('Restore##rst' .. d.key)) then S.removed[d.key] = nil; Save() end
                        imgui.SameLine()
                        imgui.Text(d.label)
                    end
                end
                imgui.Spacing()
                if (imgui.Button('Reset everything to defaults')) then
                    S.items, S.custom, S.includeSub, S.removed = {}, {}, nil, {}
                    Save()
                end
            end)
            if (not ok) then imgui.TextWrapped('Error: ' .. tostring(err)) end
    end

    -- /info item options and the old button: open the Character Info window on Reminders > Items.
    local function Toggle()
        info.windowHidden = false
        -- Hidden on Arrange tabs (and in no combined tab): show it again, or there would be nothing to open.
        if (not info.settings.Tab('Reminders')) then info.settings.Set('hiddenTabs', 'Reminders', true) end
        info.selectTab, info.selectReminders = 'Reminders', 'Items'
    end

    return { Defs = Defs, Get = Get, ForJobs = ForJobs, Color = Color, Scale = Scale, Names = Names, OutOf = OutOf,
        DrawBody = DrawBody, DrawName = DrawName, Settings = Load, Toggle = Toggle }
end)()
-- ===== end Item options =====

-- Drawn on ImGui's background draw list, which renders behind every ImGui window, so other
-- addons' windows and icons (e.g. XIUI buff icons) always appear on top of it. It is not
-- draggable: move it with /info gil pos <x> <y>.
local tallyPos = { x = 20, y = 200 }
local tallyFile = infoDir .. '\\tally_settings.lua'
local tallyDrag = nil       -- { dx, dy } while being dragged: mouse offset from the panel's corner
local tallyPrevDown = false -- was the left mouse button down last frame (to catch the click itself)

local function SaveTallyPos()
    ashita.fs.create_dir(infoDir)
    local f = io.open(tallyFile, 'w')
    if (not f) then return end
    f:write('return ' .. Serialize(tallyPos))
    f:close()
end

local function LoadTallyPos()
    local saved = ReadInfo(tallyFile)
    if (type(saved) == 'table' and tonumber(saved.x) and tonumber(saved.y)) then
        tallyPos.x, tallyPos.y = saved.x, saved.y
    end
    if (type(saved) == 'table') then
        -- gx / gy: the Gil window, ix / iy: the Items window, bx / by: the Show / Hide bar.
        -- Older saves had one panel at x / y (and a collapsed Gil spot at cx / cy).
        -- kx / ky / kb: the Cooldowns window.
        for _, k in ipairs({ 'gx', 'gy', 'gb', 'ix', 'iy', 'ib', 'bx', 'by', 'kx', 'ky', 'kb' }) do
            if (tonumber(saved[k])) then tallyPos[k] = saved[k] end
        end
        tallyPos.gilHidden = (saved.gilHidden == true)
        tallyPos.itemsHidden = (saved.itemsHidden == true)
        tallyPos.coolHidden = (saved.coolHidden == true)
        if (tallyPos.gx == nil and tonumber(saved.cx) and tonumber(saved.cy)) then tallyPos.gx, tallyPos.gy = saved.cx, saved.cy end
    end
    if (tallyPos.gx == nil) then tallyPos.gx, tallyPos.gy = tallyPos.x, tallyPos.y end
    if (tallyPos.ix == nil) then tallyPos.ix, tallyPos.iy = tallyPos.x, tallyPos.y + 52 end
end

local function MousePos()
    local ok, a, b = pcall(imgui.GetMousePos)
    if (not ok) then return nil end
    if (type(a) == 'table') then return a.x or a[1], a.y or a[2] end
    return a, b
end

local function ShiftHeld()
    local ok, v = pcall(function() return imgui.GetIO().KeyShift end)
    return ok and v == true
end

local function DrawTallyWindow()
    if (not tallyVisible[1] or not IsLoggedIn()) then return end
    if (tallyPos.gilHidden and tallyPos.itemsHidden and tallyPos.coolHidden) then info.tallyClickRects = {}; return end
    if (tallyPos.gx == nil) then tallyPos.gx, tallyPos.gy = tallyPos.x, tallyPos.y end
    if (tallyPos.ix == nil) then tallyPos.ix, tallyPos.iy = tallyPos.x, tallyPos.y + 52 end
    RefreshTally()

    local name = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)

    -- Every saved character's gil, with this character's live value in place of its saved one.
    local totalGil = 0
    for n, c in pairs(infoData) do
        if (n ~= name) then totalGil = totalGil + (c.gil or 0) end
    end
    totalGil = totalGil + (tally.gil or ((infoData[name] and infoData[name].gil) or 0))

    local WHITE, GREEN = { 1, 1, 1, 1 }, { 0.4, 1.0, 0.4, 1 }
    local RED, ORANGE = { 1.0, 0.3, 0.3, 1 }, { 1.0, 0.65, 0.1, 1 }

    -- Gil: green at 20,000 or more, red below it (each row on its own).
    local function GilColor(v) return (v ~= nil and v < 20000) and RED or GREEN end

    -- Each of the three windows has its own text size (Settings > Show / Hide bar).
    local panelScale = (info.C ~= nil) and info.C.TextScale('gilwin') or 1
    local coolScale = (info.C ~= nil) and info.C.TextScale('coolwin') or 1
    local lines = {
        { 'Gil: ' .. (tally.gil and FormatNumber(tally.gil) or '?'), GilColor(tally.gil), nil, 0, nil, panelScale },
        { 'Total gil: ' .. FormatNumber(totalGil), GilColor(totalGil), nil, 0, nil, panelScale },
    }

    -- Recast countdowns go in their own Cooldowns window (user's ask), only while counting down,
    -- whether or not the item has a row in the Items window. With several copies the row shows the
    -- one that comes back first, and disappears once any copy is usable.
    local function FormatWait(sec)
        return string.format('%d:%02d:%02d', math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60)
    end
    local function AddRecast(label, coolAt, readyCount, scale)
        if (coolAt == nil) then return end
        local left = coolAt - os.time()
        if (left > 0) then
            local extra = ((readyCount or 0) > 0) and ('  (' .. readyCount .. ' ready)') or ''
            lines[#lines + 1] = { label .. ': ' .. FormatWait(left) .. extra, ORANGE, label, 1, nil, scale, nil, true }
        end
    end

    -- Item rows, as set in Item options (/info item options): which rows, for which jobs
    -- (main job, plus the sub job if that option is on), color steps, colors and text size.
    local mainId, subId = 0, 0
    pcall(function()
        local pl = AshitaCore:GetMemoryManager():GetPlayer()
        mainId = pl:GetMainJob() or 0
        if (info.HasSubJob(pl)) then subId = pl:GetSubJob() or 0 end
    end)
    local cfg = info.tallycfg
    local ringByKey = {}
    for _, r in ipairs(RINGS) do ringByKey[r.key] = r end
    for _, def in ipairs(cfg.Defs()) do
        local c = cfg.Get(def)
        if (c.on and cfg.ForJobs(c, mainId, subId)) then
            local scale = cfg.Scale(c)
            local text, n, col, have = nil, 0, nil, true
            local outOf = cfg.OutOf(def, c) -- 0 = just the count
            if (def.kind == 'id') then
                n = tally[def.key] or 0
                have = n > 0
                text = def.label .. ': ' .. n .. (outOf > 0 and ('/' .. outOf) or '')
            elseif (def.kind == 'charged') then
                local ci, ch = CHARGE_ITEMS[def.key], tally.charged[def.key]
                if (ch == nil or ch.count == 0) then
                    have, text = false, def.label .. ': 0/' .. outOf
                elseif (ch.bad) then
                    text, col = def.label .. ': ? (try /info charges)', WHITE
                else
                    n = ch.left
                    text = def.label .. ': ' .. ch.left .. '/' .. (outOf > 0 and outOf or (ch.count * ci.max))
                end
            elseif (def.kind == 'ring') then
                local r, rr = ringByKey[def.key], (tally.rings or {})[def.key]
                if (rr == nil or rr.count == 0) then
                    have, text = false, def.label .. ': none'
                elseif (rr.charges == nil or rr.charges > r.max) then
                    text, col = def.label .. ': ? (try /info chariot)', WHITE
                else
                    n = rr.charges
                    text = def.label .. ': ' .. rr.charges .. '/' .. (outOf > 0 and outOf or r.max)
                end
            else
                n = (tally.foodCount or {})[def.name] or 0
                have = n > 0
                text = def.label .. ': ' .. n .. (outOf > 0 and ('/' .. outOf) or '')
            end
            if (not (c.hideNone and not have)) then
                lines[#lines + 1] = { text, col or cfg.Color(c, n), nil, 0, def.food and 4 or nil, scale, def.key }
            end
        end
    end
    for _, r in ipairs(RINGS) do
        local rr = (tally.rings or {})[r.key]
        if (rr ~= nil) then AddRecast(r.label, rr.coolAt, rr.readyCount, coolScale) end
    end
    for key, ci in pairs(CHARGE_ITEMS) do
        local ch = tally.charged[key]
        if (ch ~= nil) then AddRecast(ci.label, ch.coolAt, ch.readyCount, coolScale) end
    end

    -- Extra rows from modules (gil session tracking); they set their own rank in [5].
    if (info.tallyRows ~= nil) then pcall(info.tallyRows, lines, panelScale) end

    -- Gil is always first and Total gil second; every other row follows A-Z by label (the text
    -- starts with the label, so sorting the text works).
    local function Rank(l)
        if (l[5] ~= nil) then return l[5] end
        local text = l[1]
        if (text:find('^Gil:')) then return 1 end
        if (text:find('^Total gil:')) then return 2 end
        return 3
    end
    -- A recast row carries its item's label in [3] and 1 in [4], so it sorts right under that item.
    local function Base(l) return (l[3] or l[1]:match('^(.-):') or l[1]):lower() end
    table.sort(lines, function(a, b)
        local ra, rb = Rank(a), Rank(b)
        if (ra ~= rb) then return ra < rb end
        local ba, bb = Base(a), Base(b)
        if (ba ~= bb) then return ba < bb end
        return (a[4] or 0) < (b[4] or 0)
    end)

    -- Gil rows (Gil, Total gil, gil session) go in the Gil window, the rest in the Items window.
    -- Recast rows (l[8]) go in the Cooldowns window.
    local gilLines, itemLines, coolLines = {}, {}, {}
    for _, l in ipairs(lines) do
        if (l[8]) then coolLines[#coolLines + 1] = l
        elseif (Rank(l) < 3) then gilLines[#gilLines + 1] = l else itemLines[#itemLines + 1] = l end
    end

    -- Each row can have its own text size (l[6], 1 = normal), set in Item options.
    local baseLineH = imgui.GetTextLineHeightWithSpacing()
    local function LW(l) return TextWidth(l[1]) * (l[6] or 1) end
    local function LH(l) return baseLineH * (l[6] or 1) end
    local mx, my = MousePos()
    local down = imgui.IsMouseDown(0)
    local pressed = down and not tallyPrevDown
    tallyPrevDown = down

    -- Panel colors follow the theme picked on the Status tab.
    local bg = { 0.22, 0.22, 0.22, 0.85 }
    local thBg, thBtn, thBtnH = info.theme.Color('ImGuiCol_WindowBg'), info.theme.Color('ImGuiCol_Button'), info.theme.Color('ImGuiCol_ButtonHovered')
    if (thBg ~= nil) then bg = { thBg[1], thBg[2], thBg[3], 0.88 } end
    local btnCol = thBtn and { thBtn[1], thBtn[2], thBtn[3], 0.85 } or { 0.25, 0.3, 0.45, 0.8 }
    local btnColH = thBtnH and { thBtnH[1], thBtnH[2], thBtnH[3], 0.95 } or { 0.35, 0.45, 0.65, 0.9 }
    local thBorder = info.theme.Color('ImGuiCol_Border')
    local dl = imgui.GetBackgroundDrawList()

    -- One panel: background, rows, and Shift + drag to move it. Returns its spot and size.
    local function Panel(which, rows, posX, posY, extraW)
        if (#rows == 0) then return nil end
        -- These panels are drawn straight on the screen, not as windows: "Always on top" draws them
        -- over every window, otherwise they sit under the windows (Settings > General > Windows).
        local lk = (which == 'gil') and 'gilwin' or ((which == 'cool') and 'coolwin' or 'itemswin')
        dl = (info.C and info.C.LayerOf and info.C.LayerOf(lk) == 'top' and imgui.GetForegroundDrawList ~= nil)
            and imgui.GetForegroundDrawList() or imgui.GetBackgroundDrawList()
        local w, h = 0, 0
        for _, l in ipairs(rows) do w = math.max(w, LW(l)); h = h + LH(l) end
        w = w + (extraW or 0)
        -- The bottom edge stays put (gb / ib / kb): rows coming and going grow or shrink it upward.
        -- Set to grow down (Settings > General > Windows), the top edge (gy / iy / ky) stays put instead.
        local posB = (which == 'gil') and 'gb' or ((which == 'cool') and 'kb' or 'ib')
        if (tallyPos[posB] == nil) then tallyPos[posB] = tallyPos[posY] + h; SaveTallyPos() end
        if (info.C and info.C.GrowsDown and info.C.GrowsDown(lk)) then tallyPos[posB] = tallyPos[posY] + h end
        local x, y = tallyPos[posX], tallyPos[posB] - h
        tallyPos[posY] = y
        if (tallyDrag ~= nil and tallyDrag.which == which) then
            if (down and mx ~= nil) then
                tallyPos[posX], tallyPos[posY] = mx - tallyDrag.dx, my - tallyDrag.dy
                -- Snap the panel (its drawn box: 6 px left and right, 4 above, 2 below) to
                -- nearby windows of any of my addons and to the screen edges.
                local sx, sy = info.snap.Snap('infomanager:' .. which, tallyPos[posX] - 6, tallyPos[posY] - 4, w + 12, h + 6)
                tallyPos[posX], tallyPos[posY] = sx + 6, sy + 4
                tallyPos[posB] = tallyPos[posY] + h
                x, y = tallyPos[posX], tallyPos[posY]
            else
                tallyDrag = nil
                SaveTallyPos()
            end
        elseif (tallyDrag == nil and pressed and mx ~= nil and ShiftHeld()
            and mx >= x - 6 and mx <= x + w + 6 and my >= y - 4 and my <= y + h + 2) then
            tallyDrag = { which = which, dx = mx - x, dy = my - y }
        end
        info.snap.Publish('infomanager:' .. which, x - 6, y - 4, w + 12, h + 6)
        dl:AddRectFilled({ x - 6, y - 4 }, { x + w + 6, y + h + 2 }, imgui.GetColorU32(bg), 4)
        if (thBorder ~= nil) then
            dl:AddRect({ x - 6, y - 4 }, { x + w + 6, y + h + 2 }, imgui.GetColorU32({ thBorder[1], thBorder[2], thBorder[3], 0.6 }), 4)
        end
        local ty, rowY = y, {}
        for i, l in ipairs(rows) do
            rowY[i] = ty
            local col = imgui.GetColorU32(l[2])
            local sc = l[6] or 1
            -- Bigger or smaller text uses the font-and-size form of AddText; if this imgui build
            -- doesn't have it, the row is drawn at the normal size.
            if (sc == 1 or not pcall(function() dl:AddText(imgui.GetFont(), imgui.GetFontSize() * sc, { x, ty }, col, l[1]) end)) then
                dl:AddText({ x, ty }, col, l[1])
            end
            ty = ty + LH(l)
        end
        return x, y, w, h, rowY
    end

    if (not tallyPos.gilHidden) then Panel('gil', gilLines, 'gx', 'gy') end
    if (not tallyPos.coolHidden) then
        -- First time: just right of the Items window.
        if (tallyPos.kx == nil) then tallyPos.kx, tallyPos.ky = (tallyPos.ix or 20) + 200, tallyPos.iy or 252 end
        Panel('cool', coolLines, 'kx', 'ky')
    end
    info.tallyClickRects = {}
    if (not tallyPos.itemsHidden) then
        -- Room on the right for the reminder toggles (im_items.lua).
        local iconW = (info.tallyIconW ~= nil) and (tonumber(info.tallyIconW()) or 0) or 0
        local x, y, w, h, rowY = Panel('items', itemLines, 'ix', 'iy', iconW)
        -- Modules draw next to the panel (reminder toggles).
        if (x ~= nil and info.tallyAfter ~= nil) then
            local okA, errA = pcall(info.tallyAfter, { dl = dl, x = x, y = y, w = w, h = h, iconW = iconW,
                lines = itemLines, rowY = rowY, LH = LH, collapsed = false, mx = mx, my = my, bg = bg,
                btnCol = btnCol, btnColH = btnColH, clicks = info.tallyClickRects })
            if (not okA) then info.modErrors['items window'] = tostring(errA) end
        end
    end
end

-- The Show / Hide bar: one small window with a button for the Character Info window (Main) and each of the Gil, Bags, Items and Timers windows.
-- Each window shows or hides on its own. Drag the bar by its edge (or Shift + drag) to move it.
-- Its clicks are handled by the mouse event below, so they don't also click in the game.
info.barRects = {}
-- True while the mouse is over the current window (or one of its child windows).
function info.HoveredHere()
    local ok, v = pcall(imgui.IsWindowHovered, 1 + 32) -- ChildWindows + AllowWhenBlockedByActiveItem
    return ok and v == true
end
function info.WindowBarStates()
    local bags = info.bags
    local list = {
        { key = 'main', label = 'Main', shown = infoVisible[1] and not info.windowHidden },
        { key = 'metrics', label = 'Metrics', shown = info.metrics ~= nil and info.metrics.MiniShown ~= nil and info.metrics.MiniShown() or false },
        { key = 'gil', label = 'Gil', shown = info.settings.On('tally') and not tallyPos.gilHidden },
        { key = 'bags', label = 'Bags', shown = bags ~= nil and bags.IsShown() or false, missing = bags == nil },
        { key = 'items', label = 'Items', shown = info.settings.On('tally') and not tallyPos.itemsHidden },
        { key = 'cooldowns', label = 'Cooldowns', shown = info.settings.On('tally') and not tallyPos.coolHidden },
        { key = 'timers', label = 'Timers', shown = info.timersWin ~= nil and info.timersWin.IsShown() or false, missing = info.timersWin == nil },
        { key = 'synth', label = 'Synthesis', shown = info.synthWin ~= nil and info.synthWin.IsShown() or false, missing = info.synthWin == nil },
        { key = 'synfind', label = 'Recipe finder', shown = info.synthFind ~= nil and info.synthFind.IsShown() or false, missing = info.synthFind == nil, extra = true },
        { key = 'clock', label = 'Clock', shown = info.clockWin ~= nil and info.clockWin.IsShown() or false, missing = info.clockWin == nil, extra = true },
    }
    -- Buttons the user added (Settings > Show / Hide bar): a label and a command, e.g. another addon's toggle.
    local ws = info.windowSettings
    -- Built-in buttons can be renamed there too (ws.barLabels); name keeps the original.
    local names = (ws ~= nil and type(ws.barLabels) == 'table') and ws.barLabels or {}
    for _, b in ipairs(list) do b.name = b.label; b.label = names[b.key] or b.label end
    if (ws ~= nil and type(ws.barCustom) == 'table') then
        for i, c in ipairs(ws.barCustom) do
            if (type(c) == 'table' and (c.label or '') ~= '' and (c.cmd or '') ~= '') then
                -- true / false = its window is up / closed, nil = unknown. (Not "and ... or nil": that turns false into nil.)
                local live
                if (info.BarCustomShown ~= nil) then live = info.BarCustomShown(c) end
                list[#list + 1] = { key = 'c:' .. i, label = c.label, cmd = c.cmd, shown = (live == nil) and (c.shown == true) or live, live = live ~= nil }
            end
        end
    end
    -- Buttons that open a tab of the Character Info window (ws.barTabs = tab names, 'group:<name>' or 'Settings').
    -- missing = that tab is hidden or gone (Arrange tabs), so its button stays off the bar meanwhile.
    if (ws ~= nil and type(ws.barTabs) == 'table' and #ws.barTabs > 0) then
        local ready = info.OpenableTabs()
        for _, n in ipairs(ws.barTabs) do
            if (type(n) == 'string') then
                local key, name = 't:' .. n, (n:sub(1, 6) == 'group:') and n:sub(7) or info.TabLabel(n)
                list[#list + 1] = { key = key, name = name, label = names[key] or name, tab = n,
                    shown = info.TabShowing(n), missing = not ready[n] }
            end
        end
    end
    return list
end
-- Every tab that can be opened now: a list of names in tab order, also usable as a set (t[name] = true).
function info.OpenableTabs()
    local out = {}
    for _, n in ipairs(info.settings.Order()) do
        local ok
        if (n:sub(1, 6) == 'group:') then
            local g = info.TabGroupByKey(n)
            ok = g ~= nil and #g.tabs > 0 and info.settings.Shown(n)
        else
            ok = info.settings.Tab(n)
        end
        if (ok) then out[#out + 1] = n; out[n] = true end
    end
    out[#out + 1] = 'Settings'; out['Settings'] = true
    return out
end
-- Is the Character Info window up with this tab open (on its own, or as the open part of a combined tab)?
function info.TabShowing(n)
    if (not infoVisible[1] or info.windowHidden) then return false end
    if (info.mainTab == n) then return true end
    local g = (type(info.mainTab) == 'string' and info.mainTab:sub(1, 6) == 'group:') and info.TabGroupByKey(info.mainTab) or nil
    -- A tab that is also on its own opens there, not inside the combined tab.
    if (g == nil or info.settings.Shown(n)) then return false end
    for _, t in ipairs(g.tabs) do
        if (t == n) then return g.style == 'sections' or info.subTab == n end
    end
    return false
end
-- Opens the Character Info window on a tab; when that tab is already open, hides the window.
function info.ToggleTab(n)
    local now = os.clock()
    if (now - (info.tabToggledAt or -9) < 0.4) then return end -- a double-click counts once
    info.tabToggledAt = now
    if (info.TabShowing(n)) then info.windowHidden = true; return end
    if (not info.OpenableTabs()[n]) then return end
    info.selectTab, info.selectItemsTab, info.selectSettings = nil, false, nil
    if (n == 'Settings') then info.selectSettings = true
    elseif (n == 'Items') then info.selectItemsTab = true
    else info.selectTab = n end
    if (infoVisible[1] and not info.windowHidden) then info.ctx.showWindow() -- already up: just bring it forward
    else info.ToggleWindow('main') end -- the same as /info, so its data is refreshed too
end
function info.ToggleWindow(key)
    if (type(key) == 'string' and key:sub(1, 2) == 't:') then info.ToggleTab(key:sub(3)); return end
    if (type(key) == 'string' and key:sub(1, 2) == 'c:') then
        local ws = info.windowSettings or {}
        local c = type(ws.barCustom) == 'table' and ws.barCustom[tonumber(key:sub(3))] or nil
        if (c ~= nil and (c.cmd or '') ~= '') then
            -- Only used for addons that don't report their windows (see info.BarCustomShown).
            c.shown = (not c.shown) or nil
            info.SaveWindowSettings()
            local cmd = c.cmd
            if (cmd:sub(1, 1) ~= '/') then cmd = '/' .. cmd end
            if (info.C ~= nil and info.C.Queue ~= nil) then info.C.Queue(cmd) else AshitaCore:GetChatManager():QueueCommand(1, cmd) end
        end
        return
    end
    if (key == 'metrics') then
        -- Metrics' own small window, like the separate Metrics addon had.
        if (info.metrics ~= nil and info.metrics.MiniToggle ~= nil) then info.metrics.MiniToggle() end
        return
    end
    if (key == 'clock') then
        if (info.clockWin ~= nil) then info.clockWin.Toggle() end
        return
    end
    if (key == 'main') then
        -- Same as typing /info: shows (and refreshes) the Character Info window, or hides it.
        if (info.C ~= nil and info.C.Queue ~= nil) then info.C.Queue('/info')
        else AshitaCore:GetChatManager():QueueCommand(1, '/info') end
        return
    end
    if (key == 'bags') then
        if (info.bags ~= nil) then info.bags.Toggle() end
        return
    end
    if (key == 'timers') then
        if (info.timersWin ~= nil) then info.timersWin.Toggle() end
        return
    end
    if (key == 'synth') then
        if (info.synthWin ~= nil) then info.synthWin.Toggle() end
        return
    end
    if (key == 'synfind') then
        if (info.synthFind ~= nil) then info.synthFind.Toggle() end
        return
    end
    local f = (key == 'gil') and 'gilHidden' or ((key == 'cooldowns') and 'coolHidden' or 'itemsHidden')
    if (not info.settings.On('tally')) then
        -- Panels were turned off in Settings: turn them on with only this one showing.
        info.settings.Set('off', 'tally', true)
        tallyPos.gilHidden, tallyPos.itemsHidden, tallyPos.coolHidden = true, true, true
        tallyPos[f] = false
    else
        tallyPos[f] = not tallyPos[f]
    end
    SaveTallyPos()
end
local barFirst = true
-- Per-character positions: Character Info window, bottom bar, Gil / Items windows and Show / Hide bar.
info.RegisterPos('main', function()
    local ws = info.windowSettings or {}
    return { ws.winX, ws.winY }
end, function(t)
    if (not tonumber(t[1]) or not tonumber(t[2])) then return end
    info.windowSettings = info.windowSettings or {}
    info.windowSettings.winX, info.windowSettings.winY = t[1], t[2]
    info.windowApplied = false
    info.SaveWindowSettings()
end)
info.RegisterPos('bottombar', function() return { bar.x, bar.y } end, function(t)
    if (not tonumber(t[1]) or not tonumber(t[2])) then return end
    bar.x, bar.y = t[1], t[2]
    barApply = true
    SaveBar()
end)
info.TALLY_KEYS = { 'gx', 'gy', 'gb', 'ix', 'iy', 'ib', 'bx', 'by', 'kx', 'ky', 'kb' }
info.RegisterPos('gilitems', function()
    local t = {}
    for i, k in ipairs(info.TALLY_KEYS) do t[i] = tallyPos[k] or false end
    return t
end, function(t)
    for i, k in ipairs(info.TALLY_KEYS) do
        if (tonumber(t[i])) then tallyPos[k] = t[i] elseif (t[i] == false) then tallyPos[k] = nil end
    end
    barFirst = true
    SaveTallyPos()
end)
-- The bar stays in the middle at the top of the screen (user's ask) unless that is turned off on
-- Settings > Show / Hide bar (window_settings barFree).
function info.BarCentered() return not (info.windowSettings and info.windowSettings.barFree) end
local function DrawWindowBar()
    info.barRects = {}
    info.barHovered = false
    if (not IsLoggedIn() or info.settings.On('winbar') == false) then return end
    if (tallyPos.bx == nil) then
        tallyPos.bx, tallyPos.by = tallyPos.gx or 20, math.max((tallyPos.gy or 200) - 34, 0)
        SaveTallyPos() -- keep this first spot, so it doesn't move on the next reload
    end
    local sw = nil
    if (info.BarCentered()) then
        pcall(function() sw = tonumber(imgui.GetIO().DisplaySize.x) end)
        if (sw ~= nil and sw <= 0) then sw = nil end
    end
    if (sw ~= nil) then
        -- Placed by its top middle point, so it is centered at whatever width it has this frame.
        imgui.SetNextWindowPos({ math.floor(sw / 2), 0 }, ImGuiCond_Always, { 0.5, 0 })
        barFirst = true -- turning this off puts it back on its own spot
        info.barDrag = false
    else
        imgui.SetNextWindowPos({ tallyPos.bx, tallyPos.by }, barFirst and ImGuiCond_Always or ImGuiCond_FirstUseEver)
        barFirst = false
    end
    local th = info.theme.Push()
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 5, 4 })
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoResize, ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings,
        ImGuiWindowFlags_NoFocusOnAppearing)
    if (info.C and info.C.Layer) then flags = bit.bor(flags, info.C.Layer('bar')) end
    if (sw ~= nil) then flags = bit.bor(flags, ImGuiWindowFlags_NoMove or 4) else info.snap.Before('infomanager:winbar') end
    if (info.C) then info.C.TextBegin('bar') end
    if (imgui.Begin('Windows##imwinbar', { true }, flags)) then
        info.snap.After('infomanager:winbar')
        -- Only take clicks on the bar while it is the window under the mouse: when another
        -- window (any addon's, like mapnotes' map) covers it, the click belongs to that window.
        pcall(function() info.barHovered = imgui.IsWindowHovered(ImGuiHoveredFlags_ChildWindows or 1) == true end)
        local hideBtn = (info.windowSettings and info.windowSettings.barHide) or {}
        local first = true
        local barList = info.WindowBarStates()
        if (info.BarSorted ~= nil) then barList = info.BarSorted(barList) end
        for _, b in ipairs(barList) do
          local hidden = hideBtn[b.key]
          if (info.BarHidden ~= nil) then hidden = info.BarHidden(b) end
          if (b.tab ~= nil and b.missing) then hidden = true end
          if (not hidden) then
            if (not first) then imgui.SameLine() end
            first = false
            if (b.plain) then
                imgui.Button(b.label .. '##wb' .. b.key)
            elseif (b.shown) then
                imgui.Button('Hide ' .. b.label .. '##wb' .. b.key)
            else
                imgui.PushStyleColor(ImGuiCol_Text, { 0.75, 0.75, 0.75, 1 })
                imgui.Button('Show ' .. b.label .. '##wb' .. b.key)
                imgui.PopStyleColor(1)
            end
            pcall(function()
                local a, c = imgui.GetItemRectMin()
                local d, e = imgui.GetItemRectMax()
                if (type(a) == 'table') then a, c = a.x or a[1], a.y or a[2] end
                if (type(d) == 'table') then d, e = d.x or d[1], d.y or d[2] end
                info.barRects[#info.barRects + 1] = { a, c, d, e, b.key }
            end)
            if (imgui.IsItemHovered()) then
                if (b.tab ~= nil) then imgui.SetTooltip(((b.shown and 'Hide the Character Info window (its ' .. b.name .. ' tab is open).' or 'Open the ' .. b.name .. ' tab.'):gsub('%%', '%%%%')))
                elseif (b.cmd ~= nil) then imgui.SetTooltip('Sends ' .. tostring(b.cmd) .. '. ' .. (b.live and 'Show / Hide follows that addon\'s window.' or 'Show / Hide follows your clicks here (fix it in Settings > Show / Hide bar).'))
                else imgui.SetTooltip((b.shown and 'Hide' or 'Show') .. ' the ' .. b.label .. ' window.' .. (sw == nil and ' Drag this bar by its edge to move it.' or '')) end
            end
          end
        end
        -- Remember where it was dragged to (only after a mouse press on the bar itself).
        if (sw == nil and imgui.IsMouseDown(0) and info.HoveredHere()) then info.barDrag = true end
        if (info.barDrag and not imgui.IsMouseDown(0)) then
            info.barDrag = false
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            if (okP) then
                if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
                if (wx ~= nil and (math.abs(wx - tallyPos.bx) > 0.5 or math.abs(wy - tallyPos.by) > 0.5)) then
                    tallyPos.bx, tallyPos.by = wx, wy
                    SaveTallyPos()
                end
            end
        end
    end
    imgui.End()
    if (info.C) then info.C.TextEnd() end
    imgui.PopStyleVar(1)
    info.theme.Pop(th)
end
info.DrawWindowBar = DrawWindowBar
-- ===== end gil / items window =====

-- ===== Metrics tab =====
-- Runs a copy of the Metrics addon (by Metra) inside this addon and draws it in the Metrics tab.
-- The Metrics code ships with infomanager in addons\infomanager\metrics\ (a copy of Metra's Metrics,
-- BSD licensed, notices kept in its files), so the separate Metrics addon is not needed. If it is
-- still installed, don't load it (/addon unload metrics) so it is not running twice.
-- Its settings are saved under config\addons\infomanager\ and its exports in config\Metrics\.
-- Kept in the `info` table, not a new local, because the main chunk is near the 200 local limit.
info.metrics = (function()
    local M = { ok = false, err = nil, dir = nil }
    -- Used when Metrics can't be loaded: the tab says why, and nothing else runs. Replaced below.
    M.Tick = function() end
    M.OnPacket = function() end
    M.Draw = function() require('imgui').TextWrapped(tostring(M.err or 'Metrics could not be loaded.')) end

    local install = AshitaCore:GetInstallPath()
    local own = (addon ~= nil and type(addon.path) == 'string') and (addon.path .. 'metrics\\') or nil
    for _, d in ipairs({ own or '', install .. 'addons\\infomanager\\metrics\\' }) do
        if (ashita.fs.exists(d .. 'initialization.lua') and ashita.fs.exists(d .. 'handlers\\_handler.lua')) then
            M.dir = d
            break
        end
    end
    if (M.dir == nil) then
        M.err = 'Metrics files not found: the metrics folder should be inside addons\\infomanager\\.'
        return M
    end

    -- Same setup as metrics.lua, minus its window drawing (that happens in the tab instead).
    local ok, e = pcall(function()
        package.path = M.dir .. '?.lua;' .. package.path
        _Globals = { }
        _Globals.Initialized = false
        SettingsFile = require('settings')
        Socket       = require('socket')
        Timers       = require('timers')
        Metrics      = T{ }
        FFI = require('ffi')
        pcall(FFI.cdef, [[ int32_t memcmp(const void* buff1, const void* buff2, size_t count); ]])
        LastChunkBuffer    = T{ }
        CurrentChunkBuffer = T{ }
        for _, m in ipairs({
            'version', 'resources._resource', 'database._database', 'file', 'throttling', 'performance',
            'ashita._ashita', 'handlers._handler', 'windows.!manager', 'columns.!column',
            'modules.config._config', 'modules.exp._exp', 'modules.loot._loot', 'modules.parse._parse',
            'modules.focus._focus', 'modules.battle log._battle_log', 'modules.report._report',
            'modules.overview._overview', 'modules.hub.!hub', 'modules.debug.!debug', 'commands',
            'horizon', 'initialization',
        }) do
            require(m)
        end
    end)
    if (not ok) then
        M.err = 'Metrics failed to load: ' .. tostring(e)
        return M
    end
    M.ok = true

    -- Damage over time (Dia, Diaga, Bio, Foe Requiem). The game never prints DoT ticks, so the
    -- damage is estimated from how LandSandBoat (HorizonXI's server) applies them: one tick every
    -- 3 seconds for the spell's duration, while the monster is alive. Dia 1 / Dia II 2 per tick,
    -- Bio from the caster's dark magic skill (yours is read; others use a typical value), Foe
    -- Requiem I-VI 1-6 per tick (gear bonuses can't be seen). Dia and Bio replace each other.
    -- Credited to the caster as "<spell> (ticks)" under DoTs. Turn it off at the top of the tab.
    M.dot = { list = {} }
    local DOT = {
        [23] = { slot = 'db', p = 1, dur = 60 }, [24] = { slot = 'db', p = 2, dur = 120 },
        [33] = { slot = 'db', p = 1, dur = 60 }, [34] = { slot = 'db', p = 2, dur = 120 },
        [230] = { slot = 'db', bio = 1, dur = 60 }, [231] = { slot = 'db', bio = 2, dur = 120 },
        [368] = { slot = 'rq', p = 1, dur = 64 }, [369] = { slot = 'rq', p = 2, dur = 80 }, [370] = { slot = 'rq', p = 3, dur = 96 },
        [371] = { slot = 'rq', p = 4, dur = 112 }, [372] = { slot = 'rq', p = 5, dur = 128 }, [373] = { slot = 'rq', p = 6, dur = 144 },
    }
    local function DotOn() return not (info.windowSettings and info.windowSettings.metricsDot == false) end
    local function BioPower(tier, actorMob)
        local skill = nil
        pcall(function()
            if (Ashita.Mob.IsMe(actorMob.name)) then
                skill = AshitaCore:GetMemoryManager():GetPlayer():GetCombatSkill(37):GetSkill()
            end
        end)
        if (tier == 1) then return skill and math.max(1, math.min(3, math.ceil(skill / 40))) or 2 end
        return skill and math.max(3, math.min(8, math.floor((skill + 29) / 40))) or 5
    end
    pcall(function()
        local parse = H.Spell.Parse
        H.Spell.Parse = function(spellData, actionData, actorMob, targetMob, ownerMob)
            local damage, isBurst, sc = parse(spellData, actionData, actorMob, targetMob, ownerMob)
            pcall(function()
                local def = DOT[spellData and spellData.Index]
                if (def == nil or ownerMob ~= nil or not DotOn()) then return end
                if ((damage or 0) < 0 or targetMob == nil or targetMob.id_num == nil or not Ashita.Mob.IsMonster(targetMob)) then return end
                local per = def.p or BioPower(def.bio, actorMob)
                local key = tostring(targetMob.id_num) .. def.slot
                M.dot.list[key] = {
                    id = targetMob.id_num, name = Ashita.Spell.Name(spellData.Index, spellData) .. ' (ticks)', per = per,
                    audits = { player_name = actorMob.name, target_name = targetMob.name },
                    nextTick = os.clock() + 3, ends = os.clock() + def.dur,
                }
            end)
            return damage, isBurst, sc
        end
    end)
    function M.DotTick()
        if (next(M.dot.list) == nil) then return end
        if (not DotOn()) then M.dot.list = {}; return end
        local now = os.clock()
        for key, t in pairs(M.dot.list) do
            if (now >= t.ends) then
                M.dot.list[key] = nil
            elseif (now >= t.nextTick) then
                t.nextTick = t.nextTick + 3
                local okM, mob = pcall(Ashita.Mob.GetMobByID, t.id)
                if (not okM or mob == nil or mob.id_num ~= t.id or (mob.hpp or 0) <= 0) then
                    M.dot.list[key] = nil
                else
                    H.Offense.CatalogHit(t.audits, DB.Trackable.SPELLS_DOT, t.per, t.name)
                end
            end
        end
    end

    local function Ready()
        return M.ok and _Globals.Initialized and Ashita.Player.IsLoggedIn()
    end

    -- Per-frame work from Metrics' d3d_present handler (runs even while the tab is not shown).
    function M.Tick()
        if (not Ready()) then return end
        local tickOk, tickErr = pcall(function()
            Throttle.Throttle()
            XP.Initialize()
            Ashita.Party.CheckRefreshTime()
            Ashita.Party.Refresh()
            WindowManager.CheckMouse()
            Timers.Cycle(Timers.Types.AUTOPAUSE)
            Timers.Cycle(Timers.Types.DPS)
            M.DotTick()
        end)
        if (info.C) then info.C.HoverAll('metricswin') end -- the row under the mouse lights up (off again below)
        M.DrawMini()
        if (not tickOk) then M.lastError = tostring(tickErr) end

        -- Metrics' pop-up windows stay their own windows: the settings window (opened by the
        -- settings buttons, e.g. the one in the Parse tab), the overview and the debug window.
        -- Each only draws while Metrics has it open.
        if (M.popupError == nil and not WindowManager.ShouldHideFromMenu() and not WindowManager.IsMasked()) then
            local popOk, popErr = pcall(function()
                Overview.Window.Populate(Overview.Content)
                Config.Window.Populate(Config.Content)
                Debug.Window.Populate(Debug.Content)
            end)
            if (not popOk) then M.popupError = tostring(popErr) end
        end
        if (info.C) then info.C.HoverAll(nil) end
    end

    -- Metrics' packet_in handler.
    function M.OnPacket(packet)
        if (not M.ok or not _Globals.Initialized or not packet or not packet.data) then return end
        if (not packet.injected and Ashita.Packets.IsDuplicate(packet)) then return end
        local handlers = {
            [ H.Packet.ZONE_START      ] = function() Ashita.Player.Zoning(true) end,
            [ H.Packet.ZONE_END        ] = function() H.ZoningEnd() end,
            [ H.Packet.EXAMPLAR_UPDATE ] = function() XP.OnExemplarUpdate(packet.data) end,
            [ H.Packet.CAPACITY_UPDATE ] = function() XP.OnCapacityUpdate(packet.data) end,
            [ H.Packet.ALLIANCE_UPDATE ] = function() Ashita.Party.NeedRefresh = true end,
            [ H.Packet.PARTY_UPDATE    ] = function() Ashita.Party.NeedRefresh = true end,
            [ H.Packet.XP_UPDATE       ] = function() XP.OnXpGained(packet.data) end,
            [ H.Packet.PLAYER_UPDATE   ] = function() H.PlayerUpdate() end,
            [ H.Packet.ACTION          ] = function() H.StartActionPacket(packet) end,
            [ H.Packet.ACTION_MESSAGE  ] = function() H.ActionMessage(packet) end,
            [ H.Packet.ITEM_DROPPED    ] = function() Loot.Dropped(packet.data) end,
            [ H.Packet.ITEM_OBTAINED   ] = function() Loot.Obtained(packet.data) end,
        }
        if (handlers[packet.id]) then pcall(handlers[packet.id]) end
    end

    -- Metrics' own small window (the Show / Hide bar's Metrics button): drawn the way the separate
    -- Metrics addon drew it, with its own position, size, theme and Hide/Show button, and in multi
    -- window mode its separate Parse / Focus / ... windows. Shown only while windowSettings.metricsMini.
    local function MiniOn() return info.windowSettings ~= nil and info.windowSettings.metricsMini == true end
    function M.MiniShown()
        return M.ok and MiniOn() and Hub ~= nil and Hub.Window ~= nil and Hub.Window.IsVisible() == true
    end
    function M.MiniToggle()
        if (not M.ok or Hub == nil or Hub.Window == nil) then return end
        info.windowSettings = info.windowSettings or {}
        if (M.MiniShown()) then
            info.windowSettings.metricsMini = nil
            pcall(Hub.Window.Hide)
        else
            info.windowSettings.metricsMini = true
            pcall(Hub.Window.Show)
            pcall(function() if (WindowManager.IsMasked()) then WindowManager.ToggleMask() end end)
        end
        info.SaveWindowSettings()
    end
    function M.DrawMini()
        if (not MiniOn() or M.miniError ~= nil) then return end
        if (WindowManager.ShouldHideFromMenu() or WindowManager.IsMasked()) then return end
        local okM, errM = pcall(function()
            Hub.Window.Populate(Hub.Content)
            if (WindowManager.IsMultiWindow()) then
                for _, mod in ipairs({ Parse, Focus, Blog, XP, Loot, Report }) do
                    if (mod ~= nil and mod.Window ~= nil) then mod.Window.Populate(mod.Content) end
                end
            end
            -- Closed with its own X: remember that.
            if (not Hub.Window.IsVisible()) then
                info.windowSettings.metricsMini = nil
                info.SaveWindowSettings()
            end
        end)
        if (not okM) then M.miniError = tostring(errM) end
    end

    -- Draws Metrics' single-window view (Parse, Focus, Battle Log, XP, Loot, Report, Settings tabs).
    function M.Draw()
        if (not M.ok) then
            imgui.TextWrapped(M.err or 'Metrics is not available.')
            return
        end
        if (not _Globals.Initialized) then imgui.TextDisabled('Metrics is starting...'); return end
        if (Ashita.Player.IsZoning()) then imgui.TextDisabled('Zoning...'); return end
        if (M.popupError) then
            imgui.TextWrapped('Metrics settings window error (stopped until reload): ' .. M.popupError)
        end
        if (M.drawError) then
            imgui.TextWrapped('Metrics hit an error and was stopped until the addon is reloaded: ' .. M.drawError)
            return
        end

        do
            local dv = { not (info.windowSettings and info.windowSettings.metricsDot == false) }
            if (imgui.Checkbox('Count damage over time (Dia, Bio, Foe Requiem)##imdot', dv)) then
                info.windowSettings = info.windowSettings or {}
                info.windowSettings.metricsDot = (not dv[1]) and false or nil
                info.SaveWindowSettings()
                if (not dv[1]) then M.dot.list = {} end
            end
            if (imgui.IsItemHovered()) then
                imgui.SetTooltip('The game never shows DoT ticks, so they are estimated: one tick every 3 seconds while the\nmonster lives (Dia 1 / Dia II 2, Bio from dark magic skill, Foe Requiem I-VI 1-6 per tick).\nAdded to the caster\'s damage as "<spell> (ticks)".')
            end
        end
        -- Same style Metrics uses for its own windows.
        imgui.PushStyleVar(ImGuiStyleVar_CellPadding,      { 10, 1 })
        imgui.PushStyleVar(ImGuiStyleVar_ItemSpacing,      { 0,  5 })
        imgui.PushStyleVar(ImGuiStyleVar_ItemInnerSpacing, { 5,  0 })
        pcall(WindowManager.SetThemeElements)
        if (info.C) then info.C.HoverAll('metricstab') end -- the row under the mouse lights up
        local drawOk, drawErr = pcall(function()
            if (Parse.Config.IsNanoMode() or Parse.Config.IsMiniMode()) then
                Parse.Content()
            else
                Hub.SingleWindow()
            end
        end)
        if (info.C) then info.C.HoverAll(nil) end
        if (not drawOk) then M.drawError = tostring(drawErr) end
        pcall(WindowManager.PopThemeElements)
        imgui.PopStyleVar(3)
        Throttle.Block()
    end

    return M
end)()
-- ===== end Metrics tab =====

-- ===== Extra modules =====
-- Newer features live in their own files next to this one (im_*.lua), so this file stays under
-- LuaJIT's local limit. Each file returns function(info, ctx) -> module table with any of:
--   tabs = { { name = 'Trials', draw = fn(d) }, ... }   tabs added to the window
--   settings = { { name = 'Page', draw = fn() }, ... }   pages added to the Settings tab
--   present(), packet_in(e), packet_out(e), text_in(e), text_out(e), mouse(e), unload(),
--   command(cmd, args, e) -> true when it handled the command, zone()
info.mods = {}
info.modErrors = {}
info.ctx = {
    data = function() return infoData end,
    selected = function() return infoSelected end,
    current = function()
        local ok, nm = pcall(function() return AshitaCore:GetMemoryManager():GetParty():GetMemberName(0) end)
        if (ok and nm ~= nil and nm ~= '') then return infoData[nm], nm end
        return nil, nil
    end,
    save = function() SaveInfo() end,
    collect = function() pcall(info.CollectInfo) end,
    loggedIn = function() return IsLoggedIn() end,
    fmt = function(n) return FormatNumber(n) end,
    jobs = JobNames,
    dir = infoDir,
    items = Items,
    showWindow = function(tab)
        infoVisible[1] = true
        info.windowHidden = false
        infoFocus = true
        if (tab ~= nil) then info.selectTab = tab end
    end,
    say = function(msg) print(chat.header('InfoManager'):append(chat.message(msg))) end,
}
function info.ModEach(fn, ...)
    for _, m in ipairs(info.mods) do
        local f = m[fn]
        if (f ~= nil) then
            local ok, err = pcall(f, ...)
            if (not ok) then info.modErrors[(m.file or '?') .. ':' .. fn] = tostring(err) end
        end
    end
end
function info.ModTabs()
    local out = {}
    for _, m in ipairs(info.mods) do
        for _, t in ipairs(m.tabs or {}) do out[#out + 1] = t end
    end
    return out
end
function info.ModCommand(cmd, args, e)
    for _, m in ipairs(info.mods) do
        if (m.command ~= nil) then
            local ok, r = pcall(m.command, cmd, args, e)
            if (not ok) then
                info.modErrors[(m.file or '?') .. ':command'] = tostring(r)
            elseif (r) then
                e.blocked = true
                return true
            end
        end
    end
    return false
end
-- ----- Arrange tabs (Settings > General > Arrange tabs, im_arrange.lua) -----
-- Names shown for tabs whose saved name differs (the old Items tab is Owned inside Items).
info.TAB_LABELS = { ['Items'] = 'Owned' }
-- Your own names for tabs (Settings > General > Arrange tabs > Rename): window_settings tabLabels[name].
function info.TabLabel(n)
    local own = (info.windowSettings or {}).tabLabels
    if (type(own) == 'table' and type(own[n]) == 'string' and own[n] ~= '') then return own[n] end
    return info.TAB_LABELS[n] or n
end

-- Built-in combined tabs, made once (window_settings defaultGroups = 1):
--   Lists = To-Do, Friends, Blacklist; Items = Owned (the old Items tab), Lookup.
-- They take the old Lists / Items places, and their tabs are only shown inside them.
function info.DefaultGroups()
    local ws = info.windowSettings
    if (ws == nil or (tonumber(ws.defaultGroups) or 0) >= 1) then return end
    ws.tabGroups = (type(ws.tabGroups) == 'table') and ws.tabGroups or {}
    local have = {}
    for _, g in ipairs(ws.tabGroups) do if (type(g) == 'table' and g.name) then have[g.name] = true end end
    local made = {}
    for _, def in ipairs({ { 'Lists', { 'To-Do', 'Friends', 'Blacklist' } }, { 'Items', { 'Items', 'Lookup' } } }) do
        if (not have[def[1]]) then
            ws.tabGroups[#ws.tabGroups + 1] = { name = def[1], tabs = def[2] }
            made[def[1]] = true
            ws.hiddenTabs = ws.hiddenTabs or {}
            for _, t in ipairs(def[2]) do ws.hiddenTabs[t] = true end
        end
    end
    -- Place them: Lists where the old Lists tab was (or before To-Do), Items before the old Items tab.
    local src = (type(ws.tabOrder) == 'table') and ws.tabOrder or info.settings.Order()
    local o, used = {}, {}
    local function add(n) if (not used[n]) then o[#o + 1] = n; used[n] = true end end
    for _, n in ipairs(src) do
        if (n == 'Lists') then
            if (made.Lists) then add('group:Lists') end
        else
            if (made.Lists and n == 'To-Do') then add('group:Lists') end
            if (made.Items and n == 'Items') then add('group:Items') end
            add(n)
        end
    end
    ws.tabOrder = o
    ws.defaultGroups = 1
    if (ws.hiddenTabs and ws.hiddenTabs['Lists']) then ws.hiddenTabs['Lists'] = nil; ws.hiddenTabs['group:Lists'] = true end
end

-- ImGui keeps a tab bar's order from when it was first shown, so a new order needs a fresh bar inside
-- combined tabs (info.tabBarGen is in its id); stay on Settings > General > Arrange tabs meanwhile.
function info.TabsChanged()
    info.tabBarGen = (info.tabBarGen or 0) + 1
    info.selectSettings = 'Arrange tabs'
end
-- window_settings.lua: tabGroups = { { name, tabs = { tab names in order } } },
-- sectionOrder[list id] = { section keys }.
function info.TabGroups()
    local ws = info.windowSettings or {}
    local out = {}
    if (type(ws.tabGroups) ~= 'table') then return out end
    for _, g in ipairs(ws.tabGroups) do
        if (type(g) == 'table' and type(g.name) == 'string' and g.name ~= '') then
            g.tabs = (type(g.tabs) == 'table') and g.tabs or {}
            out[#out + 1] = g
        end
    end
    return out
end
function info.TabGroupByKey(key)
    local nm = key:sub(7)
    for _, g in ipairs(info.TabGroups()) do if (g.name == nm) then return g end end
    return nil
end
-- Combined tabs that hold `tab` (a tab can be in several, and on its own too).
function info.TabGroupsWith(tab)
    local out = {}
    for _, g in ipairs(info.TabGroups()) do
        for _, t in ipairs(g.tabs) do if (t == tab) then out[#out + 1] = g; break end end
    end
    return out
end
-- ----- The main window's tabs: rows of ten (or your own number) -----
-- ImGui's own tab bar is always a single row, so these are buttons in the theme's tab colors.
-- How many go in a row: Settings > General > Arrange tabs, window_settings tabsPerRow (10 when not set).
info.TABS_PER_ROW, info.TABS_PER_ROW_MAX = 10, 40
function info.TabsPerRow()
    local n = math.floor(tonumber((info.windowSettings or {}).tabsPerRow) or info.TABS_PER_ROW)
    return math.max(1, math.min(info.TABS_PER_ROW_MAX, n))
end
-- The tab to show: the one asked for (info.selectTab and the like), else the one already open, else the first.
-- tabs = { { key, label, group (combined tabs) } }
function info.PickMainTab(tabs)
    local cur, want
    for _, t in ipairs(tabs) do
        if (t.key == info.mainTab) then cur = t end
        if (info.selectTab == t.key) then info.selectTab = nil; want = t end
        if (t.key == 'Items' and info.selectItemsTab) then info.selectItemsTab = false; want = t end
        if (t.key == 'Settings' and info.selectSettings) then want = t end -- the Settings tab clears it
        if ((t.key == 'Quests' or t.key == 'Missions') and info.guides.TabFlags(t.key:lower()) ~= 0) then want = t end
        -- Picking a tab (e.g. /find opens Items) opens this combined tab only if that tab isn't also on its own.
        for _, m in ipairs(t.group and t.group.tabs or {}) do
            if (not info.settings.Shown(m) and (info.selectTab == m or (m == 'Items' and info.selectItemsTab))) then want = t end
        end
    end
    cur = want or cur or tabs[1]
    info.mainTab = cur.key
    return cur
end
-- A click opens that tab from the next frame on.
function info.DrawTabRows(tabs, cur)
    local function Col(theme, id)
        local c = info.theme.Color(theme)
        if (c ~= nil) then return c end
        local ok, r, g, b, a = pcall(imgui.GetStyleColorVec4, id)
        if (ok and type(r) == 'table') then return r end
        return (ok and r ~= nil) and { r, g, b, a } or nil
    end
    local normal, hover = Col('ImGuiCol_Tab', ImGuiCol_Tab), Col('ImGuiCol_TabHovered', ImGuiCol_TabHovered)
    local active = Col('ImGuiCol_TabSelected', ImGuiCol_TabSelected or ImGuiCol_TabActive)
    local gap, pad = 4, 4
    pcall(function() pad = tonumber(imgui.GetStyle().FramePadding.x) or pad end)
    local avail = imgui.GetContentRegionAvail()
    if (type(avail) == 'table') then avail = avail.x or avail[1] end
    avail = tonumber(avail) or 600
    local per = info.TabsPerRow()
    for first = 1, #tabs, per do
        local last = math.min(first + per - 1, #tabs)
        -- A row wider than the window: its longest names are cut so all of it stays in reach.
        local w, sorted = {}, {}
        for i = first, last do w[i] = math.ceil(info.C.TextW(tabs[i].label) + pad * 2); sorted[#sorted + 1] = w[i] end
        table.sort(sorted)
        local left, cap = avail - gap * (#sorted - 1), nil
        for i, sw in ipairs(sorted) do
            local share = left / (#sorted - i + 1)
            if (sw > share) then cap = math.max(math.floor(share), 12); break end
            left = left - sw
        end
        for i = first, last do
            local t = tabs[i]
            local short = cap ~= nil and w[i] > cap
            if (i > first) then imgui.SameLine(0, gap) end
            local n = 0
            local function Push(id, c) if (id ~= nil and c ~= nil) then imgui.PushStyleColor(id, c); n = n + 1 end end
            Push(ImGuiCol_Button, (t == cur) and active or normal)
            Push(ImGuiCol_ButtonHovered, hover)
            Push(ImGuiCol_ButtonActive, active)
            if (imgui.Button(t.label .. '###maintab_' .. t.key, { short and cap or w[i], 0 })) then info.mainTab = t.key end
            if (n > 0) then imgui.PopStyleColor(n) end
            if (short and imgui.IsItemHovered()) then (info.C.DataTip or imgui.SetTooltip)((t.label:gsub('%%', '%%%%'))) end
        end
    end
    imgui.Separator()
end
-- The contents of a combined tab. g.style 'sections': the tabs show one under another, each under its
-- own header (in the group's order); otherwise they are a row of subtabs.
function info.DrawTabGroup(g, key, DrawOne, DrawContent)
    if (g.style == 'sections') then
        for _, m in ipairs(g.tabs) do
            if (info.selectTab == m) then info.selectTab = nil end
            if (m == 'Items') then info.selectItemsTab = false end
            imgui.PushID('tgs' .. m)
            if (imgui.CollapsingHeader(info.TabLabel(m), ImGuiTreeNodeFlags_DefaultOpen or 32)) then
                if (m == 'Metrics') then info.curTabFrame = 'Metrics' end
                DrawContent(m)
                imgui.Spacing()
            end
            imgui.PopID()
        end
    elseif (imgui.BeginTabBar('##tg' .. key .. (info.tabBarGen or ''))) then
        for _, m in ipairs(g.tabs) do DrawOne(m) end
        imgui.EndTabBar()
    end
end
-- Parts of a tab that can be put in another order. Each list: id, the tab it is on, and its parts.
info.SECTIONS = {
    { id = 'Status', tab = 'Status', list = { { 'cols', 'Stats, details and last mob (side by side)' }, { 'resist', 'Resistances' }, { 'share', 'Share to chat' } } },
    { id = 'Status columns', tab = 'Status', list = { { 'stats', 'Stats (HP, MP, STR...)' }, { 'details', 'Details (/checkparam)' }, { 'mob', 'Last mob' } } },
    { id = 'Rank', tab = 'Rank', list = { { 'rank', 'Nation and rank' }, { 'fame', 'Reputation' } } },
    { id = 'Warps', tab = 'Warps', list = { { 'tele', 'Teleports' }, { 'outpost', 'Outpost Warps' } } },
    { id = 'Resets', tab = 'Resets', list = { { 'list', 'Reset times' }, { 'eco', 'Eco Warrior Nations' }, { 'enm', 'ENM key items' }, { 'hw', 'Highwind on the airships' } } },
}
function info.SectionOrder(id)
    local def
    for _, l in ipairs(info.SECTIONS) do if (l.id == id) then def = l end end
    if (def == nil) then return {} end
    local known = {}
    for _, e in ipairs(def.list) do known[e[1]] = true end
    local out, used = {}, {}
    local ws = info.windowSettings or {}
    local saved = (type(ws.sectionOrder) == 'table') and ws.sectionOrder[id] or nil
    for _, k in ipairs(saved or {}) do if (known[k] and not used[k]) then out[#out + 1] = k; used[k] = true end end
    for _, e in ipairs(def.list) do if (not used[e[1]]) then out[#out + 1] = e[1] end end
    return out
end
-- Calls fns[key]() for each part in the chosen order; each part's error is shown, not thrown.
function info.DrawSections(id, fns)
    for i, k in ipairs(info.SectionOrder(id)) do
        if (fns[k] ~= nil) then
            if (i > 1) then imgui.Spacing() end
            local ok, err = pcall(fns[k])
            if (not ok) then imgui.TextDisabled(k .. ': ' .. tostring(err)) end
        end
    end
end

-- Draws a module tab; info.selectTab = name selects it once.
function info.DrawModTab(t, d)
    if (not info.settings.Tab(t.name)) then return end
    local open
    if (info.selectTab == t.name) then
        info.selectTab = nil
        open = imgui.BeginTabItem(info.TabLabel(t.name) .. '###' .. t.name, nil, ImGuiTabItemFlags_SetSelected or 2)
    else
        open = imgui.BeginTabItem(info.TabLabel(t.name) .. '###' .. t.name)
    end
    if (open) then
        info.subTab = t.name -- the open subtab of a combined tab (see info.TabShowing)
        local ok, err = pcall(t.draw, d)
        if (not ok) then imgui.TextColored({ 1, 0.4, 0.4, 1 }, 'Error: ' .. tostring(err)) end
        imgui.EndTabItem()
    end
end
function info.LoadMods()
    local files = { 'im_common.lua', 'im_items.lua', 'im_fame.lua', 'im_combat.lua', 'im_history.lua', 'im_social.lua', 'im_events.lua', 'im_chathist.lua', 'im_parties.lua', 'im_combatlog.lua', 'im_abilitylog.lua',
        'im_trials.lua', 'im_battles.lua', 'im_haap.lua', 'im_time.lua', 'im_guides.lua', 'im_missions.lua', 'im_quests.lua', 'im_steps.lua', 'im_skillchains.lua', 'im_lookup.lua', 'im_timers.lua', 'im_lists.lua', 'im_synthmenu.lua', 'im_synth.lua', 'im_charcheck.lua', 'im_dbox.lua', 'im_enm.lua', 'im_warps.lua', 'im_binds.lua', 'im_misc.lua', 'im_ticks.lua', 'im_lowmp.lua', 'im_loginwait.lua', 'im_gearcopy.lua', 'im_arrange.lua', 'im_sync.lua', 'im_seek.lua', 'im_winpos.lua', 'im_update.lua' }
    local base = (addon ~= nil and type(addon.path) == 'string') and addon.path or (AshitaCore:GetInstallPath() .. 'addons\\infomanager\\')
    for _, f in ipairs(files) do
        local chunk, err = loadfile(base .. f)
        if (chunk ~= nil) then
            local ok, mk = pcall(chunk)
            if (ok and type(mk) == 'function') then
                local ok2, m = pcall(mk, info, info.ctx)
                if (f == 'im_common.lua' and info.C ~= nil and info.C.ApplySyncPending ~= nil) then
                    local okS, errS = pcall(info.C.ApplySyncPending) -- an accepted settings import, before anyone reads the files
                    if (not okS) then info.modErrors['sync'] = tostring(errS) end
                end
                if (ok2 and type(m) == 'table') then
                    m.file = f
                    info.mods[#info.mods + 1] = m
                else
                    info.modErrors[f] = tostring(m)
                end
            else
                info.modErrors[f] = tostring(mk)
            end
        elseif (err ~= nil and not tostring(err):find('No such file', 1, true) and not tostring(err):find('cannot open', 1, true)) then
            info.modErrors[f] = tostring(err)
        end
    end
    for k, v in pairs(info.modErrors) do info.ctx.say('Module error ' .. k .. ': ' .. v) end
end
info.LoadMods()
ashita.events.register('d3d_present', 'infomanager_mods_present_cb', function() info.ModEach('present') end)
ashita.events.register('packet_in', 'infomanager_mods_in_cb', function(e) info.ModEach('packet_in', e) end)
ashita.events.register('packet_out', 'infomanager_mods_out_cb', function(e) info.ModEach('packet_out', e) end)
ashita.events.register('text_in', 'infomanager_mods_text_cb', function(e) info.ModEach('text_in', e) end)
ashita.events.register('mouse', 'infomanager_mods_mouse_cb', function(e) info.ModEach('mouse', e) end)
ashita.events.register('unload', 'infomanager_mods_unload_cb', function() info.ModEach('unload') end)
ashita.events.register('xinput_button', 'infomanager_mods_xbtn_cb', function(e) info.ModEach('xinput_button', e) end)
ashita.events.register('xinput_state', 'infomanager_mods_xstate_cb', function(e) info.ModEach('xinput_state', e) end)
ashita.events.register('dinput_button', 'infomanager_mods_dbtn_cb', function(e) info.ModEach('dinput_button', e) end)
ashita.events.register('key', 'infomanager_mods_key_cb', function(e) info.ModEach('key', e) end)
-- ===== end Extra modules =====

-- ===== addon events =====
ashita.events.register('load', 'infomanager_load_cb', function()
    pcall(info.LoadWindowSettings)
    -- Write the full tab order on every load, so every tab (new ones too) has its saved place.
    pcall(function()
        if (not info.windowLoaded) then return end
        pcall(info.DefaultGroups)
        info.windowSettings.tabOrder = info.settings.Order()
        info.SaveWindowSettings()
    end)
    LoadInfo()
    LoadBar()
    LoadConquest()
    LoadTallyPos()
    LoadLogNames()
    Items.OnLoad()
    LoadBarFont()
    barApply = true
end)

-- /xiui opens XIUI's settings: show the overlays again right away and let that window come in front.
-- Called by C.Queue for the commands our own buttons and Bindings send: XIUI takes (blocks) /xiui, and when
-- it was loaded before us the command event below doesn't reach us.
info.xiuiNoted = -1
function info.NoteCommand(cmd)
    local c = tostring(cmd or ''):lower():match('^%s*(%S+)%s*$')
    if (c ~= '/xiui' and c ~= '/hui' and c ~= '/hxui' and c ~= '/horizonxiui') then return end
    local now = os.clock()
    if (now - info.xiuiNoted < 0.3) then return end -- the same command, seen again as an event
    info.xiuiNoted = now
    -- While XIUI was hidden its settings could already be "open" without showing; /xiui then closes them.
    -- If nothing shows up shortly, it is sent once more (see the overlays event).
    info.xiuiRetry = info.overlaysHidden and (now + 0.7) or nil
    info.xiuiUntil = now + 1.7
    if (info.windowSettings and info.windowSettings.onTop) then info.topYield, info.topFreeAt = true, nil end
end
function info.XiuiRetry()
    if (info.xiuiRetry == nil or os.clock() < info.xiuiRetry) then return end
    info.xiuiRetry = nil
    if (info.BarCustomShown({ cmd = '/xiui' }) ~= true) then info.C.Queue('/xiui') end
end
ashita.events.register('command', 'infomanager_xiui_cb', function(e) info.NoteCommand(e.command) end)
ashita.events.register('command', 'infomanager_command_cb', function(e)
    local args = e.command:args()
    if (#args == 0 or args[1]:sub(1, 1) ~= '/') then return end
    local cmd = args[1]:sub(2):lower()
    local arg = args[2] and args[2]:lower() or nil

    -- Also capture when you type /checkparam yourself (not blocked, the game still needs it).
    if (cmd == 'checkparam') then
        BeginCapture(false)
        return
    end

    -- /ecobastok, /ecosandoria and /ecowindurst all use the 'eco' timer. Plain /eco is not a command.
    local nation = EcoCommands[cmd]
    if (nation ~= nil) then
        cmd = 'eco'
    elseif (cmd == 'eco') then
        -- The one exception is "/eco reset", which makes the top Eco Warrior line available again.
        if (arg == 'reset') then
            e.blocked = true
            info.MakeEcoAvailable()
        end
        return
    end

    if (info.ModCommand(cmd, args, e)) then return end
    if (cmd ~= 'info' and cmd ~= 'find' and cmd ~= 'crystal' and cmd ~= 'outpost' and ResetEvents[cmd] == nil) then return end
    e.blocked = true

    if (cmd == 'find') then
        -- /find [text] : opens the window on the Items tab (never closes it). Any text after
        -- /find is put in the Items search box.
        pcall(info.CollectInfo)
        pcall(LoadInfo)
        local nm = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
        if (nm ~= nil and nm ~= '') then infoSelected = nm end
        if (#args > 1) then Items.SetSearch(table.concat({ unpackFn(args, 2) }, ' ')) end
        infoVisible[1] = true
        info.windowHidden = false
        info.selectItemsTab = true
        infoFocus = true
        lastAutoRefresh = os.clock()
    elseif (cmd == 'outpost') then
        info.ToggleOutpost({ unpackFn(args, 2) })
    elseif (cmd == 'crystal') then
        info.ToggleCrystal({ unpackFn(args, 2) })
    elseif (ResetEvents[cmd] ~= nil) then
        if (arg == 'reset') then
            info.ClearReset(cmd, nation)
        else
            info.RecordReset(cmd, arg == 'now', nation)
        end
    elseif (arg == 'bar') then
        info.BarCommand(args[3], args[4], args[5])
    elseif (arg == 'exp') then
        info.SetExpBoost(args[3], args[4])
    elseif ((arg == 'item' or arg == 'items') and ((args[3] or ''):lower():find('^option') ~= nil)) then
        info.tallycfg.Toggle() -- /info item options
    elseif (arg == 'gil') then
        if (args[3] == 'options' or args[3] == 'config') then
            info.tallycfg.Toggle()
        elseif (args[3] == 'pos' and tonumber(args[4]) and tonumber(args[5])) then
            -- Moves the Gil window.
            tallyPos.gx, tallyPos.gy, tallyPos.gb = tonumber(args[4]), tonumber(args[5]), nil
            SaveTallyPos()
        else
            info.ToggleWindow('gil')
        end
    elseif (arg == 'cooldowns' or arg == 'cooldown' or arg == 'cd') then
        info.ToggleWindow('cooldowns') -- /info cooldowns: the Cooldowns window
    elseif (arg == 'synth' or arg == 'synthesis') then
        info.ToggleWindow('synth') -- /info synth: the Synthesis window (only shows or hides it)
    elseif (arg == 'recipes' or arg == 'recipe') then
        if (args[3] and args[3]:lower() == 'debug') then -- what the Recipe finder can see of the game's synthesis menu
            for _, l in ipairs(info.synthMenu ~= nil and info.synthMenu.Describe() or {}) do info.ctx.say(l) end
        else
            info.ToggleWindow('synfind') -- /info recipes: the Recipe finder
        end
    elseif (arg == 'ki') then
        if (args[3] and args[3]:lower() == 'dump') then
            info.KeyItemDump()
        else
            info.KeyItemDiag()
        end
    elseif (arg == 'chariot' or arg == 'charges') then
        info.PrintChariotExtra()
    elseif (arg == 'log') then
        info.LogDiag()
    elseif (arg == 'clamming' or arg == 'clam') then
        local v = tonumber(args[3])
        local msg
        if (v ~= nil and v >= 0) then
            info.SaveClamming(v)
            msg = string.format('Clamming skill set to %.1f.', v)
        else
            msg = 'Usage: /info clamming <value>, e.g. /info clamming 12.3'
        end
        print(chat.header('InfoManager'):append(chat.message(msg)))
    elseif (arg == 'aggro') then
        local ok, err = pcall(info.aggro.Diag)
        if (not ok) then print(chat.header('InfoManager'):append(chat.message('aggro check failed: ' .. tostring(err)))) end
    elseif (arg == 'dump') then
        info.DumpCurrencies()
    elseif (arg == 'find') then
        info.FindCurrencyValue(args[3])
    else
        -- Ignore a second /info arriving within 0.4s (it would just hide the window again).
        local now = os.clock()
        if (now - lastInfoCmd > 0.4) then
            lastInfoCmd = now
            if (infoVisible[1] and not info.windowHidden) then
                -- Showing: /info hides it like the Hide button.
                info.windowHidden = true
            else
                -- Hidden (or not open yet): /info shows the full window and refreshes it.
                -- pcall so a collection error can never stop the window from showing.
                pcall(info.CollectInfo)
                pcall(LoadInfo)
                local nm = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
                if (nm ~= nil and nm ~= '') then infoSelected = nm end
                infoVisible[1] = true
                info.windowHidden = false
                infoFocus = true
                lastAutoRefresh = os.clock() -- /info just refreshed, so the 60 second timer starts now
                if (checkparam_on_info) then
                    pcall(BeginCapture, true, checkparam_hide_on_info)
                end
            end
        end
    end
end)

ashita.events.register('d3d_present', 'infomanager_metrics_cb', function() if (info.settings.Tab('Metrics')) then info.metrics.Tick() end end) -- before the window draws
ashita.events.register('d3d_present', 'infomanager_present_cb', DrawInfoWindow)
ashita.events.register('d3d_present', 'infomanager_expbuff_cb', function() if (info.settings.On('expboost')) then CheckDedicationBuff() end end)
ashita.events.register('d3d_present', 'infomanager_bar_cb', function() if (info.settings.On('bar')) then DrawBar() end end)
ashita.events.register('d3d_present', 'infomanager_tally_cb', function()
    if (info.settings.On('tally')) then DrawTallyWindow() else info.tallyClickRects = {} end
    local ok, err = pcall(info.DrawWindowBar)
    if (not ok) then info.modErrors['Show / Hide bar'] = tostring(err) end
end)
-- Left clicks on the Show / Hide bar's buttons and the Items window's reminder dots are handled here and
-- blocked, so they don't also click in the game. (A blocked click never reaches ImGui either, so
-- the button's action is done here.) With Shift held nothing is blocked, so Shift + drag still
-- moves the buttons and the panel.
ashita.events.register('mouse', 'infomanager_mouse_cb', function(e)
    local msg = e.message
    if (msg ~= 0x201 and msg ~= 0x202 and msg ~= 0x203) then return end -- left down / up / double-click
    if (msg == 0x202) then
        if (info.mouseHeld) then e.blocked = true end
        info.mouseHeld = false
        return
    end
    if (ShiftHeld()) then return end
    local function In(r) return r ~= nil and r[1] ~= nil and e.x >= r[1] and e.x <= r[3] and e.y >= r[2] and e.y <= r[4] end
    local hit = false
    for _, r in ipairs(info.barHovered and info.barRects or {}) do
        if (In(r)) then
            if (msg == 0x201 or msg == 0x203) then info.ToggleWindow(r[5]) end
            hit = true
            break
        end
    end
    if (hit) then
    elseif (msg == 0x201 or msg == 0x203) then
        for _, r in ipairs(info.tallyClickRects or {}) do
            if (In(r)) then
                pcall(r[5])
                hit = true
                break
            end
        end
    end
    if (hit) then e.blocked = true end
    info.mouseHeld = hit
end)
ashita.events.register('d3d_present', 'infomanager_aggro_cb', function() info.aggro.Present() end)
ashita.events.register('packet_in', 'infomanager_expboost_cb', function(e) if (info.settings.On('expboost')) then return OnExpBoostPacket(e) end end)
ashita.events.register('packet_in', 'infomanager_packet_cb', function(e) if (info.settings.Run('currency')) then return OnCurrencyPacket(e) end end)
ashita.events.register('packet_in', 'infomanager_conquest_cb', function(e) if (info.settings.On('conquest')) then return OnConquestPacket(e) end end)
ashita.events.register('packet_in', 'infomanager_keyitems_cb', function(e) if (info.settings.Run('keyitems')) then return OnKeyItemPacket(e) end end)
ashita.events.register('packet_in', 'infomanager_log_cb', function(e) if (info.settings.Run('log')) then return OnLogPacket(e) end end)
ashita.events.register('packet_in', 'infomanager_items_cb', function(e) if (info.settings.Tab('Items')) then return Items.OnPacket(e) end end)
ashita.events.register('packet_in', 'infomanager_metricspkt_cb', function(e) if (info.settings.Tab('Metrics')) then info.metrics.OnPacket(e) end end)
ashita.events.register('d3d_present', 'infomanager_itemsave_cb', function() if (info.settings.Tab('Items')) then Items.Tick() end end)
ashita.events.register('unload', 'infomanager_unload_cb', Items.OnUnload)
ashita.events.register('unload', 'infomanager_logsave_unload_cb', function() if (logSavePending) then pcall(info.SaveLogs) end end)
ashita.events.register('d3d_present', 'infomanager_later_cb', info.RunLater)
ashita.events.register('text_in', 'infomanager_checkparam_cb', OnCheckparamText)
ashita.events.register('packet_in', 'infomanager_cpzone_cb', function(e)
    if (e.id == 0x00B) then info.cpZoning = true
    elseif (e.id == 0x00A) then info.cpZoning = false; info.cpZoneAt = os.clock() end
end)
ashita.events.register('text_in', 'infomanager_skills_cb', function(e) if (info.settings.Run('skillups')) then pcall(info.skills.OnText, e) end end)
ashita.events.register('text_in', 'infomanager_fame_cb', function(e) if (info.settings.Run('fame')) then return OnFameText(e) end end)
ashita.events.register('text_in', 'infomanager_exphist_text_cb', function(e) if (info.settings.Tab('History')) then pcall(info.exphist.OnText, e) end end)
ashita.events.register('d3d_present', 'infomanager_exphist_cb', function() pcall(info.exphist.Tick) end)
ashita.events.register('unload', 'infomanager_exphist_unload_cb', function() if (info.exphist.X.dirty) then pcall(info.exphist.Save) end end)
ashita.events.register('text_in', 'infomanager_gilhist_text_cb', function(e) if (info.settings.Tab('History')) then pcall(info.gilhist.OnText, e) end end)
ashita.events.register('text_in', 'infomanager_chathist_sys_cb', function(e) if (info.chathist ~= nil) then pcall(info.chathist.SystemText, e) end end) -- after checkparam_cb, which hides some lines
ashita.events.register('packet_in', 'infomanager_gilhist_in_cb', function(e) if (info.settings.Tab('History')) then info.gilhist.OnPacketIn(e) end end)
ashita.events.register('packet_out', 'infomanager_gilhist_out_cb', function(e) if (info.settings.Tab('History')) then info.gilhist.OnPacketOut(e) end end)
-- Xbox controller: pressing B three times quickly (within 0.8 seconds) hides the Character Info
-- window and its popups, like the Hide button; pressing X three times quickly shows it again.
-- Button ids as Ashita v4 reports them (B = 13, X = 14, same as tCrossBar's Xbox layout). The
-- presses still reach the game. Can be turned off in Settings.
-- Controllers the game reads through DirectInput send dinput_button instead (B = 49, X = 50,
-- 128 = pressed), so both are handled.
info.pad = { [13] = { down = false, presses = {} }, [14] = { down = false, presses = {} } }
function info.PadHideButton(button, down)
    local b = info.pad[button]
    if (b == nil or not info.settings.On('padhide')) then return end
    if (down and not b.down) then
        local now, keep = os.clock(), {}
        for _, t in ipairs(b.presses) do if (now - t <= 0.8) then keep[#keep + 1] = t end end
        keep[#keep + 1] = now
        if (#keep >= 3) then
            keep = {}
            info.windowHidden = (button == 13)
        end
        b.presses = keep
    end
    b.down = down
end
ashita.events.register('xinput_button', 'infomanager_padb_cb', function(e) info.PadHideButton(e.button, e.state == 1) end)
ashita.events.register('dinput_button', 'infomanager_padbd_cb', function(e)
    local map = { [49] = 13, [50] = 14 }
    if (map[e.button] ~= nil) then info.PadHideButton(map[e.button], e.state == 128) end
end)

-- Keyboard: pressing Esc three times quickly (within 0.8 seconds) hides the Character Info window,
-- like triple B on a controller. Held-key repeats don't count, and Esc still reaches the game.
info.escPresses = {}
ashita.events.register('key', 'infomanager_esc_cb', function(e)
    if (e.wparam ~= 0x1B or not info.settings.On('eschide')) then return end
    local lp = tonumber(e.lparam) or 0
    if (lp < 0) then lp = lp + 4294967296 end
    local up = lp >= 2147483648                     -- bit 31: key is being released
    local wasDown = (lp % 2147483648) >= 1073741824 -- bit 30: key was already down (auto-repeat)
    if (up or wasDown) then return end
    local now, keep = os.clock(), {}
    for _, t in ipairs(info.escPresses) do if (now - t <= 0.8) then keep[#keep + 1] = t end end
    keep[#keep + 1] = now
    if (#keep >= 3) then
        keep = {}
        info.windowHidden = true
    end
    info.escPresses = keep
end)

-- XIUI and similar addons draw on imgui's foreground layer, which is always drawn above every
-- window, so no window can be put in front of them. With "Hide XIUI and other overlays" on
-- (Always on top doesn't matter), Ashita's on-screen objects are hidden while the Character Info
-- window is showing (XIUI hides itself when they are, the same way the autohide addon works) and
-- shown again when it hides.
-- Only undoes what this addon did.
function info.SetOverlaysHidden(hide)
    if (info.overlaysHidden == hide) then return end
    local fm = AshitaCore:GetFontManager()
    local pm = AshitaCore:GetPrimitiveManager()
    local ok = pcall(function()
        if (fm.SetVisible ~= nil) then fm:SetVisible(not hide) else fm:SetHideObjects(hide) end
    end)
    pcall(function()
        if (pm.SetVisible ~= nil) then pm:SetVisible(not hide) else pm:SetHideObjects(hide) end
    end)
    if (ok) then info.overlaysHidden = hide end
end
ashita.events.register('d3d_present', 'infomanager_overlays_cb', function()
    local ws = info.windowSettings or {}
    local want = (ws.hideOverlays == true and not info.windowHidden and not info.XiuiUp()) or false
    if (want or info.overlaysHidden) then pcall(info.SetOverlaysHidden, want) end
    if (info.xiuiRetry ~= nil) then pcall(info.XiuiRetry) end
end)
ashita.events.register('unload', 'infomanager_overlays_unload_cb', function()
    if (info.overlaysHidden) then pcall(info.SetOverlaysHidden, false) end
end)
ashita.events.register('d3d_present', 'infomanager_gilhist_cb', function()
    if (info.settings.Tab('History')) then pcall(info.gilhist.Tick) else info.gilhist.H.seenChar = nil end -- off: start fresh when turned back on
end)