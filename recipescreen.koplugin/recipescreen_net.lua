-- Web requests: recipe pages, and Notion's API for the optional import. Also the checked connection that mail uses.

local http = require("socket.http")
local https = require("ssl.https")
local ltn12 = require("ltn12")
local socket = require("socket")
local socket_url = require("socket.url")
local socketutil = require("socketutil")
local recipe = require("recipescreen_recipe")
local has_rapid, rapid = pcall(require, "rapidjson")
local JSON = has_rapid and rapid or require("json")

local M = {
    API = "https://api.notion.com",
    PORTS = { [80] = true, [443] = true },
    MAX_BYTES = 6 * 1024 * 1024,
    decode = JSON.decode,
    encode = JSON.encode,
}
M.CA_FILE = "data/ca-bundle.crt" -- ships with KOReader, which runs from its own folder

local function nameMatches(pattern, host)
    if pattern:sub(1, 2) == "*." then return host:match("^[^.]+(%..+)$") == pattern:sub(2) end
    return pattern == host
end

--- Whether the certificate was issued for this host.
function M.certMatches(cert, host)
    host = host:lower()
    local names = ((cert:extensions() or {})["2.5.29.17"] or {}).dNSName or {}
    for _, name in ipairs(names) do
        if nameMatches(name:lower(), host) then return true end
    end
    return false
end

--- False for the reader itself, the home network and anything else that isn't on the open internet.
function M.isPublic(ip)
    local a, b = tostring(ip):match("^(%d+)%.(%d+)%.%d+%.%d+$")
    a, b = tonumber(a), tonumber(b)
    if not a then return tostring(ip):match("^[23]%x%x%x:") ~= nil end
    return not (a == 0 or a == 10 or a == 127 or a >= 224 or a == 100 and b >= 64 and b <= 127 or a == 169 and b == 254
        or a == 172 and b >= 16 and b <= 31 or a == 192 and (b == 168 or b == 0) or a == 198 and (b == 18 or b == 19))
end

-- Looks at the address that was really reached, so a name that points into the home network is refused too.
local function plain()
    local conn = { sock = socket.try(socket.tcp()) }
    function conn:connect(host, port)
        socket.try(self.sock:connect(host, port))
        socket.try(M.isPublic(self.sock:getpeername()), "that address is inside the home network")
        return 1
    end
    return setmetatable(conn, { __index = function(t, name)
        return function(_, ...) return t.sock[name](t.sock, ...) end
    end })
end

-- KOReader 2026.07 and older accept any certificate unless told otherwise, and never compare the host name.
-- A key or password must reach its own service only, so both are checked here. This also keeps https off the home network.
local function secure()
    local make = https.tcp({ verify = "peer", cafile = M.CA_FILE })
    return function()
        local conn = make()
        local connect = conn.connect
        function conn:connect(host, port)
            connect(self, host, port)
            local cert = self.sock:getpeercertificate()
            socket.try(cert and M.certMatches(cert, host), "certificate is not for " .. host)
            return 1
        end
        return conn
    end
end
M.secure = secure

