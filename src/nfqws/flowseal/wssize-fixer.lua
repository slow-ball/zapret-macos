-- From bol-van/zapret2 b2be05b5b98474181af719c6b1bffb2fabe987ae.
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
		-- per connection per instance state
		if not desync.track.lua_state.wssize_fixer then desync.track.lua_state.wssize_fixer = {} end
		local st = desync.track.lua_state.wssize_fixer[desync.func_instance]
		if not st then
			st = {}
			desync.track.lua_state.wssize_fixer[desync.func_instance] = st
		end
		if not st.scale_delta then
			if desync.arg.scale then
				local scale = tonumber(desync.arg.scale)
				st.scale_delta = scale<desync.track.pos.direct.tcp.scale and (desync.track.pos.direct.tcp.scale - scale) or 0
			else
				st.scale_delta = 0
			end
		end

		if st.cutoff then
			-- fixer
			if desync.dis.tcp.th_win>0 then
				local wsize_old = desync.dis.tcp.th_win
				desync.dis.tcp.th_win = bitlshift(wsize_old, st.scale_delta)
				if desync.dis.tcp.th_win>0xFFFF then desync.dis.tcp.th_win=0xFFFF end
				if b_debug then
					DLOG("wssize_fixer: fix winsize from "..wsize_old.." to "..desync.dis.tcp.th_win.." scale_delta "..st.scale_delta)
				end
				verdict = VERDICT_MODIFY
			end
		else
			if desync.arg.cutoff and st.cutoff_range==nil then
				-- precompose parsed cutoff range. false means parse failed. must run once, else error() repeats on every packet
				local pos_parsed = pos_parse(desync.arg.cutoff)
				if not pos_parsed then
					instance_cutoff_shim(ctx, desync)
					error("wssize_fixer: invalid cutoff pos '"..desync.arg.cutoff.."'")
				end
				st.cutoff_range = {from = pos_parsed}
			end

			if wsize_rewrite(desync.dis, desync.arg) then
				verdict = VERDICT_MODIFY
			end

			local b_cutoff=false
			if #desync.dis.payload>0 and (not desync.arg.forced_cutoff or in_list(desync.arg.forced_cutoff, desync.l7payload)) then
				b_cutoff=true
				DLOG("wssize_fixer: forced cutoff")
			elseif st.cutoff_range then
				if pos_check_from(desync, st.cutoff_range) then
					b_cutoff=true
					if b_debug then
						DLOG("wssize_fixer: pos cutoff reached : "..
							pos_str(desync, st.cutoff_range.from)..
							" >= " .. pos_str(nil, st.cutoff_range.from))
					end
				elseif b_debug then
					DLOG("wssize_fixer: pos cutoff not reached : "..
						pos_str(desync, st.cutoff_range.from)..
						" < " .. pos_str(nil, st.cutoff_range.from))
				end
			end
			if b_cutoff then
				st.cutoff_range = nil -- save memory

				if st.scale_delta>0 then
					-- start fixer till the end of the tcp
					st.cutoff = true
				else
					-- nothing to fix
					instance_cutoff_shim(ctx, desync)
				end
			end
		end
	end
	return verdict
end
