--[[--
ai_actions.lua — LOGIC THUẦN cho cửa sổ kết quả AI (V1: Ghi chú · Sao chép · Đọc TTS).

File này KHÔNG require widget UI (TitleBar / ScrollTextWidget / ButtonTable) để
deploy/verify/verify-my-ai.lua dofile + GỌI THẬT được trên host (nguyên tắc F11).
Chỉ require: logger · device · ui/uimanager · ui/widget/infomessage · gettext.

Trả về (ok, err) với err là MÃ NGẮN ("no_index", "note_exists", "no_clipboard"...)
để UI tự dịch ra tiếng Việt — cùng cách làm của ai.lua.

BAẢO MẬT F15 (bug thật, readerbookmark.lua:1396): setBookmarkNote với
is_new_note=true + người dùng bấm Cancel sẽ XOÁ highlight. Luồng ghi chú của
plugin LUÔN truyền is_new_note=false → Cancel không bao giờ mất highlight.

@module my_ai.ai_actions
--]]

local AIActions = {}

local logger = require("logger")
local _ = require("gettext")
local Device = require("device")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")

local function log_warn(...)
    logger.warn("ai_actions:", ...)
end

--------------------------------------------------------------------------------
-- Sao chép
--------------------------------------------------------------------------------

--- Máy có clipboard không? (Device.hasClipboard có thể là function yes/no
-- như KOReader, cũng có thể là boolean — chấp nhận cả hai).
local function clipboard_available()
    local ok, r = pcall(function()
        local hc = Device and Device.hasClipboard
        if type(hc) == "function" then
            return Device:hasClipboard()
        end
        return hc and true or false
    end)
    return ok and r or false
end

--- Sao chép text vào clipboard.
-- @treturn boolean ok
-- @treturn string|nil mã lỗi: "no_text" | "no_clipboard" | "copy_failed"
function AIActions.copyText(text)
    if type(text) ~= "string" or text == "" then
        return false, "no_text"
    end
    if not Device or not Device.input
            or type(Device.input.setClipboardText) ~= "function" then
        return false, "no_clipboard"
    end
    if not clipboard_available() then
        return false, "no_clipboard"
    end
    -- DOT call (đúng như textviewer.lua / translator.lua): hàm nhận text,
    -- KHÔNG nhận self.
    local ok, err = pcall(Device.input.setClipboardText, text)
    if not ok then
        log_warn("setClipboardText", tostring(err))
        return false, "copy_failed"
    end
    return true
end

--------------------------------------------------------------------------------
-- Chia sẻ (Android share sheet)
--------------------------------------------------------------------------------

--- Thiết bị có thể chia sẻ text không? (F19: android = yes, generic = no)
-- Dùng để ẨN mục "Chia sẻ" trên máy không hỗ trợ thay vì bấm vào rồi báo lỗi.
-- @treturn boolean
function AIActions.canShare()
    local ok, r = pcall(function()
        if type(Device.canShareText) == "function" then
            return Device:canShareText()
        end
        return Device.canShareText and true or false
    end)
    return ok and r or false
end

--- Mở bảng chia sẻ của Android với kết quả AI.
-- F19: `Device:doShareText(text, reason, title, mimetype)` — METHOD (self).
-- @table ui (không dùng trực tiếp — giữ cho khớp hợp đồng gọi từ UI)
-- @string text nội dung cần chia sẻ
-- @treturn boolean ok
-- @treturn string|nil "no_text" | "no_share" | "share_failed"
function AIActions.shareText(ui, text)
    if type(text) ~= "string" or text == "" then
        return false, "no_text"
    end
    if not AIActions.canShare() then
        return false, "no_share"
    end
    if type(Device.doShareText) ~= "function" then
        return false, "no_share"
    end
    -- Colon call: doShareText(self, text, reason, title, mimetype)
    local ok, err = pcall(Device.doShareText, Device, text,
        "Kho Sách", _("Kết quả AI"), "text/plain")
    if not ok then
        log_warn("doShareText", tostring(err))
        return false, "share_failed"
    end
    return true
end

--------------------------------------------------------------------------------
-- Ghi chú (gắn vào highlight của KOReader)
--------------------------------------------------------------------------------

