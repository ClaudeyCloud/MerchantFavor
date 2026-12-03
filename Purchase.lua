-- Purchase.lua: Auctionator 购物清单 + 一键采购（真实下单，带二次确认）。
--
-- 流程：点「一键购买」→ 确认框（金额 / 预算 / 涨价容忍）→ 逐项 搜索 → 价格闸门
--       → 提交购买 → 结果事件。
--
-- 价格闸门（priceTolerancePercent，默认 5%）：
--   * 实际单价比计划价上浮不超过容忍度 → 自动放行；
--   * 超出 → 先取消本次提交，再弹两次确认（涨幅、还剩多少、总价影响），
--     确认后仅对本项放行；
--   * 预计总花费超出预算 → 直接停止，不做确认。

local addonName, MF = ...

local Purchase = {}
MF.Purchase = Purchase

local frame = CreateFrame("Frame")
frame:Hide()

local P = {
  running = false,
  paused = false,
  queue = {},
  index = 0,
  phase = "idle",
  current = nil,
  spent = 0,
  planTotal = 0,
  budget = 0,
  budgetLeft = 0,
  sentAt = 0,
  results = nil,
  resultsType = nil,
  totalQty = 0,
  log = {},
  pendingTotal = nil,
}

local SEARCH_TIMEOUT = 5
local PRICE_TIMEOUT = 8

-- 前向声明（这些函数互相调用）
local searchCurrent, finish, buyNext, buyItemStacks, handleSearchDone, pauseForPrice

