--[[--
    QSL — Màn xem "Quản lý sách" (bước hiển thị, chưa cài máy).

    Cột trái 400px chia 3 KHỐI BẰNG NHAU (1/3 chiều cao nội dung):
      LỌC 6 dòng (chữ dàn đều + canh giữa) · ô lớn (đồng hồ + thời tiết,
      vẽ qua nền tảng) · ô nhỏ (ô mô-đun thay được, mặc định Lịch; nút icon
      góc phải-trên đổi mô-đun). Vùng sách bên phải
      874px = FileChooser mosaic 3 cột × 3 hàng = 9 bìa (QSL9).
    Đường dọc chấm x465. Chạm vùng sách được forward xuống FileManager;
    đóng panel trả lưới sách full-screen.

    Quy tắc sắt:
      · Màn xem KHÔNG gọi thẳng hàm mô-đun: mọi tương tác qua
        QSL.open_slot / QSL.build_slot / QSL.call (nền tảng 2-10).
      · Không sửa MosaicMenu/FileManager layout — chỉ đặt dimen + updateItems
        qua API Menu, có lưu/trả layout cũ.
      · Mọi require pcall; lỗi chỉ hiện hộp thoại, KHÔNG giết app/menu.

    Đường vào duy nhất: mục "Quản lý sách" trong menu FileManager (ĐẦU tab
    Chức năng qua file menu_order; sorting_hint="tools" chỉ là fallback khi
    nhánh LITE cắt plugin VLC → không có tab vlcplayer).
--]]--

local _ok_logger, _logger = pcall(require, "logger")
local logger = nil
if _ok_logger then logger = _logger end
local function log_info(...)
    if logger and logger.info then logger.info(...) end
end
local function log_warn(...)
    if logger and logger.warn then logger.warn(...) end
end

local QSLView = {}

QSLView.MENU_ID = "qsl_quanly"
-- QSL10 (05/12): đổi tên mục menu "Quản lý sách" → "Thư viện" (user chốt C2).
QSLView.MENU_TEXT = "Thư viện"
-- QSL15 (05/12): LỌC THẬT 6 preset (trước đây FILTER_ROWS chỉ là chữ tĩnh).
-- Nguồn sự thật (khảo sát 05/12, KHÔNG đoán — file:dòng):
--   · Trạng thái đọc = sidecar `summary.status` qua `BookList.getBookStatus()`
--     (koreader/frontend/ui/widget/booklist.lua:476-479; cache book_info_cache
--      :16 + :442-456 — lần đầu parse sidecar, các lần sau O(1)).
--     Giá trị: "new" (chưa từng mở) · "reading" · "complete" · "abandoned".
--   · Yêu thích / Bộ sưu tập = `ReadCollection` (frontend/readcollection.lua:37,433
--     nạp `DataStorage:getSettingsDir()/collection.lua:10`; isFileInCollection
--     :108 · getCollectionsWithFile :125) — CHỈ ĐỌC, không ghi file này.
--   · Preset đang chọn của app ghi file RIÊNG ngoài bundle (PLAN §9.8):
--     `<settings|data>/qsl_filter.lua`. Bundle không chứa/không đè file này.
-- Duyệt ~130 sách: preset "Chưa đọc" chỉ stat sidecar (BookList.hasBookBeenOpened,
-- booklist.lua:458-466) nên rẻ; "Đang đọc"/"Đã xong" parse sidecar lần đầu
-- (DocSettings:open, frontend/docsettings.lua:221-296) rồi cache — một lần/phiên.
QSLView.PRESETS = {
    { key = "all",        label = "Tất cả" },
    { key = "reading",    label = "Đang đọc" },
    { key = "new",        label = "Chưa đọc" },
    { key = "complete",   label = "Đã xong" },
    { key = "favorite",   label = "Yêu thích" },
    { key = "collection", label = "Bộ sưu tập" },
}
QSLView.FILTER_ROWS = {}
for _pi = 1, #QSLView.PRESETS do
    QSLView.FILTER_ROWS[_pi] = QSLView.PRESETS[_pi].label
end
QSLView.FILTER_FILE = "qsl_filter.lua"
QSLView.active_filter = 1
QSLView._filter_loaded = false
-- QSL10 (05/12): 3 chế độ dàn trang (user chốt C1) — nút góc phải xoay vòng:
--   qsl  = cột trái 3 khối + lưới 874px (mặc định)
--   grid = lưới full-screen 3x3 (mosaic)
--   list = danh sách 1 cột (list_image_meta) — KOReader trang hoá, lật bằng footer
QSLView.VIEW_MODES = { "qsl", "grid", "list" }
QSLView.VIEW_LABELS = { qsl = "QSL", grid = "Lưới", list = "Lướt" }
QSLView.view_mode = "qsl"

--------------------------------------------------------------------------------
-- Bố cục thuần số (Tab8C 1404x1872: lề 40, trái x40-490, chấm x515, phải x540+).
-- Hàm thuần — host-test gọi trực tiếp không cần stub widget.
--------------------------------------------------------------------------------
QSLView.HEADER_EDGE = 6
QSLView.HEADER_HIT_PAD = 8
-- QSL19 (06/12, Samsung: icon sát mép trên → tap nhầm menu stock): hạ cả
-- dải icon xuống thêm (vẽ + hit-test chung L.icon_y nên không lệch).
-- QSL19b (06/12, user: icon đè bìa sách): nhấc lên 20px (DROP 50→30).
QSLView.HEADER_DROP = 30

-- QSL13: layout header rieng de build() co the goi lai SAU khi biet header_h that.
-- Icon ha xuong day dai header de tranh vung mo menu FM o 1/8 man hinh tren.
function QSLView.layout_header(L, header_h)
    if not L then return L end
    if type(header_h) == "number" and header_h > 20 then
        L.header_h = header_h
        L._header_drop_applied = nil
    end
    -- QSL19: nới cả dải header theo DROP để icon không tràn xuống nội dung
    -- (mọi chỗ dùng header_h — nền/chấm/hit — ăn theo cùng 1 số).
    -- Mỗi chiều cao GỐC chỉ cộng 1 lần (build() gọi hàm này 2 lần).
    if not L._header_drop_applied then
        L.header_h = (L.header_h or 0) + (QSLView.HEADER_DROP or 0)
        L._header_drop_applied = true
    end
    L.header_pad = 10
    -- QSL19: icon 72px (Samsung: 64 quá nhỏ, khó bấm; Tab8C đã test 64 OK,
    -- 72 vẫn vừa dải header + DROP).
    L.icon_size = math.max(40, math.min(72, math.floor((L.header_h or 0) * 0.34)))
    L.icon_gap = 26
    L.mode_x = L.right_x + L.right_w - L.header_pad - L.icon_size
    L.search_x = L.mode_x - L.icon_gap - L.icon_size
    L.home_x = L.search_x - L.icon_gap - L.icon_size
    L.menu_x = L.home_x - L.icon_gap - L.icon_size
    L.icon_y = math.max(0, (L.header_h or 0) - L.icon_size
        - QSLView.HEADER_EDGE + (QSLView.HEADER_DROP or 0))
    return L
end

function QSLView.layout(W, H)
    local L = {}
    L.W, L.H = W, H
    L.margin = 40
    L.left_x = 40
    L.top = 40
    L.filter_rows = 6
    L.sep_h = 8
    L.pad = 12
    -- Chấm phân vùng 4x4, xám 0x77, cách 10px (bản cũ 2x2/0xAA quá mờ trên Tab8C).
    L.dot = 4
    L.dot_gap = 10
    L.landscape = W > H
    -- QSL9: chia cột trái làm 3 khối BẰNG NHAU (1/3 chiều cao nội dung).
    -- Nội dung = H − 2×margin − 2×ngăn chấm (8px + 2×12px đệm).
    local content_h = H - 2 * L.margin
    local sep_band = L.sep_h + 2 * L.pad
    L.section_h = math.floor((content_h - 2 * sep_band) / 3)
    -- Ô lọc: 6 dòng dàn đều suốt khối (không dồn lên đầu).
    -- QSL9d (04/12): chữ canh TRÁI theo yêu cầu — lề = filter_pad_x (12px,
    -- thẳng hàng mép trái dòng chi tiết thời tiết x+12). Biểu tượng từng dòng
    -- CHƯA áp (pending, ghi ở handover) nên chưa chừa cột icon.
    L.filter_pad_x = 12
    L.filter_head_h = 0
    L.filter_pitch = math.floor(L.section_h / L.filter_rows)
    L.filter_h = L.section_h
    L.filter_y = L.top
    L.sep1_y = L.filter_y + L.filter_h + L.pad
    L.large_y = L.sep1_y + L.sep_h + L.pad
    L.large_h = L.section_h
    L.sep2_y = L.large_y + L.large_h + L.pad
    L.small_y = L.sep2_y + L.sep_h + L.pad
    L.small_h = L.section_h
    -- QSL9: ô nhỏ hiện lại cả 2 chiều (khối 1/3 đủ chỗ).
    L.small_shown = true
    if L.landscape then
        L.left_w = 540
    else
        -- Dọc: cột trái 400 (trước 450) → vùng sách phải 874px = 3 cột × 3 hàng = 9 bìa.
        L.left_w = 400
    end
    L.div_x = L.left_x + L.left_w + 25
    L.right_x = L.div_x + 25
    L.right_w = W - L.right_x - L.margin
    L.bottom = H - L.margin
    -- QSL10 (05/12): HEADER dải trên phải (đè TitleBar FM) gồm:
    --   [⌂ HOME] — [ô tìm kiếm nhanh] — [nút chuyển dàn]
    -- Chiều cao mặc định ~9% H (Tab8C dọc 1872→168, ngang 1404→126); build()
    -- ghi đè bằng title_bar:getHeight() thật khi đọc được.
    L.header_h = math.floor(H * 0.09)
    QSLView.layout_header(L, L.header_h)
    return L
end

function QSLView.getQSL()
    return _G.QSLPanels
end

-- QSL17 (06/12): di trú 1 lần — máy đang gán Lịch vào ô lớn (large=lich,
-- do QSL16) mà chưa có small → trả large="dongho", small="lich" đúng chốt
-- user (ô 2 = thời tiết, ô 3 = Lịch). Cài mới không có store → mặc định
-- nền tảng đã đúng, không làm gì.
function QSLView.migrate_assignments()
    if QSLView._migrated_17 then return end
    QSLView._migrated_17 = true
    local QSL = QSLView.getQSL()
    if not (QSL and type(QSL.assign_store) == "function") then return end
    pcall(function()
        local st = QSL.assign_store()
        if not st then return end
        local okh, has_small = pcall(st.readSetting, st, "small", false)
        local okl, large_v = pcall(st.readSetting, st, "large", nil)
        if okh and has_small == false then
            pcall(QSL.set_assignment, "small", "lich")
        end
        if okl and large_v == "lich" then
            pcall(QSL.set_assignment, "large", "dongho")
        end
    end)
end

-- Tìm state ô nhỏ (để chuyển chạm + vẽ lại), mirror find_large_panel.
function QSLView.find_small_panel()
    local QSL = QSLView.getQSL()
    if not QSL or type(QSL._panels) ~= "table" then return nil end
    for _, st in pairs(QSL._panels) do
        if type(st) == "table" and st.slot == "small" and st.module
                and not st.disabled then
            return st
        end
    end
    return nil
end

-- QSL17: nút icon góc phải-trên ô 3 (không chữ). Trả {x,y,s} thuần số.
function QSLView.small_corner(L)
    if not (L and L.left_x and L.left_w and L.small_y) then return nil end
    local s = 44
    return { x = L.left_x + L.left_w - 8 - s, y = L.small_y + 8, s = s }
end

-- Hit-test nút góc (vùng 48px cho dễ bấm trên e-ink).
function QSLView.small_corner_hit(L, x, y)
    local c = QSLView.small_corner(L)
    if not (c and x and y) then return false end
    return x >= c.x - 4 and x <= c.x + c.s + 4
        and y >= c.y - 4 and y <= c.y + c.s + 4
end

--------------------------------------------------------------------------------
-- QSL18 (06/12): NÚT XOAY 4 CHIỀU — nút nổi ~46px góc dưới-phải trang chủ.
-- Tính theo chiều HIỆN TẠI (L.W/L.H của layout đã reflow) nên luôn đúng góc
-- ở cả 4 chiều; icon vẽ bằng rect/chấm theo toạ độ màn hình nên luôn ĐỨNG.
-- Bấm → chiều kế tiếp 0→1→2→3→0, đi đúng đường stock:
--   UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
-- (koreader/frontend/ui/elements/screen_rotation_menu_table.lua:18).
--------------------------------------------------------------------------------
QSLView.ROT_BUTTON_S = 46
-- QSL18b (06/12, user: nút đè lên ">" chuyển trang): nhấc nút lên khỏi đáy.
-- QSL18c (06/12, user: nút đè góc bìa sách → dời phải + hạ xuống,
-- né cả bìa lẫn ">"): sát mép phải 8px, đáy nhấc 60px (vùng footer-phải
-- giữa bìa và ">").
QSLView.ROT_EDGE = 8
QSLView.ROT_LIFT = 60
QSLView._rot_before_read = nil
-- QSL18b: chiều trang chủ lúc chạm mở sách (chụp TRƯỚC khi reader áp chiều
-- sách — onShowingReader đã muộn vì doc rotation áp lúc init).
QSLView._rot_at_open = nil

-- Hình chữ nhật nút xoay (thuần số — host-test gọi trực tiếp).
function QSLView.rot_button_rect(L)
    if not (L and type(L.W) == "number" and type(L.H) == "number"
            and type(L.margin) == "number") then
        return nil
    end
    local s = QSLView.ROT_BUTTON_S or 46
    local lift = QSLView.ROT_LIFT or 0
    local edge = QSLView.ROT_EDGE or 0
    return { x = L.W - s - edge, y = L.H - L.margin - s - lift, s = s }
end

-- Hit-test nút xoay (nil-safe).
function QSLView.rot_button_hit(L, x, y)
    if type(x) ~= "number" or type(y) ~= "number" then return false end
    local r = QSLView.rot_button_rect(L)
    if not r then return false end
    return x >= r.x and x <= r.x + r.s and y >= r.y and y <= r.y + r.s
end

-- Chiều kế tiếp — hàm thuần ((cur+1)%4).
function QSLView.next_rotation(cur)
    local c = math.floor(tonumber(cur) or 0)
    return (c + 1) % 4
end

-- Đọc chiều hiện tại của Screen (nil-safe, thiếu → 0).
function QSLView.cur_rotation()
    local cur = nil
    pcall(function()
        local D = QSLView._deps
        local Scr = D and D.Screen
        if not (Scr and type(Scr.getRotationMode) == "function") then
            local okD, Dev = pcall(require, "device")
            if okD and Dev and Dev.screen then Scr = Dev.screen end
        end
        if Scr and type(Scr.getRotationMode) == "function" then
            local m = Scr:getRotationMode()
            if type(m) == "number" then cur = m end
        end
    end)
    return cur or 0
end

-- Phát 1 chế độ xoay đi đúng đường stock (broadcast SetRotationMode).
function QSLView.emit_rotation(mode)
    local UM = nil
    local D = QSLView._deps
    if D and D.UIManager
            and type(D.UIManager.broadcastEvent) == "function" then
        UM = D.UIManager
    else
        local okU, U = pcall(require, "ui/uimanager")
        if okU and U and type(U.broadcastEvent) == "function" then
            UM = U
        end
    end
    if not UM then return false end
    local okE, Event = pcall(require, "ui/event")
    if not (okE and Event and Event.new) then return false end
    pcall(UM.broadcastEvent, UM, Event:new("SetRotationMode", mode))
    return true
end

-- QSL18b: sách đã lưu chiều riêng? (sidecar kopt/copt_rotation_mode hoặc
-- global cùng tên). Có → tôn trọng sách, không ép theo trang chủ.
function QSLView.doc_has_saved_rotation()
    local found = false
    pcall(function()
        local G = _G.G_reader_settings
        if type(G) == "table" and type(G.readSetting) == "function" then
            if G:readSetting("kopt_rotation_mode") ~= nil
                    or G:readSetting("copt_rotation_mode") ~= nil then
                found = true
            end
        end
    end)
    if not found then
        pcall(function()
            local okR, RI = pcall(require, "apps/reader/readerui")
            local inst = okR and RI and RI.instance or nil
            local ds = inst and inst.doc_settings or nil
            if ds and type(ds.readSetting) == "function" then
                if ds:readSetting("kopt_rotation_mode") ~= nil
                        or ds:readSetting("copt_rotation_mode") ~= nil then
                    found = true
                end
            end
        end)
    end
    return found
