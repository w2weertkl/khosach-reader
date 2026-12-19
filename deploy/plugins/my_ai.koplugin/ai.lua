--[[--
Client Google Gemini API (endpoint generateContent) cho plugin my_ai.

File này KHÔNG chứa chuỗi hiển thị: mọi lỗi trả về dưới dạng mã
("http_429", "network", ...) để main.lua tự dịch ra tiếng Việt.
Nhờ vậy toàn bộ logic gọi API/parse phản hồi test được độc lập (xem
deploy/verify/verify-my-ai.lua).

Tham chiếu tài liệu Google (11/2026):
- generateContent vẫn được hỗ trợ (legacy nhưng docs còn đầy đủ).
- Gemini 3.6+ BỎ temperature/top_p/top_k (gửi đi sẽ nhận deprecation
  warning, tương lai thành 400) → chỉ gửi maxOutputTokens + thinkingConfig.
- maxOutputTokens TÍM CẢ token suy luận → dính finishReason=MAX_TOKENS
  là trả lời bị cắt, phải cảnh báo cho người dùng.

@module my_ai.ai
--]]

local AI = {}

AI.DEFAULT_MODEL = "gemini-3.5-flash-lite" -- free "Free of charge", Google khuyên dùng cho project mới
AI.HOST = "generativelanguage.googleapis.com"
AI.BLOCK_TIMEOUT = 10 -- giây cho mỗi lần nhận dữ liệu (socketutil)
AI.TOTAL_TIMEOUT = 45 -- giây cho toàn bộ yêu cầu — LLM trả lời chậm
AI.DEFAULT_THINKING_LEVEL = "minimal" -- nhanh/ít token nhất cho e-ink (3.x Flash-Lite hỗ trợ)
AI.MAX_INPUT_CHARS = 12000 -- cắt TOÀN BỘ payload (history + lượt cuối) về hạn mức này
AI.MIN_LAST_TEXT = 1500 -- luôn chừa chừng này cho lượt user cuối (không bị history nuốt)

--- URL gọi API.
-- @treturn string
function AI.endpoint(model)
    if not model or model == "" then
        model = AI.DEFAULT_MODEL
    end
    return "https://" .. AI.HOST .. "/v1beta/models/" .. model .. ":generateContent"
end

--- Cắt chuỗi tại vị trí byte `max` NHƯNG không cắt giữa ký tự UTF-8.
-- Chuỗi đã cắt = tiền tố đầy đủ của chuỗi gốc (không mất/bẻ dấu, không lỗi tiếng Trung
-- khi không có dấu cách để cắt ở ranh giới từ).
-- @string s
-- @int max số byte tối đa
-- @treturn string
function AI.utf8_trunc(s, max)
    if type(s) ~= "string" or #s <= max then
        return s
    end
    local i = max
    -- Lùi chừng nào byte KẾ TIẾP (i+1) là byte nối (10xxxxxx) → nghĩa là sub(1, i)
    -- đang cắt giữa 1 ký tự đa byte.
    while i > 0 do
        local b = s:byte(i + 1)
        if not (b >= 0x80 and b < 0xC0) then
            break
        end
        i = i - 1
    end
    if i < 1 then
        return ""
    end
    return s:sub(1, i)
end

--- Cắt đoạn văn quá dài ở ranh giới từ (không cắt giữa từ).
-- KHÔNG cắt giữa ký tự UTF-8 (xem AI.utf8_trunc).
-- @string text
-- @int max_chars
-- @treturn string đã cắt (kèm marker báo đã cắt)
function AI.prepare_text(text, max_chars)
    if type(text) ~= "string" then
        return ""
    end
    max_chars = max_chars or AI.MAX_INPUT_CHARS
    if #text <= max_chars then
        return text
    end
    -- Cắt an toàn UTF-8 trước, rồi mới lùi về ranh giới từ gần nhất.
    local cut = AI.utf8_trunc(text, max_chars)
    -- vị trí dấu cách cuối cùng trong phần cắt
    local last_space = cut:match("^.*()%s")
    if last_space and last_space > math.floor(max_chars * 0.8) then
        cut = cut:sub(1, last_space - 1)
    end
    return cut .. "\n[Đoạn văn bị cắt: quá dài, chỉ gửi phần đầu]"
end

