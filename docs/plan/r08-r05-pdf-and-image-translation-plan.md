# QuintBar 本地 PDF 处理（R08）与多入口图片翻译（R05）分阶段开发计划

> **计划编号**：`r08-r05-pdf-and-image-translation-plan`<br>
> **基线版本**：`v0.2.63`（`main @ f5c247e`） · **最低系统兼容**：macOS 13.0 – macOS 27<br>
> **调研与需求依据**：[R05 与 R08 深度实证调研报告](../advices/r05-r08-image-translation-and-pdf-research.html) · [待完善功能备忘录](../todo/README.md) · [系统架构](../ARCHITECTURE.md)<br>
> **配套台账**：[JSON 状态台账](r08-r05-pdf-and-image-translation-plan-task-status.json) · [可视化 HTML 看板](r08-r05-pdf-and-image-translation-plan.html)

<!-- TASK_STATUS_START -->
## 1. 工作项进度总表（全景台账）

| 工作项 | 优先级 | 状态 | 预计总耗时（AI 工时） | 实际耗时 | 已完成/总任务 | 完成进度 | 验收依据或备注 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **总计（全计划汇总）** | **P0** | **已完成** | **4.20 h** | **1.12 h** | **8/8** | **100.0%** | 仅统计 8 个末级叶子任务；每阶段执行模块单测与 5 档 SDK 编译门禁 |
| **P1 阶段一：R08 本地 PDF 处理（预检分级压缩 + 原生页面工坊）** | **P0** | **已完成** | **1.65 h** | **0.10 h** | **3/3** | **100.0%** | 动态 XML QuartzFilter 分页流式压缩 + 数字签名/加密预检 + PDFOutline 书签回填 + 拆分/合并/旋转 |
| ↳ `T1.1` R08 CGPDF 预检剖析器、动态三档 QuartzFilter 流式压缩与书签克隆回填核心 | P0 | 已完成 | 0.60 h | 0.04 h | 1/1 | 100.0% | PASS: bash PDFTools/Tests/run.sh（三档压缩字节严格递减、目录书签/超链接克隆保留、/Sig数字签名拦截、密码解锁与lstat防符号链接通过） |
| ↳ `T1.2` R08 原生页面工坊（多文件合并、页码范围拆分提取、单页旋转/删除与导图） | P0 | 已完成 | 0.50 h | 0.03 h | 1/1 | 100.0% | PASS: bash PDFTools/Tests/run.sh（页码区间解析、多文档合并生成章节书签、单页旋转/剔除与高清导图副本输出原件零修改） |
| ↳ `T1.3` R08 工作台双模式视图（前后单页放大对比 + 页面缩略图网格）与模块单测 | P0 | 已完成 | 0.55 h | 0.03 h | 1/1 | 100.0% | PASS: bash PDFTools/Tests/run.sh（36 项断言 0 失败，批量压缩拉帘对比与页面工坊双模式离屏挂载通过） |
| **P2 阶段二：R05 多入口离线图片翻译与版面原位回填** | **P0** | **已完成** | **1.65 h** | **0.11 h** | **3/3** | **100.0%** | Vision 33 语种段落聚类 + Apple Translation / 本机 oMLX 双离线路由 + 外环采样/毛玻璃 CoreText 回填 |
| ↳ `T2.1` R05 Vision 多语种检测与几何邻近行语义段落聚类引擎 | P0 | 已完成 | 0.55 h | 0.04 h | 1/1 | 100.0% | PASS: bash ImageTranslation/Tests/run.sh（Vision 33语种识别、跨行连字符合并、双栏防串栏、数字噪声过滤与lstat防符号链接通过） |
| ↳ `T2.2` R05 Apple Translation / 本机 oMLX 三层翻译路由与双模态自适应版面回填渲染器 | P0 | 已完成 | 0.60 h | 0.04 h | 1/1 | 100.0% | PASS: bash ImageTranslation/Tests/run.sh（回环地址隐私门禁、oMLX <think>/JSON解析、0700/0600 AES-GCM密钥存储与上下半区Y轴方向校验通过） |
| ↳ `T2.3` R05 光学分屏拉帘对照工作台/悬浮窗视图、双语文本侧栏与模块单测 | P0 | 已完成 | 0.50 h | 0.03 h | 1/1 | 100.0% | PASS: bash ImageTranslation/Tests/run.sh（23 项断言 0 失败，工作台与 864x536 悬浮对照窗离屏布局通过） |
| **P3 阶段三：四入口壳层打通、独立安全审计与真机桌面端到端验收** | **P0** | **已完成** | **0.90 h** | **0.91 h** | **2/2** | **100.0%** | Finder右键 + ⇧⌘K 空格预览按 ⌘T + 全局热键 + 剪贴板/截图联动 + 5档SDK门禁 + 真机验收 |
| ↳ `T3.1` Finder 右键、快捷工具（⇧⌘K 空格预览 ⌘T 直达）、全局热键与剪贴板浮窗联动接入 | P0 | 已完成 | 0.50 h | 0.33 h | 1/1 | 100.0% | 四入口（Finder右键、⇧⌘K 空格预览按 ⌘T 直达、全局热键/手势屏幕框选直译、剪贴板浮窗图片/文件翻译）与 UpdateActivityState 防中断全部打通；translateImage 全局热键采用零 AppleEvents TCC 权限的屏幕框选直译路径；Finder/QuickTools/Shortcuts/Recent 全部绿灯 |
| ↳ `T3.2` 独立安全/并发审校、5 档 SDK + 全裁剪门禁、签名安装与真机 Retina 端到端验收 | P0 | 已完成 | 0.40 h | 0.58 h | 1/1 | 100.0% | 完成独立安全/并发审计全部 11 项修复（URLSession 重定向防越界、加密 PDF 默认继承原密码、/Rotate 90/270 CFData MediaBox 尺寸保持、代数令牌防竞态）及 3 轮真机 Retina 像素级精修（oMLX ~/.omlx 端口与活跃对话模型自动发现、CTFrameGetVisibleStringRange 零丢行排版、IQR 抗离群纯色擦除、.borderless 悬浮面板与剪贴板 PDF 直通）；5-SDK（macOS 13–27）+ 全裁剪 + 全模块单测 0 告警通过，QuintBar v0.2.67（20067）已签名实装并通过真机验收 |
<!-- TASK_STATUS_END -->

