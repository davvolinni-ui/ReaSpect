local hardware=require('ReaSpect.widgets.hardware')
local api=require('ReaSpect.core.reaper_api')
local prop=require('ReaSpect.widgets.property')
local selection=require('ReaSpect.core.item_selection')
local audio=require('ReaSpect.inspectors.audio')
local midi=require('ReaSpect.inspectors.midi')
local header=require('ReaSpect.widgets.event_header')
local take_source=require('ReaSpect.widgets.take_source')
local actions=require('ReaSpect.core.item_actions')
local theme=require('ReaSpect.core.theme')
local controls=require('ReaSpect.widgets.controls')
local panel_body=require('ReaSpect.widgets.panel_body')
local M={}

local colors=require('ReaSpect.core.inspector_color')

local function event_name(item)
  local take=api.item.take(item)
  if take then
    local name=api.take.name(take)
    if name~='' then return name end
    local source=reaper.GetMediaItemTake_Source(take)
    local filename=source and reaper.GetMediaSourceFileName(source) or ''
    if filename~='' then return filename:match('[^/\\\\]+$') or filename end
    return api.take.is_midi(take) and 'MIDI event' or 'Audio event'
  end
  local _,notes=reaper.GetSetMediaItemInfo_String(item,'P_NOTES','',false)
  return notes and notes~='' and (notes:match('[^\r\n]+') or 'Empty event') or 'Empty event'
end

