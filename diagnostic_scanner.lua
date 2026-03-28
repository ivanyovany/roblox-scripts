--[[
DIAGNOSTIC_SCANNER - Scanner Completo para Identificar Información Faltante del Autofarm
Recopila TODA la información relevante para diagnosticar por qué el autofarm no agarra bien
]]

if not game:IsLoaded() then game.Loaded:Wait() end

local Players = game:GetService("Players")
local LP = Players.LocalPlayer
local Char = LP.Character or LP.CharacterAdded:Wait()
local HR = Char:WaitForChild("HumanoidRootPart")

local Diagnostics = {}

-- ============================================================================
-- 1. INFORMACIÓN BÁSICA WORKSPACE Y JUGADOR
-- ============================================================================
Diagnostics.Workspace = {
    TotalDescendants = #game.Workspace:GetDescendants(),
    PlayerCount = #Players:GetPlayers(),
    CurrentPlayer = LP.Name,
}

-- ============================================================================
-- 2. BÚSQUEDA DE OBJETOS BRAINROT (TARGET PRINCIPAL)
-- ============================================================================
Diagnostics.BrainrotObjects = {}
local brainrotCount = 0
for _, obj in pairs(game.Workspace:GetDescendants()) do
    local name = obj.Name:lower()
    if name:find("brainrot") or name:find("entity") or name:find("carry") or name:find("farmable") then
        brainrotCount = brainrotCount + 1
        if brainrotCount <= 10 then
            table.insert(Diagnostics.BrainrotObjects, {
                Name = obj.Name,
                ClassName = obj.ClassName,
                Parent = obj.Parent.Name,
                IsModel = obj:IsA("Model"),
                HasHumanoid = obj:FindFirstChildOfClass("Humanoid") ~= nil,
            })
        end
    end
end
Diagnostics.BrainrotObjects.Count = brainrotCount

-- ============================================================================
-- 3. PROMPTS DE PROXIMIDAD
-- ============================================================================
Diagnostics.ProximityPrompts = {}
local promptCount = 0
for _, prompt in pairs(game.Workspace:GetDescendants()) do
    if prompt:IsA("ProximityPrompt") then
        promptCount = promptCount + 1
        if promptCount <= 15 then
            local parent = prompt.Parent
            local dist = parent:IsA("BasePart") and (parent.Position - HR.Position).Magnitude or 999
            table.insert(Diagnostics.ProximityPrompts, {
                Name = prompt.Name,
                Parent = parent.Name,
                ActionText = prompt.ActionText,
                HoldDuration = prompt.HoldDuration,
                MaxActivationDistance = prompt.MaxActivationDistance,
                Distance = math.floor(dist * 100) / 100,
                Enabled = prompt.Enabled,
            })
        end
    end
end
Diagnostics.ProximityPrompts.Count = promptCount

-- ============================================================================
-- 4. HUMANOIDES CERCANOS (Entidades Detectadas)
-- ============================================================================
Diagnostics.NearbyHumanoids = {}
for _, obj in pairs(game.Workspace:GetDescendants()) do
    if obj:IsA("Humanoid") and obj.Parent ~= Char then
        local root = obj.Parent:FindFirstChildOfClass("BasePart")
        if root then
            local dist = (root.Position - HR.Position).Magnitude
            if dist < 300 then
                table.insert(Diagnostics.NearbyHumanoids, {
                    Parent = obj.Parent.Name,
                    Health = math.floor(obj.Health * 10) / 10,
                    MaxHealth = obj.MaxHealth,
                    Distance = math.floor(dist * 100) / 100,
                })
            end
        end
    end
end

-- ============================================================================
-- 5. MODELOS CON CONFIGURACIÓN ESPECIAL
-- ============================================================================
Diagnostics.SpecialModels = {}
for _, model in pairs(game.Workspace:GetChildren()) do
    if model:IsA("Model") and not game.Players:FindFirstChild(model.Name) then
        local childCount = #model:GetChildren()
        if childCount > 0 then
            table.insert(Diagnostics.SpecialModels, {
                Name = model.Name,
                ChildCount = childCount,
                HasHumanoid = model:FindFirstChildOfClass("Humanoid") ~= nil,
                HasProximityPrompt = model:FindFirstChildOfClass("ProximityPrompt") ~= nil,
                HasWeld = model:FindFirstChildOfClass("WeldConstraint") ~= nil,
            })
        end
    end
