local script = arg[0] or ""
local script_dir = script:match("^(.*)/[^/]+$") or "."
local plugin_path = script_dir .. "/../main.lua"

local tmpbase = "/tmp/newsreader-eoa-test"
os.execute("rm -rf " .. tmpbase)
os.execute("mkdir -p " .. tmpbase .. "/src")
local srcfiles = {
    { name = "a.epub", mtime = 3000 },
    { name = "b.epub", mtime = 2000 },
    { name = "c.epub", mtime = 1000 },
}
local file_mtime = {}
local dir_children = {
    [tmpbase] = { "src" },
    [tmpbase .. "/src"] = { "a.epub", "b.epub", "c.epub" },
}
local dirset = { [tmpbase] = true, [tmpbase .. "/src"] = true }
for _, f in ipairs(srcfiles) do
    local p = tmpbase .. "/src/" .. f.name
    local fh = io.open(p, "w")
    fh:write("x")
    fh:close()
    file_mtime[p] = f.mtime
end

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

local function find_item(widget, title)
    for _, it in ipairs((widget and widget.items) or {}) do
        if it.title == title then return it end
    end
    return nil
end

local function setup_cover(file)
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

check("AC1 end_document swept, fullscreen cover shown", function()
    local inst, reader, enddoc = setup_cover(bfile)
    expect(not contains_widget(enddoc), "end_document still on stack")
    expect(inst.screen_widget ~= nil, "no cover screen_widget")
    expect(contains_widget(inst.screen_widget), "cover not on stack")
    local d = inst.screen_widget.dimen
    expect(d and d.w == 600 and d.h == 800, "cover not fullscreen")
    expect(find_item(inst.screen_widget, "Back to News Hub") ~= nil, "missing Back to News Hub item")
    expect(find_item(inst.screen_widget, "News list") == nil, "stale News list item present")
    return true
end)

check("AC1b late-arriving end_document swept", function()
    UIManager:reset()
    ReaderUIStub.opened = nil
    local inst = new_instance(bfile)
    local reader = { name = "readerui" }
    ReaderUIStub.instance = reader
    UIManager:show(reader)
    inst:onEndOfBook()
    UIManager:step()
    local late = { name = "end_document" }
    UIManager:show(late)
    UIManager:flush()
    expect(not contains_widget(late), "late end_document still on stack")
    return true
end)

check("AC2 Next article opens next", function()
    local inst, reader, enddoc = setup_cover(bfile)
    local item = find_item(inst.screen_widget, "Next article")
    expect(item ~= nil, "missing Next article item")
    item.callback()
    UIManager:flush()
    expect(ReaderUIStub.opened == cfile, "showReader opened " .. tostring(ReaderUIStub.opened))
    expect(not contains_widget(enddoc), "end_document still on stack")
    expect(not UIManager.exited, "app exited")
    return true
end)

check("AC2b Previous article item and wrap", function()
    local inst, reader, enddoc = setup_cover(bfile)
    local item = find_item(inst.screen_widget, "Previous article")
    expect(item ~= nil, "missing Previous article item")
    item.callback()
    UIManager:flush()
    expect(ReaderUIStub.opened == afile, "showReader opened " .. tostring(ReaderUIStub.opened))
    local wrapped = inst:prevArticlePath(afile)
    expect(wrapped == cfile, "prev wrap gave " .. tostring(wrapped))
    return true
end)

check("AC2 Back to News Hub lands on list, no exit", function()
    local inst, reader, enddoc = setup_cover(bfile)
    local cover = inst.screen_widget
    local item = find_item(cover, "Back to News Hub")
    expect(item ~= nil, "missing Back to News Hub item")
    item.callback()
    UIManager:flush()
    expect(not UIManager.exited, "app exited (empty stack)")
    expect(contains_widget(inst.screen_widget), "list screen not on stack")
    expect(inst.screen_widget ~= cover, "still on cover")
    expect(not contains_widget(reader), "reader still on stack")
    expect(not contains_widget(enddoc), "end_document still on stack")
    return true
end)

check("AC3 cover on_back lands on list, no exit", function()
    local inst, reader, enddoc = setup_cover(bfile)
    local cover = inst.screen_widget
    expect(cover.on_back ~= nil, "cover on_back nil")
    cover.on_back()
    UIManager:flush()
    expect(not UIManager.exited, "app exited (empty stack)")
    expect(contains_widget(inst.screen_widget), "list screen not on stack")
    expect(inst.screen_widget ~= cover, "still on cover")
    expect(not contains_widget(reader), "reader still on stack")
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
    expect(inst.screen_widget == nil, "screen shown for non-news file")
    expect(contains_widget(reader), "stack changed")
    return true
end)

print(string.format("passes=%d failures=%d", passes, failures))
os.execute("rm -rf " .. tmpbase)
if failures > 0 then os.exit(1) end
