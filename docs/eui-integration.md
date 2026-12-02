# 接入 EllesmereUI (EUI) 皮肤体系 — 调研与方案

> 调研对象：本机 `E:\World of Warcraft\_forever_`（Interface 16001 / 1.60.1.71139，EUI 10.0.5）。
> 调研日期：2026-12-03。只做接口级调研，不复制 EUI 源码。
> 本文档是唯一产出，未改动 MerchantFavor 任何 `.lua` / `.toc`。

## 结论（先看这段）

**可用。EUI 有正式的第三方插件皮肤接口，而且是官方文档化、随插件发行的公共 API：**

```lua
EllesmereUI.RegisterSkin("MerchantFavor", function(S)          -- id 用文件夹名
    S.Shell(MyWindow)                                           -- 整套窗口背景 + 边框
    S.Button(MyWindow.ScanButton)
end)
```

- API 名：`EllesmereUI.RegisterSkin(name, applyFn)`，回调收到 facade 表 `S`（`S.apiVersion = 4`）。
- 官方开发者文档就在本机：`EllesmereUI\SKINNING_API.md`（随 EUI 发行，不用联网找）。
- 提供方是子插件 **`EllesmereUIBlizzardSkin`（"Blizzard Skins+"）**，本机 `AddOns.txt` 里为 enabled；它负责把回调分发出去并把 `S` 建在窗口皮肤引擎 `WSkin` 上。
- 本机账号 SavedVariables 里没有 `thirdPartySkinsOff`、也没有 `thirdPartySkinAddons` 屏蔽项 → **第三方美化总开关是默认开启状态**，注册即生效。
- 门控比 ElvUI 的 AddOnSkins 干净：只对"注册过的插件名"逐一开关，和 EUI 自己的窗口皮肤总开关、按 profile 的 kill switch 都解耦。

**唯一硬前提**：`EllesmereUIBlizzardSkin` 这个子插件必须启用。禁用后 `RegisterSkin` 仍能调用（父插件里有队列桩），但**永远不会触发回调，且没有任何正式 API 可查询**——属于"静默无皮肤"。

MerchantFavor 是自绘 `BackdropTemplate` 窗口，接入成本很低：一个回调 + 一次 `frame:SetBackdrop(nil)` + 一个 25px 顶栏标题重定位，代码约 40 行（不含注释）；不改现有布局逻辑。无 EUI 时自动跳过，保持现状。

## 1. 证据链（本机代码，接口级）

| 文件 | 作用 |
|---|---|
| `Interface\AddOns\EllesmereUI\SKINNING_API.md` | **官方**第三方皮肤 API 文档（v4，164 行；本机文件时间 2026-12-03） |
| `Interface\AddOns\EllesmereUI\PLUGINS_API.md` | 另一个 API（在 EUI 设置面板里开自己的设置页，`RegisterPlugin`），**与皮肤无关**，别混淆 |
| `EllesmereUI\EllesmereUI_SharedHelpers.lua` 第 57–79 行 | `EllesmereUI.RegisterSkin` 桩：只把 `{name, apply}` 塞进 `EllesmereUI._skinRegistry` 队列，登录后由子插件抽干；同名先到先得 |
| `EllesmereUIBlizzardSkin\Core\EUI_BlizzardSkin_SkinAPI.lua` | 分发器 + facade：`base.apiVersion = 4`，`PLAYER_LOGIN` 时逐个 dispatch（`pcall` 隔离），登录后注册则立即 dispatch；逐插件/总开关判定 |
| `EllesmereUIBlizzardSkin\Core\EUI_BlizzardSkin_WindowEngine.lua` | 原语实现：`WSkin.Shell`(L1047)、`Panel`(L1142)、`Button`(L1268)、`EditBox`(L1311)、`ScrollBar`(L1487)、`CloseButton`(L1530)、`Font`(L1175)、`OnLooksChanged`(L2640) |
| `EllesmereUIBlizzardSkin\Core\EUI_BlizzardSkin_Core.lua` 第 284–330 行 | `tp:<name>` 虚拟窗口键的样式解析（第三方皮肤走这条分支，与 EUI 自己的窗口皮肤互不影响） |
| `EllesmereUIOptions\EUI_BlizzardSkin_Options.lua` 第 4333–4405 行 | 设置面板里的 "THIRD-PARTY ADDONS" 区：总开关 `thirdPartySkinsOff` + 每个注册插件的开关 |
| 真实使用样例（本机已装） | `WhisperPop\Frames\EllesSkin.lua`、`Postal\EllesSkin.lua`、`DungeonsForever\Core\Core.lua`(L597–644)、`DungeonsForever\Core\MapOnWorld.lua`(L2606) |

