-- InfoManager: Character Check tab. Look a player up on horizonxi.com/players and see what that page shows
-- anyone: job and level, nation rank, linkshell, search comment, every job's level, worn gear and bazaar.
-- It asks the site only when you search, click a name or press Refresh, one request at a time, through the
-- curl.exe that comes with Windows, in the background. Nothing is saved.
return function(info, ctx)
local imgui = require('imgui')
local ffi = require('ffi')
local json = require('json')
local C = info.C
local M = {}

local TAB = 'Character Check'
local API = 'https://api.horizonxi.com/api/v1/chars'
local KEEP = 300    -- seconds a character's details are reused before a click asks the site again
local AGAIN = 10    -- seconds between two Refresh clicks
local TIMEOUT = 25
local GOLD, GREEN, BLUE, ORANGE = { 1.0, 0.85, 0.4, 1 }, { 0.45, 1.0, 0.45, 1 }, { 0.6, 0.9, 1.0, 1 }, { 1.0, 0.6, 0.3, 1 }
local NATION = { [0] = "San d'Oria", [1] = 'Bastok', [2] = 'Windurst' }
local GEAR = { { 'main', 'Main' }, { 'sub', 'Sub' }, { 'ranged', 'Ranged' }, { 'ammo', 'Ammo' }, { 'head', 'Head' }, { 'neck', 'Neck' },
    { 'ear1', 'Ear 1' }, { 'ear2', 'Ear 2' }, { 'body', 'Body' }, { 'hands', 'Hands' }, { 'ring1', 'Ring 1' }, { 'ring2', 'Ring 2' },
    { 'back', 'Back' }, { 'waist', 'Waist' }, { 'legs', 'Legs' }, { 'feet', 'Feet' } }

local V = { text = { '' }, rows = {}, total = nil, asked = nil, status = nil, sel = nil, chars = {} }

-- ----- requests -----
pcall(ffi.cdef, [[
    typedef struct {
        uint32_t cb; void* lpReserved; void* lpDesktop; void* lpTitle;
        uint32_t dwX; uint32_t dwY; uint32_t dwXSize; uint32_t dwYSize;
        uint32_t dwXCountChars; uint32_t dwYCountChars; uint32_t dwFillAttribute; uint32_t dwFlags;
        uint16_t wShowWindow; uint16_t cbReserved2; void* lpReserved2;
        void* hStdInput; void* hStdOutput; void* hStdError;
    } IMCC_STARTUPINFOA;
    typedef struct { void* hProcess; void* hThread; uint32_t dwProcessId; uint32_t dwThreadId; } IMCC_PROCESS_INFORMATION;
    int __stdcall IMCC_CreateProcessA(const char*, char*, void*, void*, int, uint32_t, void*, const char*, IMCC_STARTUPINFOA*, IMCC_PROCESS_INFORMATION*) __asm__("CreateProcessA");
    uint32_t __stdcall IMCC_WaitForSingleObject(void*, uint32_t) __asm__("WaitForSingleObject");
    int __stdcall IMCC_TerminateProcess(void*, uint32_t) __asm__("TerminateProcess");
    int __stdcall IMCC_CloseHandle(void*) __asm__("CloseHandle");
]])

local queue, job = {}, nil
local function Files() return C.Path('charcheck_head.tmp'), C.Path('charcheck_body.tmp') end
local function ReadAll(path)
    local f = io.open(path, 'rb')
    if (f == nil) then return '' end
    local s = f:read('*a')
    f:close()
    return s or ''
