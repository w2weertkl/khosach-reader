--[[--
Prompt cá nhân của người dùng — lưu trong `prompts_user.lua` (cùng thư mục
plugin). Tách khỏi settings.lua vì file này KHÔNG chứa API key và người dùng
có thể sửa tay bằng Text Editor của KOReader.

Quy ước1 mục: { id, title, text }
- title: dòng đầu tiên người dùng nhập → hiện trong menu "AI: Prompt khác…"
- text: nội dung lệnh, chạy chung với system instruction mặc định;
  có {text} thì thay tại chỗ, không có thì app tự nối đoạn văn vào cuối.

App tự ghi file này (serialize bằng %q, người dùng không phải escape).
Không push đè khi update (xem push.sh) — đã gitignore.

@module my_ai.ai_user_prompts
--]]

local AIUserPrompts = {}

local logger = require("logger")

AIUserPrompts.MAX = 8 -- số prompt tối đa (menu e-ink không nên dài)
AIUserPrompts.MAX_TEXT_CHARS = 4000 -- nội dung tối đa mỗi prompt

-- Thư mục chứa file này (= thư mục plugin)
local function script_dir()
    local source = debug.getinfo(1, "S").source
    return (source:match("^@(.*)/[^/]+$")) or "."
end

AIUserPrompts.path = script_dir() .. "/prompts_user.lua"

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

local function serialize(list)
    local lines = {
        "-- Prompt cá nhân của plugin AI (my_ai) — app tự ghi file này.",
        "-- Sửa tay được (Text Editor của KOReader); hỏng thì app dùng danh sách rỗng.",
        "-- Không push lên git, không đè khi update app.",
        "return {",
    }
    for _, p in ipairs(list) do
        table.insert(lines, "    {")
        table.insert(lines, string.format("        id = %q,", p.id))
        table.insert(lines, string.format("        title = %q,", p.title))
        table.insert(lines, string.format("        text = %q,", p.text))
        table.insert(lines, "    },")
    end
    table.insert(lines, "}")
    table.insert(lines, "")
    return table.concat(lines, "\n")
end

--- Đọc danh sách prompt (có cache). File thiếu/hỏng → danh sách rỗng, không crash.
-- @treturn table array của { id, title, text }
function AIUserPrompts.load()
    if AIUserPrompts._cache then
        return AIUserPrompts._cache
    end
    local list = {}
    local ok, res = pcall(dofile, AIUserPrompts.path)
    if ok and type(res) == "table" then
        for i, item in ipairs(res) do
            if type(item) == "table"
                    and type(item.title) == "string" and item.title ~= ""
                    and type(item.text) == "string" and item.text ~= "" then
                table.insert(list, {
                    id = type(item.id) == "string" and item.id or ("u" .. i),
                    title = item.title,
                    text = item.text,
                })
            end
        end
    elseif not ok then
        logger.warn("my_ai: prompts_user unreadable, starting empty:", tostring(res))
    end
    AIUserPrompts._cache = list
    return list
end

--- Ghi toàn bộ danh sách ra file (backup bản cũ theo ngày trước khi ghi đè).
-- @treturn boolean
-- @treturn string đường dẫn hoặc lỗi
function AIUserPrompts.save(list)
    AIUserPrompts._cache = list
    local content = serialize(list)
    local old = read_file(AIUserPrompts.path)
    if old and old ~= content then
        local bak = AIUserPrompts.path .. ".bak-" .. os.date("%Y%m%d")
        local ok_bak, err_bak = write_file(bak, old)
        if not ok_bak then
            logger.warn("my_ai: cannot backup prompts_user", tostring(err_bak))
        end
    end
    local ok, err = write_file(AIUserPrompts.path, content)
    if not ok then
        logger.err("my_ai: cannot write prompts_user", AIUserPrompts.path, tostring(err))
        return false, AIUserPrompts.path .. " (" .. tostring(err) .. ")"
    end
    logger.dbg("my_ai: prompts_user saved", AIUserPrompts.path)
    return true, AIUserPrompts.path
end

--- Tách nội dung hộp thoại thành (title, text).
-- Dòng đầu tiên = tiêu đề, các dòng sau = nội dung lệnh.
-- @treturn string|nil title (nil nếu rỗng)
-- @treturn string|nil text (nil nếu thiếu nội dung)
function AIUserPrompts.parse_input(raw)
    if type(raw) ~= "string" then
        return nil, nil
    end
    local s = raw:gsub("\r\n", "\n"):gsub("\r", "\n")
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then
        return nil, nil
    end
    local first_line, rest = s:match("^(.-)\n(.*)$")
    if first_line then
        first_line = first_line:gsub("^%s+", ""):gsub("%s+$", "")
        rest = rest:gsub("^%s+", ""):gsub("%s+$", "")
        if first_line == "" then
            return nil, nil
        end
        return first_line, rest
    end
    -- chỉ có1 dòng → coi là tiêu đề, thiếu nội dung
    return s, nil
end

local function find_index(list, id)
    for i, p in ipairs(list) do
        if p.id == id then
            return i
        end
    end
    return nil
end

local function next_id(list)
    local max_n = 0
    for _, p in ipairs(list) do
        local n = tonumber(tostring(p.id):match("^u(%d+)$"))
        if n and n > max_n then
            max_n = n
        end
    end
    return "u" .. (max_n + 1)
end

--- Thêm prompt mới.
-- @string raw nội dung hộp thoại (dòng 1 = tiêu đề)
-- @treturn boolean
-- @treturn string mã lỗi: "no_title" | "no_text" | "too_long" | "limit" | hoặc lỗi ghi file
function AIUserPrompts.add(raw)
    local list = AIUserPrompts.load()
    if #list >= AIUserPrompts.MAX then
        return false, "limit"
    end
    local title, text = AIUserPrompts.parse_input(raw)
    if not title then
        return false, "no_title"
    end
    if not text or text == "" then
        return false, "no_text"
    end
    if #text > AIUserPrompts.MAX_TEXT_CHARS then
        return false, "too_long"
    end
    table.insert(list, { id = next_id(list), title = title, text = text })
    return AIUserPrompts.save(list)
end

--- Sửa prompt theo id.
-- @treturn boolean
-- @treturn string mã lỗi như add, hoặc "not_found"
function AIUserPrompts.update(id, raw)
    local list = AIUserPrompts.load()
    local idx = find_index(list, id)
    if not idx then
        return false, "not_found"
    end
    local title, text = AIUserPrompts.parse_input(raw)
    if not title then
        return false, "no_title"
    end
    if not text or text == "" then
        return false, "no_text"
    end
    if #text > AIUserPrompts.MAX_TEXT_CHARS then
        return false, "too_long"
    end
    list[idx].title = title
    list[idx].text = text
    return AIUserPrompts.save(list)
end

--- Xoá prompt theo id.
-- @treturn boolean
-- @treturn string "not_found" nếu không có
function AIUserPrompts.remove(id)
    local list = AIUserPrompts.load()
    local idx = find_index(list, id)
    if not idx then
        return false, "not_found"
    end
    table.remove(list, idx)
    return AIUserPrompts.save(list)
end

--- Lấy1 prompt theo id.
-- @treturn table|nil
function AIUserPrompts.get(id)
    local list = AIUserPrompts.load()
    local idx = find_index(list, id)
    return idx and list[idx] or nil
end

--- Bỏ cache (test / khi file đổi ngoài app).
function AIUserPrompts.reset()
    AIUserPrompts._cache = nil
end

return AIUserPrompts
