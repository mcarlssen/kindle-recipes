-- Prints every conversion of the lines in argv[1], and every recipe in the HTML files after it.
package.path = arg[0]:match("^(.*)/tests/") .. "/recipescreen.koplugin/?.lua;" .. package.path
local R = require("recipescreen_recipe")
local decode = require("cjson").decode
local function show(l)
    for _, u in ipairs({ "orig", "metric", "weight" }) do
        for _, k in ipairs({ 0.5, 1, 1.5, 2, 3 }) do print(l, u, k, table.concat({ R.convertLine(l, k, u) }, " | ")) end
    end
    print(l, "step", R.convertStep(l, "metric"))
    print(l, "serves", R.scaleServes(l, 2))
end
for l in io.lines(arg[1]) do show(l) end
for i = 2, #arg do
    local r = R.extract(io.open(arg[i]):read("*a"), decode)
    print(arg[i]:match("[^/]*$"), r and r.title, r and r.serves, r and r.time)
    for _, l in ipairs(r and r.ingredients or {}) do show(l) end
    for _, l in ipairs(r and r.steps or {}) do print("STEP", l) print(R.convertStep(l, "metric")) end
end