---

## 2. 已拍板产品与技术决策基线（2026-12-27）

| 决策编号 | 决策主题 | 用户确认结论 | 工程与安全约束 |
| --- | --- | --- | --- |
| **D1** | 推进先后顺序 | 先落地 `R08`（PDF 处理），紧接落地 `R05`（图片翻译），本批次连续闭环交付 | 独立顶层模块目录 `PDFTools/` 与 `ImageTranslation/`；每个阶段通过单测与编译门禁后增量提交 |
| **D2** | `R08` 首版功能范围 | 三档动态离线压缩 + 数字签名/加密预检 + 单页清晰度对比预览 + 原生拆分/合并/旋转/导图一次闭环 | 弃用对既有混排 PDF 压缩率为 `0%` 的 `saveImagesAsJPEG` 单独调用，采用动态 `.qfilter` 分页 `autoreleasepool` 流式写出并递归克隆回填 `PDFOutline` 书签树；全部输出 `O_CREAT \| O_EXCL` 无冲突副本 |
| **D3** | `R05` 触发入口组合 | 采用「Finder 右键 + `⇧⌘K` 快捷工具空格预览按 `⌘T` 直达 + 全局热键直译 Finder 当前选中或屏幕框选 + 剪贴板历史浮窗联动」四入口组合 | 不强行劫持系统 `QuickLookUIService` 的 `public.image` 内置预览，零越权、零常驻 AX 轮询 |
| **D4** | `R05` 翻译引擎与隐私边界 | 默认纯本机离线双通道（macOS 15+/26+ `Apple Translation` + 本机 `127.0.0.1` `oMLX` 自动探测协同），并提供默认关闭的自定义 OpenAI 兼容端点 | 默认绝不联网；即使显式开启自定义远端端点，也仅发送 OCR 识别出的纯文本段落 JSON，绝不上传原图像素 |

---

