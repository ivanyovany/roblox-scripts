if not game:IsLoaded() then
    game.Loaded:Wait()
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ProximityPromptService = game:GetService("ProximityPromptService")
local CoreGui = game:GetService("CoreGui")

local player = Players.LocalPlayer
if not player then
    return
end

local scannerVersion = "carry-scan-manual-v4"
local guiName = "CarryScannerManual"
local maxLogs = 140
local maxStored = 900
local armSecondsDefault = 10
local observerEnabled = true
local closed = false
local armedUntil = 0
local includeGuiLogs = false

local connections = {}
local focusConnections = {}
local uiLogs = {}
local storedLogs = {}
local screenGui = nil
local lastGuiSnapshot = ""
local lastPromptSnapshot = ""
local lastInventorySnapshot = ""
local lastCharacterSnapshot = ""
local lastRootSnapshot = ""
local lastFocusRuntimeSnapshot = ""
local currentFocusPrompt = nil
local currentFocusTarget = nil

local interestingKeywords = {
    "brainrot",
    "take",
    "carry",
    "held",
    "hold",
    "drop",
    "deliver",
    "submit",
    "claim",
    "collect",
    "reward",
    "inventory",
    "equip",
    "tool",
    "pot",
    "cauldron",
}

local watchClasses = {
    Tool = true,
    Weld = true,
    WeldConstraint = true,
    Motor6D = true,
    Attachment = true,
    ObjectValue = true,
    StringValue = true,
    BoolValue = true,
    IntValue = true,
    NumberValue = true,
    Folder = true,
    Model = true,
    BasePart = true,
}

local function addConnection(conn)
    table.insert(connections, conn)
    return conn
end

local function disconnectList(list)
    for index = #list, 1, -1 do
        local conn = list[index]
        if conn then
            pcall(function()
                conn:Disconnect()
            end)
        end
        list[index] = nil
    end
end

local function nowString()
    return os.date("%X")
end

local function safePath(instance)
    if not instance then
        return "nil"
    end
    local ok, result = pcall(function()
        return instance:GetFullName()
    end)
    if ok and result then
        return result
    end
    return tostring(instance)
end

local function safeName(instance)
    if not instance then
        return "nil"
    end
    local ok, result = pcall(function()
        return instance.Name
    end)
    if ok and result then
        return result
    end
    return tostring(instance)
end

local function compactPath(instance, depth)
    local path = safePath(instance)
    local parts = string.split(path, ".")
    local keep = depth or 4
    if #parts <= keep then
        return path
    end
    local compact = {}
    for index = #parts - keep + 1, #parts do
        table.insert(compact, parts[index])
    end
    return table.concat(compact, ".")
end

local function lowerText(value)
    return string.lower(tostring(value or ""))
end

local function containsKeyword(text)
    local lowered = lowerText(text)
    for _, keyword in ipairs(interestingKeywords) do
        if lowered:find(keyword, 1, true) then
            return true, keyword
        end
    end
    return false, nil
end

local function isArmed()
    return os.clock() < armedUntil
end

local function safeIsDescendantOf(instance, ancestor)
    if not instance or not ancestor then
        return false
    end
    local ok, result = pcall(function()
        return instance:IsDescendantOf(ancestor)
    end)
    return ok and result or false
end

local function isScannerGuiInstance(instance)
    return instance == screenGui or safeIsDescendantOf(instance, screenGui)
end

local function isInterestingStructureChange(descendant)
    if not descendant then
        return false
    end

    if descendant:IsA("ProximityPrompt") then
        return true
    end

    if descendant:IsA("Tool") then
        return true
    end

    if descendant:IsA("Model") then
        return descendant.Name == "RenderedBrainrot" or containsKeyword(descendant.Name)
    end

    if descendant:IsA("Folder") then
        return descendant.Name == "RenderModel" or containsKeyword(descendant.Name)
    end

    if descendant:IsA("ObjectValue") or descendant:IsA("StringValue") or descendant:IsA("BoolValue") or descendant:IsA("IntValue") or descendant:IsA("NumberValue") then
        return true
    end

    if descendant:IsA("BasePart") then
        return descendant.Name == "Handle" or descendant.Name == "Root"
    end

    if descendant:IsA("Weld") or descendant:IsA("WeldConstraint") or descendant:IsA("Motor6D") then
        local parentName = descendant.Parent and descendant.Parent.Name or ""
        return descendant.Name == "HoldWeld" or descendant.Name == "RightGrip" or parentName == "Handle" or parentName == "Root"
    end

    if descendant:IsA("ProximityPrompt") then
        return true
    end

    return descendant.Name == "RenderedBrainrot"
