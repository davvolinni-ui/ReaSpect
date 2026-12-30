local auto=require('ReaSpect.core.auto_colors')
local controls=require('ReaSpect.widgets.controls')
local undo=require('ReaSpect.core.undo')
local color=require('ReaSpect.widgets.color')
local icons=require('ReaSpect.core.role_icons')
local M={}
local draft,project,preview,revision
local project_key
local inspect_open,result_revision
local custom_sequence=0
local function current_project() return reaper.EnumProjects(-1,'') end
local function current_project_key()
  local proj,path=reaper.EnumProjects(-1,'')
  return tostring(proj)..'\31'..(path or '')..'\31'..(reaper.GetProjectGUID and reaper.GetProjectGUID(proj) or '')
end
local function config_revision()
  local config=auto.config()
  return table.concat({tostring(config.style),tostring(config.roles_data),tostring(config.roles),tostring(config.name_colors),tostring(config.role_icons),tostring(config.role_palette),tostring(config.project_role_palette),tostring(config.palette),tostring(config.custom),tostring(config.family_gradients),tostring(config.family_bases),tostring(config.family_swatches),tostring(config.project_family_colors),tostring(config.bus_color),tostring(config.fx_color),tostring(config.role_swatches),tostring(config.role_behaviors),tostring(config.role_children),tostring(config.unmatched)},'\31')
