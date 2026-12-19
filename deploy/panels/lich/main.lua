--[[--
    Lịch — MÔ-ĐUN THAY ĐƯỢC (panels/lich/) cho ô lớn của QSL (DACTAC §2g.1).

    Chủ dự án chốt 05/12: Lịch chỉ dùng `ctx` API của nền tảng ô, KHÔNG require
    KOReader/FileManager; gỡ/thay bằng mô-đun khác không phải sửa lõi.

    Nội dung F2 (QSL16), QSL17b (06/12, user chốt) bỏ banner xám:
      · Hàng nav: nút ◀ ▶ (icon modern prev/next) + "Tháng M/YYYY" (ctx.text),
        hàng thứ T2..CN, số ngày 1..30 trong ô lưới.
      · Ghi chú ngày 3 đường (tái dùng engine, không viết lại):
          - gõ chữ  : ctx.text_input (InputDialog chuẩn)
          - giọng nói: CÙNG hộp nhập — plugin voiceinput tự gắn nút "Nói"
                       (ghi âm offline + ASR) nên chữ vào ô rồi lưu như gõ.
          - viết tay: ctx.pen.open → CanvasDialog của writenote (standalone),
                       lưu JSON trong ctx.files("notes/<ngày>.json").
      · Dữ liệu: store riêng (sel/moff/notes/pens) — ngoài bundle, không bị đè.

    Mọi lời gọi nền tảng đã được nền tảng bọc pcall; hàm ở đây cũng tự kiểm
    kiểu để lỗi 1 lần không giết app (3 lỗi liền → nền tảng tự tắt mô-đun).
--]]--

local M = {}

M.DAYS = 30            -- chốt PLAN §7.2: lịch 30 ngày cố định
M.COLS = 7
M.NAV_H = 52
M.WEEK_H = 24
M.CELL_MIN = 32
M.CELL_MAX = 64
-- QSL17b (06/12, user chốt): BỎ banner 7 kỳ quan (xám/trống) — nhường chỗ
-- cho lưới ngày + chữ to.
M.LAST_ROW_H = 6             -- dự phòng 6 hàng (tháng bắt đầu Chủ nhật)

M.WEEKDAYS = { "T2", "T3", "T4", "T5", "T6", "T7", "CN" }

-- QSL18d (06/12, user: 1 ngày ghi được NHIỀU dòng + chữ to đậm + nút bút chì):
-- notes[ngày] = mảng chuỗi (mỗi phần tử 1 dòng). Tương thích dữ liệu cũ
-- (string đơn, {text=...}).
M.NOTE_LINES = 3             -- số dòng tối đa hiển thị (vừa ô nhỏ 576px)
M.NOTE_H = 34                -- cao mỗi dòng ghi chú (khớp tap dòng)
M.NOTE_SIZE = 26             -- chữ ghi chú TO + ĐẬM (user 06/12: 24 vẫn nhỏ)
M.PENCIL_S = 40              -- nút bút chì vuông 40px ở cuối dòng đầu

-- Danh sách dòng ghi chú của ngày (luôn trả mảng, không bao giờ nil).
function M.day_notes(key)
    local v = M._notes and M._notes[key]
    if type(v) ~= "table" then return {} end
    return v
end

function M.has_notes(key)
    return #(M.day_notes(key)) > 0
end

-- Hộp nút bút chì (toạ độ tương đối ô — paint cộng x/y, test gọi trực tiếp).
function M.pencil_rect(L, w)
    if not (L and type(L.notes_y) == "number" and type(w) == "number") then
        return nil
    end
    local s = M.PENCIL_S
    return { x = w - 16 - s, y = L.notes_y + 4 - 6, s = s }
end

local function today_str()
    return os.date("%Y-%m-%d")
end

-- Tháng đang hiển thị = tháng hiện tại + moff (os.time tự chuẩn hoá tràn năm).
local function shown_month(moff)
    local t = os.date("*t")
    local norm = os.time({ year = t.year, month = t.month + (moff or 0), day = 1 })
    local s = os.date("*t", norm)
    return s.year, s.month
end