end

local function isRelevantFocusChange(descendant)
    if not currentFocusTarget then
        return false
    end
    return descendant == currentFocusTarget
        or safeIsDescendantOf(descendant, currentFocusTarget)
        or safeIsDescendantOf(currentFocusTarget, descendant)
end

local function isRelevantWorldChange(descendant)
    if not isArmed() then
        return false
    end

    if currentFocusPrompt and (descendant == currentFocusPrompt or safeIsDescendantOf(descendant, currentFocusPrompt) or safeIsDescendantOf(currentFocusPrompt, descendant)) then
        return true
    end

    if isRelevantFocusChange(descendant) then
        return true
    end

    return false
end

local function resolveFocusTarget(prompt)
    if not prompt then
        return nil
    end

    local rendered = prompt:FindFirstAncestor("RenderedBrainrot")
    if rendered and rendered:IsA("Model") then
        return rendered
    end

    local activeRoot = prompt:FindFirstAncestor("ActiveBrainrots")
    if activeRoot and activeRoot:IsA("Model") then
        return activeRoot
    end

    return prompt:FindFirstAncestorWhichIsA("Model") or prompt.Parent
end

local function getCharacter()
    return player.Character or player.CharacterAdded:Wait()
end

local function getRoot()
    local character = player.Character
    return character and character:FindFirstChild("HumanoidRootPart") or nil
end

local function getHumanoid()
    local character = player.Character
    return character and character:FindFirstChildOfClass("Humanoid") or nil
end

local function formatVector3(value)
    return string.format("(%.2f, %.2f, %.2f)", value.X, value.Y, value.Z)
end

local function appendStored(line)
    table.insert(storedLogs, line)
    while #storedLogs > maxStored do
        table.remove(storedLogs, 1)
    end
end

screenGui = Instance.new("ScreenGui")
screenGui.Name = guiName
screenGui.ResetOnSpawn = false
screenGui.Parent = CoreGui

local main = Instance.new("Frame")
main.Name = "Main"
main.Parent = screenGui
main.Size = UDim2.new(0, 420, 0, 360)
main.Position = UDim2.new(0.5, -210, 0.15, 0)
main.BackgroundColor3 = Color3.fromRGB(12, 12, 12)
main.BorderSizePixel = 1
main.Active = true
main.Draggable = true

local topBar = Instance.new("Frame")
topBar.Parent = main
topBar.Size = UDim2.new(1, 0, 0, 32)
topBar.BackgroundColor3 = Color3.fromRGB(18, 110, 82)

local title = Instance.new("TextLabel")
title.Parent = topBar
title.BackgroundTransparency = 1
title.Position = UDim2.new(0, 8, 0, 0)
title.Size = UDim2.new(1, -90, 1, 0)
title.Font = Enum.Font.SourceSansBold
title.TextSize = 16
title.TextColor3 = Color3.new(1, 1, 1)
title.TextXAlignment = Enum.TextXAlignment.Left
title.Text = "CARRY SCANNER MANUAL | " .. scannerVersion

local closeButton = Instance.new("TextButton")
closeButton.Parent = topBar
closeButton.Size = UDim2.new(0, 60, 0, 22)
closeButton.Position = UDim2.new(1, -66, 0, 5)
closeButton.BackgroundColor3 = Color3.fromRGB(65, 30, 30)
closeButton.TextColor3 = Color3.new(1, 1, 1)
closeButton.Font = Enum.Font.SourceSansBold
closeButton.TextSize = 14
closeButton.Text = "CLOSE"

