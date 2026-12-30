-- Only the header glyph needs this classification. Never delay edits
-- while a large single-media track is being inspected.
local c={}
return function(track)
  local r=reaper
  if not (r.CountTrackMediaItems and r.GetTrackMediaItem and r.GetActiveTake and r.TakeIsMIDI) then return 'empty' end
  local rev=r.GetProjectStateChangeCount and r.GetProjectStateChangeCount(0)
  local now=r.time_precise and r.time_precise() or os.clock()
  local count=r.CountTrackMediaItems(track)
  if c.track~=track or c.count~=count or (c.done and (not rev or c.rev~=rev) and now-c.time>=.35) then
    local previous=c.track==track and c.kind or 'empty'
    c={track=track,count=count,rev=rev,time=now,next=0,kind=previous}
  end
  if c.done then return c.kind end
  local stop=math.min(count,c.next+128)
  while c.next<stop do
    local item=r.GetTrackMediaItem(track,c.next)
    c.next=c.next+1
    local take=item and r.GetActiveTake(item)
    if take then
      if r.TakeIsMIDI(take) then c.midi=true else c.audio=true end
      if c.midi and c.audio then c.kind='mixed';c.done=true;break end
    end
  end
  if not c.done and c.next>=count then
    c.kind=c.midi and 'midi' or c.audio and 'audio' or 'empty'
    c.done=true
  end
  return c.kind
end