## 3. 架构演进与依赖可视化

### 3.1 任务优先级与依赖 DAG

```mermaid
flowchart LR
    classDef p0 fill:#EFF6FF,stroke:#2563EB,stroke-width:2px,color:#1E3A8A;
    classDef done fill:#ECFDF5,stroke:#10B981,stroke-width:2px,color:#065F46;
    classDef gate fill:#F3E8FF,stroke:#7C3AED,stroke-width:2px,color:#4C1D95;

    subgraph S1["阶段一：R08 本地 PDF 处理 (1.65 h)"]
        T1_1["T1.1 预检器与三档动态滤镜压缩 (P0 · 0.60h)"]:::p0
        T1_2["T1.2 合并/拆分/旋转/导图工坊 (P0 · 0.50h)"]:::p0
        T1_3["T1.3 双模式工作台视图与单测 (P0 · 0.55h)"]:::p0
        T1_1 --> T1_2 --> T1_3
    end

    subgraph S2["阶段二：R05 多入口图片翻译 (1.65 h)"]
        T2_1["T2.1 Vision 33语种段落聚类 (P0 · 0.55h)"]:::p0
        T2_2["T2.2 双离线翻译路由与版面回填 (P0 · 0.60h)"]:::p0
        T2_3["T2.3 拉帘对照视图与模块单测 (P0 · 0.50h)"]:::p0
        T2_1 --> T2_2 --> T2_3
    end

    subgraph S3["阶段三：四入口打通与真机终验 (0.90 h)"]
        T3_1["T3.1 Finder/⇧⌘K预览/热键/剪贴板接入 (P0 · 0.50h)"]:::p0
        T3_2["T3.2 独立审计、5档SDK门禁与真机验收 (P0 · 0.40h)"]:::gate
        T3_1 --> T3_2
    end

    T1_3 --> T3_1
    T2_3 --> T3_1
```

### 3.2 R08 PDF 预检拦截、流式分页压缩与目录回填时序

```mermaid
sequenceDiagram
    autonumber
    participant User as "用户 / Finder / ⇧⌘K"
    participant Ctrl as "PDFToolsController"
    participant Pre as "PDFPreflightInspector"
    participant Eng as "PDFCompressionEngine"
    participant Disk as "O_CREAT | O_EXCL 副本文件"

    User->>Ctrl: "拖入或右键传入 PDF 文件列表"
    Ctrl->>Pre: "lstat 校验普通文件 + CGPDFDocument 剖析字典"
    Pre-->>Ctrl: "页数、加密状态、/Sig 数字签名标志、/AcroForm 标志、文字层样本"
    alt "存在 /Sig 数字签名且未确认知情"
        Ctrl-->>User: "标橙警示：压缩将重编码对象导致原数字签名失效（仅输出新副本）"
    end
    User->>Ctrl: "选择预设（高清220dpi / 均衡144dpi / 极限96dpi）并开始处理"
    Ctrl->>Eng: "生成临时 XML .qfilter + 逐页 autoreleasepool 流式绘制"
    Eng->>Eng: "递归克隆原 PDFDocument.outlineRoot 目录树与文档属性"
    Eng->>Disk: "ImageOutputNaming 同款 O_CREAT | O_EXCL 原子创建 -compressed.pdf"
    Disk-->>Ctrl: "返回原字节/新字节、节省率、防膨胀提示与可选 OCR 文本层状态"
```

### 3.3 R05 多入口图片翻译与自适应版面回填时序

