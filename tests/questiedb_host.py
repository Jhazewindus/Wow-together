"""Loads the real QuestieDB addon into a test client, standing in for the game's decoder.

QuestieDB keeps its data as base64 CBOR in its TOC's metadata and reads it with the game's
C_AddOns.GetAddOnMetadata and C_EncodingUtil. Neither exists outside the game, so this
module supplies both from Python: the metadata from the TOC file itself, and the decoding
with the standard base64, zlib and cbor2 libraries. Everything else is QuestieDB's own code.
"""
import base64
import os
import re
import zlib

import cbor2

FOLDER = os.environ.get('QUESTIEDB', '/home/claude/w/qdb/QuestieDB')
_meta = None


def metadata():
    global _meta
    if _meta is None:
        _meta = {}
        with open(os.path.join(FOLDER, 'QuestieDB_Forever.toc'), encoding='utf-8') as toc:
            for line in toc:
                found = re.match(r'^## ([^:]+):\s?(.*)$', line.rstrip('\r\n'))
                if found:
                    _meta[found.group(1)] = found.group(2)
    return _meta


def available():
    return os.path.isfile(os.path.join(FOLDER, 'QuestieDB_Forever.toc'))


def install(client):
    """Runs QuestieDB's files in TOC order inside the client. Returns the LibQuestieDB table."""
    lua = client.lua
    meta = metadata()

    def to_lua(value):
        if isinstance(value, dict):
            table = lua.table()
            for key, item in value.items():
                table[key] = to_lua(item)
            return table
        if isinstance(value, (list, tuple)):
            table = lua.table()
            for index, item in enumerate(value, 1):
                table[index] = to_lua(item)
            return table
        if isinstance(value, bytes):
            return value.decode('utf-8', 'replace')
        return value

    def decode(handle):
        # A handle is the base64 text itself, prefixed with "Z" once DecompressString has been asked for.
        compressed = handle.startswith('Z')
        raw = base64.b64decode(handle[1:])
        if compressed:
            try:
                raw = zlib.decompress(raw, -15)
            except zlib.error:
                raw = zlib.decompress(raw)
        return to_lua(cbor2.loads(raw))

    g = lua.globals()
    g.qdbMetadata = lambda addon, key: meta.get(key)
    g.qdbDecode = decode
    lua.execute('''
        C_AddOns = C_AddOns or {}
        C_AddOns.GetAddOnMetadata = function(addon, key) return qdbMetadata(addon, key) end
        GetAddOnMetadata = C_AddOns.GetAddOnMetadata
        C_EncodingUtil = {
            DecodeBase64 = function(text) return "B" .. text end,
            DecompressString = function(handle) return "Z" .. string.sub(handle, 2) end,
            DeserializeCBOR = function(handle) return qdbDecode(handle) end,
        }
        Enum = Enum or {}
        Enum.CompressionMethod = Enum.CompressionMethod or {Deflate = 1}
        WOW_PROJECT_CAMELOT = WOW_PROJECT_CAMELOT or 18
        WOW_PROJECT_ID = WOW_PROJECT_ID or 18
        GetLocale = GetLocale or function() return "enUS" end
        -- What QuestieDB's faction- and class-dependent corrections ask the game.
        UnitClassBase = UnitClassBase or function() return "MAGE", 8 end
        local faction = UnitFactionGroup
        UnitFactionGroup = function(unit) if faction then local a, b = faction("player"); if a then return a, b end end return "Horde", "Horde" end
        UnitRace = UnitRace or function() return "Undead", "Scourge", 5 end
        UnitSex = UnitSex or function() return 2 end
        GetRealmName = GetRealmName or function() return "Testrealm" end
        C_Seasons = C_Seasons or {HasActiveSeason = function() return false end, GetActiveSeason = function() return 0 end}
        bit = bit or {band = function(a, b) local r, p = 0, 1 while a > 0 and b > 0 do if a % 2 == 1 and b % 2 == 1 then r = r + p end a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2 end return r end}
    ''')
    namespace = lua.table()
    load = lua.eval('function(source, name, addon, namespace) local chunk, problem = loadstring(source, name); '
                    'if not chunk then error(problem) end; return chunk(addon, namespace) end')
    with open(os.path.join(FOLDER, 'QuestieDB_Forever.toc'), encoding='utf-8') as toc:
        files = [line.strip().replace('\\', '/') for line in toc if line.strip().endswith('.lua') and not line.startswith('#')]
    for name in files:
        with open(os.path.join(FOLDER, name), encoding='utf-8') as source:
            load(source.read(), name, 'QuestieDB', namespace)
    return g.LibQuestieDB


def area_maps():
    """Area ID to UI map ID, read from the table QuestieDB ships for Questie's ZoneDB."""
    pairs = {}
    path = os.path.join(FOLDER, 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua')
    with open(path, encoding='utf-8') as source:
        for line in source:
            found = re.match(r'^\s*\[(\d+)\]\s*=\s*(\d+)\s*,', line)
            if found and int(found.group(2)) > 0:
                pairs.setdefault(int(found.group(1)), int(found.group(2)))
    return pairs


def install_zone_table(client):
    """Stands in for Questie's ZoneDB:GetUiMapIdByAreaId, with QuestieDB's own numbers."""
    client.lua.execute('''
        local pairs_ = ...
        local zoneDB = {GetUiMapIdByAreaId = function(self, area) return pairs_[area] end}
        QuestieLoader = {ImportModule = function(self, name) if name == "ZoneDB" then return zoneDB end end}
    ''', client.lua.table_from(area_maps()))
