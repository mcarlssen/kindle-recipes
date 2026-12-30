-- Pure functions: find a recipe in a web page, scale it, convert it.
-- Ported from recipe.js of the first version.

local M = {}

---- text -------------------------------------------------------------------

local NAMED = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " ", deg = "°", frac12 = "1/2", frac14 = "1/4", frac34 = "3/4",
    ndash = "-", mdash = "-", rsquo = "'", lsquo = "'", rdquo = '"', ldquo = '"', eacute = "é", egrave = "è", ntilde = "ñ" }

local function utf8char(n)
    n = math.min(n, 0x10ffff)
    if n < 0x80 then return string.char(n) end
    local tail = {}
    local limit = 0x40
    repeat
        table.insert(tail, 1, string.char(0x80 + n % 0x40))
        n = math.floor(n / 0x40)
        limit = limit / 2
    until n < limit
    return string.char(256 - limit * 2 + n) .. table.concat(tail)
end

local function decode(s)
    s = s:gsub("&#[xX](%x+);", function(h) return utf8char(tonumber(h, 16)) end)
    s = s:gsub("&#(%d+);", function(d) return utf8char(tonumber(d)) end)
    return (s:gsub("&(%a+%d*);", function(n) return NAMED[n:lower()] end))
end

local BLOCK_END = { p = true, li = true, div = true }

-- Decoded twice because many sites escape text that is already escaped.
local function text(s)
    if type(s) ~= "string" then s = type(s) == "number" and tostring(s) or "" end
    s = decode(s):gsub("<([^>]*)>", function(tag)
        local slash, name = tag:lower():match("^(/?)(%w+)")
        return (name == "br" or slash == "/" and BLOCK_END[name]) and "\n" or ""
    end)
    s = decode(s):gsub("\194\160", " "):gsub("\226\128\137", " "):gsub("\226\128\175", " ")
    s = s:gsub("[ \t]+", " "):gsub(" *\n%s*", "\n")
    return (s:match("^%s*(.-)%s*$"))
end
M.text = text

