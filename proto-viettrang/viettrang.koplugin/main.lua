--[[--
viettrang.koplugin — "Chức năng bút": viết/vẽ trực tiếp lên trang sách.

Hợp đồng UX (đã chốt với chủ dự án — plan koreader-viettrang-p0-p1.md §0
+ AMENDMENT P2b 2026-11-16):
  - Mặc định ĐỌC mỗi khi mở sách; bật/tắt viết từ MENU ("Chức năng bút")
    hoặc NÚT BÚT NỔI (56px mép phải) = CÔNG TẮC TỔNG của cả tính năng.
  - Nút bút sáng = tính năng ĐANG BẬT; bấm nút bút khi đang bật → TẮT HẲN
    (kể cả đang tẩy). Bật viết → nút TỰ hiện; ẩn nút khi đang bật = tắt viết luôn.
  - Nút TẨY + THANH CỠ 5 ô = tính năng CON, chỉ hiện khi đang viết: nút tẩy
    chuyển bút↔tẩy; thanh cỡ đổi độ dày nét / bán kính tẩy (lưu global).
  - Cả bút lẫn ngón tay khi bật viết; mode tẩy chà lên nét = xoá trọn nét;
    ngòi tẩy vật lý luôn xoá khi đang bật. Tắt bút → trả nguyên đọc sách.
  - Lưu tự động từng nét: atomic tmp → verify → rename (pagestore).
    Xoá: save MỘT lần khi kết thúc contact (on_erase_end).

Cấu trúc (KHÔNG sửa core KOReader — chỉ dùng API có sẵn):
  mode.lua         state machine thuần (host test)
  pagestore.lua    dữ liệu nét theo trang + sidecar atomic (host test)
  inputadapter.lua chiếm input khi viết: stylus token + touch zones override (host test)
  viewlayer.lua    view module: vẽ nét + nút nổi (host test phần thuần)

Lifecycle: plugin tạo per-ReaderUI (readerui.lua:464) → init() gắn view module +
menu; onReaderReady nạp file; onPageUpdate đóng nét dở; onCloseWidget/onCloseDocument
gỡ stylus callback (toàn cục!) + lưu nốt; onSuspend lưu.

Không ghi log nội dung sách (plan §5) — chỉ log mã lỗi/đếm.
--]]

local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")

local Mode = require("mode")
local Pagestore = require("pagestore")
local Inputadapter = require("inputadapter")
local Viewlayer = require("viewlayer")
local Taper = require("taper")

local VietTrang = WidgetContainer:extend{
    name = "viettrang",
    is_doc_only = true, -- chỉ dùng trong Reader (cần ReaderView)
}

local PREF_BUTTON = "viettrang_button_visible" -- preference TOÀN CỤC (nút hiện/ẩn)
local PREF_WIDTH = "viettrang_stroke_width"    -- độ dày nét (1–10, mặc định 3)
local PREF_RADIUS = "viettrang_eraser_radius"  -- bán kính tẩy (4–40, mặc định 10)
local DOC_ID_SETTING = "viettrang_document_id" -- key riêng trong .sdr (per sách)

local function notify(msg)
    pcall(UIManager.show, UIManager, Notification:new{ text = msg })
end

-- id chống trùng cho sidecar (regex ^[%w%-_]+$ — hex + dash là an toàn)
local id_counter = 0
local function gen_id()
    id_counter = id_counter + 1
    local addr = tonumber(tostring({}):match("0x(%x+)") or "", 16) or 0
    return string.format("%x-%x-%x", os.time(), addr % 0xffffff, id_counter)
end

local function sidecar_dir()
    local ok, DataStorage = pcall(require, "datastorage")
    if not ok or not DataStorage then return nil end
    return DataStorage:getDataDir() .. "/pagestrokes"
end

local function pref_button_visible()
    local ok, v = pcall(function()
        if G_reader_settings then
            return G_reader_settings:readSetting(PREF_BUTTON)
        end
    end)
    if ok and type(v) == "boolean" then return v end
    return Mode.DEFAULT.button_visible
end

