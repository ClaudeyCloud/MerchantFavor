-- Slash.lua: 聊天命令 /mf

local addonName, MF = ...

local function help()
  MF:Print("命令：")
  local cmds = {
    { "/mf", "开关主界面" },
    { "/mf diag", "环境诊断（API/版本/Auctionator），结果写入 SavedVariables" },
    { "/mf scan", "智能扫描：先箱子，再只扫在售箱子需要的材料（打开拍卖行）" },
    { "/mf scan full", "本次强制全量扫描" },
    { "/mf adv", "打开高级选项页" },
    { "/mf scan force", "忽略缓存强制刷新" },
    { "/mf top", "在聊天栏输出当前性价比排行" },
    { "/mf plan <青睐数>", "计算采购方案" },
    { "/mf list", "把方案生成 Auctionator 购物清单" },
    { "/mf buy", "一键购买当前方案（真实下单，先弹确认框）" },
    { "/mf bag", "查看当前青睐数量与背包/银行里的板条箱" },
    { "/mf raw", "打印原始计数/容器格子（验证银行数量是否可信）" },
    { "/mf cur", "列出追踪中的货币（用来确认青睐货币ID）" },
    { "/mf tol <百分比>", "涨价容忍度（默认 5，超出则暂停并两次确认）" },
    { "/mf favor <箱子ID> <点数>", "校准某箱子的青睐值" },
    { "/mf delay <秒>", "调整扫描间隔（默认 0.6，服务器限频严重时调大）" },
    { "/mf ttl <秒>", "调整价格缓存有效期（默认 300）" },
    { "/mf depth <材料件> [箱子件]", "取价深度（默认材料100/箱子10，0=最低价）" },
    { "/mf skin", "查看 EUI 皮肤接入状态" },
    { "/mf testconfirm", "测试购买确认框是否正常" },
    { "/mf refresh", "手动重算（通常自动，一般无需使用）" },
    { "/mf reset", "清空价格缓存" },
    { "/mf debug", "调试输出开关" },
  }
  for _, c in ipairs(cmds) do
    DEFAULT_CHAT_FRAME:AddMessage("|cffcccccc" .. c[1] .. "|r - " .. c[2])
  end
end

