-- Raid Prep: lists and presets.
--
-- A list is only what a player could put together by hand: an ordered set of
-- groups, each holding slots. A slot is one real thing from the game, shown by
-- its own name, icon and tooltip:
--
--   { item = 13512 }                     an item you use on yourself (its buff is tracked)
--   { item = 20750, weapon = "oil" }     an item you put on your main hand ("oil" or "imbue")
--   { item = 13444, count = true }       an item you only carry (potions, runes, reagents)
--   { spell = "Mage Armor" }             a spell you cast on yourself (its buff is tracked)
--   { spell = "Conjure Water", makes = 8079 }   a spell that makes an item (counted)
--   { aura = { "Power Word: Fortitude", "Prayer of Fortitude" }, icon = 135987 }
--                                        a buff someone else gives you (watch only)
--
-- Optional on any slot:
--   want     how many to carry (counted slots) or how many one raid uses
--            (buff items); the Shopping window buys up to want x raids
--   protect  how a click works: "click", "shift", "confirm", "off"
--   off      true: kept in the list but hidden from the window
--
-- Presets are lists like that, made for you the first time. Once saved, a list
-- is yours: what you see is what is in it.

local ADDON_NAME, ns = ...

-- A frost mage list (built from the Dec 2026 stacking research: one buff per
-- stat on Forever, so Intellect elixirs are not in it; Elixir of the Owl is,
-- for its crit).
local function FrostMage(knows)
    local intellect = knows("Arcane Brilliance") and "Arcane Brilliance" or "Arcane Intellect"
    return {
        { name = "Before you buff", slots = {
            { spell = "Conjure Water", makes = 8079, want = 20 },
            { spell = "Conjure Mana Ruby", makes = 8008, want = 1 },
        } },
        { name = "Flask and spells", slots = {
            { item = 13512, want = 1, protect = "confirm" },     -- Flask of Supreme Power
            { spell = intellect },
            { spell = "Mage Armor" },
        } },
        { name = "Elixirs", slots = {
            { item = 13454, want = 3 },                          -- Greater Arcane Elixir
            { item = 250337, want = 5 },                         -- Elixir of the Owl
            { item = 250341, want = 5 },                         -- Greater Mageblood Elixir
        } },
        { name = "Right before the pull", slots = {
            { item = 17708, want = 5 },                          -- Elixir of Frost Power
            { item = 20750, weapon = "oil", want = 5 },          -- Wizard Oil
            { item = 277501, weapon = "imbue", want = 3 },       -- Scroll of Imbue Greater Frost
            { item = 13935, want = 10 },                         -- Baked Salmon
        } },
        { name = "Carry", slots = {
            { item = 13444, count = true, want = 5 },            -- Major Mana Potion
            { item = 20520, count = true, want = 5 },            -- Dark Rune
            { item = 12662, count = true },                      -- Demonic Rune
            { item = 13446, count = true, want = 3 },            -- Major Healing Potion
            { item = 250936, count = true, want = 5 },           -- Superior Spellblasting Potion
            { item = 17020, count = true, want = 20 },           -- Arcane Powder
        } },
        { name = "From others", slots = {
            { aura = { "Power Word: Fortitude", "Prayer of Fortitude" }, icon = 135987 },
            { aura = { "Mark of the Wild", "Gift of the Wild" }, icon = 136078 },
            { aura = { "Blessing of Kings", "Greater Blessing of Kings" }, icon = 135995 },
            { aura = { "Blessing of Wisdom", "Greater Blessing of Wisdom" }, icon = 135970 },
            { aura = { "Divine Spirit", "Prayer of Spirit" }, icon = 135898 },
        } },
    }
end

ns.PRESETS = {
    { name = "Frost Mage", class = "MAGE", build = FrostMage },
}

-- How clicking a slot works, chosen per slot in Settings.
ns.PROTECT = {
    { key = "click",   text = "Click" },             -- click uses it (shift-click if it's already up)
    { key = "shift",   text = "Shift-click" },       -- only shift-click uses it
    { key = "confirm", text = "Ask first" },         -- click opens a confirm box
    { key = "off",     text = "Can't click" },       -- clicks do nothing
}

ns.WARN_CHOICES = { 300, 600, 900 }         -- seconds: "running low" under this
ns.RAID_CHOICES = { 1, 2, 3 }               -- Shopping: stock up for this many raids

ns.DEFAULTS = {
    lists = {},          -- [name] = { groups }, your saved lists
    active = nil,        -- name of the list in use
    warn = 300,
    shown = false,
    raids = 1,
    oilEnchants = {},    -- [enchantID] = itemID, learned when you use an oil here
}
