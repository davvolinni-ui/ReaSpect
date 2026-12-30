local persist=require('ReaSpect.core.persistence')
local presets=require('ReaSpect.widgets.graphite_presets')
local M={presets=presets}
local folder=debug.getinfo(1,'S').source:sub(2):match('^(.*)[\\/]') or '.'
local atlas_width,atlas_height,tile=360,936,52
local textures=setmetatable({},{__mode='k'})
local default_atlas='graphite-mixer.png'
local graphite_theme='studio graphite console'
local active_atlas=default_atlas
local active_accent
local selected, last_selection, last_theme
local by_id={}
for _,preset in ipairs(presets) do by_id[preset.id]=preset end

function M.selection()
  if not selected then
    local stored=persist.get('mixer_theme','auto')
    selected=by_id[stored] and stored or 'auto'
  end
  return selected
end

function M.set_selection(id)
  if id~='auto' and not by_id[id] then return false end
  if id~=M.selection() then
    selected=id
    persist.set('mixer_theme',id)
  end
  return true
end

local function graphite_preset(path)
  local filename=path:match('[^/\\]+$') or ''
  local name=filename:lower():gsub('%.reaperthemezip$',''):gsub('%.reapertheme$','')
  if name==graphite_theme then return 'original' end
  local variant=name:match('^'..graphite_theme..' %- (.+)$')
  if variant then return variant:gsub('[^a-z0-9]+','-'):gsub('^%-',''):gsub('%-$','') end
end

function M.update_theme()
  local selection=M.selection()
  local following=selection=='auto'
  local path=following and reaper.GetLastColorThemeFile and reaper.GetLastColorThemeFile() or ''
  if path==last_theme and selection==last_selection then return end
  last_theme,last_selection=path,selection
  local id=selection
  if following then id=graphite_preset(path) end
  local preset=by_id[id]
  active_atlas=preset and id~='original' and ('graphite-mixer-'..id..'.png') or default_atlas
  active_accent=preset and preset.accent
  if following and preset and reaper.GetThemeColor and reaper.ColorFromNative then
    local native=reaper.GetThemeColor('col_toolbar_text_on',0)
    if native and native~=-1 then
      local r,g,b=reaper.ColorFromNative(native&0xFFFFFF)
      active_accent=(r<<24)|(g<<16)|(b<<8)|0xFF
    end
  end
end

function M.active_label()
  local preset=by_id[graphite_preset(last_theme or '')]
  return preset and preset.label or 'Original (fallback)'
end

function M.accent(fallback)
  return active_accent or fallback
end

-- Studio Graphite Console 200% artwork. Each button has a normal, hover
-- and pressed frame. The atlas excludes REAPER's pink stretch guides.
local sprites={}
local standard_crop={2,2,48,48}
local square_crop={4,4,44,44}
local button_crops={
  mute=square_crop, solo=square_crop, io=square_crop, env=square_crop,
  monitor={10,8,24,36}, phase={7,7,38,38}, fx={6,6,40,40}, input={6,6,40,40},
}
local fx_power_crop={6,8,40,32}
for index,name in ipairs({
  'mute_off',
  'mute_on',
  'solo_off',
  'solo_on',
  'solo_defeat',
  'arm_off',
  'arm_on',
  'arm_auto',
  'arm_auto_on',
  'monitor_off',
  'monitor_on',
  'monitor_auto',
  'io',
  'io_s',
  'io_r',
  'io_s_r',
  'io_dis',
  'io_s_dis',
  'io_r_dis',
  'io_s_r_dis',
  'env_trim',
  'env_read',
  'env_touch',
  'env_write',
  'env_latch',
  'env_preview',
  'phase_norm',
  'phase_inv',
  'fx_empty',
  'fx_on',
  'fx_off',
  'fx_power_empty',
  'fx_power_on',
  'fx_power_off',
  'input_fx_empty',
  'input_fx_on',
}) do
  local cell=index-1
  local crop=name:match('^fx_power_') and fx_power_crop or button_crops[name:match('^[^_]+')]
  sprites[name]={cell%2*3*tile,math.floor(cell/2)*tile,tile,tile,crop=crop}
end
sprites.fader={313,1,45,102}
sprites.pan={313,107,40,44}
sprites.input_arrow={313,155,18,12}
-- A vertical slice of console_mcp_shade, with its stretch guides removed.
sprites.shade={313,175,8,288,stretch=true}

local function texture(ctx,filename)
  if not (reaper.ImGui_CreateImage and reaper.ImGui_ImageFlags_NoErrors
      and reaper.ImGui_DrawList_AddImage and reaper.ImGui_Attach) then return end
  local context_textures=textures[ctx]
  if not context_textures then
    context_textures={}
    textures[ctx]=context_textures
  end
  local img=context_textures[filename]
  if img==nil then
    img=reaper.ImGui_CreateImage(folder..'/'..filename,reaper.ImGui_ImageFlags_NoErrors())
    if img then reaper.ImGui_Attach(ctx,img) end
    context_textures[filename]=img or false
  end
  return img
end

local function draw(ctx,dl,name,x,y,w,h,frame)
  if not dl then return false end
  local img=texture(ctx,active_atlas)
  if not img and active_atlas~=default_atlas then img=texture(ctx,default_atlas) end
  if not img then return false end
  local s=sprites[name]
  local left,top,sw,sh=table.unpack(s)
  if frame then
    local crop=s.crop or standard_crop
    left,top=left+frame*sw+crop[1],top+crop[2]
    sw,sh=crop[3],crop[4]
  end
  local scale=math.min(w/sw,h/sh)
  local iw,ih=w,h
  if not s.stretch then iw,ih=sw*scale,sh*scale end
  local sx,sy=x+(w-iw)/2,y+(h-ih)/2
  reaper.ImGui_DrawList_AddImage(dl,img,sx,sy,sx+iw,sy+ih,
    left/atlas_width,top/atlas_height,(left+sw)/atlas_width,(top+sh)/atlas_height)
  return true
end

M.draw=draw

function M.button(ctx,dl,name,x,y,w,h,hovered,held)
  return draw(ctx,dl,name,x,y,w,h,held and 2 or (hovered and 1 or 0))
end

function M.item(ctx,dl,name,x,y,w,h)
  local hovered=reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx)
  local held=reaper.ImGui_IsItemActive and reaper.ImGui_IsItemActive(ctx)
  return M.button(ctx,dl,name,x,y,w,h,hovered,held)
end

return M
