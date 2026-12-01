-- Throw a Friend for Monsters | Delta
-- No Learn. Finds ProximityPrompts and GUI buttons by text and triggers them.
-- "Scan" dumps every prompt/button it can see (console + clipboard) for tuning.

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")
local lp = Players.LocalPlayer
local pgui = lp:WaitForChild("PlayerGui")

if getgenv().TAF_LOADED then
    pcall(getgenv().TAF_LOADED)
end

local alive = true
local conns = {}

---------------------------------------------------------------- prompts
local prompts = {}
local function track(d)
    if d:IsA("ProximityPrompt") then prompts[d] = false end -- false = not cached yet
end
for _, d in ipairs(workspace:GetDescendants()) do track(d) end
conns[#conns + 1] = workspace.DescendantAdded:Connect(track)
conns[#conns + 1] = workspace.DescendantRemoving:Connect(function(d) prompts[d] = nil end)

local function pathOf(inst)
    local t, n, p = {}, 0, inst
    while p and p ~= workspace and n < 6 do
        t[#t + 1] = p.Name
        p = p.Parent
        n += 1
    end
    return table.concat(t, "/"):lower()
end

local function firePrompts(match)
    local n = 0
    for p, info in pairs(prompts) do
        if p.Parent and p.Enabled then
            if not info then
                info = { txt = (p.ActionText .. " " .. p.ObjectText):lower(), path = pathOf(p) }
                prompts[p] = info
            end
            if match(info.txt, info.path) then
                local hold, dist, los = p.HoldDuration, p.MaxActivationDistance, p.RequiresLineOfSight
                pcall(function()
                    p.HoldDuration = 0
                    p.RequiresLineOfSight = false
                    p.MaxActivationDistance = 1e4
                end)
                pcall(fireproximityprompt, p)
                pcall(function()
                    p.HoldDuration = hold
                    p.MaxActivationDistance = dist
                    p.RequiresLineOfSight = los
                end)
                n += 1
            end
        end
    end
    return n
end

---------------------------------------------------------------- buttons
local function shown(g)
    local p = g
    while p and p ~= pgui do
        if p:IsA("GuiObject") and not p.Visible then return false end
        if p:IsA("ScreenGui") and not p.Enabled then return false end
        p = p.Parent
    end
    return true
end

local function btnText(b)
    local t = b:IsA("TextButton") and b.Text or ""
    for _, c in ipairs(b:GetDescendants()) do
        if c:IsA("TextLabel") or c:IsA("TextButton") then t = t .. " " .. c.Text end
    end
    return t:lower()
end

local function press(b)
    local order = { b.Activated, b.MouseButton1Click, b.MouseButton1Down, b.MouseButton1Up }
    for _, sig in ipairs(order) do
        local hit = false
        if getconnections then
            for _, c in ipairs(getconnections(sig)) do
                hit = true
                pcall(function() c:Fire() end)
            end
        elseif firesignal then
            hit = pcall(firesignal, sig)
        end
        if hit then return true end
    end
    return false
end

-- registry: tracked once, so nothing has to GetDescendants() the whole GUI every tick
local reg = { btn = {}, lbl = {}, grad = {} }
local function regAdd(d)
    if d:IsA("GuiButton") then reg.btn[d] = true
    elseif d:IsA("TextLabel") then reg.lbl[d] = true
    elseif d:IsA("UIGradient") then reg.grad[d] = true end
end
for _, d in ipairs(pgui:GetDescendants()) do regAdd(d) end
conns[#conns + 1] = pgui.DescendantAdded:Connect(regAdd)
conns[#conns + 1] = pgui.DescendantRemoving:Connect(function(d)
    reg.btn[d], reg.lbl[d], reg.grad[d] = nil, nil, nil
end)

local function findByText(match, needShown)
    local out, seen = {}, {}
    local function consider(d)
        local text = d.Text
        if text ~= "" and match(text:lower()) then
            local t = d:IsA("GuiButton") and d or d:FindFirstAncestorWhichIsA("GuiButton")
            if t and not seen[t] and (not needShown or shown(t)) then
                seen[t] = true
                out[#out + 1] = t
            end
        end
    end
    for d in pairs(reg.lbl) do consider(d) end
    for d in pairs(reg.btn) do
        if d:IsA("TextButton") then consider(d) end
    end
    return out
end

local function pressButtons(match, needShown, once)
    local n = 0
    for _, b in ipairs(findByText(match, needShown)) do
        if press(b) then n += 1 end
        if once and n > 0 then break end
    end
    return n
end

---------------------------------------------------------------- tap meter
local VIM = game:GetService("VirtualInputManager")
local GuiService = game:GetService("GuiService")
local PERFECT_REL = 0.10   -- marker height on the bar (0 = top tip, 1 = bottom) that counts as x20
local PERFECT_VALUE = 19   -- fallback: tap when the "+N" label reads this or more (20 = x20)
local LATENCY = 0.05       -- seconds to lead the marker so the tap lands on the tip

local function screenCenter(g)
    local p, s = g.AbsolutePosition, g.AbsoluteSize
    local sg = g:FindFirstAncestorOfClass("ScreenGui")
    local dy = (sg and sg.IgnoreGuiInset) and 0 or GuiService:GetGuiInset().Y
    return p.X + s.X / 2, p.Y + s.Y / 2 + dy
end

local function tapAt(x, y)
    -- send mouse and touch both: executors differ on which one the game sees
    pcall(function() VIM:SendMouseButtonEvent(x, y, 0, true, game, 0) end)
    if UIS.TouchEnabled then pcall(function() VIM:SendTouchEvent(7, 0, x, y) end) end
    task.wait(0.03)
    pcall(function() VIM:SendMouseButtonEvent(x, y, 0, false, game, 0) end)
    if UIS.TouchEnabled then pcall(function() VIM:SendTouchEvent(7, 2, x, y) end) end
end

local meterCache, lastScan, lastTap, lastStart, lastIdle = {}, 0, 0, 0, 0
local dbg = { mk = false, rel = 1 }

local function findMeter()
    local m = meterCache.meter
    if m and m.Parent and shown(m) then return m end
    meterCache.meter, meterCache.marker, meterCache.bar, meterCache.value = nil, nil, nil, nil
    if os.clock() - lastScan < 0.15 then return nil end
    lastScan = os.clock()
    for d in pairs(reg.grad) do
        local p = d.Parent
        if p and p:IsA("GuiObject") and p.AbsoluteSize.Y > 80
            and p.AbsoluteSize.Y > p.AbsoluteSize.X * 2 and shown(p) then
            meterCache.meter = p
            return p
        end
    end
    for d in pairs(reg.lbl) do
        if d.Text:lower():find("tap", 1, true) and shown(d) then
            local p = d.Parent
            for _ = 1, 5 do
                if not p or p == pgui then break end
                if p:IsA("GuiObject") and p.AbsoluteSize.Y > p.AbsoluteSize.X * 1.5 then
                    meterCache.meter = p
                    return p
                end
                p = p.Parent
            end
        end
    end
    return nil
end

local function findMarker(meter, bar)
    local mk = meterCache.marker
    if mk and mk.Parent then return mk end
    if os.clock() - (meterCache.mkScan or 0) < 1.5 then return nil end
    meterCache.mkScan = os.clock()
    local ms, bp = bar.AbsoluteSize, bar.AbsolutePosition
    local root = meter:FindFirstAncestorOfClass("ScreenGui") or meter.Parent or meter
    for _, d in ipairs(root:GetDescendants()) do
        if d ~= meter and d ~= bar and d:IsA("GuiObject") and d.Visible
            and not d:IsA("TextLabel") and not d:IsA("GuiButton") then
            local s, p = d.AbsoluteSize, d.AbsolutePosition
            local cx = p.X + s.X / 2
            local cy = p.Y + s.Y / 2
            if s.Y > 0 and s.X > s.Y * 1.5 and s.Y < ms.Y * 0.2 and s.X >= ms.X * 0.8
                and math.abs(cx - (bp.X + ms.X / 2)) < ms.X * 0.5
                and cy > bp.Y - ms.Y * 0.15 and cy < bp.Y + ms.Y * 1.15 then
                local c = d:IsA("ImageLabel") and d.ImageColor3 or d.BackgroundColor3
                if c.R > 0.75 and c.G > 0.75 and c.B > 0.75 then
                    meterCache.marker = d
                    return d
                end
            end
        end
    end
    return nil
end

-- the real bar is the frame that carries the green->red gradient
local function barOf(meter)
    local b = meterCache.bar
    if b and b.Parent then return b end
    local g = meter:FindFirstChildWhichIsA("UIGradient", true)
    local p = g and g.Parent
    if p and p:IsA("GuiObject") and p.AbsoluteSize.Y > p.AbsoluteSize.X then
        meterCache.bar = p
        return p
    end
    meterCache.bar = meter
    return meter
end

-- the "+N" label next to the marker (N = 20 at the tip)
local function readValue(meter)
    local lbl = meterCache.value
    if not (lbl and lbl.Parent) then
        lbl = nil
        if os.clock() - (meterCache.valScan or 0) < 1 then return nil end
        meterCache.valScan = os.clock()
        local bar = barOf(meter)
        local bp, bs = bar.AbsolutePosition, bar.AbsoluteSize
        local root = meter:FindFirstAncestorOfClass("ScreenGui") or meter.Parent or meter
        for _, d in ipairs(root:GetDescendants()) do
            if d:IsA("TextLabel") and d.Text:match("^%s*%+%s*%d+%s*$") then
                local p, s = d.AbsolutePosition, d.AbsoluteSize
                local cx, cy = p.X + s.X / 2, p.Y + s.Y / 2
                -- must sit beside the bar (marker label), not some other "+N" in the HUD
                if cx > bp.X - 60 and cx < bp.X + bs.X + 300
                    and cy > bp.Y - 80 and cy < bp.Y + bs.Y + 80 then
                    lbl = d
                    meterCache.value = d
                    break
                end
            end
        end
    end
    return lbl and tonumber(lbl.Text:match("%d+")) or nil
end

local prevRel, prevT, armed = nil, 0, true
local prevV, prevVT = nil, 0

local function tapMeter()
    local meter = findMeter()
    if not meter then
        prevRel, armed = nil, true
        meterCache.value = nil
        return 0
    end
    local now = os.clock()
    local bar = barOf(meter)
    local mk = findMarker(meter, bar)
    local good, rel = false, 1
    if mk then
        rel = (mk.AbsolutePosition.Y + mk.AbsoluteSize.Y / 2 - bar.AbsolutePosition.Y) / bar.AbsoluteSize.Y
        local pred = rel
        if prevRel and now > prevT then
            pred = rel + (rel - prevRel) / (now - prevT) * LATENCY -- lead the tap
        end
        prevRel, prevT = rel, now
        good = pred <= PERFECT_REL
    else
        local v = readValue(meter)
        dbg.val = v
        if v then
            local pred = v
            if prevV and now > prevVT then
                pred = v + (v - prevV) / (now - prevVT) * LATENCY -- lead the tap
            end
            prevV, prevVT = v, now
            good = pred >= PERFECT_VALUE
            rel = 1 - v / 20
        end
    end
    dbg.mk, dbg.rel = mk ~= nil, rel
    if rel > 0.3 then armed = true end -- one tap per pass through the tip
    if good and armed and now - lastTap >= 0.1 then
        armed = false
        lastTap = now
        if meter:IsA("GuiButton") then press(meter) end
        local x, y = screenCenter(meter)
        tapAt(x, y)
    end
    return 1
end

local function throwAgain()
    local function try(d)
        if d.Text:lower():find("throw again", 1, true) and shown(d) then
            local target = d:IsA("GuiButton") and d or d:FindFirstAncestorWhichIsA("GuiButton") or d
            if target:IsA("GuiButton") then press(target) end
            local x, y = screenCenter(target)
            tapAt(x, y)
            return true
        end
        return false
    end
    for d in pairs(reg.lbl) do
        if try(d) then return 1 end
    end
    for d in pairs(reg.btn) do
        if d:IsA("TextButton") and try(d) then return 1 end
    end
    return 0
end

---------------------------------------------------------------- features
local features = {
    {
        id = "farm", name = "Auto Farm", delay = 0.1,
        -- every frame during a flight (needed for the perfect tap), relaxed when idle
        wait = function() return meterCache.meter and 0 or 0.1 end,
        run = function()
            -- 1) flight: tap only when the marker hits the top tip (x20)
            local inFlight = tapMeter() > 0
            -- 2) slower checks (gated so they don't spam)
            local now = os.clock()
            if now - lastStart < 0.5 then return nil end
            lastStart = now
            -- result screen: THROW AGAIN is checked even while a meter seems active
            if throwAgain() > 0 then
                dbg.text = "THROW AGAIN pressed"
                return nil
            end
            if inFlight then
                dbg.text = ("flight | marker %s | +N %s | pos %.2f"):format(
                    dbg.mk and "ok" or "NO", tostring(dbg.val or "NO"), dbg.rel)
                return nil
            end
            if now - lastIdle < 1.5 then return nil end
            lastIdle = now
            local n = 0
            -- friend picker: pick the bot tile (never INVITE)
            n += pressButtons(function(t) return t:find("the bot", 1, true) ~= nil end, true, true)
            n += firePrompts(function(txt, path)
                if txt:find("upgrade") or path:find("upgrade") then return false end
                return txt:find("throw") or txt:find("train") or txt:find("launch") or txt:find("fling")
            end)
            n += pressButtons(function(t) return t:match("^%s*start%s*$") ~= nil end, true, true)
            return n
        end,
    },
    {
        id = "equip", name = "Equip Best", delay = 5,
        run = function()
            return pressButtons(function(t) return t:find("equip best", 1, true) ~= nil end, false, true)
        end,
    },
    {
        id = "plot", name = "Upgrade Plot", delay = 1.5,
        run = function()
            return firePrompts(function(txt, path)
                return txt:find("upgrade") and not (path:find("train") or txt:find("train"))
            end)
        end,
    },
    {
        id = "utrain", name = "Upgrade Training", delay = 1.5,
        run = function()
            return firePrompts(function(txt, path)
                return txt:find("upgrade") and (path:find("train") or txt:find("train"))
            end)
        end,
    },
}

---------------------------------------------------------------- UI
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local StatsService = game:GetService("Stats")

local VERSION = "2.0"
local CONFIG_FILE = "TAF_config.json"
local enabled = {}

local C = {
    bg     = Color3.fromRGB(13, 14, 18),
    panel  = Color3.fromRGB(19, 20, 26),
    card   = Color3.fromRGB(25, 27, 35),
    line   = Color3.fromRGB(40, 43, 55),
    text   = Color3.fromRGB(236, 238, 245),
    sub    = Color3.fromRGB(138, 143, 160),
    accent = Color3.fromRGB(116, 134, 255),
    good   = Color3.fromRGB(70, 200, 130),
    off    = Color3.fromRGB(52, 55, 68),
}

---------------------------------------------------------------- helpers
local function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

local function corner(o, r)
    return new("UICorner", { CornerRadius = UDim.new(0, r) }, o)
end

local function stroke(o, color, th)
    return new("UIStroke", {
        Color = color or C.line, Thickness = th or 1,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, o)
end

local function tween(o, t, props)
    TweenService:Create(o, TweenInfo.new(t, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props):Play()
end

local function label(parent, text, size, color, font, xalign)
    return new("TextLabel", {
        BackgroundTransparency = 1, Text = text, TextSize = size or 12,
        TextColor3 = color or C.text, Font = font or Enum.Font.Gotham,
        TextXAlignment = xalign or Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, parent)
end

---------------------------------------------------------------- config
local function saveConfig()
    if not writefile then return false end
    local data = { latency = LATENCY, value = PERFECT_VALUE, rel = PERFECT_REL, delays = {} }
    for _, f in ipairs(features) do data.delays[f.id] = f.delay end
    return (pcall(function() writefile(CONFIG_FILE, HttpService:JSONEncode(data)) end))
end

local function loadConfig()
    if not (isfile and readfile and isfile(CONFIG_FILE)) then return false end
    local ok, data = pcall(function() return HttpService:JSONDecode(readfile(CONFIG_FILE)) end)
    if not ok or type(data) ~= "table" then return false end
    LATENCY = tonumber(data.latency) or LATENCY
    PERFECT_VALUE = tonumber(data.value) or PERFECT_VALUE
    PERFECT_REL = tonumber(data.rel) or PERFECT_REL
    if type(data.delays) == "table" then
        for _, f in ipairs(features) do
            if f.id ~= "farm" and tonumber(data.delays[f.id]) then f.delay = tonumber(data.delays[f.id]) end
        end
    end
    return true
end
loadConfig()

---------------------------------------------------------------- scan (diagnostics)
local function runScan()
    local out, c = {}, 0
    for p in pairs(prompts) do
        if p.Parent and c < 120 then
            c += 1
            out[#out + 1] = ("P | %s | %s | %s"):format(p.ActionText, p.ObjectText, p:GetFullName())
        end
    end
    c = 0
    for _, b in ipairs(pgui:GetDescendants()) do
        if b:IsA("GuiButton") and shown(b) and c < 120 then
            local t = btnText(b):gsub("%s+", " ")
            if #t > 1 then
                c += 1
                out[#out + 1] = ("B | %s | %s"):format(t, b:GetFullName())
            end
        end
    end
    lastScan = 0
    local m = findMeter()
    if m then
        local bar = barOf(m)
        local mk = findMarker(m, bar)
        table.insert(out, 1, ("D | meter=%s | bar=%s | marker=%s | value=%s"):format(
            m:GetFullName(), bar:GetFullName(), mk and mk:GetFullName() or "nil", tostring(readValue(m))))
    else
        table.insert(out, 1, "D | meter=nil")
    end
    for _, d in ipairs(pgui:GetDescendants()) do
        if d:IsA("TextLabel") and shown(d) then
            local t = d.Text:lower()
            if t:find("tap", 1, true) or t:find("throw again", 1, true) or t:match("^%s*%+%d+%s*$") then
                out[#out + 1] = ("T | %s | %s"):format(d.Text, d:GetFullName())
            end
        end
    end
    local text = table.concat(out, "\n")
    print(text)
    if setclipboard then pcall(setclipboard, text) end
    return #out
end

---------------------------------------------------------------- root + toast
local gui = new("ScreenGui", {
    Name = "TAF_Bench", ResetOnSpawn = false, IgnoreGuiInset = true,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 50,
}, nil)
gui.Parent = (gethui and gethui()) or CoreGui

local toastFrame = new("Frame", {
    Size = UDim2.fromOffset(230, 30), AnchorPoint = Vector2.new(0.5, 1),
    Position = UDim2.new(0.5, 0, 1, -14), BackgroundColor3 = C.panel,
    Visible = false, ZIndex = 100,
}, gui)
corner(toastFrame, 8)
stroke(toastFrame, C.accent)
local toastLbl = label(toastFrame, "", 12, C.text, Enum.Font.GothamMedium, Enum.TextXAlignment.Center)
toastLbl.Size = UDim2.fromScale(1, 1)
toastLbl.ZIndex = 101

local toastToken = 0
local function toast(text, color)
    toastToken += 1
    local tok = toastToken
    toastLbl.Text = text
    toastLbl.TextColor3 = color or C.text
    toastFrame.Visible = true
    task.delay(1.8, function()
        if toastToken == tok then toastFrame.Visible = false end
    end)
end

local function copy(text, what)
    if setclipboard then
        pcall(setclipboard, text)
        toast(what .. " copied", C.good)
    else
        toast("clipboard not supported", C.sub)
    end
end

local statusLabels, statusText = {}, "ready"
local function setStatus(t)
    if t == statusText then return end
    statusText = t
    for _, l in ipairs(statusLabels) do l.Text = t end
end

---------------------------------------------------------------- player profile data
local userId, userName, displayName = lp.UserId, lp.Name, lp.DisplayName
local ageDays = lp.AccountAge
local function ageText()
    local y = math.floor(ageDays / 365)
    local m = math.floor((ageDays % 365) / 30)
    local d = (ageDays % 365) % 30
    return ("%dy %dm %dd"):format(y, m, d)
end
local joinedText = os.date("!%d %b %Y", os.time() - ageDays * 86400)
local membership = lp.MembershipType.Name == "None" and "Standard" or lp.MembershipType.Name
local sessionStart = os.clock()

local frames, fps = 0, 0
conns[#conns + 1] = RunService.Heartbeat:Connect(function() frames += 1 end)

local function pingText()
    local ok, v = pcall(function() return StatsService.Network.ServerStatsItem["Data Ping"]:GetValue() end)
    return ok and (math.floor(v) .. " ms") or "-"
end
local function sessionText()
    local s = math.floor(os.clock() - sessionStart)
    return ("%02d:%02d:%02d"):format(math.floor(s / 3600), math.floor(s / 60) % 60, s % 60)
end
local function executorText()
    local ok, name, ver = pcall(function() return identifyexecutor() end)
    if not ok or not name then return "unknown" end
    return ver and (name .. " " .. ver) or name
end

local function loadAvatar(img, ttype, tsize)
    task.spawn(function()
        local ok, content = pcall(function()
            return Players:GetUserThumbnailAsync(userId, ttype, tsize)
        end)
        if ok and content and img.Parent then img.Image = content end
    end)
end

---------------------------------------------------------------- window
local NAME = "Lexxy bunny :3"
local cam = workspace.CurrentCamera
local vp = cam and cam.ViewportSize or Vector2.new(800, 400)
local W = math.clamp(math.floor(vp.X * 0.82), 300, 640)
local H = math.clamp(math.floor(vp.Y * 0.80), 220, 400)
local MINW, MINH = 280, 200
local SW = W < 420 and 108 or 136 -- sidebar gets narrower when the window is small

local main = new("Frame", {
    Size = UDim2.fromOffset(W, H),
    Position = UDim2.fromOffset(math.floor((vp.X - W) / 2), math.floor((vp.Y - H) / 2)),
    BackgroundColor3 = C.bg, BorderSizePixel = 0, ClipsDescendants = true,
}, gui)
corner(main, 12)
stroke(main)

-- keep frames on screen (top-left anchored)
local function placeAt(frame, x, y, w, h, topPad)
    local v = gui.AbsoluteSize
    frame.Position = UDim2.fromOffset(
        math.clamp(x, 0, math.max(0, v.X - w)),
        math.clamp(y, topPad or 0, math.max(topPad or 0, v.Y - h)))
end
local function clampFrame(frame, topPad)
    local s, p = frame.AbsoluteSize, frame.AbsolutePosition
    placeAt(frame, p.X, p.Y, s.X, s.Y, topPad)
end

-- drag from any handle; a short press without moving counts as a tap
local function makeDraggable(handle, target, onTap, topPad)
    local dragging, moved, start, origin, tracked = false, false, nil, nil, nil
    local threshold = onTap and 6 or 2
    handle.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging, moved = true, false
            start, origin = i.Position, target.Position
            tracked = i.UserInputType == Enum.UserInputType.Touch and i or nil
        end
    end)
    conns[#conns + 1] = UIS.InputChanged:Connect(function(i)
        if not dragging then return end
        local mine = (tracked and i == tracked)
            or (not tracked and i.UserInputType == Enum.UserInputType.MouseMovement)
        if not mine then return end
        local d = i.Position - start
        if d.Magnitude > threshold then moved = true end
        if moved then
            target.Position = UDim2.new(origin.X.Scale, origin.X.Offset + d.X, origin.Y.Scale, origin.Y.Offset + d.Y)
        end
    end)
    conns[#conns + 1] = UIS.InputEnded:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
            dragging, tracked = false, nil
            if moved then clampFrame(target, topPad) elseif onTap then onTap() end
        end
    end)
end

-- title bar
local titleBar = new("Frame", {
    Size = UDim2.new(1, 0, 0, 40), BackgroundColor3 = C.panel, BorderSizePixel = 0, Active = true,
}, main)
new("Frame", { Size = UDim2.new(1, 0, 0, 1), Position = UDim2.new(0, 0, 1, -1),
    BackgroundColor3 = C.line, BorderSizePixel = 0 }, titleBar)
local dot = new("Frame", { Size = UDim2.fromOffset(8, 8), Position = UDim2.fromOffset(14, 16),
    BackgroundColor3 = C.accent, BorderSizePixel = 0 }, titleBar)
corner(dot, 4)
local ttl = label(titleBar, NAME, 13, C.text, Enum.Font.GothamBold)
ttl.Position = UDim2.fromOffset(30, 0)
ttl.Size = UDim2.new(1, -78, 1, 0)

local minBtn = new("TextButton", {
    Size = UDim2.fromOffset(32, 26), AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -8, 0.5, 0), BackgroundColor3 = C.card, Text = "-",
    TextColor3 = C.text, Font = Enum.Font.GothamBold, TextSize = 16, AutoButtonColor = true,
}, titleBar)
corner(minBtn, 7)

local body = new("Frame", {
    Position = UDim2.fromOffset(0, 40), Size = UDim2.new(1, 0, 1, -40), BackgroundTransparency = 1,
}, main)

local sidebar = new("Frame", {
    Size = UDim2.new(0, SW, 1, -22), BackgroundColor3 = C.panel, BorderSizePixel = 0, Active = true,
}, body)
new("Frame", { Size = UDim2.new(0, 1, 1, 0), Position = UDim2.new(1, -1, 0, 0),
    BackgroundColor3 = C.line, BorderSizePixel = 0 }, sidebar)

local content = new("Frame", {
    Position = UDim2.fromOffset(SW, 0), Size = UDim2.new(1, -SW, 1, -22), BackgroundTransparency = 1,
}, body)

local statusBar = new("Frame", {
    Position = UDim2.new(0, 0, 1, -22), Size = UDim2.new(1, 0, 0, 22),
    BackgroundColor3 = C.panel, BorderSizePixel = 0, Active = true,
}, body)
new("Frame", { Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = C.line, BorderSizePixel = 0 }, statusBar)
local sbl = label(statusBar, statusText, 10, C.sub)
sbl.Position = UDim2.fromOffset(12, 1)
sbl.Size = UDim2.new(1, -150, 1, -1)
statusLabels[#statusLabels + 1] = sbl
local hint = label(statusBar, "RightShift: cube", 10, C.sub, Enum.Font.Gotham, Enum.TextXAlignment.Right)
hint.Position = UDim2.new(1, -134, 0, 1)
hint.Size = UDim2.fromOffset(104, 21)

local function applyLayout()
    SW = W < 420 and 108 or 136
    main.Size = UDim2.fromOffset(W, H)
    sidebar.Size = UDim2.new(0, SW, 1, -22)
    content.Position = UDim2.fromOffset(SW, 0)
    content.Size = UDim2.new(1, -SW, 1, -22)
end

-- resize grips: corner = width + height, right edge = width only
local function makeResizer(handle, dw, dh)
    local active, start, w0, h0, tracked = false, nil, 0, 0, nil
    handle.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            active, start, w0, h0 = true, i.Position, W, H
            tracked = i.UserInputType == Enum.UserInputType.Touch and i or nil
        end
    end)
    conns[#conns + 1] = UIS.InputChanged:Connect(function(i)
        if not active then return end
        local mine = (tracked and i == tracked)
            or (not tracked and i.UserInputType == Enum.UserInputType.MouseMovement)
        if not mine then return end
        local d = i.Position - start
        local v, p = gui.AbsoluteSize, main.AbsolutePosition
        W = math.clamp(w0 + d.X * dw, MINW, math.max(MINW, v.X - p.X))
        H = math.clamp(h0 + d.Y * dh, MINH, math.max(MINH, v.Y - p.Y))
        applyLayout()
    end)
    conns[#conns + 1] = UIS.InputEnded:Connect(function(i)
        if active and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
            active, tracked = false, nil
        end
    end)
end

local gripCorner = new("Frame", {
    Size = UDim2.fromOffset(26, 26), AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, 0, 1, 0),
    BackgroundTransparency = 1, Active = true, ZIndex = 10,
}, main)
for _, p in ipairs({ { 17, 17 }, { 10, 17 }, { 17, 10 } }) do
    local d = new("Frame", { Size = UDim2.fromOffset(3, 3), Position = UDim2.fromOffset(p[1], p[2]),
        BackgroundColor3 = C.sub, BorderSizePixel = 0, ZIndex = 11 }, gripCorner)
    corner(d, 2)
end
local gripEdge = new("Frame", {
    Size = UDim2.new(0, 12, 1, -100), Position = UDim2.new(1, -12, 0, 50),
    BackgroundTransparency = 1, Active = true, ZIndex = 10,
}, main)
local edgePill = new("Frame", {
    Size = UDim2.fromOffset(3, 30), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0),
    BackgroundColor3 = C.line, BorderSizePixel = 0, ZIndex = 11,
}, gripEdge)
corner(edgePill, 2)
makeResizer(gripCorner, 1, 1)
makeResizer(gripEdge, 1, 0)

-- drag from the title bar, the sidebar background and the status bar
makeDraggable(titleBar, main)
makeDraggable(sidebar, main)
makeDraggable(statusBar, main)

---------------------------------------------------------------- bunny cube (collapsed state)
local cube = new("Frame", {
    Size = UDim2.fromOffset(46, 46), Position = UDim2.fromOffset(12, math.floor(vp.Y / 2) - 23),
    BackgroundColor3 = C.panel, BorderSizePixel = 0, Visible = false, Active = true, ZIndex = 30,
}, gui)
corner(cube, 10)
stroke(cube, C.accent, 1.5)
for _, x in ipairs({ 9, 28 }) do -- two little ears
    local ear = new("Frame", { Size = UDim2.fromOffset(9, 14), Position = UDim2.fromOffset(x, -9),
        BackgroundColor3 = C.accent, BorderSizePixel = 0 }, cube)
    corner(ear, 5)
end
local face = label(cube, ":3", 18, C.accent, Enum.Font.GothamBold, Enum.TextXAlignment.Center)
face.Size = UDim2.fromScale(1, 1)
face.ZIndex = 31

local function collapse()
    local p = main.AbsolutePosition
    main.Visible = false
    placeAt(cube, p.X, p.Y + 10, 46, 46, 10)
    cube.Visible = true
end
local function expand()
    local p = cube.AbsolutePosition
    cube.Visible = false
    placeAt(main, p.X, p.Y, W, H)
    main.Visible = true
end

makeDraggable(cube, cube, expand, 10) -- drag to move, tap to open
minBtn.Activated:Connect(collapse)
conns[#conns + 1] = UIS.InputBegan:Connect(function(i, gp)
    if not gp and i.KeyCode == Enum.KeyCode.RightShift then
        if main.Visible then collapse() else expand() end
    end
end)

---------------------------------------------------------------- pages + components
local pages, navBtns, switchSync, liveRows = {}, {}, {}, {}

local function newPage(name)
    local sf = new("ScrollingFrame", {
        Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0,
        ScrollBarThickness = 3, ScrollBarImageColor3 = C.line, CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
    }, content)
    new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, sf)
    new("UIPadding", {
        PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10),
        PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 12),
    }, sf)
    local pg = { frame = sf, n = 0 }
    pages[name] = pg
    return pg
end

local function addRow(pg, h)
    pg.n += 1
    local row = new("Frame", {
        Size = UDim2.new(1, 0, 0, h), BackgroundColor3 = C.card, LayoutOrder = pg.n,
    }, pg.frame)
    corner(row, 8)
    stroke(row)
    return row
end

local function header(pg, text)
    pg.n += 1
    local l = label(pg.frame, string.upper(text), 10, C.sub, Enum.Font.GothamBold)
    l.Size = UDim2.new(1, 0, 0, 16)
    l.LayoutOrder = pg.n
end

local function nameDesc(row, name, desc)
    local n = label(row, name, 12, C.text, Enum.Font.GothamMedium)
    n.Position = UDim2.fromOffset(12, 7)
    n.Size = UDim2.new(1, -96, 0, 16)
    local d = label(row, desc, 10, C.sub)
    d.Position = UDim2.fromOffset(12, 24)
    d.Size = UDim2.new(1, -96, 0, 14)
end

local function toggle(pg, id, name, desc)
    local row = addRow(pg, 46)
    nameDesc(row, name, desc)
    local track = new("Frame", {
        Size = UDim2.fromOffset(40, 22), AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -12, 0.5, 0), BackgroundColor3 = C.off,
    }, row)
    corner(track, 11)
    local knob = new("Frame", {
        Size = UDim2.fromOffset(16, 16), Position = UDim2.fromOffset(3, 3), BackgroundColor3 = C.text,
    }, track)
    corner(knob, 8)
    local function render(v)
        tween(track, 0.15, { BackgroundColor3 = v and C.accent or C.off })
        tween(knob, 0.15, { Position = v and UDim2.fromOffset(21, 3) or UDim2.fromOffset(3, 3) })
    end
    switchSync[id] = render
    local hit = new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, row)
    hit.Activated:Connect(function()
        enabled[id] = not enabled[id]
        render(enabled[id])
        toast(name .. (enabled[id] and " on" or " off"), enabled[id] and C.good or C.sub)
        if not enabled[id] then setStatus(name .. " off") end
    end)
end

local function slider(pg, name, desc, min, max, step, get, set, fmt)
    local row = addRow(pg, 58)
    local n = label(row, name, 12, C.text, Enum.Font.GothamMedium)
    n.Position = UDim2.fromOffset(12, 6)
    n.Size = UDim2.new(1, -90, 0, 16)
    local val = label(row, "", 12, C.accent, Enum.Font.GothamBold, Enum.TextXAlignment.Right)
    val.Position = UDim2.new(1, -72, 0, 6)
    val.Size = UDim2.fromOffset(60, 16)
    local track = new("Frame", {
        Position = UDim2.new(0, 12, 0, 34), Size = UDim2.new(1, -24, 0, 6), BackgroundColor3 = C.off,
    }, row)
    corner(track, 3)
    local fill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = C.accent }, track)
    corner(fill, 3)
    local knob = new("Frame", {
        Size = UDim2.fromOffset(14, 14), AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0, 0.5), BackgroundColor3 = C.text,
    }, track)
    corner(knob, 7)
    local d = label(row, desc, 9, C.sub)
    d.Position = UDim2.fromOffset(12, 43)
    d.Size = UDim2.new(1, -24, 0, 12)

    local function render()
        local v = get()
        local a = math.clamp((v - min) / (max - min), 0, 1)
        fill.Size = UDim2.fromScale(a, 1)
        knob.Position = UDim2.fromScale(a, 0.5)
        val.Text = (fmt or "%s"):format(v)
    end
    local dragging = false
    local function setFrom(x)
        local a = math.clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
        local v = math.floor((min + a * (max - min)) / step + 0.5) * step
        set(math.clamp(v, min, max))
        render()
    end
    local hit = new("TextButton", {
        Position = UDim2.new(0, 0, 0, 24), Size = UDim2.new(1, 0, 0, 30),
        BackgroundTransparency = 1, Text = "",
    }, row)
    hit.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            pg.frame.ScrollingEnabled = false -- keep the page from scrolling while dragging
            setFrom(i.Position.X)
        end
    end)
    conns[#conns + 1] = UIS.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            setFrom(i.Position.X)
        end
    end)
    conns[#conns + 1] = UIS.InputEnded:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
            dragging = false
            pg.frame.ScrollingEnabled = true
        end
    end)
    render()
