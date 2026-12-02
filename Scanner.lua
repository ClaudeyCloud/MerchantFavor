-- Scanner.lua: 通过 C_AuctionHouse 批量查询目标物品的实时最低一口价与可购数量。
-- 由 OnUpdate 驱动，受服务端限流（AUCTION_HOUSE_THROTTLED_*）约束。

local addonName, MF = ...

local Scanner = {}
MF.Scanner = Scanner

local frame = CreateFrame("Frame")
frame:Hide()

local S = {
  running = false,
  queue = {},
  batch = nil,
  expected = nil,
  resolved = nil,
  resolvedCount = 0,
  sent = false,
  sentAt = 0,
  doneCount = 0,
  totalCount = 0,
  onDone = nil,
  singleMode = false,
  retryCount = {},
  lastPrint = 0,
}

local MAX_RETRY = 2

local function normalizeID(itemRef)
  if type(itemRef) == "number" then return itemRef end
  if type(itemRef) == "table" and itemRef.itemID then return itemRef.itemID end
  return nil
end

local function makeSorts()
  if Auctionator and Auctionator.Constants and Auctionator.Constants.CommodityResultsSorts then
    return Auctionator.Constants.CommodityResultsSorts
  end
  return { sortOrder = 0, reverseSort = false }
end

local function readCommodity(id)
  if not C_AuctionHouse or not C_AuctionHouse.GetNumCommoditySearchResults then return nil end
  local ok, n = pcall(C_AuctionHouse.GetNumCommoditySearchResults, id)
  if not ok or not n then return nil end
  local totalQty, minUnit = 0, nil
  for i = 1, n do
    local rok, r = pcall(C_AuctionHouse.GetCommoditySearchResultInfo, id, i)
    if rok and type(r) == "table" and r.unitPrice then
      totalQty = totalQty + (r.quantity or 0)
      if not minUnit or r.unitPrice < minUnit then
        minUnit = r.unitPrice
      end
    end
  end
  if not minUnit then return nil end
  return minUnit, totalQty
end

local function readItem(id)
  if not C_AuctionHouse or not C_AuctionHouse.MakeItemKey or not C_AuctionHouse.GetNumItemSearchResults then
    return nil
  end
  local ok, key = pcall(C_AuctionHouse.MakeItemKey, id)
  if not ok or not key then return nil end
  local ok2, n = pcall(C_AuctionHouse.GetNumItemSearchResults, key)
  if not ok2 or not n then return nil end
  local totalQty, minUnit = 0, nil
  for i = 1, n do
    local rok, r = pcall(C_AuctionHouse.GetItemSearchResultInfo, key, i)
    if rok and type(r) == "table" and (r.buyoutAmount or 0) > 0 and (r.quantity or 0) > 0 then
      local unit = r.buyoutAmount / r.quantity
      totalQty = totalQty + r.quantity
      if not minUnit or unit < minUnit then minUnit = unit end
    end
  end
  if not minUnit then return nil end
  return minUnit, totalQty
end

local function resolve(id)
  local unit, qty = readCommodity(id)
  if not unit then
    unit, qty = readItem(id)
  end
  if unit then
    MF.Prices:SetFromResults(id, unit, qty)
    return true
  end
  return false
end

local function progress()
  local pct = S.totalCount > 0 and (S.doneCount / S.totalCount * 100) or 0
  if MF.UI and MF.UI.SetScanProgress then
    MF.UI:SetScanProgress(S.doneCount, S.totalCount, pct)
  end
  local now = GetTime()
  if now - S.lastPrint > 5 or S.doneCount == S.totalCount then
    S.lastPrint = now
    MF:Print(("扫描中 %d/%d (%d%%)"):format(S.doneCount, S.totalCount, math.floor(pct)))
  end
end

