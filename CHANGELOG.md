# 更新与修复日志 (Changelog)

## v4.2.11-fix.2 (2027-01-02)

### 修复 (Fixes)
- **修复绅士漫画 (wnacg / htmanga) 打开多章节合集作品时阅读页显示“未知错误”的问题**：
  - 根因：绅士漫画新增“合集/章节”类作品（列表页显示为 `2 話`、`5 話` 等）。合集索引页 `/photos-index-aid-<合集ID>.html` 仅包含章节目录，真正的图片在章节页 `/photos-gallery-aid-<章节ID>.html` 中；应用却把合集 ID 当作普通图库 ID 请求 `photos-gallery-aid-<合集ID>.html`，该页只返回一张占位图。`getImages` 解析到 0 张图片且不返回错误信息，导致阅读页 `errorMessage` 为空并显示“未知错误”。
  - 修复：在 `getComicInfo` / 新增的 `getChapters` 中解析合集的章节目录（`[data-chid]`，兼容列表模式与缩略图模式、章节分页及倒序），详情页展示章节列表，阅读器按章节 ID 加载图片并支持切换章节；`HtReadingData` 记录章节列表，历史记录可恢复到具体章节和页码。
  - 修复：列表/首页卡片对合集显示 `N 話` 而非 `N Pages`，并避免将章节链接误解析为作品标签。
  - 兜底：`getImages` 在页面无图片时回退加载合集第一章；仍无图片时返回明确错误信息“未找到图片”，不再出现“未知错误”。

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
- **适配 nhentai 新版 SvelteKit 前端 / API v2（修复解析报错）**：
  - 根因：nhentai 官网已重构为 SvelteKit 前端，旧版 HTML DOM 解析器（`h3#gallery_id`、`div#cover > a > img`、`div.gallery` 等）失效并触发 `Null check operator used on a null value`。
  - 修复：将 `NhentaiNetwork`（首页热门与最新、加载更多、搜索、分类/标签、随机推荐、详情、评论、阅读图片列表、收藏）全面迁移至官方 `/api/v2` JSON 接口，并解码标题 HTML 实体。
- **补充绅士漫画搜索排序选项并优化无选项源的搜索界面**：
  - 为绅士漫画（`htmanga`）新增搜索排序选项（最新发布 / 最早发布 / 相关度）。
  - 在 `SearchResultPage` 中，当某漫画源未定义 `searchOptions` 时自动隐藏“搜索选项”按钮，避免弹出空白对话框。
- **放宽阅读自动翻页时间间隔上限至 1 分钟（60s）**：
  - 将全局阅读设置（`lib/pages/settings/reading_settings.dart`）和阅读器内设置面板（`lib/pages/reader/reading_settings.dart`）的自动翻页间隔滑块上限从 `20s` 调整为 `60s`（步进 1s），并添加范围 clamp 保护。
- **修复无签名配置文件时 Android APK 无法构建的问题**：
  - 在 `android/app/build.gradle` 中判断 `key.properties` 是否存在，缺失时自动回退至默认调试签名，并新增 `.github/workflows/build_android_windows.yml` 支持在 GitHub Actions 一键构建 Android APK 与 Windows 发行包。
