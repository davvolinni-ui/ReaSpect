-- Normalized gain from the silent end. REAPER 7.81+ bends the ramp
-- first, then bends each half around the midpoint for the S parameter.
local r=reaper
local major,minor=(r.GetAppVersion and r.GetAppVersion() or ''):match('^(%d+)%.(%d+)')
local M={modern=major and (tonumber(major)>7 or tonumber(major)==7 and tonumber(minor)>=81)}
M.presets={{0,0,'Linear'},{.5,0,'Fast'},{-.5,0,'Slow'},{1,0,'Very fast'},{-1,0,'Very slow'},{0,.5,'S curve'},{0,1,'Steep S'}}
local function bend(x,d)
  if d>0 then x=1-x end
  local a=math.abs(d)*2
  local square=x*x
  local v=a<=1 and x+(square-x)*a or square+(square*square-square)*(a-1)
  return d>0 and 1-v or v
end
function M.gain(t,d,s)
  local y=bend(t,d)
  if y<.5 then return .5*bend(y*2,-s) end
  return 1-.5*bend((1-y)*2,-s)
end
function M.read(item,side)
  local prefix='D_FADE'..side
  if M.modern then
    return r.GetMediaItemInfo_Value(item,prefix..'DIR_NEW'),r.GetMediaItemInfo_Value(item,prefix..'DIR2_NEW')
  end
  local index=r.GetMediaItemInfo_Value(item,'C_FADE'..side..'SHAPE')
  local preset=M.presets[index+1] or M.presets[1]
  return preset[1],preset[2]
end
-- The modern DIR setters change playback without invalidating REAPER's
-- serialized item cache. Redrawing alone leaves Undo with the old chunk.
function M.set_curve(item,side,d,s)
  local prefix='D_FADE'..side
  if d~=nil then r.SetMediaItemInfo_Value(item,prefix..'DIR_NEW',d) end
  if s~=nil then r.SetMediaItemInfo_Value(item,prefix..'DIR2_NEW',s) end
  if r.MarkTrackItemsDirty then r.MarkTrackItemsDirty(r.GetMediaItemTrack(item),item) end
end
function M.apply(item,side,index)
  if M.modern then
    local pair=M.presets[index]
    M.set_curve(item,side,pair[1],pair[2])
  else
    r.SetMediaItemInfo_Value(item,'C_FADE'..side..'SHAPE',index-1)
  end
end
function M.line(dl,x0,x1,top,bottom,d,s,ink,thickness)
  local n=math.min(160,math.ceil(math.abs(x1-x0)/2))
  if n==0 then return end
  local x,y=x0,bottom
  r.ImGui_DrawList_PathLineTo(dl,x,y)
  for k=1,n do
    local t=k/n
    r.ImGui_DrawList_PathLineTo(dl,x0+(x1-x0)*t,bottom-(bottom-top)*M.gain(t,d,s))
  end
  r.ImGui_DrawList_PathStroke(dl,ink,0,thickness)
end
return M
