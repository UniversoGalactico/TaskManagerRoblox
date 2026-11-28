-- Synthetic capacity test: counts task admissions, not Roblox frame throughput.
local T=require(_VERSION=='Lua 5.4' and 'TaskManagerRoblox' or '../TaskManagerRoblox')
local callbacks={}
local scope=T.new({maxActive=1024,defer=function(fn) callbacks[#callbacks+1]=fn end})
local handles={}; local executed=0
for i=1,1024 do handles[i]=assert(scope:spawn(function() executed=executed+1 end)) end
assert(scope:getStats().queued==1024)
assert(scope:spawn(function() end)==nil)
assert(scope:cancelAll('saturated')==1024)
for i=1,1024 do assert(scope:spawn(function() end)==nil) end
for i=1024,1,-1 do callbacks[i](); callbacks[i]() end
assert(executed==0 and scope:getStats().active==0 and scope:getStats().cancelled==1024)
for i,h in ipairs(handles) do assert(h:getState().id==i and h:isDone() and h:getState().cancelReason=='saturated') end
assert(scope:close() and scope:getStats().drained)

-- Interleave batches of independent scopes at their full admission quota.
-- Every job runs a body and a yielding LIFO cleanup; cancellation can occur
-- both before delivery and while the body is suspended.
local scopes,jobs,threads={}, {}, {}
local cleanups,bodies=0,0
local N,S=1024,16
for g=1,S do
    local s=T.new({maxActive=N,defer=function(fn) threads[#threads+1]=coroutine.create(fn) end})
    scopes[g]=s; jobs[g]={}
    for i=1,N do
        local order=0
        local h=assert(s:spawn(function(ctx)
            bodies=bodies+1
            assert(ctx:deferCleanup(function() assert(order==1); order=2; cleanups=cleanups+1 end))
            assert(ctx:deferCleanup(function() assert(order==0); order=1; coroutine.yield() end))
            coroutine.yield()
            if i%7==0 then error('body failure',0) end
            return g,i,nil
        end))
        jobs[g][i]={handle=h,order=function() return order end}
        if i%4==0 then assert(h:cancel('queued')) end
    end
end
local function resume(co)
    local ok,err=coroutine.resume(co); assert(ok,err)
end
for i=#threads,1,-1 do resume(threads[i]) end
for g,s in ipairs(scopes) do
    assert(s:getStats().queued==0 and s:getStats().running==768 and s:getStats().cancelled==256)
    for i=1,N do if i%4~=0 and i%3==0 then assert(jobs[g][i].handle:cancel('running')) end end
end
for _,co in ipairs(threads) do if coroutine.status(co)~='dead' then resume(co) end end
for _,s in ipairs(scopes) do
    assert(s:getStats().cleaning==768 and s:getStats().running==0)
    assert(s:close() and not s:getStats().drained)
    assert(s:cancelAll()==0)
end
for i=#threads,1,-1 do local co=threads[i]; if coroutine.status(co)~='dead' then resume(co) end end
local successful,failed,cancelled=0,0,0
for g,s in ipairs(scopes) do
    local a,b,c=0,0,0
    for i,job in ipairs(jobs[g]) do
        local h=job.handle
        local expected
        if i%4==0 then expected='Cancelled'; assert(job.order()==0)
        else
            assert(job.order()==2)
            if i%7==0 then expected='Failed' elseif i%3==0 then expected='Cancelled' else expected='Succeeded' end
        end
        assert(h:getState().status==expected and h:isDone())
        if expected=='Failed' then b=b+1
        elseif expected=='Cancelled' then c=c+1
        else a=a+1; local result=table.pack(h:getResult()); assert(result.n==4 and result[1] and result[2]==g and result[3]==i and result[4]==nil) end
    end
    local st=s:getStats(); assert(st.active==0 and st.drained and st.succeeded==a and st.failed==b and st.cancelled==c)
    assert(st.failureCount==b and #s:getFailures()==math.min(32,b))
    successful,failed,cancelled=successful+a,failed+b,cancelled+c
end
assert(bodies==S*768 and cleanups==bodies and successful+failed+cancelled==S*N)
print('CAPACITY PASS: '..S*N..' interleaved tasks in '..S..' full scopes; '..bodies..' bodies, '..cleanups..' cleanups; '..successful..' succeeded, '..failed..' failed, '..cancelled..' cancelled; 1024 extra cancelled callbacks and duplicate deliveries')
