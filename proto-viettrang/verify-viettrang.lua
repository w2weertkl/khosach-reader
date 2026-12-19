--[[--
V-PROTOTYPE — test logic thuần của viettrang.koplugin KHÔNG cần thiết bị.

Chạy bằng Lua 5.1 (host hoặc container alpine):

    lua5.1 proto-viettrang/verify-viettrang.lua     # cwd = /home/ad/reader

Bao phủ (plan koreader-viettrang-p0-p1.md §7):
  · syntax 5 file (loadstring — main.lua chỉ check syntax, không execute)
  · mode: hợp đồng UX (bật viết → nút tự hiện, ẩn nút khi đang viết → tắt viết)
  · pagestore: route (down/move/up/cancel/id đổi), round-trip serialize,
    atomic save TỪNG bước lỗi (tmp bị xoá, bản cũ giữ nguyên), JSON hỏng
    không ghi đè, undo/clear
  · inputadapter: zone override list (mọi zone đọc sách), stylus token
    (không đè callback bên khác), lọc tool bút/ngón, cụm nút chỉ action ở DOWN,
    round-trip screen→page→screen, pcall không kẹt, log chỉ mã lỗi
  · viewlayer: cụm nút 56px mép phải + thanh cỡ 5 ô, hit_ui, vẽ nét (stub bb)
  · P3 smoothing: rdp (bài học ε=2) · catmull-rom centripetal (qua đúng điểm,
    không tự cắt) · draw_stroke (circle tọa độ nguyên, r=floor(w/2)) · H1
    live==committed (call-log giống hệt + cache) · H2 nét cũ nguyên xi (không
    vào serialize) · margin dirty maxgap/3 · H4 drop-ngoài-khung trước smooth ·
    perf budget + determinism (HANDOVER-VIETTRANG-P3-SMOOTHING.md §2.4)
  · P2b: mode tool (công tắc tổng) · width/radius chốt DOWN · chế độ tẩy
    (ngón/bút/ngòi tẩy vật lý) · strokesNear khoảng cách đoạn · removeStroke
    identity · save xoá cuối contact · ô cỡ DOWN-only
  · Q3 nhận lực (AMENDMENT: A pressure + speed fallback · LIVE thấy lực ngay Q-B'):
    taper math (sanitize_p/p_from_v/mult/apply ưu tiên p/carry/smooth3) ·
    capture `p` (slot.pressure) + `v` (timev fts, dt=0→nil, prev không update
    khi filter) · validate/round-trip `p`+`v` (file cũ không field vẫn load) ·
    render tapered (width đổi giữa đoạn · cache.tapered · LIVE có data → taper
    NGAY, không data → raw y hệt cũ) · margin/erasereach theo max_mult
  · S2 thu nhỏ nét NGÓN + thư pháp (duyệt 2026-11-26; vòng2: giảm10% thay2×):
    mode cờ theo phiên (mở pen → tự bật lại, không persist) · shrink_points neo
    điểm đầu ×0.9 (width giữ nguyên) · CHỈ id finger (bút nguyên xi) · dirty bbox
    gốc · LIVE smooth3 paint-only (RAW khi tắt) · COMMIT pre-smooth → RDP → CR +
    cache theo cờ · `v` tốc độ ngón → taper (nhanh→mảnh, chậm→đậm)
  · S3 hoãn cụm (duyệt 2026-11-26): nhấc tay → pending (vẽ thô, chưa render) ·
    bump_idle reset hẹn giờ · flush khi idle + không nét dở → render cả cụm,
    mỗi nét tách riêng · guard flush · page_changed/disable flush · FIX nhả trong
    vùng cụm không kẹt nét

Exit: 0 = tất cả pass, 1 = có fail, 2 = thiếu JSON lib.
--]]

--------------------------------------------------------------------------------
-- 0. Môi trường test
--------------------------------------------------------------------------------

-- định thư mục chứa plugin từ argv[0]
local script = arg and arg[0] or "verify-viettrang.lua"
local plugin_dir = script:gsub("[^/\\]+$", "") .. "viettrang.koplugin"
do
    local f = io.open(plugin_dir .. "/mode.lua", "r")
    if not f then
        plugin_dir = "./viettrang.koplugin/"
        f = io.open(plugin_dir .. "mode.lua", "r")
    end
    if not f then
        print("SKIP: không tìm thấy viettrang.koplugin (argv[0]=" .. tostring(script) .. ")")
        os.exit(2)
    end
    f:close()
end
package.path = plugin_dir .. "/?.lua;" .. package.path

-- JSON lib (cùng nguồn với verify-my-ai: LuaJSON 1.3.5 như trong APK)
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

local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then
        passed = passed + 1
        print("PASS  " .. name)
    else
        failed = failed + 1
        print("FAIL  " .. name .. (detail ~= nil and ("  -- " .. tostring(detail)) or ""))
    end
end

--------------------------------------------------------------------------------
-- 1. Syntax 6 file (loadstring = chỉ check cú pháp, không chạy)
--------------------------------------------------------------------------------

for _, f in ipairs({ "mode.lua", "pagestore.lua", "inputadapter.lua",
                     "viewlayer.lua", "taper.lua", "main.lua" }) do
    local fh = io.open(plugin_dir .. "/" .. f, "r")
    local ok_syntax, err
    if fh then
        local content = fh:read("*a")
        fh:close()
        ok_syntax, err = loadstring(content, "@" .. f)
    else
        err = "file not found"
    end
    check("syntax " .. f, ok_syntax ~= nil, err)
end

local Mode = require("mode")
local Pagestore = require("pagestore")
local Inputadapter = require("inputadapter")
local Viewlayer = require("viewlayer")
local Taper = require("taper")

--------------------------------------------------------------------------------
-- 2. mode.lua — hợp đồng UX
--------------------------------------------------------------------------------

do
    local st = Mode.fresh()
    check("mode: fresh mặc định ĐỌC + ẩn nút",
        st.writing == false and st.button_visible == false)
    check("mode: isValid ok", Mode.isValid(st) == true)
    check("mode: isValid reject nil", Mode.isValid(nil) == false)
    check("mode: isValid reject writing string",
        Mode.isValid({ writing = "x", button_visible = false }) == false)

    local on, err = Mode.setWriting(st, true)
    check("mode: bật viết → nút TỰ hiện", on.writing == true and on.button_visible == true, err)
    check("mode: state gốc không mutate", st.writing == false and st.button_visible == false)

    local off = Mode.setWriting(on, false)
    check("mode: tắt viết giữ nguyên nút", off.writing == false and off.button_visible == true)

    local tog = Mode.toggleWriting(off)
    check("mode: toggle round-trip", tog.writing == true)

    local vis_state, reason = Mode.setButtonVisible(tog, false)
    check("mode: ẩn nút khi đang viết → tắt viết kèm lý do",
        vis_state.writing == false and vis_state.button_visible == false
        and reason == "also_stopped_writing")

    local show, show_reason = Mode.setButtonVisible(Mode.fresh(), true)
    check("mode: hiện nút khi chưa viết → không tắt gì",
        show.button_visible == true and show.writing == false and show_reason == nil)

    local v, w = Mode.buttonAppearance(show)
    check("mode: hiện nút ≠ đang viết", v == true and w == false)

    local s = Mode.toSettings({ writing = true, button_visible = true, tool = "pen", bar_expanded = true })
    check("mode: toSettings KHÔNG lưu trạng thái viết",
        s.button_visible == true and s.writing == nil)
    local back = Mode.fromSettings(s)
    check("mode: fromSettings round-trip", back.button_visible == true and back.writing == false)
    local junk = Mode.fromSettings({ button_visible = "yes" })
    check("mode: fromSettings junk → default", junk.button_visible == Mode.DEFAULT.button_visible)

    -- P2b: tool — công tắc tổng + tính năng con
    local f = Mode.fresh()
    check("mode P2b: fresh tool=pen", f.tool == "pen")
    check("mode P2b: isValid reject tool lạ",
        Mode.isValid({ writing = false, button_visible = false, tool = "x" }) == false)
    check("mode P2b: isValid reject thiếu tool",
        Mode.isValid({ writing = false, button_visible = false }) == false)
    local on2 = Mode.setWriting(f, true)
    check("mode P2b: bật viết → tool=pen", on2.tool == "pen" and on2.writing == true)
    local er, eerr = Mode.setTool(on2, "eraser")
    check("mode P2b: setTool eraser khi đang viết",
        er and er.tool == "eraser" and er.writing == true and eerr == nil)
    local back_pen = Mode.setTool(er, "pen")
    check("mode P2b: setTool về pen", back_pen.tool == "pen" and back_pen.writing == true)
    local nt, nerr = Mode.setTool(f, "eraser")
    check("mode P2b: setTool khi TẮT viết → not_writing", nt == nil and nerr == "not_writing")
    local bt, berr = Mode.setTool(on2, "junk")
    check("mode P2b: setTool tool lạ → bad_tool", bt == nil and berr == "bad_tool")
    local off2 = Mode.setWriting(er, false)
    check("mode P2b: tắt bút (đang tẩy) → tắt hẳn + tool về pen",
        off2.writing == false and off2.tool == "pen")
    local hid, hreason = Mode.setButtonVisible(er, false)
    check("mode P2b: ẩn nút khi đang tẩy → tắt viết + tool pen",
        hid.writing == false and hid.tool == "pen" and hreason == "also_stopped_writing")
    local s2 = Mode.toSettings(er)
    check("mode P2b: toSettings không lộ tool/writing",
        s2.tool == nil and s2.writing == nil and s2.button_visible == true)

    -- P2c: thanh cỡ thu gọn / mở rộng
    check("mode P2c: fresh bar_expanded=true", Mode.fresh().bar_expanded == true)
    check("mode P2c: isValid reject thiếu bar_expanded",
        Mode.isValid({ writing = false, button_visible = false, tool = "pen" }) == false)
    local on3 = Mode.setWriting(Mode.fresh(), true)
    local picked = Mode.pickSize(on3)
    check("mode P2c: pickSize → thu gọn", picked.bar_expanded == false
        and picked.writing == true and picked.tool == "pen")
    local expanded = Mode.toggleBar(picked)
    check("mode P2c: toggleBar → mở lại", expanded.bar_expanded == true)
    check("mode P2c: toggleBar lần nữa → thu gọn", Mode.toggleBar(expanded).bar_expanded == false)
    local er3 = Mode.setTool(on3, "eraser")
    check("mode P2c: đổi tool → thanh mở rộng lại", er3.bar_expanded == true)
    local picked_er = Mode.pickSize(er3)
    local off3 = Mode.setWriting(picked_er, false)
    check("mode P2c: tắt bút → reset mở rộng", off3.bar_expanded == true)
    local on4 = Mode.setWriting(off3, true)
    check("mode P2c: bật lại → mở rộng 5 ô", on4.bar_expanded == true)
    local hid3 = Mode.setButtonVisible(picked_er, false)
    check("mode P2c: ẩn nút khi đang thu gọn → tắt viết + reset mở rộng",
        hid3.writing == false and hid3.bar_expanded == true)
    local s3 = Mode.toSettings(picked)
    check("mode P2c: toSettings không lộ bar_expanded", s3.bar_expanded == nil)
end

--------------------------------------------------------------------------------
-- 3. pagestore.lua — dữ liệu + route + atomic save
--------------------------------------------------------------------------------

do
    -- addStroke / getStrokes / undo / clear / count
    local store = Pagestore.new()
    local ok1 = Pagestore.addStroke(store, 1, { id = "a", points = { { x = 0, y = 0 }, { x = 5, y = 5 } } })
    local ok2 = Pagestore.addStroke(store, 1, { id = "b", points = { { x = 9, y = 9 }, { x = 10, y = 10 } } })
    Pagestore.addStroke(store, 2, { id = "c", points = { { x = 1, y = 1 }, { x = 2, y = 2 } } })
    check("store: add/get", ok1 and ok2 and #Pagestore.getStrokes(store, 1) == 2)
    check("store: bad args", select(1, Pagestore.addStroke({}, 1, {})) == false
        and select(1, Pagestore.addStroke(store, "x", {})) == false
        and select(2, Pagestore.addStroke(store, 1, {})) == "bad_stroke")
    check("store: countAll", Pagestore.countAll(store) == 3)
    local undone = Pagestore.undoLast(store, 1)
    check("store: undo nét cuối", undone and undone.id == "b" and #Pagestore.getStrokes(store, 1) == 1)
    local n = Pagestore.clearPage(store, 1)
    check("store: clearPage", n == 1 and Pagestore.getStrokes(store, 1) == nil)
    check("store: clearPage trang rỗng → 0", Pagestore.clearPage(store, 99) == 0)

    local big = {}
    for i = 1, Pagestore.LIMITS.max_points_per_stroke + 1 do big[i] = { x = i, y = i } end
    check("store: too_many_points", select(2, Pagestore.addStroke(store, 3, { points = big })) == "too_many_points")

    -- route
    local r = Pagestore.newRoute()
    local a1, d1 = Pagestore.route(r, "down", { id = 7, page = 1, x = 0, y = 0 })
    check("route: down → start + dominate", a1 == "start" and d1 == true and #r.active.points == 1)
    Pagestore.route(r, "move", { id = 7, page = 1, x = 1, y = 1 }) -- < min_point_dist
    check("route: bỏ điểm quá gần", #r.active.points == 1)
    Pagestore.route(r, "move", { id = 7, page = 1, x = 10, y = 0 })
    check("route: move hợp lệ", #r.active.points == 2)
    local a2 = Pagestore.route(r, "move", { id = 99, page = 1, x = 50, y = 50 })
    check("route: move sai id → ignore", a2 == "ignore")
    local a3 = Pagestore.route(r, "move", { id = 7, page = 2, x = 12, y = 0 })
    check("route: đổi trang giữa chừng → abort", a3 == "abort" and r.active == nil)

    local r2 = Pagestore.newRoute()
    Pagestore.route(r2, "down", { id = 1, page = 1, x = 0, y = 0 })
    local a4, _, old = Pagestore.route(r2, "down", { id = 2, page = 1, x = 5, y = 5 })
    check("route: id đổi khi down → restart trả nét cũ",
        a4 == "restart" and old and old.id == 1 and r2.active.id == 2)
    local _, _, fin = Pagestore.route(r2, "up", { id = 2 })
    check("route: up đóng nét đúng id", fin and fin.id == 2 and r2.active == nil)
    local r3 = Pagestore.newRoute()
    Pagestore.route(r3, "down", { id = 3, page = 1, x = 0, y = 0 })
    local a5 = Pagestore.route(r3, "cancel", {})
    check("route: cancel → abort", a5 == "abort" and r3.active == nil)

    -- serialize / validate / fromTable round-trip
    local doc = Pagestore.new()
    Pagestore.addStroke(doc, 3, { id = "s1", color = 123, width = 5,
        points = { { x = 1.5, y = 2.5 }, { x = 3, y = 4 } } })
    local tbl = Pagestore.serialize(doc, "abc-123")
    check("serialize: version + meta", tbl and tbl.version == 1 and tbl.document_id == "abc-123"
        and tbl.meta.strokes == 1)
    local valid, verr = Pagestore.validate(tbl)
    check("validate: bảng serialize OK", valid == true, verr)
    local rt = Pagestore.fromTable(tbl)
    local s = Pagestore.getStrokes(rt, 3)
    check("round-trip: trang/số điểm/width/color",
        s and #s == 1 and #s[1].points == 2 and s[1].points[1].x == 1.5
        and s[1].width == 5 and s[1].color == 123)
    local badver = { version = 2, pages = {} }
    check("validate: version lạ → từ chối", select(1, Pagestore.validate(badver)) == false)
    check("validate: junk → từ chối", select(1, Pagestore.validate("x")) == false)

    -- atomic save — fs inject từng bước
    local json = require("json")
    local function mem_fs(opts)
        opts = opts or {}
        local files = opts.files or {}
        return {
            files = files,
            read = function(p)
                if opts.fail_read then return nil, "injected" end
                if files[p] == nil then return nil, "open_read" end
                return files[p], nil
            end,
            write = function(p, d)
                if opts.fail_write then return false, "injected" end
                files[p] = d
                return true, nil
            end,
            rename = function(f, t)
                if opts.fail_rename then return false, "injected" end
                if files[f] == nil then return false, "no_src" end
                files[t] = files[f]
                files[f] = nil
                return true, nil
            end,
            remove = function(p) files[p] = nil return true, nil end,
            exists = function(p) return files[p] ~= nil end,
        }
    end
    local FINAL = "/mem/doc1.json"
    local TMP = FINAL .. ".tmp"
    local OLD = '{"version":1,"document_id":"doc1","pages":{}}'
    local function store1()
        local st = Pagestore.new()
        Pagestore.addStroke(st, 1, { id = "x", points = { { x = 0, y = 0 }, { x = 4, y = 4 } } })
        return st
    end

    local fs_ok = mem_fs()
    local ok = Pagestore.save("/mem", "doc1", store1(), fs_ok, json)
    check("save: thành công → file cuối có, tmp mất",
        ok == true and fs_ok.files[FINAL] ~= nil and fs_ok.files[TMP] == nil)

    local fs_w = mem_fs({ fail_write = true, files = { [FINAL] = OLD } })
    local okw, errw = Pagestore.save("/mem", "doc1", store1(), fs_w, json)
    check("save: write lỗi → bản cũ giữ, tmp xoá",
        okw == false and tostring(errw):find("^write_tmp") and fs_w.files[FINAL] == OLD
        and fs_w.files[TMP] == nil)

    local fs_r = mem_fs({ fail_read = true, files = { [FINAL] = OLD } })
    local okr, errr = Pagestore.save("/mem", "doc1", store1(), fs_r, json)
    check("save: verify-read lỗi → bản cũ giữ, tmp xoá",
        okr == false and tostring(errr):find("^verify_read") and fs_r.files[FINAL] == OLD
        and fs_r.files[TMP] == nil)

    local fs_v = mem_fs({ files = { [FINAL] = OLD } })
    local codec_ver = { encode = json.encode,
        decode = function() return { version = 999, pages = {} } end }
    local okv, errv = Pagestore.save("/mem", "doc1", store1(), fs_v, codec_ver)
    check("save: verify-invalid (version lạ) → bản cũ giữ",
        okv == false and tostring(errv):find("^verify_invalid") and fs_v.files[FINAL] == OLD
        and fs_v.files[TMP] == nil)

    local fs_i = mem_fs({ files = { [FINAL] = OLD } })
    local codec_id = { encode = json.encode,
        decode = function() return { version = 1, document_id = "khac", pages = {} } end }
    local let_ok, let_err = Pagestore.save("/mem", "doc1", store1(), fs_i, codec_id)
    check("save: id mismatch → không ghi nhầm file",
        let_ok == false and let_err == "verify_id_mismatch" and fs_i.files[FINAL] == OLD)

    local fs_d = mem_fs({ files = { [FINAL] = OLD } })
    local codec_bad = { encode = json.encode,
        decode = function() error("corrupt json") end }
    local okd, errd = Pagestore.save("/mem", "doc1", store1(), fs_d, codec_bad)
    check("save: decode lỗi (pcall) → bản cũ giữ",
        okd == false and errd == "verify_decode" and fs_d.files[FINAL] == OLD
        and fs_d.files[TMP] == nil)

    local fs_n = mem_fs({ fail_rename = true, files = { [FINAL] = OLD } })
    local okn, errn = Pagestore.save("/mem", "doc1", store1(), fs_n, json)
    check("save: rename lỗi → bản cũ giữ, tmp xoá",
        okn == false and tostring(errn):find("^rename") and fs_n.files[FINAL] == OLD
        and fs_n.files[TMP] == nil)

    -- load
    local fs_e = mem_fs()
    local lst, lerr = Pagestore.load("/mem", "doc1", fs_e, json)
    check("load: not_found → store rỗng + err", lst and Pagestore.countAll(lst) == 0 and lerr == "not_found")

    local fs_ok2 = mem_fs()
    Pagestore.save("/mem", "doc1", store1(), fs_ok2, json)
    local l2, e2 = Pagestore.load("/mem", "doc1", fs_ok2, json)
    check("load: round-trip sau save", e2 == nil and l2 and Pagestore.countAll(l2) == 1)

    local fs_c = mem_fs({ files = { [FINAL] = "{hỏng" } })
    local l3, e3 = Pagestore.load("/mem", "doc1", fs_c, json)
    check("load: JSON hỏng → lỗi rõ, KHÔNG trả store", l3 == nil and e3 == "decode")

    local fs_wv = mem_fs({ files = { [FINAL] = '{"version":9,"pages":{}}' } })
    local l4, e4 = Pagestore.load("/mem", "doc1", fs_wv, json)
    check("load: version lạ → invalid", l4 == nil and tostring(e4):find("^invalid"))

    local fs_idm = mem_fs({ files = { [FINAL] = '{"version":1,"document_id":"khac","pages":{}}' } })
    local l5, e5 = Pagestore.load("/mem", "doc1", fs_idm, json)
    check("load: id mismatch → từ chối", l5 == nil and e5 == "id_mismatch")

    local fs_big = mem_fs({ files = { [FINAL] = string.rep("x", Pagestore.LIMITS.max_file_bytes + 1) } })
    local l6, e6 = Pagestore.load("/mem", "doc1", fs_big, json)
    check("load: file quá lớn → từ chối", l6 == nil and e6 == "file_too_big")
end

--------------------------------------------------------------------------------
-- 3b. pagestore.lua — P2b: tẩy (point_seg_dist / strokesNear / removeStroke)
--------------------------------------------------------------------------------

do
    local d = Pagestore.point_seg_dist
    check("tẩy: dist điểm trên đoạn = 0", d(5, 0, 0, 0, 10, 0) == 0)
    check("tẩy: dist vuông góc", d(5, 3, 0, 0, 10, 0) == 3)
    check("tẩy: dist ngoài đầu đoạn (clamp t)", d(-3, 4, 0, 0, 10, 0) == 5)
    check("tẩy: đoạn suy biến (1 điểm)", d(3, 4, 0, 0, 0, 0) == 5)

    local store = Pagestore.new()
    Pagestore.addStroke(store, 1, { width = 2, points = { { x = 0, y = 0 }, { x = 100, y = 0 } } })
    Pagestore.addStroke(store, 1, { width = 2, points = { { x = 0, y = 50 }, { x = 100, y = 50 } } })
    Pagestore.addStroke(store, 2, { width = 2, points = { { x = 0, y = 0 }, { x = 10, y = 0 } } })
    -- tâm (50,1) r=5: reach=5+1=6 → nét y=0 trúng (dist 1), nét y=50 không (dist 49)
    local near = Pagestore.strokesNear(store, 1, 50, 1, 5)
    check("strokesNear: trúng nét gần, không nét xa", #near == 1 and near[1].points[1].y == 0)
    -- khoảng cách ĐOẠN: tâm (50,3) r=5 reach 6 → đoạn y=0 dist 3 ≤ 6 trúng
    -- (nếu dùng điểm→điểm vẫn trúng ở đây; khác biệt ở tâm giữa 2 điểm thưa:)
    local store2 = Pagestore.new()
    Pagestore.addStroke(store2, 1, { width = 2, points = { { x = 0, y = 0 }, { x = 100, y = 0 } } })
    -- tâm (50,4): điểm gần nhất (0,0)/(100,0) cách ~50 → điểm→điểm HỤT;
    -- đoạn đi qua (50,0) dist 4 ≤ reach 6 → TRÚNG
    check("strokesNear: khoảng cách ĐOẠN (điểm thưa vẫn trúng)",
        #Pagestore.strokesNear(store2, 1, 50, 4, 5) == 1)
    check("strokesNear: ngoài bán kính → rỗng", #Pagestore.strokesNear(store, 1, 50, 40, 5) == 0)
    -- reach cộng width/2: tâm (50,7) r=5 reach 6 → dist 7 > 6 không; r=6 reach 7 → trúng
    check("strokesNear: reach = r + width/2",
        #Pagestore.strokesNear(store, 1, 50, 7, 5) == 0
        and #Pagestore.strokesNear(store, 1, 50, 7, 6) == 1)
    check("strokesNear: trang khác không lẫn", #Pagestore.strokesNear(store, 2, 50, 1, 5) == 0)
    check("strokesNear: junk args → rỗng", #Pagestore.strokesNear(store, 1, "x", 0, 5) == 0
        and #Pagestore.strokesNear(nil, 1, 0, 0, 5) == 0)
    -- removeStroke theo identity (không cần id — tương thích file cũ)
    local list = Pagestore.getStrokes(store, 1)
    local target = list[1]
    check("removeStroke: gỡ đúng identity", Pagestore.removeStroke(store, 1, target) == true
        and #Pagestore.getStrokes(store, 1) == 1)
    check("removeStroke: gỡ lại lần nữa → false", Pagestore.removeStroke(store, 1, target) == false)
    check("removeStroke: nét giả (không trong store) → false",
        Pagestore.removeStroke(store, 1, { points = {} }) == false)
    local last = Pagestore.getStrokes(store, 1)[1]
    Pagestore.removeStroke(store, 1, last)
    check("removeStroke: hết nét → dọn key trang", Pagestore.getStrokes(store, 1) == nil)
    check("removeStroke: trang khác giữ nguyên", Pagestore.countAll(store) == 1)
end

--------------------------------------------------------------------------------
-- 4. inputadapter.lua — zone override, stylus token, bút/ngón, nút nổi, pcall
--------------------------------------------------------------------------------

local function fake_view()
    return {
        state = { page = 1, zoom = 1, offset = { x = 0, y = 0 } },
        screenToPageTransform = function(_, pos)
            return { x = pos.x, y = pos.y, page = 1 }
        end,
        pageToScreenTransform = function(_, page, rect)
            if page ~= 1 then return nil end
            return { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
        end,
    }
end

local function fake_ui()
    local ui = { _zones = {}, registered = nil, unregistered = nil, n_register = 0 }
    ui._zones["tap_forward"] = { def = { id = "tap_forward" } }
    ui._zones["paging_swipe"] = { def = { id = "paging_swipe" } }
    ui._zones["readerhighlight_hold"] = { def = { id = "readerhighlight_hold" } }
    ui._zones["one_finger_swipe_left_edge_up"] = { def = { id = "one_finger_swipe_left_edge_up" } }
    ui.registerTouchZones = function(_, zones)
        ui.registered = zones
        ui.n_register = ui.n_register + 1
        for _, z in ipairs(zones) do ui._zones[z.id] = z end
    end
    ui.unRegisterTouchZones = function(_, zones)
        ui.unregistered = zones
        for _, z in ipairs(zones) do ui._zones[z.id] = nil end
    end
    return ui
end

local function fake_input()
    local input = { stylus_callback = nil, n_register = 0, n_unregister = 0 }
    input.registerStylusCallback = function(_, cb)
        input.stylus_callback = cb
        input.n_register = input.n_register + 1
    end
    input.unregisterStylusCallback = function(_)
        input.stylus_callback = nil
        input.n_unregister = input.n_unregister + 1
    end
    return input
end

-- Cụm nút giả (P2b): pen {900,200,60,60}; erase {900,268,60,60} (chỉ khi writing);
-- thanh 5 ô 44px, gap 4: ô i tại x=656+(i-1)*48, y=208 (chỉ khi writing).
local function new_adapter(opts)
    opts = opts or {}
    local ctx = {
        state = opts.state or { writing = false, button_visible = false, tool = "pen" },
        commits = {}, dirties = {}, logs = {}, toggles = {},
        eraser_toggles = {}, sizes = {}, erase_calls = {}, erase_ends = {},
        bar_toggles = {}, bumps = 0, -- S3: đếm lần reset hẹn giờ idle
        width = opts.width, -- nil → adapter fallback 3
        radius = opts.radius or 10,
        erase_ret = opts.erase_ret or 0,
        erase_error = opts.erase_error,
        store = Pagestore.new(),
        view = opts.view or fake_view(),
        get_state_error = opts.get_state_error,
    }
    ctx.ui = opts.ui or fake_ui()
    ctx.input = opts.input or fake_input()
    if opts.prev_stylus then ctx.input.stylus_callback = opts.prev_stylus end
    -- S2: stub mặc định = nhánh TẮT (các test mapping/width/round-trip giữ
    -- nguyên ý định kiểm tra của nó). Nhánh BẬT — mặc định production (nil =
    -- bật) — test riêng ở mục S2: truyền shrink = true, hoặc set
    -- ctx.state.shrink = nil SAU khi new_adapter (get_state đọc live).
    if ctx.state.shrink == nil then ctx.state.shrink = false end
    local function fake_hit_ui(x, y)
        local function inside(rx, ry, rw, rh)
            return x >= rx and x < rx + rw and y >= ry and y < ry + rh
        end
        if inside(900, 200, 60, 60) then return "pen" end
        if ctx.state.writing then
            if inside(900, 268, 60, 60) then return "erase" end
            if ctx.state.bar_expanded == false then
                -- P2c: thanh thu gọn → chip 1 ô tại vị trí ô 5 cũ
                if inside(848, 208, 44, 44) then return "bar" end
            else
                for i = 0, 4 do
                    if inside(656 + i * 48, 208, 44, 44) then return "size", i + 1 end
                end
            end
        end
        return nil
    end
    local a = Inputadapter.new{
        ui = ctx.ui,
        input = ctx.input,
        view = ctx.view,
        get_state = function()
            if ctx.get_state_error then error("state boom") end
            return ctx.state
        end,
        store = ctx.store,
        on_commit = function(page) table.insert(ctx.commits, page) end,
        bump_idle = function() ctx.bumps = ctx.bumps + 1 end,
        on_dirty = function(page, rect) table.insert(ctx.dirties, { page = page, rect = rect }) end,
        hit_ui = fake_hit_ui,
        toggle_writing = function() table.insert(ctx.toggles, #ctx.toggles + 1) end,
        toggle_eraser = function() table.insert(ctx.eraser_toggles, #ctx.eraser_toggles + 1) end,
        toggle_bar = function() table.insert(ctx.bar_toggles, #ctx.bar_toggles + 1) end,
        pick_size = function(i) table.insert(ctx.sizes, i) end,
        get_width = function() return ctx.width end,
        get_eraser_radius = function() return ctx.radius end,
        erase_at = function(page, x, y, r)
            if ctx.erase_error then error("erase boom") end
            table.insert(ctx.erase_calls, { page = page, x = x, y = y, r = r })
            return ctx.erase_ret
        end,
        on_erase_end = function(count) table.insert(ctx.erase_ends, count) end,
        log_err = function(m) table.insert(ctx.logs, m) end,
    }
    return a, ctx
end

local function gpos(x, y, t)
    return { pos = { x = x, y = y, w = 0, h = 0 }, time = t }
end

do
    -- ZONES
    check("zones: đủ 9 loại gesture", #Inputadapter.ZONES == 9)
    local seen, ges_seen = {}, {}
    local uniq = true
    for _, z in ipairs(Inputadapter.ZONES) do
        if seen[z.id] or not z.id:find("^viettrang_") then uniq = false end
        seen[z.id] = true
        ges_seen[z.ges] = true
    end
    check("zones: id duy nhất, prefix viettrang_", uniq)
    check("zones: phủ touch/pan/pan_release/tap/swipe/hold/hold_pan/hold_release/double_tap",
        ges_seen.touch and ges_seen.pan and ges_seen.pan_release and ges_seen.tap
        and ges_seen.swipe and ges_seen.hold and ges_seen.hold_pan
        and ges_seen.hold_release and ges_seen.double_tap)
    check("zones: OWN_IDS 9 phần tử", (function()
        local n = 0
        for _ in pairs(Inputadapter.OWN_IDS) do n = n + 1 end
        return n == 9
    end)())

    -- enable / override list / idempotent
    local a, ctx = new_adapter()
    check("enable: trả true", a:enable() == true)
    check("enable: zones_registered", a.zones_registered == true)
    check("enable: đăng ký đúng 9 zone fullscreen",
        ctx.ui.registered and #ctx.ui.registered == 9
        and ctx.ui.registered[1].screen_zone.ratio_w == 1
        and ctx.ui.registered[1].screen_zone.ratio_h == 1)
    local ov = ctx.ui.registered[1].overrides
    local ov_set = {}
    for _, id in ipairs(ov) do ov_set[id] = true end
    local has_core = ov_set["tap_forward"] and ov_set["paging_swipe"]
        and ov_set["readerhighlight_hold"] and ov_set["one_finger_swipe_left_edge_up"]
    check("override: chứa mọi zone đọc sách đang có", has_core)
    local no_own = true
    for _, id in ipairs(ov) do
        if id:find("^viettrang_") then no_own = false end
        if not ctx.ui._zones[id] then no_own = false end -- zone ảo thì sai
    end
    check("override: không chứa zone của mình, không zone ảo", no_own and #ov == 4)
    local same = true
    for _, z in ipairs(ctx.ui.registered) do
        if z.overrides ~= ov then same = false end
    end
    check("override: mọi zone dùng chung 1 danh sách", same)
    check("enable: stylus đã đăng ký", ctx.input.stylus_callback ~= nil and ctx.input.n_register == 1)
    a:enable()
    check("enable: idempotent (không đăng ký lại)", ctx.input.n_register == 1 and ctx.ui.n_register == 1)

    -- disable → gỡ sạch + khôi phục callback cũ
    local a2, ctx2 = new_adapter({ prev_stylus = "prev_cb" })
    a2:enable()
    check("disable: stylus khôi phục callback cũ",
        a2:disable() == true and ctx2.input.stylus_callback == "prev_cb")
    check("disable: zones bị gỡ", ctx2.ui.unregistered ~= nil
        and #ctx2.ui.unregistered == 9 and ctx2.ui._zones["viettrang_touch"] == nil)
    check("disable: zones_registered=false", a2.zones_registered == false)
    local a2b, ctx2b = new_adapter()
    a2b:enable()
    check("disable: không có callback cũ → unregister",
        a2b:disable() == true and ctx2b.input.stylus_callback == nil
        and ctx2b.input.n_unregister == 1)

    -- bên khác sở hữu stylus trong lúc mình mở → không đụng
    local a3, ctx3 = new_adapter()
    a3:enable()
    ctx3.input.stylus_callback = "intruder"
    a3:disable()
    check("disable: không đè callback của bên khác",
        ctx3.input.stylus_callback == "intruder" and ctx3.input.n_unregister == 0)

    -- tắt viết: mọi gesture → false (trả lại đọc sách)
    local a4, ctx4 = new_adapter()
    a4:enable()
    local all_false = true
    for _, z in ipairs(Inputadapter.ZONES) do
        if a4:handle_gesture(z.ges, gpos(100, 100)) ~= false then all_false = false end
    end
    check("gesture: tắt viết → mọi loại trả false", all_false)

    -- vẽ bằng ngón: touch → pan → pan_release = 1 nét
    local a5, ctx5 = new_adapter({ state = { writing = true, button_visible = true } })
    a5:enable()
    check("gesture: touch nuốt + bắt nét",
        a5:handle_gesture("touch", gpos(100, 100)) == true and #a5:active_strokes() == 1)
    a5:handle_gesture("pan", gpos(120, 110))
    a5:handle_gesture("pan", gpos(140, 130))
    check("gesture: pan kéo dài nét (3 điểm)",
        #a5:active_strokes() == 1 and #a5:active_strokes()[1].points == 3)
    check("gesture: on_dirty báo vùng bẩn", #ctx5.dirties >= 2
        and ctx5.dirties[1].rect.w >= 1 and ctx5.dirties[1].rect.h >= 1)
    a5:handle_gesture("pan_release", gpos(140, 130))
    check("gesture S3: pan_release → vào PENDING (chưa commit, còn vẽ thô)",
        Pagestore.getStrokes(ctx5.store, 1) == nil and #ctx5.commits == 0
        and #a5.pending == 1 and #a5:active_strokes() == 1)
    check("gesture S3: mọi event gõ bump_idle (reset hẹn giờ0.3s)", ctx5.bumps >= 4)
    a5:flush_pending()
    local strokes = Pagestore.getStrokes(ctx5.store, 1)
    check("gesture S3: flush (idle0.3s) → commit vào store, pending sạch",
        strokes and #strokes == 1 and #strokes[1].points == 3
        and #ctx5.commits == 1 and #a5.pending == 0 and #a5:active_strokes() == 0)

    -- chạm nhẹ (1 điểm) → bỏ, không tạo chấm
    local a6, ctx6 = new_adapter({ state = { writing = true, button_visible = false } })
    a6:handle_gesture("touch", gpos(50, 50))
    a6:handle_gesture("tap", gpos(50, 50))
    check("gesture: tap 1 điểm → bỏ (không chấm oan)",
        Pagestore.getStrokes(ctx6.store, 1) == nil and #ctx6.commits == 0
        and #a6:active_strokes() == 0)

    -- swipe cũng đóng nét
    local a7, ctx7 = new_adapter({ state = { writing = true, button_visible = false } })
    a7:handle_gesture("touch", gpos(10, 10))
    a7:handle_gesture("pan", gpos(40, 40))
    a7:handle_gesture("swipe", gpos(40, 40))
    a7:flush_pending() -- S3: swipe = đóng nét → chờ idle0.3s mới render
    check("gesture S3: swipe đóng + flush → commit nét",
        ctx7.commits[1] == 1 and Pagestore.getStrokes(ctx7.store, 1) ~= nil)

    -- hold: giữ yên không mất nét dở, hold_release đóng
    local a8, ctx8 = new_adapter({ state = { writing = true, button_visible = false } })
    a8:handle_gesture("touch", gpos(20, 20))
    a8:handle_gesture("hold", gpos(20, 20))
    check("gesture: hold nuốt, nét dở còn đó", #a8:active_strokes() == 1)
    a8:handle_gesture("hold_release", gpos(20, 20))
    check("gesture: hold_release 1 điểm → bỏ", #a8:active_strokes() == 0 and #ctx8.commits == 0)

    -- NÚT NỔI: tắt viết nhưng nút hiện → chạm nút toggle, chạm chỗ khác đọc bình thường
    local a9, ctx9 = new_adapter({ state = { writing = false, button_visible = true } })
    a9:enable()
    check("nút: touch vào nút → toggle 1 lần + nuốt",
        a9:handle_gesture("touch", gpos(910, 210)) == true and #ctx9.toggles == 1)
    a9:handle_gesture("pan", gpos(500, 500)) -- trượt ra khỏi nút (contact còn dở)
    check("nút: trượt ra khỏi nút vẫn nuốt (không vẽ)", #a9:active_strokes() == 0)
    a9:handle_gesture("tap", gpos(500, 500)) -- kết thúc contact → hạ cờ
    check("nút: tap ngoài khi tắt viết → false (đọc bình thường)",
        a9:handle_gesture("touch", gpos(300, 300)) == false and #ctx9.toggles == 1)

    -- đang viết: chạm nút → toggle (tắt); chạm ngoài nút → vẽ
    local a10, ctx10 = new_adapter({ state = { writing = true, button_visible = true } })
    check("nút: đang viết, touch nút → toggle (không bắt nét)",
        a10:handle_gesture("touch", gpos(910, 210)) == true
        and #ctx10.toggles == 1 and #a10:active_strokes() == 0)
    a10:handle_gesture("pan", gpos(915, 215)) -- pan NGAY trong vùng nút
    check("nút: pan trong vùng nút KHÔNG toggle lại", #ctx10.toggles == 1)
    a10:handle_gesture("pan_release", gpos(400, 400))

    -- page_changed hủy nét dở
    local a11 = new_adapter({ state = { writing = true, button_visible = false } })
    a11:handle_gesture("touch", gpos(10, 10))
    a11:page_changed()
    check("page_changed: đóng nét dở", #a11:active_strokes() == 0)
end

-- ---- STYLUS ----
do
    local pen = function(slot, id, x, y)
        return { slot = slot, id = id, tool = 1, x = x, y = y } -- TOOL_PEN
    end

    -- lọc tool: ngón (tool nil/0) không bị nuốt
    local a, ctx = new_adapter({ state = { writing = true, button_visible = false } })
    a:enable()
    check("stylus: tool≠bút (ngón lọt) → false dù đang viết",
        a:handle_slot({ slot = 0, id = 5, tool = 0, x = 10, y = 10 }) == false
        and a:handle_slot({ slot = 0, id = 5, x = 10, y = 10 }) == false)
    check("stylus: tool lạ (4) → false", a:handle_slot({ slot = 0, id = 5, tool = 4, x = 1, y = 1 }) == false)

    -- tắt viết: bút → false (đọc bình thường)
    local a0, _ = new_adapter({ state = { writing = false, button_visible = false } })
    check("stylus: tắt viết → false", a0:handle_slot(pen(0, 1, 50, 50)) == false)

    -- down → move → up (id=-1 khi nhấc: PHẢI khớp id đã lưu)
    local a2, ctx2 = new_adapter({ state = { writing = true, button_visible = false } })
    check("stylus: down → nuốt + bắt nét",
        a2:handle_slot(pen(0, 10, 100, 100)) == true and #a2:active_strokes() == 1)
    a2:handle_slot(pen(0, 10, 130, 110))
    check("stylus: move kéo dài", #a2:active_strokes()[1].points == 2)
    local up_ok = a2:handle_slot({ slot = 0, id = -1, tool = 1, x = 130, y = 110 })
    local st2 = Pagestore.getStrokes(ctx2.store, 1)
    check("stylus: UP (id=-1) khớp id đã lưu → commit",
        up_ok == true and st2 and #st2 == 1 and #st2[1].points == 2 and #ctx2.commits == 1)

    -- id đổi giữa chừng (mất up): nét cũ được commit, nét mới bắt đầu
    local a3, ctx3 = new_adapter({ state = { writing = true, button_visible = false } })
    a3:handle_slot(pen(0, 10, 100, 100))
    a3:handle_slot(pen(0, 10, 120, 110))
    a3:handle_slot(pen(0, 11, 200, 200)) -- id mới, không có up
    check("stylus: id đổi → nét cũ commit, nét mới active",
        #ctx3.commits == 1 and #a3:active_strokes() == 1
        and a3:active_strokes()[1].id == 11)
    a3:handle_slot(pen(0, 11, 220, 210)) -- nét mới kéo thêm 1 điểm
    a3:handle_slot({ slot = 0, id = -1, tool = 1 })
    check("stylus: up sau id đổi → nét thứ 2 commit",
        #ctx3.commits == 2 and Pagestore.countAll(ctx3.store) == 2)

    -- bút ấn NÚT NỔI: toggle đúng 1 lần ở DOWN, các frame sau chỉ nuốt
    local a4, ctx4 = new_adapter({ state = { writing = true, button_visible = true } })
    check("stylus nút: down trên nút → toggle 1 lần, không nét",
        a4:handle_slot(pen(0, 20, 910, 210)) == true
        and #ctx4.toggles == 1 and #a4:active_strokes() == 0)
    a4:handle_slot(pen(0, 20, 915, 220))
    a4:handle_slot(pen(0, 20, 920, 230))
    check("stylus nút: move KHÔNG toggle lại (không lặp frame)",
        #ctx4.toggles == 1 and #a4:active_strokes() == 0)
    check("stylus nút: up vẫn nuốt", a4:handle_slot({ slot = 0, id = -1, tool = 1, x = 920, y = 230 }) == true
        and #ctx4.toggles == 1)

    -- bút nhấn nút khi TẮT viết (nút hiện) → vẫn toggle được bằng bút
    local a5, ctx5 = new_adapter({ state = { writing = false, button_visible = true } })
    check("stylus nút: tắt viết nhưng nút hiện → bút bấm được nút",
        a5:handle_slot(pen(0, 30, 910, 210)) == true and #ctx5.toggles == 1)
    check("stylus nút: bút ngoài nút khi tắt viết → false",
        a5:handle_slot(pen(0, 31, 400, 400)) == false)

    -- pcall: get_state lỗi → callback KHÔNG crash, log mã lỗi, fail-open false
    local a6, ctx6 = new_adapter({ state = { writing = true, button_visible = false },
        get_state_error = true })
    a6:enable()
    local ok_call = pcall(a6.handle_slot, a6, pen(0, 1, 10, 10))
    check("pcall stylus: gọi trực tiếp ném lỗi (bảo vệ nằm ở wrapper)", ok_call == false)
    local cb = ctx6.input.stylus_callback
    local ret = cb and cb(ctx6.input, pen(0, 1, 10, 10))
    check("pcall stylus: wrapper trả false + log mã", ret == false
        and ctx6.logs[1] ~= nil and ctx6.logs[1]:find("^stylus:"))

    local a7, ctx7 = new_adapter({ state = { writing = true, button_visible = false },
        get_state_error = true })
    a7:enable()
    local zone_touch
    for _, z in ipairs(ctx7.ui.registered) do
        if z.id == "viettrang_touch" then zone_touch = z end
    end
    local ret2 = zone_touch and zone_touch.handler(gpos(10, 10))
    check("pcall zone: handler lỗi → false (fail-open, không kẹt)",
        ret2 == false and ctx7.logs[1] and ctx7.logs[1]:find("^handler:"))

    -- log chỉ MÃ LỖI (không nội dung sách/điểm vẽ)
    local codes_ok = true
    for _, c in ipairs({ ctx6.logs, ctx7.logs }) do
        for _, m in ipairs(c) do
            if not tostring(m):find("^[%w_]+:?") then codes_ok = false end
        end
    end
    check("log: mọi thông điệp là mã lỗi (prefix)", codes_ok)

    -- round-trip screen → page → screen với zoom khác 1
    local function zoom_view(zoom, page)
        local vis = { x = 0, y = 0, w = 800, h = 600 }
        local off = { x = 0, y = 0 }
        return {
            state = { page = page, zoom = zoom, offset = off },
            screenToPageTransform = function(_, pos)
                return { x = (vis.x + pos.x - off.x) / zoom,
                         y = (vis.y + pos.y - off.y) / zoom,
                         page = page, zoom = zoom, rotation = 0 }
            end,
            pageToScreenTransform = function(_, p, rect)
                if p ~= page then return nil end
                local x = math.floor(rect.x * zoom + 0.001)
                local y = math.floor(rect.y * zoom + 0.001)
                local w = math.max(1, math.floor(rect.w * zoom + 0.001))
                local h = math.max(1, math.floor(rect.h * zoom + 0.001))
                local x0, y0 = math.max(x, vis.x), math.max(y, vis.y)
                local x1 = math.min(x + w, vis.x + vis.w)
                local y1 = math.min(y + h, vis.y + vis.h)
                if x1 <= x0 or y1 <= y0 then return nil end
                return { x = off.x + x0 - vis.x, y = off.y + y0 - vis.y,
                         w = x1 - x0, h = y1 - y0 }
            end,
        }
    end
    local zv = zoom_view(1.5, 4)
    local az, ctxz = new_adapter({ state = { writing = true, button_visible = false }, view = zv })
    az:handle_gesture("touch", gpos(101, 103))
    az:handle_gesture("pan", gpos(111, 109))
    az:handle_gesture("pan_release", gpos(111, 109))
    az:flush_pending() -- S3: render khi idle
    local zst = Pagestore.getStrokes(ctxz.store, 4)
    check("round-trip: nét được lưu theo TỌA ĐỘ TRANG (zoom 1.5)",
        zst and #zst == 1 and math.abs(zst[1].points[1].x - 101 / 1.5) < 0.01)
    local back = Viewlayer.stroke_points_screen(zv, 4, zst[1])
    local ok_rt = #back == 2
        and math.abs(back[1].x - 101) <= 1 and math.abs(back[1].y - 103) <= 1
        and math.abs(back[2].x - 111) <= 1 and math.abs(back[2].y - 109) <= 1
    check("round-trip: page → screen (zoom 1.5) lệch ≤ 1px", ok_rt,
        back[1] and (back[1].x .. "," .. back[1].y))
end

--------------------------------------------------------------------------------
-- 4b. inputadapter.lua — P2b: width DOWN, cụm nút/tẩy/ô cỡ, chế độ tẩy
--------------------------------------------------------------------------------

do
    -- width chốt tại DOWN (ngón)
    local aw, cw = new_adapter({ state = { writing = true, button_visible = false, tool = "pen" }, width = 7 })
    aw:handle_gesture("touch", gpos(100, 100))
    aw:handle_gesture("pan", gpos(120, 110))
    aw:handle_gesture("pan_release", gpos(120, 110))
    aw:flush_pending() -- S3
    local sw = Pagestore.getStrokes(cw.store, 1)
    check("width: DOWN lấy get_width=7 → commit width 7", sw and sw[1].width == 7)
    -- đổi width giữa nét → nét đang vẽ giữ width lúc DOWN
    local aw2, cw2 = new_adapter({ state = { writing = true, button_visible = false, tool = "pen" }, width = 3 })
    aw2:handle_gesture("touch", gpos(10, 10))
    cw2.width = 9
    aw2:handle_gesture("pan", gpos(40, 40))
    aw2:handle_gesture("pan_release", gpos(40, 40))
    aw2:flush_pending() -- S3
    check("width: đổi cỡ giữa nét → nét giữ width lúc DOWN (3)",
        Pagestore.getStrokes(cw2.store, 1)[1].width == 3)
    -- get_width nil → fallback 3
    local aw3, cw3 = new_adapter({ state = { writing = true, button_visible = false, tool = "pen" } })
    aw3:handle_gesture("touch", gpos(10, 10))
    aw3:handle_gesture("pan", gpos(40, 40))
    aw3:handle_gesture("pan_release", gpos(40, 40))
    aw3:flush_pending() -- S3
    check("width: get_width nil → fallback 3", Pagestore.getStrokes(cw3.store, 1)[1].width == 3)
    -- stylus width
    local aw4, cw4 = new_adapter({ state = { writing = true, button_visible = false, tool = "pen" }, width = 5 })
    aw4:handle_slot({ slot = 0, id = 1, tool = 1, x = 10, y = 10 })
    aw4:handle_slot({ slot = 0, id = 1, tool = 1, x = 40, y = 40 })
    aw4:handle_slot({ slot = 0, id = -1, tool = 1, x = 40, y = 40 })
    check("width: stylus DOWN lấy get_width=5", Pagestore.getStrokes(cw4.store, 1)[1].width == 5)

    -- cụm nút: nút tẩy + ô cỡ (DOWN-only, cả ngón)
    local ac, cc = new_adapter({ state = { writing = true, button_visible = true, tool = "pen" } })
    check("cluster: touch nút tẩy → toggle_eraser 1 lần, không toggle_writing",
        ac:handle_gesture("touch", gpos(910, 280)) == true
        and #cc.eraser_toggles == 1 and #cc.toggles == 0)
    ac:handle_gesture("pan", gpos(915, 285))
    check("cluster: pan trong nút tẩy KHÔNG lặp action", #cc.eraser_toggles == 1)
    ac:handle_gesture("pan_release", gpos(915, 285))
    ac:handle_gesture("touch", gpos(910, 280))
    check("cluster: release xong → contact mới action lại", #cc.eraser_toggles == 2)
    ac:handle_gesture("pan_release", gpos(910, 280))
    check("cluster: touch ô cỡ 1 → pick_size(1) 1 lần",
        ac:handle_gesture("touch", gpos(670, 220)) == true and #cc.sizes == 1 and cc.sizes[1] == 1)
    ac:handle_gesture("pan", gpos(680, 225))
    check("cluster: pan trong ô KHÔNG lặp pick_size", #cc.sizes == 1)
    ac:handle_gesture("pan_release", gpos(680, 225))
    ac:handle_gesture("touch", gpos(860, 220))
    check("cluster: ô cỡ 5 → pick_size(5)", cc.sizes[2] == 5)
    ac:handle_gesture("pan_release", gpos(860, 220))
    -- tắt viết: nút tẩy/ô cỡ không hiện → chạm vùng đó = đọc bình thường (false)
    local ac2, cc2 = new_adapter({ state = { writing = false, button_visible = true, tool = "pen" } })
    check("cluster: TẮT viết → vùng nút tẩy không hit (false)",
        ac2:handle_gesture("touch", gpos(910, 280)) == false and #cc2.eraser_toggles == 0)
    check("cluster: TẮT viết → vùng ô cỡ không hit (false)",
        ac2:handle_gesture("touch", gpos(670, 220)) == false and #cc2.sizes == 0)
    check("cluster: TẮT viết → nút bút vẫn toggle (công tắc tổng)",
        ac2:handle_gesture("touch", gpos(910, 210)) == true and #cc2.toggles == 1)
    -- stylus trên nút tẩy + ô cỡ
    local as, cs = new_adapter({ state = { writing = true, button_visible = true, tool = "pen" } })
    check("cluster stylus: bút xuống nút tẩy → toggle_eraser 1 lần",
        as:handle_slot({ slot = 0, id = 50, tool = 1, x = 910, y = 280 }) == true
        and #cs.eraser_toggles == 1)
    as:handle_slot({ slot = 0, id = 50, tool = 1, x = 915, y = 285 })
    check("cluster stylus: move không lặp", #cs.eraser_toggles == 1)
    as:handle_slot({ slot = 0, id = -1, tool = 1, x = 915, y = 285 })
    as:handle_slot({ slot = 0, id = 51, tool = 1, x = 670, y = 220 })
    check("cluster stylus: bút xuống ô cỡ → pick_size(1)", #cs.sizes == 1 and cs.sizes[1] == 1)
    as:handle_slot({ slot = 0, id = -1, tool = 1, x = 670, y = 220 })

    -- P2c: chip thu gọn → toggle_bar DOWN-only (cả 2 kênh)
    local acp, ccp = new_adapter({ state = { writing = true, button_visible = true, tool = "pen", bar_expanded = false } })
    check("chip P2c: touch chip → toggle_bar 1 lần, không pick_size",
        acp:handle_gesture("touch", gpos(860, 220)) == true
        and #ccp.bar_toggles == 1 and #ccp.sizes == 0)
    acp:handle_gesture("pan", gpos(865, 225))
    check("chip P2c: pan trong chip KHÔNG lặp", #ccp.bar_toggles == 1)
    acp:handle_gesture("pan_release", gpos(865, 225))
    acp:handle_gesture("touch", gpos(860, 220))
    check("chip P2c: release xong → contact mới toggle lại", #ccp.bar_toggles == 2)
    acp:handle_gesture("pan_release", gpos(860, 220))
    local acp2, ccp2 = new_adapter({ state = { writing = true, button_visible = true, tool = "pen", bar_expanded = false } })
    check("chip P2c stylus: bút xuống chip → toggle_bar 1 lần",
        acp2:handle_slot({ slot = 0, id = 60, tool = 1, x = 860, y = 220 }) == true
        and #ccp2.bar_toggles == 1)
    acp2:handle_slot({ slot = 0, id = 60, tool = 1, x = 865, y = 225 })
    check("chip P2c stylus: move không lặp", #ccp2.bar_toggles == 1)
    acp2:handle_slot({ slot = 0, id = -1, tool = 1, x = 865, y = 225 })
    local acp3, ccp3 = new_adapter({ state = { writing = true, button_visible = true, tool = "pen", bar_expanded = true } })
    acp3:handle_gesture("touch", gpos(860, 220))
    check("P2c: mở rộng → ô 5 vẫn pick_size(5), không toggle_bar",
        #ccp3.sizes == 1 and ccp3.sizes[1] == 5 and #ccp3.bar_toggles == 0)
    acp3:handle_gesture("pan_release", gpos(860, 220))

    -- chế độ tẩy NGÓN
    local ae, ce = new_adapter({ state = { writing = true, button_visible = true, tool = "eraser" },
        radius = 12, erase_ret = 2 })
    ae:enable()
    check("tẩy ngón: touch → erase_at (radius chốt DOWN=12), không nét",
        ae:handle_gesture("touch", gpos(100, 100)) == true
        and #ce.erase_calls == 1 and ce.erase_calls[1].r == 12
        and #ae:active_strokes() == 0)
    ae:handle_gesture("pan", gpos(120, 110))
    ae:handle_gesture("pan", gpos(140, 130))
    check("tẩy ngón: pan → thêm erase_at, vẫn không nét",
        #ce.erase_calls == 3 and #ae:active_strokes() == 0
        and Pagestore.getStrokes(ce.store, 1) == nil)
    check("tẩy ngón: chưa nhấc → chưa on_erase_end", #ce.erase_ends == 0)
    ae:handle_gesture("pan_release", gpos(140, 130))
    check("tẩy ngón: release → on_erase_end MỘT lần, count cộng dồn (2×3=6)",
        #ce.erase_ends == 1 and ce.erase_ends[1] == 6)
    -- đổi radius giữa contact → giữ radius lúc DOWN
    local ae2, ce2 = new_adapter({ state = { writing = true, button_visible = false, tool = "eraser" }, radius = 8 })
    ae2:handle_gesture("touch", gpos(10, 10))
    ce2.radius = 30
    ae2:handle_gesture("pan", gpos(30, 30))
    check("tẩy ngón: đổi cỡ giữa contact → giữ radius DOWN (8)", ce2.erase_calls[2].r == 8)
    ae2:handle_gesture("pan_release", gpos(30, 30))
    -- tap 1 điểm trong mode tẩy vẫn xoá (erase_at DOWN) + end
    local ae3, ce3 = new_adapter({ state = { writing = true, button_visible = false, tool = "eraser" }, erase_ret = 1 })
    ae3:handle_gesture("touch", gpos(50, 50))
    ae3:handle_gesture("tap", gpos(50, 50))
    check("tẩy ngón: tap → erase 1 frame + end count 1",
        #ce3.erase_calls == 1 and #ce3.erase_ends == 1 and ce3.erase_ends[1] == 1)
    -- page_changed giữa xoá → end contact
    local ae4, ce4 = new_adapter({ state = { writing = true, button_visible = false, tool = "eraser" }, erase_ret = 1 })
    ae4:handle_gesture("touch", gpos(10, 10))
    ae4:page_changed()
    check("tẩy ngón: page_changed → on_erase_end + sạch contact",
        #ce4.erase_ends == 1 and ae4._erase_touch == nil)
    -- disable giữa xoá → end
    local ae5, ce5 = new_adapter({ state = { writing = true, button_visible = false, tool = "eraser" }, erase_ret = 1 })
    ae5:enable()
    ae5:handle_gesture("touch", gpos(10, 10))
    ae5:disable()
    check("tẩy ngón: disable → on_erase_end", #ce5.erase_ends == 1)

    -- chế độ tẩy BÚT + ngòi tẩy vật lý
    local pen_slot = function(id, x, y, tool)
        return { slot = 0, id = id, tool = tool or 1, x = x, y = y }
    end
    local ab, cb = new_adapter({ state = { writing = true, button_visible = false, tool = "eraser" },
        radius = 15, erase_ret = 1 })
    check("tẩy bút: mode eraser + ngòi BÚT → vẫn xoá (mode dominates)",
        ab:handle_slot(pen_slot(1, 100, 100)) == true and #cb.erase_calls == 1
        and cb.erase_calls[1].r == 15 and #ab:active_strokes() == 0)
    ab:handle_slot(pen_slot(1, 120, 110))
    ab:handle_slot({ slot = 0, id = -1, tool = 1, x = 120, y = 110 })
    check("tẩy bút: up → on_erase_end count 2", #cb.erase_ends == 1 and cb.erase_ends[1] == 2)
    -- ngòi tẩy vật lý trong mode BÚT → xoá
    local ab2, cb2 = new_adapter({ state = { writing = true, button_visible = false, tool = "pen" }, erase_ret = 1 })
    check("ngòi tẩy vật lý: mode bút vẫn xoá",
        ab2:handle_slot(pen_slot(2, 50, 50, 2)) == true and #cb2.erase_calls == 1
        and #ab2:active_strokes() == 0)
    ab2:handle_slot({ slot = 0, id = -1, tool = 2, x = 50, y = 50 })
    check("ngòi tẩy vật lý: up → end", #cb2.erase_ends == 1)
    -- ngòi tẩy khi TẮT viết → false (không xoá, đọc bình thường)
    local ab3, cb3 = new_adapter({ state = { writing = false, button_visible = false, tool = "pen" } })
    check("ngòi tẩy vật lý: TẮT viết → false, không xoá",
        ab3:handle_slot(pen_slot(3, 50, 50, 2)) == false and #cb3.erase_calls == 0)
    -- id đổi giữa chừng khi đang xoá → end contact cũ + contact mới
    local ab4, cb4 = new_adapter({ state = { writing = true, button_visible = false, tool = "eraser" }, erase_ret = 1 })
    ab4:handle_slot(pen_slot(4, 10, 10, 2))
    ab4:handle_slot(pen_slot(5, 20, 20, 2)) -- id mới không up
    check("tẩy bút: id đổi → end contact cũ (count 1) + contact mới",
        #cb4.erase_ends == 1 and cb4.erase_ends[1] == 1 and #cb4.erase_calls == 2)
    ab4:handle_slot({ slot = 0, id = -1, tool = 2, x = 20, y = 20 })
    check("tẩy bút: up contact mới → end lần 2", #cb4.erase_ends == 2)

    -- fail-open: erase_at lỗi → không crash, vẫn nuốt, end count 0
    local af, cf = new_adapter({ state = { writing = true, button_visible = false, tool = "eraser" }, erase_error = true })
    local okf = pcall(af.handle_gesture, af, "touch", gpos(10, 10))
    check("tẩy fail-open: erase_at lỗi → handle_gesture không ném", okf == true)
    af:handle_gesture("pan_release", gpos(10, 10))
    check("tẩy fail-open: release vẫn end (count 0)", #cf.erase_ends == 1 and cf.erase_ends[1] == 0)
end

--------------------------------------------------------------------------------
-- 5. viewlayer.lua — cụm nút + thanh cỡ, trang, nét
--------------------------------------------------------------------------------

do
    local dims = { w = 1000, h = 600 }
    local c = Viewlayer.cluster_rects(dims)
    -- pen: x=1000-56-4=940; group_h=2*56+8=120; pen_y=floor((600-120)/2)=240
    check("cluster: nút bút 56px mép phải, vị trí ổn định",
        c and c.pen.w == 56 and c.pen.h == 56 and c.pen.x == 940 and c.pen.y == 240,
        c and (c.pen.x .. "," .. c.pen.y))
    check("cluster: nút tẩy dưới bút, cùng cột, không chồng",
        c.erase.x == 940 and c.erase.y == 304 and c.erase.y >= c.pen.y + c.pen.h)
    check("cluster: chưa viết → không thanh", c.bar == nil)
    local cw = Viewlayer.cluster_rects(dims, nil, true)
    check("cluster: đang viết → thanh 5 ô", cw.bar and #cw.bar == 5)
    -- bar: total=5*44+4*4=236; bx=940-8-236=696; by=240+floor((56-44)/2)=246
    check("cluster: thanh nép trái nút, trong màn hình",
        cw.bar[1].x == 696 and cw.bar[1].y == 246 and cw.bar[5].x == 888
        and cw.bar[5].x + 44 < 940)
    local no_overlap = true
    for i = 1, 4 do
        if cw.bar[i].x + 44 > cw.bar[i + 1].x then no_overlap = false end
    end
    check("cluster: 5 ô không chồng", no_overlap)
    check("cluster: không có dims (host không Device) → nil", Viewlayer.cluster_rects() == nil)

    -- P2c: thanh thu gọn 1 ô chip
    local ccol = Viewlayer.cluster_rects(dims, nil, true, false)
    check("cluster P2c: thu gọn → 1 ô chip sát trái nút",
        ccol.bar and #ccol.bar == 1 and ccol.bar[1].x == 888 and ccol.bar[1].y == 246
        and ccol.bar[1].w == 44)
    check("cluster P2c: chip = vị trí ô phải nhất thanh mở",
        ccol.bar[1].x == cw.bar[5].x and ccol.bar[1].y == cw.bar[5].y)
    check("cluster P2c: tắt viết → không thanh dù expanded=false",
        Viewlayer.cluster_rects(dims, nil, false, false).bar == nil)
    check("hit_ui P2c: chip → 'bar'", Viewlayer.hit_ui(900, 260, dims, nil, true, false) == "bar")
    check("hit_ui P2c: vùng ô cũ giữa thanh khi thu gọn → nil",
        Viewlayer.hit_ui(700, 250, dims, nil, true, false) == nil)
    check("hit_ui P2c: mở rộng lại → 'size',5 như cũ",
        (function()
            local k, i = Viewlayer.hit_ui(890, 250, dims, nil, true, true)
            return k == "size" and i == 5
        end)())
    -- scaling glyph (kể cả giá trị lẻ spin)
    check("pen_dot_d: preset 1→4, 9→30", Viewlayer.pen_dot_d(1) == 4 and Viewlayer.pen_dot_d(9) == 30)
    check("pen_dot_d: giá trị lẻ 4 → giữa khoảng", Viewlayer.pen_dot_d(4) == 14)
    check("pen_dot_d: clamp ngoài khoảng", Viewlayer.pen_dot_d(0) == 4 and Viewlayer.pen_dot_d(99) == 30)
    check("eraser_rr: preset 5→4, 30→17", Viewlayer.eraser_rr(5) == 4 and Viewlayer.eraser_rr(30) == 17)
    check("eraser_rr: clamp ngoài khoảng", Viewlayer.eraser_rr(1) == 3 and Viewlayer.eraser_rr(99) == 17)

    -- hit_ui
    check("hit_ui: nút bút", Viewlayer.hit_ui(950, 250, dims) == "pen")
    check("hit_ui: nút tẩy CHỈ khi viết",
        Viewlayer.hit_ui(950, 310, dims, nil, true) == "erase"
        and Viewlayer.hit_ui(950, 310, dims, nil, false) == nil)
    local k1, i1 = Viewlayer.hit_ui(700, 250, dims, nil, true)
    check("hit_ui: ô cỡ 1", k1 == "size" and i1 == 1)
    local k5, i5 = Viewlayer.hit_ui(890, 250, dims, nil, true)
    check("hit_ui: ô cỡ 5", k5 == "size" and i5 == 5)
    check("hit_ui: ô cỡ CHỈ khi viết", Viewlayer.hit_ui(700, 250, dims, nil, false) == nil)
    check("hit_ui: boundary trái/trên inclusive, phải/dưới exclusive",
        Viewlayer.hit_ui(940, 240, dims) == "pen"
        and Viewlayer.hit_ui(939, 250, dims) == nil
        and Viewlayer.hit_ui(996, 250, dims) == nil
        and Viewlayer.hit_ui(950, 296, dims) == nil)
    check("hit_ui: ngoài cụm → nil", Viewlayer.hit_ui(500, 300, dims) == nil)
    check("hit_ui: không dims → nil", Viewlayer.hit_ui(1, 1) == nil)

    -- selected_cell / circle_points
    check("selected_cell: khớp chính xác", Viewlayer.selected_cell({ 1, 3, 5, 7, 9 }, 5) == 3)
    check("selected_cell: giá trị lẻ → nil", Viewlayer.selected_cell({ 1, 3, 5, 7, 9 }, 4) == nil)
    check("selected_cell: junk → nil", Viewlayer.selected_cell(nil, 3) == nil
        and Viewlayer.selected_cell({ 1 }, "x") == nil)
    local cp = Viewlayer.circle_points(100, 100, 10, 16)
    check("circle_points: 17 điểm khép kín",
        #cp == 17 and cp[1].x == cp[17].x and cp[1].y == cp[17].y)
    local in_bounds = true
    for _, p in ipairs(cp) do
        if math.abs(p.x - 100) > 11 or math.abs(p.y - 100) > 11 then in_bounds = false end
    end
    check("circle_points: trong bbox bán kính", in_bounds)

    local vp = { ui = { paging = true }, state = { page = 3 },
        getCurrentPageList = function() return { 3, 4 } end }
    check("trang: paging → getCurrentPageList",
        #Viewlayer.current_pages(vp) == 2 and Viewlayer.current_pages(vp)[1] == 3)
    local vr = { ui = { paging = false,
        document = { getCurrentPage = function() return 7 end } } }
    check("trang: reflow → document:getCurrentPage",
        #Viewlayer.current_pages(vr) == 1 and Viewlayer.current_pages(vr)[1] == 7)
    check("trang: không có view → {}", #Viewlayer.current_pages(nil) == 0)
    local vstate = { ui = { paging = true }, state = { page = 5 } }
    check("trang: fallback state.page", Viewlayer.current_pages(vstate)[1] == 5)

    -- stroke_points_screen: bỏ điểm ngoài khung, không crash junk
    local vclip = { pageToScreenTransform = function(_, page, rect)
        if rect.x < 0 then return nil end
        return { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
    end }
    local pts = Viewlayer.stroke_points_screen(vclip, 1,
        { points = { { x = -5, y = 0 }, { x = 10, y = 10 } } })
    check("vẽ: bỏ điểm transform = nil", #pts == 1 and pts[1].x == 10)
    check("vẽ: junk stroke → {}", #Viewlayer.stroke_points_screen(vclip, 1, { points = "x" }) == 0
        and #Viewlayer.stroke_points_screen(nil, 1, nil) == 0)

    -- draw_segments với stub bb
    local rec = {}
    local bb = { paintRect = function(_, x, y, w, h, c)
        table.insert(rec, { x = x, y = y, w = w, h = h, c = c })
    end }
    Viewlayer.draw_segments(bb, { { x = 0, y = 0 } }, 3, 7)
    check("vẽ: 1 điểm → 1 ô", #rec == 1 and rec[1].w == 3 and rec[1].c == 7)
    rec = {}
    Viewlayer.draw_segments(bb, { { x = 0, y = 0 }, { x = 10, y = 0 } }, 3, 7)
    check("vẽ: đoạn 10px → ≥ 11 ô (nét liền)", #rec >= 11, #rec)
    rec = {}
    Viewlayer.draw_segments(bb, {}, 3, 7)
    check("vẽ: rỗng → không vẽ gì", #rec == 0)
end

--------------------------------------------------------------------------------
-- 4c. P3 — smoothing (rdp · catmull-rom · draw_stroke · cache · margin dirty)
--     Spec: HANDOVER-VIETTRANG-P3-SMOOTHING.md §2.4 · ref: ref-smoothing/ (20 PASS)
--------------------------------------------------------------------------------

do
    local Smoothing = require("smoothing")

    -- ===== RDP =====
    local line = {}
    for i = 0, 100 do line[#line + 1] = { x = i * 3, y = 7 } end
    local r = Smoothing.rdp(line, 1)
    check("P3rdp: thẳng 101 điểm → 2", #r == 2, #r)

    local jitter = {}
    for i = 0, 200 do jitter[#jitter + 1] = { x = i * 2, y = (i % 2 == 0) and 1 or -1 } end
    check("P3rdp: ε=1 KHÔNG khử jitter ±1 xen kẽ (bài học chọn ε=2)",
        #Smoothing.rdp(jitter, 1) > 100, #Smoothing.rdp(jitter, 1))
    r = Smoothing.rdp(jitter, 2)
    check("P3rdp: jitter ±1 ε=2 → gom ≤4", #r <= 4, #r)

    math.randomseed(7)
    local jit2 = {}
    for i = 0, 300 do jit2[#jit2 + 1] = { x = i * 2, y = (math.random() * 2 - 1) } end
    check("P3rdp: jitter random ±1 ε=2 → gom ≤6", #Smoothing.rdp(jit2, 2) <= 6,
        #Smoothing.rdp(jit2, 2))

    local hook = { { x = 0, y = 0 }, { x = 40, y = 0 }, { x = 40, y = 5 }, { x = 80, y = 5 } }
    check("P3rdp: hook thật 5px GIỮ ở ε=2 (≥3 đỉnh)", #Smoothing.rdp(hook, 2) >= 3,
        #Smoothing.rdp(hook, 2))

    local corner = {}
    for i = 0, 50 do corner[#corner + 1] = { x = i, y = 0 } end      -- y=0, x=0..50
    for i = 1, 50 do corner[#corner + 1] = { x = 50, y = i } end      -- x=50, y=1..50 (góc L thật tại (50,0))
    r = Smoothing.rdp(corner, 1)
    local has_corner = false
    for _, p in ipairs(r) do if p.x == 50 and p.y == 0 then has_corner = true end end
    check("P3rdp: góc L giữ đỉnh thật (50,0) + endpoint", has_corner
        and r[1].x == 0 and r[1].y == 0 and r[#r].x == 50 and r[#r].y == 50
        and #r == 3, #r)

    check("P3rdp: 0/1/2 điểm + ε=0 giữ nguyên",
        #Smoothing.rdp({}, 1) == 0 and #Smoothing.rdp({ { x = 1, y = 2 } }, 1) == 1
        and #Smoothing.rdp({ { x = 1, y = 2 }, { x = 9, y = 9 } }, 0) == 2)

    local big = {}
    for i = 1, 5000 do big[i] = { x = i * 0.7, y = math.sin(i / 9) * 40 + (i % 3) - 1 } end
    local ok_big, rb = pcall(Smoothing.rdp, big, 1)
    check("P3rdp: 5000 điểm iterative — không tràn stack",
        ok_big and type(rb) == "table" and #rb >= 2 and #rb <= 5000,
        ok_big and #rb or tostring(rb))

    -- ===== Catmull-Rom =====
    local shape = { { x = 0, y = 0 }, { x = 30, y = 10 }, { x = 55, y = -20 },
                    { x = 90, y = 5 }, { x = 120, y = 40 } }
    local path = Smoothing.catmull_rom(shape, 10)
    local max_err = 0
    for _, p in ipairs(shape) do
        local best = math.huge
        for _, q in ipairs(path) do
            local d = math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2)
            if d < best then best = d end
        end
        if best > max_err then max_err = best end
    end
    check("P3cr: ĐI QUA mọi điểm gốc (sai số < 1e-6)", max_err < 1e-6, max_err)
    check("P3cr: 2 điểm → 2; 0/1 điểm không crash",
        #Smoothing.catmull_rom({ { x = 0, y = 0 }, { x = 10, y = 10 } }, 10) == 2
        and #Smoothing.catmull_rom({}, 10) == 0
        and #Smoothing.catmull_rom({ { x = 5, y = 5 } }, 10) == 1)

    local dup = { { x = 0, y = 0 }, { x = 0, y = 0 }, { x = 10, y = 0 },
                  { x = 10, y = 0 }, { x = 20, y = 5 } }
    local ok_dup, pd = pcall(Smoothing.catmull_rom, dup, 10)
    local finite = false
    if ok_dup and type(pd) == "table" and #pd > 2 then
        finite = true
        for _, p in ipairs(pd) do
            if p.x ~= p.x or p.y ~= p.y or math.abs(p.x) == math.huge then finite = false end
        end
    end
    check("P3cr: điểm trùng → fallback tuyến tính, không NaN", ok_dup and finite)

    check("P3cr: subdivision clamp (200px → ≤21 điểm)",
        #Smoothing.catmull_rom({ { x = 0, y = 0 }, { x = 100, y = 0 },
                                { x = 200, y = 0 } }, 10) <= 21)

    -- centripetal không tự cắt trong đoạn (zigzag adversarial 5/20/60px)
    local function seg_x(p1, p2, p3, p4)
        local function cr(o, a, b)
            return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        end
        local d1, d2 = cr(p3, p4, p1), cr(p3, p4, p2)
        local d3, d4 = cr(p1, p2, p3), cr(p1, p2, p4)
        return ((d1 > 0 and d2 < 0) or (d1 < 0 and d2 > 0))
           and ((d3 > 0 and d4 < 0) or (d3 < 0 and d4 > 0))
    end
    local selfx = false
    for _, amp in ipairs({ 5, 20, 60 }) do
        local zz = {}
        for i = 0, 12 do zz[#zz + 1] = { x = i * 15, y = (i % 2 == 0) and amp or -amp } end
        local P = { zz[1] }
        for i = 1, #zz do P[#P + 1] = zz[i] end
        P[#P + 1] = zz[#zz]
        for i = 1, #zz - 1 do
            local sp = Smoothing.catmull_rom({ P[i], P[i + 1], P[i + 2], P[i + 3] }, 10)
            for a = 1, #sp - 1 do
                for b = a + 2, #sp - 1 do
                    if seg_x(sp[a], sp[a + 1], sp[b], sp[b + 1]) then selfx = true end
                end
            end
        end
    end
    check("P3cr centripetal: không tự cắt trong đoạn (zigzag 5/20/60px)", not selfx)

    -- ===== draw_stroke / _render_smooth =====
    local rec = {}
    local bb = {
        paintRect = function(_, x, y, w, h, c) table.insert(rec, { "r", x, y, w, h, c }) end,
        paintCircle = function(_, x, y, r, c) table.insert(rec, { "c", x, y, r, c }) end,
    }
    Viewlayer.draw_stroke(bb, { { x = 0, y = 0 }, { x = 10, y = 0 } }, 5, 7)
    local ncircles, ints_ok, r_ok = 0, true, true
    for _, e in ipairs(rec) do
        if e[1] == "c" then
            ncircles = ncircles + 1
            if e[2] ~= math.floor(e[2]) or e[3] ~= math.floor(e[3]) then ints_ok = false end
            if e[4] ~= 2 then r_ok = false end -- w=5 → r=floor(5/2)=2 (e = {"c",x,y,r,c})
        end
    end
    check("P3draw: w=5 → paintCircle r=2 tại đỉnh (≥2: cap 2 đầu)", ncircles >= 2 and r_ok,
        ncircles)
    check("P3draw: tọa độ circle NGUYÊN (floor+0.5 — getPixelP cắt float)", ints_ok)

    rec = {}
    Viewlayer.draw_stroke(bb, { { x = 0, y = 0 }, { x = 10, y = 0 } }, 3, 7)
    local has_c3 = false
    for _, e in ipairs(rec) do if e[1] == "c" then has_c3 = true end end
    check("P3draw: w=3 (mặc định) → KHÔNG circle (r=1<2 — perf, cap 1px)", not has_c3)

    rec = {}
    Viewlayer.draw_stroke(bb, { { x = 0, y = 0 }, { x = 10, y = 0 } }, 1, 7)
    local has_c1 = false
    for _, e in ipairs(rec) do if e[1] == "c" then has_c1 = true end end
    check("P3draw: w=1 → KHÔNG circle (r=0 skip)", not has_c1)

    rec = {}
    Viewlayer.draw_stroke(bb, {}, 3, 7)
    Viewlayer.draw_stroke(bb, nil, 3, 7)
    Viewlayer.draw_stroke(bb, "junk", 3, 7)
    check("P3draw: pts rỗng/nil/junk → fail-open, không vẽ/không lỗi", #rec == 0)

    rec = {}
    Viewlayer.draw_stroke(bb, { { x = 5, y = 5 } }, 5, 7)
    local has_rect, has_c5 = false, false
    for _, e in ipairs(rec) do
        if e[1] == "r" then has_rect = true end
        if e[1] == "c" and e[4] == 2 then has_c5 = true end -- w=5 → r=2
    end
    check("P3draw: 1 điểm → stamp ô vuông (đòn giống cũ) + circle r=2",
        has_rect and has_c5)

    -- ===== H1: live == committed (call-log giống hệt) =====
    local pts_live = {}
    for i = 0, 30 do pts_live[i + 1] = { x = i * 3, y = (i % 2 == 0) and 1 or -1 } end
    local function render_log(points, w)
        local log = {}
        local bb2 = {
            paintRect = function(_, x, y, ww, hh, c) table.insert(log, { x, y, ww, hh, c }) end,
            paintCircle = function(_, x, y, rr, c) table.insert(log, { "C", x, y, rr, c }) end,
        }
        Viewlayer.draw_stroke(bb2, points, w, 7)
        return log
    end
    local function logs_equal(a, b)
        if #a ~= #b then return false end
        for i = 1, #a do
            for k = 1, 6 do
                if a[i][k] ~= b[i][k] then return false end
            end
        end
        return true
    end
    local log1 = render_log(pts_live, 3)
    local log2 = render_log(pts_live, 3)
    check("P3H1: cùng points → 2 lần draw_stroke call-log GIỐNG HỆT",
        #log1 > 0 and logs_equal(log1, log2), #log1)

    -- H1 qua _paint_stroke (đường live = đường commit): 2 lần render + cache hit
    local vfake = { state = { zoom = 1 },
        pageToScreenTransform = function(_, _, rect) return { x = rect.x, y = rect.y } end }
    local stroke1 = { points = pts_live, width = 3 }
    local layer = Viewlayer.new({
        get_state = function() return { writing = true, button_visible = false } end,
    })
    local function paint_log_of(stroke, view)
        local log = {}
        local bb2 = {
            paintRect = function(_, x, y, w2, h2, c) table.insert(log, { x, y, w2, h2, c }) end,
            paintCircle = function(_, x, y, r, c) table.insert(log, { "C", x, y, r, c }) end,
        }
        layer:_paint_stroke(bb2, view, 1, stroke, 0, 0, { COLOR_BLACK = 0 })
        return log
    end
    local log3 = paint_log_of(stroke1, vfake)
    local log4 = paint_log_of(stroke1, vfake) -- lần 2 = cache hit
    check("P3H1: _paint_stroke 2 lần (cache hit) giống hệt", #log3 > 0 and logs_equal(log3, log4),
        #log3)
    check("P3cache: _smooth_cache tạo trên stroke, key đủ trường",
        type(stroke1._smooth_cache) == "table"
        and stroke1._smooth_cache.key == "31:1:0:0", stroke1._smooth_cache and stroke1._smooth_cache.key)

    local vfake2 = { state = { zoom = 2 },
        pageToScreenTransform = vfake.pageToScreenTransform }
    paint_log_of(stroke1, vfake2)
    check("P3cache: đổi zoom → key mới (tính lại)",
        stroke1._smooth_cache.key == "31:2:0:0", stroke1._smooth_cache.key)
    paint_log_of(stroke1, { state = { zoom = 1 },
        pageToScreenTransform = vfake.pageToScreenTransform })
    check("P3cache: zoom về 1 → key lại khớp, cache re-hit",
        stroke1._smooth_cache.key == "31:1:0:0")

    -- HỢP ĐỒNG MỚI (chủ dự án duyệt 2026-11-16): LIVE = RAW — không smooth,
    -- không circle, không cache (phản hồi tức thì; settle khi commit).
    local st_active = { points = pts_live, width = 5 }
    local logA = {}
    local bbA = {
        paintRect = function(_, x, y, w2, h2, c) table.insert(logA, { x, y, w2, h2, c }) end,
        paintCircle = function(_, x, y, r, c) table.insert(logA, { "C", x, y, r, c }) end,
    }
    layer:_paint_stroke(bbA, vfake, 1, st_active, 0, 0, { COLOR_BLACK = 0 }, true)
    local circles_a = 0
    for _, e in ipairs(logA) do if e[1] == "c" then circles_a = circles_a + 1 end end
    check("P3live: nét ĐANG VẼ = RAW (0 circle, không cache, có stamp)",
        circles_a == 0 and st_active._smooth_cache == nil and #logA > 0, circles_a)
    -- và live phải GIỐNG draw_segments thô (không qua smoothing)
    local logB = {}
    local bbB = {
        paintRect = function(_, x, y, w2, h2, c) table.insert(logB, { x, y, w2, h2, c }) end,
        paintCircle = function() end,
    }
    Viewlayer.draw_segments(bbB, pts_live, 5, 0)
    check("P3live: render live y hệt draw_segments thô (bản cũ)",
        logs_equal(logA, logB), #logA .. " vs " .. #logB)

    -- ===== H2: nét CŨ (file P1) render mượt mà dữ liệu NGUYÊN XI =====
    local old_stroke = { points = {}, width = 3 }
    for i = 1, 40 do old_stroke.points[i] = { x = i * 5, y = 20 + ((i * 13) % 7) } end
    local snapshot = {}
    for i, p in ipairs(old_stroke.points) do snapshot[i] = { x = p.x, y = p.y } end
    paint_log_of(old_stroke, vfake)
    local pts_ok = #old_stroke.points == #snapshot
    if pts_ok then
        for i, p in ipairs(old_stroke.points) do
            if p.x ~= snapshot[i].x or p.y ~= snapshot[i].y then pts_ok = false end
        end
    end
    check("P3H2: render KHÔNG đổi stroke.points (nét cũ nguyên xi)", pts_ok)

    local storex = Pagestore.new()
    Pagestore.addStroke(storex, 1, old_stroke)
    local ser = Pagestore.serialize(storex, "doc-1")
    check("P3H2: _smooth_cache KHÔNG vào serialize (không vào JSON)",
        ser ~= nil and type(ser.pages) == "table" and type(ser.pages["1"]) == "table"
        and ser.pages["1"][1] ~= nil and ser.pages["1"][1]._smooth_cache == nil)

    local vj = {}
    for i = 0, 50 do vj[i + 1] = { x = i * 2, y = (i % 2 == 0) and 1 or -1 } end
    local simp_j = Smoothing.rdp(vj, 2)
    local pth_j = Smoothing.catmull_rom(simp_j, 10)
    check("P3H2: input jitter thẳng → RDP gom ≤4 (2-4 đỉnh), CR path ≥ vertices",
        #simp_j <= 4 and #pth_j >= #simp_j and #pth_j >= 2, #simp_j .. "/" .. #pth_j)

    -- ===== Margin dirty (inputadapter._dirty_points) =====
    local captured
    local dep = {
        on_dirty = function(_, rect) captured = rect end,
        get_state = function() return { writing = true, tool = "pen" } end,
        notify = function() end,
        log_err = function() end,
    }
    local ad = Inputadapter.new(dep)
    -- zigzag thưa: maxgap = √(70²+80²) ≈ 106.3 → m = ceil(1.5)+2+ceil(35.4) = 2+2+36 = 40
    local zg = { { x = 0, y = 0 }, { x = 70, y = 80 }, { x = 140, y = 0 },
                 { x = 210, y = 80 }, { x = 280, y = 0 } }
    ad:_dirty_points(zg, 1, 3)
    check("P3margin: zigzag thưa → margin có maxgap/3 (x=-40, w=360, h=160)",
        captured and captured.x == -40 and captured.y == -40
        and captured.w == 360 and captured.h == 160,
        captured and (captured.x .. "," .. captured.y .. "," .. captured.w .. "," .. captured.h))

    captured = nil
    ad:_dirty_points({ { x = 10, y = 10 } }, 1, 3) -- 1 điểm: maxgap=0 → m=2+2+0=4
    check("P3margin: 1 điểm (maxgap=0) → margin cũ 4 (x=6, w=8), không lỗi",
        captured and captured.x == 6 and captured.w == 8,
        captured and (captured.x .. "," .. captured.w))

    captured = nil
    local dense = { { x = 5, y = 5 }, { x = 6, y = 6 }, { x = 7, y = 5 }, { x = 8, y = 6 } }
    -- maxgap ≈ 1.414 → ceil(1.414/3) = 1 → m = 2+2+1 = 5 → x=0, w=13
    ad:_dirty_points(dense, 1, 3)
    check("P3margin: nét dày (gap ≤1.4) → margin +1 so cũ (x=0, w=13)",
        captured and captured.x == 0 and captured.w == 13,
        captured and (captured.x .. "," .. captured.w))

    captured = nil
    ad:_dirty_points(nil, 1, 3)
    ad:_dirty_points({}, 1, 3)
    check("P3margin: points nil/rỗng → bỏ qua, không lỗi", captured == nil)

    -- ===== H4: mép khung — drop TRƯỚC smooth (hành vi P1 giữ nguyên) =====
    local vclip2 = { state = { zoom = 1 },
        pageToScreenTransform = function(_, _, rect)
            if rect.x < 0 then return nil end
            return { x = rect.x, y = rect.y }
        end }
    local sclip = { points = { { x = -5, y = 0 }, { x = 10, y = 10 }, { x = 20, y = 0 } },
                    width = 3 }
    check("P3H4: stroke_points_screen giữ nguyên hành vi drop (2/3 điểm)",
        #Viewlayer.stroke_points_screen(vclip2, 1, sclip) == 2)
    local log5 = paint_log_of(sclip, vclip2)
    check("P3H4: stroke vượt mép render được, không crash (smooth sau drop)",
        #log5 > 0, #log5)

    -- ===== Perf budget + determinism =====
    local hand = {}
    for i = 1, 5000 do
        hand[i] = { x = i * 0.8, y = 200 + math.sin(i / 7) * 60 + math.sin(i / 3) * 8 }
    end
    local function stamps(p)
        local c = 0
        for i = 1, #p - 1 do
            local s = math.max(math.abs(p[i + 1].x - p[i].x), math.abs(p[i + 1].y - p[i].y))
            c = c + (s < 1 and 1 or math.floor(s)) + 1
        end
        return c + (#p > 0 and 1 or 0)
    end
    local raw_s = stamps(hand)
    local smp = Smoothing.rdp(hand, 2)
    local pth2 = Smoothing.catmull_rom(smp, 10)
    local sm_s = stamps(pth2)
    check("P3perf: 5000 điểm → stamps ≤ 1.5× thô + đỉnh (đo host 30866 vs 30950)",
        sm_s <= raw_s * 1.5 + #smp, sm_s .. " vs " .. raw_s)

    local t0 = os.clock()
    Smoothing.smooth(hand, 2, 10)
    local dt = os.clock() - t0
    check("P3perf: smooth 5000 điểm < 200ms host (đo ~40ms Lua5.1)", dt < 0.2, dt)

    local a1 = Smoothing.smooth(hand, 2, 10)
    local a2 = Smoothing.smooth(hand, 2, 10)
    local ident = #a1 == #a2
    if ident then
        for i = 1, #a1 do
            if a1[i].x ~= a2[i].x or a1[i].y ~= a2[i].y then ident = false end
        end
    end
    check("P3determinism: cùng input → output giống hệt (nền tảng live==committed)", ident)

    -- ===== Overshoot spline ≤ margin (random walk — subset experiment host 1203 case) =====
    math.randomseed(42)
    local viol = 0
    for _ = 1, 60 do
        local pts = { { x = 0, y = 0 } }
        local ang = math.random() * 2 * math.pi
        local n = math.random(6, 60)
        for i = 2, n do
            ang = ang + (math.random() - 0.5) * 2.8
            local step = 2 + math.random() * 78
            pts[i] = { x = pts[i - 1].x + math.cos(ang) * step,
                       y = pts[i - 1].y + math.sin(ang) * step }
        end
        local mg = 0
        for i = 1, #pts - 1 do
            local d = math.sqrt((pts[i + 1].x - pts[i].x) ^ 2
                + (pts[i + 1].y - pts[i].y) ^ 2)
            if d > mg then mg = d end
        end
        if mg > 0 then
            local pth3 = Smoothing.smooth(pts, 2, 10)
            local minx, miny, maxx, maxy = math.huge, math.huge, -math.huge, -math.huge
            for _, p in ipairs(pts) do
                if p.x < minx then minx = p.x end
                if p.x > maxx then maxx = p.x end
                if p.y < miny then miny = p.y end
                if p.y > maxy then maxy = p.y end
            end
            local cminx, cminy, cmaxx, cmaxy = math.huge, math.huge, -math.huge, -math.huge
            for _, p in ipairs(pth3) do
                if p.x < cminx then cminx = p.x end
                if p.x > cmaxx then cmaxx = p.x end
                if p.y < cminy then cminy = p.y end
                if p.y > cmaxy then cmaxy = p.y end
            end
            local over = math.max(0, minx - cminx, miny - cminy,
                cmaxx - maxx, cmaxy - maxy)
            if over > math.ceil(mg / 3) + 0.5 then viol = viol + 1 end
        end
    end
    check("P3margin: overshoot spline ≤ ceil(maxgap/3)+0.5 (60 random walk)",
        viol == 0, viol .. " vi phạm")
end

--------------------------------------------------------------------------------
-- 5. Q3 speed-taper — nét dày/mảnh theo TỐC ĐỘ BÚT (commit settle · live RAW)
--------------------------------------------------------------------------------

do
    local json = require("json")
    local Smoothing = require("smoothing")

    local function qlogs_equal(a, b)
        if #a ~= #b then return false end
        for i = 1, #a do
            for k = 1, 6 do
                if a[i][k] ~= b[i][k] then return false end
            end
        end
        return true
    end

    -- ===== 5a. taper math (thuần) =====
    check("Q3taper: sanitize_v hợp lệ giữ nguyên", Taper.sanitize_v(150) == 150)
    check("Q3taper: sanitize_v 0/Âm/NaN/inf/string → nil",
        Taper.sanitize_v(0) == nil and Taper.sanitize_v(-3) == nil
        and Taper.sanitize_v(0 / 0) == nil and Taper.sanitize_v(math.huge) == nil
        and Taper.sanitize_v("x") == nil)
    check("Q3taper: sanitize_p 0 HỢP LỆ (mảnh nhất) · clamp · NaN/string/nil → nil",
        Taper.sanitize_p(0) == 0 and Taper.sanitize_p(0.5) == 0.5
        and Taper.sanitize_p(-0.2) == 0 and Taper.sanitize_p(1.5) == 1
        and Taper.sanitize_p(0 / 0) == nil and Taper.sanitize_p("x") == nil
        and Taper.sanitize_p(nil) == nil)
    check("Q3taper: p_from_v chậm (≤1000) → 1 · nhanh (≥4000) → 0",
        Taper.p_from_v(100) == 1 and Taper.p_from_v(5000) == 0
        and Taper.p_from_v(nil) == nil)
    check("Q3taper: p_from_v giữa = 0.5 (v=2500) + đơn điệu giảm",
        math.abs(Taper.p_from_v(2500) - 0.5) < 1e-9
        and Taper.p_from_v(1500) > Taper.p_from_v(2500)
        and Taper.p_from_v(2500) > Taper.p_from_v(3500))
    check("Q3taper: mult nil→1 (đều) · 0→PMIN · 1→PMAX · 0.5→trung điểm",
        Taper.mult(nil) == 1
        and math.abs(Taper.mult(0) - Taper.PMIN) < 1e-9
        and math.abs(Taper.mult(1) - Taper.PMAX) < 1e-9
        and math.abs(Taper.mult(0.5) - (Taper.PMIN + Taper.PMAX) / 2) < 1e-9)
    check("Q3taper: mult NaN→1 · clamp ngoài [0,1]",
        Taper.mult(0 / 0) == 1
        and math.abs(Taper.mult(-1) - Taper.PMIN) < 1e-9
        and math.abs(Taper.mult(9) - Taper.PMAX) < 1e-9)

    -- ===== NẠNG LỰC (AMENDMENT Q-A=A): p ưu tiên hơn v =====
    local pv1 = { { x = 1, y = 1, p = 1, v = 5000 }, { x = 2, y = 2, p = 1, v = 5000 } }
    check("Q3luc: apply ưu tiên p (lực) — p=1 dù v=5000 nhanh → p_eff=1 (đậm)",
        Taper.apply(pv1) == true and pv1[1].p == 1 and pv1[2].p == 1)
    local pv0 = { { x = 1, y = 1, p = 0 }, { x = 2, y = 2, p = 0 } }
    Taper.apply(pv0)
    check("Q3luc: p=0 (nhẹ nhất) hợp lệ → p_eff=0 (mult=PMIN, không bị bỏ)",
        pv0[1].p == 0 and pv0[2].p == 0)
    check("Q3luc: max_mult theo p (p=1 →1.25 · không data →1)",
        math.abs(Taper.max_mult({ { x = 1, y = 1, p = 1 } }) - 1.25) < 1e-9
        and Taper.max_mult({ { x = 1, y = 1 } }) == 1)

    -- apply: không v → false, không đụng gì
    local no_v = { { x = 1, y = 1 }, { x = 2, y = 2 } }
    check("Q3apply: không có v → false + không gắn p",
        Taper.apply(no_v) == false and no_v[1].p == nil and no_v[2].p == nil)
    -- apply: v ở điểm 2 → carry điểm 1 (n=2 không smooth3 → đúng 1.0)
    local cv = { { x = 1, y = 1 }, { x = 2, y = 2, v = 100 } }
    check("Q3apply: carry điểm đầu (v=100 chậm → p=1 cả 2 điểm)",
        Taper.apply(cv) == true and cv[1].p == 1 and cv[2].p == 1)
    -- apply: NaN v bị sanitize → carry
    local nv = { { x = 1, y = 1, v = 200 }, { x = 2, y = 2, v = 0 / 0 } }
    Taper.apply(nv)
    check("Q3apply: v NaN → carry (p1==p2, mọi điểm đều có p)",
        nv[1].p ~= nil and nv[2].p == nv[1].p)
    -- smooth3: raw p=[1,1,0,0] (v=100→p1, v=5000→p0) → [1, 2/3, 1/3, 0]
    local sm = { { x = 0, y = 0, v = 100 }, { x = 1, y = 0, v = 100 },
                 { x = 2, y = 0, v = 5000 }, { x = 3, y = 0, v = 5000 } }
    Taper.apply(sm)
    check("Q3apply: smooth3 window=3 (1, 2/3, 1/3, 0) ±1e-6",
        math.abs(sm[1].p - 1) < 1e-6 and math.abs(sm[2].p - 2 / 3) < 1e-6
        and math.abs(sm[3].p - 1 / 3) < 1e-6 and math.abs(sm[4].p - 0) < 1e-6)
    check("Q3taper: max_mult không v → 1 · chậm → 1.25 · trộn → 1.25",
        Taper.max_mult({ { x = 1, y = 1 } }) == 1
        and math.abs(Taper.max_mult({ { x = 1, y = 1, v = 50 } }) - 1.25) < 1e-9
        and math.abs(Taper.max_mult({ { x = 1, y = 1, v = 2000 },
                                      { x = 2, y = 2, v = 50 } }) - 1.25) < 1e-9)
    check("Q3taper: max_mult nét TẤT CẢ nhanh → clamp ≥1 (an toàn, không thu hẹp reach)",
        Taper.max_mult({ { x = 1, y = 1, v = 2000 }, { x = 2, y = 2, v = 3000 } }) == 1)
    check("Q3taper: stroke_wmax = width×max_mult (không v → width)",
        Taper.stroke_wmax({ width = 4, points = { { x = 1, y = 1, v = 50 } } }) == 5
        and Taper.stroke_wmax({ width = 3, points = { { x = 1, y = 1 } } }) == 3
        and Taper.stroke_wmax({ points = { { x = 1, y = 1 } } }) == 3)

    -- ===== 5b. capture `v` từ slot (kênh stylus) =====
    local function pn(id, x, y, tv)
        return { slot = 0, id = id, tool = 1, x = x, y = y, timev = tv }
    end
    local ac, ctxc = new_adapter({ state = { writing = true, button_visible = false } })
    ac:enable()
    ac:handle_slot(pn(7, 100, 100, 1000000))          -- down (start) → prev reset
    ac:handle_slot(pn(7, 110, 100, 1050000))          -- 10px / 0.05s = 200 px/s
    ac:handle_slot(pn(7, 160, 100, 1100000))          -- 50px / 0.05s = 1000 px/s
    ac:handle_slot({ slot = 0, id = -1, tool = 1, x = 160, y = 100 })
    local stc = Pagestore.getStrokes(ctxc.store, 1)
    local pc = stc and stc[1] and stc[1].points
    check("Q3capture: down→move→up commit 3 điểm",
        pc ~= nil and #pc == 3 and #ctxc.commits == 1, pc and #pc)
    check("Q3capture: điểm 1 KHÔNG v · điểm 2 v≈200 · điểm 3 v≈1000",
        pc ~= nil and pc[1].v == nil
        and math.abs(pc[2].v - 200) < 0.01 and math.abs(pc[3].v - 1000) < 0.01,
        pc and tostring(pc[2].v) .. "/" .. tostring(pc[3].v))

    -- dt=0 → không v (render sẽ carry), điểm vẫn append
    local ad, ctxd = new_adapter({ state = { writing = true, button_visible = false } })
    ad:enable()
    ad:handle_slot(pn(8, 100, 100, 1000000))
    ad:handle_slot(pn(8, 130, 100, 1000000)) -- cùng timev
    local pd = Pagestore.getStrokes(ctxd.store, 1)
    -- (chưa up → còn ở active; kiểm qua active_strokes)
    local actd = ad:active_strokes()
    check("Q3capture: dt=0 → điểm mới KHÔNG v (vẫn append)",
        #actd == 1 and #actd[1].points == 2 and actd[1].points[2].v == nil)

    -- move bị filter (dist<2) → prev KHÔNG update → v span từ điểm append trước
    local af, ctxf = new_adapter({ state = { writing = true, button_visible = false } })
    af:enable()
    af:handle_slot(pn(9, 100, 100, 1000000))
    af:handle_slot(pn(9, 101, 100, 1010000)) -- dist 1px → filter
    af:handle_slot(pn(9, 130, 100, 1050000)) -- append: 30px/0.05s = 600 (không phải 29/0.04=725)
    local actf = af:active_strokes()
    check("Q3capture: prev không update khi filter (v≈600, không 725)",
        #actf == 1 and #actf[1].points == 2
        and math.abs(actf[1].points[2].v - 600) < 0.01,
        actf[1] and actf[1].points[2] and tostring(actf[1].points[2].v))

    -- kênh NGÓN (touch zones) → không có timev → không v (Q3 chỉ bút)
    local ag, ctxg = new_adapter({ state = { writing = true, button_visible = false } })
    ag:enable()
    ag:handle_gesture("touch", gpos(50, 50))
    ag:handle_gesture("pan", gpos(80, 60))
    local actg = ag:active_strokes()
    check("Q3capture: ngón tay (gesture) → KHÔNG v (ngoài phạm vi)",
        #actg == 1 and #actg[1].points >= 2 and actg[1].points[2].v == nil)

    -- capture LỰC từ slot.pressure (giả lập APK core mới — input_android phát pressure)
    local alp, ctxlp = new_adapter({ state = { writing = true, button_visible = false } })
    alp:enable()
    alp:handle_slot({ slot = 0, id = 3, tool = 1, x = 100, y = 100,
                      timev = 2000000, pressure = 0.7 })
    alp:handle_slot({ slot = 0, id = 3, tool = 1, x = 130, y = 100,
                      timev = 2050000, pressure = 0.2 })
    alp:handle_slot({ slot = 0, id = -1, tool = 1, x = 130, y = 100 })
    local stlp = Pagestore.getStrokes(ctxlp.store, 1)
    local plp = stlp and stlp[1] and stlp[1].points
    check("Q3luc: slot.pressure → point.p (điểm1=0.7 down · điểm2=0.2 move)",
        plp ~= nil and #plp == 2 and plp[1].p == 0.7 and plp[2].p == 0.2,
        plp and tostring(plp[1].p) .. "/" .. tostring(plp[2].p))
    -- p=0 PHẢI lưu được (0 truthy trong Lua — sanitize_p(0)=0)
    local azp, ctxzp = new_adapter({ state = { writing = true, button_visible = false } })
    azp:handle_slot({ slot = 0, id = 4, tool = 1, x = 50, y = 50,
                      timev = 3000000, pressure = 0 })
    local actzp = azp:active_strokes()
    check("Q3luc: pressure=0 lưu p=0 (0 là giá trị hợp lệ, không mất)",
        #actzp == 1 and actzp[1].points[1].p == 0,
        actzp[1] and tostring(actzp[1].points[1].p))

    -- ===== 5c. dữ liệu: validate + round-trip =====
    local sv = Pagestore.new()
    Pagestore.addStroke(sv, 1, { id = "q3", page = 1, color = 0, width = 4,
                                 points = { { x = 1, y = 1 }, { x = 5, y = 1, v = 200 } } })
    local enc = json.encode(Pagestore.serialize(sv, "doc-q3"))
    check("Q3data: serialize ĐƯA v vào JSON (đúng chủ đích — points theo reference)",
        type(enc) == "string" and enc:find('"v"') ~= nil)
    local dec = json.decode(enc)
    check("Q3data: validate file có v → ok", Pagestore.validate(dec) == true)
    local back = Pagestore.fromTable(dec)
    check("Q3data: round-trip giữ nguyên v", back.pages[1][1].points[2].v == 200)
    local bad = { version = 1, document_id = "x",
        pages = { ["1"] = { { page = 1, width = 3,
                             points = { { x = 1, y = 1, v = "fast" } } } } } }
    local okb, errb = Pagestore.validate(bad)
    check("Q3data: v không phải number → bad_point (chặn ghi đè)",
        okb == false and errb == "bad_point", errb)
    local oldf = { version = 1,
        pages = { ["1"] = { { page = 1, width = 3, points = { { x = 1, y = 1 } } } } } }
    check("Q3data: file CŨ (không v) vẫn validate ok — backward compat",
        Pagestore.validate(oldf) == true)
    -- round-trip p (lực)
    local sp2 = Pagestore.new()
    Pagestore.addStroke(sp2, 1, { id = "q3p", page = 1, width = 4,
        points = { { x = 1, y = 1, p = 0.7 }, { x = 5, y = 1, p = 0.2 } } })
    local enc2 = json.encode(Pagestore.serialize(sp2, "doc-q3p"))
    local dec2 = json.decode(enc2)
    check("Q3data: round-trip p (lực) nguyên vẹn + validate ok",
        Pagestore.validate(dec2) == true
        and Pagestore.fromTable(dec2).pages[1][1].points[1].p == 0.7)
    local badp = { version = 1, document_id = "x",
        pages = { ["1"] = { { page = 1, width = 3,
                             points = { { x = 1, y = 1, p = "hard" } } } } } }
    local okp, errp = Pagestore.validate(badp)
    check("Q3data: p không phải number → bad_point (chặn ghi đè)",
        okp == false and errp == "bad_point", errp)

    -- ===== 5d. render: tapered khi commit · LIVE vẫn RAW (Q-B(i)) =====
    local qview = { state = { zoom = 1 },
        pageToScreenTransform = function(_, _, rect)
            return { x = rect.x, y = rect.y }
        end }
    local qlayer = Viewlayer.new({
        get_state = function() return { writing = true, button_visible = false } end,
    })
    local function qpaint(stroke, active)
        local log = {}
        local bb = {
            paintRect = function(_, x, y, w2, h2, c)
                table.insert(log, { x, y, w2, h2, c })
            end,
            paintCircle = function(_, x, y, r, c)
                table.insert(log, { "C", x, y, r, c })
            end,
        }
        qlayer:_paint_stroke(bb, qview, 1, stroke, 0, 0, { COLOR_BLACK = 0 }, active)
        return log
    end
    local function widths_of(log)
        local seen, n = {}, 0
        for _, e in ipairs(log) do
            if e[1] ~= "C" then
                if not seen[e[3]] then seen[e[3]] = true n = n + 1 end
            end
        end
        return n
    end

    local ts = { width = 8, points = { { x = 0, y = 0, v = 100 },
                                       { x = 40, y = 0, v = 100 },
                                       { x = 80, y = 0, v = 5000 } } }
    local tlog1 = qpaint(ts)
    check("Q3render: nét có v → width ĐA DẠNG (slow 10× vs fast ~3×)",
        #tlog1 > 0 and widths_of(tlog1) >= 2, widths_of(tlog1))
    check("Q3render: cache.tapered=true trên stroke",
        ts._smooth_cache ~= nil and ts._smooth_cache.tapered == true)
    local tlog2 = qpaint(ts)
    check("Q3render: cache hit → log giống hệt (không re-apply)", qlogs_equal(tlog1, tlog2))
    local data_ok = true
    for _, p in ipairs(ts.points) do
        if p.p ~= nil then data_ok = false end -- p chỉ gắn vào pts MÀN tạm
    end
    check("Q3render: stroke.points KHÔNG bị gắn p (dữ liệu nguyên xi)", data_ok)

    local us = { width = 8, points = { { x = 0, y = 0 }, { x = 40, y = 0 },
                                       { x = 80, y = 0 } } }
    local ulog = qpaint(us)
    check("Q3render: nét KHÔNG v → width ĐỀU (y hệt trước Q3) + cache.tapered=false",
        #ulog > 0 and widths_of(ulog) == 1
        and us._smooth_cache.tapered == false, widths_of(ulog))

    -- LIVE với data: Q-B' (chủ dự án duyệt 2026-11-17) — THẤY LỰC/TỐC NGAY:
    -- width đa dạng, 0 circle (hình thô), không cache — và KHÁC draw_segments đều.
    local ls = { width = 8, points = { { x = 0, y = 0, v = 100 },
                                       { x = 40, y = 0, v = 100 },
                                       { x = 80, y = 0, v = 5000 } } }
    local llog = qpaint(ls, true)
    local lcirc = 0
    for _, e in ipairs(llog) do if e[1] == "C" then lcirc = lcirc + 1 end end
    local expect = {}
    local bbE = {
        paintRect = function(_, x, y, w2, h2, c)
            table.insert(expect, { x, y, w2, h2, c })
        end,
        paintCircle = function() end,
    }
    Viewlayer.draw_segments(bbE, ls.points, 8, 0)
    check("Q3live: LIVE thấy TAPER NGAY (width đa dạng · 0 circle · không cache) — Q-B'",
        lcirc == 0 and ls._smooth_cache == nil and widths_of(llog) >= 2
        and not qlogs_equal(llog, expect),
        "circ=" .. lcirc .. " widths=" .. widths_of(llog))

    -- LIVE với LỰC thật (slot.pressure → point.p): thấy lực NGAY khi kéo
    local lsp = { width = 8, points = { { x = 0, y = 0, p = 1 },
                                        { x = 40, y = 0, p = 1 },
                                        { x = 80, y = 0, p = 0 } } }
    local lplog = qpaint(lsp, true)
    local lpcirc = 0
    for _, e in ipairs(lplog) do if e[1] == "C" then lpcirc = lpcirc + 1 end end
    check("Q3luc: LIVE thấy LỰC NGAY (p=1→10px vs p=0→4px · 0 circle · không cache)",
        #lplog > 0 and widths_of(lplog) >= 2 and lpcirc == 0
        and lsp._smooth_cache == nil, widths_of(lplog))

    -- ===== 5e. margin dirty + reach tẩy theo max_mult =====
    local am, ctxm = new_adapter({ state = { writing = true, button_visible = false } })
    am:_dirty_points({ { x = 10, y = 10 } }, 1, 4)
    local r1 = ctxm.dirties[#ctxm.dirties].rect
    check("Q3margin: không v → GIỐNG CŨ (m=ceil(4/2)+2=4 → x=6,w=8)",
        r1.x == 6 and r1.w == 8, r1.x .. "/" .. r1.w)
    am:_dirty_points({ { x = 10, y = 10, v = 50 } }, 1, 4)
    local r2 = ctxm.dirties[#ctxm.dirties].rect
    check("Q3margin: v chậm (wmax=4×1.25=5 → m=5 → x=5,w=10)",
        r2.x == 5 and r2.w == 10, r2.x .. "/" .. r2.w)

    local sn = Pagestore.new()
    Pagestore.addStroke(sn, 1, { id = "a", page = 1, width = 4,
        points = { { x = 0, y = 0, v = 100 }, { x = 100, y = 0, v = 100 } } })
    check("Q3erase: nét v chậm → reach = r + width×1.25/2 = 7.5 (dist 7.2 trúng)",
        #Pagestore.strokesNear(sn, 1, 50, -7.2, 5) == 1)
    local sn2 = Pagestore.new()
    Pagestore.addStroke(sn2, 1, { id = "b", page = 1, width = 4,
        points = { { x = 0, y = 0 }, { x = 100, y = 0 } } })
    check("Q3erase: không v → reach = r + width/2 = 7.0 (dist 7.2 KHÔNG trúng — giống cũ)",
        #Pagestore.strokesNear(sn2, 1, 50, -7.2, 5) == 0)

    -- ===== 5f. smoothing mang p =====
    local rp = { { x = 0, y = 0, p = 0.1 }, { x = 10, y = 1, p = 0.5 },
                 { x = 20, y = 0, p = 0.9 } }
    local ro = Smoothing.rdp(rp, 2)
    check("Q3smooth: rdp giữ p ở đỉnh giữ lại", ro[1].p == 0.1 and ro[#ro].p == 0.9)
    local co = Smoothing.catmull_rom(
        { { x = 0, y = 0, p = 0 }, { x = 10, y = 0, p = 0.5 }, { x = 20, y = 0, p = 1 } }, 10)
    local lo_p, hi_p = math.huge, -math.huge
    for _, q in ipairs(co) do
        if q.p < lo_p then lo_p = q.p end
        if q.p > hi_p then hi_p = q.p end
    end
    check("Q3smooth: CR interp p trong [0,1] (tuyến tính, không overshoot) + snap cuối=1",
        lo_p >= 0 and hi_p <= 1 + 1e-9 and math.abs(co[#co].p - 1) < 1e-9,
        lo_p .. ".." .. hi_p)
    local np = Smoothing.catmull_rom(
        { { x = 0, y = 0 }, { x = 10, y = 0 }, { x = 20, y = 0 } }, 10)
    check("Q3smooth: input không p → output không p (bất biến — nét thường y hệt cũ)",
        np[1].p == nil and np[#np].p == nil)

    -- ===== 5g. chain tích hợp: slot → commit → paint tapered =====
    local st_chain = Pagestore.getStrokes(ctxc.store, 1)
    local cstroke = st_chain and st_chain[1]
    local clog = cstroke and qpaint(cstroke)
    check("Q3chain: nét bắt từ slot timev thật → commit → paint CÓ taper",
        clog ~= nil and #clog > 0 and cstroke._smooth_cache.tapered == true)
end

--------------------------------------------------------------------------------
-- 6. S2 — thu nhỏ2× nét NGÓN + làm mượt (chủ dự án duyệt 2026-11-26)
--    Hợp đồng: mở pen → cờ TỰ bật lại (không persist) · neo điểm chạm đầu ·
--    width −1 bậc {1,3,5,7,9} · CHỈ id==viettrang-finger · dirty = bbox GỐC ·
--    LIVE = smooth3 paint-only (dữ liệu RAW) · COMMIT = pre-smooth → RDP → CR.
--------------------------------------------------------------------------------
do
    local function s2eq(a, b)
        if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then return false end
        for i = 1, #a do
            if type(a[i]) ~= "table" or type(b[i]) ~= "table" or #a[i] ~= #b[i] then
                return false
            end
            for j = 1, #a[i] do
                if a[i][j] ~= b[i][j] then return false end
            end
        end
        return true
    end
    local function s2plen(v)
        local L = 0
        for i = 2, #v do
            local dx, dy = v[i].x - v[i - 1].x, v[i].y - v[i - 1].y
            L = L + math.sqrt(dx * dx + dy * dy)
        end
        return L
    end
    local function s2segs_log(pts, w)
        local log = {}
        local bb = {
            paintRect = function(_, x, y, w2, h2, c) table.insert(log, { x, y, w2, h2, c }) end,
            paintCircle = function() end,
        }
        Viewlayer.draw_segments(bb, pts, w, 0)
        return log
    end
    local s2view = { state = { zoom = 1 },
        pageToScreenTransform = function(_, _, rect) return { x = rect.x, y = rect.y } end }
    local function s2layer(shrink)
        return Viewlayer.new({
            get_state = function()
                return { writing = true, button_visible = false, shrink = shrink }
            end,
        })
    end
    local function s2paint(layer, stroke, active)
        local log = {}
        local bb = {
            paintRect = function(_, x, y, w2, h2, c) table.insert(log, { x, y, w2, h2, c }) end,
            paintCircle = function(_, x, y, r, c) table.insert(log, { "C", x, y, r, c }) end,
        }
        layer:_paint_stroke(bb, s2view, 1, stroke, 0, 0, { COLOR_BLACK = 0 }, active)
        return log
    end
    local function s2jag()
        local t = {}
        for i = 0, 10 do t[i + 1] = { x = i * 10, y = (i % 2) * 4 } end
        return t
    end

    -- ===== mode: cờ theo phiên pen =====
    local f = Mode.fresh()
    check("S2mode: fresh shrink = true (mặc định bật)", f.shrink == true)
    local on = Mode.setWriting(f, true)
    check("S2mode: mở pen → shrink bật", Mode.shrinkEnabled(on) == true)
    local no = Mode.setShrink(on, false)
    check("S2mode: tắt shrink khi đang viết", no.shrink == false
        and Mode.shrinkEnabled(no) == false)
    local woff = Mode.setWriting(no, false)
    local on2 = Mode.setWriting(woff, true)
    check("S2mode: tắt pen → mở lại → shrink TỰ bật lại (hợp đồng)",
        on2.shrink == true and Mode.shrinkEnabled(on2) == true)
    local nt, nerr = Mode.setShrink(Mode.fresh(), false)
    check("S2mode: setShrink khi TẮT viết → not_writing", nt == nil and nerr == "not_writing")
    check("S2mode: setTool giữ shrink đang tắt",
        Mode.setTool(no, "eraser").shrink == false)
    check("S2mode: pickSize giữ shrink đang tắt", Mode.pickSize(no).shrink == false)
    check("S2mode: toggleBar giữ shrink đang tắt", Mode.toggleBar(no).shrink == false)
    check("S2mode: shrinkEnabled nil = bật (nilOrTrue), nil-state = tắt",
        Mode.shrinkEnabled({}) == true and Mode.shrinkEnabled(nil) == false)
    check("S2mode: toSettings KHÔNG persist shrink", Mode.toSettings(on2).shrink == nil)
    check("S2mode: isValid không yêu cầu shrink (state cũ còn hợp lệ)",
        Mode.isValid({ writing = false, button_visible = false, tool = "pen",
                       bar_expanded = true }) == true)

    -- ===== pure: shrink_points (giảm10% — vòng2) =====
    local function near(a, b) return type(a) == "number" and math.abs(a - b) < 1e-9 end
    check("S2math: SHRINK_SCALE = 0.9 (giảm10% — trong khoảng8–12% chủ dự án chốt)",
        Inputadapter.SHRINK_SCALE == 0.9)
    local pts0 = { { x = 10, y = 20 }, { x = 30, y = 40 }, { x = 50, y = 0 } }
    local shr = Inputadapter.shrink_points(pts0)
    check("S2math: điểm đầu = neo (bất biến)", shr[1].x == 10 and shr[1].y == 20)
    check("S2math: điểm i = p0 + (pi − p0)×0.9",
        near(shr[2].x, 28) and near(shr[2].y, 38)
        and near(shr[3].x, 46) and near(shr[3].y, 2))
    check("S2math: input KHÔNG mutate", pts0[2].x == 30 and pts0[3].y == 0)
    check("S2math: n=2 →2 điểm", #Inputadapter.shrink_points(
        { { x = 0, y = 0 }, { x = 4, y = 4 } }) == 2)
    check("S2math: copy cả p/v khi thu (taper không mất data)", (function()
        local o = Inputadapter.shrink_points({ { x = 0, y = 0 }, { x = 10, y = 0, p = 0.5, v = 1200 } })
        return near(o[2].p, 0.5) and near(o[2].v, 1200)
    end)())

    -- ===== _commit tích hợp =====
    -- (a) ngón + cờ BẬT: neo + giảm10% + WIDTH GIỮ NGUYÊN + dirty bbox GỐC
    local a1, c1 = new_adapter({ state = { writing = true, button_visible = false,
                                            shrink = true }, width = 7 })
    a1:handle_gesture("touch", gpos(100, 100))
    a1:handle_gesture("pan", gpos(140, 120))
    a1:handle_gesture("pan", gpos(180, 100))
    a1:handle_gesture("pan_release", gpos(180, 100))
    a1:flush_pending() -- S3: idle0.3s → render (áp S2 tại _commit)
    local s1 = Pagestore.getStrokes(c1.store, 1) and Pagestore.getStrokes(c1.store, 1)[1]
    check("S2commit: ngón + bật →3 điểm, điểm đầu neo (100,100)",
        s1 and #s1.points == 3 and s1.points[1].x == 100 and s1.points[1].y == 100)
    check("S2commit: điểm cuối = (172,100) [(180,100) giảm10% quanh neo]",
        s1 and near(s1.points[3].x, 172) and near(s1.points[3].y, 100),
        s1 and s1.points[3].x)
    check("S2commit: width GIỮ NGUYÊN 7 (vòng2 bỏ trừ bậc)",
        s1 and s1.width == 7, s1 and s1.width)
    local d1 = c1.dirties[#c1.dirties].rect
    check("S2dirty: bbox GỐC phủ vùng nét LIVE cũ (điểm cuối 180,100)",
        d1.x + d1.w >= 180 and d1.y + d1.h >= 100,
        string.format("%d,%d,%d,%d", d1.x, d1.y, d1.w, d1.h))
    check("S2dirty: bbox cũng phủ nét đã giảm (172,100 lọt trong)",
        d1.x <= 172 and d1.x + d1.w >= 172 and d1.y <= 100 and d1.y + d1.h >= 100)

    -- (b) ngón + cờ TẮT (stub default) → nguyên xi
    local a2, c2 = new_adapter({ state = { writing = true, button_visible = false },
                                 width = 7 })
    a2:handle_gesture("touch", gpos(100, 100))
    a2:handle_gesture("pan", gpos(180, 100))
    a2:handle_gesture("pan_release", gpos(180, 100))
    a2:flush_pending() -- S3
    local s2 = Pagestore.getStrokes(c2.store, 1)[1]
    check("S2commit: cờ tắt → điểm cuối NGUYÊN XI (180,100) + width 7",
        s2.points[2].x == 180 and s2.width == 7)

    -- (c) state.shrink = nil (nilOrTrue = mặc định production) → vẫn giảm10%
    local a3, c3 = new_adapter({ state = { writing = true, button_visible = false },
                                 width = 9 })
    c3.state.shrink = nil -- get_state đọc live → nil = BẬT
    a3:handle_gesture("touch", gpos(100, 100))
    a3:handle_gesture("pan", gpos(180, 100))
    a3:handle_gesture("pan_release", gpos(180, 100))
    a3:flush_pending() -- S3
    local s3 = Pagestore.getStrokes(c3.store, 1)[1]
    check("S2commit: shrink=nil → BẬT (thu10%, width giữ 9)",
        near(s3.points[2].x, 172) and s3.width == 9)

    -- (d) BÚT (stylus) + cờ BẬT → không thu, không đổi width
    local a4, c4 = new_adapter({ state = { writing = true, button_visible = false,
                                            shrink = true }, width = 7 })
    a4:handle_slot({ slot = 0, id = 11, tool = 1, x = 10, y = 10 })
    a4:handle_slot({ slot = 0, id = 11, tool = 1, x = 40, y = 40 })
    a4:handle_slot({ slot = 0, id = -1, tool = 1, x = 40, y = 40 })
    local s4 = Pagestore.getStrokes(c4.store, 1) and Pagestore.getStrokes(c4.store, 1)[1]
    check("S2commit: BÚT + cờ bật → KHÔNG thu (điểm 40,40) + width giữ 7",
        s4 and s4.points[2].x == 40 and s4.width == 7)

    -- (e) save round-trip: nét đã thu không bị thu THÊM khi load
    local ser = Pagestore.serialize(c1.store, "doc-s2")
    local back = Pagestore.fromTable(ser)
    local sb = Pagestore.getStrokes(back, 1) and Pagestore.getStrokes(back, 1)[1]
    check("S2save: round-trip giữ nguyên (thu đúng1 lần ở commit)",
        sb and near(sb.points[3].x, 172) and sb.width == 7)

    -- (f) THƯ PHÁP: vận tốc `v` cho nét NGÓN → taper (nhanh→mảnh, chậm→đậm)
    local at, cta = new_adapter({ state = { writing = true, button_visible = false,
                                             shrink = true } })
    at:handle_gesture("touch", gpos(100, 100, 1000000))
    at:handle_gesture("pan", gpos(400, 100, 1030000))   -- 300px /0.03s = 10000px/s
    at:handle_gesture("pan", gpos(410, 100, 1080000))   -- 10px /0.05s = 200px/s
    at:handle_gesture("pan_release", gpos(410, 100, 1080000))
    local sp = at.pending[1]
    check("S2taper: điểm NHANH có v≈10000px/s", sp and near(sp.points[2].v, 10000),
        sp and tostring(sp.points[2].v))
    check("S2taper: điểm CHẬM có v≈200px/s", sp and near(sp.points[3].v, 200),
        sp and tostring(sp.points[3].v))
    check("S2taper: Taper.apply bật cho nét ngón (đa dạng width — thư pháp)",
        sp and Taper.apply(sp.points) == true)
    -- cờ TẮT → KHÔNG gắn v (nét đều như cũ)
    local an, cna = new_adapter({ state = { writing = true, button_visible = false } })
    an:handle_gesture("touch", gpos(100, 100, 1000000))
    an:handle_gesture("pan", gpos(400, 100, 1030000))
    an:handle_gesture("pan_release", gpos(400, 100, 1030000))
    local spn = an.pending[1]
    check("S2taper: cờ tắt → KHÔNG gắn v (nét đều như cũ)",
        spn and spn.points[2].v == nil)

    -- ===== viewlayer: FINGER_ID + smooth3 =====
    check("S2view: FINGER_ID khớp contract \"viettrang-finger\"",
        Viewlayer.FINGER_ID == "viettrang-finger")
    local p3 = { { x = 0, y = 0 }, { x = 3, y = 3 }, { x = 6, y = 0 } }
    local sm = Viewlayer.smooth3(p3)
    check("S2smooth3: n=3 → đầu GIỮ NGUYÊN (neo điểm chạm)", sm[1].x == 0 and sm[1].y == 0)
    check("S2smooth3: interior = TB3 (3,1)", sm[2].x == 3 and sm[2].y == 1)
    check("S2smooth3: đuôi = TB2 điểm cuối (4.5,1.5) — không lookahead",
        sm[3].x == 4.5 and sm[3].y == 1.5)
    local two = { { x = 1, y = 1 }, { x = 2, y = 2 } }
    check("S2smooth3: n<3 → trả NGUYÊN bảng", Viewlayer.smooth3(two) == two)
    local smj = Viewlayer.smooth3(s2jag())
    check("S2smooth3: jag ±4 → interior còn nhỏ hơn (jitter bị khử)",
        smj[2].y < 4 and smj[3].y > 0)

    -- ===== COMMIT: pre-smooth cho ngón, không đụng bút, cache theo cờ =====
    local lon, loff = s2layer(true), s2layer(false)
    local con = { id = Viewlayer.FINGER_ID, width = 3, points = s2jag() }
    local coff = { id = Viewlayer.FINGER_ID, width = 3, points = s2jag() }
    s2paint(lon, con)
    s2paint(loff, coff)
    local von, voff = con._smooth_cache.verts, coff._smooth_cache.verts
    check("S2csmooth: cờ bật → verts KHÁC cờ tắt (pre-smooth ảnh hưởng)",
        not s2eq(von, voff))
    check("S2csmooth: verts bật THƯA/hết jitter (độ dài polyline ngắn hơn)",
        s2plen(von) < s2plen(voff), string.format("%.1f < %.1f", s2plen(von), s2plen(voff)))
    check("S2cache: key nét ngón + cờ bật KẾT THÚC \":s\"",
        con._smooth_cache.key:sub(-2) == ":s", con._smooth_cache.key)
    s2paint(loff, con) -- repaint cùng stroke, cờ tắt → key đổi, tính lại
    check("S2cache: đổi cờ → key mới (tính lại, không dùng cache cũ)",
        con._smooth_cache.key:sub(-2) ~= ":s")

    -- BÚT: cờ bật/tắt → render GIỐNG HỆT (nhãn id số không khớp FINGER_ID)
    local pona = { id = 7, width = 3, points = s2jag() }
    local ponb = { id = 7, width = 3, points = s2jag() }
    local log_on = s2paint(lon, pona)
    local log_off = s2paint(loff, ponb)
    check("S2csmooth: nét BÚT giống hệt2 cờ (không đụng — regression)",
        s2eq(log_on, log_off) and pona._smooth_cache.key:sub(-2) ~= ":s")

    -- ===== LIVE: smooth3 paint-only cho ngón, RAW khi tắt, bút luôn RAW =====
    local raw = s2segs_log(s2jag(), 3)
    local lf_on = { id = Viewlayer.FINGER_ID, width = 3, points = s2jag() }
    local lf_off = { id = Viewlayer.FINGER_ID, width = 3, points = s2jag() }
    local live_on = s2paint(lon, lf_on, true)
    local live_off = s2paint(loff, lf_off, true)
    check("S2live: ngón + bật → KHÁC raw (đã smooth3 khi kéo)",
        not s2eq(live_on, raw))
    check("S2live: ngón + tắt → GIỐNG raw (LIVE=RAW giữ nguyên khi tắt cờ)",
        s2eq(live_off, raw))
    check("S2live: live KHÔNG tạo cache (paint-only — dữ liệu route RAW)",
        lf_on._smooth_cache == nil and lf_off._smooth_cache == nil)
    local lpen = { id = 7, width = 3, points = s2jag() }
    check("S2live: bút + cờ bật → vẫn RAW (không đụng nhánh bút)",
        s2eq(s2paint(lon, lpen, true), raw))
end

--------------------------------------------------------------------------------
-- 7. S3 — HOÃN CỤM (duyệt 2026-11-26): nhấc tay → PENDING (vẽ thô, CHƯA render)
--    · hoạt động → bump_idle reset hẹn giờ · idle0.3s + không nét dở → flush
--    render cả cụm, MỖI NÉT TÁCH RIÊNG · fix nhả trong vùng cụm không kẹt
--------------------------------------------------------------------------------
do
    -- (a) nhấc tay → PENDING (chưa commit), pending vẫn được vẽ thô
    local a, c = new_adapter({ state = { writing = true, button_visible = true }, width = 7 })
    a:handle_gesture("touch", gpos(100, 100))
    a:handle_gesture("pan", gpos(200, 100))
    a:handle_gesture("pan_release", gpos(200, 100))
    check("S3: nhấc tay → pending (chưa commit, chưa render)",
        #a.pending == 1 and #c.commits == 0
        and Pagestore.getStrokes(c.store, 1) == nil)
    check("S3: pending nằm trong active_strokes (vẽ thô chờ render)",
        #a:active_strokes() == 1 and a:active_strokes()[1] == a.pending[1])
    check("S3: mọi event gõ bump_idle (reset hẹn giờ)", c.bumps >= 3, c.bumps)

    -- (b) cụm3 nét liên tiếp → pending3 → flush →3 nét TÁCH RIÊNG đúng vị trí
    for _, y in ipairs({ 200, 300 }) do
        a:handle_gesture("touch", gpos(100, y))
        a:handle_gesture("pan", gpos(200, y))
        a:handle_gesture("pan_release", gpos(200, y))
    end
    check("S3:2-3 nét liên tiếp → pending tích luỹ (chưa render, không gộp)",
        #a.pending == 3 and #c.commits == 0)
    a:flush_pending()
    local all = Pagestore.getStrokes(c.store, 1)
    check("S3: flush → render cả cụm,3 nét TÁCH RIÊNG",
        all and #all == 3 and #c.commits == 3 and #a.pending == 0)
    local ys = {}
    if all then
        for _, s in ipairs(all) do ys[#ys + 1] = math.floor(s.points[1].y) end
    end
    table.sort(ys)
    check("S3:3 nét giữ cấu trúc đúng vị trí (100/200/300)",
        ys[1] == 100 and ys[2] == 200 and ys[3] == 300, table.concat(ys, ","))

    -- (c) guard: còn nét ĐANG VẼ → flush không nổ
    local b, cb = new_adapter({ state = { writing = true, button_visible = false } })
    b:handle_gesture("touch", gpos(10, 10))
    b:handle_gesture("pan", gpos(50, 10))
    b:handle_gesture("pan_release", gpos(50, 10))
    b:handle_gesture("touch", gpos(10, 60)) -- nét2 đang dở
    check("S3: flush khi còn nét dở → FALSE, không commit (guard)",
        b:flush_pending() == false and #cb.commits == 0 and #b.pending == 1)
    b:handle_gesture("pan", gpos(50, 60))
    b:handle_gesture("pan_release", gpos(50, 60))
    check("S3: nhấc nốt → flush được cả2", b:flush_pending() == true and #cb.commits == 2)

    -- (d) FIX: nhả TRONG vùng cụm khi đang vẽ → vẫn đóng nét (trước kia bị nuốt kẹt)
    local d, cd = new_adapter({ state = { writing = true, button_visible = true } })
    d:handle_gesture("touch", gpos(100, 100))
    d:handle_gesture("pan", gpos(500, 150))
    d:handle_gesture("pan", gpos(910, 210))       -- pan lọt cụm → nuốt điểm này
    d:handle_gesture("pan_release", gpos(910, 210)) -- nhả NGAY trên nút bút
    check("S3 FIX: nhả trong cụm khi đang vẽ → đóng nét, không kẹt",
        #d.pending == 1 and #d:active_strokes() == 1 and d._btn_contact == nil)
    d:flush_pending()
    check("S3 FIX: flush được nét nhả trong cụm", #cd.commits == 1)

    -- (e) contact BẮT ĐẦU trên cụm vẫn bị nuốt (không phá hành vi nút)
    local e, ce = new_adapter({ state = { writing = true, button_visible = true } })
    e:handle_gesture("touch", gpos(910, 210)) -- DOWN trên nút bút
    e:handle_gesture("pan_release", gpos(910, 210))
    check("S3: contact khởi đầu trên cụm → nuốt + toggle, không nét",
        #ce.toggles == 1 and #e.pending == 0)

    -- (f) page_changed / disable → render nốt pending (không mất nét)
    local f, cf = new_adapter({ state = { writing = true, button_visible = false } })
    f:handle_gesture("touch", gpos(10, 10))
    f:handle_gesture("pan", gpos(60, 10))
    f:handle_gesture("pan_release", gpos(60, 10))
    f:page_changed()
    check("S3: page_changed → render nốt pending", #cf.commits == 1 and #f.pending == 0)
    local g2, cg2 = new_adapter({ state = { writing = true, button_visible = false } })
    g2:handle_gesture("touch", gpos(10, 10))
    g2:handle_gesture("pan", gpos(60, 10))
    g2:handle_gesture("pan_release", gpos(60, 10))
    g2:disable()
    check("S3: tắt viết (disable) → render nốt pending", #cg2.commits == 1 and #g2.pending == 0)

    -- (g) tap1 điểm → bỏ NGAY, không vào pending (không chấm oan)
    local h, ch = new_adapter({ state = { writing = true, button_visible = false } })
    h:handle_gesture("touch", gpos(7, 7))
    h:handle_gesture("tap", gpos(7, 7))
    check("S3: tap 1 điểm → không pending, không commit", #h.pending == 0 and #ch.commits == 0)

    -- (h) FORCE: mất release (ACTION_CANCEL) → 2 nhịp idle liên tiếp đóng cưỡng bức
    local k, ck = new_adapter({ state = { writing = true, button_visible = false } })
    k:handle_gesture("touch", gpos(20, 20))
    k:handle_gesture("pan", gpos(80, 20))
    -- KHÔNG có release (mô phỏng ACTION_CANCEL / mất event)
    check("S3force: nhịp idle1 → chưa flush (strike1, giữ nét)",
        k:flush_pending() == false and #ck.commits == 0 and k:has_work() == true)
    check("S3force: nhịp idle2 → đóng CƯỠNG BỨC + flush (không kẹt vĩnh viễn)",
        k:flush_pending() == true and #ck.commits == 1
        and k:has_work() == false and #k.pending == 0)

    -- (i) event mới reset strike → ĐANG VẼ THẬT không bao giờ bị cắt oan
    local m, cm = new_adapter({ state = { writing = true, button_visible = false } })
    m:handle_gesture("touch", gpos(10, 10))
    m:handle_gesture("pan", gpos(60, 10))
    m:flush_pending() -- strike1
    m:handle_gesture("pan", gpos(120, 10)) -- event mới → reset strike
    local r2 = m:flush_pending() -- strike1 LẠI (không force)
    check("S3force: event mới reset strike (nét đang vẽ không bị cắt)",
        r2 == false and #cm.commits == 0)
    m:handle_gesture("pan_release", gpos(120, 10))
    m:flush_pending()
    check("S3force: nhấc tay bình thường → flush", #cm.commits == 1)

    -- (j) bump_idle cả khi gesture bị cụm nuốt (bump đặt TRƯỚC mọi return)
    local n, cn = new_adapter({ state = { writing = true, button_visible = true } })
    local b0 = cn.bumps
    n:handle_gesture("touch", gpos(910, 210)) -- chạm cụm → toggle, KHÔNG vẽ
    n:handle_gesture("pan_release", gpos(910, 210))
    check("S3bump: gesture trên cụm vẫn bump_idle (timer luôn sống)",
        cn.bumps >= b0 + 2, cn.bumps - b0)
end

--------------------------------------------------------------------------------
-- X. Lối vào "Chức năng bút" trong tab ▶ (07/12) — vị trí cũ giữ nguyên
--------------------------------------------------------------------------------
do
    local f = io.open(plugin_dir .. "/main.lua", "r")
    local src = f and f:read("*a") or ""
    if f then f:close() end
    check("menu: có entry viettrang_quick",
        src:find("menu_items.viettrang_quick", 1, true) ~= nil)
    check("menu: viettrang_quick hint vlcplayer",
        src:find("menu_items.viettrang_quick", 1, true) ~= nil
        and src:find('sorting_hint = "vlcplayer"', 1, true) ~= nil)
    check("menu: entry cũ giữ hint more_tools",
        src:find('sorting_hint = "more_tools"', 1, true) ~= nil)
    -- 2 bảng con riêng (không dùng chung 1 bảng — MenuSorter ghi đè .id);
    -- chỉ đếm chỗ GỌI (dòng định nghĩa hàm không tính)
    local n = 0
    for _ in src:gmatch("= build_pen_menu%(self%)") do n = n + 1 end
    check("menu: 2 bảng con riêng (build_pen_menu ×2)", n == 2, n)
    -- order file: viettrang_quick trong nhóm vlcplayer, ngay sau tts_main
    local order_paths = {
        (script:gsub("proto%-viettrang/verify%-viettrang%.lua$", "")
            .. "deploy/settings/reader_menu_order.lua"),
        "deploy/settings/reader_menu_order.lua",
        "../deploy/settings/reader_menu_order.lua",
    }
    local ford
    for _, p in ipairs(order_paths) do
        local ok, res = pcall(dofile, p)
        if ok and type(res) == "table" then ford = res break end
    end
    local grp = ford and ford.vlcplayer
    local pos_q, pos_t = nil, nil
    if type(grp) == "table" then
        for i, id in ipairs(grp) do
            if id == "viettrang_quick" then pos_q = i end
            if id == "tts_main" then pos_t = i end
        end
    end
    check("order: viettrang_quick trong nhóm vlcplayer, ngay sau tts_main",
        pos_q ~= nil and pos_t ~= nil and pos_q == pos_t + 1,
        "pos_q=" .. tostring(pos_q) .. " pos_t=" .. tostring(pos_t))
end

--------------------------------------------------------------------------------
-- Tổng kết
--------------------------------------------------------------------------------

print(string.rep("-", 60))
print(string.format("V-PROTOTYPE: %d PASS, %d FAIL", passed, failed))
os.exit(failed == 0 and 0 or 1)
