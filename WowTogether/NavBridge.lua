local addonName, ns = ...

-- Real walking paths, when Polestar is installed.
--
-- Polestar ships a walking router (Polestar_Nav: maps of the ground a player can walk, and a
-- search over them) and publishes it as the global Polestar_NavEngine. With it the arrow leads
-- round the cliff and through the gate instead of pointing through them. Nothing of the router
-- or its maps is in this addon: it is called when present, and without it the arrow points
-- straight, as before. Read-only: nothing here changes anything of Polestar's.
--
-- The router works in world yards on a continent (x north, y west), which the game gives for
-- any map point; a search runs a little each frame and calls back when done.

local LOOK_AHEAD = 25          -- yards along the path the arrow aims at: far enough to be steady
local OFF_PATH = 45            -- further than this from the path, a new one is asked for
local ASK_AGAIN = 3            -- seconds between two searches at the least
local SHORT = 40               -- a goal nearer than this is walked straight
local FAILED_FOR = 30          -- seconds a goal without a path is left alone

local engineTried
local current                  -- {key, continent, points, lengths, yards, job, failedAt, askedAt, reason}
local counts = {asked = 0, found = 0, failed = 0}

local function finite(value) return type(value) == "number" and value == value and math.abs(value) < math.huge end

local function clock()
    local now = ns.ReadPublic and ns.ReadPublic(GetTime) or (GetTime and GetTime())
    return finite(now) and now or 0
end

-- The router, or nil. Polestar loads its router on demand; so does this, once, out of combat.
function ns.NavEngine()
    local engine = rawget(_G, "Polestar_NavEngine")
    if type(engine) == "table" and type(engine.Find) == "function" then return engine end
    if engineTried or (InCombatLockdown and InCombatLockdown()) then return nil end
    engineTried = true
    local load = C_AddOns and C_AddOns.LoadAddOn or rawget(_G, "LoadAddOn")
    if type(load) == "function" then pcall(load, "Polestar_Nav") end
    engine = rawget(_G, "Polestar_NavEngine")
    if type(engine) == "table" and type(engine.Find) == "function" then return engine end
    return nil
end

local function world(point)
    if type(point) ~= "table" or not C_Map or type(CreateVector2D) ~= "function" then return nil end
    local continent, vector = ns.ReadPublic(C_Map.GetWorldPosFromMapPos, point.mapID, CreateVector2D(point.x, point.y))
    if type(continent) ~= "number" or (type(vector) ~= "table" and type(vector) ~= "userdata") then return nil end
    local x, y = ns.ReadPublic(vector.GetXY, vector)
    if finite(x) and finite(y) then return continent, x, y end
    return nil
end

local function available(engine, continent)
    if type(engine.Available) == "function" then
        local okay, has = pcall(engine.Available, continent)
        return okay and has == true
    end
    return true
end

local function measure(path)
    local lengths, total = {}, 0
    for index = 1, #path.points - 1 do
        local a, b = path.points[index], path.points[index + 1]
        local dx, dy = b.x - a.x, b.y - a.y
        lengths[index] = math.sqrt(dx * dx + dy * dy)
        total = total + lengths[index]
    end
    path.lengths, path.yards = lengths, total
end

