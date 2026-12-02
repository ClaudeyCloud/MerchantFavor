-- Scanner.lua: 定向扫描（只扫板条箱与它实际需要的材料），不做全量 AH 扫描。
--
-- 限频策略（服务端约 100 次搜索/分钟）：
--   * 每次查询前检查 C_AuctionHouse.IsThrottledMessageSystemReady()，未就绪则等待
--     AUCTION_HOUSE_THROTTLED_SYSTEM_READY 事件；
--   * 查询间隔默认 0.6 秒；被 DROPPED 时自动退避；
--   * 两阶段：先扫箱子（约 30 次），再只扫"在售箱子"用得到的材料；
--   * TTL 缓存：默认 5 分钟内不重复扫描（/mf scan force 强制刷新）。
--
-- 注意：C_AuctionHouse.SendSearchQuery 一次只接受一个 itemKey。

local addonName, MF = ...

local Scanner = {}
MF.Scanner = Scanner

local frame = CreateFrame("Frame")
frame:Hide()

local S = {
  running = false,
  mode = "smart",      -- "smart" | "full"
  force = false,
  phase = 0,           -- 1=箱子 2=材料
  queue = {},
  currentID = nil,
  sentAt = 0,
  lastSentAt = 0,
  doneCount = 0,       -- 已完成（含缓存命中）
  totalCount = 0,
  retry = {},
  onDone = nil,
  drops = 0,
  lastPrint = 0,
  scannedThisRun = {},
}

local MAX_RETRY = 2
local SORTS = { { sortOrder = 0, reverseSort = false } }

local function normalizeID(itemRef)
  if type(itemRef) == "number" then return itemRef end
  if type(itemRef) == "table" and itemRef.itemID then return itemRef.itemID end
  return nil
end

-- 某物品的取价深度：箱子与材料分开配置
local function depthForItem(id)
  if MF.Data and MF.Data.crates[id] then
    return tonumber(MF:Setting("scanDepthCrates")) or 10
  end
  return tonumber(MF:Setting("scanDepthMaterials")) or 100
end

-- 按单价升序排序后，返回「买够 depth 件时的边际单价」、最低价、总数量
local function depthPrice(entries, depth)
  local totalQty = 0
  for _, e in ipairs(entries) do totalQty = totalQty + e.qty end
  if #entries == 0 then return nil, nil, 0 end
  table.sort(entries, function(a, b) return a.unit < b.unit end)
  local minUnit = entries[1].unit
  local price = minUnit
  if depth and depth > 0 then
    local acc = 0
    for _, e in ipairs(entries) do
      acc = acc + e.qty
      price = e.unit
      if acc >= depth then break end
    end
  end
  return price, minUnit, totalQty
end

