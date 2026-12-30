local status=require('ReaSpect.core.inspector_color').status
local header_selection=require('ReaSpect.widgets.header_selection')
local persist=require('ReaSpect.core.persistence')
local hardware=require('ReaSpect.widgets.hardware')
local api = require('ReaSpect.core.reaper_api')
local prop = require('ReaSpect.widgets.property')
local color = require('ReaSpect.widgets.color')
local undo = require('ReaSpect.core.undo')
local theme = require('ReaSpect.core.theme')
local selection = require('ReaSpect.core.item_selection')
local controls = require('ReaSpect.widgets.controls')
local pan = require('ReaSpect.core.pan')
local track_actions = require('ReaSpect.core.track_actions')
local fx_parameters = require('ReaSpect.widgets.fx_parameters')
local panel_body = require('ReaSpect.widgets.panel_body')
local track_tools = require('ReaSpect.widgets.track_tools')
local icon_browser = require('ReaSpect.widgets.icon_browser')
local track_notes = require('ReaSpect.widgets.track_notes')
local auto_colors = require('ReaSpect.core.auto_colors')
local auto_colors_menu = require('ReaSpect.widgets.auto_colors')
local M = {rename=nil}

local timebases = {'Project default','Time','Beats (pos/len/rate)','Beats (position only)'}
local automodes = {'Trim/Read','Read','Touch','Write','Latch','Latch preview'}
local automation_icons = {[2]='env_touch',[3]='env_write',[4]='env_latch',[5]='env_preview'}
local recmodes = {
  'Input','Stereo output','Disable recording','Stereo output (latency compensated)',
  'MIDI output','Mono output','Mono output (latency compensated)','MIDI overdub','MIDI replace'
}
local monitors = {'Off','On','Tape style (not during playback)'}

local function each_track(state, fn)
  local list = state.selected_tracks or {}
  if #list == 0 and state.selected_track then list = {state.selected_track} end
  for _, t in ipairs(list) do fn(t) end
end
local function shared(state, getter)
  local first = state.selected_track and getter(state.selected_track)
  if first == nil then return nil end
  for _, t in ipairs(state.selected_tracks or {}) do if getter(t) ~= first then return '__MIXED__' end end
  return first
end
local function edit(state,label, setter, value)
  undo.edit(label,function()
    each_track(state,function(t) setter(t,value) end)
    if setter==api.track.set_channels or setter==api.track.set_folder_depth or setter==api.track.set_free_mode then
      reaper.TrackList_AdjustWindows(false)
    end
    reaper.UpdateArrange()
  end)
end

