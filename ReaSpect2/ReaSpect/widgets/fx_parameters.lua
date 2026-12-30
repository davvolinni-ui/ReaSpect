local controls = require('ReaSpect.widgets.controls')
local prop = require('ReaSpect.widgets.property')
local undo = require('ReaSpect.core.undo')
local M = {}
local pending = {}
local add_action

local function current_project()
  return reaper.EnumProjects and reaper.EnumProjects(-1, '') or 0
end

local function finite(value)
  return type(value)=='number' and value==value and value~=math.huge and value~=-math.huge
end

local function capture(track, fx, param, project)
  if not track or not finite(fx) or fx<0 or not finite(param) or param<0 then return end
  if reaper.ValidatePtr2 and not reaper.ValidatePtr2(project,track,'MediaTrack*') then return end
  if not (reaper.TrackFX_GetFXGUID and reaper.TrackFX_GetNumParams) then return end
  local guid=reaper.TrackFX_GetFXGUID(track,fx)
  if not guid or guid=='' or param>=reaper.TrackFX_GetNumParams(track,fx) then return end
  local ident
  if reaper.TrackFX_GetParamIdent then
    local ok,value=reaper.TrackFX_GetParamIdent(track,fx,param)
    if ok then ident=value end
  end
  return {track=track,fx=fx,param=param,project=project,guid=guid,ident=ident}
end

local function valid(ref)
  if not ref or current_project()~=ref.project then return false end
  local now=capture(ref.track,ref.fx,ref.param,ref.project)
  return now and now.guid==ref.guid and now.ident==ref.ident or false
end

local function touched(track,project)
  if not reaper.GetTouchedOrFocusedFX then return end
  local ok,track_index,item_index,_,fx,param=reaper.GetTouchedOrFocusedFX(0)
  if not ok or item_index~=-1 then return end
  local owner=track_index==-1 and reaper.GetMasterTrack(project) or reaper.GetTrack(project,track_index)
  if owner~=track then return end
  return capture(track,fx,param,project)
end

local function same_parameter(a,b)
  return a and b and a.project==b.project and a.track==b.track and a.fx==b.fx
    and a.guid==b.guid and a.param==b.param and a.ident==b.ident
end

local function assigned(ref)
  for index=0,reaper.CountTCPFXParms(ref.project,ref.track)-1 do
    local ok,fx,param=reaper.GetTCPFXParm(ref.project,ref.track,index)
    if ok and fx==ref.fx and param==ref.param then return true end
  end
  return false
end

local function track_control_action()
  if add_action~=nil then return add_action or nil end
  add_action=false
  if not (reaper.SectionFromUniqueID and reaper.kbd_enumerateActions and reaper.Main_OnCommandEx) then return end
  -- Ask REAPER for the native action instead of relying on a guessed command ID.
  local name='FX: Show/hide track control for last touched FX parameter'
  local localized=reaper.LocalizeString and reaper.LocalizeString(name,'actions',0) or name
  local section=reaper.SectionFromUniqueID(0)
  if not section then return end
  for index=0,65535 do
    local command,label=reaper.kbd_enumerateActions(section,index)
    if not command or command==0 then break end
    if label==name or label==localized then add_action=command;return command end
  end
end

local function parameter_name(ref)
  local ok,name=reaper.TrackFX_GetParamName(ref.track,ref.fx,ref.param)
  return ok and name~='' and name or ('Parameter '..(ref.param+1))
end

local function effect_name(ref)
  local ok,name=reaper.TrackFX_GetFXName(ref.track,ref.fx)
  local result=ok and name~='' and name or ('FX '..(ref.fx+1))
  result=result:gsub('^[^:]+:%s*','')
  return result
end

