-- The plumbing options tanks, fixtures, treatment units and pumps share, and those of tanks: Plumb
-- to Tank and Unplumb. The floor where a plumbed tank stood, or a pump's line tile, also offers
-- Unplumb, so pipe whose tanks are both gone is found where it was laid.

require "EnhancedIrrigation/Utilities"
local Materials = require "cf_commonlib/Materials"
local Needs = require "cf_commonlib/Needs"
local JobOptions = require "cf_commonlib/JobOptions"
local Squares = require "cf_commonlib/Squares"
require "EnhancedIrrigation/Pipes"
require "EnhancedIrrigation/Tanks"
require "EnhancedIrrigation/Links/Links"
require "EnhancedIrrigation/Links/LinkJobs"
require "EnhancedIrrigation/Fixtures/Fixtures"
require "EnhancedIrrigation/Treatment/Treatment"
require "EnhancedIrrigation/Pumps/Pumps"
require "EnhancedIrrigation/Lines/Lines"
require "EnhancedIrrigation/TimedActions/EnhancedIrrigationAction"
-- Registers its menu first, so a raised barrel lists its stand's options above its plumbing.
require "EnhancedIrrigation/UI/StandMenu"

EnhancedIrrigation = EnhancedIrrigation or {}
local LinkMenu = {}
EnhancedIrrigation.LinkMenu = LinkMenu

local Tanks, Links = EnhancedIrrigation.Tanks, EnhancedIrrigation.Links
local LinkJobs, Pipes, Fixtures = EnhancedIrrigation.LinkJobs, EnhancedIrrigation.Pipes, EnhancedIrrigation.Fixtures
local Treatment, Pumps, Lines = EnhancedIrrigation.Treatment, EnhancedIrrigation.Pumps, EnhancedIrrigation.Lines

-- Compass points counter-clockwise from east, as an angle with north up (y grows southward).
local DIRECTIONS = { "E", "NE", "N", "NW", "W", "SW", "S", "SE" }

--- Where the square `there` lies from `here`, in words: "6 tiles northeast", "1 tile north", or
--- straight above or below, where the tiles of pipe would only count the storeys.
function LinkMenu.away(here, there)
    local dx, dy = there.x - here.x, there.y - here.y
    if dx == 0 and dy == 0 then
        return getText(there.z > here.z and "IGUI_EnhancedIrrigation_Above" or "IGUI_EnhancedIrrigation_Below")
    end
    -- Shifted a turn first: the game's Lua keeps the dividend's sign in %, so a square to the south
    -- would give a negative sector.
    local sector = (math.floor((math.atan2(-dy, dx) + math.pi / 8) / (math.pi / 4)) + 8) % 8
    local tiles = Links.distance(here, there)
    return getText(tiles == 1 and "IGUI_EnhancedIrrigation_AwayOne" or "IGUI_EnhancedIrrigation_Away", tiles,
        getText("IGUI_EnhancedIrrigation_Direction_" .. DIRECTIONS[sector + 1]))
end

--- How the menu names the tank on the square `there`, seen from the square `here`: what it is,
--- where it is, and its level; just where it is when it isn't loaded here.
function LinkMenu.tankLabel(here, there, tank)
    tank = tank or Tanks.tankAt(there.x, there.y, there.z)
    local away = LinkMenu.away(here, there)
    if not tank then
        return getText("ContextMenu_EnhancedIrrigation_TankOutOfSight", away)
    end
    return getText("ContextMenu_EnhancedIrrigation_TankThere", tank:getFluidContainer():getTranslatedContainerName(),
        away, Tanks.levelOf(tank))
end

--- How the menu names the garden line whose tile is on the square `there`, seen from `here`.
function LinkMenu.lineLabel(here, there)
    return getText("ContextMenu_EnhancedIrrigation_LineThere", LinkMenu.away(here, there))
end

--- The name the game gives `object` ("Sink", "Bath", "Barrel Filter"), a fixture, a unit or a
--- pump, as vanilla's menus name it (IsoObject.getTileName); "" for an object with neither a
--- tile name nor a name of its own.
function LinkMenu.objectName(object)
    return object:getTileName() or ""
end

--- How Unplumb names the buried pipe from the square `here` to the square `there`: by the tank,
--- fixture, unit, pump or line at its far end, or as pipe to an empty spot when that square is
--- loaded with none of them.
function LinkMenu.linkLabel(here, there)
    local square = getCell():getGridSquare(there.x, there.y, there.z)
    local object = Fixtures.fixtureOn(square) or Treatment.unitOn(square) or Pumps.pumpOn(square)
    if object then
        return getText("ContextMenu_EnhancedIrrigation_PlumbedTo", getText("ContextMenu_EnhancedIrrigation_ObjectThere",
            LinkMenu.objectName(object), LinkMenu.away(here, there)))
    end
    if Lines.lineOn(square) then
        return getText("ContextMenu_EnhancedIrrigation_PlumbedTo", LinkMenu.lineLabel(here, there))
    end
    if square and not Tanks.tankOn(square) then
        return getText("ContextMenu_EnhancedIrrigation_BuriedPipeToEmpty", LinkMenu.away(here, there))
    end
    return getText("ContextMenu_EnhancedIrrigation_PlumbedTo", LinkMenu.tankLabel(here, there))
end

local function nearer(a, b)
    return a.distance < b.distance
end

