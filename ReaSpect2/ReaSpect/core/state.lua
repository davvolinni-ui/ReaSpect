local api = require('ReaSpect.core.reaper_api')
local persist = require('ReaSpect.core.persistence')
local M = {}

M.fit_track=persist.get_bool('fit_track',true)
M.remember_selection=persist.get_bool('remember_selection',true)
M.show_track_icon=persist.get_bool('show_track_icon',false)
M.panels = {
  track = persist.get_bool('panel_track', true),
  item = persist.get_bool('panel_item', true),
  channel = persist.get_bool('panel_channel', true),
}
M.channel_rack_only = persist.get_bool('channel_rack_only', false)
function M.channel_mode()
  return not M.panels.channel and 2 or (M.channel_rack_only and 1 or 0)
end
function M.cycle_channel(backwards)
  M.set_channel_mode((M.channel_mode()+(backwards and -1 or 1))%3)
end
function M.set_channel_mode(mode)
  if mode~=0 and mode~=1 and mode~=2 then return end
  M.panels.channel=mode~=2
  M.channel_rack_only=mode==1
  persist.set_bool('panel_channel',M.panels.channel)
  persist.set_bool('channel_rack_only',M.channel_rack_only)
end
M.heights = {track=persist.get_num('height_track',0.27),item=persist.get_num('height_item',0.35),
             channel=persist.get_num('height_channel',0.38)}
M.sections = {
  inserts=persist.get_bool('section_inserts', true), sends=persist.get_bool('section_sends', false), receives=persist.get_bool('section_receives', false),
  item_fades=persist.get_bool('section_item_fades', false), item_source=persist.get_bool('section_item_source', false), item_stretch=persist.get_bool('section_item_stretch', false),
  item_timing=persist.get_bool('section_item_timing', false),
  item_audio_subset=persist.get_bool('section_item_audio_subset', true), item_midi_subset=persist.get_bool('section_item_midi_subset', true),
  route_details=persist.get_bool('section_route_details',false),
  track_advanced=persist.get_bool('section_track_advanced', false),
  track_placement=persist.get_bool('section_track_placement',persist.get_bool('section_track_advanced',false)),
  track_print=persist.get_bool('section_track_print',false),
  track_icons=persist.get_bool('section_track_icons',false),
  track_tools=persist.get_bool('section_track_tools', false),
  track_notes=persist.get_bool('section_track_notes', false),
  track_fx_parameters=persist.get_bool('section_track_fx_parameters', false),
  -- A nil preference lets the Recording section follow the track's context
  -- until the user chooses to expand or collapse it.
  track_recording=persist.get_bool('section_track_recording', nil),
}
-- Older previews allowed all three detail groups to remain open.
if M.sections.item_stretch then M.sections.item_timing=false;M.sections.item_source=false
elseif M.sections.item_timing then M.sections.item_source=false end
M.selected_track, M.selected_tracks, M.selected_items, M.active_take = nil, {}, {}, nil
M.project_change, M.project = -1, nil

local function valid_track(t, enumerate)
  if not t then return false end
  if reaper.ValidatePtr2 and not reaper.ValidatePtr2(0,t,'MediaTrack*') then return false end
  if not enumerate then return true end
  if reaper.GetMasterTrack and reaper.GetMasterTrack(0)==t then return true end
  -- Enumerating tracks is only done when validating the latched context, not every frame.
  for i=0,(reaper.CountTracks(0) or 0)-1 do if reaper.GetTrack(0,i)==t then return true end end
  return false
end

local previous_tracks, previous_items, previous_owners = {}, {}, {}
local previous_touched
local function same(a,b)
  if #a~=#b then return false end
  for i=1,#a do if a[i]~=b[i] then return false end end
  return true
end
local function contains(list,object)
  for _,value in ipairs(list) do if value==object then return true end end
  return false
