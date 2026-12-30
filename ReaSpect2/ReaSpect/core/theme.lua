local persist = require('ReaSpect.core.persistence')
local font_file = require('ReaSpect.core.font_file')
local font_catalog = require('ReaSpect.core.font_catalog')
local mixer_art = require('ReaSpect.widgets.mixer_art')
local M = {editor_open=false,suggestions={},is_light=false,gui_scale=100}
local min_scale,max_scale,scale_step=75,175,5
local frame_scale=1

local function valid_scale(percent)
  return type(percent)=='number' and percent>=min_scale and percent<=max_scale and percent%scale_step==0
end

function M.set_gui_scale(percent)
  if not valid_scale(percent) then return end
  M.gui_scale=percent
  persist.set('gui_scale',percent)
end

function M.px(value) return value*frame_scale end
-- Logical pixel sizes; ReaImGui applies the display's DPI scaling.
M.font_sizes={body=12,heading=12,caption=11,readout=11,button=14,brand=16}
local font_defaults={body=12,heading=12,caption=11,readout=11,button=14,brand=16}
local font_cache=setmetatable({},{__mode='k'})
local font_revision=0
local font_styles={'Regular','Bold','Italic','Bold Italic'}
M.font_family='Default'
M.font_style='Regular'
M.font_path=''
M.font_index=0
function M.set_typography(size,family)
  size=tonumber(size) or 12
  if size~=size then size=12 end
  size=math.max(10,math.min(16,math.floor(size+.5)))
  if family~=nil then
    family=type(family)=='string' and family:match('^%s*(.-)%s*$') or ''
    M.font_family=(family=='' or family:lower()=='default') and 'Default' or family
    persist.set('font_family',M.font_family)
    font_revision=font_revision+1
  end
  for role,base in pairs(font_defaults) do M.font_sizes[role]=base+size-12 end
  persist.set('font_size',size)
end

function M.set_font_style(style)
  for _,choice in ipairs(font_styles) do
    if choice==style then
      M.font_style=style
      persist.set('font_style',style)
      font_revision=font_revision+1
      return
    end
  end
end

local function choose_variant(index)
  M.font_index=index
  persist.set('font_index',index)
  font_revision=font_revision+1
end

function M.set_font_file(path,index,restore)
  path=type(path)=='string' and path or ''
  index=math.tointeger(index) or 0
  local variants,err
  if path~='' then
    variants,err=font_file.variants(path)
    if not variants and not restore then M.font_notice=err;return false end
  end
  M.font_path,M.font_variants,M.font_notice=path,variants,err
  local active=variants and variants[1].index or (restore and index) or 0
  for _,variant in ipairs(variants or {}) do
    if variant.index==index then active=index;break end
  end
  persist.set('font_file',path)
  choose_variant(active)
  return true
end

local function release_font(ctx,entry)
  if entry.attached and reaper.ImGui_Detach then reaper.ImGui_Detach(ctx,entry.font) end
  entry.font,entry.attached=nil,nil
end

local function selected_font(ctx)
  local entry=font_cache[ctx]
  if entry and entry.revision==font_revision then return entry end
  if entry then release_font(ctx,entry) end
  entry={revision=font_revision}
  font_cache[ctx]=entry

  local ok,font
  if M.font_path~='' then
    if not M.font_variants or not reaper.ImGui_CreateFontFromFile then
      entry.error='Font file unavailable. Using Default.'
      return entry
    end
    ok,font=pcall(reaper.ImGui_CreateFontFromFile,M.font_path,M.font_index)
  elseif M.font_family=='Default' and reaper.GetOS and reaper.GetOS():match('^Win') and reaper.ImGui_CreateFont then
    local windows=os.getenv('WINDIR')
    if windows and reaper.ImGui_CreateFontFromFile then
      ok,font=pcall(reaper.ImGui_CreateFontFromFile,windows..'/Fonts/seguisb.ttf',0)
    end
    if not ok or not font then ok,font=pcall(reaper.ImGui_CreateFont,'Segoe UI Semibold',0) end
  elseif M.font_family~='Default' and reaper.ImGui_CreateFont then
    local flags=0
    if M.font_style:find('Bold',1,true) and reaper.ImGui_FontFlags_Bold then flags=flags|reaper.ImGui_FontFlags_Bold() end
    if M.font_style:find('Italic',1,true) and reaper.ImGui_FontFlags_Italic then flags=flags|reaper.ImGui_FontFlags_Italic() end
    ok,font=pcall(reaper.ImGui_CreateFont,M.font_family,flags)
  else
    return entry
  end
  if ok and font then
    entry.font=font
    if reaper.ImGui_Attach then
      reaper.ImGui_Attach(ctx,font)
      entry.attached=true
    end
  else
    entry.error='Font unavailable. Using Default.'
  end
  return entry
