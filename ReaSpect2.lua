-- ReaSpect2: a narrow, context-sensitive REAPER inspector.
-- Requires REAPER 6.8+ and ReaImGui.
local source = debug.getinfo(1,'S').source:sub(2)
local root = source:match('^(.*)[\\/]') or '.'
-- In a source checkout the original inspector also has a ReaSpect folder.
-- Prefer the v2 tree there. ReaPack installs this action beside its modules.
package.path = root..'/ReaSpect2/?.lua;'..root..'/?.lua;'..root..'/?/init.lua;'..package.path

local hardware=require('ReaSpect.widgets.hardware')
local layout = require('ReaSpect.core.layout')
local state = require('ReaSpect.core.state')
local theme = require('ReaSpect.core.theme')
local undo = require('ReaSpect.core.undo')
local controls = require('ReaSpect.widgets.controls')
local track_panel = require('ReaSpect.panels.track')
local item_panel = require('ReaSpect.panels.item')
local channel_panel = require('ReaSpect.panels.channel')
local meter = require('ReaSpect.widgets.meter')
local rack = require('ReaSpect.widgets.rack')
local item_actions = require('ReaSpect.core.item_actions')
local track_actions = require('ReaSpect.core.track_actions')
local fx_parameters = require('ReaSpect.widgets.fx_parameters')
local track_notes = require('ReaSpect.widgets.track_notes')
local native_ui = require('ReaSpect.core.native_ui')
local diagnostics = require('ReaSpect.core.diagnostics')
local auto_colors = require('ReaSpect.core.auto_colors')
local mixer_art = require('ReaSpect.widgets.mixer_art')

if not reaper.ImGui_CreateContext then
  reaper.ShowMessageBox('ReaSpect2 requires the ReaImGui extension.', 'ReaSpect2', 0)
  return
end

-- Enable local diagnostics explicitly through ReaSpect's persistent ExtState.
local persistence = require('ReaSpect.core.persistence')
-- REAPER gives this action its own Lua state. Filter only our context's hints.
controls.show_tooltips=persistence.get_bool('show_tooltips',true)
diagnostics.configure(persistence.get_bool('diagnostics_enabled',false) and (root..'/ReaSpect2-diagnostics.log') or nil)
local window_name = 'ReaSpect2'
local ctx = reaper.ImGui_CreateContext(window_name)
local set_tooltip=reaper.ImGui_SetTooltip
if set_tooltip then
  -- Live edit feedback stays available independently of hover hints.
  controls.value_readout=set_tooltip
  reaper.ImGui_SetTooltip=function(context,...)
    if context~=ctx or controls.show_tooltips then return set_tooltip(context,...) end
  end
end
local brand_font
if reaper.ImGui_CreateFont and reaper.ImGui_Attach then
  local bold=reaper.ImGui_FontFlags_Bold and reaper.ImGui_FontFlags_Bold() or 0
  local ok,font=pcall(reaper.ImGui_CreateFont,'Segoe UI',bold)
  if ok and font then
    -- The wordmark can go several frames without drawing while the tab is covered.
    reaper.ImGui_Attach(ctx,font)
    brand_font=font
  end
end
local px=theme.px
local running = true
local dragging = nil
local function flag(name) local f=reaper['ImGui_WindowFlags_'..name]; return f and f() or 0 end
local window_flags = flag('NoScrollbar') + flag('NoScrollWithMouse')
local can_check_dock_tab = reaper.GetOS and reaper.GetOS():match('^Win')
  and reaper.ImGui_GetWindowDockID and reaper.DockIsChildOfDock
  and reaper.GetMainHwnd and reaper.JS_Window_FindChild and reaper.JS_Window_Find
  and reaper.JS_Window_IsWindow and reaper.JS_Window_IsVisible
local dock_hwnd

