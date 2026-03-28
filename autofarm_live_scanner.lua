--[[
AUTOFARM_LIVE_SCANNER V1
Scanner en tiempo real para diagnosticar y completar el autofarm.

QUÉ HACE:
  1. Escaneo profundo de ActiveBrainrots a todos los niveles de profundidad
  2. Verifica compatibilidad con el patrón de búsqueda del autofarm (2 niveles)
  3. Muestra atributos, paths y prompts de cada brainrot encontrado
  4. Monitorea en tiempo real: salud, eventos de carry, prompts disparados
  5. Detecta por qué el personaje muere (daño, caída, void)
  6. Proporciona un log copiable con todo lo necesario para completar el autofarm

CÓMO USAR:
  - Ejecuta este script mientras el juego está cargado
  - Pulsa DEEP SCAN para escaneo inicial completo
  - Pulsa INICIAR MONITOR para monitoreo en tiempo real
  - Acércate a un brainrot y observa los logs
  - Pulsa COPY para copiar todos los logs al portapapeles
]]

if not game:IsLoaded() then game.Loaded:Wait() end

local Players         = game:GetService("Players")
local RS              = game:GetService("RunService")
local CoreGui         = game:GetService("CoreGui")
local UIS             = game:GetService("UserInputService")

local player = Players.LocalPlayer
if not player then return end

-- ============================================================================
-- CONFIG
-- ============================================================================
local SCANNER_VERSION  = "AutofarmLiveScanner-V1"
local GUI_NAME         = "AutofarmLiveScanner"
local MAX_UI_LOGS      = 100
local MAX_STORED_LOGS  = 1200
local MONITOR_INTERVAL = 0.4  -- seconds between real-time ticks
local HEALTH_WARN_PCT  = 0.35 -- log warning when HP < 35%

-- ============================================================================
-- STATE
-- ============================================================================
local monitoring      = false
local storedLogs      = {}
local uiLabels        = {}
local monitorThread   = nil
local connections     = {}
local promptWatchers  = {}  -- prompt → connection list

-- ============================================================================
-- HELPERS
-- ============================================================================
local function safeName(inst)
    if not inst then return "nil" end
    local ok, v = pcall(function() return inst.Name end)
    return ok and tostring(v) or "<?>"
end

local function safePath(inst)
    if not inst then return "nil" end
    local ok, v = pcall(function() return inst:GetFullName() end)
    return ok and v or tostring(inst)
end

local function compactPath(inst, depth)
    depth = depth or 5
    local full = safePath(inst)
    local parts = string.split(full, ".")
    if #parts <= depth then return full end
    local out = {}
    for i = #parts - depth + 1, #parts do table.insert(out, parts[i]) end
    return "..." .. table.concat(out, ".")
end

local function getRoot()
    local c = player.Character
    return c and c:FindFirstChild("HumanoidRootPart") or nil
end

local function getHumanoid()
    local c = player.Character
    return c and c:FindFirstChildOfClass("Humanoid") or nil
end

local function distTo(part)
    local root = getRoot()
    if not root or not part then return -1 end
    local ok, v = pcall(function()
        if part:IsA("BasePart") then return (root.Position - part.Position).Magnitude end
        if part:IsA("Model") and part.PrimaryPart then return (root.Position - part.PrimaryPart.Position).Magnitude end
        return -1
    end)
    return ok and v or -1
end

local function getPromptPos(prompt)
    if not prompt then return nil end
    local ok, pos = pcall(function()
        local p = prompt.Parent
        if p:IsA("Attachment") then return p.WorldPosition end
        if p:IsA("BasePart")   then return p.Position end
        if p:IsA("Model") and p.PrimaryPart then return p.PrimaryPart.Position end
        return nil
    end)
    return ok and pos or nil
end

local function distToPrompt(prompt)
    local root = getRoot()
    if not root then return -1 end
    local pos = getPromptPos(prompt)
    if not pos then return -1 end
    return (root.Position - pos).Magnitude
