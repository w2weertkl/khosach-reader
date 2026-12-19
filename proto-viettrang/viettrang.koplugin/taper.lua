--[[--
taper.lua — Q3: độ dày nét theo LỰC BÚT (p — ưu tiên, kiểu NeoReader) với
fallback theo TỐC ĐỘ BÚT (v — speed, khi chưa có pressure). THUẦN Lua.

Dữ liệu vào điểm vẽ:
  p = áp lực MotionEvent 0–1 (input_android → slot.pressure → inputadapter;
       Tab8C đo 0.0325→1.0 — ADB-TEST V3.7). 0 LÀ HỢP LỆ (mảnh nhất).
  v = vận tốc MÀN px/s (speed fallback — đo tay chủ dự án 2026-11-17:
       p25=992 · p50=1540 · p90=3609 → V_SLOW/V_FAST lấy theo phân vị này).

Công thức:
  có p    → p_eff = clamp01(p)
  không p → p_eff = p_from_v(v) = (V_FAST − v)/(V_FAST − V_SLOW) clamp [0,1]
  mult    = PMIN + (PMAX − PMIN) × clamp(p_eff,0,1)   (không data → 1.0)

Hằng số (AMENDMENT plan Q3 — PMIN cũ 0.35 làm nét w9 thành ~3px = "quá mảnh"
khi test máy; chỉnh bằng mắt sau test, không thêm setting).

Bất biến render: Taper.apply(pts) gắn `pts[i].p` cho MỌI điểm hoặc KHÔNG đụng gì.

@module viettrang.taper
--]]

local Taper = {}

Taper.PMIN = 0.5     -- mult tại p=0 (mảnh nhất — từ 0.35, test máy: w9→~5px, w3→2px)
Taper.PMAX = 1.25    -- mult tại p=1 (dày nhất)
Taper.V_SLOW = 1000  -- px/s — speed chậm hết cỡ (p25 tay chủ dự án)
Taper.V_FAST = 4000  -- px/s — speed nhanh hết cỡ (p90 tay chủ dự án)
Taper.WINDOW = 3     -- moving avg chống jitter (lẻ)

local function clamp01(x)
    if x < 0 then return 0 elseif x > 1 then return 1 end
    return x
end

-- Vận tốc hợp lệ → number; NaN/inf/≤0/không phải number → nil (chặn NaN vào JSON).
function Taper.sanitize_v(v)
    if type(v) ~= "number" then return nil end
    if v ~= v then return nil end            -- NaN
    if v == math.huge or v == -math.huge then return nil end
    if v <= 0 then return nil end
    return v
end

-- Pressure (MotionEvent 0–1) → number. 0 LÀ HỢP LỆ (mảnh nhất — khác sanitize_v!).
-- NaN → nil; clamp ngoài [0,1].
function Taper.sanitize_p(p)
    if type(p) ~= "number" or p ~= p then return nil end
    if p < 0 then return 0 end
    if p > 1 then return 1 end
    return p
end

-- speed → p ∈ [0,1] (1 = chậm = đậm). v nil → nil.
function Taper.p_from_v(v)
    if v == nil then return nil end
    if v <= Taper.V_SLOW then return 1 end
    if v >= Taper.V_FAST then return 0 end
    return clamp01((Taper.V_FAST - v) / (Taper.V_FAST - Taper.V_SLOW))
end

-- p → multiplier độ dày. nil (không data) → 1.0 (đều — y hệt trước Q3).
function Taper.mult(p)
    if p == nil then return 1 end
    if p ~= p then return 1 end -- NaN → đều
    return Taper.PMIN + (Taper.PMAX - Taper.PMIN) * clamp01(p)
end

-- Gắn `pts[i].p` (p_eff đã carry + smooth3) cho MỌI điểm nếu CÓ nguồn hợp lệ.
-- Nguồn ƯU TIÊN: `p` (lực) → thiếu mới dùng `v` (speed fallback).
-- Trả true = tapered; false = không đụng pts (không có data).
function Taper.apply(pts)
    if type(pts) ~= "table" or #pts == 0 then return false end
    local n = #pts
    local has_p, has_v = false, false
    for i = 1, n do
        if Taper.sanitize_p(pts[i].p) then has_p = true break end
        if Taper.sanitize_v(pts[i].v) then has_v = true end
    end
    if not has_p and not has_v then return false end
    -- 2) p_eff thô theo điểm (nguồn thiếu → nil → carry)
    local p = {}
    if has_p then
        for i = 1, n do
            p[i] = Taper.sanitize_p(pts[i].p)
        end
    else
        for i = 1, n do
            p[i] = Taper.p_from_v(Taper.sanitize_v(pts[i].v))
        end
    end
    -- 3) carry-forward: điểm đầu chưa có → lấy giá trị đầu tiên (lookahead);
    --    giữa/chuỗi → giá trị gần nhất phía trước.
    local first
    for i = 1, n do
        if p[i] then first = p[i] break end
    end
    if not first then return false end -- mọi nguồn đều sanitize → nil (hiếm)
    local last = first
    for i = 1, n do
        if p[i] then last = p[i] else p[i] = last end
    end
    -- 4) moving avg WINDOW chống jitter (edges coi cửa sổ)
    local w = Taper.WINDOW
    if w > 1 and n >= 3 then
        local out = {}
        for i = 1, n do
            local lo = math.max(1, i - math.floor(w / 2))
            local hi = math.min(n, i + math.floor(w / 2))
            local s, c = 0, 0
            for j = lo, hi do s = s + p[j] c = c + 1 end
            out[i] = s / c
        end
        p = out
    end
    -- 5) gắn vào pts (mọi điểm — bất biến tuyến tính hóa render)
    for i = 1, n do
        pts[i].p = p[i]
    end
    return true
end

-- Multiplier lớn nhất của một mảng điểm (margin dirty + reach tẩy).
-- Nguồn theo từng điểm: p (lực) trước, v (speed) sau. KHÔNG smooth3 (avg không
-- vượt max → conservative). Không nguồn → 1.0 · max <1 → kẹp 1 (không thu hẹp reach).
function Taper.max_mult(pts)
    if type(pts) ~= "table" then return 1 end
    local mx, has = 0, false
    for i = 1, #pts do
        local pp = Taper.sanitize_p(pts[i].p)
        local m
        if pp ~= nil then
            m = Taper.mult(pp)
        elseif Taper.sanitize_v(pts[i].v) then
            m = Taper.mult(Taper.p_from_v(Taper.sanitize_v(pts[i].v)))
        end
        if m then
            has = true
            if m > mx then mx = m end
        end
    end
    if not has then return 1 end
    if mx < 1 then return 1 end -- an toàn: không bao giờ nhỏ hơn width gốc
    return mx
end

-- Độ dày LỚN NHẤT của nét (width × max_mult) — stroke_wmax(s).
function Taper.stroke_wmax(s)
    if type(s) ~= "table" then return 3 end
    local width = tonumber(s.width) or 3
    return width * Taper.max_mult(s.points)
end

return Taper
