-- @description Add Take Markers on transients (Modern Dark GUI + Silence Gap + Pre-roll)
-- @author MarceAudio
-- @version 2.3
-- @changelog
--   Agrega el parametro "Pre-roll (ms)" (por defecto 20 ms) para desplazar los take markers
--   hacia la izquierda del filo de la transiente.
--   Mantiene Silencio min. (release/rearmado), memoria ExtState y GUI oscura redondeada.

-- ============================================================================
-- CONFIGURACION GENERAL
-- ============================================================================
local EXT_SECTION      = "TakeMarkersTransientsGUI"
local MARKER_NAME      = ""       -- Nombre opcional ("" = sin texto, mas limpio)
local MARKER_COLOR_HEX = 0x38BDF8 -- Celeste (nil = color por defecto de REAPER)

-- Valores por defecto
local DEF_SEP_MS     = "250"
local DEF_THR_DB     = "-20.0"
local DEF_HOLD_MS    = "30.0"
local DEF_GAP_MS     = "150.0"
local DEF_PREROLL_MS = "20"
local DEF_WIN_MS     = "5.0"

-- ============================================================================
-- UTILIDADES
-- ============================================================================
local function db_to_amp(db)
  return 10 ^ (db / 20)
end

local function hex_to_take_marker_color(hex)
  if not hex then return 0 end
  local r = (hex >> 16) & 0xFF
  local g = (hex >> 8)  & 0xFF
  local b = hex & 0xFF
  return reaper.ColorToNative(r, g, b) | 0x1000000
end

local function parse_val(str)
  if not str then return nil end
  str = str:match("^%s*(.-)%s*$")
  if str == "" or str == "-" then return nil end
  str = str:gsub(",", ".")
  return tonumber(str)
end

-- ============================================================================
-- UTILIDADES DE DIBUJO (GFX MODERNO REDONDEADO)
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