local function lines(s)
    local out = {}
    for l in s:gmatch("[^\n]+") do out[#out + 1] = l end
    return out
end

---- finding the recipe in a page -------------------------------------------

-- A JSON null decodes to something that is not a table, string or number.
local function real(v)
    local t = type(v)
    if t == "table" or t == "string" or t == "number" then return v end
end
local function list(v)
    v = real(v)
    if v == nil then return {} end
    if type(v) == "table" and (v[1] ~= nil or next(v) == nil) then return v end
    return { v }
end
local function isType(o, name)
    for _, x in ipairs(list(o["@type"])) do
        if tostring(x):match("[^/:]*$") == name then return true end
    end
    return false
end

local function findRecipe(node, depth)
    if type(node) ~= "table" or depth > 8 then return nil end
    if isType(node, "Recipe") and (real(node.recipeIngredient) or real(node.ingredients) or real(node.recipeInstructions)) then return node end
    for _, v in ipairs(node) do
        local hit = findRecipe(v, depth + 1)
        if hit then return hit end
    end
    local keys = {}
    for k in pairs(node) do if type(k) == "string" then keys[#keys + 1] = k end end
    table.sort(keys) -- "@graph" sorts first, and the choice is the same every time
    for _, k in ipairs(keys) do
        local hit = findRecipe(node[k], depth + 1)
        if hit then return hit end
    end
end

local function steps(v, out)
    v = real(v)
    if type(v) == "string" then
        for _, l in ipairs(lines(text(v))) do out[#out + 1] = l end
    elseif type(v) == "table" then
        if v[1] ~= nil then
            for _, x in ipairs(v) do steps(x, out) end
        elseif real(v.itemListElement) then
            if real(v.name) then out[#out + 1] = "## " .. text(v.name) end
            steps(v.itemListElement, out)
        else
            local t = real(v.text)
            steps(t and t ~= "" and t or real(v.name) or "", out)
        end
    end
    return out
end

local function minutes(iso)
    if type(iso) ~= "string" then return 0 end
    iso = iso:upper()
    local days, rest = iso:match("^P(%d+)D(.*)$")
    rest = (rest or iso:match("^P(.*)$") or ""):gsub("^T", "")
    local hours = rest:match("^(%d+)H")
    if hours then rest = rest:gsub("^%d+H", "") end
    return (tonumber(days) or 0) * 1440 + (tonumber(hours) or 0) * 60 + (tonumber(rest:match("^(%d+)M")) or 0)
end

-- Older sites mark up the visible text instead (itemprop="recipeIngredient").
-- ponytail: reads to the first matching closing tag, so nested same-name tags cut it short.
local function microdata(html)
    local low = html:lower()
    local start = low:find("schema.org/recipe", 1, true)
    if not start then return nil end
    local function all(names)
        local out, pos = {}, 1
        while true do
            local s, e, tag, attrs = low:find("<(%w+)([^>]*)>", pos)
            if not s then return out end
            pos = e + 1
            local prop = attrs:match("itemprop%s*=%s*[\"']?(%a+)")
            if prop and names[prop] then
                local c, ce = low:find("</" .. tag .. ">", pos, true)
                if c then
                    out[#out + 1] = html:sub(pos, c - 1)
                    pos = ce + 1
                end
            end
        end
    end
    local _, ne = low:find("itemprop%s*=%s*[\"']?name%f[%W][^>]*>", start)
    local ingredients = {}
    for _, x in ipairs(all({ recipeingredient = true, ingredients = true })) do
        x = text(x):gsub("%s+", " ")
        if x ~= "" then ingredients[#ingredients + 1] = x end
    end
    if #ingredients == 0 then return nil end
    local method = {}
    for _, x in ipairs(all({ recipeinstructions = true })) do
        for _, l in ipairs(lines(text(x))) do method[#method + 1] = l end
    end
    return { title = text(ne and html:match("^[^<]+", ne + 1)), serves = text(all({ recipeyield = true })[1]), time = 0, ingredients = ingredients, steps = method }
end

--- {title, serves, time, ingredients, steps}, or nil when the page has no recipe data.
-- @param json_decode function that turns JSON text into a table
function M.extract(html, json_decode)
    local pos = 1
    while true do
        local _, e, attrs = html:find("<[sS][cC][rR][iI][pP][tT]([^>]*)>", pos)
        if not e then break end
        local c = html:find("</[sS][cC][rR][iI][pP][tT]>", e + 1)
        if not c then break end
        pos = c + 1
        if attrs:lower():find("application/ld+json", 1, true) then
            local raw = html:sub(e + 1, c - 1):gsub("%c+", " "):gsub("^%s*<!%-%-", ""):gsub("%-%->%s*$", "")
                :gsub("^%s*/?/?%s*<!%[CDATA%[", ""):gsub("/?/?%s*%]%]>%s*$", "")
            local ok, data = pcall(json_decode, raw)
            local r = ok and findRecipe(data, 0)
            if r then
                local serves = ""
                for _, y in ipairs(list(real(r.recipeYield) or r.yield)) do
                    y = text(y)
                    if #y > #serves then serves = y end
                end
                local ingredients = {}
                for _, x in ipairs(list(real(r.recipeIngredient) or r.ingredients)) do
                    for _, l in ipairs(lines(text(x))) do ingredients[#ingredients + 1] = l end
                end
                local total = minutes(r.totalTime)
                return { title = text(r.name), serves = serves, time = total > 0 and total or minutes(r.prepTime) + minutes(r.cookTime),
                    ingredients = ingredients, steps = steps(r.recipeInstructions, {}) }
            end
        end
    end
    return microdata(html)
end

---- amounts ----------------------------------------------------------------

local VULGAR = { ["¼"] = "1/4", ["½"] = "1/2", ["¾"] = "3/4", ["⅓"] = "1/3", ["⅔"] = "2/3", ["⅛"] = "1/8", ["⅜"] = "3/8", ["⅝"] = "5/8", ["⅞"] = "7/8", ["⅙"] = "1/6", ["⅕"] = "1/5" }
local function plain(s)
    for sign, frac in pairs(VULGAR) do
        s = s:gsub("(%d)%s?" .. sign, "%1 " .. frac):gsub(sign, frac)
    end
    return (s:gsub("⁄", "/"):gsub("–", "-"):gsub("—", "-"):gsub("º", "°"))
end

-- Every way to read a number at pos, longest form first: {value, end}.
local function numbers(s, pos)
    local out = {}
    local function add(whole, a, b, e)
        if e then out[#out + 1] = { b and (tonumber(whole) or 0) + tonumber(a) / tonumber(b) or tonumber(a), e } end
    end
    for _, joint in ipairs({ " [aA][nN][dD] ", " & ", "[ %-]" }) do
        local w, a, b, e = s:match("^(%d+)" .. joint .. "(%d+)/(%d+)()", pos)
        if e then add(w, a, b, e) break end
    end
    local a, b, e = s:match("^(%d+)/(%d+)()", pos)
    add(nil, a, b, e)
    a, e = s:match("^(%d*%.%d+)()", pos)
    add(nil, a, nil, e)
    a, e = s:match("^(%d+)()", pos)
    add(nil, a, nil, e)
    return out
end
-- The first reading of a quantity or range at pos that `accept(end)` agrees with.
local function quantity(s, pos, accept)
    for _, a in ipairs(numbers(s, pos)) do
        local e = s:match("^%s*%-%s*()", a[2]) or s:match("^%s*[tT][oO]%s*()", a[2]) or s:match("^%s*[oO][rR]%s*()", a[2])
        for _, b in ipairs(e and numbers(s, e) or {}) do
            local got = accept(b[2])
            if got then return { a[1], b[1] }, got end
        end
        local got = accept(a[2])
        if got then return { a[1] }, got end
    end
end

-- name, kind, size in teaspoons (volume) or grams (weight)
local UNITS = {}
for words, u in pairs({
    ["cup cups c"] = { "cup", "v", 48 }, ["tablespoon tablespoons tbsp tbsps tbs"] = { "tbsp", "v", 3 }, ["teaspoon teaspoons tsp tsps"] = { "tsp", "v", 1 },
    ["pint pints pt"] = { "pint", "v", 96 }, ["quart quarts qt"] = { "quart", "v", 192 }, ["gallon gallons gal"] = { "gallon", "v", 768 },
    ["milliliter milliliters millilitre millilitres ml"] = { "ml", "v", 1 / 4.92892 }, ["liter liters litre litres l"] = { "l", "v", 1000 / 4.92892 },
    ["pound pounds lb lbs"] = { "lb", "w", 453.592 }, ["ounce ounces oz"] = { "oz", "w", 28.3495 }, ["kilogram kilograms kg"] = { "kg", "w", 1000 }, ["gram grams g"] = { "g", "w", 1 },
}) do for w in words:gmatch("%S+") do UNITS[w] = u end end
local FL_OZ = { "fl oz", "v", 6 }

-- The unit that starts at pos (spaces before it are fine): {unit, end}.
local function unit(s, pos)
    pos = s:match("^%s*()", pos)
    local e = s:match("^[fF][lL][uU][iI][dD] [oO][uU][nN][cC][eE][sS]?()", pos) or s:match("^[fF][lL]%.? ?[oO][zZ]()", pos)
    local u = e and not s:match("^%a", e) and FL_OZ
    if not u then
        local word
        word, e = s:match("^(%a+)()", pos)
        if not word then return nil end
        local low = word:lower()
        if low == "t" then
            u = s:match("^%.?%s", e) and (word == "T" and UNITS.tbsp or UNITS.tsp)
        elseif low == "c" then
            u = s:match("^%.?%s", e) and UNITS.c
        elseif low == "l" then
            u = s:match("^%s", e) and UNITS.l
        else
            u = UNITS[low]
        end
        if not u then return nil end
    end
    return { u, s:match("^%.?()", e) }
end

-- Calls fn(quantities, unit, start, end) for each measure; its result replaces the measure.
local function eachMeasure(s, fn)
    local out, pos, from = {}, 1, 1
    while pos <= #s do
        local p = s:find("[%d.]", pos)
        if not p then break end
        local qs, got
        if p == 1 or not s:sub(p - 1, p - 1):match("[%d/.%-]") then
            qs, got = quantity(s, p, function(e) return unit(s, e) end)
        end
        if qs then
            out[#out + 1] = s:sub(from, p - 1)
            out[#out + 1] = fn(qs, got[1], p, got[2])
            pos, from = got[2], got[2]
        else
            pos = p + 1
        end
    end
    out[#out + 1] = s:sub(from)
    return table.concat(out)
end

local function set(words)
    local t = {}
    for w in words:gmatch("%S+") do t[w] = true end
    return t
end
local SIZES = set("ounce ounces oz gram grams g ml liter liters pound pounds lb lbs inch inches cm")
-- "1 (14-ounce) can", "2 8 oz steaks": a count followed by the size of each one.
local function isSize(tail)
    local lead, e = tail:match("^(%s*%(?[%s%d./]*)()")
    if not lead:find("[%s%d./]") then return false end
    e = tail:match("^%-[%d ./]*()", e) or tail:match("^[tT][oO][%d ./]+()", e) or e
    e = tail:match("^%s*%-?%s*()", e)
    local word, stop = tail:match("^(%a+)()", e)
    return word ~= nil and SIZES[word:lower()] == true and not tail:match("^[%w_]", stop)
end
local CONTAINERS = set("can cans jar jars package packages pkg pkgs packet packets box boxes bag bags bottle bottles container containers tin tins block blocks tub tubs carton cartons log logs")
local function isContainer(tail)
    local a, b = tail:match("^%s*([%w_]+)%s+([%w_]+)")
    a = a or tail:match("^%s*([%w_]+)")
    return a ~= nil and (CONTAINERS[a:lower()] or b ~= nil and CONTAINERS[b:lower()]) == true
end

-- Grams per cup, from King Arthur Baking's ingredient weight chart, read Dec 24, 2026.
-- Only exact names match, and a food that isn't here keeps its volume.
-- Plain "flour" is read as all-purpose and plain "sugar" as granulated.
local GRAMS_PER_CUP = {
    ["all-purpose flour"] = 120, ["flour"] = 120, ["bread flour"] = 120, ["cake flour"] = 120, ["pastry flour"] = 106, ["whole wheat flour"] = 113, ["almond flour"] = 96, ["coconut flour"] = 128,
    ["cornstarch"] = 112, ["granulated sugar"] = 198, ["sugar"] = 198, ["white sugar"] = 198, ["brown sugar"] = 213, ["powdered sugar"] = 113, ["confectioners' sugar"] = 113, ["confectioner's sugar"] = 113,
    ["corn syrup"] = 312, ["molasses"] = 340, ["maple syrup"] = 312, ["honey"] = 336, ["milk"] = 227, ["buttermilk"] = 227, ["heavy cream"] = 227, ["heavy whipping cream"] = 227, ["half and half"] = 227,
    ["sour cream"] = 227, ["yogurt"] = 227, ["cream cheese"] = 227, ["butter"] = 226, ["water"] = 227, ["vegetable oil"] = 198, ["olive oil"] = 200, ["peanut butter"] = 270, ["tahini"] = 256, ["mayonnaise"] = 226,
    ["jam"] = 340, ["preserves"] = 340, ["chocolate chips"] = 170, ["white chocolate chips"] = 170, ["cocoa powder"] = 84, ["cocoa"] = 84, ["sweetened shredded coconut"] = 85,
    ["raisins"] = 149, ["dried cranberries"] = 114, ["chopped pecans"] = 114, ["diced pecans"] = 114, ["chopped walnuts"] = 113, ["sliced almonds"] = 86, ["pumpkin puree"] = 227, ["applesauce"] = 255,
    ["long grain rice"] = 198, ["grated parmesan cheese"] = 100, ["grated parmesan"] = 100, ["grated cheddar cheese"] = 113, ["grated cheddar"] = 113,
    ["rolled oats"] = 89, ["old-fashioned oats"] = 89, ["baking powder"] = 192, ["baking soda"] = 288, ["table salt"] = 288, ["vanilla extract"] = 224, ["lemon juice"] = 224, ["instant yeast"] = 144,
    ["diamond crystal kosher salt"] = 128, ["morton kosher salt"] = 256,
}
local IGNORE = { "packed", "firmly", "lightly", "unsalted", "salted", "softened", "melted", "cold", "warm", "room temperature", "freshly", "fresh", "finely", "organic", "pure", "plain", "unsweetened",
    "semisweet", "unbleached", "light", "dark", "creamy", "extra[- ]virgin", "canned", "of" }
function M.gramsPerCup(rest)
    local s = rest:lower():gsub("’", "'"):gsub("^%s*%([^)]*%)", "")
    for _, stop in ipairs({ "[,;(*]", " %- ", " plus " }) do
        local p = s:find(stop)
        if p then s = s:sub(1, p - 1) end
    end
    s = s:gsub("purée", "puree"):gsub("%f[%w]whole milk", "milk")
    for _, w in ipairs(IGNORE) do s = s:gsub("%f[%w_]" .. w .. "%f[^%w_]", " ") end
    s = s:gsub("%s+", " "):match("^ ?(.-) ?$")
    return GRAMS_PER_CUP[s]
end

local function whole(n) return math.floor(n + 0.5) end
-- At most `digits` decimals, with no trailing zeros.
local function short(n, digits)
    local p = 10 ^ digits
    return (string.format("%." .. digits .. "f", math.floor(n * p + 0.5) / p):gsub("0+$", ""):gsub("%.$", ""))
end

local FRACTIONS = { { 0, "" }, { 1 / 8, "1/8" }, { 1 / 4, "1/4" }, { 1 / 3, "1/3" }, { 3 / 8, "3/8" }, { 1 / 2, "1/2" }, { 5 / 8, "5/8" }, { 2 / 3, "2/3" }, { 3 / 4, "3/4" }, { 7 / 8, "7/8" }, { 1, "" } }
--- Kitchen fraction when one is within 2% of the true amount, otherwise a decimal.
function M.pretty(n)
    local base = math.floor(n)
    local best = FRACTIONS[1]
    for _, f in ipairs(FRACTIONS) do
        if math.abs(f[1] - (n - base)) < math.abs(best[1] - (n - base)) then best = f end
    end
    if n > 0 and math.abs(base + best[1] - n) <= n * 0.02 then
        local w = best[1] == 1 and base + 1 or base
        if w == 0 then return best[2] end
        return best[2] == "" and tostring(w) or w .. " " .. best[2]
    end
    return short(n, n < 1 and 2 or 1)
end
local pretty = M.pretty

local function round(n) return n >= 10 and tostring(whole(n)) or short(n, 1) end
local function grams(g) return g >= 1000 and short(g / 1000, 2) .. " kg" or round(g) .. " g" end
local function millilitres(tsp)
    local ml = tsp * 4.92892
    if ml >= 1000 then return short(ml / 1000, 2) .. " l" end
    return (ml >= 100 and tostring(whole(ml / 5) * 5) or round(ml)) .. " ml"
end

local function isWhole(n) return math.abs(n - whole(n)) < 5e-7 end
-- 4 tbsp reads better as 1/4 cup, and 1/8 cup as 2 tbsp.
local function kitchen(q, name)
    if name == "tsp" and q >= 3 and isWhole(q / 1.5) then q, name = q / 3, "tbsp" end
    if name == "cup" and q < 0.249 then q, name = q * 16, "tbsp" end
    if name == "tbsp" and q >= 4 and isWhole(q / 4) then q, name = q / 16, "cup" end
    return q, name
end
local PLURAL = { cup = true, pint = true, quart = true, gallon = true }
local function plural(q, name) return q > 1 and PLURAL[name] and name .. "s" or name end

local GRAM = { g = true, gram = true, grams = true }
-- "1/2 cup (100g) sugar" and "1/2 cup / 100 g sugar": the author's own weight beats the chart.
local function gramsBeside(s)
    local start = s:match("^%s*()")
    local _, got = quantity(s, start, function(e) return unit(s, e) end)
    if not got then return s end
    local pos = s:match("^%s*()", got[2])
    local inner, close = s:match("^%(([^)]*)%)()", pos)
    if inner then
        for n, word, e in inner:gmatch("(%d[%d.]*)%s*(%a+)()") do
            if GRAM[word:lower()] and not inner:match("^[%d_]", e) then return n .. " g" .. s:sub(close) end
        end
    end
    local n, word, e = s:match("^/%s*(%d[%d.]*)%s*(%a+)()", pos)
    if n and GRAM[word:lower()] and not s:match("^[%d_]", e) then return n .. " g" .. s:sub(e) end
    return s
end

local function hasBareNumber(s)
    for a, e in s:gmatch("()%d+()") do
        local before, after = a > 1 and s:sub(a - 1, a - 1) or "", s:sub(e)
        if not before:match("[%w_./%-]") and not after:match("^[%a_]") and not after:match("^[./%-]%d")
            and not after:match("^%s*[%%%-]") and not after:match("^%s*inch") and not after:match("^%s*cm") then return true end
    end
    return false
end

--- One ingredient line, scaled and converted.
-- units: "orig" as written, "metric" ml and grams, "weight" grams wherever the chart covers the food.
-- Returns the line and a note; the note says when something in the line was not scaled or weighed.
function M.convertLine(line, scale, units)
    scale, units = scale or 1, units or "orig"
    local s = plain(line)
    -- A photo's unreadable spot. Scaling the rest of the line would hide that an amount is missing.
    if s:find("[?]", 1, true) then return s, (scale ~= 1 or units ~= "orig") and "left as written, because part of it can't be read" or "" end
    if units == "weight" then s = gramsBeside(s) end
    local function show(qs, f)
        local x, y = f(qs[1] * scale), qs[2] and f(qs[2] * scale)
        return y and y ~= x and x .. " to " .. y or x
    end
    local count, tail_at = quantity(s, s:match("^%s*()"), function(e) return s:match("^[%s(]", e) and e end)
    if count and unit(s, tail_at) then count = nil end
    local head, tail = "", s
    if count then
        head = pretty(count[1] * scale) .. (count[2] and " to " .. pretty(count[2] * scale) or "")
        tail = s:sub(tail_at)
        if isSize(tail) then return head .. tail, "" end
    end
    local boxed = false
    eachMeasure(s, function(_, _, a, e)
        if a == 1 and isContainer(s:sub(e)) then boxed = true end
        return ""
    end)
    if boxed then return scale == 1 and s or pretty(scale) .. " x " .. s, "" end

    local weighed, big_volume = false, false
    local body = eachMeasure(tail, function(qs, u, a, e)
        local name, kind, size = u[1], u[2], u[3]
        if kind == "w" then weighed = true end
        if name == "g" or name == "ml" then return show(qs, function(q) return round(q) .. " " .. name end) end
        if units == "weight" and kind == "v" then
            local per_cup = M.gramsPerCup(tail:sub(e))
            if per_cup then
                weighed = true
                return show(qs, function(q) return grams(q * size * per_cup / 48) end)
            end
            if size >= 6 then big_volume = true end
        end
        if units ~= "orig" and kind == "w" then return show(qs, function(q) return grams(q * size) end) end
        -- Spoons stay spoons: metric recipes use them too.
        if units ~= "orig" and size ~= 1 and size ~= 3 then return show(qs, function(q) return millilitres(q * size) end) end
        if scale == 1 then return tail:sub(a, e - 1) end
        if qs[2] then return pretty(qs[1] * scale) .. " to " .. pretty(qs[2] * scale) .. " " .. plural(qs[2] * scale, name) end
        local q, n = kitchen(qs[1] * scale, name)
        return pretty(q) .. " " .. plural(q, n)
    end)
    local note = ""
    if scale ~= 1 and hasBareNumber(eachMeasure(tail, function() return "" end)) then
        note = "check: not all of this line is scaled"
    elseif units == "weight" and big_volume and not weighed then
        note = "no weight on the list"
    end
    return (head .. body):gsub("%s+", " "):match("^ ?(.-) ?$"), note
end

--- Oven temperatures in a step. Amounts inside steps are never scaled.
function M.convertStep(step, units)
    if (units or "orig") == "orig" then return step end
    local out, pos, from = {}, 1, 1
    local function degrees(p) -- end of an optional degree sign or word
        p = step:match("^%s*()", p)
        for _, w in ipairs({ "°", "º", "degrees?", "deg%.?" }) do
            local e = step:match("^" .. w .. "()", p)
            if e then return step:match("^%s*()", e) end
        end
        return p
    end
    while true do
        local s, e = step:find("%d+", pos)
        if not s then break end
        pos = e + 1
        if e - s <= 2 and e > s then
            local low, high = tonumber(step:sub(s, e)), nil
            local r = step:match("^%s*%-%s*()", pos) or step:match("^%s*–%s*()", pos) or step:match("^%s*to%s*()", pos)
            local after = pos
            local digits = r and step:match("^%d%d%d?", r)
            if digits then high, after = tonumber(digits), r + #digits end
            after = degrees(after)
            local f = step:match("^Fahrenheit()", after) or step:match("^F%f[^%w_]()", after)
            local c = f and step:match("^%s*[/(]%s*%d+()", f)
            if f and not (c and step:match("^C", degrees(c))) then
                local function celsius(x) return whole((x - 32) * 5 / 9) end
                out[#out + 1] = step:sub(from, s - 1)
                out[#out + 1] = celsius(low) .. (high and " to " .. celsius(high) or "") .. "°C (" .. step:sub(s, f - 1) .. ")"
                pos, from = f, f
            end
        end
    end
    out[#out + 1] = step:sub(from)
    return table.concat(out)
end

function M.scaleServes(serves, scale)
    if serves == "" or scale == 1 then return serves end
    return (serves:gsub("%d+%.?%d*", function(n)
        local dot = n:match("%.$") or ""
        return pretty(tonumber(n) * scale) .. dot
    end, 1))
end

---- a recipe written as plain text ------------------------------------------
-- Blog posts and newsletters (Substack, for one) have no recipe data. A run of lines that start with an amount gives the recipe away.

local STOP = { "^thanks for reading", "^subscribe", "^share", "^leave a comment", "^comments?%f[%A]", "^discussion about", "^related", "^ready for more", "^like this", "^print", "^%d+ comments?" }

-- 2 for "2 oz bourbon", 1 for "3 eggs", nil for anything else.
local function amountLine(l)
    l = plain(l)
    if #l > 160 then return nil end
    if quantity(l, 1, function(e) return unit(l, e) end) then return 2 end
    local _, e = quantity(l, 1, function(at) return at end)
    local word = e and l:match("^%s+%(?(%a+)", e)
    return word and not word:lower():match("^min") and not word:lower():match("^hour") and not word:lower():match("^comment") and not word:lower():match("^like") and 1 or nil
end

--- The recipe in the visible text of a page, marked `guessed`, or nil. Someone has to check it.
function M.guess(html)
    local title = text(html:match("<[mM][eE][tT][aA][^>]-og:title[^>]-content=\"([^\"]*)\"") or html:match("<[tT][iI][tT][lL][eE][^>]*>([^<]*)") or "")
    for _, tag in ipairs({ "script", "style", "noscript", "head", "nav", "footer", "button", "svg" }) do
        local any = tag:gsub("%a", function(c) return "[" .. c .. c:upper() .. "]" end)
        html = html:gsub("<" .. any .. "%f[%A][^>]*>.-</" .. any .. ">", " ")
    end
    html = html:gsub("%s+", " "):gsub("</?[hH]%d[^>]*>", "\n"):gsub("</?[tT][rR]%f[%A][^>]*>", "\n"):gsub("<[lLpP][iI]?%f[%A][^>]*>", "\n"):gsub("<[dD][iI][vV]%f[%A][^>]*>", "\n")
    local all = lines(text(html))
    for i, l in ipairs(all) do all[i] = l:gsub("^[%-*]%s+", ""):gsub("^•%s*", ""):gsub("^▢%s*", "") end
    local best
    local i = 1
    while i <= #all do
        local from, last, count, units, gap = i, i - 1, 0, 0, 0
        while all[i] and gap < 2 do -- one line without an amount may sit in between, like "Salt to taste"
            local kind = amountLine(all[i])
            if kind then
                last, count, gap = i, count + 1, 0
                if kind == 2 then units = units + 1 end
            elseif count == 0 or #all[i] > 60 then break
            else gap = gap + 1 end
            i = i + 1
        end
        if count >= 3 and units >= 2 and (not best or count > best.count) then best = { from = from, last = last, count = count } end
        i = math.max(i, from) + (count == 0 and 1 or 0)
    end
    if not best then return nil end
    local r = { title = title, serves = "", time = 0, ingredients = {}, steps = {}, guessed = true }
    for n = best.from, best.last do r.ingredients[#r.ingredients + 1] = all[n] end
    local before = all[best.from - 1]
    if before and before:match(":$") and before:find(" ") and M.heading(before) ~= "ingredients" then r.steps[1] = before end
    local start = best.last + 1
    for n = start, math.min(#all, start + 30) do
        if M.heading(all[n]) == "steps" then start = n + 1 break end
    end
    for n = start, math.min(#all, start + 40) do
        local low = all[n]:lower()
        for _, stop in ipairs(STOP) do if low:match(stop) then return r end end
        if low:find("%a%a") then r.steps[#r.steps + 1] = all[n] end
    end
    return r
end

---- plain text form --------------------------------------------------------
-- Used for the text that was clipped into Notion, and for fixing a recipe by hand.

function M.heading(line)
    local l = line:lower():gsub("[^%a ]", ""):match("^%s*(.-)%s*$")
    if #l > 30 then return nil end
    if l:match("^ingredients?$") or l:match("^ingredients ") then return "ingredients" end
    if l:match("^instructions?$") or l:match("^directions?$") or l:match("^method$") or l:match("^steps?$") or l:match("^preparation$") then return "steps" end
end

--- Reads a list of lines. Lines with no "Ingredients" heading above them become steps, so nothing is dropped.
function M.fromLines(title, rows)
    local r = { title = title, serves = "", time = 0, ingredients = {}, steps = {} }
    local part = "steps"
    for _, row in ipairs(rows) do
        row = text(row)
        local h = M.heading(row)
        local serves = #r.steps == 0 and row:match("^[Ss]erves:?%s+(.+)$")
        if h then part = h
        elseif serves then r.serves = serves
        elseif row ~= "" then table.insert(r[part], row) end
    end
    return r
end

function M.toText(r)
    local t = { r.title, r.serves ~= "" and "Serves " .. r.serves or nil }
    t[#t + 1] = ""
    t[#t + 1] = "Ingredients"
    for _, l in ipairs(r.ingredients) do t[#t + 1] = l end
    t[#t + 1] = ""
    t[#t + 1] = "Steps"
    for _, l in ipairs(r.steps) do t[#t + 1] = l end
    return table.concat(t, "\n")
end

function M.fromText(s)
    local title, rest = s:match("^%s*([^\n]*)\n?(.*)$")
    return M.fromLines(title, lines(rest))
end

--- The page shown on the screen.
-- "Serves 6, 40 min", or "".
function M.summary(r, scale)
    local t = {}
    local serves = M.scaleServes(r.serves, scale)
    if serves ~= "" then t[#t + 1] = (serves:match("^%d[%d ./]*$") and "Serves " or "") .. serves end
    if r.time > 0 then
        local h, m = math.floor(r.time / 60), r.time % 60
        t[#t + 1] = (h > 0 and h .. " h " or "") .. (m > 0 and m .. " min" or "")
    end
    return table.concat(t, ", ")
end

--- The recipe as text. `bold` marks up a heading.
function M.render(r, scale, units, bold)
    local out = {}
    if #r.ingredients > 0 then
        out[#out + 1] = bold("Ingredients")
        for _, l in ipairs(r.ingredients) do
            local line, note = M.convertLine(l, scale, units)
            out[#out + 1] = "• " .. line .. (note ~= "" and "  [" .. note .. "]" or "")
        end
        out[#out + 1] = ""
    end
    if #r.steps > 0 then
        out[#out + 1] = bold("Steps")
        if scale ~= 1 then out[#out + 1] = "[Amounts written inside the steps are not scaled.]" end
        local n = 0
        for _, l in ipairs(r.steps) do
            local section = l:match("^## (.+)")
            if section then
                n = 0
                out[#out + 1] = "\n" .. bold(section)
            else
                n = n + 1
                out[#out + 1] = n .. ". " .. M.convertStep(l, units)
            end
        end
    end
    return table.concat(out, "\n")
end

--- Only the strings of a list that came from somewhere else.
function M.strings(list)
    local out = {}
    for _, v in ipairs(type(list) == "table" and list or {}) do
        if type(v) == "string" then out[#out + 1] = v end
    end
    return out
end

return M
