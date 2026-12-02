-- UI.lua: 主界面（排行、材料明细、采购方案、设置）。
-- 全部不透明底色；金钱使用魔兽原生金/银/铜图标；列表可按列排序（默认金币/青睐）。

local addonName, MF = ...

local UI = {}
MF.UI = UI

local ROW_HEIGHT = 24
local MAX_ROWS = 40
local FRAME_WIDTH = 940
local FRAME_HEIGHT = 700
local LIST_WIDTH = 460

local frame
local rows = {}
local headers = {}
local statusText, statusLeft, statusRight
local scanButton, recalcButton, diagButton, listButton, buyButton
local targetBox, budgetBox
local onlyUsableBtn, dryRunBtn
local progressBar
local detailText, planText
local selectedCrateID

-- 排序状态：默认按 金币/青睐 升序（越便宜越靠前）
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

local function makeRow(parent, index)
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(LIST_WIDTH, ROW_HEIGHT)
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
      GameTooltip:AddLine(("可购箱子：%d"):format(data.crateQty or 0), 0.8, 0.8, 0.8)
      if data.crateSrc ~= "scan" then
        GameTooltip:AddLine("\n|cffffaa00箱子价格来自 Auctionator 价格库（参考，未必是当前最低一口价）。|r", 1, 1, 1, true)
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

-- 组装并排序当前应显示的列表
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
        row.name:SetText(trimCrateName(data.crate.name))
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

function UI:TintSelection(S)
  if not S or not S.GetAccentColor then return end
  local r, g, b = S.GetAccentColor()
  if not r then return end
  for _, row in pairs(rows) do
    if row.sel then row.sel:SetColorTexture(r, g, b, 0.22) end
  end
end

