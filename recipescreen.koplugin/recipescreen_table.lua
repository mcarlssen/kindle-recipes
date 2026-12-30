--[[
A recipe as one table, the way cookingforengineers.com draws them: ingredients down the left, and each step a box
to the right that spans everything it works on.

Recipes don't say which step uses which ingredient, so that is worked out from the words. It can be wrong, which is
why every box carries the number of its step, and why ingredients that no step names are listed as such.
]]

local recipe = require("recipescreen_recipe")

local M = {}

local function set(words)
    local t = {}
    for w in words:gmatch("%S+") do t[w] = true end
    return t
end

local VERBS = set([[add arrange assemble bake baste beat blanch blend boil braise bread bring broil brown brush caramelize chill chop
    coat combine cook cool core cover cream crimp crumble crush cube cut deglaze dice discard dissolve divide drain dredge drizzle drop dust
    fill flip fold freeze frost fry garnish glaze grate grease grill grind heat incorporate knead ladle layer let line marinate mash
    melt microwave mince mix pat peel pinch place poach pour preheat press puree reduce refrigerate remove rest return rinse rise roast roll
    rub sauté saute scoop scrape sear season serve shake shape shred sift simmer skim slice smash soak spoon spread sprinkle squeeze
    steam steep stir strain stuff swirl taste tent thicken toast top toss transfer trim turn warm whip whisk wilt wrap zest]])
-- These are verbs only at the start of a sentence. Later on they are mostly things: "sour cream", "on toast".
local ALSO_THINGS = set([[bread core cream crush cube dust freeze garnish glaze grill place rise roast roll season shape slice spoon steam strain toast top trim warm]])
local BEFORE_VERB = set("and then or to , ; :")
local COMBINE = { "combine", "mix", "whisk", "stir", "add", "shake", "blend", "toss" }
-- What steps make, and later steps name again.
local MADE = { "dough", "batter", "sauce", "filling", "crust", "marinade", "dressing", "topping", "glaze", "frosting", "icing", "syrup", "streusel", "custard", "gravy" }
-- Words that say little about which ingredient is meant, so they never count alone.
local WEAK = set([[active all baking black boneless brown chopped clove cold cooked cream crushed dark dried dry extra extract fine finely fresh freshly frozen
    granulated grated green ground head heavy hot instant juice kosher large leaf light low medium minced mixture package plain powder purpose
    raw red ripe room roughly sauce sea sharp skinless sliced small softened stick strong temperature thin unsalted warm wheat white whole wild yellow]])
local SKIP = set([[a an and or of the to for in into on at with plus more about as if needed taste optional each your my from cut can cans
    cup cups tablespoon tablespoons teaspoon teaspoons tbsp tsp ounce ounces oz pound pounds lb lbs gram grams g kg ml l pinch dash inch
    quart quarts pint pints divided well piece pieces such]])
-- "Add the chicken" means the thighs, not the chicken broth.
local MADE_OF = set("broth stock powder sauce oil juice extract paste milk zest vinegar seed soup bouillon")
-- The first verbs to leave out when a sentence has more than two.
local MINOR = set("bring reduce turn place return remove let")
local DRY = set("baking flour cocoa cornstarch cornmeal cinnamon nutmeg salt soda oat ginger cardamom")
local WET = set("milk buttermilk egg oil water yogurt vanilla honey syrup butter")

local function singular(w)
    if #w < 4 or w:match("ss$") then return w end
    return w:match("^(.+)ies$") and w:match("^(.+)ies$") .. "y" or w:match("^(.+[ot]o)es$") or w:match("^(.+)s$") or w
end

