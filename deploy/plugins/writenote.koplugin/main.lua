--[[--
writenote.koplugin — nút "Viết" trong menu khi bôi đen.

M1 (LUÔN có): mở đường ghi chú CÓ SẴN của KOReader (note_actions.lua) —
dialog gõ chữ, Lưu mới ghi, Cancel giữ nguyên.
M2 (CHÍNH THỨC — writenote_canvas_enabled, mặc định BẬT từ 2026-11-15): "Viết"
hiện chooser [Gõ chữ | Vẽ] → cửa sổ canvas (canvas.lua) vẽ nét vector lưu JSON
sidecar (draw_store.lua) + marker trong annotation note (save_actions.lua).
Mặc định bật = cài APK mới là vẽ được ngay, KHÔNG cần kích hoạt; menu vẫn cho
phép tắt (nilOrTrue: key chưa có → bật, user tắt → tắt).

Lifecycle: plugin được tạo per-ReaderUI kèm `document` (readerui.lua:464-478)
→ đăng ký nút trong init() khi có ui.highlight (đúng mẫu my_ai); nút sống
cùng reader UI nên không cần unregister toàn cục. Cửa sổ canvas tự đăng ký/
hủy stylus callback theo onShow/onCloseWidget của chính nó.

Không ghi log nội dung sách/ghi chú (plan §5) — chỉ log mã lỗi/đếm.
--]]

local NoteActions = require("note_actions")
local NoteHook = require("note_hook")
local SaveActions = require("save_actions")
local Strokes = require("strokes")
local DrawStore = require("draw_store")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")

local WriteNote = WidgetContainer:extend{
    name = "writenote",
    is_doc_only = true, -- chỉ dùng trong Reader (cần highlight/selection)
}

-- Mã lỗi từ note_actions.lua → thông báo tiếng Việt.
local NOTE_ERRORS = {
    no_ui = _("Không mở được ghi chú — trạng thái sách không hợp lệ."),
    bad_index = _("Không xác định được đoạn đang chọn."),
    missing_annotation = _("Đoạn đã chọn không còn trong danh sách highlight."),
    no_selection = _("Hãy bôi đen một đoạn trước khi viết."),
    no_api = _("Không mở được ghi chú — plugin đang thiếu thành phần."),
}

-- Mã lỗi khi MỞ canvas → tiếng Việt.
local OPEN_ERRORS = {
    no_ui = _("Cần mở một cuốn sách để dùng canvas."),
    no_selection = _("Hãy bôi đen một đoạn trước khi vẽ."),
    missing_annotation = _("Đoạn đã chọn không còn trong danh sách highlight."),
    id_mismatch = _("File bản vẽ thuộc định danh khác — không mở (giữ nguyên file)."),
    corrupt_keep = _("File bản vẽ cũ không đọc được — không mở (giữ nguyên file)."),
    no_module = _("Không mở được cửa sổ vẽ (thiếu thành phần)."),
    already_open = _("Cửa sổ vẽ đang mở."),
}

-- Lỗi riêng của đường "Xem bản vẽ" (nút B-1) — chỉ xem, KHÔNG bao giờ tạo mới.
local VIEW_ERRORS = {
    no_marker = _("Ghi chú này chưa có bản vẽ để xem."),
    no_file = _("Chưa có file bản vẽ cho sách này — chưa xem được."),
    no_drawing = _("Bản vẽ của ghi chú này không còn trong file — dữ liệu giữ nguyên."),
}

-- Cảnh báo khi MỞ để vẽ mà marker trỏ vào dữ liệu không tròn vẹn
-- (kế hoạch §6.2: phải BÁO, không âm thầm vẽ mới).
local OPEN_WARNINGS = {
    json_missing = _("Ghi chú đã gắn bản vẽ nhưng chưa có file bản vẽ — sẽ vẽ mới và tạo file."),
    drawing_missing = _("Bản vẽ của ghi chú này không còn trong file — sẽ vẽ mới; các bản vẽ khác giữ nguyên."),
}

