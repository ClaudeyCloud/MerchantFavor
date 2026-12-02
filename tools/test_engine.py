# -*- coding: utf-8 -*-
"""Offline logic test for MerchantFavor using Lua 5.1 (lupa).

Loads the real addon files with WoW API stubs, feeds synthetic prices,
and asserts the ranking / planning maths.
"""
import os
import sys

from lupa.lua51 import LuaRuntime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

PRELUDE = r"""
_G.__loaded_frames = {}
function CreateFrame(kind, name, parent, template)
  local f = { kind = kind }
  function f:RegisterEvent() end
  function f:SetScript() end
  function f:Show() end
  function f:Hide() end
  function f:IsShown() return false end
  return f
end
DEFAULT_CHAT_FRAME = { AddMessage = function(self, msg) end }
function GetBuildInfo() return "1.60.1", "71139", "Dec 2 2026", 16001 end
function UnitLevel() return 60 end
function UnitName() return "Tester" end
function GetRealmName() return "TestRealm" end
function UnitClass() return "Warrior", "WARRIOR" end
function UnitFactionGroup() return "Horde" end
function GetLocale() return "zhCN" end
function GetMoney() return 1000000 end
function GetItemInfo() return nil end
function GetItemCount() return 0 end
function GetMoneyString(c) return tostring(c) .. "c" end
ITEM_QUALITY_COLORS = {}
C_Item = {
  GetItemNameByID = function(id) return "item" .. tostring(id) end,
  GetItemIconByID = function() return 0 end,
  GetItemInfo = function() return nil end,
  GetItemCount = function() return 0 end,
}
time = os.time
date = os.date
GetTime = os.clock
C_Timer = { After = function() end }
Enum = { AuctionHouseSortOrder = { Price = 0 } }
"""

FILES = ["Core.lua", "Data.lua", "Util.lua", "Prices.lua", "Engine.lua"]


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

    result = lua.eval(
        r"""
        function(addon)
          local MF = addon
          MerchantFavorDB = nil
          MF:InitDB()
          MF:SetSetting("onlyUsable", true)
          MF:SetSetting("priceSource", "scan")
          MF.Prices:Init()

          -- 248703 初级锭: favor 10, 3 options; cheapest = 20 copper bar @5c
          MF.Prices:Set(248703, 50, 5, "scan")
          MF.Prices:Set(2840, 5, 100, "scan")   -- copper bar
          MF.Prices:Set(3576, 0, 0, "scan")     -- invalid price ignored
          MF.Prices:Set(2841, 500, 10, "scan")

          -- 248682 初级草药: favor 5, cheapest = 20 peacebloom @10c
          MF.Prices:Set(248682, 100, 3, "scan")
          MF.Prices:Set(2447, 10, 100, "scan")
          MF.Prices:Set(765, 30, 100, "scan")
          MF.Prices:Set(2449, 30, 100, "scan")
          MF.Prices:Set(785, 30, 100, "scan")
          MF.Prices:Set(2450, 30, 100, "scan")

          local rows = MF.Engine:Recompute()
          assert(#rows == 30, "expected 30 rows, got " .. #rows)
          assert(#MF.Engine.validRows == 2, "expected 2 valid rows, got " .. #MF.Engine.validRows)

          local first = MF.Engine.validRows[1]
          assert(first.crateID == 248703, "cheapest should be 248703, got " .. tostring(first.crateID))
          assert(first.total == 150, "248703 total should be 150, got " .. tostring(first.total))
          assert(first.gpf == 15, "gpf should be 15, got " .. tostring(first.gpf))
          assert(first.best.qty == 20 and first.best.matID == 2840, "best option wrong")

          local plan = MF.Engine:BuildPlan({ targetFavor = 30 })
          assert(plan.totalFavor == 30, "plan favor " .. tostring(plan.totalFavor))
          assert(plan.totalCost == 450, "plan cost " .. tostring(plan.totalCost))
          assert(#plan.entries == 1 and plan.entries[1].crateID == 248703 and plan.entries[1].count == 3,
            "plan entries wrong")

          local plan2 = MF.Engine:BuildPlan({ targetFavor = 30, budget = 200 })
          assert(plan2.totalCost == 150 and plan2.totalFavor == 10,
            "budget plan wrong: " .. tostring(plan2.totalCost) .. "/" .. tostring(plan2.totalFavor))

          -- favor override: 248682 becomes 10 favor => gpf 30, still 2nd
          MF:SetFavorOverride(248683, 999)
          MF:SetFavorOverride(248682, 10)
          MF.Engine:Recompute()
          assert(MF.Engine.validRows[1].crateID == 248703, "order changed unexpectedly")
          assert(MF.Engine.validRows[2].favor == 10, "override not applied")

          -- 等级过滤：28 级时可用 22 箱（10/20 级档），35 级档锁定
          function UnitLevel() return 28 end
          local rows28 = MF.Engine:Recompute()
          assert(MF.Engine.usableCount == 22, "usable at 28 should be 22, got " .. tostring(MF.Engine.usableCount))
          local locked = nil
          for _, r in ipairs(rows28) do
            if not r.usable then locked = r end
          end
          assert(locked and locked.req == 35, "locked crate should require 35")
          assert(#MF.Engine.validRows == 2, "valid rows should only be usable crates")
          local plan28 = MF.Engine:BuildPlan({ targetFavor = 30 })
          assert(plan28.totalFavor == 30, "level 28 plan should work")
          assert(plan28.entries[1].crate.req <= 28, "plan must not use locked crates")
          function UnitLevel() return 60 end

          -- materials aggregation with mixed plan
          MF:SetFavorOverride(248682, nil)
          MF:SetFavorOverride(248683, nil)
          local plan3 = MF.Engine:BuildPlan({ targetFavor = 60 })
          assert(plan3.totalFavor >= 60, "target not reached")
          return "PASS plan favor=" .. plan3.totalFavor .. " cost=" .. plan3.totalCost
            .. " entries=" .. #plan3.entries
        end
        """
    )
    print(result(addon))
    return 0


if __name__ == "__main__":
    sys.exit(main())