--- Cắt danh sách lượt hội thoại để tổng byte ≤ budget.
-- GIỮ lượt ĐẦU (chứa đoạn văn/lệnh gốc) + các lượt CUỐI (gần nhất), rồi đảm
-- bảo XEN KẼ role (Gemini bắt buộc user/model xen kẽ — lượt kế cùng role bị bỏ).
-- Dùng cho Phase D (Hỏi tiếp): không thể khẳng định N lượt luôn nằm trong hạn mức.
-- @table entries { {role="user"|"model", text=...}, ... }
-- @int budget tổng byte tối đa
-- @treturn table kept các lượt sau khi cắt (đã chuẩn hoá thứ tự)
-- @treturn boolean trimmed true nếu CÓ cắt
function AI.fit_history(entries, budget)
    if type(entries) ~= "table" or #entries == 0 then
        return {}, false
    end
    budget = tonumber(budget) or 0
    local total = 0
    for i = 1, #entries do
        total = total + #(entries[i].text or "")
    end
    if total <= budget then
        return entries, false
    end

    local first = entries[1]
    local acc = #(first.text or "")
    local tail = {}
    for i = #entries, 2, -1 do
        local e = entries[i]
        local len = #(e.text or "")
        if acc + len > budget then
            break
        end
        table.insert(tail, 1, e)   -- chèn đầu → giữ nguyên thứ tự thời gian
        acc = acc + len
    end
    local kept = { first }
    for i = 1, #tail do
        kept[#kept + 1] = tail[i]
    end
    -- Xen kẽ: nếu lượt giữ cùng role với lượt đứng trước → bỏ lượt sau đó
    local i = 2
    while i <= #kept do
        if kept[i].role == kept[i - 1].role then
            table.remove(kept, i)
        else
            i = i + 1
        end
    end
    return kept, true
end

--- Xây payload theo chuẩn Gemini: contents -> parts -> text.
--
-- PHASE D (Hỏi tiếp): `opts.history` = các lượt ĐÃ TRAO (role "user"/"model") →
-- contents = history + lượt user mới. Kết quả cũ đã nằm trong lượt "model" nên
-- lượt mới CHỈ chứa câu hỏi — KHÔNG gửi lặp kết quả cũ.
--
-- GIỚI HẠN TỔNG PAYLOAD (0c + D): history + lượt user cuối chia sẻ chung
-- `opts.max_input_chars` (mặc định AI.MAX_INPUT_CHARS), luôn chừa
-- AI.MIN_LAST_TEXT cho lượt cuối. Lượt cuối bị cắt → truncated=true (UI báo);
-- history bị cắt → logger.warn (mất ngữ cảnh cũ, câu trả lời vẫn được).
--
-- @string text nội dung người dùng (đoạn bôi đen + lệnh của prompt / câu hỏi mới)
-- @string system_instruction systemInstruction (có thể nil/rỗng)
-- @table opts { max_output_tokens, thinking_level, max_input_chars, history }
-- @treturn table payload
-- @treturn boolean truncated true nếu lượt user cuối bị cắt
function AI.build_body(text, system_instruction, opts)
    opts = opts or {}
    local model = opts.model or AI.DEFAULT_MODEL
    local generation = {
        maxOutputTokens = opts.max_output_tokens or 1024,
        -- KHÔNG gửi temperature/top_p/top_k: Gemini 3.6+ bỏ qua và cảnh báo,
        -- bản thân model cũng không cần (đã set thinking thấp).
    }
    -- Thinking config KHÁC NHAU theo series (gửi nhầm là bị 400):
    --   series 2.x → thinkingBudget (0 = tắt suy luận, docs: "disable thinking")
    --   series 3.x → thinkingLevel (minimal/low/medium/high)
    if model:find("^gemini%-2") then
        generation.thinkingConfig = { thinkingBudget = opts.thinking_budget or 0 }
    else
        generation.thinkingConfig = { thinkingLevel = opts.thinking_level or AI.DEFAULT_THINKING_LEVEL }
    end

    local budget = opts.max_input_chars or AI.MAX_INPUT_CHARS
    if budget < 0 then
        budget = 0
    end

    -- 1) Chuẩn hoá history (chỉ role hợp lệ, text không rỗng)
    local hist = {}
    if type(opts.history) == "table" then
        for i = 1, #opts.history do
            local h = opts.history[i]
            if type(h) == "table" and type(h.text) == "string" and h.text ~= ""
                    and (h.role == "user" or h.role == "model") then
                hist[#hist + 1] = { role = h.role, text = h.text }
            end
        end
    end

    -- 1b) ENFORCE xen kẽ: Gemini từ chối (400) nếu 2 lượt cùng role liên tiếp.
    -- Giữ lượt TRƯỚC (lượt user đầu chứa đoạn văn), bỏ lượt SAU.
    local hi = 2
    while hi <= #hist do
        if hist[hi].role == hist[hi - 1].role then
            table.remove(hist, hi)
        else
            hi = hi + 1
        end
    end

    -- 2) Chia budget: history nhận phần của nó, lượt cuối luôn được chừa chỗ
    local hist_total = 0
    for i = 1, #hist do
        hist_total = hist_total + #hist[i].text
    end
    local hist_budget = budget - AI.MIN_LAST_TEXT
    if hist_budget < 0 then
        hist_budget = 0
    end
    if hist_total > hist_budget then
        local logger = require("logger")
        hist = AI.fit_history(hist, hist_budget)
        hist_total = 0
        for i = 1, #hist do
            hist_total = hist_total + #hist[i].text
        end
        logger.warn("my_ai: history trimmed to fit budget",
            "kept=" .. #hist, "bytes=" .. hist_total)
    end
    -- fit_history LUÔN giữ lượt đầu (chứa đoạn văn) → nếu lượt đầu đơn lẻ vẫn vượt
    -- phần budget của history thì CẮT lượt đầu đó — TUYỆT ĐỐI KHÔNG được lấy phần
    -- chừa của lượt user cuối (nếu không: câu hỏi mới bị cắt mất — test D bắt).
    if hist_total > hist_budget and #hist > 0 then
        local logger = require("logger")
        hist[1].text = AI.prepare_text(hist[1].text, hist_budget)
        hist_total = #hist[1].text
        logger.warn("my_ai: first history turn trimmed to fit budget",
            "hist_budget=" .. hist_budget, "bytes=" .. hist_total)
    end

    local last_budget = budget - hist_total
    if last_budget < 0 then
        last_budget = 0
    end

    -- 3) Cắt an toàn UTF-8 lượt user cuối (0c) → truncated để báo người dùng
    local truncated = false
    if type(text) == "string" and #text > last_budget then
        text = AI.prepare_text(text, last_budget)
        truncated = true
    end

    -- 4) contents = history + lượt user mới (XEN KẼ, không lặp kết quả cũ)
    local contents = {}
    for i = 1, #hist do
        contents[#contents + 1] = {
            role = hist[i].role,
            parts = {
                { text = hist[i].text },
            },
        }
    end
    contents[#contents + 1] = {
        role = "user",
        parts = {
            { text = text },
        },
    }

    local body = {
        contents = contents,
        generationConfig = generation,
    }
    if system_instruction and system_instruction ~= "" then
        body.systemInstruction = {
            parts = {
                { text = system_instruction },
            },
        }
    end
    return body, truncated
