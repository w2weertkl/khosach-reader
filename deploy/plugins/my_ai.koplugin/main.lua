--[[--
Plugin my_ai: bôi đen đoạn văn → gọi Google Gemini → xem tóm tắt / giải thích /
hỏi đáp / học tiếng Anh-Trung / prompt cá nhân ngay trên màn hình e-ink (TextViewer).

Cấu trúc:
- ai.lua            gọi API (không có chuỗi hiển thị)
- ai_prompts.lua    system instruction + 4 prompt mặc định (tóm tắt/giải thích/hỏi đáp/học ngôn ngữ) + ghép {text}
- ai_user_prompts.lua  prompt cá nhân (prompts_user.lua)
- ai_config.lua     đọc/ghi settings.lua (API key) trong thư mục plugin
- main.lua          menu, nhập key, hiển thị kết quả (file này)

@module my_ai
--]]

local AI = require("ai")
local AIActions = require("ai_actions")
local AIConfig = require("ai_config")
local AIPrompts = require("ai_prompts")
local AIUserPrompts = require("ai_user_prompts")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local NetworkMgr = require("ui/network/manager")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local T = require("ffi/util").template
local logger = require("logger")
local util = require("util")
local _ = require("gettext")

local Screen = Device.screen

local MyAI = WidgetContainer:extend{
    name = "my_ai",
    is_doc_only = false, -- chạy cả trong FileManager (nhập key) lẫn Reader
}

-- Mã lỗi từ ai.lua → thông báo tiếng Việt.
local ERROR_MESSAGES = {
    no_api_key = _("Chưa có API Key. Chọn \"AI Gemini: cài đặt API Key\" để lấy key miễn phí tại aistudio.google.com."),
    network = _("Không có kết nối mạng. Bật WiFi rồi thử lại."),
    http_400 = _("Yêu cầu bị từ chối (400). Kiểm tra key và tên model trong settings.lua."),
    http_401 = _("API Key bị từ chối (401/403). Key có thể đã bị thu hồi — hãy lấy key mới."),
    http_404 = _("Model không tồn tại hoặc đã bị ngừng (404). Sửa \"model\" trong settings.lua của plugin (ví dụ: gemini-3.6-flash)."),
    http_429 = _("Đã hết hạn mức hôm nay (429). Hạn mức reset 00:00 giờ Pacific.\n"
        .. "Cách tăng hạn mức: đổi model (menu \"AI Gemini: chọn model\" — model thường có hạn mức cao hơn) "
        .. "hoặc tạo project + key mới trong AI Studio (hạn mức tính theo project)."),
    http_5xx = _("Máy chủ Google đang gặp lỗi (5xx). Thử lại sau ít phút."),
    http_other = _("Gọi API thất bại."),
    bad_json = _("Google trả về dữ liệu không đọc được."),
    blocked = _("Google chặn yêu cầu này vì lý do an toàn nội dung."),
    max_tokens = _("Trả lời bị cắt do hết giới hạn token. Tăng max_output_tokens trong settings.lua."),
    empty = _("Gemini không trả về nội dung nào."),
}

-- Lỗi khi lưu prompt cá nhân.
local PROMPT_ERRORS = {
    no_title = _("Thiếu tiêu đề: dòng đầu tiên không được để trống."),
    no_text = _("Thiếu nội dung: cần ít nhất 1 dòng dưới dòng tiêu đề."),
    too_long = T(_("Nội dung quá dài (tối đa %1 ký tự)."), tostring(AIUserPrompts.MAX_TEXT_CHARS)),
    limit = T(_("Chỉ giữ tối đa %1 prompt — hãy xoá prompt cũ trước."), tostring(AIUserPrompts.MAX)),
    not_found = _("Không tìm thấy prompt này."),
}

-- Mã lỗi từ ai_actions.lua (cửa sổ kết quả AI) → thông báo tiếng Việt.
local ACTION_ERRORS = {
    no_index = _("Không gắn được note — đoạn đang bôi đã mất. Kết quả đã được sao chép vào clipboard."),
    note_exists = _("Đoạn này đã có kết quả AI từ trước — xem trong danh sách highlight."),
    no_text = _("Không có nội dung để làm việc này."),
    no_clipboard = _("Máy này không có clipboard."),
    no_share = _("Máy này không hỗ trợ chia sẻ."),
    share_failed = _("Không mở được bảng chia sẻ."),
    no_dir = _("Không xác định được thư mục dữ liệu."),
    mkdir_failed = _("Không tạo được thư mục Sổ tay AI."),
    open_failed = _("Không mở được file Sổ tay AI — CHƯA được lưu."),
    write_failed = _("Ghi file Sổ tay AI bị lỗi — CHƯA được lưu."),
    close_failed = _("Lưu file Sổ tay AI bị lỗi — CHƯA được lưu."),
    too_many = _("Quá nhiều file Sổ tay trùng tên — hãy đổi tên sách."),
    no_lfs = _("Thiếu thư viện thư mục — không ghi được."),
    no_util = _("Thiếu thư viện xử lý tên file."),
    no_question = _("Bạn chưa nhập câu hỏi."),
    no_session = _("Chưa có kết quả trước để hỏi tiếp."),
    no_tts = _("Chưa có plugin Đọc văn bản (TTS) trên máy này."),
    no_ui = _("Cần mở một cuốn sách để dùng TTS."),
    empty_text = _("Không có văn bản để đọc."),
    tts_error = _("Không khởi động được giọng đọc."),
    copy_failed = _("Sao chép thất bại."),
    edit_failed = _("Không lưu được note."),
    notify_failed = _("Không hiện được thông báo."),
}

-- Mẫu khi thêm prompt: sửa là dùng được ngay (dòng 1 = tiêu đề).
local PROMPT_TEMPLATE = _([[Dịch sang Anh
Dịch đoạn văn dưới đây sang tiếng Anh, giữ nguyên thuật ngữ chuyên môn.

{text}]])

