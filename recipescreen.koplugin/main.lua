--[[
Recipe screen: keeps recipes on this reader, with scaling, unit conversion, categories, tags and favorites.
The way in is one mail address that is only for recipes: a recipe page shared to it appears here by itself, marked New.
Phones on the home WiFi, USB and Notion are other ways in, and sit in Settings.
A photo of a recipe works too, when there is a key for Google's Gemini, which turns it into text.
Reading and cooking work with WiFi off, and the list never waits for WiFi.

What the reader opens to the home network, and only while Receive recipes is on screen, is in recipescreen_receive.lua.

Opening at start-up and keeping the reader awake follow the approach of Lardo
(https://github.com/ArturZurawski/lardo.koplugin, MIT, copyright 2026 az).
]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Device = require("device")
local IconButton = require("ui/widget/iconbutton")
local ImageViewer = require("ui/widget/imageviewer")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local PluginShare = require("pluginshare")
local QRWidget = require("ui/widget/qrwidget")
local RenderImage = require("ui/renderimage")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TitleBar = require("ui/widget/titlebar")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local base64_to_bin = require("ffi/sha2").base64_to_bin
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local mail = require("recipescreen_mail")
local net = require("recipescreen_net")
local photo = require("recipescreen_photo")
local receive = require("recipescreen_receive")
local recipe = require("recipescreen_recipe")
local update = require("recipescreen_update")
local View = require("recipescreen_view")
local Screen = Device.screen

local SAVED_LINKS = "20031bb6-65a2-8194-a6bb-000b5ee8a3a9"
local ID = "recipescreen"
local SCALES = { 0.5, 1, 1.5, 2, 3 }
local UNITS = { { "orig", "As written" }, { "metric", "Metric" }, { "weight", "Grams" } }
local TURNS = { [0] = 1, [1] = 3, [3] = 0 } -- upright, landscape, landscape the other way around
local AWAKE_SECONDS = 240
local PORT = 8765
local RECEIVE_SECONDS = 600 -- Receive recipes closes after this long without a visitor
local MAX_WAITING = 50
local CHECK_LIMIT = 300 -- a check, or the reading of one photo, that takes longer is stopped
local FILTER_ROWS = 8 -- tags and categories on one page of Show only, so that its Filter button stays in view
local UPDATE_EVERY = 24 * 3600 -- seconds between looks for a new version that nobody asked for
local WIFI_WAIT = 60 -- KOReader allows 45 seconds for this
local WIFI_LOOK = 5 -- seconds between looks at whether WiFi is there

pcall(function() require("ui/plugin/insert_menu").add(ID) end)

-- One store for the file browser's and the reader's copy of this plugin.
-- ponytail: every recipe sits in one file that is read at start. Split it per recipe past a few hundred.
local store
local opened_at_start = false

local RecipeScreen = WidgetContainer:extend{ name = ID, is_doc_only = false }

function RecipeScreen:init()
    self.folder = DataStorage:getFullDataDir()
    self.photos = self.folder .. "/recipe-photos"
    store = store or LuaSettings:open(DataStorage:getSettingsDir() .. "/recipescreen.lua")
    self.items = store:readSetting("items", {})
    self.senders = store:readSetting("senders", {}) -- address to true (accepted) or false (refused)
    self.mail_seen = store:readSetting("mail_seen", {})
    self.asks = store:readSetting("asks", {})
    self.removed = store:readSetting("removed", {}) -- Notion links deleted here, so an import leaves them out
    if store:readSetting("sleep_picture") == nil then self:sleepPicture(true) end
    if self.ui and self.ui.menu then self.ui.menu:registerToMainMenu(self) end
    if not opened_at_start and not self.document and G_reader_settings:readSetting("start_with") == ID then
        opened_at_start = true
        UIManager:nextTick(function()
            local ok, err = pcall(function() self:showList() end)
            if not ok then logger.err("Recipe screen: could not open at start:", err) end
        end)
    end
end

function RecipeScreen:addToMainMenu(menu_items)
    menu_items[ID] = { text = "Recipes", callback = function() self:showList() end }
    local start = menu_items.start_with
    if start and start.sub_item_table then
        table.insert(start.sub_item_table, {
            text = "recipes",
            radio = true,
            checked_func = function() return G_reader_settings:readSetting("start_with") == ID end,
            callback = function() G_reader_settings:saveSetting("start_with", ID) end,
        })
    end
end

local function save()
    store:flush()
end

local function say(text)
    UIManager:show(InfoMessage:new{ text = text })
end

---- the list ---------------------------------------------------------------

-- The filter is nil, or { text, favorite, tags = { name = true }, categories = { name = true } }.
-- A recipe fits when it has every chosen tag, one of the chosen categories, and every word of the search.
function RecipeScreen:fits(item)
    local f = self.filter
    if not f then return true end
    if f.favorite and not item.favorite then return false end
    if next(f.categories) and not f.categories[item.category or ""] then return false end
    for tag in pairs(f.tags) do if not item.tags[tag] then return false end end
    if not f.text then return true end
    local all = { item.title, item.category or "" }
    for tag in pairs(item.tags) do all[#all + 1] = tag end
    for _, line in ipairs(item.recipe and item.recipe.ingredients or {}) do all[#all + 1] = line end
    all = table.concat(all, "\n"):lower()
    for word in f.text:lower():gmatch("%S+") do
        if not all:find(word, 1, true) then return false end
    end
    return true
end

function RecipeScreen:setFilter(f)
    self.filter = f and (f.text or f.favorite or next(f.tags) or next(f.categories)) and f or nil
    self:refreshList(true)
end

function RecipeScreen:title()
    local f, parts = self.filter, {}
    if not f then return "Recipes" end
    for _, kind in ipairs({ "categories", "tags" }) do
        for name in pairs(f[kind]) do parts[#parts + 1] = name end
    end
    table.sort(parts)
    if f.favorite then table.insert(parts, 1, "★") end
    if f.text then table.insert(parts, 1, "“" .. f.text .. "”") end
    return table.concat(parts, ", ")
end

function RecipeScreen:names(kind)
    local seen, out = {}, {}
    for _, item in pairs(self.items) do
        if kind == "tag" then
            for tag in pairs(item.tags) do seen[tag] = true end
        elseif item.category then
            seen[item.category] = true
        end
    end
    for name in pairs(seen) do
        if name ~= "Food" then out[#out + 1] = name end
    end
    table.sort(out)
    return out
end

function RecipeScreen:rows()
    local rows = {}
    for id, item in pairs(self.items) do
        if self:fits(item) then
            rows[#rows + 1] = {
                text = (item.favorite and "★ " or "") .. item.title,
                mandatory = item.pending and "Photo, not read yet" or not item.recipe and "Couldn't read this one" or item.confirmed and item.category or not item.confirmed and "New" or nil,
                -- New ones come first, the latest on top.
                order = item.confirmed and "1" .. item.title:lower() or ("0%012d"):format(1e11 - (item.at or 0)),
                callback = function() self:open(id) end,
            }
        end
    end
    table.sort(rows, function(a, b) return a.order < b.order end)
    if #rows == 0 then
        local settings = self:mailSettings()
        rows[1] = next(self.items) and { text = "No recipe fits. Tap here to show everything.", callback = function() self:setFilter(nil) end } or { text = settings and "No recipes yet. Email a recipe link to " .. settings.address
            or "No recipes yet. Tap the menu at the top left, then Settings." }
    end
    if store:readSetting("update_ready") then
        table.insert(rows, 1, { text = "An update is ready. Tap to install it.", callback = function() self:update() end })
    end
    for i, address in ipairs(self.asks) do
        table.insert(rows, i, { text = "Accept recipes from " .. address .. "?", mandatory = "Yes or No", callback = function() self:answer(address) end })
    end
    return rows
end

-- KOReader's title bar, with a bigger menu button and a search button beside it. Each has its own space, so a tap can't hit the wrong one.
function RecipeScreen:titleBar()
    local size, pad = Screen:scaleBySize(40), Screen:scaleBySize(12)
    local bar = TitleBar:new{
        width = Screen:getWidth(),
        fullscreen = "true",
        title = self:title(),
        title_h_padding = size + 2 * pad, -- keeps a long title off the search button
        button_padding = pad,
        left_icon = "appbar.menu",
        left_icon_size_ratio = 1,
        left_icon_tap_callback = function() self:showMenu() end,
        close_callback = function() self.list:onClose() end,
    }
    bar.left_button.padding_right, bar.left_button.padding_bottom = pad, pad
    bar.left_button:update()
    table.insert(bar, IconButton:new{
        icon = "appbar.search",
        width = size,
        height = size,
        padding = pad,
        overlap_offset = { size + 3 * pad, 0 },
        callback = function() self:search() end,
    })
    self.wifi_icon = IconButton:new{
        icon = self:wifiIcon(),
        width = size,
        height = size,
        padding = pad,
        overlap_offset = { Screen:getWidth() - 2 * (size + 2 * pad) - pad, 0 },
        callback = function() self:toggleWiFi() end,
    }
    table.insert(bar, self.wifi_icon)
    return bar
end

---- WiFi -------------------------------------------------------------------

-- WiFi is off between uses. A mail check, an update or a link turns it on for as long as that takes.
-- Turned on with the icon, it stays on until the icon is tapped again or the Kindle sleeps.

local function later(seconds, step) UIManager:scheduleIn(seconds, step) end

-- Turns WiFi on, and calls `yes` once it is really there or `no` after a minute.
-- It asks again every 20 seconds, because the Kindle can miss it just after a sleep.
local function waitForWiFi(wait, yes, no)
    local waited = 0
    local function look()
        if waited % 20 == 0 then NetworkMgr:restoreWifiAsync() end
        if NetworkMgr:isConnected() and NetworkMgr:hasDefaultRoute() then return yes() end
        if waited >= WIFI_WAIT then return no() end
        waited = waited + 1
        wait(1, look)
    end
    look()
end

-- Turns WiFi off, unless something still needs it.
function RecipeScreen:releaseWiFi()
    if self.wifi_by_hand or self.wifi_busy or self.checking or self.receiver then return end
    NetworkMgr:turnOffWifi()
end

-- For what someone asked for on the screen. WiFi stays on until `work` calls the function that it gets.
function RecipeScreen:withWiFi(work)
    if self.wifi_busy then return end
    self.wifi_busy = true
    local info = not NetworkMgr:isConnected() and InfoMessage:new{ text = "Turning WiFi on..." }
    if info then UIManager:show(info) end
    local function done()
        self.wifi_busy = nil
        self:releaseWiFi()
    end
    waitForWiFi(later, function()
        if info then UIManager:close(info) end
        work(done)
    end, function()
        if info then UIManager:close(info) end
        done()
        say("There is no WiFi. Tap the WiFi icon on the main screen to choose a network.")
    end)
end

function RecipeScreen:online(work)
    self:withWiFi(function(done)
        Trapper:wrap(function()
            local ok, answer = pcall(work)
            Trapper:clear()
            if not ok then logger.err("Recipe screen:", answer) end
            if answer then say(ok and answer or "Something went wrong:\n" .. tostring(answer)) end
            done()
        end)
    end)
end

function RecipeScreen:wifiIcon() return NetworkMgr:isConnected() and "wifi.open.100" or "wifi.open.0" end

function RecipeScreen:watchWiFi()
    self:stopWatching()
    self.wifi_task = function()
        if not self.list then return end
        local icon = self:wifiIcon()
        if icon ~= self.wifi_icon.icon then
            self.wifi_icon:setIcon(icon)
            if not self.viewer then UIManager:setDirty(self.list, function() return "ui", self.wifi_icon.dimen end) end
        end
        UIManager:scheduleIn(WIFI_LOOK, self.wifi_task)
    end
    self.wifi_task()
end

function RecipeScreen:stopWatching()
    if self.wifi_task then UIManager:unschedule(self.wifi_task) end
end

function RecipeScreen:toggleWiFi()
    if not NetworkMgr:isConnected() then
        self.wifi_by_hand = true
        NetworkMgr:toggleWifiOn(nil, nil, true) -- shows the networks if it knows none of them
        self:watchWiFi()
        return
    end
    UIManager:show(ConfirmBox:new{
        text = "WiFi is on. Turn it off?",
        ok_text = "Turn off",
        ok_callback = function()
            self.wifi_by_hand = nil
            self:stopCheck(true)
            NetworkMgr:toggleWifiOff(nil, true)
            self:watchWiFi()
        end,
    })
end

function RecipeScreen:showList()
    if self.list then UIManager:close(self.list) end
    self.list = Menu:new{
        custom_title_bar = self:titleBar(),
        item_table = self:rows(),
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        is_borderless = true,
        is_popout = false,
        covers_fullscreen = true,
        items_per_page = 10,
        -- Menu calls close_callback after every tap on a row too, so the closing is caught here.
        onCloseAllMenus = function(menu)
            UIManager:show(ConfirmBox:new{
                text = "Close Recipes?",
                ok_text = "Close",
                ok_callback = function()
                    UIManager:close(menu)
                    self:stopWatching()
                    self.list = nil
                end,
            })
            return true
        end,
    }
    self.list.custom_title_bar.show_parent = self.list
    UIManager:show(self.list)
    self:watchWiFi()
    self:check()
end

function RecipeScreen:refreshList(from_top)
    if self.list then self.list:switchItemTable(self:title(), self:rows(), from_top and 1 or -1) end
end

-- The search bar takes the place of the title bar while someone types.
function RecipeScreen:search()
    local f = self.filter or { tags = {}, categories = {} }
    local dialog
    local function go(text)
        UIManager:close(dialog)
        f.text = text and text:match("%S") and text:match("^%s*(.-)%s*$") or nil
        self:setFilter(f)
    end
    dialog = InputDialog:new{
        title = "Search",
        input = f.text,
        input_hint = "Name, ingredient or label",
        width = Screen:getWidth() - 2 * Size.border.window,
        is_movable = false,
        buttons = { {
            { text = "Cancel", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Clear", enabled = f.text ~= nil, callback = function() go(nil) end },
            { text = "Search", is_enter_default = true, callback = function() go(dialog:getInputText()) end },
        } },
    }
    dialog[1] = dialog.dialog_frame -- without the container that centers it, it sits at the top
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- A list of choices. With `button`, the header button it belongs to, it hangs under that.
function RecipeScreen:choose(title, choices, button)
    local dialog
    local buttons = {}
    for _, c in ipairs(choices) do
        buttons[#buttons + 1] = { { text = c[1], menu_style = true, callback = function()
            UIManager:close(dialog)
            c[2]()
        end } }
    end
    dialog = ButtonDialog:new{ title = title, buttons = buttons, width_factor = button and 0.6, anchor = button and function() return button.dimen, true end }
    UIManager:show(dialog)
end

-- KOReader's own window for the light, or nil on a reader without one.
local function brightness()
    return Device:hasFrontlight() and { "Brightness", function() Device:showLightDialog() end } or nil
end

function RecipeScreen:showMenu()
    local choices = {
        { "Show only...", function() self:chooseFilter() end },
        { "Labels", function() self:manageLabels() end },
        { "Check for new recipes", function() self:check(true) end },
        { "Check for updates", function() self:update() end },
        { "Settings", function() self:showSettings() end },
    }
    table.insert(choices, 3, brightness())
    self:choose(nil, choices, self.list.custom_title_bar.left_button)
end

function RecipeScreen:showSettings()
    local at_start = G_reader_settings:readSetting("start_with") == ID
    local choices = {
        { "Open at start: " .. (at_start and "on" or "off"), function()
            G_reader_settings:saveSetting("start_with", at_start and "filemanager" or ID)
            self:showSettings()
        end },
        { "Sleep picture: " .. (store:readSetting("sleep_picture") and "on" or "off"), function()
            self:sleepPicture(not store:readSetting("sleep_picture"))
            self:showSettings()
        end },
        { "Who can send", function() self:showSenders() end },
        { "Test the connection", function() self:checkConnection() end },
        { "Back up", function() self:backUp() end },
        { "Restore a backup", function() self:restore() end },
        { "Receive from a phone on this WiFi", function() self:receive() end },
        { "Add from USB", function() self:addFromUSB() end },
        { "Import from Notion", function() self:import() end },
    }
    if update.hasPrevious(self.folder) then
        choices[#choices + 1] = { "Go back to the version before the update", function()
            local ok, err = update.goBack(self.path, self.folder)
            if ok then UIManager:askForRestart("The earlier version is back. It starts when KOReader restarts.") else say("Couldn't go back:\n" .. tostring(err)) end
        end }
    end
    self:choose("Settings", choices)
end

-- Has KOReader show the picture while the reader sleeps, or go back to what it showed before.
function RecipeScreen:sleepPicture(on)
    local path = self.folder .. "/recipe-sleep.png"
    local use = { screensaver_type = "document_cover", screensaver_document_cover = path, screensaver_show_message = false }
    if on then
        local f = io.open(path, "wb")
        if not f then return end
        f:write(base64_to_bin((require("recipescreen_sleep"):gsub("%s", ""))))
        f:close()
        local before = {}
        for key in pairs(use) do before[key] = G_reader_settings:readSetting(key) end
        store:saveSetting("sleep_before", before)
    else
        use = store:readSetting("sleep_before", {})
    end
    for _, key in ipairs({ "screensaver_type", "screensaver_document_cover", "screensaver_show_message" }) do
        if use[key] == nil then G_reader_settings:delSetting(key) else G_reader_settings:saveSetting(key, use[key]) end
    end
    store:saveSetting("sleep_picture", on)
    save()
end

--- Asks GitHub for a new version, and installs it. Your recipes and settings are kept outside the add-on, so they stay.
function RecipeScreen:update()
    self:online(function()
        Trapper:info("Checking for updates...")
        local files, differs = update.look(self.path)
        if not files then return "Couldn't check for updates.\n\n" .. differs end
        if differs then
            Trapper:info("Getting the new version...")
            local ok, err = update.install(self.path, self.folder, files)
            if not ok then return "The update didn't work, so nothing changed.\n\n" .. tostring(err) end
        end
        store:saveSetting("update_ready", false)
        save()
        self:refreshList()
        if not differs then return "You have the latest version." end
        UIManager:askForRestart("The update is in place. It starts when KOReader restarts.")
    end)
end

-- Tags on the left, categories on the right. Nothing changes until Filter is tapped.
function RecipeScreen:chooseFilter(f, page)
    if not f then
        local now = self.filter or { tags = {}, categories = {} }
        f = { text = now.text, favorite = now.favorite, tags = {}, categories = {} }
        for _, kind in ipairs({ "tags", "categories" }) do
            for name in pairs(now[kind]) do f[kind][name] = true end
        end
    end
    page = page or 1
    local dialog
    local tags, categories = self:names("tag"), self:names("category")
    local pages = math.max(1, math.ceil(math.max(#tags, #categories) / FILTER_ROWS))
    local function close(after)
        return function()
            UIManager:close(dialog)
            if after then after() end
        end
    end
    local function box(kind, name)
        if not name then return { text = "", enabled = false } end
        return { text = name, checked_func = function() return f[kind][name] == true end, callback = function() f[kind][name] = not f[kind][name] or nil end }
    end
    local buttons = {
        { { text = "★ Favorites", checked_func = function() return f.favorite == true end, callback = function() f.favorite = not f.favorite or nil end } },
        { { text = #tags > 0 and "Tags" or "No tags yet", enabled = false }, { text = #categories > 0 and "Categories" or "No categories yet", enabled = false } },
    }
    for i = (page - 1) * FILTER_ROWS + 1, math.min(page * FILTER_ROWS, math.max(#tags, #categories)) do
        buttons[#buttons + 1] = { box("tags", tags[i]), box("categories", categories[i]) }
    end
    if pages > 1 then
        buttons[#buttons + 1] = { { text = ("More (page %d of %d)"):format(page, pages), callback = close(function() self:chooseFilter(f, page % pages + 1) end) } }
    end
    buttons[#buttons + 1] = {
        { text = "Show everything", callback = close(function() self:setFilter(nil) end) },
        { text = "Filter", callback = close(function() self:setFilter(f) end) },
    }
    dialog = ButtonDialog:new{ title = "Show only", title_align = "center", buttons = buttons }
    UIManager:show(dialog)
end

---- labels -----------------------------------------------------------------

local KINDS = { category = "Category: ", tag = "Tag: " }

local function hasLabel(item, kind, name)
    if kind == "tag" then return item.tags[name] == true end
    return item.category == name
end

-- A recipe has any number of tags, and one category at most.
local function setLabel(item, kind, name, on)
    if kind == "tag" then item.tags[name] = on or nil else item.category = on and name or nil end
end

-- Every recipe that has the old name gets the new one, or loses the label when there is no new one.
function RecipeScreen:rename(kind, old, new)
    for _, item in pairs(self.items) do
        if hasLabel(item, kind, old) then
            setLabel(item, kind, old, false)
            if new then setLabel(item, kind, new, true) end
        end
    end
    local chosen = self.filter and self.filter[kind == "tag" and "tags" or "categories"]
    if chosen and chosen[old] then
        chosen[old] = nil
        if new then chosen[new] = true end
        self:setFilter(self.filter)
    end
    save()
    self:refreshList()
end

function RecipeScreen:askRename(kind, old)
    self:ask("Rename " .. old, old, function(new)
        if new == old then return self:manageLabels() end
        local function go()
            self:rename(kind, old, new)
            self:manageLabels()
        end
        for _, name in ipairs(self:names(kind)) do
            if name == new then
                UIManager:show(ConfirmBox:new{
                    text = "There already is a " .. kind .. " called " .. new .. ". Put both together? They can't be taken apart again.",
                    ok_text = "Put together",
                    ok_callback = go,
                })
                return
            end
        end
        go()
    end, old)
end

-- All labels, with the number of recipes that have each one.
function RecipeScreen:manageLabels()
    local choices = {
        { "New tag", function() self:ask("New tag", "Quick", function(name) self:tick("tag", name) end) end },
        { "New category", function() self:ask("New category", "Dinner", function(name) self:tick("category", name) end) end },
    }
    for _, kind in ipairs({ "category", "tag" }) do
        for _, name in ipairs(self:names(kind)) do
            local count = 0
            for _, item in pairs(self.items) do if hasLabel(item, kind, name) then count = count + 1 end end
            choices[#choices + 1] = { KINDS[kind] .. name .. " (" .. count .. ")", function()
                self:choose(KINDS[kind] .. name, {
                    { "Choose its recipes", function() self:tick(kind, name) end },
                    { "Rename", function() self:askRename(kind, name) end },
                    { "Delete", function()
                        UIManager:show(ConfirmBox:new{
                            text = "Delete the " .. kind .. " " .. name .. "? The " .. count .. " recipes that have it stay, without it.",
                            ok_text = "Delete",
                            ok_callback = function()
                                self:rename(kind, name, nil)
                                self:manageLabels()
                            end,
                        })
                    end },
                })
            end }
        end
    end
    choices[#choices + 1] = { "Done", function() end }
    self:choose("Labels", choices)
end

--- Every recipe in one list. A tap gives it the label, or takes it away.
function RecipeScreen:tick(kind, name)
    local menu
    local ids = {}
    for id in pairs(self.items) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b) return self.items[a].title:lower() < self.items[b].title:lower() end)
    local function rows()
        local out = {}
        for i, id in ipairs(ids) do
            local item = self.items[id]
            local other = kind == "category" and item.category ~= name and item.category or nil
            out[i] = { text = (hasLabel(item, kind, name) and "✓ " or "    ") .. item.title, mandatory = other, callback = function()
                setLabel(item, kind, name, not hasLabel(item, kind, name))
                save()
                menu:switchItemTable(nil, rows(), -1)
            end }
        end
        return out
    end
    menu = Menu:new{
        title = KINDS[kind] .. name,
        subtitle = "Tap every recipe that it fits. Close when done.",
        item_table = rows(),
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        is_borderless = true,
        is_popout = false,
        covers_fullscreen = true,
        items_per_page = 10,
        onCloseAllMenus = function()
            UIManager:close(menu)
            self:refreshList()
            return true
        end,
    }
    UIManager:show(menu)
end

---- one recipe -------------------------------------------------------------

-- `turned` leaves the screen the way it is, for when another recipe screen follows.
function RecipeScreen:close(turned)
    if self.viewer then
        UIManager:close(self.viewer)
        self.viewer = nil
    end
    self:keepAwake(false)
    if not turned then self:turn(nil) end
end

-- Turns the screen for a table. nil puts it back the way it was.
function RecipeScreen:turn(mode)
    if mode and not self.upright then self.upright = Screen:getRotationMode() end
    local to = mode or self.upright
    if not mode then self.upright = nil end
    if to and to ~= Screen:getRotationMode() then
        Screen:setRotationMode(to)
        UIManager:setDirty("all", "full")
    end
end

-- `header` shows the header of a table from the start.
function RecipeScreen:open(id, scale, units, header)
    local item = self.items[id]
    if not item.recipe then
        self:close()
        local choices = { { "Remove", function() self:remove(id) end } }
        if item.url or item.photos then table.insert(choices, 1, { "Try again", function() self:tryAgain(id) end }) end
        if item.photos then table.insert(choices, 1, { "Show the photo", function() self:showPhotos(id) end }) end
        self:choose((item.pending and "This photo hasn't been read yet" or "Couldn't read this one") .. "\n\n" .. item.title .. "\n" .. (item.url or "") .. (item.sender and "\nFrom " .. item.sender or "")
            .. "\n\n" .. (item.problem or ""), choices)
        return
    end
    scale, units = scale or 1, units or store:readSetting("units") or "orig"
    self:close(true)
    local as_table = store:readSetting("as_table") and #item.recipe.ingredients > 0 and #item.recipe.steps > 0
    local bar
    if not item.confirmed then
        bar = { {
            { text = "Remove", font_bold = false, callback = function() self:remove(id) end },
            { text = "Keep", callback = function()
                item.confirmed, item.other = true, nil
                save()
                self:open(id, scale, units)
            end },
        } }
        if item.other then
            table.insert(bar, 1, { { text = item.clipped and "Use web page" or "Use Notion text", font_bold = false, callback = function()
                item.recipe, item.other = item.other, item.recipe
                item.clipped = not item.clipped
                save()
                self:open(id, scale, units)
            end } })
        end
    end
    local note = ""
    if not item.confirmed then
        note = (item.sender and "From " .. item.sender .. "\n" or "")
            .. (item.clipped and "This is the text saved in Notion" .. (item.problem and ", because the web page didn't work: " .. item.problem or ".") .. "\n" or "")
            .. (item.recipe.guessed and "This page has no recipe data, so I read it from the text. Check it against the page.\n" or "")
            .. (item.photos and "Read from a photo. Check every amount against it.\n" or "")
            .. (item.photos and recipe.toText(item.recipe):find("[?]", 1, true) and "[?] marks what could not be read.\n" or "")
            .. (item.some and "The mail had more photos than can be read at once, so some are missing here.\n" or "")
            .. (item.others and "The photo shows more than one recipe. Only one was read.\n" or "")
            .. (#item.recipe.ingredients == 0 and "I found no ingredient list.\n" or "") .. "\n"
    end
    local status = { recipe.summary(item.recipe, scale), recipe.pretty(scale) .. "×" }
    if status[1] == "" then table.remove(status, 1) end
    for _, u in ipairs(UNITS) do if u[1] == units then status[#status + 1] = u[2] end end
    local text = recipe.render(item.recipe, scale, units, function(s) return TextBoxWidget.PTF_BOLD_START .. s .. TextBoxWidget.PTF_BOLD_END end)
    local function show(in_table)
        self:turn(in_table and (store:readSetting("table_turn") or 1) or nil)
        return View:new{
            title = item.title, status = table.concat(status, "  ·  "), favorite = item.favorite, bar = bar,
            note = (in_table and "" or TextBoxWidget.PTF_HEADER) .. note, text = text, recipe = item.recipe, scale = scale, units = units, as_table = in_table,
            header_shown = header or bar ~= nil, -- a new recipe has its warnings and Keep there
            onBack = function() self:closeToList() end,
            onFavorite = function()
                item.favorite = not item.favorite
                save()
                self:open(id, scale, units, true)
            end,
            onSwitch = function()
                store:saveSetting("as_table", not as_table)
                save()
                self:open(id, scale, units)
            end,
            onStatus = function(button) self:chooseAmounts(id, scale, units, button) end,
            onMenu = function(button) self:showRecipeMenu(id, scale, units, button) end,
        }
    end
    local ok, view = pcall(show, as_table)
    if not ok then
        logger.err("Recipe screen: no table for", item.title, view)
        as_table, view = false, show(false)
    end
    self.viewer = view
    UIManager:show(self.viewer)
    self:keepAwake(true)
end

-- How much, and in what units. The choices that hold now are gray.
function RecipeScreen:chooseAmounts(id, scale, units, button)
    local dialog
    local function choice(text, now, s, u)
        return { text = text, font_bold = now, background = now and Blitbuffer.COLOR_LIGHT_GRAY or nil, callback = function()
            UIManager:close(dialog)
            store:saveSetting("units", u)
            save()
            self:open(id, s, u)
        end }
    end
    local rows = { {}, {} }
    for i, s in ipairs(SCALES) do rows[1][i] = choice(recipe.pretty(s) .. "×", s == scale, s, units) end
    for i, u in ipairs(UNITS) do rows[2][i] = choice(u[2], u[1] == units, scale, u[1]) end
    dialog = ButtonDialog:new{ buttons = rows, anchor = function() return button.dimen, true end }
    UIManager:show(dialog)
end

function RecipeScreen:showRecipeMenu(id, scale, units, button)
    local item = self.items[id]
    local choices = {
        { "Labels", function() self:editLabels(id) end },
        { "Rename", function()
            self:ask("Rename", nil, function(name)
                item.title, item.recipe.title = name, name
                save()
                self:open(id, scale, units)
            end, item.title)
        end },
        { "Edit", function() self:edit(id) end },
    }
    if item.photos then choices[#choices + 1] = { "Show the photo", function() self:showPhotos(id) end } end
    if self.viewer.as_table then
        choices[#choices + 1] = { "Turn the screen", function()
            store:saveSetting("table_turn", TURNS[Screen:getRotationMode()] or 1)
            save()
            self:open(id, scale, units)
        end }
    end
    choices[#choices + 1] = brightness()
    if item.confirmed then choices[#choices + 1] = { "Remove", function() self:askRemove(id) end } end
    self:choose(nil, choices, button)
end

function RecipeScreen:closeToList()
    self:close()
    self:refreshList()
end

-- With `old`, that is the text to change.
function RecipeScreen:ask(title, hint, done, old)
    local dialog
    dialog = InputDialog:new{
        title = title,
        input_hint = hint,
        input = old,
        buttons = { {
            { text = "Cancel", id = "close", callback = function() UIManager:close(dialog) end },
            { text = old and "Rename" or "Add", is_enter_default = true, callback = function()
                local name = dialog:getInputText():match("^%s*(.-)%s*$")
                UIManager:close(dialog)
                if name ~= "" then done(name) end
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Stays open, so that several labels take one visit.
function RecipeScreen:editLabels(id)
    local item = self.items[id]
    local function set(kind, name, on)
        setLabel(item, kind, name, on)
        save()
        self:editLabels(id)
    end
    local choices = {
        { "New category", function() self:ask("New category", "Dinner", function(name) set("category", name, true) end) end },
        { "New tag", function() self:ask("New tag", "Quick", function(name) set("tag", name, true) end) end },
    }
    for _, kind in ipairs({ "category", "tag" }) do
        for _, name in ipairs(self:names(kind)) do
            local has = hasLabel(item, kind, name)
            choices[#choices + 1] = { (has and "✓ " or "") .. KINDS[kind] .. name, function() set(kind, name, not has) end }
        end
    end
    choices[#choices + 1] = { "Done", function() end }
    self:choose(item.title, choices)
end

function RecipeScreen:remove(id)
    if self.items[id].from_notion then self.removed[id] = true end
    for _, name in ipairs(self.items[id].photos or {}) do os.remove(self.photos .. "/" .. name) end
    self.items[id] = nil
    save()
    self:closeToList()
end

-- A kept recipe may have been fixed and labeled, so it isn't lost to one tap.
function RecipeScreen:askRemove(id)
    UIManager:show(ConfirmBox:new{
        text = "Remove " .. self.items[id].title .. " from this reader?",
        ok_text = "Remove",
        ok_callback = function() self:remove(id) end,
    })
end

-- Upright, whatever way the phone was held. One photo is in memory at a time, and it can be zoomed to check an amount.
function RecipeScreen:showPhotos(id)
    local images = { image_disposable = true }
    for _, name in ipairs(self.items[id].photos) do
        local path = self.photos .. "/" .. name
        local f = not name:match("%.heic$") and io.open(path, "rb")
        if f then
            local degrees = photo.turn(f:read(64 * 1024) or "")
            f:close()
            images[#images + 1] = function()
                local image = RenderImage:renderImageFile(path) or RenderImage:renderCheckerboard(Screen:getWidth(), Screen:getHeight(), Screen.bb:getType())
                if degrees == 0 then return image end
                local turned = image:rotatedCopy(degrees)
                image:free()
                return turned
            end
        end
    end
    if #images == 0 then
        say("This reader can't show this kind of photo. You can see it in the recipes mailbox.")
        return
    end
    UIManager:show(ImageViewer:new{ image = images, title_text = self.items[id].title, fullscreen = true })
end

function RecipeScreen:tryAgain(id)
    if self.items[id].photos then
        self.items[id].pending = true
        save()
        self:refreshList()
        self:stopCheck(true)
        self:check(true)
        return
    end
    self:online(function()
        local item = self.items[id]
        Trapper:info("Reading the page...")
        local found, problem = net.recipe(item.url)
        if found and #found.ingredients > 0 then
            item.recipe, item.problem = found, nil
            if found.title ~= "" then item.title = found.title end
        else
            item.problem = problem or "the page lists no ingredients"
        end
        save()
        self:refreshList()
        return item.recipe and item.title .. " is ready to look at." or "Still couldn't read it: " .. item.problem
    end)
end

function RecipeScreen:edit(id)
    local item = self.items[id]
    self:close()
    local dialog
    dialog = InputDialog:new{
        title = "Edit the recipe",
        input = recipe.toText(item.recipe),
        fullscreen = true,
        allow_newline = true,
        add_nav_bar = true,
        buttons = { {
            { text = "Cancel", id = "close", callback = function()
                UIManager:close(dialog)
                self:open(id)
            end },
            { text = "Done", callback = function()
                local time = item.recipe.time
                item.recipe = recipe.fromText(dialog:getInputText())
                item.recipe.time = time
                if item.recipe.title ~= "" then item.title = item.recipe.title end
                save()
                UIManager:close(dialog)
                self:open(id)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- KOReader's own auto-suspend stops for the flag; the fake key press also resets the Kindle's own timer.
function RecipeScreen:keepAwake(on)
    if self.awake_task then UIManager:unschedule(self.awake_task) end
    if on ~= (self.awake or false) then
        self.awake = on
        PluginShare.pause_auto_suspend = on
    end
    if not on then return end
    self.awake_task = self.awake_task or function()
        pcall(function() UIManager.event_hook:execute("InputEvent") end)
        UIManager:scheduleIn(AWAKE_SECONDS, self.awake_task)
    end
    UIManager:scheduleIn(AWAKE_SECONDS, self.awake_task)
end

function RecipeScreen:onSuspend()
    self:stopReceiving()
    self:stopCheck()
    self:stopWatching()
    self.wifi_by_hand = nil
    if self.awake_task then UIManager:unschedule(self.awake_task) end
end

function RecipeScreen:onResume()
    if self.viewer then self:keepAwake(true) end
    if self.list then
        self:watchWiFi()
        self:check()
    end
end

function RecipeScreen:onCloseWidget()
    self:stopReceiving()
    self:stopCheck()
    self:stopWatching()
    self:close()
end

---- mail -------------------------------------------------------------------

function RecipeScreen:mailSettings()
    local f = io.open(self.folder .. "/recipe-mail.txt")
    if not f then return nil, "There is no mail address yet. Put it in this file:\n" .. self.folder .. "/recipe-mail.txt" end
    local settings, err = mail.settings(f:read("*a"))
    f:close()
    return settings, err
end

--- Looks for new mail in a process of its own, so the list and an open recipe stay usable.
-- Nobody has to ask for it: it runs when the list opens and when the reader wakes. `asked` is for the menu item, which says how it went.
function RecipeScreen:check(asked)
    local settings, err = self:mailSettings()
    if not settings then
        if asked then say(err) end
        return
    end
    if asked then UIManager:show(InfoMessage:new{ text = "Checking for new recipes...", timeout = 2 }) end
    if self.checking then
        self.checking.asked = self.checking.asked or asked
        return
    end
    self.checking = { asked = asked, tried = {} }
    if lfs.attributes(self.photos, "mode") ~= "directory" then lfs.mkdir(self.photos) end
    self:checkMail(settings)
end

function RecipeScreen:every(seconds, step)
    self.check_task = step
    UIManager:scheduleIn(seconds, step)
end

function RecipeScreen:checkMail(settings)
    waitForWiFi(function(seconds, step) self:every(seconds, step) end, function()
        local look = os.time() - store:readSetting("update_looked", 0) > UPDATE_EVERY
        self:run(function()
            local found, err = mail.check(settings, self.mail_seen, self.senders, self.photos)
            if found and look then
                local files, differs = update.look(self.path)
                if files then found.differs = differs end
            end
            return found, err
        end, function(found) self:gotMail(found) end)
    end, function()
        self.checking.again = true
        self:gotMail({ err = "There is no WiFi." })
    end)
end

-- Runs one piece of a check in its own process. `done` gets the table that `work` returned, or {err}.
function RecipeScreen:run(work, done)
    local c = self.checking
    local pid, fd = ffiutil.runInSubProcess(function(_, out)
        local ok, found, err = pcall(work)
        ffiutil.writeToFD(out, net.encode(ok and found or { err = tostring(ok and err or found) }), true)
    end, true)
    if not pid then return done({ err = tostring(fd) }) end
    c.pid, c.fd, c.since = pid, fd, os.time()
    self:waitFor(done)
end

function RecipeScreen:waitFor(done)
    local c = self.checking
    if ffiutil.getNonBlockingReadSize(c.fd) ~= 0 or ffiutil.isSubProcessDone(c.pid) then
        local ok, found = pcall(net.decode, ffiutil.readAllFromFD(c.fd))
        c.fd = nil
        self:reap()
        done(ok and type(found) == "table" and found or { err = "The check stopped early." })
    elseif os.time() - c.since > CHECK_LIMIT then
        self:reap()
        done({ err = "The check took too long." })
    else
        self:every(1, function() self:waitFor(done) end)
    end
end

-- Ends the process of the check, if there is one, and collects what is left of it.
function RecipeScreen:reap()
    local pid, fd = self.checking.pid, self.checking.fd
    self.checking.pid, self.checking.fd = nil, nil
    if not pid then return end
    if fd then
        ffiutil.terminateSubProcess(pid)
        ffiutil.readAllFromFD(fd)
    end
    local function collect()
        if not ffiutil.isSubProcessDone(pid) then UIManager:scheduleIn(5, collect) end
    end
    collect()
end

-- Stops the check, and turns WiFi off, unless it is `kept` on for what comes next.
function RecipeScreen:stopCheck(kept)
    local c = self.checking
    if not c then return end
    if self.check_task then UIManager:unschedule(self.check_task) end
    self:reap()
    self.checking = nil
    if not kept then self:releaseWiFi() end
end

function RecipeScreen:gotMail(found)
    local c = self.checking
    if found.err then
        -- Just after a sleep, the WiFi can look ready before it is. One more try covers that.
        if not c.asked and not c.again and found.err ~= mail.REFUSED then
            c.again = true
            return self:every(10, function() self:checkMail(self:mailSettings()) end)
        end
        self:stopCheck()
        logger.warn("Recipe screen: mail check:", found.err)
        self.mail_problem = found.err
        if c.asked then say("Couldn't check for new recipes.\n\n" .. found.err) end
        return
    end
    self.mail_problem = nil
    local count = 0
    for i, item in ipairs(found.items) do
        local known = false
        for _, have in pairs(self.items) do known = known or item.url ~= nil and have.url == item.url end
        if not known and not self.items[item.id] then
            item.tags, item.at = {}, os.time() - i -- they arrive newest first
            self.items[item.id] = item
            count = count + 1
        end
    end
    for _, id in ipairs(found.seen) do self.mail_seen[id] = true end
    local fresh = found.differs and not store:readSetting("update_ready")
    if found.differs ~= nil then
        store:saveSetting("update_looked", os.time())
        store:saveSetting("update_ready", found.differs)
    end
    c.changed = count > 0 or fresh or table.concat(self.asks, " ") ~= table.concat(found.ask, " ")
    self.asks = found.ask
    store:saveSetting("asks", self.asks)
    save()
    if c.changed and not self.viewer then self:refreshList() end
    self:readPhotos()
end

-- Reads the photos that wait for it, one recipe at a time. What can't be read now waits for the next check.
function RecipeScreen:readPhotos()
    local c, item = self.checking, nil
    for id, i in pairs(self.items) do
        if i.pending and not c.tried[id] and (not item or i.at > item.at) then item = i end
    end
    local key = self:key("gemini-key.txt")
    if item and not key then
        for _, i in pairs(self.items) do
            if i.pending then i.problem = "Reading photos needs a Gemini key in this file:\n" .. self.folder .. "/gemini-key.txt" end
        end
        save()
    end
    if not item or not key then
        self:stopCheck()
        if c.asked and c.problem then say("There is a photo that I couldn't read yet.\n\n" .. c.problem .. "\n\nThe next check tries again.")
        elseif c.asked and not c.changed then say("No new recipes.") end
        return
    end
    c.tried[item.id] = true
    local paths = {}
    for i, name in ipairs(item.photos) do paths[i] = self.photos .. "/" .. name end
    self:run(function() return photo.read(paths, key) end, function(found)
        if self.items[item.id] == item then
            item.problem = found.why or found.err
            item.pending = (found.later or found.err) and true or nil
            if found.recipe then
                item.recipe, item.others = found.recipe, found.others or nil
                if found.recipe.title ~= "" then item.title = found.recipe.title end
            end
            c.changed, c.problem = true, item.pending and item.problem or nil
            save()
            if not self.viewer then self:refreshList() end
        end
        if found.later then c.tried = setmetatable({}, { __index = function() return true end }) end -- the others would fare no better
        self:readPhotos()
    end)
end

function RecipeScreen:answer(address)
    local function set(yes)
        return function()
            self.senders[address] = yes
            for i = #self.asks, 1, -1 do
                if self.asks[i] == address then table.remove(self.asks, i) end
            end
            save()
            self:refreshList()
            if yes then
                self:stopCheck(true)
                self:check(true)
            end
        end
    end
    self:choose("Accept recipes from this address from now on?\n\n" .. address, { { "Yes", set(true) }, { "No", set(false) } })
end

function RecipeScreen:showSenders()
    local names, choices = {}, {}
    for address in pairs(self.senders) do names[#names + 1] = address end
    table.sort(names)
    for _, address in ipairs(names) do
        choices[#choices + 1] = { (self.senders[address] and "✓ " or "✗ ") .. address, function()
            self.senders[address] = not self.senders[address]
            save()
            self:showSenders()
        end }
    end
    choices[#choices + 1] = { "Done", function() end }
    self:choose(#names > 0 and "Tap an address to accept or refuse it" or "Nobody has sent a recipe yet. You're asked here the first time someone does.", choices)
end

---- other ways in ----------------------------------------------------------

-- Adds a recipe that is new on this reader.
function RecipeScreen:add(id, found, more)
    local item = { id = id, title = found.title ~= "" and found.title or "Recipe with no name", tags = {}, recipe = found, at = os.time() }
    for k, v in pairs(more or {}) do item[k] = v end
    self.items[id] = item
end

--- What a phone sent. Returns whether it worked, and a message for the sender.
function RecipeScreen:received(url, text)
    url, text = url:match("https?://%S+") or url:match("^%s*(.-)%s*$"), text:gsub("\r\n?", "\n"):match("^%s*(.-)%s*$")
    if url == "" and text == "" then return false, "Add a web address, or paste a recipe." end
    local waiting = 0
    for _, item in pairs(self.items) do
        if url ~= "" and item.url == url and text == "" then return true, item.title .. " is already on the reader." end
        if not item.confirmed then waiting = waiting + 1 end
    end
    if waiting >= MAX_WAITING then return false, "Too many recipes are waiting to be checked on the reader." end
    local found, problem
    if text ~= "" then
        found = recipe.fromText(text)
    else
        found, problem = net.recipe(url)
        if not found or #found.ingredients == 0 then
            return false, "I couldn't read a recipe there: " .. (problem or "the page lists no ingredients") .. ".\n\nCopy the recipe from the page and paste it below."
        end
    end
    self.got = (self.got or 0) + 1
    self:add(("sent:%d:%d"):format(os.time(), self.got), found, { url = url ~= "" and url or nil })
    save()
    self:refreshList()
    return true, found.title .. " is on the reader, with " .. #found.ingredients .. " ingredients. It is marked New there."
end

-- The Kindle's firewall blocks visitors unless told otherwise (KOReader's own web tool does the same).
local function firewall(action)
    if not Device:isKindle() then return end
    os.execute(("iptables -%s INPUT -p tcp --dport %d -m conntrack --ctstate NEW,ESTABLISHED -j ACCEPT"):format(action, PORT))
    os.execute(("iptables -%s OUTPUT -p tcp --sport %d -m conntrack --ctstate ESTABLISHED -j ACCEPT"):format(action, PORT))
end

-- A short word that stays the same, so that a phone can bookmark the page.
local function secretWord()
    local word = store:readSetting("word")
    if not word then
        local letters, f = "abcdefghjkmnpqrstuvwxyz23456789", io.open("/dev/urandom", "rb")
        word = f:read(6):gsub(".", function(c)
            local n = c:byte() % #letters + 1
            return letters:sub(n, n)
        end)
        f:close()
        store:saveSetting("word", word)
        save()
    end
    return word
end

function RecipeScreen:receive()
    self:withWiFi(function(done)
        local host = receive.address()
        if not host then
            done()
            say("This reader has no address on the WiFi yet. Try again in a moment.")
            return
        end
        local count = 0
        self.receiver = receive.new{
            host = host, port = PORT, word = secretWord(),
            received = function(url, text)
                self:receiveLater()
                local ok, good, message = pcall(self.received, self, url, text)
                if not ok then
                    logger.err("Recipe screen:", good)
                    return false, "Something went wrong on the reader."
                end
                if good then
                    count = count + 1
                    UIManager:nextTick(function() self:showReceiver(count) end)
                end
                return good, message
            end,
        }
        done() -- from here on the receiver keeps WiFi on
        firewall("A")
        local ok, err = self.receiver:start()
        if not ok then
            self:stopReceiving()
            say("Could not start receiving: " .. tostring(err))
            return
        end
        UIManager:insertZMQ(self.receiver)
        self:keepAwake(true)
        self:receiveLater()
        self:showReceiver(count)
    end)
end

function RecipeScreen:showReceiver(count)
    if not self.receiver then return end
    if self.receiver_dialog then UIManager:close(self.receiver_dialog) end
    local address = ("http://%s:%d/%s"):format(self.receiver.host, PORT, self.receiver.word)
    local dialog = ButtonDialog:new{
        title = "Send a recipe from your phone\n\nJoin the home WiFi, then scan this or open\n" .. address
            .. (count > 0 and "\n\nReceived: " .. count or ""),
        title_align = "center",
        dismissable = false,
        buttons = { { { text = "Stop receiving", callback = function() self:stopReceiving() end } } },
    }
    local size = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.5)
    dialog:addWidget(QRWidget:new{ text = address, width = size, height = size, not_focusable = true })
    self.receiver_dialog = dialog
    UIManager:show(dialog)
end

-- Starts the quiet time again.
function RecipeScreen:receiveLater()
    self.receive_task = self.receive_task or function() self:stopReceiving() end
    UIManager:unschedule(self.receive_task)
    UIManager:scheduleIn(RECEIVE_SECONDS, self.receive_task)
end

function RecipeScreen:stopReceiving()
    if not self.receiver then return end
    UIManager:removeZMQ(self.receiver)
    self.receiver:stop()
    self.receiver = nil
    firewall("D")
    if self.receive_task then UIManager:unschedule(self.receive_task) end
    if self.receiver_dialog then
        UIManager:close(self.receiver_dialog)
        self.receiver_dialog = nil
    end
    self:keepAwake(self.viewer ~= nil)
    self:releaseWiFi()
    self:refreshList()
end

-- Web pages saved on a computer and copied to koreader/recipes, for when a site can't be reached.
function RecipeScreen:addFromUSB()
    local folder = self.folder .. "/recipes"
    if lfs.attributes(folder, "mode") ~= "directory" then lfs.mkdir(folder) end
    local added, bad = 0, {}
    for name in lfs.dir(folder) do
        local id = "usb:" .. name
        if name:lower():match("%.html?$") and not self.items[id] then
            local f = io.open(folder .. "/" .. name, "rb")
            local found = f and recipe.extract(f:read("*a"), net.decode)
            if f then f:close() end
            if found then
                self:add(id, found)
                added = added + 1
            else
                bad[#bad + 1] = name
            end
        end
    end
    save()
    self:refreshList()
    say(added .. " recipes added."
        .. (#bad > 0 and "\n\nNo recipe data in:\n" .. table.concat(bad, "\n") or "")
        .. (added == 0 and #bad == 0 and "\n\nSave recipe pages as .html on a computer, and copy them to:\n" .. folder or ""))
end

---- backup -----------------------------------------------------------------

local BACKUP = "/recipes-backup.json"

function RecipeScreen:backUp()
    local all, count = {}, 0
    for id, item in pairs(self.items) do
        if item.confirmed then all[id], count = item, count + 1 end
    end
    if count == 0 then
        say("There are no kept recipes to back up yet.")
        return
    end
    -- Written beside the old backup first, so a full disk can't destroy it.
    local path = self.folder .. BACKUP
    local f, err = io.open(path .. ".new", "wb")
    local ok = f and f:write(net.encode({ recipes = all }))
    ok = f and f:close() and ok
    ok = ok and os.rename(path .. ".new", path)
    say(ok and count .. " recipes backed up to this file. Copy it to a computer over USB:\n" .. path or "The backup failed: " .. tostring(err or "could not write the file"))
end

-- A backup can come from anywhere, so only known fields of the right kind are taken from it.
local function clean(id, from)
    local r = type(from) == "table" and from.recipe
    if type(id) ~= "string" or type(r) ~= "table" or type(from.title) ~= "string" then return nil end
    local function string(v) return type(v) == "string" and v or nil end
    local tags = {}
    for tag in pairs(type(from.tags) == "table" and from.tags or {}) do
        if type(tag) == "string" then tags[tag] = true end
    end
    return {
        id = id, title = from.title, url = string(from.url), category = string(from.category), tags = tags,
        favorite = from.favorite == true, confirmed = true, from_notion = from.from_notion == true or nil, sender = string(from.sender),
        recipe = { title = string(r.title) or from.title, serves = string(r.serves) or "", time = tonumber(r.time) or 0,
            ingredients = recipe.strings(r.ingredients), steps = recipe.strings(r.steps) },
    }
end

function RecipeScreen:restore()
    local path = self.folder .. BACKUP
    local f = io.open(path, "rb")
    local ok, data = pcall(net.decode, f and f:read("*a") or "")
    if f then f:close() end
    local found, count = {}, 0
    for id, item in pairs(ok and type(data) == "table" and type(data.recipes) == "table" and data.recipes or {}) do
        found[id] = clean(id, item)
        if found[id] then count = count + 1 end
    end
    if count == 0 then
        say((f and "There are no recipes in this file:\n" or "There is no backup here:\n") .. path)
        return
    end
    UIManager:show(ConfirmBox:new{
        text = "Restore " .. count .. " recipes? They replace the same recipes on this reader. Recipes that aren't in the backup stay.",
        ok_text = "Restore",
        ok_callback = function()
            for id, item in pairs(found) do
                item.photos = self.items[id] and self.items[id].photos -- not in the backup, but maybe still here
                self.items[id], self.removed[id] = item, nil
            end
            save()
            self:refreshList()
            say(count .. " recipes restored.")
        end,
    })
end

---- Notion, optional -------------------------------------------------------

-- The key in a text file, or nil.
function RecipeScreen:key(file)
    local f = io.open(self.folder .. "/" .. file)
    if not f then return nil end
    local key = f:read("*a"):match("[%w_%.%-]+")
    f:close()
    return key
end

function RecipeScreen:checkConnection()
    self:online(function()
        Trapper:info("Checking the connection...")
        local host = receive.address()
        local _, err, code = net.request("https://example.com/")
        local out = (host and "WiFi works. This reader is at " .. host .. ".\n\n" or "This reader has no address on the WiFi.\n\n")
            .. ((not err or code) and "Secure web pages work, so recipes can be read from web sites." or "Secure web pages don't work:\n" .. err .. "\n\nYou can still use Add from USB.")
        local settings, missing = self:mailSettings()
        if settings then
            local found, why = mail.check(settings, self.mail_seen, {})
            out = out .. "\n\n" .. (found and "Mail works: " .. settings.address or "Mail doesn't work:\n" .. why)
        else
            out = out .. "\n\n" .. missing
        end
        local gemini = self:key("gemini-key.txt")
        if gemini then
            local works, why = photo.test(gemini)
            out = out .. "\n\n" .. (works and "Reading photos works." or "Reading photos doesn't work:\n" .. why)
        else
            out = out .. "\n\nReading photos is off, because there is no Gemini key."
        end
        local key = self:key("notion-key.txt")
        if key then
            local links, why = net.Notion.new(key, SAVED_LINKS):links()
            out = out .. "\n\n" .. (links and "Notion works: " .. #links .. " links are tagged Food." or "Notion doesn't work: " .. why)
        end
        return out
    end)
end

-- Reads the web page first, because clipped text can miss ingredients. The clipped text is the fallback.
function RecipeScreen:read(notion, item)
    local page
    if item.url then page, item.problem = net.recipe(item.url) end
    local clipped
    if not (page and #page.ingredients > 0) then
        local rows = notion:lines(item.id)
        if rows and #rows > 0 then clipped = recipe.fromLines(item.title, rows) end
    end
    item.recipe, item.other = page or clipped, page and clipped or nil
    item.clipped = not page and clipped ~= nil
    if page and page.title ~= "" then item.title = page.title end
end

-- One way: it adds links that are new, and never changes a recipe that is already here, or anything in Notion.
function RecipeScreen:importNow(notion)
    Trapper:info("Reading Saved Links...")
    local links, err = notion:links()
    if not links then return "Import stopped: " .. err end
    local unread = {}
    for _, link in ipairs(links) do
        if not self.items[link.id] and not self.removed[link.id] then
            self.items[link.id] = { id = link.id, title = link.title, url = link.url, tags = link.tags, from_notion = true, at = os.time() }
        end
        local item = self.items[link.id]
        if item and not item.recipe then
            item.url = link.url
            unread[#unread + 1] = item
        end
    end
    local read, failed = 0, 0
    for i, item in ipairs(unread) do
        if not Trapper:info("Reading recipe " .. i .. " of " .. #unread .. "\n\n" .. item.title) then break end
        self:read(notion, item)
        if item.recipe then read = read + 1 else failed = failed + 1 end
        save()
    end
    return #links .. " links in Notion.\n" .. read .. " new."
        .. (failed > 0 and "\n" .. failed .. " could not be read. Tap one to see why." or "")
end

function RecipeScreen:import()
    local key = self:key("notion-key.txt")
    if not key then
        say("This is optional, and needs a Notion key in this file:\n" .. self.folder .. "/notion-key.txt")
        return
    end
    self:online(function()
        local result = self:importNow(net.Notion.new(key, SAVED_LINKS))
        self:refreshList()
        return result
    end)
end

return RecipeScreen
