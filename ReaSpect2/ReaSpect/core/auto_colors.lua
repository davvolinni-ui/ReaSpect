local presets=require('ReaSpect.core.palettes')
local M={presets=presets}
local roles_model=require('ReaSpect.core.track_roles')
local role_icons=require('ReaSpect.core.role_icons')
local role_palettes=require('ReaSpect.core.role_palettes')
M.role_palettes=role_palettes
local persistence=require('ReaSpect.core.persistence')
M.roles_model=roles_model
local presets_by_name={}
for _,preset in ipairs(presets) do presets_by_name[preset.name]=preset end
local reserved_swatches={0x373737,0x626262,0xE0E0E0,0xFFFFFF}
local reserved_colors={}
for _,rgb in ipairs(reserved_swatches) do reserved_colors[rgb]=true end
local default_hex={}
for i,rgb in ipairs(presets[1].colors) do default_hex[i]=string.format('%06X',rgb) end
default_hex=table.concat(default_hex,' ')
local section='ReaSpect2Preview.AutoColors'
local prefix='P_EXT:ReaSpect2Preview.AutoColors.'
local last_project,last_change,next_poll
local last_preferences
local project_baselines={}
local observed_project,observed_preferences,observed_filename,observed_guid
local preference_keys={'enabled','style','charcoal_buses','bus_color','fx_colors','fx_color','folder_header','folder_color','name_colors','random_colors','palette','children','folder_rule','bus_folder_rule','protect','custom','roles','roles_data','role_icons','name_assigned_roles','child_priority','family_gradients','role_palette','project_role_palette','family_bases','family_swatches','project_family_colors','role_swatches','role_color_edits','role_behaviors','role_children','unmatched','smart_setup'}

local function project() return reaper.EnumProjects(-1,'') end
local function get(proj,key,default)
  if key~='next_slot' then
    local _,v=reaper.GetSetMediaTrackInfo_String(reaper.GetMasterTrack(proj),prefix..'config.'..key,'',false)
    if v=='@empty' then return '' end
    return v~='' and v or default
  end
  local _,v=reaper.GetProjExtState(proj,section,key)
  return v~='' and v or default
end
local function put(proj,key,value)
  value=tostring(value)
  if get(proj,key,nil)==value then return end
  -- Master-track metadata saves with the project and participates in native
  -- track undo. Project ExtState alone is not restored by REAPER's undo.
  if key~='next_slot' then
    reaper.GetSetMediaTrackInfo_String(reaper.GetMasterTrack(proj),prefix..'config.'..key,value=='' and '@empty' or value,true)
  else reaper.SetProjExtState(proj,section,key,tostring(value)) end
end
local function track_get(track,key)
  local _,v=reaper.GetSetMediaTrackInfo_String(track,prefix..key,'',false)
  return v or ''
end
local function track_put(track,key,value)
  value=tostring(value)
  if track_get(track,key)~=value then reaper.GetSetMediaTrackInfo_String(track,prefix..key,value,true) end
end
M.track_get=track_get
local function valid_slot(value)
  local n=tonumber(value)
  if n and n>=1 and n<=0x7FFFFFFF and n%1==0 then return math.tointeger(n) end
end
local function track_slot(track) return valid_slot(track_get(track,'slot')) end
local function allocate_slot(next_slot,used)
  next_slot=valid_slot(next_slot) or 1
  while used[next_slot] do next_slot=next_slot%0x7FFFFFFF+1 end
  used[next_slot]=true
  return next_slot,next_slot%0x7FFFFFFF+1
end
function M.project_allowed(proj)
  if not proj or proj==0 then proj=project() end
  local active,filename=reaper.EnumProjects(-1,'')
  if proj~=active then
    filename=nil
    for i=0,1023 do
      local candidate,path=reaper.EnumProjects(i,'')
      if not candidate then break end
      if candidate==proj then filename=path;break end
    end
    if filename==nil then return false end
  end
  -- Existing saved projects require their own explicit approval. A new,
  -- unsaved project may use the user's remembered preferences immediately.
  return not filename or filename=='' or get(proj,'approved','0')=='1'
end
function M.approve_project() M.apply_project(false) end
function M.config(proj)
  if not proj or proj==0 then proj=project() end
  local initialized=get(proj,'initialized','')=='1'
  local baseline=project_baselines[proj]
  local active,filename=reaper.EnumProjects(-1,'')
  if baseline and active==proj and reaper.GetProjectGUID and baseline.guid~=reaper.GetProjectGUID(proj) then
    project_baselines[proj]=nil;baseline=nil
  end
  if baseline and active==proj and baseline.filename~=(filename or '') then
    if initialized then baseline.filename=filename or '' else project_baselines[proj]=nil;baseline=nil end
  end
  local function pref(key,default)
    local fallback
    if not initialized and baseline then fallback=baseline.values[key] end
    if fallback==nil then fallback=initialized and default or persistence.get('auto_colors_default_'..key,default) end
    if type(fallback)=='boolean' then fallback=fallback and '1' or '0' end
    return get(proj,key,fallback)
  end
  local role_palette=pref('role_palette',initialized and 'slots' or 'classic')
  return {enabled=pref('enabled','0')=='1',palette=pref('palette',presets[1].name),
    style=pref('style','legacy'),charcoal_buses=pref('charcoal_buses','1')=='1',
    bus_color=pref('bus_color','373737'),fx_colors=pref('fx_colors','1')=='1',fx_color=pref('fx_color','626262'),
    folder_header=pref('folder_header','palette'),folder_color=pref('folder_color','373737'),
    name_colors=pref('name_colors','1')=='1',random_colors=pref('random_colors','1')=='1',
    children=pref('children','independent'),folder_rule=pref('folder_rule',''),bus_folder_rule=pref('bus_folder_rule',''),
    protect=pref('protect','1')=='1',
    custom=pref('custom',default_hex),roles=pref('roles',initialized and '0' or '1')=='1',
    roles_data=pref('roles_data',''),role_icons=pref('role_icons','0')=='1',name_assigned_roles=pref('name_assigned_roles','0')=='1',
    child_priority=pref('child_priority',initialized and 'current' or 'smart'),family_gradients=pref('family_gradients',''),
    role_palette=role_palette,role_color_palette=role_palette,role_color_edits=pref('role_color_edits',''),
    family_bases=pref('family_bases',''),family_swatches=pref('family_swatches',''),
    project_role_palette=pref('project_role_palette',''),project_family_colors=pref('project_family_colors',''),role_swatches=pref('role_swatches',''),
    role_behaviors=pref('role_behaviors',''),role_children=pref('role_children',''),
    unmatched=pref('unmatched','separate'),
    smart_setup=pref('smart_setup',initialized and '1' or persistence.get('auto_colors_smart_setup','0'))=='1'}
end
function M.smart_config(style)
  local config=M.config()
  config.style=style or config.style
  if config.style=='legacy' and not config.smart_setup then
    config.roles=true;config.role_icons=true
    local roles=roles_model.decode(config.roles_data)
    local old_common={drums=true,kick=true,snare=true,bass=true,electric=true,piano=true,lead_vocal=true,returns=true}
    local old_profile=#roles==33
    for _,r in ipairs(roles) do if r.id~='keys' and r.enabled~=(old_common[r.id]==true) then old_profile=false;break end end
    if old_profile then
      local defaults=roles_model.defaults()
      for _,r in ipairs(roles) do r.enabled=roles_model.by_id(defaults,r.id).enabled end
      config.roles_data=roles_model.encode(roles)
    end
  end
  return config
end
local function pref_value(config,key)
  local value=config[key]
  if type(value)=='boolean' then return value and '1' or '0' end
  return value
end
local function snapshot(proj)
  if get(proj,'initialized','')=='1' then return end
  local config=M.config(proj)
  local _,filename=reaper.EnumProjects(-1,'')
  if not project_baselines[proj] then project_baselines[proj]={values=config,filename=filename or '',
    guid=reaper.GetProjectGUID and reaper.GetProjectGUID(proj) or nil} end
  for _,key in ipairs(preference_keys) do put(proj,key,pref_value(config,key)) end
  put(proj,'initialized','1')
end
local function remember(proj)
  local config=M.config(proj)
  for _,key in ipairs(preference_keys) do
    local value=pref_value(config,key)
    if persistence.get('auto_colors_default_'..key,nil)~=value then persistence.set('auto_colors_default_'..key,value) end
  end
  local setup=config.smart_setup and '1' or '0'
  if persistence.get('auto_colors_smart_setup','0')~=setup then persistence.set('auto_colors_smart_setup',setup) end
end
local function signature(config)
  local values={};for i,key in ipairs(preference_keys) do values[i]=pref_value(config,key) end
  return table.concat(values,'\31')
end

local function palette_id(id)
  local palette=role_palettes.find(id)
  return palette and palette.id or id
end

local function decode_palette_field(value)
  return (value:gsub('%%(%x%x)',function(hex) return string.char(tonumber(hex,16)) end))
end

local function read_color_edits(text)
  local saved={}
  for line in (text or ''):gmatch('[^\n]+') do
    local id,bases,gradients,colors=line:match('^([^|]+)|([^|]*)|([^|]*)|([^|]*)$')
    if id then
      saved[decode_palette_field(id)]={family_bases=decode_palette_field(bases),
        family_gradients=decode_palette_field(gradients),colors=colors}
    end
  end
  return saved
end

