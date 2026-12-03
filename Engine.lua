-- Engine.lua: 计算每个箱子“每点商人青睐”的金币成本，并生成采购方案。

local addonName, MF = ...

local Engine = {}
MF.Engine = Engine

function Engine:GetOptionCost(option)
  local qty, matID = option[1], option[2]
  local unit = MF.Prices:Get(matID)
  if not unit then return nil end
  local cost = qty * unit
  return {
    qty = qty,
    matID = matID,
    unit = unit,
    cost = cost,
  }
end

function Engine:Recompute()
  local playerLevel = UnitLevel("player") or 1
  local rows = {}
  self.usableCount, self.totalCount = 0, 0

  for crateID, crate in pairs(MF.Data.crates) do
    self.totalCount = self.totalCount + 1
    local usable = playerLevel >= (crate.req or 0)
    local favor = MF:GetFavor(crate)
    if not favor or favor <= 0 then favor = crate.favor end
    local row = {
      crateID = crateID,
      crate = crate,
      favor = favor,
      favorEstimated = crate.estimated,
      usable = usable,
      req = crate.req or 0,
      options = {},
      valid = false,
      reason = nil,
    }

    if usable then
      self.usableCount = self.usableCount + 1
      local crateUnit, crateMeta = MF.Prices:Get(crateID)
      local crateQty = MF.Prices:GetQty(crateID)
      row.crateUnit = crateUnit
      row.crateQty = crateQty
      row.crateSrc = crateMeta and crateMeta.src or nil
      row.crateMin = crateMeta and crateMeta.minUnit or nil
      row.crateDepth = crateMeta and crateMeta.depth or nil

      -- 排行一律用市场价：背包持有只影响采购与确认框，不参与排名
      local bestTotal, bestIndex
      for oi, option in ipairs(crate.options) do
        local oc = self:GetOptionCost(option)
        local opt = {
          index = oi,
          qty = option[1],
          matID = option[2],
          matName = MF.Util.ItemName(option[2]),
          matUnit = oc and oc.unit,
          matCost = oc and oc.cost,
          valid = oc ~= nil and crateUnit ~= nil,
        }
        if opt.valid then
          opt.total = opt.matCost + crateUnit
          opt.gpf = opt.total / favor
          if not bestTotal or opt.total < bestTotal then
            bestTotal = opt.total
            bestIndex = oi
          end
        end
        row.options[oi] = opt
      end

      if not crateUnit then
        row.reason = "缺少箱子价格"
      elseif not bestIndex then
        row.reason = "缺少材料价格"
      else
        row.valid = true
        row.bestIndex = bestIndex
        row.best = row.options[bestIndex]
        row.total = row.best.total
        row.gpf = row.best.gpf
      end
    else
      row.reason = ("需要等级 %d"):format(row.req)
    end

    rows[#rows + 1] = row
  end

  table.sort(rows, function(a, b)
    if a.usable ~= b.usable then return a.usable end
    if a.valid ~= b.valid then return a.valid end
    if a.valid and b.valid then return a.gpf < b.gpf end
    return a.crateID < b.crateID
  end)

  self.rows = rows
  self.validRows = {}
  for _, r in ipairs(rows) do
    if r.valid and r.usable then self.validRows[#self.validRows + 1] = r end
  end
  self.playerLevel = playerLevel
  self.computedAt = time()
  return rows
end

local function fmtPrice(v)
  return v and MF.Util.Money(v, true) or "?"
end

function Engine:PrintTop(n)
  self:Recompute()
  n = n or 15
  MF:Print(("|cffffff00每点青睐成本排行（Lv%d 可用 %d 箱，前 %d）|r"):format(
    self.playerLevel or 0, self.usableCount or 0, n))
  local shown = 0
  for _, r in ipairs(self.validRows) do
    if shown >= n then break end
    shown = shown + 1
    local mark = r.favorEstimated and "?" or ""
    MF:Print(("%2d. %s  %d%s青睐  箱%s + %s×%s %s  = %s  |cff99ff99%s/青睐|r  库存%s"):format(
      shown,
      r.crate.name,
      r.favor, mark,
      fmtPrice(r.crateUnit),
      r.best.qty, r.best.matName, r.best.matUnit and ("@" .. fmtPrice(r.best.matUnit)) or "?",
      fmtPrice(r.total),
      fmtPrice(r.gpf),
      r.crateQty > 0 and tostring(r.crateQty) or "?"
    ))
  end
  if shown == 0 then
    MF:Print("没有可用的数据，请先打开拍卖行并执行 |cffffff00/mf scan|r。")
  end
end

-- 生成采购方案
-- opts = { targetFavor = number, budget = number(铜币, 0=不限), maxCrates = number? }
function Engine:BuildPlan(opts)
  opts = opts or {}
  local target = tonumber(opts.targetFavor) or MF:Setting("targetFavor") or 300
  local budget = tonumber(opts.budget) or MF:Setting("budget") or 0
  local maxCrates = tonumber(opts.maxCrates) or 9999

  self:Recompute()
  local plan = {
    entries = {},
    totalCost = 0,
    totalFavor = 0,
    target = target,
    budget = budget,
    materials = {}, -- matID -> { qty, cost }
    crateCount = 0,
  }

  if #self.validRows == 0 then
    plan.reason = "没有可用价格数据"
    self.lastPlan = plan
    return plan
  end

  -- 优先只用实时扫描价格的箱子；没有扫描数据时才退化为 Auctionator 参考价
  local candidates = {}
  for _, r in ipairs(self.validRows) do
    if r.crateSrc == "scan" then candidates[#candidates + 1] = r end
  end
  if #candidates == 0 then
    candidates = self.validRows
    plan.usingReference = true
  end

  -- 背包库存池（只在勾选且未要求忽略时启用；按箱/按材料分别消耗）
  local ignoreBag = opts.ignoreBag and true or false
  local Holdings = MF.Holdings
  local cratesLeft, matsLeft = {}, {}
  if not ignoreBag and MF:Setting("useBagCrates") and Holdings and Holdings.crates then
    for id, c in pairs(Holdings.crates) do
      if c.bags and c.bags > 0 then cratesLeft[id] = c.bags end
    end
  end
  if not ignoreBag and MF:Setting("useBagMaterials") and Holdings and Holdings.materials then
    for id, n in pairs(Holdings.materials) do
      if n and n > 0 then matsLeft[id] = n end
    end
  end

  for _, r in ipairs(candidates) do
    if plan.totalFavor >= target or plan.crateCount >= maxCrates then break end
    local opt = r.options[r.bestIndex]
    if not opt then break end

    local ownedLeft = cratesLeft[r.crateID] or 0
    local need = math.ceil((target - plan.totalFavor) / r.favor)
    local avail
    if (r.crateQty or 0) <= 0 then
      -- 库存未知时假设无限（面板里会标注）
      avail = need
    else
      avail = r.crateQty + ownedLeft
    end
    local count = math.min(need, avail, maxCrates - plan.crateCount)

    -- 用背包库存重算这个箱子的最优材料方案（背包材料多的组合可能更便宜）
    local function evalOption(o, n)
      if not o or not o.valid then return nil end
      local freeC = math.min(ownedLeft, n)
      local paidC = n - freeC
      local qtyTotal = o.qty * n
      local freeM = math.min(matsLeft[o.matID] or 0, qtyTotal)
      local buyM = qtyTotal - freeM
      local cost = paidC * (r.crateUnit or 0) + buyM * (o.matUnit or 0)
      return cost, freeC, freeM
    end

    if count > 0 then
      local bestOpt, bestCost = opt, evalOption(opt, count) or math.huge
      for _, o in ipairs(r.options) do
        local c = evalOption(o, count)
        if c and c < bestCost then
          bestOpt, bestCost = o, c
        end
      end
      opt = bestOpt
    end

    -- 一次算清：背包箱子抵扣 / 背包材料抵扣后的实际花费
    local function costOf(n)
      local freeC = math.min(ownedLeft, n)
      local paidC = n - freeC
      local qtyTotal = opt.qty * n
      local freeM = math.min(matsLeft[opt.matID] or 0, qtyTotal)
      local buyM = qtyTotal - freeM
      local cost = paidC * (r.crateUnit or 0) + buyM * (opt.matUnit or 0)
      return cost, freeC, freeM
    end

    if count > 0 and budget > 0 then
      -- 预算不足时按剩余预算能买几个算几个（数量级很小，直接递减）
      while count > 0 and plan.totalCost + (costOf(count)) > budget do
        count = count - 1
      end
    end

    if count > 0 then
      local cost, freeC, freeM = costOf(count)
      local paidC = count - freeC
      local entry = {
        crateID = r.crateID,
        crate = r.crate,
        count = count,
        ownCrates = freeC,
        buyCrates = paidC,
        favor = r.favor * count,
        crateUnit = r.crateUnit, -- 计划时的单价基准（一键购买据此判断涨价幅度）
        option = opt,
        total = cost,
        gpf = cost / (r.favor * count),
      }
      plan.entries[#plan.entries + 1] = entry
      plan.totalCost = plan.totalCost + cost
      plan.marketCost = (plan.marketCost or 0) + count * ((r.crateUnit or 0) + (opt.matCost or 0))
      plan.totalFavor = plan.totalFavor + entry.favor
      plan.crateCount = plan.crateCount + count
      plan.ownCrates = (plan.ownCrates or 0) + freeC
      plan.bagMatUsed = (plan.bagMatUsed or 0) + freeM

      -- 消耗背包库存
      if freeC > 0 then cratesLeft[r.crateID] = ownedLeft - freeC end
      if freeM > 0 then matsLeft[opt.matID] = (matsLeft[opt.matID] or 0) - freeM end

      local function addMat(matID, qty, cost)
        if qty <= 0 then return end
        local m = plan.materials[matID]
        if not m then
          m = { qty = 0, cost = 0 }
          plan.materials[matID] = m
        end
        m.qty = m.qty + qty
        m.cost = m.cost + cost
      end
      addMat(r.crateID, paidC, paidC * (r.crateUnit or 0))
      local qtyTotal = opt.qty * count
      addMat(opt.matID, qtyTotal - freeM, (qtyTotal - freeM) * (opt.matUnit or 0))
    end
  end

  plan.reached = plan.totalFavor >= target
  if #plan.entries == 0 then
    plan.reason = "预算或库存不足，未能生成方案"
  end
  self.lastPlan = plan
  return plan
end

function Engine:PrintPlan(targetFavor)
  local plan = self:BuildPlan({ targetFavor = targetFavor })
  if not plan.entries or #plan.entries == 0 then
    MF:Print("|cffffaa00" .. (plan.reason or "无法生成方案") .. "|r")
    return nil
  end
  MF:Print(("|cffffff00采购方案：目标 %d 青睐，预计 %d 青睐，花费 %s|r"):format(
    plan.target, plan.totalFavor, MF.Util.Money(plan.totalCost, true)))
  for _, e in ipairs(plan.entries) do
    local o = e.option
    MF:Print(("  %s ×%d：箱%s/个 + %d×%s @%s = %s （%s/青睐）"):format(
      e.crate.name, e.count,
      fmtPrice(e.crateUnit), o.qty, o.matName, fmtPrice(o.matUnit),
      fmtPrice(e.total), fmtPrice(e.gpf)))
  end
  MF:Print("  材料合计：")
  for matID, m in pairs(plan.materials) do
    MF:Print(("    %s ×%d = %s"):format(MF.Util.ItemName(matID), m.qty, fmtPrice(m.cost)))
  end
  return plan
end

-- 按配方目标（青睐价格）生成方案
function Engine:RecipePlan(recipeIndex)
  local recipe = MF.Data.recipes[recipeIndex]
  if not recipe then return nil end
  return self:BuildPlan({ targetFavor = recipe.f })
end
