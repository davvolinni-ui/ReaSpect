local hardware=require('ReaSpect.widgets.hardware')
local c = require('ReaSpect.widgets.controls')
local theme = require('ReaSpect.core.theme')
local M = {}
local undo=require('ReaSpect.core.undo')
local scopes, mixed_inputs = {}, {}
local typed_inputs={}
local function label_ink()
  return theme.ink and theme.ink.label or theme.colors.text or 0xB5BBC2FF
end

local short_labels={
  ['Source offset']='Offset', ['Source length']='Duration', ['Source BPM']='BPM',
  ['Active take']='Take', ['Channels']='Ch.', ['Automation']='Mode',
  ['Record mode']='Rec mode', ['Arm on select']='Auto-arm', ['Parent send']='Parent',
  ['Folder role']='Folder', ['Offset enabled']='Enabled', ['Fixed lanes']='Lanes',
  ['Preserve pitch']='Keep pitch', ['End (resize)']='End', ['Snap offset']='Snap',
  ['Semitones']='Semi', ['Fine tune']='Cents', ['Track icon']='Icon',
}
function M.row(ctx, label, draw, opts)
  opts = opts or {}
  local avail = reaper.ImGui_GetContentRegionAvail and reaper.ImGui_GetContentRegionAvail(ctx) or 240
  local compact=avail<theme.px(230)
  local lw = opts.label_width and theme.px(opts.label_width) or math.min(theme.px(112), math.max(theme.px(58),avail*(compact and .38 or .42)))
  local full=label
  if reaper.ImGui_CalcTextSize then
    local gap=theme.px(6)
    if short_labels[label] and (compact or reaper.ImGui_CalcTextSize(ctx,label)+gap>lw) then label=short_labels[label] end
    if avail<theme.px(158) and (label=='Position' or label=='Length') then
      label=label=='Position' and 'Pos' or 'Len'
      lw=theme.px(30)
    end
    lw=math.max(lw,reaper.ImGui_CalcTextSize(ctx,label)+gap)
  end
  if reaper.ImGui_TextColored then
    reaper.ImGui_TextColored(ctx,label_ink(),label)
  else reaper.ImGui_Text(ctx,label) end
  if label~=full and reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx,full) end
  if avail-lw>=(opts.min_field or theme.px(44)) then reaper.ImGui_SameLine(ctx, lw) end
  if reaper.ImGui_SetNextItemWidth then reaper.ImGui_SetNextItemWidth(ctx, -1) end
  draw()
end

function M.set_scope(ctx, key) scopes[tostring(ctx)] = key end

function M.tooltip(ctx, text)
  if text and reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx,c.hint(text)) end
end

function M.note(ctx,full,short)
  local width=reaper.ImGui_GetContentRegionAvail(ctx)
  local compact=reaper.ImGui_CalcTextSize(ctx,full)>width
  local shown=compact and short or full
  local tint=theme.ink and reaper.ImGui_PushStyleColor and reaper.ImGui_Col_Text
  if tint then reaper.ImGui_PushStyleColor(ctx,tint(),theme.ink.secondary) end
  if reaper.ImGui_CalcTextSize(ctx,shown)>width then
    reaper.ImGui_TextWrapped(ctx,shown)
  elseif tint then
    reaper.ImGui_Text(ctx,shown)
  else
    reaper.ImGui_TextDisabled(ctx,shown)
  end
  if tint then reaper.ImGui_PopStyleColor(ctx) end
  if compact then M.tooltip(ctx,full) end
end

-- REAPER enums often start at -1, use flags, or leave gaps. Never treat their
-- values as menu indices, or replace an unfamiliar value just by displaying it.
function M.enum(ctx, label, id, value, labels, values, on_change, opts)
  M.row(ctx,label,function()
    local changed,out=c.enum_combo(ctx,id,value,labels,values,opts)
    if changed then on_change(out) end
  end)
end