-- Mặc định BẬT (nilOrTrue): key chưa tồn tại (máy mới cài) → canvas dùng được
-- ngay. Chỉ tắt khi user chủ động toggle menu (lưu false).
local function canvas_enabled()
    return G_reader_settings:nilOrTrue("writenote_canvas_enabled")
end

local function notify(msg)
    UIManager:show(Notification:new{ text = msg })
end

-- Deep copy selection (pos0/pos1: string (rolling) hoặc table nested (paging))
local function deep_copy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do
        t[k] = deep_copy(x)
    end
    return t
end

-- Cắt chuỗi theo byte NHƯNG KHÔNG cắt giữa ký tự UTF-8.
-- Bắt lỗi thật 2026-11-14 (soi JSON trên Tab8C): text:sub(1, 80) cắt cụt
-- byte 0xE1 → JSON chứa UTF-8 hỏng (python strict từ chối đọc; parser lỏng
-- vẫn đọc được nhưng file không còn hợp lệ chuẩn).
local function utf8_safe_cut(s, max_bytes)
    if type(s) ~= "string" or #s <= max_bytes then return s end
    local pos = 1
    while pos <= #s do
        local b = s:byte(pos)
        local len = b < 0x80 and 1 or b >= 0xF0 and 4
            or b >= 0xE0 and 3 or b >= 0xC0 and 2 or 1
        if pos + len - 1 > max_bytes then break end -- ký tự vượt giới hạn → dừng
        pos = pos + len
    end
    return s:sub(1, pos - 1)
end

-- Anchor cho drawing: vị trí + đoạn trích (info/recovery — KHÔNG làm định danh).
local function build_anchor(hl, src, page_hint)
    local kind = hl.ui.rolling and "rolling" or "paging"
    local page = page_hint
    if page == nil and kind == "paging" and type(src.pos0) == "table" then
        page = src.pos0.page
    end
    local text = src.text or ""
    return {
        kind = kind,
        page = page,
        pos0 = src.pos0,
        pos1 = src.pos1,
        excerpt = utf8_safe_cut(text, 80), -- dữ liệu người dùng trong JSON — KHÔNG log
    }
end

function WriteNote:init()
    if self.ui.highlight then
        self:addToHighlightDialog()
    end
    if self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
    self:install_note_hooks()
end

-- C (kế hoạch §5): thêm lối "Xem bản vẽ" vào CHÍNH cửa sổ ghi chú (note view
-- + editor). Plugin-only, không sửa core; callback mở canvas CHẾ ĐỘ CHỈ XEM.
function WriteNote:install_note_hooks()
    local ui = self.ui
    if type(ui) ~= "table" or type(ui.highlight) ~= "table" then return false end
    local ok, installed = pcall(NoteHook.install, ui, function(index)
        self:open_canvas(ui.highlight, index, true)
    end)
    if not ok then
        logger.warn("writenote: note hook install failed: " .. tostring(installed))
        return false
    end
    if installed then
        logger.dbg("writenote: note view hooks installed")
    end
    return installed == true
end

--------------------------------------------------------------------------------
-- Menu chính: cờ thử nghiệm canvas
--------------------------------------------------------------------------------

function WriteNote:addToMainMenu(menu_items)
    menu_items.writenote_canvas = {
        text = _("Viết: cho phép vẽ canvas"),
        sorting_hint = "more_tools",
        checked_func = function()
            return canvas_enabled()
        end,
        callback = function()
            local cur = canvas_enabled()
            G_reader_settings:saveSetting("writenote_canvas_enabled", not cur)
            logger.dbg("writenote: canvas flag -> " .. tostring(not cur))
        end,
    }
end

--------------------------------------------------------------------------------
-- Nút "Viết" trong menu bôi đen
--------------------------------------------------------------------------------

