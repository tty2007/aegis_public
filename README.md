# Aegis

**Aegis** 是一款基于 **Flutter + Supabase** 构建的双人协作待办、月历日程、专注计时与轻陪伴应用。支持个人独立使用，也可通过 **8 位空间邀请码** 与学习搭子、情侣、闺蜜或兄弟绑定双人空间，实现待办进度共享、日程同步、实时轻敲与天气关怀、音乐联动及语音速记。

---

## 核心功能

### 1. 账号体系与双人共享空间
* **邮箱 + 微信一键登录**：支持邮箱密码注册/登录与移动端 **微信一键登录**（基于 `fluwx` + 腾讯云北京 SCF 主力节点 / Supabase `wechat-auth` Edge Function 自动兜底），支持在邮箱账号内 **绑定 / 解绑微信**（带确认弹窗并展示已绑定微信昵称），绑定后两种登录方式共享同一份账号与数据。
* **快捷配对**：支持生成与复制 **8 位空间邀请码**（24 小时有效期），打开应用自动识别剪贴板邀请码一键加入；支持随时自主退出并完整保留个人数据。
* **多关系主题**：内置 **学习搭子**、**情侣**、**闺蜜**、**兄弟** 四种空间关系模式，自动切换轻敲按钮配色与互动文案。
* **轻敲、天气提醒与双向回执**：一键向对方发送轻敲或天气关怀提醒，支持搭档在线/活跃状态检测；天气提醒支持实时触达（震动 + 通知 + Toast），收到方可在收件箱点击 **「收到」**，发送方实时看到 **「对方已收到」**。
* **动态收件箱与专属备注**：自动归集收发轻敲、天气关怀、贴士更新、待办完成及日程变更记录；支持为搭档设置仅本机可见的专属备注。
* **顶部看板与自动天数**：支持自定义多条顶部轮播贴士，内置纪念日累计天数换算，并在搭档更新贴士或当地出现恶劣天气时柔和提示。

### 2. 月历、年视图与节假日
* **丝滑月视图 ↔ 年视图转场**：
  * 全屏 3×4 疏朗年视图（极速 `CustomPainter` + `TextPainter` 缓存绘制，外层 `Listener` 绕过惯性吞点击）；
  * 支持 **双指向内捏合** 实时跟手收拢变形至年视图（双指锁定不误触发左右翻月）；
  * 点击任意月份后，大月历卡片从对应方位无缝放大展开（单一进度控制器驱动、平板宽屏自动归顶）。
* **农历、节气与「休 / 班」角标**：
  * 纯 Dart 离线农历算法（1900–2100，零联网、零依赖），展示公/农历传统节日（含除夕）、二十四节气与农历日期；
  * 接入 `timor.tech` 免费接口按年本地持久化缓存法定节假日与调休补班，日期格右上角展示精致的 **「休 / 班」** 角标。
* **日程管理**：按日管理学业与日常安排，支持重复日程、默认提前提醒时间及双端变更通知。

### 3. 环境天气、AQI 与音乐联动
* **环境天气动效**：支持晴/夜/阴/雾/风/雨/雪/雷暴等动态背景层（浅/深色自适应，强度可调）。
* **多源天气与位置能力**：
  * 优先读取 Supabase 共享网格缓存（`0.1°` 约 10km 脱敏取整），未命中时调用 **和风天气**（经 Supabase Edge Function `qweather-proxy` 代理，失败自动回退 Open-Meteo）；
  * 城市搜索采用 **Open-Meteo 优先 + 搜不到时和风 GeoAPI 兜底**（服务端 24 小时关键词缓存），过滤机场/车站 POI，完整标注等级与上下级行政区；
  * 逆地理编码支持 BigDataCloud + Nominatim 双源中文 **「市 区」** 返回，并保护本地中文名不被英文缓存覆盖；
  * 免费接入 **Open-Meteo 空气质量（`空气优 · AQI xx`）** 与 **未来 6 小时降雨带伞提醒**（0 和风额度）；
  * 基于已有日出/日落时间展示本地与搭档城市的 **日出日落氛围倒计时**（零额外 API 成本）。
