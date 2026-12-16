-- @description Select REC item and paste into LOC RAW
-- @version 1.1
-- @author MarceAudio
-- @changelog
--   Copy selected item to LOC Raw aligned to enUS reference
--   Handles shifted items within the current reference region, fills gaps after the first item, and appends after touching/overlapping items.

local REF_TRACK_NAME = "enUS reference"
local DEST_TRACK_NAME = "LOC Raw"
local TOLERANCE = 0.01

function FindTrackByName(name)
    local trackCount = reaper.CountTracks(0)
    for i = 0, trackCount - 1 do
        local track = reaper.GetTrack(0, i)
        local _, trackName = reaper.GetTrackName(track)
        if trackName == name then
            return track
        end
    end
    return nil
end

-- Devuelve el item de referencia correspondiente y el inicio del siguiente item de referencia (limite de region)
function FindReferenceBounds(track, pos)
    local itemCount = reaper.CountTrackMediaItems(track)
    local bestItem = nil
    local bestStart = -math.huge
    local nextRefStart = math.huge

    for i = 0, itemCount - 1 do
        local item = reaper.GetTrackMediaItem(track, i)
        local startPos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")

        if startPos <= pos and startPos > bestStart then
            bestStart = startPos
            bestItem = item
        end
    end

    if bestItem then
        for i = 0, itemCount - 1 do
            local item = reaper.GetTrackMediaItem(track, i)
            local startPos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
            if startPos > bestStart + TOLERANCE and startPos < nextRefStart then
                nextRefStart = startPos
            end
        end
    end

    return bestItem, bestStart, nextRefStart
end

function GetPastePosition(destTrack, refStart, nextRefStart)
    local itemCount = reaper.CountTrackMediaItems(destTrack)
    local regionItems = {}

    -- Recolectar los items en LOC Raw que pertenecen a la region actual
    for i = 0, itemCount - 1 do
        local item = reaper.GetTrackMediaItem(destTrack, i)
        local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
        local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
        local itemEnd = pos + len

        -- Pertenece a la region si empieza antes de la siguiente referencia y termina despues del inicio de la actual
        if pos < nextRefStart - TOLERANCE and itemEnd > refStart + TOLERANCE then
            table.insert(regionItems, { pos = pos, endPos = itemEnd })
        end
    end

    -- Si no hay ningun item en la region, alinear al comienzo de la referencia
    if #regionItems == 0 then
        return refStart
    end

    -- Ordenar los items encontrados por su posicion de inicio
    table.sort(regionItems, function(a, b) return a.pos < b.pos end)

    -- Partir desde el filo del primer item existente en la region
    local chainEnd = regionItems[1].endPos

    -- Si los siguientes items estan pegados o superpuestos, avanzar hasta el final del ultimo.
    -- Si hay un hueco entre el primero y el segundo, detenerse para insertarlo en el espacio libre.
    for i = 2, #regionItems do
        local item = regionItems[i]
        if item.pos <= chainEnd + TOLERANCE then
            if item.endPos > chainEnd then
                chainEnd = item.endPos
            end
        else
            break
        end
    end

    return chainEnd
end

reaper.Undo_BeginBlock()

local selectedItem = reaper.GetSelectedMediaItem(0, 0)

if not selectedItem then
    reaper.ShowMessageBox("Select an item first.", "Error", 0)
    return
end

local refTrack = FindTrackByName(REF_TRACK_NAME)
local destTrack = FindTrackByName(DEST_TRACK_NAME)

if not refTrack then
    reaper.ShowMessageBox("Track 'enUS reference' not found.", "Error", 0)
    return
end

if not destTrack then
    reaper.ShowMessageBox("Track 'LOC Raw' not found.", "Error", 0)
    return
end

local selPos = reaper.GetMediaItemInfo_Value(selectedItem, "D_POSITION")

local refItem, refStart, nextRefStart = FindReferenceBounds(refTrack, selPos)

if not refItem then
    reaper.ShowMessageBox("No matching reference item found.", "Error", 0)
    return
end

local pastePos = GetPastePosition(destTrack, refStart, nextRefStart)

reaper.SelectAllMediaItems(0, false)
reaper.SetMediaItemSelected(selectedItem, true)

reaper.Main_OnCommand(40698, 0) -- Copy items

reaper.SetOnlyTrackSelected(destTrack)
reaper.SetEditCurPos(pastePos, false, false)

reaper.Main_OnCommand(42398, 0) -- Paste items/tracks

local newItem = reaper.GetSelectedMediaItem(0, 0)

if newItem then
    reaper.SetMediaItemInfo_Value(newItem, "D_POSITION", pastePos)
end

reaper.UpdateArrange()

reaper.Undo_EndBlock("Copy item to LOC Raw chain", -1)