function WriteNote:addToHighlightDialog()
    -- Key "12_1_write_note": sau "12_0_make_handmade_toc_item" (readerhandmade)
    -- và trước "12_generate_qr_code"/"12_search" — 12_search vẫn là nút cuối
    -- theo thứ tự alphabet mà ReaderHighlight:onShowHighlightMenu dùng.
    self.ui.highlight:addToHighlightDialog("12_1_write_note", function(this, index)
        return {
            text = _("Viết"),
            -- Highlight đã lưu (index) → luôn sửa được; bôi đen mới → cần
            -- hold selection (đồng điều kiện enable của native "Add note").
            enabled = index ~= nil or this.hold_pos ~= nil,
            callback = function()
                if canvas_enabled() then
                    self:show_write_chooser(this, index)
                else
                    self:open_text(this, index)
                end
            end,
        }
    end)

    -- B-1 (kế hoạch §4): nút "Xem bản vẽ" — CHỈ hiện khi annotation đã có
    -- marker (từng lưu bản vẽ). Hook có sẵn show_in_highlight_dialog_func
    -- (readerhighlight.lua:1543) → chỉ đụng plugin, KHÔNG sửa core KOReader.
    -- Bấm → mở thẳng canvas với đúng nét cũ (không qua chooser, không tạo mới).
    self.ui.highlight:addToHighlightDialog("12_2_view_drawing", function(this, index)
        local anns = this.ui.annotation and this.ui.annotation.annotations
        local ann = index and anns and anns[index]
        local has_drawing = ann ~= nil and Strokes.find_marker(ann.note) ~= nil
        return {
            text = _("Xem bản vẽ"),
            show_in_highlight_dialog_func = function() return has_drawing end,
            callback = function()
                self:open_canvas(this, index, true)
            end,
        }
    end)
end

--------------------------------------------------------------------------------
-- M1: đường chữ (y hệt behavior đã verify)
--------------------------------------------------------------------------------

function WriteNote:open_text(hl, index)
    local ok, code = NoteActions.open(hl, index)
    if ok then
        logger.dbg("writenote: opened note window mode=" .. code)
    else
        local msg = NOTE_ERRORS[code] or _("Không mở được ghi chú.")
        notify(msg)
        logger.warn("writenote: open failed: " .. tostring(code))
    end
end

--------------------------------------------------------------------------------
-- M2: chooser + mở canvas
--------------------------------------------------------------------------------

function WriteNote:show_write_chooser(hl, index)
    local chooser
    chooser = ButtonDialog:new{
        title = _("Viết"),
        width_factor = 0.55,
        buttons = {
            {
                { text = _("Gõ chữ"), callback = function()
                    UIManager:close(chooser)
                    self:open_text(hl, index)
                end },
                { text = _("Vẽ"), callback = function()
                    UIManager:close(chooser)
                    self:open_canvas(hl, index)
                end },
            },
            {
                { text = _("Hủy"), callback = function()
                    UIManager:close(chooser)
                end },
            },
        },
    }
    UIManager:show(chooser)
end