local function dispatch(msg)
  msg = MF.Util and MF.Util.Trim(msg) or msg
  local cmd, rest = msg:match("^(%S*)%s*(.*)$")
  cmd = (cmd or ""):lower()

  if cmd == "" or cmd == "ui" or cmd == "show" then
    if MF.UI and MF.UI.Toggle then
      MF.UI:Toggle()
    else
      MF:Print("界面模块尚未加载。")
    end
  elseif cmd == "diag" then
    if MF.Diagnostics then MF.Diagnostics.Run() end
  elseif cmd == "scan" then
    if MF.Scanner and MF.Scanner.Start then
      local mode = MF:Setting("scanFull") and "full" or "smart"
      local force = false
      for token in tostring(rest or ""):gmatch("%S+") do
        token = token:lower()
        if token == "full" then mode = "full"
        elseif token == "force" then force = true end
      end
      MF.Scanner:Start({ mode = mode, force = force })
    else
      MF:Print("扫描模块尚未加载。")
    end
  elseif cmd == "adv" then
    if MF.UI then
      MF.UI:Show()
      MF.UI:SetTab("adv")
    end
  elseif cmd == "testconfirm" then
    if MF.Confirm then
      MF.Confirm:Ask{
        title = "测试确认框",
        lines = {
          "如果你能看到这行文字和下面的按钮，说明确认框正常。",
          { text = "红色行：这是错误色示例。", color = MF.Confirm.COLOR.red },
          "点「关闭」或按 Esc 结束。",
        },
        buttons = { { text = "关闭" } },
        onCancel = function() MF:Print("测试确认框已关闭。") end,
      }
    end
  elseif cmd == "refresh" then
    if MF.UI and MF.UI.Refresh then
      MF.UI:Refresh()
    elseif MF.Engine then
      MF.Engine:Recompute()
    end
    MF:Print("已重新计算。")
  elseif cmd == "top" then
    if MF.Engine and MF.Engine.PrintTop then
      MF.Engine:PrintTop(tonumber(rest) or 15)
    else
      MF:Print("计算模块尚未加载。")
    end
  elseif cmd == "plan" then
    if MF.Engine and MF.Engine.PrintPlan then
      MF.Engine:PrintPlan(tonumber(rest) or MF:Setting("targetFavor"))
    else
      MF:Print("计算模块尚未加载。")
    end
  elseif cmd == "list" then
    if MF.Purchase and MF.Purchase.CreateShoppingList then
      MF.Purchase:CreateShoppingList()
    else
      MF:Print("采购模块尚未加载。")
    end
  elseif cmd == "buy" then
    if MF.Purchase and MF.Purchase.Start then
      MF.Purchase:Start()
    else
      MF:Print("采购模块尚未加载。")
    end
  elseif cmd == "bag" then
    local h = MF:RefreshHoldings()
    local name = h.favorName or "未识别"
    MF:Print(("青睐：|cffffffff%d|r（%s，货币ID %s）"):format(h.favor, name, tostring(h.favorCurrencyID)))
    MF:Print(("背包板条箱：|cffffffff%d|r 个   银行：|cffaaaaaa%d|r 个（不算持有）"):format(
      h.bagTotal, h.bankTotal))
    local ids = {}
    for id in pairs(h.crates) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b) return MF.Util.ItemName(a) < MF.Util.ItemName(b) end)
    for _, id in ipairs(ids) do
      local c = h.crates[id]
      MF:Print(("  %s：背包 %d，银行 %d"):format(MF.Util.ItemName(id), c.bags, c.bank))
    end
    if h.bankTotal > 0 then
      MF:Print("|cffffaa00银行里的箱子不算持有：要交商人得先取到背包。|r")
    end
  elseif cmd == "raw" then
    -- 验证用：把「银行数量」依赖的原始返回值全打出来
    local u = MF.Util
    MF:Print("=== 板条箱原始计数（bags / withBank / reagent）===")
    local ids = {}
    for id in pairs(MF.Data and MF.Data.crates or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    local any = false
    for _, id in ipairs(ids) do
      local bags = u.BagCount(id)
      local okB, withBank = pcall(C_Item.GetItemCount, id, true, true, false)
      local okR, withReagent = pcall(C_Item.GetItemCount, id, false, true, true)
      if bags > 0 or (okB and withBank > 0) or (okR and withReagent > 0) then
        any = true
        MF:Print(("  %s [%d] bags=%d withBank=%s reagentBank=%s"):format(
          u.ItemName(id), id, bags,
          okB and tostring(withBank) or "ERR",
          okR and tostring(withReagent) or "ERR"))
      end
    end
    if not any then MF:Print("  （没有持有任何板条箱）") end

    MF:Print("=== 容器格子（负 ID 常为银行）===")
    if C_Container and C_Container.GetContainerNumSlots then
      local found = false
      for bag = -8, 12 do
        local ok, n = pcall(C_Container.GetContainerNumSlots, bag)
        if ok and type(n) == "number" and n > 0 then
          found = true
          local used, box = 0, 0
          if C_Container.GetContainerItemInfo then
            for slot = 1, n do
              local oki, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
              if oki and type(info) == "table" and info.itemID then
                used = used + (info.stackCount or 0)
                if MF.Data and MF.Data.crates[info.itemID] then
                  box = box + (info.stackCount or 0)
                end
              end
            end
          end
          MF:Print(("  bag %d：%d 格，共 %d 件，其中板条箱 %d"):format(bag, n, used, box))
        end
      end
      if not found then MF:Print("  没有可用容器格子（银行可能没开）") end
    else
      MF:Print("  C_Container.GetContainerNumSlots 不可用")
    end
  elseif cmd == "cur" then
    local list = MF.Util.CurrencyList()
    local shown, marked = 0, 0
    for _, c in ipairs(list) do
      local lname = tostring(c.name):lower()
      if lname:find("青睐", 1, true) or lname:find("favor", 1, true) then
        marked = marked + 1
        MF:Print(("|cff99ff99%s = %d|r  (id=%s)"):format(c.name, c.quantity, tostring(c.id)))
      elseif c.quantity and c.quantity > 0 and shown < 25 then
        shown = shown + 1
        MF:Print(("  %s = %d  (id=%s)"):format(c.name, c.quantity, tostring(c.id)))
      end
    end
    MF:Print(("共 %d 种货币，已命中青睐 %d 种；当前识别 ID：%s"):format(
      #list, marked, tostring(MF:Setting("favorCurrencyID"))))
    if marked == 0 then
      MF:Print("|cffffaa00没找到名字带「青睐/favor」的货币：可能在未追踪列表，或不是货币。|r")
    end
  elseif cmd == "tol" then
    local v = tonumber(rest)
    if v and v >= 0 and v <= 50 then
      MF:SetSetting("priceTolerancePercent", v)
      MF:Print(("涨价容忍度已设为 %.0f%%"):format(v))
      if MF.UI and MF.UI.RefreshAdvanced then MF.UI:RefreshAdvanced() end
    else
      MF:Print("用法: /mf tol 5    （0–50 的百分比）")
    end
  elseif cmd == "favor" then
    local id, val = rest:match("^(%d+)%s+(%d+)$")
    if id and val then
      MF:SetFavorOverride(tonumber(id), tonumber(val))
      MF:Print(("箱子 %s 青睐值已设为 %s"):format(id, val))
      if MF.UI and MF.UI.Refresh then MF.UI:Refresh() elseif MF.Engine then MF.Engine:Recompute() end
    else
      MF:Print("用法: /mf favor <箱子ID> <点数>   例: /mf favor 248690 15")
    end
  elseif cmd == "skin" then
    if MF.GetEUISkinState then
      MF:Print(MF:GetEUISkinState())
    else
      MF:Print("皮肤模块尚未加载。")
    end
  elseif cmd == "delay" then
    local v = tonumber(rest)
    if v and v >= 0.2 then
      MF:SetSetting("scanDelay", v)
      MF:Print("扫描间隔已设为 " .. v .. " 秒")
    else
      MF:Print("用法: /mf delay 0.8")
    end
  elseif cmd == "ttl" then
    local v = tonumber(rest)
    if v and v >= 0 then
      MF:SetSetting("scanCacheTTL", v)
      MF:Print("价格缓存有效期已设为 " .. v .. " 秒")
    else
      MF:Print("用法: /mf ttl 300")
    end
  elseif cmd == "depth" then
    local a, b = rest:match("^(%d+)%s*(%d*)$")
    if a then
      MF:SetSetting("scanDepthMaterials", math.floor(tonumber(a)))
      if b and b ~= "" then
        MF:SetSetting("scanDepthCrates", math.floor(tonumber(b)))
      end
      MF:Print(("取价深度：材料 %d 件 / 板条箱 %d 件（0 = 用最低价）"):format(
        tonumber(MF:Setting("scanDepthMaterials")), tonumber(MF:Setting("scanDepthCrates"))))
      if MF.UI and MF.UI.RefreshAdvanced then MF.UI:RefreshAdvanced() end
    else
      MF:Print("用法: /mf depth 100 10   （材料件数 [箱子件数]）")
    end
  elseif cmd == "reset" then
    MF.db.prices = {}
    MF.db.lastScan = 0
    if MF.Prices then MF.Prices.cache = {} end
    if MF.UI and MF.UI.Refresh then MF.UI:Refresh() end
    MF:Print("价格缓存已清空。")
  elseif cmd == "debug" then
    MF.DEBUG = not MF.DEBUG
    MF:Print("调试输出: " .. tostring(MF.DEBUG))
  else
    help()
  end
end

SLASH_MERCHANTFAVOR1 = "/mf"
SLASH_MERCHANTFAVOR2 = "/shangren"
SlashCmdList["MERCHANTFAVOR"] = function(msg)
  local ok, err = pcall(dispatch, msg or "")
  if not ok then
    MF:Print("|cffff5555命令出错: " .. tostring(err) .. "|r")
  end
end
