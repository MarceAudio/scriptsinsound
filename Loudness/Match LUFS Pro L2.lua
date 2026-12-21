-- @description Match selected items' LUFS to enUS reference using measured VO LOC output and Pro-L 2 Gain automation
-- @author Pato
-- @version 10.9.4
-- @changelog
--   Measures existing VO LOC output before changing Gain; one render only; correction is not remeasured.
--   Applies only the minimum correction needed to reach the nearest tolerance boundary.
--   The actual match is determined by offline SWS/AW stem renders of VO LOC
--   over the full region, analyzed with a native-accessor LUFS meter, while iteratively adjusting
--   FabFilter Pro-L 2 Gain automation and JS: Volume/Pan Adjustment on RX Edits.
--   Item/take volume is never changed.
--   v10.9.4: Forces all media online before offline stem render; fixes JSFX Volume/Pan envelope scaling/verification; shows error summary if any item fails.


local REF_TRACK_NAME = "enUS reference"
local RX_TRACK_NAME = "RX Edits"
local VO_TRACK_NAME = "VO LOC"
local TOLERANCE_DEFAULT = "0.5"
local GAIN_PADDING = 0.050
local GAIN_MIN_DB = 0.0
local GAIN_MAX_DB = 30.0

local function msg(text, title)
  reaper.ShowMessageBox(text, title or "Match LUFS", 0)
end

local function get_track_by_name(name)
  for i = 0, reaper.CountTracks(0) - 1 do
    local tr = reaper.GetTrack(0, i)
    local _, track_name = reaper.GetSetMediaTrackInfo_String(tr, "P_NAME", "", false)
    if track_name == name then return tr end
  end
  return nil
end

-- BS.1770 K-weighting at 48 kHz, 400 ms blocks, 100 ms hop.
local active_accessor
local function release_accessor()
  if active_accessor then
    reaper.DestroyAudioAccessor(active_accessor)
    active_accessor = nil
  end
end
local function accessor_call(cooperative, fn, ...)
  local _, is_main = coroutine.running()
  if not is_main then return coroutine.yield(fn, ...) end
  return fn(...)
