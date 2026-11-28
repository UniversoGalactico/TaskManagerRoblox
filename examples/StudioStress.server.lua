-- Put the folder into ServerScriptService and run Play. No assets required.
local T = require(script.Parent.TaskManagerRoblox)
local function waitUntil(predicate, label)
    local deadline = os.clock() + 15
    while not predicate() do
        assert(os.clock() < deadline, "Timeout: " .. label)
        task.wait()
    end
end
local function terminal(handle)
    local phase = handle:getState().status
    return phase == "Succeeded" or phase == "Failed" or phase == "Cancelled"
end
local passed = 0
local function pass(label)
    passed = passed + 1
    print("[TaskManager][PASS] " .. label)
end
print("[TaskManager] " .. T.VERSION .. " | actual Roblox task.defer scheduler")

local scope = T.new({maxActive=2})
local order = {}
local a = assert(scope:spawn(function(ctx, first, second, third)
    assert(first==1 and second==nil and third==3)
    assert(ctx:deferCleanup(function() order[#order+1]=1 end))
    assert(ctx:deferCleanup(function() order[#order+1]=2 end))
    task.wait()
    return "ok",nil,17
end,1,nil,3))
local b = assert(scope:spawn(function() error("Queued cancellation executed the body") end))
local rejected,reason = scope:spawn(function() end)
assert(rejected==nil and reason=="capacity")
assert(a:getState().status=="Queued")
assert(b:cancel("before-start"))
waitUntil(function() return terminal(a) and terminal(b) end,"queued tasks")
assert(a:getState().status=="Succeeded" and b:getState().status=="Cancelled")
local ok,x,y,z=a:getResult(); assert(ok and x=="ok" and y==nil and z==17)
assert(table.concat(order,",")=="2,1")
assert(scope:getStats().active==0)
pass("Deferred admission, capacity, queued cancellation, nil results and LIFO cleanup")

local live = T.new()
local resource, connection, ctxRef
local signal = Instance.new("BindableEvent")
local seen=0
local h=assert(live:spawn(function(ctx)
    ctxRef=ctx
    resource=Instance.new("Folder")
    resource.Name="TaskManagerTemporaryResource"
    resource.Parent=workspace
    assert(ctx:deferCleanup(function() resource:Destroy() end))
    connection=signal.Event:Connect(function() seen=seen+1 end)
    assert(ctx:deferCleanup(function() connection:Disconnect() end))
    while not ctx:isCancelled() do task.wait() end
    local cancelled,why=ctx:isCancelled()
    assert(cancelled and why=="scope-closed")
end))
waitUntil(function() return connection~=nil end,"live resources")
signal:Fire(); waitUntil(function() return seen==1 end,"real signal")
assert(live:close()); assert(live:spawn(function() end)==nil)
waitUntil(function() return live:getStats().drained end,"scope drain")
assert(h:getState().status=="Cancelled" and not connection.Connected and resource.Parent==nil)
assert(ctxRef:deferCleanup(function() end)==false)
signal:Fire(); task.wait(); assert(seen==1); signal:Destroy()
pass("Cooperative cancellation and real Instance/connection cleanup")

local slow=T.new({maxActive=1})
local release=false
local cleaning=assert(slow:spawn(function(ctx)
    assert(ctx:deferCleanup(function() while not release do task.wait() end end))
end))
waitUntil(function() return cleaning:getState().status=="Cleaning" end,"cleanup yielded")
assert(slow:getStats().active==1 and cleaning:cancel()==false)
assert(slow:close()); assert(not slow:getStats().drained)
release=true
waitUntil(function() return slow:getStats().drained end,"cleanup completed")
assert(cleaning:getState().status=="Succeeded")
pass("Yielding cleanup holds capacity; close drains honestly")

local burst=T.new({maxActive=128})
local handles={}
local bodies,cleanups=0,0
for i=1,128 do
    local k=i
    handles[i]=assert(burst:spawn(function(ctx)
        bodies=bodies+1
        assert(ctx:deferCleanup(function() cleanups=cleanups+1 end))
        if k%3==0 then task.wait() end
        return k
    end))
    if i%2==0 then assert(handles[i]:cancel()) end
end
assert(burst:getStats().active==128)
waitUntil(function() return burst:getStats().active==0 end,"128 tasks")
local stats=burst:getStats()
assert(stats.succeeded==64 and stats.cancelled==64 and stats.failed==0)
assert(bodies==64 and cleanups==64)
for i,h2 in ipairs(handles) do
    if i%2==0 then assert(h2:getState().status=="Cancelled")
    else local success,result=h2:getResult(); assert(success and result==i) end
end
assert(burst:close() and burst:getStats().drained)
pass("128 deferred tasks; 64 cancelled before execution; exact result/cleanup counts")

local independentA,independentB=T.new(),T.new()
local aa=assert(independentA:spawn(function() return 1 end))
local bb=assert(independentB:spawn(function() return 2 end))
assert(independentA:close())
waitUntil(function() return terminal(aa) and terminal(bb) end,"scope isolation")
assert(aa:getState().status=="Cancelled" and bb:getState().status=="Succeeded")
pass("Independent scopes")
-- Cancellation does not magically wake a coroutine waiting on a signal.
-- Explicitly release the wait to let cooperative cleanup finish.
local waiting=T.new({maxActive=1})
local gate=Instance.new("BindableEvent")
local gateEntered,gateCleaned=false,false
local w=assert(waiting:spawn(function(ctx)
    assert(ctx:deferCleanup(function() gateCleaned=true end))
    gateEntered=true
    gate.Event:Wait()
    assert(ctx:isCancelled())
end))
waitUntil(function() return gateEntered end,"signal wait")
assert(waiting:close())
assert(w:getState().status=="Running" and waiting:getStats().running==1)
assert(not waiting:getStats().drained and not w:isDone())
gate:Fire()
waitUntil(function() return waiting:getStats().drained end,"signal released")
assert(gateCleaned and w:getState().status=="Cancelled")
gate:Destroy()
pass("Real signal wait: cancellation does not falsely report drain")

local reusable=T.new({maxActive=4})
local handedContext,entered
local running=assert(reusable:spawn(function(ctx)
    handedContext=ctx; entered=true
    while not ctx:isCancelled() do task.wait() end
    assert(ctx:deferCleanup(function() end))
end))
waitUntil(function() return entered end,"context owner")
local registered,why=handedContext:deferCleanup(function() end)
assert(not registered and why=="wrong-thread")
local before=reusable:getActive()
assert(#before==1 and before[1].status=="Running" and before[1].id==running:getState().id)
before[1].status="fake"; assert(reusable:getActive()[1].status=="Running")
local queued=assert(reusable:spawn(function() error("Cancelled queued body executed") end))
assert(reusable:cancelAll("reset")==2 and reusable:cancelAll()==0)
assert(not reusable:getStats().closed)
waitUntil(function() return reusable:getStats().active==0 end,"cancelAll")
assert(running:getState().cancelReason=="reset" and queued:getState().status=="Cancelled")
local after=assert(reusable:spawn(function() return 23 end))
waitUntil(function() return after:isDone() end,"reuse")
local good,value=after:getResult(); assert(good and value==23)
assert(reusable:close())
pass("Foreign coroutine rejected, detached diagnostics, cancelAll and scope reuse")

-- No deliberate thrown error: malformed scheduler and oversize results return
-- diagnostic failures normally, so Studio's debugger need not be changed.
local calls,late=0,nil
local wrong=T.new({defer=function(fn) late=fn; fn() end})
local invalid,kind,detail=wrong:spawn(function() calls=calls+1 end)
assert(not invalid and kind=="schedule-failed" and detail=="scheduler-ran-inline")
late(); assert(calls==0 and wrong:getStats().active==0)
assert(wrong:getFailures()[1].status=="ScheduleFailed")
local tooMany=T.new({maxActive=4})
local cleanups=0
local completionOrder={}
local values={}
for i=1,257 do values[i]=i end
local rejectedArgs,rejectedWhy=tooMany:spawn(function() end,table.unpack(values,1,257))
assert(rejectedArgs==nil and rejectedWhy=="argument-limit")
for batch=1,10 do
    local pending={}
    for index=1,4 do
        local ticket=(batch-1)*4+index
        pending[#pending+1]=assert(tooMany:spawn(function(ctx)
            assert(ctx:deferCleanup(function()
                cleanups=cleanups+1
                completionOrder[#completionOrder+1]=ticket
            end))
            return table.unpack(values,1,257)
        end))
    end
    waitUntil(function() return tooMany:getStats().active==0 end,"oversized results")
    for _,job in ipairs(pending) do assert(job:getState().status=="Failed" and job:getState().error=="result-limit") end
end
local failures=tooMany:getFailures()
assert(tooMany:getStats().failureCount==40 and #failures==32)
for i,entry in ipairs(failures) do assert(entry.id==completionOrder[i+8]) end
assert(cleanups==40); failures[1].error="fake"; assert(tooMany:getFailures()[1].error=="result-limit")
pass("Admission failure and bounded error history without intentional exceptions")

-- Exercise the advertised queue limit using actual Roblox deferred callbacks.
local capacity=T.new({maxActive=1024})
local executed=0
local peak={}
for i=1,1024 do
    peak[i]=assert(capacity:spawn(function() executed=executed+1 end))
end
local extra,extraWhy=capacity:spawn(function() end)
assert(extra==nil and extraWhy=="capacity" and capacity:getStats().queued==1024)
assert(capacity:cancelAll()==1024)
assert(capacity:getStats().active==1024)
assert(capacity:close())
waitUntil(function() return capacity:getStats().drained end,"1024 queued callbacks")
assert(executed==0 and capacity:getStats().cancelled==1024 and #capacity:getActive()==0)
for _,job in ipairs(peak) do assert(job:isDone() and job:getState().status=="Cancelled") end
pass("1,024 queued tasks, overflow rejected, zero cancelled bodies executed")

print("[TaskManager][FINAL] PASS | " .. passed .. "/9 Studio scenarios")