end
local function read_tracks()
  local tracks={}
  local count=reaper.CountSelectedTracks2 and reaper.CountSelectedTracks2(0,true) or reaper.CountSelectedTracks(0)
  for i=0,count-1 do
    tracks[#tracks+1]=reaper.GetSelectedTrack2 and reaper.GetSelectedTrack2(0,i,true) or reaper.GetSelectedTrack(0,i)
  end
  return tracks
end

local all_revision,previous_mode
local function refresh_selection(project,revision)
  local switched=project~=M.project
  if switched then
    previous_tracks,previous_items,previous_owners={},{},{}
    previous_touched=nil
    M.selected_track=nil
    M.project=project
  end
  local tracks = read_tracks()
  local raw_items,owners = {},{}
  local n = reaper.CountSelectedMediaItems(0)
  -- Indexed selected-item lookups get expensive on dense selections.
  -- Only reuse a complete project selection: equal counts alone cannot
  -- distinguish two different partial selections.
  local total=n>=256 and reaper.CountMediaItems and reaper.CountMediaItems(0)
  local complete=total==n and reaper.GetProjectStateChangeCount and revision
  local touched=reaper.GetLastTouchedTrack and reaper.GetLastTouchedTrack()
  if complete and not switched and not M.header_focus and previous_mode==M.remember_selection and all_revision==complete and #previous_items==n then
    if touched==previous_touched and same(tracks,previous_tracks) then
      return false
    end
    raw_items,owners=previous_items,previous_owners
  elseif total and n*4>=total and reaper.GetTrackMediaItem and reaper.IsMediaItemSelected then
    for index=0,reaper.CountTracks(0)-1 do
      local owner=reaper.GetTrack(0,index)
      for i=0,reaper.CountTrackMediaItems(owner)-1 do
        local item=reaper.GetTrackMediaItem(owner,i)
        if n==total or reaper.IsMediaItemSelected(item) then
          raw_items[#raw_items+1]=item
          owners[item]=owner
        end
      end
      if #raw_items==n then break end
    end
  else
    for i=0,n-1 do
      local item=reaper.GetSelectedMediaItem(0,i)
      raw_items[#raw_items+1]=item
      owners[item]=reaper.GetMediaItem_Track(item)
    end
  end
  all_revision=complete
  previous_mode=M.remember_selection
  local track_changed=not same(tracks,previous_tracks)
    or (touched~=previous_touched and contains(tracks,touched))
  local item_changed=not same(raw_items,previous_items)
  local new_item
  for _,item in ipairs(raw_items) do
    if not previous_owners[item] or previous_owners[item]~=owners[item] then
      new_item=new_item or item
      if owners[item]==touched then new_item=item;break end
    end
  end
  -- The newest event selection (or moving it to another track) owns focus.
  -- A track-only change wins over an old event selection on another track.
  local tr=M.selected_track
  local focus=M.header_focus
  M.header_focus=nil
  if not switched and focus and contains(tracks,focus) then tr=focus
  elseif new_item then tr=owners[new_item]
  elseif track_changed and (#tracks>0 or not M.remember_selection) then
    tr=contains(tracks,touched) and touched or tracks[1]
  elseif item_changed and #raw_items>0 then
    local on_track=false
    for _,item in ipairs(raw_items) do if owners[item]==tr then on_track=true;break end end
    if not on_track then tr=owners[raw_items[1]] end
  end
  -- Return to the real track selection once an out-of-selection event clears.
  if not M.remember_selection and #raw_items==0 and not contains(tracks,tr) then
    tr=contains(tracks,touched) and touched or tracks[1]
  end
  if not valid_track(tr,false) then tr=tracks[1] end
  -- A newly selected event may focus a track outside the host selection.
  -- Keep the host untouched and restrict track edits to the displayed owner.
  local host_tracks=tracks
  M.focus_only=tr~=nil and not contains(tracks,tr)
  if M.focus_only then tracks={tr} end
  -- Track-only navigation leaves the event group on its own track.
  local owner=tr
  if M.remember_selection and not switched and not item_changed and not new_item then
    local first=M.selected_items[1]
    owner=owners[first] or tr
  end
  local items={}
  for _,item in ipairs(raw_items) do if owners[item]==owner then items[#items+1]=item end end
  M.other_track_items=#raw_items-#items
  -- Never leave an invisible batch edit armed after deselection.
  if M.remember_selection and not switched and #raw_items==0 then
    local first=M.selected_items[1]
    if first and reaper.ValidatePtr2(0,first,'MediaItem*') then
      owner=reaper.GetMediaItem_Track(first)
      if valid_track(owner,false) then items={first} end
    end
  end
  M.event_track=items[1] and owner or nil
  M.event_held=#items>0 and #raw_items==0
  M.track_held=M.focus_only and (#raw_items==0 or owner~=tr)
  previous_tracks,previous_items,previous_owners=host_tracks,raw_items,owners
  previous_touched=touched
  local take = #items > 0 and api.item.take(items[1]) or nil
  local changed = switched or tr~=M.selected_track or not same(tracks,M.selected_tracks)
    or not same(items,M.selected_items) or take~=M.active_take
  M.selected_track,M.selected_tracks,M.selected_items,M.active_take=tr,tracks,items,take
  return changed
end

function M.update()
  local pc = reaper.GetProjectStateChangeCount and reaper.GetProjectStateChangeCount(0) or 0
  local current_project = reaper.EnumProjects and select(1,reaper.EnumProjects(-1,'')) or M.project
  local sel_changed = refresh_selection(current_project,pc)
  local changed = sel_changed or pc ~= M.project_change
  M.project_change = pc
  if changed then
    M.fx, M.sends, M.receives = nil, nil, nil
  end
  return changed
end

function M.get_fx() if not M.fx then M.fx=api.track_fx(M.selected_track) end return M.fx end
function M.get_sends() if not M.sends then M.sends=api.sends(M.selected_track) end return M.sends end
function M.get_receives() if not M.receives then M.receives=api.receives(M.selected_track) end return M.receives end
-- Overlay only layout choices. Edits and selection changes still reach live state.
function M.focus_view(key)
  local view={focus_panel=key,panels={[key]=true},channel_rack_only=false}
  if key~='channel' then
    local sections={track_recording=true}
    for name in pairs(M.sections) do sections[name]=true end
    view.sections=sections
    local overrides={}
    view.set_section=function(name,value)
      sections[name]=value
      overrides[name]=true
    end
    if key=='track' then
      sections.track_print,sections.track_placement,sections.track_icons,sections.track_tools=false,false,false,false
      sections.track_advanced,sections.track_notes,sections.track_fx_parameters=false,false,false
      local last_track
      view.track_defaults=function(track,offset,notes)
        if last_track~=track then
          last_track=track
          overrides.track_advanced,overrides.track_notes,overrides.track_fx_parameters=nil,nil,nil
        end
        if not overrides.track_advanced then sections.track_advanced=offset end
        if not overrides.track_notes then sections.track_notes=not not notes end
      end
      view.fx_default=function(count)
        if not overrides.track_fx_parameters then sections.track_fx_parameters=count>0 end
      end
    end
  end
  return setmetatable(view,{__index=M,__newindex=M})
end

function M.set_panel(name, value) M.panels[name]=value; persist.set_bool('panel_'..name,value) end
function M.set_height(name, value) M.heights[name]=value; persist.set('height_'..name,value) end
function M.set_section(name, value) M.sections[name]=value; persist.set_bool('section_'..name,value) end

return M
