-- Option B controls. The white atlas is generated from the editable SVG masters.
local r=reaper
local theme=require('ReaSpect.core.theme')
local index=require('ReaSpect.widgets.option_b_map')
local px=theme.px
local folder=debug.getinfo(1,'S').source:sub(2):match('^(.*)[\\/]')
local images=setmetatable({},{__mode='k'})
local M={}
local panel_accent
function M.panel_color(value) panel_accent=value end
function M.theme_accent()
  return theme.is_light and 0x646C75FF or 0xB8C1CAFF
end
function M.accent()
  return panel_accent or M.theme_accent()
end
function M.icon(ctx,name,x,y,size,color)
  local i=index[name]
  if not i or not r.ImGui_CreateImage or not r.ImGui_ImageFlags_NoErrors then return false end
  if images[ctx]==nil then
    local image=r.ImGui_CreateImage(folder..'/option-b.png',r.ImGui_ImageFlags_NoErrors())
    if image then r.ImGui_Attach(ctx,image) end
    images[ctx]=image or false
  end
  if not images[ctx] then return false end
  local u,v=i%8/8,math.floor(i/8)/index.rows
  r.ImGui_DrawList_AddImage(r.ImGui_GetWindowDrawList(ctx),images[ctx],x,y,x+size,y+size,u,v,u+1/8,v+1/index.rows,color)
  return true
end
local function shade(c,f)
  local function ch(i) return math.min(255,math.floor(((c>>i)&255)*f)) end
  return ch(24)<<24 | ch(16)<<16 | ch(8)<<8 | 255
end
local faces=setmetatable({},{__mode='k'})
function M.face(ctx,dl,x,y,w,h,on,hot,down,accent)
  local base=on and accent or (hot and 0x555D65FF or 0x3B424AFF)
  if down then base=shade(base,.73) end
  if faces[ctx]==nil and r.ImGui_CreateImage and r.ImGui_ImageFlags_NoErrors then
    local img=r.ImGui_CreateImage(folder..'/option-b-face.png',r.ImGui_ImageFlags_NoErrors())
    if img then r.ImGui_Attach(ctx,img) end
    faces[ctx]=img or false
  end
  local img=faces[ctx]
  if not img then r.ImGui_DrawList_AddRectFilled(dl,x,y,x+w,y+h,base,px(3));return end
  local edge=math.min(w*.3,h/6)
  local function slice(a,b,u,v)
    r.ImGui_DrawList_AddImage(dl,img,x+a,y,x+b,y+h,u,0,v,1,base)
  end
  slice(0,edge,0,1/6)
  slice(edge,w-edge,1/6,5/6)
  slice(w-edge,w,5/6,1)
end
local function disclosure_label(dl,x,y,w,h,line,tx,label,ink,open,tint)
  local mid,cx,d=y+h/2,x+w-px(12),px(4)
  if tx<cx-px(7) then
    r.ImGui_DrawList_PushClipRect(dl,tx,y,cx-px(7),y+h,true)
    r.ImGui_DrawList_AddText(dl,tx,math.floor(mid-line/2),ink,label)
    r.ImGui_DrawList_PopClipRect(dl)
  end
  if open then
    r.ImGui_DrawList_AddTriangleFilled(dl,cx-d,mid-d/2,cx+d,mid-d/2,cx,mid+d/2,tint)
  else
    r.ImGui_DrawList_AddTriangleFilled(dl,cx-d/2,mid-d,cx+d/2,mid,cx-d/2,mid+d,tint)
  end
end

-- A compact, full-width disclosure for the main groups in focus mode.
function M.focus_heading(ctx,state,key,icon,label)
  local open=state.sections[key]~=false
  local w=math.max(1,(r.ImGui_GetContentRegionAvail(ctx)))
  local line=r.ImGui_GetTextLineHeight(ctx)
  local h=math.max(px(21),line+px(5))
  local x,y=r.ImGui_GetCursorScreenPos(ctx)
  local gap=px(2)
  y=y+gap
  if r.ImGui_InvisibleButton(ctx,'##focus_group_'..key,w,h+gap) then
    open=not open
    state.set_section(key,open)
  end
  local dl=r.ImGui_GetWindowDrawList(ctx)
  local mid=y+h/2
  local tint=M.accent()
  local bg=theme.is_light and 0x00000012 or 0x00000040
  r.ImGui_DrawList_AddRectFilled(dl,x,y,x+w,y+h,bg,px(2))
  if r.ImGui_IsItemHovered(ctx) then
    r.ImGui_DrawList_AddRectFilled(dl,x,y,x+w,y+h,(tint&0xFFFFFF00)|0x24,px(2))
  end
  local tw=r.ImGui_CalcTextSize(ctx,label)
  local tx=x+px(5)
  if w>tw+px(46) then
    M.icon(ctx,icon,tx,mid-px(7),px(14),tint)
    tx=tx+px(19)
  end
  local ink=theme.is_light and 0x242A30FF or 0xE3E9EFFF
  if not theme.is_light and M.contrast_ink(tint)==0x000000FF then ink=tint end
  disclosure_label(dl,x,y,w,h,line,tx,label,ink,open,ink)
  local left,right=tx+tw+px(7),x+w-px(21)
  if left<right then
    r.ImGui_DrawList_AddLine(dl,left,mid,right,mid,(tint&0xFFFFFF00)|0x90,1)
  end
  return open
end

