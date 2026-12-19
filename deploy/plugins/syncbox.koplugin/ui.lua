--[[--
ui.lua — dialog cho syncbox (thuần UI, không logic mạng) — v2.

- scope_dialog   : chọn loại dữ liệu gửi (CheckButton, có dung lượng)
- send_target_dialog: chọn đích gửi — "Gửi cho máy…" hay "Đăng lên Trang tổng…"
- uuid_input_dialog : nhập/dán UUID máy nhận
- title_note_dialog : nhập tên sách (bắt buộc) + ghi chú (tuỳ ý) khi đăng kệ
- address_dialog  : địa chỉ UUID của máy này (QR/Copy) — đưa cho bạn bè gửi tới
- list_dialog     : danh sách chung (hộp thư / trang tổng / sổ địa chỉ)
- preview_dialog  : xem trước gói + Chấp nhận/Từ chối (hoặc Tải về/Đóng)
- settings_dialog : máy chủ + tên máy + chu kỳ tự kiểm tra
- info/notify/error

@module syncbox (ui)
]]

local UIManager = require("ui/uimanager")
local ConfirmBox = require("ui/widget/confirmbox")
local InputDialog = require("ui/widget/inputdialog")
local ButtonDialog = require("ui/widget/buttondialog")
local CheckButton = require("ui/widget/checkbutton")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local QRMessage = require("ui/widget/qrmessage")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local TextViewer = require("ui/widget/textviewer")
local Device = require("device")
local _ = require("gettext")

local Util = require("sb_util")

local UI = {}

function UI.info(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout or 4 })
end

function UI.notify(text, timeout)
    UIManager:show(Notification:new{ text = text, timeout = timeout or 3 })
end

function UI.error(text)
    UIManager:show(InfoMessage:new{ text = text, timeout = 6 })
end

local SCOPE_ROWS = {
    { key = "ai_notes", label = _("Ghi chú AI (Sổ tay AI)") },
    { key = "notes", label = _("Nét vẽ ghi chú (theo highlight)") },
    { key = "pagestrokes", label = _("Nét vẽ trên trang (dễ lệch trang)") },
    { key = "annotations", label = _("Note / highlight") },
    { key = "book", label = _("Sách (file đang đọc)") },
    { key = "position", label = _("Vị trí đang đọc (sync trang)") },
}

--- @param stats {ai_notes=n, ai_notes_bytes=n, notes=..., ...}
--- @param defaults table scope
--- @param on_ok function(scope)
--- @param on_cancel function|nil
--- Lý do một loại dữ liệu bị bỏ khi quét (để người dùng hiểu, không chỉ "không có").
function UI.skip_reason(key, skipped)
    skipped = skipped or {}
    local n = function(k) return tonumber(skipped[k]) or 0 end
    if key == "book" then
        if n("too_big") > 0 then return _("bỏ qua: file quá lớn (>80MB)") end
        if n("missing") > 0 then return _("bỏ qua: không đọc được file") end
        if n("corrupt") > 0 then return _("bỏ qua: đuôi file chưa hỗ trợ") end
        if n("no_book") > 0 then return _("bỏ qua: không tính được mã sách") end
        if n("limit") > 0 then return _("bỏ qua: vượt tổng dung lượng cho phép") end
        if n("duplicate") > 0 then return _("bỏ qua: trùng lặp") end
    elseif key == "position" then
        if n("no_book") > 0 then return _("chưa nhớ vị trí") end
    end
    return nil
end

