# 设计：跟读异步评分 + 本次练习回顾（待评审）

> 需求：跟读页录完一句后不再干等评分；**上滑直接读下一句**，当前句进「待评分」列表（右侧），
> 可随时回顾**本次 session** 的历史评分。用户原话：
> 「跟读页面每次跟读之后等评分要很久，用户需要在这里等一会再评分，这个效率很低，
> 我希望变成：用户读完当前条目之后，可以上滑继续读新的，然后当前条目会出现再一个待评分列表里面，
> 可以在右侧，用户可以去回顾本次 session 里面的历史评分」
>
> 状态：📋 设计完成，待评审 → 拆分到各端实现（pm: F-2026-11-18）

---

## 1. 现状与问题

- 跟读页 `POST /api/attempts` 是**同步**接口：上传 → 等 Azure 发音评测（1–3 秒，偶发更久）→ 才返回结果 → 才能下一句
- 用户每读一句都要停在原地等；连读 5–6 句时体验尚可，但跟读想连续刷同一批句子时效率很低
- 连读模式已有**异步评分**（`POST /api/attempts/async` + 轮询 `GET /api/attempts/status?ids=`），但跟读页没用它
- **后端已具备**：`/api/attempts/async` 支持 `mode=scripted`、`sentence_id`、`material_id`、每日额度校验；`status` 批量查 ≤50 条，`done` 时返回 `scores/words/issues/intonation/feedback/recognized_text`；失败可 `POST /api/attempts/:id/retry` 重试
- **缺口**：没有"本次练习 session"（run）概念——目前只能靠客户端记住 attempt id 列表；刷新/杀进程/多端就丢；也无法服务端汇总本次练习

## 2. 目标 / 非目标

**目标**
1. 录完当前句 → **立即提交异步评分**，不阻塞；**上滑**（或点「下一句」）马上读下一句
2. 当前句进入右侧「**本次练习**」列表：`评分中 → 分数/失败`，实时更新
3. 列表可点开任意一条看**本次**结果详情（音素/词/语调/回放/重试）
4. 本次 session 结束时给出汇总（平均分、最差 2–3 句、鼓励语），**可回顾本次全部历史评分**
5. 刷新 / 切后台 / 杀进程重进仍能恢复本次 session（服务端 run 记录）
6. 四端一致：Web + iOS + Android + HarmonyOS

**非目标（本期不做）**
- 不做「历史所有 session 的列表页」（已有单句历史/诊断覆盖跨 session 回顾；本期只做**本次**）
- 不替换连读模式的现有异步列表（保留；但可复用同一套组件/接口模式）
- 不改评分算法 / 不新增评测 provider
- 不做多端实时同步（同一账号两台设备同时练：各自 run 独立）

## 3. 数据模型（迁移 0029）

```sql
create table if not exists practice_runs (
  id text primary key,
  user_id text not null,
  kind text not null default 'practice',   -- 预留：practice | story
  started_at text not null,
  ended_at text,                            -- NULL=进行中
  created_at text not null
);
create index if not exists idx_practice_runs_user on practice_runs(user_id, started_at);

alter table attempts add column run_id text;  -- 关联本次练习；连读/盲测/历史记录为 NULL
create index if not exists idx_attempts_run on attempts(run_id);
```

- 软结束：`ended_at` 置值即结束；不删除 attempts（保留单句历史/诊断/复盘）
- 自动收尾：读取「当前 run」时，若 `started_at` 超过 **4 小时**未结束 → 自动 `ended_at = now` 并视为不存在（避免陈旧 run 永久挂起）
- 幂等：迁移可重复执行

## 4. API 设计

### 4.1 新建/复用「当前练习 run」

```
POST /api/practice/runs            (requireUser)
  body 可选 { fresh?: boolean }   // fresh=true 强制开新 run
  → 200 { run_id, started_at, resumed: boolean }
```
- 默认：若存在**未结束且最后活动在 30 分钟内**的 run → 复用（resumed=true）；否则新建
- 额度：创建 run 不消耗时长；提交 attempt 时按现有 `assertWithinDailyLimit` 扣/校验
- 并发：同一用户单 run；两台设备同时 POST 会拿到同一 run（可接受；列表按 attempt 时间排序）

### 4.2 查询当前 run + 条目（右侧列表数据源，**刷新/恢复用**）

