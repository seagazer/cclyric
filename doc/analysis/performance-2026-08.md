# cclyric 歌词库性能分析报告

> 分析日期：2026-08-30
> 分析范围：`lib/src/main/ets` 下歌词库全部源码
> 涉及文件：`CcLyricView.ets`、`LrcLineView.ets`、`LyricLayoutService.ets`、`LyricScrollCoordinator.ets`、`ListAdapter.ets`、`CcLyricController.ets` 及 bean 定义

## 一、渲染架构与性能热路径

先梳理数据流，便于定位瓶颈：

```
setLyric / 字号变化 / 尺寸变化
   └─ scheduleDataSourceRebuild ── setDataSource (全量重建)
        ├─ LyricLayoutService.buildDisplayLines  (native 文本测量+换行，逐行)
        ├─ createLrcView → new LrcLineView      (NodeController/RenderNode，逐 display line)
        ├─ ListAdapter.clear + 逐个 addData      (全量 reload LazyForEach)
        └─ scrollToIndex + restoreFocusLine      (逐字扫词启动)

updatePosition(position)  [外部进度 + 内部 16~250ms ticker]
   ├─ resolveFocusIndex      (二分查找，OK)
   ├─ changeFocusLine / scrollToIndex
   └─ focusItem.view.play → LrcTextView.update → updateDrawingWidth (线性扫词) + invalidate
```

主要成本集中在三处：**数据源全量重建**、**LrcTextView 的配置/测量**、**KRC 逐字扫词的每帧线性扫描**。下面按优先级（P0 改动小收益大 → P2 细节）逐条分析。

## 二、P0 级优化点

### P0-1　`LrcLineView` 创建时重复执行 6 次文本测量

**现状**：`aboutToResize` 创建 `LrcTextView` 后依次调用 6 个 setter：

```ts
// lib/src/main/ets/view/LrcLineView.ets  aboutToResize
if (this.lyricTextView === null) {
    this.lyricTextView = new LrcTextView(this.context!, this.lyricLine)
    this.lyricTextView.onSizeChanged(size.width, size.height)
    if (this.textSize !== -1) {
        this.setTextSize(this.textSize)
    }
    if (this.textColor !== -1) {
        this.setTextColor(this.textColor)
    }
    if (this.krcTextBgColor !== -1) {
        this.setKrcTextBgColor(this.krcTextBgColor)
    }
    if (this.textHighlightColor !== -1) {
        this.setTextHighlightColor(this.textHighlightColor)
    }
    if (this.typeface !== null) {
        this.lyricTextView.setTypeface(this.typeface)
    }
    this.setAlignMode(this.mode)
    ...
}
```

而每个 setter 都调用 `LrcTextView.updateConfig()`，内部执行 `text.split('\n')`、逐子行 `TextBlob.makeFromString` + `bounds()`（native 测量）、重建 `lineWidths/lineHeights/textWidth/textHeight` 并 `invalidate()`。

**优化原因**：一次 view 初始化做了 6 次完全相同的文本测量与拆分，重复的 native 调用浪费；长歌词首屏或每次数据源重建时所有 item 都会经历这一流程，成本随行数线性放大。

**优化方案**：
- 将 6 个 setter 改为一次批量配置 `applyConfig(size, color, krcBg, hlColor, typeface, mode)`，内部只执行一次 `updateConfig`。
- 或在 `LrcLineView` 上标记 dirty，把实际配置推迟到首次 `draw` 前统一应用。

**预期收益**：单 view 初始化 native 测量调用减少约 5/6；首屏与重建耗时明显下降。

### P0-2　颜色/对齐等"绘制型"属性触发了完整文本重测量

**现状**：`setTextColor / setKrcTextBgColor / setTextHighlightColor / setAlignMode / setTypeface / setTextSize` 全部走 `updateConfig()`，而 `updateConfig` 每次都会重建 TextBlob 并重新测量所有子行。

