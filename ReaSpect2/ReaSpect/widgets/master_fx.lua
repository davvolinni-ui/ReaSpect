local r=reaper
local M={}
local section,key='ReaSpect2','master_fx_pins'
local pins,rows={},{}
local function is_bypass(track,fx,param)
  if r.TrackFX_GetParamFromIdent and r.TrackFX_GetParamFromIdent(track,fx,':bypass')==param then return true end
  local ok,label=r.TrackFX_GetParamName(track,fx,param)
  return ok and label:lower()=='bypass'
end
local function is_toggle(track,fx,param)
  if not r.TrackFX_GetParameterStepSizes then return false end
  local ok,_,_,_,toggle=r.TrackFX_GetParameterStepSizes(track,fx,param)
  return ok and toggle==true
end
local function save()
  local data={}
  for _,p in ipairs(pins) do
    data[#data+1]=p.guid..':'..p.param..':'..p.reset
  end
  r.SetProjExtState(0,section,key,table.concat(data,';'))
  r.MarkProjectDirty(0)
end

-- Resolve GUIDs anew so moving an insert cannot retarget a live control.
function M.prepare()
  pins,rows={},{}
  if not r.GetProjExtState or not r.TrackFX_GetFXGUID then return 0 end
  local _,data=r.GetProjExtState(0,section,key)
  if not data or data=='' then return 0 end
  local track=r.GetMasterTrack(0)
  if not track then return 0 end
  local indices={}
  for i=0,r.TrackFX_GetCount(track)-1 do
    local guid=r.TrackFX_GetFXGUID(track,i)
    if guid then indices[guid]=i end
  end
  for guid,index,v in data:gmatch('([^;:]+):(%d+):([^;]+)') do
    local p={guid=guid,param=tonumber(index),reset=tonumber(v),fx=indices[guid]}
    if p.reset then
      pins[#pins+1]=p
      if p.fx and p.param<r.TrackFX_GetNumParams(track,p.fx) then
        p.bypass=is_bypass(track,p.fx,p.param)
        p.switch=p.bypass or is_toggle(track,p.fx,p.param)
        rows[#rows+1]=p
      end
    end
  end
  return #rows,#rows==1 and rows[1].switch
end

local function name(track,fx,param)
  local ok,s=r.TrackFX_GetParamName(track,fx,param)
  return ok and s~='' and s or 'Parameter '..(param+1)
end

local function choices(ctx,track,fx,guid,first,last)
  for j=first,last do
    local found
    for i,p in ipairs(pins) do
      if p.guid==guid and p.param==j then found=i;break end
    end
    if r.ImGui_MenuItem(ctx,name(track,fx,j)..'##param'..j,'',found~=nil) then
      if found then table.remove(pins,found)
      else pins[#pins+1]={guid=guid,param=j,reset=r.TrackFX_GetParamNormalized(track,fx,j)} end
      save()
    end
  end
end

function M.menu(ctx,track,settings_menu)
  if not r.ImGui_BeginPopup then return end
  if r.ImGui_IsItemClicked(ctx,1) then r.ImGui_OpenPopup(ctx,'##masterpins') end
  if r.ImGui_BeginPopup(ctx,'##masterpins') then
    if settings_menu then settings_menu(ctx) end
    if r.ImGui_MenuItem(ctx,'Open master FX chain') then r.TrackFX_Show(track,0,1) end
    r.ImGui_Separator(ctx)
    local n=r.TrackFX_GetCount(track)
    r.ImGui_TextDisabled(ctx,n==0 and 'No master FX' or 'Show below master meter')
    for i=0,n-1 do
      local _,title=r.TrackFX_GetFXName(track,i,'')
      local guid=r.TrackFX_GetFXGUID(track,i)
      if guid and r.ImGui_BeginMenu(ctx,(i+1)..'. '..title) then
        local count=r.TrackFX_GetNumParams(track,i)
        for first=0,count-1,32 do
          local last=math.min(first+31,count-1)
          if count<=32 then choices(ctx,track,i,guid,first,last)
          elseif r.ImGui_BeginMenu(ctx,(first+1)..' – '..(last+1)) then
            choices(ctx,track,i,guid,first,last)
            r.ImGui_EndMenu(ctx)
          end
        end
        r.ImGui_EndMenu(ctx)
      end
    end
    if #pins>0 and r.ImGui_MenuItem(ctx,'Clear all pins') then pins={};save() end
    r.ImGui_EndPopup(ctx)
  end

end

-- Query the display curve without auditioning intermediate values on the bus.
local function db_scale(track,fx,j,label,display,value)
  local named=label:lower():find('%f[%a]db%f[%A]')~=nil
  local function parse(s,allow_number)
    s=(s or ''):lower():gsub('%s+','')
    if s:sub(-2)=='db' then s=s:sub(1,-3)
    elseif not allow_number then return end
    if s=='-inf' or s=='-∞' then return -math.huge end
    return tonumber(s)
  end
  local shown=parse(display,named)
  local function at(v)
    if not r.TrackFX_FormatParamValueNormalized then return end
    local ok,s=r.TrackFX_FormatParamValueNormalized(track,fx,j,v)
    if ok then return parse(s,named or shown~=nil) end
  end
  local current=at(value)
  -- Prefer the formatted curve. JSFX can have an asymmetric midpoint.
  if not current and shown and r.TrackFX_GetParam then
    local raw,lo,hi=r.TrackFX_GetParam(track,fx,j)
    if hi>lo and (lo<0 or hi>1) and math.abs(raw-shown)<.051
      and math.abs((raw-lo)/(hi-lo)-value)<.00001 then
      return function(v) return lo+v*(hi-lo) end
    end
    return
  end
  local a,b=at(0),at(1)
  if not current or not a or not b or a==b then return end
  if current<math.min(a,b) or current>math.max(a,b) then return end
  return at
end

local function resolve(at,target,clamp)
  local a,b=at(0),at(1)
  if not clamp and (target<math.min(a,b) or target>math.max(a,b)) then return end
  if target<=math.min(a,b) then return a<b and 0 or 1 end
  if target>=math.max(a,b) then return a<b and 1 or 0 end
  local lo,hi=0,1
  for _=1,32 do
    local mid=(lo+hi)/2
    local n=at(mid)
    if not n then return end
    if n==target then return mid end
    if (n<target)==(a<b) then lo=mid else hi=mid end
  end
  return (lo+hi)/2
end

local draft
local function pin_menu(ctx,id,p,label,value,set,at,reset_text,right,exact)
  local menu,edit=id..'_menu',id..'_entry'
  local unit=at and 'dB' or '%'
  local current=at and at(value) or value*100
  if right then r.ImGui_OpenPopup(ctx,menu) end
  if r.ImGui_BeginPopup(ctx,menu) then
    r.ImGui_TextDisabled(ctx,label)
    if r.ImGui_MenuItem(ctx,'Reset to saved value',reset_text) then
      if p.switch then set(p.reset>=.5 and 100 or 0) else set(p.reset*100) end
    end
    if r.ImGui_MenuItem(ctx,'Set current value as default') then
      p.reset=value
      save()
    end
    if not p.switch and r.ImGui_MenuItem(ctx,'Enter exact value ('..unit..')…') then exact=true end
    r.ImGui_Separator(ctx)
    if r.ImGui_MenuItem(ctx,'Unpin parameter') then
      for i,item in ipairs(pins) do
        if item==p then table.remove(pins,i);save();break end
      end
    end
    r.ImGui_EndPopup(ctx)
  end
  if exact then
    draft={id=id,text=('%.9g'):format(current),unit=unit}
    r.ImGui_OpenPopup(ctx,edit)
  end
  if r.ImGui_BeginPopup(ctx,edit) then
    if not draft or draft.id~=id or draft.unit~=unit then
      r.ImGui_CloseCurrentPopup()
    else
      r.ImGui_Text(ctx,label..' • '..unit)
      if r.ImGui_IsWindowAppearing(ctx) then r.ImGui_SetKeyboardFocusHere(ctx) end
      r.ImGui_SetNextItemWidth(ctx,150)
      local _,text=r.ImGui_InputText(ctx,'##exact',draft.text,
        r.ImGui_InputTextFlags_AutoSelectAll and r.ImGui_InputTextFlags_AutoSelectAll() or 0)
      local enter=r.ImGui_IsKeyPressed(ctx,r.ImGui_Key_Enter(),false)
      draft.text=text
      if r.ImGui_Button(ctx,'Apply') or enter then
        local n=tonumber(text)
        local target
        if n and math.abs(n)<math.huge then
          if at then target=resolve(at,n,false)
          elseif n>=0 and n<=100 then target=n/100 end
        end
        if target then
          if n~=current then set(target*100) end
          r.ImGui_CloseCurrentPopup()
        else draft.error=true end
      end
      r.ImGui_SameLine(ctx)
      if r.ImGui_Button(ctx,'Cancel') then r.ImGui_CloseCurrentPopup() end
      if draft.error then r.ImGui_TextDisabled(ctx,'Enter a number within the parameter range.') end
    end
    r.ImGui_EndPopup(ctx)
  end
end

local function switch_state(p,value)
  if p.bypass then return value>=.5 and 'Bypassed' or 'Active' end
  return value>=.5 and 'On' or 'Off'
end

local function switch_row(ctx,id,p,title,value,set)
  local theme=require('ReaSpect.core.theme')
  local px=theme.px
  local x,y=r.ImGui_GetCursorScreenPos(ctx)
  local width=math.max(1,r.ImGui_GetContentRegionAvail(ctx) or 1)
  local h=r.ImGui_GetTextLineHeight(ctx)
  local enabled=value>=.5
  local state=switch_state(p,value)
  local short=title:gsub('^%w+:%s*',''):gsub('%s+%b()$','')
  local label=p.bypass and (short~='' and short or 'FX') or name(track,p.fx,p.param)
  local caption=(p.fx+1)..'. '..label
  local w=math.min(width,math.max(r.ImGui_CalcTextSize(ctx,p.bypass and 'Bypassed' or 'Off')+px(12),width*.32))
  local left=x+width-w
  local dl=r.ImGui_GetWindowDrawList(ctx)
  if left>x+px(4) then
    r.ImGui_DrawList_PushClipRect(dl,x,y,left-px(4),y+h,true)
    r.ImGui_DrawList_AddText(dl,x,y,theme.ink and theme.ink.label or theme.colors.text,caption)
    r.ImGui_DrawList_PopClipRect(dl)
  end
  r.ImGui_SetCursorScreenPos(ctx,left,y)
  if r.ImGui_InvisibleButton(ctx,id,w,h) then set(enabled and 0 or 100) end
  local hover=r.ImGui_IsItemHovered(ctx)
  local bg=hover and 0x49545DFF or 0x323B43FF
  if enabled then
    bg=p.bypass and (hover and 0xF3CB80FF or 0xE4B562FF) or (hover and 0xC0B2EFFF or 0xAC99E4FF)
  end
  r.ImGui_DrawList_AddRectFilled(dl,left,y,x+width,y+h,bg,px(3))
  local tw=r.ImGui_CalcTextSize(ctx,state)
  r.ImGui_DrawList_PushClipRect(dl,left,y,x+width,y+h,true)
  r.ImGui_DrawList_AddText(dl,left+(w-tw)/2,y,enabled and 0x191B1DFF or (hover and 0xF2F4F6FF or 0xCFD3D8FF),state)
  r.ImGui_DrawList_PopClipRect(dl)
  local reset=switch_state(p,p.reset)
  if hover then r.ImGui_SetTooltip(ctx,title..' • '..caption..' • Saved reset: '..reset..'\nClick to toggle • Right-click for options') end
  pin_menu(ctx,id,p,caption,value,set,nil,reset,r.ImGui_IsItemClicked(ctx,1),false)
end

local touch
function M.finish_drag(force)
  local p=touch
  if p and p.wheel_until and not force then return end
  touch=nil
  if not p or (r.ValidatePtr and not r.ValidatePtr(p.track,'MediaTrack*')) then return end
  for i=0,r.TrackFX_GetCount(p.track)-1 do
    if r.TrackFX_GetFXGUID(p.track,i)==p.guid then
      r.TrackFX_EndParamEdit(p.track,i,p.param)
      return
    end
  end
end

local function reading(track,fx,param)
  if not r.GetFXEnvelope or not r.GetSetEnvelopeInfo_String then return false end
  local env=r.GetFXEnvelope(track,fx,param,false)
  if not env then return false end
  local ok,active=r.GetSetEnvelopeInfo_String(env,'ACTIVE','',false)
  local mode=r.GetGlobalAutomationOverride()
  if mode<0 then mode=r.GetTrackAutomationMode(track) end
  return ok and active=='1' and mode<2
end

local function writing(track,fx,j)
  if not r.GetPlayState or r.GetPlayState()&1==0 then return false end
  local mode=r.GetGlobalAutomationOverride()
  if mode<0 then mode=r.GetTrackAutomationMode(track) end
  if mode<2 or mode>4 then return false end
  local env=r.GetFXEnvelope(track,fx,j,false)
  if not env then return false end
  local _,active=r.GetSetEnvelopeInfo_String(env,'ACTIVE','',false)
  local _,armed=r.GetSetEnvelopeInfo_String(env,'ARM','',false)
  return active=='1' and armed=='1'
end

local function clap_writing(track,fx,j)
  if not writing(track,fx,j) then return false end
  local ok,kind=r.TrackFX_GetNamedConfigParm(track,fx,'fx_type')
  return ok and kind:match('^CLAP')
end

-- CLAP reports the previous audio block's value to the envelope writer.
-- Confirm the last movement once after the plugin has consumed it.
function M.poll()
  local p=touch
  if p and p.wheel_until and (r.time_precise()>=p.wheel_until
    or p.track~=r.GetMasterTrack(0) or r.TrackFX_GetFXGUID(p.track,p.fx)~=p.guid
    or not writing(p.track,p.fx,p.param)) then
    M.finish_drag(true)
    return
  end
  if not p or not p.pending then return end
  if p.track~=r.GetMasterTrack(0) or r.TrackFX_GetFXGUID(p.track,p.fx)~=p.guid
    or not clap_writing(p.track,p.fx,p.param) or r.time_precise()>p.deadline then
    p.pending=nil
    return
  end
  local v=r.TrackFX_GetParamNormalized(p.track,p.fx,p.param)
  if math.abs(v-p.pending)<.00001 then
    p.pending=nil
    r.TrackFX_SetParamNormalized(p.track,p.fx,p.param,v)
  end
end

function M.draw(ctx,track,count)
  if count==0 then return end
  local prop=require('ReaSpect.widgets.property')
  local undo=require('ReaSpect.core.undo')
  for i=1,count do
    local p=rows[i]
    local fx,j=p.fx,p.param
    local value=r.TrackFX_GetParamNormalized(track,fx,j)
    local ok,s=r.TrackFX_GetFormattedParamValue(track,fx,j)
    local _,title=r.TrackFX_GetFXName(track,fx,'')
    local id='##master'..p.guid..':'..j
    local locked=reading(track,fx,j)
    local function set(v,dragging,wheeling)
      if track~=r.GetMasterTrack(0) or r.TrackFX_GetFXGUID(track,fx)~=p.guid then return end
      if locked then return end
      local burst=wheeling and writing(track,fx,j)
      if touch and (touch.id~=id or touch.track~=track or
          not (burst and touch.wheel_until or dragging and not touch.wheel_until)) then
        M.finish_drag(true)
      end
      undo.edit('Adjust master FX parameter',function()
        r.TrackFX_SetParamNormalized(track,fx,j,math.max(0,math.min(1,v/100)))
        if dragging or burst then
          touch={track=track,guid=p.guid,param=j,id=id,fx=fx}
          if burst then touch.wheel_until=r.time_precise()+.25 end
          if clap_writing(track,fx,j) then
            touch.pending=v/100
            touch.deadline=r.time_precise()+.2
          end
        else r.TrackFX_EndParamEdit(track,fx,j) end
      end,id,undo.fx_settle)
    end
    if locked then title=title..' • Automation read (locked)' end
    if p.switch then
      switch_row(ctx,id,p,title,value,set)
      goto next_pin
    end
    local label=name(track,fx,j)
    local at=db_scale(track,fx,j,label,ok and s,value)
    local function formatted(v)
      local n=at and at(v)
      if n then return ('%.2f dB'):format(n) end
      return ('%.3f %%'):format(v*100)
    end
    local reset_text=formatted(p.reset)
    local function menu(right,exact)
      pin_menu(ctx,id,p,label,value,set,at,reset_text,right,exact)
    end
    local function wheel(delta)
      local current=at and at(value)
      local target=current and current~=-math.huge and resolve(at,current+delta,true) or (value+delta/100)
      target=math.max(0,math.min(1,target))
      if target~=value then set(target*100,false,true) end
    end
    prop.fx_slider(ctx,label,id,value*100,set,at and formatted(value) or (ok and s~='' and s or nil),
      p.reset*100,title..' • Saved reset: '..reset_text..' • Right-click for options',wheel,
      #rows>1 and ((fx+1)..'. '..label) or nil,menu,locked)
    ::next_pin::
  end
end
return M
