-- Drives the whole add-on with stand-ins for KOReader's screens, against server.mjs over real HTTPS.
local root, dir = arg[1], arg[2]
package.path = root .. "/recipescreen.koplugin/?.lua;" .. package.path
local function preload(name, v) package.preload[name] = function() return v end end

local shown = {}
local UIManager = { event_hook = { execute = function() end } }
function UIManager:show(w) shown[#shown + 1] = w end
function UIManager:close(w) for i = #shown, 1, -1 do if shown[i] == w then table.remove(shown, i) end end end
function UIManager:nextTick(f) f() end
function UIManager:setDirty() end
local restart
function UIManager:askForRestart(text) restart = text end
local tasks = {}
function UIManager:scheduleIn(seconds, f) tasks[#tasks + 1] = { seconds, f } end
function UIManager:unschedule(f) for i = #tasks, 1, -1 do if tasks[i][2] == f then table.remove(tasks, i) end end end
local function tick()
    local now = tasks
    tasks = {}
    for _, t in ipairs(now) do if t[1] <= 1 then t[2]() else tasks[#tasks + 1] = t end end
end
local zmq
function UIManager:insertZMQ(z) zmq = z end
function UIManager:removeZMQ(z) assert(z == zmq) zmq = nil end
local function widget(kind)
    local W = {}
    function W:new(o) o.kind = kind return setmetatable(o, { __index = W }) end
    function W:extend(o) return setmetatable(o, { __index = W }) end
    function W:switchItemTable(title, rows) self.title, self.item_table = title, rows end
    function W:getInputText() return self.input end
    function W:onShowKeyboard() end
    function W:addWidget(w) self.added = w end
    function W:onClose() return self:onCloseAllMenus() end
    function W:update() end
    function W:setIcon(icon) self.icon = icon end
    return W
end
local drawn = {}
preload("ui/renderimage", { renderImageFile = function(_, path)
    return { path = path, free = function(s) s.freed = true end, rotatedCopy = function(s, d) drawn[#drawn + 1] = { path = s.path, turned = d } return drawn[#drawn] end }
end })
for mod, kind in pairs({ imageviewer = "photo", buttondialog = "dialog", confirmbox = "confirm", infomessage = "info", inputdialog = "input", menu = "menu", qrwidget = "qr", ["container/widgetcontainer"] = "plugin" }) do
    preload("ui/widget/" .. mod, widget(kind))
end
preload("ui/size", { border = { window = 2 } })
preload("ui/widget/iconbutton", widget("icon"))
local TitleBar = widget("title bar")
local bar = TitleBar.new
function TitleBar:new(o) o.left_button = widget("icon"):new{} return bar(self, o) end
preload("ui/widget/titlebar", TitleBar)
preload("recipescreen_view", widget("recipe")) -- the drawing itself needs the real KOReader
preload("ui/widget/textboxwidget", { PTF_HEADER = "", PTF_BOLD_START = "", PTF_BOLD_END = "" })
preload("ffi/blitbuffer", {})
preload("ui/uimanager", UIManager)
preload("ui/trapper", { wrap = function(_, f) f() end, info = function() return true end, clear = function() end })
local wifi = { on = false, turned_on = 0, turned_off = 0 } -- away: nothing to connect to
preload("ui/network/manager", { isConnected = function() return wifi.on end, hasDefaultRoute = function() return not wifi.no_route end,
    toggleWifiOn = function() wifi.on = true end, toggleWifiOff = function() wifi.on = false end,
    restoreWifiAsync = function() wifi.on, wifi.turned_on = not wifi.away, wifi.turned_on + 1 end, turnOffWifi = function() wifi.on, wifi.turned_off = false, wifi.turned_off + 1 end })
local run = os.execute
-- The other process runs in place here. Its answer still goes through text, as it does over the real pipe.
local pipe, killed
preload("ffi/util", { runInSubProcess = function(f) pipe = "" f(1, 2) return 1, 3 end, writeToFD = function(_, s) pipe = s end, readAllFromFD = function() return pipe end,
    getNonBlockingReadSize = function() return #pipe end, isSubProcessDone = function() return true end, terminateSubProcess = function() killed = true end,
    purgeDir = function(path) assert(path:sub(1, #dir) == dir) run("rm -rf '" .. path .. "'") end })
preload("ffi/sha2", { base64_to_bin = function(s) return (require("mime").unb64(s)) end, sha1 = function(s)
    local f = io.open(dir .. "/hash", "wb") f:write(s) f:close()
    local out = io.popen("sha1sum '" .. dir .. "/hash'")
    return out:read("*a"):match("^%x+"), out:close()
end })
local shared = {}
preload("pluginshare", shared)
local commands = {}
os.execute = function(c) commands[#commands + 1] = c end
local rotation, light = 0, 0
preload("device", { isKindle = function() return true end, hasFrontlight = function() return true end, showLightDialog = function() light = light + 1 end, screen = {
    getRotationMode = function() return rotation end, setRotationMode = function(_, mode) rotation = mode end, getWidth = function() return 1072 end, getHeight = function() return 1448 end, scaleBySize = function(_, n) return n end } })
preload("logger", { err = print, warn = print })
preload("datastorage", { getFullDataDir = function() return dir end, getSettingsDir = function() return dir end })
local data = { update_looked = os.time() }
preload("luasettings", { open = function()
    return { readSetting = function(_, k, d) if data[k] == nil then data[k] = d end return data[k] end, saveSetting = function(_, k, v) data[k] = v end, flush = function() end }
end })
local usb = { "soup.html", "note.txt", "empty.html" }
preload("libs/libkoreader-lfs", { mkdir = function(path) run("mkdir '" .. path .. "'") end,
    attributes = function(path)
        if not path:match("%.lua$") then return "directory" end
        local f = io.open(path) if f then f:close() end
        return f and "file"
    end, dir = function() local i = 0 return function() i = i + 1 return usb[i] end end })
preload("socketutil", { set_timeout = function() return 5, 5 end, reset_timeout = function() end, table_sink = require("ltn12").sink.table, LARGE_BLOCK_TIMEOUT = 5, LARGE_TOTAL_TIMEOUT = 5 })
preload("rapidjson", require("cjson"))
local settings = { start_with = "recipescreen", screensaver_type = "disable", screensaver_show_message = true }
G_reader_settings = { readSetting = function(_, k) return settings[k] end, saveSetting = function(_, k, v) settings[k] = v end, delSetting = function(_, k) settings[k] = nil end }

local function top() return shown[#shown] end
-- On a recipe, the header's icons go by name, and everything else is behind the amounts or the menu.
local function press(label)
    local on = top()
    if on.kind == "recipe" and not (on.bar and (on.bar[1][1].text == label or on.bar[1][2] and on.bar[1][2].text == label or on.bar[2] and on.bar[2][2].text == label)) then
        local icon = on["on" .. label]
        if icon then return icon() end
        if label:find("×") or label == "Metric" or label == "Grams" or label == "As written" then on.onStatus({}) else on.onMenu({}) end
    end
    for _, row in ipairs(top().buttons or top().bar) do
        for _, b in ipairs(row) do
            if b.text == label then
                assert(b.enabled ~= false, label .. " is disabled")
                return b.callback()
            end
        end
    end
    error("no button " .. label .. " on " .. tostring(top().title))
end
local function menu(label) shown[1].custom_title_bar.left_icon_tap_callback() press(label) end
local function settings_menu(label) menu("Settings") press(label) end
local function dismiss() while top().kind == "info" do UIManager:close(top()) end end
local function row(title)
    for _, r in ipairs(shown[1].item_table) do if r.text == title then return r end end
    error("no row " .. title)
end
local function has(s, want) assert(s:find(want, 1, true), ("wanted %q in:\n%s"):format(want, s)) end

local net = require("recipescreen_net")
local site = "https://localhost:8443"

-- Secure pages: only a trusted certificate for the right name gets through.
net.CA_FILE = "/etc/ssl/certs/ca-certificates.crt"
local ok, err = net.request(site .. "/pancakes")
assert(not ok) has(err, "certificate")
net.CA_FILE = dir .. "/ca.crt"
ok, err = net.request("https://127.0.0.1:8443/pancakes")
assert(not ok) has(err, "certificate is not for 127.0.0.1")
assert(net.request(site .. "/pancakes"))
local cert = { extensions = function() return { ["2.5.29.17"] = { dNSName = { "*.notion.com", "notion.so" } } } end }
assert(net.certMatches(cert, "api.notion.com") and net.certMatches(cert, "Notion.so"))
assert(not net.certMatches(cert, "notion.com") and not net.certMatches(cert, "a.b.notion.com") and not net.certMatches(cert, "evilnotion.so"))

-- Pages come from the open internet only.
for ip, public in pairs({ ["8.8.8.8"] = true, ["172.15.0.1"] = true, ["2606:4700::1"] = true, ["127.0.0.1"] = false, ["10.1.2.3"] = false, ["192.168.1.1"] = false, ["172.20.0.1"] = false,
    ["169.254.169.254"] = false, ["100.64.0.1"] = false, ["0.0.0.0"] = false, ["::1"] = false, ["::ffff:192.168.1.1"] = false, ["fe80::1"] = false, ["fd00::1"] = false }) do
    assert(net.isPublic(ip) == public, ip)
end
ok, err = net.page(site .. "/pancakes") assert(not ok) has(err, "unusual port")
net.PORTS = { [8443] = true, [8080] = true }
for url, why in pairs({ ["file:///etc/passwd"] = "isn't a web address", ["ftp://example.com/x"] = "isn't a web address", ["http://localhost:8080/"] = "inside the home network", ["http://127.0.0.1:8080/"] = "inside the home network",
    [site .. "/to-router"] = "inside the home network", [site .. "/loop"] = "keeps redirecting", [site .. "/huge"] = "too big" }) do
    ok, err = net.page(url)
    assert(not ok, url) has(err, why)
end

local receive = require("recipescreen_receive")
receive.address = function() return "127.0.0.1" end
net.API = site
local update = require("recipescreen_update")
update.API = site .. "/repos/me/x"
local Plugin = dofile(root .. "/recipescreen.koplugin/main.lua")
local function start() local p = setmetatable({ path = dir .. "/plugin" }, { __index = Plugin }) p:init() return p end
local p = start()
assert(#shown == 1 and shown[1].kind == "menu", "opens at start")
-- The sleep picture is there from the start, and turning it off brings back what was there before.
local picture = assert(io.open(settings.screensaver_document_cover, "rb")):read("*a")
assert(settings.screensaver_type == "document_cover" and settings.screensaver_show_message == false and picture:sub(1, 4) == "\137PNG" and picture:sub(-8, -5) == "IEND")
settings_menu("Sleep picture: on") press("Open at start: on") press("Open at start: off") UIManager:close(top())
assert(settings.screensaver_type == "disable" and settings.screensaver_show_message == true and settings.screensaver_document_cover == nil)
start() assert(settings.screensaver_type == "disable", "off stays off")
settings_menu("Sleep picture: off") UIManager:close(top()) assert(settings.screensaver_type == "document_cover")
local function item(title)
    for id, i in pairs(p.items) do if i.title == title then return i, id end end
end

-- Recipes by email. Nothing is set up at first, and the list says where to go.
local mail = require("recipescreen_mail")
mail.HOST, mail.PORT = "localhost", 8993
has(shown[1].item_table[1].text, "Settings")
menu("Check for new recipes") has(top().text, "no mail address yet") dismiss()
local function mailFile(password)
    local f = io.open(dir .. "/recipe-mail.txt", "w")
    f:write("\239\187\191Address: Slate@gmail.com\r\nApp password: " .. password .. "\r\n")
    f:close()
end
mailFile("wrong")
menu("Check for new recipes") tick() has(top().text, "did not accept the address or the app password") dismiss()
mailFile("abcd efgh ijkl mnop")

-- The list opens at once, and a check that nobody asked for shows nothing but its result.
wifi.away = true
p:showList()
has(shown[1].item_table[1].text, "Email a recipe link to slate@gmail.com")
assert(#shown == 1 and wifi.turned_on > 0 and p.checking and p.wifi_icon.icon == "wifi.open.0", "it waits for WiFi in the background")
tick() assert(p.checking and not p.checking.pid)
wifi.on, wifi.no_route = true, true tick() assert(p.checking and not p.checking.pid, "an address without a way out isn't WiFi yet")
p.wifi_task() assert(p.wifi_icon.icon == "wifi.open.100")
wifi.away, wifi.no_route = nil, nil tick() tick()
assert(not p.checking and not wifi.on and #shown == 1, "and turns WiFi off again")
p.wifi_task() assert(p.wifi_icon.icon == "wifi.open.0")
-- Only headers were read, and each stranger with a confirmed address is asked about once.
local function log() local f = io.open(dir .. "/imap.log") local s = f:read("*a") f:close() return s end
assert(not log():find("PEEK[]", 1, true), "no mail was opened before its sender was accepted")
assert(net.request(site .. "/test/tracked") == "undefined", "no link was opened either")
table.sort(p.asks)
assert(table.concat(p.asks, " ") == "ann@gmail.com bob@icloud.com eve@evil.example", table.concat(p.asks, " "))
assert(next(p.items) == nil)
row("Accept recipes from eve@evil.example?").callback() press("No")
row("Accept recipes from ann@gmail.com?").callback() has(top().title, "ann@gmail.com") press("Yes")
for _ = 1, 3 do tick() end dismiss()
row("Accept recipes from bob@icloud.com?").callback() press("Yes")
for _ = 1, 3 do tick() end dismiss()
assert(#p.asks == 0)
assert(net.request(site .. "/test/tracked") == "undefined", "faked and refused mail opened no link")
local count = 0
for _ in pairs(p.items) do count = count + 1 end
assert(count == 5, count)
assert(row("Pancakes").mandatory == "New" and item("Pancakes").sender == "ann@gmail.com" and item("Pancakes").url == site .. "/pancakes?utm_source=share&a=1")
assert(row("Buffalo dip").mandatory == "New" and item("Buffalo dip").sender == "bob@icloud.com")
assert(item("Gran’s soup").recipe.ingredients[2] == "1 onion" and #item("Gran’s soup").recipe.steps == 1, "a typed recipe, without the signature")
row("Salad").callback() has(top().title, "Couldn't read this one") has(top().title, "/blocked\n") has(top().title, "error 403")
press("Try again") has(top().text, "Still couldn't read it") dismiss()
row("Salad").callback() press("Remove") assert(not item("Salad"))
has(item("Router").problem, "inside the home network")
row("Router").callback() press("Remove")
-- Nothing comes in twice, and nothing in the mailbox was changed.
menu("Check for new recipes") tick() has(top().text, "No new recipes") dismiss()
assert(not item("Salad"))
for line in log():gmatch("[^\n]+") do assert(line == "LOGIN" or line == "LOGOUT" or line:match("^EXAMINE") or line == "UID SEARCH ALL" or line:match("^UID FETCH %d+ %(UID BODY%.PEEK%[") or line:match("^UID FETCH %d+ %(UID BODYSTRUCTURE%)$"), line) end
-- Each time the reader wakes: WiFi on, a look at the mail, WiFi off.
local function wake() wifi.no_route = true p:onResume() wifi.no_route = nil end -- the check waits for the next tick
for n = 1, 2 do wifi.turned_on = 0 p:onSuspend() wake() assert(wifi.turned_on == 1 and wifi.on and p.checking, n) tick() assert(not p.checking and not wifi.on and not p.mail_problem, n) end
-- WiFi also goes off when the reader sleeps during a check, when there is no network, and when the mail doesn't work, after one more try.
wake() assert(wifi.on) p:onSuspend() assert(not p.checking and not wifi.on)
wifi.away, wifi.turned_on, wifi.turned_off = true, 0, 0 p:onResume() for _ = 1, 61 do tick() end
assert(not p.checking and p.mail_problem == "There is no WiFi." and wifi.turned_on == 4 and wifi.turned_off == 1 and #shown == 1)
local function again() local f = p.check_task UIManager:unschedule(f) f() tick() end
wifi.away, mail.PORT = nil, 1 p:onResume() tick() assert(p.checking.again) again() assert(not p.checking and p.mail_problem and not wifi.on)
p:onResume() tick() mail.PORT = 8993 again() assert(not p.checking and not p.mail_problem and not wifi.on)
-- Turned on with the icon it stays on, until the icon is tapped again or the reader has slept.
p.wifi_icon.callback() menu("Check for new recipes") tick() assert(wifi.on and not p.checking) dismiss()
p.wifi_icon.callback() has(top().text, "Turn it off?") top().ok_callback() UIManager:close(top()) assert(not wifi.on and p.wifi_icon.icon == "wifi.open.0")
p.wifi_icon.callback() p:onSuspend() assert(wifi.on) p:onResume() tick() assert(not wifi.on)
-- What someone asks for turns WiFi on by itself, and off again. A check that runs at the same time doesn't cut it off.
settings_menu("Test the connection") has(top().text, "Mail works") dismiss() assert(not wifi.on)
wifi.away = true settings_menu("Test the connection") has(top().text, "Turning WiFi on") for _ = 1, 61 do tick() end has(top().text, "There is no WiFi") dismiss() assert(not p.wifi_busy)
wifi.away = nil wake() assert(p.checking) p:online(function() p:stopCheck() assert(wifi.on, "still needed") end) assert(not wifi.on)
-- With no mail set up, waking leaves WiFi alone.
os.remove(dir .. "/recipe-mail.txt") wifi.turned_on, wifi.turned_off = 0, 0 p:onResume() p:onSuspend() assert(not p.checking and wifi.turned_on == 0 and wifi.turned_off == 0)
mailFile("abcd efgh ijkl mnop") p:onResume() tick() assert(not p.checking)
-- Keep it, and it stays. The senders can be changed later.
row("Buffalo dip").callback() has(top().note, "From bob@icloud.com") press("Keep") press("Back")
assert(item("Buffalo dip").confirmed and row("Buffalo dip").mandatory == nil)
settings_menu("Who can send") press("✓ bob@icloud.com") press("✗ bob@icloud.com") press("Done")
-- Mail that a machine wrote, and odd senders.
for from, want in pairs({ ["a@b.com"] = "a@b.com", ["A <A@B.com>"] = "a@b.com", ['"x <c@d.com>" <a@b.com>'] = "a@b.com", ["a@b.com, c@d.com"] = false, ["<a@b.com> <c@d.com>"] = false, ["a@b.com (c@d.com)"] = "a@b.com", ["nobody"] = false }) do
    local got = mail.sender("Authentication-Results: mx.google.com; dmarc=pass header.from=b.com\r\nFrom: " .. from .. "\r\n\r\n")
    assert((got or false) == want, from)
end
assert(not mail.sender("Authentication-Results: mx.google.com; dmarc=pass header.from=b.com\r\nFrom: a@b.com\r\nFrom: a@b.com\r\n\r\n"))
assert(not mail.sender("Authentication-Results: mx.google.com; dkim=pass header.i=@evil.com; spf=pass smtp.mailfrom=x@evil.com\r\nFrom: a@b.com\r\n\r\n"))
assert(mail.sender("Authentication-Results: mx.google.com; dkim=pass header.i=@b.com header.s=x\r\nFrom: a@b.com\r\n\r\n") == "a@b.com")
assert(not mail.sender("Authentication-Results: mx.google.com; dkim=pass header.i=b.com@evil.com header.s=x\r\nFrom: a@b.com\r\n\r\n"))
assert(not mail.sender("Authentication-Results: mx.google.com; dkim=pass header.i=@b.com.evil.com\r\nFrom: a@b.com\r\n\r\n"))
local wrapped = mail.read("Subject: x\r\n\r\nhttps://www.google.com/url?sa=t&q=https%3A%2F%2Fa.example%2Fpie&x=1 http://b.example/logo.png")
assert(#wrapped.links == 1 and wrapped.links[1] == "https://a.example/pie")
os.remove(dir .. "/recipe-mail.txt")
for id in pairs(p.items) do p.items[id] = nil end

-- Recipes from photos.
local photo = require("recipescreen_photo")
photo.API, mail.PORT = site, 8994
local function gemini(...) assert(net.request(site .. "/test/gemini/" .. table.concat({ ... }, ","))) end
local function asked() return net.decode((net.request(site .. "/test/asked"))) end
local function exists(name) local f = io.open(dir .. "/recipe-photos/" .. name) if f then f:close() end return f ~= nil end
local function check() p:stopCheck() menu("Check for new recipes") for _ = 1, 12 do tick() end end
p.senders["ann@gmail.com"] = true
mailFile("abcd efgh ijkl mnop")
gemini()
check() dismiss()
-- With no key, nothing is sent. The photo waits, and can be looked at.
assert(net.request(site .. "/test/hits") == "0")
local two = row("Two pages")
assert(two.mandatory == "Photo, not read yet")
assert(item("Typed").recipe.ingredients[1] == "1 egg" and not item("Typed").photos and not exists("7-23-1.jpg"), "a typed recipe needs no photo")
assert(not item("Not a photo").photos and not item("Not a photo").pending and not exists("7-24-1"))
assert(exists("7-21-1.jpg") and exists("7-21-2.jpg") and exists("7-22-1.heic"), "the logo is left out")
local f = io.open(dir .. "/recipe-photos/7-21-1.jpg", "rb")
local whole = f:read("*a") f:close()
assert(#whole == 900034 and whole:sub(35, 46) == "page1-page1-", "the photo is whole: " .. #whole)
assert(item("Big one") and not item("Big two"), "one check doesn't take more than it can hold")
two.callback() has(top().title, "hasn't been read yet") has(top().title, "gemini-key.txt")
press("Show the photo")
assert(top().kind == "photo" and #top().image == 2 and top().image[1]().turned == 270, "upright")
UIManager:close(top())
row("Card").callback() press("Show the photo") has(top().text, "can't show this kind of photo") dismiss()
-- A wrong key, then a limit. Neither loses the photo, and one refusal is enough for a check.
local function keyFile(key) local k = io.open(dir .. "/gemini-key.txt", "w") k:write(key .. "\n") k:close() end
keyFile("AQ.wrong") check() has(top().text, "did not accept the key") dismiss()
assert(item("Big two"), "the next check takes the rest")
keyFile("AQ.test_key-1")
gemini("429", "503") check() has(top().text, "free limit is used up") dismiss()
local a = asked()
assert(#a == 2 and a[1].model == "gemini-flash-latest:generateContent" and a[2].model == "gemini-3.5-flash-lite:generateContent", "the second model has a limit of its own")
assert(row("Two pages").mandatory == "Photo, not read yet" and row("Card").mandatory == "Photo, not read yet")
-- Then it works by itself, without anyone asking.
gemini("Pie", "429", "Cake", "recitation", "recitation", "none")
p:onResume() for _ = 1, 12 do tick() end
a = asked()
assert(#a == 6 and a[1].json == "application/json" and a[1].prompt)
local seen_two = false
for _, r in ipairs(a) do
    if #r.photos == 2 then
        seen_two = true
        assert(r.photos[1].size == 900034 and r.photos[2].size == 300035 and r.photos[1].type == "image/jpeg", "both pages arrive whole, in order")
    end
end
assert(seen_two)
local pie = item("Pie")
assert(pie and pie.recipe.serves == "4" and #pie.recipe.ingredients == 3 and pie.recipe.ingredients[3] == "1/2 cup milk" and pie.recipe.steps[1] == "Mix well.")
assert(row("Pie").mandatory == "New" and not pie.pending)
row("Pie").callback()
has(top().note, "Check every amount against it") has(top().note, "[?] marks what") has(top().note, "more than one recipe") has(top().text, "• [?] tsp salt")
press("Show the photo") assert(top().kind == "photo") UIManager:close(top())
press("Keep") press("2×") has(top().text, "4 cups all-purpose flour") has(top().text, "[?] tsp salt  [left as written") press("Show the photo") UIManager:close(top()) press("Back")
local refused = 0
for _, i in pairs(p.items) do
    if i.photos and not i.recipe then
        refused = refused + 1
        assert(not i.pending) assert(i.problem:find("won't copy this page") or i.problem:find("no ingredient list"), i.problem)
    end
end
assert(refused == 2)
-- Someone can ask again, and removing a recipe removes its photos.
for id, i in pairs(p.items) do
    if i.photos and not i.recipe then
        gemini("junk") p:open(id) press("Try again") for _ = 1, 6 do tick() end dismiss()
        has(p.items[id].problem, "could not be read")
        local name = i.photos[1]
        assert(exists(name)) p:open(id) press("Remove") assert(not exists(name) and not p.items[id])
        break
    end
end
settings_menu("Test the connection") has(top().text, "Reading photos works") dismiss()
-- A backup leaves the photos where they are.
settings_menu("Back up") dismiss() settings_menu("Restore a backup") top().ok_callback() UIManager:close(shown[#shown - 1]) dismiss()
assert(item("Pie").photos)
-- The way a phone was held.
for v, degrees in pairs({ [1] = 0, [3] = 180, [6] = 270, [8] = 90 }) do
    assert(photo.turn("\255\216\255\225\0\36Exif\0\0MM\0*\0\0\0\8\0\2\1\0\0\3\0\0\0\1\0\9\0\0\1\18\0\3\0\0\0\1\0" .. string.char(v) .. "\0\0") == degrees, v)
end
assert(photo.turn("") == 0 and photo.turn("Exif\0\0II*\0\255\255\255\255") == 0)
for id in pairs(p.items) do p.items[id] = nil end

-- Labels on many recipes at once.
local function r(id, tags, category) p.items[id] = { id = id, title = id, tags = tags, category = category, confirmed = true, at = 1, recipe = { title = id, serves = "", time = 0, ingredients = { id == "B" and "1 cup Oat milk" or "1 egg" }, steps = {} } } end
r("A", { Quik = true, Kids = true }, "Diner") r("B", { Quik = true }, "Diner") r("C", { Fast = true }, "Lunch")
p:refreshList()
local function tap(text)
    for _, one in ipairs(top().item_table) do if one.text:sub(-#text) == text then return one.callback() end end
    error("no row " .. text)
end
menu("Labels") press("New tag") top().input = "Soup" press("Add")
assert(top().kind == "menu" and #top().item_table == 3)
tap("A") tap("B") tap("C") tap("B") assert(top().item_table[1].text == "✓ A" and top().item_table[2].text == "    B")
top():onClose()
assert(p.items.A.tags.Soup and not p.items.B.tags.Soup and p.items.C.tags.Soup)
menu("Labels") press("Category: Diner (2)") press("Choose its recipes") assert(top().item_table[3].mandatory == "Lunch") tap("C") tap("A") top():onClose()
assert(p.items.C.category == "Diner" and p.items.A.category == nil and p.items.B.category == "Diner")
p.items.A.category, p.items.C.category = "Diner", "Lunch"
menu("Labels") press("Tag: Soup (2)") press("Delete") has(top().text, "The 2 recipes that have it stay") top().ok_callback() press("Done") UIManager:close(top())
assert(not p.items.A.tags.Soup and not p.items.C.tags.Soup and p.items.A.tags.Kids)
-- Show only takes several labels, and waits for Filter.
local function rows() return #shown[1].item_table end
menu("Show only...") press("Quik") press("Kids") assert(rows() == 3) press("Filter") assert(rows() == 1 and shown[1].title == "Kids, Quik", "every chosen tag")
menu("Show only...") press("Kids") press("Quik") press("Diner") press("Lunch") press("Filter") assert(rows() == 3, "any chosen category")
menu("Show only...") press("Lunch") press("Quik") UIManager:close(top()) assert(rows() == 3, "leaving it changes nothing")
menu("Show only...") press("Show everything") assert(rows() == 3 and p.filter == nil and shown[1].title == "Recipes")
for n = 1, 9 do p.items.A.tags["t" .. n] = true end
menu("Show only...") press("More (page 1 of 2)") press("t9") press("More (page 2 of 2)") press("Filter") assert(rows() == 1)
for n = 1, 9 do p.items.A.tags["t" .. n] = nil end
p:setFilter(nil)
-- Search looks at names, ingredients and labels.
local function search(text) shown[1].custom_title_bar[1].callback() top().input = text press("Search") end
search("  oat MILK ") assert(rows() == 1 and shown[1].item_table[1].text == "B") has(shown[1].title, "oat MILK")
search("lunch") assert(rows() == 1) search("lunch egg") assert(rows() == 1) search("nope") has(shown[1].item_table[1].text, "No recipe fits")
shown[1].item_table[1].callback() assert(rows() == 3 and p.filter == nil)
search("egg") menu("Show only...") press("Diner") press("Filter") assert(rows() == 1, "a search and a filter work together")
shown[1].custom_title_bar[1].callback() press("Clear") assert(rows() == 2) p:setFilter(nil)
-- Renaming a label on every recipe.
local function rename(label, to) menu("Labels") press(label) press("Rename") top().input = to press("Rename") while top() ~= shown[1] and top().kind == "dialog" do UIManager:close(top()) end end
menu("Show only...") press("Quik") press("Filter")
rename("Tag: Quik (2)", "Quick")
assert(p.items.A.tags.Quick and not p.items.A.tags.Quik and p.items.A.tags.Kids and p.items.B.tags.Quick and not p.items.C.tags.Quick)
has(shown[1].title, "Quick") assert(rows() == 2, "the list keeps showing that tag")
rename("Tag: Quick (2)", "Fast") has(top().text, "already is a tag") assert(p.items.A.tags.Quick, "asks first") local question = top() question.ok_callback() UIManager:close(question) UIManager:close(top())
assert(p.items.A.tags.Fast and not p.items.A.tags.Quick and rows() == 3)
rename("Category: Diner (2)", "Dinner") assert(p.items.A.category == "Dinner" and p.items.B.category == "Dinner" and p.items.C.category == "Lunch")
rename("Tag: Kids (1)", "Kids") rename("Tag: Kids (1)", "  ") assert(p.items.A.tags.Kids)
p:setFilter(nil)
-- The X asks first.
shown[1]:onClose() has(top().text, "Close Recipes?") UIManager:close(top()) assert(p.list and #shown == 1)
for id in pairs(p.items) do p.items[id] = nil end
os.remove(dir .. "/recipe-mail.txt")
mail.PORT = 8993
p:refreshList()

-- Receiving from a phone, with no Notion key anywhere.
local socket = require("socket")
local function send(parts)
    local c = assert(socket.connect("127.0.0.1", 8765))
    c:settimeout(0)
    local out, answer = table.concat(parts), ""
    assert(c:send(out:sub(1, 40))) zmq:waitEvent() assert(c:send(out:sub(41)))
    for _ = 1, 400 do
        zmq:waitEvent()
        local got, why, part = c:receive(65536)
        answer = answer .. (got or part or "")
        if why == "closed" then break end
        socket.sleep(0.005)
    end
    c:close()
    return answer
end
settings_menu("Receive from a phone on this WiFi")
assert(top().kind == "dialog" and top().added.kind == "qr" and top().dismissable == false)
local word = data.word
assert(#word == 6 and top().added.text == "http://127.0.0.1:8765/" .. word) has(top().title, top().added.text)
assert(#commands == 2 and commands[1]:find("%-A INPUT") and shared.pause_auto_suspend)
local good = "Host: 127.0.0.1:8765\r\n"
local function get(path, host) return send({ "GET ", path, " HTTP/1.1\r\n", host or good, "\r\n" }) end
local function post(body, host) return send({ "POST /", word, " HTTP/1.1\r\n", host or good, "Content-Length: ", #body, "\r\n\r\n", body }) end
local function enc(s) return (s:gsub("[^%w]", function(c) return ("%%%02X"):format(c:byte()) end)) end
has(get("/" .. word), "Recipe web address")
has(get("/" .. word .. "?url=" .. enc('https://x.example/"><script>alert(1)</script>')), 'value="https://x.example/&#34;&#62;&#60;script&#62;')
for _, bad in ipairs({ "/", "/wrong", "/" .. word .. "/", "/../notion-key.txt", "/" .. word .. "/../notion-key.txt", "//" .. word }) do
    local answer = get(bad)
    has(answer, "404") assert(not answer:find("<form") and not answer:find(word, 1, true), bad)
end
has(get("/" .. word, "Host: evil.example\r\n"), "404")
has(post("url=" .. enc(site .. "/pancakes"), "Host: evil.example\r\n"), "404")
has(send({ "PUT /", word, " HTTP/1.1\r\n", good, "\r\n" }), "404")
has(send({ "POST /", word, " HTTP/1.1\r\n", good, "Content-Length: 99999999\r\n\r\n" }), "413")
assert(next(p.items) == nil, "nothing came in yet")
has(post(""), "Add a web address")
has(post("url=" .. enc("http://127.0.0.1:8080/")), "inside the home network")
has(post("url=" .. enc("not a link")), "isn&#39;t a web address")
has(post("url=" .. enc(site .. "/blocked")), "paste it below")
assert(next(p.items) == nil, "and nothing bad was kept")
has(post("url=" .. enc("Look at this! " .. site .. "/pancakes")), "Pancakes is on the reader, with 2 ingredients")
has(top().title, "Received: 1")
has(post("url=" .. enc(site .. "/pancakes")), "already on the reader")
has(post("url=&text=" .. enc("Grandma's soup\r\nIngredients\r\n2 cups water\r\n1 onion\r\nSteps\r\nBoil <b>it</b>.")), "Grandma&#39;s soup is on the reader")
assert(not item("Pancakes").confirmed and not item("Grandma's soup").confirmed, "a phone can't confirm")
assert(item("Grandma's soup").recipe.steps[1] == "Boil it.")
-- A silent visitor doesn't hold anything up.
local silent = assert(socket.connect("127.0.0.1", 8765))
local t = socket.gettime()
for _ = 1, 20 do zmq:waitEvent() end
assert(socket.gettime() - t < 0.5)
silent:close()
for n = 1, 48 do assert(p:received("", "Spam " .. n)) end
has(post("text=one+more"), "Too many recipes are waiting")
for n = 1, 48 do local _, id = item("Spam " .. n) p.items[id] = nil end
press("Stop receiving")
assert(zmq == nil and #commands == 4 and commands[3]:find("%-D INPUT") and shared.pause_auto_suspend == false)
assert(not socket.connect("127.0.0.1", 8765), "closed again")
settings_menu("Receive from a phone on this WiFi") p:onSuspend()
assert(zmq == nil and #shown == 1 and data.word == word, "sleep stops it, and the address stays the same")

-- Confirm, scale and convert.
assert(row("Pancakes").mandatory == "New")
row("Pancakes").callback()
assert(shared.pause_auto_suspend == true)
press("2×") has(top().status, "Serves 8") has(top().text, "4 cups all-purpose flour")
press("Metric") press("Grams") has(top().text, "480 g all-purpose flour") press("Keep") has(top().text, "480 g all-purpose flour") assert(top().status == "Serves 8  ·  2×  ·  Grams")
-- As a table, which turns the screen, and stays on for the next recipe.
press("Switch") assert(top().as_table and top().scale == 2 and rotation == 1) press("3×") assert(top().as_table and top().scale == 3 and rotation == 1)
press("Turn the screen") assert(rotation == 3) press("Turn the screen") assert(rotation == 0) press("Turn the screen") assert(rotation == 1)
press("Back") assert(rotation == 0, "the list is upright again") row("Pancakes").callback() assert(top().as_table and rotation == 1)
press("Edit") assert(rotation == 0) press("Cancel") assert(rotation == 1)
press("Switch") assert(not top().as_table and rotation == 0)
press("Brightness") menu("Brightness") assert(light == 2)
press("Rename") assert(top().input == "Pancakes") top().input = " Flapjacks " press("Rename") assert(top().title == "Flapjacks" and item("Flapjacks").recipe.title == "Flapjacks")
press("Rename") top().input = "Pancakes" press("Rename") press("As written")
-- Favorite, category and tags.
press("Favorite") press("Labels") press("New category") top().input = " Breakfast " press("Add")
press("New tag") top().input = "Kids" press("Add")
press("New tag") top().input = "Quick" press("Add")
press("✓ Tag: Quick") press("✓ Category: Breakfast") press("New category") top().input = "Breakfast" press("Add") press("Done") press("Back")
assert(shared.pause_auto_suspend == false and row("★ Pancakes").mandatory == "Breakfast")
menu("Show only...") press("★ Favorites") press("Filter") assert(#shown[1].item_table == 1) menu("Show only...") press("Show everything")
-- A page with no recipe data is read from its text, and says so.
assert(p:received(site .. "/post", ""))
row("A Cocktail").callback() has(top().note, "Check it against the page") has(top().text, "• 1/2 oz Cherry syrup") has(top().text, "Garnish with cherries.")
assert(not top().text:find("Thanks for reading")) press("Remove")
-- Fix by hand.
row("Grandma's soup").callback() press("Edit")
top().input = top().input:gsub("1 onion", "2 onions") press("Done") press("Keep") press("Back")
assert(item("Grandma's soup").recipe.ingredients[2] == "2 onions")

-- Notion is optional, and only ever read.
os.remove(dir .. "/notion-key.txt")
settings_menu("Import from Notion") has(top().text, "This is optional") dismiss()
local f = io.open(dir .. "/notion-key.txt", "w") f:write("\239\187\191ntn_wrong\r\n") f:close()
settings_menu("Import from Notion") has(top().text, "did not accept the key") dismiss()
f = io.open(dir .. "/notion-key.txt", "w") f:write("\239\187\191ntn_test\r\n") f:close()
-- A normal page, a print page behind a redirect, a blocked page with clipped text, and a blank one.
settings_menu("Import from Notion") has(top().text, "4 links in Notion") has(top().text, "3 new") has(top().text, "1 could not be read") dismiss()
assert(row("Buffalo dip") and row("Blank").mandatory == "Couldn't read this one" and p.items.p1.tags.Quick)
row("Blank").callback() has(top().title, "Couldn't read this one") UIManager:close(top())
row("Blocked salad").callback() has(top().note, "text saved in Notion, because the web page didn't work: The site answered with error 403") has(top().text, "• 2 cups all-purpose flour")
press("Remove")
assert(not p.items.p3 and #shown == 1)
p.items.p2.category = "Dips"
settings_menu("Import from Notion") dismiss()
assert(not p.items.p3 and p.items.p2.category == "Dips", "deleted stays deleted, and nothing here is overwritten")
assert(net.request(site .. "/test/writes") == "0", "nothing was written to Notion")

-- Backup and restore.
settings_menu("Back up") has(top().text, "2 recipes backed up") dismiss()
local saved = item("Grandma's soup")
for id in pairs(p.items) do p.items[id] = nil end
settings_menu("Restore a backup") has(top().text, "Restore 2 recipes?") top().ok_callback() UIManager:close(top()) dismiss()
local back = item("Grandma's soup")
assert(back.confirmed and back.recipe.ingredients[2] == "2 onions" and #back.recipe.steps == #saved.recipe.steps)
for _, i in pairs(p.items) do if i.favorite then assert(i.category == "Breakfast" and i.tags.Kids and not i.tags.Quick) end end
f = io.open(dir .. "/recipes-backup.json", "w") f:write('{"recipes":{"a":{"title":"Odd","tags":[1],"recipe":{"ingredients":["1 cup milk",{"x":1}],"time":"soon"}},"b":7,"c":{"title":5,"recipe":{}}}}') f:close()
settings_menu("Restore a backup") has(top().text, "Restore 1 recipes?") top().ok_callback() UIManager:close(top()) dismiss()
row("Odd").callback() has(top().text, "• 1 cup milk") press("Back")
f = io.open(dir .. "/recipes-backup.json", "w") f:write("not json") f:close()
settings_menu("Restore a backup") has(top().text, "no recipes in this file") dismiss()

-- Over USB, with no connection at all.
settings_menu("Add from USB") has(top().text, "1 recipes added") has(top().text, "empty.html") dismiss()
row("Soup").callback() press("Keep") press("Back")
net.API = "https://localhost:1"
settings_menu("Import from Notion") has(top().text, "Import stopped") dismiss()
assert(item("Soup"), "a failed import removes nothing")

-- Updates. The repository starts out the same as what is installed.
local function sh(command) run((command:gsub("@", dir))) end
local function content(path) local file = io.open(dir .. path, "rb") local s = file and file:read("*a") if file then file:close() end return s end
local function change(name, s) local file = io.open(dir .. "/repo/" .. name, "wb") file:write(s) file:close() end
local function github(how) assert(net.request(site .. "/test/github/" .. how)) end
sh("cp -r '" .. root .. "/recipescreen.koplugin' @/plugin && cp -r @/plugin @/repo")
menu("Check for updates") has(top().text, "You have the latest version") dismiss() assert(not restart)
local before, new = content("/plugin/recipescreen_recipe.lua"), content("/plugin/recipescreen_recipe.lua") .. "-- new\n"
change("recipescreen_recipe.lua", new) change("recipescreen_extra.lua", "return {}\n")
-- Whatever goes wrong, the installed version stays as it is.
local function refuses(why) menu("Check for updates") has(top().text, why) dismiss() assert(not restart and content("/plugin/recipescreen_recipe.lua") == before and not content("/recipescreen-previous/main.lua")) end
github("404") refuses("Is it still public") github("403") refuses("wants a break") github("cut") refuses("did not arrive whole") github("ok")
local main = content("/repo/main.lua")
change("main.lua", main .. "\nlocal x = ") refuses("doesn't start on this reader")
change("main.lua", 'require("recipescreen_missing")') refuses("doesn't start on this reader")
os.remove(dir .. "/repo/main.lua") refuses("doesn't hold the whole add-on")
change("main.lua", main)
-- The daily look only tells. A tap installs.
mailFile("abcd efgh ijkl mnop") data.update_looked = 0 p.senders = {} p:onResume() for _ = 1, 3 do tick() end
assert(content("/plugin/recipescreen_recipe.lua") == before) row("An update is ready. Tap to install it.").callback()
has(restart, "The update is in place") assert(content("/plugin/recipescreen_recipe.lua") == new and content("/plugin/recipescreen_extra.lua") and content("/recipescreen-previous/recipescreen_recipe.lua") == before)
assert(not pcall(row, "An update is ready. Tap to install it."))
menu("Check for updates") has(top().text, "You have the latest version") dismiss()
settings_menu("Go back to the version before the update") has(restart, "earlier version is back")
assert(content("/plugin/recipescreen_recipe.lua") == before and not content("/plugin/recipescreen_extra.lua") and content("/recipescreen-previous/recipescreen_recipe.lua") == new)
print("add-on: all checks passed")
