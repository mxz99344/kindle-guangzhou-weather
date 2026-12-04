#!/usr/bin/env python3
"""Generate a 1072x1448 8-bit grayscale weather lock-screen PNG for Kindle Paperwhite 3."""

from __future__ import annotations

import argparse
import html as html_lib
import json
import math
import os
import time
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

from PIL import Image, ImageDraw, ImageFont

WIDTH = 1072
HEIGHT = 1448
CITY_ZH = "广州"
CITY_EN = "GUANGZHOU"
LATITUDE = 23.1291
LONGITUDE = 113.2644

FORECAST_URL = (
    "https://api.open-meteo.com/v1/forecast"
    f"?latitude={LATITUDE}&longitude={LONGITUDE}"
    "&current=temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m"
    "&hourly=temperature_2m,precipitation_probability,weather_code"
    "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"
    "&timezone=Asia%2FShanghai&forecast_days=5"
)

AQI_URL = (
    "https://air-quality-api.open-meteo.com/v1/air-quality"
    f"?latitude={LATITUDE}&longitude={LONGITUDE}"
    "&current=pm2_5,us_aqi&timezone=Asia%2FShanghai"
)

WEEKDAYS_ZH = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
WEEKDAYS_FULL_ZH = ["星期一", "星期二", "星期三", "星期四", "星期五", "星期六", "星期日"]

WMO_LABELS = {
    0: "晴",
    1: "大部晴朗",
    2: "多云",
    3: "阴",
    45: "有雾",
    48: "冻雾",
    51: "毛毛雨",
    53: "细雨",
    55: "浓雾细雨",
    56: "冻毛毛雨",
    57: "冻细雨",
    61: "小雨",
    63: "中雨",
    65: "大雨",
    66: "冻小雨",
    67: "冻大雨",
    71: "小雪",
    73: "中雪",
    75: "大雪",
    77: "米雪",
    80: "小阵雨",
    81: "阵雨",
    82: "强阵雨",
    85: "阵雪",
    86: "强阵雪",
    95: "雷阵雨",
    96: "雷雨伴冰雹",
    99: "强雷雨冰雹",
}


def fetch_json(url: str, retries: int = 3, timeout: int = 15) -> dict[str, Any]:
    last_err: Exception | None = None
    for attempt in range(1, retries + 1):
        try:
            req = urllib.request.Request(
                url,
                headers={"User-Agent": "kindle-guangzhou-weather/1.0"},
            )
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return json.loads(resp.read().decode("utf-8"))
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as exc:
            last_err = exc
            if attempt < retries:
                time.sleep(2 * attempt)
    raise RuntimeError(f"Failed to fetch {url}: {last_err}")


def find_font_spec(bold: bool = False) -> tuple[str, int]:
    candidates = (
        [
            "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc",
            "/usr/share/fonts/noto-cjk/NotoSansCJK-Bold.ttc",
            "/usr/share/fonts/truetype/noto/NotoSansCJK-Bold.ttc",
            r"C:\Windows\Fonts\msyhbd.ttc",
            r"C:\Windows\Fonts\simhei.ttf",
        ]
        if bold
        else [
            "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
            "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
            "/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc",
            r"C:\Windows\Fonts\msyh.ttc",
            r"C:\Windows\Fonts\simsun.ttc",
        ]
    )
    for path in candidates:
        if not os.path.exists(path):
            continue
        if path.lower().endswith(".ttc"):
            # Prefer Simplified Chinese face inside Noto CJK TTC collections.
            for idx in range(0, 6):
                try:
                    f = ImageFont.truetype(path, 24, index=idx)
                    name = " ".join(str(x) for x in f.getname()).upper()
                    if "SC" in name or "CHINESE" in name or "YAHEI" in name:
                        return path, idx
                except Exception:
                    break
            return path, 0
        return path, 0
    raise FileNotFoundError(f"No suitable CJK font found (bold={bold})")


