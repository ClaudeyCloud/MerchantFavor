-- Util.lua: 通用小工具（物品信息、金钱格式化、背包统计等）。

local addonName, MF = ...

local Util = {}
MF.Util = Util

local function safeCall(fn, ...)
  local ok, a, b, c = pcall(fn, ...)
  if ok then return a, b, c end
  return nil
end

function Util.ItemName(itemID)
  local name = safeCall(C_Item and C_Item.GetItemNameByID, itemID)
  if name then return name end
  local dbName = MF.Data and MF.Data.materials[itemID]
  if dbName then return dbName.name end
  return ("item:%d"):format(itemID)
end

function Util.ItemIcon(itemID)
  local icon = safeCall(C_Item and C_Item.GetItemIconByID, itemID)
  if icon then return icon end
  return 134400 -- INV_Misc_QuestionMark
end

function Util.ItemLink(itemID)
  local link = safeCall(C_Item and C_Item.GetItemLinkByID, itemID)
  if link then return link end
  local _, l = GetItemInfo(itemID)
  if l then return l end
  return ("item:%d::::::::"):format(itemID)
end

function Util.ItemQuality(itemID)
  local info = safeCall(C_Item and C_Item.GetItemInfo, itemID)
  if type(info) == "table" and info.quality then return info.quality end
  local q = select(3, GetItemInfo(itemID))
  if type(q) == "number" then return q end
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
  local ok, str = pcall(GetMoneyString, copper, true)
  if ok and str then return str end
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

-- 背包（含银行以外的默认背包）中该物品数量
function Util.BagCount(itemID)
  local count = safeCall(C_Item and C_Item.GetItemCount, itemID, false, true, false)
  if type(count) == "number" then return count end
  local n = select(1, GetItemCount(itemID))
  return tonumber(n) or 0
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
