local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local JSON = require("json")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local socketutil = require("socketutil")
local _ = require("gettext")

local FORECAST_URL = "https://api.open-meteo.com/v1/forecast?latitude=23.1291&longitude=113.2644&current=temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m&hourly=temperature_2m,precipitation_probability,weather_code&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset&timezone=Asia%2FShanghai&forecast_days=5"
local AQI_URL = "https://air-quality-api.open-meteo.com/v1/air-quality?latitude=23.1291&longitude=113.2644&current=pm2_5,us_aqi&timezone=Asia%2FShanghai"
local IMAGE_URL = "https://mxz99344.github.io/kindle-guangzhou-weather/weather.png"
local SAVE_DIR = "/mnt/us/koreader/screensaver_gz"
local SAVE_FILE = SAVE_DIR .. "/weather.png"
local TMP_FILE = SAVE_DIR .. "/weather.png.tmp"
local TMP_JSON = SAVE_DIR .. "/weather.json.tmp"

-- Beijing Time (UTC+8) slots: 02:15, 06:15, 10:15, 14:15, 18:15, 22:15
local SLOTS_BJ = { 8100, 22500, 36900, 51300, 65700, 80100 }
local MIN_BATTERY = 15
local WATCHDOG_TIMEOUT = 65
local WIFI_SETTLE_DELAY = 7
local DOWNLOAD_MAX_ATTEMPTS = 4
local DOWNLOAD_RETRY_DELAY = 5

-- Module-level singleton state so FileManager & ReaderUI instances never double-schedule
local active_instance = nil
local active_rtc_cb = nil
local active_charging_cb = nil
local active_retry_cb = nil
local pending_test_delay = nil
local simulated_wakeup = false
local auto_refreshing = false
local downloading = false

local GZWeather = WidgetContainer:extend{
    name = "gzweather",
    is_doc_only = false,
}

local function getPowerd()
    return (Device.getPowerDevice and Device:getPowerDevice()) or Device.powerd
end

local function isOnExternalPower()
    local powerd = getPowerd()
    if not powerd then
        return false
    end
    local charging = powerd.isCharging and powerd:isCharging()
    local charged = powerd.isCharged and powerd:isCharged()
    return (charging or charged) and true or false
end

local function getBatteryPercent()
    local powerd = getPowerd()
    if powerd and powerd.getCapacity then
        local ok, cap = pcall(function()
            return powerd:getCapacity()
        end)
        if ok and type(cap) == "number" then
            return cap
        end
    end
    return nil
end

local function isWeatherScreensaverActive()
    return G_reader_settings:readSetting("screensaver_type") == "random_image"
        and G_reader_settings:readSetting("screensaver_dir") == SAVE_DIR
end

local function applyScreensaverSettings()
    G_reader_settings:saveSetting("screensaver_type", "random_image")
    G_reader_settings:saveSetting("screensaver_dir", SAVE_DIR)
    G_reader_settings:saveSetting("screensaver_show_message", false)
    G_reader_settings:saveSetting("screensaver_img_background", "white")
end

local function secondsUntilNextSlot(now_epoch)
    local bj = now_epoch + 8 * 3600
    local day_sec = bj % 86400
    for _, slot in ipairs(SLOTS_BJ) do
        if slot > day_sec + 120 then
            return slot - day_sec
        end
    end
    return (86400 - day_sec) + SLOTS_BJ[1]
end

local function formatBeijingTime(epoch)
    if not epoch then
        return _("未知")
    end
    return os.date("!%Y-%m-%d %H:%M", epoch + 8 * 3600)
end

local function clearRetryTimer()
    if active_retry_cb then
        UIManager:unschedule(active_retry_cb)
        active_retry_cb = nil
    end
end

local function clearScheduledWakeups()
    clearRetryTimer()
    if active_rtc_cb and Device.wakeup_mgr then
        pcall(function()
            Device.wakeup_mgr:removeTasks(nil, active_rtc_cb)
        end)
    end
    active_rtc_cb = nil

    if active_charging_cb then
        UIManager:unschedule(active_charging_cb)
        active_charging_cb = nil
    end
