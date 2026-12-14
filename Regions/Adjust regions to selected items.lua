-- @description Adjust regions to selected items
-- @version 1.0
-- @author MarceAudio
-- @changelog
--   Ajustar todas las regiones a los items seleccionados
--   Inicio = item cuyo inicio está más cerca del inicio de la región
--   Fin = item cuyo final está más cerca del final de la región

reaper.Undo_BeginBlock()

local selCount = reaper.CountSelectedMediaItems(0)

if selCount == 0 then
    reaper.ShowMessageBox("No hay items seleccionados.", "Error", 0)
    return
end

local retval, numMarkers, numRegions = reaper.CountProjectMarkers(0)

for i = 0, numMarkers + numRegions - 1 do

    local retval, isRegion, pos, rgnend, name, idx, color =
        reaper.EnumProjectMarkers3(0, i)

    if isRegion then

        local closestStart = nil
        local closestEnd = nil

        local startDist = math.huge
        local endDist = math.huge

        for j = 0, selCount - 1 do

            local item = reaper.GetSelectedMediaItem(0, j)

            local itemPos =
                reaper.GetMediaItemInfo_Value(item, "D_POSITION")

            local itemLen =
                reaper.GetMediaItemInfo_Value(item, "D_LENGTH")

            local itemEnd = itemPos + itemLen

            local dStart = math.abs(itemPos - pos)
            local dEnd = math.abs(itemEnd - rgnend)

            if dStart < startDist then
                startDist = dStart
                closestStart = itemPos
            end

            if dEnd < endDist then
                endDist = dEnd
                closestEnd = itemEnd
            end
        end

        if closestStart and closestEnd and closestEnd > closestStart then

            reaper.SetProjectMarker3(
                0,
                idx,
                true,
                closestStart,
                closestEnd,
                name,
                color
            )

        end
    end
end

reaper.UpdateArrange()

reaper.Undo_EndBlock(
    "Adjust regions to nearest selected item boundaries",
    -1
)
