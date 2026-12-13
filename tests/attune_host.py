"""Loads the real Attune data file into a test client, when a copy of Attune is on this machine.

Only AttuneData.lua is run, which is plain data. Attune's own window and logic are not loaded.
Its language table is stood in for by one that answers every key with the key itself, which is
what Attune's English locale does for names.
"""
import os

FOLDER = os.environ.get('ATTUNE', '/home/claude/w/attune/Attune')


def available():
    return os.path.isfile(os.path.join(FOLDER, 'AttuneData.lua'))


def install(client):
    with open(os.path.join(FOLDER, 'AttuneData.lua'), encoding='utf-8', errors='replace') as source:
        text = source.read()
    client.lua.execute('''
        Attune_Data = {}
        AttuneLang = setmetatable({}, {__index = function(_, key) return key end})
    ''')
    load = client.lua.eval('function(source) local chunk, problem = loadstring(source, "AttuneData.lua"); if not chunk then error(problem) end; chunk("Attune", {}) end')
    load(text)
    return client.lua.globals().Attune_Data
