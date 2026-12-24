local profiling=require('./lib/load-profile')
local NumberToRoman = {
    'I',
    'II',
    'III',
    'IV',
    'V',
    'VI',
    'VII',
    'VIII',
    'IX',
    'X',
    'XI',
    'XII',
    'XIII',
    'XIV',
    'XV',
    'XVI',
    'XVII',
    'XVIII',
    'XIX',
    'XX'
}

--------------------------------------------------------------------------------------
-- Limited roman numeral -> number conversion for spell and ability tiers
function fromRomanNumeral(roman)
    -- Return the index of the specified roman numeral in the nubmer->roman numeral mapping
    return arrayIndexOfStrI(NumberToRoman, roman)
end

--------------------------------------------------------------------------------------
-- Limited number -> roman numeral conversion for spell and ability tiers
function toRomanNumeral(number)
    -- Return the value at [number] in the number->roman numeral mapping
    return NumberToRoman[number]
end

--------------------------------------------------------------------------------------
-- Find the roman numeral tier of the given spell or ability name
function romanNumeralTier(name)
    local nameLength = type(name) == 'string' and string.len(name) or 0

    if nameLength > 0 then
        name = string.upper(name)
        
        -- Find the last space
        local lastSpace = 0
        for i = nameLength, 1, -1 do
            if name[i] == ' ' then
                lastSpace = i
                break
            end
        end

        -- If there was a space, then we can grab the next character and treat that as the tier marker
        if lastSpace > 0 then
            local sub = string.sub(name, lastSpace + 1)

            if sub then
                -- Look for an item from the roman numerals list that exactly matches the potential tier marker
                for i, item in ipairs(NumberToRoman) do
                    if sub == item then
                        return i
                    end
                end
            end
        end
    end

    -- Anything without a tier marker will be treated as tier 1 (Cure, Stone, etc)
    return 1
end

--------------------------------------------------------------------------------------
--
local function matchResourceByNameEN(resource, enNameLowerCase)
    local lower = string.lower(resource.en)
    local lowerl = type(resource.enl) == 'string' and string.lower(resource.enl) or nil

    return resource and (
        (lower == enNameLowerCase or
            ('"' .. lower .. '"') == enNameLowerCase) or
        (lowerl and 
            (lowerl == enNameLowerCase or ('"' .. lowerl .. '"') == enNameLowerCase))
    )
end

--------------------------------------------------------------------------------------
-- 
local function matchResourceByNameJP(resource, jpName)
    return resource and resource.jp == jpName
end

--------------------------------------------------------------------------------------
-- Given the specified resource table, find the first match with 
-- the provided name
-- Static metadata only: never cache ownership, recasts, or availability here.
-- Separate tables/languages cannot contaminate each other. Bounded FIFO caches
-- include misses, so unavailable abilities do not repeatedly scan item names.
local resourceNameCaches=setmetatable({}, {__mode='k'})
local RESOURCE_NAME_CACHE_LIMIT=1024
function findResourceByName(res, name, language, index)
    if type(res) ~= 'table' then return end
    --if type(name) == 'table' and name.name then name = name.name end

    -- If it's a table, convert to its id or name
    if type(name) == 'table' then
        if type(name.id) == 'number' then
            name = name.id
        elseif type(name.name) == 'string' then
            name = name.name
        end
    end

    -- Allow numeric id's in
    if type(name) == 'number' then
        return res[name]
    end    

    if type(name) ~= 'string' then return end

    language = language or globals.language

    local matchFn = matchResourceByNameJP
    if language == 'English' then
        matchFn = matchResourceByNameEN
        name = string.lower(name)
    end

    local caches=resourceNameCaches[res]
    if not caches then caches={}; resourceNameCaches[res]=caches end
    local mode=language=='English' and 'English' or 'Japanese'
    local cache=caches[mode]
    if not cache then
        cache={names={},order={},next=1}
        caches[mode]=cache
    end
    local cached=cache.names[name]
    if cached~=nil then return cached or nil end

    local result=index and index.lookup(res,name,mode,matchFn)
    if not result then
        local started=profiling.now()
        result=tableFirst(res, function (res) return matchFn(res, name) end)
        if index then profiling.sample('equipment resource fallback scan',started) end
    end
    local evicted=cache.order[cache.next]
    if evicted~=nil then cache.names[evicted]=nil end
    cache.order[cache.next]=name
    cache.next=cache.next%RESOURCE_NAME_CACHE_LIMIT+1
    cache.names[name]=result or false
    return result
