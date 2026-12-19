--[[--
main.lua — SYNC v2: Hộp thư theo UUID + Trang tổng (chia sẻ dữ liệu ghi chú).

Luồng:
  Gửi    : chọn đích (UUID máy nhận / Trang tổng) → quét dữ liệu → chọn loại
           → upload từng file → commit → báo đã gửi (hết hạn 48h)
  Nhận   : bấm Sync → hộp thư của máy này (cần token) → xem trước
           → Chấp nhận (tải + áp + ack xoá) / Từ chối (ack xoá)
  Trang tổng: duyệt kệ công khai → Tải về (không ack — kệ tự hết hạn 48h)
  Tự báo : mỗi poll_minutes (mặc định 10') kiểm tra 1 lần khi có mạng;
           có gói mới → hộp thoại "Có gói mới…" (đang mở app mới hiện).

An toàn:
  - device_id (UUID, KOReader sinh lúc cài) = địa chỉ NHẬN — đưa cho bạn bè.
  - device_token (bí mật, tự sinh) = quyền ĐỌC hộp thư; server chỉ giữ hash.
  - Server không giữ quá 48h; ack xoá ngay.
  - Không sync sách / cấu hình chung / API key / sqlite.
  - Mọi ghi file: backup ngày + ghi nguyên tử.

@module syncbox (main)
]]

local WidgetContainer = require("ui/widget/container/widgetcontainer")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local ConfirmBox = require("ui/widget/confirmbox")
local LuaSettings = require("luasettings")
local DataStorage = require("datastorage")
local Device = require("device")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")

local Util = require("sb_util")
local Api = require("api")
local Scan = require("scan")
local Merge = require("merge")
local UI = require("ui")

local Syncbox = WidgetContainer:extend{
    name = "syncbox",
    is_doc_only = false,
}

-- Chỉ MỘT instance được chạy timer (mở/đóng sách tạo instance mới → timer cũ phải chết,
-- nếu không sẽ có nhiều sync song song → chặn UI/lặp request → ANR).
local CURRENT

local DEFAULT_SCOPE = {
    ai_notes = true,
    notes = true,
    pagestrokes = false, -- tuỳ chọn (dễ lệch trang) — mặc định TẮT
    annotations = true,
    book = true, -- gửi cả FILE SÁCH đang đọc (bỏ tick nếu chỉ muốn ghi chú)
    position = true, -- gửi VỊ TRÍ đang đọc (sync trang)
}

local PART_SIZE = 256 * 1024 -- upload theo khối 256KB: mỗi request vừa sức trong ~3.5s (không ANR),
-- không yêu cầu ≥2Mbps như khối 1MB — fix "mạng không ổn định" oan khi sync sách lớn (14/12)
local POLL_DEFAULT = 30 -- phút — kiểm hộp thư bạn bè (0/nil = tắt)
local SYNC_DEFAULT = 60 -- phút giữa 2 lượt tự sync (mở app · mỗi giờ · khi thoát)

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function remove_tree(dir)
    if lfs.attributes(dir, "mode") ~= "directory" then return end
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." then
            local p = dir .. "/" .. name
            if lfs.attributes(p, "mode") == "directory" then
                remove_tree(p)
            else
                os.remove(p)
            end
        end
    end
    os.remove(dir)
end

local function default_label()
    local ok, model = pcall(function() return Device.model end)
    if not ok or type(model) ~= "string" or model == "" then
        return _("Máy đọc sách")
    end
    return model
end

--- Chạy tác vụ (blocking) kèm 1 InfoMessage; KHÔNG dùng Trapper
--- (Trapper:info yield không resume được trong plugin is_doc_only=false — gặp trên Tab8C).
local function run_blocking(text, fn)
    local msg = InfoMessage:new{ text = text }
    UIManager:show(msg)
    UIManager:forceRePaint()
    local ok, err = pcall(fn)
    UIManager:close(msg)
    UIManager:forceRePaint()
    if not ok then
        logger.warn("syncbox: task error:", tostring(err))
        return false, tostring(err)
    end
    return true
end

--- Sync "nền" (hợp tác): flow chạy trong coroutine, nhường UI sau MỖI request.
--- Mỗi request vẫn bị timeout ≤4s, nên lượt sync hàng chục gói KHÔNG chặn UI ≥5s (ANR).
--- Chỉ yield khi đang ở ĐÚNG coroutine của sync (tránh yield từ main thread / timer khác).
local SYNC_CO
local function co_yield()
    if SYNC_CO and coroutine.running() == SYNC_CO then
        coroutine.yield()
    end
end

local function run_co(text, fn, on_done)
    local msg
    if text then
        -- dismissable: người dùng đóng được để ĐỌC TIẾP, sync vẫn chạy nền
        msg = InfoMessage:new{ text = text, dismissable = true }
        UIManager:show(msg)
        UIManager:forceRePaint()
    end
    local co
    local finished = false
    local function finish(ok, err)
        if finished then return end
        finished = true
        if SYNC_CO == co then SYNC_CO = nil end
        if msg then
            pcall(function() UIManager:close(msg) end)
            UIManager:forceRePaint()
        end
        if on_done then on_done(ok, err) end
    end
    local function progress(txt)
        if not msg or finished then return end
        pcall(function()
            msg.text = tostring(txt)
            UIManager:setDirty(msg, "ui")
        end)
    end
    co = coroutine.create(fn)
    local function step()
        if finished then return end
        SYNC_CO = co
        local ok, err = coroutine.resume(co, progress)
        if not ok then
            logger.warn("syncbox: sync error:", tostring(err))
            finish(false, tostring(err))
            return
        end
        if coroutine.status(co) ~= "dead" then
            -- nhường UI 50ms rồi chạy request kế (mỗi request vẫn ≤4s)
            UIManager:scheduleIn(0.05, function() pcall(step) end)
            return
        end
        finish(true)
    end
    UIManager:scheduleIn(0, function() pcall(step) end)
end

--- Đánh dấu các id đã thấy (chống hiện lại thông báo / badge).
local function mark_ids(list, items, cap)
    local seen = {}
    for _i = 1, #(list or {}) do seen[list[_i]] = true end
    local out = {}
    for _i = 1, #(list or {}) do out[#out + 1] = list[_i] end
    for _i = 1, #(items or {}) do
        local id = items[_i].id or items[_i]
        if id and not seen[id] then
            out[#out + 1] = id
            seen[id] = true
        end
        while #out > cap do table.remove(out, 1) end
    end
    return out
end

local function id_in(list, id)
    for _i = 1, #(list or {}) do
        if list[_i] == id then return true end
    end
    return false
end

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

function Syncbox:settings_path()
    return DataStorage:getSettingsDir() .. "/syncbox.lua"
end

function Syncbox:load_cfg()
    local s = LuaSettings:open(self:settings_path())
    local scope = s:readSetting("scope")
    if type(scope) ~= "table" then scope = {} end
    local merged_scope = {}
    for k, v in pairs(DEFAULT_SCOPE) do
        merged_scope[k] = (scope[k] ~= nil) and (scope[k] and true or false) or v
    end
    local contacts = s:readSetting("contacts")
    if type(contacts) ~= "table" then contacts = {} end
    return {
        base_url = s:readSetting("base_url") or Util.DEFAULT_BASE_URL,
        device_label = s:readSetting("device_label") or default_label(),
        scope = merged_scope,
        last_send = s:readSetting("last_send"),
        last_recv = s:readSetting("last_recv"),
        device_token = s:readSetting("device_token"),
        syncbox_uuid = s:readSetting("syncbox_uuid"),
        registered = s:readSetting("registered") and true or false,
        contacts = contacts,
        poll_minutes = tonumber(s:readSetting("poll_minutes")) or POLL_DEFAULT,
        seen_ids = s:readSetting("seen_ids") or {},
        notified_ids = s:readSetting("notified_ids") or {},
        unseen_count = tonumber(s:readSetting("unseen_count")) or 0,
        -- Owner Sync (nhiều máy cùng 1 chủ)
        owner_id = s:readSetting("owner_id"),
        owner_secret = s:readSetting("owner_secret"),
        owner_registered = s:readSetting("owner_registered") and true or false,
        ebooks_dir = s:readSetting("ebooks_dir"),
        auto_sync = s:readSetting("auto_sync") ~= false,
        sync_minutes = tonumber(s:readSetting("sync_minutes")) or SYNC_DEFAULT,
        rate_until = tonumber(s:readSetting("rate_until")),
        sync_books = s:readSetting("sync_books") ~= false,
        sync_notes = s:readSetting("sync_notes") ~= false,
        sync_ai = s:readSetting("sync_ai") ~= false,
        sync_position = s:readSetting("sync_position") ~= false,
        position_mode = s:readSetting("position_mode") or "auto",
        pushed_index = s:readSetting("pushed_index") or {},
        pushed_ai = s:readSetting("pushed_ai"),
        last_sync_at = s:readSetting("last_sync_at"),
    }
end

function Syncbox:save_cfg()
    local s = LuaSettings:open(self:settings_path())
    s:saveSetting("base_url", self.cfg.base_url)
    s:saveSetting("device_label", self.cfg.device_label)
    s:saveSetting("scope", self.cfg.scope)
    if self.cfg.last_send then s:saveSetting("last_send", self.cfg.last_send) end
    if self.cfg.last_recv then s:saveSetting("last_recv", self.cfg.last_recv) end
    s:saveSetting("device_token", self.cfg.device_token or "")
    s:saveSetting("syncbox_uuid", self.cfg.syncbox_uuid or "")
    s:saveSetting("registered", self.cfg.registered and true or false)
    s:saveSetting("contacts", self.cfg.contacts or {})
    s:saveSetting("poll_minutes", tonumber(self.cfg.poll_minutes) or POLL_DEFAULT)
    s:saveSetting("seen_ids", self.cfg.seen_ids or {})
    s:saveSetting("notified_ids", self.cfg.notified_ids or {})
    s:saveSetting("unseen_count", tonumber(self.cfg.unseen_count) or 0)
    -- Owner Sync
    s:saveSetting("owner_id", self.cfg.owner_id or "")
    s:saveSetting("owner_secret", self.cfg.owner_secret or "")
    s:saveSetting("owner_registered", self.cfg.owner_registered and true or false)
    s:saveSetting("ebooks_dir", self.cfg.ebooks_dir or "")
    s:saveSetting("auto_sync", self.cfg.auto_sync ~= false)
    s:saveSetting("sync_minutes", tonumber(self.cfg.sync_minutes) or SYNC_DEFAULT)
    s:saveSetting("sync_books", self.cfg.sync_books ~= false)
    s:saveSetting("sync_notes", self.cfg.sync_notes ~= false)
    s:saveSetting("sync_ai", self.cfg.sync_ai ~= false)
    s:saveSetting("sync_position", self.cfg.sync_position ~= false)
    s:saveSetting("position_mode", self.cfg.position_mode or "auto")
    s:saveSetting("pushed_index", self.cfg.pushed_index or {})
    s:saveSetting("pushed_ai", self.cfg.pushed_ai or "")
    if self.cfg.last_sync_at then s:saveSetting("last_sync_at", self.cfg.last_sync_at) end
    s:saveSetting("rate_until", tonumber(self.cfg.rate_until) or 0)
    s:flush()
end

--- Địa chỉ nhận của máy (UUID v4).
--- Bẫy máy cũ: G_reader_settings device_id có thể là chuỗi legacy (32 hex không dấu
--- gạch, vd máy Tab8C này) → KHÔNG phải UUID v4 → fallback sang UUID riêng của syncbox
--- (sinh 1 lần, lưu trong settings syncbox; KHÔNG đụng device_id chung của KOReader).
function Syncbox:device_id()
    local id
    pcall(function() id = G_reader_settings:readSetting("device_id") end)
    -- lowercase: KOReader random.uuid() viết HOA (%02X) — server chuẩn hoá về lowercase
    if type(id) == "string" and Util.uuid_valid(id) then return id:lower() end
    if Util.uuid_valid(self.cfg and self.cfg.syncbox_uuid) then
        return self.cfg.syncbox_uuid:lower()
    end
    local uuid
    pcall(function() uuid = require("random").uuid() end)
    if not Util.uuid_valid(uuid) then
        -- dự phòng: ghép UUID v4 thủ công từ token hex (nth byte → variant [89ab])
        local t = Util.new_token()
        local variants = { "8", "9", "a", "b" }
        uuid = t:sub(1, 8) .. "-" .. t:sub(9, 12) .. "-4" .. t:sub(13, 15)
            .. "-" .. variants[(t:byte(16) % 4) + 1] .. t:sub(17, 19)
            .. "-" .. t:sub(20, 31)
    end
    uuid = uuid:lower()
    self.cfg.syncbox_uuid = uuid
    pcall(function() self:save_cfg() end)
    Util.log_event("device_id legacy → syncbox UUID " .. uuid:sub(1, 8))
    return uuid
end

--- device_token bí mật — quyền ĐỌC hộp thư; sinh 1 lần rồi giữ nguyên.
function Syncbox:device_token()
    if Util.token_valid(self.cfg.device_token) then return self.cfg.device_token end
    local tok = Util.new_token()
    self.cfg.device_token = tok
    self.cfg.registered = false
    self:save_cfg()
    return tok
end

function Syncbox:api()
    return Api.new{ base_url = self.cfg.base_url }
end

--- API cho poll/auto-sync: timeout NGẮN + thử lại có nhường UI để KHÔNG chặn UI > 3s (ANR).
-- FIX 14/12 (chuyên gia): total 4→3.5s (đệm an toàn 5s ANR), retries 1→3 kèm retry_hook =
-- co_yield() giữa các lần thử (THAY socket.sleep vốn chặn main thread → tránh ANR thật).
function Syncbox:poll_api()
    return Api.new{
        base_url = self.cfg.base_url,
        block_timeout = 2.5,
        total_timeout = 3.5,
        download_block = 2,
        download_total = 4, -- tải nguyên file (P2: sách to vẫn dính — xem KEHOACH-TIEP-THEO)
        retries = 3,
        retry_hook = function()
            if SYNC_CO and coroutine.running() == SYNC_CO then
                coroutine.yield() -- trong sync: nhường UI (không ngủ → không chặn main thread)
                return true       -- đã tự xử lý backoff → api không socket.sleep
            end
            return false          -- ngoài sync: để api ngủ (socket.sleep) như cũ
        end,
    }
end

function Syncbox:current_md5()
    local ds = self.ui and self.ui.doc_settings
    if not ds then return nil end
    local md5
    pcall(function() md5 = ds:readSetting("partial_md5_checksum") end)
    return md5
end

--- Đăng ký token 1 lần (im lặng). false + err nếu lỗi.
function Syncbox:ensure_registered(api)
    if self.cfg.registered then return true end
    local device_id = self:device_id()
    if not Util.uuid_valid(device_id) then
        return nil, { kind = "local", message = "device_id không hợp lệ" }
    end
    local ok, err = api:register(device_id, self.cfg.device_label, self:device_token())
    if ok then
        self.cfg.registered = true
        self:save_cfg()
        Util.log_event("register OK")
        return true
    end
    Util.log_event("register FAIL " .. tostring(err and (err.reason or err.kind or err.message)))
    return false, err
end

--------------------------------------------------------------------------------
-- Init / menu
--------------------------------------------------------------------------------

function Syncbox:init()
    CURRENT = self
    self.cfg = self:load_cfg()
    -- Tạo sẵn thư mục ebooks ngay khi plugin nạp (máy mới cài sẽ thấy thư mục)
    pcall(function() Util.ensure_dir(self:ebooks_dir()) end)
    if self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end

    if self.ui.document then
        local ok, err = pcall(function()
            self.ui:registerPostReaderReadyCallback(function()
                self:onBookReady()
            end)
        end)
        if not ok then
            logger.warn("syncbox: hook ReaderReady failed:", tostring(err))
        end
    end

    -- dọn pending cũ (không chặn khởi động)
    UIManager:scheduleIn(8, function()
        pcall(function()
            local n = Merge.cleanup_stale(30)
            if n > 0 then Util.log_event("cleanup pending: " .. n) end
        end)
    end)

    -- Tự kiểm tra hộp thư định kỳ (mặc định 10 phút — người dùng tắt được)
    self:_arm_poll(60)
    -- Tự đồng bộ nhóm (Owner Sync) — lần đầu sau 20s
    self:_arm_auto(20)
end

function Syncbox:addToMainMenu(menu_items)
    -- Tab "Chức năng" (do vlcplayer đăng ký; LITE do tts đăng ký)
    if menu_items.vlcplayer == nil then
        menu_items.vlcplayer = { text = _("Chức năng"), icon = "play" }
    end

    local recv_text = _("Hộp thư đến…")
    local n = tonumber(self.cfg.unseen_count) or 0
    if n > 0 then
        recv_text = recv_text .. string.format(" (%d)", n)
    end

    menu_items.syncbox = {
        text = _("Đồng bộ (SYNC)"),
        sorting_hint = "vlcplayer",
        sub_item_table = {
            {
                text = _("Đồng bộ nhiều máy (nhóm)…"),
                sub_item_table = {
                    {
                        text = _("Thiết lập nhóm…"),
                        callback = function() self:onOwnerSetup() end,
                    },
                    {
                        text = _("↑ Gửi lên nhóm"),
                        callback = function() self:onSyncUp() end,
                    },
                    {
                        text = _("↓ Tải về từ nhóm"),
                        callback = function() self:onSyncDown() end,
                    },
                    {
                        text = _("↑↓ Gửi + Tải ngay"),
                        callback = function() self:onAutoSyncNow() end,
                    },
                    {
                        text = _("Đẩy lại sách lên nhóm…"),
                        callback = function() self:onForcePushBooks() end,
                    },
                    {
                        text = _("Máy trong nhóm…"),
                        callback = function() self:onOwnerDevices() end,
                    },
                    {
                        text = _("Cài đặt tự động…"),
                        callback = function() self:onAutoSettings() end,
                    },
                    {
                        text = _("Thành phần đồng bộ"),
                        sub_item_table = {
                            {
                                text = _("Gửi & nhận sách (thư mục ebooks)"),
                                checked_func = function() return self.cfg.sync_books ~= false end,
                                callback = function() self:_toggle_setting("sync_books") end,
                            },
                            {
                                text = _("Gửi & nhận ghi chú / nét vẽ / highlight"),
                                checked_func = function() return self.cfg.sync_notes ~= false end,
                                callback = function() self:_toggle_setting("sync_notes") end,
                            },
                            {
                                text = _("Gửi & nhận ghi chú AI"),
                                checked_func = function() return self.cfg.sync_ai ~= false end,
                                callback = function() self:_toggle_setting("sync_ai") end,
                            },
                            {
                                text = _("Gửi & nhận vị trí đang đọc"),
                                checked_func = function() return self.cfg.sync_position ~= false end,
                                callback = function() self:_toggle_setting("sync_position") end,
                            },
                            {
                                text = _("Cách nhận vị trí…"),
                                callback = function()
                                    UI.position_mode_dialog(self.cfg, function(mode)
                                        self.cfg.position_mode = mode
                                        self:save_cfg()
                                        UI.notify(_("Đã lưu cách nhận vị trí"))
                                    end)
                                end,
                            },
                            {
                                text = _("Tự động đồng bộ (mở app · mỗi giờ · đóng sách · khi thoát)"),
                                checked_func = function() return self.cfg.auto_sync ~= false end,
                                callback = function() self:_toggle_setting("auto_sync") end,
                            },
                        },
                    },
                    {
                        text = _("Nhật ký đồng bộ"),
                        callback = function() self:onAutoLog() end,
                    },
                    {
                        text = _("Rời nhóm…"),
                        callback = function() self:onOwnerLeave() end,
                    },
                },
            },
            {
                text = _("Gửi cho máy khác…"),
                callback = function() self:onSend() end,
            },
            {
                text = recv_text,
                callback = function() self:onSync() end,
            },
            {
                text = _("Trang tổng…"),
                callback = function() self:onShelf() end,
            },
            {
                text = _("Địa chỉ của tôi…"),
                callback = function() self:onMyAddress() end,
            },
            {
                text = _("Sổ địa chỉ…"),
                callback = function() self:onContacts() end,
            },
            {
                text = _("Gói đang chờ…"),
                callback = function() self:onPending() end,
            },
            {
                text = _("Máy chủ & tên máy…"),
                callback = function() self:onSettings() end,
            },
            {
                text = _("Trợ giúp"),
                callback = function() UI.show_text(_("Trợ giúp đồng bộ"), UI.HELP_TEXT) end,
            },
        },
    }
end

--------------------------------------------------------------------------------
-- Gửi
--------------------------------------------------------------------------------

function Syncbox:onSend()
    if self.busy then UI.notify(_("Đang bận, thử lại sau")); return end
    UI.send_target_dialog(
        function() self:_pick_direct_target() end,
        function() self:_pick_public_target() end
    )
end

--- Đích = 1 UUID cụ thể (sổ địa chỉ hoặc nhập tay).
function Syncbox:_pick_direct_target()
    local function ask_uuid()
        UI.uuid_input_dialog(
            _("Gửi cho máy nào?"),
            _("Dán UUID máy nhận (xem ở máy kia: SYNC → Địa chỉ của tôi)."),
            function(uuid)
                if not Util.uuid_valid(uuid) then
                    UI.error(_("UUID không đúng định dạng (cần dạng 8-4-4-4-12)."))
                    return
                end
                self:_begin_send({ kind = "direct", to_device = uuid, name = uuid:sub(1, 8) })
            end
        )
    end

    local contacts = self.cfg.contacts or {}
    if #contacts == 0 then
        ask_uuid()
        return
    end
    UI.list_dialog(
        _("Chọn máy nhận"),
        contacts,
        function(c)
            local label = (c.label and c.label ~= "") and c.label or "?"
            return string.format("%s · %s", label, tostring(c.uuid or ""):sub(1, 8))
        end,
        function(c)
            if not Util.uuid_valid(c.uuid) then
                UI.error(_("Sổ địa chỉ có mục sai UUID — xoá rồi thêm lại."))
                return
            end
            self:_begin_send({ kind = "direct", to_device = c.uuid, name = c.label or "" })
        end,
        {
            more_label = _("Nhập UUID mới…"),
            on_more = ask_uuid,
        }
    )
end

--- Đích = Trang tổng (công khai 48h) — bắt buộc có tên sách.
function Syncbox:_pick_public_target()
    UI.title_note_dialog(function(title, note)
        self:_begin_send({ kind = "public", title = title, note = note })
    end)
end

--- Quét dữ liệu → chọn loại → gửi theo `target`.
function Syncbox:_begin_send(target)
    -- BÀI HỌC: .sdr phải được lưu NGAY trước khi quét/gửi (highlight mới còn trong RAM)
    self:_flush_open_doc()
    local tmpdir = Util.tmp_dir() .. "/s" .. tostring(os.time())
    if not Util.ensure_dir(tmpdir) then
        UI.error(_("Không tạo được thư mục tạm"))
        return
    end

    local scan, err = Scan.collect{
        scope = { ai_notes = true, notes = true, pagestrokes = true, annotations = true, book = true, position = true },
        ui = self.ui,
        book_path = self.ui.document and self.ui.document.file or nil,
        tmpdir = tmpdir,
        device_label = self.cfg.device_label,
        app = "KhoSach syncbox",
    }

    if not scan then
        remove_tree(tmpdir)
        if err and err.kind == "empty" then
            UI.info(_("Không có dữ liệu để gửi (chưa có ghi chú/nét vẽ)."))
        else
            UI.error(_("Không quét được dữ liệu"))
        end
        return
    end

    local stats = {}
    for _i = 1, #scan.items do
        local it = scan.items[_i]
        stats[it.kind] = (stats[it.kind] or 0) + 1
        stats[it.kind .. "_bytes"] = (stats[it.kind .. "_bytes"] or 0) + it.size
    end

    UI.scope_dialog(stats, self.cfg.scope, function(scope)
        local sub = self:_subset(scan, scope)
        if not sub then
            remove_tree(tmpdir)
            UI.info(_("Không có dữ liệu cho lựa chọn này."))
            return
        end
        self.cfg.scope = scope
        self:save_cfg()
        NetworkMgr:runWhenOnline(function()
            self:do_send(sub, tmpdir, target)
        end)
    end, function()
        remove_tree(tmpdir)
    end, scan.skipped)
end

function Syncbox:_subset(scan, scope)
    local items, files = {}, {}
    local bytes = 0
    for _i = 1, #scan.items do
        local it = scan.items[_i]
        if scope[it.kind] then
            local c = {}
            for k, v in pairs(it) do c[k] = v end
            c.index = #items + 1
            items[#items + 1] = c
            files[#files + 1] = {
                index = c.index, name = c.name, kind = c.kind, size = c.size,
                sha256 = c.sha256, book_md5 = c.book_md5,
                book_key_kind = c.book_key_kind, book_title = c.book_title,
            }
            bytes = bytes + c.size
        end
    end
    if #items == 0 then return nil end
    local m = {}
    for k, v in pairs(scan.manifest) do m[k] = v end
    m.files = files
    m.total_bytes = bytes
    m.scope = {
        ai_notes = scope.ai_notes and true or false,
        notes = scope.notes and true or false,
        pagestrokes = scope.pagestrokes and true or false,
        annotations = scope.annotations and true or false,
        book = scope.book and true or false,
        position = scope.position and true or false,
    }
    return { manifest = m, items = items }
end

function Syncbox:do_send(sub, tmpdir, target)
    self.busy = true
    local api = self:api()
    local out = {}
    Util.log_event(string.format("send start kind=%s files=%d bytes=%d",
        tostring(target.kind), #sub.items, sub.manifest.total_bytes))

    local ran = run_blocking(target.kind == "public"
            and _("Đang đăng lên Trang tổng…") or _("Đang gửi dữ liệu…"),
        function()
            local ok, created
            if target.kind == "public" then
                ok, created = api:publish(target.title, target.note, sub.manifest)
            else
                ok, created = api:send(target.to_device, sub.manifest)
            end
            if not ok then out.err = created; return end
            out.created = created

            for _i = 1, #sub.items do
                local it = sub.items[_i]
                local pok, perr = self:_upload_item(api, out.created.id, it, tmpdir)
                if not pok then
                    Util.log_event(string.format(
                        "upload FAIL idx=%d kind=%s size=%s sha=%s → status=%s code=%s msg=%s",
                        tonumber(it.index) or -1, tostring(it.kind), tostring(it.size),
                        tostring(it.sha256 or "-"),
                        tostring(perr and perr.status), tostring(perr and perr.code),
                        tostring(perr and perr.message)))
                    pcall(function()
                        local fsz = lfs.attributes(it.path, "size")
                        local fsh = Util.sha256_file(it.path)
                        Util.log_event(string.format(
                            "upload actual: file_size=%s file_sha=%s",
                            tostring(fsz), tostring(fsh)))
                        -- giữ bản sao để phân tích (xem sha host có khớp không)
                        pcall(function()
                            local keep = Util.data_dir() .. "/fail-idx" .. tostring(it.index)
                                .. "-" .. tostring(it.kind) .. ".bin"
                            Util.copy_file(it.path, keep)
                        end)
                    end)
                    out.err = perr; return
                end
            end

            local cok, cerr = api:commit(out.created.id)
            if not cok then out.err = cerr; return end
            out.committed = true
        end)

    self.busy = false
    remove_tree(tmpdir)

    if not ran then
        Util.log_event("send FAIL task_error")
        UI.error(_("Lỗi khi gửi dữ liệu (xem nhật ký)."))
        return
    end
    if out.err then
        Util.log_event(string.format("send FAIL kind=%s status=%s code=%s msg=%s expected=%s",
            tostring(out.err.kind), tostring(out.err.status), tostring(out.err.code),
            tostring(out.err.message), tostring(out.err.expected)))
        UI.error(Api.error_text(out.err))
        return
    end
    if not out.committed or not out.created then
        UI.error(_("Gửi không hoàn tất"))
        return
    end

    local expires = out.created.expires_at or (os.time() + 172800)
    self.cfg.last_send = {
        at = os.time(),
        id8 = tostring(out.created.id):sub(1, 8),
        files = #sub.items,
        bytes = sub.manifest.total_bytes,
        kind = target.kind,
    }
    self:save_cfg()
    Util.log_event(string.format("send OK id=%s kind=%s files=%d bytes=%d",
        tostring(out.created.id):sub(1, 8), tostring(target.kind),
        #sub.items, sub.manifest.total_bytes))

    local text
    if target.kind == "public" then
        text = string.format(
            _("Đã đăng lên Trang tổng:\n• %s\n• %d file · %s\nHết hạn: %s"),
            target.title, #sub.items, Util.human_size(sub.manifest.total_bytes),
            Util.fmt_time(expires))
    else
        local who = (target.name and target.name ~= "") and target.name
            or tostring(target.to_device):sub(1, 8)
        text = string.format(
            _("Đã gửi tới %s:\n• %d file · %s\nGói nằm trong hộp thư máy nhận, hết hạn: %s"),
            who, #sub.items, Util.human_size(sub.manifest.total_bytes),
            Util.fmt_time(expires))
    end
    UI.info(text, 8)
end

--------------------------------------------------------------------------------
-- Nhận: hộp thư của máy này
--------------------------------------------------------------------------------

function Syncbox:onSync()
    if self.busy then UI.notify(_("Đang bận, thử lại sau")); return end
    NetworkMgr:runWhenOnline(function()
        self:do_mailbox()
    end)
end

function Syncbox:do_mailbox()
    self.busy = true
    local api = self:api()
    local out = {}
    local ran = run_blocking(_("Đang kiểm tra hộp thư…"), function()
        local rok, rerr = self:ensure_registered(api)
        if rok == nil then out.err = rerr; return end
        if not rok then out.err = rerr; return end
        local ok, mb = api:mailbox(self:device_id(), self:device_token())
        if not ok then out.err = mb else out.mb = mb end
    end)
    self.busy = false

    if not ran then
        UI.error(_("Lỗi khi kiểm tra hộp thư (xem nhật ký)."))
        return
    end
    if out.err then
        UI.error(Api.error_text(out.err))
        return
    end

    local items = (out.mb and out.mb.items) or {}
    self.cfg.seen_ids = mark_ids(self.cfg.seen_ids, items, 100)
    self.cfg.unseen_count = 0
    self:save_cfg()

    if #items == 0 then
        UI.info(_("Hộp thư trống.\nChưa có máy nào gửi riêng cho UUID của máy này."))
        return
    end
    UI.list_dialog(
        string.format(_("Hộp thư — %d gói chờ"), #items),
        items,
        self._fmt_item,
        function(e)
            self:do_fetch(e.id, { ack = true })
        end
    )
end

--- Định dạng 1 dòng cho danh sách hộp thư / trang tổng.
function Syncbox._fmt_item(e)
    local from = Util.str(e.from and e.from.label)
    if from == "" then from = Util.str(e.from and e.from.device_id8) end
    if from == "" then from = "?" end
    local parts = { from }
    local title = Util.str(e.title)
    if title ~= "" then parts[#parts + 1] = _("Sách: ") .. title end
    parts[#parts + 1] = string.format("%d file", tonumber(e.file_count) or 0)
    parts[#parts + 1] = Util.human_size(tonumber(e.total_bytes) or 0)
    parts[#parts + 1] = Util.fmt_time(tonumber(e.created_at) or os.time())
    return table.concat(parts, " · ")
end

--------------------------------------------------------------------------------
-- Trang tổng (kệ công khai)
--------------------------------------------------------------------------------

function Syncbox:onShelf()
    if self.busy then UI.notify(_("Đang bận, thử lại sau")); return end
    NetworkMgr:runWhenOnline(function()
        self:do_shelf(0)
    end)
end

function Syncbox:do_shelf(offset)
    self.busy = true
    local api = self:api()
    local out = {}
    local ran = run_blocking(_("Đang tải Trang tổng…"), function()
        local ok, res = api:shelf(offset or 0)
        if not ok then out.err = res else out.res = res end
    end)
    self.busy = false

    if not ran then
        UI.error(_("Lỗi khi tải Trang tổng (xem nhật ký)."))
        return
    end
    if out.err then
        UI.error(Api.error_text(out.err))
        return
    end

    local res = out.res or {}
    local items = res.items or {}
    if #items == 0 and (offset or 0) == 0 then
        UI.info(_("Trang tổng trống — chưa ai đăng chia sẻ công khai."))
        return
    end
    if #items == 0 then
        UI.info(_("Hết gói ở trang này."))
        return
    end
    local opts = {}
    if res.next_offset then
        opts.more_label = _("Trang sau…")
        opts.on_more = function() self:do_shelf(res.next_offset) end
    end
    UI.list_dialog(
        string.format(_("Trang tổng — %d gói công khai"), #items),
        items,
        self._fmt_item,
        function(e)
            self:do_fetch(e.id, {
                ack = false,
                ok_text = _("Tải về"),
                cancel_text = _("Đóng"),
            })
        end,
        opts
    )
end

--------------------------------------------------------------------------------
-- Xem trước / Tải / Áp
--------------------------------------------------------------------------------

--- Xem trước 1 gói. opts: {ack, ok_text, cancel_text} — ack=false (trang tổng)
--- thì chỉ tải về, không báo máy chủ.
function Syncbox:do_fetch(id, opts)
    opts = opts or { ack = true }
    self.busy = true
    local api = self:api()
    local out = {}
    local ran = run_blocking(_("Đang đọc thông tin gói…"), function()
        local ok, man = api:get(id)
        if not ok then out.err = man; return end
        out.man = man
    end)
    self.busy = false

    if not ran then UI.error(_("Lỗi khi đọc gói (xem nhật ký).")); return end
    if out.err then UI.error(Api.error_text(out.err)); return end
    if not out.man then UI.error(_("Không đọc được thông tin gói")); return end

    local on_reject = nil
    if opts.ack ~= false then
        on_reject = function() self:do_reject(id, opts) end
    end
    UI.preview_dialog(out.man,
        function() self:do_accept(id, opts) end,
        on_reject,
        opts)
end

function Syncbox:do_accept(id, opts)
    opts = opts or { ack = true }
    if self.busy then UI.notify(_("Đang bận, thử lại sau")); return end
    self.busy = true

    local tmp = Util.tmp_dir() .. "/r" .. tostring(os.time())
    Util.ensure_dir(tmp)
    local api = self:api()
    local out = { files = {} }
    Util.log_event("recv start id=" .. tostring(id):sub(1, 8))

    local ran = run_blocking(_("Đang nhận dữ liệu…"), function()
        if opts.ack ~= false then
            local rok, rerr = self:ensure_registered(api)
            if not rok then out.err = rerr; return end
        end
        local ok, man = api:get(id)
        if not ok then out.err = man; return end
        out.man = man

        for _i = 1, #(man.files or {}) do
            local f = man.files[_i]
            local dest = tmp .. "/" .. tostring(f.index)
            local gok, res = api:get_file(id, f.index, dest, f.size, f.sha256)
            if not gok then out.err = res; return end
            out.files[#out.files + 1] = { f = f, path = dest }
        end
    end)

    if not ran then
        self.busy = false
        remove_tree(tmp)
        Util.log_event("recv FAIL task_error")
        UI.error(_("Lỗi khi nhận dữ liệu (xem nhật ký)."))
        return
    end
    if out.err then
        self.busy = false
        remove_tree(tmp)
        Util.log_event("recv FAIL " .. tostring(out.err.kind or out.err.message))
        UI.error(Api.error_text(out.err))
        return
    end

    -- E5.4: tải từ Trang tổng/hộp thư cũng lưu vào thư viện (ebooks_dir), không
    -- để rơi vào sandbox books-inbox (người dùng không thấy).
    local ok_apply, summary = pcall(self.apply_received, self, out.man, out.files,
        { book_dir = self:ebooks_dir() })
    if not ok_apply then
        summary = { ai_notes = 0, notes = 0, pagestrokes = 0, annotations = 0,
                    errors = { tostring(summary) } }
    end
    remove_tree(tmp)

    -- ack (xoá trên server) — chỉ gói hộp thư; lỗi mạng không mất dữ liệu đã áp
    local aout = {}
    if opts.ack ~= false then
        run_blocking(_("Đang xác nhận…"), function()
            local aok, aerr = api:ack(id, "accept", self:device_id(), self:device_token())
            if not aok then aout.err = aerr end
        end)
    end

    self.busy = false
    self.cfg.last_recv = { at = os.time(), id8 = tostring(id):sub(1, 8), files = #(out.files or {}) }
    self.cfg.seen_ids = mark_ids(self.cfg.seen_ids, { { id = id } }, 100)
    self:save_cfg()
    Util.log_event(string.format("recv OK id=%s files=%d ack=%s",
        tostring(id):sub(1, 8), #(out.files or {}), tostring(opts.ack ~= false)))

    if (summary.books or 0) > 0 then
        self:_refresh_library()
    end
    local text = self:summary_text(summary)
    if aout.err then
        text = text .. "\n\n" .. _("Lưu ý: chưa báo được máy chủ (gói sẽ tự hết hạn sau 48 giờ).")
    end
    UI.info(text, 8)
end

function Syncbox:do_reject(id, opts)
    opts = opts or { ack = true }
    if opts.ack == false then return end
    local api = self:api()
    local out = {}
    local ran = run_blocking(_("Đang từ chối…"), function()
        local rok, rerr = self:ensure_registered(api)
        if not rok then out.err = rerr; return end
        local ok, err = api:ack(id, "reject", self:device_id(), self:device_token())
        if not ok then out.err = err end
    end)
    if not ran or out.err then
        UI.error(Api.error_text(out.err))
    else
        UI.notify(_("Đã từ chối và xoá trên máy chủ"))
    end
end

--- Áp dữ liệu đã tải. @return summary table
--- opts.book_dir: nơi lưu sách nhận (mặc định koreader/books-inbox — owner sync dùng ebooks).
function Syncbox:apply_received(man, files, opts)
    local res = { ai_notes = 0, notes = 0, pagestrokes = 0, annotations = 0, book = 0, errors = {} }
    local sender = man and man.from and man.from.label or ""
    local book_dir = (opts and opts.book_dir) or (DataStorage:getDataDir() .. "/books-inbox")
    res.book_dir = book_dir
    Util.log_event("apply book_dir=" .. tostring(book_dir))

    -- E6d: index md5 của sách ĐÃ CÓ trong `book_dir` — chặn tạo "Tên (1).epub"
    -- trùng NỘI DUNG. Bằng chứng lỗi: 4 file `doyle-land-of-mist*.epub` cùng
    -- md5 `e55b3b837710c338b216bc6792a03ab9` trên A54 (mỗi lần nhận 1 bản mới).
    -- Trước đây chỉ so TÊN (unique_path) → không phát hiện.
    -- Lười tạo index: chỉ đụng khi thật sự gặp mục kind=="book".
    local have_idx
    local function have_map()
        if have_idx then return have_idx end
        have_idx = {}
        if type(book_dir) == "string" and book_dir ~= "" then
            local okl, entries = pcall(Util.list_entries, book_dir)
            if okl and type(entries) == "table" then
                for _i = 1, #entries do
                    local e = entries[_i]
                    local nm = e.name or ""
                    local ext = nm:match("%.([%w]+)$")
                    ext = ext and ext:lower() or ""
                    if e.mode == "file" and not Scan.is_temp(nm)
                            and Scan.is_book_ext(ext) then
                        local p = book_dir .. "/" .. nm
                        local md5 = Util.partial_md5(p)
                        if md5 then have_idx[md5] = p end
                    end
                end
            end
        end
        return have_idx
    end

    for _i = 1, #(files or {}) do
        local item = files[_i]
        local f = item.f
        if f.kind == "book" then
            -- Sách: kiểm partial_md5 (khoá sách) rồi lưu — KHÔNG ghi đè file cũ.
            local name = Util.safe_basename(f.name)
            local expect = Util.str(f.book_md5)
            local got = Util.partial_md5(item.path)
            if not name or expect == "" then
                res.errors[#res.errors + 1] = "book: bad_item"
            elseif got ~= expect then
                res.errors[#res.errors + 1] = "book: md5 mismatch"
            else
                local dir = book_dir
                if not Util.ensure_dir(dir) then
                    res.errors[#res.errors + 1] = "book: no_dir"
                elseif have_map()[expect] then
                    -- E6d: ĐÃ CÓ sách cùng nội dung → KHÔNG copy lại lần nữa.
                    -- Vẫn trả book_map để caller nối position/notes vào file cũ.
                    res.book_dup = (res.book_dup or 0) + 1
                    res.book_map = res.book_map or {}
                    res.book_map[expect] = have_map()[expect]
                    Util.log_event("book dup (md5 đã có) → bỏ qua " .. name)
                else
                    local dest = Util.unique_path(dir, name)
                    local okc = Util.copy_file(item.path, dest)
                    if okc then
                        res.book = (res.book or 0) + 1
                        res.book_paths = res.book_paths or {}
                        res.book_paths[#res.book_paths + 1] = dest
                        res.book_map = res.book_map or {}
                        res.book_map[expect] = dest
                    else
                        res.errors[#res.errors + 1] = "book: save_failed"
                    end
                end
            end
        elseif f.kind == "position" then
            local body = Util.read_file(item.path)
            local md5 = Util.str(f.book_md5)
            if body and md5 ~= "" then
                local ok, err = Merge.stage(md5, "position", body, {
                    title = Util.str(f.book_title), sender = sender,
                })
                if ok then
                    res.position = (res.position or 0) + 1
                else
                    res.errors[#res.errors + 1] = "position: " .. tostring(err)
                end
            end
        elseif f.kind == "ai_notes" then
            local name = Util.safe_basename(f.name)
            local text = Util.read_file(item.path)
            if name and text then
                local dest = DataStorage:getDataDir() .. "/ai-notes/" .. name
                local st, err = Merge.apply_ai_notes(dest, text)
                if st then
                    res.ai_notes = res.ai_notes + 1
                else
                    res.errors[#res.errors + 1] = "ai_notes: " .. tostring(err)
                end
            end
        elseif Util.str(f.book_md5) ~= "" then
            local body = Util.read_file(item.path)
            if body then
                local ok, err = Merge.stage(f.book_md5, f.kind, body,
                    { title = Util.str(f.book_title), sender = sender })
                if ok then
                    res[f.kind] = (res[f.kind] or 0) + 1
                else
                    res.errors[#res.errors + 1] = tostring(f.kind) .. ": " .. tostring(err)
                end
            end
        end
    end

    -- Sách đang mở → áp ngay ghi chú/highlight/nét vẽ (KHÔNG nhảy trang):
    -- vị trí để pending, chỉ áp khi mở lại sách (tránh dìm trang khi 2 máy cùng đọc).
    local md5 = self:current_md5()
    if md5 and Merge.has_pending(md5) then
        local skip
        if self.ui and self.ui.document then skip = { position = true } end
        local summary = Merge.apply_pending(self.ui, md5,
            { skip = skip, mode = self.cfg.position_mode })
        if summary then
            res.applied_now = true
            for k, v in pairs(summary.errors or {}) do
                res.errors[#res.errors + 1] = "apply:" .. tostring(v)
            end
        end
    end

    return res
end

--- E5.4: sau khi lưu sách, đưa FileManager về thư viện + refresh để thấy ngay.
function Syncbox:_refresh_library()
    local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
    if not (ok_fm and FileManager and FileManager.instance) then return end
    local dir = self:ebooks_dir()
    UIManager:nextTick(function()
        -- E6a: dir = nil (elite chưa cấp tree) → chỉ refresh, không reinit(nil).
        local ok_reinit = false
        if type(dir) == "string" and dir ~= "" then
            ok_reinit = pcall(function()
                FileManager.instance:reinit(dir)
            end)
        end
        if not ok_reinit then
            pcall(function() FileManager.instance:onRefresh() end)
        end
    end)
end

function Syncbox:summary_text(res)
    local lines = { _("Đã nhận dữ liệu:") }
    if (res.books or 0) > 0 then
        lines[#lines + 1] = string.format(_("• Sách: %d file (lưu ở %s)"),
            res.books, res.book_dir or "koreader/books-inbox")
    end
    -- E6d: sách trùng nội dung đã bị bỏ — báo để người dùng biết không phải lỗi mất sách.
    if (res.book_dup or 0) > 0 then
        lines[#lines + 1] = string.format(
            _("• %d sách trùng nội dung — đã bỏ, không tạo bản (1)"), res.book_dup)
    end
    if (res.position or 0) > 0 then
        lines[#lines + 1] = _("• Vị trí đọc: sách sẽ mở đúng trang đó.")
    end
    if res.ai_notes and res.ai_notes > 0 then
        lines[#lines + 1] = string.format(_("• Ghi chú AI: %d file"), res.ai_notes)
    end
    if res.notes and res.notes > 0 then
        lines[#lines + 1] = string.format(_("• Nét vẽ ghi chú: %d sách"), res.notes)
    end
    if res.pagestrokes and res.pagestrokes > 0 then
        lines[#lines + 1] = string.format(_("• Nét vẽ trên trang: %d sách"), res.pagestrokes)
    end
    if res.annotations and res.annotations > 0 then
        lines[#lines + 1] = string.format(_("• Note/highlight: %d sách"), res.annotations)
    end
    if (res.notes or 0) + (res.pagestrokes or 0) + (res.annotations or 0) > 0 then
        lines[#lines + 1] = _("Các mục theo sách sẽ tự áp khi mở sách đó.")
    end
    if res.applied_now then
        lines[#lines + 1] = _("Đã áp cho sách đang mở.")
    end
    if #res.errors > 0 then
        lines[#lines + 1] = string.format(_("Có %d mục lỗi (xem nhật ký)."), #res.errors)
    end
    return table.concat(lines, "\n")
end

--------------------------------------------------------------------------------
-- Tự kiểm tra hộp thư (thông báo khi có gói mới)
--------------------------------------------------------------------------------

function Syncbox:_poll_minutes()
    local mins = tonumber(self.cfg.poll_minutes) or POLL_DEFAULT
    if mins < 0 then mins = 0 end
    return mins
end

--- Đặt lịch 1 lần kiểm tra. Tắt hẳn khi poll_minutes <= 0.
function Syncbox:_arm_poll(first_seconds)
    local mins = self:_poll_minutes()
    if mins <= 0 then return end
    local seconds = tonumber(first_seconds) or (mins * 60)
    self.poll_armed = true
    UIManager:scheduleIn(seconds, function()
        pcall(function() self:_poll_tick() end)
    end)
end

function Syncbox:_poll_tick()
    if CURRENT and CURRENT ~= self then return end -- timer của instance cũ → bỏ
    local mins = self:_poll_minutes()
    if mins <= 0 then
        self.poll_armed = false
        return
    end
    -- Đặt lịch tiếp NGAY (dù tick này lỗi thì nhịp vẫn chạy)
    self:_arm_poll(mins * 60)

    if self.busy then return end
    if not NetworkMgr:isOnline() then return end   -- không tự bật wifi
    if self.cfg.register_blocked then return end   -- token mismatch đã báo 1 lần
    if not Util.uuid_valid(self:device_id()) then return end

    local api = self:poll_api()
    local out = {}
    pcall(function()
        if not self.cfg.registered then
            local rok = self:ensure_registered(api)
            if not rok then return end
        end
        local ok, mb = api:mailbox(self:device_id(), self:device_token())
        if not ok then
            if mb and mb.reason == "token_mismatch" then
                self.cfg.register_blocked = true
                self:save_cfg()
            end
            Util.log_event("poll FAIL " .. tostring(mb and (mb.reason or mb.kind or mb.message)))
            return
        end
        out.mb = mb
    end)

    local items = (out.mb and out.mb.items) or {}
    if not out.mb then return end

    -- Gói mới = chưa từng thấy + chưa từng báo
    local fresh = {}
    for _i = 1, #items do
        local e = items[_i]
        if not id_in(self.cfg.seen_ids, e.id) and not id_in(self.cfg.notified_ids, e.id) then
            fresh[#fresh + 1] = e
        end
    end
    local unseen = 0
    for _i = 1, #items do
        if not id_in(self.cfg.seen_ids, items[_i].id) then unseen = unseen + 1 end
    end
    self.cfg.unseen_count = unseen
    -- Đang đọc sách → KHÔNG hiện hộp thoại (chỉ giữ badge); hiện ở lượt poll khi về FileManager.
    if (self.ui and self.ui.document) then
        self:save_cfg()
        return
    end
    if #fresh > 0 then
        self.cfg.notified_ids = mark_ids(self.cfg.notified_ids, fresh, 100)
        self:save_cfg()
        self:_offer_new(fresh)
    else
        self:save_cfg()
    end
end

--- Hộp thoại "Có gói mới…" (chỉ khi KOReader đang mở).
function Syncbox:_offer_new(items)
    local n = #items
    local from = ""
    local title = ""
    if items[1] then
        if items[1].from and items[1].from.label and items[1].from.label ~= "" then
            from = items[1].from.label
        end
        if items[1].title and items[1].title ~= "" then
            title = items[1].title
        end
    end
    local line = string.format(_("Có %d gói dữ liệu mới"), n)
    if from ~= "" then line = line .. " " .. _("từ") .. " " .. from end
    if title ~= "" then line = line .. "\n" .. string.format(_("Sách: %s"), title) end
    if n > 1 then
        line = line .. "\n" .. string.format(_("(và %d gói khác)"), n - 1)
    end
    line = line .. "\n\n" .. _("Bấm Xem ngay để xem trước và Chấp nhận.")

    local box
    box = ConfirmBox:new{
        text = line,
        ok_text = _("Xem ngay"),
        cancel_text = _("Để sau"),
        ok_callback = function()
            UIManager:close(box)
            self:onSync()
        end,
        cancel_callback = function()
            UIManager:close(box)
        end,
    }
    UIManager:show(box)
end

--------------------------------------------------------------------------------
-- Địa chỉ / Sổ địa chỉ
--------------------------------------------------------------------------------

function Syncbox:onMyAddress()
    UI.address_dialog(self:device_id(), self.cfg.device_label)
end

function Syncbox:onContacts()
    local contacts = self.cfg.contacts or {}
    UI.list_dialog(
        _("Sổ địa chỉ (máy nhận)"),
        contacts,
        function(c)
            local label = (c.label and c.label ~= "") and c.label or _("(không tên)")
            return string.format("%s · %s", label, tostring(c.uuid or ""):sub(1, 8))
        end,
        function(c) self:_contact_actions(c) end,
        {
            more_label = _("＋ Thêm máy nhận…"),
            on_more = function() self:_contact_add() end,
        }
    )
end

function Syncbox:_contact_actions(c)
    local dialog
    dialog = require("ui/widget/buttondialog"):new{
        title = string.format("%s\n%s",
            (c.label and c.label ~= "") and c.label or _("(không tên)"),
            tostring(c.uuid or "")),
        buttons = {
            {
                {
                    text = _("Sao chép UUID"),
                    callback = function()
                        pcall(function() Device.input.setClipboardText(tostring(c.uuid or "")) end)
                        UIManager:close(dialog)
                        UI.notify(_("Đã sao chép UUID"))
                    end,
                },
            },
            {
                {
                    text = _("Xoá khỏi sổ"),
                    callback = function()
                        UIManager:close(dialog)
                        local out = {}
                        for _i = 1, #(self.cfg.contacts or {}) do
                            local e = self.cfg.contacts[_i]
                            if e.uuid ~= c.uuid then out[#out + 1] = e end
                        end
                        self.cfg.contacts = out
                        self:save_cfg()
                        UI.notify(_("Đã xoá"))
                    end,
                },
            },
            {
                {
                    text = _("Đóng"),
                    callback = function() UIManager:close(dialog) end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

function Syncbox:_contact_add()
    UI.uuid_input_dialog(
        _("Thêm máy nhận — UUID"),
        _("Dán UUID máy kia (SYNC → Địa chỉ của tôi) rồi nhập tên máy ở bước sau."),
        function(uuid)
            if not Util.uuid_valid(uuid) then
                UI.error(_("UUID không đúng định dạng (cần dạng 8-4-4-4-12)."))
                return
            end
            for _i = 1, #(self.cfg.contacts or {}) do
                if self.cfg.contacts[_i].uuid == uuid then
                    UI.info(_("UUID này đã có trong sổ địa chỉ."))
                    return
                end
            end
            -- Hỏi tên máy (bỏ qua → để trống)
            local InputDialog = require("ui/widget/inputdialog")
            local dialog
            dialog = InputDialog:new{
                title = _("Tên máy này?"),
                input = "",
                description = _("VD: \"Tab8C · Văn phòng\" — chỉ để bạn dễ nhận ra khi gửi."),
                buttons = {
                    {
                        {
                            text = _("Bỏ qua"),
                            callback = function()
                                UIManager:close(dialog)
                                self:_save_contact(uuid, "")
                            end,
                        },
                        {
                            text = _("Lưu"),
                            callback = function()
                                local name = Util.clean_text(dialog:getInputText(), 100)
                                UIManager:close(dialog)
                                self:_save_contact(uuid, name)
                            end,
                        },
                    },
                },
            }
            UIManager:show(dialog)
            dialog:onShowKeyboard()
        end
    )
end

function Syncbox:_save_contact(uuid, label)
    local list = self.cfg.contacts or {}
    list[#list + 1] = { uuid = uuid, label = label }
    self.cfg.contacts = list
    self:save_cfg()
    UI.notify(_("Đã thêm vào sổ địa chỉ"))
end

--------------------------------------------------------------------------------
-- Owner Sync — nhiều máy cùng 1 chủ (tự động)
--------------------------------------------------------------------------------

function Syncbox:ebooks_dir()
    local d = self.cfg.ebooks_dir
    if type(d) ~= "string" or d == "" then
        -- E5.4: elite ưu tiên thư mục sách trong SAF tree (home_dir/root) —
        -- tránh tải vào sandbox .../koreader/ebooks (người dùng không thấy trong thư viện).
        local ok_a, android = pcall(require, "android")
        if ok_a and android and android.prop and android.prop.flavor == "elite" then
            -- E6a: tree_root() đã chuẩn hoá dấu "/" cuối (Util.tree_root).
            local root = Util.tree_root()
            if type(root) == "string" and root ~= "" then
                local home = G_reader_settings and G_reader_settings:readSetting("home_dir")
                if type(home) == "string" and home ~= "" then
                    home = (home:gsub("/+$", ""))
                    if home == root or home:sub(1, #root + 1) == root .. "/" then
                        d = home
                    end
                end
                if type(d) ~= "string" or d == "" then d = root end
            end
            -- E6a: elite CHƯA có tree → trả nil thay vì rơi xuống
            -- <datadir>/ebooks. Thư mục đó nằm trong sandbox, người dùng không
            -- thấy, và mọi lần tải sách sẽ "biến mất" — đó chính là lỗi đang báo.
            -- Gọi phía dưới đã guard (ensure_dir/list_entries/apply → "no_dir").
            if type(d) ~= "string" or d == "" then return nil end
        end
        if type(d) ~= "string" or d == "" then
            d = DataStorage:getDataDir() .. "/ebooks"
        end
    end
    return d
end

function Syncbox:owner_ready()
    return Util.uuid_valid(self.cfg.owner_id or "")
        and Util.token_valid(self.cfg.owner_secret or "")
end

--- Quét thư mục ebooks: CHỈ file đúng định dạng sách, size ≤ cap, có partial_md5.
--- @return books[], skipped {too_big=n, ext=n, temp=n}
function Syncbox:_ebooks_scan()
    local dir = self:ebooks_dir()
    local skipped = { too_big = 0, ext = 0, temp = 0 }
    -- E6a: dir = nil (elite chưa grant tree) → trả rỗng, KHÔNG raise.
    if type(dir) ~= "string" or dir == "" then return {}, skipped end
    if not Util.ensure_dir(dir) then return {}, skipped end
    local out = {}
    -- E6a: lfs.dir(path trong tree) = Permission denied trên elite
    -- → dùng Util.list_entries (bridge safListDir khi trong tree).
    for _j, e in ipairs(Util.list_entries(dir)) do
        if e.mode == "file" then
            local name = e.name
            local path = dir .. "/" .. name
            local ext = name:match("%.([%w]+)$")
            ext = ext and ext:lower() or ""
            if Scan.is_temp(name) then
                skipped.temp = skipped.temp + 1
            elseif not Scan.is_book_ext(ext) then
                skipped.ext = skipped.ext + 1
            else
                local size = e.size or 0
                if size <= 0 or size > Scan.CAPS.book_file then
                    skipped.too_big = skipped.too_big + 1
                else
                    local md5 = Util.partial_md5(path)
                    if md5 then
                        out[#out + 1] = {
                            path = path, name = name, size = size, md5 = md5,
                            title = Util.safe_basename(path) or name,
                        }
                    end
                end
            end
        end
    end
    return out, skipped
end

--- Tìm thư mục khác đang có sách hợp lệ (khi thư mục cấu hình đang rỗng).
--- @return dir|nil, count
function Syncbox:_find_books_dir()
    local cur = self:ebooks_dir()
    local candidates = {
        DataStorage:getDataDir() .. "/ebooks",
        "/sdcard/ebooks",
        "/sdcard/Books",
        "/sdcard/Download",
    }
    -- E6d: elite CHỈ nhận ứng viên nằm trong root SAF được cấp. Không thì sẽ
    -- "gợi ý đổi thư mục" sang /sdcard/Books trong khi user đã cấp thư mục
    -- "sách" → sync ghi ra ngoài thư viện (người dùng không thấy).
    -- FULL/LITE: filter_fn = nil → giữ nguyên hành vi cũ.
    local filter_fn = nil
    do
        local ok_a, android = pcall(require, "android")
        if ok_a and android and android.prop and android.prop.flavor == "elite" then
            filter_fn = Util.in_tree
        end
    end
    for _i = 1, #candidates do
        local d = candidates[_i]
        -- E6a: d ~= cur (cur có thể nil khi elite chưa grant tree)
        if d ~= cur and (filter_fn == nil or filter_fn(d)) then
            local n = 0
            -- E6a: lfs.attributes/dir trên path ngoài sandbox = denied trên elite
            -- → Util.list_entries (trả rỗng nếu không đọc được, không raise).
            for _j, e in ipairs(Util.list_entries(d)) do
                if e.mode == "file" and not Scan.is_temp(e.name) then
                    local ext = e.name:match("%.([%w]+)$")
                    ext = ext and ext:lower() or ""
                    if Scan.is_book_ext(ext) and (e.size or 0) > 0 then
                        n = n + 1
                    end
                end
            end
            if n > 0 then return d, n end
        end
    end
    return nil
end

--- Bỏ cờ "đã gửi sách" cho MỌI sách (dùng cho "Đẩy lại sách").
function Syncbox:_clear_book_flags()
    local pushed = self.cfg.pushed_index or {}
    for _k, v in pairs(pushed) do
        if type(v) == "table" then v.book = false end
    end
    self.cfg.pushed_index = pushed
    self:save_cfg()
end

function Syncbox:_owner_register(api)
    if self.cfg.owner_registered then return true end
    local dev, tok = self:device_id(), self:device_token()
    local ok, res = api:owner_join(self.cfg.owner_id, self.cfg.owner_secret, dev, tok, self.cfg.device_label)
    co_yield()
    if ok then
        self.cfg.owner_registered = true
        self:save_cfg()
        Util.log_event("owner register OK")
        return true
    end
    Util.log_event("owner register FAIL " .. tostring(res and (res.reason or res.kind or res.message)))
    return nil, res
end

--- PULL: tải gói owner → sách thiếu lưu vào ebooks, áp ghi chú/AI/vị trí.
--- opts.books = false → KHÔNG tải sách (đang đọc sách: tránh ANR); gói có sách
--- chưa có thì BỎ QUA (không ack) để lượt sau (FileManager) tải.
--- Lỗi khi áp gói: TRANSIENT (thử lại được) vs PERMANENT (bỏ, không thử lại).
local function classify_pkg_errors(errs)
    local transient, permanent = false, false
    for _e = 1, #(errs or {}) do
        local e = tostring(errs[_e])
        if e:find("^book: bad_item") or e:find("^book: md5 mismatch") then
            permanent = true
        else
            transient = true
        end
    end
    return transient, permanent
end

--- Cập nhật "dấu đã đẩy" theo nội dung LOCAL sau khi vừa áp dữ liệu nhận →
--- lượt sau KHÔNG đẩy ngược lại chính dữ liệu đó (chống echo).
function Syncbox:_refresh_sigs_after_apply(man, have, ar, tmp, before)
    local pushed = self.cfg.pushed_index or {}
    local touched = false
    for _j = 1, #((man and man.files) or {}) do
        local f = man.files[_j]
        local kind = f.kind
        local applied = (kind == "ai_notes" and (ar.ai_notes or 0) > 0)
            or (kind == "position" and (ar.position or 0) > 0)
            or ((kind == "notes" or kind == "pagestrokes" or kind == "annotations")
                and ((ar.notes or 0) + (ar.annotations or 0) + (ar.pagestrokes or 0)) > 0)
        if applied then
            local md5 = Util.str(f.book_md5)
            if kind == "ai_notes" then
                -- chỉ đánh dấu khi trước khi áp KHÔNG có ghi chú AI nào chưa gửi
                if before and before.ai ~= nil
                    and before.ai == tostring(self.cfg.pushed_ai or "") then
                    local sig_after = self:_sig_ai(tmp)
                    if sig_after ~= "" then
                        self.cfg.pushed_ai = sig_after
                        touched = true
                    end
                end
            elseif md5 ~= "" and type(have[md5]) == "string" then
                local path = have[md5]
                local entry = pushed[md5] or {}
                entry.book = entry.book == true
                if kind == "position" then
                    local prev = tostring(entry.pos or "")
                    if before and before.pos[md5] ~= nil and before.pos[md5] == prev then
                        local sig_after = self:_sig_pos(path, tmp)
                        if sig_after ~= "" then
                            entry.pos = sig_after
                            touched = true
                        end
                    end
                else
                    local prev = tostring(entry.notes or "")
                    if before and before.notes[md5] ~= nil and before.notes[md5] == prev then
                        local sig_after = self:_sig_notes(path, tmp)
                        if sig_after ~= "" then
                            entry.notes = sig_after
                            touched = true
                        end
                    end
                end
                pushed[md5] = entry
            end
        end
    end
    if touched then
        self.cfg.pushed_index = pushed
        self:save_cfg()
    end
end

--- Flush trạng thái sách đang mở ra .sdr (highlight mới chỉ nằm trong RAM đến khi flush).
--- Upload 1 file: nhỏ → PUT 1 lần; lớn → chia khối 1MB + finish (mỗi request ngắn).
function Syncbox:_upload_item(api, pkg_id, it, tmpdir)
    local size = tonumber(it.size) or 0
    if size <= PART_SIZE then
        return api:put_file(pkg_id, it.index, it.path, it.sha256, it.size)
    end
    -- E6f: sách >1MB trong tree: io.open trực tiếp = denied → qua cache bridge.
    local f, err = io.open(Util.native_path(it.path), "rb")
    if not f then return nil, { kind = "local", message = tostring(err or "open_failed") } end
    local n = 0
    while true do
        local chunk = f:read(PART_SIZE)
        if not chunk or #chunk == 0 then break end
        n = n + 1
        local tmp = tmpdir .. "/p" .. tostring(it.index) .. "_" .. tostring(n)
        if not Util.write_atomic(tmp, chunk) then
            f:close()
            return nil, { kind = "local", message = "tmp_failed" }
        end
        local ok, perr = api:put_part(pkg_id, it.index, n, tmp, #chunk)
        os.remove(tmp)
        co_yield()
        if not ok then
            f:close()
            -- Server CŨ chưa có /part (404) → gửi 1 lần như trước (tương thích ngược)
            if n == 1 and perr and (perr.kind == "gone" or perr.status == 404) then
                return api:put_file(pkg_id, it.index, it.path, it.sha256, it.size)
            end
            return nil, perr
        end
    end
    f:close()
    if n == 0 then return nil, { kind = "local", message = "empty_file" } end
    local ok, ferr = api:finish_parts(pkg_id, it.index)
    co_yield()
    return ok, ferr
end

function Syncbox:_flush_open_doc()
    if self.ui and self.ui.document then
        pcall(function() self.ui:saveSettings() end)
    end
end

--- Chữ ký nội dung AI-notes (giống hệt lúc push).
function Syncbox:_sig_ai(tmp)
    local aitems = Scan.ai_items(tmp)
    local shas = {}
    for _i = 1, #(aitems or {}) do shas[#shas + 1] = tostring(aitems[_i].sha256) end
    return table.concat(shas, "|")
end

--- Chữ ký ghi chú/highlight/nét vẽ của 1 sách (đọc LIVE nếu sách đang mở).
function Syncbox:_sig_notes(path, tmp)
    local nitems = Scan.for_book(path,
        { notes = true, pagestrokes = true, annotations = true }, tmp, { ui = self.ui })
    local shas = {}
    for _i = 1, #(nitems or {}) do
        shas[#shas + 1] = nitems[_i].kind .. ":" .. tostring(nitems[_i].sha256)
    end
    return table.concat(shas, "|")
end

--- Chữ ký vị trí đọc của 1 sách.
function Syncbox:_sig_pos(path, tmp)
    local pitem = Scan.position_for_book(path, tmp)
    if not pitem then return "" end
    local raw = Util.read_file(pitem.path)
    local pj = raw and Util.json_decode(raw) or nil
    return pj and (tostring(pj.xpointer or "") .. "@" .. tostring(pj.page or "")) or ""
end

function Syncbox:_owner_pull(api, opts)
    opts = opts or {}
    local allow_books = opts.books ~= false
    local auto = opts.auto and true or false
    local max_pkg = tonumber(opts.max_packages) or 0
    local max_books = tonumber(opts.max_books) or 0
    local max_book_bytes = tonumber(opts.max_book_bytes) or 0
    local progress = opts.progress
    local got_pkg = 0
    local dev, tok = self:device_id(), self:device_token()

    -- "Thành phần đồng bộ" áp cho CẢ NHẬN (trước đây chỉ áp khi gửi).
    local enabled = {
        book = self.cfg.sync_books ~= false,
        ai_notes = self.cfg.sync_ai ~= false,
        annotations = self.cfg.sync_notes ~= false,
        notes = self.cfg.sync_notes ~= false,
        pagestrokes = self.cfg.sync_notes ~= false,
        position = self.cfg.sync_position ~= false,
    }

    local ok, res = api:owner_mailbox(self.cfg.owner_id, dev, tok)
    co_yield() -- nhường UI sau request (chống ANR khi nhiều gói)
    if not ok then return nil, res end

    local have = {}
    for _i, b in ipairs(self:_ebooks_scan()) do have[b.md5] = b.path end

    local stats = { books = 0, notes = 0, ai = 0, position = 0, packages = 0,
        own = 0, dropped = 0, retry = 0, errors = {} }
    local function add_defer(why)
        stats.deferred = (stats.deferred or 0) + 1
        stats["defer_" .. why] = (stats["defer_" .. why] or 0) + 1
    end
    local tries = self.cfg.pkg_tries or {}

    -- Gói do CHÍNH máy này đẩy lên → chỉ ack (dọn hộp thư), KHÔNG tải/áp lại.
    local own8 = self:device_id():gsub("-", ""):sub(1, 8)
    local legacy8 = ""
    pcall(function()
        local raw = G_reader_settings:readSetting("device_id")
        if type(raw) == "string" then legacy8 = raw:gsub("-", ""):lower():sub(1, 8) end
    end)
    local items = res.items or {}
    for _i = 1, #items do
        if max_pkg > 0 and got_pkg >= max_pkg then
            -- còn gói → để lượt kế (không ack) — tránh 1 lượt auto quá nặng
            for _j = _i, #items do add_defer("quota") end
            break
        end
        local item = items[_i]
        local id8 = tostring(item.id):sub(1, 8)
        local from8 = item.from and tostring(item.from.device_id8 or "") or ""
        local is_own = from8 ~= "" and (from8 == own8 or (legacy8 ~= "" and from8 == legacy8))
        if progress then pcall(progress, string.format(_("Đang tải gói %d/%d…"), _i, #items)) end
        local mok, man
        if not is_own then
            mok, man = api:get(item.id)
            co_yield()
        end
        if is_own then
            local aok, aerr = api:owner_ack(item.id, self.cfg.owner_id, dev, tok)
            co_yield()
            if not aok then
                stats.errors[#stats.errors + 1] = "ack:" .. id8
                    .. ":" .. tostring(aerr and (aerr.kind or aerr.reason))
                if aerr and aerr.kind == "rate_limited" then stats.rate_limited = true end
            end
            stats.own = stats.own + 1
        elseif not mok or not man then
            stats.errors[#stats.errors + 1] = "manifest:" .. id8
                .. ":" .. tostring(man and (man.kind or man.reason))
            if man and man.kind == "rate_limited" then stats.rate_limited = true end
        else
            local need_book, big_book = false, false
            for _j = 1, #(man.files or {}) do
                local f = man.files[_j]
                if f.kind == "book" and enabled.book and not have[Util.str(f.book_md5)] then
                    need_book = true
                    if max_book_bytes > 0 and (tonumber(f.size) or 0) > max_book_bytes then
                        big_book = true
                    end
                end
            end
            -- Chỉ HOÃN phần file sách; ghi chú/vị trí vẫn áp ngay (đang đọc vẫn thấy highlight mới).
            local skip_book, why_book = false, nil
            if need_book then
                if not allow_books then
                    skip_book, why_book = true, "reading"
                elseif big_book then
                    skip_book, why_book = true, "big"
                elseif max_books > 0 and (stats.books or 0) >= max_books then
                    skip_book, why_book = true, "quota"
                end
            end

            local tmp = Util.tmp_dir() .. "/au" .. tostring(os.time()) .. "_" .. _i
            Util.ensure_dir(tmp)
            local files, dropped, defer_ai = {}, 0, false
            local dl_ok = true
            for _j = 1, #(man.files or {}) do
                local f = man.files[_j]
                if not enabled[f.kind] then
                    dropped = dropped + 1 -- người dùng tắt loại này → không tải/áp
                elseif f.kind == "book" and (not need_book or skip_book) then
                    if need_book and skip_book then why_book = why_book or "reading" end
                elseif auto and f.kind == "ai_notes" and (tonumber(f.size) or 0) > 1024 * 1024 then
                    defer_ai = true -- để dành cho sync tay (không tải, không ack)
                else
                    local dest = tmp .. "/" .. tostring(f.index)
                    local gok, gerr = api:get_file(item.id, f.index, dest, f.size, f.sha256)
                    co_yield()
                    if not gok then
                        dl_ok = false
                        stats.errors[#stats.errors + 1] = "dl:" .. tostring(f.index)
                            .. ":" .. tostring(gerr and (gerr.kind or gerr.reason))
                        if gerr and gerr.kind == "rate_limited" then stats.rate_limited = true end
                        break
                    end
                    files[#files + 1] = { f = f, path = dest }
                end
            end

            if dl_ok then
                -- Chữ ký local TRƯỚC khi áp: chỉ được "đánh dấu đã đẩy" nếu trước đó
                -- KHÔNG có thay đổi nào chưa gửi (tránh nuốt ghi chú/highlight mới).
                local before = { ai = nil, notes = {}, pos = {} }
                local tmpb = tmp .. "-b"
                for _j = 1, #(man.files or {}) do
                    local f = man.files[_j]
                    local bmd5 = Util.str(f.book_md5)
                    if f.kind == "ai_notes" and before.ai == nil then
                        before.ai = self:_sig_ai(tmpb)
                    elseif bmd5 ~= "" and type(have[bmd5]) == "string" then
                        if f.kind == "position" and before.pos[bmd5] == nil then
                            before.pos[bmd5] = self:_sig_pos(have[bmd5], tmpb)
                        elseif (f.kind == "notes" or f.kind == "pagestrokes" or f.kind == "annotations")
                            and before.notes[bmd5] == nil then
                            before.notes[bmd5] = self:_sig_notes(have[bmd5], tmpb)
                        end
                    end
                end
                remove_tree(tmpb)
                local ar = self:apply_received(man, files, { book_dir = self:ebooks_dir() })
                if (ar.book or 0) > 0 then self:_refresh_library() end
                stats.books = stats.books + (ar.book or 0)
                stats.notes = stats.notes + (ar.notes or 0) + (ar.annotations or 0) + (ar.pagestrokes or 0)
                stats.ai = stats.ai + (ar.ai_notes or 0)
                stats.position = stats.position + (ar.position or 0)
                stats.stale = (stats.stale or 0) + (ar.stale or 0)
                for _k, e in ipairs(ar.errors or {}) do
                    stats.errors[#stats.errors + 1] = tostring(e)
                end
                for _j = 1, #(man.files or {}) do
                    local f = man.files[_j]
                    local bmd5 = Util.str(f.book_md5)
                    if f.kind == "book" and bmd5 ~= "" and not have[bmd5] then
                        have[bmd5] = true -- đã có trong ebooks (dù chưa biết path)
                    end
                end
                for bmd5, p in pairs(ar.book_map or {}) do
                    have[bmd5] = p -- path thực (có thể "Tên (1).epub")
                    -- Sách vừa NHẬN từ nhóm = đã có trong nhóm → KHÔNG đẩy lại (R1)
                    local e = (self.cfg.pushed_index or {})[bmd5] or {}
                    e.book = true
                    self.cfg.pushed_index = self.cfg.pushed_index or {}
                    self.cfg.pushed_index[bmd5] = e
                end

                local transient, permanent = classify_pkg_errors(ar.errors)
                local n_try = (tonumber(tries[item.id]) or 0) + 1
                if transient and n_try <= 5 then
                    -- áp lỗi → GIỮ gói để thử lại (KHÔNG ack → không mất dữ liệu)
                    tries[item.id] = n_try
                    add_defer("retry")
                    stats.retry = stats.retry + 1
                elseif (skip_book or defer_ai) and not transient then
                    -- đã áp phần không-phải-sách; chờ lượt sau tải sách/AI lớn
                    add_defer(why_book or (defer_ai and "ai" or "quota"))
                else
                    if transient then
                        stats.errors[#stats.errors + 1] = "giveup:" .. id8
                    end
                    if permanent then
                        -- dữ liệu hỏng phía gửi: bỏ (thử lại cũng vậy)
                        stats.errors[#stats.errors + 1] = "drop_bad:" .. id8
                    end
                    local aok, aerr = api:owner_ack(item.id, self.cfg.owner_id, dev, tok)
                    co_yield()
                    if not aok then
                        stats.errors[#stats.errors + 1] = "ack:" .. id8
                            .. ":" .. tostring(aerr and (aerr.kind or aerr.reason))
                        if aerr and aerr.kind == "rate_limited" then stats.rate_limited = true end
                    end
                    stats.packages = stats.packages + 1
                    got_pkg = got_pkg + 1
                    tries[item.id] = nil
                    self:_refresh_sigs_after_apply(man, have, ar, tmp, before)
                end
                stats.dropped = stats.dropped + dropped
            end
            remove_tree(tmp)
        end -- is_own
    end
    self.cfg.pkg_tries = tries
    return stats
end

--- PUSH: đẩy sách MỚI trong ebooks + ghi chú/AI/vị trí đã thay đổi.
--- opts.books = false → KHÔNG đẩy file sách (đang đọc: tránh ANR).
function Syncbox:_owner_push(api, opts)
    opts = opts or {}
    local allow_books = opts.books ~= false
    local dev, tok = self:device_id(), self:device_token()
    local pushed = self.cfg.pushed_index or {}
    local tmp = Util.tmp_dir() .. "/pu" .. tostring(os.time())
    Util.ensure_dir(tmp)
    local stats = { packages = 0, books = 0, skipped = 0, errors = {},
        books_ready = 0, books_already = 0, books_skipped = 0,
        check = { ai_changed = false, notes_changed = 0, pos_changed = 0, book_changed = 0 } }
    local max_sends = tonumber(opts.max_sends) or 0
    local sends = 0
    -- Flush sách đang mở ra .sdr TRƯỚC khi quét (highlight mới chỉ nằm trong RAM)
    self:_flush_open_doc()

    local function send(items, scope, title, note)
        if #items == 0 then return false end
        if max_sends > 0 and sends >= max_sends then
            stats.deferred = (stats.deferred or 0) + 1
            return false
        end
        sends = sends + 1
        if opts.progress then
            pcall(opts.progress, string.format(_("Đang gửi gói %d…"), sends))
        end
        local man = Scan.manifest_for(items, scope, self.cfg.device_label,
            "KhoSach syncbox auto", self:device_id())
        local ok, created = api:owner_push(self.cfg.owner_id, dev, tok, title, note or "", man)
        co_yield()
        if not ok then
            stats.errors[#stats.errors + 1] = "push:"
                .. tostring(created and (created.kind or created.reason or created.message))
            if created and created.kind == "rate_limited" then stats.rate_limited = true end
            return false
        end
        for _i = 1, #items do
            local it = items[_i]
            local pok, perr = self:_upload_item(api, created.id, it, tmp)
            co_yield()
            if not pok then
                stats.errors[#stats.errors + 1] = "put:" .. tostring(it.index)
                    .. ":" .. tostring(perr and (perr.kind or perr.reason))
                if perr and perr.kind == "rate_limited" then stats.rate_limited = true end
                return false
            end
        end
        local cok, cerr = api:commit(created.id)
        co_yield()
        if not cok then
            stats.errors[#stats.errors + 1] = "commit:" .. tostring(cerr and (cerr.kind or cerr.reason))
            if cerr and cerr.kind == "rate_limited" then stats.rate_limited = true end
            return false
        end
        stats.packages = stats.packages + 1
        return true
    end

    local books, bsk = self:_ebooks_scan()
    bsk = bsk or {}
    stats.books_ready = #books
    stats.books_skipped = (tonumber(bsk.too_big) or 0) + (tonumber(bsk.ext) or 0)
    for _i = 1, #books do
        local b = books[_i]
        local prev = pushed[b.md5] or {}
        if allow_books and prev.book == true then
            stats.books_already = stats.books_already + 1
        end
        local items, scope = {}, {}
        local has_book = false

        if self.cfg.sync_books and (not allow_books) and prev.book ~= true then
            stats.deferred = (stats.deferred or 0) + 1
        end
        if self.cfg.sync_books and allow_books and prev.book ~= true then
            stats.check.book_changed = stats.check.book_changed + 1
            items[#items + 1] = {
                name = b.name, kind = "book", path = b.path, size = b.size,
                sha256 = nil, book_md5 = b.md5, book_key_kind = "content",
                book_title = b.title,
            }
            scope.book = true
            has_book = true
        end

        local sig_notes = ""
        if self.cfg.sync_notes then
            local nitems = Scan.for_book(b.path,
                { notes = true, pagestrokes = true, annotations = true }, tmp, { ui = self.ui })
            if nitems and #nitems > 0 then
                local shas = {}
                for _j = 1, #nitems do
                    shas[#shas + 1] = nitems[_j].kind .. ":" .. tostring(nitems[_j].sha256)
                end
                sig_notes = table.concat(shas, "|")
                if sig_notes ~= tostring(prev.notes or "") then
                    stats.check.notes_changed = stats.check.notes_changed + 1
                    for _j = 1, #nitems do
                        items[#items + 1] = nitems[_j]
                        scope[nitems[_j].kind] = true
                    end
                end
            end
        end

        local sig_pos = ""
        if self.cfg.sync_position then
            local pitem = Scan.position_for_book(b.path, tmp)
            if pitem then
                local raw = Util.read_file(pitem.path)
                local pj = raw and Util.json_decode(raw) or nil
                if pj then
                    sig_pos = tostring(pj.xpointer or "") .. "@" .. tostring(pj.page or "")
                    if sig_pos ~= tostring(prev.pos or "") then
                        stats.check.pos_changed = stats.check.pos_changed + 1
                        items[#items + 1] = pitem
                        scope.position = true
                    end
                end
            end
        end

        if #items > 0 then
            if send(items, scope, b.title, "") then
                pushed[b.md5] = {
                    book = (prev.book == true) or has_book,
                    notes = sig_notes ~= "" and sig_notes or tostring(prev.notes or ""),
                    pos = sig_pos ~= "" and sig_pos or tostring(prev.pos or ""),
                }
                if has_book then stats.books = stats.books + 1 end
            end
        else
            stats.skipped = stats.skipped + 1
        end
    end

    if self.cfg.sync_ai then
        -- auto: chỉ đẩy AI-notes khi tổng ≤1MB (hash + upload nhanh, tránh ANR); lớn → sync tay
        local ai_bytes = Scan.ai_total_bytes()
        local ai_ok = (not opts.auto) or ai_bytes <= 1024 * 1024
        if ai_ok and ai_bytes > 0 then
            local aitems = Scan.ai_items(tmp)
            if aitems and #aitems > 0 then
                local shas = {}
                for _j = 1, #aitems do shas[#shas + 1] = tostring(aitems[_j].sha256) end
                local sig_ai = table.concat(shas, "|")
                if sig_ai ~= tostring(self.cfg.pushed_ai or "") then
                    stats.check.ai_changed = true
                    if send(aitems, { ai_notes = true }, _("Ghi chú AI"), "") then
                        self.cfg.pushed_ai = sig_ai
                    end
                end
            end
        elseif opts.auto and ai_bytes > 1024 * 1024 then
            stats.deferred = (stats.deferred or 0) + 1
        end
    end

    remove_tree(tmp)
    self.cfg.pushed_index = pushed
    return stats
end

--- Một lượt đồng bộ (manual=true → có InfoMessage + tóm tắt).
--- dir = "both" (mặc định) | "up" (CHỈ gửi lên) | "down" (CHỈ tải về).
function Syncbox:do_auto_sync(manual, dir)
    dir = dir or "both"
    local do_pull = (dir ~= "up")
    local do_push = (dir ~= "down")
    if self.busy then
        if manual then UI.notify(_("Đang bận, thử lại sau")) end
        return
    end
    -- Máy chủ báo giới hạn lượt/ngày → nghỉ GỬI 30 phút; TẢI VỀ vẫn chạy bình thường.
    local push_blocked = (not manual) and (tonumber(self.cfg.rate_until) or 0) > os.time()
    local reading = (self.ui and self.ui.document) and true or false
    -- AUTO: KHÔNG tự chuyển file sách (3-80MB, dễ chặn UI >5s = ANR). Sách chuyển khi
    -- người dùng bấm "Sync LÊN/XUỐNG" hoặc "Bắt đầu sync ngay" (manual → cho phép sách).
    -- AUTO:
    --   • TẢI sách khi KHÔNG đang đọc (ở FileManager): tối đa 1 sách ≤8MB + 8 gói/lượt.
    --     Đang đọc → hoãn IM LẶNG (không hỏi, không chặn UI).
    --   • ĐẨY sách là việc của "Sync LÊN" (tay) — auto KHÔNG upload file sách (dễ timeout/ANR).
    local pull_opts = { books = manual or (not reading), auto = not manual }
    local push_opts = { books = manual, auto = not manual }
    if not manual then
        pull_opts.max_books = 1
        pull_opts.max_packages = 8
        pull_opts.max_book_bytes = 8 * 1024 * 1024
        push_opts.max_sends = 4
    end
    -- Timeout NGẮN cho MỌI lượt sync (mạng chập chờn vẫn không chặn UI >4s = ANR).
    local api = self:poll_api()
    local out = {}
    local function run(progress)
        pull_opts.progress = progress
        push_opts.progress = progress
        local rok, rerr = self:_owner_register(api)
        if rok == nil then out.err = rerr; return end
        if not rok then out.err = rerr; return end
        if do_pull then
            local ps, perr = self:_owner_pull(api, pull_opts)
            if perr then out.err = perr else out.pull = ps end
        end
        if do_push and not push_blocked then
            local us, uerr = self:_owner_push(api, push_opts)
            if uerr then out.err = uerr else out.push = us end
        elseif do_push then
            out.push = { skipped = "rate" } -- tải về vẫn chạy; gửi chờ hết cooldown
        end
    end

    self.busy = true
    run_co(manual and _("Đang đồng bộ nhiều máy…") or nil, run, function(ok, err)
        self.busy = false
        if not ok then
            Util.log_event("autosync FAIL " .. tostring(err))
            if manual then UI.error(_("Lỗi khi đồng bộ (xem nhật ký).")) end
            return
        end
        self:_after_sync(manual, dir, out, reading)
    end)
end

--- Dịch mã lỗi kỹ thuật → câu người dùng hiểu được.
local function friendly_error(e)
    local t = tostring(e or "")
    if t:find("rate_limited", 1, true) then
        return _("máy chủ giới hạn lượt gửi hôm nay — thử lại sau")
    end
    if t:find(":network", 1, true) or t == "push:network" then
        return _("mạng không ổn định — thử lại khi có Wi‑Fi tốt")
    end
    if t:find("md5 mismatch", 1, true) then return _("file sách nhận bị lỗi (md5) — đã bỏ qua") end
    if t:find("^dl:") then return _("tải file bị lỗi mạng") end
    if t:find("^book:") then return _("không lưu được sách vào thư mục ebooks") end
    if t:find("^ai_notes:") then return _("không ghi được ghi chú AI") end
    if t:find("^ack:") then return _("chưa báo được máy chủ — sẽ tự thử lại") end
    if t:find("^put:") or t:find("^push:") then return _("gửi dữ liệu bị lỗi") end
    return t:sub(1, 70)
end

--- Tổng kết 1 lượt sync (chạy sau khi flow coroutine xong).
function Syncbox:_after_sync(manual, dir, out, reading)
    if out.err then
        Util.log_event("autosync FAIL " .. tostring(out.err.kind or out.err.reason or out.err.message))
        if out.err.kind == "rate_limited" then
            self.cfg.rate_until = os.time() + 1800
            self:save_cfg()
        end
        -- Mạng chập chờn lúc mới mở app (Wi-Fi chưa sẵn sàng) → thử lại sau 90s (tối đa 3 lần)
        if not manual and out.err.kind == "network" then
            local n = (tonumber(self.cfg.net_retry) or 0) + 1
            self.cfg.net_retry = n
            self:save_cfg()
            if n <= 3 then
                UIManager:scheduleIn(90, function()
                    pcall(function()
                        if CURRENT and CURRENT ~= self then return end
                        if self.busy then return end
                        if (tonumber(self.cfg.rate_until) or 0) > os.time() then return end
                        if not NetworkMgr:isOnline() then return end
                        self:do_auto_sync(false, dir)
                    end)
                end)
            end
        end
        if manual then UI.error(Api.error_text(out.err)) end
        return
    end

    local pl = out.pull or {}
    local pu = out.push or {}
    -- Gặp rate_limited ở gói con (push/put) → nghỉ 30 phút cho auto.
    if pl.rate_limited or pu.rate_limited then
        self.cfg.rate_until = os.time() + 1800
        Util.log_event("rate_limited → tạm nghỉ GỬI 30 phút (tải về vẫn chạy)")
    elseif pu.skipped ~= "rate" and not manual then
        self.cfg.rate_until = nil
    end
    self.cfg.last_sync_at = os.time()
    self.cfg.net_retry = 0
    self:save_cfg()

    local errs = {}
    for _i = 1, #(pl.errors or {}) do errs[#errs + 1] = tostring(pl.errors[_i]) end
    for _i = 1, #(pu.errors or {}) do errs[#errs + 1] = tostring(pu.errors[_i]) end
    local detail = ""
    if #errs > 0 then
        detail = " [" .. table.concat(errs, ","):sub(1, 200) .. "]"
    end
    Util.log_event(string.format(
        "autosync OK%s %s pull(pkg=%d books=%d notes=%d ai=%d pos=%d defer=%d(reading:%d big:%d quota:%d retry:%d)"
            .. " own=%d drop=%d stale=%d) push(pkg=%d books=%d defer=%d%s)"
            .. " check(ai:%s notes:%d pos:%d book:%d bready:%d balready:%d bskip:%d) err=%d%s",
        reading and " [reading]" or "", dir,
        pl.packages or 0, pl.books or 0, pl.notes or 0, pl.ai or 0, pl.position or 0,
        pl.deferred or 0, pl.defer_reading or 0, pl.defer_big or 0, pl.defer_quota or 0,
        pl.defer_retry or 0, pl.own or 0, pl.dropped or 0, pl.stale or 0,
        pu.packages or 0, pu.books or 0, pu.deferred or 0,
        pu.skipped == "rate" and "=skip-rate" or "",
        (pu.check and pu.check.ai_changed) and "diff" or "same",
        (pu.check and pu.check.notes_changed) or 0,
        (pu.check and pu.check.pos_changed) or 0,
        (pu.check and pu.check.book_changed) or 0,
        pu.books_ready or 0, pu.books_already or 0, pu.books_skipped or 0,
        #errs, detail))

    if not manual then
        -- KHÔNG hộp thoại "Đồng bộ ngay?" (gây khó chịu khi 2 máy cùng đọc):
        -- sách tự tải khi ở FileManager (không đang đọc); đang đọc thì hoãn im lặng
        -- và tải ở lượt sau (đóng sách / mở app / mỗi 60 phút).
        if (pl.books or 0) > 0 then
            UI.notify(string.format(_("Đã nhận %d sách từ nhóm"), pl.books), 5)
        end
        return
    end

    -- Tóm tắt NGẮN dạng toast (không chặn) — chi tiết xem Nhật ký đồng bộ.
    local parts = {}
    if do_pull then
        parts[#parts + 1] = string.format(_("nhận %d gói"), pl.packages or 0)
    end
    if do_push then
        parts[#parts + 1] = string.format(_("gửi %d gói"), pu.packages or 0)
    end
    local text = _("Đồng bộ xong: ") .. table.concat(parts, " · ")
    if (pl.packages or 0) == 0 and (pu.packages or 0) == 0 then
        local changed = (pu.check and ((pu.check.notes_changed or 0) + (pu.check.pos_changed or 0) > 0
            or pu.check.ai_changed)) or false
        if changed then
            text = text .. " · " .. _("có thay đổi nhưng chưa gửi được — xem Nhật ký")
        elseif do_push and (pu.books_ready or 0) == 0 then
            -- E6a: ebooks_dir() có thể nil (elite chưa cấp tree) → tostring chống
            -- string.format("%s", nil) raise.
            text = text .. " · " .. string.format(_("không có sách trong %s"),
                tostring(self:ebooks_dir() or _("(chưa cấp thư mục sách)")))
        elseif do_push and (pu.books_already or 0) > 0
            and (((pu.check and pu.check.book_changed) or 0) == 0) then
            text = text .. " · " .. _("sách đã gửi trước đó (dùng 'Đẩy lại sách' nếu máy kia thiếu)")
        elseif do_push and (pu.books_skipped or 0) > 0 then
            text = text .. " · " .. string.format(_("bỏ qua %d sách (>80MB/đuôi lạ)"), pu.books_skipped)
        else
            text = text .. " · " .. _("không có gì mới")
        end
    end
    if #errs > 0 then
        text = text .. " · " .. string.format(_("Lỗi: %s"), friendly_error(errs[1]))
    end
    if pl.dropped and pl.dropped > 0 then
        text = text .. " · " .. string.format(_("bỏ %d mục đã tắt"), pl.dropped)
    end
    if pu.skipped == "rate" then
        text = text .. " · " .. _("gửi tạm nghỉ (giới hạn lượt)")
    end
    UI.notify(text, 8)
end

--- Đặt lịch tự sync (mặc định 10 phút) — chỉ khi có nhóm.
function Syncbox:_arm_auto(first_seconds)
    if not (self.cfg.auto_sync and self:owner_ready()) then return end
    local mins = tonumber(self.cfg.sync_minutes) or SYNC_DEFAULT
    if mins < 1 then mins = SYNC_DEFAULT end
    self.auto_armed = true
    UIManager:scheduleIn(tonumber(first_seconds) or (mins * 60), function()
        pcall(function() self:_auto_tick() end)
    end)
end

function Syncbox:_auto_tick()
    if CURRENT and CURRENT ~= self then return end -- timer của instance cũ → bỏ
    if not (self.cfg.auto_sync and self:owner_ready()) then
        self.auto_armed = false
        return
    end
    local mins = tonumber(self.cfg.sync_minutes) or SYNC_DEFAULT
    if mins < 1 then mins = SYNC_DEFAULT end
    self:_arm_auto(mins * 60)
    if self.busy then return end
    if not NetworkMgr:isOnline() then return end
    self:do_auto_sync(false)
end

--------------------------------------------------------------------------------
-- Owner Sync — UI
--------------------------------------------------------------------------------

function Syncbox:_toggle_setting(key)
    local cur = self.cfg[key] ~= false
    self.cfg[key] = not cur
    self:save_cfg()
    if key == "auto_sync" then
        if self.cfg.auto_sync and not self.auto_armed then
            self:_arm_auto(20)
        end
    end
    UI.notify(self.cfg[key] and _("Đã bật") or _("Đã tắt"))
end

function Syncbox:onOwnerSetup()
    if self:owner_ready() then
        UI.owner_code_dialog(self.cfg.owner_id, self.cfg.owner_secret, self.cfg.device_label)
        return
    end
    UI.owner_setup_dialog(
        function() self:_owner_create() end,
        function() self:_owner_join() end
    )
end

function Syncbox:_owner_create()
    NetworkMgr:runWhenOnline(function()
        local api = self:api()
        local out = {}
        local ran = run_blocking(_("Đang tạo nhóm…"), function()
            local ok, res = api:owner_create(self:device_id(), self:device_token(), self.cfg.device_label)
            out.ok, out.res = ok, res
        end)
        if not ran or not out.ok then
            UI.error(Api.error_text(out.res))
            return
        end
        self.cfg.owner_id = tostring(out.res.owner_id)
        self.cfg.owner_secret = tostring(out.res.owner_secret)
        self.cfg.owner_registered = true
        self.cfg.auto_sync = true
        self:save_cfg()
        Util.log_event("owner created")
        self:_arm_auto(20)
        UI.owner_code_dialog(self.cfg.owner_id, self.cfg.owner_secret, self.cfg.device_label)
    end)
end

function Syncbox:_owner_join()
    UI.owner_join_dialog(function(code)
        local oid, sec = code:match("^(%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x)[: ]*(%x+)$")
        if not oid or not Util.token_valid(sec) then
            UI.error(_("Mã nhóm phải dạng <uuid>:<64 hex> (sao chép từ máy đã tạo nhóm)."))
            return
        end
        NetworkMgr:runWhenOnline(function()
            local api = self:api()
            local out = {}
            local ran = run_blocking(_("Đang vào nhóm…"), function()
                local ok, res = api:owner_join(oid:lower(), sec:lower(),
                    self:device_id(), self:device_token(), self.cfg.device_label)
                out.ok, out.res = ok, res
            end)
            if not ran or not out.ok then
                UI.error(Api.error_text(out.res))
                return
            end
            self.cfg.owner_id = oid:lower()
            self.cfg.owner_secret = sec:lower()
            self.cfg.owner_registered = true
            self.cfg.auto_sync = true
            self:save_cfg()
            Util.log_event("owner join OK")
            self:_arm_auto(20)
            UI.notify(_("Đã vào nhóm — sync lần đầu…"))
            self:do_auto_sync(true)
        end)
    end)
end

--- Bắt đầu 1 lượt sync TAY: dir = "up" (gửi) | "down" (tải) | "both".
function Syncbox:_start_sync(dir)
    if not self:owner_ready() then
        UI.info(_("Chưa thiết lập nhóm.\nVào SYNC → Đồng bộ nhiều máy (nhóm)… → Thiết lập nhóm…"))
        return
    end
    dir = dir or "both"
    -- Nếu thư mục ebooks đang rỗng mà máy có sách ở chỗ khác → gợi ý đổi thư mục
    if dir ~= "down" then
        local books = self:_ebooks_scan()
        if #books == 0 then
            local alt, n = self:_find_books_dir()
            if alt then
                local box
                box = ConfirmBox:new{
                    text = string.format(
                        _("Chưa có sách trong:\n%s\n\nTìm thấy %d sách ở:\n%s\n\nDùng thư mục này để đồng bộ?"),
                        tostring(self:ebooks_dir() or _("(chưa cấp thư mục sách)")), n, alt),
                    ok_text = _("Dùng thư mục này"),
                    cancel_text = _("Để sau"),
                    ok_callback = function()
                        UIManager:close(box)
                        self.cfg.ebooks_dir = alt
                        self:save_cfg()
                        Util.log_event("ebooks_dir → " .. tostring(alt))
                        NetworkMgr:runWhenOnline(function()
                            self:do_auto_sync(true, dir)
                        end)
                    end,
                    cancel_callback = function() UIManager:close(box) end,
                }
                UIManager:show(box)
                return
            end
        end
    end
    NetworkMgr:runWhenOnline(function()
        self:do_auto_sync(true, dir)
    end)
end

--- Gửi lại TẤT CẢ sách trong ebooks (khi máy khác bị thiếu sách).
function Syncbox:onForcePushBooks()
    if not self:owner_ready() then
        UI.info(_("Chưa thiết lập nhóm."))
        return
    end
    local box
    box = ConfirmBox:new{
        text = _("Gửi lại TẤT CẢ sách trong thư mục ebooks lên nhóm?\n"
            .. "Dùng khi máy khác bị thiếu sách (sách đã gửi trước đó sẽ không tự gửi lại)."),
        ok_text = _("Gửi lại"),
        cancel_text = _("Huỷ"),
        ok_callback = function()
            UIManager:close(box)
            self:_clear_book_flags()
            Util.log_event("force re-push books")
            self:_start_sync("up")
        end,
        cancel_callback = function() UIManager:close(box) end,
    }
    UIManager:show(box)
end

--- ⬆ Chỉ GỬI dữ liệu lên (ghi chú/AI/vị trí/sách theo tuỳ chọn).
function Syncbox:onSyncUp()
    self:_start_sync("up")
end

--- ⬇ Chỉ TẢI dữ liệu về máy này.
function Syncbox:onSyncDown()
    self:_start_sync("down")
end

function Syncbox:onAutoSyncNow()
    self:_start_sync("both")
end

function Syncbox:onOwnerDevices()
    if not self:owner_ready() then
        UI.info(_("Chưa thiết lập nhóm."))
        return
    end
    NetworkMgr:runWhenOnline(function()
        local api = self:api()
        local out = {}
        local ran = run_blocking(_("Đang tải danh sách máy…"), function()
            local ok, res = api:owner_devices(self.cfg.owner_id, self:device_id(), self:device_token())
            if ok then out.items = res.items else out.err = res end
        end)
        if not ran then UI.error(_("Lỗi (xem nhật ký).")); return end
        if out.err then UI.error(Api.error_text(out.err)); return end
        UI.owner_devices_dialog(_("Máy trong nhóm"), out.items or {})
    end)
end

function Syncbox:onAutoSettings()
    UI.auto_settings_dialog(self.cfg, function(new)
        self.cfg.ebooks_dir = new.ebooks_dir or ""
        self.cfg.sync_minutes = tonumber(new.sync_minutes) or SYNC_DEFAULT
        self.cfg.auto_sync = new.auto_sync and true or false
        self.cfg.sync_books = new.sync_books and true or false
        self.cfg.sync_notes = new.sync_notes and true or false
        self.cfg.sync_ai = new.sync_ai and true or false
        self.cfg.sync_position = new.sync_position and true or false
        self:save_cfg()
        if self.cfg.auto_sync and not self.auto_armed then
            self:_arm_auto(20)
        end
        UI.notify(_("Đã lưu cài đặt tự sync"))
    end)
end

function Syncbox:onAutoLog()
    local text = Util.read_file(Util.data_dir() .. "/log.txt") or ""
    local lines = {}
    for line in text:gmatch("[^\n]+") do
        if line:find("autosync", 1, true) or line:find("owner", 1, true) then
            lines[#lines + 1] = line
        end
    end
    if #lines == 0 then lines[1] = _("(chưa có lượt sync nào)") end
    local tail = {}
    for _i = math.max(1, #lines - 49), #lines do
        tail[#tail + 1] = lines[_i]
    end
    UI.show_text(_("Lịch sử đồng bộ nhóm"), table.concat(tail, "\n"))
end

function Syncbox:onOwnerLeave()
    local box
    box = ConfirmBox:new{
        text = _("Rời nhóm đồng bộ?\nSách trong thư mục ebooks KHÔNG bị xoá."),
        ok_text = _("Rời nhóm"),
        cancel_text = _("Huỷ"),
        ok_callback = function()
            UIManager:close(box)
            self.cfg.owner_id = nil
            self.cfg.owner_secret = nil
            self.cfg.owner_registered = false
            self.cfg.pushed_index = {}
            self.cfg.pushed_ai = ""
            self:save_cfg()
            self.auto_armed = false
            Util.log_event("owner leave")
            UI.notify(_("Đã rời nhóm"))
        end,
    }
    UIManager:show(box)
end

--------------------------------------------------------------------------------
-- Hook mở sách
--------------------------------------------------------------------------------

function Syncbox:onBookReady()
    local md5 = self:current_md5()
    if not md5 or not Merge.has_pending(md5) then return end

    local summary, err = Merge.apply_pending(self.ui, md5, { mode = self.cfg.position_mode })
    if summary then
        UI.notify(self:summary_text({
            ai_notes = 0,
            notes = summary.notes and 1 or 0,
            pagestrokes = summary.pagestrokes and 1 or 0,
            annotations = summary.annotations and 1 or 0,
            errors = summary.errors or {},
        }), 4)
        Util.log_event("apply pending OK")
    elseif err and err ~= "none" then
        logger.warn("syncbox: apply pending failed:", tostring(err))
    end
end

--- Tự đẩy lên 1 lần khi THOÁT app (chỉ khi đã quá 2 phút từ lượt trước).
function Syncbox:onExit()
    if self.busy then return end
    if not (self.cfg and self.cfg.auto_sync and self:owner_ready()) then return end
    if (tonumber(self.cfg.rate_until) or 0) > os.time() then return end
    if os.time() - (tonumber(self.cfg.last_sync_at) or 0) < 120 then return end
    pcall(function()
        if not NetworkMgr:isOnline() then return end
        self:do_auto_sync(false, "up")
    end)
end

--- Đóng sách → sync 2 chiều (đẩy ghi chú/vị trí + tải sách đang chờ), sau 2 giây.
function Syncbox:onCloseDocument()
    if not (self.cfg and self.cfg.auto_sync and self:owner_ready()) then return end
    if os.time() - (tonumber(self.cfg.last_sync_at) or 0) < 120 then return end
    UIManager:scheduleIn(2, function()
        pcall(function()
            if CURRENT and CURRENT ~= self then return end
            if self.busy then return end
            if (tonumber(self.cfg.rate_until) or 0) > os.time() then return end
            if os.time() - (tonumber(self.cfg.last_sync_at) or 0) < 120 then return end
            if not NetworkMgr:isOnline() then return end
            self:do_auto_sync(false, "both")
        end)
    end)
end

--- Gửi nhanh sau khi vừa lưu ghi chú/highlight (tối đa 1 lần / 5 phút, chỉ GỬI LÊN).
function Syncbox:_queue_quick_push(why)
    if not (self.cfg and self.cfg.auto_sync and self:owner_ready()) then return end
    local now = os.time()
    if now - (tonumber(self.cfg.quick_push_at) or 0) < 300 then return end
    self.cfg.quick_push_at = now
    self:save_cfg()
    Util.log_event("quick-push (" .. tostring(why) .. ") sau 2s")
    UIManager:scheduleIn(2, function()
        pcall(function()
            if CURRENT and CURRENT ~= self then return end
            if self.busy then return end
            if (tonumber(self.cfg.rate_until) or 0) > os.time() then return end
            if not NetworkMgr:isOnline() then return end
            self:do_auto_sync(false, "up")
        end)
    end)
end

--- KOReader báo vừa thêm/sửa highlight/bookmark → gửi nhanh.
function Syncbox:onAnnotationsModified(items)
    self:_queue_quick_push("annotations")
end

--- my_ai báo vừa lưu Sổ tay AI → gửi nhanh.
function Syncbox:onSyncboxDirty()
    self:_queue_quick_push("ai")
end

--------------------------------------------------------------------------------
-- Pending / Cài đặt / Log
--------------------------------------------------------------------------------

function Syncbox:onPending()
    local base = Util.pending_dir()
    local count = 0
    if lfs.attributes(base, "mode") == "directory" then
        for name in lfs.dir(base) do
            if name ~= "." and name ~= ".." and lfs.attributes(base .. "/" .. name, "mode") == "directory" then
                count = count + 1
            end
        end
    end

    local dialog
    dialog = ConfirmBox:new{
        text = string.format(_("Đang có %d gói dữ liệu chờ áp (theo sách).\nSẽ tự áp khi mở đúng sách."), count),
        ok_text = _("Dọn gói > 30 ngày"),
        cancel_text = _("Đóng"),
        ok_callback = function()
            UIManager:close(dialog)
            local n = Merge.cleanup_stale(30)
            UI.notify(string.format(_("Đã dọn %d gói"), n))
        end,
    }
    UIManager:show(dialog)
end

function Syncbox:onSettings()
    UI.settings_dialog(self.cfg, function(url, label, poll)
        url = Util.clean_text(url, 300)
        if url == "" then url = Util.DEFAULT_BASE_URL end
        if not url:match("^https?://") then
            UI.error(_("Địa chỉ phải bắt đầu bằng http:// hoặc https://"))
            return
        end
        local mins = tonumber(poll)
        if not mins then mins = POLL_DEFAULT end
        if mins < 0 then mins = 0 end
        if mins > 0 and mins < 1 then mins = 1 end
        if mins > 1440 then mins = 1440 end
        local was_armed = self.poll_armed
        self.cfg.base_url = url
        self.cfg.device_label = Util.clean_text(label, 100)
        if self.cfg.device_label == "" then self.cfg.device_label = default_label() end
        self.cfg.poll_minutes = mins
        self:save_cfg()
        -- Bật lại poll nếu đang tắt (tắt thì tick kế sẽ tự ngưng)
        if mins > 0 and not was_armed then
            self:_arm_poll(mins * 60)
        end
        UI.notify(_("Đã lưu cài đặt"))
    end, function(url)
        url = Util.clean_text(url, 300)
        if not url:match("^https?://") then
            UI.error(_("Địa chỉ phải bắt đầu bằng http:// hoặc https://"))
            return
        end
        NetworkMgr:runWhenOnline(function()
            local api = Api.new{ base_url = url }
            local out = {}
            run_blocking(_("Đang kiểm tra máy chủ…"), function()
                local ok, res = api:health()
                out.ok, out.res = ok, res
            end)
            if out.ok then
                UI.info(_("Máy chủ hoạt động tốt"))
            else
                UI.error(Api.error_text(out.res))
            end
        end)
    end)
end

function Syncbox:onLog()
    local text = Util.read_file(Util.data_dir() .. "/log.txt")
    if not text or text == "" then text = _("(chưa có sự kiện)") end
    UI.show_text(_("Nhật ký đồng bộ (50 dòng gần nhất)"), text)
end

return Syncbox
