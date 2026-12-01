-- CraftETA: the shopping list and the buy guide at the auction house.
--
-- The list is made of plans ("Alchemy up to 150"), so it follows you while you craft: what you still
-- need is always the route's materials from your skill now, minus your bags and bank, minus the mail.
--
-- At the auction house: Scan prices looks up every item and works out what buying it all would cost.
-- Then one button buys one item at a time ("Buy 12 Copper Bar"). The game wants a click of yours for
-- every purchase; the price is checked again right before it, and above the estimate it asks first.
local ADDON, ns = ...
local T = ns.T

local WIDTH, ROWS = 360, 12
local ROW_H = 32
local S = ns.Window("CraftETAList", WIDTH)
ns.List = S

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------
-- plans: { prof, target } each; skip: items you get yourself
-- the list: each character its own, or one for all your characters (Settings)
local function List()
  if ns.db.shareList then
    ns.db.plans, ns.db.skip, ns.db.extra = ns.db.plans or {}, ns.db.skip or {}, ns.db.extra or {}
    ns.db.recipes = ns.db.recipes or {}
    return ns.db
  end
  local key = (ns.CharKey and ns.CharKey()) or "?"
  ns.db.lists = ns.db.lists or {}
  local l = ns.db.lists[key]
  if not l then
    l = { plans = {}, skip = {}, extra = {} }
    -- the old shared list goes to the first character that opens it after the update
    if not ns.db.listMoved and not ns.db.shareList then
      ns.db.listMoved = true
      l.plans, l.skip, l.extra = ns.db.plans or {}, ns.db.skip or {}, ns.db.extra or {}
    end
    ns.db.lists[key] = l
  end
  l.recipes = l.recipes or {}
  return l
end
ns.ShopList = List
local function Plans() return List().plans end