--- Gắn kết quả AI vào highlight đang bôi.
--
-- Luồng (đã verify trong readerhighlight/readerannotation):
--   1. index có sẵn (từ callback menu bôi đen) → dùng ngay.
--   2. index nil → getItemIndex(probe) (F14 chống trùng) → có thì dùng;
--      không thì saveHighlight(true) (F13 trả về index, true = extend câu
--      cho khớp đoạn đã gửi AI).
--   3. highlight đã CÓ note → trả "note_exists" (F16: setBookmarkNote tự
--      NỐI TIẾP note cũ → phải chặn trước, không thì trùng lặp).
--   4. editNote(index, false, text) — is_new_note LUÔN false (F15).
--
-- @table hl ui.highlight (ReaderHighlight) — nil an toàn
-- @number|nil index annotation index (nil → tự resolve)
-- @string text nội dung note
-- @treturn boolean ok
-- @treturn string|nil "no_text" | "no_index" | "note_exists" | "edit_failed"
function AIActions.saveNote(hl, index, text)
    if type(text) ~= "string" or text == "" then
        return false, "no_text"
    end
    if type(hl) ~= "table" then
        return false, "no_index"
    end

    if type(index) ~= "number" then
        -- Chưa có index → resolve theo selection đang giữ (grabSelectedText
        -- gọi onClose(true) nên selected_text vẫn còn).
        local st = hl.selected_text
        if type(st) ~= "table" or not st.pos0 or not st.pos1 then
            return false, "no_index"
        end
        local ann = hl.ui and hl.ui.annotation
        local existing
        if type(ann) == "table" and type(ann.getItemIndex) == "function" then
            local ok, idx = pcall(ann.getItemIndex, ann,
                { pos0 = st.pos0, pos1 = st.pos1 }, true)
            if ok then
                existing = idx
            end
        end
        if existing then
            index = existing
        else
            if type(hl.saveHighlight) ~= "function" then
                return false, "no_index"
            end
            local ok, idx = pcall(hl.saveHighlight, hl, true)
            if not ok or type(idx) ~= "number" then
                log_warn("saveHighlight failed", tostring(idx))
                return false, "no_index"
            end
            index = idx
        end
    end

    -- F16: đã có note → KHÔNG truyền thêm (setBookmarkNote sẽ nối tiếp).
    local ann = hl.ui and hl.ui.annotation
    local item = type(ann) == "table" and ann.annotations
        and ann.annotations[index]
    if type(item) == "table" and item.note and item.note ~= "" then
        return false, "note_exists"
    end

    -- F15: is_new_note = false LUÔN (xem header file).
    local ok, err = pcall(hl.editNote, hl, index, false, text)
    if not ok then
        log_warn("editNote failed", tostring(err))
        return false, "edit_failed"
    end
    return true
end

--- Ghép tiêu đề + kết quả thành nội dung note (có tiền tố [AI · <title>]
-- để tìm lại trong danh sách annotation).
-- passage (optional, CUỐI): ĐOẠN GỐC người bôi đen — LUÔN kèm vào để người
-- học đọc lại thấy cả ĐẦU VÀO lẫn kết quả (nil/"" → giữ nguyên hành vi cũ).
-- @treturn string
function AIActions.build_note_text(title, result, passage)
    local out = ""
    if type(passage) == "string" and passage ~= "" then
        out = "ĐOẠN GỐC (đầu vào):\n" .. passage .. "\n\n"
    end
    return out .. "[AI · " .. tostring(title or "") .. "]\n\n"
        .. tostring(result or "")
end

--------------------------------------------------------------------------------
-- Đoạn gốc: đoán ngôn ngữ để đọc đúng giọng (Phase B)
--------------------------------------------------------------------------------

-- Stopword EN (chỉ từ đủ dài/đặc thù để ít khi trùng trong tiếng Việt)
local EN_MARKERS = { "the", "and", "was", "were", "that", "this", "with",
                     "from", "have", "has", "not", "but", "they", "you", "his" }

-- Chữ tiếng Việt CÓ DẤU THẶNG (không xuất hiện trong tiếng Anh chuẩn)
local VI_MARKS = { "đ", "ạ", "ả", "ấ", "ầ", "ẩ", "ẫ", "ậ", "ắ", "ằ", "ẳ", "ẵ", "ặ",
                   "ẹ", "ẻ", "ẽ", "ế", "ề", "ể", "ễ", "ệ", "ỉ", "ị", "ọ", "ỏ",
                   "ố", "ồ", "ổ", "ỗ", "ộ", "ớ", "ờ", "ở", "ỡ", "ợ", "ủ", "ụ",
                   "ứ", "ừ", "ử", "ữ", "ự", "ỳ", "ý", "ỵ", "ỷ", "ỹ" }

