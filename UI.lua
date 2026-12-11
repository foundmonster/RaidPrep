-- Raid Prep: the bag-style window and the confirm box. (Settings live in the editor.)
--
--   +------------- Raid Prep -------------+
--   | [Frost Mage                      v] |   the list in use (switch here)
--   | <group name>                        |   each slot: icon, order number,
--   | [ ][ ][ ]                           |   count (bottom right), border
--   | <group name>                        |   green = up, yellow = running low,
--   | [ ][ ][ ][ ]                        |   red = missing, grey = you have none,
--   | ...                                 |   time left or count under it,
--   | 6 of 9 ready                        |
--   | [     Edit     ][    Shopping    ]  |   padlock badge = what a click does
--   +-------------------------------------+
--
-- Everything shown comes from the active list (Data.lua explains the format):
-- names, icons and tooltips are the game's own. Slots are secure buttons
-- anchored to the window frame; their actions change only out of combat.

local ADDON_NAME, ns = ...

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local DIALOG_BACKDROP = {
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
}

local COLS, SIZE, GAP, PAD = 6, 38, 8, 22
local ROW_H = SIZE + 16                -- slot plus the time line under it
local WIDTH = PAD * 2 + COLS * SIZE + (COLS - 1) * GAP

local COLORS = {
    active  = { 0.15, 0.85, 0.15 },
    ready   = { 0.15, 0.85, 0.15 },
    low     = { 1.00, 0.82, 0.00 },
    eating  = { 1.00, 0.82, 0.00 },
    missing = { 0.90, 0.15, 0.10 },
    none    = { 0.35, 0.35, 0.35 },
    unworn  = { 0.35, 0.35, 0.35 },
}

local win, confirm, picker
local pool, headers = {}, {}   -- slot buttons and group headers, reused
local slots = {}               -- [entry.key] = button in use
local footer, ticker

-- A solid dark fill under the dialog art, so the windows aren't see-through.
function ns.Opaque(f)
    local t = f:CreateTexture(nil, "BACKGROUND", nil, -8)
    t:SetColorTexture(0.05, 0.05, 0.06, 1)
    t:SetPoint("TOPLEFT", 11, -12)
    t:SetPoint("BOTTOMRIGHT", -12, 11)
end

-- Small helpers -------------------------------------------------------------

local function FormatLeft(sec)
    if not sec or sec == math.huge then return "on" end
    sec = math.floor(sec)
    if sec >= 3600 then return ("%dh%02d"):format(math.floor(sec / 3600), math.floor((sec % 3600) / 60)) end
    if sec >= 60 then return ("%dm"):format(math.ceil(sec / 60)) end
    return ("%ds"):format(sec)
end

local function LongLeft(sec)
    if not sec or sec == math.huge then return "no time limit" end
    sec = math.floor(sec)
    local h, m = math.floor(sec / 3600), math.floor((sec % 3600) / 60)
    if h > 0 then return ("%d h %d min left"):format(h, m) end
    if m > 0 then return ("%d min left"):format(m) end
    return ("%d sec left"):format(sec)
end

local function Counted(entry) return entry.kind == "conjure" or entry.kind == "carry" end

local function StatusText(entry, st)
    if Counted(entry) then
        if st.target and st.target > 0 then return ("%d/%d"):format(st.count or 0, st.target) end
        return tostring(st.count or 0)
    end
    local s = st.status
    if s == "active" or s == "low" then return FormatLeft(st.left) end
    if s == "eating" then return "eating" end
    if s == "none" then return "none" end
    if s == "unworn" then return "not worn" end
    return "not up"
end

-- Tooltip: the game's own tooltip, then your status ------------------------------------

local STATUS_LINE = {
    active  = "|cff20dd20Up|r",
    low     = "|cffffd100Running low|r",
    missing = "|cffff3020Not up|r",
    ready   = "|cff20dd20Enough|r",
    eating  = "|cffffd100Eating: stay seated 10 sec|r",
    none    = "|cff909090You have none|r",
    unworn  = "|cff909090Not equipped: wear it to use it|r",
}

