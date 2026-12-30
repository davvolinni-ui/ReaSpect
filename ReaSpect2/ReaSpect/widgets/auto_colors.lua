local auto=require('ReaSpect.core.auto_colors')
local undo=require('ReaSpect.core.undo')
local controls=require('ReaSpect.widgets.controls')
local color_widget=require('ReaSpect.widgets.color')
local M={}
local draft,draft_project,error_text
local window_open,editor_section=false,'roles'
local window_project,project_changed
local results_open=false
local results_cache
function M.preview_sample(rows,limit)
  local selected,used,groups={},{},{}
  local function add(i)
    if #selected>=limit or used[i] then return end
    selected[#selected+1]=rows[i];used[i]=true;groups[rows[i].group or rows[i].reason]=true
  end
  -- Prefer changes across families, then include unchanged/protected context.
  for i,row in ipairs(rows) do if row.changed and not groups[row.group or row.reason] then add(i) end end
  for i,row in ipairs(rows) do if not groups[row.group or row.reason] then add(i) end end
  for i,row in ipairs(rows) do if row.changed then add(i) end end
  for i in ipairs(rows) do add(i) end
  return selected
end
local function edit(label,fn,wheel)
  undo.wheel_source(wheel==true)
  undo.edit(label,fn)
end
local function item(ctx,label,selected,fn)
  if reaper.ImGui_MenuItem(ctx,label,nil,selected) then edit('Auto track colors: '..label,fn) end
end
local function set(ctx,label,key,value,selected)
  item(ctx,label,selected,function() auto.set_config(key,value) end)
end
local child_rules={{'Gradient','group_gradient'},{'Match folder color','uniform'},
  {'Names, then gradient','named_gradient'},{'Use own colors','independent'}}
local function rule_label(rule,priority)
  if rule=='default_gradient' then return 'Gradient' end
  if rule=='gradient' then return priority=='smart' and 'Group related roles' or 'Gradient' end
  if rule=='inherit' then return 'Match folder color' end
  for _,choice in ipairs(child_rules) do if choice[2]==rule then return choice[1] end end
  return 'Automatic'
end
local function folder_options(ctx,rule,apply)
  for _,choice in ipairs({{'Automatic','independent'},{'Match folder','uniform'},{'Shades of folder','shades'}}) do
    item(ctx,choice[1],rule==choice[2],function() apply(choice[2]) end)
  end
end
local function folder_scope(ctx,folders)
  local include=auto.track_get(folders[1],'children_scope')=='all'
  local mixed=false
  for _,folder in ipairs(folders) do if (auto.track_get(folder,'children_scope')=='all')~=include then mixed=true end end
  if mixed then reaper.ImGui_TextDisabled(ctx,'Include subfolders: Mixed') end
  local changed,value=reaper.ImGui_Checkbox(ctx,'Include subfolders',not mixed and include)
  local moved,next_value=controls.toggle(ctx,mixed and '__MIXED__' or include)
  if moved then value=next_value end
  if changed or moved then edit('Set folder color scope',function() auto.set_children_scope(folders,value) end,moved) end
end
local function swatches(ctx,colors,show_all,id)
  local prefix='##auto_preview'..(id or '')
  for i=1,(show_all and #colors or math.min(#colors,16)) do
    if i>1 and (i-1)%16~=0 then reaper.ImGui_SameLine(ctx) end
    reaper.ImGui_ColorButton(ctx,prefix..i,(colors[i]<<8)|255,reaper.ImGui_ColorEditFlags_NoTooltip(),12,12)
  end
end
local function palette_combo(ctx,id,current,on_pick,options)
  local presets=options.presets or auto.presets
  local names={}
  for _,p in ipairs(presets) do names[#names+1]=p.name end
  names[#names+1]=options.extra
  local flags=reaper.ImGui_ComboFlags_HeightLarge and reaper.ImGui_ComboFlags_HeightLarge() or 0
  if reaper.ImGui_BeginCombo(ctx,id,options.preview or current,flags) then
    -- A bounded list owns its wheel and cannot forward scrolling to a menu
    -- or inspector beneath it, including when the list reaches either end.
    local height=reaper.ImGui_GetTextLineHeightWithSpacing(ctx)*10
    if reaper.ImGui_BeginChild(ctx,'##palette_choices',-1,height,0,controls.scroll_flags()) then
      for i,name in ipairs(names) do
        if reaper.ImGui_Selectable(ctx,name,name==current) then on_pick(name,false) end
        if name==current then reaper.ImGui_SetItemDefaultFocus(ctx) end
        local preset=presets[i]
        if preset and reaper.ImGui_IsItemHovered(ctx) then
          local colors=options.swatches and options.swatches(preset) or preset.colors
            if colors and controls.show_tooltips~=false then
            reaper.ImGui_BeginTooltip(ctx);swatches(ctx,colors);reaper.ImGui_EndTooltip(ctx)
          end
        end
      end
      controls.popup_scroll_end(ctx)
      reaper.ImGui_EndChild(ctx)
    end
    controls.capture_popup_wheel(ctx)
    reaper.ImGui_EndCombo(ctx)
  else
    local changed,name=controls.choice(ctx,current,names)
    if changed then
      if reaper.ImGui_SetWindowFocus then reaper.ImGui_SetWindowFocus(ctx) end
      on_pick(name,true)
    end
  end
end
local function serialize(colors)
  local hex={}
  for i,rgb in ipairs(colors) do hex[i]=string.format('%06X',rgb) end
  return table.concat(hex,' ')
end
local function seed(colors,source)
  draft={colors={},selected=1,hex=serialize(colors),source=source}
  for i,rgb in ipairs(colors) do draft.colors[i]=rgb end
  error_text=nil
end
local function action(ctx,label,enabled,fn)
  reaper.ImGui_BeginDisabled(ctx,not enabled)
  if reaper.ImGui_Button(ctx,label) and enabled then fn();draft.hex=serialize(draft.colors) end
  reaper.ImGui_EndDisabled(ctx)
end
local function custom_editor(ctx,config)
  local proj=reaper.EnumProjects(-1,'')
  if draft_project~=proj or not draft then draft_project=proj;seed(auto.base_palette(config),config.palette=='Custom' and 'Saved custom palette' or config.palette) end
  palette_combo(ctx,'Start from preset',draft.source,function(name)
    if name=='Saved custom palette' then
      seed(auto.parse_custom(config.custom) or auto.presets[1].colors,name)
    else
      for _,p in ipairs(auto.presets) do if p.name==name then seed(p.colors,name);break end end
    end
  end,{extra='Saved custom palette',preview='Choose a palette to copy'})
  reaper.ImGui_Text(ctx,'Click a color to edit. Changes apply only when saved.')
  for i,rgb in ipairs(draft.colors) do
    if i>1 and (i-1)%8~=0 then reaper.ImGui_SameLine(ctx) end
    if reaper.ImGui_ColorButton(ctx,'##custom_swatch'..i,(rgb<<8)|255,0,26,26) then
      draft.selected=i
      reaper.ImGui_OpenPopup(ctx,'##custom_color_picker')
    end
    if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx,'Color '..i..' · #'..string.format('%06X',rgb)) end
  end
  if reaper.ImGui_BeginPopup(ctx,'##custom_color_picker') then
    reaper.ImGui_Text(ctx,'Color '..draft.selected)
    local changed,rgb=reaper.ImGui_ColorPicker3(ctx,'##custom_picker',draft.colors[draft.selected])
    if changed then draft.colors[draft.selected]=rgb&0xFFFFFF;draft.hex=serialize(draft.colors) end
    reaper.ImGui_EndPopup(ctx)
  end
  reaper.ImGui_Text(ctx,'Selected color '..draft.selected..' of '..#draft.colors)
  local changed,rgb=reaper.ImGui_ColorEdit3(ctx,'Selected color',draft.colors[draft.selected])
  if changed then draft.colors[draft.selected]=rgb&0xFFFFFF;draft.hex=serialize(draft.colors) end
  action(ctx,'Move left',draft.selected>1,function()
    local i=draft.selected;draft.colors[i-1],draft.colors[i]=draft.colors[i],draft.colors[i-1];draft.selected=i-1
  end)
  reaper.ImGui_SameLine(ctx)
  action(ctx,'Move right',draft.selected<#draft.colors,function()
    local i=draft.selected;draft.colors[i+1],draft.colors[i]=draft.colors[i],draft.colors[i+1];draft.selected=i+1
  end)
  reaper.ImGui_SameLine(ctx)
  action(ctx,'Remove',#draft.colors>2,function()
    table.remove(draft.colors,draft.selected);draft.selected=math.min(draft.selected,#draft.colors)
  end)
  reaper.ImGui_SameLine(ctx)
  action(ctx,'Add color',#draft.colors<64,function()
    table.insert(draft.colors,draft.selected+1,draft.colors[draft.selected]);draft.selected=draft.selected+1
  end)
  if reaper.ImGui_BeginMenu(ctx,'Hex / paste palette...') then
    reaper.ImGui_Text(ctx,'2–64 RGB hex colors, separated by spaces or commas')
    reaper.ImGui_SetNextItemWidth(ctx,340)
    local hex_changed,value=reaper.ImGui_InputText(ctx,'##custom_auto_palette',draft.hex)
    if hex_changed then draft.hex=value;error_text=nil end
    if reaper.ImGui_Button(ctx,'Import into preview') then
      local colors,message=auto.parse_custom(draft.hex)
      if colors then seed(colors) else error_text=message end
    end
    if error_text then reaper.ImGui_TextWrapped(ctx,error_text) end
    controls.capture_popup_wheel(ctx)
    reaper.ImGui_EndMenu(ctx)
  end
  reaper.ImGui_Separator(ctx)
  if reaper.ImGui_Button(ctx,'Save and use custom palette') then
    local hex=serialize(draft.colors)
    edit('Set custom track palette',function() auto.set_custom(hex) end)
  end
  reaper.ImGui_SameLine(ctx)
  if reaper.ImGui_Button(ctx,'Discard edits') then seed(auto.base_palette(config)) end
  controls.capture_popup_wheel(ctx)
end
M.draw_editor=custom_editor
local approval_project,replace_existing,replace_manual,use_project_style
local approval_rows
local function apply_preview(ctx)
  local proj=reaper.EnumProjects(-1,'')
  local config=auto.config()
  if approval_project~=proj then
    approval_project=proj
    replace_existing=require('ReaSpect.core.persistence').get('auto_colors_replace_existing','1')=='1'
    replace_manual=false
    use_project_style=true
    approval_rows=nil
  end
  local style
  if config.style~='project' then
    local changed,value=reaper.ImGui_Checkbox(ctx,'Switch to Project palette rules',use_project_style)
    if changed then use_project_style=value end
    if use_project_style then style='project' end
  end
  reaper.ImGui_TextDisabled(ctx,(style or config.style)=='project' and 'Previewing Project palette rules' or 'Previewing the project’s current color rules')
  local changed,value=reaper.ImGui_Checkbox(ctx,'Recolor imported track colors',replace_existing)
  if changed then replace_existing=value end
  changed,value=reaper.ImGui_Checkbox(ctx,'Replace manual track colors',replace_manual)
  if changed then replace_manual=value end
  if replace_manual then reaper.ImGui_TextWrapped(ctx,'Tracks with manual colors will follow Auto Color. Use REAPER Undo to restore their colors.') end
  reaper.ImGui_TextWrapped(ctx,'Applies the current project rules and clears local track and folder color rules.')
  local revision=reaper.GetProjectStateChangeCount and reaper.GetProjectStateChangeCount(proj)
  local key=table.concat({tostring(proj),tostring(revision),tostring(style),tostring(replace_existing),tostring(replace_manual)},'|')
  if not approval_rows or approval_rows.key~=key then
    approval_rows={key=key,rows=auto.preview(auto.smart_config(style),replace_existing,replace_manual,true)}
  end
  local rows=approval_rows.rows
  local color=require('ReaSpect.widgets.color')
  local colors,icons=0,0
  for _,row in ipairs(rows) do if row.changed then colors=colors+1 end;if row.icon_changed then icons=icons+1 end end
  reaper.ImGui_Text(ctx,colors..' color changes · '..icons..' icon changes')
  if reaper.ImGui_BeginChild(ctx,'##approval_preview',450,240,0,controls.scroll_flags()) then
    for i,row in ipairs(rows) do
      reaper.ImGui_ColorButton(ctx,'##approval_color'..i,color.native_to_rgba(row.color),reaper.ImGui_ColorEditFlags_NoTooltip(),12,12)
      reaper.ImGui_SameLine(ctx)
      require('ReaSpect.widgets.icon_browser').preview_icon(ctx,row.icon,18)
      reaper.ImGui_SameLine(ctx)
      reaper.ImGui_Text(ctx,(row.name~='' and row.name or ('Track '..i))..' · '..row.reason)
    end
    controls.popup_scroll_end(ctx);reaper.ImGui_EndChild(ctx)
  end
  if reaper.ImGui_Button(ctx,'Apply to this project') then
    edit('Apply automatic track colors',function() auto.apply_project(replace_existing,replace_manual,style,true) end)
    M.close_editor()
  end
  controls.capture_popup_wheel(ctx)
end
local function legacy_role_swatches(preset)
  local colors={}
  for _,group in ipairs({'Drums','Bass','Guitars','Keys','Orchestral','Vocals','Utility'}) do colors[#colors+1]=preset.colors[group] end
  return colors
end
local function role_palette(ctx,config)
  local current=auto.role_palettes.find(config.role_palette)
  palette_combo(ctx,'Role palette',current and current.name or 'Saved palette',function(name,wheel)
    for _,preset in ipairs(auto.role_palettes.presets) do
      if preset.name==name then
        edit('Choose role palette',function() auto.set_config('role_palette',preset.id) end,wheel)
        return
      end
    end
  end,{presets=auto.role_palettes.presets,swatches=legacy_role_swatches})
  return current
end
local match_track_palette='Match track palette'
local project_role_presets={{name=match_track_palette}}
for _,preset in ipairs(auto.presets) do project_role_presets[#project_role_presets+1]=preset end
local function project_role_palette(ctx,config)
  local current=config.project_role_palette or ''
  palette_combo(ctx,'Role palette',current~='' and current or match_track_palette,function(name,wheel)
    edit('Choose role palette',function() auto.set_config('project_role_palette',name==match_track_palette and '' or name) end,wheel)
    config=auto.config()
  end,{presets=project_role_presets,swatches=function(preset) return preset.project_role_swatches end})
  swatches(ctx,auto.project_role_swatches(config),false,'roles')
end
local function palettes(ctx,config)
  if config.style=='project' then project_role_palette(ctx,config) end
  palette_combo(ctx,'Swatch palette',config.palette,function(name,wheel)
    edit('Choose track palette',function()
      auto.set_config('palette',name);auto.set_config('unmatched','separate')
    end,wheel)
  end,{extra='Custom'})
  swatches(ctx,auto.base_palette(config),config.style=='project')
  if reaper.ImGui_Button(ctx,'Edit custom palette...') then M.open_editor('palette') end
  if config.style=='project' and reaper.ImGui_TreeNode(ctx,'Families, keywords and icons##project_palette_roles') then
    require('ReaSpect.widgets.track_roles').draw(ctx)
    reaper.ImGui_TreePop(ctx)
  end
end
local function type_menu(ctx,targets,is_folder)
  if not reaper.ImGui_BeginMenu(ctx,'Track type') then return end
  local current=auto.track_get(targets[1],'color_type')
  for _,target in ipairs(targets) do if auto.track_get(target,'color_type')~=current then current=nil;break end end
  local choices={{'Detect from name',''},{is_folder and 'Ordinary folder' or 'Ordinary track','normal'},{'Bus','bus'},{'FX channel','fx'}}
  for _,choice in ipairs(choices) do
    item(ctx,choice[1],current==choice[2],function() auto.set_color_type(targets,choice[2]) end)
  end
  reaper.ImGui_EndMenu(ctx)
end

local function draw_folder_options(ctx,config,folders)
  local folder=folders[1]
  local rule=auto.track_get(folder,'children')
  for _,target in ipairs(folders) do if auto.track_get(target,'children')~=rule then rule=nil;break end end
  if #folders==1 then
    reaper.ImGui_TextDisabled(ctx,(auto.is_bus(folder) and 'Bus folder' or 'Folder')..' · '..rule_label(auto.folder_rule(folder,config)))
  elseif rule==nil then reaper.ImGui_TextDisabled(ctx,'Mixed folder rules') end
  local function apply(value) auto.set_children_for_folders(folders,value,false) end
  item(ctx,'Use project setting',rule=='',function() apply('') end)
  for _,choice in ipairs(child_rules) do
    item(ctx,choice[1],rule==choice[2],function() apply(choice[2]) end)
  end
  if rule~='group_gradient' and auto.track_get(folder,'children_color')~='' then
    item(ctx,'Restore saved gradient',false,function() apply('group_gradient') end)
  end
  if reaper.ImGui_BeginMenu(ctx,'Folder header color') then
    color_widget.picker(ctx,reaper.GetTrackColor(folder),function(c)
      edit('Set folder header color',function() auto.set_manual_colors(folders,c) end)
    end,auto.palette(config))
    item(ctx,'Follow automatic header color',false,function() auto.set_modes(folders,'') end)
    reaper.ImGui_EndMenu(ctx)
  end
  if reaper.ImGui_BeginMenu(ctx,'Gradient color') then
    local base=auto.gradient_base(folder,config)
    local native=color_widget.rgb_to_native((base>>16)&255,(base>>8)&255,base&255)
    color_widget.picker(ctx,native,function(c)
      edit('Set folder gradient color',function() auto.set_gradient_color(folders,color_widget.native_to_rgba(c)>>8) end)
    end,auto.palette(config))
    item(ctx,'Use automatic gradient color',false,function() auto.set_gradient_color(folders,nil) end)
    reaper.ImGui_EndMenu(ctx)
  end
  item(ctx,'Apply gradient to children',false,function() auto.set_children_for_folders(folders,'group_gradient',true) end)
  if reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_SetTooltip then
    reaper.ImGui_SetTooltip(ctx,'Includes children with custom colors. Use REAPER Undo to restore them.')
  end
  folder_scope(ctx,folders)
  type_menu(ctx,folders,true)
end

local function folder_menu(ctx,config,targets)
  local folders={}
  for _,target in ipairs(targets or {}) do
    if reaper.GetMediaTrackInfo_Value(target,'I_FOLDERDEPTH')>0 then folders[#folders+1]=target end
  end
  if #folders>0 and reaper.ImGui_BeginMenu(ctx,'Folder children') then
    draw_folder_options(ctx,config,folders)
    reaper.ImGui_EndMenu(ctx)
  end
end

local wheel_rules={''}
for _,choice in ipairs(child_rules) do wheel_rules[#wheel_rules+1]=choice[2] end
function M.parent_options(ctx,track)
  draw_folder_options(ctx,auto.config(),{track})
end

function M.folder_control(ctx,track,w,h)
  local config=auto.config()
  local x,y=reaper.ImGui_GetCursorScreenPos(ctx)
  local popup='##folder_colors_'..tostring(track)
  if reaper.ImGui_InvisibleButton(ctx,'##folder_icon_'..tostring(track),w,h) then
    if (reaper.ImGui_GetKeyMods(ctx)&reaper.ImGui_Mod_Shift())~=0 then
      local include=auto.track_get(track,'children_scope')~='all'
      edit('Change folder color scope',function() auto.set_children_scope({track},include) end)
    else
      local kind=auto.is_bus(track) and 'normal' or 'bus'
      edit('Change folder type',function() auto.set_color_type({track},kind) end)
    end
  end
  local hovered=reaper.ImGui_IsItemHovered(ctx)
  local rule=auto.track_get(track,'children')
  local include=auto.track_get(track,'children_scope')=='all'
  local wheel=controls.wheel_delta(ctx)
  local next_rule=rule
  if controls.right_click(ctx) then reaper.ImGui_OpenPopup(ctx,popup)
  elseif wheel~=0 then
    local index=1
    for i,value in ipairs(wheel_rules) do if value==rule then index=i;break end end
    next_rule=wheel_rules[(index-1+(wheel>0 and 1 or -1))%#wheel_rules+1]
  end
  if next_rule~=rule then
    edit('Change folder child colors',function() auto.set_children_for_folders({track},next_rule,false) end,wheel~=0)
  end
  if hovered then
    local label=rule_label(auto.folder_rule(track,config))
    local title=auto.is_bus(track) and 'Bus folder' or 'Folder'
    local source=next_rule=='' and ' · Project default' or ''
    local saved=auto.track_get(track,'children_color')~='' and '\nCustom gradient base saved' or ''
    reaper.ImGui_SetTooltip(ctx,controls.hint(title..' · '..label..source..'\n'..(include and 'Includes subfolders' or 'Direct children')..saved
      ..'\nClick to toggle Folder/Bus · Shift-click to include subfolders\nWheel to change rule · Right-click for options'))
  end
  local dl=reaper.ImGui_GetWindowDrawList(ctx)
  local hardware=require('ReaSpect.widgets.hardware')
  hardware.face(ctx,dl,x,y,w,h,false,hovered,reaper.ImGui_IsItemActive(ctx))
  local tint=hovered and 0xFFFFFFFF or include and hardware.accent() or 0xCED3DAFF
  x,y,w,h=x+w*.09,y+h*.065,w*.82,h*.82
  if auto.is_bus(track) then
    for _,position in ipairs({0.24,0.48,0.72}) do
      reaper.ImGui_DrawList_AddRectFilled(dl,x+w*position,y+h*0.26,x+w*(position+0.08),y+h*0.82,tint,1)
      local cap=position==0.48 and 0.55 or 0.39
      reaper.ImGui_DrawList_AddRectFilled(dl,x+w*(position-0.06),y+h*cap,x+w*(position+0.14),y+h*(cap+0.13),tint,1)
    end
  else
    reaper.ImGui_DrawList_AddRectFilled(dl,x+w*0.13,y+h*0.24,x+w*0.45,y+h*0.43,tint,1)
    reaper.ImGui_DrawList_AddRectFilled(dl,x+w*0.13,y+h*0.36,x+w*0.87,y+h*0.82,tint,2)
  end
  if reaper.ImGui_BeginPopup(ctx,popup) then
    if reaper.ImGui_MenuItem(ctx,'Track color settings…') then require('ReaSpect.core.theme').open_appearance('Track colors') end
    draw_folder_options(ctx,config,{track})
    controls.capture_popup_wheel(ctx)
    reaper.ImGui_EndPopup(ctx)
  end
end
local modes={'project','off'}
local saved_modes={'project','off','folders','names','palette'}
local mode_labels={off='Off',project='Project palette',folders='Folder groups',names='Track names',palette='Track palette',legacy='Saved mixed rules'}
local mode_help={project='Choose role colors and track swatches. Set how folders and unnamed tracks use them.',
  folders='Each folder gets a base color. Child colors follow the project or folder rule.',
  names='Recognized names get a role color. Unmatched tracks keep their original color.',
  palette='Each eligible track gets a stable swatch from the palette.',
  legacy='This project uses role colors for matches and palette swatches for unmatched tracks.'}

local function checkbox(ctx,label,key,value)
  local changed,enabled=reaper.ImGui_Checkbox(ctx,label,value)
  local wheel,out=controls.toggle(ctx,value)
  if wheel then enabled=out end
  if changed or wheel then edit(label,function() auto.set_config(key,enabled and '1' or '0') end,wheel) end
end

local function color_setting(ctx,label,key,value,fallback,palette)
  local rgb=tonumber(value or '',16) or fallback
  local popup='##project_color_'..key
  if reaper.ImGui_ColorButton(ctx,label..'##'..key,(rgb<<8)|255,0,20,16) then reaper.ImGui_OpenPopup(ctx,popup) end
  if reaper.ImGui_BeginPopup(ctx,popup) then
    local native=color_widget.rgb_to_native((rgb>>16)&255,(rgb>>8)&255,rgb&255)
    color_widget.picker(ctx,native,function(c)
      edit('Set '..label,function() auto.set_config(key,('%06X'):format(color_widget.native_to_rgba(c)>>8)) end)
    end,palette)
    reaper.ImGui_EndPopup(ctx)
  end
end

local folder_headers={{'Names or palette swatch','palette'},{'Random palette swatch','random'},
  {'Keep original color','original'},{'Fixed color','fixed'}}
local function project_style_options(ctx,config)
  checkbox(ctx,'Name colors','name_colors',config.name_colors)
  checkbox(ctx,'Random colors for unmatched tracks','random_colors',config.random_colors)
  local palette=auto.palette(config)
  checkbox(ctx,'Bus color','charcoal_buses',config.charcoal_buses)
  reaper.ImGui_SameLine(ctx)
  color_setting(ctx,'Bus color','bus_color',config.bus_color,0x373737,palette)
  checkbox(ctx,'FX channel color','fx_colors',config.fx_colors)
  reaper.ImGui_SameLine(ctx)
  color_setting(ctx,'FX channel color','fx_color',config.fx_color,0x626262,palette)
  local mode=config.folder_header or 'palette'
  local current=folder_headers[1][1]
  for _,choice in ipairs(folder_headers) do if mode==choice[2] then current=choice[1] end end
  if reaper.ImGui_BeginCombo(ctx,'Folder header color',current) then
    for _,choice in ipairs(folder_headers) do
      if reaper.ImGui_Selectable(ctx,choice[1],mode==choice[2]) and mode~=choice[2] then
        edit('Set folder header color rule',function() auto.set_config('folder_header',choice[2]) end)
        mode=choice[2]
      end
    end
    reaper.ImGui_EndCombo(ctx)
  else
    local values={}
    for _,pair in ipairs(folder_headers) do values[#values+1]=pair[2] end
    local changed,v=controls.choice(ctx,mode,values)
    if changed then
      mode=v
      edit('Set folder header color rule',function() auto.set_config('folder_header',v) end,true)
    end
  end
  if mode=='fixed' then
    reaper.ImGui_Text(ctx,'Fixed folder color')
    reaper.ImGui_SameLine(ctx)
    color_setting(ctx,'Fixed folder color','folder_color',config.folder_color,0x373737,palette)
  end
end

local function child_rule_combo(ctx,label,key,config,default)
  local value=config[key] or ''
  if not reaper.ImGui_BeginCombo(ctx,label,value=='' and default or rule_label(value)) then
    local changed,v=controls.choice(ctx,value,wheel_rules)
    if changed then edit('Change '..label,function() auto.set_config(key,v) end,true) end
    return
  end
  if reaper.ImGui_Selectable(ctx,default,value=='') and value~='' then
    edit('Change '..label,function() auto.set_config(key,'') end)
  end
  for _,choice in ipairs(child_rules) do
    if reaper.ImGui_Selectable(ctx,choice[1],value==choice[2]) and value~=choice[2] then
      edit('Change '..label,function() auto.set_config(key,choice[2]) end)
    end
  end
  reaper.ImGui_EndCombo(ctx)
end

local function draw_auto_setup(ctx,config)
  local current=config.enabled and config.style or 'off'
  if reaper.ImGui_BeginCombo(ctx,'Auto Color',mode_labels[current] or mode_labels.legacy) then
    for _,mode in ipairs(config.style=='project' and modes or saved_modes) do
      if reaper.ImGui_Selectable(ctx,mode_labels[mode],mode==current) and mode~=current then
        edit('Choose automatic track colors',function()
          if mode=='off' then auto.set_config('enabled','0') else auto.enable_style(mode) end
        end)
        config=auto.config()
        current=mode
      end
    end
    reaper.ImGui_EndCombo(ctx)
  else
    local changed,v=controls.choice(ctx,current,config.style=='project' and modes or saved_modes)
    if changed then
      edit('Choose automatic track colors',function()
        if v=='off' then auto.set_config('enabled','0') else auto.enable_style(v) end
      end,true)
      config=auto.config()
      current=v
    end
  end
  if mode_help[current] then reaper.ImGui_TextWrapped(ctx,mode_help[current]) end
  if config.enabled then
    if not auto.project_allowed() then reaper.ImGui_TextDisabled(ctx,'Awaiting approval for this project') end
    if reaper.ImGui_Button(ctx,'Preview and apply...') then M.open_editor('apply') end
  end
  if config.style=='project' then
    project_style_options(ctx,config)
  elseif current~='off' and current~='legacy' then
    checkbox(ctx,'Charcoal buses','charcoal_buses',config.charcoal_buses)
  end
  child_rule_combo(ctx,'Folder children','folder_rule',config,'Use Auto Color default')
  child_rule_combo(ctx,'Bus folder children','bus_folder_rule',config,'Use ordinary folder rule')
  checkbox(ctx,'Automatic role icons','role_icons',config.role_icons)
  checkbox(ctx,'Auto-name unnamed tracks when assigning a role','name_assigned_roles',config.name_assigned_roles)
  return config,current
end

function M.draw_appearance(ctx)
  reaper.ImGui_Text(ctx,'Track colors')
  reaper.ImGui_TextDisabled(ctx,'Settings for this project and defaults for new projects')
  local config,current=draw_auto_setup(ctx,auto.config())
  if current=='names' or current=='legacy' then role_palette(ctx,config) end
  palettes(ctx,config)
  if reaper.ImGui_Button(ctx,'Edit roles...') then M.open_editor('roles') end
  reaper.ImGui_SameLine(ctx)
  if reaper.ImGui_Button(ctx,'Color results...') then results_open=true end
  if current=='legacy' and reaper.ImGui_BeginMenu(ctx,'Saved rule settings') then
    folder_options(ctx,config.children,function(value) auto.set_config('children',value) end)
    set(ctx,'Role colors','roles',config.roles and '0' or '1',config.roles)
    item(ctx,'Reset saved color rules',false,auto.use_name_defaults)
    reaper.ImGui_EndMenu(ctx)
  end
  if reaper.ImGui_BeginMenu(ctx,'Restore original colors...') then
    item(ctx,'Restore originals',false,auto.restore)
    reaper.ImGui_EndMenu(ctx)
  end
end
M.draw_apply_preview=apply_preview
function M.open_editor(section)
  window_open=true;editor_section=section or 'roles'
  if section=='apply' then replace_manual=false;use_project_style=true;approval_rows=nil end
end
function M.close_editor() window_open=false end
function M.source_control(ctx,track)
  local source=auto.color_source(track)
  if reaper.ImGui_Selectable(ctx,'Color: '..source.label..'##track_color_source',false) then
    reaper.ImGui_OpenPopup(ctx,'##edit_track_color_source')
  end
  if reaper.ImGui_BeginPopup(ctx,'##edit_track_color_source') then
    reaper.ImGui_TextWrapped(ctx,'Color comes from: '..source.label)
    if source.kind=='palette' then
      if reaper.ImGui_Button(ctx,'Edit track palette') then M.open_editor('palette');reaper.ImGui_CloseCurrentPopup(ctx) end
    else
      local value=source.kind=='role' and source.role.color
        or (require('ReaSpect.widgets.color').native_to_rgba(reaper.GetTrackColor(source.track))>>8)
      reaper.ImGui_TextWrapped(ctx,source.kind=='role' and 'Changes this role on all following tracks.'
        or source.kind=='folder' and 'Changes the folder color and its following children.' or 'Changes this track only.')
      local changed,rgb=reaper.ImGui_ColorEdit3(ctx,'Color',value)
      if changed then edit('Edit '..source.label,function()
        if source.kind=='role' then auto.set_role_color(source.role.id,rgb)
        else
          auto.protect(source.track)
          reaper.SetTrackColor(source.track,reaper.ColorToNative((rgb>>16)&255,(rgb>>8)&255,rgb&255)|0x1000000)
          auto.tick(true);reaper.UpdateArrange()
        end
      end) end
    end
    if source.kind=='track' then
      item(ctx,'Resume automatic colors',false,function() auto.set_modes({track},'') end)
    elseif source.kind=='folder' then
      item(ctx,"Use this track's role color",false,function() auto.set_modes({track},'role') end)
    end
    controls.capture_popup_wheel(ctx)
    reaper.ImGui_EndPopup(ctx)
  end
end
local function color_result_rows()
  local proj=reaper.EnumProjects(-1,'')
  local revision=reaper.GetProjectStateChangeCount and reaper.GetProjectStateChangeCount(proj)
  local guid=reaper.GetProjectGUID and reaper.GetProjectGUID(proj)
  local now=reaper.time_precise and reaper.time_precise() or os.clock()
  local cached=results_cache
  if cached and cached.project==proj and cached.guid==guid
      and (cached.revision==revision or now<cached.refresh_after) then return cached end
  local config=auto.config()
  local allowed=auto.project_allowed()
  local roles=auto.roles(config)
  local resolved,rows={},{}
  for i=0,reaper.CountTracks(proj)-1 do
    local track=reaper.GetTrack(proj,i)
    local _,name=reaper.GetTrackName(track)
    local native=reaper.GetTrackColor(track)
    resolved[track]=native
    rows[#rows+1]={name=name~='' and name or ('Track '..(i+1)),color=color_widget.native_to_rgba(native),
      role=auto.role_label(track,config,roles):gsub('^Role: ',''),source=auto.color_source(track,config,roles,allowed,resolved).label}
  end
  results_cache={project=proj,guid=guid,revision=revision,refresh_after=now+0.5,rows=rows,
    enabled=config.enabled,allowed=allowed,style=config.style}
  return results_cache
end
function M.draw_window(ctx)
  if results_open then
    reaper.ImGui_SetNextWindowSize(ctx,650,440,reaper.ImGui_Cond_FirstUseEver())
    local visible,open=reaper.ImGui_Begin(ctx,'Auto Color · Results',true)
    results_open=open
    if visible then
      local results=color_result_rows()
      reaper.ImGui_TextDisabled(ctx,'Current colors · '..(mode_labels[results.style] or 'Saved rules'))
      if not results.enabled then reaper.ImGui_Text(ctx,'Auto Color is off')
      elseif not results.allowed then
        reaper.ImGui_Text(ctx,'Auto Color is awaiting project approval')
        if reaper.ImGui_Button(ctx,'Apply to this project...') then M.open_editor('apply') end
      end
      if reaper.ImGui_BeginTable(ctx,'##color_results',3) then
        for _,label in ipairs({'Track','Role','Color source'}) do reaper.ImGui_TableSetupColumn(ctx,label) end
        reaper.ImGui_TableHeadersRow(ctx)
        for i,row in ipairs(results.rows) do
          reaper.ImGui_TableNextRow(ctx);reaper.ImGui_TableSetColumnIndex(ctx,0)
          reaper.ImGui_ColorButton(ctx,'##result_'..i,row.color,reaper.ImGui_ColorEditFlags_NoTooltip(),12,12)
          reaper.ImGui_SameLine(ctx);reaper.ImGui_Text(ctx,row.name)
          reaper.ImGui_TableSetColumnIndex(ctx,1);reaper.ImGui_Text(ctx,row.role)
          reaper.ImGui_TableSetColumnIndex(ctx,2);reaper.ImGui_Text(ctx,row.source)
        end
        reaper.ImGui_EndTable(ctx)
      end
    end
    reaper.ImGui_End(ctx)
    if not results_open then results_cache=nil end
  end
  if not window_open then return end
  local active,filename=reaper.EnumProjects(-1,'')
  local project_key=tostring(active)..'\31'..(filename or '')..'\31'..(reaper.GetProjectGUID and reaper.GetProjectGUID(active) or '')
  if window_project and project_key~=window_project then project_changed=true end
  window_project=project_key
  reaper.ImGui_SetNextWindowSize(ctx,580,650,reaper.ImGui_Cond_FirstUseEver())
  local visible,open=reaper.ImGui_Begin(ctx,'Auto Color · Customize',true)
  window_open=open
  if visible then
    local label=filename
    if not label or label=='' then
      label='Unsaved project'
      for i=0,1023 do local candidate=reaper.EnumProjects(i,'');if not candidate then break end
        if candidate==active then label=label..' (tab '..(i+1)..')';break end
      end
    end
    reaper.ImGui_TextWrapped(ctx,'Project: '..label)
    if project_changed then
      reaper.ImGui_TextWrapped(ctx,'Project changed. Edits now apply to the project shown above.')
      if reaper.ImGui_Button(ctx,'Dismiss project notice') then project_changed=false end
    end
    reaper.ImGui_TextDisabled(ctx,'Preferences are also remembered for future projects.')
    if reaper.ImGui_Selectable(ctx,'Roles##auto_page_roles',editor_section=='roles',0,100,0) then editor_section='roles' end
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Selectable(ctx,'Custom palette##auto_page_palette',editor_section=='palette',0,160,0) then editor_section='palette' end
    reaper.ImGui_Separator(ctx)
    if editor_section=='apply' then apply_preview(ctx)
    elseif editor_section=='palette' then custom_editor(ctx,auto.config())
    else
      local config=auto.smart_config()
      if config.style=='project' then
        project_role_palette(ctx,config)
      else
        local current=role_palette(ctx,config)
        if current then swatches(ctx,legacy_role_swatches(current)) end
      end
      reaper.ImGui_Separator(ctx)
      require('ReaSpect.widgets.track_roles').draw(ctx)
    end
    reaper.ImGui_End(ctx)
  end
end
function M.menu(ctx,track,on_default,selected_tracks)
  local targets=selected_tracks and #selected_tracks>0 and selected_tracks or {track}
  local config=auto.config()
  local parent=reaper.GetParentTrack and reaper.GetParentTrack(track)
  if parent and reaper.ImGui_BeginMenu(ctx,'Parent folder colors') then
    M.parent_options(ctx,parent)
    reaper.ImGui_EndMenu(ctx)
  end
  item(ctx,'Use automatic color',false,function() auto.set_modes(targets,'') end)
  local function common(key,normalize)
    local first
    for i,target in ipairs(targets) do
      local value=auto.track_get(target,key)
      if normalize then value=normalize(value,target) end
      if i==1 then first=value elseif value~=first then return nil end
    end
    return first
  end
  folder_menu(ctx,config,targets)
  type_menu(ctx,targets,false)
  local can_inherit=true
  for _,target in ipairs(targets) do if not reaper.GetParentTrack(target) then can_inherit=false end end
  if can_inherit then
    item(ctx,'Apply parent gradient',common('mode')=='folder_gradient',function() auto.set_modes(targets,'folder_gradient') end)
  end
  local role_id=common('role')
  if reaper.ImGui_BeginMenu(ctx,'Assign role') then
    local roles,groups,seen=auto.roles(),{},{}
    item(ctx,'Detect from track name',common('role')=='',function() auto.detect_roles(targets) end)
    for _,role in ipairs(roles) do if not seen[role.group] then groups[#groups+1]=role.group;seen[role.group]=true end end
    for _,group in ipairs(groups) do
      local assigned_group=false
      for _,role in ipairs(roles) do if role.group==group and role.id==role_id then assigned_group=true end end
      local mark=assigned_group and reaper.ImGui_DrawList_AddLine and reaper.ImGui_GetItemRectMax
      local suffix=assigned_group and (mark and '     ' or ' [x]') or ''
      if reaper.ImGui_BeginMenu(ctx,group..suffix..'###role_group_'..group) then
        for _,role in ipairs(roles) do if role.group==group then
          item(ctx,role.name..'##assign_'..role.id,common('role')==role.id,function() auto.assign_role(targets,role.id) end)
        end end
        controls.capture_popup_wheel(ctx);reaper.ImGui_EndMenu(ctx)
      end
      if mark then
        -- Reserve the rightmost column for ImGui's submenu arrow.
        local _,top=reaper.ImGui_GetItemRectMin(ctx)
        local right,bottom=reaper.ImGui_GetItemRectMax(ctx)
        local h=reaper.ImGui_GetTextLineHeight(ctx)
        local x,y=right-h*2.2,(top+bottom)/2
        local dl=reaper.ImGui_GetWindowDrawList(ctx)
        local ink=require('ReaSpect.core.theme').is_light and 0x255A43FF or 0xA9DCC4FF
        local stroke=math.max(1,h*.12)
        reaper.ImGui_DrawList_AddLine(dl,x,y,x+h*.22,y+h*.22,ink,stroke)
        reaper.ImGui_DrawList_AddLine(dl,x+h*.22,y+h*.22,x+h*.64,y-h*.26,ink,stroke)
      end
    end
    controls.capture_popup_wheel(ctx)
    reaper.ImGui_EndMenu(ctx)
  end
  local mode=common('mode',function(value)
    if value=='auto' then value='' end
    local effective=auto.effective_color_mode(value,config)
    return effective=='auto' and '' or effective
  end)
  if reaper.ImGui_BeginMenu(ctx,'Track color') then
    if mode==nil then reaper.ImGui_TextDisabled(ctx,'Mixed color behaviors') end
    local choices={{'Keep current color','keep'}, {'Same color as parent folder','inherit'}}
    if config.style=='names' or config.style=='legacy' or config.style=='project' then choices[#choices+1]={'Use role color','role'} end
    if config.style=='palette' or config.style=='legacy' or config.style=='project' then choices[#choices+1]={'Use track palette','independent'} end
    for _,entry in ipairs(choices) do
      if entry[2]=='inherit' then reaper.ImGui_BeginDisabled(ctx,not can_inherit) end
      item(ctx,entry[1],mode==entry[2],function()
        auto.set_modes(targets,entry[2])
      end)
      if entry[2]=='inherit' then reaper.ImGui_EndDisabled(ctx) end
    end
    reaper.ImGui_EndMenu(ctx)
  end
  reaper.ImGui_Separator(ctx)
  if reaper.ImGui_MenuItem(ctx,'Clear color (keep manual)') then on_default() end
  if reaper.ImGui_MenuItem(ctx,'Track color settings...') then require('ReaSpect.core.theme').open_appearance('Track colors') end
  controls.capture_popup_wheel(ctx)
end
return M
