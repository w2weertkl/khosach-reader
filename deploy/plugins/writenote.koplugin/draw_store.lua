--[[--
draw_store.lua — lưu/đọc file bản vẽ JSON bên ngoài (sidecar).

AN TOÀN DỮ LIỆU (kế hoạch §3):
  - Vị trí: DataStorage:getDataDir()/notes/<document_id>.json — KHÔNG hard-code,
    KHÔNG đóng gói vào APK, KHÔNG push đè, KHÔNG tự dọn.
  - Ghi: file .tmp CÙNG thư mục → đọc lại + validate → os.rename (nguyên tử
    cùng filesystem) → giữ bản cũ nếu bất kỳ bước nào lỗi. Báo lỗi rõ, KHÔNG
    bao giờ ghi đè file không đọc được (load fail → caller phải xử lý tường minh).
  - Đọc: decode + Strokes.validate; file quá lớn / hỏng / version lạ → lỗi rõ.
  - fsync (chống mất điện) dùng ffi/util nếu có (máy KOReader); host test không
    có ffi → bỏ qua fsync, test logic tmp+rename vẫn chạy thật.

@module writenote.draw_store
--]]

local Strokes = require("strokes")

local DrawStore = {}

local ffi_ok, ffiUtil = pcall(require, "ffi/util")

local function default_notes_dir()
    local ok_ds, DataStorage = pcall(require, "datastorage")
    if not ok_ds or not DataStorage then return nil, "no_datastorage" end
    return DataStorage:getDataDir() .. "/notes"
end

-- Cho host test inject đường dẫn khác (ghi đè DrawStore.notes_dir).
DrawStore.notes_dir = default_notes_dir

local function read_all(path)
    local f, err = io.open(path, "rb")
    if not f then return nil, err end
    local data = f:read("*a")
    f:close()
    return data
end

-- fsync FILE (chạy TRƯỚC rename) — trả false nếu syscall lỗi → caller báo
-- fail và giữ nguyên file cũ (fail-closed). Host test không có ffi → luôn
-- true; test chèn lỗi: ghi đè DrawStore.fsync_file (plan §6.1: kết quả
-- fsync KHÔNG được bỏ qua). Không hứa chống mất điện — chỉ kiểm + báo.
function DrawStore.fsync_file(f)
    if not (ffi_ok and ffiUtil and ffiUtil.fsyncOpenedFile) then return true end
    local ok, res, err = pcall(ffiUtil.fsyncOpenedFile, f)
    if not ok then return false, tostring(res) end
    if res ~= true then return false, tostring(err or "fsync failed") end
    return true
end

-- fsync THƯ MỤC (chạy SAU khi rename xong) — chỉ CẢNH BÁO, không fail:
-- file đã được verify bằng read-back + đã thay bản cũ nguyên tử; trả lỗi ở
-- đây sẽ làm user retry vô hạn dù file đã lưu đúng.
function DrawStore.fsync_dir(path)
    if not (ffi_ok and ffiUtil and ffiUtil.fsyncDirectory) then return true end
    local ok, res, err = pcall(ffiUtil.fsyncDirectory, path)
    if not ok or res ~= true then
        local msg = ok and tostring(err or "fsyncDirectory failed") or tostring(res)
        local ok_l, logger = pcall(require, "logger")
        if ok_l and logger and logger.warn then
            logger.warn("writenote: fsync directory failed: " .. msg)
        end
        return false, msg
    end
    return true
end

local function write_all(path, data)
    local f, err = io.open(path, "wb")
    if not f then return nil, err end
    local ok, werr = f:write(data)
    if not ok then
        f:close()
        return nil, werr
    end
    -- fsync: KIỂM KẾT QUẢ (trước đây pcall + bỏ kết quả — plan §6.1)
    local fok, ferr = DrawStore.fsync_file(f)
    if not fok then
        f:close()
        return nil, "fsync_failed: " .. tostring(ferr)
    end
    -- close: lỗi close = dữ liệu có thể chưa ghi hết → báo fail
    local cok, cerr = f:close()
    if not cok then return nil, tostring(cerr or "close_failed") end
    return true
end

local JSON_ok, JSON = pcall(require, "json")
if not JSON_ok then JSON = nil end

--- Encode doc → JSON string. Trả về nil, err nếu lỗi.
function DrawStore.encode(doc)
    if not JSON then return nil, "no_json" end
    local ok, s = pcall(JSON.encode, doc)
    if not ok or type(s) ~= "string" then return nil, "encode_failed" end
    return s
end

--- Decode + validate string → doc. Trả về nil, err ("no_json"|"decode_failed"|validate err).
function DrawStore.decode(s)
    if type(s) ~= "string" then return nil, "bad_data" end
    if #s > Strokes.LIMITS.max_file_bytes then return nil, "too_big" end
    if not JSON then return nil, "no_json" end
    local ok, doc = pcall(JSON.decode, s)
    if not ok or type(doc) ~= "table" then return nil, "decode_failed" end
    local vok, verr = Strokes.validate(doc)
    if not vok then return nil, verr end
    return doc
end

--- Đường dẫn file sidecar cho 1 document.
-- @treturn string|nil path, string|nil err
function DrawStore.path_for(document_id)
    if type(document_id) ~= "string" or document_id == "" then
        return nil, "bad_document_id"
    end
    -- chống path traversal: chỉ nhận ký tự an toàn
    if not document_id:match("^[%w%-_]+$") then return nil, "bad_document_id" end
    local dir, err = DrawStore.notes_dir()
    if not dir then return nil, err end
    return dir .. "/" .. document_id .. ".json", nil
