-- A small page for phones on the home WiFi: it takes a recipe address or pasted text, and nothing else.

local socket = require("socket")

local M = {}
M.__index = M

local MAX_REQUEST = 128 * 1024
local MAX_CLIENTS = 8
local SECONDS_TO_SEND = 5

--- This reader's address on the home network. Nothing is sent: connecting a UDP socket only picks the route.
function M.address()
    local s = socket.udp()
    local ok = s:setpeername("203.0.113.1", 9)
    local ip = ok and s:getsockname()
    s:close()
    return ip or nil
end

local function escape(s)
    return (s:gsub("[&<>\"']", function(c) return "&#" .. c:byte() .. ";" end))
end

local function decode(s)
    return (s:gsub("+", " "):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

local function form(s)
    local out = {}
    for name, value in s:gmatch("([^&=]+)=([^&]*)") do out[decode(name)] = decode(value) end
    return out
end

local function page(message, url, text)
    return [[<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Send a recipe</title><style>
body{font:18px/1.4 sans-serif;max-width:32em;margin:0 auto;padding:1em}
input,textarea,button{font:inherit;width:100%;box-sizing:border-box;padding:.6em;margin:.3em 0 1em}
button{background:#222;color:#fff;border:0;border-radius:.4em}
p.note{border:2px solid #222;border-radius:.4em;padding:.6em;white-space:pre-line}
</style></head><body><h1>Send a recipe</h1>]]
        .. (message and '<p class="note" role="status">' .. escape(message) .. "</p>" or "")
        .. [[<form method="post"><label for="u">Recipe web address</label>
<input id="u" name="url" inputmode="url" autocapitalize="off" autocomplete="off" maxlength="2000" placeholder="https://" value="]] .. escape(url or "") .. [[">
<label for="t">Or paste the recipe: its name first, then the word Ingredients on its own line, then Steps</label>
<textarea id="t" name="text" rows="8" maxlength="20000">]] .. escape(text or "") .. [[</textarea>
<button>Send</button></form></body></html>]]
end

local STATUS = { [200] = "OK", [404] = "Not Found", [413] = "Content Too Large" }
local function response(code, body)
    return table.concat({
        "HTTP/1.1 " .. code .. " " .. STATUS[code],
        "Content-Type: text/html; charset=utf-8",
        "Content-Length: " .. #body,
        "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'",
        "Referrer-Policy: no-referrer",
        "Cache-Control: no-store",
        "Connection: close",
        "", body,
    }, "\r\n")
end

--- The answer to one complete request.
-- The secret word in the address keeps out other web sites and people who weren't given it.
-- The Host check stops a web site that points its own name at this reader.
function M:answer(request)
    local method, target = request:match("^(%u+) (%S+) HTTP/1%.%d\r\n")
    local path, query = (target or ""):match("^([^?]*)%??(.*)$")
    local host = request:match("\r\n[Hh][Oo][Ss][Tt]: *([^\r\n ]+)")
    if path ~= "/" .. self.word or host ~= self.host .. ":" .. self.port then return response(404, "Not found") end
    if method == "GET" then
        return response(200, page(nil, form(query).url))
    elseif method == "POST" then
        local sent = form(request:match("\r\n\r\n(.*)$"))
        local ok, message = self.received(sent.url or "", sent.text or "")
        return response(200, page(message, not ok and sent.url, not ok and sent.text))
    end
    return response(404, "Not found")
end

-- The whole request, nil while more is to come, or false when it's too big.
local function complete(buffer)
    local head = buffer:match("^(.-\r\n)\r\n")
    if not head then return #buffer <= MAX_REQUEST and nil end
    local length = tonumber(head:match("\r\n[Cc]ontent%-[Ll]ength: *(%d+)")) or 0
    if length > MAX_REQUEST then return false end
    return #buffer >= #head + 2 + length and buffer or nil
end

--- Takes {host, port, word, received}. `received(url, text)` returns whether it worked, and a message for the sender.
function M.new(o)
    o.clients = {}
    return setmetatable(o, M)
end

function M:start()
    local server, err = socket.bind(self.host, self.port)
    if not server then return nil, err end
    server:settimeout(0)
    self.server = server
    return true
end

-- KOReader calls this about 20 times a second. It never waits for a phone.
function M:waitEvent()
    local new = self.server:accept()
    if new then
        new:settimeout(0)
        if #self.clients < MAX_CLIENTS then
            table.insert(self.clients, { sock = new, buffer = "", till = socket.gettime() + SECONDS_TO_SEND })
        else
            new:close()
        end
    end
    for i = #self.clients, 1, -1 do
        local c = self.clients[i]
        local data, err, part = c.sock:receive(8192)
        c.buffer = c.buffer .. (data or part or "")
        local request = complete(c.buffer)
        local closed = err == "closed" or socket.gettime() > c.till
        if request ~= nil or closed then
            table.remove(self.clients, i)
            if request ~= nil then
                c.sock:settimeout(2)
                c.sock:send(request and self:answer(request) or response(413, "Too long"))
            end
            c.sock:close()
        end
    end
end

function M:stop()
    for _, c in ipairs(self.clients) do c.sock:close() end
    self.clients = {}
    if self.server then self.server:close() end
    self.server = nil
end

return M