end

-- Bấm nút xoay: chiều kế tiếp + broadcast + lưu setting (nhớ qua lần mở app).
function QSLView.cycle_rotation()
    local cur = QSLView.cur_rotation()
    local nxt = QSLView.next_rotation(cur)
    pcall(QSLView.emit_rotation, nxt)
    pcall(function()
        local G = _G.G_reader_settings
        if type(G) == "table" and type(G.saveSetting) == "function" then
            G:saveSetting("fm_rotation_mode", nxt)
        end
    end)
    log_info("qsl-view: xoay " .. tostring(cur) .. " → " .. tostring(nxt))
    return nxt
end

-- QSL20-spike (06/12, PLAN-QUAN-LY-SACH §8 Newsstand iOS 5): GÁY SÁCH +
-- PHẢN CHIẾU trên ĐÚNG 1 ô bìa đầu trang để đo tương phản Tab8C/A54.
-- Neo QSL20e (07/12, log-chứng-minh trên Samsung: ch.layout là
-- focus-layout — item 225x153, "ảnh" 72x72 là icon, KHÔNG phải ô bìa;
-- ô bìa thật = MosaicMenuItem trong ch.item_group, dimen live sau paint):
--   · LAYER: overlay paint (đè trên cùng → nét còn lại) + bọc ch.paintTo
--     (chain sau wrapper offset QSL9 — mọi lần grid vẽ lại, vd cover về
--     async mà overlay không dirty, đều vẽ lại extras).
--   · NEO: khung cover thật item[1][1][1].dimen (khung stock vẽ bìa —
--     đúng công thức mosaicmenu.lua:695); thiếu mới fallback QSL9f.
--   · BIÊN (chốt user 07/12): dải DỌC mép trái khung cover, rộng 1/12
--     chiều ngang khung, XUYÊN THẤU (dimRect — tối đi nhưng vẫn thấy bìa,
--     ~50%); KHÔNG vẽ phản chiếu ngang (bỏ). Chỉ áp ô SÁCH đầu (bỏ thư
--     mục như "AI study"/".."). Vẫn spike 1 ô — full-grid tính sau.
-- Tĩnh, không animation (hợp e-ink). Gỡ/thay khi chốt full-grid.
-- QSL20h (07/12): full-grid — gáy mọi Ô SÁCH (không chỉ ô đầu), vì
-- user thấy đúng 1 cuốn có gáy và chốt "áp vào các bìa sách".
-- QSL20i = P2 (07/12, chốt user: góc TRÁI khung vuông — 2--rounded-covers
-- chỉ bo TR/BR): gáy FULL chiều cao khung, bỏ thụt bo góc.
-- QSL20j (§8 PLAN gáy xỏ kim): DẶM THÊM 1 cột chấm tròn Ø3 cách 6px giữa
-- dải (như khâu chỉ); giữ dải nền — user chốt/bỏ sau khi nhìn máy.
-- Trả về nil khi grid chưa dựng (overlay vẽ trước) — lượt bọc ch.paintTo
-- sau đó sẽ vẽ bù. Mọi lỗi → nil (không giết paint).
function QSLView.ns_spike_book_items(ch)
    local items = {}
    if type(ch) ~= "table" or type(ch.item_group) ~= "table" then
        return items
    end
    -- DIAG tạm (QSL20g): đếm node đã thăm + số thư mục bỏ qua.
    local visited, skipped_dir = 0, 0
    local seen = {}
    local function walk(n)
        if type(n) ~= "table" or seen[n] then return end
        seen[n] = true
        visited = visited + 1
        if type(n.entry) == "table" and type(n.width) == "number"
                and n.width >= 100
                and type(n.paintTo) == "function" then
            if n.is_directory ~= true then
                items[#items + 1] = n
            else
                skipped_dir = skipped_dir + 1
            end
        end
        for i = 1, #n do walk(n[i]) end
    end
    if pcall(walk, ch.item_group) then
        log_info("qsl-view: NS find visited=" .. tostring(visited)
            .. " skipdir=" .. tostring(skipped_dir)
            .. " books=" .. tostring(#items))
        return items
    end
    return {}
end

function QSLView.ns_spike_first_item(ch)
    local items = QSLView.ns_spike_book_items(ch)
    return items[1]
end

-- QSL20g (chốt user 07/12 — "đi theo luồng tick %"): móc gáy vào ĐÚNG
-- lượt vẽ của MosaicMenuItem (cùng pass với tick % tiến độ + thanh progress
-- stock) → toạ độ tuyệt đối khớp. Bọc 1 lần/item (item mới sau updateItems
-- thì bọc lại — cờ nằm trên object item).
function QSLView.ns_spike_wrap_item(item, D)
    if type(item) ~= "table" or type(item.paintTo) ~= "function"
            or item._ns_spike_item_wrapped then return end
    item._ns_spike_item_wrapped = true
    -- Giữ D lúc bọc (lượt vẽ sau dùng; _deps trên máy có thể nil ở đây).
    if D ~= nil then item._ns_spike_D = D end
    local orig = item.paintTo
    item.paintTo = function(self2, b2, px, py)
        local ok = pcall(orig, self2, b2, px, py)
        pcall(QSLView.ns_spike_extras, b2, self2,
            self2._ns_spike_D or QSLView._deps)
        return ok
    end
    log_info("qsl-view: NS wrap item")
end
function QSLView.ns_spike_wrap_grid(ch, D)
    if type(ch) ~= "table" or type(ch.paintTo) ~= "function"
            or ch._ns_spike_grid_wrapped then return end
    ch._ns_spike_grid_wrapped = true
    local orig = ch.paintTo
    ch.paintTo = function(self2, b2, px, py)
        local ok = pcall(orig, self2, b2, px, py)
        -- Grid vừa vẽ (dimen live): ô mới chưa bọc thì bọc + vẽ bù 1 lần
        -- (lượt orig này nó chưa có gáy); ô đã bọc thì lượt vẽ của chính
        -- nó (cùng pass tick %) đã vẽ rồi — không vẽ chồng.
        pcall(function()
            local items = QSLView.ns_spike_book_items(self2)
            for _, item in ipairs(items) do
                if not item._ns_spike_item_wrapped then
                    QSLView.ns_spike_wrap_item(item, D)
                    QSLView.ns_spike_extras(b2, item, D or QSLView._deps)
                end
            end
        end)
        return ok
    end
    log_info("qsl-view: NS wrap grid")
end

function QSLView.paint_ns_spike(bb, scr, L, D)
    if not (bb and scr and L and D) then return end
    log_info("qsl-view: NS paint go")
    pcall(function()
        local fm, ch = QSLView.get_filemanager()
        if type(ch) ~= "table" then return end
        QSLView.ns_spike_wrap_grid(ch, D)
        -- Overlay vẽ SAU grid trong cùng lượt refresh (đè trên cùng) nên
        -- dimen item đã live. Chỉ bọc+vẽ bù ô MỚI (ô đã bọc tự vẽ trong
        -- lượt của nó — vẽ chồng sẽ làm gáy đậm gấp đôi).
        local items = QSLView.ns_spike_book_items(ch)
        for _, item in ipairs(items) do
            if not item._ns_spike_item_wrapped then
                QSLView.ns_spike_wrap_item(item, D)
                pcall(QSLView.ns_spike_extras, bb, item, D)
            end
        end
    end)
end

-- Vẽ gáy xuyên thấu (đã neo theo § trên). Mọi lỗi → bỏ qua.
-- QSL20e: dùng dimen LIVE của MosaicMenuItem (đọc SAU khi grid vẽ):
-- khung cover = item[1][1][1].dimen (khung stock vẽ bìa —
-- mosaicmenu.lua:695 `local target = self[1][1][1]`); thiếu mới fallback
-- công thức QSL9f (border 2, hộp 2:3 vừa khung, outer = box + 4, canh giữa).
function QSLView.ns_spike_extras(bb, item, D)
    if not (bb and item and D) then
        log_info("qsl-view: NS ext SKIP nil bb/item/D")
        return
    end
    -- DIAG tạm: bắt lỗi pcall nuốt (so sánh kiểu lạ, metatable...).
    local okx, errx = pcall(function()
        local dm = item.dimen or {}
        log_info("qsl-view: NS ext types dm=" .. type(item.dimen)
            .. " w=" .. type(dm.w) .. " h=" .. type(dm.h)
            .. " BB=" .. type(D.Blitbuffer))
        local dw, dh = dm.w or 0, dm.h or 0
        local BB = D.Blitbuffer
        -- DIAG tạm: vì sao không vẽ.
        if dw < 100 or dh < 100 or not BB then
            log_info("qsl-view: NS ext SKIP dw=" .. tostring(dw)
                .. " dh=" .. tostring(dh) .. " BB=" .. tostring(BB ~= nil))
            return
        end
        -- FIX-01 (19/12): gáy xỏ kim QSL20 là tính năng BÌA LƯỚI — dòng list
        -- (1356x156) không có khung bìa thật → fallback căn giữa vẽ sọc giả
        -- x649 giữa màn mỗi dòng (bằng chứng pixel+log Tab8C). Chặn cả 2 cửa:
        if (QSLView.view_mode or "qsl") == "list" then
            log_info("qsl-view: NS ext SKIP list-mode dw=" .. tostring(dw)
                .. " dh=" .. tostring(dh))
            return
        end
        if dw >= dh * 2 then
            log_info("qsl-view: NS ext SKIP row-shape dw=" .. tostring(dw)
                .. " dh=" .. tostring(dh))
            return
        end
        -- 1) Khung cover thật trong cây item (stock mosaicmenu).
        local fx, fy, fw, fhh = nil, nil, nil, nil
        pcall(function()
            local t = item[1] and item[1][1] and item[1][1][1]
            local td = (type(t) == "table") and t.dimen
            if type(td) == "table" and type(td.x) == "number"
                    and type(td.y) == "number"
                    and type(td.w) == "number" and td.w >= 40
                    and type(td.h) == "number" and td.h >= 40 then
                fx, fy, fw, fhh = td.x, td.y, td.w, td.h
            end
        end)
        -- 2) Thiếu khung → công thức QSL9f (border 2, hộp 2:3, canh giữa).
        local ox, oy, ow, oh
        if fw then
            ox, oy, ow, oh = fx, fy, fw, fhh
        else
            local maxw, maxh = dw - 4, dh - 4
            local bw, bh = maxw, math.floor(maxw * 3 / 2)
            if bh > maxh then bh, bw = maxh, math.floor(maxh * 2 / 3) end
            ow, oh = bw + 4, bh + 4
            ox = (dm.x or 0) + math.floor((dw - ow) / 2)
            oy = (dm.y or 0) + math.floor((dh - oh) / 2)
        end
        -- 3) Gáy QSL20i (P2 chốt user 07/12: góc TRÁI khung đã vuông —
        -- patch 2--rounded-covers chỉ bo TR/BR): dải DỌC mép trái, rộng
        -- 1/12 chiều ngang khung, FULL chiều cao khung (không thụt, không
        -- clip). XUYÊN THẤU. KHÔNG phản chiếu ngang.
        local sw = math.floor(ow / 12)
        if sw < 2 then sw = 2 end
        if sw > ow then sw = ow end
        local sy, sh = oy, oh
        -- Bẫy thật Samsung 07/12: `bb.dimRect` NÉM LỖI khi member không
        -- tồn tại (BlitBufferRGB32 là ffi struct — index sai là error,
        -- không phải nil), KỂ CẢ khi nằm trong danh sách đối số của pcall
        -- (đối số tính TRƯỚC khi pcall chạy) → lấy member trong pcall riêng.
        local dimf = nil
        pcall(function() dimf = bb.dimRect end)
        local okd = false
        if type(dimf) == "function" then
            okd = pcall(dimf, bb, ox, sy, sw, sh)
        end
        if not okd then
            -- Dự phòng: sọc ngang 1px cách 1px (nhìn xa ~50% xuyên thấu).
            local dark = BB.COLOR_DARK_GRAY
                or (BB.Color8 and BB.Color8(0x22)) or 0x22
            local yy = sy
            while yy < sy + sh do
                pcall(bb.paintRect, bb, ox, yy, sw, 1, dark)
                yy = yy + 2
            end
        end
        -- 4) Gáy xỏ kim QSL20j (§8 PLAN: "thay/dặm thêm dọc gáy 1 cột chấm"):
        -- DẶM THÊM 1 cột chấm tròn Ø3 cách 6px (như sách khâu chỉ).
        -- QSL20k (chốt user 07/12): chấm nằm MÉP PHẢI dải (không giữa),
        -- ĐEN ĐẬM (COLOR_BLACK) cho nổi trên nền xuyên thấu.
        -- paint_dot tự pcall (an toàn ffi). Giữ dải nền.
        local dark2 = BB.COLOR_BLACK or 0x00
        local scx = ox + sw - 2
        local syy = sy + 2
        while syy < sy + sh - 2 do
            QSLView.paint_dot(bb, scx, syy, 3, dark2)
            syy = syy + 6
        end
        log_info("qsl-view: NS spine ox=" .. tostring(ox) .. ","
            .. tostring(sy) .. " sw=" .. tostring(sw) .. " h="
            .. tostring(sh)
            .. (fw and " (khung stock)" or " (fallback QSL9f)"))
    end)
    if not okx then
        log_info("qsl-view: NS ext ERROR " .. tostring(errx))
    end
end

-- Vẽ nút xoay (nền trắng + viền đen + vòng tròn mũi tên đứng). Mọi lỗi vẽ
-- chỉ log, không giết paintTo (quy tắc sắt của patch).
-- FIX-04 (19/12): nút xoay vẽ bằng SVG icon "rotate" (bundle icons/ →
-- datadir/icons — thư mục đầu tiên IconWidget tìm, cùng đường rounded.corner.*)
-- qua IconWidget cache theo cỡ s. Thiếu file/lỗi → _rot_icon=nil → fallback
-- vẽ primitives cũ bên dưới (không crash, không vẽ icon-not-found).
function QSLView._rot_icon_widget(s)
    if QSLView._rot_icon_s ~= s then
        QSLView._rot_icon, QSLView._rot_icon_s = nil, s
        pcall(function()
            local okI, IconWidget = pcall(require, "ui/widget/iconwidget")
            if okI and IconWidget and IconWidget.new then
                local w = IconWidget:new{
                    icon = "rotate", width = s, height = s, alpha = true }
                if not (type(w.file) == "string"
                        and w.file:find("icon-not-found", 1, true)) then
                    QSLView._rot_icon = w
                end
            end
        end)
    end
    return QSLView._rot_icon
end

function QSLView.paint_rot_button(bb, L, D)
    local r = QSLView.rot_button_rect(L)
    if not (bb and r and D) then return end
    local ok, err = pcall(function()
        local BB = D.Blitbuffer
        local white = (BB and BB.COLOR_WHITE) or 0xFF
        -- QSL18: viền/mũi tên dùng xám 0x22 (đậm nhất trong palette gate cho
        -- phép — đen 0x00 làm case màu chuẩn cũ fail; trên e-ink vẫn gần đen).
        local black = (BB and BB.Color8 and BB.Color8(0x22)) or 0x22
        local s = r.s
        -- FIX-04: SVG trước; vẽ được thì thôi, không thì primitives như cũ.
        local wicon = QSLView._rot_icon_widget(s)
        if wicon and type(wicon.paintTo) == "function" then
            pcall(bb.paintRect, bb, r.x, r.y, s, s, white)
            local okw = pcall(function() wicon:paintTo(bb, r.x, r.y) end)
            if okw then return end
        end
        pcall(bb.paintRect, bb, r.x, r.y, s, s, white)
        local b = 3
        pcall(bb.paintRect, bb, r.x, r.y, s, b, black)
        pcall(bb.paintRect, bb, r.x, r.y + s - b, s, b, black)
        pcall(bb.paintRect, bb, r.x, r.y, b, s, black)
        pcall(bb.paintRect, bb, r.x + s - b, r.y, b, s, black)
        -- Vòng cung ~300° bằng chấm tròn + đầu mũi tên (luôn đứng).
        local cx = r.x + math.floor(s / 2)
        local cy = r.y + math.floor(s / 2)
        local rad = math.floor(s / 2) - 10
        local a0, a1 = math.rad(20), math.rad(320)
        local step = math.rad(15)
        local a = a0
        while a <= a1 do
            QSLView.paint_dot(bb,
                cx + math.floor(rad * math.cos(a)),
                cy + math.floor(rad * math.sin(a)), 4, black)
            a = a + step
        end
        local ex = cx + math.floor(rad * math.cos(a1))
        local ey = cy + math.floor(rad * math.sin(a1))
        pcall(bb.paintRect, bb, ex - 2, ey - 8, 8, 4, black)
        pcall(bb.paintRect, bb, ex - 2, ey - 8, 4, 10, black)
    end)
    if not ok then
        log_warn("qsl-view: vẽ nút xoay lỗi:", err)
    end