function M.section(ctx,state,key,title,default_open,context_key)
  local open=state.sections[key]
  if open==nil then open=default_open or false end
  local names={item_timing='timing',item_source='source',item_stretch='stretch',item_fades='fade-in',
    item_audio_subset='audio',item_midi_subset='midi',route_details='pan',track_print='freeze',track_icons='source',track_tools='route',track_notes='notes',
    track_fx_parameters='settings',track_advanced='timing',track_placement='track',track_recording='record'}
  local shown=open
  local id='##section_'..key..tostring(context_key or '')
  local tool=key=='track_print' or key=='track_icons' or key=='track_tools' or key=='track_notes' or key=='track_advanced' or key=='track_placement'
  local hit
  local focus_tool=state.focus_panel=='track' and (key=='route_details' or key=='track_fx_parameters')
  if tool or focus_tool then hit=hardware.disclosure(ctx,id,names[key],title,open)
  else hit=hardware.button(ctx,id,names[key] or 'more',title,-1,theme.px(25),open,nil,nil,nil,'section') end
  if hit then
    shown=not open
    if shown and reaper.ImGui_SetScrollHereY then reaper.ImGui_SetScrollHereY(ctx,0) end
  end
  if shown~=open then state.set_section(key,shown) end
  return shown
end

function M.combo(ctx, label, id, value, values, on_change, opts)
  local indices={}; for i=1,#values do indices[i]=i-1 end
  M.enum(ctx,label,id,value,values,indices,on_change,opts)
end

function M.checkbox(ctx, label, id, value, on_change, default, accent)
  local width=reaper.ImGui_GetContentRegionAvail(ctx)
  local column=math.min(theme.px(116),math.max(theme.px(78),width-theme.px(42)))
  M.row(ctx,label,function()
    local mixed=value=='__MIXED__'
    if default==nil then default=false end
    local changed,out=hardware.switch(ctx,id,not mixed and value or false,mixed,accent)
    local edited,next_value=c.toggle(ctx,value,default)
    if edited then changed,out=true,next_value end
    M.tooltip(ctx,(mixed and 'Mixed selection. ' or '')..'Wheel up/down: on/off. Right-click: reset.')
    if changed then on_change(out) end
  end,{label_width=column/theme.px(1)})
end

local function number_input(ctx,id,value,on_change,fmt,opts,label)
  opts=opts or {}
  local widget_id=id..'##scope_'..tostring(scopes[tostring(ctx)] or '')
  local function commit(v)
    if type(v)~='number' or v~=v or v==math.huge or v==-math.huge then return end
    if opts.min then v=math.max(opts.min,v) end
    if opts.max then v=math.min(opts.max,v) end
    if opts.quantum then v=math.floor(v/opts.quantum+0.5)*opts.quantum end
    if opts.min then v=math.max(opts.min,v) end
    if opts.max then v=math.min(opts.max,v) end
    if v==value then return end
    on_change(v)
  end
  if value=='__MIXED__' then
    local key=tostring(ctx)..id
    local scope=scopes[tostring(ctx)]
    local draft=mixed_inputs[key]
    if not draft or draft.scope~=scope then draft={scope=scope,text=''}; mixed_inputs[key]=draft end
    -- Track the draft every frame; EnterReturnsTrue hides intermediate text
    -- from ReaImGui and would discard a mixed-value edit on focus loss.
    local flags=0
    local entered,text
    if reaper.ImGui_InputTextWithHint then
      entered,text=reaper.ImGui_InputTextWithHint(ctx,widget_id,'Mixed',draft.text,flags)
    else entered,text=reaper.ImGui_InputText(ctx,widget_id,draft.text,flags) end
    draft.text=text or draft.text
    local done=reaper.ImGui_IsItemDeactivatedAfterEdit(ctx)
      or (reaper.ImGui_IsItemActive(ctx) and reaper.ImGui_IsKeyPressed(ctx,reaper.ImGui_Key_Enter()))
    local wheel,delta=c.wheel(ctx,0,opts.step or 0.1,nil,nil,opts.quantum)
    if (done or reaper.ImGui_IsItemActive(ctx)) and reaper.ImGui_Key_Escape and reaper.ImGui_IsKeyPressed(ctx,reaper.ImGui_Key_Escape(),false) then
      draft.text=''
    elseif opts.default~=nil and c.right_click(ctx) then draft.text='';commit(opts.default)
    elseif wheel and opts.on_delta then draft.text='';opts.on_delta(delta)
    elseif done then
      local number=tonumber(draft.text)
      draft.text=''
      if number then commit(number) end
    end
  else
    mixed_inputs[tostring(ctx)..id]=nil
    local key=tostring(ctx)..id
    local draft=opts.commit_on_finish and typed_inputs[key]
    if draft and draft.id~=widget_id then draft=nil;typed_inputs[key]=nil end
    local changed,out=c.drag_double(ctx,widget_id,draft and draft.value or value or 0,fmt,opts)
    local wh,nv=c.wheel(ctx,value or 0,opts.step or 0.1,opts.min,opts.max,opts.quantum)
    if opts.commit_on_finish then
      -- A partial time such as "1" in "12.5" can precede the event start.
      -- Keep text edits local while still previewing mouse drags live.
      local active=reaper.ImGui_IsItemActive(ctx)
      if draft or (changed and active and not reaper.ImGui_IsMouseDown(ctx,0)) then
        if changed then draft={id=widget_id,value=out} end
        typed_inputs[key]=nil
        if wh or reaper.ImGui_IsKeyPressed(ctx,reaper.ImGui_Key_Escape(),false) then
          changed=false
        elseif active and not reaper.ImGui_IsKeyPressed(ctx,reaper.ImGui_Key_Enter(),false) then
          typed_inputs[key]=draft
          changed=false
        elseif active or reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then
          changed,out=true,draft.value
        else
          changed=false
        end
      end
    end
    if opts.default~=nil and c.right_click(ctx) then
      if value~=opts.default then commit(opts.default) end
    elseif wh then commit(nv)
    else
      undo.property_gesture(ctx,widget_id,'Adjust '..(label or 'value'),changed,function() commit(out) end)
    end
  end
  local hint='Drag left/right: adjust  •  Alt: fine  •  Shift: faster\nDouble-click or Ctrl-click: type a value\nWheel: adjust  •  Shift: fine  •  Ctrl: coarse'
  if value=='__MIXED__' then
    hint='Click to type one value for all targets.'
    if opts.on_delta then hint=hint..'\nWheel adjusts each value relatively. Shift for fine steps.' end
  end
  if opts.targets then hint=opts.targets..'\n'..hint end
  if opts.default~=nil then hint=hint..'\nRight-click: reset to '..string.format(fmt or '%.3f',opts.default) end
  M.tooltip(ctx,(opts.tooltip and (opts.tooltip..'\n') or '')..hint)