function WriteNote:open_canvas(hl, index, view_only)
    if self._canvas then
        notify(OPEN_ERRORS.already_open)
        return
    end
    if view_only and not index then
        -- nút "Xem bản vẽ" chỉ dành cho highlight ĐÃ lưu (có index)
        notify(VIEW_ERRORS.no_marker)
        return
    end
    local ui = hl.ui
    if not (ui and ui.document and ui.doc_settings and ui.annotation) then
        notify(OPEN_ERRORS.no_ui)
        return
    end
    -- lazy load: module canvas kéo theo widget KOReader (chỉ có khi chạy thật)
    local ok_c, CanvasDialog = pcall(require, "canvas")
    if not ok_c or not CanvasDialog then
        logger.err("writenote: canvas module load failed: " .. tostring(CanvasDialog))
        notify(OPEN_ERRORS.no_module)
        return
    end

    -- 1. Capture TRƯỚC khi đóng menu (selection còn sống)
    local captured, anchor, note_text
    if index then
        local ann = ui.annotation.annotations[index]
        if not ann then
            notify(OPEN_ERRORS.missing_annotation)
            return
        end
        anchor = build_anchor(hl, ann, ann.page)
        note_text = ann.note
    else
        hl:highlightFromHoldPos()
        local st = hl.selected_text
        if not (st and st.pos0 and st.pos1) then
            notify(OPEN_ERRORS.no_selection)
            return
        end
        captured = deep_copy(st)
        if type(captured) ~= "table" then
            notify(OPEN_ERRORS.no_ui)
            return
        end
        anchor = build_anchor(hl, captured, nil)
    end

    -- 2. document_id — định danh SÁCH (trong .sdr → theo sách khi rename/move;
    -- KHÔNG dựa tên file/hash — plan §3). Generate + flush ngay 1 lần.
    local document_id = ui.doc_settings:readSetting("writenote_document_id")
    if not document_id or document_id == "" then
        document_id = Strokes.gen_id()
        ui.doc_settings:saveSetting("writenote_document_id", document_id)
        local ok_f = pcall(ui.saveSettings, ui)
        if not ok_f then
            logger.warn("writenote: document_id flush failed (sẽ retry lần lưu)")
        end
    end

    -- 3. drawing qua marker trong note + load sớm (corrupt/id/orphan check)
    local marker_id = Strokes.find_marker(note_text)
    local drawing_id = marker_id or Strokes.gen_id()
    local doc, doc_err = DrawStore.load(document_id)
    local drawing, force = nil, false

    ---------------------------------------------------------------- XEM (B-1)
    -- Chỉ xem: mở đúng khi dữ liệu có thật; thiếu/nhầm/hỏng → BÁO và dừng,
    -- KHÔNG tạo mới, KHÔNG hỏi ghi đè, KHÔNG đụng file (kế hoạch §4, §6.2).
    if view_only then
        if not marker_id then
            notify(VIEW_ERRORS.no_marker)
            return
        end
        if doc_err == "id_mismatch" then
            notify(OPEN_ERRORS.id_mismatch)
            logger.warn("writenote: view json id_mismatch")
            return
        elseif doc_err == "missing" then
            notify(VIEW_ERRORS.no_file)
            logger.warn("writenote: view but json missing")
            return
        elseif doc_err then
            notify(OPEN_ERRORS.corrupt_keep)
            logger.warn("writenote: view json unreadable: " .. tostring(doc_err))
            return
        end
        drawing = Strokes.get_drawing(doc, drawing_id)
        if not drawing then
            notify(VIEW_ERRORS.no_drawing)
            logger.warn("writenote: view but drawing missing")
            return
        end
        self:_show_canvas(hl, index, anchor, captured, document_id, drawing_id,
            drawing, false)
        return
    end

    if doc_err == "id_mismatch" then
        notify(OPEN_ERRORS.id_mismatch)
        logger.warn("writenote: json id_mismatch at open")
        return
    elseif doc_err and doc_err ~= "missing" then
        if marker_id then
            -- marker trỏ vào file hỏng → dừng, KHÔNG ghi đè (plan §3)
            notify(OPEN_ERRORS.corrupt_keep)
            logger.warn("writenote: json unreadable with marker: " .. tostring(doc_err))
            return
        end
        -- không có marker → hỏi user trước khi cho lưu mới đè (backup bản hỏng)
        UIManager:show(ConfirmBox:new{
            text = _("File bản vẽ cũ không đọc được. Vẽ mới sẽ thay thế nó — "
                .. "bản hỏng được giữ làm backup?"),
            ok_callback = function()
                self:_show_canvas(hl, index, anchor, captured, document_id,
                    drawing_id, nil, true)
            end,
            -- Hủy → KHÔNG mở (file giữ nguyên) — plan §3
        })
        return
    elseif doc then
        if marker_id then
            drawing = Strokes.get_drawing(doc, drawing_id)
            if not drawing then
                -- marker nhưng drawing mất → vẽ mới CÙNG id (không đụng bản
                -- vẽ khác) — PHẢI báo cho người dùng biết (plan §6.2)
                logger.warn("writenote: drawing missing for marker — fresh same id")
                notify(OPEN_WARNINGS.drawing_missing)
            end
        end
        -- Orphan report: drawings không được marker nào trong sách trỏ tới
        -- (user đã sửa/xoá marker) — ĐẾM, không xoá, không log nội dung (plan §3)
        local referenced = {}
        for _, a in ipairs(ui.annotation.annotations or {}) do
            local rid = Strokes.find_marker(a.note)
            if rid then referenced[rid] = true end
        end
        local orphans = 0
        for id in pairs(doc.drawings) do
            if not referenced[id] then orphans = orphans + 1 end
        end
        if orphans > 0 then
            notify(tostring(orphans)
                .. " bản vẽ chưa gắn với đoạn văn nào — file được giữ nguyên.")
        end
    elseif doc_err == "missing" and marker_id then
        -- Ghi chú ĐÃ gắn marker nhưng file JSON chưa từng tồn tại → PHẢI báo
        -- trước khi vẽ mới (plan §6.2: kiểm khi JSON thiếu, không im lặng)
        logger.warn("writenote: marker present but json missing — fresh file")
        notify(OPEN_WARNINGS.json_missing)
    end

    self:_show_canvas(hl, index, anchor, captured, document_id, drawing_id,
        drawing, force)
