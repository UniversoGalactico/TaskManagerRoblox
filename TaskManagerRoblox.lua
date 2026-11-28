-- TaskManagerRoblox 0.1.0-rc.2 | cooperative task scopes for Roblox.
local TaskManager = { VERSION = "0.1.0-rc.2" }
local unpackValues = table.unpack
local MAX_ACTIVE, MAX_CLEANUPS, MAX_VALUES, FAILURE_LIMIT = 1024, 64, 256, 32
local DIAGNOSTIC_CLEANUPS = 4

local function integer(n, lo, hi)
    return type(n) == "number" and n >= lo and n <= hi and n % 1 == 0
end

-- Do not invoke arbitrary __tostring methods while processing failures.
local function describe(value)
    if type(value) == "string" then return string.sub(value, 1, 2048) end
    if type(value) == "number" or type(value) == "boolean" then return tostring(value) end
    return "<" .. type(value) .. " error>"
end

local function validReason(reason)
    return reason == nil or (type(reason) == "string" and #reason <= 256)
end

local function cancel(e, reason)
    if e.status ~= "Queued" and e.status ~= "Running" then return false, "not-cancellable" end
    local token = e.token
    if token.cancelRequested then return false, "not-cancellable" end
    if not validReason(reason) then return false, "invalid-reason" end
    token.cancelRequested, token.cancelReason = true, reason or "cancelled"
    -- A queued callback still owns its admission slot until delivery, but
    -- cancellation can immediately release the user's closure and arguments.
    if e.status == "Queued" then e.payload = nil end
    return true
end

local function copyErrors(errors, limit)
    local copy = {}
    for i = 1, math.min(#errors, limit or #errors) do copy[i] = errors[i] end
    return copy
end

local function snapshot(e, limit)
    return {
        id = e.id, status = e.status, cancelRequested = e.token.cancelRequested,
        cancelReason = e.token.cancelReason, error = e.error,
        cleanupErrors = copyErrors(e.cleanupErrors, limit),
        cleanupErrorCount = #e.cleanupErrors,
    }
end

local function handleFor(e)
    local handle = {}
    function handle:cancel(reason)
        if not rawequal(self, handle) then return false, "wrong-owner" end
        return cancel(e, reason)
    end
    function handle:getState() return snapshot(e) end
    function handle:getResult()
        if e.status ~= "Succeeded" then return false, e.status end
        return true, unpackValues(e.result, 1, e.result.n)
    end
    function handle:isDone()
        return e.status ~= "Queued" and e.status ~= "Running" and e.status ~= "Cleaning"
    end
    return handle
end

-- Context retains only a small cancellation token after the task returns,
-- never the handle, result, scope, or completed cleanup functions.
local function contextFor(token)
    local context = {}
    function context:isCancelled() return token.cancelRequested, token.cancelReason end
    function context:deferCleanup(fn)
        if not rawequal(self, context) then return false, "wrong-owner" end
        local cleanups = token.cleanups
        if not cleanups then return false, "not-running" end
        if not rawequal(coroutine.running(), token.owner) then return false, "wrong-thread" end
        if type(fn) ~= "function" then return false, "invalid-cleanup" end
        if #cleanups >= MAX_CLEANUPS then return false, "cleanup-limit" end
        cleanups[#cleanups + 1] = fn
        return true
    end
    return context
end

local function transition(s, e, status)
    s.phases[e.status] = s.phases[e.status] - 1
    e.status = status
    if s.phases[status] ~= nil then
        s.phases[status] = s.phases[status] + 1
    else
        s.active[e] = nil
        s.activeCount = s.activeCount - 1
        s.totals[status] = s.totals[status] + 1
        if status == "Failed" or status == "ScheduleFailed" or #e.cleanupErrors > 0 then
            s.failureCount = s.failureCount + 1
            s.failures[(s.failureCount - 1) % FAILURE_LIMIT + 1] = snapshot(e, DIAGNOSTIC_CLEANUPS)
        end
    end
end

local function execute(s, e)
    if e.status ~= "Queued" then return end
    local payload = e.payload
    e.payload = nil
    if e.token.cancelRequested then
        transition(s, e, "Cancelled")
        return
    end
    transition(s, e, "Running")
    local token = e.token
    token.cleanups, token.owner = {}, coroutine.running()
    -- Protect argument unpacking and result packing as well as the body.
    local ok, values = pcall(function()
        return table.pack(payload.fn(contextFor(token), unpackValues(payload.args, 1, payload.args.n)))
    end)
    payload = nil
    local status
    if not ok then
        e.error = describe(values); status = "Failed"
    elseif values.n > MAX_VALUES then
        e.error = "result-limit"; status = "Failed"
    elseif token.cancelRequested then
        status = "Cancelled"
    else
        status = "Succeeded"
    end
    if status ~= "Succeeded" then values = nil end
    -- No new registrations or cancellation after the body has returned.
    local cleanups = token.cleanups
    token.cleanups, token.owner = nil, nil
    transition(s, e, "Cleaning")
    for i = #cleanups, 1, -1 do
        local cleanup = cleanups[i]
        cleanups[i] = nil
        local cleanOK, err = pcall(cleanup)
        if not cleanOK then
            e.cleanupErrors[#e.cleanupErrors + 1] = describe(err)
            -- A failed cleanup makes a successful body outcome impossible.
            -- Release results now, even if a later cleanup remains suspended.
            if status == "Succeeded" then status, values = "Failed", nil end
        end
    end
    if status == "Succeeded" then e.result = values end
    transition(s, e, status)
end

-- Trusted scheduler must defer callback, without yielding or inline execution.
-- Default: Roblox task.defer. A callback that is retained by the scheduler
-- releases its scope/entry references when delivered or admission fails.
function TaskManager.new(options)
    if options == nil then options = {} end
    assert(type(options) == "table" and getmetatable(options) == nil, "Invalid options")
    for key in pairs(options) do
        assert(key == "maxActive" or key == "defer", "Unknown option")
    end
    local limit = options.maxActive
    if limit == nil then limit = 64 end
    assert(integer(limit, 1, MAX_ACTIVE), "Invalid maxActive")
    local scheduler = options.defer
    if scheduler == nil and task ~= nil then scheduler = task.defer end
    assert(type(scheduler) == "function", "Expected deferred scheduler")
    local s = {
        closed = false, active = {}, activeCount = 0, limit = limit, nextId = 0,
        phases = {Queued = 0, Running = 0, Cleaning = 0},
        totals = {Succeeded = 0, Failed = 0, Cancelled = 0, ScheduleFailed = 0},
        failures = {}, failureCount = 0,
    }
    local scope = {}
    function scope:spawn(fn, ...)
        if not rawequal(self, scope) then return nil, "wrong-owner" end
        if s.closed then return nil, "closed" end
        if type(fn) ~= "function" then return nil, "invalid-task" end
        if s.activeCount >= s.limit then return nil, "capacity" end
        if select("#", ...) > MAX_VALUES then return nil, "argument-limit" end
        s.nextId = s.nextId + 1
        local e = {id = s.nextId, status = "Queued", token = {cancelRequested = false},
            payload = {fn = fn, args = table.pack(...)}, cleanupErrors = {}}
        s.active[e] = true; s.activeCount = s.activeCount + 1
        s.phases.Queued = s.phases.Queued + 1
        local pendingScope, pendingEntry = s, e
        local ready, inline = false, false
        local ok, err = pcall(scheduler, function()
            if not ready then inline = true; return end
            local currentScope, currentEntry = pendingScope, pendingEntry
            pendingScope, pendingEntry = nil, nil
            if currentEntry then execute(currentScope, currentEntry) end
        end)
        if not ok or inline then
            pendingScope, pendingEntry = nil, nil
            e.payload = nil
            e.error = inline and "scheduler-ran-inline" or describe(err)
            transition(s, e, "ScheduleFailed")
            return nil, "schedule-failed", e.error
        end
        ready = true
        return handleFor(e)
    end
    function scope:cancelAll(reason)
        if not rawequal(self, scope) then return nil, "wrong-owner" end
        if not validReason(reason) then return nil, "invalid-reason" end
        local count = 0
        for e in pairs(s.active) do
            if cancel(e, reason) then count = count + 1 end
        end
        return count
    end
    function scope:close()
        if not rawequal(self, scope) then return false, "wrong-owner" end
        if s.closed then return false, "closed" end
        s.closed = true
        for e in pairs(s.active) do cancel(e, "scope-closed") end
        return true
    end
    function scope:getStats()
        return {
            closed = s.closed, active = s.activeCount, maxActive = s.limit,
            drained = s.closed and s.activeCount == 0,
            queued = s.phases.Queued, running = s.phases.Running, cleaning = s.phases.Cleaning,
            succeeded = s.totals.Succeeded, failed = s.totals.Failed,
            cancelled = s.totals.Cancelled, scheduleFailed = s.totals.ScheduleFailed,
            failureCount = s.failureCount,
        }
    end
    -- Detached diagnostics; no task handles, functions or payload objects.
    function scope:getActive()
        local result = {}
        for e in pairs(s.active) do
            result[#result + 1] = snapshot(e, DIAGNOSTIC_CLEANUPS)
        end
        table.sort(result, function(a, b) return a.id < b.id end)
        return result
    end
    function scope:getFailures()
        local result = {}
        for i = math.max(1, s.failureCount - FAILURE_LIMIT + 1), s.failureCount do
            local entry = s.failures[(i - 1) % FAILURE_LIMIT + 1]
            result[#result + 1] = {
                id = entry.id, status = entry.status, cancelRequested = entry.cancelRequested,
                cancelReason = entry.cancelReason, error = entry.error,
                cleanupErrors = copyErrors(entry.cleanupErrors), cleanupErrorCount = entry.cleanupErrorCount,
            }
        end
        return result
    end
    return scope
end

return TaskManager
