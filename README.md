# 文库 · Wenku8 Flutter（液态玻璃版）

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-cover-dark.svg" />
    <img src="docs/images/readme-cover-light.svg" width="100%" alt="文库 · Wenku8 Flutter 液态玻璃版" />
  </picture>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Edition-%E6%B6%B2%E6%80%81%E7%8E%BB%E7%92%83%E7%89%88%20%C2%B7%20Liquid%20Glass-2F6CE0?style=flat-square" alt="液态玻璃版 · Liquid Glass Edition" />
  <img src="https://img.shields.io/badge/Version-v2.1.8%2B20137-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Version v2.1.8+20137" />
  <img src="https://img.shields.io/badge/Flutter-3.41.9-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter 3.41.9" />
  <img src="https://img.shields.io/badge/Liquid%20Glass-liquid__glass__widgets%20%5E1.25.0-6E8EF5?style=flat-square" alt="Liquid Glass" />
  <a href="assets/licenses/GPL-3.0.txt"><img src="https://img.shields.io/badge/License-GPL--3.0-blue?style=flat-square&logo=gnu&logoColor=white" alt="GPL 3.0" /></a>
</p>

本仓库主版本（`master`）为 **「文库 · 液态玻璃版（Liquid Glass Edition）」**，基于 [Wenku8 Flutter](README_ZH.md) 本地阅读客户端打造。在完整保留超大 EPUB 极速导入、离线排版阅读、书签批注、听书与统计报告等核心能力的基础上，围绕 **iOS 27 通透液态玻璃材质、3D 精装立体书架（CoverFlow）、右起竖排宋体精装封面、全链路深浅色自适应与渲染性能功耗优化** 进行了全面升级。

> [!IMPORTANT]
> - **主版本包名与平滑升级**：主分支 Android 包名为 `org.mewx.wenku8_flutter.wenku_local`，应用名称为 **文库**，可直接覆盖升级本仓库既有旧版（如 `v2.1.6+20106`），完整保留书库与阅读进度；同时与上游「轻小说文库」包名独立，互不干扰。
> - **本地阅读与免费声明**：本项目为第三方开源阅读客户端，仅提供阅读界面与本地书籍管理，不运营在线书库、不内置任何小说资源，完全免费且遵循 [GPL-3.0](LICENSE) 开源许可。

---

## 目录