-- Đọc setting số toàn cục, clamp vào [lo,hi]; hỏng/thiếu → default.
local function pref_number(key, lo, hi, default)
    local ok, v = pcall(function()
        if G_reader_settings then
            return G_reader_settings:readSetting(key)
        end
    end)
    if ok then
        local n = tonumber(v)
        if n then
            if n < lo then n = lo elseif n > hi then n = hi end
            return math.floor(n + 0.5)
        end
    end
    return default
end

--------------------------------------------------------------------------------
-- Sidecar store (load 1 lần, save mỗi nét)
--------------------------------------------------------------------------------

-- Nạp file nét của sách (idempotent). Trả store.
--   "ok"      : file OK hoặc chưa có (sách mới)
--   "blocked" : file hỏng/version lạ → GIỮ BẢN CŨ, KHÔNG ghi đè (plan P1)
function VietTrang:_ensure_store(announce)
    if self._store_state then
        if announce then self:_announce_blocked() end
        return self.store
    end
    self._store_state = "blocked" -- mặc định tới khi xử lý xong
    local dir = sidecar_dir()
    if not dir then
        logger.warn("viettrang: no datastorage")
        return self.store
    end
    self._dir = dir
    pcall(function() require("lfs").mkdir(dir) end)

    local id, ierr = self:_document_id()
    if not id then
        logger.warn("viettrang: document_id failed: " .. tostring(ierr))
        return self.store
    end
    self._id = id

    local loaded, lerr = Pagestore.load(dir, id)
    if loaded then
        self.store.pages = loaded.pages -- GIỮ nguyên identity table của store
        self._store_state = "ok"
    elseif lerr == "not_found" then
        self._store_state = "ok" -- sách mới — chưa có nét
    else
        logger.warn("viettrang: load blocked: " .. tostring(lerr))
        -- blocked: KHÔNG save (Pagestore.save sẽ bị chặn trong _save)
    end
    if announce then self:_announce_blocked() end
    return self.store
end

function VietTrang:_announce_blocked()
    if self._store_state ~= "blocked" or self._blocked_notified then return end
    self._blocked_notified = true
    notify(_("File nét của sách này bị hỏng — nét mới sẽ KHÔNG được lưu."))
end

function VietTrang:_document_id()
    local ui = self.ui
    if not ui or not ui.doc_settings then return nil, "no_doc_settings" end
    local id = ui.doc_settings:readSetting(DOC_ID_SETTING)
    if type(id) == "string" and id ~= "" and id:match("^[%w%-_]+$") then
        return id
    end
    id = gen_id()
    ui.doc_settings:saveSetting(DOC_ID_SETTING, id)
    return id
end

-- Lưu tự động (atomic). Trả ok, err. Lỗi lần đầu → notify (sau đó chỉ log).
function VietTrang:_save(silent)
    if self._store_state ~= "ok" then return false, "blocked" end
    if not self._dir or not self._id then return false, "no_target" end
    local ok, err = Pagestore.save(self._dir, self._id, self.store)
    if not ok then
        logger.warn("viettrang: save failed: " .. tostring(err))
        if not silent and not self._save_notified then
            self._save_notified = true
            notify(_("Không lưu được nét: ") .. tostring(err))
        end
    end
    return ok, err
end

--------------------------------------------------------------------------------
-- Repaint
--------------------------------------------------------------------------------

function VietTrang:_widget()
    local view = self.ui and self.ui.view
    return (view and view.dialog) or self.dialog
end

function VietTrang:_repaint_full()
    local w = self:_widget()
    if w then pcall(UIManager.setDirty, UIManager, w, "partial") end
end

-- Vùng bẩn theo tọa độ TRANG → transform sang màn → setDirty partial.
function VietTrang:_on_dirty(page, rect)
    local view = self.ui and self.ui.view
    if not view or not view.pageToScreenTransform then return end
    local Geom = require("ui/geometry")
    local ok, srect = pcall(view.pageToScreenTransform, view, page, Geom:new(rect))
    if not ok or not srect then return end -- ngoài khung nhìn → không cần repaint
    local w = self:_widget()
    if w then pcall(UIManager.setDirty, UIManager, w, "partial", Geom:new(srect)) end
end

--------------------------------------------------------------------------------
-- State transitions (mọi đường đổi trạng thái đi qua đây)
--------------------------------------------------------------------------------

