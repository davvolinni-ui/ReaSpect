local M = {}
local folder=debug.getinfo(1,'S').source:sub(2):match('^(.*)[\\/]') or '.'
local atlas_width,atlas_height,tile=360,936,52
local textures=setmetatable({},{__mode='k'})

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

local function texture(ctx)
  if not (reaper.ImGui_CreateImage and reaper.ImGui_ImageFlags_NoErrors
      and reaper.ImGui_DrawList_AddImage and reaper.ImGui_Attach) then return end
  local img=textures[ctx]
  if img==nil then
    img=reaper.ImGui_CreateImage(folder..'/graphite-mixer.png',reaper.ImGui_ImageFlags_NoErrors())
    if img then reaper.ImGui_Attach(ctx,img) end
    textures[ctx]=img or false
  end
  return img
end

local function draw(ctx,dl,name,x,y,w,h,frame)
  local img=dl and texture(ctx)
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
