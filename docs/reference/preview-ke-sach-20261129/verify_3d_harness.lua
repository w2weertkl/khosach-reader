#!/usr/bin/env lua5.1
-- Harness host-side cho 2-04-bookshelf (đường 3D B1): stub toàn bộ KOReader,
-- thực thi update()/paintTo() thật và assert thứ tự/toạ độ blit.
-- Chạy: docker run --rm -v /data/reader:/r -v <dir-chua-file>:/h debian:stable-slim \
--         bash -c 'apt-get install -y -qq lua5.1 >/dev/null && lua5.1 /h/verify_3d_harness.lua'
local PASS, FAIL = 0, 0
local function check(c, msg)
    if c then PASS = PASS + 1; print("PASS " .. msg)
    else FAIL = FAIL + 1; print("FAIL " .. msg) end
end

-- ---------- stub hạ tầng ----------
local function widget_class(name)
    local c = { __classname = name }
    c.__index = c
    function c:new(o)
        o = o or {}
        setmetatable(o, self)
        if o.init then o:init() end
        return o
    end
    function c:extend(t)
        t = t or {}
        setmetatable(t, self)
        t.__index = t
        t.__classname = name .. "+"
        return t
    end
    function c:init() end
    function c:free() end
    function c:getSize()
        return { w = self.width or 0, h = self.height or 0 }
    end
    return c
end

local FrameContainer = widget_class("FrameContainer")
local CenterContainer = widget_class("CenterContainer")
local BottomContainer = widget_class("BottomContainer")
local VerticalGroup = widget_class("VerticalGroup")
local VerticalSpan = widget_class("VerticalSpan")
local HorizontalGroup = widget_class("HorizontalGroup")
local HorizontalSpan = widget_class("HorizontalSpan")
local TextBox = widget_class("TextBox")

local paint_log = {}
local function fake_screen_bb()
    return {
        lightenRect = function(_, ...) table.insert(paint_log, { "lightenRect", ... }) end,
        paintRect = function(_, ...) table.insert(paint_log, { "paintRect", ... }) end,
        pmulalphablitFrom = function(_, ...) table.insert(paint_log, { "pmul", ... }) end,
        alphablitFrom = function(_, ...) table.insert(paint_log, { "alpha", ... }) end,
        blitFrom = function(_, ...) table.insert(paint_log, { "blit", ... }) end,
    }
end
local function fake_bb(w, h, btype)
    return {
        w = w, h = h, _btype = btype or "BB8A",
        getWidth = function(self) return self.w end,
        getHeight = function(self) return self.h end,
        getType = function(self) return self._btype end,
        free = function(self) self._freed = true end,
    }
end

local Blitbuffer = {
    COLOR_BLACK = 0, COLOR_GRAY = 1, COLOR_WHITE = 2, COLOR_DARK_GRAY = 3,
    TYPE_BB8A = "BB8A", TYPE_BBRGB32 = "BBRGB32", TYPE_BB8 = "BB8",
    colorFromString = function(s) return s end,
}
local Geom = {
    new = function(_, t) return { x = t.x or 0, y = t.y or 0, w = t.w or 0, h = t.h or 0 } end,
}
local Screen = { scaleBySize = function(_, px) return px * 2 end }
local device = { screen = Screen }
local Font = { getFace = function(_, _) return {} end }
local logger = setmetatable({}, { __index = function(_, _) return function() end end })
_G.G_reader_settings = { readSetting = function(_, _) return nil end }

local __patchfn = nil
local userpatch = {
    registerPatchPluginFunc = function(...)
        local a = { ... }
        for _, v in ipairs(a) do
            if type(v) == "function" then __patchfn = v end
        end
    end,
    getUpValue = function(a, b)
        local name = b or a
        if name == "MosaicMenuItem" then return _G.__FakeClass end
        return nil
    end,
    replaceUpValue = function() return true end,
}
local ReadCollection = { isFileInCollections = function() return false end }
local BookInfoManager = {
    getSetting = function() return nil end,
    saveSetting = function() return true end,
}
local UIManager
UIManager = { _tick = nil,
    nextTick = function(_, fn) UIManager._tick = fn end }
