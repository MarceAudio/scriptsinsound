-- @description Ajuste de Loudness under / above threshold por item
-- @author MarceAudio
-- @version 2.0
-- @changelog 
--  Permite seleccionar dos valores de LUFS de umbral y sube y baja todos los items por debajo o por encima del mismo, y los lleva a ese valor. Si el campo queda vacio, ignora dicho umbral
--  Requiere la extension SWS (2.12.1 o superior).

local FORCE_MONO     = false   -- true = tratar TODOS los items como mono
local DEBUG          = true    -- true = abre la consola con el detalle por item
local MONO_OFFSET_DB = 10 * math.log(2, 10)  -- 3.0103 dB

local function log(msg)
  if DEBUG then reaper.ShowConsoleMsg(msg .. "\n") end
end

local function vol_to_db(vol)
  if vol <= 0 then return -150 end
  return 20 * math.log(vol, 10)
end

local function parse_val(str)
  if not str then return nil end
  str = str:match("^%s*(.-)%s*$")
  if str == "" or str == "-" then return nil end
  str = str:gsub(",", ".")
  return tonumber(str)
end

-- ============================================================================
-- LOGICA DE PROCESAMIENTO DE AUDIO
-- ============================================================================
local function procesar_items(items, under_val, above_val)
  if under_val and above_val and under_val > above_val then
    reaper.ShowMessageBox(
      "El valor de Under (" .. under_val .. ") no puede ser mayor que Above (" .. above_val .. ").",
      "Valores cruzados", 0
    )
    return false
  end

  if DEBUG then reaper.ClearConsole() end
  log("Item | Canales | LUFS SWS | LUFS mono | Item gain (dB) | LUFS real | Accion / Ganancia (dB)")

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  local subidos, bajados, sin_cambios, omitidos = 0, 0, 0, 0

  for n, item in ipairs(items) do
    local take = reaper.GetActiveTake(item)

    if take and not reaper.TakeIsMIDI(take) then
      local ok, lufs_sws = reaper.NF_AnalyzeTakeLoudness_IntegratedOnly(take)

      if ok and lufs_sws and lufs_sws > -200 and lufs_sws < 100 then
        local source = reaper.GetMediaItemTake_Source(take)
        local nch = reaper.GetMediaSourceNumChannels(source)

        local lufs_mono = lufs_sws
        if FORCE_MONO or nch == 1 then
          lufs_mono = lufs_sws - MONO_OFFSET_DB
        end

        local vol         = reaper.GetMediaItemInfo_Value(item, "D_VOL")
        local gain_actual = vol_to_db(vol)
        local lufs_real   = lufs_mono + gain_actual

        if under_val and lufs_real < under_val then
          local gain_extra = under_val - lufs_real
          reaper.SetMediaItemInfo_Value(item, "D_VOL", vol * 10 ^ (gain_extra / 20))
          subidos = subidos + 1
          log(string.format("%d | %d | %.2f | %.2f | %.2f | %.2f | UNDER (%+.2f dB -> %.2f LUFS)",
            n, nch, lufs_sws, lufs_mono, gain_actual, lufs_real, gain_extra, under_val))

        elseif above_val and lufs_real > above_val then
          local gain_extra = above_val - lufs_real
          reaper.SetMediaItemInfo_Value(item, "D_VOL", vol * 10 ^ (gain_extra / 20))
          bajados = bajados + 1
          log(string.format("%d | %d | %.2f | %.2f | %.2f | %.2f | ABOVE (%+.2f dB -> %.2f LUFS)",
            n, nch, lufs_sws, lufs_mono, gain_actual, lufs_real, gain_extra, above_val))

        else
          sin_cambios = sin_cambios + 1
          log(string.format("%d | %d | %.2f | %.2f | %.2f | %.2f | sin cambios",
            n, nch, lufs_sws, lufs_mono, gain_actual, lufs_real))
        end
      else
        omitidos = omitidos + 1
        log(n .. " | omitido (silencio o fallo en el analisis)")
      end
    else
      omitidos = omitidos + 1
      log(n .. " | omitido (sin take de audio)")
    end
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Ajustar Loudness LUFS-I (Under / Above)", -1)

  reaper.ShowMessageBox(
    "Under (subidos): " .. subidos ..
    "\nAbove (bajados): " .. bajados ..
    "\nSin cambios: " .. sin_cambios ..
    "\nOmitidos: " .. omitidos,
    "Listo", 0
  )
  return true
end

