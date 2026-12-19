--[[--
note_actions.lua — LOGIC THUẦN cho nút "Viết" (M1: chữ).

ĐƯỜNG LƯU: chỉ dùng API gốc của KOReader, không gán state trực tiếp:
  - Highlight ĐÃ LƯU (index số) → ReaderHighlight:editNote(index) →
    ReaderBookmark:setBookmarkNote(index, false/nil, nil): InputDialog mở với
    note CÓ SẴN trong ô; CHỈ nút Lưu ghi (thay toàn bộ nội dung ô input),
    Cancel giữ nguyên. Không nối text (new_note = nil), không ghi đè âm thầm.
  - Bôi đen MỚI (index nil) → ReaderHighlight:addNote() → saveHighlight +
    editNote(index, true, nil): Cancel sẽ xoá highlight vừa tạo
    (setBookmarkNote nhánh is_new_note) → không để highlight rác.

KHÔNG: gán `annotation.note` trực tiếp · tự nối text · tự tạo highlight ngoài
đường gốc · đụng plugin khác (AI/TTS/…) · file Markdown.

M2 (canvas) sẽ thêm module riêng, không mở rộng file này bằng cách trộn UI.

@module writenote.note_actions
--]]

local NoteActions = {}

--- Mở cửa sổ ghi chú cho selection/highlight.
-- @table hl ReaderHighlight (ui.highlight) — nil/không phải table → "no_ui"
-- @number|nil index annotation index của highlight đã lưu; nil = bôi đen mới
-- @treturn boolean ok
-- @treturn string mode ("edit"|"add") khi ok, ngược lại mã lỗi:
--   "no_ui" | "bad_index" | "missing_annotation" | "no_selection" | "no_api"
function NoteActions.open(hl, index)
    if type(hl) ~= "table" then
        return false, "no_ui"
    end

    if index ~= nil then
        -- Highlight đã có → sửa note cũ (dialog chứa nội dung hiện tại).
        if type(index) ~= "number" or index < 1 or index % 1 ~= 0 then
            return false, "bad_index"
        end
        local annotations = hl.ui and hl.ui.annotation and hl.ui.annotation.annotations
        if type(annotations) ~= "table" or type(annotations[index]) ~= "table" then
            -- index lỗi thời (highlight đã bị xoá/sắp xếp lại) → không đụng gì
            return false, "missing_annotation"
        end
        if type(hl.editNote) ~= "function" then
            return false, "no_api"
        end
        -- is_new_note = nil → Cancel KHÔNG xoá annotation; Save thay note.
        hl:editNote(index)
        return true, "edit"
    end

    -- Chưa có index → cần selection đang giữ (yêu cầu giống native "Add note"
    -- vốn enable theo hold_pos; thêm selected_text làm lớp an toàn phụ).
    local has_selection = hl.hold_pos ~= nil
        or (type(hl.selected_text) == "table" and hl.selected_text.pos0 ~= nil)
    if not has_selection then
        return false, "no_selection"
    end
    if type(hl.addNote) ~= "function" then
        return false, "no_api"
    end
    -- addNote() không truyền text → không nối; Cancel (is_new_note=true) tự
    -- dọn highlight vừa save.
    hl:addNote()
    return true, "add"
end

return NoteActions
