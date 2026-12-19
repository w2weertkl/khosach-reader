-- experiment.lua — đo đạc kiểm chứng reference smoothing cho plan P3 (host, Lua 5.1)
-- Chạy: lua5.1 experiment.lua  (cwd /tmp/opencode/p3-ref)
local S = require("smoothing_ref")

local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1; print("PASS  " .. name)
    else failed = failed + 1; print("FAIL  " .. name .. (detail and ("  -- " .. tostring(detail)) or "")) end
end

local function bbox(pts)
    local minx, miny = math.huge, math.huge
    local maxx, maxy = -math.huge, -math.huge
    for _, p in ipairs(pts) do
        if p.x < minx then minx = p.x end
        if p.x > maxx then maxx = p.x end
        if p.y < miny then miny = p.y end
        if p.y > maxy then maxy = p.y end
    end
    return minx, miny, maxx, maxy
end

local function maxgap(pts)
    local m = 0
    for i = 1, #pts - 1 do
        local dx, dy = pts[i+1].x - pts[i].x, pts[i+1].y - pts[i].y
        local d = math.sqrt(dx*dx + dy*dy)
        if d > m then m = d end
    end
    return m
end

----------------------------------------------------------------
-- 1. RDP
----------------------------------------------------------------
local line = {}
for i = 0, 100 do line[#line+1] = { x = i * 3, y = 7 } end
local r = S.rdp(line, 1)
check("rdp: thẳng 101 điểm → 2", #r == 2, #r)

local jitter = {}
for i = 0, 200 do jitter[#jitter+1] = { x = i * 2, y = (i % 2 == 0) and 1 or -1 } end
local r1 = S.rdp(jitter, 1)
check("rdp: ε=1 KHÔNG khử jitter ±1 xen kẽ (deviation=2>ε) — bài học chọn ε", #r1 > 100, #r1)
r = S.rdp(jitter, 2)
check("rdp: jitter ±1px ε=2 → gom còn 2 đầu", #r <= 4, #r)

-- jitter bất quy tắc (thực tế hơn): random ±1 trên đường thẳng, ε=2
math.randomseed(7)
local jit2 = {}
for i = 0, 300 do jit2[#jit2+1] = { x = i * 2, y = (math.random() * 2 - 1) } end
local r2 = S.rdp(jit2, 2)
check("rdp: jitter random ±1 ε=2 → gom mạnh (≤6)", #r2 <= 6, #r2)

-- góc nhỏ THẬT (hook 5px) phải giữ ở ε=2
local hook = { {x=0,y=0}, {x=40,y=0}, {x=40,y=5}, {x=80,y=5} }
local rh = S.rdp(hook, 2)
check("rdp: hook thật 5px GIỮ ở ε=2 (≥3 đỉnh)", #rh >= 3, #rh)

local corner = { {x=0,y=0}, {x=50,y=0}, {x=50,y=50} }
for i = 1, 49 do table.insert(corner, 2, { x = i, y = 0 }) end
r = S.rdp(corner, 1)
local has_corner = false
for _, p in ipairs(r) do if p.x == 50 and p.y == 0 then has_corner = true end end
check("rdp: góc nhọn thật GIỮ đỉnh", has_corner and #r == 3, #r)

check("rdp: endpoint giữ", r[1].x == 0 and r[1].y == 0 and r[#r].x == 50 and r[#r].y == 50)
check("rdp: 0/1/2 điểm không crash",
    #S.rdp({}, 1) == 0 and #S.rdp({{x=1,y=2}}, 1) == 1
    and #S.rdp({{x=1,y=2},{x=9,y=9}}, 1) == 2)
local same = S.rdp(line, 0)
check("rdp: ε=0 giữ nguyên", #same == #line)

local big = {}
for i = 1, 5000 do big[i] = { x = i * 0.7, y = math.sin(i / 9) * 40 + (i % 3) - 1 } end
local ok_big, rb = pcall(S.rdp, big, 1)
check("rdp: 5000 điểm không tràn stack", ok_big and #rb <= 5000 and #rb >= 2, ok_big and #rb or rb)

----------------------------------------------------------------
-- 2. Catmull-Rom: nội suy + degenerate
----------------------------------------------------------------
local shape = { {x=0,y=0}, {x=30,y=10}, {x=55,y=-20}, {x=90,y=5}, {x=120,y=40} }
local path = S.catmull_rom(shape, 10)
local max_err = 0
for _, p in ipairs(shape) do
    local best = math.huge
    for _, q in ipairs(path) do
        local d = math.sqrt((p.x-q.x)^2 + (p.y-q.y)^2)
        if d < best then best = d end
    end
    if best > max_err then max_err = best end
end
check("cr: ĐI QUA mọi điểm gốc (sai số < 1e-6)", max_err < 1e-6, max_err)
check("cr: 2 điểm → thẳng 2 điểm", #S.catmull_rom({{x=0,y=0},{x=10,y=10}}, 10) == 2)
check("cr: 0/1 điểm", #S.catmull_rom({}, 10) == 0 and #S.catmull_rom({{x=5,y=5}}, 10) == 1)

local dup = { {x=0,y=0}, {x=0,y=0}, {x=10,y=0}, {x=10,y=0}, {x=20,y=5} }
local ok_dup, pd = pcall(S.catmull_rom, dup, 10)
local finite = true
if ok_dup then for _, p in ipairs(pd) do
    if p.x ~= p.x or p.y ~= p.y or math.abs(p.x) == math.huge then finite = false end
end end
check("cr: điểm trùng → fallback tuyến tính, không NaN", ok_dup and finite and #pd > 2)

local long2 = { {x=0,y=0}, {x=100,y=0}, {x=200,y=0} }
local pl = S.catmull_rom(long2, 10)
check("cr: subdivision clamp ≤10/đoạn (200px → ≤21 điểm)", #pl <= 21, #pl)

----------------------------------------------------------------
-- 3. Không tự cắt trong đoạn (góc gấp adversarial)
----------------------------------------------------------------
local function seg_intersect(p1, p2, p3, p4)
    local function cross(o, a, b)
        return (a.x-o.x)*(b.y-o.y) - (a.y-o.y)*(b.x-o.x)
    end
    local d1, d2 = cross(p3, p4, p1), cross(p3, p4, p2)
    local d3, d4 = cross(p1, p2, p3), cross(p1, p2, p4)
    return ((d1 > 0 and d2 < 0) or (d1 < 0 and d2 > 0))
       and ((d3 > 0 and d4 < 0) or (d3 < 0 and d4 > 0))
end

local function self_intersect(pts)
    for i = 1, #pts - 1 do
        for j = i + 2, #pts - 1 do
            if seg_intersect(pts[i], pts[i+1], pts[j], pts[j+1]) then return true end
        end
    end
    return false
end

-- zigzag góc gần 180° (đảo hướng gắt), nhiều biên độ
local worst_self = false
for _, amp in ipairs({ 5, 20, 60 }) do
    local zz = {}
    for i = 0, 12 do
        zz[#zz+1] = { x = i * 15, y = (i % 2 == 0) and amp or -amp }
    end
    -- kiểm từng đoạn CR riêng (lý thuyết centripetal: không tự cắt TRONG đoạn)
    local P = { zz[1] }
    for i = 1, #zz do P[#P+1] = zz[i] end
    P[#P+1] = zz[#zz]
    for i = 1, #zz - 1 do
        local seg_pts = { P[i], P[i+1], P[i+2], P[i+3] }
        local sp = S.catmull_rom(seg_pts, 10)
        if self_intersect(sp) then worst_self = true end
    end
end
check("cr centripetal: không tự cắt trong đoạn (zigzag 5/20/60px)", not worst_self)

----------------------------------------------------------------
-- 4. Overshoot vs margin ceil(maxgap/3) — đo thống kê
----------------------------------------------------------------
math.randomseed(42)
local worst_ratio, worst_over, worst_case = 0, 0, ""
local violations = 0
local total_cases = 0

local function test_overshoot(pts, label)
    local mg = maxgap(pts)
    if mg == 0 then return end
    local margin = math.ceil(mg / 3)
    local pth = S.smooth(pts, 2, 10)
    local ax, ay, bx, by = bbox(pts)
    local cx, cy, dx, dy = bbox(pth)
    local over = math.max(0, ax - cx, ay - cy, dx - bx, dy - by)
    total_cases = total_cases + 1
    if over > margin + 0.5 then -- +0.5 dung sai floor của renderer
        violations = violations + 1
        if over - margin > worst_over then
            worst_over = over - margin
            worst_case = label
        end
    end
    local ratio = over / mg
    if ratio > worst_ratio then worst_ratio = ratio end
end

-- random walks: bước 2..80px, góc đổi gắt
for trial = 1, 400 do
    local pts = { { x = 0, y = 0 } }
    local ang = math.random() * 2 * math.pi
    local n = math.random(4, 120)
    for i = 2, n do
        ang = ang + (math.random() - 0.5) * 2.8 -- tới ±160° đổi hướng
        local step = 2 + math.random() * 78
        pts[i] = { x = pts[i-1].x + math.cos(ang) * step,
                   y = pts[i-1].y + math.sin(ang) * step }
    end
    for _, z in ipairs({ 1, 1.5, 3 }) do
        local scaled = {}
        for i, p in ipairs(pts) do scaled[i] = { x = p.x * z, y = p.y * z } end
        test_overshoot(scaled, "random" .. trial .. "z" .. z)
    end
end

-- structured adversarial
local sparse_zz = {}
for i = 0, 10 do sparse_zz[#sparse_zz+1] = { x = i * 70, y = (i % 2 == 0) and 80 or -80 } end
test_overshoot(sparse_zz, "sparse-zigzag-70/80")
local cluster_jump = { {x=0,y=0},{x=2,y=1},{x=1,y=3},{x=3,y=2},{x=200,y=150},{x=202,y=151},{x=201,y=153} }
test_overshoot(cluster_jump, "cluster+jump-200")
local spike = { {x=0,y=0},{x=100,y=0},{x=100,y=2},{x=100,y=0},{x=200,y=0} }
test_overshoot(spike, "spike-2px")

check("overshoot: margin ceil(maxgap/3)+0.5 phủ MỌI case (" .. total_cases .. " case, 400 random ×3 zoom + 3 structured)",
    violations == 0, violations .. " vi phạm, worst=" .. worst_over .. " @ " .. worst_case)
print(string.format("      overshoot worst ratio = %.4f × maxgap (lý thuyết bound ~1/6=0.1667; margin 1/3=0.3333)", worst_ratio))

----------------------------------------------------------------
-- 5. Ngân sách stamp (draw_segments steps = max(|dx|,|dy|)/đoạn)
----------------------------------------------------------------
local function stamp_count(pts)
    local c = 0
    for i = 1, #pts - 1 do
        local dx = math.abs(pts[i+1].x - pts[i].x)
        local dy = math.abs(pts[i+1].y - pts[i].y)
        local s = math.max(dx, dy)
        c = c + (s < 1 and 1 or math.floor(s)) + 1
    end
    return c + (#pts > 0 and 1 or 0)
end

local hand = {}
for i = 1, 5000 do
    hand[i] = { x = i * 0.8, y = 200 + math.sin(i / 7) * 60 + math.sin(i / 3) * 8 }
end
local raw_stamps = stamp_count(hand)
local simp = S.rdp(hand, 2)
local smooth_path = S.catmull_rom(simp, 10)
local smooth_stamps = stamp_count(smooth_path)
local circles = #simp
check("perf: stamp mượt ≤ 1.5× stamp thô + đỉnh (5000 điểm)",
    smooth_stamps <= raw_stamps * 1.5 + circles, smooth_stamps .. " vs " .. raw_stamps)
print(string.format("      5000 điểm → rdp còn %d, path %d điểm, stamps %d (thô %d), circles %d",
    #simp, #smooth_path, smooth_stamps, raw_stamps, circles))

----------------------------------------------------------------
-- 6. Thời gian (host tham khảo — máy mới chốt) + determinism
----------------------------------------------------------------
local t0 = os.clock()
for _ = 1, 5 do S.smooth(hand, 2, 10) end
local dt = (os.clock() - t0) / 5
print(string.format("      smooth 5000 điểm: %.1f ms/lần (host Lua5.1, tham khảo)", dt * 1000))
check("perf: smooth 5000 điểm < 100ms host", dt < 0.1, dt)

local p1 = S.smooth(hand, 2, 10)
local p2 = S.smooth(hand, 2, 10)
local identical = #p1 == #p2
if identical then
    for i = 1, #p1 do
        if p1[i].x ~= p2[i].x or p1[i].y ~= p2[i].y then identical = false break end
    end
end
check("determinism: cùng input → output GIỐNG HỆT (live==committed)", identical)

print(string.rep("-", 60))
print(string.format("P3-REF: %d PASS, %d FAIL", passed, failed))
os.exit(failed == 0 and 0 or 1)
