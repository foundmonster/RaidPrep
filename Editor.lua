-- Raid Prep: the list editor (/prep edit, Edit in the window, also /prep settings).
--
--   +----------------------- Raid Prep: Edit Lists ------------------------+
--   | List [Frost Mage   v] [New][Copy][Rename][Delete]    [Add a preset v] |
--   | Add  [drop] [type a name, or shift-click a link______] [Add] to [Grp v]|
--   | +------------------------------------------------------------------+ |
--   | |        Show  Name                     Type        Click   Makes Want| |
--   | | :: Elixirs (3)                    new items go here              x| |
--   | | :: [x] [i] Greater Arcane Elixir  [Use on me v] [Click v]     [3] x| |
--   | | ...                                                              | |
--   | +------------------------------------------------------------------+ |
--   | [+ Group]   Running low (yellow) under (o)5 ( )10 ( )15 min   [Done] |
--   +-------------------------------------------------------------------[/]+
--
-- One row per slot, in one column. Drag a row by its handle (or any empty
-- part of it) to move it, also into another group; drag a group's header to
-- move the whole group. The window can be resized from its bottom-right corner.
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

local W, H = 780, 620                    -- default size
local MIN_W, MIN_H, MAX_W, MAX_H = 700, 420, 1600, 1400
local PAD = 22
local ROW, GROUP_ROW, GROUP_GAP = 32, 30, 8

-- Columns, measured from the right edge of a row (negative = left of it).
-- Dropdown frames are 50 wider than their art width and have about 17 px of
-- empty art on each side, so their frames sit 17 px outside these edges.
local COL = {
    x      = -2,      -- remove button, right edge
    want   = -34,     -- want box, right edge (32 wide)
    makes  = -76,     -- makes box, right edge (24 wide)
    click  = -108,    -- click dropdown art, right edge
    clickW = 84,
    type   = -214,    -- type dropdown art, right edge
    typeW  = 98,
    name   = -330,    -- name text, right edge
}

local ed                             -- the editor frame
local rows = {}                      -- pooled row frames
local layoutItems = {}               -- what RenderEditor drew: { kind, gi, si, top, h }
local groupBlocks = {}               -- [gi] = { top, bottom }
local addGroup = 1                   -- group index new slots go into
local nameSeq = 0
local drag                           -- the drag in progress, if any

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
    if ns.InCombat() then ns.Print("Changes show in the window after combat.") end
    ns.Rebuild()
    if ns.Layout then ns.Layout() end
    ns.Refresh()
    if ns.UpdateListPicker then ns.UpdateListPicker() end
    if ed and ed:IsShown() then ns.RenderEditor() end
end
ns.ListChanged = Changed

-- Lists -------------------------------------------------------------------------------