end

local function getAttribsStr(inst)
    if not inst then return "" end
    local ok, attrs = pcall(function() return inst:GetAttributes() end)
    if not ok or not attrs then return "" end
    local parts = {}
    for k, v in pairs(attrs) do
        table.insert(parts, tostring(k) .. "=" .. tostring(v))
    end
    table.sort(parts)
    return table.concat(parts, " | ")
end

-- ============================================================================
-- UI SETUP
-- ============================================================================
if CoreGui:FindFirstChild(GUI_NAME) then CoreGui[GUI_NAME]:Destroy() end

local sg = Instance.new("ScreenGui")
sg.Name         = GUI_NAME
sg.ResetOnSpawn = false
sg.Parent       = CoreGui

local main = Instance.new("Frame", sg)
main.Name                = "Main"
main.Size                = UDim2.new(0, 480, 0, 420)
main.Position            = UDim2.new(0.5, -240, 0.1, 0)
main.BackgroundColor3    = Color3.fromRGB(10, 10, 10)
main.BorderSizePixel     = 1
main.Active              = true
main.Draggable           = true
main.ClipsDescendants    = true

local topBar = Instance.new("Frame", main)
topBar.Size             = UDim2.new(1, 0, 0, 32)
topBar.BackgroundColor3 = Color3.fromRGB(25, 100, 70)

local titleLbl = Instance.new("TextLabel", topBar)
titleLbl.Size                = UDim2.new(1, -100, 1, 0)
titleLbl.Position            = UDim2.new(0, 8, 0, 0)
titleLbl.BackgroundTransparency = 1
titleLbl.Text                = SCANNER_VERSION
titleLbl.TextColor3          = Color3.new(1, 1, 1)
titleLbl.Font                = Enum.Font.SourceSansBold
titleLbl.TextSize            = 14
titleLbl.TextXAlignment      = Enum.TextXAlignment.Left

-- status bar
local statusLbl = Instance.new("TextLabel", main)
statusLbl.Size               = UDim2.new(1, -8, 0, 18)
statusLbl.Position           = UDim2.new(0, 4, 0, 34)
statusLbl.BackgroundTransparency = 1
statusLbl.Text               = "Listo. Pulsa DEEP SCAN o INICIAR MONITOR."
statusLbl.TextColor3         = Color3.fromRGB(180, 220, 180)
statusLbl.Font               = Enum.Font.SourceSans
statusLbl.TextSize           = 13
statusLbl.TextXAlignment     = Enum.TextXAlignment.Left

-- button row
local btnRow = Instance.new("Frame", main)
btnRow.Size             = UDim2.new(1, -8, 0, 28)
btnRow.Position         = UDim2.new(0, 4, 0, 54)
btnRow.BackgroundTransparency = 1

local function mkBtn(text, xOff, w, col)
    local b = Instance.new("TextButton", btnRow)
    b.Size             = UDim2.new(0, w, 1, 0)
    b.Position         = UDim2.new(0, xOff, 0, 0)
    b.Text             = text
    b.BackgroundColor3 = col
    b.TextColor3       = Color3.new(1, 1, 1)
    b.Font             = Enum.Font.SourceSansBold
    b.TextSize         = 12
    return b
end

local btnDeep    = mkBtn("DEEP SCAN",        0,   90, Color3.fromRGB(30, 110, 170))
local btnMonitor = mkBtn("INICIAR MONITOR",  96,  110, Color3.fromRGB(30, 140, 60))
local btnCopy    = mkBtn("COPY LOGS",        212, 80,  Color3.fromRGB(70, 70, 70))
local btnClose   = mkBtn("X",               300, 30,  Color3.fromRGB(140, 30, 30))
local btnMin     = mkBtn("−",               336, 30,  Color3.fromRGB(60, 60, 60))

