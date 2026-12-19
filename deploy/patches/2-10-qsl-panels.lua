--[[--
    QSL — Nền tảng ô mô-đun (slot platform, API v1).

    Khung 2 ô cùng 1 API (DACTAC-API-SLOT-V1):
      large ~450x870 (mặc định: Lịch) · small ~450x300 (mặc định: nút "Đổi mô-đun").
    Gói mô-đun: panels/<id>/{manifest.lua, main.lua, assets/} (TRONG bundle).
    Nền tảng trao ctx đúng DACTAC §2 (theme/icon/storage/invalidate gom+throttle/
    defer/events/quyền), mọi lệnh mô-đun trong pcall + đếm lỗi (3 lần liên tiếp
    → tự tắt + ô báo "Mô-đun gặp lỗi"), từ chối api cao hơn.

    Thứ tự patch (natsort, đã verify thực tế): chạy sau 2-06, trước 20-faded,
    không va chạm upvalue đã biết (2-03 ép mosaic không bọc update).

    An toàn: mọi require ngoài logger đều pcall; lỗi chỉ log warn, KHÔNG giết app.
    Giới hạn nói thẳng (DACTAC §2e): KHÔNG phải sandbox bảo mật thật (Lua đơn
    luồng) — chỉ cài mô-đun bạn tin.

    Test host: deploy/verify/verify-qsl-panels.lua (loader + lỗi + api + throttle).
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

-- Màu cho bb:paintRect PHẢI là Color8 (KOReader đời mới gọi value:getColor8());
-- truyền số Lua sẽ ném "attempt to index a number value" và bị pcall nuốt →
-- ô lớn trắng trơn (bug thật trên Tab8C 04/12, gate cũ xanh oan vì stub nhận số).
-- Host-test không có ffi → giữ số; stub verify tự quy đổi.
local _ok_bb, _BB = pcall(require, "ffi/blitbuffer")
local function color(v)
    if type(v) == "number" and _ok_bb and _BB and _BB.Color8 then
        return _BB.Color8(v)
    end
    return v
end

local QSL = {}
QSL.API_VERSION = 1
QSL.MAX_ERRORS = 3          -- 3 lỗi LIÊN TIẾP → tự tắt (DACTAC §2e)
QSL.INVALIDATE_MS = 250     -- gom + giới hạn tần suất làm tươi (DACTAC §2c)

-- Khung 2 ô — PLACEHOLDER (số cuối chốt khi đo layout thật, PLAN § Nền tảng).
-- QSL17 (06/12, user chốt): ô 2 (large) = Đồng hồ + thời tiết (cố định);
-- ô 3 (small) = ô mô-đun thay được, mặc định Lịch.
QSL.SLOTS = {
    large = { w = 450, h = 870 },
    small = { w = 450, h = 300 },
}
-- Ô mặc định: large = Đồng hồ + thời tiết (QSL7); small = Lịch (QSL17).
QSL.DEFAULT_ASSIGN = { large = "dongho", small = "lich" }

-- QSL16: gán mô-đun THAY ĐƯỢC (ô lớn/nhỏ) — store riêng ngoài bundle.
function QSL.assign_store()
    local ok, LuaSettings = pcall(require, "luasettings")
    if ok and LuaSettings and LuaSettings.open then
        local ok2, st = pcall(LuaSettings.open, LuaSettings,
            QSL.data_dir() .. "/panels/assign.lua")
        if ok2 and st then return st end
    end
    return nil
end

function QSL.get_assignment(slot)
    local default = QSL.DEFAULT_ASSIGN[slot]
    local st = QSL.assign_store()
    if st then
        local ok, v = pcall(st.readSetting, st, slot, default)
        if ok and (v == nil or type(v) == "string") then return v end
    end
    return default
end

function QSL.set_assignment(slot, id)
    local st = QSL.assign_store()
    if not st then return false end
    return pcall(function()
        st:saveSetting(slot, id)
        if st.flush then st:flush() end
    end)
end

-- Danh sách mô-đun dùng được cho 1 slot (quét panels/*/manifest.lua).
function QSL.list_panels(slot)
    local out = {}
    local dir = QSL.panels_dir()
    local names = {}
    local listed = false
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if ok and lfs and type(lfs.dir) == "function" then
        local okd, iter, dobj = pcall(lfs.dir, dir)
        if okd and iter then
            -- lfs.dir trả (iterator, dir_obj) — generic for PHẢI nhận cả 2.
            for f in iter, dobj do names[#names + 1] = f end
            listed = true
        end
    end
    -- Host/verify không có libkoreader-lfs → fallback io.popen (chỉ để liệt kê).
    if not listed and type(io.popen) == "function" then
        local pipe = io.popen('ls -1 "' .. dir .. '" 2>/dev/null')
        if pipe then
            for f in pipe:lines() do names[#names + 1] = f end
            pipe:close()
        end
    end
    table.sort(names)
    for _i, name in ipairs(names) do
        if name ~= "." and name ~= ".." then
            local mp = dir .. "/" .. name .. "/manifest.lua"
            local mf = io.open(mp, "rb")
            if mf then mf:close()
                local okm, m = pcall(dofile, mp)
                if okm and type(m) == "table" and m.id == name and m.name then
                    local okc = QSL.check_manifest(m, slot)
                    if okc then
                        out[#out + 1] = { id = name, name = m.name, icon = m.icon }
                    end
                end
            end
        end
    end
    return out
end

QSL.color = color
QSL.THEME = {
    fg = color(0x22), mid = color(0x77), faint = color(0xAA),
    line_solid = 2, line_dotted = "....",
    font = "Be Vietnam Pro", font_mono = "Noto Sans Mono",
}
QSL.ICON_SIZES = { 32, 38, 40, 44 }
QSL.KNOWN_EVENTS = { ["date:selected"] = true, ["book:opened"] = true,
                     ["filter:changed"] = true }
QSL.KNOWN_NEEDS = { storage = true, network = true, pen = true, audio = true }
QSL.CALL_BUDGET_MS = { init = 200, paint = 500, onTap = 100,
                       onTick = 200, onHide = 100, onEvent = 100 }
-- QSL17d (06/12, đo trên Tab8C): paint Lịch tốn ~125ms (60+ TextWidget +
-- 100+ paintCircle) — budget 100ms cũ biến lần vẽ CHẬM thành "lỗi" → ô xám
-- oan. 500ms vẫn bắt được treo thật (khung e-ink ~1s). Đừng hạ dưới 250ms.
QSL.REQUIRED_FUNCS = { "init", "paint", "onTap" }

QSL._panels = {}   -- [slot..":"..id] = state (QSL17: cùng mô-đun có thể
                     -- nằm ở 2 ô cùng lúc — key theo id sẽ ghi đè lẫn nhau)
QSL._pending = {}  -- [slot] = { t = ms, rect = {...} } (invalidate gom)
QSL._flushed = {}  -- [slot] = rect cuối đã flush (host-test quan sát)
QSL._deferred = {} -- hàng đợi ctx.defer(fn)
QSL._panels_dir = nil -- hook test host ghi đè thư mục panels
-- QSL16: logger lười (tránh upvalue nil lúc nạp patch trên máy — bẫy Tab8C 05/12:
-- log cục bộ chunk không hiện, phải require trực tiếp mới thấy).
local function log_info2(...)
    local ok, LG = pcall(require, "logger")
    if ok and LG and LG.info then LG.info(...) end
end
local function log_warn2(...)
    local ok, LG = pcall(require, "logger")
    if ok and LG and LG.warn then LG.warn(...) end
end

function QSL.panels_dir()
    if QSL._panels_dir then return QSL._panels_dir end
    local ok, DataStorage = pcall(require, "datastorage")
    if ok and DataStorage and DataStorage.getDataDir then
        local ok2, dir = pcall(DataStorage.getDataDir, DataStorage)
        if ok2 and type(dir) == "string" and dir ~= "" then
            return dir .. "/panels"
        end
    end
    return "panels"
end

function QSL.data_dir()
    local ok, DataStorage = pcall(require, "datastorage")
    if ok and DataStorage and DataStorage.getDataDir then
        local ok2, dir = pcall(DataStorage.getDataDir, DataStorage)
        if ok2 and type(dir) == "string" and dir ~= "" then return dir end
    end
    return "."
end

function QSL._now_ms()
    return os.clock() * 1000
end

local function file_exists(path)
    local f = io.open(path, "rb")
    if f then f:close() return true end
    return false
end

--------------------------------------------------------------------------------
-- Manifest (DACTAC §2a + khóa api §2f)
--------------------------------------------------------------------------------
function QSL.check_manifest(m, slot)
    if type(m) ~= "table" then
        return false, "manifest phải trả về table"
    end
    if type(m.id) ~= "string" or #m.id < 1 or #m.id > 32
            or not m.id:match("^[a-z0-9%-]+$") then
        return false, "manifest.id sai (cần [a-z0-9-]{1,32})"
    end
    if type(m.name) ~= "string" or m.name == "" then
        return false, "manifest.name thiếu"
    end
    if type(m.version) ~= "string" or not m.version:match("^%d+%.%d+$") then
        return false, "manifest.version sai (cần dạng x.y)"
    end
    if type(m.api) ~= "number" or m.api ~= math.floor(m.api) then
        return false, "manifest.api phải là số nguyên"
    end
    if m.api < 1 then
        return false, "manifest.api không hợp lệ"
    end
    if m.api > QSL.API_VERSION then
        return false, "Mô-đun '" .. m.name .. "' cần API v" .. tostring(m.api)
            .. " (máy đang v" .. tostring(QSL.API_VERSION)
            .. ") — cập nhật app để dùng."
    end
    if type(m.slots) ~= "table" or #m.slots < 1 then
        return false, "manifest.slots thiếu (cần con của {large, small})"
    end
    local allows = false
    for i = 1, #m.slots do
        if m.slots[i] ~= "large" and m.slots[i] ~= "small" then
            return false, "manifest.slots chứa ô lạ: " .. tostring(m.slots[i])
        end
        if m.slots[i] == slot then allows = true end
    end
    if not allows then
        return false, "Mô-đun '" .. m.name .. "' không hỗ trợ ô " .. tostring(slot)
    end
    local needs = m.needs
    if needs == nil then needs = {} end
    if type(needs) ~= "table" then
        return false, "manifest.needs phải là table bool"
    end
    for k, v in pairs(needs) do
        if not QSL.KNOWN_NEEDS[k] then
            return false, "manifest.needs chứa quyền lạ: " .. tostring(k)
        end
        if type(v) ~= "boolean" then
            return false, "manifest.needs." .. tostring(k) .. " phải là bool"
        end
    end
    if type(m.icon) ~= "string" or m.icon == "" then
        return false, "manifest.icon thiếu (tên trong bộ modern, không đuôi)"
    end
    if m.min_size ~= nil then
        if type(m.min_size) ~= "table" or type(m.min_size.w) ~= "number"
                or type(m.min_size.h) ~= "number" then
            return false, "manifest.min_size sai (cần {w, h} số)"
        end
    end
    if m.events ~= nil then
        if type(m.events) ~= "table" then
            return false, "manifest.events phải là mảng string"
        end
        for i = 1, #m.events do
            if not QSL.KNOWN_EVENTS[m.events[i]] then
                return false, "manifest.events chứa sự kiện lạ: "
                    .. tostring(m.events[i])
            end
        end
    end
    return true
end

--------------------------------------------------------------------------------
-- ctx (DACTAC §2c + §2d) — chỉ trao đúng bảng API giới hạn
--------------------------------------------------------------------------------
function QSL.icon_path(id, name, size, variant)
    size = tonumber(size) or 40
    variant = variant == "inv" and "inv" or "light"
    local best, best_d = QSL.ICON_SIZES[1], math.huge
    for i = 1, #QSL.ICON_SIZES do
        local d = math.abs(QSL.ICON_SIZES[i] - size)
        if d < best_d then best, best_d = QSL.ICON_SIZES[i], d end
    end
    local p = QSL.panels_dir() .. "/" .. id .. "/assets/icons/"
        .. name .. "-" .. tostring(best) .. "-" .. variant .. ".png"
    if file_exists(p) then return p end
    return nil
end

-- QSL16 (05/12): API ảnh CHUNG cho mô-đun (banner Lịch…): chỉ đọc file trong
-- panels/<id>/assets/img/ — không cho thoát thư mục. Dùng ImageWidget, cache
-- theo path+w+h (không tạo widget mới mỗi lần vẽ).
function QSL.asset_path(id, name)
    if type(name) ~= "string" or name == "" then return nil end
    name = name:gsub("%.%.", ""):gsub("^/+", "")
    if name:sub(-4) ~= ".png" then name = name .. ".png" end
    local p = QSL.panels_dir() .. "/" .. tostring(id) .. "/assets/img/" .. name
    if file_exists(p) then return p end
    return nil
end

local _png_cache = {}
function QSL.paint_png(path, bb, x, y, w, h)
    if not (path and bb) then return false end
    w = math.max(1, math.floor(tonumber(w) or 0))
    h = math.max(1, math.floor(tonumber(h) or 0))
    if w <= 0 or h <= 0 then return false end
    local key = path .. "|" .. w .. "x" .. h
    local img = _png_cache[key]
    if not img then
        local okw, ImageWidget = pcall(require, "ui/widget/imagewidget")
        if not okw or not ImageWidget then return false end
        local okn, widget = pcall(ImageWidget.new, ImageWidget, {
            file = path, width = w, height = h, scale_factor = 0,
        })
        if not okn or not widget then return false end
        img = widget
        _png_cache[key] = img
    end
    return (pcall(img.paintTo, img, bb, x, y))
end

function QSL.paint_image(id, bb, x, y, name, w, h)
    local path = QSL.asset_path(id, name)
    if not path then return false end
    return QSL.paint_png(path, bb, x, y, w, h)
end

local function mem_store()
    local data = {}
    return {
        readSetting = function(_, k, d) if data[k] == nil then return d end return data[k] end,
        saveSetting = function(_, k, v) data[k] = v return true end,
        delSetting = function(_, k) data[k] = nil end,
        has = function(_, k) return data[k] ~= nil end,
        flush = function(_) return true end,
        _mem = true,
    }
end

function QSL.open_store(id)
    local ok, LuaSettings = pcall(require, "luasettings")
    if ok and LuaSettings and LuaSettings.open then
        local path = QSL.data_dir() .. "/panels/" .. id .. ".lua"
        local ok2, st = pcall(LuaSettings.open, LuaSettings, path)
        if ok2 and st then return st end
        log_warn("qsl-panels: không mở được store " .. path .. " → dùng bộ nhớ tạm")
    end
    return mem_store()
end

function QSL.panel_files_dir(id)
    local dir = QSL.data_dir() .. "/panels/" .. id
    local ok, util = pcall(require, "util")
    if ok and util and util.makePath then
        pcall(util.makePath, dir)
    else
        os.execute('mkdir -p "' .. dir .. '" 2>/dev/null')
    end
    return dir
end

-- Vẽ chữ lên bb trong rect của ô (API v1 mở rộng QSL7). Mô-đun KHÔNG tự
-- require Font/TextWidget — chỉ gọi ctx.text. Trả (w, h) để canh giữa.
-- opt: { size, face, color, bold, align = "left"|"center"|"right", width,
--        measure = true }  -- measure: chỉ đo (w,h), KHÔNG vẽ (QSL9: canh giữa khối)
function QSL.draw_text(bb, x, y, text, opt)
    opt = opt or {}
    if not bb or text == nil then return 0, 0 end
    local okf, Font = pcall(require, "ui/font")
    local okw, TextWidget = pcall(require, "ui/widget/textwidget")
    if not (okf and okw and Font and TextWidget) then return 0, 0 end
    -- opt.size là PIXEL THẬT trong rect; Font:getFace nhận đơn vị dp rồi tự
    -- nhân Screen:scaleBySize (Tab8C 300dpi ≈ ×2.2) → phải chia lại, không thì
    -- chữ phóng to gấp ~2 lần và tràn khỏi ô (bug thấy trên máy 04/12).
    local sc = 1
    local okD, Device = pcall(require, "device")
    if okD and Device and Device.screen and Device.screen.scaleBySize then
        local oks, v = pcall(Device.screen.scaleBySize, Device.screen, 1)
        if oks and tonumber(v) and tonumber(v) > 0 then sc = tonumber(v) end
    end
    local size_px = tonumber(opt.size) or 20
    local size_dp = math.max(4, math.floor(size_px / sc + 0.5))
    local okface, face = pcall(Font.getFace, Font, opt.face or "cfont", size_dp)
    if not okface or not face then return 0, 0 end
    local oknew, w = pcall(TextWidget.new, TextWidget, {
        text = tostring(text),
        face = face,
        fgcolor = opt.color or QSL.THEME.fg,
        bold = opt.bold,
    })
    if not oknew or not w then return 0, 0 end
    -- QSL16: cắt bằng "…" khi có max_width (ghi chú lịch 1 dòng).
    if tonumber(opt.max_width) and tonumber(opt.max_width) > 0 then
        w.max_width = tonumber(opt.max_width)
        w.truncate_with_ellipsis = true
    end
    local tw, th = opt.size or 20, opt.size or 20
    local oks, sz = pcall(w.getSize, w)
    if oks and type(sz) == "table" then
        tw, th = sz.w or tw, sz.h or th
    end
    local px, py = x, y
    if opt.align == "center" and opt.width then
        px = x + math.floor((opt.width - tw) / 2)
    elseif opt.align == "right" and opt.width then
        px = x + opt.width - tw
    end
    -- measure: chỉ trả kích thước, không vẽ (dùng canh giữa khối trước khi vẽ).
    if opt.measure then
        if w.free then pcall(w.free, w) end
        return tw, th
    end
    local okp = pcall(w.paintTo, w, bb, px, py)
    if w.free then pcall(w.free, w) end
    if not okp then return 0, 0 end
    return tw, th
end

function QSL.make_ctx(state, manifest, geo)
    local needs = manifest.needs or {}
    local slot_geo = geo or QSL.SLOTS[state.slot] or { w = 450, h = 300 }
    local ctx = {
        slot = state.slot,
        rect = { x = 0, y = 0, w = slot_geo.w, h = slot_geo.h },
        theme = QSL.THEME,
        store = QSL.open_store(state.id),
        _slot = state.slot,
        _id = state.id,
    }
    ctx.icon = function(name, size, variant)
        return QSL.icon_path(state.id, name, size, variant)
    end
    ctx.files = function(rel)
        local base = QSL.panel_files_dir(state.id)
        if rel and rel ~= "" then return base .. "/" .. rel end
        return base
    end
    ctx.invalidate = function(rect)
        -- Không truyền rect → cả ô (trước đây {0,0,0,0} → setDirty 0px = mất).
        QSL.invalidate(state.slot, rect or {
            x = 0, y = 0, w = slot_geo.w, h = slot_geo.h,
        })
    end
    ctx.defer = function(fn)
        if type(fn) == "function" then QSL._deferred[#QSL._deferred + 1] = fn end
    end
    ctx.emit = function(name, data) QSL.emit(name, data) end
    -- Vẽ chữ trong rect (không cần biết Font/TextWidget của KOReader).
    ctx.text = function(bb, tx, ty, text, opt)
        return QSL.draw_text(bb, tx, ty, text, opt)
    end
    -- QSL16: ảnh asset trong bundle (banner Lịch) + icon modern tự chọn cỡ.
    ctx.image = function(bb, ix, iy, name, iw, ih)
        return QSL.paint_image(state.id, bb, ix, iy, name, iw, ih)
    end
    ctx.icon_paint = function(bb, ix, iy, name, size, variant)
        local p = QSL.icon_path(state.id, name, size, variant)
        if not p then return false end
        local s = math.max(8, math.floor(tonumber(size) or 40))
        return QSL.paint_png(p, bb, ix, iy, s, s)
    end
    ctx.notify = function(msg) QSL.say(tostring(msg)) end
    -- QSL16: hộp nhập chữ chuẩn. Plugin voiceinput đã patch InputDialog.show
    -- → tự thêm nút "Nói"; mô-đun không cần API audio riêng cho ghi chú giọng.
    ctx.text_input = function(opts, cb)
        opts = opts or {}
        -- KHÔNG bọc ctx.defer: callback nút (ButtonDialog) xong không ai xả
        -- hàng đợi (bẫy Tab8C 05/12: hộp nhập không bao giờ hiện). Bên trong
        -- đã hẹn 0.5s né tap-ma nên show trực tiếp an toàn.
        do
            local okU, UIManager = pcall(require, "ui/uimanager")
            local okI, InputDialog = pcall(require, "ui/widget/inputdialog")
            if not (okU and okI and UIManager and InputDialog) then
                if type(cb) == "function" then cb(nil, "thiếu InputDialog") end
                return
            end
            local dlg
            local function finish(txt)
                -- QSL19: log đóng hộp nhập (truy vết hộp treo).
                log_info("qsl-panels: text_input đóng '"
                    .. tostring(opts.title or "") .. "' len="
                    .. tostring(txt and #txt or -1))
                if dlg then pcall(UIManager.close, UIManager, dlg) end
                if type(cb) == "function" then cb(txt) end
            end
            local okn, err = pcall(function()
                dlg = InputDialog:new{
                    title = opts.title or "Ghi chú",
                    input = opts.input or "",
                    input_hint = opts.hint or "",
                    deny_keyboard_hiding = true,
                    buttons = { {
                        { text = "Huỷ", id = "close",
                          callback = function() finish(nil) end },
                        { text = "Lưu", is_enter_default = true,
                          callback = function()
                              local txt = ""
                              if dlg and type(dlg.getInputText) == "function" then
                                  local okt, t = pcall(dlg.getInputText, dlg)
                                  if okt then txt = t or "" end
                              end
                              finish(txt)
                          end },
                    } },
                }
            end)
            if not okn or not dlg then
                log_warn2("qsl-panels: text_input lỗi: " .. tostring(err))
                if type(cb) == "function" then cb(nil, "không mở được hộp nhập") end
                return
            end
            -- Trễ 0.5s né tap-ma Tab8C (bài học open_search QSL14).
            local show = function()
                pcall(UIManager.show, UIManager, dlg)
                if type(dlg.onShowKeyboard) == "function" then
                    pcall(dlg.onShowKeyboard, dlg)
                end
            end
            if UIManager.scheduleIn then
                pcall(UIManager.scheduleIn, UIManager, 0.5, show)
            else
                show()
            end
        end
    end
    -- QSL16: menu chọn nhanh (ButtonDialog). items = { {nhãn, khoá}, ... }.
    ctx.choice = function(title, items, cb)
        if type(items) ~= "table" or #items == 0 then return end
        ctx.defer(function()
            local okU, UIManager = pcall(require, "ui/uimanager")
            local okB, ButtonDialog = pcall(require, "ui/widget/buttondialog")
            if not (okU and okB and UIManager and ButtonDialog) then
                if type(cb) == "function" then cb(nil, "thiếu ButtonDialog") end
                return
            end
            local rows, cur = {}, {}
            local dlg
            for i, it in ipairs(items) do
                local key = (type(it) == "table" and it[2]) or i
                cur[#cur + 1] = {
                    text = tostring(type(it) == "table" and it[1] or it),
                    callback = function()
                        -- QSL19: log chọn (truy vết double-choice → hộp chồng).
                        log_info("qsl-panels: choice chọn '"
                            .. tostring(key) .. "'")
                        if dlg then pcall(UIManager.close, UIManager, dlg) end
                        if type(cb) == "function" then cb(key) end
                    end,
                }
                if #cur == 2 then rows[#rows + 1] = cur; cur = {} end
            end
            if #cur > 0 then rows[#rows + 1] = cur end
            local okn, err = pcall(function()
                dlg = ButtonDialog:new{ title = title, buttons = rows }
            end)
            if not okn or not dlg then
                log_warn2("qsl-panels: choice lỗi: " .. tostring(err))
                if type(cb) == "function" then cb(nil, "không mở được menu") end
                return
            end
            -- Trễ 0.5s né tap-ma Tab8C (bài học open_search QSL14: tap thứ 2
            -- tới khi dialog vừa mở sẽ bị onTapOutside đóng ngay).
            -- QSL19: log mở/đóng để truy vết hộp treo (Samsung: lưu xong
            -- hộp không đóng — log sạch nên thêm dấu vết ở mọi nhánh).
            local show = function()
                log_info("qsl-panels: choice mở '" .. tostring(title) .. "'")
                pcall(UIManager.show, UIManager, dlg)
            end
            if UIManager.scheduleIn then
                pcall(UIManager.scheduleIn, UIManager, 0.5, show)
            else
                show()
            end
        end)
    end
    -- Dịch vụ theo quyền — chỉ trao khi manifest khai báo (DACTAC §2c/§2d).
    -- v1: khung bất đồng bộ, engine thật (net/pen/audio) hẹn bước sau.
    if needs.network then
        ctx.net = {
            -- Tải JSON: chạy trong hàng defer, timeout ngắn (không treo UI lâu).
            -- cb(data) khi OK; cb(nil, lý_do) khi lỗi — mô-đun tự hiện "—".
            fetch_json = function(url, timeout, cb)
                ctx.defer(function()
                    if type(cb) ~= "function" then return end
                    local okh, http = pcall(require, "socket.http")
                    local okl, ltn12 = pcall(require, "ltn12")
                    local oksu, socketutil = pcall(require, "socketutil")
                    local okj, JSON = pcall(require, "json")
                    if not (okh and http and okj and JSON and JSON.decode) then
                        log_warn("qsl-panels: fetch_json thiếu http/json")
                        cb(nil, "thiếu http/json"); return
                    end
                    local t = tonumber(timeout) or 4
                    local body, code
                    if okl and ltn12 and ltn12.sink and oksu and socketutil
                            and socketutil.set_timeout then
                        -- Cùng đường syncbox đã kiểm: timeout theo cặp + sink.
                        local sink = {}
                        pcall(socketutil.set_timeout, socketutil, t, t + 2)
                        -- http.request{table} trả (1, code, headers, status) —
                        -- bỏ giá trị đầu như syncbox: socket.skip(1, ...).
                        local okr, _res, c = pcall(http.request, {
                            url = url, method = "GET", redirect = false,
                            sink = ltn12.sink.table(sink),
                        })
                        pcall(socketutil.reset_timeout, socketutil)
                        code = c
                        if okr and c == 200 then body = table.concat(sink) end
                    else
                        http.TIMEOUT = t
                        local okr, b, c = pcall(http.request, url)
                        if okr then body, code = b, c end
                    end
                    if not body or (tonumber(code) and tonumber(code) ~= 200) then
                        log_warn("qsl-panels: fetch_json lỗi http=" .. tostring(code))
                        cb(nil, "http " .. tostring(code)); return
                    end
                    local okd, data = pcall(JSON.decode, body)
                    if not okd or type(data) ~= "table" then
                        log_warn("qsl-panels: fetch_json json lỗi")
                        cb(nil, "json lỗi"); return
                    end
                    cb(data)
                end)
            end,
        }
    end
    if needs.pen then
        ctx.pen = {
            -- QSL16: mở canvas Viết tay STANDALONE — tái dùng CanvasDialog của
            -- plugin writenote (không cần highlight/sách). File lưu trong
            -- ctx.files() của mô-đun, dạng doc {version,document_id,drawings}.
            open = function(opts, cb)
                opts = opts or {}
                -- Như text_input: không defer (không ai xả hàng đợi sau callback).
                do
                    local okC, Canvas = pcall(require, "canvas")
                    local okS, Strokes = pcall(require, "strokes")
                    local okD, DrawStore = pcall(require, "draw_store")
                    local okU, UIManager = pcall(require, "ui/uimanager")
                    if not (okC and okS and okD and okU and Canvas) then
                        if type(cb) == "function" then
                            cb(nil, "thiếu plugin Viết tay")
                        end
                        return
                    end
                    local path = opts.file
                    if not path then
                        if type(cb) == "function" then cb(nil, "thiếu đường dẫn") end
                        return
                    end
                    local did = tostring(opts.id or "qsl-note")
                    local doc
                    if file_exists(path) then
                        local f = io.open(path, "rb")
                        local s = f and f:read("*a")
                        if f then f:close() end
                        if s and s ~= "" then
                            local okdec, dec = pcall(DrawStore.decode, s)
                            if not okdec or type(dec) ~= "table" then
                                if type(cb) == "function" then
                                    cb(nil, "file bản vẽ hỏng — không ghi đè")
                                end
                                return
                            end
                            doc = dec
                        end
                    end
                    if not doc then
                        doc = { version = Strokes.SCHEMA_VERSION,
                            document_id = did, drawings = {} }
                    end
                    if type(doc.drawings) ~= "table" then doc.drawings = {} end
                    local function save_doc()
                        -- Tạo thư mục cha (vd panels/lich/notes/) trước khi ghi.
                        local okU2, util = pcall(require, "util")
                        if okU2 and util and util.makePath then
                            local pdir = path:match("^(.*)/[^/]+$")
                            if pdir then pcall(util.makePath, pdir) end
                        end
                        local okv = Strokes.validate(doc)
                        if not okv then return false, "invalid" end
                        local okenc, js = pcall(DrawStore.encode, doc)
                        if not okenc or type(js) ~= "string" then
                            return false, "encode"
                        end
                        local tmp = path .. ".tmp"
                        local fh = io.open(tmp, "wb")
                        if not fh then return false, "write" end
                        fh:write(js)
                        fh:close()
                        local okr = os.rename(tmp, path)
                        if not okr then os.remove(tmp) return false, "rename" end
                        return true
                    end
                    local dlg
                    local okn, err = pcall(function()
                        dlg = Canvas:new{
                            drawing = doc.drawings[did],
                            drawing_id = did,
                            anchor = nil,
                            on_save = function(dr)
                                doc.drawings[did] = dr
                                local oks, e = save_doc()
                                if oks and type(cb) == "function" then
                                    cb(true, path)
                                end
                                return oks, e
                            end,
                            on_cancel = function()
                                if type(cb) == "function" then cb(false, "cancel") end
                            end,
                        }
                    end)
                    if not okn or not dlg then
                        log_warn2("qsl-panels: pen.open lỗi: " .. tostring(err))
                        if type(cb) == "function" then
                            cb(nil, "không mở được canvas")
                        end
                        return
                    end
                    pcall(UIManager.show, UIManager, dlg)
                end
            end,
        }
    end
    if needs.audio then
        ctx.audio = {
            record = function(_, cb)
                ctx.defer(function()
                    if type(cb) == "function" then
                        cb(nil, "audio v1: chưa triển khai (tái dùng voiceinput ở bước 4)")
                    end
                end)
            end,
            transcribe = function(_, _, cb)
                ctx.defer(function()
                    if type(cb) == "function" then
                        cb(nil, "audio v1: chưa triển khai")
                    end
                end)
            end,
        }
    end
    return ctx
end

--------------------------------------------------------------------------------
-- Cô lập lỗi: mọi lệnh mô-đun trong pcall, 3 lần liên tiếp → tự tắt (§2e)
--------------------------------------------------------------------------------
function QSL.call(state, fname, ...)
    if state.disabled then return false, "disabled" end
    local fn = state.module and state.module[fname] or nil
    if fn == nil then return true end -- hàm tuỳ chọn vắng mặt = bỏ qua
    if type(fn) ~= "function" then
        state.errors = (state.errors or 0) + 1
    else
        local budget = QSL.CALL_BUDGET_MS[fname] or 200
        local t0 = os.clock()
        local ok, err = pcall(fn, ...)
        local dt_ms = (os.clock() - t0) * 1000
        if ok and dt_ms <= budget then
            state.errors = 0
            return true
        end
        state.errors = (state.errors or 0) + 1
        if not ok then
            state.last_error = tostring(err)
        else
            state.last_error = fname .. " quá thời gian (" .. tostring(math.floor(dt_ms))
                .. "ms > " .. tostring(budget) .. "ms)"
        end
    end
    if (state.errors or 0) >= QSL.MAX_ERRORS then
        state.disabled = true
        log_warn("qsl-panels: mô-đun '" .. tostring(state.id) .. "' tự tắt sau "
            .. tostring(state.errors) .. " lỗi liên tiếp: "
            .. tostring(state.last_error))
    end
    return false, state.last_error
end

function QSL.flush_deferred()
    local q = QSL._deferred
    QSL._deferred = {}
    for i = 1, #q do
        local ok, err = pcall(q[i])
        if not ok then log_warn("qsl-panels: defer lỗi:", err) end
    end
end

-- invalidate gom + giới hạn tần suất ~250ms, gộp rect (DACTAC §2c)
function QSL.invalidate(slot, rect)
    local now = QSL._now_ms()
    local cur = QSL._pending[slot]
    if cur and (now - cur.t) < QSL.INVALIDATE_MS then
        if type(rect) == "table" then
            local r = cur.rect
            local x1 = math.min(r.x, rect.x or r.x)
            local y1 = math.min(r.y, rect.y or r.y)
            local x2 = math.max(r.x + r.w, (rect.x or r.x) + (rect.w or r.w))
            local y2 = math.max(r.y + r.h, (rect.y or r.y) + (rect.h or r.h))
            cur.rect = { x = x1, y = y1, w = x2 - x1, h = y2 - y1 }
        end
        return false -- đã gom, chưa flush
    end
    QSL._pending[slot] = { t = now, rect = type(rect) == "table" and rect
        or { x = 0, y = 0, w = 0, h = 0 } }
    return true
end

function QSL.flush(now_ms)
    now_ms = now_ms or QSL._now_ms()
    local ok_um, UIManager = pcall(require, "ui/uimanager")
    for slot, cur in pairs(QSL._pending) do
        if (now_ms - cur.t) >= QSL.INVALIDATE_MS then
            if ok_um and UIManager and UIManager.setDirty then
                local st = nil
                for _, s in pairs(QSL._panels) do
                    if s.slot == slot and s.widget then st = s break end
                end
                if st then
                    -- setDirty CHỈ nhận widget TOP-LEVEL (window stack): phải
                    -- gọi trên màn xem (QSL._view), không phải ô con — nếu không
                    -- không có gì được vẽ lại (bug 04/12: tick/tap không cập nhật).
                    local target = QSL._view or st.widget
                    local r = cur.rect
                    if QSL._view and st.widget and st.widget.dimen then
                        r = {
                            x = (st.widget.dimen.x or 0) + (r.x or 0),
                            y = (st.widget.dimen.y or 0) + (r.y or 0),
                            w = r.w, h = r.h,
                        }
                    end
                    pcall(UIManager.setDirty, UIManager, target, "ui", r)
                end
            end
            QSL._flushed[slot] = cur.rect
            QSL._pending[slot] = nil
        end
    end
end

-- Sự kiện (DACTAC §2c): mô-đun khai events trong manifest, nhận qua onEvent
function QSL.emit(name, data)
    for _, state in pairs(QSL._panels) do
        if not state.disabled and state.manifest and state.module then
            local evs = state.manifest.events or {}
            for i = 1, #evs do
                if evs[i] == name and type(state.module.onEvent) == "function" then
                    QSL.call(state, "onEvent", state.ctx, name, data)
                    break
                end
            end
        end
    end
end

function QSL.error_box(slot, id, message)
    return { error = true, slot = slot, id = id,
             message = message or "Mô-đun gặp lỗi" }
end

--------------------------------------------------------------------------------
-- Nạp mô-đun
--------------------------------------------------------------------------------
function QSL.load_panel(id, slot, geo)
    local state = { id = id, slot = slot, errors = 0, disabled = false }
    local base = QSL.panels_dir() .. "/" .. id
    local mchunk, merr = loadfile(base .. "/manifest.lua")
    if not mchunk then
        return nil, QSL.error_box(slot, id,
            "Không nạp được '" .. id .. "': manifest hỏng")
    end
    local ok, m = pcall(mchunk)
    if not ok then
        return nil, QSL.error_box(slot, id,
            "Không nạp được '" .. id .. "': manifest hỏng")
    end
    local mok, mmsg = QSL.check_manifest(m, slot)
    if not mok then
        return nil, QSL.error_box(slot, id, mmsg)
    end
    if m.id ~= id then
        return nil, QSL.error_box(slot, id,
            "manifest.id '" .. tostring(m.id) .. "' lệch thư mục '" .. id .. "'")
    end
    local mainchunk = loadfile(base .. "/main.lua")
    if not mainchunk then
        return nil, QSL.error_box(slot, id,
            "Không nạp được '" .. id .. "': thiếu main.lua")
    end
    local ok2, mod = pcall(mainchunk)
    if not ok2 or type(mod) ~= "table" then
        return nil, QSL.error_box(slot, id,
            "Không nạp được '" .. id .. "': main.lua hỏng")
    end
    for i = 1, #QSL.REQUIRED_FUNCS do
        local f = QSL.REQUIRED_FUNCS[i]
        if type(mod[f]) ~= "function" then
            return nil, QSL.error_box(slot, id,
                "Mô-đun '" .. id .. "' thiếu hàm bắt buộc " .. f)
        end
    end
    state.manifest = m
    state.module = mod
    state.ctx = QSL.make_ctx(state, m, geo)
    local ok3, emsg = QSL.call(state, "init", state.ctx)
    if not ok3 then
        return nil, QSL.error_box(slot, id,
            "Mô-đun '" .. id .. "' lỗi khởi tạo: " .. tostring(emsg))
    end
    QSL._panels[slot .. ":" .. id] = state
    log_info("qsl-panels: đã nạp '" .. id .. "' vào ô " .. slot)
    return state
end

-- Mở 1 ô: panel | ô báo lỗi | placeholder "Đổi mô-đun" (ô nhỏ mặc định)
function QSL.open_slot(slot, id, geo)
    id = id or QSL.get_assignment(slot)
    if not id then
        return { empty = true, slot = slot, message = "Đổi mô-đun" }
    end
    local state, errbox = QSL.load_panel(id, slot, geo)
    if state then return { panel = state } end
    return errbox
end

--------------------------------------------------------------------------------
-- Widget ô (khung hiển thị; KHÔNG tự chèn vào FileManager ở bước 1)
--------------------------------------------------------------------------------
QSL._SlotWidgetClass = nil
function QSL.build_slot(slot, id, geo)
    local content = QSL.open_slot(slot, id, geo)
    local ok, WidgetContainer = pcall(require, "ui/widget/container/widgetcontainer")
    if not ok or not WidgetContainer then
        return nil, "thiếu WidgetContainer (chạy ngoài KOReader?)"
    end
    if not QSL._SlotWidgetClass then
        local cls = WidgetContainer:extend{}
        function cls:init()
            self.slot = self.slot
            self.content = self.content
        end
        function cls:paintTo(bb, x, y)
            -- Ghi vị trí thật: setDirty(widget,"ui") dùng dimen để chọn vùng
            -- repaint; để (0,0) → chỉ tô góc trên, dòng thời tiết không bao giờ
            -- được vẽ lại (bug thấy trên máy 04/12).
            if self.dimen then self.dimen.x, self.dimen.y = x, y end
            local w = self.dimen and self.dimen.w or 450
            local h = self.dimen and self.dimen.h or 300
            local c = self.content
            if c.panel and not c.panel.disabled then
                local okp, perr = QSL.call(c.panel, "paint",
                    c.panel.ctx, bb, x, y, w, h)
                if okp then return end
                -- QSL17d (06/12): paint fail 1-2 lần ĐÃ TỪNG CÂM (tô xám, không
                -- log) — user thấy ô 3 xám sau chuyển nhanh mà log sạch. Log
                -- nguyên nhân 1 lần/panel để bắt bệnh trên máy (giữ tô xám).
                if not c.panel._paint_err_logged then
                    c.panel._paint_err_logged = true
                    -- log_warn2 (require lười): test host đếm được qua
                    -- package.loaded.logger; log_warn dùng upvalue stub câm.
                    log_warn2("qsl-panels: vẽ ô " .. tostring(self.slot)
                        .. " ('" .. tostring(c.panel.id) .. "') lỗi (tô xám): "
                        .. tostring(perr))
                end
                -- QSL17d (06/12): fail THOÁNG QUA (chậm 1 khung, chưa đủ 3 lỗi
                -- liên tiếp) thì GIỮ content để lần vẽ sau thử lại — trước đây
                -- thay error_box ngay lần đầu → ô xám VĨNH VIỄN tới khi rebuild
                -- (đúng bệnh user báo: Đồng hồ→Lịch ô trắng, log sạch). Chỉ tô
                -- xám cố định khi panel đã tự tắt (QSL.call log riêng).
                if c.panel.disabled then
                    c = QSL.error_box(self.slot, c.panel.id,
                        "Mô-đun gặp lỗi (đã tự tắt)")
                    self.content = c
                end
            end
            if bb and bb.paintRect then
                local grey = color(0xAA)
                local okg, eg = pcall(bb.paintRect, bb, x, y, w, h, grey)
                if not okg then log_warn2("qsl-panels: vẽ ô báo lỗi fail:", eg) end
            end
        end
        function cls:onTap(_, ges)
            local c = self.content
            if c.panel and not c.panel.disabled and ges and ges.pos then
                local ox = (self.dimen and self.dimen.x or 0)
                local oy = (self.dimen and self.dimen.y or 0)
                QSL.call(c.panel, "onTap", c.panel.ctx,
                    ges.pos.x - ox, ges.pos.y - oy)
                return true
            end
            return false
        end
        QSL._SlotWidgetClass = cls
    end
    local g = geo or QSL.SLOTS[slot] or QSL.SLOTS.small
    local okw, widget = pcall(QSL._SlotWidgetClass.new, QSL._SlotWidgetClass, {
        dimen = { x = 0, y = 0, w = g.w, h = g.h },
        slot = slot, content = content,
    })
    if not okw then return nil, "không dựng được widget ô" end
    if content.panel then content.panel.widget = widget end
    return widget
end

--------------------------------------------------------------------------------
-- Khởi động: đăng ký nền tảng + nạp trước ô lớn (Lịch); lỗi chỉ log
--------------------------------------------------------------------------------
_G.QSLPanels = QSL
local ok_boot, err_boot = pcall(function()
    log_info("qsl-panels: API v1 — slot geo động, text+net, mặc định Đồng hồ")
    local content = QSL.open_slot("large", QSL.DEFAULT_ASSIGN.large)
    if content.error or content.message then
        log_warn("qsl-panels: ô large báo lỗi: " .. tostring(content.message))
    end
end)
if not ok_boot then
    log_warn2("qsl-panels failed:", err_boot)
end

return QSL
