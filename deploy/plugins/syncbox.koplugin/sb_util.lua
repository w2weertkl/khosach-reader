--[[--
util.lua — tiện ích cho syncbox: đường dẫn, IO nguyên tử, hash, thời gian, log.

Nguyên tắc:
- Mọi ghi file người dùng: tmp → đọc lại kiểm → rename (atomic).
- Hash: sha256 qua ffi/sha2 (có sẵn trong build KOReader).
- Không log nội dung ghi chú/tên sách (chỉ mã sự kiện + số liệu).

@module syncbox (util)
]]

local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")

-- E5.4: bridge ghi SAF (elite). Ngoài elite / bridge thiếu → dùng io/lfs như cũ.
local ok_android, android = pcall(require, "android")
local function saf_on()
    return ok_android and android and android.prop
        and android.prop.flavor == "elite"
        and type(android.safWriteFile) == "function"
        and type(android.safMkdir) == "function"
end

local M = {}

-- URL Worker production (deploy 2026-11-20 — hoặc sửa qua SYNC → Cài đặt)
-- LƯU Ý tên: "synccbox" 3 chữ c (không phải "syncbox")
M.DEFAULT_BASE_URL = "https://synccbox.w2weertkl.workers.dev"

M.UUID_V4 = "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-4%x%x%x%-[89ab]%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$"

function M.data_dir() return DataStorage:getDataDir() .. "/syncbox" end
function M.tmp_dir() return M.data_dir() .. "/tmp" end
function M.pending_dir() return M.data_dir() .. "/pending" end

