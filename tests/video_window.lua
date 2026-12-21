-- Synthetic receiver window trace. No sockets or real traffic.
direction_cutoff_opposite = function() end
direction_check = function() return true end
local function packet(win, payload, instance)
    return {
        func_instance=instance or "first", arg={scale="1",wsize="1"},
        track={lua_state={},pos={direct={tcp={scale=4}}}},
        dis={tcp={th_win=win,options={}},payload=payload}
    }
end
local first=packet(4096, "hello")
assert(wssize_fixer(nil, first)==VERDICT_MODIFY and first.dis.tcp.th_win==1)
for _,pair in ipairs({{1000,8000},{0,0},{512,4096},{20000,65535}}) do
    local next=packet(pair[1],"")
    next.track=first.track
    local verdict=wssize_fixer(nil,next)
    assert(next.dis.tcp.th_win==pair[2])
    if pair[1]==0 then assert(verdict==VERDICT_PASS) end
end
local other=packet(4096,"hello","second")
other.track=first.track
assert(wssize_fixer(nil,other)==VERDICT_MODIFY and other.dis.tcp.th_win==1)
print("window trace OK")
