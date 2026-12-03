# -*- coding: utf-8 -*-
"""离线测试：持有量读取（青睐货币 + 背包/银行板条箱隔离）。

关键约束：银行里的板条箱不算持有，必须单独统计并提示。
"""
import os
import sys

from lupa.lua51 import LuaRuntime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

PRELUDE = r"""
function CreateFrame()
  local f = { __scripts = {}, __events = {} }
  function f:SetScript(e, fn) self.__scripts[e] = fn end
  function f:RegisterEvent(e) self.__events[e] = true end
  function f:Show() end
  function f:Hide() end
  function f:IsShown() return false end
  return f
end
DEFAULT_CHAT_FRAME = { AddMessage = function() end }
time = os.time
function GetTime() return os.clock() end
function UnitLevel() return 28 end
function GetItemInfo() return nil end
ITEM_QUALITY_COLORS = {}
C_Item = {
  GetItemNameByID = function() return nil end,
  GetItemIconByID = function() return 0 end,
  GetItemInfo = function() return nil end,
  GetItemCount = function() return 0 end,
}

-- 背包/银行数量：__bags[id], __bank[id]
__bags, __bank = {}, {}
C_Item.GetItemCount = function(id, includeBank)
  local bags = __bags[id] or 0
  if includeBank then return bags + (__bank[id] or 0) end
  return bags
end

__currencies = {
  { currencyID = 1, name = "金币", quantity = 0 },
  { currencyID = 3008, name = "商人的青睐", quantity = 140 },
}
C_CurrencyInfo = {
  GetCurrencyListSize = function() return #__currencies end,
  GetCurrencyListInfo = function(i) return __currencies[i] end,
  GetCurrencyInfo = function(id)
    for _, c in ipairs(__currencies) do
      if c.currencyID == id then return { name = c.name, quantity = c.quantity, currencyID = id } end
    end
    return nil
  end,
}
"""

FILES = ["Core.lua", "Data.lua", "Util.lua"]

TEST = r"""
function(addon)
  local MF = addon
  MerchantFavorDB = nil
  MF:InitDB()

  local CRATE_A, CRATE_B = 248682, 248683
  __bags[CRATE_A] = 3
  __bank[CRATE_A] = 2
  __bags[CRATE_B] = 0
  __bank[CRATE_B] = 5

  local h = MF:RefreshHoldings()

  -- 青睐货币：按名称自动识别「商人的青睐」
  assert(h.favorCurrencyID == 3008, "currency id not detected: " .. tostring(h.favorCurrencyID))
  assert(h.favor == 140, "favor amount wrong: " .. tostring(h.favor))
  assert(h.favorName == "商人的青睐", "currency name wrong: " .. tostring(h.favorName))
  assert(MF:Setting("favorCurrencyID") == 3008, "detected id should be cached")

  -- 只算背包
  assert(h.bagTotal == 3, "bagTotal should be 3 (bags only), got " .. tostring(h.bagTotal))
  assert(h.bankTotal == 7, "bankTotal should be 7, got " .. tostring(h.bankTotal))
  assert(h.crates[CRATE_A].bags == 3 and h.crates[CRATE_A].bank == 2, "crate A split wrong")
  assert(h.crates[CRATE_B].bags == 0 and h.crates[CRATE_B].bank == 5, "crate B split wrong")

  -- 关掉货币列表也能不崩：保留已缓存 ID 但取不到信息时 favor=0
  local saved = C_CurrencyInfo
  C_CurrencyInfo = nil
  local h2 = MF:RefreshHoldings()
  assert(h2.bagTotal == 3, "crates must still be read without currency API")
  assert(type(h2.favor) == "number", "favor must stay numeric")
  C_CurrencyInfo = saved

  -- 恢复到有 API 的状态
  MF:RefreshHoldings()
  return ("PASS  favor=%d(%s)  bagCrates=%d  bankCrates=%d"):format(
    h.favor, h.favorName, h.bagTotal, h.bankTotal)
end
"""


def main():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(PRELUDE)

    addon = lua.table()
    for name in FILES:
        code = open(os.path.join(ROOT, name), encoding="utf-8").read()
        fn = lua.eval("loadstring")(code, name)
        if fn is None:
            print("compile failed:", name)
            return 1
        fn("MerchantFavor", addon)

    print(lua.eval(TEST)(addon))
    return 0


if __name__ == "__main__":
    sys.exit(main())