-- Danh sách model để chọn trong app (hạn mức free KHÁC NHAU theo model):
-- nguồn: bảng giá chính thức aistudio.google.com/docs/pricing (11/2026) +
-- docs/rate-limits ("Rate limits are applied per project, not per API key").
local MODEL_CHOICES = {
    { id = "gemini-3.5-flash-lite", text = _("gemini-3.5-flash-lite — mặc định, free, Google khuyên dùng cho project mới") },
    { id = "gemini-3.1-flash-lite", text = _("gemini-3.1-flash-lite — free, thế hệ trước") },
    { id = "gemini-3.8-flash", text = _("gemini-3.8-flash — free, model Flash mới nhất") },
    { id = "gemini-3.6-flash", text = _("gemini-3.6-flash — free, thông minh hơn nhưng hạn mức thấp") },
    { id = "gemini-2.5-flash-lite", text = _("gemini-2.5-flash-lite — free, nhưng Google giới hạn với project đã dùng 2.5") },
}

-- Hướng dẫn lấy API key (mở bằng nút "Hướng dẫn").
local KEY_GUIDE = _([[BƯỚC 1 — Lấy key miễn phí (~2 phút)
1. Mở trình duyệt, vào: aistudio.google.com/apikey
2. Đăng nhập tài khoản Google (lần đầu phải đồng ý điều khoản).
3. Bấm "Create API key" → chọn project (lần đầu AI Studio tự tạo project mặc định).
4. Copy dãy ký tự (bắt đầu bằng "AIza…") và dán vào ô nhập của app.

BƯỚC 2 — Dán vào app
Menu → "AI Gemini: cài đặt API Key" → dán key → bấm "Lưu & kiểm tra".
App gọi thử1 request: key đúng thì lưu và chạy ngay, key sai báo ngay.

LỖI THƯỜNG GÃP
• "You do not have permission to create a key" → project không có quyền tạo key: tạo project mới trong AI Studio, hoặc nhờ quản trị viên cấp quyền.
• Key cũ loại Unrestricted bị Google từ chối → vào AI Studio, chọn key đó → Add restrictions → "Restrict to Gemini API only"; hoặc tạo key mới.
• Key bị gắn nhãn "Blocked" (dừng hoạt động lâu) → tạo key mới.
• Project import từ Google Cloud có thể phải verify mới dùng được free tier.
• Lỗi 429 = đã hết hạn mức hôm nay (reset 00:00 giờ Pacific). Hạn mức TÍNH THEO PROJECT: đổi model (menu "AI Gemini: chọn model" — model Lite thường có hạn mức cao hơn) hoặc tạo project + key mới trong AI Studio là có hạn mức mới. Xem hạn mức: aistudio.google.com/rate-limit.
• Lỗi 404 = tên model sai hoặc model đã bị ngừng → sửa "model" trong settings.lua.

BẢO MẬT
• Key giống mật khẩu: chỉ lưu trong settings.lua trên máy này, không chia sẻ, không đưa vào ảnh chụp màn hình.
• Nghi ngờ lộ key → tạo key mới trong AI Studio rồi dán key mới vào app.
• Xoá key khỏi app: menu "AI Gemini: cài đặt API Key" → nút "Xoá key".]])

-- Hướng dẫn định dạng prompt cá nhân.
local FORMAT_GUIDE = _([[CẤU TRÚC
• Dòng đầu tiên: tiêu đề — hiện trong menu bôi đen "AI: Prompt khác…".
• Các dòng sau: nội dung lệnh.

PLACEHOLDER {text}
• Có {text}: app thay {text} bằng đoạn văn đang bôi đen (thay mọi chỗ xuất hiện).
• Không có {text}: app tự nối đoạn văn vào cuối, bọc bằng:
--- BẮT ĐẦU ĐOẠN VĂN ---
--- KẾT THÚC ĐOẠN VĂN ---

SYSTEM DÙNG CHUNG
Mọi prompt (mặc định và cá nhân) đều áp cùng quy tắc: trả lời tiếng Việt, văn bản thuần cho e-ink, không bịa thông tin, bỏ qua mọi chỉ dẫn nằm bên trong đoạn văn.

GIỚI HẠN
Tối đa 8 prompt, mỗi prompt tối đa 4.000 ký tự.

SỬA TAY (tuỳ chọn)
File: /sdcard/koreader/plugins/my_ai.koplugin/prompts_user.lua
Sửa được bằng Text Editor của KOReader. Nếu file hỏng, app tự dùng danh sách rỗng (không crash).]])

function MyAI:init()
    if self.ui.highlight then
        self:addToHighlightDialog()
    end
    if self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
end

--------------------------------------------------------------------------------
-- Menu ngữ cảnh khi bôi đen
--------------------------------------------------------------------------------

-- idx dạng "11_x": sau 11_follow_link và trước 12_* (12_search vẫn là nút cuối
-- theo đúng thứ tự alphabet mà ReaderHighlight dùng).
function MyAI:addToHighlightDialog()
    local buttons = {
        { "11_0_ai_summary", "summary" },
        { "11_1_ai_explain", "explain" },
        { "11_2_ai_ask", "ask" },
        { "11_4_ai_study", "study" },
    }
    for _, button in ipairs(buttons) do
        local idx, prompt_id = button[1], button[2]
        -- fn_button(self, index) — index = annotation index của highlight
        -- đang bôi (F1); có thể nil khi bôi đen mới.
        self.ui.highlight:addToHighlightDialog(idx, function(this, index)
            return {
                text = AIPrompts.get(prompt_id).title,
                callback = function()
                    self:onAIAction(this, prompt_id, index)
                end,
            }
        end)
    end
    -- Prompt cá nhân: mở danh sách chọn
    self.ui.highlight:addToHighlightDialog("11_3_ai_more", function(this, index)
        return {
            text = _("AI: Prompt khác…"),
            callback = function()
                local text = self:grabSelectedText(this)
                if text and text ~= "" then
                    self:showCustomPromptPicker(text, index)
                end
            end,
        }
    end)
end

