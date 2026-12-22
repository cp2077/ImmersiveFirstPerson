package.path = "./?.lua;./?/init.lua;" .. package.path

local logs = {}
package.loaded["Modules/Helpers"] = {
    Log = function(message)
        logs[#logs + 1] = message
    end,
}

local writes = {}
local graphInspections = 0
local inputNamesCreated = 0
AnimationControllerComponent = {
    SetInputFloat = function(player, name, value)
        writes[#writes + 1] = { player = player, name = name, value = value }
    end,
}
CName = {
    new = function(value)
        inputNamesCreated = inputNamesCreated + 1
        return value
    end,
}

local lookAtWrites = {}
local interactionOffsets = {}
local interactionResets = 0
Game = {
    ImmersiveFirstPersonResetInteractionHeight = function()
        interactionResets = interactionResets + 1
    end,
}
local function playerWrapper(entityHash, graphStatus)
    return {
        GetEntityID = function()
            return { hash = entityHash }
        end,
        ImmersiveFirstPersonGetHeightGraphStatus = function()
            graphInspections = graphInspections + 1
            return graphStatus
        end,
        ImmersiveFirstPersonSetHeadLookAtEnabled = function(_, enabled)
            lookAtWrites[#lookAtWrites + 1] = enabled
            return true
        end,
        ImmersiveFirstPersonSetInteractionHeight = function(_, offset)
            interactionOffsets[#interactionOffsets + 1] = offset
        end,
    }
end

local function near(actual, expected, tolerance, label)
    if math.abs(actual - expected) > tolerance then
        error(("%s: expected %.6f, got %.6f"):format(label, expected, actual))
    end
end

local RuntimeHeight = require("Modules/RuntimeHeight")

assert(RuntimeHeight.IsCompatibilityPending(), "graph check should begin pending")
near(RuntimeHeight.GetEffectiveHeightCentimeters(), 0, 0.001, "initial neutral height")

-- CET may return a fresh Lua wrapper for the same native player every call.
-- The transition must still finish instead of restarting from zero.
for _ = 1, 10 do
    RuntimeHeight.Update(0.016, playerWrapper(42, 1), true, true, 200, nil)
end
near(RuntimeHeight.GetEffectiveHeightCentimeters(), 200, 0.001, "same-player wrapper transition")
near(writes[#writes].value, 1, 0.0001, "maximum graph input")
near(interactionOffsets[#interactionOffsets], 2.0, 0.0001, "maximum interaction compensation")
assert(RuntimeHeight.IsAvailable(), "compatible graph should be available")
assert(not RuntimeHeight.IsCompatibilityPending(), "compatible graph should not be pending")
assert(graphInspections == 1, "resolved graph contract should stop polling")
assert(inputNamesCreated == 1, "height input name should be cached")
near(RuntimeHeight.GetEstimatedHeightCentimeters(), 371, 0.001, "estimated maximum height")

RuntimeHeight.MarkDirty()
RuntimeHeight.Update(0.016, playerWrapper(42, 1), true, true, 200, nil)
assert(graphInspections == 1, "settings changes should not recheck a resolved graph")

RuntimeHeight.ResetPlayer()
assert(interactionResets > 0, "player reset must clear interaction compensation")
assert(RuntimeHeight.IsCompatibilityPending(), "new player should reset graph compatibility")
RuntimeHeight.Update(0.016, playerWrapper(43, 1), true, true, 200, nil)
assert(graphInspections == 2, "new player should receive a fresh graph check")

-- Suppression and restoration each complete through the same 100 ms blend.
for _ = 1, 10 do
    RuntimeHeight.Update(0.016, playerWrapper(42, 1), true, true, 200, "vehicle occupancy")
end
near(RuntimeHeight.GetEffectiveHeightCentimeters(), 0, 0.001, "suppressed height")
near(writes[#writes].value, 1 / 3, 0.0001, "suppressed graph input")
near(interactionOffsets[#interactionOffsets], 0, 0.0001, "suppressed interaction compensation")

for _ = 1, 10 do
    RuntimeHeight.Update(0.016, playerWrapper(42, 1), true, true, 200, nil)
end
near(RuntimeHeight.GetEffectiveHeightCentimeters(), 200, 0.001, "restored height")

for _ = 1, 10 do
    RuntimeHeight.Update(0.016, playerWrapper(42, 1), true, true, -100, nil)
end
near(RuntimeHeight.GetEffectiveHeightCentimeters(), -100, 0.001, "minimum height")
near(RuntimeHeight.GetEstimatedHeightCentimeters(), 71, 0.001, "estimated minimum height")
near(writes[#writes].value, 0, 0.0001, "minimum graph input")
near(interactionOffsets[#interactionOffsets], -1.0, 0.0001, "minimum interaction compensation")

-- Look-at redirection follows immersive view while the graph height has its
-- own switch; neither feature should implicitly disable the other.
for _ = 1, 10 do
    RuntimeHeight.Update(0.016, playerWrapper(42, 1), true, false, 14, nil)
end
near(RuntimeHeight.GetEffectiveHeightCentimeters(), 0, 0.001, "independently disabled height")
assert(lookAtWrites[#lookAtWrites] == true, "height toggle should preserve look-at redirection")

for _ = 1, 10 do
    RuntimeHeight.Update(0.016, playerWrapper(42, 1), false, true, 14, nil)
end
near(RuntimeHeight.GetEffectiveHeightCentimeters(), 14, 0.001, "preserved +14 cm height")
near(writes[#writes].value, 0.38, 0.0001, "preserved +14 cm graph input")
assert(lookAtWrites[#lookAtWrites] == false, "immersive toggle should disable look-at redirection")

RuntimeHeight.Update(0.2, playerWrapper(42, 1), false, true, 5.5, nil)
near(RuntimeHeight.GetEffectiveHeightCentimeters(), 5.5, 0.001, "fractional external offset")
near(interactionOffsets[#interactionOffsets], 0.055, 0.0001, "fractional interaction compensation")

RuntimeHeight.Update(1 / 60, playerWrapper(42, 1), true, true, 20, nil)
local moving = RuntimeHeight.GetEffectiveHeightCentimeters()
assert(moving > 5.5 and moving < 20, "height changes should blend rather than snap")
RuntimeHeight.Update(0, playerWrapper(42, 1), true, true, -20, nil)
near(RuntimeHeight.GetEffectiveHeightCentimeters(), moving, 0.001, "retargeting should preserve current height")
for _ = 1, 120 do
    RuntimeHeight.Update(1 / 60, playerWrapper(42, 1), true, true, -20, nil)
end
near(RuntimeHeight.GetEffectiveHeightCentimeters(), -20, 0.001, "retargeting should reach the new height")

RuntimeHeight.Shutdown(playerWrapper(42, 1))
near(writes[#writes].value, 1 / 3, 0.0001, "shutdown graph input")
near(interactionOffsets[#interactionOffsets], 0, 0.0001, "shutdown interaction compensation")
assert(lookAtWrites[#lookAtWrites] == false, "shutdown should disable look-at redirection")
assert(not RuntimeHeight.IsAvailable(), "shutdown must invalidate height compatibility")
assert(RuntimeHeight.IsCompatibilityPending(), "shutdown must require verification for the next player")
assert(graphInspections == 2, "settings and transitions should not recheck a resolved graph")

RuntimeHeight.ResetPlayer()
local writesBeforeIncompatible = #writes
RuntimeHeight.Update(0.2, playerWrapper(44, 4), true, true, 8, nil)
assert(not RuntimeHeight.IsAvailable(), "incompatible interaction evaluator must disable height")
assert(#writes == writesBeforeIncompatible, "incompatible interaction evaluator must not raise the player")

RuntimeHeight.ResetPlayer()
local oldPluginPlayer = playerWrapper(45, 1)
oldPluginPlayer.ImmersiveFirstPersonSetInteractionHeight = nil
RuntimeHeight.Update(0.2, oldPluginPlayer, true, true, 8, nil)
assert(not RuntimeHeight.IsAvailable(), "old native plugin must fail closed")
assert(#writes == writesBeforeIncompatible, "missing compensation control must not publish height")
near(RuntimeHeight.GetEffectiveHeightCentimeters(), 0, 0.001, "failed controls leave neutral height")

RuntimeHeight.ResetPlayer()
local mainOnlyPlayer = playerWrapper(46, 1)
mainOnlyPlayer.ImmersiveFirstPersonGetHeightGraphStatus = nil
local lookAtWritesBeforeMainOnly = #lookAtWrites
RuntimeHeight.Update(0.2, mainOnlyPlayer, true, true, 8, nil)
assert(RuntimeHeight.IsAddonMissing(), "missing native plugin should report the height add-on as missing")
assert(not RuntimeHeight.IsAvailable(), "missing height add-on must disable height")
assert(not RuntimeHeight.IsCompatibilityPending(), "missing height add-on should stop compatibility polling")
assert(lookAtWrites[#lookAtWrites] == true and #lookAtWrites > lookAtWritesBeforeMainOnly,
    "look-at redirection should work without the height add-on")
assert(#writes == writesBeforeIncompatible, "missing height add-on must not publish height")

RuntimeHeight.ResetPlayer()
local noRedscriptPlayer = playerWrapper(47, 1)
noRedscriptPlayer.ImmersiveFirstPersonSetHeadLookAtEnabled = nil
RuntimeHeight.Update(0.2, noRedscriptPlayer, true, true, 8, nil)
assert(not RuntimeHeight.IsAddonMissing(), "look-at failure must not report the height add-on as missing")
assert(RuntimeHeight.IsAvailable(), "look-at failure must not disable a compatible height add-on")

print(("RuntimeHeight tests passed (%d graph writes, %d log messages)"):format(#writes, #logs))
