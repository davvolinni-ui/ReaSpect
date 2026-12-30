-- Read the original PCM source, independent of take speed and arrange repeats.
local M={}
local hz=200
local function estimate(peaks)
  local hits,maximum={},0
  local rise={}
  for i,p in ipairs(peaks) do
    local background=((peaks[i-1] or 0)+(peaks[i-2] or 0)+(peaks[i-3] or 0))/3
    rise[i]=math.max(0,p-background)
    maximum=math.max(maximum,rise[i])
  end
  if maximum<1e-5 then return end
  for i,v in ipairs(rise) do
    if v>maximum*.12 and v>(rise[i-1] or 0) and v>=(rise[i+1] or 0) then
      local last=hits[#hits]
      if last and i-last.i<12 then
        if v>last.v then last.i,last.v=i,v end
      else hits[#hits+1]={i=i,v=v} end
    end
  end
  if #hits<4 then return end
  -- Weighted onset interval histogram. Multiple beat lags support missing
  -- hits, while the first lag distinguishes the pulse from half time.
  local hist,total={},0
  for n,a in ipairs(hits) do
    total=total+a.v*a.v
    for j=n+1,#hits do
      local b=hits[j]
      local distance=b.i-a.i
      if distance>hz*4+4 then break end
      hist[distance]=(hist[distance] or 0)+a.v*b.v
    end
  end
  local best,period=0
  for lag=60,200,.25 do
    local score,first=0,0
    for k=1,4 do
      local sum=0
      for offset=-3,3 do
        local distance=math.floor(lag*k+.5)+offset
        sum=sum+(hist[distance] or 0)*(1-math.abs(distance-lag*k)/5)
      end
      if k==1 then first=sum end
      score=score+sum/k
    end
    if first>total*.24 and score>best then period,best=lag,score end
  end
  if not period or best<total*.58 then return end
  -- Fit the spacing over longer distances for sub-bin precision.
  local xy,xx=0,0
  for n,a in ipairs(hits) do
    for j=n+1,#hits do
      local b=hits[j]
      local delta=b.i-a.i
      local k=math.floor(delta/period+.5)
      if k>16 then break end
      if k>0 and math.abs(delta-k*period)<=3+.5*k then
        local w=a.v*b.v
        xy=xy+w*k*delta
        xx=xx+w*k*k
      end
    end
  end
  if xy==0 then return end
  local bpm=60*hz*xx/xy
  local whole=math.floor(bpm+.5)
  return math.abs(whole-bpm)<.15 and whole or math.floor(bpm*100+.5)/100
end
M.estimate=estimate

-- Advance at most two seconds of source per inspector frame.
function M.poll(cache,source)
  local r=reaper
  if not (r.PCM_Source_GetPeaks and r.new_array and r.GetMediaSourceLength) then return end
  local job=cache.analysis
  if not job then
    local length,qn=r.GetMediaSourceLength(source)
    local channels=r.GetMediaSourceNumChannels(source)
    job={peaks={},channels=channels,ready=r.time_precise()+.1}
    cache.analysis=job
    if qn or not length or length<.9 or channels<1 or channels>8 then job.done=true;return end
    job.size=math.floor(math.min(length,30)*hz)
  end
  if job.done then return job.bpm end
  if r.time_precise()<job.ready then return nil,true end
  local peaks,ch=job.peaks,job.channels
  local n=math.min(2*hz,job.size-#peaks)
  local buffer=r.new_array(2*n*ch)
  local count=(r.PCM_Source_GetPeaks(source,hz,#peaks/hz,ch,n,0,buffer) or 0)&0xfffff
  if count<n-1 or count==0 then
    job.retries=(job.retries or 0)+1
    job.ready=r.time_precise()+.75
    job.done=job.retries>=3
    return nil,not job.done
  end
  local data=buffer.table()
  for i=0,count-1 do
    local v=0
    for c=1,ch do
      local index=i*ch+c
      v=math.max(v,math.abs(data[index]),math.abs(data[index+n*ch]))
    end
    peaks[#peaks+1]=v
  end
  if #peaks<job.size-1 then return nil,true end
  job.bpm=estimate(peaks)
  job.peaks=nil
  job.done=true
  return job.bpm
end
return M
