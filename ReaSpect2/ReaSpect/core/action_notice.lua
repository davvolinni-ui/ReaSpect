-- Session-only feedback for deferred actions. Never write project metadata.
local M={}
local current
local function now() return reaper.time_precise and reaper.time_precise() or os.clock() end
function M.show(title,detail)
  current={title=title,detail=detail,expires=now()+7}
end
function M.cancel(name,reason)
  local label=tostring(name):gsub('_',' '):gsub('^%l',string.upper)
  M.show('Canceled',label..' canceled. '..reason)
  return false
end
function M.get()
  if current and now()>=current.expires then current=nil end
  return current
end
function M.dismiss() current=nil end
return M