-- Stops a page that never ends.
local function capped(sink)
    local size = 0
    return function(chunk, err)
        size = size + (chunk and #chunk or 0)
        if size > M.MAX_BYTES then return nil, "the page is too big" end
        return sink(chunk, err)
    end
end

--- Returns the body and nil, or nil, a message, and the HTTP status when there was one.
function M.request(url, opts)
    opts = opts or {}
    local sink = {}
    local block, total = opts.wait or socketutil.LARGE_BLOCK_TIMEOUT, opts.wait or socketutil.LARGE_TOTAL_TIMEOUT
    socketutil:set_timeout(block, total)
    local ok, code, headers = pcall(function()
        return socket.skip(1, http.request{
            url = url,
            method = opts.method or "GET",
            headers = opts.headers,
            source = opts.source or opts.body and ltn12.source.string(opts.body),
            sink = capped(socketutil.table_sink(sink)),
            redirect = false,
            create = url:match("^https:") and secure() or plain,
        })
    end)
    socketutil:reset_timeout()
    if not ok or type(code) ~= "number" then
        local why = tostring(code)
        if why:find("certificate") then return nil, why .. "\n\nIs the date on this reader right? A wrong date looks like a bad certificate." end
        return nil, socketutil.describe_error and socketutil.describe_error(code, block, total) or why
    end
    local body = table.concat(sink)
    if code < 200 or code > 299 then return nil, "The site answered with error " .. code .. ".", code, body, headers end
    return body
end

--- A web page. Each redirect is checked like the first address.
function M.page(url)
    for _ = 1, 6 do
        local parts = socket_url.parse(url) or {}
        local scheme = (parts.scheme or ""):lower()
        if scheme ~= "http" and scheme ~= "https" or not parts.host then return nil, "that isn't a web address" end
        if not M.PORTS[tonumber(parts.port or 443)] then return nil, "that address uses an unusual port" end
        parts.scheme, parts.fragment = scheme, nil
        url = socket_url.build(parts)
        local body, err, code, _, headers = M.request(url)
        local to = code and code >= 301 and code <= 308 and headers and headers.location
        if not to then return body, err end
        url = socket_url.absolute(url, to)
    end
    return nil, "the site keeps redirecting"
end

--- The recipe on a web page, or nil and why not. It is `guessed` when the page has no recipe data.
function M.recipe(url)
    -- A print page often lacks the recipe data that the normal page has.
    local site, slug = url:match("^(https?://[^/]+/)wprm_print/([^/?#]*%a[^/?#]*)")
    local problem, guess
    for _, address in ipairs({ slug and site .. slug .. "/" or url, slug and url or nil }) do
        local html, err = M.page(address)
        local found = html and recipe.extract(html, M.decode)
        if found then return found end
        guess = guess or html and recipe.guess(html)
        problem = err or "the page has no recipe data, and no list of amounts that I could find in its text"
    end
    return guess, not guess and problem or nil
end

---- Notion -----------------------------------------------------------------

local Notion = {}
Notion.__index = Notion
M.Notion = Notion

function Notion.new(key, source) return setmetatable({ key = key, source = source }, Notion) end

function Notion:call(method, path, data)
    local body = data and JSON.encode(data)
    for attempt = 1, 3 do
        local got, err, code, answer, headers = M.request(M.API .. path, {
            method = method, body = body,
            headers = {
                ["Authorization"] = "Bearer " .. self.key,
                ["Notion-Version"] = "2025-09-03",
                ["Content-Type"] = body and "application/json" or nil,
                ["Content-Length"] = body and tostring(#body) or nil,
            },
        })
        if got then
            local ok, decoded = pcall(JSON.decode, got)
            if ok and type(decoded) == "table" then return decoded end
            return nil, "Notion's answer could not be read."
        end
        if (code == 429 or code == 529) and attempt < 3 then
            socket.sleep(math.min(tonumber(headers and headers["retry-after"]) or 1, 10))
        elseif code == 401 then
            return nil, "Notion did not accept the key.", code
        elseif code == 403 then
            return nil, "The key may not do this. It needs to read content.", code
        elseif code == 404 then
            return nil, "The key can't see Saved Links. Give the connection access to it in Notion.", code
        else
            local ok, decoded = pcall(JSON.decode, answer or "")
            return nil, ok and type(decoded) == "table" and type(decoded.message) == "string" and decoded.message or err, code
        end
    end
end

local function plainText(rich)
    local t = {}
    for _, part in ipairs(type(rich) == "table" and rich or {}) do t[#t + 1] = part.plain_text end
    return table.concat(t)
end

local function toLink(page)
    local p = page.properties
    local tags, title = {}, ""
    for _, tag in ipairs(p.Tags and p.Tags.multi_select or {}) do tags[tag.name] = true end
    for _, prop in pairs(p) do
        if type(prop) == "table" and prop.type == "title" then title = plainText(prop.title) end
    end
    local url = p.URL and p.URL.url
    return { id = page.id, title = title, url = type(url) == "string" and url or nil, tags = tags }
end

--- Every link tagged Food.
function Notion:links()
    local out, cursor = {}, nil
    repeat
        local got, err, code = self:call("POST", "/v1/data_sources/" .. self.source .. "/query", {
            filter = { property = "Tags", multi_select = { contains = "Food" } }, page_size = 100, start_cursor = cursor,
        })
        if not got then return nil, err, code end
        for _, page in ipairs(got.results) do out[#out + 1] = toLink(page) end
        cursor = got.has_more == true and got.next_cursor or nil
    until not cursor
    return out
end

--- The text clipped into the page, one line per block.
function Notion:lines(id, out, depth)
    out, depth = out or {}, depth or 0
    local cursor
    repeat
        local got, err = self:call("GET", "/v1/blocks/" .. id .. "/children?page_size=100" .. (cursor and "&start_cursor=" .. cursor or ""))
        if not got then return nil, err end
        for _, block in ipairs(got.results) do
            local body = type(block[block.type]) == "table" and block[block.type] or {}
            for line in plainText(body.rich_text):gmatch("[^\n]+") do out[#out + 1] = line end
            if block.has_children == true and depth < 4 and block.type ~= "child_page" and block.type ~= "child_database" then
                local ok, child_err = self:lines(block.id, out, depth + 1)
                if not ok then return nil, child_err end
            end
        end
        cursor = got.has_more == true and got.next_cursor or nil
    until not cursor
    return out
end

return M
