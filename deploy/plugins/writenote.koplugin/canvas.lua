--[[--
canvas.lua — cửa sổ canvas vẽ (M2, CỜ THỬ NGHIỆM).

Vẽ stroke dưới dạng widget được repaint trực tiếp (paintRect — hỗ trợ rotation
của Blitbuffer), KHÔNG dùng buffer ngoài. Layout fullscreen:
  canvas区域 phía trên · toolbar (ButtonTable) phía dưới.

AN TOÀN INPUT (kế hoạch §2.1):
  - Stylus: đăng ký trong onShow, hủy trong onCloseWidget (mọi đường đóng đều
    qua UIManager:close → CloseWidget event). Sở hữu qua Stylus.register/
    unregister — không đè callback của bên khác.
  - Ngón tay: onGesture của dialog (children — buttons — được chance consume
    trước qua WidgetContainer:handleEvent). TRẢ VỀ true cho MỌI gesture còn
    lại → không lật trang reader phía sau.
  - Chỉ chiếm slot khi down TRONG canvas (xem stylus.lua).

LƯU: dialog KHÔNG tự lưu — trả snapshot drawing qua on_save callback
(main.lua lo hợp đồng 2 nơi + verify). Hủy = đóng, không đụng dữ liệu cũ.

@module writenote.canvas
--]]

local ButtonTable = require("ui/widget/buttontable")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
-- Screen KHÔNG phải global trong KOReader — phải require (bug máy thật #3:
-- "attempt to index global 'Screen' (a nil value)" — verify host lọt do stub).
local Screen = require("device").screen
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local Notification = require("ui/widget/notification")
local Size = require("ui/size")
local Strokes = require("strokes")
local Stylus = require("stylus")
local UIManager = require("ui/uimanager")
local Blitbuffer = require("ffi/blitbuffer")
local T = require("ffi/util").template
local logger = require("logger")
local _ = require("gettext")

local CanvasDialog = InputContainer:extend{
    name = "writenote_canvas",
    is_doc_only = true,
}

-- id → màu BlitBuffer (từ strokes.COLORS, validate tại load)
local COLOR_BY_ID = {}
for _, cdef in ipairs(Strokes.COLORS) do
    COLOR_BY_ID[cdef.id] = Blitbuffer[cdef.bb]
end

local TOOL_LABELS = { pen = _("Bút"), eraser = _("Tẩy") }

-- Map nhãn màu VI DÙNG CHUNG cho cả lúc mở canvas (text_func của nút) lẫn
-- sau khi đổi (setText trong _toolbar_changed). Trước đây 2 chỗ khác nhau →
-- mở ra "Màu: Black" (tên English), đổi màu mới thành "Màu: đen" (bug B-2).
local COLOR_LABELS = { black = _("đen"), dark = _("xám đậm"), light = _("xám nhạt") }
local function color_label_of(color_id)
    return T(_("Màu: %1"), COLOR_LABELS[color_id] or color_id)
end
-- Nhãn độ dày hiển thị bằng SỐ (5 mức — kế hoạch §3a: "hiển thị rõ bằng số")
local function width_label_of(width)
    return T(_("Nét: %1"), width)
end

--------------------------------------------------------------------------------

