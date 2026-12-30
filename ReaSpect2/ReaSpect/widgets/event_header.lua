local hardware=require('ReaSpect.widgets.hardware')
local selection=require('ReaSpect.widgets.header_selection')
local theme=require('ReaSpect.core.theme')
local color=require('ReaSpect.widgets.color')
local M={}
local rename

function M.reset() rename=nil end

local function fit(ctx,text,width)
  text=tostring(text or '')
  if reaper.ImGui_CalcTextSize(ctx,text)<=width then return text end
  while #text>0 and reaper.ImGui_CalcTextSize(ctx,text..'…')>width do
    local last=utf8.offset(text,-1) or #text
    text=text:sub(1,last-1)
  end
  return text~='' and text..'…' or ''
end

local function icon(ctx,kind,x,y)
  local name=({audio='audio',midi='midi',empty='source',mixed='takes'})[kind]
  hardware.icon(ctx,name,x,y+theme.px(2),theme.px(18),hardware.accent())
end

function M.draw(ctx,opts)
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local width=reaper.ImGui_GetContentRegionAvail(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local px=theme.px
  local height=px(27)
  local accent=hardware.accent()
  reaper.ImGui_DrawList_AddRectFilled(dl,x,y,x+width,y+height,theme.colors.window,2)
  reaper.ImGui_DrawList_AddRectFilled(dl,x,y,x+width,y+height,(accent & 0xffffff00)|0x26,2)
  color.strip(ctx,'##event_color_'..opts.id,opts.color,px(9),height,opts.on_color,nil,
    (opts.mixed_color and 'Mixed event colors' or 'Event color')..' · Click to change · Right-click for track color',
    function()
      if reaper.ImGui_MenuItem(ctx,'Use track color') then opts.on_color(0) end
    end)
  if opts.mixed_color then
    for i=1,3 do
      local yy=y+height*i/4
      reaper.ImGui_DrawList_AddLine(dl,x+px(2),yy+px(2),x+px(8),yy-px(2),0xC2CBD3FF,1.5)
    end
  end
  local badge=opts.multiple and 'Events' or 'Event '..tostring(opts.badge)
  local full_badge=badge
  if width<px(245) or width-reaper.ImGui_CalcTextSize(ctx,badge)<px(170) then
    badge=(opts.multiple and '×' or 'E')..tostring(opts.badge)
  end
  local bw,bh=reaper.ImGui_CalcTextSize(ctx,badge)
  local left=x+px(13)
  local right=left+bw+px(10)
  local inset=math.max(0,math.min(px(4),(height-bh-px(2))/2))
  reaper.ImGui_DrawList_AddRectFilled(dl,left,y+inset,right,y+height-inset,accent,px(3))
  reaper.ImGui_DrawList_AddRectFilled(dl,left,y+inset,right,y+height-inset,0xffffff38,px(3))
  reaper.ImGui_DrawList_AddText(dl,left+px(5),y+(height-bh)/2,0x101316ff,badge)
  local nx,ix=right+px(5),x+width-px(23)
  local nw=math.max(1,ix-nx-px(4))
  local menu_hint='Click to select · Ctrl-click to toggle\nRight-click the badge or name to copy, paste or reset properties'
  reaper.ImGui_SetCursorScreenPos(ctx,left,y)
  local badge_click=reaper.ImGui_InvisibleButton(ctx,'##event_badge',right-left,height)
  selection.hit(ctx,badge_click,nil,opts.items)
  local open=reaper.ImGui_IsItemClicked(ctx,1)
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx,full_badge..' · '..opts.caption..'\n'..menu_hint) end
  if rename and rename.id~=opts.id then rename=nil end
  reaper.ImGui_SetCursorScreenPos(ctx,nx,y+(rename and 2 or 0))
  if rename then
    if rename.focus then reaper.ImGui_SetKeyboardFocusHere(ctx); rename.focus=false end
    reaper.ImGui_SetNextItemWidth(ctx,nw)
    local _,text=reaper.ImGui_InputText(ctx,'##event_rename',rename.value,0)
    rename.value=text or rename.value
    local entered=reaper.ImGui_IsItemActive(ctx) and reaper.ImGui_IsKeyPressed(ctx,reaper.ImGui_Key_Enter(),false)
    if reaper.ImGui_IsKeyPressed(ctx,reaper.ImGui_Key_Escape()) then rename=nil
    elseif entered or reaper.ImGui_IsItemDeactivated(ctx) then
      if rename.value~=rename.original and opts.on_rename then opts.on_rename(rename.value) end
      rename=nil
    end
  else
    local clicked=reaper.ImGui_InvisibleButton(ctx,'##event_name_'..opts.id,nw,height)
    local start_rename=selection.hit(ctx,clicked,nil,opts.items,opts.on_rename~=nil)
    open=open or reaper.ImGui_IsItemClicked(ctx,1)
    if reaper.ImGui_IsItemHovered(ctx) then
      reaper.ImGui_SetTooltip(ctx,opts.tooltip..(opts.on_rename and '\nDouble-click to rename the active take' or '')..'\n'..menu_hint)
      if start_rename then
        rename={id=opts.id,value=opts.rename_text or opts.name,original=opts.rename_text or opts.name,focus=true}
      end
    end
    local title=fit(ctx,opts.name,nw-8)
    local _,th=reaper.ImGui_CalcTextSize(ctx,title)
    reaper.ImGui_DrawList_AddText(dl,nx+4,y+(height-th)/2,theme.ink and theme.ink.heading or theme.colors.text,title)
  end
  require('ReaSpect.core.event_properties').menu(ctx,opts.items,open)
  reaper.ImGui_SetCursorScreenPos(ctx,ix,y+2)
  if opts.on_expand then
    if reaper.ImGui_InvisibleButton(ctx,'##expand_event',px(18),px(22)) then opts.on_expand() end
  else reaper.ImGui_Dummy(ctx,px(18),px(22)) end
  icon(ctx,opts.kind,ix,y+2)
  if reaper.ImGui_IsItemHovered(ctx) then
    reaper.ImGui_SetTooltip(ctx,opts.caption..(opts.on_expand and '\nClick to expand Event' or ''))
  end
  reaper.ImGui_SetCursorScreenPos(ctx,x,y+height)
  reaper.ImGui_Dummy(ctx,0,px(3))
  if opts.show_caption then
    reaper.ImGui_TextDisabled(ctx,fit(ctx,opts.caption,width))
    if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx,opts.caption) end
  end
end

return M
