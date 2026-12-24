-- InfoManager: Dynamis tab. Opens horizonxi.com's Dynamis tracker in your browser, where you log in as usual.
-- The site only shows the tracker to logged-in accounts, so nothing is read from it here and no login is kept.
return function(info, ctx)
local imgui = require('imgui')
local ffi = require('ffi')
local M = {}

local URL = 'https://horizonxi.com/dynamis-tracker'
local note, want = nil, false

pcall(ffi.cdef, [[
    typedef struct {
        uint32_t cb; void* lpReserved; void* lpDesktop; void* lpTitle;
        uint32_t dwX; uint32_t dwY; uint32_t dwXSize; uint32_t dwYSize;
        uint32_t dwXCountChars; uint32_t dwYCountChars; uint32_t dwFillAttribute; uint32_t dwFlags;
        uint16_t wShowWindow; uint16_t cbReserved2; void* lpReserved2;
        void* hStdInput; void* hStdOutput; void* hStdError;
    } IMDY_STARTUPINFOA;
    typedef struct { void* hProcess; void* hThread; uint32_t dwProcessId; uint32_t dwThreadId; } IMDY_PROCESS_INFORMATION;
    int __stdcall IMDY_CreateProcessA(const char*, char*, void*, void*, int, uint32_t, void*, const char*, IMDY_STARTUPINFOA*, IMDY_PROCESS_INFORMATION*) __asm__("CreateProcessA");
    int __stdcall IMDY_CloseHandle(void*) __asm__("CloseHandle");
]])

-- Hands the link to Windows Explorer, which opens it in the default browser. Never ShellExecute here: it can
-- handle window messages while it waits, so the game may draw another frame inside ours and crash the addon.
local function Open()
    local ok, r = pcall(function()
        local cmd = string.format('"%s\\explorer.exe" "%s"', os.getenv('SystemRoot') or 'C:\\Windows', URL)
        local si, pi = ffi.new('IMDY_STARTUPINFOA'), ffi.new('IMDY_PROCESS_INFORMATION')
        si.cb = ffi.sizeof(si)
        local buf = ffi.new('char[?]', #cmd + 1, cmd)
        if (ffi.C.IMDY_CreateProcessA(nil, buf, nil, nil, 0, 0, nil, nil, si, pi) == 0) then return false end
        ffi.C.IMDY_CloseHandle(pi.hThread)
        ffi.C.IMDY_CloseHandle(pi.hProcess)
        return true
    end)
    if (not ok or not r) then note = 'Your browser could not be opened. Use Copy link instead.' end
end

local function Draw()
    imgui.PushTextWrapPos(0)
    imgui.Text('The Dynamis tracker on horizonxi.com shows which Dynamis zones are open or occupied, and when each run ends.')
    imgui.TextDisabled('Log in on the site to see it.')
    imgui.PopTextWrapPos()
    imgui.Spacing()
    if (imgui.Button('Open the Dynamis tracker##dynopen')) then want, note = true, nil end -- opened in present, not while drawing
    imgui.SameLine()
    if (imgui.Button('Copy link##dyncopy')) then
        local ok = pcall(imgui.SetClipboardText, URL)
        note = ok and 'Link copied.' or 'The link could not be copied.'
    end
    imgui.TextDisabled(URL)
    if (note ~= nil) then imgui.Text(note) end
end

function M.present()
    if (want) then want = false; Open() end
end

M.tabs = { { name = 'Dynamis', draw = Draw } }
return M
end
