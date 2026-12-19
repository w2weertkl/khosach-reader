--[[--
    Đồng hồ + thời tiết — mô-đun ô lớn (QSL7/QSL8).

    Vì sao thay Lịch: banner "7 kỳ quan" 450x190 quá nhỏ, khó coi trên Tab8C.
    Đồng hồ số lớn đọc được từ xa; thời tiết lấy từ Open-Meteo (không cần key),
    cache trong store riêng, có icon nắng/mây/mưa vẽ bằng bb (không asset).

    Chỉ dùng ctx (DACTAC-API-SLOT-V1):
      paint  : giờ HH:MM + thứ/ngày + khối thời tiết (icon + nhiệt độ + cảm giác/
               độ ẩm/gió/mưa giờ tới) — chỉ đọc cache, KHÔNG gọi mạng.
      onTick : cập nhật giờ mỗi phút; cache cũ hơn ttl → tải lại.
      onTap  : chạm → tải lại thời tiết ngay.
      reload : áp cấu hình (city/unit/ttl) từ menu Cài đặt rồi tải lại.
    Mạng chạy qua ctx.net.fetch_json trong hàng defer, timeout ~4s.
--]]--

local M = {}

local _ok_log, _logger = pcall(require, "logger")
local function dlog(...)
    if _ok_log and _logger and _logger.info then
        _logger.info("dongho:", ...)
    end
end

M.CITIES = {
    hanoi = { name = "Hà Nội", lat = 21.0285, lon = 105.8542 },
    hcm   = { name = "TP. Hồ Chí Minh", lat = 10.8231, lon = 106.6297 },
    danang = { name = "Đà Nẵng", lat = 16.0544, lon = 108.2022 },
    hue   = { name = "Huế", lat = 16.4637, lon = 107.5909 },
    cantho = { name = "Cần Thơ", lat = 10.0452, lon = 105.7469 },
}
M.DEFAULT_CITY = "hanoi"
M.DEFAULT_UNIT = "C"
M.DEFAULT_TTL = 3600

local WEEKDAY = {
    [0] = "Chủ nhật", [1] = "Thứ Hai", [2] = "Thứ Ba", [3] = "Thứ Tư",
    [4] = "Thứ Năm", [5] = "Thứ Sáu", [6] = "Thứ Bảy",
}

-- Mã thời tiết WMO → chữ Việt ngắn (Open-Meteo weather_code).
local WMO = {
    [0] = "Trời quang", [1] = "Ít mây", [2] = "Ít mây", [3] = "Nhiều mây",
    [45] = "Sương mù", [48] = "Sương mù",
    [51] = "Mưa phùn", [53] = "Mưa phùn", [55] = "Mưa phùn",
    [56] = "Mưa phùn lạnh", [57] = "Mưa phùn lạnh",
    [61] = "Mưa nhẹ", [63] = "Mưa", [65] = "Mưa to",
    [66] = "Mưa lạnh", [67] = "Mưa lạnh",
    [71] = "Tuyết nhẹ", [73] = "Tuyết", [75] = "Tuyết dày", [77] = "Tuyết hạt",
    [80] = "Mưa rào", [81] = "Mưa rào", [82] = "Mưa rào to",
    [85] = "Mưa tuyết", [86] = "Mưa tuyết",
    [95] = "Sấm sét", [96] = "Sấm sét, mưa đá", [99] = "Sấm sét, mưa đá",
}

local function weather_text(code)
    if code == nil then return "—" end
    return WMO[tonumber(code)] or "—"
end

local function round_temp(v)
    v = tonumber(v)
    if v == nil then return nil end
    return math.floor(v + 0.5)
end

-- QSL9d (04/12): ctx.text vẽ 1 dòng, KHÔNG wrap → chữ to hơn dễ tràn mép ô
-- (dòng dài nhất: "Cảm giác 26° · Ẩm 88%", "23°C · Sấm sét, mưa đá").
-- Tự hạ cỡ (−2/lần) tới khi vừa max_w; đo không được thì giữ nguyên cỡ.
local function fit_size(ctx, bb, text, size, max_w, min_size)
    min_size = min_size or 18
    if not text or text == "" or not size or size <= min_size then
        return size
    end
    while size > min_size do
        local tw = ctx.text(bb, 0, 0, text, {
            size = size, face = "cfont", measure = true, bold = true,
        })
        if not tw or tw == 0 then return size end -- đo lỗi → giữ nguyên
        if tw <= max_w then return size end
        size = size - 2
    end
    return min_size