end

local function isValidPng(path)
    local attr = lfs.attributes(path)
    if not attr or attr.size < 8192 then
        return false
    end
    local f = io.open(path, "rb")
    if not f then
        return false
    end
    local sig = f:read(8)
    f:close()
    return sig == "\137PNG\r\n\26\n"
end

local function fetchWithLuaSec(url, dest_path)
    local https = require("ssl.https")
    local ltn12 = require("ltn12")
    local current_url = url

    socketutil:set_timeout(8, 15)
    local ok_final, code_final = false, nil
    for _ = 1, 3 do
        local f = io.open(dest_path, "wb")
        if not f then
            socketutil:reset_timeout()
            return false, "open_failed"
        end
        local res, code, headers = https.request{
            url = current_url,
            sink = ltn12.sink.file(f),
            redirect = false,
        }
        if res and (code == 301 or code == 302 or code == 303 or code == 307 or code == 308) then
            local loc = headers and (headers.location or headers.Location)
            if loc and loc ~= "" then
                current_url = loc
            else
                code_final = code
                break
            end
        else
            ok_final = (res ~= nil and code == 200)
            code_final = code
            break
        end
    end
    socketutil:reset_timeout()
    return ok_final, code_final
end

local function fetchWithCurl(url, dest_path)
    local cmd = string.format(
        'curl -fsSL --connect-timeout 8 --max-time 20 -o %q %q 2>/dev/null',
        dest_path,
        url
    )
    local ret = os.execute(cmd)
    return (ret == 0 or ret == true), tostring(ret)
end

local function fetchUrlToString(url)
    local https = require("ssl.https")
    local ltn12 = require("ltn12")
    local current_url = url
    local body_str = nil
    local err_info = nil

    socketutil:set_timeout(8, 15)
    for _ = 1, 3 do
        local chunks = {}
        local res, code, headers = https.request{
            url = current_url,
            sink = ltn12.sink.table(chunks),
            redirect = false,
        }
        if res and (code == 301 or code == 302 or code == 303 or code == 307 or code == 308) then
            local loc = headers and (headers.location or headers.Location)
            if loc and loc ~= "" then
                current_url = loc
            else
                err_info = code
                break
            end
        elseif res and code == 200 then
            body_str = table.concat(chunks)
            break
        else
            err_info = code
            break
        end
    end
    socketutil:reset_timeout()

    if body_str and #body_str > 0 then
        return body_str, nil
    end

    local curl_ok, curl_err = fetchWithCurl(url, TMP_JSON)
    if curl_ok then
        local f = io.open(TMP_JSON, "rb")
        if f then
            local content = f:read("*a")
            f:close()
            os.remove(TMP_JSON)
            if content and #content > 0 then
                return content, nil
            end
        end
    end
    os.remove(TMP_JSON)
    return nil, string.format("https=%s,curl=%s", tostring(err_info), tostring(curl_err))
end

function GZWeather:init()
    lfs.mkdir(SAVE_DIR)
    active_instance = self
    self.ui.menu:registerToMainMenu(self)

    if G_reader_settings:hasNot("gzweather_initialized") then
        applyScreensaverSettings()
        G_reader_settings:saveSetting("gzweather_schedule_enabled", true)
        G_reader_settings:saveSetting("gzweather_initialized", true)
    elseif G_reader_settings:hasNot("gzweather_schedule_enabled") then
        G_reader_settings:saveSetting("gzweather_schedule_enabled", true)
    end
end

function GZWeather:onCloseWidget()
    if active_instance == self then
        active_instance = nil
    end
end

