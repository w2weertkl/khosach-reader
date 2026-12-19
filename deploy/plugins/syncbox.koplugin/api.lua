--[[--
api.lua — HTTP(S) client cho Syncbox Worker (Cloudflare) — v2.

Hợp đồng:
  local api = Api.new{ base_url = "https://..." }
  api:health()                                   -> true, {ok=...} | nil, err
  api:register(device_id, label, token)          -> true, {ok} | nil, err   -- khai báo token đọc hộp thư
  api:send(to_device, manifest)                  -> true, {id, expires_at} | nil, err
  api:publish(title, note, manifest)             -> true, {id, expires_at} | nil, err
  api:mailbox(device_id, token)                  -> true, {items={...}, count=n} | nil, err
  api:shelf(offset)                              -> true, {items={...}, next_offset} | nil, err
  api:put_file(id, index, path, sha, size)       -> true, {} | nil, err
  api:commit(id)                                 -> true, {counts=...} | nil, err
  api:get(id)                                    -> true, manifest | nil, err
  api:get_file(id, index, dest, size, sha)       -> true, {path,size} | nil, err
  api:ack(id, action, device_id, token)          -> true, {} | nil, err     -- chỉ gói hộp thư

err = { kind = "network"|"gone"|"too_large"|"rate_limited"|"conflict"|"invalid"|"forbidden"|"local"|"http",
        status = <http code>, code = <mã server>, reason = <lý do>, message = <chi tiết> }

- Retry 2 lần cho lỗi mạng / 5xx (backoff 1s, 2s); KHÔNG retry 4xx.
- Dùng socketutil:set_timeout + reset_timeout (bắt buộc theo cặp).
- HTTPS: socket.http trong build này tự dùng LuaSec (build/common/socket/http.lua).

@module syncbox (api)
]]

local socket = require("socket")
local http = require("socket.http")
local ltn12 = require("ltn12")
local socketutil = require("socketutil")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Util = require("sb_util")

local Api = {}
Api.__index = Api

local ERROR_KINDS = {
    network = "network", gone = "gone", too_large = "too_large",
    rate_limited = "rate_limited", conflict = "conflict",
    invalid = "invalid", forbidden = "forbidden",
    local_ = "local", http = "http",
}

local function kind_for_status(status)
    if status == 400 then return "invalid" end
    if status == 403 then return "forbidden" end
    if status == 404 then return "gone" end
    if status == 409 then return "conflict" end
    if status == 413 then return "too_large" end
    if status == 429 then return "rate_limited" end
    return "http"
end

function Api.new(opts)
    opts = opts or {}
    local base = tostring(opts.base_url or ""):gsub("/+$", "")
    return setmetatable({
        base_url = base,
        block_timeout = opts.block_timeout or 15,
        total_timeout = opts.total_timeout or 120,
        download_block = opts.download_block or 20,
        download_total = opts.download_total or 180,
        retries = tonumber(opts.retries) or 3,
        retry_hook = opts.retry_hook, -- FIX 14/12: hook backoff tùy chọn (xem _retry)
    }, Api)
end

function Api:_url(path)
    return self.base_url .. path
end