local status = Instance.new("TextLabel")
status.Parent = main
status.BackgroundTransparency = 1
status.Position = UDim2.new(0, 8, 0, 38)
status.Size = UDim2.new(1, -16, 0, 20)
status.Font = Enum.Font.SourceSans
status.TextSize = 15
status.TextColor3 = Color3.fromRGB(220, 220, 220)
status.TextXAlignment = Enum.TextXAlignment.Left
status.Text = "Scanner activo"

local buttonRow = Instance.new("Frame")
buttonRow.Parent = main
buttonRow.BackgroundTransparency = 1
buttonRow.Position = UDim2.new(0, 8, 0, 62)
buttonRow.Size = UDim2.new(1, -16, 0, 30)

local function makeButton(text, x, width, color)
    local button = Instance.new("TextButton")
    button.Parent = buttonRow
    button.Position = UDim2.new(0, x, 0, 0)
    button.Size = UDim2.new(0, width, 1, 0)
    button.BackgroundColor3 = color
    button.TextColor3 = Color3.new(1, 1, 1)
    button.Font = Enum.Font.SourceSansBold
    button.TextSize = 14
    button.Text = text
    return button
end

local toggleButton = makeButton("SCAN ON", 0, 82, Color3.fromRGB(50, 145, 90))
local armButton = makeButton("ARM 10s", 88, 82, Color3.fromRGB(45, 90, 150))
local markButton = makeButton("MARK", 176, 70, Color3.fromRGB(105, 80, 35))
local copyButton = makeButton("COPY", 252, 70, Color3.fromRGB(70, 70, 70))
local focusButton = makeButton("FOCUS", 328, 76, Color3.fromRGB(95, 55, 120))

local logBox = Instance.new("ScrollingFrame")
logBox.Parent = main
logBox.Position = UDim2.new(0, 8, 0, 100)
logBox.Size = UDim2.new(1, -16, 1, -108)
logBox.BackgroundColor3 = Color3.fromRGB(4, 4, 4)
logBox.ScrollBarThickness = 6
logBox.CanvasSize = UDim2.new(0, 0, 0, 0)

local logLayout = Instance.new("UIListLayout")
logLayout.Parent = logBox
logLayout.SortOrder = Enum.SortOrder.LayoutOrder

for index = 1, maxLogs do
    local label = Instance.new("TextLabel")
    label.Parent = logBox
    label.BackgroundTransparency = 1
    label.Size = UDim2.new(1, -4, 0, 14)
    label.Font = Enum.Font.Code
    label.TextSize = 12
    label.TextColor3 = Color3.new(1, 1, 1)
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Text = ""
    label.LayoutOrder = index
    uiLogs[index] = label
end

local function pushLog(message, color)
    local line = string.format("[%s] %s", nowString(), message)
    appendStored(line)
    for index = 1, maxLogs - 1 do
        uiLogs[index].Text = uiLogs[index + 1].Text
        uiLogs[index].TextColor3 = uiLogs[index + 1].TextColor3
    end
    uiLogs[maxLogs].Text = line
    uiLogs[maxLogs].TextColor3 = color or Color3.new(1, 1, 1)
    logBox.CanvasSize = UDim2.new(0, 0, 0, logLayout.AbsoluteContentSize.Y + 4)
    logBox.CanvasPosition = Vector2.new(0, math.max(0, logLayout.AbsoluteContentSize.Y))
end

local function log(tag, details, color)
    pushLog(string.format("[%s] %s", tostring(tag), tostring(details)), color)
end

local function describePrompt(prompt)
    local root = getRoot()
    local promptPos = nil
    local ok = pcall(function()
        local parent = prompt.Parent
        if parent:IsA("Attachment") then
            promptPos = parent.WorldPosition
        elseif parent:IsA("BasePart") then
            promptPos = parent.Position
        elseif parent:IsA("Model") and parent.PrimaryPart then
            promptPos = parent.PrimaryPart.Position
        end
    end)
    if not ok then
        promptPos = nil
    end
    local dist = root and promptPos and (root.Position - promptPos).Magnitude or -1
    return string.format(
        "%s | %s | en=%s | h=%.2f | d=%s",
        compactPath(prompt, 5),
        tostring(prompt.ActionText),
        tostring(prompt.Enabled),
        prompt.HoldDuration or -1,
        dist >= 0 and string.format("%.2f", dist) or "nil"
    )
