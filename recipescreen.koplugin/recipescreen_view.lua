-- The screen that shows a recipe as the table of recipescreen_table.lua, with the same buttons as the text.

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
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
        if box.frame then
            bb:paintRect(left, top, box.w, line, Blitbuffer.COLOR_BLACK)
            bb:paintRect(left, top + box.h, box.w + line, line, Blitbuffer.COLOR_BLACK)
            bb:paintRect(left, top, line, box.h, Blitbuffer.COLOR_BLACK)
            bb:paintRect(left + box.w, top, line, box.h, Blitbuffer.COLOR_BLACK)
        end
    end
end

local View = InputContainer:extend{ covers_fullscreen = true }

function View:init()
    local width, height = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = width, h = height }
    if Device:hasKeys() then self.key_events.Close = { { Device.input.group.Back } } end
    local title = TitleBar:new{
        width = width, align = "left", with_bottom_line = true, title = self.title, title_multilines = true,
        close_callback = function() self:onClose() end, show_parent = self,
    }
    local buttons = ButtonTable:new{ width = width, buttons = self.buttons_table, zero_sep = true, show_parent = self }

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
    local note = (self.note or "") .. NOTE
    local top = measure(note, inner)
    local columns = math.max(3, math.floor(inner * 0.62 / Screen:scaleBySize(100)))
    local boxes, tall = layout(self.recipe, self.scale, self.units, inner, columns, measure)
    for _, box in ipairs(boxes) do box.x, box.y, box.frame = box.x + margin, box.y + top, true end
    table.insert(boxes, 1, { x = margin, y = 0, w = inner, h = top, text = note })
    local body = Boxes:new{ boxes = boxes, pad = pad, dimen = Geom:new{ w = inner + 2 * margin, h = top + tall + margin } }
    for i, box in ipairs(boxes) do body[i] = text(box.text, box.w) end

    self.cropping_widget = ScrollableContainer:new{
        dimen = Geom:new{ w = width, h = height - title:getHeight() - buttons:getSize().h },
        show_parent = self,
        body,
    }
    self[1] = FrameContainer:new{
        padding = 0, margin = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{ align = "left", title, self.cropping_widget, buttons },
    }
end

function View:onShow()
    UIManager:setDirty(self, function() return "flashui", self.dimen end)
    return true
end

function View:onCloseWidget()
    UIManager:setDirty(nil, function() return "ui", self.dimen end)
end

function View:onClose()
    UIManager:close(self)
    self.close_callback()
    return true
end

return View