local function dock_tab_hidden()
  if not can_check_dock_tab then return false end
  local dock_id = reaper.ImGui_GetWindowDockID(ctx)
  if dock_id >= 0 then
    dock_hwnd = nil
    return false
  end
  local dock_index = ~dock_id
  if not dock_hwnd or not reaper.JS_Window_IsWindow(dock_hwnd)
      or reaper.DockIsChildOfDock(dock_hwnd) ~= dock_index then
    local hwnd = reaper.JS_Window_FindChild(reaper.GetMainHwnd(),window_name,true)
    if not hwnd or reaper.DockIsChildOfDock(hwnd) ~= dock_index then
      hwnd = reaper.JS_Window_Find(window_name,true) -- A floating docker is outside the main window.
    end
    dock_hwnd = hwnd and reaper.DockIsChildOfDock(hwnd) == dock_index and hwnd or nil
  end
  return dock_hwnd and not reaper.JS_Window_IsVisible(dock_hwnd)
end

-- A short dock uses a compact selected-track strip.  At widths too narrow for
-- the side rack, its FX control stays on the strip instead of being clipped.
local channel_child_flags = 0

local function finish_edits(mouse_release)
  require('ReaSpect.widgets.master_fx').finish_drag(not mouse_release)
  undo.flush_gestures()
  -- The rack may have been hidden/collapsed since the drag began, so its own
  -- draw function is not guaranteed to see the mouse release.
  if rack.fx_toggle_drag then
    rack.finish_fx_toggle_drag()
  end
end

local expanded,manual_tab
local focus,previous_expanded
local function toggle_focus(key)
  finish_edits()
  track_notes.flush()
  if not focus then previous_expanded=expanded end
  expanded=nil
  if focus and (not key or focus.focus_panel==key) then
    focus,expanded,previous_expanded=nil,previous_expanded,nil
  elseif key then
    focus=state.focus_view(key)
  end
end
local layouts=require('ReaSpect.widgets.layout_settings')
local master=require('ReaSpect.widgets.master_meter')
local function finish_layout()
  finish_edits()
  track_notes.flush()
  focus,previous_expanded=nil,nil
  expanded,dragging,manual_tab=nil,nil,nil
end
local colors=require('ReaSpect.core.inspector_color')
local accents={}
local function panel_button(key)
  local focused=focus and focus.focus_panel==key
  local active = (focus or state).panels[key]
  local icon=({track='track',item='audio',channel=(focus or state).channel_rack_only and 'takes' or 'gain'})[key]
  local hit=hardware.button(ctx,'##panel_'..key,icon,nil,px(25),px(24),active,accents.toolbar)
  local right=reaper.ImGui_IsItemClicked(ctx,1)
  if focused then
    local x=reaper.ImGui_GetItemRectMin(ctx)
    local x2,y2=reaper.ImGui_GetItemRectMax(ctx)
    reaper.ImGui_DrawList_AddLine(reaper.ImGui_GetWindowDrawList(ctx),x+px(4),y2-1,x2-px(4),y2-1,accents.toolbar,px(2))
  end
  if reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_SetTooltip then
    local tips={track='Track',item='Event',channel='Mixer'}
    local tip=tips[key] or key
    if key=='channel' then
      tip=not state.panels.channel and 'Mixer hidden — click for mixer + FX / Sends'
        or (state.channel_rack_only and 'FX / Sends only — click to hide Mixer'
          or 'Mixer + FX / Sends — click for FX / Sends only')
    end
    tip=tip..(focused and '\nRight-click to restore layout' or '\nRight-click to focus '..tips[key])
    reaper.ImGui_SetTooltip(ctx,tip)
  end
  if right then toggle_focus(key)
  elseif hit then
    finish_layout()
    if key=='channel' then state.cycle_channel(false)
    else state.set_panel(key,not state.panels[key]) end
  end
end

local function brand_ink()
  local bg=theme.colors.window
  if bg then
    local r,g,b=(bg>>24)&255,(bg>>16)&255,(bg>>8)&255
    if r*0.299+g*0.587+b*0.114<145 then return 0xF4F5F7FF end
  end
  return theme.colors.text or 0x202327FF
end

local function theme_button(width)
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local h=math.max(px(24),reaper.ImGui_GetTextLineHeight(ctx)+px(6))
  if reaper.ImGui_InvisibleButton(ctx,'##theme_editor_button',width,h) then
    theme.open_appearance('Layout')
  end
  local hot=reaper.ImGui_IsItemHovered(ctx)
  local ink=(hot or theme.editor_open) and accents.toolbar or brand_ink()
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  for i=-1,1 do
    reaper.ImGui_DrawList_AddCircleFilled(dl,x+width/2,y+h/2+i*px(5.5),px(1.6),ink,16)
  end
  if hot then reaper.ImGui_SetTooltip(ctx,'ReaSpect2 settings') end
