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
local gui = Instance.new("ScreenGui")
gui.Name = "TAF_Bench"
gui.ResetOnSpawn = false
gui.Parent = (gethui and gethui()) or CoreGui

local FULL_H = 32 + #features * 40 + 40
local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(250, FULL_H)
main.Position = UDim2.new(0.5, -125, 0.25, 0)
main.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
main.BorderSizePixel = 0
main.Parent = gui
Instance.new("UICorner", main).CornerRadius = UDim.new(0, 8)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -40, 0, 32)
title.Position = UDim2.fromOffset(10, 0)
title.BackgroundTransparency = 1
title.Text = "Throw a Friend"
title.Font = Enum.Font.GothamBold
title.TextSize = 14
title.TextXAlignment = Enum.TextXAlignment.Left
title.TextColor3 = Color3.new(1, 1, 1)
title.Parent = main

local function mkBtn(parent, text, x, y, w, h)
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(w, h)
    b.Position = UDim2.fromOffset(x, y)
    b.BackgroundColor3 = Color3.fromRGB(40, 40, 46)
    b.Text = text
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Font = Enum.Font.GothamMedium
    b.TextSize = 12
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
    b.Parent = parent
    return b
end

local minBtn = mkBtn(main, "-", 216, 4, 28, 24)
local body = Instance.new("Frame")
body.Size = UDim2.new(1, 0, 1, -32)
body.Position = UDim2.fromOffset(0, 32)
body.BackgroundTransparency = 1
body.Parent = main

minBtn.MouseButton1Click:Connect(function()
    body.Visible = not body.Visible
    main.Size = UDim2.fromOffset(250, body.Visible and FULL_H or 32)
end)

do -- drag (mouse + touch)
    local dragging, start, origin
    title.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging, start, origin = true, i.Position, main.Position
        end
    end)
    conns[#conns + 1] = UIS.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - start
            main.Position = UDim2.new(origin.X.Scale, origin.X.Offset + d.X, origin.Y.Scale, origin.Y.Offset + d.Y)
        end
    end)
    conns[#conns + 1] = UIS.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)
end

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -86, 0, 28)
status.Position = UDim2.new(0, 76, 1, -34)
status.BackgroundTransparency = 1
status.Text = "ready"
status.Font = Enum.Font.Gotham
status.TextSize = 11
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextColor3 = Color3.fromRGB(150, 150, 160)
status.Parent = body

local enabled = {}
for i, f in ipairs(features) do
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, -20, 0, 36)
    row.Position = UDim2.fromOffset(10, (i - 1) * 40)
    row.BackgroundColor3 = Color3.fromRGB(26, 26, 32)
    row.BorderSizePixel = 0
    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 6)
    row.Parent = body

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.fromOffset(130, 36)
    lbl.Position = UDim2.fromOffset(10, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = f.name
    lbl.Font = Enum.Font.Gotham
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.TextColor3 = Color3.new(1, 1, 1)
    lbl.Parent = row

    local tg = mkBtn(row, "OFF", 160, 5, 60, 26)
    tg.MouseButton1Click:Connect(function()
        enabled[f.id] = not enabled[f.id]
        tg.Text = enabled[f.id] and "ON" or "OFF"
        tg.BackgroundColor3 = enabled[f.id] and Color3.fromRGB(46, 160, 90) or Color3.fromRGB(40, 40, 46)
        if not enabled[f.id] then status.Text = f.name .. " off" end
    end)

    task.spawn(function()
        while alive do
            if enabled[f.id] then
                local ok, n = pcall(f.run)
                if ok then
                    if n then
                        status.Text = f.name .. ": " .. (n > 0 and (n .. " hit") or "idle, nothing on screen")
                    end
                    if dbg.text then
                        status.Text = dbg.text
                        dbg.text = nil
                    end
                else
                    status.Text = f.name .. ": error"
                    warn("[TAF] " .. f.id .. " " .. tostring(n))
                end
            end
            task.wait(f.wait and f.wait() or f.delay)
        end
    end)
end

---------------------------------------------------------------- scan
local scanBtn = mkBtn(body, "Scan", 10, #features * 40 + 2, 60, 26)
scanBtn.MouseButton1Click:Connect(function()
    local out = {}
    local c = 0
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
    status.Text = "scan: " .. #out .. " lines (clipboard)"
end)

getgenv().TAF_LOADED = function()
    alive = false
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    pcall(function() gui:Destroy() end)
end
