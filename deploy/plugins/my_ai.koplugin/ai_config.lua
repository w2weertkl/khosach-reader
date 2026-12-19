--[[--
Đọc/ghi file cấu hình `settings.lua` của plugin my_ai.

File nằm ngay trong thư mục plugin (tách khỏi mã nguồn như Giai đoạn 5 của kế
hoạch), chứa API key riêng của máy này → KHÔNG được push lên git (đã gitignore).

Đọc: pcall(dofile) — hỏng/hiện không phải table thì dùng mặc định.
Ghi: luôn tạo backup `settings.lua.bak-YYYYMMDD` trước khi ghi đè.

@module my_ai.ai_config
--]]

local AIConfig = {}

local logger = require("logger")

-- Thư mục chứa file này (= thư mục plugin) — tự cập nhật nếu đổi tên thư mục.
local function script_dir()
    local source = debug.getinfo(1, "S").source
    return (source:match("^@(.*)/[^/]+$")) or "."
end

AIConfig.dir = script_dir()
AIConfig.path = AIConfig.dir .. "/settings.lua"

AIConfig.defaults = {
    api_key = "",
    -- gemini-2.0-flash đã bị Google shutdown 01/06/2026.
    -- gemini-3.5-flash-lite: free "Free of charge", Google khuyên dùng cho
    -- project mới, hạn mức free cao hơn series Flash (11/2026).
    model = "gemini-3.5-flash-lite",
    -- bao gồm cả token suy luận → để dư để tránh trả lời bị cắt (MAX_TOKENS)
    max_output_tokens = 2048,
    -- chỉ dùng cho series 3.x; series 2.x tự dùng thinkingBudget=0 (xem ai.lua)
    thinking_level = "minimal",
}

local function read_file(path)
    local f = io.open(path, "r")
    if not f then
        return nil
    end
    local content = f:read("*a")
    f:close()
    return content
end

local function write_file(path, content)
    local f, err = io.open(path, "w")
    if not f then
        return false, err
    end
    f:write(content)
    f:close()
    return true
end

local function serialize(cfg)
    local lines = {
        "-- Cấu hình plugin AI (my_ai) — file này chứa API key.",
        "-- Chỉ nằm trên máy, không push lên git. Plugin ghi lại sẽ backup theo ngày.",
        "return {",
    }
    local keys = {}
    for k in pairs(cfg) do
        table.insert(keys, k)
    end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local v = cfg[k]
        local t = type(v)
        if t == "number" or t == "boolean" then
            table.insert(lines, string.format("    %s = %s,", k, tostring(v)))
        elseif t == "string" then
            table.insert(lines, string.format("    %s = %q,", k, v))
        end
        -- table/function không lưu (không có cấu hình nào cần)
    end
    table.insert(lines, "}")
    table.insert(lines, "")
    return table.concat(lines, "\n")
end

--- Đọc cấu hình (có cache).
-- @treturn table
function AIConfig.load()
    if AIConfig._cache then
        return AIConfig._cache
    end
    local cfg = {}
    local content = read_file(AIConfig.path)
    if content then
        local ok, res = pcall(dofile, AIConfig.path)
        if ok and type(res) == "table" then
            cfg = res
        else
            logger.warn("my_ai: settings file unreadable, using defaults:", tostring(res))
        end
    end
    for k, v in pairs(AIConfig.defaults) do
        if cfg[k] == nil then
            cfg[k] = v
        end
    end
    AIConfig._cache = cfg
    return cfg
end

--- Ghi cấu hình ra file (backup bản cũ theo ngày trước khi ghi đè).
-- @table cfg
-- @treturn boolean đã ghi được không
-- @treturn string đường dẫn file (hoặc lỗi)
function AIConfig.save(cfg)
    AIConfig._cache = cfg
    local content = serialize(cfg)

    local old = read_file(AIConfig.path)
    if old and old ~= content then
        local bak = AIConfig.path .. ".bak-" .. os.date("%Y%m%d")
        local ok_bak, err_bak = write_file(bak, old)
        if not ok_bak then
            logger.warn("my_ai: cannot write backup", bak, tostring(err_bak))
        end
    end

    local ok, err = write_file(AIConfig.path, content)
    if not ok then
        logger.err("my_ai: cannot write settings", AIConfig.path, tostring(err))
        return false, AIConfig.path .. " (" .. tostring(err) .. ")"
    end
    logger.dbg("my_ai: settings saved", AIConfig.path)
    return true, AIConfig.path
end

--- Bỏ cache — dùng khi test hoặc khi file đổi ngoài app.
function AIConfig.reset()
    AIConfig._cache = nil
end

return AIConfig
