--[[--
Verify nền tảng ô mô-đun QSL + Lịch (chạy host bằng lua5.1, không cần thiết bị).

Bao phủ (DACTAC-API-SLOT-V1):
- stage: patch 2-10 + panels/lich/{manifest,main} + assets icons trong bundle.
- manifest đủ key + api/slots/needs/icon/min_size/events đúng hình.
- loader happy path: nạp Lịch vào ô large, paint qua ctx (banner 450x190 +
  ô 64x64 trong rect, màu Color8 ứng với {0x22,0x77,0xAA} — stub BẮT BUỘC Color8
  như blitbuffer thật, nhận số Lua = FAIL), tap chọn ngày → lưu store +
  phát date:selected, nút trước/sau đổi tháng, ô small mặc định placeholder.
- chặn lỗi: manifest hỏng → ô báo không sập; thiếu main.lua → ô báo;
  3 lỗi liên tiếp → tự tắt (+lần 4 không gọi nữa); api=2 → từ chối đúng câu;
  sai slot / id lệch thư mục → ô báo.
- ctx: invalidate gom 250ms + gộp rect + flush qua setDirty; defer chạy +
  lỗi defer không lan; icon chọn cỡ gần nhất; store/files dùng được.

Chạy (gộp vào verify.sh):
  docker run --rm -v <repo>/deploy:/w -w /w alpine:latest \
    sh -c 'apk add --no-cache lua5.1 >/dev/null && lua5.1 /w/verify/verify-qsl-panels.lua'
]]

local passed, failed = 0, 0
local function check(cond, name)
    if cond then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name) end
end

