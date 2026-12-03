-- MerchantFavor (商人青睐助手)
-- 基于 Auctionator 的拍卖行价格数据与购物清单，计算"遭劫的板条箱"的每点青睐成本，
-- 找出最便宜的材料组合，并支持一键采购。
--
-- Core.lua: 命名空间、SavedVariables、设置、事件、通用工具。

local addonName, MF = ...

_G.MerchantFavor = MF

MF.NAME = addonName
MF.VERSION = "0.1.0"
MF.CALLER = "MerchantFavor"
MF.DEBUG = false

MF.L = {
  prefix = "|cff33ff99[商人青睐]|r ",
  loaded = "已加载 v%s。输入 |cffffff00/mf|r 打开界面，|cffffff00/mf diag|r 输出诊断。",
}

local DEFAULTS = {
  -- 价格来源优先级: "scan" = 本插件实时扫描, "auctionator" = Auctionator 价格库
  priceSource = "scan",
  -- 扫描
  scanDelay = 0.6,           -- 两次查询间隔（秒），服务端限 100 次/分钟
  scanCacheTTL = 300,        -- 价格缓存有效期（秒），此时间内不重复扫描
  scanOnlyUsable = true,     -- 智能扫描时只查当前等级可用的箱子
  scanFull = false,          -- 是否全量扫描（30 箱子 + 96 材料）
  scanTimeout = 5.0,         -- 单批结果等待超时（秒）
  scanDepthMaterials = 100,  -- 材料取价深度（件）：买够第 N 件时的边际单价；0=最低价
  scanDepthCrates = 10,      -- 板条箱取价深度（件）：默认 10（箱子常被低挂 1 件钓鱼）
  -- 计算
  onlyUsable = true,         -- 只显示当前角色等级可用的箱子
  useBagCrates = false,      -- 方案/采购使用背包里已有的板条箱（只买材料）
  useBagMaterials = false,   -- 方案/采购使用背包里已有的材料
  favorCurrencyID = 0,       -- 商人青睐货币 ID；0 = 按名称自动识别
  -- 采购
  targetFavor = 300,         -- 还需要多少青睐（不含已持有；合计目标 = 持有 + 本值）
  budget = 0,                -- 金币预算（铜币），0 = 不限
  priceTolerancePercent = 5, -- 一键购买允许的涨价幅度（%）；超出则暂停并两次确认
  shoppingListName = "商人青睐采购",
}

function MF:Print(msg)
  DEFAULT_CHAT_FRAME:AddMessage(self.L.prefix .. tostring(msg))
end

function MF:Debug(msg)
  if self.DEBUG then
    self:Print("|cff888888" .. tostring(msg) .. "|r")
  end
end

function MF:InitDB()
  MerchantFavorDB = MerchantFavorDB or {}
  local db = MerchantFavorDB
  db.settings = db.settings or {}
  for k, v in pairs(DEFAULTS) do
    if db.settings[k] == nil then
      db.settings[k] = v
    end
  end
  -- 兼容旧版单一 scanDepth
  if db.settings.scanDepth ~= nil then
    if db.settings.scanDepthMaterials == nil then
      db.settings.scanDepthMaterials = db.settings.scanDepth
    end
    db.settings.scanDepth = nil
  end
  db.prices = db.prices or {}
  db.priceMeta = db.priceMeta or {}
  db.favorOverride = db.favorOverride or {}
  db.lastScan = db.lastScan or 0
  self.db = db
end

function MF:Setting(key)
  return self.db and self.db.settings[key]
end

function MF:SetSetting(key, value)
  if self.db then
    self.db.settings[key] = value
  end
end

-- 青睐值：优先使用玩家校准值
function MF:GetFavor(crate)
  local override = self.db and self.db.favorOverride[crate.id]
  if override then
    return override, true
  end
  return crate.favor, false
end

function MF:SetFavorOverride(crateID, value)
  if not self.db then return end
  if value and value > 0 then
    self.db.favorOverride[crateID] = value
  else
    -- 传 0 或 nil 表示清除校准，恢复默认估算值
    self.db.favorOverride[crateID] = nil
  end
end

function MF:IsCrateUsable(crate)
  if not self:Setting("onlyUsable") then
    return true
  end
  local level = UnitLevel("player") or 0
  return level >= (crate.req or 0)
end

