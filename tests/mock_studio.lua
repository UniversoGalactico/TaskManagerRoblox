-- Runs the exact importable Studio script with a minimal model of deferred
-- scheduling and signals. Does NOT replace real Studio integration testing.
assert(_VERSION=='Lua 5.4')
local T
local function simulate(mode,seed)
local clock=0
local queue={}
local eventWaiters={}
local task={}
local function enqueue(co,...)
    queue[#queue+1]={thread=co,args=table.pack(...)}
end
function task.defer(fn,...)
    local co=coroutine.create(fn); enqueue(co,...); return co
end
function task.wait()
    return coroutine.yield('frame')
end
local frames,resumes=0,0
local function resumeJob(job)
    local co=job.thread
    local ok,why=coroutine.resume(co,table.unpack(job.args,1,job.args.n)); assert(ok,why); resumes=resumes+1
    if coroutine.status(co)~='dead' then
        if why=='frame' then enqueue(co,1/60)
        else assert(eventWaiters[why],'unsupported yield'); eventWaiters[why][#eventWaiters[why]+1]=co end
    end
end
local function dispatch(co,...)
    if mode=='immediate-shuffled' then resumeJob({thread=co,args=table.pack(...)})
    else enqueue(co,...) end
end
local function signal()
    local callbacks={}
    local s={}
    eventWaiters[s]={}
    function s:Connect(fn)
        local c={Connected=true}
        function c:Disconnect() self.Connected=false end
        callbacks[#callbacks+1]={connection=c,fn=fn}
        return c
    end
    function s:Wait() return coroutine.yield(s) end
    function s:Fire(...)
        local waits=eventWaiters[s]; eventWaiters[s]={}
        for _,co in ipairs(waits) do dispatch(co,...) end
        for _,v in ipairs(callbacks) do if v.connection.Connected then dispatch(coroutine.create(v.fn),...) end end
    end
    function s:Destroy()
        for _,v in ipairs(callbacks) do v.connection:Disconnect() end
        assert(#eventWaiters[s]==0,'destroyed signal with outstanding waiters')
        eventWaiters[s]=nil
    end
    return s
end
local resources={}
local Instance={}
function Instance.new(class)
    local obj={ClassName=class,Parent=nil,destroyed=false}
    if class=='BindableEvent' then
        obj.Event=signal()
        function obj:Fire(...) self.Event:Fire(...) end
    else assert(class=='Folder') end
    function obj:Destroy()
        if self.destroyed then return end
        self.destroyed=true; self.Parent=nil
        if self.Event then self.Event:Destroy() end
    end
    resources[#resources+1]=obj; return obj
end
_G.task=task
T=T or require('TaskManagerRoblox')
local messages={}
local env=setmetatable({task=task,Instance=Instance,workspace={},script={Parent={TaskManagerRoblox='TaskManagerRoblox'}},
    os={clock=function() return clock end},require=function(name) assert(name=='TaskManagerRoblox'); return T end,
    print=function(...) local words={}; for i=1,select('#',...) do words[i]=tostring(select(i,...)) end; local text=table.concat(words,' '); messages[#messages+1]=text; print(text) end},
    {__index=_G})
local script=assert(loadfile('examples/StudioStress.server.lua','t',env))
task.defer(script)
while #queue>0 do
    local batch=queue; queue={}; frames=frames+1; clock=clock+1/60
    assert(frames<2000,'mock scheduler stuck')
    if mode=='deferred-reverse' then
        for i=1,math.floor(#batch/2) do batch[i],batch[#batch-i+1]=batch[#batch-i+1],batch[i] end
    elseif mode=='immediate-shuffled' then
        for i=#batch,2,-1 do
            seed=(seed*48271)%2147483647; local j=seed%i+1
            batch[i],batch[j]=batch[j],batch[i]
        end
    end
    for _,job in ipairs(batch) do resumeJob(job) end
end
assert(messages[#messages]=='[TaskManager][FINAL] PASS | 9/9 Studio scenarios')
for _,r in ipairs(resources) do assert(r.destroyed,'resource leaked') end
assert(next(eventWaiters)==nil,'signal leaked')
print('MOCK STUDIO PASS ['..mode..']: '..frames..' frames, '..resumes..' coroutine resumes; '..#resources..' resources destroyed')
end
simulate('deferred-fifo',1)
simulate('deferred-reverse',1)
simulate('immediate-shuffled',4621)
