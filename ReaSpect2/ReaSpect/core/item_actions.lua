-- Native item dialogs must run after ImGui's windows have been ended.
local M = {}
local notice=require('ReaSpect.core.action_notice')
local pending = {}
local resolved = {}
local actions = {
  peaks = {id=40245, name='Peaks: Build any missing peaks for selected items', kind='audio', single=true},
  normalize = {id=42460, name='Item properties: Normalize items (peak/RMS/LUFS)...', kind='audio'},
  reverse = {id=41051, name='Item properties: Toggle take reverse', kind='audio'},
  properties = {id=40009, name='Item properties: Show media item/take properties'},
  source_properties = {id=40011, name='Item properties: Show media item source properties', single=true, take=true},
  midi_editor = {id=40153, name='Item: Open in built-in MIDI editor (set default behavior in preferences)', kind='midi'},
  take_fx = {single=true, take=true},
}

local function command(name)
  local action = actions[name]
  if not action then return nil end
  if resolved[name] ~= nil then return resolved[name] or nil end
  local section = reaper.SectionFromUniqueID and reaper.SectionFromUniqueID(0)
  -- IDs are REAPER's built-in main-section actions. Checking the installed
  -- action text also keeps newer actions unavailable on older REAPER versions.
  if section and reaper.kbd_getTextFromCmd then
    local description = reaper.kbd_getTextFromCmd(action.id, section)
    if description and description ~= '' then
      resolved[name] = action.id
      return action.id
    end
  end
  -- Only an exact native description can resolve a missing ID; never use a
  -- partial match that could select a script or a destructive variation.
  if section and reaper.kbd_enumerateActions then
    for index=0,100000 do
      local id, description = reaper.kbd_enumerateActions(section, index)
      if not id or id == 0 then break end
      if description == action.name then
        local named = reaper.ReverseNamedCommandLookup and reaper.ReverseNamedCommandLookup(id)
        if not named or named == '' then resolved[name]=id; return id end
      end
    end
  end
  resolved[name] = false
end

local function ready()
  return reaper.Main_OnCommandEx and reaper.EnumProjects and reaper.ValidatePtr2
    and reaper.CountSelectedMediaItems and reaper.GetSelectedMediaItem
    and reaper.SetMediaItemSelected and reaper.GetActiveTake
end

function M.available(name)
  if name == 'take_fx' then
    return reaper.EnumProjects ~= nil and reaper.ValidatePtr2 ~= nil
      and reaper.GetActiveTake ~= nil and reaper.TakeFX_Show ~= nil
  end
  return ready() and command(name) ~= nil or false
end

local function valid_target(project, target, action)
  if not reaper.ValidatePtr2(project, target.item, 'MediaItem*') then return false end
  local take = reaper.GetActiveTake(target.item)
  if take ~= target.take then return false end
  if target.owner and reaper.GetMediaItem_Track(target.item)~=target.owner then return false end
  if target.guid then
    local ok,guid=reaper.GetSetMediaItemInfo_String(target.item,'GUID','',false)
    if not ok or guid~=target.guid then return false end
  end
  if action.take or action.kind then
    if not take or not reaper.ValidatePtr2(project, take, 'MediaItem_Take*') then return false end
  end
  if action.kind then
    if not reaper.TakeIsMIDI then return false end
    local midi = reaper.TakeIsMIDI(take)
    if (action.kind == 'midi') ~= midi then return false end
  end
  return true
end

function M.queue(name, items)
  if not M.available(name) or type(items) ~= 'table' or #items == 0 then return false end
  local action = actions[name]
  if action.single and #items ~= 1 then return false end
  local project = reaper.EnumProjects(-1, '')
  if not project then return false end
  local targets, seen = {}, {}
  for _,item in ipairs(items) do
    if not reaper.ValidatePtr2(project, item, 'MediaItem*') then return false end
    local target = {item=item, take=reaper.GetActiveTake(item)}
    if not valid_target(project, target, action) then return false end
    if reaper.GetMediaItem_Track then target.owner=reaper.GetMediaItem_Track(item) end
    if reaper.GetSetMediaItemInfo_String then
      local ok,guid=reaper.GetSetMediaItemInfo_String(item,'GUID','',false)
      if ok and guid~='' then target.guid=guid end
    end
    if not seen[item] then targets[#targets+1]=target; seen[item]=true end
  end
  pending[#pending+1] = {project=project, targets=targets, name=name,
    command=(name=='midi_editor' and require('ReaSpect.core.piano_roll').resolve())
      or (name ~= 'take_fx' and command(name) or nil)}
  return true
end

local function project_open(project)
  for index=0,10000 do
    local current = reaper.EnumProjects(index, '')
    if not current then return false end
    if current == project then return true end
  end
  return false
end

local function perform(request)
  local project, action = request.project, actions[request.name]
  -- A queued click never switches tabs or writes into a background project.
  if reaper.EnumProjects(-1, '') ~= project then return notice.cancel(request.name,'The active project changed.') end
  for _,target in ipairs(request.targets) do
    if not valid_target(project, target, action) then return notice.cancel(request.name,'An event moved, disappeared or changed takes.') end
  end
  if request.name == 'take_fx' then
    reaper.TakeFX_Show(request.targets[1].take, -1, 1)
    return
  end
  local selected = {}
  for index=0,reaper.CountSelectedMediaItems(project)-1 do
    selected[#selected+1] = reaper.GetSelectedMediaItem(project, index)
  end
  -- SelectAllMediaItems publishes its own undo point. Change only the
  -- difference, and include selection restoration in non-modal Reverse.
  local wanted,original={},{}
  for _,target in ipairs(request.targets) do wanted[target.item]=true end
  for _,item in ipairs(selected) do original[item]=true end
  local reverse=request.name=='reverse'
  local undo=require('ReaSpect.core.undo')
  if reverse then undo.begin('Reverse take') end
  local ok, err = pcall(function()
    for item in pairs(original) do if not wanted[item] then reaper.SetMediaItemSelected(item,false) end end
    for item in pairs(wanted) do if not original[item] then reaper.SetMediaItemSelected(item,true) end end
    -- Native dialogs manage their own transactions.
    reaper.Main_OnCommandEx(request.command, 0, project)
  end)
  if project_open(project) then
    for i=reaper.CountSelectedMediaItems(project)-1,0,-1 do
      local item=reaper.GetSelectedMediaItem(project,i)
      if item and not original[item] then reaper.SetMediaItemSelected(item,false) end
    end
    for _,item in ipairs(selected) do
      if reaper.ValidatePtr2(project, item, 'MediaItem*') then reaper.SetMediaItemSelected(item, true) end
    end
    if reaper.UpdateArrange then reaper.UpdateArrange() end
  end
  if reverse then undo.finish() end
  if not ok then
    notice.show('Action failed',tostring(err))
    require('ReaSpect.core.diagnostics').event('action_error','item.'..request.name..': '..tostring(err))
    if reaper.ShowConsoleMsg then reaper.ShowConsoleMsg('ReaSpect2: '..tostring(err)..'\n') end
  end
  return ok
end

function M.process()
  if #pending>0 then
    local undo=require('ReaSpect.core.undo')
    undo.flush_wheel()
    undo.flush_gestures()
  end
  local requests = pending
  pending = {}
  local diagnostics=require('ReaSpect.core.diagnostics')
  for _,request in ipairs(requests) do
    diagnostics.event('action_begin','item.'..request.name)
    if perform(request)~=false then diagnostics.event('action_end','item.'..request.name) end
  end
end

return M