end

--------------------------------------------------------------------------------------
--
function findWeaponSkill(name)
    return findResourceByName(resources.weapon_skills, name)
end

local resourceNameAliases = require('./lib/resource-name-aliases')

function findSpell(name)

    -- Perform the name mapping if this is a blue magic monster ability name that requires it
    name = resourceNameAliases.spell(name)

    return findResourceByName(resources.spells, name)
end

--------------------------------------------------------------------------------------
--
function findMonsterAbility(name, language)
    return findResourceByName(resources.monster_abilities, resourceNameAliases.monster(name), language)
end

function findJobAbility(name)
    return findResourceByName(resources.job_abilities, name)
end

--------------------------------------------------------------------------------------
--
function findItem(name)
    profiling.start('equipment item resource access')
    local items=resources.items
    profiling.stop('equipment item resource access')
    return profiling.measure('equipment item name/id lookup',findResourceByName,items,name,nil,require('./lib/item-name-index'))
end

--------------------------------------------------------------------------------------
--
function findKeyItem(name)
    return findResourceByName(resources.key_items, name)
end

--------------------------------------------------------------------------------------
--
function findBuff(name)
    return name and findResourceByName(resources.buffs, name)
end

--------------------------------------------------------------------------------------
-- 
function findJob(symbol)
    symbol = toupper(symbol or '')
    return tableFirst(resources.jobs, function (job)
        return job.ens == symbol
    end)
end

--------------------------------------------------------------------------------------
-- Returns true if the two items have at least one set flag in common
function hasAnyFlagMatch(a, b)
    if type(a) == 'table' and type(b) == 'table' then
        for key, val in pairs(a) do
            if val == true and b[key] == true then
                return true
            end
        end
    end

    return false
end

--------------------------------------------------------------------------------------
-- Check if the resource can target a mob with the specified target flags
function hasMatchingTargetFlag(resource, targetFlags)
    if not resource or not resource.targets then return false end
    if not target or not target.targets then return false end

    for key, value in resource.targets do
        -- Return true if the resource targets and the corresponding
        -- target flags values are both set
        if value and targetFlags[key] then
            return true
        end
    end
end

--------------------------------------------------------------------------------------
-- Gets an item resource from an id or name
local function getItemResource(item)
    if type(item) == 'number' then item = resources.items[spell] end
    if type(item) == 'string' then item = findItem(item) end

    if type(item) ~= 'table' or type(item.id) ~= 'number' or item.id < 1 then
        return nil
    end

    return item
end

--------------------------------------------------------------------------------------
-- Gets a spell resource from an id or name
local function getSpellResource(spell)
    if type(spell) == 'number' then spell = resources.spells[spell] end
    if type(spell) == 'string' then spell = findSpell(spell) end

    if type(spell) ~= 'table' or type(spell.id) ~= 'number' or spell.id < 1 then
        return nil
    end

    return spell
end

--------------------------------------------------------------------------------------
-- Gets a job ability resource from an id or name
local function getJobAbilityResource(jobAbility)
    if type(jobAbility) == 'number' then jobAbility = resource.job_abilities[jobAbility] end
    if type(jobAbility) == 'string' then jobAbility = findJobAbility(jobAbility) end

    if type(jobAbility) ~= 'table' or type(jobAbility.id) ~= 'number' or jobAbility.id < 1 then
        return nil
    end

    return jobAbility
end