* **正在听的歌联动（Android）**：原生 `NotificationListenerService` + `MediaSessionManager` 严格白名单仅读取 **QQ音乐 / 网易云音乐 / 汽水音乐** 正在播放的歌名、歌手与状态，实时同步至双人空间并可在「我的」页一键唤起对应音乐 App。

### 4. 日常待办、番茄钟与交互体验
* **日常待办**：支持列表 / **3D 倾斜块状卡片** 双视图切换、物理惯性拖拽排序、精确到分钟的 DDL 提醒、过期自动顺延及已完成待办自动清理。
* **悬浮语音速记**：全局可拖拽吸附边缘的语音按钮，说话即可自动提取时间与日期创建待办或日程。
* **番茄钟与成就系统**：专注计时与阶段成就统计。
* **桌面小组件与节日限定**：支持 Android 桌面看板小组件（`home_widget`），以及圣诞季彩灯/帽饰/烟花/祝福贺卡等限定彩蛋。
* **性能优化与视觉细节**：
  * **纤薄液态玻璃底栏** + **首帧后分帧静默预热 `IndexedStack`**（每页 `RepaintBoundary` 缓存，切页保留完整淡入/上浮/缩放动画且零重建卡顿）；
  * **清晰的设置分组**：`待办与日程` / `双人陪伴与互动` / `外观与环境` / `通知与保活` / `关于`，二级子条目带左侧竖线引导线并支持逐项裁切滑出/收回；
  * **自动化发版**：内置 `release.py`，自动递增构建号、编译 Release APK、推送 Git 并发布至 GitHub / Gitee（支持应用内检测更新）。

---

## 技术栈

| 类别 | 技术选型 |
| :--- | :--- |
| **前端框架** | Flutter (Material 3 · 浅色/深色主题自适应 · Android / iOS / Desktop) |
| **后端与同步** | Supabase (Auth · PostgREST 增量同步 · Edge Functions · `pg_cron`) |
| **微信登录加速** | `fluwx` + 腾讯云北京 SCF（主力，国内直连微信）+ Supabase `wechat-auth`（兜底） |
| **天气与历法** | 和风天气（Ed25519 JWT 代理）· Open-Meteo（搜索/AQI/降雨/兜底）· BigDataCloud / Nominatim · `timor.tech` · 纯 Dart 离线农历 |
| **网络与存储** | `dio` (连接池复用) · `shared_preferences` (本地缓存与持久化) |
| **系统与原生能力** | Android `MediaListenerService` (白名单音乐联动) · `home_widget` · `geolocator` · `speech_to_text` · `flutter_local_notifications` · `flutter_foreground_task` · `vibration` |
| **构建与发布** | Python 3 (`requests`) · GitHub API · Gitee OpenAPI |

---

## 目录结构

```text
android/app/src/main/kotlin/com/aegis/public_app/
├── MainActivity.kt              # Flutter MethodChannel（aegis/now_playing 等）
├── MediaListenerService.kt      # 白名单音乐播放监听（QQ音乐 / 网易云 / 汽水音乐）
└── widget/AegisHomeWidgetProvider.kt  # Android 桌面看板小组件

lib/
├── core/                        # 全局设置、常量与环境配置、空间主题、会话保活、自动更新
├── pages/                       # 登录配对、待办、月历/年视图、日程编辑、番茄钟、我的、设置
├── services/                    # 账号空间、云端同步、天气/AQI/降雨、农历节假日、音乐联动、收件箱、通知、触觉、保活
├── widgets/                     # 液态玻璃底栏、气泡下拉框、动效组件、天气叠加层、收件箱、配对与提示弹窗
└── main.dart                    # 应用入口、生命周期管理、增量同步与实时信号调度

supabase/functions/
├── qweather-proxy/index.ts      # 和风天气实况、日出日落与城市搜索兜底代理（含缓存）
└── wechat-auth/index.ts         # 微信 OAuth 登录、邮箱账号绑定 / 解绑（兼容 sb_secret_*）

release.py                       # 一键版本号递增、APK 打包与双平台发布脚本
```