end

local function getToolSnapshot()
    local backpack = player:FindFirstChildOfClass("Backpack")
    local character = player.Character
    local backpackCount = 0
    local heldTool = "-"

    local function collect(container, isCharacter)
        if not container then
            return
        end
        for _, child in ipairs(container:GetChildren()) do
            if child:IsA("Tool") then
                if isCharacter then
                    heldTool = child.Name
                else
                    backpackCount = backpackCount + 1
                end
            end
        end
    end

    collect(backpack, false)
    collect(character, true)
    return string.format("bp=%d held=%s", backpackCount, heldTool)
end

local function getCharacterSignature()
    local character = player.Character
    if not character then
        return "sin character"
    end
    local heldTool = "-"
    local carryModel = character:FindFirstChild("RenderedBrainrot") and "yes" or "no"
    for _, child in ipairs(character:GetChildren()) do
        if child:IsA("Tool") then
            heldTool = child.Name
        end
    end
    return string.format("carry=%s held=%s", carryModel, heldTool)
end

local function collectGuiTexts()
    if not includeGuiLogs then
        return ""
    end

    local results = {}
    local playerGui = player:FindFirstChildOfClass("PlayerGui")
    local seen = {}

    local function scan(root)
        if not root then
            return
        end
        for _, descendant in ipairs(root:GetDescendants()) do
            if (descendant:IsA("TextLabel") or descendant:IsA("TextButton")) and not isScannerGuiInstance(descendant) then
                local text = tostring(descendant.Text or "")
                local matched, keyword = containsKeyword(text)
                if matched and text ~= "" and not text:find("^%[") then
                    local entry = keyword .. "|" .. safePath(descendant) .. "|" .. text
                    if not seen[entry] then
                        seen[entry] = true
                        table.insert(results, entry)
                    end
                end
            end
        end
    end

    scan(playerGui)
    scan(CoreGui)
    table.sort(results)
    if #results > 8 then
        while #results > 8 do
            table.remove(results)
        end
    end
    return table.concat(results, " || ")
end

local function findNearestPrompt()
    local root = getRoot()
    if not root then
        return nil, nil
    end

    local bestPrompt = nil
    local bestDistance = math.huge
    for _, descendant in ipairs(workspace:GetDescendants()) do
        if descendant:IsA("ProximityPrompt") then
            local include = false
            if descendant.Name == "TakePrompt" then
                include = true
            else
                local matchedAction = containsKeyword(descendant.ActionText)
                local matchedObject = containsKeyword(descendant.ObjectText)
                include = matchedAction or matchedObject
            end
            if include then
                local promptPos = nil
                local ok = pcall(function()
                    local parent = descendant.Parent
                    if parent:IsA("Attachment") then
                        promptPos = parent.WorldPosition
                    elseif parent:IsA("BasePart") then
                        promptPos = parent.Position
                    elseif parent:IsA("Model") and parent.PrimaryPart then
                        promptPos = parent.PrimaryPart.Position
                    end
                end)
                if ok and promptPos then
                    local distance = (root.Position - promptPos).Magnitude
                    if distance < bestDistance then
                        bestDistance = distance
                        bestPrompt = descendant
                    end
                end
            end
        end
    end

    return bestPrompt, bestDistance
end

local function nearestPromptSnapshot()
    local prompt, distance = findNearestPrompt()
    if not prompt then
        return "sin prompt cercano"
    end
    return string.format("%.2f | %s", distance or -1, describePrompt(prompt))
end

local function getRootRuntimeSnapshot()
    local root = getRoot()
    local humanoid = getHumanoid()
    if not root then
        return "sin root"
    end

    local stateName = "nil"
    if humanoid then
        local ok, state = pcall(function()
            return humanoid:GetState()
        end)
        if ok and state then
            stateName = state.Name
        end
    end

    return string.format(
        "x=%.1f z=%.1f anc=%s vy=%.1f hp=%s %s",
        root.Position.X,
        root.Position.Z,
        tostring(root.Anchored),
        root.AssemblyLinearVelocity.Y,
        humanoid and string.format("%.1f/%.1f", humanoid.Health, humanoid.MaxHealth) or "nil",
        stateName
    )
