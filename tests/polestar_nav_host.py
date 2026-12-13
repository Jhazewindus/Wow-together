"""Runs Polestar's real walking router (Polestar_Nav, GPL-3.0-or-later) inside a test's Lua state.

Only for tests: nothing of the router is copied into this addon, which talks to it through the
global it publishes (Polestar_NavEngine). The game's decoders are stood in for with Python's.
POLESTAR names the folder holding the Polestar addon folders; tests skip when it is absent.
"""
import base64
import glob
import os
import re
import zlib

POLESTAR = os.environ.get('POLESTAR', '/home/claude/w/polestar_x/Polestar')
PARTS = {0: 'Polestar_Nav_EK', 1: 'Polestar_Nav_Kalimdor'}


def available():
    return os.path.isdir(os.path.join(POLESTAR, 'Polestar_Nav', 'Routing'))


def _run(lua, path, namespace):
    source = open(path, encoding='latin-1').read()
    chunk = lua.eval('function(source, name) return assert(loadstring(source, name)) end')(source, '@' + os.path.basename(path))
    chunk('Polestar_Nav', namespace)


def _natural(path):
    return [int(part) if part.isdigit() else part for part in re.split(r'(\d+)', os.path.basename(path))]


def install(lua, maps=(1,)):
    """Loads the router and the walking maps of the given continents (0 Eastern Kingdoms, 1 Kalimdor)."""
    def decode(text):
        try:
            return base64.b64decode(text.encode('latin-1') if isinstance(text, str) else text).decode('latin-1')
        except Exception:
            return None

    def inflate(data, _method=None):
        try:
            return zlib.decompress(data.encode('latin-1') if isinstance(data, str) else data).decode('latin-1')
        except Exception:
            return None
    g = lua.globals()
    lua.execute('C_EncodingUtil = C_EncodingUtil or {}; Enum = Enum or {}; Enum.CompressionMethod = Enum.CompressionMethod or {Zlib = 1}')
    # Wrapped in Lua functions: the router checks type(...) == "function".
    lua.eval('function(decode, inflate) C_EncodingUtil.DecodeBase64 = function(text) return decode(text) end; '
             'C_EncodingUtil.DecompressString = function(data, method) return inflate(data, method) end end')(decode, inflate)
    namespace = lua.table()
    nav = os.path.join(POLESTAR, 'Polestar_Nav')
    for name in re.findall(r'file="([^"]+)"', open(os.path.join(nav, 'Nav', 'Nav.xml')).read()):
        _run(lua, os.path.join(nav, 'Nav', name), namespace)
    for continent in maps:
        for path in sorted(glob.glob(os.path.join(POLESTAR, PARTS[continent], '*.lua')), key=_natural):
            _run(lua, path, namespace)
    for name in ('Trails/Trails.lua', 'Routing/Costs.lua', 'Routing/PathGrid.lua', 'Routing/Path.lua', 'Routing/PathJobs.lua', 'API.lua'):
        _run(lua, os.path.join(nav, name), namespace)
    return g.Polestar_NavEngine