function UI.scope_dialog(stats, defaults, on_ok, on_cancel, skipped)
    local boxes = {}
    local dialog
    local function build_label(row)
        local n = tonumber(stats[row.key]) or 0
        local bytes = tonumber(stats[row.key .. "_bytes"]) or 0
        if n == 0 then
            local why = UI.skip_reason(row.key, skipped)
            if why then return " " .. row.label .. "  — " .. why end
            return " " .. row.label .. "  — " .. _("không có")
        end
        return string.format(" %s  — %d · %s", row.label, n, Util.human_size(bytes))
    end

    dialog = ConfirmBox:new{
        text = _("Chọn dữ liệu sẽ gửi đi:"),
        ok_text = _("Tiếp"),
        cancel_text = _("Huỷ"),
        keep_dialog_open = true,
        ok_callback = function()
            local scope = {}
            local any = false
            for _i = 1, #SCOPE_ROWS do
                local key = SCOPE_ROWS[_i].key
                scope[key] = boxes[key] and boxes[key].checked and true or false
                if scope[key] then any = true end
            end
            if not any then
                UI.notify(_("Chọn ít nhất một loại dữ liệu"))
                return
            end
            UIManager:close(dialog)
            on_ok(scope)
        end,
        cancel_callback = function()
            UIManager:close(dialog)
            if on_cancel then on_cancel() end
        end,
    }

    for _i = 1, #SCOPE_ROWS do
        local row = SCOPE_ROWS[_i]
        local n = tonumber(stats[row.key]) or 0
        boxes[row.key] = CheckButton:new{
            text = build_label(row),
            checked = n > 0 and defaults and defaults[row.key] and true or false,
            enabled = n > 0,
            parent = dialog,
        }
        dialog:addWidget(boxes[row.key])
    end

    UIManager:show(dialog)
    return dialog
end

