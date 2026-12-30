local api=require('ReaSpect.core.reaper_api')
local controls=require('ReaSpect.widgets.controls')
local mixer_art=require('ReaSpect.widgets.mixer_art')
local theme=require('ReaSpect.core.theme')
local M={}

local function is_midi(value) return value>=0 and (value&4096)~=0 end

local function audio_name(index)
  local name=reaper.GetInputChannelName and reaper.GetInputChannelName(index)
  return name and name~='' and name or ('Input '..(index+1))
end

function M.label(value)
  if not value or value<0 then return 'None' end
  if is_midi(value) then
    local channel,device=value&31,(value>>5)&63
    local name
    if device==63 then name='All MIDI'
    elseif device==62 then name='Virtual MIDI keyboard'
    elseif reaper.GetMIDIInputName then
      local ok,found=reaper.GetMIDIInputName(device,'')
      if ok and found~='' then name=found end
    end
    return (name or ('MIDI '..(device+1)))..(channel==0 and '' or (' ch '..channel))
  end
  local start=value&1023
  local first=audio_name(start):gsub('^Input%s+','In ')
  if (value&2048)~=0 then return first..' multichannel' end
  if (value&1024)~=0 then return first..' / '..audio_name(start+1) end
  return first
end

-- Popup choices use native I_RECINPUT encoding: 1024 stereo, 2048 track-width
-- multichannel, 4096 MIDI with channel in low 5 bits and device in next 6.
-- https://www.reaper.fm/sdk/reascript/reascripthelp.html#GetMediaTrackInfo_Value
-- Both pickers share one immutable device list. Counts and track width
-- invalidate immediately, while device renames refresh on a short timer.
local devices
function M.refresh() devices=nil end
local function catalog(track,state)
  local count=math.max(0,math.min(512,math.floor(reaper.GetNumAudioInputs and reaper.GetNumAudioInputs() or 0)))
  local midi=math.min(62,reaper.GetNumMIDIInputs and reaper.GetNumMIDIInputs() or 0)
  local max_channels=api.track.channels(track)
  for _,selected in ipairs(state.selected_tracks or {}) do max_channels=math.max(max_channels,api.track.channels(selected)) end
  local now=reaper.time_precise and reaper.time_precise() or os.clock()
  if devices and devices.audio==count and devices.midi==midi and devices.channels==max_channels and now<devices.expires then
    return devices
  end
  local result={mono={},stereo={},multi={},midi={}}
  for index=0,count-1 do result.mono[#result.mono+1]={label=audio_name(index),value=index} end
  for index=0,count-2 do
    result.stereo[#result.stereo+1]={label=result.mono[index+1].label..' / '..result.mono[index+2].label,value=1024|index}
  end
  -- A shared start must fit every edited track, since this mode derives its
  -- channel count from each track rather than encoding it in I_RECINPUT.
  if max_channels>2 then
    for index=0,count-max_channels do
      result.multi[#result.multi+1]={label=result.mono[index+1].label..' onward',value=2048|index}
    end
  end
  result.midi={{label='All MIDI inputs',value=4096|(63<<5)},{label='Virtual MIDI keyboard',value=4096|(62<<5)}}
  for device=0,midi-1 do
    local ok,name=reaper.GetMIDIInputName(device,'')
    if ok then result.midi[#result.midi+1]={label=(name and name~='') and name or ('MIDI '..(device+1)),value=4096|(device<<5)} end
  end
  devices={audio=count,midi=midi,channels=max_channels,expires=now+.5,options=result}
  return devices
end

function M.options(track,state) return catalog(track,state).options end
function M.list(track,state)
  local entry=catalog(track,state)
  local options=entry.options
  if entry.labels then return entry.labels,entry.values,options end
  local labels,values={'None'},{-1}
  for _,group in ipairs({'mono','stereo','multi','midi'}) do
    local tag=({mono='Mono',stereo='Stereo',multi='Multichannel',midi='MIDI'})[group]
    for _,entry in ipairs(options[group]) do
      labels[#labels+1]=tag..': '..entry.label
      values[#values+1]=entry.value
    end
  end
  entry.labels,entry.values=labels,values
  return labels,values,options
end

function M.source_value(old,value,preserve_channel)
  if preserve_channel and is_midi(old) and is_midi(value) then return (value&~31)|(old&31) end
  return value
end

local function audio_menu(ctx,title,entries,current,on_change)
  if reaper.ImGui_BeginMenu(ctx,title,#entries>0) then
    for _,entry in ipairs(entries) do
      if reaper.ImGui_MenuItem(ctx,entry.label..'##source_'..entry.value,nil,current==entry.value) then on_change(entry.value,false) end
    end
    reaper.ImGui_EndMenu(ctx)
  end
end

function M.draw_button(ctx,id,label,width,height)
  width,height=math.max(1,width),math.max(1,height)
  if not (reaper.ImGui_InvisibleButton and reaper.ImGui_GetWindowDrawList) then
    return reaper.ImGui_Button(ctx,label..'  v'..id,width,height)
  end
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local hit=reaper.ImGui_InvisibleButton(ctx,id,width,height)
  local hovered=reaper.ImGui_IsItemHovered(ctx)
  local held=reaper.ImGui_IsItemActive and reaper.ImGui_IsItemActive(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local inset=height*0.19
  local arrow_left=x+width-height
  local fill=held and 0x090C0DEA or (hovered and 0x101213AB or 0x101213C0)
  reaper.ImGui_DrawList_AddRectFilled(dl,x,y,x+width,y+height,fill,inset)
  reaper.ImGui_DrawList_AddCircleFilled(dl,arrow_left+height/2,y+height/2,height*0.37,0xDDE5E525)
  local resize_font=reaper.ImGui_PushFont and reaper.ImGui_PopFont
  if resize_font then
    local body_size=(theme.font_sizes and theme.font_sizes.body) or 12
    reaper.ImGui_PushFont(ctx,nil,theme.px(body_size*0.85))
  end
  local text_width,text_height=reaper.ImGui_CalcTextSize(ctx,label)
  local label_width=width-height-inset
  if text_width>label_width then
    repeat
      local last=utf8.offset(label,-1)
      label=label:sub(1,(last or 1)-1)
    until label=='' or reaper.ImGui_CalcTextSize(ctx,label..'…')<=label_width
    if label~='' then label=label..'…' end
  end
  reaper.ImGui_DrawList_AddText(dl,x+inset,y+(height-text_height)/2,0xDADDE1FF,label)
  if not mixer_art.draw(ctx,dl,'input_arrow',arrow_left,y+height*0.31,height,height*0.38) then
    local cx,cy,d=arrow_left+height/2,y+height/2,height*.17
    if reaper.ImGui_DrawList_AddTriangleFilled then
      reaper.ImGui_DrawList_AddTriangleFilled(dl,cx-d,cy-d/2,cx+d,cy-d/2,cx,cy+d/2,0xC3C9CAFF)
    else
      reaper.ImGui_DrawList_AddText(dl,arrow_left+inset,y+(height-text_height)/2,0xC3C9CAFF,'v')
    end
  end
  if resize_font then reaper.ImGui_PopFont(ctx) end
  return hit
end

function M.draw(ctx,track,width,state,on_change,height)
  local value=api.track.input(track)
  local popup='##input_sources_'..tostring(track)
  local shown=M.label(value)
  local clicked=M.draw_button(ctx,'##input',shown,width,height or 21)
  if clicked then M.refresh() end
  -- Only enumerate devices while interacting with the picker.
  local _,values,options
  if reaper.ImGui_IsItemHovered(ctx) then _,values,options=M.list(track,state) end
  local source=is_midi(value) and (value&~31) or value
  local known=false
  for _,v in ipairs(values or {}) do if v==source then known=true;break end end
  local reset=controls.right_click(ctx)
  local changed,out=false,value
  if known then changed,out=controls.choice(ctx,source,values,-1) end
  if clicked then reaper.ImGui_OpenPopup(ctx,popup)
  elseif reset then
    local needs_reset=value~=-1
    for _,selected in ipairs(state.selected_tracks or {}) do if api.track.input(selected)~=-1 then needs_reset=true;break end end
    if needs_reset then on_change(-1,false) end
  elseif changed then on_change(out,true) end
  if reaper.ImGui_IsItemHovered(ctx) then
    reaper.ImGui_SetTooltip(ctx,controls.hint('Input: '..shown..'\nClick: choose input source  •  Wheel: change input  •  Right-click: None'))
  end
  if reaper.ImGui_BeginPopup(ctx,popup) then
    if reaper.ImGui_MenuItem(ctx,'None',nil,value<0) then on_change(-1,false) end
    options=options or M.options(track,state)
    audio_menu(ctx,'Mono input',options.mono,value,on_change)
    audio_menu(ctx,'Stereo input',options.stereo,value,on_change)
    if #options.multi>0 then
      audio_menu(ctx,'Multichannel input',options.multi,value,on_change)
    end
    if reaper.ImGui_BeginMenu(ctx,'MIDI input') then
      for _,device in ipairs(options.midi) do
        if reaper.ImGui_BeginMenu(ctx,device.label..'##midi_device_'..device.value) then
          if reaper.ImGui_MenuItem(ctx,'All channels',nil,value==device.value) then on_change(device.value,false) end
          for channel=1,16 do
            local source=device.value|channel
            if reaper.ImGui_MenuItem(ctx,'Channel '..channel,nil,value==source) then on_change(source,false) end
          end
          reaper.ImGui_EndMenu(ctx)
        end
      end
      reaper.ImGui_EndMenu(ctx)
    end
    reaper.ImGui_EndPopup(ctx)
  end
end

return M
