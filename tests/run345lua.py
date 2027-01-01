import ctypes as C, ctypes.util, os, pathlib, sys
os.chdir(pathlib.Path(__file__).resolve().parent.parent)
lib=C.CDLL(ctypes.util.find_library('lua5.4') or 'liblua5.4.so.0')
lib.luaL_newstate.restype=C.c_void_p
lib.luaL_openlibs.argtypes=[C.c_void_p]
lib.luaL_loadfilex.argtypes=[C.c_void_p,C.c_char_p,C.c_char_p];lib.luaL_loadfilex.restype=C.c_int
lib.lua_pcallk.argtypes=[C.c_void_p,C.c_int,C.c_int,C.c_int,C.c_ssize_t,C.c_void_p];lib.lua_pcallk.restype=C.c_int
lib.lua_tolstring.argtypes=[C.c_void_p,C.c_int,C.c_void_p];lib.lua_tolstring.restype=C.c_char_p
lib.lua_close.argtypes=[C.c_void_p]
s=lib.luaL_newstate();lib.luaL_openlibs(s)
try:
    code=lib.luaL_loadfilex(s,b'tests/cached345.lua',None) or lib.lua_pcallk(s,0,0,0,0,None)
    if code:print(lib.lua_tolstring(s,-1,None).decode());sys.exit(1)
finally:lib.lua_close(s)
