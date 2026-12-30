local r=reaper
local controls=require('ReaSpect.widgets.controls')
local state=require('ReaSpect.core.state')
local persist=require('ReaSpect.core.persistence')
local theme=require('ReaSpect.core.theme')
local hardware=require('ReaSpect.widgets.hardware')
local px=theme.px
local M={}
local modes={'Mixer + FX / Sends','FX / Sends only','Hidden'}
local presets={
  {'Track',.48,.24,.28},
  {'Event',.21,.52,.27},
  {'Mixer',.20,.25,.55}
}
local keys={'track','item','channel'}
local savedKey='layout_favorite'
local undoKey='layout_previous'
function M.current()
  return {state.heights.track,state.heights.item,state.heights.channel,
    state.panels.track and 1 or 0,state.panels.item and 1 or 0,state.channel_mode()}
end
local function store(key)
  persist.set(key,table.concat(M.current(),','))
end
local function read(key)
  local data={}
  for part in persist.get(key,''):gmatch('[^,]+') do
    local n=tonumber(part)
    if not n then return end
    data[#data+1]=n
  end
  if #data~=6 then return end
  for i=1,3 do if data[i]<=0 or data[i]>1 then return end end
  for i=4,6 do if data[i]%1~=0 or data[i]<0 or data[i]>(i==6 and 2 or 1) then return end end
  return data
end
local function apply(data,finish)
  if not data then return end
  store(undoKey)
  finish()
  for i,k in ipairs(keys) do
    if state.heights[k]~=data[i] then state.set_height(k,data[i]) end
    if i<3 and state.panels[k]~=(data[i+3]==1) then state.set_panel(k,data[i+3]==1) end
  end
  if data[6]~=state.channel_mode() then state.set_channel_mode(data[6]) end
end
function M.mixer_menu(ctx,finish)
  if r.ImGui_BeginPopup(ctx,'##mixer_modes') then
    for i,label in ipairs(modes) do
      if r.ImGui_MenuItem(ctx,label,nil,state.channel_mode()==i-1) then
        local data=M.current()
        data[6]=i-1
        apply(data,finish)
      end
    end
    r.ImGui_EndPopup(ctx)
  end
end
local function panel(ctx,label,key,idx,width,finish)
  local clicked=hardware.button(ctx,'##layout_'..key,key=='item' and 'audio' or key,label,width,px(26),state.panels[key])
  local moved=controls.toggle(ctx,state.panels[key])
  if clicked or moved then
    local data=M.current()
    data[idx]=1-data[idx]
    apply(data,finish)
  end
end
local function preset(ctx,p,width,finish)
  local x,y=r.ImGui_GetCursorScreenPos(ctx)
  local h=px(79)
  local hit=r.ImGui_InvisibleButton(ctx,'##focus_'..p[1],width,h)
  local hot=r.ImGui_IsItemHovered(ctx)
  local dl=r.ImGui_GetWindowDrawList(ctx)
  local rect=r.ImGui_DrawList_AddRectFilled
  rect(dl,x,y,x+width,y+h,hot and 0x454C52FF or 0x24292EFF,4)
  local top=y+px(6)
  for i=1,3 do
    local bottom=top+px(44)*p[i+1]
    rect(dl,x+width*.24,top,x+width*.76,bottom-1,p[i+1]>.45 and hardware.accent() or 0x66717AFF,1)
    top=bottom
  end
  local tw=r.ImGui_CalcTextSize(ctx,p[1])
  r.ImGui_DrawList_AddText(dl,x+(width-tw)/2,y+px(54),0xE5E9ECFF,p[1])
  if hit then apply({p[2],p[3],p[4],1,1,0},finish) end
end
function M.draw(ctx,finish)
  local gap=px(5)
  local width=r.ImGui_GetContentRegionAvail(ctx)
  r.ImGui_Text(ctx,'Visible panels')
  panel(ctx,'Track','track',4,(width-gap)/2,finish)
  r.ImGui_SameLine(ctx,0,gap)
  panel(ctx,'Event','item',5,(width-gap)/2,finish)
  r.ImGui_SetNextItemWidth(ctx,math.max(40,width-px(65)))
  if r.ImGui_BeginCombo(ctx,'Mixer',modes[state.channel_mode()+1]) then
    for i,label in ipairs(modes) do
      if r.ImGui_Selectable(ctx,label,state.channel_mode()==i-1) then
        local data=M.current()
        data[6]=i-1
        apply(data,finish)
      end
    end
    r.ImGui_EndCombo(ctx)
  else
    local changed,v=controls.choice(ctx,state.channel_mode(),{0,1,2})
    if changed then local data=M.current();data[6]=v;apply(data,finish) end
  end
  r.ImGui_Separator(ctx)
  local function option(label,key)
    local changed,value=controls.checkbox(ctx,label,state[key])
    if changed then
      finish()
      state[key]=value
      persist.set_bool(key,value)
    end
  end
  option('Fit Track height to open tab','fit_track')
  option('Show track icon in header','show_track_icon')
  require('ReaSpect.widgets.master_meter').settings(ctx)
  r.ImGui_Separator(ctx)
  r.ImGui_Text(ctx,'Give more space to')
  for i,p in ipairs(presets) do
    if i>1 then r.ImGui_SameLine(ctx,0,gap) end
    preset(ctx,p,math.max(10,(width-2*gap)/3),finish)
  end
  r.ImGui_TextWrapped(ctx,'Presets show all three panels. Drag the dividers in the inspector to fine-tune the split.')
  r.ImGui_Separator(ctx)
  local saved=read(savedKey)
  if r.ImGui_Button(ctx,saved and 'Update saved layout' or 'Save current layout',-1) then store(savedKey) end
  if saved and r.ImGui_Button(ctx,'Load saved layout',-1) then apply(saved,finish) end
  if r.ImGui_Button(ctx,'Reset layout',-1) then apply({.27,.35,.38,1,1,0},finish) end
  local previous=read(undoKey)
  if previous and r.ImGui_Button(ctx,'Restore previous layout',-1) then apply(previous,finish) end
  r.ImGui_Separator(ctx)
  r.ImGui_Text(ctx,'Behavior')
  option('Remember last selection','remember_selection')
  local toggled,show=r.ImGui_Checkbox(ctx,'Show tooltips',controls.show_tooltips~=false)
  if toggled then
    controls.show_tooltips=show
    persist.set_bool('show_tooltips',show)
  end
  local changed,protect=r.ImGui_Checkbox(ctx,'Require Alt for wheel edits',controls.protect_wheel or false)
  if changed then
    controls.protect_wheel=protect
    persist.set_bool('protect_wheel',protect)
  end
  if r.ImGui_IsItemHovered(ctx) then r.ImGui_SetTooltip(ctx,'Scroll over controls without editing. Hold Alt to adjust a value.') end
  require('ReaSpect.core.piano_roll').draw(ctx)
end
return M
