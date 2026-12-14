-- @description Prepare item for beign recorded
-- @version 1.0
-- @author MarceAudio
-- @changelog
--    Crear loop entre item seleccionado y el siguiente en el mismo track

function main()
    local item = reaper.GetSelectedMediaItem(0, 0)
    if not item then
        reaper.ShowMessageBox("No hay ningún ítem seleccionado.", "Error", 0)
        return
    end

    local track = reaper.GetMediaItem_Track(item)
    local item_start = reaper.GetMediaItemInfo_Value(item, "D_POSITION")

    -- buscar el próximo ítem en el mismo track
    local item_count = reaper.CountTrackMediaItems(track)
    local next_start = nil

    for i = 0, item_count-1 do
        local it = reaper.GetTrackMediaItem(track, i)
        if it ~= item then
            local pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
            if pos > item_start then
                if not next_start or pos < next_start then
                    next_start = pos
                end
            end
        end
    end

    if not next_start then
        reaper.ShowMessageBox("No se encontró un ítem siguiente en el mismo track.", "Info", 0)
        return
    end

    -- setear loop points
    reaper.GetSet_LoopTimeRange(true, true, item_start, next_start, false)

    -- mover cursor al inicio del ítem seleccionado
    reaper.SetEditCurPos(item_start, true, true)
end

reaper.Undo_BeginBlock()
main()
reaper.Undo_EndBlock("Crear loop entre ítem seleccionado y el siguiente", -1)

