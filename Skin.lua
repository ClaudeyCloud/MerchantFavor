-- Skin.lua: 可选接入 EllesmereUI (EUI) 的第三方皮肤 API。
--
-- 官方入口：EllesmereUI.RegisterSkin(name, function(S) ... end)
-- 回调由 EllesmereUIBlizzardSkin 在 PLAYER_LOGIN 派发；未装 EUI / 未启用该子插件 /
-- 用户在 EUI 设置里关掉"美化第三方插件"时，回调不触发 → 保持本插件自带皮肤，零影响。

local addonName, MF = ...

MF.euiSkin = nil
MF.euiSkinApplied = false
MF._euiLooksHooked = false

local function has(S, name)
  return type(S) == "table" and type(S[name]) == "function"
end

function MF:ApplyEUISkin(S)
  S = S or self.euiSkin
  local f = _G.MerchantFavorFrame
  if not S or not f then return end
  self.euiSkin = S

  local ok, err = pcall(function()
    -- 1) 主窗口：Shell 不会清 SetBackdrop，必须先清掉，否则边框叠加
    if has(S, "Shell") then
      f:SetBackdrop(nil)
      S.Shell(f)
    end

    -- 2) EUI 的 Shell 自带 25px 顶栏，标题/关闭按钮移到顶栏中心
    if f.title then
      f.title:ClearAllPoints()
      f.title:SetPoint("CENTER", f, "TOP", 0, -12.5)
      if has(S, "Font") then S.Font(f.title) end
    end
    if f.close then
      f.close:ClearAllPoints()
      f.close:SetPoint("CENTER", f, "TOPRIGHT", -15, -12.5)
      if has(S, "CloseButton") then S.CloseButton(f.close) end
    end

    -- 3) 按钮
    for _, b in ipairs({
      f.scanButton, f.recalcButton, f.diagButton, f.buyButton, f.listButton,
      f.onlyUsableToggle, f.dryRunToggle,
    }) do
      if b then
        if has(S, "Button") then S.Button(b) end
        if has(S, "StateButtonLabel") then S.StateButtonLabel(b) end
        if has(S, "Font") and b.GetFontString then
          local fs = b:GetFontString()
          if fs then S.Font(fs) end
        end
      end
    end

    -- 4) 输入框
    if has(S, "EditBox") then
      if f.targetBox then S.EditBox(f.targetBox, { padInput = true }) end
      if f.budgetBox then S.EditBox(f.budgetBox, { padInput = true }) end
    end

    -- 5) 自由排版的文本（排行榜列宽固定，不换字体以免截断）
    if has(S, "Font") then
      for _, fs in ipairs({ f.statusText, f.statusLeft, f.statusRight, f.detailText, f.planText }) do
        if fs then S.Font(fs) end
      end
    end

    -- 6) 滚动条
    if f.scroll and has(S, "ScrollBar") then
      local sb = f.scroll.ScrollBar
      if not sb and f.scroll.GetName then
        local n = f.scroll:GetName()
        if n then sb = _G[n .. "ScrollBar"] end
      end
      if sb then S.ScrollBar(sb) end
    end

    -- 7) 右侧详情面板（子面板用 Panel 而不是 Shell）
    if f.detailPanel then
      f.detailPanel:SetBackdrop(nil)
      if has(S, "Panel") then S.Panel(f.detailPanel) end
    end

    -- 7.5) 高级选项页 + 页签
    if f.advPanel then
      f.advPanel:SetBackdrop(nil)
      if has(S, "Panel") then S.Panel(f.advPanel) end
    end
    if f.tabs then
      for _, b in pairs(f.tabs) do
        if has(S, "Button") then S.Button(b) end
        if has(S, "Font") and b.text then S.Font(b.text) end
      end
    end
    if f.adv then
      for _, fs in ipairs({ f.adv.strategyLabel, f.adv.cacheLabel, f.adv.euiLabel }) do
        if fs then S.Font(fs) end
      end
      for _, cb in ipairs({ f.adv.fullCheck, f.adv.onlyUsableCheck }) do
        if cb and cb.text then S.Font(cb.text) end
      end
      for _, btn in ipairs({ f.adv.priceSourceBtn, f.adv.clearCacheBtn }) do
        if btn then
          if has(S, "Button") then S.Button(btn) end
          if has(S, "Font") and btn.GetFontString then S.Font(btn:GetFontString()) end
        end
      end
      for _, eb in ipairs({ f.adv.delayBox, f.adv.ttlBox }) do
        if eb and has(S, "EditBox") then S.EditBox(eb, { padInput = true }) end
      end
    end

    -- 8) 选中行颜色跟随 EUI 强调色
    if MF.UI and MF.UI.TintSelection then MF.UI:TintSelection(S) end
    if has(S, "OnLooksChanged") and not self._euiLooksHooked then
      self._euiLooksHooked = true
      S.OnLooksChanged(function()
        if MF.UI and MF.UI.TintSelection then MF.UI:TintSelection(S) end
      end)
    end
  end)

  if ok then
    self.euiSkinApplied = true
    MF:Debug("EUI skin applied (apiVersion=" .. tostring(S.apiVersion) .. ")")
  else
    MF:Print("|cffffaa00EUI 皮肤应用失败：" .. tostring(err) .. "|r")
  end
end

function MF:GetEUISkinState()
  if self.euiSkin and self.euiSkinApplied then
    return ("EUI 皮肤已接入（apiVersion=%s）"):format(tostring(self.euiSkin.apiVersion))
  end
  if _G.EllesmereUI and _G.EllesmereUI.RegisterSkin then
    return "检测到 EllesmereUI，但皮肤回调尚未触发：请确认启用了 EllesmereUIBlizzardSkin，且 EUI 设置里「美化第三方插件」为开启状态。"
  end
  return "未安装 EllesmereUI，使用自带皮肤。"
end

if _G.EllesmereUI and _G.EllesmereUI.RegisterSkin then
  local ok = pcall(_G.EllesmereUI.RegisterSkin, "MerchantFavor", function(S)
    MF.euiSkin = S
    MF:ApplyEUISkin(S)
  end)
  MF.euiRegistered = ok
end