end

local function getFocusRuntimeSnapshot()
    if not currentFocusPrompt then
        return "sin foco"
    end

    local parts = {"p=" .. describePrompt(currentFocusPrompt)}
    if currentFocusTarget then
        table.insert(parts, "t=" .. compactPath(currentFocusTarget, 4))
    end
    return table.concat(parts, " || ")
end

local function disconnectFocus()
    disconnectList(focusConnections)
    currentFocusPrompt = nil
    currentFocusTarget = nil
end

local function bindFocusTarget(prompt)
    disconnectFocus()
    if not prompt then
        log("FOCUS", "sin prompt para foco", Color3.fromRGB(255, 180, 80))
        return
    end

    local target = resolveFocusTarget(prompt)

    currentFocusPrompt = prompt
    currentFocusTarget = target

    log("FOCUS", "prompt=" .. describePrompt(prompt), Color3.fromRGB(170, 130, 255))
    if target then
        log("FOCUS", "target=" .. compactPath(target, 4), Color3.fromRGB(170, 130, 255))
    end

    table.insert(focusConnections, prompt.AttributeChanged:Connect(function(attribute)
        if closed or not observerEnabled then
            return
        end
        local value = nil
        pcall(function()
            value = prompt:GetAttribute(attribute)
        end)
        log("P_ATTR", attribute .. "=" .. tostring(value), Color3.fromRGB(120, 220, 255))
    end))

    table.insert(focusConnections, prompt.AncestryChanged:Connect(function(_, parent)
        if closed or not observerEnabled then
            return
        end
        log("P_ANCESTRY", compactPath(prompt, 4) .. " -> " .. safeName(parent), Color3.fromRGB(120, 220, 255))
    end))

    if target then
        table.insert(focusConnections, target.AttributeChanged:Connect(function(attribute)
            if closed or not observerEnabled then
                return
            end
            local value = nil
            pcall(function()
                value = target:GetAttribute(attribute)
            end)
            log("T_ATTR", attribute .. "=" .. tostring(value), Color3.fromRGB(255, 210, 110))
        end))

        table.insert(focusConnections, target.AncestryChanged:Connect(function(_, parent)
            if closed or not observerEnabled then
                return
            end
            log("T_ANCESTRY", compactPath(target, 4) .. " -> " .. safeName(parent), Color3.fromRGB(255, 210, 110))
        end))

        table.insert(focusConnections, target.DescendantAdded:Connect(function(descendant)
            if closed or not observerEnabled or not isArmed() then
                return
            end
            if isInterestingStructureChange(descendant) then
                log("T_ADD", descendant.ClassName .. " | " .. compactPath(descendant, 5), Color3.fromRGB(255, 210, 110))
            end
        end))

        table.insert(focusConnections, target.DescendantRemoving:Connect(function(descendant)
            if closed or not observerEnabled or not isArmed() then
                return
            end
            if isInterestingStructureChange(descendant) then
                log("T_REM", descendant.ClassName .. " | " .. compactPath(descendant, 5), Color3.fromRGB(255, 170, 90))
            end
        end))
    end
end

local function logBaselines(reason)
    local toolSnapshot = getToolSnapshot()
    if toolSnapshot ~= lastInventorySnapshot then
        lastInventorySnapshot = toolSnapshot
    end
    local characterSnapshot = getCharacterSignature()
    if characterSnapshot ~= lastCharacterSnapshot then
        lastCharacterSnapshot = characterSnapshot
    end
    lastPromptSnapshot = nearestPromptSnapshot()
    lastGuiSnapshot = collectGuiTexts()
    log("BASE", reason .. " | " .. toolSnapshot, Color3.fromRGB(120, 200, 120))
    log("BASE", characterSnapshot, Color3.fromRGB(120, 200, 120))
    log("BASE", lastPromptSnapshot, Color3.fromRGB(120, 200, 120))
    if lastGuiSnapshot ~= "" then
        log("BASE", "gui=" .. lastGuiSnapshot, Color3.fromRGB(120, 200, 120))
    end
