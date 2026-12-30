local api = require('ReaSpect.core.reaper_api')
local fader = require('ReaSpect.widgets.fader')
local undo = require('ReaSpect.core.undo')
local color = require('ReaSpect.widgets.color')
local controls = require('ReaSpect.widgets.controls')
local meter = require('ReaSpect.widgets.meter')
local rack = require('ReaSpect.widgets.rack')
local theme = require('ReaSpect.core.theme')
local pan = require('ReaSpect.core.pan')
local input_selector = require('ReaSpect.widgets.input_selector')
local mixer_art = require('ReaSpect.widgets.mixer_art')
local track_actions = require('ReaSpect.core.track_actions')
local M = {knob_drags={}}
local CIRCLE_SEGMENTS=48
local STRIP_SCALE=0.75
local CONTROL_SCALE=0.9
local STRIP_WIDTH=88
local MIN_STRIP_WIDTH=74
local STRIP_STACK_SPACING=2
local HEADER_HEIGHT=92
local FOOTER_HEIGHT=41
local INDEX_HEIGHT=19
local BAY_TOP_PADDING=6
local READOUT_BOTTOM_PADDING=4
local KNOB_WIDTH=26
local AUX_HEIGHT=20
local AUTOMATION_HEIGHT=24
local MUTE_SOLO_HEIGHT=23
local function compact_px(value,compact) return theme.px(compact and value*CONTROL_SCALE or value) end
local function seconds() return reaper.time_precise and reaper.time_precise() or os.clock() end

local function db(v) if not v or v <= 0 then return -math.huge end return 20 * math.log(v, 10) end
local function fader_db(v) local d = db(v); return d == -math.huge and select(1,fader.range()) or d end
local function db_text(v)
  local d=db(v)
  if d==-math.huge then return '-inf dB' end
  return string.format('%.2f dB',math.abs(d)<0.005 and 0 or d)
end
local function lin(v) return 10 ^ (v / 20) end
local function each(state, fn)
  local list = state.selected_tracks or {}
  if #list == 0 and state.selected_track then list = {state.selected_track} end
  for _, t in ipairs(list) do fn(t) end
end
local function edit(state, label, setter, value)
  undo.edit(label, function()
    each(state, function(t) setter(t, value) end)
    reaper.UpdateArrange()
  end)
end
local function pan_label(v)
  if math.abs(v or 0) < 0.01 then return 'center' end
  return v < 0 and string.format('L%d', math.floor(-v * 100 + 0.5)) or string.format('R%d', math.floor(v * 100 + 0.5))
end
local function automation_label(v)
  return ({[0]='Auto: Trim',[1]='Auto: Read',[2]='Auto: Touch',[3]='Auto: Write',[4]='Auto: Latch',[5]='Auto: Latch prev'})[v] or 'Auto: Trim'
end
local function automation_short(v)
  return ({[0]='A:Trm',[1]='A:R',[2]='A:T',[3]='A:W',[4]='A:L',[5]='A:LP'})[v] or 'A:Trm'
end

