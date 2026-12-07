-- From bol-van/zapret2 248baa775e8469cdb525686d41610300d8b7e958.
local function pos_parse(spos)
	local mode = string.sub(spos,1,1)
	if mode=='x' or mode=='a' then
		return {mode=mode, pos=0}
	elseif mode=='b' or mode=='n' or mode=='d' or mode=='s' or mode=='p' then
		local pos = tonumber(string.sub(spos,2))
		if pos and pos>=0 then
			return {mode=mode, pos=math.floor(pos)}
		end
	end
	return nil
end

local function pos_str(desync, pos)
	return pos.mode..(desync and pos_get(desync, pos.mode) or pos.pos)
end

function wssize_fixer(ctx, desync)
	if not desync.dis.tcp then
		-- do not cutoff on related icmp
		if not desync.dis.icmp then instance_cutoff_shim(ctx, desync) end
		return
	end
	if not desync.track then
		DLOG("wssize_fixer: not possible without conntrack")
		return
	end
	local verdict = VERDICT_PASS
	direction_cutoff_opposite(ctx, desync)
	if direction_check(desync) then
		if desync.arg.cutoff and not desync.track.lua_state.wssize_fixer_cutoff_range then
			-- precompose parsed cutoff range
			local pos_parsed = pos_parse(desync.arg.cutoff)
			if not pos_parsed then
				error("wssize_fixer: invalid cutoff pos '"..desync.arg.cutoff.."'")
			end
			desync.track.lua_state.wssize_fixer_cutoff_range = {from = pos_parsed}
		end
		if not desync.track.lua_state.wssize_fixer_scale_delta then
			if desync.arg.scale then
				local scale = tonumber(desync.arg.scale)
				desync.track.lua_state.wssize_fixer_scale_delta = scale<desync.track.pos.direct.tcp.scale and (desync.track.pos.direct.tcp.scale - scale) or 0
			else
				desync.track.lua_state.wssize_fixer_scale_delta = 0
			end
		end

		if desync.track.lua_state.wssize_fixer_cutoff then
			-- fixer
			local wsize_old = desync.dis.tcp.th_win
			desync.dis.tcp.th_win = bitlshift(wsize_old, desync.track.lua_state.wssize_fixer_scale_delta)
			if desync.dis.tcp.th_win>0xFFFF then desync.dis.tcp.th_win=0xFFFF end
			if b_debug then
				DLOG("wssize_fixer: fix winsize from "..wsize_old.." to "..desync.dis.tcp.th_win.." scale_delta "..desync.track.lua_state.wssize_fixer_scale_delta)
			end
			verdict = VERDICT_MODIFY
		else
			if wsize_rewrite(desync.dis, desync.arg) then
				verdict = VERDICT_MODIFY
			end

			local b_cutoff=false
			if #desync.dis.payload>0 and (not desync.arg.forced_cutoff or in_list(desync.arg.forced_cutoff, desync.l7payload)) then
				b_cutoff=true
				DLOG("wssize_fixer: forced cutoff")
			elseif desync.track.lua_state.wssize_fixer_cutoff_range then
				if pos_check_from(desync,desync.track.lua_state.wssize_fixer_cutoff_range) then
					b_cutoff=true
					if b_debug then
						DLOG("wssize_fixer: pos cutoff reached : "..
							pos_str(desync, desync.track.lua_state.wssize_fixer_cutoff_range.from)..
							" >= " .. pos_str(nil, desync.track.lua_state.wssize_fixer_cutoff_range.from))
					end
				elseif b_debug then
					DLOG("wssize_fixer: pos cutoff not reached : "..
						pos_str(desync, desync.track.lua_state.wssize_fixer_cutoff_range.from)..
						" < " .. pos_str(nil, desync.track.lua_state.wssize_fixer_cutoff_range.from))
				end
			end
			if b_cutoff then
				if desync.track.lua_state.wssize_fixer_scale_delta>0 then
					-- start fixer till the end of the tcp
					desync.track.lua_state.wssize_fixer_cutoff = true
				else
					-- nothing to fix
					instance_cutoff_shim(ctx, desync)
				end
			end
		end
	end
	return verdict
end
