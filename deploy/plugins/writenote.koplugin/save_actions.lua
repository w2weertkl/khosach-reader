--[[--
save_actions.lua — HỢP ĐỒNG LƯU BẢN VẼ = 2 NƠI (kế hoạch §3), logic thuần.

Thứ tự BẮT BUỘC (kế hoạch §3):
  1. JSON sidecar TRƯỚC (tmp → verify → rename nguyên tử). File cũ không đọc
     được → chỉ đè khi force (caller đã xác nhận user) và LUÔN backup trước.
  2. Annotation marker QUA ĐƯỜNG SỰ KIỆN của KOReader (giữ nguyên semantics
     của ReaderBookmark:setBookmarkNote nhánh Save — readerbookmark.lua:1411-1441):
     type transition highlight→note fire AnnotationsModified với đúng counters,
     writePdfAnnotation cho PDF, datetime update khi type không đổi.
     KHÔNG gán annotation.note đơn lẻ.
  3. Flush .sdr (hl.ui:saveSettings → annotation onSaveSettings + fsync).
  4. VERIFY cả 2 bền sau reload: đọc lại JSON từ disk + đọc lại .sdr từ disk
     (DocSettings:open) tìm marker. Chỉ trả true khi CẢ 2 OK.

Trả về mã lỗi (canvas.lua map sang tiếng Việt):
  no_document_id | json_load | json_save | put | missing_annotation |
  marker | verify | exception

@module writenote.save_actions
--]]

local DrawStore = require("draw_store")
local Strokes = require("strokes")

local ok_ev, Event_mod = pcall(require, "ui/event")
if not ok_ev then Event_mod = nil end
local ok_ds, DocSettings_mod = pcall(require, "docsettings")
if not ok_ds then DocSettings_mod = nil end

local SaveActions = {}

--- Lưu snapshot drawing.
-- @table p {
--   hl            : ReaderHighlight (hoặc mock cùng shape),
--   document_id   : string,
--   drawing_id    : string,
--   book_file     : string (đường dẫn sách — info field, KHÔNG làm định danh),
--   force         : bool (đã confirm ghi đè file hỏng ở lúc MỞ canvas),
--   ensure_index  : function() → idx|nil, err_code — resolve/tạo annotation
--                   (main closure: index hiện có → created_index → saveHighlight),
--   _Event        : override Event module (test),
--   _DocSettings  : override DocSettings module (test),
-- }
-- @table drawing snapshot từ Strokes.drawing_from_canvas
-- @treturn boolean ok, string|nil err_code
function SaveActions.save(p, drawing)
    if type(p) ~= "table" or type(p.hl) ~= "table" then return false, "no_ui" end
    if type(p.document_id) ~= "string" or p.document_id == "" then
        return false, "no_document_id"
    end
    if type(p.drawing_id) ~= "string" or p.drawing_id == "" then
        return false, "no_document_id"
    end
    if type(drawing) ~= "table" then return false, "put" end

    ---------------------------------------------------------------- 1. JSON
    local doc, lerr = DrawStore.load(p.document_id)
    if lerr == "missing" then
        doc = Strokes.new_doc(p.document_id)
    elseif not doc then
        -- "id_mismatch" KHÔNG bao giờ được force (file của id khác)
        if not p.force or lerr == "id_mismatch" then
            return false, "json_load"
        end
        local bak, berr = DrawStore.backup_corrupt(p.document_id)
        if not bak then
            return false, "json_load"
        end
        doc = Strokes.new_doc(p.document_id)
    end
    doc.file = p.book_file -- info field (KHÔNG phải định danh — xem plan §3)

    local pok, perr = Strokes.put_drawing(doc, drawing)
    if not pok then return false, "put" end

    local sok, serr = DrawStore.save(p.document_id, doc, p.force)
    if not sok then
        if serr == "corrupt_exists" or serr == "id_mismatch"
            or serr == "backup_failed" then
            return false, "json_load"
        end
        return false, "json_save"
    end

    ------------------------------------------------------- 2. Annotation marker
    local idx, ierr
    if type(p.ensure_index) == "function" then
        local ok, a, b = pcall(p.ensure_index)
        if not ok then return false, "exception" end
        idx, ierr = a, b
    end
    if not idx then return false, ierr or "missing_annotation" end

    local hl = p.hl
    local ann = hl.ui.annotation.annotations[idx]
    if not ann then return false, "missing_annotation" end

    local Event = p._Event or Event_mod
    if not Event then return false, "marker" end

    local new_note, changed = Strokes.add_marker(ann.note, p.drawing_id)
    if changed then
        -- Mirror ReaderBookmark:setBookmarkNote nhánh Save (readerbookmark.lua:1411-1441)
        local get_type = hl.ui.bookmark and hl.ui.bookmark.getBookmarkType
        if type(get_type) ~= "function" then return false, "marker" end
        local type_before = get_type(ann)
        ann.note = new_note
        if type(hl.writePdfAnnotation) == "function" then
            hl:writePdfAnnotation("content", ann, new_note)
        end
        local type_after = get_type(ann)
        if type_before ~= type_after then
            if type_before == "highlight" then
                hl.ui:handleEvent(Event:new("AnnotationsModified",
                    { ann, nb_highlights_added = -1, nb_notes_added = 1 }))
            else -- "bookmark" → "note" (hiếm — page bookmark có note)
                hl.ui:handleEvent(Event:new("AnnotationsModified",
                    { ann, nb_highlights_added = 1, nb_notes_added = -1 }))
            end
        else
            -- type không đổi → chỉ cập nhật datetime (giống line 1430-1432)
            hl.ui.annotation:onAnnotationsModified({ ann })
        end
    end

    ------------------------------------------------- 3. Flush .sdr (persistence)
    if type(hl.ui.saveSettings) ~= "function" then return false, "flush" end
    hl.ui:saveSettings() -- handleEvent(SaveSettings) → annotation:onSaveSettings
                         -- + doc_settings:flush() (util.writeToFile force_flush=fsync)

    ----------------------------------------------------------- 4. VERIFY cả 2
    -- a) JSON đọc lại từ disk
    local vdoc, verr = DrawStore.load(p.document_id)
    if not vdoc or not Strokes.get_drawing(vdoc, p.drawing_id) then
        return false, "verify"
    end
    -- b) .sdr đọc lại từ disk → marker phải có thật
    local DocSettings = p._DocSettings or DocSettings_mod
    if not DocSettings or type(p.book_file) ~= "string" then
        return false, "verify"
    end
    local fresh = DocSettings:open(p.book_file)
    local anns = fresh and fresh:readSetting("annotations")
    if type(anns) ~= "table" then return false, "verify" end
    local marker = Strokes.build_marker(p.drawing_id)
    local found = false
    for _, a in ipairs(anns) do
        if type(a) == "table" and type(a.note) == "string"
            and a.note:find(marker, 1, true) then
            found = true
            break
        end
    end
    if not found then return false, "verify" end

    return true
end

return SaveActions
