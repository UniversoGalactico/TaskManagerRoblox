-- Input-domain and reentrant scheduler regression cases.
local T=require(_VERSION=='Lua 5.4' and 'TaskManagerRoblox' or '../TaskManagerRoblox')
local seed=93171
local function rand(n) seed=(seed*48271)%2147483647; return seed%n+1 end
local malformed={0,-1,1025,1.5,math.huge,-math.huge,0/0,'2',false,{}}
local accepted,rejected=0,0
for _=1,12000 do
    local callbacks={}
    local function defer(fn) callbacks[#callbacks+1]=fn end
    local limit=rand(1024)
    local opts={defer=defer,maxActive=limit}
    local variant=rand(9)
    if variant==1 then opts.maxActive=nil; limit=64
    elseif variant==3 then opts.maxActive=malformed[rand(#malformed)]
    elseif variant==4 then opts.deffer=defer
    elseif variant==5 then opts.defer=false
    elseif variant==6 then opts=setmetatable(opts,{__metatable=false})
    elseif variant==7 then opts[{}]=true
    elseif variant==8 then opts.defer={}
    elseif variant==9 then opts=false end
    local ok,s=pcall(T.new,opts)
    assert(ok==(variant<=2),'constructor accepted invalid plan '..variant)
    if ok then
        accepted=accepted+1
        opts.maxActive=0; opts.defer=function() error('caller config mutated') end
        assert(s:getStats().maxActive==limit)
        local called=0; local h=assert(s:spawn(function() called=called+1 end))
        assert(s:spawn(false)==nil)
        local reason=string.rep('x',rand(257)-1)
        assert(h:cancel(reason)); assert(h:getState().cancelReason==reason)
        callbacks[1](); assert(called==0 and h:getState().status=='Cancelled')
    else rejected=rejected+1 end
end
local q={}; local scope=T.new({defer=function(fn) q[#q+1]=fn end,maxActive=2})
local h=assert(scope:spawn(function() end))
for _,reason in ipairs({false,1,{},function() end,string.rep('x',257)}) do
    local ok,code=h:cancel(reason); assert(not ok and code=='invalid-reason')
    local n,why=scope:cancelAll(reason); assert(n==nil and why=='invalid-reason')
    assert(not h:getState().cancelRequested)
end
assert(h:cancel(string.rep('a',256))); q[1](); assert(scope:getStats().cancelled==1)
-- A trusted injected scheduler may synchronously request cancellation or close
-- during admission, provided it doesn't yield or deliver the callback inline.
local s1,callback
s1=T.new({defer=function(fn) callback=fn; assert(s1:close()) end})
local x=assert(s1:spawn(function() error('closed body must not execute') end))
assert(x:getState().cancelRequested and s1:getStats().active==1)
callback(); assert(s1:getStats().drained and x:getState().status=='Cancelled')
local s2,late
s2=T.new({defer=function(fn) late=fn; assert(s2:close()); error('rejected after close',0) end})
local missing,why=s2:spawn(function() error('rejected body must not execute') end)
assert(missing==nil and why=='schedule-failed' and s2:getStats().drained)
assert(s2:getFailures()[1].cancelReason=='scope-closed'); late()
-- A duplicate delivery while the original callback is suspended cannot start
-- another body or steal the admission slot.
local pending
local s3=T.new({defer=function(fn) pending=fn end,maxActive=1})
local runs,cleaned=0,0
local x3=assert(s3:spawn(function(ctx)
    runs=runs+1; assert(ctx:deferCleanup(function() cleaned=cleaned+1 end)); coroutine.yield()
end))
local co=coroutine.create(pending); assert(coroutine.resume(co)); pending(); pending()
assert(runs==1 and s3:getStats().running==1 and s3:spawn(function() end)==nil)
assert(x3:cancel()); assert(coroutine.resume(co)); pending()
assert(runs==1 and cleaned==1 and s3:getStats().cancelled==1)
-- Reentrant cleanup closes its scope: other jobs are cancelled, current cleanup
-- continues, and later registrations/admissions remain forbidden.
local queue={}; local s4=T.new({maxActive=2,defer=function(fn) queue[#queue+1]=coroutine.create(fn) end})
local y=assert(s4:spawn(function(ctx)
    assert(ctx:deferCleanup(function()
        assert(s4:close()); assert(s4:spawn(function() end)==nil)
        local ok,reason=ctx:deferCleanup(function() end); assert(not ok and reason=='not-running')
        coroutine.yield()
    end))
end))
local z=assert(s4:spawn(function(ctx) coroutine.yield(); assert(ctx:isCancelled()) end))
assert(coroutine.resume(queue[2])); assert(coroutine.resume(queue[1]))
assert(y:getState().status=='Cleaning' and z:getState().cancelRequested and not s4:getStats().drained)
assert(coroutine.resume(queue[2])); assert(coroutine.resume(queue[1]))
assert(y:getState().status=='Succeeded' and z:getState().status=='Cancelled' and s4:getStats().drained)
print('BOUNDARY PASS: '..accepted..' valid configurations; '..rejected..' rejected; reentrant scheduling, duplicate delivery and cleanup-close scenarios')