end

local function armCapture(seconds)
    local prompt = findNearestPrompt()
    armedUntil = os.clock() + (seconds or armSecondsDefault)
    status.Text = string.format("ARMED %.1fs | haz el pickup manual ahora", armedUntil - os.clock())
    log("ARM", "captura armada " .. tostring(seconds or armSecondsDefault) .. "s", Color3.fromRGB(80, 170, 255))
    logBaselines("arm")
    bindFocusTarget(prompt)
end

local function bindCharacterHooks(character)
    if not character then
        return
    end

    addConnection(character.ChildAdded:Connect(function(child)
        if closed or not observerEnabled then
            return
        end
        if child:IsA("Tool") or isArmed() then
            log("CHAR+", child.ClassName .. " | " .. compactPath(child, 5), Color3.fromRGB(100, 255, 100))
        end
    end))

    addConnection(character.ChildRemoved:Connect(function(child)
        if closed or not observerEnabled then
            return
        end
        if child:IsA("Tool") or isArmed() then
            log("CHAR-", child.ClassName .. " | " .. compactPath(child, 5), Color3.fromRGB(255, 160, 100))
        end
    end))

    addConnection(character.DescendantAdded:Connect(function(descendant)
        if closed or not observerEnabled or not isArmed() then
            return
        end
        if isInterestingStructureChange(descendant) then
            log("DESC+", descendant.ClassName .. " | " .. compactPath(descendant, 5), Color3.fromRGB(110, 220, 255))
        end
    end))

    addConnection(character.DescendantRemoving:Connect(function(descendant)
        if closed or not observerEnabled or not isArmed() then
            return
        end
        if isInterestingStructureChange(descendant) then
            log("DESC-", descendant.ClassName .. " | " .. compactPath(descendant, 5), Color3.fromRGB(255, 170, 110))
        end
    end))

    addConnection(character.AttributeChanged:Connect(function(attribute)
        if closed or not observerEnabled or not isArmed() then
            return
        end
        local value = nil
        pcall(function()
            value = character:GetAttribute(attribute)
        end)
        log("C_ATTR", attribute .. "=" .. tostring(value), Color3.fromRGB(150, 220, 255))
    end))

    local humanoid = character:FindFirstChildOfClass("Humanoid")
    if humanoid then
        addConnection(humanoid.StateChanged:Connect(function(oldState, newState)
            if closed or not observerEnabled or not isArmed() then
                return
            end
            log("STATE", oldState.Name .. " -> " .. newState.Name, Color3.fromRGB(220, 220, 120))
        end))
        addConnection(humanoid.HealthChanged:Connect(function(health)
            if closed or not observerEnabled or not isArmed() then
                return
            end
            log("HP", string.format("%.1f/%.1f", health, humanoid.MaxHealth), Color3.fromRGB(255, 120, 120))
        end))
    end
end

local function bindBackpackHooks()
    local backpack = player:FindFirstChildOfClass("Backpack")
    if not backpack then
        return
    end

    addConnection(backpack.ChildAdded:Connect(function(child)
        if closed or not observerEnabled then
            return
        end
        if child:IsA("Tool") then
            log("BP+", safePath(child), Color3.fromRGB(100, 255, 100))
        elseif isArmed() then
            log("BP+", child.ClassName .. " | " .. safePath(child), Color3.fromRGB(130, 210, 255))
        end
    end))

    addConnection(backpack.ChildRemoved:Connect(function(child)
        if closed or not observerEnabled then
            return
        end
        if child:IsA("Tool") then
            log("BP-", safePath(child), Color3.fromRGB(255, 160, 100))
        elseif isArmed() then
            log("BP-", child.ClassName .. " | " .. safePath(child), Color3.fromRGB(255, 190, 120))
        end
    end))

    addConnection(backpack.AttributeChanged:Connect(function(attribute)
        if closed or not observerEnabled or not isArmed() then
            return
        end
        local value = nil
        pcall(function()
            value = backpack:GetAttribute(attribute)
        end)
        log("BP_ATTR", attribute .. "=" .. tostring(value), Color3.fromRGB(150, 220, 255))
    end))