class FontBank:
    def __init__(self) -> None:
        self.bold_path, self.bold_idx = find_font_spec(bold=True)
        self.reg_path, self.reg_idx = find_font_spec(bold=False)
        self._cache: dict[tuple[bool, int], ImageFont.FreeTypeFont] = {}

    def get(self, size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
        key = (bold, size)
        if key not in self._cache:
            path = self.bold_path if bold else self.reg_path
            idx = self.bold_idx if bold else self.reg_idx
            self._cache[key] = ImageFont.truetype(path, size, index=idx)
        return self._cache[key]


def wmo_kind(code: int) -> str:
    if code == 0:
        return "sun"
    if code in (1, 2):
        return "partly_cloudy"
    if code == 3:
        return "cloud"
    if code in (45, 48):
        return "fog"
    if code in (51, 53, 55, 56, 57, 61, 80):
        return "rain_light"
    if code in (63, 65, 66, 67, 81, 82):
        return "rain_heavy"
    if code in (71, 73, 75, 77, 85, 86):
        return "snow"
    if code in (95, 96, 99):
        return "thunder"
    return "cloud"


def draw_sun(draw: ImageDraw.ImageDraw, cx: float, cy: float, r: float, stroke: int, fill: int | None = None) -> None:
    if fill is not None:
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=fill, outline=0, width=stroke)
    else:
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), outline=0, width=stroke)
    ray_in = r * 1.32
    ray_out = r * 1.72
    for i in range(8):
        ang = math.radians(i * 45)
        x1 = cx + math.cos(ang) * ray_in
        y1 = cy + math.sin(ang) * ray_in
        x2 = cx + math.cos(ang) * ray_out
        y2 = cy + math.sin(ang) * ray_out
        draw.line((x1, y1, x2, y2), fill=0, width=stroke)


def draw_cloud(draw: ImageDraw.ImageDraw, cx: float, cy: float, w: float, stroke: int, fill: int = 235) -> None:
    # Draw overlapping circles and flat base to form a crisp e-ink cloud.
    h = w * 0.56
    left = cx - w * 0.45
    right = cx + w * 0.45
    base_y = cy + h * 0.35
    # Fill body
    draw.ellipse((cx - w * 0.44, base_y - w * 0.36, cx - w * 0.08, base_y), fill=fill)
    draw.ellipse((cx - w * 0.25, base_y - w * 0.54, cx + w * 0.20, base_y - w * 0.08), fill=fill)
    draw.ellipse((cx + w * 0.06, base_y - w * 0.38, cx + w * 0.44, base_y), fill=fill)
    draw.rectangle((cx - w * 0.27, base_y - w * 0.28, cx + w * 0.27, base_y), fill=fill)
    # Crisp outline arcs
    draw.arc((cx - w * 0.44, base_y - w * 0.36, cx - w * 0.08, base_y), 90, 275, fill=0, width=stroke)
    draw.arc((cx - w * 0.25, base_y - w * 0.54, cx + w * 0.20, base_y - w * 0.08), 175, 355, fill=0, width=stroke)
    draw.arc((cx + w * 0.06, base_y - w * 0.38, cx + w * 0.44, base_y), 270, 90, fill=0, width=stroke)
    draw.line((left + w * 0.18, base_y, right - w * 0.18, base_y), fill=0, width=stroke)


