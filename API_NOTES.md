# Buddy 加油站接口说明 (来源与待核验事项)

## 信息来源

本项目默认端点来自 2026 年两篇社区实测文章 (腾讯云开发者社区):

1. 《一个 WorkBuddy 账号每天自动签到, 我写了个脚本彻底躺平》(2026-08)
   https://developer.cloud.tencent.com/article/2731386 — 含完整 Python 脚本与响应字段
2. 《连续签到 47 天, 我是怎么让 WorkBuddy 自己领积分的》(2026-11)
   https://developer.cloud.tencent.com/article/2787141 — 域名差异、code 10001、旅行接口

这两篇文章均声称在真实环境跑通 (连续签到 47 天、余额 4700 等实测数据), 可信度较高, 但**本 App 的默认值未经我方在真机上独立验证** —— 上线前请按下方"人工核验清单"确认一次。

## 已确认的接口信息 (社区实测)

### 签到状态查询

```
POST https://www.codebuddy.cn/v2/billing/meter/checkin-activity-status
Authorization: Bearer <accessToken>
X-User-Id: <uid>            ← 必需! 多篇社区实测确认 (2026-12 修订)
Content-Type: application/json
Body: {}
```

响应: `{ "code": 0, "msg": "...", "data": { "checkin_dates": ["2026-12-11", ...], "streak_days": 47, ... } }`

- 判断"今天是否已签": `data.checkin_dates` 是否包含今天日期 (本 App 同时兼容 `today_checked_in` 布尔字段)
- `streak_days`: 连续签到天数; `balance`: 积分余额 (部分响应含此字段)

### 领取签到

```
POST https://www.codebuddy.cn/v2/billing/meter/daily-checkin
Authorization: Bearer <accessToken>
X-User-Id: <uid>            ← 必需!
Body: {}
```

- 成功: `code: 0`
- **`code: 10001` + HTTP 400 = 今天已签到 (正常业务返回, 不是错误)** —— App 已按幂等处理
- 签到后 App 会再查一次状态接口, `checkin_dates` 包含今天才判定"领取成功"

### Buddy 旅行 (可选附加收益)

```
POST https://www.workbuddy.cn/activity/growth/buddy/travel/status   # 状态
POST https://www.workbuddy.cn/activity/growth/buddy/travel/claim    # 到达领取
POST https://www.workbuddy.cn/activity/growth/buddy/travel/depart   # 派遣出发
```

- 域名与签到接口不同, 路径不带 `/v2` —— 正常现象, App 已按此配置
- 状态字段: `state` = `idle` / `traveling` / `arrived`; `daily_limit_reached`
- 派遣前置条件 (App 已实现): `state == idle` 且 `daily_limit_reached != true` 才发 depart 请求

### 域名备注

- 社区文章一使用 `www.codebuddy.cn`, 文章二提到 `copilot.tencent.com` —— 两个域名均实测可用, App 默认前者, 可在设置中切换

## accessToken 从哪里来

| 场景 | 来源 |
|---|---|
| App 内网页登录 | 登录完成后自动扫描 localStorage 中 JWT 形态的 token 并存 Keychain (可能捕获不到, 视站点实现而定) |
| 手动粘贴 (兜底) | 桌面端 Web 登录后 F12 → Application → Local Storage 找 accessToken 复制; 或其他你本人授权渠道获取 |
| 桌面客户端登录态 | 客户端 5.6.2+ 的登录态文件已 AES-256-GCM 加密, **iOS App 无法直接读取**, 不依赖此渠道 |

## 上线前人工核验清单

在真机上完成以下验证 (全部是"正常登录 + 正常调用", 不涉及任何绕过):

1. **状态接口连通性**: 添加账号 → 首页点「查询」→ 卡片显示"今日已签到/未签到 · 连续 N 天"即通; 若显示"业务返回异常 code=xxx", 把原始 JSON (记录详情页可见) 与本文档字段对比, 必要时在设置页调整 URL
2. **领取闭环**: 未签到状态下点「立即领取」→ 应显示"领取成功", 打开 WorkBuddy 客户端加油站页面核对积分 +100
3. **幂等验证**: 已签到状态下点「立即领取」→ 应显示"今日已领取", 且不发额外领取请求 (记录页不会有新领取记录, 只有查询)
4. **Token 有效期**: 观察 3-7 天, 若出现"登录失效", 记录失效周期 —— 决定是否需要自动续期机制 (当前版本会提示重登)
5. **旅行接口方法**: 若旅行接口实际是 GET 而非 POST, 修改 `RewardService.fetchTravelStatus/travelAction` 中的 method (一处改动)
6. **响应字段变化**: 平台若调整字段名, App 内置的容错解析 (JSONExplorer) 会尽量兼容; 也可在设置页改 URL, 字段映射改动在 `RewardService.swift` 顶部, 集中且注释明确

## 明确不做的事

- 不绕过验证码 / 登录保护 / 反机器人机制
- 不伪造登录状态, 不伪造领取成功
- 不批量注册或操作非本人账号
- 自动化遵循幂等 (已签不发请求) 与频率限制 (冷却 + 账号间隔)