end
local function details_signature()
  local values={}
  for _,r in ipairs(draft.roles) do values[#values+1]=table.concat({r.id,tostring(r.enabled),r.name,r.group,r.keywords,r.icon or ''},'\31') end
  return table.concat(values,'\30')
end
local function save_details()
  undo.wheel_source(false)
  undo.edit('Edit track roles',function() auto.save_roles(draft.roles,draft.enabled,draft.icons) end)
  revision=config_revision();preview=nil
end
local function reset()
  local config=auto.smart_config()
  if project_key~=current_project_key() then inspect_open=false end
  project=current_project()
  project_key=current_project_key()
  draft={roles=auto.roles(config),enabled=config.roles,icons=config.role_icons}
  revision=config_revision()
  preview=nil
end
local function browse(ctx,role)
  local captured=draft
  local captured_project=project_key
  require('ReaSpect.widgets.icon_browser').open_picker(ctx,{
    current=icons.resolve(role),
    is_valid=function() return captured==draft and captured_project==current_project_key() end,
    on_pick=function(path) role.icon=path;save_details() end,
  })
end
local function config_for_preview()
  local config=auto.config()
  config.roles=draft.enabled;config.role_icons=draft.icons
  config.roles_data=auto.roles_model.encode(draft.roles)
  return config
end
local function refresh_group(group)
  for _,saved in ipairs(auto.roles()) do
    for _,r in ipairs(draft.roles) do
      if (not group or r.group==group) and r.id==saved.id then r.color=saved.color;r.color_custom=saved.color_custom end
    end
  end
end
local family_modes={{'Same color','same'},{'Gradient','gradient'}}
local function project_family_controls(ctx,group,config,palette)
  local mode=auto.role_family_mode(group,config)
  local label=family_modes[1][1]
  for _,choice in ipairs(family_modes) do if mode==choice[2] then label=choice[1] end end
  local utility=group=='Bus' or group=='FX Return'
  local rgb=auto.family_color(group,config)
  local id='##project_family_'..group
  local hit
  if rgb then hit=reaper.ImGui_ColorButton(ctx,id,(rgb<<8)|255,0,20,16)
  else hit=reaper.ImGui_Button(ctx,'No swatch'..id) end
  if hit then reaper.ImGui_OpenPopup(ctx,id) end
  if reaper.ImGui_BeginPopup(ctx,id) then
    for slot,swatch in ipairs(palette) do
      if slot>1 and (slot-1)%8~=0 then reaper.ImGui_SameLine(ctx) end
      if reaper.ImGui_ColorButton(ctx,'##family_swatch_'..slot,(swatch<<8)|255,0,18,18) then
        undo.edit('Set '..group..' base color',function() auto.set_role_group_swatch(group,slot) end)
        refresh_group(group);preview=nil;reaper.ImGui_CloseCurrentPopup(ctx)
      end
    end
    local changed,value=reaper.ImGui_ColorEdit3(ctx,'Custom',rgb or 0)
    undo.gesture(ctx,'family_custom_'..group,'Set '..group..' custom color',changed,function()
      auto.set_role_group_color(group,value)
      refresh_group(group);preview=nil
    end)
    controls.capture_popup_wheel(ctx)
    reaper.ImGui_EndPopup(ctx)
  end
  if utility then return end
  reaper.ImGui_SameLine(ctx)
  if reaper.ImGui_SetNextItemWidth then reaper.ImGui_SetNextItemWidth(ctx,125) end
  if reaper.ImGui_BeginCombo(ctx,'##family_mode_'..group,label) then
    for _,choice in ipairs(family_modes) do
      if reaper.ImGui_Selectable(ctx,choice[1],mode==choice[2]) and mode~=choice[2] then
        undo.edit('Set '..group..' role colors',function() auto.set_role_family_mode(group,choice[2]) end)
        refresh_group(group);preview=nil
        mode=choice[2]
      end
    end
    reaper.ImGui_EndCombo(ctx)
  else
    local changed,v=controls.choice(ctx,mode,{'same','gradient'})
    if changed then
      undo.edit('Set '..group..' role colors',function()auto.set_role_family_mode(group,v)end)
      refresh_group(group);preview=nil
    end
  end
end
-- Keep unsaved drafts through popup dismissal/native file dialogs. They are
-- discarded explicitly or when the user switches projects.
function M.close() preview=nil end
function M.draw(ctx)
  if not draft or project_key~=current_project_key() or revision~=config_revision() then reset() end
  local before_details=details_signature()
  local function text_edit(id,changed)
    undo.property_gesture(ctx,'role_details_'..id,'Edit track role',changed,save_details)
    if changed then before_details=details_signature() end
  end
  reaper.ImGui_Text(ctx,'Track Roles')
  reaper.ImGui_TextDisabled(ctx,'All edits save automatically. Use REAPER Undo to revert changes.')
  local config=auto.config()
  local project_palette=config.style=='project' and auto.palette(config) or nil
  if config.style=='names' or config.style=='legacy' then
    reaper.ImGui_TextWrapped(ctx,'In an enabled, approved project, editing a role or family color also resumes matching tracks preserved only as imported colors. Deliberate manual track colors stay protected.')
  end
  if not auto.project_allowed() then
    reaper.ImGui_TextWrapped(ctx,'Colors are saved for the roles, but this existing project stays unchanged until Preview and apply.')
    if reaper.ImGui_Button(ctx,'Apply to this project...') then require('ReaSpect.widgets.auto_colors').open_editor('apply') end
  elseif not config.enabled then
    reaper.ImGui_TextWrapped(ctx,'Auto Color is off. Colors are saved; enable Auto Color to update tracks.')
  end
  if project_palette then
    reaper.ImGui_TextDisabled(ctx,'Select a subrole name or swatch to edit its color.')
  else
    reaper.ImGui_TextDisabled(ctx,'Choose Track names under Settings > Appearance > Auto Color to use role colors.')
  end
  local changed,value
  reaper.ImGui_TextDisabled(ctx,'Only checked categories participate in name detection.')
  if reaper.ImGui_Button(ctx,'Enable common') then
    local defaults=auto.roles_model.defaults()
    for _,r in ipairs(draft.roles) do local d=auto.roles_model.by_id(defaults,r.id);r.enabled=d and d.enabled or false end;preview=nil
  end
  reaper.ImGui_SameLine(ctx)
  if reaper.ImGui_Button(ctx,'Enable all') then for _,r in ipairs(draft.roles) do r.enabled=true end;preview=nil end
  reaper.ImGui_SameLine(ctx)
  if reaper.ImGui_Button(ctx,'Disable all') then for _,r in ipairs(draft.roles) do r.enabled=false end;preview=nil end
  reaper.ImGui_SameLine(ctx)
  if reaper.ImGui_Button(ctx,'Add role') then
    custom_sequence=custom_sequence+1
    local index=os.time()*100000+custom_sequence
    while auto.roles_model.by_id(draft.roles,'custom_'..index) do index=index+1 end
    local role={id='custom_'..index,name='Custom role',group='Custom',keywords='',
      color=0,color_custom=false,enabled=true,priority=0,icon=''}
    role.color=auto.role_palette_color(auto.config(),role) or 0
    draft.roles[#draft.roles+1]=role
    preview=nil
  end
  local removed
  if project_palette and reaper.ImGui_BeginCombo(ctx,'##all_family_colors','Set all families to…') then
    for _,choice in ipairs(family_modes) do
      if reaper.ImGui_Selectable(ctx,choice[1],false) then
        undo.edit('Set all families to '..choice[1],function() auto.set_all_role_family_modes(choice[2]) end)
        refresh_group();preview=nil;config=auto.config()
      end
    end
    reaper.ImGui_EndCombo(ctx)
  end
  if reaper.ImGui_Button(ctx,project_palette and 'Reset all color mappings' or 'Reset all to role palette') then
    for _,r in ipairs(draft.roles) do r.color=auto.role_palette_color(auto.config(),r) or 0;r.color_custom=false end
    undo.wheel_source(false);undo.edit('Use current palette for all roles',auto.reset_role_colors)
    refresh_group();preview=nil;config=auto.config()
  end
  if reaper.ImGui_BeginChild(ctx,'##track_roles_categories',500,350,0,controls.scroll_flags()) then
    local last_group,group_open
    for _,r in ipairs(draft.roles) do
      if last_group~=r.group then
        if group_open then reaper.ImGui_TreePop(ctx) end
        last_group=r.group
        local count,enabled=0,0
        for _,member in ipairs(draft.roles) do
          if member.group==r.group then count=count+1;if member.enabled then enabled=enabled+1 end end
        end
        group_open=reaper.ImGui_TreeNode(ctx,r.group..' ('..enabled..'/'..count..')'..'###family_'..r.group)
        reaper.ImGui_SameLine(ctx)
        if project_palette then
          project_family_controls(ctx,r.group,config,project_palette)
        else
          local group_changed,group_color=reaper.ImGui_ColorEdit3(ctx,'##family_color_'..r.group,auto.family_color and auto.family_color(r.group) or r.color,reaper.ImGui_ColorEditFlags_NoInputs())
          if group_changed then
            group_color=group_color&0xFFFFFF
            preview=nil
          end
          undo.gesture(ctx,'family_color_'..r.group,'Change '..r.group..' family color',group_changed,function()
            auto.set_role_group_color(r.group,group_color)
            refresh_group(r.group)
          end)
          reaper.ImGui_SameLine(ctx)
          local gradient_changed,gradient=reaper.ImGui_Checkbox(ctx,'Subrole shades##family_'..r.group,auto.group_gradient(r.group))
          if gradient_changed then
            undo.wheel_source(false)
            undo.edit('Set '..r.group..' gradient',function() auto.set_group_gradient(r.group,gradient) end)
            refresh_group(r.group);preview=nil
          end
        end
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_Button(ctx,'Reset##family_'..r.group) then
          undo.wheel_source(false)
          undo.edit('Reset '..r.group..' role colors',function() auto.reset_role_group(r.group) end)
          refresh_group(r.group);preview=nil
        end
      end
      if group_open then
      changed,value=reaper.ImGui_Checkbox(ctx,'##enable_role_'..r.id,r.enabled)
      if changed then r.enabled=value;preview=nil end
      reaper.ImGui_SameLine(ctx)
      require('ReaSpect.widgets.icon_browser').preview_icon(ctx,icons.resolve(r),20)
      reaper.ImGui_SameLine(ctx)
      if project_palette then
        local id='project_role_'..r.id
        if reaper.ImGui_ColorButton(ctx,'##'..id,(r.color<<8)|255,0,16,16) then
          reaper.ImGui_OpenPopup(ctx,id)
        end
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_Selectable(ctx,r.name..'##'..id,false,0,180,0) then
          reaper.ImGui_OpenPopup(ctx,id)
        end
        if reaper.ImGui_BeginPopup(ctx,id) then
          for slot,swatch in ipairs(project_palette) do
            if slot>1 and (slot-1)%8~=0 then reaper.ImGui_SameLine(ctx) end
            if reaper.ImGui_ColorButton(ctx,'##role_swatch_'..slot,(swatch<<8)|255,0,18,18) then
              undo.wheel_source(false)
              undo.edit('Change '..r.name..' role color',function() auto.set_role_color(r.id,swatch) end)
              refresh_group(r.group);preview=nil;revision=config_revision()
            end
          end
          local color_changed,rgb=reaper.ImGui_ColorEdit3(ctx,'Custom color',r.color)
          undo.gesture(ctx,id,'Change '..r.name..' role color',color_changed,function()
            auto.set_role_color(r.id,rgb)
            refresh_group(r.group);preview=nil;revision=config_revision()
          end)
          if r.color_custom and reaper.ImGui_Button(ctx,'Use family color') then
            undo.wheel_source(false)
            undo.edit('Use family color for '..r.name,function() auto.set_role_color(r.id,nil,true) end)
            refresh_group(r.group);preview=nil;revision=config_revision()
          end
          controls.capture_popup_wheel(ctx)
          reaper.ImGui_EndPopup(ctx)
        end
      else
        local flags=reaper.ImGui_ColorEditFlags_NoInputs()
        changed,value=reaper.ImGui_ColorEdit3(ctx,r.name..'##role_color_'..r.id,r.color,flags)
        if changed then r.color=value&0xFFFFFF;r.color_custom=true;preview=nil end
        undo.gesture(ctx,'role_color_'..r.id,'Change '..r.name..' role color',changed,function()
          auto.set_role_color(r.id,r.color)
        end)
      end
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_BeginMenu(ctx,'Details##role_'..r.id) then
        reaper.ImGui_TextDisabled(ctx,r.color_custom and 'Custom color override' or (project_palette and 'Following the project palette' or 'Following family palette'))
        reaper.ImGui_SetNextItemWidth(ctx,380)
        changed,value=reaper.ImGui_InputText(ctx,'Name##'..r.id,r.name)
        if changed and value~='' then r.name=value;preview=nil end
        text_edit('name_'..r.id,changed and value~='')
        if not project_palette and reaper.ImGui_Button(ctx,'Reset to role palette##'..r.id) then
          r.color=auto.role_palette_color(auto.config(),r);r.color_custom=false;preview=nil
          undo.wheel_source(false)
          undo.edit('Use palette color for '..r.name,function()
            if project_palette then auto.set_role_swatch(r.id,nil) else auto.set_role_color(r.id,r.color,true) end
          end)
          if project_palette then refresh_group(r.group) end
        end
        reaper.ImGui_Text(ctx,'Match whole words or phrases, separated by commas')
        reaper.ImGui_SetNextItemWidth(ctx,380)
        changed,value=reaper.ImGui_InputText(ctx,'Keywords##'..r.id,r.keywords)
        if changed then r.keywords=value;preview=nil end
        text_edit('keywords_'..r.id,changed)
        reaper.ImGui_Text(ctx,'Icon: '..(r.icon=='@auto' and 'Automatic from REAPER library' or (r.icon=='' and 'None' or (r.icon:match('[^/\\]+$') or r.icon))))
        if reaper.ImGui_Button(ctx,'Choose icon...##'..r.id) then browse(ctx,r) end
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_Button(ctx,'Automatic##'..r.id) then r.icon='@auto';preview=nil end
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_Button(ctx,'None##'..r.id) then r.icon='';preview=nil end
        require('ReaSpect.widgets.icon_browser').draw_picker(ctx)
        if r.id:match('^custom_') and reaper.ImGui_Button(ctx,'Remove role##'..r.id) then removed=r.id;preview=nil end
        controls.capture_popup_wheel(ctx)
        reaper.ImGui_EndMenu(ctx)
      end
      end
    end
    if group_open then reaper.ImGui_TreePop(ctx) end
    controls.popup_scroll_end(ctx)
    reaper.ImGui_EndChild(ctx)
  end
  if removed then for i,r in ipairs(draft.roles) do if r.id==removed then table.remove(draft.roles,i);break end end end
  if details_signature()~=before_details then save_details() end
  if reaper.ImGui_Button(ctx,'Inspect track color results') then inspect_open=not inspect_open;preview=nil end
  if inspect_open then
    local key=config_revision()..':'..tostring(reaper.GetProjectStateChangeCount(project))
    if not preview or key~=result_revision then preview=auto.preview(config_for_preview());result_revision=key end
  end
  reaper.ImGui_TextDisabled(ctx,'Preferences are remembered automatically for future projects.')
  reaper.ImGui_TextDisabled(ctx,'Manual colors and icons stay protected. Explicit track overrides win.')
  if inspect_open and preview and reaper.ImGui_BeginChild(ctx,'##role_preview',500,160,0,controls.scroll_flags()) then
    local changes=0;for _,row in ipairs(preview) do if row.changed then changes=changes+1 end end
    local active=auto.config().enabled and auto.project_allowed()
    reaper.ImGui_Text(ctx,changes..(active and ' differences from current track colors · live results' or ' potential color changes · automation paused'))
    for i,row in ipairs(preview) do
      reaper.ImGui_ColorButton(ctx,'##role_preview_'..i,color.native_to_rgba(row.color),reaper.ImGui_ColorEditFlags_NoTooltip(),12,12)
      reaper.ImGui_SameLine(ctx)
      reaper.ImGui_Text(ctx,(row.name~='' and row.name or ('Track '..i))..' · '..row.reason)
    end
    controls.popup_scroll_end(ctx);reaper.ImGui_EndChild(ctx)
  end
  controls.capture_popup_wheel(ctx)
end
return M