local function small_button(ctx, label, active, on, w, compact, on_set, defeated)
  local kind=label:match('^([^#]+)')
  local width,height=compact_px(w or (compact and 24 or 30),compact),compact_px(compact and MUTE_SOLO_HEIGHT or 25,compact)
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local hit=reaper.ImGui_InvisibleButton(ctx,label,width,height)
  local hovered=reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx)
  local held=reaper.ImGui_IsItemActive and reaper.ImGui_IsItemActive(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local sprite=kind=='M' and (active and 'mute_on' or 'mute_off')
    or (active and 'solo_on' or (defeated and 'solo_defeat' or 'solo_off'))
  if not mixer_art.button(ctx,dl,sprite,x,y,width,height,hovered,held) then
    local active_color=kind=='M' and 0xA54D5BFF or (kind=='S' and 0xB89B55FF or 0x666B6CFF)
    local fill=active and active_color or (held and 0x686B6EFF or (hovered and 0x55585BFF or 0x3D4043FF))
    if theme.is_light and not active then fill=held and 0xC4B4DEFF or (hovered and 0xDED5EDFF or theme.colors.frame) end
    reaper.ImGui_DrawList_AddRectFilled(dl,x+1,y+1,x+width-1,y+height-1,(theme.is_light and theme.colors.border or 0x191B1DFF),2)
    reaper.ImGui_DrawList_AddRectFilled(dl,x+2,y+2,x+width-2,y+height-2,fill,1)
    reaper.ImGui_DrawList_AddLine(dl,x+3,y+2,x+width-3,y+2,0xB1B4B430,1)
    local large=reaper.ImGui_PushFont and reaper.ImGui_PopFont
    if large then reaper.ImGui_PushFont(ctx,nil,theme.px(compact and ((theme.font_sizes and theme.font_sizes.button) or 14) or 18)) end
    local tw,th=reaper.ImGui_CalcTextSize(ctx,kind)
    local tx,ty=x+(width-tw)/2,y+(height-th)/2-1
    reaper.ImGui_DrawList_AddText(dl,tx,ty,(theme.is_light and not active and theme.colors.text or 0xE8E9E9FF),kind)
    if large then reaper.ImGui_PopFont(ctx) end
  end
  if reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_SetTooltip then
    local tip = label:match('^([^#]+)') or label
    local tips = {M='Mute', S='Solo', ARM='Record arm', MON='Input monitor'}
    local extra=tip=='M' and '\nShift: this track only  •  Ctrl: unmute all  •  Ctrl+Alt: exclusive mute  •  Alt: mute others'
      or (tip=='S' and '\nShift: this track only  •  Ctrl: unsolo all  •  Ctrl+Alt: exclusive solo  •  Ctrl+Shift: solo defeat  •  Alt: ignore routing' or '')
    local title=defeated and 'Solo defeat enabled' or (tips[tip] or tip)
    reaper.ImGui_SetTooltip(ctx,title..extra)
  end
  local changed,out=controls.toggle(ctx,active,false)
  if changed and on_set then on_set(out)
  elseif hit and on then on(not active) end
end

local function key_mods(ctx)
  local mods=reaper.ImGui_GetKeyMods and reaper.ImGui_GetKeyMods(ctx) or 0
  local function down(name)
    local bit=reaper['ImGui_Mod_'..name]
    return bit and (mods & bit())~=0 or false
  end
  return down('Ctrl'),down('Alt'),down('Shift')
end

local function control_each(state,source,ctx,fn)
  local ctrl,_,shift=key_mods(ctx)
  if ctrl and shift then fn(source); return end
  each(state,fn)
end

local function control_edit(ctx,state,source,label,setter,value)
  undo.edit(label,function()
    control_each(state,source,ctx,function(t) setter(t,value) end)
    reaper.UpdateArrange()
  end)
end

local function selected_group(state,source,ignore_selection)
  if ignore_selection then return source and {source} or {} end
  local tracks={}
  for _,t in ipairs(state.selected_tracks or {}) do tracks[#tracks+1]=t end
  if #tracks==0 and source then tracks[1]=source end
  return tracks
end

local function all_project_tracks(include_master)
  local tracks={}
  for i=0,(reaper.CountTracks(0) or 0)-1 do tracks[#tracks+1]=reaper.GetTrack(0,i) end
  if include_master and reaper.GetMasterTrack then tracks[#tracks+1]=reaper.GetMasterTrack(0) end
  return tracks
end

local function set_mute_group(state,source,ctrl,alt,shift)
  local group=selected_group(state,source,shift)
  local is_group={}; for _,t in ipairs(group) do is_group[t]=true end
  if ctrl and not alt then
    undo.edit('Unmute all tracks',function()
      for _,t in ipairs(all_project_tracks(true)) do reaper.SetMediaTrackInfo_Value(t,'B_MUTE',0) end
      reaper.UpdateArrange()
    end)
  elseif alt then
    local exclusive=ctrl
    undo.edit(exclusive and 'Exclusive mute' or 'Mute all other tracks',function()
      for _,t in ipairs(all_project_tracks(false)) do
        local mute
        if is_group[t] then mute=exclusive else mute=true end
        reaper.SetMediaTrackInfo_Value(t,'B_MUTE',mute and 1 or 0)
      end
      reaper.UpdateArrange()
    end)
  else
    local value=not api.track.mute(source)
    undo.edit('Toggle mute',function()
      for _,t in ipairs(group) do api.track.set_mute(t,value) end
      reaper.UpdateArrange()
    end)
  end
end

local function set_solo_group(state,source,ctrl,alt,shift)
  local group=selected_group(state,source,shift and not ctrl)
  local is_group={}; for _,t in ipairs(group) do is_group[t]=true end
  if ctrl and shift then
    local value=(reaper.GetMediaTrackInfo_Value(source,'B_SOLO_DEFEAT') or 0)<=0
    undo.edit('Toggle solo defeat',function()
      for _,t in ipairs(group) do reaper.SetMediaTrackInfo_Value(t,'B_SOLO_DEFEAT',value and 1 or 0) end
      reaper.UpdateArrange()
    end)
  elseif ctrl and alt then
    undo.edit('Exclusive solo',function()
      for _,t in ipairs(all_project_tracks(false)) do
        if is_group[t] then
          if reaper.SetTrackUISolo then reaper.SetTrackUISolo(t,1,0) else reaper.SetMediaTrackInfo_Value(t,'I_SOLO',1) end
        else
          if reaper.SetTrackUISolo then reaper.SetTrackUISolo(t,0,0) else reaper.SetMediaTrackInfo_Value(t,'I_SOLO',0) end
        end
      end
      reaper.UpdateArrange()
    end)
  elseif ctrl then
    undo.edit('Unsolo all tracks',function()
      if reaper.SoloAllTracks then reaper.SoloAllTracks(0)
      else for _,t in ipairs(all_project_tracks(false)) do reaper.SetMediaTrackInfo_Value(t,'I_SOLO',0) end end
      reaper.UpdateArrange()
    end)
  elseif alt then
    local mode=reaper.GetMediaTrackInfo_Value(source,'I_SOLO') or 0
    local next_mode=mode==2 and 0 or 2
    undo.edit('Solo ignoring routing',function()
      for _,t in ipairs(group) do
        if reaper.SetTrackUISolo then reaper.SetTrackUISolo(t,next_mode,0)
        else reaper.SetMediaTrackInfo_Value(t,'I_SOLO',next_mode) end
      end
      reaper.UpdateArrange()
    end)
  else
    local value=not api.track.solo(source)
    undo.edit('Toggle solo',function()
      for _,t in ipairs(group) do api.track.set_solo(t,value) end
      reaper.UpdateArrange()
    end)
  end
end

local function automation_button(ctx, mode, on_click, compact, on_change)
  local u=compact_px(1,compact)
  local w,h=compact_px(compact and 24 or 30,compact),compact_px(AUTOMATION_HEIGHT,compact)
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local hit=reaper.ImGui_InvisibleButton(ctx,'##automation',w,h)
  local hovered=reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx)
  local held=reaper.ImGui_IsItemActive and reaper.ImGui_IsItemActive(ctx)
  local bright=hit or held or seconds() < (M.automation_flash_until or 0)
  local sprite=({[0]='env_trim','env_read','env_touch','env_write','env_latch','env_preview'})[mode] or 'env_trim'
  if not mixer_art.button(ctx,dl,sprite,x,y,w,h,hovered,bright)
      and dl and reaper.ImGui_DrawList_AddLine and reaper.ImGui_DrawList_AddCircleFilled then
    local ink=bright and 0xF4F7F7FF or (hovered and 0xD3D7D8FF or 0xAFB4B7FF)
    if theme.is_light and not bright then ink=hovered and theme.colors.accent or 0x606977FF end
    if bright and reaper.ImGui_DrawList_AddRectFilled then
      reaper.ImGui_DrawList_AddRectFilled(dl,x+1,y+1,x+w-1,y+h-1,0x555A5CFF,4)
    end
    local left,right=x+5*u,x+w-5*u
    local low,high=y+h-6*u,y+6*u
    reaper.ImGui_DrawList_AddLine(dl,left,low,left+5*u,low,ink,1.8*u)
    reaper.ImGui_DrawList_AddLine(dl,left+5*u,low,right-5*u,high,ink,1.8*u)
    reaper.ImGui_DrawList_AddLine(dl,right-5*u,high,right,high,ink,1.8*u)
    reaper.ImGui_DrawList_AddCircleFilled(dl,left+5*u,low,2.5*u,ink)
    reaper.ImGui_DrawList_AddCircleFilled(dl,right-5*u,high,2.5*u,ink)
  end
  if hit then
    M.automation_flash_until=seconds()+0.45
    on_click()
  end
  local changed,out=controls.choice(ctx,mode,{0,1,2,3,4,5},0)
  if changed and on_change then on_change(out) end
  if hovered and reaper.ImGui_SetTooltip then
    reaper.ImGui_SetTooltip(ctx,controls.hint(automation_label(mode)..'\nClick: envelopes  •  Wheel: mode  •  Right-click: Trim/Read'))
  end
end

local function phase_button(ctx, active, on_click, compact)
  local u=compact_px(1,compact)
  local w,h=compact_px(compact and 24 or 30,compact),compact_px(compact and 20 or 24,compact)
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local hit=reaper.ImGui_InvisibleButton(ctx,'##phase',w,h)
  local col=active and 0xF5B35AFF or 0xB9BDC0FF
  if theme.is_light then col=active and theme.colors.gold or 0x606977FF end
  if not mixer_art.item(ctx,dl,active and 'phase_inv' or 'phase_norm',x,y,w,h)
      and dl and reaper.ImGui_DrawList_AddCircle then
    local cx,cy=x+w/2,y+h/2
    reaper.ImGui_DrawList_AddCircleFilled(dl,cx,cy,(compact and 9 or 11)*u,(theme.is_light and theme.colors.frame or 0x303337FF),CIRCLE_SEGMENTS)
    reaper.ImGui_DrawList_AddCircle(dl,cx,cy,(compact and 6 or 8)*u,col,CIRCLE_SEGMENTS,2*u)
    reaper.ImGui_DrawList_AddLine(dl,cx-6*u,cy+6*u,cx+6*u,cy-6*u,col,2*u)
  end
  if hit then on_click(not active) end
  local changed,out=controls.toggle(ctx,active,false)
  if changed then on_click(out) end
  if reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_SetTooltip then
    reaper.ImGui_SetTooltip(ctx,controls.hint((active and 'Polarity inverted' or 'Invert polarity')..'\nWheel: enable/disable  •  Right-click: normal polarity'))
  end
end

local function draw_arc(dl, cx, cy, radius, a1, a2, col, thickness)
  if not dl or a2 <= a1 then return end
  local arc, stroke = reaper.ImGui_DrawList_PathArcTo, reaper.ImGui_DrawList_PathStroke
  if arc and stroke and reaper.ImGui_DrawList_PathClear and reaper.ImGui_DrawFlags_None then
    reaper.ImGui_DrawList_PathClear(dl)
    arc(dl, cx, cy, radius, a1, a2, math.max(24, math.ceil((a2-a1)*radius)))
    stroke(dl, col, reaper.ImGui_DrawFlags_None(), thickness or 2)
    reaper.ImGui_DrawList_PathClear(dl)
    return
  end
  if reaper.ImGui_DrawList_AddCircle then
    local line=reaper.ImGui_DrawList_AddLine
    if line then
      local steps=math.max(16,math.ceil((a2-a1)*radius))
      local px,py=cx+math.cos(a1)*radius,cy+math.sin(a1)*radius
      for i=1,steps do
        local a=a1+(a2-a1)*i/steps
        local nx,ny=cx+math.cos(a)*radius,cy+math.sin(a)*radius
        line(dl,px,py,nx,ny,col,thickness or 2)
        px,py=nx,ny
      end
    end
  end
end

local function knob(ctx, id, value, minv, maxv, ring, reset, tooltip, feedback, compact, light_background)
  local u=compact_px(1,compact)
  local w,h=compact_px(compact and KNOB_WIDTH or 50,compact),compact_px(compact and 26 or 38,compact)
  if not reaper.ImGui_InvisibleButton then
    local changed, out = reaper.ImGui_SliderDouble(ctx, id, value, minv, maxv, '%.2f')
    return changed, out, false
  end
  local x, y = reaper.ImGui_GetCursorScreenPos(ctx); local dl = reaper.ImGui_GetWindowDrawList(ctx)
  local cx,cy=x+w/2,y+(compact and 13 or 17)*u
  reaper.ImGui_InvisibleButton(ctx, id, w, h)
  local changed, out = false, value
  local active=reaper.ImGui_IsItemActive and reaper.ImGui_IsItemActive(ctx)
  local mouse_x,mouse_y
  if reaper.ImGui_GetMousePos then mouse_x,mouse_y=reaper.ImGui_GetMousePos(ctx) end
  if reaper.ImGui_IsItemActivated and reaper.ImGui_IsItemActivated(ctx) then
    M.knob_drags[id]={value=value,last_y=mouse_y,alt_restore=false}
  end
  local drag=M.knob_drags[id]
  local ctrl,alt,shift=key_mods(ctx)
  if active and drag then
    if alt then drag.alt_restore=true end
    if mouse_y and drag.last_y then
      local dy=mouse_y-drag.last_y
      out=math.max(minv,math.min(maxv,value-dy*0.008*(maxv-minv)*((ctrl or shift) and 0.1 or 1)))
      drag.last_y=mouse_y
      changed=math.abs(out-value)>0.00001
    elseif reaper.ImGui_GetMouseDragDelta then
      local _,dy=reaper.ImGui_GetMouseDragDelta(ctx,0,0,0,0)
      out=math.max(minv,math.min(maxv,(drag.value or value)-dy*0.008*(maxv-minv)*((ctrl or shift) and 0.1 or 1)))
      changed=math.abs(out-value)>0.00001
    end
  elseif drag then
    if drag.alt_restore then
      out=drag.value or value
      changed=math.abs(out-value)>0.00001
    end
    M.knob_drags[id]=nil
  end
  local reset_hit=controls.double_click(ctx) or (reaper.ImGui_IsItemClicked and reaper.ImGui_IsItemClicked(ctx,1))
  local wh,nv=controls.wheel(ctx,value,0.01,minv,maxv)
  if wh then out,changed=nv,true end
  if reset_hit then out=reset == nil and ((minv<0) and 0 or 1) or reset end
  local hovered=reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx)
  local shown
  if feedback=='width' then
    local percent=out>=0 and math.floor(out*100+.5) or math.ceil(out*100-.5)
    shown=tostring(percent)..'%'
  else shown=pan_label(out) end
  if controls.show_tooltips~=false and active and drag and reaper.ImGui_BeginTooltip and reaper.ImGui_EndTooltip and reaper.ImGui_Text then
    reaper.ImGui_BeginTooltip(ctx)
    reaper.ImGui_Text(ctx,(tooltip or 'Control')..': '..shown)
    if ctrl or shift then
      if reaper.ImGui_TextDisabled then reaper.ImGui_TextDisabled(ctx,'Fine adjust') end
    end
    reaper.ImGui_EndTooltip(ctx)
  elseif hovered and reaper.ImGui_SetTooltip then
    reaper.ImGui_SetTooltip(ctx,(tooltip or 'Control')..': '..shown..'\nShift/Ctrl-drag: fine adjust  •  Ctrl+Shift: this track only  •  Alt-drag: return to start  •  Right/double-click: reset')
  end
  local norm=math.max(0,math.min(1,(out-minv)/math.max(0.0001,maxv-minv)))
  local a1,a2=math.pi*0.75,math.pi*2.25
  local angle=a1+(a2-a1)*norm
  local width_knob=feedback=='width'
  local knob_size=(width_knob and 20 or 23)*u
  local knob_height=knob_size*1.1
  if light_background and dl and reaper.ImGui_DrawList_AddCircleFilled then
    -- The mixer sprite is translucent. Back its face with graphite so light
    -- track colors do not wash out the shading or the position indicator.
    reaper.ImGui_DrawList_AddCircleFilled(dl,cx,cy,knob_size*0.46,0x292C2DFF,CIRCLE_SEGMENTS)
  end
  if dl and reaper.ImGui_DrawList_AddCircleFilled
      and mixer_art.draw(ctx,dl,'pan',cx-knob_size/2,cy-knob_height/2,knob_size,knob_height) then
    local accent=mixer_art.accent()
    local ink=out<0 and width_knob and theme.accent_color or accent or 0xA5CFD0FF
    local radius=(width_knob and 8 or 8.5)*u
    if width_knob then
      local scale_ink=accent and ((accent&0xFFFFFF00)|0x45) or 0x244044FF
      draw_arc(dl,cx,cy,radius,a1,a2,scale_ink,2*u)
      local half=(a2-a1)*0.5*math.abs(out)
      local center=(a1+a2)/2
      draw_arc(dl,cx,cy,radius,center-half,center+half,ink,1.6*u)
      reaper.ImGui_DrawList_AddCircleFilled(dl,cx,cy,3.5*u,0xD6DEDEFF,CIRCLE_SEGMENTS)
      angle=out<0 and center-half or center+half
    end
    reaper.ImGui_DrawList_AddCircleFilled(dl,cx+math.cos(angle)*radius,cy+math.sin(angle)*radius,
      (hovered or active) and 2.4*u or 2*u,ink,CIRCLE_SEGMENTS)
    return changed and not reset_hit,out,reset_hit
  end
  -- The open-bottom halo runs from the lower-left endpoint, over the top,
  -- to the lower-right endpoint. Pan fills one side from center; width fills
  -- symmetrically, using gold for positive and violet for negative values.
  local center=(a1+a2)/2
  local pan_a1,pan_a2=math.pi*0.5,math.pi*2.5
  local angle=pan_a1+(pan_a2-pan_a1)*norm
  local feedback_ring=(feedback=='width' and out<0) and theme.accent_color or (ring or 0xE8E9E4FF)
  if dl and reaper.ImGui_DrawList_AddCircleFilled then
    local face=(compact and 7.2 or 9.2)*u
    local track_radius=(compact and 12.5 or 15)*u
    local halo_radius=track_radius-2.5*u
    local halo_border=0x1C2022FF
    local halo_border_width=3.8*u
    local halo_width=3.0*u
    -- Explicit tessellation keeps the small rims circular at high UI scales.
    reaper.ImGui_DrawList_AddCircleFilled(dl,cx+0.5*u,cy+u,track_radius+0.5*u,0x10131588,CIRCLE_SEGMENTS)
    reaper.ImGui_DrawList_AddCircleFilled(dl,cx,cy,track_radius,0x303639FF,CIRCLE_SEGMENTS)

    local function halo(from,to,col)
      draw_arc(dl,cx,cy,halo_radius,from,to,halo_border,halo_border_width)
      reaper.ImGui_DrawList_AddCircleFilled(dl,cx+math.cos(from)*halo_radius,cy+math.sin(from)*halo_radius,halo_border_width/2,halo_border,24)
      reaper.ImGui_DrawList_AddCircleFilled(dl,cx+math.cos(to)*halo_radius,cy+math.sin(to)*halo_radius,halo_border_width/2,halo_border,24)
      draw_arc(dl,cx,cy,halo_radius,from,to,col,halo_width)
      reaper.ImGui_DrawList_AddCircleFilled(dl,cx+math.cos(from)*halo_radius,cy+math.sin(from)*halo_radius,halo_width/2,col,24)
      reaper.ImGui_DrawList_AddCircleFilled(dl,cx+math.cos(to)*halo_radius,cy+math.sin(to)*halo_radius,halo_width/2,col,24)
    end

    if feedback=='width' then
      -- Width has a continuous, open-bottom scale; its active halo grows on
      -- both sides together and changes to the theme accent below zero.
      halo(a1,a2,0x42494CFF)
      local half=math.pi*0.75*math.min(1,math.abs(out))
      if math.abs(out)>0.025 then halo(center-half,center+half,feedback_ring) end
    else
      -- Pan is directional: show only the sweep from center toward its value,
      -- not the symmetric continuous scale used by the width knob.
      local from,to=center,angle
      if to<from then from,to=to,from end
      if math.abs(out)<=0.025 then from,to=center-0.14,center+0.14 end
      halo(from,to,feedback_ring)
    end
    -- Light-gray rotating cap, separated from the halo by a dark outline.
    reaper.ImGui_DrawList_AddCircleFilled(dl,cx+0.3*u,cy+0.6*u,face+u,0x1A1D1FFF,CIRCLE_SEGMENTS)
    reaper.ImGui_DrawList_AddCircleFilled(dl,cx,cy,face,0x252A2DFF,CIRCLE_SEGMENTS)
    reaper.ImGui_DrawList_AddCircleFilled(dl,cx-0.4*u,cy-0.5*u,face-1.3*u,0xA2A8AAFF,CIRCLE_SEGMENTS)
    reaper.ImGui_DrawList_AddCircleFilled(dl,cx-0.8*u,cy-1.2*u,face-3.2*u,0xBCC1C2FF,CIRCLE_SEGMENTS)
    if reaper.ImGui_DrawList_AddCircle then reaper.ImGui_DrawList_AddCircle(dl,cx,cy,face,0x171A1CFF,CIRCLE_SEGMENTS,u) end
  end
  return changed and not reset_hit, out, reset_hit
end

local function input_button(ctx, track, width, height, state)
  input_selector.draw(ctx,track,width,state,function(value,preserve_channel)
    edit(state,'Set record input',function(t,v)
      api.track.set_input(t,input_selector.source_value(api.track.input(t),v,preserve_channel))
    end,value)
  end,height)
end

local function record_mode_button(ctx,track,width,height,state)
  local mode=api.track.recmode(track)
  local label=mode==2 and 'off' or ((mode==0 or mode==7 or mode==8) and 'in' or 'out')
  if input_selector.draw_button(ctx,'##record_mode',label,width,height) then
    api.show_native_track_menu('track_input',track)
  end
  if reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_SetTooltip then
    reaper.ImGui_SetTooltip(ctx,controls.hint('Record mode • Wheel to change • Click for REAPER recording options'))
  end
  local changed,value=controls.choice(ctx,mode,{0,1,2,3,4,5,6,7,8},0)
  if changed then edit(state,'Set record mode',api.track.set_recmode,value) end
end

local function input_fx_button(ctx,track,width,height)
  local count=reaper.TrackFX_GetRecCount and reaper.TrackFX_GetRecCount(track) or 0
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  if reaper.ImGui_InvisibleButton(ctx,'##input_fx',width,height) then
    track_actions.queue('input_fx',{track})
  end
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  if not mixer_art.item(ctx,dl,count>0 and 'input_fx_on' or 'input_fx_empty',x,y,width,height) then
    reaper.ImGui_DrawList_AddRectFilled(dl,x,y,x+width,y+height,0x191D1EFF,2)
    reaper.ImGui_DrawList_AddText(dl,x+2,y+2,count>0 and mixer_art.accent(0xA5CFD0FF) or 0xCBCFD0FF,'IN FX')
  end
  if reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_SetTooltip then
    reaper.ImGui_SetTooltip(ctx,('Input FX (%d) • Open this track’s input FX chain'):format(count))
  end
end

local function arm_button(ctx, track, active, automatic, on_click)
  local u=theme.px(CONTROL_SCALE)
  local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
  local dl = reaper.ImGui_GetWindowDrawList(ctx)
  local hit=reaper.ImGui_InvisibleButton and reaper.ImGui_InvisibleButton(ctx,'##arm',26*u,26*u)
  local sprite=automatic and (active and 'arm_auto_on' or 'arm_auto') or (active and 'arm_on' or 'arm_off')
  if not mixer_art.item(ctx,dl,sprite,x,y,26*u,26*u)
      and dl and reaper.ImGui_DrawList_AddCircleFilled then
    local cx,cy=x+13*u,y+13*u
    reaper.ImGui_DrawList_AddCircleFilled(dl,cx,cy,13*u,(theme.is_light and theme.colors.frame or 0x25282BFF),CIRCLE_SEGMENTS)
    if theme.is_light and reaper.ImGui_DrawList_AddCircle then
      reaper.ImGui_DrawList_AddCircle(dl,cx,cy,12*u,theme.colors.border,CIRCLE_SEGMENTS,u)
    end
    if automatic then
      -- Auto-arm mode stays identifiable while disarmed, but only lights red
      -- when REAPER currently has the selected track armed.
      reaper.ImGui_DrawList_AddCircleFilled(dl,cx,cy,10*u,active and 0xE84B60FF or (theme.is_light and 0x626970FF or 0x747B7FFF),CIRCLE_SEGMENTS)
      if reaper.ImGui_DrawList_AddLine then
        local ink=0x111315FF
        reaper.ImGui_DrawList_AddLine(dl,cx-4.3*u,cy+4.2*u,cx,cy-5*u,ink,1.8*u)
        reaper.ImGui_DrawList_AddLine(dl,cx,cy-5*u,cx+4.3*u,cy+4.2*u,ink,1.8*u)
        reaper.ImGui_DrawList_AddLine(dl,cx-2.3*u,cy+u,cx+2.3*u,cy+u,ink,1.8*u)
      end
    elseif active then
      if reaper.ImGui_DrawList_AddCircle then reaper.ImGui_DrawList_AddCircle(dl,cx,cy,10*u,0xEA4A5FFF,CIRCLE_SEGMENTS,3*u) end
    elseif reaper.ImGui_DrawList_AddCircle then
      reaper.ImGui_DrawList_AddCircleFilled(dl,cx,cy,10*u,theme.is_light and 0x606977FF or 0xA3A8AAFF,CIRCLE_SEGMENTS)
      reaper.ImGui_DrawList_AddCircleFilled(dl,cx,cy,5*u,(theme.is_light and theme.colors.frame or 0x25282BFF),CIRCLE_SEGMENTS)
    end
  end
  if reaper.ImGui_InvisibleButton then
    if hit then
      local ctrl,alt=key_mods(ctx)
      if ctrl and alt then
        undo.edit('Exclusive record arm',function()
          for _,t in ipairs(all_project_tracks(false)) do
            if reaper.SetTrackUIRecArm then reaper.SetTrackUIRecArm(t,0,1)
            else reaper.SetMediaTrackInfo_Value(t,'I_RECARM',0) end
          end
          if reaper.SetTrackUIRecArm then reaper.SetTrackUIRecArm(track,1,0)
          else reaper.SetMediaTrackInfo_Value(track,'I_RECARM',1) end
          reaper.UpdateArrange()
        end)
      else on_click(not active) end
    end
    if reaper.ImGui_IsItemClicked and reaper.ImGui_IsItemClicked(ctx,1) then
      local _,_,shift=key_mods(ctx)
      if shift then api.show_native_track_menu('track_input',track)
      else on_click(false) end
    end
    local changed,out=controls.toggle(ctx,active)
    if changed then on_click(out) end
  end
  if reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_SetTooltip then
    local status=automatic and (active and 'Auto-arm when selected • currently armed'
      or 'Auto-arm when selected • currently unarmed')
      or (active and 'Record armed' or 'Record disarmed')
    reaper.ImGui_SetTooltip(ctx,status..'\nClick: arm  •  Ctrl+Alt: exclusive arm\nRight-click: disarm  •  Shift+right-click: REAPER recording options')
  end
end

local function monitor_button(ctx, mode, on_click, width, compact, track)
  local u=compact_px(1,compact)
  local w,h=compact_px(width or 30,compact),compact_px(compact and 20 or 22,compact)
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx); local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local hit=reaper.ImGui_InvisibleButton and reaper.ImGui_InvisibleButton(ctx,'##monitor',w,h)
  local active=mode~=0; local col=active and (mode==2 and 0xE0B64DFF or 0xD5D8DAFF) or 0x697076FF
  if theme.is_light then col=active and (mode==2 and theme.colors.gold or theme.colors.accent) or 0x697076FF end
  local sprite=({[0]='monitor_off','monitor_on','monitor_auto'})[mode] or 'monitor_off'
  if not mixer_art.item(ctx,dl,sprite,x,y,w,h) and dl and reaper.ImGui_DrawList_AddLine then
    local cx=x+w/2
    reaper.ImGui_DrawList_AddCircleFilled(dl,cx,y+3*u,1.4*u,col,24)
    for i=0,2 do draw_arc(dl,cx,y+4*u,(6+i*4)*u,math.pi*0.25,math.pi*0.75,col,2*u) end
  end
  if reaper.ImGui_InvisibleButton then
    if hit then on_click((mode+1)%3) end
    if track and reaper.ImGui_IsItemClicked and reaper.ImGui_IsItemClicked(ctx,1) then
      local _,_,shift=key_mods(ctx)
      if shift then api.show_native_track_menu('track_input',track)
      else on_click(0) end
    end
    local changed,out=controls.choice(ctx,mode,{0,1,2})
    if changed then on_click(out) end
  end
  if reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_SetTooltip then
    local label=({[0]='Monitoring off',[1]='Monitor input',[2]='Tape auto monitoring'})[mode] or 'Input monitoring'
    reaper.ImGui_SetTooltip(ctx,controls.hint(label..'\nClick: cycle  •  Wheel: mode\nRight-click: off  •  Shift+right-click: REAPER recording options'))
  end
end

local function light_button(ctx, id, enabled, on_click)
  local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
  local dl = reaper.ImGui_GetWindowDrawList(ctx)
  if dl and reaper.ImGui_DrawList_AddCircleFilled then
    reaper.ImGui_DrawList_AddCircleFilled(dl, x + 9, y + 11, 5, enabled and 0xB98AE8FF or 0x34383DFF)
    if reaper.ImGui_DrawList_AddCircle then reaper.ImGui_DrawList_AddCircle(dl, x + 9, y + 11, 7, 0x17191CFF, 0, 2) end
  end
  if reaper.ImGui_InvisibleButton then
    if reaper.ImGui_InvisibleButton(ctx, id, 18, 22) and on_click then on_click() end
  elseif reaper.ImGui_Button(ctx, (enabled and '●' or '○') .. id, 18, 22) and on_click then on_click() end
end

local function safe_child(ctx, id, w, h, flags, fn)
  local visible = reaper.ImGui_BeginChild(ctx, id, w, h, 0, controls.scroll_flags(flags))
  if visible then
    fn()
    if ((flags or 0) & reaper.ImGui_WindowFlags_NoScrollWithMouse())==0 then controls.scroll_end(ctx) end
    reaper.ImGui_EndChild(ctx)
  end
  return visible
end

local function slot_button(ctx, label, id, enabled, on_click, on_toggle, offline)
  local avail = reaper.ImGui_GetContentRegionAvail(ctx) or 120
  local row_w = on_toggle and math.max(20, avail - 22) or math.max(1,avail)
  local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
  local dl = reaper.ImGui_GetWindowDrawList(ctx)
  if dl and reaper.ImGui_DrawList_AddRectFilled then
    local bg = label == '' and 0x352E32FF or (offline and 0x29272AFF or (enabled and 0x56554BFF or 0x3B3538FF))
    local fg = offline and 0x777C77FF or (enabled and 0xEEE7D7FF or 0xAAAFAAFF)
    reaper.ImGui_DrawList_AddRectFilled(dl, x, y, x + row_w, y + 22, bg, 5)
    if label ~= '' and reaper.ImGui_DrawList_AddText then reaper.ImGui_DrawList_AddText(dl, x + 6, y + 4, fg, label) end
  end
  local hit = reaper.ImGui_InvisibleButton and reaper.ImGui_InvisibleButton(ctx, '##' .. id, row_w, 22)
  if reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_SetTooltip and label ~= '' then
    reaper.ImGui_SetTooltip(ctx, label .. (offline and ' (offline)' or (enabled and ' (enabled)' or ' (bypassed)')))
  end
  if hit and on_click then on_click() end
  if on_toggle then
    reaper.ImGui_SameLine(ctx)
    light_button(ctx, '##' .. id .. '_bypass', enabled, function() on_toggle(not enabled) end)
  end
end

local function compact_fx_name(name)
  local out = (name or ''):gsub('^[^:]+:%s*', ''):gsub('%s*%([^%)]*%)%s*$', '')
  if #out > 17 then out = out:sub(1, 16) .. '…' end
  return out
end

local function routing_button(ctx, track, on_click, compact)
  local u=compact_px(1,compact)
  local w,h=compact_px(compact and 24 or 30,compact),(compact and 26 or 36)*u
  local x, y = reaper.ImGui_GetCursorScreenPos(ctx); local dl = reaper.ImGui_GetWindowDrawList(ctx)
  local route=api.routing_state(track)
  local sent=route.sends+route.hardware>0
  local received=route.receives>0
  local palette=theme.routing_colors
  local invisible=reaper.ImGui_InvisibleButton
  local hit
  if invisible then hit=invisible(ctx,'##routing',w,h)
  else hit=reaper.ImGui_Button(ctx,'I/O##routing',w,h) end
  local sprite='io'..(sent and '_s' or '')..(received and '_r' or '')..(route.parent and '' or '_dis')
  if not mixer_art.item(ctx,dl,sprite,x,y,w,h) and dl and reaper.ImGui_DrawList_AddRectFilled then
    reaper.ImGui_DrawList_AddRectFilled(dl,x+1,y+1,x+w-1,y+h-1,(theme.is_light and theme.colors.frame or 0x3A3D3FFF),3)
    local function stripe(yy,active,tint)
      reaper.ImGui_DrawList_AddRectFilled(dl,x+5*u,y+yy*u,x+w-5*u,y+(yy+4)*u,active and tint or palette.inactive,2*u)
    end
    stripe(compact and 4 or 7,route.parent,palette.parent)
    stripe(compact and 11 or 16,sent,palette.send)
    stripe(compact and 18 or 25,received,palette.receive)
  end
  if hit and on_click then on_click() end
  if invisible and reaper.ImGui_IsItemClicked and reaper.ImGui_IsItemClicked(ctx,1) then
    api.show_native_track_menu('track_routing',track)
  end
  if reaper.ImGui_IsItemHovered and reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_SetTooltip then
    reaper.ImGui_SetTooltip(ctx,string.format(
      'Routing: Master/Parent %s  •  %d sends  •  %d hardware outputs  •  %d receives',
      route.parent and 'on' or 'off',route.sends,route.hardware,route.receives))
  end
end

local function blend_color(base,tint,amount)
  local function channel(shift)
    local from,to=(base>>shift)&255,(tint>>shift)&255
    return math.floor(from+(to-from)*amount+0.5)<<shift
  end
  return channel(24)|channel(16)|channel(8)|0xFF
end

local function number_text_color(background)
  local function linear_channel(shift)
    local value=((background>>shift)&255)/255
    if value<=0.04045 then return value/12.92 end
    return ((value+0.055)/1.055)^2.4
  end
  local luminance=0.2126*linear_channel(24)+0.7152*linear_channel(16)+0.0722*linear_channel(8)
  return luminance>=0.179 and 0x000000FF or 0xFFFFFFFF
end

local function draw_compact(ctx,state,strip_w,ah,expanded,narrow,available_rack_width)
  local t=state.selected_track
  local u=theme.px(STRIP_SCALE)
  local right_padding=3*u
  -- Keep the compact controls intact; an exceptionally short parent panel
  -- can scroll instead of silently clipping its footer and lower buttons.
  local strip_h=math.max(theme.px(narrow and 150 or 128),ah)
  local no_scroll=(reaper.ImGui_WindowFlags_NoScrollbar and reaper.ImGui_WindowFlags_NoScrollbar() or 0)
    | (reaper.ImGui_WindowFlags_NoScrollWithMouse and reaper.ImGui_WindowFlags_NoScrollWithMouse() or 0)
  safe_child(ctx,'##compact_strip',strip_w,strip_h,no_scroll,function()
    local tight=reaper.ImGui_PushStyleVar and reaper.ImGui_PopStyleVar and reaper.ImGui_StyleVar_ItemSpacing
    if tight then reaper.ImGui_PushStyleVar(ctx,reaper.ImGui_StyleVar_ItemSpacing(),2*u,u) end
    local strip_font=reaper.ImGui_PushFont and reaper.ImGui_PopFont
    local body_font_size=theme.px(theme.font_sizes.body or 12)
    if strip_font then reaper.ImGui_PushFont(ctx,nil,body_font_size) end
    local name=api.track.name(t)
    local number=reaper.GetMediaTrackInfo_Value(t,'IP_TRACKNUMBER') or 0
    if name=='' and number<0 then name='Master' end
    local zx,zy=reaper.ImGui_GetCursorScreenPos(ctx)
    local zw=reaper.ImGui_GetContentRegionAvail(ctx) or strip_w
    local window_x,window_y=reaper.ImGui_GetWindowPos(ctx)
    local window_w,window_h=reaper.ImGui_GetWindowSize(ctx)
    local dl=reaper.ImGui_GetWindowDrawList(ctx)
    local native=api.track.color(t)
    -- Reclaim the second recording row only while both detailed controls
    -- are actually visible. Keep the device picker and live arm/monitor.
    local shared_input=expanded and state.input_controls_visible
    local header_h=(expanded and (shared_input and HEADER_HEIGHT-26 or HEADER_HEIGHT) or 40)*u
    local track_color=native and native~=0 and color.native_to_rgba(native)
    local header_bg=track_color or 0x292C2DFF
    local light_header=number_text_color(header_bg)==0x000000FF
    local index_bg=track_color or 0xE3DDDEFF
    local body_bg=0x3B393DFF
    if track_color then body_bg=blend_color(body_bg,track_color,0.20) end
    local footer_y=window_y+window_h-FOOTER_HEIGHT*u
    local index_h=INDEX_HEIGHT*u
    local index_y=window_y+window_h-index_h
    local body_y=zy+header_h
    local right=window_x+window_w
    reaper.ImGui_DrawList_AddRectFilled(dl,window_x,zy,right,body_y,header_bg)
    reaper.ImGui_DrawList_AddRectFilled(dl,window_x,body_y,right,index_y,body_bg)
    if not mixer_art.draw(ctx,dl,'shade',window_x,body_y,window_w,index_y-body_y)
        and reaper.ImGui_DrawList_AddRectFilledMultiColor then
      reaper.ImGui_DrawList_AddRectFilledMultiColor(dl,window_x,body_y,right,index_y,
        0x06080A0A,0x06080A0A,0x06080A5E,0x06080A5E)
    end
    reaper.ImGui_DrawList_AddLine(dl,window_x,zy,window_x+window_w,zy,0xFFFFFF18,1)
    reaper.ImGui_DrawList_AddLine(dl,window_x+window_w-1,zy,window_x+window_w-1,window_y+window_h,0x101213BB,1)
    local button_width=theme.px(26*CONTROL_SCALE)
    if expanded then
      local input_x=zx+6*u
      local input_w=zw-12*u
      local row_h=22*u
      local mode_y=zy+32*u
      reaper.ImGui_SetCursorScreenPos(ctx,input_x,zy+6*u)
      input_button(ctx,t,input_w,row_h,state)
      if not shared_input then
        reaper.ImGui_SetCursorScreenPos(ctx,input_x,mode_y)
        record_mode_button(ctx,t,input_w*0.55,row_h,state)
        reaper.ImGui_SetCursorScreenPos(ctx,zx+zw-6*u-button_width,mode_y-u)
        input_fx_button(ctx,t,button_width,row_h+4*u)
      end
    end
    local panmode=pan.effective_mode(t)
    local left_value=panmode==6 and api.track.dualpan_l(t) or api.track.pan(t)
    local left_native=panmode==6 and api.track.set_dualpan_l or api.track.set_pan
    local function left_setter(tr,value)
      local mode=pan.effective_mode(tr)
      if (panmode==6 and mode==6) or (panmode~=6 and mode~=6) then left_native(tr,value) end
    end
    local paired=panmode==5 or panmode==6
    local knob_w=compact_px(KNOB_WIDTH,true)
    local knob_center=zx+zw/2
    local knob_y=zy+(expanded and (shared_input and 33 or 59) or 4)*u
    local pan_x=knob_center-knob_w/2-(paired and (knob_w/2+u) or 0)
    local width_x=knob_center+u
    if paired then
      local h=compact_px(KNOB_WIDTH,true)
      reaper.ImGui_DrawList_AddRectFilled(dl,pan_x,knob_y+u,width_x+knob_w,knob_y+h-u,0x15191ABF,h/2)
    end
    reaper.ImGui_SetCursorScreenPos(ctx,pan_x,knob_y)
    local changed,out,reset=knob(ctx,'##compact_pan',left_value,-1,1,0xE7E8E3FF,panmode==6 and -1 or 0,panmode==6 and 'Left pan' or 'Pan',nil,true,light_header and not paired)
    if reset then control_edit(ctx,state,t,panmode==6 and 'Reset left pan' or 'Reset track pan',left_setter,out)
    else undo.gesture(ctx,'compact_pan',panmode==6 and 'Set left pan' or 'Set track pan',changed,function()
      control_each(state,t,ctx,function(tr) left_setter(tr,out) end)
    end) end
    if paired then
      reaper.ImGui_SetCursorScreenPos(ctx,width_x,knob_y)
      local second_value=panmode==6 and api.track.dualpan_r(t) or api.track.width(t)
      local second_native=panmode==6 and api.track.set_dualpan_r or api.track.set_width
      local function second_setter(tr,value)
        if pan.effective_mode(tr)==panmode then second_native(tr,value) end
      end
      local second_feedback='width'
      if panmode==6 then second_feedback=nil end
      local wchanged,wout,wreset=knob(ctx,'##compact_width',second_value,-1,1,0xF0B525FF,1,
        panmode==6 and 'Right pan' or 'Stereo width',second_feedback,true)
      if wreset then control_edit(ctx,state,t,panmode==6 and 'Reset right pan' or 'Reset stereo width',second_setter,wout)
      else undo.gesture(ctx,'compact_width',panmode==6 and 'Set right pan' or 'Set stereo width',wchanged,function()
        control_each(state,t,ctx,function(tr) second_setter(tr,wout) end)
      end) end
    end
    local by=zy+header_h+BAY_TOP_PADDING*u
    local bx=zx
    -- Anchor to the actual child window, not the content cursor (which includes
    -- theme-dependent padding). Both footer bands finish at the visible edge.
    local record_h=expanded and compact_px(2*AUX_HEIGHT,true) or 0
    local record_y=footer_y-record_h-2*u
    local bay_bottom=record_y-(expanded and 2*u or 0)
    local readout_size=theme.px(theme.font_sizes.readout or 11)
    local readout_h=readout_size+2*u
    local meter_y=by+readout_h+READOUT_BOTTOM_PADDING*u
    local travel=math.max(1,bay_bottom-meter_y)
    local reduction=meter.read_gain_reduction(t)
    -- Reserve the widest scaled button as well as the fader and its gap.
    -- Their scales differ, so a fixed gain-reduction width can push the
    -- right-hand controls past the strip's content edge.
    local buttons_x=zx+zw-button_width-right_padding
    -- Keep button targets fixed. Share the remaining width between the
    -- stereo meter, gain reduction and fader, including at fractional scales.
    local bay=math.max(1,buttons_x-bx-2*u)
    local gr_width=math.min(10*u,math.max(5*u,bay-64*u))
    local scale=math.max(.01,math.min(u,(bay-gr_width)/64))
    local fader_scale=scale
    local meter_width=36*scale
    local fader_x=bx+meter_width+gr_width
    local peak_l,peak_r=api.track.peak(t)
    reaper.ImGui_SetCursorScreenPos(ctx,bx,meter_y)
    if strip_font then reaper.ImGui_PushFont(ctx,nil,theme.px((theme.font_sizes.readout or 11)*0.8)*scale/u) end
    meter.draw(ctx,peak_l,peak_r,meter_width,'compact_'..tostring(t),travel,api.track.arm(t),t,scale)
    if strip_font then reaper.ImGui_PopFont(ctx) end
    if gr_width>0 then
      reaper.ImGui_SetCursorScreenPos(ctx,bx+meter_width,meter_y)
      meter.draw_gain_reduction(ctx,reduction,gr_width,travel,tostring(t),u)
    end
    local volume=api.track.volume(t)
    reaper.ImGui_SetCursorScreenPos(ctx,fader_x,meter_y)
    local fchanged,fvalue=fader.draw(ctx,'##compact_fader',fader_db(volume),nil,travel,true,fader_scale)
    local freset=controls.double_click(ctx) or (reaper.ImGui_IsItemClicked and reaper.ImGui_IsItemClicked(ctx,1))
    if freset then control_edit(ctx,state,t,'Reset track volume',api.track.set_volume,1)
    else undo.gesture(ctx,'compact_volume','Set track volume',fchanged,function()
      control_each(state,t,ctx,function(tr) api.track.set_volume(tr,lin(fvalue)) end)
    end) end
    if fchanged or freset then volume=api.track.volume(t) end
    local readout=db_text(volume)
    local readout_w=math.max(1,math.min(fader_x+28*fader_scale,buttons_x-2*u)-bx)
    if strip_font then reaper.ImGui_PushFont(ctx,nil,readout_size) end
    local text_w,text_h=reaper.ImGui_CalcTextSize(ctx,readout)
    if strip_font and text_w>readout_w then
      reaper.ImGui_PopFont(ctx)
      reaper.ImGui_PushFont(ctx,nil,readout_size*readout_w/text_w)
      text_w,text_h=reaper.ImGui_CalcTextSize(ctx,readout)
    end
    reaper.ImGui_DrawList_AddText(dl,bx+(readout_w-text_w)/2,by+(readout_h-text_h)/2,0xD0D5D7FF,readout)
    if strip_font then reaper.ImGui_PopFont(ctx) end
    local button_y=by
    local mute_solo_height=compact_px(MUTE_SOLO_HEIGHT,true)
    reaper.ImGui_SetCursorScreenPos(ctx,buttons_x,button_y)
    small_button(ctx,'M##compact_mute',api.track.mute(t),function()
      local ctrl,alt,shift=key_mods(ctx); set_mute_group(state,t,ctrl,alt,shift)
    end,24,true,function(v) edit(state,'Set track mute',api.track.set_mute,v) end)
    reaper.ImGui_SetCursorScreenPos(ctx,buttons_x,button_y+mute_solo_height)
    small_button(ctx,'S##compact_solo',api.track.solo(t),function()
      local ctrl,alt,shift=key_mods(ctx); set_solo_group(state,t,ctrl,alt,shift)
    end,24,true,function(v) edit(state,'Set track solo',api.track.set_solo,v) end,
      (reaper.GetMediaTrackInfo_Value(t,'B_SOLO_DEFEAT') or 0)>0)
    if expanded then
      local routing_y=button_y+2*(mute_solo_height+STRIP_STACK_SPACING*u)
      local standalone=narrow or available_rack_width<theme.px(110)
      if standalone then
        reaper.ImGui_SetCursorScreenPos(ctx,buttons_x,routing_y)
        routing_button(ctx,t,function() api.show_routing(t) end,true)
      end
      local aux_height=compact_px(AUX_HEIGHT,true)
      local automation_height=compact_px(AUTOMATION_HEIGHT,true)
      local gap=STRIP_STACK_SPACING*u
      local automation_y=routing_y+(standalone and button_width+gap or 0)
      local record_center=record_y+record_h/2
      reaper.ImGui_SetCursorScreenPos(ctx,zx+2*u,record_center-aux_height/2)
      monitor_button(ctx,api.track.monitor(t),function(v) edit(state,'Set input monitoring',api.track.set_monitor,v) end,24,true,t)
      reaper.ImGui_SetCursorScreenPos(ctx,fader_x+14*fader_scale-button_width/2,record_center-button_width/2)
      arm_button(ctx,t,api.track.arm(t),api.track.auto_arm(t),
        function(v) edit(state,'Set record arm',api.track.set_manual_arm or api.track.set_arm,v) end)
      reaper.ImGui_SetCursorScreenPos(ctx,buttons_x,automation_y)
      automation_button(ctx,api.track.automation(t),function() api.show_automation(t) end,true,
        function(v) edit(state,'Set automation mode',api.track.set_automation,v) end)
      reaper.ImGui_SetCursorScreenPos(ctx,buttons_x,automation_y+automation_height)
      phase_button(ctx,api.track.phase(t),function(v) edit(state,'Toggle track phase',api.track.set_phase,v) end,true)
    end

    local name_band_h=index_y-footer_y
    local name_font_size=name_band_h-2*u
    local fit_name_font=strip_font and body_font_size>name_font_size
    if fit_name_font then reaper.ImGui_PushFont(ctx,nil,name_font_size) end
    local name_max_w=window_w-theme.px(8)
    local short_name=name
    if reaper.ImGui_CalcTextSize(ctx,name)>name_max_w then
      while #short_name>0 and reaper.ImGui_CalcTextSize(ctx,short_name..'…')>name_max_w do
        local last=utf8 and utf8.offset and utf8.offset(short_name,-1) or #short_name
        short_name=short_name:sub(1,(last or #short_name)-1)
      end
    end
    if short_name~=name then short_name=short_name..'…' end
    local name_w,name_h=reaper.ImGui_CalcTextSize(ctx,short_name)
    reaper.ImGui_DrawList_AddText(dl,window_x+(window_w-name_w)/2,footer_y+(name_band_h-name_h)/2,
      0xE2E7E7FF,short_name)
    if fit_name_font then reaper.ImGui_PopFont(ctx) end
    reaper.ImGui_DrawList_AddRectFilled(dl,window_x,index_y,right,window_y+window_h,index_bg)
    if number>0 then
      local number_text=tostring(math.floor(number))
      if strip_font then
        local caption=theme.px((theme.font_sizes and theme.font_sizes.caption) or 11)
        reaper.ImGui_PushFont(ctx,nil,math.min(caption,index_h-4*u))
      end
      local number_w,number_h=reaper.ImGui_CalcTextSize(ctx,number_text)
      reaper.ImGui_DrawList_AddText(dl,window_x+(window_w-number_w)/2,index_y+(index_h-number_h)/2,
        number_text_color(index_bg),number_text)
      if strip_font then reaper.ImGui_PopFont(ctx) end
    end
    reaper.ImGui_SetCursorScreenPos(ctx,window_x,footer_y)
    reaper.ImGui_Dummy(ctx,window_w,FOOTER_HEIGHT*u)
    if short_name~=name and reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx,name) end
    if strip_font then reaper.ImGui_PopFont(ctx) end
    if tight then reaper.ImGui_PopStyleVar(ctx) end
  end)
end

function M.draw(ctx,state)
  local track=state.selected_track
  if not track then reaper.ImGui_TextDisabled(ctx,'No track selected');return end
  local available_width,available_height=reaper.ImGui_GetContentRegionAvail(ctx)
  available_width,available_height=available_width or 280,available_height or 400
  local rack_only=state.channel_rack_only==true
  local blend=math.max(0,math.min(1,(available_width-theme.px(190))/theme.px(110)))
  local strip_width=math.floor(theme.px(MIN_STRIP_WIDTH+(STRIP_WIDTH-MIN_STRIP_WIDTH)*blend)+.5)
  local narrow=available_width-strip_width<theme.px(103)
  strip_width=math.min(available_width,strip_width)
  -- Budget the header, the meter's button column and the bottom controls.
  local panel_height=(HEADER_HEIGHT+FOOTER_HEIGHT+BAY_TOP_PADDING+4+2*STRIP_STACK_SPACING)*STRIP_SCALE
  local button_height=(2*MUTE_SOLO_HEIGHT+26+AUTOMATION_HEIGHT+AUX_HEIGHT)*CONTROL_SCALE
  local full_height=theme.px(panel_height+button_height)
  local compact=available_height<full_height
  if M.last_compact~=nil and M.last_compact~=compact then undo.flush_gestures() end
  M.last_compact=compact
  if not rack_only then
    draw_compact(ctx,state,strip_width,available_height,not compact,narrow,available_width-strip_width)
    -- Keep the rack visible beside the compact strip until no space remains.
    if available_width<=strip_width then return end
    reaper.ImGui_SameLine(ctx,0,0)
  end
  local rack_width=rack_only and math.max(1,available_width) or math.max(1,available_width-strip_width)
  if reaper.ImGui_PushStyleColor and reaper.ImGui_Col_ChildBg then
    reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_ChildBg(),theme.colors.panel or 0x2C272BFF)
  end
  safe_child(ctx,'##channel_rack',rack_width,available_height,reaper.ImGui_WindowFlags_NoScrollbar(),function()
    local _,rack_height=reaper.ImGui_GetContentRegionAvail(ctx)
    rack.draw(ctx,track,state,rack_height or available_height)
  end)
  if reaper.ImGui_PopStyleColor and reaper.ImGui_Col_ChildBg then reaper.ImGui_PopStyleColor(ctx) end
end
return M
