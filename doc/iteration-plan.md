# cclyric 迭代计划（HarmonyOS 7 / API 26 · OpenHarmony 7.0 / 6.1 LTS）

> 文档日期：2026-12-29
> 代码基线：`main` @ `f19228f`（工作区另有未提交的 `build-profile.json5` 本地签名配置）
> 组件版本：`@seagazer/cclyric` 1.1.4
> 需求来源：用户（2026-12-29）「根据最新 HarmonyOS 和 OpenHarmony 版本，深入分析当前项目，设计一份迭代计划」；仓库内 `performance-analysis.md`（2026-08-30）
> 范围声明：本文件是调研/设计产出，不构成实施授权。所有改动均要求**不改变公开 API 与既有视觉行为、不重设计已稳定的渲染架构**（NodeContainer/NodeController/RenderNode 自绘 + LazyForEach + 状态管理 V2）。
> 证据口径：本文中的平台结论来自官方文档/本地 SDK 声明（L1 静态核对）；性能目标均为**设计假设**，需在迭代 2 开始前用基线实测确定。

---

## 1. 结论摘要

1. **平台已换代**：HarmonyOS 7（API 26.0.0）于 2026-08-28 发布并已成为推荐基线；截至 2026-12-01，API 26 设备占比 89.20%（IT之家引官方口径），6.1.1(24) 占 6.30%、6.1.0(23) 占 3.05%。OpenHarmony 侧：6.1 LTS（API 23）是长期支持基线，7.0 Release（API 26）已于 2026-08 发布。API 26 起版本号改为 SemVer（`26.0.0`），`modelVersion`/`targetSdkVersion` 等配置格式同步变化。
2. **项目当前落后一代**：`build-profile.json5` 仍为 `targetSdkVersion 6.1.1(24)`、`compatibleSdkVersion 5.0.2(14)`、只声明 `runtimeOS: HarmonyOS`，`modelVersion` 6.1.0；本机 DevEco Studio 已是 26.0.0（内置 SDK 26.0.0.105），并另有 OpenHarmony SDK 23（6.1.0.32）。升级到 26 基线的改动面很小（lib 仅用 `@ohos.*` 标准图形/ ArkUI 接口，未踩 26 的行为变更清单），但**必须做**，否则 target 24 无法获得 API 26 行为保护与新 API，也与项目“OpenHarmony + HarmonyOS 双运行时”的定位不符。
3. **上次性能分析仍有约 60% 未落地**：`performance-analysis.md` 的 P0 五项中仅完成 P0-1（批量 `applyConfig`，但构造器仍重复测量一次）、P0-2（颜色/对齐轻量 setter）；P0-3/P0-4/P0-5 未做；P1 四项均未完成或只完成一半（已预计算 word 前缀宽度、已做自适应 ticker）。此外本次又发现若干**正确性/生命周期/多形态**问题（见 §3.4）。
4. **建议基线**（详见 §2.3 与 §6 决策点）：
   - `compileSdkVersion`：26.0.0（不显式写，随 DevEco 26 内置 SDK）；
   - `targetSdkVersion`：`"26.0.0"`；
   - `compatibleSdkVersion`：保持 `"5.0.2(14)"`（覆盖存量设备且不缩小接入面；26 新 API 用 `deviceInfo.apiAvailable('26.0.0')` 守卫）；
   - `modelVersion`：`"26.0.0"`（`oh-package.json5` 与 `hvigor/hvigor-config.json5` 两处保持一致）；
   - 新增 `runtimeOS: OpenHarmony` product，双运行时验证基线为 OpenHarmony 6.1 LTS（API 23）与 7.0（API 26）。
5. **迭代主线**（5 个迭代，版本号按连续递增设计：1.1.5 → 1.1.6 → 1.1.7 → 1.1.8 → 1.1.9，每个迭代对应一个独立版本；总工作量设计估算约 10–13.5 人日，未含真机排队与发布审批）：

| 迭代 | 主题 | 版本 | 核心产出 | 估算 | 依赖 |
| --- | --- | --- | --- | --- | --- |
| I0 | 平台基线与工程护栏 | 1.1.5 | API 26 配置基线、OpenHarmony product、行为变更回归、可运行的校验入口 | 1.5–2 人日 | 无 |
| I1 | 测量与布局正确性地基 | 1.1.6 | 统一测量契约（advance width / 行高）、行高实测、居中/换行修复、纯逻辑单测 | 2–2.5 人日 | I0 |
| I2 | 性能收口 | 1.1.7 | 完成 P0-3/P0-4/P0-5/P1-1~P1-4 剩余项 + 新发现性能项，带前后度量 | 3–4 人日 | I1（测量契约） |
| I3 | 生命周期、健壮性与多形态 | 1.1.8 | 控制器解绑、节点 dispose、鼠标滚轮/2in1、空态响应式、边界加固 | 2–3 人日 | I2 |
| I4 | API 26 / OpenHarmony 7 能力收口与发布 | 1.1.9 | 守卫式接入可验证的 API 26 能力、文档/测试矩阵收口、ohpm 发布 | 1.5–2 人日 | I3 |

---

## 2. 平台基线（核对日期 2026-12-29）

### 2.1 HarmonyOS 版本与工具链

| 版本 | 发布时间 | 状态/建议 | 备注 |
| --- | --- | --- | --- |
| 6.0.0(20) / 6.0.1(21) / 6.0.2(22) | 2025-09-25 / 2025-11-20 / 2026-01-21 | 存量 | 设备占比均 <1%（截至 2026-12-01） |
| 6.1.0(23) | 2026-04-20 | 存量 | 设备占比 3.05% |
| 6.1.1(24) | 2026-05-26（DevEco 6.1.1.300 补丁 07-29） | 存量 | 设备占比 6.30%；官方建议新应用直接升 26.0.0 |
| **26.0.0（HarmonyOS 7）** | **2026-08-28**（官方版本清单；部分新闻记 08-29） | **推荐使用/推荐升级** | API 版本号改 SemVer；SDK 26.0.0.105；DevEco Studio 26.0.0.821 |
| 26.0.1 | 2026-11-30（Beta 2026-11-10） | 按需使用/尝鲜 | 增量特性（子进程查询、预加载 NavDestination 等），不进入本计划主线 |

- 设备占比（截至 2026-12-01，IT之家引华为开发者官网口径）：API 26.0.0 **89.20%**、6.1.1(24) 6.30%、6.1.0(23) 3.05%、6.0.2(22) 0.96%、6.0.1(21) 0.29%，更早版本均 ≤0.12%。
- 版本号与配套（DevEco Studio 26.0.0 新增特性页）：
  - `modelVersion` = **26.0.0**（开发态版本号）；
  - `compileSdkVersion` = 26.0.0；`compatibleSdkVersion` 最低 4.0.0(10)；`targetSdkVersion` 可选 4.0.0(10)~26.0.0，且必须满足 `compatible ≤ target ≤ compile`；
  - 自 API 26 起上述字段统一为字符串（如 `"26.0.0"`），低于 26 的兼容版本仍用旧格式（如 `"5.0.2(14)"`）；
  - 配套工具：Hvigor 6.26.x、ohpm 26.0.0.630、Node.js 24（DevEco 26 内置）。
- 本机环境核对：`/Applications/DevEco-Studio.app` 版本 26.0.0；内置 `sdk/default/sdk-pkg.json` 为 HarmonyOS 26.0.0 / `26.0.0.105`（API 26）；另有 `/Users/seagazer/Library/OpenHarmony/Sdk/23`（`apiVersion 23`，`6.1.0.32`）。

### 2.2 OpenHarmony 版本