加载链结论：
- `EllesmereUI` **不是** LoadOnDemand（toc 无该字段），登录时必载；`EllesmereUIOptions` 才是 `LoadOnDemand: 1`。
- `EllesmereUIBlizzardSkin` toc：`## Dependencies: EllesmereUI`，非 LoD，登录时加载 → 只要用户没在插件列表里禁用它，`SkinAPI` 一定在位。
- 名字排序 `EllesmereUI*` < `MerchantFavor`，EUI 先载；但**仍建议**在 MerchantFavor.toc 加 `## OptionalDeps: EllesmereUI` 固化顺序（可选依赖，没装 EUI 也能正常载入）。

网络侧交叉验证（结论一致，2026-12-03 查）：
- 官方仓库 `EllesmereGaming/EllesmereUI` 公开 `SKINNING_API.md`：[GitHub](https://github.com/ellesmeregaming/ellesmereui) / [raw 文档](https://raw.githubusercontent.com/ellesmeregaming/ellesmereui/8abfcbf6afa4129369cdc9fb5e03e96d1fdd94e5/SKINNING_API.md)
- 生态里已有第三方作品 `EllesmereUI_AddonSkins`（RedAces，2026-10）"通过 EUI 皮肤 API 给别人的插件上皮肤"，其页面写明"需要启用 EUI 的 Blizz UI Enhanced 模块，皮肤 API 由该模块提供"：[Wago](https://addons.wago.io/addons/ellesmereui-addonskins)
- 中文社区已有公开用法讨论（NGA）"[开心快乐集合石的EllesmereUI版美化文件]…看到EllesmereUI提供了自己的皮肤api"：[NGA](https://ngabbs.com/read.php?tid=47329523)
- Forever 版本由 Warperia 收录（页面列 9.9.2，本机已 10.0.5，以本机为准）：[Warperia](https://warperia.com/addon-forever/ellesmereui/)

## 2. API 清单（签名 / 参数 / 返回 / 示例）

### 2.1 入口

| API | 签名 | 返回 | 说明 |
|---|---|---|---|
| `EllesmereUI.RegisterSkin` | `RegisterSkin(name, applyFn)` | `true` / `nil`（bad arg 或同名已注册） | `name` 用插件文件夹名（保持唯一）；`applyFn(S)` 每次会话最多跑一次。注册早于登录 → 排队；晚于登录 → 立即触发 |

三句要点：
1. **回调时机**：每次会话一次，在 `PLAYER_LOGIN`（BlizzardSkin 的 boot frame 里）跑；登录之后才注册的（例如 LoD 插件）立即跑。
2. **隔离**：回调被 `pcall` 包住，报错走正常错误处理，不会连累 EUI 或别的插件。
3. **幂等**：所有原语重复调用是 no-op（一次表查找），可以放心在自己的创建/刷新流程里再调一遍。

### 2.2 facade `S`（`S.apiVersion == 4`）

容器 / 窗口骨架：

| 调用 | 参数 | 返回 | 作用 |
|---|---|---|---|
| `S.Shell(frame [, opts])` | `opts.noBorder` / `opts.noTopBar` / `opts.bottomBar = true\|高度` | – | 主窗口：主题背景 + 窗口边框 + **25px 黑色顶栏**。会把该 frame 上已有的直接 Texture `SetAlpha(0)`；**不会清 `SetBackdrop`**（见 §4.3） |
| `S.Panel(frame [, opts])` | `opts.inset` / `opts.noBorder` / `opts.noBg` / `opts.shade` | – | 子面板 / 弹窗：纯色深底 + 1px 边框 |
| `S.Inset(inset)` | – | – | 拆掉 `InsetFrameTemplate` 的 Bg + NineSlice，融进外壳 |
| `S.FadeRegions(frame)` | – | – | 把 frame 的直接 Texture 区域 alpha 归零（只视觉，不 Hide） |
| `S.FadeNineSlice(frame.NineSlice)` | – | – | 同上，专治 NineSlice 边框，且能扛 Blizzard 重排 |

控件：

| 调用 | 参数 | 作用 |
|---|---|---|
| `S.Button(button [, keepKeys])` | `keepKeys = {"Icon"}` 保留命名 region | 扁平深色按钮 + 白 hover + 细边；**不动标签字体颜色** |
| `S.WhiteButtonLabel(button)` / `S.StateButtonLabel(button)` | – | 标签强制白色 / 启用白·禁用灰（会 hook OnEnable/OnDisable） |
| `S.EditBox(editBox [, opts])` | `opts.padInput` / `opts.noBorder` | 近黑输入框 + 边框，模板贴图清掉 |
| `S.Checkbox(checkbox [, opts])` | `opts.stockCheck`；实现里还接受 `opts.borderInset`（样例在用，文档未列） | 深色框 + accent 色勾 |
| `S.Dropdown(dd)` / `S.PageButton(btn, "<"\|">")` | – | EUI 风格箭头 |
| `S.ScrollBar(scrollBar [, keepSteppers])` | 传 `MinimalScrollBar`（一般 `scrollFrame.ScrollBar`；模板/匿名帧上取不到就跳过） | 淡掉箭头/轨道，画 5px 细白滑块；滚动行为不变 |
| `S.Tab(tab)` / `S.SetTabSelection(tab, sel)` | – | 房子 tab；后者覆盖"选中"外观（视觉专用，v2） |
| `S.CloseButton(button)` | – | 清掉原 X 贴图，画 `uitools-icon-close` 字形（14px，居中） |
| `S.SquareIcon(icon [, parent [, quality]])` | – | 切掉图标烘焙斜角；`quality=true` 按品质上边框 |
| `S.ItemButton(button [, opts])` | `opts.icon` | 物品格整套（v4；旧版用 `SquareIcon` 兜底） |
| `S.SortHeaderBar(list)` | – | 拍卖行式列表的列头压平 |

文本 / 条：

| 调用 | 参数 | 作用 |
|---|---|---|
| `S.Font(fontString [, r, g, b])` | 可选颜色 | 换成用户 UI 字体（**字号保持不变**），可选上色 |
| `S.White(fontString [, r, g, b])` | – | 只改颜色，不动字体 |
| `S.ApplyBarFill(statusBar)` | – | 用全局条填充色/透明度/材质（会跟随用户在 EUI 里改的颜色） |

查询 / 订阅：

| 调用 | 返回 | 说明 |
|---|---|---|
| `S.IsEnabled()` | `bool` | 本插件当前是否在美化（总开关 + 单插件开关都开） |
| `S.GetStyle()` | `"eui"` / `"modern"` | 当前解析出的背景风格（原语自己会适配，一般不用查） |
| `S.GetAccentColor()` | `r, g, b` | 用户实时 accent 色 |
| `S.GetPanelColor()` | `r, g, b, a` | 面板底色，本机 EUI 固定 `0.08, 0.08, 0.08, 0.92` |
| `S.GetFont()` | `path, outlineFlag` | 用户 UI 字体，`outlineFlag` 无描边时为 `""` |
| `S.OnLooksChanged(fn)` | – | accent / 主题实时变化时回调；**只给"自己上色的自定义元素"用**，被原语美化过的帧会自己刷新 |

示例（文档原样，可直接改成自己的控件名）：

```lua
if EllesmereUI and EllesmereUI.RegisterSkin then
    EllesmereUI.RegisterSkin("MerchantFavor", function(S)
        S.Shell(MerchantFavorFrame)
        S.CloseButton(MerchantFavorFrame.Close)
        S.Button(MerchantFavorFrame.ScanButton)
        S.EditBox(MerchantFavorFrame.TargetBox, { padInput = true })
        S.ScrollBar(MerchantFavorFrame.Scroll.ScrollBar)
    end)
end
```

### 2.3 EUI 自己怎么上样式（给自绘参考，也解释为什么别硬拼九宫格）

EUI 的窗口**不是** `BackdropTemplate` 九宫格，而是"纯色/atlas 背景 + 1px 边框 + 圆角 mask"：

- 背景（`WSkin.Shell`）：`frame:CreateTexture(nil, "BACKGROUND", nil, -8)`；`eui` 风格铺 `media\modern_blizz.png`，再叠一层 `0.62` 黑遮罩；`modern` 风格改用纯色块。顶栏是 25px、`0.5` 黑条。
- 边框：`WSkin.AtlasBorder` 用 atlas `AdventureMap_TopBorder` 拉伸铺满窗口（atlas 缺失时退回 1px 纯色线）；窗口圆角靠 mask 做。
- 颜色常量（引擎里写死，**不是**用户在设置里能调的）：面板 `0.08,0.08,0.08,0.92`、内嵌 `0.04,0.04,0.04,0.85`、边框 `0.2,0.2,0.2,1`；accent 实时来自 `EllesmereUI.ELLESMERE_GREEN`。
- 字体：`EllesmereUI.GetFontPath("blizzardSkin")` + `GetFontOutlineFlag("blizzardSkin")`；无描边时再跟用户的"字体阴影"开关决定是否投影。

所以"统一皮肤函数"就是 `S.Shell` / `S.Panel` / `S.Font` 这一层；除非要画 EUI 原语不覆盖的元素，否则不要自己拼九宫格——那正是 `RegisterSkin` 想替你省掉的事。

## 3. 版本与开关（用户侧）

- **总开关**："Skin Third-Party Addons"（中文：美化第三方插件），存 `EllesmereUIDB.thirdPartySkinsOff`，账号级，默认开。
- **逐插件开关**：`EllesmereUIDB.thirdPartySkinAddons["MerchantFavor"] == false` 即关闭。
- **UI 路径**：EUI 设置 → **Blizzard Skins+**（模块） → **Window Skins** / 中文"窗口皮肤"（标签页） → 底部 **THIRD-PARTY ADDONS** 区。这一区**只在有插件注册过之后才出现**，注册行文案就是 `RegisterSkin` 的 `name`；区里的总开关中文是"美化第三方插件"（禁用态的提示为"启用第三方插件美化"）。区域标题是硬编码英文，zhCN 客户端也显示 "THIRD-PARTY ADDONS"。
- 行为差异：**打开**可用于会话内即时生效（会重跑未触发的回调）；**关闭**要 `/reload` 才卸载。
- 与 EUI 自己的窗口皮肤解耦：EUI 的按 profile kill switch、每个窗口的开关都**不影响**第三方皮肤（只影响 `S.GetStyle()` 解析出的背景风格）。
- 若 `EllesmereUIBlizzardSkin` 被禁用：注册成功但回调永不触发，且无正式 API 可探测。

## 4. MerchantFavor 接入建议（最小侵入）

现状（`UI.lua` 已读）：
- `UI:Create()` 里 `frame = CreateFrame("Frame", "MerchantFavorFrame", UIParent, "BackdropTemplate")`，`SetBackdrop` 用 `UI-DialogBox-Border` 九宫格 + 深底；`detailPanel` 同样 `SetBackdrop` + `UI-Tooltip-Border`。
- 其余是 `UIPanelButtonTemplate` 按钮、`InputBoxTemplate` 输入框、`UIPanelScrollFrameTemplate` 滚动区、自绘 `Button` 行、FontString、一个 StatusBar。
- 窗口是**懒创建**（`UI:Toggle/Show` 首次才 `Create`），所以皮肤回调（`PLAYER_LOGIN`）触发时 `frame` 还不存在，必须"先存 `S`，建窗时再涂"。

### 4.1 要改的点（只有 3 处）

1. `MerchantFavor.toc`：加一行 `## OptionalDeps: EllesmereUI`（可选依赖，无 EUI 也照常加载）。理由是固化"EUI 先载"：当前按字母序 `EllesmereUI*` 本来就排在前面，但若极端情况下 MerchantFavor 先载，文件末尾那次 `RegisterSkin` 时 `EllesmereUI` 还是 nil，会静默跳过、没有皮肤。
2. `UI.lua` 文件末尾：加 `MF:ApplyEUISkin(S)` + `EllesmereUI.RegisterSkin` 调用（回调里只存 `S` 并调一次 apply）。
3. `UI:Create()` 结尾（`frame:Hide()` 之前）：
   - 把需要皮肤的控件挂到 frame 上（`frame.close = close`、`frame.scroll = scroll` 已有、`frame.detailPanel = detailPanel`、`frame.scanButton = scanButton` …）；
   - 调 `MF:ApplyEUISkin(MF.euiSkin)`（`S` 为空时函数直接 return）。

不需要动的：布局坐标、行数据、刷新逻辑、`OnShow`/`OnClick`、`UISpecialFrames`。

### 4.2 参考实现（可直接贴进 `UI.lua` 末尾）

```lua
-- ===== EUI 皮肤（可选）：未装 EllesmereUI / 未启用 Blizzard Skins+ / 用户关掉开关 → 全部跳过 =====
MF.euiSkin = nil

function MF:ApplyEUISkin(S)
  S = S or self.euiSkin
  local f = frame          -- UI.lua 里的文件级 local，同文件内可见
  if not S or not f then return end
  self.euiSkin = S

  -- 1) 主窗口：EUI 的 Shell 不会清 Blizzard 的 SetBackdrop，得自己清，否则两层边框叠着
  f:SetBackdrop(nil)
  S.Shell(f)                       -- 画背景 + 25px 顶栏 + 窗口边框

  -- 2) 标题移进 25px 顶栏的垂直中心（原 -16 会偏下）
  f.title:ClearAllPoints()
  f.title:SetPoint("CENTER", f, "TOP", 0, -12.5)

  -- 3) 关闭按钮对准顶栏中心
  if f.close then
    f.close:ClearAllPoints()
    f.close:SetPoint("CENTER", f, "TOPRIGHT", -15, -12.5)
    S.CloseButton(f.close)
  end

  -- 4) 按钮
  for _, b in ipairs({ f.scanButton, f.recalcButton, f.diagButton, f.buyButton, f.listButton }) do
    if b then S.Button(b); S.StateButtonLabel(b); S.Font(b:GetFontString()) end
  end
  for _, b in ipairs({ f.onlyUsableToggle, f.dryRunToggle }) do
    if b then S.Button(b); S.StateButtonLabel(b); S.Font(b:GetFontString()) end
  end

  -- 5) 输入框（padInput 必须在锚定之后调，Create 里已 SetPoint，满足）
  S.EditBox(f.targetBox, { padInput = true })
  S.EditBox(f.budgetBox, { padInput = true })
  S.Font(f.targetLabel); S.Font(f.budgetLabel)

  -- 6) 滚动区（UIPanelScrollFrameTemplate 的滚动条字段名随客户端版本有差异，做两级兜底）
  if f.scroll then
    local sb = f.scroll.ScrollBar
    if not sb and f.scroll.GetName then
      local n = f.scroll:GetName()
      if n then sb = _G[n .. "ScrollBar"] end
    end
    if sb then S.ScrollBar(sb) end   -- 取不到就跳过：只是滚动条不好看，功能不受影响
  end

  -- 7) 右侧详情面板：先清 backdrop，再用 Panel（子面板用 Panel 而不是 Shell）
  if f.detailPanel then
    f.detailPanel:SetBackdrop(nil)
    S.Panel(f.detailPanel)
  end

  -- 8) 文本：只给"自由排版"的文本换字体，表格列先别动（见风险 §5 第 4 条）
  for _, fs in ipairs({ f.title, f.statusText, f.detailText, f.planText }) do
    if fs then S.Font(fs) end
  end

  -- 9) 强调色对齐（可选）：行选中态
  --    OnLooksChanged 只注册一次，避免 Apply 被回调+建窗各调一次时重复挂
  local function tint()
    local r, g, b = S.GetAccentColor()
    for _, row in pairs(rows) do
      if row.sel then row.sel:SetColorTexture(r, g, b, 0.22) end
    end
  end
  tint()
  if not self._euiLooksHooked then
    self._euiLooksHooked = true
    S.OnLooksChanged(tint)   -- 放在 Apply 内也安全：tint 闭包读的是实时 rows
  end

  -- 10) 进度条：语义色（绿=正常）和 EUI 全局条色可能冲突，按需二选一
  -- if f.progressBar then S.ApplyBarFill(f.progressBar) end
end

if _G.EllesmereUI and _G.EllesmereUI.RegisterSkin then
  _G.EllesmereUI.RegisterSkin("MerchantFavor", function(S)
    MF.euiSkin = S
    MF:ApplyEUISkin(S)
  end)
end
```

`UI:Create()` 里需要补的字段（示例，按实际 local 名对应）：

```lua
  frame.close, frame.statusText = close, statusText
  frame.scanButton, frame.recalcButton, frame.diagButton = scanButton, recalcButton, diagButton
  frame.buyButton, frame.listButton = buyButton, listButton
  frame.targetBox, frame.budgetBox = targetBox, budgetBox
  frame.targetLabel, frame.budgetLabel = targetLabel, budgetLabel
  frame.detailPanel, frame.detailText, frame.planText = detailPanel, detailText, planText
  frame.onlyUsableToggle, frame.dryRunToggle = onlyUsableCheck, dryRunCheck
  frame.progressBar = progressBar
  -- 放在 frame:Hide() 之前：
  MF:ApplyEUISkin(MF.euiSkin)
```

要点：
- `ApplyEUISkin` 可以重复调（原语幂等），所以"回调先到"和"先建窗"两种顺序都成立。
- 无 EUI / 无 BlizzardSkin / 用户关掉 → `MF.euiSkin` 一直是 nil，函数直接 return，**外观与现在完全一致**。
- 回调晚到（用户会话内打开总开关）→ 建好的窗口也会被补涂（`TryDispatchThirdPartySkins` 会立即 dispatch）。

### 4.3 两个必须注意的实现细节

1. **`S.Shell` 不清 `SetBackdrop`。** 它只把 frame 的**直接 Texture region** alpha 归零（`FadeRegions` 走 `frame:GetRegions()`），而 `BackdropTemplate` 的底/边框不是 region。所以先 `frame:SetBackdrop(nil)`，再 `S.Shell(frame)`，否则旧九宫格边框会和新边框叠着。参照 `WhisperPop\Frames\EllesSkin.lua` 第 16 行的做法。
2. **别把自绘 Texture 画在 Shell 那个 frame 的正身上。** `S.Shell` 会把 frame 登记进 EUI 的 restrip 表，某些 Blizzard 刷新时 EUI 会再对登记过的 frame 跑一次 `FadeRegions`（它的 keep 集只含 EUI 自己创建的纹理）→ 你在该 frame 上直接画的贴图会被反复淡掉。MerchantFavor 的主 frame 上只有标题 FontString，本来就没有自绘贴图，所以 `Shell(frame)` 安全；但**以后若要加装饰贴图，照 WhisperPop 的写法**：`local bg = CreateFrame("Frame", nil, frame); bg:SetAllPoints(frame); bg:SetFrameLevel(frame:GetFrameLevel()); S.Shell(bg)`，内容继续留在原 frame。

### 4.4 无 EUI 时的回退

| 情况 | 行为 |
|---|---|
| 没装 EllesmereUI | `if EllesmereUI and EllesmereUI.RegisterSkin` 直接跳过；保持现有 `BackdropTemplate` 外观 |
| 装了 EUI，但禁用了 EllesmereUIBlizzardSkin | `RegisterSkin` 静默入队，回调不跑；保持现状（无正式探测办法，见 §5 第 2 条） |
| 用户关了总开关/单插件开关 | 回调不跑；保持现状 |
| 用户中途关掉 | 已涂的皮肤要到 `/reload` 才消失（EUI 的既定行为） |

**不建议**为了"像 EUI"而自己硬编码 EUI 外观（字体/颜色/九宫格）。若需要一个不依赖 BlizzardSkin 的轻量对齐，EUI 父插件导出了几个视觉常量表（**半公开**，见 §5 第 1 条）：

```lua
if _G.EllesmereUI then
  local EG = EllesmereUI.ELLESMERE_GREEN          -- { r, g, b }，accent 变化时字段原地更新
  local BD = EllesmereUI.BORDER_COLOR             -- { r, g, b, a }
  local DB = EllesmereUI.DARK_BG                  -- { r, g, b }
  local fontPath = EllesmereUI.GetFontPath(nil)   -- 用户全局 UI 字体路径
  local flag     = EllesmereUI.GetFontOutlineFlag(nil)
  -- 例：把现在硬编码的边框色 0.55,0.45,0.25 换成 BD.r,BD.g,BD.b,BD.a
  --     把选中行的 0.2,0.8,0.4 换成 EG.r,EG.g,EG.b
end
```

这样只需改 `SetBackdropBorderColor` / 行选中色 / `SetFont` 三处，不动结构，风险可控。**优先还是走正式 `RegisterSkin`**，常量方案只作为降级。

## 5. 风险与注意事项

1. **正式 vs 非正式表面。** 正式 API 只有 `EllesmereUI.RegisterSkin` + facade `S`。以下都在用但**不是**文档化契约：`EllesmereUI._skinRegistry`、`EllesmereUI._DispatchSkinRegistration`、`EllesmereUIDB.thirdPartySkinsOff`、`EllesmereUIDB.thirdPartySkinAddons`、`EllesmereUI.ELLESMERE_GREEN`、`EllesmereUI.DARK_BG/BORDER_COLOR/TEXT_*`、`EllesmereUI.GetFontPath`。`_` 开头的是 EUI 明文说的内部字段，可能任意版本改掉；无下划线的常量/getter 稳定度高一些，但仍可能随重构变。**接入代码只依赖 `RegisterSkin` + facade，常量仅在降级分支用。**
2. **无法探测 BlizzardSkin 是否启用。** 只能等回调；回调不来就当作"无皮肤"。不要在 UI 里读 `EllesmereUI._DispatchSkinRegistration` 做探测（内部字段）。
3. **API 只增不改（官方承诺）**：`S.apiVersion` 目前 4；新增原语要按文档做存在性检查（如 `if S.ItemButton then ... else ... end`），老版本 EUI 上不会炸。升级 EUI 后若 `S.apiVersion` 变大，先看本机 `EllesmereUI\SKINNING_API.md`。
4. **换字体会改文本宽度。** `S.Font` 只换字体不改字号；`UI.lua` 的表格列是硬编码像素（176/36/64/64/44，`SetPoint("LEFT", x, 0)`），EUI 字体（全局默认 Expressway，`GetFontPath("blizzardSkin")` 可能被用户按模块覆盖）与 `GameFontHighlightSmall` 的字面宽度不同，可能出现"青睐/总成本"数值贴边或截断。建议：**只对标题、状态行、详情、方案文本 `S.Font`；排行榜行与表头保持原字体**，或换字体后把列宽加 4–8px 再调。
5. **`Shell` 自带入场动画。** 它会 hook `OnShow` 走 EUI 的 Motion（若用户开了 Relaxed Animations），窗口首次显示会有淡入；这是 EUI 的既定行为，没有 `opt` 关掉。可接受，不构成 bug。
6. **Taint / 越界。** 原语是"只视觉、alpha-only、不 Hide/SetParent"的，但文档要求**只美化自己的 frame**。不要拿 `S.*` 去涂 Blizzard 的 `MerchantFrame` 等窗口；如确实要给商人界面加标记，走 `EllesmereUI.RegisterMerchantItemCallback`（PLUGINS_API.md）。也不要 hook/替换 EUI 自己的函数——PLUGINS_API 明确说会被挡住并弹"插件需要更新"提示。
7. **用户可关。** 第三方美化是账号级 opt-out；用户在 EUI 设置里关掉后，插件不可能强行生效（回调不派发）。
8. **商业插件边界。** EUI 是版权受限的付费套件（`license.txt`：All rights reserved）。本文只引用函数名、签名与公开文档行为，不复制实现；接入代码也不要内联 EUI 的贴图路径（`S.*` 已封装）。唯一例外：若走降级方案用 EUI 媒体资源（如箭头 `Interface\AddOns\EllesmereUI\media\icons\eui-arrow-down3.png`），属于运行时引用路径，可按需使用，但注意 EUI 改目录的风险。

## 6. 验证步骤（改完代码后）

1. `/reload`，进游戏：EUI 设置 → Blizzard Skins+ → 窗口皮肤（Window Skins）→ 底部应出现 **THIRD-PARTY ADDONS** 区，内含 `MerchantFavor` 一行，且默认开启。
2. `/mf` 打开窗口：背景变 EUI 主题、顶栏 25px、标题居中、按钮/输入框/滚动条/详情面板风格统一；行选中色与 EUI accent 一致。
3. 在 EUI 设置里关掉 `MerchantFavor` 开关 → `/reload` → 回到旧外观（验证门控）；再打开 → 会话内应即时补涂（验证 live dispatch）。
4. 禁用 `EllesmereUIBlizzardSkin`（或整套 EUI）→ `/reload` → 窗口仍正常可用、外观为原版（验证回退无报错）。
5. 安装 BugSack/BugGrabber 看是否有 lua 报错；EUI 皮肤错误会走正常错误处理。
6. 可选：在回调里 `print("EUI skin api", S.apiVersion)` 确认拿到 4。

## 7. 备选：等 `EllesmereUI_AddonSkins` 生态

市场上已有第三方插件 `EllesmereUI_AddonSkins`，专门"代别人"调用同一套 API 给未适配的插件上皮肤。本机**未安装**。若它未来覆盖 MerchantFavor，用户装上它就够，我们无需改代码；但这是别人维护的目录，不能作为交付依赖，也不解决"我们自己的窗口结构（25px 顶栏标题、详情面板 backdrop）需要微调"的问题——**自适配仍然更好**。

## 8. 参考

- 本机官方文档：`Interface\AddOns\EllesmereUI\SKINNING_API.md`、`PLUGINS_API.md`
- 本机实现：`EllesmereUI_SharedHelpers.lua`(L57–79)、`EllesmereUIBlizzardSkin\Core\EUI_BlizzardSkin_SkinAPI.lua`、`EUI_BlizzardSkin_WindowEngine.lua`、`EllesmereUIOptions\EUI_BlizzardSkin_Options.lua`(L4333–4405)
- 本机样例：`WhisperPop\Frames\EllesSkin.lua`、`Postal\EllesSkin.lua`、`DungeonsForever\Core\Core.lua`(L597–644)
- 线上：[GitHub: EllesmereGaming/EllesmereUI](https://github.com/ellesmeregaming/ellesmereui) / [SKINNING_API.md raw](https://raw.githubusercontent.com/ellesmeregaming/ellesmereui/8abfcbf6afa4129369cdc9fb5e03e96d1fdd94e5/SKINNING_API.md) / [EllesmereUI_AddonSkins (Wago)](https://addons.wago.io/addons/ellesmereui-addonskins) / [NGA 讨论](https://ngabbs.com/read.php?tid=47329523) / [Warperia Forever 版](https://warperia.com/addon-forever/ellesmereui/)