end

local function is_rain(code)
    code = tonumber(code) or 0
    return (code >= 51 and code <= 67) or (code >= 80 and code <= 82)
        or (code >= 95 and code <= 99)
end

local function is_snow(code)
    code = tonumber(code) or 0
    return (code >= 71 and code <= 77) or code == 85 or code == 86
end

local function is_sun(code)
    code = tonumber(code) or 0
    return code == 0 or code == 1
end

--------------------------------------------------------------------------------
-- Icon vẽ bằng bb (không cần asset): nắng / mây / mưa / tuyết.
--------------------------------------------------------------------------------
local function icon_sun(bb, x, y, s, c)
    local cx, cy = x + math.floor(s / 2), y + math.floor(s / 2)
    local r = math.max(6, math.floor(s * 0.20))
    pcall(bb.paintCircle, bb, cx, cy, r, c)
    local len = math.max(6, math.floor(s * 0.15))
    local t = math.max(3, math.floor(s * 0.055))
    pcall(bb.paintRect, bb, cx - math.floor(t / 2), y + 1, t, len, c)
    pcall(bb.paintRect, bb, cx - math.floor(t / 2), y + s - len - 1, t, len, c)
    pcall(bb.paintRect, bb, x + 1, cy - math.floor(t / 2), len, t, c)
    pcall(bb.paintRect, bb, x + s - len - 1, cy - math.floor(t / 2), len, t, c)
    local d = math.floor(s * 0.16)
    pcall(bb.paintRect, bb, x + d, y + d, t, t, c)
    pcall(bb.paintRect, bb, x + s - d - t, y + d, t, t, c)
    pcall(bb.paintRect, bb, x + d, y + s - d - t, t, t, c)
    pcall(bb.paintRect, bb, x + s - d - t, y + s - d - t, t, t, c)
end

local function icon_cloud(bb, x, y, s, c)
    local by = y + math.floor(s * 0.52)
    pcall(bb.paintRect, bb, x + math.floor(s * 0.16), by,
        math.floor(s * 0.68), math.floor(s * 0.24), c)
    pcall(bb.paintCircle, bb, x + math.floor(s * 0.30),
        y + math.floor(s * 0.48), math.floor(s * 0.16), c)
    pcall(bb.paintCircle, bb, x + math.floor(s * 0.50),
        y + math.floor(s * 0.40), math.floor(s * 0.22), c)
    pcall(bb.paintCircle, bb, x + math.floor(s * 0.70),
        y + math.floor(s * 0.50), math.floor(s * 0.16), c)
end

local function icon_rain(bb, x, y, s, c)
    icon_cloud(bb, x, y, s, c)
    local t = math.max(3, math.floor(s * 0.05))
    for i = 0, 2 do
        pcall(bb.paintRect, bb,
            x + math.floor(s * (0.28 + i * 0.17)), y + math.floor(s * 0.80),
            t, math.floor(s * 0.13), c)
    end
end

local function icon_snow(bb, x, y, s, c)
    icon_cloud(bb, x, y, s, c)
    local d = math.max(4, math.floor(s * 0.06))
    for i = 0, 2 do
        pcall(bb.paintRect, bb,
            x + math.floor(s * (0.30 + i * 0.17)), y + math.floor(s * 0.82),
            d, d, c)
    end
end

local function draw_icon(ctx, bb, x, y, s, code)
    if not bb or not bb.paintRect then return end
    local c = ctx.theme and ctx.theme.fg or 0x22
    if is_snow(code) then
        icon_snow(bb, x, y, s, c)
    elseif is_rain(code) then
        icon_rain(bb, x, y, s, c)
    elseif is_sun(code) then
        icon_sun(bb, x, y, s, c)
    else
        icon_cloud(bb, x, y, s, c)
    end
end

--------------------------------------------------------------------------------
-- Cấu hình (store riêng của mô-đun; menu Cài đặt ghi qua reload)
--------------------------------------------------------------------------------
function M.config(ctx)
    local c = ctx.store:readSetting("city", M.DEFAULT_CITY)
    if not M.CITIES[c] then c = M.DEFAULT_CITY end
    M._city = c
    local u = ctx.store:readSetting("unit", M.DEFAULT_UNIT)
    M._unit = (u == "F") and "F" or "C"
    M._ttl = tonumber(ctx.store:readSetting("ttl", M.DEFAULT_TTL)) or M.DEFAULT_TTL
end

