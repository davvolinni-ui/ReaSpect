local M = {}
local undo=require('ReaSpect.core.undo')
local controls = require('ReaSpect.widgets.controls')

function M.native_to_rgb(c)
  c = tonumber(c) or 0
  if c == 0 then return 0.22,0.22,0.22 end
  -- Native byte order differs across platforms; strip the custom-color flag
  -- and let REAPER decode it rather than assuming Windows' layout.
  local r,g,b = reaper.ColorFromNative(c & 0xFFFFFF)
  return r/255,g/255,b/255
end
function M.rgb_to_native(r,g,b)
  local c = reaper.ColorToNative(math.floor(r*255+0.5), math.floor(g*255+0.5), math.floor(b*255+0.5))
  return c | 0x1000000
end

local function rgb_to_rgba(r,g,b)
  return (math.floor(r*255+0.5) << 24) | (math.floor(g*255+0.5) << 16) | (math.floor(b*255+0.5) << 8) | 0xFF
end
local function rgba_to_rgb(c)
  return ((c >> 24)&255)/255, ((c >> 16)&255)/255, ((c >> 8)&255)/255
end
function M.native_to_rgba(c)
  local r,g,b=M.native_to_rgb(c)
  return rgb_to_rgba(r,g,b)
end
function M.tint_rgba(c, factor)
  local r,g,b=M.native_to_rgb(c); factor=factor or 1
  return rgb_to_rgba(math.max(0,math.min(1,r*factor)),math.max(0,math.min(1,g*factor)),math.max(0,math.min(1,b*factor)))
end

local palette={}
for i,rgb in ipairs(require('ReaSpect.core.palettes')[1].colors) do palette[i]=(rgb<<8)|255 end
local function active_palette(rgb_colors)
  if not rgb_colors or #rgb_colors==0 then return palette end
  local packed={}
  for i,rgb in ipairs(rgb_colors) do packed[i]=(rgb<<8)|255 end
  return packed
end
local function choose(c,on_change,slot)
  local r,g,b=rgba_to_rgb(c)
  on_change(M.rgb_to_native(r,g,b),slot)
end

local function mouse_color(ctx,native,on_change,has_menu,colors)
  local choices={}
  for _,packed in ipairs(colors or palette) do
    local r,g,b=rgba_to_rgb(packed)
    choices[#choices+1]=M.rgb_to_native(r,g,b)
  end
  local changed,out=controls.choice(ctx,native,choices,not has_menu and 0 or nil)
  if changed then on_change(out) end
end

local function draw_picker(ctx,packed,on_change,colors,columns,native)
  local flags=reaper.ImGui_ColorEditFlags_NoTooltip and reaper.ImGui_ColorEditFlags_NoTooltip() or 0
  for i,c in ipairs(colors or palette) do
    if i>1 and ((i-1)%(columns or 12))~=0 then reaper.ImGui_SameLine(ctx) end
    if reaper.ImGui_ColorButton(ctx,'##pal'..i,c,flags,18,18) then
      choose(c,on_change,i)
      if reaper.ImGui_CloseCurrentPopup then reaper.ImGui_CloseCurrentPopup(ctx) end
    end
    if native then mouse_color(ctx,native,on_change,true,colors) end
  end
  if reaper.ImGui_Separator then reaper.ImGui_Separator(ctx) end
  if reaper.ImGui_ColorEdit3 then
    local changed,custom=reaper.ImGui_ColorEdit3(ctx,'Custom',packed>>8)
    undo.property_gesture(ctx,'custom_color','Set custom color',changed and custom~=nil,function()
      choose(((custom&0xFFFFFF)<<8)|255,on_change)
    end)
  end
  controls.capture_popup_wheel(ctx)
end

function M.picker(ctx,native,on_change,rgb_colors)
  local r,g,b=M.native_to_rgb(native)
  draw_picker(ctx,rgb_to_rgba(r,g,b),on_change,active_palette(rgb_colors),8)
end

local function palette_popup(ctx,popup,packed,on_change,colors,columns,native)
  if not (reaper.ImGui_BeginPopup and reaper.ImGui_BeginPopup(ctx,popup)) then return end
  draw_picker(ctx,packed,on_change,colors,columns,native)
  reaper.ImGui_EndPopup(ctx)
end

function M.swatch(ctx, id, color, on_change)
  local r,g,b = M.native_to_rgb(color)
  local packed=rgb_to_rgba(r,g,b)
  local popup=id..'_palette'
  if reaper.ImGui_ColorButton then
    local flags=reaper.ImGui_ColorEditFlags_NoTooltip and reaper.ImGui_ColorEditFlags_NoTooltip() or 0
    if reaper.ImGui_ColorButton(ctx,id,packed,flags,20,16) and reaper.ImGui_OpenPopup then reaper.ImGui_OpenPopup(ctx,popup) end
    mouse_color(ctx,color,on_change)
    palette_popup(ctx,popup,packed,on_change)
  elseif reaper.ImGui_ColorEdit3 then
    local flags = reaper.ImGui_ColorEditFlags_NoInputs and reaper.ImGui_ColorEditFlags_NoInputs() or 0
    local changed, out = reaper.ImGui_ColorEdit3(ctx, id, packed>>8, flags)
    if changed and out then local nr,ng,nb=rgba_to_rgb(((out&0xFFFFFF)<<8)|255); on_change(M.rgb_to_native(nr,ng,nb)) end
  elseif reaper.ImGui_DrawList_AddRectFilled and reaper.ImGui_Dummy then
    local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
    reaper.ImGui_Dummy(ctx,20,16)
    reaper.ImGui_DrawList_AddRectFilled(reaper.ImGui_GetWindowDrawList(ctx),x,y,x+20,y+16,packed)
  else
    reaper.ImGui_Text(ctx,('#%06X'):format(packed>>8))
  end
end

function M.strip(ctx,id,native,w,h,on_change,visible_w,tooltip,context_menu,rgb_colors)
  local colors=active_palette(rgb_colors)
  local r,g,b=M.native_to_rgb(native)
  local packed=rgb_to_rgba(r,g,b)
  local popup=id..'_palette'
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local hit=reaper.ImGui_InvisibleButton(ctx,id,w,h)
  local context_hit=context_menu and reaper.ImGui_IsItemClicked(ctx,1)
  local hovered=reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  visible_w=math.min(w,visible_w or w)
  reaper.ImGui_DrawList_AddRectFilled(dl,x,y,x+visible_w,y+h,packed)
  if hovered and reaper.ImGui_DrawList_AddRect then
    reaper.ImGui_DrawList_AddRect(dl,x,y,x+visible_w,y+h,0xE7EBEECC,0,0,1)
  end
  if hovered and reaper.ImGui_SetTooltip then reaper.ImGui_SetTooltip(ctx,tooltip or 'Track color') end
  mouse_color(ctx,native,on_change,context_menu~=nil,colors)
  if hit and reaper.ImGui_OpenPopup then reaper.ImGui_OpenPopup(ctx,popup) end
  if context_hit then reaper.ImGui_OpenPopup(ctx,id..'_options') end
  palette_popup(ctx,popup,packed,on_change,colors,rgb_colors and 8 or 12,native)
  if context_menu and reaper.ImGui_BeginPopup(ctx,id..'_options') then
    context_menu()
    controls.capture_popup_wheel(ctx)
    reaper.ImGui_EndPopup(ctx)
  end
end

return M
