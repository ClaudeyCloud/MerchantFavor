-- Util.lua: 通用小工具（物品信息、金钱格式化、背包统计等）。
-- 注意：Forever / 12.x 客户端已移除全局 GetItemInfo，物品信息统一走 C_Item，
-- 因此这里所有调用都做存在性判断 + pcall，缺失时回落到内置数据库。

local addonName, MF = ...

local Util = {}
MF.Util = Util

local function safeCall(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d = pcall(fn, ...)
  if ok then return a, b, c, d end
  return nil
end

-- 统一入口：返回 name, link, quality, maxStack（拿不到的字段为 nil）
function Util.ItemInfo(itemID)
  if not itemID then return nil end
  local name, link, quality, maxStack

  -- C_Item.GetItemNameByID / GetItemLinkByID 是 10.x+ 的稳定接口
  name = safeCall(C_Item and C_Item.GetItemNameByID, itemID)
  link = safeCall(C_Item and C_Item.GetItemLinkByID, itemID)
  quality = safeCall(C_Item and C_Item.GetItemQualityByID, itemID)
  maxStack = safeCall(C_Item and C_Item.GetItemMaxStackSizeByID, itemID)

  -- 兜底：C_Item.GetItemInfo（不同版本返回 table 或多元组）
  if not name then
    local info = safeCall(C_Item and C_Item.GetItemInfo, itemID)
    if type(info) == "table" then
      name = name or info.name
      link = link or info.itemLink
      quality = quality or info.quality
      maxStack = maxStack or info.maxStackSize
    end
  end
  -- 兜底：老的全局 GetItemInfo（本客户端可能不存在）
  if not name and type(GetItemInfo) == "function" then
    local ok, n, l, q, _, _, _, ms = pcall(GetItemInfo, itemID)
    if ok then
      name = name or n
      link = link or l
      quality = quality or q
      maxStack = maxStack or ms
    end
  end
  -- 兜底：内置数据库
  if not name then
    local m = MF.Data and MF.Data.materials[itemID]
    local c = MF.Data and MF.Data.crates[itemID]
    name = (m and m.name) or (c and c.name)
    quality = quality or (m and m.quality) or (c and c.quality)
  end
  return name, link, quality, maxStack
end

function Util.ItemName(itemID)
  local name = Util.ItemInfo(itemID)
  if name then return name end
  return ("item:%d"):format(itemID)
end

function Util.ItemIcon(itemID)
  local icon = safeCall(C_Item and C_Item.GetItemIconByID, itemID)
  if icon then return icon end
  return 134400 -- INV_Misc_QuestionMark
end

function Util.ItemLink(itemID)
  local _, link = Util.ItemInfo(itemID)
  if link then return link end
  return ("item:%d::::::::"):format(itemID)
end

function Util.ItemQuality(itemID)
  local _, _, quality = Util.ItemInfo(itemID)
  if type(quality) == "number" then return quality end
  local m = MF.Data and MF.Data.materials[itemID]
  return m and m.quality or 1
end

function Util.QualityColor(quality)
  local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality or 1]
  if c then return c.hex end
  return "|cffffffff"
end

-- 铜币 -> "1金 23银 45铜"；compact=true 时省略为 "1.23g"
function Util.Money(copper, compact)
  copper = math.floor(tonumber(copper) or 0)
  if compact then
    if math.abs(copper) >= 10000 then
      return ("%.2fg"):format(copper / 10000)
    elseif math.abs(copper) >= 100 then
      return ("%.1fs"):format(copper / 100)
    end
    return ("%dc"):format(copper)
  end
  if type(GetMoneyString) == "function" then
    local ok, str = pcall(GetMoneyString, copper, true)
    if ok and str then return str end
  end
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  return ("%d金 %d银 %d铜"):format(g, s, c)
end

function Util.Num(n)
  n = tonumber(n) or 0
  local s = tostring(math.floor(n))
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  out = out:gsub("^,", "")
  return out
end

function Util.Trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function Util.Round(n, digits)
  local mult = 10 ^ (digits or 0)
  return math.floor(n * mult + 0.5) / mult
end

-- 背包中该物品数量
function Util.BagCount(itemID)
  local count = safeCall(C_Item and C_Item.GetItemCount, itemID, false, true, false)
  if type(count) == "number" then return count end
  if type(GetItemCount) == "function" then
    local ok, n = pcall(GetItemCount, itemID)
    if ok then return tonumber(n) or 0 end
  end
  return 0
end

function Util.ListToSet(list)
  local set = {}
  for _, v in ipairs(list or {}) do set[v] = true end
  return set
end

-- 按 key 排序的数组
function Util.SortedKeys(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  return keys
end

function Util.Clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end