end

--------------------------------------------------------------------------------
-- QSL9: 9 sách — thu hẹp FileChooser vào vùng phải + forward chạm xuống FM.
-- Overlay QSL là widget top-most; UIManager KHÔNG giao gesture cho widget dưới
-- (chỉ widget is_always_active), nên phải tự chuyển tiếp.
--------------------------------------------------------------------------------
function QSLView.get_filemanager()
    local ok, FM = pcall(require, "apps/filemanager/filemanager")
    if ok and type(FM) == "table" and FM.instance
            and FM.instance.file_chooser then
        return FM.instance, FM.instance.file_chooser
    end
    return nil, nil
end

-- QSL9: footer (số trang) + mũi tên lật trang được dựng lúc Menu:init với bề
-- rộng full-screen → khi dồn sang vùng phải phải thu bề rộng, không thì số trang
-- bị đẩy lệch/cắt ở mép phải. Cấu trúc: ch[1][1] = OverlapGroup(content),
-- [2] = page_return, [3] = footer (BottomContainer).
function QSLView.set_footer_width(ch, w)
    if not (ch and w) then return end
    local content = ch[1] and ch[1][1]
    if type(content) ~= "table" then return end
    if content.dimen then content.dimen.w = w end
    for i = 2, #content do
        local child = content[i]
        if type(child) == "table" and child.dimen then child.dimen.w = w end
    end
end

-- QSL19: quy tắc lưới màn hẹp (thuần số — host-test gọi trực tiếp).
-- Portrait + vùng sách < 700px → {cols=2, rows=4}; còn lại → nil (giữ stock).
function QSLView.narrow_grid(L)
    if not (L and type(L.right_w) == "number") then return nil end
    if (not L.landscape) and L.right_w < 700 then
        return { cols = 2, rows = 4 }
    end
    return nil
end

-- Đặt lưới sách (FileChooser/MosaicMenu) vào vùng phải right_w×H = 3 cột × 3 hàng.
-- Trả true nếu đã áp. Lưu layout cũ để trả lại khi đóng.
function QSLView.set_book_area(scr, L)
    local fm, ch = QSLView.get_filemanager()
    if not (fm and ch and L) then return false end
    local okG, Geom = pcall(require, "ui/geometry")
    if not (okG and Geom) then return false end
    if not ch._qsl_saved then
        ch._qsl_saved = { page = ch.page }
    end
    -- QSL19 (06/12, auto-layout màn hẹp — Samsung right_w=550): màn hẹp
    -- portrait → 2 cột × 4 hàng (8 bìa, gần 9 bìa Tab8C); màn rộng giữ stock.
    -- Quy tắc theo SỐ (right_w), không theo tên máy. Trả lại khi đóng.
    local narrow_portrait = QSLView.narrow_grid(L)
    if narrow_portrait and ch.nb_cols_portrait
            and ch._qsl_saved.nb == nil then
        ch._qsl_saved.nb = {
            cp = ch.nb_cols_portrait, rp = ch.nb_rows_portrait,
        }
        ch.nb_cols_portrait, ch.nb_rows_portrait =
            narrow_portrait.cols, narrow_portrait.rows
        log_info("qsl-view: màn hẹp → lưới " .. tostring(narrow_portrait.cols)
            .. "×" .. tostring(narrow_portrait.rows) .. " (right_w="
            .. tostring(L.right_w) .. ")")
    end
    -- Trả về full-screen theo hướng HIỆN TẠI (xoay máy: Menu:init đã dựng lại
    -- cho hướng mới, không được dùng kích thước của hướng cũ).
    ch._qsl_saved.dimen = Geom:new{ x = 0, y = 0, w = L.W, h = L.H }
    ch._qsl_saved.inner_dimen = Geom:new{ w = L.W, h = L.H }
    ch._qsl_owner = scr
    scr._fm, scr._chooser = fm, ch
    -- Dịch cả FileChooser sang phải: chỉ đổi inner_dimen thì lưới vẫn vẽ từ x=0
    -- (nằm dưới panel). Bọc paintTo để cộng offset — gest range của item cập nhật
    -- theo toạ độ paint thật nên chạm vẫn đúng.
    if type(ch.paintTo) == "function" and not ch._qsl_orig_paint then
        local orig_paint = ch.paintTo
        ch._qsl_orig_paint = orig_paint
        ch.paintTo = function(self2, bb, px, py)
            local ox = self2._qsl_offset_x or 0
            return orig_paint(self2, bb, (px or 0) + ox, py)
        end
    end
    ch._qsl_offset_x = L.right_x
    local ok = pcall(function()
        ch.dimen = Geom:new{ x = 0, y = 0, w = L.right_w, h = L.H }
        ch.inner_dimen = Geom:new{ w = L.right_w, h = L.H }
        -- PHẢI để recalc (false): CoverMenu:updateItems BỎ QUA _recalculateDimen
        -- khi no_recalculate_dimen=true → item_width vẫn theo 1404 (chỉ 2 cột lọt).
        ch:updateItems(nil, false)
        QSLView.set_footer_width(ch, L.right_w)
    end)
    if not ok then
        log_warn("qsl-view: không thu hẹp được lưới sách")
        return false
    end
    local D2 = QSLView._deps
    if D2 and D2.UIManager and D2.UIManager.setDirty then
        pcall(D2.UIManager.setDirty, D2.UIManager, fm, "full")
    end
    log_info("qsl-view: lưới sách → vùng phải "
        .. tostring(L.right_w) .. "x" .. tostring(L.H))
    return true
end

-- Trả FileChooser về full-screen. Chỉ chủ sở hữu hiện tại được trả (xoay máy:
-- màn mới nhận quyền trước khi màn cũ đóng → không trả nhầm).
function QSLView.restore_book_area(scr)
    local fm, ch = QSLView.get_filemanager()
    if not (fm and ch and ch._qsl_saved) then return false end
    if scr and ch._qsl_owner and ch._qsl_owner ~= scr then return false end
    local s = ch._qsl_saved
    ch._qsl_saved, ch._qsl_owner = nil, nil
    ch._qsl_offset_x = nil
    if ch._qsl_orig_paint then
        ch.paintTo = ch._qsl_orig_paint
        ch._qsl_orig_paint = nil
    end
    local ok = pcall(function()
        if s.dimen then ch.dimen = s.dimen end
        if s.inner_dimen then ch.inner_dimen = s.inner_dimen end
        if s.page then ch.page = s.page end
        -- QSL19: trả số cột/hàng stock (màn hẹp đã ép 2×4 lúc mở).
        if s.nb then
            if s.nb.cp then ch.nb_cols_portrait = s.nb.cp end
            if s.nb.rp then ch.nb_rows_portrait = s.nb.rp end
        end
        ch:updateItems(nil, false)
        QSLView.set_footer_width(ch, s.dimen and s.dimen.w or nil)
    end)
    local D2 = QSLView._deps
    if D2 and D2.UIManager and D2.UIManager.setDirty then
        pcall(D2.UIManager.setDirty, D2.UIManager, fm, "full")
    end
    return ok
end

-- Tìm state ô lớn qua registry nền tảng (để chuyển chạm qua QSL.call).
function QSLView.find_large_panel()
    local QSL = QSLView.getQSL()
    if not QSL or type(QSL._panels) ~= "table" then return nil end
    for _, st in pairs(QSL._panels) do
        if type(st) == "table" and st.slot == "large" and st.module
                and not st.disabled then
            return st
        end
    end
    return nil
end

--------------------------------------------------------------------------------
-- QSL10 (05/12): TRANG CHỦ — mở app = QSL, 3 chế độ dàn trang, home, tìm kiếm.
--------------------------------------------------------------------------------
function QSLView.is_open()
    local QSL = QSLView.getQSL()
    return (QSL and QSL._view ~= nil and QSL._view._alive) and true or false
end

function QSLView.mode_label(mode)
    return QSLView.VIEW_LABELS[mode or QSLView.view_mode] or "QSL"
end

-- Áp chế độ dàn trang: qsl (cột trái + lưới 874) / grid (lưới full) / list (1 cột).
-- Dùng CoverBrowser:setDisplayMode (main.lua:629) + set/restore_book_area.
function QSLView.apply_view_mode(mode)
    mode = mode or "qsl"
    local fm, ch = QSLView.get_filemanager()
    if not (fm and ch) then return false end
    local D0 = QSLView._deps
    local L_W = (D0 and D0.Screen and D0.Screen:getWidth()) or 1404
    local L_H = (D0 and D0.Screen and D0.Screen:getHeight()) or 1872
    local QSL = QSLView.getQSL()
    local scr = QSL and QSL._view
    local cb = fm.coverbrowser
    local disp = (mode == "list") and "list_image_meta" or "mosaic_image"
    -- QSL11: đổi dimen TRƯỚC khi đổi kiểu xem (list/grid tính cột theo bề rộng
    -- thật; làm ngược lại → danh sách dọc bị tính theo 874px → mất chữ).
    if mode == "qsl" then
        if scr then pcall(QSLView.set_book_area, scr, scr._layout) end
    else
        pcall(QSLView.restore_book_area, nil)
        if ch then
            local okG, Geom = pcall(require, "ui/geometry")
            if okG and Geom then
                pcall(function()
                    ch.dimen = Geom:new{ x = 0, y = 0, w = L_W, h = L_H }
                    ch.inner_dimen = Geom:new{ w = L_W, h = L_H }
                end)
            end
        end
    end
    if cb and type(cb.setDisplayMode) == "function" then
        pcall(cb.setDisplayMode, cb, disp)
    end
    -- Recalc lần nữa sau khi đổi kiểu xem (switchItemTable bên trong dùng dimen mới).
    if mode ~= "qsl" and ch and type(ch.updateItems) == "function" then
        pcall(ch.updateItems, ch, nil, false)
        pcall(QSLView.set_footer_width, ch, L_W)
    end
    QSLView.view_mode = mode
    if scr then
        scr._view_mode = mode
    end
    -- QSL12: đổi dàn → geometry đổi → tính lại dải chấm.
    if scr and scr._layout then
        pcall(QSLView.grid_dot_bands, scr, scr._layout)
    end
    local D = QSLView._deps
    if D and D.UIManager then
        if scr and D.UIManager.setDirty then
            pcall(D.UIManager.setDirty, D.UIManager, scr, "full")
        end
        if D.UIManager.setDirty then
            pcall(D.UIManager.setDirty, D.UIManager, fm, "full")
        end
    end
    log_info("qsl-view: chế độ dàn trang = " .. tostring(mode) .. " (" .. disp .. ")")
    return true
end

