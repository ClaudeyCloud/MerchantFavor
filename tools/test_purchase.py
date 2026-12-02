# -*- coding: utf-8 -*-
"""离线行为测试：一键购买的价格闸门与二次确认（Lua 5.1 / lupa）。

覆盖：
  A. 涨价在容忍度内 → 不弹额外确认框，直接购买；
  B. 涨价超容忍度 → 取消提交 + 两次确认，确认后继续；
  C. 预计总额超预算 → 只弹一次说明、直接停止；
  D. 旧的演练开关（dryRun / maxPriceMultiplier）已移除。
"""
import os
import sys

from lupa.lua51 import LuaRuntime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

PRELUDE = r"""
_GFrames = {}
function CreateFrame(kind, name, parent, template)
  local f = { __scripts = {}, __events = {} }
  function f:SetScript(e, fn) self.__scripts[e] = fn end
  function f:Show() self.__shown = true end
  function f:Hide() self.__shown = false end
  function f:IsShown() return self.__shown == true end
  function f:RegisterEvent(e) self.__events[e] = true end
  function f:SetPoint() end
  function f:SetSize() end
  function f:SetHeight() end
  function f:SetWidth() end
  function f:CreateFontString()
    return {
      SetPoint = function() end, SetText = function() end, SetWidth = function() end,
      SetJustifyH = function() end, SetJustifyV = function() end, SetTextColor = function() end,
    }
  end
  function f:CreateTexture()
    return { SetAllPoints = function() end, SetColorTexture = function() end }
  end
  _GFrames[#_GFrames + 1] = f
  return f
end

function __frameWithEvent(name)
  for _, f in ipairs(_GFrames) do
    if f.__events and f.__events[name] then return f end
  end
end

DEFAULT_CHAT_FRAME = { AddMessage = function(self, msg) end }
function GetTime() return os.clock() end
function UnitLevel() return 60 end
function GetMoney() return 100000000 end
function GetItemInfo() return nil end
ITEM_QUALITY_COLORS = {}
C_Item = {
  GetItemNameByID = function() return nil end,
  GetItemIconByID = function() return 0 end,
  GetItemInfo = function() return nil end,
  GetItemCount = function() return 0 end,
}

-- 拍卖行桩：价格表 + 调用记录
__commodity = {}
__started = {}
__confirmed = {}
__cancels = 0

C_AuctionHouse = {
  MakeItemKey = function(id) return { itemID = id } end,
  SendSearchQuery = function(key) __lastSearch = key and key.itemID end,
  GetNumCommoditySearchResults = function(id)
    local t = __commodity[id]
    if not t then return 0 end
    return #t
  end,
  GetCommoditySearchResultInfo = function(id, i)
    local t = __commodity[id]
    local r = t and t[i]
    if not r then return nil end
    return { unitPrice = r[1], quantity = r[2] }
  end,
  GetNumItemSearchResults = function() return 0 end,
  StartCommoditiesPurchase = function(id, qty)
    __started[#__started + 1] = { id = id, qty = qty }
  end,
  ConfirmCommoditiesPurchase = function(id, qty)
    __confirmed[#__confirmed + 1] = { id = id, qty = qty }
  end,
  CancelCommoditiesPurchase = function() __cancels = __cancels + 1 end,
  PlaceBid = function() end,
}
"""

# Confirm.lua 依赖真实控件，这里用行为等价的桩替代
CONFIRM_STUB = r"""
__asks = {}
local MF = _G.MerchantFavor
MF.Confirm = {
  COLOR = {
    white = { 1, 1, 1 }, red = { 1, 0.42, 0.42 },
    gold = { 1, 0.85, 0.35 }, grey = { 0.62, 0.62, 0.62 },
  },
  pending = nil,
  Ask = function(self, o) self.pending = o; __asks[#__asks + 1] = o; return true end,
  IsShown = function(self) return self.pending ~= nil end,
  Click = function(self, i)
    local o = self.pending
    assert(o, "no pending dialog to click")
    self.pending = nil
    local b = o.buttons and o.buttons[i]
    if b and b.onClick then b.onClick() elseif o.onCancel then o.onCancel() end
  end,
}
MF.Scanner = { IsAuctionHouseOpen = function() return true end }
"""

FILES = ["Core.lua", "Util.lua", "Purchase.lua"]