local function draw_header(ctx,context,on_expand,native,mixed)
  local items=context.items
  local item=items[1]
  local take=api.item.take(item)
  local kind_names={audio='Audio event',midi='MIDI event',empty='Empty event',mixed='Mixed events'}
  local track=reaper.GetMediaItem_Track(item)
  local caption=kind_names[context.kind]
  local name=event_name(item)
  local badge=tostring(math.floor(reaper.GetMediaItemInfo_Value(item,'IP_ITEMNUMBER') or 0)+1)
  if #items>1 then
    badge=tostring(#items)
    name=#items..' events selected'
    caption=context.kind=='mixed' and ('All '..#items..' events · timing and switches') or (#items..' events · shared edits')
  elseif track then
    local number=reaper.GetMediaTrackInfo_Value(track,'IP_TRACKNUMBER')
    caption=caption..' · Track '..math.floor(number)
    if take and reaper.CountTakes(item)>1 then
      caption=caption..' · Take '..(math.floor(reaper.GetMediaItemInfo_Value(item,'I_CURTAKE'))+1)..'/'..reaper.CountTakes(item)
    end
  end
  if native==nil then native,mixed=colors.events(items,track and api.track.color(track) or 0) end
  header.draw(ctx,{
    items=items,
    on_expand=on_expand,id=context.scope,name=name,badge=badge,multiple=#items>1,kind=context.kind,color=native,mixed_color=mixed,caption=caption,show_caption=context.kind=='mixed',
    tooltip=name..'\n'..caption..(track and '\n'..api.track.name(track) or ''),
    on_color=function(v) selection.edit(items,'Set event color',colors.set_item,v) end,
    rename_text=take and api.take.name(take),
    on_rename=#items==1 and take and function(v) selection.edit({take},'Rename active take',api.take.set_name,v) end or nil,
  })
end

local function draw_flags(ctx,items)
  local fields={
    {'Loop','##event_loop',api.item.loop,api.item.set_loop,'Loop the source when the event extends beyond its source length.'},
    {'Lock','##event_lock',api.item.lock,api.item.set_lock,'Locks arrange edits. Inspector edits remain available.'},
    {'Mute','##event_mute',api.item.mute,api.item.set_mute,'Mute the selected events.'},
  }
  local width=(reaper.ImGui_GetContentRegionAvail(ctx)-8)/3
  for index,field in ipairs(fields) do
    if index>1 then reaper.ImGui_SameLine(ctx,0,4) end
    local value=selection.shared(items,field[3])
    local mixed=value==selection.MIXED
    local active=value==true
    local pressed=hardware.button(ctx,field[2],field[1]:lower(),field[1],width,theme.px(24),active,nil,nil,mixed,'status')
    local changed,out=controls.toggle(ctx,value,field[1]=='Loop')
    prop.tooltip(ctx,field[5]..'\nWheel up/down: on/off. Right-click: reset.'..(mixed and '\nMixed states: click to enable for all.' or (active and '\nEnabled' or '\nDisabled')))
    if pressed and not changed then out=not active end
    if pressed or changed then selection.edit(items,'Set event '..field[1]:lower(),field[4],out) end
  end
end

local function draw_timing(ctx,items)
  local position=api.item.position(items[1])
  for n=2,#items do position=math.min(position,api.item.position(items[n])) end
  prop.dual_number(ctx,'Position','##itempos',position,
    'Length','##itemlen',selection.shared(items,api.item.length),
    function(v)
      local delta=v-position
      selection.edit(items,'Move selected events',function(item) api.item.set_position(item,api.item.position(item)+delta) end)
    end,
    function(v) selection.edit(items,'Set event length',api.item.set_length,v) end,
    '%.3f s','%.3f s',
    {step=0.01,drag_step=0.01,tooltip=#items>1 and 'Start of the selection. Moves all selected events together, preserving their spacing.' or 'Event position in project seconds.'},
    {step=0.01,drag_step=0.01,min=0.001,on_delta=selection.delta_editor(items,'Adjust event lengths',api.item.length,api.item.set_length,0.001),tooltip='Event duration. Entering a length applies that duration to each selected event.'})
end

local function draw_timing_details(ctx,state,items)
  if not state.sections.item_timing then M.pending_end=nil;return end
  local function resize(v)
    selection.edit(items,'Set event end',function(i,value) api.item.set_length(i,math.max(0.001,value-api.item.position(i))) end,v)
  end
  local function clamped(v)
    local count=0
    for _,item in ipairs(items) do
      if v-api.item.position(item)<0.001 then count=count+1 end
    end
    return count
  end
  prop.number(ctx,'End (resize)','##itemend',selection.shared(items,function(i) return api.item.position(i)+api.item.length(i) end),function(v)
    M.pending_end=nil
    if #items>1 and clamped(v)>0 then M.pending_end=v else resize(v) end
  end,'%.3f s',{step=0.01,drag_step=0.01,commit_on_finish=true,on_delta=selection.delta_editor(items,'Adjust event ends',api.item.length,api.item.set_length,0.001),tooltip='Right edge in project seconds. Changes length while keeping each event start fixed.'})
  if M.pending_end then
    local value=M.pending_end
    reaper.ImGui_TextWrapped(ctx,('End %.3f s · %d events will shrink to 1 ms'):format(value,clamped(value)))
    if reaper.ImGui_Button(ctx,'Apply end') then resize(value);M.pending_end=nil end
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Button(ctx,'Cancel') then M.pending_end=nil end
  end
  prop.number(ctx,'Snap offset','##snap',selection.shared(items,api.item.snap),function(v)
    selection.edit(items,'Set event snap offset',api.item.set_snap,v)
  end,'%.3f s',{step=0.001,min=0,default=0,on_delta=selection.delta_editor(items,'Adjust snap offsets',api.item.snap,api.item.set_snap,0),tooltip='Snap/sync point, measured from the start of each event.'})
  local function timebase(i)
    local value=api.item.timebase(i)
    if value==1 and reaper.GetMediaItemInfo_Value(i,'C_AUTOSTRETCH')==1 then return 3 end
    return value
  end
  prop.enum(ctx,'Timebase','##item_timebase',selection.shared(items,timebase),
    {'Track / project','Time','Beats (pos/len/rate)','Beats (position)','Beats (auto-stretch)'},{-1,0,1,2,3},function(v)
      selection.edit(items,'Set event timebase',function(i,value)
        api.item.set_timebase(i,value==3 and 1 or value)
        reaper.SetMediaItemInfo_Value(i,'C_AUTOSTRETCH',value==3 and 1 or 0)
      end,v)
    end,{default=-1})
end

local function draw_fx(ctx,state,items,label)
  local targets={}
  for _,item in ipairs(items) do if api.item.take(item) then targets[#targets+1]=item end end
  if #targets==0 or not actions.available('take_fx') then return end
  local function count(item)
    return reaper.TakeFX_GetCount and reaper.TakeFX_GetCount(api.item.take(item)) or 0
  end
  local function controls()
    if state.focus_panel and #targets>1 then reaper.ImGui_SetNextItemWidth(ctx,-1) end
    if #targets==1 then
      local n=count(targets[1])
      local label=n>0 and (n..' FX · Open') or 'Add / Open…'
      if hardware.button(ctx,'##event_take_fx','event-fx',label,-1) then actions.queue('take_fx',targets) end
      prop.tooltip(ctx,'Open the active take FX chain.')
    elseif reaper.ImGui_BeginCombo(ctx,'##choose_take_fx','Choose event…') then
      for i,item in ipairs(targets) do
        if reaper.ImGui_Selectable(ctx,i..' · '..event_name(item)..' ('..count(item)..' FX)##fx_'..i,false) then
          actions.queue('take_fx',{item})
        end
      end
      reaper.ImGui_EndCombo(ctx)
    end
  end
  if state.focus_panel then
    if hardware.focus_heading(ctx,state,'event_fx','event-fx',label and label:upper() or 'EVENT FX') then controls() end
  else
    prop.row(ctx,label or 'Event FX',controls)
  end
end

local detail_keys={'item_stretch','item_timing','item_source'}
function M.detail(state,key)
  for _,other in ipairs(detail_keys) do
    if other~=key then state.set_section(other,false) end
  end
  if key and not state.sections[key] then state.set_section(key,true) end
end
local function detail_tabs(ctx,state,with_audio)
  local gap=theme.px(3)
  local n=with_audio and 3 or 2
  local width=(reaper.ImGui_GetContentRegionAvail(ctx)-(n-1)*gap)/n
  local function tab(key,icon,text,tip)
    if width<reaper.ImGui_CalcTextSize(ctx,'Source')+theme.px(29) then icon=nil end
    if hardware.button(ctx,'##section_'..key,icon,text,width,nil,state.sections[key],nil,tip,nil,'section') then
      local opening=not state.sections[key]
      M.detail(state,opening and key or nil)
      if opening then reaper.ImGui_SetScrollHereY(ctx,.08) end
    end
  end
  if with_audio then
    tab('item_stretch','pitch','Tune','Audio pitch, fine tuning, preserve pitch and algorithm')
    reaper.ImGui_SameLine(ctx,0,gap)
  end
  tab('item_timing','timing','Timing','Tempo, loop resizing, end, snap offset and timebase')
  reaper.ImGui_SameLine(ctx,0,gap)
  tab('item_source','source','Source','Take source and properties')

end

local function details(ctx,state,context)
  local with_audio=#context.audio>0 and (#context.midi==0 or not M.midi)
  if not state.focus_panel then detail_tabs(ctx,state,with_audio)
  elseif with_audio then hardware.focus_heading(ctx,state,'item_stretch','pitch','TUNING') end
  if state.sections.item_stretch and with_audio then audio.draw_tuning(ctx,context.audio) end
  if state.focus_panel then hardware.focus_heading(ctx,state,'item_timing','timing','TIMING') end
  if state.sections.item_timing then
    local subset=with_audio and context.audio or context.midi
    if #subset>0 then
      local prefix=context.kind=='mixed' and (with_audio and 'Audio only · ' or 'MIDI only · ') or ''
      prop.note(ctx,prefix..'Resize with tempo',prefix..'Tempo')
      require('ReaSpect.widgets.rate_buttons').draw(ctx,selection.takes(subset),with_audio and #subset==1 and subset[1] or nil)
      reaper.ImGui_Separator(ctx)
    end
    if context.kind=='mixed' then reaper.ImGui_TextDisabled(ctx,'All events') end
  end
  draw_timing_details(ctx,state,context.items)
  if state.focus_panel then hardware.focus_heading(ctx,state,'item_source','source','SOURCE') end
  if context.kind=='mixed' and state.sections.item_source then reaper.ImGui_TextDisabled(ctx,'Source · all events') end
  take_source.draw(ctx,state,context.items,context.kind)
end

function M.draw(ctx,state)
  local items=state.selected_items or {}
  if #items==0 then
    state.take_name_draft=nil
    M.pending_end=nil
    header.reset()
    if (state.other_track_items or 0)>0 then
      prop.note(ctx,'Selected events are on other tracks','Events on other tracks')
    else prop.note(ctx,'Select an event on this track','Select an event') end
    return
  end
  local context=selection.describe(items)
  if M.scope~=context.scope then M.pending_end=nil;M.scope=context.scope;M.controls_height=nil end
  prop.set_scope(ctx,'items:'..context.scope)
  reaper.ImGui_PushID(ctx,context.scope)
  draw_header(ctx,context,state.expand_event,state.event_native,state.event_mixed)
  reaper.ImGui_PopID(ctx)
  if (state.other_track_items or 0)>0 then
    local count=('%d of %d events'):format(#items,#items+state.other_track_items)
    prop.note(ctx,count..' · one track only',count)
  end
  local function audio_visible()
    return #context.audio>0 and (#context.midi==0 or not M.midi)
  end
  local function commands()
    local w=reaper.ImGui_GetContentRegionAvail(ctx)
    audio.draw_actions(ctx,context.audio,(w-4)/2)
  end
  local _,remaining=reaper.ImGui_GetContentRegionAvail(ctx)
  local spacing=reaper.ImGui_GetTextLineHeightWithSpacing(ctx)-reaper.ImGui_GetTextLineHeight(ctx)
  local gap=theme.px(4)
  local action_height=math.max(theme.px(25),reaper.ImGui_GetTextLineHeight(ctx)+theme.px(6))+spacing+gap
  local pinned=audio_visible() and (actions.available("normalize") or actions.available("reverse"))
    and remaining>=action_height+theme.px(4)
  local reserve=pinned and action_height or 0
  local waveform
  local _,content=panel_body.draw(ctx,state.focus_panel and '##event_focus' or '##event_body',function()
    reaper.ImGui_PushID(ctx,context.scope)
    take_source.draw_selector(ctx,state,items)
    reaper.ImGui_PopID(ctx)
    -- Choosing another take can change the inspector from audio to MIDI.
    if #items==1 and api.item.take(items[1])~=context.takes[1] then
      context=selection.describe(items)
    end
    prop.set_scope(ctx,'items:'..context.scope)
    reaper.ImGui_PushID(ctx,context.scope)
    if #items==1 and (context.kind=='audio' or context.kind=='midi') and reaper.GetProjectStateChangeCount then
      -- Fit the last row by borrowing height from the waveform before scrolling.
      local limit=pinned and M.controls_height and remaining-reserve-M.controls_height
      local _,height=require('ReaSpect.widgets.event_overview').draw(ctx,items[1],context.takes[1],context.kind=='midi',limit)
      waveform=height
    end
    draw_timing(ctx,items)
    draw_flags(ctx,items)
    if context.kind=='audio' then audio.draw(ctx,state,items)
    elseif context.kind=='midi' then midi.draw(ctx,state,items)
    elseif context.kind=='mixed' then
      local both=#context.audio>0 and #context.midi>0
      if not both then
        reaper.ImGui_TextDisabled(ctx,#context.audio>0 and 'Audio only · '..#context.audio or 'MIDI only · '..#context.midi)
      end
      if both then
        local width=(reaper.ImGui_GetContentRegionAvail(ctx)-4)/2
        if hardware.button(ctx,'##subset_audio',nil,'Audio only · '..#context.audio,width,nil,not M.midi,hardware.accent(),nil,nil,'status') then M.midi=false end
        reaper.ImGui_SameLine(ctx,0,4)
        if hardware.button(ctx,'##subset_midi',nil,'MIDI only · '..#context.midi,width,nil,M.midi,hardware.accent(),nil,nil,'status') then M.midi=true end
      end
      if #context.audio>0 and (not both or not M.midi) then
        audio.draw(ctx,state,context.audio)
      elseif #context.midi>0 then
        midi.draw(ctx,state,context.midi)
      end
    end
    if not pinned and audio_visible() then commands() end
    details(ctx,state,context)
    draw_fx(ctx,state,audio_visible() and context.audio or context.midi,context.kind=='mixed' and (audio_visible() and 'Audio FX' or 'MIDI FX') or nil)
    if pinned then reaper.ImGui_Dummy(ctx,1,theme.px(2)) end
    reaper.ImGui_PopID(ctx)
  end,reserve)
  if pinned and content and waveform then M.controls_height=content-waveform end
  if pinned and audio_visible() then
    local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
    local w=reaper.ImGui_GetContentRegionAvail(ctx)
    local edge=y+(gap-spacing)/2
    reaper.ImGui_DrawList_AddLine(reaper.ImGui_GetWindowDrawList(ctx),x,edge,x+w,edge,
      theme.is_light and 0x00000030 or 0xFFFFFF25,1)
    reaper.ImGui_SetCursorScreenPos(ctx,x,y+gap)
    reaper.ImGui_PushID(ctx,context.scope)
    commands()
    reaper.ImGui_PopID(ctx)
  end
end

return M
