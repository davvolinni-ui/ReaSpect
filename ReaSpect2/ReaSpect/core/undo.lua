local M = {}
-- VST3/CLAP may publish their serialized state a few audio blocks after
-- the parameter value. Snapshot after that update, outside a native block.
M.fx_settle=.08
M.gestures = {}
local wheel_source=false
local wheel_edit
local inline_depth=0
local context

local function active_project()
  return reaper.EnumProjects and reaper.EnumProjects(-1,'') or 0
end

local function begin_block(project)
  if reaper.Undo_BeginBlock2 then reaper.Undo_BeginBlock2(project) else reaper.Undo_BeginBlock() end
end

local function end_block(project,label)
  if reaper.Undo_EndBlock2 then reaper.Undo_EndBlock2(project,label,-1) else reaper.Undo_EndBlock(label,-1) end
end

local function snapshot(edit)
  -- A deferred gesture may finish after its project tab was closed.
  if reaper.ValidatePtr and edit.project~=0 and not reaper.ValidatePtr(edit.project,'ReaProject*') then return end
  reaper.Undo_OnStateChangeEx2(edit.project,edit.label,-1,-1)
end

function M.set_context(value)
  if context~=value then M.flush_gestures();M.flush_wheel();context=value end
end

function M.property_gesture(ctx,id,label,changed,fn,settle)
  M.gesture(ctx,id,label,changed,function()
    inline_depth=inline_depth+1
    local ok,err=pcall(fn)
    inline_depth=inline_depth-1
    if not ok then error(err) end
  end,settle)
end

function M.wheel_source(value) wheel_source=value end

function M.flush_wheel()
  local pending=wheel_edit
  wheel_edit=nil
  if pending then
    snapshot(pending)
  end
end

function M.poll()
  if wheel_edit and (reaper.time_precise()-wheel_edit.time>=(wheel_edit.delay or .25)
      or (reaper.EnumProjects and reaper.EnumProjects(-1,'')~=wheel_edit.project)) then M.flush_wheel() end
end

function M.begin(label)
  M.flush_gestures()
  M.flush_wheel()
  M.project=active_project()
  begin_block(M.project)
  M.label = label
end

function M.finish(label)
  local name = label or M.label or 'ReaSpect2 edit'
  end_block(M.project or 0,name)
  M.label = nil
  M.project = nil
end

function M.edit(label, fn, control,settle)
  if inline_depth>0 then return fn() end
  -- Publish once after a wheel burst, with no native block across callbacks.
  if (wheel_source or settle) and reaper.time_precise then
    local project=active_project()
    local delay=not wheel_source and settle or nil
    if wheel_edit and (delay or wheel_edit.delay or wheel_edit.label~=label or wheel_edit.control~=control or wheel_edit.project~=project) then M.flush_wheel() end
    if not wheel_edit then
      M.flush_gestures()
      M.flush_wheel()
    end
    local ok,err=pcall(fn)
    wheel_edit={project=project,label=label,control=control,time=reaper.time_precise(),delay=delay}
    if not ok then
      M.flush_wheel()
      if reaper.ShowConsoleMsg then reaper.ShowConsoleMsg('ReaSpect2: '..tostring(err)..'\n') end
    end
    return ok
  end
  M.begin(label)
  local ok, err = pcall(fn)
  M.finish(label)
  if not ok then reaper.ShowConsoleMsg('ReaSpect2: '..tostring(err)..'\n') end
  return ok
end

-- REAPER can close a native undo block with "ReaScript: Run" when a deferred
-- callback returns. Apply each movement live and name the snapshot on release.
local function finish_gesture(edit)
  if not edit.delay then return snapshot(edit) end
  M.flush_wheel()
  edit.time=reaper.time_precise()
  wheel_edit=edit
end

function M.gesture(ctx, id, label, changed, fn,settle)
  if changed and wheel_source and not M.gestures[id] then return M.edit(label,fn,id) end
  local active = M.gestures[id]
  local held = reaper.ImGui_IsItemActive and reaper.ImGui_IsItemActive(ctx)
  local deactivated = reaper.ImGui_IsItemDeactivatedAfterEdit and reaper.ImGui_IsItemDeactivatedAfterEdit(ctx)
  if changed then
    if not held and not active then return M.edit(label,fn,id,settle) end
    if not active then
      M.flush_gestures()
      M.flush_wheel()
      active={project=active_project(),label=label,delay=settle}
      M.gestures[id]=active
    end
    local ok,err=pcall(fn)
    if not ok then
      M.gestures[id]=nil
      snapshot(active)
      if reaper.ShowConsoleMsg then reaper.ShowConsoleMsg('ReaSpect2: '..tostring(err)..'\n') end
      return
    end
  end
  if active and (deactivated or not held) then
    M.gestures[id]=nil
    finish_gesture(active)
  end
end

function M.flush_gestures()
  for id,edit in pairs(M.gestures) do
    M.gestures[id]=nil
    finish_gesture(edit)
  end
end

return M
