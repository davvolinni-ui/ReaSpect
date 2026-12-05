-- ReaSpect: a narrow, context-sensitive REAPER inspector.
-- Requires REAPER 6.8+ and ReaImGui.
local source = debug.getinfo(1,'S').source:sub(2)
local root = source:match('^(.*)[\\/]') or '.'
package.path = root..'/?.lua;'..root..'/?/init.lua;'..package.path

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
  reaper.ShowMessageBox('ReaSpect requires the ReaImGui extension.', 'ReaSpect', 0)
  return
end

-- Enable local diagnostics explicitly through ReaSpect's persistent ExtState.
local persistence = require('ReaSpect.core.persistence')
diagnostics.configure(persistence.get_bool('diagnostics_enabled',false) and (root..'/ReaSpect-diagnostics.log') or nil)
local window_name = 'ReaSpect'
local ctx = reaper.ImGui_CreateContext(window_name)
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

local function finish_edits()
  undo.flush_gestures()
  -- The rack may have been hidden/collapsed since the drag began, so its own
  -- draw function is not guaranteed to see the mouse release.
  if rack.fx_toggle_drag then
    rack.finish_fx_toggle_drag()
  end
end

local function panel_button(key)
  local active = state.panels[key]
  local palette=theme.colors
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local hit=reaper.ImGui_InvisibleButton(ctx,'##panel_'..key,px(25),px(24))
  local reverse=key=='channel' and reaper.ImGui_IsItemClicked and reaper.ImGui_IsItemClicked(ctx,1)
  local hovered=reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  reaper.ImGui_DrawList_AddRectFilled(dl,x,y,x+px(25),y+px(24),active and (theme.is_light and palette.frame or (palette.border or 0x4A525AFF)) or (hovered and (palette.frame or 0x373D43FF) or (palette.panel or 0x292C30FF)),3)
  -- Borders are intentionally subdued; using them for inactive glyphs makes
  -- the toolbar icons nearly disappear. Normal text stays legible and adapts
  -- to both dark and light imported themes.
  local ink=active and (palette.accent or 0xC6A4F3FF) or (palette.text or 0xBFC4C8FF)
  if key=='track' then
    for i=0,2 do
      local yy=y+px(6+i*6)
      reaper.ImGui_DrawList_AddLine(dl,x+px(5),yy,x+px(20),yy,ink,1)
      reaper.ImGui_DrawList_AddCircleFilled(dl,x+px(8+i*4),yy,px(2),ink)
    end
  elseif key=='item' then
    reaper.ImGui_DrawList_AddRect(dl,x+px(5),y+px(5),x+px(20),y+px(19),ink,2,0,1.4)
    reaper.ImGui_DrawList_AddLine(dl,x+px(8),y+px(15),x+px(11),y+px(9),ink,1.4)
    reaper.ImGui_DrawList_AddLine(dl,x+px(11),y+px(9),x+px(15),y+px(13),ink,1.4)
    reaper.ImGui_DrawList_AddLine(dl,x+px(15),y+px(13),x+px(18),y+px(8),ink,1.4)
  elseif key=='channel' and active and state.channel_rack_only then
    for i=0,2 do
      reaper.ImGui_DrawList_AddRect(dl,x+px(5),y+px(5+i*5),x+px(20),y+px(8+i*5),ink,1,0,1)
    end
  else
    reaper.ImGui_DrawList_AddLine(dl,x+px(8),y+px(5),x+px(8),y+px(19),ink,1.4)
    reaper.ImGui_DrawList_AddLine(dl,x+px(17),y+px(5),x+px(17),y+px(19),ink,1.4)
    reaper.ImGui_DrawList_AddRectFilled(dl,x+px(5),y+px(9),x+px(11),y+px(13),ink,1)
    reaper.ImGui_DrawList_AddRectFilled(dl,x+px(14),y+px(14),x+px(20),y+px(18),ink,1)
  end
  if reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_SetTooltip then
    local tips={track='Track / Context',item='Item / Event',channel='Channel'}
    local tip=tips[key] or key
    if key=='channel' then
      tip=not active and 'Channel hidden — click for mixer + FX / Sends'
        or (state.channel_rack_only and 'FX / Sends only — click to hide Channel'
          or 'Mixer + FX / Sends — click for FX / Sends only')
      tip=tip..'\nRight-click: cycle backwards'
    end
    reaper.ImGui_SetTooltip(ctx,tip)
  end
  if hit or reverse then
    if key=='channel' then undo.flush_gestures();state.cycle_channel(reverse)
    else state.set_panel(key,not active) end
  end
end

