# Integration guidance for developers and coding agents

Use the standalone TaskManagerRoblox.lua as a server ModuleScript. Read README.md for installation, docs/API.md for exact contracts, docs/EXAMPLES.md for game patterns, and AUDIT.md for validation scope.

- Create a scope per lifetime owner (match, player session, character, subsystem).
- Call scope:spawn with a trusted function; check rejection and retain only needed handles.
- Register cleanup immediately after acquiring resources. If registration fails, release that resource yourself.
- Check ctx:isCancelled before side effects and regularly while looping. Signal waits do not automatically wake on cancellation.
- Close the scope explicitly on owner teardown and confirm getStats().drained before treating cleanup as complete.
- Do not externally cancel worker threads or assume close is synchronous. A body or cleanup may yield indefinitely.
- Do not substitute task.spawn for the default deferred scheduler, and do not use this module for Parallel Luau synchronization or untrusted client requests.
- Keep mutation tests and resource tests portable Lua 5.4; the native CLI workflow covers the five core suites. Run the actual Studio model before engine-specific changes are released.

Avoid unrelated APIs and hidden background loops. Preserve the documented lifecycle and bounded diagnostics.
