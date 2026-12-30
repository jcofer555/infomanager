-- InfoManager: updates the addon itself from GitHub (jcofer555/infomanager, main).
-- /info update, or the button at the top of the window, installs the newest version; /info update check only
-- looks. The work is done by tools\update_addon.ps1, hidden and in the background: it backs up the files it
-- replaces, and a copy that is a git clone is updated with git instead. The new version runs after a reload.
-- Once logged in it also looks by itself, at most every 6 hours, and says so in chat when there is
-- a newer version (Settings > General > Check for addon updates turns that off).
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local FILE = 'update_check.lua'     -- { at = unix time of the last look }
local EVERY = 6 * 3600
local FIRST = 30                    -- seconds in game before the first look
local TIMEOUT = { check = 180, update = 600 }

local U = { job = nil, msg = nil, msgUntil = 0, available = false, reload = false, readyAt = nil, nextLook = 0 }

local function Off() return (info.windowSettings or {}).noUpdateCheck == true end
local function ResultFile(run) return C.Path('update_addon_' .. run .. '.result') end
local function Say(msg, quiet)
    if (quiet) then return end
    U.msg, U.msgUntil = msg, os.clock() + 20
    ctx.say(msg)
end
local function Reload() AshitaCore:GetChatManager():QueueCommand(1, '/addon reload infomanager') end

-- quiet: the look the addon does by itself; it only speaks up when there is something new.
local function Start(mode, quiet)
    if (U.job ~= nil) then
        -- Asked for while the addon's own look is running: done right after it.
        if (not quiet and U.job.quiet) then U.job.after = mode; ctx.say('One moment...')
        elseif (not quiet) then ctx.say('Still busy with the last update check.') end
        return
    end
    local run = string.format('%d_%d', os.time(), math.random(100000, 999999))
    local ok, err = C.StartHelper('update_addon.ps1', 'update_addon',
        string.format('-Mode %s -Run %s -Config "%s"', mode, run, (ctx.dir:gsub('\\+$', ''))))
    if (not ok) then Say(err, quiet); return end
    U.job = { mode = mode, quiet = quiet, run = run, at = os.clock(), look = 0 }
    Say(mode == 'update' and 'Getting the newest version from GitHub...' or 'Looking for a newer version...', quiet)
end

local function Finish(job, r)
    local newest = (r.date or '?') .. ((r.subject or '') ~= '' and (': ' .. r.subject) or '')
    if (r.status == 'error') then
        Say('Could not ' .. (job.mode == 'update' and 'update' or 'look for updates') .. ': ' .. (r.error or 'unknown error'), job.quiet)
        return
    end
    pcall(C.Save, FILE, { at = os.time() })
    if (r.status == 'available') then
        U.available = true
        Say('A newer InfoManager is on GitHub (' .. newest .. '). Type /info update to install it.')
    elseif (r.status == 'updated') then
        U.available, U.reload = false, true
        Say('InfoManager was updated (' .. newest .. '; files changed: ' .. (r.files or '?') .. '). Type /addon reload infomanager to start using it.')
        if (r.backup ~= nil) then ctx.say('Your old files are in ' .. r.backup) end
    elseif (r.status == 'current') then
        U.available = false
        Say(U.reload and 'You have the newest version. Type /addon reload infomanager to start using it.' or 'You have the newest version.', job.quiet)
    else
        Say('The update check gave no usable answer.', job.quiet)
    end
end

local function Poll()
    local job = U.job
    if (job == nil or os.clock() - job.look < 0.5) then return end
    job.look = os.clock()
    local path = ResultFile(job.run)
    local f = io.open(path, 'rb')
    if (f == nil) then
        if (os.clock() - job.at > TIMEOUT[job.mode]) then
            U.job = nil
            Say('The update check did not answer. Try again later.', job.quiet and job.after == nil)
        end
        return
    end
    local text = f:read('*a') or ''
    f:close()
    os.remove(path)
    U.job = nil
    local r = {}
    for k, v in text:gmatch('([%w_]+)=([^\r\n]*)') do r[k] = v end
    Finish(job, r)
    if (job.after ~= nil) then Start(job.after) end
end

M.present = function()
    Poll()
    if (Off() or U.job ~= nil or os.clock() < U.nextLook) then return end
    if (not C.InGame()) then U.readyAt = nil; return end
    U.readyAt = U.readyAt or os.clock() + FIRST
    if (os.clock() < U.readyAt) then return end
    -- The time is read from the file, so two game windows share it. After a failed look: again in 30 minutes.
    U.nextLook = os.clock() + 1800
    local at = tonumber((C.Load(FILE) or {}).at) or 0
    if (os.time() - at >= EVERY or at > os.time()) then Start('check', true) end
