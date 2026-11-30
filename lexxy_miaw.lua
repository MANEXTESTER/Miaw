--[[
  lexxy miaw :3  -  Throw a Friend helper (auto farm monsters / auto train)
  Target: Roblox, run from an executor (written with Delta in mind).

  PROVENANCE
  - Nothing build-dependent is known. Every game-specific value below is nil.
  - nil = UNSET (feature gated, visible in the UI). It is never treated as 0/"".
  - Fill values from the Dev tab: Scan + Remote Logger tell you what to put here.
]]

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local LP = Players.LocalPlayer

-- ============================ CONFIG ============================
-- Source for every value: "unset" until you fill it. Paths are dot paths from
-- the DataModel, e.g. "Workspace.SomeFolder" (runtime VA concept N/A: Roblox).
local CONFIG = {
    GameBuildNote = "unset",      -- write the place version / date you verified on

    MonsterContainer = nil,       -- string path to the folder holding monster Models (UNSET)
    MonsterNameFilter = nil,      -- optional lowercase substring filter (UNSET = all)

    AttackRemote = nil,           -- string path to a RemoteEvent/RemoteFunction (UNSET)
    AttackArgs = nil,             -- function(monsterModel) -> table of args (UNSET)

    TrainRemote = nil,            -- string path to a RemoteEvent/RemoteFunction (UNSET)
    TrainArgs = nil,              -- function() -> table of args (UNSET)
}

-- Tunables (not build-dependent, uncalibrated defaults)
local State = {
    farm = false,
    train = false,
    logRemotes = false,
    toolFallbackAttack = true,    -- ASSUMPTION: equipped Tool:Activate() can hit monsters
    toolFallbackTrain = false,    -- ASSUMPTION: off until you confirm click-to-train
    standoff = 4,                 -- studs behind the monster
    attackInterval = 0.15,        -- seconds, uncalibrated
    trainInterval = 0.2,          -- seconds, uncalibrated
    killTimeout = 12,             -- give up on one monster after this many seconds
}