**优化原因**：
- 颜色只改变绘制笔（`normalPen/krcNormalPen/highlightPen` 的 color），文本几何完全不变，却重建 TextBlob、重算 lineWidths/lineHeights；
- `setAlignMode` 只影响绘制时的起始 x（`getLineBeginX` 在 `draw` 时才计算），因此对齐变化**只需要 `invalidate()`，连 updateConfig 都不需要**；
- 结合 P0-3，颜色切换场景（样例里的"style"按钮、播放器换肤）会把"每行重测量"放大为"全部行重测量"。

**优化方案**：把更新拆成两级：
- **绘制级（轻量）**：`setTextColor / setKrcTextBgColor / setTextHighlightColor / setAlignMode` → 只更新对应字段并 `invalidate()`；
- **布局级（重量）**：`setTextSize / setTypeface` → 才走 `updateConfig`（并置 `isWordMetricsDirty`）。
- 额外收益点：`updateConfig` 中 `lyricTextBlobs` 可按 `(text, textSize, typeface)` 做缓存，文本/字号/字体未变时直接复用已有 TextBlob，避免重建。

**预期收益**：颜色切换、对齐切换不再触发任何 native 文本测量，与歌词行数无关，O(可见 item) 的纯重绘。

### P0-3　`onAttributeChanged` 无差别全量遍历全部 item

**现状**：

```ts
// lib/src/main/ets/view/CcLyricView.ets  onAttributeChanged
this.controller.onAttributeChanged = () => {
    MediaLogger.d(TAG, "attribute changed: " + JSON.stringify(this.controller))
    this.emptyHint = this.controller.getEmptyHint()
    this.fadeEnable = this.controller.getFadeEnable()
    this.fadePercent = this.controller.getFadePercent()
    this.topOffset = this.controller.getTopOffset()
    this.alignMode = this.controller.getAlignMode()
    this.seekIconColor = this.controller.getSeekIconColor()
    for (let i = 0; i < this.lrcDataSource.totalCount(); i++) {
        const itemView = this.lrcDataSource.getData(i)
        if (itemView !== undefined) {
            itemView.setTextSize(this.controller.getTextSize())
            itemView.setTextColor(this.resolveColor(this.controller.getTextColor()))
            itemView.setKrcTextBgColor(this.resolveColor(this.controller.getKrcTextBgColor()))
            itemView.setTextHighlightColor(this.resolveColor(this.controller.getTextHighlightColor()))
            itemView.setTypeface(this.controller.getTypeface())
            itemView.setAlignMode(this.alignMode)
        }
    }
}
```

**优化原因**：
1. `fadeEnable / fadePercent / topOffset / emptyHint / seekIconColor` 是 **CcLyricView 视图层属性**，与行级 `LrcLineView` 无关，却触发了对全部 item 的遍历更新；
2. 即使只改了一个颜色，也会对每个 item 调用全部 6 个 setter，且不比较新旧值；叠加 P0-2 的重复测量问题，代价被进一步放大；
3. `MediaLogger.d(TAG, "attribute changed: " + JSON.stringify(this.controller))` —— `JSON.stringify` 在函数调用前求值，**即使 debug 关闭也每次执行**字符串化。

**优化方案**：
- 在 `onAttributeChanged` 内做**属性分流**：仅当 `textSize / textColor / krcTextBgColor / textHighlightColor / typeface / alignMode` 变化时才遍历行；`fade/topOffset/emptyHint/seekIconColor` 直接更新本地 `@Local` 即可；
- 每个 setter 前比较旧值，无变化则跳过；
- 把 `JSON.stringify` 移入 `MediaLogger.isDebug()` 判断（或改为惰性求值）。

**预期收益**：改行距/淡入淡出/空提示等不再触碰任何 LrcLineView；改颜色时从"全部 item × 6 次 setter"降为"全部 item × 1 次轻量 setter"。

### P0-4　`lineSpace / alignMode` 变化触发全量数据源重建

