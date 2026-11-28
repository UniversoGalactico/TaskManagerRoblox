# API reference — TaskManagerRoblox 1.0.0

[Back to quick start](../README.md) · [Game examples](EXAMPLES.md)

## Methods

| API | Behavior |
| --- | --- |
| `TaskManager.new({maxActive?, defer?})` | New scope. Default maxActive 64; range 1–1024. Default scheduler `task.defer`; outside Roblox supply `defer`. Throws for invalid or unknown options. |
| `scope:spawn(fn, ...)` | Returns a task handle, or nil and rejection reason. Body receives a context followed by supplied arguments. Maximum 256 arguments including nils. |
| `scope:cancelAll(reason?)` | Request cancellation of current queued/running tasks without closing admission. Returns count of newly requested cancellations or nil, reason for invalid input. |
| `scope:close()` | Permanently rejects new work and requests cancellation. Returns true on first close, false, `closed` thereafter. Does not wait for drain. |
| `scope:getStats()` | Detached counters: closed, active, maxActive, drained, queued, running, cleaning, succeeded, failed, cancelled, scheduleFailed, failureCount. |
| `scope:getActive()` | Detached active-task snapshots sorted by task ID. Includes up to four cleanup error messages per task and full cleanup error count. |
| `scope:getFailures()` | Latest 32 failure diagnostics in completion order (body, cleanup or scheduling failures). Up to four cleanup error messages per entry. |
| `handle:cancel(reason?)` | Requests cooperative cancellation once. Optional string up to 256 bytes; first accepted reason wins. |
| `handle:getState()` | Detached snapshot: id, status, cancelRequested, cancelReason, error, cleanupErrors, cleanupErrorCount. All cleanup errors for this task. |
| `handle:isDone()` | True only for terminal status, after cleanup has finished. |
| `handle:getResult()` | `true, ...` for successful results (including nils); otherwise `false, status`. Maximum 256 results. Objects are not deep copied. |
| `ctx:isCancelled()` | Boolean and optional reason. Check regularly and before side effects. |
| `ctx:deferCleanup(fn)` | Register up to 64 cleanup functions, only on the owning body coroutine while it is running. Reverse registration order. Returns false and reason if registration was rejected; caller must then release its own resource. |

Use `:` for methods. Task IDs are scoped, monotonically assigned at admission, including scheduling failures; they are not global identifiers. A scheduling failure returns `nil, "schedule-failed", detail` rather than a handle; its diagnostic is still visible. Other admission reasons include `closed`, `capacity`, `invalid-task`, `argument-limit`, `wrong-owner`.

## Lifecycle and cancellation

```
Queued ──> Running ──> Cleaning ──> Succeeded / Failed / Cancelled
   │
   ├──> Cancelled       (body skipped on delivery)
   └──> ScheduleFailed  (scheduler rejects admission)
```

- The active quota includes every queued, running and cleaning task. `active == queued + running + cleaning`.
- Queued cancellation drops body/argument references immediately, but the slot is held until callback delivery. This prevents unlimited accumulation of deferred callbacks through cancellation and resubmission.
- Running cancellation is cooperative: it sets a flag, not a thread interruption. A suspended `RBXScriptSignal:Wait()` does not wake just because cancellation was requested. Release the wait or design bounded polling if required. A body may still register cleanup after cancellation is requested, until it returns.
- Body failure (including exceeding the result limit) takes precedence over cancellation. A normally returning cancelled body becomes Cancelled. Otherwise it succeeds unless a cleanup fails.
- Cancellation closes at body return. All registered cleanups run LIFO, including after errors; cleanup may yield. A task stays active until cleanup returns. Cleanup failure turns success into Failed; existing Failed/Cancelled outcomes are preserved. Failed/cancelled results are discarded as early as possible.
- `drained` means **closed and zero active tasks**. An open scope with zero active tasks is idle, not drained. Close does not forcibly stop work. A task that never returns or a cleanup that never finishes can prevent drain.
- Diagnostics contain plain strings, truncated to 2,048 bytes per error, never arbitrary error objects. The ring includes Cancelled tasks with cleanup failures; `failureCount` counts diagnostic entries ever recorded, not just the Failed status counter. Handles retain up to 64 cleanup errors and successful results as long as you keep the handle. Drop unused handles.

## Boundaries

One serial execution context; no cross-Actor synchronization, `task.desynchronize`, or client-controlled functions. The module never calls `task.cancel` or `coroutine.close`, never spawns a hidden watchdog, and never promises forced timeouts. Untracked child coroutines are not supervised. Do not cancel the actual worker externally or rely on script destruction to finish cleanup. Use explicit owner teardown. Counts bound admissions and registrations, not user allocations or the size of objects returned by a body.

The optional `defer` function is a trusted scheduler for testing. It must enqueue callback delivery without yielding or running inline. Inline delivery is rejected without running the body; exceptions roll back admission, and later duplicate or rejected callbacks are harmless. If a scheduler loses an accepted callback, its queued slot is retained; the library cannot manufacture an acknowledgement. `task.spawn` is not an acceptable substitute for `task.defer`.

References for the scheduler contract: [Roblox task library](https://create.roblox.com/docs/reference/engine/libraries/task), [RBXScriptSignal](https://create.roblox.com/docs/reference/engine/datatypes/RBXScriptSignal), [Luau standard library](https://luau.org/library/).

