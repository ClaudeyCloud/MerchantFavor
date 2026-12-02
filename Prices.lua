-- Prices.lua: 价格来源层。
-- 两条来源：
--   1) 本插件实时扫描（C_AuctionHouse），保存在 MerchantFavorDB.prices
--   2) Auctionator 价格库（Auctionator.API.v1）
-- 对外统一返回：每单位价格（铜币）。

local addonName, MF = ...

local Prices = {}
MF.Prices = Prices

-- cache[itemID] = { unit = 单价铜币, qty = 可购数量, ts = 扫描时间, src = "scan" }
function Prices:Init()
  self.cache = MF.db and MF.db.prices or {}
  self.lastAuctionatorCall = 0
  self:RegisterAuctionatorHook()
end

function Prices:HasAuctionator()
  return type(Auctionator) == "table"
    and type(Auctionator.API) == "table"
    and type(Auctionator.API.v1) == "table"
    and type(Auctionator.API.v1.GetAuctionPriceByItemID) == "function"
end

function Prices:RegisterAuctionatorHook()
  if self._hooked or not self:HasAuctionator() then return end
  local ok = pcall(function()
    Auctionator.API.v1.RegisterForDBUpdate(MF.CALLER, function()
      self.auctionatorDirty = true
      if MF.UI and MF.UI.Refresh then MF.UI:Refresh() end
    end)
  end)
  self._hooked = ok
end

function Prices:Set(itemID, unit, qty, src, minUnit, depth)
  if not itemID or not unit or unit <= 0 then return end
  local entry = {
    unit = math.floor(unit + 0.5),
    minUnit = minUnit and math.floor(minUnit + 0.5) or nil,
    depth = tonumber(depth) or 0,
    qty = qty or 0,
    ts = time(),
    src = src or "scan",
  }
  self.cache[itemID] = entry
  MF.db.prices[itemID] = entry
  MF.db.lastScan = time()
  return entry
end

function Prices:SetFromResults(itemID, unit, qty, minUnit, depth)
  return self:Set(itemID, unit, qty, "scan", minUnit, depth)
end

-- Auctionator 价格（单位：铜币/个）
function Prices:FromAuctionator(itemID)
  if not self:HasAuctionator() then return nil end
  local ok, price = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, MF.CALLER, itemID)
  if ok and type(price) == "number" and price > 0 then
    return math.floor(price + 0.5)
  end
  return nil
end

-- 返回：单价, 条目（含 src/ts/qty）
function Prices:Get(itemID)
  local scan = self.cache[itemID]
  local auctionator = self:FromAuctionator(itemID)

  local prefer = MF:Setting("priceSource")
  if prefer == "auctionator" and auctionator then
    return auctionator, { unit = auctionator, src = "auctionator", ts = 0, qty = 0 }
  end
  if scan and scan.unit then
    -- 扫描价优先；但如果 Auctionator 明显更便宜（>20%），仍然标注
    return scan.unit, scan
  end
  if auctionator then
    return auctionator, { unit = auctionator, src = "auctionator", ts = 0, qty = 0 }
  end
  return nil, nil
end

function Prices:GetQty(itemID)
  local e = self.cache[itemID]
  return e and e.qty or 0
end

-- 最低价（可能含 1 件钓鱼挂单），仅用于展示/诊断
function Prices:GetMin(itemID)
  local e = self.cache[itemID]
  return e and e.minUnit or nil
end

function Prices:Age(itemID)
  local e = self.cache[itemID]
  if not e or not e.ts then return nil end
  return time() - e.ts
end

function Prices:LastScanAge()
  local ts = MF.db and MF.db.lastScan or 0
  if ts == 0 then return nil end
  return time() - ts
end

-- 供扫描器使用：只更新 scan 缓存，不覆盖 Auctionator
function Prices:ScanBegin()
  self.scanStarted = time()
  self.scanned = 0
end

function Prices:ScanEnd()
  if self.scanStarted then
    MF.db.lastScan = self.scanStarted
    self.scanStarted = nil
  end
end
