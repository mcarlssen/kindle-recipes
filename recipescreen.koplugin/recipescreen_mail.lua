-- Recipes by email: reads a Gmail inbox that is only for recipes. It never changes, sends or deletes mail.

local mime = require("mime")
local socket = require("socket")
local socketutil = require("socketutil")
local net = require("recipescreen_net")
local photo = require("recipescreen_photo")
local recipe = require("recipescreen_recipe")

local M = { HOST = "imap.gmail.com", PORT = 993, REFUSED = "Gmail did not accept the address or the app password." }

local MAX_PART = 256 * 1024 -- the text of a mail comes before its photos, so the start is enough
local MAX_LINES = 5000
local MAX_MAILS = 40 -- in one check, newest first
local MAX_ASKS = 3
local MAX_LINKS = 3
local MAX_PHOTOS = 6 -- in one mail
local MIN_PHOTO = 30 * 1024 -- anything smaller is a logo in a signature
local MAX_PHOTO_BYTES = 18 * 1024 * 1024 -- in one check, as sent. Gemini takes 20 MB in one request.

---- the settings file ------------------------------------------------------

--- Reads the "address: ..." and "app password: ..." lines. Returns {address, password}, or nil and what is missing.
function M.settings(content)
    local s = {}
    for line in content:gsub("^\239\187\191", ""):gmatch("[^\r\n]+") do
        local name, value = line:match("^%s*([%a ]-)%s*:%s*(.-)%s*$")
        name = name and name:lower()
        if name == "address" then s.address = value:lower()
        elseif name == "app password" then s.password = value:gsub("%s", "") end
    end
    if not s.address or s.address == "" then return nil, "The address line is missing." end
    if not s.password or s.password == "" then return nil, "The app password line is missing." end
    return s
end

---- reading one mail -------------------------------------------------------