end

local function bindWorldHooks()
    local folder = workspace:FindFirstChild("ActiveBrainrots")
    if not folder then
        log("WORLD", "ActiveBrainrots no encontrada", Color3.fromRGB(255, 170, 110))
        return
    end

    addConnection(folder.DescendantAdded:Connect(function(descendant)
        if closed or not observerEnabled then
            return
        end
        if isRelevantWorldChange(descendant) and isInterestingStructureChange(descendant) then
            log("WORLD+", descendant.ClassName .. " | " .. compactPath(descendant, 5), Color3.fromRGB(160, 210, 255))
        end
    end))

    addConnection(folder.DescendantRemoving:Connect(function(descendant)
        if closed or not observerEnabled then
            return
        end
        if isRelevantWorldChange(descendant) and isInterestingStructureChange(descendant) then
            log("WORLD-", descendant.ClassName .. " | " .. compactPath(descendant, 5), Color3.fromRGB(255, 180, 110))
        end
    end))
end

local function bindPromptHooks()
    addConnection(ProximityPromptService.PromptShown:Connect(function(prompt, inputType)
        if closed or not observerEnabled then
            return
        end
        local matched = prompt.Name == "TakePrompt" or containsKeyword(prompt.ActionText) or containsKeyword(prompt.ObjectText)
        if not matched and not isArmed() then
            return
        end
        log("PROMPT", "SHOWN | " .. describePrompt(prompt) .. " input=" .. tostring(inputType), Color3.fromRGB(110, 220, 255))
    end))

    addConnection(ProximityPromptService.PromptHidden:Connect(function(prompt)
        if closed or not observerEnabled then
            return
        end
        local matched = prompt.Name == "TakePrompt" or containsKeyword(prompt.ActionText) or containsKeyword(prompt.ObjectText)
        if not matched and not isArmed() then
            return
        end
        log("PROMPT", "HIDDEN | " .. describePrompt(prompt), Color3.fromRGB(255, 180, 110))
    end))

    addConnection(ProximityPromptService.PromptTriggered:Connect(function(prompt, who)
        if closed or not observerEnabled then
            return
        end
        local matched = prompt.Name == "TakePrompt" or containsKeyword(prompt.ActionText) or containsKeyword(prompt.ObjectText)
        if not matched and not isArmed() then
            return
        end
        log("PROMPT", "TRIGGERED | " .. describePrompt(prompt) .. " player=" .. tostring(who and who.Name or "nil"), Color3.fromRGB(100, 255, 100))
    end))

    addConnection(ProximityPromptService.PromptTriggerEnded:Connect(function(prompt, who)
        if closed or not observerEnabled then
            return
        end
        if not isArmed() then
            return
        end
        log("PROMPT", "TRIGGER_END | " .. describePrompt(prompt) .. " player=" .. tostring(who and who.Name or "nil"), Color3.fromRGB(255, 210, 110))
    end))

    addConnection(ProximityPromptService.PromptButtonHoldBegan:Connect(function(prompt, who)
        if closed or not observerEnabled then
            return
        end
        if not isArmed() then
            return
        end
        log("PROMPT", "HOLD_BEGIN | " .. describePrompt(prompt) .. " player=" .. tostring(who and who.Name or "nil"), Color3.fromRGB(255, 210, 110))
    end))

    addConnection(ProximityPromptService.PromptButtonHoldEnded:Connect(function(prompt, who)
        if closed or not observerEnabled then
            return
        end
        if not isArmed() then
            return
        end
        log("PROMPT", "HOLD_END | " .. describePrompt(prompt) .. " player=" .. tostring(who and who.Name or "nil"), Color3.fromRGB(255, 170, 110))
    end))
end

