-- InfoManager: copies the gear you are wearing as plain text (user's ask), from the button on the Status
-- tab or /gearcopy. It goes on the clipboard and into a dated .txt file in the addon's config folder.
-- It never opens Notepad itself: opening other windows from inside the game has crashed it before.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local DIR = 'gear'
-- Equipment slot numbers, listed in the order of the game's equipment screen.
local SLOTS = { { 0, 'Main' }, { 1, 'Sub' }, { 2, 'Range' }, { 3, 'Ammo' }, { 4, 'Head' }, { 9, 'Neck' },
    { 11, 'Ear 1' }, { 12, 'Ear 2' }, { 5, 'Body' }, { 6, 'Hands' }, { 13, 'Ring 1' }, { 14, 'Ring 2' },
    { 15, 'Back' }, { 10, 'Waist' }, { 7, 'Legs' }, { 8, 'Feet' } }
local status = nil

-- The list as lines, and how many slots have something in them.
local function Build(name, job)
    local lines, worn = { string.format('%s  %s  %s', name, job, os.date('%Y-%m-%d %H:%M')), '' }, 0
    for _, s in ipairs(SLOTS) do
        local id = C.Equipped(s[1])
        if (id > 0) then worn = worn + 1 end
        lines[#lines + 1] = string.format('%-7s %s', s[2] .. ':', id > 0 and C.ItemName(id) or '-')
    end
    return lines, worn
end

local function WriteFile(name, job, lines)
    local dir = C.Path(DIR)
    ashita.fs.create_dir(dir)
    local file = string.format('%s_%s_%s.txt', name, (job:gsub('/', '-'):gsub('[^%w%-]', '')), os.date('%Y%m%d-%H%M%S'))
    local f = io.open(dir .. '\\' .. file, 'w') -- text mode: Windows line ends
    if (f == nil) then return nil end
    f:write(table.concat(lines, '\n') .. '\n')
    f:close()
    return file
end

local function Copy()
    local name = C.PlayerName()
    if (name == nil or not C.InGame()) then return 'Log in (or finish zoning) first.' end
    local mj, ml, sj, sl = C.Jobs()
    local job = C.JobAbbr(mj) .. ml
    if (sj > 0) then job = job .. '/' .. C.JobAbbr(sj) .. sl end
    local lines, worn = Build(name, job)
    if (worn == 0) then return 'No equipped gear found.' end
    local copied = pcall(imgui.SetClipboardText, table.concat(lines, '\r\n') .. '\r\n')
    local ok, file = pcall(WriteFile, name, job, lines)
    if (not ok) then file = nil end
    if (not copied and file == nil) then return 'Could not copy or save your gear.' end
    return (copied and 'Gear copied: paste it into Notepad with Ctrl+V.' or 'Could not use the clipboard.')
        .. (file ~= nil and (' Saved as ' .. DIR .. '\\' .. file) or ' Could not save the file.')
end

-- Drawn at the top of the Status tab, on the logged-in character's page.
function info.DrawGearCopy()
    if (imgui.SmallButton('Copy equipped gear##gearcopy')) then status = Copy() end
    C.Tip('Copies what you are wearing, slot by slot, so you can paste it into Notepad (Ctrl+V).\n'
        .. 'Also saves it as a text file in config\\addons\\infomanager\\' .. DIR .. '. Same as /gearcopy.')
    if (status ~= nil) then imgui.TextDisabled(status) end
end

function M.command(cmd)
    if (cmd ~= 'gearcopy') then return false end
    status = Copy()
    ctx.say(status)
    return true
end

return M
end