end

local function buttonRow(pg, name, desc, btnText2, cb)
    local row = addRow(pg, 46)
    nameDesc(row, name, desc)
    local b = new("TextButton", {
        Size = UDim2.fromOffset(72, 26), AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -12, 0.5, 0), BackgroundColor3 = C.accent, Text = btnText2,
        TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 11, AutoButtonColor = true,
    }, row)
    corner(b, 6)
    b.Activated:Connect(cb)
end

local function infoRow(pg, key, getter)
    local row = addRow(pg, 28)
    local k = label(row, key, 11, C.sub)
    k.Position = UDim2.fromOffset(12, 0)
    k.Size = UDim2.new(0.4, 0, 1, 0)
    local v = label(row, "", 11, C.text, Enum.Font.GothamMedium, Enum.TextXAlignment.Right)
    v.Position = UDim2.new(0.4, 0, 0, 0)
    v.Size = UDim2.new(0.6, -12, 1, 0)
    local ok, s = pcall(getter)
    v.Text = ok and tostring(s) or "-"
    liveRows[#liveRows + 1] = { lbl = v, get = getter }
end

local byId = {}
for _, f in ipairs(features) do byId[f.id] = f end

---------------------------------------------------------------- page: Farm
do
    local pg = newPage("Farm")
    header(pg, "Automation")
    toggle(pg, "farm", "Auto Farm", "Perfect x20 tap, then Throw Again, on loop")

    local live = addRow(pg, 36)
    local ld = new("Frame", { Size = UDim2.fromOffset(8, 8), Position = UDim2.fromOffset(12, 14),
        BackgroundColor3 = C.good, BorderSizePixel = 0 }, live)
    corner(ld, 4)
    local ll = label(live, statusText, 11, C.text, Enum.Font.GothamMedium)
    ll.Position = UDim2.fromOffset(28, 0)
    ll.Size = UDim2.new(1, -40, 1, 0)
    statusLabels[#statusLabels + 1] = ll

    header(pg, "Tap tuning")
    slider(pg, "Tap lead", "Fires slightly early to cancel input delay", 0, 0.15, 0.005,
        function() return LATENCY end, function(v) LATENCY = v end, "%.3f s")
    slider(pg, "Perfect threshold", "Minimum +N before the tap fires (20 = x20)", 14, 20, 1,
        function() return PERFECT_VALUE end, function(v) PERFECT_VALUE = v end, "+%d")
    slider(pg, "Marker zone", "How close to the top tip counts as perfect", 0.02, 0.2, 0.01,
        function() return PERFECT_REL end, function(v) PERFECT_REL = v end, "%.2f")
end

---------------------------------------------------------------- page: Upgrades
do
    local pg = newPage("Upgrades")
    header(pg, "Auto actions")
    toggle(pg, "equip", "Equip Best", "Equips your strongest monsters")
    slider(pg, "Equip interval", "Seconds between equip checks", 1, 15, 0.5,
        function() return byId.equip.delay end, function(v) byId.equip.delay = v end, "%.1f s")
    toggle(pg, "plot", "Upgrade Plot", "Triggers plot upgrade prompts")
    slider(pg, "Plot interval", "Seconds between attempts", 0.5, 8, 0.5,
        function() return byId.plot.delay end, function(v) byId.plot.delay = v end, "%.1f s")
    toggle(pg, "utrain", "Upgrade Training", "Triggers training upgrade prompts")
    slider(pg, "Training interval", "Seconds between attempts", 0.5, 8, 0.5,
        function() return byId.utrain.delay end, function(v) byId.utrain.delay = v end, "%.1f s")
end

---------------------------------------------------------------- page: Profile
do
    local pg = newPage("Profile")
    pg.n += 1
    local card = new("Frame", {
        Size = UDim2.new(1, 0, 0, 112), BackgroundColor3 = C.card, LayoutOrder = pg.n,
    }, pg.frame)
    corner(card, 10)
    stroke(card)
    local big = new("ImageLabel", {
        Size = UDim2.fromOffset(88, 88), Position = UDim2.fromOffset(12, 12),
        BackgroundColor3 = C.off, BorderSizePixel = 0, Image = "",
    }, card)
    corner(big, 10)
    loadAvatar(big, Enum.ThumbnailType.AvatarBust, Enum.ThumbnailSize.Size352x352)

    local dn = label(card, displayName, 16, C.text, Enum.Font.GothamBold)
    dn.Position = UDim2.fromOffset(112, 16)
    dn.Size = UDim2.new(1, -124, 0, 22)
    local un = label(card, "@" .. userName, 12, C.sub)
    un.Position = UDim2.fromOffset(112, 40)
    un.Size = UDim2.new(1, -124, 0, 16)
    local idl = label(card, "ID " .. userId, 10, C.accent, Enum.Font.GothamBold)
    idl.Position = UDim2.fromOffset(112, 62)
    idl.Size = UDim2.new(1, -124, 0, 14)
    local ml = label(card, membership .. "  |  " .. ageText(), 10, C.sub)
    ml.Position = UDim2.fromOffset(112, 78)
    ml.Size = UDim2.new(1, -124, 0, 14)

    header(pg, "Account")
    infoRow(pg, "Display name", function() return displayName end)
    infoRow(pg, "Username", function() return "@" .. userName end)
    infoRow(pg, "User ID", function() return userId end)
    infoRow(pg, "Account age", ageText)
    infoRow(pg, "Joined", function() return joinedText end)
    infoRow(pg, "Membership", function() return membership end)

    local ls = lp:FindFirstChild("leaderstats")
    if ls then
        header(pg, "Game stats")
        for _, v in ipairs(ls:GetChildren()) do
            if v:IsA("ValueBase") then
                infoRow(pg, v.Name, function() return v.Value end)
            end
        end
    end

    header(pg, "Server")
    infoRow(pg, "Players", function() return #Players:GetPlayers() .. "/" .. Players.MaxPlayers end)
    infoRow(pg, "Place ID", function() return game.PlaceId end)
    infoRow(pg, "Job ID", function() return game.JobId:sub(1, 8) .. "..." end)

    header(pg, "Quick copy")
    buttonRow(pg, "User ID", "Copies your numeric Roblox ID", "Copy", function()
        copy(tostring(userId), "User ID")
    end)
    buttonRow(pg, "Profile link", "Copies your public profile URL", "Copy", function()
        copy("https://www.roblox.com/users/" .. userId .. "/profile", "Profile link")
    end)
    buttonRow(pg, "Server Job ID", "Copies the full server ID", "Copy", function()
        copy(game.JobId, "Job ID")
    end)
end

---------------------------------------------------------------- page: System
do
    local pg = newPage("System")
    header(pg, "Performance")
    infoRow(pg, "FPS", function() return fps end)
    infoRow(pg, "Ping", pingText)
    infoRow(pg, "Session", sessionText)
    infoRow(pg, "Executor", executorText)
    infoRow(pg, "Script", function() return "v" .. VERSION end)

    header(pg, "Tools")
    buttonRow(pg, "Scan", "Copies visible prompts/buttons for debugging", "Run", function()
        local n = runScan()
        toast("scan: " .. n .. " lines", C.good)
        setStatus("scan: " .. n .. " lines (clipboard)")
    end)
    buttonRow(pg, "Save settings", "Stores tuning to " .. CONFIG_FILE, "Save", function()
        if saveConfig() then toast("settings saved", C.good) else toast("save not supported", C.sub) end
    end)
    buttonRow(pg, "Unload", "Stops everything and removes the menu", "Unload", function()
        getgenv().TAF_LOADED()
    end)
end

---------------------------------------------------------------- sidebar: profile card + nav
local profileCard = new("TextButton", {
    Position = UDim2.fromOffset(8, 6), Size = UDim2.new(1, -16, 0, 44),
    BackgroundColor3 = C.card, Text = "", AutoButtonColor = true,
}, sidebar)
corner(profileCard, 8)
stroke(profileCard)
local mini = new("ImageLabel", {
    Size = UDim2.fromOffset(32, 32), Position = UDim2.fromOffset(6, 6),
    BackgroundColor3 = C.off, BorderSizePixel = 0, Image = "",
}, profileCard)
corner(mini, 16)
loadAvatar(mini, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size150x150)
local pn = label(profileCard, displayName, 11, C.text, Enum.Font.GothamBold)
pn.Position = UDim2.fromOffset(44, 7)
pn.Size = UDim2.new(1, -50, 0, 14)
local pu = label(profileCard, "@" .. userName, 9, C.sub)
pu.Position = UDim2.fromOffset(44, 22)
pu.Size = UDim2.new(1, -50, 0, 14)

local function showPage(name)
    for n, pg in pairs(pages) do pg.frame.Visible = (n == name) end
    for n, b in pairs(navBtns) do
        local on = n == name
        tween(b.btn, 0.12, { BackgroundTransparency = on and 0 or 1 })
        b.btn.TextColor3 = on and C.text or C.sub
        b.bar.Visible = on
    end
end

local navList = new("Frame", {
    Position = UDim2.fromOffset(8, 58), Size = UDim2.new(1, -16, 1, -64), BackgroundTransparency = 1,
}, sidebar)
new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }, navList)
for i, name in ipairs({ "Farm", "Upgrades", "Profile", "System" }) do
    local b = new("TextButton", {
        Size = UDim2.new(1, 0, 0, 28), BackgroundColor3 = C.card, BackgroundTransparency = 1,
        Text = "   " .. name, TextColor3 = C.sub, Font = Enum.Font.GothamMedium, TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left, AutoButtonColor = false, LayoutOrder = i,
    }, navList)
    corner(b, 6)
    local bar = new("Frame", {
        Size = UDim2.fromOffset(3, 14), Position = UDim2.new(0, 3, 0.5, -7),
        BackgroundColor3 = C.accent, Visible = false, BorderSizePixel = 0,
    }, b)
    corner(bar, 2)
    navBtns[name] = { btn = b, bar = bar }
    b.Activated:Connect(function() showPage(name) end)
end
profileCard.Activated:Connect(function() showPage("Profile") end)
showPage("Farm")

---------------------------------------------------------------- live refresh (1 Hz, only while visible)
task.spawn(function()
    while alive do
        fps, frames = frames, 0
        if main.Visible then
            for _, r in ipairs(liveRows) do
                local ok, v = pcall(r.get)
                local s = ok and tostring(v) or "-"
                if r.lbl.Text ~= s then r.lbl.Text = s end
            end
        end
        task.wait(1)
    end
end)

---------------------------------------------------------------- feature loops
for _, f in ipairs(features) do
    task.spawn(function()
        while alive do
            if enabled[f.id] then
                local ok, n = pcall(f.run)
                if ok then
                    if n then
                        setStatus(f.name .. ": " .. (n > 0 and (n .. " hit") or "idle, nothing on screen"))
                    end
                    if dbg.text then
                        setStatus(dbg.text)
                        dbg.text = nil
                    end
                else
                    setStatus(f.name .. ": error")
                    warn("[TAF] " .. f.id .. " " .. tostring(n))
                end
            end
            task.wait(f.wait and f.wait() or f.delay)
        end
    end)
end

getgenv().TAF_LOADED = function()
    alive = false
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    pcall(function() gui:Destroy() end)
end

toast(NAME .. " v" .. VERSION .. " | " .. displayName, C.good)