function UI:RenderDetail()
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
  local plan = MF.Engine:BuildPlan({ targetFavor = tonumber(targetBox:GetText()) or MF:Setting("targetFavor") })
  local lines = {}
  if not plan or not plan.entries or #plan.entries == 0 then
    lines[#lines + 1] = "|cffffaa00" .. (plan and plan.reason or "无法生成方案") .. "|r"
  else
    if plan.usingReference then
      lines[#lines + 1] = "|cffffaa00无实时扫描数据，方案使用 Auctionator 参考价，建议先 /mf scan|r"
    end
    lines[#lines + 1] = ("Lv%d 可用：目标 %d 青睐 → 预计 %d 青睐，花费 %s"):format(
      UnitLevel("player") or 0, plan.target, plan.totalFavor, MF.Util.Money(plan.totalCost))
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

  local ahOpen = MF.Scanner and MF.Scanner:IsAuctionHouseOpen()
  statusRight:SetText(ahOpen and "|cff99ff99拍卖行已打开|r" or "|cff888888拍卖行未打开|r")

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

function UI:Refresh()
  if not frame then return end
  MF.Engine:Recompute()
  self:RenderRows()
  self:RenderDetail()
  self:RenderPlan()
  self:RefreshStatus()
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
  title:SetPoint("TOP", 0, -16)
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

  scanButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  scanButton:SetSize(110, 24)
  scanButton:SetPoint("TOPLEFT", 20, -78)
  scanButton:SetText("扫描拍卖行")
  scanButton:RegisterForClicks("AnyUp")
  scanButton:SetScript("OnClick", function(self, button)
    if not MF.Scanner then return end
    local force = IsShiftKeyDown() and true or false
    MF.Scanner:Start({ mode = button == "RightButton" and "full" or "smart", force = force })
  end)
  scanButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("扫描拍卖行")
    GameTooltip:AddLine("左键：智能扫描（先箱子，再只扫在售箱子需要的材料）", 1, 1, 1, true)
    GameTooltip:AddLine("右键：全量扫描 30 箱子 + 96 材料", 1, 1, 1, true)
    GameTooltip:AddLine("Shift：忽略 5 分钟缓存强制刷新", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  scanButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

  recalcButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  recalcButton:SetSize(80, 24)
  recalcButton:SetPoint("LEFT", scanButton, "RIGHT", 8, 0)
  recalcButton:SetText("重新计算")
  recalcButton:SetScript("OnClick", function() UI:Refresh() end)

  diagButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  diagButton:SetSize(70, 24)
  diagButton:SetPoint("LEFT", recalcButton, "RIGHT", 8, 0)
  diagButton:SetText("诊断")
  diagButton:SetScript("OnClick", function()
    if MF.Diagnostics then MF.Diagnostics.Run() end
  end)

  progressBar = CreateFrame("StatusBar", nil, frame)
  progressBar:SetSize(240, 16)
  progressBar:SetPoint("LEFT", diagButton, "RIGHT", 12, 0)
  progressBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  progressBar:SetStatusBarColor(0.2, 0.8, 0.4)
  local pbBg = progressBar:CreateTexture(nil, "BACKGROUND")
  pbBg:SetAllPoints()
  pbBg:SetColorTexture(0.02, 0.02, 0.03, 1)
  progressBar.text = progressBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  progressBar.text:SetPoint("CENTER")
  progressBar:Hide()

  local scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
  scroll:SetSize(LIST_WIDTH, 350)
  scroll:SetPoint("TOPLEFT", 16, -142)
  frame.scroll = scroll

  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(LIST_WIDTH, 1)
  scroll:SetScrollChild(content)
  frame.scrollChild = content

  for i = 1, MAX_ROWS do
    rows[i] = makeRow(content, i)
  end

  -- 表头栏：固定高度、与行使用完全相同的列 x/宽度，保证对齐
  local headerBar = CreateFrame("Frame", nil, frame)
  headerBar:SetSize(LIST_WIDTH, 22)
  headerBar:SetPoint("TOPLEFT", 16, -116)
  local hbBg = headerBar:CreateTexture(nil, "BACKGROUND")
  hbBg:SetAllPoints()
  hbBg:SetColorTexture(0.09, 0.09, 0.11, 1)
  local hbLine = headerBar:CreateTexture(nil, "ARTWORK")
  hbLine:SetColorTexture(0.5, 0.42, 0.25, 0.9)
  hbLine:SetPoint("BOTTOMLEFT", 0, 0)
  hbLine:SetSize(LIST_WIDTH, 1)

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
  detailPanel:SetSize(FRAME_WIDTH - 16 - LIST_WIDTH - 32, 376)
  detailPanel:SetPoint("TOPRIGHT", -24, -116)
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
  detailText:SetPoint("BOTTOMRIGHT", -10, 10)
  detailText:SetJustifyH("LEFT")
  detailText:SetJustifyV("TOP")

  -- 底部控制区
  local bottom = CreateFrame("Frame", nil, frame)
  bottom:SetPoint("BOTTOMLEFT", 16, 16)
  bottom:SetPoint("BOTTOMRIGHT", -16, 16)
  bottom:SetHeight(160)

  local targetLabel = bottom:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  targetLabel:SetPoint("TOPLEFT", 4, 0)
  targetLabel:SetText("目标青睐：")

  targetBox = CreateFrame("EditBox", nil, bottom, "InputBoxTemplate")
  targetBox:SetSize(70, 20)
  targetBox:SetPoint("LEFT", targetLabel, "RIGHT", 4, 0)
  targetBox:SetAutoFocus(false)
  targetBox:SetNumeric(true)
  targetBox:SetText(tostring(MF:Setting("targetFavor") or 300))
  targetBox:SetScript("OnEnterPressed", function(self)
    MF:SetSetting("targetFavor", tonumber(self:GetText()) or 300)
    self:ClearFocus()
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

  local function makeToggle(parent, label, tip, getter, setter)
    local btn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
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

  dryRunBtn = makeToggle(bottom, "演练", "开启时只计算总价、不实际下单",
    function() return MF:Setting("dryRun") end,
    function(v) MF:SetSetting("dryRun", v) end)
  dryRunBtn:SetPoint("LEFT", onlyUsableBtn, "RIGHT", 8, 0)

  listButton = CreateFrame("Button", nil, bottom, "UIPanelButtonTemplate")
  listButton:SetSize(150, 24)
  listButton:SetPoint("TOPRIGHT", -4, 0)
  listButton:SetText("生成 Auctionator 清单")
  listButton:SetScript("OnClick", function() MF.Purchase:CreateShoppingList() end)

  buyButton = CreateFrame("Button", nil, bottom, "UIPanelButtonTemplate")
  buyButton:SetSize(110, 24)
  buyButton:SetPoint("RIGHT", listButton, "LEFT", -8, 0)
  buyButton:SetText("一键购买")
  buyButton:SetScript("OnClick", function() MF.Purchase:Start() end)

  planText = bottom:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  planText:SetPoint("TOPLEFT", 4, -32)
  planText:SetPoint("BOTTOMRIGHT", 4, 4)
  planText:SetJustifyH("LEFT")
  planText:SetJustifyV("TOP")

  -- 暴露控件，供可选 EUI 皮肤使用
  frame.title = title
  frame.close = close
  frame.statusText, frame.statusLeft, frame.statusRight = statusText, statusLeft, statusRight
  frame.scanButton, frame.recalcButton, frame.diagButton = scanButton, recalcButton, diagButton
  frame.buyButton, frame.listButton = buyButton, listButton
  frame.targetBox, frame.budgetBox = targetBox, budgetBox
  frame.targetLabel, frame.budgetLabel = targetLabel, budgetLabel
  frame.onlyUsableToggle, frame.dryRunToggle = onlyUsableBtn, dryRunBtn
  frame.detailPanel, frame.detailText, frame.planText = detailPanel, detailText, planText
  frame.progressBar = progressBar
  frame.scroll = scroll
  frame.headerBar = headerBar
  if MF.ApplyEUISkin then MF:ApplyEUISkin(MF.euiSkin) end

  selectedCrateID = nil
  frame:SetScript("OnShow", function() UI:Refresh() end)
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

function UI:Show()
  if not frame then self:Create() end
  frame:Show()
end
