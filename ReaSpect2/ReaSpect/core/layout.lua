-- Compute in pixels. Persist only the proportions changed by a user drag.
local M={}
function M.solve(names,weights,available,px,line)
  local minimum={track=math.max(px(84),line*3+px(31)),
                 item=math.max(px(100),line*3+px(43)),channel=px(180)}
  local total,required=0,0
  for _,n in ipairs(names) do
    total=total+weights[n]
    required=required+minimum[n]
  end
  local compact=available<required
  local heights={}
  if compact then
    -- Short hosts use explicit expand buttons instead of clipped controls.
    local bar=math.min(math.max(px(26),line+px(6)),math.floor(available/#names))
    for _,n in ipairs(names) do heights[n]=bar end
    local target=heights.channel and 'channel' or names[1]
    heights[target]=available-bar*(#names-1)
    return heights,minimum,true
  end
  local remaining=available
  for _,n in ipairs(names) do heights[n]=available*weights[n]/total end
  -- Cover shortfalls from the other inspector first, retaining mixer height.
  for _,n in ipairs(names) do
    local need=minimum[n]-heights[n]
    if need>0 then
      for _,other in ipairs({'track','item','channel'}) do
        if heights[other] and other~=n then
          local move=math.min(need,math.max(0,heights[other]-minimum[other]))
          heights[n]=heights[n]+move
          heights[other]=heights[other]-move
          need=need-move
        end
      end
    end
  end
  for i,n in ipairs(names) do
    heights[n]=i==#names and remaining or math.floor(heights[n]+0.5)
    remaining=remaining-heights[n]
  end
  return heights,minimum,false
end

-- Transfer height between the two inspectors without changing mixer height
-- or overwriting the saved manual proportions.
function M.fit(heights,minimum,desired)
  if not desired or not heights.track or not heights.item then return end
  local total=heights.track+heights.item
  local target=math.max(minimum.track,math.min(desired,math.floor(total*.55),total-minimum.item))
  heights.track=target
  heights.item=total-target
end

function M.resize(names,weights,heights,minimum,index,dy)
  local a,b=names[index],names[index+1]
  local pixels,total=0,0
  for _,n in ipairs(names) do pixels=pixels+heights[n];total=total+weights[n] end
  local delta=math.max(minimum[a]-heights[a],math.min(heights[b]-minimum[b],dy))
  if delta==0 then return false end
  for _,n in ipairs(names) do
    local offset=n==a and delta or (n==b and -delta or 0)
    weights[n]=(heights[n]+offset)*total/pixels
  end
  return true
end
return M
