-- Item and take colors are separate REAPER properties. The Event inspector
-- represents the item across take changes, even if a take has its own tint.
local M={}
-- Status colors stay recognizable across themes and selections.
M.status={armed=0xFF606BFF,warning=0xFFC15BFF,enabled=0x65DBA0FF,active=0xF2F5F8FF}
M.flags={Loop=M.status.enabled,Lock=M.status.active,Mute=M.status.warning}
local neutral=0xAAB3BBFF
local function effective(item,track_color)
  local c=math.floor(reaper.GetMediaItemInfo_Value(item,'I_CUSTOMCOLOR') or 0)
  return c&0x1000000~=0 and c or track_color
end

function M.events(items,track_color)
  if not items[1] then return 0,false end
  local first=effective(items[1],track_color)
  for i=2,#items do
    if effective(items[i],track_color)~=first then return 0,true end
  end
  return first,false
end

function M.set_item(item,value)
  reaper.SetMediaItemInfo_Value(item,'I_CUSTOMCOLOR',value)
  if reaper.UpdateItemInProject then reaper.UpdateItemInProject(item) end
end

function M.accent(native)
  if not native or native==0 then return neutral end
  local red,green,blue=reaper.ColorFromNative(math.floor(native)&0xffffff)
  -- Lift dark colors against graphite, retaining the exact native header swatch.
  local light=(red*3+green*6+blue)/10
  local amount=math.max(0,(156-light)/(256-light))
  local function lift(v) return math.floor(v+(255-v)*amount+.5) end
  return (lift(red)<<24)|(lift(green)<<16)|(lift(blue)<<8)|255
end
return M
