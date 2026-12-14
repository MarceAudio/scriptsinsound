-- @description Loop con 1.5s de preroll hasta el final del ítem seleccionado
-- @author MarceAudio
-- @version 1.0
-- @changelog
--   Al seleccionar un item, hace un loop con 1.5s de preroll hasta el final del ítem seleccionado

function main()
  -- Obtener el item seleccionado
  local item = reaper.GetSelectedMediaItem(0, 0)
  if not item then
    reaper.ShowMessageBox("No hay ítem seleccionado.", "Error", 0)
    return
  end

  -- Obtener posición y longitud del item
  local item_pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  local item_len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
  local item_end = item_pos + item_len

  -- Calcular inicio del loop con preroll de 1.5 segundos
  local loop_start = item_pos - 1.5
  if loop_start < 0 then loop_start = 0 end -- evitar valores negativos

  -- Ajustar loop points en Reaper
  reaper.GetSet_LoopTimeRange(true, true, loop_start, item_end, false)

  -- (Opcional) Mover el cursor al inicio del loop
  reaper.SetEditCurPos(loop_start, true, false)
end

reaper.Undo_BeginBlock()
main()
reaper.Undo_EndBlock("Loop con 1.5s de preroll al final del ítem", -1)

