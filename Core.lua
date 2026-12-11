-- Raid Prep: the active list, the state of every slot in it (have it? running?
-- how long left?), and the slash command. The window lives in UI.lua.

local ADDON_NAME, ns = ...

ns.ENTRIES = {}        -- flat, in order: { slot = <saved slot>, group = <group name>, kind, key }
ns.GROUPS = {}         -- in order: { name, entries = { ... } }
ns.state = {}          -- [entry.key] = { status, left, count, target, item, spell, spellID, name, icon }

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Raid Prep:|r " .. tostring(msg))
end
ns.Print = Print

function ns.InCombat() return InCombatLockdown and InCombatLockdown() or false end

local function Merge(db, defaults)
    for k, v in pairs(defaults) do
        if db[k] == nil then db[k] = type(v) == "table" and {} or v end
    end
    return db
end

local function Copy(t)
    if type(t) ~= "table" then return t end
    local c = {}
    for k, v in pairs(t) do c[k] = Copy(v) end
    return c
end

-- Game lookups ----------------------------------------------------------------

local GetItemCount = (C_Item and C_Item.GetItemCount) or GetItemCount
local GetItemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
local GetItemIcon  = (C_Item and C_Item.GetItemIconByID) or GetItemIcon

local function ItemName(id)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
    if not name and GetItemInfo then name = GetItemInfo(id) end
    if not name and C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
    return name
end
ns.ItemName = ItemName

local function SpellInfo(name)
    if C_Spell and C_Spell.GetSpellInfo then
        local info = C_Spell.GetSpellInfo(name)
        if info then return info.name, info.iconID, info.spellID end
        return nil
    end
    local n, _, icon, _, _, _, id = GetSpellInfo(name)
    return n, icon, id
end

-- The spell if you know it: name, icon, id.
local function Knows(name)
    local n, icon, id = SpellInfo(name)
    if not n then return nil end
    if id and IsPlayerSpell and not IsPlayerSpell(id) then
        if not (IsSpellKnown and IsSpellKnown(id)) then return nil end
    end
    return n, icon, id
end
ns.Knows = Knows

local function Count(id) return GetItemCount(id) or 0 end
local GetItemInfoInstant = GetItemInfoInstant or (C_Item and C_Item.GetItemInfoInstant)

local IsEquippable = (C_Item and C_Item.IsEquippableItem) or IsEquippableItem
local IsEquipped   = (C_Item and C_Item.IsEquippedItem) or IsEquippedItem

-- Auras on you ---------------------------------------------------------------------

local aurasByName, aurasById = {}, {}

-- Forever hides aura data from addons at some times (in combat, boss
-- fights): reading it then is an error. When that happens keep what was
-- read last and return false.
local function ScanAuras()
    local byName, byId = {}, {}
    for i = 1, 60 do
        local name, id, expires
        if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
            local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
            if not ok then return false end
            if not a then break end
            if issecretvalue and (issecretvalue(a.name) or issecretvalue(a.expirationTime)) then return false end
            name, id, expires = a.name, a.spellId, a.expirationTime
        else
            local n, _, _, _, _, exp, _, _, _, sid = UnitBuff("player", i)
            if not n then break end
            name, id, expires = n, sid, exp
        end
        local left = (expires and expires > 0) and (expires - GetTime()) or math.huge
        local aura = { name = name, id = id, left = left }
        if name and (not byName[name] or byName[name].left < left) then byName[name] = aura end
        if id then byId[id] = aura end
    end
    wipe(aurasByName); wipe(aurasById)
    for k, v in pairs(byName) do aurasByName[k] = v end
    for k, v in pairs(byId) do aurasById[k] = v end
    return true
end

local function FindAura(names, ids)
    local best
    for _, n in ipairs(names or {}) do
        local a = aurasByName[n]
        if a and (not best or a.left > best.left) then best = a end
    end
    for _, id in ipairs(ids or {}) do
        local a = aurasById[id]
        if a and (not best or a.left > best.left) then best = a end
    end
    return best
end