local function readCommodity(id, depth)
  if not C_AuctionHouse or not C_AuctionHouse.GetNumCommoditySearchResults then return nil end
  local ok, n = pcall(C_AuctionHouse.GetNumCommoditySearchResults, id)
  if not ok or not n or n == 0 then return nil end
  local entries = {}
  for i = 1, n do
    local rok, r = pcall(C_AuctionHouse.GetCommoditySearchResultInfo, id, i)
    if rok and type(r) == "table" and r.unitPrice and (r.quantity or 0) > 0 then
      entries[#entries + 1] = { unit = r.unitPrice, qty = r.quantity }
    end
  end
  return depthPrice(entries, depth)
end

local function readItem(id, depth)
  if not C_AuctionHouse or not C_AuctionHouse.MakeItemKey
      or not C_AuctionHouse.GetNumItemSearchResults then
    return nil
  end
  local ok, key = pcall(C_AuctionHouse.MakeItemKey, id)
  if not ok or not key then return nil end
  local ok2, n = pcall(C_AuctionHouse.GetNumItemSearchResults, key)
  if not ok2 or not n or n == 0 then return nil end
  local entries = {}
  for i = 1, n do
    local rok, r = pcall(C_AuctionHouse.GetItemSearchResultInfo, key, i)
    if rok and type(r) == "table" and (r.buyoutAmount or 0) > 0 and (r.quantity or 0) > 0 then
      entries[#entries + 1] = { unit = r.buyoutAmount / r.quantity, qty = r.quantity }
    end
  end
  if #entries == 0 then return nil end
  return depthPrice(entries, depth)
end

local function resolve(id)
  local depth = depthForItem(id)
  local unit, minUnit, qty = readCommodity(id, depth)
  if not unit then
    unit, minUnit, qty = readItem(id, depth)
  end
  if unit then
    MF.Prices:SetFromResults(id, unit, qty, minUnit, depth)
    return true
  end
  return false
end

local function ttl()
  local v = tonumber(MF:Setting("scanCacheTTL"))
  if v == nil then v = 300 end
  return v
end

local function isFresh(id)
  if S.force then return false end
  local age = MF.Prices:Age(id)
  return age ~= nil and age <= ttl() and MF.Prices.cache[id] ~= nil
end

local function progress()
  local pct = S.totalCount > 0 and (S.doneCount / S.totalCount * 100) or 0
  if MF.UI and MF.UI.SetScanProgress then
    MF.UI:SetScanProgress(S.doneCount, S.totalCount, pct, S.phase)
  end
  local now = GetTime()
  if now - S.lastPrint > 6 or S.doneCount == S.totalCount then
    S.lastPrint = now
    MF:Print(("扫描中[%s] %d/%d (%d%%)"):format(
      S.phase == 1 and "箱子" or "材料", S.doneCount, S.totalCount, math.floor(pct)))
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

local function currentDelay()
  local base = tonumber(MF:Setting("scanDelay")) or 0.6
  -- 每被丢弃一次，退避 0.2 秒，最多 2 秒
  return math.min(2.0, base + S.drops * 0.2)
end

local function sendNext()
  if #S.queue == 0 then return false end
  local id = table.remove(S.queue, 1)
  if S.scannedThisRun[id] then
    S.doneCount = S.doneCount + 1
    return true
  end
  S.scannedThisRun[id] = true

  local ok, key = pcall(C_AuctionHouse.MakeItemKey, id)
  if not ok or not key then
    S.doneCount = S.doneCount + 1
    return true
  end
  local sent = pcall(C_AuctionHouse.SendSearchQuery, key, SORTS, false)
  if not sent then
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

-- 阶段 2：收集"在售箱子"用得到的材料
local function buildMaterialQueue()
  local need = {}
  local usedSet = {}
  local cratesWithStock = 0
  for crateID, crate in pairs(MF.Data.crates) do
    local entry = MF.Prices.cache[crateID]
    if entry and entry.qty and entry.qty > 0 then
      cratesWithStock = cratesWithStock + 1
      for _, option in ipairs(crate.options) do
        need[option[2]] = true
        usedSet[option[2]] = true
      end
    end
  end
  local queue = {}
  for id in pairs(need) do
    if not isFresh(id) then
      queue[#queue + 1] = id
    end
  end
  table.sort(queue)
  return queue, cratesWithStock
end

local function startPhase(phase, queue)
  S.phase = phase
  S.queue = queue or {}
  S.currentID = nil
  S.scannedThisRun = {}
  S.totalCount = S.doneCount + #S.queue
  -- 直接命中缓存的记入完成数
  progress()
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
    Scanner:Advance()
    return
  end

  if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady then
    local ok, ready = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
    if ok and not ready then return end
  end
  if S.lastSentAt ~= 0 and GetTime() - S.lastSentAt < currentDelay() then
    return
  end

  if sendNext() then
    progress()
  end
end

frame:SetScript("OnEvent", function(self, event, itemRef)
  if not S.running then return end
  if event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
    S.drops = S.drops + 1
    MF:Debug("查询被限流丢弃，退避 " .. tostring(currentDelay()))
    return
  elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
    S.drops = 0
    return
  end
  if not S.currentID then return end
  local id = normalizeID(itemRef)
  if id ~= S.currentID then return end
  completeCurrent()
end)

frame:SetScript("OnUpdate", pump)
frame:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
frame:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
frame:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
frame:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")

function Scanner:IsAuctionHouseOpen()
  if not C_AuctionHouse then return false end
  if AuctionHouseFrame and AuctionHouseFrame.IsShown then
    local ok, shown = pcall(AuctionHouseFrame.IsShown, AuctionHouseFrame)
    if ok then return shown end
  end
  return false
end

-- opts 可省略：{ mode = "smart"|"full", force = true|false }
function Scanner:Start(opts)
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

  opts = opts or {}
  S.running = true
  S.mode = opts.mode or (MF:Setting("scanFull") and "full" or "smart")
  S.force = opts.force and true or false
  S.doneCount = 0
  S.totalCount = 0
  S.retry = {}
  S.drops = 0
  S.lastPrint = 0
  S.lastSentAt = 0
  S.onDone = opts.onDone

  local onlyUsable = MF:Setting("scanOnlyUsable") ~= false
  local crateQueue = {}
  for id, crate in pairs(MF.Data.crates) do
    local include = (S.mode == "full") or (not onlyUsable) or MF:IsCrateUsable(crate)
    if include and not isFresh(id) then
      crateQueue[#crateQueue + 1] = id
    end
  end
  table.sort(crateQueue)

  MF.Prices:ScanBegin()
  frame:Show()

  -- 指定物品集合（例如“只扫当前选中箱子 + 它的所有可选材料”）
  if opts.ids and #opts.ids > 0 then
    S.custom = true
    local ids = {}
    for _, id in ipairs(opts.ids) do ids[#ids + 1] = id end
    MF:Print(("开始扫描指定对象：%d 件物品（仅与当前箱子相关）。"):format(#ids))
    startPhase(1, ids)
    return true
  end
  S.custom = false

  MF:Print(("开始扫描（%s模式，%s）：阶段1 扫 %d 个箱子。"):format(
    S.mode == "full" and "全量" or "智能（仅当前等级可用箱子）",
    S.force and "强制刷新" or "跳过缓存",
    #crateQueue))
  startPhase(1, crateQueue)
  if #crateQueue == 0 then
    Scanner:Advance()
  end
  return true
end

-- 每阶段结束调用
function Scanner:Advance()
  if not S.running then return end
  if S.custom then
    Scanner:Finish()
    return
  end

  if S.phase == 1 and S.mode == "smart" then
    local queue, cratesWithStock = buildMaterialQueue()
    if #queue == 0 and cratesWithStock == 0 then
      Scanner:Finish(nil, "拍卖行没有在售的可用箱子，无需扫描材料。")
      return
    end
    MF:Print(("阶段1完成：%d 种箱子在售；阶段2 扫 %d 种材料。"):format(cratesWithStock, #queue))
    S.totalCount = S.doneCount + #queue
    startPhase(2, queue)
    return
  elseif S.phase == 1 and S.mode == "full" then
    local queue = {}
    for id in pairs(MF.Data.materials) do
      if not isFresh(id) then queue[#queue + 1] = id end
    end
    table.sort(queue)
    MF:Print(("阶段1完成；阶段2 扫 %d 种材料。"):format(#queue))
    S.totalCount = S.doneCount + #queue
    startPhase(2, queue)
    return
  end

  Scanner:Finish()
end

function Scanner:ScanAll(opts)
  return self:Start(opts)
end

function Scanner:Finish(stopReason, extraMessage)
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
  if extraMessage then MF:Print(extraMessage) end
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
