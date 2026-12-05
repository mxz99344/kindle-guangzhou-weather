local BlitBuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local RenderText = require("ui/rendertext")

local Screen = Device.screen
local Color8 = BlitBuffer.Color8

local WIDTH = 1072
local HEIGHT = 1448

local WeatherRender = {}

local WEEKDAYS_FULL_ZH = { "星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六" }
local WEEKDAYS_SHORT_ZH = { "周日", "周一", "周二", "周三", "周四", "周五", "周六" }

local WMO_LABELS = {
    [0] = "晴",
    [1] = "大部晴朗",
    [2] = "多云",
    [3] = "阴",
    [45] = "有雾",
    [48] = "冻雾",
    [51] = "毛毛雨",
    [53] = "细雨",
    [55] = "浓雾细雨",
    [56] = "冻毛毛雨",
    [57] = "冻细雨",
    [61] = "小雨",
    [63] = "中雨",
    [65] = "大雨",
    [66] = "冻小雨",
    [67] = "冻大雨",
    [71] = "小雪",
    [73] = "中雪",
    [75] = "大雪",
    [77] = "米雪",
    [80] = "小阵雨",
    [81] = "阵雨",
    [82] = "强阵雨",
    [85] = "阵雪",
    [86] = "强阵雪",
    [95] = "雷阵雨",
    [96] = "雷雨伴冰雹",
    [99] = "强雷雨冰雹",
}

local function round(v)
    return math.floor((v or 0) + 0.5)
end

local function getScaleFactor()
    local s = Screen:scaleBySize(100) / 100
    if not s or s <= 0 then
        return 1
    end
    return s
end

local function getFacePx(scale, px)
    local unscaled = math.max(8, math.floor(px / scale + 0.5))
    return Font:getFace("cfont", unscaled)
end

local function measureWidth(face, text, bold)
    local size = RenderText:sizeUtf8Text(0, WIDTH, face, text, true, bold)
    return size and size.x or 0
end

local function drawText(bb, scale, x, top_y, text, px, bold, gray)
    local face = getFacePx(scale, px)
    local baseline = math.floor(top_y + px * 0.82)
    RenderText:renderUtf8Text(bb, round(x), baseline, face, text, true, bold, Color8(gray or 0))
    return measureWidth(face, text, bold)
end

local function drawTextRight(bb, scale, right_x, top_y, text, px, bold, gray)
    local face = getFacePx(scale, px)
    local w = measureWidth(face, text, bold)
    local baseline = math.floor(top_y + px * 0.82)
    RenderText:renderUtf8Text(bb, round(right_x - w), baseline, face, text, true, bold, Color8(gray or 0))
end

local function drawTextCenter(bb, scale, center_x, top_y, text, px, bold, gray)
    local face = getFacePx(scale, px)
    local w = measureWidth(face, text, bold)
    local baseline = math.floor(top_y + px * 0.82)
    RenderText:renderUtf8Text(bb, round(center_x - w / 2), baseline, face, text, true, bold, Color8(gray or 0))
end

local function fillCircle(bb, cx, cy, r, gray)
    local ix, iy, ir = round(cx), round(cy), math.max(1, round(r))
    local c = Color8(gray or 0)
    bb:paintCircle(ix, iy, ir, c)
    if ir >= 2 then
        bb:paintRect(ix - 1, iy - 1, 3, 3, c)
    end
end

local function strokeCircle(bb, cx, cy, r, stroke, gray)
    local ix, iy, ir = round(cx), round(cy), math.max(1, round(r))
    local iw = math.max(1, math.min(ir, round(stroke)))
    bb:paintCircle(ix, iy, ir, Color8(gray or 0), iw)
end