-- 0 = thứ 2 .. 6 = Chủ nhật (os.date %w: 0=CN).
local function first_weekday(year, month)
    local w = tonumber(os.date("%w", os.time({ year = year, month = month, day = 1 })))
    return ((w + 6) % 7)
end

function M._layout(ctx)
    local w = math.floor((ctx.rect and ctx.rect.w) or 450)
    local h = math.floor((ctx.rect and ctx.rect.h) or 600)
    -- QSL17b: không banner (banner_h = 0) — lưới + chữ hưởng trọn ô.
    local banner_h = 0
    -- Chừa chỗ tối thiểu cho vùng ghi chú (1 dòng chữ + đệm).
    local notes_min = 34
    local max_banner = h - M.NAV_H - M.WEEK_H - notes_min - M.LAST_ROW_H * M.CELL_MIN
    if banner_h > max_banner then banner_h = max_banner end
    if banner_h < 0 then banner_h = 0 end
    local cell = math.floor(math.min(w / M.COLS,
        (h - banner_h - M.NAV_H - M.WEEK_H - notes_min) / M.LAST_ROW_H))
    if cell > M.CELL_MAX then cell = M.CELL_MAX end
    if cell < M.CELL_MIN then cell = M.CELL_MIN end
    local gx = math.floor((w - cell * M.COLS) / 2)
    local gy = banner_h + M.NAV_H + M.WEEK_H
    return { w = w, h = h, cell = cell, gx = gx, gy = gy,
        banner_h = banner_h, notes_y = gy + M.LAST_ROW_H * cell,
        nav_y = banner_h }
end

