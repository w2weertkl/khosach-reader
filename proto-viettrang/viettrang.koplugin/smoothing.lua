--[[--
smoothing.lua — làm mượt đường nét (P3 Q1: bớt răng cưa/rung tay) + giữ hình (Q2).

THUẦN Lua, không require ffi — host test được. Render-time: KHÔNG đổi dữ liệu nét
(JSON nguyên xi — nét CŨ tự đẹp), áp dụng y hệt cho live lẫn committed (hợp đồng
live==committed pixel). Tham số: SMOOTH_EPS=2px màn (ε=1 ĐO ĐƯỢC không khử jitter ±1),
SMOOTH_MAX_SUB=10 — xem HANDOVER-VIETTRANG-P3-SMOOTHING.md.

  rdp(pts, eps)          — Ramer-Douglas-Peucker iterative (5000 điểm không tràn stack):
                           bỏ jitter/điểm thừa, GIỮ đỉnh thật (endpoint + góc).
  catmull_rom(pts, sub)  — Catmull-Rom CENTRIPETAL (α=0.5, Barry-Goldman): uốn cong
                           ĐI QUA mọi điểm đầu vào, không cusps/tự cắt ở góc gấp;
                           subdivision clamp 2..sub theo độ dài đoạn; điểm trùng →
                           fallback tuyến tính (không NaN); endpoint snap chính xác.
  smooth(pts, eps, sub)  — rdp rồi catmull_rom.

Đã test 20/20: proto-viettrang/ref-smoothing/experiment.lua (P3-REF, REF_EXIT=0).

@module viettrang.smoothing
--]]

local Smoothing = {}

local function dist(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

-- Ramer-Douglas-Peucker, iterative (explicit stack — no recursion overflow at 5000 pts).
-- eps: perpendicular distance to chord (screen px). Keeps endpoints + corners.
-- Q3: điểm giữ lại copy thêm `p` (taper) — p nil → field vắng → output y hệt cũ.
function Smoothing.rdp(pts, eps)
    local n = #pts
    local out = {}
    if n == 0 then return out end
    if n <= 2 or eps <= 0 then
        for i = 1, n do out[i] = { x = pts[i].x, y = pts[i].y, p = pts[i].p } end
        return out
    end
    local keep = { [1] = true, [n] = true }
    local stack = { { 1, n } }
    while #stack > 0 do
        local seg = table.remove(stack)
        local a, b = seg[1], seg[2]
        if b > a + 1 then
            local ax, ay = pts[a].x, pts[a].y
            local bx, by = pts[b].x, pts[b].y
            local dx, dy = bx - ax, by - ay
            local len2 = dx * dx + dy * dy
            local maxd, idx = -1, -1
            if len2 == 0 then
                for i = a + 1, b - 1 do
                    local d = dist(pts[i], pts[a])
                    if d > maxd then maxd, idx = d, i end
                end
            else
                local len = math.sqrt(len2)
                local c = bx * ay - by * ax
                for i = a + 1, b - 1 do
                    local d = math.abs(dy * pts[i].x - dx * pts[i].y + c) / len
                    if d > maxd then maxd, idx = d, i end
                end
            end
            if maxd > eps then
                keep[idx] = true
                stack[#stack + 1] = { a, idx }
                stack[#stack + 1] = { idx, b }
            end
        end
    end
    for i = 1, n do
        if keep[i] then
            out[#out + 1] = { x = pts[i].x, y = pts[i].y, p = pts[i].p }
        end
    end
    return out
end

-- Centripetal Catmull-Rom (alpha=0.5) via Barry-Goldman pyramid.
-- Interpolates THROUGH every input point. max_sub clamp per segment (2..max_sub).
-- Duplicate-point segments (zero knot interval) fall back to linear.
-- Q3: mang `p` (taper) — interp TUYẾN TÍNH theo tham số đoạn (u∈[0,1]), KHÔNG dùng
-- weights CR cho scalar (overshoot); p nil ở input → output không p (y hệt cũ).
function Smoothing.catmull_rom(pts, max_sub)
    max_sub = max_sub or 10
    local n = #pts
    local out = {}
    if n == 0 then return out end
    out[1] = { x = pts[1].x, y = pts[1].y, p = pts[1].p }
    if n == 1 then return out end
    if n == 2 then
        out[2] = { x = pts[2].x, y = pts[2].y, p = pts[2].p }
        return out
    end
    -- extended control points: duplicate both ends
    local P = { pts[1] }
    for i = 1, n do P[#P + 1] = pts[i] end
    P[#P + 1] = pts[n]
    for i = 1, n - 1 do
        local p0, p1, p2, p3 = P[i], P[i + 1], P[i + 2], P[i + 3]
        local d01, d12, d23 = dist(p0, p1), dist(p1, p2), dist(p2, p3)
        local sub = math.max(2, math.min(max_sub, math.ceil(d12 / 2)))
        local pp1, pp2 = p1.p, p2.p
        local has_p = pp1 ~= nil and pp2 ~= nil
        if d01 == 0 or d12 == 0 or d23 == 0 then
            -- degenerate knots → linear fallback for this segment
            for j = 1, sub do
                local t = j / sub
                out[#out + 1] = {
                    x = p1.x + (p2.x - p1.x) * t,
                    y = p1.y + (p2.y - p1.y) * t,
                    p = has_p and (pp1 + (pp2 - pp1) * t) or nil,
                }
            end
        else
            local t0 = 0
            local t1 = t0 + math.sqrt(d01) -- alpha=0.5: knot increment = |dP|^0.5
            local t2 = t1 + math.sqrt(d12)
            local t3 = t2 + math.sqrt(d23)
            for j = 1, sub do
                if j == sub then
                    out[#out + 1] = { x = p2.x, y = p2.y, p = pp2 } -- snap exact endpoint
                else
                    local t = t1 + (t2 - t1) * j / sub
                    local a1x = ((t1 - t) * p0.x + (t - t0) * p1.x) / (t1 - t0)
                    local a1y = ((t1 - t) * p0.y + (t - t0) * p1.y) / (t1 - t0)
                    local a2x = ((t2 - t) * p1.x + (t - t1) * p2.x) / (t2 - t1)
                    local a2y = ((t2 - t) * p1.y + (t - t1) * p2.y) / (t2 - t1)
                    local a3x = ((t3 - t) * p2.x + (t - t2) * p3.x) / (t3 - t2)
                    local a3y = ((t3 - t) * p2.y + (t - t2) * p3.y) / (t3 - t2)
                    local b1x = ((t2 - t) * a1x + (t - t0) * a2x) / (t2 - t0)
                    local b1y = ((t2 - t) * a1y + (t - t0) * a2y) / (t2 - t0)
                    local b2x = ((t3 - t) * a2x + (t - t1) * a3x) / (t3 - t1)
                    local b2y = ((t3 - t) * a2y + (t - t1) * a3y) / (t3 - t1)
                    out[#out + 1] = {
                        x = ((t2 - t) * b1x + (t - t1) * b2x) / (t2 - t1),
                        y = ((t2 - t) * b1y + (t - t1) * b2y) / (t2 - t1),
                        p = has_p and (pp1 + (pp2 - pp1) * ((t - t1) / (t2 - t1))) or nil,
                    }
                end
            end
        end
    end
    return out
end

-- Pipeline đầy đủ: lọc jitter → uốn cong.
function Smoothing.smooth(pts, eps, max_sub)
    return Smoothing.catmull_rom(Smoothing.rdp(pts, eps), max_sub)
end

return Smoothing