local function drawLine(bb, x1, y1, x2, y2, thickness, gray)
    local dx = x2 - x1
    local dy = y2 - y1
    local dist = math.sqrt(dx * dx + dy * dy)
    local steps = math.max(1, math.ceil(dist))
    local r = math.max(1, math.floor((thickness or 2) / 2))
    local c = Color8(gray or 0)
    if r <= 1 then
        for i = 0, steps do
            local t = i / steps
            bb:paintRect(round(x1 + dx * t), round(y1 + dy * t), math.max(1, round(thickness or 2)), math.max(1, round(thickness or 2)), c)
        end
    else
        for i = 0, steps do
            local t = i / steps
            fillCircle(bb, x1 + dx * t, y1 + dy * t, r, gray or 0)
        end
    end
end

local function wmoKind(code)
    if code == 0 then
        return "sun"
    elseif code == 1 or code == 2 then
        return "partly_cloudy"
    elseif code == 3 then
        return "cloud"
    elseif code == 45 or code == 48 then
        return "fog"
    elseif code == 51 or code == 53 or code == 55 or code == 56 or code == 57 or code == 61 or code == 80 then
        return "rain_light"
    elseif code == 63 or code == 65 or code == 66 or code == 67 or code == 81 or code == 82 then
        return "rain_heavy"
    elseif code == 71 or code == 73 or code == 75 or code == 77 or code == 85 or code == 86 then
        return "snow"
    elseif code == 95 or code == 96 or code == 99 then
        return "thunder"
    end
    return "cloud"
end

local function drawSun(bb, cx, cy, r, stroke, fill_gray)
    if fill_gray ~= nil then
        fillCircle(bb, cx, cy, r, fill_gray)
    end
    strokeCircle(bb, cx, cy, r, stroke, 0)
    local ray_in = r * 1.32
    local ray_out = r * 1.72
    for i = 0, 7 do
        local ang = math.rad(i * 45)
        local x1 = cx + math.cos(ang) * ray_in
        local y1 = cy + math.sin(ang) * ray_in
        local x2 = cx + math.cos(ang) * ray_out
        local y2 = cy + math.sin(ang) * ray_out
        drawLine(bb, x1, y1, x2, y2, stroke, 0)
    end
end

local function drawCloud(bb, cx, cy, w, stroke, fill_gray)
    local h = w * 0.56
    local base_y = cy + h * 0.35
    local fg = fill_gray or 245

    -- Outer black silhouette circles + inner fill for crisp scalable e-ink cloud
    local c1x, c1y, r1 = cx - w * 0.26, base_y - w * 0.18, w * 0.18
    local c2x, c2y, r2 = cx - w * 0.02, base_y - w * 0.31, w * 0.23
    local c3x, c3y, r3 = cx + w * 0.25, base_y - w * 0.19, w * 0.19
    local bx1, by1 = cx - w * 0.26, base_y - w * 0.24
    local bx2, by2 = cx + w * 0.25, base_y

    fillCircle(bb, c1x, c1y, r1, 0)
    fillCircle(bb, c2x, c2y, r2, 0)
    fillCircle(bb, c3x, c3y, r3, 0)
    bb:paintRect(round(bx1), round(by1), round(bx2 - bx1), round(by2 - by1), Color8(0))

    fillCircle(bb, c1x, c1y, math.max(1, r1 - stroke), fg)
    fillCircle(bb, c2x, c2y, math.max(1, r2 - stroke), fg)
    fillCircle(bb, c3x, c3y, math.max(1, r3 - stroke), fg)
    bb:paintRect(round(bx1), round(by1 + stroke), round(bx2 - bx1), round(by2 - by1 - stroke * 2), Color8(fg))
end

