"""Behavioral mutation check. Run with --runner lua5.4 (or a Lua 5.4 wrapper).
Each mutant must compile and fail a regression assertion. Timeouts aren't passes.
"""
import argparse
from pathlib import Path
import shlex
import subprocess
import tempfile
import shutil

ROOT = Path(__file__).resolve().parents[1]
MUTANTS = [
    ('admit beyond capacity','if s.activeCount >= s.limit then return nil, "capacity" end',''),
    ('admit after close','if s.closed then return nil, "closed" end',''),
    ('ignore queued cancellation','if e.token.cancelRequested then\n        transition(s, e, "Cancelled")','if false then\n        transition(s, e, "Cancelled")'),
    ('retain cancelled payload','if e.status == "Queued" then e.payload = nil end',''),
    ('allow repeat cancel','if token.cancelRequested then return false, "not-cancellable" end',''),
    ('allow cancellation while cleaning','if e.status ~= "Queued" and e.status ~= "Running" then','if e.status ~= "Queued" and e.status ~= "Running" and e.status ~= "Cleaning" then'),
    ('wrong cancellation reason','reason or "cancelled"','"cancelled"'),
    ('wrong handle owner','if not rawequal(self, handle) then return false, "wrong-owner" end',''),
    ('wrong scope owner','if not rawequal(self, scope) then return nil, "wrong-owner" end\n        if s.closed','if s.closed'),
    ('wrong context owner','if not rawequal(self, context) then return false, "wrong-owner" end',''),
    ('foreign thread cleanup','if not rawequal(coroutine.running(), token.owner) then return false, "wrong-thread" end',''),
    ('unbounded cleanup registrations','if #cleanups >= MAX_CLEANUPS then return false, "cleanup-limit" end',''),
    ('wrong cleanup order','for i = #cleanups, 1, -1 do','for i = 1, #cleanups do'),
    ('ignore cleanup error','e.cleanupErrors[#e.cleanupErrors + 1] = describe(err)',''),
    ('success after cleanup failure','if status == "Succeeded" then status, values = "Failed", nil end',''),
    ('wrong error precedence','if not ok then\n        e.error = describe(values); status = "Failed"','if token.cancelRequested then status = "Cancelled"\n    elseif not ok then\n        e.error = describe(values); status = "Failed"'),
    ('ignore running cancellation','elseif token.cancelRequested then\n        status = "Cancelled"','elseif false then\n        status = "Cancelled"'),
    ('early release capacity','transition(s, e, "Cleaning")','transition(s, e, "Cleaning"); s.activeCount = s.activeCount - 1'),
    ('miscount running tasks','s.phases[status] = s.phases[status] + 1','s.phases[status] = s.phases[status] + 2'),
    ('bad success total','s.totals[status] = s.totals[status] + 1','s.totals[status] = s.totals[status] + 2'),
    ('nil result truncation','unpackValues(e.result, 1, e.result.n)','unpackValues(e.result, 1, #e.result)'),
    ('unbounded arguments','if select("#", ...) > MAX_VALUES then return nil, "argument-limit" end',''),
    ('unbounded results','elseif values.n > MAX_VALUES then','elseif false then'),
    ('unknown options silently accepted','assert(key == "maxActive" or key == "defer", "Unknown option")','assert(true)'),
    ('accept inline scheduler','if not ok or inline then','if not ok then'),
    ('retain delivered callback','pendingScope, pendingEntry = nil, nil\n            if currentEntry','-- keep references\n            if currentEntry'),
    ('retain failed callback','pendingScope, pendingEntry = nil, nil\n            e.payload','-- keep references\n            e.payload'),
    ('retain cancelled return while cleanup yields','if status ~= "Succeeded" then values = nil end',''),
    ('unbounded failure history','1024, 64, 256, 32','1024, 64, 256, 128'),
    ('retain every cleanup diagnostic','local DIAGNOSTIC_CLEANUPS = 4','local DIAGNOSTIC_CLEANUPS = 64'),
    ('omit cancelled cleanup diagnostics','status == "Failed" or status == "ScheduleFailed" or #e.cleanupErrors > 0','status == "Failed" or status == "ScheduleFailed"'),
    ('alias diagnostic error array','cleanupErrors = copyErrors(entry.cleanupErrors),','cleanupErrors = entry.cleanupErrors,'),
    ('cancelAll closes admission','local count = 0\n        for e in pairs(s.active) do','s.closed = true\n        local count = 0\n        for e in pairs(s.active) do'),
    ('close neglects cancellation','for e in pairs(s.active) do cancel(e, "scope-closed") end',''),
    ('report early drain','drained = s.closed and s.activeCount == 0','drained = s.closed'),
    ('retain result after cleanup failure','status, values = "Failed", nil','status = "Failed"'),
    ('hide active tasks','result[#result + 1] = snapshot(e, DIAGNOSTIC_CLEANUPS)','-- omit active snapshot'),
    ('reverse active order','return a.id < b.id','return a.id > b.id'),
    ('wrong terminal status','return e.status ~= "Queued" and e.status ~= "Running" and e.status ~= "Cleaning"','return e.status ~= "Queued" and e.status ~= "Running"'),
]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--runner', default='lua5.4')
    args=parser.parse_args(); runner=shlex.split(args.runner)
    source=(ROOT/'TaskManagerRoblox.lua').read_text()
    with tempfile.TemporaryDirectory() as directory:
        root=Path(directory); shutil.copytree(ROOT/'tests',root/'tests')
        # Keep fast directed prefix of adversarial tests; full fuzz/exhaustive
        # suites run independently in CI, not repeatedly for each mutation.
        p=root/'tests/run.lua'
        p.write_text(p.read_text().split('-- Differential test of queued lifecycle')[0]+'\nprint("DIRECTED PASS")\n')
        p=root/'tests/adversarial.lua'
        p.write_text(p.read_text().split('-- Differential model over independent job scripts.')[0]+'\nprint("DIRECTED PASS")\n')
        (root/'tests/compile.lua').write_text('assert(loadfile("TaskManagerRoblox.lua"))\n')
        module=root/'TaskManagerRoblox.lua'
        suites=['tests/run.lua','tests/adversarial.lua','tests/resource.lua']
        def run(path):
            try:
                return subprocess.run([*runner,path],cwd=root,capture_output=True,text=True,timeout=20)
            except subprocess.TimeoutExpired:
                raise SystemExit('Inconclusive timeout: '+path)
        module.write_text(source)
        for suite in ['tests/compile.lua',*suites]:
            r=run(suite)
            if r.returncode: raise SystemExit('Baseline failed: '+suite+'\n'+r.stderr+r.stdout)
        survivors=[]; detected=0
        for name,old,new in MUTANTS:
            if source.count(old)!=1: raise SystemExit('Ambiguous mutation: '+name)
            module.write_text(source.replace(old,new,1))
            r=run('tests/compile.lua')
            if r.returncode: raise SystemExit('Invalid syntax mutant: '+name+'\n'+r.stderr)
            for suite in suites:
                r=run(suite)
                if r.returncode:
                    print('DETECTED:',name,'by',suite,flush=True); detected+=1; break
            else:
                print('SURVIVED:',name,flush=True); survivors.append(name)
        print(f'MUTATION AUDIT: {detected}/{len(MUTANTS)} syntactically valid mutants detected')
        if survivors: raise SystemExit('Survivors: '+', '.join(survivors))

if __name__=='__main__': main()
