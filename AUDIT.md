# TaskManagerRoblox rc.2 — technical audit

## Scope and verdict

This candidate improves rc.1 without introducing forced thread cancellation, hard deadlines, automatic retries, or hidden scheduler loops. The maintainer has since reported passing real Studio integration testing; native CLI remains a separate release gate. GuardUtils and other repositories are unchanged.

## Findings and fixes

| Finding | Correction |
| --- | --- |
| User argument unpacking was evaluated before the protected body call. | Protect unpacking and packing; enforce 256-value limits. |
| Queued cancellation retained captured objects until callback delivery. | Clear the payload immediately; retain the admission slot until acknowledgement. |
| A retained scheduler callback held its old scope and task data. | One-shot delivery clears its captured references, including scheduling rejection paths. |
| An escaped task context retained the task entry and its result. | Separate the cancellation token; detach owner and cleanup registrations on body return. |
| A different coroutine could register resources on a suspended body. | Require the owning coroutine for registration. |
| Failed or cancelled results could remain live during yielding cleanup. | Drop unusable results before cleanup, or immediately after the first cleanup failure. |
| Discarded handles hid task failures. | Bounded failure history, task IDs, active snapshots and phase counts. |
| Inline scheduler delivery could violate admission semantics. | Reject inline delivery without executing the payload; suppress duplicate or late rejected callbacks. |

## Intended invariants

- The active count equals queued + running + cleaning; the admission quota includes all three phases.
- A terminal task has no active slot and contributes to exactly one terminal counter. A scheduling failure contributes to ScheduleFailed even if a cancellation was requested during admission.
- A queued cancellation never executes the body. A duplicate callback cannot run the same body twice.
- The first accepted cancellation reason wins. Body errors outrank cancellation; cleanup errors do not replace existing Failed or Cancelled outcomes. Cleanup errors convert a successful body into a failed task.
- Each accepted cleanup executes at most once in reverse registration order, provided the worker returns and each cleanup finishes. No new registration is accepted during cleanup.
- Closing is absorbing for admissions. Drained is true only after closing and the last active task's termination.
- Snapshot arrays are detached. The failure ring keeps 32 records, at most four cleanup messages per record, and the full cleanup error count. No user objects are stored in the ring.

These contracts are tested over finite domains, not formally proved for arbitrary engine interactions.

## Reproducible results (Lua 5.4)

| Suite | Result |
| --- | --- |
| Original regression | 860,126 counted assertions; 100,000 model operations |
| Interleaved differential model | 13,240,047 counted assertions; 216,000 operations |
| Bounded exhaustive search | 512 two-task plans; 85,744 abstract states; 600,208 commands |
| Capacity | 16,384 tasks in 16 full scopes; 12,288 bodies and cleanups; plus 1,024 queued cancellations and duplicate deliveries |
| Configuration boundaries | 12,000 generated plans: 2,653 accepted, 9,347 rejected; reentrant scheduler and cleanup cases |
| Forced garbage collection | 9 scenarios, including 1,000 abandoned cyclic scopes |
| Studio harness simulation | 9 scenarios in each of 3 scheduler policies; 27 simulated scenario executions |
| Mutation audit | 39/39 syntactically valid deliberate regressions detected by directed or GC suites |

Mutation survivors during early iterations exposed omissions in test coverage (wrong-owner context vs wrong-thread rejection; retained rejected callbacks rooting sibling payloads). Additional cases distinguished them. All final mutants compile before execution; timeout is not counted as detection. The exhaustive state space uses at most two admissions and one body/cleanup suspension point per task; it is independent of the randomized model.

## Local performance comparison

`tests/benchmark.lua` compares five runs per candidate, using 102,400 synthetic admissions with a mix of success and queued cancellation. Observed median CPU time in this environment: rc.1 0.3232 s, rc.2 0.4106 s. That is about 27% more time for this workload. In a separate GC-controlled test, 1,024 queued tasks each captured an approximately 8 KiB string:

| Retained Lua heap increment | rc.1 | rc.2 |
| --- | ---: | ---: |
| Before cancellation | 9,232.1 KiB | 9,587.9 KiB |
| After cancellation, before delivery | 9,328.1 KiB | 1,127.9 KiB |
| After callback delivery, callbacks/handles retained | 9,328.1 KiB | 1,127.9 KiB |
| After dropping both | 28.2 KiB | 23.9 KiB |

These measurements are environment-specific Lua 5.4 measurements, not Roblox throughput, latency, or production memory guarantees. The memory reduction is workload-specific (~88% for this queued-payload case). The extra diagnostic work and ownership checks have a cost. No general speed improvement is claimed.

## Complexity and remaining risks

Admission, cancel, state transitions and `getStats` are expected constant-time operations, excluding user work and bounded error copies. `cancelAll` / `close` traverse active tasks; `getActive` sorts up to 1,024 detached snapshots; cleanup runs at most 64 user callbacks per task. Failure history is bounded by 32 records. User-owned payloads, successful results, closures and reachable graphs are not byte-bounded.

- The maintainer reported PASS for the supplied Studio integration test. Native Luau CI is configured; the prebuilt binary download was blocked in the original local environment.
- A body can ignore cancellation, block on a signal indefinitely, or be forcibly terminated by outside code. No cooperative supervisor can guarantee cleanup in those conditions. A cleanup can also remain suspended indefinitely.
- The module assumes serial execution and trusted function/scheduler inputs. It is not a sandbox or a cross-Actor synchronization primitive. Retaining successful handles retains their results; callers should drop unused handles.
- No live-server performance claim. The simulated Studio boundary is not an engine execution.

## Session timing

Monotonic clock measurement at package preparation: 586.26 seconds (9 min 46 s) since the initial environment inspection. No sleeps or artificial timing loops were used. This is elapsed session time, not CPU time.

## Subsequent Studio validation — 2026-11-27

The maintainer reported all nine Studio scenarios PASS for `TaskManager_Studio_Test_rc2.rbxmx`. The full Output log was not supplied. The exact module and test script from that model are included in this repository. The native Luau CLI gate remains separate. This is an integration check, not a production load guarantee.

## Promotion to 1.0.0

The rc.2 module tested in Studio has Git blob SHA `54a1edb4d01fcb256cb143b53efd7b7dacfb4241`. The v1.0.0 module changes only the version string and header; expected blob SHA `3452a70bc1d293c5dec958b96f40f94fb472ba11`. Both Studio models are included, with the original rc.2 model preserved for reproducibility. The release workflow checks the exact module blob and requires both native and portable test jobs to succeed on main before creating the public release. No independent production load guarantee is claimed.

## Release CI — v1.0.0

[Run 46086941711](https://github.com/UniversoGalactico/TaskManagerRoblox/actions/runs/46086941711) completed successfully: native Luau 0.748, portable Lua 5.4 and the gated release publication. [v1.0.0](https://github.com/UniversoGalactico/TaskManagerRoblox/releases/tag/v1.0.0) is public. Earlier statements about pending CI describe the historical rc.2 review, not the current release status.