-- Lower case words of a text. Bytes above 127 belong to letters, as in "jalapeño".
local function words(s)
    local t = {}
    for w in s:lower():gmatch("[%a\128-\255']+") do t[#t + 1] = singular((w:gsub("'s?$", ""))) end
    return t
end

-- The same, with commas and such as words of their own.
local function tokens(s)
    local t = {}
    for w in s:lower():gsub("[,;:()]", " %0 "):gmatch("%S+") do t[#t + 1] = w:match("^[,;:()]$") or words(w)[1] end
    return t
end

-- What an ingredient is called: "1 cup (120 g) all-purpose flour, sifted" gives { flour, all, purpose }.
local function names(line)
    line = line:gsub("%b()", " ")
    local before, after = line:match("^([^,;]*)[,;](.*)$")
    local t, n = {}, 0
    for _, w in ipairs(words(before and before:find("%a%a%a") and before or line)) do
        if not SKIP[w] and not t[w] then t[w], n = true, n + 1 end
    end
    if n == 0 and after then return names(after) end
    local made
    for w in pairs(t) do if MADE_OF[w] then made = w end end
    return t, n, made
end

-- The ingredients that a sentence names, as { index = true }.
local function mentioned(sentence, all)
    local found, list = {}, tokens(sentence)
    -- "Butter the pan" and "Cream together" start with a verb, not with an ingredient.
    local at = sentence:lower():match("^%s*%a+ (%a+)")
    local first = at and set("the a an together until each both")[at] and 2 or 1
    local run = {}
    local function finish()
        local best, size, picks = 0, 0, {}
        for i, one in ipairs(all) do
            local score, strong = 0, false
            for w in pairs(run) do
                if one.names[w] then score, strong = score + 1, strong or not WEAK[w] end
            end
            if one.made and not run[one.made] then score = score - 0.5 end
            if (strong or score > 1) and (score > best or score == best and one.count <= size) then
                if score > best or one.count < size then picks = {} end
                best, size = score, one.count
                picks[#picks + 1] = i
            end
        end
        for _, i in ipairs(picks) do found[i] = true end
        run = {}
    end
    for i = first, #list do
        local w, known = list[i], false
        for _, one in ipairs(all) do known = known or one.names[w] end
        if known then run[w] = true else finish() end
    end
    finish()
    return found
end

local function sentences(step)
    local t = {}
    step = step:gsub("(%d)%.(%d)", "%1\1%2"):gsub("([.!;])%s+", "%1\n")
    for s in step:gmatch("[^\n]+") do
        s = s:gsub("\1", "."):match("^%s*(.-)[%s.;!]*$")
        if s:find("%a") then t[#t + 1] = s end
    end
    return t
end

--- A sentence in a few words: "bake 350°F 25 to 30 min". Falls back to the start of the sentence.
function M.short(s, units)
    s = recipe.convertStep(s, units or "orig")
    local out, seen = {}, {}
    local last, first = nil, true
    for w in s:lower():gsub("brown sugar", "sugar"):gsub("brown rice", "rice"):gsub("[,;:()]", " %0 "):gsub("[^%a%s\128-\255,;:()]", ""):gmatch("%S+") do
        if VERBS[w] and not seen[w] and (first or BEFORE_VERB[last] and not ALSO_THINGS[w]) then
            seen[w] = true
            out[#out + 1] = w
        end
        if not w:match("ly$") then last, first = w, false end -- "gently fold"
    end
    for i = #out, 1, -1 do if #out > 2 and MINOR[out[i]] then table.remove(out, i) end end
    local text = #out > 0 and table.concat(out, ", ", 1, math.min(#out, 2)) or s:sub(1, 1):lower() .. (s:match("^.(%S*%s*%S*%s*%S*)") or "")
    local heat = s:match("%d+%s*°C") or s:match("%d+%s*°F") or s:match("(%d+) degrees F") and s:match("(%d+) degrees F") .. "°F"
        or s:lower():match("(medium[- ]%l+) heat") or s:lower():match("(medium) heat") or s:lower():match("(low) heat") or s:lower():match("(high) heat")
    if heat then text = text .. " " .. heat:gsub("%s+°", "°") .. ((heat:find("%d") or text:find("heat$")) and "" or " heat") end
    local time, unit = s:match("(%d+[%d%s./½¼¾to–-]*)%s*(%l+)")
    for t, u in s:gmatch("(%d+[%d ./to–-]*)[ -]*(%l+)") do
        if u:match("^min") or u:match("^hour") or u:match("^hr") or u:match("^sec") or u:match("^day") then time, unit = t, u break end
        time, unit = nil, nil
    end
    if time then
        text = text .. " " .. time:match("^(.-)[ -]*$"):gsub("%s+", " ") .. " " .. (unit:match("^min") and "min" or unit:match("^h") and "h" or unit:match("^sec") and "s" or unit)
    end
    local till = not time and s:lower():match("until ([%a\128-\255-]+ ?[%a\128-\255-]* ?[%a\128-\255-]*)")
    if till then text = text .. " until " .. till:gsub(" (%a+)$", function(w) return SKIP[w] and "" or " " .. w end) end
    return text
end

local function depth(node)
    local d = 0
    for _, child in ipairs(node.children or {}) do d = math.max(d, depth(child)) end
    return node.children and d + 1 or 0
end

-- Takes one column out: the group at the far end of the longest path goes into the box after it.
local function shorten(node)
    for i, child in ipairs(node.children) do
        if child.children and depth(child) == depth(node) - 1 then
            if depth(child) > 1 then return shorten(child) end
            table.remove(node.children, i)
            for n, row in ipairs(child.children) do table.insert(node.children, i + n - 1, row) end
            for n, op in ipairs(child.ops) do table.insert(node.ops, n, op) end
            return
        end
    end
end

--- Works out the table. Returns { before = ops, groups = { node }, unnamed = { row } }.
-- A node is a row { row = index } or a group { children = { node }, ops = { op } }, and an op is { step = number, text = sentence }.
function M.build(r, columns)
    local all = {}
    for i, line in ipairs(r.ingredients) do
        local n, count, made = names(line)
        all[i] = { names = n, count = count, made = made }
    end
    local out = { before = {}, groups = {}, unnamed = {} }
    local home = {} -- ingredient index to the open group that holds it
    local current, section
    local sections = {} -- word of a section's name to the group made there
    local number, fresh_start = 0, false

    local function open(group)
        for _, g in ipairs(out.groups) do if g == group then return true end end
    end
    local function top(group) -- the open group that a merged one ended up in
        while group and not open(group) do group = group.parent end
        return group
    end

    for _, step in ipairs(r.steps) do
        local name = step:match("^## (.+)")
        if name then
            section, fresh_start = name, true
        else
            number = number + 1
            for _, sentence in ipairs(sentences(step)) do
                local low = " " .. sentence:lower() .. " "
                local op = { step = number, text = sentence }
                local hits = mentioned(sentence, all)
                if low:find("all of the ingredient", 1, true) or low:find("all ingredient", 1, true) or low:find("all the ingredient", 1, true)
                    or low:find("everything else", 1, true) or low:find("remaining ingredient", 1, true) or low:find("rest of the ingredient", 1, true) then
                    for i in ipairs(all) do if not home[i] then hits[i] = true end end
                end
                for kind, list in pairs({ dry = DRY, wet = WET }) do
                    if low:find(kind .. " ingredient", 1, true) or low:find(kind .. " mix", 1, true) then
                        for i, one in ipairs(all) do
                            for w in pairs(one.names) do if list[w] then hits[i] = true end end
                        end
                    end
                end
                local separate = fresh_start or low:find("meanwhile") or low:find("separate") or low:find("another ")
                for _, vessel in ipairs({ "bowl", "pan", "pot", "skillet", "saucepan" }) do -- "in a large bowl", but not "in the same bowl"
                    local which = low:match(" in ([%a%- ]-)%f[%a]" .. vessel .. "%f[%A]")
                    separate = separate or which and not (" " .. which):find(" the ") and not which:find("same")
                end
                if sentence:match(":$") then
                    for _, w in ipairs(COMBINE) do
                        if low:find("%f[%a]" .. w .. "%f[%A]") then for i in ipairs(all) do if not home[i] then hits[i] = true end end end
                    end
                end
                local parts, seen, rows = {}, {}, {}
                local function take(group)
                    group = top(group)
                    if group and not seen[group] then
                        seen[group] = true
                        parts[#parts + 1] = group
                    end
                end
                for i in ipairs(all) do
                    if hits[i] and home[i] then take(home[i]) elseif hits[i] then rows[#rows + 1] = { row = i } end
                end
                for w, group in pairs(sections) do
                    if low:find("%f[%a]" .. w .. "%f[%A]") then take(group) end
                end
                -- "Toss the spaghetti with the sauce": nothing was called a sauce, and there is only one thing it can be.
                for _, w in ipairs(MADE) do
                    if #parts > 0 and #out.groups == 2 and not sections[w] and low:find(" the " .. w .. "%f[%A]") then
                        take(out.groups[1])
                        take(out.groups[2])
                    end
                end
                if (#rows > 0 or #parts > 0) and not separate then take(current) end
                if #rows == 0 and #parts == 0 then
                    if current and not low:find("preheat") and not fresh_start then
                        current.ops[#current.ops + 1] = op
                    else
                        out.before[#out.before + 1] = op
                    end
                elseif #rows == 0 and #parts == 1 then
                    current = parts[1]
                    current.ops[#current.ops + 1] = op
                    fresh_start = false
                else
                    local group = { children = {}, ops = { op } }
                    -- The bigger parts come first, so what is added next sits under them.
                    for i = #out.groups, 1, -1 do
                        if seen[out.groups[i]] then
                            out.groups[i].parent = group
                            table.insert(group.children, 1, table.remove(out.groups, i))
                        end
                    end
                    for _, row in ipairs(rows) do
                        group.children[#group.children + 1] = row
                        home[row.row] = group
                    end
                    out.groups[#out.groups + 1] = group
                    current, fresh_start = group, false
                end
                for _, w in ipairs(MADE) do
                    if current and not sections[w] and low:find("%f[%a]" .. w .. "%f[%A]") then sections[w] = current end
                end
                if section and current then
                    for _, w in ipairs(words(section)) do
                        if not SKIP[w] and not WEAK[w] and not VERBS[w] and w ~= "make" and w ~= "prepare" then sections[w] = current end
                    end
                end
            end
        end
    end
    for i in ipairs(all) do if not home[i] then out.unnamed[#out.unnamed + 1] = { row = i } end end
    for _, group in ipairs(out.groups) do
        while depth(group) > columns do shorten(group) end
    end
    return out
end

-- The text of a box. Sentences of one step share its number.
local function label(ops, units)
    local lines, last = {}, nil
    for _, op in ipairs(ops) do
        local text = M.short(op.text, units)
        if op.step == last then lines[#lines] = lines[#lines] .. "; " .. text else lines[#lines + 1] = op.step .. ". " .. text end
        last = op.step
    end
    return table.concat(lines, "\n")
end

--- Places every box. `measure(text, width)` returns the height of a text. Returns { x, y, w, h, text } boxes, and the height of it all.
function M.layout(r, scale, units, width, columns, measure)
    local tree = M.build(r, columns)
    local boxes, y = {}, 0
    local deepest = 1
    for _, group in ipairs(tree.groups) do deepest = math.max(deepest, depth(group)) end
    local left = math.floor(width * (deepest < 3 and 0.5 or 0.38))
    -- Columns with more to say get more room.
    local share, total = {}, 0
    for c = 1, deepest do share[c] = 22 end
    local function weigh(node, column)
        local from = depth(node) - 1
        node.label = label(node.ops, units)
        if from == column - 1 then share[column] = math.max(share[column], math.min(#node.label, 50)) end
        for _, child in ipairs(node.children) do if child.children then weigh(child, from) end end
    end
    for _, group in ipairs(tree.groups) do weigh(group, deepest) end
    for c = 1, deepest do total = total + share[c] end
    local function edge(column) -- right edge of a column
        local sum = 0
        for c = 1, column do sum = sum + share[c] end
        return left + math.floor((width - left) * sum / total)
    end
    local function box(x, w, h, text) boxes[#boxes + 1] = { x = x, y = y, w = w, h = h, text = text } end
    local function wide(text)
        local h = measure(text, width)
        box(0, width, h, text)
        y = y + h
    end

    local function line(node)
        if not node.text then
            local text, note = recipe.convertLine(r.ingredients[node.row], scale, units)
            node.text = text .. (note ~= "" and " [" .. note .. "]" or "")
        end
        return node.text
    end
    -- How high a node has to be. A box that needs more room than its rows makes the last row higher.
    local function need(node, column)
        if node.row then return measure(line(node), edge(column)) end
        local from, h = depth(node) - 1, 0
        for _, child in ipairs(node.children) do h = h + need(child, from) end
        return math.max(h, measure(node.label, edge(column) - edge(from)))
    end
    local function place(node, column, h)
        if node.row then
            box(0, edge(column), h, line(node))
            y = y + h
            return
        end
        local from, start = depth(node) - 1, y
        for i, child in ipairs(node.children) do
            place(child, from, i == #node.children and start + h - y or need(child, from))
        end
        boxes[#boxes + 1] = { x = edge(from), y = start, w = edge(column) - edge(from), h = h, text = node.label }
    end

    if #tree.before > 0 then wide("First: " .. label(tree.before, units):gsub("\n", ", ")) end
    for _, group in ipairs(tree.groups) do place(group, deepest, need(group, deepest)) end
    if #tree.unnamed > 0 then
        wide("Not named in the steps:")
        for _, node in ipairs(tree.unnamed) do
            local h = measure(line(node), width)
            box(0, width, h, line(node))
            y = y + h
        end
    end
    return boxes, y
end

return M
