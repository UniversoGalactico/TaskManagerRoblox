local T = require(_VERSION == 'Lua 5.4' and 'TaskManagerRoblox' or '../TaskManagerRoblox')
local checks = 0
local function eq(a,b)
    checks=checks+1; assert(a==b, tostring(a)..' ~= '..tostring(b))
end
local function scheduler()
    local queue={}
    local function defer(fn) queue[#queue+1]=coroutine.create(fn) end
    local function tick()
        local co=table.remove(queue,1); if not co then return false end
        local ok,err=coroutine.resume(co); assert(ok,err)
        if coroutine.status(co)~='dead' then queue[#queue+1]=co end
        return true
    end
    return defer,tick,queue
end
local defer,tick=scheduler()
local s=T.new({maxActive=2,defer=defer})
local order={}
local a=assert(s:spawn(function(ctx,x,y,z)
    eq(x,1); eq(y,nil); eq(z,3)
    assert(ctx:deferCleanup(function() order[#order+1]=1 end))
    assert(ctx:deferCleanup(function() order[#order+1]=2; coroutine.yield() end))
    coroutine.yield()
    eq(ctx:isCancelled(),false)
    return 'ok',nil,42
end,1,nil,3))
local b=assert(s:spawn(function() error('cancelled queued task executed') end))
eq(s:getStats().active,2); eq(s:spawn(function() end),nil)
eq(a:getState().status,'Queued'); eq(a:getResult(),false)
assert(b:cancel('skip')); eq(b:cancel(),false)
tick(); eq(a:getState().status,'Running'); tick(); eq(b:getState().status,'Cancelled')
tick(); eq(a:getState().status,'Cleaning'); eq(a:cancel(),false); eq(s:getStats().active,1)
tick(); eq(a:getState().status,'Succeeded'); eq(table.concat(order,','),'2,1')
local ok,x,y,z=a:getResult(); eq(ok,true); eq(x,'ok'); eq(y,nil); eq(z,42)
eq(s:getStats().active,0); eq(s:getStats().cancelled,1); eq(s:getStats().succeeded,1)
assert(s:close()); eq(s:getStats().drained,true); eq(s:spawn(function() end),nil)
-- Cancellation while yielded, late cleanup, cleanup failure and error precedence.
local d,step=scheduler(); local c=T.new({defer=d}); local cleaned=0; local context
local h=assert(c:spawn(function(ctx)
    context=ctx; assert(ctx:deferCleanup(function() cleaned=cleaned+1 end)); coroutine.yield()
    local cancelled,reason=ctx:isCancelled(); eq(cancelled,true); eq(reason,'scope-closed')
    assert(ctx:deferCleanup(function() cleaned=cleaned+1 end))
end))
step(); assert(c:close()); eq(c:getStats().drained,false); step()
eq(h:getState().status,'Cancelled'); eq(cleaned,2); eq(c:getStats().drained,true)
eq(context:deferCleanup(function() end),false)
local errscope=T.new({defer=d})
local hostile=setmetatable({}, {__tostring=function() error('must not call') end})
local failing=assert(errscope:spawn(function(ctx)
    assert(ctx:deferCleanup(function() cleaned=cleaned+1 end))
    assert(ctx:deferCleanup(function() error(hostile) end))
    error(hostile)
end))
step(); local f=failing:getState(); eq(f.status,'Failed'); eq(f.error,'<table error>'); eq(f.cleanupErrors[1],'<table error>'); eq(cleaned,3)
f.cleanupErrors[1]='tampered'; eq(failing:getState().cleanupErrors[1],'<table error>')
local cleanupOnly=assert(errscope:spawn(function(ctx) assert(ctx:deferCleanup(function() error('cleanup failed') end)) end))
step(); eq(cleanupOnly:getState().status,'Failed')
local failedScheduler=T.new({defer=function() error('unavailable') end})
local bad,reason=failedScheduler:spawn(function() end); eq(bad,nil); eq(reason,'schedule-failed'); eq(failedScheduler:getStats().active,0); eq(failedScheduler:getStats().scheduleFailed,1)
local cap=assert(errscope:spawn(function(ctx) for _=1,64 do assert(ctx:deferCleanup(function() end)) end; eq(ctx:deferCleanup(function() end),false) end)); step(); eq(cap:getState().status,'Succeeded')
for _,opts in ipairs({false,1,{maxActive=0},{maxActive=1025},{maxActive=0/0},{maxActive=false},{maxActive=1.5},{defer=false}}) do eq(pcall(T.new,opts),false) end
-- Reentrant close/spawn and duplicate scheduler delivery.
local dd,tt=scheduler(); local re=T.new({defer=dd,maxActive=1})
local r=assert(re:spawn(function(ctx) eq(re:spawn(function() end),nil); assert(re:close()); eq(ctx:isCancelled(),true) end)); tt(); eq(r:getState().status,'Cancelled'); eq(re:getStats().drained,true)
local dup={}; local m=T.new({defer=function(fn) dup[1]=fn end}); local called=0
local z1=assert(m:spawn(function() called=called+1 end)); dup[1](); dup[1](); eq(called,1); eq(z1:getState().status,'Succeeded'); eq(m:getStats().active,0)
-- Differential test of queued lifecycle and cancellation under random admissions.
local seed=1234567
local function rand(n) seed=(seed*48271)%2147483647; return seed%n+1 end
local operations=0
for trial=1,1000 do
    local enqueue,run=scheduler(); local limit=rand(12); local scope=T.new({defer=enqueue,maxActive=limit})
    local refs,queue={},{}; local closed=false; local success,cancelled=0,0
    local function verify()
        local st=scope:getStats(); eq(st.closed,closed); eq(st.active,#queue); eq(st.succeeded,success); eq(st.cancelled,cancelled); eq(st.failed,0); eq(st.drained,closed and #queue==0)
    end
    for j=1,100 do
        local op=rand(12)
        if op<=5 then
            local h2=scope:spawn(function() return 17 end)
            if closed or #queue==limit then eq(h2,nil) else
                local entry={h=h2,status='Queued',cancel=false}; assert(h2); refs[#refs+1]=entry; queue[#queue+1]=entry
            end
        elseif op<=8 and #refs>0 then
            local e=refs[rand(#refs)]; local accepted=e.status=='Queued' and not e.cancel
            eq(e.h:cancel(),accepted); if accepted then e.cancel=true end
        elseif op==12 then
            eq(scope:close(),not closed); closed=true; for _,e in ipairs(queue) do e.cancel=true end
        else
            local e=table.remove(queue,1); eq(run(),e~=nil)
            if e then if e.cancel then e.status='Cancelled'; cancelled=cancelled+1 else e.status='Succeeded'; success=success+1 end end
        end
        verify(); if #refs>0 then local e=refs[rand(#refs)]; local st=e.h:getState(); eq(st.status,e.status); eq(st.cancelRequested,e.cancel) end
        operations=operations+1
    end
    while #queue>0 do local e=table.remove(queue,1); assert(run()); if e.cancel then cancelled=cancelled+1 else success=success+1 end end
    verify()
end
print('PASS: '..checks..' assertions; '..operations..' model operations')
