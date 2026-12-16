-- @description Import new enUS reference region matching
-- @author MarceAudio
-- @version 2.0.2
-- @changelog
--   Importa nuevas enUS reference desde un directorio, eligiendo si matchear lo asignado a matrix o no.

local NEW_TRACK_NAME   = "enUS reference new"
local TARGET_MATRIX_TR = "vo loc"
local PREFIX_LEN       = 4
local COPY_TO_PROJECT  = true
local TRACK_COLOR_HEX  = 0x7DD3FC -- Celeste clarito (RGB: 125, 211, 252)

local EXTS = { wav=true, flac=true, mp3=true, ogg=true, aif=true, aiff=true }
local sep  = package.config:sub(1, 1)
local EXT_SECTION = "ImportarAudiosRegiones"

-- ============================================================================
-- UTILIDADES DE ARCHIVOS Y TEXTO
-- ============================================================================
local function split_ext(name)
  local base, ext = name:match("^(.*)%.([^%.]+)$")
  if base and EXTS[ext:lower()] then return base, ext:lower() end
  return name, nil
end

local function common_prefix_len(a, b)
  local n = math.min(#a, #b)
  for i = 1, n do
    if a:sub(i, i) ~= b:sub(i, i) then return i - 1 end
  end
  return n
end

local function clean_path(p)
  if not p then return "" end
  p = p:gsub("^%s+", ""):gsub("%s+$", "")
  if (p:sub(1, 1) == '"' and p:sub(-1) == '"') or (p:sub(1, 1) == "'" and p:sub(-1) == "'") then
    p = p:sub(2, -2)
  end
  p = p:gsub("[/\\]+$", "")
  return p
end

local function get_clipboard_text()
  if reaper.CF_GetClipboard then
    local ok, clip = pcall(reaper.CF_GetClipboard, "")
    if ok and type(clip) == "string" then
      return clip:gsub("[\r\n]", "")
    end
  end
  return ""
end

local function copy_file(src, dst)
  local fin = io.open(src, "rb")
  if not fin then return false end
  local fout = io.open(dst, "wb")
  if not fout then fin:close() return false end
  while true do
    local chunk = fin:read(4 * 1024 * 1024)
    if not chunk then break end
    fout:write(chunk)
  end
  fin:close()
  fout:close()
  return true
end

local function find_track_by_name(target_name)
  local target_lower = target_name:lower()
  local count = reaper.CountTracks(0)
  for i = 0, count - 1 do
    local tr = reaper.GetTrack(0, i)
    local _, name = reaper.GetTrackName(tr)
    if name and name:lower() == target_lower then
      return tr
    end
  end
  return nil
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

local function truncate_text_left(str, max_w)
  if gfx.measurestr(str) <= max_w then return str end
  local ellipsis = "..."
  local len = #str
  for i = 1, len do
    local sub = ellipsis .. str:sub(i)
    if gfx.measurestr(sub) <= max_w then
      return sub
    end
  end
  return ellipsis
end

-- ============================================================================
-- VENTANA DE RESUMEN MODERNA
-- ============================================================================
local function show_summary_gui(title, subtitle, lines, is_error)
  local win_w, win_h = 460, math.min(440, 175 + #lines * 20)
  local _, _, scr_w, scr_h = reaper.my_getViewport(0, 0, 0, 0, 0, 0, 0, 0, true)
  gfx.init(title, win_w, win_h, 0, (scr_w - win_w) / 2, (scr_h - win_h) / 2)

  local COL_BG         = 0x18181B
  local COL_CARD       = 0x202024
  local COL_ACCENT     = is_error and 0xEF4444 or 0x38BDF8
  local COL_ACCENT_HOV = is_error and 0xDC2626 or 0x0284C7
  local COL_TEXT       = 0xF4F4F5
  local COL_MUTED      = 0xA1A1AA

  local last_mouse = 0

  local function summary_loop()
    local char = gfx.getchar()
    if char < 0 or char == 27 or char == 13 then
      gfx.quit()
      return
    end

    set_color(COL_BG)
    gfx.rect(0, 0, win_w, win_h, true)

    gfx.setfont(1, "Segoe UI", 17, string.byte("b"))
    set_color(COL_TEXT)
    gfx.x, gfx.y = 24, 20
    gfx.drawstr(title)

    gfx.setfont(2, "Segoe UI", 13)
    set_color(COL_ACCENT)
    gfx.x, gfx.y = 24, 44
    gfx.drawstr(subtitle)

    if #lines > 0 then
      local box_y = 72
      local box_h = win_h - 134
      set_color(COL_CARD)
      draw_round_rect(24, box_y, win_w - 48, box_h, 8, true)

      gfx.setfont(3, "Segoe UI", 12)
      local y_cursor = box_y + 10
      local max_lines = math.floor((box_h - 16) / 18)

      for idx = 1, math.min(#lines, max_lines) do
        local line = lines[idx]
        if line:sub(1, 2) == "##" then
          set_color(COL_TEXT)
          gfx.setfont(4, "Segoe UI", 12, string.byte("b"))
          gfx.x, gfx.y = 36, y_cursor
          gfx.drawstr(line:sub(3))
          gfx.setfont(3, "Segoe UI", 12)
        else
          set_color(COL_MUTED)
          gfx.x, gfx.y = 36, y_cursor
          gfx.drawstr(truncate_text_left(line, win_w - 76))
        end
        y_cursor = y_cursor + 18
      end

      if #lines > max_lines then
        set_color(COL_MUTED)
        gfx.x, gfx.y = 36, y_cursor
        gfx.drawstr("... y " .. (#lines - max_lines) .. " mas.")
      end
    end

    local mx, my = gfx.mouse_x, gfx.mouse_y
    local clicked = (gfx.mouse_cap & 1 == 1) and (last_mouse & 1 == 0)

    local btn_w, btn_h = 120, 34
    local btn_x = win_w - btn_w - 24
    local btn_y = win_h - btn_h - 18
    local hov = point_in_rect(mx, my, btn_x, btn_y, btn_w, btn_h)

    set_color(hov and COL_ACCENT_HOV or COL_ACCENT)
    draw_round_rect(btn_x, btn_y, btn_w, btn_h, 8, true)

    gfx.setfont(5, "Segoe UI", 13, string.byte("b"))
    set_color(is_error and 0xFFFFFF or 0x09090B)
    local tw = gfx.measurestr("Aceptar")
    gfx.x = btn_x + (btn_w - tw) / 2
    gfx.y = btn_y + 9
    gfx.drawstr("Aceptar")

    if clicked and hov then
      gfx.quit()
      return
    end

    last_mouse = gfx.mouse_cap
    gfx.update()
    reaper.defer(summary_loop)
  end

  summary_loop()
end

-- ============================================================================
-- LOGICA DE IMPORTACION
-- ============================================================================
local function ejecutar_importacion(folder, only_vo_loc)
  folder = clean_path(folder)
  if folder == "" then
    return false, "Ingresá o seleccioná una carpeta de origen."
  end

  local proj_path = ""
  if COPY_TO_PROJECT then
    proj_path = reaper.GetProjectPath("") or ""
    if proj_path == "" then
      return false, "Guardá el proyecto primero: no hay carpeta de sesión."
    end
    reaper.RecursiveCreateDirectory(proj_path, 0)
    proj_path = proj_path:gsub("[/\\]+$", "")
  end

  local regions = {}
  local _, num_markers, num_regions = reaper.CountProjectMarkers(0)

  if only_vo_loc then
    local vo_track = find_track_by_name(TARGET_MATRIX_TR)
    if not vo_track then
      return false, "No se encontró el track '" .. TARGET_MATRIX_TR .. "' en el proyecto."
    end

    for i = 0, num_markers + num_regions - 1 do
      local _, isrgn, pos, _, name, idx = reaper.EnumProjectMarkers2(0, i)
      if isrgn then
        local m_idx = 0
        local assigned = false
        while true do
          local tr = reaper.EnumRegionRenderMatrix(0, idx, m_idx)
          if not tr then break end
          if tr == vo_track then
            assigned = true
            break
          end
          m_idx = m_idx + 1
        end
        if assigned then
          local base = split_ext(name)
          regions[#regions + 1] = { pos = pos, name = name, base = base, lower = base:lower() }
        end
      end
    end

    if #regions == 0 then
      return false, "No hay regiones asignadas al track '" .. TARGET_MATRIX_TR .. "' en Render Matrix."
    end
  else
    for i = 0, num_markers + num_regions - 1 do
      local _, isrgn, pos, _, name = reaper.EnumProjectMarkers2(0, i)
      if isrgn then
        local base = split_ext(name)
        regions[#regions + 1] = { pos = pos, name = name, base = base, lower = base:lower() }
      end
    end

    if #regions == 0 then
      return false, "No hay regiones creadas en el proyecto."
    end
  end

  local files = {}
  local i = 0
  while true do
    local fn = reaper.EnumerateFiles(folder, i)
    if not fn then break end
    local base, ext = split_ext(fn)
    if ext then
      files[#files + 1] = { file = fn, base = base, ext = ext, lower = base:lower() }
    end
    i = i + 1
  end

  if #files == 0 then
    return false, "No se encontraron archivos de audio válidos en esa carpeta."
  end

  reaper.SetExtState(EXT_SECTION, "last_folder", folder, true)
  reaper.SetExtState(EXT_SECTION, "last_mode", only_vo_loc and "1" or "0", true)

  local function find_match(region)
    local best, best_len = nil, 0
    for _, f in ipairs(files) do
      if f.lower == region.lower then return f end
      local n = common_prefix_len(f.lower, region.lower)
      if n >= PREFIX_LEN and n > best_len then best, best_len = f, n end
    end
    return best
  end

  local copied, copy_failed = {}, {}
  local function resolve_path(m)
    local src = folder .. sep .. m.file
    if not COPY_TO_PROJECT then return src end
    if copied[m.file] then return copied[m.file] end
    if folder:lower() == proj_path:lower() then
      copied[m.file] = src
      return src
    end
    local dst = proj_path .. sep .. m.file
    local n = 0
    while reaper.file_exists(dst) do
      n = n + 1
      local suffix = (n == 1) and "_new" or ("_new" .. n)
      dst = proj_path .. sep .. m.base .. suffix .. "." .. m.ext
    end
    if copy_file(src, dst) then
      copied[m.file] = dst
      return dst
    end
    copy_failed[#copy_failed + 1] = m.file
    copied[m.file] = src
    return src
  end

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  local track_idx = reaper.CountTracks(0)
  reaper.InsertTrackAtIndex(track_idx, true)
  local track = reaper.GetTrack(0, track_idx)
  reaper.GetSetMediaTrackInfo_String(track, "P_NAME", NEW_TRACK_NAME, true)

  local r = (TRACK_COLOR_HEX >> 16) & 0xFF
  local g = (TRACK_COLOR_HEX >> 8)  & 0xFF
  local b = TRACK_COLOR_HEX & 0xFF
  reaper.SetTrackColor(track, reaper.ColorToNative(r, g, b))

  local imported, missing = 0, {}
  for _, rgn in ipairs(regions) do
    local m = find_match(rgn)
    if m then
      local path = resolve_path(m)
      local src = reaper.PCM_Source_CreateFromFile(path)
      if src then
        local len = reaper.GetMediaSourceLength(src)
        local item = reaper.AddMediaItemToTrack(track)
        local take = reaper.AddTakeToMediaItem(item)
        reaper.SetMediaItemTake_Source(take, src)
        reaper.GetSetMediaItemTakeInfo_String(take, "P_NAME", m.file, true)
        reaper.SetMediaItemInfo_Value(item, "D_POSITION", rgn.pos)
        reaper.SetMediaItemInfo_Value(item, "D_LENGTH", len)
        imported = imported + 1
      else
        missing[#missing + 1] = rgn.name .. " (error al abrir " .. m.file .. ")"
      end
    else
      missing[#missing + 1] = rgn.name
    end
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.TrackList_AdjustWindows(false)
  reaper.Undo_EndBlock("Importar audios a regiones (" .. (only_vo_loc and "vo loc" or "todas") .. ")", -1)

  local mode_label = only_vo_loc and "Render Matrix (vo loc)" or "Todas las regiones"
  local subtitle = string.format("Importados: %d de %d regiones  •  Modo: %s", imported, #regions, mode_label)
  local details = {}

  if #missing > 0 then
    details[#details + 1] = "##Regiones sin archivo coincidente:"
    for _, item_name in ipairs(missing) do
      details[#details + 1] = "• " .. item_name
    end
  end

  if #copy_failed > 0 then
    if #details > 0 then details[#details + 1] = "" end
    details[#details + 1] = "##No se pudieron copiar a la sesión (se usó original):"
    for _, fname in ipairs(copy_failed) do
      details[#details + 1] = "• " .. fname
    end
  end

  return true, subtitle, details
end

-- ============================================================================
-- INTERFAZ PRINCIPAL (GFX)
-- ============================================================================
local function main()
  local win_w, win_h = 520, 315
  local _, _, scr_w, scr_h = reaper.my_getViewport(0, 0, 0, 0, 0, 0, 0, 0, true)
  gfx.init("Importar Referencias enUS", win_w, win_h, 0, (scr_w - win_w) / 2, (scr_h - win_h) / 2)

  local saved_folder = reaper.GetExtState(EXT_SECTION, "last_folder") or ""
  local clip = get_clipboard_text()
  if clip ~= "" and clip:find("[/\\]") and #clip < 260 then
    saved_folder = clean_path(clip)
  end

  local saved_mode = reaper.GetExtState(EXT_SECTION, "last_mode")
  local only_vo_loc = (saved_mode ~= "0")

  local folder_text = saved_folder
  local input_focused = true
  local error_msg = ""
  local last_mouse_cap = 0

  local COL_BG          = 0x18181B
  local COL_CARD        = 0x202024
  local COL_CARD_ACTIVE = 0x1E293B
  local COL_BORDER      = 0x3F3F46
  local COL_ACCENT      = 0x38BDF8
  local COL_ACCENT_HOV  = 0x7DD3FC
  local COL_BTN_SEC     = 0x27272A
  local COL_BTN_SEC_HOV = 0x3F3F46
  local COL_TEXT        = 0xF4F4F5
  local COL_TEXT_MUTED  = 0xA1A1AA
  local COL_PLACEHOLDER = 0x52525B
  local COL_ERROR       = 0xF87171

  local function abrir_explorador()
    local start_dir = clean_path(folder_text)
    if reaper.JS_Dialog_BrowseForFolder then
      local ok, f = reaper.JS_Dialog_BrowseForFolder("Elegí la carpeta con los audios nuevos", start_dir)
      if ok == 1 and f and f ~= "" then
        folder_text = clean_path(f)
        error_msg = ""
      end
    else
      local init_file = (start_dir ~= "") and (start_dir .. sep) or ""
      local ok, f = reaper.GetUserFileNameForRead(init_file, "Elegí cualquier archivo dentro de la carpeta con audios", "")
      if ok and f then
        local dir = f:match("^(.*)[/\\][^/\\]*$")
        if dir and dir ~= "" then
          folder_text = clean_path(dir)
          error_msg = ""
        end
      end
    end
  end

  local function intentar_ejecutar()
    local ok, res1, res2 = ejecutar_importacion(folder_text, only_vo_loc)
    if not ok then
      error_msg = res1
      return false
    end
    gfx.quit()
    show_summary_gui("Importación completada", res1, res2, false)
    return true
  end

  local function loop()
    local char = gfx.getchar()
    if char < 0 or char == 27 then
      gfx.quit()
      return
    end

    if char == 13 then
      if intentar_ejecutar() then return end
    elseif char == 9 then
      only_vo_loc = not only_vo_loc
    elseif char == 22 then
      local pasted = clean_path(get_clipboard_text())
      if pasted ~= "" then
        folder_text = pasted
        error_msg = ""
      end
    elseif input_focused then
      if char == 8 then
        if #folder_text > 0 then
          folder_text = folder_text:sub(1, #folder_text - 1)
          error_msg = ""
        end
      elseif char == 6579564 then
        folder_text = ""
        error_msg = ""
      elseif char >= 32 and char <= 126 then
        folder_text = folder_text .. string.char(char)
        error_msg = ""
      end
    end

    set_color(COL_BG)
    gfx.rect(0, 0, win_w, win_h, true)

    local mx, my = gfx.mouse_x, gfx.mouse_y
    local clicked = (gfx.mouse_cap & 1 == 1) and (last_mouse_cap & 1 == 0)

    gfx.setfont(1, "Segoe UI", 18, string.byte("b"))
    set_color(COL_TEXT)
    gfx.x, gfx.y = 24, 18
    gfx.drawstr("Importar Audios de Referencia")

    gfx.setfont(2, "Segoe UI", 12)
    set_color(COL_TEXT_MUTED)
    gfx.x, gfx.y = 24, 41
    gfx.drawstr("Destino: track '" .. NEW_TRACK_NAME .. "' (celeste claro)")

    local card_y, card_h = 68, 66
    local card_w = (win_w - 48 - 12) / 2
    local card1_x = 24
    local card2_x = 24 + card_w + 12

    local cards = {
      {
        x = card1_x,
        active = only_vo_loc,
        title = "Solo Render Matrix (vo loc)",
        sub1 = "Importa únicamente regiones",
        sub2 = "asignadas al track 'vo loc'.",
        on_click = function() only_vo_loc = true; error_msg = "" end
      },
      {
        x = card2_x,
        active = not only_vo_loc,
        title = "Todas las regiones",
        sub1 = "Importa todos los audios",
        sub2 = "alineados por nombre de región.",
        on_click = function() only_vo_loc = false; error_msg = "" end
      }
    }

    for _, c in ipairs(cards) do
      local hov = point_in_rect(mx, my, c.x, card_y, card_w, card_h)
      if clicked and hov then c.on_click() end

      set_color(c.active and COL_CARD_ACTIVE or COL_CARD)
      draw_round_rect(c.x, card_y, card_w, card_h, 8, true)

      set_color(c.active and COL_ACCENT or (hov and 0x52525B or COL_BORDER))
      draw_round_rect(c.x, card_y, card_w, card_h, 8, false)

      local rx, ry = c.x + 16, card_y + 18
      set_color(c.active and COL_ACCENT or COL_BORDER)
      gfx.circle(rx, ry, 6, false, true)
      if c.active then
        gfx.circle(rx, ry, 3, true, true)
      end

      gfx.setfont(3, "Segoe UI", 13, string.byte("b"))
      set_color(c.active and COL_TEXT or COL_TEXT_MUTED)
      gfx.x, gfx.y = c.x + 28, card_y + 10
      gfx.drawstr(c.title)

      gfx.setfont(4, "Segoe UI", 11)
      set_color(COL_TEXT_MUTED)
      gfx.x, gfx.y = c.x + 28, card_y + 30
      gfx.drawstr(c.sub1)
      gfx.x, gfx.y = c.x + 28, card_y + 44
      gfx.drawstr(c.sub2)
    end

    gfx.setfont(5, "Segoe UI", 13, string.byte("b"))
    set_color(COL_TEXT)
    gfx.x, gfx.y = 24, 152
    gfx.drawstr("Carpeta con los audios nuevos")

    local input_x, input_y, input_w, input_h = 24, 174, 316, 36
    local paste_x, paste_w = input_x + input_w + 8, 56
    local browse_x, browse_w = paste_x + paste_w + 8, 84

    if clicked then
      if point_in_rect(mx, my, input_x, input_y, input_w, input_h) then
        input_focused = true
      elseif point_in_rect(mx, my, paste_x, input_y, paste_w, input_h) then
        local pasted = clean_path(get_clipboard_text())
        if pasted ~= "" then
          folder_text = pasted
          error_msg = ""
        end
        input_focused = true
      elseif point_in_rect(mx, my, browse_x, input_y, browse_w, input_h) then
        abrir_explorador()
        input_focused = true
      end
    end

    set_color(COL_CARD)
    draw_round_rect(input_x, input_y, input_w, input_h, 8, true)
    set_color(input_focused and COL_ACCENT or COL_BORDER)
    draw_round_rect(input_x, input_y, input_w, input_h, 8, false)

    gfx.setfont(6, "Segoe UI", 13)
    local cursor = (input_focused and (math.floor(reaper.time_precise() * 2) % 2 == 0)) and "|" or ""
    if folder_text == "" then
      set_color(COL_PLACEHOLDER)
      gfx.x, gfx.y = input_x + 12, input_y + 10
      gfx.drawstr(cursor ~= "" and cursor or "Pegá la ruta (Ctrl+V) o explorá...")
    else
      set_color(COL_TEXT)
      local shown = truncate_text_left(folder_text .. cursor, input_w - 22)
      gfx.x, gfx.y = input_x + 12, input_y + 10
      gfx.drawstr(shown)
    end

    local hov_paste = point_in_rect(mx, my, paste_x, input_y, paste_w, input_h)
    set_color(hov_paste and COL_BTN_SEC_HOV or COL_BTN_SEC)
    draw_round_rect(paste_x, input_y, paste_w, input_h, 8, true)
    gfx.setfont(7, "Segoe UI", 12, string.byte("b"))
    set_color(COL_TEXT)
    local pw = gfx.measurestr("Pegar")
    gfx.x, gfx.y = paste_x + (paste_w - pw) / 2, input_y + 10
    gfx.drawstr("Pegar")

    local hov_browse = point_in_rect(mx, my, browse_x, input_y, browse_w, input_h)
    set_color(hov_browse and COL_BTN_SEC_HOV or COL_BTN_SEC)
    draw_round_rect(browse_x, input_y, browse_w, input_h, 8, true)
    set_color(COL_ACCENT)
    local bw = gfx.measurestr("Explorar...")
    gfx.x, gfx.y = browse_x + (browse_w - bw) / 2, input_y + 10
    gfx.drawstr("Explorar...")

    gfx.setfont(8, "Segoe UI", 12)
    if error_msg ~= "" then
      set_color(COL_ERROR)
      gfx.x, gfx.y = 24, 218
      gfx.drawstr(error_msg)
    else
      set_color(COL_TEXT_MUTED)
      gfx.x, gfx.y = 24, 218
      gfx.drawstr("Atajos: Tab = cambiar modo  •  Ctrl+V = pegar ruta  •  Enter = importar")
    end

    local btn_y, btn_h = 256, 36
    local cancel_w = 130
    local ok_w = 160
    local cancel_x = win_w - 24 - ok_w - 10 - cancel_w
    local ok_x = win_w - 24 - ok_w

    local hov_cancel = point_in_rect(mx, my, cancel_x, btn_y, cancel_w, btn_h)
    set_color(hov_cancel and COL_BTN_SEC_HOV or COL_BTN_SEC)
    draw_round_rect(cancel_x, btn_y, cancel_w, btn_h, 8, true)
    gfx.setfont(9, "Segoe UI", 13, string.byte("b"))
    set_color(COL_TEXT_MUTED)
    local cw = gfx.measurestr("Cancelar")
    gfx.x, gfx.y = cancel_x + (cancel_w - cw) / 2, btn_y + 10
    gfx.drawstr("Cancelar")

    if clicked and hov_cancel then
      gfx.quit()
      return
    end

    local hov_ok = point_in_rect(mx, my, ok_x, btn_y, ok_w, btn_h)
    set_color(hov_ok and COL_ACCENT_HOV or COL_ACCENT)
    draw_round_rect(ok_x, btn_y, ok_w, btn_h, 8, true)
    set_color(0x09090B)
    local ow = gfx.measurestr("Importar audios")
    gfx.x, gfx.y = ok_x + (ok_w - ow) / 2, btn_y + 10
    gfx.drawstr("Importar audios")

    if clicked and hov_ok then
      if intentar_ejecutar() then return end
    end

    last_mouse_cap = gfx.mouse_cap
    gfx.update()
    reaper.defer(loop)
  end

  loop()
end

main()
