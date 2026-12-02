-- UI.lua: 主界面（排行、材料明细、采购方案、设置）。

local addonName, MF = ...

local UI = {}
MF.UI = UI

local ROW_HEIGHT = 22
local MAX_ROWS = 40
local FRAME_WIDTH = 860
local FRAME_HEIGHT = 620

local frame
local rows = {}
local statusText
local scanButton, recalcButton, diagButton, listButton, buyButton
local targetBox, budgetBox
local onlyUsableCheck, dryRunCheck
local progressBar
local detailText, planText
local selectedCrateID

local function ensureDB()
  return MF.db
end

local function trimCrateName(name)
  return (name:gsub("^遭劫的板条箱：", ""))
end

local function makeRow(parent, index)
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(FRAME_WIDTH - 440, ROW_HEIGHT)
  row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)

  row.bg = row:CreateTexture(nil, "BACKGROUND")
  row.bg:SetAllPoints()
  row.bg:SetColorTexture(1, 1, 1, index % 2 == 0 and 0.04 or 0.02)

  row.sel = row:CreateTexture(nil, "BACKGROUND")
  row.sel:SetAllPoints()
  row.sel:SetColorTexture(0.2, 0.8, 0.4, 0.25)
  row.sel:Hide()

  row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.name:SetPoint("LEFT", 4, 0)
  row.name:SetWidth(176)
  row.name:SetJustifyH("LEFT")

  row.favor = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.favor:SetPoint("LEFT", 186, 0)
  row.favor:SetWidth(36)
  row.favor:SetJustifyH("RIGHT")

  row.total = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.total:SetPoint("LEFT", 226, 0)
  row.total:SetWidth(64)
  row.total:SetJustifyH("RIGHT")

  row.gpf = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.gpf:SetPoint("LEFT", 294, 0)
  row.gpf:SetWidth(64)
  row.gpf:SetJustifyH("RIGHT")

  row.qty = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.qty:SetPoint("LEFT", 362, 0)
  row.qty:SetWidth(44)
  row.qty:SetJustifyH("RIGHT")

  row:SetScript("OnClick", function(self)
    selectedCrateID = self.crateID
    UI:RenderRows()
    UI:RenderDetail()
  end)
  return row
end

local function formatGpf(row)
  if not row.valid then return "|cff888888" .. (row.reason or "-") .. "|r" end
  return MF.Util.Money(row.gpf, true)
end