| 版本 | API | 时间 | 备注 |
| --- | --- | --- | --- |
| OpenHarmony 6.1 Release | 23 | 2026-03（仓库标签 `OpenHarmony-v6.1-Release`） | 本地 OpenHarmony SDK 23 对应 6.1.0.32 |
| **OpenHarmony 6.1 LTS** | 23 | 2026-07-31 正式转 LTS（5-28 预发布） | 社区长期支持基线；LTS 策略改为自 6.1 起每两年一次（下一为 8.1，约 2028） |
| **OpenHarmony 7.0 Release** | 26 | 2026-08（代码 08-21 上传 GitCode） | 与 HarmonyOS 7 同 API 26 底座；版本号规则同步 SemVer |

> 说明：OpenHarmony 6.1 LTS / 7.0 Release 的精确 release notes 本次未能从官方 docs 站点直读（页面需 JS 或路径变更），上表日期来自 IT之家/百科等二手来源，**执行 I0 时须以 OpenHarmony 官方 release notes 复核**。

### 2.3 对本项目的基线建议

| 配置项 | 当前（`f19228f`） | 建议 | 依据 |
| --- | --- | --- | --- |
| `modelVersion`（`oh-package.json5:2`、`hvigor/hvigor-config.json5:2`） | `6.1.0` | `26.0.0`（两处同步） | DevEco 26 开发态版本号；两文件必须一致 |
| `compileSdkVersion` | 未显式写（随本机 DevEco/SDK） | 26.0.0（不显式写，随 DevEco 26 内置 SDK） | HarmonyOS 工程可省略，写了只能配配套版本 |
| `targetSdkVersion`（`build-profile.json5:23`） | `"6.1.1(24)"` | `"26.0.0"` | API 26 为推荐版本，且是行为变更前向开关 |
| `compatibleSdkVersion`（`build-profile.json5:22`） | `"5.0.2(14)"` | 保持 `"5.0.2(14)"` | 已覆盖几乎全部设备；缩小兼容面无收益 |
| `runtimeOS` products | 仅 `HarmonyOS` | `HarmonyOS` + `OpenHarmony` 双 product | 项目定位双运行时，目前只有 HarmonyOS 有构建路径 |
| 依赖 `@seagazer/ccplayer`（`oh-package.json5:11`） | `^1.2.9`（锁到 1.3.2） | 保持；OpenHarmony product 需与 demo 解耦（见 D2） | ccplayer 为 byteCodeHar 且 metadata `compatibleSdkType: HarmonyOS` |
| 设备类型（`lib/src/main/module.json5`、`entry/src/main/module.json5`） | `default`、`tablet` | 评估增加 `2in1`（随 I3 鼠标滚轮适配一起验证） | HarmonyOS 7 面向多形态；当前无 2in1/PC 验证 |

### 2.4 API 26 行为变更与本项目影响核对（官方《变更说明总览 26.0.0》，2026-11-11 更新）

| 变更条目 | 生效规则 | 对本项目影响 | 处置 |
| --- | --- | --- | --- |
| notofonts 三方件小语种字体升级变更 | 全部生效 | **有**：字体度量可能变化，影响换行/居中/行高 | I0 做 API 24 vs 26 视觉回归；I1 统一测量契约 |
| 内置文本的组件文本样式优化 | target ≥ 26 | **可能有**：空歌词提示 `Text` | I0 回归空态文案样式 |
| 沉浸光感新增生效约束 / 组件阴影模糊半径规格变更 | target ≥ 26 | 无（未用系统材质/阴影） | 记录豁免 |
| List 组件 `onScrollVisibleContentChange` 行为变更 | target ≥ 26 | 无（未用该事件；仅用 `onScrollIndex`/`onScrollStart`/`onScrollStop`） | 记录豁免 |
| NodeAdapter `onAttachToNode` 触发时机变更 | target ≥ 26 | 无（未用 NodeAdapter） | 记录豁免 |
| `@ReusableV2` 复用 `reuse` 属性支持动态标识 | 全部生效 | 无（未用 `@ReusableV2`） | 记录豁免 |
| 阴影模糊半径 / LayoutPolicy.matchParent / WithTheme / EmbeddedComponent 等 | target ≥ 26 | 无 | 记录豁免 |
| 默认浏览器权限 / Agent Framework / Web / 公共事件 / 权限策略等 | — | 无 | 记录豁免 |

**API 26 可选项（本轮只采用有明确收益且可守卫的）**：

| 能力 | 首次版本（本地 SDK 核对） | 结论 |
| --- | --- | --- |
| `deviceInfo.apiAvailable('26.0.0')` | 26.0.0（`@ohos.deviceInfo.d.ts:643`） | **采用**：统一 API 版本守卫（替代示例中的 `sdkApiVersion >= 18`） |
| `Paragraph.setParagraphCachesEnabled` / `forceReuseRasterResult` / `getVisibleTextRanges` | 26.0.0（`@ohos.graphics.text.d.ts:1488` 起） | **评估后采用**：仅在基准显示优于自管缓存时启用，用 `apiAvailable` 守卫 |
| `Font.getTextPathWithFallback`、`Canvas.drawGlyphs`、`Path` 新接口 | 26.0.0 | 不采用（无需求） |
| `RenderNode.backgroundBlur / contentBlur / foregroundBlur` | 26.0.0（`arkui/RenderNode.d.ts`） | 不采用（超出极简范围） |
| 全局复用池 `reusePool: 'shared'`、`poolAccepts`；`LazyColumnLayout` 等 | 26.0.0（`component/common.d.ts:84` 等） | 不采用（不改已稳定渲染架构，见 ADR-02） |
| `@ComponentActive` / `@ComponentInactive` | 26.0.0 Beta2 | 挂起（装饰器不便按 API 守卫；待未来提高 min API 再议） |
| 系统材质 `systemMaterial` / 沉浸光感 | 26.0.0 | 不采用（非需求，保持极简视觉） |

---

## 3. 当前项目深入分析

### 3.1 架构与数据流

```
setLyric / 字号·字体·缩放变化 / 尺寸变化
  └─ scheduleDataSourceRebuild (setTimeout 0 合并同帧多次调用)
       └─ setDataSource: 全量重建
            ├─ LyricLayoutService.buildDisplayLines (Paragraph / Drawing 贪心换行)
            ├─ createLrcView → new LrcLineView → NodeController/RenderNode (LrcTextView)
            ├─ ListAdapter.clear(false) + addData + notifyDataReload (LazyForEach 全量刷新)
            └─ scrollToIndex + restoreFocusLine

updatePosition(position)  [外部进度 + 内部 16~250ms 自适应 ticker]
  ├─ resolveFocusIndex (二分)
  ├─ changeFocusLine → focusView.stop()/markHighlight() + scrollToIndex(animated)
  └─ focusItem.view.play → LrcTextView.update
       ├─ KRC: updateDrawingWidth (线性扫词，读预计算 wordPrefixWidths) + invalidate
       └─ LRC: 仅在 isHighlight 翻转时 invalidate

用户滚动/触摸
  └─ LyricScrollCoordinator: onScrollIndex/onScrollStart/onScrollStop/onTouchDown/onTouchEnd
       ├─ centerLrcLine → 默认 seek UI 时间 + onScrollChanged
       ├─ isUserMoving → seek UI 显隐 + onScrollStateChanged
       └─ auto-hide 定时器 (autoHideSeekUIDelay)
```

### 3.2 代码地图