end

-- Mở CanvasDialog với session closures (ensure_index/on_save/on_cancel/on_closed).
function WriteNote:_show_canvas(hl, index, anchor, captured, document_id,
        drawing_id, drawing, force)
    local ok_c, CanvasDialog = pcall(require, "canvas")
    if not ok_c or not CanvasDialog then
        notify(OPEN_ERRORS.no_module)
        return
    end
    local ui = hl.ui
    local created_index = nil -- annotation do phiên LƯU này tạo (fresh selection)

    -- Resolve/tạo annotation lúc LƯU (không tạo lúc mở → Hủy không để lại
    -- highlight mới ngoài ý muốn — plan M1/M2).
    local function ensure_index()
        if index then return index end
        if created_index then return created_index end
        if not captured then return nil, "missing_annotation" end
        -- probe: annotation trùng vị trí đã có? (F14 — ai_actions pattern)
        hl.selected_text = captured
        local ok_p, exist = pcall(ui.annotation.getItemIndex, ui.annotation,
            { pos0 = captured.pos0, pos1 = captured.pos1 }, true)
        if ok_p and exist then
            hl.selected_text = nil
            return exist
        end
        -- tạo mới theo native pattern (saveHighlight(true) + clear)
        local ok_s, idx = pcall(hl.saveHighlight, hl, true)
        pcall(function() hl:clear() end)
        hl.selected_text = nil
        if not ok_s or type(idx) ~= "number" then
            logger.warn("writenote: saveHighlight failed in ensure_index")
            return nil, "missing_annotation"
        end
        created_index = idx
        return idx
    end

    local function on_save(drawing_snapshot)
        local p = {
            hl = hl,
            document_id = document_id,
            drawing_id = drawing_id,
            book_file = ui.document.file,
            force = force,
            ensure_index = ensure_index,
        }
        local ok_s, res, err = pcall(SaveActions.save, p, drawing_snapshot)
        if not ok_s then
            logger.err("writenote: save exception: " .. tostring(res))
            return false, "exception"
        end
        if res then
            created_index = nil -- đã gắn marker → không còn gì phải dọn
            return true
        end
        return false, err
    end

    local function on_cancel()
        -- Hủy sau khi phiên LƯU đã tạo annotation nhưng CHƯA gắn marker → dọn
        if created_index then
            local ann = ui.annotation.annotations[created_index]
            if ann and not Strokes.find_marker(ann.note) then
                pcall(hl.deleteHighlight, hl, created_index)
                logger.dbg("writenote: removed annotation created this session")
            end
            created_index = nil
        end
    end

    local function on_closed()
        self._canvas = nil
    end

    -- Đóng menu highlight + dọn selection (đã capture xong)
    pcall(function() hl:onClose() end)

    self._canvas = CanvasDialog:new{
        drawing = drawing,
        drawing_id = drawing_id,
        anchor = anchor,
        on_save = on_save,
        on_cancel = on_cancel,
        on_closed = on_closed,
    }
    UIManager:show(self._canvas)
    logger.dbg("writenote: canvas opened, drawing=" .. drawing_id)
end

return WriteNote