def draw_weather_icon(draw: ImageDraw.ImageDraw, code: int, cx: float, cy: float, size: float) -> None:
    kind = wmo_kind(code)
    stroke = max(2, round(size / 26))
    if kind == "sun":
        draw_sun(draw, cx, cy, size * 0.23, stroke, fill=242)
    elif kind == "partly_cloudy":
        draw_sun(draw, cx - size * 0.14, cy - size * 0.15, size * 0.15, max(2, stroke - 1), fill=245)
        draw_cloud(draw, cx + size * 0.05, cy + size * 0.08, size * 0.72, stroke, fill=255)
    elif kind == "cloud":
        draw_cloud(draw, cx + size * 0.08, cy - size * 0.06, size * 0.62, max(2, stroke - 1), fill=220)
        draw_cloud(draw, cx - size * 0.04, cy + size * 0.08, size * 0.76, stroke, fill=255)
    elif kind == "fog":
        draw_cloud(draw, cx, cy - size * 0.10, size * 0.72, stroke, fill=245)
        for idx in range(3):
            y = cy + size * (0.19 + idx * 0.11)
            draw.line((cx - size * 0.30, y, cx + size * 0.30, y), fill=0, width=max(2, stroke - 1))
    elif kind in ("rain_light", "rain_heavy"):
        draw_cloud(draw, cx, cy - size * 0.12, size * 0.76, stroke, fill=242)
        drops = 3 if kind == "rain_light" else 4
        span = size * 0.46
        for i in range(drops):
            dx = cx - span / 2 + (span / max(1, drops - 1)) * i
            y1 = cy + size * 0.17
            y2 = cy + size * (0.34 if kind == "rain_light" else 0.39)
            draw.line((dx, y1, dx - size * 0.06, y2), fill=0, width=max(2, stroke - 1))
    elif kind == "thunder":
        draw_cloud(draw, cx, cy - size * 0.13, size * 0.76, stroke, fill=225)
        bolt = [
            (cx + size * 0.03, cy + size * 0.10),
            (cx - size * 0.10, cy + size * 0.26),
            (cx + size * 0.01, cy + size * 0.26),
            (cx - size * 0.08, cy + size * 0.43),
            (cx + size * 0.13, cy + size * 0.21),
            (cx + size * 0.02, cy + size * 0.21),
        ]
        draw.polygon(bolt, fill=0)
    elif kind == "snow":
        draw_cloud(draw, cx, cy - size * 0.12, size * 0.76, stroke, fill=245)
        r = max(2, round(size * 0.032))
        for dx_frac, dy_frac in [(-0.20, 0.22), (0.0, 0.30), (0.20, 0.22)]:
            px = cx + size * dx_frac
            py = cy + size * dy_frac
            draw.ellipse((px - r, py - r, px + r, py + r), fill=0)


def aqi_label(us_aqi: float | None) -> tuple[str, str]:
    if us_aqi is None:
        return "暂无", "--"
    v = int(round(us_aqi))
    if v <= 50:
        grade = "优"
    elif v <= 100:
        grade = "良"
    elif v <= 150:
        grade = "轻度"
    elif v <= 200:
        grade = "中度"
    else:
        grade = "重度"
    return grade, str(v)


def text_width(draw: ImageDraw.ImageDraw, text: str, font: ImageFont.FreeTypeFont) -> float:
    box = draw.textbbox((0, 0), text, font=font)
    return float(box[2] - box[0])