| 文件 | 行数 | 职责 | 关键点 |
| --- | --- | --- | --- |
| `lib/src/main/ets/CcLyricController.ets` | 268 | 公开控制器；样式链式 setter、数据/进度入口 | `resize()` 与 `invalidate()` 两条通知通道（`:244-250`） |
| `lib/src/main/ets/view/CcLyricView.ets` | 562 | 公开组件；回调绑定、时间线、ticker、List/seek UI、FadeOverlay | `onResize` `:90-96`、`onAttributeChanged` `:97-116`、`setDataSource` `:274-325` |
| `lib/src/main/ets/view/LrcLineView.ets` | 562 | `NodeController` 包装 + 内部 `LrcTextView : RenderNode` | `aboutToResize` `:111-135`、`applyConfig` `:279-304`、`applyTextMetrics` `:310-349`、`updateDrawingWidth` `:446-479` |
| `lib/src/main/ets/view/LyricLayoutService.ets` | 268 | 换行、显示行切分、KRC word 归属 | `paragraphCache` `:16`、`measureLinesByDrawing` `:79-91`、`splitWordsByLines` `:192-238` |
| `lib/src/main/ets/view/LyricScrollCoordinator.ets` | 171 | 焦点行、居中行、用户滑动状态 | `onScrollStart` `:74-76`、`resolveFocusIndex` `:105-152` |
| `lib/src/main/ets/extensions/ListAdapter.ets` | 122 | `IDataSource` 适配 | 支持增量通知但当前只走 `clear + reload` |
| `lib/src/main/ets/bean/*.ets` | 126 | `Lrc`/`LrcLine`/`LrcWord`/`AlignMode`/`LyricDisplayLine`/`LyricTimelineItem` | 稳定数据结构 |
| `lib/src/main/ets/extensions/{ColorHelper,Extension,MediaLogger}.ets` | 143 | 颜色解析、工具、日志 | 存在少量死代码（§3.5） |
| `entry/src/main/ets/pages/*.ets` | 1177 | 示例：默认 seek UI、自定义 seek UI、MockData 解析器 | `deviceInfo.sdkApiVersion >= 18` 守卫在 `CcLyricViewSample.ets:61`、`CustomSeekUISample.ets:43` |
| `entry/src/test/ets/StringParserTest.ets` | 56 | 唯一单测 | **未被测试入口引用（无 List.test.ets），实际不可运行** |

### 3.3 与 `performance-analysis.md`（2026-08-30）的对照

> 该分析写于 `b7d2df7` 之后、`d1423aa` 之前；随后 `d1423aa`、`f19228f` 已处理一部分。

| 编号 | 优化点 | 当前状态 | 证据 |
| --- | --- | --- | --- |
| P0-1 | 创建时 6 次重复测量 | **部分完成**：已合并为 `applyConfig` 一次，但 `LrcTextView` 构造器仍先用默认值完整测量一次，`aboutToResize` 再覆盖 → 仍是 **2 次** | `LrcLineView.ets:187-194`、`:111-135` |
| P0-2 | 颜色/对齐触发重测量 | **已完成**（`LrcTextView` 层）：颜色只改 Brush + `invalidate`；对齐只 `invalidate`；setter 有旧值比较 | `LrcLineView.ets:201-261` |
| P0-3 | `onAttributeChanged` 无差别全量遍历 | **未完成**：仍 `JSON.stringify(controller)`（debug 关闭也执行），仍遍历全部 item，且在循环内逐项 `resolveColor` | `CcLyricView.ets:97-116`、`:495-514` |
| P0-4 | `lineSpace`/`alignMode` 变化触发全量重建 | **未完成**：二者仍 `resize()` → `onResize` → `scheduleDataSourceRebuild` | `CcLyricController.ets:69-73`、`:156-160`；`CcLyricView.ets:90-96` |
| P0-5 | `getLineCount()` 每次 `split('\n')` | **未完成**：ListItem 高度构建时仍反复 split | `LrcLineView.ets:89-94`、`CcLyricView.ets:190-192` |
| P1-1 | KRC 扫词每帧线性扫描 | **部分完成**：已预计算 `wordPrefixWidths`（去掉每帧 native 测量）并缓存 shader；但 `updateDrawingWidth`、`resolveNextRefreshDelay`、`resolveNextEventTime` 仍是 O(words) 线性扫描 | `LrcLineView.ets:446-479`、`CcLyricView.ets:416-462` |
| P1-2 | 数据源全量重建对象开销 | **未完成**：`clear(false)` + 全量 new + `notifyDataReload`；`wordList.slice` 每个 display line 一次；`LazyForEach` 未设 `cachedCount` | `CcLyricView.ets:274-325`、`:176-208`；`LyricLayoutService.ets:258` |
| P1-3 | `paragraphCache` 无界增长 | **未完成**：Map 无容量上限，仅 typeface 变化时 clear；key 为 `text_width_fontSize` | `LyricLayoutService.ets:16`、`:34-51`、`:240-242` |
| P1-4 | `buildWordPrefixWidths` N 次 native 测量 | **未完成**：每词拼接前缀后 `TextBlob+measureWidth`，O(words) 次 native 测量 + O(n²) 字符串拼接 | `LrcLineView.ets:389-405` |
| P2 | `splitWordsByLines` 正则替换等 | **未完成** | `LyricLayoutService.ets:212` |

### 3.4 本次新发现的问题（按严重度）

| ID | 级别 | 位置 | 问题 | 建议方向 |
| --- | --- | --- | --- | --- |
| C1 | **P0（正确性）** | `CcLyricView.ets:190-192`、`LrcLineView.ets:329-342`、`CcLyricController.ets:14`、`README.md:110-116` | ListItem 高度硬编码 `textSize * 2.0 * lineCount`（vp），与实际字体度量（尤其自定义 `NotoSerifCJK.ttc`、大字号、emoji fallback）不一致，可能裁切或与相邻行重叠；`setTextSize` 注释写 `fp`、README 写 `vp`、实现用 `vp2px`，单位文档不一致 | 高度取实测行高 × 行数并缓存；统一并修正单位文档（建议保持 vp 行为，避免破坏现有布局） |
| C2 | **P1（正确性）** | `LrcLineView.ets:319-327`、`:377-381`、`LyricLayoutService.ets:134-140` | 文本宽度用 `TextBlob.makeFromString(...).bounds()`（ink 边界，不含 advance/侧边距，尾随空格宽度为 0），用于换行与居中会产生偏差 | 统一改为 advance 宽度测量；需先实测 `Font.measureText` 与 `bounds` 差异及空白字符行为 |
| C3 | **P1（生命周期）** | `CcLyricView.ets:67-117`、`:119-123`、`CcLyricController.ets:255-267` | `aboutToAppear` 向 controller 注册 4 个回调，`aboutToDisappear` 未解绑；controller 复用/重建时旧 view 被闭包滞留，或两个 view 共享 controller 时后者覆盖前者 | `aboutToDisappear` 解绑（仅当仍指向自身）；明确文档“单 view 绑定”契约 |
| C4 | **P1（资源）** | `LrcLineView.ets:111-143` | `NodeController` 未实现 `aboutToDisappear`/`onDetach`，`RenderNode`/`FrameNode` 未显式 `dispose()`（API 12 可用），换歌/回收依赖 GC，存在 native 节点内存峰值风险 | 验证 `NodeContainer` 销毁时机后释放；`onDetach`（API 18）需按兼容性护栏处理 |
| C5 | **P1（多形态）** | `LyricScrollCoordinator.ets:74-76`、`:167`；`CcLyricView.ets:221-226` | `onScrollStart` 不置 `isUserMoving=true`（仅 touch down 置位）；鼠标滚轮/触控板/无障碍滚动看不到 seek UI，且焦点变化仍自动 `scrollToIndex` 与用户滚动打架 | `onScrollStart` 同步置位并派发状态；在 2in1/平板外设场景验证 |
| C6 | **P2（正确性）** | `CcLyricView.ets:239-243` | 空歌词态 `Text(emptyHint)` 直接读 `controller.getTextSize()/getTextColor()`，无响应式依赖；空态下改颜色/字号不刷新 | 把 empty 样式纳入 `@Local` 或由属性变更触发刷新 |
| C7 | **P2（性能）** | `CcLyricView.ets:105-114`、`:495-514` | `onAttributeChanged` 在 item 循环内逐项 `resolveColor`，Resource 颜色会触发 N 次 `getColorSync`；且主题/深浅色变化不会重新解析（未观察到，仅代码推断） | 循环外解析一次并缓存；主题响应按“不做运行时换肤”原则挂起，仅保证 Resource 解析不重复 |
| C8 | **P2（规范）** | `CcLyricViewSample.ets:61`、`CustomSeekUISample.ets:43` | 用 `deviceInfo.sdkApiVersion >= 18` 做兼容判断，官方自 API 26 推荐字面量版本 + `apiAvailable`（且 `sdkApiVersion` 语义为 OpenHarmony 底座） | 统一迁移到 `apiAvailable`（需按官方兼容性保护文档校验版本字面量格式） |
| C9 | **P2（边界）** | `LrcLineView.ets:535-561`、`LyricScrollCoordinator.ets:74-103` | KRC 显式换行 + 多子行时高亮 shader 用统一的 `textWidth`/`endX`，各行起始 x 不同，边缘场景可能错位；`supportSeek=false` 时 `onScrollStateChanged` 在手指抬起即 false（列表仍在惯性滑动）语义需明确 | 补边界用例并修正 shader 计算；在 README 明确滚动状态回调语义 |
| C10 | **P2（性能）** | `CcLyricView.ets:274-325`、`LyricLayoutService.ets:79-140` | 全部换行/测量在 UI 线程同步执行，长歌词（数百行）首屏与切换可能掉帧；自定义字体路径 `measureLinesByDrawing` 每行 O(log n) 次 `TextBlob` 分配 | I2 先测基线；若 T1 超目标再做分片构建，不贸然引入跨线程（原生文本对象线程亲和） |

