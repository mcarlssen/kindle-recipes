--[[
Updates this add-on from its public GitHub repository. There is no version number: the add-on is up to date when each
of its files has the same git hash as on the main branch, so every push to main is an update.

Nothing here is touched until every new file has arrived, matches its hash and loads. Then the folders change places,
and the old one stays beside KOReader's other folders, to go back to.
]]

local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local net = require("recipescreen_net")
local sha1 = require("ffi/sha2").sha1

local M = { API = "https://api.github.com/repos/mcarlssen/kindle-recipes" }

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

-- The name git gives to a file's contents.
local function hash(data) return data and sha1("blob " .. #data .. "\0" .. data) end

local function get(path, accept)
    local body, err, code = net.request(M.API .. path, { headers = { ["Accept"] = accept } })
    if body then return body end
    return nil, code == 404 and "GitHub doesn't show the repository. Is it still public?"
        or (code == 403 or code == 429) and "GitHub wants a break. Try again in an hour." or err
end

--- The files on GitHub as { name, sha, changed }, and whether they differ from the ones in `dir`. Or nil and why not.
function M.look(dir)
    local body, err = get("/contents/recipescreen.koplugin?ref=main", "application/vnd.github+json")
    if not body then return nil, err end
    local ok, list = pcall(net.decode, body)
    local files, names, differs = {}, {}, false
    for _, one in ipairs(ok and type(list) == "table" and list or {}) do
        local name, sha = one.name, one.sha
        if one.type == "file" and type(name) == "string" and name:match("^[%w_]+%.lua$") and type(sha) == "string" and sha:match("^%x+$") then
            local changed = hash(read(dir .. "/" .. name)) ~= sha
            files[#files + 1], names[name] = { name = name, sha = sha, changed = changed }, true
            differs = differs or changed
        end
    end
    if not names["main.lua"] or not names["_meta.lua"] then return nil, "The repository doesn't hold the whole add-on." end
    return files, differs
end

-- Loads the add-on from another folder in a process of its own, so a broken one can't do harm here.
local function loads(dir)
    local pid, fd = ffiutil.runInSubProcess(function(_, out)
        package.path = dir .. "/?.lua;" .. package.path
        for name in pairs(package.loaded) do
            if name:match("^recipescreen_") then package.loaded[name] = nil end
        end
        local ok, plugin = pcall(dofile, dir .. "/main.lua")
        ffiutil.writeToFD(out, ok and type(plugin) == "table" and "good" or tostring(plugin), true)
    end, true)
    if not pid then return false, tostring(fd) end
    local answer = ffiutil.readAllFromFD(fd)
    ffiutil.isSubProcessDone(pid, true)
    return answer == "good", answer
end

local function paths(folder) return folder .. "/recipescreen-new", folder .. "/recipescreen-previous" end

-- Puts the folder `new` in the place of `dir`, and keeps the old one as `previous`.
local function swap(dir, new, previous)
    ffiutil.purgeDir(previous)
    local ok, err = os.rename(dir, previous)
    if not ok then return nil, err end
    ok, err = os.rename(new, dir)
    if ok then return true end
    os.rename(previous, dir)
    return nil, err
end

--- Gets what changed and puts it in place. The new version runs after a restart.
function M.install(dir, folder, files)
    local new, previous = paths(folder)
    ffiutil.purgeDir(new)
    lfs.mkdir(new)
    for _, file in ipairs(files) do
        local data, err
        if file.changed then
            data, err = get("/git/blobs/" .. file.sha, "application/vnd.github.raw+json")
            if not data then return nil, err end
        else
            data = read(dir .. "/" .. file.name)
        end
        if hash(data) ~= file.sha then return nil, file.name .. " did not arrive whole." end
        local f, why = io.open(new .. "/" .. file.name, "wb")
        local ok = f and f:write(data)
        ok = f and f:close() and ok
        if not ok then return nil, why or "Could not write the file. Is the reader full?" end
    end
    local ok, err = loads(new)
    if not ok then return nil, "The new version doesn't start on this reader:\n" .. err end
    return swap(dir, new, previous)
end

function M.hasPrevious(folder)
    local _, previous = paths(folder)
    return lfs.attributes(previous .. "/main.lua", "mode") == "file"
end

--- Changes places with the version from before the last update. Doing it twice undoes it.
function M.goBack(dir, folder)
    local new, previous = paths(folder)
    ffiutil.purgeDir(new)
    local ok, err = os.rename(previous, new)
    if not ok then return nil, err end
    ok, err = swap(dir, new, previous)
    if not ok then os.rename(new, previous) end
    return ok, err
end

return M