-- A pump offers tanks and garden lines in the same radius. Order line tiles before grouping them
-- so each connected line is offered at its nearest tile.
local function plumbEnds(here, spec)
    local tanks, lines = {}, spec.lines and {} or nil
    Links.eachSquareInReach(here, function(square, distance)
        local tank = Tanks.tankOn(square)
        if tank then
            table.insert(tanks, { at = Squares.positionOf(tank), distance = distance, tank = tank })
        end
        local line = lines and Lines.lineOn(square)
        if line then
            table.insert(lines, { at = Squares.positionOf(line), distance = distance })
        end
    end)
    local ends = {}
    table.sort(tanks, nearer)
    for _, entry in ipairs(tanks) do
        if not (spec.skip and spec.skip(entry.at)) then
            entry.label = LinkMenu.tankLabel(here, entry.at, entry.tank)
            table.insert(ends, entry)
        end
    end
    if lines then
        local seen = {}
        table.sort(lines, nearer)
        for _, entry in ipairs(lines) do
            local at = entry.at
            if not seen[EnhancedIrrigation.squareKey(at.x, at.y, at.z)] then
                for _, tile in ipairs(Lines.component(at.x, at.y, at.z)) do
                    seen[EnhancedIrrigation.squareKey(tile.x, tile.y, tile.z)] = true
                end
                entry.label = LinkMenu.lineLabel(here, at)
                table.insert(ends, entry)
            end
        end
    end
    table.sort(ends, nearer)
    return ends
end

--- A plumbing option at `object` (a tank, a fixture, a unit or a pump): a submenu of the tanks in
--- reach, and with `spec.lines` the garden lines too, each by its nearest tile, each with a submenu
--- of the pipe the character carries to lay to it, as Lay Line lists it, greyed out with what the
--- run takes. `spec`: `nameKey`, the option's ContextMenu key; `job`, the LinkJobs job each pipe
--- queues; `skip(at)`, if given, which tanks to leave out; `blocker(at)`, if given, a Tooltip key
--- greying a tank or line out before its pipe is listed, or nil; `noneKey`, what the submenu says
--- when it lists none.
function LinkMenu.addPlumbOptions(context, playerNum, character, object, spec)
    local here = Squares.positionOf(object)
    local name = getText(spec.nameKey)
    local tools = Materials.needs(character, LinkJobs.PLUMB_TOOLS)
    if Materials.firstUnmet(tools) then
        Needs.show(context:addOption(name), tools)
        return
    end
    local submenu = JobOptions.addSubMenu(context, name)
    local materials = Pipes.materialsCarried(character)
    local ends = plumbEnds(here, spec)
    for _, entry in ipairs(ends) do
        local refusal = spec.blocker and spec.blocker(entry.at) or (#materials == 0 and "Tooltip_EnhancedIrrigation_NoPipe") or nil
        if refusal then
            Needs.refuse(submenu:addOption(entry.label), refusal)
        else
            local pipes = JobOptions.addSubMenu(submenu, entry.label)
            for _, material in ipairs(materials) do
                local with = Links.encode(entry.at, material)
                JobOptions.add(pipes, playerNum, LinkJobs, spec.job, object, with,
                    getItemNameFromFullType(Pipes.MATERIALS[material].item))
            end
        end
    end
    if #ends == 0 then
        submenu:addOption(getText(spec.noneKey)).notAvailable = true
    end
end

--- Unplumb at `object`, a tank, a fixture, a unit, or the floor of a square one stood on: a submenu
--- of the pipe buried from its square.
function LinkMenu.addUnplumbOptions(context, playerNum, character, object)
    local here = Squares.positionOf(object)
    local links = Links.linksAt(here)
    if #links == 0 then return end
    local submenu = JobOptions.addSubMenu(context, getText("ContextMenu_EnhancedIrrigation_Unplumb"))
    for _, link in ipairs(links) do
        local there = Links.otherEnd(link, here)
        local with = Links.encode(there)
        JobOptions.add(submenu, playerNum, LinkJobs, LinkJobs.UNPLUMB, object, with, LinkMenu.linkLabel(here, there))
    end
end

-- The floor of the first right-clicked square with no tank, fixture, unit or pump on it that buried
-- pipe runs from, or nil: those offer their own Unplumb.
local function bareEnd(worldobjects)
    for _, clicked in ipairs(worldobjects) do
        local square = clicked:getSquare()
        local floor = square and square:getFloor()
        if floor and not Tanks.tankOn(square) and not Fixtures.fixtureOn(square) and not Treatment.unitOn(square)
                and not Pumps.pumpOn(square) and #Links.linksAt(Squares.positionOf(floor)) > 0 then
            return floor
        end
    end
    return nil
end

-- A tank clicked, else the floor of a bare end.
local function clickedEnd(worldobjects)
    return JobOptions.findClicked(worldobjects, Tanks.isTank) or bareEnd(worldobjects)
end

LinkMenu.onFill = JobOptions.onWorldMenu(clickedEnd, function(context, playerNum, character, object)
    if Tanks.isTank(object) then
        local here = Squares.positionOf(object)
        LinkMenu.addPlumbOptions(context, playerNum, character, object, {
            nameKey = "ContextMenu_EnhancedIrrigation_PlumbToTank",
            job = LinkJobs.PLUMB,
            skip = function(at) return Links.find(here, at) ~= nil end,
            noneKey = "ContextMenu_EnhancedIrrigation_NoTankInReach",
        })
    end
    LinkMenu.addUnplumbOptions(context, playerNum, character, object)
end)

return LinkMenu
