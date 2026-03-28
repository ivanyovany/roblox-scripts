--[[
ADVANCED_DIAGNOSTIC_SCANNER - Scanner Avanzado con Monitoreo en Tiempo Real
Más detallado y capaz de identifi car exactamente qué hace falta cada frame
]]

if not game:IsLoaded() then game.Loaded:Wait() end

local Players = game:GetService("Players")
local RS = game:GetService("RunService")
local LP = Players.LocalPlayer
local Char = LP.Character or LP.CharacterAdded:Wait()
local HR = Char:WaitForChild("HumanoidRootPart")

-- ============================================================================
-- HELPERS
-- ============================================================================
local function searchByPattern(searchTerm, limit)
    limit = limit or 50
    local results = {}
    for _, obj in pairs(game.Workspace:GetDescendants()) do
        if #results >= limit then break end
        if obj.Name:lower():find(searchTerm:lower()) then
            table.insert(results, obj)
        end
    end
    return results
end

local function getDistance(part1, part2)
    if not (part1 and part2) then return 999 end
    if not part1:IsA("BasePart") or not part2:IsA("BasePart") then return 999 end
    return (part1.Position - part2.Position).Magnitude
end

local function dumpTable(t, depth, maxDepth)
    depth = depth or 0
    maxDepth = maxDepth or 2
    if depth > maxDepth then return "..." end
    local indent = string.rep("  ", depth)
    local ret = "{\n"
    for k, v in pairs(t) do
        if type(v) == "string" then
            ret = ret .. indent .. "  " .. tostring(k) .. " = \"" .. v .. "\",\n"
        elseif type(v) == "number" or type(v) == "boolean" then
            ret = ret .. indent .. "  " .. tostring(k) .. " = " .. tostring(v) .. ",\n"
        elseif type(v) == "table" then
            ret = ret .. indent .. "  " .. tostring(k) .. " = " .. dumpTable(v, depth+1, maxDepth) .. ",\n"
        end
    end
    ret = ret .. indent .. "}"
    return ret
end

-- ============================================================================
-- ESCANEO PRINCIPAL
-- ============================================================================
local report = {}
report.Timestamp = tick()
report.Version = "AdvancedDiagnostic-2.0"

-- === BRAINROT DETECTION ===
print("\n[SEARCHING FOR BRAINROT...]")
report.Brainrot = {
    exact_name_matches = searchByPattern("brainrot", 20),
    entity_matches = searchByPattern("entity", 20),
    carry_matches = searchByPattern("carry", 20),
}

