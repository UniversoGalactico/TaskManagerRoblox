# Practical game examples

[Quick start](../README.md) · [API reference](API.md)

Each example is separate. Install the module first and put the example in a server Script. The first two demonstrate game lifecycle patterns; replace their illustrative gameplay work with your own logic.

## 1. End a match

Give each match its own scope. Register cleanup immediately after creating temporary objects. This demo creates a visible marker, moves it until the match ends, then removes it.

```lua
local TaskManager = require(game.ServerScriptService.TaskManagerRoblox)
local match = TaskManager.new({maxActive = 16})

local job, reason = match:spawn(function(ctx)
    local marker = Instance.new("Part")
    marker.Anchored = true
    marker.Position = Vector3.new(0, 5, 0)

    local registered = ctx:deferCleanup(function()
        marker:Destroy()
    end)
    if not registered then
        marker:Destroy()
        return
    end

    marker.Parent = workspace

    while not ctx:isCancelled() do
        marker.Position += Vector3.new(1, 0, 0)
        task.wait(0.25)
    end
end)
assert(job, reason)

task.wait(3) -- Replace with your match-end condition.
match:close()

-- Wait briefly for the task and cleanup to finish.
local deadline = os.clock() + 2
while not match:getStats().drained and os.clock() < deadline do
    task.wait()
end
if not match:getStats().drained then
    warn("Match cleanup is still running")
end
for _, failure in ipairs(match:getFailures()) do
    warn("Match task failed", failure.id, failure.error, failure.cleanupErrorCount)
end
```

The two-second observation window is not a hard timeout. Never reuse resources that may still be owned by an unfinished task.

## 2. Player session

Create a scope when a player joins. Close it when the player leaves. This example polls once per second and prints a heartbeat; it does not persist data.

```lua
local Players = game:GetService("Players")
local TaskManager = require(game.ServerScriptService.TaskManagerRoblox)
local sessions = {}

local function onPlayerAdded(player)
    if sessions[player] or player.Parent ~= Players then
        return
    end
    local scope = TaskManager.new({maxActive = 8})
    sessions[player] = scope

    local job, reason = scope:spawn(function(ctx)
        while not ctx:isCancelled() and player.Parent == Players do
            print("Session active:", player.UserId)
            task.wait(1)
        end
    end)
    if not job then
        warn("Could not start session:", reason)
        scope:close()
        sessions[player] = nil
    end
end

local function onPlayerRemoving(player)
    local scope = sessions[player]
    if scope then
        sessions[player] = nil
        scope:close()
    end
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)

for _, player in ipairs(Players:GetPlayers()) do
    onPlayerAdded(player)
end
```

The scope can outlive its entry in the sessions table until its tasks finish. If your session owns shared resources or saves, coordinate their final release with completion instead of assuming PlayerRemoving waits for cleanup. The two global player connections belong to the lifetime of the server script, not an individual session.

## 3. Interrupt an ability

This standalone example simulates pressing an ability button twice. It cancels the old ability and waits for its cleanup before starting another. The polling window is bounded, and a stuck previous ability causes the replacement to be rejected rather than overlapping it.

```lua
local TaskManager = require(game.ServerScriptService.TaskManagerRoblox)
local abilities = TaskManager.new({maxActive = 1})
local current
local replacing = false

local function activate()
    if replacing then
        return false, "busy"
    end
    replacing = true

    if current and not current:isDone() then
        current:cancel("replaced")
        local deadline = os.clock() + 1
        while not current:isDone() and os.clock() < deadline do
            task.wait()
        end
        if not current:isDone() then
            replacing = false
            return false, "previous-ability-still-running"
        end
    end
    if current and current:getState().cleanupErrorCount > 0 then
        replacing = false
        return false, "previous-cleanup-failed"
    end

    local job, reason = abilities:spawn(function(ctx)
        local effect = Instance.new("Part")
        effect.Anchored = true
        effect.CanCollide = false
        effect.Material = Enum.Material.Neon
        effect.Position = Vector3.new(0, 7, 0)

        if not ctx:deferCleanup(function() effect:Destroy() end) then
            effect:Destroy()
            return
        end
        effect.Parent = workspace

        local deadline = os.clock() + 2
        while not ctx:isCancelled() and os.clock() < deadline do
            task.wait(0.1)
        end
    end)
    current = job
    replacing = false
    return job ~= nil, reason
end

assert(activate())
task.wait(0.5)
local ok, reason = activate()
if not ok then warn(reason) end
task.wait(3)
abilities:close()
```

For a real game, use a separate scope per character or ability owner. Validate RemoteEvent requests on the server before calling this function. TaskManager is not an authorization or anti-cheat system. The replacement guard assumes one serial execution context.
