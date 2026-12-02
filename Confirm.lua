-- Confirm.lua: 轻量确认框（一键购买的钱款二次确认）。
-- 自带深色不透明底与全屏遮罩，不依赖 StaticPopup；Esc 等同「取消」。
-- 用法：
--   MF.Confirm:Ask{
--     title = "标题",
--     lines = { "第一行", { text = "红色一行", color = { 1, 0.4, 0.4 } } },
--     buttons = { { text = "确认", onClick = fn }, { text = "取消" } },  -- 左 -> 右
--     onCancel = fn,
--   }
-- 最后一个按钮不给 onClick 即视为取消；Esc / 遮罩点击不会误触。

local addonName, MF = ...

local Confirm = {}
MF.Confirm = Confirm

local WIDTH      = 500
local PAD        = 18
local TITLE_H    = 26
local LINE_GAP   = 6
local BUTTON_H   = 24
local BUTTON_GAP = 8

local frame
local overlay
local pool       = {}   -- 行 FontString 池
local btnPool    = {}   -- 按钮池
local current    -- 当前对话框参数
local answered   -- 是否已通过按钮给出答案（区分 Esc/外因关闭）

local WHITE = { 0.92, 0.92, 0.92 }
local RED   = { 1.00, 0.42, 0.42 }
local GOLD  = { 1.00, 0.85, 0.35 }
local GREY  = { 0.62, 0.62, 0.62 }

-- ===== 建框 =====
local function createFrame()
  local f = CreateFrame("Frame", "MerchantFavorConfirm", UIParent, "BackdropTemplate")
  f:SetSize(WIDTH, 200)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
  f:SetFrameStrata("FULLSCREEN_DIALOG")
  f:SetFrameLevel(20)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  f:SetBackdrop({
    bgFile   = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
  })
  f:SetBackdropColor(0.055, 0.055, 0.065, 1)
  f:SetBackdropBorderColor(0.62, 0.50, 0.18, 1)

  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  f.title:SetPoint("TOPLEFT", PAD, -PAD)
  f.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])

  -- 全屏遮罩：必须是独立 frame（不能是 f 的子 frame——子 frame 永远绘制在父 frame 之上，
  -- 会盖住对话框内容并吞掉按钮点击，表现为“全屏压黑 + 空白小窗”）
  overlay = CreateFrame("Frame", nil, UIParent)
  overlay:SetAllPoints(UIParent)
  overlay:SetFrameStrata("FULLSCREEN")
  overlay:SetFrameLevel(1)
  overlay:EnableMouse(true)
  overlay:Hide()
  local bg = overlay:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0, 0, 0, 0.45)

  -- 点遮罩不关闭：强制用户明确选择
  overlay:SetScript("OnMouseDown", function() end)

  f:SetScript("OnHide", function()
    if overlay then overlay:Hide() end
    local opts = current
    current = nil
    if opts and not answered and opts.onCancel then
      opts.onCancel()
    end
    answered = false
  end)

  -- Esc 关闭（OnHide 里会当作取消）
  table.insert(UISpecialFrames, "MerchantFavorConfirm")

  frame = f
  return f
end

local function getButton(index)
  local b = btnPool[index]
  if b then return b end
  b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  b:SetHeight(BUTTON_H)
  b:SetScript("OnClick", function(self)
    local action = self.action
    local opts = current
    answered = true
    frame:Hide()
    if action and action.onClick then
      action.onClick()
    elseif opts and opts.onCancel then
      opts.onCancel()
    end
  end)
  btnPool[index] = b
  return b
end

local function layout(opts)
  local textWidth = WIDTH - PAD * 2
  local used = TITLE_H
  local lines = opts.lines or {}

  for i = 1, #lines do
    local fs = pool[i]
    if not fs then
      fs = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
      pool[i] = fs
    end
    local line = lines[i]
    local text, color
    if type(line) == "table" then
      text, color = line.text, line.color
    else
      text, color = line, nil
    end
    color = color or WHITE
    fs:SetWidth(textWidth)
    fs:SetJustifyH("LEFT")
    fs:SetText(text or "")
    fs:SetTextColor(color[1], color[2], color[3])
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", PAD, -(PAD + used))
    fs:Show()
    local h = fs:GetStringHeight() or 0
    if h <= 0 then h = 14 end
    used = used + h + LINE_GAP
  end

  for i = #lines + 1, #pool do
    pool[i]:Hide()
  end

  local shown = opts.buttons or {}
  local x = -PAD
  for i = #shown, 1, -1 do
    local spec = shown[i]
    local b = getButton(i)
    b.action = spec
    b:SetText(spec.text or "确定")
    local tw = 0
    local fs = b:GetFontString()
    if fs then tw = fs:GetStringWidth() or 0 end
    b:SetWidth(math.max(112, tw + 28))
    b:ClearAllPoints()
    b:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", x, PAD)
    b:Show()
    x = x - b:GetWidth() - BUTTON_GAP
  end

  for i = #shown + 1, #btnPool do
    btnPool[i]:Hide()
  end

  local height = PAD + used + 10 + BUTTON_H + PAD
  frame:SetHeight(height)
end

-- ===== 对外接口 =====
-- 提前建好窗口：避免“第一次创建/第一次显示”与后续状态不一致
function Confirm:Init()
  if not frame then
    createFrame()
  end
  return frame
end

function Confirm:Ask(opts)
  local f = frame or createFrame()
  if f:IsShown() then
    return false
  end
  opts = opts or {}
  current = opts
  answered = false
  f.title:SetText(opts.title or "确认")
  local ok, err = pcall(layout, opts)
  if not ok then
    MF:Print("|cffff5555确认框布局出错：" .. tostring(err) .. "|r")
    overlay:Hide()
    return false
  end
  f:Raise()
  if overlay then overlay:Show() end
  f:Show()
  f:Raise()
  if SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPEN then
    pcall(PlaySound, SOUNDKIT.IG_MAINMENU_OPEN)
  end
  return true
end

function Confirm:Close()
  if not frame then return end
  answered = true
  if overlay then overlay:Hide() end
  frame:Hide()
end

function Confirm:IsShown()
  return frame ~= nil and frame:IsShown()
end

-- 色调常量，供调用方复用
Confirm.COLOR = { white = WHITE, red = RED, gold = GOLD, grey = GREY }