-- ============================================================================
-- INTERFAZ GRAFICA MODERNA (GFX)
-- ============================================================================
local function set_color(hex, alpha)
  local r = ((hex >> 16) & 0xFF) / 255
  local g = ((hex >> 8)  & 0xFF) / 255
  local b = (hex & 0xFF) / 255
  gfx.set(r, g, b, alpha or 1)
end

local function draw_round_rect(x, y, w, h, r, fill)
  r = math.min(r, w / 2, h / 2)
  if fill then
    gfx.rect(x + r, y, w - 2 * r, h, true)
    gfx.rect(x, y + r, w, h - 2 * r, true)
    gfx.circle(x + r, y + r, r, true, true)
    gfx.circle(x + w - r - 1, y + r, r, true, true)
    gfx.circle(x + r, y + h - r - 1, r, true, true)
    gfx.circle(x + w - r - 1, y + h - r - 1, r, true, true)
  else
    gfx.line(x + r, y, x + w - r, y)
    gfx.line(x + r, y + h, x + w - r, y + h)
    gfx.line(x, y + r, x, y + h - r)
    gfx.line(x + w, y + r, x + w, y + h - r)
    gfx.arc(x + r, y + r, r, -math.pi / 2, 0, true)
    gfx.arc(x + w - r, y + r, r, 0, math.pi / 2, true)
    gfx.arc(x + w - r, y + h - r, r, math.pi / 2, math.pi, true)
    gfx.arc(x + r, y + h - r, r, math.pi, 3 * math.pi / 2, true)
  end
end

local function point_in_rect(px, py, x, y, w, h)
  return px >= x and px <= x + w and py >= y and py <= y + h
end