```mermaid
sequenceDiagram
    autonumber
    participant Entry as "Finder右键 / ⇧⌘K ⌘T / 热键 / 剪贴板"
    participant Ctrl as "ImageTranslationController"
    participant OCR as "ImageTextParagraphClusterer (Vision)"
    participant Router as "TranslationEngineRouter"
    participant Render as "ImageOverlayRenderer (CoreGraphics + CoreText)"

    Entry->>Ctrl: "传入图片 URL 或 CGImage（截图/剪贴板）"
    Ctrl->>OCR: "VNRecognizeTextRequest(.accurate, 33语种自动检测)"
    OCR-->>Ctrl: "按行距、字高比与水平投影聚类后的 [ImageTextBlock]"
    alt "macOS 26+ 且系统已安装对应离线语言包"
        Ctrl->>Router: "无头 TranslationSession(installedSource:target:).translations(from:)"
    else "macOS 15 视图桥接或本机 127.0.0.1 oMLX 可达"
        Ctrl->>Router: "SwiftUI .translationTask 或本机 oMLX 全图段落 JSON 上下文翻译"
    end
    Router-->>Ctrl: "返回段落译文数组 + 实际执行引擎标签"
    Ctrl->>Render: "外环 3px 中位色/方差采样 -> 纯色羽化遮罩或毛玻璃底托 + CTFramesetter 二分字号排版"
    Render-->>Ctrl: "合成与原图等分辨率的译文 CGImage，驱动光学分屏拉帘舞台"
```

---

## 4. 原子任务零歧义实施细则

### 4.1 `T1.1` R08 CGPDF 预检剖析器、动态三档 QuartzFilter 流式压缩与书签克隆回填核心
1. **精确目标文件**：新建 `PDFTools/PDFToolTypes.swift`、`PDFTools/PDFOutputNaming.swift`、`PDFTools/PDFPreflightInspector.swift`、`PDFTools/PDFCompressionEngine.swift`。
2. **现状病灶**：`PDFKit` 的 `saveImagesAsJPEGOption` 对既有混排 PDF 压缩率为 `0%`；系统默认 `Reduce File Size.qfilter` 档位固定且会丢失 `PDFOutline` 目录书签、静默破坏 `/Sig` 数字签名。
3. **零歧义实施步骤**：
   - `PDFCompressionPreset` 三档参数：
     - `.highFidelity`（高清保真）：`dpi = 220, maxPixels = 2200, quality = 0.85`
     - `.balanced`（均衡推荐，默认）：`dpi = 144, maxPixels = 1400, quality = 0.68`
     - `.maximumSavings`（极限瘦身）：`dpi = 96, maxPixels = 900, quality = 0.48`
   - `PDFPreflightInspector.inspect(url:password:)`：`lstat` 拒绝符号链接/目录/超 1 GiB 异常文件；通过 `CGPDFDocument` 遍历 `/Root -> /AcroForm -> /Fields` 与每页 `/Annots` 检测 `/FT == /Sig` 或 `/SigFlags > 0`，统计页数、加密锁状态、前 3 页可提取字符数（判断是否为无文字扫描件）。
   - `PDFCompressionEngine.compressToCopy(...)`：在临时目录写入精确 XML `.qfilter`（用后 `defer` 清理），优先通过 `PDFDocument.write(to: tempOut, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter])` 保留页面 `PDFAnnotation` 超链接（若为无文字纯扫描件且开启 `embedOCRLayer`，按目标 DPI 渲染 `PDFPage(image:options:)` 并附带 `.saveTextFromOCROption: true`），随后重开 `tempOut` 递归深拷贝 `sourceDoc.outlineRoot` 书签树与 `documentAttributes`，最后经 `O_CREAT | O_EXCL` 原子落盘至 `*-compressed.pdf`。
4. **避坑与约束**：绝不覆盖原 PDF；若包含 `/Sig` 数字签名且调用参数 `allowSignedInvalidation == false`，必须抛出结构化需要确认错误；若压缩后体积未减小，标记 `sizeIncreasedWarning = true`。
5. **可复制验收门禁**：`bash PDFTools/Tests/run.sh`（验证三档字节严格递减、超链接与多级 `PDFOutline` 书签保留、`/Sig` 数字签名检出拦截、加密 PDF 密码解锁与符号链接拒绝）。

