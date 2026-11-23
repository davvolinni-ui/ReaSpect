local M = {}

local function slice(data,offset,length)
  if offset+length<=#data then return data:sub(offset+1,offset+length) end
end

local function utf16be(data)
  if #data%2~=0 then return end
  local chars={}
  local pos=1
  while pos<=#data do
    local code
    code,pos=string.unpack('>I2',data,pos)
    if code>=0xD800 and code<=0xDBFF then
      if pos+1>#data then return end
      local low
      low,pos=string.unpack('>I2',data,pos)
      if low<0xDC00 or low>0xDFFF then return end
      code=0x10000+((code-0xD800)<<10)+(low-0xDC00)
    elseif code>=0xDC00 and code<=0xDFFF then
      return
    end
    chars[#chars+1]=utf8.char(code)
  end
  return table.concat(chars)
end

local function names(data)
  local out,priority={},{}
  if not data or #data<6 then return out end
  local _,count,storage=string.unpack('>I2I2I2',data)
  if storage<6+count*12 or storage>#data then return out end
  for i=0,count-1 do
    local platform,encoding,language,id,length,offset=string.unpack('>I2I2I2I2I2I2',data,7+i*12)
    local text=slice(data,storage+offset,length)
    if text then
      local rank
      if platform==0 then
        text,rank=utf16be(text),2
      elseif platform==3 and (encoding==0 or encoding==1 or encoding==10) then
        text,rank=utf16be(text),(language&0x3FF)==9 and 3 or 1
      elseif platform==1 and encoding==0 and not text:find('[^ -~]') then
        rank=1
      end
      if rank and text and rank>(priority[id] or 0) then
        text=text:gsub('%c',' '):match('^%s*(.-)%s*$')
        if text~='' then out[id],priority[id]=text,rank end
      end
    end
  end
  return out
end

local function table_directory(read,size,offset)
  local header=read(offset,12)
  if not header then return end
  local signature,count=string.unpack('>c4I2',header)
  if signature~='\0\1\0\0' and signature~='OTTO' and signature~='true' then return end
  local directory=read(offset+12,count*16)
  if not directory then return end
  local tables={}
  for i=0,count-1 do
    local tag,_,start,length=string.unpack('>c4I4I4I4',directory,1+i*16)
    if start+length>size then return end
    tables[tag]={start,length}
  end
  if tables.head and tables.maxp and tables.cmap then return tables end
end

local function add_instances(choices,data,face,names_by_id,family,prefix)
  if not data or #data<16 then return end
  local major,_,axis_offset,_,axes,axis_size,count,instance_size=string.unpack('>I2I2I2I2I2I2I2I2',data)
  local instances=axis_offset+axes*axis_size
  if major~=1 or axis_offset<16 or axis_size<20 or instance_size<4+4*axes
      or instances+count*instance_size>#data then return end
  -- FreeType reserves the low 16 bits for the face and bits 16–30 for
  -- a one-based named instance. Instance zero uses the font's default axes.
  for i=1,math.min(count,0x7FFF) do
    local name_id=string.unpack('>I2',data,instances+1+(i-1)*instance_size)
    local style=names_by_id[name_id] or ('Variant '..i)
    choices[#choices+1]={index=face|(i<<16),label=prefix..style,family=family,style=style}
  end
end

local function read_variants(file)
  local size=file:seek('end') or 0
  local function read(offset,length)
    if offset+length>size or not file:seek('set',offset) then return end
    local data=file:read(length)
    if data and #data==length then return data end
  end
  local header=read(0,12)
  if not header then return nil,'This file is not a supported OpenType font.' end
  local collection=header:sub(1,4)=='ttcf'
  local count=collection and string.unpack('>I4',header,9) or 1
  local offsets=collection and count<=0x10000 and read(12,count*4)
  if collection and not offsets then
    return nil,'The font collection is invalid.'
  end
  local choices={}
  for face=0,count-1 do
    local offset=collection and string.unpack('>I4',offsets,1+face*4) or 0
    local tables=table_directory(read,size,offset)
    if not tables then return nil,'This file is not a supported OpenType font.' end
    -- String storage and offsets in the name table are 16-bit.
    local labels=names(tables.name and read(tables.name[1],math.min(tables.name[2],3*0xFFFF)))
    local family=labels[16] or labels[1] or ('Face '..(face+1))
    local style=labels[17] or labels[2] or 'Regular'
    local prefix=collection and (family..' — ') or ''
    local label=prefix..style
    if tables.fvar then label=label..' (default axes)' end
    choices[#choices+1]={index=face,label=label,family=family,style=style,default_axes=tables.fvar~=nil,
      full_name=labels[4],postscript_name=labels[6]}
    if tables.fvar then add_instances(choices,read(table.unpack(tables.fvar)),face,labels,family,prefix) end
  end
  if #choices==0 then return nil,'The font collection is empty.' end
  return choices
end

function M.variants(path)
  local file=io.open(path,'rb')
  if not file then return nil,'The font file could not be opened.' end
  local variants,err=read_variants(file)
  file:close()
  return variants,err
end

return M
