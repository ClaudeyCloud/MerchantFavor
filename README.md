# 商人青睐助手 (MerchantFavor)

《魔兽世界：无限》(WoW Forever) 插件：围绕 **商人青睐 (Merchant's Favor)** 的拍卖行套利工具。

- 数据库：30 种「遭劫的板条箱」、96 种可用材料、313 种青睐配方
- 计算每个箱子的 **金币 / 青睐** 成本，自动挑最便宜的材料组合
- 支持目标青睐 / 预算，一键生成 Auctionator 购物清单
- 一键采购（真实下单：金额确认框 + 5% 涨价容忍 + 超价两次确认 + 预算硬上限）
- 价格来源：本插件实时扫描 `C_AuctionHouse`，或 Auctionator 价格库

## 背景

商人青睐是《无限》从 SoD 引入、正式推广的制造业货币。获取方式：把「遭劫的板条箱」用指定材料填满，
交给阵营贸易营地（部落：贫瘠之地十字路口外的杜隆塔尔补给后勤部，NPC 多基米）换取青睐，
再用青睐在营地商人处买 313 种专业配方、宠物、坐骑等。

每个箱子接受若干组材料（任选一组），因此同一个箱子在不同材料价格下成本差异很大；
不同箱子的青睐回报也不同（白色材料箱 5–20，绿色成品箱 10–40）。
本插件就是在这两个维度上做最优选择。

数据来源：
- <https://wowforever.wclbox.com/shangren>（物品/配方，通过其开放 API 解析）
- <https://foreverdb.net/guide/waylaid-crates-and-trade-reputation>（箱子与青睐规则）
- <https://www.wowhead.com/forever/guide/durotar-supply-and-logistics-reputation-professions>（部落营地）
- 客户端版本 1.60.1.71139（Interface 16001，mainline / camelot 分支）

## 安装

把 `MerchantFavor` 文件夹放入 `World of Warcraft/_forever_/Interface/AddOns/`，重启或 `/reload`。

## 使用

| 命令 | 作用 |
| --- | --- |
| `/mf` | 打开主界面 |
| `/mf scan` | 扫描拍卖行（按高级页设置的模式） |
| `/mf scan full` | 本次强制全量扫描 |
| `/mf adv` | 打开「高级」页签 |
| `/mf top` | 聊天栏输出性价比排行 |
| `/mf plan 300` | 计算目标 300 青睐的采购方案 |
| `/mf list` | 生成 Auctionator 购物清单「商人青睐采购」 |
| `/mf buy` | 执行一键采购（真实下单，先弹确认框） |
| `/mf bag` | 查看当前青睐数量、背包/银行里的板条箱 |
| `/mf cur` | 列出追踪中的货币（确认青睐货币 ID 用） |
| `/mf tol 5` | 涨价容忍度（%，默认 5；超出则暂停并两次确认） |
| `/mf favor <箱子ID> <点数>` | 校准某箱子的实际青睐值 |
| `/mf diag` | 输出环境诊断并写入 SavedVariables |
| `/mf skin` | 查看 EUI 皮肤接入状态 |
| `/mf reset` | 清空价格缓存 |

工作流：
1. 打开拍卖行，`/mf scan`（或使用 Auctionator 的价格库）
2. 主界面查看「金币/青睐」排行，点击箱子看材料组合明细
3. 设置目标青睐或预算 → 查看方案
4. 「生成 Auctionator 清单」（在 Auctionator 购物页可见）或「一键购买」（真实下单，见下节）

## 持有量（当前青睐 / 背包板条箱）

主界面底部「还需要青睐」左侧一行会实时显示：

- **当前青睐**：从货币接口读（自动按名字「青睐 / favor」识别，ID 缓存到 SavedVariables，可用 `/mf cur` 核对）
- **合计目标**：当前青睐 + 你填的「还需要」
- **背包板条箱**：只统计**背包**里的；银行里的单独标红提示「不算持有」

> 银行数量目前是用 `C_Item.GetItemCount(id, true, …) - C_Item.GetItemCount(id, false, …)` 的差值推出来的，
> **没有在游戏里验证过**这个内核的 `includeBank` 到底算不算个人银行/战团银行、需不需要开银行界面。
> 如果数字不对（大概率是恒为 0），用 `/mf raw` 看原始返回值和容器格子，再决定要不要改成逐格子枚举。

输入框填的是**还需要多少**，不是合计目标。数据在 `BAG_UPDATE_DELAYED` / `CURRENCY_DISPLAY_UPDATE` 时自动刷新。

> 待办（高级功能）：把背包里已有的板条箱/材料抵扣进采购方案（`useBagStock`），目前只读取展示，不参与计算。

## 一键购买的安全设计

- **点击后必弹确认框**：列出项数/件数、按扫描价的预计总额、预算上限、当前涨价容忍度。
- **价格保护**：逐项搜索后，若实际单价比计划价上浮不超过容忍度（默认 5%），自动继续；超过则先取消本次提交，再弹两次确认：
  1. 第一次说明「正在买什么、还剩多少项/件、单价涨幅（金额+百分比）、按现价买完全部会多花多少」；
  2. 第二次确认后才放行，且**只对本项放行**，后续物品仍按原规则校验。
- **预算硬上限**：预计总额超出预算时不做确认，直接停止。
- 购买不可撤销；不想真买就只点「生成 Auctionator 清单」，由 Auctionator 自己买。

## 高级页

- **全量扫描**：30 个箱子（含未解锁）+ 96 种材料；默认关闭
- **智能扫描只查当前等级可用箱子**：默认开启（Lv28 = 22 个箱子，省查询次数）
- 价格来源切换（实时扫描 / Auctionator 价格库）
- 扫描间隔、价格缓存有效期、涨价容忍度、清空缓存
- 当前扫描策略 / 缓存状态 / EUI 皮肤状态

## 目录

- `Data.lua`：由 `tools/gen_data.py` 生成，勿手改
- `Confirm.lua`：通用确认框（一键购买的钱款确认 + 涨价二次确认）
- `tools/`：数据抓取与生成、Lua 5.1 语法检查、离线逻辑测试
- `Dev/`（未使用）

## 开发

```powershell
python tools/gen_data.py    # 重新生成 Data.lua
python tools/lua_check.py   # Lua 5.1 语法检查
python tools/test_engine.py # 离线逻辑测试
```