```
GET /api/practice/runs/current     (requireUser)
→ 200 {
  "run": { "run_id", "started_at", "ended_at" } | null,
  "items": [ {
      "attempt_id", "sentence_id", "reference_text",
      "status": "pending" | "scoring" | "done" | "failed",
      "error": null | "...",
      "created_at", "scored_at",
      "scores": { "pron","accuracy","fluency","completeness","prosody" } | null,  // 儿童：null（零分/零 IPA）
      "audio_url": "/api/audio/<attempt_id>" | null,
      "run_id"
  } ],
  "summary": {
      "count": N, "done": D, "pending": P, "failed": F,
      "avg_pron": 78.4 | null,          // 仅家长/成人；儿童为 null
      "weakest": [ { "sentence_id", "reference_text", "pron" } ]  // 仅家长；最多 3
  }
}
```
- 只返回**本人**数据；`run=null, items=[], summary` 全 0
- 排序：按 `created_at` 升序（先读的在上）；同句多次读 → 多条都保留
- 儿童：走 `childSafeDeep`（无分数/零 IPA；`scores` 只保留是否完成）
- 无 run 时 `run:null`（客户端进入时先 POST 创建）

### 4.3 结束本次 run

```
POST /api/practice/runs/:id/end    (requireUser；仅本人；他人 404)
→ 200 { run_id, ended_at, summary: {...同上...} }
```
- 幂等：已结束再调 → 200 返回原结果
- 客户端在「结束本次练习」按钮 / 离开练习页（可延迟调用）时调用

### 4.4 异步提交（现有接口扩展）

```
POST /api/attempts/async           (multipart)
  audio, reference_text, sentence_id?, source?, mode=scripted,
  material_id?, blind_test_id?, run_id?
```
- **新增可选字段 `run_id`**：校验 `practice_runs(id=run_id, user_id=user.id)` 存在且未结束 → 写入 `attempts.run_id`；不合法 → 400 `bad_request`；不传 → 行为不变（连读/兼容）
- 返回不变：`201 { id, status: "pending" }`（客户端立即拿到 attempt_id 放进列表）
- 额度：沿用现有校验（超限 429 `daily_limit`）；已提交的继续后台评分
- 失败评分：`attempts.status=failed`；客户端用现有 `POST /api/attempts/:id/retry` 重试（不重录）

### 4.5 轮询（现有接口，无需改）

```
GET /api/attempts/status?ids=a,b,c   （≤50 个）
→ { items: [{ id, status, error, scored_at, result: { scores, words, issues, intonation, feedback, recognized_text } | null }] }
```
- 右侧列表每 **1.5s** 轮询「未完成」的 attempt_id；全部完成后停止轮询
- 结果详情复用现有结果页/详情数据（`scores/words/intonation/feedback` + `/api/audio/:id`）

### 4.6 与现有能力的关系
- **单句历史/曲线** `GET /api/sentences/:id/attempts`：不变；某条评分 `done` 后刷新该句历史
- **练习游标** `GET/PUT /api/practice/cursor`：不变；**提交即保存位置**（不依赖评分完成）
- **连读模式**：不传 `run_id` → 完全不受影响
- **每日额度**：异步提交沿用 `assertWithinDailyLimit`；超限提示与现在一致
- **盲测**：练习页不走盲测；`/api/attempts/async` 的 `blind_test_id` 逻辑不变

## 5. 交互设计（四端统一）

### 5.1 主流程

```
进入练习页
  → POST /api/practice/runs（有未结束 run 则恢复）
  → GET /api/practice/runs/current → 右侧「本次练习」列表恢复
  → 上滑/切句：录制 → 停止
      → 立即 POST /api/attempts/async（带 run_id）
      → 不等待评分：item 以「评分中…」出现在右侧列表；提示「已提交，可上滑继续」
      → 用户上滑 → 下一句（当前句位置保存游标）
      → 轮询 status → item 更新为分数（或失败可重试）
  → 右侧列表随时可点：任意 item → 结果详情（音素/词/语调/回放/重试）
  → 「结束本次练习」→ 汇总（本次）
```

### 5.2 手势与入口

| 操作 | 行为 |
|---|---|
| **上滑**（句子卡片区） | 提交当前句（若已录完且未提交）→ 切到下一句；不等待评分 |
| 下滑 | 上一句（不触发提交） |
| **左边缘右滑** | 句子列表抽屉（F-2026-11-16，原有） |
| **右边缘左滑** / 右上角「本次练习 N」按钮 | 右侧「本次练习」列表抽屉（宽屏可常驻右栏） |
| 点列表条目 | 结果详情（全屏页/弹层，复用现有结果页） |
| 结果详情内「重试」 | `POST /api/attempts/:id/retry`（不重录） |
| 「结束本次练习」 | `POST /api/practice/runs/:id/end` → 本次汇总 |

> 手势冲突规则：左边缘（≤20dp）→ 句子列表；右边缘（≤20dp）→ 本次练习列表；中间区域上下滑 → 切句/滚动详情。
> 录音进行中禁用边缘手势；结果详情页内不响应切句手势。

### 5.3 右侧「本次练习」列表