end

local function brand_mark(size)
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local palette=theme.colors
  local accent=accents.toolbar
  local ink=brand_ink()
  reaper.ImGui_Dummy(ctx,size,size)
  reaper.ImGui_DrawList_AddRectFilled(dl,x,y+1,x+size,y+size-1,palette.panel or 0x1D2024FF,4)
  if reaper.ImGui_DrawList_AddRect then
    reaper.ImGui_DrawList_AddRect(dl,x,y+1,x+size,y+size-1,(accent&0xFFFFFF00)|0xB0,4,0,1)
  end
  local levels={0.34,0.62,0.9,0.58,0.3}
  local bar_w=math.max(1.5,size*0.09)
  local start=x+size*0.19
  local step=size*0.145
  for i,level in ipairs(levels) do
    local h=size*level*0.58
    local bx=start+(i-1)*step
    local col=i==3 and ink or accent
    reaper.ImGui_DrawList_AddRectFilled(dl,bx,y+(size-h)*0.5,bx+bar_w,y+(size+h)*0.5,col,1)
  end
end

local notice=require('ReaSpect.core.action_notice')
local function brand_wordmark()
  local available=reaper.ImGui_GetContentRegionAvail(ctx) or 280
  local alert=notice.get()
  if alert then
    local width=math.max(px(24),math.min(px(126),available-px(125)))
    if hardware.button(ctx,'##action_notice','more',alert.title,width,px(24),true,colors.status.warning,alert.detail) then notice.dismiss() end
    return
  end
  local _,row_y=reaper.ImGui_GetCursorScreenPos(ctx)
  local compact=available<px(248)
  local font_size=(theme.font_sizes and theme.font_sizes.brand) or 16
  local mark_size=available>=px(238) and px(compact and 20 or 24) or nil
  if mark_size then
    brand_mark(mark_size)
    reaper.ImGui_SameLine(ctx,0,px(compact and 5 or 8))
  end
  local pushed=false
  if reaper.ImGui_PushFont then
    pushed=pcall(reaper.ImGui_PushFont,ctx,brand_font,px(font_size))
  end
  if reaper.ImGui_CalcTextSize and reaper.ImGui_DrawList_AddText then
    local text_x=reaper.ImGui_GetCursorScreenPos(ctx)
    local rea_w,rea_h=reaper.ImGui_CalcTextSize(ctx,'Rea')
    local spect_w,spect_h=reaper.ImGui_CalcTextSize(ctx,'Spect')
    local version_w=reaper.ImGui_CalcTextSize(ctx,'2')
    local text_h=math.max(rea_h or 0,spect_h or 0)
    local row_h=mark_size or px(24)
    local text_y=row_y+(row_h-text_h)*0.5
    local dl=reaper.ImGui_GetWindowDrawList(ctx)
    reaper.ImGui_DrawList_AddText(dl,text_x,text_y,brand_ink(),'Rea')
    reaper.ImGui_DrawList_AddText(dl,text_x+(rea_w or 0),text_y,accents.toolbar,'Spect')
    reaper.ImGui_DrawList_AddText(dl,text_x+(rea_w or 0)+(spect_w or 0),text_y,brand_ink(),'2')
    reaper.ImGui_Dummy(ctx,(rea_w or 0)+(spect_w or 0)+(version_w or 0),text_h)
  else
    reaper.ImGui_Text(ctx,'ReaSpect2')
  end
  if pushed and reaper.ImGui_PopFont then reaper.ImGui_PopFont(ctx) end
end


