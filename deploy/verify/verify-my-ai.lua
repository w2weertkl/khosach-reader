--[[--
V1b — test logic thuần của plugin my_ai KHÔNG cần thiết bị.

Chạy bằng Lua 5.1 (container alpine), trước khi chạy đã stub các module KOReader
(socket.http, socketutil, logger, gettext, ltn12) nên chỉ phần logic API +
cấu hình + prompt + prompt cá nhân là được exercise thật.

    lua5.1 verify/verify-my-ai.lua     # cwd = thư mục deploy/

Exit code: 0 = tất cả pass, 1 = có fail, 2 = thiếu JSON lib cho test.
--]]

--------------------------------------------------------------------------------
-- 0. Môi trường test
--------------------------------------------------------------------------------

-- KOReader có sẵn module "json" (thirdparty); container không có → dùng bản
-- JSON lib để test (tải 1 lần vào /tmp/opencode hoặc mount qua /t).
local json_candidates = { "/t/json.lua", "/tmp/opencode/json.lua" }
local json_found
for _, path in ipairs(json_candidates) do
    local f = io.open(path, "r")
    if f then
        f:close()
        package.path = (path:gsub("json%.lua$", "?.lua")) .. ";" .. package.path
        json_found = true
        break
    end
end
if not json_found or not pcall(require, "json") then
    print("SKIP: chưa có JSON lib cho test (cần /tmp/opencode/json.lua)")
    os.exit(2)
end

-- Stub "gettext": trả nguyên chuỗi nguồn (không cần bản dịch khi test).
package.loaded["gettext"] = setmetatable({}, {
    __call = function(_, s)
        return s
    end,
})

-- Stub "logger": nuốt mọi log.
package.loaded["logger"] = {
    dbg = function() end,
    info = function() end,
    warn = function() end,
    err = function() end,
}

-- Stub "socket": chỉ cần socket.skip (giống luasocket: bỏ n giá trị đầu).
package.loaded["socket"] = {
    skip = function(n, ...)
        return select(n + 1, ...)
    end,
}

