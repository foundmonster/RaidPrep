-- Raid Prep: the list editor (/prep edit, or Edit in the window).
--
--   +------------------- Edit Lists --------------------+
--   | List: [Frost Mage  v]  [New][Copy][Rename][Delete] |
--   |       [Add preset v]                               |
--   | Add:  [drop]  [type a name or paste a link] [Add]  |
--   |       to group [Elixirs v]                         |
--   | +------------------------------------------------+ |
--   | | [Elixirs________]                    ^  v  x   | |
--   | |  ^ v [icon] Greater Arcane Elixir [Use v] [3] x| |
--   | |  ...                                           | |
--   | +------------------------------------------------+ |
--   | [+ Group]                                 [Done]   |
--   +----------------------------------------------------+
--
-- Every change saves at once and redraws the main window (after combat, if in
-- combat). Slots are real items, spells or buffs; see Data.lua for the format.

local ADDON_NAME, ns = ...

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local DIALOG_BACKDROP = {
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
}
local BOX_BACKDROP = {
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

local W, H, PAD = 600, 600, 22
local ROW = 30
local INNER = W - 2 * PAD - 30      -- scroll content width (room for the scroll bar)

local ed                             -- the editor frame
local rows = {}                      -- pooled row frames
local addGroup = 1                   -- group index new slots go into
local nameSeq = 0

local function Uniq(prefix)
    nameSeq = nameSeq + 1
    return prefix .. nameSeq
end

local function Copy(t)
    if type(t) ~= "table" then return t end
    local c = {}
    for k, v in pairs(t) do c[k] = Copy(v) end
    return c
end

local function List() return ns.ActiveList() end

-- Save, rebuild, redraw everything that shows the list.
local function Changed()
    ns.Rebuild()
    if ns.Layout then ns.Layout() end
    ns.Refresh()
    if ed and ed:IsShown() then ns.RenderEditor() end
    local s = _G.RaidPrepSettingsFrame
    if s and s:IsShown() then s:Hide(); s:Show() end
end
ns.ListChanged = Changed

-- Lists -------------------------------------------------------------------------------

local function Names()
    local t = {}
    for name in pairs(ns.db.lists) do t[#t + 1] = name end
    table.sort(t)
    return t
end

local function FreeName(base)
    if not ns.db.lists[base] then return base end
    local i = 2
    while ns.db.lists[base .. " " .. i] do i = i + 1 end
    return base .. " " .. i
end

local function SetActive(name)
    ns.db.active = name
    addGroup = 1
    Changed()
end

local function Ask(text, initial, onOK)
    StaticPopupDialogs["RAIDPREP_ASK"] = {
        text = text, button1 = ACCEPT or "Accept", button2 = CANCEL or "Cancel",
        hasEditBox = true, timeout = 0, whileDead = true, hideOnEscape = true,
        OnShow = function(self)
            local box = self.editBox or self.EditBox
            if box then box:SetText(initial or ""); box:HighlightText() end
        end,
        OnAccept = function(self)
            local box = self.editBox or self.EditBox
            local v = box and (box:GetText() or ""):match("^%s*(.-)%s*$")
            if v and v ~= "" then onOK(v) end
        end,
        EditBoxOnEnterPressed = function(self)
            local v = (self:GetText() or ""):match("^%s*(.-)%s*$")
            if v ~= "" then onOK(v) end
            self:GetParent():Hide()
        end,
    }
    StaticPopup_Show("RAIDPREP_ASK")
end

local function Confirm(text, onOK)
    StaticPopupDialogs["RAIDPREP_SURE"] = {
        text = text, button1 = YES or "Yes", button2 = NO or "No",
        timeout = 0, whileDead = true, hideOnEscape = true,
        OnAccept = onOK,
    }
    StaticPopup_Show("RAIDPREP_SURE")
end

local function NewList()
    Ask("Name for the new list:", FreeName("Custom 1"):gsub(" 1 (%d+)$", " %1"), function(name)
        if ns.db.lists[name] then return ns.Print("There is already a list called " .. name .. ".") end
        ns.db.lists[name] = { { name = "Group 1", slots = {} } }
        SetActive(name)
    end)
end

local function CopyList()
    local cur = ns.db.active
    if not List() then return end
    Ask("Name for the copy:", FreeName(cur .. " copy"), function(name)
        if ns.db.lists[name] then return ns.Print("There is already a list called " .. name .. ".") end
        ns.db.lists[name] = Copy(List())
        SetActive(name)
    end)
end

local function RenameList()
    local cur = ns.db.active
    if not List() then return end
    Ask("New name for " .. cur .. ":", cur, function(name)
        if name == cur then return end
        if ns.db.lists[name] then return ns.Print("There is already a list called " .. name .. ".") end
        ns.db.lists[name], ns.db.lists[cur] = ns.db.lists[cur], nil
        SetActive(name)
    end)
end

local function DeleteList()
    local cur = ns.db.active
    if not List() then return end
    Confirm("Delete the list \"" .. cur .. "\"? This can't be undone.", function()
        ns.db.lists[cur] = nil
        local names = Names()
        if #names == 0 then ns.db.lists["Custom 1"] = { { name = "Group 1", slots = {} } }; names = { "Custom 1" } end
        SetActive(names[1])
    end)
end

local function AddPreset(preset)
    local name = FreeName(preset.name)
    ns.db.lists[name] = Copy(preset.build(function(n) return ns.Knows(n) ~= nil end))
    SetActive(name)
    ns.Print("Added the " .. preset.name .. " preset as \"" .. name .. "\".")
end

-- Adding slots ---------------------------------------------------------------------------

local GetItemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant

local function TargetGroup()
    local list = List()
    if not list then return nil end
    if #list == 0 then list[1] = { name = "Group 1", slots = {} } end
    if not list[addGroup] then addGroup = #list end
    return list[addGroup]
end

local function AddSlot(slot, what)
    local g = TargetGroup()
    if not g then return end
    g.slots = g.slots or {}
    g.slots[#g.slots + 1] = slot
    ns.Print("Added " .. what .. " to " .. (g.name or "the list") .. ".")
    Changed()
end

-- A new item, typed by the game's item category: elixirs, flasks, food and
-- scrolls are used on you; weapon enhancements (oils) go on the weapon;
-- potions, runes, reagents and the rest are just counted. Change it in the row.
local function AddItem(id)
    local name = ns.ItemName(id) or ("item " .. id)
    local _, _, _, _, _, classID, subID = GetItemInfoInstant(id)
    local slot = { item = id }
    local IsEquippable = (C_Item and C_Item.IsEquippableItem) or IsEquippableItem
    if IsEquippable and IsEquippable(id) then
        -- gear with a use effect (a staff, a trinket): used while worn
    elseif classID == 0 then
        if subID == 6 then slot.weapon = "oil"
        elseif not (subID == 2 or subID == 3 or subID == 4 or subID == 5) then slot.count = true end
    elseif classID ~= nil or not GetItemSpell(id) then
        slot.count = true
    end
    local how = slot.count and " (counted)" or slot.weapon and " (weapon oil)" or ""
    if IsEquippable and IsEquippable(id) and not GetItemSpell(id) then
        ns.Print(name .. " has no use effect, so it will only show whether it's worn.")
    end
    AddSlot(slot, name .. how)
end

local function AddSpell(name)
    AddSlot({ spell = name }, name)
end

-- Text from the add box: an item link, a spell link, a spell you know,
-- an item name the game knows, or else a buff to watch for.
local function AddFromText(text)
    text = (text or ""):match("^%s*(.-)%s*$")
    if text == "" then return end
    local itemID = tonumber(text:match("|Hitem:(%d+)") or text:match("^item:(%d+)$"))
    if itemID then return AddItem(itemID) end
    local spellID = tonumber(text:match("|Hspell:(%d+)"))
    if spellID then
        local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(spellID)
        local n = info and info.name or (GetSpellInfo and GetSpellInfo(spellID))
        if n then return AddSpell(n) end
    end
    if ns.Knows(text) then return AddSpell(ns.Knows(text)) end
    local id = GetItemInfoInstant and GetItemInfoInstant(text)
    if id then return AddItem(id) end
    AddSlot({ aura = { text } }, text .. " (buff to watch)")
end

-- Whatever is on the cursor: an item from your bags or a spell from your spellbook.
local function TakeCursor()
    local kind, a, b, c = GetCursorInfo()
    if kind == "item" then
        ClearCursor()
        AddItem(a)
        return true
    elseif kind == "spell" then
        local id = c or a
        local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(id)
        local n = info and info.name
        if not n and GetSpellBookItemName then n = GetSpellBookItemName(a, b) end
        ClearCursor()
        if n then AddSpell(n); return true end
    end
end

-- Moving and removing ---------------------------------------------------------------------

local function MoveSlot(gi, si, dir)
    local list = List()
    local g = list[gi]
    local slot = g.slots[si]
    local to = si + dir
    if to >= 1 and to <= #g.slots then
        g.slots[si], g.slots[to] = g.slots[to], g.slots[si]
    else
        local ng = list[gi + dir]
        if not ng then return end
        table.remove(g.slots, si)
        ng.slots = ng.slots or {}
        if dir < 0 then table.insert(ng.slots, slot) else table.insert(ng.slots, 1, slot) end
    end
    Changed()
end

local function RemoveSlot(gi, si)
    table.remove(List()[gi].slots, si)
    Changed()
end

local function MoveGroup(gi, dir)
    local list = List()
    local to = gi + dir
    if to < 1 or to > #list then return end
    list[gi], list[to] = list[to], list[gi]
    if addGroup == gi then addGroup = to elseif addGroup == to then addGroup = gi end
    Changed()
end

local function RemoveGroup(gi)
    local list = List()
    local g = list[gi]
    local function Do()
        table.remove(list, gi)
        if addGroup > #list then addGroup = math.max(1, #list) end
        Changed()
    end
    if g.slots and #g.slots > 0 then
        Confirm(("Remove the group \"%s\" and its %d slots?"):format(g.name or "", #g.slots), Do)
    else
        Do()
    end
end

local function AddGroup()
    local list = List()
    if not list then return end
    list[#list + 1] = { name = "Group " .. (#list + 1), slots = {} }
    addGroup = #list
    Changed()
end

-- Slot types ---------------------------------------------------------------------------------

local TYPES = {
    item = {
        { key = "use",   text = "Use on me",    set = function(s) s.weapon, s.count = nil, nil end },
        { key = "oil",   text = "Weapon oil",   set = function(s) s.weapon, s.count = "oil", nil end },
        { key = "imbue", text = "Weapon imbue", set = function(s) s.weapon, s.count = "imbue", nil end },
        { key = "count", text = "Just count",   set = function(s) s.weapon, s.count = nil, true end },
    },
    spell = {
        { key = "cast",    text = "Cast on me", set = function(s) s.makes = nil end },
        { key = "conjure", text = "Makes item", set = function(s) s.makes = s.makes or 0 end },
    },
}

local function TypeOf(slot)
    if slot.item then
        if slot.count then return "count" end
        if slot.weapon == "imbue" then return "imbue" end
        if slot.weapon then return "oil" end
        return "use"
    elseif slot.spell then
        return slot.makes and "conjure" or "cast"
    end
end

-- Rows -----------------------------------------------------------------------------------

local function Arrow(parent, up)
    local b = CreateFrame("Button", nil, parent, up and "UIPanelScrollUpButtonTemplate" or "UIPanelScrollDownButtonTemplate")
    b:SetSize(18, 18)
    return b
end

local function Cross(parent)
    local b = CreateFrame("Button", nil, parent, "UIPanelCloseButton")
    b:SetSize(24, 24)
    return b
end

local function IconInfo(slot)
    local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
    if slot.item then return GetItemIcon(slot.item), ns.ItemName(slot.item) or ("item " .. slot.item) end
    if slot.spell then
        local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(slot.spell)
        return info and info.iconID, slot.spell
    end
    if slot.aura then
        local names = type(slot.aura) == "table" and slot.aura or { slot.aura }
        local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(names[1])
        return slot.icon or (info and info.iconID), table.concat(names, " / ")
    end
end

local function MakeRow(i)
    local r = CreateFrame("Frame", nil, ed.content)
    r:SetSize(INNER, ROW)

    -- group header parts
    r.gname = CreateFrame("EditBox", nil, r, "InputBoxTemplate")
    r.gname:SetSize(220, 20)
    r.gname:SetPoint("LEFT", r, "LEFT", 6, 0)
    r.gname:SetAutoFocus(false)
    r.gname:SetFontObject(GameFontNormal)
    local function SaveName(self)
        local g = r.group
        local v = (self:GetText() or ""):match("^%s*(.-)%s*$")
        if g and v ~= "" and v ~= g.name then g.name = v; Changed() end
        self:ClearFocus()
    end
    r.gname:SetScript("OnEnterPressed", SaveName)
    r.gname:SetScript("OnEditFocusLost", SaveName)
    r.gname:SetScript("OnEscapePressed", function(self) self:SetText(r.group and r.group.name or ""); self:ClearFocus() end)
    r.gpick = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    r.gpick:SetPoint("LEFT", r.gname, "RIGHT", 10, 0)

    -- slot parts
    r.up, r.down = Arrow(r, true), Arrow(r, false)
    r.up:SetPoint("LEFT", r, "LEFT", 14, 0)
    r.down:SetPoint("LEFT", r.up, "RIGHT", 0, 0)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(22, 22)
    r.icon:SetPoint("LEFT", r.down, "RIGHT", 6, 0)
    r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    r.name = r:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
    r.name:SetWidth(170); r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)

    local ddName = Uniq("RaidPrepEditType")
    r.type = CreateFrame("Frame", ddName, r, "UIDropDownMenuTemplate")
    r.type:SetPoint("LEFT", r, "LEFT", 236, -2)
    UIDropDownMenu_SetWidth(r.type, 96)
    UIDropDownMenu_JustifyText(r.type, "LEFT")
    UIDropDownMenu_Initialize(r.type, function(_, level)
        local slot = r.slot
        if not slot then return end
        local choices = slot.item and TYPES.item or slot.spell and TYPES.spell or {}
        for _, t in ipairs(choices) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = t.text
            info.checked = TypeOf(slot) == t.key
            info.func = function()
                t.set(slot)
                if CloseDropDownMenus then CloseDropDownMenus() end
                Changed()
            end
            UIDropDownMenu_AddButton(info, level)
        end
    end)
    r.typeText = r:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    r.typeText:SetPoint("LEFT", r, "LEFT", 256, 0)

    -- "makes" drop box for conjure spells: drop the item the spell makes
    r.makes = CreateFrame("Button", nil, r, BACKDROP_TEMPLATE)
    r.makes:SetSize(24, 24)
    r.makes:SetPoint("LEFT", r, "LEFT", 372, 0)
    if r.makes.SetBackdrop then r.makes:SetBackdrop(BOX_BACKDROP); r.makes:SetBackdropColor(0, 0, 0, 1) end
    r.makes.icon = r.makes:CreateTexture(nil, "ARTWORK")
    r.makes.icon:SetPoint("TOPLEFT", 4, -4); r.makes.icon:SetPoint("BOTTOMRIGHT", -4, 4)
    local function DropMakes()
        local kind, id = GetCursorInfo()
        if kind == "item" and r.slot then
            ClearCursor()
            r.slot.makes = id
            Changed()
        end
    end
    r.makes:SetScript("OnReceiveDrag", DropMakes)
    r.makes:SetScript("OnClick", DropMakes)
    r.makes:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if r.slot and r.slot.makes and r.slot.makes > 0 then
            GameTooltip:SetItemByID(r.slot.makes)
            GameTooltip:AddLine("Drop a different item here to change it.", 0.6, 0.6, 0.6)
        else
            GameTooltip:AddLine("Drop the item this spell makes here,")
            GameTooltip:AddLine("so Raid Prep can count it.", 1, 1, 1)
        end
        GameTooltip:Show()
    end)
    r.makes:SetScript("OnLeave", function() GameTooltip:Hide() end)

    r.wantLabel = r:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    r.wantLabel:SetPoint("LEFT", r, "LEFT", 404, 0)
    r.wantLabel:SetText("Want")
    r.want = CreateFrame("EditBox", nil, r, "InputBoxTemplate")
    r.want:SetSize(34, 20)
    r.want:SetPoint("LEFT", r.wantLabel, "RIGHT", 8, 0)
    r.want:SetAutoFocus(false)
    r.want:SetNumeric(true)
    r.want:SetMaxLetters(3)
    local function SaveWant(self)
        local slot = r.slot
        if not slot then return end
        local v = tonumber(self:GetText())
        if v == 0 then v = nil end
        if slot.want ~= v then slot.want = v; Changed() end
        self:ClearFocus()
    end
    r.want:SetScript("OnEnterPressed", SaveWant)
    r.want:SetScript("OnEditFocusLost", SaveWant)
    r.want:SetScript("OnEscapePressed", function(self) self:SetText(r.slot and r.slot.want or ""); self:ClearFocus() end)
    r.want:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Want")
        GameTooltip:AddLine("Items you count or conjure: how many to have.", 1, 1, 1, true)
        GameTooltip:AddLine("Items you use: how many one raid uses.", 1, 1, 1, true)
        GameTooltip:AddLine("Shopping buys up to this times the number of raids.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    r.want:SetScript("OnLeave", function() GameTooltip:Hide() end)

    r.x = Cross(r)
    r.x:SetPoint("RIGHT", r, "RIGHT", 0, 0)
    r.gup, r.gdown = Arrow(r, true), Arrow(r, false)
    r.gdown:SetPoint("RIGHT", r.x, "LEFT", -4, 0)
    r.gup:SetPoint("RIGHT", r.gdown, "LEFT", 0, 0)

    -- hovering a slot row shows the real tooltip
    r:EnableMouse(true)
    r:SetScript("OnEnter", function(self)
        local slot = self.slot
        if not slot then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if slot.item then GameTooltip:SetItemByID(slot.item)
        elseif slot.spell then
            local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(slot.spell)
            if info and GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(info.spellID)
            else GameTooltip:AddLine(slot.spell) end
        else
            GameTooltip:AddLine((select(2, IconInfo(slot))))
            GameTooltip:AddLine("A buff someone else gives you: shown, not clicked.", 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- clicking a group header picks it as where new slots go
    r:SetScript("OnMouseDown", function(self)
        if self.groupIndex and not self.slot then addGroup = self.groupIndex; ns.RenderEditor() end
    end)

    rows[i] = r
    return r
end

local function ShowParts(r, isGroup)
    for _, f in ipairs({ r.gname, r.gpick, r.gup, r.gdown }) do f:SetShown(isGroup) end
    for _, f in ipairs({ r.up, r.down, r.icon, r.name, r.type, r.typeText, r.makes, r.wantLabel, r.want }) do
        f:SetShown(not isGroup)
    end
end

function ns.RenderEditor()
    if not ed then return end
    local list = List() or {}
    UIDropDownMenu_SetText(ed.pick, ns.db.active or "(none)")
    if addGroup > #list then addGroup = math.max(1, #list) end
    UIDropDownMenu_SetText(ed.toGroup, list[addGroup] and list[addGroup].name or "(no groups)")

    local n, y = 0, 0
    for gi, g in ipairs(list) do
        n = n + 1
        local r = rows[n] or MakeRow(n)
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", ed.content, "TOPLEFT", 0, y)
        r.group, r.groupIndex, r.slot = g, gi, nil
        ShowParts(r, true)
        r.gname:SetText(g.name or "")
        r.gname:SetCursorPosition(0)
        r.gpick:SetText(gi == addGroup and "|cff20dd20new slots go here|r" or "")
        r.gup:SetScript("OnClick", function() MoveGroup(gi, -1) end)
        r.gdown:SetScript("OnClick", function() MoveGroup(gi, 1) end)
        r.x:SetScript("OnClick", function() RemoveGroup(gi) end)
        r:Show()
        y = y - ROW

        for si, slot in ipairs(g.slots or {}) do
            n = n + 1
            local s = rows[n] or MakeRow(n)
            s:ClearAllPoints(); s:SetPoint("TOPLEFT", ed.content, "TOPLEFT", 0, y)
            s.group, s.groupIndex, s.slot = g, gi, slot
            ShowParts(s, false)
            local icon, name = IconInfo(slot)
            s.icon:SetTexture(icon or 134400)
            s.name:SetText(name or "?")
            local t = TypeOf(slot)
            if t then
                local choices = slot.item and TYPES.item or TYPES.spell
                for _, c in ipairs(choices) do
                    if c.key == t then UIDropDownMenu_SetText(s.type, c.text) end
                end
                s.type:Show(); s.typeText:Hide()
            else
                s.type:Hide(); s.typeText:Show(); s.typeText:SetText("Watch buff")
            end
            local conj = slot.spell and slot.makes
            s.makes:SetShown(conj and true or false)
            if conj then
                local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
                s.makes.icon:SetTexture(slot.makes > 0 and GetItemIcon(slot.makes) or "Interface\\PaperDoll\\UI-Backpack-EmptySlot")
            end
            local wantable = not slot.aura
            s.want:SetShown(wantable); s.wantLabel:SetShown(wantable)
            s.want:SetText(slot.want and tostring(slot.want) or "")
            s.up:SetScript("OnClick", function() MoveSlot(gi, si, -1) end)
            s.down:SetScript("OnClick", function() MoveSlot(gi, si, 1) end)
            s.x:SetScript("OnClick", function() RemoveSlot(gi, si) end)
            s:Show()
            y = y - ROW
        end
    end
    for i = n + 1, #rows do rows[i]:Hide(); rows[i].slot, rows[i].group = nil, nil end
    ed.content:SetHeight(math.max(-y, 10))
    ed.empty:SetShown(#list == 0)
end

-- Window ---------------------------------------------------------------------------------

local function Btn(parent, text, w, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, 22)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

local function Build()
    ed = CreateFrame("Frame", "RaidPrepEditorFrame", UIParent, BACKDROP_TEMPLATE)
    ed:SetSize(W, H)
    ed:SetPoint("CENTER", UIParent, "CENTER", -150, 0)
    ed:SetFrameStrata("DIALOG")
    ed:SetToplevel(true)
    ed:SetClampedToScreen(true)
    ed:EnableMouse(true)
    ed:SetMovable(true)
    ed:RegisterForDrag("LeftButton")
    ed:SetScript("OnDragStart", ed.StartMoving)
    ed:SetScript("OnDragStop", ed.StopMovingOrSizing)
    if ed.SetBackdrop then ed:SetBackdrop(DIALOG_BACKDROP) end
    if ns.Opaque then ns.Opaque(ed) end
    table.insert(UISpecialFrames, "RaidPrepEditorFrame")

    local header = ed:CreateTexture(nil, "ARTWORK")
    header:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
    header:SetSize(256, 64)
    header:SetPoint("TOP", ed, "TOP", 0, 12)
    local title = ed:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", header, "TOP", 0, -14)
    title:SetText("Raid Prep: Edit Lists")
    local close = CreateFrame("Button", nil, ed, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", ed, "TOPRIGHT", -5, -5)

    -- list row
    local l = ed:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    l:SetPoint("TOPLEFT", ed, "TOPLEFT", PAD, -38)
    l:SetText("List")
    ed.pick = CreateFrame("Frame", "RaidPrepEditListPick", ed, "UIDropDownMenuTemplate")
    ed.pick:SetPoint("LEFT", l, "RIGHT", -6, -2)
    UIDropDownMenu_SetWidth(ed.pick, 150)
    UIDropDownMenu_JustifyText(ed.pick, "LEFT")
    UIDropDownMenu_Initialize(ed.pick, function(_, level)
        for _, name in ipairs(Names()) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = name
            info.checked = name == ns.db.active
            info.func = function() if CloseDropDownMenus then CloseDropDownMenus() end; SetActive(name) end
            UIDropDownMenu_AddButton(info, level)
        end
    end)
    local bNew = Btn(ed, "New", 56, NewList)
    bNew:SetPoint("LEFT", ed.pick, "RIGHT", -6, 2)
    local bCopy = Btn(ed, "Copy", 56, CopyList)
    bCopy:SetPoint("LEFT", bNew, "RIGHT", 2, 0)
    local bRen = Btn(ed, "Rename", 70, RenameList)
    bRen:SetPoint("LEFT", bCopy, "RIGHT", 2, 0)
    local bDel = Btn(ed, "Delete", 64, DeleteList)
    bDel:SetPoint("LEFT", bRen, "RIGHT", 2, 0)

    ed.presets = CreateFrame("Frame", "RaidPrepEditPresets", ed, "UIDropDownMenuTemplate")
    ed.presets:SetPoint("TOPLEFT", ed, "TOPLEFT", PAD + 20, -62)
    UIDropDownMenu_SetWidth(ed.presets, 150)
    UIDropDownMenu_SetText(ed.presets, "Add a preset list")
    UIDropDownMenu_Initialize(ed.presets, function(_, level)
        for _, p in ipairs(ns.PRESETS) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = p.name
            info.notCheckable = true
            info.func = function() if CloseDropDownMenus then CloseDropDownMenus() end; AddPreset(p) end
            UIDropDownMenu_AddButton(info, level)
        end
    end)

    -- add row
    local a = ed:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    a:SetPoint("TOPLEFT", ed, "TOPLEFT", PAD, -104)
    a:SetText("Add")
    local drop = CreateFrame("Button", nil, ed, BACKDROP_TEMPLATE)
    drop:SetSize(34, 34)
    drop:SetPoint("LEFT", a, "RIGHT", 10, 0)
    if drop.SetBackdrop then drop:SetBackdrop(BOX_BACKDROP); drop:SetBackdropColor(0, 0, 0, 1) end
    local dropIcon = drop:CreateTexture(nil, "ARTWORK")
    dropIcon:SetPoint("TOPLEFT", 4, -4); dropIcon:SetPoint("BOTTOMRIGHT", -4, 4)
    dropIcon:SetTexture("Interface\\PaperDoll\\UI-Backpack-EmptySlot")
    drop:SetScript("OnReceiveDrag", TakeCursor)
    drop:SetScript("OnClick", TakeCursor)
    drop:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Drop here to add")
        GameTooltip:AddLine("Drag an item from your bags or a spell from your spellbook onto this box.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    drop:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local box = CreateFrame("EditBox", "RaidPrepEditAddBox", ed, "InputBoxTemplate")
    box:SetSize(250, 22)
    box:SetPoint("LEFT", drop, "RIGHT", 14, 0)
    box:SetAutoFocus(false)
    local hint = box:CreateFontString(nil, "ARTWORK", "GameFontDisable")
    hint:SetPoint("LEFT", box, "LEFT", 2, 0)
    hint:SetText("or type a name, or shift-click a link")
    box:SetScript("OnTextChanged", function(self) hint:SetShown(self:GetText() == "") end)
    box:SetScript("OnEditFocusGained", function() hint:Hide() end)
    box:SetScript("OnEditFocusLost", function(self) hint:SetShown(self:GetText() == "") end)
    local function Submit()
        AddFromText(box:GetText())
        box:SetText("")
        box:ClearFocus()
    end
    box:SetScript("OnEnterPressed", Submit)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    local addBtn = Btn(ed, "Add", 60, Submit)
    addBtn:SetPoint("LEFT", box, "RIGHT", 6, 0)
    ed.addBox = box

    -- shift-clicking an item or spell link while the box has focus puts it in the box
    if ChatEdit_InsertLink then
        hooksecurefunc("ChatEdit_InsertLink", function(link)
            if box:HasFocus() and link then box:Insert(link) end
        end)
    end

    local tg = ed:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    tg:SetPoint("TOPLEFT", ed, "TOPLEFT", PAD + 44, -128)
    tg:SetText("into group")
    ed.toGroup = CreateFrame("Frame", "RaidPrepEditToGroup", ed, "UIDropDownMenuTemplate")
    ed.toGroup:SetPoint("LEFT", tg, "RIGHT", -8, -2)
    UIDropDownMenu_SetWidth(ed.toGroup, 160)
    UIDropDownMenu_JustifyText(ed.toGroup, "LEFT")
    UIDropDownMenu_Initialize(ed.toGroup, function(_, level)
        for gi, g in ipairs(List() or {}) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = g.name
            info.checked = gi == addGroup
            info.func = function()
                addGroup = gi
                if CloseDropDownMenus then CloseDropDownMenus() end
                ns.RenderEditor()
            end
            UIDropDownMenu_AddButton(info, level)
        end
    end)

    -- list body
    local frameBox = CreateFrame("Frame", nil, ed, BACKDROP_TEMPLATE)
    frameBox:SetPoint("TOPLEFT", ed, "TOPLEFT", PAD - 4, -160)
    frameBox:SetPoint("BOTTOMRIGHT", ed, "BOTTOMRIGHT", -PAD + 4, 54)
    if frameBox.SetBackdrop then
        frameBox:SetBackdrop(BOX_BACKDROP)
        frameBox:SetBackdropColor(0.02, 0.02, 0.03, 1)
        frameBox:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
    end
    local scroll = CreateFrame("ScrollFrame", "RaidPrepEditScroll", frameBox, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", frameBox, "TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", frameBox, "BOTTOMRIGHT", -28, 6)
    ed.content = CreateFrame("Frame", nil, scroll)
    ed.content:SetSize(INNER, 10)
    scroll:SetScrollChild(ed.content)
    ed.empty = frameBox:CreateFontString(nil, "ARTWORK", "GameFontDisable")
    ed.empty:SetPoint("CENTER")
    ed.empty:SetText("No groups yet. Click + Group, then add items or spells.")

    local addG = Btn(ed, "+ Group", 90, AddGroup)
    addG:SetPoint("BOTTOMLEFT", ed, "BOTTOMLEFT", PAD, 20)
    local done = Btn(ed, "Done", 90, function() ed:Hide() end)
    done:SetPoint("BOTTOMRIGHT", ed, "BOTTOMRIGHT", -PAD, 20)
    local tip = ed:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    tip:SetPoint("LEFT", addG, "RIGHT", 12, 0)
    tip:SetPoint("RIGHT", done, "LEFT", -12, 0)
    tip:SetJustifyH("LEFT")
    tip:SetText("Changes save as you make them. Clicks and hiding are set in Settings.")

    ed:SetScript("OnShow", ns.RenderEditor)
    ed:Hide()
end

function ns.ShowEditor()
    if not ed then Build() end
    ed:Show()
    ns.RenderEditor()
end
