--[[
  lexxy miaw :3  -  [W2] Throw a Friend for Monsters helper

  UI: rebuilt from frames of the video you sent (dark portrait window, title +
  subtitle, two small header buttons, toggle rows whose label ends in ON/OFF,
  thin red border + red scrollbar line + red resize corner, minimize -> small
  pill at top center). The glyph on the second header button was too blurry to
  read; it is used here as close/unload (ASSUMPTION).

  ASSUMPTIONS (unverified in-game, nothing here came from a dump):
  - A monster is any non-player Model with a living Humanoid in Workspace.
  - Attacking / training works by clicking the equipped Tool (Tool:Activate()).
  Use SCAN MONSTERS and LOG REMOTES, then send me the output so the real
  values can replace these guesses.
]]

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local LP = Players.LocalPlayer

-- ADVANCED, optional, all UNSET (nil). Leave nil unless you know the real values.
local OVERRIDE = {
    MonsterContainer = nil,   -- string path, e.g. "Workspace.SomeFolder"
    AttackRemote = nil,       -- string path to a RemoteEvent
    AttackArgs = nil,         -- function(monsterModel) -> table
    TrainRemote = nil,        -- string path to a RemoteEvent
    TrainArgs = nil,          -- function() -> table
}

local TITLE = "LEXXY MIAW :3"
local SUBTITLE = "Throw a Friend for Monsters"

local STANDOFF = 4            -- studs, uncalibrated
local ATTACK_INTERVAL = 0.15  -- seconds, uncalibrated
local TRAIN_INTERVAL = 0.2    -- seconds, uncalibrated
local KILL_TIMEOUT = 12       -- seconds per monster
local RESCAN_INTERVAL = 3     -- seconds between monster rescans