local function theme_button()
  local palette=theme.colors
  local active=theme.editor_open
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local hit=reaper.ImGui_InvisibleButton(ctx,'##theme_editor_button',px(25),px(24))
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local hovered=reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx)
  reaper.ImGui_DrawList_AddRectFilled(dl,x,y,x+px(25),y+px(24),(active or hovered) and (palette.frame or 0x373D43FF) or (palette.panel or 0x292C30FF),3)
  reaper.ImGui_DrawList_AddCircle(dl,x+px(12),y+px(12),px(7),active and (palette.accent or 0xC6A4F3FF) or (palette.text or 0xD7D9DBFF),0,1.5)
  for i=0,2 do
    local a=i*2.1
    local dots=active and {palette.accent or 0xC6A4F3FF} or {palette.gold or 0xE5B84DFF,palette.accent or 0xC6A4F3FF,palette.route_receive or 0xEA5264FF}
    reaper.ImGui_DrawList_AddCircleFilled(dl,x+px(12)+math.cos(a)*px(4),y+px(12)+math.sin(a)*px(4),px(1.4),dots[active and 1 or i+1])
  end
  if hovered then reaper.ImGui_SetTooltip(ctx,'ReaSpect settings') end
  if hit then theme.open_appearance() end
end

local function brand_ink()
  local bg=theme.colors.window
  if bg then
    local r,g,b=(bg>>24)&255,(bg>>16)&255,(bg>>8)&255
    if r*0.299+g*0.587+b*0.114<145 then return 0xF4F5F7FF end
  end
  return theme.colors.text or 0x202327FF
end

local function brand_mark(size)
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local palette=theme.colors
  local accent=palette.accent or 0xC6A4F3FF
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

local function brand_wordmark()
  local available=reaper.ImGui_GetContentRegionAvail(ctx) or 280
  local _,row_y=reaper.ImGui_GetCursorScreenPos(ctx)
  local compact=available<px(248)
  local font_size=(theme.font_sizes and theme.font_sizes.brand) or 16
  local mark_size=available>=px(220) and px(compact and 20 or 24) or nil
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
    local text_h=math.max(rea_h or 0,spect_h or 0)
    local row_h=mark_size or px(24)
    local text_y=row_y+(row_h-text_h)*0.5
    local dl=reaper.ImGui_GetWindowDrawList(ctx)
    reaper.ImGui_DrawList_AddText(dl,text_x,text_y,brand_ink(),'Rea')
    reaper.ImGui_DrawList_AddText(dl,text_x+(rea_w or 0),text_y,theme.colors.accent or 0xC6A4F3FF,'Spect')
    reaper.ImGui_Dummy(ctx,(rea_w or 0)+(spect_w or 0),text_h)
  else
    reaper.ImGui_Text(ctx,'ReaSpect')
  end
  if pushed and reaper.ImGui_PopFont then reaper.ImGui_PopFont(ctx) end
end

local function splitter(index, visible, available)
  if not reaper.ImGui_InvisibleButton then return end
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local region_w=reaper.ImGui_GetContentRegionAvail(ctx) or 0
  reaper.ImGui_InvisibleButton(ctx,'##split'..index,-1,px(6))
  local active=reaper.ImGui_IsItemActive and reaper.ImGui_IsItemActive(ctx)
  local hovered=reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  if dl and reaper.ImGui_DrawList_AddRectFilled then
    local handle_w,handle_h=px(34),px(4)
    local hx=x+math.max(0,(region_w-handle_w)/2)
    local handle=active and 0xD9DDE0FF or (hovered and 0xC5CACDFF or 0xA6ADB1FF)
    reaper.ImGui_DrawList_AddRectFilled(dl,hx+px(1),y+px(2),hx+handle_w+px(1),y+px(2)+handle_h,0x111416AA,3)
    reaper.ImGui_DrawList_AddRectFilled(dl,hx,y+px(1),hx+handle_w,y+px(1)+handle_h,handle,3)
  end
  if hovered and reaper.ImGui_SetTooltip then reaper.ImGui_SetTooltip(ctx,'Drag to resize panels') end
  if active and reaper.ImGui_GetMouseDelta then
    local _,dy = reaper.ImGui_GetMouseDelta(ctx)
    local a,b = visible[index],visible[index+1]
    local total = state.heights[a]+state.heights[b]
    local delta = dy / math.max(1,available)
    local na = math.max(0.12,math.min(total-0.12,state.heights[a]+delta))
    state.heights[a], state.heights[b] = na, total-na
    dragging = index
  elseif dragging == index then
    state.set_height(visible[index],state.heights[visible[index]])
    state.set_height(visible[index+1],state.heights[visible[index+1]])
    dragging=nil
  end
end

local function draw_panel(name, height, draw)
  -- ReaImGui expects numeric child flags here (not the legacy boolean border argument).
  local child_flags = 0
  local fixed_header=name=='track' or name=='item'
  local child_window_flags = controls.scroll_flags(fixed_header and flag('NoScrollbar') or channel_child_flags)
  local visible = reaper.ImGui_BeginChild(ctx,'##'..name,-1,height,child_flags,child_window_flags)
  if visible then
    if fixed_header then reaper.ImGui_SetScrollY(ctx,0) end
    draw()
    if not fixed_header then controls.scroll_end(ctx) end
    reaper.ImGui_EndChild(ctx)
  end
end