local function delta_editor(state,label,getter,setter,min,max,quantum)
  local tracks={}
  each_track(state,function(t) tracks[#tracks+1]=t end)
  return selection.delta_editor(tracks,label,getter,setter,min,max,quantum)
end

local track_media_kind=require('ReaSpect.core.media_kind')

local function track_type_icon(ctx,kind)
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  if hardware.icon(ctx,kind=='empty' and 'track' or kind=='mixed' and 'takes' or kind,x,y+2,18,hardware.accent()) then
    reaper.ImGui_Dummy(ctx,18,22)
    return
  end
  reaper.ImGui_Dummy(ctx,18,22)
  local hovered=reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local ink=theme.colors.text or 0xD4D7DBFF
  local dark=theme.colors.panel or 0x1D2024FF
  if kind=='audio' then
    local heights={5,9,14,8,5}
    for i,h in ipairs(heights) do
      local bx=x+2+(i-1)*3.1
      reaper.ImGui_DrawList_AddRectFilled(dl,bx,y+11-h/2,bx+1.8,y+11+h/2,ink,1)
    end
  elseif kind=='midi' then
    reaper.ImGui_DrawList_AddRectFilled(dl,x+2,y+5,x+16,y+17,ink,1)
    reaper.ImGui_DrawList_AddLine(dl,x+6,y+6,x+6,y+16,dark,1)
    reaper.ImGui_DrawList_AddLine(dl,x+10,y+6,x+10,y+16,dark,1)
    reaper.ImGui_DrawList_AddLine(dl,x+13,y+6,x+13,y+16,dark,1)
    reaper.ImGui_DrawList_AddRectFilled(dl,x+4,y+5,x+6,y+11,dark)
    reaper.ImGui_DrawList_AddRectFilled(dl,x+8,y+5,x+10,y+11,dark)
    reaper.ImGui_DrawList_AddRectFilled(dl,x+12,y+5,x+14,y+11,dark)
  elseif kind=='mixed' then
    for i,h in ipairs({4,8,5}) do
      local bx=x+1+(i-1)*2.5
      reaper.ImGui_DrawList_AddRectFilled(dl,bx,y+11-h/2,bx+1.5,y+11+h/2,ink,1)
    end
    reaper.ImGui_DrawList_AddRectFilled(dl,x+10,y+6,x+17,y+16,ink,1)
    reaper.ImGui_DrawList_AddRectFilled(dl,x+12,y+6,x+13,y+11,dark)
    reaper.ImGui_DrawList_AddRectFilled(dl,x+15,y+6,x+16,y+11,dark)
  else
    reaper.ImGui_DrawList_AddRectFilled(dl,x+3,y+5,x+15,y+17,0x899197FF,2)
  end
  local labels={audio='Audio track',midi='MIDI track',mixed='Track contains audio and MIDI',empty='No audio or MIDI items'}
  if hovered and reaper.ImGui_SetTooltip then reaper.ImGui_SetTooltip(ctx,labels[kind] or 'Track media type') end
end

local function header_text_width(ctx,text)
  if reaper.ImGui_CalcTextSize then return reaper.ImGui_CalcTextSize(ctx,text) end
  return #(text or '')*7
end

local function header_text_height(ctx,text)
  if reaper.ImGui_CalcTextSize then
    local _,height=reaper.ImGui_CalcTextSize(ctx,text)
    return height or 14
  end
  return 14
end

local function fit_header_text(ctx,text,max_width)
  text=tostring(text or '')
  if max_width<=0 or header_text_width(ctx,text)<=max_width then return text end
  local short=text
  while #short>0 and header_text_width(ctx,short..'…')>max_width do
    local last=utf8 and utf8.offset and utf8.offset(short,-1) or #short
    short=short:sub(1,(last or #short)-1)
  end
  return #short>0 and short..'…' or ''
end

local function escape_pressed(ctx)
  if not (reaper.ImGui_IsKeyPressed and reaper.ImGui_Key_Escape) then return false end
  return reaper.ImGui_IsKeyPressed(ctx,reaper.ImGui_Key_Escape())
end

local function track_value(track, key)
  return reaper.GetMediaTrackInfo_Value(track,key) or 0
end

local function supports_version(major,minor)
  local current_major,current_minor=(reaper.GetAppVersion and reaper.GetAppVersion() or ''):match('^(%d+)%.(%d+)')
  current_major,current_minor=tonumber(current_major) or 0,tonumber(current_minor) or 0
  return current_major>major or (current_major==major and current_minor>=minor)
end

local function any_track(state, predicate)
  local found=false
  each_track(state,function(track) if predicate(track) then found=true end end)
  return found
end

local function selection_key(state)
  local keys={}
  each_track(state,function(track) keys[#keys+1]=tostring(track) end)
  return table.concat(keys,'|')
end

local function is_midi_input(value)
  return type(value)=='number' and value>=0 and (math.floor(value)&4096)~=0
end

local function input_device(track)
  local value=api.track.input(track)
  return is_midi_input(value) and (math.floor(value)&~31) or value
end

local input_selector=require('ReaSpect.widgets.input_selector')
local function input_combo(ctx, state)
  local labels,values=input_selector.list(state.selected_track,state)
  prop.enum(ctx,'Input','##input',shared(state,input_device),labels,values,function(value)
    edit(state,'Set record input',function(track,new_input)
      -- Changing a MIDI device retains each track's chosen input channel.
      local old=api.track.input(track)
      api.track.set_input(track,input_selector.source_value(old,new_input,true))
    end,value)
  end,{default=-1})
  local all_midi=not any_track(state,function(track) return not is_midi_input(api.track.input(track)) end)
  if all_midi then
    local channel_labels,channel_values={'All channels'},{0}
    for channel=1,16 do channel_labels[#channel_labels+1]='Channel '..channel; channel_values[#channel_values+1]=channel end
    prop.enum(ctx,'MIDI channel','##inputchannel',shared(state,function(track) return math.floor(api.track.input(track))&31 end),channel_labels,channel_values,function(value)
      edit(state,'Set MIDI input channel',function(track,channel)
        api.track.set_input(track,(math.floor(api.track.input(track))&~31)|channel)
      end,value)
    end,{default=0})
  end
end

local function playback_offset(ctx,state)
  local function unit(track) return math.floor(track_value(track,'I_PLAY_OFFSET_FLAG'))&2 end
  local units=shared(state,unit)
  local samples=unit(state.selected_track)==2
  local value=units=='__MIXED__' and '__MIXED__' or shared(state,function(track)
    local offset=track_value(track,'D_PLAY_OFFSET')
    return samples and offset or offset*1000
  end)
  local tooltip='Track media playback offset in '..(samples and 'samples' or 'milliseconds')..'. Adjusts playback timing without moving media items.'
  if units=='__MIXED__' then tooltip=tooltip..' Selected tracks use different units. Editing applies '..(samples and 'samples' or 'milliseconds')..' to all selected tracks.' end
  prop.number(ctx,'Offset','##playoffset',value,function(v)
    edit(state,'Set track playback offset',function(track,n)
      local flags=math.floor(track_value(track,'I_PLAY_OFFSET_FLAG'))
      -- Match the units printed on the edit control and preserve bypass/other flags.
      reaper.SetMediaTrackInfo_Value(track,'I_PLAY_OFFSET_FLAG',(flags&~2)|(samples and 2 or 0))
      reaper.SetMediaTrackInfo_Value(track,'D_PLAY_OFFSET',samples and math.floor(n+0.5) or n/1000)
    end,v)
  end,samples and '%.0f samples' or '%.2f ms',{step=samples and 1 or 0.1,drag_step=samples and 1 or 0.1,quantum=samples and 1 or nil,default=0,
    on_delta=function(delta)
      -- Mixed units are adjusted in each track's own displayed unit.
      edit(state,'Adjust track playback offset',function(track)
        local is_samples=unit(track)==2
        local old=track_value(track,'D_PLAY_OFFSET')
        reaper.SetMediaTrackInfo_Value(track,'D_PLAY_OFFSET',is_samples and (old+(delta>0 and math.max(1,math.floor(delta+0.5)) or math.min(-1,math.ceil(delta-0.5)))) or old+delta/1000)
      end)
    end,tooltip=tooltip})
  -- REAPER drops the enabled flag when serializing a zero playback offset.
  local enabled_state
  each_track(state,function(track)
    if track_value(track,'D_PLAY_OFFSET')~=0 then
      local active=(math.floor(track_value(track,'I_PLAY_OFFSET_FLAG'))&1)==0
      if enabled_state==nil then enabled_state=active
      elseif enabled_state~=active then enabled_state='__MIXED__' end
    end
  end)
  if enabled_state~=nil then
    prop.checkbox(ctx,'Offset enabled','##playoffsetenabled',enabled_state,function(v)
      edit(state,'Enable track playback offset',function(track,enabled)
        if track_value(track,'D_PLAY_OFFSET')==0 then return end
        local flags=math.floor(track_value(track,'I_PLAY_OFFSET_FLAG'))
        reaper.SetMediaTrackInfo_Value(track,'I_PLAY_OFFSET_FLAG',enabled and (flags&~1) or (flags|1))
      end,v)
    end,true)
  end
end

local function routing_summary(ctx,state)
  local function summary(track)
    local parts={}
    if api.track.mainsend(track) then
      local parent=reaper.GetParentTrack and reaper.GetParentTrack(track)
      parts[#parts+1]=parent and 'Parent' or 'Master'
    end
    if reaper.GetTrackNumSends then
      local sends=reaper.GetTrackNumSends(track,0) or 0
      local receives=reaper.GetTrackNumSends(track,-1) or 0
      local hardware=reaper.GetTrackNumSends(track,1) or 0
      if sends>0 then parts[#parts+1]=sends..' send'..(sends==1 and '' or 's') end
      if receives>0 then parts[#parts+1]=receives..' in' end
      if hardware>0 then parts[#parts+1]=hardware..' HW' end
    end
    return #parts>0 and table.concat(parts,' · ') or 'No output'
  end
  local text=shared(state,summary)
  local shown=text=='__MIXED__' and 'Mixed routing' or text
  local width=reaper.ImGui_GetContentRegionAvail(ctx)
  if hardware.button(ctx,'##open_routing','route',fit_header_text(ctx,shown,width-theme.px(34)),width,nil,false,nil,
      shown..'\nOpen routing for the focused track. Mix sends in the mixer.') then
    api.show_routing(state.selected_track)
  end
end

local function placement_controls(ctx,state)
  local fixed_lanes_supported=supports_version(7,0)
  local labels,values={'Normal','Free positioning'},{0,1}
  if fixed_lanes_supported then labels[#labels+1]='Fixed lanes';values[#values+1]=2 end
  prop.enum(ctx,'Placement','##lanemode',shared(state,api.track.free_mode),labels,values,function(v)
    edit(state,'Set item placement',api.track.set_free_mode,v)
    if reaper.UpdateTimeline then reaper.UpdateTimeline() end
  end,{})
  if fixed_lanes_supported and any_track(state,function(track) return api.track.free_mode(track)==2 end) then
    -- Lanes apply only to tracks already in fixed-lane mode.
    local count,has_count=nil,false
    each_track(state,function(track)
      if api.track.free_mode(track)==2 then
        local value=track_value(track,'I_NUMFIXEDLANES')
        if has_count and count~=value then count='__MIXED__' else count=value end
        has_count=true
      end
    end)
    local function set_count(track,n)
      if api.track.free_mode(track)~=2 then return end
      local old=track_value(track,'I_NUMFIXEDLANES')
      if n>old then
        -- Otherwise REAPER prunes the new empty lanes on the next frame.
        local flags=math.floor(track_value(track,'C_LANESETTINGS'))
        if flags&1~=0 then reaper.SetMediaTrackInfo_Value(track,'C_LANESETTINGS',flags&~1) end
      elseif n<old then
        for i=0,reaper.CountTrackMediaItems(track)-1 do
          local item=reaper.GetTrackMediaItem(track,i)
          n=math.max(n,1+reaper.GetMediaItemInfo_Value(item,'I_FIXEDLANE'))
          if n>=old then return end
        end
      end
      if n~=old then reaper.SetMediaTrackInfo_Value(track,'I_NUMFIXEDLANES',n) end
    end
    prop.number(ctx,'Fixed lanes','##fixedlanes',count or 1,function(v)
      edit(state,'Set fixed lanes',set_count,math.max(1,math.floor(v+0.5)))
      reaper.TrackList_AdjustWindows(false)
    end,'%.0f',{step=1,quantum=1,min=1,on_delta=delta_editor(state,'Adjust fixed lanes',
      function(track) return track_value(track,'I_NUMFIXEDLANES') end,set_count,1,nil,1),
      tooltip='Adding lanes turns off automatic removal of empty lanes for this track. Only trailing empty lanes can be removed.'})
  end
end

local function folder_role(ctx,state)
  local labels,values={'Normal','Folder parent','Close 1 folder'},{0,1,-1}
  local closing_depth=1
  each_track(state,function(track) closing_depth=math.max(closing_depth,-api.track.folder_depth(track)) end)
  for depth=2,closing_depth do
    labels[#labels+1]='Close '..depth..' folders'
    values[#values+1]=-depth
  end
  prop.enum(ctx,'Folder role','##folder',shared(state,api.track.folder_depth),labels,values,function(value)
    edit(state,'Set folder state',api.track.set_folder_depth,value)
  end,{tooltip='Choose whether this track starts a folder, closes a folder, or has neither role.'})
end

local function freeze_controls(ctx,state)
  local tracks={}
  each_track(state,function(track)
    if not reaper.GetMasterTrack or track~=reaper.GetMasterTrack(0) then tracks[#tracks+1]=track end
  end)
  if #tracks==0 then return end
  local frozen=false
  for _,track in ipairs(tracks) do if (track_actions.freeze_count(track) or 0)>0 then frozen=true end end
  local popup='##freeze_options_'..selection_key(state)
  local action=frozen and 'unfreeze' or 'freeze_stereo'
  do
    local available=track_actions.available(action)
    local width=reaper.ImGui_GetContentRegionAvail(ctx)
    if not available then reaper.ImGui_BeginDisabled(ctx) end
    if hardware.button(ctx,'##trackfreeze','freeze',frozen and 'Unfreeze' or 'Freeze stereo',math.max(1,width-27),nil,frozen) then
      track_actions.queue(action,tracks)
    end
    if available and controls.right_click(ctx) then reaper.ImGui_OpenPopup(ctx,popup) end
    prop.tooltip(ctx,frozen and 'Restore the previous freeze pass on frozen selected tracks. Right-click for freeze options.'
      or 'Freeze selected tracks to stereo using REAPER. Right-click for mono and multichannel options.')
    if not available then reaper.ImGui_EndDisabled(ctx) end
    reaper.ImGui_SameLine(ctx,0,4)
    if hardware.button(ctx,'##trackfreezeoptions','more',nil,23,nil,false,nil,'More freeze formats') then reaper.ImGui_OpenPopup(ctx,popup) end
    prop.tooltip(ctx,'Freeze options')
    if reaper.ImGui_BeginPopup(ctx,popup) then
      for _,option in ipairs({{'Stereo','freeze_stereo'},{'Mono','freeze_mono'},{'Multichannel','freeze_multi'}}) do
        if reaper.ImGui_MenuItem(ctx,'Freeze to '..option[1],nil,false,track_actions.available(option[2])) then
          track_actions.queue(option[2],tracks)
        end
      end
      reaper.ImGui_Separator(ctx)
      local count_known=track_actions.freeze_count(state.selected_track)~=nil
      if reaper.ImGui_MenuItem(ctx,'Unfreeze previous pass',nil,false,track_actions.available('unfreeze') and (frozen or not count_known)) then
        track_actions.queue('unfreeze',tracks)
      end
      reaper.ImGui_EndPopup(ctx)
    end
  end
  if frozen then
    local count=shared(state,track_actions.freeze_count)
    prop.row(ctx,'Freeze state',function()
      reaper.ImGui_TextDisabled(ctx,count=='__MIXED__' and 'Mixed freeze states'
        or ('Frozen · '..math.floor(count or 0)..' pass'..(count==1 and '' or 'es')))
    end)
  end
end

local function input_fx_control(ctx,track)
  if reaper.GetMasterTrack and track==reaper.GetMasterTrack(0) then return end
  do
    local count=reaper.TrackFX_GetRecCount and reaper.TrackFX_GetRecCount(track) or 0
    local available=track_actions.available('input_fx')
    if not available then reaper.ImGui_BeginDisabled(ctx) end
    if hardware.button(ctx,'##inputfx','input-fx',('Input FX · %d'):format(count),-1) then
      track_actions.queue('input_fx',{track})
    end
    prop.tooltip(ctx,'Open the focused track\'s input FX chain. Input FX are applied before recording.')
    if not available then reaper.ImGui_EndDisabled(ctx) end
  end
end

function M.draw(ctx, state)
  local t = state.selected_track
  if not t then reaper.ImGui_TextDisabled(ctx,'No track selected'); return end
  local context_key=selection_key(state)
  prop.set_scope(ctx,'tracks:'..context_key)
  local name = api.track.name(t)
  local has_note=track_notes.has_note and track_notes.has_note(t)
  local mode=shared(state,api.track.automation)
  local alert=mode=='__MIXED__' and 'Mixed' or (mode>=2 and automodes[mode+1] or nil)
  local armed=any_track(state,api.track.arm)
  local recording=armed or any_track(state,function(tr)
    return api.track.auto_arm(tr) or api.track.recmode(tr)~=0 or api.track.monitor(tr)~=0
  end)
  local offset=any_track(state,function(tr)
    return track_value(tr,'D_PLAY_OFFSET')~=0 and (math.floor(track_value(tr,'I_PLAY_OFFSET_FLAG'))&1)==0
  end)
  if state.track_defaults then state.track_defaults(t,offset,has_note) end
  local lanes=shared(state,api.track.free_mode)
  local hx,hy=reaper.ImGui_GetCursorScreenPos(ctx)
  local hw=reaper.ImGui_GetContentRegionAvail(ctx) or 240
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local px=theme.px
  local header_h=px(27)
  reaper.ImGui_DrawList_AddRectFilled(dl,hx,hy,hx+hw,hy+header_h,theme.colors.frame or 0x292D31FF,2)
  local ultra=hw<px(180)
  local strip_w=px(ultra and 6 or 9)
  local function set_color(c)
    edit(state,'Set track color',function(track,value)
      auto_colors.protect(track)
      api.track.set_color(track,value)
    end,c)
  end
  local function color_menu()
    auto_colors_menu.menu(ctx,t,function() set_color(0) end,state.selected_tracks)
  end
  color.strip(ctx,'##trackcolor_'..tostring(t),api.track.color(t),strip_w,header_h,
    set_color,nil,'Track color · Click for swatches · Right-click for options',color_menu,auto_colors.manual_palette(auto_colors.config()))
  local number_left=hx+strip_w
  local number=reaper.GetMediaTrackInfo_Value(t,'IP_TRACKNUMBER') or 0
  local number_text=number>0 and tostring(math.floor(number)) or 'M'
  local focus_hint=state.focus_only and not state.track_held and 'Event track only · REAPER selection unchanged\n' or ''
  local number_w=header_text_width(ctx,number_text)
  local number_right=number_left+(ultra and math.max(px(15),number_w+px(4)) or hardware.number_width or math.max(px(22),number_w+px(8)))
  reaper.ImGui_DrawList_AddRectFilled(dl,number_left,hy,number_right,hy+header_h,theme.colors.panel or 0x1D2024FF)
  local number_h=header_text_height(ctx,number_text)
  reaper.ImGui_DrawList_AddText(dl,number_left+(number_right-number_left-number_w)*0.5,hy+(header_h-number_h)*0.5,theme.colors.text or 0xD4D7DBFF,number_text)

  local show_icon=state.show_track_icon~=false
  local icon_x=hx+hw-(show_icon and px(23) or px(2))
  local is_folder=api.track.folder_depth(t)>0
  -- Match hardware.button's minimum height at fractional GUI scales.
  local size=math.max(header_h-px(4),reaper.ImGui_GetTextLineHeight(ctx)+px(6))
  local button_y=hy+(header_h-size)/2
  local folder_w=size
  local name_x=number_right+px(ultra and 1 or 5)
  local regular=not reaper.GetMasterTrack or t~=reaper.GetMasterTrack(0)
  local right=icon_x-(regular and is_folder and folder_w or 0)
  if regular then
    local width=hw>=px(346) and px(68) or size
    right=right-width-px(2)
    reaper.ImGui_SetCursorScreenPos(ctx,right,button_y)
    local clicked=hardware.button(ctx,'##manual_arm','record',armed and 'Armed' or 'Arm',width,size,armed,status.armed,
        (armed and 'Record armed. ' or 'Record disarmed. ')..'Wheel up/down: arm/disarm. Manual changes turn off Arm on select.')
    local changed,value=controls.toggle(ctx,shared(state,api.track.arm))
    if clicked or changed then
      if clicked then value=not armed end
      edit(state,value and 'Arm tracks' or 'Disarm tracks',api.track.set_manual_arm,value)
    end
  end
  if has_note then
    right=right-px(23)
    reaper.ImGui_SetCursorScreenPos(ctx,right,hy+px(2))
    if hardware.button(ctx,'##show_notes','notes',nil,px(22),header_h-px(4),true,nil,'Show track notes',nil,'status') then
      undo.flush_gestures()
      if not state.focus_panel then
        M.tab=4
        persist.set('track_tab',4)
      end
      if state.focus_panel then state.set_section('group_tools',true) end
      state.set_section('track_notes',true)
      M.reveal_note=true
    end
  end
  local sprite=automation_icons[mode]
  local automation_x=right-size-px(2)
  -- The mixer sprite includes transparent padding around its 36px face.
  local pad=size*0.06
  if sprite and require('ReaSpect.widgets.mixer_art').button(ctx,dl,sprite,automation_x-pad,button_y-pad,size+2*pad,size+2*pad,false,false) then
    right=automation_x
    reaper.ImGui_SetCursorScreenPos(ctx,automation_x,button_y)
    reaper.ImGui_Dummy(ctx,size,size)
    if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx,'Automation · '..alert) end
  elseif alert then
    right=right-header_text_width(ctx,alert)-px(10)
    reaper.ImGui_DrawList_AddText(dl,right+px(4),hy+(header_h-header_text_height(ctx,alert))/2,mode==3 and status.armed or status.active,alert)
  end
  -- Keep every shortcut when folder, notes and automation crowd the name.
  local number_end,name_y=name_x,hy
  if right-name_x<px(48) then
    name_y=hy+header_h
    name_x=hx
    right=hx+hw
    reaper.ImGui_DrawList_AddRectFilled(dl,hx,name_y,right,name_y+header_h,theme.colors.frame or 0x292D31FF,2)
  end
  local name_w=math.max(1,right-name_x-px(4))
  if M.rename and (M.rename.track~=t or M.rename.scope~=context_key or M.rename.project~=state.project) then M.rename=nil end
  if M.rename and M.rename.track==t then
    local rename=M.rename
    reaper.ImGui_SetCursorScreenPos(ctx,name_x,name_y+2)
    if rename.focus and reaper.ImGui_SetKeyboardFocusHere then
      reaper.ImGui_SetKeyboardFocusHere(ctx)
      rename.focus=false
    end
    if reaper.ImGui_SetNextItemWidth then reaper.ImGui_SetNextItemWidth(ctx,name_w) end
    local colors=0
    if reaper.ImGui_PushStyleColor and reaper.ImGui_Col_FrameBg then
      reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_FrameBg(),theme.colors.panel or 0x1D2024FF);colors=colors+1
      if reaper.ImGui_Col_FrameBgHovered then reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_FrameBgHovered(),theme.colors.panel or 0x1D2024FF);colors=colors+1 end
      if reaper.ImGui_Col_FrameBgActive then reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_FrameBgActive(),theme.colors.panel or 0x1D2024FF);colors=colors+1 end
    end
    local vars=0
    if reaper.ImGui_PushStyleVar and reaper.ImGui_StyleVar_FramePadding then
      reaper.ImGui_PushStyleVar(ctx,reaper.ImGui_StyleVar_FramePadding(),px(4),px(2));vars=vars+1
    end
    if reaper.ImGui_PushStyleVar and reaper.ImGui_StyleVar_FrameBorderSize then
      reaper.ImGui_PushStyleVar(ctx,reaper.ImGui_StyleVar_FrameBorderSize(),1);vars=vars+1
    end
    local _,value=reaper.ImGui_InputText(ctx,'##trackname_'..tostring(t),rename.value,0)
    local entered=reaper.ImGui_IsItemActive(ctx) and reaper.ImGui_IsKeyPressed(ctx,reaper.ImGui_Key_Enter(),false)
    rename.value=value or rename.value
    local escaped=escape_pressed(ctx)
    local deactivated=reaper.ImGui_IsItemDeactivated and reaper.ImGui_IsItemDeactivated(ctx)
    if vars>0 and reaper.ImGui_PopStyleVar then reaper.ImGui_PopStyleVar(ctx,vars) end
    if colors>0 and reaper.ImGui_PopStyleColor then reaper.ImGui_PopStyleColor(ctx,colors) end
    if escaped then
      M.rename=nil
    elseif entered or deactivated then
      if rename.value~=rename.original then selection.edit({t},'Rename focused track',api.track.set_name,rename.value) end
      M.rename=nil
    end
  else
    reaper.ImGui_SetCursorScreenPos(ctx,number_left,hy)
    local number_click=reaper.ImGui_InvisibleButton(ctx,'##tracknumber_'..tostring(t),number_end-number_left,header_h)
    header_selection.hit(ctx,number_click,t)
    if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx,focus_hint..'Click to select · Ctrl-click to toggle') end
    reaper.ImGui_SetCursorScreenPos(ctx,name_x,name_y)
    local clicked=reaper.ImGui_InvisibleButton(ctx,'##trackname_hit_'..tostring(t),name_w,header_h)
    local hovered=reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx)
    if hovered and reaper.ImGui_SetTooltip then reaper.ImGui_SetTooltip(ctx,(name~='' and name..'\n' or '')..focus_hint..'Click to select · Ctrl-click to toggle\nDouble-click to rename only this track') end
    if header_selection.hit(ctx,clicked,t,nil,true) then
      M.rename={track=t,scope=context_key,project=state.project,value=name,original=name,focus=true}
    end
    local shown=fit_header_text(ctx,name~='' and name or ('Track '..number_text),math.max(1,name_w-8))
    local text_h=header_text_height(ctx,shown)
    reaper.ImGui_DrawList_AddText(dl,name_x+4,name_y+(header_h-text_h)*0.5,theme.ink and theme.ink.heading or theme.colors.text or 0xD4D7DBFF,shown)
  end
  if regular and is_folder then
    reaper.ImGui_SetCursorScreenPos(ctx,icon_x-folder_w,button_y)
    auto_colors_menu.folder_control(ctx,t,folder_w,size)
  end
  local master=reaper.GetMasterTrack and reaper.GetMasterTrack(0)
  if show_icon then
    reaper.ImGui_SetCursorScreenPos(ctx,icon_x,hy+2)
    local media_kind=track_media_kind(t)
    local icon_tracks={}
    each_track(state,function(track)
      if track~=master then icon_tracks[#icon_tracks+1]=track end
    end)
    if track_tools.header_icon(ctx,t,px(18),px(22),media_kind,function()
      local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
      if hardware.icon(ctx,'picture',x,y+px(2),px(18),theme.colors.text) then
        reaper.ImGui_Dummy(ctx,px(18),px(22))
      else track_type_icon(ctx,media_kind) end
    end,icon_tracks) then
      icon_browser.open(ctx,t,icon_tracks)
    end
  end
  icon_browser.draw(ctx,t)
  reaper.ImGui_SetCursorScreenPos(ctx,hx,name_y+header_h)
  reaper.ImGui_Dummy(ctx,0,3)
  local selected_count=#(state.selected_tracks or {})
  if selected_count>1 then
    local text=selected_count..' tracks · rename affects only this track'
    if header_text_width(ctx,text)>hw then
      reaper.ImGui_TextDisabled(ctx,selected_count..' tracks')
      if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx,text) end
    else reaper.ImGui_TextDisabled(ctx,text) end
  end
  if not M.tab then M.tab=math.max(1,math.min(4,math.floor(persist.get_num('track_tab',1)))) end
  local _,remaining=reaper.ImGui_GetContentRegionAvail(ctx)
  local function tabs()
    local gap=px(3)
    local width=(reaper.ImGui_GetContentRegionAvail(ctx)-3*gap)/4
    for i,tab in ipairs({'Input','Route','Auto','Tools'}) do
      if i>1 then reaper.ImGui_SameLine(ctx,0,gap) end
      local id=({'record','route','automation','tools'})[i]
      local tip=({'Recording','Routing','Automation & envelopes','Track tools'})[i]
      if i==1 and recording then tip=tip..(armed and ' · Record armed' or ' · Auto-arm, monitoring or special record mode active') end
      local route_w=header_text_width(ctx,'Route')
      local icon=(width<route_w+px(7) or width>=route_w+px(29)) and id or nil
      if i==3 and width>=header_text_width(ctx,'Automation')+px(36) then tab='Automation' end
      if hardware.button(ctx,'##tab_'..id,icon,tab,width,px(27),i==M.tab,nil,tip) and i~=M.tab then
        track_notes.flush()
        undo.flush_gestures()
        M.tab=i
        persist.set('track_tab',i)
      end
    end
  end
  local tight=remaining<px(75)
  local all=state.focus_panel=='track'
  local function group(index,icon,title)
    if not all then return M.tab==index end
    return hardware.focus_heading(ctx,state,'group_'..icon,icon,title)
  end
  if not all and not tight then tabs() end
  local _,body_y=reaper.ImGui_GetCursorScreenPos(ctx)
  local _,content=panel_body.draw(ctx,'##track_body_'..(all and 'focus' or M.tab),function()
    if tight and not all then tabs() end
    if group(1,'record','INPUT') then
      input_combo(ctx,state)
      prop.enum(ctx,'Record mode','##recmode',shared(state,api.track.recmode),recmodes,{0,1,2,3,4,5,6,7,8},function(v)
        edit(state,'Set record mode',api.track.set_recmode,v)
      end,{default=0})
      local mode_visible=reaper.ImGui_IsItemVisible and reaper.ImGui_IsItemVisible(ctx)
      local monitor=shared(state,api.track.monitor)
      if reaper.ImGui_GetContentRegionAvail(ctx)<px(240) then
        prop.enum(ctx,'Monitor','##recmonitor',monitor,monitors,{0,1,2},function(v)
          edit(state,'Set record monitoring',api.track.set_monitor,v)
        end,{default=0})
      else
        prop.row(ctx,'Monitor',function()
          local gap=px(2)
          local w=(reaper.ImGui_GetContentRegionAvail(ctx)-2*gap)/3
          for n,label in ipairs({'Off','On','Tape'}) do
            if n>1 then reaper.ImGui_SameLine(ctx,0,gap) end
            local pressed=hardware.button(ctx,'##monitor_'..n,nil,label,w,nil,monitor==n-1,nil,monitors[n],nil,'status')
            local changed,value=controls.choice(ctx,monitor,{0,1,2},0)
            if changed or (pressed and monitor~=n-1) then
              edit(state,'Set record monitoring',api.track.set_monitor,changed and value or n-1)
            end
          end
        end)
      end
      prop.checkbox(ctx,'Arm on select','##autoarm',shared(state,api.track.auto_arm),function(v)
        edit(state,'Set automatic record arm',function(track,enabled)
          if enabled then api.track.set_arm(track,reaper.IsTrackSelected(track)) end
          api.track.set_auto_arm(track,enabled)
        end,v)
      end)
      prop.tooltip(ctx,'Automatically arm while selected in REAPER. Deselecting disarms this track.')
      input_fx_control(ctx,t)
      state.input_controls_visible=regular and mode_visible and reaper.ImGui_IsItemVisible(ctx)
    end
    if group(2,'route','ROUTING') then
      routing_summary(ctx,state)
      prop.number(ctx,'Channels','##trackch',shared(state,api.track.channels),function(v)
        edit(state,'Set track channels',api.track.set_channels,math.max(2,math.min(128,math.floor(v/2+0.5)*2)))
      end,'%.0f',{step=2,quantum=2,min=2,max=128,default=2,on_delta=delta_editor(state,'Adjust track channels',api.track.channels,api.track.set_channels,2,128,2),tooltip='Even channel counts from 2 to 128.'})
      prop.checkbox(ctx,'Parent send','##mainsend',shared(state,api.track.mainsend),function(v)
        edit(state,'Set parent/master send',api.track.set_mainsend,v)
      end,true)
      if regular then folder_role(ctx,state) end
      if prop.section(ctx,state,'route_details','Pan settings',false) then
        prop.enum(ctx,'Pan mode','##trackpanmode',shared(state,pan.mode),pan.mode_labels,pan.mode_values,function(v)
          edit(state,'Set track pan mode',pan.set_mode,v)
        end,{default=-1,tooltip='Stereo balance, stereo pan or independent left/right pan. Project default follows this project\'s pan mode.'})
        prop.enum(ctx,'Pan law','##trackpanlaw',shared(state,pan.law),pan.law_labels,pan.law_values,function(v)
          edit(state,'Set track pan law',pan.set_law,v)
        end,{default=-1,tooltip='Center attenuation; + gain enables REAPER\'s gain compensation. Existing pan taper is preserved.'})
      end
    end
    if group(3,'automation','AUTOMATION') then
      local function change(v) edit(state,'Set automation mode',api.track.set_automation,v) end
      local full=mode=='__MIXED__' and 'Mixed' or automodes[mode+1] or 'Custom'
      local opts={default=0,tooltip='Automation · '..full}
      local avail=reaper.ImGui_GetContentRegionAvail(ctx)
      if avail<px(98)+header_text_width(ctx,'Latch preview') then
        reaper.ImGui_SetNextItemWidth(ctx,-1)
        if header_text_width(ctx,full)+px(31)>avail then
          opts.preview=({['Trim/Read']='Trim',['Latch preview']='Preview'})[full]
        end
        local changed,out=controls.enum_combo(ctx,'##trackauto',mode,automodes,{0,1,2,3,4,5},opts)
        if changed then change(out) end
      else
        prop.enum(ctx,'Automation','##trackauto',mode,automodes,{0,1,2,3,4,5},change,opts)
      end
      if t~=master and track_actions.available('envelopes') and hardware.button(ctx,'##trackenvelopes','envelope',
          reaper.ImGui_GetContentRegionAvail(ctx)<px(225) and 'Envelopes' or 'Open envelopes',-1,nil,false,nil,'Open envelopes') then
        track_actions.queue('envelopes',{t})
      end
      fx_parameters.draw(ctx,state)
    end
    if group(4,'tools','TOOLS') then
      if regular and prop.section(ctx,state,'track_print','Freeze & render',false) then
        freeze_controls(ctx,state)
        track_tools.render(ctx,state)
      end
      if prop.section(ctx,state,'track_advanced','Timing'..(offset and ' · Offset on' or ''),false) then
        prop.enum(ctx,'Timebase','##tracktb',shared(state,api.track.timebase),timebases,{-1,0,1,2},function(v)
          edit(state,'Set track timebase',api.track.set_timebase,v)
        end,{default=-1})
        playback_offset(ctx,state)
      end
      if prop.section(ctx,state,'track_placement','Placement & lanes',false) then
        placement_controls(ctx,state)
      end
      track_tools.draw(ctx,state)
      track_notes.draw(ctx,state,M.reveal_note)
      M.reveal_note=nil
    end
  end,state.empty_event_height)
  if content and not all then M.fit_height=math.ceil(body_y-hy+content+px(3)) end
end

return M
