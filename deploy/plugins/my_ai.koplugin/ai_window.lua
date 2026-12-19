--[[--
ai_window.lua — Cửa sổ kết quả AI (V1): TitleBar + text cuộn + dòng trạng thái
+ thanh nút **▶ Đọc ↔ ■ Dừng · ✎ Ghi chú · Sao chép · Thêm… · Đóng**.

CHỈ chứa UI. Mọi logic nghiệp vụ (ghi chú / sao chép / TTS) nằm ở
ai_actions.lua + main.lua truyền callback vào — nhờ đó verify host dofile được
ai_actions và GỌI THẬT (F11); file này chỉ kiểm bằng đọc source.

KHÔNG kéo thả (quyết định chủ dự án) → không MovableContainer, cố định giữa
màn hình. Nhờ đó cũng tránh được F8 (MovableContainer cấm đổi kích thước).

Scroll / tap-to-scroll do ScrollTextWidget tự xử lý trong vùng text
(scrolltextwidget.lua:96-123) — cửa sổ này chỉ lo tap-ngoài-để-đóng + phím Back.

@module my_ai.ai_window
--]]
local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")
local Screen = Device.screen

local AIWindow = InputContainer:extend{
    title = nil,          -- tiêu đề (vd "AI: Học tiếng Anh/Trung")
    text = nil,           -- nội dung kết quả (đã cuộn được)
    status_func = nil,    -- function() → chuỗi dòng trạng thái (Q3)
    is_reading = nil,     -- function() → boolean: đang đọc TTS?
    on_toggle_read = nil, -- bấm ▶ Đọc / ■ Dừng (main tự quyết định)
    on_followup = nil,    -- Phase D: Hỏi tiếp (multi-turn với kết quả hiện tại)
    on_note = nil,        -- ✎ Ghi chú
    on_copy = nil,        -- Sao chép
    on_more = nil,        -- Thêm…
    phrases = nil,        -- FIX-03: cụm ngoại ngữ (parsePhrases) — gạch chân + chạm đọc
    on_phrase_tap = nil,  -- FIX-03: callback(phrase) khi chạm trúng cụm
    width = nil,
    height = nil,
}

function AIWindow:init()
    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()

    self.align = "center"
    self.region = Geom:new{ w = screen_w, h = screen_h }
    self.width = self.width or math.floor(screen_w * 0.88)
    self.height = self.height or math.floor(screen_h * 0.80)

    local text_padding = Size.padding.default
    local button_padding = Size.padding.default

    -- Phím Back → đóng. Đặt FIELD (không gán table mới) vì InputContainer:_init()
    -- thêm binding Home vào CHÍNH table này (gán table mới = mất phím Home trên
    -- máy có phím cứng như Boox). Pattern này an toàn với mọi thứ tự init.
    if Device:hasKeys() then
        if not self.key_events then
            self.key_events = {}
        end
        self.key_events.Close = { { Device.input.group.Back } }
    end
    if Device:isTouchDevice() then
        local full = Geom:new{ w = screen_w, h = screen_h }
        if not self.ges_events then
            self.ges_events = {}
        end
        self.ges_events.TapClose = {
            GestureRange:new{ ges = "tap", range = full },
        }
    end

    local reading = false
    if type(self.is_reading) == "function" then
        reading = self.is_reading() and true or false
    end

    self.titlebar = TitleBar:new{
        width = self.width,
        align = "left",
        with_bottom_line = true,
        title = self.title,
        close_callback = function() self:onClose() end,
        show_parent = self,
    }

    -- Nút dùng glyph ▶ ■ ✎ — KHÔNG emoji (font e-ink không có emoji)
    local buttons = {
        {
            {
                text = reading and _("■ Dừng") or _("▶ Đọc"),
                id = "read",
                callback = function()
                    if type(self.on_toggle_read) == "function" then
                        self.on_toggle_read()
                    end
                end,
            },
            {
                text = _("Hỏi tiếp"),
                id = "followup",
                callback = function()
                    if type(self.on_followup) == "function" then
                        self.on_followup()
                    end
                end,
            },
            {
                text = _("✎ Ghi chú"),
                id = "note",
                callback = function()
                    if type(self.on_note) == "function" then
                        self.on_note()
                    end
                end,
            },
        },
        {
            {
                text = _("Sao chép"),
                id = "copy",
                callback = function()
                    if type(self.on_copy) == "function" then
                        self.on_copy()
                    end
                end,
            },
            {
                text = _("Thêm…"),
                id = "more",
                callback = function()
                    if type(self.on_more) == "function" then
                        self.on_more()
                    end
                end,
            },
            {
                text = _("Đóng"),
                id = "close",
                callback = function() self:onClose() end,
            },
        },
    }
    self.button_table = ButtonTable:new{
        width = self.width - 2 * button_padding,
        buttons = buttons,
        zero_sep = true,
        show_parent = self,
    }

    -- Dòng trạng thái nhỏ (Q3): "Đang đọc…" / "Sẵn sàng"
    local status_text = ""
    if type(self.status_func) == "function" then
        status_text = self.status_func() or ""
    end
    self.status_widget = TextWidget:new{
        text = status_text,
        face = Font:getFace("smallinfofont", 22),
    }
    self.status_frame = FrameContainer:new{
        padding = 0,
        margin = 0,
        bordersize = 0,
        self.status_widget,
    }

    local titlebar_h = self.titlebar:getHeight()
    local buttons_h = self.button_table:getSize().h
    local status_h = self.status_frame:getSize().h
    local text_h = self.height - titlebar_h - buttons_h - status_h
        - 4 * text_padding

    self.scroll_widget = ScrollTextWidget:new{
        text = self.text or "",
        face = Font:getFace("x_smallinfofont", 20),
        width = self.width - 4 * text_padding,
        height = text_h,
        dialog = self,
        alignment = "left",
        justified = false,
    }
    self.textw = FrameContainer:new{
        padding = text_padding,
        margin = 0,
        bordersize = 0,
        self.scroll_widget,
    }
    -- FIX-03: có cụm ngoại ngữ → bọc instance scroll widget (tap + underline).
    -- ScrollTextWidget mới mỗi init/reinit → bọc lại tại đây, fail-soft.
    pcall(function() self:_wrapPhraseTap() end)

    self.frame = FrameContainer:new{
        radius = 6,
        padding = 0,
        margin = 0,
        background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            self.titlebar,
            self.textw,
            CenterContainer:new{
                dimen = Geom:new{ w = self.width, h = status_h },
                self.status_frame,
            },
            CenterContainer:new{
                dimen = Geom:new{ w = self.width, h = buttons_h },
                self.button_table,
            },
        },
    }

    -- KHÔNG MovableContainer (không kéo thả) → căn giữa bằng CenterContainer
    self[1] = WidgetContainer:new{
        align = self.align,
        dimen = self.region,
        CenterContainer:new{
            dimen = self.region,
            self.frame,
        },
    }
