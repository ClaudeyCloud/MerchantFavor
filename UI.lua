-- UI.lua: 主界面（排行 / 高级选项两页签）。
-- 全部不透明底色；金钱使用魔兽原生金/银/铜图标；列表可按列排序（默认金币/青睐）。

local addonName, MF = ...

local UI = {}
MF.UI = UI

local ROW_HEIGHT = 24
local MAX_ROWS = 40
local FRAME_WIDTH = 940
local FRAME_HEIGHT = 700
local LIST_WIDTH = 460
local CONTENT_WIDTH = 448  -- 右侧留 12px 给细滚动条

local frame
local rows = {}
local headers = {}
local statusText, statusLeft, statusRight
local scanButton, diagButton, listButton, buyButton
local targetBox, budgetBox
local holdingsText
local onlyUsableBtn
local bagCrateCheck, bagMatCheck
local progressBar
local detailText, planText
local selectedCrateID
local advPanel
local adv = {}

UI.activeTab = "main"

-- 排序状态：默认按 金币/青睐 升序
UI.sortKey = "gpf"
UI.sortAsc = true

local SORT_COLUMNS = {
  { key = "name",  label = "箱子",     x = 26,  w = 144, align = "LEFT",  sortable = false },
  { key = "favor", label = "青睐",     x = 176, w = 34,  align = "RIGHT", sortable = true, defaultAsc = false },
  { key = "total", label = "总成本",   x = 216, w = 84,  align = "RIGHT", sortable = true, defaultAsc = true },
  { key = "gpf",   label = "金币/青睐", x = 306, w = 84,  align = "RIGHT", sortable = true, defaultAsc = true },
  { key = "qty",   label = "库存",     x = 396, w = 44,  align = "RIGHT", sortable = true, defaultAsc = false },
}

local function trimCrateName(name)
  return (name:gsub("^遭劫的板条箱：", ""))
end

-- ===== 主列表行 =====
local function makeRow(parent, index)
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(CONTENT_WIDTH, ROW_HEIGHT)
  row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)

  row.bg = row:CreateTexture(nil, "BACKGROUND")
  row.bg:SetAllPoints()
  row.bg:SetColorTexture(1, 1, 1, index % 2 == 0 and 0.05 or 0.025)

  row.hl = row:CreateTexture(nil, "BACKGROUND")
  row.hl:SetAllPoints()
  row.hl:SetColorTexture(1, 0.82, 0, 0.10)
  row.hl:Hide()

  row.sel = row:CreateTexture(nil, "BACKGROUND")
  row.sel:SetAllPoints()
  row.sel:SetColorTexture(0.2, 0.8, 0.4, 0.20)
  row.sel:Hide()

  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(18, 18)
  row.icon:SetPoint("LEFT", 3, 0)
  row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

  row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.name:SetPoint("LEFT", 26, 0)
  row.name:SetWidth(144)
  row.name:SetJustifyH("LEFT")

  row.favor = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.favor:SetPoint("LEFT", 176, 0)
  row.favor:SetWidth(34)
  row.favor:SetJustifyH("RIGHT")

  row.total = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.total:SetPoint("LEFT", 216, 0)
  row.total:SetWidth(84)
  row.total:SetJustifyH("RIGHT")

  row.gpf = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.gpf:SetPoint("LEFT", 306, 0)
  row.gpf:SetWidth(84)
  row.gpf:SetJustifyH("RIGHT")

  row.qty = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.qty:SetPoint("LEFT", 396, 0)
  row.qty:SetWidth(44)
  row.qty:SetJustifyH("RIGHT")

  row:SetScript("OnClick", function(self)
    selectedCrateID = self.crateID
    UI:RenderRows()
    UI:RenderDetail()
  end)

  row:SetScript("OnEnter", function(self)
    self.hl:Show()
    local data = self.data
    if not data then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(data.crate.name, 1, 0.82, 0)
    GameTooltip:AddLine(("需要等级 %d · %s品质 · %d 青睐%s"):format(
      data.req, data.crate.quality == 1 and "白色" or "绿色",
      data.favor, data.favorEstimated and "（估算）" or ""), 1, 1, 1)
    if data.usable and data.valid then
      local o = data.best
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine(("箱子：%s ×1"):format(MF.Util.Money(data.crateUnit)), 1, 1, 1)
      GameTooltip:AddLine(("材料：%d×%s @%s"):format(o.qty, o.matName, MF.Util.Money(o.matUnit)), 1, 1, 1)
      GameTooltip:AddLine(("合计：%s，每点青睐 %s"):format(
        MF.Util.Money(data.total), MF.Util.Money(data.gpf, true)), 0.6, 1, 0.6)
      if data.crateMin and data.crateDepth and data.crateDepth > 0
          and data.crateMin < data.crateUnit then
        GameTooltip:AddLine(("|cff888888最低挂单 %s（可能含钓鱼），已按 %d 件深度取价|r"):format(
          MF.Util.Money(data.crateMin), data.crateDepth), 1, 1, 1, true)
      end
      GameTooltip:AddLine(("可购箱子：%d"):format(data.crateQty or 0), 0.8, 0.8, 0.8)
      if (data.bagCrates or 0) > 0 then
        GameTooltip:AddLine(("|cffe6b422背包已有：%d 个（勾选「使用背包中的板条箱」可只买材料）|r"):format(
          data.bagCrates), 1, 1, 1, true)
      end
      if data.crateSrc ~= "scan" then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cffffaa00箱子价格来自 Auctionator 价格库（参考，未必是当前最低一口价）。|r", 1, 1, 1, true)
      end
    elseif not data.usable then
      GameTooltip:AddLine("|cffff5555当前等级不足|r", 1, 1, 1)
    else
      GameTooltip:AddLine(data.reason or "缺少价格", 1, 0.6, 0.6)
    end
    GameTooltip:Show()
  end)
  row:SetScript("OnLeave", function(self)
    self.hl:Hide()
    GameTooltip:Hide()
  end)
  return row
end

function UI:GetSelectedRow()
  local engine = MF.Engine
  if not engine then return nil end
  for _, r in ipairs(engine.rows or {}) do
    if r.crateID == selectedCrateID then return r end
  end
  return nil
end

function UI:TintSelection(S)
  if not S or not S.GetAccentColor then return end
  local r, g, b = S.GetAccentColor()
  if not r then return end
  for _, row in pairs(rows) do
    if row.sel then row.sel:SetColorTexture(r, g, b, 0.22) end
  end
end