local alive = true
local conns = {}
local function track(c) conns[#conns + 1] = c return c end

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
    local parts = {}
    local n = inst
    while n and n ~= game do
        table.insert(parts, 1, n.Name)
        n = n.Parent
    end
    return table.concat(parts, ".")
end

local function rootOf(model)
    if not model then return nil end
    return model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
        or model:FindFirstChildWhichIsA("BasePart")
end

local logLabel
local logLines = {}
local function log(msg)
    logLines[#logLines + 1] = tostring(msg)
    while #logLines > 7 do table.remove(logLines, 1) end
    if logLabel then logLabel.Text = table.concat(logLines, "\n") end
end

-- ============================ GAME LOGIC ============================
local function monsterAlive(model)
    if not (model and model.Parent) then return false end
    local hum = model:FindFirstChildOfClass("Humanoid")
    if hum then return hum.Health > 0 end
    return true -- no Humanoid: cannot judge health, treat as alive while parented
end

local function pickTarget(fromPos)
    local container = resolvePath(CONFIG.MonsterContainer)
    if not container then return nil end
    local filter = CONFIG.MonsterNameFilter and string.lower(CONFIG.MonsterNameFilter) or nil
    local best, bestDist
    for _, inst in ipairs(container:GetChildren()) do
        if inst:IsA("Model") and monsterAlive(inst)
            and (not filter or string.find(string.lower(inst.Name), filter, 1, true)) then
            local r = rootOf(inst)
            if r and finite(r.Position) then
                local d = (r.Position - fromPos).Magnitude
                if not bestDist or d < bestDist then best, bestDist = { model = inst, root = r }, d end
            end
        end
    end
    return best
end

local function fireRemote(path, args)
    local r = resolvePath(path)
    if not r then return false end
    if r:IsA("RemoteEvent") then
        return (pcall(function() r:FireServer(table.unpack(args)) end))
    elseif r:IsA("RemoteFunction") then
        task.spawn(pcall, function() r:InvokeServer(table.unpack(args)) end)
        return true
    end
    return false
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
    if CONFIG.AttackRemote then
        return fireRemote(CONFIG.AttackRemote, CONFIG.AttackArgs(monster))
    end
    return State.toolFallbackAttack and activateTool()
end

local function farmGate()
    if not resolvePath(CONFIG.MonsterContainer) then
        return "MonsterContainer unset or not found (use Dev > Scan)"
    end
    if CONFIG.AttackRemote then
        if not resolvePath(CONFIG.AttackRemote) then return "AttackRemote path not found" end
        if type(CONFIG.AttackArgs) ~= "function" then return "AttackArgs unset (edit CONFIG)" end
    elseif not State.toolFallbackAttack then
        return "no attack method (set AttackRemote or enable tool click)"
    end
    return nil
end

local function trainGate()
    if CONFIG.TrainRemote then
        if not resolvePath(CONFIG.TrainRemote) then return "TrainRemote path not found" end
        if type(CONFIG.TrainArgs) ~= "function" then return "TrainArgs unset (edit CONFIG)" end
        return nil
    end
    if State.toolFallbackTrain then return nil end
    return "TrainRemote unset (use Dev > Remote Logger) or enable tool click"
end

local function farmLoop()
    while alive and State.farm do
        local char = LP.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        local myRoot = char and char:FindFirstChild("HumanoidRootPart")
        if not (hum and hum.Health > 0 and myRoot) then
            task.wait(0.5)
        else
            local target = pickTarget(myRoot.Position)
            if not target then
                task.wait(0.5)
            else
                local t0 = os.clock()
                while alive and State.farm and os.clock() - t0 < State.killTimeout
                    and monsterAlive(target.model) and target.root.Parent do
                    myRoot = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
                    if not myRoot then break end
                    local pos = target.root.Position
                    if not finite(pos) then break end
                    myRoot.CFrame = CFrame.lookAt(pos + Vector3.new(0, 0, State.standoff), pos)
                    myRoot.AssemblyLinearVelocity = Vector3.zero
                    attackOnce(target.model)
                    task.wait(State.attackInterval)
                end
            end
        end
    end
end

local function trainLoop()
    while alive and State.train do
        if CONFIG.TrainRemote then
            fireRemote(CONFIG.TrainRemote, CONFIG.TrainArgs())
        elseif State.toolFallbackTrain then
            activateTool()
        end
        task.wait(State.trainInterval)
    end
end

-- ============================ DEV TOOLS ============================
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
            if ok then task.defer(log, line) end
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
    local counts, n = {}, 0
    local chars = {}
    for _, p in ipairs(Players:GetPlayers()) do if p.Character then chars[p.Character] = true end end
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
    if #list == 0 then log("scan: no non-player Humanoid models found") return end
    log("scan: candidate containers (path x count):")
    for i = 1, math.min(#list, 5) do log(list[i][1] .. "  x" .. list[i][2]) end
end

-- ============================ UI ============================
local C = {
    bg = Color3.fromRGB(20, 16, 30), panel = Color3.fromRGB(30, 24, 46),
    accent = Color3.fromRGB(255, 120, 190), accent2 = Color3.fromRGB(170, 120, 255),
    text = Color3.fromRGB(240, 235, 250), dim = Color3.fromRGB(150, 140, 175),
    off = Color3.fromRGB(60, 52, 84),
}

local function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    if parent then o.Parent = parent end
    return o
end
local function corner(o, r) new("UICorner", { CornerRadius = UDim.new(0, r or 8) }, o) end

local gui = new("ScreenGui", { Name = "LexxyMiaw", ResetOnSpawn = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 999 })
pcall(function() gui.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
if not gui.Parent then gui.Parent = LP:WaitForChild("PlayerGui") end

local win = new("Frame", { Size = UDim2.fromOffset(440, 330), Position = UDim2.new(0.5, -220, 0.5, -165),
    BackgroundColor3 = C.bg, BorderSizePixel = 0 }, gui)
corner(win, 12)
new("UIStroke", { Color = C.accent2, Thickness = 1.5, Transparency = 0.3 }, win)

local bar = new("Frame", { Size = UDim2.new(1, 0, 0, 36), BackgroundColor3 = C.panel, BorderSizePixel = 0 }, win)
corner(bar, 12)
new("TextLabel", { Size = UDim2.new(1, -80, 1, 0), Position = UDim2.fromOffset(14, 0), BackgroundTransparency = 1,
    Text = "lexxy miaw :3", Font = Enum.Font.GothamBold, TextSize = 16, TextColor3 = C.accent,
    TextXAlignment = Enum.TextXAlignment.Left }, bar)

local body = new("Frame", { Size = UDim2.new(1, 0, 1, -36), Position = UDim2.fromOffset(0, 36),
    BackgroundTransparency = 1 }, win)

local function barButton(text, xOff, color, cb)
    local b = new("TextButton", { Size = UDim2.fromOffset(26, 22), Position = UDim2.new(1, xOff, 0.5, -11),
        BackgroundColor3 = color, Text = text, Font = Enum.Font.GothamBold, TextSize = 14,
        TextColor3 = C.text, AutoButtonColor = true }, bar)
    corner(b, 6)
    track(b.MouseButton1Click:Connect(cb))
    return b
end

-- drag (mouse + touch)
do
    local dragging, startPos, startInput
    track(bar.InputBegan:Connect(function(i)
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

-- tabs
local tabCol = new("Frame", { Size = UDim2.new(0, 90, 1, -100), Position = UDim2.fromOffset(8, 6),
    BackgroundTransparency = 1 }, body)
new("UIListLayout", { Padding = UDim.new(0, 6) }, tabCol)
local pages, tabBtns = {}, {}
local function showPage(name)
    for n, p in pairs(pages) do p.Visible = (n == name) end
    for n, b in pairs(tabBtns) do b.BackgroundColor3 = (n == name) and C.accent2 or C.panel end
end
local function makePage(name)
    local b = new("TextButton", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = C.panel, Text = name,
        Font = Enum.Font.GothamMedium, TextSize = 13, TextColor3 = C.text }, tabCol)
    corner(b, 8)
    tabBtns[name] = b
    local p = new("Frame", { Size = UDim2.new(1, -112, 1, -100), Position = UDim2.fromOffset(102, 6),
        BackgroundTransparency = 1, Visible = false }, body)
    new("UIListLayout", { Padding = UDim.new(0, 6) }, p)
    pages[name] = p
    track(b.MouseButton1Click:Connect(function() showPage(name) end))
    return p
end

-- log panel
local logBox = new("Frame", { Size = UDim2.new(1, -16, 0, 90), Position = UDim2.new(0, 8, 1, -96),
    BackgroundColor3 = C.panel }, body)
corner(logBox, 8)
logLabel = new("TextLabel", { Size = UDim2.new(1, -12, 1, -8), Position = UDim2.fromOffset(6, 4),
    BackgroundTransparency = 1, Text = "ready nya~", Font = Enum.Font.Code, TextSize = 11,
    TextColor3 = C.dim, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
    TextWrapped = true }, logBox)

-- widgets
local function toggle(page, label, initial, onChange)
    local row = new("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = C.panel }, page)
    corner(row, 8)
    new("TextLabel", { Size = UDim2.new(1, -70, 1, 0), Position = UDim2.fromOffset(10, 0),
        BackgroundTransparency = 1, Text = label, Font = Enum.Font.GothamMedium, TextSize = 13,
        TextColor3 = C.text, TextXAlignment = Enum.TextXAlignment.Left }, row)
    local pill = new("TextButton", { Size = UDim2.fromOffset(46, 20), Position = UDim2.new(1, -56, 0.5, -10),
        BackgroundColor3 = initial and C.accent or C.off, Text = "" }, row)
    corner(pill, 10)
    local knob = new("Frame", { Size = UDim2.fromOffset(16, 16),
        Position = initial and UDim2.fromOffset(28, 2) or UDim2.fromOffset(2, 2),
        BackgroundColor3 = C.text }, pill)
    corner(knob, 8)
    local on = initial
    local function set(v)
        on = v
        TweenService:Create(pill, TweenInfo.new(0.15), { BackgroundColor3 = v and C.accent or C.off }):Play()
        TweenService:Create(knob, TweenInfo.new(0.15),
            { Position = v and UDim2.fromOffset(28, 2) or UDim2.fromOffset(2, 2) }):Play()
    end
    track(pill.MouseButton1Click:Connect(function()
        local want = not on
        local ok = onChange(want)
        if ok ~= false then set(want) end
    end))
    return set
end

local function textbox(page, label, placeholder, initial, onCommit)
    local row = new("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = C.panel }, page)
    corner(row, 8)
    new("TextLabel", { Size = UDim2.new(0, 90, 1, 0), Position = UDim2.fromOffset(10, 0),
        BackgroundTransparency = 1, Text = label, Font = Enum.Font.GothamMedium, TextSize = 12,
        TextColor3 = C.dim, TextXAlignment = Enum.TextXAlignment.Left }, row)
    local tb = new("TextBox", { Size = UDim2.new(1, -108, 0, 22), Position = UDim2.new(0, 100, 0.5, -11),
        BackgroundColor3 = C.off, Text = initial or "", PlaceholderText = placeholder, ClearTextOnFocus = false,
        Font = Enum.Font.Code, TextSize = 11, TextColor3 = C.text, PlaceholderColor3 = C.dim,
        TextXAlignment = Enum.TextXAlignment.Left }, row)
    corner(tb, 6)
    track(tb.FocusLost:Connect(function() onCommit(tb.Text) end))
end

local function button(page, text, cb)
    local b = new("TextButton", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = C.accent2, Text = text,
        Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = C.text }, page)
    corner(b, 8)
    track(b.MouseButton1Click:Connect(cb))
end

local function numOrNil(s) local n = tonumber(s) if n and n == n and n > 0 and n < 1e4 then return n end end
local function strOrNil(s) if s and s ~= "" then return s end end

-- Farm page
local pFarm = makePage("Farm")
local setFarm
setFarm = toggle(pFarm, "Auto farm monsters", false, function(want)
    if want then
        local why = farmGate()
        if why then log("farm gated: " .. why) return false end
        State.farm = true
        task.spawn(farmLoop)
        log("farm on")
    else
        State.farm = false
        log("farm off")
    end
end)
textbox(pFarm, "Container", "Workspace.<folder>", CONFIG.MonsterContainer,
    function(s) CONFIG.MonsterContainer = strOrNil(s) end)
textbox(pFarm, "Name filter", "optional substring", CONFIG.MonsterNameFilter,
    function(s) CONFIG.MonsterNameFilter = strOrNil(s) end)
textbox(pFarm, "Attack remote", "path (optional)", CONFIG.AttackRemote,
    function(s) CONFIG.AttackRemote = strOrNil(s) end)
textbox(pFarm, "Standoff", "studs", tostring(State.standoff),
    function(s) State.standoff = numOrNil(s) or State.standoff end)
toggle(pFarm, "Attack via equipped tool click", State.toolFallbackAttack,
    function(want) State.toolFallbackAttack = want end)

-- Train page
local pTrain = makePage("Train")
toggle(pTrain, "Auto train", false, function(want)
    if want then
        local why = trainGate()
        if why then log("train gated: " .. why) return false end
        State.train = true
        task.spawn(trainLoop)
        log("train on")
    else
        State.train = false
        log("train off")
    end
end)
textbox(pTrain, "Train remote", "path", CONFIG.TrainRemote,
    function(s) CONFIG.TrainRemote = strOrNil(s) end)
textbox(pTrain, "Interval", "seconds", tostring(State.trainInterval),
    function(s) State.trainInterval = numOrNil(s) or State.trainInterval end)
toggle(pTrain, "Train via tool click (assumption)", State.toolFallbackTrain,
    function(want) State.toolFallbackTrain = want end)

-- Dev page
local pDev = makePage("Dev")
button(pDev, "Scan monster containers", scanMonsters)
toggle(pDev, "Remote logger (FireServer/Invoke)", false, function(want)
    if want and not installLogger() then
        log("logger unavailable: hookmetamethod/getnamecallmethod missing or hook failed")
        return false
    end
    State.logRemotes = want
    log(want and "logging remotes - do the action in game" or "logger paused")
end)

-- Settings page
local pSet = makePage("Misc")
local function unload()
    alive = false
    State.farm, State.train, State.logRemotes = false, false, false
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    gui:Destroy()
end
button(pSet, "Unload lexxy miaw", unload)
new("TextLabel", { Size = UDim2.new(1, 0, 0, 50), BackgroundTransparency = 1, TextWrapped = true,
    Text = "Build note: " .. CONFIG.GameBuildNote .. "\nIf the logger hook was installed it stays as a passthrough after unload.",
    Font = Enum.Font.Gotham, TextSize = 11, TextColor3 = C.dim, TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top }, pSet)

-- title bar buttons
local minimized = false
barButton("-", -62, C.off, function()
    minimized = not minimized
    body.Visible = not minimized
    win.Size = minimized and UDim2.fromOffset(440, 36) or UDim2.fromOffset(440, 330)
end)
barButton("x", -32, Color3.fromRGB(200, 70, 110), unload)

showPage("Farm")
log("lexxy miaw :3 loaded. unset values gate their toggles.")
log("PlaceId=" .. tostring(game.PlaceId) .. "  GameId=" .. tostring(game.GameId))