function M.init(ctx)
    M.config(ctx)
    M._wx = ctx.store:readSetting("wx", nil)
    if type(M._wx) ~= "table" then M._wx = nil end
    M._busy = false
    M._now = os.time()
    dlog("init city=" .. tostring(M._city) .. " unit=" .. tostring(M._unit)
        .. " wx=" .. tostring(M._wx ~= nil))
end

local function build_url()
    local city = M.CITIES[M._city] or M.CITIES[M.DEFAULT_CITY]
    local url = "https://api.open-meteo.com/v1/forecast"
        .. "?latitude=" .. tostring(city.lat)
        .. "&longitude=" .. tostring(city.lon)
        .. "&current=temperature_2m,apparent_temperature,relative_humidity_2m"
        .. ",wind_speed_10m,weather_code"
        .. "&hourly=precipitation_probability"
        .. "&daily=temperature_2m_max,temperature_2m_min"
        .. "&timezone=Asia%2FBangkok&forecast_days=1"
    if M._unit == "F" then
        url = url .. "&temperature_unit=fahrenheit&wind_speed_unit=mph"
    end
    return url
end

function M.refresh(ctx)
    if M._busy then return end
    M._busy = true
    if not (ctx.net and type(ctx.net.fetch_json) == "function") then
        M._busy = false
        return
    end
    ctx.net.fetch_json(build_url(), 4, function(data, _err)
        M._busy = false
        if type(data) ~= "table" or type(data.current) ~= "table" then return end
        local daily = type(data.daily) == "table" and data.daily or {}
        local hh = tonumber(os.date("%H")) or 0
        local hourly = type(data.hourly) == "table" and data.hourly or {}
        local pops = hourly.precipitation_probability
        local pop = type(pops) == "table" and tonumber(pops[hh + 1]) or nil
        local wx = {
            t = os.time(),
            temp = round_temp(data.current.temperature_2m),
            code = tonumber(data.current.weather_code),
            feels = round_temp(data.current.apparent_temperature),
            hum = tonumber(data.current.relative_humidity_2m),
            wind = tonumber(data.current.wind_speed_10m),
            pop = pop,
            max = round_temp(daily.temperature_2m_max and daily.temperature_2m_max[1]),
            min = round_temp(daily.temperature_2m_min and daily.temperature_2m_min[1]),
        }
        if wx.temp == nil then
            dlog("cb temp=nil — bỏ")
            return
        end
        M._wx = wx
        dlog("cb temp=" .. tostring(wx.temp) .. " code=" .. tostring(wx.code)
            .. " feels=" .. tostring(wx.feels) .. " hum=" .. tostring(wx.hum)
            .. " wind=" .. tostring(wx.wind) .. " pop=" .. tostring(wx.pop))
        ctx.store:saveSetting("wx", wx)
        if ctx.store.flush then pcall(ctx.store.flush, ctx.store) end
        ctx.invalidate()
    end)
end

-- Menu Cài đặt gọi sau khi đổi cấu hình: áp ngay + tải lại.
function M.reload(ctx, cfg)
    if type(cfg) == "table" then
        if cfg.city and M.CITIES[cfg.city] then M._city = cfg.city end
        if cfg.unit == "C" or cfg.unit == "F" then M._unit = cfg.unit end
        if cfg.ttl then M._ttl = tonumber(cfg.ttl) or M._ttl end
        ctx.store:saveSetting("city", M._city)
        ctx.store:saveSetting("unit", M._unit)
        ctx.store:saveSetting("ttl", M._ttl)
        if ctx.store.flush then pcall(ctx.store.flush, ctx.store) end
    else
        M.config(ctx)
    end
    M._wx = nil
    M.refresh(ctx)
    ctx.invalidate()
    return true
end

function M.onTick(ctx, now)
    M._now = tonumber(now) or os.time()
    local age = M._now - (M._wx and tonumber(M._wx.t) or M._now)
    if not M._wx or not M._wx.t or age > (M._ttl or M.DEFAULT_TTL) then
        M.refresh(ctx)
    end
    return true
end

function M.onTap(ctx, _tx, _ty)
    M.refresh(ctx)
    return true
end

