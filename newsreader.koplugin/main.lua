local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local DataStorage = require("datastorage")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconButton = require("ui/widget/iconbutton")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local LuaSettings = require("luasettings")
local RightContainer = require("ui/widget/container/rightcontainer")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local Screen = Device.screen
local T = require("ffi/util").template

local NewsReader = WidgetContainer:extend{
    name = "newsreader",
    settings = nil,
    settings_file = DataStorage:getSettingsDir() .. "/newsreader.lua",
    news_dir = nil,
    view_mode = "blog", -- folders | list | blog
    active_filter = nil,
    category_map = nil,
    nav_stack = nil,
    screen_widget = nil,
}

local function normalizePath(path)
    if not path or path == "" then return nil end
    path = tostring(path):gsub("/+$", "")
    if path == "" then return nil end
    return path .. "/"
end

local function basename(path) return tostring(path):match("([^/]+)$") or tostring(path) end
local function dirname(path) return tostring(path):match("^(.*)/[^/]+$") or tostring(path) end
local function lower(s) return tostring(s or ""):lower() end
local function stripExt(name) return (tostring(name):gsub("%.[^%.]+$", "")) end

local function isNewsFile(name)
    local n = lower(name)
    return n:match("%.epub$") or n:match("%.html?$") or n:match("%.cbz$") or n:match("%.pdf$") or n:match("%.md$")
end

local function fileMtime(path)
    local attr = lfs.attributes(path, "modification")
    return tonumber(attr) or 0
end

local function ageText(mtime)
    if not mtime or mtime <= 0 then return "" end
    local delta = os.time() - mtime
    if delta < 0 then delta = 0 end
    if delta < 60 then return _("just now") end
    if delta < 3600 then return T(_("%1 min ago"), math.floor(delta / 60)) end
    if delta < 86400 then return T(_("%1 h ago"), math.floor(delta / 3600)) end
    if delta < 7 * 86400 then return T(_("%1 d ago"), math.floor(delta / 86400)) end
    return os.date("%Y-%m-%d", mtime)
end

local function contains(haystack, needle)
    if not needle or needle == "" then return true end
    return lower(haystack):find(lower(needle), 1, true) ~= nil
end

local function cleanSnippet(text, n)
    if not text or text == "" then return "" end
    text = text:gsub("<!%[CDATA%[", ""):gsub("%]%]>", "")
    text = text:gsub("<script.-</script>", " ")
    text = text:gsub("<style.-</style>", " ")
    text = text:gsub("<[^>]+>", " ")
    text = text:gsub("&nbsp;", " "):gsub("&amp;", "&"):gsub("&quot;", '"')
    text = text:gsub("&#39;", "'"):gsub("&lt;", "<"):gsub("&gt;", ">")
    text = text:gsub("[%z\1-\31\127]", " ")
    text = text:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    n = n or 160
    if #text > n then text = text:sub(1, n):gsub("%s+%S*$", "") .. "…" end
    return text
end

local function epubSnippet(path, n)
    local snippet = ""
    local ok = pcall(function()
        local Reader = require("ffi/archiver").Reader
        local reader = Reader:new()
        if not reader:open(path) then return end
        local first
        for entry in reader:iterate() do
            if entry.mode == "file" then
                local lp = lower(entry.path)
                if (lp:match("%.xhtml$") or lp:match("%.html?$")) and not lp:match("toc") and not lp:match("nav") then
                    first = entry.path
                    break
                end
            end
        end
        if first then
            local content = reader:extractToMemory(first)
            if content then snippet = cleanSnippet(content, n) end
        end
        reader:close()
    end)
    if not ok then return "" end
    return snippet
end

local COVER_MAX_DIM = 1024