### 4.2 `T1.2` R08 原生页面工坊（多文件合并、页码范围拆分提取、单页旋转/删除与导图）
1. **精确目标文件**：新建 `PDFTools/PDFPageWorkshop.swift`、`PDFTools/PDFToolsController.swift`。
2. **现状病灶**：用户压缩前后常需剔除空白页、旋转倒置扫描页、提取指定页码区间（如 `1-3, 5`）或将多份扫描件合并为一份副本。
3. **零歧义实施步骤**：
   - `PDFPageRangeParser.parse(_ expression: String, pageCount: Int) throws -> [Int]`：支持 `"1-3, 5, 8-10"`（1-indexed 输入，输出去重或保序 0-indexed 页码数组，越界或非法语法返回明确中文错误）。
   - `PDFPageWorkshop`：
     - `merge(urls:passwords:destinationDir:baseName:)`：逐页插入新 `PDFDocument` 并保留各子文档顶层书签为章节节点，输出 `*-merged.pdf`。
     - `extractPages(url:password:rangeExpression:pageRotations:deletedPages:destinationDir:)`：按页应用旋转增量（`0/90/180/270`）与删除集合后导出 `*-extracted.pdf` 或 `*-edited.pdf`。
     - `exportPagesAsImages(url:password:pageIndices:format:dpi:destinationDir:)`：按指定 DPI 渲染页面为 PNG/JPEG 独立文件集。
   - `PDFToolsController`（`@MainActor ObservableObject`）：管理工作台双标签（`批量压缩` / `页面工坊`）、有界并发（`maxConcurrency = 2`）、取消与前后单页预览图异步渲染。
4. **避坑与约束**：所有页操作均生成独立新文件，原输入 PDF SHA-256 必须 100% 不变。
5. **可复制验收门禁**：`bash PDFTools/Tests/run.sh`（验证页码表达式解析边界、合并页数与书签、提取+旋转角度生效、导出图片分辨率正确且原文件零改动）。

### 4.3 `T1.3` R08 工作台双模式视图与模块单测
1. **精确目标文件**：新建 `PDFTools/PDFToolsView.swift`、`PDFTools/Tests/main.swift`、`PDFTools/Tests/run.sh`。
2. **现状病灶**：需在一屏清晰的原生工作台内同时承载批量压缩前后画质核验与直观的可视化页面编排，且严禁出现深色模式按钮发白或胶囊折行。
3. **零歧义实施步骤**：
   - 使用 `WorkbenchColors`、`.workbenchGlassButton(prominent: true).tint(controlTint)` 主按钮与 `.workbenchSecondaryButton()` 中性次级按钮；
   - 「批量压缩」模式：左队列（显示页数、原大小、签名/加密徽标、压缩节省绿标胶囊）+ 右单页光学分屏拉帘放大对比舞台（翻页器 + 原件页 vs 压缩后页 1:1 像素对齐拉帘对比）+ 下方三档压缩胶囊与签名确认开关；
   - 「页面工坊」模式：可视化页面缩略图网格（单击多选、单页左旋/右旋/标记删除徽标）、页码范围提取输入框、多文件合并顺序列表与导出图像快捷入口。
4. **避坑与约束**：所有胶囊文本必须加 `.lineLimit(1).fixedSize(horizontal: true, vertical: false)`；缩略图使用 `NSCache` + `Task.detached` 生成 `CGImage` 再回主线程包装 `NSImage`，满足 Swift 6 并发安全。
5. **可复制验收门禁**：`bash PDFTools/Tests/run.sh` 全部断言 0 失败、`-warnings-as-errors` 零告警。

### 4.4 `T2.1` R05 Vision 多语种检测与几何邻近行语义段落聚类引擎
1. **精确目标文件**：新建 `ImageTranslation/ImageTranslationTypes.swift`、`ImageTranslation/ImageParagraphClusterer.swift`。
2. **现状病灶**：`Screenshots/CaptureTextRecognition.swift` 仅按单行输出且固定中英双语，跨行外文长句逐行翻译会破坏语法结构。
3. **零歧义实施步骤**：
   - `VNRecognizeTextRequest` 开启 `.accurate`、`usesLanguageCorrection = true`、`automaticallyDetectsLanguage = true`（支持 33 种系统离线识别语言）；
   - `ImageParagraphClusterer.cluster(lines:)`：将 Vision 归一化坐标（左下原点）转换为左上原点视觉阅读序，满足①垂直间距 $\Delta y \le 0.65 \times \max(h_1, h_2)$、②字高比 $\in [0.68, 1.47]$、③水平投影重叠率 $\ge 0.25$ 或左边缘对齐误差 $\le 1.8 \times h$ 的相邻行合并为同一 `ImageTextBlock`（拉丁语系行间以空格拼接并消去行尾连字符 `-`，CJK 行间无缝拼接），同时过滤纯数字/单符号噪声块（无需翻译）。