### 3.5 工程化、测试与文档现状

| 项 | 现状 | 影响 |
| --- | --- | --- |
| 单测 | 只有 `entry/src/test/ets/StringParserTest.ets`，没有 `List.test.ets`/测试入口，`entry/build-profile.json5` 无测试配置 | 已写单测实际不执行；布局/滚动纯逻辑无测试 |
| CI/校验脚本 | 无 `.github`、无 `scripts/`、无 `hvigorw` 文件入库 | 依赖 IDE 手工构建，回归证据不可复现 |
| OpenHarmony 构建 | `build-profile.json5` 只有 HarmonyOS product；entry 依赖 `@seagazer/ccplayer`（metadata `compatibleSdkType: HarmonyOS`） | 无法证明 OpenHarmony 可用；“OpenHarmony & HarmonyOS” 宣示缺少证据 |
| 代码检查 | 无 `code-linter.json5` | 属性更新/API 兼容告警缺静态把关 |
| 文档 | `README.md` 与 `lib/README.md` 字节级相同（重复）；无版本/兼容矩阵章节；API 注释与实现/README 存在不一致（见 C1）；`lib/changelog.md` 停在 1.1.4 | 后续修改易漂移 |
| 版本号 | `lib/oh-package.json5:19` 1.1.4；根 `oh-package.json5:8` 1.0.0；`AppScope/app.json5:6` 1.0.0 | 示例 App 与库版本不同步（可接受，但需说明） |
| 死代码 | `Extension.ets:5-16` 的 `printD/printE/printW`、`:26` 的 `seconds2text`、`ColorHelper.ets:8` 的 `hex2String` 未被引用 | 维护噪声 |
| 仓库卫生 | 工作区 `build-profile.json5` 含本地签名配置（已脱敏的加密口令字段），当前未提交；`performance-analysis.md`、`.DS_Store` 未跟踪；`oh-package-lock.json5` 被 `.gitignore:13` 忽略未入库 | **签名配置误提交风险**；依赖版本（ccplayer ^1.2.9 → 1.3.2）不可复现 |

---

## 4. 迭代路线图

### Iteration 0 — 平台基线与工程护栏（版本 1.1.5）

**目标**：在不改变任何运行行为的前提下，把工程迁到 API 26 官方推荐基线，并让 HarmonyOS/OpenHarmony 两个运行时都有可复现的构建与冒烟路径。

**范围**：只动工程配置、示例入口、CI/校验脚本与文档基线；不动 `lib/src/main/ets` 的渲染逻辑（行为变更回归若发现必须修复的缺陷，单独登记后进入 I1/I2）。

| 任务 | 内容 | 涉及位置 | 验收 |
| --- | --- | --- | --- |
| I0-1 配置基线 | `modelVersion` 两处改 `26.0.0`；`targetSdkVersion` 改 `"26.0.0"`；`compatibleSdkVersion` 保持 `"5.0.2(14)"`；确认 `useNormalizedOHMUrl` 保留 | `build-profile.json5:22-24`、`oh-package.json5:2`、`hvigor/hvigor-config.json5:2` | DevEco 26 同步/构建通过（L2） |
| I0-2 OpenHarmony product | 新增 `runtimeOS: OpenHarmony` product（先用 OpenHarmony SDK 23 与 26 验证）；`entry` 中 `ccplayer` 页面在 OpenHarmony product 下排除，或补一个不依赖 ccplayer 的 mock 播放页 | `build-profile.json5`、`entry/oh-package.json5`、`entry/src/main/ets/pages/*` | `assembleHar`（lib）在两种 runtimeOS 下通过（L2）；示例 App 至少 HarmonyOS API 26 真机/模拟器运行通过（L4），OpenHarmony 侧给出可运行结论或明确限制 |
| I0-3 行为变更回归 | 按 §2.4 在 API 26 与 API 24 设备/模拟器跑示例：LRC/KRC、多行、自定义 ttc 字体、空态、默认/自定义 seek；重点记录字体度量变化、空态 `Text` 样式、滚动/手势 | 示例页 + `MockData` | 回归清单逐项留档（L4）；发现的问题登记进 I1/I2 |
| I0-4 工程护栏 | 增加 `code-linter.json5` 并跑 codelinter；增加 `scripts/verify.sh`（固定命令：ohpm install、DevEco 自带 hvigor CLI 或生成的 `hvigorw` 执行构建/测试，覆盖 HarmonyOS 与 OpenHarmony product）；补齐 hypium 测试入口（`List.test.ets`）；决定是否接入 GitHub Actions（见 D5） | 根目录、`entry/src/test` | 一条命令可完成构建 + 单测；codelinter 0 error（L2/L3） |
| I0-5 仓库卫生 | 确保 `build-profile.json5` 的本地签名配置不进入提交（提交版本保留 `signingConfigs: []` 或用本地未跟踪覆盖）；决定 `performance-analysis.md` 归档位置（建议 `doc/analysis/performance-2026-08.md`）；忽略 `.DS_Store`；评估是否提交 `oh-package-lock.json5` | `.gitignore`、`build-profile.json5`、`doc/` | `git status` 干净且无密钥字段；锁文件策略明确 |

**退出闸门**：HarmonyOS API 26 与 OpenHarmony API 23/26 的 lib 构建通过；示例在 API 26 设备/模拟器冒烟通过；回归清单无未登记项；校验脚本可运行。

---

### Iteration 1 — 测量与布局正确性地基（版本 1.1.6）

**目标**：先把“文本怎么量、行高怎么定、宽度按什么算”统一成单一契约，解决 C1/C2，并为 I2 的性能改造提供可信基线。**先写验收口径再改代码。**

