-- smoothing_ref.lua — REFERENCE IMPLEMENTATION for P3 (khảo sát, KHÔNG phải plugin code)
-- RDP iterative + centripetal Catmull-Rom (Barry-Goldman, alpha=0.5).
-- Spec source for HANDOVER-VIETTRANG-P3-SMOOTHING.md — tested by experiment.lua.

local S = {}

local function dist(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

-- Ramer-Douglas-Peucker, iterative (explicit stack — no recursion overflow at 5000 pts).
-- eps: perpendicular distance to chord (screen px). Keeps endpoints + corners.
function S.rdp(pts, eps)
    local n = #pts
    local out = {}
    if n == 0 then return out end
    if n <= 2 or eps <= 0 then
        for i = 1, n do out[i] = { x = pts[i].x, y = pts[i].y } end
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
        if keep[i] then out[#out + 1] = { x = pts[i].x, y = pts[i].y } end
    end
    return out
end

-- Centripetal Catmull-Rom (alpha=0.5) via Barry-Goldman pyramid.
-- Interpolates THROUGH every input point. max_sub clamp per segment (2..max_sub).
-- Duplicate-point segments (zero knot interval) fall back to linear.
function S.catmull_rom(pts, max_sub)
    max_sub = max_sub or 10
    local n = #pts
    local out = {}
    if n == 0 then return out end
    out[1] = { x = pts[1].x, y = pts[1].y }
    if n == 1 then return out end
    if n == 2 then
        out[2] = { x = pts[2].x, y = pts[2].y }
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
        if d01 == 0 or d12 == 0 or d23 == 0 then
            -- degenerate knots → linear fallback for this segment
            for j = 1, sub do
                local t = j / sub
                out[#out + 1] = { x = p1.x + (p2.x - p1.x) * t,
                                  y = p1.y + (p2.y - p1.y) * t }
            end
        else
            local t0 = 0
            local t1 = t0 + math.sqrt(d01) -- alpha=0.5: knot increment = |dP|^0.5
            local t2 = t1 + math.sqrt(d12)
            local t3 = t2 + math.sqrt(d23)
            for j = 1, sub do
                if j == sub then
                    out[#out + 1] = { x = p2.x, y = p2.y } -- snap exact endpoint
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
                    }
                end
            end
        end
    end
    return out
end

function S.smooth(pts, eps, max_sub)
    return S.catmull_rom(S.rdp(pts, eps), max_sub)
end

return S
