# Changelog

## 1.0.0

- First stable release gated on successful native Luau and portable CI.
- Maintainer-reported real Studio stress validation of rc.2 (9/9).
- Version metadata updated; core behavior unchanged.
- Publish standalone module, importable Studio test and integration documentation.

## 0.1.0-rc.2

- Protect argument unpack and result packing; enforce 256-value argument/result limits.
- Reject unknown options and accidental wrong-owner mutating method calls.
- Release queued payloads immediately on cancellation; release callback references after delivery or failed admission.
- Isolate context cancellation token from handle/results; reject cleanup registration by non-owning coroutines.
- Discard unsuccessful results before yielding cleanup, including when a cleanup failure makes success impossible.
- Defend against inline and duplicate scheduler callbacks and exceptions after enqueueing.
- Add `cancelAll`, `isDone`, active phase counters, scoped task IDs, detached active-task diagnostics and bounded failure history.
- Expand portable tests with interleaved differential model, finite exhaustive model, capacity stress, GC, mutation testing and simulated Studio script. Native Luau CI configured but pending actual run.
- Expand importable Studio stress script to nine scenarios, including 1,024 deferred callbacks; actual Studio verification pending.

## 0.1.0-rc.1

Initial cooperative scopes, cancellation, LIFO cleanup, handle state/results and capacity limits.