| 任务 | 内容 | 涉及位置 | 验收 |
| --- | --- | --- | --- |
| I1-1 统一测量服务（内部） | 抽出不导出的 `TextMeasurer`：内部持有按 `(fontSize, typeface)` 复用的 `drawing.Font`；统一提供 advance 宽度、字体行高（`Font.getMetrics` 或 `Paragraph` 行度量）、单行/多行测量；先做小实验对比 `Font.measureText`、`Font.getMetrics`、`TextBlob.bounds` 的数值差异与尾随空格行为，再定实现 | 新增 `lib/src/main/ets/view/TextMeasurer.ets`（内部）；改造 `LyricLayoutService.ets`、`LrcLineView.ets` | 实验记录（L1/L3）；同一文本“换行测量宽度”和“绘制宽度”来自同一函数 |
| I1-2 行高实测与高度计算 | `LrcLineView`/`LrcTextView` 暴露实测总高度（行数 × 行高，行高含字体度量），`CcLyricView` 的 ListItem 高度改用实测值并缓存；覆盖显式 `\n`、空行、自定义 ttc、大字号；统一 `setTextSize` 单位文档为 vp（保持现有 `vp2px` 行为） | `CcLyricView.ets:190-192`、`LrcLineView.ets:89-94`、`:310-349`、`CcLyricController.ets:14`、`README.md` | 实测高度与 `LrcTextView.textHeight` 偏差 ≤ 0.5px；CJK ttc/大字号下无裁切、无重叠（L4 截图/录屏对比） |
| I1-3 宽度/居中/KRC 边界 | 换行、`lineWidths`、居中起点改用 advance 宽度；修正 KRC 显式换行子行的 shader 起始/结束位置（C9）；补 `supportSeek=false` 滚动状态语义测试 | `LrcLineView.ets:319-327`、`:377-381`、`:535-561`、`LyricLayoutService.ets:134-140` | 含尾随空格/纯英文/中英混排/标点禁则/代理对/显式换行的单测 + API 24/26 视觉对比通过（L3/L4） |
| I1-4 纯逻辑可测化与测试补齐 | 为测量注入最小接口（或把纯算法抽到无原生依赖的函数）；补：`splitWordsByLines`、贪心换行 `findBreakIndex`、`resolveFocusIndex`、`changeFocusLine`、`ColorHelper`、`ListAdapter`、`StringParser` 的 hypium 用例；接入 `List.test.ets` | `entry/src/test/ets/*`、`lib/src/main/ets/view/LyricLayoutService.ets`、`LyricScrollCoordinator.ets` | 用例全部通过（L3）；覆盖上述边界 |

**性能口径提示**：I1-3 的 advance 宽度修正可能改变极端文本的换行点，这是**有意的正确性修复**，需在 changelog 注明并在 API 24/26 双版本截图对比留档。

**退出闸门**：测量契约文档化；全部单测通过；示例在 API 26/24 与自定义字体下无裁切/错位；未引入公开 API 变更。

---

### Iteration 2 — 性能收口（版本 1.1.7）

**目标**：完成 `performance-analysis.md` 剩余项 + 本次新发现性能项，用前后同口径度量证明收益。

**先测基线（T1–T4，见 §5.2）**：使用 SmartPerf Host / htrace 在目标设备采集；可在 debug 构造下加轻量计数器（native 测量次数、rebuild 次数、每帧扫词次数），仅 debug 输出，不改变发布行为。

| 任务 | 对应项 | 内容 | 涉及位置 | 验收 |
| --- | --- | --- | --- | --- |
| I2-1 属性分流与变更比较 | P0-3、P0-4、C7 | 控制器通知拆分为“数据变化 / 布局级变化（textSize、typeface、highlightScale）/ 视图级变化（lineSpace、alignMode、topOffset、fade*、emptyHint、seekIconColor）/ 文本样式变化（3 个颜色）”；`lineSpace`/`alignMode` 不再触发 rebuild（`lineSpace` 走 `List.space` 的 `@Local`，`alignMode` 只下发行级轻量设置）；`JSON.stringify` 移入 debug 判断；`resolveColor` 提到循环外只解析一次并缓存；无 item 级变化时跳过遍历 | `CcLyricController.ets:41-250`、`CcLyricView.ets:90-116`、`:495-514` | T2：切换颜色/淡入淡出/topOffset/emptyHint/alignMode/lineSpace 时 rebuild 次数 = 0、native 测量次数 = 0；文本样式变化只遍历可见/缓存 item 且每项最多 1 次赋值 |
| I2-2 行数缓存与构造器单次测量 | P0-5、P0-1 残留 | `LrcLineView` 构造时缓存 `lineCount`（及 split 结果供 `LrcTextView` 复用）；`LrcTextView` 不在构造器用默认值测量，首次 `applyConfig` 一次性完成（或构造器接收配置） | `LrcLineView.ets:89-94`、`:187-194`、`:111-135`、`:279-349` | 单 view 首次创建 native 测量次数从 2 次降为 1 次（计数器断言）；`getLineCount()` O(1) |
| I2-3 扫词 O(1)/O(log n) | P1-1 | 聚焦行预处理有序事件表（word begin/end、行 end、下一行 begin）；`updateDrawingWidth` 用游标/二分定位当前词；`resolveNextRefreshDelay`、`resolveNextEventTime` 复用索引，消除每帧 3 处 O(words) 扫描；保留 16ms/250ms 自适应 ticker | `LrcLineView.ets:446-479`、`CcLyricView.ets:416-462` | T3：krc6/krc7 长行扫词每帧扫词次数 O(1)；60s 播放 CPU 与掉帧优于基线（目标值基线后定） |
| I2-4 word 前缀宽度 O(1) 测量 | P1-4 | `buildWordPrefixWidths` 改为整行一次 `Font.textToGlyphs` + `getWidths` 累加（或每词一次 `measureText` 累加，先做数值对照），与 I1 测量服务共用缓存的 `Font`；按 `(text,size,typeface)` 复用 | `LrcLineView.ets:389-405` | KRC 行初始化 native 测量次数从 O(words) 降为 O(1)；视觉与基线逐帧对照无偏移（L4） |
| I2-5 数据源重建优化 | P1-2 | 优先复用 `LrcLineView`（以 display line 的 text/begin/end/index 为 key），只在变化时新建；`ListAdapter` 走增量通知或最小化 reload；`wordList.slice` 仅在换行切分时每行切一次；`LazyForEach`/`List` 增加 `cachedCount`（先测 2/3 的内存与命中率） | `CcLyricView.ets:274-325`、`:176-208`、`:201-206`、`LyricLayoutService.ets:258`、`ListAdapter.ets` | T1：setLyric 500 行主线程布局时间较基线下降 ≥30%（设计假设，基线后修正）；同歌字号切换不重建未变化显示行；内存峰值不升高超过约定阈值 |
| I2-6 缓存有界 | P1-3 | `paragraphCache` 增加容量上限 + LRU/近似淘汰（如 512 条）；key 加入 typeface 标识（或由 `setTypeface` 清空维持）；`measureLinesByDrawing` 内 `wrapFont.setTypeface/setSize` 每批只设一次 | `LyricLayoutService.ets:16`、`:34-51`、`:79-140`、`:240-242` | T4：连续切换歌词/字号 50 次后缓存条数受上限约束、内存平稳 |
| I2-7 细节与 P2 | P2、C10 | `splitWordsByLines` 正则前先判断尾字符；若 T1 布局仍超目标再做分片构建（UI 线程 `setTimeout` 分块，暂不跨线程）；评估 API 26 `Paragraph.setParagraphCachesEnabled` 是否优于自管缓存（`apiAvailable` 守卫，仅作候选） | `LyricLayoutService.ets:192-238`、`CcLyricView.ets:274-325` | 分片不改变最终显示与 `onDataSourceReady` 语义；基线对比数据留档 |

**退出闸门**：T1–T4 前后对比数据留档（L3 + L4）；功能与视觉对比无回归；公开 API 不变；changelog 说明潜在换行点修正（来自 I1）。

---

### Iteration 3 — 生命周期、健壮性与多形态（版本 1.1.8）

