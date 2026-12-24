-- InfoManager: Delivery Box tab (the dboxtracker addon, brought in as a tab; user's ask, Dec 24).
-- Counts the items you pick (Tracked items) as you take them out of your delivery box, by the player
-- who sent them. Counts are saved per character, can be edited by hand, shared with another player as
-- a sync code (the same codes dboxtracker makes) and posted to Discord through a webhook.
--   * Only reads the delivery box packets the server already sends (0x04B); nothing is automated.
--   * Files: config\addons\infomanager\<character>\dbox.lua (options, webhook) and dbox_data.lua
--     (counts), saved by Ashita's settings library like dboxtracker's own; dbox_exports,
--     dbox_imports and dbox_tmp (Discord upload) sit next to the other InfoManager files.
--   * The first time a character is seen, its dboxtracker counts, options and Discord message ids are
--     copied over. dboxtracker's own files are only read, never changed.
--   * The webhook is never part of Settings > Sync settings.
return function(info, ctx)
local imgui    = require('imgui')
local chat     = require('chat')
local settings = require('settings')
local json     = require('json')
local ffi      = require('ffi')
local struct   = require('struct')
local C = info.C
local M = {}

local TAB = 'Delivery Box'
local CFG, DATA = 'dbox', 'dbox_data' -- settings library aliases (= file names)

local default_settings = T{
    webhook_url  = '',     -- https://discord.com/api/webhooks/<id>/<token>
    auto_upload  = true,   -- Upload automatically after items are collected.
    upload_delay = 10,     -- Seconds to wait after the last pickup before uploading (batches pickups).
    edit_message = true,   -- true = keep editing the same Discord messages; false = post new ones each upload.
    curl_path    = '',     -- Leave empty to use the curl.exe that ships with Windows 10/11.
}
local default_data = T{
    senders             = T{},   -- [sender] = { total = n, items = { [lowercase item name] = { name = '', count = n } } }
    history             = T{},   -- newest first: { t = time, sender = '', name = '', count = n, note = '' }
    tracked             = T{},   -- [lowercase item name] = display name. Only these items are counted.
    discord_message_ids = T{},   -- Ids of the posted summary messages, one per page, in order.
    discord_message_id  = '',    -- Old single-message id from dboxtracker v1.5 and earlier (moved into the list).
    imported            = false, -- dboxtracker's counts were looked at once already.
}

local HISTORY_MAX = 200

local dbt = {
    settings = settings.load(default_settings, CFG),
    data     = settings.load(default_data, DATA),
    slots    = {},      -- Incoming delivery box slot cache: [0..7] = { id, count, sender }
    filter   = { '' },
    url_buf  = { '' },
    track_buf  = { '' },
    man_sender = { '' },
    man_item   = { '' },
    man_count  = { 1 },
    share      = nil,   -- { sender, name, count } of the row being shared
    share_req  = false,
    share_mode = { 0 },
    share_tell = { '' },
    confirm_reset = false,
    check_import  = true, -- look for dboxtracker's counts on the next frame

    -- Sync state
    sync_buf     = { '' },
    sync_pending = nil,
    sync_mode    = 'max',
    sync_status  = '',

    -- Upload state
    dirty        = false,
    last_change  = 0,
    next_allowed = 0,
    job          = nil,
    last_status  = 'Idle',
    last_poll    = 0,
}
dbt.url_buf[1] = dbt.settings.webhook_url

local function SaveCfg() settings.save(CFG) end
local function SaveData() settings.save(DATA) end
local function On() return info.settings == nil or info.settings.Tab(TAB) end

-- The settings library swaps both files when another character logs in.
settings.register(CFG, 'dbox_settings_update', function (s)
    if (s ~= nil) then dbt.settings = s end
    dbt.url_buf[1] = dbt.settings.webhook_url
end)

local migrate_data -- defined below

settings.register(DATA, 'dbox_data_update', function (s)
    if (s ~= nil) then dbt.data = s end
    dbt.slots = {}
    dbt.last_pickup = nil
    dbt.dirty = false  -- A pending upload belonged to the previous character.
    dbt.share, dbt.sync_pending, dbt.sync_status, dbt.confirm_reset = nil, nil, '', false
    dbt.check_import = true
    migrate_data()
end)

local function msg(text) ctx.say(text) end
local function err(text) print(chat.header('InfoManager'):append(chat.error(text))) end

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------
local function item_name(id)
    if (id == 0xFFFF) then return 'Gil' end
    local ok, res = pcall(function ()
        return AshitaCore:GetResourceManager():GetItemById(id)
    end)
    if (ok and res ~= nil and res.Name ~= nil and res.Name[1] ~= nil and res.Name[1] ~= '') then
        return res.Name[1]
    end
    return ('Item #%d'):fmt(id)
end

local function cstr(data, offset, len)
    local s = data:sub(offset + 1, offset + len)
    local z = s:find('\0', 1, true)
    if (z ~= nil) then s = s:sub(1, z - 1) end
    return s
end

local WEBHOOK_HOSTS = { 'discord.com', 'ptb.discord.com', 'canary.discord.com', 'discordapp.com' }

local function valid_webhook(url)
    if (type(url) ~= 'string') then return false end
    local host, rest = url:match('^https://([%w%.]+)/api/(.+)$')
    if (host == nil) then return false end
    local known = false
    for _, h in ipairs(WEBHOOK_HOSTS) do
        if (host == h) then known = true; break end
    end
    return known and (rest:match('^webhooks/%d+/[%w_%-]+$') ~= nil or rest:match('^v%d+/webhooks/%d+/[%w_%-]+$') ~= nil)
end

-- Trims a pasted webhook URL and drops any ?query or trailing slash.
local function clean_webhook(url)
    url = tostring(url or ''):gsub('^%s+', ''):gsub('%s+$', ''):gsub('%?.*$', ''):gsub('/+$', '')
    return url
end

-- Stores a new webhook URL. Returns false when it is not a Discord webhook.
local set_webhook -- defined after settings helpers below

local function mark_dirty()
    dbt.dirty = true
    dbt.last_change = os.clock()
end

----------------------------------------------------------------------------------------------------
-- Tracked item list and counts
--
-- Counts are keyed by the lowercase item name, so "/dbt add insect wings" and the real
-- "Insect Wings" pickup land on the same entry.
----------------------------------------------------------------------------------------------------
local function trim(s)
    return (tostring(s or ''):gsub('^%s+', ''):gsub('%s+$', ''))
end

local function norm(name)
    return trim(name):lower()
end

local function lookup_item(name)
    local ok, res = pcall(function ()
        local rm = AshitaCore:GetResourceManager()
        return rm:GetItemByName(name, 0) or rm:GetItemByName(name, 2)
    end)
    if (ok and res ~= nil and res.Name ~= nil and res.Name[1] ~= nil and res.Name[1] ~= '') then
        return res.Name[1]
    end
    return nil
end

-- Returns the game's spelling of an item name, or nil when no item has that name.
-- The lookup is case sensitive, so "insect wings" is also tried as "Insect Wings".
local function canonical_name(name)
    local titled = name:lower():gsub('(%a)([%w\']*)', function (a, b) return a:upper() .. b end)
    return lookup_item(name) or lookup_item(titled)
end

-- Finds the saved spelling of a player name, ignoring case ("zed" finds "Zed").
local function find_sender(name)
    name = trim(name)
    if (dbt.data.senders[name] ~= nil) then return name end
    local low = name:lower()
    for key in pairs(dbt.data.senders) do
        if (key:lower() == low) then return key end
    end
    return name
end

local function is_tracked(name)
    return dbt.data.tracked[norm(name)] ~= nil
end

local function recalc(s)
    local total = 0
    for _, it in pairs(s.items) do total = total + it.count end
    s.total = total
    return total
end

-- Older saves keyed items by id; move them to name keys.
migrate_data = function ()
    if (dbt.data.tracked == nil) then dbt.data.tracked = T{} end
    for _, s in pairs(dbt.data.senders) do
        local moved = T{}
        for key, it in pairs(s.items) do
            local k = norm(it.name ~= nil and it.name or key)
            if (moved[k] == nil) then
                moved[k] = T{ name = it.name or key, count = 0 }
            end
            moved[k].count = moved[k].count + (it.count or 0)
        end
        s.items = moved
        recalc(s)
    end
end
migrate_data()

local function add_history(sender, name, count, note)
    table.insert(dbt.data.history, 1, T{ t = os.time(), sender = sender, name = name, count = count, note = note or '' })
    while (#dbt.data.history > HISTORY_MAX) do
        table.remove(dbt.data.history)
    end
end

local function changed()
    SaveData()
    if (dbt.settings.auto_upload) then
        mark_dirty()
    end
end

set_webhook = function (url)
    url = clean_webhook(url)
    if (url ~= '' and not valid_webhook(url)) then return false end
    if (url ~= dbt.settings.webhook_url) then
        -- A different webhook (or channel) needs a new summary message.
        dbt.settings.webhook_url = url
        dbt.data.discord_message_ids = T{}
        dbt.data.discord_message_id  = ''
        SaveCfg()
        SaveData()
    end
    dbt.url_buf[1] = url
    return true
end

-- Adds delta (can be negative) to a sender's count of an item. Entries that reach 0 are removed.
local function adjust(sender, name, delta)
    sender = find_sender(sender)
    if (sender == '') then sender = 'Unknown' end
    local key = norm(name)
    if (key == '' or delta == 0) then return end

    local s = dbt.data.senders[sender]
    if (s == nil) then
        if (delta < 0) then return end
        s = T{ total = 0, items = T{} }
        dbt.data.senders[sender] = s
    end
    local it = s.items[key]
    if (it == nil) then
        if (delta < 0) then return end
        it = T{ name = dbt.data.tracked[key] or trim(name), count = 0 }
        s.items[key] = it
    end
    it.count = it.count + delta
    if (it.count <= 0) then s.items[key] = nil end
    if (recalc(s) <= 0) then dbt.data.senders[sender] = nil end
end

-- Deletes one sender/item entry completely.
local function remove_entry(sender, name)
    sender = find_sender(sender)
    local s = dbt.data.senders[sender]
    if (s == nil or s.items[norm(name)] == nil) then return false end
    s.items[norm(name)] = nil
    if (recalc(s) <= 0) then dbt.data.senders[sender] = nil end
    return true
end

-- Current count for a sender/item, 0 when there is none.
local function count_of(sender, name)
    local s = dbt.data.senders[find_sender(sender)]
    local it = s and s.items[norm(name)]
    return it and it.count or 0
end

local function track(name)
    local key = norm(name)
    if (key == '') then return end
    if (dbt.data.tracked[key] ~= nil) then
        msg(('Already tracking %s.'):fmt(dbt.data.tracked[key]))
        return
    end
    local real = canonical_name(trim(name))
    dbt.data.tracked[key] = real or trim(name)
    changed()
    if (real ~= nil) then
        msg(('Now tracking %s.'):fmt(real))
    else
        msg(('Now tracking %s. (No item with that exact name was found, so check the spelling.)'):fmt(trim(name)))
    end
end

local function untrack(name)
    local key = norm(name)
    local shown = dbt.data.tracked[key]
    if (shown == nil) then
        err(('%s is not being tracked.'):fmt(trim(name)))
        return
    end
    dbt.data.tracked[key] = nil
    changed()
    msg(('Stopped tracking %s. Its rows stay greyed out in the window until you click x.'):fmt(shown))
end

----------------------------------------------------------------------------------------------------
-- Recording
----------------------------------------------------------------------------------------------------
local function record(sender, id, count)
    if (sender == nil or sender == '') then sender = 'Unknown' end
    if (count == nil or count < 1) then count = 1 end

    local name = item_name(id)
    if (not is_tracked(name)) then return end
    dbt.data.tracked[norm(name)] = name -- Fix up the spelling of names typed in lower case.

    adjust(sender, name, count)
    add_history(sender, name, count)
    dbt.last_pickup = os.time()
    changed()
    msg(('Collected %s x%d from %s.'):fmt(name, count, sender))
end

----------------------------------------------------------------------------------------------------
-- Packet: 0x004B GP_SERV_COMMAND_PBX_RESULT (delivery box results from the server)
--
--  0x04 u8  Command     (0x01 Work, 0x06 Recv, 0x07 Confirm, 0x08 Accept, 0x09 Reject,
--                        0x0A Get, 0x0B Clear, 0x0F Close)
--  0x05 i8  BoxNo       (1 = incoming/delivery box, 2 = outgoing/send box)
--  0x06 i8  PostWorkNo  (slot 0..7)
--  0x0C i8  Result      (1 = success)
--  0x14 c16 From        (sender name; filled when the box lists its items, blank on Get)
--  0x30 u16 ItemNo
--  0x38 u32 Stack       (quantity)
----------------------------------------------------------------------------------------------------
local function OnBoxPacket(data)
    if (type(data) ~= 'string' or #data < 0x14) then return end

    local cmd    = struct.unpack('B', data, 0x04 + 1)
    local box    = struct.unpack('b', data, 0x05 + 1)
    local slot   = struct.unpack('b', data, 0x06 + 1)
    local result = struct.unpack('b', data, 0x0C + 1)

    if (cmd == 0x0F) then
        dbt.slots = {}
        return
    end

    -- Only the incoming (delivery) box matters; taking back your own unsent items is ignored.
    if (box ~= 1 or result ~= 1 or slot < 0 or slot > 7) then return end

    local full   = #data >= 0x3C
    local sender = full and cstr(data, 0x14, 16) or ''
    local id     = full and struct.unpack('H', data, 0x30 + 1) or 0
    local count  = full and struct.unpack('I', data, 0x38 + 1) or 0

    if (cmd == 0x0A) then
        -- Item taken from the box. The server leaves the sender blank here, so use the cache.
        local cached = dbt.slots[slot]
        if (id == 0 and cached ~= nil) then id = cached.id end
        if (count == 0 and cached ~= nil) then count = cached.count end
        if (sender == '' and cached ~= nil and cached.id == id) then sender = cached.sender end
        dbt.slots[slot] = nil
        if (id ~= 0) then
            record(sender, id, count)
        end
        return
    end

    if (cmd == 0x09 or cmd == 0x0B) then
        -- Returned to sender or discarded: not collected, forget the slot.
        dbt.slots[slot] = nil
        return
    end

    -- Any other successful incoming-box packet describes what sits in a slot.
    if (full) then
        if (id ~= 0 and sender ~= '') then
            dbt.slots[slot] = { id = id, count = count, sender = sender }
        elseif (cmd == 0x01 and id == 0) then
            dbt.slots[slot] = nil
        end
    end
end

----------------------------------------------------------------------------------------------------
-- Discord upload (runs curl.exe in the background with no console window)
----------------------------------------------------------------------------------------------------
pcall(ffi.cdef, [[
    typedef struct {
        uint32_t cb; void* lpReserved; void* lpDesktop; void* lpTitle;
        uint32_t dwX; uint32_t dwY; uint32_t dwXSize; uint32_t dwYSize;
        uint32_t dwXCountChars; uint32_t dwYCountChars; uint32_t dwFillAttribute; uint32_t dwFlags;
        uint16_t wShowWindow; uint16_t cbReserved2; void* lpReserved2;
        void* hStdInput; void* hStdOutput; void* hStdError;
    } DBT_STARTUPINFOA;
    typedef struct { void* hProcess; void* hThread; uint32_t dwProcessId; uint32_t dwThreadId; } DBT_PROCESS_INFORMATION;
    int __stdcall DBT_CreateProcessA(const char*, char*, void*, void*, int, uint32_t, void*, const char*, DBT_STARTUPINFOA*, DBT_PROCESS_INFORMATION*) __asm__("CreateProcessA");
    uint32_t __stdcall DBT_WaitForSingleObject(void*, uint32_t) __asm__("WaitForSingleObject");
    int __stdcall DBT_TerminateProcess(void*, uint32_t) __asm__("TerminateProcess");
    int __stdcall DBT_CloseHandle(void*) __asm__("CloseHandle");
]]);

local CREATE_NO_WINDOW = 0x08000000
local WAIT_OBJECT_0    = 0
local JOB_TIMEOUT      = 30

local function work_dir()
    local dir = C.Path('dbox_tmp') .. '\\'
    if (not ashita.fs.exists(dir)) then
        ashita.fs.create_dir(dir)
    end
    return dir
end

local function curl_exe()
    if (dbt.settings.curl_path ~= nil and dbt.settings.curl_path ~= '') then
        return dbt.settings.curl_path
    end
    return ('%s\\System32\\curl.exe'):fmt(os.getenv('SystemRoot') or 'C:\\Windows')
end

local function write_file(path, text)
    local f = io.open(path, 'wb')
    if (f == nil) then return false end
    f:write(text)
    f:close()
    return true
end

local function read_file(path)
    local f = io.open(path, 'rb')
    if (f == nil) then return nil end
    local s = f:read('*a')
    f:close()
    return s
end

local function player_name()
    local ok, name = pcall(function ()
        return AshitaCore:GetMemoryManager():GetParty():GetMemberName(0)
    end)
    if (ok and name ~= nil and name ~= '') then return name end
    return 'Unknown'
end

-- Senders with their tracked items only (untracked counts stay saved but hidden).
-- With include_untracked, senders/items no longer tracked are listed too (the window greys them out).
local function sorted_senders(include_untracked)
    local list = {}
    for name, s in pairs(dbt.data.senders) do
        local items = {}
        local total = 0
        local any = false
        for key, it in pairs(s.items) do
            if (dbt.data.tracked[key] ~= nil) then
                items[key] = it
                total = total + it.count
                any = true
            elseif (include_untracked) then
                items[key] = it
                any = true
            end
        end
        if (any and (total > 0 or include_untracked)) then
            list[#list + 1] = { name = name, total = total, items = items }
        end
    end
    table.sort(list, function (a, b)
        if (a.total ~= b.total) then return a.total > b.total end
        return a.name < b.name
    end)
    return list
end

local function sorted_items(items)
    local list = {}
    for key, it in pairs(items) do
        list[#list + 1] = { key = key, name = dbt.data.tracked[key] or it.name, count = it.count, tracked = dbt.data.tracked[key] ~= nil }
    end
    table.sort(list, function (a, b)
        if (a.count ~= b.count) then return a.count > b.count end
        return a.name < b.name
    end)
    return list
end

-- Discord limits: 4096 characters per embed description and 6000 per message, so long lists
-- are split into pages, one message per page.
local PAGE_LIMIT = 3800
local OP_GAP     = 1.0   -- Seconds between webhook requests (Discord allows about 5 every 2 seconds).

-- Message ids of the posted summary pages, in order. Older versions stored one id.
-- The settings library merges in the defaults, so a v1.5 file loads with an empty id list plus
-- the old single id; move that id into the list whenever the list is empty.
local function message_ids()
    local ids = dbt.data.discord_message_ids
    if (type(ids) ~= 'table') then
        ids = T{}
        dbt.data.discord_message_ids = ids
    end
    local old = dbt.data.discord_message_id
    if (#ids == 0 and type(old) == 'string' and old:match('^%d+$')) then
        ids[1] = old
    end
    dbt.data.discord_message_id = ''
    return ids
end

-- Builds the summary as a list of JSON payloads, one per Discord message.
-- Layout: each tracked item with its full player count and total, then its top 10 senders:
--   **Insect Wing** · 223 players · 12,345 total
--   🥇 Derpie 1,922
--   🥈 Rubix 1,709
--   🥉 Trent 900
--   4. Keldroth 524 ... 10. <name> <count>
local function group(n)
    local s = tostring(n)
    while true do
        local k
        s, k = s:gsub('^(%d+)(%d%d%d)', '%1,%2')
        if (k == 0) then return s end
    end
end

local TOP_N  = 10
local MEDALS = { '🥇', '🥈', '🥉' }
local FULL_LIST_NAME = 'delivery-box-full-list.txt'

-- Plain text list of every player for every tracked item. It is posted as its own message after the
-- summary, because Discord shows a message's file above its embed.
local function build_full_list(list, who)
    local out = { ('Delivery box: %s (updated %s)'):fmt(who, os.date('%Y-%m-%d %H:%M')) }
    for _, entry in ipairs(list) do
        out[#out + 1] = ''
        out[#out + 1] = ('%s - %d player%s - %s total'):fmt(entry.name, #entry.players,
            #entry.players == 1 and '' or 's', group(entry.total))
        for rank, p in ipairs(entry.players) do
            out[#out + 1] = ('%4d. %-16s %s'):fmt(rank, p.name, group(p.count))
        end
    end
    return table.concat(out, '\r\n') .. '\r\n'
end

local function build_pages()
    -- Collect players per tracked item.
    local items = {}
    local grand = 0
    for _, s in ipairs(sorted_senders()) do
        for key, it in pairs(s.items) do
            local entry = items[key]
            if (entry == nil) then
                entry = { name = dbt.data.tracked[key] or it.name, total = 0, players = {} }
                items[key] = entry
            end
            entry.total = entry.total + it.count
            entry.players[#entry.players + 1] = { name = s.name, count = it.count }
            grand = grand + it.count
        end
    end
    local list = {}
    for _, entry in pairs(items) do
        table.sort(entry.players, function (a, b)
            if (a.count ~= b.count) then return a.count > b.count end
            return a.name < b.name
        end)
        list[#list + 1] = entry
    end
    table.sort(list, function (a, b) return a.name < b.name end)

    -- Fill pages, starting a new one when the next player would not fit.
    local pages, cur, used = {}, {}, 0
    local function add(text)
        cur[#cur + 1] = text
        used = used + #text
    end
    local function flush()
        if (#cur > 0) then pages[#pages + 1] = table.concat(cur) end
        cur, used = {}, 0
    end
    for _, entry in ipairs(list) do
        local header = ('**%s** · %d player%s · %s total\n'):fmt(entry.name, #entry.players,
            #entry.players == 1 and '' or 's', group(entry.total))
        if (used > 0 and used + #header + 40 > PAGE_LIMIT) then flush() end
        if (used > 0) then add('\n\n') end
        add(header)
        for rank = 1, math.min(TOP_N, #entry.players) do
            local p = entry.players[rank]
            -- "4\." keeps Discord from turning the line into a renumbered list.
            local text = ('%s %s %s'):fmt(MEDALS[rank] or (tostring(rank) .. '\\.'), p.name, group(p.count))
            if (used + #text + 1 > PAGE_LIMIT) then
                flush()
                add(('**%s** (continued)\n'):fmt(entry.name))
            elseif (rank > 1) then
                add('\n')
            end
            add(text)
        end
    end
    flush()
    if (#pages == 0) then pages[1] = '*Nothing collected yet.*' end

    local name = player_name()
    local full = (#list > 0) and build_full_list(list, name) or nil
    local out  = {}
    for i, desc in ipairs(pages) do
        local title = ('Delivery box: %s'):fmt(name)
        if (#pages > 1) then title = ('%s (%d/%d)'):fmt(title, i, #pages) end
        local footer = ('Total items collected: %s'):fmt(group(grand))
        local message = {
            username = 'Delivery Box Tracker',
            embeds = {
                {
                    title       = title,
                    description = desc,
                    color       = 0x3BA55C,
                    footer      = { text = footer },
                    timestamp   = os.date('!%Y-%m-%dT%H:%M:%SZ'),
                },
            },
            allowed_mentions = { parse = {} },
        }
        -- An empty list removes any file a summary page had (v1.8 attached it to page 1).
        message.attachments = {}
        if (full ~= nil and i == #pages) then
            message.embeds[1].footer.text = footer .. ' · Every player is in the file below'
        end
        out[i] = json.encode(message)
    end

    -- The full list goes last, as its own message, so it sits below the summary in the channel.
    -- Listing only the new file makes Discord drop the previous upload's file when editing.
    local file_page = nil
    if (full ~= nil) then
        out[#out + 1] = json.encode({
            username = 'Delivery Box Tracker',
            content  = '📄 Full list of every player',
            embeds   = {},
            attachments = { { id = 0, filename = FULL_LIST_NAME } },
            allowed_mentions = { parse = {} },
        })
        file_page = #out
    end
    return out, full, file_page
end

-- Runs one webhook request with curl.exe in the background. Returns true when curl started.
local function run_curl(method, target, payload, attachment)
    local curl = curl_exe()
    if (not ashita.fs.exists(curl)) then
        dbt.last_status = 'curl.exe not found: ' .. curl
        err(dbt.last_status)
        return false
    end

    local dir  = work_dir()
    local hdr  = dir .. 'headers.txt'
    local body = dir .. 'response.json'
    os.remove(hdr)
    os.remove(body)

    local data = ''
    if (payload ~= nil) then
        local file = dir .. 'payload.json'
        if (not write_file(file, payload)) then
            dbt.last_status = 'Could not write ' .. file
            err(dbt.last_status)
            return false
        end
        if (attachment ~= nil) then
            -- Multipart upload: the message JSON plus the full list file.
            local list = dir .. FULL_LIST_NAME
            if (not write_file(list, attachment)) then
                dbt.last_status = 'Could not write ' .. list
                err(dbt.last_status)
                return false
            end
            data = (' -F "payload_json=<%s;type=application/json" -F "files[0]=@%s;filename=%s;type=text/plain"'):fmt(file, list, FULL_LIST_NAME)
        else
            data = (' -H "Content-Type: application/json" --data-binary "@%s"'):fmt(file)
        end
    end

    local cmdline = ('"%s" -s -S --max-time 25 -X %s%s -D "%s" -o "%s" "%s"'):fmt(curl, method, data, hdr, body, target)
    local si = ffi.new('DBT_STARTUPINFOA')
    si.cb = ffi.sizeof(si)
    local pi  = ffi.new('DBT_PROCESS_INFORMATION')
    local buf = ffi.new('char[?]', #cmdline + 1, cmdline)
    if (ffi.C.DBT_CreateProcessA(nil, buf, nil, nil, 0, CREATE_NO_WINDOW, nil, nil, si, pi) == 0) then
        dbt.last_status = 'Could not start curl.exe'
        err(dbt.last_status)
        return false
    end
    ffi.C.DBT_CloseHandle(pi.hThread)

    local job = dbt.job
    job.handle, job.started, job.hdr, job.body = pi.hProcess, os.clock(), hdr, body
    return true
end

--[[
* Starts an upload. Each page edits the message already posted for it (PATCH), or posts a new
* message (POST) when there is none yet. Pages left over from a longer list are deleted.
* With force_new, or when editing is turned off, every page is posted fresh; with force_new the
* old pages are deleted afterwards so no stale copies are left behind.
--]]
local function start_upload(force_new)
    if (dbt.job ~= nil) then
        dbt.dirty = true
        return
    end

    local url = dbt.settings.webhook_url
    if (not valid_webhook(url)) then
        dbt.last_status = 'No valid webhook URL set'
        dbt.dirty = false
        return
    end

    local pages, full, file_page = build_pages()
    local old   = message_ids()
    local edit  = dbt.settings.edit_message and not force_new
    local ops   = {}

    for i = 1, #pages do
        if (edit and old[i] ~= nil) then
            ops[#ops + 1] = { method = 'PATCH', page = i, mid = old[i] }
        else
            ops[#ops + 1] = { method = 'POST', page = i }
        end
    end
    -- Extra pages from before: delete them when editing (the list got shorter) or when replacing.
    if (edit or force_new) then
        for i = (edit and #pages + 1 or 1), #old do
            ops[#ops + 1] = { method = 'DELETE', mid = old[i] }
        end
    end

    dbt.dirty = false
    dbt.job = {
        url     = url,
        pages   = pages,
        full    = full,       -- Full list text, sent with the last message.
        file_page = file_page,
        ops     = ops,
        index   = 0,
        ids     = {},     -- New page -> message id list being built.
        data    = dbt.data,
        wait_until = 0,
    }
    for i = 1, #pages do
        if (edit and old[i] ~= nil) then dbt.job.ids[i] = old[i] end
    end
    dbt.last_status = ('Uploading %d message(s)...'):fmt(#pages)
end

-- Saves the page ids collected so far (called as each page lands, so a failure keeps them).
local function save_ids(job)
    local ids = T{}
    for i = 1, #job.pages do
        if (job.ids[i] ~= nil) then ids[#ids + 1] = job.ids[i]; else break end
    end
    -- Keep ids of old pages that have not been deleted yet, so they are cleaned up next time.
    for _, op in ipairs(job.ops) do
        if (op.method == 'DELETE' and not op.done) then ids[#ids + 1] = op.mid end
    end
    dbt.data.discord_message_ids = ids
    dbt.data.discord_message_id  = ''
    SaveData()
end

local function end_job(status_text, failed)
    dbt.job = nil
    dbt.next_allowed = os.clock() + 3
    dbt.last_status = status_text
    if (failed) then err(status_text) end
end

local function next_op()
    local job = dbt.job
    job.index = job.index + 1
    local op = job.ops[job.index]
    if (op == nil) then
        end_job(('Uploaded %d message(s) at %s'):fmt(#job.pages, os.date('%H:%M:%S')))
        return
    end

    local target, payload
    local attachment = (op.page ~= nil and op.page == job.file_page) and job.full or nil
    if (op.method == 'POST') then
        target, payload = job.url .. '?wait=true', job.pages[op.page]
    elseif (op.method == 'PATCH') then
        target, payload = ('%s/messages/%s'):fmt(job.url, op.mid), job.pages[op.page]
    else
        target = ('%s/messages/%s'):fmt(job.url, op.mid)
    end
    if (not run_curl(op.method, target, payload, attachment)) then
        end_job(dbt.last_status, false)
    end
end

local function finish_op(status, body)
    local job = dbt.job
    local op  = job.ops[job.index]
    job.handle = nil
    job.wait_until = os.clock() + OP_GAP

    -- The character changed while uploading: stop, the rest belongs to the previous character.
    if (job.data ~= dbt.data) then
        dbt.job = nil
        return
    end

    if (status == 429) then
        job.index = job.index - 1   -- Retry the same request.
        job.wait_until = os.clock() + 5
        dbt.last_status = 'Rate limited by Discord, retrying shortly'
        return
    end

    if (op.method == 'DELETE') then
        -- 404 means it was already deleted by hand, which is fine.
        op.done = true
        save_ids(job)
        return
    end

    if (status == 404 and op.method == 'PATCH') then
        -- That page was deleted in Discord. Post it and every later page again so they stay in order,
        -- and delete the later pages that still exist.
        local redo = {}
        for i = op.page, #job.pages do
            redo[#redo + 1] = { method = 'POST', page = i }
        end
        for i = op.page + 1, #job.pages do
            if (job.ids[i] ~= nil) then redo[#redo + 1] = { method = 'DELETE', mid = job.ids[i] } end
        end
        for i = job.index + 1, #job.ops do
            if (job.ops[i].method == 'DELETE') then redo[#redo + 1] = job.ops[i] end
        end
        for i = op.page, #job.pages do job.ids[i] = nil end
        job.ops = redo
        job.index = 0
        dbt.last_status = 'A summary page was missing, posting the pages again'
        return
    end

    if (status >= 200 and status < 300) then
        if (op.method == 'POST') then
            local ok, res = pcall(json.decode, body or '')
            if (ok and type(res) == 'table' and res.id ~= nil) then
                job.ids[op.page] = tostring(res.id)
            end
        end
        save_ids(job)
        return
    end

    save_ids(job)
    end_job(('Upload failed (HTTP %s)'):fmt(status == 0 and 'no response' or tostring(status)), true)
end

local function poll_job()
    local job = dbt.job
    if (job == nil) then return end

    if (job.handle == nil) then
        if (os.clock() >= job.wait_until) then next_op() end
        return
    end

    if (ffi.C.DBT_WaitForSingleObject(job.handle, 0) == WAIT_OBJECT_0) then
        ffi.C.DBT_CloseHandle(job.handle)
        local status = 0
        local headers = read_file(job.hdr) or ''
        for code in headers:gmatch('HTTP/[%d%.]+%s+(%d%d%d)') do
            status = tonumber(code)
        end
        finish_op(status, read_file(job.body))
    elseif (os.clock() - job.started > JOB_TIMEOUT) then
        ffi.C.DBT_TerminateProcess(job.handle, 1)
        ffi.C.DBT_CloseHandle(job.handle)
        finish_op(0, nil)
    end
end

----------------------------------------------------------------------------------------------------
-- Bringing over the counts of the separate dboxtracker addon
----------------------------------------------------------------------------------------------------
-- One of dboxtracker's files for the logged-in character, or nil.
local function old_file(name)
    local char = settings.settings_path():match('([^\\]+)\\*$')
    if (char == nil or char == 'defaults') then return nil end
    local path = ('%s\\config\\addons\\dboxtracker\\%s\\%s.lua'):fmt(AshitaCore:GetInstallPath(), char, name)
    if (not ashita.fs.exists(path)) then return nil end
    local ok, t = pcall(function () return loadfile(path)() end)
    return (ok and type(t) == 'table') and t or nil
end

local function import_old()
    local data, cfg = old_file('data'), old_file('settings')
    if (data == nil) then return false end
    for _, k in ipairs({ 'senders', 'history', 'tracked', 'discord_message_ids' }) do
        dbt.data[k] = (type(data[k]) == 'table') and data[k] or T{}
    end
    dbt.data.discord_message_id = data.discord_message_id or ''
    for k, v in pairs(default_settings) do
        if (cfg ~= nil and type(cfg[k]) == type(v)) then dbt.settings[k] = cfg[k] end
    end
    dbt.url_buf[1] = dbt.settings.webhook_url
    dbt.data.imported = true
    dbt.dirty = false
    migrate_data()
    SaveCfg()
    SaveData()
    return true
end

-- Is the separate addon counting too? It writes every pickup to its own file right away, so a pickup
-- there at the same time as ours means it is. (Ashita has no way to ask which addons are loaded.)
local other = { on = false }
local function check_other()
    if (dbt.last_pickup == nil) then return end
    local data = old_file('data')
    local h = data and data.history and data.history[1]
    other.on = h ~= nil and (tonumber(h.t) or 0) >= dbt.last_pickup - 2
    dbt.last_pickup = nil
end

local function counted()
    local players, items = 0, 0
    for _, s in pairs(dbt.data.senders) do players = players + 1; items = items + (s.total or 0) end
    return items, players
end

-- Once per character, and only while there is nothing here yet.
local function auto_import()
    if (dbt.data.imported or next(dbt.data.senders) ~= nil or next(dbt.data.tracked) ~= nil) then return end
    if (import_old()) then
        msg(('Delivery Box tab: brought over %d items from %d players from dboxtracker.'):fmt(counted()))
    end
end

----------------------------------------------------------------------------------------------------
-- The tab
----------------------------------------------------------------------------------------------------
local function matches(...)
    local f = dbt.filter[1]:lower()
    if (f == '') then return true end
    for _, v in ipairs({ ... }) do
        if (tostring(v):lower():find(f, 1, true)) then return true end
    end
    return false
end

-- Starts a table with sortable headers. Returns its sort state (for info.SortRows), or nil when it
-- isn't showing. stretch = the column that takes the room that is left.
local function begin_grid(id, sort_id, headers, stretch)
    C.HoverTable(id)
    local flags = bit.bor(ImGuiTableFlags_RowBg or 0, ImGuiTableFlags_Borders or 0, ImGuiTableFlags_Resizable or 0)
    if (not imgui.BeginTable(id, #headers, flags)) then return nil end
    for i, h in ipairs(headers) do
        imgui.TableSetupColumn(h, (i == stretch) and (ImGuiTableColumnFlags_WidthStretch or 0) or (ImGuiTableColumnFlags_WidthFixed or 0))
    end
    return info.SortHeader(sort_id, headers)
end

local function small_button(label) return imgui.SmallButton(label) end

local function draw_manual_entry()
    if (not imgui.CollapsingHeader('Manual entry##dbt_manual')) then return end

    imgui.PushItemWidth(150)
    imgui.InputText('Player##man_sender', dbt.man_sender, 32)
    imgui.InputText('Item##man_item', dbt.man_item, 64)
    if (imgui.InputInt('Count##man_count', dbt.man_count)) then
        if (dbt.man_count[1] < 1) then dbt.man_count[1] = 1 end
    end
    imgui.PopItemWidth()

    local sender = trim(dbt.man_sender[1])
    local item   = trim(dbt.man_item[1])
    local ready  = sender ~= '' and item ~= ''

    if (imgui.Button('Add##man_add') and ready) then
        if (not is_tracked(item)) then track(item) end
        adjust(sender, item, dbt.man_count[1])
        add_history(find_sender(sender), dbt.data.tracked[norm(item)] or item, dbt.man_count[1], 'manual add')
        changed()
    end
    imgui.SameLine()
    if (imgui.Button('Remove##man_remove') and ready) then
        local take = math.min(dbt.man_count[1], count_of(sender, item))
        if (take > 0) then
            adjust(sender, item, -take)
            add_history(find_sender(sender), dbt.data.tracked[norm(item)] or item, -take, 'manual remove')
            changed()
        else
            err(('%s has no %s recorded.'):fmt(sender, item))
        end
    end
    imgui.SameLine()
    imgui.TextDisabled('Remove takes away the count; use the x on a row to delete it.')
    imgui.Separator()
end

local UNTRACKED_TIP = 'No longer tracked: removed from your tracked list, so new pickups are not counted\nand it is left out of totals and Discord. Click x to delete this row,\nor /dbt add the item again to bring it back.'

local function tooltip(text)
    if (imgui.IsItemHovered(ImGuiHoveredFlags_AllowWhenDisabled or 0)) then imgui.SetTooltip(text) end
end

local function grey_text(text, tip)
    imgui.PushStyleColor(ImGuiCol_Text, { 0.5, 0.5, 0.5, 1.0 })
    imgui.Text(tostring(text))
    imgui.PopStyleColor()
    if (tip ~= nil) then tooltip(tip) end
end

local function begin_disabled(disabled)
    if (disabled and imgui.BeginDisabled ~= nil) then imgui.BeginDisabled(true); return true end
    return false
end
local BY_NAME  = function (it) return it.name end
local BY_COUNT = function (it) return it.count end

local function draw_by_sender()
    draw_manual_entry()

    local senders = sorted_senders(true)
    if (#senders == 0) then
        if (next(dbt.data.tracked) == nil) then
            imgui.TextWrapped('Nothing is being tracked yet. Use /dbt add "Item Name" or the Tracked items tab.')
        else
            imgui.TextWrapped('Nothing collected yet.')
        end
        return
    end

    for _, s in ipairs(senders) do
        local items = sorted_items(s.items)
        local show = matches(s.name)
        if (not show) then
            for _, it in ipairs(items) do
                if (matches(it.name)) then show = true; break end
            end
        end
        if (show and imgui.CollapsingHeader(('%s  (%d)##snd_%s'):fmt(s.name, s.total, s.name), ImGuiTreeNodeFlags_DefaultOpen or 0)) then
            local st = begin_grid('##dbitems_' .. s.name, 'dbox_sender', { 'Item', 'Count', '' }, 1)
            if (st ~= nil) then
                for _, it in ipairs(info.SortRows(items, st, { BY_NAME, BY_COUNT })) do
                    if (matches(s.name, it.name)) then
                        local id  = ('##%s_%s'):fmt(s.name, it.key)
                        local tip = (not it.tracked) and UNTRACKED_TIP or nil

                        imgui.TableNextRow()
                        imgui.TableSetColumnIndex(0)
                        if (it.tracked) then imgui.Text(it.name) else grey_text(it.name, tip) end
                        imgui.TableSetColumnIndex(1)
                        if (it.tracked) then imgui.Text(tostring(it.count)) else grey_text(it.count, tip) end
                        imgui.TableSetColumnIndex(2)

                        -- Order: -  +  share  x. Untracked rows only allow share and x.
                        local dis = begin_disabled(not it.tracked)
                        if (small_button('-' .. id) and it.tracked) then
                            adjust(s.name, it.key, -1)
                            add_history(s.name, it.name, -1, 'manual -')
                            changed()
                        end
                        tooltip(it.tracked and 'Subtract 1' or UNTRACKED_TIP)
                        imgui.SameLine()
                        if (small_button('+' .. id) and it.tracked) then
                            adjust(s.name, it.key, 1)
                            add_history(s.name, it.name, 1, 'manual +')
                            changed()
                        end
                        tooltip(it.tracked and 'Add 1' or UNTRACKED_TIP)
                        if (dis) then imgui.EndDisabled() end
                        imgui.SameLine()
                        if (small_button('>>' .. id)) then
                            dbt.share = { sender = s.name, name = it.name, count = it.count }
                            dbt.share_req = true
                        end
                        tooltip('Share in chat')
                        imgui.SameLine()
                        if (small_button('x' .. id)) then
                            if (remove_entry(s.name, it.key)) then
                                add_history(s.name, it.name, -it.count, 'entry removed')
                                changed()
                            end
                        end
                        tooltip('Delete this row')
                    end
                end
                imgui.EndTable()
            end
        end
    end
end

----------------------------------------------------------------------------------------------------
-- Share popup
----------------------------------------------------------------------------------------------------
local SHARE_MODES = {
    { label = 'Say',        cmd = '/s'  },
    { label = 'Tell',       cmd = '/t'  },
    { label = 'Party',      cmd = '/p'  },
    { label = 'Linkshell',  cmd = '/l'  },
    { label = 'Linkshell2', cmd = '/l2' },
    { label = 'Yell',       cmd = '/y'  },
    { label = 'Shout',      cmd = '/sh' },
}

local function chat_safe(text)
    -- Keep the shared line to plain printable text.
    return (tostring(text):gsub('[%c]', ''))
end

-- The server keeps at most 128 bytes of a chat or tell message (null included), so stay under that.
local CHAT_LIMIT  = 120
local CHAT_DELAY  = 1.5  -- Seconds between the parts of a split message, to stay clear of chat spam limits.

local function share_line(sh)
    return chat_safe(('Delivery box: %s x%d from %s'):fmt(sh.name, sh.count, sh.sender))
end

-- Splits text into parts of at most `limit` bytes, breaking at spaces where it can.
-- When it needs more than one part, each part ends with " (i/n)".
local function split_chat(text, limit)
    if (#text <= limit) then return { text } end

    local room  = limit - 8 -- leave space for " (i/n)"
    local parts = {}
    local cur   = ''
    for word in text:gmatch('%S+') do
        while (#word > room) do
            if (cur ~= '') then parts[#parts + 1] = cur; cur = '' end
            parts[#parts + 1] = word:sub(1, room)
            word = word:sub(room + 1)
        end
        if (cur == '') then
            cur = word
        elseif (#cur + 1 + #word <= room) then
            cur = cur .. ' ' .. word
        else
            parts[#parts + 1] = cur
            cur = word
        end
    end
    if (cur ~= '') then parts[#parts + 1] = cur end
    for i = 1, #parts do
        parts[i] = ('%s (%d/%d)'):fmt(parts[i], i, #parts)
    end
    return parts
end

local function queue_chat(cmd, delay)
    if (delay <= 0) then C.Queue(cmd) else info.After(delay, function () C.Queue(cmd) end) end
end

local function send_share()
    local sh   = dbt.share
    local mode = SHARE_MODES[dbt.share_mode[1] + 1]
    if (sh == nil or mode == nil) then return false end

    local prefix
    if (mode.label == 'Tell') then
        local who = trim(dbt.share_tell[1])
        if (not who:match('^%a+$') or #who < 3 or #who > 15) then
            err('Enter the name of the player to send the tell to (letters only).')
            return false
        end
        prefix = ('%s %s '):fmt(mode.cmd, who)
    else
        prefix = mode.cmd .. ' '
    end

    for i, part in ipairs(split_chat(share_line(sh), CHAT_LIMIT)) do
        queue_chat(prefix .. part, (i - 1) * CHAT_DELAY)
    end
    return true
end

local function draw_share_popup()
    if (dbt.share_req) then
        imgui.OpenPopup('Share##dbt_share')
        dbt.share_req = false
    end
    if (not imgui.BeginPopup('Share##dbt_share')) then return end

    local sh = dbt.share
    if (sh ~= nil) then
        local line  = share_line(sh)
        local parts = #split_chat(line, CHAT_LIMIT)
        imgui.TextWrapped(line)
        if (parts > 1) then
            imgui.TextColored({ 1.0, 0.8, 0.2, 1.0 }, ('%d/%d characters: will be sent as %d messages'):fmt(#line, CHAT_LIMIT, parts))
        else
            imgui.TextDisabled(('%d/%d characters'):fmt(#line, CHAT_LIMIT))
        end
        imgui.Separator()
        for i, m in ipairs(SHARE_MODES) do
            if (imgui.RadioButton(('%s (%s)##share_%d'):fmt(m.label, m.cmd, i), dbt.share_mode[1] == i - 1)) then
                dbt.share_mode[1] = i - 1
            end
        end
        if (SHARE_MODES[dbt.share_mode[1] + 1].label == 'Tell') then
            imgui.PushItemWidth(150)
            imgui.InputText('Player name##share_tell', dbt.share_tell, 16)
            imgui.PopItemWidth()
        end
        imgui.Separator()
        if (imgui.Button('Send##share_send')) then
            if (send_share()) then imgui.CloseCurrentPopup() end
        end
        imgui.SameLine()
        if (imgui.Button('Cancel##share_cancel')) then imgui.CloseCurrentPopup() end
    end
    imgui.EndPopup()
end

local function draw_by_item()
    local totals = {}
    for _, s in ipairs(sorted_senders()) do
        for key, it in pairs(s.items) do
            local t = totals[key]
            if (t == nil) then
                t = { name = dbt.data.tracked[key] or it.name, count = 0, from = {} }
                totals[key] = t
            end
            t.count = t.count + it.count
            t.from[#t.from + 1] = ('%s (%d)'):fmt(s.name, it.count)
        end
    end
    -- Tracked items nobody has sent yet still get a row.
    for key, name in pairs(dbt.data.tracked) do
        if (totals[key] == nil) then totals[key] = { name = name, count = 0, from = {} } end
    end
    local list = {}
    for _, t in pairs(totals) do
        table.sort(t.from)
        list[#list + 1] = t
    end
    table.sort(list, function (a, b) return a.name < b.name end)

    local st = begin_grid('##dbbyitem', 'dbox_item', { 'Item', 'Total', 'Sent by' }, 3)
    if (st == nil) then return end
    info.SortRows(list, st, { BY_NAME, BY_COUNT, function (t) return #t.from end })
    for _, t in ipairs(list) do
        local from = table.concat(t.from, ', ')
        if (matches(t.name, from)) then
            imgui.TableNextRow()
            imgui.TableSetColumnIndex(0); imgui.Text(t.name)
            imgui.TableSetColumnIndex(1); imgui.Text(tostring(t.count))
            imgui.TableSetColumnIndex(2); imgui.TextWrapped(from)
        end
    end
    imgui.EndTable()
end

local function draw_tracked()
    imgui.PushItemWidth(200)
    local enter = imgui.InputText('##track_new', dbt.track_buf, 64, ImGuiInputTextFlags_EnterReturnsTrue or 0)
    imgui.PopItemWidth()
    imgui.SameLine()
    if ((imgui.Button('Track item') or enter) and trim(dbt.track_buf[1]) ~= '') then
        track(dbt.track_buf[1])
        dbt.track_buf[1] = ''
    end

    local list = {}
    for key, name in pairs(dbt.data.tracked) do list[#list + 1] = { key = key, name = name } end
    table.sort(list, function (a, b) return a.name < b.name end)

    if (#list == 0) then
        imgui.TextWrapped('No items tracked. Nothing from the delivery box is counted until you add an item here or with /dbt add "Item Name".')
        return
    end
    for _, t in ipairs(list) do
        if (small_button('Remove##trk_' .. t.key)) then untrack(t.key) end
        imgui.SameLine()
        imgui.Text(t.name)
    end
end

----------------------------------------------------------------------------------------------------
-- Sync: export a tracked list (players and counts) as a code or file another player imports.
--
-- Code format (one line, no spaces):
--   DBTSYNC1|<from>|<unix time>|<item>=<player>:<count>,<player>:<count>;<item>=...
-- Item names are percent-encoded (spaces, punctuation), player names are letters only.
-- Whitespace is ignored when importing, so a code wrapped by Discord or a text editor still works.
----------------------------------------------------------------------------------------------------
local SYNC_TAG     = 'DBTSYNC1'
local SYNC_BUFSIZE = 65536

pcall(ffi.cdef, [[
    typedef struct {
        uint32_t dwFileAttributes;
        uint32_t ftCreationTime[2]; uint32_t ftLastAccessTime[2]; uint32_t ftLastWriteTime[2];
        uint32_t nFileSizeHigh; uint32_t nFileSizeLow; uint32_t dwReserved0; uint32_t dwReserved1;
        char cFileName[260]; char cAlternateFileName[14];
    } DBT_WIN32_FIND_DATAA;
    void* __stdcall DBT_FindFirstFileA(const char*, DBT_WIN32_FIND_DATAA*) __asm__("FindFirstFileA");
    int __stdcall DBT_FindNextFileA(void*, DBT_WIN32_FIND_DATAA*) __asm__("FindNextFileA");
    int __stdcall DBT_FindClose(void*) __asm__("FindClose");
]]);

local function sync_enc(s)
    return (tostring(s):gsub('[^%w%-_\'%.]', function (c) return ('%%%02X'):fmt(c:byte()) end))
end

local function sync_dec(s)
    return (s:gsub('%%(%x%x)', function (h) return string.char(tonumber(h, 16)) end))
end

local function sync_dir(kind)
    local dir = C.Path('dbox_' .. kind) .. '\\'
    if (not ashita.fs.exists(dir)) then ashita.fs.create_dir(dir) end
    return dir
end

-- Names of the .txt files in the imports folder.
local function import_files()
    local list = {}
    local ok = pcall(function ()
        local fd = ffi.new('DBT_WIN32_FIND_DATAA')
        local h  = ffi.C.DBT_FindFirstFileA(sync_dir('imports') .. '*.txt', fd)
        if (h == nil or ffi.cast('intptr_t', h) == -1) then return end
        repeat
            if (bit.band(fd.dwFileAttributes, 0x10) == 0) then list[#list + 1] = ffi.string(fd.cFileName) end
        until (ffi.C.DBT_FindNextFileA(h, fd) == 0)
        ffi.C.DBT_FindClose(h)
    end)
    if (not ok) then return {} end
    table.sort(list)
    return list
end

-- Builds a sync code for the given lowercase item keys (all tracked items when nil).
local function build_sync(keys)
    if (keys == nil) then
        keys = {}
        for key in pairs(dbt.data.tracked) do keys[#keys + 1] = key end
        table.sort(keys)
    end
    local parts = {}
    local players = 0
    for _, key in ipairs(keys) do
        local entries = {}
        for sender, s in pairs(dbt.data.senders) do
            local it = s.items[key]
            if (it ~= nil and it.count > 0) then
                entries[#entries + 1] = ('%s:%d'):fmt(sync_enc(sender), it.count)
            end
        end
        table.sort(entries)
        players = players + #entries
        parts[#parts + 1] = ('%s=%s'):fmt(sync_enc(dbt.data.tracked[key] or key), table.concat(entries, ','))
    end
    return ('%s|%s|%d|%s'):fmt(SYNC_TAG, sync_enc(player_name()), os.time(), table.concat(parts, ';')), #keys, players
end

-- Parses a sync code. Returns { from, time, items = { { name, senders = { [player] = count } } } } or nil, error.
local function parse_sync(text)
    text = tostring(text or ''):gsub('%s+', '')
    local start = text:find(SYNC_TAG, 1, true)
    if (start == nil) then return nil, 'No sync code found. It should start with ' .. SYNC_TAG .. '.' end
    text = text:sub(start)

    local from, t, body = text:match('^' .. SYNC_TAG .. '|([^|]*)|(%d*)|(.*)$')
    if (from == nil) then return nil, 'The sync code is damaged or incomplete.' end

    local res = { from = sync_dec(from), time = tonumber(t), items = {} }
    for chunk in body:gmatch('[^;]+') do
        local name, list = chunk:match('^([^=]+)=(.*)$')
        if (name == nil) then return nil, 'The sync code is damaged or incomplete.' end
        local item = { name = trim(sync_dec(name)), senders = {} }
        for player, n in list:gmatch('([^:,]+):(%d+)') do
            player = trim(sync_dec(player))
            n = tonumber(n)
            if (player ~= '' and n ~= nil and n > 0) then item.senders[player] = n end
        end
        if (item.name ~= '') then res.items[#res.items + 1] = item end
    end
    if (#res.items == 0) then return nil, 'The sync code has no items in it.' end
    return res
end

-- Counts what an import would change. mode: 'max' keeps the higher count, 'replace' mirrors the list.
local function sync_preview(res, mode)
    local p = { added = 0, raised = 0, lowered = 0, removed = 0, same = 0 }
    for _, item in ipairs(res.items) do
        local key = norm(item.name)
        local seen = {}
        for player, n in pairs(item.senders) do
            local cur = count_of(player, key)
            seen[find_sender(player)] = true
            if (cur == 0) then p.added = p.added + 1
            elseif (n > cur) then p.raised = p.raised + 1
            elseif (n < cur and mode == 'replace') then p.lowered = p.lowered + 1
            else p.same = p.same + 1 end
        end
        if (mode == 'replace') then
            for sender, s in pairs(dbt.data.senders) do
                if (not seen[sender] and s.items[key] ~= nil) then p.removed = p.removed + 1 end
            end
        end
    end
    return p
end

local function apply_sync(res, mode)
    for _, item in ipairs(res.items) do
        local key = norm(item.name)
        if (dbt.data.tracked[key] == nil) then
            dbt.data.tracked[key] = canonical_name(item.name) or item.name
        end
        local shown = dbt.data.tracked[key]
        local delta = 0
        local seen = {}
        for player, n in pairs(item.senders) do
            local cur = count_of(player, key)
            seen[find_sender(player)] = true
            local want = (mode == 'replace') and n or math.max(cur, n)
            if (want ~= cur) then
                adjust(player, shown, want - cur)
                delta = delta + (want - cur)
            end
        end
        if (mode == 'replace') then
            local drop = {}
            for sender, s in pairs(dbt.data.senders) do
                if (not seen[sender] and s.items[key] ~= nil) then drop[#drop + 1] = sender end
            end
            for _, sender in ipairs(drop) do
                delta = delta - count_of(sender, key)
                remove_entry(sender, key)
            end
        end
        add_history(res.from, shown, delta, ('sync (%s)'):fmt(mode == 'replace' and 'replaced' or 'kept higher'))
    end
    changed()
end

local function set_clipboard(text)
    local ok = pcall(function () imgui.SetClipboardText(text) end)
    return ok
end

local function get_clipboard()
    local ok, text = pcall(function () return imgui.GetClipboardText() end)
    if (ok and type(text) == 'string') then return text end
    return nil
end

-- Exports items (lowercase keys, or nil for all tracked) to the clipboard and the exports folder.
local function export_sync(keys, label)
    local code, items, players = build_sync(keys)
    local stamp = os.date('%Y%m%d-%H%M%S')
    local safe = (label or 'all'):gsub('[^%w%-_]', '_')
    local file = ('%s%s_%s.txt'):fmt(sync_dir('exports'), safe, stamp)
    local wrote = write_file(file, code .. '\n')
    local copied = set_clipboard(code)
    dbt.sync_status = ('Exported %d item(s), %d player entries (%d characters).%s%s'):fmt(items, players, #code,
        copied and ' Copied to the clipboard.' or '',
        wrote and (' Saved to ' .. file) or ' Could not save the file.')
    msg(dbt.sync_status)
end

-- Loads a code into the import box and builds the preview.
local function load_sync(text, source)
    local res, why = parse_sync(text)
    if (res == nil) then
        dbt.sync_pending = nil
        dbt.sync_status = why
        err(why)
        return false
    end
    dbt.sync_pending = res
    local players = 0
    for _, item in ipairs(res.items) do for _ in pairs(item.senders) do players = players + 1 end end
    dbt.sync_status = ('Loaded %s from %s: %d item(s), %d player entries. Check the preview, then click Import.'):fmt(
        source or 'a sync code', res.from, #res.items, players)
    return true
end

local function load_sync_file(name)
    name = trim(name):gsub('^"(.*)"$', '%1')
    local path = name:find('[\\/:]') and name or (sync_dir('imports') .. name)
    if (not path:lower():match('%.txt$') and read_file(path) == nil) then path = path .. '.txt' end
    local text = read_file(path)
    if (text == nil) then
        dbt.sync_status = 'Could not read ' .. path
        err(dbt.sync_status)
        return false
    end
    return load_sync(text, name)
end

local function draw_sync()
    imgui.TextWrapped('Send a tracked list, with its players and counts, to someone else who uses InfoManager or dboxtracker.')
    imgui.Separator()

    -- Export
    imgui.Text('Export')
    local keys = {}
    for key in pairs(dbt.data.tracked) do keys[#keys + 1] = key end
    table.sort(keys, function (a, b) return dbt.data.tracked[a] < dbt.data.tracked[b] end)
    if (#keys == 0) then
        imgui.TextDisabled('Track an item first.')
    else
        if (imgui.Button('Export all tracked items')) then export_sync(nil, 'all') end
        for _, key in ipairs(keys) do
            if (small_button('Export##sync_' .. key)) then export_sync({ key }, dbt.data.tracked[key]) end
            imgui.SameLine()
            imgui.Text(dbt.data.tracked[key])
        end
        imgui.TextDisabled('Exports are copied to the clipboard and saved in config\\addons\\infomanager\\dbox_exports.')
    end
    imgui.Separator()

    -- Import
    imgui.Text('Import')
    imgui.InputTextMultiline('##sync_in', dbt.sync_buf, SYNC_BUFSIZE, { -1, 60 })
    if (imgui.Button('Paste from clipboard')) then
        local text = get_clipboard()
        if (text ~= nil) then dbt.sync_buf[1] = text:sub(1, SYNC_BUFSIZE - 1); load_sync(text, 'the clipboard') end
    end
    imgui.SameLine()
    if (imgui.Button('Read code')) then load_sync(dbt.sync_buf[1], 'the box') end

    local files = import_files()
    if (#files > 0) then
        imgui.Text('Files in config\\addons\\infomanager\\dbox_imports:')
        for _, f in ipairs(files) do
            if (small_button('Load##imp_' .. f)) then load_sync_file(f) end
            imgui.SameLine()
            imgui.Text(f)
        end
    else
        imgui.TextDisabled('Or put a received .txt file in config\\addons\\infomanager\\dbox_imports and it will be listed here.')
    end

    local res = dbt.sync_pending
    if (res ~= nil) then
        imgui.Separator()
        imgui.Text(('From %s, exported %s'):fmt(res.from, res.time and os.date('%Y-%m-%d %H:%M', res.time) or '?'))
        if (imgui.RadioButton('Keep the higher count for each player (safe to import again)##sync_max', dbt.sync_mode == 'max')) then dbt.sync_mode = 'max' end
        if (imgui.RadioButton('Replace my counts for these items with this list##sync_rep', dbt.sync_mode == 'replace')) then dbt.sync_mode = 'replace' end
        local p = sync_preview(res, dbt.sync_mode)
        local names = {}
        for _, item in ipairs(res.items) do names[#names + 1] = item.name end
        imgui.TextWrapped('Items: ' .. table.concat(names, ', '))
        imgui.Text(('New players: %d   Raised: %d   Unchanged: %d'):fmt(p.added, p.raised, p.same))
        if (dbt.sync_mode == 'replace') then
            imgui.TextColored({ 1.0, 0.8, 0.2, 1.0 }, ('Lowered: %d   Removed: %d'):fmt(p.lowered, p.removed))
        end
        if (imgui.Button('Import##sync_apply')) then
            apply_sync(res, dbt.sync_mode)
            dbt.sync_status = ('Imported the list from %s.'):fmt(res.from)
            msg(dbt.sync_status)
            dbt.sync_pending = nil
            dbt.sync_buf[1] = ''
        end
        imgui.SameLine()
        if (imgui.Button('Cancel##sync_cancel')) then dbt.sync_pending = nil end
    end

    if (dbt.sync_status ~= '') then
        imgui.Separator()
        imgui.TextWrapped(dbt.sync_status)
    end
end

local HIST_KEYS = { function (h) return h.t end, function (h) return h.sender end, BY_NAME, BY_COUNT, function (h) return h.note or '' end }
local function draw_history()
    local rows = {}
    for _, h in ipairs(dbt.data.history) do
        if (matches(h.sender, h.name)) then rows[#rows + 1] = h end
    end
    local st = begin_grid('##dbhistory', 'dbox_hist', { 'When', 'From', 'Item', 'Count', 'Note' }, 5)
    if (st == nil) then return end
    for _, h in ipairs(info.SortRows(rows, st, HIST_KEYS)) do
        imgui.TableNextRow()
        imgui.TableSetColumnIndex(0); imgui.Text(os.date('%m/%d %H:%M', h.t))
        imgui.TableSetColumnIndex(1); imgui.Text(tostring(h.sender))
        imgui.TableSetColumnIndex(2); imgui.Text(tostring(h.name))
        imgui.TableSetColumnIndex(3); imgui.Text(tostring(h.count))
        imgui.TableSetColumnIndex(4); imgui.Text(tostring(h.note or ''))
    end
    imgui.EndTable()
end

local function draw_discord()
    imgui.TextWrapped('Paste your Discord webhook URL (Channel settings > Integrations > Webhooks > Copy Webhook URL).')
    imgui.PushItemWidth(-1)
    imgui.InputText('##webhook', dbt.url_buf, 256, ImGuiInputTextFlags_Password or 0)
    imgui.PopItemWidth()
    if (imgui.Button('Save webhook')) then
        if (set_webhook(dbt.url_buf[1])) then
            msg(dbt.settings.webhook_url == '' and 'Webhook cleared.' or 'Webhook saved.')
        else
            err('That does not look like a Discord webhook URL.')
        end
    end
    imgui.SameLine()
    imgui.Text(valid_webhook(dbt.settings.webhook_url) and 'Webhook set' or 'No webhook set')

    local auto = { dbt.settings.auto_upload }
    if (imgui.Checkbox('Upload automatically after collecting', auto)) then
        dbt.settings.auto_upload = auto[1]
        SaveCfg()
    end
    local edit = { dbt.settings.edit_message }
    if (imgui.Checkbox('Keep updating the same Discord messages (off = new messages each time)', edit)) then
        dbt.settings.edit_message = edit[1]
        SaveCfg()
    end

    if (imgui.Button('Upload now')) then start_upload(false) end
    imgui.SameLine()
    if (imgui.Button('Post again as new messages')) then start_upload(true) end
    imgui.Text('Status: ' .. dbt.last_status)
end

-- Sync tab, at the bottom: copy dboxtracker's counts over again (it may have counted more since).
local function draw_old()
    if (not dbt.old_there) then return end
    imgui.Separator()
    if (imgui.Button('Copy from dboxtracker again##db_old')) then imgui.OpenPopup('db_oldpop') end
    C.Tip('Replaces this character\'s counts, tracked items, history and Discord options here\nwith the ones saved by the separate dboxtracker addon.')
    if (imgui.BeginPopup('db_oldpop')) then
        imgui.Text('Replace what is on this tab with dboxtracker\'s saved counts?')
        imgui.TextDisabled('Anything counted only here is lost. dboxtracker\'s own files are not changed.')
        if (imgui.Button('Yes, replace##db_oldy')) then
            if (import_old()) then
                dbt.sync_status = ('Copied %d items from %d players from dboxtracker.'):fmt(counted())
            else
                dbt.sync_status = 'Could not read dboxtracker\'s saved counts.'
            end
            imgui.CloseCurrentPopup()
        end
        imgui.SameLine()
        if (imgui.Button('No##db_oldn')) then imgui.CloseCurrentPopup() end
        imgui.EndPopup()
    end
end

local PAGES = {
    { 'By sender', draw_by_sender }, { 'By item', draw_by_item }, { 'Tracked items', draw_tracked },
    { 'Sync', function () draw_sync(); draw_old() end }, { 'History', draw_history }, { 'Discord', draw_discord },
}

local function Draw()
    if (not C.InGame()) then
        imgui.TextDisabled('Log in on a character to see its delivery box counts.')
        return
    end
    local grand, people = 0, 0
    for _, s in ipairs(sorted_senders()) do
        grand = grand + s.total
        people = people + 1
    end
    -- Always the character you are on, whichever one is picked at the top of the window.
    imgui.Text(('%s: collected %d tracked items from %d players'):fmt(player_name(), grand, people))
    if (other.on) then
        C.Orange('The separate dboxtracker addon is counting too. Type /addon unload dboxtracker to use only this tab.')
        C.Tip('Automatic Discord uploads from this tab wait while both are running, so nothing is posted twice.')
        if (imgui.SmallButton('I unloaded it##db_other')) then other.on = false end
    end
    imgui.PushItemWidth(-1)
    imgui.InputTextWithHint('##dbfilter', 'Filter by player or item...', dbt.filter, 64)
    imgui.PopItemWidth()

    if (imgui.BeginTabBar('##dbox_tabs')) then
        for _, p in ipairs(PAGES) do
            local open
            if (dbt.page == p[1]) then
                dbt.page = nil
                open = imgui.BeginTabItem(p[1] .. '##dbox', nil, ImGuiTabItemFlags_SetSelected or 2)
            else
                open = imgui.BeginTabItem(p[1] .. '##dbox')
            end
            if (open) then
                -- An error in one page must not leave the tab bar open.
                local ok, e = pcall(p[2])
                if (not ok) then C.Red('Error: ' .. tostring(e)) end
                imgui.EndTabItem()
            end
        end
        imgui.EndTabBar()
    end
    draw_share_popup()
end

-- ----- hooks -----
function M.packet_in(e)
    if (e.id ~= 0x04B or not On()) then return end
    OnBoxPacket(e.data_modified or e.data)
end

function M.present()
    local now = os.clock()
    if (now - dbt.last_poll < 0.5) then return end
    dbt.last_poll = now
    poll_job() -- one already running is finished even if the tab was just hidden
    if (not On()) then return end
    -- Not from the settings callbacks: both files must belong to the new character first.
    if (dbt.check_import and C.InGame()) then
        dbt.check_import = false
        dbt.old_there = old_file('data') ~= nil
        auto_import()
    end
    if (dbt.dirty and dbt.job == nil and now >= dbt.next_allowed
        and now - dbt.last_change >= (dbt.settings.upload_delay or 10)) then
        check_other()
        if (other.on) then
            dbt.dirty = false
            dbt.last_status = 'Not uploaded: the separate dboxtracker addon is running too'
        else
            start_upload(false)
        end
    end
end

-- ----- /dbt (the same commands as dboxtracker) -----
local function open_tab(page)
    dbt.page = page
    ctx.showWindow(TAB)
end

local function print_help()
    for _, c in ipairs({
        { '/dbt', 'Open the Delivery Box tab.' },
        { '/dbt add "Item Name"', 'Start counting an item. Nothing is counted until you add it.' },
        { '/dbt remove "Item Name"', 'Stop counting an item. Its rows stay greyed out until you click x.' },
        { '/dbt list', 'Show the tracked items.' },
        { '/dbt export ["Item Name"]', 'Export one tracked item (or all) as a sync code for another player.' },
        { '/dbt import <file>', 'Load a sync file from the dbox_imports folder; finish in the Sync tab.' },
        { '/dbt upload', 'Upload the totals to Discord now.' },
        { '/dbt webhook <url>', 'Set the webhook URL (or paste it in the Discord tab).' },
        { '/dbt auto (on|off)', 'Turn automatic uploads on or off.' },
        { '/dbt reset', 'Clear all counts and history (asks you to confirm).' },
    }) do msg(c[1] .. ' - ' .. c[2]) end
end

function M.command(cmd, args, e)
    if (cmd ~= 'dbt' and cmd ~= 'dboxtracker') then return false end
    if (not On()) then
        msg('The Delivery Box tab is hidden. Tick it on Settings > General > Arrange tabs to use it.')
        return true
    end
    local sub = (args[2] or ''):lower()
    -- Everything after the sub-command, with surrounding quotes removed: /dbt add "Insect Wings"
    local rest = trim(e.command:match('^%S+%s+%S+%s*(.*)$') or ''):gsub('^"(.*)"$', '%1')
    rest = trim(rest)

    -- Any other command cancels a pending "/dbt reset".
    if (sub ~= 'reset') then dbt.confirm_reset = false end

    if (sub == '') then
        open_tab()
    elseif (sub == 'help') then
        print_help()
    elseif (sub == 'add' or sub == 'track') then
        if (rest == '') then err('Usage: /dbt add "Item Name"'); else track(rest) end
    elseif (sub == 'remove' or sub == 'untrack') then
        if (rest == '') then err('Usage: /dbt remove "Item Name"'); else untrack(rest) end
    elseif (sub == 'list') then
        local names = {}
        for _, n in pairs(dbt.data.tracked) do names[#names + 1] = n end
        table.sort(names)
        msg(#names == 0 and 'No items tracked.' or ('Tracking: ' .. table.concat(names, ', ')))
    elseif (sub == 'export') then
        if (rest == '' or rest:lower() == 'all') then
            export_sync(nil, 'all')
        elseif (dbt.data.tracked[norm(rest)] == nil) then
            err(('%s is not being tracked.'):fmt(rest))
        else
            export_sync({ norm(rest) }, dbt.data.tracked[norm(rest)])
        end
    elseif (sub == 'import') then
        if (rest == '') then
            err('Usage: /dbt import <file name in the dbox_imports folder>')
        elseif (load_sync_file(rest)) then
            open_tab('Sync')
            msg(dbt.sync_status)
        end
    elseif (sub == 'upload' or sub == 'post') then
        start_upload(false)
        msg(dbt.last_status)
    elseif (sub == 'webhook' and args[3] ~= nil) then
        if (args[3] ~= '' and set_webhook(args[3]) and dbt.settings.webhook_url ~= '') then
            msg('Webhook saved.')
        else
            err('That does not look like a Discord webhook URL.')
        end
    elseif (sub == 'auto' and args[3] ~= nil) then
        dbt.settings.auto_upload = args[3]:lower() == 'on'
        SaveCfg()
        msg('Automatic upload ' .. (dbt.settings.auto_upload and 'on.' or 'off.'))
    elseif (sub == 'reset') then
        if (dbt.confirm_reset and (args[3] or ''):lower() == 'confirm') then
            dbt.data.senders = T{}
            dbt.data.history = T{}
            dbt.confirm_reset = false
            changed()
            msg('All counts cleared.')
        else
            dbt.confirm_reset = true
            err('This clears every count for this character. Type /dbt reset confirm to do it.')
        end
    else
        print_help()
    end
    return true
end

function M.unload()
    if (dbt.job ~= nil and dbt.job.handle ~= nil) then
        ffi.C.DBT_CloseHandle(dbt.job.handle)
    end
    dbt.job = nil
    SaveCfg()
    SaveData()
end

M.tabs = { { name = TAB, draw = Draw } }
return M
end
