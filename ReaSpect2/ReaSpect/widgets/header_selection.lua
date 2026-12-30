local M={}
local pending
local frame=0
function M.begin_frame()
  frame=frame+1
  if pending and frame>pending.frame+1 then pending=nil end
end

function M.select(track,items,toggle)
  local r=reaper
  if items then track=r.GetMediaItem_Track(items[1]) end
  if not track then return end
  require('ReaSpect.core.undo').flush_gestures()
  if items then
    local add=not toggle or not r.IsMediaItemSelected(items[1])
    if not toggle then
      local keep={}
      for _,item in ipairs(items) do keep[item]=true end
      for i=r.CountSelectedMediaItems(0)-1,0,-1 do
        local item=r.GetSelectedMediaItem(0,i)
        if not keep[item] then r.SetMediaItemSelected(item,false) end
      end
    end
    for _,item in ipairs(items) do r.SetMediaItemSelected(item,add) end
    if not add then r.UpdateArrange();return end
  end
  if toggle then
    r.SetTrackSelected(track,items~=nil or not r.IsTrackSelected(track))
  else
    r.SetOnlyTrackSelected(track)
  end
  if items then require('ReaSpect.core.state').header_focus=track end
  r.UpdateArrange()
end

-- Called just after the invisible button. Only names reserve a double-click.
function M.hit(ctx,clicked,track,items,rename)
  local r=reaper
  local target=items and items[1] or track
  local hovered=r.ImGui_IsItemHovered(ctx)
  if hovered then
    if r.ImGui_SetMouseCursor and r.ImGui_MouseCursor_Hand then
      r.ImGui_SetMouseCursor(ctx,r.ImGui_MouseCursor_Hand())
    end
    local x,y=r.ImGui_GetItemRectMin(ctx)
    local right,bottom=r.ImGui_GetItemRectMax(ctx)
    r.ImGui_DrawList_AddRectFilled(r.ImGui_GetWindowDrawList(ctx),x,y,right,bottom,0xFFFFFF16,2)
    if rename and r.ImGui_IsMouseDoubleClicked(ctx,0) then
      pending=nil
      return true
    end
  end
  if clicked then
    pending=nil
    local ctrl=(r.ImGui_GetKeyMods(ctx)&r.ImGui_Mod_Ctrl())~=0
    if not rename or ctrl then M.select(track,items,ctrl);return end
    local delay=r.ImGui_ConfigVar_MouseDoubleClickTime and r.ImGui_GetConfigVar(ctx,r.ImGui_ConfigVar_MouseDoubleClickTime()) or .30
    pending={target=target,at=r.time_precise()+delay,frame=frame}
  elseif rename and pending and pending.target==target then
    if frame~=pending.frame+1 or r.ImGui_IsMouseClicked(ctx,0) or r.ImGui_IsMouseClicked(ctx,1) then
      pending=nil
    elseif r.time_precise()>=pending.at then
      pending=nil
      M.select(track,items,false)
    else pending.frame=frame end
  end
end
return M