toggleButton.MouseButton1Click:Connect(function()
    observerEnabled = not observerEnabled
    toggleButton.Text = observerEnabled and "SCAN ON" or "SCAN OFF"
    toggleButton.BackgroundColor3 = observerEnabled and Color3.fromRGB(50, 145, 90) or Color3.fromRGB(95, 55, 55)
    status.Text = observerEnabled and "Scanner activo" or "Scanner pausado"
    log("FLOW", observerEnabled and "scanner activo" or "scanner pausado", Color3.fromRGB(180, 180, 255))
end)

armButton.MouseButton1Click:Connect(function()
    armCapture(armSecondsDefault)
end)

markButton.MouseButton1Click:Connect(function()
    log("MARK", "checkpoint manual", Color3.fromRGB(255, 220, 120))
    logBaselines("mark")
end)

copyButton.MouseButton1Click:Connect(function()
    if setclipboard then
        setclipboard(table.concat(storedLogs, "\n"))
        log("FLOW", "logs copiados al clipboard", Color3.fromRGB(120, 255, 120))
    else
        log("ERROR", "setclipboard no disponible", Color3.fromRGB(255, 120, 120))
    end
end)

focusButton.MouseButton1Click:Connect(function()
    local prompt = findNearestPrompt()
    bindFocusTarget(prompt)
end)

closeButton.MouseButton1Click:Connect(function()
    closed = true
    observerEnabled = false
    disconnectFocus()
    disconnectList(connections)
    screenGui:Destroy()
end)

local function refreshPassiveSnapshots()
    local inventorySnapshot = getToolSnapshot()
    if inventorySnapshot ~= lastInventorySnapshot then
        lastInventorySnapshot = inventorySnapshot
        log("INV", inventorySnapshot, Color3.fromRGB(120, 255, 120))
    end

    local characterSnapshot = getCharacterSignature()
    if isArmed() and characterSnapshot ~= lastCharacterSnapshot then
        lastCharacterSnapshot = characterSnapshot
        log("CHAR", characterSnapshot, Color3.fromRGB(120, 220, 255))
    end

    local rootSnapshot = getRootRuntimeSnapshot()
    if isArmed() and rootSnapshot ~= lastRootSnapshot then
        lastRootSnapshot = rootSnapshot
        log("ROOT", rootSnapshot, Color3.fromRGB(255, 210, 130))
    end

    local promptSnapshot = nearestPromptSnapshot()
    if promptSnapshot ~= lastPromptSnapshot then
        lastPromptSnapshot = promptSnapshot
        log("NEAR", promptSnapshot, Color3.fromRGB(180, 180, 255))
    end

    local focusRuntimeSnapshot = getFocusRuntimeSnapshot()
    if isArmed() and focusRuntimeSnapshot ~= lastFocusRuntimeSnapshot then
        lastFocusRuntimeSnapshot = focusRuntimeSnapshot
        log("FOCUS_RT", focusRuntimeSnapshot, Color3.fromRGB(210, 170, 255))
    end

    local guiSnapshot = collectGuiTexts()
    if guiSnapshot ~= lastGuiSnapshot then
        lastGuiSnapshot = guiSnapshot
        if guiSnapshot ~= "" then
            log("GUI", guiSnapshot, Color3.fromRGB(255, 210, 130))
        end
    end
end

bindCharacterHooks(getCharacter())
bindBackpackHooks()
bindWorldHooks()
bindPromptHooks()

addConnection(player.CharacterAdded:Connect(function(character)
    if closed then
        return
    end
    log("FLOW", "respawn -> " .. safePath(character), Color3.fromRGB(180, 180, 255))
    bindCharacterHooks(character)
    bindBackpackHooks()
end))

task.spawn(function()
    log("FLOW", "boot " .. scannerVersion, Color3.fromRGB(120, 255, 120))
    logBaselines("boot")
    while not closed do
        local activeArm = isArmed()
        if activeArm then
            status.Text = string.format("ARMED %.1fs | haz el pickup manual ahora", math.max(0, armedUntil - os.clock()))
        elseif observerEnabled then
            status.Text = "Scanner activo"
        else
            status.Text = "Scanner pausado"
        end

        if observerEnabled then
            refreshPassiveSnapshots()
        end

        task.wait(activeArm and 0.10 or 1.10)
    end
end)