--- 1 request. Trả true, body_table | nil, err
function Api:_request(opts)
    if self.base_url == "" then
        return nil, { kind = "local", message = "no_base_url" }
    end
    local sink = {}
    local req = {
        url = self:_url(opts.path),
        method = opts.method,
        headers = opts.headers or {},
        sink = socketutil.table_sink(sink),
        redirect = false,
    }
    if opts.body then
        req.headers["Content-Length"] = tostring(#opts.body)
        req.source = ltn12.source.string(opts.body)
    elseif opts.file then
        -- E6f: elite/tree: io.open path ảo = Permission denied → resolve sang
        -- bản copy cache qua bridge TRƯỚC khi mở + đo size (Android 16 cả stat
        -- trực tiếp cũng fail). Ngoài tree/khác flavor: native_path trả nguyên.
        local fpath = opts.file
        if Util.native_path then fpath = Util.native_path(opts.file) or opts.file end
        local f, ferr = io.open(fpath, "rb")
        if not f then return nil, { kind = "local", message = tostring(ferr or "open_failed") } end
        req.headers["Content-Length"] = tostring(opts.file_size or lfs.attributes(fpath, "size") or 0)
        req.source = ltn12.source.file(f)
    end

    socketutil:set_timeout(self.block_timeout, self.total_timeout)
    local okcall, code, headers, status = pcall(function()
        return socket.skip(1, http.request(req))
    end)
    socketutil:reset_timeout()

    if not okcall then
        return nil, { kind = "network", message = tostring(code) }
    end
    if type(code) ~= "number" then
        return nil, { kind = "network", message = tostring(status or headers or code or "no_response") }
    end

    local text = table.concat(sink)
    local data
    if text ~= "" then
        local decoded = Util.json_decode(text)
        if type(decoded) == "table" then data = decoded end
    end

    if code >= 200 and code <= 299 then
        return true, data or {}
    end

    local kind = kind_for_status(code)
    local err = {
        kind = kind,
        status = code,
        code = data and data.error,
        reason = data and data.reason,
        message = data and data.message,
    }
    if code >= 500 then err.kind = "http" end
    logger.warn(string.format("syncbox api: %s %s -> %d %s",
        opts.method or "?", opts.path or "?", code, tostring(err.code or "")))
    return nil, err
end

--- Retry cho network / 5xx. fn trả true,data | nil,err
function Api:_retry(fn)
    local last
    local max_try = tonumber(self.retries) or 3
    if max_try < 1 then max_try = 1 end
    for attempt = 1, max_try do
        local pok, res, extra = pcall(fn)
        if not pok then
            return nil, { kind = "local", message = tostring(res) }
        end
        if res then return true, extra end
        last = extra
        local retryable = extra and (extra.kind == "network" or (tonumber(extra.status) or 0) >= 500)
        if not retryable or attempt >= max_try then return nil, extra end
        -- FIX 14/12: autosync có retry_hook = co_yield (nhường UI, KHÔNG ngủ) —
        -- socket.sleep trong luồng chính = chặn UI, thử nhiều lần là ANR thật.
        -- Hook trả true = đã tự xử lý backoff → bỏ qua sleep; false/lỗi → sleep như cũ.
        local handled = false
        if type(self.retry_hook) == "function" then
            local pok, res = pcall(self.retry_hook)
            handled = pok and res == true
            if not pok then logger.warn("syncbox api: retry_hook lỗi: " .. tostring(res)) end
        end
        if not handled then pcall(socket.sleep, attempt) end
    end
    return nil, last
end

function Api:health()
    return self:_retry(function()
        return self:_request({ method = "GET", path = "/v1/health" })
    end)
end

function Api:register(device_id, label, token)
    return self:_retry(function()
        local body, jerr = Util.json_encode({
            device_id = device_id, label = label or "", token = token,
        })
        if not body then return nil, { kind = "local", message = tostring(jerr) } end
        return self:_request({
            method = "POST",
            path = "/v1/register",
            body = body,
            headers = { ["Content-Type"] = "application/json" },
        })
    end)
end

local function post_json(api, path, payload)
    return api:_retry(function()
        local body, jerr = Util.json_encode(payload)
        if not body then return nil, { kind = "local", message = tostring(jerr) } end
        return api:_request({
            method = "POST",
            path = path,
            body = body,
            headers = { ["Content-Type"] = "application/json" },
        })
    end)
end

--- Gửi riêng cho 1 UUID (vào hộp thư của máy nhận).
function Api:send(to_device, manifest)
    return post_json(self, "/v1/send", { to_device = to_device, manifest = manifest })
end

--- Đăng lên Trang tổng (công khai 48h) — title bắt buộc, note tuỳ ý.
function Api:publish(title, note, manifest)
    return post_json(self, "/v1/publish", { title = title, note = note or "", manifest = manifest })
end

--- Hộp thư của máy này (cần token). Trả {items, count}.
function Api:mailbox(device_id, token)
    return self:_retry(function()
        return self:_request({
            method = "GET",
            path = "/v1/mailbox?device=" .. device_id .. "&token=" .. token,
        })
    end)
end

--- Kệ công khai (không cần token). Trả {items, count, next_offset}.
function Api:shelf(offset)
    return self:_retry(function()
        return self:_request({
            method = "GET",
            path = "/v1/shelf?offset=" .. tostring(offset or 0),
        })
    end)
end

-- ---------------------------------------------------------------------------
-- Owner Sync (v2.2) — nhiều máy cùng 1 chủ
-- ---------------------------------------------------------------------------

function Api:owner_create(device_id, token, label)
    return post_json(self, "/v1/owner/create", {
        device_id = device_id, token = token, label = label or "",
    })
end

function Api:owner_join(owner_id, owner_secret, device_id, token, label)
    return post_json(self, "/v1/owner/register", {
        owner_id = owner_id, owner_secret = owner_secret,
        device_id = device_id, token = token, label = label or "",
    })
end

function Api:owner_mailbox(owner_id, device_id, token)
    return self:_retry(function()
        return self:_request({
            method = "GET",
            path = "/v1/owner/mailbox?owner_id=" .. owner_id
                .. "&device_id=" .. device_id .. "&token=" .. token,
        })
    end)
end

function Api:owner_devices(owner_id, device_id, token)
    return self:_retry(function()
        return self:_request({
            method = "GET",
            path = "/v1/owner/devices?owner_id=" .. owner_id
                .. "&device_id=" .. device_id .. "&token=" .. token,
        })
    end)
end

function Api:owner_push(owner_id, device_id, token, title, note, manifest)
    return post_json(self, "/v1/owner/push", {
        owner_id = owner_id, device_id = device_id, token = token,
        title = title, note = note or "", manifest = manifest,
    })
end

function Api:owner_ack(pkg_id, owner_id, device_id, token)
    return post_json(self, "/v1/pkg/" .. pkg_id .. "/owner-ack", {
        owner_id = owner_id, device_id = device_id, token = token,
    })
end

function Api:put_file(id, index, path, sha, size)
    return self:_retry(function()
        local headers = { ["Content-Type"] = "application/octet-stream" }
        if sha and sha ~= "" then headers["X-Sha256"] = sha end -- sách: integrity = book_md5
        return self:_request({
            method = "PUT",
            path = "/v1/pkg/" .. id .. "/f/" .. tostring(index),
            file = path,
            file_size = size,
            headers = headers,
        })
    end)
end

--- Upload 1 KHỐI của file lớn (n = 1..N).
function Api:put_part(id, index, n, path, size)
    return self:_retry(function()
        return self:_request({
            method = "PUT",
            path = "/v1/pkg/" .. id .. "/f/" .. tostring(index) .. "/part/" .. tostring(n),
            file = path,
            file_size = size,
            headers = { ["Content-Type"] = "application/octet-stream" },
        })
    end)
end

--- Ghép các khối thành file cuối (server kiểm size/sha).
function Api:finish_parts(id, index)
    return self:_retry(function()
        return self:_request({
            method = "POST",
            path = "/v1/pkg/" .. id .. "/f/" .. tostring(index) .. "/finish",
            body = "{}",
            headers = { ["Content-Type"] = "application/json" },
        })
    end)
end

function Api:commit(id)
    return self:_retry(function()
        return self:_request({
            method = "POST",
            path = "/v1/pkg/" .. id .. "/commit",
            body = "{}",
            headers = { ["Content-Type"] = "application/json" },
        })
    end)
end

function Api:get(id)
    return self:_retry(function()
        return self:_request({ method = "GET", path = "/v1/pkg/" .. id })
    end)
end

function Api:ack(id, action, device_id, token)
    return post_json(self, "/v1/pkg/" .. id .. "/ack", {
        action = action, device_id = device_id, token = token,
    })
end

function Api:get_file(id, index, dest, expect_size, expect_sha)
    return self:_retry(function()
        local f, ferr = io.open(dest, "wb")
        if not f then return nil, { kind = "local", message = tostring(ferr or "open_failed") } end

        socketutil:set_timeout(self.download_block, self.download_total)
        local okcall, code, headers, status = pcall(function()
            return socket.skip(1, http.request({
                url = self:_url("/v1/pkg/" .. id .. "/f/" .. tostring(index)),
                method = "GET",
                sink = ltn12.sink.file(f),
                redirect = false,
            }))
        end)
        socketutil:reset_timeout()

        if not okcall then
            os.remove(dest)
            return nil, { kind = "network", message = tostring(code) }
        end
        if type(code) ~= "number" then
            os.remove(dest)
            return nil, { kind = "network", message = tostring(status or "no_response") }
        end
        if code < 200 or code > 299 then
            os.remove(dest)
            return nil, { kind = kind_for_status(code), status = code }
        end

        local size = lfs.attributes(dest, "size")
        if not size then
            os.remove(dest)
            return nil, { kind = "local", message = "write_failed" }
        end
        if expect_size and tonumber(expect_size) ~= size then
            os.remove(dest)
            return nil, { kind = "protocol", message = "size_mismatch" }
        end
        if expect_sha then
            local actual = Util.sha256_file(dest)
            if actual ~= expect_sha then
                os.remove(dest)
                return nil, { kind = "protocol", message = "sha_mismatch" }
            end
        end
        return true, { path = dest, size = size }
    end)
end

--- Chuỗi lỗi tiếng Việt cho UI.
function Api.error_text(err)
    if not err then return "Lỗi không rõ" end
    local kind = err.kind
    if kind == "network" then return "Không kết nối được máy chủ (kiểm tra mạng)" end
    if kind == "gone" then
        if err.reason == "expired" then return "Gói đã hết hạn (quá 48 giờ)" end
        if err.reason == "accepted" then return "Gói này đã được nhận rồi" end
        if err.reason == "rejected" then return "Gói này đã bị từ chối" end
        if err.reason == "not_ready" then return "Gói chưa sẵn sàng (máy gửi chưa tải xong)" end
        return "Gói không đúng hoặc đã hết hạn"
    end
    if kind == "forbidden" then
        if err.reason == "token_mismatch" then
            return "Máy này đã đăng ký bằng mã quyền truy cập khác (mất/thay cài đặt?) — hộp thư chỉ mở lại được sau khi gói cũ hết hạn 48 giờ"
        end
        if err.reason == "not_mailbox" then return "Không phải gói hộp thư (không nhận/từ chối được)" end
        return "Không có quyền (máy này chưa đăng ký nhận dữ liệu)"
    end
    if kind == "too_large" then return "Dữ liệu quá lớn" end
    if kind == "rate_limited" then return "Quá nhiều lượt hôm nay — thử lại sau" end
    if kind == "conflict" then
        if err.code == "incomplete" then return "Máy gửi chưa tải xong dữ liệu" end
        if err.code == "already" then return "Gói đã được xử lý" end
        return "Xung đột dữ liệu (thử lại)"
    end
    if kind == "invalid" then return "Máy chủ từ chối dữ liệu (sai định dạng)" end
    if kind == "protocol" then return "Dữ liệu tải về không khớp (thử lại)" end
    if kind == "local" then return "Lỗi máy: " .. tostring(err.message or "") end
    if err.status then return "Lỗi máy chủ (" .. tostring(err.status) .. ")" end
    return "Lỗi: " .. tostring(err.message or kind or "?")
end

return Api
