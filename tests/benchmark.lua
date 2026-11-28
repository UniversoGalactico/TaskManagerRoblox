-- Optional local synthetic measurements; never interpret as Roblox performance.
-- lua5.4 tests/benchmark.lua [path/to/previous/module.lua]
assert(_VERSION=='Lua 5.4','portable GC measurements require Lua 5.4')
local function collect() collectgarbage('collect'); collectgarbage('collect'); return collectgarbage('count') end
local function median(x) table.sort(x); return x[math.floor((#x+1)/2)] end
local function trial(T)
    local callbacks={}
    local s=T.new({maxActive=512,defer=function(fn) callbacks[#callbacks+1]=fn end})
    local n=102400; local start=os.clock()
    for offset=1,n,512 do
        for i=1,512 do
            local h=assert(s:spawn(function(ctx,x)
                assert(ctx:deferCleanup(function() end)); return x,nil
            end,i))
            if i%4==0 then assert(h:cancel()) end
        end
        for _,fn in ipairs(callbacks) do fn() end
        callbacks={}
    end
    local time=os.clock()-start; local st=s:getStats()
    assert(st.active==0 and st.succeeded==76800 and st.cancelled==25600)
    return time
end
local function memory(T)
    local callbacks,handles={},{}
    local scope=T.new({maxActive=1024,defer=function(fn) callbacks[#callbacks+1]=fn end})
    local base=collect()
    for i=1,1024 do
        local captured=string.rep('x',8192)..i
        local body=function() return captured end
        handles[i]=assert(scope:spawn(body))
    end
    local queued=collect()-base
    for _,h in ipairs(handles) do assert(h:cancel()) end
    local cancelled=collect()-base
    for _,cb in ipairs(callbacks) do cb() end
    local delivered=collect()-base
    callbacks={}; handles={}
    local released=collect()-base
    return queued,cancelled,delivered,released
end
local function run(T)
    local times={}
    for i=1,5 do collect(); times[i]=trial(T) end
    local q,c,d,r=memory(T)
    print(string.format('%s | median %.4f s / 102400 tasks | queued %.1f KiB | cancelled %.1f KiB | delivered, callbacks retained %.1f KiB | dropped %.1f KiB',T.VERSION,median(times),q,c,d,r))
end
if arg and arg[1] then run(assert(loadfile(arg[1]))()) end
run(require('TaskManagerRoblox'))
