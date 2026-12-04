# 广州天气 Kindle 锁屏屏保

专为 **Kindle Paperwhite 3 (1072 × 1448)** + **KOReader** 打造的云端生图天气锁屏方案：

- **自动生图**：GitHub Actions 每天北京时间 `06:07、10:07、14:07、18:07、22:07、02:07` 从 Open-Meteo 拉取广州实时天气、体感、湿度、风速、空气质量（AQI / PM2.5）、24 小时温度/降水概率趋势与 5 天预报，渲染为 `1072 × 1448` 8-bit 灰度 PNG 并发布到 GitHub Pages。
- **在线预览**：https://mxz99344.github.io/kindle-guangzhou-weather/
- **直链图片**：https://mxz99344.github.io/kindle-guangzhou-weather/weather.png
- **Kindle 插件**：`koreader/plugins/gzweather.koplugin/`，支持 RTC 硬件定时唤醒（北京时间 `06:15、10:15、14:15、18:15、22:15、02:15` 自动开 Wi-Fi 拉图并刷新锁屏，电量 ≤15% 自动暂停），也可在菜单「工具 → 广州天气屏保」中手动立即更新或触发 2 分钟唤醒测试。
