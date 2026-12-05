local M = {}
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
  reaper.Undo_OnStateChangeEx2(edit.project,edit.label,-1,-1)
end

function M.set_context(value)
  if context~=value then M.flush_wheel();M.flush_gestures();context=value end
end

function M.property_gesture(ctx,id,label,changed,fn)
  M.gesture(ctx,id,label,changed,function()
    inline_depth=inline_depth+1
    local ok,err=pcall(fn)
    inline_depth=inline_depth-1
    if not ok then error(err) end
  end)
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
  if wheel_edit and (reaper.time_precise()-wheel_edit.time>=0.25
      or (reaper.EnumProjects and reaper.EnumProjects(-1,'')~=wheel_edit.project)) then M.flush_wheel() end
end

function M.begin(label)
  M.flush_wheel()
  M.flush_gestures()
  M.project=active_project()
  begin_block(M.project)
  M.label = label
end

function M.finish(label)
  local name = label or M.label or 'ReaSpect edit'
  end_block(M.project or 0,name)
  M.label = nil
  M.project = nil
end

function M.edit(label, fn)
  if inline_depth>0 then return fn() end
  -- Publish once after a wheel burst, with no native block across callbacks.
  if wheel_source and reaper.time_precise then
    local project=active_project()
    if wheel_edit and (wheel_edit.label~=label or wheel_edit.project~=project) then M.flush_wheel() end
    if not wheel_edit then
      M.flush_gestures()
    end
    local ok,err=pcall(fn)
    wheel_edit={project=project,label=label,time=reaper.time_precise()}
    if not ok then
      M.flush_wheel()
      if reaper.ShowConsoleMsg then reaper.ShowConsoleMsg('ReaSpect: '..tostring(err)..'\n') end
    end
    return ok
  end
  M.begin(label)
  local ok, err = pcall(fn)
  M.finish(label)
  if not ok then reaper.ShowConsoleMsg('ReaSpect: '..tostring(err)..'\n') end
  return ok
end

-- REAPER can close a native undo block with "ReaScript: Run" when a deferred
-- callback returns. Apply each movement live and name the snapshot on release.
function M.gesture(ctx, id, label, changed, fn)
  if changed and wheel_source and not M.gestures[id] then return M.edit(label,fn) end
  local active = M.gestures[id]
  local held = reaper.ImGui_IsItemActive and reaper.ImGui_IsItemActive(ctx)
  local deactivated = reaper.ImGui_IsItemDeactivatedAfterEdit and reaper.ImGui_IsItemDeactivatedAfterEdit(ctx)
  if changed then
    if not held and not active then return M.edit(label,fn) end
    if not active then
      M.flush_wheel()
      M.flush_gestures()
      active={project=active_project(),label=label}
      M.gestures[id]=active
    end
    local ok,err=pcall(fn)
    if not ok then
      M.gestures[id]=nil
      snapshot(active)
      if reaper.ShowConsoleMsg then reaper.ShowConsoleMsg('ReaSpect: '..tostring(err)..'\n') end
      return
    end
  end
  if active and (deactivated or not held) then
    M.gestures[id]=nil
    snapshot(active)
  end
end

function M.flush_gestures()
  for id,edit in pairs(M.gestures) do
    M.gestures[id]=nil
    snapshot(edit)
  end
end

return M
