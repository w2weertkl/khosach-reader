--[[--
Verify plugin syncbox (host, lua5.1) — không cần thiết bị, không cần mạng.

Bao phủ:
- util  : ensure_dir/write_atomic/backup_daily · uuid · basename an toàn · size/time ·
          json roundtrip · sha256 qua stub.
- api   : URL/header · timeout cặp set/reset · map lỗi 400/404/409/413/429/500/timeout ·
          retry 2 lần cho 5xx/mạng, KHÔNG retry 4xx · get_file kiểm size+sha.
- scan  : bỏ file tạm · cap file · book_md5 từ nội dung · fallback md5(basename) ·
          annotations rỗng bỏ · paging đúng · manifest tổng bytes.
- merge : ai-notes (dedupe, idempotent, CRLF, không mất local) · annotations (rolling/paging,
          newer thắng, union) · writenote (updated thắng, id local) · pagestrokes (hash,
          chuẩn hoá point, bỏ id) · pending stage/apply/cleanup.
- main  : menu (nhóm vlcplayer + 9 mục, badge số gói chưa xem) · subset scope ·
          summary_text · settings roundtrip (URL + tên máy + chu kỳ poll) ·
          onBookReady áp pending · apply_received (ai-notes ngay, sách → pending) ·
          device_token (sinh 64 hex, giữ nguyên) · ensure_registered ·
          hộp thư (mailbox → list, đánh dấu đã xem) · trang tổng (shelf, phân trang) ·
          poll tự kiểm tra (10') + hộp thoại "Có gói mới" chỉ báo 1 lần.
- ui    : scope dialog trả đúng scope · send_target_dialog (gửi máy / trang tổng) ·
          uuid_input_dialog (dán UUID) · title_note_dialog (tên sách bắt buộc) ·
          address_dialog (QR/Copy UUID) · list_dialog (hộp thư/kệ/sổ địa chỉ) ·
          preview hiện cảnh báo trang + Chấp nhận/Từ chối (hoặc Tải về/Đóng) ·
          settings 3 fields.
- an toàn: không sync settings.reader.lua/API key · mọi file dùng _() có require gettext ·
          không dùng `_` làm biến vòng lặp · đủ 7 file plugin ·
          DEFAULT_BASE_URL = production (synccbox).

Chạy:
  apk add lua5.1 lua-json4
  lua5.1 deploy/verify/verify-syncbox.lua
]]

local passed, failed = 0, 0
local function check(cond, name)
    if cond then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name) end
end