end
local defaults={window=0x17191CFF,panel=0x1D2024FF,frame=0x292C30FF,text=0xD4D7DBFF,accent=0xC6A4F3FF,gold=0xE5B84DFF,meter=0x7859C9FF,border=0x454A50FF,route_parent=0xC6A4F3FF,route_send=0xF2C43DFF,route_receive=0xEA5264FF}
local light_defaults={window=0xE3E7EDFF,panel=0xF6F7FAFF,frame=0xE5E8EEFF,text=0x252B36FF,border=0xA2AAB8FF,
  accent=0x62458FFF,gold=0x87600FFF,meter=0x7859C9FF,
  route_parent=0x62458FFF,route_send=0x87600FFF,route_receive=0xAF344BFF}
local keys={'window','panel','frame','text','accent','gold','meter','border','route_parent','route_send','route_receive'}
local labels={window='Window Background',panel='Panel Background',frame='Control Surface',text='Normal Text',accent='Accent / Negative Width',gold='Width / Send Accent',meter='Meter',border='Borders',route_parent='Parent Routing / Accent',route_send='Send Routing / Yellow',route_receive='Receive Routing / Red'}
M.colors={}
M.accent_color = defaults.accent
M.meter_color = defaults.meter
-- ReaperTips-style routing stripes.  Keep their meanings independent of the
-- colors so a theme can change the palette without changing the feedback.
M.routing_colors = {
  parent = defaults.accent,
  send = defaults.route_send,
  receive = defaults.route_receive,
  inactive = 0x666A6DFF,
}
local function copy(source) local out={} for k,v in pairs(source) do out[k]=v end return out end
local function blend(a,b,t)
  local function part(shift) return math.floor((((a>>shift)&255)*(1-t)+((b>>shift)&255)*t)+.5) end
  return (part(24)<<24)|(part(16)<<16)|(part(8)<<8)|255
end
local function luminance(c)
  local r,g,b=(c>>24)&255,(c>>16)&255,(c>>8)&255
  return r*.299+g*.587+b*.114
end
local function ensure_contrast(fg,bg,min_gap)
  if math.abs(luminance(fg)-luminance(bg))>=min_gap then return fg end
  local target=luminance(bg)>=128 and 0x101215FF or 0xF4F5F7FF
  for i=1,64 do
    local candidate=blend(fg,target,i/64)
    if math.abs(luminance(candidate)-luminance(bg))>=min_gap then return candidate end
  end
  return target
end
-- Derive text roles without changing the user's saved Normal Text color.
local dark_ink={heading=0xE8EAEDFF,value=0xDADDE1FF,label=0xB5BBC2FF,
  secondary=0x9299A2FF,rack=0xC5CAD0FF}
function M.send_ink(c)
  return ensure_contrast(blend(c.gold,c.frame,.09),c.frame,105)
end
function M.text_palette(c)
  if c.text==defaults.text and c.panel==defaults.panel and c.frame==defaults.frame then
    return dark_ink
  end
  local function tone(amount,gap)
    return ensure_contrast(blend(c.text,c.panel,amount),c.panel,gap)
  end
  return {heading=c.text,value=c.text,label=tone(.17,118),secondary=tone(.34,100),
    rack=ensure_contrast(blend(c.text,c.frame,.09),c.frame,112)}
end
-- Section titles share one readable accent treatment across custom themes.
function M.heading_colors()
  local c=M.colors
  local accent=c.accent or defaults.accent
  local background=blend(c.frame or defaults.frame,accent,.12)
  return ensure_contrast(accent,background,100),background,blend(background,accent,.16)
end
-- Selection is a tint and outline, keeping thumbnail art and labels readable.
-- Border colors are strokes, never hover fills: imported borders may be dark.
function M.tile_colors(selected,hovered)
  local c=M.colors
  local background=c.frame or defaults.frame
  local accent=c.accent or defaults.accent
  if selected or hovered then background=blend(background,accent,selected and .16 or .08) end
  return background,ensure_contrast(c.text or defaults.text,background,112),
    selected and accent or (c.border or defaults.border)