**目标**：解决剩余正确性/资源/多形态问题，让组件在长时播放、频繁切歌、2in1/平板外设、无障碍等真实场景下稳定。

| 任务 | 对应项 | 内容 | 涉及位置 | 验收 |
| --- | --- | --- | --- | --- |
| I3-1 控制器绑定生命周期 | C3 | `aboutToDisappear` 中仅当 controller 回调仍指向自身时置空；补充“同一 controller 只绑定一个 CcLyricView”契约文档；快速挂载/卸载/切换页面测试 | `CcLyricView.ets:67-123`、`CcLyricController.ets:255-267` | 页面反复进出 50 次无残留回调、无旧 view 定时器/滚动状态；L3/L4 |
| I3-2 原生节点释放 | C4 | 在 `NodeController` 的 `aboutToDisappear`（并评估 API 18 `onDetach`）释放 `RenderNode`/`FrameNode` 引用；调用前判断是否已销毁、避免在仍挂载时提前 dispose；验证换歌/滚动回收 | `LrcLineView.ets:111-143` | 换歌 100 次 / 长时滚动后 native 节点数与内存稳定；API 14/24/26 各跑一遍不崩溃（L4） |
| I3-3 空态响应式与颜色解析 | C6、C7 | 空态文案的字号/颜色/提示语纳入响应式（由控制器通知驱动）；Resource 颜色解析结果缓存（配合 I2-1） | `CcLyricView.ets:97-116`、`:239-243` | 空态下 `setTextColor/setTextSize/setEmptyHint` 立即生效（L3/L4） |
| I3-4 多形态（2in1/外设滚动） | C5 | `onScrollStart` 同步置 `isUserMoving` 并派发状态；`lib`/`entry` 的 `module.json5` 评估增加 `2in1`；在 2in1 模拟器/预览器验证鼠标滚轮、触控板滚动时 seek UI 与回调正常，自动滚动不与用户滚动打架 | `LyricScrollCoordinator.ets:74-103`、`:154-170`、`CcLyricView.ets:221-238`、`module.json5` | 鼠标滚轮/触摸两种路径行为一致；`onScrollStateChanged` 时序符合文档（L3/L4） |
| I3-5 无障碍与边界加固 | C9 | seek UI 播放按钮、空提示补 accessibility 文本/角色；对 `Lrc` 异常输入（空 `lyricList`、`wordList` 为空/乱序/重叠、`endTime < beginTime`、NaN、超大时间戳、快速连续 `setLyric`、view 尺寸为 0）做防御与测试；KRC 显式换行 shader 边界修复（如 I1 未完全覆盖） | `CcLyricView.ets:144-174`、`LyricScrollCoordinator.ets`、`LrcLineView.ets` | 异常输入不抛未捕获异常、不卡死 ticker；无障碍检查无阻断项；L3/L4 |

**退出闸门**：30 分钟播放 + 100 次切歌 + 页面反复进出无崩溃/泄漏；2in1/平板/手机三种形态验证通过；文档补充绑定契约与滚动状态语义。

---

### Iteration 4 — API 26 / OpenHarmony 7 能力收口与发布（版本 1.1.9）

**目标**：只落地“有守卫、有基准、有收益”的 API 26 能力，完成文档/测试矩阵与发布。

| 任务 | 内容 | 涉及位置 | 验收 |
| --- | --- | --- | --- |
| I4-1 版本守卫统一 | 示例与库内所有高版本 API 判断迁移到 `deviceInfo.apiAvailable('26.0.0')`（低版本 API 字面量格式按官方兼容性保护文档校验）；在 API 14/23/24/26 回归守卫分支 | `CcLyricViewSample.ets:61`、`CustomSeekUISample.ets:43`、`lib` 内新增守卫 | 各版本设备上新 API 分支不误入、不崩溃（L4） |
| I4-2 API 26 可选能力 | 依据 I2 基准决定是否启用 `Paragraph.setParagraphCachesEnabled`（守卫 + 回退）；其余 26 能力（全局复用池、`@ComponentActive`、系统材质、RenderNode blur）明确标记“不采用/挂起”并写入 ADR | `LyricLayoutService.ets`、`doc/decisions.md`（或本文 ADR 节） | 决策有基准/兼容性依据；未采项有理由 |
| I4-3 文档收口 | 同步根 `README.md` 与 `lib/README.md`（建议一个源生成另一个或在 CI 校验一致）；补兼容矩阵（HarmonyOS API 14–26 / OpenHarmony API 23、26）、动态样式支持说明、`setTextSize` 单位、滚动回调语义、OpenHarmony 使用限制；更新 `lib/changelog.md` 1.1.5–1.1.9；归档 `performance-analysis.md` | `README.md`、`lib/README.md`、`lib/changelog.md`、`doc/` | 文档与实现逐字段一致；无重复漂移 |
| I4-4 发布前验证与发布 | 跑完整验证矩阵（§5.3）；收集 L3/L4 证据到 `doc/validation/`；版本号 bump 并打 tag；ohpm 发布（人工确认）；归档本轮 ADR/决策 | `lib/oh-package.json5`、`AppScope/app.json5`、`doc/` | 矩阵全部通过并留档；ohpm 新版本可安装；发布说明包含兼容性与已知限制 |

**退出闸门**：发布获批后执行；证据分级不越级（未实测不得称达标）。

---

### 4.1 建议 ADR（决策登记，待确认）

| ADR | 决策 | 理由 | 被否方案 | 影响/未决项 |
| --- | --- | --- | --- | --- |
| ADR-01 版本基线 | compile/target 对齐 26.0.0，compatible 保持 5.0.2(14) | API 26 为推荐版本且占 89%；compatible 14 覆盖面广；新 API 可守卫 | ① 提升 compatible 到 23/26（缩小接入面，无必要）② target 保持 24（错过 26 行为保护/新 API） | 若官方应用市场上架政策强制新 target，需同步改示例 App（库本身不受限） |
| ADR-02 渲染架构 | 保持 NodeContainer/NodeController/RenderNode + LazyForEach + V2 状态管理 | 用户是架构唯一负责人，已稳定实现不重设计；性能瓶颈在属性路径/测量/扫词，不在架构 | 迁移 `@ReusableV2` 组件复用或 `LazyColumnLayout`（收益未证、破坏稳定实现） | 可选在 I2 测 `cachedCount`/视图复用，均不换架构 |
| ADR-03 双运行时 | lib 在 HarmonyOS 与 OpenHarmony（API 23/26）双构建验证；示例 App 与 ccplayer 解耦或以 HarmonyOS product 为主 | 兑现“OpenHarmony + HarmonyOS”定位，且 lib 仅用 `@ohos.*` 标准接口 | 放弃 OpenHarmony 支持（违背项目定位） | `ccplayer` 为 HarmonyOS byteCodeHar，OpenHarmony 示例需 mock 播放器（I0-2） |
| ADR-04 测量契约 | 以 advance 宽度 + 字体度量作为唯一测量口径，换行/居中/行高/绘制共用 | 消除 bounds（ink）偏差与硬编码行高，保证 WYSIWYG | 保持 `TextBlob.bounds` + `2.0×textSize`（继续有裁切/偏差风险） | 极端文本换行点可能变化，需 changelog 说明 |
| ADR-05 API 26 采用范围 | 仅采用 `apiAvailable` 与经基准验证的 Paragraph 缓存；不采用复用时装饰器/系统材质/RenderNode blur | 兼容 API 14 的前提下控制风险与范围 | 全面拥抱 26 新组件/装饰器（需提高 min API，且违反“极简/不重设计”原则） | `@ComponentInactive` 等留待未来提高 min API 再评估 |

---

## 5. 验收口径与证据规则

### 5.1 证据分级（不越级）

