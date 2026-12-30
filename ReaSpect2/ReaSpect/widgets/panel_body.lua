local theme=require('ReaSpect.core.theme')
local controls=require('ReaSpect.widgets.controls')
local M={}

-- Headers belong to the fixed outer panel. Only the remaining body gets a
-- scroll region, so editing or scrolling never moves the track/event identity.
function M.draw(ctx,id,draw,reserve)
  local _,height=reaper.ImGui_GetContentRegionAvail(ctx)
  if not height or height<=(reserve or 0) then return false end
  height=height-(reserve or 0)
  reaper.ImGui_PushStyleVar(ctx,reaper.ImGui_StyleVar_WindowPadding(),0,0)
  reaper.ImGui_PushStyleVar(ctx,reaper.ImGui_StyleVar_ScrollbarSize(),theme.px(13))
  local visible=reaper.ImGui_BeginChild(ctx,id,-1,height,0,controls.scroll_flags())
  reaper.ImGui_PopStyleVar(ctx,2)
  local content
  if visible then
    local _,start=reaper.ImGui_GetCursorScreenPos(ctx)
    draw()
    local _,bottom=reaper.ImGui_GetCursorScreenPos(ctx)
    content=math.ceil(bottom-start)
    controls.scroll_end(ctx)
    reaper.ImGui_EndChild(ctx)
  end
  return visible,content
end

return M
