local font_file=require('ReaSpect.core.font_file')
local M={}
local scan,faces
local extensions={ttf=true,otf=true,ttc=true,otc=true}

local function font_directories()
  local platform=reaper.GetOS and reaper.GetOS() or ''
  local home=os.getenv('HOME')
  local dirs={}
  local function add(root,suffix)
    if root and root~='' then dirs[#dirs+1]=root..suffix end
  end
  if platform:match('^Win') then
    add(os.getenv('LOCALAPPDATA'),'/Microsoft/Windows/Fonts')
    add(os.getenv('SystemRoot') or os.getenv('WINDIR'),'/Fonts')
  elseif platform:match('^OSX') or platform:match('^macOS') then
    add(home,'/Library/Fonts')
    dirs[#dirs+1]='/Library/Fonts'
    dirs[#dirs+1]='/System/Library/Fonts'
  else
    local data_home=os.getenv('XDG_DATA_HOME')
    local data_dirs=os.getenv('XDG_DATA_DIRS')
    if not data_home or data_home=='' then data_home=home and home..'/.local/share' end
    if not data_dirs or data_dirs=='' then data_dirs='/usr/local/share:/usr/share' end
    add(data_home,'/fonts')
    add(home,'/.fonts')
    for root in data_dirs:gmatch('[^:]+') do
      add(root,'/fonts')
    end
  end
  return dirs
end

local function font_paths(roots)
  return coroutine.wrap(function()
    if not reaper.EnumerateFiles then return end
    local function walk(path,depth)
      reaper.EnumerateFiles(path,-1)
      local index=0
      while true do
        local name=reaper.EnumerateFiles(path,index)
        if not name then break end
        if extensions[name:lower():match('%.([^.]*)$')] then coroutine.yield(path..'/'..name) end
        index=index+1
      end
      if depth==0 or not reaper.EnumerateSubdirectories then return end
      reaper.EnumerateSubdirectories(path,-1)
      index=0
      while true do
        local name=reaper.EnumerateSubdirectories(path,index)
        if not name then break end
        if name~='.' and name~='..' then walk(path..'/'..name,depth-1) end
        index=index+1
      end
    end
    for _,root in ipairs(roots) do walk(root,6) end
  end)
end

local function normalize(text)
  return (text or ''):lower():gsub('[_.%-]',' '):gsub('%s+',' '):match('^%s*(.-)%s*$')
end

function M.refresh(roots)
  faces={}
  scan=font_paths(roots or font_directories())
end

function M.step()
  if not faces then M.refresh() end
  if not scan then return false end
  -- Read only a few font files per frame while the picker is open.
  for _=1,12 do
    local path=scan()
    if not path then scan=nil;return false end
    for _,variant in ipairs(font_file.variants(path) or {}) do
      local label=variant.family..' '..variant.style
      local key=normalize(label)
      local prior=faces[key]
      if not prior or (prior.path==path and prior.default_axes and not variant.default_axes) then
        local family=normalize(variant.family)
        local regular=normalize(variant.style)=='regular'
        local full=normalize(variant.full_name)
        local postscript=normalize(variant.postscript_name)
        faces[key]={path=path,index=variant.index,label=label,key=key,regular=regular,family=family,
          full=full,postscript=postscript,default_axes=variant.default_axes,
          search=table.concat({key,full,postscript},' ')}
      end
    end
  end
  return true
end

function M.search(query)
  local key=normalize(query)
  local words={}
  for word in key:gmatch('%S+') do words[#words+1]=word end
  local results={}
  local exact
  for _,face in pairs(faces or {}) do
    local matches=true
    for _,word in ipairs(words) do
      if not face.search:find(word,1,true) then matches=false;break end
    end
    if matches then results[#results+1]=face end
  end
  table.sort(results,function(a,b)
    if a.family~=b.family then return a.family<b.family end
    if a.regular~=b.regular then return a.regular end
    return a.key<b.key
  end)
  local ambiguous=false
  for _,face in ipairs(results) do
    if face.key==key then return results,face end
    if key~='' and (face.full==key or face.postscript==key or (face.regular and face.family==key)) then
      if exact then ambiguous=true else exact=face end
    end
  end
  return results,not ambiguous and exact or nil
end

return M