**现状**：`CcLyricController.setLineSpace`、`setAlignMode` 都调用 `resize()` → `onResize`：

```ts
// lib/src/main/ets/view/CcLyricView.ets  onResize
this.controller.onResize = () => {
    this.lineSpace = this.controller.getLineSpace()
    this.alignMode = this.controller.getAlignMode()
    if (this.lyric !== undefined) { // changed size when lyric displaying
        this.scheduleDataSourceRebuild()
    }
}
```

`scheduleDataSourceRebuild` → `setDataSource` 会对**所有行重新做 native 换行测量并重建所有 view**。

**优化原因**：
- `lineSpace` 只是 `List` 的 `space` 参数，`lineSpace` 已是 `@Local`，赋值即触发 UI 刷新，**与文本换行结果无关**；
- `alignMode` 只影响绘制起点（P0-2 已述），同样**不影响换行结果**；
- 二者变化却触发 O(全部行) 的文本测量 + 全量对象重建，属于明显的过度重建。真正影响换行结果的只有 `textSize / typeface / highlightScale`（换行宽度 = fontSize × highlightScale）。

**优化方案**：在 `onResize` 中增加判断，仅当 `textSize / typeface / highlightScale` 变化时才 `scheduleDataSourceRebuild`；`lineSpace / alignMode` 只更新本地状态（`lineSpace` 无需重建，`alignMode` 下发行级 `setAlignMode` 轻量更新即可）。

**预期收益**：运行时调整行距/对齐从"全量重建"变为"O(1) UI 属性更新"，这是实际播放场景中用户最常触发的操作（如歌词设置面板）。

### P0-5　`getLineCount()` 每次调用都 `split('\n')`

**现状**：

```ts
// lib/src/main/ets/view/LrcLineView.ets  getLineCount
getLineCount(): number {
    if (this.isEmptyLine) {
        return 0
    }
    return this.lyricLine.text.split('\n').length
}
```

在 `CcLyricView.build` 的 ListItem 中，每个可见 item 的高度计算调用两次 `getLineCount()`：

```ts
// lib/src/main/ets/view/CcLyricView.ets  ListItem 高度
.height(itemView && itemView.getLineCount() > 0 ?
    this.controller.getTextSize() * 2.0 * itemView.getLineCount() :
    this.controller.getTextSize() * 2.0)
```

**优化原因**：`focusIndex`、`centerLrcLine` 等是 `@Local`，播放换行/滚动时 build 会频繁重执行；每次对每个可见 item 都调用 `split('\n')` 创建临时数组，属于布局循环里的重复分配。`updateConfig` 内部也做同样的 split。

**优化方案**：构造时（或首次需要时）缓存 `lineCount` 为成员字段，`getLineCount()` 直接返回缓存值；`updateConfig` 复用同一份 split 结果。

**预期收益**：滚动/播放期间消除每个 item 每帧的字符串拆分分配。

## 三、P1 级优化点

### P1-1　KRC 逐字扫词每帧线性扫描 wordList

**现状**：KRC 扫词期间 ticker 以 16ms 刷新，每个聚焦行的每帧路径中，**至少三处**对 wordList 线性遍历：
- `LrcTextView.updateDrawingWidth`（逐 word 判断 `position < word.beginTime`）；
- `resolveNextRefreshDelay`（CcLyricView.ets 412-428，遍历 words 判断当前词）；
- `resolveNextEventTime`（CcLyricView.ets 442-457，遍历 words 找下一个词边界）。

**优化原因**：KRC 行的 word 数可达几十到上百个（如样例 krc1/krc6 每行 20~50 个词），每帧 3 次 O(n) 扫描，且 wordList 时间是有序的，线性扫描浪费明显。