local function ShowTip(b)
    local entry = b.entry
    local st = entry and ns.state[entry.key]
    if not st then return end
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    if st.itemID then
        GameTooltip:SetItemByID(st.itemID)
    elseif st.spellID and GameTooltip.SetSpellByID then
        GameTooltip:SetSpellByID(st.spellID)
    else
        GameTooltip:AddLine(st.name or "?")
    end
    GameTooltip:AddLine(" ")

    local line = STATUS_LINE[st.status] or st.status
    if st.status == "active" or st.status == "low" then line = line .. ": " .. LongLeft(st.left) end
    GameTooltip:AddLine(line, 1, 1, 1)

    if entry.kind == "oil" or entry.kind == "imbue" then
        if st.charges and st.charges > 0 then GameTooltip:AddLine(st.charges .. " charges left", 1, 1, 1) end
    end
    if Counted(entry) then
        local what = entry.kind == "conjure" and (ns.ItemName(st.makes) or "made") or "in your bags"
        if st.target and st.target > 0 then
            GameTooltip:AddLine(("%s: %d of %d"):format(what, st.count or 0, st.target), 1, 1, 1)
        else
            GameTooltip:AddLine(("%s: %d"):format(what, st.count or 0), 1, 1, 1)
        end
    elseif st.count and st.itemID then
        GameTooltip:AddLine(("In your bags: %d"):format(st.count), 1, 1, 1)
    end
    if st.itemID and ns.Price then
        GameTooltip:AddLine("Auction price: " .. ns.Money(ns.Price(st.itemID)), 1, 1, 1)
    end

    if ns.Clickable(entry) then
        local mode, locked = ns.Protect(entry), ns.Locked(entry, st)
        local hint
        if mode == "off" then hint = "Clicks are off for this slot (change it in Edit)."
        elseif mode == "shift" then hint = "Shift-click to use."
        elseif mode == "confirm" then
            hint = locked and "Locked. Shift-click to be asked anyway." or "Click to use: asks you first."
        else
            hint = locked and "Locked. Shift-click to use it anyway." or "Click to use."
        end
        GameTooltip:AddLine(hint, 0.6, 0.6, 0.6)
    end
    GameTooltip:Show()
end

-- Lock badge over the icon: what a click does right now.
--   no badge           click uses it
--   padlock            locked (already up, or Shift-click mode)
--   green open padlock Shift is held and a shift-click would use it
--   question mark      Ask first: a click opens the confirm box
--   red padlock        Can't click
local LOCKED   = "Interface\\Buttons\\LockButton-Locked-Up"
local UNLOCKED = "Interface\\Buttons\\LockButton-Unlocked-Up"
local ASK      = "Interface\\RaidFrame\\ReadyCheck-Waiting"

local function UpdateLock(b, entry, st)
    local lock = b.lock
    if not ns.Clickable(entry) or not st or st.status == "none" or st.status == "unworn" then return lock:Hide() end
    local mode, locked, shift = ns.Protect(entry), ns.Locked(entry, st), IsShiftKeyDown()
    local tex, r, g, bl = nil, 1, 1, 1
    if mode == "off" then
        tex, r, g, bl = LOCKED, 1, 0.25, 0.2
    elseif mode == "confirm" then
        if locked and not shift then tex = LOCKED else tex = ASK end
    elseif mode == "shift" or locked then
        if shift then tex, r, g, bl = UNLOCKED, 0.3, 1, 0.3 else tex = LOCKED end
    end
    if not tex then return lock:Hide() end
    lock:SetTexture(tex)
    lock:SetVertexColor(r, g, bl)
    lock:Show()
end

local function UpdateLocks()
    for _, entry in ipairs(ns.ENTRIES) do
        local b = slots[entry.key]
        if b and b:IsShown() then UpdateLock(b, entry, ns.state[entry.key]) end
    end
end

-- Slots ------------------------------------------------------------------------

local function Edge(b, point1, point2, w, h)
    local t = b:CreateTexture(nil, "OVERLAY")
    t:SetPoint(point1); t:SetPoint(point2)
    if w then t:SetWidth(w) else t:SetHeight(h) end
    return t