-- log box
local logBox = Instance.new("ScrollingFrame", main)
logBox.Name              = "LogBox"
logBox.Size              = UDim2.new(1, -8, 1, -88)
logBox.Position          = UDim2.new(0, 4, 0, 86)
logBox.BackgroundColor3  = Color3.fromRGB(4, 4, 4)
logBox.ScrollBarThickness = 5
logBox.CanvasSize        = UDim2.new(0, 0, 0, 0)

local logLayout = Instance.new("UIListLayout", logBox)
logLayout.SortOrder = Enum.SortOrder.LayoutOrder

for i = 1, MAX_UI_LOGS do
    local lbl = Instance.new("TextLabel", logBox)
    lbl.Size                = UDim2.new(1, -4, 0, 13)
    lbl.BackgroundTransparency = 1
    lbl.Text                = ""
    lbl.TextColor3          = Color3.new(1, 1, 1)
    lbl.Font                = Enum.Font.Code
    lbl.TextSize            = 11
    lbl.TextXAlignment      = Enum.TextXAlignment.Left
    lbl.LayoutOrder         = i
    uiLabels[i] = lbl
end

-- ============================================================================
-- LOGGING
-- ============================================================================
local function pushLog(msg, color)
    local line = string.format("[%s] %s", os.date("%X"), msg)
    table.insert(storedLogs, line)
    while #storedLogs > MAX_STORED_LOGS do table.remove(storedLogs, 1) end

    for i = 1, MAX_UI_LOGS - 1 do
        uiLabels[i].Text       = uiLabels[i + 1].Text
        uiLabels[i].TextColor3 = uiLabels[i + 1].TextColor3
    end
    uiLabels[MAX_UI_LOGS].Text       = line
    uiLabels[MAX_UI_LOGS].TextColor3 = color or Color3.new(1, 1, 1)

    logBox.CanvasSize     = UDim2.new(0, 0, 0, logLayout.AbsoluteContentSize.Y + 4)
    logBox.CanvasPosition = Vector2.new(0, math.huge)
end

local function log(tag, detail, color)
    pushLog(string.format("[%s] %s", tostring(tag), tostring(detail or "")), color)
end

local function sep(label)
    pushLog(string.rep("-", 20) .. " " .. (label or "") .. " " .. string.rep("-", 20),
        Color3.fromRGB(120, 120, 120))
end

-- ============================================================================
-- DEEP SCAN
-- ============================================================================

-- Recursively collect ALL ProximityPrompts under an instance, up to maxDepth
local function collectPrompts(inst, maxDepth)
    local results = {}
    maxDepth = maxDepth or 8
    local function recurse(node, depth)
        if depth > maxDepth then return end
        for _, child in ipairs(node:GetChildren()) do
            if child:IsA("ProximityPrompt") then
                table.insert(results, child)
            end
            recurse(child, depth + 1)
        end
    end
    recurse(inst, 1)
    return results
end

-- Describe one brainrot candidate model
local function describeBrainrot(model, depth)
    local indent = string.rep("  ", depth)
    local root  = model:FindFirstChild("Root")
    local pDirect = model:FindFirstChild("TakePrompt")
    local pDeep   = model:FindFirstChildWhichIsA("ProximityPrompt", true)
            or model:FindFirstChild("TakePrompt", true)

    local attribs = getAttribsStr(model)
    local dist    = distTo(model)

    log("STRUCT",
        string.format("%s[%s] %s  attribs:{%s}  root=%s  prompt=%s  dist=%.1f",
            indent,
            model.ClassName,
            safeName(model),
            attribs ~= "" and attribs or "none",
            root and "YES("..safeName(root)..")" or "NO",
            pDirect and "DIRECT("..safeName(pDirect)..")" or
                (pDeep and "DEEP("..compactPath(pDeep, 4)..")" or "NONE"),
            dist),
        dist >= 0 and dist < 100 and Color3.fromRGB(100, 255, 120)
            or Color3.fromRGB(200, 200, 200))

    -- List all prompts inside this model
    local prompts = collectPrompts(model, 6)
    for _, pr in ipairs(prompts) do
        local pd = distToPrompt(pr)
        log("  PROMPT",
            string.format("name=%s action='%s' hold=%.2f maxDist=%.0f enabled=%s dist=%.1f  path=%s",
                safeName(pr),
                tostring(pr.ActionText),
                pr.HoldDuration,
                pr.MaxActivationDistance,
                tostring(pr.Enabled),
                pd,
                compactPath(pr, 5)),
            Color3.fromRGB(180, 240, 180))
    end
