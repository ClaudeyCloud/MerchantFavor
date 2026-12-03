# MerchantFavor · 开发状态（给并行 session 看的最新状态）

> 更新：2026-12-03 · session 7c10128e（采购安全重构）· 早前记录见 `~/.dsh/memory/log/2026-12/2026-12-03-8043c15a.md`
> 仓库：`E:\World of Warcraft\_forever_\Interface\AddOns\MerchantFavor`（git）
> 目标：基于 Auctionator 的「商人青睐」AH 套利插件（WoW Forever / 魔兽世界：无限，部落 Lv28）

## 当前进度速览

- 可运行版本 v0.1.0 已在游戏内加载过；扫描、排行、方案、UI、EUI 皮肤均已实现。
- 2026-12-03 新增持有量：读青睐货币 + 背包板条箱（银行不算，单独提示）；底部「还需要青睐」按增量填。
- 2026-12-03 新增背包抵扣：列表标「背包N」，两个勾选控制方案/采购是否使用背包里的箱子与材料。
- 待进游戏验证：两页签/高级页布局、EUI 皮肤、一键购买实测、持有量识别（`/mf bag`、`/mf cur`）。
- 数据：30 箱子 / 96 材料 / 313 配方（`tools/gen_data.py` 生成；青睐值高级/大师级为估算，带 `?`）。

## 文件地图

| 文件 | 职责 |
|---|---|
| `Core.lua` | 命名空间、SavedVariables、默认设置、事件、持有量（青睐货币 + 背包板条箱） |
| `Data.lua` | 生成数据：crates/materials/recipes/priceIDs（**勿手改**） |
| `Util.lua` | 物品信息（C_Item 封装）、金银铜图标、背包计数 |
| `Prices.lua` | 价格双源：实时扫描缓存 / Auctionator 价格库；参考价标记 |
| `Scanner.lua` | 定向扫描：智能两阶段 / 全量；只有当前等级可用箱子（可配）；TTL；限流退避 |
| `Engine.lua` | 金币/青睐排行、等级过滤、贪心采购方案 |
| `Purchase.lua` | Auctionator 购物清单 + 一键购买状态机（真实下单；5% 涨价容忍 + 两次确认） |
| `Confirm.lua` | 通用确认框（金额确认 / 涨价二次确认），全屏遮罩，Esc=取消 |
| `UI.lua` | 两个页签（排行/高级）、排序表、金币图标、详情、方案、高级选项 |
| `Skin.lua` | 可选 EllesmereUI 皮肤（官方 RegisterSkin API） |
| `Diagnostics.lua` | 环境探测（写 MerchantFavorDiag） |
| `Slash.lua` | `/mf` 命令 |
| `tools/` | gen_data.py / lua_check.py / test_engine.py / test_purchase.py / test_holdings.py / test_bagstock.py / analyze_prices.py |
| `docs/eui-integration.md` | EUI 皮肤调研全文 |

## 关键环境事实

- 客户端 1.60.1.71139，Interface 16001，mainline/camelot 内核（12.x API）。
- Auctionator 358：`Auctionator.API.v1`（价格/购物清单/DB 更新）可用；`IsForever` 分支。
- SavedVariables：`WTF/Account/213716740#2/SavedVariables/MerchantFavor.lua`。
- 离线测试：Python `lupa` 提供 Lua 5.1（`tools/test_engine.py` 已通过）。

## 必读的客户端坑

1. 全局 `GetItemInfo` 已移除 → 用 `C_Item.*`。
2. `UICheckBoxTemplate` 已移除 → 自绘勾选框。
3. `C_AuctionHouse.SendSearchQuery` 一次一个 itemKey，限 100 次/分钟；结果事件分 commodity/item 两种。
4. 金钱用 `|TInterface\MoneyFrame\UI-*Icon:12:12|t` 内联贴图。
5. EUI：`SetBackdrop(nil)` 后再 `S.Shell`；Shell 顶栏 25px，标题移 -12.5；需 `EllesmereUIBlizzardSkin` + 第三方美化开关。
6. PowerShell 写 Lua 带 BOM 会出问题 → 写完剥 BOM。

## 提交/验证约定

```powershell
python tools\lua_check.py      # Lua 5.1 语法
python tools\test_engine.py    # 离线逻辑
python tools\analyze_prices.py --level 28 --target 100   # 用真实 SavedVariables 验算
```

- 小步 commit，message 末带 `[session:<8位id>]`；并行 session 按文件分工，别同时改 `UI.lua`。
- 改数据：先 `python tools/gen_data.py` 再提交 `Data.lua`。

## 已知待办

1. 实测一键购买：点击 → 金额确认框 → 逐项搜索；涨价 ≤5% 自动过，>5% 弹两次确认；预计总额超预算直接停。
   注意 commodity 走 `StartCommoditiesPurchase/ConfirmCommoditiesPurchase`，非 commodity 走 `PlaceBid`。
2. 青睐值校准（`/mf favor <ID> <点数>`）；考虑交箱自动校准。
3. 核对 Auctionator 参考价是否整组价（当前标 `~` 且不进方案）。
4. **背包抵扣（已实现）**：`useBagCrates` / `useBagMaterials` 两个勾选（底部「一键购买」下方，默认关）。
   **排行始终用市场价**（`Recompute` 不看背包）；抵扣只发生在 `BuildPlan`：箱子按 0 金算、材料先扣再买，
   `plan.materials` 变成**净采购量**，`plan.marketCost` 记原价。主界面方案传 `ignoreBag=true` 显示市场口径，
   实付金额只在「一键购买」确认框里显示（含「原价 → 实付」对比）。
   `Purchase:PlanToItems` 直接吃 `plan.materials`（别再按 entries 重算，否则会重复买）。测试：`tools/test_bagstock.py`。
5. 可选：配方目标规划、工匠文书/声望、价格历史。
