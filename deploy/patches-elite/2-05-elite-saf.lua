--[[--
    E2b.3b — SAF TREE HOME SÁCH (elite, KHÔNG copy) — KEHOACH §6 quyết #3 (P2).

    CHỈ file này được stage vào nhánh ELITE (stage-apk.sh: `if [ "$ELITE" = "1" ]`)
    → FULL/LITE KHÔNG có file → 2 nhánh cũ không thể bị ảnh hưởng (0 diff core).

    Gate runtime ĐẦU FILE: không phải flavor elite → return ngay (phòng hờ nếu
    file này lọt sang nhánh khác).

    Làm gì (mọi bọc đều giữ nguyên self.file = ĐƯỜNG DẪN ẢO cho UI/cache/history):
      1. native_path(path)  → android.getSafNativePath(path) — bridge Kotlin mở fd
         SAF rồi che bằng symlink CÓ ĐUÔI trỏ /proc/self/fd/N (native fopen được).
         Trả rỗng/không có → GIỮ NGUYÊN path (hành vi cũ).
      2. Bọc Document:_readMetadata   → mod_time lấy từ fd (path ảo stat không được
         → thiếu mod_time là CONCAT NIL CRASH ở cache key).
      3. Bọc PdfDocument:init         → pdf.openDocument nhận fd-path.
      4. Bọc CreDocument:loadDocument → cre loadDocument nhận fd-path.
      5. Bọc FileChooser:getPathList  → liệt kê tree qua android.safListDir
         (lfs.dir không hiểu content:// → KHÔNG copy, không migrate).
      6. Bọc util.partialMD5          → mở fd-path (hash sidecar + syncbox md5).
      7. Bước 5: document_metadata_folder = "hash" + tạo <datadir>/hashdocsettings
         → sidecar .sdr gom về datadir SANDBOX, không ghi cạnh sách qua SAF.
      8. E6a: chuẩn hoá tree root/home_dir + FileManager mặc định MỞ TREE
         (getDefaultDir + showFiles) — sửa lỗi "thư mục ban đầu biến mất".
      8 (E6b): bước 7/8 đọc root LAZY mỗi lần gọi — sửa RACE với picker SAF
         bất đồng bộ (boot cài mới: patch chạy TRƯỚC khi user chọn thư mục →
         hook bị bỏ qua cả phiên đầu → FM rơi sandbox//storage/emulated/0).
]]

local logger = require("logger")

local ok, err = pcall(function()
    -- ===== GATE RUNTIME (bắt buộc — plan §3.3) =====
    local android_ok, android = pcall(require, "android")
    if not (android_ok and android and android.prop
            and android.prop.flavor == "elite") then
        return
    end

    local lfs = require("libs/libkoreader-lfs")
    local util = require("util")
    local ffi = require("ffi")
    -- E5.3: cache path ảo → file cache (copy) để tiến trình con sau fork()
    -- KHÔNG phải gọi JNI (Android 16 abort AttachCurrentThread trong fork child).
    local saf_native_cache = {}
    local pid0 = ffi.C.getpid and ffi.C.getpid() or nil

    ---------------------------------------------------------------- 1) helper
    -- Trả nguyên `path` khi KHÔNG áp dụng (chưa cấp tree / API<30 / path ngoài
    -- tree / bridge lỗi) → mọi bọc phía dưới rơi về hành vi cũ.
    local function native_path(path)
        if type(path) ~= "string" or path == "" then return path end
        local cached = saf_native_cache[path]
        if cached then return cached end
        -- Tiến trình con (fork): chỉ dùng cache thừa hưởng, tuyệt đối không JNI.
        if pid0 and ffi.C.getpid() ~= pid0 then return path end
        if type(android.getSafNativePath) ~= "function" then return path end
        local ok2, p = pcall(android.getSafNativePath, path)
        if ok2 and type(p) == "string" and p ~= "" then
            saf_native_cache[path] = p
            return p
        end
        return path
    end
    -- E6f: cho sb_util/api dùng chung (đọc file tree khi sync UP) — cùng
    -- fork-guard + cache, không gọi bridge hai kiểu.
    package.loaded["elite_saf_native"] = native_path

    ---------------------------------------------------------------- 2) mod_time
    local Document = require("document/document")
    local orig_read_metadata = Document._readMetadata
    Document._readMetadata = function(self)
        local r = orig_read_metadata(self)
        -- Path ảo stat không được → mod_time = nil → cache key concat nil = crash.
        local p = native_path(self.file)
        if p ~= self.file then
            local m = lfs.attributes(p, "modification")
            if m ~= nil then
                self.mod_time = m
            end
        end
        return r
    end

    ---------------------------------------------------------------- 3) pdf
    local PdfDocument = require("document/pdfdocument")
    local orig_pdf_init = PdfDocument.init
    PdfDocument.init = function(self)
        local saved = self.file
        local p = native_path(saved)
        if p == saved then
            return orig_pdf_init(self)
        end
        self.file = p
        local ok2, err2 = pcall(orig_pdf_init, self)
        self.file = saved -- KHÔNG đổi self.file sau init (UI/cache key giữ path ảo)
        if not ok2 then
            error(err2)
        end
    end

    ---------------------------------------------------------------- 4) cre
    local CreDocument = require("document/credocument")
    local orig_cre_load = CreDocument.loadDocument
    CreDocument.loadDocument = function(self, full_document)
        local saved = self.file
        local p = native_path(saved)
        if p == saved then
            return orig_cre_load(self, full_document)
        end
        self.file = p
        local ok2, res = pcall(orig_cre_load, self, full_document)
        self.file = saved
        if not ok2 then
            error(res)
        end
        return res
    end

    ---------------------------------------------------------------- 5) listing
    -- Trả nil = không áp dụng → bọc gọi nguyên bản (lfs.dir) y hệt cũ.
    local saf_log_count = 0
    local function saf_entries(path)
        if type(android.safListDir) ~= "function" then
            logger.warn("elite-saf: android.safListDir MISSING")
            return nil
        end
        local ok2, raw = pcall(android.safListDir, path)
        if saf_log_count < 5 then
            saf_log_count = saf_log_count + 1
            logger.info(string.format("elite-saf: safListDir(%s) ok=%s type=%s len=%s",
                tostring(path), tostring(ok2), type(raw),
                type(raw) == "string" and #raw or "-"))
        end
        if not ok2 then
            logger.warn("elite-saf: safListDir error:", raw)
            return nil
        end
        if type(raw) ~= "string" then return nil end
        local entries = {}
        for line in raw:gmatch("[^\n]+") do
            local kind, name, size, mtime =
                line:match("^(%a)\t(.-)\t(-?%d+)\t(-?%d+)$")
            if name then
                entries[#entries + 1] = {
                    name = name,
                    attr = {
                        mode = kind == "D" and "directory" or "file",
                        size = tonumber(size) or 0,
                        -- lfs.attributes() trả GIÂY; bridge trả MILI-GIÂY.
                        modification = (tonumber(mtime) or 0) / 1000,
                    },
                }
            end
        end
        return entries
    end

    local FileChooser = require("ui/widget/filechooser")
    local orig_get_path_list = FileChooser.getPathList
    FileChooser.getPathList = function(self, path, collate, dirs, files)
        local saf = saf_entries(path)
        if not saf then
            return orig_get_path_list(self, path, collate, dirs, files)
        end
        for _, e in ipairs(saf) do
            local f = e.name
            if FileChooser.show_hidden or not util.stringStartsWith(f, ".") then
                local fullpath = path .. "/" .. f
                local attributes = e.attr
                local item = true
                if attributes.mode == "directory" and f ~= "." and f ~= ".."
                        and self:show_dir(f) then
                    if FileChooser.show_flat_view and self.is_fm then
                        self:getPathList(fullpath, collate, dirs, files)
                    else
                        if collate then
                            item = self:getListItem(path, f, fullpath,
                                attributes, collate)
                        end
                        table.insert(dirs, item)
                    end
                elseif attributes.mode == "file"
                        and not util.stringStartsWith(f, "._")
                        and self:show_file(f, fullpath) then
                    if collate then
                        item = self:getListItem(path, f, fullpath,
                            attributes, collate)
                    end
                    table.insert(files, item)
                end
            end
        end
        return true
    end

    ---------------------------------------------------------------- 6) md5
    local orig_partial_md5 = util.partialMD5
    util.partialMD5 = function(filepath)
        if type(filepath) == "string" then
            local p = native_path(filepath)
            if p ~= filepath then
                filepath = p
            end
        end
        return orig_partial_md5(filepath)
    end

    ---------------------------------------------------------------- 7) Bước 5
    -- PHIEU §3.1: home_dir = đường dẫn ẢO của tree home sách. Chỉ ghi khi home
    -- hiện tại KHÔNG nằm trong tree (giữ lựa chọn thư mục con của người dùng);
    -- FULL/LITE có settings.reader RIÊNG nên không bị đụng.
    -- E6a: chuẩn hoá root/home (bỏ dấu "/" cuối) — nếu không, root ".../ebooks/"
    -- sẽ không khớp home ".../ebooks" → bị ghi đè sai mỗi lần boot.
    --
    -- ⚠ E6b RACE (log thật A54 03/12): picker ACTION_OPEN_DOCUMENT_TREE là BẤT
    -- ĐỒNG BỘ — boot cài mới: 17:55:45 mở picker → 17:56:27 patch chạy (root=nil)
    -- → 17:56:28 TREE_GRANTED (trễ 0,42s). Nếu snapshot root lúc patch load thì
    -- bắt buộc MẤT hook cả phiên đầu → FM rơi vào sandbox / `/storage/emulated/0`
    -- ("thư mục ban đầu biến mất", "3 phút sau chuyển sang /storage/emulated/0").
    -- → ĐỌC ROOT MỖI LÚC GỌI, không giữ biến local.
    local function current_tree_root()
        if type(android.getSafTreeRoot) ~= "function" then return nil end
        -- fork child: KHÔNG gọi JNI (Android 16 abort AttachCurrentThread — E5.3)
        if pid0 and ffi.C.getpid and ffi.C.getpid() ~= pid0 then return nil end
        local ok3, root = pcall(android.getSafTreeRoot)
        if not ok3 or type(root) ~= "string" or root == "" then return nil end
        root = root:gsub("/+$", "")
        if root == "" then return nil end
        return root
    end

    -- Đồng bộ home_dir (idempotent — chỉ ghi khi home chưa nằm trong tree).
    -- Trả về root MỚI NHẤT, nil khi chưa grant tree.
    local function sync_home_dir()
        local root = current_tree_root()
        if not root then return nil end
        local home = G_reader_settings:readSetting("home_dir")
        if type(home) == "string" then home = home:gsub("/+$", "") end
        local inside = type(home) == "string" and home ~= ""
            and (home == root or home:sub(1, #root + 1) == root .. "/")
        if not inside then
            logger.info("elite-saf: home_dir " .. tostring(home) .. " -> " .. root)
            G_reader_settings:saveSetting("home_dir", root)
        end
        return root
    end

    sync_home_dir() -- chạy 1 lần lúc patch load (như trước — không hại nếu root=nil)

    -- Sidecar .sdr → datadir sandbox (KHÔNG ghi cạnh sách ngoài SAF tree).
    local DataStorage = require("datastorage")
    local hash_dir = DataStorage:getDataDir() .. "/hashdocsettings"
    util.makePath(hash_dir)
    local DocSettings = require("docsettings")
    DocSettings.setIsHashLocationEnabled(
        lfs.attributes(hash_dir, "mode") == "directory")
    -- Ép "hash" cho elite (ghi đè mọi giá trị khác — elite bắt buộc vì không ghi
    -- được cạnh sách; FULL/LITE có settings.reader RIÊNG nên không bị đụng).
    G_reader_settings:saveSetting("document_metadata_folder", "hash")
    logger.info("elite-saf: document_metadata_folder=hash · dir=" .. hash_dir)

    ---------------------------------------------------------------- 7b) E6d
    -- API PATH CHUẨN HOÁ — MỘT nơi duy nhất trả lời "đây là đâu?".
    -- Vì sao cần: trước đây 2-05 / 2-07 / sb_util mỗi chỗ tự `root:gsub` rồi tự
    -- so tiền tố → đổi cách canonical (root có khoảng trắng cuối, Unicode, ...)
    -- là lệch logic giữa các chỗ. Bắt đầu từ đây mọi patch elite dùng chung.
    local PathAPI = {}
    local function norm_path(p)
        if type(p) ~= "string" or p == "" then return nil end
        p = p:gsub("/+$", "")
        if p == "" then return nil end
        return p
    end
    -- E6d-fix (03/12, bằng chứng Tab8C): nút `..` sinh path
    -- `/storage/emulated/0/ebooks/..` — so tiền tố chuỗi THÔ vẫn khớp root
    -- nên lọt qua guard, rồi realpath mới rút về `/storage/emulated/0`.
    -- → PHẢI rút gọn `.`/`..` bằng từ vựng (không chạm FS) TRƯỚC khi kiểm.
    local function canon_lexical(p)
        local abs = p:sub(1, 1) == "/"
        local parts = {}
        for seg in p:gmatch("[^/]+") do
            if seg == "." then -- bỏ
            elseif seg == ".." then
                if #parts > 0 and parts[#parts] ~= ".." then
                    table.remove(parts)
                elseif not abs then
                    parts[#parts + 1] = ".."
                end
                -- abs mà hết phần tử → ở yên tại "/"
            else
                parts[#parts + 1] = seg
            end
        end
        local s = table.concat(parts, "/")
        if abs then return "/" .. s end
        return s == "" and "." or s
    end
    local DATA_ROOT = norm_path(DataStorage:getDataDir())

    function PathAPI.norm(p) return norm_path(p) end
    function PathAPI.root() return norm_path(current_tree_root()) end
    -- Trong THƯ VIỆN SÁCH (cây SAF user đã cấp) — tên root KHÔNG được giả định.
    function PathAPI.in_library(p)
        local root = norm_path(current_tree_root())
        local q = norm_path(p)
        if not root or not q then return false end
        q = canon_lexical(q)
        return q == root or q:sub(1, #root + 1) == root .. "/"
    end
    -- Trong SANDBOX của app (dữ liệu nội bộ: ai-notes, syncbox, ...).
    function PathAPI.in_support(p)
        local q = norm_path(p)
        if not DATA_ROOT or not q then return false end
        q = canon_lexical(q)
        if q == DATA_ROOT or q:sub(1, #DATA_ROOT + 1) == DATA_ROOT .. "/" then
            return true
        end
        -- E6e: cho phép cha TRỰC TIẾP của datadir (.../files) để nút `..`
        -- trong datadir còn chỗ đi (thư mục này chỉ chứa mỗi `koreader`).
        -- `..` từ đó lên nữa vẫn bị chặn về thư viện.
        local parent = DATA_ROOT:match("^(.*)/[^/]+$")
        return parent ~= nil and q == parent
    end
    -- Ranh giới FileManager được phép đứng.
    function PathAPI.visible(p)
        return PathAPI.in_library(p) or PathAPI.in_support(p)
    end
    -- 2-07 dùng canon để so root (không tự rút gọn một kiểu nữa).
    function PathAPI.canon(p)
        local q = norm_path(p)
        if not q then return nil end
        return canon_lexical(q)
    end
    -- 2-07 / các patch sau: require("elite_saf_path") để dùng chung.
    package.loaded["elite_saf_path"] = PathAPI

    ---------------------------------------------------------------- 8) E6a/E6b/E6d
    -- FileManager phải MỞ THƯ VIỆN TREE — không phải /storage/emulated/0
    -- (Device.home_dir — không đọc được khi thiếu quyền All-files) và không
    -- phải datadir sandbox / bản copy cache của sách mở từ app quản lý file
    -- bên ngoài.
    -- BẰNG CHỨNG LỖI (03/12): mở sách từ file manager Lenovo → lastfile trỏ
    -- .../cache/saf-c-*.epub → lần mở sau FileManager ra thư mục rác →
    -- "hệ thống thư mục ban đầu của koreader biến mất", thoát/vào lại vẫn vậy
    -- (lastdir lưu trong settings.reader.lua).
    -- MỖI lần showFiles sai đều được đưa về tree_root → lastdir tự sửa đúng.
    --
    -- E6b: LẮP NGAY cả khi lúc patch load CHƯA có tree (xem race ở bước 7) —
    -- hook đọc root LAZY nên tự hoạt động khi picker xong / ở các boot sau.
    -- KHÔNG ảnh hưởng FULL/LITE: khối này chỉ chạy khi flavor elite.
    do
        -- 8a) mặc định khi chưa có lastdir (trước đây = Device.home_dir)
        local ok_fmu, FMU = pcall(require, "apps/filemanager/filemanagerutil")
        if ok_fmu and type(FMU) == "table" and type(FMU.getDefaultDir) == "function" then
            local orig_default_dir = FMU.getDefaultDir
            FMU.getDefaultDir = function()
                local root = PathAPI.root()
                if root then return root end
                return orig_default_dir() -- chưa grant → giữ hành vi upstream
            end
            logger.info("elite-saf: hook FileManager.getDefaultDir (lazy)")
        else
            logger.warn("elite-saf: khong hook duoc getDefaultDir:", FMU)
        end

        -- 8b) showFiles: path (hoặc lastdir khi path = nil) ngoài TREE → về root.
        --     CHẶT hơn changeToPath vì showFiles CÓ saveSetting("lastdir") —
        --     nếu cho sandbox qua đây thì lần mở sau rơi vào sandbox (lỗi cũ).
        -- Bọc RIÊNG bằng pcall: lỗi ở đây không được làm hỏng 7 phần khác.
        local ok_fm, FM = pcall(require, "apps/filemanager/filemanager")
        if ok_fm and type(FM) == "table" and type(FM.showFiles) == "function" then
            local orig_show_files = FM.showFiles
            FM.showFiles = function(self, path, focused_file, selected_files)
                local root = sync_home_dir() -- root mới nhất + đồng bộ home_dir
                if root then
                    if type(path) ~= "string" or path == "" then
                        -- showFiles sẽ đọc lastdir → kiểm luôn chỗ đó
                        if not PathAPI.in_library(
                                G_reader_settings:readSetting("lastdir")) then
                            path = root
                        end
                    elseif not PathAPI.in_library(path) then
                        logger.info("elite-saf: showFiles " .. path
                            .. " (ngoài tree) -> " .. root)
                        path = root
                    end
                end
                return orig_show_files(self, path, focused_file, selected_files)
            end
            logger.info("elite-saf: hook FileManager.showFiles (lazy)")
        else
            logger.warn("elite-saf: khong hook duoc FileManager.showFiles:", FM)
        end

        local ok_fc, FC = pcall(require, "ui/widget/filechooser")
        if not ok_fc or type(FC) ~= "table" then
            logger.warn("elite-saf: khong load duoc FileChooser:", FC)

        -- 8c) goHome: upstream (filechooser.lua:395) kiểm lfs.attributes(home_dir)
        --     — trên path SAF có thể FAIL → rơi về Device.home_dir = /storage/
        --     emulated/0 (không đọc được) → "Go to HOME" ra thư mục rác.
        elseif type(FC.goHome) == "function" then
            local orig_go_home = FC.goHome
            FC.goHome = function(self)
                local root = PathAPI.root()
                if not root then return orig_go_home(self) end
                local home = norm_path(G_reader_settings:readSetting("home_dir"))
                if not home or not PathAPI.in_library(home) then home = root end
                if self.path and norm_path(self.path) == home then
                    self:onGotoPage(1)
                    self:refreshPath()
                else
                    self:changeToPath(home)
                end
                return true
            end
            logger.info("elite-saf: hook FileChooser.goHome (SAF-safe)")

            -- 8d) changeToPath — CHỈ FileManager browser (self.is_fm): chặn `..`
            --     leo ra ngoài thư viện/sandbox → rơi vào /storage/emulated/0
            --     không đọc được. Dialog chọn thư mục KHÔNG đụng (is_fm=false).
            --     E6d-fix: kiểm trên path ĐÃ rút gọn `..` (không thì
            --     "/.../ebooks/.." vẫn khớp tiền tố root rồi mới bị realpath
            --     kéo ra ngoài — đúng lỗi Tab8C 03/12).
            if type(FC.changeToPath) == "function" then
                local orig_change = FC.changeToPath
                FC.changeToPath = function(self, path, focused_path)
                    if self.is_fm and not PathAPI.visible(path) then
                        local root = PathAPI.root()
                        if root then
                            logger.info("elite-saf: changeToPath "
                                .. tostring(path) .. " (ngoài ranh giới) -> " .. root)
                            path, focused_path = root, nil
                        end
                    end
                    return orig_change(self, path, focused_path)
                end
                logger.info("elite-saf: hook FileChooser.changeToPath (FM only)")
            else
                logger.warn("elite-saf: FileChooser.changeToPath thieu")
            end

            -- 8e) Ẩn nút `..` khi đang đứng ở ROOT thư viện: bấm vào cũng bị
            --     8d chặn đứng yên tại chỗ (log Tab8C: user bấm `..` 12 lần
            --     liên tiếp) → để lại chỉ gây hiểu nhầm "vẫn lỗi".
            --     Trong sandbox (AI Học Tập) giữ nguyên `..` vì vẫn đi được.
            if type(FC.genItemTable) == "function" then
                local orig_gen = FC.genItemTable
                FC.genItemTable = function(self, dirs, files, path)
                    local items = orig_gen(self, dirs, files, path)
                    if self.is_fm and type(items) == "table" then
                        local root = PathAPI.root()
                        local q = norm_path(path)
                        if root and q and canon_lexical(q) == root
                                and items[1] and items[1].is_go_up then
                            table.remove(items, 1)
                        end
                    end
                    return items
                end
                logger.info("elite-saf: hook FileChooser.genItemTable (an .. o root)")
            else
                logger.warn("elite-saf: FileChooser.genItemTable thieu")
            end
        end
    end

    ---------------------------------------------------------------- 9) Việc #5
    -- Thao tác file TRONG TREE qua sb_util (DocumentsContract bridge):
    -- xoá / đổi tên / di chuyển / copy sách. Ngoài tree / bridge thiếu →
    -- rơi về hành vi upstream (os/mv/cp). Mọi bọc pcall + log, không crash FM.
    --
    -- LAZY require sb_util TẠI THỜI ĐIỂM GỌI (không phải lúc patch load):
    -- patch user chạy boot sớm, package.path lúc đó chưa có plugin dir syncbox.
    -- Khi user thao tác file thì plugins đã load xong → require được.
    do
        local SB = nil
        local function get_sb()
            if type(SB) == "table" then return SB end
            local ok, mod = pcall(require, "sb_util")
            if ok and type(mod) == "table" then SB = mod return SB end
            return nil
        end
        local function sb_in_tree(path)
            local s = get_sb()
            if not s then return false end
            local ok, r = pcall(s.in_tree, path)
            return ok and r == true
        end
        local function sb_call(fname, ...)
            local s = get_sb()
            if not s or type(s[fname]) ~= "function" then return nil end
            local ok, r = pcall(s[fname], ...)
            if not ok then return nil end
            return r
        end
        local function sb_cleanup(file, is_file)
            pcall(function()
                local BookList = require("ui/widget/booklist")
                local DocSettings = require("docsettings")
                local ReadHistory = require("readhistory")
                local ReadCollection = require("readcollection")
                if is_file then
                    BookList.resetBookInfoCache(file)
                    DocSettings.updateLocation(file)
                    ReadHistory:fileDeleted(file)
                    ReadCollection:removeItem(file)
                else
                    ReadHistory:folderDeleted(file)
                    ReadCollection:removeItemsByPath(file)
                end
            end)
        end
        local ok_fm2, FM2 = pcall(require, "apps/filemanager/filemanager")
        if not ok_fm2 or type(FM2) ~= "table" then
            logger.warn("elite-saf: khong load duoc FileManager (fileops giu nguyen)")
        else
            -- 9a) deleteFile: trong tree → sb_util.delete + tự dọn cache
            -- (KHÔNG gọi orig vì os.remove trong tree fail → báo lỗi sai).
            if type(FM2.deleteFile) == "function" then
                local orig_del = FM2.deleteFile
                FM2.deleteFile = function(self, file, is_file)
                    if type(file) == "string" and sb_in_tree(file) then
                        if sb_call("delete", file) == true then
                            sb_cleanup(file, is_file)
                            self:onRefresh()
                            return true
                        end
                        logger.warn("elite-saf: delete trong tree fail — thu hanh vi cu")
                    end
                    return orig_del(self, file, is_file)
                end
                logger.info("elite-saf: hook FileManager.deleteFile (tree)")
            end
            -- 9b) deleteSelectedFiles: từng file trong tree → bridge + dọn.
            if type(FM2.deleteSelectedFiles) == "function" then
                local orig_dsel = FM2.deleteSelectedFiles
                FM2.deleteSelectedFiles = function(self)
                    if type(self.selected_files) == "table" then
                        local bridged = {}
                        for orig_file in pairs(self.selected_files) do
                            if type(orig_file) == "string" and sb_in_tree(orig_file) then
                                if sb_call("delete", orig_file) == true then
                                    bridged[#bridged + 1] = orig_file
                                    self.selected_files[orig_file] = nil
                                end
                            end
                        end
                        if #bridged > 0 then
                            for _i, f in ipairs(bridged) do sb_cleanup(f, true) end
                            pcall(function()
                                local ReadHistory = require("readhistory")
                                local t = {}
                                for _j, f in ipairs(bridged) do t[f] = true end
                                ReadHistory:removeItems(t)
                            end)
                        end
                        if next(self.selected_files) == nil then
                            self:onToggleSelectMode(true)
                            self:onRefresh()
                            return
                        end
                    end
                    return orig_dsel(self)
                end
                logger.info("elite-saf: hook FileManager.deleteSelectedFiles (tree)")
            end
            -- 9c) moveFile (rename + di chuyển đều qua đây) → sb_util.move.
            if type(FM2.moveFile) == "function" then
                local orig_mv = FM2.moveFile
                FM2.moveFile = function(self, from, to)
                    if type(from) == "string" and type(to) == "string"
                            and (sb_in_tree(from) or sb_in_tree(to)) then
                        if sb_call("move", from, to) == true then return true end
                        logger.warn("elite-saf: move trong tree fail — thu hanh vi cu")
                    end
                    return orig_mv(self, from, to)
                end
                logger.info("elite-saf: hook FileManager.moveFile (tree)")
            end
            -- 9d+9e) copy (file hoặc thư mục) trong tree qua sb_util.
            -- Ngữ nghĩa cp của FileManager: dest có thể là THƯ MỤC → mục mới
            -- nằm TRONG dest (cp -r A B/ = B/A). Phân biệt from là file/dir qua
            -- sb_util.is_dir (KHÔNG dùng list_entries(from): file trả 1 dòng tên
            -- chính nó → vòng lặp copy A vào A/tên — sai đã gặp ở việc #5).
            local function saf_copy(from, to)
                local sb = get_sb()
                if not sb then return nil end
                local dis_dir = sb.is_dir(to)
                if dis_dir == true then
                    local leaf = from:match("/([^/]+)$")
                    if not leaf then return nil end
                    to = to .. "/" .. leaf
                end
                if sb.is_dir(from) == true then
                    local ok_mk = pcall(sb.ensure_dir, to)
                    if not ok_mk then return nil end
                    local all_ok = true
                    local entries = sb.list_entries(from)
                    if #entries == 0 then return all_ok end
                    for _k, e in ipairs(entries) do
                        local a, b = from .. "/" .. e.name, to .. "/" .. e.name
                        -- Đệ quy qua chính hook copyRecursive (đã bọc) → mkdir + copy sâu.
                        local ok2 = pcall(FM2.copyRecursive, FM2, a, b)
                        local r = (ok2 and true or nil)
                        if e.mode ~= "directory" then
                            r = sb_call("copy_file", a, b)
                        end
                        if r ~= true then all_ok = false end
                    end
                    return all_ok or nil
                end
                return sb_call("copy_file", from, to)
            end
            if type(FM2.copyFileFromTo) == "function" then
                local orig_cp = FM2.copyFileFromTo
                FM2.copyFileFromTo = function(self, from, to)
                    if type(from) == "string" and type(to) == "string"
                            and (sb_in_tree(from) or sb_in_tree(to)) then
                        if saf_copy(from, to) == true then return true end
                        logger.warn("elite-saf: copy trong tree fail — thu hanh vi cu")
                    end
                    return orig_cp(self, from, to)
                end
                logger.info("elite-saf: hook FileManager.copyFileFromTo (tree)")
            end
            if type(FM2.copyRecursive) == "function" then
                local orig_cpr = FM2.copyRecursive
                FM2.copyRecursive = function(self, from, to)
                    if type(from) == "string" and type(to) == "string"
                            and (sb_in_tree(from) or sb_in_tree(to)) then
                        if saf_copy(from, to) == true then return true end
                        logger.warn("elite-saf: copyRecursive trong tree fail — thu hanh vi cu")
                    end
                    return orig_cpr(self, from, to)
                end
                logger.info("elite-saf: hook FileManager.copyRecursive (tree)")
            end
        end
    end
end)

if not ok then
    logger.warn("elite-saf patch FAILED:", err)
end