-- Tools are disclosures, not immediate actions. Keep the text on a common left edge.
function M.disclosure(ctx,id,icon,label,open)
  local w=math.max(1,(r.ImGui_GetContentRegionAvail(ctx)))
  local h=math.max(px(26),r.ImGui_GetTextLineHeight(ctx)+px(8))
  local x,y=r.ImGui_GetCursorScreenPos(ctx)
  local hit=r.ImGui_InvisibleButton(ctx,id,w,h)
  local dl=r.ImGui_GetWindowDrawList(ctx)
  local tint=open and M.accent() or 0xC3CBD3FF
  r.ImGui_DrawList_AddRectFilled(dl,x,y,x+w,y+h,r.ImGui_IsItemHovered(ctx) and 0x394047FF or 0x292E33FF,px(3))
  local mid=y+h/2
  M.icon(ctx,icon,x+px(7),mid-px(8),px(16),tint)
  disclosure_label(dl,x,y,w,h,r.ImGui_GetTextLineHeight(ctx),x+px(30),label,0xE6E9ECFF,open,tint)
  return hit
end

local function contrast_ink(color)
  local function linear(shift)
    local v=((color>>shift)&255)/255
    return v<=.04045 and v/12.92 or ((v+.055)/1.055)^2.4
  end
  local y=.2126*linear(24)+.7152*linear(16)+.0722*linear(8)
  return y>.179 and 0x000000FF or 0xFFFFFFFF
end
M.contrast_ink=contrast_ink
function M.button(ctx,id,name,label,w,h,on,accent,tip,mixed,indicator)
  w=math.max(5,w<0 and r.ImGui_GetContentRegionAvail(ctx) or w)
  h=math.max(h or px(25),r.ImGui_GetTextLineHeight(ctx)+px(6))
  local x,y=r.ImGui_GetCursorScreenPos(ctx)
  local hit=r.ImGui_InvisibleButton(ctx,id,w,h)
  local hot,down=r.ImGui_IsItemHovered(ctx),r.ImGui_IsItemActive(ctx)
  local dl=r.ImGui_GetWindowDrawList(ctx)
  accent=accent or M.accent()
  local filled=on and not indicator
  if filled and name~='record' then
    -- Keep status red distinct from highly saturated selection colors.
    local function soften(shift)
      local v=(accent>>shift)&255
      return math.floor(v*.78+144*.22+.5)
    end
    accent=(soften(24)<<24)|(soften(16)<<16)|(soften(8)<<8)|255
  end
  M.face(ctx,dl,x,y,w,h,filled,hot,down,accent)
  local ink=filled and 0x14181CFF or (hot and 0xFFFFFFFF or 0xF0F2F4FF)
  if filled then
    ink=contrast_ink(shade(accent,down and .64 or .88))
    if not (name and not label) then
      r.ImGui_DrawList_AddRectFilled(dl,x+w*.32,y+h-px(4),x+w*.68,y+h-px(2),ink,px(1))
    end
  end
  if on and indicator then
    if indicator=='section' then
      r.ImGui_DrawList_AddRectFilled(dl,x+px(2),y+px(4),x+px(5),y+h-px(4),accent,px(1))
    else
      r.ImGui_DrawList_AddRectFilled(dl,x+w*.18,y+h-px(4),x+w*.82,y+h-px(2),accent,px(1))
    end
  end
  local size=name and math.min(px(18),w-4,h-4) or 0
  local tw,th=r.ImGui_CalcTextSize(ctx,label or '')
  local text=label and tw+size+px(10)<=w
  local left=x+(w-size-(text and tw+px(4) or 0))/2
  local cy=y+h/2+(down and 1 or 0)
  local icon_ink=on and indicator and accent or ink
  if not on and not hot and not down then icon_ink=0xD1D5D9FF end
  local drawn=name and M.icon(ctx,name,left,cy-size/2,size,icon_ink)
  if text or not drawn then
    local title=drawn and label or label or name
    if not drawn then
      tw,th=r.ImGui_CalcTextSize(ctx,title)
      if tw>w-3 then
        local next_byte=utf8.offset(title,2) or #title+1
        title=title:sub(1,next_byte-1):upper()
        tw=r.ImGui_CalcTextSize(ctx,title)
      end
    end
    local caption=on and ink or (hot and 0xF2F4F6FF or 0xCFD3D8FF)
    r.ImGui_DrawList_AddText(dl,math.floor((drawn and left+size+px(4) or x+(w-tw)/2)+.5),math.floor(cy-th/2+.5),caption,title)
  end
  if mixed then
    for n=0,2 do
      local start=x+w*(.26+.17*n)
      r.ImGui_DrawList_AddLine(dl,start,y+h-px(3),start+w*.12,y+h-px(3),accent,px(2))
    end
  end
  if hot and (tip or (label and not text)) then r.ImGui_SetTooltip(ctx,require('ReaSpect.widgets.controls').hint(tip or label)) end
  return hit
end
function M.switch(ctx,id,value,mixed,accent)
  local x,y=r.ImGui_GetCursorScreenPos(ctx)
  local w,h=px(32),px(18)
  local hit=r.ImGui_InvisibleButton(ctx,id,w,h)
  local dl=r.ImGui_GetWindowDrawList(ctx)
  r.ImGui_DrawList_AddRectFilled(dl,x,y,x+w,y+h,0x101214FF,h/2)
  r.ImGui_DrawList_AddRectFilled(dl,x+1,y+1,x+w-1,y+h-1,value and (accent or M.accent()) or 0x3A4046FF,h/2)
  local cx=x+(mixed and w/2 or value and w-h/2 or h/2)
  r.ImGui_DrawList_AddCircleFilled(dl,cx,y+h/2,h*.44,0x111518FF,24)
  r.ImGui_DrawList_AddCircleFilled(dl,cx,y+h/2,h*.36,r.ImGui_IsItemHovered(ctx) and 0xFAFAFAFF or 0xC3C8CCFF,24)
  if mixed then r.ImGui_DrawList_AddLine(dl,cx-3,y+h/2,cx+3,y+h/2,0x17191BFF,2) end
  return hit,not value
end
return M