-- Temporary weapon enchants: every one the game reports. On Forever a staff
-- can hold an oil and an imbue at once, and they come back as two entries
-- (main and off hand of GetWeaponEnchantInfo, or typed entries from
-- C_Item.GetWeaponEnchantInfo: 2 = oil, 3 = imbue).
local function AllEnchants()
    local list, seen = {}, {}
    local function Add(rec)
        local k = tostring(rec.id) .. ":" .. math.floor(rec.left / 5)
        if rec.left > 0 and not seen[k] then seen[k] = true; list[#list + 1] = rec end
    end
    if C_Item and C_Item.GetWeaponEnchantInfo then
        local ok, t = pcall(C_Item.GetWeaponEnchantInfo)
        if ok and type(t) == "table" then
            for _, e in ipairs(t) do
                Add({ left = (e.expiration or e.expirationMS or 0) / 1000, charges = e.charges,
                      id = e.enchantID or e.id, type = e.enchantType or e.type })
            end
        end
    end
    if GetWeaponEnchantInfo then
        local r = { GetWeaponEnchantInfo() }
        for i = 0, 2 do
            if r[i * 4 + 1] then
                Add({ left = (r[i * 4 + 2] or 0) / 1000, charges = r[i * 4 + 3], id = r[i * 4 + 4] })
            end
        end
    end
    return list
end
ns.AllEnchants = AllEnchants

-- The main-hand tooltip's lines. Temporary enchants show there by name, in
-- green, with time left: "Wizard Oil (29 min) (5 Charges)".
local scanTip
local function WeaponLines()
    local lines = {}
    if C_TooltipInfo and C_TooltipInfo.GetInventoryItem then
        local ok, data = pcall(C_TooltipInfo.GetInventoryItem, "player", 16)
        if ok and data and data.lines then
            for _, l in ipairs(data.lines) do
                if l.leftText then lines[#lines + 1] = l.leftText end
            end
            return lines
        end
    end
    if not scanTip then
        scanTip = CreateFrame("GameTooltip", "RaidPrepScanTip", nil, "GameTooltipTemplate")
    end
    scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
    scanTip:ClearLines()
    scanTip:SetInventoryItem("player", 16)
    for i = 1, scanTip:NumLines() do
        local fs = _G["RaidPrepScanTipTextLeft" .. i]
        local t = fs and fs:GetText()
        if t then lines[#lines + 1] = t end
    end
    scanTip:Hide()
    return lines
end
ns.WeaponLines = WeaponLines

local function ParseLeft(line)
    local h = tonumber(line:match("%((%d+) [Hh]ours?%)") or line:match("%((%d+) hrs?%)"))
    if h then return h * 3600 end
    local m = tonumber(line:match("%((%d+) min%)") or line:match("%((%d+) [Mm]inutes?%)"))
    if m then return m * 60 end
    local sec = tonumber(line:match("%((%d+) sec%)") or line:match("%((%d+) [Ss]econds?%)"))
    if sec then return sec end
end

-- The names an item's enchant could go by: the item, the item without
-- "Scroll of", and the spell the item casts.
local function EnchantNames(itemID)
    local names = {}
    local n = ItemName(itemID)
    if n then
        names[#names + 1] = n
        local short = n:gsub("^Scroll of ", "")
        if short ~= n then names[#names + 1] = short end
        -- "Imbue Greater Frost" may read "Greater Frost Imbue" on the weapon
        local what = short:match("^Imbue (.+)$")
        if what then names[#names + 1] = what .. " Imbue" end
    end
    local sname = GetItemSpell(itemID)
    if sname then names[#names + 1] = sname end
    return names
end

-- The weapon enchant that belongs to one slot, found by name in the
-- main-hand tooltip; time left and charges come from the same line.
local function EnchantFor(itemID)
    local names = EnchantNames(itemID)
    for _, line in ipairs(WeaponLines()) do
        for _, n in ipairs(names) do
            if line:find(n, 1, true) and line:find("%(") then
                return { left = ParseLeft(line) or math.huge, charges = tonumber(line:match("%((%d+) [Cc]harges?%)")),
                         line = line }
            end
        end
    end
end

-- Lists ---------------------------------------------------------------------------------

local function KindOf(slot)
    if slot.aura then return "watch" end
    if slot.spell then return slot.makes and "conjure" or "spell" end
    if slot.item then
        if slot.count then return "carry" end
        if slot.weapon then return slot.weapon == "imbue" and "imbue" or "oil" end
        return "item"
    end
end

function ns.ActiveList()
    return ns.db.lists[ns.db.active or ""]
end

-- Flatten the active list into ns.ENTRIES / ns.GROUPS.
function ns.Rebuild()
    wipe(ns.ENTRIES); wipe(ns.GROUPS); wipe(ns.state)
    local list = ns.ActiveList() or {}
    for gi, group in ipairs(list) do
        local g = { name = group.name, entries = {} }
        for si, slot in ipairs(group.slots or {}) do
            local kind = KindOf(slot)
            if kind then
                local e = { slot = slot, group = group.name, kind = kind, key = gi .. ":" .. si }
                g.entries[#g.entries + 1] = e
                ns.ENTRIES[#ns.ENTRIES + 1] = e
            end
        end
        ns.GROUPS[#ns.GROUPS + 1] = g
    end
end

local function EnsureList()
    if ns.ActiveList() then return end
    local _, class = UnitClass("player")
    for _, preset in ipairs(ns.PRESETS) do
        if preset.class == class then
            if not ns.db.lists[preset.name] then
                ns.db.lists[preset.name] = Copy(preset.build(function(n) return Knows(n) ~= nil end))
            end
            ns.db.active = preset.name
            return
        end
    end
    ns.db.lists["My list"] = ns.db.lists["My list"] or {}
    ns.db.active = "My list"
end

function ns.IsOn(entry) return not entry.slot.off end
function ns.SetOn(entry, on) entry.slot.off = (not on) or nil end
function ns.Protect(entry) return entry.slot.protect or "click" end
function ns.SetProtect(entry, key) entry.slot.protect = (key ~= "click") and key or nil end
function ns.Clickable(entry) return entry.kind ~= "carry" and entry.kind ~= "watch" end

-- One slot's state ------------------------------------------------------------------

local function Timed(st, left)
    st.left = left
    st.status = (left ~= math.huge and left <= ns.db.warn) and "low" or "active"
end

local function Counted(st, have, want)
    st.count, st.target = have, want
    if want and want > 0 then
        st.status = (have >= want) and "ready" or (have > 0 and "low" or "none")
    else
        st.status = have > 0 and "ready" or "none"
    end
end

local function Evaluate(entry)
    local slot, k = entry.slot, entry.kind
    local st = { status = "missing" }

    if k == "item" then
        local id = slot.item
        local sname, sid = GetItemSpell(id)
        local aura
        local _, _, _, _, _, classID, subclassID = GetItemInfoInstant(id)
        if sname == "Food" or (classID == 0 and subclassID == 5) then
            -- any food: the buff you are after is Well Fed; while you sit and
            -- eat you have the food's own buff ("Food", or its spell)
            aura = FindAura({ "Well Fed" })
            if not aura and (aurasByName["Food"] or FindAura({ sname }, { sid })) then st.status = "eating" end
        else
            aura = FindAura({ sname }, { sid })
        end
        if IsEquippable and IsEquippable(id) then
            -- gear with a use effect (a staff, a trinket): only usable while worn,
            -- and /use from your bags would equip it, so never offer that
            st.equippable = true
            st.item = (IsEquipped and IsEquipped(id)) and id or nil
            st.count = nil
            if aura then Timed(st, aura.left)
            elseif not st.item then st.status = "unworn" end
        else
            st.count = Count(id)
            st.item = st.count > 0 and id or nil
            if aura then Timed(st, aura.left)
            elseif st.status ~= "eating" and not st.item then st.status = "none" end
        end
        st.itemID, st.icon, st.name = id, GetItemIcon(id), ItemName(id)

    elseif k == "oil" or k == "imbue" then
        local id = slot.item
        local e = EnchantFor(id)
        if not e then
            -- some imbues may show as a buff on you instead
            local sname, sid = GetItemSpell(id)
            local aura = sname and FindAura({ sname }, { sid })
            if aura then e = { left = aura.left } end
        end
        st.count = Count(id)
        st.item = st.count > 0 and id or nil
        if e then
            Timed(st, e.left)
            st.charges = e.charges
        elseif not st.item then
            st.status = "none"
        end
        st.itemID, st.icon, st.name = id, GetItemIcon(id), ItemName(id)

    elseif k == "carry" then
        local id = slot.item
        Counted(st, Count(id), slot.want)
        st.itemID, st.icon, st.name = id, GetItemIcon(id), ItemName(id)

    elseif k == "spell" then
        local n, icon, id = Knows(slot.spell)
        st.spell, st.spellID = n, id
        local aura = FindAura({ slot.spell })
        if aura then Timed(st, aura.left)
        elseif not n then st.status = "none" end
        local _, anyIcon = SpellInfo(slot.spell)
        st.icon, st.name = icon or anyIcon, slot.spell

    elseif k == "conjure" then
        local n, icon, id = Knows(slot.spell)
        st.spell, st.spellID = n, id
        Counted(st, Count(slot.makes), slot.want or 1)
        if st.status == "none" and n then st.status = "missing" end
        st.makes = slot.makes
        st.icon, st.name = icon or GetItemIcon(slot.makes), slot.spell

    elseif k == "watch" then
        local names = type(slot.aura) == "table" and slot.aura or { slot.aura }
        local aura = FindAura(names)
        if aura then Timed(st, aura.left) end
        st.name = aura and aura.name or names[1]
        local _, icon = SpellInfo(names[1])
        st.icon = slot.icon or icon
    end
    return st
end

-- Whether a click should do anything. Locked: already up with time to spare,
-- eating, or nothing to use. Shift-click goes through (Settings can change that).
function ns.Locked(entry, st)
    if not ns.Clickable(entry) then return true end
    if st.status == "active" or st.status == "eating" or st.status == "unworn" then return true end
    if entry.kind == "spell" or entry.kind == "conjure" then return not st.spell end
    return not st.item
end

-- What the secure button should do, as attribute values.
function ns.Action(entry, st)
    local k = entry.kind
    if (k == "spell" or k == "conjure") and st.spell then
        return "spell", "spell", st.spell
    elseif k == "item" and st.item then
        return "macro", "macrotext", "/use item:" .. st.item
    elseif (k == "oil" or k == "imbue") and st.item then
        return "macro", "macrotext", "/use item:" .. st.item .. "\n/use 16"
    end
end

-- Refresh ----------------------------------------------------------------------------

local function RefreshNow()
    -- Nothing here matters mid-fight, and Forever hides buffs from addons
    -- then: wait for the fight to end (PLAYER_REGEN_ENABLED refreshes).
    if ns.InCombat() then return end
    if not ScanAuras() then return end
    for _, entry in ipairs(ns.ENTRIES) do
        ns.state[entry.key] = Evaluate(entry)
    end
    if ns.UpdateWindow then ns.UpdateWindow() end
end

-- A mistake in here must never flood the game with errors: catch it, say it
-- once in chat, and keep the first one (with where it happened) in saved
-- variables so it can be read after you log out.
local errorSaid = false
function ns.Refresh()
    local ok, err = xpcall(RefreshNow, function(e)
        return tostring(e) .. "\n" .. (debugstack and debugstack(2, 6, 0) or "")
    end)
    if not ok then
        if ns.db then
            ns.db.errors = ns.db.errors or {}
            if #ns.db.errors < 5 then
                ns.db.errors[#ns.db.errors + 1] = { when = date and date("%Y-%m-%d %H:%M:%S"), combat = ns.InCombat(), err = err }
            end
        end
        if not errorSaid then
            errorSaid = true
            Print("hit an error and skipped it (shown once): " .. (tostring(err):match("^[^\n]*") or "?"))
        end
    end
end

function ns.NoteOilUse() end   -- kept for the UI; names need no learning

-- Events ------------------------------------------------------------------------------

local frame = CreateFrame("Frame")
local pending = false
local function Soon()
    if pending then return end
    pending = true
    C_Timer.After(0.2, function() pending = false; ns.Refresh() end)
end

frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        RaidPrepCharDB = Merge(RaidPrepCharDB or {}, ns.DEFAULTS)
        ns.db = RaidPrepCharDB
        -- settings from 0.3 and earlier, before lists
        ns.db.off, ns.db.protect, ns.db.armor, ns.db.water = nil, nil, nil, nil
    elseif event == "PLAYER_LOGIN" then
        EnsureList()
        ns.Rebuild()
        if ns.BuildWindow then ns.BuildWindow() end
        ns.Refresh()
        if ns.db.shown and ns.ShowWindow then ns.ShowWindow() end
    elseif event == "UNIT_AURA" then
        if arg1 == "player" then Soon() end
    elseif event == "UNIT_INVENTORY_CHANGED" then
        if arg1 == "player" then Soon() end
    elseif ns.db and ns.db.active then
        Soon()
    end
end)
for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "UNIT_AURA", "BAG_UPDATE_DELAYED",
    "UNIT_INVENTORY_CHANGED", "PLAYER_REGEN_ENABLED", "SPELLS_CHANGED", "PLAYER_ALIVE",
    "PLAYER_UNGHOST", "PLAYER_ENTERING_WORLD", "GET_ITEM_INFO_RECEIVED" }) do
    pcall(frame.RegisterEvent, frame, e)
end

-- Slash command and minimap compartment ----------------------------------------------

SLASH_RAIDPREP1 = "/raidprep"
SLASH_RAIDPREP2 = "/prep"
SlashCmdList.RAIDPREP = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "settings" or msg == "options" or msg == "config" then
        if ns.ShowSettings then ns.ShowSettings() end
    elseif msg == "edit" or msg == "editor" or msg == "lists" then
        if ns.ShowEditor then ns.ShowEditor() end
    elseif msg == "shop" or msg == "shopping" then
        if ns.ShowShop then ns.ShowShop() end
    elseif msg == "debug" then
        Print("Weapon enchants:")
        for i, e in ipairs(AllEnchants()) do
            Print(("  %d: enchant %s, %d min left, charges %s, type %s, learned as %s"):format(i, tostring(e.id),
                math.floor(e.left / 60), tostring(e.charges), tostring(e.type),
                "-"))
        end
        Print("Your buffs:")
        for i = 1, 60 do
            local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
            if not ok then Print("  (buffs are hidden right now, try out of combat)"); break end
            if not a then break end
            local left = (a.expirationTime and a.expirationTime > 0) and math.floor((a.expirationTime - GetTime()) / 60) .. "m" or "-"
            Print(("  %s (spell %s, %s)"):format(tostring(a.name), tostring(a.spellId), left))
        end
        Print("Food in your list:")
        for _, e in ipairs(ns.ENTRIES) do
            if e.kind == "item" then
                local sname, sid = GetItemSpell(e.slot.item)
                local _, _, _, _, _, c, sc = GetItemInfoInstant(e.slot.item)
                if c == 0 and sc == 5 then
                    Print(("  %s: use spell %s (%s)"):format(tostring(ItemName(e.slot.item)), tostring(sname), tostring(sid)))
                end
            end
        end
        Print("Main-hand tooltip lines:")
        for _, l in ipairs(WeaponLines()) do Print("  " .. l) end
        Print("Raw GetWeaponEnchantInfo: " .. table.concat((function()
            local t = {} for _, v in ipairs({ GetWeaponEnchantInfo() }) do t[#t + 1] = tostring(v) end return t end)(), ", "))
    elseif msg == "reset" then
        if ns.ResetPosition then ns.ResetPosition() end
    else
        if ns.ToggleWindow then ns.ToggleWindow() end
    end
end

function RaidPrep_OnAddonCompartmentClick()
    if ns.ToggleWindow then ns.ToggleWindow() end
end