--- Đoán ngôn ngữ của đoạn gốc: "zh" | "vi" | "en" | nil (KHÔNG CHẮC).
-- Heuristic = PHỎNG ĐOÁN → khi trả nil, UI PHẢI HỎI người chọn giọng thủ công.
-- Thứ tự: Hán → dấu tiếng Việt đặc trưng → stopword EN → nil.
-- (Không dùng pattern có `|` — Lua pattern không hỗ trợ; tách nhánh bằng vòng lặp.)
-- @treturn string|nil
function AIActions.guess_lang(text)
    if type(text) ~= "string" or text == "" then
        return nil
    end
    -- 1) Có chữ Hán? byte đầu 0xE4-0xE9 (228-233) phủ U+4000-9FFF ≈ gần hết CJK
    if text:find("[\228-\233]") then
        return "zh"
    end
    -- 2) Chữ tiếng Việt có dấu thặng (đ/ạ/ả/ế/ộ/ỹ…) → "vi"
    for i = 1, #VI_MARKS do
        if text:find(VI_MARKS[i], 1, true) then
            return "vi"
        end
    end
    -- 3) Stopword tiếng Anh → "en"
    local lowered = text:lower()
    for i = 1, #EN_MARKERS do
        if lowered:find("%f[%a]" .. EN_MARKERS[i] .. "%f[%A]") then
            return "en"
        end
    end
    -- 4) Không chắc → nil để UI hỏi chọn giọng thủ công
    return nil
end

--------------------------------------------------------------------------------
-- Marker cụm ngoại ngữ (FIX-03 19/12): prompt study bọc cụm EN/ZH bằng
-- ⟦EN|...⟧ / ⟦ZH|...⟧ để cửa sổ kết quả gạch chân + chạm-đọc từng cụm.
-- Parser thuần (không require UI — host test gọi thật): tìm bằng plain-find
-- (byte của ⟦/⟧, không Lua pattern), đếm codepoint bằng byte đầu UTF-8
-- (charpos của TextBoxWidget cũng là chỉ số codepoint — textboxwidget.lua:294
-- splitToChars + comment :2418). Marker hỏng → rơi về text thường đọc được.
--------------------------------------------------------------------------------

local PHRASE_OPEN_EN = "⟦EN|"
local PHRASE_OPEN_ZH = "⟦ZH|"
local PHRASE_CLOSE = "⟧"

local function cp_count(s)
    local n = 0
    for i = 1, #s do
        local b = s:byte(i)
        if b < 0x80 or b >= 0xC0 then n = n + 1 end -- byte đầu, bỏ continuation
    end
    return n
end