local function epubCoverImage(path)
    local cached
    local ok = pcall(function()
        local Reader = require("ffi/archiver").Reader
        local reader = Reader:new()
        if not reader:open(path) then return end
        local first
        for entry in reader:iterate() do
            if entry.mode == "file" then
                local lp = lower(entry.path)
                local ext = lp:match("%.png$") or lp:match("%.jpe?g$") or lp:match("%.webp$") or lp:match("%.gif$")
                if ext and not first then first = entry.path end
            end
        end
        if not first then reader:close() return end
        local base = basename(path):gsub("%.[^%.]+$", ""):gsub("[^%w%-]", "_")
        local dir = DataStorage:getDataDir() .. "/cache/newsreader_covers/"
        util.makePath(dir)
        local dest = dir .. base .. "_" .. tostring(fileMtime(path)) .. ".png"
        if lfs.attributes(dest, "mode") == "file" then cached = dest reader:close() return end
        local content = reader:extractToMemory(first)
        reader:close()
        if not content then return end
        local RenderImage = require("ui/renderimage")
        local bb = RenderImage:renderImageData(content, #content, false)
        if not bb then return end
        local w, h = bb:getWidth(), bb:getHeight()
        if w > COVER_MAX_DIM or h > COVER_MAX_DIM then
            local scale = COVER_MAX_DIM / math.max(w, h)
            bb = RenderImage:scaleBlitBuffer(bb, math.floor(w * scale), math.floor(h * scale))
        end
        bb:writePNG(dest)
        bb:free()
        if lfs.attributes(dest, "mode") == "file" then cached = dest end
    end)
    if not ok then return nil end
    return cached
end

local function readSnippetFromFile(path, n)
    local f = io.open(path, "r")
    if not f then return "" end
    local chunk = f:read(12000) or ""
    f:close()
    local lp = lower(path)
    if lp:match("%.html?$") then
        local body = chunk:match("<body[^>]*>(.*)") or chunk
        return cleanSnippet(body, n)
    end
    if lp:match("%.epub$") then
        return epubSnippet(path, n)
    end
    if lp:match("%.cbz$") or lp:match("%.pdf$") then
        return ""
    end
    return cleanSnippet(chunk, n)
end

local function findSidecarImage(path)
    local base = path:gsub("%.[^%.]+$", "")
    for idx_, ext in ipairs({".jpg", ".jpeg", ".png", ".webp"}) do
        local p = base .. ext
        if lfs.attributes(p, "mode") == "file" then return p end
    end
    local dir = dirname(path)
    for idx_, name in ipairs({"cover.jpg","cover.jpeg","cover.png","thumbnail.jpg","thumbnail.png"}) do
        local p = dir .. "/" .. name
        if lfs.attributes(p, "mode") == "file" then return p end
    end
    return nil
end

local function makeImage(path, w, h)
    if not path then return nil end
    local ok, widget = pcall(function()
        return ImageWidget:new{
            file = path,
            width = w,
            height = h,
            scale_factor = 0,
            alpha = true,
        }
    end)
    if ok and widget then return widget end
    return nil
end

local Row = InputContainer:extend{
    width = nil,
    height = nil,
    item = nil,
    on_tap = nil,
    on_hold = nil,
    show_image = false,
}

function Row:init()
    self.dimen = Geom:new{ w = self.width, h = self.height }
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    local inner_w = self.width - 2*Size.padding.large
    local left_w = 0
    local left_widget
    if self.show_image then
        left_w = math.floor(self.height * 0.78)
        local img = self.item and self.item.image_path and makeImage(self.item.image_path, left_w, left_w) or nil
        if img then
            left_widget = FrameContainer:new{
                padding = 0,
                bordersize = 1,
                color = Blitbuffer.COLOR_GRAY,
                background = Blitbuffer.COLOR_WHITE,
                CenterContainer:new{
                    dimen = Geom:new{ w = left_w, h = left_w },
                    img,
                }
            }
        else
            left_w = 0
        end
    end

    local text_w = inner_w - (left_w > 0 and (left_w + Size.padding.large) or 0)
    local title = (self.item and self.item.title) or ""
    local meta = (self.item and self.item.meta) or ""
    local snippet = (self.item and self.item.snippet) or ""

    local title_face = Font:getFace("smallinfofontbold", 18)
    local meta_face = Font:getFace("xx_smallinfofont", 14)
    local snip_face = Font:getFace("x_smallinfofont", 15)

    local title_h = math.floor(title_face.size * 2 * 1.3)
    local meta_h = math.floor(meta_face.size * 1.3)
    local text_group
    if self.show_image then
        local snip_max = self.height - title_h - meta_h - 2 * Size.span.vertical_large - 2 * Size.padding.small - Size.line.thin
        local snip_h = math.max(math.floor(snip_face.size * 1.3), math.min(snip_max, math.floor(snip_face.size * 1.3 * 3)))
        local children = {
            align = "left",
            TextBoxWidget:new{ text = title, face = title_face, width = text_w, height = title_h, line_height = 0.3 },
            VerticalSpan:new{ height = Size.span.vertical_large },
            TextWidget:new{ text = util.getSafeFilename(meta, meta), face = meta_face, max_width = text_w, truncate_left = false },
        }
        if snippet ~= "" then
            table.insert(children, VerticalSpan:new{ height = Size.span.vertical_large })
            table.insert(children, TextBoxWidget:new{ text = snippet, face = snip_face, width = text_w, height = snip_h, line_height = 0.25 })
        end
        text_group = VerticalGroup:new(children)
    else
        text_group = VerticalGroup:new{
            align = "left",
            TextWidget:new{ text = title, face = title_face, max_width = text_w },
            TextWidget:new{ text = meta, face = meta_face, max_width = text_w },
        }
    end

    local row
    if left_widget then
        row = HorizontalGroup:new{
            align = "top",
            left_widget,
            HorizontalSpan:new{ width = Size.padding.large },
            LeftContainer:new{ dimen = Geom:new{ w = text_w, h = self.height - 2*Size.padding.small }, text_group },
        }
    else
        row = LeftContainer:new{ dimen = Geom:new{ w = inner_w, h = self.height - 2*Size.padding.small }, text_group }
    end

    self[1] = FrameContainer:new{
        padding = Size.padding.small,
        padding_left = Size.padding.large,
        padding_right = Size.padding.large,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            row,
            LineWidget:new{ dimen = Geom:new{ w = self.width - 2*Size.padding.large, h = Size.line.thin }, background = Blitbuffer.COLOR_LIGHT_GRAY },
        }
    }