---

## 快速开始

### 1. 环境准备
* Dart SDK `^3.14.2` / Flutter SDK（支持 Android 构建）
* Python `>= 3.10`（如需使用 `release.py`，需安装 `pip install requests`）
* 一个已配置基础表（`profiles`、`spaces`、`items`、`weather_cache`）的 Supabase 项目

### 2. Supabase 可选扩展配置
1. **微信绑定映射表**（用于邮箱账号绑定/解绑微信，仅服务端 Secret key 可访问）：
   ```sql
   create table if not exists public.wechat_bindings (
     openid text primary key,
     user_id uuid not null,
     email text not null,
     updated_at timestamptz not null default now()
   );
   alter table public.wechat_bindings enable row level security;
   ```
2. **Edge Functions 与 Secrets**：
   * `qweather-proxy`：需配置 `QWEATHER_PRIVATE_KEY`（可选 `QWEATHER_HOST` / `QWEATHER_ISS` / `QWEATHER_SUB` / `QWEATHER_KID`）；
   * `wechat-auth`：需配置 `WECHAT_APP_ID`、`WECHAT_APP_SECRET`（建议在函数设置中关闭 `Verify JWT with legacy secret` 以支持未登录调用）；
   * 如需更快的国内微信登录，可将同逻辑 Node.js Web 函数部署至腾讯云/阿里云国内节点，使用 `sb_secret_...` Secret key 替代即将废弃的旧版 JWT `service_role` key。

### 3. 本地运行与编译
```bash
# 安装依赖
flutter pub get

# 调试运行（若未配置默认值，可通过 dart-define 注入）
flutter run \
  --dart-define=SUPABASE_URL=你的Supabase项目URL \
  --dart-define=SUPABASE_ANON_KEY=你的Supabase_Anon_Key

# 构建 Release 安装包
flutter build apk --release
```

> **签名提示**：当 `android/key.properties` 存在时，`debug` 与 `release` 模式都会使用 `aegis_release.jks` 签名，便于在 IDE 中直接点击运行即可调试微信一键登录。如遇旧 Debug 包签名冲突，先卸载旧包再运行一次即可。

### 4. 一键打包与发布（GitHub + Gitee）
在项目根目录创建 `.release.env` 文件并填入凭据：

```env
SUPABASE_URL=https://your-project.supabase.co
SUPABASE_ANON_KEY=your-anon-key

GITHUB_OWNER=你的GitHub用户名
GITHUB_REPO=仓库名
GITHUB_TOKEN=你的GitHub_Token

GITEE_OWNER=你的Gitee用户名
GITEE_REPO=仓库名
GITEE_TOKEN=你的Gitee私人令牌
```

运行发布脚本：

```bash
python release.py
```

---

## 隐私与权限说明

所有敏感权限均遵循 **「默认关闭、按需申请、可随时撤回」** 原则，完整条款可在应用内 **「设置 → 关于 → 用户协议与隐私政策」** 查看：
* **粗略位置（`ACCESS_COARSE_LOCATION`）**：仅开启环境天气动效且未手动选择城市时申请，经纬度按 `0.1°`（约 10km）取整脱敏，不申请精确 GPS。
* **通知使用权（`BIND_NOTIFICATION_LISTENER_SERVICE`，可选）**：仅开启「正在听的歌联动」时申请，代码层面严格包名白名单仅读取 QQ音乐 / 网易云音乐 / 汽水音乐 的歌名、歌手与播放状态，不读取任何其他应用通知内容。
* **麦克风（`RECORD_AUDIO`）**：仅主动使用语音速记时调用，转文字后立即删除本地录音。
* **通知与闹钟 / 前台服务 / 剪贴板**：仅用于提醒送达、后台同步保活及配对页本地识别 8 位邀请码。
