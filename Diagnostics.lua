-- Diagnostics.lua: 环境探测，用于确认 Forever 客户端可用的 API。
-- 设计原则：任何 API 缺失都不能让诊断本身报错；结果写入 MerchantFavorDiag。

local addonName, MF = ...

local Diagnostics = {}
MF.Diagnostics = Diagnostics

local function typeOfGlobal(name)
  local v = _G[name]
  if v == nil then return "nil" end
  return type(v)
end

local function dumpKeys(tbl, filterType)
  local out = {}
  if type(tbl) ~= "table" then return out end
  for k, v in pairs(tbl) do
    if type(k) == "string" and (not filterType or type(v) == filterType) then
      out[#out + 1] = k
    end
  end
  table.sort(out)
  return out
end

local function safe(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a = pcall(fn, ...)
  if ok then return a end
  return nil
end

function Diagnostics.Collect()
  local d = {}
  local buildVersion, build, buildDate, toc = GetBuildInfo()
  d.time = time()
  d.client = {
    version = buildVersion, build = build, date = buildDate, toc = toc,
    locale = GetLocale and GetLocale() or "?",
    projectID = WOW_PROJECT_ID,
    projectCamelot = _G.WOW_PROJECT_CAMELOT,
    projectMainline = _G.WOW_PROJECT_MAINLINE,
    projectClassic = _G.WOW_PROJECT_CLASSIC,
  }

  d.player = {
    name = UnitName("player"),
    realm = safe(GetRealmName) or "",
    class = select(2, UnitClass("player")),
    level = UnitLevel("player"),
    faction = UnitFactionGroup("player"),
    money = safe(GetMoney),
  }

  -- 关键全局函数是否存在（本客户端移除了不少老 API）
  d.globals = {}
  for _, name in ipairs({
    "GetItemInfo", "GetItemCount", "GetItemQuality", "GetItemLink", "GetItemIcon",
    "GetMoneyString", "GetMoney", "GetBuildInfo", "GetLocale",
    "C_AuctionHouse", "C_Item", "C_Container", "C_Timer", "C_AddOns",
    "AuctionHouseFrame", "Item", "ItemLocation", "ItemUtil",
    "UIPanelScrollFrameTemplate", "BackdropTemplate", "UIPanelButtonTemplate",
    "InputBoxTemplate", "UICheckBoxTemplate",
    "WOW_PROJECT_CAMELOT",
  }) do
    d.globals[name] = typeOfGlobal(name)
  end

  d.auctionHouse = { exists = C_AuctionHouse ~= nil, legacy = {}, keyAPIs = {} }
  if type(C_AuctionHouse) == "table" then
    d.auctionHouse.functions = dumpKeys(C_AuctionHouse, "function")
    d.auctionHouse.throttledReady = safe(C_AuctionHouse.IsThrottledMessageSystemReady)
    d.auctionHouse.ahFrameShown = (AuctionHouseFrame and AuctionHouseFrame.IsShown)
      and safe(AuctionHouseFrame.IsShown, AuctionHouseFrame) or nil
  end
  for _, fn in ipairs({
    "SendSearchQuery", "MakeItemKey", "GetItemKeyInfo",
    "GetNumItemSearchResults", "GetItemSearchResultInfo",
    "GetNumCommoditySearchResults", "GetCommoditySearchResultInfo",
    "GetCommoditySearchResultsQuantity", "HasSearchResults",
    "HasFullItemSearchResults", "HasFullCommoditySearchResults",
    "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase",
    "CancelCommoditiesPurchase", "PlaceBid",
    "IsThrottledMessageSystemReady", "ReplicateItems",
    "GetItemCommodityStatus", "SendBrowseQuery",
  }) do
    d.auctionHouse.keyAPIs[fn] = type(C_AuctionHouse and C_AuctionHouse[fn]) or "nil"
  end
  for _, fn in ipairs({
    "QueryAuctionItems", "GetAuctionItemInfo", "GetNumAuctionItems", "CanSendAuctionQuery",
  }) do
    d.auctionHouse.legacy[fn] = typeOfGlobal(fn)
  end

  -- C_Item 可用方法全表（本客户端物品 API 的真相）
  d.itemAPIs = {}
  if type(C_Item) == "table" then
    d.itemAPIs.functions = dumpKeys(C_Item, "function")
    for _, fn in ipairs({
      "GetItemNameByID", "GetItemLinkByID", "GetItemIconByID",
      "GetItemQualityByID", "GetItemMaxStackSizeByID", "GetItemInfo",
      "GetItemCount", "DoesItemExistByID", "GetItemInfoInstant",
    }) do
      d.itemAPIs[fn] = type(C_Item[fn])
    end
  end

  d.auctionator = { exists = Auctionator ~= nil, version = nil, apiV1 = {} }
  if Auctionator then
    d.auctionator.version = Auctionator.VERSION
      or (Auctionator.Constants and Auctionator.Constants.VERSION)
      or "unknown"
    d.auctionator.moduleKeys = dumpKeys(Auctionator)
    if Auctionator.API and Auctionator.API.v1 then
      for k, v in pairs(Auctionator.API.v1) do
        d.auctionator.apiV1[k] = type(v)
      end
    end
  end

  -- 物品探测：分别记录每个 API 的返回
  d.items = {}
  for _, id in ipairs({ 2447, 2589, 2770, 248682, 248683, 248684, 248702, 248703, 248704, 248713 }) do
    local rec = {
      nameByID = safe(C_Item and C_Item.GetItemNameByID, id),
      linkByID = safe(C_Item and C_Item.GetItemLinkByID, id),
      qualityByID = safe(C_Item and C_Item.GetItemQualityByID, id),
      iconByID = safe(C_Item and C_Item.GetItemIconByID, id),
      exists = safe(C_Item and C_Item.DoesItemExistByID, id),
      utilName = MF.Util and MF.Util.ItemName(id),
      utilQuality = MF.Util and MF.Util.ItemQuality(id),
    }
    local info = safe(C_Item and C_Item.GetItemInfo, id)
    if type(info) == "table" then
      rec.getInfo = { name = info.name, quality = info.quality, itemID = info.itemID }
    else
      rec.getInfo = type(info)
    end
    d.items[tostring(id)] = rec
  end

  d.addons = {}
  if C_AddOns and C_AddOns.GetNumAddOns and C_AddOns.GetAddOnName then
    for i = 1, C_AddOns.GetNumAddOns() do
      local aname = safe(C_AddOns.GetAddOnName, i)
      if aname then d.addons[#d.addons + 1] = aname end
    end
  end

  d.settings = MF.db and MF.db.settings or nil

  -- 持有量：青睐货币 + 背包/银行板条箱
  d.holdings = nil
  if MF.RefreshHoldings then
    local h = MF:RefreshHoldings()
    d.holdings = {
      favor = h.favor, favorName = h.favorName, currencyID = h.favorCurrencyID,
      bagTotal = h.bagTotal, bankTotal = h.bankTotal, ready = h.ready,
    }
    d.crateHoldings = {}
    for id, c in pairs(h.crates or {}) do
      d.crateHoldings[tostring(id)] = { bags = c.bags, bank = c.bank }
    end
  end
  -- 货币清单（用于确认青睐货币 ID）
  d.currencies = {}
  if MF.Util and MF.Util.CurrencyList then
    local list = MF.Util.CurrencyList()
    d.currencyCount = #list
    for i, c in ipairs(list) do
      if i <= 40 then
        d.currencies[#d.currencies + 1] = { id = c.id, name = c.name, qty = c.quantity }
      end
    end
  end

  d.prices = {}
  if MF.Prices and MF.Prices.cache then
    local n = 0
    for id, e in pairs(MF.Prices.cache) do
      n = n + 1
      if n <= 5 then d.prices[tostring(id)] = e end
    end
    d.priceCount = n
  end
  return d
end

function Diagnostics.PrintReport(d)
  d = d or Diagnostics.Collect()
  local function line(s) MF:Print(s) end

  line("=== 商人青睐助手 诊断 ===")
  line(("客户端 %s.%s (%s) toc=%s  项目ID=%s camelot=%s"):format(
    tostring(d.client.version), tostring(d.client.build), tostring(d.client.date),
    tostring(d.client.toc), tostring(d.client.projectID), tostring(d.client.projectCamelot)))
  line(("角色 %s lv%s %s %s %s"):format(
    tostring(d.player.name), tostring(d.player.level), tostring(d.player.class),
    tostring(d.player.faction), tostring(d.client.locale)))
  line(("C_AuctionHouse: %s  函数=%s"):format(
    tostring(d.auctionHouse.exists),
    tostring(d.auctionHouse.functions and #d.auctionHouse.functions or 0)))
  for fn, t in pairs(d.auctionHouse.keyAPIs) do
    if t == "function" then
      line(("  AH.%s = function"):format(fn))
    end
  end
  line(("旧 AH API: QueryAuctionItems=%s GetAuctionItemInfo=%s"):format(
    tostring(d.auctionHouse.legacy.QueryAuctionItems),
    tostring(d.auctionHouse.legacy.GetAuctionItemInfo)))
  line(("GetItemInfo=%s  GetMoneyString=%s  C_Item=%s"):format(
    tostring(d.globals.GetItemInfo), tostring(d.globals.GetMoneyString),
    tostring(d.globals.C_Item)))
  line(("Auctionator: %s  version=%s"):format(
    tostring(d.auctionator.exists), tostring(d.auctionator.version)))
  local apiNames = {}
  for k in pairs(d.auctionator.apiV1) do apiNames[#apiNames + 1] = k end
  table.sort(apiNames)
  line("Auctionator.API.v1: " .. table.concat(apiNames, ", "))
  for _, id in ipairs({ 2447, 248682 }) do
    local rec = d.items[tostring(id)]
    if rec then
      line(("物品 %d: name=%s q=%s util=%s"):format(
        id, tostring(rec.nameByID), tostring(rec.qualityByID), tostring(rec.utilName)))
    end
  end
  line("完整数据已写入 MerchantFavorDiag，/reload 后可从 WTF 读取。")
  if d.holdings then
    line(("持有：青睐 %s（%s / id=%s）；背包板条箱 %s，银行 %s"):format(
      tostring(d.holdings.favor), tostring(d.holdings.favorName), tostring(d.holdings.currencyID),
      tostring(d.holdings.bagTotal), tostring(d.holdings.bankTotal)))
  end
end

function Diagnostics.Save()
  local d = Diagnostics.Collect()
  MerchantFavorDiag = d
  return d
end

function Diagnostics.Run()
  local d = Diagnostics.Save()
  Diagnostics.PrintReport(d)
  return d
end