| 级别 | 含义 | 本项目取证方式 |
| --- | --- | --- |
| L1 | 设计/静态推导 | 代码走查、SDK `.d.ts` 声明核对、官方文档核对 |
| L2 | 编译/构建通过 | DevEco 26 / hvigor 构建 lib HAR（HarmonyOS 26、OpenHarmony 23/26）、codelinter 0 error |
| L3 | 本机测试/模拟器/工具验证 | hypium 单测通过；模拟器/预览器 runs；SmartPerf/htrace 采集；截图/录屏对比脚本 |
| L4 | 目标环境实测 | API 26、API 24、OpenHarmony 6.1 LTS/7.0 真机或等价模拟器上运行 + 帧率/内存/视觉留档 |

结论必须标注级别；“目标”与“已达标”分开写；未实测就写“未实测”。

### 5.2 性能度量场景（基线在 I2 开始前采集；以下目标值为**设计假设**，以基线实测修正）

| 场景 | 操作 | 指标 | 工具 | 目标（待基线定） |
| --- | --- | --- | --- | --- |
| T1 加载长歌词 | `setLyric` 500 行（LRC 与 KRC 各一组），记录 `setLyric` 到 `onDataSourceReady` | 主线程耗时、native 测量次数、掉帧 | SmartPerf Host / htrace + debug 计数器 | 较基线下降 ≥30%；无 >33ms 长帧（假设） |
| T2 样式切换 | 连续 20 次切换颜色/淡入淡出/topOffset/emptyHint/alignMode/lineSpace | rebuild 次数、native 测量次数、单次耗时 | debug 计数器 + htrace | rebuild = 0、native 测量 = 0；单次 O(可见/缓存 item)（假设） |
| T3 KRC 扫词 | 播放 krc6/krc7 长行 60s | CPU 占用、掉帧、每帧扫词次数 | SmartPerf / htrace | 每帧扫词 O(1)；CPU 较基线下降 ≥20%（假设） |
| T4 内存与生命周期 | 50 次切歌 + 30 分钟播放 + 反复滚动/进出页面 | 进程内存、native 节点数、缓存条数 | SmartPerf / hidumper | 无持续增长；`paragraphCache` 有界；节点释放验证通过 |

### 5.3 回归矩阵（I4 发布前全跑）

| 维度 | 取值 |
| --- | --- |
| 运行时/版本 | HarmonyOS API 26、API 24、API 14（最低兼容，若可获取）；OpenHarmony 6.1 LTS（API 23）、7.0（API 26） |
| 设备形态 | 手机（default）、平板（tablet）、2in1（I3 起） |
| 歌词类型 | LRC 逐行、KRC 逐字、显式 `\n` 多行、长行换行、空行/无歌词、自定义 ttc 字体、超长 KRC 行 |
| 交互 | 默认 seek UI、自定义 seek UI（`supportSeek=false`）、滑动/点击 seek、鼠标滚轮/触控板、快速连续切歌、播放中改样式、页面后台/前台 |
| 公开 API | 全部 `CcLyricController` setter/`updatePosition`、`CcLyricView` 全部参数与事件；确认无破坏性变更 |

### 5.4 每个迭代的完成定义（DoD）

- [ ] 全部任务有对应验收证据（L2/L3/L4 标注）
- [ ] 单测通过；新增/修改逻辑有测试覆盖
- [ ] 示例 App 在至少 API 26 设备/模拟器回归通过
- [ ] 文档/changelog 同步（含任何行为差异说明）
- [ ] 无未登记的挂起项；连续 3 次无法解决的问题按“挂起项”登记（现象/已排除/影响/下一步）
- [ ] 提交与发布各为独立闸门，经确认后执行

---

## 6. 决策点、风险与挂起项

### 6.1 需要用户确认的决策点（均给出推荐默认）

| 编号 | 决策 | 推荐默认 | 备选 | 影响 |
| --- | --- | --- | --- | --- |
| D1 | `compatibleSdkVersion` | 保持 `"5.0.2(14)"` | 提到 20/23/26 | 保持覆盖最大；若提高则可无守卫使用新版 API，但缩小可接入 App 范围 |
| D2 | OpenHarmony 支持范围 | lib 双运行时构建/验证；示例 App 中 ccplayer 页面仅 HarmonyOS 或在 OpenHarmony 下换 mock 播放器 | 整个示例 App 都做双运行时 | 影响 I0 工作量与演示完整度 |
| D3 | API 26 能力采用 | 仅 `apiAvailable` + 基准验证过的 Paragraph 缓存；其余不采用/挂起 | 全面接入 26 新组件/装饰器 | 全面接入需提高 min API 且触碰稳定架构 |
| D4 | 发布节奏 | 每迭代一个连续版本：1.1.5（I0）→ 1.1.6（I1）→ 1.1.7（I2）→ 1.1.8（I3）→ 1.1.9（I4） | 合并交付（如 I1+I2 合并为一个版本），但迭代间版本号仍保持连续递增 | 影响验证与发布次数 |
| D5 | CI 方式 | 本地 `scripts/verify.sh` 必选；GitHub Actions 可选（受 SDK/ohpm 许可与 runner 限制，必要时自托管） | 仅本地手工 | 影响回归证据可复现性 |

### 6.2 风险登记

| 风险 | 概率 | 影响 | 缓解 |
| --- | --- | --- | --- |
| API 26 小语种字体升级改变文本度量/换行 | 中 | 视觉回归/换行点变化 | I0 在 API 24/26 双版本截图对比；I1 统一测量契约并留 golden 用例；changelog 说明 |
| advance 宽度替换 bounds 导致换行变化 | 中 | 显示差异 | 作为正确性修复在 changelog 说明；截图/录屏回归；保留字体回退测试 |
| 提前 `dispose` 仍在挂载的节点导致崩溃 | 低-中 | 崩溃 | I3 先验证生命周期；不满足时只置空引用由容器回收并登记挂起 |
| OpenHarmony 侧 `@kit`/`SymbolGlyph`/ccplayer 差异 | 中 | 构建/示例失败 | I0 先跑 lib 双构建；示例 mock 解耦；以 OpenHarmony 官方 release notes 复核版本日期 |
| 工作区签名配置误提交 | 低 | 密钥泄露 | I0-5 处理；提交前 `git status`/`git diff` 检查；`.gitignore` 覆盖 `.p12/.p7b` |
| 性能目标设得过高 | 中 | 无法收口 | 先采 T1–T4 基线再定目标；连续 3 次不达标按挂起项处理 |
| API 26 守卫写法不兼容低版本 | 中 | 低版本异常 | 按官方《ArkTS API 兼容性保护》核对字面量格式；在 API 14/23/24/26 跑守卫分支 |

### 6.3 暂不纳入（Backlog / 明确不做）

- 内置歌词解析器（1.0.8 已明确移除，不恢复；解析器只保留在示例 `MockData` 与测试中）
- 运行时换肤/主题系统（遵循“配置集中、构建期确定”原则，不做运行时切换；仅修正 Resource 颜色解析重复问题）
- 架构迁移：`@ReusableV2` 组件复用池、替换 NodeController/RenderNode、跨线程布局（不改稳定架构；先证明收益）
- 新增产品形态/动效重设计（翻译、搜索、竖排、重做动效）——无需求来源
- ArkTS 1.2 静态迁移——待 HAR 交付规范与生态成熟后单独评估
- 26.0.1 尝鲜特性（按需跟进，不进入主线）

### 6.4 挂起项