function M.ensure_dir(path)
    if type(path) ~= "string" or path == "" then return false end
    if saf_on() then
        local r = android.safMkdir(path)
        if r ~= 0 then return r == 1 end
    end
    if lfs.attributes(path, "mode") == "directory" then return true end
    local parts = {}
    for p in path:gmatch("[^/]+") do parts[#parts + 1] = p end
    local cur = path:sub(1, 1) == "/" and "" or "."
    for _i = 1, #parts do
        cur = cur .. "/" .. parts[_i]
        if lfs.attributes(cur, "mode") == nil then
            pcall(lfs.mkdir, cur)
        end
    end
    return lfs.attributes(path, "mode") == "directory"
end

--------------------------------------------------------------------------------
-- E6a — liệt kê thư mục qua SAF tree (elite)
-- Vì sao cần: lfs.dir/io.open KHÔNG hiểu SAF. Trên elite (không còn quyền
-- All-files) mọi path trong tree đều "Permission denied" → syncbox quét sách
-- thấy thư mục rỗng / báo lỗi. Bridge safListDir đã có (2-05 + UriExtensions.kt)
-- nên dùng nó khi path nằm trong tree, còn lại giữ nguyên lfs (FULL/LITE 0 đổi).
--------------------------------------------------------------------------------

--- ROOT của SAF tree đã chuẩn hoá (bỏ dấu "/" cuối). nil nếu không elite /
--- chưa grant tree / bridge thiếu / lỗi.
function M.tree_root()
    if not saf_on() then return nil end
    if type(android.getSafTreeRoot) ~= "function" then return nil end
    local ok, root = pcall(android.getSafTreeRoot)
    if not ok or type(root) ~= "string" or root == "" then return nil end
    return (root:gsub("/+$", ""))
end

--- path có nằm trong tree không (so khớp chuỗi đã chuẩn hoá cả 2 phía).
function M.in_tree(path)
    if type(path) ~= "string" or path == "" then return false end
    local root = M.tree_root()
    if not root then return false end
    local p = (path:gsub("/+$", ""))
    return p == root or p:sub(1, #root + 1) == root .. "/"
end

--- Liệt kê thư mục → mảng entry {name, mode, size, mtime}.
--- Trả mảng rỗng khi thư mục không tồn tại / không đọc được (KHÔNG raise).
function M.list_entries(path)
    local out = {}
    if type(path) ~= "string" or path == "" then return out end
    if M.in_tree(path) and type(android.safListDir) == "function" then
        local ok, raw = pcall(android.safListDir, path)
        if ok and type(raw) == "string" then
            for line in raw:gmatch("[^\n]+") do
                -- bridge trả "K\ttên\tsize\tmtime(ms)"; phòng hờ dòng ngắn "D\ttên"
                local kind, name, size, mtime =
                    line:match("^(%a)\t(.-)\t(-?%d+)\t(-?%d+)$")
                if not kind then
                    kind, name = line:match("^(%a)\t(.+)$")
                end
                if name then
                    out[#out + 1] = {
                        name = name,
                        mode = kind == "D" and "directory" or "file",
                        size = tonumber(size) or 0,
                        mtime = tonumber(mtime) or 0,
                    }
                end
            end
            return out
        end
        -- bridge lỗi → rơi xuống lfs như cũ
    end
    local ok, iter, dir_obj = pcall(lfs.dir, path)
    if not ok or type(iter) ~= "function" then return out end
    for name in iter, dir_obj do
        if name ~= "." and name ~= ".." then
            local full = path .. "/" .. name
            -- Dùng dạng (path, "aname") cho đúng chuẩn của plugin này
            -- (lfs.attributes(path) trả bảng — một số shim/đầu vào không có).
            out[#out + 1] = {
                name = name,
                mode = lfs.attributes(full, "mode"),
                size = lfs.attributes(full, "size") or 0,
                mtime = lfs.attributes(full, "modification") or 0,
            }
        end
    end
    return out
end

--- Danh sách tên thư mục con (đã loại "." / "..").
function M.list_dir(path)
    local names = {}
    for _i, e in ipairs(M.list_entries(path)) do
        names[#names + 1] = e.name
    end
    return names
end

--------------------------------------------------------------------------------
-- E6f — đọc file trong SAF tree (elite)
-- Vì sao cần: mở sách đọc được (2-05 native_path → copy cache), nhưng sync UP
-- đọc file bằng io.open trực tiếp → "Permission denied" (log Tab8C:
-- `upload FAIL ... Permission denied`, `file_sha=nil`). Mọi điểm đọc file
-- trong syncbox phải resolve qua cầu getSafNativePath TRƯỚC khi io.open/lfs.
-- Ngoài tree / khác flavor → trả nguyên path (0 đổi hành vi).
--------------------------------------------------------------------------------

--- Path đọc được cho io.open/lfs. KHÔNG raise, KHÔNG bao giờ trả nil khi vào là string.
function M.native_path(path)
    if type(path) ~= "string" or path == "" then return path end
    if not M.in_tree(path) then return path end
    -- Ưu tiên hàm của patch 2-05 (có fork-guard E5.3 + cache riêng).
    local ok_np, np = pcall(require, "elite_saf_native")
    if ok_np and type(np) == "function" then
        local ok2, p = pcall(np, path)
        if ok2 and type(p) == "string" and p ~= "" then return p end
        return path
    end
    -- Fallback khi 2-05 chưa load: gọi bridge trực tiếp.
    if saf_on() and type(android.getSafNativePath) == "function" then
        local ok3, p = pcall(android.getSafNativePath, path)
        if ok3 and type(p) == "string" and p ~= "" then return p end
    end
    return path
end

function M.read_file(path)
    if type(path) ~= "string" then return nil, "bad_path" end
    -- E6f: path trong tree phải đọc qua bản copy cache (io.open trực tiếp = denied).
    local f, err = io.open(M.native_path(path), "rb")
    if not f then return nil, err end
    local data = f:read("*a")
    f:close()
    if data == nil then return nil, "read_failed" end
    return data
end

--- Ghi nguyên tử: tmp → đọc lại so sánh → rename.
function M.write_atomic(path, data)
    if type(path) ~= "string" or type(data) ~= "string" then return nil, "bad_args" end
    local dir = path:match("^(.*)/[^/]+$")
    if dir and not M.ensure_dir(dir) then return nil, "mkdir_failed" end
    local tmp = path .. ".tmp"
    local f, err = io.open(tmp, "wb")
    if not f then return nil, err end
    local wok, werr = f:write(data)
    local cok, cerr = f:close()
    if not wok or not cok then
        os.remove(tmp)
        return nil, werr or cerr or "write_failed"
    end
    local back = M.read_file(tmp)
    if back ~= data then
        os.remove(tmp)
        return nil, "verify_failed"
    end
    local rok, rerr = os.rename(tmp, path)
    if not rok then
        os.remove(tmp)
        return nil, rerr or "rename_failed"
    end
    return true
end

--- Bản backup theo ngày (1 lần/ngày): <path>.bak-YYYYMMDD
function M.backup_daily(path)
    local stamp = os.date("%Y%m%d")
    local bak = path .. ".bak-" .. stamp
    if lfs.attributes(bak, "mode") == "file" then return true end
    local data = M.read_file(path)
    if not data then return false end
    return M.write_atomic(bak, data) and true or false
end

--------------------------------------------------------------------------------
-- Hash
--------------------------------------------------------------------------------

local sha2_ok, sha2 = pcall(require, "ffi/sha2")

function M.sha256(s)
    if not sha2_ok or not sha2 or type(s) ~= "string" then return nil, "no_sha256" end
    local ok, h = pcall(sha2.sha256, s)
    if not ok or type(h) ~= "string" then return nil, tostring(h) end
    return h:lower()
end

function M.md5(s)
    if not sha2_ok or not sha2 or type(s) ~= "string" then return nil, "no_md5" end
    local ok, h = pcall(sha2.md5, s)
    if not ok or type(h) ~= "string" then return nil, tostring(h) end
    return h:lower()
end

--- Hash cả file (đọc 1 lần — chỉ dùng cho file ≤ 5MB theo cap của scan).
function M.sha256_file(path)
    local data, err = M.read_file(path)
    if not data then return nil, err end
    return M.sha256(data)
end

--- partial_md5_checksum của sách (path-independent) — dùng util core.
function M.partial_md5(path)
    local ok, util = pcall(require, "util")
    if not ok or type(util) ~= "table" or type(util.partialMD5) ~= "function" then
        return nil, "no_util"
    end
    local ok2, digest = pcall(util.partialMD5, path)
    if not ok2 or type(digest) ~= "string" or digest == "" then return nil, "md5_failed" end
    return digest:lower()
end

--- Copy file theo khối 1MB (an toàn với sách lớn, không nạp cả file vào RAM).
function M.copy_file(src, dest)
    -- E6f: src trong tree (vd bản keep khi upload lỗi) cũng phải qua cache bridge.
    if type(src) == "string" then src = M.native_path(src) end
    -- Việc #5-fix: dest có thể là THƯ MỤC (ngữ nghĩa cp file DIR/) → file vào trong.
    if type(src) == "string" and type(dest) == "string" and M.in_tree(dest) then
        local dd = M.is_dir(dest)
        if dd == true then
            local leaf = src:match("/([^/]+)$")
            if leaf then dest = dest .. "/" .. leaf end
        end
    end
    if saf_on() and type(android.safWriteFile) == "function" then
        -- Việc #5-dbg: bọc pcall + trả mã lỗi chi tiết (Java throw/null đều thấy).
        -- Chỉ dọn file dở khi dest CHƯA tồn tại trước (không bao giờ xoá file user).
        local existed = false
        do
            local parent = dest:match("^(.*)/[^/]+$")
            local leaf = dest:match("/([^/]+)$")
            if parent and leaf then
                for _i, e in ipairs(M.list_entries(parent)) do
                    if e.name == leaf then existed = true break end
                end
            end
        end
        local okw, r = pcall(android.safWriteFile, src, dest)
        if okw and r == 1 then return true end
        if okw and r == 0 then return nil, "outside_tree" end
        if not existed and type(android.safDelete) == "function" then
            pcall(android.safDelete, dest)  -- dọn file dở (không phải file user)
        end
        return nil, "saf_write_failed:" .. tostring(r)
    end
    local fin, e1 = io.open(src, "rb")
    if not fin then return nil, tostring(e1 or "open_src") end
    local fout, e2 = io.open(dest, "wb")
    if not fout then fin:close(); return nil, tostring(e2 or "open_dest") end
    local ok = true
    while true do
        local chunk = fin:read(1024 * 1024)
        if not chunk then break end
        if not fout:write(chunk) then ok = false; break end
    end
    fin:close()
    fout:close()
    if not ok then
        os.remove(dest)
        return nil, "write_failed"
    end
    return true
end

--------------------------------------------------------------------------------
-- Xoá / đổi tên / di chuyển trong SAF tree (việc #5, elite)
-- Quy ước: trong tree → bridge DocumentsContract; ngoài tree / không elite →
-- io/os như cũ (FULL/LITE 0 đổi). KHÔNG raise. Chặn root + traversal ("..",
-- "/" trong tên, lọt ra ngoài tree) → nil + mã lỗi.
--------------------------------------------------------------------------------

--- Chuẩn hoá lexical để so sánh ranh giới: gộp //, bỏ /./, rút gọn /x/../,
--- bỏ "/" cuối (KHÔNG chạm đĩa — realpath thật do bridge Kotlin làm).
local function lex_norm(p)
    if type(p) ~= "string" then return nil end
    p = p:gsub("//+", "/"):gsub("/%./", "/")
    local prev
    repeat
        prev = p
        p = p:gsub("/[^/]+/%.%./", "/")
    until p == prev
    p = p:gsub("/+$", "")
    if p == "" then p = "/" end
    return p
end

--- true nếu path đã chuẩn hoá nằm trong root (bản thân root cũng tính là trong).
local function inside_root(path, root)
    local p = lex_norm(path)
    if not p or not root or root == "" then return false end
    return p == root or p:sub(1, #root + 1) == root .. "/"
end

--- true nếu path là thư mục. Trong tree: bản thân root = dir; còn lại tra
--- thư mục cha (list_entries). Ngoài tree: lfs như cũ. nil + mã lỗi khi bridge thiếu.
function M.is_dir(path)
    if type(path) ~= "string" or path == "" then return nil, "bad_path" end
    if not M.in_tree(path) then
        return lfs.attributes(path, "mode") == "directory"
    end
    local root = M.tree_root()
    local p = lex_norm(path)
    if not root or not p then return nil, "bad_path" end
    if p == root then return true end
    if not inside_root(p, root) then return nil, "outside_tree" end
    local parent = p:match("^(.*)/[^/]+$")
    local leaf = p:match("/([^/]+)$")
    if not parent or not leaf then return nil, "bad_path" end
    for _i, e in ipairs(M.list_entries(parent)) do
        if e.name == leaf then return e.mode == "directory" end
    end
    return nil, "not_found"
end

--- Xoá file/thư mục. Thư mục trong tree → đệ quy (list + xoá từng mục).
function M.delete(path)
    if type(path) ~= "string" or path == "" then return nil, "bad_path" end
    if not M.in_tree(path) then
        if os.remove(path) then return true end
        return nil, "os_remove_failed"
    end
    local root = M.tree_root()
    local p = lex_norm(path)
    if not root or not p or p == root then return nil, "refuse_root" end
    if type(android.safDelete) ~= "function" then return nil, "no_bridge" end
    -- Xoá qua bridge (DocumentsContract.deleteDocument đệ quy được trên hầu
    -- hết provider → không tự đệ quy Lua: safListDir trên path FILE cũng trả
    -- tên file, tự đệ quy sẽ xoá nhầm "file/tên-file").
    local ok, r = pcall(android.safDelete, p)
    if not ok then return nil, "java_error" end
    if r == 1 then return true end
    if r == 0 then return nil, "outside_tree" end
    return nil, "saf_delete_failed"
end

--- Đổi tên trong CÙNG thư mục. new_name chỉ là tên (không "/").
function M.rename(path, new_name)
    if type(path) ~= "string" or path == "" then return nil, "bad_path" end
    local clean = M.safe_basename(new_name)
    if not clean then return nil, "bad_name" end
    if not M.in_tree(path) then
        local dir = path:match("^(.*)/[^/]+$") or "."
        local dest = dir .. "/" .. clean
        if dest == path then return true end
        if os.rename(path, dest) then return true end
        return nil, "os_rename_failed"
    end
    local root = M.tree_root()
    local p = lex_norm(path)
    if not root or not p or p == root then return nil, "refuse_root" end
    if not inside_root(p, root) then return nil, "outside_tree" end
    if type(android.safRename) ~= "function" then return nil, "no_bridge" end
    local ok, r = pcall(android.safRename, p, clean)
    if not ok then return nil, "java_error" end
    if r == 1 then return true end
    if r == 0 then return nil, "outside_tree" end
    return nil, "saf_rename_failed"
end

--- Di chuyển src → dest (cùng/khác thư mục, trong tree). Ngoài tree → os.rename.
--- dest là path đầy đủ (đã gồm tên mới). Không ghi đè: dest tồn tại → lỗi.
function M.move(src, dest)
    if type(src) ~= "string" or type(dest) ~= "string"
        or src == "" or dest == "" then
        return nil, "bad_args"
    end
    if not M.in_tree(src) and not M.in_tree(dest) then
        if os.rename(src, dest) then return true end
        return nil, "os_rename_failed"
    end
    local root = M.tree_root()
    local s, d = lex_norm(src), lex_norm(dest)
    if not root or not s or not d then return nil, "bad_path" end
    if s == root or d == root then return nil, "refuse_root" end
    if not inside_root(s, root) or not inside_root(d, root) then
        return nil, "outside_tree"
    end
    -- Ngữ nghĩa mv/cp của FileManager: dest có thể là THƯ MỤC → file vào trong
    -- (mv file DIR/ = DIR/basename). Kiểm tra dest trước mọi check tồn tại.
    do
        local dd = M.is_dir(d)
        if dd == true then
            local leaf = s:match("/([^/]+)$")
            if not leaf then return nil, "bad_path" end
            d = d .. "/" .. leaf
        end
    end
    if s == d then return true end
    -- Không ghi đè: kiểm tra dest chưa tồn tại (list thư mục cha).
    local parent = d:match("^(.*)/[^/]+$")
    if parent then
        local leaf = d:match("/([^/]+)$")
        for _i, e in ipairs(M.list_entries(parent)) do
            if e.name == leaf then return nil, "dest_exists" end
        end
    end
    local ok, err = M.copy_file(s, d)
    if not ok then return nil, err end
    local ok2, err2 = M.delete(s)
    if not ok2 then
        pcall(M.delete, d)  -- rollback bản copy dở
        return nil, err2
    end
    return true
end

--- Ghi file vào thư mục home của tree ("ghi home", việc #5): copy nội dung
--- vào <root>/<name> (tên đã làm sạch, không ghi đè — tự đánh số).
--- Trả path đích hoặc nil + lỗi.
function M.write_home(name, data)
    if type(data) ~= "string" then return nil, "bad_data" end
    local clean = M.safe_basename(name)
    if not clean then return nil, "bad_name" end
    local root = M.tree_root()
    if not root then return nil, "no_tree" end
    local dest = M.unique_path(root, clean)
    local tmp = os.tmpname()
    local f = io.open(tmp, "wb")
    if not f then return nil, "tmp_failed" end
    if not f:write(data) then f:close(); os.remove(tmp); return nil, "tmp_failed" end
    f:close()
    local ok, err = M.copy_file(tmp, dest)
    os.remove(tmp)
    if not ok then return nil, err end
    return dest
end

--- Đường dẫn chưa tồn tại: "Tên (1).epub", "Tên (2).epub"… (KHÔNG ghi đè file cũ).
function M.unique_path(dir, name)
    name = M.safe_basename(name) or "file"
    local base, ext = name:match("^(.-)(%.[^%.]+)$")
    if not base then base, ext = name, "" end
    if saf_on() then
        local raw = android.safListDir(dir)
        if type(raw) == "string" then
            local have = {}
            for line in raw:gmatch("[^\n]+") do
                local nm = line:match("^%a\t(.-)\t")
                if nm then have[nm] = true end
            end
            local cand = name
            local n = 0
            while have[cand] do
                n = n + 1
                cand = string.format("%s (%d)%s", base, n, ext)
            end
            return dir .. "/" .. cand
        end
    end
    local cand = dir .. "/" .. name
    local n = 0
    while lfs.attributes(cand, "mode") ~= nil do
        n = n + 1
        cand = string.format("%s/%s (%d)%s", dir, base, n, ext)
    end
    return cand
end

--------------------------------------------------------------------------------
-- Chuỗi / thời gian / JSON
--------------------------------------------------------------------------------

function M.uuid_valid(s)
    return type(s) == "string" and s:match(M.UUID_V4) ~= nil
end

--- Sinh device_token bí mật 64 hex (2 UUID gộp, LOWERCASE — KOReader uuid viết hoa).
function M.new_token()
    local random = require("random")
    local a = random.uuid():gsub("-", "")
    local b = random.uuid():gsub("-", "")
    return (a .. b):lower()
end

function M.token_valid(s)
    return type(s) == "string" and #s == 64 and s:match("^%x+$") ~= nil
end

function M.clean_text(s, max_bytes)
    if type(s) ~= "string" then return "" end
    local out = s:gsub("%c", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if max_bytes and #out > max_bytes then out = out:sub(1, max_bytes) end
    return out
end

function M.safe_basename(name, max_bytes)
    if type(name) ~= "string" then return nil end
    local n = name:gsub("\\", "/"):match("([^/]+)$") or ""
    n = M.clean_text(n, max_bytes or 200)
    if n == "" or n == "." or n == ".." then return nil end
    return n
end

function M.now_str()
    return os.date("%Y-%m-%d %H:%M:%S")
end

function M.human_size(n)
    n = tonumber(n) or 0
    if n < 1024 then return string.format("%d B", n) end
    if n < 1024 * 1024 then return string.format("%.0f KB", n / 1024) end
    if n < 1024 * 1024 * 1024 then return string.format("%.1f MB", n / 1024 / 1024) end
    return string.format("%.1f GB", n / 1024 / 1024 / 1024)
end

function M.fmt_time(ts)
    ts = tonumber(ts)
    if not ts then return "" end
    return os.date("%d/%m/%Y %H:%M", ts)
end

local json_ok, JSON = pcall(require, "json")

--- luajson (KOReader): `null`/`undefined` decode thành FUNCTION (jsonutil.null).
--- Chuẩn hoá: mọi giá trị function trong bảng → nil (để code coi như null).
--- @return table|nil
function M.strip_nulls(v, depth)
    if type(v) ~= "table" or (depth or 0) > 20 then return v end
    for k, val in pairs(v) do
        if type(val) == "function" then
            v[k] = nil
        elseif type(val) == "table" then
            M.strip_nulls(val, (depth or 0) + 1)
        end
    end
    return v
end

function M.json_decode(s)
    if not json_ok or type(s) ~= "string" or s == "" then return nil, "no_json" end
    local ok, v = pcall(JSON.decode, s)
    if not ok or type(v) ~= "table" then return nil, tostring(v) end
    return M.strip_nulls(v, 0)
end

--- Chuỗi an toàn: chỉ nhận string (json null → function/table → "").
function M.str(v)
    if type(v) == "string" then return v end
    return ""
end

function M.json_encode(t)
    if not json_ok or type(t) ~= "table" then return nil, "no_json" end
    local ok, v = pcall(JSON.encode, t)
    if not ok or type(v) ~= "string" then return nil, tostring(v) end
    return v
end

--------------------------------------------------------------------------------
-- Nhật ký (ring 100 dòng; KHÔNG nội dung)
--------------------------------------------------------------------------------

function M.log_event(line)
    pcall(function()
        if not M.ensure_dir(M.data_dir()) then return end
        local path = M.data_dir() .. "/log.txt"
        local old = M.read_file(path) or ""
        local lines = {}
        -- mọi dòng log có GIỜ (để "Nhật ký đồng bộ" tra được thời điểm)
        for l in (old .. os.date("%H:%M:%S ") .. tostring(line) .. "\n"):gmatch("[^\n]+") do
            lines[#lines + 1] = l
        end
        while #lines > 100 do table.remove(lines, 1) end
        M.write_atomic(path, table.concat(lines, "\n") .. "\n")
    end)
end

return M
