local party_info = {
    p_by_id = {},
    a1_by_id = {},
    a2_by_id = {},
    p_names = {},
    a1_names = {},
    a2_names = {},
    target_symbols_by_id = {},
    player = nil,
    refresh_interval = 5,
    last_refreshed = 0
}

local _p_symbols    = {'p0', 'p1', 'p2', 'p3', 'p4', 'p5'}
local _a1_symbols   = {'a10', 'a11', 'a12', 'a13', 'a14', 'a15' }
local _a2_symbols   = {'a20', 'a21', 'a22', 'a23', 'a24', 'a25' }

party_info.refresh = function(self, player, party, force)
    if 
        force or 
        ((os.clock() - self.last_refreshed) >= self.refresh_interval) 
    then
        player = player or windower.ffxi.get_player()
        party = party or windower.ffxi.get_party()
        if not player or not party then return end

        self.player = player

        local p_by_id = {}
        local a1_by_id = {}
        local a2_by_id = {}

        local p_names  = {}
        local a1_names = {}
        local a2_names = {}

        local sorted_p_names = {}
        local sorted_a1_names = {}
        local sorted_a2_names = {}

        local target_symbols_by_id = {}

        -- We've got slots 0-5 for parties and alliances. Go through them in parallel.
        for i = 0, 5 do
            local p_symbol  = 'p' .. i
            local a1_symbol = 'a1' .. i 
            local a2_symbol = 'a2' .. i

            local p  = party[p_symbol]
            local a1 = party[a1_symbol]
            local a2 = party[a2_symbol]

            -- Party members
            if p and p.mob and p.mob.id then
                p_by_id[p.mob.id] = p
                p_names[i] = p.name

                table.insert(sorted_p_names, p.name)
                target_symbols_by_id[p.mob.id] = p_symbol
            else
                p_names[i] = nil
            end

            -- Alliance #1 members
            if a1 and a1.mob and a1.mob.id then
                a1_by_id[a1.mob.id] = a1
                a1_names[i] = a1.name

                table.insert(sorted_a1_names, a1.name)
                target_symbols_by_id[a1.mob.id] = a1_symbol
            else
                a1_names[i] = nil
            end

            -- Alliance #2 members
            if a2 and a2.mob and a2.mob.id then
                a2_by_id[a2.mob.id] = a2
                a2_names[i] = a2.name

                table.insert(sorted_a2_names, a2.name)
                target_symbols_by_id[a2.mob.id] = a2_symbol
            else
                a2_names[i] = nil
            end
        end

        -- ID-based lookups
        self.p_by_id  = p_by_id
        self.a1_by_id = a1_by_id
        self.a2_by_id = a2_by_id

        -- Member names
        self.p_names  = p_names
        self.a1_names = a1_names
        self.a2_names = a2_names

        table.sort(sorted_p_names)
        table.sort(sorted_a1_names)
        table.sort(sorted_a2_names)

        self.sorted_p_names = sorted_p_names
        self.sorted_a1_names = sorted_a1_names
        self.sorted_a2_names = sorted_a2_names

        self.target_symbols_by_id = target_symbols_by_id

        -- Store the party leader id, or use ourself if none is set
        self.party_leader_id = party.party1_leader or player.id

        self.last_refreshed = os.clock()

        return true
    end
end

party_info.isParty = function(self, id)
    return id and (self.p_by_id[id] or (self.player and self.player.id == id))
end

party_info.isAlliance1 = function(self, id)
    return id and self.a1_by_id[id]
end

party_info.isAlliance2 = function(self, id)
    return id and self.a2_by_id[id]
end

party_info.isMember = function(self, id)
    return self:isParty(id) or self:isAlliance1(id) or self:isAlliance2(id)
end

party_info.isPartyLeader = function(self, id)
    return self.party_leader_id and self.party_leader_id == id
end

--------------------------------------------------------------------------------------
-- Determine if you can share claim with the id of the specified claimer
local sharedActivityBuffs = {
    [143]=true, -- Level Restriction
    [254]=true, -- Battlefield
    [511]=true, -- Reive Mark
    [603]=true, -- Elvorseal
}

function party_info.isSharedClaimScenario(zone, player)
    -- Base Walk of Echoes allows shared claims and is not marked as layered.
    if zone and (zone.is_layered or zone.id==182) then return true end
    for _,buff in ipairs(player and player.buffs or {}) do
        if sharedActivityBuffs[buff] then return true end
    end
    return false
end

party_info.canShareClaim = function(self, id)
    return 
        (id or 0) == 0 or
        self:isMember(id) or 
        self.isSharedClaimScenario(globals and globals.currentZone, self.player)
end

--------------------------------------------------------------------------------------
-- Determine if you can share claim on the specified mob
party_info.canShareClaimOnMob = function(self, mob)
    return mob and self:canShareClaim(mob.claim_id)
end

--------------------------------------------------------------------------------------
-- Determine if the specified mob is a claimed mob
party_info.isClaimedMob = function(self, mob)
    return
        mob and
        mob.spawn_type == SPAWN_TYPE_MOB and
        (mob.claim_id or 0) > 0
end

--------------------------------------------------------------------------------------
-- Gets an array of all party member names, in alphabetical order
party_info.sortedPartyNames = function(self)
    return self.sorted_p_names
end

--------------------------------------------------------------------------------------
-- Get the targeting symbol for the member with the specified id. This will
-- be something like p3, a12, or a25.
party_info.memberSymbolById = function(self, id)
    return id and self.target_symbols_by_id[id]
end

return party_info