end

local function SetBorder(b, rgb)
    for _, t in ipairs(b.edges) do t:SetColorTexture(rgb[1], rgb[2], rgb[3], 1) end
end

local function OnSlotClick(self, button, down)
    if down then return end
    local entry = self.entry
    local st = entry and ns.state[entry.key]
    if not st or not ns.Clickable(entry) then return end
    local mode, locked, shift = ns.Protect(entry), ns.Locked(entry, st), IsShiftKeyDown()
    local name = st.name or "That"

    local function WhyLocked()
        if st.status == "active" then
            ns.Print(name .. " is already up (" .. LongLeft(st.left) .. "). Shift-click to reapply.")
        elseif st.status == "eating" then
            ns.Print("Still eating. Stay seated 10 sec for Well Fed.")
        elseif st.status == "none" then
            ns.Print("You have no " .. name .. ".")
        elseif st.status == "unworn" then
            ns.Print(name .. " isn't equipped. Wear it to use it.")
        end
    end

    if mode == "off" then
        return ns.Print(name .. ": clicks are off for this slot. Change it in Edit (/prep edit).")
    elseif mode == "confirm" then
        if locked and not shift then return WhyLocked() end
        return ns.Confirm(entry, st)
    elseif mode == "shift" then
        if not shift then return ns.Print(name .. " needs shift-click.") end
    elseif locked and not shift then
        return WhyLocked()
    end
    -- it was used
    if (entry.kind == "oil" or entry.kind == "imbue") and st.item then ns.NoteOilUse(st.item) end
    C_Timer.After(0.3, ns.Refresh)
end