print("  Brainrot matches: " .. #report.Brainrot.exact_name_matches)
print("  Entity matches: " .. #report.Brainrot.entity_matches)
print("  Carry matches: " .. #report.Brainrot.carry_matches)

-- === PROMPTS ANALYSIS ===
print("\n[ANALYZING PROMPTS...]")
report.AllPrompts = {}
report.NearbyPrompts = {}
for _, prompt in pairs(game.Workspace:GetDescendants()) do
    if prompt:IsA("ProximityPrompt") then
        local parent = prompt.Parent
        local dist = getDistance(parent, HR)
        local data = {
            name = prompt.Name,
            parent = parent.Name,
            action = prompt.ActionText,
            hold = prompt.HoldDuration,
            max_dist = prompt.MaxActivationDistance,
            actual_dist = dist,
            enabled = prompt.Enabled,
            los_required = prompt.RequiresLineOfSight,
        }
        table.insert(report.AllPrompts, data)
        if dist < 150 then
            table.insert(report.NearbyPrompts, data)
        end
    end
end
print("  Total prompts: " .. #report.AllPrompts)
print("  Nearby prompts: " .. #report.NearbyPrompts)

-- === MODEL ANALYSIS ===
print("\n[SCANNING MODELS...]")
report.Models = {}
for _, model in pairs(game.Workspace:GetChildren()) do
    if model:IsA("Model") and not game.Players:FindFirstChild(model.Name) then
        local hum = model:FindFirstChildOfClass("Humanoid")
        local prompt = model:FindFirstChildOfClass("ProximityPrompt")
        if hum or prompt or model:FindFirstChildOfClass("WeldConstraint") then
            table.insert(report.Models, {
                name = model.Name,
                has_humanoid = hum ~= nil,
                humanoid_health = hum and hum.Health or 0,
                has_prompt = prompt ~= nil,
                children_count = #model:GetChildren(),
                main_part = model.PrimaryPart and model.PrimaryPart.Name or "NONE",
            })
        end
    end
end
print("  Important models: " .. #report.Models)

-- === HUMANOID DETECTION ===
print("\n[LOCATING HUMANOIDS...]")
report.Humanoids = {}
for _, obj in pairs(game.Workspace:GetDescendants()) do
    if obj:IsA("Humanoid") and obj.Parent ~= Char then
        local root = obj.Parent:FindFirstChildOfClass("BasePart")
        if root then
            local dist = getDistance(root, HR)
            if dist < 500 then
                table.insert(report.Humanoids, {
                    parent = obj.Parent.Name,
                    health = obj.Health,
                    max_health = obj.MaxHealth,
                    distance = dist,
                    seated = obj.Seated,
                    state = tostring(obj:GetState()),
                })
            end
        end
    end
end
print("  Humanoids near player: " .. #report.Humanoids)

-- === PLAYER STATE ===
print("\n[PLAYER STATE]")
report.PlayerState = {
    health = Char.Humanoid.Health,
    max_health = Char.Humanoid.MaxHealth,
    position = {x = HR.Position.X, y = HR.Position.Y, z = HR.Position.Z},
    velocity = {x = HR.Velocity.X, y = HR.Velocity.Y, z = HR.Velocity.Z},
}

-- === TOOLS/BACKPACK ===
print("\n[TOOLS & BACKPACK]")
report.Tools = {}
for _, tool in pairs(Char:GetChildren()) do
    if tool:IsA("Tool") or tool:IsA("Accessory") then
        table.insert(report.Tools, {name = tool.Name, class = tool.ClassName})
    end
end
for _, tool in pairs(LP.Backpack:GetChildren()) do
    table.insert(report.Tools, {name = tool.Name .. " [BP]", class = tool.ClassName})
end
print("  Total tools: " .. #report.Tools)

-- === SPECIAL PARTS/WELDS ===
print("\n[CHECKING WELDS & CONSTRAINTS]")
report.Connections = {}
for _, obj in pairs(game.Workspace:GetDescendants()) do
    if obj:IsA("WeldConstraint") or obj:IsA("Weld") or obj:IsA("Motor6D") then
        if getDistance(obj.Parent, HR) < 300 then
            local to_part = obj:IsA("WeldConstraint") and obj.Part0 or obj.Part1
            table.insert(report.Connections, {
                type = obj.ClassName,
                parent = obj.Parent.Name,
                to = to_part and to_part.Name or "?",
            })
        end
    end
end
print("  Welds/Constraints near: " .. #report.Connections)

-- === GERAR OUTPUTS ===
print("\n" .. string.rep("=", 100))
print("ADVANCED DIAGNOSTIC REPORT")
print(string.rep("=", 100))

print("\n[CRITICAL FINDINGS]")
if #report.Brainrot.exact_name_matches == 0 then
    print("  WARNING: NO BRAINROT OBJECTS FOUND!")
else
    print("  OK: Found " .. #report.Brainrot.exact_name_matches .. " brainrot object(s)")
end

if #report.NearbyPrompts == 0 then
    print("  WARNING: NO PROXIMITY PROMPTS NEARBY!")
else
    print("  OK: Found " .. #report.NearbyPrompts .. " nearby prompt(s)")
end

if #report.Humanoids == 0 then
    print("  WARNING: NO OTHER HUMANOIDS DETECTED!")
else
    print("  OK: Detected " .. #report.Humanoids .. " humanoid(s)")
end

print("\n[BRAINROT DETAILS]")
for i, br in pairs(report.Brainrot.exact_name_matches) do
    if i <= 5 then
        print("  " .. br.Name .. " (" .. br.ClassName .. ") -> " .. br.Parent.Name)
    end
end

print("\n[NEARBY PROMPTS]")
for i, p in pairs(report.NearbyPrompts) do
    print("  \"" .. p.action .. "\" @ " .. math.floor(p.actual_dist) .. "m (hold:" .. p.hold .. "s)")
end

print("\n[MODELS WITH HUMANOIDS/PROMPTS]")
for i, m in pairs(report.Models) do
    if i <= 10 then
        local info = m.name
        if m.has_humanoid then info = info .. " [HUM:" .. math.floor(m.humanoid_health) .. "hp]" end
        if m.has_prompt then info = info .. " [PROMPT]" end
        print("  " .. info)
    end
end

print("\n[NEARBY HUMANOIDS]")
for i, h in pairs(report.Humanoids) do
    if i <= 10 then
        print("  " .. h.parent .. " @ " .. math.floor(h.distance) .. "m | HP:" .. math.floor(h.health) .. "/" .. h.max_health)
    end
end

print("\n" .. string.rep("=", 100))
print("Report saved to: _G.AdvancedDiagnostics")
print(string.rep("=", 100) .. "\n")

_G.AdvancedDiagnostics = report
_G.ReportLastUpdate = tick()

print("[OK] Scan complete! Check _G.AdvancedDiagnostics for full data")