end

-- Scan a single candidate node and check autofarm compatibility
local function scanCandidate(node, depthLabel)
    local root   = node:FindFirstChild("Root")
    local prompt = node:FindFirstChild("TakePrompt", true)
    local mutation = node:GetAttribute("Mutation")

    local compat = (root ~= nil and prompt ~= nil)
        and Color3.fromRGB(80, 255, 120)
        or  Color3.fromRGB(255, 160, 60)

    log("COMPAT",
        string.format("[%s] %s | Mutation='%s' | Root=%s | TakePrompt=%s",
            depthLabel,
            safeName(node),
            tostring(mutation),
            root and "OK" or "MISSING",
            prompt and "OK" or "MISSING"),
        compat)
end

local function deepScan()
    sep("DEEP SCAN START")
    statusLbl.Text = "Escaneando..."

    -- 1. Workspace info
    local ok1, total = pcall(function() return #game.Workspace:GetDescendants() end)
    log("INFO", "Workspace descendants: " .. (ok1 and tostring(total) or "?"), Color3.fromRGB(180, 180, 255))

    -- 2. ActiveBrainrots presence
    local folder = game.Workspace:FindFirstChild("ActiveBrainrots")
    if not folder then
        log("WARN", "ActiveBrainrots NO ENCONTRADO en Workspace", Color3.fromRGB(255, 80, 80))
        log("HINT", "El autofarm busca workspace.ActiveBrainrots - verifica que sea ese nombre exacto",
            Color3.fromRGB(255, 200, 80))

        -- Search for similar folder names
        for _, child in ipairs(game.Workspace:GetChildren()) do
            local n = safeName(child):lower()
            if n:find("brain") or n:find("active") or n:find("entity") or n:find("spawn") then
                log("CANDIDATE", safeName(child) .. " (" .. child.ClassName .. ")",
                    Color3.fromRGB(255, 200, 80))
            end
        end
        sep("DEEP SCAN END")
        statusLbl.Text = "¡ActiveBrainrots no hallado! Ver logs."
        return
    end

    log("OK", "ActiveBrainrots ENCONTRADO - children: " .. tostring(#folder:GetChildren()),
        Color3.fromRGB(80, 255, 120))

    -- 3. Check if folder has direct brainrot children (depth-1) or grouped (depth-2)
    local depth1Count = 0
    local depth2Count = 0
    local allMutations = {}

    for _, child in ipairs(folder:GetChildren()) do
        local childMut = child:GetAttribute("Mutation")
        if childMut then
            depth1Count += 1
            allMutations[tostring(childMut)] = true
        end
        for _, grandchild in ipairs(child:GetChildren()) do
            local gcMut = grandchild:GetAttribute("Mutation")
            if gcMut then
                depth2Count += 1
                allMutations[tostring(gcMut)] = true
            end
        end
    end

    log("STRUCT",
        string.format("Brainrots con atributo 'Mutation': depth-1=%d  depth-2=%d",
            depth1Count, depth2Count),
        Color3.fromRGB(180, 220, 255))

    if depth1Count > 0 and depth2Count == 0 then
        log("COMPAT_WARN",
            "¡PROBLEMA DETECTADO! Brainrots están en depth-1 pero el autofarm busca depth-2.",
            Color3.fromRGB(255, 80, 80))
        log("FIX",
            "Aplica el parche en autofarm.lua (ya incluido en este commit) para soportar depth-1.",
            Color3.fromRGB(255, 220, 80))
    elseif depth2Count > 0 and depth1Count == 0 then
        log("COMPAT_OK", "Estructura depth-2 detectada. Compatible con autofarm.", Color3.fromRGB(80, 255, 120))
    elseif depth1Count > 0 and depth2Count > 0 then
        log("COMPAT_MIXED",
            "Mezcla de depth-1 y depth-2. El parche del autofarm maneja ambos.",
            Color3.fromRGB(255, 200, 80))
    else
        log("COMPAT_WARN",
            "No se encontró atributo 'Mutation' en ningún descendiente de ActiveBrainrots.",
            Color3.fromRGB(255, 80, 80))
        log("HINT",
            "Los brainrots podrían usar un nombre de atributo diferente. Ver listado completo abajo.",
            Color3.fromRGB(255, 200, 80))
    end

    -- 4. List all mutations found
    local mutList = {}
    for m in pairs(allMutations) do table.insert(mutList, m) end
    table.sort(mutList)
    log("MUTATIONS",
        (#mutList > 0 and table.concat(mutList, ", ") or "NINGUNA"),
        Color3.fromRGB(200, 180, 255))

    -- 5. Full structure dump (up to 15 items per level)
    sep("STRUCTURE DUMP")
    local shownL1 = 0
    for _, child in ipairs(folder:GetChildren()) do
        shownL1 += 1
        if shownL1 > 15 then log("STRUCT", "... (más elementos omitidos)"); break end

        describeBrainrot(child, 0)
        scanCandidate(child, "depth-1")

        local shownL2 = 0
        for _, gc in ipairs(child:GetChildren()) do
            shownL2 += 1
            if shownL2 > 8 then break end
            if gc:IsA("Model") or gc:GetAttribute("Mutation") then
                describeBrainrot(gc, 1)
                scanCandidate(gc, "depth-2")
            end
        end
    end

    -- 6. Check for Root / TakePrompt naming alternatives (if not found)
    sep("PROMPT NAME CHECK")
    local promptNames = {}
    for _, obj in ipairs(folder:GetDescendants()) do
        if obj:IsA("ProximityPrompt") then
            promptNames[safeName(obj)] = true
        end
    end
    if next(promptNames) then
        local pList = {}
        for n in pairs(promptNames) do table.insert(pList, n) end
        table.sort(pList)
        log("PROMPT_NAMES", "Nombres de ProximityPrompt en ActiveBrainrots: " .. table.concat(pList, ", "),
            Color3.fromRGB(180, 240, 180))
        if not promptNames["TakePrompt"] then
            log("WARN",
                "El autofarm busca 'TakePrompt'. Ese nombre NO existe en ActiveBrainrots.",
                Color3.fromRGB(255, 80, 80))
            log("FIX",
                "Cambia rot:FindFirstChild('TakePrompt', true) al nombre correcto visto arriba.",
                Color3.fromRGB(255, 200, 80))
        end
    else
        log("WARN", "No se encontró ningún ProximityPrompt dentro de ActiveBrainrots.",
            Color3.fromRGB(255, 80, 80))
    end

    -- 7. Root part naming
    local rootNames = {}
    for _, obj in ipairs(folder:GetDescendants()) do
        local n = safeName(obj):lower()
        if (n == "root" or n == "hrp" or n == "humanoidrootpart" or n == "primarypart")
                and obj:IsA("BasePart") then
            rootNames[safeName(obj)] = true
        end
    end
    if next(rootNames) then
        local rList = {}
        for n in pairs(rootNames) do table.insert(rList, n) end
        table.sort(rList)
        log("ROOT_NAMES", "Nombres de parte 'root' en ActiveBrainrots: " .. table.concat(rList, ", "),
            Color3.fromRGB(180, 200, 255))
        if not rootNames["Root"] then
            log("WARN",
                "El autofarm busca 'Root'. Ese nombre NO fue hallado.",
                Color3.fromRGB(255, 80, 80))
        end
    else
        log("WARN", "No se encontró ninguna BasePart llamada 'Root' en ActiveBrainrots.",
            Color3.fromRGB(255, 80, 80))
    end

    sep("DEEP SCAN END")
    statusLbl.Text = string.format("Scan completo. d1=%d d2=%d muts=%d", depth1Count, depth2Count, #mutList)
end

-- ============================================================================
-- REAL-TIME MONITOR
-- ============================================================================

-- Watch a ProximityPrompt and log its events
local function watchPrompt(prompt)
    if not prompt or promptWatchers[prompt] then return end
    local list = {}
    promptWatchers[prompt] = list

    local function conn(evt, label, col)
        table.insert(list, evt:Connect(function(...)
            local args = {...}
            -- Safely read the name of the first argument (may be a Player instance)
            local ok, name = pcall(function() return args[1] and args[1].Name or "" end)
            local who = ok and name or ""
            if who ~= "" and args[1] ~= player then return end  -- only our player's events
            local d = distToPrompt(prompt)
            log(label,
                string.format("'%s' dist=%.1f path=%s",
                    tostring(prompt.ActionText), d, compactPath(prompt, 5)),
                col)
        end))
    end

    pcall(function()
        conn(prompt.PromptButtonHoldBegan,   "HOLD_BEGIN",    Color3.fromRGB(255, 220, 80))
        conn(prompt.PromptButtonHoldEnded,   "HOLD_END",      Color3.fromRGB(255, 180, 60))
        conn(prompt.Triggered,               "TRIGGERED",     Color3.fromRGB(80,  255, 120))
        conn(prompt.TriggerEnded,            "TRIGGER_END",   Color3.fromRGB(150, 255, 150))
        conn(prompt.PromptHidden,            "PROMPT_HIDDEN", Color3.fromRGB(255, 100, 100))
        conn(prompt.PromptShown,             "PROMPT_SHOWN",  Color3.fromRGB(100, 200, 255))
    end)
end

local function unwatchPrompt(prompt)
    local list = promptWatchers[prompt]
    if not list then return end
    for _, c in ipairs(list) do pcall(function() c:Disconnect() end) end
    promptWatchers[prompt] = nil
end

-- Start monitoring all prompts currently in ActiveBrainrots and new ones
local function startPromptWatch()
    local folder = game.Workspace:FindFirstChild("ActiveBrainrots")
    if not folder then return end

    for _, obj in ipairs(folder:GetDescendants()) do
        if obj:IsA("ProximityPrompt") then watchPrompt(obj) end
    end

    table.insert(connections, folder.DescendantAdded:Connect(function(obj)
        if obj:IsA("ProximityPrompt") then
            log("NEW_PROMPT", compactPath(obj, 5), Color3.fromRGB(100, 200, 255))
            watchPrompt(obj)
        end
    end))

    table.insert(connections, folder.DescendantRemoving:Connect(function(obj)
        if obj:IsA("ProximityPrompt") then
            log("REM_PROMPT", compactPath(obj, 5), Color3.fromRGB(200, 100, 100))
            unwatchPrompt(obj)
        end
    end))
end

-- Snapshot carry state of character
local lastCarrySnap = ""
local function carrySnapshot()
    local c = player.Character
    if not c then return "no-char" end
    local heldTool = "-"
    for _, ch in ipairs(c:GetChildren()) do
        if ch:IsA("Tool") then heldTool = safeName(ch) end
    end
    local rendered = c:FindFirstChild("RenderedBrainrot") and "YES" or "no"
    local root = c:FindFirstChild("HumanoidRootPart")
    local holdWeld = root and root:FindFirstChild("HoldWeld") and "YES" or "no"
    return string.format("carry=%s holdWeld=%s tool=%s", rendered, holdWeld, heldTool)
end

local lastHP = -1
local function monitorTick()
    local hum = getHumanoid()
    local root = getRoot()

    -- Health monitoring
    if hum then
        local hp = hum.Health
        local maxHp = hum.MaxHealth
        if lastHP >= 0 and hp < lastHP then
            local dmg = lastHP - hp
            local vy = root and root.AssemblyLinearVelocity.Y or 0
            local y  = root and root.Position.Y or 0
            log("HP_DROP",
                string.format("%.1f -> %.1f (-%0.1f) | vy=%.1f | y=%.1f",
                    lastHP, hp, dmg, vy, y),
                Color3.fromRGB(255, 80, 80))

            if hp / maxHp < HEALTH_WARN_PCT then
                log("HP_WARN",
                    string.format("HP bajo: %.0f/%.0f (%.0f%%)", hp, maxHp, hp / maxHp * 100),
                    Color3.fromRGB(255, 50, 50))
            end
        end
        if hp <= 0 and lastHP > 0 then
            local vy = root and root.AssemblyLinearVelocity.Y or 0
            local y  = root and root.Position.Y or 0
            log("DEATH",
                string.format("¡Muerto! y=%.1f vy=%.1f", y, vy),
                Color3.fromRGB(255, 0, 0))
        end
        lastHP = hp
    end

    -- Carry state change monitoring
    local snap = carrySnapshot()
    if snap ~= lastCarrySnap then
        log("CARRY_CHANGE", snap, Color3.fromRGB(80, 255, 200))
        lastCarrySnap = snap
    end

    -- Nearest brainrot info
    local folder = game.Workspace:FindFirstChild("ActiveBrainrots")
    if folder and root then
        local nearName, nearDist = "none", math.huge
        for _, obj in ipairs(folder:GetDescendants()) do
            if obj:IsA("BasePart") and safeName(obj) == "Root" then
                local d = (root.Position - obj.Position).Magnitude
                if d < nearDist then
                    nearDist = d
                    nearName = safeName(obj.Parent)
                end
            end
        end
        if nearDist < math.huge then
            statusLbl.Text = string.format("Monitor ON | nearest: %s @ %.1f | %s",
                nearName, nearDist, carrySnapshot())
        else
            statusLbl.Text = "Monitor ON | sin brainrots con Root cercanos"
        end
    end
end

local function startMonitor()
    if monitoring then return end
    monitoring = true
    btnMonitor.Text             = "DETENER MONITOR"
    btnMonitor.BackgroundColor3 = Color3.fromRGB(160, 40, 40)
    lastHP = -1
    lastCarrySnap = ""

    startPromptWatch()

    -- Character carry event watcher
    local function watchCharacter(char)
        if not char then return end
        table.insert(connections, char.ChildAdded:Connect(function(child)
            if child:IsA("Tool") or child:IsA("Accessory") or safeName(child) == "RenderedBrainrot" then
                log("CHAR_ADD", string.format("%s (%s)", safeName(child), child.ClassName),
                    Color3.fromRGB(80, 255, 150))
            end
        end))
        table.insert(connections, char.ChildRemoved:Connect(function(child)
            if child:IsA("Tool") or child:IsA("Accessory") or safeName(child) == "RenderedBrainrot" then
                log("CHAR_REM", string.format("%s (%s)", safeName(child), child.ClassName),
                    Color3.fromRGB(255, 150, 80))
            end
        end))
        table.insert(connections, char.DescendantAdded:Connect(function(obj)
            local n = safeName(obj):lower()
            if n:find("weld") or n:find("hold") or n:find("brainrot") or n:find("carry") then
                log("DESC_ADD", string.format("%s (%s) @ %s",
                    safeName(obj), obj.ClassName, compactPath(obj, 4)),
                    Color3.fromRGB(100, 220, 255))
            end
        end))
        table.insert(connections, char.DescendantRemoving:Connect(function(obj)
            local n = safeName(obj):lower()
            if n:find("weld") or n:find("hold") or n:find("brainrot") or n:find("carry") then
                log("DESC_REM", string.format("%s (%s) @ %s",
                    safeName(obj), obj.ClassName, compactPath(obj, 4)),
                    Color3.fromRGB(255, 130, 80))
            end
        end))
    end

    watchCharacter(player.Character)
    table.insert(connections, player.CharacterAdded:Connect(function(char)
        log("RESPAWN", "CharacterAdded", Color3.fromRGB(0, 200, 255))
        lastHP = -1
        task.wait(0.2)
        watchCharacter(char)
    end))
    table.insert(connections, player.CharacterRemoving:Connect(function()
        local root = getRoot()
        log("CHAR_REMOVING",
            string.format("y=%.1f vy=%.1f carry=%s",
                root and root.Position.Y or 0,
                root and root.AssemblyLinearVelocity.Y or 0,
                carrySnapshot()),
            Color3.fromRGB(255, 50, 50))
    end))

    -- Real-time tick loop
    monitorThread = task.spawn(function()
        while monitoring do
            pcall(monitorTick)
            task.wait(MONITOR_INTERVAL)
        end
    end)

    log("MONITOR", "Monitor iniciado. Acércate a un brainrot.", Color3.fromRGB(80, 255, 120))
end

local function stopMonitor()
    if not monitoring then return end
    monitoring = false
    if monitorThread then pcall(task.cancel, monitorThread); monitorThread = nil end
    for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
    connections = {}
    for prompt in pairs(promptWatchers) do unwatchPrompt(prompt) end
    btnMonitor.Text             = "INICIAR MONITOR"
    btnMonitor.BackgroundColor3 = Color3.fromRGB(30, 140, 60)
    statusLbl.Text = "Monitor detenido."
    log("MONITOR", "Monitor detenido.", Color3.fromRGB(200, 200, 200))
end

-- ============================================================================
-- BUTTON HANDLERS
-- ============================================================================
btnDeep.MouseButton1Click:Connect(function()
    pcall(deepScan)
end)

btnMonitor.MouseButton1Click:Connect(function()
    if monitoring then stopMonitor() else startMonitor() end
end)

btnCopy.MouseButton1Click:Connect(function()
    if setclipboard then
        setclipboard(table.concat(storedLogs, "\n"))
        log("COPY", "Logs copiados al portapapeles (" .. #storedLogs .. " líneas)", Color3.fromRGB(0, 255, 0))
    else
        log("COPY", "setclipboard no disponible en este executor", Color3.fromRGB(255, 100, 100))
    end
end)

btnClose.MouseButton1Click:Connect(function()
    stopMonitor()
    sg:Destroy()
end)

local minimized = false
btnMin.MouseButton1Click:Connect(function()
    minimized = not minimized
    main.Size = UDim2.new(0, 480, 0, minimized and 32 or 420)
    btnMin.Text = minimized and "+" or "−"
    logBox.Visible = not minimized
    statusLbl.Visible = not minimized
    btnRow.Visible = not minimized
end)

-- ============================================================================
-- AUTO DEEP SCAN ON LOAD
-- Wait up to 10 s for ActiveBrainrots to appear, then run the initial scan.
-- ============================================================================
log("INIT", SCANNER_VERSION .. " cargado. Esperando ActiveBrainrots...", Color3.fromRGB(0, 200, 255))
task.spawn(function()
    local deadline = tick() + 10
    while not game.Workspace:FindFirstChild("ActiveBrainrots") and tick() < deadline do
        task.wait(0.25)
    end
    if not game.Workspace:FindFirstChild("ActiveBrainrots") then
        log("INIT_WARN",
            "ActiveBrainrots no encontrado tras 10s. Ejecutando scan de todos modos.",
            Color3.fromRGB(255, 180, 60))
    end
    pcall(deepScan)
end)
