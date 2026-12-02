-- Slash.lua: 聊天命令 /mf

local addonName, MF = ...

local function help()
  MF:Print("命令：")
  local cmds = {
    { "/mf", "开关主界面" },
    { "/mf diag", "环境诊断（API/版本/Auctionator），结果写入 SavedVariables" },
    { "/mf scan", "扫描拍卖行价格（需要打开拍卖行）" },
    { "/mf top", "在聊天栏输出当前性价比排行" },
    { "/mf plan <青睐数>", "计算采购方案" },
    { "/mf list", "把方案生成 Auctionator 购物清单" },
    { "/mf buy", "一键购买当前方案（默认演练模式）" },
    { "/mf dry 0|1", "关闭/开启演练模式" },
    { "/mf favor <箱子ID> <点数>", "校准某箱子的青睐值" },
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
      MF.Scanner:Start()
    else
      MF:Print("扫描模块尚未加载。")
    end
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
  elseif cmd == "dry" then
    MF:SetSetting("dryRun", rest ~= "0")
    MF:Print("演练模式: " .. tostring(MF:Setting("dryRun")))
  elseif cmd == "favor" then
    local id, val = rest:match("^(%d+)%s+(%d+)$")
    if id and val then
      MF:SetFavorOverride(tonumber(id), tonumber(val))
      MF:Print(("箱子 %s 青睐值已设为 %s"):format(id, val))
      if MF.Engine then MF.Engine:Recompute() end
    else
      MF:Print("用法: /mf favor <箱子ID> <点数>   例: /mf favor 248690 15")
    end
  elseif cmd == "reset" then
    MF.db.prices = {}
    MF.db.lastScan = 0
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
