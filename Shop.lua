-- Raid Prep: auction prices (from Auctionator's scan) and a Shopping window that
-- lists what you are short for N raids and sends it to Auctionator as a
-- shopping list named "Raid Prep".

local ADDON_NAME, ns = ...

local CALLER = "Raid Prep"
local LIST_NAME = "Raid Prep"
local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local DIALOG_BACKDROP = {
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
}
local W, PAD, ROW, MAX_ROWS = 430, 22, 22, 16

local function API()
    return Auctionator and Auctionator.API and Auctionator.API.v1
end

-- Price in copper from Auctionator's last scan, or nil.
function ns.Price(itemID)
    local api = API()
    if not api or not api.GetAuctionPriceByItemID then return nil end
    local ok, price = pcall(api.GetAuctionPriceByItemID, CALLER, itemID)
    if ok and type(price) == "number" and price > 0 then return price end
end

function ns.Money(copper)
    if not copper then return "|cff909090not in your scans|r" end
    copper = math.floor(copper + 0.5)
    if GetCoinTextureString then return GetCoinTextureString(copper) end
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    if g > 0 then return ("%dg %ds"):format(g, s) end
    if s > 0 then return ("%ds %dc"):format(s, c) end
    return ("%dc"):format(c)
end

local GetItemCount = (C_Item and C_Item.GetItemCount) or GetItemCount
local GetItemIcon  = (C_Item and C_Item.GetItemIconByID) or GetItemIcon

-- Bags and bank together.
local function Owned(id) return GetItemCount(id, true) or 0 end

-- The item a slot would buy: its own item (or, for a conjure, nothing).
function ns.ShopItem(entry)
    local slot = entry.slot
    if slot.item and slot.want and slot.want > 0 then return slot.item end
end

-- One row per shown slot whose item you hold fewer of than want x raids.
function ns.ShoppingList()
    local rows, total, unknown = {}, 0, 0
    local raids = ns.db.raids or 1
    for _, entry in ipairs(ns.ENTRIES) do
        local id = ns.ShopItem(entry)
        if id and ns.IsOn(entry) then
            local need = entry.slot.want * raids
            local have = Owned(id)
            local buy = need - have
            if buy > 0 then
                local price = ns.Price(id)
                rows[#rows + 1] = { entry = entry, id = id, have = have, need = need,
                                    buy = buy, price = price, cost = price and price * buy }
                if price then total = total + price * buy else unknown = unknown + 1 end
            end
        end
    end
    return rows, total, unknown
end

-- Send to Auctionator ---------------------------------------------------------------

function ns.SendToAuctionator()
    local api = API()
    if not api or not api.CreateShoppingList or not api.ConvertToSearchString then
        return ns.Print("Auctionator isn't loaded.")
    end
    local rows = ns.ShoppingList()
    local strings, missing = {}, 0
    for _, r in ipairs(rows) do
        local name = ns.ItemName(r.id)
        if name then
            local ok, s = pcall(api.ConvertToSearchString, CALLER,
                { searchString = name, isExact = true, quantity = r.buy })
            if ok and s then strings[#strings + 1] = s end
        else
            missing = missing + 1
        end
    end
    if #strings == 0 then
        return ns.Print(missing > 0 and "Item names are still loading. Try again in a moment."
            or "Nothing to buy: you have enough of everything.")
    end
    local ok, err = pcall(api.CreateShoppingList, CALLER, LIST_NAME, strings)
    if not ok then return ns.Print("Auctionator refused the list: " .. tostring(err)) end
    ns.Print(("Sent %d items to Auctionator's shopping list \"%s\". Open the Shopping tab at the auction house.")
        :format(#strings, LIST_NAME))
    if missing > 0 then ns.Print(missing .. " item names were still loading and were left out. Send again to add them.") end
end

-- Window ---------------------------------------------------------------------------------

local win, rowsUI, totalText, radios = nil, {}, nil, {}

local function MakeRow(i)
    local r = CreateFrame("Frame", nil, win)
    r:SetSize(W - 2 * PAD, ROW)
    r:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -96 - (i - 1) * ROW)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18)
    r.icon:SetPoint("LEFT", 0, 0)
    r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    r.name = r:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
    r.name:SetWidth(170); r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
    r.have = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    r.have:SetPoint("LEFT", r, "LEFT", 200, 0)
    r.have:SetWidth(50); r.have:SetJustifyH("CENTER")
    r.buy = r:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    r.buy:SetPoint("LEFT", r, "LEFT", 252, 0)
    r.buy:SetWidth(40); r.buy:SetJustifyH("CENTER")
    r.cost = r:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    r.cost:SetPoint("RIGHT", r, "RIGHT", 0, 0)
    r.cost:SetJustifyH("RIGHT")
    r:EnableMouse(true)
    r:SetScript("OnEnter", function(self)
        if not self.data then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetItemByID(self.data.id)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(("%d needed, you have %d (bags and bank)")
            :format(self.data.need, self.data.have), 1, 1, 1, true)
        GameTooltip:AddLine("Each: " .. ns.Money(self.data.price), 1, 1, 1)
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rowsUI[i] = r
    return r
end

function ns.UpdateShop()
    if not win or not win:IsShown() then return end
    local rows, total, unknown = ns.ShoppingList()
    for i = 1, MAX_ROWS do
        local ui, d = rowsUI[i] or MakeRow(i), rows[i]
        ui.data = d
        if d then
            ui.icon:SetTexture(GetItemIcon(d.id))
            ui.name:SetText(ns.ItemName(d.id) or ("item " .. d.id))
            ui.have:SetText(d.have .. "/" .. d.need)
            ui.buy:SetText("x" .. d.buy)
            ui.cost:SetText(ns.Money(d.cost))
            ui:Show()
        else
            ui:Hide()
        end
    end
    local shown = math.min(#rows, MAX_ROWS)
    if #rows == 0 then
        totalText:SetText("You have enough of everything for this many raids.")
    else
        local line = "Total: " .. ns.Money(total)
        if unknown > 0 then line = line .. ("   (%d never seen at auction)"):format(unknown) end
        totalText:SetText(line)
    end
    totalText:ClearAllPoints()
    totalText:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -100 - math.max(shown, 1) * ROW)
    win:SetHeight(100 + math.max(shown, 1) * ROW + 84)
    for _, r in ipairs(radios) do r:SetChecked(r.value == ns.db.raids) end
end

local function Build()
    win = CreateFrame("Frame", "RaidPrepShopFrame", UIParent, BACKDROP_TEMPLATE)
    win:SetSize(W, 300)
    win:SetPoint("CENTER", UIParent, "CENTER", -220, 0)
    win:SetFrameStrata("DIALOG")
    win:SetToplevel(true)
    win:SetClampedToScreen(true)
    win:EnableMouse(true)
    win:SetMovable(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", win.StopMovingOrSizing)
    if win.SetBackdrop then win:SetBackdrop(DIALOG_BACKDROP) end
    if ns.Opaque then ns.Opaque(win) end
    table.insert(UISpecialFrames, "RaidPrepShopFrame")

    local header = win:CreateTexture(nil, "ARTWORK")
    header:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
    header:SetSize(256, 64)
    header:SetPoint("TOP", win, "TOP", 0, 12)
    local title = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", header, "TOP", 0, -14)
    title:SetText("Raid Prep Shopping")
    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -5, -5)

    local h = win:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -32)
    h:SetText("Stock up for")
    for i, value in ipairs(ns.RAID_CHOICES) do
        local r = CreateFrame("CheckButton", nil, win, "UIRadioButtonTemplate")
        r:SetPoint("TOPLEFT", win, "TOPLEFT", PAD + 100 + (i - 1) * 90, -30)
        r.value = value
        local t = win:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        t:SetPoint("LEFT", r, "RIGHT", 4, 0)
        t:SetText(value == 1 and "1 raid" or (value .. " raids"))
        r:SetScript("OnClick", function() ns.db.raids = value; ns.UpdateShop() end)
        radios[i] = r
    end

    local cols = {
        { "Item", 24 }, { "Have", 212 }, { "Buy", 262 },
    }
    for _, c in ipairs(cols) do
        local f = win:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
        f:SetPoint("TOPLEFT", win, "TOPLEFT", PAD + c[2], -76)
        f:SetText(c[1])
    end
    local costH = win:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    costH:SetPoint("TOPRIGHT", win, "TOPRIGHT", -PAD, -76)
    costH:SetText("Cost")

    totalText = win:CreateFontString(nil, "ARTWORK", "GameFontNormal")

    local send = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
    send:SetSize(190, 26)
    send:SetText("Send to Auctionator")
    send:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", PAD, 18)
    send:SetScript("OnClick", ns.SendToAuctionator)

    local hint = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    hint:SetPoint("LEFT", send, "RIGHT", 10, 0)
    hint:SetPoint("RIGHT", win, "RIGHT", -PAD, 0)
    hint:SetJustifyH("LEFT")
    hint:SetText("Prices from your last Auctionator scan.")

    win:SetScript("OnShow", ns.UpdateShop)
    win:Hide()
end

function ns.ShowShop()
    if not win then Build() end
    win:Show()
    ns.UpdateShop()
end