local function Names()
    local t = {}
    for name in pairs(ns.db.lists) do t[#t + 1] = name end
    table.sort(t)
    return t
end
ns.ListNames = Names

local function FreeName(base)
    if not ns.db.lists[base] then return base end
    local i = 2
    while ns.db.lists[base .. " " .. i] do i = i + 1 end
    return base .. " " .. i
end

local function SetActive(name)
    if ns.InCombat() then return ns.Print("Can't switch lists in combat.") end
    ns.db.active = name
    addGroup = 1
    Changed()
end
ns.SetActiveList = SetActive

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
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon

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

-- Removing and grouping -----------------------------------------------------------------------

local function RemoveSlot(gi, si)
    table.remove(List()[gi].slots, si)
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

-- Slot types and click modes ------------------------------------------------------------------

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

-- Slots you can click in the window (counted items and watched buffs can't be).
local function Clickable(slot)
    if slot.aura then return false end
    if slot.item and slot.count then return false end
    return true
end

local function ProtectText(slot)
    local key = slot.protect or "click"
    for _, p in ipairs(ns.PROTECT) do if p.key == key then return p.text end end
    return key
end

-- Moving (drag and drop) -------------------------------------------------------------------------

local function MoveSlotTo(sg, ss, tg, ts)
    local list = List()
    if not (list[sg] and list[tg]) then return end
    if sg == tg and (ts == ss or ts == ss + 1) then return end          -- dropped where it was
    local slot = table.remove(list[sg].slots, ss)
    if sg == tg and ss < ts then ts = ts - 1 end
    list[tg].slots = list[tg].slots or {}
    table.insert(list[tg].slots, ts, slot)
    Changed()
end

local function MoveGroupTo(sgi, tgi)
    local list = List()
    if tgi == sgi or tgi == sgi + 1 then return end
    local target = list[addGroup]
    local g = table.remove(list, sgi)
    if sgi < tgi then tgi = tgi - 1 end
    table.insert(list, tgi, g)
    for i, x in ipairs(list) do if x == target then addGroup = i end end
    Changed()
end

-- How far the cursor is below the top of the scrolled content.
local function CursorOffset()
    local _, cy = GetCursorPosition()
    local s = ed.content:GetEffectiveScale()
    return ed.content:GetTop() - cy / s
end

-- Where a drop would land: for a slot, (group, position) plus the y of the
-- insertion line; for a group, the group index to insert before.
local function DropTarget()
    local list = List() or {}
    local off = CursorOffset()
    local total = ed.content:GetHeight()
    if drag.kind == "slot" then
        for _, it in ipairs(layoutItems) do
            if off < it.top + it.h / 2 then
                if it.kind == "slot" then return it.gi, it.si, it.top end
                if it.gi > 1 then
                    local prev = list[it.gi - 1]
                    return it.gi - 1, #(prev.slots or {}) + 1, it.top
                end
                return 1, 1, it.top + it.h          -- above the first header: top of the first group
            end
        end
        local last = #list
        if last == 0 then return nil end
        return last, #(list[last].slots or {}) + 1, total
    else
        for gi, b in ipairs(groupBlocks) do
            if off < (b.top + b.bottom) / 2 then return gi, nil, b.top end
        end
        return #list + 1, nil, total
    end
end

local function DragUpdate()
    if not drag then return end
    -- the floating copy follows the cursor
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale()
    ed.ghost:ClearAllPoints()
    ed.ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x / s + 14, y / s)
    -- scroll when held near the top or bottom of the list
    local sc = ed.scroll
    local top, bottom = sc:GetTop(), sc:GetBottom()
    local cy = y / sc:GetEffectiveScale()
    local cur, range = sc:GetVerticalScroll(), sc:GetVerticalScrollRange()
    if cy > top - 24 and cur > 0 then sc:SetVerticalScroll(math.max(0, cur - 8))
    elseif cy < bottom + 24 and cur < range then sc:SetVerticalScroll(math.min(range, cur + 8)) end
    -- the gold line shows where it would go
    local _, _, lineY = DropTarget()
    if lineY then
        ed.dropLine:ClearAllPoints()
        ed.dropLine:SetPoint("TOPLEFT", ed.content, "TOPLEFT", 0, -lineY + 1)
        ed.dropLine:SetPoint("TOPRIGHT", ed.content, "TOPRIGHT", 0, -lineY + 1)
        ed.dropLine:Show()
    else
        ed.dropLine:Hide()
    end
end

local function StartDrag(row)
    if drag then return end
    local icon, text
    if row.slot then
        drag = { kind = "slot", gi = row.groupIndex, si = row.slotIndex, row = row }
        icon, text = row.icon:GetTexture(), row.name:GetText()
    elseif row.group then
        drag = { kind = "group", gi = row.groupIndex, row = row }
        icon, text = "Interface\\Buttons\\UI-GuildButton-PublicNote-Up", row.group.name
    else
        return
    end
    GameTooltip:Hide()
    row:SetAlpha(0.35)
    ed.ghost.icon:SetTexture(icon or 134400)
    ed.ghost.text:SetText(text or "")
    ed.ghost:SetWidth(math.min(320, ed.ghost.text:GetStringWidth() + 56))
    ed.ghost:Show()
    ed.ghost:SetScript("OnUpdate", DragUpdate)
    DragUpdate()
end

local function StopDrag(apply)
    if not drag then return end
    local d = drag
    local tg, ts
    if apply then tg, ts = DropTarget() end
    drag = nil
    d.row:SetAlpha(1)
    ed.ghost:SetScript("OnUpdate", nil)
    ed.ghost:Hide()
    ed.dropLine:Hide()
    if apply and tg then
        if d.kind == "slot" then MoveSlotTo(d.gi, d.si, tg, ts) else MoveGroupTo(d.gi, tg) end
    end
end

-- Rows -----------------------------------------------------------------------------------

local function IconInfo(slot)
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

-- Six small dots: the drag handle.
local function Grip(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(10, 16)
    f:EnableMouse(false)
    for i = 0, 5 do
        local t = f:CreateTexture(nil, "ARTWORK")
        t:SetSize(2, 2)
        t:SetColorTexture(0.75, 0.68, 0.45, 0.9)
        t:SetPoint("TOPLEFT", f, "TOPLEFT", (i % 2) * 5 + 1, -math.floor(i / 2) * 5 - 2)
    end
    return f
end

local function Dropdown(parent, width)
    local dd = CreateFrame("Frame", Uniq("RaidPrepEditDD"), parent, "UIDropDownMenuTemplate")
    UIDropDownMenu_SetWidth(dd, width)
    UIDropDownMenu_JustifyText(dd, "LEFT")
    return dd
end

local function MakeRow(i)
    local r = CreateFrame("Frame", nil, ed.content)
    r:SetHeight(ROW)

    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.hl = r:CreateTexture(nil, "BORDER")
    r.hl:SetAllPoints()
    r.hl:SetColorTexture(1, 1, 1, 0.06)
    r.hl:Hide()
    r.grip = Grip(r)
    r.grip:SetPoint("LEFT", r, "LEFT", 6, 0)

    -- group header parts ------------------------------------------------
    r.rule = r:CreateTexture(nil, "ARTWORK")
    r.rule:SetHeight(1)
    r.rule:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 0, 0)
    r.rule:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", 0, 0)
    r.rule:SetColorTexture(1, 0.82, 0, 0.35)

    r.gname = CreateFrame("EditBox", nil, r, "InputBoxTemplate")
    r.gname:SetSize(230, 20)
    r.gname:SetPoint("LEFT", r, "LEFT", 28, 0)
    r.gname:SetAutoFocus(false)
    r.gname:SetFontObject(GameFontNormalLarge)
    local function SaveName(self)
        local g = r.group
        local v = (self:GetText() or ""):match("^%s*(.-)%s*$")
        if g and v ~= "" and v ~= g.name then g.name = v; Changed() end
        self:ClearFocus()
    end
    r.gname:SetScript("OnEnterPressed", SaveName)
    r.gname:SetScript("OnEditFocusLost", SaveName)
    r.gname:SetScript("OnEscapePressed", function(self) self:SetText(r.group and r.group.name or ""); self:ClearFocus() end)
    r.gcount = r:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    r.gcount:SetPoint("LEFT", r.gname, "RIGHT", 10, 0)
    r.gpick = r:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    r.gpick:SetPoint("LEFT", r.gcount, "RIGHT", 14, 0)

    -- slot parts ---------------------------------------------------------
    r.show = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate")
    r.show:SetSize(24, 24)
    r.show:SetPoint("LEFT", r, "LEFT", 22, 0)
    r.show:SetScript("OnClick", function(self)
        if r.slot then r.slot.off = (not self:GetChecked()) or nil; Changed() end
    end)
    r.show:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Show in the window")
        GameTooltip:AddLine("Untick to keep it in the list but hide it.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    r.show:SetScript("OnLeave", function() GameTooltip:Hide() end)

    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(24, 24)
    r.icon:SetPoint("LEFT", r, "LEFT", 52, 0)
    r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    r.name = r:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
    r.name:SetPoint("RIGHT", r, "RIGHT", COL.name, 0)
    r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)

    r.type = Dropdown(r, COL.typeW)
    r.type:SetPoint("RIGHT", r, "RIGHT", COL.type + 17, -2)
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
    r.typeText = r:CreateFontString(nil, "ARTWORK", "GameFontDisable")
    r.typeText:SetPoint("LEFT", r, "RIGHT", COL.type - COL.typeW + 10, 0)

    r.click = Dropdown(r, COL.clickW)
    r.click:SetPoint("RIGHT", r, "RIGHT", COL.click + 17, -2)
    UIDropDownMenu_Initialize(r.click, function(_, level)
        local slot = r.slot
        if not slot then return end
        for _, p in ipairs(ns.PROTECT) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = p.text
            info.checked = (slot.protect or "click") == p.key
            info.func = function()
                slot.protect = (p.key ~= "click") and p.key or nil
                if CloseDropDownMenus then CloseDropDownMenus() end
                Changed()
            end
            UIDropDownMenu_AddButton(info, level)
        end
    end)
    r.clickText = r:CreateFontString(nil, "ARTWORK", "GameFontDisable")
    r.clickText:SetPoint("LEFT", r, "RIGHT", COL.click - COL.clickW + 10, 0)

    -- "makes" drop box for conjure spells: drop the item the spell makes
    r.makes = CreateFrame("Button", nil, r, BACKDROP_TEMPLATE)
    r.makes:SetSize(26, 26)
    r.makes:SetPoint("RIGHT", r, "RIGHT", COL.makes, 0)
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

    r.want = CreateFrame("EditBox", nil, r, "InputBoxTemplate")
    r.want:SetSize(30, 20)
    r.want:SetPoint("RIGHT", r, "RIGHT", COL.want, 0)
    r.want:SetAutoFocus(false)
    r.want:SetNumeric(true)
    r.want:SetMaxLetters(3)
    r.want:SetJustifyH("CENTER")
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

    r.x = CreateFrame("Button", nil, r, "UIPanelCloseButton")
    r.x:SetSize(24, 24)
    r.x:SetPoint("RIGHT", r, "RIGHT", COL.x, 0)
    r.x:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(r.slot and "Remove from the list" or "Remove the group")
        GameTooltip:Show()
    end)
    r.x:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- hovering a row lights it and shows the real tooltip; dragging moves it
    r:EnableMouse(true)
    r:RegisterForDrag("LeftButton")
    r:SetScript("OnDragStart", StartDrag)
    r:SetScript("OnDragStop", function() StopDrag(true) end)
    r:SetScript("OnEnter", function(self)
        if drag then return end
        self.hl:Show()
        local slot = self.slot
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if not slot then
            GameTooltip:AddLine(self.group and self.group.name or "")
            GameTooltip:AddLine("Drag to move the whole group. Click to add new items here.", 1, 1, 1, true)
        elseif slot.item then GameTooltip:SetItemByID(slot.item)
        elseif slot.spell then
            local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(slot.spell)
            if info and GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(info.spellID)
            else GameTooltip:AddLine(slot.spell) end
        else
            GameTooltip:AddLine((select(2, IconInfo(slot))))
            GameTooltip:AddLine("A buff someone else gives you: shown, not clicked.", 1, 1, 1, true)
        end
        if slot then GameTooltip:AddLine("Drag to move it, also into another group.", 0.6, 0.6, 0.6, true) end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function(self) self.hl:Hide(); GameTooltip:Hide() end)
    -- clicking a group header picks it as where new slots go
    r:SetScript("OnMouseUp", function(self, button)
        if button == "LeftButton" and not drag and self.groupIndex and not self.slot then
            addGroup = self.groupIndex
            ns.RenderEditor()
        end
    end)

    rows[i] = r
    return r