local function ask(engine, path, continent, fx, fy, tx, ty)
    if path.job and type(engine.Cancel) == "function" then pcall(engine.Cancel, path.job) end
    path.askedAt, path.job = clock(), nil
    counts.asked = counts.asked + 1
    local faction = ns.profile and ns.profile.faction
    local okay, job = pcall(engine.Find, continent, {x = fx, y = fy}, {x = tx, y = ty}, function(points, cost)
        if current ~= path then return end                                   -- The goal changed while it searched.
        path.job = nil
        local list = {}
        if type(points) == "table" then
            for _, point in ipairs(points) do
                if type(point) == "table" and finite(point.x) and finite(point.y) then list[#list + 1] = {x = point.x, y = point.y} end
            end
        end
        if #list >= 2 then
            path.points, path.failedAt, path.reason = list, nil, nil
            measure(path)
            counts.found = counts.found + 1
        else
            path.failedAt, path.reason = clock(), type(cost) == "string" and cost or "no path"
            counts.failed = counts.failed + 1
        end
        if ns.UpdateNavigation then pcall(ns.UpdateNavigation) end
    end, {profile = (faction == "Horde" or faction == "Alliance") and faction or nil})
    if okay then path.job = job else path.failedAt, path.reason = clock(), "error" end
end

-- The nearest place on the path to (x, y): the leg, how far along it (0-1), and how far off.
local function nearest(path, x, y)
    local bestLeg, bestAlong, bestOff = 1, 0, math.huge
    for index = 1, #path.points - 1 do
        local a, b = path.points[index], path.points[index + 1]
        local dx, dy = b.x - a.x, b.y - a.y
        local length = dx * dx + dy * dy
        local along = length > 0 and ((x - a.x) * dx + (y - a.y) * dy) / length or 0
        along = along < 0 and 0 or along > 1 and 1 or along
        local px, py = a.x + dx * along - x, a.y + dy * along - y
        local off = px * px + py * py
        if off < bestOff then bestLeg, bestAlong, bestOff = index, along, off end
    end
    return bestLeg, bestAlong, math.sqrt(bestOff)
end

-- Where to walk now to reach `destination` from `position` (both {mapID, x, y}).
-- Returns {east, north, yards}: the way to the next stretch of the walking path in yards east and
-- north of the player, and the walking distance left. nil: point straight (no router, no path yet,
-- no path at all, or a goal a few steps away).
function ns.NavAim(position, destination)
    if ns.Option and ns.Option("walkingPaths") == false then return nil end
    local engine = ns.NavEngine()
    if not engine then return nil end
    local continent, px, py = world(position)
    local goalContinent, gx, gy = world(destination)
    if not continent or continent ~= goalContinent or not available(engine, continent) then return nil end
    local straight = math.sqrt((gx - px) ^ 2 + (gy - py) ^ 2)
    if straight < SHORT then return nil end
    local key = continent .. ":" .. math.floor(gx + 0.5) .. ":" .. math.floor(gy + 0.5)
    local now = clock()
    if not current or current.key ~= key then
        if current and current.job and type(engine.Cancel) == "function" then pcall(engine.Cancel, current.job) end
        current = {key = key, continent = continent}
        ask(engine, current, continent, px, py, gx, gy)
        return nil
    end
    local path = current
    if not path.points then
        if not path.job and path.failedAt and now - path.failedAt > FAILED_FOR then ask(engine, path, continent, px, py, gx, gy) end
        return nil
    end
    local leg, along, off = nearest(path, px, py)
    if off > OFF_PATH and not path.job and now - (path.askedAt or 0) > ASK_AGAIN then
        ask(engine, path, continent, px, py, gx, gy)                         -- Wandered off: a new path, the old one meanwhile.
    end
    -- Walk LOOK_AHEAD yards on from the nearest place and aim there.
    local left = path.lengths[leg] * (1 - along)
    local remaining = left
    for index = leg + 1, #path.lengths do remaining = remaining + path.lengths[index] end
    local a, b = path.points[leg], path.points[leg + 1]
    local ax, ay = a.x + (b.x - a.x) * along, a.y + (b.y - a.y) * along
    local ahead, index = LOOK_AHEAD, leg
    while ahead > 0 and index <= #path.lengths do
        local from = index == leg and {x = ax, y = ay} or path.points[index]
        local to = path.points[index + 1]
        local length = index == leg and left or path.lengths[index]
        if length >= ahead then
            local share = length > 0 and ahead / length or 1
            ax, ay = from.x + (to.x - from.x) * share, from.y + (to.y - from.y) * share
            ahead = 0
        else
            ax, ay, ahead, index = to.x, to.y, ahead - length, index + 1
        end
    end
    -- World x runs north and y west; the arrow wants yards east and north.
    return {east = -(ay - py), north = ax - px, yards = remaining + off, straight = straight}
end

-- Forget the path (a new guide step, a death, a flight).
function ns.NavReset()
    local engine = rawget(_G, "Polestar_NavEngine")
    if current and current.job and type(engine) == "table" and type(engine.Cancel) == "function" then pcall(engine.Cancel, current.job) end
    current = nil
end

function ns.NavDiagnostics()
    local engine = rawget(_G, "Polestar_NavEngine")
    if ns.Option and ns.Option("walkingPaths") == false then return "Walking paths: turned off in the options" end
    if type(engine) ~= "table" then
        return "Walking paths: Polestar's router not loaded" .. (engineTried and " (asked for it once; is Polestar installed and enabled?)" or " (not needed yet)")
    end
    local state = "no path in use"
    if current and current.points then state = string.format("path of %d points, %d yards", #current.points, current.yards or 0)
    elseif current and current.job then state = "searching"
    elseif current and current.reason then state = "no path: " .. tostring(current.reason) end
    return string.format("Walking paths: Polestar's router in use; %d asked, %d found, %d without a path; %s",
        counts.asked, counts.found, counts.failed, state)
end