local function write_color_edits(saved)
  local function field(value)
    return (value:gsub('[%%|\r\n]',function(ch) return ('%%%02X'):format(ch:byte()) end))
  end
  local lines={}
  for id,edits in pairs(saved) do
    if edits.family_bases~='' or edits.family_gradients~='' or edits.colors~='' then
      lines[#lines+1]=table.concat({field(id),field(edits.family_bases),field(edits.family_gradients),edits.colors},'|')
    end
  end
  table.sort(lines)
  return table.concat(lines,'\n')
end

local function apply_color_edits(roles,edits)
  local colors={}
  for id,hex in (edits and edits.colors or ''):gmatch('([%w_]+)=(%x%x%x%x%x%x)') do colors[id]=tonumber(hex,16) end
  for _,role in ipairs(roles) do
    local rgb=colors[role.id]
    role.color_custom=rgb~=nil
    if rgb then role.color=rgb end
  end
  return roles_model.encode(roles)
end

local function palette_config(config)
  if not config.role_color_palette or config.role_color_palette==config.role_palette then return config end
  local id=palette_id(config.role_palette)
  if palette_id(config.role_color_palette)==id then return config end
  local projected={}
  for key,value in pairs(config) do projected[key]=value end
  local edits=read_color_edits(config.role_color_edits)[id]
  projected.roles_data=apply_color_edits(roles_model.decode(config.roles_data),edits)
  projected.family_bases=edits and edits.family_bases or ''
  projected.family_gradients=edits and edits.family_gradients or ''
  projected.role_color_palette=config.role_palette
  return projected
end

local family_anchors={Drums=1,Bass=4,Guitars=7,Keys=9,Orchestral=11,Vocals=13,Utility=16}
local function mapping_value(text,key)
  for name,value in (text or ''):gmatch('([^\n=]+)=([^\n=]+)') do if name==key then return value end end
end
local function update_mapping(text,key,value)
  local rows={}
  for name,previous in (text or ''):gmatch('([^\n=]+)=([^\n=]+)') do
    if name~=key then rows[#rows+1]=name..'='..previous end
  end
  if value~=nil then rows[#rows+1]=key..'='..tostring(value) end
  return table.concat(rows,'\n')
end
local function palette_swatch(palette,slot)
  return palette[(slot-1)%#palette+1]
end
local function automatic_swatches(palette)
  local colors={}
  for _,rgb in ipairs(palette) do
    if not reserved_colors[rgb] then colors[#colors+1]=rgb end
  end
  if #colors==#palette then return palette end
  return #colors>0 and colors or presets[1].colors
end
local project_families=presets.family_order
local function project_family(role)
  if role.id=='buses' then return 'Bus' end
  if role.id=='returns' then return 'FX Return' end
  if role.id=='fx' then return 'Sound Design' end
  if role.id=='reference' then return 'Reference' end
  if role.id=='synth' or role.id=='pads' then return 'Synths & Pads' end
  return role.group
end
function M.role_family_mode(group,config)
  for name in ((config or M.config()).family_gradients or ''):gmatch('[^,]+') do
    if name==group then return 'gradient' end
    if name=='!'..group then return 'same' end
  end
  return (config or M.config()).style=='project' and 'gradient' or 'individual'
end
local function family_key(config,group) return config.palette..'/'..group end
local function color_distance(a,b)
  local red=((a>>16)&255)-((b>>16)&255)
  local green=((a>>8)&255)-((b>>8)&255)
  local blue=(a&255)-(b&255)
  return red*red+green*green+blue*blue
end
local function is_chromatic(rgb)
  local red,green,blue=(rgb>>16)&255,(rgb>>8)&255,rgb&255
  return math.max(red,green,blue)-math.min(red,green,blue)>12
end
local family_targets={Drums=0x748CC4,Vocals=0xBA7FA3,Bass=0x946450,Keys=0x539384,
  Guitars=0xC2A16A,['Synths & Pads']=0x9674C5,Orchestral=0x809570,
  ['Sound Design']=0xAD6384,Reference=0x657B94,Custom=0x86A999}
local function nearest_swatch(palette,target,used)
  local slot,distance
  for i,rgb in ipairs(palette) do
    if is_chromatic(rgb) and not used[rgb] then
      local score=color_distance(rgb,target)
      if not slot or score<distance then slot,distance=i,score end
    end
  end
  return slot
end
local function family_separation(rgb,colors)
  local distance=math.huge
  for _,other in pairs(colors) do distance=math.min(distance,presets.family_color_distance(rgb,other)) end
  return distance
end
local function custom_family_colors(source)
  local anchors,colors,tones,missing={},{},{},{}
  for _,rgb in ipairs(source) do
    if is_chromatic(rgb) then anchors[#anchors+1]=rgb end
  end
  if #anchors==0 then anchors=source end
  -- Start with distinguishable swatches from the user's palette.
  for _,group in ipairs(project_families) do
    local best,best_distance=nil,math.huge
    for _,rgb in ipairs(anchors) do
      local distance=presets.family_color_distance(rgb,family_targets[group])
      if not reserved_colors[rgb] and distance<best_distance and family_separation(rgb,colors)>=0.068 then
        best,best_distance=rgb,distance
      end
    end
    colors[group]=best
    if not best then missing[#missing+1]=group end
  end
  if #missing==0 then return colors end
  -- Fill the gaps using the same hues at different lightness levels.
  local function tone(rgb,amount)
    local function channel(shift)
      local value=(rgb>>shift)&255
      return math.floor(value+(amount<0 and value or 255-value)*amount+0.5)
    end
    return (channel(16)<<16)|(channel(8)<<8)|channel(0)
  end
  local seen={}
  for _,rgb in ipairs(anchors) do
    for step=-14,14 do
      local swatch=tone(rgb,step*.06)
      if not reserved_colors[swatch] and not seen[swatch] then
        tones[#tones+1]=swatch;seen[swatch]=true
      end
    end
  end
  for _,group in ipairs(missing) do
    local best,best_score=nil,-math.huge
    for _,rgb in ipairs(tones) do
      local separation=family_separation(rgb,colors)
      local score=math.min(separation,0.10)-0.15*presets.family_color_distance(rgb,family_targets[group])
      if separation>0 and score>best_score then best,best_score=rgb,score end
    end
    colors[group]=best
  end
  return colors
end
local last_custom,last_custom_families
local function project_family_colors(config,source)
  local selected=presets_by_name[config.project_role_palette]
  if selected then return selected.project_family_colors end
  if config.palette~='Custom' then return (presets_by_name[config.palette] or presets[1]).project_family_colors end
  if not last_custom_families or last_custom~=config.custom then
    last_custom_families=custom_family_colors(source or M.base_palette(config))
    last_custom=config.custom
  end
  return last_custom_families
end
function M.project_role_swatches(config)
  local bases=project_family_colors(config)
  local colors={}
  for _,group in ipairs(project_families) do colors[#colors+1]=bases[group] end
  return colors
end
local function project_base_swatches(source)
  local palette,seen={},{}
  for _,rgb in ipairs(source) do palette[#palette+1]=rgb;seen[rgb]=true end
  for _,rgb in ipairs(reserved_swatches) do
    if not seen[rgb] then palette[#palette+1]=rgb;seen[rgb]=true end
  end
  return palette,seen
end
local function shared_family_color(group,config,defaults)
  if group=='Bus' then return tonumber(config.bus_color,16) or 0x373737 end
  if group=='FX Return' then return tonumber(config.fx_color,16) or 0x626262 end
  local custom=tonumber(mapping_value(config.project_family_colors,group) or '',16)
  if custom then return custom end
  local swatch=mapping_value(config.family_swatches,family_key(config,group))
  local hex=swatch and swatch:match('^#(%x%x%x%x%x%x)$')
  if hex then return tonumber(hex,16) end
  local slot=valid_slot(swatch)
  if slot then
    local base=project_base_swatches(M.base_palette(config))
    local preset=presets_by_name[config.palette]
    local rgb=base[slot] or (preset and preset.legacy_project_accents[slot-#base])
    if rgb then return rgb end
  end
  return (defaults or project_family_colors(config))[group]
end

function M.role_palette_color(config,role)
  if config.style=='project' then
    local group=project_family(role)
    local base=shared_family_color(group,config)
    if base and group~='Bus' and group~='FX Return' and M.role_family_mode(group,config)=='gradient' then
      return role_palettes.shade(base,role.id)
    end
    return base
  end
  config=palette_config(config)
  local flat,explicit_shades=false,false
  for name in (config.family_gradients or ''):gmatch('[^,]+') do
    if name=='!'..role.group then flat=true end
    if name==role.group then explicit_shades=true end
  end
  for group,hex in (config.family_bases or ''):gmatch('([^\n=]+)=(%x%x%x%x%x%x)') do
    if group==role.group then
      local rgb=tonumber(hex,16)
      local preset=role_palettes.find(config.role_palette)
      local shaded=not flat and (explicit_shades or (preset and preset.colors[role.group]~=nil))
      return shaded and role_palettes.shade(rgb,role.id) or rgb
    end
  end
  local themed=role_palettes.color(config.role_palette,role,flat)
  if themed then return themed end
  local palette=automatic_swatches(M.palette(config))
  if role.group=='Custom' then
    local preset=role_palettes.find(config.role_palette)
    local base=preset and preset.fallback[1] or palette[1]
    return explicit_shades and not flat and role_palettes.shade(base,role.id) or base
  end
  if config.role_palette~='families' and config.role_palette~='contrast' then
    return palette[((role.palette_slot or 1)-1)%#palette+1]
  end
  local anchor=family_anchors[role.group]
  if not anchor then return palette[((role.palette_slot or 1)-1)%#palette+1] end
  local index,count=1,0
  for _,definition in ipairs(roles_model.definitions) do
    if definition[3]==role.group then count=count+1;if definition[1]==role.id then index=count end end
  end
  local rgb=palette[math.floor((anchor-1)*(#palette-1)/15)+1]
  if index==1 or count<=1 then return rgb end
  local spread=config.role_palette=='contrast' and 0.24 or 0.12
  local amount=-spread+2*spread*(index-2)/math.max(1,count-2)
  local function shade(v) return math.floor((amount<0 and v*(1+amount) or v+(255-v)*amount)+0.5) end
  return (shade((rgb>>16)&255)<<16)|(shade((rgb>>8)&255)<<8)|shade(rgb&255)
end
function M.roles(config)
  config=palette_config(config or M.config())
  local roles=roles_model.decode(config.roles_data)
  local defaults=config.style=='project' and project_family_colors(config)
  for _,r in ipairs(roles) do
    if defaults then
      r.group=project_family(r)
      local base=shared_family_color(r.group,config,defaults)
      local gradient=r.group~='Bus' and r.group~='FX Return' and M.role_family_mode(r.group,config)=='gradient'
      local override=mapping_value(config.role_swatches,r.id)
      local hex=override and override:match('^#(%x%x%x%x%x%x)$')
      local custom=hex and tonumber(hex,16)
      r.color=custom or (base and (gradient and role_palettes.shade(base,r.id) or base)) or 0
      r.color_custom=custom~=nil
      r.color_available=custom~=nil or base~=nil
    elseif not r.color_custom then r.color=M.role_palette_color(config,r) end
  end
  if config.style=='project' then
    local order,positions={},{}
    for i,r in ipairs(roles) do order[r.group]=order[r.group] or i;positions[r]=i end
    table.sort(roles,function(a,b)
      if a.group==b.group then return positions[a]<positions[b] end
      return order[a.group]<order[b.group]
    end)
  end
  return roles
end
function M.parse_custom(text)
  local colors={}
  for token in tostring(text):gmatch('[^,%s]+') do
    token=token:gsub('^#','')
    if not token:match('^%x%x%x%x%x%x$') then return nil,'Use six-digit RGB hex colors, separated by spaces or commas.' end
    colors[#colors+1]=tonumber(token,16)
  end
  if #colors<2 or #colors>64 then return nil,'Use between 2 and 64 colors.' end
  return colors
end
function M.base_palette(config)
  if config.palette=='Custom' then return M.parse_custom(config.custom) or presets[1].colors end
  for _,p in ipairs(presets) do if p.name==config.palette then return p.colors end end
  return presets[1].colors
end
function M.palette(config)
  local source=M.base_palette(config)
  if config.style~='project' then return source end
  local palette,seen=project_base_swatches(source)
  local families=project_family_colors(config,source)
  for _,group in ipairs(project_families) do
    local rgb=families[group]
    if rgb and not seen[rgb] then palette[#palette+1]=rgb;seen[rgb]=true end
  end
  return palette
end
local function native(rgb)
  return reaper.ColorToNative((rgb>>16)&255,(rgb>>8)&255,rgb&255)|0x1000000
end
function M.track_palette(config)
  local theme=role_palettes.find(config.role_palette)
  local palette=(not config.style or config.style=='legacy') and config.unmatched=='theme' and theme and theme.fallback or M.base_palette(config)
  return automatic_swatches(palette)
end
function M.manual_palette(config)
  local preset=role_palettes.find(config.role_palette)
  if (config.style and config.style~='legacy') or config.unmatched~='theme' or not preset then return M.palette(config) end
  local colors,seen={},{}
  local function add(rgb) if rgb and not seen[rgb] then colors[#colors+1]=rgb;seen[rgb]=true end end
  for _,group in ipairs({'Drums','Bass','Guitars','Keys','Orchestral','Vocals','Utility'}) do add(M.family_color(group,config)) end
  for _,rgb in ipairs(preset.fallback) do add(rgb) end
  add(preset.buses);add(preset.reference)
  return colors
end
local assigned_role
local bus_words={bus=true,buss=true,buses=true,busses=true,submix=true}
function M.track_color_type(track,roles)
  local track_type=track_get(track,'color_type')
  if track_type~='' then return track_type end
  local role=track_get(track,'role')
  if role=='buses' then return 'bus' end
  if role=='returns' then return 'fx' end
  local _,name=reaper.GetSetMediaTrackInfo_String(track,'P_NAME','',false)
  if roles then
    for _,utility in ipairs({{'returns','fx'},{'buses','bus'}}) do
      local match=roles_model.by_id(roles,utility[1])
      if match and match.enabled and roles_model.matches_name(name or '',match) then return utility[2] end
    end
    return 'normal'
  end
  name=(name or ''):lower()
  local bus,fx=false,false
  for word in name:gmatch('%a+') do
    if word=='return' or word=='returns' or word=='aux' then return 'fx' end
    if bus_words[word] then bus=true end
    if word=='fx' then fx=true end
  end
  if fx and (bus or name:match('^%s*fx[%s%d]*$')) then return 'fx' end
  return bus and 'bus' or 'normal'
end
function M.is_bus(track,config)
  config=config or M.config()
  return M.track_color_type(track,config.style=='project' and roles_model.decode(config.roles_data) or nil)=='bus'
end

local function project_folder_rule(parent,config)
  if parent and config.bus_folder_rule and config.bus_folder_rule~='' and M.is_bus(parent,config) then return config.bus_folder_rule end
  if config.folder_rule and config.folder_rule~='' then return config.folder_rule end
  if config.style=='project' and config.name_colors then
    return config.random_colors and 'independent' or 'named_gradient'
  end
  if config.style=='folders' or config.style=='project' then return 'default_gradient' end
  if config.style and config.style~='legacy' then return 'independent' end
  if config.children=='smart' then return 'gradient','smart' end
  if config.children=='shades' then return 'gradient','strict' end
  return config.children
end

local function role_children(config,id)
  for role,value in (config.role_children or ''):gmatch('([%w_]+):([%w_]+)') do if role==id then return value end end
  local legacy={role='independent',match='uniform',shade='shades'}
  for role,value in (config.role_behaviors or ''):gmatch('([%w_]+):([%w_]+)') do if role==id then return legacy[value] or 'auto' end end
  return 'auto'
end
local function folder_policy(parent,config,skip_override)
  local controlling_folder=parent
  while parent do
    local rule=parent~=skip_override and track_get(parent,'children') or ''
    if rule=='parent' then
      parent=reaper.GetParentTrack(parent)
    else
    if rule=='group_gradient' or rule=='named_gradient' then return rule end
    if rule=='smart' then return 'gradient','smart' end
    if rule=='shades' then return 'gradient','strict' end
    if rule=='inherit' or rule=='uniform' or rule=='independent' or rule=='gradient' then return rule end
    controlling_folder=parent
    if (config.folder_rule and config.folder_rule~='') or (config.bus_folder_rule and config.bus_folder_rule~='' and M.is_bus(parent,config)) then break end
    if config.style and config.style~='legacy' then break end
    local role=assigned_role(parent,config,M.roles(config))
    local behavior=role and role_children(config,role.id) or 'auto'
    if behavior=='smart' then return 'gradient','smart' end
    if behavior=='shades' then return 'gradient','strict' end
    if behavior=='uniform' or behavior=='independent' then return behavior end
    -- A folder boundary stops policy propagation unless explicitly requested.
    break
    end
  end
  return project_folder_rule(controlling_folder,config)
end
local function children_policy(track,config)
  local ancestor=reaper.GetParentTrack(track)
  if config.project_rules_only then return project_folder_rule(ancestor,config) end
  if ancestor then
    local rule=track_get(ancestor,'children')
    local local_rule=config.style and config.style~='legacy' and rule~='' and rule~='parent'
    if local_rule or rule=='group_gradient' or rule=='named_gradient' then
      local policy,priority=folder_policy(ancestor,config)
      return policy,priority,ancestor
    end
  end
  local owner
  while ancestor do
    if track_get(ancestor,'children_scope')=='all' then owner=ancestor;break end
    ancestor=reaper.GetParentTrack(ancestor)
  end
  if owner then
    local rule,priority=folder_policy(owner,config)
    return rule,priority,owner
  end
  return folder_policy(reaper.GetParentTrack(track),config)
end
function M.folder_default(track)
  local config=M.config()
  local rule,priority=folder_policy(track,config,track)
  if rule=='gradient' and priority=='smart' then return 'smart' end
  if rule=='gradient' and priority=='strict' then return 'shades' end
  return rule
end

function M.folder_rule(track,config)
  return folder_policy(track,config or M.config())
end
function M.gradient_color(rgb,index,count)
  if count<=1 then return rgb end
  -- One continuous tint ramp from the folder color toward a lighter shade.
  -- Use the whole folder length rather than cycling through fixed bands.
  local position=math.max(0,math.min(1,(index-1)/(count-1)))
  local amount=0.40*position
  local function channel(value)
    return math.floor(math.max(0,math.min(255,amount<0 and value*(1+amount) or value+(255-value)*amount))+0.5)
  end
  return (channel((rgb>>16)&255)<<16)|(channel((rgb>>8)&255)<<8)|channel(rgb&255)
end
local function track_name(track)
  local _,name=reaper.GetSetMediaTrackInfo_String(track,'P_NAME','',false)
  return name or ''
end
local function folder_shade_position(track,parent,config,resolved,direct)
  local key=direct and 'direct_shades' or 'folder_shades'
  resolved[key]=resolved[key] or {}
  local sequence=resolved[key][parent]
  if not sequence then
    sequence={count=0};resolved[key][parent]=sequence
    for i=0,reaper.CountTracks(project())-1 do
      local child=reaper.GetTrack(project(),i)
      local owner
      if not direct then owner=select(3,children_policy(child,config)) end
      if (owner or reaper.GetParentTrack(child))==parent then
        sequence.count=sequence.count+1;sequence[child]=sequence.count
      end
    end
  end
  return sequence[track] or 1,sequence.count
end
local function stable_palette_color(track,palette,slot)
  local guid=reaper.GetTrackGUID and reaper.GetTrackGUID(track) or ''
  local number=tonumber(guid:gsub('[^%x]',''):sub(-8),16) or slot or reaper.GetMediaTrackInfo_Value(track,'IP_TRACKNUMBER') or 1
  return palette_swatch(palette,math.max(1,number))
end
local function project_folder_colors(config)
  local palette,seen,folders={}, {}, {}
  for _,rgb in ipairs(M.base_palette(config)) do
    if is_chromatic(rgb) and not seen[rgb] then palette[#palette+1]=rgb;seen[rgb]=true end
  end
  if #palette==0 then palette=M.track_palette(config) end
  for i=0,reaper.CountTracks(project())-1 do
    local track=reaper.GetTrack(project(),i)
    if reaper.GetMediaTrackInfo_Value(track,'I_FOLDERDEPTH')>0 then
      folders[#folders+1]={track=track,guid=reaper.GetTrackGUID and reaper.GetTrackGUID(track) or '',index=i}
    end
  end
  table.sort(folders,function(a,b)
    if a.guid==b.guid then return a.index<b.index end
    return a.guid<b.guid
  end)
  local colors,used,named={},{},{}
  if config.name_colors then
    local roles,musical=M.roles(config),{}
    for _,role in ipairs(roles) do
      if role.group~='Bus' and role.group~='FX Return' then musical[#musical+1]=role end
    end
    for _,entry in ipairs(folders) do
      local name=track_name(entry.track):lower():gsub('%f[%a]drum%f[%A]','drums')
      local role=roles_model.by_id(musical,track_get(entry.track,'role')) or roles_model.detect(name,musical)
      local rgb=role and shared_family_color(role.group,config)
      if rgb then
        colors[entry.track]=rgb;named[entry.track]=true
        if seen[rgb] then used[rgb]=true end
      end
    end
    for _,entry in ipairs(folders) do
      if not colors[entry.track] then
        local name=track_name(entry.track):lower()
        local target=name:find('%f[%a]beats?%f[%A]') and 0xCBB8FF
          or name:find('%f[%a]instruments?%f[%A]') and 0xBAC6AA
        local slot=target and nearest_swatch(palette,target,used)
        if slot then
          local rgb=palette[slot]
          colors[entry.track]=rgb;named[entry.track]=true;used[rgb]=true
        end
      end
    end
  end
  local count=0
  for _ in pairs(used) do count=count+1 end
  for i,entry in ipairs(folders) do
    if not colors[entry.track] then
    if count==#palette then used={};count=0 end
    local best=stable_palette_color(entry.track,palette,i)
    if next(used) then
      local distance=-1
      for _,candidate in ipairs(palette) do
        if not used[candidate] then
          local nearest=math.huge
          for rgb in pairs(used) do nearest=math.min(nearest,color_distance(candidate,rgb)) end
          if nearest>distance then best,distance=candidate,nearest end
        end
      end
    end
    colors[entry.track]=best;used[best]=true;count=count+1
    end
  end
  return colors,named
end
local function folder_palette_color(folder,config,resolved)
  if config.style=='project' then
    resolved=resolved or {}
    if not resolved.folder_colors then resolved.folder_colors,resolved.named_folder_colors=project_folder_colors(config) end
    if resolved.folder_colors[folder] then return resolved.folder_colors[folder],resolved.named_folder_colors[folder] end
  end
  return stable_palette_color(folder,M.base_palette(config))
end

function M.gradient_base(folder,config,color,resolved)
  local base=not (config and config.project_rules_only) and tonumber(track_get(folder,'children_color'))
  if base then return base end
  color=color or reaper.GetTrackColor(folder)
  local r,g,b=reaper.ColorFromNative(color&0xFFFFFF)
  config=config or M.config()
  local rgb=(r<<16)|(g<<8)|b
  if config.style=='project' and config.name_colors and M.is_bus(folder,config) then
    local swatch,named=folder_palette_color(folder,config,resolved)
    if named then return swatch end
  end
  if (config.style=='project' and is_chromatic(rgb)) or (config.style~='project' and (r~=g or r~=b)) then return rgb end
  return folder_palette_color(folder,config,resolved)
end

local function group_gradient(track,parent,config,resolved,direct)
  local base=M.gradient_base(parent,config,resolved[parent],resolved)
  local index,count=folder_shade_position(track,parent,config,resolved,direct)
  return native(M.gradient_color(base,index,count)),'Folder gradient',native(base)
end

assigned_role=function(track,config,roles,for_icons)
  local role=roles_model.by_id(roles,track_get(track,'role'))
  if role then return role,'Assigned role: '..role.name end
  if config.style=='names' or (config.style=='project' and config.name_colors)
      or ((not config.style or config.style=='legacy') and config.roles) or (for_icons and config.role_icons) then
    local detected,word=roles_model.detect(track_name(track),roles)
    if detected then return detected,detected.name..' · matched "'..word..'"' end
    if word then return nil,word end
  end
end

local function detected_color(track,config,roles,role)
  local preset=role_palettes.find(config.role_palette)
  if not preset then return role,role and role.color end
  local buses=roles_model.by_id(roles,'buses')
  if buses and buses.enabled then
    local folder=reaper.GetMediaTrackInfo_Value and (reaper.GetMediaTrackInfo_Value(track,'I_FOLDERDEPTH') or 0)>0
    local track_type=track_get(track,'color_type')
    if track_type=='bus' or (track_type=='' and (folder or ((not role or role.group~='Utility') and roles_model.matches_name(track_name(track),buses)))) then
      return buses,buses.color
    end
  end
  -- Drum instruments often match the Drum bus role by name. A standalone
  -- instrument uses the family color unless its role swatch was customized.
  if role and role.id=='drums' and not role.color_custom then return role,M.family_color('Drums',config) end
  return role,role and role.color
end

local function style_color(track,config,roles,palette,slot,resolved,mode,parent,policy,owner)
  if parent and mode=='inherit' then return resolved[parent] or reaper.GetTrackColor(parent),'Inherited from parent' end
  if mode~='independent' then
    if owner and (policy=='uniform' or policy=='inherit') then return resolved[owner] or reaper.GetTrackColor(owner),'Inherited from parent' end
    if owner and policy=='gradient' then return group_gradient(track,owner,config,resolved) end
    if config.style=='folders' then
      if reaper.GetMediaTrackInfo_Value(track,'I_FOLDERDEPTH')>0 then return native(folder_palette_color(track,config)),'Folder color' end
      if owner and policy=='default_gradient' then return group_gradient(track,owner,config,resolved) end
    elseif config.style=='names' and not M.is_bus(track) then
      local role,reason=assigned_role(track,config,roles)
      if role and role.id~='buses' then return native(role.color),reason,nil,role end
    end
  end
  if config.style=='palette' or mode=='independent' then return native(palette[(slot-1)%#palette+1]),'Palette: '..config.palette end
  return tonumber(track_get(track,'original_color')) or reaper.GetTrackColor(track),'Existing color'
end

function M.effective_color_mode(mode,config)
  local style=config.style
  if style and style~='legacy' and style~='project' then
    if mode=='role' and style~='names' then return 'auto' end
    if mode=='independent' and style~='palette' then return 'auto' end
  end
  return mode
end

local function existing_color(track)
  return tonumber(track_get(track,'original_color')) or reaper.GetTrackColor(track),'Existing color'
end

local function project_color(track,config,roles,palette,slot,resolved,mode,parent,policy,owner)
  if mode=='inherit' and parent then return resolved[parent] or reaper.GetTrackColor(parent),'Inherited from parent' end
  if mode=='independent' then return native(palette_swatch(palette,slot)),'Track palette' end
  if mode=='role' then
    local role=roles_model.by_id(roles,track_get(track,'role')) or roles_model.detect(track_name(track),roles)
    if role and role.color_available then return native(role.color),'Role color: '..role.name,nil,role end
    return existing_color(track)
  end

  local explicit=roles_model.by_id(roles,track_get(track,'role'))
  if explicit and explicit.color_custom then return native(explicit.color),'Role color: '..explicit.name,nil,explicit end

  local kind=M.track_color_type(track,roles)
  if kind=='bus' and config.charcoal_buses then return native(tonumber(config.bus_color,16) or 0x373737),'Bus color' end
  if kind=='fx' and config.fx_colors then return native(tonumber(config.fx_color,16) or 0x626262),'FX channel color' end

  local is_folder=reaper.GetMediaTrackInfo_Value(track,'I_FOLDERDEPTH')>0
  if is_folder then
    if config.folder_header=='original' then return existing_color(track) end
    if config.folder_header=='fixed' then return native(tonumber(config.folder_color,16) or 0x373737),'Folder header color' end
    if config.folder_header=='random' then return native(folder_palette_color(track,config,resolved)),'Folder color' end
  elseif owner then
    if policy=='uniform' or policy=='inherit' then return resolved[owner] or reaper.GetTrackColor(owner),'Inherited from parent' end
    if policy=='named_gradient' and (config.name_colors or track_get(owner,'children')=='named_gradient') then
      local role=roles_model.by_id(roles,track_get(track,'role')) or roles_model.detect(track_name(track),roles)
      if role and role.color_available then return native(role.color),'Track name: '..role.name,nil,role end
    end
    if policy=='named_gradient' or policy=='group_gradient' or policy=='gradient' or policy=='default_gradient' then
      return group_gradient(track,owner,config,resolved)
    end
  end
  if config.name_colors then
    local role,reason=assigned_role(track,config,roles)
    if role and role.color_available then return native(role.color),reason,nil,role end
  end
  if is_folder then return native(folder_palette_color(track,config,resolved)),'Folder color' end
  if config.random_colors then return native(palette_swatch(palette,slot)),'Track palette' end
  return existing_color(track)
end

local function target_color(track,config,roles,palette,slot,resolved,mode_override)
  local mode=M.effective_color_mode(mode_override or track_get(track,'mode'),config)
  local parent=reaper.GetParentTrack(track)
  local policy,priority,scope_owner=children_policy(track,config)
  if mode=='folder_gradient' and parent then return group_gradient(track,parent,config,resolved,true) end
  if config.style=='project' then
    return project_color(track,config,roles,palette,slot,resolved,mode,parent,policy,scope_owner or parent)
  end
  local new_style=config.style and config.style~='legacy'
  if new_style and config.charcoal_buses and mode~='inherit' and mode~='independent' and mode~='role' and M.is_bus(track) then
    return native(0x373737),'Charcoal bus'
  end
  if parent and (policy=='group_gradient' or policy=='named_gradient') and mode~='inherit' and mode~='independent' and mode~='role' then
    if policy=='named_gradient' then
      local role=roles_model.by_id(roles,track_get(track,'role')) or roles_model.detect(track_name(track),roles)
      if role then
        local swatches=automatic_swatches(M.palette(config))
        local rgb=swatches[((role.palette_slot or 1)-1)%#swatches+1]
        return native(rgb),'Track name: '..role.name,nil,role
      end
    end
    return group_gradient(track,scope_owner or parent,config,resolved)
  end
  if new_style and mode~='role' then
    return style_color(track,config,roles,palette,slot,resolved,mode,parent,policy,scope_owner or parent)
  end
  local role,reason=assigned_role(track,config,roles)
  if track_get(track,'role')~='' and role and mode~='inherit' and mode~='independent' then
    return native(role.color),reason,nil,role
  end
  if mode=='role' then
    local detected,word=roles_model.detect(track_name(track),roles)
    if new_style then
      if detected then return native(detected.color),'Detected role color: '..detected.name,nil,detected end
      return tonumber(track_get(track,'original_color')) or reaper.GetTrackColor(track),'Existing color'
    end
    local swatch,rgb=detected_color(track,config,roles,detected)
    if swatch then return native(rgb),'Detected role color: '..swatch.name,nil,swatch end
    reason=word or 'No matching role'
    -- This explicit request bypasses folder treatment, even without a match.
    return native(palette[(slot-1)%#palette+1]),reason..' · unmatched track palette'
  end
  if mode=='inherit' and not parent then
    return native(palette[(slot-1)%#palette+1]),'No parent · unmatched track color'
  end
  local swatch,rgb
  if config.roles and mode~='inherit' and mode~='independent' then
    swatch,rgb=detected_color(track,config,roles,role)
    if swatch~=role then reason=swatch.name..' role color' end
  end
  role=role or swatch
  if mode~='inherit' and mode~='independent' then parent=scope_owner or parent end
  priority=priority or config.child_priority
  local folder_applies=parent and (policy=='inherit' or policy=='uniform' or policy=='gradient')
  local roles_first=priority=='roles' or (priority=='current' and role and role.color_custom)
  if priority=='smart' and role and folder_applies then
    local parent_role=assigned_role(parent,config,roles)
    local buses=policy=='gradient' and role_palettes.find(config.role_palette) and roles_model.by_id(roles,'buses')
    local gray_folder=buses and buses.enabled and (resolved[parent] or reaper.GetTrackColor(parent))==native(buses.color)
    roles_first=(parent_role~=nil and parent_role.group~=role.group) or role.id=='returns' or role.id=='fx' or role.id=='reference'
      or (buses and swatch==buses) or (gray_folder and swatch==role and role.group~='Utility')
  end
  if role and parent and policy~='uniform' and priority~='strict' then
    for id,behavior in (config.role_behaviors or ''):gmatch('([%w_]+):([%w_]+)') do
      if id==role.id then roles_first=behavior=='role' end
      if id==role.id and behavior=='match' then policy='uniform';folder_applies=true;roles_first=false end
      if id==role.id and behavior=='shade' then policy='gradient';folder_applies=true;roles_first=false end
    end
  end
  if policy=='uniform' then roles_first=false end
  if swatch and (not folder_applies or roles_first) then return native(rgb),reason,nil,swatch end
  if parent and (mode=='inherit' or (mode~='independent' and folder_applies)) then
    local parent_color=resolved[parent] or reaper.GetTrackColor(parent)
    if mode~='inherit' and policy=='gradient' then
      local anchor=resolved.bases and resolved.bases[parent] or parent_color
      local r,g,b=56,56,56
      if anchor~=0 then r,g,b=reaper.ColorFromNative(anchor&0xFFFFFF) end
      local base=(r<<16)|(g<<8)|b
      local shade
      if priority=='strict' or not role then
        local index,count=folder_shade_position(track,parent,config,resolved)
        shade=M.gradient_color(base,index,count)
      else shade=role_palettes.shade(base,role.id) end
      return native(shade),priority~='strict' and role and ('Parent color gradient · '..role.name..' shade') or 'Parent color gradient',anchor
    end
    return parent_color,'Inherited from parent'
  end
  if swatch then return native(rgb),reason,nil,swatch end
  local fallback=config.unmatched=='theme' and role_palettes.find(config.role_palette) and 'Role theme · unmatched track color' or ('Palette: '..config.palette)
  if mode~='independent' and mode~='inherit' and reason then fallback=reason..' · '..fallback end
  return native(palette[(slot-1)%#palette+1]),fallback
end

function M.icon_mode(track)
  local _,current=reaper.GetSetMediaTrackInfo_String(track,'P_ICON','',false)
  local last=track_get(track,'last_icon')
  local mode=track_get(track,'icon_mode')
  local valid=track_get(track,'last_icon_valid')
  local owned=valid=='1' or (valid=='' and (last~='' or (mode=='auto' and track_get(track,'original_icon_saved')=='1')))
  local protected=mode=='keep' or (owned and current~=last) or (not owned and current~='' and mode~='auto')
  return protected and 'keep' or 'auto',current
end
local function proposed_icon(track,config,roles)
  local mode,current=M.icon_mode(track)
  if mode=='keep' then return current,true,current end
  local role=assigned_role(track,config,roles,true)
  if config.role_icons and reaper.GetMediaTrackInfo_Value and (reaper.GetMediaTrackInfo_Value(track,'I_FOLDERDEPTH') or 0)>0
      and (config.style=='project' or track_get(track,'color_type')~='') then
    local kind=M.track_color_type(track,config.style=='project' and roles or nil)
    if kind=='bus' then role=roles_model.by_id(roles,'buses')
    elseif kind=='normal' then role={id='folder',icon='@auto'}
    elseif kind=='fx' then role=roles_model.by_id(roles,'returns') end
  end
  local target=config.role_icons and role_icons.resolve(role) or ''
  local explicit_none=config.role_icons and role and role.icon==''
  if target=='' and not explicit_none and track_get(track,'original_icon_saved')=='1' then target=track_get(track,'original_icon') end
  if target~='' and reaper.file_exists and not reaper.file_exists(target) then return current,false,current end
  return target,false,current
end
local function apply_icon(track,config,roles)
  local target,protected,current=proposed_icon(track,config,roles)
  if protected then track_put(track,'icon_mode','keep');return false end
  if current==target then
    track_put(track,'last_icon',target);track_put(track,'last_icon_valid','1');track_put(track,'icon_mode','auto')
    return false
  end
  if track_get(track,'original_icon_saved')=='' then track_put(track,'original_icon',current);track_put(track,'original_icon_saved','1') end
  reaper.GetSetMediaTrackInfo_String(track,'P_ICON',target,true)
  track_put(track,'last_icon',target)
  track_put(track,'last_icon_valid','1')
  track_put(track,'icon_mode','auto')
  return true
end

-- Track metadata moves with the track and survives project save/reload. Slots
-- are allocated once; array position is never used as the color assignment.
function M.tick(force)
  local now=reaper.time_precise()
  if not force and next_poll and now<next_poll then return end
  next_poll=now+0.5
  local proj=project()
  local _,current_filename=reaper.EnumProjects(-1,'');current_filename=current_filename or ''
  local current_guid=reaper.GetProjectGUID and reaper.GetProjectGUID(proj) or ''
  if proj~=observed_project then
    local open={}
    for i=0,1023 do local candidate=reaper.EnumProjects(i,'');if not candidate then break end;open[candidate]=true end
    for candidate in pairs(project_baselines) do if not open[candidate] then project_baselines[candidate]=nil end end
  end
  local config=M.config(proj)
  local preferences=signature(config)
  -- Undo of an explicit settings edit also restores future-project defaults,
  -- even while automation is off or project approval is still pending.
  if proj==observed_project and current_filename==observed_filename and current_guid==observed_guid
      and observed_preferences and preferences~=observed_preferences then remember(proj) end
  observed_project,observed_preferences,observed_filename,observed_guid=proj,preferences,current_filename,current_guid
  -- Check permission before snapshotting settings, marking manual overrides,
  -- assigning colors, or touching icons. Opening a project is read-only.
  if not M.project_allowed(proj) then last_project=nil;last_preferences=nil;return end
  if not config.enabled then
    last_project=nil;last_preferences=nil;return
  end
  local _,filename=reaper.EnumProjects(-1,'')
  if not filename or filename=='' then put(proj,'approved','1') end
  snapshot(proj)
  local change=reaper.GetProjectStateChangeCount(proj)
  if not force and proj==last_project and change==last_change and preferences==last_preferences then return end
  local palette=M.track_palette(config)
  local roles=M.roles(config)
  local tracks={}
  local used_slots={}
  local next_slot=valid_slot(get(proj,'next_slot','1')) or 1
  for i=0,reaper.CountTracks(proj)-1 do
    local t=reaper.GetTrack(proj,i)
    tracks[#tracks+1]=t
    if track_get(t,'mode')~='keep' then
      local slot=track_slot(t)
      if slot then used_slots[slot]=true end
      next_slot=math.max(next_slot,(slot or 0)+1)
    end
  end
  local original_next=next_slot
  local changed=false
  local icons_changed=false
  local resolved={bases={}}
  for _,t in ipairs(tracks) do
    local current=reaper.GetTrackColor(t)
    local mode=track_get(t,'mode')
    local previous=tonumber(track_get(t,'last'))
    local slot=track_slot(t)
    -- Manual edits, including edits outside ReaSpect, become protected. The
    -- explicit "Follow" command clears last before requesting a new color.
    if mode~='keep' and previous and current~=previous then
      track_put(t,'mode','keep');track_put(t,'protect_reason','manual');mode='keep'
    elseif mode~='keep' and not slot and mode=='' and current~=0 and config.protect then
      track_put(t,'mode','keep');track_put(t,'protect_reason','imported');mode='keep'
    end
    if mode~='keep' then
      if track_get(t,'original_color')=='' then track_put(t,'original_color',current) end
      if not slot then slot,next_slot=allocate_slot(next_slot,used_slots);track_put(t,'slot',slot) end
      local target,_,base=target_color(t,config,roles,palette,slot,resolved)
      resolved.bases[t]=base or target
      if target~=current then reaper.SetTrackColor(t,target);changed=true end
      track_put(t,'last',target)
      current=target
    end
    if config.role_icons or track_get(t,'last_icon')~='' or track_get(t,'last_icon_valid')=='1' then icons_changed=apply_icon(t,config,roles) or icons_changed end
    resolved[t]=current
    resolved.bases[t]=resolved.bases[t] or current
  end
  if next_slot~=original_next or get(proj,'next_slot','')=='' then put(proj,'next_slot',next_slot) end
  if icons_changed and reaper.TrackList_AdjustWindows then reaper.TrackList_AdjustWindows(false) end
  if changed or icons_changed then reaper.UpdateArrange() end
  last_project=proj
  last_preferences=signature(config)
  last_change=reaper.GetProjectStateChangeCount(proj)
end

function M.set_config(key,value)
  local proj=project()
  snapshot(proj)
  if key=='role_palette' then
    local config=M.config(proj)
    local from,to=palette_id(config.role_palette),palette_id(value)
    if from~=to then
      local saved=read_color_edits(config.role_color_edits)
      local roles=roles_model.decode(config.roles_data)
      local colors={}
      for _,role in ipairs(roles) do
        if role.color_custom then colors[#colors+1]=('%s=%06X'):format(role.id,role.color) end
      end
      saved[from]={family_bases=config.family_bases,family_gradients=config.family_gradients,colors=table.concat(colors,',')}
      local edits=saved[to]
      saved[to]=nil
      put(proj,'roles_data',apply_color_edits(roles,edits))
      put(proj,'family_bases',edits and edits.family_bases or '')
      put(proj,'family_gradients',edits and edits.family_gradients or '')
      put(proj,'role_color_edits',write_color_edits(saved))
    end
  end
  if (key=='roles' or key=='role_icons') and not M.config(proj).smart_setup then
    local smart=M.smart_config()
    put(proj,'roles',smart.roles and '1' or '0');put(proj,'role_icons',smart.role_icons and '1' or '0');put(proj,'roles_data',smart.roles_data)
  end
  put(proj,key,value)
  if key=='roles' or key=='role_icons' then put(proj,'smart_setup','1') end
  remember(proj)
  M.tick(true)
end
function M.set_custom(hex)
  local colors,message=M.parse_custom(hex)
  if not colors then return false,message end
  local proj=project()
  snapshot(proj)
  -- Commit both settings before scanning, so the old custom palette cannot
  -- flash onto tracks when saving a newly edited palette.
  put(proj,'custom',hex)
  put(proj,'palette','Custom')
  put(proj,'unmatched','separate')
  remember(proj)
  M.tick(true)
  return true
end
function M.use_name_defaults()
  local proj=project();snapshot(proj)
  put(proj,'roles','1');put(proj,'children','independent')
  put(proj,'unmatched','separate');put(proj,'child_priority','smart')
  -- Reset default routing rules, while retaining explicit track/folder choices.
  put(proj,'role_children','');put(proj,'role_behaviors','')
  put(proj,'smart_setup','1')
  remember(proj);M.tick(true)
end
local function apply_selected_colors(tracks)
  local config=M.config()
  local roles,palette=M.roles(config),M.track_palette(config)
  local selected,used,resolved={},{},{bases={}}
  local proj=project()
  local next_slot=valid_slot(get(proj,'next_slot','1')) or 1
  for _,t in ipairs(tracks) do selected[t]=true end
  for i=0,reaper.CountTracks(proj)-1 do
    local slot=track_slot(reaper.GetTrack(proj,i));if slot then used[slot]=true end
  end
  for i=0,reaper.CountTracks(proj)-1 do
    local t=reaper.GetTrack(proj,i)
    local current=reaper.GetTrackColor(t)
    if selected[t] and track_get(t,'mode')~='keep' then
      if track_get(t,'original_color')=='' then track_put(t,'original_color',current) end
      local slot=track_slot(t)
      if not slot then slot,next_slot=allocate_slot(next_slot,used);track_put(t,'slot',slot) end
      local target,_,base=target_color(t,config,roles,palette,slot,resolved)
      reaper.SetTrackColor(t,target);track_put(t,'last',target)
      current=target;resolved.bases[t]=base or target
    end
    resolved[t]=current;resolved.bases[t]=resolved.bases[t] or current
  end
  put(proj,'next_slot',next_slot)
  reaper.UpdateArrange()
end
function M.detect_roles(tracks)
  local config=M.config()
  if config.style~='legacy' then
    for _,track in ipairs(tracks) do track_put(track,'role','') end
    M.tick(true)
    return
  end
  for _,track in ipairs(tracks) do
    local current=reaper.GetTrackColor(track)
    local last=tonumber(track_get(track,'last'))
    if last and last~=current then M.protect(track)
    elseif not track_slot(track) and track_get(track,'mode')=='' and current~=0 and config.protect then
      track_put(track,'mode','keep');track_put(track,'protect_reason','imported')
    end
    track_put(track,'role','')
  end
  apply_selected_colors(tracks)
  M.tick(true)
end
function M.set_modes(tracks,mode)
  -- Explicit opt-in must also claim an existing manually colored track.
  for _,track in ipairs(tracks) do
    track_put(track,'mode',mode=='' and 'auto' or mode)
    track_put(track,'protect_reason',mode=='keep' and 'manual' or '')
    track_put(track,'last','')
  end
  apply_selected_colors(tracks)
  M.tick(true)
end
function M.set_mode(track,mode) M.set_modes({track},mode) end
local function name_assigned_tracks(tracks,base)
  if not base:find('%S') then return end
  local selected,used,unnamed={},{},{}
  for _,track in ipairs(tracks) do selected[track]=true end
  local proj=project()
  for index=0,reaper.CountTracks(proj)-1 do
    local track=reaper.GetTrack(proj,index)
    local name=track_name(track)
    used[name:lower()]=true
    if selected[track] and not name:find('%S') then unnamed[#unnamed+1]=track end
  end
  local suffix=1
  for _,track in ipairs(unnamed) do
    local name=base
    while used[name:lower()] do
      suffix=suffix+1
      name=base..' '..suffix
    end
    reaper.GetSetMediaTrackInfo_String(track,'P_NAME',name,true)
    used[name:lower()]=true
  end
end
function M.assign_role(tracks,id)
  local config=M.config()
  local role=roles_model.by_id(M.roles(config),id)
  if not role then return end
  if config.enabled and config.role_icons and M.project_allowed() then
    for _,track in ipairs(tracks) do
      if M.icon_mode(track)=='keep' then
        track_put(track,'icon_mode','auto')
        track_put(track,'last_icon','')
        track_put(track,'last_icon_valid','0')
      end
    end
  end
  if config.name_assigned_roles then name_assigned_tracks(tracks,role.name) end
  if config.style~='legacy' then
    for _,track in ipairs(tracks) do track_put(track,'role',id) end
    M.tick(true)
    return
  end
  for _,track in ipairs(tracks) do
    if track_get(track,'original_color')=='' then track_put(track,'original_color',reaper.GetTrackColor(track)) end
    track_put(track,'role',id);track_put(track,'mode','auto');track_put(track,'protect_reason','');track_put(track,'last','')
    -- Explicit assignment authorizes these selected tracks only, without
    -- granting background automation permission for the whole project.
    reaper.SetTrackColor(track,native(role.color));track_put(track,'last',native(role.color))
  end
  reaper.UpdateArrange()
  M.tick(true)
end
function M.save_roles(roles,enabled,icons)
  local proj=project();snapshot(proj)
  local config=M.config(proj)
  for _,r in ipairs(roles) do
    if r.color_custom==false and r.color~=M.role_palette_color(config,r) then r.color_custom=true end
  end
  put(proj,'roles_data',roles_model.encode(roles))
  put(proj,'roles',enabled and '1' or '0')
  put(proj,'role_icons',icons and '1' or '0')
  put(proj,'smart_setup','1')
  remember(proj);M.tick(true)
end
local function manual_override(track)
  local previous=tonumber(track_get(track,'last'))
  return track_get(track,'protect_reason')=='manual' or (previous and reaper.GetTrackColor(track)~=previous)
end
local function set_role_colors(selected,rgb,use_palette)
  local config=M.config()
  local roles=M.roles(config)
  for _,role in ipairs(roles) do
    if selected[role.id] then
      role.color=use_palette and M.role_palette_color(config,role) or (type(rgb)=='table' and rgb[role.id] or rgb)
      role.color_custom=not use_palette
    end
  end
  if M.project_allowed() and config.enabled and (config.style=='names' or config.style=='legacy'
      or (config.style=='project' and config.name_colors)) then
    local proj=project()
    for i=0,reaper.CountTracks(proj)-1 do
      local track=reaper.GetTrack(proj,i)
      local matched=assigned_role(track,config,roles)
      -- Imported-color protection must not silently swallow an explicit role
      -- color edit. Later manual track choices remain protected.
      if matched and selected[matched.id] and track_get(track,'mode')=='keep' and not manual_override(track) then
        track_put(track,'mode','auto');track_put(track,'protect_reason','');track_put(track,'last','')
      end
    end
  end
  M.save_roles(roles,config.roles,config.role_icons)
end
function M.set_role_color(id,rgb,use_palette)
  local proj=project()
  local config=M.config(proj)
  if config.style=='project' then
    snapshot(proj)
    local override=not use_palette and ('#%06X'):format(rgb&0xFFFFFF) or nil
    put(proj,'role_swatches',update_mapping(config.role_swatches,id,override))
    remember(proj);M.tick(true)
    return
  end
  set_role_colors({[id]=true},rgb,use_palette)
end
function M.set_role_swatch(id,slot)
  local proj=project();snapshot(proj)
  local config=M.config(proj)
  put(proj,'role_swatches',update_mapping(config.role_swatches,id,valid_slot(slot)))
  set_role_colors({[id]=true},nil,true)
end
function M.family_color(group,config)
  config=palette_config(config or M.config())
  if config.style=='project' then return shared_family_color(group,config) end
  for name,hex in config.family_bases:gmatch('([^\n=]+)=(%x%x%x%x%x%x)') do
    if name==group then return tonumber(hex,16) end
  end
  local preset=role_palettes.find(config.role_palette)
  if preset and preset.colors[group] then return preset.colors[group] end
  if group=='Custom' then return preset and preset.fallback[1] or M.palette(config)[1] end
  for _,role in ipairs(M.roles(config)) do if role.group==group then return M.role_palette_color(config,role) end end
end
function M.set_role_group_swatch(group,slot)
  local proj=project();snapshot(proj)
  local config=M.config(proj)
  if config.style=='project' then
    local palette=M.palette(config)
    local rgb=slot and palette[slot]
    if slot and not rgb then return end
    if group=='Bus' or group=='FX Return' then
      if rgb then M.set_config(group=='Bus' and 'bus_color' or 'fx_color',('%06X'):format(rgb)) end
      return
    end
    local selection=valid_slot(slot)
    local custom
    if selection and selection>#project_base_swatches(M.base_palette(config)) then
      selection=nil
      custom=('%06X'):format(rgb)
    end
    put(proj,'family_swatches',update_mapping(config.family_swatches,family_key(config,group),selection))
    put(proj,'project_family_colors',update_mapping(config.project_family_colors,group,custom))
    remember(proj);M.tick(true)
    return
  end
  put(proj,'family_bases',update_mapping(config.family_bases,group,nil))
  put(proj,'family_swatches',update_mapping(config.family_swatches,group,valid_slot(slot)))
  remember(proj);M.tick(true)
end
function M.set_role_group_color(group,rgb)
  local proj=project();snapshot(proj)
  local config=M.config(proj)
  if config.style=='project' then
    local hex=('%06X'):format(rgb&0xFFFFFF)
    if group=='Bus' or group=='FX Return' then
      M.set_config(group=='Bus' and 'bus_color' or 'fx_color',hex)
    else
      put(proj,'project_family_colors',update_mapping(config.project_family_colors,group,hex))
      remember(proj);M.tick(true)
    end
    return
  end
  local bases={}
  for name,hex in M.config().family_bases:gmatch('([^\n=]+)=(%x%x%x%x%x%x)') do if name~=group then bases[#bases+1]=name..'='..hex end end
  bases[#bases+1]=group..'='..string.format('%06X',rgb)
  put(proj,'family_bases',table.concat(bases,'\n'))
  local selected={}
  for _,r in ipairs(M.roles()) do if r.group==group and not r.color_custom then selected[r.id]=true end end
  set_role_colors(selected,nil,true)
end
function M.group_gradient(group)
  local config=M.config()
  for name in config.family_gradients:gmatch('[^,]+') do
    if name==group then return true end
    if name=='!'..group then return false end
  end
  local preset=role_palettes.find(config.role_palette)
  return preset~=nil and preset.colors[group]~=nil
end
function M.set_role_family_mode(group,mode)
  local proj=project();snapshot(proj)
  local groups={}
  for name in M.config(proj).family_gradients:gmatch('[^,]+') do
    if name~=group and name~='!'..group then groups[#groups+1]=name end
  end
  if mode=='gradient' then groups[#groups+1]=group end
  if mode=='same' then groups[#groups+1]='!'..group end
  put(proj,'family_gradients',table.concat(groups,','))
  remember(proj);M.tick(true)
end
function M.set_all_role_family_modes(mode)
  if mode~='same' and mode~='gradient' then return end
  local proj=project();snapshot(proj)
  local groups,seen={},{}
  for _,role in ipairs(M.roles(M.config(proj))) do
    if not seen[role.group] then
      seen[role.group]=true
      groups[#groups+1]=mode=='same' and '!'..role.group or role.group
    end
  end
  put(proj,'family_gradients',table.concat(groups,','))
  remember(proj);M.tick(true)
end
function M.set_group_gradient(group,on)
  local config=M.config()
  local base
  if on and not role_palettes.find(config.role_palette) then
    local existing=false
    for name in config.family_bases:gmatch('([^\n=]+)=%x%x%x%x%x%x') do if name==group then existing=true end end
    if not existing then base=M.family_color(group) end
  end
  local groups={}
  for name in config.family_gradients:gmatch('[^,]+') do if name~=group and name~='!'..group then groups[#groups+1]=name end end
  groups[#groups+1]=on and group or '!'..group
  local proj=project();snapshot(proj);put(proj,'family_gradients',table.concat(groups,','))
  if base then M.set_role_group_color(group,base) else remember(proj);M.tick(true) end
end
function M.reset_role_colors()
  local proj=project();snapshot(proj);put(proj,'family_gradients','');put(proj,'family_bases','')
  if M.config(proj).style=='project' then
    put(proj,'role_swatches','');put(proj,'family_swatches','');put(proj,'project_family_colors','')
  end
  local selected={};for _,r in ipairs(M.roles()) do selected[r.id]=true end
  set_role_colors(selected,nil,true)
end
function M.reset_role_group(group)
  local proj=project();snapshot(proj)
  local config=M.config(proj)
  local groups={}
  for name in M.config().family_gradients:gmatch('[^,]+') do
    if name~=group and name~='!'..group then groups[#groups+1]=name end
  end
  put(proj,'family_gradients',table.concat(groups,','))
  local bases={}
  for name,hex in M.config().family_bases:gmatch('([^\n=]+)=(%x%x%x%x%x%x)') do if name~=group then bases[#bases+1]=name..'='..hex end end
  put(proj,'family_bases',table.concat(bases,'\n'))
  local selected,swatches={},config.role_swatches
  for _,r in ipairs(M.roles()) do
    if r.group==group then
      selected[r.id]=true
      if config.style=='project' then swatches=update_mapping(swatches,r.id,nil) end
    end
  end
  if config.style=='project' then
    put(proj,'family_swatches',update_mapping(config.family_swatches,family_key(config,group),nil))
    put(proj,'project_family_colors',update_mapping(config.project_family_colors,group,nil))
    put(proj,'role_swatches',swatches)
    if group=='Bus' then put(proj,'bus_color','373737') end
    if group=='FX Return' then put(proj,'fx_color','626262') end
  end
  set_role_colors(selected,nil,true)
end
function M.role_behavior(id)
  for role,behavior in M.config().role_behaviors:gmatch('([%w_]+):([%w_]+)') do if role==id then return behavior end end
  return 'auto'
end
function M.set_role_behavior(id,behavior)
  if behavior~='auto' and behavior~='folder' and behavior~='role' and behavior~='match' and behavior~='shade' then return end
  local values={}
  for role,value in M.config().role_behaviors:gmatch('([%w_]+):([%w_]+)') do if role~=id then values[#values+1]=role..':'..value end end
  if behavior~='auto' then values[#values+1]=id..':'..behavior end
  M.set_config('role_behaviors',table.concat(values,','))
end
function M.role_children(id) return role_children(M.config(),id) end
function M.set_role_children(id,behavior)
  if behavior~='auto' and behavior~='smart' and behavior~='uniform' and behavior~='shades' and behavior~='independent' then return end
  local config=M.config()
  local values,legacy={},{}
  for role,value in (config.role_children or ''):gmatch('([%w_]+):([%w_]+)') do if role~=id then values[#values+1]=role..':'..value end end
  values[#values+1]=id..':'..behavior
  for role,value in (config.role_behaviors or ''):gmatch('([%w_]+):([%w_]+)') do if role~=id then legacy[#legacy+1]=role..':'..value end end
  M.set_config('role_behaviors',table.concat(legacy,','))
  M.set_config('role_children',table.concat(values,','))
end
function M.clear_role_folder_rules()
  local proj=project();snapshot(proj)
  put(proj,'role_children','');put(proj,'role_behaviors','')
  remember(proj);M.tick(true)
end
function M.apply_project(replace_existing,replace_manual,style,project_rules_only)
  local proj=project();snapshot(proj)
  if style then put(proj,'style',style) end
  local smart=M.smart_config();put(proj,'roles',smart.roles and '1' or '0');put(proj,'role_icons',smart.role_icons and '1' or '0');put(proj,'roles_data',smart.roles_data)
  put(proj,'smart_setup','1')
  for i=0,reaper.CountTracks(proj)-1 do
    local track=reaper.GetTrack(proj,i)
    local manual=manual_override(track)
    if project_rules_only then
      track_put(track,'children','');track_put(track,'children_scope','');track_put(track,'children_color','')
      if not manual and track_get(track,'mode')~='keep' then track_put(track,'mode','auto') end
    end
    if not manual or replace_manual then
      local current=reaper.GetTrackColor(track)
      if replace_existing or (replace_manual and manual) then
        if track_get(track,'original_color')=='' then track_put(track,'original_color',current) end
        if manual or track_get(track,'mode')=='keep' or track_get(track,'mode')=='' then track_put(track,'mode','auto') end
        track_put(track,'protect_reason','');track_put(track,'last','')
      elseif current~=0 and (track_get(track,'last')=='' or track_get(track,'mode')=='keep') then
        track_put(track,'mode','keep');track_put(track,'protect_reason','imported');track_put(track,'last','')
      elseif current==0 and track_get(track,'mode')=='keep' and track_get(track,'protect_reason')=='imported' then
        track_put(track,'mode','auto');track_put(track,'protect_reason','');track_put(track,'last','')
      end
    end
  end
  put(proj,'approved','1');put(proj,'enabled','1');put(proj,'protect','1')
  persistence.set('auto_colors_replace_existing',replace_existing and '1' or '0')
  remember(proj);M.tick(true)
end
function M.enable_smart()
  local proj=project();snapshot(proj)
  if not M.config(proj).smart_setup then
    local smart=M.smart_config()
    put(proj,'roles','1');put(proj,'role_icons','1');put(proj,'roles_data',smart.roles_data)
    put(proj,'smart_setup','1')
  end
  put(proj,'enabled','1');remember(proj);M.tick(true)
end
function M.enable_style(style)
  local proj=project();snapshot(proj)
  put(proj,'style',style);put(proj,'enabled','1')
  remember(proj);M.tick(true)
end
function M.preview(config,replace_existing,replace_manual,project_rules_only)
  config=palette_config(config or M.config())
  if project_rules_only then
    config=setmetatable({project_rules_only=true},{__index=config})
  end
  local roles=M.roles(config);local palette=M.track_palette(config)
  local rows,resolved={},{bases={}}
  local proj=project()
  local next_slot=valid_slot(get(proj,'next_slot','1')) or 1
  local used_slots={}
  for i=0,reaper.CountTracks(proj)-1 do
    local track=reaper.GetTrack(proj,i)
    local reclaim_blank=replace_existing==false and reaper.GetTrackColor(track)==0
      and track_get(track,'mode')=='keep' and track_get(track,'protect_reason')=='imported'
    if track_get(track,'mode')~='keep' or (replace_existing and not manual_override(track))
        or (replace_manual and manual_override(track)) or reclaim_blank then
      local slot=track_slot(track)
      if slot then used_slots[slot]=true end
      next_slot=math.max(next_slot,(slot or 0)+1)
    end
  end
  for i=0,reaper.CountTracks(proj)-1 do
    local track=reaper.GetTrack(proj,i);local current=reaper.GetTrackColor(track)
    local slot=track_slot(track)
    local previous=tonumber(track_get(track,'last'))
    local protected=track_get(track,'mode')=='keep' or (previous and current~=previous)
      or (not slot and track_get(track,'mode')=='' and current~=0 and config.protect)
    local mode_override
    if replace_manual and manual_override(track) then
      protected=false;mode_override='auto'
    elseif replace_existing~=nil then
      if replace_existing and not manual_override(track) then
        protected=false
        if track_get(track,'mode')=='keep' or track_get(track,'mode')=='' then mode_override='auto' end
      elseif not replace_existing and current~=0 and (track_get(track,'last')=='' or track_get(track,'mode')=='keep') then protected=true end
      if not replace_existing and current==0 and track_get(track,'mode')=='keep' and track_get(track,'protect_reason')=='imported' then
        protected=false;mode_override='auto'
      end
    end
    if not slot then
      if protected then slot=valid_slot(next_slot) or 1 else slot,next_slot=allocate_slot(next_slot,used_slots) end
    end
    if project_rules_only and not protected then mode_override='auto' end
    local target,reason,base=target_color(track,config,roles,palette,slot,resolved,mode_override)
    if protected then target=current;base=current;reason='Manual / protected color' end
    resolved[track]=target
    resolved.bases[track]=base or target
    local icon,_,current_icon=proposed_icon(track,config,roles)
    local matched=assigned_role(track,config,roles)
    if M.effective_color_mode(track_get(track,'mode'),config)=='role' and track_get(track,'role')=='' then
      matched=roles_model.detect(track_name(track),roles)
    end
    rows[#rows+1]={track=track,name=track_name(track),color=target,reason=reason,changed=target~=current,
      icon=icon,icon_changed=icon~=current_icon,group=protected and 'Protected' or (matched and matched.group or 'Unmatched')}
  end
  return rows
end
function M.restore()
  local proj=project();snapshot(proj)
  put(proj,'enabled','0')
  for i=0,reaper.CountTracks(proj)-1 do
    local t=reaper.GetTrack(proj,i);local original=tonumber(track_get(t,'original_color'))
    if original then
      reaper.SetTrackColor(t,original);track_put(t,'mode','keep');track_put(t,'protect_reason','imported')
      track_put(t,'last','');track_put(t,'original_color','')
    end
    if track_get(t,'original_icon_saved')=='1' then
      reaper.GetSetMediaTrackInfo_String(t,'P_ICON',track_get(t,'original_icon'),true)
      track_put(t,'icon_mode','keep');track_put(t,'last_icon','');track_put(t,'last_icon_valid','0');track_put(t,'original_icon_saved','')
    end
  end
  remember(proj)
  if reaper.TrackList_AdjustWindows then reaper.TrackList_AdjustWindows(false) end
  reaper.UpdateArrange()
end
function M.protect_icon(track) track_put(track,'icon_mode','keep');track_put(track,'last_icon','');track_put(track,'last_icon_valid','0') end
function M.resume_icons(tracks)
  for _,t in ipairs(tracks) do track_put(t,'icon_mode','auto');track_put(t,'last_icon','');track_put(t,'last_icon_valid','0') end
  M.tick(true)
end
local function apply_folder_choices(folders,replace_manual)
  local config=M.config()
  local targets,selected={},{}
  for _,folder in ipairs(folders) do selected[folder]=track_get(folder,'children_scope')=='all' end
  for i=0,reaper.CountTracks(project())-1 do
    local t=reaper.GetTrack(project(),i)
    local parent=reaper.GetParentTrack(t)
    local folder=selected[parent]~=nil and parent or nil
    local ancestor=parent
    while not folder and ancestor do
      if selected[ancestor] then folder=ancestor end
      ancestor=reaper.GetParentTrack(ancestor)
    end
    if folder and (replace_manual or not manual_override(t)) then
      local policy,_,scope_owner=children_policy(t,config)
      local scope_parent=scope_owner and reaper.GetParentTrack(scope_owner)
      while scope_parent and scope_parent~=folder do scope_parent=reaper.GetParentTrack(scope_parent) end
      if not scope_parent then
        -- Rejoin the folder treatment while retaining role identity for icons.
        if policy=='uniform' or policy=='gradient' or policy=='independent' or policy=='group_gradient'
            or policy=='named_gradient' or policy=='default_gradient' then
          track_put(t,'mode','auto');track_put(t,'protect_reason','');track_put(t,'last','')
        end
        targets[#targets+1]=t
      end
    end
  end
  apply_selected_colors(targets)
end
function M.set_children_for_folders(folders,rule,replace_manual)
  for _,folder in ipairs(folders) do track_put(folder,'children',rule) end
  if replace_manual==nil then replace_manual=rule=='group_gradient' end
  apply_folder_choices(folders,replace_manual)
  M.tick(true)
end
function M.set_children(track,rule) M.set_children_for_folders({track},rule) end
function M.set_gradient_color(folders,rgb)
  for _,folder in ipairs(folders) do track_put(folder,'children_color',rgb or '') end
  M.set_children_for_folders(folders,'group_gradient')
end
function M.set_children_scope(tracks,include)
  for _,track in ipairs(tracks) do track_put(track,'children_scope',include and 'all' or '') end
  apply_folder_choices(tracks)
  M.tick(true)
end
function M.set_color_type(tracks,track_type)
  for _,track in ipairs(tracks) do track_put(track,'color_type',track_type) end
  M.tick(true)
end
function M.protect(track)
  -- Called inside the manual color edit's undo block, even while disabled.
  track_put(track,'mode','keep')
  track_put(track,'protect_reason','manual')
  track_put(track,'last','')
end
function M.set_manual_colors(tracks,color)
  for _,track in ipairs(tracks) do
    M.protect(track)
    reaper.SetTrackColor(track,color)
  end
  M.tick(true)
  reaper.UpdateArrange()
end
function M.redistribute()
  local proj=project()
  for i=0,reaper.CountTracks(proj)-1 do
    local t=reaper.GetTrack(proj,i)
    if manual_override(t) then track_put(t,'mode','keep');track_put(t,'protect_reason','manual') end
    if track_get(t,'mode')~='keep' then
      if track_get(t,'mode')=='' then track_put(t,'mode','auto') end
      track_put(t,'slot','');track_put(t,'last','')
    end
  end
  put(proj,'next_slot',1)
  M.tick(true)
end
function M.color_source(track,config,roles,allowed,resolved)
  config=config or M.config()
  local current=reaper.GetTrackColor(track)
  local last=tonumber(track_get(track,'last'))
  if track_get(track,'mode')=='keep' or (last and last~=current) then
    local manual=track_get(track,'protect_reason')=='manual' or (last and last~=current)
    return {label=manual and 'Manual color' or 'Existing color',kind='track',track=track}
  end
  if allowed==nil then allowed=M.project_allowed() end
  if not allowed or (not config.enabled and not last) then
    return {label='Existing color',kind='track',track=track}
  end
  if not track_slot(track) and track_get(track,'mode')=='' and current~=0 and config.protect then
    return {label='Existing color',kind='track',track=track}
  end
  roles=roles or M.roles(config)
  local _,reason,_,swatch=target_color(track,config,roles,M.track_palette(config),track_slot(track) or 1,resolved or {})
  local parent=reaper.GetParentTrack(track)
  if parent and (reason=='Inherited from parent' or reason=='Folder gradient' or reason:find('Parent color gradient',1,true)) then
    local _,_,owner=children_policy(track,config)
    local mode=M.effective_color_mode(track_get(track,'mode'),config)
    if mode~='inherit' and mode~='folder_gradient' then parent=owner or parent end
    local name=track_name(parent);if name=='' then name='Unnamed folder' end
    return {label=name..(reason=='Inherited from parent' and ' · folder color' or ' · folder gradient'),kind='folder',track=parent}
  end
  if swatch then
    if config.style~='project' and reason:match('^Track name: ') then return {label=reason..' · swatch palette',kind='palette'} end
    return {label=swatch.name..' role color',kind='role',role=swatch}
  end
  if reason=='Existing color' or reason=='Charcoal bus' or reason=='Folder color' or reason=='Folder header color'
      or reason=='Bus color' or reason=='FX channel color' then
    return {label=reason,kind='track',track=track}
  end
  return {label='Track palette',kind='palette'}
end
function M.role_label(track,config,roles)
  config=config or M.config()
  roles=roles or M.roles(config)
  local id=track_get(track,'role')
  local role=roles_model.by_id(roles,id)
  if role then return 'Role: '..role.name..' (assigned)' end
  if id~='' then return 'Role: unavailable (assigned)' end
  if config.style=='names' or (config.style=='project' and config.name_colors) or (config.style=='legacy' and config.roles) or config.role_icons
      or M.effective_color_mode(track_get(track,'mode'),config)=='role' then
    local detected=roles_model.detect(track_name(track),roles)
    if detected then return 'Role: '..detected.name..' (detected)' end
  end
  return 'Role: None'
end
function M.status(track)
  local config=M.config()
  if not M.project_allowed() then return 'Auto colors paused · This saved project needs your permission' end
  if not config.enabled then return 'Auto colors: off for this project' end
  local mode=track_get(track,'mode')
  if mode=='keep' then
    return track_get(track,'protect_reason')=='manual' and 'Manual color protected · Follow automatic colors to resume'
      or 'Existing color preserved · Follow automatic colors to resume'
  end
  local _,reason=target_color(track,config,M.roles(config),M.track_palette(config),track_slot(track) or 1,{})
  return 'Auto: '..reason
end
return M
