-- @description Colorear regiones TiSy / Wild / SoSy / LoSy y sus items (tracks seleccionados)
-- @version 1.0
-- @author MarceAudio
-- @changelog
--   Con cuadro de selección de colores previo

local SECCION = "ColorearRegionesItems"

local orden = {"tisy", "wild", "sosy", "losy"}
local etiquetas = {tisy = "TiSy", wild = "Wild", sosy = "SoSy", losy = "LoSy"}
local defaults = {
  tisy = {255, 255,   0},  -- amarillo
  wild = {  0, 200,   0},  -- verde
  sosy = {255,   0,   0},  -- rojo
  losy = {  0, 100, 255},  -- azul
}

---------------------------------------------------------------
-- Cargar / guardar colores (se recuerdan entre ejecuciones)
---------------------------------------------------------------
local colores = {}

local function cargar_colores()
  for _, t in ipairs(orden) do
    local s = reaper.GetExtState(SECCION, t)
    local r, g, b = s:match("^(%d+),(%d+),(%d+)$")
    if r then
      colores[t] = {tonumber(r), tonumber(g), tonumber(b)}
    else
      colores[t] = {defaults[t][1], defaults[t][2], defaults[t][3]}
    end
  end
end

local function guardar_colores()
  for _, t in ipairs(orden) do
    local c = colores[t]
    reaper.SetExtState(SECCION, t, c[1] .. "," .. c[2] .. "," .. c[3], true)
  end
end

---------------------------------------------------------------
-- Lógica principal: pintar regiones e items
---------------------------------------------------------------
local function color_nativo(tipo)
  local c = colores[tipo]
  return reaper.ColorToNative(c[1], c[2], c[3]) | 0x1000000
end

local function tipo_de_region(nombre)
  local n = nombre:lower()
  for _, t in ipairs(orden) do
    if n:find(t, 1, true) then return t end
  end
  return nil
end

local function aplicar()
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  -- 1) Pintar regiones
  local regiones = {}
  local _, num_markers, num_regions = reaper.CountProjectMarkers(0)

  for i = 0, num_markers + num_regions - 1 do
    local _, isrgn, pos, rgnend, name, idx = reaper.EnumProjectMarkers3(0, i)
    if isrgn then
      local tipo = tipo_de_region(name)
      if tipo then
        local col = color_nativo(tipo)
        reaper.SetProjectMarker3(0, idx, true, pos, rgnend, name, col)
        regiones[#regiones + 1] = {pos = pos, fin = rgnend, color = col}
      end
    end
  end

  -- 2) Pintar items de los tracks seleccionados
  for t = 0, reaper.CountSelectedTracks(0) - 1 do
    local track = reaper.GetSelectedTrack(0, t)
    for k = 0, reaper.CountTrackMediaItems(track) - 1 do
      local item = reaper.GetTrackMediaItem(track, k)
      local ipos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
      local ifin = ipos + reaper.GetMediaItemInfo_Value(item, "D_LENGTH")

      local mejor, mejor_overlap = nil, 0
      for _, r in ipairs(regiones) do
        local overlap = math.min(ifin, r.fin) - math.max(ipos, r.pos)
        if overlap > mejor_overlap then
          mejor_overlap = overlap
          mejor = r
        end
      end

      if mejor then
        reaper.SetMediaItemInfo_Value(item, "I_CUSTOMCOLOR", mejor.color)
      end
    end
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.UpdateTimeline()
  reaper.Undo_EndBlock("Colorear regiones y items TiSy/Wild/SoSy/LoSy", -1)
end

---------------------------------------------------------------
-- Cuadro de selección de colores (gfx)
---------------------------------------------------------------
local W, H = 320, 250
local fila_y0, fila_h, fila_sep = 20, 32, 45
local sw_x, sw_w = 110, 190
local btn_y, btn_h = 205, 30
local btn_ok   = {x = 20,  w = 130}
local btn_canc = {x = 170, w = 130}

local ultimo_click = false

local function dentro(x, y, rx, ry, rw, rh)
  return x >= rx and x <= rx + rw and y >= ry and y <= ry + rh
end

local function dibujar_boton(b, texto)
  gfx.set(0.25, 0.25, 0.25)
  gfx.rect(b.x, btn_y, b.w, btn_h, 1)
  gfx.set(0.6, 0.6, 0.6)
  gfx.rect(b.x, btn_y, b.w, btn_h, 0)
  gfx.set(1, 1, 1)
  local tw, th = gfx.measurestr(texto)
  gfx.x = b.x + (b.w - tw) / 2
  gfx.y = btn_y + (btn_h - th) / 2
  gfx.drawstr(texto)
end

local function dibujar()
  gfx.set(0.15, 0.15, 0.15)
  gfx.rect(0, 0, W, H, 1)
  gfx.setfont(1, "Arial", 16)

  for i, t in ipairs(orden) do
    local y = fila_y0 + (i - 1) * fila_sep
    local c = colores[t]

    gfx.set(1, 1, 1)
    gfx.x, gfx.y = 20, y + 8
    gfx.drawstr(etiquetas[t])

    gfx.set(c[1] / 255, c[2] / 255, c[3] / 255)
    gfx.rect(sw_x, y, sw_w, fila_h, 1)
    gfx.set(0.7, 0.7, 0.7)
    gfx.rect(sw_x, y, sw_w, fila_h, 0)
  end

  dibujar_boton(btn_ok, "Aplicar")
  dibujar_boton(btn_canc, "Cancelar")
end

local function manejar_click(mx, my)
  -- Swatches: abrir paleta
  for i, t in ipairs(orden) do
    local y = fila_y0 + (i - 1) * fila_sep
    if dentro(mx, my, sw_x, y, sw_w, fila_h) then
      local ok, col = reaper.GR_SelectColor(reaper.GetMainHwnd())
      if ok ~= 0 then
        local r, g, b = reaper.ColorFromNative(col)
        colores[t] = {r, g, b}
      end
      return
    end
  end

  if dentro(mx, my, btn_ok.x, btn_y, btn_ok.w, btn_h) then
    guardar_colores()
    aplicar()
    gfx.quit()
    return "fin"
  end

  if dentro(mx, my, btn_canc.x, btn_y, btn_canc.w, btn_h) then
    gfx.quit()
    return "fin"
  end
end

local function loop()
  local tecla = gfx.getchar()
  if tecla < 0 or tecla == 27 then  -- cerrar ventana o Esc
    gfx.quit()
    return
  end
  if tecla == 13 then  -- Enter = Aplicar
    guardar_colores()
    aplicar()
    gfx.quit()
    return
  end

  dibujar()

  local presionado = (gfx.mouse_cap & 1) == 1
  if presionado and not ultimo_click then
    if manejar_click(gfx.mouse_x, gfx.mouse_y) == "fin" then return end
  end
  ultimo_click = presionado

  gfx.update()
  reaper.defer(loop)
end

cargar_colores()
gfx.init("Colores de regiones", W, H, 0)
loop()