function UI:BuildList()
  local engine = MF.Engine
  if not engine then return {} end
  local showLocked = not MF:Setting("onlyUsable")
  local valid, invalid, locked = {}, {}, {}
  for _, r in ipairs(engine.rows or {}) do
    if not r.usable then
      locked[#locked + 1] = r
    elseif r.valid then
      valid[#valid + 1] = r
    else
      invalid[#invalid + 1] = r
    end
  end

  local key, asc = self.sortKey, self.sortAsc
  local function value(r)
    if key == "qty" then return r.crateQty or 0 end
    return r[key] or 0
  end
  table.sort(valid, function(a, b)
    local av, bv = value(a), value(b)
    if av == bv then return a.gpf < b.gpf end
    if asc then return av < bv end
    return av > bv
  end)
  table.sort(invalid, function(a, b) return a.crateID < b.crateID end)
  table.sort(locked, function(a, b)
    if a.req ~= b.req then return a.req < b.req end
    return a.crateID < b.crateID
  end)

  local list = {}
  for _, r in ipairs(valid) do list[#list + 1] = r end
  for _, r in ipairs(invalid) do list[#list + 1] = r end
  if showLocked then
    for _, r in ipairs(locked) do list[#list + 1] = r end
  end
  return list
end

function UI:UpdateHeaders()
  for _, h in ipairs(headers) do
    local col = h.col
    local text = col.label
    if col.sortable and self.sortKey == col.key then
      text = text .. (self.sortAsc and " ^" or " v")
    end
    h.text:SetText("|cffaaaaaa" .. text .. "|r")
  end
end

function UI:RenderRows()
  local engine = MF.Engine
  if not engine then return end
  local list = self:BuildList()
  local rank = 0
  for i = 1, MAX_ROWS do
    local row = rows[i]
    if row then
      local data = list[i]
      if data then
        row.data = data
        row.crateID = data.crateID
        row.icon:SetTexture(MF.Util.ItemIcon(data.crateID))
        local nameText = trimCrateName(data.crate.name)
        local bagN = 0
        if MF.Holdings and MF.Holdings.crates then
          local hc = MF.Holdings.crates[data.crateID]
          bagN = hc and hc.bags or 0
        end
        data.bagCrates = bagN
        if bagN > 0 then
          nameText = nameText .. (" |cffe6b422（背包%d）|r"):format(bagN)
        end
        row.name:SetText(nameText)
        if not data.usable then
          rank = 0
          row.name:SetTextColor(0.45, 0.45, 0.45)
          row.favor:SetText(tostring(data.favor))
          row.favor:SetTextColor(0.45, 0.45, 0.45)
          row.total:SetText("|cff888888需要等级 " .. data.req .. "|r")
          row.gpf:SetText("")
          row.qty:SetText("|cff888888锁|r")
        elseif data.valid then
          rank = rank + 1
          row.name:SetTextColor(1, 1, 1)
          row.favor:SetText(tostring(data.favor) .. (data.favorEstimated and "?" or ""))
          row.favor:SetTextColor(0.9, 0.9, 0.4)
          local approx = (data.crateSrc ~= "scan") and "~" or ""
          row.total:SetText(approx .. MF.Util.Money(data.total, true))
          row.gpf:SetText(approx .. MF.Util.Money(data.gpf, true))
          row.qty:SetText(data.crateQty > 0 and tostring(data.crateQty) or "?")
          if data.crateSrc ~= "scan" then
            row.gpf:SetTextColor(0.55, 0.55, 0.55)
          elseif rank == 1 then
            row.gpf:SetTextColor(1, 0.85, 0.2)
          elseif rank == 2 then
            row.gpf:SetTextColor(0.85, 0.85, 0.9)
          elseif rank == 3 then
            row.gpf:SetTextColor(0.9, 0.6, 0.35)
          else
            row.gpf:SetTextColor(0.6, 1, 0.6)
          end
        else
          rank = 0
          row.name:SetTextColor(0.6, 0.6, 0.6)
          row.favor:SetText(tostring(data.favor))
          row.favor:SetTextColor(0.6, 0.6, 0.6)
          row.total:SetText("|cff888888" .. (data.reason or "-") .. "|r")
          row.gpf:SetText("")
          row.qty:SetText("")
        end
        row.sel:SetShown(selectedCrateID == data.crateID)
        row:Show()
      else
        row.data = nil
        row:Hide()
      end
    end
  end
  local content = frame.scrollChild
  if content then
    content:SetHeight(math.max(1, math.min(#list, MAX_ROWS)) * ROW_HEIGHT)
  end
  self:UpdateHeaders()
end

function UI:RenderDetail()
  if not detailText then return end
  local row = self:GetSelectedRow()
  if not row then
    detailText:SetText("|cff888888点击左侧列表查看箱子详情。|r")
    return
  end
  local lines = {}
  lines[#lines + 1] = "|cffffff00" .. row.crate.name .. "|r"
  lines[#lines + 1] = ("需要等级 %d · %s品质 · %d%s 青睐"):format(
    row.req, row.crate.quality == 1 and "白色" or "绿色",
    row.favor, row.favorEstimated and "（估算）" or "")
  if not row.usable then
    lines[#lines + 1] = " "
    lines[#lines + 1] = ("|cffff5555当前角色 %d 级，无法使用此箱子（需要 %d 级）。|r"):format(
      UnitLevel("player") or 0, row.req)
    detailText:SetText(table.concat(lines, "\n"))
    return
  end
  lines[#lines + 1] = "箱子单价：" .. (row.crateUnit and MF.Util.Money(row.crateUnit) or "|cffff5555无价格|r")
    .. "    可购：" .. (row.crateQty > 0 and row.crateQty or "?")
  lines[#lines + 1] = " "
  lines[#lines + 1] = "|cffffff00可选材料组合（按总成本排序）：|r"

  local opts = {}
  for _, o in ipairs(row.options) do opts[#opts + 1] = o end
  table.sort(opts, function(a, b)
    if a.valid ~= b.valid then return a.valid end
    if a.valid then return a.total < b.total end
    return false
  end)

  for _, o in ipairs(opts) do
    if o.valid then
      local star = (o.index == row.bestIndex) and "|cff33ff99*|r " or "  "
      lines[#lines + 1] = ("%s%d×%s %s → %s"):format(
        star, o.qty, o.matName, MF.Util.Money(o.matUnit, true), MF.Util.Money(o.matCost, true))
    else
      lines[#lines + 1] = ("  %d×%s |cffff5555缺价格|r"):format(o.qty, o.matName)
    end
  end
  if row.valid then
    lines[#lines + 1] = " "
    lines[#lines + 1] = ("|cff99ff99每点青睐 ≈ %s|r"):format(MF.Util.Money(row.gpf, true))
  end
  lines[#lines + 1] = " "
  if row.favorEstimated then
    lines[#lines + 1] = "|cff888888该档青睐值为社区估算。交箱后可用：|r"
    lines[#lines + 1] = "|cff888888/mf favor " .. row.crateID .. " <实际获得点数>|r 校准"
  else
    lines[#lines + 1] = "|cff888888校准青睐值：/mf favor " .. row.crateID .. " <实际获得点数>|r"
  end
  detailText:SetText(table.concat(lines, "\n"))
end

function UI:RenderPlan()
  if not planText or not targetBox then return end
  -- 主界面方案按市场价展示（排行口径一致）；背包抵扣后的实付金额只在一键购买确认框里显示
  local plan = MF.Engine:BuildPlan({
    targetFavor = tonumber(targetBox:GetText()) or MF:Setting("targetFavor"),
    ignoreBag = true,
  })
  local lines = {}
  if not plan or not plan.entries or #plan.entries == 0 then
    lines[#lines + 1] = "|cffffaa00" .. (plan and plan.reason or "无法生成方案") .. "|r"
  else
    if plan.usingReference then
      lines[#lines + 1] = "|cffffaa00无实时扫描数据，方案使用 Auctionator 参考价，建议先 /mf scan|r"
    end
    lines[#lines + 1] = ("Lv%d 可用：还需要 %d 青睐 → 预计 %d 青睐，花费 %s"):format(
      UnitLevel("player") or 0, plan.target, plan.totalFavor, MF.Util.Money(plan.totalCost))
    if (plan.ownCrates or 0) > 0 then
      lines[#lines + 1] = ("|cff99ffcc其中使用背包中的板条箱 %d 个（只买材料）|r"):format(plan.ownCrates)
    end
    if (plan.bagMatUsed or 0) > 0 then
      lines[#lines + 1] = ("|cff99ffcc使用背包中的材料 %d 件|r"):format(plan.bagMatUsed)
    end
    if MF:Setting("useBagCrates") or MF:Setting("useBagMaterials") then
      lines[#lines + 1] = "|cff99ffcc已启用背包抵扣：实付金额见「一键购买」的确认框|r"
    end
    for _, e in ipairs(plan.entries) do
      lines[#lines + 1] = ("%s ×%d（%d 青睐）"):format(trimCrateName(e.crate.name), e.count, e.favor)
    end
    local items = {}
    for matID, m in pairs(plan.materials or {}) do
      items[#items + 1] = MF.Util.ItemName(matID) .. "×" .. m.qty
    end
    table.sort(items)
    if #items > 0 then
      lines[#lines + 1] = ("购买清单（%d 项）：%s"):format(#items, table.concat(items, "   "))
    else
      lines[#lines + 1] = "购买清单：无"
    end
  end
  planText:SetText(table.concat(lines, "\n"))
end

-- 拍卖行开关状态：事件驱动实时刷新（AUCTION_HOUSE_SHOW / CLOSED），零轮询开销
function UI:SetAHStatus(open)
  if not statusRight then return end
  statusRight:SetText(open and "|cff99ff99拍卖行已打开|r" or "|cff888888拍卖行未打开|r")
end

function UI:UpdateAHStatus()
  self:SetAHStatus(MF.Scanner and MF.Scanner:IsAuctionHouseOpen())
end

function UI:RefreshStatus()
  local engine = MF.Engine
  local level = (engine and engine.playerLevel) or UnitLevel("player") or 0
  local usableCount = engine and engine.usableCount or 0
  local totalCount = engine and engine.totalCount or 0
  local hidden = totalCount - usableCount
  local lockNote = ""
  if hidden > 0 and not MF:Setting("onlyUsable") then
    lockNote = (" |cff888888(含 %d 个锁定)|r"):format(hidden)
  end
  statusLeft:SetText(("|cff33ff99角色 Lv%d|r   可用箱子 |cffffffff%d|r / |cff888888%d|r%s"):format(
    level, usableCount, totalCount, lockNote))

  self:UpdateAHStatus()

  local parts = {}
  parts[#parts + 1] = "价格：" .. (MF:Setting("priceSource") == "auctionator" and "Auctionator 价格库" or "实时扫描")
  local age = MF.Prices:LastScanAge()
  parts[#parts + 1] = "上次扫描：" .. (age and (age < 120 and (age .. " 秒前") or (math.floor(age / 60) .. " 分钟前")) or "从未")
  parts[#parts + 1] = MF.Prices:HasAuctionator() and "|cff99ff99Auctionator 已连接|r" or "|cffff8888未检测到 Auctionator|r"
  local cached = 0
  for _ in pairs(MF.Prices.cache or {}) do cached = cached + 1 end
  parts[#parts + 1] = ("缓存 %d 种"):format(cached)
  statusText:SetText(table.concat(parts, "    |cff555555·|r    "))
end

function UI:SetScanProgress(done, total, pct, phase)
  if not progressBar then return end
  if not total or total == 0 then
    progressBar:Hide()
  else
    progressBar:Show()
    progressBar:SetMinMaxValues(0, total)
    progressBar:SetValue(done)
    progressBar.text:SetText(("%d/%d"):format(done, total))
  end
end

function UI:ScanSelectedCrate()
  local row = self:GetSelectedRow()
  if not row then
    MF:Print("|cffffaa00请先在上方列表里点选一个箱子。|r")
    return
  end
  local ids = { row.crateID }
  for _, opt in ipairs(row.crate.options or {}) do
    ids[#ids + 1] = opt[2]
  end
  if MF.Scanner then
    MF.Scanner:Start({ ids = ids })
  end
end

-- 持有量行：先显示已有多少，再让用户填还需要多少
function UI:RefreshHoldings()
  if not holdingsText then return end
  local h = MF.Holdings or (MF.GetHoldings and MF:GetHoldings())
  if not h then return end
  local need = tonumber(targetBox and targetBox:GetText()) or tonumber(MF:Setting("targetFavor")) or 0
  local parts = {}
  if h.favorName then
    parts[#parts + 1] = ("当前青睐 |cffffffff%d|r"):format(h.favor)
    parts[#parts + 1] = ("合计目标 |cffffcc66%d|r"):format(h.favor + need)
  else
    parts[#parts + 1] = "|cffffaa00当前青睐：未识别|r（货币可用 /mf cur 查）"
  end
  parts[#parts + 1] = ("背包板条箱 |cffffffff%d|r 个"):format(h.bagTotal)
  if h.bankTotal > 0 then
    parts[#parts + 1] = ("|cffffaa00银行里 %d 个，不算持有|r"):format(h.bankTotal)
  end
  holdingsText:SetText(table.concat(parts, "    |cff555555·|r    "))
end

function UI:Refresh()
  if not frame then return end
  MF.Engine:Recompute()
  self:RenderRows()
  self:RenderDetail()
  self:RenderPlan()
  self:RefreshStatus()
  self:RefreshHoldings()
end

-- ===== 高级页 =====
function UI:RefreshAdvanced()
  if not advPanel then return end
  if adv.fullCheck then adv.fullCheck.refresh() end
  if adv.onlyUsableCheck then adv.onlyUsableCheck.refresh() end
  if adv.priceSourceBtn then
    adv.priceSourceBtn:SetText("价格来源：" .. (MF:Setting("priceSource") == "auctionator" and "Auctionator 价格库" or "实时扫描"))
  end
  if adv.delayBox and not adv.delayBox:HasFocus() then
    adv.delayBox:SetText(tostring(MF:Setting("scanDelay") or 0.6))
  end
  if adv.ttlBox and not adv.ttlBox:HasFocus() then
    adv.ttlBox:SetText(tostring(MF:Setting("scanCacheTTL") or 300))
  end
  if adv.tolBox and not adv.tolBox:HasFocus() then
    adv.tolBox:SetText(tostring(tonumber(MF:Setting("priceTolerancePercent")) or 5))
  end
  if adv.matDepthBox and not adv.matDepthBox:HasFocus() then
    adv.matDepthBox:SetText(tostring(tonumber(MF:Setting("scanDepthMaterials")) or 100))
  end
  if adv.crateDepthBox and not adv.crateDepthBox:HasFocus() then
    adv.crateDepthBox:SetText(tostring(tonumber(MF:Setting("scanDepthCrates")) or 10))
  end
  local strategy
  if MF:Setting("scanFull") then
    strategy = "当前策略：|cffffcc66全量扫描|r —— 30 个箱子（含未解锁）+ 96 种材料"
  else
    strategy = "当前策略：|cff99ff99智能扫描|r —— 先扫"
      .. (MF:Setting("scanOnlyUsable") and "当前等级可用" or "全部")
      .. "箱子，再只扫在售箱子需要的材料"
  end
  if adv.strategyLabel then adv.strategyLabel:SetText(strategy) end
  local cached = 0
  for _ in pairs(MF.Prices.cache or {}) do cached = cached + 1 end
  if adv.cacheLabel then
    local age = MF.Prices:LastScanAge()
    local ageText = age and (age < 120 and (age .. " 秒前") or (math.floor(age / 60) .. " 分钟前")) or "从未"
    adv.cacheLabel:SetText(("价格缓存：%d 种物品；上次扫描 %s"):format(cached, ageText))
  end
  if adv.euiLabel then
    adv.euiLabel:SetText("EUI：" .. (MF.GetEUISkinState and MF:GetEUISkinState() or "未知"))
  end
end

function UI:SetTab(tab)
  if tab ~= "main" and tab ~= "adv" then tab = "main" end
  self.activeTab = tab
  local main = tab == "main"
  if frame then
    frame.headerBar:SetShown(main)
    frame.scroll:SetShown(main)
    frame.detailPanel:SetShown(main)
    frame.bottom:SetShown(main)
    frame.advPanel:SetShown(not main)
  end
  for key, btn in pairs(frame.tabs or {}) do
    local active = (key == tab)
    if active then
      btn.text:SetTextColor(1, 0.85, 0.3)
      btn.line:Show()
      btn.bg:SetColorTexture(1, 0.82, 0.3, 0.08)
    else
      btn.text:SetTextColor(0.6, 0.6, 0.6)
      btn.line:Hide()
      btn.bg:SetColorTexture(1, 1, 1, 0)
    end
  end
  if main then
    self:Refresh()
  else
    self:RefreshAdvanced()
  end
end

function UI:Create()
  frame = CreateFrame("Frame", "MerchantFavorFrame", UIParent, "BackdropTemplate")
  frame:SetSize(FRAME_WIDTH, FRAME_HEIGHT)
  frame:SetPoint("CENTER")
  frame:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 16, edgeSize = 32,
    insets = { left = 8, right = 8, top = 8, bottom = 8 },
  })
  frame:SetBackdropColor(0.035, 0.035, 0.045, 1)
  frame:SetBackdropBorderColor(0.55, 0.45, 0.25, 1)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:SetClampedToScreen(true)
  frame:SetFrameStrata("DIALOG")
  tinsert(UISpecialFrames, "MerchantFavorFrame")

  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOP", 0, -14)
  title:SetText("商人青睐助手")

  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -8, -8)

  statusLeft = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  statusLeft:SetPoint("TOPLEFT", 20, -40)
  statusLeft:SetJustifyH("LEFT")

  statusRight = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  statusRight:SetPoint("TOPRIGHT", -20, -40)
  statusRight:SetJustifyH("RIGHT")

  statusText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  statusText:SetPoint("TOPLEFT", 20, -58)
  statusText:SetPoint("TOPRIGHT", -20, -58)
  statusText:SetJustifyH("LEFT")

  -- 主操作按钮：自绘扁平样式（主按钮绿色强调 + 28px 高），与页签/开关区分开
  local function makeActionButton(parent, label, width, primary)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, 28)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    local function paint(hover)
      if primary then
        b.bg:SetColorTexture(hover and 0.24 or 0.14, hover and 0.62 or 0.42, hover and 0.38 or 0.26, 1)
      else
        b.bg:SetColorTexture(hover and 0.18 or 0.11, hover and 0.18 or 0.11, hover and 0.20 or 0.12, 1)
      end
    end
    paint(false)
    b.line = b:CreateTexture(nil, "ARTWORK")
    b.line:SetColorTexture(primary and 0.45 or 0.28, primary and 0.95 or 0.28, primary and 0.60 or 0.30, 1)
    b.line:SetHeight(2)
    b.line:SetPoint("BOTTOMLEFT", 0, 0)
    b.line:SetPoint("BOTTOMRIGHT", 0, 0)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.text:SetPoint("CENTER")
    b.text:SetText(label)
    b.text:SetTextColor(1, 1, 1)
    b:SetScript("OnEnter", function() paint(true) end)
    b:SetScript("OnLeave", function() paint(false) end)
    return b
  end

  scanButton = makeActionButton(frame, "扫描拍卖行", 150, true)
  scanButton:SetPoint("TOPLEFT", 20, -78)
  scanButton:RegisterForClicks("AnyUp")
  scanButton:SetScript("OnClick", function(self, button)
    if not MF.Scanner then return end
    local force = IsShiftKeyDown() and true or false
    local mode = MF:Setting("scanFull") and "full" or "smart"
    if button == "RightButton" then mode = "full" end
    MF.Scanner:Start({ mode = mode, force = force })
  end)
  scanButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("扫描拍卖行")
    GameTooltip:AddLine("左键：按高级页设置的模式扫描", 1, 1, 1, true)
    GameTooltip:AddLine("右键：本次强制全量扫描", 1, 1, 1, true)
    GameTooltip:AddLine("Shift：忽略缓存强制刷新", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  scanButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

  progressBar = CreateFrame("StatusBar", nil, frame)
  progressBar:SetSize(240, 16)
  progressBar:SetPoint("LEFT", scanButton, "RIGHT", 12, 0)
  progressBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  progressBar:SetStatusBarColor(0.2, 0.8, 0.4)
  local pbBg = progressBar:CreateTexture(nil, "BACKGROUND")
  pbBg:SetAllPoints()
  pbBg:SetColorTexture(0.02, 0.02, 0.03, 1)
  progressBar.text = progressBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  progressBar.text:SetPoint("CENTER")
  progressBar:Hide()

  -- 页签栏：带底色与分隔线，当前页高亮 + 金色下划线，视觉上属于下方内容区
  local tabBar = CreateFrame("Frame", nil, frame)
  tabBar:SetSize(FRAME_WIDTH - 32, 30)
  tabBar:SetPoint("TOPLEFT", 16, -112)
  local tbBg = tabBar:CreateTexture(nil, "BACKGROUND")
  tbBg:SetAllPoints()
  tbBg:SetColorTexture(0.06, 0.06, 0.07, 1)
  local tbLine = tabBar:CreateTexture(nil, "ARTWORK")
  tbLine:SetColorTexture(0.45, 0.38, 0.22, 1)
  tbLine:SetHeight(1)
  tbLine:SetPoint("BOTTOMLEFT", 0, 0)
  tbLine:SetPoint("BOTTOMRIGHT", 0, 0)

  local function makeTab(parent, x, width, label, tab)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, 30)
    b:SetPoint("LEFT", x, 0)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetColorTexture(1, 1, 1, 0)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.text:SetPoint("CENTER")
    b.text:SetText(label)
    b.line = b:CreateTexture(nil, "OVERLAY")
    b.line:SetHeight(2)
    b.line:SetPoint("BOTTOMLEFT", 6, 0)
    b.line:SetPoint("BOTTOMRIGHT", -6, 0)
    b.line:SetColorTexture(0.9, 0.75, 0.2, 1)
    b.line:Hide()
    b:SetScript("OnClick", function() UI:SetTab(tab) end)
    b:SetScript("OnEnter", function()
      if UI.activeTab ~= tab then b.text:SetTextColor(1, 1, 1) end
      b.bg:SetColorTexture(1, 1, 1, 0.04)
    end)
    b:SetScript("OnLeave", function()
      if UI.activeTab ~= tab then b.text:SetTextColor(0.6, 0.6, 0.6) end
      if UI.activeTab ~= tab then b.bg:SetColorTexture(1, 1, 1, 0) end
    end)
    return b
  end
  frame.tabs = {
    main = makeTab(tabBar, 0, 108, "采购", "main"),
    adv = makeTab(tabBar, 112, 108, "高级", "adv"),
  }

  local scroll = CreateFrame("ScrollFrame", "MerchantFavorScroll", frame, "UIPanelScrollFrameTemplate")
  scroll:SetSize(LIST_WIDTH, 308)
  scroll:SetPoint("TOPLEFT", 16, -172)
  frame.scroll = scroll

  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(CONTENT_WIDTH, 1)
  scroll:SetScrollChild(content)
  frame.scrollChild = content

  -- 细滚动条：隐藏默认箭头/轨道，只留 5px 滑块；列表内容宽度已留出 12px
  local sb = scroll.ScrollBar or _G["MerchantFavorScrollScrollBar"]
  if sb then
    sb:ClearAllPoints()
    sb:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 6, -2)
    sb:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT", 6, 2)
    sb:SetWidth(6)
    for _, key in ipairs({ "Back", "Forward", "UpButton", "DownButton" }) do
      local b = sb[key]
      if b and b.SetAlpha then b:SetAlpha(0) end
    end
    local track = sb.Track
    local thumb = (track and track.Thumb) or (sb.GetThumb and sb:GetThumb())
    if thumb then
      for _, r in ipairs({ thumb:GetRegions() }) do
        if r and r.SetAlpha then r:SetAlpha(0) end
      end
      local fill = thumb:CreateTexture(nil, "ARTWORK")
      fill:SetPoint("TOP", thumb, "TOP", 0, 0)
      fill:SetPoint("BOTTOM", thumb, "BOTTOM", 0, 0)
      fill:SetWidth(5)
      fill:SetColorTexture(0.55, 0.55, 0.62, 0.85)
    end
    if track then
      for _, r in ipairs({ track:GetRegions() }) do
        if r and r.SetAlpha then r:SetAlpha(0) end
      end
    end
  end

  for i = 1, MAX_ROWS do
    rows[i] = makeRow(content, i)
  end

  -- 表头栏
  local headerBar = CreateFrame("Frame", nil, frame)
  headerBar:SetSize(CONTENT_WIDTH, 22)
  headerBar:SetPoint("TOPLEFT", 16, -146)
  local hbBg = headerBar:CreateTexture(nil, "BACKGROUND")
  hbBg:SetAllPoints()
  hbBg:SetColorTexture(0.09, 0.09, 0.11, 1)
  local hbLine = headerBar:CreateTexture(nil, "ARTWORK")
  hbLine:SetColorTexture(0.5, 0.42, 0.25, 0.9)
  hbLine:SetPoint("BOTTOMLEFT", 0, 0)
  hbLine:SetSize(CONTENT_WIDTH, 1)

  headers = {}
  for _, col in ipairs(SORT_COLUMNS) do
    local btn = CreateFrame("Button", nil, headerBar)
    btn:SetSize(col.w, 22)
    btn:SetPoint("LEFT", col.x, 0)
    btn.col = col
    btn.text = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    btn.text:SetAllPoints()
    btn.text:SetJustifyH(col.align)
    btn.text:SetTextColor(0.75, 0.75, 0.75)
    if col.sortable then
      btn:SetScript("OnClick", function()
        if UI.sortKey == col.key then
          UI.sortAsc = not UI.sortAsc
        else
          UI.sortKey = col.key
          UI.sortAsc = col.defaultAsc and true or false
        end
        UI:RenderRows()
      end)
      btn:SetScript("OnEnter", function(self)
        self.text:SetTextColor(1, 0.9, 0.4)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(col.label)
        if col.key == "gpf" then
          GameTooltip:AddLine("每点商人青睐的金币成本，越低越划算。", 1, 1, 1, true)
          GameTooltip:AddLine("带 ? 的青睐值是估算值，可用 /mf favor 校准。", 0.8, 0.8, 0.8, true)
        elseif col.key == "total" then
          GameTooltip:AddLine("1 个箱子 + 最便宜材料组合的总成本。", 1, 1, 1, true)
        elseif col.key == "qty" then
          GameTooltip:AddLine("拍卖行在售的箱子数量；? = 暂无实时扫描数据。", 1, 1, 1, true)
        elseif col.key == "favor" then
          GameTooltip:AddLine("上交该箱子可获得的商人青睐；? = 估算值。", 1, 1, 1, true)
        end
        GameTooltip:Show()
      end)
      btn:SetScript("OnLeave", function(self)
        self.text:SetTextColor(0.75, 0.75, 0.75)
        GameTooltip:Hide()
      end)
    end
    headers[#headers + 1] = btn
  end

  local detailPanel = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  detailPanel:SetSize(FRAME_WIDTH - 16 - LIST_WIDTH - 32, 334)
  detailPanel:SetPoint("TOPRIGHT", -24, -146)
  detailPanel:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
  })
  detailPanel:SetBackdropColor(0.07, 0.07, 0.085, 1)
  detailPanel:SetBackdropBorderColor(0.35, 0.35, 0.4, 1)

  detailText = detailPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  detailText:SetPoint("TOPLEFT", 10, -10)
  detailText:SetPoint("BOTTOMRIGHT", -10, 42)
  detailText:SetJustifyH("LEFT")
  detailText:SetJustifyV("TOP")

  local scanCrateButton = CreateFrame("Button", nil, detailPanel, "UIPanelButtonTemplate")
  scanCrateButton:SetSize(190, 24)
  scanCrateButton:SetPoint("BOTTOMLEFT", 10, 10)
  scanCrateButton:SetText("扫描此箱子相关价格")
  scanCrateButton:SetScript("OnClick", function() UI:ScanSelectedCrate() end)
  scanCrateButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("只扫描当前选中箱子 + 它所有可选材料的价格")
    GameTooltip:AddLine("不碰其他箱子/材料，查询次数很少；会强制刷新这些物品的缓存。", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  scanCrateButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
  frame.scanCrateButton = scanCrateButton

  -- 底部控制区（排行页）
  local bottom = CreateFrame("Frame", nil, frame)
  bottom:SetPoint("BOTTOMLEFT", 16, 16)
  bottom:SetPoint("BOTTOMRIGHT", -16, 16)
  bottom:SetHeight(160)

  local targetLabel = bottom:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  -- 与右侧按钮（高 24，TOP 锚在 0，中心 -12）垂直居中对齐；
  -- 左侧输入框/开关都相对这个标签居中，所以整行会落在同一水平线上。
  targetLabel:SetPoint("LEFT", 4, -12)
  targetLabel:SetText("还需要青睐：")

  targetBox = CreateFrame("EditBox", nil, bottom, "InputBoxTemplate")
  targetBox:SetSize(70, 20)
  targetBox:SetPoint("LEFT", targetLabel, "RIGHT", 4, 0)
  targetBox:SetAutoFocus(false)
  targetBox:SetNumeric(true)
  targetBox:SetText(tostring(MF:Setting("targetFavor") or 300))
  targetBox:SetScript("OnEnterPressed", function(self)
    MF:SetSetting("targetFavor", tonumber(self:GetText()) or 300)
    self:ClearFocus()
    UI:RefreshHoldings()
    UI:Refresh()
  end)
  targetBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

  local budgetLabel = bottom:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  budgetLabel:SetPoint("LEFT", targetBox, "RIGHT", 16, 0)
  budgetLabel:SetText("预算（金）：")

  budgetBox = CreateFrame("EditBox", nil, bottom, "InputBoxTemplate")
  budgetBox:SetSize(70, 20)
  budgetBox:SetPoint("LEFT", budgetLabel, "RIGHT", 4, 0)
  budgetBox:SetAutoFocus(false)
  budgetBox:SetNumeric(true)
  budgetBox:SetText(tostring(math.floor((MF:Setting("budget") or 0) / 10000)))
  budgetBox:SetScript("OnEnterPressed", function(self)
    MF:SetSetting("budget", (tonumber(self:GetText()) or 0) * 10000)
    self:ClearFocus()
    UI:Refresh()
  end)
  budgetBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

  -- 持有量提示行：当前青睐 / 合计目标 / 背包板条箱（银行不计）
  holdingsText = bottom:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  holdingsText:SetPoint("TOPLEFT", 4, -32)
  holdingsText:SetPoint("TOPRIGHT", -292, -32)
  holdingsText:SetJustifyH("LEFT")
  holdingsText:SetText("")

  local function makeToggle(parent, label, tip, getter, setter)    local btn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    btn:SetSize(104, 22)
    local function refresh()
      btn:SetText(label .. (getter() and "：开" or "：关"))
    end
    btn.refresh = refresh
    btn:SetScript("OnClick", function()
      setter(not getter())
      refresh()
    end)
    btn:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(tip, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    refresh()
    return btn
  end

  onlyUsableBtn = makeToggle(bottom, "仅可用", "只显示当前等级可用的箱子；关掉后锁定箱子会灰色显示在底部",
    function() return MF:Setting("onlyUsable") end,
    function(v) MF:SetSetting("onlyUsable", v) end)
  onlyUsableBtn:SetPoint("LEFT", budgetBox, "RIGHT", 16, 0)
  onlyUsableBtn:SetScript("OnClick", function(self)
    MF:SetSetting("onlyUsable", not MF:Setting("onlyUsable"))
    self.refresh()
    UI:Refresh()
  end)

  -- 背包抵扣勾选框（自绘，12.x 无 UICheckBoxTemplate）
  local function makeBagCheck(parent, label, tip, settingKey, width)
    local cb = CreateFrame("Button", nil, parent)
    cb:SetSize(width or 132, 18)
    cb.box = cb:CreateTexture(nil, "BACKGROUND")
    cb.box:SetSize(14, 14)
    cb.box:SetPoint("LEFT", 0, 0)
    cb.box:SetColorTexture(0.10, 0.10, 0.12, 1)
    cb.border = cb:CreateTexture(nil, "OVERLAY")
    cb.border:SetSize(16, 16)
    cb.border:SetPoint("CENTER", cb.box, "CENTER")
    cb.border:SetColorTexture(0.4, 0.4, 0.45, 1)
    cb.check = cb:CreateTexture(nil, "OVERLAY", nil, 2)
    cb.check:SetSize(10, 10)
    cb.check:SetPoint("CENTER", cb.box, "CENTER")
    cb.check:SetColorTexture(0.25, 0.9, 0.45, 1)
    cb.text = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cb.text:SetPoint("LEFT", 22, 0)
    cb.text:SetJustifyH("LEFT")
    cb.text:SetText(label)
    cb.text:SetTextColor(0.9, 0.9, 0.9)
    local function refresh()
      cb.check:SetShown(MF:Setting(settingKey) and true or false)
    end
    cb.refresh = refresh
    cb:SetScript("OnClick", function()
      MF:SetSetting(settingKey, not MF:Setting(settingKey))
      refresh()
      UI:Refresh()
    end)
    cb:SetScript("OnEnter", function(self)
      self.text:SetTextColor(1, 0.9, 0.4)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(tip, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    cb:SetScript("OnLeave", function(self)
      self.text:SetTextColor(0.9, 0.9, 0.9)
      GameTooltip:Hide()
    end)
    refresh()
    return cb
  end

  bagCrateCheck = makeBagCheck(bottom, "使用背包中的板条箱",
    "计算和采购时，把背包里已有的板条箱当作已拥有：只花材料钱，不再买箱子。银行里的不算。",
    "useBagCrates", 132)
  bagMatCheck = makeBagCheck(bottom, "使用背包中的材料",
    "计算和采购时，先用背包里已有的材料（布/皮/矿等），只买不够的部分。",
    "useBagMaterials", 120)
  bagCrateCheck:SetPoint("TOPRIGHT", bagMatCheck, "TOPLEFT", -10, 0)
  bagMatCheck:SetPoint("TOPRIGHT", bottom, "TOPRIGHT", -4, -30)

  listButton = CreateFrame("Button", nil, bottom, "UIPanelButtonTemplate")
  listButton:SetSize(170, 24)
  listButton:SetPoint("TOPRIGHT", -4, 0)
  listButton:SetText("生成 Auctionator 清单")
  listButton:SetScript("OnClick", function() MF.Purchase:CreateShoppingList() end)

  buyButton = CreateFrame("Button", nil, bottom, "UIPanelButtonTemplate")
  buyButton:SetSize(120, 24)
  buyButton:SetPoint("RIGHT", listButton, "LEFT", -8, 0)
  buyButton:SetText("一键购买")
  buyButton:SetScript("OnClick", function() MF.Purchase:Start() end)
  buyButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("一键购买")
    GameTooltip:AddLine("真实下单，点击后先弹金额确认框。", 1, 1, 1, true)
    GameTooltip:AddLine(("扫描后单项涨价 ≤ %.0f%% 自动继续；超出会暂停并二次确认。"):format(
      tonumber(MF:Setting("priceTolerancePercent")) or 5), 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  buyButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

  planText = bottom:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  planText:SetPoint("TOPLEFT", 4, -52)
  planText:SetPoint("BOTTOMRIGHT", 4, 4)
  planText:SetJustifyH("LEFT")
  planText:SetJustifyV("TOP")

  -- ===== 高级页 =====
  advPanel = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  advPanel:SetSize(FRAME_WIDTH - 32, 360)
  advPanel:SetPoint("TOPLEFT", 16, -146)
  advPanel:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
  })
  advPanel:SetBackdropColor(0.05, 0.05, 0.06, 1)
  advPanel:SetBackdropBorderColor(0.35, 0.35, 0.4, 1)
  advPanel:Hide()

  local advTitle = advPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  advTitle:SetPoint("TOPLEFT", 12, -10)
  advTitle:SetText("|cffffff00扫描与价格选项|r")

  -- 自定义勾选框（12.x 没有 UICheckBoxTemplate，这里用纯贴图自绘）
  local function makeCheckbox(parent, label, getter, setter, tip)
    local cb = CreateFrame("Button", nil, parent)
    cb:SetHeight(26)
    cb:SetWidth(760)
    cb.frame = cb:CreateTexture(nil, "BACKGROUND")
    cb.frame:SetSize(20, 20)
    cb.frame:SetColorTexture(0.32, 0.32, 0.38, 1)
    cb.bg = cb:CreateTexture(nil, "ARTWORK")
    cb.bg:SetSize(18, 18)
    cb.bg:SetPoint("CENTER", cb.frame, "CENTER")
    cb.bg:SetColorTexture(0.10, 0.10, 0.12, 1)
    cb.check = cb:CreateTexture(nil, "OVERLAY", nil, 2)
    cb.check:SetSize(11, 11)
    cb.check:SetPoint("CENTER", cb.bg, "CENTER")
    cb.check:SetColorTexture(0.25, 0.9, 0.45, 1)
    cb.text = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cb.text:SetPoint("LEFT", 28, 0)
    cb.text:SetJustifyH("LEFT")
    cb.text:SetText(label)
    cb.text:SetTextColor(0.9, 0.9, 0.9)
    local function refresh()
      cb.check:SetShown(getter() and true or false)
    end
    cb.refresh = refresh
    cb:SetScript("OnClick", function()
      setter(not getter())
      refresh()
    end)
    cb:SetScript("OnEnter", function(self)
      self.text:SetTextColor(1, 0.9, 0.4)
      if tip then
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(tip, 1, 1, 1, true)
        GameTooltip:Show()
      end
    end)
    cb:SetScript("OnLeave", function(self)
      self.text:SetTextColor(0.9, 0.9, 0.9)
      GameTooltip:Hide()
    end)
    refresh()
    return cb
  end

  adv.fullCheck = makeCheckbox(advPanel,
    "全量扫描：30 个箱子（含未解锁）+ 96 种材料（约 126 次查询，1–2 分钟）",
    function() return MF:Setting("scanFull") end,
    function(v) MF:SetSetting("scanFull", v) end,
    "开启后无论等级都扫描所有箱子与材料，适合提前囤货/观察未解锁档位行情")
  adv.fullCheck:SetPoint("TOPLEFT", 12, -40)

  adv.onlyUsableCheck = makeCheckbox(advPanel,
    "智能扫描时只查当前等级可用的箱子（推荐，省查询次数）",
    function() return MF:Setting("scanOnlyUsable") end,
    function(v) MF:SetSetting("scanOnlyUsable", v) end,
    "关闭后智能扫描也会扫全部箱子，但材料仍只扫在售箱子需要的")
  adv.onlyUsableCheck:SetPoint("TOPLEFT", 12, -70)

  adv.priceSourceBtn = CreateFrame("Button", nil, advPanel, "UIPanelButtonTemplate")
  adv.priceSourceBtn:SetSize(260, 24)
  adv.priceSourceBtn:SetPoint("TOPLEFT", 12, -100)
  adv.priceSourceBtn:SetText("价格来源：实时扫描")
  adv.priceSourceBtn:SetScript("OnClick", function()
    MF:SetSetting("priceSource", MF:Setting("priceSource") == "auctionator" and "scan" or "auctionator")
    UI:RefreshAdvanced()
    UI:Refresh()
  end)

  local delayLabel = advPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  delayLabel:SetPoint("TOPLEFT", 12, -134)
  delayLabel:SetText("扫描间隔（秒）：")
  adv.delayBox = CreateFrame("EditBox", nil, advPanel, "InputBoxTemplate")
  adv.delayBox:SetSize(60, 20)
  adv.delayBox:SetPoint("LEFT", delayLabel, "RIGHT", 4, 0)
  adv.delayBox:SetAutoFocus(false)
  adv.delayBox:SetNumeric(false)
  adv.delayBox:SetMaxLetters(5)
  adv.delayBox:SetScript("OnEnterPressed", function(self)
    local v = tonumber(self:GetText())
    if v and v >= 0.2 then MF:SetSetting("scanDelay", v) end
    self:ClearFocus()
    UI:RefreshAdvanced()
  end)
  adv.delayBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

  local ttlLabel = advPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  ttlLabel:SetPoint("TOPLEFT", 300, -134)
  ttlLabel:SetText("价格缓存有效期（秒）：")
  adv.ttlBox = CreateFrame("EditBox", nil, advPanel, "InputBoxTemplate")
  adv.ttlBox:SetSize(60, 20)
  adv.ttlBox:SetPoint("LEFT", ttlLabel, "RIGHT", 4, 0)
  adv.ttlBox:SetAutoFocus(false)
  adv.ttlBox:SetNumeric(true)
  adv.ttlBox:SetScript("OnEnterPressed", function(self)
    local v = tonumber(self:GetText())
    if v and v >= 0 then MF:SetSetting("scanCacheTTL", v) end
    self:ClearFocus()
    UI:RefreshAdvanced()
  end)
  adv.ttlBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

  adv.clearCacheBtn = CreateFrame("Button", nil, advPanel, "UIPanelButtonTemplate")
  adv.clearCacheBtn:SetSize(150, 24)
  adv.clearCacheBtn:SetPoint("TOPLEFT", 12, -238)
  adv.clearCacheBtn:SetText("清空价格缓存")

  adv.diagButton = CreateFrame("Button", nil, advPanel, "UIPanelButtonTemplate")
  adv.diagButton:SetSize(150, 24)
  adv.diagButton:SetPoint("LEFT", adv.clearCacheBtn, "RIGHT", 8, 0)
  adv.diagButton:SetText("输出环境诊断")
  adv.diagButton:SetScript("OnClick", function()
    if MF.Diagnostics then MF.Diagnostics.Run() end
  end)
  adv.clearCacheBtn:SetScript("OnClick", function()
    MF.db.prices = {}
    MF.Prices.cache = {}
    MF.db.lastScan = 0
    MF.Prices:Init()
    UI:RefreshAdvanced()
    UI:Refresh()
    MF:Print("价格缓存已清空。")
  end)

  local tolLabel = advPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  tolLabel:SetPoint("TOPLEFT", 12, -162)
  tolLabel:SetText("涨价容忍（%）：")
  adv.tolBox = CreateFrame("EditBox", nil, advPanel, "InputBoxTemplate")
  adv.tolBox:SetSize(60, 20)
  adv.tolBox:SetPoint("LEFT", tolLabel, "RIGHT", 4, 0)
  adv.tolBox:SetAutoFocus(false)
  adv.tolBox:SetNumeric(true)
  adv.tolBox:SetScript("OnEnterPressed", function(self)
    local v = tonumber(self:GetText())
    if v and v >= 0 and v <= 50 then MF:SetSetting("priceTolerancePercent", v) end
    self:ClearFocus()
    UI:RefreshAdvanced()
  end)
  adv.tolBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

  -- 取价深度：材料与箱子分开（单独一行 + 文字说明）
  local depthMatLabel = advPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  depthMatLabel:SetPoint("TOPLEFT", 12, -180)
  depthMatLabel:SetText("材料取价深度（件）：")
  adv.matDepthBox = CreateFrame("EditBox", nil, advPanel, "InputBoxTemplate")
  adv.matDepthBox:SetSize(60, 20)
  adv.matDepthBox:SetPoint("LEFT", depthMatLabel, "RIGHT", 4, 0)
  adv.matDepthBox:SetAutoFocus(false)
  adv.matDepthBox:SetNumeric(true)
  adv.matDepthBox:SetScript("OnEnterPressed", function(self)
    local v = tonumber(self:GetText())
    if v and v >= 0 then MF:SetSetting("scanDepthMaterials", math.floor(v)) end
    self:ClearFocus()
    UI:RefreshAdvanced()
  end)
  adv.matDepthBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

  local depthCrateLabel = advPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  depthCrateLabel:SetPoint("TOPLEFT", 300, -180)
  depthCrateLabel:SetText("板条箱取价深度（件）：")
  adv.crateDepthBox = CreateFrame("EditBox", nil, advPanel, "InputBoxTemplate")
  adv.crateDepthBox:SetSize(60, 20)
  adv.crateDepthBox:SetPoint("LEFT", depthCrateLabel, "RIGHT", 4, 0)
  adv.crateDepthBox:SetAutoFocus(false)
  adv.crateDepthBox:SetNumeric(true)
  adv.crateDepthBox:SetScript("OnEnterPressed", function(self)
    local v = tonumber(self:GetText())
    if v and v >= 0 then MF:SetSetting("scanDepthCrates", math.floor(v)) end
    self:ClearFocus()
    UI:RefreshAdvanced()
  end)
  adv.crateDepthBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

  adv.depthHint = advPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  adv.depthHint:SetPoint("TOPLEFT", 12, -204)
  adv.depthHint:SetWidth(880)
  adv.depthHint:SetJustifyH("LEFT")
  adv.depthHint:SetTextColor(0.55, 0.55, 0.55)
  adv.depthHint:SetText("取价深度 = 挂单按单价排序后，取「买够第 N 件时所在档位的单价」估价；"
    .. "1 件 99 铜的钓鱼单不会拉低整条价格，真有大量低价抛售则会累计计入。"
    .. "0 = 用最低价；不足 N 件时取可见最贵价（保守）。")

  adv.strategyLabel = advPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  adv.strategyLabel:SetPoint("TOPLEFT", 12, -272)
  adv.strategyLabel:SetJustifyH("LEFT")
  adv.strategyLabel:SetWidth(880)

  adv.cacheLabel = advPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  adv.cacheLabel:SetPoint("TOPLEFT", 12, -292)
  adv.cacheLabel:SetJustifyH("LEFT")
  adv.cacheLabel:SetWidth(880)

  adv.euiLabel = advPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  adv.euiLabel:SetPoint("TOPLEFT", 12, -312)
  adv.euiLabel:SetJustifyH("LEFT")
  adv.euiLabel:SetWidth(880)

  local hint = advPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  hint:SetPoint("TOPLEFT", 12, -332)
  hint:SetJustifyH("LEFT")
  hint:SetWidth(880)
  hint:SetTextColor(0.55, 0.55, 0.55)
  hint:SetText("说明：智能扫描 = 先扫箱子，再只扫\"在售箱子\"实际用得到的材料；全量扫描 = 所有箱子 + 所有材料。"
    .. "两者都受服务器限频（约 100 次搜索/分钟）保护，间隔过小会被自动退避。")

  -- 暴露控件
  frame.title = title
  frame.close = close
  frame.statusText, frame.statusLeft, frame.statusRight = statusText, statusLeft, statusRight
  diagButton = adv.diagButton
  frame.scanButton, frame.diagButton = scanButton, diagButton
  frame.buyButton, frame.listButton = buyButton, listButton
  frame.targetBox, frame.budgetBox = targetBox, budgetBox
  frame.targetLabel, frame.budgetLabel = targetLabel, budgetLabel
  frame.onlyUsableToggle = onlyUsableBtn
  frame.bagCrateCheck, frame.bagMatCheck = bagCrateCheck, bagMatCheck
  frame.detailPanel, frame.detailText, frame.planText = detailPanel, detailText, planText
  frame.progressBar = progressBar
  frame.scroll = scroll
  frame.headerBar = headerBar
  frame.bottom = bottom
  frame.advPanel = advPanel
  frame.adv = adv

  if MF.ApplyEUISkin then MF:ApplyEUISkin(MF.euiSkin) end

  frame:RegisterEvent("AUCTION_HOUSE_SHOW")
  frame:RegisterEvent("AUCTION_HOUSE_CLOSED")
  frame:RegisterEvent("PLAYER_LEVEL_UP")
  frame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LEVEL_UP" then
      -- 升级解锁新箱子档位，自动重算
      UI:Refresh()
    else
      -- 直接按事件判定，避免 AUCTION_HOUSE_CLOSED 触发时窗口尚未隐藏导致状态滞后
      UI:SetAHStatus(event == "AUCTION_HOUSE_SHOW")
    end
  end)

  selectedCrateID = nil
  frame:SetScript("OnShow", function() UI:SetTab(UI.activeTab or "main") end)
  frame:Hide()
end

function UI:Toggle()
  if not frame then self:Create() end
  if frame:IsShown() then
    frame:Hide()
  else
    frame:Show()
  end
end

function UI:IsCreated()
  return frame ~= nil
end

function UI:Show()
  if not frame then self:Create() end
  frame:Show()
end