4. **避坑与约束**：`lstat` 拒绝符号链接；支持 `Task` 取消时立即释放底层 `CGImage`。
5. **可复制验收门禁**：`bash ImageTranslation/Tests/run.sh`（验证多行英文断句合并、双栏左右独立不串栏、纯数字噪声跳过及真实合成外文图 OCR 检出）。

### 4.5 `T2.2` R05 三层本地优先翻译路由与双模态自适应版面回填渲染器
1. **精确目标文件**：新建 `ImageTranslation/TranslationEngineRouter.swift`、`ImageTranslation/ImageOverlayRenderer.swift`。
2. **现状病灶**：`Translation.framework` 仅 macOS 15+ 可用（macOS 26+ 支持无头构造，macOS 15 需 SwiftUI `.translationTask` 桥接），macOS 13/14 无系统翻译框架；且不能引入 GPL-3.0 的重型 PyTorch 嵌字依赖。
3. **零歧义实施步骤**：
   - 条件编译宏严格遵循 `Scripts/build-config.sh`：`#if (QUINTBAR_SDK_MACOS_15 || !QUINTBAR_SDK_EXPLICIT) && canImport(Translation)` 弱链接 `Translation`；在 `#if QUINTBAR_SDK_MACOS_26` + `if #available(macOS 26.0, *)` 下优先使用无头 `TranslationSession(installedSource:target:)` 批量翻译，macOS 15.x 使用隐藏 SwiftUI `.translationTask` 宿主视图桥接；
   - 内置 `LocalOpenAICompatibleTranslator`：默认优先探测/连接本机离线 `oMLX`（`http://127.0.0.1:8000/v1` 等回环地址，强制校验证书/主机名，未开启远端授权时严禁向非 `127.0.0.1`/`localhost`/`::1` 发送任何请求！），以结构化 JSON 一次性提交整图全部文本块，获取上下文一致的简体中文译文；
   - `ImageOverlayRenderer.render(source:blocks:)`：对每个 `ImageTextBlock` 采样外围 `3px` 环形像素计算中位 RGB 与标准差 $\sigma$：当 $\sigma < 26$（纯色/平滑底）时绘制圆角中位色遮罩抹除原文；当 $\sigma \ge 26$（复杂照片纹理）时对局部区域做 `CIGaussianBlur` + 深/浅半透明高对比底托；再用 `CTFramesetter` 二分搜索最优字号将译文精准排版回原框。
4. **避坑与约束**：未开启远端开关时，任何非本机回环 URL 必须在客户端请求发出前直接拦截报错（单元测试强校验零外网泄漏）；输出图像保持原图像素宽高比与分辨率，原文件零改动。
5. **可复制验收门禁**：`bash ImageTranslation/Tests/run.sh`（验证回环地址白名单安全门禁、oMLX JSON 批翻译解析、纯色底与复杂纹理底双模态回填图像渲染及 `CTFramesetter` 长译文不越界）。

### 4.6 `T2.3` R05 光学分屏拉帘对照工作台/悬浮窗视图与模块单测
1. **精确目标文件**：新建 `ImageTranslation/ImageTranslationController.swift`、`ImageTranslation/ImageTranslationView.swift`、`ImageTranslation/ImageTranslationPanel.swift`、`ImageTranslation/Tests/main.swift`、`ImageTranslation/Tests/run.sh`。
2. **现状病灶**：从 Finder 右键、`⇧⌘K` 空格预览或全局热键触发图片翻译时，用户期望既有轻量即时弹出的原图/译文对照预览窗，也可在工作台集中调优引擎与批量查看。
3. **零歧义实施步骤**：
   - 提供轻量悬浮对照窗 `ImageTranslationPanel`（`Esc` 秒关、光学分屏拉帘对比、按住空格/按钮看原图、右侧折叠式原文↔译文段落对照列表、一键复制全部译文、`O_EXCL` 另存译文图片）以及工作台设置与操作页 `ImageTranslationView`（包含「选择图片…」「框选屏幕翻译」「翻译剪贴板图片」三快捷动作与离线翻译引擎配置卡片）。