local function NewSlot(index)
    local b = CreateFrame("Button", "RaidPrepSlot" .. index, win, "SecureActionButtonTemplate")
    b:SetSize(SIZE, SIZE)
    b:RegisterForClicks("AnyUp", "AnyDown")

    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Buttons\\UI-EmptySlot-Disabled")
    bg:SetPoint("TOPLEFT", -9, 9); bg:SetPoint("BOTTOMRIGHT", 9, -9)

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 2, -2); b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    b.edges = {
        Edge(b, "TOPLEFT", "TOPRIGHT", nil, 2), Edge(b, "BOTTOMLEFT", "BOTTOMRIGHT", nil, 2),
        Edge(b, "TOPLEFT", "BOTTOMLEFT", 2, nil), Edge(b, "TOPRIGHT", "BOTTOMRIGHT", 2, nil),
    }

    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    b.count:SetPoint("BOTTOMRIGHT", -3, 3)
    b.order = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.order:SetPoint("TOPLEFT", 3, -2)
    b.time = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.time:SetPoint("TOP", b, "BOTTOM", 0, -2)
    b.lock = b:CreateTexture(nil, "OVERLAY", nil, 7)
    b.lock:SetSize(SIZE * 0.6, SIZE * 0.6)            -- big, centered over the icon
    b.lock:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.lock:Hide()

    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:SetScript("OnEnter", ShowTip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:HookScript("PostClick", OnSlotClick)
    pool[index] = b
    return b
end

-- Secure actions: only out of combat, only when something changed.
local function ApplyAction(b, entry, st)
    if ns.InCombat() then return end
    local t, attr, value = ns.Action(entry, st)
    local locked, mode = ns.Locked(entry, st), ns.Protect(entry)
    local sig = entry.key .. "|" .. tostring(t) .. "|" .. tostring(value) .. "|" .. tostring(locked) .. "|" .. mode
    if b.sig == sig then return end
    b.sig = sig
    b:SetAttribute("type", nil)
    b:SetAttribute("unit", "player")
    b:SetAttribute("spell", attr == "spell" and value or nil)
    b:SetAttribute("macrotext", attr == "macrotext" and value or nil)
    -- "confirm" and "off" never act from the slot itself: the confirm box has its own button
    b:SetAttribute("shift-type1", (mode == "click" or mode == "shift") and t or nil)
    b:SetAttribute("type1", (mode == "click" and not locked) and t or nil)
end

-- Confirm box ------------------------------------------------------------------------

local function BuildConfirm()
    confirm = CreateFrame("Frame", "RaidPrepConfirmFrame", UIParent, BACKDROP_TEMPLATE)
    confirm:SetSize(320, 150)
    confirm:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
    confirm:SetFrameStrata("FULLSCREEN_DIALOG")
    confirm:SetToplevel(true)
    confirm:EnableMouse(true)
    if confirm.SetBackdrop then confirm:SetBackdrop(DIALOG_BACKDROP) end
    ns.Opaque(confirm)
    table.insert(UISpecialFrames, "RaidPrepConfirmFrame")

    confirm.icon = confirm:CreateTexture(nil, "ARTWORK")
    confirm.icon:SetSize(40, 40)
    confirm.icon:SetPoint("TOPLEFT", confirm, "TOPLEFT", 24, -24)
    confirm.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    confirm.text = confirm:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    confirm.text:SetPoint("TOPLEFT", confirm.icon, "TOPRIGHT", 10, -2)
    confirm.text:SetPoint("RIGHT", confirm, "RIGHT", -24, 0)
    confirm.text:SetJustifyH("LEFT")
    confirm.detail = confirm:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    confirm.detail:SetPoint("TOPLEFT", confirm.text, "BOTTOMLEFT", 0, -6)
    confirm.detail:SetPoint("RIGHT", confirm, "RIGHT", -24, 0)
    confirm.detail:SetJustifyH("LEFT")

    local use = CreateFrame("Button", "RaidPrepConfirmUse", confirm, "SecureActionButtonTemplate,UIPanelButtonTemplate")
    use:SetSize(120, 26)
    use:SetPoint("BOTTOMLEFT", confirm, "BOTTOMLEFT", 30, 20)
    use:SetText("Use it")
    use:RegisterForClicks("AnyUp", "AnyDown")
    use:HookScript("PostClick", function(_, _, down)
        if down then return end
        local e, item = confirm.entry, confirm.item
        if e and (e.kind == "oil" or e.kind == "imbue") and item then ns.NoteOilUse(item) end
        if not ns.InCombat() then confirm:Hide() end
        C_Timer.After(0.3, ns.Refresh)
    end)
    confirm.use = use

    local cancel = CreateFrame("Button", nil, confirm, "UIPanelButtonTemplate")
    cancel:SetSize(120, 26)
    cancel:SetPoint("BOTTOMRIGHT", confirm, "BOTTOMRIGHT", -30, 20)
    cancel:SetText("Cancel")
    cancel:SetScript("OnClick", function() confirm:Hide() end)

    -- a frame holding a secure button can't be hidden once combat starts
    confirm:RegisterEvent("PLAYER_REGEN_DISABLED")
    confirm:SetScript("OnEvent", function(self) self:Hide() end)
    confirm:Hide()
end

function ns.Confirm(entry, st)
    if ns.InCombat() then return ns.Print("Can't ask to confirm in combat.") end
    local t, attr, value = ns.Action(entry, st)
    if not t then return ns.Print("Nothing to use for " .. (st.name or "that slot") .. ".") end
    if not confirm then BuildConfirm() end
    local use = confirm.use
    use:SetAttribute("type", t)
    use:SetAttribute("unit", "player")
    use:SetAttribute("spell", attr == "spell" and value or nil)
    use:SetAttribute("macrotext", attr == "macrotext" and value or nil)
    confirm.entry, confirm.item = entry, st.item

    confirm.icon:SetTexture(st.icon or 134400)
    confirm.text:SetText("Use " .. (st.name or "this") .. "?")
    local lines = {}
    if st.item then lines[#lines + 1] = "Auction price: " .. ns.Money(ns.Price(st.item)) end
    if st.count and st.item then lines[#lines + 1] = "You have " .. st.count .. " in your bags." end
    if st.status == "active" or st.status == "low" then
        lines[#lines + 1] = "|cffffd100Already up: " .. LongLeft(st.left) .. ". This replaces it.|r"
    end
    confirm.detail:SetText(table.concat(lines, "\n"))
    confirm:Show()
end

-- Layout ----------------------------------------------------------------------------

local function Header(i)
    if not headers[i] then headers[i] = win:CreateFontString(nil, "ARTWORK", "GameFontNormal") end
    return headers[i]
end

-- Place one button per shown slot and one header per group that has any.
local function Layout()
    if ns.InCombat() then ns.layoutPending = true; return end
    ns.layoutPending = false
    wipe(slots)
    local y, order, used, hused = -64, 0, 0, 0
    for _, group in ipairs(ns.GROUPS) do
        local col, shown = 0, 0
        for _, entry in ipairs(group.entries) do
            if ns.IsOn(entry) then
                if shown == 0 then
                    hused = hused + 1
                    local h = Header(hused)
                    h:SetText(group.name or "")
                    h:ClearAllPoints()
                    h:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, y)
                    h:Show()
                    y = y - 18
                end
                if col == COLS then col = 0; y = y - ROW_H end
                used = used + 1
                local b = pool[used] or NewSlot(used)
                b.entry, b.sig = entry, nil
                slots[entry.key] = b
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", win, "TOPLEFT", PAD + col * (SIZE + GAP), y)
                b:Show()
                col, shown = col + 1, shown + 1
                if ns.Clickable(entry) then
                    order = order + 1
                    b.order:SetText(order)
                else
                    b.order:SetText("")
                end
            end
        end
        if shown > 0 then y = y - ROW_H - 4 end
    end
    for i = used + 1, #pool do
        local b = pool[i]
        b.entry = nil
        b:SetAttribute("type1", nil); b:SetAttribute("shift-type1", nil)
        b:Hide()
    end
    for i = hused + 1, #headers do headers[i]:Hide() end
    if used == 0 then
        hused = hused + 1
        local h = Header(hused)
        h:SetText("This list is empty.")
        h:ClearAllPoints(); h:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, y); h:Show()
        y = y - 24
    end
    footer:ClearAllPoints()
    footer:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, y - 6)
    win:SetHeight(-y + 70)
end
ns.Layout = Layout

function ns.UpdateListPicker()
    if picker then UIDropDownMenu_SetText(picker, ns.db.active or "(no list)") end
end

function ns.UpdateWindow()
    if not win then return end
    if ns.layoutPending and not ns.InCombat() then Layout() end
    local done, total = 0, 0
    for _, entry in ipairs(ns.ENTRIES) do
        local b, st = slots[entry.key], ns.state[entry.key]
        if b and st and b.entry == entry then
            ApplyAction(b, entry, st)
            b.icon:SetTexture(st.icon or 134400)
            local grey = st.status == "none" or st.status == "unworn"
                or (entry.kind == "watch" and st.status == "missing")
            b.icon:SetDesaturated(grey)
            b.icon:SetAlpha(grey and 0.6 or 1)
            SetBorder(b, COLORS[st.status] or COLORS.none)
            b.time:SetText(StatusText(entry, st))
            UpdateLock(b, entry, st)
            local c = (not Counted(entry)) and st.count or nil
            b.count:SetText((c and c > 0) and c or "")
            if ns.Clickable(entry) and st.status ~= "none" and st.status ~= "unworn" then
                total = total + 1
                if st.status == "active" or st.status == "ready" then done = done + 1 end
            end
            if GameTooltip:GetOwner() == b then ShowTip(b) end
        end
    end
    footer:SetText(("%d of %d ready"):format(done, total))
    if done == total and total > 0 then footer:SetTextColor(0.15, 0.85, 0.15) else footer:SetTextColor(1, 0.82, 0) end
    if ns.UpdateShop then ns.UpdateShop() end
end

-- Window ----------------------------------------------------------------------------

local function SavePosition()
    local p, _, rp, x, y = win:GetPoint()
    ns.db.point = { p, rp, x, y }
end

function ns.ResetPosition()
    if ns.InCombat() then return ns.Print("Can't move it in combat.") end
    ns.db.point = nil
    win:ClearAllPoints()
    win:SetPoint("CENTER", UIParent, "CENTER", 300, 0)
end

function ns.BuildWindow()
    win = CreateFrame("Frame", "RaidPrepFrame", UIParent, BACKDROP_TEMPLATE)
    win:Hide()
    win:SetSize(WIDTH, 300)
    local pt = ns.db.point
    if pt then win:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else win:SetPoint("CENTER", UIParent, "CENTER", 300, 0) end
    win:SetFrameStrata("MEDIUM")
    win:SetToplevel(true)
    win:SetClampedToScreen(true)
    win:EnableMouse(true)
    win:SetMovable(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", function(self) if not ns.InCombat() then self:StartMoving() end end)
    win:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SavePosition() end)
    if win.SetBackdrop then win:SetBackdrop(DIALOG_BACKDROP) end
    ns.Opaque(win)

    local header = win:CreateTexture(nil, "ARTWORK")
    header:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
    header:SetSize(220, 60)
    header:SetPoint("TOP", win, "TOP", 0, 12)
    local title = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", header, "TOP", 0, -14)
    title:SetText("Raid Prep")

    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -5, -5)
    close:SetScript("OnClick", function() ns.HideWindow() end)

    footer = win:CreateFontString(nil, "ARTWORK", "GameFontNormal")

    -- the list in use: pick another one here (not in combat: the slots change)
    picker = CreateFrame("Frame", "RaidPrepListPicker", win, "UIDropDownMenuTemplate")
    picker:SetPoint("TOPLEFT", win, "TOPLEFT", PAD - 17, -26)
    UIDropDownMenu_SetWidth(picker, WIDTH - 2 * PAD - 18)
    UIDropDownMenu_JustifyText(picker, "LEFT")
    UIDropDownMenu_Initialize(picker, function(_, level)
        for _, name in ipairs(ns.ListNames and ns.ListNames() or {}) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = name
            info.checked = name == ns.db.active
            info.func = function()
                if CloseDropDownMenus then CloseDropDownMenus() end
                if name ~= ns.db.active and ns.SetActiveList then ns.SetActiveList(name) end
            end
            UIDropDownMenu_AddButton(info, level)
        end
        local info = UIDropDownMenu_CreateInfo()
        info.text = "|cff20dd20Edit lists...|r"
        info.notCheckable = true
        info.func = function() if CloseDropDownMenus then CloseDropDownMenus() end; ns.ShowEditor() end
        UIDropDownMenu_AddButton(info, level)
    end)
    ns.UpdateListPicker()

    local bw = (WIDTH - 2 * PAD + 8 - 4) / 2
    local editB = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
    editB:SetSize(bw, 26)
    editB:SetText("Edit")
    editB:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", PAD - 4, 16)
    editB:SetScript("OnClick", function() ns.ShowEditor() end)
    local shop = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
    shop:SetSize(bw, 26)
    shop:SetText("Shopping")
    shop:SetPoint("LEFT", editB, "RIGHT", 4, 0)
    shop:SetScript("OnClick", function() ns.ShowShop() end)

    -- holding or letting go of Shift flips the padlocks
    win:RegisterEvent("MODIFIER_STATE_CHANGED")
    win:SetScript("OnEvent", function(_, event)
        if event == "MODIFIER_STATE_CHANGED" and win:IsShown() then UpdateLocks() end
    end)

    win:SetScript("OnShow", function()
        ns.Refresh()
        if not ticker then ticker = C_Timer.NewTicker(1, ns.Refresh) end
    end)
    win:SetScript("OnHide", function()
        if ticker then ticker:Cancel(); ticker = nil end
    end)
    Layout()
end

function ns.ShowWindow()
    if not win then return end
    if ns.InCombat() and not win:IsShown() then
        return ns.Print("Can't open in combat. Try again after the fight.")
    end
    win:Show(); ns.db.shown = true
end

function ns.HideWindow()
    if not win then return end
    if ns.InCombat() then return ns.Print("Can't close in combat.") end
    win:Hide(); ns.db.shown = false
end

function ns.ToggleWindow()
    if win and win:IsShown() then ns.HideWindow() else ns.ShowWindow() end
end