function GZWeather:armNextWakeup(custom_delay)
    clearScheduledWakeups()

    if not G_reader_settings:isTrue("gzweather_schedule_enabled") then
        G_reader_settings:delSetting("gzweather_next_wake")
        return
    end
    if not isWeatherScreensaverActive() then
        G_reader_settings:delSetting("gzweather_next_wake")
        return
    end

    local on_power = isOnExternalPower()
    local cap = getBatteryPercent()
    if not on_power and cap and cap <= MIN_BATTERY then
        logger.warn("GZWeather: battery too low for RTC wakeup:", cap)
        G_reader_settings:delSetting("gzweather_next_wake")
        return
    end

    local delay = custom_delay or secondsUntilNextSlot(os.time())
    G_reader_settings:saveSetting("gzweather_next_wake", os.time() + delay)

    if on_power then
        active_charging_cb = function()
            active_charging_cb = nil
            local target = active_instance or self
            target:runChargingRefresh()
        end
        UIManager:scheduleIn(delay, active_charging_cb)
        logger.info("GZWeather: armed charging timer in seconds:", delay)
    elseif Device.wakeup_mgr then
        active_rtc_cb = function()
            logger.info("GZWeather: RTC wakeup alarm fired")
            simulated_wakeup = true
            auto_refreshing = true
            local powerd = getPowerd()
            if powerd and powerd.toggleSuspend then
                powerd:toggleSuspend()
            end
        end
        Device.wakeup_mgr:addTask(delay, active_rtc_cb)
        logger.info("GZWeather: armed RTC wakeup in seconds:", delay)
    else
        logger.warn("GZWeather: Device.wakeup_mgr unavailable on this device")
        G_reader_settings:delSetting("gzweather_next_wake")
    end
end

function GZWeather:startDownloadWithRetries(on_done)
    clearRetryTimer()
    local attempt = 0
    local function tryOnce()
        active_retry_cb = nil
        attempt = attempt + 1
        logger.info("GZWeather: download attempt", attempt, "of", DOWNLOAD_MAX_ATTEMPTS)
        local success = self:downloadWeather(false)
        if success or attempt >= DOWNLOAD_MAX_ATTEMPTS then
            on_done(success)
            return
        end
        logger.info("GZWeather: scheduling retry in seconds:", DOWNLOAD_RETRY_DELAY)
        active_retry_cb = tryOnce
        UIManager:scheduleIn(DOWNLOAD_RETRY_DELAY, active_retry_cb)
    end
    active_retry_cb = tryOnce
    UIManager:scheduleIn(WIFI_SETTLE_DELAY, active_retry_cb)
end

function GZWeather:runChargingRefresh()
    if not Device.screen_saver_mode or not isWeatherScreensaverActive() or not isOnExternalPower() then
        return
    end
    local was_wifi_on = NetworkMgr:isWifiOn()
    local function finishRepaint()
        clearRetryTimer()
        if not was_wifi_on and NetworkMgr:isWifiOn() then
            NetworkMgr:disableWifi(nil, false)
        end
        if Device.screen_saver_mode then
            require("ui/screensaver"):show()
        end
        self:armNextWakeup()
    end

    if NetworkMgr:isOnline() then
        self:startDownloadWithRetries(finishRepaint)
    else
        local ok = NetworkMgr:enableWifi(function()
            self:startDownloadWithRetries(finishRepaint)
        end, false)
        if ok == false then
            finishRepaint()
        end
    end
end

function GZWeather:runUnattendedRefreshAndSleep()
    local was_wifi_on = NetworkMgr:isWifiOn()
    local finished = false
    local watchdog_cb

    local function finishAndSleep()
        if finished then
            return
        end
        finished = true
        clearRetryTimer()
        if watchdog_cb then
            UIManager:unschedule(watchdog_cb)
            watchdog_cb = nil
        end
        if not was_wifi_on and NetworkMgr:isWifiOn() then
            NetworkMgr:disableWifi(nil, false)
        end
        UIManager:scheduleIn(2, function()
            if auto_refreshing then
                auto_refreshing = false
                local powerd = getPowerd()
                if powerd and powerd.toggleSuspend then
                    logger.info("GZWeather: returning device to suspend after refresh")
                    powerd:toggleSuspend()
                end
            end
        end)
    end

    watchdog_cb = function()
        logger.warn("GZWeather: unattended refresh watchdog timeout, forcing sleep")
        finishAndSleep()
    end
    UIManager:scheduleIn(WATCHDOG_TIMEOUT, watchdog_cb)

    if NetworkMgr:isOnline() then
        self:startDownloadWithRetries(finishAndSleep)
    else
        local ok = NetworkMgr:enableWifi(function()
            self:startDownloadWithRetries(finishAndSleep)
        end, false)
        if ok == false then
            logger.warn("GZWeather: silent enableWifi failed")
            finishAndSleep()
        end
    end