function VietTrang:_apply_state(new_state, reason)
    if not Mode.isValid(new_state) then return end
    local old = self.state
    self.state = new_state

    -- ghi nhớ hiện/ẩn nút (toàn cục); TRẠNG THÁI VIẾT + tool luôn fresh mỗi cuốn sách
    pcall(function()
        if G_reader_settings then
            G_reader_settings:saveSetting(PREF_BUTTON, new_state.button_visible)
        end
    end)

    -- đổi tool giữa chừng (bút↔tẩy) → đóng nét dở / contact xoá dở của contact cũ
    if old.writing and new_state.writing and old.tool ~= new_state.tool then
        if self.adapter then self.adapter:page_changed() end
    end

    self:_sync_adapter()
    self:_repaint_full()

    if reason == "also_stopped_writing" then
        notify(_("Đã ẩn nút — tắt luôn chế độ viết."))
    elseif new_state.writing ~= old.writing then
        if new_state.writing then
            notify(_("BẬT VIẾT: chạm để vẽ. Bấm nút bút để thoát."))
        else
            notify(_("Tắt viết — đọc sách bình thường."))
        end
    end
    -- đổi tool: KHÔNG toast — nút tẩy sáng + thanh đổi glyph (chấm↔vòng) là
    -- feedback thị giác; toast hướng dẫn xếp chồng khi bấm nhanh = lỗi
    -- "chữ hướng dẫn đầy màn hình lặp lại" (2026-11-16) — bỏ hẳn.
end

function VietTrang:toggle_writing()
    local new, err = Mode.toggleWriting(self.state)
    if not new then
        logger.warn("viettrang: toggle failed: " .. tostring(err))
        return
    end
    self:_apply_state(new, nil)
end

function VietTrang:set_button_visible(visible)
    local new, reason = Mode.setButtonVisible(self.state, visible)
    if not new then
        logger.warn("viettrang: set_button failed: " .. tostring(reason))
        return
    end
    self:_apply_state(new, reason)
end

-- Nút tẩy: chuyển bút↔tẩy (CHỈ khi đang viết — tính năng con của bút).
function VietTrang:toggle_eraser()
    if not self.state.writing then return end
    local target = self.state.tool == "eraser" and "pen" or "eraser"
    local new, err = Mode.setTool(self.state, target)
    if not new then
        logger.warn("viettrang: set_tool failed: " .. tostring(err))
        return
    end
    self:_apply_state(new, nil)
end

-- S2: bật/tắt "thu nhỏ2× + làm mượt nét ngón" (CHỈ khi đang viết).
-- KHÔNG lưu settings — mở pen lại = tự bật (hợp đồng chủ dự án 2026-11-26).
function VietTrang:set_shrink(on)
    local new, err = Mode.setShrink(self.state, on)
    if not new then
        logger.warn("viettrang: set_shrink failed: " .. tostring(err))
        return
    end
    self:_apply_state(new, nil)
end

-- S3 — hẹn giờ "hoãn cụm, render khi nghỉ" (duyệt 2026-11-26):
-- mỗi hoạt động (bump_idle) → reset bộ đếm; sau IDLE_FLUSH giây không hoạt động
-- và KHÔNG còn nét nào đang vẽ → flush_pending render cả cụm (mỗi nét riêng).
function VietTrang:_bump_idle()
    local fn = self._idle_fn
    if not fn then
        fn = function()
            self._idle_scheduled = false
            local a = self.adapter
            if not a then return end
            local ok, done = pcall(a.flush_pending, a)
            if not ok then
                logger.warn("viettrang: flush failed: " .. tostring(done))
                return
            end
            -- Chưa render được (còn nét "đang vẽ" — nghi rác do mất release):
            -- hẹn nhịp kế; flush_pending đóng cưỡng bức ở strike≥2 → không bao giờ kẹt.
            if not done and a:has_work() then
                self:_bump_idle()
            end
        end
        self._idle_fn = fn
    end
    if self._idle_scheduled then
        pcall(UIManager.unschedule, UIManager, fn)
    end
    pcall(UIManager.scheduleIn, UIManager, Inputadapter.IDLE_FLUSH, fn)
    self._idle_scheduled = true
end

--------------------------------------------------------------------------------
-- Cỡ nét / cỡ tẩy (P2b): setting global + thanh 5 ô preset + SpinWidget menu
--------------------------------------------------------------------------------