end

M.number_input=number_input
function M.number(ctx, label, id, value, on_change, fmt, opts)
  M.row(ctx,label,function() number_input(ctx,id,value,on_change,fmt,opts,label) end)
end

local dial_specs={
  ['##takevol']={24,.15},['##takepan']={100,1},['##pitch']={12,.1},
  ['##rate']={1,.005},['##midipitch']={24,.2},['##midirate']={1,.005}
}
local art=require('ReaSpect.widgets.mixer_art')
local drag
local wheel_pin,wheel_until
local function dial(ctx,width,label,id,value,set,fmt,opts,compact_row)
  local r,px=reaper,theme.px
  local spec=opts.spec or dial_specs[id]
  local key=id..'##dial'..tostring(scopes[tostring(ctx)])
  local accent=hardware.accent()
  local mixed=value=='__MIXED__'
  local narrow=width<px(68)
  -- Shrink the artwork gradually before switching to two rows.
  local h=math.max(px(30),math.min(px(40),width*(narrow and .66 or .78)))
  if narrow and r.ImGui_GetWindowHeight then
    h=math.max(px(30),math.min(h,r.ImGui_GetWindowHeight(ctx)-px(186)))
  end
  local unit=h/40
  r.ImGui_BeginGroup(ctx)
  local x,y=r.ImGui_GetCursorScreenPos(ctx)
  local dl=r.ImGui_GetWindowDrawList(ctx)
  local cx=x+width/2
  local tw,th=r.ImGui_CalcTextSize(ctx,label)
  if compact_row then
    h=opts.pin_label and th or opts.fraction and px(10) or th+px(5)
  else
    r.ImGui_DrawList_AddText(dl,cx-tw/2,y,label_ink(),label)
    r.ImGui_Dummy(ctx,width,th)
  end
  local _,top=r.ImGui_GetCursorScreenPos(ctx)
  r.ImGui_InvisibleButton(ctx,key,width,h)
  local active=r.ImGui_IsItemActive(ctx)
  local hover=r.ImGui_IsItemHovered(ctx)
  local popup=key..'_exact'
  local exact=compact_row and hover and r.ImGui_IsItemClicked(ctx,0) and (r.ImGui_GetKeyMods(ctx)&r.ImGui_Mod_Ctrl())~=0
  if exact and not opts.pin_menu then r.ImGui_OpenPopup(ctx,popup) end
  local right=hover and r.ImGui_IsItemClicked(ctx,1)
  local reset=not exact and hover and (r.ImGui_IsMouseDoubleClicked(ctx,0) or (right and not opts.pin_menu))
  if not exact and r.ImGui_IsItemActivated(ctx) then drag={key=key,start=value,amount=0,last=0,baseline={}} end
  local changed,out=false,nil
  local relative=active and drag and drag.key==key and drag.start=='__MIXED__' and opts.on_delta
  if active and drag and drag.key==key and (relative or (not mixed and type(drag.start)=='number')) then
    local dx,dy=r.ImGui_GetMouseDelta(ctx)
    local mods=r.ImGui_GetKeyMods(ctx)
    if not r.ImGui_IsItemActivated(ctx) then
      local motion=(compact_row and dx or -dy)*spec[2]
      drag.amount=drag.amount+motion*((mods&r.ImGui_Mod_Alt())~=0 and .1 or 1)
    end
    out=(relative and 0 or drag.start)+drag.amount
    if opts.quantum then out=math.floor(out/opts.quantum+.5)*opts.quantum end
    if relative then
      changed=out~=drag.last
      drag.last=out
    else
      out=math.max(opts.min,math.min(opts.max,out))
      changed=out~=value
    end
  end
  local wheel,delta=c.wheel(ctx,0,opts.step,nil,nil,opts.quantum)
  if reset then
    drag=nil
    if value~=opts.default then set(opts.default) end
  elseif wheel then opts.on_delta(delta)
  else undo.property_gesture(ctx,key,'Adjust '..label,changed,function()
    if relative then opts.on_delta(out,drag.baseline)
    elseif opts.pin_menu then set(out,active)
    else set(out) end
  end,opts.pin_menu and undo.fx_settle or nil) end
  if not active and drag and drag.key==key then drag=nil end
  if opts.fraction then
    -- Reserve a consistent label column while keeping the full row draggable.
    if opts.pin_label then
      local column=math.min(px(106),math.floor(width*.48))
      r.ImGui_DrawList_PushClipRect(dl,x,y,x+column,y+h,true)
      r.ImGui_DrawList_AddText(dl,x,y,label_ink(),opts.pin_label)
      r.ImGui_DrawList_PopClipRect(dl)
      local offset=math.min(width-1,column+px(5))
      x,width=x+offset,width-offset
    end
    local mid=y+h/2
    local radius=math.min(width/2,px((hover or active) and 3 or 2))
    local inset=math.min(width/2,px(3))
    local left,right=x+inset,x+width-inset
    local thumb=left+(right-left)*math.max(0,math.min(1,opts.fraction))
    local rail=theme.is_light and 0x00000038 or 0xFFFFFF30
    r.ImGui_DrawList_AddLine(dl,left,mid,right,mid,rail,px(1))
    if thumb>left then r.ImGui_DrawList_AddLine(dl,left,mid,thumb,mid,accent,px(1)) end
    r.ImGui_DrawList_AddCircleFilled(dl,thumb,mid,radius,accent,16)
  elseif compact_row then
    local light=theme.is_light
    local radius=px(3)
    local bg=light and 0xD8DCE0FF or 0x24292EFF
    local a,b
    r.ImGui_DrawList_AddRectFilled(dl,x,y,x+width,y+h,bg,radius)
    local centered=id=='##takepan' or id=='##pitch' or id=='##midipitch'
    if not mixed then
      local pos
      if id=='##rate' or id=='##midirate' then pos=.5+math.log(math.max(.01,value))/math.log(16)
      elseif id=='##takevol' then pos=(value+60)/84
      else pos=.5+value/(2*spec[1]) end
      local origin=centered and .5 or 0
      pos=math.max(0,math.min(1,pos))
      a,b=x+width*math.min(pos,origin),x+width*math.max(pos,origin)
      if b>a then r.ImGui_DrawList_AddRectFilled(dl,a,y,b,y+h,accent,math.min(radius,(b-a)/2)) end
    end
    if centered then
      local mid=math.floor(x+width/2)
      r.ImGui_DrawList_AddRectFilled(dl,mid,y+px(3),mid+1,y+h-px(3),light and 0x00000055 or 0xFFFFFF55,0)
    end
    local pad=px(5)
    local title=label..(mixed and ' …' or '')
    local readout,rw
    if not mixed and (hover or active) then
      readout=fmt:format(value)
      rw=r.ImGui_CalcTextSize(ctx,readout)
      if rw+tw+3*pad>width then
        readout=fmt:match('^%S+'):format(value)
        rw=r.ImGui_CalcTextSize(ctx,readout)
        if rw+tw+3*pad>width then title='' end
        if rw+2*pad>width then readout=nil;title=label end
      end
    end
    local function text(ink,value_ink)
      if title~='' then r.ImGui_DrawList_AddText(dl,x+pad,y+(h-th)/2,ink,title) end
      if readout then r.ImGui_DrawList_AddText(dl,x+width-pad-rw,y+(h-th)/2,value_ink or ink,readout) end
    end
    text(label_ink(),theme.ink and theme.ink.value or theme.colors.text)
    if a and b>a then
      r.ImGui_DrawList_PushClipRect(dl,a,y,b,y+h,true)
      text(hardware.contrast_ink(accent))
      r.ImGui_DrawList_PopClipRect(dl)
    end

  else
    local cy=top+h*.48
    r.ImGui_DrawList_AddCircleFilled(dl,cx,cy,16*unit,0x23272AFF,32)
    art.draw(ctx,dl,'pan',cx-17*unit,cy-18*unit,34*unit,37*unit)
    if mixed then
      r.ImGui_DrawList_AddLine(dl,cx-5,cy,cx+5,cy,accent,2)
    else
      local angle=math.max(-1,math.min(1,(value-opts.default)/spec[1]))*2.36
      local rad=12*unit
      local function arc(first,last,color)
        local n=math.ceil(math.abs(last-first)*8)
        if n==0 then return end
        local function point(a)return cx+math.sin(a)*18*unit,cy-math.cos(a)*18*unit end
        local ax,ay=point(first)
        for j=1,n do
          local bx,by=point(first+(last-first)*j/n)
          r.ImGui_DrawList_AddLine(dl,ax,ay,bx,by,color,px(1.5))
          ax,ay=bx,by
        end
      end
      arc(-2.36,2.36,0x585F66FF)
      arc(0,angle,accent)
      r.ImGui_DrawList_AddCircleFilled(dl,cx+math.sin(angle)*rad,cy-math.cos(angle)*rad,px(hover and 2.7 or 2),accent,16)
    end
  end
  if opts.fraction and wheel then
    wheel_pin,wheel_until=key,r.time_precise()+.8
  end
  if opts.fraction and (active or (hover and wheel_pin==key and r.time_precise()<wheel_until)) then
    local readout=c.value_readout or r.ImGui_SetTooltip
    readout(ctx,label..' · '..(opts.display or fmt:format(value)))
  else
  M.tooltip(ctx,label..' · '..(mixed and 'Mixed values' or opts.display or fmt:format(value))..
    (opts.targets and '\n'..opts.targets or '')..
    '\nDrag '..(compact_row and 'horizontally' or 'vertically')..' or use the Wheel to adjust relatively. Alt-drag for fine control.\nDouble-click to reset. '..
    (compact_row and 'Ctrl-click to enter an exact value.' or 'Type an exact value in the number field.'))
  end
  if compact_row then
    if opts.pin_menu then
      opts.pin_menu(right,exact)
    elseif r.ImGui_BeginPopup(ctx,popup) then
      r.ImGui_Text(ctx,label)
      r.ImGui_SetNextItemWidth(ctx,px(115))
      number_input(ctx,id,value,set,fmt,opts,label)
      r.ImGui_EndPopup(ctx)
    end
    r.ImGui_EndGroup(ctx)
    return
  end
  r.ImGui_SetNextItemWidth(ctx,width)
  -- Measure the current readout instead of allocating four full dB labels.
  if not mixed then
    local room=width-px(7)
    if r.ImGui_CalcTextSize(ctx,fmt:format(value))>room then
      local short=fmt:match('^%S+')
      fmt=short
      if r.ImGui_CalcTextSize(ctx,fmt:format(value))>room then fmt=fmt:gsub('%+','') end
      if r.ImGui_CalcTextSize(ctx,fmt:format(value))>room then fmt='%.3g' end
    end
  end
  number_input(ctx,id,value,set,fmt,opts,label)
  r.ImGui_EndGroup(ctx)