function ns.AddToList(mats, order, prof, target)
  local plans = Plans()
  prof = prof or (ns.Panel and ns.db.lastProf)
  if prof and target then
    for _, p in ipairs(plans) do
      -- the button you pressed decides: to the next rank replaces an older "to 300" plan, and the other way round
      if p.prof == prof then p.target = target; if not S:IsShown() then S:Show() end; ns.Refresh(); return end
    end
    plans[#plans + 1] = { prof = prof, target = target }
  else
    local extra = List().extra
    for _, name in ipairs(order) do
      extra[name] = (extra[name] or 0) + mats[name]
    end
  end
  if not S:IsShown() then S:Show() end
  ns.Refresh()
end

local function CharKey()
  return (UnitName("player") or "?") .. "-" .. (GetRealmName() or "?")
end

-- what waits in the mail: bought on the auction house since the mailbox was last open, plus what was
-- in this character's mailbox then. Not bought again, but not done either until it is in the bags
local function MailCount(name)
  local box = ns.db.mail and ns.db.mail[CharKey()]
  return (ns.db.pending and ns.db.pending[name] or 0) + (box and box[name] or 0)
end
ns.MailCount = MailCount

-- every item on the list: { name, need, have, mail, still }. Worked out once and reused for a moment:
-- one refresh asks for it from several places (the list, the buy guide, reminders, vendors)
local listCache, listAt = nil, 0
function ns.ListDirty() listCache = nil end
for _, e in ipairs({ "BAG_UPDATE_DELAYED", "SKILL_LINES_CHANGED", "MAIL_INBOX_UPDATE", "BANKFRAME_OPENED", "BANKFRAME_CLOSED" }) do
  ns.Register(e)
  ns.On(e, function() listCache = nil end)
end
local Work
function ns.ListItems()
  if listCache and GetTime() - listAt < 0.25 then return listCache end
  listCache, listAt = Work(), GetTime()
  return listCache
end
Work = function()
  local skills = ns.Skills()
  local total, order = {}, {}
  for _, plan in ipairs(Plans()) do
    local skill = skills[plan.prof]
    local rank = skill and skill.rank or 1
    local _, mats, names = ns.Plan(plan.prof, rank, plan.target)
    for _, name in ipairs(names) do
      if not total[name] then order[#order + 1] = name end
      total[name] = (total[name] or 0) + mats[name]
    end
  end
  -- recipes you shift-clicked onto the list: their materials, times how many you want to make
  for _, rec in ipairs(List().recipes) do
    local m = rec.m or {}
    for i = 1, #m, 2 do
      local name = m[i]
      if not total[name] then order[#order + 1] = name end
      total[name] = (total[name] or 0) + m[i + 1] * (rec.n or 1)
    end
  end
  for name, count in pairs(List().extra) do
    if not total[name] then order[#order + 1] = name end
    total[name] = (total[name] or 0) + count
  end
  -- the favor plan (Crates.lua): crates on the auction house and their materials
  local crates = {}
  if List().favor and ns.FavorNeeds then
    local ok, mats, names, isCrate = pcall(ns.FavorNeeds, List().favor)
    if ok then
      crates = isCrate
      for _, name in ipairs(names) do
        if not total[name] then order[#order + 1] = name end
        total[name] = (total[name] or 0) + mats[name]
      end
    end
  end
  local items = {}
  for _, name in ipairs(order) do
    if not List().skip[name] then
      local have, mail = ns.Have(name), MailCount(name)
      local still = math.max(0, total[name] - have - mail)
      items[#items + 1] = { name = name, need = total[name], have = have, mail = mail, still = still,
        done = have >= total[name],
        vendor = ns.AtVendor and ns.AtVendor(name) or false, crate = crates[name] or nil }
    end
  end
  return items
end

-- the favor plan on the list: reach `goal` Merchant's Favor (nil: off the list)
function ns.SetFavorPlan(goal)
  List().favor = goal
  if not S:IsShown() then S.byAH = AH and AH.open or false; S:Show() end
  ns.Refresh()
end

function ns.ClearList()
  local l = List()
  wipe(l.plans); wipe(l.extra); wipe(l.skip); wipe(l.recipes); l.favor = nil
  ns.Refresh()
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
-- one list for every character, or each their own: a switch in the list's top bar (the same as in Settings,
-- and it stays until you switch it off)
local shareLabel = ns.Font(S, false, 10, 0.6, 0.62, 0.67)
local shareSwitch = ns.Switch(S, function()
  ns.db.shareList = not ns.db.shareList
  ns.Refresh()
  if ns.RefreshSettings then ns.RefreshSettings() end
end)
shareSwitch:SetPoint("TOPRIGHT", -42, -13)
shareLabel:SetPoint("RIGHT", shareSwitch, "LEFT", -6, 0)
shareSwitch:HookScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
  GameTooltip:SetText(T("shareListOpt"), 1, 0.82, 0.3)
  GameTooltip:AddLine((ns.db and ns.db.lang == "da")
    and "Til: alle dine karakterer bruger samme liste. Fra: hver karakter har sin egen."
    or "On: all your characters use the same list. Off: each character has its own.", 0.85, 0.87, 0.9, true)
  GameTooltip:Show()
end)
shareSwitch:HookScript("OnLeave", function() GameTooltip:Hide() end)

-- the header, like the profession panel's: icon, "Shopping list", what is on it, and the total on the right
local hIcon = S:CreateTexture(nil, "ARTWORK"); hIcon:SetSize(34, 34); hIcon:SetPoint("TOPLEFT", 14, -38)
hIcon:SetTexture("Interface\\Icons\\INV_Misc_Bag_10"); hIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
local hTitle = ns.Font(S, true, 15, 0.9, 0.91, 0.94); hTitle:SetPoint("TOPLEFT", hIcon, "TOPRIGHT", 10, 0)
local hSub = ns.Font(S, false, 10, 0.5, 0.52, 0.57); hSub:SetPoint("BOTTOMLEFT", hIcon, "BOTTOMRIGHT", 10, 1)
hSub:SetPoint("RIGHT", S, "RIGHT", -110, 0); hSub:SetWordWrap(false)
local hTotal = ns.Font(S, true, 17, 1, 0.82, 0.3); hTotal:SetPoint("TOPRIGHT", -14, -37); hTotal:SetJustifyH("RIGHT")
local hTotalSub = ns.Font(S, false, 10, 0.5, 0.52, 0.57); hTotalSub:SetPoint("TOPRIGHT", hTotal, "BOTTOMRIGHT", 0, -3); hTotalSub:SetJustifyH("RIGHT")
-- how far the whole list is: what you have of what it needs
local pBg = S:CreateTexture(nil, "ARTWORK"); pBg:SetPoint("TOPLEFT", 14, -82); pBg:SetPoint("TOPRIGHT", -14, -82); pBg:SetHeight(5)
pBg:SetColorTexture(1, 1, 1, 0.08)
local pFill = S:CreateTexture(nil, "OVERLAY"); pFill:SetPoint("TOPLEFT", pBg); pFill:SetPoint("BOTTOMLEFT", pBg); pFill:SetWidth(1)
pFill:SetColorTexture(1, 0.82, 0.3, 1)
-- filters: everything, what you buy at the auction house, at a vendor, and what is done
local LIST_Y = -124   -- the items start under the filters
local FILTERS = { "all", "ah", "vendor", "done" }
local chips = {}
for i, key in ipairs(FILTERS) do
  local b = CreateFrame("Button", nil, S)
  b:SetHeight(20)
  b.bg = ns.Round(b, "BACKGROUND", 0, 10); b.bg:SetAllPoints()
  b.text = ns.Font(b, true, 10, 0.9, 0.91, 0.94); b.text:SetPoint("CENTER")
  b.key = key
  b:SetScript("OnClick", function(self) ns.db.listFilter = self.key; ns.RefreshList() end)
  if i == 1 then b:SetPoint("TOPLEFT", 14, -96) else b:SetPoint("LEFT", chips[i - 1], "RIGHT", 6, 0) end
  chips[i] = b
end
local function Match(item, f)
  if f == "ah" then return item.still > 0 and not item.vendor end
  if f == "vendor" then return item.still > 0 and item.vendor end
  if f == "done" then return item.still == 0 end
  return true
end
local function DrawChips(items)
  local da = ns.db.lang == "da"
  local f = ns.db.listFilter or "all"
  local names = { all = da and "Alle" or "All", ah = "AH", vendor = "Vendor", done = da and "Klar" or "Done" }
  for _, b in ipairs(chips) do
    local n = 0
    for _, item in ipairs(items) do if Match(item, b.key) then n = n + 1 end end
    b.text:SetText(b.key == "all" and names.all or (names[b.key] .. "  " .. n))
    b:SetWidth(b.text:GetStringWidth() + 20)
    local on = b.key == f
    b.bg:SetColorTexture(on and 1 or 0.11, on and 0.82 or 0.122, on and 0.3 or 0.157, 1)
    b.text:SetTextColor(on and 0.1 or 0.9, on and 0.08 or 0.91, on and 0.02 or 0.94)
  end
end

-- recipes you shift-clicked onto the list: a line each with how many, between the filters and the items
local REC_H, REC_MAX = 28, 8
local recHead = ns.Font(S, true, 10, 1, 0.82, 0.3)
local recHint = ns.Font(S, false, 9, 0.42, 0.44, 0.5); recHint:SetJustifyH("RIGHT")
local recMore = ns.Font(S, false, 9, 0.42, 0.44, 0.5)
local recRows = {}
local function RecButton(parent, text)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(18, 18)
  b.bg = ns.Round(b, "BACKGROUND", 0, 9); b.bg:SetAllPoints(); b.bg:SetColorTexture(0.15, 0.165, 0.2, 1)
  b.text = ns.Font(b, true, 12, 0.81, 0.83, 0.86); b.text:SetPoint("CENTER", 0, 1); b.text:SetText(text)
  b:SetScript("OnEnter", function(self) self.bg:SetColorTexture(0.22, 0.24, 0.29, 1) end)
  b:SetScript("OnLeave", function(self) self.bg:SetColorTexture(0.15, 0.165, 0.2, 1) end)
  return b
end
local function RecRow(i)
  if recRows[i] then return recRows[i] end
  local r = CreateFrame("Button", nil, S)
  r:SetHeight(REC_H - 4)
  r.bg = ns.Round(r, "BACKGROUND", 0, 6); r.bg:SetAllPoints(); r.bg:SetColorTexture(0.102, 0.114, 0.137, 1)
  r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(18, 18); r.icon:SetPoint("LEFT", 6, 0); r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.del = RecButton(r, "×"); r.del:SetPoint("RIGHT", -4, 0); r.del.bg:SetColorTexture(0, 0, 0, 0)
  r.del:SetScript("OnLeave", function(self) self.bg:SetColorTexture(0, 0, 0, 0) end)
  r.plus = RecButton(r, "+"); r.plus:SetPoint("RIGHT", r.del, "LEFT", -4, 0)
  r.count = ns.Font(r, true, 11, 1, 0.82, 0.3); r.count:SetWidth(28); r.count:SetJustifyH("CENTER")
  r.count:SetPoint("RIGHT", r.plus, "LEFT", -2, 0)
  r.minus = RecButton(r, "−"); r.minus:SetPoint("RIGHT", r.count, "LEFT", -2, 0)
  r.name = ns.Font(r, false, 11, 0.9, 0.91, 0.94); r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0); r.name:SetPoint("RIGHT", r.minus, "LEFT", -6, 0)
  local function change(d)
    local rec = List().recipes[r.index]
    if not rec then return end
    rec.n = (rec.n or 1) + d
    if rec.n < 1 then table.remove(List().recipes, r.index) end
    ns.ListDirty(); ns.Refresh()
  end
  r.minus:SetScript("OnClick", function() change(-1) end)
  r.plus:SetScript("OnClick", function() change(IsShiftKeyDown() and 5 or 1) end)
  r.del:SetScript("OnClick", function() table.remove(List().recipes, r.index); ns.ListDirty(); ns.Refresh() end)
  r:SetScript("OnEnter", function(self)
    local rec = List().recipes[self.index]
    if not rec then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local ok = rec.id and pcall(GameTooltip.SetSpellByID, GameTooltip, rec.id)
    if not ok then GameTooltip:SetText(rec.name or "?", 1, 0.82, 0.3) end
    GameTooltip:AddLine(" ")
    local m = rec.m or {}
    for k = 1, #m, 2 do GameTooltip:AddDoubleLine(m[k], (m[k + 1] * (rec.n or 1)) .. "", 0.85, 0.87, 0.9, 1, 0.82, 0.3) end
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  recRows[i] = r
  return r
end
-- draws the recipe lines from y; returns where the items start
local function DrawRecipes(y)
  local da = ns.db.lang == "da"
  local recs = List().recipes
  recHead:SetText(da and "OPSKRIFTER" or "RECIPES")
  recHint:SetText(da and "Shift-klik en opskrift for at tilføje den" or "Shift-click a recipe to add it")
  recHead:ClearAllPoints(); recHead:SetPoint("TOPLEFT", 16, y)
  recHint:ClearAllPoints(); recHint:SetPoint("TOPRIGHT", -16, y - 1)
  recHead:SetShown(#recs > 0)
  recHint:ClearAllPoints()
  if #recs > 0 then recHint:SetPoint("TOPRIGHT", -16, y - 1) else recHint:SetPoint("TOPLEFT", 16, y - 1) end
  y = y - 16
  local n = math.min(#recs, REC_MAX)
  for i = 1, n do
    local rec, r = recs[i], RecRow(i)
    r.index = i
    r:ClearAllPoints(); r:SetPoint("TOPLEFT", 10, y - (i - 1) * REC_H); r:SetPoint("RIGHT", S, "RIGHT", -10, 0)
    r.icon:SetTexture(rec.icon or 134939)
    r.name:SetText(rec.name or "?")
    r.count:SetText("×" .. (rec.n or 1))
    r:Show()
  end
  for i = n + 1, #recRows do recRows[i]:Hide() end
  y = y - n * REC_H
  if #recs > REC_MAX then
    recMore:SetText((da and "+%d flere opskrifter (fjern nogle for at se dem)" or "+%d more recipes (remove some to see them)"):format(#recs - REC_MAX))
    recMore:ClearAllPoints(); recMore:SetPoint("TOPLEFT", 16, y); recMore:Show()
    y = y - 14
  else
    recMore:Hide()
  end
  return y - 4
end

-- the card the items sit on
local card = ns.Round(S, "BORDER", 0); card:SetPoint("TOPLEFT", 10, LIST_Y); card:SetPoint("RIGHT", S, "RIGHT", -10, 0)
card:SetColorTexture(0.086, 0.094, 0.122, 1)
local moreText = ns.Font(S, false, 9, 0.45, 0.47, 0.52)

local head = ns.Font(S, true, 10, 0.55, 0.58, 0.64)
head:SetPoint("TOPLEFT", 14, -36); head:Hide()
local headStill = ns.Font(S, true, 10, 0.55, 0.58, 0.64)
headStill:SetPoint("TOPRIGHT", -104, -36); headStill:Hide()
local headMail = ns.Font(S, true, 10, 0.55, 0.58, 0.64)
headMail:SetPoint("TOPRIGHT", -78, -36); headMail:Hide()
local headEst = ns.Font(S, true, 10, 0.55, 0.58, 0.64)
headEst:SetPoint("TOPRIGHT", -14, -36); headEst:Hide()

local rows = {}
for i = 1, ROWS do
  -- an item: icon, name with a bar of what you have under it, "have / need" and the price on the right
  local r = ns.Row(S, ROW_H - 2)
  r:SetWidth(WIDTH - 20)
  r:SetPoint("TOPLEFT", 10, LIST_Y - 6 - (i - 1) * ROW_H)
  r.icon:SetSize(24, 24); r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", 10, 0)
  r.still = ns.Font(r, true, 11)
  r.still:SetPoint("TOPRIGHT", r, "TOPRIGHT", -10, -3); r.still:SetJustifyH("RIGHT")
  r.value:ClearAllPoints(); r.value:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", -10, 3)
  r.value:SetFont(ns.F_SEMI, 10, "")
  r.name:ClearAllPoints()
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 9, -1)
  r.name:SetPoint("RIGHT", r, "RIGHT", -96, 0)
  r.name:SetFont(ns.F_SEMI, 11, "")
  r.barBg = r:CreateTexture(nil, "ARTWORK"); r.barBg:SetHeight(3)
  r.barBg:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 9, 2); r.barBg:SetPoint("RIGHT", r, "RIGHT", -96, 0)
  r.barBg:SetColorTexture(1, 1, 1, 0.07)
  r.barFill = r:CreateTexture(nil, "OVERLAY"); r.barFill:SetHeight(3)
  r.barFill:SetPoint("TOPLEFT", r.barBg); r.barFill:SetWidth(1)
  r.mail = ns.Font(r, false, 11, 0.55, 0.7, 1)
  r.mail:Hide()
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r:SetScript("OnClick", function(self, button)
    if IsControlKeyDown() and ns.VendorSells and ns.VendorSells(self.item) then
      -- a vendor material: buy it on the auction house instead, or back to the vendor
      ns.db.ahItems = ns.db.ahItems or {}
      ns.db.ahItems[self.item] = not ns.db.ahItems[self.item] or nil
      ns.Refresh()
    elseif self.vendor and IsShiftKeyDown() and ns.ShowVendor then
      -- a vendor material: the map arrow to where it is sold (Places.lua)
      ns.ShowVendor(self.item)
    elseif button == "RightButton" then
      -- you get this one yourself: off the list
      List().skip[self.item] = true
      ns.Refresh()
    elseif self.itemID then
      ns.AHSearch(self.itemID, self.item)
    end
  end)
  r:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if self.itemID then GameTooltip:SetItemByID(self.itemID) else GameTooltip:SetText(self.item or "") end
    if self.vendor and ns.VendorWhere then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine(T("vendHead"), 1, 0.82, 0.3)
      for _, l in ipairs(ns.VendorWhere(self.item)) do GameTooltip:AddLine(l, 0.85, 0.86, 0.9, true) end
      GameTooltip:AddLine((ns.db and ns.db.lang == "da") and "Shift-klik: vis på kortet" or "Shift-click: show on the map", 0.55, 0.58, 0.64)
    end
    if ns.VendorSells and ns.VendorSells(self.item) then
      local da = ns.db and ns.db.lang == "da"
      GameTooltip:AddLine(" ")
      if self.extra then
        GameTooltip:AddLine((self.extra >= 0 and (da and "Auktionshuset koster %s mere end vendoren" or "The auction house costs %s more than the vendor")
          or (da and "Auktionshuset er %s billigere end vendoren" or "The auction house is %s cheaper than the vendor")):format(ns.Money(math.abs(self.extra))),
          self.extra >= 0 and 1 or 0.45, self.extra >= 0 and 0.55 or 0.85, self.extra >= 0 and 0.4 or 0.5, true)
      end
      GameTooltip:AddLine(self.vendor and (da and "Ctrl-klik: køb den på auktionshuset i stedet" or "Ctrl-click: buy it on the auction house instead")
        or (da and "Ctrl-klik: køb den hos vendoren igen" or "Ctrl-click: buy it at the vendor again"), 0.55, 0.58, 0.64)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine((ns.AHName() ~= "CraftETA" and (T("searchAux", ns.AHName()) .. "  ·  ") or "") .. "Right-click: remove", 0.62, 0.6, 0.56)
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  rows[i] = r
end

local emptyText = ns.Font(S, false, 11, 0.55, 0.58, 0.64)
emptyText:SetPoint("TOPLEFT", 14, -56)
local totalText = ns.Font(S, true, 11, 1, 1, 1)
local boughtText = ns.Font(S, false, 10, 0.65, 0.67, 0.72)
local scanButton = ns.Button(S, T("scan"), 96, 22)
local atrButton = ns.Button(S, T("auctionator"), 110, 22)
local clearButton = ns.Button(S, T("clear"), 60, 22)
local buyButton = ns.Primary(ns.Button(S, "", WIDTH - 28 - 74, 32), 13)
local skipButton = ns.Button(S, T("next2"), 68, 32)
local vendButton = ns.Primary(ns.Button(S, "", WIDTH - 28, 32), 13)
-- at the bank: put what your guide uses later in the bank (Keep.lua)
local bankButton = ns.Primary(ns.Button(S, "", WIDTH - 28, 32), 13)
bankButton:Hide()
bankButton:SetScript("OnClick", function() if ns.BankKeep then ns.BankKeep() end end)
vendButton:SetScript("OnClick", function(self)
  if ns.VendorBuy then ns.VendorBuy() end
  -- one click, one purchase: the bags update before the next
  self:Disable()
  C_Timer.After(1.5, function() self:Enable(); ns.Refresh() end)
end)
vendButton:Hide()
skipButton.label:SetTextColor(0.85, 0.87, 0.9)
for _, b in ipairs({ scanButton, atrButton, clearButton }) do b.label:SetTextColor(0.85, 0.87, 0.9) end
local guide = ns.Font(S, false, 10, 0.75, 0.72, 0.6)
guide:SetWordWrap(true)
guide:SetWidth(WIDTH - 28)

clearButton:SetScript("OnClick", function() ns.ClearList() end)
S.buyButton, S.skipButton = buyButton, skipButton

---------------------------------------------------------------------------
-- The auction house
---------------------------------------------------------------------------
local AH = { open = false, queue = {}, skip = {} }
local buying   -- what the buy guide is buying: { name, id, qty, quote } (a crate: crate, key, auctionID)
ns.AH = AH

local function Throttled(fn)
  table.insert(AH.queue, fn)
  AH.Pump()
end
function AH.Pump()
  if not AH.open or AH.busy or #AH.queue == 0 then return end
  if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then return end
  local fn = table.remove(AH.queue, 1)
  fn()
end

-- the cheapest way to buy `count` of a commodity from the results the game sent
local function CommodityCost(itemID, count)
  local n = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
  local cost, got, unit = 0, 0, nil
  for i = 1, n do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if r and r.unitPrice and r.quantity then
      unit = unit or r.unitPrice
      local take = math.min(r.quantity, count - got)
      cost = cost + take * r.unitPrice
      got = got + take
      if got >= count then break end
    end
  end
  local available = 0
  for i = 1, n do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if r and r.quantity then available = available + r.quantity end
  end
  return cost, got, unit, available
end

local scanning   -- { items, index, current }
local function ScanNext()
  if not scanning then return end
  scanning.index = scanning.index + 1
  local item = scanning.items[scanning.index]
  if not item then
    scanning = nil
    ns.Refresh()
    C_Timer.After(0.5, function() if ns.NextCrate then ns.NextCrate() end end)
    return
  end
  scanning.current = item
  ns.Refresh()
  local token = {}
  scanning.token = token
  C_Timer.After(6, function()
    -- no answer: next item
    if scanning and scanning.token == token then
      ns.db.scanned[item.name] = { t = time(), none = true }
      ScanNext()
    end
  end)
  local id = ns.ItemID(item.name)
  if id then
    Throttled(function()
      if not scanning then return end
      scanning.wantID = id
      C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(id), {}, true)
    end)
  else
    -- the item's ID isn't known yet: find it by name first
    Throttled(function()
      if not scanning then return end
      scanning.wantName = item.name
      C_AuctionHouse.SendBrowseQuery({ searchString = item.name, sorts = {}, filters = {}, itemClassFilters = {} })
    end)
  end
end

function ns.ScanPrices()
  if not AH.open then return end
  local items = {}
  for _, item in ipairs(ns.ListItems()) do
    if item.still > 0 and not item.vendor and not item.crate then items[#items + 1] = item end
  end
  if #items == 0 then return end
  scanning = { items = items, index = 0 }
  ScanNext()
end
scanButton:SetScript("OnClick", function() ns.ScanPrices() end)
scanButton.tip = "Reads today's exact price for the amount you need. With aux or Auctionator their last scan already gives the estimate."

local function OnBrowse()
  if not scanning or not scanning.wantName then return end
  local name = scanning.wantName
  for _, result in ipairs(C_AuctionHouse.GetBrowseResults() or {}) do
    local key = result.itemKey
    local info = key and C_AuctionHouse.GetItemKeyInfo(key)
    if info and info.itemName == name then
      scanning.wantName = nil
      ns.LearnItem(name, key.itemID)
      Throttled(function()
        scanning.wantID = key.itemID
        C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(key.itemID), {}, true)
      end)
      return
    end
  end
  if C_AuctionHouse.HasFullBrowseResults and C_AuctionHouse.HasFullBrowseResults() then
    scanning.wantName = nil
    ns.db.scanned[name] = { t = time(), none = true }
    ScanNext()
  end
end

local function OnCommodity(itemID)
  if not scanning or scanning.wantID ~= itemID then return end
  scanning.wantID = nil
  local item = scanning.current
  local cost, got, unit, available = CommodityCost(itemID, item.still)
  ns.db.scanned[item.name] = { t = time(), est = cost, qty = got, unit = unit, avail = available, commodity = true }
  ScanNext()
end

-- the cheapest crate auction you can buy out (not your own)
local function OnCrateResults(itemKey)
  if not (buying and buying.crate and itemKey and itemKey.itemID == buying.id) or buying.auctionID then return end
  local n = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
  local best
  for i = 1, n do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    local price = r and ns.Plain(r.buyoutAmount)
    if price and price > 0 and not ns.Plain(r.containsOwnerItem) and (not best or price < best.price) then
      best = { id = r.auctionID, price = price }
    end
  end
  if not best then return end
  local est = ns.CratePrice and ns.CratePrice(buying.name)
  buying.auctionID, buying.total, buying.quote = best.id, best.price, true
  buying.over = est and est > 0 and (best.price - est) / est * 100 or 0
  ns.Refresh()
end

local function OnItemResults(itemKey)
  pcall(OnCrateResults, itemKey)
  if not scanning or not itemKey or scanning.wantID ~= itemKey.itemID then return end
  scanning.wantID = nil
  ns.db.scanned[scanning.current.name] = { t = time(), commodity = false }
  ScanNext()
end

-- the auction addons' price from their last scan (Sources.lua): no scan needed here
local function AuxOrAtrPrice(name)
  return ns.SourcePrice(ns.ItemID(name), "today")
end
ns.AuxPrice = AuxOrAtrPrice

-- a stackable item the auction house sells by the unit (or not known yet)
local function Commodity(id)
  -- Forever's version wants an item link, and errors outside the auction house: ask safely, and if it
  -- can't say, treat it as sold by the unit (what every crafting material is)
  local status
  local get = C_AuctionHouse and C_AuctionHouse.GetItemCommodityStatus
  if get and id then
    local ok, st = pcall(get, id)
    if not ok then ok, st = pcall(get, "item:" .. id) end
    if ok then status = ns.Plain(st) end
  end
  local item = Enum and Enum.ItemCommodityStatus and Enum.ItemCommodityStatus.Item
  return not (item and status == item)
end

-- what buying `qty` costs: CraftETA's own scan when there is one, else aux's price
local function Estimate(s, qty, name)
  if name and ns.BuyCost then
    local cost, how = ns.BuyCost(name, qty)
    if cost and how ~= "unit" then return cost end
  end
  if s and s.est and s.qty and s.qty > 0 and s.t and time() - s.t < 900 then
    return s.est * qty / s.qty
  end
  local unit = name and AuxOrAtrPrice(name)
  if unit then return unit * qty end
  if s and s.est and s.qty and s.qty > 0 then return s.est * qty / s.qty end
  return nil
end

-- buying: the item the guide is on
-- (buying: declared with the auction house state above)
local function Current(items)
  for _, item in ipairs(items) do
    local s = ns.db.scanned[item.name]
    local id = ns.ItemID(item.name)
    if item.still > 0 and item.crate and not AH.skip[item.name] and id then
      return item, nil
    elseif item.still > 0 and not item.vendor and not AH.skip[item.name] and id then
      local fresh = s and s.t and time() - s.t < 900
      if fresh and s.commodity and (s.avail or 0) > 0 then
        return item, s
      elseif not fresh and AuxOrAtrPrice(item.name) and Commodity(id) then
        return item, nil
      end
    end
  end
  return nil
end

-- a crate is sold one by one: look up the cheapest, so the next click on the buy button buys it
local function FindCrate(item)
  local id = ns.ItemID(item.name)
  if not id then return end
  local key = C_AuctionHouse.MakeItemKey(id)
  buying = { name = item.name, id = id, qty = 1, crate = true, key = key }
  Throttled(function()
    local sort = Enum and Enum.AuctionHouseSortOrder and { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } } or {}
    C_AuctionHouse.SendSearchQuery(key, sort, true)
  end)
  C_Timer.After(6, function()
    if buying and buying.crate and buying.id == id and not buying.auctionID then
      buying = nil; AH.skip[item.name] = true
      ns.Print(T("notListed") .. ": " .. item.name)
      ns.Refresh()
    end
  end)
  ns.Refresh()
end
-- the next crate on the list gets looked up by itself (after a buy, and when the auction house opens),
-- so each crate is one click instead of two, like the materials
local function NextCrate()
  if not AH.open or buying or scanning then return end
  local ok, item = pcall(Current, ns.ListItems())
  if ok and item and item.crate then pcall(FindCrate, item) end
end
ns.NextCrate = NextCrate

buyButton:SetScript("OnClick", function()
  if buying and buying.crate then
    -- a crate (sold one by one): first click finds the cheapest, the next one buys it
    if buying.quote and buying.auctionID then
      buying.confirming, buying.quote = true, false
      local ok = pcall(C_AuctionHouse.PlaceBid, buying.auctionID, buying.total)
      if not ok then buying = nil end
      C_Timer.After(8, function()
        if buying and buying.confirming and buying.crate then buying = nil; ns.Refresh() end
      end)
      ns.Refresh()
    end
    return
  end
  if buying and buying.quote then
    -- a price above the estimate: this click says yes
    C_AuctionHouse.ConfirmCommoditiesPurchase(buying.id, buying.qty)
    buying.confirming = true
    ns.Refresh()
    return
  end
  if buying then return end
  local item, s = Current(ns.ListItems())
  if not item then
    -- nothing scanned to buy yet: the big button scans (the small Scan button hides then)
    if not scanning and ns.ScanPrices then ns.ScanPrices() end
    return
  end
  local id = ns.ItemID(item.name)
  if not id then return end
  if item.crate then
    FindCrate(item)
    return
  end
  local qty = math.min(item.still, (s and s.avail) or item.still)
  buying = { name = item.name, id = id, qty = qty }
  -- asks for today's price; the answer is COMMODITY_PRICE_UPDATED
  C_AuctionHouse.StartCommoditiesPurchase(id, qty)
  ns.Refresh()
end)

skipButton:SetScript("OnClick", function()
  if buying then
    if C_AuctionHouse.CancelCommoditiesPurchase then C_AuctionHouse.CancelCommoditiesPurchase() end
    buying = nil
  end
  local item = Current(ns.ListItems())
  if item then AH.skip[item.name] = true end
  ns.Refresh()
  C_Timer.After(0.3, function() if ns.NextCrate then ns.NextCrate() end end)
end)

local function OnPrice(unitPrice, totalPrice)
  if not buying or buying.confirming then return end
  local est = Estimate(ns.db.scanned[buying.name], buying.qty, buying.name)
  local over = est and est > 0 and (totalPrice - est) / est * 100 or 0
  buying.total, buying.over = totalPrice, over
  if ns.db.autoBuy and est and over <= ns.db.guard then
    buying.confirming = true
    C_AuctionHouse.ConfirmCommoditiesPurchase(buying.id, buying.qty)
  else
    buying.quote = true
  end
  ns.Refresh()
end

local function OnBought()
  if not buying then return end
  local b = buying
  buying = nil
  ns.db.pending = ns.db.pending or {}
  ns.db.pending[b.name] = (ns.db.pending[b.name] or 0) + b.qty
  local session = ns.db.bought
  session.count = (session.count or 0) + 1
  session.cost = (session.cost or 0) + (b.total or 0)
  session.est = (session.est or 0) + (Estimate(ns.db.scanned[b.name], b.qty, b.name) or b.total or 0)
  session.items = session.items or {}
  session.items[b.name] = (session.items[b.name] or 0) + b.qty
  ns.Print(T("boughtMsg", b.qty, b.name, ns.Money(b.total)))
  ns.Refresh()
end

local function OnCrateBought()
  if not (buying and buying.crate and buying.confirming) then return end
  local b = buying
  buying = nil
  ns.db.pending = ns.db.pending or {}
  ns.db.pending[b.name] = (ns.db.pending[b.name] or 0) + 1
  local session = ns.db.bought
  session.count = (session.count or 0) + 1
  session.cost = (session.cost or 0) + (b.total or 0)
  session.est = (session.est or 0) + ((ns.CratePrice and ns.CratePrice(b.name)) or b.total or 0)
  ns.Print(T("boughtMsg", 1, b.name, ns.Money(b.total)))
  ns.Refresh()
  C_Timer.After(0.8, function() if ns.NextCrate then ns.NextCrate() end end)
end

local function OnFailed()
  if not buying then return end
  buying = nil
  ns.Print(T("failed") .. " " .. T("scanHint"))
  ns.Refresh()
end

for event, fn in pairs({
  AUCTION_HOUSE_SHOW = function()
    AH.open = true
    wipe(AH.skip)
    ns.db.bought = {}
    if ns.db.ah and #ns.ListItems() > 0 then
      C_Timer.After(0.2, function() S.byAH = true; S:Show(); ns.PlaceList() end)
      -- a quick look at today's prices of what is on the list (aux's price stands in meanwhile)
      if ns.db.autoScan then
        C_Timer.After(1.5, function()
          if AH.open and not scanning then ns.ScanPrices() end
        end)
      end
      C_Timer.After(2.5, function() if ns.NextCrate then ns.NextCrate() end end)
    end
  end,
  AUCTION_HOUSE_CLOSED = function()
    AH.open = false
    wipe(AH.queue)
    scanning, buying = nil, nil
    if S.byAH then S.byAH = false; S:Hide() end
  end,
  AUCTION_HOUSE_THROTTLED_SYSTEM_READY = function() AH.Pump() end,
  AUCTION_HOUSE_BROWSE_RESULTS_UPDATED = OnBrowse,
  AUCTION_HOUSE_BROWSE_RESULTS_ADDED = OnBrowse,
  COMMODITY_SEARCH_RESULTS_UPDATED = OnCommodity,
  ITEM_SEARCH_RESULTS_UPDATED = OnItemResults,
  COMMODITY_PRICE_UPDATED = OnPrice,
  COMMODITY_PRICE_UNAVAILABLE = OnFailed,
  COMMODITY_PURCHASE_SUCCEEDED = OnBought,
  COMMODITY_PURCHASE_FAILED = OnFailed,
  AUCTION_HOUSE_PURCHASE_COMPLETED = OnCrateBought,
  AUCTION_HOUSE_SHOW_ERROR = function()
    if buying and buying.crate then buying = nil; ns.Refresh() end
  end,
}) do
  ns.Register(event)
  ns.On(event, fn)
end

---------------------------------------------------------------------------
-- The mailbox: what you bought waits there
---------------------------------------------------------------------------
local function ReadMail()
  if not GetInboxNumItems or not GetInboxItem then return end
  local counts = {}
  local max = ATTACHMENTS_MAX_RECEIVE or 16
  for i = 1, GetInboxNumItems() do
    for a = 1, max do
      local ok, name, itemID, _, count = pcall(GetInboxItem, i, a)
      name, itemID, count = ns.Plain(name), ns.Plain(itemID), tonumber(ns.Plain(count))
      if ok and type(name) == "string" and count and count > 0 then
        counts[name] = (counts[name] or 0) + count
        if itemID then ns.LearnItem(name, itemID) end
      end
    end
  end
  ns.db.mail[CharKey()] = counts
  ns.db.pending = {}   -- the mailbox itself tells now
  ns.Refresh()
end
-- read when the mailbox changes, a moment later (taking items updates the inbox after the event),
-- and once more when you close it: what is left there then is what the list counts
local mailSoon
local function ReadMailSoon()
  if mailSoon then return end
  mailSoon = true
  C_Timer.After(0.4, function() mailSoon = false; ReadMail() end)
end
for _, event in ipairs({ "MAIL_INBOX_UPDATE", "MAIL_SHOW", "MAIL_CLOSED" }) do
  ns.Register(event)
  ns.On(event, event == "MAIL_CLOSED" and ReadMail or ReadMailSoon)
end
ns.On("BAG_UPDATE_DELAYED", function() if MailFrame and MailFrame:IsShown() then ReadMailSoon() end end)

-- "Take shopping": one button under the mailbox takes what your shopping list needs, one attachment at a
-- time (the game wants that), and leaves everything else. Mail with cash on delivery is left alone.
local takeBtn, taking
local function Wanted()
  local want = {}
  for _, it in ipairs(ns.ListItems()) do
    if (it.mail or 0) > 0 or (it.still or 0) > 0 then want[it.name] = true end
  end
  return want
end
local function NextAttachment(want)
  if not GetInboxNumItems then return end
  local max = ATTACHMENTS_MAX_RECEIVE or 16
  local n = 0
  local first
  for i = 1, GetInboxNumItems() do
    local ok, _, _, _, _, _, cod = pcall(GetInboxHeaderInfo, i)
    if ok and not ((tonumber(ns.Plain(cod)) or 0) > 0) then
      for a = 1, max do
        local okI, name = pcall(GetInboxItem, i, a)
        name = okI and ns.Plain(name)
        if type(name) == "string" and want[name] then
          n = n + 1
          first = first or { i, a }
        end
      end
    end
  end
  return first, n
end
local function FreeSlots()
  local free = 0
  for bag = 0, 4 do
    local ok, n = pcall(C_Container.GetContainerNumFreeSlots, bag)
    free = free + (ok and tonumber(ns.Plain(n)) or 0)
  end
  return free
end
local function UpdateTake()
  if not takeBtn then return end
  local da = ns.db.lang == "da"
  local _, n = NextAttachment(Wanted())
  n = n or 0
  if taking then
    takeBtn:SetText(da and "Henter... (klik: stop)" or "Taking... (click: stop)")
  else
    takeBtn:SetText((da and "Hent indkøb (%d)" or "Take shopping (%d)"):format(n))
  end
  takeBtn:SetEnabled(taking or n > 0)
  takeBtn:SetAlpha((taking or n > 0) and 1 or 0.5)
end
local function TakeNext()
  if not taking or not (MailFrame and MailFrame:IsShown()) then taking = nil; UpdateTake(); return end
  local spot = NextAttachment(Wanted())
  if not spot or FreeSlots() == 0 then
    if spot then ns.Print(ns.db.lang == "da" and "Tasken er fuld." or "Your bags are full.") end
    taking = nil; UpdateTake(); return
  end
  pcall(TakeInboxItem, spot[1], spot[2])
  C_Timer.After(0.5, TakeNext)
end
ns.On("MAIL_SHOW", function()
  if not takeBtn and MailFrame then
    takeBtn = ns.Primary(ns.Button(MailFrame, "", 190, 24), 11)
    takeBtn:SetPoint("TOPLEFT", MailFrame, "BOTTOMLEFT", 0, -4)
    takeBtn:SetScript("OnClick", function()
      taking = not taking or nil
      UpdateTake()
      if taking then TakeNext() end
    end)
    takeBtn.tip = ns.db.lang == "da" and "Tager kun det, din indkøbsliste mangler. Resten bliver liggende."
      or "Takes only what your shopping list needs. The rest stays in the mail."
  end
  C_Timer.After(0.6, UpdateTake)
end)
ns.On("MAIL_INBOX_UPDATE", function() C_Timer.After(0.3, UpdateTake) end)
ns.On("MAIL_CLOSED", function() taking = nil end)

---------------------------------------------------------------------------
-- auction addons
---------------------------------------------------------------------------
-- searches for an item at the auction house in the first auction addon that can (Sources.lua)
function ns.AHSearch(itemID, name)
  return ns.SourceSearch(itemID, name)
end

-- searches for an item on aux's Search tab, while aux's window is open
function ns.AuxSearch(itemID)
  local api = _G.AuxForeverAPI
  local frame = _G.aux_frame
  if not api or not frame or not frame:IsShown() or type(getfenv) ~= "function" then return end
  local ok, env = pcall(getfenv, api.GetLatestPrice)
  if not ok or type(env) ~= "table" or type(env.require) ~= "function" then return end
  pcall(function()
    local aux, search = env.require("aux"), env.require("aux.tabs.search")
    aux.set_tab(1)
    search.search_item(itemID)
  end)
end

atrButton:SetScript("OnClick", function()
  local api = _G.Auctionator and Auctionator.API and Auctionator.API.v1
  if not api or not api.CreateShoppingList then return end
  local terms = {}
  for _, item in ipairs(ns.ListItems()) do
    if item.still > 0 and not item.vendor then
      local ok, text = pcall(api.ConvertToSearchString, ADDON, { searchString = item.name, isExact = true, quantity = item.still })
      terms[#terms + 1] = ok and text or ('"' .. item.name .. '"')
    end
  end
  if #terms > 0 then
    pcall(api.CreateShoppingList, ADDON, "CraftETA", terms)
    ns.Print(T("auctionatorDone"))
  end
end)

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
function ns.RefreshList()
  if not S:IsShown() or not ns.db then return end
  local da = ns.db.lang == "da"
  shareSwitch:SetOn(ns.db.shareList)
  shareLabel:SetText(ns.db.shareList and (da and "Alle karakterer" or "All characters")
    or (da and "Kun " or "Only ") .. (ns.Plain(UnitName("player")) or ""))
  local items = ns.ListItems()
  local total, unknown, shown = 0, false, 0
  -- the recipe lines push the items down
  local LIST_Y = DrawRecipes(-124)
  card:ClearAllPoints(); card:SetPoint("TOPLEFT", 10, LIST_Y); card:SetPoint("RIGHT", S, "RIGHT", -10, 0)
  -- the list scrolls with the mouse wheel when it is longer than the window
  S.offset = math.max(0, math.min(S.offset or 0, #items - ROWS))
  local idx = 0
  local needAll, gotAll, left, inMail = 0, 0, 0, 0
  local extraAll = 0   -- vendor materials you buy on the auction house: what that costs more
  for _, item in ipairs(items) do
    local s = ns.db.scanned[item.name]
    local est
    if item.still > 0 and item.vendor then
      local vc = ns.VendorCost(item.name)
      est = vc and math.ceil(vc * item.still) or nil
    elseif item.still > 0 then
      est = ns.BuyCost(item.name, item.still)   -- the auctions themselves when the house showed them lately
      if est then
      elseif s and s.commodity and s.qty and s.qty > 0 and s.t and time() - s.t < 900 then
        est = Estimate(s, math.min(item.still, s.qty))
      elseif AuxOrAtrPrice(item.name) then
        est = AuxOrAtrPrice(item.name) * item.still
      elseif ns.Price(item.name) then
        est = ns.Price(item.name) * item.still
      end
    end
    if est then total = total + est elseif item.still > 0 then unknown = true end
    local extra = not item.vendor and item.still > 0 and ns.VendorExtra and ns.VendorExtra(item.name, item.still, est) or nil
    if extra then extraAll = extraAll + extra end
    local got = math.min(item.need, item.need - item.still)
    needAll, gotAll = needAll + item.need, gotAll + math.max(0, got)
    if item.still > 0 then left = left + 1 elseif not item.done then inMail = inMail + 1 end
    local match = Match(item, ns.db.listFilter or "all")
    if match then idx = idx + 1 end
    if match and idx > S.offset and shown < ROWS then
      shown = shown + 1
      local r = rows[shown]
      r:ClearAllPoints(); r:SetPoint("TOPLEFT", 10, LIST_Y - 6 - (shown - 1) * ROW_H)
      r.item, r.itemID = item.name, ns.ItemID(item.name)
      r.icon:SetTexture(ns.ItemIcon(item.name))
      r.name:SetText(item.vendor and (item.name .. "  |cff8c8f96" .. T("vendTag") .. "|r")
        or extra and (item.name .. (extra >= 0 and "  |cffe8574a+" or "  |cff5cd67c-") .. ns.Money(math.abs(extra)) .. "|r")
        or item.name)
      r.vendor, r.extra = item.vendor, extra
      -- done once it is in the bags or the bank; bought but still in the mail is blue
      local done = item.done
      local mailed = not done and item.still == 0
      r.still:SetText(done and ("|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t |cff73d973" .. item.need .. "|r")
        or mailed and ("|cff8cb3ff" .. math.min(item.need, item.have) .. "|r |cff8c8f96/ " .. item.need .. "|r")
        or ("|cffe6594d" .. math.max(0, got) .. "|r |cff8c8f96/ " .. item.need .. "|r"))
      local frac = item.need > 0 and math.max(0, got) / item.need or 1
      local w = r.barBg:GetWidth() or 150
      r.barFill:SetWidth(math.max(1, w * math.min(1, frac)))
      if done then r.barFill:SetColorTexture(0.35, 0.9, 0.4, 1)
      elseif mailed then r.barFill:SetColorTexture(0.55, 0.7, 1, 1)
      else r.barFill:SetColorTexture(1, 0.82, 0.3, 1) end
      r.mail:SetText("")
      if done then
        r.value:SetText("|cff73d973" .. ((ns.db.lang == "da") and "klar" or "done") .. "|r")
      elseif mailed then
        r.value:SetText("|cff8cb3ff" .. T("inMail") .. " " .. item.mail .. "|r")
      elseif item.vendor then
        r.value:SetText(est and ("|cffaaaaaa" .. T("vendor") .. "|r  " .. ns.Money(est)) or ("|cffaaaaaa" .. T("vendor") .. "|r"))
      elseif s and s.none and not AuxOrAtrPrice(item.name) then
        r.value:SetText("|cffe8574a" .. T("notListed") .. "|r")
      elseif s and s.commodity == false and not est then
        r.value:SetText("|cffaaaaaa" .. T("vendor") .. "?|r")
      else
        r.value:SetText(est and ns.Money(est) or ("|cff888888" .. T("unknownPrice") .. "|r"))
      end
      r:Show()
    end
  end
  for i = shown + 1, ROWS do rows[i]:Hide() end
  emptyText:ClearAllPoints(); emptyText:SetPoint("TOPLEFT", 20, LIST_Y - 14)
  emptyText:SetShown(shown == 0)
  emptyText:SetText(#items == 0 and T("empty") or ((ns.db.lang == "da") and "Intet her." or "Nothing here."))
  DrawChips(items)

  -- the header
  local da = ns.db.lang == "da"
  hTitle:SetText(da and "Indkøbsliste" or "Shopping list")
  local what = {}
  for _, p in ipairs(List().plans) do what[#what + 1] = (ns.ProfName and ns.ProfName(p.prof) or "?") .. (da and " til " or " to ") .. p.target end
  if List().favor then what[#what + 1] = "Favor " .. List().favor end
  local nRec = #List().recipes
  if nRec > 0 then what[#what + 1] = (da and (nRec == 1 and "1 opskrift" or "%d opskrifter") or (nRec == 1 and "1 recipe" or "%d recipes")):format(nRec) end
  if next(List().extra) then what[#what + 1] = da and "ekstra" or "extra" end
  hSub:SetText(#what > 0 and table.concat(what, "  ·  ") or (da and "Tom" or "Empty"))
  hTotal:SetText(ns.Money(total) .. (unknown and "+" or ""))
  hTotalSub:SetText(extraAll > 0 and left > 0 and ((da and "%d at købe  ·  AH +%s" or "%d to buy  ·  AH +%s"):format(left, ns.Money(extraAll)))
    or left > 0 and ((da and "%d ting at købe" or "%d to buy"):format(left))
    or inMail > 0 and ((da and "%d i posten" or "%d in the mail"):format(inMail))
    or (#items > 0 and (da and "alt er klar" or "all done") or ""))
  pFill:SetWidth(math.max(1, (pBg:GetWidth() or (WIDTH - 28)) * (needAll > 0 and gotAll / needAll or 0)))
  pFill:SetShown(needAll > 0)

  -- the card under the rows, and what didn't fit
  local cardH = 12 + math.max(1, shown) * ROW_H
  if #items > ROWS then
    moreText:ClearAllPoints(); moreText:SetPoint("TOPLEFT", 20, LIST_Y - cardH + 2)
    moreText:SetText((da and "%d til %d af %d  ·  scroll for flere" or "%d-%d of %d  ·  scroll for more"):format(S.offset + 1, S.offset + shown, #items))
    moreText:Show(); cardH = cardH + 14
  else
    moreText:Hide()
  end
  card:SetHeight(cardH)
  local y = LIST_Y - cardH - 10
  totalText:Hide()

  -- the buy guide, at the auction house
  local atAH = AH.open and ns.db.ah
  scanButton:SetShown(atAH)
  buyButton:SetShown(atAH); skipButton:SetShown(atAH); guide:SetShown(atAH)
  atrButton:SetShown(atAH and ns.HasAuctionator())
  clearButton:ClearAllPoints()
  if atAH then
    scanButton:ClearAllPoints(); scanButton:SetPoint("TOPLEFT", 14, y)
    atrButton:ClearAllPoints(); atrButton:SetPoint("LEFT", scanButton, "RIGHT", 6, 0)
    clearButton:SetPoint("TOPRIGHT", -14, y)
    y = y - 30
    if scanning then
      scanButton:Disable()
      scanButton:SetText(T("scanning", scanning.index, #scanning.items))
    else
      scanButton:Enable()
      scanButton:SetText(T("scan"))
    end
    local item, s = Current(items)
    local text
    local bigScans = false
    if buying and buying.quote then
      buyButton:SetText(T("confirm", ns.Money(buying.total), T("priceUp", math.floor(buying.over + 0.5))))
      buyButton:Enable()
    elseif buying then
      buyButton:SetText("...")
      buyButton:Disable()
    elseif item then
      local qty = math.min(item.still, (s and s.avail) or item.still)
      local est = Estimate(s, qty, item.name)
      buyButton:SetText(T("buy", qty, item.name) .. (est and ("  ~" .. ns.Money(est)) or ""))
      buyButton:Enable()
    else
      local anyLeft = false
      for _, it in ipairs(items) do if it.still > 0 then anyLeft = true end end
      buyButton:SetText(anyLeft and (scanning and T("scanning", scanning.index, #scanning.items) or T("scan")) or T("allBought"))
      if anyLeft and not scanning then buyButton:Enable() else buyButton:Disable() end
      bigScans = anyLeft
      text = not anyLeft and #items > 0 and T("allBought") or nil
    end
    if bigScans then
      -- one Scan prices button, not two
      scanButton:Hide()
      atrButton:ClearAllPoints(); atrButton:SetPoint("TOPLEFT", 14, y + 30)
    end
    buyButton:ClearAllPoints(); buyButton:SetPoint("TOPLEFT", 14, y)
    skipButton:ClearAllPoints(); skipButton:SetPoint("LEFT", buyButton, "RIGHT", 6, 0)
    y = y - 38
    local b = ns.db.bought
    if (b.count or 0) > 0 then
      local diff = (b.cost or 0) - (b.est or 0)
      boughtText:SetText(T("bought") .. ": " .. b.count .. "  ·  " .. ns.Money(b.cost)
        .. (diff ~= 0 and ("  (" .. (diff > 0 and "+" or "-") .. ns.Money(math.abs(diff)) .. ")") or ""))
      boughtText:ClearAllPoints(); boughtText:SetPoint("TOPLEFT", 14, y); boughtText:Show()
      y = y - 16
    else
      boughtText:Hide()
    end
    if text then
      guide:SetText(text)
      guide:ClearAllPoints(); guide:SetPoint("TOPLEFT", 14, y)
      y = y - guide:GetStringHeight() - 4
    else
      guide:SetText("")
    end
  else
    boughtText:Hide()
    -- at a vendor that sells something from the list: one button buys it, like the buy guide above
    local vNeed, vN, vTotal
    if ns.VendorNeed then vNeed, vN, vTotal = ns.VendorNeed() end
    if vNeed and #vNeed > 0 then
      vendButton:SetText(T("vendBuyHere", vN, ns.Money(vTotal)))
      vendButton:ClearAllPoints(); vendButton:SetPoint("TOPLEFT", 14, y)
      vendButton:Show()
      y = y - 38
      local names = {}
      for _, e in ipairs(vNeed) do names[#names + 1] = e.count .. " " .. e.name end
      guide:SetText(table.concat(names, ",  "))
      guide:ClearAllPoints(); guide:SetPoint("TOPLEFT", 14, y)
      guide:Show()
      y = y - guide:GetStringHeight() - 8
    else
      vendButton:Hide()
    end
    local nBank = ns.bankOpen and ns.KeepBankable and ns.KeepBankable() or 0
    if nBank > 0 then
      bankButton:SetText(((ns.db.lang == "da") and "Bank %d ting til senere" or "Bank %d things for later"):format(nBank))
      bankButton.tip = (ns.db.lang == "da") and "Det din guide bruger senere, så det ikke bliver solgt ved en fejl" or "What your guide uses later, so it is not sold by mistake"
      bankButton:ClearAllPoints(); bankButton:SetPoint("TOPLEFT", 14, y)
      bankButton:Show()
      y = y - 38
    else
      bankButton:Hide()
    end
    clearButton:SetPoint("TOPLEFT", 14, y)
    y = y - 30
  end
  if atAH then vendButton:Hide(); bankButton:Hide() end
  S:SetHeight(-y + 18)
end

-- docked to the auction house (aux's window or Blizzard's) while you are there
function ns.PlaceList()
  local aux, blizz = _G.aux_frame, _G.AuctionHouseFrame
  local frame = (aux and aux:IsShown() and aux) or (blizz and blizz:IsShown() and blizz) or nil
  local merchant = _G.MerchantFrame
  if frame and S.byAH then
    S.docked = true
    S:ClearAllPoints()
    S:SetPoint("TOPLEFT", frame, "TOPRIGHT", 4, 0)
  elseif S.byVendor and merchant and merchant:IsShown() then
    S.docked = true
    S:ClearAllPoints()
    S:SetPoint("TOPLEFT", merchant, "TOPRIGHT", 4, 0)
  else
    S.docked = false
    ns.PlaceSaved(S, "CraftETAList", "CENTER", UIParent, "CENTER", -200, 0)
  end
end

S:SetScript("OnShow", function() ns.PlaceList(); ns.RefreshList() end)
S:SetScript("OnHide", function() S.byAH = false; S.byVendor = false end)
S:EnableMouseWheel(true)
S:SetScript("OnMouseWheel", function(_, delta)
  S.offset = (S.offset or 0) - delta
  ns.RefreshList()
end)

-- a vendor opened (or closed): the list opens next to it when the vendor sells something from it,
-- and closes with it again when it opened that way
function ns.OnVendor(open)
  if not ns.db then return end
  if open then
    local need = ns.VendorNeed and ns.VendorNeed()
    if not S:IsShown() and need and #need > 0 then
      S.byVendor = true
      S:Show()
    elseif S:IsShown() then
      ns.RefreshList()
    end
  elseif S:IsShown() then
    if S.byVendor then S:Hide() else ns.RefreshList() end
  end
end

function ns.ListShown() return S:IsShown() end

function ns.ToggleList()
  if S:IsShown() then S:Hide() else S.byAH = AH.open; S:Show() end
end

---------------------------------------------------------------------------
-- Shift-click a recipe onto the list
---------------------------------------------------------------------------
-- With the list open and no chat line being typed, a shift-clicked recipe (from the profession window, a
-- link in chat, or a Formula/Pattern/Recipe item) goes on the list with its materials. The materials
-- come from the recipe books your characters read (every recipe of an open profession window, learned or
-- not), else from the game itself.
local function FromBooks(id, name)
  for _, c in pairs(ns.db.chars or {}) do
    for _, book in pairs(c.book or {}) do
      if id and book[id] and book[id].m and #book[id].m > 0 then return book[id], id end
      if name then
        for rid, r in pairs(book) do
          if r.n == name and r.m and #r.m > 0 then return r, rid end
        end
      end
    end
  end
end

local NameByID = (C_Item and C_Item.GetItemNameByID) or function(id) return (GetItemInfo(id)) end
-- the game's own answer: nil while an item name is not loaded yet (asked for, try again a moment later)
local function FromGame(id)
  if not (id and C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic) then return nil end
  local ok, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, id, false)
  if not ok or type(sch) ~= "table" or not sch.reagentSlotSchematics then return nil end
  local m, waiting = {}, false
  for _, slot in ipairs(sch.reagentSlotSchematics) do
    local first = slot.reagents and slot.reagents[1]
    local itemID, count = first and ns.Plain(first.itemID), ns.Plain(slot.quantityRequired)
    if itemID and count and count > 0 then
      local n = NameByID(itemID)
      if n then
        ns.LearnItem(n, itemID)
        m[#m + 1] = n; m[#m + 1] = count
      else
        waiting = true
        if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
      end
    end
  end
  if waiting then return nil, true end
  if #m == 0 then return nil end
  return { m = m, n = ns.Plain(sch.name) }
end

local function Say(da, en) ns.Print((ns.db and ns.db.lang == "da") and da or en) end

local function AddRecipe(id, name, tries)
  local r, rid = FromBooks(id, name)
  id = rid or id
  local waiting
  if not r then r, waiting = FromGame(id) end
  if not r and waiting and (tries or 0) < 3 then
    C_Timer.After(0.6, function() AddRecipe(id, name, (tries or 0) + 1) end)
    return
  end
  if not r then
    Say("Kender ikke materialerne til " .. (name or "den opskrift") .. " endnu. Åbn faget en gang på en karakter, der har det.",
      "Don't know the materials for " .. (name or "that recipe") .. " yet. Open the profession once on a character that has it.")
    return
  end
  local spellName = id and C_Spell and C_Spell.GetSpellName and ns.Plain(C_Spell.GetSpellName(id))
  name = r.n or spellName or name or "?"
  local icon = r.i or (id and C_Spell and C_Spell.GetSpellTexture and ns.Plain(C_Spell.GetSpellTexture(id))) or nil
  local recs = List().recipes
  for _, rec in ipairs(recs) do
    if (id and rec.id == id) or rec.name == name then
      rec.n = (rec.n or 1) + 1; rec.m = r.m
      ns.ListDirty(); ns.Refresh()
      return
    end
  end
  recs[#recs + 1] = { id = id, name = name, icon = icon, n = 1, m = r.m }
  ns.ListDirty(); ns.Refresh()
end

local lastLink, lastAt = nil, 0
local function OnLink(link)
  if not (ns.db and S:IsShown() and type(link) == "string") then return end
  -- one click, one recipe: the game can pass the same link through two of its functions
  if link == lastLink and GetTime() - lastAt < 0.2 then return end
  lastLink, lastAt = link, GetTime()
  -- typing in a chat line: the link goes there, as always
  local edit = (ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()) or (ChatFrameUtil and ChatFrameUtil.GetActiveWindow and ChatFrameUtil.GetActiveWindow())
  if edit then return end
  local id = tonumber(link:match("|Henchant:(%d+)") or link:match("|Hspell:(%d+)") or "")
  local text = link:match("|h%[(.-)%]|h")
  if id then
    -- "[Enchanting: Enchant Bracer - Agility]": the part after the profession
    AddRecipe(id, text and (text:match("^[^:]+:%s*(.+)$") or text))
    return
  end
  local itemID = tonumber(link:match("|Hitem:(%d+)") or "")
  local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if itemID and instant then
    local _, _, _, _, _, classID = instant(itemID)
    if classID == 9 and text then   -- a recipe item: "Formula: Enchant Bracer - Agility"
      AddRecipe(nil, text:match("^[^:]+:%s*(.+)$") or text)
    end
  end
end
if ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", OnLink) end
if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", OnLink) end