function VietTrang:set_width(v)
    local n = tonumber(v)
    if not n then return end
    if n < 1 then n = 1 elseif n > 10 then n = 10 end
    n = math.floor(n + 0.5)
    self._width = n
    pcall(function()
        if G_reader_settings then G_reader_settings:saveSetting(PREF_WIDTH, n) end
    end)
    -- KHÔNG toast: chip/thanh cỡ đã phản ánh thị giác (P2c — tránh xếp chồng
    -- notification khi bấm ô nhanh, lỗi "chữ hướng dẫn đầy màn hình" 2026-11-16)
    self:_repaint_full()
end

function VietTrang:set_eraser_radius(v)
    local n = tonumber(v)
    if not n then return end
    if n < 4 then n = 4 elseif n > 40 then n = 40 end
    n = math.floor(n + 0.5)
    self._radius = n
    pcall(function()
        if G_reader_settings then G_reader_settings:saveSetting(PREF_RADIUS, n) end
    end)
    -- KHÔNG toast (xem set_width) — chip vòng tròn là feedback thị giác
    self:_repaint_full()
end

-- Ô cỡ thứ i trên thanh → áp preset theo tool hiện tại (chỉ khi đang viết).
-- P2c: chọn cỡ xong → THU GỌN thanh còn 1 ô chip (bấm chip mở lại — toggle_bar).
function VietTrang:pick_size(i)
    if not self.state.writing then return end
    local v
    if self.state.tool == "eraser" then
        v = Viewlayer.ERASER_RADII[i]
    else
        v = Viewlayer.PEN_WIDTHS[i]
    end
    if not v then return end
    local new = Mode.pickSize(self.state)
    if new then self:_apply_state(new, nil) end
    if self.state.tool == "eraser" then
        self:set_eraser_radius(v)
    else
        self:set_width(v)
    end
end

-- P2c: bấm chip cỡ → đảo thu gọn/mở rộng thanh (im lặng — chỉ repaint).
function VietTrang:toggle_bar()
    local new = Mode.toggleBar(self.state)
    if new then self:_apply_state(new, nil) end
end

-- Tẩy: xoá trọn các nét cắt vòng tròn (page,x,y,r) — trả số nét đã xoá.
-- Repaint từng nét (bbox tọa độ TRANG, w/h≥1). Store blocked: vẫn xoá RAM,
-- save bị chặn ở on_erase_end (hợp đồng §6).
function VietTrang:erase_at(page, x, y, r)
    -- S3: render nốt cụm đang hoãn → tẩy được cả nét VỪA nhấc tay (không mất)
    if self.adapter then self.adapter:flush_pending() end
    local store = self:_ensure_store()
    local near = Pagestore.strokesNear(store, page, x, y, r)
    for _, s in ipairs(near) do
        if Pagestore.removeStroke(store, page, s) then
            local pts = s.points
            if type(pts) == "table" and #pts > 0 then
                local minx, miny = pts[1].x, pts[1].y
                local maxx, maxy = minx, miny
                for _, p in ipairs(pts) do
                    if p.x < minx then minx = p.x end
                    if p.x > maxx then maxx = p.x end
                    if p.y < miny then miny = p.y end
                    if p.y > maxy then maxy = p.y end
                end
                -- Q3: margin theo width LỚN NHẤT của nét (speed taper) —
                -- nét không `v` → stroke_wmax = width → GIỐNG CŨ.
                local m = math.ceil(Taper.stroke_wmax(s) / 2) + 2
                self:_on_dirty(page, {
                    x = minx - m, y = miny - m,
                    w = math.max(1, (maxx - minx) + m * 2),
                    h = math.max(1, (maxy - miny) + m * 2),
                })
            end
        end
    end
    return #near
end

-- Kết thúc contact xoá: save MỘT lần + notify (không lưu mỗi frame — đỡ flash).
function VietTrang:on_erase_end(count)
    if type(count) ~= "number" or count <= 0 then return end
    self:_save()
    notify(string.format(_("Đã xoá %d nét."), count))
end

-- Đồng bộ adapter: cần zone khi ĐANG VIẾT hoặc NÚT ĐANG HIỆN.
function VietTrang:_sync_adapter()
    local want = self.state.writing or self.state.button_visible
    if want then
        if not self.adapter.zones_registered then
            self:_ensure_store(true) -- nạp + báo lỗi file hỏng sớm
            self.adapter:enable()
        end
    elseif self.adapter.zones_registered then
        self.adapter:disable()
    end