local function drawWeatherIcon(bb, code, cx, cy, size)
    local kind = wmoKind(code)
    local stroke = math.max(2, round(size / 26))
    if kind == "sun" then
        drawSun(bb, cx, cy, size * 0.23, stroke, 242)
    elseif kind == "partly_cloudy" then
        drawSun(bb, cx - size * 0.14, cy - size * 0.15, size * 0.15, math.max(2, stroke - 1), 245)
        drawCloud(bb, cx + size * 0.05, cy + size * 0.08, size * 0.72, stroke, 255)
    elseif kind == "cloud" then
        drawCloud(bb, cx + size * 0.08, cy - size * 0.06, size * 0.62, math.max(2, stroke - 1), 220)
        drawCloud(bb, cx - size * 0.04, cy + size * 0.08, size * 0.76, stroke, 255)
    elseif kind == "fog" then
        drawCloud(bb, cx, cy - size * 0.10, size * 0.72, stroke, 245)
        for idx = 0, 2 do
            local y = cy + size * (0.19 + idx * 0.11)
            drawLine(bb, cx - size * 0.30, y, cx + size * 0.30, y, math.max(2, stroke - 1), 0)
        end
    elseif kind == "rain_light" or kind == "rain_heavy" then
        drawCloud(bb, cx, cy - size * 0.12, size * 0.76, stroke, 242)
        local drops = (kind == "rain_light") and 3 or 4
        local span = size * 0.46
        for i = 0, drops - 1 do
            local dx = cx - span / 2 + (span / math.max(1, drops - 1)) * i
            local y1 = cy + size * 0.17
            local y2 = cy + size * ((kind == "rain_light") and 0.34 or 0.39)
            drawLine(bb, dx, y1, dx - size * 0.06, y2, math.max(2, stroke - 1), 0)
        end
    elseif kind == "thunder" then
        drawCloud(bb, cx, cy - size * 0.13, size * 0.76, stroke, 225)
        local bolt_w = math.max(3, round(stroke * 1.1))
        drawLine(bb, cx + size * 0.04, cy + size * 0.11, cx - size * 0.08, cy + size * 0.25, bolt_w, 0)
        drawLine(bb, cx - size * 0.08, cy + size * 0.25, cx + size * 0.06, cy + size * 0.25, bolt_w, 0)
        drawLine(bb, cx + size * 0.06, cy + size * 0.25, cx - size * 0.06, cy + size * 0.42, bolt_w, 0)
    elseif kind == "snow" then
        drawCloud(bb, cx, cy - size * 0.12, size * 0.76, stroke, 245)
        local r = math.max(2, round(size * 0.036))
        fillCircle(bb, cx - size * 0.20, cy + size * 0.23, r, 0)
        fillCircle(bb, cx, cy + size * 0.31, r, 0)
        fillCircle(bb, cx + size * 0.20, cy + size * 0.23, r, 0)
    end
end

local function aqiLabel(us_aqi)
    if type(us_aqi) ~= "number" then
        return "暂无", "--"
    end
    local v = round(us_aqi)
    local grade
    if v <= 50 then
        grade = "优"
    elseif v <= 100 then
        grade = "良"
    elseif v <= 150 then
        grade = "轻度"
    elseif v <= 200 then
        grade = "中度"
    else
        grade = "重度"
    end
    return grade, tostring(v)
end

