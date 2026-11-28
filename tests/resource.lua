-- Forced collection is available in stock Lua 5.4, not in Roblox/Luau.
assert(_VERSION=='Lua 5.4')
local T=require('TaskManagerRoblox')
local function gc() collectgarbage('collect'); collectgarbage('collect') end
local cases=0
local function case(name, fn) fn(); cases=cases+1; print('PASS: '..name) end
case('queued cancellation releases closures and arguments before callback acknowledgement',function()
    local callback
    local scope=T.new({defer=function(fn) callback=fn end})
    local weak=setmetatable({}, {__mode='v'})
    local handle
    do
        local capture,arg={},{}
        local body=function() return capture end
        weak[1],weak[2],weak[3]=capture,arg,body
        handle=assert(scope:spawn(body,arg))
    end
    gc(); assert(weak[1] and weak[2] and weak[3])
    assert(handle:cancel()); gc(); assert(next(weak)==nil)
    assert(scope:getStats().active==1); callback(); callback()
    assert(handle:getState().status=='Cancelled' and scope:getStats().active==0)
end)
case('retained delivered scheduler callback does not retain scope or result',function()
    local callback
    local weak=setmetatable({}, {__mode='v'})
    do
        local scope=T.new({defer=function(fn) callback=fn end})
        local result={}
        local handle=assert(scope:spawn(function() return result end))
        callback()
        assert(handle:isDone())
        weak[1],weak[2],weak[3]=scope,handle,result
    end
    gc(); assert(next(weak)==nil); callback()
end)
case('retained rejected scheduler callback does not retain scope or arguments',function()
    local callback
    local weak=setmetatable({}, {__mode='v'})
    do
        local scope=T.new({defer=function(fn) callback=fn; error('rejected') end})
        local arg={}; weak[1],weak[2]=scope,arg
        assert(scope:spawn(function() end,arg)==nil)
    end
    gc(); assert(next(weak)==nil); callback()
end)
case('rejected scheduler callback does not retain an abandoned sibling payload',function()
    local rejected,accepted
    local reject=false
    local weak=setmetatable({}, {__mode='v'})
    do
        local scope=T.new({defer=function(fn)
            if reject then rejected=fn; error('rejected') else accepted=fn end
        end})
        local payload={}; weak[1]=payload
        assert(scope:spawn(function() return payload end))
        reject=true; assert(scope:spawn(function() end)==nil)
        -- Intentionally abandon the first callback and its scope. The rejected
        -- callback is still held externally and must not root any sibling.
        accepted=nil
    end
    gc(); assert(not weak[1]); rejected()
end)
case('retained context does not retain successful result, scope or body cleanup',function()
    local context,callback
    local weak=setmetatable({}, {__mode='v'})
    do
        local scope=T.new({defer=function(fn) callback=fn end})
        local result,resource={},{}
        local handle=assert(scope:spawn(function(ctx)
            context=ctx; assert(ctx:deferCleanup(function() return resource end)); return result
        end))
        callback(); weak[1],weak[2],weak[3],weak[4]=scope,handle,result,resource
    end
    gc(); assert(next(weak)==nil)
    assert(not context:isCancelled() and not context:deferCleanup(function() end)); callback()
end)
case('cancelled return value can be collected while cleanup yields',function()
    local co; local weak=setmetatable({}, {__mode='v'})
    local scope=T.new({defer=function(fn) co=coroutine.create(fn) end})
    local handle=assert(scope:spawn(function(ctx)
        assert(ctx:deferCleanup(function() coroutine.yield() end))
        coroutine.yield()
        local result={}; weak[1]=result; return result
    end))
    assert(coroutine.resume(co)); assert(handle:cancel()); assert(coroutine.resume(co))
    assert(handle:getState().status=='Cleaning'); gc(); assert(not weak[1]); assert(coroutine.resume(co))
    assert(handle:getState().status=='Cancelled')
end)
case('result released as soon as a cleanup fails, even if a later cleanup yields',function()
    local co; local weak=setmetatable({}, {__mode='v'})
    local scope=T.new({defer=function(fn) co=coroutine.create(fn) end})
    local handle=assert(scope:spawn(function(ctx)
        assert(ctx:deferCleanup(function() coroutine.yield() end))
        assert(ctx:deferCleanup(function() error('first cleanup failed') end))
        local result={}; weak[1]=result; return result
    end))
    assert(coroutine.resume(co)); assert(handle:getState().status=='Cleaning')
    gc(); assert(not weak[1]); assert(coroutine.resume(co)); assert(handle:getState().status=='Failed')
end)
case('failed diagnostic retains only bounded plain strings',function()
    local co,weak=nil,setmetatable({}, {__mode='v'})
    local scope=T.new({defer=function(fn) co=coroutine.create(fn) end})
    do
        local obj={}; weak[1]=obj
        local handle=assert(scope:spawn(function(ctx)
            for _=1,64 do assert(ctx:deferCleanup(function() error(obj) end)) end
            error(obj)
        end))
        assert(coroutine.resume(co)); assert(handle:getState().cleanupErrorCount==64)
        assert(#handle:getState().cleanupErrors==64)
    end
    gc(); assert(not weak[1]); local log=scope:getFailures()[1]
    assert(log.cleanupErrorCount==64 and #log.cleanupErrors==4 and log.error=='<table error>')
end)
case('1000 completed scopes and handles with self-referential results',function()
    local weak=setmetatable({}, {__mode='v'})
    local callbacks={}
    for i=1,1000 do
        local scope=T.new({defer=function(fn) callbacks[i]=fn end})
        local handle=assert(scope:spawn(function() return scope end))
        callbacks[i](); weak[i*2-1],weak[i*2]=scope,handle
    end
    gc(); assert(next(weak)==nil)
end)
print('RESOURCE PASS: '..cases..' cases')
