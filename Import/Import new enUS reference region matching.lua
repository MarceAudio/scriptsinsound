-- @description Import new enUS reference region matching (Modern GUI)
-- @author MarceAudio
-- @version 2.0
-- @changelog
--   Interfaz grafica moderna y redondeada (gfx).
--   Permite elegir entre regiones asignadas al track "vo loc" en Render Matrix o todas las regiones del proyecto.
--   Incluye campo para pegar/escribir ruta (Ctrl+V) y boton para abrir el explorador de carpetas del sistema.
--   Asigna color celeste claro al track "enUS reference new".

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
  p = p:gsub('^"(.*)"$', "\%1"):gsub("^'(.*)'$", "%1")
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

    -- Titulo y subtitulo
    gfx.setfont(1, "Segoe UI", 17, string.byte("b"))
    set_color(COL_TEXT)
    gfx.x, gfx.y = 24, 20
    gfx.drawstr(title)

    gfx.setfont(2, "Segoe UI", 13)
    set_color(COL_ACCENT)
    gfx.x, gfx.y = 24, 44
    gfx.drawstr(subtitle)

    -- Caja de detalles si hay lineas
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

    -- Boton Aceptar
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

  -- 1) Verificar carpeta de destino (proyecto)
  local proj_path = ""
  if COPY_TO_PROJECT then
    proj_path = reaper.GetProjectPath("") or ""
    if proj_path == "" then
      return false, "Guardá el proyecto primero: no hay carpeta de sesión."
    end
    reaper.RecursiveCreateDirectory(proj_path, 0)
    proj_path = proj_path:gsub("[/\\]+$", "")
  end

  -- 2) Obtener regiones segun el modo elegido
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

  -- 3) Listar audios de la carpeta origen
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

  -- 4) Matching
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

  -- 5) Crear track celeste claro e importar
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  local track_idx = reaper.CountTracks(0)
  reaper.InsertTrackAtIndex(track_idx, true)
  local track = reaper.GetTrack(0, track_idx)
  reaper.GetSetMediaTrackInfo_String(track, "P_NAME", NEW_TRACK_NAME, true)

  -- Color celeste clarito
  local r = (TRACK_COLOR_HEX >> 16) & 0xFF
  local g = (TRACK_COLOR_HEX >> 8)  & 0xFF
  local b = TRACK_COLOR_HEX & 0xFF
  reaper.SetTrackColor(track, reaper.ColorToNative(r, g, b))

  local imported,
