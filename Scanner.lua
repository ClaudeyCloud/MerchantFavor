-- Scanner.lua: 通过 C_AuctionHouse 查询目标物品的实时最低一口价与可购数量。
-- 注意：C_AuctionHouse.SendSearchQuery 每次只接受一个 itemKey，
-- 且服务端限制 100 次/分钟，因此按顺序逐件查询（每次约 0.6 秒）。

local addonName, MF = ...

local Scanner = {}
MF.Scanner = Scanner

local frame = CreateFrame("Frame")
frame:Hide()

local S = {
  running = false,
  queue = {},
  currentID = nil,
  sentAt = 0,
  doneCount = 0,
  totalCount = 0,
  onDone = nil,
  retry = {},
  lastSentAt = 0,
  lastPrint = 0,
}

local MAX_RETRY = 2
local SORTS = { { sortOrder = 0, reverseSort = false } }

local function normalizeID(itemRef)
  if type(itemRef) == "number" then return itemRef end
  if type(itemRef) == "table" and itemRef.itemID then return itemRef.itemID end
  return nil
end

local function readCommodity(id)
  if not C_AuctionHouse or not C_AuctionHouse.GetNumCommoditySearchResults then return nil end
  local ok, n = pcall(C_AuctionHouse.GetNumCommoditySearchResults, id)
  if not ok or not n or n == 0 then return nil end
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
  if not C_AuctionHouse or not C_AuctionHouse.MakeItemKey
      or not C_AuctionHouse.GetNumItemSearchResults then
    return nil
  end
  local ok, key = pcall(C_AuctionHouse.MakeItemKey, id)
  if not ok or not key then return nil end
  local ok2, n = pcall(C_AuctionHouse.GetNumItemSearchResults, key)
  if not ok2 or not n or n == 0 then return nil end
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
  if now - S.lastPrint > 6 or S.doneCount == S.totalCount then
    S.lastPrint = now
    MF:Print(("扫描中 %d/%d (%d%%)"):format(S.doneCount, S.totalCount, math.floor(pct)))
  end
end

local function completeCurrent()
  local id = S.currentID
  if not id then return end
  if resolve(id) then
    S.doneCount = S.doneCount + 1
    progress()
  else
    local tries = (S.retry[id] or 0) + 1
    S.retry[id] = tries
    if tries <= MAX_RETRY then
      table.insert(S.queue, id)
    end
  end
  S.currentID = nil
end

local function sendNext()
  if #S.queue == 0 then return false end
  local id = table.remove(S.queue, 1)
  local ok, key = pcall(C_AuctionHouse.MakeItemKey, id)
  if not ok or not key then
    MF:Debug("MakeItemKey 失败: " .. tostring(id))
    S.doneCount = S.doneCount + 1
    return true
  end
  local sent = pcall(C_AuctionHouse.SendSearchQuery, key, SORTS, false)
  if not sent then
    -- 某些版本 sorts 需要单个 table
    sent = pcall(C_AuctionHouse.SendSearchQuery, key, SORTS[1], false)
  end
  if not sent then
    MF:Print("|cffff5555发送拍卖行查询失败。|r")
    Scanner:Finish("|cffff5555扫描中止。|r")
    return false
  end
  S.currentID = id
  S.sentAt = GetTime()
  S.lastSentAt = GetTime()
  return true
end

local function pump()
  if not S.running then return end

  if S.currentID then
    if GetTime() - S.sentAt > (MF:Setting("scanTimeout") or 5) then
      completeCurrent()
    end
    return
  end

  if #S.queue == 0 then
    Scanner:Finish()
    return
  end

  if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady then
    local ok, ready = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
    if ok and not ready then return end
  end
  local delay = MF:Setting("scanDelay") or 0.6
  if S.lastSentAt ~= 0 and GetTime() - S.lastSentAt < delay then
    return
  end

  sendNext()
end

frame:SetScript("OnEvent", function(self, event, itemRef)
  if not S.running or not S.currentID then return end
  if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then return end
  local id = normalizeID(itemRef)
  if id ~= S.currentID then return end
  completeCurrent()
end)

frame:SetScript("OnUpdate", pump)
frame:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
frame:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
frame:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")

function Scanner:IsAuctionHouseOpen()
  if not C_AuctionHouse then return false end
  if AuctionHouseFrame and AuctionHouseFrame.IsShown then
    local ok, shown = pcall(AuctionHouseFrame.IsShown, AuctionHouseFrame)
    if ok then return shown end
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
  for _, id in ipairs(ids) do S.queue[#S.queue + 1] = id end
  S.currentID = nil
  S.doneCount = 0
  S.totalCount = #ids
  S.retry = {}
  S.onDone = onDone
  S.lastPrint = 0
  S.lastSentAt = 0

  MF.Prices:ScanBegin()
  frame:Show()
  MF:Print(("开始扫描拍卖行：%d 件物品（约 %d 秒）。"):format(#ids, math.ceil(#ids * 0.7)))
  return true
end

function Scanner:ScanAll()
  return self:Start(MF.Data.priceIDs)
end

function Scanner:Finish(stopReason)
  if not S.running then return end
  S.running = false
  S.queue = {}
  S.currentID = nil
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
    MF:Print(("扫描完成：%d/%d 件有报价，价格缓存共 %d 种物品。"):format(
      S.doneCount, S.totalCount, scanned))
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