end

function GZWeather:onSuspend()
    if active_instance and active_instance ~= self then
        return
    end
    auto_refreshing = false
    local custom = pending_test_delay
    pending_test_delay = nil
    self:armNextWakeup(custom)
end

function GZWeather:onResume()
    if active_instance and active_instance ~= self then
        return
    end
    if simulated_wakeup then
        simulated_wakeup = false
        clearScheduledWakeups()
        self:runUnattendedRefreshAndSleep()
    else
        auto_refreshing = false
        clearScheduledWakeups()
    end
end

function GZWeather:addToMainMenu(menu_items)
    menu_items.gzweather_menu = {
        text = _("广州天气屏保"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("立即更新广州天气屏保"),
                callback = function()
                    NetworkMgr:runWhenOnline(function()
                        self:downloadWeather(true)
                    end)
                end,
            },
            {
                text = _("定时唤醒更新（06:15起每4小时）"),
                checked_func = function()
                    return G_reader_settings:isTrue("gzweather_schedule_enabled")
                end,
                callback = function()
                    local cur = G_reader_settings:isTrue("gzweather_schedule_enabled")
                    G_reader_settings:saveSetting("gzweather_schedule_enabled", not cur)
                    if cur then
                        clearScheduledWakeups()
                        G_reader_settings:delSetting("gzweather_next_wake")
                    end
                end,
            },
            {
                text = _("测试 5 分钟后定时唤醒更新"),
                callback = function()
                    applyScreensaverSettings()
                    G_reader_settings:saveSetting("gzweather_schedule_enabled", true)
                    pending_test_delay = 300
                    UIManager:show(InfoMessage:new{
                        text = _("已预约 5 分钟后唤醒测试！\n请现在按一下电源键锁屏，等待约 5 分钟，观察屏幕自动唤醒拉取最新天气并重新休眠（Kindle 硬件休眠约需 3 分钟以上才稳定生效）。"),
                        timeout = 6,
                    })
                end,
            },
            {
                text = _("启用为当前锁屏壁纸"),
                callback = function()
                    applyScreensaverSettings()
                    UIManager:show(InfoMessage:new{
                        text = _("已将锁屏壁纸设为「广州天气屏保」，按电源键锁屏即可查看效果。"),
                        timeout = 3,
                    })
                end,
            },
            {
                text = _("查看定时与更新状态"),
                callback = function()
                    local last = G_reader_settings:readSetting("gzweather_last_update")
                    local last_res = G_reader_settings:readSetting("gzweather_last_result") or _("尚未同步")
                    local next_w = G_reader_settings:readSetting("gzweather_next_wake")
                    local attr = lfs.attributes(SAVE_FILE)
                    local file_str = attr and string.format("%d KB", math.floor(attr.size / 1024)) or _("暂无图片")
                    local cap = getBatteryPercent()
                    local cap_str = cap and string.format("%d%%", cap) or _("未知")
                    local rtc_str = Device.wakeup_mgr and _("支持 (RTC)") or _("不支持")
                    local next_str = next_w and formatBeijingTime(next_w)
                        or formatBeijingTime(os.time() + secondsUntilNextSlot(os.time()))
                    UIManager:show(InfoMessage:new{
                        text = string.format(
                            _("硬件定时：%s\n下次唤醒：%s (北京时间)\n最近同步：%s (%s)\n当前电量：%s\n本地图片：%s"),
                            rtc_str,
                            next_str,
                            formatBeijingTime(last),
                            last_res,
                            cap_str,
                            file_str
                        ),
                    })
                end,
            },
        },
    }