end
function M.slot_border()
  return blend(M.colors.frame or defaults.frame,M.colors.border or defaults.border,.35)
end
local function guard_light_palette(c)
  if not M.is_light then return false end
  local changed=false
  -- Native light themes can import mid-grey surfaces. Lift those surfaces
  -- while retaining their hue, so controls do not read as disabled blocks.
  for _,role in ipairs({{'window',224},{'panel',242},{'frame',218}}) do
    local key,minimum=role[1],role[2]
    if luminance(c[key])<minimum then
      local amount=(minimum-luminance(c[key]))/(255-luminance(c[key]))
      c[key]=blend(c[key],0xFFFFFFFF,amount);changed=true
    end
  end
  local function guard(key,min_gap)
    local adjusted=ensure_contrast(c[key],c.panel or c.window,min_gap)
    if adjusted~=c[key] then c[key]=adjusted;changed=true end
  end
  guard('text',112);guard('border',46)
  guard('accent',110);guard('gold',110);guard('meter',65)
  guard('route_parent',110);guard('route_send',110);guard('route_receive',110)
  -- Accents also appear on controls, whose backgrounds are darker than the panel.
  for _,key in ipairs({'accent','gold','route_parent','route_send','route_receive'}) do
    local adjusted=ensure_contrast(c[key],c.frame,100)
    if adjusted~=c[key] then c[key]=adjusted;changed=true end
  end
  return changed
end
local function chroma(c)
  local r,g,b=(c>>24)&255,(c>>16)&255,(c>>8)&255
  return math.max(r,g,b)-math.min(r,g,b)
end
local function native(key)
  if not (reaper.GetThemeColor and reaper.ColorFromNative) then return nil end
  local ok,n=pcall(reaper.GetThemeColor,key,0)
  if not ok or not n or n==-1 then return nil end
  local r,g,b=reaper.ColorFromNative(n&0xFFFFFF)
  if not r then return nil end
  return (r<<24)|(g<<16)|(b<<8)|255
end
local function save()
  persist.set_bool('custom_meter',M.custom_meter)
  for _,key in ipairs(keys) do persist.set('theme_'..key,M.colors[key]) end
  M.accent_color=M.colors.accent;M.meter_color=M.colors.meter
  M.routing_colors.parent=M.colors.route_parent
  M.routing_colors.send=M.colors.route_send
  M.routing_colors.receive=M.colors.route_receive