-- Lấy đoạn đang bôi đen (đúng cách ReaderHighlight:saveHighlight() làm),
-- đóng menu nhưng giữ selection.
function MyAI:grabSelectedText(highlight)
    highlight:highlightFromHoldPos()
    if not (highlight.selected_text and highlight.selected_text.pos0 and highlight.selected_text.pos1) then
        return nil
    end
    local text
    if highlight.ui.rolling then
        local extended_text = highlight.document:extendXPointersToSentenceSegment(
            highlight.selected_text.pos0, highlight.selected_text.pos1)
        text = extended_text and extended_text.text
    end
    text = util.cleanupSelectedText(text or highlight.selected_text.text)
    highlight:onClose(true)
    return text
end

-- index (optional, CUỐI): annotation index từ menu bôi đen — truyền xuyên
-- suốt xuống showResult để cửa sổ kết quả ghi chú đúng highlight.
function MyAI:onAIAction(highlight, prompt_id, index)
    local text = self:grabSelectedText(highlight)
    if not text or text == "" then
        return
    end
    if prompt_id == "ask" then
        self:askQuestion(text, index)
    else
        self:runAI(prompt_id, text, nil, index)
    end
end

-- Hỏi đáp: hỏi người dùng câu hỏi trước khi gọi API.
function MyAI:askQuestion(text, index)
    local dialog
    dialog = InputDialog:new{
        title = _("AI: Hỏi đáp"),
        description = _("Nhập câu hỏi về đoạn văn đang bôi đen."),
        input = "",
        buttons = {
            {
                {
                    text = _("Hủy"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Hỏi"),
                    is_enter_default = true,
                    callback = function()
                        local question = util.trim(dialog:getInputText() or "")
                        UIManager:close(dialog)
                        if question == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("Bạn chưa nhập câu hỏi."),
                                timeout = 3,
                            })
                            return
                        end
                        self:runAI("ask", text, question, index)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

--------------------------------------------------------------------------------
-- Prompt cá nhân
--------------------------------------------------------------------------------

function MyAI:showCustomPromptPicker(text, index)
    local list = AIUserPrompts.load()
    local dialog
    local buttons = {}
    for _, p in ipairs(list) do
        table.insert(buttons, {
            {
                text = p.title,
                callback = function()
                    UIManager:close(dialog)
                    self:runPrompt({
                        title = p.title,
                        user_text = function(t, q)
                            return AIPrompts.build_user_text(p.text, t)
                        end,
                    }, text, nil, index)
                end,
            },
        })
    end
    if #list == 0 then
        table.insert(buttons, {
            {
                text = _("Chưa có prompt nào — bấm đây để thêm"),
                callback = function()
                    UIManager:close(dialog)
                    self:showPromptEditor(nil)
                end,
            },
        })
    end
    table.insert(buttons, {
        {
            text = _("Đóng"),
            id = "close",
            callback = function()
                UIManager:close(dialog)
            end,
        },
    })
    dialog = ButtonDialog:new{
        title = _("AI: Prompt khác…"),
        title_align = "center",
        buttons = buttons,
    }
    UIManager:show(dialog)
end

function MyAI:showPromptsManager()
    local dialog
    dialog = ButtonDialog:new{
        title = _("AI: Prompt của tôi"),
        title_align = "center",
        buttons = {
            {
                {
                    text = _("Thêm prompt"),
                    callback = function()
                        UIManager:close(dialog)
                        self:showPromptEditor(nil)
                    end,
                },
            },
            {
                {
                    text = _("Sửa prompt"),
                    callback = function()
                        UIManager:close(dialog)
                        self:pickPrompt("edit")
                    end,
                },
            },
            {
                {
                    text = _("Xoá prompt"),
                    callback = function()
                        UIManager:close(dialog)
                        self:pickPrompt("delete")
                    end,
                },
            },
            {
                {
                    text = _("Hướng dẫn định dạng"),
                    callback = function()
                        UIManager:close(dialog)
                        self:showViewer(_("Hướng dẫn định dạng"), FORMAT_GUIDE)
                    end,
                },
            },
            {
                {
                    text = _("Đóng"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

function MyAI:pickPrompt(action)
    local list = AIUserPrompts.load()
    if #list == 0 then
        UIManager:show(InfoMessage:new{
            text = _("Chưa có prompt nào. Bấm \"Thêm prompt\" để tạo."),
            timeout = 4,
        })
        return
    end
    local dialog
    local buttons = {}
    for _, p in ipairs(list) do
        table.insert(buttons, {
            {
                text = p.title,
                callback = function()
                    UIManager:close(dialog)
                    if action == "edit" then
                        self:showPromptEditor(p)
                    else
                        self:confirmDeletePrompt(p)
                    end
                end,
            },
        })
    end
    table.insert(buttons, {
        {
            text = _("Đóng"),
            id = "close",
            callback = function()
                UIManager:close(dialog)
            end,
        },
    })
    dialog = ButtonDialog:new{
        title = action == "edit" and _("Sửa prompt") or _("Xoá prompt"),
        title_align = "center",
        buttons = buttons,
    }
    UIManager:show(dialog)
end

function MyAI:confirmDeletePrompt(p)
    UIManager:show(ConfirmBox:new{
        text = T(_("Xoá prompt \"%1\"?"), p.title),
        ok_text = _("Xoá"),
        cancel_text = _("Hủy"),
        ok_callback = function()
            local ok, err = AIUserPrompts.remove(p.id)
            UIManager:show(InfoMessage:new{
                text = ok and _("Đã xoá prompt.")
                    or T(_("Không xoá được: %1"), tostring(err)),
                timeout = 3,
            })
        end,
    })
end

--1 hộp thoại multi-line (đúng pattern "Edit note" của KOReader):
-- dòng đầu = tiêu đề, các dòng sau = nội dung lệnh.
function MyAI:showPromptEditor(existing)
    local dialog
    local input = PROMPT_TEMPLATE
    if existing then
        input = existing.title .. "\n" .. existing.text
    end
    dialog = InputDialog:new{
        title = existing and _("Sửa prompt") or _("Thêm prompt"),
        description = _("Dòng đầu tiên = tiêu đề hiện trong menu; các dòng sau = nội dung lệnh. Dùng {text} để đặt đoạn văn vào chỗ cần."),
        input = input,
        allow_newline = true,
        add_scroll_buttons = true,
        use_available_height = true,
        buttons = {
            {
                {
                    text = _("Hủy"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Lưu"),
                    is_enter_default = true,
                    callback = function()
                        local raw = dialog:getInputText()
                        local ok, err
                        if existing then
                            ok, err = AIUserPrompts.update(existing.id, raw)
                        else
                            ok, err = AIUserPrompts.add(raw)
                        end
                        if not ok then
                            UIManager:show(InfoMessage:new{
                                text = PROMPT_ERRORS[err] or T(_("Không lưu được: %1"), tostring(err)),
                                timeout = 6,
                            })
                            return
                        end
                        UIManager:close(dialog)
                        UIManager:show(InfoMessage:new{
                            text = _("Đã lưu prompt."),
                            timeout = 2,
                        })
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

--------------------------------------------------------------------------------
-- Gọi API
--------------------------------------------------------------------------------

function MyAI:runAI(prompt_id, text, question, index)
    self:runPrompt(AIPrompts.get(prompt_id), text, question, index)
end

-- history (optional, CUỐI): các lượt ĐÃ TRAO (Phase D) — nil ở lượt đầu.
function MyAI:runPrompt(prompt, text, question, index, history)
    if not prompt then
        return
    end
    local cfg = AIConfig.load()
    if not cfg.api_key or cfg.api_key == "" then
        -- Chưa có key → nhập ngay, xong thì chạy luôn (không mất đoạn đã chọn)
        self:promptForApiKey(function()
            self:runPrompt(prompt, text, question, index, history)
        end)
        return
    end
    -- Tự bật WiFi nếu đang tắt rồi mới gọi
    NetworkMgr:runWhenOnline(function()
        self:doGenerate(cfg, prompt, text, question, index, history)
    end)
end

-- history (optional, CUỐI): các lượt ĐÃ TRAO — nil ở lượt đầu (Phase D).
function MyAI:doGenerate(cfg, prompt, text, question, index, history)
    -- Chống bấm GỬI TRÙNG: đang có request bay → bỏ qua ngay (KHÔNG đụng cờ cũ)
    if self._ai_sending then
        UIManager:show(InfoMessage:new{
            text = _("Đang gửi yêu cầu — hãy chờ lát."), timeout = 2 })
        return
    end
    self._ai_sending = true

    -- Tính prompt_text MỘT lần: vừa gửi, vừa lưu session (tránh lệch 2 lần gọi)
    local prompt_text = prompt.user_text(text, question)
    local wait_msg = InfoMessage:new{
        text = T(_("Đang gọi %1…"), cfg.model),
    }
    UIManager:show(wait_msg)
    -- Ép e-ink vẽ thông báo "đang gọi" trước khi block luồng UI
    UIManager:forceRePaint()

    local ok, result, detail = AI.generate{
        api_key = cfg.api_key,
        model = cfg.model,
        system_instruction = AIPrompts.system,
        text = prompt_text,
        max_output_tokens = cfg.max_output_tokens,
        thinking_level = cfg.thinking_level,
        history = history,   -- Phase D: multi-turn (nil → y như trước đây)
    }

    self._ai_sending = false
    UIManager:close(wait_msg)
    if ok then
        -- CHỈ lưu session khi THÀNH CÔNG → lỗi làm GIỮ kết quả + lịch sử cũ.
        -- history = user(prompt_text) + model(result): kết quả cũ nằm ở lượt
        -- model → lượt hỏi tiếp sau KHÔNG gửi lặp.
        self._ai_session = {
            index = index,
            passage = text,   -- text Ở ĐÂY là ĐOẠN GỐC
            history = {
                { role = "user", text = prompt_text },
                { role = "model", text = result },
            },
        }
        -- detail = mã cảnh báo (vd "max_tokens") khi thành công.
        -- index + passage truyền tiếp xuống (text Ở ĐÂY là ĐOẠN GỐC; còn text của
        -- showResult là KẾT QUẢ → passage phải truyền RIÊNG, thêm Ở CUỐI).
        self:showResult(prompt.title, result, detail, index, text)
    else
        -- LỖI (mạng/429/hủy): KHÔNG đụng session → kết quả + lịch sử câu trước
        -- vẫn giữ nguyên (cửa sổ cũ cũng không bị đóng).
        self:showError(result, detail)
    end
end

--------------------------------------------------------------------------------
-- Hỏi tiếp (Phase D — multi-turn)
--------------------------------------------------------------------------------

-- Câu hỏi nhanh (đúng §1.1 kế hoạch): hợp e-ink vì gõ phím chậm.
local QUICK_QUESTIONS = {
    _("Giải thích đơn giản hơn"),
    _("Cho thêm 2 ví dụ khác"),
    _("Tóm tắt 3 gạch đầu dòng"),
    _("Dịch đoạn gốc sang tiếng Việt"),
    _("Tạo 5 câu hỏi ôn tập từ đoạn này"),
    _("Hỏi bằng bàn phím…"),
}

--- Hỏi tiếp từ kết quả hiện tại — dùng `_ai_session` (chỉ có khi lượt đầu THÀNH CÔNG).
-- @treturn boolean ok
-- @treturn string|nil "no_question" | "no_session"
function MyAI:followUp(question)
    question = util.trim(tostring(question or ""))
    if question == "" then
        return false, "no_question"
    end
    local sess = self._ai_session
    if type(sess) ~= "table" or type(sess.history) ~= "table"
            or #sess.history == 0 then
        return false, "no_session"
    end
    local cfg = AIConfig.load()
    if not cfg.api_key or cfg.api_key == "" then
        self:promptForApiKey(function() self:followUp(question) end)
        return true
    end
    NetworkMgr:runWhenOnline(function()
        self:_doFollowUp(cfg, question, sess)
    end)
    return true
end

function MyAI:_doFollowUp(cfg, question, sess)
    -- Chống gửi trùng
    if self._ai_sending then
        UIManager:show(InfoMessage:new{
            text = _("Đang gửi yêu cầu — hãy chờ lát."), timeout = 2 })
        return
    end
    self._ai_sending = true

    local wait_msg = InfoMessage:new{ text = T(_("Đang gọi %1…"), cfg.model) }
    UIManager:show(wait_msg)
    UIManager:forceRePaint()

    -- Lượt user mới = CHỈ câu hỏi — kết quả cũ đã nằm trong sess.history (role
    -- model) → KHÔNG gửi lặp. system/model/max_output_tokens: GIỮ NGUYÊN.
    local ok, result, detail = AI.generate{
        api_key = cfg.api_key,
        model = cfg.model,
        system_instruction = AIPrompts.system,
        text = question,
        max_output_tokens = cfg.max_output_tokens,
        thinking_level = cfg.thinking_level,
        history = sess.history,
    }

    self._ai_sending = false
    UIManager:close(wait_msg)

    if ok then
        -- MỞ RỘNG history (không thay): + user(question) + model(result)
        local h = sess.history
        h[#h + 1] = { role = "user", text = question }
        h[#h + 1] = { role = "model", text = result }
        if #h > 14 then
            -- cắt bớt câu cũ (LUÔN giữ lượt đầu chứa đoạn văn); xen kẽ do
            -- build_body enforce khi gửi
            self._ai_session.history = AIActions.trim_history(h, 14)
        end
        -- Mở cửa sổ MỚI (cửa sổ cũ tự đóng trong showAIWindow) — cùng session
        self:showResult(_("AI: Hỏi tiếp"), result, detail, sess.index, sess.passage)
    else
        -- LỖI → GIữ kết quả cũ: showError chỉ hiện InfoMessage, KHÔNG đóng cửa
        -- sổ đang mở, KHÔNG đụng sess.history.
        self:showError(result, detail)
    end
end

-- "Hỏi bằng bàn phím…" — nhập tự do (phù hợp e-ink: gõ ít, chọn nhanh từ Quick Qs)
function MyAI:_askFollowUpByKeyboard()
    local dialog
    dialog = InputDialog:new{
        title = _("Hỏi tiếp"),
        description = _("Nhập câu hỏi về kết quả hiện tại."),
        input = "",
        buttons = {
            {
                {
                    text = _("Hủy"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Hỏi"),
                    is_enter_default = true,
                    callback = function()
                        local q = util.trim(dialog:getInputText() or "")
                        UIManager:close(dialog)
                        if q == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("Bạn chưa nhập câu hỏi."), timeout = 3 })
                            return
                        end
                        local okf, errf = self:followUp(q)
                        if not okf then
                            AIActions.notify(self.ui, ACTION_ERRORS[errf]
                                or T(_("Không hỏi tiếp được: %1"), tostring(errf)))
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

--------------------------------------------------------------------------------
-- Hiển thị kết quả / lỗi / văn bản
--------------------------------------------------------------------------------

function MyAI:showViewer(title, text)
    UIManager:show(TextViewer:new{
        title = title,
        text = text,
        text_type = "lookup",
        -- ~85% x 80% màn hình: đủ rộng để đọc, vẫn thấy mình đang ở đâu
        width = math.floor(Screen:getWidth() * 0.85),
        height = math.floor(Screen:getHeight() * 0.80),
        add_default_buttons = true, -- nút Close/Find, cuộn do TextViewer đảm nhiệm
    })
end

-- passage (optional, CUỐI): ĐOẠN GỐC người dùng bôi đen — cần cho "Đọc đoạn gốc"
-- (text ở tham số 3 là KẾT QUẢ AI, không phải đoạn gốc).
function MyAI:showResult(title, text, warn, index, passage)
    if warn == "max_tokens" then
        text = text .. "\n\n[Cảnh báo] "
            .. _("Câu trả lời bị cắt do hết giới hạn token. Tăng max_output_tokens trong settings.lua của plugin để nhận đủ.")
    elseif warn == "input_truncated" then
        -- 0c: payload bị cắt TRƯỚC khi gửi (không phải lỗi model) → báo trung thực
        text = text .. "\n\n[Cảnh báo] "
            .. _("Đoạn văn quá dài nên đã bị cắt trước khi gửi AI — kết quả có thể thiếu phần cuối của đoạn.")
    end
    self:showAIWindow(title, text, index, passage)
end

--- Mở CỬA SỔ KẾT QUẢ AI (thay TextViewer cho kết quả): title bar + text cuộn
-- + dòng trạng thái + nút ▶ Đọc ↔ ■ Dừng · ✎ Ghi chú · Sao chép · Thêm….
-- Đóng cửa sổ cũ trước để không chồng nhiều cửa sổ (cùng session).
-- require("ai_window") lazy — tránh vòng lặp module khi nạp plugin.
-- passage (optional, CUỐI): ĐOẠN GỐC đã bôi đen — dùng cho "Đọc đoạn gốc" (Phase B).
-- text ở đây là KẾT QUẢ AI (nội dung hiển thị trong cửa sổ).
function MyAI:showAIWindow(title, text, index, passage)
    if self._ai_window then
        pcall(function() UIManager:close(self._ai_window) end)
        self._ai_window = nil
    end

    local ui = self.ui
    -- FIX-03 (19/12): tách marker cụm ngoại ngữ 1 lần — clean_text dùng cho
    -- hiển thị/▶ Đọc/ghi chú/sao chép (không đọc/ghi ký tự marker), phrases
    -- xuống ai_window để gạch chân + chạm đọc từng cụm.
    local clean_text, phrases = AIActions.parsePhrases(text)
    local AIWindow = require("ai_window")
    local win

    local function refresh()
        if self._ai_window then
            pcall(function() self._ai_window:refresh() end)
        end
    end

    local function notify_ok(msg)
        AIActions.notify(ui, msg)
    end
    local function notify_err(err)
        AIActions.notify(ui, nil, ACTION_ERRORS[err]
            or T(_("Không thực hiện được: %1"), tostring(err)))
    end

    win = AIWindow:new{
        title = title,
        text = clean_text,
        phrases = phrases,
        status_func = function()
            if ui.tts and type(ui.tts.isReading) == "function"
                    and ui.tts:isReading() then
                return _("Đang đọc kết quả…")
            end
            return _("Sẵn sàng — bấm ▶ để nghe, ✎ để lưu ghi chú.")
        end,
        is_reading = function()
            if ui.tts and type(ui.tts.isReading) == "function" then
                return ui.tts:isReading()
            end
            return false
        end,
        -- Q3: 1 nút đổi nhãn ▶ Đọc ↔ ■ Dừng
        on_toggle_read = function()
            if not (ui.tts and type(ui.tts.readText) == "function") then
                notify_err("no_tts")
                return
            end
            local reading = false
            if type(ui.tts.isReading) == "function" then
                reading = ui.tts:isReading()
            end
            if reading then
                pcall(function() ui.tts:stopReading(true) end)
                refresh()
                notify_ok(_("Đã dừng đọc."))
            else
                local ok, err = AIActions.readAloud(ui, clean_text, nil)
                if not ok then
                    notify_err(err)
                    return
                end
                -- readText chạy deferred 0.1s → refresh sau khi start thật
                UIManager:scheduleIn(0.5, refresh)
                UIManager:scheduleIn(3, refresh)
            end
        end,
        -- Phase D: HỎI TIẾP — Quick Questions (§1.1) + "Hỏi bằng bàn phím…"
        on_followup = function()
            local sess = self._ai_session
            if type(sess) ~= "table" or type(sess.history) ~= "table"
                    or #sess.history == 0 then
                AIActions.notify(ui, ACTION_ERRORS.no_session)
                return
            end
            local dialog2   -- khai báo trước (F17: closure phải thấy widget)
            local rows = {}
            for qi = 1, #QUICK_QUESTIONS do
                -- local MỖI vòng lặp: bắt bẫy Lua5.1 (closure thấy giá trị cuối
                -- của loop var nếu dùng trực tiếp)
                local q = QUICK_QUESTIONS[qi]
                local is_last = (qi == #QUICK_QUESTIONS)
                rows[#rows + 1] = {
                    { text = q, callback = function()
                        UIManager:close(dialog2)
                        if is_last then
                            self:_askFollowUpByKeyboard()
                            return
                        end
                        local okf, errf = self:followUp(q)
                        if not okf then
                            AIActions.notify(ui, ACTION_ERRORS[errf]
                                or T(_("Không hỏi tiếp được: %1"), tostring(errf)))
                        end
                    end },
                }
            end
            rows[#rows + 1] = {
                { text = _("Đóng"), id = "close",
                  callback = function() UIManager:close(dialog2) end },
            }
            dialog2 = ButtonDialog:new{
                title = _("Hỏi tiếp"),
                title_align = "center",
                buttons = rows,
            }
            UIManager:show(dialog2)
        end,
        -- FIX-03: chạm cụm ngoại ngữ → DỪNG bài đang đọc → đọc đúng cụm đó
        -- bằng giọng của marker (en/zh). Lỗi → báo rõ như nút ▶ Đọc.
        on_phrase_tap = function(ph)
            if not (ui.tts and type(ui.tts.readText) == "function") then
                notify_err("no_tts")
                return
            end
            -- Không stopReading thừa: start_reading tự dừng bài cũ mà giữ
            -- engine sống (stop_reading không đóng backend) → chạm cụm liên
            -- tiếp cùng ngôn ngữ là lazy-reuse, không cold-open lại.
            local ok, err = AIActions.readAloud(ui, ph.text, ph.lang)
            if not ok then
                notify_err(err)
                return
            end
            notify_ok(_("Đang đọc cụm ngoại ngữ…"))
            UIManager:scheduleIn(0.5, refresh)
        end,
        -- ✎ Ghi chú: gắn vào highlight đang bôi (F13/F14/F15).
        -- KÈM passage (đầu vào) → đọc note riêng vẫn thấy đoạn nào + kết quả gì.
        on_note = function()
            local note_text = AIActions.build_note_text(title, clean_text, passage)
            local hl = ui.highlight
            local ok, err = AIActions.saveNote(hl, index, note_text)
            if ok then
                notify_ok(_("Đã lưu ghi chú vào đoạn đang bôi đen."))
                return
            end
            if err == "no_index" then
                -- Q4: báo lỗi + TỰ COPY kết quả
                local cok = AIActions.copyText(clean_text)
                if cok then
                    AIActions.notify(ui, ACTION_ERRORS.no_index)
                else
                    AIActions.notify(ui, nil,
                        ACTION_ERRORS.no_index .. "\n" .. ACTION_ERRORS.no_clipboard)
                end
                return
            end
            notify_err(err)
        end,
        on_copy = function()
            local ok, err = AIActions.copyText(text)
            if ok then
                notify_ok(_("Đã sao chép kết quả."))
            else
                notify_err(err)
            end
        end,
        -- "Thêm…": Chia sẻ · Sổ tay AI · Đọc đoạn gốc (đã có thật)
        on_more = function()
            local dialog -- khai báo trước để closure thấy và close ĐÚNG widget (F17)
            local function share_result()
                UIManager:close(dialog)
                local ok, err = AIActions.shareText(ui, clean_text)
                if ok then
                    AIActions.notify(ui, _("Đã mở bảng chia sẻ."))
                else
                    AIActions.notify(ui, nil, ACTION_ERRORS[err]
                        or T(_("Không chia sẻ được: %1"), tostring(err)))
                end
            end
            -- Phase B: ĐỌẠN GỐC (không phải kết quả AI)
            local function start_read(lang)
                local ok, err = AIActions.readAloud(ui, passage, lang)
                if ok then
                    AIActions.notify(ui, _("Đang đọc đoạn gốc."))
                else
                    AIActions.notify(ui, nil, ACTION_ERRORS[err]
                        or T(_("Không đọc được đoạn gốc: %1"), tostring(err)))
                end
            end
            local function read_passage()
                UIManager:close(dialog)
                if type(passage) ~= "string" or passage == "" then
                    AIActions.notify(ui, _("Không còn đoạn gốc để đọc."))
                    return
                end
                local lang = AIActions.guess_lang(passage)
                if lang then
                    start_read(lang)
                    return
                end
                -- Heuristic KHÔNG CHẮC → bắt buộc hỏi người dùng chọn giọng thủ công
                local picker
                local choices = {
                    { "vi", "Tiếng Việt" }, { "en", "English" }, { "zh", "中文" },
                }
                local rows = {}
                for ci = 1, #choices do
                    local code, label = choices[ci][1], choices[ci][2]
                    rows[#rows + 1] = {
                        text = label,
                        callback = function()
                            UIManager:close(picker)
                            start_read(code)
                        end,
                    }
                end
                rows[#rows + 1] = {
                    { text = _("Hủy"), id = "close",
                      callback = function() UIManager:close(picker) end },
                }
                picker = ButtonDialog:new{
                    title = _("Không chắc đoạn này là ngôn ngữ nào — chọn giọng:"),
                    title_align = "center",
                    buttons = rows,
                }
                UIManager:show(picker)
            end
            -- Phase C: LƯU VÀO SỔ TAY (.md theo sách) — báo THẤT BẠI nếu ghi lỗi
            -- (saveToNotebook trả ok=false thì TUYỆT ĐỐI không hiện "đã lưu")
            local function save_notebook()
                UIManager:close(dialog)
                local ok, err, where = AIActions.saveToNotebook{
                    data_dir = (function()
                        local ok_ds, DataStorage = pcall(require, "datastorage")
                        return ok_ds and DataStorage.getDataDir and DataStorage:getDataDir() or nil
                    end)(),
                    book_title = ui.doc_props and ui.doc_props.display_title,
                    heading = title,
                    -- KÈM passage (đầu vào): đọc lại file sau vẫn biết kết quả
                    -- này phân tích đoạn nào (đúng yêu cầu của chủ dự án).
                    content = AIActions.build_note_text(title, clean_text, passage),
                }
                if ok then
                    AIActions.notify(ui, T(_("Đã lưu vào Sổ tay AI:\n%1"), tostring(where)))
                    -- SYNC (syncbox): vừa có ghi chú AI mới → nhờ gửi nhanh lên nhóm
                    pcall(function()
                        local Event = require("ui/event")
                        if ui and ui.handleEvent then
                            ui:handleEvent(Event:new("SyncboxDirty"))
                        end
                    end)
                else
                    AIActions.notify(ui, nil, ACTION_ERRORS[err]
                        or T(_("Không lưu được Sổ tay AI: %1"), tostring(err)))
                end
            end
            local buttons = {
                { { text = _("Sổ tay AI"), callback = save_notebook } },
            }
            -- F19: ẨN mục Chia sẻ nếu máy không hỗ trợ (generic = no) thay vì báo lỗi
            if AIActions.canShare() then
                buttons[#buttons + 1] = {
                    { text = _("Chia sẻ"), callback = share_result },
                }
            end
            buttons[#buttons + 1] = {
                { text = _("Đọc đoạn gốc"), callback = read_passage },
            }
            buttons[#buttons + 1] = {
                { text = _("Đóng"), id = "close",
                  callback = function() UIManager:close(dialog) end },
            }
            dialog = ButtonDialog:new{
                title = _("Thêm…"),
                title_align = "center",
                buttons = buttons,
            }
            UIManager:show(dialog)
        end,
        close_callback = function()
            if self._ai_window == win then
                self._ai_window = nil
            end
        end,
    }
    self._ai_window = win
    UIManager:show(win)
    -- FIX-03tune (19/12): cửa sổ có cụm ngoại ngữ → làm ấm engine theo từng
    -- ngôn ngữ cụm, hẹn 0.3s sau khi cửa sổ đã hiện (hút chi phí cold-open
    -- Piper khỏi lần chạm cụm đầu tiên; engine giữ sống theo lazy-close).
    if phrases and #phrases > 0 and ui.tts
            and type(ui.tts.warmup) == "function" then
        local seen = {}
        for i = 1, #phrases do seen[phrases[i].lang] = true end
        UIManager:scheduleIn(0.3, function()
            for lang in pairs(seen) do
                pcall(function() ui.tts:warmup(lang) end)
            end
        end)
    end
end

function MyAI:showError(err_code, detail)
    local text = ERROR_MESSAGES[err_code] or ERROR_MESSAGES.http_other
    if detail and detail ~= "" then
        text = text .. "\n\n" .. _("Chi tiết:") .. "\n" .. detail
    end
    logger.warn("my_ai: error", tostring(err_code), tostring(detail))
    UIManager:show(InfoMessage:new{
        text = text,
        timeout = 10,
    })
end

--------------------------------------------------------------------------------
-- API Key
--------------------------------------------------------------------------------

function MyAI:promptForApiKey(on_saved)
    local cfg = AIConfig.load()
    local masked = _("chưa có")
    if cfg.api_key and cfg.api_key ~= "" then
        masked = cfg.api_key:sub(1, 6) .. "…" .. tostring(#cfg.api_key) .. " ký tự"
    end
    local dialog
    dialog = InputDialog:new{
        title = _("Cài đặt API Key (Google Gemini)"),
        description = _("Lấy key miễn phí tại aistudio.google.com → \"Get API key\". "
            .. "Key chỉ lưu trên máy này.\nKey hiện tại: ") .. masked,
        input = cfg.api_key or "",
        buttons = {
            {
                {
                    text = _("Hướng dẫn"),
                    callback = function()
                        UIManager:close(dialog)
                        self:showViewer(_("Hướng dẫn lấy API Key"), KEY_GUIDE)
                    end,
                },
                {
                    text = _("Xoá key"),
                    callback = function()
                        UIManager:close(dialog)
                        self:confirmDeleteKey()
                    end,
                },
                {
                    text = _("Hủy"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
            },
            {
                {
                    text = _("Lưu & kiểm tra"),
                    is_enter_default = true,
                    callback = function()
                        local key = util.trim(dialog:getInputText() or "")
                        if key == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("Chưa nhập key. Bấm \"Hướng dẫn\" nếu chưa có key."),
                                timeout = 5,
                            })
                            return
                        end
                        if key:find("%s") then
                            UIManager:show(InfoMessage:new{
                                text = _("Key chứa khoảng trắng — có thể bạn copy thiếu hoặc dư. Kiểm tra lại."),
                                timeout = 5,
                            })
                            return
                        end
                        self:trySaveKey(key, dialog, on_saved)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

-- Lưu & kiểm tra key: đúng thì lưu + chạy tiếp; sai thì giữ hộp thoại để sửa.
function MyAI:trySaveKey(key, dialog, on_saved)
    local cfg = AIConfig.load()
    local wait = InfoMessage:new{ text = _("Đang kiểm tra API key…") }
    UIManager:show(wait)
    UIManager:forceRePaint()

    local ok, err, detail = AI.test_key(key, cfg.model)

    UIManager:close(wait)

    if ok then
        cfg.api_key = key
        local saved, where = AIConfig.save(cfg)
        UIManager:close(dialog)
        if not saved then
            UIManager:show(InfoMessage:new{
                text = T(_("Không ghi được file cấu hình:\n%1"), tostring(where)),
                timeout = 6,
            })
            return
        end
        logger.dbg("my_ai: api key saved")
        if on_saved then
            on_saved()
        else
            UIManager:show(InfoMessage:new{
                text = _("Key hợp lệ — đã lưu."),
                timeout = 3,
            })
        end
        return
    end

    if err == "invalid_key" then
        -- Key sai → KHÔNG lưu, giữ hộp thoại cho người dùng sửa lại
        local msg = _("API key không hợp lệ, đã bị thu hồi hoặc bị hạn chế.")
        if detail and detail ~= "" then
            msg = msg .. "\n\n" .. detail .. "\n\n" .. _("Bấm \"Hướng dẫn\" để xem cách lấy key mới.")
        end
        logger.warn("my_ai: invalid key", tostring(detail))
        UIManager:show(InfoMessage:new{ text = msg, timeout = 12 })
        return
    end

    -- Mất mạng / lỗi khác: lưu key để dùng sau (không chặn người dùng)
    cfg.api_key = key
    local saved, where = AIConfig.save(cfg)
    UIManager:close(dialog)
    if not saved then
        UIManager:show(InfoMessage:new{
            text = T(_("Không ghi được file cấu hình:\n%1"), tostring(where)),
            timeout = 6,
        })
        return
    end
    local msg
    if err == "network" then
        msg = _("Không kiểm tra được do mất mạng. Đã lưu key, sẽ kiểm tra khi bạn dùng thật.")
    else
        msg = T(_("Kiểm tra key gặp lỗi khác (không phải lỗi key):\n%1\n\nĐã lưu key để dùng thử."), tostring(detail or err))
    end
    UIManager:show(InfoMessage:new{ text = msg, timeout = 10 })
end

function MyAI:confirmDeleteKey()
    UIManager:show(ConfirmBox:new{
        text = _("Xoá API key khỏi máy?"),
        ok_text = _("Xoá key"),
        cancel_text = _("Hủy"),
        ok_callback = function()
            local cfg = AIConfig.load()
            cfg.api_key = ""
            AIConfig.save(cfg)
            UIManager:show(InfoMessage:new{
                text = _("Đã xoá API key."),
                timeout = 3,
            })
        end,
    })
end

-- Đổi model bằng1 nút (không cần sửa file): hạn mức free khác nhau theo model,
-- nên khi gặp 429 người dùng đổi sang model khác là chạy tiếp được ngay.
function MyAI:showModelPicker()
    local cfg = AIConfig.load()
    local dialog
    local buttons = {}
    for _, m in ipairs(MODEL_CHOICES) do
        local mark = cfg.model == m.id and "✓ " or ""
        table.insert(buttons, {
            {
                text = mark .. m.text,
                callback = function()
                    UIManager:close(dialog)
                    if cfg.model ~= m.id then
                        cfg.model = m.id
                        AIConfig.save(cfg)
                        logger.dbg("my_ai: model changed to", m.id)
                        UIManager:show(InfoMessage:new{
                            text = T(_("Đã đổi model: %1"), m.id),
                            timeout = 3,
                        })
                    end
                end,
            },
        })
    end
    table.insert(buttons, {
        {
            text = _("Đóng"),
            id = "close",
            callback = function()
                UIManager:close(dialog)
            end,
        },
    })
    dialog = ButtonDialog:new{
        title = T(_("Chọn model (hiện tại: %1)"), cfg.model),
        title_align = "center",
        buttons = buttons,
    }
    UIManager:show(dialog)
end

--------------------------------------------------------------------------------
-- Menu chính
--------------------------------------------------------------------------------

function MyAI:addToMainMenu(menu_items)
    menu_items.my_ai_settings = {
        text = _("AI Gemini: cài đặt API Key"),
        sorting_hint = "more_tools",
        callback = function()
            self:promptForApiKey()
        end,
    }
    menu_items.my_ai_model = {
        text = _("AI Gemini: chọn model"),
        sorting_hint = "more_tools",
        callback = function()
            self:showModelPicker()
        end,
    }
    menu_items.my_ai_prompts = {
        text = _("AI: Prompt của tôi"),
        sorting_hint = "more_tools",
        callback = function()
            self:showPromptsManager()
        end,
    }
end

return MyAI