local function splitter(index,visible,weights,heights,minimum,folded)
  if not reaper.ImGui_InvisibleButton then return end
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local region_w=reaper.ImGui_GetContentRegionAvail(ctx) or 0
  reaper.ImGui_InvisibleButton(ctx,'##split'..index,-1,px(11))
  local active=reaper.ImGui_IsItemActive and reaper.ImGui_IsItemActive(ctx)
  local hovered=reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  if dl and reaper.ImGui_DrawList_AddRectFilled then
    reaper.ImGui_DrawList_AddRectFilled(dl,x,y,x+region_w,y+px(11),theme.is_light and 0xC5CBD0FF or 0x0D0F12FF)
    reaper.ImGui_DrawList_AddRectFilled(dl,x,y,x+region_w,y+1,theme.colors.border)
    y=y+px(3)
    local handle_w,handle_h=px(34),px(3)
    local hx=x+math.max(0,(region_w-handle_w)/2)
    local handle=active and 0xD9DDE0FF or (hovered and 0xC5CACDFF or 0x8D9396FF)
    reaper.ImGui_DrawList_AddRectFilled(dl,hx+px(1),y+px(2),hx+handle_w+px(1),y+px(2)+handle_h,0x111416AA,3)
    reaper.ImGui_DrawList_AddRectFilled(dl,hx,y+px(1),hx+handle_w,y+px(1)+handle_h,handle,3)
  end
  if hovered and reaper.ImGui_SetTooltip then reaper.ImGui_SetTooltip(ctx,'Drag or wheel to resize panels') end
  local delta=hovered and controls.wheel_delta(ctx) or 0
  if delta~=0 or (active and reaper.ImGui_GetMouseDelta) then
    local _,dy = reaper.ImGui_GetMouseDelta(ctx)
    if delta~=0 then dy=-delta*px(8) end
    if layout.resize(visible,weights,heights,minimum,index,dy) then
      if visible[index]=='track' and (visible[index+1]=='item' or folded) then manual_tab=track_panel.tab end
      if folded then
        local ratio=state.heights.track/(state.heights.track+state.heights.item)
        state.heights.track=weights.track*ratio
        state.heights.item=weights.track*(1-ratio)
      else
        state.heights.track=weights.track
      end
      if weights.channel then state.heights.channel=weights.channel end
      if not folded and weights.item then state.heights.item=weights.item end
      dragging=true
    end
  end
end

local function draw_panel(name, height, draw)
  -- ReaImGui expects numeric child flags here (not the legacy boolean border argument).
  local child_flags = 0
  local fixed_header=name=='track' or name=='item'
  local child_window_flags = controls.scroll_flags(fixed_header and flag('NoScrollbar') or channel_child_flags)
  local visible = reaper.ImGui_BeginChild(ctx,(focus and '##focus_' or '##')..name,-1,height,child_flags,child_window_flags)
  if visible then
    if fixed_header then reaper.ImGui_SetScrollY(ctx,0) end
    controls.inspector_scope(fixed_header)
    if fixed_header and not theme.is_light then
      reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_FrameBg(),0x16191CFF)
      reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_Border(),0x0D0F11FF)
      reaper.ImGui_PushStyleVar(ctx,reaper.ImGui_StyleVar_FrameBorderSize(),1)
    end
    local original_font=not fixed_header and theme.font_family=='Default' and theme.font_path=='' and theme.font_pushed
    if original_font then reaper.ImGui_PushFont(ctx,nil,px(theme.font_sizes.body)) end
    draw()
    if original_font then reaper.ImGui_PopFont(ctx) end
    if fixed_header and not theme.is_light then
      reaper.ImGui_PopStyleVar(ctx)
      reaper.ImGui_PopStyleColor(ctx,2)
    end
    controls.inspector_scope(false)
    if not fixed_header then controls.scroll_end(ctx) end
    reaper.ImGui_EndChild(ctx)
  end
end