end
-- done(data, err): data = the decoded answer, false when the site knows no such character.
local function Get(url, done) queue[#queue + 1] = { url = url, done = done } end

local function Start(r)
    local curl = (os.getenv('SystemRoot') or 'C:\\Windows') .. '\\System32\\curl.exe'
    if (not ashita.fs.exists(curl)) then return 'Windows\' curl.exe was not found.' end
    local head, body = Files()
    os.remove(head); os.remove(body)
    local cmd = string.format('"%s" -s --proto =https --max-time 20 -D "%s" -o "%s" "%s"', curl, head, body, r.url)
    local si, pi = ffi.new('IMCC_STARTUPINFOA'), ffi.new('IMCC_PROCESS_INFORMATION')
    si.cb = ffi.sizeof(si)
    local buf = ffi.new('char[?]', #cmd + 1, cmd)
    if (ffi.C.IMCC_CreateProcessA(nil, buf, nil, nil, 0, 0x08000000, nil, nil, si, pi) == 0) then return 'curl.exe could not start.' end
    ffi.C.IMCC_CloseHandle(pi.hThread)
    r.handle, r.at = pi.hProcess, os.clock()
    return nil
end

-- What an answer means: data, err. An unknown name is answered with an empty page.
local function Answer(status, body)
    if (status == 404) then return false end
    if (status == 429) then return nil, 'horizonxi.com is asking to slow down. Try again in a minute.' end
    if (status == 0) then return nil, 'horizonxi.com did not answer.' end
    if (status ~= 200) then return nil, 'horizonxi.com answered with error ' .. status .. '.' end
    if (body:match('^%s*$') or body:match('^%s*null%s*$')) then return false end
    local ok, t = pcall(json.decode, body)
    if (not ok or type(t) ~= 'table') then return nil, 'The answer from horizonxi.com could not be read.' end
    return t
end

local function Poll()
    if (job == nil) then
        job = table.remove(queue, 1)
        if (job == nil) then return end
        local err = Start(job)
        if (err ~= nil) then
            local r = job
            job = nil
            r.done(nil, err)
        end
        return
    end
    local ended = ffi.C.IMCC_WaitForSingleObject(job.handle, 0) == 0
    if (not ended and os.clock() - job.at < TIMEOUT) then return end
    if (not ended) then ffi.C.IMCC_TerminateProcess(job.handle, 1) end
    ffi.C.IMCC_CloseHandle(job.handle)
    local r = job
    job = nil
    local head, body = Files()
    local status, text = 0, ''
    if (ended) then
        for code in ReadAll(head):gmatch('HTTP/[%d%.]+%s+(%d%d%d)') do status = tonumber(code) end
        text = ReadAll(body)
    end
    os.remove(head); os.remove(body)
    r.done(Answer(status, text))
end

-- ----- lookups -----
-- Character names are letters only, so nothing else ever reaches the address.
local function CleanName(s)
    s = tostring(s or ''):gsub('[^%a]', ''):sub(1, 15):lower()
    return (s:gsub('^%l', string.upper))
end

local function Select(name, fresh)
    V.sel = name
    local ch = V.chars[name]
    if (ch ~= nil and (ch.busy > 0 or (not fresh and not ch.failed and os.clock() - ch.at < KEEP))) then return end
    ch = { at = os.clock(), busy = 1 }
    V.chars[name] = ch
    local function Part(key, path)
        ch.busy = ch.busy + 1
        Get(API .. '/' .. name .. path, function(t, err)
            ch.busy = ch.busy - 1
            if (t) then ch[key] = t else ch[key .. 'Err'] = err or 'Nothing to show.'; ch.failed = ch.failed or err ~= nil end
        end)
    end
    Get(API .. '/' .. name, function(t, err)
        ch.busy = ch.busy - 1
        if (t) then
            ch.info = t
            Part('gear', '/equip')
            Part('bazaar', '/bazaar')
        else
            ch.failed = err ~= nil
            ch.err = err or ('There is no character named ' .. name .. '.')
        end
    end)
end

local function Search(text)
    local name = CleanName(text)
    if (#name < 2) then V.status = 'Type at least 2 letters of a name.'; return end
    V.text[1], V.asked, V.status, V.sel = name, name, 'Searching...', nil
    -- Searches still waiting are for text that was replaced since.
    for i = #queue, 1, -1 do if (queue[i].search) then table.remove(queue, i) end end
    Get(API .. '?search=' .. name .. '&page=1&limit=50', function(t, err)
        if (V.asked ~= name) then return end
        V.rows, V.total, V.status = {}, nil, err
        if (err ~= nil) then return end
        for _, c in ipairs(t and type(t.chars) == 'table' and t.chars or {}) do
            if (type(c.charname) == 'string' and c.charname == CleanName(c.charname)) then
                V.rows[#V.rows + 1] = c
                if (c.charname == name) then Select(name) end
            end
        end
        V.total = tonumber(t and t.total) or #V.rows
        if (#V.rows == 1) then Select(V.rows[1].charname) end
    end)
    queue[#queue].search = true
end

local function TargetName()
    local ok, name = pcall(function()
        local t, ent = C.Mem():GetTarget(), C.Mem():GetEntity()
        local idx = t:GetTargetIndex(t:GetIsSubTargetActive())
        if (idx == nil or idx == 0 or bit.band(ent:GetSpawnFlags(idx), 0x01) == 0) then return nil end
        return ent:GetName(idx)
    end)
    return ok and name or nil
end

-- ----- drawing -----
local function Str(v) return (type(v) == 'string' and v ~= '') and v or nil end
local function Comma(n)
    local s = tostring(math.floor(tonumber(n) or 0))
    while (true) do
        local k
        s, k = s:gsub('^(%-?%d+)(%d%d%d)', '%1,%2')
        if (k == 0) then return s end
    end
end
local function Online(v) return tonumber(v) == 1 or v == true end

-- Tooltips read % as a format sign, and the game font has no wide ~ (used in "STR+2~5" style ranges).
local function Tip(s) C.DataTip((s:gsub('\239\189\158', '~'):gsub('%%', '%%%%'))) end

local function ItemName(set, e)
    local id = tostring(e.itemid)
    local names = type(set.itemNames) == 'table' and set.itemNames or {}
    return Str(names[id]) or C.ItemName(e.itemid) or Str(e.name) or ('Item ' .. id)
end
local function ItemTip(set, e, name)
    local m = type(set.itemMetadata) == 'table' and set.itemMetadata[tostring(e.itemid)] or nil
    local t = { name }
    if (type(m) == 'table') then
        local tags = (m.rare == true and 'Rare ' or '') .. (m.ex == true and 'Ex' or '')
        if (tags ~= '') then t[1] = name .. '  ' .. tags end
        if (Str(m.description)) then t[#t + 1] = m.description end
        if ((tonumber(m.level) or 0) > 0) then t[#t + 1] = 'Lv. ' .. m.level .. '  ' .. (Str(m.jobs) or '') end
    end
    if (Str(e.signature)) then t[#t + 1] = 'Signed by ' .. e.signature end
    local ok, own = pcall(C.CountItem, e.itemid)
    if (ok and (own or 0) > 0) then t[#t + 1] = 'You own ' .. own end
    Tip(table.concat(t, '\n'))
end

local TABLE = bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_SizingFixedFit or 0x2000)

local function DrawJobs(jobs)
    if (type(jobs) ~= 'table') then return end
    if (tostring(jobs.WAR) == '?') then imgui.TextDisabled('This player is anonymous, so the site hides their jobs and rank.'); return end
    if (not imgui.BeginTable('##ccjobs', 6, TABLE)) then return end
    local n = 0
    for _, ab in ipairs(C.JOB) do
        local lv = tonumber(jobs[ab])
        if (lv ~= nil) then
            if (n % 6 == 0) then imgui.TableNextRow() end
            imgui.TableSetColumnIndex(n % 6)
            n = n + 1
            local txt = string.format('%s %d', ab, lv)
            if (lv >= 75) then imgui.TextColored(GOLD, txt) elseif (lv > 0) then imgui.Text(txt) else imgui.TextDisabled(txt) end
        end
    end
    imgui.EndTable()
end

local function DrawGear(ch)
    local set = ch.gear
    if (set == nil) then imgui.TextDisabled(ch.gearErr or 'Loading...'); return end
    local worn = type(set.equip) == 'table' and set.equip or {}
    if (not imgui.BeginTable('##ccgear', 2, TABLE)) then return end
    for _, s in ipairs(GEAR) do
        local e = worn[s[1]]
        imgui.TableNextRow()
        imgui.TableSetColumnIndex(0); imgui.TextDisabled(s[2])
        imgui.TableSetColumnIndex(1)
        if (type(e) == 'table' and (tonumber(e.itemid) or 0) > 0) then
            local name = ItemName(set, e)
            imgui.Text(name)
            if (imgui.IsItemHovered()) then ItemTip(set, e, name) end
        else imgui.TextDisabled('-') end
    end
    imgui.EndTable()
end

local function DrawBazaar(ch)
    local set = ch.bazaar
    if (set == nil) then imgui.TextDisabled(ch.bazaarErr or 'Loading...'); return end
    local rows = type(set.rows) == 'table' and set.rows or {}
    if (#rows == 0) then imgui.TextDisabled('Nothing in their bazaar.'); return end
    if (not imgui.BeginTable('##ccbazaar', 3, TABLE)) then return end
    for _, l in ipairs({ 'Item', 'Qty', 'Price' }) do imgui.TableSetupColumn(l) end
    imgui.TableHeadersRow()
    for _, e in ipairs(rows) do
        imgui.TableNextRow()
        local name = ItemName(set, e)
        imgui.TableSetColumnIndex(0); imgui.Text(name)
        if (imgui.IsItemHovered()) then ItemTip(set, e, name) end
        imgui.TableSetColumnIndex(1); imgui.Text(tostring(tonumber(e.quantity) or 1))
        imgui.TableSetColumnIndex(2); imgui.Text(Comma(e.bazaar) .. ' gil')
    end
    imgui.EndTable()
end

local function DrawDetails()
    local name = V.sel
    local ch = name and V.chars[name] or nil
    if (ch == nil) then imgui.TextDisabled('Click a name to see their details.'); return end
    if (ch.info == nil) then
        if (ch.err ~= nil) then
            imgui.TextColored(ORANGE, ch.err)
            if (ch.failed and imgui.SmallButton('Try again##cctry')) then Select(name, true) end
        else imgui.TextDisabled('Loading ' .. name .. '...') end
        return
    end
    local d = ch.info
    imgui.TextColored(GOLD, Str(d.name) or name)
    imgui.SameLine()
    if (Online(d.online)) then imgui.TextColored(GREEN, 'Online') else imgui.TextDisabled('Offline') end
    imgui.SameLine()
    if (ch.busy > 0) then imgui.TextDisabled('Loading...')
    elseif (os.clock() - ch.at >= AGAIN) then
        if (imgui.SmallButton('Refresh##ccref')) then Select(name, true) end
    else imgui.TextDisabled('Up to date') end

    imgui.Text(Str(d.jobString) or 'No job shown')
    local place = {}
    place[#place + 1] = NATION[tonumber(d.nation) or -1]
    place[#place + 1] = Str(d.rank)
    if (#place > 0) then imgui.Text(table.concat(place, ', ')) end
    if (Str(d.lsname)) then imgui.TextDisabled('Linkshell:'); imgui.SameLine(); imgui.TextColored(BLUE, d.lsname) end
    if (tonumber(d.mentor) == 1) then imgui.TextColored(GREEN, 'Mentor') end
    if (Str(d.seacom_message)) then
        imgui.TextDisabled('Search comment:')
        imgui.PushTextWrapPos(0)
        imgui.Text(d.seacom_message)
        imgui.PopTextWrapPos()
    end
    imgui.Separator()
    imgui.TextDisabled('Jobs')
    DrawJobs(d.jobs)
    imgui.Spacing()
    imgui.TextDisabled('Gear')
    DrawGear(ch)
    imgui.Spacing()
    imgui.TextDisabled('Bazaar')
    DrawBazaar(ch)
end

local function Draw()
    imgui.Text('Name:'); imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(180))
    if (imgui.InputText('##ccname', V.text, 16, ImGuiInputTextFlags_EnterReturnsTrue or 32)) then Search(V.text[1]) end
    imgui.SameLine()
    if (imgui.Button('Search##ccgo')) then Search(V.text[1]) end
    imgui.SameLine()
    if (imgui.Button('My target##cctgt')) then
        local n = TargetName()
        if (n ~= nil) then Search(n) else V.status = 'Target a player first.' end
    end
    imgui.SameLine()
    if (imgui.Button('Me##ccme')) then Search(C.PlayerName()) end
    if (V.status ~= nil) then imgui.TextDisabled(V.status)
    elseif (V.total == nil) then imgui.TextDisabled('Look up any player on horizonxi.com. Part of a name works too.')
    elseif (V.total == 0) then imgui.TextDisabled('No character found.')
    elseif (V.total > #V.rows) then imgui.TextDisabled(string.format('%d found, the first %d shown. Type more letters to narrow it down.', V.total, #V.rows))
    else imgui.TextDisabled(V.total .. ' found') end

    local avail = imgui.GetContentRegionAvail()
    local aw = (type(avail) == 'table') and (avail.x or avail[1]) or avail or 600
    -- EndChild must run even when a row fails.
    info.BeginChild('##cclist', { math.floor(aw * 0.38), -4 }, true)
    local ok, err = pcall(function()
        for _, c in ipairs(V.rows) do
            local on = Online(c.isOnline)
            if (on) then imgui.PushStyleColor(ImGuiCol_Text, GREEN) end
            local hit = imgui.Selectable(c.charname .. '  ' .. (Str(c.jobString) or '') .. '##cc' .. c.charname, V.sel == c.charname)
            if (on) then imgui.PopStyleColor(1) end
            if (hit) then Select(c.charname) end
            if (imgui.IsItemHovered()) then
                Tip(table.concat({ on and 'Online' or 'Offline', Str(c.rank) or '', Str(c.lsname) or 'No linkshell' }, '\n'))
            end
        end
    end)
    imgui.EndChild()
    imgui.SameLine()
    info.BeginChild('##ccdetail', { 0, -4 }, true)
    local ok2, err2 = pcall(DrawDetails)
    imgui.EndChild()
    if (not ok) then error(err, 0) end
    if (not ok2) then error(err2, 0) end
end

function M.present()
    if (job ~= nil or #queue > 0) then Poll() end
end

-- /charcheck [name]: a name, or your target when there is none.
function M.command(cmd, args)
    if (cmd ~= 'charcheck') then return false end
    if (not info.settings.Tab(TAB)) then ctx.say('The ' .. TAB .. ' tab is turned off.'); return true end
    local name = args[2] or TargetName()
    ctx.showWindow(TAB)
    if (name ~= nil) then Search(name) end
    return true
end

function M.unload()
    if (job ~= nil and job.handle ~= nil) then
        ffi.C.IMCC_TerminateProcess(job.handle, 1)
        ffi.C.IMCC_CloseHandle(job.handle)
    end
    job, queue = nil, {}
end

M.tabs = { { name = TAB, draw = Draw } }
return M
end
