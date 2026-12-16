local script = arg[0] or ""
local script_dir = script:match("^(.*)/[^/]+$") or "."
local plugin_path = script_dir .. "/../main.lua"

local tmpbase = "/tmp/newsreader-eoa-test"
os.execute("rm -rf " .. tmpbase)
os.execute("mkdir -p " .. tmpbase .. "/src")
os.execute("mkdir -p " .. tmpbase .. "/solo")
local srcfiles = {
    { name = "a.epub", mtime = 3000 },
    { name = "b.epub", mtime = 2000 },
    { name = "c.epub", mtime = 1000 },
}
local file_mtime = {}
local dir_children = {
    [tmpbase] = { "src", "solo" },
    [tmpbase .. "/src"] = { "a.epub", "b.epub", "c.epub" },
    [tmpbase .. "/solo"] = { "only.epub" },
}
local dirset = { [tmpbase] = true, [tmpbase .. "/src"] = true, [tmpbase .. "/solo"] = true }
for _, f in ipairs(srcfiles) do
    local p = tmpbase .. "/src/" .. f.name
    local fh = io.open(p, "w")
    fh:write("x")
    fh:close()
    file_mtime[p] = f.mtime
end
local solofile = tmpbase .. "/solo/only.epub"
local solofh = io.open(solofile, "w")
solofh:write("x")
solofh:close()
file_mtime[solofile] = 500

local function strip_slash(p)
    return (tostring(p):gsub("/+$", ""))
end

local lfs_stub = {}
function lfs_stub.attributes(path, attr)
    local p = strip_slash(path)
    local mode = nil
    if file_mtime[p] then
        mode = "file"
    elseif dirset[p] then
        mode = "directory"
    end
    if attr == "mode" then
        return mode
    end
    if attr == "modification" then
        return file_mtime[p]
    end
    if mode == nil then
        return nil
    end
    return { mode = mode, modification = file_mtime[p] or 0 }
end
function lfs_stub.dir(path)
    local names = dir_children[strip_slash(path)] or {}
    local i = 0
    return function()
        i = i + 1
        return names[i]
    end
end

local function widget_module()
    local M = {}
    function M:new(t)
        local o = setmetatable(t or {}, { __index = self })
        if o.init then o:init() end
        return o
    end
    function M:extend(t)
        return setmetatable(t or {}, { __index = self })
    end
    function M:getSize()
        return { w = 10, h = 10 }
    end
    function M:paintTo() end
    function M:handleEvent() end
    return M
end

local ScreenStub = { _w = 600, _h = 800 }
function ScreenStub:getWidth() return self._w end
function ScreenStub:getHeight() return self._h end
function ScreenStub:scaleBySize(n) return n end

local UIManager = { _window_stack = {}, _queue = {}, exited = false }
function UIManager:show(w)
    table.insert(self._window_stack, { widget = w })
end
function UIManager:close(w)
    for i = #self._window_stack, 1, -1 do
        if self._window_stack[i].widget == w then
            table.remove(self._window_stack, i)
            break
        end
    end
    if #self._window_stack == 0 then
        self.exited = true
    end
