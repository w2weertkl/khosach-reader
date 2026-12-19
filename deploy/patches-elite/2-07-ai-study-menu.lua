--[[--
    E6e — Shortcut "AI study" DẠNG Ô THƯ MỤC trong thư viện (CHỈ elite).

    Quyết định đã chốt (Admin, 03/12): KHÔNG giấu trong nút `+`, mà hiện ngay
    trong thư mục đã chọn (ebooks) như một ô thư mục — vào app là thấy.
    Bấm vào → vào thẳng thư mục koreader trong sandbox (đủ ai-notes, syncbox,
    books-inbox, notes, pagestrokes...) để quản trị.

    Vì sao không phải thư mục thật trong tree: quyết định A (E5.5) — không trộn
    dữ liệu nội bộ vào thư viện sách. Đây là ô ẢO, chỉ tồn tại ở root thư viện.

    Vì sao không dùng submenu dialog: submenu ButtonDialog crash trên Tab8C khi
    mở (chưa rõ root-cause; xem E6-BAO-CAO §8) → thiết kế này né hoàn toàn dialog.

    Cơ chế:
      · genItemTable (chạy SAU hook 8e của 2-05 đã ẩn `..`): ở root thư viện +
        FM browser → chèn ô {text="AI study", path=sentinel} ĐẦU danh sách.
        Ô không có is_file/file → CoverBrowser vẽ dạng thư mục (như ô `..`).
      · onMenuSelect/onMenuHold gặp sentinel → changeToPath(DATA_ROOT), KHÔNG
        chạm lastdir (vào app lần sau vẫn là thư viện — tính chất giữ từ E6c).
      · Tránh đụng tên thật: root đã có mục tên "AI study" thì không chèn.
      · FULL/LITE không đổi: gate flavor elite + verify kiểm file chỉ ở elite.
]]

local logger = require("logger")

local ok, err = pcall(function()
    -- ===== GATE RUNTIME (bắt buộc) =====
    local android_ok, android = pcall(require, "android")
    if not (android_ok and android and android.prop
            and android.prop.flavor == "elite") then
        return
    end

    local DataStorage = require("datastorage")
    local FileManager = require("apps/filemanager/filemanager")
    local FileChooser = require("ui/widget/filechooser")

    local DATA = DataStorage:getDataDir()

    -- E6d: dùng chung API path của 2-05 (không tự so chuỗi một kiểu nữa).
    local ok_path, PathAPI = pcall(require, "elite_saf_path")
    if not ok_path or type(PathAPI) ~= "table"
            or type(PathAPI.canon) ~= "function" then
        error("thieu elite_saf_path (2-05 chua chay?)")
    end

    -- Tên hiển thị đã chốt với Admin (ASCII — bản _("AI Học Tập") crash khi mở
    -- menu + trên Tab8C 3/3 lần, xem E6-BAO-CAO §8).
    local LABEL = "AI study"
    -- Đường dẫn mồi, không bao giờ chạm FS (bị chặn trước changeToPath gốc).
    local SENTINEL = "__AI_STUDY__"

    local function goto_datadir()
        local fm = FileManager.instance
        if not fm or not fm.file_chooser then return false end
        local okc = pcall(function() fm.file_chooser:changeToPath(DATA) end)
        if not okc then
            logger.warn("ai-study: changeToPath that bai:", DATA)
        end
        return okc
    end

    -- Ô ảo ở root thư viện (chạy SAU hook 8e đã ẩn `..` → ô này lên đầu).
    if type(FileChooser.genItemTable) ~= "function" then
        error("FileChooser.genItemTable thieu")
    end
    local orig_gen = FileChooser.genItemTable
    FileChooser.genItemTable = function(self, dirs, files, path)
        local items = orig_gen(self, dirs, files, path)
        if self.is_fm and type(items) == "table" then
            local root = PathAPI.root()
            if root and PathAPI.canon(path) == root then
                local clash = false
                for _i = 1, #items do
                    if items[_i].text == LABEL then clash = true break end
                end
                if not clash then
                    table.insert(items, 1, {
                        text = LABEL,
                        path = SENTINEL,
                        is_ai_study = true,
                    })
                end
            end
        end
        return items
    end

    -- Bấm (chạm) và giữ (hold) ô ảo → vào datadir, không đi changeToPath gốc
    -- (tránh realpath(nil)/leo thư mục với path mồi).
    if type(FileChooser.onMenuSelect) ~= "function" then
        error("FileChooser.onMenuSelect thieu")
    end
    local orig_select = FileChooser.onMenuSelect
    FileChooser.onMenuSelect = function(self, item)
        if type(item) == "table" and item.is_ai_study then
            goto_datadir()
            return true
        end
        return orig_select(self, item)
    end
    if type(FileChooser.onMenuHold) == "function" then
        local orig_hold = FileChooser.onMenuHold
        FileChooser.onMenuHold = function(self, item)
            if type(item) == "table" and item.is_ai_study then
                goto_datadir()
                return true
            end
            return orig_hold(self, item)
        end
    end

    logger.info("ai-study: o ao o root + chan tap/hold OK")
end)

if not ok then
    logger.warn("ai-study patch FAILED:", err)
end