**优化方案**：
- 对 `updateDrawingWidth` 用**二分查找**定位当前 word；或缓存上次 word 索引，利用 position 单调递增**从上次位置继续前进**，均摊 O(1)；
- `resolveNextEventTime` 同样二分或复用已定位的 word 索引；甚至可在 `restoreFocusLine` 时把焦点行的事件时间（word begin/end + line end + 下一行 begin）预处理成有序数组，ticker 直接二分。

**预期收益**：扫词阶段每帧 CPU 从 O(words) 降为 O(log n) ~ O(1)，对超长 KRC 行（日语、多段词密集行）改善显著。

### P1-2　数据源全量重建的对象创建开销

**现状**：`setDataSource` 每次对全部行执行 `buildDisplayLines`（native 测量）+ `createLrcView`（new NodeController）+ `lrcDataSource.addData`（全量 reload），且 `LyricLayoutService.createDisplayLine` 为每个 display line 执行 `wordList.slice(...)` 创建新数组。

**优化原因**：换歌、改字号、改高亮比例、尺寸变化都会全量 reload LazyForEach 并重建全部 `LrcLineView`（NodeController/RenderNode 有 native 创建成本）。歌词通常在几百行量级，每次切换都整体重建属于可感知开销。同时 `wordList.slice` 对每行每 display line 都产生新数组。

**优化方案**：
- **LrcLineView 复用/池化**：以 `(beginTime, endTime, text)` 为 key 复用旧的 view，仅更新属性，避免 NodeController/RenderNode 反复创建销毁；仅当真正变化（文本、时间、换行结果）时才新建。配合 P0-4，纯属性变化根本不必走重建。
- **diff 式增量更新**：`setDataSource` 对比新旧 display line 序列，只对变化段 `notifyDataAdd/Delete`，而不是 `clear(false)+notifyDataReload` 全量刷新（`ListAdapter` 已具备 `onDataAdd/onDataDelete/onDataReloaded` 能力，但当前从未使用增量路径）。
- `createDisplayLine` 的 `wordList.slice` 仅 KRC 行需要；对 LRC 行（`wordList` 为 undefined）当前 `line.wordList?.slice(...)` 实际无成本，但可显式短路避免误导；KRC 行可在 layout 阶段统一切片一次，而非每个 display line 独立 slice。

**预期收益**：换歌/改样式时避免大量 native 对象创建与 GC 压力；长歌词切换延迟明显下降。

### P1-3　`paragraphCache` 无界增长

**现状**：`LyricLayoutService.measureLines` 以 `text + '_' + width + '_' + fontSize` 为 key 缓存换行结果（`buildCacheKey`），缓存 Map 无容量上限，仅在 typeface 变化时 `clear()`。

**优化原因**：`width/fontSize` 参与 key，用户在播放器内反复调整字号/窗口尺寸/高亮比例时，会产生大量仅 width 或 fontSize 不同的条目，Map 无限膨胀，造成内存增长与 GC 压力（歌词库是常驻组件，长期运行场景明显）。

**优化方案**：为 `paragraphCache` 增加容量上限（如 512/1024 条）与 LRU 淘汰；或在 `scheduleDataSourceRebuild` 时按需清理与当前 `(width, fontSize)` 不匹配的旧条目。

**预期收益**：长期运行内存平稳，避免缓存无限累积。

### P1-4　`buildWordPrefixWidths` 对每个 word 做 native 测量

**现状**：`isWordMetricsDirty` 时对每个 word 累加 prefix 文本后执行 `measureTextWidth`（TextBlob 测量），native 调用次数 = word 数 × 前缀长度累加：

```ts
// lib/src/main/ets/view/LrcLineView.ets  buildWordPrefixWidths
private buildWordPrefixWidths(): number[] {
    const widths: number[] = []
    if (!this.isKrc) {
        return widths
    }
    const wordList = this.lyricLine.wordList
    if (wordList === undefined || wordList.length <= 0) {
        return widths
    }
    let prefixText = ''
    for (let i = 0; i < wordList.length; i++) {
        prefixText += wordList[i].text
        const width = i === wordList.length - 1 ? this.textWidth : this.measureTextWidth(prefixText)
        widths.push(width)
    }
    return widths
}
```

