-- @description Add selected track to RRM only in regions that contain items
-- @version 1.0
-- @author MarceAudio
-- @changelog
--   Add selected track (including folder children) to render matrix
--   only in regions that contain NON-MUTED items on NON-MUTED tracks

local proj = 0
local track = reaper.GetSelectedTrack(proj, 0)
if not track then return end

local function TrackOrChildrenHaveItemInRegion(track, rgn_start, rgn_end)

  local function CheckTrack(tr)

    -- ignore muted tracks
    if reaper.GetMediaTrackInfo_Value(tr, "B_MUTE") == 1 then
      return false
    end

    local item_count = reaper.CountTrackMediaItems(tr)

    for i = 0, item_count - 1 do
      local item = reaper.GetTrackMediaItem(tr, i)

      -- ignore muted items
      if reaper.GetMediaItemInfo_Value(item, "B_MUTE") == 0 then

        local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
        local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
        local item_end = pos + len

        if item_end > rgn_start and pos < rgn_end then
          return true
        end

      end
    end

    return false
  end

  -- check main track
  if CheckTrack(track) then return true end

  -- check children if folder
  local depth = reaper.GetTrackDepth(track)
  local track_index = reaper.GetMediaTrackInfo_Value(track, "IP_TRACKNUMBER")

  for i = track_index, reaper.CountTracks(proj)-1 do
    local tr = reaper.GetTrack(proj, i)

    if reaper.GetTrackDepth(tr) <= depth then
      break
    end

    if CheckTrack(tr) then
      return true
    end
  end

  return false
end


local retval, num_markers, num_regions = reaper.CountProjectMarkers(proj)

for i = 0, num_markers + num_regions - 1 do
  local retval, isrgn, pos, rgnend, name, idx = reaper.EnumProjectMarkers(i)

  if isrgn then
    if TrackOrChildrenHaveItemInRegion(track, pos, rgnend) then
      reaper.SetRegionRenderMatrix(proj, idx, track, 1)
    end
  end
end
