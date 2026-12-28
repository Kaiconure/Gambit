local M = {}
local busy = false
local usage = 'Usage: //gbt store [-mh] [-keep N] [-bag name] [-preview] <item or wildcard*>'

local function parse(args)
    local opts = {keep=0}
    local i = 1
    while i <= #args do
        local arg = args[i]:lower()
        if arg == '-mh' then opts.mh = true
        elseif arg == '-preview' then opts.preview = true
        elseif arg == '-keep' then
            i = i + 1
            if not (args[i] or ''):match('^%d+$') then return end
            opts.keep = tonumber(args[i])
        elseif arg == '-bag' then
            i = i + 1
            if not args[i] or args[i]:sub(1,1) == '-' then return end
            opts.bag = args[i]:lower():gsub('[%s"]','')
        elseif arg:sub(1,1) == '-' then return
        else break end
        i = i + 1
    end
    opts.name = table.concat(args,' ',i):lower():gsub('^"(.*)"$','%1')
    if opts.name ~= '' then return opts end
end

local function gear(item)
    return item.category == 'Armor' or item.category == 'Weapon'
end

local function base(item)
    return (item.enl or item.en):lower():gsub('%s*%+%d+$','')
end

-- Compare full names so abbreviated display names don't split upgrade tiers.
-- Require compatible armor metadata before trusting a shared first word.
local function affinity(item, other)
    if not other or not gear(item) or not gear(other) then return 0 end
    local a, b = base(item), base(other)
    if a == b then return 2 end
    if item.category == 'Armor' and other.category == 'Armor'
        and item.level == other.level and item.jobs and item.jobs == other.jobs then
        local prefix = a:match("^(%S%S%S%S%S+)%s")
        if prefix and prefix == b:match('^(%S+)%s') then return 1 end
    end
    return 0
end

local function scan(contents, id, size)
    local total, slots, available = 0, 0, 0
    local source
    for index, entry in ipairs(contents) do
        if entry.id == id and entry.count > 0 then
            total, slots = total + entry.count, slots + 1
            if entry.status == 0 then
                available = available + entry.count
                if entry.count == size then source = source or entry.slot or index end
            end
        end
    end
    return total, slots, available, source
end

local function destinations(api, res, opts, item, cache)
    local bags = {}
    for id, bag in pairs(res.bags) do
        local key = bag.api
        local eligible
        if opts.mh then eligible = bag.access == 'Mog House'
        elseif gear(item) then eligible = key:match('^wardrobe%d*$')
        else eligible = key == 'satchel' or key == 'sack' or key == 'case' end
        if eligible and (not opts.bag or opts.bag == key) then
            if not cache[id] then
                local info = api.get_bag_info(id)
                local free = info and info.enabled and info.max-info.count or 0
                cache[id] = {free=free, contents=free > 0 and api.get_items(id) or {}, planned={}}
            end
            local state = cache[id]
            -- A transfer needs a landing slot even if sorting will free it again.
            if state.free > 0 then
                local contents = state.contents
                local total = scan(contents, item.id)
                local rank = 0
                if total > 0 then
                    rank = total % item.stack ~= 0 and 4 or 3
                elseif gear(item) then
                    for _, entry in ipairs(contents) do
                        if entry.id > 0 then
                            rank = math.max(rank, affinity(item, res.items[entry.id]))
                        end
                    end
                    for _, other in ipairs(state.planned) do
                        rank = math.max(rank, affinity(item, other))
                    end
                end
                bags[#bags+1] = {id=id, name=bag.en, rank=rank, total=total,
                    free=state.free}
            end
        end
    end
    table.sort(bags, function(a,b)
        if a.rank ~= b.rank then return a.rank > b.rank end
        if a.free ~= b.free then return a.free > b.free end
        return a.id < b.id
    end)
    return bags
end

