# 广州天气 Kindle 锁屏屏保

专为 **Kindle Paperwhite 3 (1072 × 1448)** + **KOReader** 打造的实时天气锁屏方案：

- **端上实时渲染（主链路，v2.0.0）**：Kindle 插件 `gzweather.koplugin` 每 4 小时（北京时间 `06:15、10:15、14:15、18:15、22:15、02:15`）通过硬件 RTC 自动唤醒并静默联网，直接请求 Open-Meteo 获取广州实时天气与空气质量，在 Kindle 本机用 KOReader `BlitBuffer` 渲染成 `1072 × 1448` 8-bit 灰度 PNG 后重新休眠（电量 ≤15% 自动暂停）。
- **云端生图兜底（GitHub Actions + Pages）**：在 [update-weather.yml](.github/workflows/update-weather.yml) 定时渲染发布静态图片，当端上直连异常时自动回退拉取：
  - 在线预览：https://mxz99344.github.io/kindle-guangzhou-weather/
  - 直链图片：https://mxz99344.github.io/kindle-guangzhou-weather/weather.png