end

--- Đọc thông báo lỗi Google từ body trả về ({"error": {"message": ...}}).
local function api_error_message(JSON, content)
    local ok, decoded = pcall(JSON.decode, content)
    if ok and type(decoded) == "table"
            and type(decoded.error) == "table" and decoded.error.message then
        return tostring(decoded.error.message)
    end
    return content:sub(1, 300)
end

--- POST 1 request lên Gemini (chỉ HTTP, chưa xử lý logic).
-- @table opts { api_key, model, text, system_instruction, max_output_tokens, thinking_level }
-- @treturn number|nil mã HTTP (nil nếu không có phản hồi)
-- @treturn string|nil body
-- @treturn string|nil lỗi mạng (khi mã HTTP nil)
function AI._post(opts)
    local socket = require("socket")
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local JSON = require("json")
    local socketutil = require("socketutil")
    local logger = require("logger")

    local payload, truncated = AI.build_body(opts.text, opts.system_instruction, opts)
    local body = JSON.encode(payload)
    local sink = {}
    local request = {
        url = AI.endpoint(opts.model),
        method = "POST",
        headers = {
            ["Content-Type"] = "application/json",
            ["Content-Length"] = tostring(#body),
            -- key gửi qua header: không rơi vào URL/log của máy chủ
            ["x-goog-api-key"] = opts.api_key,
        },
        source = ltn12.source.string(body),
        sink = ltn12.sink.table(sink),
    }

    logger.dbg("my_ai: POST", request.url)
    socketutil:set_timeout(AI.BLOCK_TIMEOUT, AI.TOTAL_TIMEOUT)
    -- bỏ giá trị trả về đầu tiên (true), như wallabag/translator làm
    local code, resp_headers, status = socket.skip(1, http.request(request))
    socketutil:reset_timeout()

    -- resp_headers == nil nghĩa là không hề nhận được phản hồi HTTP
    if resp_headers == nil then
        return nil, nil, tostring(status or code)
    end
    -- trả kèm cờ "payload đã bị cắt" để UI cảnh báo (0c)
    return code, table.concat(sink), nil, truncated
end

--- Gọi Gemini để lấy câu trả lời.
-- @table opts xem AI._post
-- @treturn boolean ok
-- @treturn string nếu ok = nội dung trả lời; nếu lỗi = mã lỗi
-- @treturn string|nil nếu ok = cảnh báo ("max_tokens"); nếu lỗi = chi tiết
function AI.generate(opts)
    local JSON = require("json")
    local logger = require("logger")

    if not opts or not opts.api_key or opts.api_key == "" then
        return false, "no_api_key"
    end

    local code, content, net_err, truncated = AI._post(opts)
    if code == nil then
        logger.err("my_ai: network error", tostring(net_err))
        return false, "network", net_err
    end

    if code ~= 200 then
        local msg = api_error_message(JSON, content)
        logger.warn("my_ai: HTTP", tostring(code), msg)
        if code == 400 then
            return false, "http_400", msg
        elseif code == 401 or code == 403 then
            return false, "http_401", msg
        elseif code == 404 then
            return false, "http_404", msg
        elseif code == 429 then
            return false, "http_429", msg
        elseif type(code) == "number" and code >= 500 then
            return false, "http_5xx", tostring(code)
        else
            return false, "http_other", tostring(code)
        end
    end

    local decode_ok, decoded = pcall(JSON.decode, content)
    if not decode_ok or type(decoded) ~= "table" then
        logger.err("my_ai: undecodable response", content:sub(1, 300))
        return false, "bad_json", content:sub(1, 300)
    end

    if decoded.promptFeedback and decoded.promptFeedback.blockReason then
        return false, "blocked", tostring(decoded.promptFeedback.blockReason)
    end

    local candidate = decoded.candidates and decoded.candidates[1]
    local parts = candidate and candidate.content and candidate.content.parts

    local texts = {}
    if type(parts) == "table" then
        for _, part in ipairs(parts) do
            -- bỏ phần "suy luận" nếu API trả về (không phải câu trả lời)
            if type(part.text) == "string" and part.thought ~= true then
                table.insert(texts, part.text)
            end
        end
    end
    local answer = table.concat(texts)

    local finish = candidate and candidate.finishReason
    if finish == "MAX_TOKENS" then
        -- maxOutputTokens bao gồm cả token suy luận → trả lời bị cắt
        if answer == "" then
            logger.warn("my_ai: empty output, finishReason=MAX_TOKENS")
            return false, "max_tokens", nil
        end
        logger.warn("my_ai: truncated output, finishReason=MAX_TOKENS")
        return true, answer, "max_tokens"
    end

    if answer == "" then
        logger.err("my_ai: no candidates", content:sub(1, 300))
        return false, "empty", content:sub(1, 300)
    end

    -- 0c: lượt user bị cắt trước khi gửi → trả cảnh báo để UI báo (KHÔNG nuốt im lặng).
    -- Ưu tiên "max_tokens" nếu cả hai cùng xảy ra (đó là lỗi nặng hơn ở output).
    if truncated then
        logger.warn("my_ai: input payload truncated before send")
        return true, answer, "input_truncated"
    end
    return true, answer, nil
end

--- Kiểm tra API key bằng 1 request thử (prompt 1 dòng, output ngắn).
-- @treturn boolean key dùng được không
-- @treturn string|nil mã lỗi: "invalid_key" | "network" | "http_other"
-- @treturn string|nil chi tiết (thông báo của Google / lỗi mạng)
function AI.test_key(api_key, model)
    local JSON = require("json")
    if not api_key or api_key == "" then
        return false, "no_api_key"
    end
    local code, content, net_err = AI._post({
        api_key = api_key,
        model = model,
        text = "Reply with the single word OK.",
        system_instruction = nil,
        max_output_tokens = 512,
        thinking_level = AI.DEFAULT_THINKING_LEVEL,
    })
    if code == nil then
        return false, "network", net_err
    end
    if code == 200 then
        return true
    end
    local msg = api_error_message(JSON, content)
    if code == 401 or code == 403 then
        return false, "invalid_key", msg
    end
    if code == 400 and msg:find("API key", 1, true) then
        return false, "invalid_key", msg
    end
    -- 400 vì lý do khác (sai model, sai tham số...) → key vẫn có thể đúng
    return false, "http_other", msg
end

return AI
