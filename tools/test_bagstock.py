# -*- coding: utf-8 -*-
"""离线测试：背包抵扣（板条箱 / 材料）对排行、方案、采购清单的影响。"""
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
function UnitLevel() return 60 end
function UnitName() return "Tester" end
function GetItemInfo() return nil end
function GetItemCount() return 0 end
ITEM_QUALITY_COLORS = {}
C_Item = {
  GetItemNameByID = function(id) return "item" .. tostring(id) end,
  GetItemIconByID = function() return 0 end,
  GetItemInfo = function() return nil end,
  GetItemCount = function() return 0 end,
}
C_Timer = { After = function() end }
Enum = { AuctionHouseSortOrder = { Price = 0 } }
"""

FILES = ["Core.lua", "Data.lua", "Util.lua", "Prices.lua", "Engine.lua", "Purchase.lua"]

TEST = r"""
function(addon)
  local MF = addon
  MerchantFavorDB = nil
  MF:InitDB()
  MF:SetSetting("onlyUsable", true)
  MF:SetSetting("priceSource", "scan")
  MF.Prices:Init()

  -- 248703 初级锭：favor 10，最优 = 20×2840 @5c + 箱子 50c = 150c
  MF.Prices:Set(248703, 50, 20, "scan")
  MF.Prices:Set(2840, 5, 1000, "scan")
  MF.Prices:Set(2841, 500, 100, "scan")
  MF.Prices:Set(3576, 0, 0, "scan")   -- 无效价，忽略

  local function findItem(list, id)
    for _, it in ipairs(list) do if it.id == id then return it end end
  end

  -- ===== 0. 不勾选：原行为 =====
  MF.Holdings = { crates = {}, materials = {}, bagTotal = 0, bankTotal = 0 }
  local plan0 = MF.Engine:BuildPlan({ targetFavor = 30 })
  assert(#plan0.entries == 1, "expected 1 entry")
  local e0 = plan0.entries[1]
  assert(e0.count == 3 and e0.buyCrates == 3 and e0.ownCrates == 0, "baseline entry wrong")
  assert(plan0.totalCost == 450, "baseline cost should be 450, got " .. tostring(plan0.totalCost))
  local items0 = MF.Purchase:PlanToItems(plan0)
  assert(#items0 == 2, "expected 2 purchase items, got " .. #items0)
  assert(findItem(items0, 2840).qty == 60, "baseline mat qty wrong")

  -- ===== 1. 用背包中的板条箱（2 个）=====
  MF.Holdings = { crates = { [248703] = { bags = 2, bank = 0, name = "crate" } },
                  materials = {}, bagTotal = 2, bankTotal = 0 }
  MF:SetSetting("useBagCrates", true)
  MF:SetSetting("useBagMaterials", false)
  MF.Engine:Recompute()
  local row = MF.Engine.rows[1]
  assert(row.crateID == 248703, "row should be 248703")
  -- 排行必须保持市场价口径，不受背包影响
  assert(row.total == 150, "ranking must stay market-based, got " .. tostring(row.total))
  assert(math.abs(row.gpf - 15) < 0.001, "ranking gpf should stay 15, got " .. tostring(row.gpf))
  -- 主界面方案（ignoreBag）金额也不变
  local preview = MF.Engine:BuildPlan({ targetFavor = 30, ignoreBag = true })
  assert(preview.totalCost == 450, "preview should be market price, got " .. tostring(preview.totalCost))
  assert((preview.ownCrates or 0) == 0, "preview must not consume bag crates")

  local plan1 = MF.Engine:BuildPlan({ targetFavor = 30 })
  local e1 = plan1.entries[1]
  assert(e1.count == 3 and e1.ownCrates == 2 and e1.buyCrates == 1, "bag-crate entry wrong")
  assert(plan1.totalCost == 350, "cost should be 350, got " .. tostring(plan1.totalCost))
  assert(plan1.marketCost == 450, "marketCost should be 450, got " .. tostring(plan1.marketCost))
  assert(plan1.ownCrates == 2, "plan.ownCrates should be 2")
  local items1 = MF.Purchase:PlanToItems(plan1)
  assert(findItem(items1, 248703).qty == 1, "should buy only 1 crate")
  assert(findItem(items1, 2840).qty == 60, "still need 60 mats")

  -- ===== 2. 只用背包材料（40 个 2840）=====
  MF.Holdings = { crates = {}, materials = { [2840] = 40 }, bagTotal = 0, bankTotal = 0 }
  MF:SetSetting("useBagCrates", false)
  MF:SetSetting("useBagMaterials", true)
  MF.Engine:Recompute()
  local plan2 = MF.Engine:BuildPlan({ targetFavor = 30 })
  assert(plan2.totalCost == 250, "cost should be 250, got " .. tostring(plan2.totalCost))
  assert(plan2.bagMatUsed == 40, "bagMatUsed should be 40")
  local items2 = MF.Purchase:PlanToItems(plan2)
  assert(findItem(items2, 248703).qty == 3, "buy all 3 crates")
  assert(findItem(items2, 2840).qty == 20, "only 20 mats needed, got " ..
    tostring(findItem(items2, 2840).qty))

  -- ===== 3. 两者都开 =====
  MF.Holdings = { crates = { [248703] = { bags = 2, bank = 0, name = "crate" } },
                  materials = { [2840] = 40 }, bagTotal = 2, bankTotal = 0 }
  MF:SetSetting("useBagCrates", true)
  MF:SetSetting("useBagMaterials", true)
  MF.Engine:Recompute()
  local plan3 = MF.Engine:BuildPlan({ targetFavor = 30 })
  assert(plan3.totalCost == 150, "cost should be 150, got " .. tostring(plan3.totalCost))
  local items3 = MF.Purchase:PlanToItems(plan3)
  assert(findItem(items3, 248703).qty == 1, "1 crate to buy")
  assert(findItem(items3, 2840).qty == 20, "20 mats to buy")

  -- ===== 4. 关掉勾选后回到原价 =====
  MF:SetSetting("useBagCrates", false)
  MF:SetSetting("useBagMaterials", false)
  local plan4 = MF.Engine:BuildPlan({ targetFavor = 30 })
  assert(plan4.totalCost == 450, "back to 450, got " .. tostring(plan4.totalCost))

  return ("PASS  base=%d  bagCrate=%d  bagMat=%d  both=%d"):format(
    plan0.totalCost, plan1.totalCost, plan2.totalCost, plan3.totalCost)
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