- 暂无。后续执行中按“现象 / 已排除 / 影响 / 下一步”格式在此追加。
- **API 26 布局切换触发 `@ComponentV2` 状态告警（I0-3 发现，2026-12-30）**
  - 现象：HarmonyOS 7.0.0(26.0.0) 模拟器上点击示例页布局切换（依次 `setLineSpace` / `setTextSize` / `setHighlightScale` / `setAlignMode`）时，hilog 出现 `FIX THIS APPLICATION ERROR: @ComponentV2 'CcLyricView': New UINode objects added to update queue while re-render! - Likely caused by @Component state change during build phase, not allowed. Application error!`；UI 正常切换，无崩溃、无 JS 异常。
  - 已排除：API 24 模拟器同一路径无该日志（过滤 `com.seagazer.cclyric.*FIX THIS APPLICATION ERROR` 为空）；首次打开页面、播放、样式切换不触发，布局切换稳定复现 1 次。
  - 影响：API 26 上存在 build 期间状态更新的告警与潜在渲染时序风险；不阻塞 1.1.5 运行。
  - 下一步：I1（测量/布局）或 I2-1（属性分流）排查 `CcLyricView` 在属性变更/尺寸变化回调中对 `@Local` 状态与数据源通知的时序，消除 build 期间状态更新并补 API 26 复测。
- **空态下 ticker 持续运行（I0-3 发现，2026-12-30）**
  - 现象：`setLyric(undefined)` 后 hilog 约每 16ms 输出 `[CcLyricView] The lrc source is not set!`（API 24/26 均存在）。
  - 已排除：空态 UI 正常显示 emptyHint；示例 `CustomSeekUISample.setEmpty()` 已清理页面定时器，告警来自库内 ticker/updatePosition 路径。
  - 影响：空态下无效定时刷新与日志噪声，增加 CPU 消耗。
  - 下一步：I2/I3 检查 ticker 在 lyric 为空/数据源为空时的停止条件并补验证。

---

## 7. 参考与证据登记

### 7.1 官方/平台资料（访问日期 2026-12-29）

| 结论 | 来源 | 局限 |
| --- | --- | --- |
| HarmonyOS 26.0.0/26.0.1 发布时间、推荐状态；6.1.1(24) 建议直接升 26.0.0 | 华为开发者《文档中心·版本概览》`https://developer.huawei.com/consumer/cn/doc/doccenter-release-notes/overview-allversion`（更新 2026-12-25）；《版本概览 26.0.x》`overview-2601`；《6.1.1(24) Version Overview》`overview-611` | 网页动态渲染，正文为抓取摘要 |
| 26.0.0 新增/增强特性（ArkUI 系统材质/复用池/Lazy 布局、ArkGraphics 2D、ArkTS 等） | `https://developer.huawei.com/consumer/cn/doc/doccenter-release-notes/os-new-feature-2600` | 同上；仅摘录与本库相关项 |
| 26.0.0 行为变更总览（字体升级、文本样式、List/NodeAdapter/ReusableV2 等） | `https://developer.huawei.com/consumer/cn/doc/doccenter-release-notes/changelogs-overview-2600`（更新 2026-11-11） | 同上 |
| DevEco Studio 26.0.0 配套版本（modelVersion 26.0.0、Hvigor 6.26.x、ohpm 26.0.0.630、Node 24；compile/target/compatible 字段规则） | `https://developer.huawei.com/consumer/cn/doc/doccenter-release-notes/deveco-studio-new-features-2600`；《工程级 build-profile.json5》`.../doccenter-deveco-studio/ide-hvigor-build-profile-app` | 抓取摘要 |
| API 26 设备占比（2026-12-01：26.0.0 89.20%、24 6.30%、23 3.05% 等） | IT之家《华为鸿蒙 HarmonyOS 7.0.0(API 26.0.0) 设备量占比跃升至 89.20%》（2026-12-03），引华为开发者官网数据 | 二手转载；官方数据页约每 15 天更新 |
| 版本号 SemVer 调整、三配置项约束、`apiAvailable` 推荐用法 | 华为开发者《版本号格式调整说明》`.../doccenter-release-notes/version-number-26`；《ArkTS API 兼容性保护》`.../doccenter-release-notes/arkts-api-compatibility-warning-elim`；技术文章（2026-11-19，二手，用于佐证） | 官方页面需 JS，未能直读正文；执行时须复核字面量格式 |
| OpenHarmony 6.1 LTS（API 23，2026-07-31）、7.0 Release（API 26，2026-08；代码 08-21 上传 GitCode）、LTS 两年周期 | IT之家（2026-08-21）`https://wap.ithome.com/html/992849.htm`；百度百科 OpenHarmony 7.0 / 6.1 Release（二手）`https://baike.baidu.com/item/OpenHarmony%207.0/67888355`、`.../OpenHarmony%206.1%20Release/67479355` | 官方 docs 本次未能直读；I0 需以 OpenHarmony 官方 release notes 复核日期与 API 映射 |

### 7.2 本地 SDK / 环境证据（静态核对）

| 结论 | 位置 |
| --- | --- |
| 本机 DevEco Studio 版本 26.0.0；内置 HarmonyOS SDK 26.0.0 / 26.0.0.105（API 26） | `/Applications/DevEco-Studio.app/Contents/Info.plist`；`/Applications/DevEco-Studio.app/Contents/sdk/default/sdk-pkg.json` |
| 本地 OpenHarmony SDK 23（`apiVersion 23`，`6.1.0.32`） | `/Users/seagazer/Library/OpenHarmony/Sdk/23/ets/oh-uni-package.json` |
| `deviceInfo.apiAvailable` @since 26.0.0 | `.../openharmony/ets/api/@ohos.deviceInfo.d.ts:643` |
| `NodeController` 生命周期 `aboutToAppear/Resize/Disappear` @since 11；`onAttach/onDetach/onWillBind/...` @since 18 | `.../api/arkui/NodeController.d.ts` |
| `RenderNode.dispose` @since 12、`isDisposed` @since 20、`backgroundBlur/contentBlur/foregroundBlur` @since 26.0.0 | `.../api/arkui/RenderNode.d.ts` |
| `FrameNode.dispose` @since 12 | `.../api/arkui/FrameNode.d.ts:700-714` |
| `Font.measureText` @since 11、`getMetrics` @since 11、`getWidths`/`textToGlyphs`/`measureSingleCharacter` @since 12 | `.../api/@ohos.graphics.drawing.d.ts:3040-3275` |
| `TextBlob.makeFromString`/`bounds` @since 11 | `.../api/@ohos.graphics.drawing.d.ts:2641-2700` |
| `Paragraph.setParagraphCachesEnabled` @since 26.0.0 | `.../api/@ohos.graphics.text.d.ts:1488` |
| `reusePool`/`poolAccepts` @since 26.0.0；`@ReusableV2`/`ReuseOptions` @since 18 | `.../component/common.d.ts:60-110, 1370-1420` |
| OpenHarmony SDK 23 `sysResource.js` 含 `play_fill` 系统符号 | `/Users/seagazer/Library/OpenHarmony/Sdk/23/ets/build-tools/ets-loader/sysResource.js:3253` |

### 7.3 仓库内证据（本次代码走查，L1）

- `performance-analysis.md`（2026-08-30，未跟踪）：P0/P1/P2 清单与量化建议
- `lib/src/main/ets/CcLyricController.ets:41-250`、`lib/src/main/ets/view/CcLyricView.ets:67-561`、`lib/src/main/ets/view/LrcLineView.ets:89-561`、`lib/src/main/ets/view/LyricLayoutService.ets:16-267`、`lib/src/main/ets/view/LyricScrollCoordinator.ets:59-170`
- `build-profile.json5:22-24`、`oh-package.json5:2,8,11`、`hvigor/hvigor-config.json5:2`、`lib/oh-package.json5:19`、`AppScope/app.json5:6`
- `entry/src/test/ets/StringParserTest.ets`（无测试入口）、`entry/src/main/ets/pages/CcLyricViewSample.ets:61`、`CustomSeekUISample.ets:43`
- 最近提交：`b7d2df7`（绘制性能）、`d1423aa`（属性更新性能）、`f19228f`（seek UI 自动隐藏）
