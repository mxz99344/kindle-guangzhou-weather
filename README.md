# 广州天气 Kindle 锁屏屏保

专为 **Kindle Paperwhite 3 (1072 × 1448)** + **KOReader** 打造的云端生图天气锁屏方案：

- **自动生图**：GitHub Actions 每小时（每小时第 7 分钟）从 Open-Meteo 拉取广州实时天气、体感、湿度、风速、空气质量（AQI / PM2.5）、24 小时温度/降水概率趋势与 5 天预报，渲染为 `1072 × 1448` 8-bit 灰度 PNG 并发布到 GitHub Pages。
- **在线预览**：`https://mxz99344.github.io/kindle-guangzhou-weather/`
- **直链图片**：`https://mxz99344.github.io/kindle-guangzhou-weather/weather.png`
- **Kindle 插件**：`koreader/plugins/gzweather.koplugin/`，连网自动更新或点击菜单「工具 → 广州天气屏保 → 立即更新广州天气屏保」。
