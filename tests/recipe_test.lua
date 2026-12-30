package.path = arg[1] .. "/recipescreen.koplugin/?.lua;" .. package.path
local R = require("recipescreen_recipe")
local function eq(line, scale, units, want, note)
    local got, n = R.convertLine(line, scale, units)
    assert(got == want and n == (note or ""), line .. " gave " .. got .. " | " .. n)
end
eq("1 ½ cups grape tomatoes", 2, "orig", "3 cups grape tomatoes")
eq("2-3 cloves garlic", 2, "orig", "4 to 6 cloves garlic")
eq("1 (14-ounce) can coconut milk", 2, "orig", "2 (14-ounce) can coconut milk")
eq("15 ounce can black beans", 2, "orig", "2 x 15 ounce can black beans")
eq("2 and 1/2 cups (285g) cake flour", 2, "orig", "5 cups (570 g) cake flour")
eq("Juice of 1 lemon", 2, "orig", "Juice of 1 lemon", "check: not all of this line is scaled")
eq("2 cups all-purpose flour", 1, "metric", "475 ml all-purpose flour")
eq("2 cups all-purpose flour", 1, "weight", "240 g all-purpose flour")
eq("1/2 cup (100g) caster sugar", 2, "weight", "200 g caster sugar")
eq("1 cup sorghum flour", 1, "weight", "235 ml sorghum flour", "no weight on the list")
eq("1 teaspoon kosher salt", 1, "weight", "1 teaspoon kosher salt")
for _, f in ipairs({ "rice flour", "butternut squash", "honey mustard", "coconut milk", "almond butter", "sugar snap peas", "kosher salt", "all-purpose flour or bread flour" }) do
    assert(R.gramsPerCup(" " .. f) == nil, f)
end
assert(R.convertStep("Bake at 350 degrees F", "metric") == "Bake at 177°C (350 degrees F)")
-- Every form of a number scales to the right amount.
local tsp = { tsp = 1, tbsp = 3, cup = 48, cups = 48, oz = 1, lb = 16 }
for q, n in pairs({ ["1"] = 1, ["1/3"] = 1 / 3, ["1 1/4"] = 1.25, ["1 and 2/3"] = 5 / 3, ["2-1/2"] = 2.5, ["1½"] = 1.5, ["0.5"] = 0.5, ["10"] = 10 }) do
    for _, u in ipairs({ "tsp", "tbsp", "cup", "oz", "lb" }) do
        for _, k in ipairs({ 0.5, 1.5, 2, 3 }) do
            local out = R.convertLine(q .. " " .. u .. " x", k, "orig")
            local amount, unit = out:match("^([%d./ ]+) (%w+) x$")
            local total = 0
            for part in amount:gmatch("%S+") do
                local a, b = part:match("(%d+)/(%d+)")
                total = total + (a and a / b or tonumber(part))
            end
            assert(math.abs(total * tsp[unit] / (n * tsp[u] * k) - 1) < 0.03, q .. " " .. u .. " times " .. k .. " gave " .. out)
        end
    end
end
-- The hand-edit text comes back as the same recipe.
local r = { title = "Pie", serves = "8 slices", time = 0, ingredients = { "1 cup flour" }, steps = { "## Crust", "Mix.", "Bake." } }
local b = R.fromText(R.toText(r))
assert(b.title == r.title and b.serves == r.serves and #b.ingredients == 1 and #b.steps == 3 and b.steps[1] == "## Crust")
print("recipe rules: all checks passed")
-- The table: which step works on which ingredients, and boxes that fill it without gaps.
local T = require("recipescreen_table")
local pancakes = { title = "Pancakes", ingredients = { "2 cups flour", "1/2 teaspoon salt", "1 3/4 cups milk", "2 large eggs", "1 cup blueberries" }, steps = {
    "Heat the oven to 350°F.", "In a large bowl, whisk together the flour and salt.", "In another bowl, whisk the milk and eggs.",
    "Pour the wet ingredients into the dry ingredients and stir. Bake 20 to 25 minutes." } }
local t = T.build(pancakes, 4)
assert(#t.before == 1 and #t.groups == 1 and #t.unnamed == 1 and t.unnamed[1].row == 5)
local g = t.groups[1]
assert(#g.children == 2 and #g.children[1].children == 2 and g.children[1].ops[1].step == 2 and g.children[2].children[2].row == 4 and #g.ops == 2)
assert(T.short("Pour the milk into the brown sugar and stir well") == "pour, stir" and T.short("Bake at 350°F for 20 to 25 minutes") == "bake 350°F 20 to 25 min")
assert(#T.build(pancakes, 1).groups[1].children == 4, "a narrow screen merges the boxes")
for _, columns in ipairs({ 1, 3 }) do
    local boxes, tall = T.layout(pancakes, 2, "orig", 600, columns, function(text, w) return 20 * math.ceil(#text * 8 / w) end)
    local area = 0
    for i, a in ipairs(boxes) do
        area = area + a.w * a.h
        for n = i + 1, #boxes do
            local b = boxes[n]
            assert(a.x + a.w <= b.x or b.x + b.w <= a.x or a.y + a.h <= b.y or b.y + b.h <= a.y, a.text .. " overlaps " .. b.text)
        end
    end
    assert(area == 600 * tall and boxes[2].text == "4 cups flour")
end
print("recipe table: all checks passed")