--------------------------------------------------------------------------------------
-- Gets a job ability resource from an id or name
local function getWeaponSkillResource(weaponSkill)
    if type(weaponSkill) == 'number' then weaponSkill = resource.weapon_skills[weaponSkill] end
    if type(weaponSkill) == 'string' then weaponSkill = findWeaponSkill(weaponSkill) end

    if type(weaponSkill) ~= 'table' or type(weaponSkill.id) ~= 'number' or weaponSkill.id < 1 then
        return nil
    end

    return weaponSkill
end

--------------------------------------------------------------------------------------
-- Determine an id is in the specified resource table. The table can contain either
-- straight id values, or sub-tables with an id field.
function hasResourceById(res, id)
    if type(res) == 'table' and type(id) == 'number' then
        for key, val in pairs(res) do
            if type(val) == 'number' and val == id then
                return key
            end

            if type(val) == 'table' and val.id == id then
                return key
            end
        end
    end
end

--------------------------------------------------------------------------------------
--
function hasBuffInArray(buffs, buff, strict)
    -- Nothing to do if we don't have a buffs array to search
    if type(buffs) ~= 'table' or #buffs < 1 then return end

    local check_list = { }

    if type(buff) == 'string' then
        check_list = meta.buffs:get_ids_by_name(buff)
    elseif type(buff) == 'number' then
        if strict then 
            check_list = { buff } 
        else
            check_list = meta.buffs:get_with_shared_name_by_id(buff)
        end
    elseif type(buff) == 'table' and type(buff.id) == 'number' then
        if strict then
            check_list = { buff.id }
        else
            check_list = meta.buffs:get_with_shared_name_by_id(buff.id)
        end
    end

    -- Now find if any buffs in the check list are present. If the check list is not a table, it
    -- means that the buff didn't correspond to something we know about (invalid name, etc)
    if type(check_list) == 'table' then
        for i, id in pairs(check_list) do
            if arrayIndexOf(buffs, id) then
                return resources.buffs[id]
            end
        end
    end
end

--------------------------------------------------------------------------------------
-- Check if the player has the specified buff. If strict, no duplication matching
-- is performed at only the exact match is evaluated. This is only valid when
-- and id or an actual buff table entry is provided.
function hasBuff(player, buff, strict)
    player = player or windower.ffxi.get_player()
    return player and hasBuffInArray(player.buffs, buff, strict)
end

--------------------------------------------------------------------------------------
-- Check if the player has the specified buff
function hasBuffOrig(player, buff, skiprecursion)
    player = player or windower.ffxi.get_player()

    -- Sleep is special. There are two separate status effects with the same name, so we will
    -- force ourselves to check both of them if we encounter a sleep check.
    if skiprecursion ~= true then
        if 
            --(type(buff) == 'string' and buff:lower() == 'silence') or
            (type(buff) == 'number' and (buff == BUFF_SLEEP1 or buff == BUFF_SLEEP2)) or
            (type(buff) == 'table' and (buff.id == BUFF_SLEEP1 or buff.id == BUFF_SLEEP2))
        then
            return hasBuff(player, BUFF_SLEEP1, true) or hasBuff(player, BUFF_SLEEP2, true)
        end
    end

    if type(buff) == 'number' then buff = resources.buffs[buff] end
    if type(buff) == 'string' then buff = findBuff(buff) end

    if type(buff) ~= 'table' or type(buff.id) ~= 'number' or not resources.buffs[buff.id] then
        return nil
    end

    if arrayIndexOf(player.buffs, buff.id) ~= nil then
        return buff
    end
end

--------------------------------------------------------------------------------------
-- Windower marks spells that require an Addendum on SCH with bit 4.
-- A second job can still grant the same spell independently.
local function meetsAddendum(player,job,spell)
    if job~=20 or (spell.requirements or 0)%8<4 then return true end
    return hasBuff(player,spell.type=='WhiteMagic' and 401 or 402,true)
        or hasBuff(player,416,true) -- Enlightenment
end

