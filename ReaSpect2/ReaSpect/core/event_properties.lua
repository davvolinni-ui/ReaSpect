-- Session clipboard stores numbers only, never item or take pointers.
local r=reaper
local undo=require('ReaSpect.core.undo')
local curve=require('ReaSpect.widgets.fade_curve')
local controls=require('ReaSpect.widgets.controls')
local M={}
local clipboard
local groups={'Gain and pan','Pitch','Playback rate','Manual fades and shapes'}
local function kind(t)
  return t and (r.TakeIsMIDI(t) and 'midi' or 'audio') or 'empty'
end
local sides={'IN','OUT'}
local function manual(item,side)
  return r.GetMediaItemInfo_Value(item,'D_FADE'..side..'LEN_AUTO')<=0
end
function M.copy(item)
  local t=r.GetActiveTake(item)
  local a={kind=kind(t)}
  if t then
    local function get(key)return r.GetMediaItemTakeInfo_Value(t,key)end
    a.gain,a.pan=math.abs(get('D_VOL')),get('D_PAN')
    a.pitch,a.rate,a.preserve=get('D_PITCH'),get('D_PLAYRATE'),get('B_PPITCH')
  end
  for _,side in ipairs(sides) do
    if manual(item,side) then
      local d,s=curve.read(item,side)
      a[side]={len=r.GetMediaItemInfo_Value(item,'D_FADE'..side..'LEN'),d=d,s=s,
        shape=r.GetMediaItemInfo_Value(item,'C_FADE'..side..'SHAPE')}
    end
  end
  clipboard=a
end
local defaults={gain=1,pan=0,pitch=0,rate=1,preserve=1,
  IN={len=0,d=0,s=0,shape=0},OUT={len=0,d=0,s=0,shape=0}}
-- One scan for both commands. Bits follow the property groups above.
local function masks(item)
  if (math.floor(r.GetMediaItemInfo_Value(item,'C_LOCK'))&1)~=0 then return 0,0 end
  local k=kind(r.GetActiveTake(item))
  local reset=k=='audio' and 7 or k=='midi' and 6 or 0
  local paste=clipboard and clipboard.kind==k and reset or 0
  for _,side in ipairs(sides) do
    if manual(item,side) then
      reset=reset|8
      if clipboard and clipboard[side] then paste=paste|8 end
    end
  end
  return paste,reset
end
local function apply(item,a,g)
  local t=r.GetActiveTake(item)
  local function set(key,v)r.SetMediaItemTakeInfo_Value(t,key,v)end
  if g==1 then
    set('D_VOL',a.gain*(r.GetMediaItemTakeInfo_Value(t,'D_VOL')<0 and -1 or 1))
    set('D_PAN',a.pan)
  elseif g==2 then set('D_PITCH',a.pitch)
  elseif g==3 then
    set('D_PLAYRATE',a.rate)
    if kind(t)=='audio' then set('B_PPITCH',a.preserve) end
  else
    for _,side in ipairs(sides) do
      local key='D_FADE'..side..'LEN'
      if a[side] and manual(item,side) then
        local f=a[side]
        r.SetMediaItemInfo_Value(item,key,math.min(f.len,r.GetMediaItemInfo_Value(item,'D_LENGTH')))
        if curve.modern then curve.set_curve(item,side,f.d,f.s)
        else r.SetMediaItemInfo_Value(item,'C_FADE'..side..'SHAPE',f.shape) end
      end
    end
  end
end
function M.apply(items,reset,chosen)
  local a=reset and defaults or clipboard
  if not a then return end
  undo.wheel_source(false)
  undo.edit(reset and 'Reset event properties' or 'Paste event properties',function()
    for _,item in ipairs(items) do
      local p,q=masks(item)
      local allowed=reset and q or p
      for g=1,#groups do
        if chosen[g] and (allowed & (1<<(g-1)))~=0 then apply(item,a,g) end
      end
    end
    r.UpdateArrange()
  end)
end
local chosen={}
function M.menu(ctx,items,open)
  if open then
    chosen={true,true,true,true}
    r.ImGui_OpenPopup(ctx,'##event_properties')
  end
  if not r.ImGui_BeginPopup(ctx,'##event_properties') then return end
  r.ImGui_Text(ctx,('%d selected on this track'):format(#items))
  if #items==1 then
    if r.ImGui_MenuItem(ctx,'Copy event properties') then M.copy(items[1]) end
  else r.ImGui_TextDisabled(ctx,'Select one event to copy') end
  r.ImGui_Separator(ctx)
  local hist,pc,rc={},{0,0,0,0},{0,0,0,0}
  for _,item in ipairs(items) do
    local p,q=masks(item)
    local key=p|(q<<4)
    hist[key]=(hist[key] or 0)+1
  end
  for key,n in pairs(hist) do
    for g=1,#groups do
      local bit=1<<(g-1)
      if key&bit~=0 then pc[g]=pc[g]+n end
      if (key>>4)&bit~=0 then rc[g]=rc[g]+n end
    end
  end
  local paste,reset,selected=0,0,0
  local show_counts=false
  for g=1,#groups do
    if rc[g]~=#items or (clipboard and pc[g]~=#items) then show_counts=true end
  end
  r.ImGui_TextDisabled(ctx,show_counts and (clipboard and 'Eligible events · Paste / Reset' or 'Eligible events · Reset') or 'Choose what to paste or reset')
  for g,label in ipairs(groups) do
    local suffix=''
    if show_counts then suffix=clipboard and ('   %d / %d'):format(pc[g],rc[g]) or ('   %d'):format(rc[g]) end
    local changed,value=r.ImGui_Checkbox(ctx,label..suffix..'###property_'..g,chosen[g])
    if changed then chosen[g]=value end
    if chosen[g] then selected=selected|(1<<(g-1)) end
  end
  for key,n in pairs(hist) do
    if key&selected~=0 then paste=paste+n end
    if (key>>4)&selected~=0 then reset=reset+n end
  end
  r.ImGui_Separator(ctx)
  if clipboard then
    r.ImGui_TextDisabled(ctx,'Copied from '..clipboard.kind..' event')
    if paste>0 then
      if r.ImGui_MenuItem(ctx,'Paste properties · '..paste) then M.apply(items,false,chosen) end
    else r.ImGui_TextDisabled(ctx,'No compatible paste targets') end
  else r.ImGui_TextDisabled(ctx,'Copy an event before pasting') end
  if reset>0 then
    if r.ImGui_MenuItem(ctx,'Reset properties · '..reset) then M.apply(items,true,chosen) end
    if r.ImGui_IsItemHovered(ctx) then
      r.ImGui_SetTooltip(ctx,'Checked groups only. Reset uses 0 dB, centered pan, zero pitch, 1x rate,\nPreserve pitch on for audio, and zero-length linear manual fades.')
    end
  elseif selected==0 then r.ImGui_TextDisabled(ctx,'Choose at least one group')
  else r.ImGui_TextDisabled(ctx,'No unlocked targets for these groups') end
  r.ImGui_TextDisabled(ctx,'Skips locked events and automatic fades')
  r.ImGui_TextDisabled(ctx,'Take settings paste to matching media only')
  controls.capture_popup_wheel(ctx)
  r.ImGui_EndPopup(ctx)
end
return M