end

function GZWeather:downloadWeather(interactive)
    if downloading then
        return false
    end
    downloading = true
    lfs.mkdir(SAVE_DIR)

    local result_ok = false
    local success_label = "实时渲染成功"

    -- Primary path: fetch live Open-Meteo JSON and render 1072x1448 PNG locally
    local ok_live, forecast_str, fetch_err = pcall(fetchUrlToString, FORECAST_URL)
    if ok_live and forecast_str then
        local dec_ok, forecast = pcall(JSON.decode, forecast_str)
        if dec_ok and type(forecast) == "table" and forecast.current then
            local aqi = nil
            local ok_aqi, aqi_str = pcall(fetchUrlToString, AQI_URL)
            if ok_aqi and aqi_str then
                local aqi_dec_ok, aqi_tbl = pcall(JSON.decode, aqi_str)
                if aqi_dec_ok and type(aqi_tbl) == "table" then
                    aqi = aqi_tbl
                end
            end
            local ok_mod, WeatherRender = pcall(require, "weather_render")
            if ok_mod and WeatherRender then
                local render_ok, render_err = pcall(WeatherRender.render, forecast, aqi, TMP_FILE, os.time())
                if render_ok and isValidPng(TMP_FILE) then
                    result_ok = true
                else
                    logger.warn("GZWeather: local render failed:", tostring(render_err))
                    os.remove(TMP_FILE)
                end
            else
                logger.warn("GZWeather: failed to load weather_render:", tostring(WeatherRender))
            end
        else
            logger.warn("GZWeather: forecast JSON decode failed")
        end
    else
        logger.warn("GZWeather: live Open-Meteo fetch failed:", tostring(ok_live), tostring(fetch_err))
    end

    -- Fallback path: fetch pre-rendered PNG from GitHub Pages
    if not result_ok then
        local url = string.format("%s?t=%d", IMAGE_URL, os.time())
        local ok, fetched_luasec, code_or_err = pcall(fetchWithLuaSec, url, TMP_FILE)
        local fetched = ok and fetched_luasec == true

        if not fetched or not isValidPng(TMP_FILE) then
            logger.warn("GZWeather: LuaSec fallback failed:", tostring(ok), tostring(fetched_luasec), tostring(code_or_err), "trying curl")
            local curl_ok, curl_err = fetchWithCurl(url, TMP_FILE)
            fetched = curl_ok
            if not curl_ok then
                logger.warn("GZWeather: curl fallback failed:", tostring(curl_err))
            end
        end

        if fetched and isValidPng(TMP_FILE) then
            result_ok = true
            success_label = "GitHub兜底成功"
        end
    end

    if result_ok and isValidPng(TMP_FILE) then
        os.remove(SAVE_FILE)
        os.rename(TMP_FILE, SAVE_FILE)
        G_reader_settings:saveSetting("gzweather_last_update", os.time())
        G_reader_settings:saveSetting("gzweather_last_result", success_label)
        applyScreensaverSettings()
        logger.info("GZWeather: weather.png updated via", success_label)
        if interactive then
            UIManager:show(InfoMessage:new{
                text = string.format(_("广州天气屏保已更新（%s）！\n锁屏即可查看最新天气。"), success_label),
                timeout = 3,
            })
        end
    else
        os.remove(TMP_FILE)
        G_reader_settings:saveSetting("gzweather_last_result", "失败")
        logger.warn("GZWeather: failed to update valid PNG")
        if interactive then
            UIManager:show(InfoMessage:new{
                text = _("更新失败，请检查 Wi-Fi 是否连接正常后重试。"),
                timeout = 4,
            })
        end
    end

    downloading = false
    return result_ok
end

return GZWeather
