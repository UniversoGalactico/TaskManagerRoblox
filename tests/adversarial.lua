local T = require(_VERSION == 'Lua 5.4' and 'TaskManagerRoblox' or '../TaskManagerRoblox')
local checks=0
local function eq(a,b,label)
    checks=checks+1
    assert(a==b,(label or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b))
end
local function makeScheduler()
    local queue={}
    local function enqueue(fn) queue[#queue+1]=coroutine.create(fn) end
    local function tick(index)
        if #queue==0 then return false end
        local co=table.remove(queue,index or 1)
        local ok,err=coroutine.resume(co); assert(ok,err)
        if coroutine.status(co)~='dead' then queue[#queue+1]=co end
        return true
    end
    return enqueue,tick,queue
end
local defer,tick=makeScheduler()
local s=T.new({maxActive=2,defer=defer})
local foreign=T.new({defer=defer})
local a=assert(s:spawn(function() coroutine.yield() end))
local b=assert(foreign:spawn(function() end))
eq(a.cancel(b),false); eq(a:getState().cancelRequested,false)
eq(s.close(foreign),false); eq(s.spawn(foreign,function() end),nil)
eq(s.cancelAll(foreign),nil); eq(s:getStats().closed,false)
eq(s:getStats().queued,1); eq(a:isDone(),false)
local active=s:getActive(); eq(#active,1); eq(active[1].status,'Queued'); eq(active[1].id,a:getState().id)
active[1].status='tampered'; eq(s:getActive()[1].status,'Queued')

assert(tick()); eq(s:getStats().queued,0); eq(s:getStats().running,1)
eq(s:cancelAll(false),nil); eq(a:getState().cancelRequested,false)
eq(s:cancelAll('all'),1); eq(s:cancelAll(),0)
assert(tick()); assert(tick()); eq(a:isDone(),true); eq(a:getState().status,'Cancelled')
eq(s:getStats().closed,false); eq(s:getStats().active,0)
local c=assert(s:spawn(function() return 7 end)); tick(); eq(c:getState().status,'Succeeded')
local first=assert(s:spawn(function() coroutine.yield() end))
local second=assert(s:spawn(function() return 0 end))
local sorted=s:getActive(); eq(#sorted,2); eq(sorted[1].id,first:getState().id); eq(sorted[2].id,second:getState().id)
assert(first:cancel()); tick(); tick(); eq(#s:getActive(),0)
-- Protect argument/result boundaries and preserve trailing nils.
local args=table.create and table.create(256,1) or {}
for i=1,256 do args[i]=i end; args[256]=nil
local h=assert(s:spawn(function(ctx,...)
    eq(select('#',...),256); eq(select(255,...),255); eq(select(256,...),nil)
    return ...
end,table.unpack(args,1,256)))
tick(); eq(h:isDone(),true)
local result=table.pack(h:getResult()); eq(result.n,257); eq(result[256],255); eq(result[257],nil)
local no,why=s:spawn(function() end,table.unpack(args,1,257)); eq(no,nil); eq(why,'argument-limit'); eq(s:getStats().active,0)
local cleans=0
local excess=assert(s:spawn(function(ctx) assert(ctx:deferCleanup(function() cleans=cleans+1 end)); return table.unpack(args,1,257) end)); tick()
eq(excess:getState().status,'Failed'); eq(excess:getState().error,'result-limit'); eq(cleans,1)
-- Wrong coroutine cannot register cleanup, even while the owner is suspended.
local ctxRef,cleanupOrder={},{}
local hh=assert(s:spawn(function(ctx)
    ctxRef=ctx
    local allowed,why=ctx.deferCleanup({},function() end)
    eq(allowed,false); eq(why,'wrong-owner')
    assert(ctx:deferCleanup(function() cleanupOrder[#cleanupOrder+1]=1 end))
    coroutine.yield()
    assert(ctx:deferCleanup(function() cleanupOrder[#cleanupOrder+1]=2 end))
end)); tick()
local result2,reason2=ctxRef:deferCleanup(function() error('foreign cleanup ran') end)
eq(result2,false); eq(reason2,'wrong-thread')
local foreignContext={}; eq(ctxRef.deferCleanup(foreignContext,function() end),false)
assert(hh:cancel()); tick(); eq(hh:getState().status,'Cancelled'); eq(table.concat(cleanupOrder,','),'2,1')
eq(ctxRef:deferCleanup(function() end),false)
-- Inline and partial scheduling errors are rejected without executing payloads.
local called,retained=0,nil
local inline=T.new({defer=function(fn) retained=fn; fn() end})
local function body() called=called+1 end
local v,r,detail=inline:spawn(body); eq(v,nil); eq(r,'schedule-failed'); eq(detail,'scheduler-ran-inline'); retained(); eq(called,0)
eq(inline:getStats().scheduleFailed,1); eq(inline:getStats().active,0)
local partial=T.new({defer=function(fn) retained=fn; error('after queue') end})
local v2,r2=partial:spawn(body); eq(v2,nil); eq(r2,'schedule-failed'); retained(); retained(); eq(called,0)
eq(partial:getStats().scheduleFailed,1); eq(partial:getFailures()[1].status,'ScheduleFailed')
-- Failure history is bounded, detached, ordered by completion, and includes
-- cancelled tasks with cleanup failures. It does not retain result values.
local d2,t2=makeScheduler(); local f=T.new({defer=d2})
for i=1,40 do
    local num=i
    assert(f:spawn(function() error('body-'..num,0) end)); t2()
end
eq(f:getStats().failureCount,40); local failures=f:getFailures(); eq(#failures,32)
for i=1,32 do eq(failures[i].id,i+8); eq(failures[i].error,'body-'..(i+8)) end
failures[1].error='changed'; failures[1].cleanupErrors[1]='changed'; eq(f:getFailures()[1].error,'body-9'); eq(#f:getFailures()[1].cleanupErrors,0)
local cancelError=assert(f:spawn(function(ctx)
    assert(ctx:deferCleanup(function() error('cleanup failure',0) end)); coroutine.yield()
end)); t2(); assert(cancelError:cancel()); t2()
eq(cancelError:getState().status,'Cancelled'); eq(f:getStats().failureCount,41); eq(f:getFailures()[32].cleanupErrors[1],'cleanup failure')
-- Body error wins over a cancellation request; yielded cleanup is still active.
local precedence=assert(f:spawn(function(ctx)
    assert(ctx:deferCleanup(function() coroutine.yield() end))
    coroutine.yield(); error('body-wins',0)
end)); t2(); assert(precedence:cancel()); t2()
eq(precedence:getState().status,'Cleaning'); eq(precedence:isDone(),false)
local cleaningActive=f:getActive(); eq(#cleaningActive,1); eq(cleaningActive[1].status,'Cleaning'); eq(cleaningActive[1].error,'body-wins')
t2(); eq(precedence:getState().status,'Failed'); eq(precedence:getState().error,'body-wins')
local diagnostics=T.new({defer=d2})
for _,pair in ipairs({{false,'false'},{123,'123'},{string.rep('x',4096),string.rep('x',2048)},{function() end,'<function error>'}}) do
    local x=assert(diagnostics:spawn(function() error(pair[1],0) end)); t2(); eq(x:getState().error,pair[2])
end
local nilError=assert(diagnostics:spawn(function() error(nil,0) end)); t2(); eq(nilError:getState().error,'<nil error>')
-- Unknown configuration keys must not silently disable a limit.
eq(pcall(T.new,{defer=d2,maxActve=3}),false)

-- Differential model over independent job scripts. An arbitrary scheduler
-- chooses any suspended coroutine, so body/cleanup interleavings are covered.
local seed=197813
local function rand(n) seed=(seed*48271)%2147483647; return seed%n+1 end
local operations,counts=0,{Succeeded=0,Failed=0,Cancelled=0,ScheduleFailed=0}
for trial=1,1200 do
    local queue,entries={},{}
    local rejectSchedule=false
    local scope=T.new({maxActive=5,defer=function(fn)
        if rejectSchedule then error('scheduler rejection',0) end
        queue[#queue+1]=coroutine.create(fn)
    end})
    local modelQueue,closed,nextId={},false,0
    local totals={Succeeded=0,Failed=0,Cancelled=0,ScheduleFailed=0}
    local finishedFailures={}
    local function finish(e,phase)
        e.phase=phase; totals[phase]=totals[phase]+1; counts[phase]=counts[phase]+1
        if phase=='Failed' or phase=='ScheduleFailed' or e.cleanupError then finishedFailures[#finishedFailures+1]=e end
    end
    local function request(e,reason)
        if (e.phase~='Queued' and e.phase~='Running') or e.cancel then return false end
        e.cancel=true; e.reason=reason; return true
    end
    local function advance(e)
        if e.phase=='Queued' then
            if e.cancel then finish(e,'Cancelled'); return false end
            e.phase='Running'
        end
        if e.phase=='Running' then
            if e.bodyRemaining>0 then e.bodyRemaining=e.bodyRemaining-1; return true end
            e.phase='Cleaning'
            if e.bodyError then e.outcome='Failed'; e.error='body-error'
            elseif e.cancel then e.outcome='Cancelled' else e.outcome='Succeeded' end
        end
        if e.cleanupRemaining>0 then e.cleanupRemaining=e.cleanupRemaining-1; return true end
        e.cleanupError=e.willCleanupError
        if e.cleanupError and e.outcome=='Succeeded' then e.outcome='Failed' end
        finish(e,e.outcome); return false
    end
    local function runOne(index)
        local e=table.remove(modelQueue,index); local co=table.remove(queue,index)
        local keep=advance(e)
        local ok,err=coroutine.resume(co); assert(ok,err)
        eq(coroutine.status(co)~='dead',keep)
        if keep then queue[#queue+1]=co; modelQueue[#modelQueue+1]=e end
    end
    local function verify()
        local st=scope:getStats(); local q,r,c=0,0,0
        for _,e in ipairs(modelQueue) do
            if e.phase=='Queued' then q=q+1 elseif e.phase=='Running' then r=r+1 else c=c+1 end
        end
        eq(st.active,#modelQueue); eq(st.queued,q); eq(st.running,r); eq(st.cleaning,c)
        local active=scope:getActive(); eq(#active,#modelQueue)
        local expectedActive={}; for _,e in ipairs(modelQueue) do expectedActive[#expectedActive+1]=e end
        table.sort(expectedActive,function(a,b) return a.id<b.id end)
        for i,v in ipairs(active) do local e=expectedActive[i]; eq(v.id,e.id); eq(v.status,e.phase); eq(v.cancelRequested,e.cancel); eq(v.error,e.error) end
        eq(st.closed,closed); eq(st.drained,closed and #modelQueue==0)
        eq(st.succeeded,totals.Succeeded); eq(st.failed,totals.Failed); eq(st.cancelled,totals.Cancelled); eq(st.scheduleFailed,totals.ScheduleFailed)
        eq(st.failureCount,#finishedFailures)
        if #entries>0 then
            local e=entries[rand(#entries)]
            if e.h then
                local ss=e.h:getState(); eq(ss.id,e.id); eq(ss.status,e.phase); eq(ss.cancelRequested,e.cancel); eq(ss.cancelReason,e.reason)
                eq(e.h:isDone(),e.phase~='Queued' and e.phase~='Running' and e.phase~='Cleaning')
                if e.h:isDone() then
                    eq(ss.error,e.error); eq(#ss.cleanupErrors,e.cleanupError and 1 or 0)
                    local yes,value=e.h:getResult(); eq(yes,e.phase=='Succeeded')
                    eq(value,yes and e.id or e.phase)
                end
            end
        end
        local log=scope:getFailures(); eq(#log,math.min(32,#finishedFailures))
        for i,v in ipairs(log) do local e=finishedFailures[math.max(0,#finishedFailures-32)+i]; eq(v.id,e.id); eq(v.status,e.phase); eq(v.error,e.error); eq(#v.cleanupErrors,e.cleanupError and 1 or 0) end
    end
    for j=1,180 do
        local op=rand(20)
        if op<=8 then
            local e={phase='Queued',cancel=false,bodyRemaining=rand(3)-1,cleanupRemaining=rand(3)-1,bodyError=rand(5)==1,willCleanupError=rand(5)==1}
            local by,cy,be,ce=e.bodyRemaining,e.cleanupRemaining,e.bodyError,e.willCleanupError
            rejectSchedule=rand(8)==1
            local h,why=scope:spawn(function(ctx)
                assert(ctx:deferCleanup(function() for _=1,cy do coroutine.yield() end; if ce then error('cleanup-error',0) end end))
                for _=1,by do coroutine.yield() end
                if be then error('body-error',0) end
                return e.id
            end)
            if closed then eq(why,'closed')
            elseif #modelQueue==5 then eq(why,'capacity')
            else
                nextId=nextId+1; e.id=nextId
                if rejectSchedule then eq(h,nil); eq(why,'schedule-failed'); e.error='scheduler rejection'; finish(e,'ScheduleFailed')
                else assert(h); e.h=h; modelQueue[#modelQueue+1]=e end
                entries[#entries+1]=e
            end
            rejectSchedule=false
        elseif op<=10 and #entries>0 then
            local e=entries[rand(#entries)]
            if e.h then eq(e.h:cancel('single'),request(e,'single')) end
        elseif op==11 then
            local n=0; for _,e in ipairs(modelQueue) do if request(e,'all') then n=n+1 end end
            eq(scope:cancelAll('all'),n)
        elseif op==20 and j>150 then
            eq(scope:close(),not closed); closed=true
            for _,e in ipairs(modelQueue) do request(e,'scope-closed') end
        elseif #modelQueue>0 then runOne(rand(#modelQueue)) end
        verify(); operations=operations+1
    end
    while #modelQueue>0 do runOne(rand(#modelQueue)); verify() end
    eq(#queue,0)
end
assert(counts.Succeeded>0 and counts.Failed>0 and counts.Cancelled>0 and counts.ScheduleFailed>0)
print('ADVERSARIAL PASS: '..checks..' assertions; '..operations..' interleaved operations; '..counts.Succeeded..' succeeded, '..counts.Failed..' failed, '..counts.Cancelled..' cancelled, '..counts.ScheduleFailed..' schedule failures')