-- ===== 持有量（青睐货币 + 背包板条箱）=====
-- 只读缓存，供 UI/后续方案使用。银行里的板条箱不算持有，单独记出来提示用户。
local Holdings = {
  ready = false,
  favor = 0,             -- 当前青睐数量
  favorCurrencyID = 0,
  favorName = nil,
  crates = {},           -- crateID -> { bags, bank, name }
  materials = {},        -- matID -> 背包数量（用于「使用背包材料」）
  bagTotal = 0,          -- 背包里的板条箱总数
  bankTotal = 0,         -- 银行里的板条箱总数（不计入持有）
}
MF.Holdings = Holdings

function MF:GetHoldings()
  return Holdings
end

local function readFavorHolding()
  local id = tonumber(MF:Setting("favorCurrencyID")) or 0
  local info = id > 0 and MF.Util.CurrencyInfo(id) or nil
  if not info or not info.name then
    -- 自动识别：货币列表里找「青睐」/「favor」
    local foundID, foundName = MF.Util.FindCurrencyByKeyword("青睐")
    if not foundID then
      foundID, foundName = MF.Util.FindCurrencyByKeyword("favor")
    end
    if foundID then
      id = foundID
      MF:SetSetting("favorCurrencyID", id)
      info = MF.Util.CurrencyInfo(id) or { name = foundName, quantity = 0 }
    end
  end
  Holdings.favorCurrencyID = id or 0
  Holdings.favorName = info and info.name or nil
  Holdings.favor = tonumber(info and (info.quantity or info.amount)) or 0
end

local function readCrateHolding()
  Holdings.crates = {}
  Holdings.materials = {}
  local bagTotal, bankTotal = 0, 0
  for id, crate in pairs(MF.Data and MF.Data.crates or {}) do
    local bags = MF.Util.BagCount(id)
    local bank = MF.Util.BankCount(id)
    if bags > 0 or bank > 0 then
      Holdings.crates[id] = { bags = bags, bank = bank, name = crate.name }
      bagTotal = bagTotal + bags
      bankTotal = bankTotal + bank
    end
  end
  for id in pairs(MF.Data and MF.Data.materials or {}) do
    local bags = MF.Util.BagCount(id)
    if bags > 0 then Holdings.materials[id] = bags end
  end
  Holdings.bagTotal = bagTotal
  Holdings.bankTotal = bankTotal
end

-- 重新读取持有量；事件驱动（BAG_UPDATE_DELAYED / CURRENCY_DISPLAY_UPDATE）
function MF:RefreshHoldings()
  if not self.Util then return Holdings end
  Holdings.ready = true
  local ok, err = pcall(function()
    readFavorHolding()
    readCrateHolding()
  end)
  if not ok then
    self:Debug("RefreshHoldings failed: " .. tostring(err))
  end
  -- 留一份快照，方便离线看（tools 里可以读）
  if self.db then
    self.db.holdings = {
      favor = Holdings.favor,
      bagTotal = Holdings.bagTotal,
      bankTotal = Holdings.bankTotal,
      ts = (time and time()) or 0,
    }
  end
  if self.UI and self.UI.RefreshHoldings then
    self.UI:RefreshHoldings()
  end
  -- 背包变化会影响排行/方案（启用背包抵扣时），已建窗口就整体刷一次
  if self.UI and self.UI.IsCreated and self.UI:IsCreated() then
    self.UI:Refresh()
  end
  return Holdings
end

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("BAG_UPDATE_DELAYED")
eventFrame:RegisterEvent("CURRENCY_DISPLAY_UPDATE")
eventFrame:SetScript("OnEvent", function(self, event, arg1)
  if event == "ADDON_LOADED" and arg1 == addonName then
    MF:InitDB()
    MF.loaded = true
  elseif event == "PLAYER_LOGIN" then
    MF:Print(string.format(MF.L.loaded, MF.VERSION))
    if MF.Prices then MF.Prices:Init() end
    if MF.Confirm and MF.Confirm.Init then MF.Confirm:Init() end
    if MF.Engine then MF.Engine:Recompute() end
    MF:RefreshHoldings()
    if MF.Holdings and MF.Holdings.bankTotal > 0 then
      MF:Print(("|cffffaa00银行里有 %d 个板条箱，不算持有：交给商人前要先取到背包。|r"):format(
        MF.Holdings.bankTotal))
    end
  elseif event == "PLAYER_ENTERING_WORLD" or event == "BAG_UPDATE_DELAYED" then
    MF:RefreshHoldings()
  elseif event == "CURRENCY_DISPLAY_UPDATE" then
    MF:RefreshHoldings()
  end
end)