4. **避坑与约束**：中文输入法 `hasMarkedText()` 时礼让键盘事件；全部次级按钮采用 `.workbenchSecondaryButton()`。
5. **可复制验收门禁**：`bash ImageTranslation/Tests/run.sh` 全部断言 0 失败、`-warnings-as-errors` 零告警。

### 4.7 `T3.1` 四入口壳层打通、Finder/QuickTools/全局热键/剪贴板联动与文档更新
1. **精确目标文件**：`Scripts/sources.sh`、`App/Shell/ToolModel.swift`、`App/Shell/ControlCenter.swift`、`App/Shell/AppDelegate.swift`、`App/Shell/AppDelegate+Menus.swift`、`App/Shell/QuickActions.swift`、`App/Shell/ToolCommandDispatcher.swift`、`App/Updates/UpdateReadiness.swift`、`Clipboard/ClipboardPanel.swift`、`Finder/Shared/FinderCommand.swift`、`Finder/Shared/FinderMenuPreferences.swift`、`Finder/Extension/FinderSync.swift`、`Finder/Host/FinderIntegration.swift`、`QuickTools/QuickSearch.swift`、`QuickTools/QuickToolsWindow.swift`、`QuickTools/QuickToolsPanel.swift`、`Gestures/GestureBindings.swift`、`Shortcuts/ShortcutEvidence.swift`、`Shortcuts/ShortcutInspectorView.swift`、`test.sh`、`docs/ARCHITECTURE.md`、`docs/designs/SITEMAP.md`、`docs/todo/README.md`。
2. **零歧义实施步骤**：
   - Finder 右键新增 `FinderCommand.imageTranslation`（「翻译图片…」）与 `FinderCommand.pdfTools`（「压缩与处理 PDF…」）；
   - `QuickTools`（`⇧⌘K`）新增内置工具 `.imageTranslation` / `.pdfTools`、文件二级菜单对应项，以及在 `QuickToolsWindow` 空格 `QLPreviewView` 预览图片或 PDF 时顶部提示并响应 **`⌘T`** 一键送入图片翻译或 PDF 处理；
   - 新增可绑定全局热键/手势动作 `QuintBarCommandKind.translateImage`（「翻译选中或框选图片」：前台为 Finder 且选中图片文件时直译该文件，否则调用屏幕选区框选后直译）；
   - `ClipboardPanel` 右侧图片预览栏新增「翻译」按钮一键调用 `R05`；`UpdateActivityState` 新增 `pdfBatchActive` 与 `imageTranslationActive` 忙碌保护。
3. **可复制验收门禁**：Finder 扩展 4 套测试 + QuickTools 单测 + Shortcuts/ConfigMigration 单测 + `--without-gestures --without-fans --without-finder` 裁剪编译全绿。

### 4.8 `T3.2` 独立安全/并发审校、5 档 SDK 全门禁、签名安装与真机 Retina 端到端验收
1. **实施与验收步骤**：
   - 调用独立只读 `research` Subagent 对 `PDFTools/`、`ImageTranslation/` 及壳层改动做安全、隐私（零外网泄漏）、并发与文件防覆盖审计，发现问题当场修复并补回归测试；
   - 通过模拟 macOS SDK `13 / 14 / 15 / 26 / 27` `-warnings-as-errors` 与全部模块测试；
   - 按 `AGENTS.md` 自动递增 `VERSION` 小版本号，更新 `CHANGELOG.md`，执行 `./build.sh && ./Scripts/install.sh` 实装至 `/Users/wangjian/Applications/QuintBar.app`；
   - 使用 `macos-computer-use` 在真机桌面端到端实测 PDF 压缩/页面工坊与图片翻译（含拉帘对照窗），采集 Retina 窗口截图逐张核验视觉层次后清理全部临时测试文件。

---

## 5. 执行过程设计微调与无缝交接日志

