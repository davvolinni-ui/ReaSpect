local api = require('ReaSpect.core.reaper_api')
local selection = require('ReaSpect.core.item_selection')
local prop = require('ReaSpect.widgets.property')
local curve=require('ReaSpect.widgets.fade_curve')
local px=require('ReaSpect.core.theme').px
local r=reaper
local controls=require('ReaSpect.widgets.controls')
local M = {}

-- Step each selected item from its own preset. A custom shape starts at
-- the closest preset, so the first notch always makes a visible change.
local function step_shape(ctx,items,side,locked)
  if locked then return end
  local steps=controls.detents(controls.wheel_delta(ctx))
  if steps==0 then return end
  local presets=curve.presets
  selection.edit(items,side=='IN' and 'Cycle fade in shape' or 'Cycle fade out shape',function(item)
    local d,s=curve.read(item,side)
    local best,dist=1,math.huge
    for i,p in ipairs(presets) do
      local delta=(p[1]-d)^2+(p[2]-s)^2
      if delta<dist then best,dist=i,delta end
    end
    curve.apply(item,side,1+(best-1+steps)%#presets)
  end)
end
local hw=require('ReaSpect.widgets.hardware')

local function set_length(items, label, setter, value)
  selection.edit(items, label, function(item, length)
    setter(item, math.max(0, math.min(length, api.item.length(item))))
  end, value)
end

local function shapes(ctx,items,side)
  local incoming=side=='IN'
  local name=incoming and 'Fade in' or 'Fade out'
  local prefix='D_FADE'..side
  local locked=false
  for _,item in ipairs(items) do
    if r.GetMediaItemInfo_Value(item,prefix..'LEN_AUTO')>0 then locked=true;break end
  end
  local function value(item)
    local d,s=curve.read(item,side)
    for i,p in ipairs(curve.presets) do
      if math.abs(p[1]-d)<1e-6 and math.abs(p[2]-s)<1e-6 then return i end
    end
    return 0
  end
  local selected=selection.shared(items,value)
  local desc=selected==selection.MIXED and 'Mixed' or selected==0 and 'Custom' or curve.presets[selected][3]
  r.ImGui_TextDisabled(ctx,name..' · '..desc..(locked and ' · Auto' or ''))
  local gap=px(2)
  local width=math.max(5,(r.ImGui_GetContentRegionAvail(ctx)-6*gap)/7)
  local h=px(27)
  for i,p in ipairs(curve.presets) do
    if i>1 then r.ImGui_SameLine(ctx,0,gap) end
    local x,y=r.ImGui_GetCursorScreenPos(ctx)
    local hit=r.ImGui_InvisibleButton(ctx,'##curve_'..side..i,width,h)
    local hot=r.ImGui_IsItemHovered(ctx)
    local on=selected==i
    local dl=r.ImGui_GetWindowDrawList(ctx)
    hw.face(ctx,dl,x,y,width,h,on,hot,r.ImGui_IsItemActive(ctx),locked and 0x82909AFF or hw.accent())
    local pad=math.min(width*.16,px(5))
    local left,right=x+pad,x+width-pad
    curve.line(dl,incoming and left or right,incoming and right or left,y+px(5),y+h-px(5),p[1],p[2],
      on and 0x16191DFF or locked and 0x849099FF or 0xE7E9EBFF,1.7)
    if hot then step_shape(ctx,items,side,locked) end
    if hot then r.ImGui_SetTooltip(ctx,locked and 'Automatic crossfade · edit in REAPER' or name..' · '..p[3]) end
    if hit and not locked then r.ImGui_CloseCurrentPopup(ctx) end
    if hit and not locked and not on then
      selection.edit(items,'Set '..name:lower()..' shape',function(item,index) curve.apply(item,side,index) end,i)
    end
  end
  if not curve.modern or locked then return end
  local function field(key,label)
    local function get(item) return r.GetMediaItemInfo_Value(item,key) end
    local function set(item,v)
      if key==prefix..'DIR_NEW' then curve.set_curve(item,side,v,nil)
      else curve.set_curve(item,side,nil,v) end
    end
    local title='Set '..name:lower()..' '..label
    return selection.shared(items,get),function(v) selection.edit(items,title,set,v) end,
      {min=-1,max=1,step=.01,drag_step=.01,default=0,on_delta=selection.delta_editor(items,title,get,set,-1,1)}
  end
  local a,sa,oa=field(prefix..'DIR_NEW','curvature')
  local b,sb,ob=field(prefix..'DIR2_NEW','S curve')
  prop.dual_number(ctx,'Curve','##bend_'..side,a,'S curve','##scurve_'..side,b,sa,sb,'%+.3f','%+.3f',oa,ob)
end

local function side(ctx,items,incoming,width)
  local suffix=incoming and 'IN' or 'OUT'
  local key='D_FADE'..suffix..'LEN_AUTO'
  local label=incoming and 'Fade in' or 'Fade out'
  local getter=incoming and api.item.fade_in or api.item.fade_out
  local setter=incoming and api.item.set_fade_in or api.item.set_fade_out
  local auto=0
  local d,s=curve.read(items[1],suffix)
  local mixed=false
  for _,item in ipairs(items) do
    if r.GetMediaItemInfo_Value(item,key)>0 then auto=auto+1 end
    local a,b=curve.read(item,suffix)
    if a~=d or b~=s then mixed=true end
  end
  local gap=px(3)
  local h=r.ImGui_GetFrameHeight(ctx)
  local w=math.min(width*.34,px(35))
  local popup='##shape_menu_'..suffix
  local function shape_button()
    local x,y=r.ImGui_GetCursorScreenPos(ctx)
    local click=r.ImGui_InvisibleButton(ctx,'##shape_'..suffix,w,h)
    local hot=r.ImGui_IsItemHovered(ctx)
    local dl=r.ImGui_GetWindowDrawList(ctx)
    hw.face(ctx,dl,x,y,w,h,false,hot,r.ImGui_IsItemActive(ctx),hw.accent())
    local ink=auto>0 and 0xC4C8CCFF or hw.accent()
    local l,u=x+px(4),x+w-px(4)
    if mixed then r.ImGui_DrawList_AddLine(dl,l,y+h/2,u,y+h/2,ink,2)
    else curve.line(dl,incoming and l or u,incoming and u or l,y+px(3),y+h-px(3),d,s,ink,2) end
    if hot then step_shape(ctx,items,suffix,auto>0) end
    if hot then r.ImGui_SetTooltip(ctx,controls.hint(label..(auto>0 and ' · automatic crossfade' or ' · Wheel cycles shapes · Click for curvature'))) end
    if click and auto==0 then r.ImGui_OpenPopup(ctx,popup) end
  end
  local function length_field()
    local field=width-w-gap
    if auto>0 then
      local text=#items==1 and ('%.3f s'):format(r.GetMediaItemInfo_Value(items[1],key)) or 'Mixed'
      local x,y=r.ImGui_GetCursorScreenPos(ctx)
      r.ImGui_Dummy(ctx,field,h)
      r.ImGui_DrawList_AddText(r.ImGui_GetWindowDrawList(ctx),x,y+(h-r.ImGui_GetTextLineHeight(ctx))/2,0xB9C4CDFF,'Auto')
      prop.tooltip(ctx,label..' · '..text..' · '..auto..' automatic crossfade(s). Edit in REAPER.')
      return
    end
    r.ImGui_SetNextItemWidth(ctx,field)
    prop.number_input(ctx,incoming and '##item_fade_in' or '##item_fade_out',selection.shared(items,getter),
      function(v) set_length(items,'Set '..label:lower(),setter,v) end,'%.3f s',
      {step=.05,min=0,default=0,tooltip=label..' length in seconds.',
       on_delta=selection.delta_editor(items,'Adjust '..label:lower(),getter,
         function(i,v) setter(i,math.min(v,api.item.length(i))) end,0)},label)
  end
  if incoming then shape_button() else length_field() end
  r.ImGui_SameLine(ctx,0,gap)
  if incoming then length_field() else shape_button() end
  if r.ImGui_IsPopupOpen(ctx,popup) then
    r.ImGui_SetNextWindowSize(ctx,px(290),0)
    if r.ImGui_BeginPopup(ctx,popup) then
      shapes(ctx,items,suffix)
      r.ImGui_EndPopup(ctx)
    end
  end
end

function M.draw(ctx,state,items)
  if #items==0 then return end
  local width=r.ImGui_GetContentRegionAvail(ctx)
  if width<px(30) then return end
  local gap=px(6)
  local stacked=width<2*(r.ImGui_CalcTextSize(ctx,'0.000 s')+px(46))+gap
  local half=stacked and width or (width-gap)/2
  side(ctx,items,true,half)
  if not stacked then r.ImGui_SameLine(ctx,0,gap) end
  side(ctx,items,false,half)
end
return M
