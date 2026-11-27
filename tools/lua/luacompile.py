"""Lua dosyalarını OBS'nin lua51.dll'iyle yalnız derler (çalıştırmaz).
Sözdizimi hatası ve 200 yerel / 60 üst değer sınırı derleyicide yakalanır."""
import ctypes
import os
import sys

DLL = os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll")
lua = ctypes.CDLL(DLL)
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.luaL_loadbuffer.restype = ctypes.c_int
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
lua.lua_close.argtypes = [ctypes.c_void_p]

ok = True
for path in sys.argv[1:]:
    L = lua.luaL_newstate()
    data = open(path, "rb").read()
    name = ("@" + path.replace("\\", "/").split("/")[-1]).encode()
    r = lua.luaL_loadbuffer(L, data, len(data), name)
    if r == 0:
        print("derlendi:", path.split("\\")[-1])
    else:
        ok = False
        print("HATA:", lua.lua_tolstring(L, -1, None).decode("utf-8", "replace"))
    lua.lua_close(L)
sys.exit(0 if ok else 1)