end

function M.fx_slider(ctx,label,id,value,set,display,default,targets,on_wheel,pin_label,pin_menu,locked)
  local width=reaper.ImGui_GetContentRegionAvail(ctx)
  dial(ctx,math.max(1,width),label,id,value,set,'%.3f %%',{
    min=0,max=100,step=1,drag_step=.025,default=default,targets=targets,spec={100,.25},
    fraction=value/100,display=locked and 'Automation read' or display,pin_label=pin_label,
    on_delta=on_wheel,pin_menu=pin_menu
  },true)
end

function M.dual_number(ctx, label_a, id_a, value_a, label_b, id_b, value_b, on_a, on_b, fmt_a, fmt_b, opts_a, opts_b)
  local avail=reaper.ImGui_GetContentRegionAvail(ctx)
  if dial_specs[id_a] then
    if avail<theme.px(178) then
      M.pair_width=nil
      if avail>theme.px(20) then
        dial(ctx,avail,label_a,id_a,value_a,on_a,fmt_a,opts_a,true)
        dial(ctx,avail,label_b,id_b,value_b,on_b,fmt_b,opts_b,true)
      end
      return
    end
    local full=avail
    local gap=avail<theme.px(232) and theme.px(3) or 6
    if id_a=='##pitch' and M.pair_width then
      gap=M.pair_gap
      reaper.ImGui_SameLine(ctx,0,gap)
      full=M.pair_width
      M.pair_width=nil
    elseif id_a=='##takevol' then
      M.pair_width=nil
      -- Measure a stable minimum, independent of the current values.
      local cell=theme.px(34)
      for _,text in ipairs({'Gain','Pan','Pitch','Rate','0.00'}) do
        cell=math.max(cell,reaper.ImGui_CalcTextSize(ctx,text)+theme.px(4))
      end
      if avail>=4*cell+3*gap then
        full=(avail-gap)/2
        M.pair_width,M.pair_gap=full,gap
      end
    end
    -- A clipped child can briefly have only the gap (or less) available.
    -- Both ImGui hit targets need at least one pixel after the gap.
    if full<gap+2 then return end
    local width=(full-gap)/2
    dial(ctx,width,label_a,id_a,value_a,on_a,fmt_a,opts_a)
    reaper.ImGui_SameLine(ctx,0,gap)
    dial(ctx,width,label_b,id_b,value_b,on_b,fmt_b,opts_b)
    return
  end
  if avail<190 then
    M.number(ctx,label_a,id_a,value_a,on_a,fmt_a,opts_a)
    M.number(ctx,label_b,id_b,value_b,on_b,fmt_b,opts_b)
    return
  end
  local width=(avail-6)/2
  local function field(label,id,value,callback,fmt,opts)
    reaper.ImGui_BeginGroup(ctx)
    if id=='##item_fade_in' or id=='##item_fade_out' then
      local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
      local side=theme.px(15)
      if hardware.icon(ctx,id=='##item_fade_in' and 'fade-in' or 'fade-out',x,y,side,hardware.accent()) then
        reaper.ImGui_Dummy(ctx,side,side)
        reaper.ImGui_SameLine(ctx,0,4)
      end
    end
    reaper.ImGui_TextColored(ctx,label_ink(),label)
    reaper.ImGui_SetNextItemWidth(ctx,width)
    number_input(ctx,id,value,callback,fmt,opts,label)
    reaper.ImGui_EndGroup(ctx)
  end
  field(label_a,id_a,value_a,on_a,fmt_a,opts_a)
  reaper.ImGui_SameLine(ctx,0,6)
  field(label_b,id_b,value_b,on_b,fmt_b,opts_b)
end

return M
