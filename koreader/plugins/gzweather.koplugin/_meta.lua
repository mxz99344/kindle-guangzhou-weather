local _ = require("gettext")
return {
    name = "gzweather",
    fullname = _("广州天气屏保"),
    description = _("定时从 GitHub 拉取广州天气屏保图片，并在锁屏状态下每 4 小时自动唤醒刷新。"),
    version = "1.1.0",
}