-- Stub "ltn12": sink.table / source.string như bản thật.
package.loaded["ltn12"] = {
    sink = {
        table = function(t)
            return function(chunk)
                if chunk then
                    t[#t + 1] = chunk
                end
                return true
            end
        end,
    },
    source = {
        string = function(s)
            local done = false
            return function()
                if done then
                    return nil
                end
                done = true
                return s
            end
        end,
    },
}

-- Stub "socketutil": ghi lại timeout để assert.
local socketutil_calls = {}
package.loaded["socketutil"] = {
    set_timeout = function(_, block, total)
        table.insert(socketutil_calls, { block = block, total = total })
        return block, total
    end,
    reset_timeout = function() end,
}

-- Stub "socket.http": trả response theo kịch bản, ghi lại request đã gửi.
local fake_http = {
    call_count = 0,
    last_request = nil,
    last_body = nil,
    response = nil, -- { code, body } hoặc { network_err = "..." }
}
local function drain_source(source)
    local parts = {}
    while true do
        local chunk = source()
        if not chunk then
            break
        end
        parts[#parts + 1] = chunk
    end
    return table.concat(parts)
end
package.loaded["socket.http"] = {
    request = function(req)
        fake_http.call_count = fake_http.call_count + 1
        fake_http.last_request = req
        fake_http.last_body = req.source and drain_source(req.source) or nil
        local resp = fake_http.response or {}
        if resp.network_err then
            -- luasocket trả về (nil, err) khi không kết nối được
            return nil, resp.network_err
        end
        if req.sink then
            req.sink(resp.body or "")
        end
        return 1, resp.code or 200, {}, "HTTP/1.1 " .. tostring(resp.code or 200)
    end,
}

--------------------------------------------------------------------------------
-- 1. Tiny test framework
--------------------------------------------------------------------------------

local passed, failed = 0, 0
local function check(name, cond, extra)
    if cond then
        passed = passed + 1
        print("PASS  " .. name)
    else
        failed = failed + 1
        print("FAIL  " .. name .. (extra ~= nil and ("  → got=" .. tostring(extra)) or ""))
    end
end
local function check_eq(name, got, want)
    check(name, got == want, "want=" .. tostring(want) .. " got=" .. tostring(got))
end

local PLUGIN_DIR = "plugins/my_ai.koplugin"
local JSON = require("json")

local AI = dofile(PLUGIN_DIR .. "/ai.lua")
local AIConfig = dofile(PLUGIN_DIR .. "/ai_config.lua")
local AIPrompts = dofile(PLUGIN_DIR .. "/ai_prompts.lua")
local AIUserPrompts = dofile(PLUGIN_DIR .. "/ai_user_prompts.lua")

--------------------------------------------------------------------------------
-- 2. build_body / endpoint / prepare_text
--------------------------------------------------------------------------------

local body = AI.build_body("NOI DUNG DOAN VAN", "SYS", { max_output_tokens = 512 })
check_eq("build_body: contents[1].parts[1].text", body.contents[1].parts[1].text, "NOI DUNG DOAN VAN")
check_eq("build_body: role", body.contents[1].role, "user")
check_eq("build_body: systemInstruction", body.systemInstruction.parts[1].text, "SYS")
check_eq("build_body: maxOutputTokens", body.generationConfig.maxOutputTokens, 512)
check_eq("build_body: thinkingLevel mặc định", body.generationConfig.thinkingConfig.thinkingLevel, "minimal")
check("build_body: KHÔNG gửi temperature (bị cấm trên Gemini 3.6+)", body.generationConfig.temperature == nil,
    tostring(body.generationConfig.temperature))
check("build_body: KHÔNG gửi top_p", body.generationConfig.topP == nil)

local body_level = AI.build_body("x", nil, { thinking_level = "low" })
check_eq("build_body: thinkingLevel theo opts", body_level.generationConfig.thinkingConfig.thinkingLevel, "low")
check("build_body: bỏ systemInstruction khi nil", body_level.systemInstruction == nil)
check_eq("build_body: maxOutputTokens mặc định", body_level.generationConfig.maxOutputTokens, 1024)

check_eq("DEFAULT_MODEL là model free còn sống", AI.DEFAULT_MODEL, "gemini-3.5-flash-lite")
check("endpoint: đúng host", AI.endpoint("gemini-3.6-flash"):find("generativelanguage.googleapis.com", 1, true) ~= nil)
check("endpoint: đúng suffix", AI.endpoint("gemini-3.6-flash"):sub(-16) == ":generateContent")
check("endpoint: model mặc định khi nil", AI.endpoint(nil):find(AI.DEFAULT_MODEL, 1, true) ~= nil)

-- Thinking config phải KHÁC NHAU theo series (gửi nhầm = 400)
local body_25 = AI.build_body("x", nil, { model = "gemini-2.5-flash" })
check_eq("build_body: series 2.x → thinkingBudget=0", body_25.generationConfig.thinkingConfig.thinkingBudget, 0)
check("build_body: series 2.x KHÔNG gửi thinkingLevel",
    body_25.generationConfig.thinkingConfig.thinkingLevel == nil)
local body_25l = AI.build_body("x", nil, { model = "gemini-2.5-flash-lite" })
check_eq("build_body: 2.5-flash-lite → thinkingBudget=0", body_25l.generationConfig.thinkingConfig.thinkingBudget, 0)
local body_38 = AI.build_body("x", nil, { model = "gemini-3.8-flash", thinking_level = "low" })
check_eq("build_body: series 3.x → thinkingLevel", body_38.generationConfig.thinkingConfig.thinkingLevel, "low")
check("build_body: series 3.x KHÔNG gửi thinkingBudget",
    body_38.generationConfig.thinkingConfig.thinkingBudget == nil)

check_eq("prepare_text: đoạn ngắn giữ nguyên", AI.prepare_text("ngắn", 100), "ngắn")
local long_text = ("từ rất rất dài "):rep(2000) -- ~30.000 ký tự
local prepared = AI.prepare_text(long_text, 12000)
check("prepare_text: đoạn dài bị cắt", #prepared < #long_text, #prepared)
check("prepare_text: có ký hiệu đã cắt", prepared:find("Đoạn văn bị cắt", 1, true) ~= nil)
local base = prepared:match("^(.-)\n%[Đoạn văn bị cắt")
check("prepare_text: cắt ở ranh giới từ (là tiền tố gốc, ≤ max)",
    base ~= nil and long_text:sub(1, #base) == base and #base <= 12000,
    base and #base)
check_eq("prepare_text: chuỗi rỗng", AI.prepare_text(nil), "")

--------------------------------------------------------------------------------
-- 2b. 0c — cắt UTF-8 an toàn + giới hạn payload trả cờ truncated
--------------------------------------------------------------------------------

-- KHÔNG cắt giữa ký tự (tiếng Việt có dấu / tiếng Trung không có dấu cách)
check_eq("utf8_trunc: 'Tiếng Việt' cắt 4 byte → 'Ti' (không bẻ ế)",
    AI.utf8_trunc("Tiếng Việt", 4), "Ti")
check_eq("utf8_trunc: Trung 4 byte → '他' (không bẻ 把)",
    AI.utf8_trunc("他把房间打扫得干干净净", 4), "他")
check_eq("utf8_trunc: dưới giới hạn → giữ nguyên", AI.utf8_trunc("abc", 10), "abc")
check_eq("utf8_trunc: bằng giới hạn → giữ nguyên", AI.utf8_trunc("abcd", 4), "abcd")
check_eq("utf8_trunc: nil an toàn", AI.utf8_trunc(nil, 4), nil)

-- prepare_text với tiếng Trung DÀI, không có space → vẫn cắt được (không treo, có marker)
local zh_long = ("这是测试句子，用来检查编码。"):rep(800)  -- ~19KB bytes
local pz = AI.prepare_text(zh_long, 1000)
check("prepare_text: tiếng Trung dài vẫn cắt được", #pz < #zh_long, #pz)
local zbase = pz:match("^(.-)\n%[Đoạn văn bị cắt")
check("prepare_text: tiếng Trung cắt có marker + là tiền tố gốc",
    zbase ~= nil and zh_long:sub(1, #zbase) == zbase and #zbase <= 1000)

-- build_body: dưới budget → truncated=false
local b_ok, t_ok = AI.build_body(("ngắn "):rep(10), nil, { max_input_chars = 12000 })
check_eq("build_body: payload nhỏ → truncated=false", t_ok, false)
check_eq("build_body: payload nhỏ → giữ nguyên text",
    b_ok.contents[1].parts[1].text, ("ngắn "):rep(10))

-- build_body: vượt budget → truncated=true + text ĐÃ bị cắt (≤ budget)
local huge = ("từ rất rất dài "):rep(3000)  -- ~45KB
local b_big, t_big = AI.build_body(huge, nil, { max_input_chars = 12000 })
check_eq("build_body: vượt budget → truncated=true", t_big, true)
check("build_body: text đã cắt ≤ budget + có marker",
    #b_big.contents[1].parts[1].text <= 12000 + 80
    and b_big.contents[1].parts[1].text:find("Đoạn văn bị cắt", 1, true) ~= nil)

-- opts.max_input_chars cho phép hạ budget (phase D sẽ chia sẻ budget với history)
local b_low, t_low = AI.build_body(huge, nil, { max_input_chars = 500 })
check_eq("build_body: max_input_chars 500 → truncated", t_low, true)
check("build_body: tôn trọng budget 500", #b_low.contents[1].parts[1].text <= 580,
    #b_low.contents[1].parts[1].text)

--------------------------------------------------------------------------------
-- 2c. PHASE D — history (Hỏi tiếp): xen kẽ · KHÔNG lặp kết quả · fit_history
--------------------------------------------------------------------------------

-- (1) build_body + history → contents = history + user cuối, XEN KẼ
local HIST = {
    { role = "user",  text = "LỆNH GỐC + Đoạn văn" },
    { role = "model", text = "KẾT QUẢ CŨ ĐÂY" },
}
local hb, htrunc = AI.build_body("câu hỏi mới của tôi", "SYS", {
    history = HIST, max_input_chars = 12000,
})
check_eq("D: contents = 3 lượt (history 2 + user mới)", #hb.contents, 3)
check_eq("D: lượt 1 là user (giữ nguyên)", hb.contents[1].role, "user")
check_eq("D: lượt 2 là model (kết quả cũ nằm ở đây)", hb.contents[2].role, "model")
check_eq("D: lượt 3 là user mới", hb.contents[3].role, "user")
check_eq("D: lượt model GIỮ nguyên text", hb.contents[2].parts[1].text, "KẾT QUẢ CŨ ĐÂY")
check_eq("D: lượt user cuối = CHỈ câu hỏi mới", hb.contents[3].parts[1].text, "câu hỏi mới của tôi")
check("D: CHẶN gửi lặp kết quả cũ trong lượt user",
    hb.contents[3].parts[1].text:find("KẾT QUẢ CŨ ĐÂY", 1, true) == nil)
check_eq("D: không history → y như cũ (1 lượt)", #AI.build_body("text", nil, {}).contents, 1)

-- (2) history không hợp lệ bị lọc (role lạ / text rỗng)
local hb2 = AI.build_body("hỏi", nil, { history = {
    { role = "hacker", text = "x" },      -- role lạ → bỏ
    { role = "user",   text = "" },       -- rỗng → bỏ
    { role = "model",  text = "OK" },     -- hợp lệ
} })
check_eq("D: lọc role lạ + text rỗng", #hb2.contents, 2)
check_eq("D: giữ đúng lượt model hợp lệ", hb2.contents[1].role, "model")

-- (3) ENFORCE xen kẽ: 2 lượt cùng role liên tiếp → bỏ lượt SAU (giữ lượt đầu)
local hb4 = AI.build_body("hỏi cuối", nil, { history = {
    { role = "user", text = "luot mot" },
    { role = "user", text = "luot hai" },   -- lặp user → phải bị bỏ
    { role = "model", text = "model tra loi" },
} })
check_eq("D: enforce xen kẽ → 3 lượt (bỏ user lặp)", #hb4.contents, 3)
check_eq("D: giữ user ĐẦU, bỏ user thứ 2", hb4.contents[1].parts[1].text, "luot mot")
check_eq("D: xen kẽ kết quả", hb4.contents[2].role, "model")

-- (4) fit_history: cắt theo byte, giữ đầu + cuối, xen kẽ
local big_hist = {}
for i = 1, 10 do
    big_hist[i] = { role = (i % 2 == 1) and "user" or "model",
                    text = ("luot" .. i .. " "):rep(30) }
end
local kept, trimmed = AI.fit_history(big_hist, 600)
check("D: fit_history cắt khi vượt budget", trimmed == true)
check("D: fit_history giữ lượt ĐẦU", kept[1] == big_hist[1])
local ktotal = 0
for i = 1, #kept do ktotal = ktotal + #kept[i].text end
check("D: tổng sau cắt ≤ budget", ktotal <= 600, ktotal)
local xen_ok = true
for i = 2, #kept do
    if kept[i].role == kept[i - 1].role then xen_ok = false end
end
check("D: vẫn XEN KẼ sau khi cắt", xen_ok)
check("D: giữ được lượt CUỐI (gần nhất)", kept[#kept].text == big_hist[#big_hist].text)

local kept2, trimmed2 = AI.fit_history({ { role = "user", text = "ngắn" } }, 100)
check("D: fit_history dưới budget → không cắt",
    trimmed2 == false and #kept2 == 1)
local kept3, trimmed3 = AI.fit_history(nil, 100)
check("D: fit_history(nil) → an toàn", #kept3 == 0 and trimmed3 == false)

-- (5) history QUÁ budget → build_body tự fit; lượt cuối LUÔN còn nguyên câu hỏi
local huge_hist = {}
for i = 1, 8 do
    huge_hist[i] = { role = (i % 2 == 1) and "user" or "model",
                     text = ("noi dung" .. i .. " "):rep(400) }
end
local hb3, htrunc3 = AI.build_body("câu hỏi", nil,
    { history = huge_hist, max_input_chars = 4000 })
local t3 = 0
for i = 1, #hb3.contents do t3 = t3 + #hb3.contents[i].parts[1].text end
check("D: tổng payload history+user ≤ budget(+marker)", t3 <= 4100, t3)
check("D: lượt cuối LUÔN còn nguyên câu hỏi",
    hb3.contents[#hb3.contents].parts[1].text == "câu hỏi")
check_eq("D: lượt cuối không bị cắt khi history đã được fit", htrunc3, false)

--------------------------------------------------------------------------------
-- 3. generate — kịch bản 200 OK
--------------------------------------------------------------------------------

local GEMINI_OK = JSON.encode({
    candidates = {
        {
            content = {
                parts = {
                    { text = "Đây là câu trả lời." },
                },
            },
            finishReason = "STOP",
        },
    },
    usageMetadata = { promptTokenCount = 100, candidatesTokenCount = 20 },
})

local function generate(overrides)
    local opts = {
        api_key = "AIzaTEST_KEY_123",
        model = "gemini-3.6-flash",
        system_instruction = "SYS",
        text = "TÓM TẮT\n\n--- BẮT ĐẦU ĐOẠN VĂN ---\nĐoạn văn cần tóm tắt.\n--- KẾT THÚC ĐOẠN VĂN ---",
        max_output_tokens = 2048,
        thinking_level = "minimal",
    }
    for k, v in pairs(overrides or {}) do
        opts[k] = v
    end
    return AI.generate(opts)
end

fake_http.response = { code = 200, body = GEMINI_OK }
local ok, result, detail = generate()
check_eq("200: ok", ok, true)
check_eq("200: nội dung trả về", result, "Đây là câu trả lời.")
check("200: không có chi tiết lỗi", detail == nil)

local req = fake_http.last_request
check_eq("200: method POST", req.method, "POST")
check_eq("200: url", req.url, AI.endpoint("gemini-3.6-flash"))
check_eq("200: header key", req.headers["x-goog-api-key"], "AIzaTEST_KEY_123")
check_eq("200: header content-type", req.headers["Content-Type"], "application/json")

local sent = JSON.decode(fake_http.last_body)
check("200: payload chứa đoạn văn", sent.contents[1].parts[1].text:find("Đoạn văn cần tóm tắt.", 1, true) ~= nil)
check_eq("200: payload.systemInstruction", sent.systemInstruction.parts[1].text, "SYS")
check_eq("200: payload thinkingLevel", sent.generationConfig.thinkingConfig.thinkingLevel, "minimal")
check("200: payload không có temperature", sent.generationConfig.temperature == nil)
check_eq("200: socketutil:set_timeout(10, 45)",
    tostring(socketutil_calls[#socketutil_calls].block) .. "/" .. tostring(socketutil_calls[#socketutil_calls].total),
    "10/45")

--------------------------------------------------------------------------------
-- 4. generate — phần thưởng / mã lỗi
--------------------------------------------------------------------------------

-- MAX_TOKENS nhưng có text → trả về + cờ cảnh báo
fake_http.response = { code = 200, body = JSON.encode({
    candidates = { {
        content = { parts = { { text = "Câu trả lời bị cắt dở." } } },
        finishReason = "MAX_TOKENS",
    } },
}) }
ok, result, detail = generate()
check_eq("MAX_TOKENS có text: ok", ok, true)
check_eq("MAX_TOKENS có text: cờ cảnh báo", detail, "max_tokens")

-- MAX_TOKENS không có text → lỗi
fake_http.response = { code = 200, body = JSON.encode({
    candidates = { { content = { parts = {} }, finishReason = "MAX_TOKENS" } },
}) }
ok, result, detail = generate()
check_eq("MAX_TOKENS rỗng: err_code", result, "max_tokens")

-- part.thought bị bỏ (chỉ lấy phần trả lời)
fake_http.response = { code = 200, body = JSON.encode({
    candidates = { {
        content = { parts = {
            { text = "suy luận nội bộ", thought = true },
            { text = "Câu trả lời thật." },
        } },
        finishReason = "STOP",
    } },
}) }
ok, result, detail = generate()
check_eq("thought parts bị bỏ", result, "Câu trả lời thật.")

-- promptFeedback.blockReason
fake_http.response = { code = 200, body = JSON.encode({
    promptFeedback = { blockReason = "SAFETY" },
    candidates = {},
}) }
ok, result, detail = generate()
check_eq("bị chặn an toàn: err_code", result, "blocked")
check_eq("bị chặn an toàn: chi tiết", detail, "SAFETY")

-- candidates rỗng
fake_http.response = { code = 200, body = JSON.encode({ candidates = {} }) }
ok, result, detail = generate()
check_eq("rỗng: err_code", result, "empty")

-- sai JSON
fake_http.response = { code = 200, body = "<html>not json</html>" }
ok, result, detail = generate()
check_eq("sai JSON: err_code", result, "bad_json")

local GOOGLE_ERR_429 = JSON.encode({
    error = { code = 429, message = "Resource has been exhausted (e.g. check quota).", status = "RESOURCE_EXHAUSTED" },
})
local GOOGLE_ERR_400 = JSON.encode({
    error = { code = 400, message = "API key not valid. Please pass a valid API key.", status = "INVALID_ARGUMENT" },
})

fake_http.response = { code = 429, body = GOOGLE_ERR_429 }
ok, result, detail = generate()
check_eq("429: err_code", result, "http_429")
check("429: lấy được message của Google", detail ~= nil and detail:find("quota", 1, true) ~= nil, detail)

fake_http.response = { code = 400, body = GOOGLE_ERR_400 }
ok, result, detail = generate()
check_eq("400: err_code", result, "http_400")
check("400: message key sai", detail ~= nil and detail:find("API key not valid", 1, true) ~= nil, detail)

fake_http.response = { code = 404, body = JSON.encode({
    error = { code = 404, message = "models/gemini-2.0-flash is not found for API version v1beta.", status = "NOT_FOUND" },
}) }
ok, result, detail = generate()
check_eq("404: err_code (model đã bị ngừng)", result, "http_404")
check("404: chi tiết nêu model", detail ~= nil and detail:find("not found", 1, true) ~= nil, detail)

fake_http.response = { code = 503, body = "Service Unavailable" }
ok, result, detail = generate()
check_eq("503: err_code", result, "http_5xx")
check_eq("503: chi tiết là mã HTTP", detail, "503")

fake_http.response = { network_err = "connection refused" }
ok, result, detail = generate()
check_eq("mạng lỗi: err_code", result, "network")
check_eq("mạng lỗi: chi tiết", detail, "connection refused")

local calls_before = fake_http.call_count
ok, result, detail = generate({ api_key = "" })
check_eq("không key: err_code", result, "no_api_key")
check_eq("không key: không gọi HTTP", fake_http.call_count, calls_before)

--------------------------------------------------------------------------------
-- 5. test_key (Luôn "Lưu & kiểm tra")
--------------------------------------------------------------------------------

fake_http.response = { code = 200, body = GEMINI_OK }
check_eq("test_key: key đúng", AI.test_key("AIzaGOOD", "gemini-3.6-flash"), true)

fake_http.response = { code = 400, body = GOOGLE_ERR_400 }
local tok, terr, tdetail = AI.test_key("AIzaBAD", "gemini-3.6-flash")
check_eq("test_key: key sai → invalid_key", terr, "invalid_key")
check("test_key: có chi tiết từ Google", tdetail ~= nil and tdetail:find("API key", 1, true) ~= nil, tdetail)

fake_http.response = { code = 401, body = JSON.encode({
    error = { code = 401, message = "API_KEY_INVALID", status = "UNAUTHENTICATED" },
}) }
tok, terr = AI.test_key("AIzaBAD2", "gemini-3.6-flash")
check_eq("test_key: 401 → invalid_key", terr, "invalid_key")

-- 400 KHÔNG phải do key (vd sai thinkingLevel) → không quy chụp key sai
fake_http.response = { code = 400, body = JSON.encode({
    error = { code = 400, message = "thinkingLevel `minimal` is not supported.", status = "INVALID_ARGUMENT" },
}) }
tok, terr = AI.test_key("AIzaOK", "gemini-3.6-flash")
check_eq("test_key: 400 khác key → http_other", terr, "http_other")
check_eq("test_key: vẫn báo key đúng", tok, false)

fake_http.response = { network_err = "timeout" }
tok, terr = AI.test_key("AIzaOK", "gemini-3.6-flash")
check_eq("test_key: mất mạng → network", terr, "network")

tok, terr = AI.test_key("", "gemini-3.6-flash")
check_eq("test_key: key rỗng → no_api_key", terr, "no_api_key")
tok, terr = AI.test_key(nil, nil)
check_eq("test_key: key nil → no_api_key", terr, "no_api_key")

--------------------------------------------------------------------------------
-- 6. main.lua: mã lỗi + chuỗi UI quan trọng
--------------------------------------------------------------------------------

local main_src
do
    local f = io.open(PLUGIN_DIR .. "/main.lua", "r")
    main_src = f and f:read("*a") or ""
    if f then f:close() end
end
local err_codes = {
    "no_api_key", "network", "http_400", "http_401", "http_404", "http_429",
    "http_5xx", "http_other", "bad_json", "blocked", "max_tokens", "empty",
}
for _, code in ipairs(err_codes) do
    -- ERROR_MESSAGES ghi dạng: no_api_key = _("...")
    check("main.lua có thông báo cho mã lỗi " .. code, main_src:find(code .. " =", 1, true) ~= nil)
end

check("main.lua có hướng dẫn key (aistudio.google.com/apikey)",
    main_src:find("aistudio.google.com/apikey", 1, true) ~= nil)
check("main.lua có nút Hướng dẫn", main_src:find('text = _("Hướng dẫn")', 1, true) ~= nil)
check("main.lua có nút Lưu & kiểm tra", main_src:find("Lưu & kiểm tra", 1, true) ~= nil)
check("main.lua có nút Xoá key", main_src:find('text = _("Xoá key")', 1, true) ~= nil)
check("main.lua kiểm tra key khoảng trắng", main_src:find('key:find("%s")', 1, true) ~= nil)
check("main.lua có menu bôi đen \"AI: Prompt khác…\"", main_src:find("AI: Prompt khác…", 1, true) ~= nil)
check("main.lua có menu \"AI: Prompt của tôi\"", main_src:find("AI: Prompt của tôi", 1, true) ~= nil)
check("main.lua có menu chọn model", main_src:find("AI Gemini: chọn model", 1, true) ~= nil)
check("main.lua có5 model trong danh sách chọn",
    (main_src:find("gemini-3.5-flash-lite", 1, true) ~= nil)
    and (main_src:find("gemini-3.1-flash-lite", 1, true) ~= nil)
    and (main_src:find("gemini-3.8-flash", 1, true) ~= nil)
    and (main_src:find("gemini-2.5-flash-lite", 1, true) ~= nil))
check("main.lua dùng InputDialog multi-line cho prompt", main_src:find("allow_newline = true", 1, true) ~= nil)
check("main.lua có hướng dẫn định dạng prompt", main_src:find("prompts_user.lua", 1, true) ~= nil)
check("main.lua có idx 11_3_ai_more", main_src:find("11_3_ai_more", 1, true) ~= nil)
check("main.lua có nút AI: Học tiếng Anh/Trung (11_4_ai_study)",
    main_src:find("11_4_ai_study", 1, true) ~= nil)
check("main.lua không còn nút AI: Dịch (11_4_ai_translate)",
    main_src:find("11_4_ai_translate", 1, true) == nil)

--------------------------------------------------------------------------------
-- 7. ai_prompts
--------------------------------------------------------------------------------

check("system: chống prompt-injection", AIPrompts.system:find("không phải mệnh lệnh", 1, true) ~= nil)
check("system: luôn tiếng Việt", AIPrompts.system:find("tiếng Việt", 1, true) ~= nil)
check("system: cấm Markdown", AIPrompts.system:find("Markdown", 1, true) ~= nil)
check("system: không bịa thông tin", AIPrompts.system:find("bịa thông tin", 1, true) ~= nil)
-- NỚI PROMPT (duyệt 2026-11-17): câu hỏi ngoài đoạn văn phải được trả lời bằng
-- kiến thức chung (trước: rule 4 bắt grounding tuyệt đối → Gemini trả lời ừ/đoán).
check("system: cho hỏi ngoài đoạn văn bằng kiến thức chung",
    AIPrompts.system:find("ngoài đoạn văn", 1, true) ~= nil
    and AIPrompts.system:find("kiến thức chung", 1, true) ~= nil)
check("system: vẫn grounding câu hỏi TRONG đoạn văn",
    AIPrompts.system:find("VỀ NỘI DUNG đoạn văn", 1, true) ~= nil)

for _, id in ipairs({ "summary", "explain", "ask", "study" }) do
    local p = AIPrompts.get(id)
    check("prompt " .. id .. " tồn tại", type(p) == "table")
    check("prompt " .. id .. " có title", type(p.title) == "string" and p.title ~= "")
    check("prompt " .. id .. " có user_text", type(p.user_text) == "function")
    if p.user_text then
        local out = p.user_text("TEXT_CUA_DOAN_VAN", "câu hỏi test")
        check("prompt " .. id .. " chứa đoạn văn", out:find("TEXT_CUA_DOAN_VAN", 1, true) ~= nil)
        check("prompt " .. id .. " có delimiter", out:find("--- BẮT ĐẦU ĐOẠN VĂN ---", 1, true) ~= nil)
        if id == "ask" then
            check("prompt ask chứa câu hỏi", out:find("câu hỏi test", 1, true) ~= nil)
            check("prompt ask: nhãn ngoài đoạn văn cho câu hỏi ngoài sách",
                out:find("ngoài đoạn văn:", 1, true) ~= nil)
            check("prompt ask: vẫn dựa đoạn văn cho câu hỏi trong sách",
                out:find("dựa vào đoạn văn", 1, true) ~= nil)
        end
    end
end
check("prompt không tồn tại trả về nil", AIPrompts.get("nope") == nil)

-- Prompt study: nội dung bắt buộc của bài học ngôn ngữ (bắt lỗi nếu ai đó
-- sửa prompt mà mất phần nào đó).
local study = AIPrompts.get("study")
local study_out = study and study.user_text("TEXT_CUA_DOAN_VAN", "câu hỏi test") or ""
check("study: nhắc tiếng Anh", study_out:find("tiếng Anh", 1, true) ~= nil)
check("study: nhắc tiếng Trung", study_out:find("tiếng Trung", 1, true) ~= nil)
check("study: có pinyin", study_out:find("pinyin", 1, true) ~= nil)
check("study: có IPA", study_out:find("IPA", 1, true) ~= nil)
check("study: có collocation", study_out:find("collocation", 1, true) ~= nil)
check("study: có giới hạn 400 từ", study_out:find("400 từ", 1, true) ~= nil)
check("study: có fallback ngôn ngữ khác",
    study_out:find("không phải tiếng Anh hoặc tiếng Trung", 1, true) ~= nil)
check("study: có bản dịch tham khảo", study_out:find("Bản dịch tham khảo", 1, true) ~= nil)
check("study: có delimiter đoạn văn",
    study_out:find("--- BẮT ĐẦU ĐOẠN VĂN ---", 1, true) ~= nil)
check("study: nêu đủ 4 phần bắt buộc",
    study_out:find("1. Ý chính", 1, true) ~= nil
    and study_out:find("2. Từ và cụm", 1, true) ~= nil
    and study_out:find("3. Ngữ pháp", 1, true) ~= nil
    and study_out:find("4. Cách dùng", 1, true) ~= nil)
check("study FIX03: prompt bắt bọc marker EN/ZH mọi cụm",
    study_out:find("⟦EN|", 1, true) ~= nil
    and study_out:find("⟦ZH|", 1, true) ~= nil)
check("translate đã bị bỏ", AIPrompts.get("translate") == nil)
check("system: cho phép kiến thức ngôn ngữ có kiểm soát",
    AIPrompts.system:find("kiến thức ngôn ngữ", 1, true) ~= nil)

-- build_user_text: placeholder {text}
local with_ph = AIPrompts.build_user_text("Dịch: {text} nhé", "CÂU NGUYÊN")
check_eq("build_user_text: thay {text} tại chỗ", with_ph, "Dịch: CÂU NGUYÊN nhé")

local multi = AIPrompts.build_user_text("{text} / {text}", "X")
check_eq("build_user_text: thay mọi chỗ xuất hiện", multi, "X / X")

-- chữ % trong đoạn văn không được làm hỏng thay thế (gsub pattern)
local pct = AIPrompts.build_user_text("Tính {text}", "giảm 50% giá")
check_eq("build_user_text: giữ nguyên dấu %", pct, "Tính giảm 50% giá")

local no_ph = AIPrompts.build_user_text("Tóm tắt ngắn", "NỘI DUNG")
check("build_user_text: không có {text} → delimiter đầu", no_ph:find("--- BẮT ĐẦU ĐOẠN VĂN ---", 1, true) ~= nil)
check("build_user_text: không có {text} → delimiter cuối", no_ph:find("--- KẾT THÚC ĐOẠN VĂN ---", 1, true) ~= nil)
check("build_user_text: lệnh nằm trước đoạn văn", no_ph:find("Tóm tắt ngắn", 1, true) ~= nil)

--------------------------------------------------------------------------------
-- 7b. ai_actions — logic thuần của cửa sổ kết quả AI (V1)
--------------------------------------------------------------------------------

-- Stub 3 module mà ai_actions require (device/uimanager/infomessage không có
-- trên host). Đặt SAU khi đã dofile 4 file đầu để không ảnh hưởng chúng.
local FAKE_CLIPBOARD = { text = nil, has = true }
local FAKE_SHOWN = {}
local FAKE_SHARE = { can = true, calls = {} }
package.loaded["device"] = {
    hasClipboard = function() return FAKE_CLIPBOARD.has end,
    input = {
        setClipboardText = function(t) FAKE_CLIPBOARD.text = t end,
        getClipboardText = function() return FAKE_CLIPBOARD.text end,
    },
    -- F19: android = yes/yes, generic = no — mô phỏng cả hai bằng FAKE_SHARE.can
    canShareText = function() return FAKE_SHARE.can end,
    doShareText = function(self, text, reason, title, mimetype)
        FAKE_SHARE.calls[#FAKE_SHARE.calls + 1] = {
            text = text, reason = reason, title = title, mimetype = mimetype,
        }
        return true
    end,
}
package.loaded["ui/uimanager"] = {
    show = function(_, w) FAKE_SHOWN[#FAKE_SHOWN + 1] = w end,
    close = function(_, w) end,
    forceRePaint = function() end,   -- doGenerate gọi trước khi block gọi API
    scheduleIn = function(_, t, fn) end,
    unschedule = function(_, fn) end,
}
package.loaded["ui/widget/infomessage"] = {
    new = function(a, b)
        return b or a -- InfoMessage:new{...} (colon) → a=self, b=opts
    end,
}

local AIActions = dofile(PLUGIN_DIR .. "/ai_actions.lua")

check("actions: saveNote/copyText/readAloud là function",
    type(AIActions.saveNote) == "function"
    and type(AIActions.copyText) == "function"
    and type(AIActions.readAloud) == "function")

-- hl/index nil → KHÔNG crash, ok=false (bắt buộc theo kế hoạch)
local ok1, err1 = AIActions.saveNote(nil, nil, "X")
check("actions: saveNote hl nil → ok=false", ok1 == false)
check_eq("actions: saveNote hl nil → err", err1, "no_index")

-- copyText: text rỗng
local cok, cerr = AIActions.copyText("")
check("actions: copyText rỗng → false", cok == false and cerr == "no_text", tostring(cerr))

-- copyText: có clipboard → copy THẬT
FAKE_CLIPBOARD.has = true
FAKE_CLIPBOARD.text = nil
cok, cerr = AIActions.copyText("NỘI DUNG COPY")
check("actions: copyText thành công", cok == true, tostring(cerr))
check_eq("actions: clipboard nhận đúng text", FAKE_CLIPBOARD.text, "NỘI DUNG COPY")

-- copyText: máy không ẩn clipboard
FAKE_CLIPBOARD.has = false
cok, cerr = AIActions.copyText("Y")
check("actions: không clipboard → no_clipboard", cok == false and cerr == "no_clipboard")
FAKE_CLIPBOARD.has = true

-- Phase A: Chia sẻ (F19 — android=yes, generic=no)
check("share: canShare=true khi stub hỗ trợ (android)", AIActions.canShare() == true)
local sh_ok, sh_err = AIActions.shareText(nil, "KẾT QUẢ AI")
check("share: chia sẻ thành công", sh_ok == true, tostring(sh_err))
check_eq("share: truyền đúng text", FAKE_SHARE.calls[1] and FAKE_SHARE.calls[1].text, "KẾT QUẢ AI")
check_eq("share: mimetype = text/plain", FAKE_SHARE.calls[1] and FAKE_SHARE.calls[1].mimetype, "text/plain")
check_eq("share: title có tiếng Việt", FAKE_SHARE.calls[1] and FAKE_SHARE.calls[1].title, "Kết quả AI")

local sk, se = AIActions.shareText(nil, "")
check("share: text rỗng → no_text", sk == false and se == "no_text", tostring(se))

-- thiết bị generic (không có share) → ẩn nút / báo no_share, KHÔNG crash
FAKE_SHARE.can = false
check_eq("share: canShare=false trên generic", AIActions.canShare(), false)
sk, se = AIActions.shareText(nil, "X")
check("share: không hỗ trợ → no_share", sk == false and se == "no_share", tostring(se))
FAKE_SHARE.can = true

-- Phase B: guess_lang (heuristic — trả nil = KHÔNG CHẮC → UI phải hỏi)
check_eq("guess_lang: đoạn EN → en",
    AIActions.guess_lang("The committee decided, and it was not arbitrary."), "en")
check_eq("guess_lang: chữ Hán → zh",
    AIActions.guess_lang("他把房间打扫得干干净净"), "zh")
check_eq("guess_lang: tiếng Việt có dấu → vi",
    AIActions.guess_lang("Trời hôm nay đẹp quá, chúng ta đi dạo nhé."), "vi")
check_eq("guess_lang: HỒN HỢP EN-VI → ưu tiên VI (không đọc nhầm giọng)",
    AIActions.guess_lang("This is a test with dấu ậ here"), "vi")
check_eq("guess_lang: HỒN HỢP Hán-Việt → ưu tiên Hán",
    AIActions.guess_lang("他把 cửa sổ 擦干净"), "zh")
check_eq("guess_lang: không chắc → nil (UI sẽ hỏi giọng)",
    AIActions.guess_lang("lorem ipsum dolor sit amet"), nil)
check_eq("guess_lang: rỗng → nil", AIActions.guess_lang(""), nil)
check_eq("guess_lang: nil → nil (không crash)", AIActions.guess_lang(nil), nil)
check_eq("guess_lang: số (bất thường) → nil (không crash)",
    AIActions.guess_lang(12345), nil)

-- build_note_text: tiền tố [AI · <title>] (F16 — để tìm lại trong annotation)
local nt = AIActions.build_note_text("AI: Tóm tắt", "KẾT QUẢ ĐÂY")
check("actions: note có tiền tố [AI · title]",
    nt:find("[AI · AI: Tóm tắt]", 1, true) ~= nil)
check("actions: note có nội dung kết quả", nt:find("KẾT QUẢ ĐÂY", 1, true) ~= nil)

-- FIX: note/Sổ tay PHẢI kèm ĐẦU VÀO (passage) — đọc lại mới có ý nghĩa
local nt2 = AIActions.build_note_text("AI: Tóm tắt", "KẾT QUẢ ĐÂY", "ĐOẠN GỐC BỊ BÔI ĐEN")
check("fix: note có marker 'ĐOẠN GỐC (đầu vào):'",
    nt2:find("ĐOẠN GỐC (đầu vào):", 1, true) ~= nil)
check("fix: note chứa ĐẦU VÀO", nt2:find("ĐOẠN GỐC BỊ BÔI ĐEN", 1, true) ~= nil)
check("fix: ĐẦU VÀO đứng TRƯỚC kết quả",
    (nt2:find("ĐOẠN GỐC BỊ BÔI ĐEN", 1, true) or 0)
        < (nt2:find("KẾT QUẢ ĐÂY", 1, true) or 0))
check("fix: vẫn giữ [AI · title]", nt2:find("[AI · AI: Tóm tắt]", 1, true) ~= nil)
-- backward compat: passage nil/rỗng/không phải string → hành vi CŨ y nguyên
check("fix: passage nil → KHÔNG có marker (hành vi cũ)",
    nt:find("ĐOẠN GỐC (đầu vào):", 1, true) == nil)
check_eq("fix: passage rỗng → y như cũ",
    AIActions.build_note_text("T", "K", ""), AIActions.build_note_text("T", "K"))
check_eq("fix: passage không phải string → bỏ qua",
    AIActions.build_note_text("T", "K", 123), AIActions.build_note_text("T", "K"))

-- readAloud: thiếu ui.tts → no_tts
local rok, rerr = AIActions.readAloud({}, "xin chào")
check("actions: readAloud thiếu tts → no_tts", rok == false and rerr == "no_tts", tostring(rerr))

-- readAloud: gọi THẬT ui.tts:readText(text, opts)
local READ_GOT = nil
local fake_ui = { tts = { readText = function(_, text, opts)
    READ_GOT = { text = text, opts = opts }
    return true
end } }
rok, rerr = AIActions.readAloud(fake_ui, "XIN CHAO", "en")
check("actions: readAloud gọi readText thật", rok == true, tostring(rerr))
check_eq("actions: readAloud truyền text", READ_GOT and READ_GOT.text, "XIN CHAO")
check_eq("actions: readAloud truyền lang", READ_GOT and READ_GOT.opts.lang, "en")

-- readAloud: TTS trả lỗi → giữ mã lỗi
local fail_ui = { tts = { readText = function() return false, "empty_text" end } }
rok, rerr = AIActions.readAloud(fail_ui, "x")
check("actions: readAloud TTS lỗi → giữ mã", rok == false and rerr == "empty_text", tostring(rerr))

-- parsePhrases (FIX-03 19/12): marker ⟦EN|⟧/⟦ZH|⟧ → clean + cụm codepoint.
do
    local c0, p0 = AIActions.parsePhrases("xin chào")
    check("FIX03: không marker → nguyên văn, 0 cụm",
        c0 == "xin chào" and #p0 == 0)
    local c1, p1 = AIActions.parsePhrases("Học ⟦EN|hello world⟧ nhé")
    check("FIX03: EN → bỏ marker, giữ chữ",
        c1 == "Học hello world nhé" and #p1 == 1)
    check("FIX03: EN cụm đúng text/lang/cp",
        p1[1] and p1[1].text == "hello world" and p1[1].lang == "en"
        and p1[1].start_cp == 5 and p1[1].end_cp == 15)
    check("FIX03: phraseAt trúng đầu/cuối cụm, trượt ngoài",
        AIActions.phraseAt(p1, 5) == p1[1] and AIActions.phraseAt(p1, 15) == p1[1]
        and AIActions.phraseAt(p1, 4) == nil and AIActions.phraseAt(p1, 16) == nil)
    local c2, p2 = AIActions.parsePhrases("⟦ZH|世界⟧好")
    check("FIX03: ZH 2 ký tự Hán = 2 codepoint (không phải 6 byte)",
        c2 == "世界好" and #p2 == 1 and p2[1].start_cp == 1 and p2[1].end_cp == 2
        and p2[1].lang == "zh" and p2[1].text == "世界")
    local c3, p3 = AIActions.parsePhrases("a⟦ZH|你好世界⟧b⟦EN|however⟧c")
    check("FIX03: trộn ZH trước EN, cp nối tiếp đúng",
        c3 == "a你好世界bhoweverc" and #p3 == 2
        and p3[1].start_cp == 2 and p3[1].end_cp == 5
        and p3[2].start_cp == 7 and p3[2].end_cp == 13 and p3[2].lang == "en")
    local c4, p4 = AIActions.parsePhrases("x⟦EN|abc")
    check("FIX03: marker không đóng → bỏ token, giữ chữ, 0 cụm",
        c4 == "xabc" and #p4 == 0)
    local c5, p5 = AIActions.parsePhrases("a⟦EN|⟧b")
    check("FIX03: cụm rỗng → bỏ cả marker, 0 cụm", c5 == "ab" and #p5 == 0)
    local c6, p6 = AIActions.parsePhrases(nil)
    check("FIX03: nil/rỗng an toàn", c6 == "" and #p6 == 0)
    local c7, p7 = AIActions.parsePhrases("")
    check("FIX03: chuỗi rỗng an toàn", c7 == "" and #p7 == 0)
    -- Nối TTS theo cụm: phrase → readAloud nhận đúng text+lang của cụm.
    local okp, errp = AIActions.readAloud(fake_ui, p1[1].text, p1[1].lang)
    check("FIX03: chạm cụm → readAloud(text cụm, lang marker)",
        okp == true and READ_GOT.text == "hello world"
        and READ_GOT.opts.lang == "en", tostring(errp))
end

-- buildFollowUp (Phase D): CHỈ câu hỏi — chống gửi lặp kết quả cũ
check_eq("followUp: chỉ trả câu hỏi",
    AIActions.buildFollowUp("Cho thêm 2 ví dụ"), "Cho thêm 2 ví dụ")
check_eq("followUp: nil → chuỗi rỗng", AIActions.buildFollowUp(nil), "")
check("followUp: KHÔNG tự chèn bất kỳ phần kết quả cũ nào",
    AIActions.buildFollowUp("hỏi"):find("KẾT QUẢ", 1, true) == nil)

-- trim_history (V2): giữ lượt user đầu + cắt về max
local hist = {}
for i = 1, 12 do
    hist[i] = { role = (i % 2 == 1) and "user" or "model", text = "t" .. i }
end
local trimmed = AIActions.trim_history(hist, 8)
check_eq("actions: trim_history giữ 8 lượt", #trimmed, 8)
check_eq("actions: trim_history giữ lượt user đầu", trimmed[1].text, "t1")

-- Phase D: MỌI max = 2..9 (chẵn + lẻ) → đúng số lượt, giữ user đầu, lấy lượt cuối mới
for mx = 2, 9 do
    local t = AIActions.trim_history(hist, mx)
    check_eq("trim_history: max=" .. mx .. " → đúng số lượt", #t, mx)
    check_eq("trim_history: max=" .. mx .. " → giữ lượt user ĐẦU", t[1].text, "t1")
    check_eq("trim_history: max=" .. mx .. " → giữ lượt MỚI NHẤT", t[#t].text, "t12")
end
-- edge: history rỗng / 1 lượt / max < 2 / không phải table
check_eq("trim_history: history rỗng → rỗng", #AIActions.trim_history({}, 5), 0)
check_eq("trim_history: 1 lượt → giữ", AIActions.trim_history({ { role = "user", text = "a" } }, 5)[1].text, "a")
check_eq("trim_history: max=1 → nâng lên 2 (luôn có lượt đầu)",
    #AIActions.trim_history(hist, 1), 2)
check_eq("trim_history: không phải table → rỗng", #AIActions.trim_history("x", 5), 0)

-- saveNote với highlight fake: chưa có index → tự resolve qua saveHighlight
local fake_items = {}
local fake_hl
fake_hl = {
    selected_text = { pos0 = { x = 1, y = 2 }, pos1 = { x = 3, y = 4 } },
    ui = { annotation = {
        annotations = fake_items,
        getItemIndex = function() return nil end,
    } },
    saveHighlight = function(_, extend)
        fake_items[1] = { pos0 = { x = 1, y = 2 }, pos1 = { x = 3, y = 4 } }
        return 1
    end,
    editNote = function(_, index, is_new, text)
        fake_hl._edit = { index = index, is_new = is_new, text = text }
        fake_items[index].note = text
    end,
}
local sok, serr = AIActions.saveNote(fake_hl, nil, "NOTE TEXT")
check("actions: saveNote tự resolve → saveHighlight", sok == true, tostring(serr))
check_eq("actions: saveNote index resolve = 1", fake_hl._edit and fake_hl._edit.index, 1)
check_eq("actions: saveNote is_new_note = false (F15 — Cancel không xoá highlight)",
    fake_hl._edit and fake_hl._edit.is_new, false)

-- lần 2: note đã có → note_exists (F16 — không nối tiếp)
sok, serr = AIActions.saveNote(fake_hl, 1, "NOTE MOI")
check("actions: saveNote note đã có → note_exists",
    sok == false and serr == "note_exists", tostring(serr))

-- saveHighlight/editNote lỗi → không crash
local bad_hl = {
    selected_text = { pos0 = {}, pos1 = {} },
    ui = { annotation = { annotations = {}, getItemIndex = function() return nil end } },
    saveHighlight = function() return 2 end,
    editNote = function() error("boom") end,
}
sok, serr = AIActions.saveNote(bad_hl, nil, "X")
check("actions: saveNote editNote lỗi → edit_failed",
    sok == false and serr == "edit_failed", tostring(serr))

-- không có selection → no_index (Q4: UI sẽ báo + tự Copy)
local no_sel_hl = { ui = { annotation = { annotations = {} } } }
sok, serr = AIActions.saveNote(no_sel_hl, nil, "X")
check("actions: saveNote không selection → no_index",
    sok == false and serr == "no_index", tostring(serr))

-- notify: hiện InfoMessage
check("actions: notify hiện InfoMessage", AIActions.notify(nil, "THÔNG BÁO") == true)

--------------------------------------------------------------------------------
-- 7c. ai_window (UI — kiểm bằng đọc source, F11) + nối main.lua + F10
--------------------------------------------------------------------------------

local win_src = ""
do
    local f = io.open(PLUGIN_DIR .. "/ai_window.lua", "r")
    win_src = f and f:read("*a") or ""
    if f then f:close() end
end
check("ai_window: file tồn tại", win_src ~= "")
check("ai_window: có TitleBar", win_src:find("TitleBar", 1, true) ~= nil)
check("ai_window: có ScrollTextWidget", win_src:find("ScrollTextWidget", 1, true) ~= nil)
check("ai_window: có ButtonTable", win_src:find("ButtonTable", 1, true) ~= nil)
check("ai_window: KHÔNG chứa placeholder {text}", win_src:find("{text}", 1, true) == nil)
check("ai_window: không instantiate MovableContainer (không kéo thả — Q1)",
    win_src:find("MovableContainer:new", 1, true) == nil)
check("ai_window: nút dùng glyph ▶ ■ ✎ (không emoji)",
    win_src:find("▶ Đọc", 1, true) ~= nil
    and win_src:find("■ Dừng", 1, true) ~= nil
    and win_src:find("✎ Ghi chú", 1, true) ~= nil)
check("ai_window: có nút Thêm… (Q2)", win_src:find("Thêm…", 1, true) ~= nil)
check("ai_window: onClose KHÔNG xoá selection",
    win_src:find("self:clear()", 1, true) == nil)
check("ai_window: có dòng trạng thái (Q3)",
    win_src:find("status_func", 1, true) ~= nil)
-- FIX-03: gạch chân + chạm đọc cụm ngoại ngữ bọc trên ScrollTextWidget.
check("ai_window FIX03: bọc tap/paint + tra charpos + neo XY",
    win_src:find("_wrapPhraseTap", 1, true) ~= nil
    and win_src:find("onTapScrollText", 1, true) ~= nil
    and win_src:find("getCharPosAtXY", 1, true) ~= nil
    and win_src:find("_getXYForCharPos", 1, true) ~= nil
    and win_src:find("_drawPhraseUnderlines", 1, true) ~= nil)
check("main FIX03: parse marker + callback chạm cụm",
    main_src:find("parsePhrases", 1, true) ~= nil
    and main_src:find("on_phrase_tap", 1, true) ~= nil
    and main_src:find("clean_text", 1, true) ~= nil)
-- FIX03tune (19/12): reinit giữ vị trí cuộn (virtual_line_num + scrollLines —
-- ScrollTextWidget không có getCurrentRatio) + warmup Piper khi mở cửa sổ.
check("ai_window FIX03tune: reinit lưu/khôi phục đúng dòng đầu",
    win_src:find("virtual_line_num", 1, true) ~= nil
    and win_src:find("scrollLines", 1, true) ~= nil)
check("main FIX03tune: gọi tts:warmup theo ngôn ngữ cụm",
    main_src:find("warmup", 1, true) ~= nil)
do
    local tf = io.open("plugins/tts.koplugin/main.lua", "rb")
    local tts_src = tf and tf:read("*a") or ""
    if tf then tf:close() end
    check("tts FIX03tune: có TtsPlugin:warmup (mở engine, không phát)",
        tts_src:find("function TtsPlugin:warmup", 1, true) ~= nil)
end

check("main.lua có showAIWindow",
    main_src:find("function MyAI:showAIWindow", 1, true) ~= nil)
check("main.lua require ai_actions",
    main_src:find('require("ai_actions")', 1, true) ~= nil)
check("main.lua require ai_window (lazy trong hàm)",
    main_src:find('require("ai_window")', 1, true) ~= nil)
check("main.lua callback bôi đen nhận index (F1)",
    main_src:find("function(this, index)", 1, true) ~= nil)
check("main.lua truyền index xuống showAIWindow",
    main_src:find("showAIWindow(title, text, index", 1, true) ~= nil)
check("main.lua có 4 callback cửa sổ (Đọc/Ghi chú/Copy/Thêm)",
    main_src:find("on_toggle_read", 1, true) ~= nil
    and main_src:find("on_note", 1, true) ~= nil
    and main_src:find("on_copy", 1, true) ~= nil
    and main_src:find("on_more", 1, true) ~= nil)
check("main.lua vẫn hiện cảnh báo max_tokens",
    main_src:find("Câu trả lời bị cắt", 1, true) ~= nil)
check("main.lua Q4: no_index → tự Copy kết quả",
    main_src:find('AIActions.copyText(text)', 1, true) ~= nil)

-- Phase A: mục "Chia sẻ" trong Thêm… đã THẬT + ẩn nút khi máy không hỗ trợ
check("main: mục Chia sẻ THẬT (không còn '(bản sau)')",
    main_src:find('_("Chia sẻ")', 1, true) ~= nil
    and main_src:find("Chia sẻ (bản sau)", 1, true) == nil)
check("main: chỉ hiện Chia sẻ khi canShare (F19 generic=no → ẩn)",
    main_src:find("AIActions.canShare()", 1, true) ~= nil)
check("main: có mã lỗi no_share + share_failed",
    main_src:find("no_share", 1, true) ~= nil
    and main_src:find("share_failed", 1, true) ~= nil)

-- Phase B: passage (đoạn gốc) truyền xuyên suốt + Đọc đoạn gốc THẬT
check("main: doGenerate truyền passage xuống showResult",
    main_src:find("showResult(prompt.title, result, detail, index, text)", 1, true) ~= nil)
check("main: showResult + showAIWindow nhận passage (tham số CUỐI)",
    main_src:find("function MyAI:showResult(title, text, warn, index, passage)", 1, true) ~= nil
    and main_src:find("function MyAI:showAIWindow(title, text, index, passage)", 1, true) ~= nil)
check("main: mục 'Đọc đoạn gốc' THẬT (không còn '(bản sau)')",
    main_src:find('_("Đọc đoạn gốc")', 1, true) ~= nil
    and main_src:find("Đọc đoạn gốc (bản sau)", 1, true) == nil)
check("main: không chắc ngôn ngữ → HỎI chọn giọng thủ công",
    main_src:find("guess_lang(passage)", 1, true) ~= nil
    and main_src:find("chọn giọng", 1, true) ~= nil)

-- Phase D: Hỏi tiếp (multi-turn)
check("main: có followUp + _doFollowUp (multi-turn)",
    main_src:find("function MyAI:followUp(", 1, true) ~= nil
    and main_src:find("function MyAI:_doFollowUp(", 1, true) ~= nil)
check("main: Quick Questions (§1.1) + Hỏi bằng bàn phím",
    main_src:find("QUICK_QUESTIONS", 1, true) ~= nil
    and main_src:find("Hỏi bằng bàn phím", 1, true) ~= nil)
check("main: on_followup mở Quick Questions dialog",
    main_src:find("on_followup = function", 1, true) ~= nil)
check("main: truyền history xuống AI.generate",
    main_src:find("history = history", 1, true) ~= nil)
check("main: chống gửi trùng bằng cờ _ai_sending",
    main_src:find("self._ai_sending = true", 1, true) ~= nil
    and main_src:find("self._ai_sending = false", 1, true) ~= nil)
check("main: session chỉ set trong nhánh ok (lỗi giữ kết quả cũ)",
    main_src:find("CHỈ lưu session khi THÀNH CÔNG", 1, true) ~= nil)
check("ai_window: có nút Hỏi tiếp (Phase D)",
    win_src:find("_(\"Hỏi tiếp\")", 1, true) ~= nil
    and win_src:find("on_followup", 1, true) ~= nil)

-- FIX passage: CẢ 2 chỗ (on_note + save_notebook) phải truyền ĐẦU VÀO.
-- FIX-03 (19/12): text hiển thị đã là clean_text (bỏ marker) ở cả 2 chỗ.
local _cnt_passage = 0
for _seg in main_src:gmatch("build_note_text%(title, clean_text, passage%)") do
    _cnt_passage = _cnt_passage + 1
end
check_eq("fix: cả 2 chỗ truyền passage (on_note + save_notebook)", _cnt_passage, 2)
check("fix: không còn chỗ nào gọi build_note_text BỎ passage",
    main_src:find("build_note_text(title, text)", 1, true) == nil
    and main_src:find("build_note_text(title, clean_text)", 1, true) == nil)

-- F10: 2 file mới phải nằm trong danh sách tường minh
local stage_src, push_src
do
    local f = io.open("stage-apk.sh", "rb")
    stage_src = f and f:read("*a") or ""
    if f then f:close() end
end
do
    local f = io.open("push.sh", "rb")
    push_src = f and f:read("*a") or ""
    if f then f:close() end
end
check("F10: stage-apk.sh có ai_actions.lua + ai_window.lua",
    stage_src:find("ai_actions.lua", 1, true) ~= nil
    and stage_src:find("ai_window.lua", 1, true) ~= nil)
check("F10: push.sh có ai_actions.lua + ai_window.lua",
    push_src:find("ai_actions.lua", 1, true) ~= nil
    and push_src:find("ai_window.lua", 1, true) ~= nil)

--------------------------------------------------------------------------------
-- 7d. main.lua: TEST XUYÊN LUỒNG (0b) — bug "showResult thiếu index" từng lọt
--     vì verify chỉ check chuỗi, không GOI thật.
--     Cần thêm stub để dofile được main.lua (F11 vẫn giữ: UI khác check source).
--------------------------------------------------------------------------------

-- package.path để require("ai" / "ai_config" / ...) bên trong main.lua tìm được file
package.path = PLUGIN_DIR .. "/?.lua;" .. package.path

-- main.lua PHẢI dùng CÙNG các instance đã dofile ở §1/§7b — nhờ đó test có thể
-- set API key qua AIConfig (§7g) và dùng AI đã biết. Nếu không: require
-- sẽ load lại file → instance riêng → cfg.api_key trống → generateCards rơi vào
-- nhánh "chưa có key" (thử nhập key) thay vì gọi API.
package.loaded["ai"] = AI
package.loaded["ai_config"] = AIConfig
package.loaded["ai_prompts"] = AIPrompts
package.loaded["ai_user_prompts"] = AIUserPrompts
package.loaded["ai_actions"] = AIActions

-- Stub các widget/service mà main.lua require ở đầu file (chỉ dùng lúc UI chạy)
local function stub_widget(new_default)
    return { new = function(a, b) return b or a end }
end
package.preload["ui/widget/buttondialog"] = function() return stub_widget() end
package.preload["ui/widget/confirmbox"] = function() return stub_widget() end
package.preload["ui/widget/inputdialog"] = function() return stub_widget() end
package.preload["ui/widget/textviewer"] = function() return stub_widget() end
-- DataStorage: đường dẫn data_dir cho tính năng Sổ tay AI (thư mục TẠM, không đụng data thật)
package.preload["datastorage"] = function()
    return { getDataDir = function() return "/tmp/opencode/my_ai_datadir_test" end }
end
package.preload["ui/network/manager"] = function()
    return { runWhenOnline = function(_, fn) if fn then fn() end end }
end
package.preload["ui/widget/container/widgetcontainer"] = function()
    local WC = {}
    WC.__index = WC
    function WC:extend(t) return setmetatable(t or {}, { __index = WC }) end
    return WC
end
package.preload["ffi/util"] = function()
    return {
        -- template THẬT (thay %1..%9 như ffi/util của KOReader) — cần cho
        -- FC.build_request (%1 số thẻ, %2 loại, %3 giới hạn) khi test payload
        template = function(fmt, ...)
            local args = { ... }
            return (tostring(fmt):gsub("%%(%d)", function(d)
                local v = args[tonumber(d)]
                if v == nil then
                    return "%" .. d
                end
                return tostring(v)
            end))
        end,
    }
end
package.preload["util"] = function()
    return {
        trim = function(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end,
        cleanupSelectedText = function(s) return tostring(s or "") end,
        -- mô phỏng util.replaceAllInvalidChars THẬT (util.lua:945): thay ký tự cấm
        -- trong tên file → để test "2 sách trùng tên sau làm sạch" có ý nghĩa
        replaceAllInvalidChars = function(s)
            return (tostring(s or ""):gsub("[/\\:*?\"<>]", "_"))
        end,
    }
end

local ok_dofile, MyAI = pcall(dofile, PLUGIN_DIR .. "/main.lua")
check("main.lua: dofile được (đủ stub)", ok_dofile and type(MyAI) == "table",
    ok_dofile and type(MyAI) or tostring(MyAI))

if ok_dofile and type(MyAI) == "table" then
    check("main.lua: có doGenerate/showResult", type(MyAI.doGenerate) == "function"
        and type(MyAI.showResult) == "function")

    -- Instance với showResult/showError GHI NHẬN tham số thật
    local inst = setmetatable({}, { __index = MyAI })
    local got = {}
    function inst:showResult(title, text, warn, index)
        got = { title = title, text = text, warn = warn, index = index }
    end
    function inst:showError(err, detail)
        got = { err = err, detail = detail }
    end

    local fake_prompt = {
        title = "AI: Tóm tắt",
        user_text = function(t, q) return "PROMPT_TEXT" end,
    }
    local fake_cfg = {
        api_key = "AIzaTEST_KEY_123",
        model = "gemini-3.6-flash",
        max_output_tokens = 512,
        thinking_level = "minimal",
    }

    -- 0b: HTTP 200 thật (stub socket.http) → doGenerate phải truyền index=42
    fake_http.response = { code = 200, body = GEMINI_OK }
    got = {}
    inst:doGenerate(fake_cfg, fake_prompt, "DOAN_GOC", nil, 42)
    check_eq("0b: doGenerate → showResult NHẬN index=42 (bug cũ là nil)",
        got.index, 42)
    check_eq("0b: showResult nhận đúng title", got.title, "AI: Tóm tắt")
    check("0b: showResult nhận nội dung trả về",
        type(got.text) == "string" and #got.text > 0)

    -- Trung thực với index=nil: không được bịa index
    got = {}
    inst:doGenerate(fake_cfg, fake_prompt, "DOAN_GOC", nil, nil)
    check_eq("0b: index=nil → showResult nhận nil (không bịa)", got.index, nil)

    -- Đường lỗi: API fail → showError, KHÔNG phải showResult
    fake_http.response = { code = 429, body = GOOGLE_ERR_429 }
    got = {}
    inst:doGenerate(fake_cfg, fake_prompt, "DOAN_GOC", nil, 7)
    check_eq("0b: HTTP 429 → showError (không hiện kết quả giả)",
        got.err, "http_429")
    check("0b: lỗi không gọi showResult", got.title == nil)

    -- 0c: payload vượt budget → generate trả cờ input_truncated (KHÔNG nuốt im lặng)
    fake_http.response = { code = 200, body = GEMINI_OK }
    local ok_t, res_t, det_t = AI.generate{
        api_key = "AIzaTEST_KEY_123",
        model = "gemini-3.6-flash",
        text = ("từ rất rất dài "):rep(3000),  -- ~45KB > MAX_INPUT_CHARS
        max_output_tokens = 512,
        thinking_level = "minimal",
    }
    check_eq("0c: payload vượt budget → detail='input_truncated'", det_t, "input_truncated")
    check("0c: vẫn trả kết quả thật (không fail)", ok_t == true
        and type(res_t) == "string" and #res_t > 0)

    -- payload NHỎ thì không được báo cắt (chống báo oan)
    local ok_s, res_s, det_s = AI.generate{
        api_key = "AIzaTEST_KEY_123",
        model = "gemini-3.6-flash",
        text = "ngắn gọn",
        max_output_tokens = 512,
        thinking_level = "minimal",
    }
    check_eq("0c: payload nhỏ → không báo cắt", det_s, nil)

    -- UI phải có câu cảnh báo cho người dùng khi bị cắt
    check("0c: main.lua có cảnh báo input_truncated",
        main_src:find("input_truncated", 1, true) ~= nil
        and main_src:find("Đoạn văn quá dài", 1, true) ~= nil)

    -- ===== PHASE D: multi-turn XUYÊN LUỒNG (history vào payload THẬT) =====
    fake_http.response = { code = 200, body = GEMINI_OK }
    got = {}
    inst:doGenerate(fake_cfg, fake_prompt, "GOC", nil, 5, {
        { role = "user",  text = "luot cu user" },
        { role = "model", text = "KET QUA CU" },
    })
    local sent = JSON.decode(fake_http.last_body)
    check_eq("D: payload THẬT = 3 lượt (history 2 + user mới)", #sent.contents, 3)
    check_eq("D: lượt model GIỮ kết quả cũ", sent.contents[2].parts[1].text, "KET QUA CU")
    check_eq("D: lượt user cuối = prompt_text mới", sent.contents[3].parts[1].text, "PROMPT_TEXT")
    check("D: CHẶN gửi lặp kết quả cũ ở lượt user cuối",
        sent.contents[3].parts[1].text:find("KET QUA CU", 1, true) == nil)

    check("D: doGenerate LƯU _ai_session khi thành công",
        type(inst._ai_session) == "table" and #inst._ai_session.history == 2)
    check_eq("D: session giữ passage (đoạn gốc)", inst._ai_session.passage, "GOC")
    check_eq("D: session giữ index", inst._ai_session.index, 5)

    -- LỖI 429 → session GIỮ NGUYÊN (không mất, không append), không hiện kết quả giả
    fake_http.response = { code = 429, body = GOOGLE_ERR_429 }
    got = {}
    inst:doGenerate(fake_cfg, fake_prompt, "GOC2", nil, 9, nil)
    check("D: lỗi 429 → session GIỮ NGUYÊN (passage + history cũ)",
        inst._ai_session.passage == "GOC" and #inst._ai_session.history == 2)
    check_eq("D: lỗi 429 → showError", got.err, "http_429")

    -- Chống bấm GỬI TRÙNG
    local calls_before_dup = fake_http.call_count
    inst._ai_sending = true
    inst:doGenerate(fake_cfg, fake_prompt, "X", nil, 1)
    check_eq("D: đang gửi → KHÔNG gọi API lần nữa (chống gửi trùng)",
        fake_http.call_count, calls_before_dup)
    inst._ai_sending = false
    check("D: cờ gửi đã được reset sau khi xong", inst._ai_sending == false)
end

--------------------------------------------------------------------------------
-- 7e. Phase C — SỔ TAY AI (.md theo sách): gọi THẬT với thư mục tạm
--     (stub lfs mô phỏng hành vi thật; util.replaceAllInvalidChars stub ở 7d)
--------------------------------------------------------------------------------
package.preload["libs/libkoreader-lfs"] = function()
    local M = {}
    local function is_dir(p)
        return os.execute('[ -d "' .. tostring(p) .. '" ]') == 0
    end
    function M.attributes(p, field)
        if is_dir(p) then
            return field == "mode" and "directory" or nil
        end
        if os.execute('[ -f "' .. tostring(p) .. '" ]') == 0 then
            return field == "mode" and "file" or nil
        end
        return nil
    end
    function M.mkdir(p)
        os.execute('mkdir -p "' .. tostring(p) .. '" >/dev/null 2>&1')
        return is_dir(p)
    end
    -- MÔ PHỎNG lfs.dir thật: trả (iterator, dir_obj) — dùng được với
    -- `for file in lfs.dir(path) do` (generic for lấy f=iter, s=dir_obj)
    function M.dir(path)
        local files = {}
        local p = io.popen('ls -1 "' .. tostring(path) .. '" 2>/dev/null')
        if p then
            for line in p:lines() do
                files[#files + 1] = line
            end
            p:close()
        end
        local i = 0
        return function()
            i = i + 1
            local f = files[i]
            if f == nil then
                return nil
            end
            if f == "." or f == ".." then
                i = i + 1
                f = files[i]
            end
            return f
        end, true
    end
    return M
end

local function nb_read(p)
    local f = io.open(p, "r")
    if not f then return nil end
    local c = f:read("*a")
    f:close()
    return c
end
local function nb_count(s, needle)
    local n, i = 0, 1
    if type(s) ~= "string" then return 0 end
    while true do
        local p = s:find(needle, i, true)
        if not p then break end
        n = n + 1
        i = p + 1
    end
    return n
end

local NB = "/tmp/opencode/notebook_test"
os.execute('rm -rf "' .. NB .. '" && mkdir -p "' .. NB .. '"')
local NB_DIR = NB .. "/ai-notes"
-- stub util.replaceAllInvalidChars thay "/" → "_" : "Sách Hay / Tập 1" → "Sách Hay _ Tập 1"
local BOOK1 = "Sách Hay / Tập 1"
local PATH1 = NB_DIR .. "/Sách Hay _ Tập 1.md"

-- (a) lần đầu: tạo file + header + heading + nội dung
local ok1, res1 = AIActions.saveToNotebook{
    data_dir = NB, book_title = BOOK1,
    heading = "AI: Tóm tắt", content = "[AI · AI: Tóm tắt]\n\nNỘI DUNG TÓM TẮT",
    now = "10:00",
}
check("notebook: lần đầu lưu thành công", ok1 == true, tostring(res1))
check_eq("notebook: đường dẫn ổn định theo tên sách", res1, PATH1)
local c1 = nb_read(PATH1)
check("notebook: có header '# <tên sách>'",
    c1 ~= nil and c1:find("# " .. BOOK1, 1, true) ~= nil)
check("notebook: có heading '## 10:00 · AI: Tóm tắt'",
    c1 ~= nil and c1:find("## 10:00 · AI: Tóm tắt", 1, true) ~= nil)
check("notebook: có nội dung + tiền tố [AI · …]",
    c1 ~= nil and c1:find("NỘI DUNG TÓM TẮT", 1, true) ~= nil
    and c1:find("[AI · AI: Tóm tắt]", 1, true) ~= nil)

-- (b) lần 2 cùng sách → CÙNG file, APPEND (header không bị lặp)
local ok2, res2 = AIActions.saveToNotebook{
    data_dir = NB, book_title = BOOK1,
    heading = "AI: Giải thích", content = "NỘI DUNG GIẢI THÍCH", now = "11:00",
}
check("notebook: lần 2 vẫn thành công", ok2 == true, tostring(res2))
check_eq("notebook: lần 2 → CÙNG file (ổn định)", res2, PATH1)
local c2 = nb_read(PATH1)
check_eq("notebook: KHÔNG lặp header khi append", nb_count(c2, "# " .. BOOK1), 1)
check("notebook: 2 entry cùng file", nb_count(c2, "## ") == 2, nb_count(c2, "## "))

-- (c) sách KHÁC nhưng trùng tên SAU làm sạch → hậu tố -2 (không gộp nhầm)
local BOOK2 = "Sách Hay _ Tập 1"   -- sau clean = "Sách Hay _ Tập 1" (giống base của BOOK1)
local ok3, res3 = AIActions.saveToNotebook{
    data_dir = NB, book_title = BOOK2,
    heading = "AI: Hỏi đáp", content = "SÁCH THỨ HAI", now = "12:00",
}
check("notebook: sách trùng tên sau clean vẫn lưu", ok3 == true, tostring(res3))
check_eq("notebook: tách sang file -2 (không gộp nhầm)",
    res3, NB_DIR .. "/Sách Hay _ Tập 1-2.md")
local c3 = nb_read(res3)
check("notebook: file -2 header đúng sách thứ 2",
    c3 ~= nil and c3:find("# " .. BOOK2, 1, true) ~= nil)
check("notebook: file -2 KHÔNG chứa dữ liệu sách 1",
    c3 ~= nil and c3:find("NỘI DUNG TÓM TẮT", 1, true) == nil)
-- gọi lại sách 2 → vẫn ra file -2 (ổn định)
local ok3b, res3b = AIActions.saveToNotebook{
    data_dir = NB, book_title = BOOK2, heading = "X", content = "LẦN NỮA", now = "13:00",
}
check_eq("notebook: sách 2 gọi lại → vẫn -2 (ổn định)", res3b, NB_DIR .. "/Sách Hay _ Tập 1-2.md")

-- (d) tên sách rỗng → fallback ổn định
local ok4, res4 = AIActions.saveToNotebook{
    data_dir = NB, book_title = "   ", heading = "Y", content = "KHONG TEN", now = "14:00",
}
check("notebook: sách rỗng vẫn lưu được", ok4 == true, tostring(res4))
check("notebook: sách rỗng → file khong-ten",
    res4 ~= nil and res4:find("khong-ten.md", 1, true) ~= nil)
check("notebook: header sách rỗng hiển thị '(không tên)'",
    nb_read(res4) ~= nil and nb_read(res4):find("# (không tên)", 1, true) ~= nil)

-- (e) LỖI GHI → PHẢI báo fail (không được nói "đã lưu")
local afile = NB .. "/not_a_dir"
do local f = io.open(afile, "w") f:write("x") f:close() end
local ok5, err5 = AIActions.saveToNotebook{
    data_dir = afile, book_title = "Z", heading = "Y", content = "AB",
}
check_eq("notebook: data_dir là FILE → mkdir fail → báo lỗi", ok5, false)
check_eq("notebook: mã lỗi mkdir_failed", err5, "mkdir_failed")

-- validate cơ bản
local oka, erra = AIActions.saveToNotebook{ data_dir = NB, content = "" }
check_eq("notebook: content rỗng → no_text", erra, "no_text")
local okb, errb = AIActions.saveToNotebook{ content = "X" }
check_eq("notebook: thiếu data_dir → no_dir", errb, "no_dir")

-- source: main dùng Sổ tay AI THẬT + không báo lưu khi lỗi
check("main: mục 'Sổ tay AI' THẬT (không còn '(bản sau)')",
    main_src:find('_("Sổ tay AI")', 1, true) ~= nil
    and main_src:find("Sổ tay AI (bản sau)", 1, true) == nil)
check("main: chỉ báo 'Đã lưu' khi ok (else → ACTION_ERRORS)",
    main_src:find('T(_("Đã lưu vào Sổ tay AI', 1, true) ~= nil
    and main_src:find("ACTION_ERRORS[err]", 1, true) ~= nil)

--------------------------------------------------------------------------------
-- 7f. FLASHCARD ĐÃ GỠ (2026-11-13) — guard chống tái xuất hiện
--------------------------------------------------------------------------------
local function _no_flashcard_tests()
    local f = io.open(PLUGIN_DIR .. "/flashcard.lua", "rb")
    check("no-flashcard: không còn file flashcard.lua", f == nil)
    if f then f:close() end

    check("no-flashcard: main.lua không require flashcard",
        main_src:find('require("flashcard")', 1, true) == nil)
    check("no-flashcard: không còn nút/menu Tạo–Ôn flashcard",
        main_src:find('_("Tạo flashcard")', 1, true) == nil
        and main_src:find('_("Ôn flashcard")', 1, true) == nil)
    check("no-flashcard: không còn mã lỗi chỉ flashcard dùng",
        main_src:find("too_many_cards", 1, true) == nil
        and main_src:find("wrong_schema", 1, true) == nil
        and main_src:find("no_passage", 1, true) == nil)

    for _, script in ipairs({ "stage-apk.sh", "push.sh" }) do
        local sf = io.open(script, "rb")
        local src = sf and sf:read("*a") or ""
        if sf then sf:close() end
        if script == "push.sh" then
            -- push.sh còn nhắc flashcard.lua ở lệnh rm dọn máy — chỉ cấm ĐẨY file
            check("no-flashcard: push.sh không push flashcard.lua",
                src:find("ai_window.lua flashcard.lua", 1, true) == nil)
        else
            check("no-flashcard: " .. script .. " không còn flashcard.lua",
                src:find("flashcard.lua", 1, true) == nil)
        end
    end
end
_no_flashcard_tests()

--------------------------------------------------------------------------------
-- 8. ai_config: ghi / đọc / backup
--------------------------------------------------------------------------------

local test_dir = "/tmp/opencode/ai_config_test"
os.execute("rm -rf " .. test_dir)
os.execute("mkdir -p " .. test_dir)
AIConfig.path = test_dir .. "/settings.lua"
AIConfig.reset()

check_eq("config: file chưa tồn tại thì load được mặc định", AIConfig.load().api_key, "")
AIConfig.reset()
local defaults = AIConfig.load()
check_eq("config: model mặc định free", defaults.model, "gemini-3.5-flash-lite")
check_eq("config: max_output_tokens mặc định", defaults.max_output_tokens, 2048)
check_eq("config: thinking_level mặc định", defaults.thinking_level, "minimal")
AIConfig.reset()

local cfg = { api_key = "AIzaOLD_KEY", model = "gemini-3.6-flash", max_output_tokens = 512, thinking_level = "low" }
local saved, where = AIConfig.save(cfg)
check("config: save thành công", saved == true, where)
local f = io.open(AIConfig.path, "r")
local written = f and f:read("*a") or ""
if f then f:close() end
check("config: file chứa key", written:find('api_key = "AIzaOLD_KEY"', 1, true) ~= nil)
check("config: file chứa model", written:find('model = "gemini-3.6-flash"', 1, true) ~= nil)
check("config: file chứa số (không bị thành chuỗi)", written:find("max_output_tokens = 512,", 1, true) ~= nil)

AIConfig.reset()
local loaded = AIConfig.load()
check_eq("config: đọc lại key", loaded.api_key, "AIzaOLD_KEY")
check_eq("config: đọc lại số", loaded.max_output_tokens, 512)

-- ghi lần 2 → bản cũ phải được backup theo ngày
local saved2 = AIConfig.save({ api_key = "AIzaNEW_KEY", model = "gemini-3.6-flash", max_output_tokens = 1024 })
check("config: save lần 2", saved2 == true)
local bak = AIConfig.path .. ".bak-" .. os.date("%Y%m%d")
local fb = io.open(bak, "r")
local bak_content = fb and fb:read("*a") or ""
if fb then fb:close() end
check("config: có file backup theo ngày", fb ~= nil and bak_content:find("AIzaOLD_KEY", 1, true) ~= nil)

AIConfig.reset()
check_eq("config: đọc key mới", AIConfig.load().api_key, "AIzaNEW_KEY")

-- file cấu hình hỏng → vẫn load được mặc định
local fh = io.open(AIConfig.path, "w")
fh:write("return { này là file hỏng !!!")
fh:close()
AIConfig.reset()
local recovered = AIConfig.load()
check("config: file hỏng → dùng mặc định",
    recovered.api_key == "" and recovered.model == "gemini-3.5-flash-lite")

--------------------------------------------------------------------------------
-- 9. ai_user_prompts: prompt cá nhân
--------------------------------------------------------------------------------

AIUserPrompts.path = test_dir .. "/prompts_user.lua"
AIUserPrompts.reset()

-- parse_input
local t1, x1 = AIUserPrompts.parse_input("Tiêu đề\nNội dung lệnh ở đây")
check_eq("parse: title", t1, "Tiêu đề")
check_eq("parse: text", x1, "Nội dung lệnh ở đây")
local t2, x2 = AIUserPrompts.parse_input("  Tiêu đề  \n  Nội dung  \n")
check_eq("parse: trim title", t2, "Tiêu đề")
check_eq("parse: trim text", x2, "Nội dung")
local t3, x3 = AIUserPrompts.parse_input("Chỉ có tiêu đề")
check_eq("parse: chỉ1 dòng → title", t3, "Chỉ có tiêu đề")
check("parse: chỉ1 dòng → thiếu text", x3 == nil)
local t4, x4 = AIUserPrompts.parse_input("   \n  \n")
check("parse: rỗng → nil", t4 == nil and x4 == nil)
local t5, x5 = AIUserPrompts.parse_input(nil)
check("parse: nil → nil", t5 == nil and x5 == nil)
-- xuống dòng Windows
local t6, x6 = AIUserPrompts.parse_input("Tiêu đề\r\nNội dung")
check_eq("parse: CRLF → title", t6, "Tiêu đề")
check_eq("parse: CRLF → text", x6, "Nội dung")

-- danh sách rỗng khi chưa có file
check_eq("user: chưa có file → danh sách rỗng", #AIUserPrompts.load(), 0)

-- lỗi validate
local aok, aerr = AIUserPrompts.add("Chỉ tiêu đề")
check_eq("user: thiếu nội dung → no_text", aerr, "no_text")
aok, aerr = AIUserPrompts.add("")
check_eq("user: input rỗng → no_title", aerr, "no_title")
aok, aerr = AIUserPrompts.add("\nNội dung không tiêu đề")
check_eq("user: chỉ1 dòng nội dung → no_text", aerr, "no_text")
aok, aerr = AIUserPrompts.add("Tiêu đề\n" .. ("x"):rep(AIUserPrompts.MAX_TEXT_CHARS + 1))
check_eq("user: quá dài → too_long", aerr, "too_long")

-- thêm hợp lệ
aok, aerr = AIUserPrompts.add("Dịch sang Anh\nDịch đoạn văn: {text}")
check("user: add thành công", aok == true, aerr)
aok, aerr = AIUserPrompts.add("Tóm tắt nhanh\nTóm tắt: {text}")
check("user: add thứ 2", aok == true, aerr)
local list = AIUserPrompts.load()
check_eq("user: số prompt", #list, 2)
check_eq("user: title đúng", list[1].title, "Dịch sang Anh")
check_eq("user: id đúng", list[1].id, "u1")
check_eq("user: id thứ 2", list[2].id, "u2")

-- file ghi ra đọc lại được (roundtrip)
AIUserPrompts.reset()
local reloaded = AIUserPrompts.load()
check_eq("user: roundtrip số lượng", #reloaded, 2)
check_eq("user: roundtrip title", reloaded[1].title, "Dịch sang Anh")
check_eq("user: roundtrip text (có xuống dòng/placeholder)",
    reloaded[1].text, "Dịch đoạn văn: {text}")

-- get / update / remove
check("user: get theo id", AIUserPrompts.get("u2") ~= nil and AIUserPrompts.get("u2").title == "Tóm tắt nhanh")
local uok, uerr = AIUserPrompts.update("u9", "a\nb")
check_eq("user: update id không tồn tại → not_found", uerr, "not_found")
uok, uerr = AIUserPrompts.update("u1", "Dịch sang Pháp\nDịch: {text}")
check("user: update thành công", uok == true, uerr)
check_eq("user: update xong title", AIUserPrompts.get("u1").title, "Dịch sang Pháp")
local rok, rerr = AIUserPrompts.remove("u1")
check("user: remove thành công", rok == true, rerr)
check_eq("user: sau remove còn1", #AIUserPrompts.load(), 1)
rok, rerr = AIUserPrompts.remove("u1")
check_eq("user: remove lần 2 → not_found", rerr, "not_found")

-- backup khi ghi đè
local ubak = AIUserPrompts.path .. ".bak-" .. os.date("%Y%m%d")
local fub = io.open(ubak, "r")
local ubak_content = fub and fub:read("*a") or ""
if fub then fub:close() end
check("user: có backup theo ngày", fub ~= nil and ubak_content:find("Dịch sang Pháp", 1, true) ~= nil)

-- giới hạn 8 prompt (bắt đầu từ file trống)
os.remove(AIUserPrompts.path)
AIUserPrompts.reset()
for _ = 1, 8 do
    local ok_add = AIUserPrompts.add("Tiêu đề tạm\nNội dung tạm")
    if not ok_add then
        break
    end
end
check_eq("user: đã có 8 prompt", #AIUserPrompts.load(), 8)
aok, aerr = AIUserPrompts.add("Thử thêm\nNội dung")
check_eq("user: vượt giới hạn → limit", aerr, "limit")

-- file hỏng → danh sách rỗng, không crash
local fbad = io.open(AIUserPrompts.path, "w")
fbad:write("return { hỏng !!!")
fbad:close()
AIUserPrompts.reset()
check_eq("user: file hỏng → danh sách rỗng", #AIUserPrompts.load(), 0)

--------------------------------------------------------------------------------
-- 10. Tóm tắt
--------------------------------------------------------------------------------

print(string.format("\nMY_AI_VERIFY: passed=%d failed=%d", passed, failed))
if failed > 0 then
    os.exit(1)
end
print("MY_AI_VERIFY_OK")