function UI:RenderRows()
  local engine = MF.Engine
  if not engine then return end
  local showLocked = not MF:Setting("onlyUsable")
  local list = {}
  for _, r in ipairs(engine.rows or {}) do
    if r.usable or showLocked then list[#list + 1] = r end
  end
  for i = 1, MAX_ROWS do
    local row = rows[i]
    if row then
      local data = list[i]
      if data then
        row.crateID = data.crateID
        row.name:SetText(trimCrateName(data.crate.name))
        if not data.usable then
          row.name:SetTextColor(0.45, 0.45, 0.45)
          row.favor:SetText(tostring(data.favor) .. (data.favorEstimated and "?" or ""))
          row.favor:SetTextColor(0.45, 0.45, 0.45)
          row.total:SetText("|cff888888需要等级 " .. data.req .. "|r")
          row.total:SetTextColor(1, 1, 1)
          row.gpf:SetText("")
          row.qty:SetText("|cff888888锁|r")
        elseif data.valid then
          row.name:SetTextColor(1, 1, 1)
          row.favor:SetText(tostring(data.favor) .. (data.favorEstimated and "?" or ""))
          row.total:SetText(MF.Util.Money(data.total, true))
          row.gpf:SetText(MF.Util.Money(data.gpf, true))
          row.qty:SetText(data.crateQty > 0 and tostring(data.crateQty) or "-")
          row.favor:SetTextColor(0.9, 0.9, 0.4)
          row.total:SetTextColor(1, 0.82, 0)
          row.gpf:SetTextColor(0.6, 1, 0.6)
        else
          row.name:SetTextColor(0.6, 0.6, 0.6)
          row.favor:SetText(tostring(data.favor) .. (data.favorEstimated and "?" or ""))
          row.favor:SetTextColor(0.6, 0.6, 0.6)
          row.total:SetText("|cff888888" .. (data.reason or "-") .. "|r")
          row.gpf:SetText("")
          row.qty:SetText("")
        end
        row.sel:SetShown(selectedCrateID == data.crateID)
        row:Show()
      else
        row:Hide()
      end
    end
  end
  local content = frame.scrollChild
  if content then
    content:SetHeight(math.max(1, math.min(#list, MAX_ROWS)) * ROW_HEIGHT)
  end
end

function UI:GetSelectedRow()
  local engine = MF.Engine
  if not engine then return nil end
  for _, r in ipairs(engine.rows or {}) do
    if r.crateID == selectedCrateID then return r end
  end
  return nil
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
    row.crate.req,
    row.crate.quality == 1 and "白色" or "绿色",
    row.favor, row.favorEstimated and "（估算）" or "")
  if not row.usable then
    lines[#lines + 1] = " "
    lines[#lines + 1] = ("|cffff5555当前角色 %d 级，无法使用此箱子（需要 %d 级）。|r"):format(
      UnitLevel("player") or 0, row.req)
    detailText:SetText(table.concat(lines, "\n"))
    return
  end
  lines[#lines + 1] = "箱子单价：" .. (row.crateUnit and MF.Util.Money(row.crateUnit, true) or "|cffff5555无价格|r")
    .. "   可购：" .. (row.crateQty > 0 and row.crateQty or "?")
  lines[#lines + 1] = " "
  lines[#lines + 1] = "|cffffff00可选材料组合（按总成本排序）：|r"

  local opts = {}
  for _, o in ipairs(row.options) do
    opts[#opts + 1] = o
  end
  table.sort(opts, function(a, b)
    if a.valid ~= b.valid then return a.valid end
    if a.valid then return a.total < b.total end
    return false
  end)

  for _, o in ipairs(opts) do
    if o.valid then
      local star = (o.index == row.bestIndex) and "|cff33ff99*|r " or "  "
      lines[#lines + 1] = ("%s%d×%s %s → %s"):format(
        star, o.qty, o.matName, MF.Util.Money(o.matUnit, true), MF.Util.Money(o.cost, true))
    else
      lines[#lines + 1] = ("  %d×%s |cffff5555缺价格|r"):format(o.qty, o.matName)
    end
  end
  if row.valid then
    lines[#lines + 1] = " "
    lines[#lines + 1] = ("|cff99ff99每点青睐 ≈ %s|r"):format(MF.Util.Money(row.gpf, true))
  end
  lines[#lines + 1] = " "
  lines[#lines + 1] = "|cff888888校准青睐值：/mf favor " .. row.crateID .. " <点数>|r"
  detailText:SetText(table.concat(lines, "\n"))
end

function UI:RenderPlan()
  local plan = MF.Engine:BuildPlan({ targetFavor = tonumber(targetBox:GetText()) or MF:Setting("targetFavor") })
  local lines = {}
  if not plan or not plan.entries or #plan.entries == 0 then
    lines[#lines + 1] = "|cffffaa00" .. (plan and plan.reason or "无法生成方案") .. "|r"
  else
    lines[#lines + 1] = ("Lv%d 可用：目标 %d 青睐 → 预计 %d 青睐，花费 %s"):format(
      UnitLevel("player") or 0, plan.target, plan.totalFavor, MF.Util.Money(plan.totalCost, true))
    for _, e in ipairs(plan.entries) do
      lines[#lines + 1] = ("%s ×%d（%s青睐）"):format(trimCrateName(e.crate.name), e.count, e.favor)
    end
    lines[#lines + 1] = "材料：" .. (#plan.materials) .. " 种"
  end
  planText:SetText(table.concat(lines, "\n"))
end

function UI:RefreshStatus()
  local parts = {}
  local src = MF:Setting("priceSource")
  local engine = MF.Engine
  local level = (engine and engine.playerLevel) or UnitLevel("player") or 0
  local usableCount = engine and engine.usableCount or 0
  local totalCount = engine and engine.totalCount or 0
  local hidden = totalCount - usableCount
  parts[#parts + 1] = ("|cff33ff99角色 Lv%d|r 可用 %d/%d 箱%s"):format(
    level, usableCount, totalCount,
    (hidden > 0 and not MF:Setting("onlyUsable")) and ("（含 %d 个锁）"):format(hidden) or "")
  parts[#parts + 1] = ("价格来源：%s"):format(src == "auctionator" and "Auctionator" or "实时扫描")
  local age = MF.Prices:LastScanAge()
  if age then
    parts[#parts + 1] = ("上次扫描：%s前"):format(
      age < 120 and (age .. "秒") or (math.floor(age / 60) .. "分钟"))
  else
    parts[#parts + 1] = "尚未扫描"
  end
  parts[#parts + 1] = MF.Prices:HasAuctionator() and "|cff99ff99Auctionator 已连接|r" or "|cffff8888未检测到 Auctionator|r"
  local cached = 0
  for _ in pairs(MF.Prices.cache or {}) do cached = cached + 1 end
  parts[#parts + 1] = ("缓存 %d 种（保存在 SavedVariables）"):format(cached)
  if MF.Scanner and MF.Scanner:IsAuctionHouseOpen() then
    parts[#parts + 1] = "|cff99ff99拍卖行已打开|r"
  else
    parts[#parts + 1] = "|cff888888拍卖行未打开|r"
  end
  statusText:SetText(table.concat(parts, "   "))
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
  frame.title = title

  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -8, -8)

  statusText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  statusText:SetPoint("TOPLEFT", 20, -42)
  statusText:SetPoint("TOPRIGHT", -20, -42)
  statusText:SetJustifyH("LEFT")

  scanButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  scanButton:SetSize(110, 24)
  scanButton:SetPoint("TOPLEFT", 20, -66)
  scanButton:SetText("扫描拍卖行")
  scanButton:RegisterForClicks("AnyUp")
  scanButton:SetScript("OnClick", function(self, button)
    if not MF.Scanner then return end
    local force = IsShiftKeyDown() and true or false
    if button == "RightButton" then
      MF.Scanner:Start({ mode = "full", force = force })
    else
      MF.Scanner:Start({ mode = "smart", force = force })
    end
  end)
  scanButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("扫描拍卖行")
    GameTooltip:AddLine("左键：智能扫描（先扫箱子，再只扫在售箱子需要的材料）", 1, 1, 1, true)
    GameTooltip:AddLine("右键：全量扫描 30 箱子 + 96 材料", 1, 1, 1, true)
    GameTooltip:AddLine("按住 Shift：忽略 5 分钟缓存强制刷新", 0.8, 0.8, 0.8, true)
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
  local pbBg = progressBar:CreateTexture(nil, "BACKGROUND")
  pbBg:SetAllPoints()
  pbBg:SetColorTexture(0.02, 0.02, 0.03, 1)
  progressBar:SetStatusBarColor(0.2, 0.8, 0.4)
  progressBar.text = progressBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  progressBar.text:SetPoint("CENTER")
  progressBar:Hide()

  -- 排行榜滚动区
  local scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
  scroll:SetSize(FRAME_WIDTH - 440, 340)
  scroll:SetPoint("TOPLEFT", 16, -96)
  frame.scroll = scroll

  local header = CreateFrame("Frame", nil, frame)
  header:SetSize(FRAME_WIDTH - 440, 18)
  header:SetPoint("BOTTOMLEFT", scroll, "TOPLEFT", 0, 4)
  local cols = {
    { "箱子", 4, 176, "LEFT" },
    { "青睐", 186, 36, "RIGHT" },
    { "总成本", 226, 64, "RIGHT" },
    { "金币/青睐", 294, 64, "RIGHT" },
    { "库存", 362, 44, "RIGHT" },
  }
  for _, c in ipairs(cols) do
    local fs = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetPoint("LEFT", c[2], 0)
    fs:SetWidth(c[3])
    fs:SetJustifyH(c[4])
    fs:SetText("|cffaaaaaa" .. c[1] .. "|r")
  end

  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(FRAME_WIDTH - 440, 1)
  scroll:SetScrollChild(content)
  frame.scrollChild = content

  for i = 1, MAX_ROWS do
    rows[i] = makeRow(content, i)
  end

  -- 详情
  local detailPanel = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  detailPanel:SetSize(FRAME_WIDTH - 440 - 24, 340)
  detailPanel:SetPoint("TOPRIGHT", -24, -96)
  detailPanel:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
  })
  detailPanel:SetBackdropColor(0.07, 0.07, 0.085, 1)
  detailPanel:SetBackdropBorderColor(0.35, 0.35, 0.4, 1)

  detailText = detailPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  detailText:SetPoint("TOPLEFT", 8, -8)
  detailText:SetPoint("BOTTOMRIGHT", -8, 8)
  detailText:SetJustifyH("LEFT")
  detailText:SetJustifyV("TOP")
  detailText:SetSpacing(2)

  -- 底部控制区
  local bottom = CreateFrame("Frame", nil, frame)
  bottom:SetPoint("BOTTOMLEFT", 16, 16)
  bottom:SetPoint("BOTTOMRIGHT", -16, 16)
  bottom:SetHeight(150)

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
  budgetLabel:SetText("预算（金，0=不限）：")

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

  -- 12.x 移除了 UICheckBoxTemplate，这里用普通按钮做开关，避免模板依赖
  local function makeToggle(parent, label, getter, setter)
    local btn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    btn:SetSize(120, 22)
    local function refresh()
      btn:SetText(label .. (getter() and "：开" or "：关"))
    end
    btn.refresh = refresh
    btn:SetScript("OnClick", function()
      setter(not getter())
      refresh()
    end)
    refresh()
    return btn
  end

  onlyUsableCheck = makeToggle(bottom, "仅可用箱子",
    function() return MF:Setting("onlyUsable") end,
    function(v) MF:SetSetting("onlyUsable", v) end)
  onlyUsableCheck:SetPoint("LEFT", budgetBox, "RIGHT", 16, 0)
  onlyUsableCheck:SetScript("OnClick", function(self)
    MF:SetSetting("onlyUsable", not MF:Setting("onlyUsable"))
    self.refresh()
    UI:Refresh()
  end)

  dryRunCheck = makeToggle(bottom, "演练模式",
    function() return MF:Setting("dryRun") end,
    function(v) MF:SetSetting("dryRun", v) end)
  dryRunCheck:SetPoint("LEFT", onlyUsableCheck, "RIGHT", 8, 0)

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