local function matches(contents, res, name)
    local wildcard = name:find('*',1,true)
    local pattern = '^'..name:gsub('([^%w*])','%%%1'):gsub('%*+','.*')..'$'
    local items, seen = {}, {}
    for _, entry in ipairs(contents) do
        local candidate = res.items[entry.id]
        if entry.id > 0 and candidate and not seen[entry.id] and
            (candidate.en:lower():match(pattern) or (candidate.enl or ''):lower():match(pattern)) then
            if not wildcard and items[1] then
                return nil, 'Ambiguous item: '..items[1].en..' or '..candidate.en
            end
            items[#items+1] = candidate
            seen[entry.id] = true
        end
    end
    if #items == 0 then return nil, 'No Inventory match for '..name end
    return items
end

local function plan(api, res, opts, contents, item, cache)
    local total, _, available = scan(contents, item.id)
    local remaining = math.min(available, total - opts.keep)
    if remaining <= 0 then return nil, 'No movable '..item.en..' above the requested reserve.' end
    local moves, stacks = {}, {}
    for _, entry in ipairs(contents) do
        if entry.id == item.id and entry.status == 0 and entry.count > 0 then
            stacks[#stacks+1] = entry.count
        end
    end
    for _, bag in ipairs(destinations(api, res, opts, item, cache)) do
        bag.count, bag.steps = 0, {}
        local free = bag.free
        while remaining > 0 and free > 0 do
            -- Top up partial stacks from the smallest source first. Preserve
            -- the largest source for the last empty slot after consolidation.
            table.sort(stacks)
            local partial = (-(bag.total+bag.count)) % item.stack
            local size = table.remove(stacks, partial > 0 and 1 or #stacks)
            local count = math.min(size, remaining)
            if free == 1 and partial > 0 then count = math.min(count, partial) end
            if count < size then stacks[#stacks+1] = size-count end
            if count > partial then free = free-1 end
            bag.steps[#bag.steps+1] = {size=size, count=count}
            bag.count = bag.count+count
            remaining = remaining-count
        end
        local state = cache[bag.id]
        state.free = free
        if gear(item) then state.planned[#state.planned+1] = item end
        moves[#moves+1] = bag
        if remaining == 0 then break end
    end
    if #moves == 0 then return nil, 'No eligible destination with a free slot for '..item.en..'.' end
    return {item=item, total=total, moves=moves, remaining=remaining}
end

function M.run(args, api, res, say, schedule)
    local opts = parse(args)
    if not opts then return say(usage) end
    if busy then return say('A store transfer is already in progress.') end
    local start = api.get_info()
    if not start.logged_in then return say('Log in before storing items.') end
    if opts.mh and not start.mog_house then return say('Use -mh inside the Mog House only.') end
    local contents = api.get_items(0)
    local items, err = matches(contents, res, opts.name)
    if not items then return say(err) end
    local jobs, cache = {}, {}
    local function report(prefix, item, bag)
        say(('%s %d %s in %s (%d total).'):format(prefix, bag.count, item.en, bag.name, bag.total+bag.count))
    end
    local function finish(job)
        if job.remaining > 0 then
            say(('Insufficient space for %d more %s.'):format(job.remaining,job.item.en))
        end
    end
    for _, item in ipairs(items) do
        local job, reason = plan(api, res, opts, contents, item, cache)
        if not job then say(reason)
        elseif opts.preview then
            for _, bag in ipairs(job.moves) do report('Would store', item, bag) end
            finish(job)
        else jobs[#jobs+1] = job end
    end
    if #jobs == 0 then return end

    local current, completed = 1, 0
    local index, step, moved, confirmed = 1, 1, 0, 0
    local function stop(reason)
        busy = false
        say(('Store stopped (%d confirmed). %s'):format(completed+confirmed, reason))
    end
    local function guarded(step)
        local ok, message = pcall(step)
        if not ok then stop(tostring(message)) end
    end
    local function later(step)
        schedule(function() guarded(step) end, 0.3)
    end
    local function accessible(bag)
        local info = api.get_info()
        if not info.logged_in or info.zone ~= start.zone or (opts.mh and not info.mog_house) then return end
        local dest = api.get_bag_info(bag.id)
        if dest and dest.enabled then return dest end
    end
    local function transfer()
        local job = jobs[current]
        local item = job.item
        local bag = job.moves[index]
        if not bag then
            finish(job)
            if current == #jobs then busy = false; return end
            current, completed = current+1, completed+confirmed
            index, confirmed = 1, 0
            return transfer()
        end
        local dest = accessible(bag)
        if not dest or dest.count >= dest.max then return stop('Destination unavailable or full.') end
        local request = bag.steps[step]
        local total, _, _, source = scan(api.get_items(0), item.id, request.size)
        local before = scan(api.get_items(bag.id), item.id)
        if not source or total ~= job.total-confirmed or before ~= bag.total+moved then
            return stop('Inventory or destination changed. Check bags before retrying.')
        end
        local count = request.count
        api.move_item(0, bag.id, source, count)
        local polls, sorting = 0, false
        local function check()
            if not accessible(bag) then return stop('Bag access changed.') end
            local contents = api.get_items(bag.id)
            local after, slots = scan(contents, item.id)
            if after == before+count and scan(api.get_items(0),item.id) == total-count then
                if not sorting then
                    confirmed, moved = confirmed+count, moved+count
                    sorting, polls = true, 0
                    api.stack_items(bag.id)
                    return later(check)
                end
                local partials = 0
                for _, entry in ipairs(contents) do
                    if entry.id == item.id and entry.count < item.stack then partials = partials+1 end
                end
                if partials <= 1 and slots == math.ceil(after/item.stack) then
                    if moved == bag.count then
                        report('Stored', item, bag)
                        index, step, moved = index+1, 1, 0
                    else
                        step = step+1
                    end
                    return transfer()
                end
            end
            polls = polls+1
            if polls >= 20 then return stop(sorting and 'Stacking unconfirmed.' or 'Transfer unconfirmed.') end
            later(check)
        end
        later(check)
    end
    busy = true
    guarded(transfer)
end

return M