end
local function get_item_lufs(item, cooperative)
  local take = reaper.GetActiveTake(item)
  if not take or reaper.TakeIsMIDI(take) then return nil end
  local source = reaper.GetMediaItemTake_Source(take)
  local channels = reaper.GetMediaSourceNumChannels(source)
  -- VO workflow: mono/stereo only; reject unknown multichannel layouts.
  if channels < 1 or channels > 2 then return nil end
  local mode = reaper.GetMediaItemTakeInfo_Value(take, "I_CHANMODE")
  if mode >= 2 and mode <= 4 then channels = 1 end
  local acc = accessor_call(cooperative, reaper.CreateTakeAudioAccessor, take)
  if not acc then return nil end
  active_accessor = acc
  local start = accessor_call(cooperative, reaper.GetAudioAccessorStartTime, acc)
  local stop = accessor_call(cooperative, reaper.GetAudioAccessorEndTime, acc)
  local frames = math.floor((stop-start)*48000+0.5)
  local hop = 4800
  local buffer = accessor_call(cooperative, reaper.new_array, hop*channels)
  local states, blocks, energies = {}, {}, {}
  for c=1,channels do states[c]={0,0,0,0} end
  local offset, sum, count = 0,0,0
  while offset < frames do
    local n = math.min(hop,frames-offset)
    buffer.clear()
    local ok = accessor_call(cooperative, reaper.GetAudioAccessorSamples,acc,48000,channels,start+offset/48000,n,buffer)
    if type(ok) ~= "number" or ok < 0 then
      release_accessor()
      error("GetAudioAccessorSamples failed (return: " .. tostring(ok) ..
        ", offset: " .. tostring(offset) .. ", channels: " .. tostring(channels) .. ").", 0)
    end
    local data = buffer.table(1,n*channels)
    local energy = 0
    for i=0,n-1 do
      for c=1,channels do
        local st=states[c]
        local x=data[i*channels+c] or 0
        local y=1.53512485958697*x+st[1]
        st[1]=-2.69169618940638*x+1.69065929318241*y+st[2]
        st[2]=1.19839281085285*x-0.73248077421585*y
        local z=y+st[3]
        st[3]=-2*y+1.99004745483398*z+st[4]
        st[4]=y-0.99007225036621*z
        energy=energy+z*z
      end
    end
    count=count+1
    energies[count]=energy
    sum=sum+energy
    if count>4 then sum=sum-energies[count-4]; energies[count-4]=nil end
    if count>=4 and n==hop then blocks[#blocks+1]=math.max(0,sum/19200) end
    offset=offset+n
    if cooperative and (count % 5 == 0 or offset >= frames) then coroutine.yield() end
  end
  release_accessor()
  -- Pad short clips with silence to one 400 ms measurement block.
  if frames>0 and frames<19200 then blocks[1]=math.max(0,sum/19200) end
  local absolute=10^((-70+0.691)/10)
  local total,k=0,0
  for _,e in ipairs(blocks) do if e>=absolute then total=total+e; k=k+1 end end
  if k==0 then return nil end
  local gate=math.max(absolute,total/k/10)
  total,k=0,0
  for _,e in ipairs(blocks) do if e>=gate then total=total+e; k=k+1 end end
  if k==0 then return nil end
  return -0.691+10*math.log(total/k,10)
end

local function is_item_in_region(item, region_start, region_end)
  local start = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
  local center = start + len * 0.5
  return center >= region_start and center < region_end
end

local function get_regions()
  local regions = {}
  local _, markers, regions_count = reaper.CountProjectMarkers(0)
  for i = 0, markers + regions_count - 1 do
    local _, is_region, pos, region_end = reaper.EnumProjectMarkers(i)
    if is_region then
      regions[#regions + 1] = { start = pos, ["end"] = region_end }
    end
  end
  return regions
end

local function find_region_for_item(item, regions)
  for _, region in ipairs(regions) do
    if is_item_in_region(item, region.start, region["end"]) then
      return region
    end
  end
  return nil
end

local function find_closest_ref_item(ref_track, region, item_pos)
  local closest, best = nil, math.huge
  for i = 0, reaper.CountTrackMediaItems(ref_track) - 1 do
    local it = reaper.GetTrackMediaItem(ref_track, i)
    if is_item_in_region(it, region.start, region["end"]) then
      local p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
      local d = math.abs(p - item_pos)
      if d < best then best, closest = d, it end
    end
  end
  return closest
end

local function find_pro_l2_gain_parameter(track)
  for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, fx_name = reaper.TrackFX_GetFXName(track, fx, "")
    local lower_name = (fx_name or ""):lower()
    if lower_name:find("pro%-l%s*2") or lower_name:find("pro%-l2") then
      for param = 0, reaper.TrackFX_GetNumParams(track, fx) - 1 do
        local _, param_name = reaper.TrackFX_GetParamName(track, fx, param, "")
        if (param_name or ""):lower() == "gain" then
          return fx, param
        end
      end
    end
  end
  return nil
end

local function normalized_to_db(track, fx, param, normalized)
  local ok, formatted = reaper.TrackFX_FormatParamValueNormalized(
    track, fx, param, math.max(0, math.min(1, normalized)), ""
  )
  if not ok or type(formatted) ~= "string" then return nil end
  local number = formatted:match("[-+]?%d+[,%.]?%d*")
  if not number then return nil end
  number = number:gsub(",", ".")
  return tonumber(number)
end

local function db_to_normalized(track, fx, param, target_db)
  local db0 = normalized_to_db(track, fx, param, 0)
  local db1 = normalized_to_db(track, fx, param, 1)
  if not db0 or not db1 or db0 == db1 then
    return nil, nil, "Could not read Pro-L 2 Gain scale"
  end

  local increasing = db1 > db0
  local low, high = 0, 1
  local min_db, max_db = math.min(db0, db1), math.max(db0, db1)
  local clamped_db = math.max(min_db, math.min(max_db, target_db))
  local was_clamped = math.abs(clamped_db - target_db) > 0.001

  for _ = 1, 42 do
    local mid = (low + high) * 0.5
    local mid_db = normalized_to_db(track, fx, param, mid)
    if not mid_db then return nil, nil, "Could not format Pro-L 2 Gain value" end
    if (mid_db < clamped_db) == increasing then low = mid else high = mid end
  end

  local normalized = (low + high) * 0.5
  local actual_db = normalized_to_db(track, fx, param, normalized)
  return normalized, actual_db, was_clamped
end

local function get_envelope_value(envelope, time, fallback)
  if envelope then
    local retval, value = reaper.Envelope_Evaluate(envelope, time, 48000, 1)
    if retval and type(value) == "number" then return value end
  end
  return fallback
end

local function write_region_gain_automation(envelope, region, normalized_gain,
                                             guard_before, guard_after, epsilon)
  local gain_start = math.max(0, region.start - GAIN_PADDING)
  local gain_end = region["end"] + GAIN_PADDING
  local range_start = math.max(0, gain_start - epsilon)
  local range_end = gain_end + epsilon

  reaper.DeleteEnvelopePointRangeEx(envelope, -1, range_start, range_end)

  if gain_start > 0 then
    reaper.InsertEnvelopePointEx(
      envelope, -1, range_start, guard_before, 0, 0, false, true
    )
  end
  reaper.InsertEnvelopePointEx(
    envelope, -1, gain_start, normalized_gain, 0, 0, false, true
  )
  reaper.InsertEnvelopePointEx(
    envelope, -1, gain_end, normalized_gain, 0, 0, false, true
  )
  reaper.InsertEnvelopePointEx(
    envelope, -1, range_end, guard_after, 0, 0, false, true
  )
  reaper.Envelope_SortPointsEx(envelope, -1)
  reaper.UpdateArrange()
end

local function snapshot_envelope_range(envelope, range_start, range_end)
  local points = {}
  if not envelope then return points end
  local count = reaper.CountEnvelopePointsEx(envelope, -1)
  for i = 0, count - 1 do
    local ok, time, value, shape, tension, selected =
      reaper.GetEnvelopePointEx(envelope, -1, i)
    if ok and time >= range_start and time <= range_end then
      points[#points + 1] = {
        time = time, value = value, shape = shape,
        tension = tension, selected = selected
      }
    end
  end
  return points
end

local function restore_envelope_range(envelope, range_start, range_end, points)
  if not envelope then return end
  reaper.DeleteEnvelopePointRangeEx(envelope, -1, range_start, range_end)
  for _, point in ipairs(points) do
    reaper.InsertEnvelopePointEx(
      envelope, -1, point.time, point.value, point.shape,
      point.tension, point.selected, true
    )
  end
  reaper.Envelope_SortPointsEx(envelope, -1)
end


local function get_selected_tracks()
  local selected = {}
  for i = 0, reaper.CountSelectedTracks(0) - 1 do
    selected[#selected + 1] = reaper.GetSelectedTrack(0, i)
  end
  return selected
end

local function restore_selected_tracks(selected)
  reaper.Main_OnCommand(40297, 0) -- Track: Unselect all tracks
  for _, track in ipairs(selected) do
    if reaper.ValidatePtr2(0, track, "MediaTrack*") then
      reaper.SetTrackSelected(track, true)
    end
  end
end

local function capture_lufs_offline(ctx, region)
  local token = "LUF_TMP_" .. reaper.genGuid():gsub("[^%w]", "")
  local _, original_name = reaper.GetSetMediaTrackInfo_String(ctx.vo_track, "P_NAME", "", false)
  local expected_length = region["end"] - region.start
  local length_tolerance = 0.02
  local command = reaper.NamedCommandLookup("_SWS_AWRENDERMONOSMART")
  if not command or command == 0 then
    return nil, "SWS/AW action 'Render tracks to mono stem tracks, obeying time selection' was not found"
  end

  local before = {}
  for i = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, i)
    before[reaper.GetTrackGUID(track)] = true
  end

  local selected_tracks = get_selected_tracks()
  local selected_items = {}
  for i = 0, reaper.CountSelectedMediaItems(0) - 1 do
    selected_items[#selected_items + 1] = reaper.GetSelectedMediaItem(0, i)
  end
  local old_start, old_end =
    reaper.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
  local old_cursor = reaper.GetCursorPosition()
  local original_mutes = {}
  for i = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, i)
    original_mutes[reaper.GetTrackGUID(track)] =
      reaper.GetMediaTrackInfo_Value(track, "B_MUTE")
  end

  local new_tracks = {}
  local result_lufs, result_error

  local ok, thrown = xpcall(function()
    -- Render only VO LOC over the current region. The SWS/AW action renders
    -- the selected track's processed output offline and obeys the time selection.
    reaper.Main_OnCommand(40297, 0) -- Track: Unselect all tracks
    reaper.SetTrackSelected(ctx.vo_track, true)
    reaper.GetSet_LoopTimeRange2(
      0, true, false, region.start, region["end"], false
    )
    reaper.SetEditCurPos2(0, region.start, false, false)
    reaper.UpdateArrange()

    -- Unique track name forces a fresh stem filename for every render.
    reaper.GetSetMediaTrackInfo_String(ctx.vo_track, "P_NAME", token, true)

    -- Force all media items online so backgrounding REAPER does not render silence.
    reaper.Main_OnCommand(40101, 0) -- Item: Set all media online

    reaper.Main_OnCommand(command, 0)
    reaper.GetSetMediaTrackInfo_String(ctx.vo_track, "P_NAME", original_name, true)

    -- The SWS action inserts a new stem track. Identify it by its new GUID.
    for i = 0, reaper.CountTracks(0) - 1 do
      local track = reaper.GetTrack(0, i)
      local guid = reaper.GetTrackGUID(track)
      if not before[guid] then
        new_tracks[#new_tracks + 1] = track
      end
    end

    local candidate_item, candidate_take, best_score = nil, nil, math.huge
    for _, track in ipairs(new_tracks) do
      for i = 0, reaper.CountTrackMediaItems(track) - 1 do
        local item = reaper.GetTrackMediaItem(track, i)
        local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
        local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
        local score = math.abs(pos - region.start) +
                      math.abs(len - (region["end"] - region.start))
        if score < best_score then
          local take = reaper.GetActiveTake(item)
          if take then
            local source = reaper.GetMediaItemTake_Source(take)
            local filename = source and reaper.GetMediaSourceFileName(source, "") or ""
            local source_len, is_qn
            if source then source_len, is_qn = reaper.GetMediaSourceLength(source) end
            if filename:find(token, 1, true) and
               math.abs(pos - region.start) <= length_tolerance and
               math.abs(len - expected_length) <= length_tolerance and
               type(source_len) == "number" and not is_qn and
               math.abs(source_len - expected_length) <= length_tolerance and
               reaper.GetMediaSourceNumChannels(source) == 1 then
              candidate_item, candidate_take, best_score = item, take, score
            end
          end
        end
      end
    end

    if not candidate_take then
      result_error = "Offline render rejected: fresh mono stem with matching region position and duration not found"
    else
      local value = get_item_lufs(candidate_item, false)
      if type(value) == "number" then
        result_lufs = value
      else
        result_error = "Could not analyze the offline-rendered VO LOC stem"
      end
    end
  end, debug.traceback)

  release_accessor()
  reaper.GetSetMediaTrackInfo_String(ctx.vo_track, "P_NAME", original_name, true)
  -- Remove only tracks/files created by this render, then restore the original
  -- mute states and the user's track/time selection.
  for i = #new_tracks, 1, -1 do
    local track = new_tracks[i]
    if reaper.ValidatePtr2(0, track, "MediaTrack*") then
      local generated_files = {}
      for item_idx = 0, reaper.CountTrackMediaItems(track) - 1 do
        local item = reaper.GetTrackMediaItem(track, item_idx)
        local take = reaper.GetActiveTake(item)
        if take then
          local source = reaper.GetMediaItemTake_Source(take)
          if source then
            local filename = reaper.GetMediaSourceFileName(source, "")
            if filename and filename:find(token, 1, true) then
              generated_files[filename] = true
            end
          end
        end
      end
      reaper.DeleteTrack(track)
      for filename, _ in pairs(generated_files) do
        os.remove(filename)
        os.remove(filename .. ".reapeaks")
      end
    end
  end

  for i = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, i)
    local guid = reaper.GetTrackGUID(track)
    local mute = original_mutes[guid]
    if mute ~= nil then
      reaper.SetMediaTrackInfo_Value(track, "B_MUTE", mute)
    end
  end
  restore_selected_tracks(selected_tracks)
  for i = 0, reaper.CountMediaItems(0) - 1 do
    local item = reaper.GetMediaItem(0, i)
    reaper.SetMediaItemSelected(item, false)
  end
  for _, item in ipairs(selected_items) do
    if reaper.ValidatePtr2(0, item, "MediaItem*") then
      reaper.SetMediaItemSelected(item, true)
    end
  end
  reaper.GetSet_LoopTimeRange2(0, true, false, old_start, old_end, false)
  reaper.SetEditCurPos2(0, old_cursor, false, false)
  reaper.UpdateArrange()

  if not ok then
    return nil, "Offline render failed: " .. tostring(thrown)
  end
  return result_lufs, result_error
end

-- JSFX slider envelopes use the slider's native units when the envelope range
-- matches the slider range; VST envelopes retain the normalized scale.
local function trim_scale(track, fx, param, env)
  local raw, lo, hi = reaper.TrackFX_GetParam(track, fx, param)
  if not lo or not hi or lo >= 0 or hi < 0 then return nil end
  if not env then return raw, lo, hi, true end
  local br = reaper.BR_EnvAlloc(env, false)
  if not br then return raw, lo, hi, true end
  local _, _, _, _, _, _, emin, emax = reaper.BR_EnvGetProperties(br)
  reaper.BR_EnvFree(br, false)
  if math.abs(emin - lo) < 0.5 and math.abs(emax - hi) < 0.5 then return raw, lo, hi, true end
  if math.abs(emin) < 0.05 and math.abs(emax - 1) < 0.05 then return raw, lo, hi, false end
  -- Fallback: assume native JSFX units when range spans negative to non-negative dB.
  return raw, lo, hi, (emin < 0)
end

local function restore_task(ctx)
  for _, c in ipairs(ctx.controls or {}) do
    if c.points then
      restore_envelope_range(c.env, ctx.range_start, ctx.range_end, c.points)
      c.points = nil
    end
  end
end

local function apply_gain_db(ctx, region, net)
  local targets = {math.max(0, net), math.min(0, net)}
  local actual = 0
  for i, c in ipairs(ctx.controls) do
    local norm, db
    if i == 2 then
      db = math.max(ctx.trim_min, math.min(0, targets[i]))
      norm = db
    else
      norm, db = db_to_normalized(ctx.rx_track, c.fx, c.param, targets[i])
    end
    if not norm or not db then restore_task(ctx); return false, "Invalid gain scale" end
    if math.abs(db - c.db) > 0.001 then
      c.env = reaper.GetFXEnvelope(ctx.rx_track, c.fx, c.param, true)
      if not c.env then restore_task(ctx); return false, "Cannot create envelope" end
      if i == 2 then
        local raw, lo, hi, native = trim_scale(ctx.rx_track, c.fx, c.param, c.env)
        if not raw then restore_task(ctx); return false, "Unknown JS envelope scale" end
        norm = native and db or (db - lo) / (hi - lo)
        if not c.had_env then
          c.before = native and raw or (raw - lo) / (hi - lo)
          c.after = c.before
        end
      end
      if not c.points then c.points = snapshot_envelope_range(c.env, ctx.range_start, ctx.range_end) end
      write_region_gain_automation(c.env, region, norm, c.before, c.after, ctx.epsilon)
      local written = get_envelope_value(c.env, (region.start + region["end"]) * 0.5, math.huge)
      local verify_tol = (i == 2) and 0.01 or 0.001
      if math.abs(written - norm) > verify_tol then
        restore_task(ctx)
        return false, string.format("Envelope verification failed (expected %.4f, got %.4f)", norm, written)
      end
      c.db = db
    end
    actual = actual + db
  end
  return true, actual
end

local function finish_context(ctx, title, message)
  if ctx.finished then return end
  ctx.finished = true
  release_accessor()
  gfx.quit()

  if ctx.rx_track and ctx.original_rx_automode ~= nil then
    reaper.SetMediaTrackInfo_Value(ctx.rx_track, "I_AUTOMODE", ctx.original_rx_automode)
  end

  reaper.GetSet_LoopTimeRange2(
    0, true, false, ctx.old_time_sel_start, ctx.old_time_sel_end, false
  )
  reaper.SetEditCurPos2(0, ctx.old_cursor, false, false)
  reaper.GetSetRepeat(ctx.old_repeat)

  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Match LUFS using offline VO LOC stem renders and Pro-L 2", -1)

  if message and message ~= "" and message:find("ERROR") then
    msg(message, title or "Match LUFS - Errors")
  end
end

local function progress_window(ctx)
  local done = math.min(ctx.task_index - 1, #ctx.tasks)
  local analyzing = ctx.phase == "analysis"
  local fraction = analyzing and (0.2 * ctx.analysis_done / ctx.selected_count)
    or (0.2 + 0.8 * done / math.max(1, #ctx.tasks))
  local w, h = gfx.w, gfx.h
  gfx.set(0.12, 0.13, 0.15, 1); gfx.rect(0, 0, w, h, 1)
  gfx.setfont(1, "Arial", 18)
  gfx.set(0.92, 0.92, 0.94, 1)
  gfx.x, gfx.y = 18, 15
  gfx.drawstr(string.format("Match LUFS  -  %d%%", math.floor(fraction * 100)))
  gfx.set(0.28, 0.29, 0.32, 1); gfx.rect(18, 48, math.max(1,w-36), 18, 1)
  gfx.set(0.23, 0.55, 0.85, 1); gfx.rect(18, 48, math.max(1,w-36)*fraction, 18, 1)
  gfx.set(0.92, 0.92, 0.94, 1); gfx.setfont(1, "Arial", 15)
  gfx.x, gfx.y = 18, 78
  if analyzing then
    gfx.drawstr(string.format("Initial analysis: %d / %d", ctx.analysis_done, ctx.selected_count))
  else
    gfx.drawstr(string.format("Correction: %d / %d  |  Single render", math.min(done+1,#ctx.tasks), #ctx.tasks))
  end
  local bx, by = w-108, h-42
  gfx.set(0.32, 0.33, 0.36, 1); gfx.rect(bx, by, 90, 28, 1)
  gfx.set(1,1,1,1); gfx.x, gfx.y = bx+22, by+6; gfx.drawstr("Cancel")
  gfx.update()
  local key = gfx.getchar()
  local click = gfx.mouse_cap & 1 == 1
  local cancel = key < 0 or key == 27 or (click and gfx.mouse_x >= bx and gfx.mouse_x <= bx+90 and gfx.mouse_y >= by and gfx.mouse_y <= by+28)
  return cancel
end

local function begin_task(ctx)
  if ctx.task_index > #ctx.tasks then
    finish_context(ctx, "Match LUFS - Results", table.concat(ctx.messages, "\n\n"))
    return
  end

  local task = ctx.tasks[ctx.task_index]
  ctx.original_points = nil
  ctx.current_task = task
  ctx.iteration = 0
  ctx.best = nil

  ctx.epsilon = math.max(0.0001, math.min(0.001, (task.region["end"] - task.region.start) / 10))
  ctx.range_start = math.max(0, task.region.start - GAIN_PADDING - ctx.epsilon)
  ctx.range_end = task.region["end"] + GAIN_PADDING + ctx.epsilon
  ctx.controls = {{fx=ctx.fx,param=ctx.param},{fx=ctx.trim_fx,param=ctx.trim_param}}
  local gain = 0
  for i, c in ipairs(ctx.controls) do
    c.env = reaper.GetFXEnvelope(ctx.rx_track, c.fx, c.param, false)
    c.had_env = c.env ~= nil
    local norm = reaper.TrackFX_GetParamNormalized(ctx.rx_track, c.fx, c.param)
    local center = task.item_pos + reaper.GetMediaItemInfo_Value(task.item, "D_LENGTH") * 0.5
    if i == 2 then
      local raw, lo, hi, native = trim_scale(ctx.rx_track, c.fx, c.param, c.env)
      if not raw then gain = nil; break end
      local fallback = native and raw or (raw - lo) / (hi - lo)
      c.before = get_envelope_value(c.env, ctx.range_start, fallback)
      c.after = get_envelope_value(c.env, ctx.range_end, fallback)
      local value = get_envelope_value(c.env, center, fallback)
      c.db = native and value or lo + value * (hi - lo)
    else
      c.before = get_envelope_value(c.env, ctx.range_start, norm)
      c.after = get_envelope_value(c.env, ctx.range_end, norm)
      c.db = normalized_to_db(ctx.rx_track, c.fx, c.param, get_envelope_value(c.env, center, norm))
    end
    if not c.db then gain = nil; break end
    gain = gain + c.db
  end
  coroutine.yield()
  local measured, err = capture_lufs_offline(ctx, task.region)
  ctx.iteration = 1
  coroutine.yield()
  local status = "MATCH"
  local function clamp_gain(g)
    return math.max(ctx.trim_min, math.min(GAIN_MAX_DB, g))
  end
  if not measured then
    status = "FIRST RENDER ERROR: " .. tostring(err)
  elseif math.abs(task.target_lufs - measured) > ctx.tolerance then
    if not gain then
      status = "ERROR: could not read existing Gain"
    else
      local delta = task.target_lufs - measured
      local correction = 0
      if delta > ctx.tolerance then
        correction = delta - ctx.tolerance
      elseif delta < -ctx.tolerance then
        correction = delta + ctx.tolerance
      end
      local candidate = clamp_gain(gain + correction)
      status = "GAIN LIMIT"
      if math.abs(candidate - gain) >= 0.001 then
          local applied, actual = apply_gain_db(ctx, task.region, candidate)
          if not applied then
            status = "GAIN ERROR: " .. tostring(actual)
          else
            status = "UNVERIFIED SINGLE-RENDER CORRECTION"
          end
      end
    end
  end
  ctx.messages[#ctx.messages + 1] = string.format(
    "Item %.2f | %s | Reference %.2f LUFS | Renders measured: %d",
    task.item_pos, status, task.target_lufs, ctx.iteration)

  ctx.controls = nil
  ctx.task_index = ctx.task_index + 1
  ctx.original_points = nil
  ctx.iteration = 0
  coroutine.yield()
  return begin_task(ctx)
end

local function main()

  if reaper.GetPlayState() ~= 0 then
    msg("Stop playback before running Match LUFS.", "Transport is active")
    return
  end

  local ref_track = get_track_by_name(REF_TRACK_NAME)
  local rx_track = get_track_by_name(RX_TRACK_NAME)
  local vo_track = get_track_by_name(VO_TRACK_NAME)
  if not ref_track then msg("Track 'enUS reference' not found", "Error"); return end
  if not rx_track then msg("Track 'RX Edits' not found", "Error"); return end
  if not vo_track then msg("Track 'VO LOC' not found", "Error"); return end

  local render_command = reaper.NamedCommandLookup("_SWS_AWRENDERMONOSMART")
  if not render_command or render_command == 0 then
    msg("Required SWS/AW action not found: Render tracks to mono stem tracks, obeying time selection.", "Missing SWS/AW action")
    return
  end

  local fx, param = find_pro_l2_gain_parameter(rx_track)
  if not fx then
    msg("Could not find FabFilter Pro-L 2 and its 'Gain' parameter on track 'RX Edits'.", "Pro-L 2 not found")
    return
  end

  local trim_fx, trim_param
  for i = 0, fx - 1 do
    local _, name = reaper.TrackFX_GetFXName(rx_track, i, "")
    if (name or ""):lower():find("volume/pan adjustment", 1, true) then
      for j = 0, reaper.TrackFX_GetNumParams(rx_track, i)-1 do
        local _, pname = reaper.TrackFX_GetParamName(rx_track, i, j, "")
        local pn = (pname or ""):lower()
        if pn:find("volume", 1, true) and not pn:find("pan", 1, true) then trim_fx, trim_param = i, j; break end
      end
    end
  end
  if not trim_fx or fx ~= reaper.TrackFX_GetCount(rx_track)-1 then
    msg("RX Edits requires JS: Volume/Pan Adjustment before Pro-L 2, with Pro-L 2 last.", "FX chain error"); return
  end
  local _, t0, t1 = reaper.TrackFX_GetParam(rx_track, trim_fx, trim_param)
  if not t0 or not t1 or math.min(t0,t1) >= 0 or math.max(t0,t1) < 0 then
    msg("Cannot read JS Volume/Pan Adjustment dB range.", "FX parameter error"); return
  end
  local selected_count = reaper.CountSelectedMediaItems(0)
  if selected_count == 0 then msg("No items selected", "Error"); return end

  local ok, input = reaper.GetUserInputs(
    "Match LUFS with Pro-L 2", 1, "LUFS tolerance:", TOLERANCE_DEFAULT
  )
  if not ok then return end
  local tolerance = tonumber(input)
  if not tolerance or tolerance < 0 then
    msg("Invalid LUFS tolerance", "Error")
    return
  end

  local old_sel_start, old_sel_end =
    reaper.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
  local old_cursor = reaper.GetCursorPosition()
  local old_repeat = reaper.GetSetRepeat(-1)
  local old_rx_automode = reaper.GetMediaTrackInfo_Value(rx_track, "I_AUTOMODE")

  reaper.SetMediaTrackInfo_Value(rx_track, "I_AUTOMODE", 1) -- Read automation during offline stem render
  reaper.GetSetRepeat(0)

  reaper.Undo_BeginBlock()

  local ctx = {
    ref_track = ref_track,
    rx_track = rx_track,
    vo_track = vo_track,
    fx = fx,
    param = param,
    trim_fx = trim_fx, trim_param = trim_param, trim_min = math.min(t0,t1),
    tasks = {},
    phase = "analysis",
    analysis_done = 0,
    selected_count = selected_count,
    task_index = 1,
    tolerance = tolerance,
    messages = {},
    old_time_sel_start = old_sel_start,
    old_time_sel_end = old_sel_end,
    old_cursor = old_cursor,
    old_repeat = old_repeat,
    original_rx_automode = old_rx_automode,
    finished = false
  }

  reaper.atexit(function()
    if not ctx.finished then
      release_accessor()
      gfx.quit()
      restore_task(ctx)
      if ctx.rx_track and ctx.original_rx_automode ~= nil then
        reaper.SetMediaTrackInfo_Value(ctx.rx_track, "I_AUTOMODE", ctx.original_rx_automode)
      end
      reaper.GetSet_LoopTimeRange2(0, true, false, ctx.old_time_sel_start, ctx.old_time_sel_end, false)
      reaper.SetEditCurPos2(0, ctx.old_cursor, false, false)
      reaper.GetSetRepeat(ctx.old_repeat)
      reaper.Undo_EndBlock("Match LUFS using offline VO LOC stem renders and Pro-L 2", -1)
    end
  end)

  ctx.task_index = 1
  gfx.init("Match LUFS - Processing", 460, 150)
  local worker = coroutine.create(function()
  local regions = get_regions()
  local tasks, messages = ctx.tasks, ctx.messages
  for i = 0, selected_count - 1 do
    local item = reaper.GetSelectedMediaItem(0, i)
    local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
    local region = find_region_for_item(item, regions)
    if not region then
      messages[#messages + 1] = "Item at " .. string.format("%.2f", pos) .. ": no region found"
    else
      local ref = find_closest_ref_item(ref_track, region, pos)
      if not ref then
        messages[#messages + 1] = "Item at " .. string.format("%.2f", pos) .. ": no reference item in region"
      else
        local target_lufs = get_item_lufs(ref, true)
        coroutine.yield()
        if not target_lufs then
          messages[#messages + 1] = "Item at " .. string.format("%.2f", pos) .. ": could not analyze reference item"
        else
          tasks[#tasks + 1] = {
            item = item,
            item_pos = pos,
            region = region,
            target_lufs = target_lufs
          }
        end
      end
    end
    ctx.analysis_done = i + 1
    coroutine.yield()
  end
    if #ctx.tasks == 0 then
      finish_context(ctx)
      return
    end
    ctx.phase = "correction"
    coroutine.yield()
    begin_task(ctx)
  end)
  local function tick()
    if ctx.finished then return end
    if progress_window(ctx) then
      restore_task(ctx)
      ctx.original_points = nil
      finish_context(ctx)
      return
    end
    local result = table.pack(coroutine.resume(worker))
    while result[1] and type(result[2]) == "function" do
      local response = table.pack(pcall(result[2], table.unpack(result, 3, result.n)))
      if not response[1] then
        result = response
        break
      end
      result = table.pack(coroutine.resume(worker, table.unpack(response, 2, response.n)))
    end
    local ok, err = result[1], result[2]
    if not ok then
      restore_task(ctx)
      finish_context(ctx)
      msg(tostring(err), "Match LUFS - Error")
      return
    end
    if not ctx.finished and coroutine.status(worker) ~= "dead" then
      reaper.defer(tick)
    end
  end
  progress_window(ctx)
  reaper.defer(function() reaper.defer(tick) end)
end

main()
