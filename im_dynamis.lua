-- InfoManager: Dynamis tab. Opens horizonxi.com's Dynamis tracker in your browser, where you log in as usual.
-- The site only shows the tracker to logged-in accounts, so nothing is read from it here and no login is kept.
return function(info, ctx)
local imgui = require('imgui')
local ffi = require('ffi')
local M = {}

local URL = 'https://horizonxi.com/dynamis-tracker'
local note = nil

local function Open()
    note = nil
    local ok, r = pcall(function()
        pcall(ffi.cdef, 'void* ShellExecuteA(void* hwnd, const char* op, const char* file, const char* params, const char* dir, int show);')
        return tonumber(ffi.cast('intptr_t', ffi.load('shell32').ShellExecuteA(nil, 'open', URL, nil, nil, 1)))
    end)
    -- Windows answers with a number above 32 when it worked.
    if (not ok or (r or 0) <= 32) then note = 'Your browser could not be opened. Use Copy link instead.' end
end

local function Draw()
    imgui.PushTextWrapPos(0)
    imgui.Text('The Dynamis tracker on horizonxi.com shows which Dynamis zones are open or occupied, and when each run ends.')
    imgui.TextDisabled('Log in on the site to see it.')
    imgui.PopTextWrapPos()
    imgui.Spacing()
    if (imgui.Button('Open the Dynamis tracker##dynopen')) then Open() end
    imgui.SameLine()
    if (imgui.Button('Copy link##dyncopy')) then
        local ok = pcall(imgui.SetClipboardText, URL)
        note = ok and 'Link copied.' or 'The link could not be copied.'
    end
    imgui.TextDisabled(URL)
    if (note ~= nil) then imgui.Text(note) end
end

M.tabs = { { name = 'Dynamis', draw = Draw } }
return M
end