| 时间 (UTC+8) | 任务 ID | 变更与决策摘要 | 实测验收证据 | 下一待办指针 |
| --- | --- | --- | --- | --- |
| `2026-12-27 03:08` | `INIT` | 基于 R05/R08 实证调研报告与用户确认的 D1–D4 决策建立开发计划与台账 | 8 个末级叶子任务建模完成（预计总计 4.20 AI 工时） | `T1.1` |
| `2026-12-27 03:17` | `T1.1` | 完成 CGPDF 预检剖析器、动态 XML QuartzFilter 分页流式压缩与新建 PDFDocument 容器书签树回填 | PASS: bash PDFTools/Tests/run.sh（三档压缩字节严格递减、目录书签/超链接克隆保留、/Sig数字签名拦截、密码解锁与lstat防符号链接通过） | `T1.2` |
| `2026-12-27 03:17` | `T1.2` | 完成 PDFPageWorkshop 多文件合并、页码范围提取、单页旋转剔除与有界并发控制器 | PASS: bash PDFTools/Tests/run.sh（页码区间解析、多文档合并生成章节书签、单页旋转/剔除与高清导图副本输出原件零修改） | `T1.3` |
| `2026-12-27 03:17` | `T1.3` | 完成 PDFToolsView 双模式工作台视图与模块自动化测试闭环 | PASS: bash PDFTools/Tests/run.sh（36 项断言 0 失败，批量压缩拉帘对比与页面工坊双模式离屏挂载通过） | `T2.1` |
| `2026-12-27 03:24` | `T2.1` | 完成 ImageParagraphClusterer 多语种识别与几何段落块聚类引擎 | PASS: bash ImageTranslation/Tests/run.sh（Vision 33语种识别、跨行连字符合并、双栏防串栏、数字噪声过滤与lstat防符号链接通过） | `T2.2` |
| `2026-12-27 03:24` | `T2.2` | 完成 Apple Translation / 本机 oMLX 路由器与外环色彩采样 + CoreText 自适应回填渲染器 | PASS: bash ImageTranslation/Tests/run.sh（回环地址隐私门禁、oMLX <think>/JSON解析、0700/0600 AES-GCM密钥存储与上下半区Y轴方向校验通过） | `T2.3` |
| `2026-12-27 03:24` | `T2.3` | 完成光学分屏拉帘对照工作台/悬浮窗、双语编辑实时重绘与模块单测闭环 | PASS: bash ImageTranslation/Tests/run.sh（23 项断言 0 失败，工作台与 864x536 悬浮对照窗离屏布局通过） | `T3.1` |
| `2026-12-27 03:52` | `T3.1` | 完成 T3.1 多入口壳层路由接入（含剪贴板图片文件直译、⇧⌘K 空格预览 ⌘T 防连击、全局框选直译免额外 Automation TCC 授权记录）并通过全套扩展与回归门禁 | 四入口（Finder右键、⇧⌘K 空格预览按 ⌘T 直达、全局热键/手势屏幕框选直译、剪贴板浮窗图片/文件翻译）与 UpdateActivityState 防中断全部打通；translateImage 全局热键采用零 AppleEvents TCC 权限的屏幕框选直译路径；Finder/QuickTools/Shortcuts/Recent 全部绿灯 | `T3.2` |
| `2026-12-27 05:02` | `T3.2` | 完成 T3.2 独立审计修复、5 档 SDK 全门禁与 QuintBar v0.2.67 真机桌面 Retina 端到端精修验收，全计划 8/8（100.0%）闭环交付 | 完成独立安全/并发审计全部 11 项修复（URLSession 重定向防越界、加密 PDF 默认继承原密码、/Rotate 90/270 CFData MediaBox 尺寸保持、代数令牌防竞态）及 3 轮真机 Retina 像素级精修（oMLX ~/.omlx 端口与活跃对话模型自动发现、CTFrameGetVisibleStringRange 零丢行排版、IQR 抗离群纯色擦除、.borderless 悬浮面板与剪贴板 PDF 直通）；5-SDK（macOS 13–27）+ 全裁剪 + 全模块单测 0 告警通过，QuintBar v0.2.67（20067）已签名实装并通过真机验收 | `无（全部完成）` |