end
function UIManager:getTopmostVisibleWidget()
    local e = self._window_stack[#self._window_stack]
    if e then return e.widget end
    return nil
end
function UIManager:nextTick(fn)
    table.insert(self._queue, fn)
end
UIManager.scheduleIn = function(a, b, c)
    local fn = c or b
    table.insert(UIManager._queue, fn)
end
function UIManager:setDirty() end
function UIManager:step()
    local fn = table.remove(self._queue, 1)
    if fn then fn() end
    return fn ~= nil
end
function UIManager:flush()
    local guard = 0
    while #self._queue > 0 and guard < 100 do
        guard = guard + 1
        self:step()
    end
end
function UIManager:reset()
    self._window_stack = {}
    self._queue = {}
    self.exited = false
end

local ReaderUIStub = { instance = nil, opened = nil }
function ReaderUIStub:showReader(path)
    self.opened = path
end

local generic_names = {
    "ui/widget/button",
    "ui/widget/container/centercontainer",
    "ui/widget/container/framecontainer",
    "ui/widget/container/inputcontainer",
    "ui/widget/inputdialog",
    "ui/widget/container/leftcontainer",
    "ui/widget/linewidget",
    "luasettings",
    "ui/widget/container/rightcontainer",
    "ui/widget/container/scrollablecontainer",
    "ui/widget/textboxwidget",
    "ui/widget/textwidget",
    "ui/widget/verticalgroup",
    "ui/widget/verticalspan",
    "ui/widget/container/widgetcontainer",
    "ui/widget/horizontalgroup",
    "ui/widget/horizontalspan",
    "ui/widget/iconbutton",
    "ui/widget/imagewidget",
    "ui/widget/infomessage",
    "ui/widget/buttondialog",
    "ui/widget/confirmbox",
    "ui/gesturerange",
    "logger",
    "util",
}
for _, name in ipairs(generic_names) do
    package.preload[name] = function() return widget_module() end
end
package.preload["util"] = function()
    local m = widget_module()
    m.getSafeFilename = function(s) return s end
    return m
end
package.preload["ui/uimanager"] = function() return UIManager end
package.preload["libs/libkoreader-lfs"] = function() return lfs_stub end
package.preload["apps/reader/readerui"] = function() return ReaderUIStub end
package.preload["apps/filemanager/filemanager"] = function() return { instance = nil } end
package.preload["gettext"] = function() return function(s) return s end end
package.preload["ffi/util"] = function()
    local function tpl(fmt, ...)
        local s = tostring(fmt):gsub("%%%%", "\1")
        s = s:gsub("%%%d+", "%%s")
        s = s:gsub("\1", "%%%%")
        return string.format(s, ...)
    end
    return { template = tpl }
end
package.preload["ui/bidi"] = function()
    return { filename = function(s) return tostring(s) end }
end
package.preload["ffi/blitbuffer"] = function()
    return { COLOR_WHITE = 0, COLOR_DARK_GRAY = 1 }
end
package.preload["ui/font"] = function()
    return { getFace = function(_, _, size) return { size = size or 12 } end }
end
package.preload["ui/geometry"] = function()
    return { new = function(_, t) return t end }
end
package.preload["ui/size"] = function()
    return {
        padding = { large = 12, small = 6 },
        item = { height_large = 44, height_default = 30 },
        line = { medium = 2, thin = 1 },
        span = { vertical_large = 10 },
    }
end
package.preload["datastorage"] = function()
    return {
        getSettingsDir = function() return tmpbase .. "/settings" end,
        getFullDataDir = function() return tmpbase end,
        getDataDir = function() return tmpbase end,
    }
end
package.preload["device"] = function()
    return {
        screen = ScreenStub,
        hasKeys = function() return false end,
        input = { group = { Back = {} } },
        isEmulator = function() return true end,
    }
end

local NewsReader = dofile(plugin_path)

local function new_instance(file)
    local inst = setmetatable({}, { __index = NewsReader })
    inst.news_dir = tmpbase .. "/"
    inst.view_mode = "list"
    inst.active_filter = nil
    inst.category_map = { by_source = {}, categories = {} }
    inst.nav_stack = {}
    inst.screen_widget = nil
    inst.eoa_dialog = nil
    inst.ui = { document = { file = file } }
    return inst
end

local afile = tmpbase .. "/src/a.epub"
local bfile = tmpbase .. "/src/b.epub"
local cfile = tmpbase .. "/src/c.epub"

local function contains_widget(w)
    for _, e in ipairs(UIManager._window_stack) do
        if e.widget == w then return true end
    end
    return false
end

local function find_button(dialog, text)
    for _, group in ipairs((dialog and dialog.buttons) or {}) do
        for _, b in ipairs(group) do
            if b.text == text then return b end
        end
    end
    return nil
end

local function setup_dialog(file)
    UIManager:reset()
    ReaderUIStub.opened = nil
    local inst = new_instance(file)
    local reader = { name = "readerui" }
    local enddoc = { name = "end_document" }
    ReaderUIStub.instance = reader
    UIManager:show(reader)
    UIManager:show(enddoc)
    inst:onEndOfBook()
    UIManager:flush()
    return inst, reader, enddoc
end

local passes = 0
local failures = 0
local function check(name, fn)
    local ok, err = pcall(fn)
    if ok and err == true then
        passes = passes + 1
        print("PASS " .. name)
    else
        failures = failures + 1
        print("FAIL " .. name .. " :: " .. tostring(err))
    end
end

local function expect(cond, msg)
    if not cond then error(msg, 2) end
    return true
end

check("AC1 finish screens swept, pane shown synchronously as zen_end_book", function()
    UIManager:reset()
    ReaderUIStub.opened = nil
    local inst = new_instance(bfile)
    local reader = { name = "readerui" }
    local enddoc = { name = "end_document" }
    local zen = { name = "zen_end_book" }
    ReaderUIStub.instance = reader
    UIManager:show(reader)
    UIManager:show(enddoc)
    UIManager:show(zen)
    inst:onEndOfBook()
    local dialog = inst.eoa_dialog
    expect(dialog ~= nil, "no eoa_dialog (synchronous show)")
    expect(UIManager:getTopmostVisibleWidget() == dialog, "dialog not topmost synchronously")
    expect(dialog.name == "zen_end_book", "dialog name is " .. tostring(dialog.name))
    UIManager:flush()
    expect(not contains_widget(enddoc), "end_document still on stack")
    expect(not contains_widget(zen), "zen_end_book still on stack")
    expect(contains_widget(dialog), "own dialog swept by second sweep")
    expect(inst.eoa_dialog.title ~= nil and inst.eoa_dialog.title:match("End of article") ~= nil, "dialog title mismatch")
    expect(find_button(inst.eoa_dialog, "⌂ Back to AlfaFeed") ~= nil, "missing Back to AlfaFeed button")
    expect(find_button(inst.eoa_dialog, "News list") == nil, "stale News list button present")
    expect(find_button(inst.eoa_dialog, "‹ Previous article") ~= nil, "missing Previous article button")
    expect(find_button(inst.eoa_dialog, "› Next article") ~= nil, "missing Next article button")
    expect(find_button(inst.eoa_dialog, "× Close") ~= nil, "missing Close button")
    return true
end)

check("AC1b late-arriving finish screens swept, own dialog survives", function()
    UIManager:reset()
    ReaderUIStub.opened = nil
    local inst = new_instance(bfile)
    local reader = { name = "readerui" }
    ReaderUIStub.instance = reader
    UIManager:show(reader)
    inst:onEndOfBook()
    local late_zen = { name = "zen_end_book" }
    local late_doc = { name = "end_document" }
    UIManager:show(late_zen)
    UIManager:show(late_doc)
    UIManager:flush()
    expect(not contains_widget(late_zen), "late zen_end_book still on stack")
    expect(not contains_widget(late_doc), "late end_document still on stack")
    expect(inst.eoa_dialog ~= nil and contains_widget(inst.eoa_dialog), "own dialog gone")
    return true
end)

check("AC1c single article disables Previous and Next", function()
    local inst = setup_dialog(solofile)
    local prevb = find_button(inst.eoa_dialog, "‹ Previous article")
    local nextb = find_button(inst.eoa_dialog, "› Next article")
    expect(prevb ~= nil, "missing Previous article button")
    expect(nextb ~= nil, "missing Next article button")
    expect(prevb.enabled == false, "Previous not disabled for single article")
    expect(nextb.enabled == false, "Next not disabled for single article")
    return true
end)

check("AC2 Next article opens next", function()
    local inst, reader, enddoc = setup_dialog(bfile)
    local btn = find_button(inst.eoa_dialog, "› Next article")
    expect(btn ~= nil, "missing Next article button")
    btn.callback()
    UIManager:flush()
    expect(ReaderUIStub.opened == cfile, "showReader opened " .. tostring(ReaderUIStub.opened))
    expect(not contains_widget(enddoc), "end_document still on stack")
    expect(not UIManager.exited, "app exited")
    return true
end)

check("AC2b Previous article opens previous and wraps", function()
    local inst, reader, enddoc = setup_dialog(bfile)
    local btn = find_button(inst.eoa_dialog, "‹ Previous article")
    expect(btn ~= nil, "missing Previous article button")
    btn.callback()
    UIManager:flush()
    expect(ReaderUIStub.opened == afile, "showReader opened " .. tostring(ReaderUIStub.opened))
    local wrapped = inst:prevArticlePath(afile)
    expect(wrapped == cfile, "prev wrap gave " .. tostring(wrapped))
    return true
end)

check("AC2 Back to AlfaFeed lands on list, no exit", function()
    local inst, reader, enddoc = setup_dialog(bfile)
    local dialog = inst.eoa_dialog
    local btn = find_button(dialog, "⌂ Back to AlfaFeed")
    expect(btn ~= nil, "missing Back to AlfaFeed button")
    btn.callback()
    UIManager:flush()
    expect(not UIManager.exited, "app exited (empty stack)")
    expect(not contains_widget(dialog), "dialog still on stack")
    expect(inst.screen_widget ~= nil and contains_widget(inst.screen_widget), "list screen not on stack")
    expect(not contains_widget(reader), "reader still on stack")
    expect(not contains_widget(enddoc), "end_document still on stack")
    return true
end)

check("AC3 Close button lands on list, no exit", function()
    local inst, reader, enddoc = setup_dialog(bfile)
    local dialog = inst.eoa_dialog
    local btn = find_button(dialog, "× Close")
    expect(btn ~= nil, "missing Close button")
    btn.callback()
    UIManager:flush()
    expect(not UIManager.exited, "app exited (empty stack)")
    expect(not contains_widget(dialog), "dialog still on stack")
    expect(inst.screen_widget ~= nil and contains_widget(inst.screen_widget), "list screen not on stack")
    expect(not contains_widget(reader), "reader still on stack")
    return true
end)

check("rename menu entry and fullname are AlfaFeed, entry opens list", function()
    UIManager:reset()
    ReaderUIStub.opened = nil
    local inst = new_instance(bfile)
    local reader = { name = "readerui" }
    ReaderUIStub.instance = reader
    UIManager:show(reader)
    local items = {}
    inst:addToMainMenu(items)
    expect(items.newsreader ~= nil, "no newsreader menu entry")
    expect(items.newsreader.text == "AlfaFeed", "menu text is " .. tostring(items.newsreader.text))
    local meta = dofile(script_dir .. "/../_meta.lua")
    expect(meta.fullname == "AlfaFeed", "fullname is " .. tostring(meta.fullname))
    items.newsreader.callback()
    UIManager:flush()
    expect(inst.screen_widget ~= nil and contains_widget(inst.screen_widget), "entry did not open list")
    return true
end)

check("regression non-news epub untouched", function()
    UIManager:reset()
    local inst = new_instance("/tmp/other/book.epub")
    local reader = { name = "readerui" }
    ReaderUIStub.instance = reader
    UIManager:show(reader)
    local ret = inst:onEndOfBook()
    UIManager:flush()
    expect(ret == nil, "expected nil return, got " .. tostring(ret))
    expect(inst.eoa_dialog == nil, "dialog shown for non-news file")
    expect(contains_widget(reader), "stack changed")
    return true
end)

print(string.format("passes=%d failures=%d", passes, failures))
os.execute("rm -rf " .. tmpbase)
if failures > 0 then os.exit(1) end