local function renderToBuffer(bb, forecast, aqi, now_epoch)
    local scale = getScaleFactor()
    bb:fill(Color8(255))

    local margin = 56
    local inner_w = WIDTH - margin * 2
    local now_bj = os.date("!*t", now_epoch + 8 * 3600)

    local current = forecast.current or {}
    local daily = forecast.daily or {}
    local hourly = forecast.hourly or {}

    local cur_temp = round(current.temperature_2m)
    local cur_app = round(current.apparent_temperature)
    local cur_hum = round(current.relative_humidity_2m)
    local cur_wind = string.format("%.1f", current.wind_speed_10m or 0)
    local cur_code = math.floor(current.weather_code or 0)
    local cur_label = WMO_LABELS[cur_code] or "多云"

    local d_max_list = daily.temperature_2m_max or {}
    local d_min_list = daily.temperature_2m_min or {}
    local today_max = round(d_max_list[1] or cur_temp)
    local today_min = round(d_min_list[1] or cur_temp)

    local aqi_cur = (aqi and aqi.current) or {}
    local aqi_grade, aqi_num_str = aqiLabel(aqi_cur.us_aqi)
    local pm25_str = type(aqi_cur.pm2_5) == "number" and tostring(round(aqi_cur.pm2_5)) or "--"

    -- 1. Header (y = 44..144)
    local city_w = drawText(bb, scale, margin, 44, "广州", 64, true, 0)
    drawText(bb, scale, margin + city_w + 18, 76, "GUANGZHOU", 22, true, 95)

    local date_str = string.format(
        "%04d年%02d月%02d日 %s",
        now_bj.year,
        now_bj.month,
        now_bj.day,
        WEEKDAYS_FULL_ZH[now_bj.wday] or ""
    )
    local upd_str = string.format("更新于 %02d:%02d", now_bj.hour, now_bj.min)
    drawTextRight(bb, scale, WIDTH - margin, 52, date_str, 28, true, 0)
    drawTextRight(bb, scale, WIDTH - margin, 94, upd_str, 22, false, 90)
    bb:paintRect(margin, 140, inner_w, 4, Color8(0))

    -- 2. Hero Current Weather (y = 160..470)
    drawWeatherIcon(bb, cur_code, margin + 150, 308, 230)

    local temp_x = 415
    drawText(bb, scale, temp_x, 152, string.format("%d°", cur_temp), 180, true, 0)
    drawText(bb, scale, temp_x + 8, 366, cur_label, 44, true, 0)
    drawText(bb, scale, temp_x + 8, 428, string.format("今日最高 %d°   最低 %d°", today_max, today_min), 30, false, 70)

    -- 3. 4-Column Metric Cards (y = 498..636)
    local cards = {
        { "体感温度", string.format("%d°C", cur_app), "舒适度参考" },
        { "相对湿度", string.format("%d%%", cur_hum), "实时湿度" },
        { "地面风速", cur_wind .. " km/h", "10米风速" },
        { "空气质量", aqi_grade, string.format("AQI %s · PM2.5 %s", aqi_num_str, pm25_str) },
    }
    local gap = 18
    local card_w = (inner_w - gap * 3) / 4
    local card_y1, card_y2 = 498, 636
    local card_h = card_y2 - card_y1
    for idx = 1, 4 do
        local c = cards[idx]
        local x1 = round(margin + (idx - 1) * (card_w + gap))
        local cw = round(card_w)
        bb:paintRoundedRect(x1, card_y1, cw, card_h, Color8(248), 14)
        bb:paintBorder(x1, card_y1, cw, card_h, 2, Color8(0), 14)
        drawText(bb, scale, x1 + 20, card_y1 + 16, c[1], 22, false, 85)
        drawText(bb, scale, x1 + 20, card_y1 + 52, c[2], 36, true, 0)
        drawText(bb, scale, x1 + 20, card_y1 + 104, c[3], 18, false, 95)
    end

    -- 4. 24-Hour Trend Chart (y = 672..988)
    drawText(bb, scale, margin, 672, "未来 24 小时温度趋势", 28, true, 0)
    local chart_x1, chart_y1 = margin, 718
    local chart_x2, chart_y2 = WIDTH - margin, 988
    bb:paintRoundedRect(chart_x1, chart_y1, chart_x2 - chart_x1, chart_y2 - chart_y1, Color8(255), 16)
    bb:paintBorder(chart_x1, chart_y1, chart_x2 - chart_x1, chart_y2 - chart_y1, 2, Color8(0), 16)

    local hourly_times = hourly.time or {}
    local hourly_temps = hourly.temperature_2m or {}
    local hourly_rain = hourly.precipitation_probability or {}

    local now_prefix = string.format("%04d-%02d-%02dT%02d:00", now_bj.year, now_bj.month, now_bj.day, now_bj.hour)
    local start_idx = 1
    for i = 1, #hourly_times do
        if hourly_times[i] >= now_prefix then
            start_idx = i
            break
        end
    end

    local pts_time, pts_temp, pts_rain = {}, {}, {}
    local t_min, t_max = 999, -999
    for step = 0, 7 do
        local idx = math.min(start_idx + step * 3, #hourly_times)
        local ts = hourly_times[idx] or "0000-00-00T00:00"
        local temp = round(hourly_temps[idx] or cur_temp)
        local rain = round(hourly_rain[idx] or 0)
        pts_time[#pts_time + 1] = ts:sub(12, 16)
        pts_temp[#pts_temp + 1] = temp
        pts_rain[#pts_rain + 1] = rain
        if temp < t_min then t_min = temp end
        if temp > t_max then t_max = temp end
    end
    local t_span = math.max(4, t_max - t_min)

    local plot_left = chart_x1 + 66
    local plot_right = chart_x2 - 66
    local plot_top = chart_y1 + 56
    local plot_bottom = chart_y2 - 74

    for _, frac in ipairs({ 0.0, 0.5, 1.0 }) do
        local gy = round(plot_top + (plot_bottom - plot_top) * frac)
        bb:paintRect(chart_x1 + 24, gy, (chart_x2 - 24) - (chart_x1 + 24), 1, Color8(220))
    end

    local coords = {}
    for i = 1, #pts_temp do
        local px = plot_left + (plot_right - plot_left) * ((i - 1) / math.max(1, #pts_temp - 1))
        local norm = (pts_temp[i] - t_min) / t_span
        local py = plot_bottom - norm * (plot_bottom - plot_top)
        coords[i] = { px, py }

        local rp = pts_rain[i]
        if rp >= 15 then
            local bar_h = math.max(8, round(36 * (rp / 100.0)))
            bb:paintRect(round(px - 14), round(plot_bottom + 6 - bar_h), 28, bar_h, Color8(190))
        end
    end

    for i = 1, #coords - 1 do
        drawLine(bb, coords[i][1], coords[i][2], coords[i + 1][1], coords[i + 1][2], 5, 0)
    end

    for i = 1, #coords do
        local px, py = coords[i][1], coords[i][2]
        fillCircle(bb, px, py, 8, 255)
        strokeCircle(bb, px, py, 8, 4, 0)
        drawTextCenter(bb, scale, px, py - 38, string.format("%d°", pts_temp[i]), 24, true, 0)
        drawTextCenter(bb, scale, px, chart_y2 - 58, pts_time[i], 21, false, 40)
        if pts_rain[i] >= 15 then
            drawTextCenter(bb, scale, px, chart_y2 - 30, string.format("雨%d%%", pts_rain[i]), 17, false, 85)
        end
    end

    -- 5. 5-Day Forecast (y = 1018..1366)
    drawText(bb, scale, margin, 1018, "未来 5 天预报", 28, true, 0)
    local box_y1, box_y2 = 1062, 1366
    bb:paintRoundedRect(margin, box_y1, inner_w, box_y2 - box_y1, Color8(255), 16)
    bb:paintBorder(margin, box_y1, inner_w, box_y2 - box_y1, 2, Color8(0), 16)

    local d_dates = daily.time or {}
    local d_codes = daily.weather_code or {}
    local d_rains = daily.precipitation_probability_max or {}
    local days_count = math.min(5, #d_dates)

    local all_d_min, all_d_max = 999, -999
    for idx = 1, days_count do
        local mn = round(d_min_list[idx] or cur_temp)
        local mx = round(d_max_list[idx] or cur_temp)
        if mn < all_d_min then all_d_min = mn end
        if mx > all_d_max then all_d_max = mx end
    end
    local all_span = math.max(1, all_d_max - all_d_min)
    local row_h = (box_y2 - box_y1) / 5

    for idx = 1, days_count do
        local ry1 = box_y1 + (idx - 1) * row_h
        local cy = ry1 + row_h / 2
        if idx > 1 then
            bb:paintRect(margin + 22, round(ry1), inner_w - 44, 1, Color8(215))
        end

        local y_s, m_s, d_s = (d_dates[idx] or ""):match("^(%d+)%-(%d+)%-(%d+)$")
        local d_name = "今天"
        local d_sub = ""
        if y_s and m_s and d_s then
            d_sub = string.format("%02d/%02d", tonumber(m_s), tonumber(d_s))
            if idx == 1 then
                d_name = "今天"
            elseif idx == 2 then
                d_name = "明天"
            else
                local dt_ts = os.time({ year = tonumber(y_s), month = tonumber(m_s), day = tonumber(d_s), hour = 12 })
                local dt_t = os.date("*t", dt_ts)
                d_name = WEEKDAYS_SHORT_ZH[dt_t.wday] or ""
            end
        end

        drawText(bb, scale, margin + 28, cy - 16, d_name .. "  " .. d_sub, 25, true, 0)

        local d_code = math.floor(d_codes[idx] or 0)
        drawWeatherIcon(bb, d_code, margin + 275, cy, 42)
        drawText(bb, scale, margin + 318, cy - 15, WMO_LABELS[d_code] or "多云", 23, false, 20)

        local d_rain = round(d_rains[idx] or 0)
        if d_rain >= 15 then
            drawText(bb, scale, margin + 475, cy - 13, string.format("雨 %d%%", d_rain), 20, false, 85)
        end

        local d_min = round(d_min_list[idx] or cur_temp)
        local d_max = round(d_max_list[idx] or cur_temp)
        local bar_x1 = margin + 628
        local bar_x2 = WIDTH - margin - 92
        drawText(bb, scale, bar_x1 - 58, cy - 16, string.format("%d°", d_min), 25, true, 65)
        drawText(bb, scale, bar_x2 + 16, cy - 16, string.format("%d°", d_max), 25, true, 0)

        local track_y1 = round(cy - 6)
        bb:paintRoundedRect(bar_x1, track_y1, bar_x2 - bar_x1, 12, Color8(225), 6)
        local fill_x1 = round(bar_x1 + (bar_x2 - bar_x1) * ((d_min - all_d_min) / all_span))
        local fill_x2 = round(bar_x1 + (bar_x2 - bar_x1) * ((d_max - all_d_min) / all_span))
        if fill_x2 - fill_x1 < 12 then
            fill_x2 = math.min(bar_x2, fill_x1 + 12)
        end
        bb:paintRoundedRect(fill_x1, track_y1, fill_x2 - fill_x1, 12, Color8(30), 6)
    end

    -- 6. Footer (y = 1384..1424)
    local sunrise_list = daily.sunrise or {}
    local sunset_list = daily.sunset or {}
    local sunrise = (sunrise_list[1] and sunrise_list[1]:sub(12, 16)) or "--:--"
    local sunset = (sunset_list[1] and sunset_list[1]:sub(12, 16)) or "--:--"
    bb:paintRect(margin, 1384, inner_w, 1, Color8(180))
    drawText(bb, scale, margin, 1396, string.format("日出 %s  ·  日落 %s", sunrise, sunset), 20, false, 80)
    drawTextRight(bb, scale, WIDTH - margin, 1396, "Open-Meteo · 06:15起每4小时实时更新", 20, false, 80)
end

function WeatherRender.render(forecast, aqi, out_path, now_epoch)
    local bb = BlitBuffer.new(WIDTH, HEIGHT, BlitBuffer.TYPE_BB8)
    local ok, err = pcall(function()
        renderToBuffer(bb, forecast, aqi, now_epoch or os.time())
        bb:writePNG(out_path)
    end)
    bb:free()
    if not ok then
        error(err)
    end
    return true
end

return WeatherRender
