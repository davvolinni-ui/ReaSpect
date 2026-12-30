local M={}
local r=reaper
local prefs=require('ReaSpect.core.persistence')
local cached,draft
local function lookup(key)
  if not key or not key:match('^_[%w_]+$') or not r.NamedCommandLookup then return end
  local id=r.NamedCommandLookup(key)
  local section=r.SectionFromUniqueID and r.SectionFromUniqueID(0)
  if id and id>0 and section and r.kbd_getTextFromCmd then
    local title=r.kbd_getTextFromCmd(id,section)
    if title and title~='' then return id,title end
  end
end

-- Match the script file, excluding wrappers such as "Open ReaRoll.lua".
-- Prefer an installed Scripts-relative copy over a developer checkout.
local function discover()
  if not r.GetResourcePath then return end
  local root=r.GetResourcePath()
  local f=io.open(root..'/reaper-kb.ini','r')
  if not f then return end
  local candidate
  for line in f:lines() do
    local key,path=line:match('^SCR%s+%d+%s+0%s+(RS[%w_]+)%s+".-"%s+(.+)$')
    if key then
      path=path:gsub('^"',''):gsub('"$',''):gsub('\\','/')
      if (path:match('[^/]+$') or ''):lower()=='rearoll.lua' then
        local relative=not (path:match('^%a:/') or path:match('^/'))
        local file=relative and root..'/Scripts/'..path or path
        if r.file_exists(file) and lookup('_'..key) then
          candidate='_'..key
          if relative then break end
        end
      end
    end
  end
  f:close()
  return candidate
end

function M.resolve()
  local mode=prefs.get('piano_roll','ReaRoll')
  if mode=='ReaRoll' then
    if cached==nil then cached=discover() or false end
    return lookup(cached)
  elseif mode=='Custom' then
    return lookup(prefs.get('piano_action',''))
  end
end

function M.draw(ctx)
  local mode=prefs.get('piano_roll','ReaRoll')
  if r.ImGui_BeginCombo(ctx,'Piano roll',mode) then
    for _,name in ipairs({'ReaRoll','REAPER','Custom'}) do
      if r.ImGui_Selectable(ctx,name,name==mode) then
        mode=name
        prefs.set('piano_roll',name)
        cached=nil
      end
    end
    r.ImGui_EndCombo(ctx)
  end
  if mode=='REAPER' then return end
  if mode=='Custom' then
    r.ImGui_TextWrapped(ctx,'Paste the named command ID of a Main action that opens your MIDI editor.')
    draft=draft or prefs.get('piano_action','')
    local changed,value=r.ImGui_InputText(ctx,'Action ID',draft)
    if changed then draft=value:match('^%s*(.-)%s*$') end
    local id,title=lookup(draft)
    if id then
      if r.ImGui_Button(ctx,'Use action') then prefs.set('piano_action',draft) end
      r.ImGui_TextWrapped(ctx,title)
    else
      r.ImGui_TextWrapped(ctx,'Enter a valid Main action ID beginning with _.')
    end
  elseif r.ImGui_Button(ctx,'Rescan for ReaRoll') then cached=nil end
  local id,title=M.resolve()
  r.ImGui_TextWrapped(ctx,id and ('Using '..title) or 'Unavailable. Using the built-in MIDI editor.')
end
return M
