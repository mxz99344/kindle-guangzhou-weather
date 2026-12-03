local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local socketutil = require("socketutil")
local _ = require("gettext")

local IMAGE_URL = "https://mxz99344.github.io/kindle-guangzhou-weather/weather.png"
local SAVE_DIR = "/mnt/us/koreader/screensaver_gz"
local SAVE_FILE = SAVE_DIR .. "/weather.png"
local TMP_FILE = SAVE_DIR .. "/weather.png.tmp"
local MIN_REFRESH_INTERVAL = 1800

local GZWeather = WidgetContainer:extend{
    name = "gzweather",
    is_doc_only = false,
}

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
    return ret == 0 or ret == true
end

function GZWeather:init()
    lfs.mkdir(SAVE_DIR)
    self.ui.menu:registerToMainMenu(self)

    if G_reader_settings:hasNot("gzweather_initialized") then
        G_reader_settings:saveSetting("screensaver_type", "random_image")
        G_reader_settings:saveSetting("screensaver_dir", SAVE_DIR)
        G_reader_settings:saveSetting("gzweather_auto_sync", true)
        G_reader_settings:saveSetting("gzweather_initialized", true)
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
                text = _("启用为当前锁屏壁纸"),
                callback = function()
                    G_reader_settings:saveSetting("screensaver_type", "random_image")
                    G_reader_settings:saveSetting("screensaver_dir", SAVE_DIR)
                    UIManager:show(InfoMessage:new{
                        text = _("已将锁屏壁纸设为「广州天气屏保」，按电源键锁屏即可查看效果。"),
                        timeout = 3,
                    })
                end,
            },
            {
                text = _("连网时自动更新"),
                checked_func = function()
                    return G_reader_settings:isTrue("gzweather_auto_sync")
                end,
                callback = function()
                    local cur = G_reader_settings:isTrue("gzweather_auto_sync")
                    G_reader_settings:saveSetting("gzweather_auto_sync", not cur)
                end,
            },
            {
                text = _("查看更新状态"),
                callback = function()
                    local last = G_reader_settings:readSetting("gzweather_last_update")
                    local last_str = last and os.date("%Y-%m-%d %H:%M:%S", last) or _("尚未连网更新")
                    local attr = lfs.attributes(SAVE_FILE)
                    local file_str = attr and string.format("%d KB", math.floor(attr.size / 1024)) or _("暂无缓存图片")
                    UIManager:show(InfoMessage:new{
                        text = string.format(
                            _("最近同步：%s\n本地图片：%s\n目录：%s"),
                            last_str,
                            file_str,
                            SAVE_DIR
                        ),
                    })
                end,
            },
        },
    }
end

function GZWeather:shouldAutoRefresh()
    if not G_reader_settings:isTrue("gzweather_auto_sync") then
        return false
    end
    local last = G_reader_settings:readSetting("gzweather_last_update") or 0
    return (os.time() - last) >= MIN_REFRESH_INTERVAL
end

function GZWeather:onNetworkConnected()
    if not self:shouldAutoRefresh() then
        return
    end
    UIManager:scheduleIn(2, function()
        if NetworkMgr:isOnline() then
            self:downloadWeather(false)
        end
    end)
end

function GZWeather:onSuspend()
    if not self:shouldAutoRefresh() then
        return
    end
    if NetworkMgr:isOnline() then
        self:downloadWeather(false)
    end
end

function GZWeather:downloadWeather(interactive)
    if self._downloading then
        return
    end
    self._downloading = true
    lfs.mkdir(SAVE_DIR)

    local url = string.format("%s?t=%d", IMAGE_URL, os.time())
    local ok, err = pcall(fetchWithLuaSec, url, TMP_FILE)
    local fetched = ok and err == true

    if not fetched or not isValidPng(TMP_FILE) then
        logger.warn("GZWeather: LuaSec download failed, trying curl fallback")
        fetched = fetchWithCurl(url, TMP_FILE)
    end

    if fetched and isValidPng(TMP_FILE) then
        os.remove(SAVE_FILE)
        os.rename(TMP_FILE, SAVE_FILE)
        G_reader_settings:saveSetting("gzweather_last_update", os.time())
        G_reader_settings:saveSetting("screensaver_type", "random_image")
        G_reader_settings:saveSetting("screensaver_dir", SAVE_DIR)
        logger.info("GZWeather: weather.png updated")
        if interactive then
            UIManager:show(InfoMessage:new{
                text = _("广州天气屏保已更新！锁屏即可查看最新天气。"),
                timeout = 3,
            })
        end
    else
        os.remove(TMP_FILE)
        logger.warn("GZWeather: failed to download valid PNG")
        if interactive then
            UIManager:show(InfoMessage:new{
                text = _("更新失败，请检查 Wi-Fi 是否连接正常后重试。"),
                timeout = 4,
            })
        end
    end

    self._downloading = false
end

return GZWeather