end

--------------------------------------------------------------------------------
-- Trang hiện tại (cho undo/clear)
--------------------------------------------------------------------------------

function VietTrang:_current_page()
    local view = self.ui and self.ui.view
    local pages = Viewlayer.current_pages(view)
    return pages[1]
end

function VietTrang:undo_last()
    -- S3: render nốt cụm → hoàn tác đúng nét cuối user vừa vẽ (không bỏ sót)
    if self.adapter then self.adapter:flush_pending() end
    local store = self:_ensure_store()
    local page = self:_current_page()
    if not page then
        notify(_("Không xác định được trang hiện tại."))
        return
    end
    local removed = Pagestore.undoLast(store, page)
    if not removed then
        notify(_("Trang này không có nét để hoàn tác."))
        return
    end
    self:_save()
    self:_repaint_full()
    notify(_("Đã hoàn tác nét cuối."))
end

function VietTrang:clear_page()
    -- S3: render nốt cụm → xoá trang sạch cả nét vừa nhấc (không sót)
    if self.adapter then self.adapter:flush_pending() end
    local store = self:_ensure_store()
    local page = self:_current_page()
    if not page then
        notify(_("Không xác định được trang hiện tại."))
        return
    end
    local n = Pagestore.clearPage(store, page)
    if n == 0 then
        notify(_("Trang này không có nét."))
        return
    end
    self:_save()
    self:_repaint_full()
    notify(string.format(_("Đã xoá %d nét trên trang này."), n))
end

--------------------------------------------------------------------------------
-- Menu: nhánh "Chức năng bút" (luôn có — kể cả khi nút bị ẩn)
--------------------------------------------------------------------------------

-- 07/12: dựng bảng con menu bút — MỖI lần gọi trả bảng MỚI (2 entry
-- viettrang + viettrang_quick dùng 2 bảng riêng; MenuSorter ghi đè .id
-- khi sort nên dùng chung 1 bảng sẽ xung đột).
local function build_pen_menu(self)
    return {
            {
                text = _("Bật/tắt viết trên trang"),
                checked_func = function() return self.state.writing end,
                callback = function() self:toggle_writing() end,
            },
            {
                text = _("Hiện nút bút nổi"),
                checked_func = function() return self.state.button_visible end,
                callback = function()
                    self:set_button_visible(not self.state.button_visible)
                end,
            },
            {
                -- S2: mặc định BẬT khi mở pen; tắt ở đây → giữ tới lần mở pen
                -- kế tiếp (lại bật lại). Không lưu settings.
                text = _("Thu nhỏ10% + mượt + thư pháp (ngón)"),
                checked_func = function() return Mode.shrinkEnabled(self.state) end,
                enabled_func = function() return self.state.writing end,
                callback = function()
                    self:set_shrink(not Mode.shrinkEnabled(self.state))
                end,
            },
            {
                text_func = function()
                    return string.format(_("Độ dày nét vẽ (%d)"), self._width)
                end,
                enabled_func = function() return self.state.writing end,
                callback = function()
                    local SpinWidget = require("ui/widget/spinwidget")
                    UIManager:show(SpinWidget:new{
                        title_text = _("Độ dày nét vẽ"),
                        info_text = _("1–10 (đơn vị trang) — áp cho nét MỚI, nét cũ giữ nguyên."),
                        value = self._width,
                        value_min = 1, value_max = 10, value_step = 1,
                        ok_text = _("Áp dụng"), cancel_text = _("Huỷ"),
                        callback = function(spin) self:set_width(spin.value) end,
                    })
                end,
            },
            {
                text_func = function()
                    return string.format(_("Cỡ nét xoá (%d)"), self._radius)
                end,
                enabled_func = function() return self.state.writing end,
                callback = function()
                    local SpinWidget = require("ui/widget/spinwidget")
                    UIManager:show(SpinWidget:new{
                        title_text = _("Cỡ nét xoá"),
                        info_text = _("Bán kính tẩy 4–40 (đơn vị trang) — chà lên nét để xoá."),
                        value = self._radius,
                        value_min = 4, value_max = 40, value_step = 1,
                        ok_text = _("Áp dụng"), cancel_text = _("Huỷ"),
                        callback = function(spin) self:set_eraser_radius(spin.value) end,
                    })
                end,
            },
            {
                text = _("Hoàn tác nét cuối"),
                callback = function() self:undo_last() end,
            },
            {
                text = _("Xoá nét trang này"),
                callback = function() self:clear_page() end,
            },
    }