local function read_all(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local PLUGIN = "/w/plugins/syncbox.koplugin"
package.path = PLUGIN .. "/?.lua;/w/?.lua;" .. package.path

local ROOT = "/tmp/sbverify"
local book = ROOT .. "/books/A.epub"   -- hoist: F/H/I dùng chéo section
local md5_h = ("ab"):rep(16)          -- hoist: H sinh, I dùng
os.execute("rm -rf " .. ROOT)
os.execute("mkdir -p " .. ROOT .. "/data " .. ROOT .. "/settings")

-- json4 (alpine) dùng load() kiểu 5.2 → map sang loadstring cho lua5.1
if type(load) == "function" and type(loadstring) == "function" then
    load = loadstring
end

--------------------------------------------------------------------------------
-- Stubs
--------------------------------------------------------------------------------

-- ffi/sha2: hash giả lập nhưng deterministic + nhạy nội dung
local function fake_hash(s)
    local a, b = 2166136261, 5381
    for i = 1, #s do
        local c = s:byte(i)
        a = (a * 65599 + c) % 4294967296
        b = (b * 33 + c) % 4294967296
    end
    return string.format("%08x%08x", a, b)
end
package.preload["ffi/sha2"] = function()
    return {
        sha256 = function(s) return (fake_hash(s):rep(4)):sub(1, 64) end,
        md5 = function(s) return (fake_hash(s):rep(2)):sub(1, 32) end,
    }
end

-- lfs shim (alpine không có lua-filesystem)
local lfs_shim = {}
function lfs_shim.attributes(path, what)
    if type(path) ~= "string" then return nil end
    local isdir = os.execute('test -d "' .. path .. '"') == 0
    local isfile = os.execute('test -f "' .. path .. '"') == 0
    if what == "mode" then
        if isdir then return "directory" end
        if isfile then return "file" end
        return nil
    elseif what == "size" then
        if not isfile then return nil end
        local h = io.popen('wc -c < "' .. path .. '"')
        local n = tonumber(h:read("*l"))
        h:close()
        return n
    elseif what == "modification" then
        if not (isdir or isfile) then return nil end
        local h = io.popen('stat -c %Y "' .. path .. '" 2>/dev/null')
        local n = tonumber(h:read("*l"))
        h:close()
        return n
    end
    return nil
end
function lfs_shim.mkdir(path)
    return os.execute('mkdir "' .. path .. '"') == 0
end
function lfs_shim.dir(path)
    local h = io.popen('ls -a "' .. path .. '" 2>/dev/null')
    local names = {}
    if h then
        for line in h:lines() do names[#names + 1] = line end
        h:close()
    end
    local i = 0
    return function()
        i = i + 1
        return names[i]
    end
end
package.preload["libs/libkoreader-lfs"] = function() return lfs_shim end

package.preload["gettext"] = function()
    return function(s) return s end
end

-- random (core KOReader) — sinh UUID cho device_token
local RANDOM_N = 0
package.preload["random"] = function()
    return {
        uuid = function()
            RANDOM_N = RANDOM_N + 1
            local t = string.format("%08x-4%03x-8%03x-%04x-%012x",
                0x11111111 + RANDOM_N, RANDOM_N % 0xfff, RANDOM_N % 0xfff,
                RANDOM_N % 0xffff, 0x123456789abc + RANDOM_N)
            return t
        end,
    }
end

local LOG = {}
package.preload["logger"] = function()
    return {
        dbg = function() end,
        info = function(...) LOG[#LOG + 1] = table.concat({ ... }, " ") end,
        warn = function(...) LOG[#LOG + 1] = "WARN " .. table.concat({ ... }, " ") end,
        err = function() end,
    }
end

local DS_DATA = ROOT .. "/data"
local DS_SETTINGS = ROOT .. "/settings"
package.preload["datastorage"] = function()
    local D = {}
    function D:getDataDir() return DS_DATA end
    function D:getSettingsDir() return DS_SETTINGS end
    return D
end

-- core util (chỉ hàm partialMD5)
package.preload["util"] = function()
    return {
        partialMD5 = function(path)
            local f = io.open(tostring(path), "rb")
            if not f then return (fake_hash("file:" .. tostring(path)):rep(2)):sub(1, 32) end
            local data = f:read(4096) or ""
            f:close()
            return (fake_hash("file:" .. data):rep(2)):sub(1, 32)
        end,
    }
end

-- LuaSettings: cache trong bộ nhớ (đủ để test roundtrip)
local LS_CACHE = {}
package.preload["luasettings"] = function()
    local L = {}
    L.__index = L
    function L:open(path)
        LS_CACHE[path] = LS_CACHE[path] or {}
        return setmetatable({ file = path, data = LS_CACHE[path] }, L)
    end
    function L:readSetting(k) return self.data[k] end
    function L:saveSetting(k, v) self.data[k] = v end
    function L:flush() end
    return L
end

-- G_reader_settings (core KOReader) — cung cấp device_id cho syncbox v2
local GR_DATA = { device_id = "11111111-2222-4333-8444-555555555555" }
G_reader_settings = {
    readSetting = function(_, k) return GR_DATA[k] end,
    saveSetting = function(_, k, v) GR_DATA[k] = v end,
}

-- DocSettings: bảng theo đường dẫn sách
local DOCSETTINGS = {}
package.preload["docsettings"] = function()
    local D = {}
    function D:open(path)
        DOCSETTINGS[path] = DOCSETTINGS[path] or {}
        local data = DOCSETTINGS[path]
        return {
            readSetting = function(_, k) return data[k] end,
            saveSetting = function(_, k, v) data[k] = v end,
        }
    end
    return D
end

local HISTORY = { hist = {} }
package.preload["readhistory"] = function()
    return HISTORY
end

local CLIPBOARD = ""
package.preload["device"] = function()
    return {
        model = "BOOX Verify",
        input = {
            setClipboardText = function(t) CLIPBOARD = t end,
            getClipboardText = function() return CLIPBOARD end,
        },
    }
end

local SHOWN = {}
package.preload["ui/uimanager"] = function()
    local U = {}
    function U:show(w) SHOWN[#SHOWN + 1] = w end
    function U:close() end
    function U:scheduleIn(_, fn) U._scheduled = fn end
    function U:setDirty() end
    function U:forceRePaint() end
    function U:preventStandby() end
    function U:allowStandby() end
    return U
end

package.preload["ui/trapper"] = function()
    local T = { abort = false, last_info = nil }
    function T:wrap(fn) local ok, err = pcall(fn); if not ok then T.err = err end end
    function T:info(text) T.last_info = text; return not T.abort end
    function T:clear() end
    return T
end

package.preload["ui/network/manager"] = function()
    local N = {}
    function N:runWhenOnline(cb) cb() end
    function N:isOnline() return true end
    return N
end

package.preload["ui/event"] = function()
    local E = {}
    E.__index = E
    function E:new(name, ...)
        return { name = name, handler = "on" .. tostring(name), args = { ... } }
    end
    return E
end

-- OOP base
local function base_class()
    local B = {}
    B.__index = B
    function B:extend(o)
        o = o or {}
        o.__index = o
        o.extend = self.extend
        o.new = self.new
        setmetatable(o, { __index = self })
        return o
    end
    function B:new(o)
        o = o or {}
        setmetatable(o, { __index = self })
        return o
    end
    return B
end
package.preload["ui/widget/container/widgetcontainer"] = function() return base_class() end

local function widget_class()
    local W = base_class()
    return W
end

package.preload["ui/widget/confirmbox"] = function()
    local C = widget_class()
    function C:addWidget(w) self.widgets = self.widgets or {}; self.widgets[#self.widgets + 1] = w end
    function C:new(o)
        o = o or {}
        o.widgets = {}
        setmetatable(o, { __index = C })
        return o
    end
    return C
end

package.preload["ui/widget/checkbutton"] = function()
    local C = widget_class()
    function C:new(o) o = o or {}; setmetatable(o, { __index = C }); return o end
    return C
end

package.preload["ui/widget/inputdialog"] = function()
    local I = widget_class()
    function I:new(o)
        o = o or {}
        o.input = o.input or ""
        setmetatable(o, { __index = I })
        return o
    end
    function I:getInputText() return self.input end
    function I:setInputText(t) self.input = t end
    function I:onShowKeyboard() end
    return I
end

package.preload["ui/widget/buttondialog"] = function()
    local B = widget_class()
    function B:new(o) o = o or {}; setmetatable(o, { __index = B }); return o end
    return B
end

package.preload["ui/widget/multiinputdialog"] = function()
    local M = widget_class()
    function M:new(o)
        o = o or {}
        setmetatable(o, { __index = M })
        return o
    end
    function M:getFields()
        local out = {}
        for i = 1, #(self.fields or {}) do out[i] = (self.fields[i] and self.fields[i].text) or "" end
        return out
    end
    function M:onShowKeyboard() end
    return M
end

package.preload["ui/widget/qrmessage"] = function()
    local Q = widget_class()
    function Q:new(o) o = o or {}; setmetatable(o, { __index = Q }); return o end
    return Q
end

package.preload["ui/widget/infomessage"] = function()
    local I = widget_class()
    function I:new(o) o = o or {}; setmetatable(o, { __index = I }); return o end
    return I
end

package.preload["ui/widget/notification"] = function()
    local N = widget_class()
    function N:new(o) o = o or {}; setmetatable(o, { __index = N }); return o end
    return N
end

package.preload["ui/widget/textviewer"] = function()
    local T = widget_class()
    function T:new(o) o = o or {}; setmetatable(o, { __index = T }); return o end
    return T
end

-- socket / http / ltn12 / socketutil
local HTTP = { queue = {}, calls = {} }
package.preload["socket"] = function()
    local S = {}
    function S.skip(n, a, b, c, d) return b, c, d end
    function S.sleep() end
    return S
end

package.preload["ltn12"] = function()
    local L = { source = {}, sink = {} }
    function L.source.string(s) return function() return s end end
    function L.source.file(f)
        return function()
            local chunk = f:read(2048)
            if not chunk then f:close() end
            return chunk
        end
    end
    function L.sink.table(t)
        return function(chunk) if chunk then t[#t + 1] = chunk end end
    end
    function L.sink.file(f)
        return function(chunk)
            if chunk then f:write(chunk) else f:close() end
        end
    end
    return L
end

package.preload["socketutil"] = function()
    local U = { timeouts = {} }
    function U:set_timeout(block, total)
        U.timeouts[#U.timeouts + 1] = { block, total, "set" }
        U.current = { block, total }
    end
    function U:reset_timeout()
        U.timeouts[#U.timeouts + 1] = { 60, -1, "reset" }
    end
    function U.table_sink(t)
        return function(chunk) if chunk then t[#t + 1] = chunk end end
    end
    return U
end

package.preload["socket.http"] = function()
    local H = {}
    function H.request(req)
        HTTP.calls[#HTTP.calls + 1] = req
        -- capture body (đi qua ltn12 source) để verify kiểm nội dung JSON gửi lên
        if req.source then
            local pok, payload = pcall(req.source)
            if pok and type(payload) == "string" then req.payload = payload end
        end
        local r = table.remove(HTTP.queue, 1)
        if not r then return nil, "no_mock" end
        if r.network then return nil, r.network end
        if r.body and req.sink then
            req.sink(r.body)
            req.sink(nil)
        end
        return 1, r.code or 200, r.headers or {}, "HTTP"
    end
    return H
end

--------------------------------------------------------------------------------
-- Load modules
--------------------------------------------------------------------------------

local Util = require("sb_util")
local Api = require("api")
local Scan = require("scan")
local Merge = require("merge")
local UI = require("ui")
local Syncbox = require("main")

local UIManager = require("ui/uimanager")
local Trapper = require("ui/trapper")
local SocketUtil = require("socketutil")

local SHA = require("ffi/sha2")

--------------------------------------------------------------------------------
-- A. util
--------------------------------------------------------------------------------
do

local t1 = ROOT .. "/a/b/c"
check(Util.ensure_dir(t1) == true, "A1: ensure_dir tạo thư mục lồng nhau")
check(lfs_shim.attributes(t1, "mode") == "directory", "A2: thư mục tồn tại sau ensure_dir")
check(Util.ensure_dir(t1) == true, "A3: ensure_dir idempotent")

local f1 = t1 .. "/x.txt"
check(Util.write_atomic(f1, "hello\n") == true, "A4: write_atomic OK")
check(read_all(f1) == "hello\n", "A5: nội dung đúng sau write_atomic")
check(lfs_shim.attributes(f1 .. ".tmp", "mode") == nil, "A6: không còn file .tmp")

check(Util.backup_daily(f1) == true, "A7: backup_daily tạo bản backup")
local bak = f1 .. ".bak-" .. os.date("%Y%m%d")
check(read_all(bak) == "hello\n", "A8: backup đúng nội dung")
Util.write_atomic(f1, "changed")
Util.backup_daily(f1)
check(read_all(bak) == "hello\n", "A9: backup trong ngày KHÔNG ghi đè")

check(Util.uuid_valid("11111111-2222-4333-8444-555555555555") == true, "A10: UUID v4 hợp lệ")
check(Util.uuid_valid("11111111-2222-1333-8444-555555555555") == false, "A11: UUID version 1 bị từ chối")
check(Util.uuid_valid("11111111-2222-4333-c444-555555555555") == false, "A12: UUID variant sai bị từ chối")

check(Util.safe_basename("/a/b/sách.md") == "sách.md", "A13: basename bỏ đường dẫn")
check(Util.safe_basename("../..") == nil, "A14: basename chặn ..")

-- E6f: native_path trên host (không có bridge android) = trả nguyên, không raise.
check(Util.native_path("/sdcard/ebooks/sach.epub") == "/sdcard/ebooks/sach.epub",
    "A15: native_path passthrough khi không có bridge")
check(Util.native_path("") == "", "A16: native_path chuỗi rỗng")
check(Util.sha256_file(f1) ~= nil, "A17: sha256_file đọc file sandbox")
check(Util.safe_basename("a\\b.json") == "b.json", "A15: basename xử lý backslash")

check(Util.human_size(999) == "999 B", "A16: human_size B")
check(Util.human_size(2048) == "2 KB", "A17: human_size KB")
check(Util.human_size(3 * 1024 * 1024):find("MB") ~= nil, "A18: human_size MB")

check(Util.clean_text("  a\0b  ") == "ab", "A19: clean_text bỏ ký tự điều khiển")
check(Util.fmt_time(1700000000) ~= "", "A20: fmt_time trả chuỗi")

local enc = Util.json_encode({ a = 1, b = "x" })
local dec = Util.json_decode(enc or "")
check(enc ~= nil and dec and dec.a == 1 and dec.b == "x", "A21: json roundtrip")

check(Util.sha256("abc") == SHA.sha256("abc"), "A22: util.sha256 dùng ffi/sha2")
check(#(Util.sha256("abc") or "") == 64, "A23: sha256 64 hex")

-- v2: device_token
local tok = Util.new_token()
check(type(tok) == "string" and #tok == 64, "A24: new_token sinh 64 ký tự")
check(tok:match("^%x+$") ~= nil, "A25: new_token toàn hex")
check(Util.token_valid(tok) == true, "A26: token_valid chấp nhận token mới")
check(Util.token_valid(("a"):rep(63)) == false, "A27: token sai độ dài bị từ chối")
check(Util.token_valid(("z"):rep(64)) == false, "A28: token không phải hex bị từ chối")
check(Util.token_valid(nil) == false, "A29: token nil an toàn")
local tok2 = Util.new_token()
check(tok2 ~= tok, "A30: 2 lần sinh ra 2 token khác nhau")

-- luajson: null/undefined decode thành FUNCTION → strip_nulls phải đổi thành nil
local NULLFN = function() return NULLFN end
local dirty = { title = NULLFN, ok = "x", nested = { note = NULLFN, k = 1 }, list = { 1, NULLFN, 3 } }
local clean = Util.strip_nulls(dirty, 0)
check(clean.title == nil, "A31: strip_nulls bỏ null → nil (tầng 1)")
check(clean.nested.note == nil and clean.nested.k == 1, "A32: strip_nulls đệ quy")
check(clean.ok == "x", "A33: strip_nulls giữ giá trị thật")
check(Util.str(NULLFN) == "", "A34: Util.str(function) → ''")
check(Util.str("abc") == "abc", "A35: Util.str(string) → nguyên")
check(Util.str(nil) == "" and Util.str(123) == "", "A36: Util.str nil/số → ''")
local jd = Util.json_decode('{"title":null,"n":1}')
check(jd and jd.n == 1, "A37: json_decode vẫn đọc số")
check(jd and type(jd.title) ~= "function", "A38: json_decode không trả function cho null")

end -- A. util

--------------------------------------------------------------------------------
-- B. api
--------------------------------------------------------------------------------
do

local function api_with(queue)
    HTTP.queue = queue
    HTTP.calls = {}
    return Api.new{ base_url = "https://example.test/" }
end

-- B1: register gửi đúng method/path/body + header
HTTP.queue = { { code = 200, body = '{"ok":true}' } }
HTTP.calls = {}
local api = Api.new{ base_url = "https://example.test/" }
local ok, reg = api:register("11111111-2222-4333-8444-555555555555", "May A", ("a"):rep(64))
check(ok == true and reg and reg.ok == true, "B1: register trả ok")
check(HTTP.calls[1].url == "https://example.test/v1/register", "B2: register URL đúng")
check(HTTP.calls[1].method == "POST", "B3: register method POST")
check(HTTP.calls[1].headers["Content-Type"] == "application/json", "B4: register content-type JSON")
check(tonumber(HTTP.calls[1].headers["Content-Length"]) > 0, "B5: register content-length > 0")

-- B5b: send → /v1/send kèm to_device
HTTP.queue = { { code = 201, body = '{"id":"11111111-2222-4333-8444-555555555555","expires_at":123}' } }
HTTP.calls = {}
local s_ok, s_res = api:send("99999999-8888-4777-8666-555555555555", { v = 1, files = {} })
check(s_ok == true and s_res.id ~= nil, "B5c: send trả id")
check(HTTP.calls[1].url:find("/v1/send", 1, true) ~= nil, "B5d: send URL /v1/send")
check(HTTP.calls[1].payload:find("99999999-8888-4777-8666-555555555555", 1, true) ~= nil,
    "B5e: send body chứa to_device")

-- B5f: publish → /v1/publish kèm title
HTTP.queue = { { code = 201, body = '{"id":"11111111-2222-4333-8444-555555555555","expires_at":123}' } }
HTTP.calls = {}
local p_ok = api:publish("Sách A", "ghichu", { v = 1, files = {} })
check(p_ok == true, "B5g: publish trả id")
check(HTTP.calls[1].url:find("/v1/publish", 1, true) ~= nil, "B5h: publish URL")
check(HTTP.calls[1].payload:find('"title"', 1, true) ~= nil, "B5i: publish body có title")

-- B5j: mailbox → GET có device + token
HTTP.queue = { { code = 200, body = '{"items":[],"count":0}' } }
HTTP.calls = {}
local m_ok, m_res = api:mailbox("11111111-2222-4333-8444-555555555555", ("b"):rep(64))
check(m_ok == true and m_res.count == 0, "B5k: mailbox trả count")
check(HTTP.calls[1].method == "GET", "B5l: mailbox method GET")
check(HTTP.calls[1].url:find("/v1/mailbox?device=11111111-2222-4333-8444-555555555555", 1, true) ~= nil,
    "B5m: mailbox URL có device")
check(HTTP.calls[1].url:find("token=" .. ("b"):rep(64), 1, true) ~= nil, "B5n: mailbox URL có token")

-- B5o: shelf → GET offset
HTTP.queue = { { code = 200, body = '{"items":[],"count":0,"next_offset":null}' } }
HTTP.calls = {}
local sh_ok, sh_res = api:shelf(20)
check(sh_ok == true and sh_res.next_offset == nil, "B5p: shelf trả next_offset null")
check(HTTP.calls[1].url:find("/v1/shelf?offset=20", 1, true) ~= nil, "B5q: shelf URL offset")

-- B5r: ack kèm token
HTTP.queue = { { code = 200, body = '{"ok":true,"action":"accept"}' } }
HTTP.calls = {}
local a_ok = api:ack("11111111-2222-4333-8444-555555555555", "accept",
    "99999999-8888-4777-8666-555555555555", ("c"):rep(64))
check(a_ok == true, "B5s: ack OK")
check(HTTP.calls[1].url:find("/v1/pkg/11111111-2222-4333-8444-555555555555/ack", 1, true) ~= nil,
    "B5t: ack URL /pkg/{id}/ack")
check(HTTP.calls[1].payload:find("token", 1, true) ~= nil, "B5u: ack body có token")

-- timeout set/reset
local nbefore = #SocketUtil.timeouts
HTTP.queue = { { code = 200, body = '{"ok":true}' } }
api:health()
local pair_ok = false
for i = nbefore + 1, #SocketUtil.timeouts - 1 do
    if SocketUtil.timeouts[i][3] == "set" and SocketUtil.timeouts[i + 1][3] == "reset" then
        pair_ok = true
    end
end
check(pair_ok, "B6: set_timeout luôn đi kèm reset_timeout")

-- map lỗi
local function err_of(code, body)
    HTTP.queue = { { code = code, body = body or "{}" } }
    local a = Api.new{ base_url = "https://x.test" }
    local okk, e = a:health()
    return okk, e
end
local _, e404 = err_of(404, '{"error":"gone","reason":"expired"}')
check(e404 and e404.kind == "gone" and e404.reason == "expired", "B7: 404 → gone + reason")
local _, e413 = err_of(413)
check(e413 and e413.kind == "too_large", "B8: 413 → too_large")
local _, e429 = err_of(429)
check(e429 and e429.kind == "rate_limited", "B9: 429 → rate_limited")
local _, e409 = err_of(409, '{"error":"incomplete"}')
check(e409 and e409.kind == "conflict" and e409.code == "incomplete", "B10: 409 → conflict + code")
local _, e400 = err_of(400)
check(e400 and e400.kind == "invalid", "B11: 400 → invalid")
local _, e403 = err_of(403, '{"error":"forbidden","reason":"forbidden"}')
check(e403 and e403.kind == "forbidden" and e403.reason == "forbidden", "B11b: 403 → forbidden + reason")

-- retry: 500 hai lần rồi 200
HTTP.queue = { { code = 500 }, { code = 500 }, { code = 200, body = '{"ok":true}' } }
HTTP.calls = {}
local a3 = Api.new{ base_url = "https://x.test" }
local okr = a3:health()
check(okr == true, "B12: retry 5xx tới khi thành công")
check(#HTTP.calls == 3, "B13: retry đúng 3 lần")

-- không retry 4xx
HTTP.queue = { { code = 404, body = "{}" }, { code = 200, body = "{}" } }
HTTP.calls = {}
local a4 = Api.new{ base_url = "https://x.test" }
local ok4, e4 = a4:health()
check(ok4 == nil and e4.kind == "gone", "B14: không retry 4xx")
check(#HTTP.calls == 1, "B15: 4xx chỉ gọi 1 lần")

-- network error → retry rồi trả network
HTTP.queue = { { network = "timeout" }, { network = "timeout" }, { network = "timeout" } }
HTTP.calls = {}
local a5 = Api.new{ base_url = "https://x.test" }
local ok5, e5 = a5:health()
check(ok5 == nil and e5.kind == "network", "B16: lỗi mạng → kind network")
check(#HTTP.calls == 3, "B17: lỗi mạng retry 3 lần")

-- get_file kiểm sha
local dest = ROOT .. "/dl.bin"
HTTP.queue = { { code = 200, body = "abc" } }
local a6 = Api.new{ base_url = "https://x.test" }
local expected = SHA.sha256("abc")
local gok = a6:get_file("id", 1, dest, 3, expected)
check(gok == true and read_all(dest) == "abc", "B18: get_file tải đúng")

HTTP.queue = { { code = 200, body = "abc" } }
local a7 = Api.new{ base_url = "https://x.test" }
local gok2, gerr = a7:get_file("id", 1, dest, 3, ("0"):rep(64))
check(gok2 == nil and gerr.kind == "protocol", "B19: get_file phát hiện sha sai")
check(lfs_shim.attributes(dest, "mode") == nil, "B20: file tải sai bị xoá")

-- put_file gửi header sha + content-length
HTTP.queue = { { code = 204 } }
local up = ROOT .. "/up.bin"
Util.write_atomic(up, "abcd")
HTTP.calls = {}
local a8 = Api.new{ base_url = "https://x.test" }
a8:put_file("11111111-2222-4333-8444-555555555555", 2, up, SHA.sha256("abcd"), 4)
check(HTTP.calls[1].method == "PUT", "B21: put_file method PUT")
check(HTTP.calls[1].url:find("/v1/pkg/11111111%-2222%-4333%-8444%-555555555555/f/2") ~= nil, "B22: put_file URL index")
check(HTTP.calls[1].headers["X-Sha256"] == SHA.sha256("abcd"), "B23: put_file gửi X-Sha256")
check(HTTP.calls[1].headers["Content-Length"] == "4", "B24: put_file content-length")

end -- B. api

--------------------------------------------------------------------------------
-- C. scan
--------------------------------------------------------------------------------
do

-- chuẩn bị dữ liệu
local ai_dir = DS_DATA .. "/ai-notes"
Util.ensure_dir(ai_dir)
Util.write_atomic(ai_dir .. "/Sách A.md", "# Sách A\n\n## 10:00 · Tóm tắt\n\nnội dung\n")
Util.write_atomic(ai_dir .. "/temp.md.tmp", "rác")
Util.write_atomic(ai_dir .. "/x.md.bak-20260101", "old")
local notes_dir = DS_DATA .. "/notes"
Util.ensure_dir(notes_dir)
Util.ensure_dir(ROOT .. "/books")
Util.write_atomic(book, "epub-bytes")
local md5_book = Util.partial_md5(book) -- cùng hàm với plugin (nội dung)
Util.write_atomic(notes_dir .. "/doc1.json",
    Util.json_encode({ version = 1, document_id = "doc1", file = book, drawings = {} }))
Util.write_atomic(notes_dir .. "/broken.json", "{not json")
Util.write_atomic(notes_dir .. "/doc1.json.tmp", "{}")
Util.ensure_dir(DS_DATA .. "/pagestrokes")
Util.write_atomic(DS_DATA .. "/pagestrokes/p1.json",
    Util.json_encode({ version = 1, document_id = "p1", file = book, pages = {} }))

HISTORY.hist = { { file = book } }
local ds_store = DOCSETTINGS[book] or {}
ds_store["annotations"] = {
    { page = "/body/DocFragment[2]/body/div/p[1]", pos1 = "/body/DocFragment[2]/body/div/p[1]/text().3",
      datetime = "2026-11-20 10:00:00", text = "xin chào", note = "ghi chú" },
}
ds_store["partial_md5_checksum"] = md5_book
DOCSETTINGS[book] = ds_store

local tmp_scan = ROOT .. "/scan-tmp"
local scan = Scan.collect{
    scope = { ai_notes = true, notes = true, pagestrokes = true, annotations = true },
    ui = nil, tmpdir = tmp_scan, device_label = "May A", app = "test",
}
check(scan ~= nil, "C1: scan trả kết quả")
check(scan and scan.skipped.temp >= 2, "C2: bỏ file .tmp")
check(scan and scan.stats.ai_notes == 1, "C3: 1 AI-note (bỏ file backup/temp)")
check(scan and scan.stats.notes == 1, "C4: 1 notes JSON")
check(scan and scan.skipped.corrupt >= 1, "C5: JSON hỏng bị bỏ")
check(scan and scan.stats.pagestrokes == 1, "C6: 1 pagestrokes JSON")
check(scan and scan.stats.annotations == 1, "C7: 1 sách có annotations")
check(scan and scan.manifest.total_bytes == scan.stats.bytes, "C8: manifest total = stats bytes")
check(scan and scan.manifest.files[1].index == 1, "C9: index bắt đầu 1")
check(scan and scan.manifest.files[1].sha256 ~= nil, "C10: file có sha256")

local note_item
for _i = 1, #scan.items do
    if scan.items[_i].kind == "notes" then note_item = scan.items[_i] end
end
check(note_item and note_item.book_md5 == md5_book, "C11: book_md5 tính từ nội dung file")
check(note_item and note_item.book_key_kind == "content", "C12: key kind = content")

-- fallback filename khi file sách không tồn tại
Util.write_atomic(notes_dir .. "/gone.json",
    Util.json_encode({ version = 1, document_id = "gone", file = "/khong/co/sach.epub", drawings = {} }))
local scan2 = Scan.collect{
    scope = { ai_notes = false, notes = true, pagestrokes = false, annotations = false },
    tmpdir = ROOT .. "/scan-tmp2", device_label = "May A",
}
local gone_item
for _i = 1, #(scan2 and scan2.items or {}) do
    if scan2.items[_i].name == "gone.json" then gone_item = scan2.items[_i] end
end
check(gone_item and gone_item.book_key_kind == "filename", "C13: fallback md5(basename)")

-- cap: file quá lớn bị bỏ
local big = ai_dir .. "/big.md"
local bf = io.open(big, "wb")
bf:write(("x"):rep(2 * 1024 * 1024 + 10))
bf:close()
local scan3 = Scan.collect{ scope = { ai_notes = true }, tmpdir = ROOT .. "/scan-tmp3" }
check(scan3 and scan3.skipped.limit >= 1, "C14: file vượt cap bị bỏ")

-- C15+: SÁCH (kind=book) — gửi file sách đang đọc
local book_send = ROOT .. "/books/read.epub"
Util.write_atomic(book_send, "EPUB-CONTENT-1234567890")
local scan_book_res = Scan.collect{
    scope = { book = true }, book_path = book_send, tmpdir = ROOT .. "/scan-tmp4",
}
check(scan_book_res ~= nil, "C15: scan được sách")
check(scan_book_res and scan_book_res.stats.book == 1, "C16: stats.book = 1")
check(scan_book_res and scan_book_res.items[1].kind == "book", "C17: kind = book")
check(scan_book_res and scan_book_res.items[1].sha256 == nil, "C18: sách KHÔNG cần sha256")
check(scan_book_res and scan_book_res.items[1].book_md5 ~= nil, "C19: có book_md5 (partial_md5)")
check(scan_book_res and scan_book_res.manifest.scope.book == true, "C20: manifest scope.book")
check(scan_book_res and scan_book_res.manifest.files[1].sha256 == nil,
    "C21: manifest file sách không có sha256")

local not_book = ROOT .. "/books/app.apk"
Util.write_atomic(not_book, "xx")
local scan_nb = Scan.collect{ scope = { book = true }, book_path = not_book, tmpdir = ROOT .. "/scan-tmp5" }
check(scan_nb == nil, "C22: đuôi không phải sách bị bỏ")

-- C23b: sha annotations ỔN ĐỊNH giữa 2 lần quét (fix ANR/đẩy lặp: bỏ datetime=now)
local ann_book = ROOT .. "/books/ann.epub"
Util.write_atomic(ann_book, "EPUB-ANN-BYTES")
local ann_md5 = (fake_hash("file:" .. ann_book):rep(2)):sub(1, 32)
DOCSETTINGS[ann_book] = {
    partial_md5_checksum = ann_md5,
    annotations = { { page = "p1", pos1 = "x", datetime = "2026-11-21 10:00:00", text = "a" } },
}
Util.ensure_dir(ROOT .. "/ann-t1")
Util.ensure_dir(ROOT .. "/ann-t2")
local a1 = Scan.for_book(ann_book, { annotations = true }, ROOT .. "/ann-t1")
local a2 = Scan.for_book(ann_book, { annotations = true }, ROOT .. "/ann-t2")
check(a1 ~= nil and #a1 == 1, "C28: quét annotations của sách")
check(a1 and a2 and a1[1].sha256 == a2[1].sha256,
    "C29: sha annotations ổn định (không đẩy lặp mỗi lượt)")
check(Scan.is_book_ext("prc") == true and Scan.is_book_ext("pdb") == true
    and Scan.is_book_ext("rtf") == true, "C30: whitelist có prc/pdb/rtf")
check(Scan.is_book_ext("apk") == false, "C31: apk vẫn bị chặn")

-- C23+: VỊ TRÍ đang đọc (sync trang)
local pos_ui = {
    doc_settings = {
        readSetting = function(_, k)
            if k == "last_xpointer" then return "/body/DocFragment[5]/body/p[2]" end
            return nil
        end,
    },
}
local scan_pos = Scan.collect{
    scope = { position = true }, book_path = book_send, ui = pos_ui,
    tmpdir = ROOT .. "/scan-tmp6",
}
check(scan_pos ~= nil and scan_pos.stats.position == 1, "C23: scan vị trí đọc")
check(scan_pos and scan_pos.items[1].kind == "position", "C24: kind = position")
local pos_payload = scan_pos and Util.json_decode(Util.read_file(scan_pos.items[1].path) or "")
check(pos_payload and pos_payload.xpointer ~= nil, "C25: payload có xpointer")
check(pos_payload and pos_payload.book_md5 ~= nil, "C26: payload có book_md5")
check(scan_pos and scan_pos.manifest.scope.position == true, "C27: manifest scope.position")

-- C28/C29: payload vị trí có "highlight cuối" (anchor chính xác theo văn bản)
local pos_ui2 = {
    doc_settings = { readSetting = function(_, k)
        if k == "last_xpointer" then return "/body/cur" end
        if k == "last_page" then return 10 end
        if k == "percent_finished" then return 0.2 end
    end },
    annotation = { annotations = {
        { page = "/body/bm1", pageno = 8, datetime = "2026-11-20 09:00:00" }, -- DẤU TRANG (drawer=nil)
        { page = "/body/hl1", pageno = 9, datetime = "2026-11-20 10:00:00", drawer = "lighten" },
        { page = "/body/hl2", pageno = 10, datetime = "2026-11-21 09:00:00", drawer = "lighten" },
        { page = "/body/bm2", pageno = 11, datetime = "2026-11-21 10:00:00" }, -- dấu trang MỚI NHẤT
    } },
}
local sp2 = Scan.collect{ scope = { position = true }, book_path = book_send,
    ui = pos_ui2, tmpdir = ROOT .. "/scan-tmp7" }
local pp = sp2 and Util.json_decode(Util.read_file(sp2.items[1].path) or "")
check(pp and pp.highlight_xpointer == "/body/hl2",
    "C28: position payload có highlight CUỐI (mới nhất)")
check(pp and pp.highlight_page == 10 and pp.highlight_datetime == "2026-11-21 09:00:00",
    "C29: position payload có highlight_page + datetime")
check(pp and pp.bookmark_xpointer == nil,
    "C30: payload KHÔNG dùng dấu trang (để phiên sau — hiện chỉ % + highlight)")


-- C3x: REGRESSION — sách đã có ghi chú/nét vẽ vẫn phải quét được
-- (lỗi add_item dùng chung key dedupe "book|<md5>" cho việc đếm sách)
local scan_reg = Scan.collect{
    scope = { notes = true, pagestrokes = true, annotations = true, book = true },
    book_path = book, tmpdir = ROOT .. "/scan-tmp-reg", device_label = "May A",
}
check(scan_reg ~= nil, "C3x: quét gộp có kết quả")
check(scan_reg and scan_reg.stats.book == 1,
    "C3x: SÁCH vẫn quét được dù sách đã có highlight/nét vẽ")
check(scan_reg and (scan_reg.stats.notes or 0) >= 1 and scan_reg.stats.annotations == 1,
    "C3x: ghi chú/highlight vẫn quét song song")
check(scan_reg and scan_reg.manifest.files[1] ~= nil,
    "C3x: manifest có file")

end -- C. scan

--------------------------------------------------------------------------------
-- D. merge ai-notes
--------------------------------------------------------------------------------
do

local local_notes = "# Sách A\n\n## 10:00 · Hỏi\n\ncâu trả lời 1\n"
local remote_notes = "# Sách A\n\n## 10:00 · Hỏi\n\ncâu trả lời 1\n\n## 11:00 · Hỏi\n\ncâu trả lời 2\n"
local merged, st = Merge.ai_notes(local_notes, remote_notes)
check(st.added == 1 and st.duplicate == 1, "D1: thêm 1 block, bỏ 1 trùng")
check(merged:find("câu trả lời 2", 1, true) ~= nil, "D2: block mới có trong kết quả")
check(select(2, merged:gsub("câu trả lời 1", "")) == 1, "D3: block cũ không bị nhân đôi")
check(merged:find("^# Sách A"), "D4: giữ header H1")

local merged2 = Merge.ai_notes(merged, remote_notes)
check(merged2 == merged, "D5: idempotent (áp lần 2 không đổi)")

local crlf = "# B\r\n\r\n## 09:00 · X\r\n\r\ny\r\n"
local m3 = Merge.ai_notes("", crlf)
check(m3:find("## 09:00", 1, true) ~= nil, "D6: xử lý CRLF")
check(m3:find("\r", 1, true) == nil, "D7: output không còn CR")

local m4 = Merge.ai_notes("không có header\n", "## 1 · a\n\nb\n")
check(m4:find("không có header", 1, true) ~= nil, "D8: giữ nội dung local không header")
check(m4:find("## 1 · a", 1, true) ~= nil, "D9: thêm block remote")

local m5 = Merge.ai_notes("", "")
check(m5 == "", "D10: cả hai rỗng → rỗng")

local p_ok, p_blocks = Merge.parse_notes(remote_notes)
check(p_ok == "# Sách A" and #p_blocks == 2, "D11: parse_notes tách 2 block")

-- apply file
local note_path = ROOT .. "/apply-note.md"
Util.write_atomic(note_path, local_notes)
local ast = Merge.apply_ai_notes(note_path, remote_notes)
check(ast and ast.added == 1, "D12: apply_ai_notes trả stats")
check(read_all(note_path):find("câu trả lời 2", 1, true) ~= nil, "D13: file đã merge")
check(lfs_shim.attributes(note_path .. ".bak-" .. os.date("%Y%m%d"), "mode") == "file",
    "D14: có backup trước khi ghi")

end -- D. merge ai-notes

--------------------------------------------------------------------------------
-- E. merge annotations
--------------------------------------------------------------------------------
do

local a_local = {
    { page = "p1", pos1 = "x1", datetime = "2026-11-20 10:00:00", text = "a", note = "cũ" },
    { page = "p2", pos1 = "x2", datetime = "2026-11-20 10:00:00", text = "b" },
}
local a_remote = {
    { page = "p1", pos1 = "x1", datetime = "2026-11-20 09:00:00", text = "a", note = "mới" },
    { page = "p3", pos1 = "x3", datetime = "2026-11-20 11:00:00", text = "c" },
}
local out, est = Merge.annotations(a_local, a_remote)
check(#out == 3, "E1: union 2 local + 1 mới")
check(out[1].note == "cũ", "E2: bản remote CŨ không đè")
check(out[3].text == "c", "E3: thêm annotation mới")
check(est.added == 1 and est.kept == 1, "E4: stats added/kept")

local out2 = Merge.annotations(out, a_remote)
check(#out2 == 3, "E5: idempotent annotations")

local a_new = { { page = "p1", pos1 = "x1", datetime = "2026-11-20 12:00:00", text = "a", note = "mới hơn" } }
local out3, st3 = Merge.annotations(a_local, a_new)
check(out3[1].note == "mới hơn" and st3.updated == 1, "E6: bản mới hơn thắng")

-- paging
local p_local = { { page = 5, pos0 = { x = 1, y = 2 }, pos1 = { x = 3, y = 4 }, drawer = "lighten", datetime = "2026-11-20 10:00:00" } }
local p_remote = { { page = 5, pos0 = { x = 1, y = 2 }, pos1 = { x = 3, y = 4 }, drawer = "lighten", datetime = "2026-11-20 11:00:00", note = "m" } }
local out4, st4 = Merge.annotations(p_local, p_remote)
check(#out4 == 1 and st4.updated == 1, "E7: paging khớp theo page+pos0/pos1")

local p_miss = { { page = 6, pos0 = { x = 0, y = 0 }, pos1 = { x = 1, y = 1 }, drawer = "lighten", datetime = "2026-11-20 11:00:00" } }
local out5 = Merge.annotations(p_local, p_miss)
check(#out5 == 2, "E8: paging khác trang → thêm mới")

local bookmark = { { page = 7, datetime = "2026-11-20 10:00:00" } }
local highlight = { { page = 7, pos0 = { x = 0, y = 0 }, pos1 = { x = 1, y = 1 }, drawer = "lighten", datetime = "2026-11-20 10:00:00" } }
local out6 = Merge.annotations(bookmark, highlight)
check(#out6 == 2, "E9: bookmark vs highlight khác loại → không khớp")

-- apply vào UI
local fake_ui = {
    paging = false,
    annotation = { annotations = { { page = "p9", pos1 = "z", datetime = "2026-11-20 08:00:00" } } },
    view = { resetHighlightBoxesCache = function() end },
    saveSettings = function() end,
}
fake_ui.annotation.updateAnnotations = function() end
local ast2, aerr = Merge.apply_annotations(fake_ui, {
    paging = false,
    annotations = { { page = "p9", pos1 = "z", datetime = "2026-11-20 12:00:00", note = "mới" } },
})
check(ast2 and ast2.updated == 1, "E10: apply_annotations cập nhật note")
check(fake_ui.annotation.annotations[1].note == "mới", "E11: UI nhận danh sách đã merge")

local ast3, aerr2 = Merge.apply_annotations(fake_ui, { paging = true, annotations = {} })
check(ast3 == nil and aerr2 == "paging_mismatch", "E12: paging lệch → từ chối")

local nil_ui = { paging = false, annotation = { annotations = nil }, view = {}, saveSettings = function() end }
nil_ui.annotation.updateAnnotations = function() end
local ast4 = Merge.apply_annotations(nil_ui, { paging = false, annotations = { { page = "p", pos1 = "q" } } })
check(ast4 and #nil_ui.annotation.annotations == 1, "E13: annotations=nil → khởi tạo {}")

end -- E. merge annotations

--------------------------------------------------------------------------------
-- F. merge writenote
--------------------------------------------------------------------------------
do

local w_local = {
    version = 1, document_id = "local-id", file = "/old/path",
    drawings = {
        d1 = { id = "d1", updated = "2026-11-20 10:00:00", strokes = { { color = "black", width = 2, points = { { 1, 2 } } } } },
    },
}
local w_remote = {
    version = 1, document_id = "remote-id",
    drawings = {
        d1 = { id = "d1", updated = "2026-11-20 11:00:00", strokes = { { color = "black", width = 2, points = { { 3, 4 } } } } },
        d2 = { id = "d2", updated = "2026-11-20 09:00:00", strokes = {} },
    },
}
local wm, wst = Merge.writenote(w_local, w_remote, "local-id", "/new/path.epub")
check(wm.document_id == "local-id", "F1: document_id ghi = id local")
check(wm.file == "/new/path.epub", "F2: đường dẫn sách local được ghi lại")
check(wst.added == 1 and wst.updated == 1, "F3: thêm 1 + cập nhật 1 drawing")
check(wm.drawings.d1.strokes[1].points[1][1] == 3, "F4: drawing mới hơn thắng")

local w_old = { drawings = { d1 = { id = "d1", updated = "2026-11-20 01:00:00", strokes = {} } } }
local wm2, wst2 = Merge.writenote(w_local, w_old, "local-id")
check(wst2.kept == 1 and wm2.drawings.d1.updated == "2026-11-20 10:00:00", "F5: bản cũ không đè")

local wm3 = Merge.writenote(nil, { drawings = { d9 = { id = "d9", strokes = {} } } }, "new-id")
check(wm3 and wm3.document_id == "new-id" and wm3.drawings.d9, "F6: local nil → tạo mới")

local wbad, _, werr = Merge.writenote(nil, { nope = true }, "id")
check(wbad == nil and werr == "bad_payload", "F7: payload sai → lỗi")

local many = { drawings = {} }
for i = 1, 201 do many.drawings["d" .. i] = { id = "d" .. i, strokes = {} } end
local wlim, _, lerr = Merge.writenote(nil, many, "id")
check(wlim == nil and lerr == "limit_drawings", "F8: vượt 200 drawings → lỗi")

-- apply vào UI (tạo id nếu chưa có)
local ds_w = {}
local ui_w = {
    doc_settings = {
        readSetting = function(_, k) return ds_w[k] end,
        saveSetting = function(_, k, v) ds_w[k] = v end,
    },
    document = { file = book },
    saveSettings = function() end,
}
Util.ensure_dir(DS_DATA .. "/notes")
local fst, ferr = Merge.apply_writenote(ui_w, w_remote)
check(fst and ds_w["writenote_document_id"] ~= nil, "F9: apply tự tạo document_id")
local saved = read_all(DS_DATA .. "/notes/" .. ds_w["writenote_document_id"] .. ".json")
check(saved and saved:find('"d2"', 1, true) ~= nil, "F10: file notes ghi đúng")

end -- F. merge writenote

--------------------------------------------------------------------------------
-- G. merge pagestrokes
--------------------------------------------------------------------------------
do

local pg_local = {
    version = 1, document_id = "l", meta = {},
    pages = { ["1"] = { { id = "viettrang-finger", page = 1, color = 0, width = 3, points = { { x = 1, y = 2 } } } } },
}
local pg_remote = {
    version = 1, document_id = "r",
    pages = {
        ["1"] = {
            { id = "viettrang-finger", page = 1, color = 0, width = 3, points = { { x = 1, y = 2 } } },
            { id = 7, page = 1, color = 0, width = 3, points = { { x = 3, y = 4 } } },
        },
        ["2"] = { { id = 7, page = 2, color = 0, width = 5, points = { { x = 5, y = 6, p = 0.7 } } } },
    },
}
local pm, pst = Merge.pagestrokes(pg_local, pg_remote, "l")
check(pm and pst.added == 2 and pst.duplicate == 1, "G1: union theo hash (1 trùng, 2 mới)")
check(#pm.pages["1"] == 2, "G2: trang 1 có 2 nét")
check(pm.pages["2"][1].points[1].x == 5 and pm.pages["2"][1].points[1].p == 0.7, "G3: giữ lực p")
check(pm.pages["2"][1].id == nil, "G4: bỏ id contact khi thêm")
check(pm.document_id == "l", "G5: document_id local")
check(pm.meta.strokes == 3 and pm.meta.pages == 2, "G6: meta cập nhật")

local pg2 = Merge.pagestrokes(pm, pg_remote, "l")
check(#pg2.pages["1"] == 2 and #pg2.pages["2"] == 1, "G7: idempotent pagestrokes")

local array_point = { pages = { ["3"] = { { color = 0, width = 3, points = { { 7, 8 } } } } } }
local pm2 = Merge.pagestrokes(nil, array_point, "x")
check(pm2.pages["3"][1].points[1].x == 7, "G8: chuẩn hoá point dạng mảng {x,y}")

local pgbad, _, pgerr = Merge.pagestrokes(nil, { pages = "no" }, "x")
check(pgbad == nil and pgerr == "bad_payload", "G9: payload sai → lỗi")

end -- G. merge pagestrokes

--------------------------------------------------------------------------------
-- H. pending
--------------------------------------------------------------------------------
do

local sync_ui = {
    paging = false,
    annotation = { annotations = {} },
    view = { resetHighlightBoxesCache = function() end },
    saveSettings = function() end,
    doc_settings = {
        readSetting = function(_, k) return DOCSETTINGS[book][k] end,
        saveSetting = function(_, k, v) DOCSETTINGS[book][k] = v end,
    },
    document = { file = book },
}
sync_ui.annotation.updateAnnotations = function() end

check(Merge.stage(md5_h, "annotations", Util.json_encode({ paging = false, annotations = { { page = "h1", pos1 = "h1", datetime = "2026-11-20 10:00:00" } } }), { title = "Sách A" }) == true,
    "H1: stage annotations")
check(Merge.stage(md5_h, "notes", Util.json_encode({ drawings = { z1 = { id = "z1", strokes = {} } } }), { title = "Sách A" }) == true,
    "H2: stage notes")
check(Merge.has_pending(md5_h) == true, "H3: has_pending true")
check(Merge.stage("bad", "notes", "{}") == nil, "H4: md5 sai → từ chối")
check(Merge.stage(md5_h, "unknown", "{}") == nil, "H5: kind lạ → từ chối")

local sum = Merge.apply_pending(sync_ui, md5_h)
check(sum and sum.annotations and sum.notes, "H6: áp annotations + notes")
check(#sync_ui.annotation.annotations == 1, "H7: annotation vào UI")
check(Merge.has_pending(md5_h) == false, "H8: pending dọn sau khi áp")
check(Merge.apply_pending(sync_ui, md5_h) == nil, "H9: áp lại → none")

-- cleanup stale
local old_md5 = ("cd"):rep(16)
Merge.stage(old_md5, "notes", "{}")
local meta_path = Util.pending_dir() .. "/" .. old_md5 .. "/meta.json"
local meta = Util.json_decode(read_all(meta_path))
meta.received_at = os.time() - 40 * 86400
Util.write_atomic(meta_path, Util.json_encode(meta))
local removed = Merge.cleanup_stale(30)
check(removed >= 1 and Merge.has_pending(old_md5) == false, "H10: dọn pending > 30 ngày")

-- H11+: VỊ TRÍ đọc — ghi last_xpointer/last_page + nhảy bằng event
local saved_ds = {}
local posui = {
    doc_settings = { saveSetting = function(_, k, v) saved_ds[k] = v end },
    saveSettings = function() end,
    handleEvent = function(_, ev) saved_ds._ev = ev end,
}
local pst, perr = Merge.apply_position(posui, { xpointer = "/body/x1", page = 12 })
check(pst ~= nil, "H11: apply_position trả stats")
check(saved_ds.last_xpointer == "/body/x1", "H12: ghi last_xpointer vào .sdr")
check(saved_ds.last_page == 12, "H13: ghi last_page vào .sdr")
check(saved_ds._ev and saved_ds._ev.name == "GotoXPointer", "H14: nhảy ngay bằng GotoXPointer")
check(Merge.apply_position(posui, {}) == nil, "H15: payload rỗng → từ chối")

check(Merge.stage(md5_h, "position", Util.json_encode({ v = 1, xpointer = "/body/p1" }), { title = "A" }) == true,
    "H16: stage position")
check(Merge.has_pending(md5_h) == true, "H17: position nằm trong pending")

end -- H. pending

--------------------------------------------------------------------------------
-- I. main / ui
--------------------------------------------------------------------------------
do

local inst = setmetatable({ ui = {}, busy = false }, { __index = Syncbox })
inst.cfg = inst:load_cfg()
check(inst.cfg.base_url:match("^https://") ~= nil, "I1: base_url mặc định https")
check(inst.cfg.scope.pagestrokes == false, "I2: nét vẽ trên trang mặc định TẮT")
check(inst.cfg.scope.ai_notes == true, "I3: AI-notes mặc định BẬT")
check(inst.cfg.device_label ~= "", "I4: có tên máy mặc định")

inst.cfg.device_label = "BOOX · Nam"
inst.cfg.base_url = "https://sync.example"
inst:save_cfg()
local inst2 = setmetatable({ ui = {}, busy = false }, { __index = Syncbox })
inst2.cfg = inst2:load_cfg()
check(inst2.cfg.device_label == "BOOX · Nam", "I5: lưu/đọc device_label")
check(inst2.cfg.base_url == "https://sync.example", "I6: lưu/đọc base_url")

-- menu
local mi = {}
inst2:addToMainMenu(mi)
check(mi.vlcplayer ~= nil, "I7: tạo nhóm vlcplayer nếu thiếu")
check(mi.syncbox ~= nil and mi.syncbox.text ~= nil, "I8: có mục SYNC")
check(#(mi.syncbox.sub_item_table or {}) == 9, "I9: SYNC có 9 mục con (đã gộp Nhật ký trùng)")
check(mi.syncbox.sub_item_table[1].text ~= nil
    and type(mi.syncbox.sub_item_table[1].sub_item_table) == "table",
    "I9b: mục đầu là Sync đồng bộ (nhiều máy) có submenu")
check(mi.syncbox.sorting_hint == "vlcplayer", "I10: sorting_hint về tab Chức năng")

-- subset
local fake_scan = {
    manifest = { v = 1, from = { device_id = "d" }, scope = {}, files = {}, total_bytes = 0 },
    items = {
        { index = 1, kind = "ai_notes", name = "a.md", path = "/x", size = 10, sha256 = "h1" },
        { index = 2, kind = "notes", name = "n.json", path = "/y", size = 20, sha256 = "h2", book_md5 = md5_h },
        { index = 3, kind = "pagestrokes", name = "p.json", path = "/z", size = 30, sha256 = "h3", book_md5 = md5_h },
    },
}
local sub = inst2:_subset(fake_scan, { ai_notes = true, notes = true, pagestrokes = false, annotations = false })
check(sub and #sub.items == 2, "I11: subset lọc theo scope")
check(sub and sub.manifest.total_bytes == 30, "I12: subset tính lại total")
check(sub and sub.manifest.files[2].index == 2, "I13: index đánh lại 1..n")
check(inst2:_subset(fake_scan, { ai_notes = false }) == nil, "I14: không chọn gì → nil")

-- summary_text
local txt = inst2:summary_text({ ai_notes = 2, notes = 1, pagestrokes = 1, annotations = 3, errors = {} })
check(txt:find("Ghi chú AI", 1, true) ~= nil, "I15: summary có AI-notes")
check(txt:find("nét vẽ trên trang", 1, true) ~= nil or txt:find("Nét vẽ trên trang", 1, true) ~= nil,
    "I16: summary có nét vẽ trên trang")
check(txt:find("tự áp khi mở sách", 1, true) ~= nil, "I17: summary nhắc pending")

-- ui scope dialog
SHOWN = {}
local got_scope
UI.scope_dialog({ ai_notes = 2, ai_notes_bytes = 100, notes = 1, notes_bytes = 200, pagestrokes = 0, annotations = 1, annotations_bytes = 50 },
    { ai_notes = true, notes = true, pagestrokes = false, annotations = true },
    function(s) got_scope = s end)
local dlg = SHOWN[#SHOWN]
check(dlg ~= nil and #dlg.widgets == 6, "I18: dialog có 6 checkbox (Sách + Vị trí)")
check(dlg.widgets[3].enabled == false, "I19: loại không có dữ liệu bị disable")
check(dlg.widgets[5].enabled == false, "I19b: Sách disable khi không mở sách")
check(dlg.widgets[6].enabled == false, "I19c: Vị trí disable khi không mở sách")
dlg.widgets[1].checked = true
dlg.widgets[2].checked = false
dlg.widgets[4].checked = true
dlg.ok_callback()
check(got_scope and got_scope.ai_notes == true and got_scope.notes == false and got_scope.pagestrokes == false,
    "I20: scope dialog trả đúng lựa chọn")

-- không chọn gì → giữ dialog + không callback
SHOWN = {}
local got_none = false
UI.scope_dialog({ ai_notes = 1, ai_notes_bytes = 1 }, { ai_notes = true }, function() got_none = true end)
local dlg2 = SHOWN[#SHOWN]
dlg2.widgets[1].checked = false
dlg2.ok_callback()
check(got_none == false, "I21: không chọn gì → không tạo mã")
-- Sách bị tắt → hiện LÝ DO (không chỉ "không có")
SHOWN = {}
UI.scope_dialog({ book = 0 }, { book = true }, function() end, nil, { too_big = 1 })
local dlg3 = SHOWN[#SHOWN]
check(dlg3 and dlg3.widgets[5].text:find("80MB", 1, true) ~= nil,
    "I25: ô Sách hiện lý do 'file quá lớn (>80MB)'")


-- address dialog: hiện UUID + Copy + QR
SHOWN = {}
CLIPBOARD = ""
UI.address_dialog("11111111-2222-4333-8444-555555555555", "Tab8C")
local cd = SHOWN[#SHOWN]
check(cd and cd.title:find("11111111-2222-4333-8444-555555555555", 1, true) ~= nil, "I22: address dialog hiện UUID")
check(cd.title:find("Tab8C", 1, true) ~= nil, "I22b: address dialog hiện tên máy")
cd.buttons[1][1].callback()
check(CLIPBOARD == "11111111-2222-4333-8444-555555555555", "I23: nút Copy ghi clipboard")
SHOWN = {}
UI.address_dialog("11111111-2222-4333-8444-555555555555")
local cd2 = SHOWN[#SHOWN]
cd2.buttons[1][2].callback()
local qr
for _i = 1, #SHOWN do if SHOWN[_i].text then qr = SHOWN[_i] end end
check(qr and qr.text == "11111111-2222-4333-8444-555555555555", "I24: nút QR mở QRMessage đúng UUID")

-- uuid input dialog: dán + trim
SHOWN = {}
CLIPBOARD = "  11111111-2222-4333-8444-555555555555  "
local got_uuid
UI.uuid_input_dialog("Tiêu đề", nil, function(u) got_uuid = u end)
local rd = SHOWN[#SHOWN]
rd.buttons[1][1].callback()          -- nút Dán
check(rd.input == "11111111-2222-4333-8444-555555555555", "I25: nút Dán lấy clipboard + trim")
rd.buttons[2][2].callback()          -- nút Tiếp
check(got_uuid == "11111111-2222-4333-8444-555555555555", "I25b: uuid_input_dialog trả uuid")

-- title/note dialog: tên sách bắt buộc
SHOWN = {}
local got_title, got_note
UI.title_note_dialog(function(t, n) got_title, got_note = t, n end)
local td = SHOWN[#SHOWN]
check(td ~= nil and #td.fields == 2, "I25c: title_note_dialog có 2 ô")
td.fields[1].text = "   "
td.fields[2].text = "note"
td.buttons[1][2].callback()
check(got_title == nil, "I25d: tên sách rỗng → không đăng")
td.fields[1].text = "  Sách A  "
td.fields[2].text = "  ghi chú  "
td.buttons[1][2].callback()
check(got_title == "Sách A" and got_note == "ghi chú", "I25e: title/note đã trim")

-- preview dialog
SHOWN = {}
local accepted, rejected = false, false
UI.preview_dialog({ from = { label = "B" }, created_at = 1, expires_at = 2, total_bytes = 5300,
    files = { { kind = "ai_notes", size = 79 }, { kind = "annotations", size = 5202 } },
    counts = { ai_notes = 1, notes = 0, pagestrokes = 2, annotations = 1 } },
    function() accepted = true end, function() rejected = true end)
local pd = SHOWN[#SHOWN]
check(pd.text:find("Nét vẽ trên trang", 1, true) ~= nil, "I26: preview hiện nét vẽ trang")
check(pd.text:find("lệch", 1, true) ~= nil, "I27: preview có cảnh báo lệch trang")
check(pd.text:find("Note / highlight: 1", 1, true) ~= nil, "I27b: preview hiện note/highlight")
check(pd.text:find("Ghi chú AI: 1 (79 B)", 1, true) ~= nil, "I27c: preview hiện đúng dung lượng")
pd.ok_callback()
check(accepted == true, "I28: Chấp nhận gọi callback")
UI.preview_dialog({ from = {}, counts = {}, total_bytes = 0 }, function() end, function() rejected = true end)
SHOWN[#SHOWN].cancel_callback()
check(rejected == true, "I29: Từ chối gọi callback")

-- luajson null = function (chưa strip) → preview/list KHÔNG được crash
local NULLFN2 = function() return NULLFN2 end
local ok_pv, txt_null = pcall(UI.preview_text, {
    title = NULLFN2, note = NULLFN2, from = { label = "B", device_id8 = "xxxxxxxx" },
    counts = {}, files = {}, total_bytes = 0, created_at = 1, expires_at = 2,
})
check(ok_pv and type(txt_null) == "string", "I29b: preview_text chịu title/note là function")
local ok_fm, line_null = pcall(inst2._fmt_item, {
    from = { label = "B" }, title = NULLFN2, file_count = 1, total_bytes = 1, created_at = 1,
})
check(ok_fm and type(line_null) == "string", "I29c: _fmt_item chịu title là function")

-- settings roundtrip qua UI (3 ô: URL + tên máy + chu kỳ poll)
local saved_url, saved_label, saved_poll
UI.settings_dialog({ base_url = "https://a", device_label = "May", poll_minutes = 10 },
    function(url, label, poll) saved_url, saved_label, saved_poll = url, label, poll end, nil)
local sd = SHOWN[#SHOWN]
check(#sd.fields == 3, "I30: settings có 3 ô (URL/tên/poll)")
sd.fields[1].text = "https://b.test"
sd.fields[2].text = "Tab8C"
sd.fields[3].text = "15"
sd.buttons[1][3].callback()
check(saved_url == "https://b.test", "I30a: settings trả URL mới")
check(saved_label == "Tab8C" and saved_poll == "15", "I30a2: settings trả tên máy + chu kỳ poll")

-- device_token: sinh 1 lần, giữ nguyên qua save/load
local inst_tok = setmetatable({ ui = {}, busy = false }, { __index = Syncbox })
inst_tok.cfg = inst_tok:load_cfg()
local t_first = inst_tok:device_token()
check(Util.token_valid(t_first), "I30f: device_token sinh hợp lệ")
local t_again = inst_tok:device_token()
check(t_again == t_first, "I30g: device_token giữ nguyên (không sinh lại)")
inst_tok:save_cfg()
local inst_tok2 = setmetatable({ ui = {}, busy = false }, { __index = Syncbox })
inst_tok2.cfg = inst_tok2:load_cfg()
check(inst_tok2:device_token() == t_first, "I30h: device_token qua save/load")

-- v2: device_id LEGACY (32 hex không phải UUID) → fallback UUID syncbox
local saved_dev = GR_DATA.device_id
GR_DATA.device_id = "29F28065CA134428A1B807301D6538A7"
local inst_leg = setmetatable({ ui = {}, busy = false }, { __index = Syncbox })
inst_leg.cfg = inst_leg:load_cfg()
local leg_id = inst_leg:device_id()
check(Util.uuid_valid(leg_id), "I30i2: device_id legacy → trả UUID v4")
check(inst_leg.cfg.syncbox_uuid == leg_id, "I30i3: syncbox_uuid được lưu vào cfg")
inst_leg:save_cfg()
local inst_leg2 = setmetatable({ ui = {}, busy = false }, { __index = Syncbox })
inst_leg2.cfg = inst_leg2:load_cfg()
check(inst_leg2:device_id() == leg_id, "I30i4: syncbox_uuid ổn định qua save/load")
check(GR_DATA.device_id == "29F28065CA134428A1B807301D6538A7",
    "I30i5: KHÔNG đụng device_id chung của KOReader")
GR_DATA.device_id = saved_dev

-- v2: Sổ địa chỉ — thêm + hiện danh sách
local function id_in_pub(list, id)
    for _i = 1, #(list or {}) do
        if list[_i] == id then return true end
    end
    return false
end
SHOWN = {}
inst2.cfg.contacts = {}
inst2:_save_contact("11111111-2222-4333-8444-555555555555", "Tab8C")
check(#inst2.cfg.contacts == 1 and inst2.cfg.contacts[1].label == "Tab8C",
    "I30b: _save_contact lưu uuid + tên")
inst2:save_cfg()
local inst3 = setmetatable({ ui = {}, busy = false }, { __index = Syncbox })
inst3.cfg = inst3:load_cfg()
check(#inst3.cfg.contacts == 1, "I30c: contacts qua save/load")
SHOWN = {}
inst2:onContacts()
local cld = SHOWN[#SHOWN]
check(cld and cld.buttons and #cld.buttons >= 3, "I30d: sổ địa chỉ có mục + Thêm + Đóng")
check(cld.buttons[1][1].text:find("Tab8C", 1, true) ~= nil, "I30d2: dòng đầu hiện tên máy")

-- v2: Hộp thư — register + mailbox → danh sách, đánh dấu đã xem
local DEV_MY = "11111111-2222-4333-8444-555555555555"
inst2.cfg.registered = false
inst2.cfg.seen_ids = {}
inst2.cfg.unseen_count = 3
local MAIL_ITEM = string.format(
    '{"id":"99999999-8888-4777-8666-555555555555","title":null,"note":null,' ..
    '"from":{"label":"May B","device_id8":"99999999","app":"v2"},' ..
    '"counts":{"ai_notes":1,"notes":0,"pagestrokes":0,"annotations":0,"books":0,"bytes":100},' ..
    '"file_count":1,"total_bytes":100,"created_at":1700000000,"expires_at":1700003600,"is_public":false}')
SHOWN = {}
HTTP.queue = {
    { code = 200, body = '{"ok":true}' },                                    -- register
    { code = 200, body = '{"items":[' .. MAIL_ITEM .. '],"count":1}' },       -- mailbox
}
HTTP.calls = {}
inst2:do_mailbox()
check(HTTP.calls[1] and HTTP.calls[1].url:find("/v1/register", 1, true) ~= nil,
    "I30e: hộp thư tự đăng ký khi chưa có")
check(HTTP.calls[2] and HTTP.calls[2].url:find("/v1/mailbox?device=" .. DEV_MY, 1, true) ~= nil,
    "I30f: mailbox gọi đúng device")
check(inst2.cfg.registered == true, "I30g: registered=true sau khi register OK")
local mld = SHOWN[#SHOWN]
check(mld and mld.title and mld.title:find("1 gói", 1, true) ~= nil, "I30h: hộp thư hiện 1 gói")
check(inst2.cfg.unseen_count == 0, "I30i: unseen_count về 0 sau khi xem")
check(id_in_pub(inst2.cfg.seen_ids, "99999999-8888-4777-8666-555555555555"),
    "I30j: id đã xem được đánh dấu")

-- v2: Hộp thư rỗng → InfoMessage
SHOWN = {}
HTTP.queue = { { code = 200, body = '{"items":[],"count":0}' } }
inst2:do_mailbox()
local empty_msg = SHOWN[#SHOWN]
check(empty_msg and empty_msg.text and empty_msg.text:find("trống", 1, true) ~= nil,
    "I30k: hộp thư rỗng báo đúng")

-- v2: Trang tổng — shelf list + phân trang
SHOWN = {}
HTTP.queue = {
    { code = 200, body = '{"items":[' .. MAIL_ITEM .. '],"count":1,"next_offset":20}' },
}
HTTP.calls = {}
inst2:do_shelf(0)
check(HTTP.calls[1].url:find("/v1/shelf?offset=0", 1, true) ~= nil, "I30l: shelf gọi offset=0")
local shd = SHOWN[#SHOWN]
check(shd and shd.title and shd.title:find("Trang tổng", 1, true) ~= nil, "I30m: shelf hiện tiêu đề")
check(shd.buttons[#shd.buttons - 1][1].text:find("Trang sau", 1, true) ~= nil,
    "I30n: shelf có nút Trang sau khi còn trang")

-- v2: Poll — gói mới hiện hộp thoại 1 lần, lần 2 không hiện lại
SHOWN = {}
inst2.cfg.seen_ids = {}
inst2.cfg.notified_ids = {}
inst2.busy = false
HTTP.queue = {
    { code = 200, body = '{"items":[' .. MAIL_ITEM .. '],"count":1}' },
    { code = 200, body = '{"items":[' .. MAIL_ITEM .. '],"count":1}' },
}
inst2:_poll_tick()
local offered
for _i = 1, #SHOWN do
    if SHOWN[_i].ok_text and SHOWN[_i].ok_text:find("Xem ngay", 1, true) then offered = SHOWN[_i] end
end
check(offered ~= nil, "I30o: poll thấy gói mới → hộp thoại Xem ngay")
check(inst2.cfg.unseen_count == 1, "I30p: unseen_count = 1 sau poll")
SHOWN = {}
inst2:_poll_tick()
local offered2
for _i = 1, #SHOWN do
    if SHOWN[_i].ok_text and SHOWN[_i].ok_text:find("Xem ngay", 1, true) then offered2 = SHOWN[_i] end
end
check(offered2 == nil, "I30q: gói đã báo KHÔNG báo lại lần 2")

-- v2: poll tắt (poll_minutes=0) → không đặt lịch, không gọi mạng
SHOWN = {}
HTTP.calls = {}
inst2.cfg.poll_minutes = 0
inst2:_poll_tick()
check(#HTTP.calls == 0, "I30r: poll tắt → không gọi máy chủ")
check(inst2.poll_armed == false, "I30s: poll tắt → hết đặt lịch")

-- apply_received: ai-notes ngay, sách → pending
local recv_dir = ROOT .. "/recv"
Util.ensure_dir(recv_dir)
Util.write_atomic(recv_dir .. "/1", "# Sách B\n\n## 1 · x\n\ny\n")
Util.write_atomic(recv_dir .. "/2", Util.json_encode({ drawings = { q1 = { id = "q1", strokes = {} } } }))
local md5_b = ("ef"):rep(16)
local res = inst2:apply_received(
    { from = { label = "May B" } },
    {
        { f = { kind = "ai_notes", name = "Sách B.md", index = 1 }, path = recv_dir .. "/1" },
        { f = { kind = "notes", name = "n.json", index = 2, book_md5 = md5_b }, path = recv_dir .. "/2" },
    })
check(res.ai_notes == 1, "I31: AI-note áp ngay")
check(res.notes == 1 and Merge.has_pending(md5_b), "I32: nét vẽ vào pending theo sách")
check(read_all(DS_DATA .. "/ai-notes/Sách B.md") ~= nil, "I33: file AI-note đã tạo")

-- SÁCH nhận được: kiểm partial_md5 → lưu books-inbox, không ghi đè
local recv_book = ROOT .. "/recv-book"
Util.ensure_dir(recv_book)
Util.write_atomic(recv_book .. "/1", "EPUB-BOOK-BYTES-9876")
local book_md5 = Util.partial_md5(recv_book .. "/1")
local resb = inst2:apply_received({ from = { label = "May B" } }, {
    { f = { kind = "book", name = "Sách Nhận.epub", index = 1, book_md5 = book_md5 }, path = recv_book .. "/1" },
})
check(resb.book == 1, "I33b: sách nhận được lưu (book=1)")
check(resb.book_paths and #resb.book_paths == 1, "I33c: có đường dẫn sách đã lưu")
check(read_all(resb.book_paths[1]) == "EPUB-BOOK-BYTES-9876", "I33d: nội dung sách khớp")
check(resb.book_paths[1]:find("books%-inbox") ~= nil, "I33e: lưu trong koreader/books-inbox")

local resbad = inst2:apply_received({}, {
    { f = { kind = "book", name = "x.epub", index = 1, book_md5 = ("0"):rep(32) }, path = recv_book .. "/1" },
})
check(resbad.book == 0 and #resbad.errors > 0, "I33f: book_md5 sai → không lưu")

-- E6d (Admin duyệt 03/12): tách 2 trường hợp —
--   (a) CÙNG NỘI DUNG (md5) → bỏ qua, KHÔNG tạo "Tên (1)" trùng lặp;
--   (b) NỘI DUNG KHÁC cùng tên → vẫn KHÔNG ghi đè file cũ.
-- Trước đây chỉ gộp thành 1 check là ép tạo bản trùng (lỗi 4 file doyle cùng md5).
local resb2 = inst2:apply_received({}, {
    { f = { kind = "book", name = "Sách Nhận.epub", index = 1, book_md5 = book_md5 }, path = recv_book .. "/1" },
})
check(resb2.book == 0 and resb2.book_dup == 1,
    "I33g: cùng md5 → bỏ qua, không tạo bản trùng")
check(resb2.book_map and resb2.book_map[book_md5] == resb.book_paths[1],
    "I33h: book_map trỏ tới file cũ đã có")

Util.write_atomic(recv_book .. "/2", "EPUB-BOOK-BYTES-KHAC-12345")
local other_md5 = Util.partial_md5(recv_book .. "/2")
local resb3 = inst2:apply_received({}, {
    { f = { kind = "book", name = "Sách Nhận.epub", index = 1, book_md5 = other_md5 }, path = recv_book .. "/2" },
})
check(resb3.book == 1 and resb3.book_paths[1] ~= resb.book_paths[1],
    "I33i: cùng tên KHÁC nội dung → không ghi đè, tạo (1)")
check(read_all(resb.book_paths[1]) == "EPUB-BOOK-BYTES-9876",
    "I33j: file cũ còn nguyên sau 2 lần nhận")

local txt_book = inst2:summary_text({ books = 1, errors = {} })
check(txt_book:find("Sách", 1, true) ~= nil, "I33h: summary có dòng Sách")

local pv_book = UI.preview_text({
    from = { label = "B" }, created_at = 1, expires_at = 2, total_bytes = 100,
    counts = { ai_notes = 0, notes = 0, pagestrokes = 0, annotations = 0, book = 1 },
    files = { { kind = "book", size = 100 } },
})
check(pv_book:find("Sách: 1", 1, true) ~= nil, "I33i: preview hiện số sách")
check(pv_book:find("books%-inbox") ~= nil, "I33j: preview nhắc nơi lưu sách")

-- VỊ TRÍ đọc nhận được → nằm trong pending (áp khi mở sách)
local pos_file = ROOT .. "/recv-pos.json"
Util.write_atomic(pos_file, Util.json_encode({ v = 1, xpointer = "/body/p9" }))
local md5p = ("3a"):rep(16)
local resp = inst2:apply_received({ from = { label = "B" } }, {
    { f = { kind = "position", book_md5 = md5p, book_title = "Sách A", index = 1 }, path = pos_file },
})
check(resp.position == 1, "I33k: position vào pending")
check(Merge.has_pending(md5p) == true, "I33l: pending có position")
local txt_pos = inst2:summary_text({ position = 1, errors = {} })
check(txt_pos:find("Vị trí", 1, true) ~= nil, "I33m: summary nhắc vị trí")

-- onBookReady áp pending của sách đang mở
local md5_open = ("12"):rep(16)
local ds_book2 = { ["partial_md5_checksum"] = md5_open, ["writenote_document_id"] = "openid" }
local ui_open = {
    paging = false,
    annotation = { annotations = {} },
    view = { resetHighlightBoxesCache = function() end },
    saveSettings = function() end,
    doc_settings = {
        readSetting = function(_, k) return ds_book2[k] end,
        saveSetting = function(_, k, v) ds_book2[k] = v end,
    },
    document = { file = book },
}
ui_open.annotation.updateAnnotations = function() end
Merge.stage(md5_open, "notes", Util.json_encode({ drawings = { k1 = { id = "k1", strokes = {} } } }))
Merge.stage(md5_open, "position", Util.json_encode({ v = 1, xpointer = "/body/pos1" }))
inst2.ui = ui_open
inst2:onBookReady()
local open_notes = read_all(DS_DATA .. "/notes/openid.json")
check(open_notes and open_notes:find('"k1"', 1, true) ~= nil, "I34: onBookReady áp pending vào sách đang mở")
check(Merge.has_pending(md5_open) == false, "I35: pending của sách đã dọn")
check(ds_book2["last_xpointer"] == "/body/pos1", "I35b: onBookReady áp VỊ TRÍ đọc vào .sdr")


-- ===== Owner Sync (v2.2): nhiều máy cùng 1 chủ =====
inst2.cfg.owner_id = "11111111-2222-4333-8444-555555555555"
inst2.cfg.owner_secret = ("a"):rep(64)
check(inst2:owner_ready() == true, "I36: owner_ready true khi đủ id+secret")
local saved_secret = inst2.cfg.owner_secret
inst2.cfg.owner_secret = "xyz"
check(inst2:owner_ready() == false, "I37: owner_ready false khi secret sai")
inst2.cfg.owner_secret = saved_secret

inst2.cfg.ebooks_dir = ROOT .. "/ebooks"
Util.ensure_dir(inst2.cfg.ebooks_dir)
Util.write_atomic(inst2.cfg.ebooks_dir .. "/Book A.epub", "EPUB-BOOK-A-CONTENT")
Util.write_atomic(inst2.cfg.ebooks_dir .. "/x.txt.tmp", "tmp")
Util.write_atomic(inst2.cfg.ebooks_dir .. "/app.apk", "not a book")
local ebooks = inst2:_ebooks_scan()
check(#ebooks == 1 and ebooks[1].name == "Book A.epub", "I38: ebooks chỉ lấy file sách hợp lệ")
check(ebooks[1].md5 ~= nil, "I39: sách trong ebooks có partial_md5")

local push_calls = {}
local fake_push_api = {
    owner_push = function(_, owner_id, dev, tok, title, note, man)
        push_calls[#push_calls + 1] = { title = title, man = man }
        return true, { id = "11111111-2222-4333-8444-555555555555" }
    end,
    put_file = function() return true end,
    commit = function() return true end,
}
inst2.cfg.pushed_index = {}
inst2.cfg.sync_books = true
inst2.cfg.sync_notes = false
inst2.cfg.sync_ai = false
inst2.cfg.sync_position = false
local pst1 = inst2:_owner_push(fake_push_api)
check(pst1.packages == 1 and pst1.books == 1, "I40: push sách lần đầu")
check(push_calls[1] and push_calls[1].man.files[1].kind == "book", "I41: manifest push có kind=book")
local pst2 = inst2:_owner_push(fake_push_api)
check(pst2.packages == 0, "I42: lần 2 KHÔNG đẩy lại sách (pushed_index)")

local pulled_ack, pulled_dl = false, 0
local fake_pull_api = {
    owner_mailbox = function()
        return true, { count = 1, items = { { id = "99999999-8888-4777-8666-555555555555" } } }
    end,
    get = function(_, id)
        return true, {
            v = 1, id = id, from = { label = "May A" }, scope = {}, counts = {},
            files = { {
                index = 1, kind = "book", name = "Book A.epub", size = 19,
                book_md5 = ebooks[1].md5, book_key_kind = "content",
            } },
            total_bytes = 19, expires_at = os.time() + 3600,
        }
    end,
    get_file = function() pulled_dl = pulled_dl + 1; return true end,
    owner_ack = function() pulled_ack = true; return true end,
}
local pstat = inst2:_owner_pull(fake_pull_api)
check(pstat and pstat.packages == 1, "I43: pull xong 1 gói")
check(pstat and #(pstat.errors or {}) == 0, "I43b: pull không lỗi")
check(pulled_dl == 0, "I44: sách đã có → KHÔNG tải lại file sách")
check(pulled_ack == true, "I45: đã ack gói owner (xoá sau sync)")

-- đang đọc sách (opts.books=false): gói cần sách → hoãn, KHÔNG tải, KHÔNG ack
local d_ack, d_dl = false, 0
local fake_defer_api = {
    owner_mailbox = function()
        return true, { count = 1, items = { { id = "99999999-8888-4777-8666-555555555555" } } }
    end,
    get = function(_, id)
        return true, { v = 1, id = id, from = { label = "A" }, scope = {}, counts = {},
            files = { { index = 1, kind = "book", name = "New.epub", size = 10,
                book_md5 = ("9"):rep(32), book_key_kind = "content" } },
            total_bytes = 10, expires_at = os.time() + 3600 }
    end,
    get_file = function() d_dl = d_dl + 1; return true end,
    owner_ack = function() d_ack = true; return true end,
}
local dstat = inst2:_owner_pull(fake_defer_api, { books = false })
check(dstat and dstat.deferred == 1, "I49: đang đọc → gói cần sách bị HOÃN")
check(d_dl == 0 and d_ack == false, "I50: không tải sách + không ack khi đang đọc")

-- Gói do CHÍNH máy này đẩy lên (from.device_id8 == own) → chỉ ack, KHÔNG tải/áp lại
local own_ack, own_dl, own_get = false, 0, 0
local fake_own_api = {
    owner_mailbox = function()
        return true, { count = 1, items = { {
            id = "77777777-6666-4555-8444-333333333333",
            from = { device_id8 = "11111111", label = "self" },
        } } }
    end,
    get = function() own_get = own_get + 1; return true, {} end,
    get_file = function() own_dl = own_dl + 1; return true end,
    owner_ack = function() own_ack = true; return true end,
}
local ostat = inst2:_owner_pull(fake_own_api)
check(ostat and ostat.own == 1 and ostat.packages == 0,
    "I51: gói của CHÍNH máy bị bỏ qua (không nhận lại dữ liệu của mình)")
check(own_get == 0 and own_dl == 0 and own_ack == true,
    "I52: gói của mình chỉ ack (dọn hộp thư), không tải/áp")

-- max_packages (auto): chỉ xử lý N gói/lượt, phần còn lại để lượt sau (không ack)
local mp_ack, mp_ids = 0, {}
local function mkitem(n)
    return { id = string.format("%08d-8888-4777-8666-555555555555", n), from = { label = "A" } }
end
local fake_mp_api = {
    owner_mailbox = function() return true, { count = 3, items = { mkitem(1), mkitem(2), mkitem(3) } } end,
    get = function(_, id)
        return true, { v = 1, id = id, from = { label = "A" }, scope = {}, counts = {},
            files = { { index = 1, kind = "ai_notes", name = "n.md", size = 3, sha256 = ("a"):rep(64) } },
            total_bytes = 3, expires_at = os.time() + 3600 }
    end,
    get_file = function() return true end,
    owner_ack = function(_, id) mp_ack = mp_ack + 1; mp_ids[id] = true; return true end,
}
local mp = inst2:_owner_pull(fake_mp_api, { auto = true, books = false, max_packages = 2 })
check(mp and mp.packages == 2 and (mp.deferred or 0) == 1,
    "I53: max_packages=2 → chỉ nhận 2 gói, gói còn lại để lượt sau")
check(mp_ack == 2, "I54: chỉ ack gói đã nhận (gói hoãn không ack)")

-- I55: áp dữ liệu LỖI → KHÔNG ack (không mất dữ liệu), giữ gói để thử lại
local ack55 = false
local orig_apply = inst2.apply_received
inst2.apply_received = function() return { errors = { "ai_notes: write_failed" } } end
local api55 = {
    owner_mailbox = function() return true, { count = 1, items = { mkitem(5) } } end,
    get = function(_, id)
        return true, { v = 1, id = id, from = { label = "A" }, scope = {}, counts = {},
            files = { { index = 1, kind = "ai_notes", name = "x.md", size = 3, sha256 = ("a"):rep(64) } },
            total_bytes = 3, expires_at = os.time() + 3600 }
    end,
    get_file = function() return true end,
    owner_ack = function() ack55 = true; return true end,
}
local st55 = inst2:_owner_pull(api55, { auto = true, books = false })
inst2.apply_received = orig_apply
check(st55 and st55.retry == 1 and ack55 == false,
    "I55: áp lỗi → KHÔNG ack (giữ gói, không mất dữ liệu)")

-- I56: tắt "Vị trí" → gói vị trí bị BỎ (không tải/áp) nhưng vẫn ack
local getf56, ack56 = 0, false
local api56 = {
    owner_mailbox = function() return true, { count = 1, items = { mkitem(6) } } end,
    get = function(_, id)
        return true, { v = 1, id = id, from = { label = "A" }, scope = {}, counts = {},
            files = { { index = 1, kind = "position", name = "p.json", size = 3,
                sha256 = ("a"):rep(64), book_md5 = ("1"):rep(32) } },
            total_bytes = 3, expires_at = os.time() + 3600 }
    end,
    get_file = function() getf56 = getf56 + 1; return true end,
    owner_ack = function() ack56 = true; return true end,
}
local old_pos_toggle = inst2.cfg.sync_position
inst2.cfg.sync_position = false
local st56 = inst2:_owner_pull(api56, { auto = true, books = false })
inst2.cfg.sync_position = old_pos_toggle
check(st56 and st56.dropped == 1 and getf56 == 0 and ack56 == true,
    "I56: tắt Vị trí → không tải/không áp, chỉ ack (tôn trọng Thành phần đồng bộ)")

-- I57: đang đọc → vị trí để pending, KHÔNG áp (notes vẫn áp)
local nb = "b" .. ("2"):rep(31)
Merge.stage(nb, "position", '{"xpointer":"/body/p1","page":3,"datetime":"2026-11-21 10:00:00"}')
local ui_read = { document = { file = "/tmp/opencode/dummy.epub" },
    doc_settings = { readSetting = function(_, k) return k == "partial_md5_checksum" and nb or nil end } }
inst2.ui = ui_read
inst2:apply_received({ from = { label = "A" }, files = {} }, {})
check(Merge.has_pending(nb) == true,
    "I57: đang đọc → vị trí KHÔNG áp (không nhảy trang), vẫn chờ mở sách")
Merge.apply_pending(ui_read, nb, { skip = { position = true } })
check(Merge.has_pending(nb) == true, "I57b: apply_pending(skip position) giữ nguyên pending")
inst2.ui = {}

-- I58: vị trí remote CŨ hơn lần đọc local → "stale" (bỏ, không lỗi)
local R = ROOT .. "/stale_case"
Util.ensure_dir(R .. "/book.epub.sdr")
Util.write_atomic(R .. "/book.epub", "x")
Util.write_atomic(R .. "/book.epub.sdr/metadata.lua", "return {}")
local ui_stale = { document = { file = R .. "/book.epub" } }
local r58, e58 = Merge.apply_position(ui_stale, {
    xpointer = "/body/old", page = 1, datetime = "2000-01-01 00:00:00" })
check(r58 == nil and e58 == "stale", "I58: vị trí cũ hơn lần đọc local → bỏ (stale)")

-- I59: sau khi áp dữ liệu nhận → cập nhật dấu đã đẩy (chống echo)
local eb = inst2.cfg.ebooks_dir .. "/Echo.epub"
Util.write_atomic(eb, "ECHO-BOOK")
local emd5 = Util.partial_md5(eb)
inst2.cfg.pushed_index = {}
inst2.ui = { annotation = { annotations = {
    { page = 1, pos1 = "/body/e1", datetime = "2026-11-21 10:00:00" },
} } }
inst2:_refresh_sigs_after_apply(
    { files = { { kind = "annotations", book_md5 = emd5 } } },
    { [emd5] = eb }, { annotations = 1 }, ROOT .. "/rf_tmp",
    { ai = nil, notes = { [emd5] = "" }, pos = {} })
inst2.ui = {}
check(inst2.cfg.pushed_index[emd5] ~= nil
    and type(inst2.cfg.pushed_index[emd5].notes) == "string",
    "I59: sau khi áp → lưu dấu đã đẩy (không đẩy ngược dữ liệu vừa nhận)")

-- I60: ưu tiên PERCENT (xpointer từ máy khác có thể không tìm thấy) + lưu vị trí thực
local ev60 = {}
-- LƯU Ý Lua 5.1: không dùng `local ev60, ds60 = {}, { ... ev60 ... }` (closure sẽ bắt global)
local ds60 = { saveSetting = function(_, k, v) ev60["ds:" .. k] = v end }
local ui60 = {
    doc_settings = ds60,
    saveSettings = function() end,
    document = { getXPointer = function() return "/body/cur" end },
    handleEvent = function(_, ev) ev60[#ev60 + 1] = ev.handler; return true end,
    rolling = { current_page = 400 },
}
local r60 = Merge.apply_position(ui60, {
    xpointer = "/body/dead", page = 99, percent = 0.25,
    datetime = "2026-11-21 10:00:00" })
check(r60 and r60.how == "percent" and ev60[1] == "onGotoPercent",
    "I60: ưu tiên percent (ổn định giữa các máy) thay vì xpointer")
check(ev60["ds:last_page"] == 400 and ev60["ds:last_xpointer"] == "/body/cur",
    "I60b: lưu vị trí THỰC sau khi nhảy (không ghi số trang ảo)")

-- I61: nhận gói AI khi CÓ ghi chú chưa gửi → KHÔNG ghi đè pushed_ai (không nuốt dữ liệu)
local aidir = DS_DATA .. "/ai-notes"
Util.ensure_dir(aidir)
Util.write_atomic(aidir .. "/t.md", "# T\n\n## 10:00 · x\n\nnoi dung\n")
local sig_now = inst2:_sig_ai(ROOT .. "/ai_tmp")
inst2.cfg.pushed_ai = "PUSHED_OLD"
inst2:_refresh_sigs_after_apply(
    { files = { { kind = "ai_notes", name = "t.md" } } }, {}, { ai_notes = 1 },
    ROOT .. "/ai_tmp", { ai = sig_now, notes = {}, pos = {} })
check(inst2.cfg.pushed_ai == "PUSHED_OLD",
    "I61: có ghi chú AI CHƯA gửi → refresh KHÔNG đánh dấu đã gửi (không mất note)")

-- I62: không có thay đổi chưa gửi (before.ai == pushed) → cập nhật để chống echo
inst2.cfg.pushed_ai = "SAME"
inst2:_refresh_sigs_after_apply(
    { files = { { kind = "ai_notes", name = "t.md" } } }, {}, { ai_notes = 1 },
    ROOT .. "/ai_tmp", { ai = "SAME", notes = {}, pos = {} })
check(inst2.cfg.pushed_ai == sig_now,
    "I62: không có thay đổi chưa gửi → cập nhật dấu đã đẩy (chống echo)")

-- I63: sách đang mở → Scan đọc annotations LIVE (highlight chưa flush .sdr vẫn thấy)
local live_book = inst2.cfg.ebooks_dir .. "/Live.epub"
Util.write_atomic(live_book, "LIVE-BOOK")
local live_ui = { annotation = { annotations = {
    { page = 1, pos1 = "/body/p1", datetime = "2026-11-21 10:00:00" },
} } }
local litems = Scan.for_book(live_book, { annotations = true }, ROOT .. "/live_tmp", { ui = live_ui })
check(litems and #litems == 1,
    "I63: đọc highlight từ bộ nhớ LIVE khi sách đang mở (không phụ thuộc .sdr đã flush)")

-- I64: sách NHẬN từ nhóm → đánh dấu "đã có" → KHÔNG đẩy lại (R1)
local srcbook = ROOT .. "/src_newbook.epub"
Util.write_atomic(srcbook, "BRAND-NEW-BOOK-CONTENT")
local nbm = Util.partial_md5(srcbook)
local ack64 = false
local api64 = {
    owner_mailbox = function()
        return true, { count = 1, items = { { id = "12345678-8888-4777-8666-555555555555",
            from = { label = "A" } } } }
    end,
    get = function(_, id)
        return true, { v = 1, id = id, from = { label = "A" }, scope = { book = true }, counts = {},
            files = { { index = 1, kind = "book", name = "NewBook.epub", size = 20,
                book_md5 = nbm, book_key_kind = "content", book_title = "NewBook" } },
            total_bytes = 20, expires_at = os.time() + 3600 }
    end,
    get_file = function(_, _, _, dest) return Util.copy_file(srcbook, dest) end,
    owner_ack = function() ack64 = true; return true end,
}
inst2.cfg.pushed_index = inst2.cfg.pushed_index or {}
inst2.cfg.pushed_index[nbm] = nil
local st64 = inst2:_owner_pull(api64, { books = true })
check(st64 and st64.books == 1, "I64: nhận được sách mới vào ebooks")
check(ack64 == true and inst2.cfg.pushed_index[nbm] and inst2.cfg.pushed_index[nbm].book == true,
    "I64b: sách nhận từ nhóm được đánh dấu ĐÃ CÓ (không đẩy lại lần sau)")

-- I65: _ebooks_scan báo skipped (đuôi lạ / quá lớn) thay vì im lặng
Util.write_atomic(inst2.cfg.ebooks_dir .. "/notabook.apk", "x")
local eb65, sk65 = inst2:_ebooks_scan()
check(type(sk65) == "table" and (sk65.ext or 0) >= 1,
    "I65: _ebooks_scan trả skipped.ext cho file không phải sách")
check(#eb65 >= 1, "I65b: vẫn trả danh sách sách hợp lệ")

-- I66: _clear_book_flags bỏ cờ đã gửi (phục vụ 'Đẩy lại sách')
inst2.cfg.pushed_index[nbm].book = true
inst2:_clear_book_flags()
check(inst2.cfg.pushed_index[nbm] and inst2.cfg.pushed_index[nbm].book == false,
    "I66: _clear_book_flags bỏ book=true để đẩy lại sách")

-- I67: _find_books_dir gợi ý thư mục khác đang có sách
local olddir67 = inst2.cfg.ebooks_dir
local empty67 = ROOT .. "/empty_eb"
Util.ensure_dir(empty67)
Util.ensure_dir(ROOT .. "/data/ebooks")
Util.write_atomic(ROOT .. "/data/ebooks/alt.epub", "ALT-BOOK")
inst2.cfg.ebooks_dir = empty67
local alt67, n67 = inst2:_find_books_dir()
check(alt67 ~= nil and (n67 or 0) >= 1,
    "I67: thư mục rỗng → tìm được thư mục khác có sách (" .. tostring(alt67) .. ")")
inst2.cfg.ebooks_dir = olddir67

-- I68: upload theo KHỐI (256KB — FIX 14/12) cho file lớn — ghép đúng nội dung
local parts68, fin68 = {}, 0
local api68 = {
    put_part = function(_, _id, _idx, n, path, _size)
        parts68[n] = Util.read_file(path)
        return true
    end,
    finish_parts = function() fin68 = fin68 + 1; return true end,
    put_file = function() return true end,
}
local big68 = ROOT .. "/big.bin"
local content68 = string.rep("A", 1024 * 1024) .. string.rep("B", 1024 * 1024) .. string.rep("C", 300000)
Util.write_atomic(big68, content68)
local ok68 = inst2:_upload_item(api68, "pkg68",
    { index = 1, path = big68, size = #content68 }, ROOT .. "/up-tmp")
check(ok68 == true and fin68 == 1,
    "I68: file lớn → upload theo khối + finish")
local expect68 = math.ceil(#content68 / (256 * 1024))
check(#parts68 == expect68 and table.concat(parts68) == content68,
    "I68b: ghép " .. expect68 .. " khối 256KB = đúng nội dung file (2.24MB)")

-- I70–I72: cách nhận vị trí (percent / highlight cuối / tự động)
local function mkuihl()
    local ev = {}
    return {
        ev = ev,
        doc_settings = { saveSetting = function() end },
        saveSettings = function() end,
        document = { getXPointer = function() return "/body/after" end },
        rolling = { current_page = 5 },
        handleEvent = function(_, e) ev[#ev + 1] = { h = e.handler, args = e.args }; return true end,
    }
end
-- I70: mode="highlight" → luôn dùng highlight cuối (xpointer)
local u70 = mkuihl()
local r70 = Merge.apply_position(u70, { xpointer = "/body/pos", page = 100, percent = 0.1,
    highlight_xpointer = "/body/hl", highlight_page = 6, datetime = "2026-11-21 10:00:00" },
    { mode = "highlight" })
check(r70 and r70.how == "highlight-xpointer" and u70.ev[1].args[1] == "/body/hl",
    "I70: mode=highlight → nhảy theo highlight cuối (xpointer)")

-- I71: auto + highlight Ở XA → dùng %
local u71 = mkuihl()
local r71 = Merge.apply_position(u71, { xpointer = "/body/pos", page = 100, percent = 0.1,
    highlight_xpointer = "/body/hl", highlight_page = 6, datetime = "2026-11-21 10:00:00" },
    { mode = "auto" })
check(r71 and r71.how == "percent",
    "I71: auto + highlight Ở XA (6 vs 100) → dùng % (không nhảy lùi xa)")

-- I72: auto + highlight GẦN → dùng highlight
local u72 = mkuihl()
local r72 = Merge.apply_position(u72, { xpointer = "/body/pos", page = 5, percent = 0.1,
    highlight_xpointer = "/body/hl", highlight_page = 5, datetime = "2026-11-21 10:00:00" },
    { mode = "auto" })
check(r72 and r72.how == "highlight-xpointer",
    "I72: auto + highlight GẦN (5 vs 5) → dùng highlight (chính xác)")

inst2:save_cfg()
local inst4 = setmetatable({ ui = {}, busy = false }, { __index = Syncbox })
inst4.cfg = inst4:load_cfg()
check(inst4.cfg.owner_id == inst2.cfg.owner_id, "I46: lưu owner_id")
check(inst4.cfg.ebooks_dir == inst2.cfg.ebooks_dir, "I47: lưu ebooks_dir")
check(tonumber(inst4.cfg.sync_minutes) ~= nil, "I48: lưu sync_minutes")

end -- I. main / ui

--------------------------------------------------------------------------------
-- J. an toàn / đóng gói
--------------------------------------------------------------------------------

local files = {
    "_meta.lua", "main.lua", "api.lua", "scan.lua", "merge.lua", "ui.lua", "sb_util.lua",
}
local missing = 0
for _i = 1, #files do
    if read_all(PLUGIN .. "/" .. files[_i]) == nil then missing = missing + 1 end
end
check(missing == 0, "J1: đủ 7 file plugin")
check(read_all(PLUGIN .. "/util.lua") == nil, "J2: KHÔNG còn util.lua (tránh trùng core util)")

local main_src = read_all(PLUGIN .. "/main.lua") or ""
local scan_src = read_all(PLUGIN .. "/scan.lua") or ""
local merge_src = read_all(PLUGIN .. "/merge.lua") or ""

check(main_src:find("settings.reader.lua", 1, true) == nil, "J3: không đụng settings.reader.lua")
check(main_src:find("api_key", 1, true) == nil, "J4: không sync API key")
check(scan_src:find("ai%-notes") ~= nil or scan_src:find("ai-notes", 1, true) ~= nil, "J5: scan đọc ai-notes")
check(scan_src:find("pagestrokes", 1, true) ~= nil, "J6: scan có pagestrokes")
check(merge_src:find("MAX_PAGES", 1, true) ~= nil, "J7: merge có cap số trang")

-- mọi `_()` phải có require gettext; không dùng `_` làm biến vòng lặp
local bad_gettext, bad_loop = 0, 0
for _i = 1, #files do
    local src = read_all(PLUGIN .. "/" .. files[_i]) or ""
    if src:find("_(", 1, true) and not src:find('require("gettext")', 1, true) then
        bad_gettext = bad_gettext + 1
    end
    if src:find("for _ ,", 1, true) or src:find("for _,", 1, true) then
        bad_loop = bad_loop + 1
    end
end
check(bad_gettext == 0, "J8: file dùng _() đều có require gettext")
check(bad_loop == 0, "J9: không dùng `_` làm biến vòng lặp (shadow gettext)")

check(Util.DEFAULT_BASE_URL:match("^https://") ~= nil, "J10: BASE_URL mặc định https")
check(Util.DEFAULT_BASE_URL == "https://synccbox.w2weertkl.workers.dev",
    "J11: BASE_URL trỏ server production (synccbox — 3 chữ c)")
check(main_src:find("_arm_poll", 1, true) ~= nil, "J12: main có lịch tự kiểm tra hộp thư")
check(main_src:find("scheduleIn", 1, true) ~= nil, "J13: dùng UIManager:scheduleIn cho poll")
check(main_src:find("recent_codes", 1, true) == nil, "J14: không còn luồng mã cũ")
check(main_src:find("v1/inbox", 1, true) == nil, "J15: không còn endpoint inbox cũ")
check(main_src:find("CURRENT ~= self", 1, true) ~= nil,
    "J16: timer chống nhân đôi (instance cũ bị bỏ)")
check(main_src:find("↑ Gửi lên nhóm", 1, true) ~= nil
    and main_src:find("↓ Tải về từ nhóm", 1, true) ~= nil
    and main_src:find("↑↓ Gửi + Tải ngay", 1, true) ~= nil,
    "J19: menu có 3 nút rõ nghĩa: Gửi lên / Tải về / Gửi+Tải")
check(main_src:find("function Syncbox:onSyncUp()", 1, true) ~= nil
    and main_src:find("function Syncbox:onSyncDown()", 1, true) ~= nil,
    "J20: có hàm sync 1 chiều (up/down)")
check(main_src:find("do_auto_sync(manual, dir)", 1, true) ~= nil
    and main_src:find('local do_pull = (dir ~= "up")', 1, true) ~= nil
    and main_src:find('local do_push = (dir ~= "down")', 1, true) ~= nil,
    "J21: do_auto_sync có hướng up/down/both")
check(main_src:find("SYNC_DEFAULT = 60", 1, true) ~= nil,
    "J22: chu kỳ tự sync mặc định 60 phút (giảm tần suất gây lỗi)")
check(main_src:find("function Syncbox:onExit()", 1, true) ~= nil
    and main_src:find("function Syncbox:onCloseDocument()", 1, true) ~= nil,
    "J23: tự sync khi thoát app + khi đóng sách")
check(main_src:find("push_blocked", 1, true) ~= nil
    and main_src:find("rate_until", 1, true) ~= nil
    and main_src:find("tạm nghỉ GỬI", 1, true) ~= nil,
    "J24: rate_limited chỉ chặn GỬI 30 phút — tải về vẫn chạy")
check(scan_src:find("device_id = dev_id", 1, true) ~= nil
    and main_src:find("is_own", 1, true) ~= nil,
    "J25: manifest ghi UUID syncbox + pull bỏ qua gói của chính máy")
check(main_src:find('detail = " ["', 1, true) ~= nil,
    "J26: log ghi CHI TIẾT lỗi (không chỉ đếm)")
check(main_src:find("local function co_yield()", 1, true) ~= nil
    and main_src:find("local function run_co(", 1, true) ~= nil
    and main_src:find("coroutine.resume", 1, true) ~= nil,
    "J27: sync chạy coroutine, nhường UI sau mỗi request (chống ANR)")
check(main_src:find("_prompt_book_sync", 1, true) == nil
    and main_src:find("book_prompt_at", 1, true) == nil,
    "J28: KHÔNG còn hộp thoại 'Đồng bộ ngay?' (đỡ khó chịu khi 2 máy cùng đọc)")
check(main_src:find("pull_opts.max_books = 1", 1, true) ~= nil
    and main_src:find("pull_opts.max_packages = 8", 1, true) ~= nil,
    "J29: auto giới hạn 1 sách + 8 gói tải về mỗi lượt")
check(main_src:find("local push_opts = { books = manual, auto = not manual }", 1, true) ~= nil,
    "J30: auto KHÔNG đẩy file sách (tránh timeout/ANR) — chỉ 'Sync LÊN' tay mới đẩy sách")
check(main_src:find("pull_opts.max_book_bytes = 8 * 1024 * 1024", 1, true) ~= nil
    and main_src:find("push_opts.max_sends = 4", 1, true) ~= nil,
    "J31: auto bỏ qua sách >8MB (để tải tay) + tối đa 4 lần gửi/lượt")
check(main_src:find("net_retry", 1, true) ~= nil
    and main_src:find("UIManager:scheduleIn(90", 1, true) ~= nil,
    "J32: mạng lỗi lúc mở app → tự thử lại sau 90s (tối đa 3 lần)")
check(main_src:find("classify_pkg_errors", 1, true) ~= nil
    and main_src:find("KHÔNG ack", 1, true) ~= nil,
    "J33: áp lỗi tạm thời → KHÔNG ack (không mất dữ liệu)")
check(main_src:find("local enabled = {", 1, true) ~= nil
    and main_src:find("not enabled[f.kind]", 1, true) ~= nil,
    "J34: Thành phần đồng bộ áp cho CẢ nhận (không tải loại đã tắt)")
check(main_src:find("skip = { position = true }", 1, true) ~= nil,
    "J35: đang đọc → không áp vị trí (không nhảy trang)")
check(main_src:find("Chỉ HOÃN phần file sách", 1, true) ~= nil,
    "J36: gói có sách → chỉ hoãn phần SÁCH, ghi chú vẫn áp ngay")
check(main_src:find("_refresh_sigs_after_apply", 1, true) ~= nil,
    "J37: cập nhật dấu đã đẩy sau khi nhận (chống echo)")
check(main_src:find("local function friendly_error", 1, true) ~= nil
    and main_src:find("friendly_error(errs[1])", 1, true) ~= nil,
    "J38: lỗi hiện lý do dễ hiểu (không chỉ đếm số)")
check(main_src:find("local function progress(txt)", 1, true) ~= nil
    and main_src:find("Đang tải gói %d/%d", 1, true) ~= nil,
    "J39: hiện TIẾN ĐỘ khi đồng bộ tay")
check(main_src:find("-- Đang đọc sách → KHÔNG hiện hộp thoại", 1, true) ~= nil,
    "J40: không popup 'Có gói mới' khi đang đọc")
check(read_all(PLUGIN .. "/sb_util.lua"):find('os.date("%H:%M:%S ")', 1, true) ~= nil,
    "J41: mọi dòng nhật ký có GIỜ")
check(main_src:find("function Syncbox:_flush_open_doc", 1, true) ~= nil
    and main_src:find("self:_flush_open_doc()", 1, true) ~= nil,
    "J43: flush sách đang mở trước khi quét (highlight chưa ghi .sdr vẫn được gửi)")
check(main_src:find("function Syncbox:_queue_quick_push", 1, true) ~= nil
    and main_src:find("function Syncbox:onAnnotationsModified", 1, true) ~= nil
    and main_src:find("function Syncbox:onSyncboxDirty", 1, true) ~= nil
    and main_src:find("< 300", 1, true) ~= nil,
    "J44: gửi nhanh sau khi lưu ghi chú/highlight, tối đa 1 lần/5 phút")
check(main_src:find("có thay đổi nhưng chưa gửi được", 1, true) ~= nil
    and main_src:find("UI.notify(text, 8)", 1, true) ~= nil,
    "J45: tổng kết dạng toast (không chặn đọc) + cảnh báo khi có thay đổi chưa gửi")
check(main_src:find("check(ai:%s notes:%d pos:%d book:%d bready:%d balready:%d bskip:%d)", 1, true) ~= nil,
    "J46: log có check(ai/notes/pos/book + bready/balready/bskip) để chẩn đoán")
check(main_src:find("function Syncbox:_sig_notes", 1, true) ~= nil
    and main_src:find("function Syncbox:_sig_ai", 1, true) ~= nil
    and main_src:find("function Syncbox:_sig_pos", 1, true) ~= nil,
    "J47: chữ ký nội dung dùng chung (push & refresh) — không lệch logic")
check(main_src:find("pcall(function() Util.ensure_dir(self:ebooks_dir()) end)", 1, true) ~= nil,
    "J48: tạo sẵn thư mục ebooks khi nạp plugin (máy mới thấy thư mục)")
check(main_src:find("function Syncbox:_find_books_dir", 1, true) ~= nil
    and main_src:find("Dùng thư mục này để đồng bộ?", 1, true) ~= nil,
    "J49: gợi ý đổi thư mục khi thư mục ebooks đang rỗng")
check(main_src:find("function Syncbox:onForcePushBooks", 1, true) ~= nil
    and main_src:find("Đẩy lại sách lên nhóm…", 1, true) ~= nil
    and main_src:find("function Syncbox:_clear_book_flags", 1, true) ~= nil,
    "J50: có 'Đẩy lại sách lên nhóm' (bỏ cờ book=true)")
check(main_src:find("không có sách trong %s", 1, true) ~= nil
    and main_src:find("sách đã gửi trước đó", 1, true) ~= nil,
    "J51: toast nói RÕ lý do (không có sách / đã gửi trước đó)")
check(main_src:find("local PART_SIZE = 256 * 1024", 1, true) ~= nil
    and main_src:find("function Syncbox:_upload_item", 1, true) ~= nil
    and main_src:find("api:put_part", 1, true) ~= nil
    and main_src:find("api:finish_parts", 1, true) ~= nil,
    "J52: sách lớn upload theo khối 256KB + finish (mỗi request vừa sức trong 3.5s → không ANR, không timeout oan)")
check(main_src:find("self:_upload_item(api, created.id", 1, true) ~= nil
    and main_src:find("self:_upload_item(api, out.created.id", 1, true) ~= nil,
    "J53: dùng khối cho CẢ nhóm (owner) và gửi tay (friend)")
check(read_all(PLUGIN .. "/api.lua"):find("function Api:put_part", 1, true) ~= nil
    and read_all(PLUGIN .. "/api.lua"):find("function Api:finish_parts", 1, true) ~= nil,
    "J54: api có put_part/finish_parts")
check(main_src:find('perr.kind == "gone"', 1, true) ~= nil
    and main_src:find("api:put_file(pkg_id, it.index", 1, true) ~= nil,
    "J55: server CŨ (chưa có /part) → tự lùi về gửi 1 lần")
check(main_src:find("position_mode", 1, true) ~= nil
    and main_src:find("Cách nhận vị trí…", 1, true) ~= nil
    and read_all(PLUGIN .. "/ui.lua"):find("function UI.position_mode_dialog", 1, true) ~= nil,
    "J56: tùy chọn cách nhận vị trí (% / highlight cuối / tự động)")
check(main_src:find("mode = self.cfg.position_mode", 1, true) ~= nil,
    "J57: áp vị trí dùng position_mode của người dùng")

--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- K: file ops trong SAF tree (việc #5) — stub android mô phỏng bridge Kotlin
-- (eliteTreeFor: canonical trong tree mới cho qua; ngoài tree → 0).
--------------------------------------------------------------------------------
do
    local TROOT = ROOT .. "/tree"
    os.execute('rm -rf "' .. TROOT .. '" && mkdir -p "' .. TROOT .. '/sub"')
    local function w(p, s)
        local f = io.open(p, "wb"); f:write(s); f:close()
    end
    local function is_in(p)
        return p == TROOT or p:sub(1, #TROOT + 1) == TROOT .. "/"
    end
    package.preload["android"] = function()
        return {
            prop = { flavor = "elite" },
            getSafTreeRoot = function() return TROOT end,
            safListDir = function(path)
                if not is_in(path) then return "" end
                local h = io.popen('ls -a "' .. path .. '" 2>/dev/null')
                if not h then return "" end
                local out = {}
                for n in h:lines() do
                    if n ~= "." and n ~= ".." then
                        local isd = os.execute('test -d "' .. path .. "/" .. n .. '"') == 0
                        out[#out + 1] = (isd and "D" or "F") .. "\t" .. n .. "\t1\t1"
                    end
                end
                h:close()
                return table.concat(out, "\n")
            end,
            safDelete = function(path)
                if not is_in(path) or path == TROOT then return 0 end
                if os.execute('test -e "' .. path .. '"') ~= 0 then return -1 end
                if os.execute('rm -rf "' .. path .. '"') == 0 then return 1 end
                return -1
            end,
            safRename = function(path, new_name)
                if not is_in(path) or path == TROOT then return 0 end
                if not new_name or new_name == "" or new_name:find("/", 1, true)
                    or new_name == "." or new_name == ".." then return -1 end
                local dir = path:match("^(.*)/[^/]+$")
                if os.rename(path, dir .. "/" .. new_name) then return 1 end
                return -1
            end,
            safWriteFile = function(src, dest)
                if not is_in(dest) then return 0 end
                local fin = io.open(src, "rb")
                if not fin then return -1 end
                local fout = io.open(dest, "wb")
                if not fout then fin:close(); return -1 end
                fout:write(fin:read("*a")); fin:close(); fout:close()
                return 1
            end,
            safMkdir = function(path)
                if not is_in(path) then return 0 end
                if os.execute('mkdir -p "' .. path .. '"') == 0 then return 1 end
                return -1
            end,
        }
    end
    package.loaded["sb_util"] = nil
    local U2 = require("sb_util")

    -- K1: ngoài tree → os thật (FULL/LITE path)
    w(ROOT .. "/plain.txt", "x")
    check(U2.delete(ROOT .. "/plain.txt") == true, "K1: ngoài tree delete=os")
    check(os.execute('test -e "' .. ROOT .. '/plain.txt"') ~= 0, "K1: file ngoài đã mất")

    -- K2: trong tree delete file
    w(TROOT .. "/a.epub", "data-a")
    check(U2.delete(TROOT .. "/a.epub") == true, "K2: delete trong tree → true")
    check(os.execute('test -e "' .. TROOT .. '/a.epub"') ~= 0, "K2: file đã mất")

    -- K3: từ chối xoá root
    check(U2.delete(TROOT) == nil, "K3: delete root → refuse")
    check(os.execute('test -d "' .. TROOT .. '"') == 0, "K3: root còn nguyên")

    -- K4: traversal root/../outside KHÔNG lọt (file ngoài còn nguyên)
    w(ROOT .. "/outside.txt", "keep")
    local ok4 = U2.delete(TROOT .. "/../outside.txt")
    check(ok4 == nil, "K4: traversal delete → nil (err)")
    check(os.execute('test -f "' .. ROOT .. '/outside.txt"') == 0, "K4: file ngoài CÒN (không lọt root)")

    -- K5: rename trong tree
    w(TROOT .. "/old.epub", "r")
    check(U2.rename(TROOT .. "/old.epub", "new.epub") == true, "K5: rename → true")
    check(os.execute('test -f "' .. TROOT .. '/new.epub"') == 0, "K5: tên mới tồn tại")

    -- K6: tên chứa / được làm sạch thành basename (không lọt thư mục);
    -- tên ".." / "." / rỗng → từ chối
    check(U2.rename(TROOT .. "/new.epub", "sub/evil.epub") == true, "K6: tên có / được làm sạch")
    check(os.execute('test -f "' .. TROOT .. '/evil.epub"') == 0, "K6: file nằm cùng thư mục (không tạo sub/evil)")
    check(U2.rename(TROOT .. "/evil.epub", "..") == nil, "K6: tên .. → nil")

    -- K7: rename root → từ chối
    check(U2.rename(TROOT, "other") == nil, "K7: rename root → nil")

    -- K8: rename trong thư mục con (nested OK — renameDocument nhận mọi URI)
    w(TROOT .. "/sub/n.epub", "n")
    check(U2.rename(TROOT .. "/sub/n.epub", "m.epub") == true, "K8: rename nested → true")
    check(os.execute('test -f "' .. TROOT .. '/sub/m.epub"') == 0, "K8: tên mới trong sub")

    -- K9: move trong tree + dest_exists không ghi đè
    w(TROOT .. "/mv.epub", "mv")
    check(U2.move(TROOT .. "/mv.epub", TROOT .. "/sub/mv.epub") == true, "K9: move → true")
    check(os.execute('test -f "' .. TROOT .. '/sub/mv.epub"') == 0, "K9: đích có file")
    check(os.execute('test -e "' .. TROOT .. '/mv.epub"') ~= 0, "K9: nguồn đã mất")
    w(TROOT .. "/keep.epub", "k")
    check(U2.move(TROOT .. "/sub/mv.epub", TROOT .. "/keep.epub") == nil, "K9: move đè → nil")
    check(os.execute('test -f "' .. TROOT .. '/sub/mv.epub"') == 0, "K9: nguồn còn sau move đè fail")

    -- K10: move lọt root (src trong, dest ngoài) → từ chối, src còn
    check(U2.move(TROOT .. "/keep.epub", ROOT .. "/leak.epub") == nil, "K10: move lọt root → nil")
    check(os.execute('test -f "' .. TROOT .. '/keep.epub"') == 0, "K10: nguồn còn")
    check(os.execute('test -e "' .. ROOT .. '/leak.epub"') ~= 0, "K10: không rò file ra ngoài")

    -- K11: write_home (ghi home) — tên sạch, không ghi đè
    local d1 = U2.write_home("sach moi.epub", "DATA1")
    check(d1 ~= nil and os.execute('test -f "' .. d1 .. '"') == 0, "K11: write_home tạo file (" .. tostring(d1) .. ")")
    local d2 = U2.write_home("../evil.epub", "DATA2")
    check(d2 ~= nil and d2:find("%.%.") == nil, "K11: tên traversal được làm sạch")
    local d3 = U2.write_home("sach moi.epub", "DATA3")
    check(d3 ~= nil and d3 ~= d1, "K11: trùng tên → đánh số, không ghi đè")

    -- K12: delete thư mục đệ quy trong tree
    os.execute('mkdir -p "' .. TROOT .. '/d/in"')
    w(TROOT .. "/d/in/f.txt", "f")
    check(U2.delete(TROOT .. "/d") == true, "K12: delete thư mục đệ quy → true")
    check(os.execute('test -e "' .. TROOT .. '/d"') ~= 0, "K12: thư mục đã mất")

    -- K13: is_dir — thư mục / file / root / ngoài tree
    os.execute('mkdir -p "' .. TROOT .. '/dd"')
    w(TROOT .. "/ff.txt", "x")
    check(U2.is_dir(TROOT .. "/dd") == true, "K13: thư mục → true")
    check(U2.is_dir(TROOT .. "/ff.txt") == false, "K13: file → false")
    check(U2.is_dir(TROOT) == true, "K13: root tree → true")
    check(U2.is_dir(TROOT .. "/../outside.txt") == nil, "K13: ngoài tree → nil")

    -- K14: move file → THƯ MỤC (ngữ nghĩa mv file DIR/): file vào trong, nguồn mất
    w(TROOT .. "/tomove.epub", "epid")
    check(U2.move(TROOT .. "/tomove.epub", TROOT .. "/sub") == true, "K14: move vào thư mục → true")
    check(os.execute('test -f "' .. TROOT .. '/sub/tomove.epub"') == 0, "K14: file nằm TRONG sub")
    check(os.execute('test -e "' .. TROOT .. '/tomove.epub"') ~= 0, "K14: nguồn mất")

    -- K15: copy_file file → THƯ MỤC: file vào trong, nguồn còn
    w(TROOT .. "/tocopy.epub", "cpd")
    check(U2.copy_file(TROOT .. "/tocopy.epub", TROOT .. "/dd") == true, "K15: copy vào thư mục → true")
    check(os.execute('test -f "' .. TROOT .. '/dd/tocopy.epub"') == 0, "K15: bản copy TRONG dd")
    check(os.execute('test -f "' .. TROOT .. '/tocopy.epub"') == 0, "K15: nguồn còn")

    -- K16: move file → full path: dest_exists chặn ghi đè
    w(TROOT .. "/a1.txt", "1")
    w(TROOT .. "/a2.txt", "2")
    check(U2.move(TROOT .. "/a1.txt", TROOT .. "/sub/a1.txt") == true, "K16: move full path → true")
    check(U2.move(TROOT .. "/a2.txt", TROOT .. "/sub/a1.txt") == nil, "K16: đè file có sẵn → nil")
    check(os.execute('test -f "' .. TROOT .. '/a2.txt"') == 0, "K16: nguồn còn sau đè fail")
end

print(string.format("RESULT: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
print("SYNCBOX_VERIFY_OK")
os.exit(0)