--- Tách marker cụm ngoại ngữ khỏi text kết quả AI.
-- @treturn string clean_text (đã bỏ marker — dùng để hiển thị/đọc/ghi chú)
-- @treturn table phrases { {text, lang="en"|"zh", start_cp, end_cp} } —
--         start_cp/end_cp là chỉ số CODEPOINT 1-based trong clean_text.
function AIActions.parsePhrases(text)
    if type(text) ~= "string" or text == "" then
        return text or "", {}
    end
    local clean, phrases = {}, {}
    local pos, cp_clean = 1, 0
    while pos <= #text do
        local s_en = text:find(PHRASE_OPEN_EN, pos, true)
        local s_zh = text:find(PHRASE_OPEN_ZH, pos, true)
        local s, lang, open_len = nil, nil, 0
        if s_en and (not s_zh or s_en < s_zh) then
            s, lang, open_len = s_en, "en", #PHRASE_OPEN_EN
        elseif s_zh then
            s, lang, open_len = s_zh, "zh", #PHRASE_OPEN_ZH
        end
        if not s then
            local rest = text:sub(pos)
            clean[#clean + 1] = rest
            cp_clean = cp_clean + cp_count(rest)
            break
        end
        if s > pos then
            local pre = text:sub(pos, s - 1)
            clean[#clean + 1] = pre
            cp_clean = cp_clean + cp_count(pre)
        end
        local inner_start = s + open_len
        local e = text:find(PHRASE_CLOSE, inner_start, true)
        if not e then
            -- Marker không đóng: bỏ token mở, giữ phần trong làm chữ thường.
            pos = inner_start
        else
            local inner = text:sub(inner_start, e - 1)
            if inner ~= "" then
                local n = cp_count(inner)
                phrases[#phrases + 1] = {
                    text = inner, lang = lang,
                    start_cp = cp_clean + 1, end_cp = cp_clean + n,
                }
                clean[#clean + 1] = inner
                cp_clean = cp_clean + n
            end
            pos = e + #PHRASE_CLOSE
        end
    end
    return table.concat(clean), phrases
end

--- Cụm chứa codepoint `cp` (kết quả getCharPosAtXY) — nil nếu chạm ngoài cụm.
function AIActions.phraseAt(phrases, cp)
    if type(phrases) ~= "table" or type(cp) ~= "number" then return nil end
    for i = 1, #phrases do
        local ph = phrases[i]
        if cp >= ph.start_cp and cp <= ph.end_cp then return ph end
    end
    return nil
end

--------------------------------------------------------------------------------
-- Đọc kết quả bằng TTS
--------------------------------------------------------------------------------

--- Đọc toàn bộ kết quả bằng TTS plugin (self.ui.tts).
-- @table ui ReaderUI (cần ui.tts — F3: plugin gọi nhau qua self.ui[name])
-- @string text kết quả AI
-- @string|nil lang "vi"|"en"|"zh" — nil → ngôn ngữ setting của sách
-- @treturn boolean ok
-- @treturn string|nil "no_tts" | "no_text" | "tts_error" | mã lỗi từ TTS
function AIActions.readAloud(ui, text, lang)
    if type(text) ~= "string" or text == "" then
        return false, "no_text"
    end
    if type(ui) ~= "table" or type(ui.tts) ~= "table"
            or type(ui.tts.readText) ~= "function" then
        return false, "no_tts"
    end
    local ok, r, err = pcall(ui.tts.readText, ui.tts, text, { lang = lang })
    if not ok then
        log_warn("readText exception", tostring(r))
        return false, "tts_error"
    end
    if r == false then
        return false, err or "tts_error"
    end
    return true
end

--------------------------------------------------------------------------------
-- Hỏi tiếp multi-turn (dùng ở bản sau — đã có sẵn + verify gọi thật)
--------------------------------------------------------------------------------

--- Câu hỏi cho lượt HỎI TIẾP (Phase D).
-- Multi-turn ĐÚNG: kết quả cũ đã nằm trong `history` với role "model" → lượt
-- user mới CHỈ chứa câu hỏi. Ghép lại kết quả cũ vào lượt user = GỬI LẶP (bị cấm).
-- @treturn string
function AIActions.buildFollowUp(question)
    return tostring(question or "")
end

--- Cắt lịch sử hội thoại: GIỮ lượt user đầu (chứa đoạn văn) + max lượt
-- gần nhất. Đảm bảo lượt đầu còn lại là "user" (Gemini yêu cầu xen kẽ
-- user/model).
-- @table history mảng { {role=, text=}, ... }
-- @number max tổng số lượt giữ lại (mặc định 8)
-- @treturn table
function AIActions.trim_history(history, max)
    if type(history) ~= "table" then
        return {}
    end
    max = tonumber(max) or 8
    if max < 2 then
        max = 2
    end
    if #history <= max then
        return history
    end
    local out = { history[1] } -- lượt đầu (user)
    local tail_start = #history - (max - 2)
    if tail_start < 2 then
        tail_start = 2
    end
    for i = tail_start, #history do
        out[#out + 1] = history[i]
    end
    return out
end

--------------------------------------------------------------------------------
-- Thông báo
--------------------------------------------------------------------------------

--- Hiện InfoMessage.
-- @table ui (không dùng trực tiếp — UIManager là singleton; giữ để khớp
--   hợp đồng gọi từ UI)
-- @string|nil ok_text nội dung chính
-- @string|nil err_text dự phòng khi ok_text nil
-- @treturn boolean
function AIActions.notify(ui, ok_text, err_text)
    local text = ok_text or err_text
    if type(text) ~= "string" or text == "" then
        return false, "no_text"
    end
    local ok, err = pcall(function()
        UIManager:show(InfoMessage:new{ text = text, timeout = 4 })
    end)
    if not ok then
        log_warn("notify failed", tostring(err))
        return false, "notify_failed"
    end
    return true
end

--------------------------------------------------------------------------------
-- Sổ tay AI — file .md theo sách (Phase C)
--------------------------------------------------------------------------------

-- Cắt an toàn UTF-8 cho tên file (giữ độc lập module — F11: không require "ai")
local function utf8_cut(s, max)
    if #s <= max then
        return s
    end
    local i = max
    while i > 0 do
        local b = s:byte(i + 1)
        if not (b and b >= 0x80 and b < 0xC0) then
            break
        end
        i = i - 1
    end
    return i > 0 and s:sub(1, i) or ""
end

-- Đọc dòng đầu (header "# <tên sách>") — nil nếu file chưa tồn tại
local function read_header(path)
    local f = io.open(path, "r")
    if not f then
        return nil
    end
    local first = f:read("*l")
    f:close()
    return first
end

--- Ghi kết quả AI vào SỔ TAY `<data_dir>/ai-notes/<tên_sách>.md`.
--
-- Tên file ỔN ĐỊNH: cùng sách → cùng file; làm sạch bằng replaceAllInvalidChars;
-- quá dài → cắt UTF-8; rỗng → "khong-ten". 2 sách DỊCH RA CÙNG tên sau khi làm
-- sạch → dùng hậu tố `-2`, `-3` (không gộp nhầm, vẫn ổn định nhờ đối chiếu header).
--
-- Kiểm tra TỪNG BƯỚC (mkdir → open → write → close): lỗi ở bước nào trả lỗi đó
-- để UI BÁO THẤT BẠI — KHÔNG BAO GIỜ báo "đã lưu" khi ghi lỗi.
--
-- @table opts { data_dir, book_title, heading, content, now? }
-- @treturn boolean ok
-- @treturn string|nil "no_text" | "no_dir" | "no_lfs" | "no_util" | "mkdir_failed"
--   | "open_failed" | "write_failed" | "close_failed" | "too_many" + đường dẫn khi ok (thứ 2)
function AIActions.saveToNotebook(opts)
    opts = opts or {}
    if type(opts.content) ~= "string" or opts.content == "" then
        return false, "no_text"
    end
    local data_dir = opts.data_dir
    if type(data_dir) ~= "string" or data_dir == "" then
        return false, "no_dir"
    end

    -- require LAZY: host verify stub được, UI có đủ module (F11 vẫn giữ)
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    if not ok_lfs or type(lfs) ~= "table" then
        return false, "no_lfs"
    end
    local ok_util, util = pcall(require, "util")
    if not ok_util or type(util) ~= "table"
            or type(util.replaceAllInvalidChars) ~= "function" then
        return false, "no_util"
    end

    -- 1) Thư mục ai-notes
    local dir = data_dir .. "/ai-notes"
    if lfs.attributes(dir, "mode") ~= "directory" then
        local made = lfs.mkdir(dir)
        if not made and lfs.attributes(dir, "mode") ~= "directory" then
            return false, "mkdir_failed"
        end
    end

    -- 2) Tên file ỔN ĐỊNH
    local raw = tostring(opts.book_title or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local display = raw ~= "" and raw or "(không tên)"
    local base = util.replaceAllInvalidChars(raw):gsub("%s+$", "")
    base = utf8_cut(base, 60):gsub("%s+$", "")
    if base == "" then
        base = "khong-ten"
    end
    local want_header = "# " .. display

    -- 3) Tìm file của CHÍNH sách này (không gộp nhầm sách trùng tên sau làm sạch)
    local path = dir .. "/" .. base .. ".md"
    local h = read_header(path)
    if h == nil or h == want_header then
        -- file mới, hoặc đúng sách này
    else
        path = nil
        for k = 2, 50 do
            local p2 = dir .. "/" .. base .. "-" .. k .. ".md"
            local h2 = read_header(p2)
            if h2 == nil or h2 == want_header then
                path = p2
                break
            end
        end
        if not path then
            return false, "too_many"
        end
    end

    -- 4) Ghi: kiểm TỪNG bước (mở → ghi → đóng)
    local existed = read_header(path) ~= nil
    local f, ferr = io.open(path, "a")
    if not f then
        log_warn("notebook open", tostring(ferr))
        return false, "open_failed"
    end
    local chunk = ""
    if not existed then
        chunk = want_header .. "\n\n"
    end
    chunk = chunk .. "## " .. tostring(opts.now or os.date("%H:%M"))
        .. " · " .. tostring(opts.heading or "AI") .. "\n\n"
        .. opts.content .. "\n\n"

    local wres, werr = f:write(chunk)
    if not wres then
        log_warn("notebook write", tostring(werr))
        pcall(function() f:close() end)
        return false, "write_failed"
    end
    local cres, cerr = f:close()
    if not cres then
        log_warn("notebook close", tostring(cerr))
        return false, "close_failed"
    end
    return true, path
end

return AIActions
