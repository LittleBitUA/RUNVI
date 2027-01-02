"""Run the same deterministic fixtures with the Luau CLI used by the supplied SDK.
Only the fixture's Lua 5.4-specific host operations are adapted, never the runtime.
"""
import argparse, pathlib, subprocess, tempfile
p=argparse.ArgumentParser()
p.add_argument('cli',type=pathlib.Path)

args=p.parse_args()
root=pathlib.Path(__file__).resolve().parents[1]
read=lambda x:(root/x).read_text(encoding='utf-8')
fixture=read('tests/rig_fixture.lua').replace('math.atan(','math.atan2(')
dec=read('tests/decoded_actual_landmarks.lua')
extra=read('tests/additional_landmarks.lua')
source=read('scripts/runvi_30.luau')
test=read('tests/cached345.lua')
test=test[test.index('local function eq'):]
# Only the standalone host reclaims the fixtures between independent tests.
test=test.replace('    tests=tests+1', "    collectgarbage('collect')\n    tests=tests+1", 1)
test=test.replace('math.atan(','math.atan2(').replace('local file=assert(io.open(scriptPath,"r"));local source=file:read("*a");file:close()','')
test=test.replace('local source\n    if not cache345 then local file=assert(io.open(scriptPath,"r"));source=file:read("*a");file:close() end','')
test=test.replace('assert(load(','assert(loadstring(')
start=test.index('local h=0;for i=1,#str')
end=test.index('\n',test.index('h=(h+(h<<3))',start))
test=test[:start]+'''local h=0
        for i=1,#str do
            h=bit32.band(h+str:lower():byte(i),0xffffffff)
            h=bit32.band(h+bit32.lshift(h,10),0xffffffff)
            h=bit32.bxor(h,bit32.rshift(h,6))
        end
        h=bit32.band(h+bit32.lshift(h,3),0xffffffff)
        h=bit32.bxor(h,bit32.rshift(h,11))
        h=bit32.band(h+bit32.lshift(h,15),0xffffffff)'''+test[end:]
def literal(s):
    assert ']====]' not in s
    return '[====['+s+']====]'
with tempfile.TemporaryDirectory() as folder:
    path=pathlib.Path(folder)/'test32.luau'
    path.write_text('local tests,passed=0,0\nlocal rigFixture=assert(loadstring('+literal(fixture)+'))()\nlocal decoded=assert(loadstring('+literal(dec)+'))()\nlocal add=assert(loadstring('+literal(extra)+'))();for m,r in pairs(add) do for k,v in pairs(r) do decoded[m][k]=v end end\nlocal source='+literal(source)+'\n'+test,encoding='utf8')
    raise SystemExit(subprocess.run([str(args.cli.resolve()),str(path)]).returncode)
