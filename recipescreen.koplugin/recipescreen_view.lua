-- The screen that shows one recipe, as text or as the table of recipescreen_table.lua. The controls sit in the header.
-- A table has the whole screen: its header shows over it after a tap at the top, and goes with a tap on the table.

local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonTable = require("ui/widget/buttontable")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconButton = require("ui/widget/iconbutton")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local layout = require("recipescreen_table").layout
local Screen = Device.screen

local NOTE = "The boxes are worked out from the words of the recipe, and can be wrong. Each number is a step."

-- The boxes and their texts. The texts are the children.
local Boxes = WidgetContainer:extend{}

function Boxes:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local line = Size.line.medium
    for i, box in ipairs(self.boxes) do
        local left, top = x + box.x, y + box.y
        self[i]:paintTo(bb, left + self.pad, top + math.floor((box.h - self[i]:getSize().h) / 2))
        bb:paintRect(left, top, box.w, line, Blitbuffer.COLOR_BLACK)
        bb:paintRect(left, top + box.h, box.w + line, line, Blitbuffer.COLOR_BLACK)
        bb:paintRect(left, top, line, box.h, Blitbuffer.COLOR_BLACK)
        bb:paintRect(left + box.w, top, line, box.h, Blitbuffer.COLOR_BLACK)
    end
end

-- Takes title, status, note, favorite, as_table, header_shown (for a table), bar (rows of buttons, or nil), and what to call:
-- onBack, onFavorite, onSwitch, onMenu(button) and onStatus(button). The recipe comes as text, or as recipe, scale and units.
local View = InputContainer:extend{ covers_fullscreen = true }

function View:init()
    local width, height = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = width, h = height }
    if Device:hasKeys() then self.key_events.Close = { { Device.input.group.Back } } end

    local header = self:header(width)
    local bar = self.bar and ButtonTable:new{ width = width, buttons = self.bar, zero_sep = true, show_parent = self }
    local function sheet(parts)
        parts.align = "left"
        return FrameContainer:new{ padding = 0, margin = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE, VerticalGroup:new(parts) }
    end
    if not self.as_table then
        self[1] = sheet{ header, self:lines(width, height - header:getSize().h - (bar and bar:getSize().h or 0)), bar }
        return
    end
    self.top = header:getSize().h
    local margin = Size.padding.large
    local parts = { header, VerticalSpan:new{ width = margin }, HorizontalGroup:new{
        HorizontalSpan:new{ width = margin },
        TextBoxWidget:new{ text = self.note .. NOTE, face = Font:getFace("xx_smallinfofont"), width = width - 2 * margin },
    }, VerticalSpan:new{ width = margin } }
    if bar then parts[#parts + 1] = bar end
    parts[#parts + 1] = LineWidget:new{ dimen = Geom:new{ w = width, h = Size.line.thick }, background = Blitbuffer.COLOR_BLACK }
    self.header_sheet = sheet(parts)
    self[1] = OverlapGroup:new{ dimen = self.dimen:copy(), sheet{ self:table(width, height) }, self.header_shown and self.header_sheet or nil }
    if Device:isTouchDevice() then self.ges_events.Tap = { GestureRange:new{ ges = "tap", range = self.dimen } } end
end

-- Buttons in the header get their taps before this does.
function View:onTap(_, ges)
    if ges.pos.y >= (self.header_shown and self.header_sheet:getSize().h or self.top) then
        if not self.header_shown then return true end
        self.header_shown, self[1][2] = false, nil
    elseif not self.header_shown then
        self.header_shown, self[1][2] = true, self.header_sheet
    end
    UIManager:setDirty(self, function() return "ui", self.header_sheet.dimen end)
    return true
end

function View:header(width)
    local size, pad = Screen:scaleBySize(32), Screen:scaleBySize(11)
    local function icon(name, callback)
        return IconButton:new{ icon = name, width = size, height = size, padding = pad, allow_flash = false, callback = callback, show_parent = self }
    end
    local menu
    menu = icon("appbar.menu", function() self.onMenu(menu) end)
    local each = size + 2 * pad
    local status
    status = Button:new{
        text = self.status .. "  ▾", bordersize = 0, margin = 0, padding_h = 0, padding_v = Size.padding.large, text_font_face = "x_smallinfofont", text_font_size = 18, text_font_bold = false,
        max_width = width - each - pad, callback = function() self.onStatus(status) end, show_parent = self,
    }
    return VerticalGroup:new{
        align = "left",
        VerticalSpan:new{ width = Size.padding.default },
        HorizontalGroup:new{
            align = "center",
            icon("chevron.left", function() self.onBack() end),
            TextBoxWidget:new{ text = self.title, face = Font:getFace("smalltfont"), width = width - 4 * each },
            icon(self.favorite and "star.full" or "star.empty", function() self.onFavorite() end),
            icon(self.as_table and "align.left" or "column.two", function() self.onSwitch() end),
            menu,
        },
        HorizontalGroup:new{ HorizontalSpan:new{ width = each }, status },
        LineWidget:new{ dimen = Geom:new{ w = width, h = Size.line.medium }, background = Blitbuffer.COLOR_GRAY },
    }
end

function View:lines(width, height)
    local margin = Size.padding.fullscreen
    return VerticalGroup:new{
        VerticalSpan:new{ width = margin },
        HorizontalGroup:new{
            HorizontalSpan:new{ width = margin },
            ScrollTextWidget:new{ text = self.note .. self.text, face = Font:getFace("x_smallinfofont"), width = width - 2 * margin, height = height - 2 * margin, dialog = self },
        },
        VerticalSpan:new{ width = margin },
    }
end

function View:table(width, height)
    local face, pad = Font:getFace("xx_smallinfofont"), Size.padding.default
    local function text(s, w) return TextBoxWidget:new{ text = s, face = face, width = w - 2 * pad } end
    local function measure(s, w)
        local widget = text(s, w)
        local h = widget:getSize().h
        widget:free()
        return h + 2 * pad
    end
    local margin = Size.padding.large
    local inner = width - 2 * margin - ScrollableContainer:getScrollbarWidth()
    local columns = math.max(3, math.floor(inner * 0.62 / Screen:scaleBySize(100)))
    local boxes, tall = layout(self.recipe, self.scale, self.units, inner, columns, measure)
    for _, box in ipairs(boxes) do box.x, box.y = box.x + margin, box.y + margin end
    local body = Boxes:new{ boxes = boxes, pad = pad, dimen = Geom:new{ w = inner + 2 * margin, h = tall + 2 * margin } }
    for i, box in ipairs(boxes) do body[i] = text(box.text, box.w) end
    self.cropping_widget = ScrollableContainer:new{ dimen = Geom:new{ w = width, h = height }, show_parent = self, body }
    return self.cropping_widget
end

function View:onShow()
    UIManager:setDirty(self, function() return "flashui", self.dimen end)
    return true
end

function View:onCloseWidget()
    UIManager:setDirty(nil, function() return "ui", self.dimen end)
end

function View:onClose()
    self.onBack()
    return true
end

return View