local State = { farm = false, train = false, logRemotes = false }
local alive = true
local conns = {}
local function track(c) conns[#conns + 1] = c return c end

-- ============================ OUTPUT ============================
local subLabel
local statusToken = 0
local function status(msg)
    print("[lexxy miaw] " .. tostring(msg))
    if subLabel then
        statusToken += 1
        local mine = statusToken
        subLabel.Text = string.sub(tostring(msg), 1, 40)
        task.delay(3, function()
            if alive and statusToken == mine and subLabel then subLabel.Text = SUBTITLE end
        end)
    end
end

local function copyOut(text)
    if setclipboard then return (pcall(setclipboard, text)) end
    return false
end

-- ============================ UTIL ============================
local function finite(v)
    local lim = 1e6
    return v.X == v.X and v.Y == v.Y and v.Z == v.Z
        and math.abs(v.X) < lim and math.abs(v.Y) < lim and math.abs(v.Z) < lim
end

local function resolvePath(path)
    if type(path) ~= "string" or path == "" then return nil end
    local node
    for i, seg in ipairs(string.split(path, ".")) do
        if i == 1 then
            local ok, svc = pcall(game.GetService, game, seg)
            node = (ok and svc) or game:FindFirstChild(seg)
        else
            node = node and node:FindFirstChild(seg)
        end
        if not node then return nil end
    end
    return node
end

local function pathOf(inst)
    local parts, n = {}, inst
    while n and n ~= game do
        table.insert(parts, 1, n.Name)
        n = n.Parent
    end
    return table.concat(parts, ".")
end

local function rootOf(model)
    return model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
        or model:FindFirstChildWhichIsA("BasePart")
end

-- ============================ GAME LOGIC ============================
local function monsterAlive(model)
    if not (model and model.Parent) then return false end
    local hum = model:FindFirstChildOfClass("Humanoid")
    return hum ~= nil and hum.Health > 0
end

local function playerCharacters()
    local set = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character then set[p.Character] = true end
    end
    return set
end

local cache, cacheTime = {}, -math.huge
local function monsters()
    if os.clock() - cacheTime < RESCAN_INTERVAL then return cache end
    cacheTime = os.clock()
    local list, chars = {}, playerCharacters()
    local container = resolvePath(OVERRIDE.MonsterContainer)
    if container then
        for _, m in ipairs(container:GetChildren()) do
            if m:IsA("Model") and not chars[m] and monsterAlive(m) then
                local r = rootOf(m)
                if r then list[#list + 1] = { model = m, root = r } end
            end
        end
    else
        local n = 0
        for _, inst in ipairs(workspace:GetDescendants()) do
            n += 1
            if n > 60000 then break end
            if inst:IsA("Humanoid") and inst.Health > 0 then
                local m = inst.Parent
                if m and m:IsA("Model") and not chars[m] then
                    local r = rootOf(m)
                    if r then list[#list + 1] = { model = m, root = r } end
                end
            end
        end
    end
    cache = list
    return list
end

local function pickTarget(fromPos)
    local best, bestDist
    for _, t in ipairs(monsters()) do
        if monsterAlive(t.model) and t.root.Parent and finite(t.root.Position) then
            local d = (t.root.Position - fromPos).Magnitude
            if not bestDist or d < bestDist then best, bestDist = t, d end
        end
    end
    return best
end

local function fireRemote(path, args)
    local r = resolvePath(path)
    if not (r and r:IsA("RemoteEvent")) then return false end
    return (pcall(function() r:FireServer(table.unpack(args)) end))
end

local function activateTool()
    local char = LP.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not hum then return false end
    local tool = char:FindFirstChildOfClass("Tool")
    if not tool then
        local bp = LP:FindFirstChildOfClass("Backpack")
        tool = bp and bp:FindFirstChildOfClass("Tool")
        if tool then hum:EquipTool(tool) end
    end
    if tool then tool:Activate() return true end
    return false
end

local function attackOnce(monster)
    if OVERRIDE.AttackRemote and type(OVERRIDE.AttackArgs) == "function" then
        return fireRemote(OVERRIDE.AttackRemote, OVERRIDE.AttackArgs(monster))
    end
    return activateTool()
end

local function farmLoop()
    local lastIdle = 0
    while alive and State.farm do
        local char = LP.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        local myRoot = char and char:FindFirstChild("HumanoidRootPart")
        if not (hum and hum.Health > 0 and myRoot) then
            task.wait(0.5)
        else
            local target = pickTarget(myRoot.Position)
            if not target then
                if os.clock() - lastIdle > 8 then
                    lastIdle = os.clock()
                    status("farm: no monster found")
                end
                task.wait(0.5)
            else
                local t0 = os.clock()
                while alive and State.farm and os.clock() - t0 < KILL_TIMEOUT
                    and monsterAlive(target.model) and target.root.Parent do
                    myRoot = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
                    if not myRoot then break end
                    local pos = target.root.Position
                    if not finite(pos) then break end
                    myRoot.CFrame = CFrame.lookAt(pos + Vector3.new(0, 0, STANDOFF), pos)
                    myRoot.AssemblyLinearVelocity = Vector3.zero
                    attackOnce(target.model)
                    task.wait(ATTACK_INTERVAL)
                end
            end
        end
    end
end

local function trainLoop()
    while alive and State.train do
        if OVERRIDE.TrainRemote and type(OVERRIDE.TrainArgs) == "function" then
            fireRemote(OVERRIDE.TrainRemote, OVERRIDE.TrainArgs())
        else
            activateTool()
        end
        task.wait(TRAIN_INTERVAL)
    end
end

-- ============================ DEV TOOLS ============================
local remoteLog = {}
local hooked = false
local function fmtArg(v)
    local t = typeof(v)
    if t == "string" then return '"' .. string.sub(v, 1, 30) .. '"' end
    if t == "Instance" then return v.Name .. ":" .. v.ClassName end
    return string.sub(tostring(v), 1, 30)
end

local function installLogger()
    if hooked then return true end
    if not (hookmetamethod and getnamecallmethod) then return false end
    local old
    local busy = false
    local function handler(self, ...)
        local method = getnamecallmethod()
        if State.logRemotes and not busy and (method == "FireServer" or method == "InvokeServer")
            and not (checkcaller and checkcaller()) then
            busy = true
            local args = table.pack(...)
            local ok, line = pcall(function()
                local parts = {}
                for i = 1, math.min(args.n, 6) do parts[i] = fmtArg(args[i]) end
                return method .. " " .. pathOf(self) .. " (" .. table.concat(parts, ", ") .. ")"
            end)
            busy = false
            if ok then
                task.defer(function()
                    remoteLog[#remoteLog + 1] = line
                    if #remoteLog > 300 then table.remove(remoteLog, 1) end
                    print("[lexxy miaw] " .. line)
                end)
            end
        end
        if setnamecallmethod then setnamecallmethod(method) end
        return old(self, ...)
    end
    local ok = pcall(function()
        old = hookmetamethod(game, "__namecall", newcclosure and newcclosure(handler) or handler)
    end)
    hooked = ok and old ~= nil
    return hooked
end

local function scanMonsters()
    local counts, n, chars = {}, 0, playerCharacters()
    for _, inst in ipairs(workspace:GetDescendants()) do
        n += 1
        if n > 60000 then break end
        if inst:IsA("Humanoid") then
            local m = inst.Parent
            if m and m:IsA("Model") and not chars[m] and m.Parent then
                local key = pathOf(m.Parent)
                counts[key] = (counts[key] or 0) + 1
            end
        end
    end
    local list = {}
    for k, v in pairs(counts) do list[#list + 1] = { k, v } end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    if #list == 0 then status("scan: nothing found") return end
    local lines = { "PlaceId=" .. tostring(game.PlaceId) .. " GameId=" .. tostring(game.GameId) }
    for i = 1, math.min(#list, 8) do lines[#lines + 1] = list[i][1] .. "  x" .. list[i][2] end
    local text = table.concat(lines, "\n")
    print("[lexxy miaw] scan:\n" .. text)
    status(copyOut(text) and "scan: copied to clipboard" or "scan: see console output")
end

-- ============================ UI ============================
local C = {
    body = Color3.fromRGB(17, 17, 22),
    line = Color3.fromRGB(32, 32, 40),
    btn = Color3.fromRGB(34, 34, 42),
    offTrack = Color3.fromRGB(46, 46, 54),
    onTrack = Color3.fromRGB(46, 140, 98),
    text = Color3.fromRGB(245, 245, 248),
    dim = Color3.fromRGB(125, 125, 138),
    red = Color3.fromRGB(150, 30, 42),
    redBright = Color3.fromRGB(195, 42, 54),
}

local function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    if parent then o.Parent = parent end
    return o
end
local function corner(o, r) new("UICorner", { CornerRadius = UDim.new(0, r) }, o) end

local gui = new("ScreenGui", { Name = "LexxyMiaw", ResetOnSpawn = false, IgnoreGuiInset = true,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 999 })
pcall(function() gui.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
if not gui.Parent then gui.Parent = LP:WaitForChild("PlayerGui") end

local W, H = 240, 270
local MIN_W, MAX_W, MIN_H, MAX_H = 200, 340, 150, 420
local HEADER_H = 48

local win = new("Frame", { Size = UDim2.fromOffset(W, H), Position = UDim2.new(0.5, -W / 2, 0.5, -H / 2),
    BackgroundColor3 = C.body, BorderSizePixel = 0, ClipsDescendants = true }, gui)
corner(win, 10)
new("UIStroke", { Color = C.red, Thickness = 1, Transparency = 0.15 }, win)

-- header
local header = new("Frame", { Size = UDim2.new(1, 0, 0, HEADER_H), BackgroundTransparency = 1 }, win)
new("TextLabel", { Size = UDim2.new(1, -90, 0, 16), Position = UDim2.fromOffset(14, 8), BackgroundTransparency = 1,
    Text = TITLE, Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = C.text,
    TextXAlignment = Enum.TextXAlignment.Left }, header)
subLabel = new("TextLabel", { Size = UDim2.new(1, -90, 0, 12), Position = UDim2.fromOffset(14, 26),
    BackgroundTransparency = 1, Text = SUBTITLE, Font = Enum.Font.GothamMedium, TextSize = 9,
    TextColor3 = C.dim, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd }, header)
new("Frame", { Size = UDim2.new(1, 0, 0, 1), Position = UDim2.new(0, 0, 1, -1), BackgroundColor3 = C.line,
    BorderSizePixel = 0 }, header)

local function headerButton(text, xFromRight, cb)
    local b = new("TextButton", { Size = UDim2.fromOffset(26, 26), Position = UDim2.new(1, xFromRight, 0, 11),
        BackgroundColor3 = C.btn, Text = text, Font = Enum.Font.GothamBold, TextSize = 12,
        TextColor3 = C.text, AutoButtonColor = true }, header)
    corner(b, 6)
    track(b.MouseButton1Click:Connect(cb))
end

-- drag by header (mouse + touch)
do
    local dragging, startPos, startInput
    track(header.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging, startPos, startInput = true, win.Position, i.Position
            track(i.Changed:Connect(function()
                if i.UserInputState == Enum.UserInputState.End then dragging = false end
            end))
        end
    end))
    track(UIS.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement
            or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - startInput
            win.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end))
end

-- scrolling toggle list
local list = new("ScrollingFrame", { Size = UDim2.new(1, 0, 1, -HEADER_H), Position = UDim2.fromOffset(0, HEADER_H),
    BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 2, ScrollBarImageColor3 = C.redBright,
    CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
    ScrollingDirection = Enum.ScrollingDirection.Y }, win)
new("UIListLayout", { Padding = UDim.new(0, 0) }, list)
new("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 16) }, list)

local function toggleRow(name, onChange)
    local row = new("TextButton", { Size = UDim2.new(1, 0, 0, 52), BackgroundTransparency = 1, Text = "",
        AutoButtonColor = false }, list)
    local label = new("TextLabel", { Size = UDim2.new(1, -90, 1, 0), Position = UDim2.fromOffset(14, 0),
        BackgroundTransparency = 1, Text = name .. " OFF", Font = Enum.Font.GothamBold, TextSize = 11,
        TextColor3 = C.text, TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd }, row)
    local track_ = new("Frame", { Size = UDim2.fromOffset(52, 26), Position = UDim2.new(1, -70, 0.5, -13),
        BackgroundColor3 = C.offTrack }, row)
    corner(track_, 13)
    local knob = new("Frame", { Size = UDim2.fromOffset(20, 20), Position = UDim2.fromOffset(3, 3),
        BackgroundColor3 = Color3.new(1, 1, 1) }, track_)
    corner(knob, 10)
    local on = false
    local function set(v)
        on = v
        label.Text = name .. (v and " ON" or " OFF")
        TweenService:Create(track_, TweenInfo.new(0.15), { BackgroundColor3 = v and C.onTrack or C.offTrack }):Play()
        TweenService:Create(knob, TweenInfo.new(0.15),
            { Position = v and UDim2.fromOffset(29, 3) or UDim2.fromOffset(3, 3) }):Play()
    end
    track(row.MouseButton1Click:Connect(function()
        local want = not on
        if onChange(want, set) == false then return end
        set(want)
    end))
    return set
end

-- red resize corner
do
    local handle = new("TextButton", { Size = UDim2.fromOffset(18, 18), Position = UDim2.new(1, -18, 1, -18),
        BackgroundTransparency = 1, Text = "", ZIndex = 5 }, win)
    new("Frame", { Size = UDim2.fromOffset(8, 8), Position = UDim2.fromOffset(10, 10), BackgroundColor3 = C.redBright,
        BorderSizePixel = 0, ZIndex = 5 }, handle)
    local resizing, startSize, startInput
    track(handle.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            resizing, startSize, startInput = true, win.AbsoluteSize, i.Position
            track(i.Changed:Connect(function()
                if i.UserInputState == Enum.UserInputState.End then resizing = false end
            end))
        end
    end))
    track(UIS.InputChanged:Connect(function(i)
        if resizing and (i.UserInputType == Enum.UserInputType.MouseMovement
            or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - startInput
            W = math.clamp(startSize.X + d.X, MIN_W, MAX_W)
            H = math.clamp(startSize.Y + d.Y, MIN_H, MAX_H)
            win.Size = UDim2.fromOffset(W, H)
        end
    end))
end

-- minimized pill (top center)
local pill = new("TextButton", { Size = UDim2.fromOffset(150, 28), Position = UDim2.new(0.5, -75, 0, 8),
    BackgroundColor3 = C.body, Text = "", AutoButtonColor = false, Visible = false }, gui)
corner(pill, 9)
new("UIStroke", { Color = C.red, Thickness = 1, Transparency = 0.1 }, pill)
new("TextLabel", { Size = UDim2.new(1, -60, 1, 0), Position = UDim2.fromOffset(12, 0), BackgroundTransparency = 1,
    Text = TITLE, Font = Enum.Font.GothamBold, TextSize = 10, TextColor3 = C.text,
    TextXAlignment = Enum.TextXAlignment.Left }, pill)
local bars = {}
for i = 1, 4 do
    bars[i] = new("Frame", { Size = UDim2.fromOffset(3, 10), AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(1, -44 + (i - 1) * 7, 0.5, 0), BackgroundColor3 = i == 1 and C.redBright or C.red,
        BorderSizePixel = 0 }, pill)
end
task.spawn(function()
    while alive do
        if pill.Visible then
            for _, b in ipairs(bars) do
                TweenService:Create(b, TweenInfo.new(0.3), { Size = UDim2.fromOffset(3, math.random(5, 16)) }):Play()
            end
        end
        task.wait(0.35)
    end
end)

local function setMinimized(min)
    win.Visible = not min
    pill.Visible = min
end
track(pill.MouseButton1Click:Connect(function() setMinimized(false) end))

-- features (rows)
toggleRow("AUTO FARM", function(want)
    State.farm = want
    if want then task.spawn(farmLoop) status("auto farm on") else status("auto farm off") end
end)
toggleRow("AUTO TRAIN", function(want)
    State.train = want
    if want then task.spawn(trainLoop) status("auto train on") else status("auto train off") end
end)
toggleRow("LOG REMOTES", function(want)
    if want then
        if not installLogger() then status("logger unavailable here") return false end
        remoteLog = {}
        State.logRemotes = true
        status("logging: act in game, then turn off")
    else
        State.logRemotes = false
        local text = table.concat(remoteLog, "\n")
        if #remoteLog == 0 then status("logged nothing")
        else status(copyOut(text) and ("copied " .. #remoteLog .. " lines") or "see console output") end
    end
end)
toggleRow("SCAN MONSTERS", function(want, set)
    if want then
        task.defer(function()
            scanMonsters()
            set(false)
        end)
    end
end)

local function unload()
    alive = false
    State.farm, State.train, State.logRemotes = false, false, false
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    gui:Destroy()
end
headerButton("-", -72, function() setMinimized(true) end)
headerButton("x", -40, unload)

status("loaded  PlaceId=" .. tostring(game.PlaceId))