end

--- Đọc doc từ disk. Không tồn tại → nil, "missing" (KHÔNG phải lỗi).
-- Hỏng/version lạ → nil, err cụ thể (caller KHÔNG được ghi đè).
-- id trong file ≠ id yêu cầu → nil, "id_mismatch" (không chắc ID → dừng).
function DrawStore.load(document_id)
    local path, perr = DrawStore.path_for(document_id)
    if not path then return nil, perr end
    local data, rerr = read_all(path)
    if not data then
        if rerr and tostring(rerr):find("No such file") then return nil, "missing" end
        return nil, "read_failed"
    end
    local doc, derr = DrawStore.decode(data)
    if not doc then return nil, derr end
    if doc.document_id ~= document_id then return nil, "id_mismatch" end
    return doc
end

--- Giữ lại (backup) file hiện tại của document_id — chỉ rename, KHÔNG xoá.
-- Dùng trước khi ghi đè file hỏng (user đã xác nhận).
-- @treturn string|nil backup_path, string|nil err
function DrawStore.backup_corrupt(document_id)
    local path, perr = DrawStore.path_for(document_id)
    if not path then return nil, perr end
    local bak = path .. ".corrupt-" .. os.time()
    local rok = os.rename(path, bak)
    if not rok then return nil, "rename_failed" end
    return bak
end

--- Ghi doc an toàn: tmp → đọc lại+validate → rename nguyên tử.
-- Giữ nguyên bản cũ nếu bất kỳ bước nào lỗi.
-- KHÔNG bao giờ ghi đè file đang tồn tại nhưng KHÔNG đọc được, trừ khi
-- force = true (caller phải xác nhận user + nên backup_corrupt trước).
-- @treturn boolean ok
-- @treturn string|nil err ("bad_document_id"|"no_dir"|"encode_failed"|"write_failed"|
--   "fsync_failed"|"verify_failed"|"rename_failed"|"corrupt_exists"|"id_mismatch")
function DrawStore.save(document_id, doc, force)
    local path, perr = DrawStore.path_for(document_id)
    if not path then return false, perr end
    if type(doc) ~= "table" then return false, "bad_doc" end
    local vok, verr = Strokes.validate(doc)
    if not vok then return false, verr end

    -- Kiểm file đang tồn tại TRƯỚC khi đè (plan §3: không ghi đè ngầm)
    local existing = read_all(path)
    if existing then
        local edoc, eerr = DrawStore.decode(existing)
        if not edoc then
            if not force then return false, "corrupt_exists" end
            -- user đã xác nhận → backup bản hỏng trước khi ghi
            local bak, berr = DrawStore.backup_corrupt(document_id)
            if not bak then return false, "backup_failed" end
        elseif edoc.document_id ~= document_id then
            return false, "id_mismatch" -- file của id khác — KHÔNG đụng
        end
    end

    local data, eerr = DrawStore.encode(doc)
    if not data then return false, eerr end

    -- đảm bảo thư mục tồn tại (makePath tạo đệ quy; host test không có util → pcall)
    local dir = path:match("^(.*)/[^/]+$")
    if dir then
        local ok_u, util = pcall(require, "util")
        if ok_u and util and util.makePath then
            pcall(util.makePath, dir)
        end
    end

    local tmp = path .. ".tmp"
    local wok, werr = write_all(tmp, data)
    if not wok then
        os.remove(tmp)
        if type(werr) == "string" and werr:find("fsync_failed", 1, true) then
            return false, "fsync_failed" -- file cũ giữ nguyên (fail-closed)
        end
        return false, "write_failed"
    end

    -- verify: đọc lại tmp, decode + validate + khớp document_id
    local back, verr2 = read_all(tmp)
    if not back or back ~= data then
        os.remove(tmp)
        return false, "verify_failed"
    end
    local doc2, derr = DrawStore.decode(back)
    if not doc2 or doc2.document_id ~= document_id then
        os.remove(tmp)
        return false, derr and ("verify_" .. derr) or "verify_failed"
    end

    -- rename nguyên tử cùng filesystem (bản cũ được thay CHỈ khi này)
    local rok, rerr = os.rename(tmp, path)
    if not rok then
        os.remove(tmp)
        return false, "rename_failed"
    end
    DrawStore.fsync_dir(path) -- chỉ cảnh báo nếu lỗi (xem fsync_dir)
    return true
end

--- Liệt kê document_id còn orphan (file tồn tại nhưng không có marker trong sách).
-- Chỉ trả danh sách để CALLER hiển thị — KHÔNG xoá tự động (kế hoạch §3).
-- @treturn table ids
function DrawStore.list_ids()
    local dir = DrawStore.notes_dir()
    local ids = {}
    if not dir then return ids end
    local entries = {}
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    if ok_lfs and lfs then
        local iter, dir_obj = lfs.dir(dir)
        if not iter then return ids end
        for entry in iter, dir_obj do
            entries[#entries + 1] = entry
        end
    else
        -- host test (container không có lfs): ls qua popen.
        -- device KOReader LUÔN có lfs → nhánh này chỉ chạy lúc test host.
        local p = io.popen("ls -a '" .. dir .. "'")
        if p then
            for line in p:lines() do entries[#entries + 1] = line end
            p:close()
        end
    end
    for _, entry in ipairs(entries) do
        local id = entry:match("^(%.?%w[%w%-_]*)%.json$")
        if id and not entry:find("^%.") then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)
    return ids
end

return DrawStore