end

-- ============================================================================
-- 6. ESTADO ACTUAL DEL PERSONAJE
-- ============================================================================
Diagnostics.CurrentCharacterState = {
    Health = Char.Humanoid.Health,
    MaxHealth = Char.Humanoid.MaxHealth,
    Position = {x = math.floor(HR.Position.X*100)/100, y = math.floor(HR.Position.Y*100)/100, z = math.floor(HR.Position.Z*100)/100},
    Velocity = {x = math.floor(HR.Velocity.X*10)/10, y = math.floor(HR.Velocity.Y*10)/10, z = math.floor(HR.Velocity.Z*10)/10},
    Grounded = math.abs(HR.Velocity.Y) < 0.5,
}

-- ============================================================================
-- MOSTRAR REPORTE EN CONSOLA
-- ============================================================================
print("\n" .. string.rep("=", 90))
print(" " .. string.rep(" ", 30) .. "DIAGNOSTIC REPORT")  
print(string.rep("=", 90))

print("\n[WORKSPACE INFO]")
print("  Total Descendants: " .. Diagnostics.Workspace.TotalDescendants)
print("  Players: " .. Diagnostics.Workspace.PlayerCount)

print("\n[BRAINROT OBJECTS FOUND: " .. Diagnostics.BrainrotObjects.Count .. "]")
for i, obj in pairs(Diagnostics.BrainrotObjects) do
    if i ~= "Count" then
        local addInfo = ""
        if obj.HasHumanoid then addInfo = " [+HUM]" end
        print("  " .. i .. ". " .. obj.Name .. " (" .. obj.ClassName .. ")" .. addInfo)
        print("     -> Parent: " .. obj.Parent)
    end
end

print("\n[PROXIMITY PROMPTS FOUND: " .. Diagnostics.ProximityPrompts.Count .. "]")
local count = 0
for i, p in pairs(Diagnostics.ProximityPrompts) do
    if i ~= "Count" then
        count = count + 1
        if count <= 10 then
            print("  " .. count .. ". \"" .. p.ActionText .. "\" @ " .. p.Distance .. "m (MaxDist: " .. p.MaxActivationDistance .. ")")
            print("     -> Hold: " .. p.HoldDuration .. "s | Parent: " .. p.Parent)
        end
    end
end

print("\n[NEARBY HUMANOIDS: " .. #Diagnostics.NearbyHumanoids .. "]")
for i, hum in pairs(Diagnostics.NearbyHumanoids) do
    print("  " .. i .. ". " .. hum.Parent .. " - HP: " .. hum.Health .. "/" .. hum.MaxHealth .. " @ " .. hum.Distance .. "m")
end

print("\n[CHARACTER STATE]")
print("  Health: " .. Diagnostics.CurrentCharacterState.Health .. "/" .. Diagnostics.CurrentCharacterState.MaxHealth)
print("  Position: " .. Diagnostics.CurrentCharacterState.Position.x .. ", " .. Diagnostics.CurrentCharacterState.Position.y .. ", " .. Diagnostics.CurrentCharacterState.Position.z)
print("  Grounded: " .. tostring(Diagnostics.CurrentCharacterState.Grounded))

print("\n[SPECIAL MODELS]")
for i, model in pairs(Diagnostics.SpecialModels) do
    local info = " (Children: " .. model.ChildCount .. ")"
    if model.HasHumanoid then info = info .. " [+Humanoid]" end
    if model.HasProximityPrompt then info = info .. " [+Prompt]" end
    if model.HasWeld then info = info .. " [+Weld]" end
    print("  " .. i .. ". " .. model.Name .. info)
end

print("\n" .. string.rep("=", 90))
print("Data saved to: _G.DiagnosticsData")
print(string.rep("=", 90) .. "\n")

_G.DiagnosticsData = Diagnostics
