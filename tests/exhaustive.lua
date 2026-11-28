-- Bounded model checking: at most two admissions and two explicit suspension points.
-- Replays one representative trace for each state, including failure ordering.
local T=require(_VERSION=='Lua 5.4' and 'TaskManagerRoblox' or '../TaskManagerRoblox')
local actions={'spawn','tick1','tick2','cancel1','cancel2','cancelAll','close'}
local function clone(x)
    local y={closed=x.closed,entries={},failures={}}
    for i,e in ipairs(x.entries) do
        local copy={}; for k,v in pairs(e) do copy[k]=v end; y.entries[i]=copy
    end
    for i,v in ipairs(x.failures) do y.failures[i]=v end
    return y
end
local function live(e) return e and (e.phase=='Q' or e.phase=='R' or e.phase=='C') end
local function countLive(x)
    local n=0; for _,e in ipairs(x.entries) do if live(e) then n=n+1 end end; return n
end
local function request(e,reason)
    if not e or (e.phase~='Q' and e.phase~='R') or e.reason then return false end
    e.reason=reason; return true
end
local function finish(x,e,i,status)
    e.phase=status
    if status=='F' or e.cleanupError then x.failures[#x.failures+1]=i end
end
local function tick(x,i,p)
    local e=x.entries[i]
    if not live(e) then return false end
    local plan=p[i]
    if e.phase=='Q' then
        if e.reason then finish(x,e,i,'X'); return true end
        if plan.bodyYield then e.phase='R'; return true end
    end
    if e.phase~='C' then
        if plan.bodyError then e.error=true; e.outcome='F'
        elseif e.reason then e.outcome='X' else e.outcome='S' end
        if plan.cleanupYield then e.phase='C'; return true end
    end
    e.cleanupError=plan.cleanupError
    local outcome=e.outcome
    if e.cleanupError and outcome=='S' then outcome='F' end
    finish(x,e,i,outcome); return true
end
local function transition(x,a,p,limit)
    local y=clone(x)
    if a=='spawn' then
        if y.closed or #y.entries>=2 or countLive(y)>=limit then return y,false end
        y.entries[#y.entries+1]={phase='Q'}; return y,true
    elseif a=='close' then
        if y.closed then return y,false end
        y.closed=true; for _,e in ipairs(y.entries) do request(e,'scope-closed') end; return y,true
    elseif a=='cancelAll' then
        local n=0; for _,e in ipairs(y.entries) do if request(e,'all') then n=n+1 end end; return y,n
    elseif a=='cancel1' or a=='cancel2' then return y,request(y.entries[tonumber(a:sub(-1))],'one')
    else return y,tick(y,tonumber(a:sub(-1)),p) end
end
local function key(x)
    local k={x.closed and 'closed' or 'open'}
    for _,e in ipairs(x.entries) do k[#k+1]=table.concat({e.phase,e.reason or '-',e.outcome or '-',tostring(e.error),tostring(e.cleanupError)},':') end
    k[#k+1]='log:'..table.concat(x.failures,','); return table.concat(k,'|')
end
local names={Q='Queued',R='Running',C='Cleaning',S='Succeeded',F='Failed',X='Cancelled'}
local function actual(p,limit)
    local a={handles={},threads={},next=0}
    a.scope=T.new({maxActive=limit,defer=function(fn) a.threads[a.next]=coroutine.create(fn) end})
    function a:command(op)
        if op=='spawn' then
            if self.next==2 then return false end -- finite exploration domain
            local id=self.next+1
            local plan=p[id]; self.next=id
            local h=self.scope:spawn(function(ctx)
                assert(ctx:deferCleanup(function()
                    if plan.cleanupYield then coroutine.yield() end
                    if plan.cleanupError then error('cleanup',0) end
                end))
                if plan.bodyYield then coroutine.yield() end
                if plan.bodyError then error('body',0) end
                return id,nil
            end)
            if not h then self.next=self.next-1; return false end
            self.handles[id]=h; return true
        elseif op=='close' then return self.scope:close()
        elseif op=='cancelAll' then return self.scope:cancelAll('all')
        elseif op=='cancel1' or op=='cancel2' then
            local h=self.handles[tonumber(op:sub(-1))]; if not h then return false end; return h:cancel('one')
        else
            local i=tonumber(op:sub(-1)); local co=self.threads[i]
            if not co or coroutine.status(co)=='dead' then return false end
            local ok,err=coroutine.resume(co); assert(ok,err); return true
        end
    end
    return a
end
local function verify(x,a)
    local st=a.scope:getStats(); local counts={Q=0,R=0,C=0,S=0,F=0,X=0}
    assert(a.next==#x.entries)
    for i,e in ipairs(x.entries) do
        counts[e.phase]=counts[e.phase]+1
        local h=a.handles[i]; local s=h:getState()
        assert(s.id==i and s.status==names[e.phase] and s.cancelReason==e.reason and s.cancelRequested==(e.reason~=nil),'state mismatch')
        assert(h:isDone()==not live(e),'terminal mismatch')
        assert(s.error==(e.error and 'body' or nil),'error mismatch')
        assert(#s.cleanupErrors==(e.cleanupError and 1 or 0),'cleanup mismatch')
        local ok,v=h:getResult(); assert(ok==(e.phase=='S') and v==(e.phase=='S' and i or names[e.phase]),'result mismatch')
    end
    assert(st.active==countLive(x) and st.closed==x.closed and st.drained==(x.closed and countLive(x)==0),'scope mismatch')
    assert(st.queued==counts.Q and st.running==counts.R and st.cleaning==counts.C,'phase counters')
    local act=a.scope:getActive(); assert(#act==countLive(x)); local n=0
    for i,e in ipairs(x.entries) do if live(e) then n=n+1; assert(act[n].id==i and act[n].status==names[e.phase]) end end
    assert(st.succeeded==counts.S and st.failed==counts.F and st.cancelled==counts.X and st.scheduleFailed==0,'terminal counters')
    local log=a.scope:getFailures(); assert(st.failureCount==#x.failures and #log==#x.failures,'history length')
    for i,id in ipairs(x.failures) do assert(log[i].id==id and log[i].status==names[x.entries[id].phase],'history order') end
end
local function explore(p,limit)
    local initial={closed=false,entries={},failures={}}
    local nodes={{x=initial,path={}}}; local seen={[key(initial)]=true}; local head,edges=1,0
    while head<=#nodes do
        local node=nodes[head]; head=head+1
        for _,op in ipairs(actions) do
            local y,want=transition(node.x,op,p,limit)
            local a=actual(p,limit)
            for _,v in ipairs(node.path) do a:command(v) end
            verify(node.x,a)
            local got=a:command(op); assert(got==want,'command '..op); verify(y,a)
            edges=edges+1
            local k=key(y)
            if not seen[k] then
                seen[k]=true; local path={}
                for i,v in ipairs(node.path) do path[i]=v end; path[#path+1]=op
                nodes[#nodes+1]={x=y,path=path}
            end
        end
    end
    return #nodes,edges
end
local function plan(bits)
    return {bodyYield=bits%2==1,cleanupYield=math.floor(bits/2)%2==1,bodyError=math.floor(bits/4)%2==1,cleanupError=math.floor(bits/8)%2==1}
end
local states,edges,plans=0,0,0
for a=0,15 do for b=0,15 do for limit=1,2 do
    local n,m=explore({plan(a),plan(b)},limit)
    states,edges,plans=states+n,edges+m,plans+1
end end end
print('EXHAUSTIVE PASS: '..plans..' two-task plans; '..states..' states; '..edges..' commands')
