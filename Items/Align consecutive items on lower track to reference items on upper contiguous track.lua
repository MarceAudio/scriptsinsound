-- @description Align consecutive items on lower track to reference items on upper contiguous track
-- @author MarceAudio
-- @version 1.0
-- @changelog
--   Alinea en orden (1 a 1) todos los items del track inferior a la posicion de inicio
--   de los items separados del track superior contiguo.

-- ============================================================================
-- UTILIDADES
-- ============================================================================
local function get_sorted_track_items(track)
  local items = {}
  local count = reaper.CountTrackMediaItems(track)
  for i = 0, count - 1 do
    local item = reaper.GetTrackMediaItem(track, i)
    local pos  = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
    items[#items + 1] = { item = item, pos = pos }
  end
  table.sort(items, function(a, b) return a.pos < b.pos end)
  return items
end

-- ============================================================================
-- MAIN
-- ============================================================================
local function main()
  local sel_tracks = reaper.CountSelectedTracks(0)
  if sel_tracks ~= 2 then
    reaper.ShowMessageBox(
      "Seleccioná los 2 tracks contiguos:\n• El track de arriba (referencia con ítems separados).\n• El track de abajo (ítems consecutivos a alinear).",
      "Selección inválida", 0
    )
    return
  end

  local tr_a = reaper.GetSelectedTrack(0, 0)
  local tr_b = reaper.GetSelectedTrack(0, 1)

  local num_a = reaper.GetMediaTrackInfo_Value(tr_a, "IP_TRACKNUMBER")
  local num_b = reaper.GetMediaTrackInfo_Value(tr_b, "IP_TRACKNUMBER")

  local ref_track, dst_track
  local ref_num, dst_num
  if num_a < num_b then
    ref_track, dst_track = tr_a, tr_b
    ref_num, dst_num     = num_a, num_b
  else
    ref_track, dst_track = tr_b, tr_a
    ref_num, dst_num     = num_b, num_a
  end

  -- Validar que sean contiguos
  if (dst_num - ref_num) ~= 1 then
    reaper.ShowMessageBox(
      "Los 2 tracks seleccionados no están contiguos.\nAsegurate de que el track a alinear esté justo debajo del track de referencia.",
      "Tracks no contiguos", 0
    )
    return
  end

  local ref_items = get_sorted_track_items(ref_track)
  local dst_items = get_sorted_track_items(dst_track)

  if #ref_items == 0 then
    reaper.ShowMessageBox("El track superior (referencia) no tiene ítems.", "Sin referencia", 0)
    return
  end

  if #dst_items == 0 then
    reaper.ShowMessageBox("El track inferior no tiene ítems para alinear.", "Sin ítems", 0)
    return
  end

  local total_to_align = math.min(#ref_items, #dst_items)

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  for i = 1, total_to_align do
    local target_pos = ref_items[i].pos
    reaper.SetMediaItemInfo_Value(dst_items[i].item, "D_POSITION", target_pos)
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Align lower track items to upper track by order", -1)

  -- Avisar solo si las cantidades no coincidieron
  if #ref_items ~= #dst_items then
    reaper.ShowMessageBox(
      string.format(
        "Se alinearon %d ítem(s).\n\nAviso: las cantidades no coinciden.\n• Track superior: %d ítems\n• Track inferior: %d ítems",
        total_to_align, #ref_items, #dst_items
      ),
      "Alineación completada con diferencia", 0
    )
  end
end

main()