end

-- FIX-03 (19/12): gạch chân cụm ngoại ngữ + chạm-đọc cụm. Bọc INSTANCE
-- ScrollTextWidget (không subclass, không đụng cây layout):
--  · onTapScrollText: tra codepoint tại điểm chạm (getCharPosAtXY — chỉ số
--    codepoint, textboxwidget:294/2418) → trúng cụm thì gọi on_phrase_tap,
--    trượt thì trả về hành vi cuộn cũ nguyên vẹn.
--  · paintTo: vẽ ScrollText như cũ rồi đè underline 1px liền theo
--    _getXYForCharPos từng ký tự (neo đúng dòng đang hiển thị sau cuộn).
-- Mọi lỗi → pcall nuốt, cửa sổ vẫn chạy như trước (fallback text thuần).
function AIWindow:_wrapPhraseTap()
    local sw = self.scroll_widget
    if not (sw and self.phrases and #self.phrases > 0) then return end
    local phrases, win = self.phrases, self
    local orig_tap = sw.onTapScrollText
    if type(orig_tap) == "function" and not sw._phrase_tap_wrapped then
        sw._phrase_tap_wrapped = true
        sw.onTapScrollText = function(self2, arg, ges)
            local hit = nil
            pcall(function()
                local tw = self2.text_widget
                if tw and tw.dimen and ges and ges.pos then
                    local cp = self2:getCharPosAtXY(
                        ges.pos.x - tw.dimen.x, ges.pos.y - tw.dimen.y)
                    if type(cp) == "number" then
                        for i = 1, #phrases do
                            local ph = phrases[i]
                            if cp >= ph.start_cp and cp <= ph.end_cp then
                                hit = ph
                                break
                            end
                        end
                    end
                end
            end)
            if hit then
                if type(win.on_phrase_tap) == "function" then
                    pcall(win.on_phrase_tap, hit)
                end
                return true
            end
            return orig_tap(self2, arg, ges)
        end
    end
    local orig_paint = sw.paintTo
    if type(orig_paint) == "function" and not sw._phrase_paint_wrapped then
        sw._phrase_paint_wrapped = true
        sw.paintTo = function(self2, bb, x, y)
            local r = orig_paint(self2, bb, x, y)
            pcall(function() win:_drawPhraseUnderlines(bb) end)
            return r
        end
    end
end

function AIWindow:_drawPhraseUnderlines(bb)
    local sw = self.scroll_widget
    local tw = sw and sw.text_widget
    if not (bb and tw and tw.dimen and tw._getXYForCharPos) then return end
    local lh = tw.line_height_px
    if type(lh) ~= "number" or lh <= 0 then return end
    local base = tw.line_glyph_baseline
    if type(base) ~= "number" then base = math.floor(lh * 0.8) end
    local uy_off = base + 1 -- underline liền 1px, ngay dưới baseline
    local ox, oy = tw.dimen.x, tw.dimen.y
    local black = Blitbuffer.COLOR_BLACK or 0x00
    local vln = tw.virtual_line_num or 1
    for pi = 1, #self.phrases do
        local ph = self.phrases[pi]
        local seg_line, seg_x1, seg_x2, seg_y = nil, nil, nil, nil
        local function flush()
            if seg_line and seg_x2 and seg_x2 >= seg_x1 then
                pcall(bb.paintRect, bb, ox + seg_x1, oy + seg_y + uy_off,
                    math.max(1, seg_x2 - seg_x1), 1, black)
            end
            seg_line, seg_x1, seg_x2, seg_y = nil, nil, nil, nil
        end
        for cp = ph.start_cp, ph.end_cp do
            local xa, ya, lna = tw:_getXYForCharPos(cp)
            local xb, _, lnb = tw:_getXYForCharPos(cp + 1)
            if type(xa) == "number" and type(ya) == "number"
                    and lna and lna >= 1 and ya >= 0 then
                local x_end = xb
                if lnb ~= lna then
                    -- ký tự cuối dòng: mép phải = x_end/width của dòng đó
                    local line = tw.vertical_string_list
                        and tw.vertical_string_list[vln + lna - 1]
                    x_end = (line and (line.x_end or line.width)) or xa
                end
                if seg_line ~= lna then
                    flush()
                    seg_line, seg_x1, seg_y = lna, xa, ya
                end
                seg_x2 = x_end
            end
        end
        flush()
    end
end

--- Dựng lại layout (dùng khi trạng thái TTS đổi → nút đổi nhãn + dòng trạng
-- thái đổi theo). Giữ vị trí cuộn như TextViewer:reinit.
function AIWindow:reinit()
    -- FIX-03tune (19/12): ScrollTextWidget KHÔNG có getCurrentRatio (chỉ
    -- ScrollHtmlWidget có) → cách cũ không khôi phục được vị trí, mỗi lần
    -- refresh (đọc xong/chạm cụm xong) là nhảy về ĐẦU trang. Lưu dòng đầu
    -- đang hiển thị (virtual_line_num) và cuộn lại ĐÚNG dòng đó sau dựng lại.
    local top_line, ratio
    local sw = self.scroll_widget
    if sw and sw.text_widget then
        pcall(function() top_line = sw.text_widget.virtual_line_num end)
    end
    if sw and sw.getCurrentRatio then
        local ok, r = pcall(function()
            return sw:getCurrentRatio()
        end)
        if ok and r then
            ratio = r
        end
    end
    self:init()
    UIManager:setDirty("all", "partial", self.frame.dimen)
    if top_line and self.scroll_widget and self.scroll_widget.text_widget then
        -- scrollLines tự clamp trong [1, #list-lpp+1] và _updateLayout.
        pcall(function()
            local tw = self.scroll_widget.text_widget
            tw:scrollLines(top_line - (tw.virtual_line_num or 1))
            self.scroll_widget:updateScrollBar(true)
        end)
    elseif ratio and self.scroll_widget then
        pcall(function() self.scroll_widget:scrollToRatio(ratio) end)
    end
end

--- Gọi khi trạng thái đọc đổi (nút ▶ Đọc ↔ ■ Dừng + dòng trạng thái).
function AIWindow:refresh()
    self:reinit()
end

function AIWindow:getContentSize()
    return self.frame and self.frame.dimen or self.region
end

function AIWindow:onShow()
    UIManager:setDirty(self, function()
        return "partial", self.frame.dimen
    end)
    return true
end

function AIWindow:onCloseWidget()
    UIManager:setDirty(nil, function()
        return "flashui", self.frame.dimen
    end)
end

--- Tap NGOÀI khung → đóng (tap trong text do ScrollTextWidget tự cuộn).
function AIWindow:onTapClose(arg, ges_ev)
    if self.frame and ges_ev.pos:notIntersectWith(self.frame.dimen) then
        self:onClose()
    end
    return true
end

--- Đóng cửa sổ — KHÔNG đụng selection/highlight của người dùng.
function AIWindow:onClose()
    UIManager:close(self)
    if type(self.close_callback) == "function" then
        self.close_callback()
    end
    return true
end

return AIWindow
