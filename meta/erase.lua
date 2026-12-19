-- ============================================================================
-- Status removals and conservative candidates for a "no effect" result.
--

local meta = {
  clears = {
    [14] = {3},          -- Poisona
    [15] = {4},          -- Paralyna
    [16] = {5},          -- Blindna
    [17] = {6},          -- Silena
    [18] = {7},          -- Stona
    [19] = {8,31},       -- Viruna: disease and plague
    [20] = {9,20,15},    -- Cursna: curse and doom (not a failed attempt)
    [143] = {            -- Erase
      10,11,12,13,21,   -- stun, bind, weight, slow, addle
      128,129,130,131,132,133,134,135, -- elemental debuffs, Dia, Bio
      136,137,138,139,140,141,142,    -- attribute penalties
      144,145,146,147,148,149,156,167,174,175,194
    }
  },
  spells = {
    143,  -- Erase
    16,   -- Blindna
    20,   -- Cursna
    15,   -- Paralyna
    14,   -- Poisona
    17,   -- Silena
    18,   -- Stona
    19    -- Viruna

    --95,   -- Esuna* TODO: Implement later. This is AOE.
    --94    -- Sacrifice* TODO: Implement later. This transfers from party member to self.
  },
  job_abilities = {
    194   -- Healing Waltz (DNC)
  }
}

return meta
