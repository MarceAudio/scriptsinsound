-- @description Select REC item and paste into LOC RAW
-- @version 1.0
-- @author MarceAudio
-- @changelog
--   Copy selected item to LOC Raw aligned to enUS reference
--   If an item already exists in LOC Raw, append to its end.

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

function FindReferenceItem(track, pos)

    local itemCount = reaper.CountTrackMediaItems(track)
    local bestItem = nil
    local bestStart = -math.huge

    for i = 0, itemCount - 1 do

        local item = reaper.GetTrackMediaItem(track, i)
        local startPos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")

        if startPos <= pos and startPos > bestStart then
            bestStart = startPos
            bestItem = item
        end

    end

    return bestItem
end

function GetChainEnd(destTrack, refStart)
    local itemCount = reaper.CountTrackMediaItems(destTrack)

    local chainEnd = nil

    for i = 0, itemCount - 1 do
        local item = reaper.GetTrackMediaItem(destTrack, i)

        local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
        local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
        local itemEnd = pos + len

        if math.abs(pos - refStart) < TOLERANCE then
            chainEnd = itemEnd
        end
    end

    if not chainEnd then
        return refStart
    end

    local changed = true

    while changed do
        changed = false

        for i = 0, itemCount - 1 do
            local item = reaper.GetTrackMediaItem(destTrack, i)

            local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
            local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
            local itemEnd = pos + len

            if math.abs(pos - chainEnd) < TOLERANCE then
                chainEnd = itemEnd
                changed = true
            end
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

local refItem = FindReferenceItem(refTrack, selPos)

if not refItem then
    reaper.ShowMessageBox("No matching reference item found.", "Error", 0)
    return
end

local refStart = reaper.GetMediaItemInfo_Value(refItem, "D_POSITION")

local pastePos = GetChainEnd(destTrack, refStart)

reaper.SelectAllMediaItems(0, false)
reaper.SetMediaItemSelected(selectedItem, true)

reaper.Main_OnCommand(40698, 0) -- Copy items

local trackIndex = reaper.GetMediaTrackInfo_Value(destTrack, "IP_TRACKNUMBER") - 1

reaper.SetOnlyTrackSelected(destTrack)
reaper.SetEditCurPos(pastePos, false, false)

reaper.Main_OnCommand(42398, 0) -- Paste items/tracks

local newItem = reaper.GetSelectedMediaItem(0, 0)

if newItem then
    reaper.SetMediaItemInfo_Value(newItem, "D_POSITION", pastePos)
end

reaper.UpdateArrange()

reaper.Undo_EndBlock("Copy item to LOC Raw chain", -1)