-- Check main and sub job levels against the spell requirements, and
-- determine if the specified spell could be available for use
function canJobUseSpell(player, spell)
    spell = getSpellResource(spell)

    -- Check the main job
    local jobLevel = player.main_job_level
    if jobLevel then
        local spellLevel = spell.levels[player.main_job_id]

        -- NOTE: Some spells unlocked with job points have a spell level of 100+ for those jobs. This
        -- check ensures we perform a proper job level comparison.
        if spellLevel and (spellLevel <= jobLevel or (spellLevel > 99 and jobLevel == 99))
            and meetsAddendum(player,player.main_job_id,spell) then
            return true
        end
    end

    -- Check the sub job (if any)
    jobLevel = player.sub_job_level
    if jobLevel then
        local spellLevel = spell.levels[player.sub_job_id]
        if spellLevel and spellLevel <= jobLevel and meetsAddendum(player,player.sub_job_id,spell) then
            return true
        end
    end    

    return false
end

--------------------------------------------------------------------------------------
--  Check if the specified blue magic spell is assigned
function hasBluSpellAssigned(player, spell)
    spell = getSpellResource(spell)

    local jobData = nil
    
    if player.main_job == 'BLU' then
        jobData = windower.ffxi.get_mjob_data()
    elseif player.sub_job == 'BLU' then
        jobData = windower.ffxi.get_sjob_data()
    end

    return jobData and tableFirst(jobData.spells, function (spellId)
        return spellId == spell.id
    end)
end

--------------------------------------------------------------------------------------
--
function canUseSpell(player, spell, recasts, spellsLearned)
    player = player or windower.ffxi.get_player()

    spell = getSpellResource(spell)

    if spell == nil then
        return
    end

    -- Bail if we don't have enough MP
    if spell.mp_cost and player.vitals.mp < spell.mp_cost then
        return
    end
    
    -- Bail if we're silenced or asleep
    if 
        hasBuff(player, BUFF_SILENCE) or
        hasBuff(player, BUFF_SLEEP1) or
        hasBuff(player, BUFF_SLEEP2) or
        hasBuff(player, BUFF_STUN) or
        hasBuff(player, BUFF_PETRIFIED) or
        hasBuff(player, BUFF_TERROR)
    then
        return
    end

    -- Bail if we haven't learned this spell at all
    spellsLearned = spellsLearned or windower.ffxi.get_spells()
    if 
        not spellsLearned or
        not spellsLearned[spell.id] 
    then
        return
    end

    -- Bail if our current main/sub job cannot use the spell
    if not canJobUseSpell(player, spell) then
        return
    end

    -- Bail if it's a blue magic spell and it is not assigned
    if spell.type == 'BlueMagic' then
        if globals and globals.blue_magic and globals.blue_magic:castingBlocked() then return end
        if not hasBluSpellAssigned(player, spell) then return end
    end

    -- Don't allow trusts in non-trust zones
    if spell.type == 'Trust' then
        if globals.currentZone then
            if 
                globals.currentZone.can_pet ~= true or
                globals.currentZone.id == 80 or     -- South San d'Oria [S]
                globals.currentZone.id == 87 or     -- Bastok Markets [S]
                globals.currentZone.id == 94 or     -- Windurst Waters [S]
                false
            then
                return
            end
        end
    end

    --
    -- NOTE: At this point we know:
    --  1. The player has enough MP to cast the spell
    --  1. The player has learned this spell
    --  2. The current job (or sub job) can use this spell
    --  3. If this is blue magic, it's in the assigned list
    --
    -- Now we just need to verify that the recast is up
    --

    recasts = recasts or windower.ffxi.get_spell_recasts()
    if not recasts then return end

    local recast = recasts[spell.recast_id or spell.id]
    if not recast then return end

    -- Recast will be a number in ticks, which is seconds * 60
    return recast <= 0, (recast / 60)
end