local function draw_frame()
  state.update()
  meter.update_transport(state.project,state.selected_track)
  local edit_context={tostring(state.project),tostring(state.selected_track),tostring(state.active_take)}
  for _,track in ipairs(state.selected_tracks or {}) do edit_context[#edit_context+1]=tostring(track) end
  for _,item in ipairs(state.selected_items or {}) do edit_context[#edit_context+1]=tostring(item) end
  undo.set_context(table.concat(edit_context,'|'))
  track_notes.process(state)
  controls.begin_frame(ctx)
  mixer_art.update_theme()
  -- Push theme colors for this frame and always pop them before the frame ends.
  theme.apply(ctx)
  if reaper.ImGui_SetNextWindowSize and reaper.ImGui_Cond_FirstUseEver then reaper.ImGui_SetNextWindowSize(ctx,px(280),px(760),reaper.ImGui_Cond_FirstUseEver()) end
  local visible, open = reaper.ImGui_Begin(ctx,window_name,true,window_flags)
  -- REAPER can hide the native dock tab while Begin still returns true.
  -- A hidden viewport cannot upload new images, and ReaImGui's D3D10 renderer
  -- can crash on activation when it tries to release an image it never uploaded.
  if visible and not dock_tab_hidden() then
    brand_wordmark()
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_GetContentRegionAvail and reaper.ImGui_GetCursorPosX then
      local cursor_x=reaper.ImGui_GetCursorPosX(ctx)
      local avail_w=reaper.ImGui_GetContentRegionAvail(ctx)
      local icons_w=px(4*25+3*4)
      if avail_w>=icons_w or px(1)==1 then
        reaper.ImGui_SameLine(ctx,math.max(cursor_x,cursor_x+avail_w-icons_w),0)
      else
        reaper.ImGui_NewLine(ctx)
      end
    end
    panel_button('track');reaper.ImGui_SameLine(ctx);panel_button('item');reaper.ImGui_SameLine(ctx);panel_button('channel');reaper.ImGui_SameLine(ctx);theme_button()
    reaper.ImGui_Separator(ctx)
    local aw,ah = reaper.ImGui_GetContentRegionAvail(ctx)
    ah = ah or 600
    local names={}
    if state.panels.track then names[#names+1]='track' end
    if state.panels.item then names[#names+1]='item' end
    if state.panels.channel then names[#names+1]='channel' end
    if #names==0 then reaper.ImGui_TextDisabled(ctx,'All panels hidden')
    else
      local split_space=(#names-1)*px(6)
      local usable=math.max(px(80),ah-split_space)
      local sum=0; for _,n in ipairs(names) do sum=sum+state.heights[n] end
      if sum<=0 then sum=1 end
      local y=0
      for i,n in ipairs(names) do
        local h=(i==#names) and (usable-y) or math.max(px(70),usable*(state.heights[n]/sum))
        draw_panel(n,h,function()
          if n=='track' then track_panel.draw(ctx,state) elseif n=='item' then item_panel.draw(ctx,state) else channel_panel.draw(ctx,state) end
        end)
        y=y+h
        if i<#names then splitter(i,names,usable) end
      end
    end

    -- Active editors and popups retain their own keyboard behavior.
    if reaper.ImGui_IsWindowFocused and reaper.ImGui_FocusedFlags_RootAndChildWindows
        and reaper.ImGui_IsAnyItemActive and reaper.ImGui_IsPopupOpen
        and reaper.ImGui_PopupFlags_AnyPopupId and reaper.ImGui_PopupFlags_AnyPopupLevel
        and reaper.ImGui_IsWindowFocused(ctx,reaper.ImGui_FocusedFlags_RootAndChildWindows())
        and not reaper.ImGui_IsAnyItemActive(ctx)
        and not reaper.ImGui_IsPopupOpen(ctx,'',reaper.ImGui_PopupFlags_AnyPopupId() | reaper.ImGui_PopupFlags_AnyPopupLevel()) then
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
        elseif reaper.ImGui_Shortcut(ctx,chord | reaper.ImGui_Mod_Shift()) then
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
  -- Even a hidden native dock tab has a window scope if Begin returned true.
  if visible then reaper.ImGui_End(ctx) end
  if reaper.ImGui_IsMouseDown and not reaper.ImGui_IsMouseDown(ctx,0)
      and (not reaper.ImGui_IsAnyItemActive or not reaper.ImGui_IsAnyItemActive(ctx)) then finish_edits() end
  rack.finish_tcp_fx_drag(ctx,state)
  local auto_editor=package.loaded['ReaSpect.widgets.auto_colors']
  theme.draw_editor(ctx,auto_editor and auto_editor.draw_appearance)
  if auto_editor and auto_editor.draw_window then auto_editor.draw_window(ctx) end
  theme.pop(ctx)
  return open
end

local function step()
  undo.wheel_source(false)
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
  pcall(undo.flush_wheel)
  pcall(track_notes.flush)
  pcall(finish_edits)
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
    reaper.ShowConsoleMsg('ReaSpect stopped: '..tostring(open)..'\n')
    return
  end
  if open then
    reaper.defer(loop)
  else
    cleanup()
  end
end

reaper.defer(loop)