function CanvasDialog:init()
    -- ⚠️ KOReader Widget:new gọi o:init() KHÔNG truyền tham số (widget.lua:46):
    -- args LUÔN nil ở đây. Các field (drawing, drawing_id, anchor, on_save,
    -- on_cancel, on_closed) đã nằm trên self từ table truyền vào CanvasDialog:new{...}.
    -- Viết init(args) theo convention Lua thường → crash máy thật:
    --   "attempt to index local 'args' (a nil value)"

    self._open = false
    self.route_state = Strokes.new_route_state()
    self.layout_scale, self.layout_ox, self.layout_oy = 1, 0, 0

    local pad = Size.padding.default
    self._pad = pad
    self.screen_w, self.screen_h = Screen:getWidth(), Screen:getHeight()

    -- Canvas state: drawing cũ → giữ ref của nó (letterbox khi render);
    -- vẽ mới → ref sẽ set sau khi layout xong (set_ref, chưa có nét nào).
    if type(self.drawing) == "table" then
        self.canvas = Strokes.canvas_from_drawing(self.drawing)
    else
        self.canvas = Strokes.new_canvas(1, 1) -- ref set lại sau layout
    end

    -- Toolbar TRƯỚC để biết chiều cao (ButtonTable getSize tính được ngay)
    self.buttontable = ButtonTable:new{
        width = self.screen_w - 2 * pad,
        buttons = self:_build_toolbar(),
        show_parent = self,
    }
    local bt_h = self.buttontable:getSize().h
    self._bt_h = bt_h

    self.canvas_w = self.screen_w - 2 * pad
    self.canvas_h = self.screen_h - bt_h - 3 * pad
    if self.canvas_h < 60 then self.canvas_h = 60 end

    if not self.drawing then
        Strokes.set_ref(self.canvas, self.canvas_w, self.canvas_h)
    end

    -- Rect canvas theo tọa độ MÀN (dialog fullscreen tại 0,0; paintTo confirm lại)
    -- PHẢI là Geom (metatable) — table thô bị UIManager:_refresh ném lỗi
    -- "attempt to call method 'openIntersectWith'" khi refresh stack đang có
    -- pending (flash_ui enqueue nút trước khi chạy callback) — crash máy thật
    -- Tab8C 2026-11-14 khi bấm Hoàn tác/Tẩy (bug #4).
    self.canvas_rect = Geom:new{
        x = pad, y = pad,
        w = self.canvas_w, h = self.canvas_h,
    }

    -- Nếu là drawing cũ có ref size khác → letterbox mapping cho input/render
    local c = self.canvas
    if c.ref_w ~= self.canvas_w or c.ref_h ~= self.canvas_h then
        self.layout_scale, self.layout_ox, self.layout_oy =
            Strokes.layout(c.ref_w, c.ref_h, self.canvas_w, self.canvas_h)
    end

    -- Trở thành child để tap trên toolbar được propagate tới ButtonTable
    self[1] = self.buttontable

    self.dimen = Geom:new{ x = 0, y = 0, w = self.screen_w, h = self.screen_h }
    self.covers_fullscreen = true

    -- Back key → Hủy (giống ButtonDialog)
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
    end

    -- Trạng thái nút Undo/Redo theo stack NGAY khi mở (bug B-3): canvas mở
    -- lại với nét có sẵn → undo/redo stack rỗng → 2 nút phải TẮT từ đầu.
    -- Chỉ sync state, KHÔNG setDirty (widget chưa show).
    self:_sync_buttons()
end

function CanvasDialog:_build_toolbar()
    local c = self.canvas
    local function color_label()
        return color_label_of(c.color)
    end
    local function width_label()
        return width_label_of(c.width)
    end
    return {
        {
            { id = "color", text_func = color_label, callback = function()
                local n = #Strokes.COLORS
                for i, cdef in ipairs(Strokes.COLORS) do
                    if cdef.id == c.color then
                        Strokes.set_color(c, Strokes.COLORS[i % n + 1].id)
                        break
                    end
                end
                self:_toolbar_changed()
            end },
            { id = "width", text_func = width_label, callback = function()
                local n = #Strokes.WIDTHS
                for i, w in ipairs(Strokes.WIDTHS) do
                    if w == c.width then
                        Strokes.set_width(c, Strokes.WIDTHS[i % n + 1])
                        break
                    end
                end
                self:_toolbar_changed()
            end },
            { id = "tool", text_func = function()
                return TOOL_LABELS[c.tool] or _("Bút")
            end, callback = function()
                Strokes.set_tool(c, c.tool == "eraser" and "pen" or "eraser")
                self:_toolbar_changed()
            end },
            { id = "undo", text = _("Hoàn tác"), callback = function()
                Strokes.undo(c)
                self:_toolbar_changed(true)
            end },
            { id = "redo", text = _("Làm lại"), callback = function()
                Strokes.redo(c)
                self:_toolbar_changed(true)
            end },
        },
        {
            { id = "save", text = _("Lưu"), callback = function() self:do_save() end },
            { id = "cancel", text = _("Hủy"), callback = function() self:request_cancel() end },
        },
    }
end

-- Đồng bộ NHÃN + trạng thái enable nút theo canvas state — KHÔNG setDirty.
-- Dùng lúc init (ButtonTable chưa show → refresh sớm không cần) và được
-- _toolbar_changed gọi trước khi refresh (bug B-3: nút Hoàn tác/Trở lại bật
-- dù chưa có gì để undo/redo khi mở canvas).
function CanvasDialog:_sync_buttons()
    local c = self.canvas
    local color_btn = self.buttontable:getButtonById("color")
    if color_btn then
        color_btn:setText(color_label_of(c.color), color_btn.width)
    end
    local width_btn = self.buttontable:getButtonById("width")
    if width_btn then
        width_btn:setText(width_label_of(c.width), width_btn.width)
    end
    local tool_btn = self.buttontable:getButtonById("tool")
    if tool_btn then
        tool_btn:setText(TOOL_LABELS[c.tool] or _("Bút"), tool_btn.width)
    end
    local undo_btn = self.buttontable:getButtonById("undo")
    if undo_btn then
        if Strokes.can_undo(c) then undo_btn:enable() else undo_btn:disable() end
    end
    local redo_btn = self.buttontable:getButtonById("redo")
    if redo_btn then
        if Strokes.can_redo(c) then redo_btn:enable() else redo_btn:disable() end
    end
end

-- Cập nhật nhãn/enable nút sau khi state đổi. redraw=true → vẽ lại vùng canvas
-- (undo/redo/erase đổi cấu trúc nét).
function CanvasDialog:_toolbar_changed(redraw)
    self:_sync_buttons()
    if redraw then
        self:_mark_dirty(self.canvas_rect)
    end
    -- refresh vùng toolbar (nhãn/enable state)
    local region = Geom:new{
        x = self.dimen.x + self._pad,
        y = self.dimen.y + self.screen_h - self._bt_h - self._pad,
        w = self.screen_w - 2 * self._pad,
        h = self._bt_h,
    }
    UIManager:setDirty(self, "ui", region)
end

--------------------------------------------------------------------------------
-- Vẽ
--------------------------------------------------------------------------------

-- Vẽ 1 nét (local coords = ref qua layout letterbox) vào bb tại offset (ox,oy)
local function draw_stroke(bb, stroke, ox, oy, scale, off_x, off_y)
    local color = COLOR_BY_ID[stroke.color] or Blitbuffer.COLOR_BLACK
    local w = math.max(1, math.floor(stroke.width * scale + 0.5))
    local half = math.floor(w / 2)
    local pts = stroke.points
    local function px(p) return ox + p[1] * scale + off_x, oy + p[2] * scale + off_y end
    if #pts == 1 then
        local x, y = px(pts[1])
        bb:paintRect(x - half, y - half, w, w, color)
        return
    end
    for i = 1, #pts - 1 do
        local x0, y0 = px(pts[i])
        local x1, y1 = px(pts[i + 1])
        local dx, dy = x1 - x0, y1 - y0
        local steps = math.max(math.abs(dx), math.abs(dy))
        steps = steps < 1 and 1 or math.floor(steps)
        for s = 0, steps do
            local t = s / steps
            local x = math.floor(x0 + dx * t + 0.5)
            local y = math.floor(y0 + dy * t + 0.5)
            bb:paintRect(x - half, y - half, w, w, color)
        end
    end
end

function CanvasDialog:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    -- Confirm rect theo vị trí thực (dialog fullscreen → thường là 0,0)
    self.canvas_rect.x = x + self._pad
    self.canvas_rect.y = y + self._pad

    -- Nền dialog
    bb:paintRect(x, y, self.screen_w, self.screen_h, Blitbuffer.COLOR_WHITE)

    -- Vùng canvas + viền nhạt
    local r = self.canvas_rect
    bb:paintRect(r.x, r.y, r.w, r.h, Blitbuffer.COLOR_WHITE)
    bb:paintRect(r.x, r.y, r.w, 1, Blitbuffer.COLOR_GRAY_B)
    bb:paintRect(r.x, r.y + r.h - 1, r.w, 1, Blitbuffer.COLOR_GRAY_B)
    bb:paintRect(r.x, r.y, 1, r.h, Blitbuffer.COLOR_GRAY_B)
    bb:paintRect(r.x + r.w - 1, r.y, 1, r.h, Blitbuffer.COLOR_GRAY_B)

    -- Nét vẽ
    local c = self.canvas
    for _, stroke in ipairs(c.strokes) do
        draw_stroke(bb, stroke, r.x, r.y, self.layout_scale,
            self.layout_ox, self.layout_oy)
    end
    if c.current then
        draw_stroke(bb, c.current, r.x, r.y, self.layout_scale,
            self.layout_ox, self.layout_oy)
    end

    -- Toolbar
    self.buttontable:paintTo(bb, x + self._pad, y + self.screen_h - self._bt_h - self._pad)
end

function CanvasDialog:getSize()
    return self.dimen
end

-- Đánh dấu vùng cần refresh sau khi thêm nét (partial).
-- bbox local → screen. action = "extend"|"start"|"restart"
function CanvasDialog:_mark_segment_dirty(x0, y0, x1, y1, w)
    local r = self.canvas_rect
    if not r then return end
    local scale, off_x, off_y = self.layout_scale, self.layout_ox, self.layout_oy
    local m = math.ceil(w * scale / 2) + 2
    local xs = { x0 * scale + off_x + r.x, x1 * scale + off_x + r.x }
    local ys = { y0 * scale + off_y + r.y, y1 * scale + off_y + r.y }
    local region = Geom:new{
        x = math.min(xs[1], xs[2]) - m,
        y = math.min(ys[1], ys[2]) - m,
        w = math.abs(xs[1] - xs[2]) + 2 * m,
        h = math.abs(ys[1] - ys[2]) + 2 * m,
    }
    UIManager:setDirty(self, "partial", region)
end

function CanvasDialog:_mark_dirty(region)
    if not region then return end
    UIManager:setDirty(self, "partial", region)
end

-- Báo giới hạn vẽ (500 nét / 5000 điểm/nét — kế hoạch §6.3): Strokes đánh
-- dấu cờ khi TỪ CHỐI nhận thêm; ở đây convert sang notification rõ ràng,
-- không để người dùng tưởng đã vẽ đầy đủ. Bọc pcall — đang ở input callback.
function CanvasDialog:_check_limit()
    local c = self.canvas
    local kind = c and c.limit_hit
    if not kind then return end
    c.limit_hit = nil
    local msg
    if kind == "strokes" then
        msg = T(_("Đã đạt giới hạn %1 nét — không thêm được nét mới."),
            Strokes.LIMITS.max_strokes)
    else
        msg = T(_("Nét đang vẽ đã đạt giới hạn %1 điểm — không thêm điểm."),
            Strokes.LIMITS.max_points_per_stroke)
    end
    local ok, err = pcall(function()
        UIManager:show(Notification:new{ text = msg })
    end)
    if not ok then
        logger.err("writenote: limit notify error: " .. tostring(err))
    end
end

-- Nhận action từ input adapter → render incremental / full redraw
function CanvasDialog:on_draw_action(action, ev)
    local c = self.canvas
    if action == "start" or action == "restart" then
        local cur = c.current
        if cur and cur.points[1] then
            local p = cur.points[1]
            self:_mark_segment_dirty(p[1], p[2], p[1], p[2],
                cur.width or Strokes.DEFAULT_WIDTH)
        end
    elseif action == "extend" then
        local cur = c.current
        if cur and #cur.points >= 2 then
            local a, b = cur.points[#cur.points - 1], cur.points[#cur.points]
            self:_mark_segment_dirty(a[1], a[2], b[1], b[2], cur.width)
        end
    elseif action == "erase" then
        -- tẩy đổi cấu trúc → vẽ lại toàn vùng canvas + update undo/redo
        self:_mark_dirty(self.canvas_rect)
        self:_toolbar_changed()
    elseif action == "finish" then
        -- nét commit → undo/redo đổi enable
        self:_toolbar_changed()
    end
end

--------------------------------------------------------------------------------
-- Input: stylus (đăng ký theo vòng đời show/close) + ngón tay (gesture)
--------------------------------------------------------------------------------

function CanvasDialog:onShow()
    self._open = true
    local input = Device.input
    if not input or type(input.registerStylusCallback) ~= "function" then
        logger.warn("writenote: no registerStylusCallback — stylus disabled")
        self._stylus_token = nil
        return
    end
    local adapter = Stylus.new{
        is_open = function() return self._open end,
        canvas_rect = function() return self.canvas_rect end,
        canvas = function() return self.canvas end,
        route_state = function() return self.route_state end,
        to_ref = function(lx, ly)
            return (lx - self.layout_ox) / self.layout_scale,
                   (ly - self.layout_oy) / self.layout_scale
        end,
        on_action = function(action, ev) self:on_draw_action(action, ev) end,
        pre_active = Stylus.snapshot_active_slots(input),
        input = input,
    }
    self._stylus_adapter = adapter
    self._stylus_token = Stylus.register(input, function(_, slot)
        -- bọc pcall: lỗi trong callback không được giết input loop
        local ok, dominated = pcall(adapter.handle_slot, adapter, slot)
        if not ok then
            logger.err("writenote: stylus callback error: " .. tostring(dominated))
            return false
        end
        self:_check_limit() -- vừa có nét bị từ chối (giới hạn) → báo ngay
        return dominated
    end)
end

function CanvasDialog:onCloseWidget()
    self._open = false
    if self._stylus_token then
        local restored = Stylus.unregister(self._stylus_token)
        logger.dbg("writenote: stylus unregistered, restored=" .. tostring(restored))
        self._stylus_token = nil
    end
    -- đóng contact còn dang (state chết theo dialog — chỉ để gọn)
    Strokes.route_flush(self.canvas, self.route_state)
    if self.on_closed then
        local ok, err = pcall(self.on_closed)
        if not ok then logger.err("writenote: on_closed error: " .. tostring(err)) end
    end
end

-- Gesture ngón tay (fallback): children (buttons) consume trước; phần còn lại
-- vào đây. TRẢ VỀ true luôn — modal, không lật trang phía sau.
function CanvasDialog:onGesture(ges)
    if not self._open or type(ges) ~= "table" or not ges.ges then
        return true
    end
    local adapter = self._stylus_adapter
    if adapter and ges.pos then
        local events = adapter:handle_gesture(ges.ges, ges.pos, ges.end_pos)
        if events then
            for _, ev in ipairs(events) do
                local action = Strokes.route(self.canvas, self.route_state, ev)
                if action and action ~= "ignore" then
                    self:on_draw_action(action, ev)
                end
            end
        end
    end
    self:_check_limit() -- vừa có nét bị từ chối (giới hạn) → báo ngay
    return true
end

--------------------------------------------------------------------------------
-- Lưu / Hủy
--------------------------------------------------------------------------------

-- Mã lỗi từ save flow (main.lua) → tiếng Việt
local SAVE_ERRORS = {
    no_ui = _("Không mở được ghi chú — trạng thái sách không hợp lệ."),
    missing_annotation = _("Đoạn văn đã biến mất — chưa lưu được."),
    json_load = _("Không đọc được file bản vẽ cũ — chưa ghi đè (bạn có thể xoá file trong thư mục notes để vẽ lại)."),
    json_save = _("Ghi file bản vẽ bị lỗi — CHƯA được lưu."),
    put = _("Dữ liệu nét vẽ không hợp lệ — chưa lưu."),
    marker = _("Lưu file OK nhưng chưa gắn được vào ghi chú — thử lại lần nữa."),
    verify = _("Lưu chưa được xác nhận trên đĩa — thử lại."),
    flush = _("Lưu chưa được ghi xuống file cài đặt — thử lại."),
    no_document_id = _("Thiếu định danh sách — chưa lưu được."),
}

function CanvasDialog:do_save()
    -- Chốt contact đang dở trước khi snapshot
    Strokes.route_flush(self.canvas, self.route_state)
    local drawing = Strokes.drawing_from_canvas(self.canvas, self.drawing_id,
        self.anchor)
    if type(self.on_save) ~= "function" then
        UIManager:show(Notification:new{ text = SAVE_ERRORS.no_ui })
        return
    end
    local ok, a, b = pcall(self.on_save, drawing)
    -- on_save trả về: true | false, err_code (pcall: true, ok, err)
    local saved, err
    if ok then
        saved, err = a, b
    else
        saved, err = false, "exception"
        logger.err("writenote: on_save exception: " .. tostring(a))
    end
    if saved then
        UIManager:show(Notification:new{ text = _("Đã lưu bản vẽ.") })
        -- Lưu thành công → đóng TRỰC TIẾP (KHÔNG qua on_cancel — đó là nhánh hủy)
        UIManager:close(self, "ui")
    else
        local msg = SAVE_ERRORS[err or ""] or T(_("Lưu thất bại: %1"),
            tostring(err or "?"))
        UIManager:show(Notification:new{ text = msg })
        logger.warn("writenote: save failed: " .. tostring(err))
        -- KHÔNG đóng — giữ nét vẽ trong bộ nhớ để thử lại hoặc Hủy
    end
end

-- Hủy: có thay đổi chưa lưu → xác nhận trước (không mất nét oan)
function CanvasDialog:request_cancel()
    if Strokes.has_changes(self.canvas) or self.canvas.current ~= nil then
        UIManager:show(ConfirmBox:new{
            text = _("Thoát mà chưa lưu bản vẽ?"),
            ok_text = _("Thoát"),
            cancel_text = _("Ở lại"),
            ok_callback = function() self:on_close_request() end,
        })
    else
        self:on_close_request()
    end
end

function CanvasDialog:onClose() -- Back key (key_events.Close)
    self:request_cancel()
    return true
end

function CanvasDialog:on_close_request()
    if type(self.on_cancel) == "function" then
        local ok, err = pcall(self.on_cancel)
        if not ok then logger.err("writenote: on_cancel error: " .. tostring(err)) end
    end
    UIManager:close(self, "ui")
end

return CanvasDialog
