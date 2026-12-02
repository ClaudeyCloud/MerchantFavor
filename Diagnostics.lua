-- Diagnostics.lua: 环境探测，用于确认 Forever 客户端可用的 API。
-- 结果写入 SavedVariables: MerchantFavorDiag，可离线读取。

local addonName, MF = ...

local Diagnostics = {}
MF.Diagnostics = Diagnostics

local function exist(path, value)
  if value == nil then return false end
  return true
end

local function typeOf(t)
  return type(t)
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

function Diagnostics.Collect()
  local d = {}
  local buildVersion, build, buildDate, toc = GetBuildInfo()
  d.time = date and date("%Y-%m-%d %H:%M:%S") or tostring(time())
  d.build = { version = buildVersion, build = build, date = buildDate, toc = toc }

  d.project = {
    WOW_PROJECT_ID = WOW_PROJECT_ID,
    WOW_PROJECT_MAINLINE = WOW_PROJECT_MAINLINE,
    WOW_PROJECT_CAMELOT = _G.WOW_PROJECT_CAMELOT,
    WOW_PROJECT_CLASSIC = WOW_PROJECT_CLASSIC,
    WOW_PROJECT_CATACLYSM_CLASSIC = _G.WOW_PROJECT_CATACLYSM_CLASSIC,
  }

  d.player = {
    name = UnitName("player"),
    realm = GetRealmName and GetRealmName() or "",
    class = select(2, UnitClass("player")),
    level = UnitLevel("player"),
    faction = UnitFactionGroup("player"),
    locale = GetLocale(),
    money = GetMoney(),
  }

  d.globals = {}
  for _, name in ipairs({
    "C_AuctionHouse", "C_Item", "C_Container", "C_Timer", "C_AddOns",
    "AuctionHouseFrame", "Item", "ItemLocation", "GetItemInfo", "GetItemCount",
    "GetMoneyString", "UIPanelScrollFrameTemplate", "BackdropTemplate",
    "WOW_PROJECT_CAMELOT", "C_AuctionHouse_IsLegacyAH",
  }) do
    d.globals[name] = type(_G[name])
  end

  d.auctionHouse = {
    exists = C_AuctionHouse ~= nil,
    functions = dumpKeys(C_AuctionHouse, "function"),
    enums = {
      hasSortOrder = Enum and Enum.AuctionHouseSortOrder ~= nil,
      hasAuctionHouseSortOrder = Enum and Enum.AuctionHouseSortOrder ~= nil,
      hasCommoditySortOrder = Enum and Enum.CommoditySortOrder ~= nil,
    },
    throttledReady = (C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady)
      and C_AuctionHouse.IsThrottledMessageSystemReady() or nil,
    ahFrameShown = AuctionHouseFrame ~= nil and AuctionHouseFrame:IsShown(),
    legacy = {
      QueryAuctionItems = type(QueryAuctionItems),
      GetAuctionItemInfo = type(GetAuctionItemInfo),
      GetNumAuctionItems = type(GetNumAuctionItems),
      CanSendAuctionQuery = type(CanSendAuctionQuery),
    },
    keyAPIs = {},
  }
  for _, fn in ipairs({
    "SendSearchQuery", "SendBrowseQuery", "SendSellSearchQuery", "MakeItemKey",
    "GetItemKeyInfo", "GetNumItemSearchResults", "GetItemSearchResultInfo",
    "GetNumCommoditySearchResults", "GetCommoditySearchResultInfo",
    "GetCommoditySearchResultsQuantity", "HasSearchResults", "HasFullItemSearchResults",
    "HasFullCommoditySearchResults", "StartCommoditiesPurchase",
    "ConfirmCommoditiesPurchase", "CancelCommoditiesPurchase", "PlaceBid",
    "IsThrottledMessageSystemReady", "ReplicateItems", "GetNumSearchResults",
  }) do
    d.auctionHouse.keyAPIs[fn] = C_AuctionHouse and type(C_AuctionHouse[fn]) or "nil"
  end

  d.auctionator = {
    exists = Auctionator ~= nil,
    version = Auctionator and (Auctionator.VERSION or (Auctionator.Constants and Auctionator.Constants.VERSION)) or nil,
    api = Auctionator ~= nil,
    apiV1 = {},
    moduleKeys = Auctionator and dumpKeys(Auctionator) or {},
  }
  if Auctionator and Auctionator.API and Auctionator.API.v1 then
    for k, v in pairs(Auctionator.API.v1) do
      d.auctionator.apiV1[k] = type(v)
    end
  end

  d.items = {}
  for _, id in ipairs({ 2447, 2589, 2770, 248682, 248683, 248684, 248702, 248703, 248704, 248713 }) do
    local name, link, quality, itemLevel, reqLevel, classID, subclassID, maxStack, equipLoc, icon = GetItemInfo(id)
    local ok, ci = pcall(function()
      return C_Item and C_Item.GetItemInfo and C_Item.GetItemInfo(id) or nil
    end)
    if not ok then ci = nil end
    d.items[tostring(id)] = {
      name = name, link = link and "ok" or nil, quality = quality,
      itemLevel = itemLevel, reqLevel = reqLevel, classID = classID, maxStack = maxStack,
      icon = icon and "ok" or nil,
      cItem = ci and { name = ci.name, quality = ci.quality, itemID = ci.itemID } or nil,
    }
  end

  d.addons = {}
  if C_AddOns and C_AddOns.GetNumAddOns then
    for i = 1, C_AddOns.GetNumAddOns() do
      local aname = C_AddOns.GetAddOnName(i)
      if aname then d.addons[#d.addons + 1] = aname end
    end
  end

  d.settings = MF.db and MF.db.settings or nil
  return d
end

local function flatten(prefix, value, out)
  if type(value) == "table" then
    if out[prefix] then out[prefix] = nil end
    for k, v in pairs(value) do
      flatten(prefix .. "." .. tostring(k), v, out)
    end
  else
    out[prefix] = tostring(value)
  end
end

function Diagnostics.PrintReport(d)
  d = d or Diagnostics.Collect()
  local lines = {}
  local function add(s) lines[#lines + 1] = s end

  add("=== 商人青睐助手 诊断 ===")
  add(("客户端: %s.%s (%s) toc=%s"):format(
    tostring(d.build.version), tostring(d.build.build), tostring(d.build.date), tostring(d.build.toc)))
  add(("项目ID: %s  camelot=%s mainline=%s"):format(
    tostring(d.project.WOW_PROJECT_ID), tostring(d.project.WOW_PROJECT_CAMELOT),
    tostring(d.project.WOW_PROJECT_MAINLINE)))
  add(("角色: %s lv%s %s %s %s"):format(
    tostring(d.player.name), tostring(d.player.level), tostring(d.player.class),
    tostring(d.player.faction), tostring(d.player.locale)))
  add(("C_AuctionHouse: %s  (函数 %d 个)"):format(
    tostring(d.auctionHouse.exists), #(d.auctionHouse.functions or {})))
  for fn, t in pairs(d.auctionHouse.keyAPIs) do
    add(("  AH.%s = %s"):format(fn, tostring(t)))
  end
  add(("旧版 AH API: QueryAuctionItems=%s GetAuctionItemInfo=%s"):format(
    tostring(d.auctionHouse.legacy.QueryAuctionItems), tostring(d.auctionHouse.legacy.GetAuctionItemInfo)))
  add(("Auctionator: %s  version=%s"):format(
    tostring(d.auctionator.exists), tostring(d.auctionator.version)))
  local apiNames = {}
  for k in pairs(d.auctionator.apiV1) do apiNames[#apiNames + 1] = k end
  table.sort(apiNames)
  add("Auctionator.API.v1: " .. table.concat(apiNames, ", "))
  for _, id in ipairs({ 2447, 2589, 2770, 248682, 248702 }) do
    local it = d.items[tostring(id)]
    add(("物品 %d: name=%s quality=%s"):format(id, tostring(it and it.name), tostring(it and it.quality)))
  end
  add(("已加载插件: %d"):format(#(d.addons or {})))
  add("完整数据已写入 MerchantFavorDiag（SavedVariables），/reload 后可从 WTF 目录读取。")

  MF:Print("诊断完成：")
  for _, line in ipairs(lines) do
    DEFAULT_CHAT_FRAME:AddMessage("|cff888888" .. line .. "|r")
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