end

function VietTrang:addToMainMenu(menu_items)
    menu_items.viettrang = {
        text = _("Chức năng bút"),
        sorting_hint = "more_tools",
        sub_item_table = build_pen_menu(self),
    }
    -- 07/12: lối vào thứ 2 trong tab ▶ (Chức năng), sau TTS — vị trí cũ giữ nguyên.
    menu_items.viettrang_quick = {
        text = _("Chức năng bút"),
        sorting_hint = "vlcplayer",
        sub_item_table = build_pen_menu(self),
    }
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

function VietTrang:init()
    local Device = require("device")

    self.state = Mode.fromSettings({ button_visible = pref_button_visible() })
    self.store = Pagestore.new()
    self._store_state = nil
    self._width = pref_number(PREF_WIDTH, 1, 10, 3)
    self._radius = pref_number(PREF_RADIUS, 4, 40, 10)

    local view = self.ui and self.ui.view

    self.adapter = Inputadapter.new{
        ui = self.ui,
        input = Device.input,
        view = view,
        get_state = function() return self.state end,
        store = function() return self:_ensure_store() end,
        on_commit = function(page) self:_save() end,
        bump_idle = function() self:_bump_idle() end,
        on_dirty = function(page, rect) self:_on_dirty(page, rect) end,
        hit_ui = function(x, y)
            return Viewlayer.hit_ui(x, y, nil, nil, self.state.writing, self.state.bar_expanded)
        end,
        toggle_writing = function() self:toggle_writing() end,
        toggle_eraser = function() self:toggle_eraser() end,
        toggle_bar = function() self:toggle_bar() end,
        pick_size = function(i) self:pick_size(i) end,
        get_width = function() return self._width end,
        get_eraser_radius = function() return self._radius end,
        erase_at = function(page, x, y, r) return self:erase_at(page, x, y, r) end,
        on_erase_end = function(count) self:on_erase_end(count) end,
        notify = function(msg) notify(msg) end,
        log_err = function(msg) logger.warn("viettrang: " .. tostring(msg)) end,
    }

    self.layer = Viewlayer.new{
        get_state = function() return self.state end,
        get_store = function() return self:_ensure_store() end,
        active_strokes = function() return self.adapter:active_strokes() end,
        get_width = function() return self._width end,
        get_eraser_radius = function() return self._radius end,
        log_err = function(msg) logger.warn("viettrang: " .. tostring(msg)) end,
    }

    -- view module: vẽ nét (kể cả khi tắt viết) + nút nổi — vẽ SAU cùng
    if view and view.registerViewModule then
        view:registerViewModule("viettrang", self.layer)
    end
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
    -- KHÔNG enable ở đây: chờ onReaderReady (lúc đó mọi zone đã đăng ký xong
    -- → overrides scan được đầy đủ).
end

function VietTrang:onReaderReady(doc_settings)
    self:_ensure_store(true) -- nạp file nét + báo sớm nếu hỏng
    self:_sync_adapter()     -- theo preference nút (đã lưu từ lần trước)
end

function VietTrang:onPageUpdate(page)
    -- đổi trang → đóng nét dở (không giữ nét dở qua trang)
    if self.adapter then self.adapter:page_changed() end
end

function VietTrang:_shutdown()
    if self._shutdown_done then return end
    self._shutdown_done = true
    if self.adapter then
        self.adapter:disable() -- GỠ stylus callback (toàn cục!) + zones
    end
    if self._store_state == "ok" then
        self:_save(true) -- lưu nốt, im lặng (đang đóng sách)
    end
end

function VietTrang:onCloseWidget()
    self:_shutdown()
end

function VietTrang:onCloseDocument()
    self:_shutdown()
end

function VietTrang:onSuspend()
    if self._store_state == "ok" then
        self:_save(true)
    end
end

return VietTrang
