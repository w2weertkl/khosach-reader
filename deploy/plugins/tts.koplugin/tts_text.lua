--[[--
tts_text.lua — lấy + chia nhỏ văn bản đọc TTS (thuần Lua, không JNI).

Nguồn text:
  1. Đoạn đã chọn  → highlight.selected_text (giống my_ai)
  2. Trang hiện tại → EPUB/cre: getTextFromXPointers(xp(page), xp(page+1))
                      PDF/DJVU : getPageText(page)
  3. Chia câu       → chunk ≤ max_chars, tôn trọng câu (KHÔNG dùng "|" — Lua
                      patterns không có — tách nhánh .,!?… thủ công)

@module tts_text
]]

local util = require("util")

local M = {}

--- Chia text thành các chunk ≤ max_chars, cắt ở ranh giới câu.
-- Trả mảng string (text rỗng → {}). KHÔNG mất/giảm ký tự nào.
-- Default 440 ký tự (~16-30s audio/câu) — khớp CHUNK_CHARS production
-- (gap-fix 2026-11-19: 220 → 440, giảm ½ số boundary cả system lẫn Piper).
function M.chunk(text, max_chars)
    max_chars = max_chars or 440
    if type(text) ~= "string" or text == "" then return {} end
    text = text:gsub("%s+", " ")
    if text:sub(1, 1) == " " then text = text:sub(2) end
    if text:sub(-1) == " " then text = text:sub(1, -2) end
    if text == "" then return {} end
    if #text <= max_chars then return { text } end

    -- Ranh giới câu ASCII: . ! ? theo sau là space/đầu-kết-chuỗi/"或)
    local function is_ascii_boundary(s, i)
        local c = s:sub(i, i)
        if c == "." or c == "!" or c == "?" then
            local nx = s:sub(i + 1, i + 1)
            return nx == " " or nx == "" or nx == '"' or nx == ")"
        end
        return false
    end
    -- Ranh giới đa byte UTF-8 (3 bytes): … 。！？； — khớp tại byte ĐẦU.
    -- (Cũ có `c == "…"` nhưng sub(i,i) trả 1 byte → không bao giờ khớp.)
    local function mb_at(s, i)
        local c3 = s:sub(i, i + 2)
        if c3 == "…" or c3 == "。" or c3 == "！"
            or c3 == "？" or c3 == "；" then
            return c3
        end
        return nil
    end

    -- 1) tách thành các mẩu câu (mẩu kéo theo spaces đứng sau nó — không mất gì)
    local pieces = {}
    local len = #text
    local i = 1
    local cur = ""
    while i <= len do
        local mb = mb_at(text, i)
        if mb then
            cur = cur .. mb      -- ăn đủ 3 bytes (KHÔNG cắt giữa ký tự UTF-8)
            local j = i + 3
            while j <= len and text:sub(j, j) == " " do
                cur = cur .. " "
                j = j + 1
            end
            pieces[#pieces + 1] = cur
            cur = ""
            i = j
        else
            cur = cur .. text:sub(i, i)
            if is_ascii_boundary(text, i) then
                local j = i + 1
                while j <= len and text:sub(j, j) == " " do
                    cur = cur .. " "
                    j = j + 1
                end
                pieces[#pieces + 1] = cur
                cur = ""
                i = j        -- nhảy qua spaces đã absorb
            else
                i = i + 1
            end
        end
    end
    if cur ~= "" then pieces[#pieces + 1] = cur end

    -- 2) gộp mẩu vào chunk ≤ max; mẩu dài hơn max → cắt AN TOÀN (Tab8C
    -- 2026-11-15 — "đọc từng âm tiết"): ƯU TIÊN space gần nhất ≤ max (không
    -- cắt giữa từ → Piper không nhận 2 half-word); không có space → lùi về
    -- ranh giới UTF-8 (không cắt giữa ký tự → không gửi byte hỏng cho espeak).
    -- Evidence sách thật: cắt byte cứng cũ → 362 midword + 238 midchar / 304 trang.
    local function safe_cut(s, maxb)
        for j = maxb, 2, -1 do
            if s:byte(j) == 32 then return j end
        end
        -- không có space ≤ max: lùi về byte bắt đầu ký tự UTF-8 đầy đủ
        local j = math.min(maxb, #s)
        while j > 0 do
            local nx = s:byte(j + 1)
            if nx and nx >= 0x80 and nx <= 0xBF then j = j - 1 else break end
        end
        if j < 1 then return math.min(maxb, #s) end
        return j
    end

    local chunks, buf = {}, ""
    for _, p in ipairs(pieces) do
        while #p > max_chars do
            if buf ~= "" then chunks[#chunks + 1] = buf; buf = "" end
            local cut = safe_cut(p, max_chars)
            chunks[#chunks + 1] = p:sub(1, cut)
            p = p:sub(cut + 1)
        end
        if #buf + #p > max_chars and buf ~= "" then
            chunks[#chunks + 1] = buf
            buf = ""
        end
        buf = buf .. p
    end
    if buf ~= "" then chunks[#chunks + 1] = buf end
    return chunks
end

--- Nối table text của MuPDF/DJVU → string.
-- Cấu trúc (base/ffi/mupdf.lua getPageText + djvu.c, cùng kiểu):
--   lines = { { {word=.., x0..}, {word=..}, ..., x0=.., y0=.. }, ..., size=N }
-- ipairs(lines) = các dòng; ipairs(line) = các word (fields đặt tên KHÔNG nằm
-- trong array part nên ipairs bỏ qua an toàn).
function M.lines_to_text(lines)
    if type(lines) ~= "table" then return nil end
    local out = {}
    for _, line in ipairs(lines) do
        if type(line) == "table" then
            local words = {}
            for _, w in ipairs(line) do
                if type(w) == "table" and type(w.word) == "string" then
                    words[#words + 1] = w.word
                end
            end
            if #words > 0 then out[#out + 1] = table.concat(words, " ") end
        end
    end
    return table.concat(out, "\n")
end

--- Text trang hiện tại của document.
-- Trả string hoặc nil (+ lý do).
-- Thứ tự: cre (EPUB/MOBI) qua xpointers → getPageText (PDF MuPDF trả TABLE,
-- DJVU trả table/…) → getPageTextBoxes (fallback PDF/DJVU).
function M.page_text(document, pageno)
    if not document then return nil, "no_document" end

    local ok, raw = pcall(function()
        if document.getPageXPointer then
            -- cre (EPUB/MOBI): xp trang → xp trang kế → string
            local xp0 = document:getPageXPointer(pageno)
            local xp1 = document:getPageXPointer(pageno + 1)
            if xp0 and xp1 then
                return document:getTextFromXPointers(xp0, xp1)
            end
        end
        return document:getPageText(pageno)
    end)
    if not ok then
        -- thử fallback getPageTextBoxes (PDF/DJVU override)
        local ok2, raw2 = pcall(function()
            if document.getPageTextBoxes then
                return document:getPageTextBoxes(pageno)
            end
            return nil
        end)
        if ok2 then raw = raw2 else raw = nil end
    end

    if type(raw) == "string" then
        if raw ~= "" then return raw end
        return nil, "empty"
    end
    if type(raw) == "table" then
        -- MuPDF/DJVU: table lines → nối thành text (rỗng = trang không có chữ)
        local text = M.lines_to_text(raw)
        if text and text ~= "" then return text end
        return nil, "empty"
    end
    return nil, "empty"
end

--- Text của đoạn người dùng đã chọn (nếu có).
function M.selected_text(ui)
    if not ui or not ui.highlight then return nil end
    local sel = ui.highlight.selected_text
    if sel and type(sel.text) == "string" and sel.text ~= "" then
        return util.cleanupSelectedText(sel.text)
    end
    return nil
end

return M
