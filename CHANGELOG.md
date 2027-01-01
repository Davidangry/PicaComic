# 更新与修复日志 (Changelog)

## v4.2.11-fix.1 (2027-01-01)

### 修复 (Fixes)
- **修复绅士漫画 (wnacg / htmanga) 进入阅读页全部报 403 错误的问题（Windows & Android 通用）**：
  - 根因：绅士漫画图库接口 `/photos-gallery-aid-<id>.html` 返回的正文图片链接现已增加防盗链签名查询参数（如 `?verify=1798804800-...`）。原 `HtmangaNetwork.getImages` 使用正则 `(?<=//)[\w./\[\]()-]+` 提取 URL，未匹配 `?` 和 `=`，导致签名参数被截断，请求图片时全部返回 `HTTP 403 Forbidden`。
  - 修复：将正则更新为 ``(?<=//)[^\\"'<>|`\s]+``，完整保留图片 URL 及其查询签名参数。
  - 修复：调用 `/photos-gallery-aid-<id>.html` 时改为 `cache: false`，避免软件默认的 24 小时页面缓存（`CacheExpiredTime.short`）复用已过期的 `verify` 签名链接。
- **修复绅士漫画详情页封面与可选字段解析容错**：
  - 修复 `getComicInfo` 中 `coverPath.replaceRange(6, 8, "")` 仅假设四斜杠 `////` 导致双斜杠 `//` 封面链接被截坏的问题，统一规范化为 `https://<host/...>`。
  - 为简介、上传者、头像、投稿数等节点补充空安全处理，防止页面缺少可选字段时详情页解析崩溃。
- **修复损坏的 `.data` 漫画源数据文件导致应用初始化失败的问题**（参考上游 Issue #291 / PR #295）：
  - 在 `ComicSource.loadData()` 中捕获 JSON 解析异常并回退为空数据，避免阻断后续 `AppTranslation.init()` 触发 `LateInitializationError`。
- **放宽阅读自动翻页时间间隔上限至 1 分钟（60s）**：
  - 将全局阅读设置（`lib/pages/settings/reading_settings.dart`）和阅读器内设置面板（`lib/pages/reader/reading_settings.dart`）的自动翻页间隔滑块上限从 `20s` 调整为 `60s`（步进 1s），并添加范围 clamp 保护。
- **修复无签名配置文件时 Android APK 无法构建的问题**：
  - 在 `android/app/build.gradle` 中判断 `key.properties` 是否存在，缺失时自动回退至默认调试签名，并新增 `.github/workflows/build_android_windows.yml` 支持在 GitHub Actions 一键构建 Android APK 与 Windows 发行包。