local function fit(ctx,text,width)
  if not reaper.ImGui_CalcTextSize then return text end
  while #text>0 and reaper.ImGui_CalcTextSize(ctx,text)>width do
    local last=utf8.offset(text,-1)
    text=text:sub(1,(last or #text)-1)
  end
  return text
end

local function default_value(ref)
  if not reaper.TrackFX_GetNamedConfigParm then return end
  -- Native normalized plug-in defaults are optional; 0 or 0.5 is not a default.
  local ok,value=reaper.TrackFX_GetNamedConfigParm(ref.track,ref.fx,'param.'..ref.param..'.default_value')
  value=tonumber(value)
  if ok and finite(value) and value>=0 and value<=1 then return value end
end

local function envelope_supported(ref)
  if (ref.fx&0x1000000)~=0 then return false end
  if not (reaper.GetFXEnvelope and reaper.GetSetEnvelopeInfo_String) then return false end
  if reaper.TrackFX_GetNamedConfigParm then
    local ok,value=reaper.TrackFX_GetNamedConfigParm(ref.track,ref.fx,'param.'..ref.param..'.automatable')
    if ok and tonumber(value)==0 then return false end
  end
  return true
end

local function envelope_visible(ref)
  local env=reaper.GetFXEnvelope(ref.track,ref.fx,ref.param,false)
  if not env then return false end
  local ok,value=reaper.GetSetEnvelopeInfo_String(env,'VISIBLE','',false)
  if not ok then return nil end
  local readable,active=reaper.GetSetEnvelopeInfo_String(env,'ACTIVE','',false)
  return value=='1',env,readable and active or nil
end

local function refresh()
  if reaper.TrackList_AdjustWindows then reaper.TrackList_AdjustWindows(false) end
  if reaper.UpdateArrange then reaper.UpdateArrange() end
end

-- Only offer native units when the plug-in can format arbitrary values
-- without moving the live parameter. Other controls use explicit percent.
local function numeric_entry(ref)
  local r=reaper
  local value=r.TrackFX_GetParamNormalized(ref.track,ref.fx,ref.param)
  local function display(v)
    if not r.TrackFX_FormatParamValueNormalized then return end
    local ok,s=r.TrackFX_FormatParamValueNormalized(ref.track,ref.fx,ref.param,v)
    if not ok then return end
    local n,unit=s:match('^%s*([+-]?%d+%.?%d*)%s*(.-)%s*$')
    return tonumber(n),unit
  end
  local a,unit=display(0)
  local b,last=display(1)
  local current,u=display(value)
  local native=a and b and current and a~=b and unit==last and unit==u
    and current>=math.min(a,b) and current<=math.max(a,b)
  local label=native and (unit~='' and 'Value ('..unit..')' or 'Value') or 'Normalized % (0–100)'
  local ok,input=r.GetUserInputs(parameter_name(ref),1,label,tostring(native and current or value*100))
  local requested=ok and tonumber(input)
  if not finite(requested) or not valid(ref) then return end
  local target=requested/100
  if native then
    if requested==current then return end
    local lo,hi=0,1
    for i=1,28 do
      target=(lo+hi)/2
      local n,suffix=display(target)
      if not n or suffix~=unit then return end
      if n==requested then break end
      if (n<requested)==(a<b) then lo=target else hi=target end
    end
  end
  if target<0 or target>1 or (native and (requested<math.min(a,b) or requested>math.max(a,b))) then
    r.ShowMessageBox('Value outside the parameter range.',parameter_name(ref),0)
    return
  end
  undo.edit('Set '..parameter_name(ref),function()
    r.TrackFX_SetParamNormalized(ref.track,ref.fx,ref.param,target)
    r.TrackFX_EndParamEdit(ref.track,ref.fx,ref.param)
  end)
end
function M.process()
  local jobs=pending
  pending={}
  for _,job in ipairs(jobs) do
    local ref=job.ref
    if valid(ref) then
      if job.kind=='enter' then numeric_entry(ref)
      elseif job.kind=='add' then
        -- The action is global-last-touched. Revalidate immediately before it
        -- runs, and skip already assigned controls so a double click cannot hide one.
        local now=touched(ref.track,ref.project)
        if same_parameter(ref,now) and not assigned(ref) and track_control_action() then
          undo.edit('Show FX parameter in track controls',function()
            reaper.Main_OnCommandEx(track_control_action(),0,ref.project)
            refresh()
          end)
        end
      elseif job.kind=='remove' and assigned(ref) and track_control_action() then
        undo.edit('Remove FX parameter from track controls',function()
          -- REAPER's toggle targets only the last touch. Never retarget by
          -- writing a value during playback or in an automation write mode.
          if not same_parameter(ref,touched(ref.track,ref.project)) then
            local mode=reaper.GetGlobalAutomationOverride()
            if mode<0 then mode=reaper.GetTrackAutomationMode(ref.track) end
            if reaper.GetPlayState()~=0 or mode>=2 then
              reaper.ShowMessageBox('Touch this parameter first, then click Remove again.','ReaSpect2',0)
              return
            end
            local value=reaper.TrackFX_GetParamNormalized(ref.track,ref.fx,ref.param)
            if not finite(value) then return end
            reaper.TrackFX_SetParamNormalized(ref.track,ref.fx,ref.param,value)
            reaper.TrackFX_EndParamEdit(ref.track,ref.fx,ref.param)
          end
          if same_parameter(ref,touched(ref.track,ref.project)) and assigned(ref) then
            reaper.Main_OnCommandEx(track_control_action(),0,ref.project)
            refresh()
          end
        end)
      elseif job.kind=='active' and envelope_supported(ref) then
        local env=reaper.GetFXEnvelope(ref.track,ref.fx,ref.param,false)
        if not env and not job.env then
          undo.edit('Enable '..parameter_name(ref)..' automation',function()
            local created=reaper.GetFXEnvelope(ref.track,ref.fx,ref.param,true)
            if created then
              reaper.GetSetEnvelopeInfo_String(created,'VISIBLE','0',true)
              refresh()
            end
          end)
        elseif env and env==job.env then
          local ok,current=reaper.GetSetEnvelopeInfo_String(env,'ACTIVE','',false)
          if ok and current==job.previous then
            local bypass=current=='1'
            undo.edit((bypass and 'Bypass ' or 'Enable ')..parameter_name(ref)..' envelope',function()
              local known,shown=reaper.GetSetEnvelopeInfo_String(env,'VISIBLE','',false)
              reaper.GetSetEnvelopeInfo_String(env,'ACTIVE',bypass and '0' or '1',true)
              -- REAPER can reveal a hidden lane when enabling automation.
              if known then reaper.GetSetEnvelopeInfo_String(env,'VISIBLE',shown,true) end
              refresh()
            end)
          end
        end
      elseif job.kind=='envelope' and envelope_supported(ref) then
        undo.edit(job.visible and 'Show FX parameter envelope' or 'Hide FX parameter envelope',function()
          local env=reaper.GetFXEnvelope(ref.track,ref.fx,ref.param,false)
          -- create=true also unbypasses existing envelopes. Never pass it for an
          -- existing envelope: visibility must preserve bypass, arm and points.
          if not env and job.visible then
            env=reaper.GetFXEnvelope(ref.track,ref.fx,ref.param,true)
            if env then
              -- Showing a new lane must not take control from the slider.
              reaper.GetSetEnvelopeInfo_String(env,'ACTIVE','0',true)
            end
          end
          if env then
            reaper.GetSetEnvelopeInfo_String(env,'VISIBLE',job.visible and '1' or '0',true)
            refresh()
          end
        end)
      end
    end
  end
end

-- Use the hit rectangle for input. A plug-in's display string can contain
-- percentages, units or names and must never control numeric precision.
local art=require('ReaSpect.widgets.mixer_art')
local function parameter_slider(ctx,id,width,value,reading)
  local r=reaper
  local height=r.ImGui_GetFrameHeight(ctx)
  local x,y=r.ImGui_GetCursorScreenPos(ctx)
  r.ImGui_InvisibleButton(ctx,id,width,height)
  local held=not reading and r.ImGui_IsItemActive(ctx)
  local out=value
  if held then
    local mouse=r.ImGui_GetMousePos(ctx)
    out=math.max(0,math.min(1,(mouse-x-3)/(width-6)))
  end
  local dl=r.ImGui_GetWindowDrawList(ctx)
  local rect=r.ImGui_DrawList_AddRectFilled
  local accent=require('ReaSpect.widgets.hardware').accent()
  local pos=x+3+out*(width-6)
  rect(dl,x,y,x+width,y+height,0x171B20FF,3)
  rect(dl,x,y,pos,y+height,(accent&0xFFFFFF00)|(held and 0xED or 0xC0),3)
  local marker=math.min(3,math.max(1.5,height*.075))
  rect(dl,pos-marker,y+2,pos+marker,y+height-2,0xFFFFFFFF,1)
  return held and out~=value,out
end

local function draw_parameter(ctx,ref,index)
  local r=reaper
  local hw=require('ReaSpect.widgets.hardware')
  local name=parameter_name(ref)
  local effect=effect_name(ref):gsub(' %(Cockos%)$','')
  local title=effect..' · '..name
  local width=r.ImGui_GetContentRegionAvail(ctx)
  if width<24 then return end
  local suffix=tostring(ref.project)..':'..tostring(ref.track)..':'..ref.guid..':'..ref.param..':'..index
  local value=r.TrackFX_GetParamNormalized(ref.track,ref.fx,ref.param)
  if not finite(value) then return end
  local ok,formatted=r.TrackFX_GetFormattedParamValue(ref.track,ref.fx,ref.param)
  if ok and tonumber(formatted) and r.TrackFX_FormatParamValueNormalized then
    local supported,full=r.TrackFX_FormatParamValueNormalized(ref.track,ref.fx,ref.param,value)
    if supported and full and full~='' then formatted=full end
  end
  if not ok or not formatted or formatted=='' then formatted=string.format('%.3f',value) end
  local visible,env,active
  if envelope_supported(ref) then visible,env,active=envelope_visible(ref) end
  local height=r.ImGui_GetFrameHeight(ctx)
  local theme=require('ReaSpect.core.theme')
  local ink_text=theme.colors.text or 0xE0E4E8FF
  local remove=track_control_action()
  local automated=active=='1'
  local mode=r.GetGlobalAutomationOverride and r.GetGlobalAutomationOverride() or -1
  if mode<0 then mode=r.GetTrackAutomationMode and r.GetTrackAutomationMode(ref.track) or 0 end
  -- Read modes restore the envelope value on release. Leave REAPER's
  -- touch, latch and write gestures available to automation users.
  local reading=automated and mode<2
  local manual_tip='Automation is reading this envelope. Click the curve for manual control.'
  if index>0 then r.ImGui_Separator(ctx) end

  -- A single header row with three equal button rectangles. Draw glyphs
  -- relative to the submitted rectangles, independent of text baselines.
  local gap=math.max(2,math.floor(height*.14))
  local side=math.min(math.floor(height),math.max(1,math.floor((width-2*gap)/3)))
  local room=math.floor(width-3*side-3*gap)
  if room>0 then
    local x,y=r.ImGui_GetCursorScreenPos(ctx)
    r.ImGui_Dummy(ctx,room,side)
    local dl=r.ImGui_GetWindowDrawList(ctx)
    local prefix=effect..' · '
    local tw,th=r.ImGui_CalcTextSize(ctx,prefix)
    local top=y+(side-th)/2
    if tw+r.ImGui_CalcTextSize(ctx,name)<=room then
      r.ImGui_DrawList_AddText(dl,x,top,(ink_text&0xFFFFFF00)|0xAB,prefix)
      x=x+tw;room=room-tw
    end
    r.ImGui_DrawList_AddText(dl,x,top,theme.ink and theme.ink.label or ink_text,fit(ctx,name,room))
    prop.tooltip(ctx,title)
    r.ImGui_SameLine(ctx,0,gap)
  end
  local function icon(kind,on,enabled,tip)
    local hit=r.ImGui_Button(ctx,'##fx_'..kind..'_'..suffix,side,side)
    local x,y=r.ImGui_GetItemRectMin(ctx)
    local dl=r.ImGui_GetWindowDrawList(ctx)
    local cx,cy,u=x+side/2,y+side/2,side/22
    local ink=not enabled and 0x83898D88
      or on and (kind=='automation' and art.accent(art.presets[1].accent) or hw.accent())
      or kind=='remove' and r.ImGui_IsItemHovered(ctx) and 0xFF7777FF
      or kind=='remove' and ink_text or (theme.is_light and 0x646C75FF or 0x959DA6FF)
    local function line(a,b,c,d)
      r.ImGui_DrawList_AddLine(dl,cx+a*u,cy+b*u,cx+c*u,cy+d*u,ink,math.max(1,1.6*u))
    end
    if kind=='eye' then
      for _,sign in ipairs({-1,1}) do
        line(-7,0,-4,3*sign);line(-4,3*sign,0,4*sign)
        line(0,4*sign,4,3*sign);line(4,3*sign,7,0)
      end
      r.ImGui_DrawList_AddCircleFilled(dl,cx,cy,2*u,ink,12)
      if not on then line(-6,6,6,-6) end
    elseif kind=='automation' then
      if not hw.icon(ctx,'automation',cx-8*u,cy-8*u,16*u,ink) then
        line(-7,4,-3,4);line(-3,4,3,-4);line(3,-4,7,-4)
      end
    else
      line(-5,-5,5,5);line(-5,5,5,-5)
    end
    prop.tooltip(ctx,enabled and tip or 'Unavailable for this parameter')
    return hit and enabled
  end
  if icon('eye',visible,visible~=nil,not env and 'Show new envelope with manual control'
    or visible and 'Hide lane without changing automation' or 'Show envelope lane') then
    pending[#pending+1]={kind='envelope',ref=ref,visible=not visible}
  end
  r.ImGui_SameLine(ctx,0,gap)
  if icon('automation',automated,visible~=nil and (not env or active~=nil),
    automated and 'Bypass automation for manual control' or 'Enable automation without showing the lane') then
    pending[#pending+1]={kind='active',ref=ref,env=env,previous=active}
  end
  r.ImGui_SameLine(ctx,0,gap)
  if icon('remove',false,remove,'Remove track control. Keep the FX and envelope.') then
    pending[#pending+1]={kind='remove',ref=ref}
  end
  local readout=math.min(width,math.max(height*3,r.ImGui_CalcTextSize(ctx,'-00.00 dB')+8))
  local inline=width>=readout+48
  local slider_width=inline and width-readout-4 or width
  local changed,out=parameter_slider(ctx,'##fxparam_'..suffix,slider_width,value,reading)
  local wheel,next_value=controls.wheel(ctx,value,.01,0,1)
  local default=default_value(ref)
  if reading then changed=false
  elseif default~=nil and controls.right_click(ctx) then changed,out=default~=value,default
  elseif wheel then changed,out=true,next_value end
  local held=reaper.ImGui_IsItemActive(ctx)
  local released=reaper.ImGui_IsItemDeactivated(ctx)
  undo.gesture(ctx,'fxparam:'..suffix,'Set '..name,changed,function()
    if valid(ref) then reaper.TrackFX_SetParamNormalized(ref.track,ref.fx,ref.param,math.max(0,math.min(1,out))) end
  end)
  if not reading and reaper.TrackFX_EndParamEdit and ((changed and not held) or released) and valid(ref) then
    reaper.TrackFX_EndParamEdit(ref.track,ref.fx,ref.param)
  end
  local hint=title..'\n'..formatted..'\nWheel: adjust  •  Shift: fine  •  Ctrl: coarse'
  if reading then hint=title..'\n'..formatted..'\n'..manual_tip end
  if not reading and default~=nil then hint=hint..'\nRight-click: reset to plug-in default' end
  prop.tooltip(ctx,hint)
  if inline then r.ImGui_SameLine(ctx,0,4) end
  local x,y=r.ImGui_GetCursorScreenPos(ctx)
  r.ImGui_InvisibleButton(ctx,'##fxvalue_'..suffix,readout,height)
  local shown=fit(ctx,formatted,readout-2)
  local tw,th=r.ImGui_CalcTextSize(ctx,shown)
  local hot=r.ImGui_IsItemHovered(ctx)
  local dl=r.ImGui_GetWindowDrawList(ctx)
  if theme.is_light then r.ImGui_DrawList_AddRectFilled(dl,x,y,x+readout,y+height,0x353A40FF,3) end
  r.ImGui_DrawList_AddText(dl,x+readout-tw-1,y+math.floor((height-th)/2),0xFFFFFFFF,shown)
  if not reading and hot and r.ImGui_IsMouseDoubleClicked(ctx,0) then pending[#pending+1]={kind='enter',ref=ref} end
  prop.tooltip(ctx,reading and manual_tip or formatted..' · Double-click to enter a value')
end
function M.draw(ctx,state)
  local track=state.selected_track
  if not track or not (reaper.CountTCPFXParms and reaper.GetTCPFXParm) then return end
  local project=current_project()
  if state.project and state.project~=project then return end
  if reaper.ValidatePtr2 and not reaper.ValidatePtr2(project,track,'MediaTrack*') then return end
  local count=reaper.CountTCPFXParms(project,track)
  local width=reaper.ImGui_GetContentRegionAvail(ctx)
  local title='FX parameters · '..count
  local hint='Touch a parameter in an FX window.'
  local compact=reaper.ImGui_CalcTextSize(ctx,hint)>width
  if state.fx_default then state.fx_default(count) end
  local open=prop.section(ctx,state,'track_fx_parameters',compact and 'FX params · '..count or title,false)
  if compact then prop.tooltip(ctx,title..(count==0 and '\n'..hint..' Choose Param > Show in track controls.' or '')) end
  if not open then return end
  if #(state.selected_tracks or {})>1 then reaper.ImGui_TextDisabled(ctx,'Focused track only') end
  for index=0,count-1 do
    local ok,fx,param=reaper.GetTCPFXParm(project,track,index)
    local ref=ok and capture(track,fx,param,project)
    if ref then draw_parameter(ctx,ref,index) end
  end

  local ref=touched(track,project)
  local action=track_control_action()
  if ref and not assigned(ref) and action then
    if reaper.ImGui_Button(ctx,'Add last touched##fxparam_add') then
      pending[#pending+1]={kind='add',ref=ref}
    end
    prop.tooltip(ctx,'Show '..effect_name(ref)..' · '..parameter_name(ref)..' in track controls and here.')
  elseif count==0 and not compact then
    reaper.ImGui_TextDisabled(ctx,hint)
    prop.tooltip(ctx,'In an FX window, touch a parameter and choose Param > Show in track controls.\nOnly parameters on the focused track are shown here.')
  end
end

return M