function M.init(ctx)
    M._sel = ctx.store:readSetting("sel", today_str())
    M._moff = tonumber(ctx.store:readSetting("moff", 0)) or 0
    local notes = ctx.store:readSetting("notes", {})
    if type(notes) ~= "table" then notes = {} end
    -- Tương thích dữ liệu cũ: string đơn / {text=...} → mảng 1 dòng.
    M._notes = {}
    for k, v in pairs(notes) do
        if type(v) == "string" then
            if v ~= "" then M._notes[k] = { v } end
        elseif type(v) == "table" then
            if type(v.text) == "string" and v.text ~= "" then
                M._notes[k] = { v.text }
            else
                local arr = {}
                for _, e in ipairs(v) do
                    if type(e) == "string" and e ~= "" then
                        arr[#arr + 1] = e
                    end
                end
                if #arr > 0 then M._notes[k] = arr end
            end
        end
    end
    local pens = ctx.store:readSetting("pens", {})
    if type(pens) ~= "table" then pens = {} end
    M._pens = pens
    M._ctx = ctx
end

function M.paint(ctx, bb, x, y, w, h)
    local th = ctx.theme
    local L = M._layout(ctx)
    local year, month = shown_month(M._moff)
    local cell = L.cell
    local off = first_weekday(year, month)

    -- QSL17b: (bỏ banner kỳ quan) — vào thẳng hàng nav.

    -- QSL17 (06/12, user: chữ nhỏ/mờ trên Tab8C): tháng/năm + số ngày TO,
    -- ĐẬM, rõ; viền ô lưới vẽ CHẤM "." (đồng bộ ngôn ngữ chấm QSL).
    local function dot_rect(x0, y0, ww, hh)
        if not (bb and bb.paintCircle) then return end
        local step, r, c = 10, 2, th.mid
        local x = x0
        while x <= x0 + ww do
            pcall(bb.paintCircle, bb, x, y0, r, c)
            pcall(bb.paintCircle, bb, x, y0 + hh, r, c)
            x = x + step
        end
        local y = y0
        while y <= y0 + hh do
            pcall(bb.paintCircle, bb, x0, y, r, c)
            pcall(bb.paintCircle, bb, x0 + ww, y, r, c)
            y = y + step
        end
    end

    -- 2) Hàng nav: ◀ | Tháng M/YYYY (TO, ĐẬM, rõ) | ▶
    local ny = y + L.nav_y
    local btn = M.NAV_H
    if ctx.icon_paint then
        ctx.icon_paint(bb, x + 10, ny + math.floor((btn - 32) / 2), "prev", 32)
        ctx.icon_paint(bb, x + w - 42, ny + math.floor((btn - 32) / 2), "next", 32)
    else
        bb:paintRect(x, ny, btn, btn, th.mid)
        bb:paintRect(x + w - btn, ny, btn, btn, th.mid)
    end
    if ctx.text then
        ctx.text(bb, x, ny + math.floor((btn - 34) / 2),
            string.format("Tháng %d/%d", month, year),
            { size = 34, bold = true, align = "center", width = w })
    end

    -- 3) Hàng thứ
    local wy = ny + M.NAV_H
    if ctx.text then
        for i, name in ipairs(M.WEEKDAYS) do
            ctx.text(bb, x + L.gx + (i - 1) * cell, wy + 2, name,
                { size = math.max(18, math.floor(cell * 0.38)),
                  color = th.mid, bold = true,
                  align = "center", width = cell })
        end
    end

    -- 4) Lưới 30 ngày + số ngày + chấm ghi chú.
    local sel = M._sel or ""
    local day_fs = math.max(22, math.floor(cell * 0.52))
    for d = 1, M.DAYS do
        local idx = off + d - 1
        local col = idx % M.COLS
        local row = math.floor(idx / M.COLS)
        local cx = x + L.gx + col * cell
        local cy = y + L.gy + row * cell
        local key = string.format("%04d-%02d-%02d", year, month, d)
        if key == sel then
            bb:paintRect(cx, cy, cell, cell, th.mid)
        else
            dot_rect(cx, cy, cell, cell)
        end
        if ctx.text then
            local tw, tht = ctx.text(bb, cx, cy, tostring(d),
                { size = day_fs, color = th.fg, bold = true,
                  align = "center", width = cell,
                  measure = true })
            local ty = cy + math.floor((cell - (tht or day_fs)) / 2) - 2
            local tx = cx + math.floor((cell - (tw or day_fs)) / 2)
            ctx.text(bb, tx, ty, tostring(d),
                { size = day_fs, color = th.fg, bold = true })
        end
        if M.has_notes(key) or M._pens[key] then
            pcall(bb.paintCircle, bb, cx + math.floor(cell / 2),
                  cy + cell - 6, 3, th.fg)
        end
    end
    -- Ô trống đầu tháng
    for i = 0, off - 1 do
        local col = i % M.COLS
        local row = math.floor(i / M.COLS)
        bb:paintRect(x + L.gx + col * cell, y + L.gy + row * cell,
                     cell, cell, th.faint)
    end

    -- 5) Vùng ghi chú NHIỀU DÒNG — chạm dòng mở menu dòng đó, chạm bút chì
    -- thêm mới (QSL18d: user gõ 1 dòng xong không thêm được dòng nữa; chữ
    -- 20→24 + ĐẬM; nút bút chì thay "+" — 1 nút duy nhất, hộp thoại hỏi sau).
    if ctx.text and L.notes_y + 24 <= y + h then
        local key = sel
        local list = M.day_notes(key)
        local area_h = (y + h) - (y + L.notes_y)
        local nshow = math.min(#list, M.NOTE_LINES,
            math.floor(area_h / M.NOTE_H))
        local twidth = w - 32 - M.PENCIL_S - 12
        if #list == 0 then
            ctx.text(bb, x + 16, y + L.notes_y + 4, "Chạm để thêm ghi chú",
                { size = M.NOTE_SIZE, color = th.faint, bold = true,
                  width = twidth })
        else
            for i = 1, nshow do
                ctx.text(bb, x + 16, y + L.notes_y + 4 + (i - 1) * M.NOTE_H,
                    tostring(i) .. ". " .. tostring(list[i]),
                    { size = M.NOTE_SIZE, color = th.fg, bold = true,
                      width = twidth })
            end
            if #list > nshow
                    and (nshow * M.NOTE_H + 28) <= area_h then
                ctx.text(bb, x + 16,
                    y + L.notes_y + 4 + nshow * M.NOTE_H,
                    "+ " .. tostring(#list - nshow) .. " nữa",
                    { size = 20, color = th.faint })
            end
        end
        -- Nút bút chì ở cuối dòng đầu (icon pen-40 có sẵn trong bundle;
        -- thiếu icon → khung "+" dự phòng để không bao giờ thành vùng trắng).
        local pr = M.pencil_rect(L, w)
        if pr then
            local shown = false
            if ctx.icon_paint then
                -- paintTo thật không trả gì (nil) nên chỉ xét okp, không xét r
                -- (xét r → thiết bị vẽ CHỒNG cả PNG lẫn khung dự phòng).
                local okp = pcall(ctx.icon_paint,
                    bb, x + pr.x, y + pr.y, "pen", pr.s)
                shown = okp and true or false
            end
            if not shown and bb and bb.paintRect and th.mid and th.fg then
                local b, t = 3, 6
                pcall(bb.paintRect, bb, x + pr.x, y + pr.y,
                    pr.s, b, th.mid)
                pcall(bb.paintRect, bb, x + pr.x, y + pr.y + pr.s - b,
                    pr.s, b, th.mid)
                pcall(bb.paintRect, bb, x + pr.x, y + pr.y,
                    b, pr.s, th.mid)
                pcall(bb.paintRect, bb, x + pr.x + pr.s - b, y + pr.y,
                    b, pr.s, th.mid)
                pcall(bb.paintRect, bb, x + pr.x,
                    y + pr.y + math.floor((pr.s - t) / 2),
                    pr.s, t, th.fg)
                pcall(bb.paintRect, bb,
                    x + pr.x + math.floor((pr.s - t) / 2), y + pr.y,
                    t, pr.s, th.fg)
            end
            -- Dấu "có nét viết tay" (giữ từ bản cũ): bút nhỏ trái nút bút chì.
            if M._pens[key] and ctx.icon_paint then
                pcall(ctx.icon_paint,
                    bb, x + pr.x - 34, y + pr.y + 6, "pen", 28)
            end
        end
    end
end

function M.date_at(ctx, tx, ty)
    local L = M._layout(ctx)
    local lx, ly = tx - L.gx, ty - L.gy
    if lx < 0 or ly < 0 then return nil end
    local col = math.floor(lx / L.cell)
    local row = math.floor(ly / L.cell)
    if col < 0 or col >= M.COLS or row < 0 or row >= M.LAST_ROW_H then
        return nil
    end
    local year, month = shown_month(M._moff)
    local off = first_weekday(year, month)
    local d = row * M.COLS + col - off + 1
    if d < 1 or d > M.DAYS then return nil end
    return string.format("%04d-%02d-%02d", year, month, d)
end

--------------------------------------------------------------------------------
-- Ghi chú 3 đường (gõ / viết tay / nói) — tái dùng engine sẵn có
--------------------------------------------------------------------------------
local function save_notes(ctx)
    ctx.store:saveSetting("notes", M._notes)
    if ctx.store.flush then pcall(ctx.store.flush, ctx.store) end
end

local function save_pens(ctx)
    ctx.store:saveSetting("pens", M._pens)
    if ctx.store.flush then pcall(ctx.store.flush, ctx.store) end
end

local function pen_file(ctx, key)
    if not ctx.files then return nil end
    return ctx.files("notes/" .. key .. ".json")
end

function M.open_note_menu(ctx)
    local key = M._sel
    if type(key) ~= "string" or key == "" then return end
    M._ctx = ctx
    -- QSL18d: menu theo DÒNG (M._note_idx do onTap đặt; nil = thêm mới).
    local list = M.day_notes(key)
    local idx = M._note_idx
    if type(idx) ~= "number" or idx < 1 or idx > #list then idx = nil end
    M._note_idx = nil
    local items
    if idx then
        items = {
            { "Sửa dòng " .. idx, "edit" },
            { "Gõ thêm dòng mới", "type" },
            { "Xoá dòng " .. idx, "clear_one" },
        }
    else
        items = {
            { "Gõ chữ", "type" },
            { "Viết tay", "pen" },
            { "Ghi âm / Nói", "voice" },
        }
        if #list > 0 then
            items[#items + 1] = { "Xoá hết ghi chú", "clear_all" }
        end
    end
    if not (ctx.choice) then return end
    ctx.choice("Ghi chú ngày " .. key, items, function(act)
        list = M.day_notes(key)
        if act == "edit" or act == "type" then
            if not ctx.text_input then return end
            local old = (act == "edit" and idx) and list[idx] or ""
            local hint = "Nhập ghi chú…"
            ctx.text_input({
                title = "Ghi chú — " .. key,
                input = old,
                hint = hint,
            }, function(txt)
                if txt == nil then return end
                if act == "edit" and idx then
                    if txt == "" then table.remove(list, idx)
                    else list[idx] = txt end
                else
                    if txt ~= "" then list[#list + 1] = txt end
                end
                if #list == 0 then M._notes[key] = nil
                else M._notes[key] = list end
                save_notes(ctx)
                ctx.invalidate()
            end)
        elseif act == "voice" then
            if not ctx.text_input then return end
            ctx.text_input({
                title = "Ghi chú bằng giọng nói — " .. key,
                input = "",
                hint = "Bấm nút Nói để đọc (offline)…",
            }, function(txt)
                if txt == nil or txt == "" then return end
                list[#list + 1] = txt
                M._notes[key] = list
                save_notes(ctx)
                ctx.invalidate()
            end)
        elseif act == "pen" then
            if not (ctx.pen and ctx.pen.open) then
                if ctx.notify then ctx.notify("Chưa mở được bút viết tay") end
                return
            end
            local path = pen_file(ctx, key)
            if not path then return end
            ctx.pen.open({ file = path, id = key }, function(ok, err)
                if ok then
                    M._pens[key] = true
                    save_pens(ctx)
                elseif err and err ~= "cancel" and ctx.notify then
                    ctx.notify("Không lưu được nét bút: " .. tostring(err))
                end
                ctx.invalidate()
            end)
        elseif act == "clear_one" and idx then
            table.remove(list, idx)
            if #list == 0 then M._notes[key] = nil end
            save_notes(ctx)
            ctx.invalidate()
        elseif act == "clear_all" then
            M._notes[key] = nil
            M._pens[key] = nil
            save_notes(ctx)
            save_pens(ctx)
            -- Xoá cả file nét bút (không để file mồ côi trong ctx.files).
            local path = pen_file(ctx, key)
            if path then os.remove(path) end
            ctx.invalidate()
        end
    end)
end

function M.onTap(ctx, tx, ty)
    local L = M._layout(ctx)
    -- Nút trước/sau tháng.
    if ty >= L.nav_y and ty < L.nav_y + M.NAV_H then
        if tx >= 0 and tx <= M.NAV_H then
            M._moff = (M._moff or 0) - 1
            ctx.store:saveSetting("moff", M._moff)
            ctx.invalidate()
            return true
        elseif tx >= L.w - M.NAV_H and tx <= L.w then
            M._moff = (M._moff or 0) + 1
            ctx.store:saveSetting("moff", M._moff)
            ctx.invalidate()
            return true
        end
    end
    local key = M.date_at(ctx, tx, ty)
    if key then
        M._sel = key
        ctx.store:saveSetting("sel", key)
        ctx.emit("date:selected", { date = key })
        ctx.invalidate()
        return true
    end
    -- Vùng ghi chú (dưới lưới) → menu theo dòng (QSL18d): chạm bút chì
    -- hoặc vùng trống → thêm mới; chạm dòng i → menu dòng i.
    if ty >= L.notes_y and ty <= L.h then
        local pr = M.pencil_rect(L, L.w)
        local list = M.day_notes(M._sel)
        local rel = ty - L.notes_y
        local on_pencil = pr and tx >= pr.x and tx <= pr.x + pr.s
            and rel >= -2 and rel <= (pr.s - 2)
        if #list > 0 and not on_pencil then
            local i = math.floor(rel / M.NOTE_H) + 1
            M._note_idx = math.max(1, math.min(i, #list))
        else
            M._note_idx = nil
        end
        M.open_note_menu(ctx)
        return true
    end
    return false
end

function M.onTick(ctx, _now)
    return true
end

function M.onHide(ctx)
    if ctx.store.flush then pcall(ctx.store.flush, ctx.store) end
end

function M.onEvent(ctx, name, _data)
    if name == "book:opened" then return true end
    return false
end

return M
