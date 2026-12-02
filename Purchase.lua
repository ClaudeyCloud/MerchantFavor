-- Purchase.lua: 生成 Auctionator 购物清单 + 一键采购。
-- 采购是逐件进行的：搜索 -> 定价确认（受单价上限与总预算约束）-> 提交购买。
-- 默认处于演练模式（dryRun = true），只计算不实际下单。

local addonName, MF = ...

local Purchase = {}
MF.Purchase = Purchase

local frame = CreateFrame("Frame")
frame:Hide()

local P = {
  running = false,
  queue = {},
  index = 0,
  phase = "idle",
  current = nil,
  spent = 0,
  budgetLeft = 0,
  sentAt = 0,
  results = nil,
  resultsType = nil,
  totalQty = 0,
  log = {},
}

local SEARCH_TIMEOUT = 5
local PRICE_TIMEOUT = 8

local function log(msg)
  P.log[#P.log + 1] = msg
  MF:Print(msg)
end

-- 把方案转成待购清单：itemID -> {qty, capUnit}
function Purchase:PlanToItems(plan, multiplier)
  local items = {}
  local order = {}
  local function add(id, qty, capUnit)
    if not items[id] then
      items[id] = { id = id, qty = 0, capUnit = capUnit }
      order[#order + 1] = id
    end
    items[id].qty = items[id].qty + qty
    if capUnit and (not items[id].capUnit or capUnit < items[id].capUnit) then
      items[id].capUnit = capUnit
    end
  end

  for _, e in ipairs(plan.entries or {}) do
    local opt = e.option
    local crateCap = e.crateUnit and math.ceil(e.crateUnit * multiplier) or nil
    add(e.crateID, e.count, crateCap)
    if opt then
      add(opt.matID, opt.qty * e.count, math.ceil(opt.matUnit * multiplier))
    end
  end

  local list = {}
  for _, id in ipairs(order) do list[#list + 1] = items[id] end
  table.sort(list, function(a, b) return a.id < b.id end)
  return list
end

function Purchase:CreateShoppingList(plan)
  plan = plan or MF.Engine:BuildPlan()
  if not plan or not plan.entries or #plan.entries == 0 then
    MF:Print("|cffffaa00还没有可用的采购方案，请先扫描价格。|r")
    return false
  end
  if not (Auctionator and Auctionator.API and Auctionator.API.v1
      and Auctionator.API.v1.CreateShoppingList and Auctionator.API.v1.ConvertToSearchString) then
    MF:Print("|cffff5555未检测到 Auctionator API，无法生成购物清单。|r")
    return false
  end

  local items = self:PlanToItems(plan, 1)
  local terms = {}
  for _, it in ipairs(items) do
    local name = MF.Util.ItemName(it.id)
    local ok, term = pcall(Auctionator.API.v1.ConvertToSearchString, MF.CALLER, {
      searchString = name,
      isExact = true,
      quantity = it.qty,
    })
    if ok and term then
      terms[#terms + 1] = term
    else
      log("|cffffaa00无法转换搜索词：" .. name .. "|r")
    end
  end

  local listName = MF:Setting("shoppingListName") or "商人青睐采购"
  local ok, err = pcall(Auctionator.API.v1.CreateShoppingList, MF.CALLER, listName, terms)
  if ok then
    MF:Print(("|cff99ff99已生成 Auctionator 购物清单「%s」，共 %d 项。|r"):format(listName, #terms))
    return true
  end
  MF:Print("|cffff5555生成购物清单失败：" .. tostring(err) .. "|r")
  return false
end

-- 内部：开始搜索当前物品
local function searchCurrent()
  local it = P.current
  if not it then return end
  local ok, key = pcall(C_AuctionHouse.MakeItemKey, it.id)
  if not ok then
    log("|cffff5555MakeItemKey 失败：" .. tostring(it.id) .. "|r")
    return
  end
  P.phase = "search"
  P.results = nil
  P.resultsType = nil
  P.totalQty = 0
  local sorts = { { sortOrder = 0, reverseSort = false } }
  local sent = pcall(C_AuctionHouse.SendSearchQuery, key, sorts, false)
  if not sent then
    pcall(C_AuctionHouse.SendSearchQuery, key, sorts[1], false)
  end
  P.sentAt = GetTime()
end

local function readSearchResults(id)
  local commodity = {}
  local itemAuctions = {}

  local okC, nC = pcall(C_AuctionHouse.GetNumCommoditySearchResults, id)
  if okC and nC and nC > 0 then
    P.resultsType = "commodity"
    for i = 1, nC do
      local rok, r = pcall(C_AuctionHouse.GetCommoditySearchResultInfo, id, i)
      if rok and r and r.unitPrice then
        commodity[#commodity + 1] = { unit = r.unitPrice, qty = r.quantity or 0 }
      end
    end
  end

  local okK, key = pcall(C_AuctionHouse.MakeItemKey, id)
  if okK and key then
    local okI, nI = pcall(C_AuctionHouse.GetNumItemSearchResults, key)
    if okI and nI and nI > 0 then
      P.resultsType = "item"
      for i = 1, nI do
        local rok, r = pcall(C_AuctionHouse.GetItemSearchResultInfo, key, i)
        if rok and r and (r.buyoutAmount or 0) > 0 and (r.quantity or 0) > 0 then
          itemAuctions[#itemAuctions + 1] = {
            auctionID = r.auctionID,
            unit = r.buyoutAmount / r.quantity,
            qty = r.quantity,
            total = r.buyoutAmount,
          }
        end
      end
    end
  end

  if P.resultsType == "commodity" then
    table.sort(commodity, function(a, b) return a.unit < b.unit end)
    for _, r in ipairs(commodity) do P.totalQty = P.totalQty + r.qty end
    P.results = commodity
  elseif P.resultsType == "item" then
    table.sort(itemAuctions, function(a, b) return a.unit < b.unit end)
    for _, r in ipairs(itemAuctions) do P.totalQty = P.totalQty + r.qty end
    P.results = itemAuctions
  end
  return P.resultsType ~= nil
end

local function finish(msg, isError)
  P.running = false
  frame:Hide()
  if msg then
    log(isError and ("|cffff5555" .. msg .. "|r") or msg)
  end
  MF:Print(("|cff99ff99采购结束，共花费 %s。|r"):format(MF.Util.Money(P.spent, true)))
end

local function buyNext()
  if not P.running then return end
  if P.index > #P.queue then
    finish("全部物品处理完毕。")
    return
  end
  P.current = P.queue[P.index]
  P.phase = "search"
  P.sentAt = GetTime()
  searchCurrent()
end

local function handleSearchDone()
  local it = P.current
  if not it then return end
  if P.resultsType == "commodity" then
    local unitPrice = P.results[1] and P.results[1].unit
    if not unitPrice then
      log("|cffffaa00" .. MF.Util.ItemName(it.id) .. " 没有在售商品，跳过。|r")
      P.index = P.index + 1
      buyNext()
      return
    end
    if it.capUnit and unitPrice > it.capUnit then
      log(("|cffffaa00%s 单价 %s 超过上限 %s，跳过。|r"):format(
        MF.Util.ItemName(it.id), MF.Util.Money(unitPrice, true), MF.Util.Money(it.capUnit, true)))
      P.index = P.index + 1
      buyNext()
      return
    end
    P.phase = "price"
    P.sentAt = GetTime()
    local ok = pcall(C_AuctionHouse.StartCommoditiesPurchase, it.id, it.qty)
    if not ok then
      log("|cffff5555发起购买失败：" .. MF.Util.ItemName(it.id) .. "|r")
      P.index = P.index + 1
      buyNext()
    end
  elseif P.resultsType == "item" then
    -- 非商品类（例如板条箱）：逐口价买下最便宜的若干组
    local need = it.qty
    local spent = 0
    for _, a in ipairs(P.results) do
      if need <= 0 then break end
      if it.capUnit and a.unit > it.capUnit then break end
      if P.budgetLeft <= 0 then break end
      if a.total <= P.budgetLeft then
        local ok = pcall(C_AuctionHouse.PlaceBid, a.auctionID, a.total)
        if ok then
          local take = math.min(a.qty, need)
          spent = spent + a.unit * take
          need = need - take
          P.spent = P.spent + a.unit * take
          P.budgetLeft = P.budgetLeft - a.unit * take
        end
      end
    end
    log(("  %s：按一口价买入 %d 个，花费 %s"):format(
      MF.Util.ItemName(it.id), it.qty - need, MF.Util.Money(spent, true)))
    P.index = P.index + 1
    buyNext()
  else
    log("|cffffaa00没有搜索到结果：" .. MF.Util.ItemName(it.id) .. "|r")
    P.index = P.index + 1
    buyNext()
  end
end

frame:SetScript("OnEvent", function(self, event, a, b)
  if not P.running then return end
  local it = P.current
  if not it then return end

  if event == "COMMODITY_SEARCH_RESULTS_UPDATED" and a == it.id then
    if readSearchResults(it.id) then handleSearchDone() end
  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
    local id = type(a) == "table" and a.itemID or a
    if id == it.id then
      if readSearchResults(it.id) then handleSearchDone() end
    end
  elseif event == "COMMODITY_PRICE_UPDATED" then
    local unitPrice, totalPrice = a, b
    if P.phase ~= "price" then return end
    if not totalPrice then
      -- 不同版本参数顺序可能相反
      unitPrice, totalPrice = b, a
    end
    local allowed = it.capUnit and (it.qty * it.capUnit) or math.huge
    if it.capUnit and unitPrice and unitPrice > it.capUnit then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
      log(("|cffffaa00%s 实际单价 %s 超限，已取消。|r"):format(
        MF.Util.ItemName(it.id), MF.Util.Money(unitPrice, true)))
      P.index = P.index + 1
      buyNext()
      return
    end
    if totalPrice and totalPrice > allowed then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
      log(("|cffffaa00%s 总价 %s 超限，已取消。|r"):format(
        MF.Util.ItemName(it.id), MF.Util.Money(totalPrice, true)))
      P.index = P.index + 1
      buyNext()
      return
    end
    P.pendingTotal = totalPrice
    local ok = pcall(C_AuctionHouse.ConfirmCommoditiesPurchase, it.id, it.qty)
    if not ok then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
      log("|cffff5555确认购买失败：" .. MF.Util.ItemName(it.id) .. "|r")
      P.index = P.index + 1
      buyNext()
    else
      P.phase = "confirm"
      P.sentAt = GetTime()
    end
  elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
    log("|cffffaa00价格不可用：" .. MF.Util.ItemName(it.id) .. "|r")
    P.index = P.index + 1
    buyNext()
  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
    local spent = P.pendingTotal or 0
    P.spent = P.spent + spent
    if P.budgetLeft ~= math.huge then P.budgetLeft = P.budgetLeft - spent end
    P.pendingTotal = nil
    log(("  %s ×%d 购买成功，花费 %s。"):format(MF.Util.ItemName(it.id), it.qty, MF.Util.Money(spent, true)))
    P.index = P.index + 1
    buyNext()
  elseif event == "COMMODITY_PURCHASE_FAILED" then
    log("|cffffaa00购买失败：" .. MF.Util.ItemName(it.id) .. "|r")
    P.index = P.index + 1
    buyNext()
  end
end)

frame:SetScript("OnUpdate", function()
  if not P.running then return end
  local now = GetTime()
  if P.phase == "search" and now - P.sentAt > SEARCH_TIMEOUT then
    log("|cffffaa00搜索超时：" .. MF.Util.ItemName(P.current.id) .. "|r")
    P.index = P.index + 1
    buyNext()
  elseif P.phase == "price" and now - P.sentAt > PRICE_TIMEOUT then
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
    log("|cffffaa00定价超时：" .. MF.Util.ItemName(P.current.id) .. "|r")
    P.index = P.index + 1
    buyNext()
  elseif P.phase == "confirm" and now - P.sentAt > PRICE_TIMEOUT then
    log("|cffffaa00确认超时：" .. MF.Util.ItemName(P.current.id) .. "|r")
    P.index = P.index + 1
    buyNext()
  end
end)

for _, e in ipairs({
  "COMMODITY_SEARCH_RESULTS_UPDATED",
  "ITEM_SEARCH_RESULTS_UPDATED",
  "COMMODITY_PRICE_UPDATED",
  "COMMODITY_PRICE_UNAVAILABLE",
  "COMMODITY_PURCHASE_SUCCEEDED",
  "COMMODITY_PURCHASE_FAILED",
}) do
  frame:RegisterEvent(e)
end

function Purchase:IsDryRun()
  return MF:Setting("dryRun") ~= false
end

function Purchase:Start(plan)
  if self.running or P.running then
    MF:Print("采购已在进行中。")
    return false
  end
  if not MF.Scanner:IsAuctionHouseOpen() then
    MF:Print("|cffffaa00请先打开拍卖行。|r")
    return false
  end
  plan = plan or MF.Engine:BuildPlan()
  if not plan or not plan.entries or #plan.entries == 0 then
    MF:Print("|cffffaa00没有可执行的采购方案。|r")
    return false
  end

  local multiplier = tonumber(MF:Setting("maxPriceMultiplier")) or 1.1
  local items = self:PlanToItems(plan, multiplier)
  if #items == 0 then
    MF:Print("采购清单为空。")
    return false
  end

  local budget = tonumber(MF:Setting("budget")) or 0
  local budgetLeft = budget > 0 and budget or math.huge

  MF:Print("|cffffff00采购预览：|r")
  local total = 0
  for _, it in ipairs(items) do
    local name = MF.Util.ItemName(it.id)
    local unit = it.capUnit or 0
    MF:Print(("  %s ×%d（单价上限 %s）"):format(name, it.qty, MF.Util.Money(unit, true)))
    total = total + unit * it.qty
  end
  MF:Print(("  预计合计：%s；预算：%s"):format(
    MF.Util.Money(total, true),
    budget > 0 and MF.Util.Money(budget, true) or "不限"))

  if self:IsDryRun() then
    MF:Print("|cff99ff99演练模式：未实际购买。输入 |cffffff00/mf dry 0|r 后再次执行 /mf buy 可实际购买。|r")
    return true
  end

  P.running = true
  P.queue = items
  P.index = 1
  P.spent = 0
  P.budgetLeft = budgetLeft
  P.log = {}
  P.phase = "idle"
  P.current = nil
  frame:Show()
  MF:Print(("|cffffff00开始采购 %d 项物品……|r"):format(#items))
  buyNext()
  return true
end

function Purchase:Stop()
  if not P.running then return end
  pcall(C_AuctionHouse.CancelCommoditiesPurchase)
  finish("采购已中止。", true)
end
