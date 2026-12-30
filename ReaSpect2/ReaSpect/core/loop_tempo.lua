local api=require('ReaSpect.core.reaper_api')
local detector=require('ReaSpect.core.beat_detector')
local M={}
local key='P_EXT:ReaSpect2_source_bpm'
local cached

local function bpm(value)
  local n=tonumber(value)
  if n and n>=1 and n<=999 then return n end
end

local function read_tag(source,path)
  if cached and cached.source==source and cached.path==path then return cached.value,cached.kind end
  cached={source=source,path=path}
  if reaper.GetMediaFileMetadata then
    for _,tag in ipairs({'ID3:TBPM','VORBIS:BPM','APE:BPM','IXML:BEXT:BPM','XMP:dm/tempo'}) do
      local _,v=reaper.GetMediaFileMetadata(source,tag)
      if bpm(v) then cached.value,cached.kind=bpm(v),'metadata';break end
    end
  end
  if not cached.value then
    local name=(path:match('[^/\\]+$') or ''):lower()
    cached.value=bpm(name:match('(%d+%.?%d*)[ _%-]*bpm') or name:match('bpm[ _%-]*(%d+%.?%d*)'))
    if cached.value then cached.kind='filename' end
  end
  return cached.value,cached.kind
end

function M.read(item,take)
  local r=reaper
  local source=r.GetMediaItemTake_Source(take)
  if not source or not r.TimeMap_GetTimeSigAtTime then return end
  local pos=api.item.position(item)
  local _,_,project=r.TimeMap_GetTimeSigAtTime(0,pos)
  local rate=api.take.rate(take)
  if not project or project<=0 or rate<=0 then return end
  local path=(r.GetMediaSourceFileName(source) or ''):match('[^/\\]+$') or ''
  local _,saved=r.GetSetMediaItemTakeInfo_String(take,key,'',false)
  local value,file=(saved or ''):match('^([%d.]+)|(.*)$')
  local original,kind
  if file==path and bpm(value) then original,kind=bpm(value),'saved' end
  if not original then original,kind=read_tag(source,path) end
  local scanning
  if kind~='saved' and kind~='metadata' then
    local detected
    detected,scanning=detector.poll(cached,source)
    if detected then original,kind=detected,'audio' end
  end
  if not original then
    -- A timeline loop may already be stretched. Its current rate is a
    -- better starting point than rounding it to the nearest whole bar.
    -- Keep the estimate stable while the user turns the ordinary Rate dial.
    if cached.take~=take then
      local match=rate
      if rate==1 and r.GetTempoMatchPlayRate then
        local ok,guess=r.GetTempoMatchPlayRate(source,1,pos,1)
        if ok and guess and guess>0 then match=guess end
      end
      cached.take,cached.estimate=take,project/match
    end
    original,kind=cached.estimate,'estimate'
  end
  return {source=original,project=project,kind=kind,path=path,rate=rate,scanning=scanning}
end

function M.save(take,info,value)
  local data=value and ('%.12f|%s'):format(value,info.path) or ''
  return reaper.GetSetMediaItemTakeInfo_String(take,key,data,true)
end

return M
