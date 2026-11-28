# TaskManagerRoblox 1.0.0

First stable release of a small, dependency-free cooperative task scope manager for Roblox.

- Independent scopes, bounded admission, cooperative individual and group cancellation.
- LIFO cleanup (including yielding callbacks), captured errors, multiple return values and bounded diagnostics.
- Retained active and failure snapshots; cancellation releases queued payloads without releasing admission early.
- The maintainer reported 9/9 Studio integration scenarios PASS on rc.2. Version 1.0.0 changes only version metadata.
- Portable Lua 5.4 and native Luau 0.748 CI are required before this release is published. See AUDIT.md for evidence and limitations.

Install TaskManagerRoblox.lua as a ModuleScript in ServerScriptService. The Studio stress model is provided separately for testing; it is not a production dependency.

Cancellation is cooperative, not forced interruption. Always explicitly close scopes, allow tasks and cleanup to return, and check drained. No cross-Actor synchronization or production performance guarantee.

MIT license.