--------------------------------------------------------------------------------------
--
function canUseAbility(player, ability, recasts)
    player = player or windower.ffxi.get_player()

    ability = getJobAbilityResource(ability)
    if not ability then
        return
    end

    -- Bail if the ability requires TP, and we don't have enough
    if 
        ability.tp_cost and 
        player.vitals.tp < ability.tp_cost 
    then
        return false
    end

    -- Bail if the ability is a Corsair double-up, without the double-up buff active
    if
        ability.id == 123 and       -- Double-up
        not hasBuff(player, 308)    -- Double-up chance
    then
        return false
    end

    -- Bail if the ability requires MP, and we don't have enough. Note 
    -- that "Monster" abilities have an MP cost but it's our pet rather than ourselves.
    -- TODO: Research pet MP requirements and filtering.
    if 
        ability.mp_cost and
        ability.type ~= "Monster" and
        player.vitals.mp < ability.mp_cost 
    then
        return false
    end

    -- Bail if we have a status effect that prevents use of job abilities.
    -- Note: This also affects pet commands
    if
        hasBuff(player, BUFF_SLEEP1) or
        hasBuff(player, BUFF_SLEEP2) or
        hasBuff(player, BUFF_STUN) or
        hasBuff(player, BUFF_PETRIFIED) or
        hasBuff(player, BUFF_AMNESIA) or
        hasBuff(player, BUFF_TERROR) or
        (ability.type == 'Waltz' and hasBuff(player, BUFF_SABER_DANCE)) or
        (ability.type == 'Samba' and hasBuff(player, BUFF_FAN_DANCE))
    then
        return false
    end

    -- NOTE: We should return false here if the ability is a pet command and there is no pet

    if 
        ability and
        ability.recast_id
    then
        recasts = recasts or windower.ffxi.get_ability_recasts()

        local abilities = windower.ffxi.get_abilities()
        local jobAbilities = abilities and abilities.job_abilities or {}
        local petCommands = abilities and abilities.pet_commands or {}

        local foundJobAbility = arrayIndexOf(jobAbilities, ability.id)
        local foundPetCommand = arrayIndexOf(petCommands, ability.id)

        -- Look up recast timers if we found the job ability, or if we found the pet ability and we have a pet
        if  
            foundJobAbility or
            (foundPetCommand and windower.ffxi.get_mob_by_target('pet')) 
        then
            local recast = recasts and recasts[ability.recast_id]
            if type(recast) == 'number' then
                if ability.recast_id==231 and getAvailableStratagems(player,recasts)>0 then
                    return true,0
                end
                -- Recast will be a number in ticks, which is seconds * 60
                recast = recast / 60
                return recast <= 0, recast
            end
        end
    end

    return false
end

function hasWeaponSkillDirect(known_weapon_skills, weapon_skill)
    if type(weapon_skill) == 'string' then weapon_skill = string.lower(weapon_skill) end

    if type(known_weapon_skills) == 'table' then
        for i, id in pairs(known_weapon_skills) do
            local candidate = findWeaponSkill(id)
            if 
                candidate and (candidate.id == weapon_skill or string.lower(candidate.name) == weapon_skill)
            then
                return candidate
            end
        end
    end
end

--------------------------------------------------------------------------------------
-- 
function hasWeaponSkill(player, weaponSkill, abilities)
    --player = player or windower.ffxi.get_player()

    weaponSkill = getWeaponSkillResource(weaponSkill)
    if weaponSkill == nil then
        return false
    end

    abilities = abilities or windower.ffxi.get_abilities() or {}
    local knownWeaponSkills = abilities.weapon_skills or {}

    -- Only return true if the weapon skill we're checking is in the collection of available weapon skills
    for i, knownWeaponSkillId in pairs(knownWeaponSkills) do
        if knownWeaponSkillId == weaponSkill.id then
            return true
        end
    end

    return false
end