local render_calls = {}
local RenderImage = {
    renderImageFile = function(_, path)
        render_calls[#render_calls + 1] = path
        return fake_bb(10, 10, "BB8A")
    end,
}

-- ImageWidget stub: mô phỏng free/_render/scale
local ImageWidget = widget_class("ImageWidget")
function ImageWidget:free()
    if self._bb and self._bb_disposable ~= false then self._bb._freed = true end
    self._bb = nil
    self.scale_factor = self._initial_scale_factor
end
function ImageWidget:_render()
    if self._bb then return end
    self._initial_scale_factor = self.scale_factor
    local bw, bh = self.image:getWidth(), self.image:getHeight()
    self._bb = fake_bb(math.floor(bw * (self.scale_factor or 1)),
        math.floor(bh * (self.scale_factor or 1)), "BB8A")
    self._bb_disposable = true
end

local IconWidget = widget_class("IconWidget")
function IconWidget:paintTo(bb, x, y)
    table.insert(paint_log, { "ribbon", x, y, self.width, self.height })
end

local preload = {
    ["logger"] = logger,
    ["userpatch"] = userpatch,
    ["device"] = device,
    ["ffi/blitbuffer"] = Blitbuffer,
    ["ui/geometry"] = Geom,
    ["ui/font"] = Font,
    ["ui/widget/container/framecontainer"] = FrameContainer,
    ["ui/widget/container/centercontainer"] = CenterContainer,
    ["ui/widget/container/bottomcontainer"] = BottomContainer,
    ["ui/widget/verticalgroup"] = VerticalGroup,
    ["ui/widget/verticalspan"] = VerticalSpan,
    ["ui/widget/horizontalgroup"] = HorizontalGroup,
    ["ui/widget/horizontalspan"] = HorizontalSpan,
    ["ui/widget/textboxwidget"] = TextBox,
    ["ui/widget/iconwidget"] = IconWidget,
    ["readcollection"] = ReadCollection,
    ["ui/renderimage"] = RenderImage,
    ["bookinfomanager"] = BookInfoManager,
    ["ui/uimanager"] = UIManager,
}
local orig_require = require
_G.require = function(name)
    if preload[name] ~= nil then return preload[name] end
    error("module not stubbed: " .. tostring(name))
end

-- ---------- fake mosaicmenu ----------
local FakeClass = {}
_G.__FakeClass = FakeClass
FakeClass.__index = FakeClass
function FakeClass:update()
    local dimen = Geom:new{ w = self.width, h = self.height }
    local border_size = 2
    local widget
    if not self.is_directory then
        local image = ImageWidget:new{
            image = fake_bb(600, 800, "BB8A"),
            scale_factor = 0.5,
        }
        image:_render()
        image._bb_disposable = false -- giả cover_bb dùng chung (không được free)
        widget = CenterContainer:new{
            dimen = dimen,
            FrameContainer:new{
                width = self.width, height = self.height,
                margin = 0, padding = 0, bordersize = border_size,
                image,
            },
        }
    else
        widget = CenterContainer:new{ dimen = dimen }
    end
    self._underline_container = { [1] = widget }
    self[1] = self._underline_container
end
function FakeClass:paintTo(bb, x, y)
    table.insert(paint_log, { "orig_paint", x, y })
end
local _MosaicMenuItem = FakeClass
local function fake_builder() return _MosaicMenuItem end
local FakeMosaicMenu = { _simpleui_native_build = fake_builder }
preload["mosaicmenu"] = FakeMosaicMenu

-- ---------- nạp patch thật ----------
local PATCH = os.getenv("PATCH_3D") or "/r/deploy/patches/2-04-bookshelf.lua"
local chunk, err = loadfile(PATCH)
assert(chunk, "loadfile: " .. tostring(err))
chunk()
assert(__patchfn, "patch chưa register")
__patchfn({}) -- plugin giả
if UIManager._tick then pcall(UIManager._tick) end -- (f) refresh — require filemanager fail là ok

local function new_item(w, h, is_dir)
    local it = { width = w, height = h, is_directory = is_dir,
        status = nil, percent_finished = nil, filepath = "/a/b.epub" }
    setmetatable(it, { __index = FakeClass })
    return it
end

-- ---------- test 1: sách 405×507 → surgery + paint 3D ----------
print("== test 1: book 405x507 ==")
local it = new_item(405, 507, false)
it:update()
local w = it._underline_container[1]
check(w.__bookshelf_3d == true, "cờ 3D đã set")
local vg = w[1]
check(vg.__classname == "VerticalGroup", "nhánh bìa thành VerticalGroup")
check(vg[1].__classname == "VerticalSpan" and vg[1].width == 80, "span dọc 80px")
local hg = vg[2]
check(hg.__classname == "HorizontalGroup", "có HorizontalGroup")
check(hg[1].__classname == "HorizontalSpan" and hg[1].width == 64, "span ngang 64px")
local frame = hg[2]
check(frame.width == 281 and frame.height == 422, "khung bìa 281x422")
local img = frame[1]
local expect_sf = math.min((281 - 4) / 600, (422 - 4) / 800)
check(math.abs((img.scale_factor or 0) - expect_sf) < 1e-9,
    string.format("ImageWidget rescale sf=%.4f", img.scale_factor or -1))
check(img._bb ~= nil and img._bb.w == math.floor(600 * expect_sf), "bb render lại đúng cỡ")

paint_log = {}
it:paintTo(fake_screen_bb(), 100, 200)
check(paint_log[1][1] == "orig_paint", "orig_paint chạy trước")
check(paint_log[2][1] == "pmul" and paint_log[2][3] == 0 and paint_log[2][4] == 701,
    "kệ blit tại (0, y+501)")
check(paint_log[3][1] == "pmul" and paint_log[3][3] == 100 and paint_log[3][4] == 200,
    "overlay blit tại (x, y) sau kệ")
check(#paint_log == 3, "không vẽ gì thừa (ribbon nil)")

-- ---------- test 2: thư mục → folder overlay ----------
print("== test 2: directory 405x507 ==")
local d = new_item(405, 507, true)
d:update()
check(d._underline_container[1][1].__classname == "VerticalSpan", "widget thư mục ẩn")
paint_log = {}
d:paintTo(fake_screen_bb(), 47, 601)
local kinds = {}
for _, e in ipairs(paint_log) do kinds[#kinds + 1] = e[1] end
check(#paint_log == 3 and paint_log[2][1] == "pmul" and paint_log[3][4] == 601,
    "thư mục: kệ + folder overlay")

-- ---------- test 3: ô lạ cỡ → legacy ----------
print("== test 3: legacy 312x510 ==")
local l = new_item(312, 510, false)
l:update()
check(l._underline_container[1].__classname == "CenterContainer", "giữ CenterContainer cũ")
check(l._underline_container.__bookshelf_3d == nil, "không cờ 3D")
paint_log = {}
-- target giả để legacy không crash (dimen)
l[1][1][1] = { dimen = { x = 1, y = 2, w = 3, h = 4 } }
l:paintTo(fake_screen_bb(), 10, 20)
local has_rect = false
for _, e in ipairs(paint_log) do if e[1] == "paintRect" then has_rect = true end end
check(has_rect, "legacy vẫn paintRect kệ/gáy")

print(string.format("RESULT: %d PASS, %d FAIL", PASS, FAIL))
os.exit(FAIL == 0 and 0 or 1)
