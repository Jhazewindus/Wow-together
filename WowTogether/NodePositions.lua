local addonName, ns = ...

-- Reads the packed node positions in WowTogether_GatheringPositionData/NodePositions.lua
-- (from Polestar, GPL-3.0-only; see that file). A map's kind is unpacked the first time
-- a route asks for it and kept; nothing is unpacked at login.

local unpacked = {}
local digitValue

local function data()
    if type(ns.EnsureOptionalData) == "function" then ns.EnsureOptionalData("WowTogether_GatheringPositionData") end
    local nodes = ns.nodePositions
    if type(nodes) ~= "table" or type(nodes.kinds) ~= "table" or type(nodes.maps) ~= "table"
        or type(nodes.digits) ~= "string" or type(nodes.steps) ~= "number" or nodes.steps < 1 then return nil end
    if not digitValue then
        digitValue = {}
        for index = 1, #nodes.digits do digitValue[string.byte(nodes.digits, index)] = index - 1 end
    end
    return nodes
end

local function kindIndex(nodes, profession, kind)
    for index, entry in ipairs(nodes.kinds) do
        if type(entry) == "table" and entry[1] == kind and entry[2] == profession then return index end
    end
end

-- Every known position of one kind of node on one map: {mapID, x, y, source}, 0-1 map fractions.
function ns.NodePositionPoints(profession, kind, mapID)
    local nodes = data()
    if not nodes or type(profession) ~= "string" or type(kind) ~= "string" or type(mapID) ~= "number" then return {} end
    local key = profession .. "|" .. kind .. "|" .. mapID
    if unpacked[key] then return unpacked[key] end
    local result = {}
    unpacked[key] = result
    local index, packed = kindIndex(nodes, profession, kind), nodes.maps[mapID]
    if not index or type(packed) ~= "string" then return result end
    local wanted = tostring(index)
    for part in string.gmatch(packed, "[^;]+") do
        local number, points = string.match(part, "^(%d+):(.*)$")
        if number == wanted then
            for at = 1, #points - 3, 4 do
                local a, b, c, d = string.byte(points, at, at + 3)
                a, b, c, d = digitValue[a], digitValue[b], digitValue[c], digitValue[d]
                if a and b and c and d then
                    local x, y = (a * 60 + b) / nodes.steps, (c * 60 + d) / nodes.steps
                    if x >= 0 and x <= 1 and y >= 0 and y <= 1 then
                        result[#result + 1] = {mapID = mapID, x = x, y = y, source = nodes.source}
                    end
                end
            end
            break
        end
    end
    return result
end

-- The kinds of one profession, in the data's order: {name, skill, itemID}.
function ns.NodePositionKinds(profession)
    local nodes, result = data(), {}
    for _, entry in ipairs(nodes and nodes.kinds or {}) do
        if type(entry) == "table" and entry[2] == profession then
            result[#result + 1] = {name = entry[1], skill = entry[3], itemID = entry[4]}
        end
    end
    return result
end

function ns.NodePositionDiagnostics()
    local nodes = ns.nodePositions
    if type(nodes) ~= "table" or type(nodes.maps) ~= "table" then return "Node positions: not loaded yet (loads with the first farm search)" end
    local maps, characters = 0, 0
    for _, packed in pairs(nodes.maps) do maps = maps + 1; characters = characters + #packed end
    local used = 0
    for _ in pairs(unpacked) do used = used + 1 end
    return string.format("Node positions: %d kinds on %d maps, about %d points; %d unpacked this session",
        #nodes.kinds, maps, math.floor(characters / 4), used)
end