end
function M.import(mode)
  M.custom_meter=false
  local main=native('col_main_bg2') or defaults.window
  local r,g,b=(main>>24)&255,(main>>16)&255,(main>>8)&255
  local light=mode=='light' or (mode=='auto' and r*.299+g*.587+b*.114>=145)
  M.colors=copy(defaults)
  local c=M.colors
  c.window=light and blend(main,0xE3E5E8FF,.82) or blend(main,0x101215FF,.55)
  c.panel=light and blend(c.window,0xFFFFFFFF,.24) or blend(c.window,0x343A40FF,.22)
  M.is_light=light
  c.frame=light and blend(c.panel,0x000000FF,.12) or blend(c.panel,0xFFFFFFFF,.08)
  c.text=light and 0x202327FF or 0xE2E5E8FF
  c.gold=native('col_toolbar_text_on') or defaults.gold
  c.border=native('col_toolbar_frame') or defaults.border
  -- Routing stripes carry state, not decoration.  REAPER's timeline and
  -- toolbar colors are often near-grey, making an active stripe look off.
  c.route_send=defaults.route_send
  c.route_receive=defaults.route_receive
  M.suggestions={}
  local source={window={'col_main_bg','genlist_bg'},panel={'genlist_bg','col_tracklistbg'},frame={'col_toolbar_frame'},text={'genlist_fg','col_main_text'},accent={'col_toolbar_text_on','genlist_selbg'},gold={'col_toolbar_text_on','col_tl_bgsel2'},meter={'col_vubot','col_vumid','col_vutop'},border={'col_toolbar_frame','col_main_3dsh'},route_parent={'col_tl_bgsel2','genlist_selbg'},route_send={'col_toolbar_text_on','genlist_selbg'},route_receive={'genlist_selbg','col_toolbar_text_on'}}
  for key,list in pairs(source) do
    local choices={};for _,name in ipairs(list) do local color=native(name);if color then choices[#choices+1]={name=name,color=color} end end
    M.suggestions[key]=choices
  end
  local accent,meter=M.suggestions.accent[1],M.suggestions.meter[1]
  c.accent=accent and accent.color or defaults.accent
  c.route_parent=c.accent
  c.meter=meter and meter.color or 0x39865CFF
  guard_light_palette(c)
  save()
  persist.set('accent_palette_version',1)
  persist.set('routing_palette_version',2)
end
function M.reset(light)
  M.custom_meter=false
  M.colors=copy(defaults)
  if light then for key,value in pairs(light_defaults) do M.colors[key]=value end end
  M.is_light=not not light
  guard_light_palette(M.colors)
  M.suggestions={};save()
  persist.set('accent_palette_version',1)
  persist.set('routing_palette_version',2)
end
function M.reset_color(key)
  if defaults[key]==nil then return false end
  if key=='meter' then M.custom_meter=false end
  M.colors[key]=(M.is_light and light_defaults[key]) or defaults[key]
  if key=='accent' then M.colors.route_parent=M.colors.accent
  elseif key=='gold' then M.colors.route_send=M.colors.gold end
  guard_light_palette(M.colors)
  save()
  return true
end
local function load()
  if M.loaded then return end
  M.loaded=true
  M.custom_meter=persist.get_bool('custom_meter',false)
  local saved_scale=persist.get_num('gui_scale',100)
  if valid_scale(saved_scale) then M.gui_scale=saved_scale end
  M.set_typography(persist.get_num('font_size',12),persist.get('font_family','Default'))
  M.set_font_style(persist.get('font_style','Regular'))
  M.set_font_file(persist.get('font_file',''),persist.get_num('font_index',0),true)
  if persist.get('theme_window',nil)==nil then M.import('auto');return end
  for _,key in ipairs(keys) do M.colors[key]=persist.get_num('theme_'..key,defaults[key]) end
  M.is_light=luminance(M.colors.panel or M.colors.window or defaults.panel)>=145
  local changed=false
  if persist.get_num('accent_palette_version',0)<1 then
    M.colors.accent=blend(M.colors.accent,0xFFFFFFFF,.14)
    M.colors.route_parent=M.colors.accent
    persist.set('accent_palette_version',1)
    changed=true
  end
  local routing_version=persist.get_num('routing_palette_version',0)
  if routing_version<1 then
    for _,key in ipairs({'route_parent','route_send','route_receive'}) do
      if chroma(M.colors[key])<32 then M.colors[key]=defaults[key];changed=true end
    end
    routing_version=1
  end
  if routing_version<2 then
    M.colors.route_parent=M.colors.accent
    M.colors.route_send=defaults.route_send
    M.colors.route_receive=defaults.route_receive
    changed=true
    routing_version=2
  end
  if guard_light_palette(M.colors) then changed=true end
  persist.set('routing_palette_version',routing_version)
  if changed then save() end
  persist.set('accent_palette_version',1)
  M.accent_color=M.colors.accent;M.meter_color=M.colors.meter
  M.routing_colors.parent=M.colors.route_parent
  M.routing_colors.send=M.colors.route_send
  M.routing_colors.receive=M.colors.route_receive
end

local function browse_font_file()
  -- Open REAPER's modal file picker after the ImGui frame is finished.
  reaper.defer(function()
    local accepted,path
    if reaper.GetUserFileName then
      accepted,path=reaper.GetUserFileName(1,'Choose a font file',M.font_path,'Font files|*.ttf;*.otf;*.ttc;*.otc')
    else
      accepted,path=reaper.GetUserFileNameForRead(M.font_path,'Choose a font file','')
    end
    if accepted then M.set_font_file(path,path==M.font_path and M.font_index or 0) end
  end)
end

local font_query=''
local font_picker_open,font_search_active=false,false
local function draw_installed_font_picker(ctx,label)
  if not (reaper.ImGui_CreateFontFromFile and reaper.ImGui_BeginListBox) then return end
  if not reaper.ImGui_BeginCombo(ctx,'Font',label) then
    font_picker_open,font_search_active=false,false
    return
  end
  local opening=not font_picker_open
  font_picker_open=true
  if opening and reaper.ImGui_SetKeyboardFocusHere then reaper.ImGui_SetKeyboardFocusHere(ctx) end

  local scanning=font_catalog.step()
  -- ReaImGui only writes the edited buffer on Enter with EnterReturnsTrue.
  local edited,query=reaper.ImGui_InputText(ctx,'Search installed fonts',font_query)
  if edited then font_query=query end
  local was_active=font_search_active
  font_search_active=reaper.ImGui_IsItemActive and reaper.ImGui_IsItemActive(ctx) or false
  local entered=false
  if not opening and (was_active or font_search_active) and reaper.ImGui_IsKeyPressed then
    local enter,keypad=reaper.ImGui_Key_Enter,reaper.ImGui_Key_KeypadEnter
    entered=(enter and reaper.ImGui_IsKeyPressed(ctx,enter(),false))
      or (keypad and reaper.ImGui_IsKeyPressed(ctx,keypad(),false))
  end
  local results,exact=font_catalog.search(font_query)
  local selected=entered and exact or nil
  local show_default=font_query=='' or font_query:lower():match('^%s*default%s*$')
  local use_default=entered and show_default and font_query~=''
  local no_close=reaper.ImGui_SelectableFlags_NoAutoClosePopups and reaper.ImGui_SelectableFlags_NoAutoClosePopups() or 0
  if reaper.ImGui_BeginListBox(ctx,'##installed_fonts',-1,M.px(152)) then
    if (opening or edited) and reaper.ImGui_SetScrollY then reaper.ImGui_SetScrollY(ctx,0) end
    if show_default and reaper.ImGui_Selectable(ctx,'Default',M.font_path=='' and M.font_family=='Default',no_close) then
      use_default=true
    end
    for _,face in ipairs(results) do
      if reaper.ImGui_Selectable(ctx,face.label..'##installed_font_'..face.key,
          face.path==M.font_path and face.index==M.font_index,no_close) then
        selected=face
      end
    end
    if scanning then reaper.ImGui_TextDisabled(ctx,'Scanning installed fonts…')
    elseif #results==0 and not show_default then reaper.ImGui_TextDisabled(ctx,'No matching installed fonts.') end
    reaper.ImGui_EndListBox(ctx)
  end
  if reaper.ImGui_Button(ctx,'Refresh fonts') then font_catalog.refresh() end
  if use_default then
    M.set_font_file('')
    M.set_typography(M.font_sizes.body,'Default')
  end
  if use_default or (selected and M.set_font_file(selected.path,selected.index)) then
    font_query=''
    font_picker_open,font_search_active=false,false
    reaper.ImGui_CloseCurrentPopup(ctx)
  end
  reaper.ImGui_EndCombo(ctx)
end

local function current_variant()
  for _,variant in ipairs(M.font_variants or {}) do
    if variant.index==M.font_index then return variant end
  end
end

local wheel_controls=require('ReaSpect.widgets.controls')
local function draw_font_settings(ctx)
  local changed,size=reaper.ImGui_SliderInt(ctx,'Font size',M.font_sizes.body,10,16)
  if not changed then changed,size=wheel_controls.wheel(ctx,M.font_sizes.body,1,10,16,1) end
  if changed then M.set_typography(size) end
  local selected=current_variant()
  local filename=M.font_path:match('[^/\\]+$') or M.font_path
  local label=filename~='' and filename or M.font_family
  if selected then label=selected.family..' '..selected.style end
  draw_installed_font_picker(ctx,label)
  if M.font_path~='' then
    local variants=M.font_variants or {}
    selected=current_variant()
    if #variants>1 and reaper.ImGui_BeginCombo(ctx,'Font variant',selected and selected.label or 'Default') then
      for _,variant in ipairs(variants) do
        if reaper.ImGui_Selectable(ctx,variant.label..'##font_variant_'..variant.index,variant==selected) then
          choose_variant(variant.index)
        end
      end
      reaper.ImGui_EndCombo(ctx)
    elseif #variants>1 then
      local ids={}
      for _,variant in ipairs(variants) do ids[#ids+1]=variant.index end
      local moved,id=wheel_controls.choice(ctx,M.font_index,ids)
      if moved then choose_variant(id) end
    end
  elseif M.font_family~='Default' and reaper.ImGui_BeginCombo(ctx,'Font style',M.font_style) then
    for _,style in ipairs(font_styles) do
      if reaper.ImGui_Selectable(ctx,style,style==M.font_style) then M.set_font_style(style) end
    end
    reaper.ImGui_EndCombo(ctx)
  elseif M.font_family~='Default' then
    local moved,style=wheel_controls.choice(ctx,M.font_style,font_styles)
    if moved then M.set_font_style(style) end
  end
  if reaper.ImGui_CreateFontFromFile and reaper.defer and (reaper.GetUserFileName or reaper.GetUserFileNameForRead) then
    if reaper.ImGui_Button(ctx,'Browse font file…') then browse_font_file() end
    reaper.ImGui_SameLine(ctx)
  end
  if reaper.ImGui_Button(ctx,'Reset text') then
    M.set_font_file('')
    M.set_font_style('Regular')
    M.set_typography(12,'Default')
  end
  local entry=font_cache[ctx]
  local unavailable=entry and entry.revision==font_revision and entry.error
  if M.font_notice or unavailable then
    reaper.ImGui_TextWrapped(ctx,M.font_notice or unavailable)
  end
end

local function draw_appearance(ctx)
  if reaper.ImGui_BeginCombo(ctx,'GUI scale',M.gui_scale..'%') then
    for choice=min_scale,max_scale,scale_step do
      if reaper.ImGui_Selectable(ctx,choice..'%',choice==M.gui_scale) then M.set_gui_scale(choice) end
      if choice==M.gui_scale and reaper.ImGui_SetItemDefaultFocus then reaper.ImGui_SetItemDefaultFocus(ctx) end
    end
    reaper.ImGui_EndCombo(ctx)
  else
    local moved,scale=wheel_controls.wheel(ctx,M.gui_scale,scale_step,min_scale,max_scale,scale_step)
    if moved then M.set_gui_scale(scale) end
  end
  reaper.ImGui_Separator(ctx)
  local mixer_selection=mixer_art.selection()
  local mixer_label='Follow REAPER theme'
  for _,preset in ipairs(mixer_art.presets) do
    if mixer_selection==preset.id then mixer_label=preset.label end
  end
  if reaper.ImGui_BeginCombo(ctx,'Mixer theme',mixer_label) then
    if reaper.ImGui_Selectable(ctx,'Follow REAPER theme',mixer_selection=='auto') then mixer_art.set_selection('auto') end
    for _,preset in ipairs(mixer_art.presets) do
      if reaper.ImGui_Selectable(ctx,preset.label,mixer_selection==preset.id) then mixer_art.set_selection(preset.id) end
    end
    reaper.ImGui_EndCombo(ctx)
  else
    local ids={'auto'}
    for _,preset in ipairs(mixer_art.presets) do ids[#ids+1]=preset.id end
    local moved,id=wheel_controls.choice(ctx,mixer_selection,ids)
    if moved then mixer_art.set_selection(id) end
  end
  if mixer_selection=='auto' then
    reaper.ImGui_TextDisabled(ctx,'Following REAPER · '..mixer_art.active_label())
  else
    reaper.ImGui_TextDisabled(ctx,'Pinned · '..mixer_label)
  end
  reaper.ImGui_Separator(ctx)
  reaper.ImGui_Text(ctx,'Inspector palette')
  reaper.ImGui_TextWrapped(ctx,'Import colors from the current REAPER theme. This changes the preview only.')
  if reaper.ImGui_Button(ctx,'Auto Detect') then M.import('auto') end
  reaper.ImGui_SameLine(ctx);if reaper.ImGui_Button(ctx,'Import Dark') then M.import('dark') end
  reaper.ImGui_SameLine(ctx);if reaper.ImGui_Button(ctx,'Import Light') then M.import('light') end
  reaper.ImGui_Separator(ctx)
  if reaper.ImGui_Button(ctx,'Reset Dark') then M.reset(false) end
  reaper.ImGui_SameLine(ctx);if reaper.ImGui_Button(ctx,'Reset Light') then M.reset(true) end
  if not reaper.ImGui_CollapsingHeader(ctx,'Customize individual colors') then return end
  reaper.ImGui_SetCursorPosX(ctx,M.px(215));reaper.ImGui_TextDisabled(ctx,'Active')
  reaper.ImGui_SameLine(ctx,M.px(290));reaper.ImGui_TextDisabled(ctx,'Alternates')
  local flags=(reaper.ImGui_ColorEditFlags_NoAlpha and reaper.ImGui_ColorEditFlags_NoAlpha() or 0)
    |(reaper.ImGui_ColorEditFlags_NoInputs and reaper.ImGui_ColorEditFlags_NoInputs() or 0)
    |(reaper.ImGui_ColorEditFlags_NoOptions and reaper.ImGui_ColorEditFlags_NoOptions() or 0)
  for _,key in ipairs(keys) do
    reaper.ImGui_Text(ctx,labels[key]);reaper.ImGui_SameLine(ctx,M.px(215))
    if reaper.ImGui_SetNextItemWidth then reaper.ImGui_SetNextItemWidth(ctx,M.px(22)) end
    local swatch=M.colors[key]
    if key=='meter' and not M.custom_meter then swatch=mixer_art.accent(swatch) end
    local changed,value=reaper.ImGui_ColorEdit4(ctx,'##theme_'..key,swatch>>8,flags)
    local reset=reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_IsItemClicked(ctx,1)
    if reset then M.reset_color(key)
    elseif changed then
      M.colors[key]=(value<<8)|255
      if key=='meter' then M.custom_meter=true end
      if key=='accent' then M.colors.route_parent=M.colors.accent
      elseif key=='gold' then M.colors.route_send=M.colors.gold end
      if key=='window' or key=='panel' then M.is_light=luminance(M.colors.panel or M.colors.window or defaults.panel)>=145 end
      guard_light_palette(M.colors)
      save()
    end
    if reaper.ImGui_IsItemHovered(ctx) then
      reaper.ImGui_SetTooltip(ctx,key=='meter' and 'Mixer and master meters. Right-click to restore automatic colors.'
        or 'Right-click: reset this color to the current light/dark preset')
    end
    for i,choice in ipairs((M.suggestions or {})[key] or {}) do
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_ColorButton(ctx,'##choice_'..key..i,choice.color>>8,flags,M.px(18),M.px(18)) then
        M.colors[key]=choice.color
        if key=='meter' then M.custom_meter=true end
        if key=='accent' then M.colors.route_parent=M.colors.accent
        elseif key=='gold' then M.colors.route_send=M.colors.gold end
        if key=='window' or key=='panel' then M.is_light=luminance(M.colors.panel or M.colors.window or defaults.panel)>=145 end
        guard_light_palette(M.colors)
        save()
      end
      if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx,choice.name) end
    end
  end
  reaper.ImGui_Separator(ctx)
end

local requested
function M.open_appearance(tab)
  M.editor_open=true
  requested=tab or 'Appearance'
end

local function draw_editor_contents(ctx,draw_track_colors,draw_layout)
  if not reaper.ImGui_BeginTabBar then
    if draw_layout then draw_layout(ctx) end
    draw_appearance(ctx)
    draw_font_settings(ctx)
    if draw_track_colors then draw_track_colors(ctx) end
    return
  end
  if not reaper.ImGui_BeginTabBar(ctx,'##settings_tabs') then return end
  local function tab(label,draw)
    if not draw then return end
    local flags=requested==label and reaper.ImGui_TabItemFlags_SetSelected and reaper.ImGui_TabItemFlags_SetSelected() or 0
    if reaper.ImGui_BeginTabItem(ctx,label,nil,flags) then
      local ok,err=pcall(draw,ctx)
      reaper.ImGui_EndTabItem(ctx)
      if not ok then reaper.ImGui_EndTabBar(ctx);error(err) end
    end
  end
  tab('Layout',draw_layout)
  tab('Appearance',draw_appearance)
  tab('Text',draw_font_settings)
  tab('Track colors',draw_track_colors)
  requested=nil
  reaper.ImGui_EndTabBar(ctx)
end

function M.draw_editor(ctx,draw_track_colors,draw_layout)
  if not M.editor_open then return end
  load()
  if reaper.ImGui_SetNextWindowSize and reaper.ImGui_Cond_FirstUseEver then reaper.ImGui_SetNextWindowSize(ctx,M.px(520),M.px(480),reaper.ImGui_Cond_FirstUseEver()) end
  local visible,open=reaper.ImGui_Begin(ctx,'ReaSpect2 / Settings###ReaSpect2PreviewSettings',true,wheel_controls.scroll_flags())
  M.editor_open=open
  if not visible then return end
  local ok,err=pcall(draw_editor_contents,ctx,draw_track_colors,draw_layout)
  if ok then wheel_controls.scroll_end(ctx) end
  reaper.ImGui_End(ctx)
  if not ok then
    M.editor_open=false
    if reaper.ShowConsoleMsg then reaper.ShowConsoleMsg('ReaSpect2 settings: '..tostring(err)..'\n') end
  end
end
function M.apply(ctx)
  load()
  frame_scale=M.gui_scale/100
  M.font_pushed=false
  if reaper.ImGui_PushFont and reaper.ImGui_PopFont then
    local entry=selected_font(ctx)
    local size=math.floor(M.px(M.font_sizes.body)+.5)
    if entry.font and not pcall(reaper.ImGui_PushFont,ctx,entry.font,size) then
      release_font(ctx,entry)
      entry.error='Font unavailable. Using Default.'
    end
    if not entry.font then reaper.ImGui_PushFont(ctx,nil,size) end
    M.font_pushed=true
  end
  local push = reaper.ImGui_PushStyleColor
  if not push then M.count=0; return end
  local function C(name) local f=reaper['ImGui_Col_'..name]; return f and f() end
  if not C('WindowBg') then M.count=0; return end
  local c=M.colors
  M.ink=M.text_palette(c)
  push(ctx,C('WindowBg'),c.window);push(ctx,C('ChildBg'),c.panel);push(ctx,C('FrameBg'),c.frame)
  push(ctx,C('FrameBgHovered'),blend(c.frame,c.text,.12));push(ctx,C('FrameBgActive'),blend(c.frame,c.text,.20));push(ctx,C('Button'),c.frame)
  push(ctx,C('ButtonHovered'),blend(c.frame,c.text,.16));push(ctx,C('ButtonActive'),blend(c.frame,c.accent,.30));push(ctx,C('Header'),c.frame)
  push(ctx,C('HeaderHovered'),blend(c.frame,c.text,.16));push(ctx,C('Separator'),c.border);push(ctx,C('Border'),c.border);push(ctx,C('Text'),M.ink.value)
  push(ctx,C('TextDisabled'),M.is_light and blend(c.text,c.panel,.36) or blend(c.text,c.window,.32))
  M.count=14
  -- ImGui's default dark palette otherwise leaks through custom light themes.
  local extra={PopupBg=c.panel,HeaderActive=blend(c.frame,c.accent,.22),
    CheckMark=c.accent,SliderGrab=c.accent,SliderGrabActive=c.accent,
    ScrollbarBg=c.window,ScrollbarGrab=c.border,
    ScrollbarGrabHovered=blend(c.border,c.text,.18),ScrollbarGrabActive=blend(c.border,c.text,.30),
    TextSelectedBg=blend(c.panel,c.accent,.25),SeparatorHovered=c.accent,SeparatorActive=c.accent}
  for name,value in pairs(extra) do
    local id=C(name)
    if id then push(ctx,id,value);M.count=M.count+1 end
  end
  M.vars=0
  if reaper.ImGui_PushStyleVar then
    if frame_scale~=1 then
      local padding=reaper.ImGui_StyleVar_WindowPadding
      if padding then reaper.ImGui_PushStyleVar(ctx,padding(),M.px(8),M.px(8)); M.vars=M.vars+1 end
    end
    local sv=reaper.ImGui_StyleVar_ScrollbarSize
    if sv then reaper.ImGui_PushStyleVar(ctx,sv(),M.px(5)); M.vars=M.vars+1 end
    local fp=reaper.ImGui_StyleVar_FramePadding
    if fp then reaper.ImGui_PushStyleVar(ctx,fp(),M.px(3),M.px(2)); M.vars=M.vars+1 end
    local fb=reaper.ImGui_StyleVar_FrameBorderSize
    if M.is_light and fb then reaper.ImGui_PushStyleVar(ctx,fb(),M.px(1));M.vars=M.vars+1 end
    local fr=reaper.ImGui_StyleVar_FrameRounding
    if fr then reaper.ImGui_PushStyleVar(ctx,fr(),M.px(4));M.vars=M.vars+1 end
    local spacing=reaper.ImGui_StyleVar_ItemSpacing
    if spacing then reaper.ImGui_PushStyleVar(ctx,spacing(),M.px(4),M.px(2));M.vars=M.vars+1 end
  end
end
function M.pop(ctx)
  if reaper.ImGui_PopStyleVar and (M.vars or 0)>0 then reaper.ImGui_PopStyleVar(ctx,M.vars) end
  if reaper.ImGui_PopStyleColor and (M.count or 0)>0 then reaper.ImGui_PopStyleColor(ctx, M.count) end
  if M.font_pushed then reaper.ImGui_PopFont(ctx);M.font_pushed=false end
  M.count=0; M.vars=0
end
return M
