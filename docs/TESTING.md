# Testing TaskManagerRoblox

[Back to quick start](../README.md)

## Roblox Studio (no assets required)

1. Download [TaskManager_Studio_Test.rbxmx](https://github.com/UniversoGalactico/TaskManagerRoblox/releases/download/v1.0.0/TaskManager_Studio_Test.rbxmx).
2. In Explorer, right-click ServerScriptService and select Insert from File.
3. Import the model and press Play.
4. Check Output for `[TaskManager][FINAL] PASS | 9/9 Studio scenarios`.

Use a test place and remove the test folder afterward. The model includes its own module and test script; no other installation is required.

The maintainer reported all nine real Studio scenarios passed on rc.2 (full final log not supplied). The original model is preserved in [examples](../examples/TaskManager_Studio_Test_rc2.rbxmx). The 1.0.0 model changes only version metadata and its folder name. The harness covers actual deferred scheduling, signals, connections, Instance cleanup, 128 mixed tasks and a 1,024-task queue burst. Intentional exceptions are covered by CLI tests rather than the default Studio harness.

## Automated tests

The [v1.0.0 release CI](https://github.com/UniversoGalactico/TaskManagerRoblox/actions/runs/46086941711) completed successfully, including native Luau 0.748, portable Lua 5.4 and publication. Run the following from the repository root.

```sh
luau tests/run.lua
luau tests/adversarial.lua
luau tests/exhaustive.lua
luau tests/capacity.lua
luau tests/boundaries.lua
```

Portable tests (Lua 5.4):

```sh
lua5.4 tests/run.lua
lua5.4 tests/adversarial.lua
lua5.4 tests/exhaustive.lua
lua5.4 tests/capacity.lua
lua5.4 tests/boundaries.lua
lua5.4 tests/resource.lua
lua5.4 tests/mock_studio.lua
python3 tests/mutation.py --runner lua5.4
# Optional synthetic benchmark:
lua5.4 tests/benchmark.lua
```

Forced GC tests, scheduler mocks and the mutation runner use Lua 5.4. The benchmark does not measure Roblox server performance. See the [audit](../AUDIT.md) for the original measured results, finite test domains and trade-offs. No production load certification is claimed.