--- Chọn đích gửi: gửi riêng cho 1 máy hay đăng công khai lên Trang tổng.
function UI.send_target_dialog(on_direct, on_public)
    local dialog
    dialog = ButtonDialog:new{
        title = _("Gửi cho máy khác — chọn nơi nhận:"),
        buttons = {
            {
                {
                    text = _("Gửi cho máy… (1 UUID cụ thể)"),
                    callback = function()
                        UIManager:close(dialog)
                        on_direct()
                    end,
                },
            },
            {
                {
                    text = _("Đăng lên Trang tổng (chia sẻ mọi người)"),
                    callback = function()
                        UIManager:close(dialog)
                        on_public()
                    end,
                },
            },
            {
                {
                    text = _("Huỷ"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
            },
        },
    }
    UIManager:show(dialog)
    return dialog
end

--- Nhập/dán UUID máy nhận. on_ok(uuid)
function UI.uuid_input_dialog(title, description, on_ok)
    local dialog
    dialog = InputDialog:new{
        title = title,
        input = "",
        description = description or _("UUID có dạng 8-4-4-4-12 (xem ở máy kia: SYNC → Địa chỉ của tôi)."),
        buttons = {
            {
                {
                    text = _("Dán"),
                    callback = function()
                        local text = ""
                        pcall(function() text = Device.input.getClipboardText() or "" end)
                        if text == "" then
                            UI.notify(_("Bộ nhớ tạm trống"))
                            return
                        end
                        dialog:setInputText(Util.clean_text(text, 80), true)
                    end,
                },
            },
            {
                {
                    text = _("Huỷ"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Tiếp"),
                    callback = function()
                        local text = Util.clean_text(dialog:getInputText(), 80)
                        UIManager:close(dialog)
                        on_ok(text)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    return dialog
end

--- Đăng lên Trang tổng: tên sách (bắt buộc) + ghi chú (tuỳ ý). on_ok(title, note)
function UI.title_note_dialog(on_ok)
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Đăng lên Trang tổng"),
        fields = {
            { text = "", hint = _("Tên sách (bắt buộc)") },
            { text = "", hint = _("Ghi chú / mô tả (tuỳ ý)") },
        },
        buttons = {
            {
                {
                    text = _("Huỷ"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Đăng"),
                    callback = function()
                        local fields = dialog:getFields()
                        local title = Util.clean_text(fields[1], 200)
                        if title == "" then
                            UI.notify(_("Nhập tên sách"))
                            return
                        end
                        local note = Util.clean_text(fields[2], 1000)
                        UIManager:close(dialog)
                        on_ok(title, note)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    return dialog
end

--- Địa chỉ nhận của máy này: UUID + QR + Copy (đưa cho bạn bè).
function UI.address_dialog(uuid, label)
    local dialog
    local buttons = {
        {
            {
                text = _("Sao chép UUID"),
                callback = function()
                    Device.input.setClipboardText(uuid)
                    UIManager:close(dialog)
                    UI.notify(_("Đã sao chép UUID"))
                end,
            },
            {
                text = _("Mã QR"),
                callback = function()
                    UIManager:close(dialog)
                    UIManager:show(QRMessage:new{
                        text = uuid,
                        title = _("Địa chỉ nhận của máy"),
                    })
                end,
            },
        },
        {
            {
                text = _("Đóng"),
                callback = function() UIManager:close(dialog) end,
            },
        },
    }
    local text = _("Địa chỉ nhận của máy này (cho bạn bè gửi tới):")
        .. "\n" .. uuid
    if label and label ~= "" then
        text = text .. "\n" .. string.format(_("Tên máy: %s"), label)
    end
    text = text .. "\n\n" .. _([[Ai có UUID này đều GỬI được dữ liệu cho máy bạn.
Chỉ máy bạn (nắm mã quyền truy cập bí mật) mới ĐỌC được hộp thư.]])
    dialog = ButtonDialog:new{ title = text, buttons = buttons }
    UIManager:show(dialog)
    return dialog
end

--- Danh sách chung: items[] + format(e) -> string; on_pick(e).
--- opts = { more_label, on_more } (nút thêm, vd "Trang sau…").
function UI.list_dialog(title, items, format, on_pick, opts)
    opts = opts or {}
    local dialog
    local buttons = {}
    for _i = 1, math.min(#items, 10) do
        local e = items[_i]
        buttons[#buttons + 1] = {
            {
                text = format(e),
                callback = function()
                    UIManager:close(dialog)
                    on_pick(e)
                end,
            },
        }
    end
    if opts.on_more and opts.more_label then
        buttons[#buttons + 1] = {
            {
                text = opts.more_label,
                callback = function()
                    UIManager:close(dialog)
                    opts.on_more()
                end,
            },
        }
    end
    buttons[#buttons + 1] = {
        {
            text = _("Đóng"),
            callback = function() UIManager:close(dialog) end,
        },
    }
    dialog = ButtonDialog:new{ title = title, buttons = buttons }
    UIManager:show(dialog)
    return dialog
end

local function count_line(label, n, bytes)
    if not n or n == 0 then return nil end
    return string.format("• %s: %d (%s)", label, n, Util.human_size(bytes or 0))
end

function UI.preview_text(man)
    local lines = {}
    local title = Util.str(man.title)
    if title ~= "" then
        lines[#lines + 1] = string.format(_("Sách: %s"), title)
        local note = Util.str(man.note)
        if note ~= "" then
            lines[#lines + 1] = string.format(_("Ghi chú: %s"), note)
        end
    end
    local from = Util.str(man.from and man.from.label)
    if from == "" then from = Util.str(man.from and man.from.device_id8) end
    if from == "" then from = "?" end
    lines[#lines + 1] = string.format(_("Từ: %s"), from)
    lines[#lines + 1] = string.format(_("Gửi lúc: %s"), Util.fmt_time(man.created_at))
    lines[#lines + 1] = string.format(_("Hết hạn: %s"), Util.fmt_time(man.expires_at))

    local c = man.counts or {}
    local bytes = { ai_notes = 0, notes = 0, pagestrokes = 0, annotations = 0, book = 0, position = 0 }
    for _i = 1, #(man.files or {}) do
        local f = man.files[_i]
        if bytes[f.kind] ~= nil then
            bytes[f.kind] = bytes[f.kind] + (tonumber(f.size) or 0)
        end
    end

    local function add(line)
        if line then lines[#lines + 1] = line end
    end
    add(count_line(_("Ghi chú AI"), c.ai_notes, bytes.ai_notes))
    add(count_line(_("Nét vẽ ghi chú"), c.notes, bytes.notes))
    add(count_line(_("Nét vẽ trên trang"), c.pagestrokes, bytes.pagestrokes))
    add(count_line(_("Note / highlight"), c.annotations, bytes.annotations))
    add(count_line(_("Sách"), c.book, bytes.book))
    add(count_line(_("Vị trí đọc"), c.position, bytes.position))

    if (c.book or 0) > 0 then
        lines[#lines + 1] = _("Sách sẽ được lưu vào koreader/books-inbox khi nhận.")
    end
    if (c.pagestrokes or 0) > 0 then
        lines[#lines + 1] = _("⚠ Nét vẽ trên trang dễ lệch nếu 2 máy khác cỡ chữ/lề.")
    end
    lines[#lines + 1] = string.format(_("Tổng: %s"), Util.human_size(man.total_bytes or 0))
    return table.concat(lines, "\n")
end

--- Xem trước gói. opts = { ok_text, cancel_text } (mặc định: Chấp nhận/Từ chối).
function UI.preview_dialog(man, on_accept, on_reject, opts)
    opts = opts or {}
    local dialog
    dialog = ConfirmBox:new{
        text = UI.preview_text(man),
        ok_text = opts.ok_text or _("Chấp nhận"),
        cancel_text = opts.cancel_text or _("Từ chối"),
        ok_callback = function()
            UIManager:close(dialog)
            on_accept()
        end,
        cancel_callback = function()
            UIManager:close(dialog)
            if on_reject then on_reject() end
        end,
    }
    UIManager:show(dialog)
    return dialog
end

--- Cài đặt: máy chủ + tên máy + chu kỳ tự kiểm tra (phút, 0 = tắt).
function UI.settings_dialog(cfg, on_save, on_test)
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Máy chủ & tên máy"),
        fields = {
            { text = cfg.base_url or "", hint = _("Địa chỉ máy chủ (https://…)") },
            { text = cfg.device_label or "", hint = _("Tên máy này (hiện cho máy kia)") },
            { text = tostring(cfg.poll_minutes or 30), hint = _("Kiểm tra hộp thư bạn bè mỗi N phút (0 = tắt)") },
        },
        buttons = {
            {
                {
                    text = _("Huỷ"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Kiểm tra"),
                    callback = function()
                        local fields = dialog:getFields()
                        if on_test then on_test(fields[1]) end
                    end,
                },
                {
                    text = _("Lưu"),
                    callback = function()
                        local fields = dialog:getFields()
                        on_save(fields[1], fields[2], fields[3])
                        UIManager:close(dialog)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    return dialog
end

--- Sync nhiều máy cùng 1 chủ: chọn Tạo nhóm mới / Nhập mã nhóm.
function UI.owner_setup_dialog(on_create, on_join)
    local dialog
    dialog = ButtonDialog:new{
        title = _("Đồng bộ nhiều máy (cùng chủ)"),
        buttons = {
            {
                {
                    text = _("Tạo nhóm mới (máy này)"),
                    callback = function()
                        UIManager:close(dialog)
                        on_create()
                    end,
                },
            },
            {
                {
                    text = _("Nhập mã nhóm…"),
                    callback = function()
                        UIManager:close(dialog)
                        on_join()
                    end,
                },
            },
            {
                {
                    text = _("Đóng"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
            },
        },
    }
    UIManager:show(dialog)
    return dialog
end

--- Hiện mã nhóm (owner_id:secret) + Copy + QR.
function UI.owner_code_dialog(owner_id, secret, label)
    local code = tostring(owner_id) .. ":" .. tostring(secret)
    local dialog
    local buttons = {
        {
            {
                text = _("Sao chép mã nhóm"),
                callback = function()
                    pcall(function() Device.input.setClipboardText(code) end)
                    UIManager:close(dialog)
                    UI.notify(_("Đã sao chép mã nhóm"))
                end,
            },
            {
                text = _("Mã QR"),
                callback = function()
                    UIManager:close(dialog)
                    UIManager:show(QRMessage:new{ text = code, title = _("Mã nhóm") })
                end,
            },
        },
        {
            {
                text = _("Đóng"),
                callback = function() UIManager:close(dialog) end,
            },
        },
    }
    local text = _("Mã nhóm (đưa cho máy khác dán vào):") .. "\n" .. code
    if label and label ~= "" then
        text = text .. "\n" .. string.format(_("Máy tạo: %s"), label)
    end
    text = text .. "\n\n" .. _([[Máy khác: SYNC → Sync đồng bộ (nhiều máy) → Nhập mã nhóm…
Không chia sẻ mã cho người ngoài (biết mã = vào được nhóm).]])
    dialog = ButtonDialog:new{ title = text, buttons = buttons }
    UIManager:show(dialog)
    return dialog
end

--- Nhập mã nhóm (uuid:secret).
function UI.owner_join_dialog(on_ok)
    local dialog
    dialog = InputDialog:new{
        title = _("Nhập mã nhóm"),
        input = "",
        description = _("Dán mã nhóm dạng <uuid>:<64 hex> (lấy từ máy đã tạo nhóm)."),
        buttons = {
            {
                {
                    text = _("Dán"),
                    callback = function()
                        local t = ""
                        pcall(function() t = Device.input.getClipboardText() or "" end)
                        if t == "" then
                            UI.notify(_("Bộ nhớ tạm trống"))
                            return
                        end
                        dialog:setInputText(Util.clean_text(t, 300), true)
                    end,
                },
            },
            {
                {
                    text = _("Huỷ"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Vào nhóm"),
                    callback = function()
                        local t = Util.clean_text(dialog:getInputText(), 300)
                        UIManager:close(dialog)
                        on_ok(t)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    return dialog
end

--- Danh sách máy trong nhóm (tên · uuid8 · dùng lần cuối).
function UI.owner_devices_dialog(title, items)
    local dialog
    local buttons = {}
    for _i = 1, math.min(#items, 10) do
        local d = items[_i]
        local last = tonumber(d.last_used) or 0
        local text = string.format("%s · %s · %s %s",
            (d.label and d.label ~= "") and d.label or _("(không tên)"),
            tostring(d.device_id8 or ""),
            _("dùng lần cuối:"),
            last > 0 and Util.fmt_time(last) or _("chưa đồng bộ"))
        buttons[#buttons + 1] = { { text = text, callback = function() end } }
    end
    buttons[#buttons + 1] = {
        {
            text = _("Đóng"),
            callback = function() UIManager:close(dialog) end,
        },
    }
    dialog = ButtonDialog:new{ title = title, buttons = buttons }
    UIManager:show(dialog)
    return dialog
end

--- Cài đặt tự sync: bước 1 thư mục + chu kỳ, bước 2 tick thành phần.
function UI.auto_settings_dialog(cfg, on_save)
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Tự động đồng bộ — thư mục & chu kỳ"),
        fields = {
            { text = cfg.ebooks_dir or "", hint = _("Thư mục ebooks (trống = koreader/ebooks)") },
            { text = tostring(cfg.sync_minutes or 60), hint = _("Chu kỳ tự đồng bộ (phút) — mặc định 60") },
        },
        buttons = {
            {
                {
                    text = _("Huỷ"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Tiếp"),
                    callback = function()
                        local f = dialog:getFields()
                        UIManager:close(dialog)
                        local dir = Util.clean_text(f[1], 300)
                        local mins = tonumber(f[2]) or 60
                        if mins < 1 then mins = 1 end
                        if mins > 1440 then mins = 1440 end
                        UI.auto_toggle_dialog(cfg, dir, mins, on_save)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    return dialog
end

--- Bước 2: tick thành phần cần sync.
function UI.auto_toggle_dialog(cfg, dir, mins, on_save)
    local boxes = {}
    local rows = {
        { key = "auto_sync", label = _("Tự động đồng bộ (mở app · mỗi giờ · đóng sách · khi thoát)") },
        { key = "sync_books", label = _("Gửi & nhận SÁCH (chỉ thư mục ebooks)") },
        { key = "sync_notes", label = _("Gửi & nhận ghi chú / nét vẽ / highlight") },
        { key = "sync_ai", label = _("Gửi & nhận ghi chú AI") },
        { key = "sync_position", label = _("Gửi & nhận VỊ TRÍ đang đọc") },
    }
    local dialog
    dialog = ConfirmBox:new{
        text = string.format(_("Tự đồng bộ mỗi %d phút · ebooks: %s"),
            mins, dir ~= "" and dir or _("(mặc định koreader/ebooks)")),
        ok_text = _("Lưu"),
        cancel_text = _("Huỷ"),
        keep_dialog_open = true,
        ok_callback = function()
            local out = { ebooks_dir = dir, sync_minutes = mins }
            for _i = 1, #rows do
                out[rows[_i].key] = boxes[rows[_i].key].checked and true or false
            end
            UIManager:close(dialog)
            on_save(out)
        end,
        cancel_callback = function() UIManager:close(dialog) end,
    }
    for _i = 1, #rows do
        local r = rows[_i]
        boxes[r.key] = CheckButton:new{
            text = " " .. r.label,
            checked = cfg[r.key] ~= false,
            parent = dialog,
        }
        dialog:addWidget(boxes[r.key])
    end
    UIManager:show(dialog)
    return dialog
end

--- Chọn cách áp vị trí khi nhận: tự động / % sách / highlight cuối.
function UI.position_mode_dialog(cfg, on_save)
    local cur = tostring((cfg and cfg.position_mode) or "auto")
    local rows = {
        { key = "auto", label = _("Tự động (khuyên dùng) — highlight nếu gần chỗ đang đọc, còn lại theo %") },
        { key = "percent", label = _("Theo % sách (ổn định giữa các máy)") },
        { key = "highlight", label = _("Theo highlight cuối (chính xác theo văn bản)") },
    }
    local dialog
    local buttons = {}
    for _i = 1, #rows do
        local r = rows[_i]
        buttons[#buttons + 1] = { {
            text = (cur == r.key and "✓ " or "   ") .. r.label,
            callback = function()
                UIManager:close(dialog)
                if on_save then on_save(r.key) end
            end,
        } }
    end
    buttons[#buttons + 1] = { {
        text = _("Đóng"),
        callback = function() UIManager:close(dialog) end,
    } }
    dialog = ButtonDialog:new{ title = _("Cách nhận vị trí đọc"), buttons = buttons }
    UIManager:show(dialog)
    return dialog
end

function UI.show_text(title, text)
    UIManager:show(TextViewer:new{ title = title, text = text })
end

UI.HELP_TEXT = _([[
Đồng bộ dữ liệu giữa các máy — bản 2.4

A. NHÓM NHIỀU MÁY (tự động)
1) Máy đầu: SYNC → "Đồng bộ nhiều máy (nhóm)…" → "Thiết lập nhóm…" → Tạo nhóm mới
   → hiện MÃ NHÓM (uuid:secret) + QR.
2) Máy khác: cùng menu → "Thiết lập nhóm…" → Nhập mã nhóm (dán).
3) Ba nút:
   • ↑ Gửi lên nhóm     — đẩy ghi chú/AI/vị trí (+ sách nếu bật) lên nhóm
   • ↓ Tải về từ nhóm   — nhận dữ liệu mới về máy này
   • ↑↓ Gửi + Tải ngay  — làm cả hai chiều
4) Tự động: khi mở app, mỗi 60 phút, khi đóng sách và khi thoát app.
   Chỉ đồng bộ phần đã tick trong "Thành phần đồng bộ" (áp cho CẢ gửi và nhận).
5) Sách: chỉ lấy trong thư mục ebooks. Tự động chỉ TẢI sách khi bạn đang ở
   Thư mục chính (≤8MB/lần); muốn GỬI sách lên thì bấm "↑ Gửi lên nhóm".

B. GỬI/NHẬN TỰ DO (cho bạn bè)
- Địa chỉ: "Địa chỉ của tôi…" → UUID/QR. Ai có UUID chỉ GỬI được.
- Gửi: "Gửi cho máy khác…" → chọn máy (UUID) hoặc "Đăng lên Trang tổng"
  (công khai 48 giờ, ai cũng tải).
- Nhận: "Hộp thư đến…" → xem trước → Chấp nhận / Từ chối.
  Trang tổng → "Trang tổng…" → chọn gói → "Tải về".

Lưu ý
- Gói tự hết hạn sau 48 giờ; nhận xong máy chủ xoá.
- Vị trí đọc chỉ áp khi MỞ sách (không nhảy trang lúc đang đọc).
- Nét vẽ trên trang dễ lệch nếu 2 máy khác cỡ chữ/lề (mặc định tắt).
- Không gửi cài đặt chung / API key.
]])

return UI
