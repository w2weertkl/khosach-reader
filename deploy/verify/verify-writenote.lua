--[[--
Verify plugin writenote (M1: chữ + M2: canvas) — lua5.1, không cần thiết bị.

Bao phủ (gọi HÀM THẬT, không chỉ grep nguồn):
  A. syntax toàn bộ 9 file plugin (loadfile)
  B. note_actions.open — mọi nhánh lỗi + nhánh mở dialog (M1)
  C. main.lua — đăng ký nút, key thứ tự, enabled, callback (M1)
  D. _meta + guards (no-flashcard, không gán note trực tiếp, không đụng my_ai)
  E. strokes.lua — route contract (down/move/up/id đổi/nhảy toạ độ/nhiều slot/
     dominance), clip, sampling, undo/redo (kể cả case erase nhiều nét
     nhiều lượt), validate schema, marker, layout letterbox, set_ref
  F. draw_store.lua — save/load fs thật (tmp+rename), corrupt KHÔNG ghi đè
     (corrupt_exists / id_mismatch / force+backup), path traversal, list_ids
  G. stylus.lua — register/unregister sở hữu callback, snapshot contact đang
     dở, handle_slot contract (tool lọc/rect nil/dominate/down-outside/pre_active),
     handle_gesture fallback ngón tay (touch/pan/tap/swipe/two_finger),
     đối chiếu ev_slots để đóng contact bị cancel (bug B: tay↔bút mất nét)
  H. save_actions.lua — hợp đồng 2 nơi với MOCK annotation event (counter
     AnnotationsModified, PDF content, datetime path), verify fail-closed,
     force+backup, idempotent retry
  I. main.lua M2 — cờ mặc định bật (nilOrTrue), tắt→M1, bật→chooser, open_canvas (capture/
     document_id/anchor/orphan/corrupt/id_mismatch), on_save flow đầy đủ,
     reopen từ marker, menu toggle
  J. canvas.lua THẬT (không stub) — init không args, paintTo, hợp đồng
     refresh region (bug #4 openIntersectWith), gesture ngón, stylus
     lifecycle, do_save/request_cancel (UI path)
  K. note_hook.lua — nút "Xem bản vẽ" trong cửa sổ ghi chú (editor InputDialog
     + TextViewer note view), chỉ hiện khi annotation CÓ marker, callback mở
     canvas CHỈ XEM, idempotent/không chồng hook

Chạy (cwd = deploy/): lua5.1 verify/verify-writenote.lua
Exit: 0 = pass, 1 = có fail.
]]

local passed, failed = 0, 0
local function check(cond, name)
    if cond then
        passed = passed + 1
        print("PASS " .. name)
    else
        failed = failed + 1
        print("FAIL " .. name)
    end
end

local PLUGIN_DIR = "plugins/writenote.koplugin"
package.path = PLUGIN_DIR .. "/?.lua;" .. package.path

-- KOReader có sẵn module "json" (thirdparty); container không có → dùng bản
-- JSON lib để test (tải 1 lần vào /tmp/opencode hoặc mount qua /t).
local json_candidates = { "/t/json.lua", "/tmp/opencode/json.lua" }
local json_found
for _, path in ipairs(json_candidates) do
    local f = io.open(path, "r")
    if f then
        f:close()
        package.path = (path:gsub("json%.lua$", "?.lua")) .. ";" .. package.path
        json_found = true
        break
    end
end
if not json_found or not pcall(require, "json") then
    print("SKIP: chưa có JSON lib cho test (cần /tmp/opencode/json.lua)")
    os.exit(2)
end

-- tmp roots (đều start với prefix này — cleanup có guard)
local TMP_PREFIX = "/tmp/opencode/wn-verify-"
local tmp_counter = 0
local function make_tmp()
    tmp_counter = tmp_counter + 1
    local dir = TMP_PREFIX .. os.time() .. "-" .. tmp_counter
    os.execute("mkdir -p '" .. dir .. "'")
    return dir
end
local TMP_DIRS = {}
local function tmp()
    local d = make_tmp()
    TMP_DIRS[#TMP_DIRS + 1] = d
    return d
end

--------------------------------------------------------------------------------
-- Stub môi trường KOReader
--------------------------------------------------------------------------------

package.preload["gettext"] = function()
    return function(s) return s end
end
package.preload["logger"] = function()
    return { warn = function() end, dbg = function() end, info = function() end, err = function() end }
end

local LAST_NOTIFICATION, LAST_SHOWN
local SHOWN_LIST = {}
package.preload["ui/widget/notification"] = function()
    return { new = function(_, t) return t end }
end
package.preload["ui/uimanager"] = function()
    local visible_stack = {} -- mô phỏng _window_stack: show/close thật
    local M
    M = {
        show = function(_, w)
            LAST_SHOWN = w
            -- CHỈ widget có text (Notification/ConfirmBox/InfoMessage) mới
            -- ghi LAST_NOTIFICATION — show CanvasDialog/chooser không đè.
            if type(w) == "table" and type(w.text) == "string" then
                LAST_NOTIFICATION = w
            end
            SHOWN_LIST[#SHOWN_LIST + 1] = w
            if type(w) == "table" then
                visible_stack[#visible_stack + 1] = w
                local ws = M._window_stack
                if ws then ws[#ws + 1] = { widget = w } end
            end
        end,
        close = function(_, w)
            -- giống UIM:close(widget): bỏ đúng widget khỏi stack
            if w == nil then return end
            local ws = M._window_stack
            if ws then
                for i = #ws, 1, -1 do
                    if ws[i].widget == w then table.remove(ws, i) end
                end
            end
            for i = #visible_stack, 1, -1 do
                if visible_stack[i] == w then
                    table.remove(visible_stack, i)
                    return
                end
            end
        end,
        getTopmostVisibleWidget = function()
            for i = #visible_stack, 1, -1 do
                local w = visible_stack[i]
                if not (type(w) == "table" and w.invisible) then return w end
            end
        end,
    }
    M._window_stack = {}   -- {widget=} như UIManager thật (find_dialog dùng)
    -- Refresh queue mô phỏng NGUYÊN trạng thái uimanager._refresh (uimanager.lua
    -- 1256-1285): stack rỗng → enqueue (chỉ đọc field); stack CÓ pending →
    -- gọi region:openIntersectWith(...) → table thô (thiếu metatable Geom) sẽ
    -- ném đúng lỗi máy thật: "attempt to call method 'openIntersectWith'".
    -- Đây là hợp đồng region mà mọi setDirty phải tuân (bug #4 trên Tab8C).
    M.__stack = {}
    function M:seed_refresh(region)
        -- pending có field x/y/w/h như button dimen thật — pending là ĐỐI TỐNG,
        -- không bao giờ bị gọi method (đúng như máy).
        table.insert(self.__stack,
            region or { x = 0, y = 0, w = 10, h = 10 })
    end
    function M:setDirty(widget, mode, region, dither)
        if region == nil then return end
        for i, pending in ipairs(self.__stack) do
            if type(region.openIntersectWith) ~= "function" then
                -- đúng thông điệp lỗi của uimanager.lua:1269
                error("attempt to call method 'openIntersectWith' (a nil value)", 0)
            end
            if region:openIntersectWith(pending) then
                table.remove(self.__stack, i) -- combine → gộp như máy
                break
            end
        end
        table.insert(self.__stack, region)
    end
    return M
end

-- WidgetContainer:extend{...} → class có :new{...} — đúng widget.lua:40-47:
--   o = self:extend(o); if o._init then o:_init() end; if o.init then o:init() end
-- (cả 2 gọi KHÔNG truyền tham số — hợp đồng bug #3)
package.preload["ui/widget/container/widgetcontainer"] = function()
    local base = {}
    function base:extend(t)
        local cls = {}
        for k, v in pairs(t) do cls[k] = v end
        setmetatable(cls, { __index = base })
        function cls:new(attr)
            local inst = setmetatable({}, { __index = cls })
            for k, v in pairs(attr or {}) do inst[k] = v end
            if inst._init then inst:_init() end
            if inst.init then inst:init() end
            return inst
        end
        return cls
    end
    return base
end

-- ButtonDialog / ConfirmBox: new() trả table thô (giữ buttons/callback)
package.preload["ui/widget/buttondialog"] = function()
    return { new = function(_, t) return t end }
end
package.preload["ui/widget/confirmbox"] = function()
    return { new = function(_, t) return t end }
end

-- ===== Stub hợp đồng cho canvas.lua (section J — test canvas THẬT) =====

-- ui/geometry: Geom như geometry.lua (metatable + __index → instance có method)
package.preload["ui/geometry"] = function()
    local Geom = { x = 0, y = 0, w = 0, h = 0 }
    function Geom:new(o)
        o = o or { x = 0, y = 0, w = 0, h = 0 }
        setmetatable(o, self)
        self.__index = self
        return o
    end
    function Geom:notOpenIntersectWith(b)
        if not b then return true end
        return self.x >= b.x + b.w or b.x >= self.x + self.w
            or self.y >= b.y + b.h or b.y >= self.y + self.h
    end
    function Geom:openIntersectWith(b)
        return not self:notOpenIntersectWith(b)
    end
    return Geom
end

-- device: screen 1404x1872 (Tab8C) + input có stylus contract của stylus.lua
package.preload["device"] = function()
    local input = {
        ev_slots = {},
        group = { Back = { "Back" } },
        stylus_callback = nil,
        registerStylusCallback = function(self, cb) self.stylus_callback = cb end,
        unregisterStylusCallback = function(self) self.stylus_callback = nil end,
    }
    return {
        screen = {
            getWidth = function() return 1404 end,
            getHeight = function() return 1872 end,
        },
        hasKeys = function() return true end,
        input = input,
    }
end

-- ui/size: chỉ những gì canvas dùng (padding.default)
package.preload["ui/size"] = function()
    return { padding = { default = 10 } }
end

-- ffi/blitbuffer: hằng màu + paintRect ghi nhận (test đếm nét đã vẽ)
package.preload["ffi/blitbuffer"] = function()
    return {
        COLOR_BLACK = 0x00,
        COLOR_GRAY_5 = 0x55,
        COLOR_GRAY_9 = 0x99,
        COLOR_WHITE = 0xFF,
        COLOR_GRAY_B = 0x77,
    }
end

-- ffi/util: template("%1") như KOReader
package.preload["ffi/util"] = function()
    return {
        template = function(fmt, a1)
            return (tostring(fmt):gsub("%%1", tostring(a1)))
        end,
    }
end

-- inputcontainer: extend riêng (parent = M, KHÔNG nhảy về widgetcontainer base)
-- + _init như inputcontainer.lua:57-71 (key_events/ges_events trước init)
package.preload["ui/widget/container/inputcontainer"] = function()
    local M = {}
    function M:_init()
        if not self.key_events then self.key_events = {} end
        if not self.ges_events then self.ges_events = {} end
        self._zones = {}
        self._ordered_touch_zones = {}
    end
    function M:extend(t)
        local cls = {}
        for k, v in pairs(t or {}) do cls[k] = v end
        setmetatable(cls, { __index = M })
        function cls:new(attr)
            local inst = setmetatable({}, { __index = cls })
            for k, v in pairs(attr or {}) do inst[k] = v end
            if inst._init then inst:_init() end
            if inst.init then inst:init() end
            return inst
        end
        return cls
    end
    return M
end

-- buttontable: nút có enable/disable/setText/getButtonById như ButtonTable thật
package.preload["ui/widget/buttontable"] = function()
    local M = {}
    function M:new(attr)
        local inst = { width = attr.width, show_parent = attr.show_parent, _by_id = {} }
        for _, row in ipairs(attr.buttons or {}) do
            for _, def in ipairs(row) do
                local btn = {
                    id = def.id, text = def.text, text_func = def.text_func,
                    callback = def.callback, enabled = true, width = 120,
                }
                -- như button.lua:89-91: Button:init() ưu tiên text_func → text
                -- (đây là hành vi THẬT tạo ra nhãn "Màu: Black" lúc mở canvas)
                if btn.text_func then btn.text = btn.text_func() end
                function btn:enable() self.enabled = true end
                function btn:disable() self.enabled = false end
                function btn:setText(t, w)
                    self.text = t
                    if w then self.width = w end
                end
                inst._by_id[def.id] = btn
            end
        end
        setmetatable(inst, { __index = M })
        return inst
    end
    function M:getSize() return { w = self.width or 100, h = 90 } end
    function M:getButtonById(id) return self._by_id[id] end
    function M:paintTo(bb, x, y) end
    return M
end

-- ui/widget/button: đủ `new` cho note_hook (attach_input_dialog dùng
-- Button:new{...}); giữ callback/text để test bấm được.
package.preload["ui/widget/button"] = function()
    local M = {}
    function M:new(attr)
        local inst = attr or {}
        setmetatable(inst, { __index = M })
        return inst
    end
    return M
end

-- Event module thật dùng được trong container (save_actions: Event:new(name, items))
package.preload["ui/event"] = function()
    return {
        new = function(_, name, first)
            return { handler = "on" .. tostring(name), args = { first } }
        end,
    }
end

-- DocSettings fake: đọc annotations từ VERIFY_ANNOTS (gán runtime)
local VERIFY_ANNOTS = {}
package.preload["docsettings"] = function()
    return {
        open = function()
            return {
                readSetting = function(_, key)
                    if key == "annotations" then return VERIFY_ANNOTS end
                end,
            }
        end,
    }
end

-- CanvasDialog fake: new() capture args
local LAST_CANVAS
package.preload["canvas"] = function()
    return {
        new = function(_, args)
            LAST_CANVAS = { args = args }
            return LAST_CANVAS
        end,
    }
end

-- G_reader_settings (global trong runtime KOReader)
-- LƯU Ý: runtime gọi G_reader_settings:isTrue(key) (COLON) → param1 = self.
local SETTINGS = {}
G_reader_settings = {
    isTrue = function(_, k) return SETTINGS[k] == true end,
    -- nilOrTrue (luasettings.lua:134): key chưa có → true (mặc định bật canvas)
    nilOrTrue = function(_, k) return SETTINGS[k] == nil or SETTINGS[k] == true end,
    saveSetting = function(_, k, v) SETTINGS[k] = v end,
    readSetting = function(_, k) return SETTINGS[k] end,
}

--------------------------------------------------------------------------------
-- A. syntax (9 file)
--------------------------------------------------------------------------------

for _, f in ipairs({ "_meta.lua", "main.lua", "note_actions.lua",
    "strokes.lua", "draw_store.lua", "stylus.lua", "canvas.lua",
    "save_actions.lua", "note_hook.lua" }) do
    local chunk, err = loadfile(PLUGIN_DIR .. "/" .. f)
    check(chunk ~= nil, "syntax " .. f .. (err and (" — " .. tostring(err)) or ""))
end

local Strokes = require("strokes")
local DrawStore = require("draw_store")
local NoteActions = require("note_actions")
local Stylus = require("stylus")

--------------------------------------------------------------------------------
-- B. note_actions.open — gọi thật với hl giả (M1 giữ nguyên)
--------------------------------------------------------------------------------

local function make_hl(opts)
    opts = opts or {}
    local hl = {
        ui = {
            annotation = {
                annotations = opts.annotations or { [1] = { note = "cũ" }, [2] = {} },
            },
        },
        hold_pos = opts.hold_pos,
        selected_text = opts.selected_text,
        calls = {},
    }
    if opts.with_api ~= false then
        function hl:editNote(...)
            self.calls[#self.calls + 1] = { fn = "editNote", n = select("#", ...), args = { ... } }
        end
        function hl:addNote(...)
            self.calls[#self.calls + 1] = { fn = "addNote", n = select("#", ...), args = { ... } }
        end
    end
    return hl
end

-- B1. lỗi cơ bản
local ok, err = NoteActions.open(nil, 1)
check(ok == false and err == "no_ui", "open(nil) → no_ui")
ok, err = NoteActions.open("hl", 1)
check(ok == false and err == "no_ui", "open(string) → no_ui")

-- B2. index không hợp lệ (0, âm, lẻ, chuỗi)
for _, bad in ipairs({ 0, -1, 1.5, "1" }) do
    local hl = make_hl()
    ok, err = NoteActions.open(hl, bad)
    check(ok == false and err == "bad_index" and #hl.calls == 0,
        "index " .. tostring(bad) .. " → bad_index, không gọi API")
end

-- B3. index hợp lệ nhưng annotation đã mất
local hl = make_hl({ annotations = { [1] = {} } })
ok, err = NoteActions.open(hl, 9)
check(ok == false and err == "missing_annotation" and #hl.calls == 0,
    "index 9 không tồn tại → missing_annotation, không gọi API")

-- B4. nhánh edit: highlight đã có → editNote(index), KHÔNG truyền text (không nối)
hl = make_hl()
ok, err = NoteActions.open(hl, 1)
check(ok == true and err == "edit", "index 1 → mode edit")
check(#hl.calls == 1 and hl.calls[1].fn == "editNote", "gọi đúng editNote 1 lần")
check(hl.calls[1].args[1] == 1, "editNote nhận index=1 (colon call)")
check(hl.calls[1].n == 1, "editNote chỉ có index — KHÔNG truyền text (không nối/ghi đè âm thầm)")

-- B5. nhánh add: hold_pos (bôi đen mới) → addNote(), không đối số
hl = make_hl({ hold_pos = { x = 10, y = 20 } })
ok, err = NoteActions.open(hl, nil)
check(ok == true and err == "add", "hold_pos → mode add")
check(#hl.calls == 1 and hl.calls[1].fn == "addNote" and hl.calls[1].n == 0,
    "addNote() không đối số (không nối text)")

-- B6. nhánh add qua selected_text.pos0 (lớp an toàn phụ)
hl = make_hl({ selected_text = { pos0 = "xp1" } })
ok, err = NoteActions.open(hl, nil)
check(ok == true and err == "add", "selected_text.pos0 → mode add")

-- B7. không có selection → no_selection, không gọi gì
hl = make_hl()
ok, err = NoteActions.open(hl, nil)
check(ok == false and err == "no_selection" and #hl.calls == 0,
    "không selection → no_selection, không gọi API")

-- B8. thiếu API (hl không có editNote/addNote)
hl = make_hl({ with_api = false })
ok, err = NoteActions.open(hl, 1)
check(ok == false and err == "no_api", "thiếu editNote → no_api")
hl = make_hl({ with_api = false, hold_pos = { x = 1, y = 1 } })
ok, err = NoteActions.open(hl, nil)
check(ok == false and err == "no_api", "thiếu addNote → no_api")

-- B9. annotation[index] phải là table (chống index trúng giá trị rác)
hl = make_hl({ annotations = { [1] = "không phải table" } })
ok, err = NoteActions.open(hl, 1)
check(ok == false and err == "missing_annotation", "annotation không phải table → missing_annotation")

--------------------------------------------------------------------------------
-- C. main.lua — đăng ký nút + callback (M1/M2 theo cờ; mặc định MỚI CÀI = BẬT)
--------------------------------------------------------------------------------

local registered = {} -- { key = ..., fn = ... }
local fake_highlight = {}
function fake_highlight:addToHighlightDialog(key, fn)
    registered[key] = fn
end

local WriteNote = dofile(PLUGIN_DIR .. "/main.lua")
check(type(WriteNote) == "table" and type(WriteNote.new) == "function",
    "main.lua trả về class có :new")

-- C1. có ui.highlight → đăng ký
registered = {}
LAST_NOTIFICATION = nil
local inst = WriteNote:new{ ui = { highlight = fake_highlight } }
check(registered["12_1_write_note"] ~= nil, "đăng ký key 12_1_write_note")
local write_fn = registered["12_1_write_note"]
check(inst.is_doc_only == true, "is_doc_only = true (chỉ trong Reader)")

-- C2. không có ui.highlight → không đăng ký, không lỗi
registered = {}
local inst2 = WriteNote:new{ ui = {} }
check(next(registered) == nil, "không có ui.highlight → không đăng ký gì")
check(inst2 ~= nil, "tạo instance không highlight không lỗi")

-- C3. thứ tự key: sau 12_0 (handmade TOC), trước 12_generate/12_search
check("12_0_make_handmade_toc_item" < "12_1_write_note"
    and "12_1_write_note" < "12_generate_qr_code"
    and "12_1_write_note" < "12_search",
    "key sắp sau 12_0_make... và trước 12_search (orderedPairs alphabet)")

-- C4. nút: text "Viết", enabled theo index/hold_pos
local fn = write_fn
local this_edit = make_hl({ hold_pos = nil })
local btn = fn(this_edit, 1)
check(btn.text == "Viết", "nút có text 'Viết'")
check(btn.enabled == true, "index số → enabled")

local this_no = make_hl({ hold_pos = nil })
btn = fn(this_no, nil)
check(btn.enabled == false, "index nil + không hold → disabled")

local this_hold = make_hl({ hold_pos = { x = 1, y = 1 } })
btn = fn(this_hold, nil)
check(btn.enabled == true, "index nil + hold_pos → enabled")

-- C5. callback nhánh edit → gọi editNote thật (NoteActions).
-- User ĐÃ TẮT cờ (false) → đường chữ M1 (không qua chooser).
SETTINGS.writenote_canvas_enabled = false
local this_c = make_hl({ annotations = { [1] = {} } })
btn = fn(this_c, 1)
LAST_CANVAS = nil
btn.callback()
check(#this_c.calls == 1 and this_c.calls[1].fn == "editNote",
    "callback (index=1, flag tắt) mở editNote")
check(LAST_NOTIFICATION == nil, "không báo lỗi khi thành công")
check(LAST_CANVAS == nil, "flag tắt → KHÔNG mở canvas")

-- C5b. MẶC ĐỊNH MỚI CÀI (key chưa tồn tại trong settings) → chooser hiện ngay
-- (yêu cầu 2026-11-15: canvas phải hoạt động từ lúc cài đặt, không cần kích hoạt)
SETTINGS.writenote_canvas_enabled = nil
local this_fresh = make_hl({ annotations = { [1] = {} } })
btn = fn(this_fresh, 1)
LAST_CANVAS, LAST_SHOWN = nil, nil
btn.callback()
check(#this_fresh.calls == 0 and LAST_CANVAS == nil,
    "key chưa có: KHÔNG đi thẳng text/canvas")
check(LAST_SHOWN ~= nil and LAST_SHOWN.buttons ~= nil,
    "key chưa có → hiện chooser [Gõ chữ|Vẽ] (mặc định bật từ cài mới)")
SETTINGS.writenote_canvas_enabled = false -- giữ trạng thái cho các case dưới

-- C6. callback lỗi (annotation mất) → hiện Notification, không gọi API
local this_bad = make_hl({ annotations = {} })
LAST_NOTIFICATION = nil
btn = fn(this_bad, 5)
btn.callback()
check(#this_bad.calls == 0, "thất bại → không gọi editNote/addNote")
check(type(LAST_NOTIFICATION) == "table" and type(LAST_NOTIFICATION.text) == "string"
    and #LAST_NOTIFICATION.text > 0, "thất bại → hiện Notification có nội dung")

-- C7. callback nhánh add
local this_add = make_hl({ hold_pos = { x = 1, y = 1 } })
btn = fn(this_add, nil)
btn.callback()
check(#this_add.calls == 1 and this_add.calls[1].fn == "addNote",
    "callback (index nil + hold) mở addNote")

--------------------------------------------------------------------------------
-- D. _meta + guard (M1 + M2 file mới)
--------------------------------------------------------------------------------

local meta = dofile(PLUGIN_DIR .. "/_meta.lua")
check(type(meta) == "table" and type(meta.fullname) == "string" and #meta.fullname > 0
    and type(meta.description) == "string",
    "_meta.lua có fullname + description")

local function read_all(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end
local main_src = read_all(PLUGIN_DIR .. "/main.lua")
local na_src = read_all(PLUGIN_DIR .. "/note_actions.lua")
local save_src = read_all(PLUGIN_DIR .. "/save_actions.lua")
local canvas_src = read_all(PLUGIN_DIR .. "/canvas.lua")
local hook_src = read_all(PLUGIN_DIR .. "/note_hook.lua")
check(main_src and not main_src:find("flashcard") and na_src and not na_src:find("flashcard"),
    "guard no-flashcard: không nhắc flashcard")
check(hook_src and not hook_src:find("annotation%.note%s*="),
    "note_hook không gán/sửa annotation.note (chỉ đọc marker)")
check(main_src and main_src:find("install_note_hooks") and hook_src
    and hook_src:find("NoteHook%.install"),
    "main: init gọi install_note_hooks → NoteHook.install (bug C)")
check(na_src and not na_src:find("annotation%.note%s*="),
    "note_actions không gán annotation.note trực tiếp")
check(main_src and not main_src:find('require%("ai[_%)]'),
    "không require module của my_ai")
check(canvas_src and canvas_src:find("Stylus%.register") and canvas_src:find("Stylus%.unregister"),
    "canvas: stylus register ở onShow + unregister (onCloseWidget)")
check(canvas_src and canvas_src:find("pcall%(adapter%.handle_slot") ~= nil,
    "canvas: stylus callback bọc pcall (không giết input loop)")
check(canvas_src and canvas_src:find("return true") and canvas_src:find("onGesture"),
    "canvas: onGesture consume gesture (không lật trang phía sau)")
check(main_src and main_src:find("writenote_canvas_enabled")
    and main_src:find("nilOrTrue"),
    "main: cờ writenote_canvas_enabled mặc định BẬT (nilOrTrue)")
check(main_src and not main_src:find("logger:.*excerpt") and not main_src:find("logger:.*note_text"),
    "main: không log nội dung note/excerpt")

--------------------------------------------------------------------------------
-- E. strokes.lua — route contract + undo/redo + validate + marker (thuần)
--------------------------------------------------------------------------------

local function newc(w, h) return Strokes.new_canvas(w or 100, h or 100) end
local function rst() return Strokes.new_route_state() end

-- E1. down inside → start + dominate; up → finish, 1 nét 1 điểm
do
    local c, st = newc(), rst()
    local a, d = Strokes.route(c, st,
        { kind = "down", slot = 1, id = 5, x = 10, y = 10, inside = true })
    check(a == "start" and d == true and c.current ~= nil,
        "route: down inside → start + dominate")
    local a2, d2 = Strokes.route(c, st,
        { kind = "up", slot = 1, id = -1, x = 10, y = 10, inside = true })
    check(a2 == "finish" and d2 == true and #c.strokes == 1
        and #c.strokes[1].points == 1,
        "route: up → finish, nét 1 điểm (single-point stroke)")
end

-- E2. down outside → pass (không dominate), record tồn tại; move sau đó VẪN pass
do
    local c, st = newc(), rst()
    local a, d = Strokes.route(c, st,
        { kind = "down", slot = 2, id = 6, x = -5, y = 5, inside = false })
    check(a == "ignore" and d == false and #c.strokes == 0 and c.current == nil,
        "route: down outside → pass, không vẽ")
    -- contact vào canvas giữa chừng → KHÔNG vẽ (dominance/active chốt ở down)
    local a2, d2 = Strokes.route(c, st,
        { kind = "move", slot = 2, id = 6, x = 50, y = 50, inside = true })
    check(a2 == "ignore" and d2 == false and c.current == nil,
        "route: move INTO canvas sau down outside → vẫn pass, không vẽ")
    local a3, d3 = Strokes.route(c, st,
        { kind = "up", slot = 2, id = -1, x = 50, y = 50, inside = true })
    check(a3 == "ignore" and d3 == false and st.slots[2] == nil,
        "route: up dọn record (pass trọn contact — không kẹt gesture)")
end

-- E3. move/up khi chưa từng thấy down → pass
do
    local c, st = newc(), rst()
    local a, d = Strokes.route(c, st,
        { kind = "move", slot = 9, id = 3, x = 10, y = 10, inside = true })
    check(a == "ignore" and d == false, "route: move không có rec → pass")
    local a2, d2 = Strokes.route(c, st,
        { kind = "up", slot = 9, id = -1, x = 10, y = 10 })
    check(a2 == "ignore" and d2 == false, "route: up không có rec → pass")
end

-- E4. id đổi giữa chừng (contact mới cùng slot) → cắt nét cũ + start nét mới
do
    local c, st = newc(), rst()
    Strokes.route(c, st, { kind = "down", slot = 1, id = 5, x = 10, y = 10, inside = true })
    local a, d = Strokes.route(c, st,
        { kind = "move", slot = 1, id = 7, x = 20, y = 20, inside = true })
    check(a == "restart" and d == true and #c.strokes == 1 and c.current ~= nil,
        "route: id đổi giữa chừng → cắt nét cũ (commit) + start mới")
end

-- E5. nhảy toạ độ lớn (cancel không có up) → restart qua pen_move gap
do
    local c, st = newc(100, 100), rst() -- diag≈141, max_dist≈42
    Strokes.route(c, st, { kind = "down", slot = 1, id = 1, x = 2, y = 2, inside = true })
    local a = Strokes.route(c, st,
        { kind = "move", slot = 1, id = 1, x = 90, y = 90, inside = true })
    check(a == "restart" and #c.strokes == 1 and c.current ~= nil,
        "route: nhảy toạ độ quá xa → restart (xử lý cancel không up)")
end

-- E6. slot thứ 2 down khi đang active → ignore (1 nét active/lúc)
do
    local c, st = newc(), rst()
    Strokes.route(c, st, { kind = "down", slot = 1, id = 1, x = 10, y = 10, inside = true })
    local a, d = Strokes.route(c, st,
        { kind = "down", slot = 2, id = 2, x = 30, y = 30, inside = true })
    check(a == "ignore" and d == true and st.slots[2].active == false,
        "route: slot 2 down khi slot 1 active → ignore (dominate theo inside)")
end

-- E7. dominance giữ nguyên khi move RA NGOÀI canvas (đã chốt ở down)
do
    local c, st = newc(), rst()
    Strokes.route(c, st, { kind = "down", slot = 1, id = 1, x = 50, y = 50, inside = true })
    local a, d = Strokes.route(c, st,
        { kind = "move", slot = 1, id = 1, x = 60, y = 50, inside = false })
    check((a == "extend" or a == "ignore") and d == true,
        "route: move ra ngoài khi active → VẪN dominate (không kẹt 1 nửa)")
end

-- E8. clip toạ độ về [0, ref]
do
    local c = newc(50, 50)
    Strokes.pen_down(c, -10, 60)
    local p = c.current.points[1]
    check(p[1] == 0 and p[2] == 50, "clip: điểm ngoài bị kẹp về [0,ref]")
    Strokes.pen_up(c)
end

-- E9. sampling: bỏ điểm gần hơn min_point_dist
do
    local c = newc()
    Strokes.pen_down(c, 10, 10)
    local r = Strokes.pen_move(c, 10.5, 10.5)
    check(r == "ignore" and #c.current.points == 1, "sampling: điểm < 2px bị bỏ")
    local r2 = Strokes.pen_move(c, 30, 10)
    check(r2 == "ok" and #c.current.points == 2, "sampling: điểm đủ xa được thêm")
    Strokes.pen_up(c)
end

-- E10. giới hạn max_points_per_stroke
do
    local c = newc()
    Strokes.pen_down(c, 0, 0)
    for i = 1, Strokes.LIMITS.max_points_per_stroke - 1 do
        c.current.points[i + 1] = { 98, 0 } -- cùng toạ độ: không trigger restart gap
    end
    local r = Strokes.pen_move(c, 100, 0) -- dist=2 ≥ min_dist → vào nhánh max_points
    check(r == "ignore" and #c.current.points == Strokes.LIMITS.max_points_per_stroke,
        "giới hạn: max_points_per_stroke chặn điểm thừa")
    Strokes.pen_up(c)
end

-- E11. undo/redo add + redo bị xoá khi action mới
do
    local c = newc()
    Strokes.pen_down(c, 10, 10); Strokes.pen_up(c)
    Strokes.pen_down(c, 20, 20); Strokes.pen_up(c)
    check(#c.strokes == 2 and Strokes.can_undo(c), "undo: 2 nét → can_undo")
    check(Strokes.undo(c) and #c.strokes == 1, "undo: gỡ 1 nét")
    check(Strokes.redo(c) and #c.strokes == 2, "redo: trả lại 1 nét")
    Strokes.pen_down(c, 30, 30); Strokes.pen_up(c)  -- action mới
    check(not Strokes.can_redo(c) and not Strokes.redo(c),
        "action mới → nhánh redo bị bỏ")
end

-- E12. erase gộp nhiều lượt + undo khôi phục ĐÚNG THỨ TỰ (case khó nhất)
do
    local c = newc(200, 200)
    local function dot(x, y) Strokes.pen_down(c, x, y); Strokes.pen_up(c) end
    dot(10, 10); dot(100, 100); dot(180, 180)
    local s1, s2, s3 = c.strokes[1], c.strokes[2], c.strokes[3]
    Strokes.erase_begin(c)
    Strokes.erase_at(c, 180, 180) -- gỡ s3 (idx 3)
    Strokes.erase_at(c, 100, 100) -- gỡ s2 (idx 2 lúc đó)
    Strokes.erase_end(c)
    check(#c.strokes == 1 and c.strokes[1] == s1,
        "erase: 1 lượt tẩy gộp 2 nét (thứ tự gỡ giảm dần)")
    check(#c.undo_stack == 4, "erase: undo_stack = 3 add + 1 erase gộp")
    Strokes.undo(c)
    check(#c.strokes == 3 and c.strokes[1] == s1 and c.strokes[2] == s2
        and c.strokes[3] == s3,
        "undo erase: khôi phục NGƯỢC thứ tự gỡ → đúng thứ tự ban đầu")
    Strokes.redo(c)
    check(#c.strokes == 1 and c.strokes[1] == s1, "redo erase: tẩy lại đúng")
    Strokes.undo(c)
    check(#c.strokes == 3, "undo lần nữa → đủ 3 nét")
end

-- E13. eraser qua route (tool="eraser")
do
    local c, st = newc(200, 200), rst()
    Strokes.pen_down(c, 100, 100); Strokes.pen_up(c)
    local a = Strokes.route(c, st,
        { kind = "down", slot = 1, id = 1, x = 100, y = 100, inside = true, tool = "eraser" })
    check(a == "erase" and #c.strokes == 0, "route: eraser down quét gỡ nét")
    local a2 = Strokes.route(c, st,
        { kind = "up", slot = 1, id = -1, x = 100, y = 100, tool = "eraser" })
    check(a2 == "finish" and Strokes.can_undo(c), "route: eraser up → 1 undo action")
end

-- E14. validate schema
do
    local good = { version = 1, document_id = "d1", drawings = {} }
    local vok, verr = Strokes.validate(good)
    check(vok, "validate: doc tốt → true")
    local v2, e2 = Strokes.validate({ version = 2, document_id = "d1", drawings = {} })
    check(v2 == false and e2 == "bad_version", "validate: version lạ → bad_version")
    local v3, e3 = Strokes.validate("không phải table")
    check(v3 == false and e3 == "not_table", "validate: không phải table")
    local v4, e4 = Strokes.validate({ version = 1, document_id = "", drawings = {} })
    check(v4 == false and e4 == "bad_document_id", "validate: document_id rỗng")
    local bad_doc = {
        version = 1, document_id = "d1",
        drawings = {
            ["g1"] = {
                id = "g1", ref_w = 100, ref_h = 100,
                strokes = { { color = "xanh_la", width = 3, points = { { 5, 5 } } } },
            },
        },
    }
    local v5, e5 = Strokes.validate(bad_doc)
    check(v5 == false and e5 == "bad_stroke", "validate: màu không hợp lệ → bad_stroke")
    bad_doc.drawings.g1.strokes[1].color = "black"
    bad_doc.drawings.g1.strokes[1].points[1] = { 500, 5 } -- ngoài biên ref 100
    local v6, e6 = Strokes.validate(bad_doc)
    check(v6 == false and e6 == "bad_stroke", "validate: point ngoài biên → bad_stroke")
    bad_doc.drawings.g1.strokes[1].points[1] = { 5, 5 }
    bad_doc.drawings.g1.ref_w = 0
    local v7, e7 = Strokes.validate(bad_doc)
    check(v7 == false and e7 == "bad_ref_size", "validate: ref_w=0 → bad_ref_size")
end

-- E15. marker: idempotent + giữ văn bản người dùng
do
    local m = Strokes.build_marker("abc-1")
    check(m == "[KHO-VE:abc-1]", "marker: build đúng format")
    check(Strokes.find_marker("note thường") == nil, "marker: không có → nil")
    local n1, ch1 = Strokes.add_marker(nil, "abc-1")
    check(ch1 == true and n1 == m, "marker: note nil → marker trần")
    local n2, ch2 = Strokes.add_marker("văn bản của tôi", "abc-1")
    check(ch2 == true and n2 == "văn bản của tôi\n" .. m,
        "marker: thêm dòng riêng, giữ nguyên text người dùng")
    local n3, ch3 = Strokes.add_marker(n2, "abc-1")
    check(ch3 == false and n3 == n2, "marker: idempotent (không thêm lần 2)")
    check(Strokes.find_marker(n2) == "abc-1", "marker: find trả id")
end

-- E16. layout letterbox + to_ref roundtrip
do
    local scale, ox, oy = Strokes.layout(100, 200, 200, 200)
    check(scale == 1 and ox == 50 and oy == 0,
        "layout: fit giữ tỉ lệ → scale 1, ox 50")
    local c = newc(100, 100)
    check(Strokes.to_ref(c, 55, 15, 1, 5, 15) == 50,
        "to_ref: reverse mapping đúng")
end

-- E17. set_ref: chỉ trước khi vẽ
do
    local c = Strokes.new_canvas(1, 1)
    check(Strokes.set_ref(c, 300, 400) and c.ref_w == 300 and c.ref_h == 400,
        "set_ref: đổi ref trước khi vẽ OK")
    Strokes.pen_down(c, 10, 10)
    local okr = pcall(Strokes.set_ref, c, 500, 500)
    check(okr == false, "set_ref: TỪ CHỐI khi đã có nét (không đổi toạ độ giữa chừng)")
end

-- E18. gen_id + snapshot không chia sẻ reference
do
    check(Strokes.gen_id():match("^%x+%-%x+%-%x+$") ~= nil, "gen_id: đúng format hex")
    local d = {
        id = "gx", ref_w = 10, ref_h = 10,
        strokes = { { color = "black", width = 2, points = { { 1, 1 } } } },
    }
    local c = Strokes.canvas_from_drawing(d)
    c.strokes[1].points[1][1] = 99
    check(d.strokes[1].points[1][1] == 1, "canvas_from_drawing: deep copy points")
    local snap = Strokes.drawing_from_canvas(c, "gx", nil)
    Strokes.pen_down(c, 5, 5)
    check(#snap.strokes == 1, "drawing_from_canvas: snapshot mảng bất biến")
end

-- E19. Độ dày 5 mức (kế hoạch §3a) — mặc định 5 + file mới đọc được bởi validate cũ
do
    check(#Strokes.WIDTHS == 5 and Strokes.WIDTHS[1] == 2 and Strokes.WIDTHS[2] == 3
        and Strokes.WIDTHS[3] == 5 and Strokes.WIDTHS[4] == 7 and Strokes.WIDTHS[5] == 9,
        "widths: WIDTHS = {2,3,5,7,9} (2 mức mới xen giữa)")
    check(Strokes.DEFAULT_WIDTH == 5, "widths: DEFAULT_WIDTH = 5")
    local c = newc()
    check(c.width == 5, "widths: canvas mới mặc định 5 (KHÔNG đổi sang 3)")
    check(Strokes.set_width(c, 3) and c.width == 3, "widths: set_width nhận 3")
    check(Strokes.set_width(c, 7) and c.width == 7, "widths: set_width nhận 7")
    check(Strokes.set_width(c, 4) == false, "widths: 4 không phải mức → từ chối")
    -- validate (code KHÔNG đổi so với bản cũ — bản cũ chấp nhận width 1–64)
    -- → file chứa nét 3/7 phải validate được: bản cũ đọc được file mới.
    for _, w in ipairs(Strokes.WIDTHS) do
        local doc = Strokes.new_doc("w-doc")
        Strokes.put_drawing(doc, {
            id = "wd", ref_w = 100, ref_h = 100,
            strokes = { { color = "black", width = w, points = { { 1, 1 }, { 2, 2 } } } },
            updated = "2026-11-14 00:00:00",
        })
        local v, e = Strokes.validate(doc)
        check(v == true, "widths: validate nhận width=" .. w
            .. (e and (" (" .. tostring(e) .. ")") or ""))
    end
end

-- E20. Giới hạn 500 nét / 5000 điểm → cờ để canvas báo người dùng (plan §6.3)
do
    local c = newc()
    local old_max = Strokes.LIMITS.max_strokes
    Strokes.LIMITS.max_strokes = 2
    for i = 1, 2 do
        local st = rst()
        Strokes.route(c, st, { kind = "down", slot = i, id = i, x = 10, y = 10, inside = true })
        Strokes.route(c, st, { kind = "up", slot = i, id = i, x = 10, y = 10, inside = true })
    end
    check(#c.strokes == 2 and c.limit_hit == nil,
        "limit: vẽ đủ max nét → OK, chưa có cờ")
    local st3 = rst()
    local a3 = Strokes.route(c, st3,
        { kind = "down", slot = 9, id = 9, x = 10, y = 10, inside = true })
    check(a3 == "ignore" and c.limit_hit == "strokes",
        "limit: vượt max nét → từ chối + cờ 'strokes' (không im lặng)")
    Strokes.LIMITS.max_strokes = old_max

    local c2 = newc()
    local old_p = Strokes.LIMITS.max_points_per_stroke
    Strokes.LIMITS.max_points_per_stroke = 3
    local stp = rst()
    Strokes.route(c2, stp, { kind = "down", slot = 1, id = 1, x = 10, y = 10, inside = true })
    for i = 1, 5 do
        Strokes.route(c2, stp,
            { kind = "move", slot = 1, id = 1, x = 10 + i * 5, y = 10, inside = true })
    end
    check(c2.current ~= nil and #c2.current.points == 3,
        "limit: điểm bị chặn ở max_points_per_stroke")
    check(c2.limit_hit == "points", "limit: cờ 'points' khi hết điểm")
    c2.limit_hit = nil
    Strokes.route(c2, stp, { kind = "move", slot = 1, id = 1, x = 90, y = 10, inside = true })
    check(c2.limit_hit == nil, "limit: chỉ 1 lần mỗi nét (không spam notification)")
    Strokes.route(c2, stp, { kind = "up", slot = 1, id = 1, x = 90, y = 10, inside = true })
    Strokes.LIMITS.max_points_per_stroke = old_p
end

--------------------------------------------------------------------------------
-- F. draw_store.lua — fs thật trong /tmp (tmp+rename, corrupt, id_mismatch)
--------------------------------------------------------------------------------

do
    local dir = tmp()
    DrawStore.notes_dir = function() return dir end
    local doc = Strokes.new_doc("doc-1")
    Strokes.put_drawing(doc, {
        id = "dr1", ref_w = 100, ref_h = 100,
        strokes = { { color = "black", width = 2, points = { { 5, 5 }, { 15, 15 } } } },
        updated = "2026-11-14 00:00:00",
    })
    local sok, serr = DrawStore.save("doc-1", doc, false)
    check(sok == true, "save: atomic roundtrip OK" .. (serr and (" (" .. serr .. ")") or ""))
    local path = DrawStore.path_for("doc-1")
    check(path ~= nil and io.open(path .. ".tmp", "rb") == nil,
        "save: không để lại file .tmp sau khi rename")
    local back = DrawStore.load("doc-1")
    check(back and back.drawings.dr1 ~= nil and #back.drawings.dr1.strokes == 1,
        "load: roundtrip drawing nguyên vẹn")

    local miss, merr = DrawStore.load("khong-ton-tai-abc")
    check(miss == nil and merr == "missing", "load: file không có → missing (không phải lỗi)")

    local pp, perr = DrawStore.path_for("../../etc/passwd")
    check(pp == nil and perr == "bad_document_id", "path_for: chặn path traversal")
    local pp2 = DrawStore.path_for("doc ok!")
    check(pp2 == nil, "path_for: chặn ký tự lạ (space/!)")

    -- file hỏng: load fail + save KHÔNG đè khi không force
    local bad_path = DrawStore.path_for("doc-hong")
    local f = io.open(bad_path, "wb"); f:write("{ json hong"); f:close()
    local lbad, lerr = DrawStore.load("doc-hong")
    check(lbad == nil and lerr == "decode_failed", "load: file rác → decode_failed")
    local s2, e2 = DrawStore.save("doc-hong", doc, false)
    check(s2 == false and e2 == "corrupt_exists",
        "save: file KHÔNG đọc được → corrupt_exists (không ghi đè ngầm)")
    local still = read_all(bad_path)
    check(still == "{ json hong", "save: file rác còn NGUYÊN sau lần thử")
    -- force với ĐÚNG document_id (save verify id trong file → phải trùng path)
    local doc_hong = Strokes.new_doc("doc-hong")
    Strokes.put_drawing(doc_hong, {
        id = "dr-bh", ref_w = 10, ref_h = 10,
        strokes = { { color = "black", width = 2, points = { { 1, 1 } } } },
        updated = "2026-11-14 00:00:00",
    })
    local s3, e3 = DrawStore.save("doc-hong", doc_hong, true)
    check(s3 == true, "save: force=true → ghi được" .. (e3 and (" (" .. e3 .. ")") or ""))
    local found_bak = false
    local dir_iter = io.popen("ls '" .. dir .. "'")
    for line in dir_iter:lines() do
        if line:find("doc%-hong%.json%.corrupt%-") then found_bak = true end
    end
    dir_iter:close()
    check(found_bak, "save: force → backup file .corrupt-* được giữ (KHÔNG xoá)")
    local okload = DrawStore.load("doc-hong")
    check(okload ~= nil, "load: sau force → đọc được bản mới")

    -- id_mismatch: file chứa id khác → không đọc, không đè
    local doc_khac = Strokes.new_doc("id-khac")
    local mis_path = DrawStore.path_for("doc-sai")
    local mf = io.open(mis_path, "wb")
    mf:write(DrawStore.encode(doc_khac)); mf:close()
    local mdoc, merr2 = DrawStore.load("doc-sai")
    check(mdoc == nil and merr2 == "id_mismatch", "load: id trong file ≠ id yêu cầu → id_mismatch")
    local s4, e4 = DrawStore.save("doc-sai", doc, true) -- kể cả force
    check(s4 == false and e4 == "id_mismatch",
        "save: id_mismatch KHÔNG bị force đè (không chắc ID → dừng)")

    -- backup_corrupt: file không có → lỗi; file có → rename
    local b1, be1 = DrawStore.backup_corrupt("chua-co-file")
    check(b1 == nil and be1 == "rename_failed", "backup_corrupt: file không có → rename_failed")
    local b2 = DrawStore.backup_corrupt("doc-1")
    check(type(b2) == "string" and b2:find("%.corrupt%-") ~= nil,
        "backup_corrupt: rename file có thật")

    -- list_ids
    local f1 = io.open(dir .. "/aaa.json", "wb"); f1:write("{}"); f1:close()
    local f2 = io.open(dir .. "/bbb.json", "wb"); f2:write("{}"); f2:close()
    local f3 = io.open(dir .. "/.hidden.json", "wb"); f3:write("{}"); f3:close()
    local ids = DrawStore.list_ids()
    local has_a, has_b, has_h = false, false, false
    for _, v in ipairs(ids) do
        if v == "aaa" then has_a = true end
        if v == "bbb" then has_b = true end
        if v == ".hidden" then has_h = true end
    end
    check(has_a and has_b and not has_h, "list_ids: đủ file thường, loại file ẩn")
end

-- F2. fsync: kết quả PHẢI được kiểm + fail-closed (plan §6.1 — trước đây
-- pcall(…fsyncOpenedFile) rồi BỎ kết quả, close() cũng không kiểm)
do
    local dir = tmp()
    DrawStore.notes_dir = function() return dir end
    local doc = Strokes.new_doc("fs-doc")
    Strokes.put_drawing(doc, {
        id = "fs1", ref_w = 10, ref_h = 10,
        strokes = { { color = "black", width = 2, points = { { 1, 1 }, { 2, 2 } } } },
        updated = "2026-11-14 00:00:00",
    })
    local s0, e0 = DrawStore.save("fs-doc", doc, false)
    check(s0 == true, "fsync: save bình thường OK" .. (e0 and (" (" .. e0 .. ")") or ""))
    local path = DrawStore.path_for("fs-doc")
    local before = read_all(path)

    -- chèn lỗi fsync (mô phỏng syscall fail trên thiết bị)
    local orig_fsync = DrawStore.fsync_file
    DrawStore.fsync_file = function() return false, "injected-fsync" end
    local doc2 = Strokes.new_doc("fs-doc")
    Strokes.put_drawing(doc2, {
        id = "fs2", ref_w = 10, ref_h = 10,
        strokes = { { color = "black", width = 5, points = { { 3, 3 } } } },
        updated = "2026-11-14 00:00:00",
    })
    local sok, serr = DrawStore.save("fs-doc", doc2, false)
    DrawStore.fsync_file = orig_fsync
    check(sok == false and serr == "fsync_failed",
        "fsync: syscall fail → save trả fsync_failed (trước đây bị bỏ qua)")
    check(read_all(path) == before, "fsync: file cũ GIỮ NGUYÊN khi fsync fail")
    local tf = io.open(path .. ".tmp", "rb")
    if tf then tf:close() end
    check(tf == nil, "fsync: không để lại file .tmp khi fsync fail")
    -- bỏ chèn lỗi → lưu được (retry bình thường)
    local sok2, serr2 = DrawStore.save("fs-doc", doc2, false)
    check(sok2 == true, "fsync: hết lỗi → save OK" .. (serr2 and (" (" .. serr2 .. ")") or ""))
    local back = DrawStore.load("fs-doc")
    check(back and back.drawings.fs2 ~= nil,
        "fsync: sau retry, save ghi được nội dung mới")
end

--------------------------------------------------------------------------------
-- G. stylus.lua — sở hữu callback + handle_slot + handle_gesture (thuần)
--------------------------------------------------------------------------------

do
    -- G1. register/unregister sở hữu
    local fake_input = {
        stylus_callback = nil,
        registerStylusCallback = function(self, cb) self.stylus_callback = cb end,
        unregisterStylusCallback = function(self) self.stylus_callback = nil end,
    }
    local cb1 = function() end
    local token = Stylus.register(fake_input, cb1)
    check(fake_input.stylus_callback == cb1, "register: gắn callback vào input")
    -- bên khác ghi đè trong lúc mình mở
    local cb2 = function() end
    fake_input.stylus_callback = cb2
    local restored = Stylus.unregister(token)
    check(restored == false and fake_input.stylus_callback == cb2,
        "unregister: callback bị bên khác thay → KHÔNG đụng của họ")

    local cb3 = function() end
    local token2 = Stylus.register(fake_input, cb3)
    check(fake_input.stylus_callback == cb3, "register 2: callback mình là current")
    local restored2 = Stylus.unregister(token2)
    check(restored2 == true and fake_input.stylus_callback == cb2,
        "unregister: khôi phục đúng bản cũ (prev = cb2)")

    -- G2. snapshot contact đang dở lúc mở dialog
    local snap_input = {
        ev_slots = {
            [0] = { slot = 0, id = -1 },  -- rỗng (đã nhấc)
            [1] = { slot = 1, id = 7 },   -- ĐANG có contact
        },
    }
    local pre = Stylus.snapshot_active_slots(snap_input)
    check(pre[1] == true and pre[0] == nil,
        "snapshot: slot id>=0 được đánh dấu đang dở; id=-1 thì không")

    -- G3. handle_slot contract
    local open, rect = true, { x = 10, y = 10, w = 100, h = 100 }
    local c = newc(100, 100)
    local st = rst()
    local actions = {}
    local adapter = Stylus.new{
        is_open = function() return open end,
        canvas_rect = function() return rect end,
        canvas = function() return c end,
        route_state = function() return st end,
        to_ref = function(lx, ly) return lx, ly end, -- scale=1, offset=0
        on_action = function(a) actions[#actions + 1] = a end,
        pre_active = {},
    }

    open = false
    local d0 = adapter:handle_slot({ slot = 1, id = 1, x = 20, y = 20, tool = 1 })
    check(d0 == false, "handle_slot: dialog đóng → false")
    open = true
    -- ngón tay lọt qua pen_slot (tool=0) → false (gesture fallback lo)
    local d1 = adapter:handle_slot({ slot = 4, id = 1, x = 20, y = 20, tool = 0 })
    check(d1 == false, "handle_slot: tool=FINGER (lọt pen_slot) → false")
    -- rect nil (chưa paint) → false
    local rtmp = rect; rect = nil
    local d2 = adapter:handle_slot({ slot = 1, id = 1, x = 20, y = 20, tool = 1 })
    rect = rtmp
    check(d2 == false, "handle_slot: chưa paint (rect nil) → false")
    -- down trong canvas → dominate + start
    local d3 = adapter:handle_slot({ slot = 1, id = 1, x = 20, y = 20, tool = 1 })
    check(d3 == true and actions[1] == "start" and c.current ~= nil,
        "handle_slot: down trong canvas → dominate + start")
    -- move (lx=30,ly=30 — dist 20 > min) → extend
    local d4 = adapter:handle_slot({ slot = 1, id = 1, x = 40, y = 40, tool = 1 })
    check(d4 == true and actions[2] == "extend",
        "handle_slot: move → extend + dominate")
    -- up → finish
    local d5 = adapter:handle_slot({ slot = 1, id = -1, x = 40, y = 40, tool = 1 })
    check(d5 == true and actions[3] == "finish" and #c.strokes == 1,
        "handle_slot: up → finish, nét vào model")
    -- down ngoài canvas → pass + record inactive
    local d6 = adapter:handle_slot({ slot = 2, id = 3, x = 5, y = 5, tool = 1 })
    check(d6 == false and st.slots[2] ~= nil and st.slots[2].active == false,
        "handle_slot: down ngoài → pass, record inactive")
    local d7 = adapter:handle_slot({ slot = 2, id = 3, x = 30, y = 30, tool = 1 })
    check(d7 == false, "handle_slot: move sau down ngoài → vẫn pass")
    -- ngòi tẩy phần cứng (tool=2)
    local c2, st2 = newc(100, 100), rst()
    adapter = Stylus.new{
        is_open = function() return true end,
        canvas_rect = function() return rect end,
        canvas = function() return c2 end,
        route_state = function() return st2 end,
        to_ref = function(lx, ly) return lx, ly end,
        on_action = function(a) actions[#actions + 1] = a end,
        pre_active = {},
    }
    local d8 = adapter:handle_slot({ slot = 1, id = 1, x = 20, y = 20, tool = 2 })
    check(d8 == true and actions[#actions] == "erase",
        "handle_slot: tool=ERASER (ngòi tẩy) → eraser mode")
    -- pre_active: contact đang dở khi mở → move đầu pass
    local st3, actions3 = rst(), {}
    local ad3 = Stylus.new{
        is_open = function() return true end,
        canvas_rect = function() return rect end,
        canvas = function() return newc(100, 100) end,
        route_state = function() return st3 end,
        to_ref = function(lx, ly) return lx, ly end,
        on_action = function(a) actions3[#actions3 + 1] = a end,
        pre_active = { [7] = true },
    }
    local d9 = ad3:handle_slot({ slot = 7, id = 4, x = 50, y = 50, tool = 1 })
    check(d9 == false and #actions3 == 0,
        "handle_slot: contact đang dở lúc mở dialog → pass trọn contact")
end

do
    -- G4. handle_gesture (fallback ngón tay)
    local rect = { x = 10, y = 10, w = 100, h = 100 }
    local c = newc(100, 100)
    local st = rst()
    local actions = {}
    local adapter = Stylus.new{
        is_open = function() return true end,
        canvas_rect = function() return rect end,
        canvas = function() return c end,
        route_state = function() return st end,
        to_ref = function(lx, ly) return lx, ly end,
        on_action = function(a) actions[#actions + 1] = a end,
        pre_active = {},
    }
    local function feed(events)
        local last
        for _, ev in ipairs(events or {}) do
            last = Strokes.route(c, st, ev)
            if last and last ~= "ignore" then actions[#actions + 1] = last end
        end
        return last
    end

    check(adapter:handle_gesture("touch", { x = 5, y = 5 }) == nil,
        "gesture: touch NGOÀI canvas → không vẽ")
    local evs = adapter:handle_gesture("touch", { x = 50, y = 50 })
    check(evs and evs[1].kind == "down" and evs[1].slot == "finger",
        "gesture: touch TRONG canvas → down (slot finger)")
    local evs_old = adapter:handle_gesture("touch", { x = 60, y = 60 })
    check(evs_old and #evs_old == 2 and evs_old[1].kind == "up"
        and evs_old[2].kind == "down",
        "gesture: touch khi contact cũ chưa up → đóng cũ + down mới (bug B)")
    local evs2 = adapter:handle_gesture("pan", { x = 70, y = 70 })
    check(evs2 and evs2[1].kind == "move", "gesture: pan → move")
    local evs3 = adapter:handle_gesture("pan_release", { x = 70, y = 70 })
    check(evs3 and evs3[1].kind == "up", "gesture: pan_release → up")
    -- feed hết vào route → contact cũ chốt thành nét 1, contact mới thành nét 2
    feed({ evs[1] }); feed(evs_old); feed(evs2); feed(evs3)
    check(#c.strokes == 2 and #c.strokes[1].points >= 1 and #c.strokes[2].points >= 1,
        "gesture: touch→touch(replace)→pan→release tạo 2 nét (không nuốt contact)")
    -- tap (single point): touch → tap
    local t1 = adapter:handle_gesture("touch", { x = 20, y = 20 })
    local t2 = adapter:handle_gesture("tap", { x = 20, y = 20 })
    check(t1 and t2 and t2[1].kind == "up", "gesture: tap sau touch → up (nét 1 điểm)")
    feed(t1); feed(t2)
    check(#c.strokes == 3 and #c.strokes[3].points == 1,
        "gesture: tap = nét 1 điểm")
    -- swipe: move đến end_pos + up
    local s1 = adapter:handle_gesture("touch", { x = 30, y = 30 })
    local s2 = adapter:handle_gesture("swipe", { x = 30, y = 30 }, { x = 80, y = 80 })
    check(s1 and s2 and #s2 == 2 and s2[1].kind == "move" and s2[2].kind == "up",
        "gesture: swipe → move tới end_pos + up")
    feed(s1); feed(s2)
    -- hai ngón: đóng nét dang
    adapter:handle_gesture("touch", { x = 40, y = 40 })
    local tf = adapter:handle_gesture("two_finger_pan", { x = 40, y = 40 })
    check(tf and tf[1].kind == "up", "gesture: two_finger → đóng nét dang")
    feed(tf)
    check(st.slots.finger == nil, "gesture: finger slot được dọn (không kẹt)")
end

do
    -- G5. Bug B (Tab8C 2026-11-14): đổi ngón tay ↔ bút đôi khi MẤT nét kế
    -- tiếp. Nguyên nhân: Android ACTION_CANCEL/resetState xoá ev_slots nhưng
    -- KHÔNG gửi "up" → record cũ kẹt active → mọi down sau bị any_other_active
    -- bỏ qua. Adapter phải đối chiếu ev_slots THẬT (không timeout) và đóng
    -- contact chết trước khi nhận contact mới.
    local rect = { x = 10, y = 10, w = 100, h = 100 }
    local actions, c, st = {}, newc(100, 100), rst()
    local input = { ev_slots = { [0] = { slot = 0, id = -1 } } }
    local adapter = Stylus.new{
        is_open = function() return true end,
        canvas_rect = function() return rect end,
        canvas = function() return c end,
        route_state = function() return st end,
        to_ref = function(lx, ly) return lx, ly end,
        on_action = function(a) actions[#actions + 1] = a end,
        pre_active = {},
        input = input,
    }

    -- (a) bút down/move rồi bị cancel KHÔNG có up → touch ngón kế tiếp
    input.ev_slots[1] = { slot = 1, id = 5 }
    local d = adapter:handle_slot({ slot = 1, id = 5, x = 20, y = 20, tool = 1 })
    check(d == true and c.current ~= nil, "B-a: bút down → đang vẽ")
    adapter:handle_slot({ slot = 1, id = 5, x = 40, y = 40, tool = 1 })
    input.ev_slots[1].id = -1 -- cancel: resetState xoá id, không callback up
    local evs = adapter:handle_gesture("touch", { x = 50, y = 50 })
    check(evs and #evs == 2 and evs[1].kind == "up" and evs[1].slot == 1
        and evs[2].kind == "down" and evs[2].slot == "finger",
        "B-a: touch sau bút bị cancel → up bút + down ngón (không nuốt nét)")
    check(evs and evs[1].x == 30 and evs[1].y == 30,
        "B-a: up bút dùng toạ độ THAM CHIẾU cuối đã ghi (không về 0,0)")
    for _, ev in ipairs(evs or {}) do Strokes.route(c, st, ev) end
    check(#c.strokes == 1 and c.current ~= nil,
        "B-a: nét bút cũ được chốt, nét ngón mới bắt đầu")

    -- (b) ngón đang dở (chưa release) rồi bút xuống → đóng nét ngón, bút vẽ
    local n_b = #c.strokes
    input.ev_slots[2] = { slot = 2, id = 7 }
    local d2 = adapter:handle_slot({ slot = 2, id = 7, x = 60, y = 60, tool = 1 })
    check(d2 == true and #c.strokes == n_b + 1 and c.current ~= nil,
        "B-b: bút xuống khi ngón đang dở → chốt nét ngón, bút vẽ tiếp")
    check(actions[#actions] == "start", "B-b: hành động cuối là start (nét bút mới)")

    -- nhấc bút (b) để (c)/(d) chỉ còn 1 contact sống
    input.ev_slots[2].id = -1
    local d_up = adapter:handle_slot({ slot = 2, id = -1, x = 60, y = 60, tool = 1 })
    check(d_up == true and c.current == nil, "B-b: up bút → chốt nét, hết active")

    -- (c) bút CÒN SỐNG + ngón touch → KHÔNG đóng bút; ngón bị route ignore
    input.ev_slots[3] = { slot = 3, id = 9 }
    adapter:handle_slot({ slot = 3, id = 9, x = 30, y = 30, tool = 1 })
    local evs_c = adapter:handle_gesture("touch", { x = 80, y = 80 })
    check(evs_c and #evs_c == 1 and evs_c[1].kind == "down",
        "B-c: bút còn sống → touch chỉ down ngón (không đóng bút)")
    local n_c = #c.strokes
    for _, ev in ipairs(evs_c or {}) do Strokes.route(c, st, ev) end
    check(#c.strokes == n_c and c.current ~= nil,
        "B-c: ngón bị ignore khi bút đang active (không mất nét bút)")

    -- (d) cùng slot id đổi (contact mới thay contact cũ, không up) → chốt cũ
    local n_d = #c.strokes
    input.ev_slots[3].id = 11
    local d4 = adapter:handle_slot({ slot = 3, id = 11, x = 50, y = 50, tool = 1 })
    check(d4 == true and #c.strokes == n_d + 1 and c.current ~= nil,
        "B-d: cùng slot id đổi (không up) → chốt nét cũ + bắt đầu nét mới")

    -- (e) thiếu deps.input (đường cũ) → vẫn chạy, không crash
    local c5, st5 = newc(100, 100), rst()
    local a5 = Stylus.new{
        is_open = function() return true end,
        canvas_rect = function() return rect end,
        canvas = function() return c5 end,
        route_state = function() return st5 end,
        to_ref = function(lx, ly) return lx, ly end,
        on_action = function() end,
        pre_active = {},
    }
    local e5 = a5:handle_gesture("touch", { x = 40, y = 40 })
    check(e5 and #e5 == 1 and e5[1].kind == "down",
        "B-e: thiếu input.ev_slots → fallback vẫn vẽ (không crash)")
end

--------------------------------------------------------------------------------
-- H. save_actions.lua — hợp đồng 2 nơi với mock annotation event
--------------------------------------------------------------------------------

local SAVE_DIR = tmp()
DrawStore.notes_dir = function() return SAVE_DIR end

local function make_sa_hl(annotation)
    local hl = { pdf = {}, events = {}, datetimes = {}, saves = 0 }
    hl.anns = { [1] = annotation }
    function hl:writePdfAnnotation(action, item, content)
        table.insert(self.pdf, { action = action, item = item, content = content })
    end
    hl.ui = {
        annotation = {
            annotations = hl.anns,
            onAnnotationsModified = function(_, items)
                table.insert(hl.datetimes, items)
            end,
        },
        bookmark = {
            getBookmarkType = function(a)
                if a.drawer then return a.note and "note" or "highlight" end
                return "bookmark"
            end,
        },
        handleEvent = function(_, ev) table.insert(hl.events, ev) end,
        saveSettings = function(_) hl.saves = hl.saves + 1 end,
    }
    return hl
end

local function sa_snapshot(drawing_id)
    return {
        id = drawing_id, ref_w = 100, ref_h = 100,
        strokes = { { color = "black", width = 2, points = { { 5, 5 }, { 15, 15 } } } },
        updated = "2026-11-14 00:00:00",
    }
end

local SaveActions = require("save_actions")

-- H1. fresh annotation (highlight chưa note) → event counter -1/+1 + PDF + flush + verify OK
do
    local hl = make_sa_hl({ drawer = true, note = nil })
    VERIFY_ANNOTS = hl.anns -- DocSettings fake đọc đúng array này
    local p = {
        hl = hl, document_id = "sa-1", drawing_id = "dr-a",
        book_file = "/tmp/b.epub", force = false,
        ensure_index = function() return 1 end,
    }
    local okh, errh = SaveActions.save(p, sa_snapshot("dr-a"))
    check(okh == true, "save_actions: fresh flow OK" .. (errh and (" (" .. errh .. ")") or ""))
    local jdoc = DrawStore.load("sa-1")
    check(jdoc and jdoc.drawings["dr-a"] ~= nil, "save_actions: JSON có drawing (nơi 1)")
    check(type(hl.anns[1].note) == "string"
        and hl.anns[1].note:find("[KHO-VE:dr-a]", 1, true) ~= nil,
        "save_actions: annotation.note có marker (nơi 2)")
    check(#hl.events == 1 and hl.events[1].handler == "onAnnotationsModified",
        "save_actions: fire đúng event AnnotationsModified (mock contract)")
    local items = hl.events[1].args[1]
    check(items[1] == hl.anns[1] and items.nb_highlights_added == -1
        and items.nb_notes_added == 1,
        "save_actions: counter highlight→note = -1/+1 (giữ semantics native)")
    check(#hl.pdf == 1 and hl.pdf[1].action == "content"
        and hl.pdf[1].content == hl.anns[1].note,
        "save_actions: writePdfAnnotation('content') được gọi")
    check(hl.saves == 1, "save_actions: flush .sdr đúng 1 lần")
    check(#hl.datetimes == 0, "save_actions: type đổi → đi event path, KHÔNG datetime path")
end

-- H2. annotation ĐÃ có note (type không đổi) → datetime path, không counter event
do
    local hl = make_sa_hl({ drawer = true, note = "ghi chú AI cũ" })
    VERIFY_ANNOTS = hl.anns
    local p = {
        hl = hl, document_id = "sa-2", drawing_id = "dr-b",
        book_file = "/tmp/b.epub", force = false,
        ensure_index = function() return 1 end,
    }
    local okh, errh = SaveActions.save(p, sa_snapshot("dr-b"))
    check(okh == true, "save_actions: note-có-sẵn flow OK" .. (errh and (" (" .. errh .. ")") or ""))
    check(#hl.events == 0, "save_actions: type không đổi → KHÔNG AnnotationsModified counter")
    check(#hl.datetimes == 1, "save_actions: type không đổi → datetime path (onAnnotationsModified)")
    check(hl.anns[1].note == "ghi chú AI cũ\n[KHO-VE:dr-b]",
        "save_actions: marker nối SAU note cũ, giữ nguyên nội dung")
    check(hl.saves == 1, "save_actions: flush")
end

-- H3. idempotent retry: marker đã có → không event/PDF lặp, vẫn verify OK
do
    local hl = make_sa_hl({ drawer = true, note = "[KHO-VE:dr-c]" })
    VERIFY_ANNOTS = hl.anns
    local p = {
        hl = hl, document_id = "sa-3", drawing_id = "dr-c",
        book_file = "/tmp/b.epub", force = false,
        ensure_index = function() return 1 end,
    }
    local okh = SaveActions.save(p, sa_snapshot("dr-c"))
    check(okh == true and #hl.events == 0 and #hl.pdf == 0,
        "save_actions: retry idempotent (marker đã có → không lặp event/PDF)")
end

-- H4. file hỏng + force=false → json_load, file giữ nguyên; force=true → backup + OK
do
    local bad_path = DrawStore.path_for("sa-hong")
    local bf = io.open(bad_path, "wb"); bf:write("{ rác"); bf:close()
    local hl = make_sa_hl({ drawer = true, note = nil })
    VERIFY_ANNOTS = hl.anns
    local p = {
        hl = hl, document_id = "sa-hong", drawing_id = "dr-f",
        book_file = "/tmp/b.epub", force = false,
        ensure_index = function() return 1 end,
    }
    local okh, errh = SaveActions.save(p, sa_snapshot("dr-f"))
    check(okh == false and errh == "json_load",
        "save_actions: file hỏng + force=false → json_load")
    check(read_all(bad_path) == "{ rác", "save_actions: file hỏng GIỮ NGUYÊN")
    p.force = true
    local okh2, errh2 = SaveActions.save(p, sa_snapshot("dr-f"))
    check(okh2 == true, "save_actions: force=true → ghi đè có backup"
        .. (errh2 and (" (" .. errh2 .. ")") or ""))
end

-- H5. ensure_index fail → missing_annotation (JSON đã ghi — orphan, retry được)
do
    local hl = make_sa_hl({ drawer = true, note = nil })
    VERIFY_ANNOTS = hl.anns
    local p = {
        hl = hl, document_id = "sa-5", drawing_id = "dr-g",
        book_file = "/tmp/b.epub", force = false,
        ensure_index = function() return nil, "missing_annotation" end,
    }
    local okh, errh = SaveActions.save(p, sa_snapshot("dr-g"))
    check(okh == false and errh == "missing_annotation",
        "save_actions: ensure_index fail → missing_annotation")
    local jdoc = DrawStore.load("sa-5")
    check(jdoc and jdoc.drawings["dr-g"] ~= nil,
        "save_actions: JSON (nơi 1) ĐÃ ghi trước → retry chỉ cần nối marker")
end

-- H6. verify fail-closed: .sdr đọc lại KHÔNG thấy marker → "verify"
do
    local hl = make_sa_hl({ drawer = true, note = nil })
    local p = {
        hl = hl, document_id = "sa-6", drawing_id = "dr-h",
        book_file = "/tmp/b.epub", force = false,
        ensure_index = function() return 1 end,
        _DocSettings = {
            open = function()
                return { readSetting = function() return {} end } -- KHÔNG marker
            end,
        },
    }
    local okh, errh = SaveActions.save(p, sa_snapshot("dr-h"))
    check(okh == false and errh == "verify",
        "save_actions: marker không bền trên đĩa → verify FAIL (không khai thành công)")
end

-- H7. thiếu contract → marker lỗi rõ
do
    local hl = make_sa_hl({ drawer = true, note = nil })
    hl.ui.bookmark = {} -- thiếu getBookmarkType
    VERIFY_ANNOTS = hl.anns
    local p = {
        hl = hl, document_id = "sa-7", drawing_id = "dr-i",
        book_file = "/tmp/b.epub", force = false,
        ensure_index = function() return 1 end,
    }
    local okh, errh = SaveActions.save(p, sa_snapshot("dr-i"))
    check(okh == false and errh == "marker",
        "save_actions: thiếu getBookmarkType → marker")
end

-- H8. args sai
check(select(1, SaveActions.save(nil, {})) == false, "save_actions: p=nil → no_ui")
check(select(2, SaveActions.save({ hl = {} }, {})) == "no_document_id",
    "save_actions: thiếu document_id → no_document_id")
check(select(2, SaveActions.save({ hl = {}, document_id = "x", drawing_id = "d" }, {})) == "put",
    "save_actions: drawing không hợp lệ → put")

-- H9. Chèn lỗi TỪNG BƯỚC sau khi JSON đã ghi → SO TOÀN BỘ NÉT CŨ
-- (kế hoạch §6.1: đảm bảo lỗi ở marker/flush/verify KHÔNG làm mất nét đã lưu;
--  JSON ghi trước → retry được, không tuyên bố atomic 2 nơi)
do
    local base = Strokes.new_doc("sa-9")
    Strokes.put_drawing(base, {
        id = "old-1", ref_w = 100, ref_h = 100,
        strokes = {
            { color = "black", width = 2, points = { { 1, 1 }, { 2, 2 }, { 3, 3 } } },
            { color = "dark", width = 9, points = { { 4, 4 } } },
        },
        updated = "2026-11-10 08:00:00",
    })
    Strokes.put_drawing(base, {
        id = "old-2", ref_w = 80, ref_h = 90,
        strokes = { { color = "light", width = 5, points = { { 7, 7 }, { 8, 8 } } } },
        updated = "2026-11-11 09:00:00",
    })
    assert(DrawStore.save("sa-9", base, false))

    local function strokes_of(id)
        local d = DrawStore.load("sa-9")
        return d and d.drawings[id] and d.drawings[id].strokes
    end
    local function eq_strokes(a, b)
        if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then return false end
        for i = 1, #a do
            local x, y = a[i], b[i]
            if x.color ~= y.color or x.width ~= y.width
                or type(x.points) ~= "table" or #x.points ~= #y.points then
                return false
            end
            for j = 1, #x.points do
                if x.points[j][1] ~= y.points[j][1]
                    or x.points[j][2] ~= y.points[j][2] then
                    return false
                end
            end
        end
        return true
    end
    local keep1, keep2 = strokes_of("old-1"), strokes_of("old-2")
    check(keep1 ~= nil and keep2 ~= nil and #keep1 == 2, "H9: chuẩn bị 2 nét cũ để so")

    local function new_p(opts)
        local hl = make_sa_hl({ drawer = true, note = opts.note })
        VERIFY_ANNOTS = hl.anns
        if opts.no_flush then hl.ui.saveSettings = nil end
        return {
            hl = hl, document_id = "sa-9", drawing_id = opts.drawing_id,
            book_file = "/tmp/b.epub", force = false,
            ensure_index = opts.ensure_index or function() return 1 end,
        }, hl
    end
    local function old_ok()
        return eq_strokes(strokes_of("old-1"), keep1)
            and eq_strokes(strokes_of("old-2"), keep2)
    end

    -- (a) ensure_index fail (JSON đã ghi ở bước 1)
    local p_a = new_p({ drawing_id = "new-1",
        ensure_index = function() return nil, "missing_annotation" end })
    local ok_a, err_a = SaveActions.save(p_a, sa_snapshot("new-1"))
    check(ok_a == false and err_a == "missing_annotation",
        "H9a: ensure_index fail → missing_annotation")
    check(old_ok(), "H9a: nét cũ GIỮ NGUYÊN toàn bộ sau lỗi")
    check(strokes_of("new-1") ~= nil, "H9a: JSON (nơi 1) đã ghi → retry được")

    -- (b) marker fail (thiếu getBookmarkType)
    local p_b = new_p({ drawing_id = "new-2" })
    p_b.hl.ui.bookmark = {}
    local ok_b, err_b = SaveActions.save(p_b, sa_snapshot("new-2"))
    check(ok_b == false and err_b == "marker", "H9b: marker fail → 'marker'")
    check(old_ok(), "H9b: nét cũ GIỮ NGUYÊN toàn bộ sau lỗi")

    -- (c) flush fail (.sdr không ghi được) → retry idempotent
    local p_c, hl_c = new_p({ drawing_id = "new-3", no_flush = true })
    local ok_c, err_c = SaveActions.save(p_c, sa_snapshot("new-3"))
    check(ok_c == false and err_c == "flush", "H9c: flush fail → 'flush'")
    check(old_ok(), "H9c: nét cũ GIỮ NGUYÊN toàn bộ sau lỗi")
    hl_c.ui.saveSettings = function(_) hl_c.saves = hl_c.saves + 1 end
    local ok_c2, err_c2 = SaveActions.save(p_c, sa_snapshot("new-3"))
    check(ok_c2 == true, "H9c: retry sau lỗi flush → OK"
        .. (err_c2 and (" (" .. err_c2 .. ")") or ""))
    check(old_ok(), "H9c: sau retry, nét cũ vẫn nguyên vẹn")

    -- (d) verify fail (.sdr đọc lại không thấy marker) → retry khi hết lỗi
    local p_d = new_p({ drawing_id = "new-4" })
    p_d._DocSettings = {
        open = function() return { readSetting = function() return {} end } end,
    }
    local ok_d, err_d = SaveActions.save(p_d, sa_snapshot("new-4"))
    check(ok_d == false and err_d == "verify", "H9d: verify fail → 'verify'")
    check(old_ok(), "H9d: nét cũ GIỮ NGUYÊN toàn bộ sau lỗi")
    p_d._DocSettings = nil
    local ok_e, err_e = SaveActions.save(p_d, sa_snapshot("new-4"))
    check(ok_e == true, "H9: retry cuối (hết lỗi) → OK"
        .. (err_e and (" (" .. err_e .. ")") or ""))

    local final = DrawStore.load("sa-9")
    local all_present = final ~= nil
        and final.drawings["old-1"] ~= nil and final.drawings["old-2"] ~= nil
        and final.drawings["new-1"] ~= nil and final.drawings["new-2"] ~= nil
        and final.drawings["new-3"] ~= nil and final.drawings["new-4"] ~= nil
    check(all_present, "H9: đủ 6 drawing (2 cũ + 4 mới) sau các lỗi + retry")
    check(old_ok(), "H9: SO TOÀN BỘ NÉT — nét cũ không đổi sau mọi bước lỗi")
end

--------------------------------------------------------------------------------
-- I. main.lua M2 — flag/chooser/open_canvas/on_save flow (gọi HÀM THẬT)
--------------------------------------------------------------------------------

local MAIN_DIR = tmp()
DrawStore.notes_dir = function() return MAIN_DIR end

-- fake hl cho open_canvas flow (index nil = selection mới)
local function make_flow_hl(opts)
    opts = opts or {}
    local hl = {
        hold_pos = { x = 1, y = 1 },
        selected_text = opts.selected_text
            or { pos0 = "xp0", pos1 = "xp1", text = "đoạn văn mẫu" },
        onClose_called = false,
        deleted = nil,
    }
    function hl:highlightFromHoldPos() end
    function hl:onClose() self.onClose_called = true end
    function hl:clear() end
    function hl:saveHighlight(extend)
        table.insert(self.ui.annotation.annotations, {
            drawer = true, pos0 = "xp0", pos1 = "xp1", text = "đoạn văn mẫu",
        })
        return #self.ui.annotation.annotations
    end
    function hl:deleteHighlight(idx) self.deleted = idx end
    local store = opts.settings or {}
    hl.ui = {
        document = { file = "/tmp/fake-book.epub" },
        rolling = opts.rolling ~= false,
        doc_settings = {
            readSetting = function(_, k) return store[k] end,
            saveSetting = function(_, k, v) store[k] = v end,
        },
        annotation = {
            annotations = opts.annotations or {},
            getItemIndex = function() return opts.existing_index end,
            onAnnotationsModified = function() end,
        },
        bookmark = {
            getBookmarkType = function(a)
                if a.drawer then return a.note and "note" or "highlight" end
                return "bookmark"
            end,
        },
        handleEvent = function() end,
        saveSettings = function() end,
    }
    hl._settings = store
    return hl
end

local inst_main = WriteNote:new{ ui = { highlight = fake_highlight } }

-- I1. flag ON → callback mở CHỌNER (không vào text ngay, không canvas ngay)
SETTINGS.writenote_canvas_enabled = true
LAST_CANVAS = nil
LAST_SHOWN = nil
local hl_i1 = make_flow_hl()
local btn_i1 = fn(hl_i1, nil)
btn_i1.callback()
check(LAST_SHOWN ~= nil and LAST_SHOWN.buttons ~= nil,
    "flag ON: callback → hiện chooser (ButtonDialog)")
local chooser_texts = {}
if LAST_SHOWN and LAST_SHOWN.buttons then
    for _, row in ipairs(LAST_SHOWN.buttons) do
        for _, b in ipairs(row) do chooser_texts[#chooser_texts + 1] = b.text end
    end
end
local has_text_btn, has_draw_btn = false, false
for _, t in ipairs(chooser_texts) do
    if t == "Gõ chữ" then has_text_btn = true end
    if t == "Vẽ" then has_draw_btn = true end
end
check(has_text_btn and has_draw_btn, "chooser: có 2 nút 'Gõ chữ' + 'Vẽ'")
check(LAST_CANVAS == nil, "chooser: CHƯA mở canvas ngay")

-- I2. chọn "Vẽ" → open_canvas: capture + document_id + anchor + onClose + show dialog
local chooser = LAST_SHOWN
LAST_CANVAS = nil
chooser.buttons[1][2].callback() -- "Vẽ"
check(LAST_CANVAS ~= nil and LAST_CANVAS.args ~= nil,
    "Vẽ: CanvasDialog mới được show")
local args = LAST_CANVAS and LAST_CANVAS.args or {}
check(args.drawing == nil, "Vẽ (file missing) → drawing=nil (vẽ mới)")
check(type(args.drawing_id) == "string" and #args.drawing_id > 0,
    "Vẽ: drawing_id được sinh")
check(args.anchor and args.anchor.pos0 == "xp0" and args.anchor.pos1 == "xp1"
    and args.anchor.kind == "rolling" and args.anchor.excerpt == "đoạn văn mẫu",
    "Vẽ: anchor capture từ selection (pos/excerpt/kind)")
check(hl_i1.onClose_called == true, "Vẽ: ĐÓNG menu highlight sau khi capture")
check(type(args.drawing_id) == "string"
    and hl_i1._settings["writenote_document_id"] ~= nil,
    "Vẽ: document_id được generate + lưu vào doc_settings")

-- I3. on_save flow đầy đủ (fresh annotation → JSON + marker + flush + verify)
local snapshot1 = {
    id = args.drawing_id, anchor = args.anchor, ref_w = 100, ref_h = 100,
    strokes = { { color = "black", width = 2, points = { { 10, 10 }, { 25, 25 } } } },
    updated = "2026-11-14 00:00:00",
}
VERIFY_ANNOTS = hl_i1.ui.annotation.annotations
local saved1 = args.on_save(snapshot1)
check(saved1 == true, "on_save: fresh flow → true (JSON+marker+flush+verify)")
local doc_id = hl_i1._settings["writenote_document_id"]
local jdoc = DrawStore.load(doc_id)
check(jdoc and jdoc.drawings[args.drawing_id] ~= nil,
    "on_save: JSON sidecar có drawing (đọc lại từ disk)")
local ann1 = hl_i1.ui.annotation.annotations[1]
check(ann1 ~= nil and ann1.note and ann1.note:find("[KHO-VE:" .. args.drawing_id .. "]", 1, true),
    "on_save: annotation được tạo + gắn marker (fresh, index=nil)")
-- Canvas stub không đóng thật → clear ref để các case sau không dính guard "đang mở"
inst_main._canvas = nil

-- I4. reopen: annotation có marker + JSON có drawing → truyền drawing cũ vào dialog
local doc_r = Strokes.new_doc("reopen-doc")
Strokes.put_drawing(doc_r, {
    id = "draw-reopen", ref_w = 80, ref_h = 90,
    strokes = { { color = "black", width = 5, points = { { 1, 1 }, { 2, 2 } } } },
    updated = "2026-11-14 00:00:00",
})
assert(DrawStore.save("reopen-doc", doc_r, false))
local hl_re = make_flow_hl({
    settings = { ["writenote_document_id"] = "reopen-doc" },
    annotations = { [1] = { drawer = true, note = "[KHO-VE:draw-reopen]" } },
})
LAST_CANVAS = nil
inst_main:open_canvas(hl_re, 1)
check(LAST_CANVAS ~= nil and LAST_CANVAS.args.drawing ~= nil
    and LAST_CANVAS.args.drawing.id == "draw-reopen",
    "reopen: marker → load đúng drawing cũ từ JSON")
check(LAST_CANVAS.args.drawing_id == "draw-reopen", "reopen: drawing_id = marker id")

-- I5. corrupt + marker → DỪNG, giữ file (không mở)
inst_main._canvas = nil -- clear ref từ case trước (canvas stub không đóng thật)
local corrupt_dir_settings = { ["writenote_document_id"] = "corrupt-doc" }
local cp = DrawStore.path_for("corrupt-doc")
local cf = io.open(cp, "wb"); cf:write("{ hỏng"); cf:close()
local hl_cp = make_flow_hl({
    settings = corrupt_dir_settings,
    annotations = { [1] = { drawer = true, note = "[KHO-VE:dr-x]" } },
})
LAST_CANVAS = nil
LAST_NOTIFICATION = nil
inst_main:open_canvas(hl_cp, 1)
check(LAST_CANVAS == nil, "corrupt+marker: KHÔNG mở canvas (giữ dữ liệu)")
check(LAST_NOTIFICATION and LAST_NOTIFICATION.text
    and LAST_NOTIFICATION.text:find("không đọc được", 1, true) ~= nil,
    "corrupt+marker: báo rõ file không đọc được")
check(read_all(cp) == "{ hỏng", "corrupt+marker: file giữ nguyên")

-- I6. corrupt KHÔNG marker → ConfirmBox hỏi; OK → mở với force
inst_main._canvas = nil -- clear ref từ case trước (canvas stub không đóng thật)
local corrupt2_settings = { ["writenote_document_id"] = "corrupt2-doc" }
local cp2 = DrawStore.path_for("corrupt2-doc")
local cf2 = io.open(cp2, "wb"); cf2:write("{ hỏng 2"); cf2:close()
local hl_cp2 = make_flow_hl({ settings = corrupt2_settings })
LAST_CANVAS = nil
LAST_SHOWN = nil
inst_main:open_canvas(hl_cp2, nil)
check(LAST_CANVAS == nil, "corrupt không marker: CHƯA mở ngay (chờ confirm)")
check(LAST_SHOWN and LAST_SHOWN.ok_callback ~= nil,
    "corrupt không marker: hiện ConfirmBox có ok_callback")
LAST_CANVAS = nil
LAST_SHOWN.ok_callback()
check(LAST_CANVAS ~= nil, "confirm OK → mở canvas để vẽ mới (sẽ force+backup lúc lưu)")

-- I7. id_mismatch → dừng, giữ file
inst_main._canvas = nil -- clear ref từ case trước (canvas stub không đóng thật)
local mis_settings = { ["writenote_document_id"] = "mis-doc" }
local mp = DrawStore.path_for("mis-doc")
local mdoc_file = Strokes.new_doc("id-khac-2")
local mff = io.open(mp, "wb"); mff:write(DrawStore.encode(mdoc_file)); mff:close()
local hl_mis = make_flow_hl({ settings = mis_settings })
LAST_CANVAS = nil
LAST_NOTIFICATION = nil
inst_main:open_canvas(hl_mis, nil)
check(LAST_CANVAS == nil, "id_mismatch: KHÔNG mở canvas")
check(LAST_NOTIFICATION and LAST_NOTIFICATION.text
    and LAST_NOTIFICATION.text:find("định danh khác", 1, true) ~= nil,
    "id_mismatch: báo rõ định danh khác")

-- I8. orphan report: JSON có drawing không marker nào → đếm + báo (không xoá)
inst_main._canvas = nil -- clear ref từ case trước (canvas stub không đóng thật)
local orph_settings = { ["writenote_document_id"] = "orph-doc" }
local orph = Strokes.new_doc("orph-doc")
Strokes.put_drawing(orph, {
    id = "orphan-1", ref_w = 10, ref_h = 10,
    strokes = { { color = "black", width = 2, points = { { 1, 1 } } } },
    updated = "2026-11-14 00:00:00",
})
assert(DrawStore.save("orph-doc", orph, false))
local hl_o = make_flow_hl({ settings = orph_settings, annotations = {} })
LAST_CANVAS = nil
LAST_NOTIFICATION = nil
inst_main:open_canvas(hl_o, nil)
check(LAST_NOTIFICATION and LAST_NOTIFICATION.text
    and LAST_NOTIFICATION.text:find("chưa gắn", 1, true) ~= nil,
    "orphan: báo 'chưa gắn' (đếm, không xoá — plan §3)")

-- I9. menu toggle cờ canvas (mặc định bật — user vẫn tắt được)
local menu_items = {}
inst_main:addToMainMenu(menu_items)
check(menu_items.writenote_canvas ~= nil, "menu: có mục toggle canvas")
SETTINGS.writenote_canvas_enabled = false
check(menu_items.writenote_canvas.checked_func() == false, "menu: checked = false (tắt)")
menu_items.writenote_canvas.callback()
check(SETTINGS.writenote_canvas_enabled == true, "menu: callback bật cờ")
check(menu_items.writenote_canvas.checked_func() == true, "menu: checked = true (bật)")
SETTINGS.writenote_canvas_enabled = false

-- I10. guard: cửa sổ đang mở → không mở đôi
LAST_CANVAS = nil
inst_main._canvas = { fake = true } -- đang mở
local hl_g = make_flow_hl()
LAST_NOTIFICATION = nil
inst_main:open_canvas(hl_g, nil)
check(LAST_CANVAS == nil, "guard: canvas đang mở → không mở cửa sổ thứ 2")
inst_main._canvas = nil

-- Tìm notification có chứa chuỗi con, CHỈ sau chỉ mục mark
-- (SHOWN_LIST tích lũy từ đầu file → phải cắt theo thời điểm)
local function shown_after(mark, needle)
    for i = (mark or 0) + 1, #SHOWN_LIST do
        local w = SHOWN_LIST[i]
        if type(w) == "table" and type(w.text) == "string"
            and w.text:find(needle, 1, true) then
            return true
        end
    end
    return false
end

-- I11. Nút "Xem bản vẽ" (B-1): đăng ký + CHỈ hiện khi annotation có marker
do
    local view_fn = registered["12_2_view_drawing"]
    check(view_fn ~= nil, "view: đăng ký key 12_2_view_drawing")
    if view_fn == nil then
        -- code cũ chưa có nút → đã FAIL ở trên; bỏ qua các case sau (không crash)
    else
    check("12_1_write_note" < "12_2_view_drawing"
        and "12_2_view_drawing" < "12_generate_qr_code"
        and "12_2_view_drawing" < "12_search",
        "view: key sắp sau 'Viết', trước 12_generate/12_search")

    -- (a) selection mới (index nil) → ẩn
    local b_a = view_fn(make_flow_hl(), nil)
    check(b_a.show_in_highlight_dialog_func() == false,
        "view: index nil (bôi đen mới) → ẩn nút")
    -- (b) highlight KHÔNG marker → ẩn
    local b_b = view_fn(make_flow_hl({ annotations = {
        [1] = { drawer = true, note = "ghi chú thường" } } }), 1)
    check(b_b.show_in_highlight_dialog_func() == false,
        "view: highlight không marker → ẩn nút")
    -- (c) marker sai/rỗng → ẩn
    local b_c = view_fn(make_flow_hl({ annotations = {
        [1] = { drawer = true, note = "[KHO-VE:]" } } }), 1)
    check(b_c.show_in_highlight_dialog_func() == false,
        "view: marker rỗng/sai → ẩn nút")
    -- (d) CÓ marker → hiện + đúng label
    local b_d = view_fn(make_flow_hl({ annotations = {
        [1] = { drawer = true, note = "[KHO-VE:view-1]" } } }), 1)
    check(b_d.text == "Xem bản vẽ" and b_d.show_in_highlight_dialog_func() == true,
        "view: có marker → hiện nút 'Xem bản vẽ'")
    -- (e) annotation mất (index vượt) → ẩn, không lỗi
    local b_e = view_fn(make_flow_hl({ annotations = {} }), 5)
    check(type(b_e.show_in_highlight_dialog_func) == "function"
        and b_e.show_in_highlight_dialog_func() == false,
        "view: annotation mất → ẩn nút (không lỗi)")
    end
end

-- I12. "Xem bản vẽ": mở đúng nét cũ; thiếu dữ liệu → BÁO + KHÔNG tạo mới
do
    -- (a) marker + JSON + drawing đủ → mở đúng drawing (đọc width từ JSON)
    inst_main._canvas = nil
    local vdoc = Strokes.new_doc("view-doc")
    Strokes.put_drawing(vdoc, {
        id = "view-1", ref_w = 60, ref_h = 70,
        strokes = { { color = "black", width = 7, points = { { 5, 5 }, { 6, 6 } } } },
        updated = "2026-11-14 00:00:00",
    })
    assert(DrawStore.save("view-doc", vdoc, false))
    local hl_v = make_flow_hl({
        settings = { ["writenote_document_id"] = "view-doc" },
        annotations = { [1] = { drawer = true, note = "[KHO-VE:view-1]" } },
    })
    LAST_CANVAS, LAST_NOTIFICATION = nil, nil
    local m0 = #SHOWN_LIST
    inst_main:open_canvas(hl_v, 1, true)
    check(LAST_CANVAS ~= nil and LAST_CANVAS.args.drawing ~= nil
        and LAST_CANVAS.args.drawing.id == "view-1"
        and LAST_CANVAS.args.drawing.strokes[1].width == 7,
        "view: mở đúng drawing cũ (id + nét width 7) từ marker")
    check(not shown_after(m0, "không đọc được"),
        "view: dữ liệu đủ → không báo lỗi")

    -- (d) KHÔNG có marker → báo + không mở (nút cũng bị ẩn — I11)
    inst_main._canvas = nil
    local hl_v4 = make_flow_hl({
        settings = { ["writenote_document_id"] = "view-doc" },
        annotations = { [1] = { drawer = true, note = "chỉ có text" } },
    })
    LAST_CANVAS, LAST_NOTIFICATION = nil, nil
    local m1 = #SHOWN_LIST
    inst_main:open_canvas(hl_v4, 1, true)
    check(LAST_CANVAS == nil, "view: không marker → KHÔNG mở canvas")
    check(shown_after(m1, "chưa có bản vẽ"),
        "view: không marker → báo 'chưa có bản vẽ'")

    -- (b) marker nhưng KHÔNG có file → báo + KHÔNG tạo file
    inst_main._canvas = nil
    local hl_v2 = make_flow_hl({
        settings = { ["writenote_document_id"] = "view-missing-doc" },
        annotations = { [1] = { drawer = true, note = "[KHO-VE:gone-1]" } },
    })
    LAST_CANVAS, LAST_NOTIFICATION = nil, nil
    local m2 = #SHOWN_LIST
    inst_main:open_canvas(hl_v2, 1, true)
    check(LAST_CANVAS == nil, "view: JSON thiếu → KHÔNG mở (không tạo mới)")
    check(shown_after(m2, "Chưa có file bản vẽ"),
        "view: JSON thiếu → báo rõ 'Chưa có file bản vẽ'")
    check(DrawStore.load("view-missing-doc") == nil,
        "view: JSON thiếu → file KHÔNG được tạo ra")

    -- (c) có file nhưng drawing mất → báo + không mở + file giữ nguyên
    inst_main._canvas = nil
    local partial = Strokes.new_doc("view-part-doc")
    Strokes.put_drawing(partial, {
        id = "khac-1", ref_w = 10, ref_h = 10,
        strokes = { { color = "black", width = 2, points = { { 1, 1 } } } },
        updated = "2026-11-14 00:00:00",
    })
    assert(DrawStore.save("view-part-doc", partial, false))
    local part_path = DrawStore.path_for("view-part-doc")
    local part_before = read_all(part_path)
    local hl_v3 = make_flow_hl({
        settings = { ["writenote_document_id"] = "view-part-doc" },
        annotations = { [1] = { drawer = true, note = "[KHO-VE:mat-1]" } },
    })
    LAST_CANVAS, LAST_NOTIFICATION = nil, nil
    local m3 = #SHOWN_LIST
    inst_main:open_canvas(hl_v3, 1, true)
    check(LAST_CANVAS == nil, "view: drawing mất → KHÔNG mở canvas trống")
    check(shown_after(m3, "không còn trong file"),
        "view: drawing mất → báo rõ dữ liệu không còn")
    check(read_all(part_path) == part_before,
        "view: file GIỮ NGUYÊN (không ghi, không tạo mới)")
end

-- I13. VẼ bình thường: marker trỏ dữ liệu thiếu → PHẢI báo (plan §6.2)
do
    -- (a) JSON thiếu + có marker → vẫn mở để vẽ mới NHƯNG báo trước
    inst_main._canvas = nil
    local hl_w1 = make_flow_hl({
        settings = { ["writenote_document_id"] = "warn-missing-doc" },
        annotations = { [1] = { drawer = true, note = "[KHO-VE:w-1]" } },
    })
    LAST_CANVAS, LAST_NOTIFICATION = nil, nil
    local n0 = #SHOWN_LIST
    inst_main:open_canvas(hl_w1, 1)
    check(LAST_CANVAS ~= nil,
        "warn: JSON thiếu + marker → vẫn mở để vẽ mới (file chưa tồn tại)")
    check(shown_after(n0, "chưa có file bản vẽ"),
        "warn: JSON thiếu + marker → BÁO 'chưa có file bản vẽ'")
    check(DrawStore.load("warn-missing-doc") == nil,
        "warn: mở canvas CHƯA tạo file ngay (chỉ lưu khi bấm Lưu)")
    inst_main._canvas = nil

    -- (b) có JSON nhưng drawing mất → báo + KHÔNG ghi đè nét khác
    local wdoc = Strokes.new_doc("warn-part-doc")
    Strokes.put_drawing(wdoc, {
        id = "con-lai", ref_w = 10, ref_h = 10,
        strokes = { { color = "black", width = 2, points = { { 2, 2 } } } },
        updated = "2026-11-14 00:00:00",
    })
    assert(DrawStore.save("warn-part-doc", wdoc, false))
    local wpath = DrawStore.path_for("warn-part-doc")
    local w_before = read_all(wpath)
    local hl_w2 = make_flow_hl({
        settings = { ["writenote_document_id"] = "warn-part-doc" },
        annotations = { [1] = { drawer = true, note = "[KHO-VE:khong-co]" } },
    })
    LAST_CANVAS, LAST_NOTIFICATION = nil, nil
    local n1 = #SHOWN_LIST
    inst_main:open_canvas(hl_w2, 1)
    check(LAST_CANVAS ~= nil,
        "warn: drawing mất → vẫn mở (vẽ mới cùng id, không đụng nét khác)")
    check(shown_after(n1, "không còn trong file"),
        "warn: drawing mất → BÁO rõ trước khi vẽ mới")
    check(read_all(wpath) == w_before,
        "warn: mở canvas KHÔNG ghi đè file (nét 'con-lai' nguyên)")
    inst_main._canvas = nil
end

-- Kiểm chuỗi là UTF-8 hợp lệ (bắt sequence bị cắt cụt giữa chừng)
local function is_valid_utf8(s)
    local i = 1
    while i <= #s do
        local b = s:byte(i)
        local len
        if b < 0x80 then len = 1
        elseif b >= 0xC2 and b <= 0xDF then len = 2
        elseif b >= 0xE0 and b <= 0xEF then len = 3
        elseif b >= 0xF0 and b <= 0xF4 then len = 4
        else return false end
        if i + len - 1 > #s then return false end
        for j = i + 1, i + len - 1 do
            local x = s:byte(j)
            if x < 0x80 or x > 0xBF then return false end
        end
        i = i + len
    end
    return true
end

-- I14. excerpt PHẢI là UTF-8 hợp lệ (bắt lỗi thật: text:sub(1,80) cắt cụt
-- byte 0xE1 → JSON trên máy Tab8C chứa UTF-8 hỏng — soi thấy 2026-11-14)
do
    inst_main._canvas = nil
    local long_vi = string.rep("ặ", 100) -- U+1EAB = 3 byte → 300 byte
    local hl_u = make_flow_hl({
        selected_text = { pos0 = "xp0", pos1 = "xp1", text = long_vi },
    })
    LAST_CANVAS = nil
    inst_main:open_canvas(hl_u, nil)
    local ex = LAST_CANVAS and LAST_CANVAS.args.anchor
        and LAST_CANVAS.args.anchor.excerpt
    check(type(ex) == "string" and #ex <= 80 and is_valid_utf8(ex),
        "utf8: excerpt ≤80 byte, cắt theo ranh giới ký tự — len="
        .. (type(ex) == "string" and tostring(#ex) or "nil")
        .. ", valid=" .. tostring(type(ex) == "string" and is_valid_utf8(ex)))
    check(type(ex) == "string" and ex == string.rep("ặ", math.floor(80 / 3)),
        "utf8: cắt đúng 26 ký tự nghèn 78 byte (không thừa byte cụt)")
    inst_main._canvas = nil

    -- text ASCII thuần → vẫn cắt đúng 80 byte
    local hl_a = make_flow_hl({
        selected_text = { pos0 = "xp0", pos1 = "xp1", text = string.rep("a", 100) },
    })
    LAST_CANVAS = nil
    inst_main:open_canvas(hl_a, nil)
    local exa = LAST_CANVAS and LAST_CANVAS.args.anchor
        and LAST_CANVAS.args.anchor.excerpt
    check(exa == string.rep("a", 80),
        "utf8: text ASCII → excerpt đúng 80 byte")
    inst_main._canvas = nil
end

--------------------------------------------------------------------------------
-- J. canvas.lua THẬT (không qua stub) — Widget:new + hợp đồng refresh region
--
-- Máy thật BOOX Tab8C 2026-11-14 (bug #4): bấm "Hoàn tác" trong canvas →
--   E/NativeThread: Failed to run script: frontend/ui/uimanager.lua:1269:
--   attempt to call method 'openIntersectWith' (a nil value)
-- Nguyên nhân (log máy): flash_ui (mặc định) → nút enqueue region chưa drain
-- trước khi chạy callback → callback của canvas truyền table THÔ (canvas_rect)
-- vào UIManager:setDirty → _refresh gọi region:openIntersectWith trên table
-- thiếu metatable Geom → crash. Test mô phỏng đúng điều kiện stack pending.
--------------------------------------------------------------------------------

package.preload["canvas"] = nil   -- bỏ stub ở đầu file
package.loaded["canvas"] = nil
local CanvasDialog = dofile(PLUGIN_DIR .. "/canvas.lua")
local UIM = require("ui/uimanager")

check(type(CanvasDialog) == "table" and type(CanvasDialog.new) == "function",
    "J0: canvas.lua thật load được qua InputContainer:extend")

local closed_flag = false
local function new_dialog()
    return CanvasDialog:new{
        drawing_id = "j-draw",
        anchor = { kind = "rolling", pos0 = "p0", pos1 = "p1", excerpt = "x" },
        on_save = function() return true end,
        on_cancel = function() end,
        on_closed = function() closed_flag = true end,
    }
end

-- J1. Widget:new gọi init() KHÔNG truyền args (hợp đồng bug #3 — regression)
local dlg = new_dialog()
check(dlg ~= nil and type(dlg.canvas_rect) == "table" and dlg.canvas_rect.w > 0
    and dlg.canvas_rect.h > 0,
    "J1: init() không args → canvas_rect hợp lệ")
check(type(dlg.dimen) == "table" and dlg.dimen.w == 1404 and dlg.dimen.h == 1872,
    "J1: dimen fullscreen 1404x1872 (Screen stub Tab8C)")

-- J2. paintTo thật (bug #3 Screen/Blitbuffer) — vẽ nền + viền, confirm rect
local painted = {}
local bb = { paintRect = function(_, x, y, w, h, c)
    painted[#painted + 1] = { x = x, y = y, w = w, h = h, c = c }
end }
local okp, errp = pcall(dlg.paintTo, dlg, bb, 0, 0)
check(okp, "J2: paintTo(bb, 0, 0) không lỗi" .. (okp and "" or (" — " .. tostring(errp))))
check(#painted >= 4 and dlg.canvas_rect.x == dlg._pad and dlg.canvas_rect.y == dlg._pad,
    "J2: paintTo vẽ nền/viền + canvas_rect confirm theo vị trí thật")

-- J2b. B-2: nhãn màu/độ dày NGAY LÚC MỞ (chưa có _toolbar_changed nào chạy)
-- → trước fix: "Màu: Black" (tên English từ color id) → FAIL ở đây.
local color_txt = dlg.buttontable:getButtonById("color").text
local color_func_txt = dlg.buttontable:getButtonById("color").text_func()
check(color_txt == "Màu: đen" and color_func_txt == "Màu: đen",
    "B-2: mở canvas → 'Màu: đen' (text + text_func, không 'Black') — text="
    .. tostring(color_txt) .. " func=" .. tostring(color_func_txt))
local width_txt = dlg.buttontable:getButtonById("width").text
check(width_txt == "Nét: 5",
    "3a: mở canvas → 'Nét: 5' (mặc định 5, nhãn theo số) — " .. tostring(width_txt))
check(dlg.buttontable:getButtonById("redo").text == "Làm lại",
    "nhãn nút redo đổi 'Trở lại' → 'Làm lại' (redo, không phải Back)")

-- J2c. B-3: nút Hoàn tác/Làm lại PHẢI TẮT khi mở (stack rỗng)
check(dlg.buttontable:getButtonById("undo").enabled == false,
    "B-3: mở canvas (chưa có gì) → Hoàn tác TẮT")
check(dlg.buttontable:getButtonById("redo").enabled == false,
    "B-3: mở canvas (chưa có gì) → Làm lại TẮT")

-- Ghi lại MỌI region truyền vào setDirty (hợp đồng Geom)
local seen_regions = {}
local orig_setDirty = UIM.setDirty
UIM.setDirty = function(self, w, mode, region, dither)
    if region ~= nil then seen_regions[#seen_regions + 1] = region end
    return orig_setDirty(self, w, mode, region, dither)
end

-- Condition như máy: refresh stack CÓ pending (flash_ui enqueue chưa drain)
local function with_pending(fn)
    UIM.__stack = {}
    UIM:seed_refresh()
    local ok, err = pcall(fn)
    UIM.__stack = {}
    return ok, err
end

-- J3. BUG #4: các đường truyền canvas_rect (table thô) vào setDirty
local ok1, e1 = with_pending(function() dlg:_toolbar_changed(true) end)
check(ok1, "J3a: _toolbar_changed(true) (undo/redo redraw) stack pending → không crash"
    .. (ok1 and "" or (" — " .. tostring(e1))))

local ok2, e2 = with_pending(function() dlg:on_draw_action("erase", {}) end)
check(ok2, "J3b: on_draw_action('erase') stack pending → không crash"
    .. (ok2 and "" or (" — " .. tostring(e2))))

-- nút toolbar thật: color/width/tool + undo/redo (vẽ 1 nét trước cho undo bật)
Strokes.pen_down(dlg.canvas, 10, 10)
Strokes.pen_up(dlg.canvas)
-- như đường input thật: nét commit → on_draw_action("finish") → sync nút
dlg:on_draw_action("finish", {})
check(dlg.buttontable:getButtonById("undo").enabled == true,
    "B-3: sau 1 nét → Hoàn tác BẬT")
check(dlg.buttontable:getButtonById("redo").enabled == false,
    "B-3: hành động mới → Làm lại TẮT (xóa nhánh redo)")
local function tap(id)
    local b = dlg.buttontable:getButtonById(id)
    return b and b.callback
end
local ok3, e3 = with_pending(function()
    tap("color")(); tap("width")(); tap("tool")()
    tap("undo")(); tap("redo")()
end)
check(ok3, "J3c: callback nút toolbar (color/width/tool/undo/redo) stack pending → không crash"
    .. (ok3 and "" or (" — " .. tostring(e3))))
-- J3c đã toggle tool → khôi phục bút PEN cho test gesture phía sau
Strokes.set_tool(dlg.canvas, "pen")

-- J3d. Trạng thái enable sau chuỗi undo→redo (thứ tự trong J3c)
local undo_b = dlg.buttontable:getButtonById("undo")
local redo_b = dlg.buttontable:getButtonById("redo")
check(undo_b.enabled == true and redo_b.enabled == false,
    "B-3: sau undo+redo (đủ nét) → Hoàn tác bật, Làm lại tắt")
Strokes.undo(dlg.canvas)
dlg:_toolbar_changed()
check(undo_b.enabled == false and redo_b.enabled == true,
    "B-3: undo hết → TẮT Hoàn tác, BẬT Làm lại")
Strokes.redo(dlg.canvas)
dlg:_toolbar_changed()
check(undo_b.enabled == true and redo_b.enabled == false,
    "B-3: redo xong → BẬT Hoàn tác, TẮT Làm lại")

-- J3e. 3a: bấm nút Nét tuần tự qua đủ 5 mức và quay vòng
local w_start = dlg.canvas.width
local seen_w = {}
for _ = 1, 5 do
    tap("width")()
    seen_w[#seen_w + 1] = dlg.canvas.width
end
local w_set = {}
for _, w in ipairs(seen_w) do w_set[w] = true end
local all_seen = #seen_w == 5
for _, w in ipairs(Strokes.WIDTHS) do
    if not w_set[w] then all_seen = false end
end
check(all_seen and dlg.canvas.width == w_start,
    "3a: 5 lần bấm Nét → đi qua đủ 5 mức rồi quay vòng (bắt đầu "
    .. tostring(w_start) .. " → " .. table.concat(seen_w, ",") .. ")")
check(dlg.buttontable:getButtonById("width").text == "Nét: " .. tostring(dlg.canvas.width),
    "3a: nhãn Nét luôn theo số hiện tại — "
    .. tostring(dlg.buttontable:getButtonById("width").text))

-- J4. MỌI region传入 setDirty phải là Geom (có method openIntersectWith)
local bad_region
for i, r in ipairs(seen_regions) do
    if type(r.openIntersectWith) ~= "function" then bad_region = i; break end
end
check(#seen_regions >= 4, "J4: các đường trên truyền region vào setDirty ("
    .. #seen_regions .. " region)")
check(bad_region == nil,
    "J4: mọi region đều là Geom (openIntersectWith)"
    .. (bad_region and (" — region #" .. bad_region .. " là table thô") or ""))

-- J5. vòng đời stylus: onShow đăng ký (làm TRƯỚC gesture — onGesture cần _open)
local ok6, e6 = pcall(function() dlg:onShow() end)
local input_dev = require("device").input
check(ok6 and dlg._stylus_token ~= nil and input_dev.stylus_callback ~= nil,
    "J5: onShow đăng ký stylus callback (có token)"
    .. (ok6 and "" or (" — " .. tostring(e6))))

-- J6. gesture ngón tay (fallback) vẽ được nét qua onGesture thật
local n0 = #dlg.canvas.strokes
local ok_g, err_g = pcall(function()
    dlg:onGesture({ ges = "touch", pos = { x = 100, y = 100 }, end_pos = { x = 100, y = 100 } })
    dlg:onGesture({ ges = "pan", pos = { x = 100, y = 100 }, end_pos = { x = 160, y = 140 } })
    dlg:onGesture({ ges = "pan_release", pos = { x = 160, y = 140 }, end_pos = { x = 160, y = 140 } })
end)
check(ok_g and #dlg.canvas.strokes > n0,
    "J6: touch→pan→pan_release tạo nét (ngón fallback)"
    .. (ok_g and "" or (" — " .. tostring(err_g))))

-- J7. onCloseWidget hủy callback + gọi on_closed
closed_flag = false
local ok7, e7 = pcall(function() dlg:onCloseWidget() end)
check(ok7 and dlg._stylus_token == nil and input_dev.stylus_callback == nil
    and closed_flag == true,
    "J7: onCloseWidget hủy stylus callback + gọi on_closed"
    .. (ok7 and "" or (" — " .. tostring(e7))))

-- J8. Lưu: do_save → on_save nhận snapshot + notification "Đã lưu bản vẽ."
local saved_snapshot = nil
dlg.on_save = function(d) saved_snapshot = d; return true end
LAST_NOTIFICATION = nil
local ok8, e8 = pcall(function() dlg:do_save() end)
check(ok8 and saved_snapshot ~= nil and saved_snapshot.id == "j-draw"
    and type(saved_snapshot.strokes) == "table",
    "J8: do_save snapshot drawing truyền qua on_save"
    .. (ok8 and "" or (" — " .. tostring(e8))))
check(LAST_NOTIFICATION ~= nil and LAST_NOTIFICATION.text == "Đã lưu bản vẽ.",
    "J8: notification 'Đã lưu bản vẽ.'")

-- J9. Hủy: có thay đổi → ConfirmBox; ok_callback → on_cancel + đóng
LAST_SHOWN = nil
local cancel_called = false
dlg.on_cancel = function() cancel_called = true end
local ok9, e9 = pcall(function() dlg:request_cancel() end)
check(ok9 and LAST_SHOWN ~= nil and type(LAST_SHOWN.ok_callback) == "function",
    "J9: Hủy khi có thay đổi → ConfirmBox xác nhận"
    .. (ok9 and "" or (" — " .. tostring(e9))))
if LAST_SHOWN and LAST_SHOWN.ok_callback then
    LAST_SHOWN.ok_callback()
end
check(cancel_called, "J9: ConfirmBox OK → on_cancel được gọi")

-- J10. do_save THẤT BẠI → KHÔNG đóng, báo lỗi rõ, nét giữ nguyên
-- (kế hoạch §6.1: lỗi sau khi JSON đã ghi không được làm mất nét trong bộ nhớ)
local close_count = 0
local orig_close = UIM.close
UIM.close = function(...)
    close_count = close_count + 1
    return orig_close(...)
end
dlg.on_save = function() return false, "verify" end
LAST_NOTIFICATION = nil
local strokes_j10 = #dlg.canvas.strokes
local ok10, e10 = pcall(function() dlg:do_save() end)
check(ok10 and close_count == 0,
    "J10: do_save lỗi → KHÔNG đóng canvas (vẽ lại được)"
    .. (ok10 and "" or (" — " .. tostring(e10))))
check(LAST_NOTIFICATION ~= nil and type(LAST_NOTIFICATION.text) == "string"
    and LAST_NOTIFICATION.text:find("xác nhận trên đĩa", 1, true) ~= nil,
    "J10: báo lỗi verify rõ — " .. tostring(LAST_NOTIFICATION and LAST_NOTIFICATION.text))
check(#dlg.canvas.strokes == strokes_j10,
    "J10: nét còn nguyên trong bộ nhớ sau khi lưu lỗi")
LAST_SHOWN = nil
local cancel10 = false
dlg.on_cancel = function() cancel10 = true end
local ok10b = pcall(function() dlg:request_cancel() end)
check(ok10b and LAST_SHOWN ~= nil and type(LAST_SHOWN.ok_callback) == "function",
    "J10: Hủy sau lỗi lưu → ConfirmBox xác nhận (không mất nét oan)")
if LAST_SHOWN and LAST_SHOWN.ok_callback then
    LAST_SHOWN.ok_callback()
end
check(cancel10, "J10: ConfirmBox OK → on_cancel được gọi")
UIM.close = orig_close

-- J11. Giới hạn vẽ → notification rõ (plan §6.3 — trước đây im lặng)
dlg.canvas.limit_hit = "strokes"
LAST_NOTIFICATION = nil
local ok11, e11 = pcall(function() dlg:_check_limit() end)
check(ok11 and LAST_NOTIFICATION ~= nil and type(LAST_NOTIFICATION.text) == "string"
    and LAST_NOTIFICATION.text:find("giới hạn", 1, true) ~= nil,
    "J11: cờ limit 'strokes' → notification có 'giới hạn'"
    .. (ok11 and "" or (" — " .. tostring(e11))))
check(dlg.canvas.limit_hit == nil,
    "J11: cờ xoá sau khi báo (không lặp notification)")
dlg.canvas.limit_hit = "points"
LAST_NOTIFICATION = nil
pcall(function() dlg:_check_limit() end)
check(LAST_NOTIFICATION ~= nil and type(LAST_NOTIFICATION.text) == "string"
    and LAST_NOTIFICATION.text:find("điểm", 1, true) ~= nil,
    "J11: cờ limit 'points' → notification giới hạn điểm")
dlg.canvas.limit_hit = nil

UIM.setDirty = orig_setDirty

-------------------------------------------------------------------------------
-- K. note_hook.lua — "Xem bản vẽ" trong cửa sổ ghi chú (bug C, Tab8C)
--
-- Người dùng báo: trong cửa sổ ghi chú không có nút xem bản vẽ; phải đi
-- Highlight menu → … → "Xem bản vẽ". Hook plugin bọc 2 đường core
-- (bookmark:setBookmarkNote → InputDialog "Edit note";
--  highlight:showHighlightNoteOrDialog → TextViewer "Note") và CHỈ thêm nút
-- khi annotation có marker [KHO-VE:…]. Callback mở canvas CHẾ ĐỘ CHỈ XEM.
-------------------------------------------------------------------------------

-- Dùng lại stub canvas (section J đã xong) — không dựng widget thật lần nữa.
package.preload["canvas"] = function()
    return {
        new = function(_, args)
            LAST_CANVAS = { args = args }
            return LAST_CANVAS
        end,
    }
end
package.loaded["canvas"] = nil

local NoteHook = require("note_hook")

-- UI giả bám hợp đồng core: 2 hàm mở widget THẬT qua UIManager:show rồi trả về.
local function make_note_ui(opts)
    opts = opts or {}
    local ui = {
        annotation = { annotations = opts.annotations or {} },
    }
    ui.bookmark = {
        getBookmarkItemIndex = function(_, item)
            return type(item) == "table" and item.index or nil
        end,
        setBookmarkNote = function(_, item_or_index)
            local idx = type(item_or_index) == "table"
                and item_or_index.index or item_or_index
            ui.last_bm_index = idx
            local dlg = {
                title = "Edit note", width = 500, button_padding = 10,
                added = {},
                addWidget = function(self, w)
                    self.added[#self.added + 1] = w
                end,
            }
            ui.last_dialog = dlg
            UIM:show(dlg)
            return true
        end,
    }
    ui.highlight = {
        showHighlightNoteOrDialog = function(_, index)
            ui.last_hl_index = index
            local tv = {
                title = "Note", buttons_table = {},
                reinit = function(self) self.reinit_called = true end,
            }
            ui.last_tv = tv
            UIM:show(tv)
            return true
        end,
        onClose = function() end,
        addToHighlightDialog = function() end,
    }
    ui.highlight.ui = ui
    return ui
end

-- K1. resolve index + marker (thuần)
do
    check(type(NoteHook) == "table" and type(NoteHook.install) == "function",
        "K1: note_hook load được (có install)")
    local bm_probe = { getBookmarkItemIndex = function(_, item) return item.index end }
    check(NoteHook.resolve_index(bm_probe, 3) == 3, "K1: index số giữ nguyên")
    check(NoteHook.resolve_index(bm_probe, { index = 4 }) == 4,
        "K1: item bảng → getBookmarkItemIndex")
    check(NoteHook.resolve_index({}, { index = 4 }) == nil,
        "K1: thiếu getBookmarkItemIndex → nil")
    check(NoteHook.resolve_index(bm_probe, "x") == nil, "K1: tham số lạ → nil")

    local ui_probe = { annotation = { annotations = {
        [1] = { note = "[KHO-VE:abc]" },
        [2] = { note = "chữ thường" },
        [3] = {},
    } } }
    check(NoteHook.has_marker(ui_probe, 1) == true, "K1: annotation có marker → true")
    check(NoteHook.has_marker(ui_probe, 2) == false, "K1: không marker → false")
    check(NoteHook.has_marker(ui_probe, 3) == false, "K1: note nil → false")
    check(NoteHook.has_marker(ui_probe, 9) == false, "K1: index ngoài → false")
end

-- K2. editor InputDialog: thêm nút qua addWidget (API công khai)
do
    local opened = {}
    local open_view = function(index) opened[#opened + 1] = index end
    local dlg = {
        title = "Edit note", width = 500, button_padding = 10, added = {},
        addWidget = function(self, w) self.added[#self.added + 1] = w end,
        onCloseKeyboard = function(self) self.keyboard_closed = true end,
    }
    check(NoteHook.attach_input_dialog(dlg, open_view, 1) == true,
        "K2: attach editor → true")
    check(#dlg.added == 1 and dlg.added[1].text == "Xem bản vẽ",
        "K2: thêm đúng 1 nút 'Xem bản vẽ'")
    check(dlg.added[1].width == 480,
        "K2: nút rộng = dialog.width - 2*button_padding")
    dlg.added[1].callback()
    check(opened[1] == 1, "K2: bấm nút → open_view(index)")
    check(dlg.keyboard_closed == true,
        "K2: bấm nút chỉ ẩn bàn phím, KHÔNG đóng dialog (giữ text đang gõ)")
    check(dlg.added[1] ~= nil and #dlg.added == 1,
        "K2: dialog vẫn còn sau callback (không bị đóng/thay)")
    check(NoteHook.attach_input_dialog(dlg, open_view, 1) == false,
        "K2: gọi lần 2 → không thêm trùng")
    check(NoteHook.attach_input_dialog({}, open_view, 1) == false,
        "K2: dialog thiếu addWidget → false")

    -- Bàn phím ảo VẪN hiện sau onCloseKeyboard (máy thật Tab8C 2026-11-14:
    -- addWidget → InputDialog:init(true) tạo lại _input_widget; keyboard ĐANG
    -- hiện là instance CŨ trong stack → phải đóng trực tiếp theo stack).
    local kb = { name = "VirtualKeyboard", visible = true }
    function kb:isVisible() return self.visible end
    local dlg2 = {
        title = "Edit note", width = 500, button_padding = 10, added = {},
        addWidget = function(self, w) self.added[#self.added + 1] = w end,
        onCloseKeyboard = function(self) self.kb_closed = true end, -- giả: KHÔNG ẩn
        _input_widget = { keyboard = { isVisible = function() return false end } },
    }
    UIM:show(dlg2)
    UIM:show(kb)   -- keyboard CŨ (instance khác _input_widget.keyboard)
    check(NoteHook.attach_input_dialog(dlg2, open_view, 1) == true,
        "K2b: attach dialog đang mở keyboard → true")
    local n_open = #opened
    dlg2.added[1].callback()
    check(dlg2.kb_closed == true, "K2b: vẫn gọi onCloseKeyboard (API core)")
    check(UIM:getTopmostVisibleWidget() ~= kb,
        "K2b: keyboard cũ còn trong stack → đóng trực tiếp")
    check(#opened == n_open + 1 and opened[#opened] == 1,
        "K2b: vẫn mở canvas đúng index sau khi ẩn bàn phím")
    UIM:close(dlg2)
end

-- K3. note view TextViewer: chèn hàng nút đầu + reinit
do
    local opened = {}
    local open_view = function(index) opened[#opened + 1] = index end
    local tv = {
        title = "Note", buttons_table = {},
        reinit = function(self) self.reinit_called = true end,
    }
    check(NoteHook.attach_textviewer(tv, open_view, 2) == true,
        "K3: attach note view → true")
    check(#tv.buttons_table == 1 and tv.buttons_table[1][1].text == "Xem bản vẽ",
        "K3: chèn hàng nút đầu tiên")
    check(tv.reinit_called == true, "K3: reinit được gọi sau khi chèn")
    tv.buttons_table[1][1].callback()
    check(opened[#opened] == 2, "K3: callback note view → open_view(index)")
    check(NoteHook.attach_textviewer(tv, open_view, 2) == false,
        "K3: gọi lần 2 → không chèn trùng")
    check(NoteHook.attach_textviewer({}, open_view, 2) == false,
        "K3: thiếu buttons_table → false")
    local tv2 = { buttons_table = {} }
    check(NoteHook.attach_textviewer(tv2, open_view, 2) == true
        and not tv2.reinit_called,
        "K3: thiếu reinit → vẫn chèn được (setDirty fallback)")
end

-- K4. install: chỉ thêm khi CÓ marker, cả editor + note view, idempotent
do
    local ui = make_note_ui({ annotations = {
        [1] = { note = "[KHO-VE:abc]" },
        [2] = { note = "ghi chú thường" },
    } })
    local opened = {}
    local installed = NoteHook.install(ui, function(index)
        opened[#opened + 1] = index
    end)
    check(installed == true, "K4: install → true (bọc 2 đường)")
    local wrapped_bm = ui.bookmark.setBookmarkNote
    local wrapped_hl = ui.highlight.showHighlightNoteOrDialog

    -- (a) editor: highlight có marker → có nút + bấm mở đúng index
    ui.bookmark:setBookmarkNote(1)
    check(ui.last_dialog ~= nil and #ui.last_dialog.added == 1,
        "K4a: editor (có marker) → có nút")
    ui.last_dialog.added[1].callback()
    check(opened[1] == 1, "K4a: nút editor → open_view(1)")
    UIM:close(ui.last_dialog)

    -- (b) editor nhận ITEM BẢNG → resolve qua getBookmarkItemIndex
    ui.bookmark:setBookmarkNote({ index = 1 })
    check(ui.last_dialog ~= nil and #ui.last_dialog.added == 1,
        "K4b: item bảng → resolve index, vẫn thêm nút")
    UIM:close(ui.last_dialog)

    -- (c) editor: note KHÔNG marker → không thêm nút
    ui.bookmark:setBookmarkNote(2)
    check(ui.last_dialog ~= nil and #ui.last_dialog.added == 0,
        "K4c: note không marker → KHÔNG thêm nút")
    UIM:close(ui.last_dialog)

    -- (d) note view: có marker → chèn; bấm mở đúng; không marker → không chèn
    ui.highlight:showHighlightNoteOrDialog(1)
    check(ui.last_tv ~= nil and #ui.last_tv.buttons_table == 1,
        "K4d: note view (có marker) → chèn hàng nút")
    ui.last_tv.buttons_table[1][1].callback()
    check(opened[#opened] == 1, "K4d: nút note view → open_view(1)")
    UIM:close(ui.last_tv)
    ui.highlight:showHighlightNoteOrDialog(2)
    check(ui.last_tv ~= nil and #ui.last_tv.buttons_table == 0,
        "K4d: note view không marker → không chèn")
    UIM:close(ui.last_tv)

    -- (e) idempotent: install lần 2 không bọc chồng
    check(NoteHook.install(ui, function() end) == false,
        "K4e: install lần 2 → false (không bọc chồng)")
    check(ui.bookmark.setBookmarkNote == wrapped_bm
        and ui.highlight.showHighlightNoteOrDialog == wrapped_hl,
        "K4e: hàm giữ nguyên sau lần install 2")
end

-- K5. install từ chối tham số thiếu
do
    check(NoteHook.install(nil, function() end) == false, "K5: ui nil → false")
    check(NoteHook.install({}, function() end) == false, "K5: ui rỗng → false")
    check(NoteHook.install({ bookmark = {} }, nil) == false, "K5: open_view nil → false")
end

-- K7. BÀN PHÍM ẢO đè lên InputDialog (đúng máy thật Tab8C 2026-11-14):
-- getTopmostVisibleWidget trả keyboard → nút KHÔNG được thêm. find_dialog phải
-- quét window stack để thấy dialog bên dưới.
do
    local ui = { annotation = { annotations = { [1] = { note = "[KHO-VE:kb]" } } } }
    local opened = {}
    ui.bookmark = {
        getBookmarkItemIndex = function(_, item) return item.index end,
        setBookmarkNote = function(_, idx)
            ui.last_bm_index = idx
            local dlg = {
                title = "Edit note", width = 500, button_padding = 10, added = {},
                addWidget = function(self, w) self.added[#self.added + 1] = w end,
            }
            ui.last_dialog = dlg
            UIM:show(dlg)
            local kb = { name = "keyboard" }   -- InputDialog:onShowWidget → show
            ui.last_kb = kb                    -- keyboard ĐÈ lên dialog
            UIM:show(kb)
            return true
        end,
    }
    ui.highlight = { addToHighlightDialog = function() end }
    check(NoteHook.install(ui, function(i) opened[#opened + 1] = i end) == true,
        "K7: install editor hook → true")
    ui.bookmark:setBookmarkNote(1)
    check(UIM:getTopmostVisibleWidget() == ui.last_kb,
        "K7: topmost = bàn phím (đúng điều kiện gây lỗi cũ)")
    check(#ui.last_dialog.added == 1 and ui.last_dialog.added[1].text == "Xem bản vẽ",
        "K7: nút VẪN được thêm dù keyboard nằm trên dialog")
    ui.last_dialog.added[1].callback()
    check(opened[1] == 1, "K7: bấm nút → open_view(1)")
    UIM:close(ui.last_dialog)
    UIM:close(ui.last_kb)
end

-- K6. main.lua nối hook thật: init cài hook → nút ghi chú mở canvas CHỈ XEM
do
    local ui = make_note_ui({ annotations = {
        [1] = { drawer = true, note = "[KHO-VE:view-1]" },
    } })
    ui.document = { file = "/tmp/fake-book.epub" }
    ui.doc_settings = {
        readSetting = function(_, k)
            if k == "writenote_document_id" then return "note-hook-doc" end
        end,
        saveSetting = function() end,
    }
    ui.saveSettings = function() end
    local inst_k = WriteNote:new{ ui = ui }
    check(inst_k ~= nil and ui.bookmark._writenote_hooked == true
        and ui.highlight._writenote_hooked == true,
        "K6: WriteNote:init cài hook cho cả editor + note view")

    local vdoc = Strokes.new_doc("note-hook-doc")
    Strokes.put_drawing(vdoc, {
        id = "view-1", ref_w = 60, ref_h = 70,
        strokes = { { color = "black", width = 7, points = { { 5, 5 }, { 6, 6 } } } },
        updated = "2026-11-14 00:00:00",
    })
    assert(DrawStore.save("note-hook-doc", vdoc, false))

    LAST_CANVAS = nil
    ui.bookmark:setBookmarkNote(1)
    local dlg = ui.last_dialog
    check(dlg ~= nil and #dlg.added == 1, "K6: editor có nút xem bản vẽ")
    dlg.added[1].callback()
    check(LAST_CANVAS ~= nil and LAST_CANVAS.args.drawing ~= nil
        and LAST_CANVAS.args.drawing.id == "view-1"
        and LAST_CANVAS.args.drawing.strokes[1].width == 7,
        "K6: nút ghi chú → mở canvas CHỈ XEM đúng drawing cũ")
    check(inst_k._canvas ~= nil, "K6: canvas được show qua đúng instance plugin")
    inst_k._canvas = nil -- stub không tự đóng
    UIM:close(dlg)
end

--------------------------------------------------------------------------------
-- Cleanup tmp (guard chặt: chỉ rm thư mục start với prefix test này)
--------------------------------------------------------------------------------

for _, d in ipairs(TMP_DIRS) do
    if type(d) == "string" and d:sub(1, #TMP_PREFIX) == TMP_PREFIX
        and #d > #TMP_PREFIX then
        os.execute("rm -rf '" .. d .. "'")
    end
end

--------------------------------------------------------------------------------

print(string.format("WRITENOTE_VERIFY_%s (%d passed, %d failed)",
    failed == 0 and "OK" or "FAILED", passed, failed))
os.exit(failed == 0 and 0 or 1)
