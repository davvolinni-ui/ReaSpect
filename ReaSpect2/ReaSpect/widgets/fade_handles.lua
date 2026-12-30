-- Fade times use project seconds. Source offsets/rates only affect the peak display.
local r=reaper
local undo=require('ReaSpect.core.undo')
local px=require('ReaSpect.core.theme').px
local M={}
local curve=require('ReaSpect.widgets.fade_curve')
local drag
local function clamp(v,top) return math.max(0,math.min(top,v)) end
local function duration(v)
  return v<1 and ('%.2f ms'):format(v*1000) or ('%.3f s'):format(v)
end

local function side(item,key,len)
  local auto=r.GetMediaItemInfo_Value(item,key..'_AUTO')
  local locked=auto>0
  return {key=key,auto=locked,value=clamp(locked and auto or r.GetMediaItemInfo_Value(item,key),len)}
end

local function stop()
  if drag and undo.gestures[drag.id] then undo.flush_gestures() end
  drag=nil
end
function M.finish_frame()
  if drag and not drag.seen then stop() end
  if drag then drag.seen=false end
end

function M.draw(ctx,c,x,y,w,h,paint)
  local item=c.item
  local len=r.GetMediaItemInfo_Value(item,'D_LENGTH')
  if len<=0 then return end
  local sides={side(item,'D_FADEINLEN',len),side(item,'D_FADEOUTLEN',len)}
  local id='##fade_surface'
  r.ImGui_InvisibleButton(ctx,id,w,h)
  local held=r.ImGui_IsItemActive(ctx)
  local hover=r.ImGui_IsItemHovered(ctx)
  local mx,my=r.ImGui_GetMousePos(ctx)
  local radius=math.min(px(6),h/5)
  local function center(i,t,span)
    local pos=clamp(t/span,1)*w
    return x+math.max(radius+1,math.min(w-radius-1,i==1 and pos or w-pos))
  end
  local left,right=center(1,sides[1].value,len),center(2,sides[2].value,len)
  local close=math.abs(left-right)<radius*3
  local function cy(i) return close and i==2 and y+h-radius-2 or y+radius+2 end
  local hot,best=nil,px(13)^2
  if hover then
    for i,v in ipairs(sides) do
      local d=(mx-center(i,v.value,len))^2+(my-cy(i))^2
      if d<best then hot,best=i,d end
    end
  end
  if drag and (not held or drag.item~=item or drag.take~=c.take or drag.len~=len or sides[drag.i].auto
      or drag.project~=r.EnumProjects(-1,'') or math.abs(drag.last-sides[drag.i].value)>1e-7) then stop() end
  if hot and not sides[hot].auto and r.ImGui_IsItemActivated(ctx) and held then
    local t=sides[hot].value
    local span=len>8 and (r.ImGui_GetKeyMods(ctx)&r.ImGui_Mod_Shift())==0 and math.min(len,math.max(1,t*2)) or len
    drag={item=item,take=c.take,project=r.EnumProjects(-1,''),len=len,i=hot,last=t,span=span,
      id=id..tostring(item)..hot,mouse=mx}
  end
  local i=drag and drag.i or hot
  local span=drag and drag.span or len
  if i then
    local s=sides[i]
    local name=i==1 and 'Fade in' or 'Fade out'
    if not s.auto then
      r.ImGui_SetMouseCursor(ctx,r.ImGui_MouseCursor_ResizeEW())
      local function write(v)
        r.SetMediaItemInfo_Value(item,s.key,v)
        r.UpdateItemInProject(item)
        s.value=v
      end
      if drag then
        drag.seen=true
        local dx=mx-drag.mouse
        drag.mouse=mx
        local fine=(r.ImGui_GetKeyMods(ctx)&r.ImGui_Mod_Alt())~=0
        local v=clamp(s.value+dx*(i==1 and 1 or -1)*span/w*(fine and .1 or 1),span)
        undo.gesture(ctx,drag.id,'Adjust '..name:lower(),v~=s.value,function() write(v) end)
        drag.last=s.value
      elseif r.ImGui_IsItemClicked(ctx,1) and s.value>0 then
        undo.edit('Clear '..name:lower(),function() write(0) end)
      elseif hot and r.ImGui_GetMouseWheel then
        local changed,v=require('ReaSpect.widgets.controls').wheel(ctx,s.value,.05,0,len)
        if changed then undo.edit('Adjust '..name:lower(),function() write(v) end) end
      end
    end
    local hint=s.auto and 'Automatic crossfade · edit in REAPER' or 'Wheel or drag · Alt for fine drag · Right-click to clear'..(len>8 and '\nShift at start for full duration' or '')..''
    local zoom=span<len and (' · Edge view '..duration(span)) or ''
    r.ImGui_SetTooltip(ctx,name..'  '..duration(s.value)..zoom..'\n'..require('ReaSpect.widgets.controls').hint(hint))
  elseif hover then
    r.ImGui_SetTooltip(ctx,'Drag the handles to edit manual fades. Shading marks duration.\nWhite line: playback. Dashes: loop boundaries when space permits.\nPeaks are before fades and FX.')
  end
  local zoom=span<len
  paint(zoom and drag or nil)
  local dl=r.ImGui_GetWindowDrawList(ctx)
  local rect=r.ImGui_DrawList_AddRectFilled
  for j,s in ipairs(sides) do
    if not zoom or i==j then
      local start=j==1 and x or x+w
      local edge=start+(j==1 and 1 or -1)*w*clamp(s.value/span,1)
      local cx=center(j,s.value,span)
      local yy=cy(j)
      local ink=s.auto and 0xACB6BEFF or i==j and 0xFFFFFFFF or require('ReaSpect.widgets.hardware').accent()
      rect(dl,math.min(start,edge),y,math.max(start,edge),y+h,0x10161C88)
      local grip=s.auto and 0xACB6BEFF or i==j and 0xFFFFFFFF or 0xE6EDF2FF
      local outline=0x0A1016FF
      local stroke=math.max(1,px(1))
      r.ImGui_DrawList_AddLine(dl,edge,y+1,edge,y+h-1,outline,stroke*3)
      r.ImGui_DrawList_AddLine(dl,edge,y+1,edge,y+h-1,grip,stroke)
      local d,slope=curve.read(item,j==1 and 'IN' or 'OUT')
      curve.line(dl,start,edge,y+2,y+h-2,d,slope,0x13171AFF,3.5)
      curve.line(dl,start,edge,y+2,y+h-2,d,slope,ink,1.8)
      rect(dl,cx-radius-1,yy-radius-1,cx+radius+1,yy+radius+1,outline,px(3))
      local inner=radius-stroke*.5
      rect(dl,cx-inner,yy-inner,cx+inner,yy+inner,grip,px(2))
      if s.auto then
        r.ImGui_DrawList_AddLine(dl,cx-radius+2,yy,cx+radius-2,yy,0x22272BFF,2)
      else
        for _,dx in ipairs({-radius*.3,radius*.3}) do r.ImGui_DrawList_AddLine(dl,cx+dx,yy-radius*.55,cx+dx,yy+radius*.55,outline,stroke) end
      end
    end
  end
end
return M