function M.paint(ctx, bb, x, y, w, h)
    local th = ctx.theme
    local now = os.date("*t", M._now or os.time())
    local time_str = string.format("%02d:%02d", now.hour or 0, now.min or 0)
    local date_str = string.format("%s, %02d/%02d/%04d",
        WEEKDAY[now.wday] or "", now.day or 0, now.month or 0, now.year or 0)

    -- QSL9: khối 1/3 dọc 576px / ngang 420px → cỡ chữ co theo CẢ w và h.
    -- QSL9d (04/12): thời tiết "nhìn được nhưng chưa rõ" → tăng thêm ~30-40%
    --   detail 28→40 (dọc) / 24→29 (ngang) · temp 48→62 / 36→52 · icon 80→96
    --   / 63→79 · city = detail+4 (bản cũ +2). Đồng hồ (big) giữ nguyên.
    local big = math.floor(math.min(w * 0.30, h * 0.20))
    if big < 72 then big = 72 end
    if big > 150 then big = 150 end
    local date_s = math.floor(math.min(w * 0.085, h * 0.060))
    if date_s < 24 then date_s = 24 end
    if date_s > 34 then date_s = 34 end
    local detail_s = math.floor(math.min(w * 0.100, h * 0.070))
    if detail_s < 28 then detail_s = 28 end
    if detail_s > 42 then detail_s = 42 end
    local temp_s = math.floor(math.min(w * 0.155, h * 0.125))
    if temp_s < 40 then temp_s = 40 end
    if temp_s > 66 then temp_s = 66 end
    local icon_s = math.floor(math.min(w * 0.24, h * 0.19))
    if icon_s < 60 then icon_s = 60 end
    if icon_s > 100 then icon_s = 100 end
    local city_s = detail_s + 4

    -- Đo trước (measure) để canh giữa CẢ KHỐI theo chiều dọc, không dồn lên đầu.
    local _, time_h = ctx.text(bb, x, 0, time_str, {
        size = big, face = "cfont", color = th.fg,
        align = "center", width = w, measure = true,
    })
    local _, date_h = ctx.text(bb, x, 0, date_str, {
        size = date_s, face = "cfont", color = th.mid,
        align = "center", width = w, measure = true,
    })
    time_h = time_h or big
    date_h = date_h or date_s

    local wx = M._wx
    local city_h, temp_h, d1_h, wind_h, pop_h, max_h = 0, 0, 0, 0, 0, 0
    local parts = {}
    local wind_line, pop_line, max_line
    if wx and wx.temp ~= nil then
        local unit = (M._unit == "F") and "°F" or "°C"
        if wx.feels ~= nil then
            parts[#parts + 1] = string.format("Cảm giác %d°", round_temp(wx.feels) or 0)
        end
        if wx.hum ~= nil then
            parts[#parts + 1] = string.format("Ẩm %d%%", math.floor(wx.hum + 0.5))
        end
        wind_line = (wx.wind ~= nil) and string.format("Gió %d %s",
            math.floor(wx.wind + 0.5), (M._unit == "F") and "mph" or "km/h") or nil
        pop_line = (wx.pop ~= nil) and string.format("Mưa %d%% giờ tới",
            math.floor(wx.pop + 0.5)) or nil
        max_line = (wx.max ~= nil and wx.min ~= nil) and string.format(
            "Cao %d° · Thấp %d°", round_temp(wx.max) or 0, round_temp(wx.min) or 0) or nil
        local city_name = M.CITIES[M._city] and M.CITIES[M._city].name or ""
        local temp_str = string.format("%d%s · %s",
            round_temp(wx.temp) or 0, unit, weather_text(wx.code))
        local parts_str = (#parts > 0) and table.concat(parts, " · ") or nil
        -- QSL9d: tự hạ cỡ cho vừa bề rộng còn lại (chữ vẽ từ x+12 → w-24;
        -- city/temp còn phải chừa cột icon bên trái) — kẻ to hơn thì tràn ô.
        local avail = w - 24
        local avail_icon = math.max(80, w - icon_s - 42)
        if parts_str then
            detail_s = fit_size(ctx, bb, parts_str, detail_s, avail, 24)
        end
        city_s = detail_s + 4
        city_s = fit_size(ctx, bb, city_name, city_s, avail_icon, 20)
        temp_s = fit_size(ctx, bb, temp_str, temp_s, avail_icon, 24)
        local _, ch = ctx.text(bb, 0, 0, city_name, {
            size = city_s, face = "cfont", color = th.mid, measure = true, bold = true,
        })
        city_h = ch or city_s
        local _, tph = ctx.text(bb, 0, 0, temp_str, {
            size = temp_s, face = "cfont", color = th.fg, measure = true, bold = true,
        })
        temp_h = tph or temp_s
        if parts_str then
            local _, hh = ctx.text(bb, 0, 0, parts_str, {
                size = detail_s, face = "cfont", color = th.mid, measure = true, bold = true,
            })
            d1_h = hh or detail_s
        end
        if wind_line then
            local _, hh = ctx.text(bb, 0, 0, wind_line, {
                size = detail_s, face = "cfont", color = th.mid, measure = true, bold = true,
            })
            wind_h = hh or detail_s
        end
        if pop_line then
            local _, hh = ctx.text(bb, 0, 0, pop_line, {
                size = detail_s, face = "cfont", color = th.mid, measure = true, bold = true,
            })
            pop_h = hh or detail_s
        end
        if max_line then
            local _, hh = ctx.text(bb, 0, 0, max_line, {
                size = detail_s, face = "cfont", color = th.mid, measure = true, bold = true,
            })
            max_h = hh or detail_s
        end
    else
        local _, eh = ctx.text(bb, 0, 0, "Thời tiết: —", {
            size = detail_s, face = "cfont", color = th.mid, measure = true,
        })
        d1_h = eh or detail_s
    end

    -- Chiều cao khối nội dung: giờ + ngày + khối thời tiết.
    local gap1 = math.max(10, math.floor(h * 0.024))
    local gap2 = math.max(10, math.floor(h * 0.040))
    local head_h = math.max(icon_s, city_h + 6 + temp_h)
    local block_h
    if wx and wx.temp ~= nil then
        block_h = head_h + 10 + d1_h
            + ((wind_h > 0) and (4 + wind_h) or 0)
            + ((pop_h > 0) and (4 + pop_h) or 0)
            + ((max_h > 0) and (8 + max_h) or 0)
    else
        block_h = d1_h
    end
    local total_h = time_h + gap1 + date_h + gap2 + block_h
    local top = y + math.floor((h - total_h) / 2)
    if top < y + 6 then top = y + 6 end

    local ty = top
    local _, tht = ctx.text(bb, x, ty, time_str, {
        size = big, face = "cfont", color = th.fg,
        align = "center", width = w,
    })
    ty = ty + (tht or time_h) + gap1
    local _, hdt = ctx.text(bb, x, ty, date_str, {
        size = date_s, face = "cfont", color = th.mid,
        align = "center", width = w,
    })

    -- Khối thời tiết (đã đo ở trên → chữ to, canh giữa khối).
    local wy = ty + (hdt or date_h) + gap2
    if wx and wx.temp ~= nil then
        local ix = x + 12
        local iy = wy + math.floor(math.max(0, head_h - icon_s) / 2)
        draw_icon(ctx, bb, ix, iy, icon_s, wx.code)
        local tx = ix + icon_s + 18
        local tw = x + w - tx - 12
        if tw < 120 then tw = 120 end
        ctx.text(bb, tx, wy, M.CITIES[M._city].name, {
            size = city_s, face = "cfont", color = th.mid,
            align = "left", width = tw, bold = true,
        })
        ctx.text(bb, tx, wy + city_h + 6,
            string.format("%d%s · %s", round_temp(wx.temp) or 0,
                (M._unit == "F") and "°F" or "°C", weather_text(wx.code)), {
                size = temp_s, face = "cfont", color = th.fg,
                align = "left", width = tw, bold = true,
            })
        local dy = wy + head_h + 10
        if #parts > 0 then
            ctx.text(bb, x + 12, dy, table.concat(parts, " · "), {
                size = detail_s, face = "cfont", color = th.mid,
                align = "left", width = w - 24, bold = true,
            })
            dy = dy + d1_h + 4
        end
        if wind_line then
            ctx.text(bb, x + 12, dy, wind_line, {
                size = detail_s, face = "cfont", color = th.mid,
                align = "left", width = w - 24, bold = true,
            })
            dy = dy + wind_h + 4
        end
        if pop_line then
            ctx.text(bb, x + 12, dy, pop_line, {
                size = detail_s, face = "cfont", color = th.mid,
                align = "left", width = w - 24, bold = true,
            })
            dy = dy + pop_h + 4
        end
        if max_line then
            ctx.text(bb, x, dy + 4, max_line, {
                size = detail_s, face = "cfont", color = th.mid,
                align = "center", width = w, bold = true,
            })
        end
    else
        ctx.text(bb, x, wy, "Thời tiết: —", {
            size = detail_s, face = "cfont", color = th.mid,
            align = "center", width = w,
        })
    end
end

function M.onHide(_ctx)
end

return M