```
┌─ 本次练习 · 待评分 2 ──────────────┐
│ 1. Hello! My name is Lily.      ✅ 82 │
│ 2. I like red apples.           ⏳ 评分中… │
│ 3. Good morning! How are you?   ⏳ 待评分   │
│ 4. The cat is under the chair.  ⚠️ 失败 · 重试 │
│ ...                                  │
│ 已读 6 句 · 已完成 4 · 平均 78（家长可见） │
│ [结束本次练习]                         │
└──────────────────────────────────────┘
```
- 状态图标：`⏳ 待评分/评分中`（可合并显示"评分中…"）、`✅ 分数`（家长）、`⚠️ 失败 · 重试`
- **儿童**：不显示数字分数 → `✓ 读完了` / `评分中…` / `再读一次`；汇总只给鼓励语
- 列表自动滚动到最新一条；顶部显示待评分数（角标）
- 空态：「还没有读句子，读完会自动出现在这里」
- 宽屏（Web/平板横屏）：右侧常驻栏；窄屏/手机：右滑抽屉或右上角按钮呼出
- 列表滚动不打断当前句录音（抽屉不遮挡录音按钮；若遮挡则先关闭）

### 5.4 本次汇总（结束本次练习后）

- 已读句数 / 平均发音（家长）/ 最差 2–3 句（可点开详情）/ 鼓励语
- 操作：「再练一遍本次句子」（新 run，同批句子）/「回首页」/「看本次明细」（右侧列表）
- 不做跨 session 列表；跨 session 趋势看「发音诊断」/单句历史曲线

## 6. 边界与异常

| 场景 | 处理 |
|---|---|
| 提交失败（网络/5xx） | 该条显示「未提交 · 重试」；保留本地录音可重新提交（不能则提示重录）；不自动丢弃 |
| 评分失败（`status=failed`） | 显示「评分失败 · 重试」（`/api/attempts/:id/retry`，不重录） |
| 评分一直未回（>60s） | 标记「评分较慢，可继续读，稍后回来查看」；继续轮询/进入页面时恢复 |
| 上滑时上一句仍在评分 | 允许；不影响新句录音 |
| 同句重复读 | 本次列表出现多条；单句历史曲线也新增点 |
| 结束/离开页面 | 结束时调 end；离开（杀进程）→ 未结束 run 在 30 分钟内重新进入会恢复（resumed=true）；超过 4 小时自动收尾 |
| 每日额度用尽 | 提交返回 429：提示额度用完，停止新录音；已评分/待评条目仍可查看，未提交的保留可稍后重试 |
| 儿童 | 列表/汇总零分数、零 IPA；只给「读完了/继续加油」 |
| 连读模式 | 不传 run_id → 原行为；不受影响 |
| 盲测 | 练习页不参与；接口不变 |

## 7. 验收（四端统一清单）

1. 录完一句后**不等待评分**即可上滑读下一句（卡顿 <300ms 切句）；右侧出现「评分中」条目
2. 连续读 5 句：右侧列表 5 条，状态实时从评分中→分数；点任一 → 详情正确（分数/音素/词/语调/回放）
3. 刷新页面 / 杀进程重进 → 本次列表恢复（服务端 run）；「结束本次练习」后汇总正确
4. 失败重试：评分失败可重试、提交失败可重试；每日限额提示正确
5. 儿童账号：无数字分/零 IPA，列表只显示状态与鼓励
6. 游标/单句历史曲线/连读模式 无回归
7. 左右边缘手势不冲突；宽屏常驻右栏、窄屏抽屉；横屏/平板正常
8. 后端：`check:practice-async` 守卫（run 创建/恢复/结束/越权 404/run_id 归属/status 轮询/儿童载荷零 IPA/连读不受影响）

## 8. 拆分与排期建议

| 阶段 | 内容 | 依赖 |
|---|---|---|
| P1 后端 | 迁移 0029、`/api/practice/runs*`、`/api/attempts/async` 支持 `run_id`、守卫 | — |
| P1 Web | 练习页异步提交 + 上滑切句 + 右侧「本次练习」+ 结果/汇总 | P1 后端 |
| P2 客户端 | iOS / Android / HarmonyOS 同规格实现（复用现有结果页/检查组件；手势与抽屉按各端规范） | P1 后端 |
| P3 优化 | 「读完自动下一句」开关、本次汇总页、跨 session 练习记录页（可选） | P1/P2 |

## 9. 兼容与数据
- 旧客户端继续调同步 `/api/attempts` → 不受影响
- 新客户端切异步后，单句历史/诊断/家长汇总等仍从 `attempts` 读取（`run_id` 可空，不影响）
- 费用：异步评分与同步同价（Azure PA），无新增调用；轮询为本地 API，可忽略
- 清理：`practice_runs` 长期保存（只是元数据）；不删 attempts
