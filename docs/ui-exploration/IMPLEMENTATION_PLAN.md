# Wenku8 Flutter · 晴空液态玻璃（Liquid Glass）UI 探索原型与实现说明

> **分支**：`feat/ui-exploration`（基于 `master` `f052d3b` / `v2.1.6+20106` 创建）  
> **当前状态**：高保真交互原型定稿，**尚未修改任何 Flutter 业务代码**。可在另一台电脑拉取本分支后，直接按本文档将原型视觉与 [`liquid_glass_widgets`](https://pub.dev/packages/liquid_glass_widgets) 真实组件落地到 Flutter 工程。

---

## 1. 交付物目录

- **高保真交互原型**：[`wenku-liquid-glass-prototype.html`](./wenku-liquid-glass-prototype.html)（直接用浏览器打开即可交互：支持 3D 书架左右拖拽/点击抽出、晴空蓝/纯净白焦点卡切换、明亮/暗夜模式切换、顶部搜索展开 `GlassSearchBar`、筛选弹层 `GlassModalSheet`、底部 `GlassTabBar` 拖拽水滴透镜、以及「我的」页实时调节玻璃模糊与通透度）
- **定稿渲染预览图**：[`previews/`](./previews/)
  - 明亮模式总览 / 滚动穿透：[`light-top.png`](./previews/light-top.png) · [`light-scroll-clear-glass.png`](./previews/light-scroll-clear-glass.png)
  - 暗夜模式总览 / 滚动穿透：[`dark-top.png`](./previews/dark-top.png) · [`dark-scroll-clear-glass.png`](./previews/dark-scroll-clear-glass.png)
  - 底部 `GlassTabBar.bottom` 按压/拖拽抬升透镜态：[`dark-tabbar-lifted-lens.png`](./previews/dark-tabbar-lifted-lens.png) · [`light-tabbar-lifted-lens.png`](./previews/light-tabbar-lifted-lens.png)
  - 筛选弹层与控件预览：[`light-modal-sheet.png`](./previews/light-modal-sheet.png) · [`dark-controls-profile.png`](./previews/dark-controls-profile.png)

| 明亮模式（通透清玻璃） | 暗夜模式（通透黑水晶） | 按压拖拽水滴透镜态 |
| :---: | :---: | :---: |
| ![明亮滚动](./previews/light-scroll-clear-glass.png) | ![暗夜滚动](./previews/dark-scroll-clear-glass.png) | ![抬升透镜](./previews/dark-tabbar-lifted-lens.png) |

---

## 2. 已确认的视觉与交互设计定稿

整体保持现有 Wenku8 页面布局结构不做大改，重点升级材质、配色、字重、书籍立体表现与液态玻璃组件：

### 2.1 色彩与轻量排版（明亮 & 暗夜双模式）
- **字重降轻**：主标题与区域标题从原版的 `w700/w800` 收轻至 `Light 300 / Regular 400 / Medium 500`，视觉更透气干净。
- **明亮模式（Ciel 晴空白）**：
  - 画布：`#F5F8FE → #EBF2FC`，顶部柔和天蓝气韵光晕
  - 墨色主文：`#172133`，次文 `#4E5E75`，弱信息 `#8493A9`
  - 强调色：晴空蓝 `#4683EE` / `#2F6CE0`，完成态薄荷绿 `#24A16D`
- **暗夜模式（深空蓝灰）**：
  - 画布：`#0D121C → #141C2B`，顶部微弱极光蓝氛围
  - 主文：`#F0F5FF`，次文 `#A8B7CE`，弱信息 `#7888A2`
  - 强调色：`#76AEFF` / `#91BFFF`，完成态 `#4BD099`

### 2.2 顶部栏与底部栏规则（关键要求）
- **顶部导航栏**：保留 Flutter 原版 `FrostedHeader` 的**半透明渐进模糊**（`ProgressiveBlur`），调轻遮罩雾度，滚动内容从标题与玻璃圆钮下方自然透出。
- **底部完全去除渐变遮罩**：**不要**在底部导航栏下方叠任何渐变/雾面遮罩（即移除或透明化 `DockUnderlay`），让滚动宫格书籍直接顶到屏幕底缘，由悬浮液态玻璃导航栏直接折射下方书封色彩。
- **底部导航栏尺寸与双态**：
  - 保持**原紧凑尺寸**（约 `176 × 46px` 胶囊 + 右侧 `44 × 44px` 悬浮圆钮，不要做大）。
  - **静置选中态**：选中项平整贴合在胶囊内部（暗夜为深邃烟熏内凹透明胶囊 + 亮蓝图标文字，明亮为清透淡白内胶囊 + 亮蓝图标文字），不突出胶囊上下边。
  - **按压 / 拖拽 / 切换态**：选中指示器抬升膨胀为突出胶囊上下边缘的清透水滴折射透镜（`IndicatorLensOptics.native`），带边缘弯月折射与 `1.16×` 微放大，松手后平稳回落贴合进胶囊内部。

### 2.3 极度通透的液态玻璃质感（Clear Liquid Glass）
- 玻璃控件追求**特别通透清亮**的清水玻璃感，避免重乳白/死灰磨砂：
  - 低模糊（约 `blur: 4–6`）+ 极低雾度底色（约 `10%–16%`）+ 高饱和折射 + 锐利 360° 顶部/边缘高光刃，让底层书封颜色与轮廓清晰透出。
  - 对应 `liquid_glass_widgets` 中的 `LiquidGlassSettings.clear(context)` 或低 blur/低 tint 的 `GlassThemeData.ios27()` 调参。

### 2.4 原版 3D 立体书架（白模升级）
- **保留原代码 `ArchiveShelfGeometry` 斜向波浪抽出几何与物理阻尼**（`lib/archive_wave.dart`），不替换为其他粗重 3D 造型。
- 材质升级为**纯白模**（明亮模式 `#FFFFFF` / 极淡灰线框 `rgba(132,142,158,0.28)`；暗夜模式深石板体积 `#1E283B` / 淡蓝灰线框），每本书均支持展示**内嵌图片封面**或**纯白模书名排版**。
- 书架下方聚焦信息与 `< 06 / 13 >` 翻页器整合为一枚 `GlassContainer.card`（支持晴空蓝液态玻璃 / 纯净白液态玻璃两种风格）。

### 2.5 宫格书籍封面（iOS Apple Books 精装书效果）
- 宫格图书调整为 **iOS Apple Books 精装书矩形风格**：
  - 非对称圆角：左侧装订边 `2px`，右侧翻页边 `4.5px`（`BorderRadius.only(topLeft: 2, bottomLeft: 2, topRight: 4.5, bottomRight: 4.5)`）。
  - 左侧真实装订压痕光影渐变叠加（暗缝 + 高光脊 + 书脊卷边柔光）+ 细微内高光边 + 贴地投影。
  - 无封面书籍统一为**纯白模**（明亮 `#FFFFFF` + 淡灰细边框；暗夜 `#1E2738` + 细微亮边），告别生硬纯黑方块。
  - 书籍底部带有一点点柔和**镜像倒影**（有真图封面展示图片倒影，无封面展示白模倒影）。

---

## 3. `liquid_glass_widgets` 接入规范与组件替换清单

参考官方文档与 AI Coding Agent Skill：[pub.dev/packages/liquid_glass_widgets#ai-coding-agent-skill](https://pub.dev/packages/liquid_glass_widgets#ai-coding-agent-skill)（当前最新稳定版 `^1.25.0`）。

### 3.1 必须遵守的 5 条核心规范
1. **带别名引入单一公开入口**（避免与项目内已有 `GlassIconButton`、`GlassMenuItem`、`ProgressiveBlur` 冲突）：
   ```dart
   import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
   ```
   禁止导入 `package:liquid_glass_widgets/src/...`，禁止直接实例化包内私有 `LiquidGlass(...)`（应使用 `lgw.AdaptiveGlass` 或高层 `lgw.Glass*` 组件）。
2. **启动初始化与根部包裹（`lib/main.dart`）**：
   - `main()` 在 `runApp` 之前调用 `await lgw.LiquidGlassWidgets.initialize();` 预热所有 GLSL Shader，防止首帧白屏/卡顿。
   - 用 `lgw.LiquidGlassWidgets.wrap(...)` 包裹 `NovelApp`，**MaterialApp 必须传入 `brightnessResolver: Theme.maybeBrightnessOf`**，否则液态玻璃不会跟随应用内的明亮/暗夜主题切换：
     ```dart
     runApp(
       lgw.LiquidGlassWidgets.wrap(
         adaptiveQuality: true,
         respectSystemAccessibility: true,
         brightnessResolver: Theme.maybeBrightnessOf,
         theme: const lgw.GlassThemeData.ios27(),
         child: NovelApp(...),
       ),
     );
     ```
3. **绝对禁止在折射玻璃内部嵌套折射玻璃（Rule 2）**：
   - 凡放在 `GlassModalSheet`、`GlassGroupedSection` 或聚焦 `GlassContainer.card` 内部的按钮、标签、输入框、分组卡片，统一使用 `surfaceStyle: lgw.GlassSurfaceStyle.solid` 或在外层包裹 `lgw.InheritedGlassSurfaceStyle(surfaceStyle: lgw.GlassSurfaceStyle.solid, child: ...)`。
   - `lgw.GlassSwitch`、`lgw.GlassSlider`、`lgw.GlassSegmentedControl` 属于**瞬态玻璃**（静置零 Shader、按压拖动时才抬升透镜），可安全放在 `solid` 卡片/弹层内部。
4. **使用 v1.x 现代 API，禁止已删除的旧 API**：
   - 底部导航必须用 `lgw.GlassTabBar.bottom`（`GlassBottomBar` 已在 1.0 移除）。
   - 注意回调命名差异：`lgw.GlassButton` 是 `onTap:`，`lgw.GlassIconButton` 是 `onPressed:`。
   - 独立使用的 `lgw.GlassSwitch` / `lgw.GlassSlider` / `lgw.GlassSegmentedControl` 如外层无 `AdaptiveLiquidGlassLayer`，需传 `useOwnLayer: true`。
5. **尊重质量分层与性能降级**：
   - 导航栏、悬浮按钮、弹层与瞬态交互透镜保留默认的 `GlassQuality.premium`（由 `adaptiveQuality: true` 自动在不支持/低端机降级）；不要全局强行锁死 `standard`。
   - 同时接入项目已有的 `PerformanceScope.of(context).glass` 和 `MediaQuery.highContrastOf(context)` 开关。

### 3.2 原型组件 → Flutter `liquid_glass_widgets` 替换映射

| 页面区域 / 原项目组件 | 目标替换组件（`liquid_glass_widgets`） | 说明 |
| :--- | :--- | :--- |
| 主页底部导航栏（`lib/pages.dart` `_HomePageState` 的 `GlassDock`） | `lgw.GlassTabBar.bottom` + 可选 `lgw.GlassTabBarExtraButton` | 默认启用 `IndicatorLensOptics.native` + `IndicatorJellyPhysics.native`；配置紧凑 `barHeight: 48`、清晰通透 `settings: lgw.LiquidGlassSettings.clear(context)` |
| 底部渐变衬底（`lib/app_ui.dart` `DockUnderlay`） | 返回 `const SizedBox.shrink()` 或移除调用 | **彻底移除底部渐变遮罩** |
| 开关 / 滑块 / 分段控制（`lib/glass_controls.dart` 的 `AppGlassSwitch` / `AppGlassSlider` / `AppGlassSegments`） | `lgw.GlassSwitch` / `lgw.GlassSlider` / `lgw.GlassSegmentedControl` | 直接替换内部对 `liquid_glass_easy` 的封装，即可全 App 一次性生效（保留原有 `Semantics`、键盘快捷键、异步防抖与 `AppHaptics`） |
| 通用液态玻璃底座（`lib/app_ui.dart` 的 `LiquidGlass`） | `lgw.AdaptiveGlass` + `lgw.LiquidRoundedSuperellipse` | 统一升级 `GlassIconButton`、`GlassPillButton`、`GlassTextButton`、`GlassDock`（阅读器工具栏）和搜索框外框的底层折射光学 |
| 分类下拉与弹出菜单（`lib/library_toolbar.dart`、`showGlassMenu`） | `lgw.GlassPullDownButton` / `lgw.GlassMenu`（或经 `LiquidGlass` 升级的 `GlassOverlaySurface`） | 保持现有锚点变形过渡与无障碍语义 |
| 搜索框（`lib/app_search_field.dart`） | `lgw.GlassSearchBar` 或由 `lgw.AdaptiveGlass` 驱动的清透搜索胶囊 | 保留现有 `controller`、`focusNode`、`inputKey` 与清空按钮契约 |
| 底部弹层（`showJellySheet`） | `lgw.GlassModalSheet` 或 `lgw.AdaptiveGlass` 弹层 + `InheritedGlassSurfaceStyle(solid)` | 防止弹层内部控件二次折射 |
| 3D 书架下方聚焦信息卡（`lib/archive_wave.dart`） | `lgw.GlassContainer.card`（或 `lgw.AdaptiveGlass` 卡片）+ 内部 `solid` 控件 | 整合书名、作者/状态、进度条、`< 06 / 13 >` 翻页与打开按钮 |

---

## 4. 逐文件实施路线图（供另一台电脑继续开发）

按以下顺序在 `feat/ui-exploration` 分支中实施：

1. **安装依赖与初始化**
   - 执行 `flutter pub add liquid_glass_widgets`（确认 `pubspec.yaml` 中版本为 `^1.25.0`）。
   - 编辑 `lib/main.dart`：在 `main()` 中调用 `await lgw.LiquidGlassWidgets.initialize()`，用 `lgw.LiquidGlassWidgets.wrap(adaptiveQuality: true, respectSystemAccessibility: true, brightnessResolver: Theme.maybeBrightnessOf, theme: const lgw.GlassThemeData.ios27(), child: ...)` 包裹 `NovelApp`。

2. **主题配色、轻字重与移除底部渐变**
   - 编辑 `lib/archive_design.dart`、`lib/app_palette.dart`、`lib/app_ui.dart`：
     - 将默认 `ArchiveDesign` 与 `AppTonalColors` 的明亮/暗夜配色更新为 Ciel 晴空白 / 深空蓝灰体系。
     - 将 `ArchiveMasthead`、`ArchiveSection`、`ArchiveRouteTitle` 的字重降轻为 `w400/w500`。
     - 将 `DockUnderlay` 改为 `const SizedBox.shrink()`（移除所有页面底部渐变）。
     - 调轻 `FrostedHeader` 的遮罩透明度以保持顶部通透。

3. **替换液态玻璃核心控件**
   - 编辑 `lib/glass_controls.dart` & `lib/app_ui.dart` (`AppControls`)：将 `AppGlassSwitch`、`AppGlassSlider`、`AppGlassSegments` 底层由 `liquid_glass_easy` 替换为 `lgw.GlassSwitch`、`lgw.GlassSlider`、`lgw.GlassSegmentedControl`（传 `useOwnLayer: true`）。
   - 编辑 `lib/app_ui.dart` (`LiquidGlass`, `GlassOverlaySurface`)：底层改为 `lgw.AdaptiveGlass(shape: lgw.LiquidRoundedSuperellipse(borderRadius: ...), settings: ...)`，采用低雾度清透玻璃参数，并在 `GlassOverlaySurface` 内层加 `lgw.InheritedGlassSurfaceStyle(surfaceStyle: lgw.GlassSurfaceStyle.solid, child: ...)`。
   - 编辑 `lib/pages.dart`（`_HomePageState` 底部导航）：将主页面底部 `GlassDock` 替换为紧凑尺寸的 `lgw.GlassTabBar.bottom`（保留 `_selectTab`、`_scrollTabToTop`、搜索展开淡出动画与无障碍语义）。

4. **升级 3D 立体书架与 iOS 书籍封面**
   - 编辑 `lib/archive_wave.dart` & `lib/archive_spine_title.dart`：
     - 将 3D 书脊、顶面、封面的材质配色调整为纯白模（明亮）与深石板立体（暗夜）+ 淡灰线框，减轻书脊字重。
     - 将窄屏下方的书名栏 + `< 08 / 20 >` 升级为聚焦液态玻璃卡片。
   - 编辑 `lib/app_ui.dart` (`NovelCover`) & `lib/book_collection_grid.dart` (`BookGridTile`)：
     - 为 `NovelCover` 增加 iOS Apple Books 精装书非对称圆角（`2 / 4.5`）、左侧装订压痕渐变高光叠加、纯白/深蓝灰无封面排版与投影。
     - 在 `BookGridTile` 封面下方添加柔和的 `10–12px` 裁剪镜像倒影（复用同一 `NovelCoverImage` Provider，避免重复解码），并将标题字重降为 `w400/w500`。

5. **必须保留的已有修复（严禁回退！）**
   - **v2.1.4 封面防闪烁修复**：保留 `NovelCoverImage` 稳定缓存键、`CoverArrival(identity:)`、`ReaderIllustrationCache` 缓存策略与 `LocalLibraryPreferences.refresh()` 变更判断。
   - **v2.1.6 Hero 飞行防双黄下划线修复**：保留 `NovelCover` 中 `Hero.child` 为外层 `Container(width: width, height: height)`（供 `endpointWidth` 读取），并在 `flightShuttleBuilder` 内保留 `Material(type: MaterialType.transparency)` 与无封面文本的 `TextDecoration.none`。

6. **验证与打包**
   - 将 `pubspec.yaml` 版本号递增至 `2.1.7+20107`（高于 `master` 的 `2.1.6+20106` 以便 Android 覆盖安装）。
   - 执行 `flutter analyze --no-pub lib` 确保 0 error / 0 warning。
   - 真机或模拟器分别验证：**明亮模式**、**暗夜模式**、**3D 书架滑动**、**底部 `GlassTabBar.bottom` 点击与拖拽抬升水滴透镜**、**筛选弹层与滑块/开关交互**、**阅读器往返封面不闪烁 & 无封面 Hero 飞行无黄线**。