end

M.command = function(cmd, args)
    if (cmd ~= 'info' or (args[2] or ''):lower() ~= 'update') then return false end
    local sub = (args[3] or ''):lower()
    if (sub == '') then Start('update')
    elseif (sub == 'check') then Start('check')
    else ctx.say('Usage: /info update (installs the newest version) or /info update check (only looks)') end
    return true
end

local function DrawSettings()
    local v = { not Off() }
    if (imgui.Checkbox('Check for addon updates##updcheck', v)) then
        info.windowSettings = info.windowSettings or {}
        info.windowSettings.noUpdateCheck = (not v[1]) or nil
        info.SaveWindowSettings()
    end
    C.Tip('Looks on GitHub at most every 6 hours and says in chat when there is a newer InfoManager.\nNothing is installed until you ask for it.')
end

-- The version that is running and the update buttons, at the right edge of the Character box's row in the
-- Character Info window. Called right after the last thing on that row (the Hide button). They follow the edge
-- when the window is resized and are never cut off: with too little room the name goes first, then they
-- move to a row of their own, and in a very narrow window they wrap.
local GAP, SPACE = 8, 12 -- pixels between them, and at least this many after the Hide button
local function X(fn)
    local v = fn()
    if (type(v) == 'table') then v = v.x or v[1] end
    return tonumber(v) or 0
end
local function RowItems()
    local ver = 'v' .. tostring(addon ~= nil and addon.version or '?')
    local pad = 4
    pcall(function() pad = tonumber(imgui.GetStyle().FramePadding.x) or pad end)
    local list = {}
    local function Text(t, dim, short)
        list[#list + 1] = { w = math.ceil(C.TextW(t)), short = short, draw = function(it)
            imgui.AlignTextToFramePadding()
            if (dim) then imgui.TextDisabled(t) else imgui.Text(it.useShort and short or t) end
        end }
    end
    local function Button(label, id, tip, click)
        list[#list + 1] = { w = math.ceil(C.TextW(label) + pad * 2), draw = function()
            if (imgui.Button(label .. '###' .. id)) then click() end
            if (tip ~= nil) then C.Tip(tip) end
        end }
    end
    Text('InfoManager ' .. ver, false, ver)
    if (U.job ~= nil) then
        Text('Working...', true)
    else
        Button('Check now', 'updnow', 'Looks on GitHub for a newer version. Nothing is installed.', function() Start('check') end)
        Button(U.available and 'Install the new version' or 'Update', 'updinstall',
            'Same as /info update. The files it replaces are backed up first\n(config\\addons\\infomanager\\update_backups). A git clone is updated with git.', function() Start('update') end)
        if (U.reload) then Button('Reload the addon', 'updreload', nil, Reload) end
    end
    return list
end
local function RowWidth(list)
    local w = GAP * (#list - 1)
    for _, it in ipairs(list) do w = w + it.w end
    return w
end
function info.DrawUpdateRow()
    local list = RowItems()
    local width = X(imgui.GetContentRegionAvail) -- of a whole row
    local left = width - (X(imgui.GetItemRectMax) - X(imgui.GetCursorScreenPos)) - SPACE -- after the Hide button
    local total = RowWidth(list)
    if (total > left) then
        local first = list[1]
        local full = first.w
        first.w, first.useShort = math.ceil(C.TextW(first.short)), true
        if (RowWidth(list) > left and total <= width) then first.w, first.useShort = full, false end -- a row of its own has room for the name
        total = RowWidth(list)
    end
    if (total <= left) then
        imgui.SameLine(0, SPACE + math.floor(left - total))
    elseif (total < width) then
        imgui.SetCursorPosX(imgui.GetCursorPosX() + math.floor(width - total))
    end
    local used = 0
    for i, it in ipairs(list) do
        if (i > 1) then
            if (total <= width or used + GAP + it.w <= width) then imgui.SameLine(0, GAP); used = used + GAP else used = 0 end
        end
        it:draw()
        used = used + it.w
    end
    -- What the last check said, for a while (until the reload or the install when there is something to do).
    if (U.msg ~= nil and (U.job ~= nil or U.available or U.reload or os.clock() < U.msgUntil)) then
        -- Commit titles can have a % in them, which imgui would read as a format.
        imgui.TextWrapped((U.msg:gsub('%%', '%%%%')))
    end
end
M.settings = { { name = 'Addon updates', draw = DrawSettings } }

return M
end