local function finishBatch()
  local batch = S.batch
  if not batch then return end
  local missing = {}
  for _, id in ipairs(batch) do
    if not S.resolved[id] then
      if resolve(id) then
        S.resolved[id] = true
      else
        missing[#missing + 1] = id
      end
    end
  end
  for _, id in ipairs(batch) do
    if S.resolved[id] then
      S.doneCount = S.doneCount + 1
      S.resolved[id] = nil
    end
  end
  S.batch = nil
  S.expected = nil
  S.sent = false

  -- 整批无结果 -> 猜测是批量查询不受支持，改用逐件查询重试
  if #missing > 0 and #missing == #batch and #batch > 1 and not S.singleMode then
    S.singleMode = true
    MF:Print("|cffffaa00批量查询无结果，切换为逐件扫描模式。|r")
    for i = #missing, 1, -1 do
      table.insert(S.queue, 1, { missing[i] })
    end
  elseif #missing > 0 then
    local requeue = {}
    for _, id in ipairs(missing) do
      local tries = (S.retryCount[id] or 0) + 1
      S.retryCount[id] = tries
      if tries <= MAX_RETRY then
        requeue[#requeue + 1] = id
      end
    end
    for i = #requeue, 1, -1 do
      table.insert(S.queue, 1, { requeue[i] })
    end
  end
  progress()
end

local function pump()
  if not S.running then return end

  if S.batch then
    -- 等待结果或超时
    local timeout = MF:Setting("scanTimeout") or 5
    if GetTime() - S.sentAt > timeout then
      finishBatch()
    end
    return
  end

  if #S.queue == 0 then
    Scanner:Finish()
    return
  end

  -- 限流检查
  if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady then
    local ok, ready = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
    if ok and not ready then
      return
    end
  end
  local delay = MF:Setting("scanDelay") or 0.6
  if S.lastSentAt and GetTime() - S.lastSentAt < delay then
    return
  end

  local batch = table.remove(S.queue, 1)
  S.batch = batch
  S.expected = {}
  S.resolved = {}
  S.resolvedCount = 0
  for _, id in ipairs(batch) do S.expected[id] = true end

  local keys = {}
  for i, id in ipairs(batch) do
    local ok, key = pcall(C_AuctionHouse.MakeItemKey, id)
    keys[i] = ok and key or id
  end

  local sent = pcall(C_AuctionHouse.SendSearchQuery, keys, makeSorts(), false)
  if not sent then
    -- 再试一次单表格式（某些版本要求单个 itemKey）
    sent = pcall(C_AuctionHouse.SendSearchQuery, keys[1], makeSorts(), false)
  end
  S.lastSentAt = GetTime()
  if not sent then
    MF:Print("|cffff5555发送拍卖行查询失败。|r")
    Scanner:Finish()
    return
  end
  S.sent = true
  S.sentAt = GetTime()
end

frame:SetScript("OnEvent", function(self, event, itemRef)
  if not S.running then return end
  if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then return end
  local id = normalizeID(itemRef)
  if not id or not S.expected or not S.expected[id] then return end
  if S.resolved[id] then return end
  if resolve(id) then
    S.resolved[id] = true
    S.resolvedCount = S.resolvedCount + 1
    if S.resolvedCount >= #S.batch then
      finishBatch()
    end
  end
end)

frame:SetScript("OnUpdate", function()
  pump()
end)

frame:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
frame:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
frame:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")

function Scanner:IsAuctionHouseOpen()
  if not C_AuctionHouse then return false end
  if AuctionHouseFrame and AuctionHouseFrame.IsShown and AuctionHouseFrame:IsShown() then
    return true
  end
  if C_AuctionHouse.IsAuctionHouseOpen then
    local ok, open = pcall(C_AuctionHouse.IsAuctionHouseOpen)
    if ok then return open end
  end
  return false
end

function Scanner:Start(ids, onDone)
  if not C_AuctionHouse or not C_AuctionHouse.SendSearchQuery then
    MF:Print("|cffff5555当前客户端没有 C_AuctionHouse API，无法扫描。|r")
    return false
  end
  if not self:IsAuctionHouseOpen() then
    MF:Print("|cffffaa00请先打开拍卖行再扫描。|r")
    return false
  end
  if S.running then
    MF:Print("扫描已在进行中。")
    return false
  end

  ids = ids or MF.Data.priceIDs
  if type(ids) ~= "table" or #ids == 0 then
    MF:Print("没有可扫描的物品。")
    return false
  end

  S.running = true
  S.queue = {}
  S.batch = nil
  S.expected = nil
  S.resolved = nil
  S.doneCount = 0
  S.totalCount = #ids
  S.retryCount = {}
  S.singleMode = false
  S.onDone = onDone
  S.lastPrint = 0
  S.lastSentAt = nil

  local size = tonumber(MF:Setting("scanBatchSize")) or 25
  if size < 1 then size = 1 end
  local i = 1
  while i <= #ids do
    local batch = {}
    for j = i, math.min(i + size - 1, #ids) do
      batch[#batch + 1] = ids[j]
    end
    S.queue[#S.queue + 1] = batch
    i = i + size
  end

  MF.Prices:ScanBegin()
  frame:Show()
  MF:Print(("开始扫描拍卖行：%d 件物品，每批 %d 件。"):format(#ids, size))
  return true
end

function Scanner:ScanAll()
  return self:Start(MF.Data.priceIDs)
end

function Scanner:Finish(stopReason)
  if not S.running then return end
  S.running = false
  S.queue = {}
  S.batch = nil
  S.expected = nil
  S.resolved = nil
  frame:Hide()
  MF.Prices:ScanEnd()
  if MF.UI and MF.UI.SetScanProgress then
    MF.UI:SetScanProgress(0, 0, nil)
  end
  if stopReason then
    MF:Print(stopReason)
  else
    local scanned = 0
    for _ in pairs(MF.Prices.cache) do scanned = scanned + 1 end
    MF:Print(("扫描完成，共缓存 %d 种物品价格。"):format(scanned))
  end
  if S.onDone then
    local cb = S.onDone
    S.onDone = nil
    pcall(cb)
  end
  if MF.Engine then MF.Engine:Recompute() end
  if MF.UI and MF.UI.Refresh then MF.UI:Refresh() end
end

function Scanner:Stop()
  self:Finish("|cffffaa00扫描已取消。|r")
end