-- {name, value} for each header, in order and unfolded, and the body.
local function split(raw)
    raw = raw:gsub("\r\n", "\n")
    local head, body = raw:match("^(.-\n)\n(.*)$")
    if not head then head, body = raw .. "\n", "" end
    local headers = {}
    for line in head:gsub("\n[ \t]+", " "):gmatch("[^\n]+") do
        local name, value = line:match("^([%w-]+):%s*(.-)%s*$")
        if name then headers[#headers + 1] = { name:lower(), value } end
    end
    return headers, body
end

local function header(headers, name)
    for _, h in ipairs(headers) do
        if h[1] == name then return h[2] end
    end
    return ""
end

local CP1252 = { [0x85] = "...", [0x91] = "'", [0x92] = "'", [0x93] = '"', [0x94] = '"', [0x95] = "•", [0x96] = "-", [0x97] = "-" }
local function utf8(s, charset)
    charset = charset:lower()
    if not charset:match("^iso%-8859%-1") and not charset:match("^windows%-1252") then return s end
    return (s:gsub("[\128-\255]", function(c)
        local n = c:byte()
        return CP1252[n] or n >= 0xa0 and string.char(0xc0 + math.floor(n / 64) % 4, 0x80 + n % 64) or ""
    end))
end

local function unquote(s)
    return (s:gsub("[ \t]*=[ \t]*\n", ""):gsub("=(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

local function words(s)
    s = s:gsub("(=%?[^?]+%?[QqBb]%?[^?]*%?=)%s+(=%?)", "%1%2")
    return (s:gsub("=%?([^?]+)%?([QqBb])%?([^?]*)%?=", function(charset, how, body)
        return utf8(how:lower() == "b" and (mime.unb64(body)) or how:lower() == "q" and unquote(body:gsub("_", " ")) or "", charset)
    end))
end

-- Adds the text of a mail to out.plain and out.html.
local function parts(raw, out, depth)
    local headers, body = split(raw)
    local kind = header(headers, "content-type")
    local low = kind:lower()
    if low:match("^multipart/") and depth < 6 then
        local boundary = kind:match('[Bb][Oo][Uu][Nn][Dd][Aa][Rr][Yy]="([^"]+)"') or kind:match("[Bb][Oo][Uu][Nn][Dd][Aa][Rr][Yy]=([^%s;]+)")
        if not boundary then return end
        body = "\n" .. body
        local mark, pos = "\n--" .. boundary, 1
        local s, e = body:find(mark, pos, true)
        while s do
            local after = body:find("\n", e, true)
            if not after or body:sub(e + 1, e + 2) == "--" then break end
            local next_s, next_e = body:find(mark, after, true)
            parts(body:sub(after + 1, (next_s or #body + 1) - 1), out, depth + 1)
            s, e = next_s, next_e
        end
    elseif low:match("^message/rfc822") and depth < 6 then
        parts(body, out, depth + 1)
    elseif (low == "" or low:match("^text/plain") or low:match("^text/html")) and not header(headers, "content-disposition"):lower():match("^attachment") then
        local how = header(headers, "content-transfer-encoding"):lower()
        if how == "base64" then body = mime.unb64((body:gsub("[^%w+/=]", ""))) or ""
        elseif how == "quoted-printable" then body = unquote(body) end
        body = utf8(body, low:match('charset="?([%w_-]+)') or "")
        local which = low:match("^text/html") and "html" or "plain"
        out[which] = out[which] .. body .. "\n"
    end
end

-- Links that mail apps add by themselves.
local JUNK = { "^aka%.ms$", "onelink%.me$", "^www%.w3%.org$", "^schemas%.", "^go%.onelink", "^apps%.apple%.com$", "^play%.google%.com$", "^support%.google%.com$", "^myaccount%.google%.com$", "^www%.avast%.com$" }

local function addLink(out, url)
    url = url:gsub("&amp;", "&"):gsub("[%.,;:!%?%)%]>'\"]+$", "")
    -- Some mail and search apps wrap a link in a redirect page that needs a click.
    local wrapped = url:match("^https?://www%.google%.[%a.]+/url%?.-[?&]q=(http[^&]+)") or url:match("^https?://www%.google%.[%a.]+/url%?.-[?&]url=(http[^&]+)")
        or url:match("^https?://[%w.-]+%.safelinks%.protection%.outlook%.com/.-[?&]url=(http[^&]+)")
    if wrapped then url = wrapped:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end) end
    local host = url:match("^https?://([^/:?#]+)")
    if not host or #url > 2000 then return end
    host = host:lower()
    for _, j in ipairs(JUNK) do if host:match(j) then return end end
    if url:lower():match("%.png$") or url:lower():match("%.jpe?g$") or url:lower():match("%.gif$") or url:lower():match("unsubscribe") then return end
    for _, u in ipairs(out) do if u == url then return end end
    out[#out + 1] = url
end

--- {subject, links, lines} from a raw mail.
function M.read(raw)
    local headers = split(raw)
    local out = { plain = "", html = "" }
    parts(raw, out, 0)
    local html = out.html:gsub("<!%-%-.-%-%->", ""):gsub("<[hH][eE][aA][dD][ >].-</[hH][eE][aA][dD]>", ""):gsub("<[sS][tT][yY][lL][eE].-</[sS][tT][yY][lL][eE]>", "")
    local links = {}
    for url in out.plain:gmatch("[hH][tT][tT][pP][sS]?://[^%s<>\"]+") do addLink(links, url) end
    for url in html:gmatch("[hH][rR][eE][fF]%s*=%s*[\"']%s*([hH][tT][tT][pP][^\"']+)") do addLink(links, url) end
    local body = out.plain:match("%S") and recipe.text((out.plain:gsub("<(https?://[^>]*)>", "%1"))) or recipe.text((html:gsub("\n", " ")))
    local lines = {}
    for line in body:gmatch("[^\n]+") do
        if line:match("^%-%-%s*$") or line:match("^Sent from ") or line:match("^Get Outlook for ") then break end
        lines[#lines + 1] = line
    end
    return { subject = words(header(headers, "subject")), links = links, lines = lines }
end

--- True for mail that a machine sent: newsletters, receipts and Google's own notices.
function M.automatic(raw)
    local headers = split(raw)
    local auto = header(headers, "auto-submitted"):lower()
    return header(headers, "list-unsubscribe") ~= "" or header(headers, "list-id") ~= "" or auto ~= "" and auto ~= "no"
        or header(headers, "from"):lower():match("no%-?reply") ~= nil or header(headers, "from"):lower():match("@[%w.-]*google%.com") ~= nil
end

--- The sender's address when Gmail itself confirmed it, or nil and why not.
-- Anyone can write any From line. Gmail puts its own verdict above everything the sender wrote, so only the first one counts.
function M.sender(raw)
    local headers = split(raw)
    local from
    for _, h in ipairs(headers) do
        if h[1] == "from" then
            if from then return nil, "it has two senders" end
            from = h[2]
        end
    end
    from = (from or ""):gsub('\\.', ""):gsub('"[^"]*"', ""):gsub("%b()", "")
    local address = from:match("^[^<>,]*<([^<>%s,]+)>%s*$") or from:match("^%s*([^<>%s,]+)%s*$")
    address = address and address:lower()
    local domain = address and address:match("^[^@]+@([%w.-]+)$")
    if not domain then return nil, "its sender is unclear" end

    -- Text the sender controls can sit in comments and quotes here, so those go first.
    local verdict = header(headers, "authentication-results"):gsub('\\.', ""):gsub('"[^"]*"', ""):gsub("%b()", "")
    if not verdict:match("^mx%.google%.com%s*;") or verdict:find('["()]') then return nil, "Gmail's check is missing" end
    for result in verdict:lower():gmatch("[^;]+") do
        result = result:match("^%s*(.-)%s*$")
        if result:match("^dmarc=") then
            if result:match("^dmarc=pass%s") and result:match("%sheader%.from=([%w.-]+)$") == domain then return address end
            return nil, "it failed Gmail's check"
        end
    end
    -- A domain that publishes no policy gets no dmarc verdict. Its own signature will do.
    for result in verdict:lower():gmatch("[^;]+") do
        -- Exact, because the part before the @ in header.i is the signer's own choice.
        if result:match("^%s*dkim=pass%s") and (result:match("%sheader%.i=(%S+)") == "@" .. domain or result:match("%sheader%.d=(%S+)") == domain) then return address end
    end
    return nil, "it failed Gmail's check"
end

---- photos -----------------------------------------------------------------

-- Reads one parenthesized list of an IMAP answer, from just after its "(". Returns the list, and where it ended.
local function list(s, pos)
    local out = {}
    while true do
        pos = s:find("[^ ]", pos)
        if not pos then return out, #s + 1 end
        local c, value = s:sub(pos, pos), nil
        if c == ")" then return out, pos + 1 end
        if c == "(" then
            value, pos = list(s, pos + 1)
        elseif c == '"' then
            local from = pos + 1
            pos = from
            while pos <= #s and s:sub(pos, pos) ~= '"' do pos = pos + (s:sub(pos, pos) == "\\" and 2 or 1) end
            value, pos = s:sub(from, pos - 1), pos + 1
        else
            value = s:match("^[^ ()]+", pos)
            pos = pos + #value
        end
        out[#out + 1] = value
    end
end

-- Adds {part number, size} for each photo in a mail's structure.
local function photoParts(node, number, out)
    if type(node[1]) == "table" then
        for i, child in ipairs(node) do
            if type(child) ~= "table" then break end
            photoParts(child, number and number .. "." .. i or tostring(i), out)
        end
    elseif type(node[1]) == "string" and type(node[2]) == "string" then
        local kind, size = (node[1] .. "/" .. node[2]):lower(), tonumber(node[7]) or 0
        if (kind:match("^image/") or kind == "application/octet-stream") and tostring(node[6]):lower() == "base64" and size >= MIN_PHOTO then
            out[#out + 1] = { number or "1", size }
        end
    end
    return out
end

---- the mailbox ------------------------------------------------------------

local Box = {}
Box.__index = Box

local function quoted(s) return '"' .. s:gsub('[\\"]', "\\%0"):gsub("[\r\n]", "") .. '"' end

-- Sends one command. Returns its untagged answers as {line, literal}, or raises an error.
function Box:command(text)
    self.count = self.count + 1
    local tag = "r" .. self.count
    socket.try(self.conn:send(tag .. " " .. text .. "\r\n"))
    local answers = {}
    for _ = 1, MAX_LINES do
        local line = socket.try(self.conn:receive("*l"))
        local literal
        local size = tonumber(line:match("{(%d+)}$"))
        while size do
            socket.try(size <= MAX_PART and not nil or nil, "the mail server sent too much")
            literal = size > 0 and socket.try(self.conn:receive(size)) or ""
            line = line .. socket.try(self.conn:receive("*l"))
            size = tonumber(line:match("{(%d+)}$"))
        end
        local done, detail = line:match("^" .. tag .. " (%u+) ?(.*)$")
        if done then
            socket.try(done == "OK" or nil, detail)
            return answers
        end
        answers[#answers + 1] = { line = line, literal = literal }
    end
    socket.try(nil, "the mail server sent too much")
end

local function open(settings)
    local box = setmetatable({ conn = net.secure()(), count = 0 }, Box)
    box.close = function() pcall(function() box.conn:close() end) end
    box.conn:connect(M.HOST, M.PORT)
    socket.try(box.conn:receive("*l"))
    local ok, err = socket.protect(function()
        box:command("LOGIN " .. quoted(settings.address) .. " " .. quoted(settings.password))
        return true
    end)()
    if not ok then
        box.close()
        err = tostring(err)
        socket.try(nil, (err:find("AUTH") or err:find("redential")) and M.REFUSED or err)
    end
    return box
end

-- Turns one accepted mail into something the recipe list can hold.
local function toItem(id, mail, sender, photos, some, folder)
    local item = { id = "mail:" .. id, title = mail.subject, sender = sender }
    for i = 1, math.min(#mail.links, MAX_LINKS) do
        local found, problem = net.recipe(mail.links[i])
        if found and #found.ingredients > 0 and not (item.recipe and found.guessed) then
            item.recipe, item.url, item.problem = found, mail.links[i], nil
            if not found.guessed then break end
        end
        item.url = item.url or mail.links[1]
        item.problem = not item.recipe and (item.problem or problem or "the page lists no ingredients") or nil
    end
    if not item.recipe or item.recipe.guessed then
        local typed = recipe.fromLines(mail.subject, mail.lines)
        if #typed.ingredients > 0 then
            item.recipe, item.problem = typed, nil
        elseif #mail.links == 0 then
            item.problem = "the mail has no link and no ingredient list"
        end
    end
    if #photos > 0 and item.recipe then
        for _, name in ipairs(photos) do os.remove(folder .. "/" .. name) end
    elseif #photos > 0 then
        item.photos, item.pending, item.some = photos, true, some
        item.url, item.problem = nil, nil
        if item.title == "" then item.title = "Recipe photo" end
    end
    if item.recipe and item.recipe.title ~= "" then item.title = item.recipe.title end
    if item.title == "" then item.title = item.url or "Mail with no subject" end
    return item
end

--- Looks for new mail. Only the header is read until the sender has been accepted on this reader.
-- `seen` maps mail ids that were dealt with before to true. `senders` maps an address to true (accepted) or false (refused).
-- Photos are saved in `folder`, and their items are `pending` until someone has read the recipe in them.
-- Returns {items, seen = {ids dealt with now}, ask = {addresses nobody has answered for}}, or nil and a message.
function M.check(settings, seen, senders, folder)
    socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
    local box
    local mails, out = {}, { items = {}, seen = {}, ask = {} }
    local ok, err = socket.protect(function()
        box = open(settings)
        local validity = "0"
        for _, a in ipairs(box:command('EXAMINE "INBOX"')) do -- read-only, unlike SELECT
            validity = a.line:match("UIDVALIDITY (%d+)") or validity
        end
        local ids = {}
        for _, a in ipairs(box:command("UID SEARCH ALL")) do
            for uid in (a.line:match("^%* SEARCH(.*)$") or ""):gmatch("%d+") do
                if not seen[validity .. ":" .. uid] then ids[#ids + 1] = tonumber(uid) end
            end
        end
        table.sort(ids, function(a, b) return a > b end)
        local function fetch(uid, what, from)
            for _, a in ipairs(box:command(("UID FETCH %d (UID BODY.PEEK[%s]<%d.%d>)"):format(uid, what, from or 0, MAX_PART))) do
                if a.line:match("^%* %d+ FETCH") and a.literal then return a.literal end
            end
        end
        -- Saves one photo piece by piece. Returns its name, or nil when it isn't a photo after all.
        local function savePhoto(uid, part, name)
            local path = folder .. "/" .. name
            local f = socket.try(io.open(path, "wb"))
            local from, rest, kind, ending = 0, "", nil, nil
            repeat
                local piece = fetch(uid, part, from) or ""
                rest = rest .. piece:gsub("[^%w+/=]", "")
                local whole = #rest - #rest % 4
                local bytes = mime.unb64(rest:sub(1, whole)) or ""
                rest = rest:sub(whole + 1)
                if from == 0 then kind, ending = photo.kind(bytes) end
                socket.try(f:write(bytes), "there is no room for the photo")
                from = from + #piece
            until #piece < MAX_PART or not kind
            f:close()
            if not kind then
                os.remove(path)
                return nil
            end
            os.rename(path, path .. ending)
            return name .. ending
        end
        local photo_bytes = 0
        -- The photos of one mail, or nil when they have to wait for the next check.
        local function photosOf(uid, id)
            local found, chosen, names, size, some = {}, {}, {}, 0, nil
            for _, a in ipairs(box:command(("UID FETCH %d (UID BODYSTRUCTURE)"):format(uid))) do
                local _, at = a.line:find("BODYSTRUCTURE (", 1, true)
                if at then found = photoParts(list(a.line, at + 1), nil, {}) end
            end
            for i, part in ipairs(found) do
                if i > MAX_PHOTOS or size + part[2] > MAX_PHOTO_BYTES then
                    some = true
                else
                    chosen[#chosen + 1], size = part[1], size + part[2]
                end
            end
            if photo_bytes > 0 and photo_bytes + size > MAX_PHOTO_BYTES then return nil end
            for i, number in ipairs(chosen) do names[#names + 1] = savePhoto(uid, number, id:gsub(":", "-") .. "-" .. i) end
            photo_bytes = photo_bytes + size
            return names, some
        end
        local asked = {}
        for i = 1, math.min(#ids, MAX_MAILS) do
            local id = validity .. ":" .. ids[i]
            local head = fetch(ids[i], "HEADER") or ""
            local sender = not M.automatic(head) and M.sender(head) or nil
            if sender and senders[sender] == nil then
                if not asked[sender] and #out.ask < MAX_ASKS then
                    asked[sender] = true
                    out.ask[#out.ask + 1] = sender
                end
            else
                local accepted = sender and senders[sender]
                local photos, some
                if accepted then photos, some = photosOf(ids[i], id) end
                if photos then mails[#mails + 1] = { id, M.read(fetch(ids[i], "") or ""), sender, photos, some } end
                if photos or not accepted then out.seen[#out.seen + 1] = id end
            end
        end
        return true
    end)()
    if box then
        pcall(function() box:command("LOGOUT") end)
        box.close()
    end
    socketutil:reset_timeout()
    if not ok then return nil, tostring(err) end
    for _, m in ipairs(mails) do out.items[#out.items + 1] = toItem(m[1], m[2], m[3], m[4], m[5], folder) end
    return out
end

return M