local function draw_frame()
  require('ReaSpect.widgets.header_selection').begin_frame()
  state.update()
  state.input_controls_visible=false
  local meter_visible=false
  local edit_context={tostring(state.project),tostring(state.selected_track),tostring(state.active_take)}
  for _,track in ipairs(state.selected_tracks or {}) do edit_context[#edit_context+1]=tostring(track) end
  for _,item in ipairs(state.selected_items or {}) do edit_context[#edit_context+1]=tostring(item) end
  undo.set_context(table.concat(edit_context,'|'))
  track_notes.process(focus or state)
  controls.begin_frame(ctx)
  mixer_art.update_theme()
  -- Push theme colors for this frame and always pop them before the frame ends.
  theme.apply(ctx)
  if reaper.ImGui_SetNextWindowSize and reaper.ImGui_Cond_FirstUseEver then reaper.ImGui_SetNextWindowSize(ctx,px(366),px(865),reaper.ImGui_Cond_FirstUseEver()) end
  -- Physical minimum for floating windows. Dock sizes remain host controlled.
  if reaper.ImGui_SetNextWindowSizeConstraints then reaper.ImGui_SetNextWindowSizeConstraints(ctx,160,0,100000,100000) end
  local visible, open = reaper.ImGui_Begin(ctx,window_name,true,window_flags)
  -- REAPER can hide the native dock tab while Begin still returns true.
  -- A hidden viewport cannot upload new images, and ReaImGui's D3D10 renderer
  -- can crash on activation when it tries to release an image it never uploaded.
  if visible and not dock_tab_hidden() then
    local track_color=state.selected_track and reaper.GetTrackColor(state.selected_track) or 0
    accents.toolbar=mixer_art.accent(mixer_art.presets[1].accent)
    accents.track=colors.accent(track_color)
    for _,track in ipairs(state.selected_tracks) do
      if reaper.GetTrackColor(track)~=track_color then accents.track=accents.toolbar;break end
    end
    local event_color=state.event_track and reaper.GetTrackColor(state.event_track) or track_color
    state.event_native,state.event_mixed=colors.events(state.selected_items,event_color)
    accents.item=state.event_mixed and accents.toolbar or colors.accent(state.event_native)
    local items=state.selected_items
    local event_number=#items==1 and math.floor(reaper.GetMediaItemInfo_Value(items[1],'IP_ITEMNUMBER') or 0)+1 or #items
    local track_number=state.selected_track and math.floor(reaper.GetMediaTrackInfo_Value(state.selected_track,'IP_TRACKNUMBER') or 0) or 0
    local tw=reaper.ImGui_CalcTextSize(ctx,track_number>0 and tostring(track_number) or 'M')
    local ew=reaper.ImGui_CalcTextSize(ctx,tostring(event_number))
    hardware.number_width=math.max(px(19),math.max(tw,ew)+px(6))
    local toolbar_w=reaper.ImGui_GetContentRegionAvail(ctx)
    local settings_w=px(12)
    local icons_w=px(3*25+2*4+1)+settings_w
    if toolbar_w>=icons_w+px(96) or notice.get() then
      brand_wordmark()
      reaper.ImGui_SameLine(ctx)
      local spare=reaper.ImGui_GetContentRegionAvail(ctx)-icons_w
      if spare>=0 then reaper.ImGui_SameLine(ctx,reaper.ImGui_GetCursorPosX(ctx)+spare,0) else reaper.ImGui_NewLine(ctx) end
    elseif toolbar_w>=icons_w+px(35) then
      brand_mark(px(22))
      reaper.ImGui_SameLine(ctx,toolbar_w-icons_w+px(8),0)
    end
    panel_button('track');reaper.ImGui_SameLine(ctx);panel_button('item');reaper.ImGui_SameLine(ctx);panel_button('channel')
    reaper.ImGui_SameLine(ctx,0,px(1))
    theme_button(settings_w)
    reaper.ImGui_Separator(ctx)
    local aw,ah = reaper.ImGui_GetContentRegionAvail(ctx)
    ah = ah or 600
    local names={}
    local view=focus or state
    local folded=view.panels.item and view.panels.track and #state.selected_items==0
    local weights={track=state.heights.track,item=state.heights.item,channel=state.heights.channel}
    if folded then weights.track=weights.track+weights.item end
    if view.panels.track then names[#names+1]='track' end
    if view.panels.item and not folded then names[#names+1]='item' end
    if view.panels.channel then names[#names+1]='channel' end
    if dragging and not reaper.ImGui_IsMouseDown(ctx,0) then
      for name,value in pairs(state.heights) do state.set_height(name,value) end
      dragging=nil
    end
    if expanded and (#names==1 and ah>px(230) or not state.panels[expanded] or (expanded=='item' and folded)) then expanded=nil end
    local line=reaper.ImGui_GetTextLineHeightWithSpacing(ctx)
    local function draw_named(n,h)
      hardware.panel_color(accents[n])
      draw_panel(n,h,function()
        if n=='track' then
          state.empty_event_height=folded and h>px(110) and line+px(4) or nil
          track_panel.draw(ctx,view)
          if state.empty_event_height then
            local message=state.other_track_items>0 and 'Event · selection on another track' or 'Event · no selection'
            reaper.ImGui_TextDisabled(ctx,message)
          end
        elseif n=='item' then
          state.expand_event=not expanded and #names>1 and function() expanded='item' end or nil
          item_panel.draw(ctx,view)
        else
          meter_visible=not view.channel_rack_only and state.selected_track~=nil
          if meter_visible then meter.update_transport(state.project,state.selected_track,true) end
          channel_panel.draw(ctx,view)
        end
      end)
    end
    if #names==0 then reaper.ImGui_TextDisabled(ctx,'All panels hidden')
    elseif not focus and not expanded and ah<#names*(line+px(8)) then
      for i,n in ipairs(names) do
        if i>1 then reaper.ImGui_SameLine(ctx) end
        if reaper.ImGui_Button(ctx,({track='Track',item='Event',channel='Mix'})[n],math.max(1,(aw-px(10))/#names),0) then
          expanded=n
        end
      end
    elseif expanded then
      if reaper.ImGui_Button(ctx,'Back to split view',-1,0) then expanded=nil
      else
        local _,remaining=reaper.ImGui_GetContentRegionAvail(ctx)
        if remaining>line then draw_named(expanded,remaining) end
      end
    else
      -- Account for the two ItemSpacing gaps around every divider.
      local usable=math.floor(ah-(#names-1)*(px(11)+2*px(2)))
      local heights,minimum,compact=layout.solve(names,weights,math.max(0,usable),px,line)
      if folded and heights.channel and not compact then
        -- Give Track the missing Event divider too, keeping Mix stationary.
        local full,_,short=layout.solve({'track','item','channel'},state.heights,
          usable-px(11)-2*px(2),px,line)
        if not short then
          heights.channel=full.channel
          heights.track=usable-full.channel
        end
      end
      if manual_tab~=track_panel.tab then manual_tab=nil end
      if not focus and not compact and state.fit_track and not manual_tab and state.selected_track then
        layout.fit(heights,minimum,track_panel.fit_height)
      end
      local slot,strip,cut
      if not compact then slot,strip,cut=master.plan(names,heights,minimum,px,line,focus~=nil) end
      if slot==0 then master.draw(ctx,strip,meter.fill_color()) end
      for i,n in ipairs(names) do
        local h=heights[n]-(cut and cut[n] or 0)
        if not focus and compact and h<minimum[n] then
          local label=({track='Track',item='Event',channel='Mixer'})[n]
          if reaper.ImGui_Button(ctx,'Expand '..label..'##compact_'..n,-1,math.max(line,h)) then expanded=n end
        else
          draw_named(n,h)
        end
        if slot==i then master.draw(ctx,strip,meter.fill_color()) end
        if not compact and i<#names then splitter(i,names,weights,heights,minimum,folded) end
      end
    end

    hardware.panel_color(nil)
    -- Active editors and popups retain their own keyboard behavior.
    if reaper.ImGui_IsWindowFocused and reaper.ImGui_FocusedFlags_RootAndChildWindows
        and reaper.ImGui_IsAnyItemActive and reaper.ImGui_IsPopupOpen
        and reaper.ImGui_PopupFlags_AnyPopupId and reaper.ImGui_PopupFlags_AnyPopupLevel
        and reaper.ImGui_IsWindowFocused(ctx,reaper.ImGui_FocusedFlags_RootAndChildWindows())
        and not reaper.ImGui_IsAnyItemActive(ctx)
        and not reaper.ImGui_IsPopupOpen(ctx,'',reaper.ImGui_PopupFlags_AnyPopupId() | reaper.ImGui_PopupFlags_AnyPopupLevel()) then
      if focus and reaper.ImGui_Key_Escape and reaper.ImGui_IsKeyPressed(ctx,reaper.ImGui_Key_Escape(),false) then
        toggle_focus()
      end
      if reaper.ImGui_IsKeyPressed and reaper.ImGui_Key_Space
          and reaper.ImGui_IsKeyPressed(ctx,reaper.ImGui_Key_Space(),false)
          and (not reaper.ImGui_GetKeyMods or reaper.ImGui_GetKeyMods(ctx)==0) then
        reaper.Main_OnCommand(40044,0)
      end
      -- Newer ImGui versions map the platform shortcut modifier to Mod_Ctrl.
      local modifier=reaper.ImGui_Mod_Shortcut or reaper.ImGui_Mod_Ctrl
      if reaper.ImGui_Shortcut and modifier and reaper.ImGui_Key_Z and reaper.ImGui_Mod_Shift then
        local chord=modifier() | reaper.ImGui_Key_Z()
        local command
        if reaper.ImGui_Shortcut(ctx,chord) then
          command=40029
        elseif reaper.ImGui_Shortcut(ctx,chord | reaper.ImGui_Mod_Shift())
            or (reaper.ImGui_Key_Y and reaper.ImGui_Shortcut(ctx,modifier() | reaper.ImGui_Key_Y())) then
          command=40030
        end
        if command then
          finish_edits()
          track_notes.flush()
          undo.flush_wheel()
          reaper.Main_OnCommand(command,0)
        end
      end
    end
  else
    track_notes.flush()
  end
  if not meter_visible then meter.update_transport(state.project,nil,false) end
  -- Even a hidden native dock tab has a window scope if Begin returned true.
  if visible then reaper.ImGui_End(ctx) end
  if reaper.ImGui_IsMouseDown and not reaper.ImGui_IsMouseDown(ctx,0)
      and (not reaper.ImGui_IsAnyItemActive or not reaper.ImGui_IsAnyItemActive(ctx)) then finish_edits(true) end
  rack.finish_tcp_fx_drag(ctx,state)
  local auto_editor=package.loaded['ReaSpect.widgets.auto_colors']
  theme.draw_editor(ctx,auto_editor and auto_editor.draw_appearance,function() layouts.draw(ctx,finish_layout) end)
  if auto_editor and auto_editor.draw_window then auto_editor.draw_window(ctx) end
  theme.pop(ctx)
  return open
end

local function step()
  undo.wheel_source(false)
  require('ReaSpect.widgets.fade_handles').finish_frame()
  require('ReaSpect.widgets.master_fx').poll()
  undo.poll()
  -- Let REAPER finish the previous deferred callback (including ReaImGui's
  -- frame submission) before entering a native menu, dialog or plug-in. End()
  -- alone only closes a window; it does not finish the ImGui frame.
  diagnostics.poll()
  rack.process_pending_actions()
  item_actions.process()
  track_actions.process()
  fx_parameters.process()
  native_ui.process()
  auto_colors.tick()
  return draw_frame()
end

local released=false
local function cleanup()
  if released then return end
  released=true
  running=false
  native_ui.clear()
  pcall(track_notes.flush)
  pcall(finish_edits)
  pcall(undo.flush_wheel)
  diagnostics.event('session_end')
  if reaper.ImGui_DestroyContext then pcall(reaper.ImGui_DestroyContext,ctx) end
end
if reaper.atexit then reaper.atexit(cleanup) end

local in_loop=false
local function loop()
  if not running or in_loop then return end
  -- ReaImGui contexts must be used on every defer cycle. Skipping callbacks
  -- for a wall-clock FPS cap lets the host garbage-collect this context,
  -- especially when another script or a native action changes callback timing.
  in_loop=true
  local ok,open=xpcall(step,debug.traceback)
  in_loop=false
  if not ok then
    -- A failed nested ImGui scope cannot safely be unwound by guessing which
    -- windows remain open. Stop once, preserving the original diagnostic.
    diagnostics.event('script_error',tostring(open))
    cleanup()
    reaper.ShowConsoleMsg('ReaSpect2 stopped: '..tostring(open)..'\n')
    return
  end
  if open then
    reaper.defer(loop)
  else
    cleanup()
  end
end

reaper.defer(loop)