function QSLView.cycle_view_mode()
    local cur = QSLView.view_mode or "qsl"
    local idx = 1
    for i, m in ipairs(QSLView.VIEW_MODES) do
        if m == cur then idx = i end
    end
    local nxt = QSLView.VIEW_MODES[(idx % #QSLView.VIEW_MODES) + 1]
    return QSLView.apply_view_mode(nxt)
end

-- QSL11: vẽ 1 icon (IconWidget) canh giữa ô icon_size ở dải header.
local function paint_icon(ic, bb, L, bx)
    if not (ic and type(ic.paintTo) == "function") then return end
    local w, h = L.icon_size, L.icon_size
    local oks, sz = pcall(ic.getSize, ic)
    if oks and type(sz) == "table" then w, h = sz.w or w, sz.h or h end
    pcall(ic.paintTo, ic, bb,
        bx + math.floor((L.icon_size - w) / 2),
        (L.icon_y or 0) + math.floor((L.icon_size - h) / 2))
end

-- QSL11: HEADER tối giản — 4 icon nhỏ canh phải, nền trong suốt (TitleBar FM
-- phía sau vẫn hiện tiêu đề/đường dẫn). Không khung, không chữ.
function QSLView.paint_header(bb, scr, L, white)
    if not (bb and L and scr) then return end
    local icons = scr._icons
    if not icons then return end
    -- Nền trắng dải header (đè TitleBar FM đã bị thu vào vùng phải).
    pcall(bb.paintRect, bb, L.right_x, 0, L.W - L.right_x, L.header_h or 0, white)
    local D0 = QSLView._deps
    local dot = (D0 and D0.Blitbuffer and D0.Blitbuffer.Color8 and D0.Blitbuffer.Color8(0x77)) or 0x77
    local function dotv(cx, cy, r)
        QSLView.paint_dot(bb, cx, cy, r * 2, dot)
    end
    -- Nhịp chấm GIỮA các icon (3 chấm dọc giữa header) — cùng ngôn ngữ "." với
    -- cột trái, tách nút mà không cần khung.
    -- QSL19d (06/12, user chốt): chấm nhịp VỀ GIỮA icon như cũ; còn HÀNG CHẤM
    -- DÀI (ngăn header, ở dưới) mới là thứ phải lên TRÊN icon.
    local cy = (L.icon_y or 0) + math.floor((L.icon_size or 0) / 2)
    local r = 2
    local function between(x1, x2)
        local cx = math.floor((x1 + L.icon_size + x2) / 2)
        dotv(cx - 8, cy, r)
        dotv(cx, cy, r)
        dotv(cx + 8, cy, r)
    end
    between(L.menu_x, L.home_x)
    between(L.home_x, L.search_x)
    between(L.search_x, L.mode_x)
    paint_icon(icons.menu, bb, L, L.menu_x)
    paint_icon(icons.home, bb, L, L.home_x)
    paint_icon(icons.search, bb, L, L.search_x)
    local mode_icons = icons.mode or {}
    paint_icon(mode_icons[scr._view_mode or "qsl"] or mode_icons.qsl, bb, L, L.mode_x)
    -- Đường chấm ngăn header với nội dung (4x4 cách 10 như cột trái).
    -- QSL12: cham TRON O2 nhe duoi header (giua nhip voi icon).
    -- QSL19d (06/12, user chốt: hàng chấm dài CẮT icon): đưa lên TRÊN đầu
    -- icon (giữa mép trên dải trắng và đầu icon), clamp tối thiểu 2.
    local dot_y = (L.icon_y or 0) - 8
    if dot_y < 2 then dot_y = 2 end
    local xx = L.right_x
    while xx <= L.W - L.margin - 4 do
        QSLView.paint_dot(bb, xx + 2, dot_y, 2, dot)
        xx = xx + 10
    end
end

-- QSL10: dải chấm TO-NHỎ xen kẽ phân cách các HÀNG sách (theo wireframe
-- overlay-slot-tab8c-mau1.png). Chỉ vẽ ở chế độ qsl/grid (list khác layout).
-- QSL13 (05/12): luoi cham TRON 5 lop zic-zac (tang kich thuoc theo phan hoi may).
--   lop 1: O16 r=8 mau 0x77 - lop 2: O14 r=7 mau 0x88 (lech +12px = 1/2 nhip)
--   lop 3: O12 r=6 mau 0x99 - lop 4: O10 r=5 mau 0xAA (lech +12px)
--   lop 5: O6 r=3 mau 0xBB.
-- Nguyen tac: hat TRON - khong bao gio cham bia - dung logic doc/ngang.
QSLView.DOT_BAND_D = { 16, 14, 12, 10, 6 }
QSLView.DOT_BAND_C = { 0x77, 0x88, 0x99, 0xAA, 0xBB }
QSLView.DOT_PITCH_X = 24
QSLView.DOT_BAND_DX = 12
QSLView.DOT_BAND_SPACING = 3
-- FIX 14/12 (chuyên gia vòng2 — "chấm mất trên máy khác", gap <30px → bỏ hết0 lớp):
-- SAFE 24→12 · thang nén spacing/safe · FLOOR 12 (dưới đó ẩn, không bao giờ đè bìa) ·
-- MINI-BAND [12,30) 2 chấm nhỏ căn giữa gap. Hằng D/C/PITCH/DX GIỮ NGUYÊN từng pixel
-- (test QSL13(g) assert exact 16/14/12/10/6) → Tab8C gap lớn đi nhánh chuẩn = y như cũ.
QSLView.DOT_BAND_SAFE = 12
QSLView.DOT_SAFE_MIN = 4          -- thang nén: safe 12 → 4
QSLView.DOT_SPACING_MIN = 1       -- thang nén: spacing 3 → 1
QSLView.DOT_FLOOR = 12            -- avail<12 → ẩn (an toàn tuyệt đối)
QSLView.DOT_EMERG_MAX = 30        -- [12,30) → mini-band 2 chấm (chuyên gia: emergency floor)
QSLView.DOT_EMERG_D = { 4, 2 }    -- LCD: tổng 8px → biên ≥2px
QSLView.DOT_EMERG_D_EINK = { 4, 4 } -- e-ink: dmin 4 chống dither nuốt
QSLView.DOT_EMERG_SPACING = 2
QSLView.DOT_REF_SCALE = 2.2       -- scaleBySize(1) trên Tab8C 300dpi (đo 04/12, xem qsl-panels:373)
QSLView.DOT_K_SNAP = 0.9          -- k≥0.9 → 1.0 (chống lệch đo lường → regression Tab8C)
QSLView.DOT_K_MIN = 0.4           -- sàn k, tránh chấm quá nhỏ vô hình
QSLView.DOT_BAND_INSET = 12
-- Calibrate B1: hieu chinh tam dai so cong thuc (do anh may, nghiem thu <=4px).
QSLView.dot_row_offset = 0

-- Ve 1 hat TRON (O = d) - tron that qua paintCircle; O1 -> pixel don.
function QSLView.paint_dot(bb, cx, cy, d, color)
    if not (bb and cx and cy and d) then return end
    if d <= 1 then
        pcall(bb.paintRect, bb, cx, cy, 1, 1, color)
    else
        pcall(bb.paintCircle, bb, cx, cy, math.floor(d / 2), color)
    end
end

-- FIX 14/12 (chuyên gia vòng2): k thiết bị — hằng chấm tune raw px trên Tab8C 300dpi
-- (scaleBySize(1) ≈ 2.2, đo thật trong qsl-panels:373). Máy khác co theo tỉ lệ
-- k = min(1, sc/2.2); sc ≤ 1 (host stub / máy không scale) → k=1 → GIỐNG base.
-- Lazy + pcall: Device có thể chưa sẵn lúc patch load; cache sau lần đo đầu.
function QSLView.dot_k()
    if QSLView._dot_k_cache then return QSLView._dot_k_cache end
    local k = 1
    local okD, Device = pcall(require, "device")
    local scr = (okD and type(Device) == "table") and Device.screen or nil
    if scr and type(scr.scaleBySize) == "function" then
        local oks, v = pcall(scr.scaleBySize, scr, 1)
        if oks and tonumber(v) and tonumber(v) > 1 then
            k = tonumber(v) / QSLView.DOT_REF_SCALE
            if k >= QSLView.DOT_K_SNAP then k = 1 end
            if k > 1 then k = 1 end
            if k < QSLView.DOT_K_MIN then k = QSLView.DOT_K_MIN end
        end
    end
    QSLView._dot_k_cache = k
    return k
end

-- dmin theo công nghệ màn: e-ink 4px (chống dither/ghosting nuốt chấm), LCD 2px.
function QSLView.dot_dmin()
    if QSLView._dot_dmin_cache then return QSLView._dot_dmin_cache end
    local dmin = 2
    local okD, Device = pcall(require, "device")
    if okD and type(Device) == "table" and type(Device.hasEInk) == "function" then
        local oke, e = pcall(Device.hasEInk, Device)
        if oke and e then dmin = 4 end
    end
    QSLView._dot_dmin_cache = dmin
    return dmin
end

-- D_scaled = base × k (làm tròn), ≥ dmin. k=1 (Tab8C/host) → bằng hằng base từng pixel.
function QSLView.dot_sizes()
    local k, dmin = QSLView.dot_k(), QSLView.dot_dmin()
    local out = {}
    for i = 1, #QSLView.DOT_BAND_D do
        out[i] = math.max(dmin, math.floor(QSLView.DOT_BAND_D[i] * k + 0.5))
    end
    return out
end

-- QSL13: doc vi tri bia THAT da ve xong (FrameContainer lop ngoai cua moi o
-- MosaicMenuItem tu cap nhat dimen.x/y tuyet doi trong paintTo). Khong doan cong
-- thuc: tam dai = tam khoang trang giua mep duoi bia tren va mep tren bia duoi.
function QSLView.live_cover_rows(ch)
    local rows = {}
    if type(ch) ~= "table" or type(ch.item_group) ~= "table" then return rows end
    local boxes = {}
    local seen = {}
    local function visit(node)
        if type(node) ~= "table" or seen[node] then return end
        seen[node] = true
        local child = node[1]
        local grand = (type(child) == "table") and child[1] or nil
        local target = (type(grand) == "table") and grand[1] or nil
        local td = (type(target) == "table") and target.dimen or nil
        if type(td) == "table" and type(td.y) == "number"
            and type(td.h) == "number" and td.h > 20
            and type(target.width) == "number"
            and type(target.height) == "number" then
            boxes[#boxes + 1] = { top = td.y, bottom = td.y + td.h }
        end
        for i = 1, #node do visit(node[i]) end
    end
    if not pcall(visit, ch.item_group) then return {} end
    table.sort(boxes, function(a, b)
        if a.top == b.top then return a.bottom < b.bottom end
        return a.top < b.top
    end)
    for i = 1, #boxes do
        local last = rows[#rows]
        if not last or math.abs(boxes[i].top - last.top) > 4 then
            rows[#rows + 1] = { top = boxes[i].top, bottom = boxes[i].bottom }
        else
            last.bottom = math.max(last.bottom, boxes[i].bottom)
        end
    end
    return rows
end

-- Precompute tam dai cham vao L.dot_bands = [{cx, cy, d, color}, ...], sort theo y.
-- Goi o: build() - reflow() (qua build) - apply_view_mode() (doi dan -> tinh lai).
-- geom (host-test): {rows, title_h, item_margin, item_height, item_width}.
function QSLView.grid_dot_bands(scr, L, geom)
    local dots = {}
    if not L then return dots end
    local mode = (scr and scr._view_mode) or QSLView.view_mode or "qsl"
    if mode == "list" then
        L.dot_bands = dots
        return dots
    end
    local portrait = L.W and L.H and (L.W <= L.H) or not L.landscape
    local rows = geom and geom.rows
    local ch = nil
    if not rows then
        local _, ch2 = QSLView.get_filemanager()
        ch = ch2
        if ch and type(ch.nb_rows) == "number" and ch.nb_rows >= 2 then
            rows = ch.nb_rows
        end
    end
    if not rows then rows = portrait and 3 or 2 end
    if rows < 2 then
        L.dot_bands = dots
        return dots
    end
    -- DIAG QSL_DOT_DIAG (14/12): log mỗi lần precompute (tần suất theo layout, không
    -- theo frame) — khi máy online mở "Thư viện" là có số để chốt nguyên nhân bằng số.
    log_info(string.format("qsl-dot: precompute mode=%s rows=%d k=%.2f dmin=%d W=%d H=%d",
        tostring(mode), rows, QSLView.dot_k(), QSLView.dot_dmin(),
        tonumber(L.W) or -1, tonumber(L.H) or -1))
    local m = geom and geom.item_margin
    local ih = geom and geom.item_height
    local iw = geom and geom.item_width
    local title_h = geom and geom.title_h
    if (not m or not ih or not iw) and not ch then
        local _, ch2 = QSLView.get_filemanager()
        ch = ch2
    end
    if ch then
        if not m and type(ch.item_margin) == "number" then m = ch.item_margin end
        if not ih and type(ch.item_height) == "number" then ih = ch.item_height end
        if not iw and type(ch.item_width) == "number" then iw = ch.item_width end
        if not title_h and ch.title_bar and ch.title_bar.dimen
                and type(ch.title_bar.dimen.h) == "number" then
            title_h = ch.title_bar.dimen.h
        end
    end
    if not m then
        local D0 = QSLView._deps
        if D0 and D0.Screen and type(D0.Screen.scaleBySize) == "function" then
            local ok, v = pcall(D0.Screen.scaleBySize, D0.Screen, 10)
            if ok and type(v) == "number" then m = v end
        end
        m = m or 10
    end
    -- FIX 14/12 (chuyên gia vòng2): thang nén 3 bậc + mini-band + floor.
    -- Thứ tự: <12 → ẩn (an toàn) · [12,30) → mini-band 2 chấm căn giữa (biên ≥2px,
    -- KHÔNG BAO GIỜ đè bìa) · ≥30 → ladder 5→1 lớp với (spacing,safe) = (3,12)→(3,4)→(1,4).
    -- Tab8C gap lớn (≥94px) đi nhánh chuẩn → 5 lớp base (k=1) = y như trước đây.
    local function band_layers(avail)
        if avail < QSLView.DOT_FLOOR then
            return 0, 0, QSLView.DOT_BAND_D, QSLView.DOT_BAND_SPACING
        end
        if avail < QSLView.DOT_EMERG_MAX then
            local Ed = (QSLView.dot_dmin() >= 4) and QSLView.DOT_EMERG_D_EINK
                or QSLView.DOT_EMERG_D
            local es = QSLView.DOT_EMERG_SPACING
            local eh = Ed[1] + es + Ed[2]
            if avail >= eh + 2 then return #Ed, eh, Ed, es end
            return 0, 0, QSLView.DOT_BAND_D, QSLView.DOT_BAND_SPACING
        end
        local D = QSLView.dot_sizes()
        local ladder = {
            { QSLView.DOT_BAND_SPACING, QSLView.DOT_BAND_SAFE },
            { QSLView.DOT_BAND_SPACING, QSLView.DOT_SAFE_MIN },
            { QSLView.DOT_SPACING_MIN, QSLView.DOT_SAFE_MIN },
        }
        for n = #D, 1, -1 do
            for _, cfg in ipairs(ladder) do
                local h = 0
                for i = 1, n do h = h + D[i] end
                h = h + (n - 1) * cfg[1]
                if avail >= h + cfg[2] then return n, h, D, cfg[1] end
            end
        end
        return 0, 0, D, QSLView.DOT_BAND_SPACING
    end
    local x0 = ((mode == "qsl") and (L.right_x + QSLView.DOT_BAND_INSET)
        or QSLView.DOT_BAND_INSET)
    local x1 = (L.W or 1404) - (L.margin or 40)
    local diag_done = false
    local function emit_band(center, avail)
        local n_layers, band_h, D, spacing = band_layers(avail)
        if n_layers == 0 then return end
        if not diag_done then
            diag_done = true
            log_info(string.format(
                "qsl-dot diag: mode=%s avail=%d n=%d k=%.2f dmin=%d",
                tostring(mode), math.floor(avail + 0.5), n_layers,
                QSLView.dot_k(), QSLView.dot_dmin()))
        end
        local ycur = math.floor(center - band_h / 2)
        local lys = {}
        for k = 1, n_layers do
            local d = D[k]
            lys[k] = ycur + math.floor(d / 2)
            ycur = ycur + d + spacing
        end
        local xx = x0
        while xx <= x1 do
            for k = 1, n_layers do
                local dx = (k % 2 == 0) and QSLView.DOT_BAND_DX or 0
                if xx + dx <= x1 then
                    dots[#dots + 1] = {
                        cx = xx + dx, cy = lys[k],
                        d = D[k],
                        color = QSLView.DOT_BAND_C[k],
                    }
                end
            end
            xx = xx + QSLView.DOT_PITCH_X
        end
    end
    -- QSL13: uu tien toa do bia THAT. Tam moi dai = tam khoang trang giua mep
    -- duoi bia tren va mep tren bia duoi; do truc tiep khoang cach that.
    local live_ch = ch
    if not live_ch then
        local _, live_maybe = QSLView.get_filemanager()
        live_ch = live_maybe
    end
    local live_rows = QSLView.live_cover_rows(live_ch)
    if #live_rows >= 2 then
        for i = 1, #live_rows - 1 do
            local upper = live_rows[i]
            local lower = live_rows[i + 1]
            if lower.top > upper.bottom then
                emit_band((upper.bottom + lower.top) / 2, lower.top - upper.bottom)
            end
        end
        if #dots > 0 then
            table.sort(dots, function(a, b) return a.cy < b.cy end)
            L.dot_bands = dots
            L.dot_band_source = "live"
            return dots
        end
    end
    if not title_h then title_h = L.header_h or 0 end
    title_h = title_h + (QSLView.dot_row_offset or 0)
    if not ih then
        ih = math.floor(((L.H or 1872) - title_h - 60 - (1 + rows) * m) / rows)
    end
    if not iw then
        local cols = portrait and 3 or 4
        local avail_w = ((mode == "qsl") and L.right_w or L.W) or (L.W or 874)
        iw = math.floor((avail_w - (1 + cols) * m) / cols)
    end
    -- Khoang trang NHIN THAY giua 2 bia = item_margin + dem canh giua o
    -- (QSL9f: hop bia 2:3 canh giua o luoi -> dem = ih - box_h - 2*vien).
    local border = 2
    local max_w = math.max(8, iw - 2 * border)
    local max_h = math.max(8, ih - 2 * border)
    local box_h = math.floor(max_w * 3 / 2)
    if box_h > max_h then box_h = max_h end
    local visual_gap = m + math.max(0, ih - box_h - 2 * border)
    for i = 1, rows - 1 do
        -- Candidate A (handover 2.4): tam khoang trang hang i <-> i+1.
        local gap_cy = title_h + i * m + (i - 1) * ih + ih + m / 2
        emit_band(gap_cy, visual_gap)
    end
    table.sort(dots, function(a, b) return a.cy < b.cy end)
    L.dot_bands = dots
    L.dot_band_source = "formula"
    return dots
end

-- QSL13: chi RENDER L.dot_bands da precompute (tron qua paint_dot).
function QSLView.paint_row_dots(bb, scr, L, dotc)
    if not (bb and L and scr) then return end
    local mode = scr._view_mode or QSLView.view_mode or "qsl"
    if mode == "list" then return end
    local bands = L.dot_bands
    if bands == nil then
        bands = QSLView.grid_dot_bands(scr, L)
    end
    if not bands or #bands == 0 then return end
    local D0 = QSLView._deps
    local BB = D0 and D0.Blitbuffer
    for i = 1, #bands do
        local t = bands[i]
        local col = t.color
        if type(col) == "number" and BB and BB.Color8 then
            local ok, c8 = pcall(BB.Color8, col)
            -- QSL13 (05/12, crash Tab8C): KHONG so sanh ket qua Color voi nil
            -- bang toan tu bang nhau — tren LuaJIT, so sanh Color-cdata voi nil
            -- van goi __eq(color=nil) -> crash "blitbuffer.lua:601 attempt to
            -- index local 'color'"; truthiness (`if c8`) khong goi metamethod,
            -- an toan.
            if ok and c8 then col = c8 end
        end
        QSLView.paint_dot(bb, t.cx, t.cy, t.d, col)
    end
end

function QSLView.tap_guard(key, ms)
    local ok, T = pcall(require, "time")
    local now = (ok and T.now()) or (os.time() * 1000)
    QSLView._tap_last = QSLView._tap_last or {}
    local last = QSLView._tap_last[key]
    if last and (now - last) < (ms or 350) then return false end
    QSLView._tap_last[key] = now
    return true
end

-- QSL17c (06/12): guard chống tap-ma khi CHUYỂN mô-đun ô 3 — mỗi target chỉ
-- rebuild 1 lần/1.5s. Tap-ma Tab8C (2 tap/1 chạm) làm 2 rebuild chồng nhau:
-- màn cũ đóng + màn mới mở xen kẽ → ô 3 trắng (chỉ ảnh hưởng ô 3 vì ô lớn
-- không rebuild theo đường này).
function QSLView.switch_guard(mid, ms)
    local ok, T = pcall(require, "time")
    local now = (ok and T and type(T.now) == "function" and T.now())
        or (os.time() * 1000)
    QSLView._switch_last = QSLView._switch_last or {}
    local last = QSLView._switch_last[tostring(mid)]
    if last and (now - last) < (ms or 1500) then return false end
    QSLView._switch_last[tostring(mid)] = now
    return true
end

-- QSL11: mở menu KOReader (thay chỗ title bar bị header che).
function QSLView.open_menu()
    local fm = QSLView.get_filemanager()
    if fm and fm.menu and type(fm.menu.onShowMenu) == "function" then
        return pcall(fm.menu.onShowMenu, fm.menu)
    end
    return false
end

-- C3 (user chốt): home → về thư mục chính + mở trang chủ (QSL).
function QSLView.go_home()
    local fm, ch = QSLView.get_filemanager()
    local dir = nil
    local okfu, fu = pcall(require, "apps/filemanager/filemanagerutil")
    if okfu and fu and type(fu.getDefaultDir) == "function" then
        local okd, d = pcall(fu.getDefaultDir)
        if okd then dir = d end
    end
    if dir and ch and type(ch.changeToPath) == "function" then
        pcall(ch.changeToPath, ch, dir)
    end
    if QSLView.is_open() then
        return QSLView.apply_view_mode("qsl")
    end
    return QSLView.show()
end

QSLView.search_keyword = ""

-- ============================================================================
-- QSL15 (05/12): LỌC THẬT — trạng thái đọc + bộ sưu tập + file preset riêng.
-- Mọi hàm đọc dữ liệu bọc pcall: thiếu module/lỗi file → coi như "không lọc
-- được mục đó", KHÔNG giết màn/menu (quy tắc sắt của patch).
-- ============================================================================

-- File preset riêng, ngoài bundle (không bao giờ bị stage/giải nén đè).
function QSLView.filter_store()
    local okDS, DS = pcall(require, "datastorage")
    if not (okDS and DS) then return nil end
    local dir
    if type(DS.getSettingsDir) == "function" then
        local okd, d = pcall(DS.getSettingsDir, DS)
        if okd and d then dir = d end
    end
    if not dir and type(DS.getDataDir) == "function" then
        local okd, d = pcall(DS.getDataDir, DS)
        if okd and d then dir = d end
    end
    if not dir then return nil end
    local okLS, LuaSettings = pcall(require, "luasettings")
    if not (okLS and LuaSettings) then return nil end
    local oks, store = pcall(LuaSettings.open, LuaSettings,
        dir .. "/" .. QSLView.FILTER_FILE)
    if oks then return store end
    return nil
end

function QSLView.preset_key(idx)
    local p = QSLView.PRESETS[idx or QSLView.active_filter or 1]
    return p and p.key or "all"
end

function QSLView.load_filter_state()
    local idx = 1
    local store = QSLView.filter_store()
    if store then
        local oks, key = pcall(store.readSetting, store, "preset", "all")
        if oks and type(key) == "string" then
            for i = 1, #QSLView.PRESETS do
                if QSLView.PRESETS[i].key == key then idx = i; break end
            end
        end
    end
    QSLView.active_filter = idx
    QSLView._filter_loaded = true
    return idx
end

function QSLView.save_filter_state(idx)
    local store = QSLView.filter_store()
    if not store then return false end
    return pcall(function()
        store:saveSetting("preset", QSLView.preset_key(idx))
        if store.flush then store:flush() end
    end)
end

-- Trạng thái đọc của 1 file (sidecar qua BookList — cache sẵn của KOReader).
function QSLView.book_status(path)
    if type(path) ~= "string" or path == "" then return nil end
    local ok, BookList = pcall(require, "ui/widget/booklist")
    if not (ok and BookList and type(BookList.getBookStatus) == "function") then
        return nil
    end
    local oks, st = pcall(BookList.getBookStatus, path)
    if oks and type(st) == "string" then return st end
    return nil
end

-- ReadCollection: nạp lười; chỉ đọc collection.lua của người dùng.
function QSLView.read_collection()
    local ok, RC = pcall(require, "readcollection")
    if not (ok and RC) then return nil end
    if type(RC.coll) ~= "table" and type(RC.load) == "function" then
        pcall(RC.load, RC)
    end
    if type(RC.coll) ~= "table" then return nil end
    return RC
end

function QSLView.in_favorite(path)
    if type(path) ~= "string" or path == "" then return false end
    local RC = QSLView.read_collection()
    if not RC or type(RC.isFileInCollection) ~= "function" then return false end
    local ok, r = pcall(RC.isFileInCollection, RC, path,
        RC.default_collection_name or "favorites")
    return ok and r == true
end

function QSLView.in_any_collection(path)
    if type(path) ~= "string" or path == "" then return false end
    local RC = QSLView.read_collection()
    if not RC or type(RC.getCollectionsWithFile) ~= "function" then
        return false
    end
    local ok, colls = pcall(RC.getCollectionsWithFile, RC, path)
    return ok and type(colls) == "table" and next(colls) ~= nil
end

-- 1 cuốn sách có khớp preset không (path nil → false, trừ "Tất cả").
function QSLView.matches_preset(key, path)
    if not key or key == "all" then return true end
    if key == "reading" then return QSLView.book_status(path) == "reading" end
    if key == "new" then return QSLView.book_status(path) == "new" end
    if key == "complete" then return QSLView.book_status(path) == "complete" end
    if key == "favorite" then return QSLView.in_favorite(path) end
    if key == "collection" then return QSLView.in_any_collection(path) end
    return true
end

function QSLView.filter_active()
    return (QSLView.active_filter or 1) ~= 1
        or (QSLView.search_keyword or "") ~= ""
end

-- Ảnh chụp item_table ĐẦY ĐỦ của thư mục (chỉ lưu lần đầu; xoá khi đổi thư mục).
function QSLView.saved_items(ch)
    local s = ch._qsl_filter_saved
    if s then return s end
    local items = ch.item_table or {}
    if #items == 0 then return nil end
    s = { title = ch.title, page = ch.page or 1, items = {} }
    for i = 1, #items do s.items[i] = items[i] end
    ch._qsl_filter_saved = s
    return s
end

-- Lọc THẬT qua switchItemTable (cùng đường tìm kiếm QSL10 đang dùng):
--   · preset chỉ áp cho SÁCH; thư mục luôn giữ để còn điều hướng;
--   · keyword vẫn lọc TẤT CẢ mục (giữ hành vi tìm kiếm hiện có);
--   · preset + keyword = AND (yêu cầu QSL15).
function QSLView.apply_filters()
    local fm, ch = QSLView.get_filemanager()
    if not ch then return false end
    local t0 = os.clock()
    local kept, total
    local ok = pcall(function()
        if not QSLView.filter_active() then
            local s = ch._qsl_filter_saved
            ch._qsl_search_saved = nil
            if s then
                ch._qsl_filter_saved = nil
                ch:switchItemTable(s.title, s.items, s.page or 1)
            end
            return
        end
        local s = QSLView.saved_items(ch)
        if not s then
            log_warn("qsl-view: chưa có item_table để lọc")
            return
        end
        local key = QSLView.preset_key()
        local kw = (QSLView.search_keyword or ""):lower()
        local out = {}
        for i = 1, #s.items do
            local it = s.items[i]
            local keep = true
            -- is_file chỉ được FileChooser gắn cho file (filechooser.lua:173);
            -- thư mục/".." không có → luôn hiện (trừ khi keyword loại).
            local is_dir = type(it) ~= "table" or it.is_file ~= true
            if not is_dir then
                local path = it.path or it.file
                keep = QSLView.matches_preset(key, path)
            end
            if keep and kw ~= "" then
                local txt = ""
                if type(it) == "table" then
                    txt = tostring(it.text or it.text_orig or it.path or "")
                end
                keep = txt:lower():find(kw, 1, true) ~= nil
            end
            if keep then out[#out + 1] = it end
        end
        kept, total = #out, #s.items
        ch._qsl_search_saved = nil -- QSL15: dùng chung _qsl_filter_saved
        ch:switchItemTable(s.title or ch.title, out, 1)
    end)
    local D = QSLView._deps
    if D and D.UIManager and D.UIManager.setDirty and fm then
        pcall(D.UIManager.setDirty, D.UIManager, fm, "full")
    end
    if ok and kept then
        log_info(string.format("qsl-view: lọc %s — %d/%d mục (%.0fms)",
            tostring(QSLView.preset_key()), kept, total,
            (os.clock() - t0) * 1000))
    end
    return ok
end

-- Khi đổi thư mục: trả toàn bộ danh sách của thư mục mới + preset về "Tất cả".
function QSLView.clear_search_state()
    QSLView.search_keyword = ""
    QSLView.active_filter = 1
    local fm, ch = QSLView.get_filemanager()
    if ch then
        ch._qsl_search_saved = nil
        ch._qsl_filter_saved = nil
    end
    pcall(QSLView.save_filter_state, 1)
end

-- Tìm kiếm từ khoá (API cũ giữ nguyên; nay đi chung apply_filters → AND preset).
function QSLView.set_search(kw)
    QSLView.search_keyword = kw or ""
    local ok = QSLView.apply_filters()
    log_info("qsl-view: tìm kiếm '" .. tostring(kw) .. "'")
    return ok
end

-- Đổi preset lọc (tap dải trái) → lọc ngay + lưu file preset + vẽ lại.
function QSLView.set_filter(idx)
    idx = tonumber(idx) or 1
    if idx < 1 or idx > #QSLView.PRESETS then idx = 1 end
    QSLView.active_filter = idx
    QSLView.save_filter_state(idx)
    local ok = QSLView.apply_filters()
    local QSL = QSLView.getQSL()
    local scr = QSL and QSL._view
    if scr then
        scr._active_filter = idx
        local D = QSLView._deps
        if D and D.UIManager and D.UIManager.setDirty then
            pcall(D.UIManager.setDirty, D.UIManager, scr, "full")
        end
    end
    log_info("qsl-view: preset lọc = " .. tostring(QSLView.preset_key(idx)))
    return ok
end

-- Dải lọc nào chứa điểm chạm (thuần số — host-test gọi trực tiếp).
function QSLView.filter_row_at(L, x, y)
    if not (L and x and y) then return nil end
    if x < L.left_x or x > L.left_x + (L.left_w or 0) then return nil end
    if y < L.filter_y or y >= L.filter_y + (L.filter_h or 0) then return nil end
    local pitch = L.filter_pitch
    if not pitch or pitch <= 0 then return nil end
    local idx = math.floor((y - L.filter_y) / pitch) + 1
    if idx < 1 or idx > #QSLView.PRESETS then return nil end
    return idx
end

-- Ô tìm kiếm: bàn phím ảo INLINE trong overlay (InputDialog bị chìm dưới
-- overlay trên Tab8C → tap nút không tới). Keyboard là widget CON của overlay
-- nên tap đi qua cây widget (cơ chế đã chứng minh với nút header).
function QSLView.ensure_kb(scr)
    if scr._kb then return scr._kb end
    local okK, KB = pcall(require, "ui/widget/virtualkeyboard")
    if not (okK and KB and type(KB.new) == "function") then return nil end
    local adapter = {}
    function adapter:getText() return scr._search_text or "" end
    function adapter:setText(t)
        scr._search_text = t or ""
        QSLView.apply_search_text(scr, scr._search_text)
    end
    function adapter:addChars(ch)
        local t = (scr._search_text or "") .. tostring(ch)
        if t:find("\n", 1, true) then
            scr._search_text = (t:gsub("\n", ""))
            QSLView.apply_search_text(scr, scr._search_text)
            QSLView.set_kb_visible(scr, false)
        else
            scr._search_text = t
            QSLView.apply_search_text(scr, t)
        end
    end
    function adapter:delChar()
        scr._search_text = (scr._search_text or ""):sub(1, -2)
        QSLView.apply_search_text(scr, scr._search_text)
    end
    function adapter:clear()
        scr._search_text = ""
        QSLView.apply_search_text(scr, "")
    end
    function adapter:delWord() adapter:clear() end
    for _, m in ipairs({ "delToStartOfLine", "leftChar", "rightChar",
            "goToStartOfLine", "goToEndOfLine", "upLine", "downLine",
            "scrollUp", "scrollDown", "unfocus", "onTapTextBox",
            "onHoldTextBox", "onSwipeTextBox", "onCloseKeyboard" }) do
        adapter[m] = function() end
    end
    local kb
    local okn, err = pcall(function()
        kb = KB:new{ inputbox = adapter, keyboard_layer = 2 }
    end)
    if not okn then
        log_warn("qsl-view: tạo keyboard lỗi:", err)
        return nil
    end
    log_info("qsl-view: đã tạo keyboard inline")
    -- Keyboard tự đóng (Back/tap ngoài) → reset cờ để lưới nhận lại tap.
    local orig_close_widget = kb.onCloseWidget
    kb.onCloseWidget = function(self2, ...)
        if scr._kb == self2 then
            scr._kb = nil
            scr._kb_visible = false
        end
        if type(orig_close_widget) == "function" then
            return orig_close_widget(self2, ...)
        end
    end
    -- VirtualKeyboard là WINDOW riêng (setVisibility dùng UIManager:show) —
    -- neo xuống đáy màn, rộng bằng màn hình.
    local D = QSLView._deps
    if D and D.Screen and kb.dimen then
        kb.dimen.x = 0
        kb.dimen.y = D.Screen:getHeight() - (kb.dimen.h or 0)
    end
    scr._kb = kb
    scr._kb_adapter = adapter
    -- KHÔNG thêm vào cây overlay: là window riêng (UIManager:show).
    return kb
end

function QSLView.apply_search_text(scr, text)
    scr._search_text = text or ""
    QSLView.set_search(scr._search_text)
    local D = QSLView._deps
    if D and D.UIManager and D.UIManager.setDirty then
        pcall(D.UIManager.setDirty, D.UIManager, scr, "ui")
    end
end

function QSLView.set_kb_visible(scr, visible)
    if not scr then
        local QSL = QSLView.getQSL()
        scr = QSL and QSL._view
    end
    if not scr then
        log_warn("qsl-view: set_kb_visible không có scr")
        return false
    end
    if visible and not QSLView.ensure_kb(scr) then
        QSLView.say("Không mở được bàn phím")
        return false
    end
    scr._kb_visible = visible and true or false
    log_info("qsl-view: bàn phím tìm kiếm " .. (scr._kb_visible and "MỞ" or "ĐÓNG"))
    local D = QSLView._deps
    if D and D.UIManager then
        if scr._kb_visible then
            pcall(D.UIManager.show, D.UIManager, scr._kb)
        elseif scr._kb then
            pcall(D.UIManager.close, D.UIManager, scr._kb)
            scr._kb = nil
        end
        if D.UIManager.setDirty then
            pcall(D.UIManager.setDirty, D.UIManager, scr, "full")
        end
    end
    return true
end

-- Mo o tim kiem GIU overlay QSL lam la chan: InputDialog (co o nhap + nut Tim
-- san) hien PHIA TREN overlay. Moi tap thua bi overlay nuot phia duoi nen khong
-- con ro xuong luoi mo sach. Chi khi bam Tim moi loc luoi.
function QSLView.open_search()
    local QSL = QSLView.getQSL()
    local scr = QSL and QSL._view
    if scr and scr._search_opening then return true end
    log_info("qsl-view: mo o tim kiem")
    local D = QSLView._deps or QSLView.getDeps()
    local okID, InputDialog = pcall(require, "ui/widget/inputdialog")
    if not (okID and InputDialog and D and D.UIManager) then
        log_warn("qsl-view: thieu InputDialog/UIManager")
        QSLView.say("Không mở được ô tìm kiếm")
        return false
    end
    if scr then
        QSLView.search_keyword = scr._search_text or ""
        scr._search_opening = true
    end
    -- Hien dialog tre 0.5s: Tab8C gui tap 2 lan/1 cham — tap ma thu 2 toi
    -- khi dialog vua mo se bi onTapOutside dong ngay; de overlay (la chan)
    -- nuot not tap thua truoc roi moi hien dialog.
    pcall(D.UIManager.scheduleIn, D.UIManager, 0.5, function()
        if scr then scr._search_opening = nil end
        local dlg
        local okn, err = pcall(function()
            dlg = InputDialog:new{
                title = "Tìm sách",
                input = QSLView.search_keyword or "",
                input_hint = "Nhập tên sách, tác giả...",
                deny_keyboard_hiding = true,
                buttons = { {
                    { text = "Huỷ", id = "close", callback = function()
                        pcall(D.UIManager.close, D.UIManager, dlg)
                    end },
                    { text = "Tìm", is_enter_default = true, callback = function()
                        local txt = ""
                        if dlg and type(dlg.getInputText) == "function" then
                            local okt, t = pcall(dlg.getInputText, dlg)
                            if okt then txt = t or "" end
                        end
                        log_info("qsl-view: tim '" .. tostring(txt) .. "'")
                        pcall(D.UIManager.close, D.UIManager, dlg)
                        QSLView.search_keyword = txt
                        if scr then scr._search_text = txt end
                        pcall(QSLView.set_search, txt)
                        local D2 = QSLView._deps
                        if D2 and D2.UIManager and D2.UIManager.setDirty and scr then
                            pcall(D2.UIManager.setDirty, D2.UIManager, scr, "full")
                        end
                    end },
                } },
            }
            pcall(D.UIManager.show, D.UIManager, dlg)
            if dlg and type(dlg.onShowKeyboard) == "function" then
                pcall(dlg.onShowKeyboard, dlg)
            end
            log_info("qsl-view: dialog tim kiem da hien")
        end)
        if not okn then
            log_warn("qsl-view: mo o tim kiem loi:", err)
        end
    end)
    return true
end
--------------------------------------------------------------------------------
-- Phụ thuộc UI (toàn bộ pcall; thiếu → trả lỗi, màn không dựng).
--------------------------------------------------------------------------------
QSLView._deps = nil
function QSLView.getDeps()
    if QSLView._deps then return QSLView._deps end
    local function req(name)
        local ok, mod = pcall(require, name)
        if ok and mod ~= nil then return mod end
        return nil
    end
    local D = {}
    D.Geom = req("ui/geometry")
    D.GestureRange = req("ui/gesturerange")
    D.Device = req("device")
    D.Font = req("ui/font")
    D.UIManager = req("ui/uimanager")
    D.InfoMessage = req("ui/widget/infomessage")
    D.TextWidget = req("ui/widget/textwidget")
    D.Button = req("ui/widget/button")
    D.IconWidget = req("ui/widget/iconwidget")
    D.WidgetContainer = req("ui/widget/container/widgetcontainer")
    D.InputContainer = req("ui/widget/container/inputcontainer")
    local okbb, BB = pcall(require, "ffi/blitbuffer")
    if okbb and BB then D.Blitbuffer = BB end
    for _, k in ipairs({ "Geom", "GestureRange", "Device", "Font",
            "UIManager", "InfoMessage", "TextWidget", "Button",
            "WidgetContainer", "InputContainer" }) do
        if D[k] == nil then return nil, "thiếu phụ thuộc UI: " .. k end
    end
    if D.Device.screen == nil then return nil, "thiếu screen" end
    D.Screen = D.Device.screen
    QSLView._deps = D
    return D
end

--------------------------------------------------------------------------------
-- Lớp màn xem (con của InputContainer; phủ nửa trái, nửa phải trong suốt).
--------------------------------------------------------------------------------
QSLView._ScreenClass = nil
function QSLView.screen_class(D)
    if QSLView._ScreenClass then return QSLView._ScreenClass end
    local cls = D.InputContainer:extend{}
    function cls:init()
        local ok, Device = pcall(require, "device")
        if ok and Device and Device.input and Device.input.group
                and Device.input.group.Back then
            self.key_events = self.key_events or {}
            self.key_events.Close = { { Device.input.group.Back } }
        end
        if self._slot_geom then
            self.ges_events = self.ges_events or {}
            self.ges_events.QSLTapSlot = {
                D.GestureRange:new{ ges = "tap", range = self._slot_geom },
            }
        end
        self._alive = true
        QSLView.schedule_tick(self)
    end
    function cls:getSize()
        return self.dimen
    end
    -- Xoay máy: KOReader broadcast ScreenResize + SetDimensions; dựng lại màn
    -- theo W/H mới (hẹn 0.05s để không sửa _window_stack giữa lúc broadcast).
    function cls:onScreenResize(dimen)
        return QSLView.reflow(self, dimen)
    end
    function cls:onSetDimensions(dimen)
        return QSLView.reflow(self, dimen)
    end
    function cls:onCloseWidget()
        self._alive = false
        local QSLv = QSLView.getQSL()
        if QSLv and QSLv._view == self then QSLv._view = nil end
        -- QSL9: đóng panel → trả lưới sách full-screen (nếu màn này là chủ).
        pcall(QSLView.restore_book_area, self)
        local D2 = QSLView._deps
        if D2 and D2.UIManager then
            if self._tick_cb then
                pcall(D2.UIManager.unschedule, D2.UIManager, self._tick_cb)
                self._tick_cb = nil
            end
            if self._resize_cb then
                pcall(D2.UIManager.unschedule, D2.UIManager, self._resize_cb)
                self._resize_cb = nil
            end
        end
    end
    -- Vẽ: nền nửa trái + chấm + con (ô lớn vẽ qua nền tảng bên trong nó).
    function cls:paintTo(bb, x, y)
        self.dimen.x = x
        self.dimen.y = y
        local L = self._layout
        local white = (D.Blitbuffer and D.Blitbuffer.COLOR_WHITE) or 0xFF
        -- Color8 như white: truyền số vào paintRect sẽ ném lỗi (nuốt bởi pcall).
        local dotc = (D.Blitbuffer and D.Blitbuffer.Color8)
            and D.Blitbuffer.Color8(0x77) or 0x77
        local mode = self._view_mode or "qsl"
        if mode == "qsl" then
            pcall(bb.paintRect, bb, 0, 0, L.right_x, L.H, white)
            -- Ngăn chấm ngang (4x4, cách 10 — đủ thấy trên e-ink Tab8C).
            local function hdots(sy)
                if not sy then return end
                -- QSL12: hat TRON O4 (tam = goc + dot/2).
                local xx = L.left_x
                while xx <= L.left_x + L.left_w - L.dot do
                    QSLView.paint_dot(bb, xx + L.dot / 2, sy + 2 + L.dot / 2,
                        L.dot, dotc)
                    xx = xx + L.dot_gap
                end
            end
            hdots(L.sep1_y)
            hdots(L.sep2_y)
            -- Đường dọc chấm giữa 2 cột (toàn chiều cao nội dung).
            do
                -- QSL12: duong doc cham TRON O4 giua 2 cot.
                local yy = L.top
                while yy <= L.bottom - L.dot do
                    QSLView.paint_dot(bb, L.div_x + L.dot / 2, yy + L.dot / 2,
                        L.dot, dotc)
                    yy = yy + L.dot_gap
                end
            end
            -- Con: khối lọc + ô lớn (nền tảng) + nút ô nhỏ.
            -- QSL9: chữ lọc dàn đều 6 dải suốt khối — canh giữa DẢI DỌC,
            -- canh TRÁI theo lề lọc_pad_x (QSL9d, user 04/12).
            if self._filter then
                -- QSL15: dòng đang chọn = nền đậm + chữ trắng (wireframe "dòng chọn đảo màu").
                local active = self._active_filter or QSLView.active_filter or 1
                local Dbb = D.Blitbuffer
                local bandc = (Dbb and Dbb.Color8 and Dbb.Color8(0x22)) or 0x22
                local whitec = (Dbb and Dbb.COLOR_WHITE) or 0xFF
                for i, w in ipairs(self._filter) do
                    local tw, th = L.left_w, 28
                    if w.getSize then
                        local oksz, sz = pcall(w.getSize, w)
                        if oksz and type(sz) == "table" then
                            tw, th = sz.w or tw, sz.h or th
                        end
                    end
                    local band_y = L.filter_y + (i - 1) * L.filter_pitch
                    if i == active then
                        pcall(bb.paintRect, bb, L.left_x, band_y, L.left_w,
                            L.filter_pitch, bandc)
                    end
                    local ry = band_y + math.floor((L.filter_pitch - th) / 2)
                    local rx = L.left_x + (L.filter_pad_x or 12)
                    local old_fg = w.fgcolor
                    if i == active then w.fgcolor = whitec end
                    pcall(w.paintTo, w, bb, rx, ry)
                    w.fgcolor = old_fg
                end
            end
            if self._slot_widget then
                local okw, eww = pcall(self._slot_widget.paintTo, self._slot_widget,
                    bb, L.left_x, L.large_y)
                if not okw and not self._slot_paint_err then
                    -- Log 1 lần: pcall nuốt lỗi chính là lý do bug ô trắng 04/12.
                    self._slot_paint_err = true
                    log_warn("qsl-view: vẽ ô lớn lỗi:", eww)
                end
            end
            -- QSL17: ô 3 = ô mô-đun (mặc định Lịch) + nút icon góc phải-trên.
            if self._slot_widget_small then
                local okw, eww = pcall(self._slot_widget_small.paintTo,
                    self._slot_widget_small, bb, L.left_x, L.small_y)
                if not okw and not self._slot_small_paint_err then
                    self._slot_small_paint_err = true
                    log_warn("qsl-view: vẽ ô nhỏ lỗi:", eww)
                end
            end
            do
                -- Nút icon góc phải-trên ô 3 (không chữ): filter-44-light của
                -- mô-đun đang gán; thiếu icon → vẽ dấu "+" bằng rect.
                local c = QSLView.small_corner(L)
                if c then
                    local shown = false
                    local QSLp = QSLView.getQSL()
                    if QSLp and type(QSLp.paint_png) == "function" then
                        local st = QSLView.find_small_panel()
                        local pid = (st and st.id)
                            or (type(QSLp.get_assignment) == "function"
                                and QSLp.get_assignment("small") or nil)
                        if pid and type(QSLp.icon_path) == "function" then
                            local p = QSLp.icon_path(pid, "filter", 44, "light")
                            if p then
                                local okp, r = pcall(QSLp.paint_png,
                                    p, bb, c.x, c.y, c.s, c.s)
                                shown = okp and r and true or false
                            end
                        end
                    end
                    if not shown then
                        local t = 6
                        local bc = (D.Blitbuffer and D.Blitbuffer.COLOR_BLACK)
                            or 0x22
                        pcall(bb.paintRect, bb,
                            c.x, c.y + math.floor((c.s - t) / 2), c.s, t, bc)
                        pcall(bb.paintRect, bb,
                            c.x + math.floor((c.s - t) / 2), c.y, t, c.s, bc)
                    end
                end
            end
        end
        -- QSL10: dải chấm to-nhỏ phân cách các hàng sách (theo wireframe).
        QSLView.paint_row_dots(bb, self, L, dotc)
        -- QSL10: HEADER luôn vẽ (mọi chế độ) — đè TitleBar FM, chứa
        -- [Nhà] [Tìm nhanh…] [chuyển dàn] để nút luôn bấm được.
        QSLView.paint_header(bb, self, L, white)
        -- QSL18: nút xoay 4 chiều — vẽ SAU CÙNG để nổi trên hết (icon đứng).
        QSLView.paint_ns_spike(bb, self, L, D)
        QSLView.paint_rot_button(bb, L, D)
        -- QSL10: bàn phím tìm kiếm inline (widget con — tap đi qua cây widget).
        if self._kb_visible and self._kb and false then
            local kw, kh = L.W, 400
            local oks, sz = pcall(self._kb.getSize, self._kb)
            if oks and type(sz) == "table" then
                kw, kh = sz.w or kw, sz.h or kh
            end
            log_info("qsl-view: paint kb visible kh=" .. tostring(kh))
            local okp, perr = pcall(self._kb.paintTo, self._kb, bb, 0, L.H - kh)
            if not okp and not self._kb_paint_err then
                self._kb_paint_err = true
                log_warn("qsl-view: vẽ bàn phím lỗi:", perr)
            end
        end
    end
    -- QSL9: gesture ở vùng sách (x >= right_x) → chuyển xuống FileManager.
    -- LƯU Ý: `onGesture` nhận thẳng bảng ges (KHÔNG phải Event) — phải bọc lại
    -- Event("Gesture", ges) rồi mới gọi handleEvent, không thì FileManager nhận
    -- một bảng không có .handler → không làm gì (bug thấy trên Tab8C 04/12).
    local function forward_gesture(widget, ges)
        if not (widget and type(widget.handleEvent) == "function") then
            return false
        end
        local okE, Event = pcall(require, "ui/event")
        if okE and Event and Event.new then
            local ok, handled = pcall(widget.handleEvent, widget,
                Event:new("Gesture", ges))
            if ok and handled then return true end
        end
        -- Dự phòng host/test: gọi thẳng onGesture (không qua cây con).
        if type(widget.onGesture) == "function" then
            local ok2, handled2 = pcall(widget.onGesture, widget, ges)
            if ok2 and handled2 then return true end
        end
        return false
    end

    function cls:onGesture(ges)
        local L = self._layout
        local pos = ges and ges.pos
        local base = D.InputContainer.onGesture
        -- QSL13: header icon ha xuong day dai + hit-test theo cot full chieu cao.
        -- Tap hut o che do QSL se NUOT (return true), khong forward xuong FM de tranh
        -- vo tinh mo menu chinh trong vung DTAP_ZONE_MENU (1/8 man hinh tren).
        local mode = self._view_mode or QSLView.view_mode or "qsl"
        -- QSL18: nút xoay góc dưới-phải — ƯU TIÊN trước mọi vùng khác
        -- (kể cả vùng sách ở chế độ grid/list phủ toàn màn).
        if L and pos and pos.x and pos.y
                and QSLView.rot_button_hit(L, pos.x, pos.y) then
            log_info("qsl-view: tap nút xoay")
            if QSLView.tap_guard("rotate") then
                pcall(QSLView.cycle_rotation)
            end
            return true
        end
        -- QSL19 (bằng chứng log Samsung 06/12: icon vẽ ở iy=170..234 nhưng
        -- hit-zone chỉ tới header_h=190 → nửa dưới icon rò xuống mở sách,
        -- user phải bấm chếch lên trên mới trúng). Hit theo ĐÁY ICON.
        if L and pos and pos.x and pos.y and pos.x >= L.right_x
                and pos.y <= (L.icon_y or 0) + (L.icon_size or 0)
                    + (QSLView.HEADER_HIT_PAD or 8) then
            local sz = L.icon_size or 0
            local pad = QSLView.HEADER_HIT_PAD or 8
            local function hit(bx)
                return pos.x >= bx - pad and pos.x <= bx + sz + pad
                    and pos.y >= 0
                    and pos.y <= (L.icon_y or 0) + sz + pad
            end
            if hit(L.menu_x) then
                log_info("qsl-view: tap icon menu")
                if QSLView.tap_guard("menu") then QSLView.open_menu() end
                return true
            end
            if hit(L.home_x) then
                log_info("qsl-view: tap icon home")
                if QSLView.tap_guard("home") then QSLView.go_home() end
                return true
            end
            if hit(L.search_x) then
                log_info("qsl-view: tap icon search")
                if QSLView.tap_guard("search") then QSLView.open_search() end
                return true
            end
            if hit(L.mode_x) then
                log_info("qsl-view: tap icon mode")
                if QSLView.tap_guard("mode") then QSLView.cycle_view_mode() end
                return true
            end
            -- QSL14: miss GAN cum icon (slip tay) -> NUOT moi che do
            -- (tranh mo menu oan, khieu nai QSL13#1); miss XA cum icon
            -- (vung tieu de) -> forward xuong FM giu hanh vi stock
            -- (tap top mo menu, yeu cau QSL14#2).
            if pos.x >= (L.menu_x or 0) - pad then return true end
            if forward_gesture(self._fm, ges) then return true end
            return false
        end
        -- QSL10: bàn phím tìm kiếm đang mở → không forward xuống lưới
        -- (không thì tap quanh bàn phím sẽ mở sách).
        if self._kb_visible then
            if base then return base(self, ges) end
            return true
        end
        -- QSL10: chế độ grid/list → overlay chỉ vẽ header; phần còn lại của FM
        -- (full-width) nhận gesture — kể cả nửa trái.
        if L and (self._view_mode or "qsl") ~= "qsl" then
            if forward_gesture(self._fm, ges) then return true end
            if forward_gesture(self._chooser, ges) then return true end
            return false
        end
        -- QSL15: chạm dải LỌC 6 dòng (cột trái) → đổi preset lọc thật + vẽ lại.
        -- Chỉ ở chế độ QSL (grid/list overlay không vẽ cột trái).
        if L and pos and pos.x and pos.y then
            local frow = QSLView.filter_row_at(L, pos.x, pos.y)
            if frow then
                log_info("qsl-view: tap dải lọc dòng " .. tostring(frow))
                if QSLView.tap_guard("filter") then
                    pcall(QSLView.set_filter, frow)
                end
                return true
            end
        end
        -- QSL17: nút icon góc phải-trên ô 3 → mở danh sách đổi mô-đun ô nhỏ.
        -- Tap trong ô 3 → chuyển cho module ô nhỏ (như onQSLTapSlot ô lớn).
        -- Chỉ ở chế độ QSL (grid/list overlay không vẽ cột trái).
        if L and pos and pos.x and pos.y
                and (self._view_mode or "qsl") == "qsl" then
            if QSLView.small_corner_hit(L, pos.x, pos.y) then
                log_info("qsl-view: tap nút góc ô nhỏ")
                if QSLView.tap_guard("corner") then
                    pcall(QSLView.open_module_chooser, "small")
                end
                return true
            end
            if pos.x >= L.left_x and pos.x <= L.left_x + (L.left_w or 0)
                    and pos.y >= L.small_y
                    and pos.y <= L.small_y + (L.small_h or 0) then
                local st = QSLView.find_small_panel()
                local QP = QSLView.getQSL()
                if st and QP then
                    -- QSL19: tap-ma 2 lần vào ghi chú mở 2 hộp chồng (hộp sau
                    -- lưu xong hộp trước hiện lại → user tưởng "không đóng").
                    -- Guard 1.5s; vẫn nuốt tap để không rò xuống FM.
                    if QSLView.tap_guard("snote", 1500) then
                        QP.call(st, "onTap", st.ctx,
                            pos.x - L.left_x, pos.y - L.small_y)
                        pcall(QP.flush_deferred, QP)
                        pcall(QP.flush, QP)
                        local D2 = QSLView._deps
                        if D2 and D2.UIManager and D2.UIManager.setDirty then
                            pcall(D2.UIManager.setDirty, D2.UIManager, self, "ui")
                        end
                    end
                    return true
                end
                -- Ô nhỏ lỗi/trống: rò xuống FM như hành vi cột trái cũ.
            end
        end
        if L and pos and pos.x and pos.x >= L.right_x then
            -- Vùng sách (phải): mở sách / lật trang / chạm bìa do FM xử lý.
            -- QSL18b: chụp chiều trang chủ TRƯỚC khi forward (mở sách xong
            -- reader có thể áp chiều sách — onShowingReader lúc đó đã muộn).
            pcall(function()
                local m = QSLView.cur_rotation()
                if type(m) == "number" then QSLView._rot_at_open = m end
            end)
            -- QSL19 (bằng chứng Samsung 06/12: tap trúng zone cũ full-screen
            -- khi offset nil): overlay sống mà offset mất → tự dựng lại vùng
            -- sách thay vì forward mù (mở sách oan). Vẫn nuốt tap.
            local fmH, chH = QSLView.get_filemanager()
            if chH and chH._qsl_offset_x == nil then
                log_info("qsl-view: offset mất → dựng lại vùng sách")
                if not QSLView.set_book_area(self, L) then
                    return true
                end
            end
            if forward_gesture(self._fm, ges) then return true end
            if forward_gesture(self._chooser, ges) then return true end
            return false
        end
        -- QSL14: tap khong trung gi (cot trai...) -> forward xuong FM thay vi
        -- base() lam mat: vung top mo menu stock; vung khac FM tu loai
        -- (item sach o vung phai, ngoai item). Luu y: `mode`/`pad` da khai o
        -- nhanh header; tinh lai o day de tranh pham vi.
        if forward_gesture(self._fm, ges) then return true end
        if forward_gesture(self._chooser, ges) then return true end
        if base then return base(self, ges) end
    end
    function cls:onQSLTapSlot(_, ges)
        local L = self._layout
        local gx = ges and ges.pos and ges.pos.x or -1
        local gy = ges and ges.pos and ges.pos.y or -1
        local rx, ry = gx - L.left_x, gy - L.large_y
        if rx < 0 or ry < 0 or rx > L.left_w or ry > L.large_h then
            return false
        end
        local st = QSLView.find_large_panel()
        local QSL = QSLView.getQSL()
        if not st or not QSL then
            QSLView.say("Mô-đun gặp lỗi")
            return true
        end
        QSL.call(st, "onTap", st.ctx, rx, ry)
        pcall(QSL.flush_deferred, QSL)
        pcall(QSL.flush, QSL)
        local D2 = QSLView._deps
        if D2 and D2.UIManager and D2.UIManager.setDirty then
            pcall(D2.UIManager.setDirty, D2.UIManager, self, "ui")
        end
        return true
    end
    -- QSL14: mo sach -> dong overlay (khong de de len trang doc; loi that
    -- Tab8C: overlay van mo tren Reader, thoat sach la loi). Broadcast toi
    -- MOI widget nen khong return true (de FM/Menu cung nhan).
    -- Thoat sach -> ReaderUI.onClose (boc lazy) hen mo lai trang chu QSL.
    function cls:onShowingReader()
        QSLView._return_after_read = true
        -- QSL18: nhớ chiều hiện tại để thoát sách khôi phục đúng chiều đó.
        -- QSL18b: ưu tiên chiều đã chụp lúc chạm mở sách (chính xác là chiều
        -- trang chủ; cur lúc này có thể đã bị doc rotation đè khi init).
        local home_rot = QSLView._rot_at_open
        QSLView._rot_at_open = nil
        pcall(function()
            local m = (type(home_rot) == "number") and home_rot
                or QSLView.cur_rotation()
            if type(m) == "number" then QSLView._rot_before_read = m end
        end)
        -- QSL18b: sách CHƯA lưu chiều riêng → theo chiều trang chủ (hẹn 0.3s
        -- để ReaderView áp xong chiều mặc định rồi mình mới chỉnh — thứ tự
        -- mở sách ai trước ai sau phải kiểm trên máy, hẹn là chắc ăn).
        -- Sách đã lưu chiều → không đụng (user chốt tôn trọng chiều sách).
        if type(home_rot) == "number" then
            local D3b = QSLView._deps
            if D3b and D3b.UIManager and D3b.UIManager.scheduleIn then
                pcall(D3b.UIManager.scheduleIn, D3b.UIManager, 0.3, function()
                    pcall(function()
                        if not QSLView.doc_has_saved_rotation()
                                and QSLView.cur_rotation() ~= home_rot then
                            QSLView.emit_rotation(home_rot)
                            log_info("qsl-view: sách theo chiều trang chủ "
                                .. tostring(home_rot))
                        end
                    end)
                end)
            end
        end
        local okR, RI = pcall(require, "apps/reader/readerui")
        if okR and RI and type(RI.onClose) == "function"
                and not RI._qsl_close_wrapped then
            RI._qsl_close_wrapped = true
            local orig_close = RI.onClose
            RI.onClose = function(self2, ...)
                local r = orig_close(self2, ...)
                local was_qsl = QSLView._return_after_read
                QSLView._return_after_read = nil
                -- QSL18: khôi phục chiều trước khi mở sách (chỉ khi khác
                -- chiều hiện tại), đi cùng đường SetRotationMode như nút xoay.
                local want = QSLView._rot_before_read
                QSLView._rot_before_read = nil
                if was_qsl and type(want) == "number" then
                    pcall(function()
                        if QSLView.cur_rotation() ~= want then
                            QSLView.emit_rotation(want)
                            log_info("qsl-view: trả chiều "
                                .. tostring(want) .. " sau khi đọc")
                        end
                    end)
                end
                local D3 = QSLView._deps
                if D3 and D3.UIManager and D3.UIManager.scheduleIn then
                    pcall(D3.UIManager.scheduleIn, D3.UIManager, 0.3, function()
                        if not QSLView.is_open() then
                            pcall(QSLView.show)
                        end
                    end)
                end
                return r
            end
        end
        local D2 = QSLView._deps
        if D2 and D2.UIManager then
            pcall(D2.UIManager.close, D2.UIManager, self)
        end
    end
    cls.onSetupShowReader = cls.onShowingReader
    function cls:onClose()
        -- QSL10: Back khi bàn phím tìm kiếm mở → chỉ ẩn bàn phím.
        if self._kb_visible then
            QSLView.set_kb_visible(self, false)
            return true
        end
        local D2 = QSLView._deps
        if D2 and D2.UIManager then
            pcall(D2.UIManager.close, D2.UIManager, self)
        end
    end
    QSLView._ScreenClass = cls
    return cls
end

--------------------------------------------------------------------------------
-- Nhịp 1 phút: cập nhật đồng hồ + tải lại thời tiết khi cache cũ (QSL7).
--------------------------------------------------------------------------------
function QSLView.schedule_tick(scr)
    local D = QSLView._deps
    if not D or not D.UIManager or not scr._alive then return end
    if scr._tick_cb then
        pcall(D.UIManager.unschedule, D.UIManager, scr._tick_cb)
    end
    local delay
    if not scr._ticked then
        scr._ticked = true
        delay = 1 -- lần đầu: 1s sau khi mở (đã vẽ xong) → tải thời tiết
    else
        delay = 60 - (tonumber(os.date("%S")) or 0)
        if delay < 1 then delay = 1 end
    end
    scr._tick_cb = function()
        scr._tick_cb = nil
        if not scr._alive then return end
        local QSL = QSLView.getQSL()
        local st = QSLView.find_large_panel()
        if QSL and st then
            pcall(QSL.call, st, "onTick", st.ctx, os.time())
            pcall(QSL.flush_deferred, QSL)
            -- Ép flush vượt cửa sổ gom 250ms: invalidate vừa xảy ra trong cb
            -- (fetch blocking xong) nên flush ngay sẽ bị bỏ → quên vẽ lại.
            pcall(QSL.flush, QSL._now_ms() + (QSL.INVALIDATE_MS or 250) + 10)
            if D.UIManager.setDirty then
                pcall(D.UIManager.setDirty, D.UIManager, scr, "ui")
            end
        end
        QSLView.schedule_tick(scr)
    end
    pcall(D.UIManager.scheduleIn, D.UIManager, delay, scr._tick_cb)
end

--------------------------------------------------------------------------------
-- Xoay máy: dựng lại màn theo W/H mới (hẹn 0.05s ngoài lúc broadcast).
--------------------------------------------------------------------------------
function QSLView.reflow(scr, dimen)
    -- QSL18: bọc thân reflow chống crash đường xoay — lỗi → log + false.
    local ok, res = pcall(function()
        local D = QSLView._deps
        if not D or not D.UIManager then return false end
        local W = (dimen and dimen.w) or D.Screen:getWidth()
        local H = (dimen and dimen.h) or D.Screen:getHeight()
        if scr._resize_cb then
            pcall(D.UIManager.unschedule, D.UIManager, scr._resize_cb)
            scr._resize_cb = nil
        end
        scr._resize_cb = function()
            scr._resize_cb = nil
            if not scr._alive then return end
            local okb, newscr = pcall(QSLView.build, W, H)
            if not (okb and newscr) then
                log_warn("qsl-view: không dựng lại được sau khi xoay")
                return
            end
            pcall(D.UIManager.close, D.UIManager, scr)
            pcall(D.UIManager.show, D.UIManager, newscr)
            if D.UIManager.setDirty then
                pcall(D.UIManager.setDirty, D.UIManager, "all", "full")
            end
            log_info("qsl-view: xoay → dựng lại " .. tostring(W) .. "x" .. tostring(H))
        end
        pcall(D.UIManager.scheduleIn, D.UIManager, 0.05, scr._resize_cb)
        return true
    end)
    if not ok then
        log_warn("qsl-view: reflow lỗi:", res)
        return false
    end
    return res
end

function QSLView.say(text)
    local ok, UI = pcall(require, "ui/uimanager")
    local ok2, IM = pcall(require, "ui/widget/infomessage")
    if ok and ok2 and UI and IM then
        pcall(UI.show, UI, IM:new{ text = text })
    end
end

-- QSL17 (06/12): menu "Thêm" trong tab ▶ (vlcplayer) — bật/tắt tính năng ô 3.
-- Liệt kê radio các mô-đun dùng được cho ô nhỏ (✓ = đang gán); chọn → gán +
-- dựng lại màn. LITE không có tab vlcplayer → orphan rớt về tools theo hint
-- (đúng pattern fallback của VLC: sorting_hint="tools").
function QSLView.build_them_items()
    local items = {}
    local QSL = QSLView.getQSL()
    if not (QSL and type(QSL.list_panels) == "function") then return items end
    local ok, list = pcall(QSL.list_panels, "small")
    if not (ok and type(list) == "table") then return items end
    local cur = QSL.get_assignment("small")
    for _, m in ipairs(list) do
        if type(m) == "table" and m.id and m.name then
            local mid, mname = m.id, tostring(m.name)
            items[#items + 1] = {
                text = mname .. ((m.id == cur) and "  ✓" or ""),
                callback = function()
                    -- QSL17c: tap-ma → 2 callback cùng target chồng nhau =
                    -- ô 3 trắng. Target vừa chuyển trong 1.5s → bỏ qua.
                    if not QSLView.switch_guard(mid, 1500) then return end
                    pcall(QSL.set_assignment, "small", mid)
                    local QSLv = QSLView.getQSL()
                    local scr = QSLv and QSLv._view
                    local D = QSLView._deps
                    if scr and D and D.UIManager then
                        pcall(D.UIManager.close, D.UIManager, scr)
                        pcall(D.UIManager.scheduleIn, D.UIManager, 0.2,
                            function() pcall(QSLView.show) end)
                    end
                end,
            }
        end
    end
    return items
end

function QSLView.them_menu_item()
    return {
        text = "Thêm",
        sorting_hint = "tools",
        sub_item_table_func = function()
            return QSLView.build_them_items()
        end,
    }
end

--------------------------------------------------------------------------------
-- QSL16: "Đổi mô-đun" — chọn mô-đun khác cho ô lớn (Lịch / Đồng hồ / …).
-- Gán lưu qua nền tảng (QSL.set_assignment → store riêng, ngoài bundle) rồi
-- dựng lại màn. Lịch là 1 mô-đun thay được — chủ dự án chốt 05/12.
--------------------------------------------------------------------------------
function QSLView.open_module_chooser(slot)
    slot = (slot == "small") and "small" or "large"
    local title = (slot == "small") and "Đổi mô-đun ô nhỏ" or "Đổi mô-đun ô lớn"
    -- Mọi lỗi ở đây KHÔNG được giết app (callback nút chạy ngoài pcall của UIManager).
    local ok, res = pcall(function()
    local QSL = QSLView.getQSL()
    local D = QSLView._deps
    if not (QSL and type(QSL.list_panels) == "function" and D and D.UIManager) then
        QSLView.say("Nền tảng ô chưa sẵn sàng")
        return false
    end
    local okBD, ButtonDialog = pcall(require, "ui/widget/buttondialog")
    if not (okBD and ButtonDialog) then
        QSLView.say("Không mở được danh sách mô-đun")
        return false
    end
    local list = QSL.list_panels(slot)
    if #list == 0 then
        QSLView.say("Không có mô-đun nào")
        return false
    end
    local cur = QSL.get_assignment(slot)
    -- QSL17c: chống mở chồng — tap nhanh 2 lần khi dialog chưa hiện → hẹn 1 lần.
    QSLView._chooser_pending = QSLView._chooser_pending or {}
    if QSLView._chooser_pending[slot] then return true end
    local rows, row = {}, {}
    local dlg
    for _i, m in ipairs(list) do
        -- Bẫy closure Lua: m dùng chung cho mọi vòng lặp → phải copy ra local,
        -- không thì mọi nút đều gán mô-đun CUỐI danh sách (bẫy Tab8C 06/12).
        local mid, mname = m.id, tostring(m.name)
        local mark = (m.id == cur) and "  ✓" or ""
        row[#row + 1] = { text = mname .. mark, callback = function()
            -- QSL17c: guard chống double-rebuild cùng target (tap-ma).
            if not QSLView.switch_guard(mid, 1500) then
                if dlg then pcall(D.UIManager.close, D.UIManager, dlg) end
                return
            end
            if dlg then pcall(D.UIManager.close, D.UIManager, dlg) end
            pcall(QSL.set_assignment, slot, mid)
            local QSLv = QSLView.getQSL()
            local scr = QSLv and QSLv._view
            if scr then pcall(D.UIManager.close, D.UIManager, scr) end
            pcall(D.UIManager.scheduleIn, D.UIManager, 0.2, function()
                pcall(QSLView.show)
            end)
        end }
        if #row == 2 then rows[#rows + 1] = row; row = {} end
    end
    if #row > 0 then rows[#rows + 1] = row end
    local okn = pcall(function()
        dlg = ButtonDialog:new{ title = title, buttons = rows }
    end)
    if not okn or not dlg then
        if QSLView._chooser_pending then QSLView._chooser_pending[slot] = nil end
        return false
    end
    -- QSL17c (06/12): hiện dialog trễ 0.5s — Tab8C gửi tap 2 lần/1 chạm,
    -- tap-ma thứ 2 tới khi dialog vừa mở sẽ bị onTapOutside đóng ngay nên
    -- user thấy "lúc hiện lúc không". Để overlay (là chân) nuốt nốt tap
    -- thừa trước rồi mới hiện (pattern QSL14 search InputDialog).
    QSLView._chooser_pending[slot] = true
    pcall(D.UIManager.scheduleIn, D.UIManager, 0.5, function()
        QSLView._chooser_pending[slot] = nil
        pcall(D.UIManager.show, D.UIManager, dlg)
    end)
    log_info("qsl-view: mở danh sách mô-đun " .. tostring(slot)
        .. " (" .. #list .. ")")
    return true
end)
    if not ok then
        log_warn("qsl-view: mở danh sách mô-đun lỗi: " .. tostring(res))
        QSLView.say("Không mở được danh sách mô-đun")
        return false
    end
    return res
end

--------------------------------------------------------------------------------
-- Dựng màn (device-object; lỗi → nil + lý do, không throw).
--------------------------------------------------------------------------------
function QSLView.build(W, H)
    local D, derr = QSLView.getDeps()
    if not D then return nil, derr end
    W = W or D.Screen:getWidth()
    H = H or D.Screen:getHeight()
    local L = QSLView.layout(W, H)
    -- QSL15: nạp preset đã lưu (file riêng ngoài bundle) 1 lần/phiên — TRƯỚC
    -- khi tạo màn để _active_filter/dòng đảo màu đúng ngay từ khung đầu.
    if not QSLView._filter_loaded then pcall(QSLView.load_filter_state) end
    -- QSL10: header cao đúng bằng TitleBar thật của FM nếu đọc được.
    do
        local fm0 = QSLView.get_filemanager()
        local tb = fm0 and fm0.title_bar
        if tb and type(tb.getHeight) == "function" then
            local okh, th = pcall(tb.getHeight, tb)
            if okh and type(th) == "number" and th > 20 then QSLView.layout_header(L, th) end
        end
    end
    local QSL = QSLView.getQSL()
    if not QSL then return nil, "thiếu nền tảng QSL (2-10 chưa chạy?)" end

    -- Ô lớn: DUY NHẤT qua nền tảng (open_slot mặc định → không nêu tên mô-đun).
    -- geo động: khối 1/3 — dọc 400x576, ngang 540x420 (QSL7/QSL9).
    local slot_widget = nil
    local okb, w_or_err = pcall(QSL.build_slot, "large", nil,
        { w = L.left_w, h = L.large_h })
    if okb and w_or_err then slot_widget = w_or_err end

    -- Khối lọc placeholder: 6 dòng tĩnh (KHÔNG lọc thật — bước sau).
    local filter = {}
    local okf = pcall(function()
        local face = D.Font:getFace("smallinfofont", 20)
        for i = 1, #QSLView.FILTER_ROWS do
            filter[i] = D.TextWidget:new{
                text = QSLView.FILTER_ROWS[i], face = face,
            }
        end
    end)
    if not okf then filter = nil end

    -- QSL17 (06/12): di trú gán ô 1 lần (máy QSL16 đang large=lich) rồi mới
    -- dựng 2 ô: ô 2 (large) = thời tiết, ô 3 (small) = ô mô-đun (mặc định Lịch).
    pcall(QSLView.migrate_assignments)

    -- Ô nhỏ: ô mô-đun thay được (mặc định Lịch) — nút Đổi mô-đun cũ đã bỏ;
    -- đổi ô 3 bằng nút icon góc phải-trên ô hoặc menu ▶ > Thêm.
    local slot_small_widget = nil
    local oks, w_or_err = pcall(QSL.build_slot, "small", nil,
        { w = L.left_w, h = L.small_h })
    if oks and w_or_err then slot_small_widget = w_or_err end
    if not oks then
        log_warn("qsl-view: không dựng được ô nhỏ:", w_or_err)
    end

    -- QSL11 (05/12): HEADER icon tối giản — Menu/Nhà/Tìm/kiểu xem (icon-only).
    local icons = { mode = {} }
    local function mkicon(name)
        local ic
        if D.IconWidget then
            pcall(function()
                ic = D.IconWidget:new{
                    icon = name, width = L.icon_size, height = L.icon_size,
                }
            end)
        end
        return ic
    end
    icons.menu = mkicon("appbar.menu")
    icons.home = mkicon("home")
    icons.search = mkicon("appbar.search")
    icons.mode.qsl = mkicon("appbar.pageview")
    icons.mode.grid = mkicon("appbar.filebrowser")
    icons.mode.list = mkicon("appbar.navigation")

    local SClass = QSLView.screen_class(D)
    local scr = SClass:new{
        dimen = D.Geom:new{ x = 0, y = 0, w = W, h = H },
        _layout = L,
        _slot_geom = D.Geom:new{
            x = L.left_x, y = L.large_y, w = L.left_w, h = L.large_h },
        _slot_widget = slot_widget,
        _slot_geom_small = D.Geom:new{
            x = L.left_x, y = L.small_y, w = L.left_w, h = L.small_h },
        _slot_widget_small = slot_small_widget,
        _filter = filter,
        _active_filter = QSLView.active_filter or 1,
        _icons = icons,
        _view_mode = QSLView.view_mode or "qsl",
        _search_text = QSLView.search_keyword or "",
    }
    -- setDirty chỉ nhận widget top-level → nền tảng dùng QSL._view khi flush.
    QSL._view = scr
    -- QSL15: lọc TRƯỚC khi ép dimen lưới (switchItemTable → updateItems dùng dimen chuẩn).
    if QSLView.filter_active() then pcall(QSLView.apply_filters) end
    -- QSL9: dồn lưới sách vào vùng phải (874px dọc) → 3 cột × 3 hàng = 9 bìa.
    pcall(QSLView.set_book_area, scr, L)
    -- QSL12: precompute dải chấm tròn (đọc ch.nb_rows trước khi vẽ).
    pcall(QSLView.grid_dot_bands, scr, L)
    -- Con (để framework lan sự kiện + giải phóng): nền trong suốt vùng phải.
    if slot_widget then table.insert(scr, slot_widget) end
    if slot_small_widget then table.insert(scr, slot_small_widget) end
    if filter then
        for i = 1, #filter do table.insert(scr, filter[i]) end
    end
    -- QSL10: nếu đang ở chế độ grid/list (mở lại app) → áp lại đúng dàn trang.
    if (QSLView.view_mode or "qsl") ~= "qsl" then
        pcall(QSLView.apply_view_mode, QSLView.view_mode)
    end
    return scr
end

function QSLView.show()
    if QSLView.is_open() then return true end
    local ok, scr_or_err = pcall(QSLView.build)
    if ok and scr_or_err then
        local D = QSLView._deps
        pcall(D.UIManager.show, D.UIManager, scr_or_err)
        log_info("qsl-view: mở Quản lý sách")
        return true
    end
    log_warn("qsl-view: không dựng được màn:", scr_or_err)
    QSLView.say("Không mở được Quản lý sách")
    return false
end

-- QSL14: dong overlay (mo sach -> ve lai khi thoat sach). onCloseWidget lo
-- restore_book_area + QSL._view = nil.
function QSLView.close()
    local QSL = QSLView.getQSL()
    local scr = QSL and QSL._view
    if not (scr and scr._alive) then return false end
    local D = QSLView._deps
    if D and D.UIManager then
        pcall(D.UIManager.close, D.UIManager, scr)
    end
    return true
end

--------------------------------------------------------------------------------
-- Menu Cài đặt (tab bánh răng): Thời tiết — thành phố / đơn vị / tần suất.
-- Không dùng dialog lồng (ButtonDialog từng crash trên Tab8C): radio menu chuẩn.
--------------------------------------------------------------------------------
function QSLView.weather_menu_item()
    local QSL = QSLView.getQSL()
    if not QSL or type(QSL.open_store) ~= "function" then return nil end
    local store = QSL.open_store("dongho")
    local function read(key, default)
        local ok, v = pcall(store.readSetting, store, key, default)
        if ok then return v end
        return default
    end
    local function apply(k, v)
        -- KHÔNG chạy HTTP/flush trong callback menu (chặn UI ~3s, dễ sinh lỗi
        -- khi menu đang vẽ): chỉ lưu + reload (queue fetch), hẹn flush sau 0.2s.
        pcall(function()
            store:saveSetting(k, v)
            if store.flush then store:flush() end
        end)
        local st = QSLView.find_large_panel()
        if not (st and QSL.call) then return end
        pcall(QSL.call, st, "reload", st.ctx, { [k] = v })
        local D = QSLView._deps
        if not (D and D.UIManager and D.UIManager.scheduleIn) then return end
        pcall(D.UIManager.scheduleIn, D.UIManager, 0.2, function()
            pcall(QSL.flush_deferred, QSL)
            pcall(QSL.flush, QSL._now_ms() + (QSL.INVALIDATE_MS or 250) + 10)
            local view = QSL._view
            if view and D.UIManager.setDirty then
                pcall(D.UIManager.setDirty, D.UIManager, view, "ui")
            end
        end)
    end
    local city_items = {}
    local cities = {
        { "hanoi", "Hà Nội" }, { "hcm", "TP. Hồ Chí Minh" },
        { "danang", "Đà Nẵng" }, { "hue", "Huế" }, { "cantho", "Cần Thơ" },
    }
    for _i, c in ipairs(cities) do
        city_items[#city_items + 1] = {
            text = c[2], radio = true,
            checked_func = function()
                return read("city", "hanoi") == c[1]
            end,
            callback = function() apply("city", c[1]) end,
        }
    end
    local unit_items = {}
    for _i, u in ipairs({ { "C", "°C" }, { "F", "°F" } }) do
        unit_items[#unit_items + 1] = {
            text = u[2], radio = true,
            checked_func = function()
                return read("unit", "C") == u[1]
            end,
            callback = function() apply("unit", u[1]) end,
        }
    end
    local ttl_items = {}
    for _i, t in ipairs({ { 900, "15 phút" }, { 1800, "30 phút" },
            { 3600, "60 phút" } }) do
        ttl_items[#ttl_items + 1] = {
            text = t[2], radio = true,
            checked_func = function()
                return tonumber(read("ttl", 3600)) == t[1]
            end,
            callback = function() apply("ttl", t[1]) end,
        }
    end
    return {
        text = "Thời tiết",
        sorting_hint = "setting",
        sub_item_table = {
            { text = "Thành phố", sub_item_table = city_items },
            { text = "Đơn vị", sub_item_table = unit_items },
            { text = "Cập nhật", sub_item_table = ttl_items },
        },
    }
end

--------------------------------------------------------------------------------
-- Đường vào: mục trong menu FileManager.
--   · CHÍNH: hàng ĐẦU submenu "Chế độ hiển thị" (plugin coverbrowser — chỗ người
--     dùng quen đổi kiểu xem thư viện). coverbrowser nằm trong APK lõi nên
--     không sửa file được → bọc instance của nó qua registerToMainMenu.
--   · DỰ PHÒNG: item "Quản lý sách" đầu tab tools (giữ nguyên từ QSL5) — vẫn
--     dùng được nếu hook coverbrowser fail (pcall chỉ log warn).
--------------------------------------------------------------------------------

-- Chèn hàng đầu vào submenu Chế độ hiển thị của 1 widget coverbrowser.
local function wrap_coverbrowser(widget)
    if type(widget) ~= "table" or widget.name ~= "coverbrowser"
            or widget._qsl_dm_wrapped then
        return
    end
    local orig_add = widget.addToMainMenu
    if type(orig_add) ~= "function" then return end
    widget._qsl_dm_wrapped = true
    widget.addToMainMenu = function(self2, menu_items)
        local oka, erra = pcall(orig_add, self2, menu_items)
        if not oka then
            log_warn("qsl-view: coverbrowser.addToMainMenu lỗi:", erra)
        end
        local mi = menu_items and menu_items.filemanager_display_mode
        local sub = mi and mi.sub_item_table
        if type(sub) ~= "table" then return end
        -- Chống chèn 2 lần nếu menu được dựng lại nhiều lần.
        for _i, e in ipairs(sub) do
            if type(e) == "table" and e._qsl_entry then return end
        end
        table.insert(sub, 1, {
            text = QSLView.MENU_TEXT,
            separator = true, -- ngăn hàng hành động với nhóm radio bên dưới
            _qsl_entry = true,
            callback = function()
                QSLView.show()
            end,
        })
    end
    log_info("qsl-view: đã bọc coverbrowser để chèn mục Chế độ hiển thị")
end

local ok_hook, err_hook = pcall(function()
    local FMMenu = require("apps/filemanager/filemanagermenu")
    if type(FMMenu) ~= "table"
            or type(FMMenu.setUpdateItemTable) ~= "function" then
        error("thiếu FileManagerMenu.setUpdateItemTable")
    end
    if FMMenu._qsl_view_hooked then return end
    FMMenu._qsl_view_hooked = true
    local orig = FMMenu.setUpdateItemTable
    FMMenu.setUpdateItemTable = function(self, ...)
        -- Chèn TRƯỚC orig: orig tự sort + đóng tab_item_table ở cuối chính nó
        -- (filemanagermenu.lua:882-883), chèn sau là mất khỏi mọi tab.
        -- An toàn: orig chỉ MUTATE menu_items tại chỗ (không reset bảng) nên
        -- item chèn trước sống sót và được sort đúng vị trí order.
        if type(self) == "table" and type(self.menu_items) == "table" then
            self.menu_items[QSLView.MENU_ID] = {
                text = QSLView.MENU_TEXT,
                sorting_hint = "tools",
                callback = function()
                    QSLView.show()
                end,
            }
            local okwm, wm = pcall(QSLView.weather_menu_item)
            if okwm and wm then self.menu_items.qsl_weather = wm end
            -- QSL17: "Thêm" — bật/tắt tính năng ô 3 (radio module small).
            local oktm, tm = pcall(QSLView.them_menu_item)
            if oktm and tm then self.menu_items.qsl_them = tm end
        end
        -- Lưới an toàn: coverbrowser đăng ký TRƯỚC khi hook registerToMainMenu
        -- kịp bọc (hoặc plugin được nạp lại) → bọc tại đây, trước khi orig gọi
        -- addToMainMenu của các widget.
        if type(self) == "table" and type(self.registered_widgets) == "table" then
            for _i, w in ipairs(self.registered_widgets) do
                wrap_coverbrowser(w)
            end
        end
        return orig(self, ...)
    end

    -- Hook ĐĂNG KÝ: bọc coverbrowser ngay khi nó registerToMainMenu (đường chính).
    local orig_reg = FMMenu.registerToMainMenu
    if type(orig_reg) == "function" and not FMMenu._qsl_reg_hooked then
        FMMenu._qsl_reg_hooked = true
        FMMenu.registerToMainMenu = function(self, widget, ...)
            orig_reg(self, widget, ...)
            wrap_coverbrowser(widget)
        end
    end
    log_info("qsl-view: đã gắn mục menu Quản lý sách (Chế độ hiển thị + tab tools)")
end)
if not ok_hook then
    log_warn("qsl-view hook menu FAILED:", err_hook)
end

_G.QSLView = QSLView

--------------------------------------------------------------------------------
-- QSL10 (05/12): TRANG CHỦ — hook boot + home + xoá tìm kiếm khi đổi thư mục.
--   · Vừa mở app (FileManager:showFiles) → mở QSL; lỗi QSL thì FM vẫn dưới
--     widget stack nên không kẹt trắng (fallback an toàn).
--   · Icon home / FileManager:onHome → về thư mục chính + trang chủ.
--   · FileChooser:changeToPath → xoá keyword (không khôi phục item thư mục cũ).
--------------------------------------------------------------------------------
local ok_boot, err_boot = pcall(function()
    local FM = require("apps/filemanager/filemanager")
    if type(FM) ~= "table" or type(FM.showFiles) ~= "function" then
        error("thiếu FileManager.showFiles")
    end
    local Sched = require("ui/uimanager")
    if not FM._qsl_boot_hooked then
        FM._qsl_boot_hooked = true
        local orig_show = FM.showFiles
        FM.showFiles = function(...)
            local r = orig_show(...)
            -- Hẹn 0.3s: FM dựng xong màn (và overlay history/favorites nếu có
            -- start_with) → QSL nằm trên cùng.
            pcall(Sched.scheduleIn, Sched, 0.3, function()
                if QSLView.is_open() then return end
                if not QSLView.get_filemanager() then return end
                pcall(QSLView.show)
            end)
            return r
        end
    end
    if not FM._qsl_home_hooked then
        FM._qsl_home_hooked = true
        local orig_home = FM.onHome
        if type(orig_home) == "function" then
            FM.onHome = function(self, ...)
                local r = orig_home(self, ...)
                pcall(Sched.scheduleIn, Sched, 0.2, function()
                    if QSLView.is_open() then
                        pcall(QSLView.apply_view_mode, "qsl")
                    else
                        pcall(QSLView.show)
                    end
                end)
                return r
            end
        end
    end
    local okfc, FileChooser = pcall(require, "ui/widget/filechooser")
    if okfc and FileChooser and type(FileChooser.changeToPath) == "function"
            and not FileChooser._qsl_search_hooked then
        FileChooser._qsl_search_hooked = true
        local orig_ctp = FileChooser.changeToPath
        FileChooser.changeToPath = function(self, ...)
            pcall(QSLView.clear_search_state)
            return orig_ctp(self, ...)
        end
    end
    log_info("qsl-view: đã gắn trang chủ (boot + home + clear search)")
end)
if not ok_boot then
    log_warn("qsl-view: hook trang chủ FAILED:", err_boot)
end

return QSLView