- [一、液态玻璃版核心亮点](#一液态玻璃版核心亮点)
- [二、界面与交互预览](#二界面与交互预览)
- [三、核心阅读与本地书库能力](#三核心阅读与本地书库能力)
- [四、关键模块与代码结构](#四关键模块与代码结构)
- [五、本地构建与签名指南](#五本地构建与签名指南)
- [六、版本演进记录](#六版本演进记录)
- [七、相关文档与开源许可](#七相关文档与开源许可)

---

## 一、液态玻璃版核心亮点

### 1. 液态玻璃（Liquid Glass）视觉与交互体系
- **引入 `liquid_glass_widgets`（`^1.25.0`）**：启动阶段通过 `LiquidGlassWidgets.initialize()` 预热 GLSL Shader，根部使用 `LiquidGlassWidgets.wrap(...)` 配合 `brightnessResolver: Theme.maybeBrightnessOf` 实时响应应用内明亮 / 暗夜切换。
- **底部悬浮胶囊导航栏（`GlassTabBar.bottom`）**：
  - 首页底部「书架 / 我的」与阅读统计页底栏统一使用 `LiquidGlassSettings.clear` 清玻璃配置（`barHeight: 48`、`iconSize: 18`、`labelFontSize: 10.5`），支持静置平整内嵌胶囊与按压/拖拽抬升水滴折射透镜双态物理动画。
  - 去除底部遮罩渐变（`DockUnderlay`），滚动书籍封面可直接穿过悬浮玻璃栏并产生实时折射。
  - **主题切换瞬时护眼配色**：切换日/夜模式瞬间，底栏图标与文字立即应用默认色（白天黑色、夜间白色），待主题过渡稳定后再恢复 `GlassContentAwareScope` 自动对比度采样。
- **瞬态交互控件与防双重折射**：
  - 全 App 开关、滑块与分段控件升级为 `lgw.GlassSwitch`、`lgw.GlassSlider`、`lgw.GlassSegmentedControl`。
  - 弹窗与玻璃卡片内部通过 `InheritedGlassSurfaceStyle(surfaceStyle: GlassSurfaceStyle.solid)` 严格隔离，杜绝玻璃套玻璃带来的二次折射与过绘。
- **全新统一线稿图标**：更新首页底栏「书架」为翻开书本图标，全局「搜索」统一为极简圆环放大镜，「导入」更新为右下角开口折角文档与向下箭头图标；优化首页顶部与书签卡片操作按钮间距。

### 2. 3D 精装立体书架（CoverFlow）与竖排宋体无封面设计
- **原尺寸满幅硬壳呈现**：封面采用 `30:41` 原比例边缘到边缘全出血直出展示（`NovelCover(hardcover: true)`），移除外层白框与编号水印，视觉聚焦封面本身。
- **右起竖排宋体精装封面**：无图片封面统一升级为柔和炭灰布纹渐变 + `0.65px` 极细白边 + 左侧装订压痕，主标题采用细衬线/宋体右起竖排（支持自动双列、竖排括号与数字旋转），左侧配精致竖排作者副列，兼顾白天与纯黑夜读的实体书典藏质感。
- **3D 书架极克制封面取色微光晕**：在 3D 书架背后叠加零模糊开销的径向渐变微光（直接复用 `CoverGlowColor` 缓存），仅在焦点书整数切换时 `420ms` 平滑过渡，滚动零重绘。
- **实体精装细节建模**：
  - 哑光炭黑书脊（`#202020`），克制柔和的棚拍高光过渡，保留经典宋体/衬线书脊排布、字号比例与底部空心圆标；
  - 顶部内凹白页块沿斜向 `4.5px` 圆角切线自然收口，消除顶部接缝与右侧黑边，并移除多余地面投影；
  - 支持全宽横向延伸（`horizontalBleed`）无左右裁切遮挡，同步 `_ArchiveSnapPhysics` 视口步距计算；
  - 扩展 `_LazyArchiveCover` 懒加载窗口范围，确保右侧露出的待浏览书籍封面也能及时加载显示。

### 3. 全链路深色/夜读对比度与主题切换稳定性修复
- **阅读页全部提示与浮层统一适配**：
  - 排查并修复 `_ReaderPageState` 在 `ReaderAppearance` 外层调用 `showNovelFeedback` 导致浅色 App + 夜读纯黑背景下提示文字呈黑色的问题，全部 24 处阅读页提示（含「再滑动一次退出阅读」「点击屏幕显示控件」「已划线并保存到书签」等）统一收口至 `_themedContext`。
  - 修复阅读页划词工具栏复制提示（「已复制」「复制失败，请重试」）、长按移除插图确认弹窗、阅读纪念弹窗及其保存提示、阅读页底栏禁用态图标/文字在黑色背景下的颜色错配。
  - `NovelFeedbackNotice` 通过 `ReaderAppearance.inherit` 继承实时阅读器外观，并在深色/黑色背景统一强制使用高对比度纯白文字（`Colors.white`）。
- **主题切换按钮不失效**：统一 `Atmosphere` 在深浅模式下的 Widget 树结构（恒定双层 `DecoratedBox`），避免切主题触发本地书架子树销毁重建并清空顶部导入/搜索回调；同时在 `_LocalLibraryPageState.dispose()` 中增加回调归属校验。

### 4. 渲染性能与机身发热优化
- **共享背景采样（Backdrop Batching）**：在 `NativeGlassGroup`、首页 `HomeShell`、统计页 `ReadingStatisticsPage` 与书签页操作按钮行接入 `lgw.GlassBackdropGroup` / `lgw.GlassBackdropGroup.hoisted`，大幅减少单帧全屏帧缓冲拷贝次数（约降低 60%–80%）。
- **热管理与降级协同**：在 `GlassAdaptiveScopeConfig` 中开启 `frostStep: true`，并让 `LiquidGlass` 遵守 `GlassAdaptiveScopeData.effectiveQuality` 动态质量上限，同时兼容低性能模式与高对比度无障碍降级。
- **消除无效重绘与高频采样**：移除底部导航栏静置态常驻 `Opacity(opacity: 1.0)` 合成层；阻断 3D 书架横向滚动事件向 `GlassContentAwareScope` 冒泡，并将亮度采样间隔调整为 `240ms`。
- **封面取色并发队列与离屏撤单（`CoverGlowColor`）**：将封面底部取色限制为最多 2 路并发、LIFO 优先当前可见书与内存已缓存字节，卡片滚出屏幕即撤掉未开始的解码任务，并配合高速惯性滑动避让与真 LRU 缓存，消除快滑冗余解码。
- **弹层选中态与胶囊按钮细节打磨**：统一修复 `GlassTextButton` 在深/浅选中态下图标未随文字反色的问题；设置/面板选项按钮采用精致圆角矩形（`13dp`），其余操作按钮与上下「全部书籍」筛选按钮统一为与 `GlassTabBar.bottom` 同源的真半圆胶囊弧度并去除筛选按钮内部多余空隙。

---

## 二、界面与交互预览

> 以下为 `feat/ui-exploration` 设计阶段的高保真预览图，仓库内亦附带可直接用浏览器打开的交互原型：[`docs/ui-exploration/wenku-liquid-glass-prototype.html`](docs/ui-exploration/wenku-liquid-glass-prototype.html)。

| 明亮模式（通透清玻璃） | 暗夜模式（深空夜读） | 底部导航抬升水滴透镜 |
| :---: | :---: | :---: |
| ![明亮模式](docs/ui-exploration/previews/light-scroll-clear-glass.png) | ![暗夜模式](docs/ui-exploration/previews/dark-scroll-clear-glass.png) | ![抬升透镜](docs/ui-exploration/previews/dark-tabbar-lifted-lens.png) |

更多设计细节与组件映射可查阅：[液态玻璃 UI 探索原型与实现说明](docs/ui-exploration/IMPLEMENTATION_PLAN.md)。

---

## 三、核心阅读与本地书库能力

本分支完整继承 `master` 的本地阅读与工程优化成果：

- **超大 EPUB 极速导入与按需读取**
  - 移除单本 EPUB 512 MiB 限制，支持最高 2 GiB 累计解压，兼容含大体积音视频资源的 EPUB；
  - 支持默认「关联原文件」按范围流式读取与原生 SHA-256 指纹校验，结合 SAF 租约复用与翻页/滚动后台预读，保障多图大书流畅阅读；
  - 支持 TXT、EPUB、MOBI / AZW / AZW3 / PRC、FB2、PDF、DOC / DOCX、RTF、HTML、Markdown、ZIP 等格式，支持自定义分卷、封面替换与批量整理。
- **高度可定制的沉浸阅读器**
  - 支持**上下滚动、横排翻页、竖排翻页**与平板双页对开，提供段落接续、纸页翻动、平移、覆盖、渐隐等多种翻页动效；
  - 每本书独立保存字体、字号、字重、字间距、行距、四边页边距、纸张配色与自定义背景图；
  - 支持 EPUB 标题/图片圆角 CSS、注音、注释弹窗、双语显示过滤、章内/整书搜索、音量键翻页、自动阅读与原图缩放保存。
- **书签、词典、听书与统计**
  - 长按划词一键划线存书签（默认蔷薇样式）、批注管理、精美摘录卡片导出与阅读纪念弹窗；
  - 支持导入 MDict / StarDict / Kindle 离线词典本地查词；
  - 支持自然在线音色、自定义 Microsoft SSML 接口与系统 TTS 引擎，支持 0.5–3× 倍速、段落跟随、定时停止与锁屏控播；
  - 内置多维度阅读统计、8 套风格化阅读报告导出、Android 桌面小组件、局域网跨设备续读以及 WebDAV / OpenList / S3 云端同步。

---

## 四、关键模块与代码结构

| 路径 | 职责说明 |
| :--- | :--- |
| `lib/main.dart` | 应用入口、`LiquidGlassWidgets.initialize()` 预热、`LiquidGlassWidgets.wrap` 与 `frostStep` 自适应配置 |
| `lib/app_ui.dart` | 全局主题 `novelTheme`、`Atmosphere` 稳定双层背景、`LiquidGlass` / `GlassOverlaySurface` 液态玻璃组件与封面 `NovelCover` |
| `lib/app_interactions.dart` | 全局顶部玻璃提示 `showNovelFeedback` / `NovelFeedbackNotice`（深色纯白字色与 `ReaderAppearance` 实时继承） |
| `lib/native_effects.dart` | `NativeGlassGroup` 与 `lgw.GlassBackdropGroup` 共享背景采样封装 |
| `lib/glass_controls.dart` | `AppGlassSwitch`、`AppGlassSlider`、`AppGlassSegments` 瞬态玻璃控件封装 |
| `lib/archive_wave.dart` | 3D 精装立体书架（CoverFlow）渲染、惯性吸附物理与右侧封面懒加载 |
| `lib/archive_shelf_geometry.dart` | 3D 书本封面尺寸、书脊宽度、间距与视口比例几何计算 |
| `lib/archive_spine_title.dart` | 3D 书脊竖排文字、宋体字重比例与底标绘制 |
| `lib/archive_icon_fold_art.dart` | 自定义线稿矢量图标（书架、搜索、导入等） |
| `lib/pages.dart` | 首页导航壳 `HomeShell`（`GlassTabBar.bottom` + 主题切换默认配色）、书架与核心阅读器 `ReaderPage` |
| `lib/local_library_page.dart` | 本地书架页面、顶部工具栏与 3D 书架横向全出血承载 |
| `lib/reading_statistics_page.dart` | 阅读统计页（与首页统一 `GlassTabBar.bottom` 液态玻璃底栏与背景共享采样） |
| `lib/bookmark_library_page.dart` | 书签与划线库（操作按钮组间距与共享背景采样优化） |
| `lib/reader_appearance.dart` | 阅读器独立纸张/夜读主题 `ReaderAppearance` 及其子树继承机制 |
| `lib/reader_selection.dart` | 阅读页划词选区工具栏与复制反馈主题修正 |
| `lib/reading_moments_ui.dart` | 阅读纪念弹窗（继承阅读器主题与玻璃外观） |
| `docs/ui-exploration/` | 高保真 HTML 交互原型、定稿渲染图与实施路线图 |

---

## 五、本地构建与签名指南

### 环境要求
- **Flutter SDK**：`3.41.9`（stable，Dart `3.11.5`，与 `pubspec.lock` 及 `docs/RELEASING.md` 严格对齐）
- **JDK**：OpenJDK 17
- **Android SDK**：Compile/Target SDK 36（兼容 SDK 35）、NDK `28.2.13676358`、CMake `3.22.1`

### 1. 拉取依赖与静态检查
```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub lib
```

### 2. 编译 Android Release APK
```sh
flutter build apk --release --no-pub --target-platform android-arm,android-arm64,android-x64
```
构建产物位于 `build/app/outputs/flutter-apk/app-release.apk`。

### 3. 签名配置说明
- 正式签名配置通过本地未入库的 `android/key.properties` 与密钥库文件提供，**切勿将签名配置或私钥提交到仓库**。
- 在新机器恢复加密签名备份，请参考 [签名恢复说明](signing/README.md) 与 [Android 构建指南](docs/RELEASING.md)。

---

## 六、版本演进记录

- **`v2.1.8+20137`（当前主版本 · 液态玻璃版）**
  - 正式将 `feat/ui-exploration` 合并至 `master` 主分支，明确标明主版本为 **「文库 · 液态玻璃版（Liquid Glass Edition）」**，恢复主包名 `org.mewx.wenku8_flutter.wenku_local` 以支持既有版本平滑覆盖升级；
  - 除设置/选项按钮保持 `13dp` 圆角矩形外，其余全部操作按钮与上下两处「全部书籍」筛选按钮统一升级为与 `GlassTabBar.bottom` 同源的真半圆胶囊弧度，并去除筛选按钮内部冗余空隙；
  - 无图片封面升级为右起竖排宋体精装排版（含炭灰布纹渐层、微亮书边、竖排括号防孤立与自动双列，并精炼字号比例）；
  - 3D 书架背后新增极克制的封面取色径向微光晕；
  - 修复弹层内深色选中按钮图标未反色为白色的问题，并收敛 `GlassTextButton` 过大圆角与选项组排版间距；
  - 修复阅读页滑动退出提示在 `Overlay` 触发 `ParentDataWidget` 灰屏的问题；
  - 封面取色升级为 2 路并发上限 LIFO 队列 + 离屏撤单 + 高速惯性滑动避让 + 真 LRU 缓存，并将 `pubspec.lock` 严格对齐至 Flutter `3.41.9`。
- **`v2.1.8+20131`**
  - 统一排查并修复阅读页滑动退出提醒（「再滑动一次退出阅读」）、全部 24 处阅读页提示、划词复制提示、插图移除弹窗、阅读纪念弹窗及底栏禁用态在纯黑/深色背景下的文字颜色与玻璃适配；`NovelFeedbackNotice` 深色模式统一纯白字色并支持 `ReaderAppearance` 实时继承。
- **`v2.1.8+20130`**
  - 首页底部「本地」更名为「书架」并更新书架、搜索、导入自定义线稿图标；
  - 统计页底部导航栏统一为首页同款 `GlassTabBar.bottom` 清玻璃效果与日/夜瞬时默认色逻辑。
- **`v2.1.8+20129`**
  - 性能与发热深度优化：接入 `GlassBackdropGroup` / `hoisted` 共享背景采集、启用 `frostStep` 热降级、移除导航栏多余 `Opacity` 层并阻断 3D 书架横向滚动触发亮度采样；
  - 调整书签页操作按钮间距，修复深浅模式切换时底部导航栏默认图标色与对比度采样衔接。
- **`v2.1.8+20128` 及前期迭代**
  - 修复切换深/浅模式后本地书架顶部导入、搜索按钮失效与间距过近问题；
  - 3D 立体书架全面升级为满幅精装硬壳风格（`30:41` 原尺寸封面直出、无缝内凹白页块、全宽横向延伸无遮挡、无底影、右侧封面预加载）；
  - 接入 `liquid_glass_widgets` 并完成晴空/深空液态玻璃视觉体系与交互原型定稿。
- **`v2.1.6+20106`（`master` 基线）**
  - 超大 EPUB 无感翻页加载与导入加速、返回书架防闪烁、无封面 Hero 转场防黄线等核心引擎修复。

---

## 七、相关文档与开源许可

- [简体中文原版功能总览（上游）](README_ZH.md) · [English README](README_EN.md)
- [液态玻璃 UI 探索原型与实现说明](docs/ui-exploration/IMPLEMENTATION_PLAN.md)
- [Android 构建指南](docs/RELEASING.md) · [阅读器说明](docs/READER.md) · [网盘导入指南](docs/CLOUD_IMPORT.md) · [搜索指南](docs/SEARCH.md) · [第三方组件说明](docs/THIRD_PARTY.md)

### 致谢与许可
感谢上游项目 [Wenku8_Flutter](https://github.com/mikufoxxx/Wenku8_Flutter) 及本项目使用的所有开源组件、字体作者与社区贡献者：
- **源码许可**：[LICENSE](LICENSE) / [GPL-3.0](assets/licenses/GPL-3.0.txt)
- **可下载字体**：遵循各自 SIL OFL 1.1 许可
- **在线语音适配**：`edge-tts`（[LGPL-3.0](assets/licenses/edge-tts.txt)）
- 详见 [NOTICE](NOTICE) 与 [第三方组件说明](docs/THIRD_PARTY.md)
