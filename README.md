# TaskManagerRoblox

[![Tests](https://github.com/UniversoGalactico/TaskManagerRoblox/actions/workflows/tests.yml/badge.svg)](https://github.com/UniversoGalactico/TaskManagerRoblox/actions/workflows/tests.yml) [v1.0.0](https://github.com/UniversoGalactico/TaskManagerRoblox/releases/tag/v1.0.0) · [MIT](LICENSE) · [Español](docs/GUIA_ES.md)

**Stop tasks and clean up resources when a match, character or player session ends.**

A match ends, but an NPC spawning loop keeps running. A player leaves, but their background task keeps a reference to them. TaskManager helps prevent these problems by grouping tasks and giving you one place to request cancellation and register cleanup.

It works with Roblox's existing `task` library. One ModuleScript, no dependencies.

## Install

1. Download [TaskManagerRoblox.lua](https://github.com/UniversoGalactico/TaskManagerRoblox/releases/download/v1.0.0/TaskManagerRoblox.lua).
2. Create a **ModuleScript** called `TaskManagerRoblox` inside `ServerScriptService`.
3. Paste the downloaded code into it.

Only this module is needed in your game.

## Try it in 30 seconds

Create a separate server **Script** in ServerScriptService and paste this example:

```lua
local TaskManager = require(game.ServerScriptService.TaskManagerRoblox)
local scope = TaskManager.new()

local job, reason = scope:spawn(function(ctx)
    while not ctx:isCancelled() do
        print("Task is running")
        task.wait(0.5)
    end
end)

assert(job, reason)
task.wait(2)
scope:close() -- Request all tasks to stop
```

The message repeats for about two seconds, then the loop stops the next time it checks cancellation. A **scope** is simply a group of tasks that belong to the same game object or activity.

## Common operations

| I want to... | Use |
| --- | --- |
| Create a group of tasks | `TaskManager.new()` |
| Start a task | `scope:spawn(function(ctx) ... end)` |
| Check whether to stop | `ctx:isCancelled()` |
| Register cleanup | `ctx:deferCleanup(fn)` |
| Cancel one task | `job:cancel()` |
| Cancel current tasks, keep group open | `scope:cancelAll()` |
| End a group permanently | `scope:close()` |
| Check whether all cleanup is finished | `scope:getStats().drained` (after close) |
| Inspect task errors | `scope:getFailures()` |

**Important:** cancellation is cooperative. It requests a stop; it does not kill a thread or wake a blocked signal wait. Tasks must check the flag and return. Registered cleanup runs when the task returns or throws, provided cleanup itself can finish. Always handle rejected spawns and cleanup registrations.

## Real game examples

- [End a match and remove its temporary objects](docs/EXAMPLES.md#1-end-a-match).
- [Stop a player's background tasks when they leave](docs/EXAMPLES.md#2-player-session).
- [Interrupt and replace an ability safely](docs/EXAMPLES.md#3-interrupt-an-ability).

## Learn more

| Guide | Purpose |
| --- | --- |
| [API reference](docs/API.md) | Exact contracts, options, return values and lifecycle |
| [Testing](docs/TESTING.md) | Importable Studio test and reproducible CI commands |
| [Technical audit](AUDIT.md) | Evidence, trade-offs and limitations |
| [Spanish guide](docs/GUIA_ES.md) | Instalación y ejemplos en español |
| [Integration guidance](AGENTS.md) | Rules for developers and coding assistants |

Roblox Studio: the maintainer reported 9/9 scenarios passed on rc.2. Native Luau 0.748 and portable Lua 5.4 [release CI](https://github.com/UniversoGalactico/TaskManagerRoblox/actions/runs/46086941711) passed. Version 1.0.0 differs from rc.2 only in version metadata. These checks do not guarantee performance in live games.

MIT license. Use, modify and redistribute under the terms of [LICENSE](LICENSE).