--------------------------------------------------------------------------------------
--
function canUseWeaponSkill(player, weaponSkill, abilities)
    player = player or windower.ffxi.get_player()

    weaponSkill = getWeaponSkillResource(weaponSkill)
    if weaponSkill == nil then
        return false
    end

    -- Bail if we don't have enough TP
    if player.vitals.tp < 1000 then
        return false
    end

    -- Bail if we have a debuff that prevents use of weapon skills
    if
        hasBuff(player, BUFF_SLEEP1) or
        hasBuff(player, BUFF_SLEEP2) or
        hasBuff(player, BUFF_STUN) or
        hasBuff(player, BUFF_PETRIFIED) or
        hasBuff(player, BUFF_AMNESIA) or
        hasBuff(player, BUFF_TERROR)
    then
        return false
    end

    abilities = abilities or windower.ffxi.get_abilities() or {}
    local knownWeaponSkills = abilities.weapon_skills or {}

    -- Only return true if the weapon skill we're checking is in the collection of available weapon skills
    for i, knownWeaponSkillId in pairs(knownWeaponSkills) do
        if knownWeaponSkillId == weaponSkill.id then
            return true
        end
    end

    return false
end

--------------------------------------------------------------------------------------
-- Determine if a weapon skill is usable
function isUsableWeaponSkill(weaponSkill, abilities)
    weaponSkill = getWeaponSkillResource(weaponSkill)
    if weaponSkill == nil then
        return false
    end

    abilities = abilities or windower.ffxi.get_abilities() or {}
    local knownWeaponSkills = abilities.weapon_skills or {}

    for i, knownWeaponSkillId in pairs(knownWeaponSkills) do
        if knownWeaponSkillId == weaponSkill.id then
            return true
        end
    end
end

local FINISHING_MOVES_COUNT = 
{
    381,    -- 1 finishing move
    382,    -- 2 finishing moves
    383,    -- 3 finishing moves
    384,    -- 4 finishing moves
    385,    -- 5 finishing moves
    588     -- 6 or more finishing moves
}

function getFinishingMoves(player)
    player = player or windower.ffxi.get_player()

    for i = #FINISHING_MOVES_COUNT, 1, -1 do
        if arrayIndexOf(player.buffs, FINISHING_MOVES_COUNT[i]) then
            return i
        end
    end

    return 0
end


local stratagem_charge_time = {
    [1] = 240,
    [2] = 120,
    [3] = 80,
    [4] = 60,
    [5] = 48
}
function getMaxStratagems(player)
    --
    -- The following was obtained from the StrategemCounter addon:
    --  https://github.com/lorand-ffxi/addons/blob/master/StratagemCounter/StratagemCounter.lua
    --
    player = player or windower.ffxi.get_player()
	if player.main_job=='SCH' or player.sub_job=='SCH' then
		local lvl = (player.main_job == 'SCH') and player.main_job_level or player.sub_job_level
		return math.floor(((lvl  - 10) / 20) + 1)
	else
		return 0
	end
end
function getAvailableStratagems(player, recasts)
    --
    -- The following was obtained from the StrategemCounter addon:
    --  https://github.com/lorand-ffxi/addons/blob/master/StratagemCounter/StratagemCounter.lua
    --
    player = player or windower.ffxi.get_player()

    local timers=recasts or windower.ffxi.get_ability_recasts()
    local recastTime=timers and timers[231]
    local maxStrats=getMaxStratagems(player)
    local seconds=stratagem_charge_time[maxStrats]
    if not seconds or type(recastTime)~='number' then return 0 end
    local jp=player.job_points and player.job_points.sch
    if player.main_job=='SCH' and player.main_job_level==99 and jp and (jp.jp_spent or 0)>=550 then
        seconds=33
    end
    return math.max(0,maxStrats-math.ceil(recastTime/seconds))
end