def render_weather(forecast: dict[str, Any], aqi: dict[str, Any] | None, output_path: Path) -> None:
    img = Image.new("L", (WIDTH, HEIGHT), 255)
    draw = ImageDraw.Draw(img)
    fonts = FontBank()

    margin = 56
    inner_w = WIDTH - margin * 2

    tz_sh = timezone(timedelta(hours=8))
    now_sh = datetime.now(tz_sh)

    current = forecast["current"]
    daily = forecast["daily"]
    hourly = forecast["hourly"]

    cur_temp = round(current["temperature_2m"])
    cur_app = round(current["apparent_temperature"])
    cur_hum = round(current["relative_humidity_2m"])
    cur_wind = round(current["wind_speed_10m"], 1)
    cur_code = int(current["weather_code"])
    cur_label = WMO_LABELS.get(cur_code, "多云")

    today_max = round(daily["temperature_2m_max"][0])
    today_min = round(daily["temperature_2m_min"][0])

    aqi_cur = (aqi or {}).get("current", {})
    us_aqi_val = aqi_cur.get("us_aqi")
    pm25_val = aqi_cur.get("pm2_5")
    aqi_grade, aqi_num_str = aqi_label(us_aqi_val)
    pm25_str = f"{round(pm25_val)}" if pm25_val is not None else "--"

    # 1. Header (y = 48 .. 152)
    draw.text((margin, 44), CITY_ZH, font=fonts.get(64, bold=True), fill=0)
    city_w = text_width(draw, CITY_ZH, fonts.get(64, bold=True))
    draw.text((margin + city_w + 18, 76), CITY_EN, font=fonts.get(22, bold=True), fill=95)

    date_str = f"{now_sh.year}年{now_sh.month:02d}月{now_sh.day:02d}日 {WEEKDAYS_FULL_ZH[now_sh.weekday()]}"
    upd_str = f"更新于 {now_sh.strftime('%H:%M')}"
    f_date = fonts.get(28, bold=True)
    f_upd = fonts.get(22, bold=False)
    draw.text((WIDTH - margin - text_width(draw, date_str, f_date), 52), date_str, font=f_date, fill=0)
    draw.text((WIDTH - margin - text_width(draw, upd_str, f_upd), 94), upd_str, font=f_upd, fill=90)
    draw.line((margin, 142, WIDTH - margin, 142), fill=0, width=4)

    # 2. Hero Current Weather (y = 164 .. 470)
    draw_weather_icon(draw, cur_code, margin + 150, 308, 235)

    temp_str = f"{cur_temp}°"
    f_temp = fonts.get(186, bold=True)
    temp_x = 415
    draw.text((temp_x, 152), temp_str, font=f_temp, fill=0)

    f_cond = fonts.get(46, bold=True)
    f_hl = fonts.get(30, bold=False)
    draw.text((temp_x + 8, 366), cur_label, font=f_cond, fill=0)
    hl_str = f"今日最高 {today_max}°   最低 {today_min}°"
    draw.text((temp_x + 8, 428), hl_str, font=f_hl, fill=70)

    # 3. 4-Column Metric Cards (y = 496 .. 638)
    cards = [
        ("体感温度", f"{cur_app}°C", "舒适度参考"),
        ("相对湿度", f"{cur_hum}%", "实时湿度"),
        ("地面风速", f"{cur_wind} km/h", "10米风速"),
        ("空气质量", aqi_grade, f"AQI {aqi_num_str} · PM2.5 {pm25_str}"),
    ]
    gap = 18
    card_w = (inner_w - gap * 3) / 4
    card_y1, card_y2 = 498, 636
    f_c_title = fonts.get(22, bold=False)
    f_c_val = fonts.get(36, bold=True)
    f_c_sub = fonts.get(18, bold=False)

    for idx, (title, val, sub) in enumerate(cards):
        x1 = margin + idx * (card_w + gap)
        x2 = x1 + card_w
        draw.rounded_rectangle((x1, card_y1, x2, card_y2), radius=14, fill=248, outline=0, width=2)
        draw.text((x1 + 20, card_y1 + 16), title, font=f_c_title, fill=85)
        draw.text((x1 + 20, card_y1 + 52), val, font=f_c_val, fill=0)
        draw.text((x1 + 20, card_y1 + 104), sub, font=f_c_sub, fill=95)

    # 4. 24-Hour Temperature & Rain Trend (y = 672 .. 995)
    draw.text((margin, 672), "未来 24 小时温度趋势", font=fonts.get(28, bold=True), fill=0)
    chart_x1, chart_y1 = margin, 718
    chart_x2, chart_y2 = WIDTH - margin, 988
    draw.rounded_rectangle((chart_x1, chart_y1, chart_x2, chart_y2), radius=16, fill=255, outline=0, width=2)

    hourly_times: list[str] = hourly["time"]
    hourly_temps: list[float] = hourly["temperature_2m"]
    hourly_rain: list[float] = hourly["precipitation_probability"]

    now_hour_prefix = now_sh.strftime("%Y-%m-%dT%H:00")
    start_idx = 0
    for i, ts in enumerate(hourly_times):
        if ts >= now_hour_prefix:
            start_idx = i
            break

    sample_indices = [min(start_idx + step * 3, len(hourly_times) - 1) for step in range(8)]
    pts_time = [hourly_times[i][11:16] for i in sample_indices]
    pts_temp = [round(hourly_temps[i]) for i in sample_indices]
    pts_rain = [round(hourly_rain[i] or 0) for i in sample_indices]

    t_min = min(pts_temp)
    t_max = max(pts_temp)
    t_span = max(4, t_max - t_min)

    plot_left = chart_x1 + 66
    plot_right = chart_x2 - 66
    plot_top = chart_y1 + 56
    plot_bottom = chart_y2 - 74

    # Subtle horizontal guide lines
    for frac in (0.0, 0.5, 1.0):
        gy = plot_top + (plot_bottom - plot_top) * frac
        draw.line((chart_x1 + 24, gy, chart_x2 - 24, gy), fill=220, width=1)

    coords: list[tuple[float, float]] = []
    f_pt_temp = fonts.get(24, bold=True)
    f_pt_time = fonts.get(21, bold=False)
    f_pt_rain = fonts.get(17, bold=False)

    for i in range(len(sample_indices)):
        px = plot_left + (plot_right - plot_left) * (i / (len(sample_indices) - 1))
        norm = (pts_temp[i] - t_min) / t_span
        py = plot_bottom - norm * (plot_bottom - plot_top)
        coords.append((px, py))

        # Rain bar along bottom if >= 15%
        rp = pts_rain[i]
        if rp >= 15:
            bar_h = max(8, int(36 * (rp / 100.0)))
            draw.rectangle((px - 14, plot_bottom + 6 - bar_h, px + 14, plot_bottom + 6), fill=190)

    if len(coords) >= 2:
        draw.line(coords, fill=0, width=5, joint="curve")

    for i, (px, py) in enumerate(coords):
        draw.ellipse((px - 7, py - 7, px + 7, py + 7), fill=255, outline=0, width=4)
        lbl = f"{pts_temp[i]}°"
        lw = text_width(draw, lbl, f_pt_temp)
        draw.text((px - lw / 2, py - 38), lbl, font=f_pt_temp, fill=0)

        tlbl = pts_time[i]
        tw = text_width(draw, tlbl, f_pt_time)
        draw.text((px - tw / 2, chart_y2 - 58), tlbl, font=f_pt_time, fill=40)

        if pts_rain[i] >= 15:
            rlbl = f"雨{pts_rain[i]}%"
            rw = text_width(draw, rlbl, f_pt_rain)
            draw.text((px - rw / 2, chart_y2 - 30), rlbl, font=f_pt_rain, fill=85)

    # 5. 5-Day Forecast (y = 1018 .. 1364)
    draw.text((margin, 1018), "未来 5 天预报", font=fonts.get(28, bold=True), fill=0)
    box_y1, box_y2 = 1062, 1366
    draw.rounded_rectangle((margin, box_y1, WIDTH - margin, box_y2), radius=16, fill=255, outline=0, width=2)

    all_d_min = min(round(x) for x in daily["temperature_2m_min"])
    all_d_max = max(round(x) for x in daily["temperature_2m_max"])
    all_span = max(1, all_d_max - all_d_min)

    row_h = (box_y2 - box_y1) / 5
    f_day = fonts.get(25, bold=True)
    f_d_cond = fonts.get(23, bold=False)
    f_d_rain = fonts.get(20, bold=False)
    f_d_temp = fonts.get(25, bold=True)

    for idx in range(5):
        ry1 = box_y1 + idx * row_h
        cy = ry1 + row_h / 2
        if idx > 0:
            draw.line((margin + 22, ry1, WIDTH - margin - 22, ry1), fill=215, width=1)

        d_dt = datetime.strptime(daily["time"][idx], "%Y-%m-%d")
        if idx == 0:
            d_name = "今天"
        elif idx == 1:
            d_name = "明天"
        else:
            d_name = WEEKDAYS_ZH[d_dt.weekday()]
        d_sub = f"{d_dt.month:02d}/{d_dt.day:02d}"

        draw.text((margin + 28, cy - 16), f"{d_name}  {d_sub}", font=f_day, fill=0)

        d_code = int(daily["weather_code"][idx])
        draw_weather_icon(draw, d_code, margin + 275, cy, 42)
        d_label = WMO_LABELS.get(d_code, "多云")
        draw.text((margin + 318, cy - 15), d_label, font=f_d_cond, fill=20)

        d_rain = round(daily["precipitation_probability_max"][idx] or 0)
        rain_str = f"雨 {d_rain}%" if d_rain >= 15 else ""
        if rain_str:
            draw.text((margin + 475, cy - 13), rain_str, font=f_d_rain, fill=85)

        d_min = round(daily["temperature_2m_min"][idx])
        d_max = round(daily["temperature_2m_max"][idx])

        min_str = f"{d_min}°"
        max_str = f"{d_max}°"
        bar_x1 = margin + 628
        bar_x2 = WIDTH - margin - 92
        draw.text((bar_x1 - 58, cy - 16), min_str, font=f_d_temp, fill=65)
        draw.text((bar_x2 + 16, cy - 16), max_str, font=f_d_temp, fill=0)

        # Background range track
        track_y1, track_y2 = cy - 6, cy + 6
        draw.rounded_rectangle((bar_x1, track_y1, bar_x2, track_y2), radius=6, fill=225)
        fill_x1 = bar_x1 + (bar_x2 - bar_x1) * ((d_min - all_d_min) / all_span)
        fill_x2 = bar_x1 + (bar_x2 - bar_x1) * ((d_max - all_d_min) / all_span)
        if fill_x2 - fill_x1 < 12:
            fill_x2 = min(bar_x2, fill_x1 + 12)
        draw.rounded_rectangle((fill_x1, track_y1, fill_x2, track_y2), radius=6, fill=30)

    # 6. Footer (y = 1384 .. 1424)
    sunrise = daily["sunrise"][0][11:16]
    sunset = daily["sunset"][0][11:16]
    f_foot = fonts.get(20, bold=False)
    draw.line((margin, 1384, WIDTH - margin, 1384), fill=180, width=1)
    draw.text((margin, 1396), f"日出 {sunrise}  ·  日落 {sunset}", font=f_foot, fill=80)
    right_foot = "Open-Meteo · 06:15起每4小时更新"
    draw.text((WIDTH - margin - text_width(draw, right_foot, f_foot), 1396), right_foot, font=f_foot, fill=80)

    output_path.parent.mkdir(parents=True, exist_ok=True)
    img.save(output_path, format="PNG", optimize=True)


