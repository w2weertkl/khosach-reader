--[[--
note_hook.lua — lối "Xem bản vẽ" ngay trong cửa sổ ghi chú (KHÔNG sửa core).

Vấn đề người dùng báo (2026-11-14, Tab 8C): bấm highlight → dialog "Ghi chú"
chỉ thấy text + marker `[KHO-VE:…]`, muốn xem hình phải đi đường
Menu Highlight → … → "Xem bản vẽ". Nút đó hiện CHỈ có trong highlight menu,
chưa có trong cửa sổ ghi chú.

Cách làm (plugin-only, không patch core):
  - Bọc instance `ui.bookmark:setBookmarkNote` (mở InputDialog "Edit note")
    → sau khi core dựng dialog, thêm 1 Button "Xem bản vẽ" bằng API công khai
    `InputDialog:addWidget`. Chỉ thêm khi annotation CÓ marker (drawing thật).
  - Bọc instance `ui.highlight:showHighlightNoteOrDialog` (mở TextViewer "Note")
    → chèn 1 hàng nút vào `buttons_table` rồi `reinit()` — vẫn là API công khai
    của TextViewer.
  - Callback chỉ gọi `open_view(index)` (chế độ CHỈ XEM của canvas). Không
    đóng/lưu/xoá dialog ghi chú → text đang gõ dở không mất.
  - Không lưu/không sửa marker, note hay file JSON. Không thêm nút khi không
    có marker.

@module writenote.note_hook
--]]

local Strokes = require("strokes")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")

local NoteHook = {}

local VIEW_TEXT = _("Xem bản vẽ")

local function marker_of(ui, index)
    local anns = ui and ui.annotation and ui.annotation.annotations
    local ann = type(index) == "number" and anns and anns[index] or nil
    if type(ann) ~= "table" then return nil end
    return Strokes.find_marker(ann.note)
end

--- Index thật của annotation từ tham số setBookmarkNote (số hoặc item bảng).
function NoteHook.resolve_index(bookmark, item_or_index)
    if type(item_or_index) == "number" then return item_or_index end
    if type(item_or_index) ~= "table" then return nil end
    local get_idx = bookmark and bookmark.getBookmarkItemIndex
    if type(get_idx) ~= "function" then return nil end
    local ok, idx = pcall(get_idx, bookmark, item_or_index)
    if ok and type(idx) == "number" then return idx end
    return nil
end

--- Có marker trong annotation[index]? Dùng để quyết định có thêm nút.
function NoteHook.has_marker(ui, index)
    return marker_of(ui, index) ~= nil
end

local function top_widget()
    if type(UIManager.getTopmostVisibleWidget) ~= "function" then return nil end
    local ok, widget = pcall(UIManager.getTopmostVisibleWidget, UIManager)
    if ok then return widget end
    return nil
end

--- Tìm widget đang mở THEO TIÊU ĐỀ trong window stack.
-- KHÔNG dùng getTopmostVisibleWidget: bàn phím ảo nằm TRÊN InputDialog nên
-- topmost là keyboard → nút không được thêm (bug thật trên Tab8C 2026-11-14:
-- "Chỉnh sửa ghi chú" mở dialog nhưng không có nút "Xem bản vẽ").
local function find_dialog(title)
    if type(title) ~= "string" then return nil end
    local stack = UIManager._window_stack
    if type(stack) == "table" then
        for i = #stack, 1, -1 do
            local w = stack[i] and stack[i].widget
            if type(w) == "table" and not w.invisible and w.title == title then
                return w
            end
        end
    end
    local top = top_widget()
    if type(top) == "table" and top.title == title then return top end
    return nil
end

local function safe_open(open_view, index)
    local ok, err = pcall(open_view, index)
    if not ok then
        logger.err("writenote: open view from note failed: " .. tostring(err))
    end
end