-------------------------------------------------------------------------------
-- Key items related to being able to summon trusts
local TrustKeyItems = 
{
    PermitWindurst      = 2497,   -- KI to call 3 trusts (Windurst)
    PermitBastok        = 2499,   -- KI to call 3 trusts (Bastok)
    PermitSandoria      = 2501,   -- KI to call 3 trusts (San d'Oria)
    RhapsodyInWhite     = 2884,   -- KI to call 4 trusts
    RhapsodyInCrimson   = 2887,   -- KI to call 5 trusts
    
}

-------------------------------------------------------------------------------
-- Get the maximum number of trusts the player can call
function getMaxTrusts(player)
    local myKeyItems = windower.ffxi.get_key_items()
    if myKeyItems then
        if arrayIndexOf(myKeyItems, TrustKeyItems.RhapsodyInCrimson) then
            return 5
        elseif arrayIndexOf(myKeyItems, TrustKeyItems.RhapsodyInWhite) then
            return 4
        elseif
            arrayIndexOf(myKeyItems, TrustKeyItems.PermitWindurst) or
            arrayIndexOf(myKeyItems, TrustKeyItems.PermitBastok) or
            arrayIndexOf(myKeyItems, TrustKeyItems.PermitSandoria)
        then
            return 3
        end
    end

    return 0
end

-------------------------------------------------------------------------------
-- Get the spell used to call the trust with the specified name within a party.
-- If more than one match is found (i.e. Shantotto / Shantotto II), then 
-- disambiguation will be done based on the like-named trust already in your
-- party. If none is in your party, it will find the first one you can use.
-- If that fails, it will simply return the first one it finds.
TrustSearchModes = { 
    best = 'best',      -- The single best usable match
    usable = 'usable',  -- All usable matches
    all = 'all'         -- All matches
}

function getTrustSpellMeta(partyName, mode, player, party)
    if type(partyName) ~= 'string' then return end

    -- Find the mode, default to best, and bail if it's not valid
    mode = TrustSearchModes[string.lower(mode or TrustSearchModes.best)]
    if mode == nil then return end

    partyName = string.lower(partyName)

    -- Find all trusts that share this party name, bail if none are found
    local candidate_trusts = meta.trusts_by_party_name[partyName]
    if not candidate_trusts or #candidate_trusts == 0 then return end

    -- A flag that indicates whether the requested mode should be limited 
    -- to usable trust spells only
    local onlyUsable = mode == TrustSearchModes.best or mode == TrustSearchModes.usable

    if onlyUsable then
        player = player or windower.ffxi.get_player()
        if not player then return end
    end

    -- Iterate over the trust candidates. Store any entries that match the mode requirements.
    local matches = {}
    for i, trust in pairs(candidate_trusts) do
        if not onlyUsable or canUseSpell(player, trust.id) then
            matches[#matches + 1] = trust
        end
    end

    -- If we're getting all results or all usable results, we're done here. Modes
    -- that can result in multiple hits will always return an empty array rather
    -- than nil when there are no results.
    if 
        mode == TrustSearchModes.all or
        mode == TrustSearchModes.usable 
    then
        return matches
    end

    -- If we get here, we're looking for the single best match for the player.
    -- Everything we have at this point is usable by the player.

    if #matches > 1 then
        party = party or windower.ffxi.get_party()
        if party then
            for i = 0, 5 do 
                local p = party['p' .. i]
                if 
                    p and
                    p.mob and
                    p.mob.spawn_type == SPAWN_TYPE_TRUST 
                then
                    for j, metadata in ipairs(matches) do
                        if p.mob.models and (p.mob.models[1] == metadata.model) then
                            if string.lower(metadata.party_name) == string.lower(p.name) then
                                return metadata
                            end
                        end
                    end
                end
            end
        end
    end

    -- If we've made it here, we'll just return the first match we've found. Note
    -- that if we found no matches, this will just return nil as expected.
    return matches[1]
end

function getTrustPartyMeta(partyName, model)
    local matches = getTrustSpellMeta(partyName, TrustSearchModes.all)
    local fallback
    for _, trust in ipairs(matches or {}) do
        if model and trust.model == model then
            return trust
        end
        if not fallback or trust.id < fallback.id then
            fallback = trust
        end
    end
    return fallback
end

--------------------------------------------------------------------------------------
-- Determine if the specified mob is a player character
function isMobPlayer(mob)
    return mob and (mob.spawn_type == SPAWN_TYPE_PLAYER or mob.spawn_type == SPAWN_TYPE_PLAYER2)
end