local function main()
  if not reaper.NF_AnalyzeTakeLoudness_IntegratedOnly then
    reaper.ShowMessageBox("Este script necesita la extension SWS (version 2.12.1 o superior).", "Falta SWS", 0)
    return
  end

  local items = {}
  local sel_count = reaper.CountSelectedMediaItems(0)

  if sel_count > 0 then
    for i = 0, sel_count - 1 do
      items[#items + 1] = reaper.GetSelectedMediaItem(0, i)
    end
  else
    for t = 0, reaper.CountSelectedTracks(0) - 1 do
      local track = reaper.GetSelectedTrack(0, t)
      for i = 0, reaper.CountTrackMediaItems(track) - 1 do
        items[#items + 1] = reaper.GetTrackMediaItem(track, i)
      end
    end
  end

  if #items == 0 then
    reaper.ShowMessageBox("No hay items ni tracks seleccionados.", "Nada para procesar", 0)
    return
  end

  -- Configuracion de ventana
  local win_w, win_h = 360, 235
  local _, _, scr_w, scr_h = reaper.my_getViewport(0, 0, 0, 0, 0, 0, 0, 0, true)
  gfx.init("Loudness Normalizer (LUFS-I)", win_w, win_h, 0, (scr_w - win_w) / 2, (scr_h - win_h) / 2)

  -- Estado de la UI
  local fields = {
    { id = "under", label = "Under", sub = "Sube todo lo que este debajo a este LUFS", text = "", x = 24, y = 62, w = 312, h = 36 },
    { id = "above", label = "Above", sub = "Baja todo lo que este arriba a este LUFS",  text = "", x = 24, y = 122, w = 312, h = 36 }
  }
  local active_field = 1
  local last_mouse_cap = 0

  -- Paleta de colores (Dark Modern)
  local COL_BG          = 0x18181B
  local COL_INPUT_BG    = 0x27272A
  local COL_INPUT_BDR   = 0x3F3F46
  local COL_ACCENT      = 0x3B82F6
  local COL_ACCENT_HOV  = 0x2563EB
  local COL_BTN_SEC     = 0x27272A
  local COL_BTN_SEC_HOV = 0x3F3F46
  local COL_TEXT        = 0xF4F4F5
  local COL_TEXT_MUTED  = 0xA1A1AA
  local COL_PLACEHOLDER = 0x52525B

  local function ejecutar()
    local u_val = parse_val(fields[1].text)
    local a_val = parse_val(fields[2].text)

    if not u_val and not a_val then
      gfx.quit()
      return
    end

    if procesar_items(items, u_val, a_val) then
      gfx.quit()
    end
  end

  local function loop()
    local char = gfx.getchar()
    if char < 0 or char == 27 then -- Ventana cerrada o ESC
      gfx.quit()
      return
    end

    -- Manejo de teclado
    if char == 9 then -- TAB cambia de campo
      active_field = (active_field == 1) and 2 or 1
    elseif char == 13 then -- ENTER ejecuta
      ejecutar()
      return
    elseif char == 8 then -- BACKSPACE borra ultimo caracter
      local t = fields[active_field].text
      if #t > 0 then
        fields[active_field].text = t:sub(1, #t - 1)
      end
    elseif char == 6579564 then -- DELETE limpia la celda
      fields[active_field].text = ""
    elseif char >= 32 and char <= 126 then
      local c = string.char(char)
      if c:match("[%d%-%.%,]") and #fields[active_field].text < 10 then
        fields[active_field].text = fields[active_field].text .. c
      end
    end

    -- Fondo general
    set_color(COL_BG)
    gfx.rect(0, 0, win_w, win_h, true)

    -- Encabezado
    gfx.setfont(1, "Segoe UI", 17, string.byte("b"))
    set_color(COL_TEXT)
    gfx.x, gfx.y = 24, 18
    gfx.drawstr("Target Loudness (LUFS-I)")

    gfx.setfont(2, "Segoe UI", 12)
    set_color(COL_TEXT_MUTED)
    gfx.x, gfx.y = 24, 38
    gfx.drawstr(#items .. " item(s) seleccionado(s)  |  Vacio = omitir")

    -- Deteccion de clic del mouse
    local mx, my = gfx.mouse_x, gfx.mouse_y
    local clicked = (gfx.mouse_cap & 1 == 1) and (last_mouse_cap & 1 == 0)

    -- Dibujar Cajas de Texto (Under y Above)
    for i, f in ipairs(fields) do
      if clicked and point_in_rect(mx, my, f.x, f.y, f.w, f.h) then
        active_field = i
      end

      local is_active = (active_field == i)

      -- Fondo y borde de la caja
      set_color(COL_INPUT_BG)
      draw_round_rect(f.x, f.y, f.w, f.h, 6, true)

      set_color(is_active and COL_ACCENT or COL_INPUT_BDR)
      draw_round_rect(f.x, f.y, f.w, f.h, 6, false)

      -- Etiqueta izquierda (Under / Above)
      gfx.setfont(3, "Segoe UI", 14, string.byte("b"))
      set_color(is_active and COL_TEXT or COL_TEXT_MUTED)
      gfx.x, gfx.y = f.x + 12, f.y + 10
      gfx.drawstr(f.label)

      -- Valor numerico o placeholder a la derecha
      gfx.setfont(4, "Segoe UI", 15)
      local display_str = f.text
      if display_str == "" then
        set_color(COL_PLACEHOLDER)
        display_str = "--.- LUFS"
      else
        set_color(COL_TEXT)
      end

      -- Cursor parpadeante si esta activo
      local cursor = ""
      if is_active and (math.floor(reaper.time_precise() * 2) % 2 == 0) then
        cursor = "|"
      end

      local full_str = (f.text == "" and is_active) and cursor or (display_str .. cursor)
      local str_w = gfx.measurestr(full_str)
      gfx.x = f.x + f.w - str_w - 14
      gfx.y = f.y + 9
      gfx.drawstr(full_str)
    end

    -- Botones inferiores
    local btn_y, btn_h = 178, 34
    local btn_cancel_x, btn_cancel_w = 24, 148
    local btn_ok_x, btn_ok_w = 188, 148

    -- Boton Cancelar
    local hov_cancel = point_in_rect(mx, my, btn_cancel_x, btn_y, btn_cancel_w, btn_h)
    set_color(hov_cancel and COL_BTN_SEC_HOV or COL_BTN_SEC)
    draw_round_rect(btn_cancel_x, btn_y, btn_cancel_w, btn_h, 6, true)

    gfx.setfont(5, "Segoe UI", 13, string.byte("b"))
    set_color(COL_TEXT_MUTED)
    local cw = gfx.measurestr("Cancelar")
    gfx.x = btn_cancel_x + (btn_cancel_w - cw) / 2
    gfx.y = btn_y + 9
    gfx.drawstr("Cancelar")

    if clicked and hov_cancel then
      gfx.quit()
      return
    end

    -- Boton Aplicar
    local hov_ok = point_in_rect(mx, my, btn_ok_x, btn_y, btn_ok_w, btn_h)
    set_color(hov_ok and COL_ACCENT_HOV or COL_ACCENT)
    draw_round_rect(btn_ok_x, btn_y, btn_ok_w, btn_h, 6, true)

    set_color(0xFFFFFF)
    local ow = gfx.measurestr("Aplicar")
    gfx.x = btn_ok_x + (btn_ok_w - ow) / 2
    gfx.y = btn_y + 9
    gfx.drawstr("Aplicar")

    if clicked and hov_ok then
      ejecutar()
      return
    end

    last_mouse_cap = gfx.mouse_cap
    gfx.update()
    reaper.defer(loop)
  end

  loop()
end

main()