--- Ẩn bàn phím ảo trước khi mở canvas — KHÔNG đóng dialog (giữ text đang gõ).
-- LƯU Ý (Tab8C 2026-11-14): addWidget → InputDialog:init(true) tạo LẠI
-- _input_widget, nên keyboard đang hiện trong window stack là instance CŨ —
-- dialog:onCloseKeyboard() chỉ ẩn instance mới (không hiện) → keyboard cũ vẫn
-- nằm TRÊN canvas, che toolbar Lưu/Hủy. Vì vậy phải đóng thẳng mọi
-- VirtualKeyboard còn trong stack.
local function hide_keyboard(dialog)
    if type(dialog) ~= "table" then return end
    local ok, err = pcall(function()
        if type(dialog.onCloseKeyboard) == "function" then
            dialog:onCloseKeyboard()
        end
    end)
    if not ok then
        logger.warn("writenote: close keyboard failed: " .. tostring(err))
    end
    local stack = UIManager._window_stack
    if type(stack) ~= "table" then return end
    local victims = {}
    for i = 1, #stack do
        local w = stack[i] and stack[i].widget
        if type(w) == "table" and w.name == "VirtualKeyboard"
            and not w.invisible then
            victims[#victims + 1] = w
        end
    end
    for _, kb in ipairs(victims) do
        local ok_c = pcall(function() UIManager:close(kb) end)
        if ok_c then
            logger.info("writenote: closed virtual keyboard before canvas")
        else
            logger.warn("writenote: close virtual keyboard failed")
        end
    end
end

--- Thêm nút vào InputDialog "Edit note" (sau khi core đã show).
-- @treturn boolean đã thêm (false: không phải dialog / đã thêm / lỗi)
function NoteHook.attach_input_dialog(dialog, open_view, index)
    if type(dialog) ~= "table" or type(dialog.addWidget) ~= "function" then
        return false
    end
    if dialog._writenote_view_added then return false end

    local ok_b, Button = pcall(require, "ui/widget/button")
    if not ok_b or type(Button) ~= "table" or type(Button.new) ~= "function" then
        return false
    end
    local width
    if type(dialog.width) == "number" then
        local pad = type(dialog.button_padding) == "number" and dialog.button_padding or 0
        width = dialog.width - 2 * pad
    end
    local btn = Button:new{
        text = VIEW_TEXT,
        width = width,
        callback = function()
            -- Chỉ ẨN bàn phím (nếu đang mở), KHÔNG đóng dialog: text người
            -- dùng đang gõ còn nguyên khi quay lại từ canvas.
            hide_keyboard(dialog)
            safe_open(open_view, index)
        end,
        show_parent = dialog,
    }
    dialog._writenote_view_added = true
    local ok_add, err = pcall(dialog.addWidget, dialog, btn)
    if not ok_add then
        dialog._writenote_view_added = nil
        logger.warn("writenote: add view button to note dialog failed: "
            .. tostring(err))
        return false
    end
    pcall(function() UIManager:setDirty(dialog, "flashui") end)
    return true
end

--- Chèn hàng nút vào TextViewer "Note" (note view) rồi reinit.
function NoteHook.attach_textviewer(tv, open_view, index)
    if type(tv) ~= "table" or type(tv.buttons_table) ~= "table" then
        return false
    end
    if tv._writenote_view_added then return false end
    tv._writenote_view_added = true
    table.insert(tv.buttons_table, 1, {
        {
            text = VIEW_TEXT,
            callback = function() safe_open(open_view, index) end,
        },
    })
    if type(tv.reinit) == "function" then
        local ok, err = pcall(tv.reinit, tv)
        if not ok then
            logger.warn("writenote: note view reinit failed: " .. tostring(err))
            return false
        end
    else
        pcall(function() UIManager:setDirty(tv, "flashui") end)
    end
    return true
end

--- Cài hook (idempotent — gọi nhiều lần không bọc chồng).
-- @tparam table ui ReaderUI
-- @tparam function open_view fn(index) — mở canvas CHỈ XEM
-- @treturn boolean có ít nhất 1 hook được cài
function NoteHook.install(ui, open_view)
    if type(ui) ~= "table" or type(open_view) ~= "function" then
        return false
    end
    local installed = 0

    -- 1) Editor: ui.bookmark:setBookmarkNote → InputDialog "Edit note"
    local bm = ui.bookmark
    if type(bm) == "table" and type(bm.setBookmarkNote) == "function"
        and not bm._writenote_hooked then
        bm._writenote_hooked = true
        local orig = bm.setBookmarkNote
        bm.setBookmarkNote = function(self, item_or_index, ...)
            local index = NoteHook.resolve_index(self, item_or_index)
            local has = index ~= nil and marker_of(ui, index) ~= nil
            local r1, r2, r3 = orig(self, item_or_index, ...)
            if has then
                local dlg = find_dialog(_("Edit note"))
                if dlg then
                    NoteHook.attach_input_dialog(dlg, open_view, index)
                end
            end
            return r1, r2, r3
        end
        installed = installed + 1
    end

    -- 2) Note view: ui.highlight:showHighlightNoteOrDialog → TextViewer "Note"
    local hl = ui.highlight
    if type(hl) == "table" and type(hl.showHighlightNoteOrDialog) == "function"
        and not hl._writenote_hooked then
        hl._writenote_hooked = true
        local orig = hl.showHighlightNoteOrDialog
        hl.showHighlightNoteOrDialog = function(self, index)
            local has = marker_of(ui, index) ~= nil
            local r1, r2 = orig(self, index)
            if has then
                local tv = find_dialog(_("Note"))
                if tv then
                    NoteHook.attach_textviewer(tv, open_view, index)
                end
            end
            return r1, r2
        end
        installed = installed + 1
    end

    return installed > 0
end

return NoteHook