end

function Row:onTap(_, ges)
    if ges and ges.pos and self.dimen and self.dimen:contains(ges.pos) then
        if self.on_tap then self.on_tap() end
        return true
    end
end

function Row:onHold(_, ges)
    if ges and ges.pos and self.dimen and self.dimen:contains(ges.pos) then
        if self.on_hold then self.on_hold() end
        return true
    end
end

local NewsScreen = InputContainer:extend{
    title = "",
    items = nil,
    view_mode = "blog",
    on_back = nil,
    on_home = nil,
    on_close = nil,
    on_search = nil,
    on_toggle_view = nil,
    on_filter = nil,
    on_sync = nil,
    show_parent = nil,
}

function NewsScreen:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
    end
    self.ges_events = {
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    self:build()
end

function NewsScreen:build()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local pad = Size.padding.large
    local top_h = Size.item.height_large + Size.padding.small
    local btn_size = Size.item.height_default

    local function iconBtn(icon, cb)
        return IconButton:new{ icon = icon, width = btn_size, height = btn_size, callback = cb, show_parent = self }
    end

    local gap_w = Screen:scaleBySize(16)
    local edge_w = Screen:scaleBySize(20)
    local left_group = HorizontalGroup:new{
        align = "center",
        HorizontalSpan:new{ width = edge_w },
        iconBtn("chevron.left", function() if self.on_back then self.on_back() end end),
        HorizontalSpan:new{ width = gap_w },
        iconBtn("home", function() if self.on_home then self.on_home() end end),
    }
    local right_group = HorizontalGroup:new{
        align = "center",
        Button:new{
            text = _("Sync"),
            callback = function() if self.on_sync then self.on_sync() end end,
            bordersize = 0,
            show_parent = self,
        },
        HorizontalSpan:new{ width = gap_w },
        iconBtn("appbar.search", function() if self.on_search then self.on_search() end end),
        HorizontalSpan:new{ width = gap_w },
        iconBtn("appbar.menu", function() if self.on_filter then self.on_filter() end end),
        HorizontalSpan:new{ width = gap_w },
        iconBtn("close", function() if self.on_close then self.on_close() end end),
        HorizontalSpan:new{ width = edge_w },
    }

    local side_w = math.max(left_group:getSize().w, right_group:getSize().w)
    local title_w = sw - side_w*2 - pad*2
    local title_widget = TextWidget:new{
        text = self.title or "",
        face = Font:getFace("smallinfofontbold"),
        max_width = title_w,
    }

    local top_bar = FrameContainer:new{
        padding = Size.padding.small,
        padding_left = pad,
        padding_right = pad,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        HorizontalGroup:new{
            align = "center",
            LeftContainer:new{ dimen = Geom:new{ w = side_w, h = top_h }, left_group },
            CenterContainer:new{ dimen = Geom:new{ w = title_w, h = top_h }, title_widget },
            RightContainer:new{ dimen = Geom:new{ w = side_w, h = top_h }, right_group },
        }
    }

    local sep = LineWidget:new{ dimen = Geom:new{ w = sw, h = Size.line.medium }, background = Blitbuffer.COLOR_DARK_GRAY }

    local row_h = (self.view_mode == "blog") and math.floor(sh * 0.21) or Screen:scaleBySize(58)
    local footer_h = Size.item.height_default
    local list_h = sh - top_h - Size.line.medium - Size.padding.small - footer_h
    local all_items = self.items or {}
    local page_size = math.max(1, math.floor(list_h / row_h))
    local pages = math.max(1, math.ceil(#all_items / page_size))
    self.pages = pages
    self.page = math.min(math.max(1, self.page or 1), pages)
    local first = (self.page - 1) * page_size + 1
    local last = math.min(#all_items, self.page * page_size)
    local rows = {}
    for idx_ = first, last do
        local item = all_items[idx_]
        table.insert(rows, Row:new{
            width = sw,
            height = row_h,
            item = item,
            show_image = (self.view_mode == "blog" and item.kind == "article"),
            on_tap = item.callback,
            on_hold = item.hold_callback,
        })
    end
    if #rows == 0 then
        rows[1] = CenterContainer:new{
            dimen = Geom:new{ w = sw, h = list_h },
            TextWidget:new{ text = _("No items"), face = Font:getFace("cfont", 20) },
        }
    end

    local footer = FrameContainer:new{
        padding = Size.padding.small,
        padding_left = pad,
        padding_right = pad,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        HorizontalGroup:new{
            align = "center",
            iconBtn("chevron.left", function() self:gotoPage(self.page - 1) end),
            HorizontalSpan:new{ width = pad },
            TextWidget:new{ text = self.page .. " / " .. pages, face = Font:getFace("smallinfofont") },
            HorizontalSpan:new{ width = pad },
            iconBtn("chevron.right", function() self:gotoPage(self.page + 1) end),
        }
    }

    self[1] = FrameContainer:new{
        padding = 0,
        bordersize = 0,
        width = sw,
        height = sh,
        background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            top_bar,
            sep,
            VerticalGroup:new(rows),
            footer,
        }
    }
end

function NewsScreen:gotoPage(p)
    local pages = self.pages or 1
    p = math.min(math.max(1, p), pages)
    if p == self.page then return end
    self.page = p
    self:build()
    UIManager:setDirty(self, function() return "full", self.dimen end)
end

function NewsScreen:onSwipe(_, ges)
    if ges.direction == "west" or ges.direction == "southwest" then
        self:gotoPage((self.page or 1) + 1)
        return true
    end
    if ges.direction == "east" or ges.direction == "northeast" then
        self:gotoPage((self.page or 1) - 1)
        return true
    end
end

function NewsScreen:onShowingReader()
    if self.on_close then self.on_close() end
    return true
end

function NewsScreen:onCloseWidget()
    UIManager:setDirty(nil, "full")
end

function NewsScreen:onShow()
    UIManager:setDirty(self, function() return "full", self.dimen end)
end

function NewsScreen:paintTo(bb, x, y)
    self.dimen.x = x
    self.dimen.y = y
    InputContainer.paintTo(self, bb, x, y)
end

function NewsReader:init()
    self.settings = LuaSettings:open(self.settings_file)
    self.news_dir = normalizePath(self.settings:readSetting("news_dir")) or self:detectDefaultDir()
    self.view_mode = self.settings:readSetting("view_mode") or "blog"
    self.active_filter = self.settings:readSetting("active_filter")
    self.nav_stack = {}
    self:loadCategoryMap()
    self.ui.menu:registerToMainMenu(self)
end

function NewsReader:detectDefaultDir()
    local candidates = { DataStorage:getFullDataDir() .. "/news/", "/mnt/us/koreader/news/" }
    for idx_, p in ipairs(candidates) do
        if p and lfs.attributes(p, "mode") == "directory" then return p end
    end
    return DataStorage:getFullDataDir() .. "/news/"
end

function NewsReader:saveSettings()
    self.settings:saveSetting("news_dir", self.news_dir)
    self.settings:saveSetting("view_mode", self.view_mode)
    self.settings:saveSetting("active_filter", self.active_filter)
    self.settings:flush()
end

function NewsReader:loadCategoryMap()
    self.category_map = { by_source = {}, categories = {} }
    local candidates = {
        DataStorage:getSettingsDir() .. "/newsreader_categories.lua",
        "/mnt/us/koreader/settings/newsreader_categories.lua",
    }
    for idx_, p in ipairs(candidates) do
        local ok, t = pcall(dofile, p)
        if ok and type(t) == "table" then
            if type(t.by_source) == "table" then self.category_map.by_source = t.by_source end
            if type(t.categories) == "table" then self.category_map.categories = t.categories end
            return
        end
    end
end

function NewsReader:categoryForSource(source_name)
    local m = self.category_map and self.category_map.by_source or {}
    local n = tostring(source_name or "")
    return m[n] or m[lower(n)] or m[stripExt(n)]
end

function NewsReader:availableCategories()
    local seen, out = {}, {}
    for idx_, cat in pairs(self.category_map and self.category_map.by_source or {}) do
        local c = tostring(cat)
        if c ~= "" and not seen[c] then seen[c] = true table.insert(out, c) end
    end
    table.sort(out, function(a,b) return lower(a) < lower(b) end)
    return out
end

function NewsReader:itemMatchesFilter(source_name)
    local f = self.active_filter
    if not f or not f.value or f.value == "" then return true end
    if f.kind == "source" then return lower(source_name) == lower(f.value) end
    if f.kind == "category" then
        local cat = self:categoryForSource(source_name)
        return cat and lower(cat) == lower(f.value)
    end
    return true
end

function NewsReader:filterLabel()
    local f = self.active_filter
    if not f or not f.value or f.value == "" then return _("all") end
    return (f.kind or "filter") .. ":" .. f.value
end

function NewsReader:addToMainMenu(menu_items)
    menu_items.newsreader = {
        text = _("News reader"),
        sorting_hint = "tools",
        callback = function() self:open() end,
    }
end

function NewsReader:open()
    self.nav_stack = {}
    self:showSources()
end

function NewsReader:closeScreen()
    if self.screen_widget then
        UIManager:close(self.screen_widget)
        self.screen_widget = nil
    end
end

function NewsReader:refresh()
    local cur = self.nav_stack[#self.nav_stack]
    if not cur then self:showSources() return end
    if cur.kind == "search" then self:showSearchResults(cur.query, true) return end
    if self.view_mode == "folders" then
        if cur.kind == "source" then self:showSource(cur.source, true) return end
        self:showSources(true)
        return
    end
    if self.view_mode == "list" then
        self:showAllArticles(true)
        return
    end
    if cur.kind == "sources" then self:showSources(true) return end
    if cur.kind == "source" then self:showSource(cur.source, true) return end
    if cur.kind == "all" then self:showAllArticles(true) return end
    self:showSources()
end

function NewsReader:push(state, render_now)
    table.insert(self.nav_stack, state)
    if render_now ~= false then self:refresh() end
end

function NewsReader:goBack()
    if #self.nav_stack <= 1 then
        self:closeScreen()
        return
    end
    table.remove(self.nav_stack)
    self:refresh()
end

function NewsReader:goHome()
    self.nav_stack = {}
    self:showSources()
end

function NewsReader:listSources()
    local out = {}
    local dir = normalizePath(self.news_dir)
    if not dir or lfs.attributes(dir, "mode") ~= "directory" then return out end
    for entry in lfs.dir(dir) do
        if entry ~= "." and entry ~= ".." then
            local full = dir .. entry
            if lfs.attributes(full, "mode") == "directory" then
                local count, latest = 0, 0
                for f in lfs.dir(full) do
                    if f ~= "." and f ~= ".." and isNewsFile(f) then
                        local p = full .. "/" .. f
                        if lfs.attributes(p, "mode") == "file" then
                            count = count + 1
                            local mt = fileMtime(p)
                            if mt > latest then latest = mt end
                        end
                    end
                end
                table.insert(out, { name = entry, path = full .. "/", count = count, latest = latest })
            end
        end
    end
    table.sort(out, function(a,b)
        if (a.latest or 0) ~= (b.latest or 0) then return (a.latest or 0) > (b.latest or 0) end
        return lower(a.name) < lower(b.name)
    end)
    return out
end

function NewsReader:collectArticles(source_path, source_name)
    local items = {}
    if not source_path or lfs.attributes(source_path, "mode") ~= "directory" then return items end
    for entry in lfs.dir(source_path) do
        if entry ~= "." and entry ~= ".." and isNewsFile(entry) then
            local full = source_path .. entry
            if lfs.attributes(full, "mode") == "file" then
                local source = source_name or basename(source_path:gsub("/+$", ""))
                if self:itemMatchesFilter(source) then
                    local mtime = fileMtime(full)
                    local title = stripExt(entry)
                    local cat = self:categoryForSource(source)
                    local meta = source .. " · " .. ageText(mtime)
                    if cat and cat ~= "" then meta = meta .. " · " .. cat end
                    local snippet = readSnippetFromFile(full, 220)
                    table.insert(items, {
                        kind = "article",
                        title = title,
                        meta = meta,
                        snippet = snippet,
                        path = full,
                        source = source,
                        mtime = mtime,
                        image_path = findSidecarImage(full) or epubCoverImage(full),
                        callback = function() self:openArticle(full) end,
                        hold_callback = function() self:showArticleActions(full, title) return true end,
                    })
                end
            end
        end
    end
    table.sort(items, function(a,b)
        if (a.mtime or 0) ~= (b.mtime or 0) then return (a.mtime or 0) > (b.mtime or 0) end
        return lower(a.title) < lower(b.title)
    end)
    return items
end

function NewsReader:collectAllArticles()
    local all = {}
    local dir = normalizePath(self.news_dir)
    if not dir or lfs.attributes(dir, "mode") ~= "directory" then return all end
    local function walk(path, source_name)
        for entry in lfs.dir(path) do
            if entry ~= "." and entry ~= ".." then
                local full = path .. entry
                local mode = lfs.attributes(full, "mode")
                if mode == "directory" then
                    walk(full .. "/", entry)
                elseif mode == "file" and isNewsFile(entry) then
                    local source = source_name or _("Unsorted")
                    if self:itemMatchesFilter(source) then
                        local mtime = fileMtime(full)
                        local title = stripExt(entry)
                        local cat = self:categoryForSource(source)
                        local meta = source .. " · " .. ageText(mtime)
                        if cat and cat ~= "" then meta = meta .. " · " .. cat end
                        local snippet = readSnippetFromFile(full, 220)
                        table.insert(all, {
                            kind = "article",
                            title = title,
                            meta = meta,
                            snippet = snippet,
                            path = full,
                            source = source,
                            mtime = mtime,
                            image_path = findSidecarImage(full) or epubCoverImage(full),
                            callback = function() self:openArticle(full) end,
                            hold_callback = function() self:showArticleActions(full, title) return true end,
                        })
                    end
                end
            end
        end
    end
    walk(dir, nil)
    table.sort(all, function(a,b)
        if (a.mtime or 0) ~= (b.mtime or 0) then return (a.mtime or 0) > (b.mtime or 0) end
        return lower(a.title) < lower(b.title)
    end)
    return all
end

function NewsReader:syncNow()
    local NetworkMgr = require("ui/network/manager")
    NetworkMgr:runWhenOnline(function()
        local loading = InfoMessage:new{ text = _("Syncing news…") }
        UIManager:show(loading)
        UIManager:scheduleIn(1, function()
            UIManager:close(loading)
            local path = DataStorage:getDataDir() .. "/plugins/news-hub.koplugin/main.lua"
            local ok, NewsHub = pcall(dofile, path)
            if not ok or type(NewsHub) ~= "table" then
                UIManager:show(InfoMessage:new{
                    text = T(_("News Hub sync unavailable: %1"), tostring(NewsHub)),
                    timeout = 3,
                })
                return
            end
            local plugin = NewsHub:new({})
            local result = plugin:sync(self.news_dir)
            self:refresh()
            UIManager:show(InfoMessage:new{
                text = T(_("Synced: +%1 new, %2 total"), result.added, result.total),
                timeout = 3,
            })
        end)
    end)
end

function NewsReader:makeScreen(title, items)
    self:closeScreen()
    local screen
    screen = NewsScreen:new{
        title = title,
        items = items,
        view_mode = self.view_mode,
        on_back = function() self:goBack() end,
        on_home = function() self:goHome() end,
        on_close = function() self:closeScreen() end,
        on_search = function() self:openSearch() end,
        on_filter = function() self:openViewFilterDialog() end,
        on_sync = function() self:syncNow() end,
        show_parent = self,
    }
    self.screen_widget = screen
    UIManager:show(screen)
end

function NewsReader:showSources(keep_stack)
    if not keep_stack then self.nav_stack = {{kind="sources"}} end
    local sources = self:listSources()
    if self.view_mode == "list" or self.view_mode == "blog" then
        return self:showAllArticles()
    end
    local items = {}
    local all = self:collectAllArticles()
    table.insert(items, {
        kind = "folder",
        title = _("All articles"),
        meta = T(_("%1 articles · filter: %2"), #all, self:filterLabel()),
        snippet = _("Browse every downloaded article in one list."),
        callback = function() self:push({kind="all"}) end,
    })
    for idx_, src in ipairs(sources) do
        local cat = self:categoryForSource(src.name)
        local meta = T(_("%1 articles · %2"), src.count, ageText(src.latest))
        if cat and cat ~= "" then meta = meta .. " · " .. cat end
        table.insert(items, {
            kind = "folder",
            title = src.name,
            meta = meta,
            snippet = _("Open this source folder."),
            path = src.path,
            callback = function() self:push({kind="source", source=src}) end,
            hold_callback = function() self:openFolderInFM(src.path) return true end,
        })
    end
    self:makeScreen(T(_("News · %1 sources"), #sources), items)
end

function NewsReader:showSource(source, keep_stack)
    if not keep_stack then self.nav_stack = {{kind="source", source=source}} end
    local items = {}
    local articles = self:collectArticles(source.path, source.name)
    for idx_, a in ipairs(articles) do table.insert(items, a) end
    self:makeScreen(T(_("%1 · %2 items"), source.name, #items), items)
end

function NewsReader:showAllArticles(keep_stack)
    if not keep_stack then self.nav_stack = {{kind="all"}} end
    local items = self:collectAllArticles()
    self:makeScreen(T(_("All articles · %1"), #items), items)
end

function NewsReader:showSearchResults(query, keep_stack)
    if not keep_stack then self.nav_stack = {{kind="search", query=query}} end
    local all = self:collectAllArticles()
    local items = {}
    for idx_, it in ipairs(all) do
        if contains(it.title, query) or contains(it.source, query) or contains(it.snippet, query) then
            table.insert(items, it)
        end
    end
    self:makeScreen(T(_("Search: %1 (%2)"), query, #items), items)
end

function NewsReader:openSearch()
    local dialog
    dialog = InputDialog:new{
        title = _("Search news"),
        input = self.search_query or "",
        buttons = {
            {
                { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
                { text = _("Search"), is_enter_default = true, callback = function()
                    local q = dialog:getInputText() or ""
                    UIManager:close(dialog)
                    self.search_query = q
                    self:push({kind="search", query=q})
                end },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function NewsReader:openViewFilterDialog()
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local function apply()
        if dialog then UIManager:close(dialog) end
        self:saveSettings()
        self:refresh()
    end
    local buttons = {
        {
            { text = (self.view_mode == "folders" and "✓ " or "") .. _("Folders"), callback = function() self.view_mode = "folders"; apply() end },
            { text = (self.view_mode == "list" and "✓ " or "") .. _("List (all files)"), callback = function() self.view_mode = "list"; apply() end },
            { text = (self.view_mode == "blog" and "✓ " or "") .. _("Blog cards"), callback = function() self.view_mode = "blog"; apply() end },
        },
        {
            { text = _("Clear filter"), callback = function() self.active_filter = nil; apply() end },
        },
    }
    local cats = self:availableCategories()
    if #cats > 0 then
        table.insert(buttons, {{ text = _("— FreshRSS categories —"), enabled = false, callback = function() end }})
        for idx_, c in ipairs(cats) do
            local label = ((self.active_filter and self.active_filter.kind == "category" and self.active_filter.value == c) and "✓ " or "") .. c
            table.insert(buttons, {{ text = label, callback = function() self.active_filter = { kind="category", value=c }; apply() end }})
        end
    end
    local sources = self:listSources()
    if #sources > 0 then
        table.insert(buttons, {{ text = _("— Source folders —"), enabled = false, callback = function() end }})
        for i, src in ipairs(sources) do
            if i > 30 then break end
            local label = ((self.active_filter and self.active_filter.kind == "source" and self.active_filter.value == src.name) and "✓ " or "") .. src.name
            table.insert(buttons, {{ text = label, callback = function() self.active_filter = { kind="source", value=src.name }; apply() end }})
        end
    end
    table.insert(buttons, {{ text = _("Close"), callback = function() UIManager:close(dialog) end }})
    dialog = ButtonDialog:new{ title = T(_("View & filters · %1"), self.view_mode), buttons = buttons }
    UIManager:show(dialog)
end

function NewsReader:isNewsEpub(path)
    if not path then return false end
    if not lower(path):match("%.epub$") then return false end
    local dir = normalizePath(self.news_dir)
    if not dir then return false end
    return path:sub(1, #dir) == dir
end

function NewsReader:nextArticlePath(current)
    local dir = dirname(current) .. "/"
    local source = basename(dir:gsub("/+$", ""))
    local items = self:collectArticles(dir, source)
    for idx_, it in ipairs(items) do
        if it.path == current then
            local nxt = items[idx_ + 1] or items[1]
            if nxt and nxt.path ~= current then return nxt.path end
            return nil
        end
    end
    return nil
end

function NewsReader:prevArticlePath(current)
    local dir = dirname(current) .. "/"
    local source = basename(dir:gsub("/+$", ""))
    local items = self:collectArticles(dir, source)
    for idx_, it in ipairs(items) do
        if it.path == current then
            local prv = items[idx_ - 1] or items[#items]
            if prv and prv.path ~= current then return prv.path end
            return nil
        end
    end
    return nil
end

function NewsReader:backToNewsList()
    self:closeEndDocumentWidgets()
    self:open()
    local ReaderUI = require("apps/reader/readerui")
    local reader = ReaderUI.instance
    if reader then UIManager:close(reader) end
end

function NewsReader:closeEndDocumentWidgets()
    local stack = UIManager._window_stack
    if type(stack) == "table" then
        for idx_ = #stack, 1, -1 do
            local entry = stack[idx_]
            local widget = entry and (entry.widget or entry)
            local is_finish = widget and (widget.name == "end_document" or widget.name == "zen_end_book")
            if is_finish and widget ~= self.eoa_dialog then UIManager:close(widget) end
        end
        return
    end
    for _ = 1, 5 do
        local top = UIManager:getTopmostVisibleWidget()
        local is_finish = top and (top.name == "end_document" or top.name == "zen_end_book")
        if not is_finish or top == self.eoa_dialog then break end
        UIManager:close(top)
    end
end

function NewsReader:showEndOfArticleDialog(current, prev_path, next_path)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local function closeDialog()
        if dialog then UIManager:close(dialog) end
    end
    dialog = ButtonDialog:new{
        name = "zen_end_book",
        title = T(_("End of article\n%1"), BD.filename(basename(current))),
        buttons = {
            {
                {
                    text = _("‹ Previous article"),
                    enabled = prev_path ~= nil,
                    callback = function()
                        closeDialog()
                        self:closeEndDocumentWidgets()
                        self:closeScreen()
                        self:openArticle(prev_path)
                    end,
                },
                {
                    text = _("› Next article"),
                    enabled = next_path ~= nil,
                    callback = function()
                        closeDialog()
                        self:closeEndDocumentWidgets()
                        self:closeScreen()
                        self:openArticle(next_path)
                    end,
                },
            },
            { { text = _("⌂ Back to News Hub"), callback = function() closeDialog(); self:backToNewsList() end } },
            { { text = _("× Close"), callback = function() closeDialog(); self:backToNewsList() end } },
        },
    }
    self.eoa_dialog = dialog
    UIManager:show(dialog)
    return dialog
end

function NewsReader:onEndOfBook()
    local document = self.ui and self.ui.document
    if not document or not self:isNewsEpub(document.file) then return end
    local current = document.file
    local next_path = self:nextArticlePath(current)
    local prev_path = self:prevArticlePath(current)
    self:closeEndDocumentWidgets()
    self:showEndOfArticleDialog(current, prev_path, next_path)
    UIManager:nextTick(function()
        self:closeEndDocumentWidgets()
    end)
    return true
end

function NewsReader:openArticle(path)
    if not path then return end
    self:closeScreen()
    local ReaderUI = require("apps/reader/readerui")
    ReaderUI:showReader(path)
end

function NewsReader:openFolderInFM(path)
    if not path then return end
    local FileManager = require("apps/filemanager/filemanager")
    if FileManager.instance then
        FileManager.instance:reinit(path)
    else
        FileManager:showFiles(path)
    end
end

function NewsReader:showArticleActions(path, title)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    dialog = ButtonDialog:new{
        title = title or basename(path),
        buttons = {
            {
                { text = _("Open"), callback = function() UIManager:close(dialog); self:openArticle(path) end },
                { text = _("Delete"), callback = function() UIManager:close(dialog); self:confirmDelete(path) end },
            },
            {
                { text = _("Show in file manager"), callback = function() UIManager:close(dialog); self:openFolderInFM(dirname(path) .. "/") end },
            },
            { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } },
        },
    }
    UIManager:show(dialog)
    return true
end

function NewsReader:confirmDelete(path)
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
        text = T(_("Delete this article?\n\n%1"), BD.filename(basename(path))),
        ok_text = _("Delete"),
        ok_callback = function()
            local ok, err = os.remove(path)
            if ok then
                UIManager:show(InfoMessage:new{ text = _("Deleted."), timeout = 2 })
                self:refresh()
            else
                UIManager:show(InfoMessage:new{ text = T(_("Delete failed: %1"), tostring(err)) })
            end
        end,
    })
end

return NewsReader