**优化原因**：每个 view 创建/字号变化时执行，KRC 行 word 多时 native 测量开销放大；尤其在 `setTextSize/setTypeface` 触发全量 view 重建时叠加。

**优化方案**：
- 将整行文本**一次测量**，再按 word 边界从连续 `TextBlob` 的 advance/offset 中切出各前缀宽度（利用文本游标按字符前进），把 N 次测量降为 1 次；
- 或将"word 前缀宽度"缓存按 `(text, textSize, typeface)` 复用（当前每次字号变化都重算）。

**预期收益**：KRC 行初始化/样式变化的 native 测量次数从 O(words) 降为 O(1)。

## 四、P2 级细节

1. **`splitWordsByLines` 的正则替换**（LyricLayoutService.ets）：`nextText.replace(/[^\w\s\u4e00-\u9fa5]+$/, '')` 每次 word 边界都构造正则匹配；可先判断尾部是否为非字词字符再替换，减少无谓的正则执行。
2. **`updatePosition` 对非聚焦行 no-op 判断已较好**：`LrcTextView.update` 对 LRC 行仅在 `isHighlight` 翻转时 invalidate，对 KRC 行比较 `drawingWidth !== previousWidth` 才 invalidate，这块已经是节流的，无需改动。
3. **`resolveFocusIndex` 是二分查找**，且 `validIndexes` 已过滤元数据行，设计合理，无需优化。
4. **播放时钟的自适应刷新已做得较好**：非 KRC 空闲时 ticker 最长休眠 250ms（`maxIdleRefreshInterval`），KRC 扫词时才 16ms，方向正确；结合 P1-1 的事件时间预计算后可进一步做到"无事可做即完全休眠"。

## 五、结论与优先级汇总

| 优先级 | 优化点 | 核心问题 | 预期收益 |
|---|---|---|---|
| P0 | 创建时 6 次重复测量 | 每 view 初始化重复 TextBlob 测量 | 首屏/重建耗时大幅下降 |
| P0 | 绘制型属性触发重测量 | 颜色/对齐变化仍走完整 updateConfig | 换肤/对齐切换零测量 |
| P0 | onAttributeChanged 无差别全量 | 视图层属性也遍历全部行、无旧值比较 | 属性变更开销与行数解耦 |
| P0 | lineSpace/alignMode 触发全量重建 | 不影响换行却全量 reload | 设置面板操作 O(1) |
| P0 | getLineCount 反复 split | 布局循环内重复字符串拆分 | 滚动/播放减少分配 |
| P1 | KRC 扫词每帧线性扫描 | 每帧 3 处 O(n) 扫词 | 扫词阶段 CPU 显著下降 |
| P1 | 数据源全量重建对象开销 | 全量 reload + Node 重建 | 换歌/改样式延迟下降 |
| P1 | paragraphCache 无界 | 缓存无限膨胀 | 长期运行内存平稳 |
| P1 | word 前缀宽度 N 次测量 | native 测量次数 = word 数 | 初始化测量降为 O(1) |
| P2 | splitWordsByLines 正则、其它 | 细节开销 | 边际收益 |

**建议的验证手段**（用于量化收益）：使用 SmartPerf Host / htrace 分别采集以下场景的 CPU 与内存：
1. `setLyric` 加载 500 行歌词（重点看 P1-2）；
2. 运行时连续点击"style"切换颜色/字号（重点看 P0-2/P0-3/P0-4）；
3. 播放长 KRC 行（如 krc6 中 20+ 词的句子）持续扫词 60 秒（重点看 P1-1）。

整体来看，该库的架构（RenderNode 自绘 + LazyForEach + 自适应 ticker）已经比较先进，主要性能冗余集中在"属性变更路径的过度重建"和"每帧线性扫词"两处，按上述 P0 五项优化即可获得显著收益，且改动面小、风险低。