-- ============================================================================
-- DETECCION DE TRANSIENTES (CON HISTERESIS / SILENCIO MINIMO DE REARMADO)
-- ============================================================================
local function detect_valid_transients(item, take, thresh_amp, min_sep_ms, min_hold_ms, min_gap_ms, window_ms)
  local src = reaper.GetMediaItemTake_Source(take)
  if not src then return {} end

  local sr  = reaper.GetMediaSourceSampleRate(src)
  local nch = reaper.GetMediaSourceNumChannels(src)
  if not sr or sr <= 0 or not nch or nch <= 0 then return {} end

  local item_len   = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
  local item_vol   = reaper.GetMediaItemInfo_Value(item, "D_VOL")
  local take_vol   = reaper.GetMediaItemTakeInfo_Value(take, "D_VOL")
  local total_gain = item_vol * take_vol

  local accessor = reaper.CreateTakeAudioAccessor(take)
  if not accessor then return {} end

  local win_samples      = math.max(1, math.floor(sr * (window_ms / 1000.0)))
  local min_hold_windows = math.max(1, math.ceil(min_hold_ms / window_ms))
  local min_gap_windows  = math.max(1, math.ceil(min_gap_ms / window_ms))
  local min_sep_sec      = min_sep_ms / 1000.0

  local buf = reaper.new_array(win_samples * nch)
  local transients = {}

  local pos = 0.0
  local above_count = 0
  local below_count = 0
  local candidate_time = nil
  local in_sound = false
  local last_accepted_rel_time = -math.huge

  while pos < item_len do
    local samples_to_read = win_samples
    if pos + (win_samples / sr) > item_len then
      samples_to_read = math.floor((item_len - pos) * sr)
    end
    if samples_to_read <= 0 then break end

    local ret = reaper.GetAudioAccessorSamples(accessor, sr, nch, pos, samples_to_read, buf)
    if ret > 0 then
      local sum_sq = 0.0
      local total_vals = samples_to_read * nch
      for i = 1, total_vals do
        local s = buf[i] * total_gain
        sum_sq = sum_sq + (s * s)
      end
      local rms = math.sqrt(sum_sq / total_vals)

      if rms >= thresh_amp then
        -- Volvio a haber sonido: se reinicia el contador de silencio
        below_count = 0

        if not in_sound then
          if above_count == 0 then
            candidate_time = pos
          end
          above_count = above_count + 1

          if above_count >= min_hold_windows then
            in_sound = true
            if (candidate_time - last_accepted_rel_time) > min_sep_sec then
              transients[#transients + 1] = candidate_time
              last_accepted_rel_time = candidate_time
            end
          end
        end
      else
        if in_sound then
          -- Dentro de un globito/frase: exigir silencio sostenido para rearmar
          below_count = below_count + 1
          if below_count >= min_gap_windows then
            in_sound = false
            above_count = 0
            below_count = 0
            candidate_time = nil
          end
        else
          -- Aun no superaba min_hold_windows (click/pop aislado): resetear
          above_count = 0
          candidate_time = nil
        end
      end
    end

    pos = pos + (samples_to_read / sr)
  end

  reaper.DestroyAudioAccessor(accessor)
  return transients
end

local function procesar_items(min_sep_ms, thresh_db, min_hold_ms, min_gap_ms, preroll_ms, window_ms, clear_old)
  local sel_count = reaper.CountSelectedMediaItems(0)
  if sel_count == 0 then
    return false, "Seleccioná al menos un ítem de audio en REAPER."
  end

  local thresh_amp   = db_to_amp(thresh_db)
  local marker_color = hex_to_take_marker_color(MARKER_COLOR_HEX)
  local preroll_sec  = preroll_ms / 1000.0
  local total_added  = 0
  local items_ok     = 0

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  for i = 0, sel_count - 1 do
    local item = reaper.GetSelectedMediaItem(0, i)
    local take = reaper.GetActiveTake(item)

    if take and not reaper.TakeIsMIDI(take) then
      if clear_old then
        local num_tm = reaper.GetNumTakeMarkers(take)
        for m = num_tm - 1, 0, -1 do
          reaper.DeleteTakeMarker(take, m)
        end
      end

      local start_offs = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
      local playrate   = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
      local transients = detect_valid_transients(
        item, take, thresh_amp, min_sep_ms, min_hold_ms, min_gap_ms, window_ms
      )

      for _, rel_t in ipairs(transients) do
        local adjusted_rel_t = math.max(0.0, rel_t - preroll_sec)
        local src_pos = start_offs + (adjusted_rel_t * playrate)
        reaper.SetTakeMarker(take, -1, MARKER_NAME, src_pos, marker_color)
        total_added = total_added + 1
      end
      items_ok = items_ok + 1
    end
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock(
    "Add Take Markers (>" .. min_sep_ms .. "ms, gap " .. min_gap_ms .. "ms, pre-roll " .. preroll_ms .. "ms)",
    -1
  )

  return true, string.format("Listo: %d take marker(s) en %d ítem(s).", total_added, items_ok)
end

-- ============================================================================
-- INTERFAZ GRAFICA MODERNA (GFX)
-- ============================================================================
local function main()
  local win_w, win_h = 400, 481
  local _, _, scr_w, scr_h = reaper.my_getViewport(0, 0, 0, 0, 0, 0, 0, 0, true)
  gfx.init("Take Markers - Transientes", win_w, win_h, 0, (scr_w - win_w) / 2, (scr_h - win_h) / 2)

  -- Cargar ultimos valores guardados
  local s_sep     = reaper.GetExtState(EXT_SECTION, "min_sep")
  local s_thr     = reaper.GetExtState(EXT_SECTION, "thresh_db")
  local s_hold    = reaper.GetExtState(EXT_SECTION, "min_hold")
  local s_gap     = reaper.GetExtState(EXT_SECTION, "min_gap")
  local s_preroll = reaper.GetExtState(EXT_SECTION, "preroll_ms")
  local s_win     = reaper.GetExtState(EXT_SECTION, "win_ms")
  local s_clr     = reaper.GetExtState(EXT_SECTION, "clear_old")

  local fields = {
    {
      label = "Separación mín.",
      unit  = "ms",
      text  = (s_sep ~= "") and s_sep or DEF_SEP_MS,
      x = 24, y = 70, w = 352, h = 38
    },
    {
      label = "Umbral (respiraciones)",
      unit  = "dB",
      text  = (s_thr ~= "") and s_thr or DEF_THR_DB,
      x = 24, y = 118, w = 352, h = 38
    },
    {
      label = "Hold mín. (clicks)",
      unit  = "ms",
      text  = (s_hold ~= "") and s_hold or DEF_HOLD_MS,
      x = 24, y = 166, w = 352, h = 38
    },
    {
      label = "Silencio mín. (release)",
      unit  = "ms",
      text  = (s_gap ~= "") and s_gap or DEF_GAP_MS,
      x = 24, y = 214, w = 352, h = 38
    },
    {
      label = "Pre-roll (izquierda)",
      unit  = "ms",
      text  = (s_preroll ~= "") and s_preroll or DEF_PREROLL_MS,
      x = 24, y = 262, w = 352, h = 38
    },
    {
      label = "Ventana de análisis",
      unit  = "ms",
      text  = (s_win ~= "") and s_win or DEF_WIN_MS,
      x = 24, y = 310, w = 352, h = 38
    }
  }

  local clear_old      = (s_clr ~= "0")
  local active_field   = 5 -- Inicia en Pre-roll (ms)
  local last_mouse_cap = 0
  local status_msg     = ""
  local status_is_err  = false

  -- Paleta moderna oscura con acento celeste
  local COL_BG          = 0x18181B
  local COL_INPUT_BG    = 0x202024
  local COL_BORDER      = 0x3F3F46
  local COL_ACCENT      = 0x38BDF8
  local COL_ACCENT_HOV  = 0x7DD3FC
  local COL_BTN_SEC     = 0x27272A
  local COL_BTN_SEC_HOV = 0x3F3F46
  local COL_TEXT        = 0xF4F4F5
  local COL_TEXT_MUTED  = 0xA1A1AA
  local COL_SUCCESS     = 0x38BDF8
  local COL_ERROR       = 0xF87171

  local function ejecutar()
    local sep_val     = parse_val(fields[1].text)
    local thr_val     = parse_val(fields[2].text)
    local hold_val    = parse_val(fields[3].text)
    local gap_val     = parse_val(fields[4].text)
    local preroll_val = parse_val(fields[5].text)
    local win_val     = parse_val(fields[6].text)

    if not sep_val or sep_val < 0 then
      status_msg, status_is_err = "Separación mín. inválida (usar >= 0).", true
      return
    end
    if not thr_val or thr_val > 0 then
      status_msg, status_is_err = "Umbral inválido (usar dB <= 0, ej: -20).", true
      return
    end
    if not hold_val or hold_val <= 0 then
      status_msg, status_is_err = "Hold mín. inválido (usar > 0 ms).", true
      return
    end
    if not gap_val or gap_val < 0 then
      status_msg, status_is_err = "Silencio mín. inválido (usar >= 0 ms).", true
      return
    end
    if not preroll_val or preroll_val < 0 then
      status_msg, status_is_err = "Pre-roll inválido (usar >= 0 ms).", true
      return
    end
    if not win_val or win_val <= 0 then
      status_msg, status_is_err = "Ventana inválida (usar > 0 ms).", true
      return
    end

    -- Guardar configuracion
    reaper.SetExtState(EXT_SECTION, "min_sep",    tostring(sep_val),     true)
    reaper.SetExtState(EXT_SECTION, "thresh_db",  tostring(thr_val),     true)
    reaper.SetExtState(EXT_SECTION, "min_hold",   tostring(hold_val),    true)
    reaper.SetExtState(EXT_SECTION, "min_gap",    tostring(gap_val),     true)
    reaper.SetExtState(EXT_SECTION, "preroll_ms", tostring(preroll_val), true)
    reaper.SetExtState(EXT_SECTION, "win_ms",     tostring(win_val),     true)
    reaper.SetExtState(EXT_SECTION, "clear_old",  clear_old and "1" or "0", true)

    local ok, msg = procesar_items(sep_val, thr_val, hold_val, gap_val, preroll_val, win_val, clear_old)
    status_msg = msg
    status_is_err = not ok
  end

  local function loop()
    local char = gfx.getchar()
    if char < 0 or char == 27 then -- Cerrar o ESC
      gfx.quit()
      return
    end

    -- Atajos de teclado
    if char == 9 then -- TAB
      active_field = (active_field % #fields) + 1
    elseif char == 13 then -- ENTER
      ejecutar()
    elseif char == 8 then -- BACKSPACE
      local t = fields[active_field].text
      if #t > 0 then
        fields[active_field].text = t:sub(1, #t - 1)
      end
    elseif char == 6579564 then -- DELETE limpia el campo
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

    local mx, my  = gfx.mouse_x, gfx.mouse_y
    local clicked = (gfx.mouse_cap & 1 == 1) and (last_mouse_cap & 1 == 0)

    -- Encabezado
    local sel_count = reaper.CountSelectedMediaItems(0)
    gfx.setfont(1, "Segoe UI", 17, string.byte("b"))
    set_color(COL_TEXT)
    gfx.x, gfx.y = 24, 18
    gfx.drawstr("Take Markers por Transientes")

    gfx.setfont(2, "Segoe UI", 12)
    set_color(COL_TEXT_MUTED)
    gfx.x, gfx.y = 24, 40
    gfx.drawstr(sel_count .. " ítem(s) seleccionado(s)  •  Tab = siguiente campo")

    -- Cajas de texto numericas
    for i, f in ipairs(fields) do
      if clicked and point_in_rect(mx, my, f.x, f.y, f.w, f.h) then
        active_field = i
      end

      local is_active = (active_field == i)

      set_color(COL_INPUT_BG)
      draw_round_rect(f.x, f.y, f.w, f.h, 8, true)

      set_color(is_active and COL_ACCENT or COL_BORDER)
      draw_round_rect(f.x, f.y, f.w, f.h, 8, false)

      -- Etiqueta izquierda
      gfx.setfont(3, "Segoe UI", 13, string.byte("b"))
      set_color(is_active and COL_TEXT or COL_TEXT_MUTED)
      gfx.x, gfx.y = f.x + 12, f.y + 10
      gfx.drawstr(f.label)

      -- Unidad a la derecha
      gfx.setfont(4, "Segoe UI", 12)
      set_color(COL_TEXT_MUTED)
      local uw = gfx.measurestr(f.unit)
      gfx.x, gfx.y = f.x + f.w - uw - 12, f.y + 11
      gfx.drawstr(f.unit)

      -- Valor numerico + cursor
      gfx.setfont(5, "Segoe UI", 15)
      set_color(COL_TEXT)
      local cursor = (is_active and (math.floor(reaper.time_precise() * 2) % 2 == 0)) and "|" or ""
      local full_str = f.text .. cursor
      local sw = gfx.measurestr(full_str)
      gfx.x, gfx.y = f.x + f.w - uw - sw - 20, f.y + 9
      gfx.drawstr(full_str)
    end

    -- Checkbox redondeado: Borrar take markers previos
    local chk_x, chk_y, chk_w, chk_h = 24, 362, 352, 26
    if clicked and point_in_rect(mx, my, chk_x, chk_y, chk_w, chk_h) then
      clear_old = not clear_old
    end

    set_color(clear_old and COL_ACCENT or COL_INPUT_BG)
    draw_round_rect(chk_x, chk_y + 3, 18, 18, 5, true)
    set_color(clear_old and COL_ACCENT or COL_BORDER)
    draw_round_rect(chk_x, chk_y + 3, 18, 18, 5, false)

    if clear_old then
      set_color(0x09090B)
      gfx.line(chk_x + 4, chk_y + 12, chk_x + 8, chk_y + 16)
      gfx.line(chk_x + 8, chk_y + 16, chk_x + 14, chk_y + 8)
    end

    gfx.setfont(6, "Segoe UI", 12)
    set_color(COL_TEXT_MUTED)
    gfx.x, gfx.y = chk_x + 26, chk_y + 4
    gfx.drawstr("Borrar take markers previos antes de analizar")

    -- Mensaje de estado (resultado o error)
    gfx.setfont(7, "Segoe UI", 12)
    if status_msg ~= "" then
      set_color(status_is_err and COL_ERROR or COL_SUCCESS)
      gfx.x, gfx.y = 24, 394
      gfx.drawstr(status_msg)
    end

    -- Botones inferiores
    local btn_y, btn_h = 424, 36
    local cancel_x, cancel_w = 24, 140
    local ok_x, ok_w = 180, 196

    -- Cerrar
    local hov_cancel = point_in_rect(mx, my, cancel_x, btn_y, cancel_w, btn_h)
    set_color(hov_cancel and COL_BTN_SEC_HOV or COL_BTN_SEC)
    draw_round_rect(cancel_x, btn_y, cancel_w, btn_h, 8, true)
    gfx.setfont(8, "Segoe UI", 13, string.byte("b"))
    set_color(COL_TEXT_MUTED)
    local cw = gfx.measurestr("Cerrar")
    gfx.x, gfx.y = cancel_x + (cancel_w - cw) / 2, btn_y + 10
    gfx.drawstr("Cerrar")

    if clicked and hov_cancel then
      gfx.quit()
      return
    end

    -- Aplicar
    local hov_ok = point_in_rect(mx, my, ok_x, btn_y, ok_w, btn_h)
    set_color(hov_ok and COL_ACCENT_HOV or COL_ACCENT)
    draw_round_rect(ok_x, btn_y, ok_w, btn_h, 8, true)
    set_color(0x09090B)
    local ow = gfx.measurestr("Aplicar Take Markers")
    gfx.x, gfx.y = ok_x + (ok_w - ow) / 2, btn_y + 10
    gfx.drawstr("Aplicar Take Markers")

    if clicked and hov_ok then
      ejecutar()
    end

    last_mouse_cap = gfx.mouse_cap
    gfx.update()
    reaper.defer(loop)
  end

  loop()
end

main()