local function log(msg)
  P.log[#P.log + 1] = msg
  MF:Print(msg)
end

local function money(c)
  return MF.Util.Money(c, true)
end

local function signedMoney(c)
  c = tonumber(c) or 0
  if c >= 0 then return "+" .. money(c) end
  return "-" .. money(-c)
end

local function pctText(p)
  return ("%+.1f%%"):format(p)
end

-- 容忍的涨价幅度（百分比，0 = 不允许涨价）
local function tolPercent()
  local v = tonumber(MF:Setting("priceTolerancePercent"))
  if not v then v = 5 end
  if v < 0 then v = 0 end
  return v
end

-- 本项当前允许的最高单价
local function limitFor(it)
  if it.allowUnit then return it.allowUnit end
  local base = tonumber(it.baseUnit)
  if not base or base <= 0 then return math.huge end
  return base * (1 + tolPercent() / 100)
end

-- ===== 方案 -> 待购清单 =====
-- itemID -> { id, qty, baseUnit }（baseUnit = 计划时用的单价，作为涨价基准）
-- 数量以 plan.materials 为准：Engine 在勾选「用背包」时已扣掉背包里的箱子/材料，
-- 这里不能再按 entries 重算，否则会把已有的物品又买一遍。
function Purchase:PlanToItems(plan)
  local items, order = {}, {}

  local function add(id, qty, unit)
    if not id or not qty or qty <= 0 then return end
    if not items[id] then
      items[id] = { id = id, qty = 0, baseUnit = unit }
      order[#order + 1] = id
    end
    local it = items[id]
    it.qty = it.qty + qty
    -- 多个方案条目共用同一物品时，取最保守（最低）的基准价
    if unit and (not it.baseUnit or unit < it.baseUnit) then
      it.baseUnit = unit
    end
  end

  local materials = plan.materials
  local hasMaterials = materials and next(materials) ~= nil

  if hasMaterials then
    for matID, m in pairs(materials) do
      add(matID, m.qty, nil)
    end
  else
    -- 兼容没有 materials 的方案（例如手工构造的 plan）
    for _, e in ipairs(plan.entries or {}) do
      local opt = e.option
      add(e.crateID, e.buyCrates or e.count, e.crateUnit)
      if opt then
        add(opt.matID, opt.qty * (e.buyCrates or e.count), opt.matUnit)
      end
    end
  end

  -- 补单价基准（涨价判定的参照）
  for _, e in ipairs(plan.entries or {}) do
    local opt = e.option
    if items[e.crateID] then items[e.crateID].baseUnit = e.crateUnit end
    if opt and items[opt.matID] then items[opt.matID].baseUnit = opt.matUnit end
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

  local items = self:PlanToItems(plan)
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

-- ===== 状态机 =====
searchCurrent = function()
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

finish = function(msg, isError)
  P.running = false
  P.paused = false
  P.current = nil
  P.phase = "idle"
  frame:Hide()
  if msg then
    log(isError and ("|cffff5555" .. msg .. "|r") or msg)
  end
  MF:Print(("|cff99ff99采购结束，共花费 %s。|r"):format(money(P.spent)))
end

buyNext = function()
  if not P.running then return end
  if P.paused then return end
  if P.index > #P.queue then
    finish("全部物品处理完毕。")
    return
  end
  P.current = P.queue[P.index]
  P.phase = "search"
  P.sentAt = GetTime()
  searchCurrent()
end

-- 剩余待买（含当前项）
local function remainingStats()
  local items, qty = 0, 0
  for i = P.index, #P.queue do
    items = items + 1
    qty = qty + (P.queue[i].qty or 0)
  end
  return items, qty
end

-- 涨价超容忍度：暂停，弹两次确认
pauseForPrice = function(it, unitPrice, ctx, resume)
  if P.paused then return end
  P.paused = true

  local base = tonumber(it.baseUnit) or 0
  local pct = base > 0 and ((unitPrice - base) / base * 100) or nil
  local deltaItem = base > 0 and (unitPrice - base) * it.qty or 0
  local projectTotal = P.planTotal + deltaItem
  local itemsLeft, qtyLeft = remainingStats()
  local budget = P.budget or 0
  local tol = tolPercent()
  local name = MF.Util.ItemName(it.id)

  local function abortRun()
    finish("已中止采购。", true)
  end

  -- 预算硬上限：不给「继续」，直接停
  if budget > 0 and projectTotal > budget then
    MF.Confirm:Ask{
      title = "预计花费超出预算",
      lines = {
        ("正在买入：%s × %d（第 %d/%d 项）"):format(name, it.qty, P.index, #P.queue),
        ("单价：%s → %s"):format(money(base), money(unitPrice)),
        { text = ("若买完剩余计划，总花费 %s，超过预算 %s。"):format(money(projectTotal), money(budget)),
          color = MF.Confirm.COLOR.red },
        "已停止采购。可以调高预算或降低目标青睐后重试。",
      },
      buttons = { { text = "知道了" } },
      onCancel = abortRun,
    }
    return
  end

  local lines = {
    ("正在买入：%s × %d（第 %d/%d 项）"):format(name, it.qty, P.index, #P.queue),
  }
  if pct then
    lines[#lines + 1] = ("单价：%s → %s（%s）"):format(money(base), money(unitPrice), pctText(pct))
  else
    lines[#lines + 1] = ("单价：%s（没有计划价可比）"):format(money(unitPrice))
  end
  lines[#lines + 1] = ("还需购买：%d 项、%d 件"):format(itemsLeft, qtyLeft)
  if base > 0 then
    lines[#lines + 1] = ("若按现价买完剩余计划：总花费 %s → %s（%s）"):format(
      money(P.planTotal), money(projectTotal), signedMoney(deltaItem))
  end
  lines[#lines + 1] = { text = ("涨幅已超过容忍度 %.0f%%。"):format(tol), color = MF.Confirm.COLOR.red }

  local function askSecond()
    MF.Confirm:Ask{
      title = "再次确认",
      lines = {
        { text = "第二次确认：仍要按上涨后的价格继续买入吗？", color = MF.Confirm.COLOR.gold },
        ("%s × %d，单价 %s（%s）"):format(name, it.qty, money(unitPrice), pct and pctText(pct) or "无基准"),
        ("剩余 %d 项、%d 件未买；全部买完预计多花 %s。"):format(itemsLeft, qtyLeft, signedMoney(deltaItem)),
        "确认后仅对本项放行，后续物品仍按原规则校验。",
      },
      buttons = {
        {
          text = "确认继续",
          onClick = function()
            P.paused = false
            if ctx == "item" then
              it.allowUnit = math.huge -- 板条箱这类非商品：本项按市价买，靠预算兜底
            else
              it.allowUnit = unitPrice
            end
            log(("|cffffcc66已确认：%s 按 %s 继续。|r"):format(name, money(unitPrice)))
            resume()
          end,
        },
        { text = "中止采购" },
      },
      onCancel = abortRun,
    }
  end

  MF.Confirm:Ask{
    title = "价格已上涨",
    lines = lines,
    buttons = {
      { text = "继续购买", onClick = askSecond },
      { text = "中止采购" },
    },
    onCancel = abortRun,
  }
end

-- 非商品（例如板条箱）：逐口价买下最便宜的若干组
buyItemStacks = function(it)
  local need = it.qty - (it.bought or 0)
  local i = it.auctionIdx or 1
  local limit = limitFor(it)
  local spent = 0

  while i <= #P.results do
    if need <= 0 then break end
    local a = P.results[i]
    if a.unit > limit then
      it.auctionIdx = i
      pauseForPrice(it, a.unit, "item", function() buyItemStacks(it) end)
      return
    end
    if P.budgetLeft <= 0 then break end
    if a.total <= P.budgetLeft then
      local ok = pcall(C_AuctionHouse.PlaceBid, a.auctionID, a.total)
      if ok then
        local take = math.min(a.qty, need)
        spent = spent + a.unit * take
        need = need - take
        it.bought = (it.bought or 0) + take
        P.spent = P.spent + a.unit * take
        P.budgetLeft = P.budgetLeft - a.unit * take
      end
    end
    i = i + 1
  end
  it.auctionIdx = i

  local name = MF.Util.ItemName(it.id)
  log(("  %s：按一口价买入 %d 个，花费 %s"):format(name, it.qty - need, money(spent)))
  if need > 0 then
    log(("|cffffaa00%s 还差 %d 个未买到（超价或预算不足）。|r"):format(name, need))
  end
  P.index = P.index + 1
  buyNext()
end

handleSearchDone = function()
  local it = P.current
  if not it then return end
  local name = MF.Util.ItemName(it.id)

  if P.resultsType == "commodity" then
    local unitPrice = P.results[1] and P.results[1].unit
    if not unitPrice then
      log("|cffffaa00" .. name .. " 没有在售商品，跳过。|r")
      P.index = P.index + 1
      buyNext()
      return
    end
    if unitPrice > limitFor(it) then
      pauseForPrice(it, unitPrice, "search", function() handleSearchDone() end)
      return
    end
    P.phase = "price"
    P.sentAt = GetTime()
    local ok = pcall(C_AuctionHouse.StartCommoditiesPurchase, it.id, it.qty)
    if not ok then
      log("|cffff5555发起购买失败：" .. name .. "|r")
      P.index = P.index + 1
      buyNext()
    end
  elseif P.resultsType == "item" then
    buyItemStacks(it)
  else
    log("|cffffaa00没有搜索到结果：" .. name .. "|r")
    P.index = P.index + 1
    buyNext()
  end
end

frame:SetScript("OnEvent", function(self, event, a, b)
  if not P.running or P.paused then return end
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
    -- 涨价超出容忍度：取消本次提交，弹两次确认
    if unitPrice and unitPrice > limitFor(it) then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
      P.phase = "idle"
      pauseForPrice(it, unitPrice, "price", function() searchCurrent() end)
      return
    end
    -- 预算硬上限
    if totalPrice and totalPrice > P.budgetLeft then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
      log(("|cffffaa00%s 总价 %s 超出剩余预算，已跳过。|r"):format(
        MF.Util.ItemName(it.id), money(totalPrice)))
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
    log(("  %s ×%d 购买成功，花费 %s。"):format(MF.Util.ItemName(it.id), it.qty, money(spent)))
    P.index = P.index + 1
    buyNext()
  elseif event == "COMMODITY_PURCHASE_FAILED" then
    log("|cffffaa00购买失败：" .. MF.Util.ItemName(it.id) .. "|r")
    P.index = P.index + 1
    buyNext()
  end
end)

frame:SetScript("OnUpdate", function()
  if not P.running or P.paused then return end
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

-- ===== 对外接口 =====
function Purchase:IsRunning()
  return P.running
end

function Purchase:_begin(payload)
  P.running = true
  P.paused = false
  P.queue = payload.items
  P.index = 1
  P.spent = 0
  P.planTotal = payload.planTotal
  P.budget = payload.budget
  P.budgetLeft = payload.budget > 0 and payload.budget or math.huge
  P.log = {}
  P.phase = "idle"
  P.current = nil
  P.pendingTotal = nil
  frame:Show()
  MF:Print(("|cffffff00开始采购 %d 项（真实下单）……|r"):format(#P.queue))
  buyNext()
end

function Purchase:Start(plan)
  if P.running then
    MF:Print("采购已在进行中。")
    return false
  end
  if MF.Confirm and MF.Confirm:IsShown() then
    MF:Print("请先处理当前确认框。")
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

  local items = self:PlanToItems(plan)
  if #items == 0 then
    MF:Print("采购清单为空。")
    return false
  end

  local units, planTotal = 0, 0
  for _, it in ipairs(items) do
    units = units + it.qty
    planTotal = planTotal + (it.baseUnit or 0) * it.qty
  end
  local budget = tonumber(MF:Setting("budget")) or 0
  local tol = tolPercent()

  local payload = { items = items, planTotal = planTotal, budget = budget }

  local priceLine
  if planTotal > 0 then
    priceLine = ("共 %d 项、%d 件，按当前扫描价预计 %s。"):format(#items, units, money(planTotal))
  else
    priceLine = ("共 %d 项、%d 件（部分物品没有扫描价，无法估算总额）。"):format(#items, units)
  end

  if not MF.Confirm then
    MF:Print("|cffff5555确认框模块未加载（Confirm.lua），请完全退出游戏重启后再试。|r")
    return false
  end

  local lines = {
    priceLine,
    budget > 0 and ("预算上限：%s。"):format(money(budget)) or "预算：不限。",
    { text = ("价格保护：单项实际单价比计划价上浮不超过 %.0f%% 时自动继续；"):format(tol) },
    { text = "超过则暂停并弹两次确认（涨幅、剩余数量、多花多少）；预计总额超出预算会直接停止。" },
  }
  local bagCrates = plan.ownCrates or 0
  local bagMats = plan.bagMatUsed or 0
  if bagCrates > 0 or bagMats > 0 then
    lines[#lines + 1] = {
      text = ("背包抵扣：板条箱 %d 个、材料 %d 件；原价 %s → 实付 %s"):format(
        bagCrates, bagMats, money(plan.marketCost or planTotal), money(planTotal)),
      color = MF.Confirm.COLOR.gold,
    }
  end
  lines[#lines + 1] = { text = "确认后会真实下单，购买不可撤销。", color = MF.Confirm.COLOR.gold }

  MF.Confirm:Ask{
    title = "一键购买确认",
    lines = lines,
    buttons = {
      { text = "确认购买", onClick = function() self:_begin(payload) end },
      { text = "取消" },
    },
    onCancel = function() MF:Print("已取消购买。") end,
  }
  return true
end

function Purchase:Stop()
  if not P.running then return end
  pcall(C_AuctionHouse.CancelCommoditiesPurchase)
  finish("采购已中止。", true)
end