TEST = r"""
function(addon)
  local MF = addon
  MerchantFavorDB = nil
  MF:InitDB()
  MF:SetSetting("priceTolerancePercent", 5)
  MF:SetSetting("budget", 0)

  -- D. 旧开关已移除
  assert(MF:Setting("dryRun") == nil, "dryRun setting should be gone")
  assert(MF:Setting("maxPriceMultiplier") == nil, "maxPriceMultiplier should be gone")

  local f = __frameWithEvent("COMMODITY_PURCHASE_SUCCEEDED")
  assert(f, "purchase frame not found")
  local function fire(event, a, b)
    f.__scripts.OnEvent(f, event, a, b)
  end

  local function plan()
    return { entries = {
      { crateID = 1001, count = 2, crateUnit = 1000,
        option = { matID = 2001, qty = 3, matUnit = 100 } },
    } }
  end

  local seen = 0   -- 已消费的确认框数量

  -- ===== A. 容忍度内：不弹额外框 =====
  __commodity[1001] = { { 1000, 10 } }
  __commodity[2001] = { { 100, 100 } }
  assert(MF.Purchase:Start(plan()) == true, "Start should open confirm dialog")
  assert(#__asks == 1, "expected 1 purchase confirm, got " .. #__asks)
  assert(__asks[1].title == "一键购买确认", "wrong title: " .. tostring(__asks[1].title))
  seen = #__asks

  MF.Confirm:Click(1)               -- 确认购买
  assert(MF.Purchase:IsRunning(), "should be running after confirm")

  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1001)
  assert(#__started == 1, "search should lead to purchase start")

  fire("COMMODITY_PRICE_UPDATED", 1040, 2080)   -- +4%，限额 1050
  assert(#__asks == seen, "no dialog expected within tolerance, got " .. (#__asks - seen))
  assert(#__confirmed == 1, "should confirm purchase directly")

  fire("COMMODITY_PURCHASE_SUCCEEDED")
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2001)
  fire("COMMODITY_PRICE_UPDATED", 100, 600)
  assert(#__confirmed == 2, "material purchase should confirm too")
  fire("COMMODITY_PURCHASE_SUCCEEDED")
  assert(not MF.Purchase:IsRunning(), "run should finish")

  -- ===== B. 超容忍度：取消 + 两次确认 =====
  __started, __confirmed, __cancels = {}, {}, 0
  assert(MF.Purchase:Start(plan()) == true, "B: Start failed")
  MF.Confirm:Click(1)                -- 金额确认
  seen = #__asks
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1001)
  fire("COMMODITY_PRICE_UPDATED", 1200, 2400)   -- +20%
  assert(__cancels == 1, "must cancel in-flight purchase, cancels=" .. tostring(__cancels))
  assert(#__asks - seen == 1, "expected first dialog, got " .. (#__asks - seen))
  assert(__asks[seen + 1].title == "价格已上涨", "first dialog title wrong")
  assert(#__confirmed == 0, "must not buy before confirmation")

  MF.Confirm:Click(1)                -- 继续购买 -> 第二次确认
  assert(__asks[seen + 2] and __asks[seen + 2].title == "再次确认", "second dialog title wrong")
  MF.Confirm:Click(1)                -- 确认继续
  assert(MF.Purchase:IsRunning(), "should resume after double confirm")

  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1001)
  assert(#__started == 2, "should retry purchase after confirm, got " .. #__started)
  fire("COMMODITY_PRICE_UPDATED", 1200, 2400)
  assert(#__confirmed == 1, "confirmed price should go through")

  -- 结束 B 的采购（否则 C 的 Start 会被「已在进行中」挡住）
  MF.Purchase:Stop()
  assert(not MF.Purchase:IsRunning(), "B run should stop")

  -- ===== C. 超预算：只提示，直接停 =====
  __started, __confirmed, __cancels = {}, {}, 0
  MF:SetSetting("budget", 1000)
  assert(MF.Purchase:Start(plan()) == true, "C: Start failed")
  MF.Confirm:Click(1)
  seen = #__asks
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1001)
  fire("COMMODITY_PRICE_UPDATED", 1200, 2400)   -- 计划总额 2600 + 400 > 预算 1000
  assert(#__asks - seen == 1, "budget overrun should show exactly 1 dialog")
  local d = __asks[seen + 1]
  assert(d.title == "预计花费超出预算", "budget dialog title wrong: " .. tostring(d.title))
  assert(#d.buttons == 1, "budget dialog must not offer continue")
  MF.Confirm:Click(1)                -- 知道了 -> 中止
  assert(not MF.Purchase:IsRunning(), "should stop on budget overrun")
  assert(#__confirmed == 0, "must not buy when over budget")

  return "PASS  A:within-tolerance  B:2 dialogs + resume  C:budget hard stop"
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

    lua.execute(CONFIRM_STUB)

    print(lua.eval(TEST)(addon))
    return 0


if __name__ == "__main__":
    sys.exit(main())