def write_preview_html(html_path: Path, updated_at: str) -> None:
    html_path.parent.mkdir(parents=True, exist_ok=True)
    escaped_time = html_lib.escape(updated_at)
    content = f"""<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <meta http-equiv="refresh" content="600" />
  <title>广州天气 Kindle 屏保预览</title>
  <style>
    body {{
      margin: 0;
      padding: 24px;
      background: #ecece8;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
      display: flex;
      flex-direction: column;
      align-items: center;
      gap: 12px;
      color: #222;
    }}
    .frame {{
      background: #181818;
      padding: 18px;
      border-radius: 18px;
      box-shadow: 0 14px 40px rgba(0,0,0,.18);
    }}
    img {{
      display: block;
      width: min(536px, 90vw);
      height: auto;
      background: #fff;
    }}
    .meta {{
      font-size: 14px;
      color: #555;
    }}
  </style>
</head>
<body>
  <div class="frame">
    <img src="./weather.png" alt="广州天气 Kindle 屏保" />
  </div>
  <div class="meta">1072 × 1448 灰度屏保 · 最近生成：{escaped_time} · <a href="./weather.png">原图直链</a></div>
</body>
</html>
"""
    html_path.write_text(content, encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate Kindle weather screensaver PNG.")
    parser.add_argument("--output", default="dist/weather.png", help="Output PNG path")
    parser.add_argument("--html", default="", help="Optional preview HTML path")
    args = parser.parse_args()

    forecast = fetch_json(FORECAST_URL)
    aqi: dict[str, Any] | None = None
    try:
        aqi = fetch_json(AQI_URL, retries=2, timeout=10)
    except Exception:
        aqi = None

    out = Path(args.output)
    render_weather(forecast, aqi, out)
    if args.html:
        tz_sh = timezone(timedelta(hours=8))
        write_preview_html(Path(args.html), datetime.now(tz_sh).strftime("%Y-%m-%d %H:%M:%S GMT+8"))


if __name__ == "__main__":
    main()