end

local GROUP_PARTS, SLOT_PARTS
local function ShowParts(r, isGroup)
    GROUP_PARTS = GROUP_PARTS or { "gname", "gcount", "gpick", "rule" }
    SLOT_PARTS = SLOT_PARTS or { "show", "icon", "name", "type", "typeText", "click", "clickText", "makes", "want" }
    for _, k in ipairs(GROUP_PARTS) do r[k]:SetShown(isGroup) end
    for _, k in ipairs(SLOT_PARTS) do r[k]:SetShown(not isGroup) end
end

function ns.RenderEditor()
    if not ed or drag then return end
    local list = List() or {}
    local width = ed.scroll:GetWidth()
    ed.content:SetWidth(width)
    UIDropDownMenu_SetText(ed.pick, ns.db.active or "(none)")
    if addGroup > #list then addGroup = math.max(1, #list) end
    UIDropDownMenu_SetText(ed.toGroup, list[addGroup] and list[addGroup].name or "(no groups)")

    wipe(layoutItems); wipe(groupBlocks)
    local n, y, stripe = 0, 0, false
    for gi, g in ipairs(list) do
        if gi > 1 then y = y + GROUP_GAP end
        n = n + 1
        local r = rows[n] or MakeRow(n)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", ed.content, "TOPLEFT", 0, -y)
        r:SetWidth(width)
        r:SetHeight(GROUP_ROW)
        r.group, r.groupIndex, r.slot, r.slotIndex = g, gi, nil, nil
        ShowParts(r, true)
        r.bg:SetColorTexture(1, 0.82, 0, gi == addGroup and 0.16 or 0.08)
        r.gname:SetText(g.name or "")
        r.gname:SetCursorPosition(0)
        local count = #(g.slots or {})
        r.gcount:SetText(count == 1 and "1 item" or (count .. " items"))
        r.gpick:SetText(gi == addGroup and "|cff20dd20new items go here|r" or "")
        r.x:SetScript("OnClick", function() RemoveGroup(gi) end)
        r:SetAlpha(1)
        r:Show()
        layoutItems[#layoutItems + 1] = { kind = "group", gi = gi, top = y, h = GROUP_ROW }
        groupBlocks[gi] = { top = y }
        y = y + GROUP_ROW
        stripe = false

        for si, slot in ipairs(g.slots or {}) do
            n = n + 1
            local s = rows[n] or MakeRow(n)
            s:ClearAllPoints()
            s:SetPoint("TOPLEFT", ed.content, "TOPLEFT", 0, -y)
            s:SetWidth(width)
            s:SetHeight(ROW)
            s.group, s.groupIndex, s.slot, s.slotIndex = g, gi, slot, si
            ShowParts(s, false)
            s.bg:SetColorTexture(1, 1, 1, stripe and 0.035 or 0)
            stripe = not stripe
            local icon, name = IconInfo(slot)
            s.icon:SetTexture(icon or 134400)
            s.icon:SetDesaturated(slot.off and true or false)
            s.name:SetText(name or "?")
            if slot.off then s.name:SetTextColor(0.5, 0.5, 0.5) else s.name:SetTextColor(1, 1, 1) end
            s.show:SetChecked(not slot.off)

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

            if Clickable(slot) then
                UIDropDownMenu_SetText(s.click, ProtectText(slot))
                s.click:Show(); s.clickText:Hide()
            else
                s.click:Hide(); s.clickText:Show(); s.clickText:SetText("not clicked")
            end

            local conj = slot.spell and slot.makes
            s.makes:SetShown(conj and true or false)
            if conj then
                s.makes.icon:SetTexture(slot.makes > 0 and GetItemIcon(slot.makes) or "Interface\\PaperDoll\\UI-Backpack-EmptySlot")
            end
            s.want:SetShown(not slot.aura)
            s.want:SetText(slot.want and tostring(slot.want) or "")
            s.x:SetScript("OnClick", function() RemoveSlot(gi, si) end)
            s:SetAlpha(1)
            s:Show()
            layoutItems[#layoutItems + 1] = { kind = "slot", gi = gi, si = si, top = y, h = ROW }
            y = y + ROW
        end
        groupBlocks[gi].bottom = y
    end
    for i = n + 1, #rows do rows[i]:Hide(); rows[i].slot, rows[i].group = nil, nil end
    ed.content:SetHeight(math.max(y, 10))
    ed.empty:SetShown(#list == 0)

    for _, r in ipairs(ed.radios) do r:SetChecked(r.value == ns.db.warn) end
end

-- Window ---------------------------------------------------------------------------------

local function Btn(parent, text, w, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, 24)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

local function SaveGeometry()
    local p, _, rp, x, y = ed:GetPoint()
    ns.db.editor = { w = math.floor(ed:GetWidth()), h = math.floor(ed:GetHeight()), point = { p, rp, x, y } }
end

local function Build()
    ed = CreateFrame("Frame", "RaidPrepEditorFrame", UIParent, BACKDROP_TEMPLATE)
    local geo = ns.db.editor or {}
    ed:SetSize(math.max(MIN_W, geo.w or W), math.max(MIN_H, geo.h or H))
    if geo.point then ed:SetPoint(geo.point[1], UIParent, geo.point[2], geo.point[3], geo.point[4])
    else ed:SetPoint("CENTER", UIParent, "CENTER", -150, 0) end
    ed:SetFrameStrata("DIALOG")
    ed:SetToplevel(true)
    ed:SetClampedToScreen(true)
    ed:EnableMouse(true)
    ed:SetMovable(true)
    ed:SetResizable(true)
    if ed.SetResizeBounds then ed:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
    elseif ed.SetMinResize then ed:SetMinResize(MIN_W, MIN_H); ed:SetMaxResize(MAX_W, MAX_H) end
    ed:RegisterForDrag("LeftButton")
    ed:SetScript("OnDragStart", ed.StartMoving)
    ed:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SaveGeometry() end)
    if ed.SetBackdrop then ed:SetBackdrop(DIALOG_BACKDROP) end
    if ns.Opaque then ns.Opaque(ed) end
    table.insert(UISpecialFrames, "RaidPrepEditorFrame")

    local header = ed:CreateTexture(nil, "ARTWORK")
    header:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
    header:SetSize(300, 64)
    header:SetPoint("TOP", ed, "TOP", 0, 12)
    local title = ed:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", header, "TOP", 0, -14)
    title:SetText("Raid Prep: Edit Lists")
    local close = CreateFrame("Button", nil, ed, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", ed, "TOPRIGHT", -5, -5)

    -- List row --------------------------------------------------------------
    local l = ed:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    l:SetPoint("TOPLEFT", ed, "TOPLEFT", PAD, -44)
    l:SetWidth(40); l:SetJustifyH("LEFT")
    l:SetText("List")
    ed.pick = CreateFrame("Frame", "RaidPrepEditListPick", ed, "UIDropDownMenuTemplate")
    ed.pick:SetPoint("LEFT", l, "RIGHT", -14, -2)
    UIDropDownMenu_SetWidth(ed.pick, 170)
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
    local bNew = Btn(ed, "New", 64, NewList)
    bNew:SetPoint("LEFT", ed.pick, "RIGHT", -10, 2)
    local bCopy = Btn(ed, "Copy", 64, CopyList)
    bCopy:SetPoint("LEFT", bNew, "RIGHT", 4, 0)
    local bRen = Btn(ed, "Rename", 76, RenameList)
    bRen:SetPoint("LEFT", bCopy, "RIGHT", 4, 0)
    local bDel = Btn(ed, "Delete", 70, DeleteList)
    bDel:SetPoint("LEFT", bRen, "RIGHT", 4, 0)

    ed.presets = CreateFrame("Frame", "RaidPrepEditPresets", ed, "UIDropDownMenuTemplate")
    ed.presets:SetPoint("TOPRIGHT", ed, "TOPRIGHT", -PAD + 16, -38)
    UIDropDownMenu_SetWidth(ed.presets, 140)
    UIDropDownMenu_SetText(ed.presets, "Add a preset")
    UIDropDownMenu_Initialize(ed.presets, function(_, level)
        for _, p in ipairs(ns.PRESETS) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = p.name
            info.notCheckable = true
            info.func = function() if CloseDropDownMenus then CloseDropDownMenus() end; AddPreset(p) end
            UIDropDownMenu_AddButton(info, level)
        end
    end)

    -- Add row ---------------------------------------------------------------
    local a = ed:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    a:SetPoint("TOPLEFT", ed, "TOPLEFT", PAD, -84)
    a:SetWidth(40); a:SetJustifyH("LEFT")
    a:SetText("Add")
    local drop = CreateFrame("Button", nil, ed, BACKDROP_TEMPLATE)
    drop:SetSize(34, 34)
    drop:SetPoint("LEFT", a, "RIGHT", 0, 0)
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

    -- right side of the add row: [Add] to [group v]; the box stretches between
    ed.toGroup = CreateFrame("Frame", "RaidPrepEditToGroup", ed, "UIDropDownMenuTemplate")
    ed.toGroup:SetPoint("TOPRIGHT", ed, "TOPRIGHT", -PAD + 16, -78)
    UIDropDownMenu_SetWidth(ed.toGroup, 140)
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
    local tg = ed:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    tg:SetPoint("RIGHT", ed.toGroup, "LEFT", 12, 2)
    tg:SetText("into")

    local box = CreateFrame("EditBox", "RaidPrepEditAddBox", ed, "InputBoxTemplate")
    box:SetHeight(24)
    box:SetAutoFocus(false)
    local hint = box:CreateFontString(nil, "ARTWORK", "GameFontDisable")
    hint:SetPoint("LEFT", box, "LEFT", 2, 0)
    hint:SetText("type a name, or shift-click an item or spell")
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
    local addBtn = Btn(ed, "Add", 64, Submit)
    addBtn:SetPoint("RIGHT", tg, "LEFT", -10, 0)
    box:SetPoint("LEFT", drop, "RIGHT", 14, 0)
    box:SetPoint("RIGHT", addBtn, "LEFT", -8, 0)
    ed.addBox = box

    -- shift-clicking an item or spell link while the box has focus puts it in the box
    if ChatEdit_InsertLink then
        hooksecurefunc("ChatEdit_InsertLink", function(link)
            if box:HasFocus() and link then box:Insert(link) end
        end)
    end

    -- List body ---------------------------------------------------------------
    local frameBox = CreateFrame("Frame", nil, ed, BACKDROP_TEMPLATE)
    frameBox:SetPoint("TOPLEFT", ed, "TOPLEFT", PAD - 4, -112)
    frameBox:SetPoint("BOTTOMRIGHT", ed, "BOTTOMRIGHT", -PAD + 4, 56)
    if frameBox.SetBackdrop then
        frameBox:SetBackdrop(BOX_BACKDROP)
        frameBox:SetBackdropColor(0.02, 0.02, 0.03, 1)
        frameBox:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
    end

    -- column headings, lined up with the row columns
    local heads = CreateFrame("Frame", nil, frameBox)
    heads:SetPoint("TOPLEFT", frameBox, "TOPLEFT", 8, -6)
    heads:SetPoint("TOPRIGHT", frameBox, "TOPRIGHT", -30, -6)
    heads:SetHeight(18)
    local function Head(text, point, x, justify)
        local f = heads:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
        f:SetPoint(point, heads, point == "LEFT" and "LEFT" or "RIGHT", x, 0)
        f:SetText(text)
        if justify then f:SetJustifyH(justify) end
        return f
    end
    Head("Show", "LEFT", 20)
    Head("Item, spell or buff", "LEFT", 60)
    local typeHead = heads:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    typeHead:SetPoint("LEFT", heads, "RIGHT", COL.type - COL.typeW + 10, 0)
    typeHead:SetText("Type")
    local clickHead = heads:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    clickHead:SetPoint("LEFT", heads, "RIGHT", COL.click - COL.clickW + 10, 0)
    clickHead:SetText("Click")
    local makesHead = heads:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    makesHead:SetPoint("CENTER", heads, "RIGHT", COL.makes - 13, 0)
    makesHead:SetText("Makes")
    local wantHead = heads:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    wantHead:SetPoint("CENTER", heads, "RIGHT", COL.want - 15, 0)
    wantHead:SetText("Want")
    local headRule = frameBox:CreateTexture(nil, "ARTWORK")
    headRule:SetHeight(1)
    headRule:SetPoint("TOPLEFT", heads, "BOTTOMLEFT", 0, -2)
    headRule:SetPoint("TOPRIGHT", heads, "BOTTOMRIGHT", 0, -2)
    headRule:SetColorTexture(0.6, 0.6, 0.6, 0.5)

    local scroll = CreateFrame("ScrollFrame", "RaidPrepEditScroll", frameBox, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", frameBox, "TOPLEFT", 8, -30)
    scroll:SetPoint("BOTTOMRIGHT", frameBox, "BOTTOMRIGHT", -30, 8)
    ed.scroll = scroll
    ed.content = CreateFrame("Frame", nil, scroll)
    ed.content:SetSize(W - 2 * PAD - 40, 10)
    scroll:SetScrollChild(ed.content)
    scroll:SetScript("OnSizeChanged", function() if ed:IsShown() then ns.RenderEditor() end end)
    ed.empty = frameBox:CreateFontString(nil, "ARTWORK", "GameFontDisable")
    ed.empty:SetPoint("CENTER")
    ed.empty:SetText("No groups yet. Click + Group, then add items or spells.")

    -- drag and drop helpers: the floating copy and the insertion line
    ed.dropLine = ed.content:CreateTexture(nil, "OVERLAY")
    ed.dropLine:SetHeight(2)
    ed.dropLine:SetColorTexture(1, 0.82, 0, 1)
    ed.dropLine:Hide()
    local ghost = CreateFrame("Frame", nil, UIParent, BACKDROP_TEMPLATE)
    ghost:SetFrameStrata("TOOLTIP")
    ghost:SetSize(220, 30)
    if ghost.SetBackdrop then
        ghost:SetBackdrop(BOX_BACKDROP)
        ghost:SetBackdropColor(0.05, 0.05, 0.06, 0.95)
        ghost:SetBackdropBorderColor(1, 0.82, 0, 1)
    end
    ghost.icon = ghost:CreateTexture(nil, "ARTWORK")
    ghost.icon:SetSize(20, 20)
    ghost.icon:SetPoint("LEFT", 6, 0)
    ghost.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    ghost.text = ghost:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    ghost.text:SetPoint("LEFT", ghost.icon, "RIGHT", 6, 0)
    ghost:Hide()
    ed.ghost = ghost

    -- Footer -------------------------------------------------------------------
    local addG = Btn(ed, "+ Group", 100, AddGroup)
    addG:SetPoint("BOTTOMLEFT", ed, "BOTTOMLEFT", PAD, 22)
    local done = Btn(ed, "Done", 100, function() ed:Hide() end)
    done:SetPoint("BOTTOMRIGHT", ed, "BOTTOMRIGHT", -PAD - 10, 22)

    local warn = ed:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    warn:SetPoint("LEFT", addG, "RIGHT", 24, 0)
    warn:SetText("Running low (yellow) under")
    ed.radios = {}
    local prev = warn
    for i, value in ipairs(ns.WARN_CHOICES) do
        local r = CreateFrame("CheckButton", nil, ed, "UIRadioButtonTemplate")
        r:SetPoint("LEFT", prev, "RIGHT", i == 1 and 12 or 14, 0)
        local t = ed:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        t:SetPoint("LEFT", r, "RIGHT", 4, 0)
        t:SetText((value / 60) .. " min")
        r:SetScript("OnClick", function()
            ns.db.warn = value
            for _, o in ipairs(ed.radios) do o:SetChecked(o == r) end
            ns.Refresh()
        end)
        r.value = value
        ed.radios[i] = r
        prev = t
    end

    -- resize grip, bottom right
    local grip = CreateFrame("Button", nil, ed)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", ed, "BOTTOMRIGHT", -8, 8)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function(_, button) if button == "LeftButton" then ed:StartSizing("BOTTOMRIGHT") end end)
    grip:SetScript("OnMouseUp", function() ed:StopMovingOrSizing(); SaveGeometry(); ns.RenderEditor() end)
    grip:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Drag to resize")
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function() GameTooltip:Hide() end)

    ed:SetScript("OnShow", ns.RenderEditor)
    ed:SetScript("OnHide", function() StopDrag(false) end)
    ed:Hide()
end

function ns.ShowEditor()
    if not ed then Build() end
    ed:Show()
    ns.RenderEditor()
end

-- The old Settings window's choices live in the editor now.
ns.ShowSettings = ns.ShowEditor