local function find_stage()
    local cands = {}
    local env = os.getenv("KO_STAGE")
    if env and env ~= "" then cands[#cands + 1] = env end
    cands[#cands + 1] = "../koreader/platform/android/deploy-bundle"
    cands[#cands + 1] = "koreader/platform/android/deploy-bundle"
    for _i, c in ipairs(cands) do
        local f = io.open(c .. "/deploy-version.txt", "rb")
        if f then f:close() return c end
    end
    return cands[1]
end

local STAGE = find_stage()
local SRC = "/w"
do
    local f = io.open(SRC .. "/panels/lich/manifest.lua", "rb")
    if f then f:close()
    else SRC = "deploy" end
end

local TMP = "/tmp/opencode/qsl_verify"
os.execute("rm -rf " .. TMP .. " && mkdir -p " .. TMP .. "/data")

--------------------------------------------------------------------------------
-- Stubs KOReader (logger/datastorage/luasettings/util/uimanager)
--------------------------------------------------------------------------------
local setdirty_calls = {}
package.preload["logger"] = function()
    return { info = function() end, warn = function() end, dbg = function() end }
end
package.preload["datastorage"] = function()
    return { getDataDir = function() return TMP .. "/data" end }
end
local function mem_store()
    local data = {}
    return {
        readSetting = function(_, k, d) if data[k] == nil then return d end return data[k] end,
        saveSetting = function(_, k, v) data[k] = v return true end,
        delSetting = function(_, k) data[k] = nil end,
        has = function(_, k) return data[k] ~= nil end,
        flush = function() return true end,
    }
end
local ls_stores = {}
package.preload["luasettings"] = function()
    return { open = function(_, p)
        p = p or "mem"
        ls_stores[p] = ls_stores[p] or mem_store()
        return ls_stores[p]
    end }
end
package.preload["util"] = function()
    return {
        makePath = function(p)
            os.execute('mkdir -p "' .. p .. '" 2>/dev/null')
            return true
        end,
        -- Stub đủ hình dạng Open-Meteo (không test thư viện JSON thật).
        json_decode = function(_s)
            return {
                current = { temperature_2m = 31.4, weather_code = 1 },
                daily = {
                    temperature_2m_max = { 33.2 },
                    temperature_2m_min = { 23.6 },
                },
            }
        end,
    }
end
-- json.decode như KOReader (frontend dùng require("json") → rapidjson).
package.preload["json"] = function()
    return { decode = function(_s)
        local pops = {}
        for i = 1, 24 do pops[i] = 20 end
        return {
            current = {
                temperature_2m = 31.4, weather_code = 1,
                apparent_temperature = 34.2, relative_humidity_2m = 68,
                wind_speed_10m = 8.3,
            },
            hourly = { precipitation_probability = pops },
            daily = {
                temperature_2m_max = { 33.2 },
                temperature_2m_min = { 23.6 },
            },
        }
    end }
end
package.preload["ltn12"] = function()
    return { sink = { table = function(t)
        return function(chunk)
            if chunk then t[#t + 1] = chunk end
            return 1
        end
    end } }
end
package.preload["socketutil"] = function()
    return {
        set_timeout = function() end,
        reset_timeout = function() end,
        table_sink = function(t)
            return function(chunk)
                if chunk then t[#t + 1] = chunk end
                return 1
            end
        end,
    }
end
package.preload["socket.http"] = function()
    return {
        TIMEOUT = 10,
        request = function(opts)
            if type(opts) == "table" then
                if opts.sink then opts.sink('{"ok":true}') end
                return 1, 200
            end
            return '{"ok":true}', 200
        end,
    }
end
local scheduled_cbs = {}
local shown_widgets = {}
local closed_widget = nil
package.preload["ui/uimanager"] = function()
    return {
        setDirty = function(_, w, t, r)
            setdirty_calls[#setdirty_calls + 1] = { w = w, t = t, r = r }
        end,
        show = function(_, w)
            shown_widgets[#shown_widgets + 1] = w
            return true
        end,
        close = function(_, w)
            closed_widget = w
            return true
        end,
        scheduleIn = function(_, _delay, cb)
            scheduled_cbs[#scheduled_cbs + 1] = cb
        end,
        unschedule = function(_, cb)
            for i = #scheduled_cbs, 1, -1 do
                if scheduled_cbs[i] == cb then table.remove(scheduled_cbs, i) end
            end
        end,
    }
end

local function read_all(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function write_file(p, s)
    local f = assert(io.open(p, "wb"))
    f:write(s)
    f:close()
end

local function dir_count(p)
    local h = io.popen('find "' .. p .. '" -maxdepth 1 -type f 2>/dev/null | wc -l')
    if not h then return -1 end
    local n = tonumber(h:read("*l"))
    h:close()
    return n or -1
end

-- Color8 giả ĐÚNG HỢP ĐỒNG THẬT (blitbuffer.lua:1760 gọi value:getColor8()):
-- paintRect nhận số Lua là lỗi — chính là bug ô Lịch trắng 04/12 mà gate cũ
-- bỏ lọt vì stub chấp nhận mọi kiểu (và còn ép màu phải là số!).
-- Color8 giả GẮT NHƯ BLITBUFFER THẬT trên máy (bẫy QSL13 05/12):
-- `color ~= nil` (Color-cdata) trên LuaJIT VẪN gọi __eq với color=nil →
-- "attempt to index local 'color' (a nil value)" + crash boot. Stub cũ là table
-- trơn (không metatable) nên `~= nil` im lặng → gate xanh oan, máy crash thật.
-- Stub này ném đúng lỗi đó để host bắt được họ lỗi so-sánh-Color-với-nil.
local C8_mt = { __eq = function(a, b)
    if rawequal(a, nil) or rawequal(b, nil) then
        error("attempt to index local 'color' (a nil value)")
    end
    return a.a == b.a
end }
local function C8(v)
    local c = { a = v, getColor8 = function(self) return self end }
    return setmetatable(c, C8_mt)
end
package.preload["ffi/blitbuffer"] = function()
    return {
        Color8 = C8,
        COLOR_WHITE = C8(0xFF), COLOR_GRAY = C8(0xAA),
        COLOR_GRAY_B = C8(0xBB), COLOR_BLACK = C8(0),
    }
end
local function cval(c) return type(c) == "table" and c.a or c end

-- Nạp patch nền tảng từ BUNDLE ĐÃ STAGE (thứ sắp vào APK).
local QSL = dofile(STAGE .. "/patches/2-10-qsl-panels.lua")
check(type(QSL) == "table" and QSL.API_VERSION == 1, "nạp patch: QSL API v1")
check(type(QSL.THEME.faint) == "table" and QSL.THEME.faint.a == 0xAA
    and type(QSL.THEME.fg) == "table" and QSL.THEME.fg.a == 0x22
    and type(QSL.THEME.mid) == "table" and QSL.THEME.mid.a == 0x77,
    "theme: màu là Color8 (không phải số Lua — bug paintRect 04/12)")
check(QSL.SLOTS.large.w == 450 and QSL.SLOTS.large.h == 870
    and QSL.SLOTS.small.w == 450 and QSL.SLOTS.small.h == 300,
    "khung 2 ô: large 450x870 + small 450x300")
check(QSL.DEFAULT_ASSIGN and QSL.DEFAULT_ASSIGN.large == "dongho"
    and QSL.DEFAULT_ASSIGN.small == "lich",
    "mặc định ô lớn = Đồng hồ, ô nhỏ = Lịch (QSL17: ô 2 thời tiết, ô 3 module)")

--------------------------------------------------------------------------------
-- 1. Stage phải chứa patch + panels/lich + assets
--------------------------------------------------------------------------------
check(read_all(STAGE .. "/patches/2-10-qsl-panels.lua") ~= nil,
    "stage: có patch 2-10-qsl-panels.lua")
check(read_all(STAGE .. "/panels/lich/manifest.lua") ~= nil,
    "stage: có panels/lich/manifest.lua")
check(read_all(STAGE .. "/panels/lich/main.lua") ~= nil,
    "stage: có panels/lich/main.lua")
check(dir_count(STAGE .. "/panels/lich/assets/icons") >= 8,
    "stage: assets/icons >= 8 file (got="
    .. dir_count(STAGE .. "/panels/lich/assets/icons") .. ")")

--------------------------------------------------------------------------------
-- 2. Manifest Lịch đúng hình DACTAC §2a
--------------------------------------------------------------------------------
QSL._panels_dir = STAGE .. "/panels"
local man = dofile(STAGE .. "/panels/lich/manifest.lua")
check(type(man) == "table" and man.id == "lich", "manifest: id=lich khớp thư mục")
local mok, merr = QSL.check_manifest(man, "large")
check(mok, "manifest hợp lệ cho ô large" .. (merr and (" (" .. merr .. ")") or ""))
check(man.api == 1 and man.slots[1] == "large" and man.slots[2] == "small"
    and man.needs and man.needs.storage == true and man.icon == "cal",
    "manifest: api=1 + slots={large,small} + storage + icon=cal")
check(type(man.min_size) == "table" and type(man.min_size.w) == "number"
    and type(man.min_size.h) == "number"
    and man.events and man.events[1] == "book:opened",
    "manifest: min_size số + events={book:opened}")

--------------------------------------------------------------------------------
-- 3. Happy path: nạp + paint + tap qua ctx
--------------------------------------------------------------------------------
-- QSL16: bọc hàm riêng — chunk chính đã gần giới hạn 200 local Lua 5.1.
local painted_imgs = {}
-- QSL16: stub ImageWidget ghi nhận file paint (banner kỳ quan phải vẽ PNG thật).
package.preload["ui/widget/imagewidget"] = function()
    local IW = {}
    function IW:new(o)
        o = o or {}
        setmetatable(o, { __index = self })
        self.__index = self
        return o
    end
    function IW:paintTo(bb, x, y)
        painted_imgs[#painted_imgs + 1] = { file = self.file,
            w = self.width, h = self.height }
    end
    return IW
end
local st
local bb
local function lich_checks()
local content = QSL.open_slot("large", "lich")
check(content.panel ~= nil and content.error == nil,
    "loader: Lịch vào ô large, không lỗi")
st = content.panel

-- QSL16: layout tính theo ctx.rect (không hard-code 64) — lưới 7 cột vừa ô.
local ML = st.module._layout(st.ctx)
local man_src = dofile(STAGE .. "/panels/lich/manifest.lua")
check(man_src.needs and man_src.needs.pen == true,
    "manifest: needs.pen=true (ghi chú viết tay)")
check(ML.banner_h == 0 and ML.cell == 64
    and ML.gx >= 0 and ML.gx + ML.cell * 7 <= 450
    and ML.notes_y + 24 <= 870,
    "QSL17b layout: KHÔNG banner + lưới 7 cột vừa 450 (cell=" .. ML.cell .. ")")

-- QSL17b (06/12, user chốt): BỎ ảnh kỳ quan — bundle không còn wonder PNG,
-- nguồn không nhắc tới chúng.
local n_wonder = 0
for wi = 1, 7 do
    if read_all(STAGE .. "/panels/lich/assets/img/wonder-" .. wi .. ".png") then
        n_wonder = n_wonder + 1
    end
end
local lsrc = read_all(STAGE .. "/panels/lich/main.lua") or ""
check(n_wonder == 0 and lsrc:find("wonder-", 1, true) == nil
    and lsrc:find("BANNER_RATIO", 1, true) == nil,
    "QSL17b: bỏ banner kỳ quan (bundle 0 PNG, nguồn sạch)")

-- Stub bb ghi nhận paintRect + kiểm biên/màu.
local bb_calls, bb_bad = {}, 0
bb = {
    paintRect = function(_, x, y, w, h, c)
        bb_calls[#bb_calls + 1] = { x = x, y = y, w = w, h = h, c = c }
        if x < 0 or y < 0 or x + w > 450 or y + h > 870 then bb_bad = bb_bad + 1 end
        local cv = cval(c)
        if type(c) ~= "table" or (cv ~= 0x22 and cv ~= 0x77 and cv ~= 0xAA) then
            bb_bad = bb_bad + 1
        end
    end,
    paintCircle = function(_, cx, cy, r, c)
        bb_calls[#bb_calls + 1] = { x = cx - r, y = cy - r, w = r * 2, h = r * 2, c = c }
    end,
}
-- QSL17b: nền tảng paint_image vẫn giữ (API chung) — kiểm bằng file thiếu
-- → false, không vẽ gì (banner kỳ quan đã bỏ nên không còn ảnh thật để test).
for _i, e in ipairs(painted_imgs) do painted_imgs[_i] = nil end
local okimg17b = QSL.paint_image("lich", bb, 0, 0,
    "wonder-99-khong-co", 400, 168)
check(okimg17b == false and #painted_imgs == 0,
    "QSL17b nền tảng: file ảnh thiếu → false, không vẽ")
for _i, e in ipairs(painted_imgs) do painted_imgs[_i] = nil end
QSL.paint_image("lich", bb, 0, 0, 400, 400, 168)
check(#painted_imgs == 0,
    "QSL16 nền tảng: sai thứ tự tham số ảnh → không vẽ (bẫy Tab8C 05/12)")
-- Gom chữ do ctx.text vẽ (không phụ thuộc paint_log của section 6).
local draw_texts = {}
local orig_draw = QSL.draw_text
QSL.draw_text = function(b2, tx2, ty2, text2, opt2)
    draw_texts[#draw_texts + 1] = tostring(text2)
    return orig_draw(b2, tx2, ty2, text2, opt2)
end
for _i, e in ipairs(painted_imgs) do painted_imgs[_i] = nil end
local okp = QSL.call(st, "paint", st.ctx, bb, 0, 0, 450, 870)
QSL.draw_text = orig_draw
-- QSL16: tháng/năm + hàng thứ + số ngày đều vẽ bằng ctx.text.
local saw_month, saw_week, day_nums = false, false, 0
for _i, t in ipairs(draw_texts) do
    if t:find("^Tháng %d+/%d+$") then saw_month = true end
    if t == "T2" or t == "CN" then saw_week = true end
    if t:match("^%d+$") then day_nums = day_nums + 1 end
end
check(okp and bb_bad == 0 and saw_month and saw_week
    and day_nums >= 30 and #bb_calls > 30,
    "QSL17b paint (không banner): 'Tháng M/YYYY' + hàng thứ + 1..30 ("
    .. #bb_calls .. " rect, ngày=" .. day_nums .. ", xấu=" .. bb_bad .. ")")
-- QSL18c (khung "+") đã thay bằng bút chì ở QSL18d — giữ đoạn quét rect để
-- khẳng định không còn khung cũ.
local plus_top = nil
for _i, c in ipairs(bb_calls) do
    if c.w == 40 and c.h == 3 and c.y > 400 then plus_top = c end
end
local saw_hint = false
for _i, t in ipairs(draw_texts) do
    if t == "Chạm để thêm ghi chú" then saw_hint = true end
end
-- QSL18d (06/12, user: nút bút chì + nhiều dòng/to/đậm): nút ghi chú là PNG
-- pen-40 thật (không còn khung "+"); chữ gợi ý vẫn hiện khi chưa có note.
-- (plain find: viết "pen-40", KHÔNG escape "pen%-40" — bẫy vừa vấp.)
local pen_img = nil
for _i, e in ipairs(painted_imgs) do
    if e.file and e.file:find("pen-40", 1, true) then pen_img = e end
end
check(pen_img ~= nil and saw_hint and plus_top == nil,
    "QSL18d: nút ghi chú là icon bút chì pen-40 (không khung +)"
    .. " (file=" .. tostring(pen_img and pen_img.file) .. ")")
-- QSL18d: nhiều dòng/to/đậm + menu theo dòng + di trú string cũ.
do
    local M18 = st.module
    local keep_notes, keep_pens = M18._notes, M18._pens
    local keep_sel, keep_moff, keep_idx, keep_mctx =
        M18._sel, M18._moff, M18._note_idx, M18._ctx
    local keep_choice, keep_input = st.ctx.choice, st.ctx.text_input
    M18._notes = {}
    M18._pens = {}
    M18._sel = "2026-12-06"
    M18._notes["2026-12-06"] = { "Mot", "Hai" }
    check(#(M18.day_notes("2026-12-06")) == 2
        and M18.has_notes("2026-12-06"),
        "QSL18d: day_notes/has_notes với mảng 2 dòng")
    local Ly = M18._layout(st.ctx)
    local pr = M18.pencil_rect(Ly, 450)
    check(pr and pr.s == 40 and pr.x == 450 - 16 - 40
        and pr.y == Ly.notes_y - 2,
        "QSL18d: pencil_rect cuối dòng đầu (x=" .. tostring(pr and pr.x)
        .. ",y=" .. tostring(pr and pr.y) .. ")")
    -- Vẽ 2 dòng: cả 2 đều ra chữ TO ĐẬM ("1. Mot", "2. Hai", size 24 bold).
    local orig2 = QSL.draw_text
    local seen_size = {}
    QSL.draw_text = function(b2, tx2, ty2, text2, opt2)
        draw_texts[#draw_texts + 1] = tostring(text2)
        if type(opt2) == "table" then
            seen_size[tostring(text2)] = { size = opt2.size,
                bold = opt2.bold }
        end
        return orig2(b2, tx2, ty2, text2, opt2)
    end
    local dt2_n0 = #draw_texts
    local okp2 = QSL.call(st, "paint", st.ctx, bb, 0, 0, 450, 870)
    QSL.draw_text = orig2
    local saw1, saw2 = false, false
    for _i = dt2_n0 + 1, #draw_texts do
        if draw_texts[_i] == "1. Mot" then saw1 = true end
        if draw_texts[_i] == "2. Hai" then saw2 = true end
    end
    local s1 = seen_size["1. Mot"] or {}
    check(okp2 and saw1 and saw2 and s1.size == 26 and s1.bold == true,
        "QSL18d: vẽ đủ 2 dòng ghi chú TO ĐẬM (size="
        .. tostring(s1.size) .. ",bold=" .. tostring(s1.bold) .. ")")
    -- Tap dòng 2 → menu dòng 2 (Sửa/Xoá dòng 2); tap bút chì → thêm mới.
    local got_items, got_cb = nil, nil
    st.ctx.choice = function(_t, items, cb)
        got_items, got_cb = items, cb
    end
    local ty2 = Ly.notes_y + 2 * M18.NOTE_H - 10
    local okT2 = pcall(M18.onTap, st.ctx, 50, ty2)
    local names2 = {}
    for _, it in ipairs(got_items or {}) do names2[#names2 + 1] = it[2] end
    check(okT2 and M18._note_idx == nil
        and (table.concat(names2, ","):find("clear_one", 1, true) ~= nil),
        "QSL18d: tap dòng 2 → menu dòng (edit/clear_one)")
    st.ctx.text_input = function(_o, cb) cb("Ba") end
    local okAdd = got_cb and pcall(got_cb, "type")
    check(okAdd and #(M18.day_notes("2026-12-06")) == 3,
        "QSL18d: Gõ thêm → thành 3 dòng")
    M18._note_idx = 2
    got_items, got_cb = nil, nil
    st.ctx.text_input = function(_o, cb) cb("Hai sua") end
    M18.open_note_menu(st.ctx)
    local okEdit = got_cb and pcall(got_cb, "edit")
    check(okEdit and M18.day_notes("2026-12-06")[2] == "Hai sua",
        "QSL18d: Sửa dòng 2 → đổi chữ")
    M18._note_idx = 2
    got_items, got_cb = nil, nil
    M18.open_note_menu(st.ctx)
    local okDel = got_cb and pcall(got_cb, "clear_one")
    local after = M18.day_notes("2026-12-06")
    check(okDel and #after == 2 and after[2] == "Ba",
        "QSL18d: Xoá dòng 2 → còn 2 dòng")
    -- Tap bút chì → menu thêm mới (có Gõ chữ).
    got_items, got_cb = nil, nil
    local okP = pcall(M18.onTap, st.ctx, pr.x + 20, Ly.notes_y + 10)
    local namesP = {}
    for _, it in ipairs(got_items or {}) do namesP[#namesP + 1] = it[1] end
    check(okP and M18._note_idx == nil
        and (table.concat(namesP, "|"):find("Gõ chữ", 1, true) ~= nil),
        "QSL18d: tap bút chì → menu thêm mới")
    -- Di trú string cũ → mảng 1 dòng.
    local fake_store = {
        data = { sel = "2026-12-07", moff = 0,
            notes = { ["2026-12-07"] = "cu" }, pens = {} },
        readSetting = function(self, k, d)
            if self.data[k] == nil then return d end
            return self.data[k]
        end,
        saveSetting = function(self, k, v) self.data[k] = v end,
    }
    local fake_ctx = { store = fake_store }
    M18.init(fake_ctx)
    check(#(M18.day_notes("2026-12-07")) == 1
        and M18.day_notes("2026-12-07")[1] == "cu",
        "QSL18d: string cũ → mảng 1 dòng")
    st.ctx.choice, st.ctx.text_input = keep_choice, keep_input
    M18._notes, M18._pens = keep_notes, keep_pens
    M18._sel, M18._moff, M18._note_idx = keep_sel, keep_moff, keep_idx
    M18._ctx = keep_mctx
end

-- Tap chọn ngày 15 tháng đang hiển thị (toạ độ theo layout mới).
local tnow = os.date("*t")
local wday1 = tonumber(os.date("%w", os.time({ year = tnow.year,
    month = tnow.month, day = 1 })))
local off = (wday1 + 6) % 7
local idx15 = off + 14
local col15 = idx15 % 7
local row15 = math.floor(idx15 / 7)
local tx = ML.gx + col15 * ML.cell + math.floor(ML.cell / 2)
local tyy = ML.gy + row15 * ML.cell + math.floor(ML.cell / 2)
local spy = nil
QSL._panels["__spy"] = { manifest = { events = { "date:selected" } },
    module = { onEvent = function(_, name, data) spy = { name = name, data = data } end },
    disabled = false, ctx = {}, errors = 0 }
local key15 = string.format("%04d-%02d-15", tnow.year, tnow.month)
local okt = QSL.call(st, "onTap", st.ctx, tx, tyy)
local sel = st.ctx.store:readSetting("sel", nil)
QSL._panels["__spy"] = nil
check(okt and sel == key15 and spy and spy.name == "date:selected"
    and spy.data and spy.data.date == key15,
    "onTap: chọn ngày 15 → lưu store + phát date:selected (" .. tostring(sel) .. ")")

-- Nút trước/sau đổi tháng (nav cao 52).
local moff0 = st.ctx.store:readSetting("moff", 0)
QSL.call(st, "onTap", st.ctx, 10, ML.nav_y + 10)
local moff1 = st.ctx.store:readSetting("moff", 0)
check(moff1 == moff0 - 1, "onTap: nút trước lùi 1 tháng")

-- QSL16: ghi chú 3 đường — menu 3 lựa chọn, gõ chữ / viết tay / xoá.
local captured, tf, pen_opts
st.ctx.choice = function(title, items, cb)
    captured = { title = title, items = items, cb = cb }
end
-- QSL16: choice hẹn show 0.5s né tap-ma (bẫy Tab8C 05/12: dialog vừa mở
-- bị tap thứ 2 đóng ngay — bài học open_search QSL14).
do
    local psrc16 = read_all(STAGE .. "/patches/2-10-qsl-panels.lua") or ""
    local ci = psrc16:find("ctx.choice = function", 1, true)
    local si = ci and psrc16:find("scheduleIn", ci, true) or nil
    local ei = ci and psrc16:find("return ctx", ci, true) or nil
    check(ci ~= nil and si ~= nil and ei ~= nil and si < ei,
        "QSL16 choice: hẹn show 0.5s né tap-ma (scheduleIn trong ctx.choice)")
end

st.module.open_note_menu(st.ctx)
check(captured and #captured.items == 3
    and captured.items[1][1] == "Gõ chữ"
    and captured.items[2][1] == "Viết tay"
    and captured.items[3][1] == "Ghi âm / Nói",
    "QSL16 ghi chú: menu 3 đường (gõ / viết tay / nói)")

st.ctx.text_input = function(opts, cb) tf = { opts = opts, cb = cb } end
st.module.open_note_menu(st.ctx)
local n_defer_before = #(QSL._deferred or {})
captured.cb("type")
check(tf ~= nil and #(QSL._deferred or {}) == n_defer_before,
    "QSL16 ghi chú: chọn Gõ chữ mở hộp nhập ngay, không treo defer")
tf.cb("Họp lúc 9 giờ")
local notes_now = st.ctx.store:readSetting("notes", {})
check(tf and tf.opts and tf.opts.input ~= nil
    and type(notes_now[key15]) == "table"
    and notes_now[key15][1] == "Họp lúc 9 giờ",
    "QSL16 ghi chú: gõ chữ → lưu store.notes[" .. key15 .. "] (mảng 1 dòng)")
draw_texts = {}
orig_draw = QSL.draw_text
QSL.draw_text = function(b2, tx2, ty2, text2, opt2)
    draw_texts[#draw_texts + 1] = tostring(text2)
    return orig_draw(b2, tx2, ty2, text2, opt2)
end
QSL.call(st, "paint", st.ctx, bb, 0, 0, 450, 870)
QSL.draw_text = orig_draw
local saw_note = false
for _i, t in ipairs(draw_texts) do
    if t == "1. Họp lúc 9 giờ" then saw_note = true end
end
check(saw_note, "QSL16 ghi chú: nội dung hiện dưới lưới (dòng 1)")

st.ctx.pen = { open = function(opts, cb) pen_opts = opts; cb(true, opts.file) end }
st.module.open_note_menu(st.ctx)
captured.cb("pen")
check(pen_opts and pen_opts.file
    and pen_opts.file:find("notes/", 1, true) ~= nil
    and (read_all(STAGE .. "/patches/2-10-qsl-panels.lua") or ""):find(
        'pcall(util.makePath, pdir)', 1, true) ~= nil,
    "QSL16 ghi chú: pen.open tạo thư mục cha (notes/) trước khi ghi")
local pens_now = st.ctx.store:readSetting("pens", {})
check(pen_opts and pen_opts.file
    and pen_opts.file:find("notes/" .. key15 .. ".json", 1, true) ~= nil
    and pens_now[key15] == true,
    "QSL16 ghi chú: viết tay → file notes/<ngày>.json + cờ pens")

st.module.open_note_menu(st.ctx)
local clear_item = captured.items[#captured.items]
check(clear_item and clear_item[1] == "Xoá hết ghi chú",
    "QSL16 ghi chú: có mục Xoá hết khi đã có ghi chú")
captured.cb("clear_all")
local notes_after = st.ctx.store:readSetting("notes", {})
local pens_after = st.ctx.store:readSetting("pens", {})
check(notes_after[key15] == nil and pens_after[key15] == nil
    and (read_all(STAGE .. "/panels/lich/main.lua") or ""):find(
        "os.remove(path)", 1, true) ~= nil,
    "QSL16 ghi chú: Xoá → bỏ text + cờ bút + xoá file JSON")

-- Nền tảng có API chung cho mô-đun (image/text_input/choice/pen.open).
local psrc = read_all(STAGE .. "/patches/2-10-qsl-panels.lua") or ""
check(psrc:find("function QSL.paint_image", 1, true) ~= nil
    and psrc:find("ctx.text_input", 1, true) ~= nil
    and psrc:find("ctx.choice", 1, true) ~= nil
    and psrc:find('require, "canvas"', 1, true) ~= nil,
    "QSL16 nền tảng: ctx.image/text_input/choice + pen.open dùng canvas writenote")

-- QSL16: Đổi mô-đun — Lịch là mô-đun THAY ĐƯỢC, gán nhớ qua store riêng.
local plist = QSL.list_panels("large")
local has_lich, has_dh = false, false
for _i, m in ipairs(plist) do
    if m.id == "lich" then has_lich = true end
    if m.id == "dongho" then has_dh = true end
end
check(has_lich and has_dh,
    "QSL16 đổi mô-đun: list_panels thấy Lịch + Đồng hồ (" .. #plist .. " mô-đun)")
local d_assign = QSL.get_assignment("large")
local other_assign = (d_assign == "lich") and "dongho" or "lich"
local oksa = QSL.set_assignment("large", other_assign)
local a2 = QSL.get_assignment("large")
pcall(QSL.set_assignment, "large", d_assign)
check(oksa and a2 == other_assign
    and QSL.get_assignment("large") == d_assign,
    "QSL16 đổi mô-đun: gán/nhớ '" .. tostring(other_assign)
    .. "' qua store, trả lại mặc định")
local vsrc16 = read_all(STAGE .. "/patches/2-11-qsl-view.lua") or ""
check(vsrc16:find("function QSLView.open_module_chooser", 1, true) ~= nil
    and vsrc16:find("QSL.set_assignment", 1, true) ~= nil
    and vsrc16:find("Đổi mô-đun (bước 3", 1, true) == nil,
    "QSL16: nút Đổi mô-đun mở danh sách mô-đun thật (không còn placeholder)")

-- Ô small mặc định = Lịch (QSL17: ô 3 là ô mô-đun, không còn placeholder).
local small = QSL.open_slot("small", nil)
check(small.panel ~= nil and small.panel.id == "lich",
    "ô small mặc định: nạp Lịch (QSL17)")
end
lich_checks()

--------------------------------------------------------------------------------
-- 4. Chặn lỗi (mỗi case trên bản copy riêng trong TMP)
--------------------------------------------------------------------------------
os.execute("mkdir -p " .. TMP .. "/cases && cp -r " .. STAGE .. "/panels "
    .. TMP .. "/cases/base >/dev/null 2>&1")
local function case_dir(name, mut)
    local d = TMP .. "/cases/" .. name
    os.execute("rm -rf " .. d .. " && mkdir -p " .. d
        .. " && cp -r " .. STAGE .. "/panels " .. d .. "/ >/dev/null 2>&1")
    if mut then mut(d .. "/panels/") end
    QSL._panels_dir = d .. "/panels"
    return d
end

-- 4a. Manifest hỏng (syntax) → ô báo, không sập.
case_dir("badman", function(p)
    write_file(p .. "lich/manifest.lua", "this is not lua {{{")
end)
local ok4a, res4a = pcall(QSL.open_slot, "large", "lich")
check(ok4a and res4a.error and res4a.message:find("manifest"),
    "manifest hỏng → ô báo lỗi, app không sập")

-- 4b. Gỡ main.lua → ô báo, không sập.
case_dir("nomain", function(p)
    os.execute('rm "' .. p .. 'lich/main.lua"')
end)
local ok4b, res4b = pcall(QSL.open_slot, "large", "lich")
check(ok4b and res4b.error and res4b.message:find("main.lua"),
    "gỡ main.lua → ô báo lỗi, app không sập")

-- 4c. 3 lỗi liên tiếp → tự tắt; lần 4 không gọi nữa.
local paint_n = 0
case_dir("err3", function(p)
    write_file(p .. "lich/main.lua",
        "return { init = function() end, paint = function() error('boom') end, "
        .. "onTap = function() end }")
end)
local ok4c, res4c = pcall(QSL.open_slot, "large", "lich")
check(ok4c and res4c.panel ~= nil, "mô-đun lỗi nạp được (init ok)")
local st3 = res4c.panel
local r1 = QSL.call(st3, "paint", st3.ctx, bb, 0, 0, 450, 870)
local r2 = QSL.call(st3, "paint", st3.ctx, bb, 0, 0, 450, 870)
local r3 = QSL.call(st3, "paint", st3.ctx, bb, 0, 0, 450, 870)
paint_n = st3.errors
local dis = st3.disabled
local r4, e4 = QSL.call(st3, "paint", st3.ctx, bb, 0, 0, 450, 870)
check(not r1 and not r2 and not r3 and paint_n == 3 and dis
    and r4 == false and e4 == "disabled",
    "3 lỗi liên tiếp → tự tắt; lần 4 từ chối không gọi")

-- 4c2. QSL17d: paint fail → widget tô xám + log nguyên nhân ĐÚNG 1 lần/panel
-- (trước đây câm hoàn toàn — ô 3 xám sau chuyển nhanh mà log sạch).
case_dir("greylog", function(p)
    write_file(p .. "lich/main.lua",
        "return { init = function() end, paint = function() error('xam-boom') end, "
        .. "onTap = function() end }")
end)
local ok4c2, res4c2 = pcall(QSL.open_slot, "large", "lich")
check(ok4c2 and res4c2.panel ~= nil, "QSL17d: mô-đun paint-hỏng nạp được")
local st_grey = res4c2.panel
-- Section 6 mới dựng stub WidgetContainer → test ở đây tự mang stub tối thiểu.
QSL._SlotWidgetClass = nil
package.preload["ui/widget/container/widgetcontainer"] = function()
    local cls = {}
    cls.__index = cls
    function cls:extend(t)
        local sub = t or {}
        setmetatable(sub, { __index = self })
        sub.__index = sub
        return sub
    end
    function cls:new(o)
        o = o or {}
        setmetatable(o, { __index = self })
        if o.init then o:init() end
        return o
    end
    return cls
end
local okw_grey, w_grey = pcall(QSL.build_slot, "large", "lich",
    { w = 450, h = 870 })
check(okw_grey and w_grey ~= nil, "QSL17d: build_slot paint-hỏng dựng được")
local warn_n = 0
local orig_logger = package.loaded["logger"]
package.loaded["logger"] = { info = function() end, dbg = function() end,
    warn = function() warn_n = warn_n + 1 end }
local grey_rects = 0
local bb_grey = {
    paintRect = function(_, x, y, w, h, c)
        local cv = type(c) == "table" and (c.a or c[1]) or c
        if cv == 0xAA then grey_rects = grey_rects + 1 end
    end,
}
pcall(w_grey.paintTo, w_grey, bb_grey, 0, 0)
pcall(w_grey.paintTo, w_grey, bb_grey, 0, 0)
check(grey_rects == 2 and warn_n == 1,
    "QSL17d: paint fail → tô xám 2 lần + log nguyên nhân đúng 1 lần"
    .. " (xám=" .. grey_rects .. " log=" .. warn_n .. ")")
-- Fail lần 3 → tự tắt + content thành ô báo cố định; lần 4 vẫn xám, không log.
-- (build_slot nạp state riêng — panel thật nằm trong w_grey.content.)
local st_slot = w_grey.content and w_grey.content.panel
pcall(w_grey.paintTo, w_grey, bb_grey, 0, 0)
check(st_slot and st_slot.disabled == true and w_grey.content ~= nil
    and w_grey.content.error == true,
    "QSL17d: 3 fail liên tiếp → tự tắt + ô báo cố định")
local gr0 = grey_rects
pcall(w_grey.paintTo, w_grey, bb_grey, 0, 0)
check(grey_rects == gr0 + 1 and warn_n == 1,
    "QSL17d: sau tự tắt vẫn xám, không log thêm")
-- Budget paint đủ cho Lịch trên Tab8C (~125ms đo được 06/12, budget cũ 100ms
-- biến vẽ chậm thành lỗi → ô xám oan).
check((QSL.CALL_BUDGET_MS.paint or 0) >= 250,
    "QSL17d: budget paint >= 250ms (got="
    .. tostring(QSL.CALL_BUDGET_MS.paint) .. ")")
package.loaded["logger"] = orig_logger
QSL._SlotWidgetClass = nil
QSL._panels_dir = STAGE .. "/panels"

-- 4d. api=2 → từ chối đúng câu DACTAC §2f.
case_dir("api2", function(p)
    local s = read_all(p .. "lich/manifest.lua")
    s = s:gsub("api = 1", "api = 2")
    write_file(p .. "lich/manifest.lua", s)
end)
local ok4d, res4d = pcall(QSL.open_slot, "large", "lich")
check(ok4d and res4d.error and res4d.message:find("API v2")
    and res4d.message:find("cập nhật app"),
    "api=2 → từ chối: cần API v2, cập nhật app")

-- 4e. Lịch hỗ trợ cả ô small (QSL17: ô 3 = Lịch) + id lệch thư mục → ô báo.
QSL._panels_dir = STAGE .. "/panels"
local st_small, err_small = QSL.load_panel("lich", "small")
check(st_small ~= nil and err_small == nil,
    "Lịch gán ô small → nạp được (QSL17)")
case_dir("idmis", function(p)
    os.execute('mv "' .. p .. 'lich" "' .. p .. 'lich2"')
end)
local ok4e, res4e = pcall(QSL.open_slot, "large", "lich2")
check(ok4e and res4e.error and res4e.message:find("lệch thư mục"),
    "manifest.id lệch thư mục → ô báo")

--------------------------------------------------------------------------------
-- 5. invalidate gom 250ms + defer + icon/store/files
--------------------------------------------------------------------------------
QSL._panels_dir = STAGE .. "/panels"
-- nạp lại bản sạch (case err3 đã chạm QSL._panels)
local rclean = QSL.open_slot("large", "lich")
st = rclean.panel
local now_ms = 100000
QSL._now_ms = function() return now_ms end
QSL._pending = {}
QSL.invalidate("large", { x = 0, y = 0, w = 100, h = 100 })
local second = QSL.invalidate("large", { x = 50, y = 50, w = 100, h = 100 })
local pend = QSL._pending["large"]
check(second == false and pend and pend.rect.w == 150 and pend.rect.h == 150,
    "invalidate: gom trong 250ms, gộp rect 150x150")
st.widget = {}
now_ms = now_ms + 300
QSL.flush()
check(QSL._pending["large"] == nil and QSL._flushed["large"]
    and #setdirty_calls >= 1 and setdirty_calls[#setdirty_calls].t == "ui",
    "flush sau 250ms: setDirty ui + xoá pending")

local ran,derr = false, nil
st.ctx.defer(function() ran = true end)
st.ctx.defer(function() error("defer-boom") end)
local okd = pcall(QSL.flush_deferred)
check(okd and ran, "defer: chạy sau vẽ, lỗi defer không lan")

local p40 = QSL.icon_path("lich", "cal", 40)
local p41 = QSL.icon_path("lich", "cal", 41)
local p100 = QSL.icon_path("lich", "cal", 100)
check(p40 and p40:find("cal%-40%-light%.png", 1) and read_all(p40) ~= nil
    and p41 == p40 and p100 and p100:find("cal%-44%-", 1),
    "icon: cỡ gần nhất (41→40, 100→44), file tồn tại")
check(type(st.ctx.files("x")) == "string"
    and st.ctx.files():find("panels/lich", 1, true)
    and st.ctx.store:saveSetting("k", "v")
    and st.ctx.store:readSetting("k", nil) == "v",
    "ctx.files + store: ghi/đọc trong thư mục riêng")

local eb = QSL.error_box("large", "lich", "Mô-đun gặp lỗi")
check(eb.error == true and eb.slot == "large" and eb.message == "Mô-đun gặp lỗi",
    "error_box đúng hình (Mô-đun gặp lỗi + ô)")

--------------------------------------------------------------------------------
-- 6. Màn xem "Quản lý sách" (2-11-qsl-view.lua) — dựng + lỗi + tap đúng tọa độ
--------------------------------------------------------------------------------
-- 6.0 Stage có patch màn xem + nguồn sạch (mọi tương tác qua QSL.*).
local view_src = read_all(STAGE .. "/patches/2-11-qsl-view.lua")
check(view_src ~= nil, "màn xem: stage có patch 2-11-qsl-view.lua")
check(view_src and not view_src:find("loadfile", 1, true)
    and not view_src:find("dofile", 1, true)
    and not view_src:find("panels/lich", 1, true)
    and view_src:find('require("lich")', 1, true) == nil,
    "màn xem: không gọi thẳng mô-đun (sạch loadfile/dofile/require lich)")

-- Stubs UI cho màn xem (device/geometry/gesturerange/font/uimanager mở rộng/
-- infomessage/textwidget/button/container + menu FileManager).
package.preload["device"] = function()
    return { screen = {
        getWidth = function() return 1404 end,
        getHeight = function() return 1872 end,
        scaleBySize = function(_, n) return n end,
    } }
end
package.preload["ui/geometry"] = function()
    return { new = function(_, t)
        t = t or {}
        function t:copy()
            return { x = self.x, y = self.y, w = self.w, h = self.h }
        end
        return t
    end }
end
package.preload["ui/gesturerange"] = function()
    return { new = function(_, t) return t or {} end }
end
package.preload["ui/font"] = function()
    return { getFace = function(_, n, s) return { name = n, size = s } end }
end
-- (ffi/blitbuffer đã preload ở trên, TRƯỚC khi nạp 2-10 → Color8 có hiệu lực)
package.preload["ui/widget/infomessage"] = function()
    local IM = {}
    function IM:new(o)
        o = o or {}
        setmetatable(o, { __index = self })
        self.__index = self
        return o
    end
    return IM
end
local paint_log = {}
local function make_wc()
    local cls = {}
    cls.__index = cls
    function cls:extend(tmpl)
        local sub = tmpl or {}
        setmetatable(sub, { __index = self })
        sub.__index = sub
        return sub
    end
    function cls:new(o)
        o = o or {}
        setmetatable(o, { __index = self })
        if o.init then o:init() end
        return o
    end
    function cls:getSize()
        if self.dimen then return self.dimen end
        return { w = 120, h = 28 }
    end
    function cls:paintTo(bb, x, y)
        self.dimen = self.dimen or {}
        self.dimen.x, self.dimen.y = x, y
        paint_log[#paint_log + 1] = { wgt = self, x = x, y = y }
    end
    return cls
end
package.preload["ui/widget/container/widgetcontainer"] = make_wc
package.preload["ui/widget/container/inputcontainer"] = make_wc
package.preload["ui/widget/textwidget"] = make_wc
-- QSL16: ghi nhận file ảnh ImageWidget đã vẽ (banner kỳ quan phải là PNG thật).

package.preload["ui/widget/button"] = make_wc
-- QSL16: ButtonDialog tối giản để test danh sách Đổi mô-đun (rows giữ nguyên).
package.preload["ui/widget/buttondialog"] = function()
    local BD = {}
    function BD:new(o)
        o = o or {}
        setmetatable(o, { __index = self })
        self.__index = self
        return o
    end
    return BD
end
-- Stub orig TRUNG THỰC (tái hiện đúng thứ tự thật — vá lỗ hổng gate QSL4):
-- orig thật (filemanagermenu.lua:133-883) điền item mặc định rồi TỰ GỌI
-- mergeAndSort + gán tab_item_table Ở CUỐI CHÍNH NÓ. Stub cũ chỉ set cờ nên
-- hook chèn SAU orig vẫn "thấy" item trong menu_items → gate xanh oan.
local function faithful_sort(item_table, order)
    -- Thu gọn MenuSorter:sort: item có mặt trong order → tiêu thụ đúng vị trí
    -- liệt kê; còn sót (orphan) → chèn CUỐI tab theo sorting_hint.
    local tabs = {}
    for tab_id, list in pairs(order) do
        if type(list) == "table" and tab_id ~= "KOMenu:menu_buttons"
                and tab_id ~= "KOMenu:disabled" then
            tabs[tab_id] = {}
            for _, id in ipairs(list) do
                if id ~= "----------------------------" and item_table[id] ~= nil then
                    local e = item_table[id]
                    e.id = id
                    tabs[tab_id][#tabs[tab_id] + 1] = e
                end
            end
            for _, e in ipairs(tabs[tab_id]) do
                if e.id then item_table[e.id] = nil end
            end
        end
    end
    local orphans = {}
    for k, v in pairs(item_table) do
        if type(v) == "table" and v.text then orphans[#orphans + 1] = k end
    end
    table.sort(orphans)
    for _, k in ipairs(orphans) do
        local v = item_table[k]
        v.id = k
        local t = tabs[v.sorting_hint]
        if t then t[#t + 1] = v end
        item_table[k] = nil
    end
    return tabs
end
local function find_in_tabs(tabs, id)
    for tab, list in pairs(tabs or {}) do
        for pos, e in ipairs(list) do
            if type(e) == "table" and e.id == id then return tab, pos end
        end
    end
    return nil
end
local fm_menu_stub = { registered_widgets = {} }
-- Giống FileManagerMenu:registerToMainMenu thật (chống đăng ký trùng).
function fm_menu_stub.registerToMainMenu(self, widget)
    self.registered_widgets = self.registered_widgets or {}
    for _i, w in ipairs(self.registered_widgets) do
        if w == widget then return end
    end
    table.insert(self.registered_widgets, widget)
end
function fm_menu_stub.setUpdateItemTable(self)
    self._orig_called = true
    -- Mô phỏng orig thật: điền item mặc định (KHÔNG reset bảng, KHÔNG biết
    -- qsl_quanly) rồi sort NGAY BÊN TRONG + đóng tab_item_table.
    self.menu_items = self.menu_items or {}
    if self.menu_items.dummy_tool == nil then
        self.menu_items.dummy_tool = { text = "Dummy", sorting_hint = "tools" }
    end
    if self.menu_items.vlcplayer_live == nil then
        self.menu_items.vlcplayer_live = { text = "Live", sorting_hint = "vlcplayer" }
    end
    -- Giống orig thật: gọi addToMainMenu của các widget ĐÃ ĐĂNG KÝ (cuối hàm,
    -- trước mergeAndSort) — để coverbrowser dựng submenu Chế độ hiển thị.
    for _i, widget in ipairs(self.registered_widgets or {}) do
        pcall(widget.addToMainMenu, widget, self.menu_items)
    end
    self.tab_item_table = faithful_sort(self.menu_items, self._test_order or {})
end
package.preload["apps/filemanager/filemanagermenu"] = function()
    return fm_menu_stub
end

-- Event stub (onGesture nhận ges, forward phải bọc Event("Gesture", ges)).
package.preload["ui/event"] = function()
    local Event = {}
    function Event:new(name, ...)
        return { handler = "on" .. name,
            args = { n = select("#", ...), ... } }
    end
    return Event
end

-- Nạp màn xem (hook menu chạy lúc nạp, dùng stub menu).
QSL._panels = {}
QSL._panels_dir = STAGE .. "/panels"
QSL._SlotWidgetClass = nil
local QSLView = dofile(STAGE .. "/patches/2-11-qsl-view.lua")
check(type(QSLView) == "table" and type(QSLView.show) == "function"
    and _G.QSLView == QSLView,
    "màn xem: nạp được, _G.QSLView đã đăng ký")

-- 6.1 Bố cục thuần số đúng §chốt QSL9 (Tab8C 1404x1872).
local VL = QSLView.layout(1404, 1872)
check(VL.left_x == 40 and VL.left_w == 400 and VL.div_x == 465
    and VL.right_x == 490 and VL.right_w == 874,
    "màn xem: ngang chuẩn QSL9 (40/440 | 465 | 490-1364 = 874px sách)")
check(VL.filter_rows == 6 and VL.filter_pitch == 96
    and VL.section_h == 576 and VL.large_h == 576 and VL.small_h == 576,
    "màn xem: dọc 3 khối 1/3 (lọc 6x96 + ô lớn 576 + ô nhỏ 576)")
check(VL.filter_y == 40 and VL.sep1_y == 628 and VL.large_y == 648
    and VL.sep2_y == 1236 and VL.small_y == 1256 and VL.bottom == 1832,
    "màn xem: mốc dọc 1/3 (628/648 · 1236/1256 · đáy 1832)")

-- 6.2 Dựng màn hình + vẽ không sập (2 ô qua nền tảng: ô 2 thời tiết, ô 3 Lịch).
QSL._panels = {}
QSL.set_assignment("large", "dongho")
QSL.set_assignment("small", "lich")
local scr = QSLView.build(1404, 1872)
check(scr ~= nil and scr._slot_widget ~= nil
    and scr._slot_widget_small ~= nil,
    "màn xem: dựng được (ô lớn qua nền tảng + ô nhỏ module QSL17)")
check(scr == nil or scr._swap_button == nil,
    "màn xem: không còn nút Đổi mô-đun trong ô 3 (QSL17)")
local bb2_calls, bb2_bad = {}, 0
-- QSL12: stub paintCircle (tron that) + mo rong mau gradient dai cham.
local bb2 = { paintRect = function(_, x, y, w, h, c)
    bb2_calls[#bb2_calls + 1] = { x = x, y = y, w = w, h = h, c = c }
    local cv = cval(c)
    if type(c) ~= "table"
            or (cv ~= 0x22 and cv ~= 0x77 and cv ~= 0x88 and cv ~= 0x99
                and cv ~= 0xAA and cv ~= 0xBB and cv ~= 0xFF) then
        bb2_bad = bb2_bad + 1
    end
end,
paintCircle = function(_, cx, cy, r, c)
    bb2_calls[#bb2_calls + 1] = { x = cx - r, y = cy - r, w = r * 2,
        h = r * 2, c = c, circle = true, cx = cx, cy = cy, r = r }
    local cv = cval(c)
    if type(c) ~= "table"
            -- QSL17: chấm fg 0x22 (chấm ghi chú Lịch, icon nắng Đồng hồ).
            or (cv ~= 0x22 and cv ~= 0x77 and cv ~= 0x88 and cv ~= 0x99
                and cv ~= 0xAA and cv ~= 0xBB) then
        bb2_bad = bb2_bad + 1
    end
end }
paint_log = {}
local okpaint = scr and pcall(scr.paintTo, scr, bb2, 0, 0)
local bg_ok, vdot_ok, hdot_ok = false, false, false
for _i, c in ipairs(bb2_calls) do
    if c.x == 0 and c.w == VL.right_x and c.h == 1872 then bg_ok = true end
    -- QSL12: duong doc + ngan ngang cot trai = hat TRON O4 (r=2).
    if c.circle and c.r == 2 and c.cx == VL.div_x + 2 then vdot_ok = true end
    if c.circle and c.r == 2 and c.cy == VL.sep1_y + 4
            and c.cx >= VL.left_x + 2
            and c.cx <= VL.left_x + VL.left_w - 2 then
        hdot_ok = true
    end
end
local rows_y = {}
for _i, e in ipairs(paint_log) do
    if type(e.wgt) == "table" and type(e.wgt.text) == "string"
            and e.x == VL.left_x + (VL.filter_pad_x or 12) then
        rows_y[#rows_y + 1] = e.y
    end
end
table.sort(rows_y)
local pitch_ok = (#rows_y == 6)
for i = 2, #rows_y do
    if rows_y[i] - rows_y[i - 1] ~= 96 then pitch_ok = false end
end
check(okpaint and bg_ok and vdot_ok and hdot_ok and bb2_bad == 0,
    "màn xem: vẽ nền nửa trái + chấm tròn 465/ngăn ngang, màu chuẩn")
check(pitch_ok, "màn xem: LỌC 6 dòng dàn đều pitch 96 + canh trái lề 12")
-- QSL9: chữ lọc canh giữa dải dọc (không dồn lên đầu khối).
local first_row_y = rows_y[1]
check(first_row_y ~= nil
    and first_row_y == VL.filter_y + math.floor((VL.filter_pitch - 28) / 2),
    "màn xem: dòng lọc đầu canh giữa dải 96px (y="
    .. tostring(first_row_y) .. ")")

-- 6.2h QSL10 (05/12): TRANG CHỦ — header Nhà/Tìm/chuyển dàn + 3 chế độ + phân chấm.
check(QSLView.MENU_TEXT == "Thư viện",
    "QSL10: menu đổi tên 'Quản lý sách' → 'Thư viện' (C2)")
check(type(QSLView.VIEW_MODES) == "table" and #QSLView.VIEW_MODES == 3
    and QSLView.VIEW_MODES[1] == "qsl" and QSLView.VIEW_MODES[2] == "grid"
    and QSLView.VIEW_MODES[3] == "list",
    "QSL10: 3 chế độ dàn trang qsl/grid/list (C1)")
check(type(VL.header_h) == "number" and VL.header_h > 0
    and type(VL.icon_size) == "number" and VL.icon_size >= 44
    and VL.home_x == VL.search_x - VL.icon_gap - VL.icon_size
    and VL.menu_x == VL.home_x - VL.icon_gap - VL.icon_size,
    "QSL11: header icon nhỏ canh phải (Menu/Nhà/Tìm/kiểu xem)")
check(view_src:find("appbar.menu", 1, true) ~= nil
    and view_src:find("appbar.search", 1, true) ~= nil
    and view_src:find("appbar.filebrowser", 1, true) ~= nil
    and view_src:find("appbar.navigation", 1, true) ~= nil
    and view_src:find("ui/widget/iconwidget", 1, true) ~= nil
    and view_src:find("tap_guard", 1, true) ~= nil,
    "QSL11: header dùng ICON + chống double-tap")
-- 6.2i QSL11: đổi chế độ phải TRẢ dimen full TRƯỚC setDisplayMode (list mất chữ).
local apply_i = view_src:find("function QSLView.apply_view_mode", 1, true)
local restore_before = apply_i and view_src:find("restore_book_area", apply_i, true)
local disp_i = apply_i and view_src:find("setDisplayMode", apply_i, true)
check(restore_before ~= nil and disp_i ~= nil and restore_before < disp_i,
    "QSL11: restore_book_area TRƯỚC setDisplayMode (danh sách dọc dàn đúng)")
-- QSL12: dai cham TRON 5 lop phan hang sach (thay QSL10 vuong).
local row_dot = false
for _i, c in ipairs(bb2_calls) do
    if c.circle and (c.r == 8 or c.r == 7 or c.r == 6 or c.r == 5 or c.r == 3)
            and c.cx and c.cx >= VL.right_x then
        row_dot = true
    end
end
check(row_dot, "QSL13: dải chấm tròn phân hàng sách (r=8/7/6/5/3, vùng phải)")
check(type(QSLView.apply_view_mode) == "function"
    and type(QSLView.cycle_view_mode) == "function"
    and type(QSLView.go_home) == "function"
    and type(QSLView.set_search) == "function"
    and type(QSLView.open_search) == "function",
    "QSL10: có API chuyển dàn / home / tìm kiếm (C1/C3)")
check(view_src:find("switchItemTable", 1, true) ~= nil
    and view_src:find("list_image_meta", 1, true) ~= nil
    and view_src:find("showFiles", 1, true) ~= nil
    and view_src:find("virtualkeyboard", 1, true) ~= nil,
    "QSL10: tìm kiếm lọc tại chỗ + list + boot hook + keyboard inline")

-- 6.2b ctx.text measure: chỉ đo, không vẽ (QSL9 canh giữa khối đồng hồ).
paint_log = {}
local mw, mh = QSL.draw_text(bb2, 0, 0, "Đo chữ", { size = 20, measure = true })
check(mw == 120 and mh == 28 and #paint_log == 0,
    "ctx.text measure: trả (120,28) không vẽ (paint_log rỗng)")

-- 6.2d QSL9d: bìa mosaic PHẢI crop_to_fit (cắt vừa khung ô) — kệ sách 9 ô
-- đồng đều; bìa PDF tỉ lệ lạ không còn cao/thấp lệch nhau (user 04/12).
local function read_mosaic_src()
    local cands = {}
    if type(STAGE) == "string" and STAGE ~= "" then
        -- '-' là ký tự đặc biệt trong Lua pattern → PHẢI escape (%-) khi gsub.
        local root = STAGE:gsub("/platform/android/deploy%-bundle$", "")
        cands[#cands + 1] = root .. "/plugins/coverbrowser.koplugin/mosaicmenu.lua"
        cands[#cands + 1] = STAGE .. "/../../../plugins/coverbrowser.koplugin/mosaicmenu.lua"
    end
    cands[#cands + 1] = "../koreader/plugins/coverbrowser.koplugin/mosaicmenu.lua"
    cands[#cands + 1] = "koreader/plugins/coverbrowser.koplugin/mosaicmenu.lua"
    for _i, c in ipairs(cands) do
        local f = io.open(c, "rb")
        if f then
            local s = f:read("*a")
            f:close()
            if s then return s end
        end
    end
    return nil
end
local msrc = read_mosaic_src()
check(msrc ~= nil
    and msrc:find("crop_to_fit = true", 1, true) ~= nil
    and msrc:find("scale_factor = 0", 1, true) ~= nil
    and msrc:find("BookInfoManager.getCachedCoverSize(bookinfo.cover_w", 1, true) == nil,
    "bìa mosaic: crop_to_fit + scale_factor=0 (bỏ thu-vừa-khung)")

-- 6.2e QSL9e (05/12): 9 ô phải ĐỒNG KÍCH THƯỚC — đo trên máy Tab8C 04/12:
--   bìa thật 259×386 (bị patch 2-rounded-folder-covers ép 2:3) ·
--   FakeCover PDF 226×496 (7/8 bề rộng, cao bằng ô) · folder viền thụt 11px.
check(msrc ~= nil
    and msrc:find("image.width = box_w", 1, true) ~= nil
    and msrc:find("image.stretch_limit_percentage = nil", 1, true) ~= nil,
    "QSL9e: set lại width/scale sau ImageWidget:new (chống StretchingImageWidget)")
check(msrc ~= nil
    and msrc:find("math.floor(dimen.w * 7/8)", 1, true) == nil
    and msrc:find("QSL9f (05/12): outer = hộp bìa 2:3", 1, true) ~= nil,
    "QSL9f: FakeCover = outer hộp 2:3 (bỏ 7/8 + bỏ lấp ô)")
check(msrc ~= nil
    and msrc:find("local margin = Screen:scaleBySize(5) -- make directories less wide", 1, true) == nil
    and msrc:find("QSL9e (05/12): margin 0", 1, true) ~= nil,
    "QSL9e: folder margin=0 (viền sát khung ô)")

-- 6.2g QSL9f (05/12): hộp bìa TỈ LỆ SÁCH 2:3 — user sau QSL9e: "9 ô bằng
-- nhau nhưng tỉ lệ đi theo pdf (chiều dài nhiều hơn)"; mục tiêu: bìa sách
-- cơ bản, cân đối, không quá dài. Cả 3 nhánh phải dùng CÙNG outer hộp 2:3.
check(msrc ~= nil
    and msrc:find("local box_h = math.floor(box_w * 3 / 2)", 1, true) ~= nil
    and msrc:find("local image_size = image:getSize() -- = box_w × box_h", 1, true) ~= nil,
    "QSL9f: hộp bìa 2:3 (box_w×box_h) + bìa thật crop vào hộp")
check(msrc ~= nil
    and select(2, msrc:gsub("width = cover_outer_w", "")) >= 2
    and msrc:find("width = dimen.w", 1, true) == nil,
    "QSL9f: FakeCover + folder = outer hộp 2:3 (không lấp dimen)")
check(msrc ~= nil
    and msrc:find("QSL9f: bọc CenterContainer → folder canh giữa ô lưới", 1, true) ~= nil,
    "QSL9f: folder canh giữa ô (CenterContainer)")

-- 6.2f QSL9e: khối thời tiết PHẢI bold (user 05/12: chữ to rồi nhưng chưa rõ) —
-- đo (fit_size + measure) và vẽ cùng bold để không lệch bề rộng.
local dsrc
do
    local cands = {}
    if type(STAGE) == "string" and STAGE ~= "" then
        local root = STAGE:gsub("/platform/android/deploy%-bundle$", "")
        cands[#cands + 1] = root .. "/panels/dongho/main.lua"       -- nếu stage chứa panels
        cands[#cands + 1] = (root:gsub("/koreader$", ""))
            .. "/deploy/panels/dongho/main.lua"                     -- repo thật (verify.sh mount)
    end
    cands[#cands + 1] = "../deploy/panels/dongho/main.lua"
    cands[#cands + 1] = "deploy/panels/dongho/main.lua"
    cands[#cands + 1] = "/repo/deploy/panels/dongho/main.lua"
    for _i, c in ipairs(cands) do
        local f = io.open(c, "rb")
        if f then
            local s = f:read("*a")
            f:close()
            if s then dsrc = s; break end
        end
    end
end
local n_bold, n_pos = 0, 0
if dsrc then
    local _p = 1
    while true do
        local i = dsrc:find("bold = true", _p, true)
        if not i then break end
        n_bold = n_bold + 1
        _p = i + 1
    end
    n_pos = select(2, dsrc:gsub("measure = true, bold = true", ""))
end
check(dsrc ~= nil and n_bold >= 13 and n_pos >= 6,
    "QSL9e: thời tiết bold cả measure lẫn vẽ (bold=" .. n_bold
        .. " measure+bold=" .. n_pos .. ", cần 13/6)")

-- 6.2c QSL9: lưới sách (FileChooser) thu về vùng phải + forward chạm + trả lại.
local fake_fm = { dirty = 0 }
function fake_fm:handleEvent(ev) self.last_ev = ev; return true end
local fake_ch = {
    dimen = { x = 0, y = 0, w = 1404, h = 1872 },
    inner_dimen = { x = 0, y = 0, w = 1404, h = 1872 },
    page = 2, updates = 0,
}
function fake_ch:updateItems(_sel, norecalc)
    self.updates = self.updates + 1
    self.last_norecalc = norecalc
end
function fake_ch:paintTo(_bb, px, py) self.painted_x = px; self.painted_y = py end
local real_get_fm = QSLView.get_filemanager
QSLView.get_filemanager = function() return fake_fm, fake_ch end
local okba = scr and QSLView.set_book_area(scr, VL)
check(okba and fake_ch.dimen.w == 874 and fake_ch.dimen.h == 1872
    and fake_ch.inner_dimen.w == 874 and fake_ch.inner_dimen.h == 1872
    and fake_ch.updates == 1 and fake_ch._qsl_saved ~= nil
    and fake_ch.last_norecalc == false
    and fake_ch._qsl_offset_x == VL.right_x,
    "9 sách: FileChooser thu về vùng phải 874x1872 + recalc (false) + offset x="
    .. tostring(VL.right_x))
fake_ch:paintTo({}, 0, 0)
local off_paint_ok = (fake_ch.painted_x == VL.right_x)
fake_ch:paintTo({}, 100, 0)
check(off_paint_ok and fake_ch.painted_x == VL.right_x + 100,
    "9 sách: paintTo cộng offset (lưới vẽ từ x=490, không nằm dưới panel)")
local gev = { pos = { x = VL.right_x + 10, y = 900 } }
local okg = scr and pcall(scr.onGesture, scr, gev)
check(okg and fake_fm.last_ev and fake_fm.last_ev.handler == "onGesture"
    and fake_fm.last_ev.args and fake_fm.last_ev.args[1] == gev,
    "9 sách: chạm vùng sách (phải) → forward Event(Gesture) xuống FileManager")
fake_fm.last_ev = nil
if scr then pcall(scr.onGesture, scr, { pos = { x = VL.left_x + 5, y = 900 } }) end
check(fake_fm.last_ev ~= nil and fake_fm.last_ev.handler == "onGesture",
    "9 sách: chạm vùng trái (panel) → forward FM (QSL14: top mở menu stock)")
local okrest = scr and QSLView.restore_book_area(scr)
fake_ch:paintTo({}, 0, 0)
check(okrest and fake_ch.dimen.w == 1404 and fake_ch.updates == 2
    and fake_ch._qsl_saved == nil and fake_ch._qsl_offset_x == nil
    and fake_ch.painted_x == 0,
    "9 sách: đóng panel trả lưới sách full-screen 1404 (offset=0)")
QSLView.get_filemanager = real_get_fm

-- 6.2j QSL15 (05/12): LỌC THẬT 6 preset — trạng thái đọc (BookList.getBookStatus)
-- + collection (ReadCollection) + keyword AND + tap dải lọc + file preset riêng
-- ngoài bundle + pcall khi thiếu module.
local function qsl15_checks()
    local status = {
        ["/books/a.epub"] = "reading",
        ["/books/b.epub"] = "new",
        ["/books/c.pdf"] = "complete",
        ["/books/d.epub"] = "complete",
        ["/books/e.epub"] = "reading",
    }
    package.loaded["ui/widget/booklist"] = nil
    package.preload["ui/widget/booklist"] = function()
        return { getBookStatus = function(p) return status[p] or "new" end }
    end
    package.loaded["readcollection"] = nil
    package.preload["readcollection"] = function()
        local RC = {
            coll = {
                favorites = { ["/books/d.epub"] = { file = "/books/d.epub" } },
                sach_hay = { ["/books/e.epub"] = { file = "/books/e.epub" } },
            },
            default_collection_name = "favorites",
        }
        function RC:isFileInCollection(file, name)
            local c = self.coll[name]
            return c and c[file] and true or false
        end
        function RC:getCollectionsWithFile(file)
            local out = {}
            for n, c in pairs(self.coll) do
                if c[file] then out[n] = true end
            end
            return out
        end
        return RC
    end

    local function book_items()
        return {
            { text = "../", path = "/books" },
            { text = "sub/", path = "/books/sub" },
            { text = "a.epub", path = "/books/a.epub", is_file = true },
            { text = "b.epub", path = "/books/b.epub", is_file = true },
            { text = "c.pdf", path = "/books/c.pdf", is_file = true },
            { text = "d.epub", path = "/books/d.epub", is_file = true },
            { text = "e.epub", path = "/books/e.epub", is_file = true },
        }
    end
    local function filter_ch()
        local c = { item_table = book_items(), title = "ebooks", page = 3,
            updates = 0 }
        function c:switchItemTable(title, tbl, num)
            self.title = title or self.title
            self.item_table = tbl
            self.page = num or 1
            self.updates = self.updates + 1
        end
        return c
    end
    local real_gfm15 = QSLView.get_filemanager
    local ch
    local function reset(idx)
        ch = filter_ch()
        QSLView.get_filemanager = function() return { dirty = 0 }, ch end
        QSLView.active_filter = idx or 1
        QSLView.search_keyword = ""
        return ch
    end

    -- (a) 6 preset đúng thứ tự, key khớp nguồn dữ liệu.
    local keys = {}
    for i = 1, #QSLView.PRESETS do keys[i] = QSLView.PRESETS[i].key end
    check(#QSLView.PRESETS == 6 and table.concat(keys, ",")
            == "all,reading,new,complete,favorite,collection"
        and QSLView.FILTER_ROWS[1] == "Tất cả"
        and QSLView.FILTER_ROWS[6] == "Bộ sưu tập",
        "QSL15: 6 preset đúng thứ tự (all/reading/new/complete/favorite/collection)")

    -- (b..f) từng preset lọc đúng số; thư mục luôn giữ để điều hướng.
    local function names_of()
        local names = {}
        for _i, it in ipairs(ch.item_table or {}) do
            names[#names + 1] = it.text
        end
        return #names, table.concat(names, ",")
    end
    reset(2)
    local ok2 = QSLView.apply_filters()
    local n2, s2 = names_of()
    reset(3)
    local ok3 = QSLView.apply_filters()
    local n3, s3 = names_of()
    reset(4)
    local ok4 = QSLView.apply_filters()
    local n4, s4 = names_of()
    reset(5)
    local ok5 = QSLView.apply_filters()
    local n5, s5 = names_of()
    reset(6)
    local ok6 = QSLView.apply_filters()
    local n6, s6 = names_of()
    check(ok2 and n2 == 4 and s2:find("a.epub", 1, true)
        and s2:find("e.epub", 1, true) and not s2:find("b.epub", 1, true)
        and s2:find("sub/", 1, true),
        "QSL15: preset Đang đọc → 2 sách reading + giữ thư mục (" .. s2 .. ")")
    check(ok3 and n3 == 3 and s3:find("b.epub", 1, true)
        and not s3:find("a.epub", 1, true),
        "QSL15: preset Chưa đọc → chỉ status new (" .. s3 .. ")")
    check(ok4 and n4 == 4 and s4:find("c.pdf", 1, true)
        and s4:find("d.epub", 1, true) and not s4:find("b.epub", 1, true),
        "QSL15: preset Đã xong → sách complete (" .. s4 .. ")")
    check(ok5 and n5 == 3 and s5:find("d.epub", 1, true)
        and not s5:find("e.epub", 1, true),
        "QSL15: preset Yêu thích → chỉ collection favorites (" .. s5 .. ")")
    check(ok6 and n6 == 4 and s6:find("d.epub", 1, true)
        and s6:find("e.epub", 1, true),
        "QSL15: preset Bộ sưu tập → mọi collection (" .. s6 .. ")")

    -- (g) keyword AND preset; xoá keyword giữ preset; preset Tất cả trả đủ.
    reset(4)
    QSLView.apply_filters()
    local n_before = #ch.item_table
    QSLView.set_search("epub")
    local n_kw, s_kw = names_of()
    QSLView.set_search("")
    local n_kw0 = #ch.item_table
    QSLView.set_filter(1)
    local n_all = #ch.item_table
    check(n_before == 4 and n_kw == 1 and s_kw:find("d.epub", 1, true)
        and n_kw0 == 4 and n_all == 7,
        "QSL15: keyword AND preset (4→1→4) + preset Tất cả trả đủ 7 mục ("
        .. n_before .. "/" .. n_kw .. "/" .. n_kw0 .. "/" .. n_all .. ")")

    -- (h) hit-test thuần số + tap thật qua onGesture.
    local VLd = QSLView.layout(1404, 1872)
    check(QSLView.filter_row_at(VLd, VLd.left_x + 5, VLd.filter_y + 5) == 1
        and QSLView.filter_row_at(VLd, VLd.left_x + 5,
            VLd.filter_y + VLd.filter_pitch * 3 + 5) == 4
        and QSLView.filter_row_at(VLd, VLd.right_x + 5, VLd.filter_y + 5) == nil
        and QSLView.filter_row_at(VLd, VLd.left_x + 5, VLd.large_y + 5) == nil,
        "QSL15: hit-test 6 dải lọc (dòng 1/4; ngoài cột/ngoài dải = nil)")
    reset(1)
    local scr15 = QSLView.build(1404, 1872)
    local ok_tap = scr15 and pcall(scr15.onGesture, scr15,
        { pos = { x = VLd.left_x + 20,
            y = VLd.filter_y + VLd.filter_pitch * 4 + 10 } })
    check(ok_tap and QSLView.active_filter == 5
        and scr15 and scr15._active_filter == 5 and #ch.item_table == 3,
        "QSL15: chạm dòng 'Yêu thích' → preset 5 + lọc lại (3 mục)")

    -- (i) vẽ lại dải chọn: setDirty full + dòng chọn đảo màu (nền + fg trắng).
    local bb15 = { calls = {} }
    function bb15.paintRect(_, x, y, w, h, c)
        table.insert(bb15.calls, { x = x, y = y, w = w, h = h, c = c })
    end
    function bb15.paintCircle() end
    local ok15paint = scr15 and pcall(scr15.paintTo, scr15, bb15, 0, 0)
    local active15 = scr15 and scr15._active_filter or 5
    local band_ok = false
    for _i, c in ipairs(bb15.calls) do
        if c.x == VLd.left_x and c.w == VLd.left_w and c.h == VLd.filter_pitch
                and c.y == VLd.filter_y + (active15 - 1) * VLd.filter_pitch then
            band_ok = true
        end
    end
    check(ok15paint and band_ok
        and view_src:find("w.fgcolor = whitec", 1, true) ~= nil
        and view_src:find("Color8(0x22)", 1, true) ~= nil
        and #setdirty_calls >= 1 and setdirty_calls[#setdirty_calls].t == "full",
        "QSL15: dòng chọn đảo màu (nền 0x22 đúng dải + chữ trắng) + setDirty full")

    -- (j) preset lưu file RIÊNG ngoài bundle; bundle không chứa file này.
    local seen_path, seen_store
    package.loaded["luasettings"] = nil
    package.preload["luasettings"] = function()
        return { open = function(_, p)
            seen_path = p
            -- QSL17: giữ store theo path như stub gốc (không fresh mỗi lần
            -- mở) để các test sau vẫn dùng chung assign.lua.
            ls_stores[p] = ls_stores[p] or mem_store()
            seen_store = ls_stores[p]
            return seen_store
        end }
    end
    QSLView.save_filter_state(6)
    check(seen_path ~= nil and seen_path:find("qsl_filter%.lua$") ~= nil
        and not seen_path:find(STAGE, 1, true)
        and seen_store and seen_store:readSetting("preset") == "collection"
        and read_all(STAGE .. "/qsl_filter.lua") == nil,
        "QSL15: preset lưu file riêng ngoài bundle (" .. tostring(seen_path) .. ")")

    -- (k) đổi thư mục → clear state (preset Tất cả + bỏ ảnh chụp item cũ).
    ch._qsl_filter_saved = { title = "x", items = {}, page = 1 }
    QSLView.active_filter = 5
    QSLView.search_keyword = "abc"
    QSLView.clear_search_state()
    check(QSLView.active_filter == 1 and QSLView.search_keyword == ""
        and ch._qsl_filter_saved == nil,
        "QSL15: đổi thư mục → clear state (preset Tất cả + bỏ item cũ)")

    -- (l) thiếu BookList/ReadCollection → pcall, không sập; chỉ còn thư mục.
    package.loaded["ui/widget/booklist"] = nil
    package.preload["ui/widget/booklist"] = function() error("boom") end
    package.loaded["readcollection"] = nil
    package.preload["readcollection"] = function() error("boom") end
    reset(2)
    local ok_safe = QSLView.apply_filters()
    local n_safe = #ch.item_table
    check(ok_safe and n_safe == 2,
        "QSL15: thiếu BookList/ReadCollection → pcall, còn 2 thư mục, không sập")

    -- dọn trạng thái cho các case sau.
    QSLView.get_filemanager = real_gfm15
    QSLView.active_filter = 1
    QSLView.search_keyword = ""
end
qsl15_checks()
QSLView.get_filemanager = real_get_fm
QSLView.active_filter = 1
QSLView.search_keyword = ""
check(view_src:find("ui/widget/booklist", 1, true) ~= nil
    and view_src:find("readcollection", 1, true) ~= nil
    and view_src:find("qsl_filter.lua", 1, true) ~= nil
    and view_src:find("function QSLView.filter_row_at", 1, true) ~= nil
    and view_src:find("function QSLView.apply_filters", 1, true) ~= nil,
    "QSL15: nguồn lọc thật (BookList + ReadCollection + file preset riêng + tap)")

-- 6.2k QSL17 (06/12): ô 2 = thời tiết (cố định), ô 3 = ô mô-đun (Lịch) + nút
-- icon góc + menu "Thêm" bật/tắt trong tab ▶. Bọc function riêng (giới hạn
-- 200 local của Lua 5.1 — bẫy QSL12).
local function qsl17_checks()
    -- (a) Di trú máy QSL16: store {large=lich} chưa có small
    -- → large="dongho", small="lich".
    local st_as = QSL.assign_store()
    local prev_large, prev_small, has_small = nil, false, false
    if st_as then
        local ok1, v1 = pcall(st_as.readSetting, st_as, "large", nil)
        if ok1 then prev_large = v1 end
        local ok2, v2 = pcall(st_as.readSetting, st_as, "small", false)
        if ok2 and v2 ~= false then has_small, prev_small = true, v2 end
        pcall(st_as.saveSetting, st_as, "large", "lich")
        pcall(st_as.delSetting, st_as, "small")
    end
    QSLView._migrated_17 = nil
    pcall(QSLView.migrate_assignments)
    check(QSL.get_assignment("large") == "dongho"
        and QSL.get_assignment("small") == "lich",
        "QSL17: di trú store cũ {large=lich} → large=dongho, small=lich")
    if st_as then
        if prev_large == nil then pcall(st_as.delSetting, st_as, "large")
        else pcall(st_as.saveSetting, st_as, "large", prev_large) end
        if not has_small then pcall(st_as.delSetting, st_as, "small")
        else pcall(st_as.saveSetting, st_as, "small", prev_small) end
    end
    QSLView._migrated_17 = true

    -- (b) Nút icon góc phải-trên ô 3: tọa độ thuần + hit-test.
    local VL17 = QSLView.layout(1404, 1872)
    local c17 = QSLView.small_corner(VL17)
    check(c17 and c17.x == 388 and c17.y == 1264 and c17.s == 44,
        "QSL17: nút góc ô 3 ở (388,1264) cỡ 44")
    check(QSLView.small_corner_hit(VL17, 410, 1280) == true
        and QSLView.small_corner_hit(VL17, 300, 1280) == false
        and QSLView.small_corner_hit(VL17, 410, 1400) == false
        and QSLView.small_corner_hit(VL17, nil, 1280) == false,
        "QSL17: hit-test nút góc (trong/ngoài/trên-dưới/nil)")

    -- (c) Tap nút góc trên màn thật → chooser ô nhỏ; chọn Đồng hồ → gán.
    -- QSL17c: dialog hiện TRỄ 0.5s (chống tap-ma) → tap xong chưa có dialog,
    -- chạy hết callback hẹn giờ mới hiện.
    QSL.set_assignment("small", "lich")
    QSL._view = scr
    QSLView._tap_last = {}
    QSLView._tap_last = {}
    QSLView._chooser_pending = {}
    QSLView._switch_last = {}
    local n0 = #shown_widgets
    local ncbs_c = #scheduled_cbs
    local okc = scr and pcall(scr.onGesture, scr,
        { pos = { x = 410, y = 1286 } })
    check(okc and #shown_widgets == n0,
        "QSL17c: tap nút góc → dialog CHƯA hiện ngay (hẹn 0.5s chống tap-ma)")
    for _i = ncbs_c + 1, #scheduled_cbs do pcall(scheduled_cbs[_i]) end
    local dlg = shown_widgets[#shown_widgets]
    check(#shown_widgets == n0 + 1 and dlg
        and dlg.title == "Đổi mô-đun ô nhỏ",
        "QSL17: tap nút góc → chooser ô nhỏ (sau 0.5s)")
    local pick = nil
    for _, brow in ipairs(dlg and dlg.buttons or {}) do
        for _, b in ipairs(brow) do
            if type(b) == "table" and type(b.text) == "string"
                    and b.text:find("Đồng hồ", 1, true) then
                pick = b
            end
        end
    end
    check(pick ~= nil, "QSL17: chooser ô nhỏ liệt kê Đồng hồ")
    local closed0 = "sentinel-qsl17c"
    closed_widget = closed0
    local ncbs0 = #scheduled_cbs
    local okpick = pick and pcall(pick.callback)
    print("DBG17PICK assign=" .. tostring(QSL.get_assignment("small")))
    for _i = ncbs0 + 1, #scheduled_cbs do pcall(scheduled_cbs[_i]) end
    check(okpick and QSL.get_assignment("small") == "dongho"
        and closed_widget ~= closed0,
        "QSL17: chọn Đồng hồ → gán small=dongho + đóng màn cũ")
    -- QSL17c: tap-ma (chọn cùng target lần 2 ngay) → guard 1.5s chặn rebuild.
    local ncbs_dup = #scheduled_cbs
    local okdup = pick and pcall(pick.callback)
    local nnew_dup = #scheduled_cbs - ncbs_dup
    check(okdup and nnew_dup == 0,
        "QSL17c: chọn trùng target <1.5s → chặn rebuild (tap-ma)")
    QSL.set_assignment("small", "lich")
    QSLView._switch_last = {}

    -- (d) Tap vùng ô 3 (ngày 18-off) → module Lịch nhận onTap (đổi sel).
    scr._view_mode = "qsl"
    QSLView._tap_last = {}
    scr._view_mode = "qsl"
    QSLView._tap_last = {}
    local tnow = os.date("*t")
    local moff = 0
    do
        local st_tmp = QSLView.find_small_panel()
        if st_tmp then
            moff = tonumber(st_tmp.ctx.store:readSetting("moff", 0)) or 0
        end
    end
    local shown = os.date("*t", os.time({ year = tnow.year,
        month = tnow.month + moff, day = 1 }))
    local off = ((tonumber(os.date("%w", os.time({ year = shown.year,
        month = shown.month, day = 1 }))) or 0) + 6) % 7
    local d_want = 18 - off
    local col_w = (off + d_want - 1) % 7
    local row_w = math.floor((off + d_want - 1) / 7)
    local ML17 = QSLView.find_small_panel()
        and QSLView.find_small_panel().module._layout(
            QSLView.find_small_panel().ctx)
    local cell17 = (ML17 and ML17.cell) or 49
    local gx17 = (ML17 and ML17.gx) or 28
    local gy17 = (ML17 and ML17.gy) or 244
    local px17 = VL17.left_x + gx17 + col_w * cell17
        + math.floor(cell17 / 2)
    local py17 = VL17.small_y + gy17 + row_w * cell17
        + math.floor(cell17 / 2)
    local nsd0 = #setdirty_calls
    local okt = scr and pcall(scr.onGesture, scr, { pos = { x = px17, y = py17 } })
    local key17 = string.format("%04d-%02d-%02d", shown.year, shown.month, d_want)
    local st17 = QSLView.find_small_panel()
    local sel17 = st17 and st17.ctx.store:readSetting("sel", nil)
    local sd17 = setdirty_calls[#setdirty_calls]
    check(okt and sel17 == key17
        and sd17 ~= nil and sd17.w == scr,
        "QSL17: tap ngày ô 3 → Lịch đổi sel=" .. tostring(key17)
        .. " + setDirty màn xem")

    -- (e) Lịch ô nhỏ: tháng TO ĐẬM + số ngày TO ĐẬM + viền CHẤM (QSL17).
    local lsrc17 = read_all(STAGE .. "/panels/lich/main.lua") or ""
    check(lsrc17:find("size = 34", 1, true) ~= nil
        and lsrc17:find("Tháng %d/%d", 1, true) ~= nil,
        "QSL17: tháng/năm ô Lịch cỡ 34")
    check(lsrc17:find("math.max(22,", 1, true) ~= nil
        and lsrc17:find("dot_rect(cx, cy, cell, cell)", 1, true) ~= nil,
        "QSL17: số ngày min 22 + viền chấm dot_rect")
    check(lsrc17:find("cell, 2, th.mid", 1, true) == nil
        and lsrc17:find("2, cell, th.mid", 1, true) == nil,
        "QSL17: bỏ viền line 2px (chỉ còn chấm)")
    paint_log = {}
    QSL._panels = {}
    local st_paint = QSL.open_slot("small", "lich",
        { w = 400, h = 576 }).panel
    local bb17_calls = {}
    local bb17 = {
        paintRect = function(_, x, y, w, h, c)
            bb17_calls[#bb17_calls + 1] = { x = x, y = y, w = w, h = h, c = c }
        end,
        paintCircle = function(_, cx, cy, r, c)
            bb17_calls[#bb17_calls + 1] = { circle = true,
                cx = cx, cy = cy, r = r, c = c }
        end,
    }
    QSL.call(st_paint, "paint", st_paint.ctx, bb17, 0, 0, 400, 576)
    local saw_m, saw_m_bold, saw_m_size = false, false, 0
    local ndig, ndig_bold, ndig_size = 0, 0, 0
    local saw_wd, saw_wd_size = false, 0
    for _i, e in ipairs(paint_log) do
        local t = type(e.wgt) == "table" and e.wgt.text or nil
        local fz = type(e.wgt) == "table" and e.wgt.face
            and e.wgt.face.size or 0
        local bd = type(e.wgt) == "table" and e.wgt.bold or false
        if type(t) == "string" then
            if t:find("^Tháng %d+/%d+$") then
                saw_m, saw_m_size = true, fz
                if bd then saw_m_bold = true end
            elseif t:match("^%d+$") then
                ndig = ndig + 1
                if bd then ndig_bold = ndig_bold + 1 end
                if fz >= 22 then ndig_size = ndig_size + 1 end
            elseif t == "T2" or t == "CN" then
                saw_wd, saw_wd_size = true, fz
            end
        end
    end
    check(saw_m and saw_m_bold and saw_m_size == 34,
        "QSL17: tháng/năm cỡ 34 + bold")
    check(ndig >= 28 and ndig_bold == ndig and ndig_size == ndig,
        "QSL17: số ngày min 22 + bold (" .. ndig .. " số)")
    check(saw_wd and saw_wd_size >= 18,
        "QSL17: hàng thứ min 18")
    local ndot, nrect = 0, 0
    for _i, c in ipairs(bb17_calls) do
        if c.circle and c.r == 2 and c.cx and c.cx >= 0 and c.cx <= 400
                and c.cy and c.cy >= 240 and c.cy <= 540 then
            ndot = ndot + 1
        end
        if not c.circle and c.w and c.h and c.w >= 30 and c.h >= 30
                and c.x and c.x >= 0 and c.x <= 400
                and c.y and c.y >= 240 and c.y <= 540 then
            nrect = nrect + 1
        end
    end
    check(ndot > 50 and nrect <= 8,
        "QSL17: viền ô chấm tròn (chấm=" .. ndot .. ") thay line (ô đặc="
        .. nrect .. ")")

    -- (f) Manifest 2 mô-đun dùng được ô small.
    local function read_man(id)
        local f = io.open(STAGE .. "/panels/" .. id .. "/manifest.lua", "rb")
        if not f then return nil end
        local s = f:read("*a")
        f:close()
        local ok, m = pcall(function() return dofile(
            STAGE .. "/panels/" .. id .. "/manifest.lua") end)
        if ok then return m end
        return nil
    end
    local m_lich = read_man("lich")
    local m_dh = read_man("dongho")
    local function allows_small(m)
        if type(m) ~= "table" or type(m.slots) ~= "table" then return false end
        for _, s in ipairs(m.slots) do if s == "small" then return true end end
        return false
    end
    check(allows_small(m_lich) and allows_small(m_dh),
        "QSL17: Lịch + Đồng hồ khai slots small (cho menu Thêm)")

    -- (g) Menu "Thêm" trong tab ▶ (FULL/ELITE) + fallback tools (LITE).
    local m_them = { menu_items = {}, _test_order = {
        ["KOMenu:menu_buttons"] = { "tools", "vlcplayer" },
        tools = { "dummy_tool" },
        vlcplayer = { "vlcplayer_live", "qsl_them" },
    } }
    fm_menu_stub.setUpdateItemTable(m_them)
    local tab_them, pos_them = find_in_tabs(m_them.tab_item_table, "qsl_them")
    check(tab_them == "vlcplayer",
        "QSL17: 'Thêm' nằm trong tab ▶ (vlcplayer)")
    local m_them_lite = { menu_items = {}, _test_order = {
        ["KOMenu:menu_buttons"] = { "tools" },
        tools = { "dummy_tool" },
    } }
    fm_menu_stub.setUpdateItemTable(m_them_lite)
    local tab_lite = find_in_tabs(m_them_lite.tab_item_table, "qsl_them")
    check(tab_lite == "tools",
        "QSL17: LITE mất tab ▶ → 'Thêm' rớt về tools (fallback hint)")
    local it_them = nil
    for _, list in pairs(m_them.tab_item_table or {}) do
        for _, e in ipairs(list or {}) do
            if type(e) == "table" and e.id == "qsl_them" then it_them = e end
        end
    end
    check(it_them and type(it_them.sub_item_table_func) == "function",
        "QSL17: 'Thêm' có submenu động (sub_item_table_func)")
    local sub = it_them and it_them.sub_item_table_func() or {}
    local n_sub, n_mark, has_lich, has_dh = #sub, 0, false, false
    for _, s in ipairs(sub) do
        if type(s) == "table" and type(s.text) == "string" then
            if s.text:find("✓", 1, true) then n_mark = n_mark + 1 end
            if s.text:find("Lịch", 1, true) then has_lich = true end
            if s.text:find("Đồng hồ", 1, true) then has_dh = true end
        end
    end
    check(n_sub >= 2 and n_mark == 1 and has_lich and has_dh,
        "QSL17: 'Thêm' liệt kê Lịch/Đồng hồ + đúng 1 ✓ (" .. n_sub .. " mục)")
    local pick_dh = nil
    for _, s in ipairs(sub) do
        if type(s) == "table" and type(s.text) == "string"
                and s.text:find("Đồng hồ", 1, true) then
            pick_dh = s
        end
    end
    QSL._view = scr
    closed_widget = "sentinel-qsl17g"
    local ok_them = pick_dh and pcall(pick_dh.callback)
    check(ok_them and QSL.get_assignment("small") == "dongho"
        and closed_widget == scr,
        "QSL17: chọn trong 'Thêm' → gán small + đóng màn cũ")
    QSL.set_assignment("small", "lich")
end
qsl17_checks()
case_dir("view-nomain", function(p)
    os.execute('rm "' .. p .. 'lich/main.lua"')
end)
QSL._panels = {}
QSLView._deps = nil
local scr_err = QSLView.build(1404, 1872)
local okpaint_err = scr_err and pcall(scr_err.paintTo, scr_err, bb2, 0, 0)
check(scr_err ~= nil and okpaint_err
    and QSLView.find_small_panel() == nil,
    "gỡ main.lua mô-đun → ô nhỏ báo lỗi, màn không sập (QSL17)")

-- 6.4 Tap đúng tọa độ ô lớn (nút lùi tháng) → Lịch nhận tọa độ tương đối.
QSL._panels_dir = STAGE .. "/panels"
QSL._panels = {}
QSLView._deps = nil
QSL.set_assignment("large", "lich")
local scr3 = QSLView.build(1404, 1872)
local VL3 = QSLView.layout(1404, 1872)
local st3 = QSLView.find_large_panel()
local ML3 = st3 and st3.module._layout(st3.ctx)
local moff0 = st3 and st3.ctx.store:readSetting("moff", 0) or 0
local oktap = scr3 and pcall(scr3.onQSLTapSlot, scr3, nil,
    { pos = { x = 40 + 10, y = VL3.large_y + (ML3 and ML3.nav_y or 190) + 10 } })
local moff1 = st3 and st3.ctx.store:readSetting("moff", 0) or 0
check(scr3 ~= nil and oktap and moff1 == moff0 - 1,
    "tap vùng ô đúng tọa độ → Lịch lùi 1 tháng (moff -1)")

-- 6.5 Đường vào: mục menu FileManager — ĐẦU tab `tools` (tab thứ 3, luôn hiện).
-- Vì sao không phải tab Chức năng: TouchMenuBar đẩy tab cuối sát mép phải
-- (trông như nút ▶) → người dùng không tìm thấy (xác nhận trên Tab8C 04/12).
-- Đi QUA hook + sort thật bên trong orig (không mô phỏng thứ tự ngoài):
-- code cũ (chèn SAU orig) FAIL vì item không bao giờ vào tab_item_table.
local ford65 = dofile(STAGE .. "/settings/filemanager_menu_order.lua")
local order_new = {
    ["KOMenu:menu_buttons"] = { "tools", "vlcplayer" },
    tools = ford65 and ford65.tools or { "qsl_quanly", "dummy_tool" },
    vlcplayer = ford65 and ford65.vlcplayer or { "vlcplayer_live" },
}
local m = { menu_items = {}, _test_order = order_new }
fm_menu_stub.setUpdateItemTable(m)
local qtab, qpos = find_in_tabs(m.tab_item_table, "qsl_quanly")
local entry = qtab and m.tab_item_table[qtab][qpos] or nil
check(m._orig_called and entry and entry.text == "Thư viện"
    and entry.sorting_hint == "tools" and type(entry.callback) == "function",
    "đường vào: mục Thư viện vào tab qua hook+sort thật")
QSL._view = nil
local nshown0 = #shown_widgets
local okcb = entry and pcall(entry.callback)
check(okcb and #shown_widgets == nshown0 + 1,
    "đường vào: bấm mục menu → màn xem hiện (UIManager:show)")
-- 6.5c Vị trí ĐẦU tab tools (new order): sort thật đã tiêu thụ item.
check(qtab == "tools" and qpos == 1,
    "tab tools: qsl_quanly ĐỨNG ĐẦU (tab luôn hiện) qua hook+sort"
    .. " (tab=" .. tostring(qtab) .. " pos=" .. tostring(qpos) .. ")")

-- 6.5b Order file: qsl_quanly ĐẦU `tools`, KHÔNG nằm trong `vlcplayer`.
local ford = dofile(STAGE .. "/settings/filemanager_menu_order.lua")
local ttab = ford and ford.tools
local thead = type(ttab) == "table" and ttab[1] or nil
check(thead == "qsl_quanly",
    "order: qsl_quanly đứng ĐẦU tools (order[1]=" .. tostring(thead) .. ")")
local in_vlc = false
for _i, id in ipairs(ford and ford.vlcplayer or {}) do
    if id == "qsl_quanly" then in_vlc = true end
end
check(not in_vlc,
    "order: qsl_quanly KHÔNG nằm trong vlcplayer (pairs() sẽ chọn tab ngẫu nhiên)")
-- Mô phỏng MenuSorter:sort: item có mặt trong order → bị tiêu thụ ở vị trí liệt
-- kê (không rơi vào nhánh orphan/sorting_hint). sorting_hint="tools" còn lại
-- chỉ là fallback khi order thiếu (máy còn file order cũ).
local orphan_pool = { qsl_quanly = entry }
for _i, id in ipairs(ttab or {}) do
    if orphan_pool[id] then orphan_pool[id] = nil end
end
check(orphan_pool.qsl_quanly == nil and entry and entry.sorting_hint == "tools",
    "order đè hint: qsl_quanly trong order → không orphan; hint tools giữ làm fallback")

-- 6.5d Fallback old order (chưa có qsl trong order): orphan → CUỐI tab tools.
-- Chạy hook + sort thật với order cũ (lọc qsl_quanly khỏi cả tools + vlcplayer).
local vlc_old, tools_cfg_old = {}, {}
for _, id in ipairs(order_new.vlcplayer) do
    if id ~= "qsl_quanly" then vlc_old[#vlc_old + 1] = id end
end
for _, id in ipairs(order_new.tools) do
    if id ~= "qsl_quanly" then tools_cfg_old[#tools_cfg_old + 1] = id end
end
local order_old = {
    ["KOMenu:menu_buttons"] = { "tools", "vlcplayer" },
    tools = tools_cfg_old,
    vlcplayer = vlc_old,
}
local m_old = { menu_items = {}, _test_order = order_old }
fm_menu_stub.setUpdateItemTable(m_old)
local qtab_old, qpos_old = find_in_tabs(m_old.tab_item_table, "qsl_quanly")
local tools_old = m_old.tab_item_table and m_old.tab_item_table.tools or {}
check(qtab_old == "tools" and qpos_old == #tools_old and #tools_old >= 2,
    "fallback old order: qsl_quanly CUỐI tab tools qua hook+sort"
    .. " (tab=" .. tostring(qtab_old) .. " pos=" .. tostring(qpos_old)
    .. " n=" .. tostring(#tools_old) .. ")")

-- 6.5e Đường vào CHÍNH: hàng ĐẦU submenu "Chế độ hiển thị" (coverbrowser).
-- coverbrowser là plugin LÕI trong APK → patch bọc instance qua registerToMainMenu
-- rồi chèn hàng hành động trước nhóm radio. Stub dưới đây bắt chước hợp đồng đó.
local fake_cb = {
    name = "coverbrowser",
    addToMainMenu = function(self2, menu_items)
        menu_items.filemanager_display_mode = {
            text = "Display mode",
            sub_item_table = { { text = "Mosaic" }, { text = "List" } },
        }
    end,
}
fm_menu_stub.registerToMainMenu(fm_menu_stub, fake_cb)
check(#fm_menu_stub.registered_widgets == 1,
    "coverbrowser: đăng ký 1 lần (hook registerToMainMenu hoạt động)")
local mi_dm = {}
local okadd = pcall(fake_cb.addToMainMenu, fake_cb, mi_dm)
local sub_dm = mi_dm.filemanager_display_mode
    and mi_dm.filemanager_display_mode.sub_item_table or {}
local qsl_dm = sub_dm[1]
check(okadd and qsl_dm and qsl_dm.text == "Thư viện"
    and type(qsl_dm.callback) == "function"
    and sub_dm[2] and sub_dm[2].text == "Mosaic",
    "Chế độ hiển thị: 'Thư viện' là hàng ĐẦU, radio gốc giữ nguyên")
QSL._view = nil
local nshown_dm = #shown_widgets
local okdm = qsl_dm and pcall(qsl_dm.callback)
check(okdm and #shown_widgets == nshown_dm + 1,
    "Chế độ hiển thị: bấm 'Thư viện' → màn xem hiện (UIManager:show)")
-- Dựng lại menu (addToMainMenu lần 2): không được nhân đôi hàng QSL.
pcall(fake_cb.addToMainMenu, fake_cb, mi_dm)
local n_qsl_dm = 0
for _i, e in ipairs(sub_dm) do
    if type(e) == "table" and e.text == "Thư viện" then n_qsl_dm = n_qsl_dm + 1 end
end
check(n_qsl_dm == 1, "Chế độ hiển thị: dựng lại menu không nhân đôi mục QSL")
-- Đăng ký trùng coverbrowser: không thêm lần 2 (đúng hợp đồng registerToMainMenu).
fm_menu_stub.registerToMainMenu(fm_menu_stub, fake_cb)
check(#fm_menu_stub.registered_widgets == 1,
    "coverbrowser: đăng ký trùng không thêm lần 2")

-- 6.5f Xoay ngang: layout 3 khối 1/3 (420px) + onScreenResize dựng lại màn mới.
local VLl = QSLView.layout(1872, 1404)
check(VLl.landscape and VLl.left_w == 540 and VLl.div_x == 605
    and VLl.section_h == 420 and VLl.filter_pitch == 70
    and VLl.large_h == 420 and VLl.small_shown == true
    and VLl.small_h == 420,
    "layout ngang: cột 540 + 3 khối 420 (lọc 6x70 + ô lớn 420 + ô nhỏ 420)")
local scr_r = QSLView.build(1404, 1872)
for _i = #scheduled_cbs, 1, -1 do table.remove(scheduled_cbs, _i) end
local okr = scr_r and scr_r:onScreenResize({ w = 1872, h = 1404 })
local n_before_r = #shown_widgets
local cbs = {}
for _i = 1, #scheduled_cbs do cbs[_i] = scheduled_cbs[_i] end
for _i = 1, #cbs do pcall(cbs[_i]) end
local newscr = shown_widgets[#shown_widgets]
check(okr and #shown_widgets == n_before_r + 1 and newscr
    and newscr._layout and newscr._layout.landscape == true
    and newscr._layout.large_h == 420,
    "xoay: onScreenResize dựng lại màn ngang (large_h="
    .. tostring(newscr and newscr._layout and newscr._layout.large_h) .. ")")

-- 6.5g Đồng hồ + thời tiết: ctx.text + ctx.net.fetch_json + cache.
QSL.DEFAULT_ASSIGN.large = "dongho"
QSL._panels = {}
QSL._panels_dir = STAGE .. "/panels"
local c_dh = QSL.open_slot("large", "dongho", { w = 540, h = 900 })
local st_dh = c_dh and c_dh.panel
check(st_dh ~= nil and st_dh.ctx.rect.w == 540 and st_dh.ctx.rect.h == 900,
    "đồng hồ: nạp được, ctx.rect theo geo động 540x900")
paint_log = {}
local okp_dh = st_dh and QSL.call(st_dh, "paint", st_dh.ctx, bb, 0, 0, 540, 900)
local saw_time, saw_wxline = false, false
for _i, e in ipairs(paint_log) do
    local t = type(e.wgt) == "table" and e.wgt.text or nil
    if type(t) == "string" and t:match("^%d%d:%d%d$") then saw_time = true end
    if type(t) == "string"
            and (t:find("Hà Nội", 1, true) or t:find("Thời tiết", 1, true)) then
        saw_wxline = true
    end
end
check(okp_dh and saw_time and saw_wxline,
    "đồng hồ: vẽ giờ HH:MM + dòng thời tiết qua ctx.text")
local wx_before = st_dh and st_dh.ctx.store:readSetting("wx", nil)
if st_dh then
    QSL.call(st_dh, "onTick", st_dh.ctx, os.time())
    QSL.flush_deferred()
end
local wx = st_dh and st_dh.ctx.store:readSetting("wx", nil)
check(wx_before == nil and type(wx) == "table" and wx.temp == 31
    and wx.max == 33 and wx.min == 24,
    "đồng hồ: tải Open-Meteo (stub) + cache wx 31/33/24")
paint_log = {}
if st_dh then QSL.call(st_dh, "paint", st_dh.ctx, bb, 0, 0, 540, 900) end
local saw_temp = false
for _i, e in ipairs(paint_log) do
    local t = type(e.wgt) == "table" and e.wgt.text or nil
    if type(t) == "string" and t:find("31°", 1, true) then saw_temp = true end
end
check(saw_temp, "đồng hồ: dòng thời tiết hiện 31° sau khi tải")
local saw_feel, saw_wind, saw_pop = false, false, false
for _i, e in ipairs(paint_log) do
    local t = type(e.wgt) == "table" and e.wgt.text or nil
    if type(t) == "string" then
        if t:find("Cảm giác 34°", 1, true) and t:find("Ẩm 68%", 1, true) then
            saw_feel = true
        end
        if t:find("Gió 8 km/h", 1, true) then saw_wind = true end
        if t:find("Mưa 20% giờ tới", 1, true) then saw_pop = true end
    end
end
check(saw_feel and saw_wind and saw_pop,
    "đồng hồ: hiện cảm giác/độ ẩm/gió/mưa giờ tới")

-- 6.5h Vẽ lại đúng vùng (bug dòng thời tiết không cập nhật trên máy 04/12).
QSL._panels = {}
QSL._panels_dir = STAGE .. "/panels"
local scr_v = QSLView.build(1404, 1872)
local slot_v = scr_v and scr_v._slot_widget
local okvp = scr_v and pcall(scr_v.paintTo, scr_v, bb, 0, 0)
local VLv = QSLView.layout(1404, 1872)
check(okvp and slot_v and slot_v.dimen
    and slot_v.dimen.x == VLv.left_x and slot_v.dimen.y == VLv.large_y,
    "vẽ lại: dimen ô lớn ghi vị trí thật ("
    .. tostring(slot_v and slot_v.dimen and slot_v.dimen.x) .. ","
    .. tostring(slot_v and slot_v.dimen and slot_v.dimen.y) .. ")")
check(scr_v and QSL._view == scr_v,
    "setDirty: QSL._view = màn xem top-level (ô con không nằm trong window stack)")
QSL._pending = {}
local st_v = QSLView.find_large_panel()
if st_v then st_v.ctx.invalidate() end
local pend = st_v and QSL._pending[st_v.slot]
check(pend and pend.rect and pend.rect.w == VLv.left_w
    and pend.rect.h == VLv.large_h,
    "invalidate(): không rect → mặc định cả ô "
    .. tostring(pend and pend.rect and pend.rect.w) .. "x"
    .. tostring(pend and pend.rect and pend.rect.h))
for _i = #setdirty_calls, 1, -1 do table.remove(setdirty_calls, _i) end
if QSL.flush then QSL.flush(QSL._now_ms() + 1000) end
local sd = setdirty_calls[#setdirty_calls]
check(sd and sd.w == scr_v and sd.r and sd.r.w == VLv.left_w
    and sd.r.x == VLv.left_x,
    "flush ép vượt 250ms: setDirty trên màn xem + vùng ô lớn (không phải ô con)")

-- 6.5i Cấu hình: reload city/unit/ttl + menu Cài đặt "Thời tiết".
if st_dh then
    QSL.call(st_dh, "reload", st_dh.ctx, { city = "hcm", unit = "F", ttl = 900 })
    QSL.flush_deferred()
end
local cfg_city = st_dh and st_dh.ctx.store:readSetting("city", nil)
local cfg_unit = st_dh and st_dh.ctx.store:readSetting("unit", nil)
local cfg_ttl = st_dh and st_dh.ctx.store:readSetting("ttl", nil)
check(cfg_city == "hcm" and cfg_unit == "F" and tonumber(cfg_ttl) == 900,
    "cấu hình: reload lưu city=hcm/unit=F/ttl=900")
local m_cfg = { menu_items = {}, _test_order = {
    ["KOMenu:menu_buttons"] = { "tools", "setting" },
    tools = { "dummy_tool" },
    setting = { "dummy_setting" },
} }
fm_menu_stub.setUpdateItemTable(m_cfg)
-- sorting_hint="setting" → orphan được chèn vào tab setting (menu_items bị sort xoá).
local wm
for _i, e in ipairs(m_cfg.tab_item_table and m_cfg.tab_item_table.setting or {}) do
    if type(e) == "table" and e.text == "Thời tiết" then wm = e end
end
local wm_sub = wm and wm.sub_item_table or {}
check(wm and wm.text == "Thời tiết" and wm.sorting_hint == "setting"
    and #wm_sub == 3 and #(wm_sub[1] and wm_sub[1].sub_item_table or {}) == 5
    and #(wm_sub[2] and wm_sub[2].sub_item_table or {}) == 2
    and #(wm_sub[3] and wm_sub[3].sub_item_table or {}) == 3,
    "Cài đặt: menu Thời tiết 3 nhóm (5 thành phố · 2 đơn vị · 3 tần suất)")
local ok_unit = wm and wm_sub[2] and wm_sub[2].sub_item_table[2]
    and pcall(wm_sub[2].sub_item_table[2].callback)
check(ok_unit, "Cài đặt: đổi °F áp ngay không lỗi")

-- 6.8 QSL13 (05/12): nút header thấp + dải theo bìa thật + hạt lớn + tìm kiếm có ô nhập.
-- Bọc function riêng: chunk chính đã gần giới hạn 200 local của Lua 5.1.
local function qsl13_checks()
    local function band_center(ts, y_lo, y_hi)
        local s, n = 0, 0
        for _i, t in ipairs(ts) do
            if t.cy >= y_lo - 80 and t.cy <= y_hi + 80 then
                s, n = s + t.cy, n + 1
            end
        end
        if n == 0 then return nil end
        return s / n
    end
    local function y_groups(ts)
        local g = {}
        for _i, t in ipairs(ts) do
            local found = false
            for _j, v in ipairs(g) do
                if math.abs(v - t.cy) < 2 then found = true break end
            end
            if not found then g[#g + 1] = t.cy end
        end
        table.sort(g)
        return g
    end
    -- (a) mock dọc (nb_rows=3) → đúng 2 dải, gần công thức candidate A.
    local L1 = QSLView.layout(1404, 1872)
    local s1 = { _view_mode = "qsl" }
    local b1 = QSLView.grid_dot_bands(s1, L1,
        { rows = 3, title_h = 168, item_margin = 10,
            item_height = 560, item_width = 278 })
    local g1 = y_groups(b1)
    local e1 = 168 + 10 + 560 + 5
    local e2 = 168 + 2 * 10 + 560 + 560 + 5
    local c1 = band_center(b1, e1 - 20, e1 + 20)
    local c2 = band_center(b1, e2 - 20, e2 + 20)
    check(#g1 == 10, "QSL13(a): dọc 3 hàng → 2 dải (10 tầng y, got=" .. #g1 .. ")")
    check(c1 ~= nil and c2 ~= nil and math.abs(c1 - e1) <= 15
        and math.abs(c2 - e2) <= 15,
        "QSL13(a): tâm dải gần gap_center A (lệch "
        .. tostring(c1 and math.floor(math.abs(c1 - e1) * 10) / 10)
        .. "/" .. tostring(c2 and math.floor(math.abs(c2 - e2) * 10) / 10)
        .. "px)")
    -- (b) mock ngang (nb_rows=2) → đúng 1 dải (chứng minh không cắt bìa).
    local L2 = QSLView.layout(1872, 1404)
    local s2 = { _view_mode = "qsl" }
    local b2 = QSLView.grid_dot_bands(s2, L2,
        { rows = 2, title_h = 126, item_margin = 10,
            item_height = 620, item_width = 278 })
    local g2 = y_groups(b2)
    local e3 = 126 + 10 + 620 + 5
    local c3 = band_center(b2, e3 - 20, e3 + 20)
    check(#g2 == 5 and c3 ~= nil and math.abs(c3 - e3) <= 15,
        "QSL13(b): ngang 2 hàng → 1 dải (5 tầng y, tâm gần A)")
    -- (c) đọc bìa THẬT: hai hàng y=300 và y=500, cao 100 → tâm dải đúng 400.
    local function frame(y, h)
        return { width = 100, height = h,
            dimen = { x = 500, y = y, w = 100, h = h }, {} }
    end
    local function item(y, h)
        return { { { frame(y, h) } } }
    end
    local function row(y, h)
        return { { {}, item(y, h), {}, item(y, h), {} } }
    end
    local fake_ch = { item_group = { {}, row(300, 100), {}, row(500, 100), {} } }
    local real_get = QSLView.get_filemanager
    QSLView.get_filemanager = function() return nil, fake_ch end
    local bl = QSLView.grid_dot_bands(s1, L1,
        { rows = 3, title_h = 168, item_margin = 10,
            item_height = 560, item_width = 278 })
    QSLView.get_filemanager = real_get
    local gl = y_groups(bl)
    local cl = band_center(bl, 430, 470)
    check(#gl == 5 and cl ~= nil and math.abs(cl - 450) <= 6
        and L1.dot_band_source == "live",
        "QSL13(c): dải theo bìa thật, tâm đúng 450±6 (got="
        .. tostring(cl) .. ")")
    check(view_src:find("function QSLView.live_cover_rows", 1, true) ~= nil,
        "QSL13(c): đọc hàng bìa thật, không đoán công thức")
    -- (d) header: layout lại sau header_h thật + icon hạ xuống đáy dải.
    -- QSL19: +HEADER_DROP (Samsung: icon sát mép trên; 19b nhấc lên 20px
    -- vì đè bìa — vẽ/hit chung L.
    check(QSLView.HEADER_EDGE == 6 and QSLView.HEADER_HIT_PAD == 8
        and QSLView.HEADER_DROP == 30
        and VL.icon_y == VL.header_h - VL.icon_size - 6
            + QSLView.HEADER_DROP,
        "QSL13(d): icon hạ xuống đáy header + DROP 30 (y=" .. tostring(VL.icon_y) .. ")")
    local LH = QSLView.layout(1404, 1872)
    LH.header_h = 200
    QSLView.layout_header(LH, 140)
    check(LH.header_h == 170 and LH.icon_size == 57 and LH.icon_y == 137,
        "QSL13(d): layout_header tính lại icon sau override (+DROP)")
    QSLView.layout_header(LH, 140)
    check(LH.header_h == 170,
        "QSL19: layout_header gọi lại không cộng DROP lần 2")
    check(view_src:find("QSLView.layout_header(L, th)", 1, true) ~= nil,
        "QSL13(d): build dùng header_h thật trước khi layout icon")
    -- (e) tap hụt header ở QSL bị nuốt; grid/list giữ forward xuống FM.
    QSLView._tap_last = {}
    scr._view_mode = "qsl"
    scr._fm = nil
    scr._chooser = nil
    scr._fm = { handleEvent = function() return true end }
    local okm, miss = pcall(scr.onGesture, scr,
        { pos = { x = VL.right_x + 5, y = VL.header_h - 1 } })
    check(okm and miss == true,
        "QSL13(e): tap hut header xa cum icon -> forward FM (QSL14)")
    scr._fm = nil
    local fwd = false
    scr._view_mode = "grid"
    scr._fm = { handleEvent = function() fwd = true return true end }
    local okg = pcall(scr.onGesture, scr,
        { pos = { x = VL.right_x + 5, y = VL.header_h - 1 } })
    check(okg and fwd, "QSL13(e): grid/list giữ forward vùng header")
    scr._view_mode = "qsl"
    scr._fm = nil
    scr._chooser = nil
    -- (f) tìm kiếm: giữ overlay làm lá chắn, nhập rồi bấm Tìm mới lọc.
    local captured = nil
    package.preload["ui/widget/inputdialog"] = function()
        local ID = {}
        function ID:new(o)
            o = o or {}
            setmetatable(o, { __index = self })
            self.__index = self
            captured = o
            return o
        end
        function ID:getInputText() return self._test_input or "" end
        function ID:onShowKeyboard() self._kb = true return true end
        return ID
    end
    local old_view = QSL._view
    local test_scr = { _search_text = "", _view_mode = "qsl" }
    QSL._view = test_scr
    local closed_before = closed_widget
    local ncbs0 = #scheduled_cbs
    local okopen = QSLView.open_search()
    for _i = ncbs0 + 1, #scheduled_cbs do pcall(scheduled_cbs[_i]) end
    local oi = view_src:find("function QSLView.open_search", 1, true)
    local oe = oi and view_src:find("function QSLView.getDeps", oi, true)
    local osrc = (oi and oe) and view_src:sub(oi, oe) or ""
    check(okopen and captured ~= nil and captured.title == "Tìm sách"
        and QSL._view == test_scr and closed_before == closed_widget,
        "QSL13(f): dialog mở trên overlay, overlay không bị đóng")
    check(osrc:find("restore_book_area", 1, true) == nil
        and osrc:find("close, D.UIManager, scr", 1, true) == nil
        and osrc:find("Tìm", 1, true) ~= nil
        and osrc:find("QSLView.set_search", 1, true) ~= nil,
        "QSL13(f): nhập rồi bấm Tìm mới lọc, không đóng overlay trước")
    local findbtn = nil
    for _, brow in ipairs(captured and captured.buttons or {}) do
        for _, b in ipairs(brow) do
            if type(b) == "table" and b.text == "Tìm" then findbtn = b end
        end
    end
    captured._test_input = "sach"
    local okfind = findbtn and pcall(findbtn.callback)
    check(okfind and QSLView.search_keyword == "sach"
        and test_scr._search_text == "sach",
        "QSL13(f): bấm Tìm áp từ khóa vào lưới")
    QSL._view = old_view
    -- (g) 5 lớp lớn: Ø 16/14/12/10/6 · màu 0x77→0xBB · lớp chẵn lệch +12px.
    local dd = QSLView.DOT_BAND_D
    local dc = QSLView.DOT_BAND_C
    check(type(dd) == "table" and #dd == 5 and dd[1] == 16 and dd[2] == 14
        and dd[3] == 12 and dd[4] == 10 and dd[5] == 6
        and type(dc) == "table" and #dc == 5 and dc[1] == 0x77
        and dc[2] == 0x88 and dc[3] == 0x99 and dc[4] == 0xAA
        and dc[5] == 0xBB and QSLView.DOT_BAND_DX == 12
        and QSLView.DOT_PITCH_X == 24,
        "QSL13(g): 5 lớp Ø 16/14/12/10/6 + màu 0x77→0xBB + zic-zac +12px")
    local ev, od = false, false
    for _i, t in ipairs(b1) do
        local off = (t.cx - (L1.right_x + 12)) % 24
        if t.d == 14 or t.d == 10 then
            if off == 12 then ev = true end
        end
        if t.d == 16 or t.d == 12 or t.d == 6 then
            if off == 0 then od = true end
        end
    end
    check(ev and od, "QSL13(g): lớp chẵn lệch +12px, lớp lẻ thẳng nhịp")
    -- (h) hard-rule: khoảng trắng hẹp → giảm lớp/bỏ dải.
    local s3 = { _view_mode = "qsl" }
    local L3 = QSLView.layout(1404, 1872)
    local b3 = QSLView.grid_dot_bands(s3, L3,
        { rows = 3, title_h = 168, item_margin = 4,
            item_height = 60, item_width = 60 })
    local mx = 0
    for _i, t in ipairs(b3) do mx = math.max(mx, t.d) end
    check(#b3 == 0 or mx < 16,
        "QSL13(h): chỗ hẹp → giảm lớp/bỏ dải (maxd=" .. tostring(mx)
        .. " n=" .. tostring(#b3) .. ")")
    -- (i) bẫy crash boot Tab8C 05/12: `Color-cdata ~= nil` trên LuaJIT vẫn gọi
    -- __eq(color=nil) → "blitbuffer.lua:601 attempt to index local 'color'".
    -- Nguồn không được so sánh Color với nil bằng ==/~= (dùng truthiness);
    -- stub C8 host đã gắt như máy thật nên paint thật ở 6.2/6.8 cũng chứng minh.
    check(view_src:find("c8 ~= nil", 1, true) == nil
        and view_src:find("c8 ==", 1, true) == nil
        and view_src:find("col ~= nil", 1, true) == nil
        and view_src:find("dot ~= nil", 1, true) == nil,
        "QSL13(i): không so sánh Color với nil bằng ==/~= (bẫy __eq LuaJIT)")
    -- (j) QSL14: mo sach -> overlay tu dong (broadcast ShowingReader toi moi
    -- widget; khong return true de FM/Menu cung nhan).
    local scrJ = QSLView.build(1404, 1872)
    local closed_before = closed_widget
    local okJ = scrJ and pcall(scrJ.onShowingReader, scrJ)
    check(okJ and closed_widget == scrJ and closed_widget ~= closed_before,
        "QSL14(j): mo sach -> overlay tu dong (UIManager:close)")
    check(view_src:find("ReaderUI.onClose", 1, true) ~= nil
        and view_src:find("_return_after_read", 1, true) ~= nil
        and view_src:find("cls.onSetupShowReader", 1, true) ~= nil,
        "QSL14(j): boc ReaderUI.onClose mo lai trang chu sau khi doc xong")
    -- (k) QSL14: miss GAN cum icon -> nuot (khong goi FM); miss XA + cot
    -- trai -> forward xuong FM (top mo menu stock).
    QSLView._tap_last = {}
    local VLk = scrJ and scrJ._layout or VL
    local fwd_k = false
    if scrJ then
        scrJ._view_mode = "qsl"
        scrJ._fm = { handleEvent = function() fwd_k = true return true end }
        scrJ._chooser = nil
    end
    local gapx = VLk.home_x + (VLk.icon_size or 0) + 13
    local okk1, r1 = pcall(scrJ.onGesture, scrJ,
        { pos = { x = gapx, y = 10 } })
    check(okJ and okk1 and r1 == true and fwd_k == false,
        "QSL14(k): miss gan cum icon -> nuot, khong goi FM")
    fwd_k = false
    -- QSL15: dải LỌC (cột trái, y 40..616) nay là nút chọn preset → tap ở đó
    -- NUỐT + đổi lọc. "Tap top mở menu stock" vẫn đúng ở dải trên lọc (y < 40).
    local okk2, r2 = pcall(scrJ.onGesture, scrJ,
        { pos = { x = 100, y = 10 } })
    check(okJ and okk2 and fwd_k == true,
        "QSL14(k): miss xa cum icon -> forward FM (mo menu stock)")
    fwd_k = false
    local okk3 = pcall(scrJ.onGesture, scrJ,
        { pos = { x = 100, y = 900 } })
    check(okJ and okk3 and fwd_k == true,
        "QSL14(k): tap cot trai -> forward FM (khong mat)")
    if scrJ then scrJ._fm = nil scrJ._chooser = nil end
    -- (l) QSL14: show() co guard chong mo chong.
    QSL._view = nil
    local nshow0 = #shown_widgets
    local okshow1 = QSLView.show()
    local nshow1 = #shown_widgets
    local okshow2 = QSLView.show()
    local nshow2 = #shown_widgets
    check(okshow1 and nshow1 == nshow0 + 1 and okshow2 and nshow2 == nshow1,
        "QSL14(l): show() lan 2 khong mo chong (guard is_open)")
end
qsl13_checks()

-- 6.6 Nút icon góc phải-trên ô 3 + đóng màn.
local corner66 = QSLView.small_corner(VL)
check(corner66 and corner66.x == VL.left_x + VL.left_w - 8 - 44
    and corner66.y == VL.small_y + 8 and corner66.s == 44,
    "ô 3: nút góc phải-trên ô 3 ở (" .. tostring(corner66 and corner66.x)
    .. "," .. tostring(corner66 and corner66.y) .. ") cỡ 44")
QSLView._tap_last = {}
QSLView._chooser_pending = {}
local n_before_corner = #shown_widgets
local ncbs_corner = #scheduled_cbs
local okcorner = scr3 and corner66 and pcall(scr3.onGesture, scr3,
    { pos = { x = corner66.x + 22, y = corner66.y + 22 } })
check(okcorner and #shown_widgets == n_before_corner,
    "ô 3: tap nút góc → dialog hẹn 0.5s (chưa hiện ngay, chống tap-ma)")
for _i = ncbs_corner + 1, #scheduled_cbs do pcall(scheduled_cbs[_i]) end
local dlg_corner = shown_widgets[#shown_widgets]
check(#shown_widgets == n_before_corner + 1 and dlg_corner
    and dlg_corner.title == "Đổi mô-đun ô nhỏ"
    and type(dlg_corner.buttons) == "table" and #dlg_corner.buttons >= 1,
    "ô 3: tap nút góc mở danh sách mô-đun ô nhỏ sau 0.5s (không sập)")
if dlg_corner then
    local _D = QSLView._deps
    if _D and _D.UIManager then
        pcall(_D.UIManager.close, _D.UIManager, dlg_corner)
    end
end
local okclose = scr3 and pcall(scr3.onClose, scr3)
check(okclose and closed_widget == scr3, "đóng màn: onClose → UIManager:close")

-- 6.8 QSL18 (06/12): nút xoay 4 chiều — rect/hit thuần số + next/cycle qua
-- đường stock (broadcast SetRotationMode + lưu fm_rotation_mode) + tap trên
-- màn thật (tap_guard chặn tap-ma) + thoát sách khôi phục chiều đã lưu +
-- reflow hỏng không giết app. Bọc function riêng (giới hạn 200 local Lua 5.1).
local function qsl18_checks()
    if type(QSLView.rot_button_rect) ~= "function"
            or type(QSLView.rot_button_hit) ~= "function"
            or type(QSLView.next_rotation) ~= "function"
            or type(QSLView.cycle_rotation) ~= "function" then
        check(false, "QSL18: thiếu API xoay (rect/hit/next/cycle_rotation)")
        return
    end
    -- Stubs host: Screen:getRotationMode + bắt broadcast + G_reader_settings
    -- (host không có 3 thứ này; impl đọc qua _deps/require/_G nên stub đúng chỗ).
    local D = QSLView.getDeps()
    check(D ~= nil and D.Screen ~= nil and D.UIManager ~= nil,
        "QSL18: có deps Screen/UIManager để giả lập xoay")
    if not (D and D.Screen and D.UIManager) then return end
    local rot_cur = 0
    D.Screen.getRotationMode = function(self) return rot_cur end
    D.Screen.setRotationMode = function(self, m) rot_cur = m end
    local broadcasts = {}
    D.UIManager.broadcastEvent = function(self, ev)
        broadcasts[#broadcasts + 1] = ev
    end
    local saved_settings = {}
    if _G.G_reader_settings == nil then
        _G.G_reader_settings = {
            readSetting = function(self, k, d)
                if saved_settings[k] == nil then return d end
                return saved_settings[k]
            end,
            saveSetting = function(self, k, v)
                saved_settings[k] = v
                return true
            end,
        }
    end
    local function clear_broadcasts()
        for i = #broadcasts, 1, -1 do broadcasts[i] = nil end
    end
    local function last_rot_broadcast()
        for i = #broadcasts, 1, -1 do
            local ev = broadcasts[i]
            if type(ev) == "table" and ev.handler == "onSetRotationMode" then
                local a = ev.args
                if type(a) == "table" then return a[1] end
                return true
            end
        end
        return nil
    end

    -- (a) Hình học 2 chiều: đáy-phải, SÁT MÉP 8px + NHÍCH LÊN 60px (QSL18c:
    -- né góc bìa sách lẫn nút ">" — x = W-s-8, y = H-margin-s-60).
    local LP = QSLView.layout(1404, 1872)
    local LL = QSLView.layout(1872, 1404)
    local rP = QSLView.rot_button_rect(LP)
    local rL = QSLView.rot_button_rect(LL)
    local lift = QSLView.ROT_LIFT or 0
    local edge = QSLView.ROT_EDGE or 0
    check(rP and rP.s == 46 and rP.x == LP.W - 46 - edge
        and rP.y == LP.H - LP.margin - 46 - lift and lift == 60 and edge == 8
        and QSLView.ROT_BUTTON_S == 46,
        "QSL18c: nút xoay dọc né bìa/\">\" (x="
        .. tostring(rP and rP.x) .. ",y=" .. tostring(rP and rP.y)
        .. ",s=46,lift=60,edge=8)")
    check(rL and rL.s == 46 and rL.x == LL.W - 46 - edge
        and rL.y == LL.H - LL.margin - 46 - lift,
        "QSL18c: nút xoay ngang né bìa/\">\" (x="
        .. tostring(rL and rL.x) .. ",y=" .. tostring(rL and rL.y) .. ",s=46)")
    check(QSLView.rot_button_rect(nil) == nil,
        "QSL18: rect(nil) → nil, không sập")

    -- (b) Hit-test: giữa nút trúng; ngoài/kề mép trượt; nil-safe.
    local cxP = rP.x + 23
    local cyP = rP.y + 23
    check(QSLView.rot_button_hit(LP, cxP, cyP) == true,
        "QSL18: hit-test giữa nút xoay → true")
    check(QSLView.rot_button_hit(LP, 0, 0) == false
        and QSLView.rot_button_hit(LP, rP.x - 1, cyP) == false
        and QSLView.rot_button_hit(LP, cxP, rP.y - 1) == false
        and QSLView.rot_button_hit(LP, rP.x + rP.s + 20,
            rP.y + rP.s + 20) == false,
        "QSL18: hit-test ngoài/kề mép nút → false")
    check(QSLView.rot_button_hit(LP, nil, cyP) == false
        and QSLView.rot_button_hit(LP, cxP, nil) == false
        and QSLView.rot_button_hit(nil, cxP, cyP) == false,
        "QSL18: hit-test nil-safe (x/y/L nil → false)")

    -- (c) Chiều kế tiếp vòng 0→1→2→3→0.
    check(QSLView.next_rotation(0) == 1 and QSLView.next_rotation(1) == 2
        and QSLView.next_rotation(2) == 3 and QSLView.next_rotation(3) == 0,
        "QSL18: next_rotation 0→1→2→3→0 (wrap)")

    -- (d) cycle_rotation: đọc Screen + broadcast SetRotationMode + lưu setting.
    rot_cur = 0
    clear_broadcasts()
    local nxt1 = QSLView.cycle_rotation()
    local saved1 = _G.G_reader_settings:readSetting("fm_rotation_mode", nil)
    check(nxt1 == 1 and last_rot_broadcast() == 1 and saved1 == 1,
        "QSL18: cycle 0→1 + broadcast SetRotationMode(1) + lưu fm_rotation_mode")
    rot_cur = 3
    clear_broadcasts()
    local nxt0 = QSLView.cycle_rotation()
    check(nxt0 == 0 and last_rot_broadcast() == 0,
        "QSL18: cycle 3→0 (wrap cuối vòng) + broadcast đúng chiều")

    -- (e) Tap nút xoay trên màn thật → đổi mode; tap đúp nhanh bị chặn lần 2.
    local scrR = QSLView.build(1404, 1872)
    scrR._view_mode = "qsl"
    QSLView._tap_last = {}
    rot_cur = 1
    clear_broadcasts()
    local rR = scrR and QSLView.rot_button_rect(scrR._layout)
    local ncbs_r = #scheduled_cbs
    local okT = scrR and rR and pcall(scrR.onGesture, scrR,
        { pos = { x = rR.x + 23, y = rR.y + 23 } })
    for _i = ncbs_r + 1, #scheduled_cbs do pcall(scheduled_cbs[_i]) end
    local savedR = _G.G_reader_settings:readSetting("fm_rotation_mode", nil)
    check(okT and last_rot_broadcast() == 2 and savedR == 2,
        "QSL18: tap nút xoay trên màn thật → mode 1→2 + lưu setting")
    local nB = #broadcasts
    local okT2 = scrR and rR and pcall(scrR.onGesture, scrR,
        { pos = { x = rR.x + 23, y = rR.y + 23 } })
    check(okT2 and #broadcasts == nB,
        "QSL18: tap đúp nhanh → tap_guard chặn lần 2 (không broadcast thừa)")

    -- (f) Thoát sách khôi phục chiều đã lưu; đã đúng chiều thì không broadcast.
    package.loaded["apps/reader/readerui"] = nil
    local RI = {}
    function RI:onClose() self.closed = true return true end
    package.preload["apps/reader/readerui"] = function() return RI end
    QSLView._rot_before_read = nil
    rot_cur = 2
    local scrO = QSLView.build(1404, 1872)
    local okO = scrO and pcall(scrO.onShowingReader, scrO)
    check(okO and QSLView._rot_before_read == 2,
        "QSL18: mở sách → nhớ chiều hiện tại (_rot_before_read=2)")
    rot_cur = 3
    clear_broadcasts()
    local okC = pcall(RI.onClose, RI)
    check(okC and RI.closed == true and last_rot_broadcast() == 2,
        "QSL18: thoát sách → broadcast đúng chiều đã lưu (2)")
    QSLView._return_after_read = true
    QSLView._rot_before_read = 2
    rot_cur = 2
    clear_broadcasts()
    pcall(RI.onClose, RI)
    check(last_rot_broadcast() == nil,
        "QSL18: chiều hiện tại đã đúng → không broadcast thừa")

    -- (f2) QSL18b: chạm bìa chụp chiều trang chủ; sách không chiều lưu → theo.
    QSLView._rot_at_open = nil
    QSLView._tap_last = {}
    rot_cur = 1
    local scrG = QSLView.build(1404, 1872)
    scrG._view_mode = "qsl"
    local VLg = scrG and scrG._layout
    local okG = scrG and VLg and pcall(scrG.onGesture, scrG,
        { pos = { x = VLg.right_x + 50, y = 500 } })
    check(okG and QSLView._rot_at_open == 1,
        "QSL18b: chạm vùng sách → chụp chiều trang chủ (_rot_at_open=1)")
    -- Mở sách khi doc đã đè chiều 3 → nhớ chiều trang chủ 1 + hẹn theo về 1.
    rot_cur = 3
    clear_broadcasts()
    local ncbs_o = #scheduled_cbs
    local scrO2 = QSLView.build(1404, 1872)
    local okO2 = scrO2 and pcall(scrO2.onShowingReader, scrO2)
    check(okO2 and QSLView._rot_before_read == 1
        and QSLView._rot_at_open == nil,
        "QSL18b: mở sách nhớ chiều trang chủ đã chụp (1), không lấy chiều doc (3)")
    for _i = ncbs_o + 1, #scheduled_cbs do pcall(scheduled_cbs[_i]) end
    check(last_rot_broadcast() == 1,
        "QSL18b: sách không chiều lưu → broadcast theo trang chủ (1)")
    -- Sách ĐÃ lưu chiều (global kopt) → tôn trọng, không broadcast.
    saved_settings["kopt_rotation_mode"] = 0
    QSLView._rot_at_open = 1
    rot_cur = 3
    clear_broadcasts()
    local ncbs_o2 = #scheduled_cbs
    local scrO3 = QSLView.build(1404, 1872)
    pcall(scrO3.onShowingReader, scrO3)
    for _i = ncbs_o2 + 1, #scheduled_cbs do pcall(scheduled_cbs[_i]) end
    check(last_rot_broadcast() == nil,
        "QSL18b: sách đã lưu chiều → không ép theo trang chủ")
    saved_settings["kopt_rotation_mode"] = nil
    check(QSLView.doc_has_saved_rotation() == false,
        "QSL18b: hết chiều lưu → doc_has_saved_rotation=false")

    -- (g) reflow hỏng không giết app.
    local scrG = QSLView.build(1404, 1872)
    local okG1, rG1 = pcall(QSLView.reflow, scrG, 42)
    check(okG1 and (rG1 == false or rG1 == nil),
        "QSL18: reflow dimen hỏng (số) → false/nil, không throw")
    local okG2, rG2 = pcall(QSLView.reflow, nil, nil)
    check(okG2 and (rG2 == false or rG2 == nil),
        "QSL18: reflow scr nil → false/nil, không throw")

    -- (h) Không tăng số file bundle: API xoay nằm gọn trong 2 file có sẵn.
    local n_qsl = 0
    local h = io.popen('ls "' .. STAGE .. '/patches" 2>/dev/null')
    if h then
        for line in h:lines() do
            if line:find("qsl", 1, true) then n_qsl = n_qsl + 1 end
        end
        h:close()
    end
    check(n_qsl == 2,
        "QSL18: không thêm file bundle (patch qsl=" .. n_qsl .. ", cần 2)")
    check(view_src:find("function QSLView.rot_button_rect", 1, true) ~= nil
        and view_src:find("function QSLView.rot_button_hit", 1, true) ~= nil
        and view_src:find("function QSLView.next_rotation", 1, true) ~= nil
        and view_src:find("function QSLView.cycle_rotation", 1, true) ~= nil,
        "QSL18: API xoay nằm trong 2-11-qsl-view.lua (không file mới)")
    -- FIX-01/04 (19/12): gate list-mode + đường SVG nút xoay trong source.
    check(view_src:find("NS ext SKIP list-mode", 1, true) ~= nil
        and view_src:find("dw >= dh * 2", 1, true) ~= nil
        and view_src:find("_rot_icon_widget", 1, true) ~= nil
        and view_src:find("icon-not-found", 1, true) ~= nil,
        "FIX01/04: gate list-mode + IconWidget rotate/fallback trong 2-11")

    -- (i) QSL19: quy tắc lưới màn hẹp (thuần số, không tên máy).
    local ngS = QSLView.narrow_grid(QSLView.layout(1080, 2340))
    check(ngS and ngS.cols == 2 and ngS.rows == 4,
        "QSL19: Samsung 1080x2340 (right_w=550) → lưới 2×4")
    check(QSLView.narrow_grid(QSLView.layout(1404, 1872)) == nil
        and QSLView.narrow_grid(QSLView.layout(1872, 1404)) == nil
        and QSLView.narrow_grid(nil) == nil,
        "QSL19: Tab8C dọc/ngang + nil → giữ stock (không ép cột)")
    -- Trả số cột/hàng stock khi đóng (stub fm/ch giả).
    local real_get19 = QSLView.get_filemanager
    local fake_ch = {
        _qsl_saved = { nb = { cp = 3, rp = 3 } },
        nb_cols_portrait = 2, nb_rows_portrait = 4,
        updateItems = function() end,
    }
    QSLView.get_filemanager = function() return {}, fake_ch end
    local okR19 = pcall(QSLView.restore_book_area, nil)
    QSLView.get_filemanager = real_get19
    check(okR19 and fake_ch.nb_cols_portrait == 3
        and fake_ch.nb_rows_portrait == 3 and fake_ch._qsl_saved == nil,
        "QSL19: đóng màn → trả cột/hàng stock 3×3 + xoá _qsl_saved")

    -- (j) QSL19: tap ô nhỏ (ghi chú) có guard 1.5s chống double-choice.
    local scrN = QSLView.build(1404, 1872)
    scrN._view_mode = "qsl"
    QSLView._tap_last = {}
    local VLn = scrN and scrN._layout
    local ncbs_n = #scheduled_cbs
    local okN1 = scrN and VLn and pcall(scrN.onGesture, scrN,
        { pos = { x = VLn.left_x + 50, y = VLn.small_y + 50 } })
    for _i = ncbs_n + 1, #scheduled_cbs do pcall(scheduled_cbs[_i]) end
    check(okN1 and QSLView._tap_last["snote"] ~= nil,
        "QSL19: tap ô nhỏ lần 1 → qua + ghi dấu guard")
    local okN2 = scrN and VLn and pcall(scrN.onGesture, scrN,
        { pos = { x = VLn.left_x + 50, y = VLn.small_y + 50 } })
    check(okN2,
        "QSL19: tap ô nhỏ lần 2 ngay → vẫn nuốt (guard, không rò FM)")

    -- (l) QSL19d: chấm nhịp VỀ GIỮA icon (user chốt); hàng chấm dài ngăn
    -- header NẰM TRÊN đầu icon (không cắt icon).
    local scrHd = QSLView.build(1080, 2340)
    scrHd._icons = {
        menu = {}, home = {}, search = {}, mode = { qsl = {} },
    }
    for _, k in ipairs({ "menu", "home", "search" }) do
        scrHd._icons[k] = { paintTo = function() end,
            getSize = function() return { w = 10, h = 10 } end }
    end
    scrHd._icons.mode.qsl = { paintTo = function() end,
        getSize = function() return { w = 10, h = 10 } end }
    local VLh2 = scrHd and scrHd._layout
    local dots = {}
    local bbH = {
        paintRect = function() end,
        paintCircle = function(_, cx, cy, r)
            dots[#dots + 1] = { x = cx, y = cy, r = r }
        end,
    }
    local okHd = scrHd and VLh2
        and pcall(QSLView.paint_header, bbH, scrHd, VLh2, 0xFF)
    local want_y = VLh2 and (VLh2.icon_y + math.floor(VLh2.icon_size / 2))
    local n_up, n_mid, n_above = 0, 0, 0
    for _, d in ipairs(dots) do
        if d.r == 2 and d.x > VLh2.menu_x and d.x < VLh2.mode_x then
            if d.y == want_y then n_mid = n_mid + 1 end
        end
        -- Hàng chấm dài ngăn header (r=1): phải nằm TRÊN đầu icon.
        if d.r == 1 and d.x >= VLh2.right_x
                and d.x <= VLh2.W - VLh2.margin then
            if d.y < VLh2.icon_y then n_above = n_above + 1 end
        end
    end
    check(okHd and n_mid == 9 and n_up == 0,
        "QSL19d: 9 chấm nhịp về giữa icon (y=" .. tostring(want_y) .. ")")
    check(okHd and n_above > 0,
        "QSL19d: hàng chấm dài nằm trên đầu icon (n=" .. n_above .. ")")

    -- (k) QSL19: hit-test header theo đáy icon (bằng chứng log Samsung 06/12:
    -- icon vẽ tới iy+sz=234 nhưng zone cũ chỉ tới header_h=190 → nửa dưới
    -- icon rò xuống mở sách, user phải bấm chếch lên mới trúng).
    local LH19 = QSLView.layout(1080, 2340)
    local scrH = QSLView.build(1080, 2340)
    scrH._view_mode = "qsl"
    QSLView._tap_last = {}
    local real_getH = QSLView.get_filemanager
    local menu_fired = false
    QSLView.get_filemanager = function()
        return { menu = { onShowMenu = function() menu_fired = true end } },
            nil
    end
    local okH = scrH and pcall(scrH.onGesture, scrH, { pos = {
        x = LH19.menu_x + math.floor(LH19.icon_size / 2),
        y = LH19.icon_y + math.floor(LH19.icon_size / 2) } })
    QSLView.get_filemanager = real_getH
    check(okH and menu_fired,
        "QSL19: tap giữa thân icon menu → mở menu (không rò)")
    QSLView._tap_last = {}
    menu_fired = false
    QSLView.get_filemanager = function()
        return { menu = { onShowMenu = function() menu_fired = true end } },
            nil
    end
    local okH2 = scrH and pcall(scrH.onGesture, scrH, { pos = {
        x = LH19.menu_x + math.floor(LH19.icon_size / 2),
        y = LH19.icon_y + LH19.icon_size + 20 } })
    QSLView.get_filemanager = real_getH
    check(okH2 and not menu_fired,
        "QSL19: tap dưới đáy icon → không mở menu oan")
    -- Offset mất mà overlay còn sống → tự dựng lại vùng sách, nuốt tap.
    local heal_ch = { _qsl_offset_x = nil, _qsl_saved = {},
        updateItems = function() end }
    QSLView.get_filemanager = function() return {}, heal_ch end
    local VLh = scrH and scrH._layout
    local okHeal = scrH and VLh and pcall(scrH.onGesture, scrH,
        { pos = { x = VLh.right_x + 60, y = 900 } })
    QSLView.get_filemanager = real_getH
    check(okHeal and heal_ch._qsl_offset_x == VLh.right_x,
        "QSL19: offset nil → tự dựng lại vùng sách (off="
        .. tostring(heal_ch._qsl_offset_x) .. ")")
end
qsl18_checks()

-- QSL20-spike (PLAN-QUAN-LY-SACH §8): gáy xuyên thấu các Ô SÁCH.
-- QSL20e (07/12, log-chứng-minh Samsung): ch.layout là focus-layout (KHÔNG
-- phải ô bìa) → neo MosaicMenuItem trong ch.item_group + bọc ch.paintTo.
-- QSL20f (chốt user 07/12): BỎ phản chiếu ngang; gáy = dải dọc mép trái
-- khung rộng 1/12 + xuyên thấu (dimRect); BỎ thư mục (chỉ ô sách).
-- QSL20g (chốt user "đi theo luồng tick %"): bọc paintTo của chính item
-- (cùng pass tick % tiến độ stock); bẫy ffi RGB32 (index dimRect = error).
-- QSL20h (07/12): full-grid mọi ô sách.
-- QSL20i = P2 (07/12, chốt user: góc TRÁI khung vuông — 2--rounded-covers
-- chỉ bo TR/BR): gáy FULL chiều cao khung, bỏ thụt bo góc.
-- QSL20j (§8 gáy xỏ kim): dặm thêm cột chấm Ø3 cách 6px mép phải dải.
-- Bọc function riêng (giới hạn 200 local Lua 5.1 ở main — như lich_checks).
local function qsl20_checks()
    local real_get20 = QSLView.get_filemanager
    local orig_calls, item_orig_calls = 0, 0
    local frame = { dimen = { x = 623, y = 437, w = 150, h = 225 },
        radius = 10 }
    local item = { entry = { file = "a.epub" }, width = 200,
        dimen = { x = 500, y = 300, w = 200, h = 400 },
        paintTo = function(self, b, x, y)
            item_orig_calls = item_orig_calls + 1
        end,
        { { frame } } }
    -- Thư mục "AI study" đứng trước vẫn bị bỏ qua → lấy ô sách.
    local folder = { entry = { path = "AI study" }, width = 200,
        is_directory = true,
        dimen = { x = 200, y = 300, w = 200, h = 400 },
        paintTo = function(self, b, x, y) end }
    local ch = { item_group = { { width = 10 }, folder, { item } },
        paintTo = function(self, b, x, y)
            orig_calls = orig_calls + 1
        end }
    QSLView.get_filemanager = function() return {}, ch end
    local rec, cir = {}, {}
    local bb20 = { paintRect = function(_, x, y, w, h, c)
        rec[#rec + 1] = { op = "rect", x = x, y = y, w = w, h = h }
    end,
        dimRect = function(_, x, y, w, h)
            rec[#rec + 1] = { op = "dim", x = x, y = y, w = w, h = h }
        end,
        paintCircle = function(_, x, y, r, c)
            cir[#cir + 1] = { x = x, y = y, r = r }
        end }
    local D20 = { Blitbuffer = { COLOR_DARK_GRAY = 0x22,
        Color8 = function(_, v) return v end } }
    -- Wrapper lượt item dùng QSLView._deps (như trên máy) → gán tạm.
    QSLView._deps = D20
    pcall(QSLView.paint_ns_spike, bb20, {},
        QSLView.layout(1404, 1872), D20)
    check(ch._ns_spike_grid_wrapped == true,
        "QSL20e-spike: bọc paintTo grid 1 lần (chain sau wrapper offset)")
    check(item._ns_spike_item_wrapped == true,
        "QSL20g: bọc paintTo của chính item (cùng pass tick %)")
    -- Khung stock 150x225 tại (623,437): P2 góc trái vuông → sw=12,
    -- gáy dim full khung (623,437,12,225) — vẽ bù đúng 1 lần.
    -- Xỏ kim: cột chấm Ø3 (r=1) giữa dải cx=629, y=439..659 bước 6 → 37 chấm.
    check(#rec == 1 and rec[1].op == "dim" and rec[1].x == 623
        and rec[1].y == 437 and rec[1].w == 12 and rec[1].h == 225,
        "QSL20i: gáy 1/12 full khung (góc trái vuông), bỏ thư mục")
    local dots = 0
    for _, c in ipairs(cir) do
        if c.x == 633 and c.r == 1 and c.y >= 439 and c.y <= 659
                and (c.y - 439) % 6 == 0 then
            dots = dots + 1
        end
    end
    check(#cir == 37 and dots == 37,
        "QSL20j: cột chấm khâu Ø3 cách 6px MÉP PHẢI dải")
    -- Lượt vẽ của chính item (cùng pass tick %): gọi orig + vẽ gáy 1 lần.
    local n0, item_calls0, c0 = #rec, item_orig_calls, #cir
    pcall(item.paintTo, item, bb20, 0, 0)
    check(item_orig_calls == item_calls0 + 1 and #rec == n0 + 1
        and rec[#rec].op == "dim" and rec[#rec].y == 437
        and rec[#rec].h == 225 and #cir == c0 + 37,
        "QSL20g: lượt item tự vẽ gáy + chấm sau orig (không chồng)")
    -- Grid vẽ lại khi item đã bọc: gọi orig grid, KHÔNG vẽ thêm
    -- (tránh dim chồng làm gáy đậm gấp đôi).
    local n1 = #rec
    pcall(ch.paintTo, ch, bb20, 0, 0)
    check(orig_calls == 1 and #rec == n1,
        "QSL20g: item đã bọc → grid repaint không vẽ chồng")
    -- Thiếu khung → fallback QSL9f (item 200x400 tại (0,0) → outer 200x298
    -- tại (0,51)): sw=16 → gáy dim (0,51,16,298).
    local rec2, item2 = {}, { entry = { file = "b.epub" }, width = 200,
        dimen = { x = 0, y = 0, w = 200, h = 400 },
        paintTo = function(self, b, x, y) end }
    local ch2 = { item_group = { item2 },
        paintTo = function(self, b, x, y) end }
    QSLView.get_filemanager = function() return {}, ch2 end
    local bb22 = { dimRect = function(_, x, y, w, h)
        rec2[#rec2 + 1] = { op = "dim", x = x, y = y, w = w, h = h }
    end,
        paintCircle = function(_, x, y, r, c)
            rec2[#rec2 + 1] = { op = "cir", x = x, y = y, r = r }
        end }
    pcall(QSLView.paint_ns_spike, bb22, {},
        QSLView.layout(1404, 1872), D20)
    local dims2, dots2 = 0, 0
    for _, r in ipairs(rec2) do
        if r.op == "dim" and r.x == 0 and r.y == 51
                and r.w == 16 and r.h == 298 then
            dims2 = dims2 + 1
        end
        if r.op == "cir" and r.x == 14 and r.r == 1
                and r.y >= 53 and r.y <= 341
                and (r.y - 53) % 6 == 0 then
            dots2 = dots2 + 1
        end
    end
    check(dims2 == 1 and dots2 == 49,
        "QSL20i: thiếu khung → fallback QSL9f + cột chấm")
    -- Bẫy thật Samsung 07/12: buffer RGB32 không có dimRect (index là
    -- error) → sọc ngang 1px cách 1px. Khung 150x225 → 113 sọc (y=437..661).
    local rec3 = {}
    local bb23 = { paintRect = function(_, x, y, w, h, c)
        rec3[#rec3 + 1] = { op = "rect", x = x, y = y, w = w, h = h }
    end,
        paintCircle = function(_, x, y, r, c)
            rec3[#rec3 + 1] = { op = "cir", x = x, y = y, r = r }
        end }
    local item3 = { entry = { file = "c.epub" }, width = 200,
        dimen = { x = 500, y = 300, w = 200, h = 400 },
        paintTo = function(self, b, x, y) end,
        { { frame } } }
    local ch3 = { item_group = { item3 },
        paintTo = function(self, b, x, y) end }
    QSLView.get_filemanager = function() return {}, ch3 end
    pcall(QSLView.paint_ns_spike, bb23, {},
        QSLView.layout(1404, 1872), D20)
    local stripes, dots3 = 0, 0
    for _, r in ipairs(rec3) do
        if r.op == "rect" and r.w == 12 and r.h == 1 and r.x == 623
                and r.y >= 437 and r.y < 662
                and (r.y - 437) % 2 == 0 then
            stripes = stripes + 1
        end
        if r.op == "cir" and r.x == 633 and r.r == 1
                and r.y >= 439 and r.y <= 659
                and (r.y - 439) % 6 == 0 then
            dots3 = dots3 + 1
        end
    end
    check(stripes == 113 and dots3 == 37,
        "QSL20g: thiếu dimRect → sọc xuyên thấu + cột chấm")
    -- Cùng bẫy nhưng ác hơn (đúng ffi Samsung): index member lạ là ERROR
    -- chứ không phải nil → lấy member trong pcall riêng mới bắt được.
    local rec4 = {}
    local bb24 = setmetatable({ paintRect = function(_, x, y, w, h, c)
        rec4[#rec4 + 1] = { op = "rect", x = x, y = y, w = w, h = h }
    end,
        paintCircle = function(_, x, y, r, c)
            rec4[#rec4 + 1] = { op = "cir", x = x, y = y, r = r }
        end }, { __index = function() error("no member") end })
    local item4 = { entry = { file = "d.epub" }, width = 200,
        dimen = { x = 500, y = 300, w = 200, h = 400 },
        paintTo = function(self, b, x, y) end,
        { { frame } } }
    local ch4 = { item_group = { item4 },
        paintTo = function(self, b, x, y) end }
    QSLView.get_filemanager = function() return {}, ch4 end
    pcall(QSLView.paint_ns_spike, bb24, {},
        QSLView.layout(1404, 1872), D20)
    local stripes4, dots4 = 0, 0
    for _, r in ipairs(rec4) do
        if r.op == "rect" and r.w == 12 and r.h == 1 and r.x == 623
                and r.y >= 437 and r.y < 662
                and (r.y - 437) % 2 == 0 then
            stripes4 = stripes4 + 1
        end
        if r.op == "cir" and r.x == 633 and r.r == 1
                and r.y >= 439 and r.y <= 659
                and (r.y - 439) % 6 == 0 then
            dots4 = dots4 + 1
        end
    end
    check(stripes4 == 113 and dots4 == 37,
        "QSL20g: index dimRect ném lỗi (ffi) → vẫn sọc + chấm")
    -- QSL20i full-grid: 2 ô sách → 2 gáy full khung
    -- (ô A 150x225 → (623,437,12,225); ô B 120x180 → sw=10 → (300,100,10,180)).
    local rec5 = {}
    local bb25 = { dimRect = function(_, x, y, w, h)
        rec5[#rec5 + 1] = { op = "dim", x = x, y = y, w = w, h = h }
    end,
        paintCircle = function(_, x, y, r, c)
            rec5[#rec5 + 1] = { op = "cir", x = x, y = y, r = r }
        end }
    local frameB = { dimen = { x = 300, y = 100, w = 120, h = 180 } }
    local itemA = { entry = { file = "e.epub" }, width = 200,
        dimen = { x = 0, y = 0, w = 200, h = 400 },
        paintTo = function(self, b, x, y) end,
        { { frame } } }
    local itemB = { entry = { file = "f.epub" }, width = 200,
        dimen = { x = 0, y = 0, w = 200, h = 400 },
        paintTo = function(self, b, x, y) end,
        { { frameB } } }
    local ch5 = { item_group = { itemA, itemB },
        paintTo = function(self, b, x, y) end }
    QSLView.get_filemanager = function() return {}, ch5 end
    pcall(QSLView.paint_ns_spike, bb25, {},
        QSLView.layout(1404, 1872), D20)
    local gotA, gotB, dotsA, dotsB = false, false, 0, 0
    for _, r in ipairs(rec5) do
        if r.op == "dim" and r.x == 623 and r.y == 437
                and r.w == 12 and r.h == 225 then
            gotA = true
        end
        if r.op == "dim" and r.x == 300 and r.y == 100
                and r.w == 10 and r.h == 180 then
            gotB = true
        end
        if r.op == "cir" and r.x == 633 and r.r == 1
                and r.y >= 439 and r.y <= 659
                and (r.y - 439) % 6 == 0 then
            dotsA = dotsA + 1
        end
        if r.op == "cir" and r.x == 308 and r.r == 1
                and r.y >= 102 and r.y <= 278
                and (r.y - 102) % 6 == 0 then
            dotsB = dotsB + 1
        end
    end
    check(gotA and gotB and dotsA == 37 and dotsB == 30
        and itemA._ns_spike_item_wrapped == true
        and itemB._ns_spike_item_wrapped == true,
        "QSL20j: full-grid — gáy + chấm khâu mọi ô sách")
    -- FIX-01 (19/12): list-mode + hình dạng "dòng" → KHÔNG vẽ gáy giả giữa màn.
    local function fix01_draws(mode, dw, dh)
        local saved_mode = QSLView.view_mode
        QSLView.view_mode = mode
        QSLView._deps = D20
        local ndraw = 0
        local bbf = { paintRect = function() ndraw = ndraw + 1 end,
            dimRect = function() ndraw = ndraw + 1 end,
            paintCircle = function() ndraw = ndraw + 1 end }
        local itf = { entry = { file = "fix01.epub" }, width = dw,
            dimen = { x = 24, y = 157, w = dw, h = dh },
            paintTo = function() end }
        local chf = { item_group = { itf }, paintTo = function() end }
        QSLView.get_filemanager = function() return {}, chf end
        pcall(QSLView.paint_ns_spike, bbf, {},
            QSLView.layout(1404, 1872), D20)
        QSLView.view_mode = saved_mode
        return ndraw
    end
    check(fix01_draws("list", 1356, 156) == 0,
        "FIX01: list-mode 1356x156 → không vẽ sọc giả giữa màn")
    check(fix01_draws("qsl", 1356, 156) == 0,
        "FIX01: gate hình dạng dòng dw>=2*dh → không vẽ (mode qsl)")
    check(fix01_draws("grid", 262, 386) > 0,
        "FIX01: ô bìa lưới 262x386 fallback → gáy vẫn vẽ (không regression)")
    -- FIX-04 (19/12): host thiếu IconWidget/rotate.svg → fallback primitives
    -- nguyên vẹn: nền trắng + 4 viền + 2 mũi tên = 7 rect, vòng 21 chấm.
    local recR, cirR = {}, {}
    local bbR = { paintRect = function(_, x, y, w, h)
            recR[#recR + 1] = { x = x, y = y, w = w, h = h }
        end,
        paintCircle = function(_, x, y, r)
            cirR[#cirR + 1] = { x = x, y = y, r = r }
        end }
    QSLView._rot_icon, QSLView._rot_icon_s = nil, nil
    pcall(QSLView.paint_rot_button, bbR, QSLView.layout(1404, 1872), D20)
    check(#recR == 7 and #cirR == 21,
        "FIX04: thiếu SVG → fallback primitives (7 rect + 21 chấm vòng cung)")
    -- first_item: thiếu item_group / toàn widget hẹp / chỉ có thư mục → nil.
    check(QSLView.ns_spike_first_item({}) == nil
        and QSLView.ns_spike_first_item(
            { item_group = { { width = 10 } } }) == nil
        and QSLView.ns_spike_first_item(
            { item_group = { folder } }) == nil,
        "QSL20i: không ô sách → nil (không sập)")
    local okN = pcall(QSLView.paint_ns_spike, nil, nil, nil, nil)
    QSLView.get_filemanager = function() return {}, {} end
    local okN2 = pcall(QSLView.paint_ns_spike, bb20, {},
        QSLView.layout(1404, 1872), D20)
    QSLView._deps = nil
    QSLView.get_filemanager = real_get20
    check(okN and okN2,
        "QSL20-spike: nil-safe (thiếu grid/deps không sập)")
end
qsl20_checks()

-- 6.7 Mọi setDirty phải dùng refreshtype hợp lệ (bẫy thật 04/12: truyền "all"
-- làm update_mode so sánh nil → crash uimanager.lua:1160 khi mở QSL).
local valid_modes = { a2 = 1, fast = 1, ui = 1, partial = 1,
    ["[ui]"] = 1, ["[partial]"] = 1, flashui = 1, flashpartial = 1, full = 1 }
local bad_mode = nil
for _i, c in ipairs(setdirty_calls) do
    if type(c.t) == "string" and not valid_modes[c.t] then bad_mode = c.t end
end
check(bad_mode == nil,
    "setDirty: refreshtype hợp lệ (got=" .. tostring(bad_mode) .. ")")

QSL._panels = {}
QSL._now_ms = nil
QSL._panels_dir = nil

print(string.format("QSL_VERIFY: passed=%d failed=%d", passed, failed))
if failed == 0 then
    print("QSL_VERIFY_OK")
    os.exit(0)
end
os.exit(1)
