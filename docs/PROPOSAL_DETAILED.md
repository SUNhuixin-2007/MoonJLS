# MoonJLS 项目申报书

申请人：孙卉欣；GitHub：SUNhuixin-2007；Mooncakes：SHX-ai-nb（GitHub 改名前的注册名，属于同一账号）。

申报项目为 MoonJLS，本次许可修订版本为 0.2.1。下文中的“已实现”和测试结果依据仓库中 2026 年 11 月 26 日与 11 月 30 日的验证记录，后续工作以完整 JPEG-LS 基线符合性为验收目标。

**1、项目名称**

MoonJLS——面向 MoonBit/Wasm 的 JPEG-LS 无损与近无损图像编解码库。

**2、项目简介与最终目标**

科研灰度图、工业采集图和部分多通道原始图像需要保留整数样本的实际数值。例如，一幅 12 位灰度图的像素可能参与阈值判断、误差分析或后续数值计算，导入、归档和跨工具交换时都需要维持样本精度。应用还需要明确控制解码尺寸、内存使用和异常输入的处理方式。MoonJLS 面向这些需求，提供可由 MoonBit 程序调用的 JPEG-LS 无损与近无损编解码组件。

项目以成熟 CharLS 的选定算法路径为移植基础，用纯 MoonBit 实现邻域预测、上下文更新、误差量化、游程处理、Golomb 编解码及码流读写。核心支持 2 至 16 位无符号整数样本。`NEAR=0` 时精确恢复每个样本，近无损模式使用显式 `NEAR` 参数约束样本误差。宿主程序可采用整图接口，也可按行提供输入、接收输出，从而接入不同的文件系统、采集方式和应用界面。

**最终交付目标是实现 ITU-T T.87 / ISO/IEC 14495-1 完整 JPEG-LS 基线编解码符合性。** 验收覆盖标准第 8 章要求、Annex E 全部 12 组，以及映射、点变换、缩略格式、重启和标记语法等专项机制。当前实现已经具备编解码主体和独立互操作基础，完整基线中的其余能力按照第五项的状态矩阵推进。[标准依据](https://www.itu.int/rec/T-REC-T.87-199806-I/en)

v0.1.x 的 `MAXVAL=2^P-1` 用于建立首轮互操作证据，是阶段性工程限制。v0.2.0 已支持合法的非满范围 MAXVAL，并提供官方参考程序生成的输入、独立重建值和本库输出案例。最终数值范围为 `P=2…16`、`1≤MAXVAL<2^P`、`0≤NEAR≤min(255, floor(MAXVAL/2))`。这一范围同时用于参数验证、误差编码和样本重建。

**3、项目方向与通用性**

本项目属于标准图像编解码基础库和成熟开源软件跨平台移植。它面向 JPEG-LS 码流与整数图像之间的转换，使用统一的图像、参数、错误和资源预算接口。浏览器 Wasm、JavaScript 文件工具及原生 MoonBit 应用可复用同一套核心，具体文件访问、显示、存储事务和采集设备连接由宿主提供。

迁移工作的价值主要体现在部署和数据语义两方面。纯 MoonBit 核心可随 MoonBit 工程编译到目标后端，应用据此组织自己的构建和分发过程。图像接口保留样本位深和整数值，调用方可直接衔接数值分析，并在业务允许时选择有明确误差界的近无损归档。

选题比较围绕实际编码标准展开。已调研的 `mizchi/image-mbt`、`moonbitstack/moonimage` 等项目提供常见图像格式支持，其公开说明中的常规 JPEG 路径主要采用 DCT。MoonJLS 的工作对象是 T.87 的 SOF55 码流、LOCO-I 邻域预测、常规与游程上下文以及 Golomb 熵编码。JPEG XL、JPEG 2000 和 DICOM 文档解析各有自己的格式或容器职责，应用可按数据格式组合使用相应组件。调研项目、默认分支、公开能力及检索范围均已记录。[生态差异与调研材料](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/DIFFERENTIATION.md)

通用性也体现在输入方式和约束方式上。相同编码器既可接收完整数组，也可接收稳定的像素行。资源受限的调用方可以设置像素、样本、压缩字节、元数据和段数预算。当前整图模型支持 1 至 4 个同尺寸分量，最终基线阶段将增加分量平面与扫描分组模型，承接异采样及更完整的分量表达。

**4、至少三个完整预期使用场景**

### 场景一：浏览器离线科研图像分析

使用者为需要在本机查看和分析高位深图像的研究人员。输入是一幅外部工具生成的受支持 12 位或 16 位灰度 JPEG-LS，预期输出为保持整数精度的样本数组、分析结果或 PGM 文件。

完整流程是由宿主读取压缩字节，先核查图像尺寸、位深、参数和预算，再调用 Wasm 编译的 MoonJLS 完成解码。应用将返回的整数数组交给统计或计算逻辑，并根据显示需要生成预览。如果用户选择导出，则将原始整数样本写入保持精度的文件。处理选区时，ROI 接口沿预测依赖解码相关扫描，只保存选区输出。

本场景以无损像素一致性和资源控制验收。`NEAR=0` 的解码结果逐样本对照独立解码器，预览转换另行检查。截断码流、非法参数和超预算输入应产生可识别错误。应用界面由使用该库的宿主开发，现有项目交付其所依赖的编解码与文件交换能力。

### 场景二：工业采集数据按行归档

使用者为开发采集和归档程序的工程师。输入可以是逐行到达的灰度或 RGB 数据。例如，一套校准流程输出 10 位容器中的灰度样本，实际有效上限为 1000，归档文件需要保留该数值范围。

采集宿主先确认行宽、分量数和样本上限，将数据交给 `RowEncoder` 或按行拉取接口。编码器维护相邻重建行和上下文状态，逐步将压缩字节交给宿主。宿主将数据写入临时文件，在编码成功结束后完成归档。灰度及受支持的交织彩色路径可使用推送接口，需要回访输入的多扫描路径使用稳定行源。

默认归档采用 `NEAR=0`。若业务已经定义可接受的整数误差，则显式配置近无损参数，并在文件或业务元数据中保留使用条件。下游读取归档后，对照独立解码结果检查每个样本。非满范围灰度可使用本项目记录的官方参考程序路径进行核对，满范围组合沿用已有 CharLS 互操作矩阵。

验收同时覆盖数值正确性和失败行为。MAXVAL=1000 的码流应记录真实上限，无损重建保持原值，近无损重建满足指定误差界。输入行非法、回调失败或输出预算不足时，编码任务返回错误，宿主处理本次临时输出。采集驱动、硬件连接和归档事务由集成应用负责。

### 场景三：跨语言原始图像批量转换

使用者为需要在 C++、Python 与 MoonBit 工具链之间交换图像的工程师。输入包括受支持的 JLS，以及 PGM、PPM、PAM 原始图像。输出供另一套分析程序或编码工具继续使用。

工程师通过文件工具导入 JLS，完成结构检查和完整解码后，导出保持样本精度的 PGM、PPM 或 PAM。反向流程读取原始图像，校验 MAXVAL、字节序和分量布局，编码为 JLS，再由外部工具解码核对。二进制 P5/P6 输入支持按行读取，PAM/ASCII 输入和文件解码的整图存储需求在文档中明确说明。

验收覆盖 8、12、16 位、Alpha、近无损和超宽图像。对相同无损输入比较全部重建值，对近无损输入比较误差上限和参考重建数组。文件工具采用独占创建输出，遇到已有目标文件时返回错误，处理失败后清理本次部分输出。`inspect` 提供结构信息，完整 `decode` 负责验证熵数据和结束填充。

**5、核心功能、技术路线与阶段验收**

### 5.1 编解码核心与模块协作

实现按照图像参数、码流结构、熵编码状态、扫描组织和宿主交换组织职责。图像入口先校验尺寸、精度、分量数、样本数量与实际 MAXVAL，再解析或产生 SOF55、LSE、SOS 等标记。分配缓冲前检查乘法和索引范围，元数据与扫描段也受相应预算约束。

常规模式使用已重建的左、上、左上和右上邻居计算梯度，按 NEAR 与 T1/T2/T3 量化并进行符号归一，再由邻域中值预测和上下文偏差修正得到预测值。误差经过量化、RANGE 归约和有符号映射后，使用由 A/N 统计决定的 Golomb 参数编码。解码器以相同顺序恢复误差并更新 A/B/C/N 状态，保持双方的预测历史一致。

游程模式处理梯度量化为零时的连续样本。实现使用标准 J 表和 run index 表达长度，分别处理行尾和游程中断。中断样本使用相应的专用上下文恢复误差，各交织模式按扫描顺序维护所需分量状态。近无损编码也使用重建值推进后续邻域，这一过程直接关系到逐样本误差界能否持续成立。

位流层处理 JPEG-LS 的零位填充、受限 Golomb 码、扫描结束对齐和标记边界。遇到 `0xff` 后，后续字节的有效数据位数按标准处理。解码时检查码字边界、截断和非法填充，防止错误熵数据被解释为有效样本。实现细节和状态关系已在技术文档中展开。[技术设计](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/TECHNICAL_DESIGN.md)

### 5.2 MAXVAL 与帧精度的独立处理

帧精度 P 表示样本容器的精度，MAXVAL 表示该扫描实际允许的样本上限。公开配置中的 MAXVAL=0 表示自动取默认值，解析后的实际值用于参数推导和像素校验。对于 P=10、MAXVAL=1000，编码器保存真实 1000，并据此处理误差和重建范围。

主要参数按 T.87 推导：

```text
RANGE = floor((MAXVAL + 2 × NEAR) / (2 × NEAR + 1)) + 1
bpp   = max(2, ceil(log2(MAXVAL + 1)))
qbpp  = ceil(log2(RANGE))
LIMIT = 2 × (bpp + max(8, bpp))
```

以 MAXVAL=1000 为例，NEAR=0 时 RANGE=1001、bpp=10、qbpp=10、LIMIT=40。NEAR=3 时 RANGE=144、qbpp=8，bpp 和 LIMIT 仍分别为 10 和 40。这些值随实际数值域计算，即使采用 P=16 的容器，也按实际 MAXVAL 建立编码状态。默认阈值按实际 MAXVAL/NEAR 求值，显式 T1/T2/T3/RESET 逐项校验。

边界测试覆盖 MAXVAL=1、2、2 的幂及接近 65535 的代表值，也覆盖精度大于实际样本所需位数的情形。编码时检查样本是否超过上限，解码重建按数值上下界限幅。现有测试还将这些参数贯穿到推送、重启和文件接口。

### 5.3 非满范围 MAXVAL 的实际输入与输出

公开案例使用一幅 17×9 的合成灰度图，共 153 个样本，P=10、MAXVAL=1000。PGM 以大端双字节保存样本，JLS 中 SOF55.P=10、LSE1.MAXVAL=1000。NEAR=0 和 NEAR=3 均提供原图、官方参考编码、本库编码和独立重建文件。

| 参数 | 原始输入 | 官方参考编码 | MoonJLS 编码 | 官方程序解码本库输出 | 结果 |
| --- | --- | --- | --- | --- | --- |
| MAXVAL=1000，NEAR=0 | [PGM](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/fixtures/t87-maxval/examples/max1000-near0-input.pgm) | [JLS](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/fixtures/t87-maxval/examples/max1000-near0-reference.jls) | [JLS](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/fixtures/t87-maxval/examples/max1000-near0-moonjls.jls) | [PGM](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/fixtures/t87-maxval/examples/max1000-near0-moonjls-reference-decoded.pgm) | 153 个样本全部精确相等 |
| MAXVAL=1000，NEAR=3 | [PGM](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/fixtures/t87-maxval/examples/max1000-near3-input.pgm) | [JLS](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/fixtures/t87-maxval/examples/max1000-near3-reference.jls) | [JLS](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/fixtures/t87-maxval/examples/max1000-near3-moonjls.jls) | [PGM](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/fixtures/t87-maxval/examples/max1000-near3-moonjls-reference-decoded.pgm) | 实测最大绝对误差为 3 |

原始输入的前六个样本为 `[0,370,754,87,307,925]`，NEAR=3 的独立重建前六个样本为 `[0,371,756,85,309,927]`。全部样本、逐文件 SHA-256、参考程序摘要和执行记录均已公开，评审可下载相同输入复现。[完整证据与命令](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/MAXVAL_EVIDENCE.md)

官方参考分层矩阵共 144 组，包含 90 组非满范围与 54 组满范围对照，两个方向均已执行。验证时，外部编码码流由 MoonJLS 解码并比较完整重建数组，本库编码码流交外部程序解码，再核对重建一致性与原始样本误差。矩阵覆盖阶跃、渐变、确定性噪声和窄图等输入。[机器可读现场报告](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/T87_MAXVAL_VALIDATION.json)

### 5.4 完整基线范围与待完成事项

最终范围覆盖 T.87 的基线语义。资源预算作为部署参数，合法格式功能按下表实现和验收。当前实现状态在每项中明确列出，完成后同步更新兼容性清单。

| 标准能力 | 当前状态 | 后续实现与验收方式 |
| --- | --- | --- |
| 预测、常规/游程模式、实际 MAXVAL 与 NEAR | 编解码主体已实现，具备分层独立证据 | 继续覆盖参数边界、不同扫描的参数生效时点及完整重建数组 |
| 分量和扫描模型 | 支持 1–4 个同尺寸分量和三种交织，部分组合待补独立证据 | 增加带独立尺寸与 Hi/Vi 的 Plane 模型及扫描分组，按规范合法域处理帧和扫描分量，覆盖异采样的行序和边界 |
| 映射表、续表和缩略格式 | 待实现 | 实现 LSE2/LSE3、表标识、条目宽度、延续和覆盖校验，支持先安装纯表数据再解码依赖该表的缩略图像，输出以 Wt 字节表达 |
| point transform | 当前处理 Pt=0 | 增加合法 Pt 的预处理与逆变换，校验与映射表的组合约束，分别核查编码域、输出域和误差规则 |
| 尺寸与合法标记次序 | 已支持常用标记及 LSE4，延迟高度等语法待补 | 支持 LSE4 的完整合法次序、零高度及首扫描后的 DNL，读取宽字段后进行预算检查 |
| 重启与宽字段 | 已有同尺寸采样下的 16 位 DRI/RST | 按 MCU 推进异采样分量，处理 Vi 行组与底部补齐，补齐 24/32 位 DRI/DNL、RST 循环与上下文复位 |
| 编码器和解码器符合性 | 官方附件解码已有部分通过记录 | 分别执行第 8 章的编码和解码符合性过程，逐项记录 Annex E 12 组及专项机制的结果 |

SPIFF 包装和 HP1/HP2/HP3 保留为附加兼容能力，按各自已验证的组合提供支持。Part 2、完整 DICOM 文档处理以及受损图像修复另属其他功能范围。完整基线任务、标准条款和接口演进关系已整理为逐项计划。[基线范围与阶段门槛](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/BASELINE_PLAN.md)

### 5.5 工程约束、已有验证与复现

参数和资源控制贯穿编解码过程。当前默认预算包括 16,777,216 像素、67,108,864 样本、268,435,456 压缩字节、1,048,576 元数据字节和 4,096 段。调用方可按部署环境调整预算，库继续检查整数索引、行字节和尺寸乘法。按行接口使用相邻重建行与固定上下文，压缩输入、压缩输出及整图数组的占用由所选接口决定。

输入不合法、回调异常或预算耗尽时，接口返回明确错误。推送编码器失败后进入不可继续状态，输出回调的重入在修改编码状态前拒绝。真实文件工具采用独占创建和失败清理，解码保留结束填充、尾随字节和扫描边界检查。已有 SPIFF 位置、回调重入、超宽 PNM 和预算边界修复均保留回归用例。

| 验证项目 | 已执行结果与范围 |
| --- | --- |
| 生产核心规模 | 4,115 行严格有效手写 MoonBit 核心，统计排除注释、空行、纯结构符号、测试、示例、生成文件和依赖 |
| 跨后端检查 | 云端 Ubuntu 的 Wasm、Wasm-GC、JS、native 各通过同一套 50 项测试，格式、严格检查与接口一致性通过 |
| CharLS 互操作 | 满范围矩阵 282 组双向验证，另有 80 组重启、推送编码和自定义参数等扩展独立解码 |
| 官方 MAXVAL 互操作 | 灰度矩阵 144 组输入解码通过，144 组本库输出经官方程序解码通过 |
| 官方附件 | 12 个 JLS 文件已逐一检查解码，10 个通过，2 个异采样缺口，汇总状态 PARTIAL |
| 真实文件 | 14 类场景通过，包含精度、非满 MAXVAL、中文路径、近无损和失败输出处理 |
| 包发布与消费 | Mooncakes 0.2.1 已发布，从公开注册表重新安装后，16 位整数、MAXVAL=1000 无损和近无损三个消费方测试通过 |

官方附件的 10 个解码通过记录仍属于阶段进展。编码器符合性过程待执行，第 7/8 组异采样待实现。附件中的两幅非默认参数图像存在说明与实际文件不一致、原始 PGM 缺失的来源问题，目前按独立解码重建值比较，后续验收继续核查该资料差异。[附件状态与来源说明](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/ANNEX_E_STATUS.md)

上述记录分别保存本地执行、云端 CI、独立参考和注册表消费结果。审查时可从固定输入、工具版本、样本摘要及命令退出码追溯到相应检查。[验证说明](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/VALIDATION.md) · [云端 CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/46403310966) · [发布记录](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/RELEASE_VERIFICATION.json)

分发核验另增加 13 项独立回归测试，检查缺少许可、删去 BSD 条款、截短 Apache 文本、错误来源版本或 URL、缺少修改告知等情况，也覆盖直接根目录和 GitHub 单一顶层目录的 ZIP。归档中的重复路径、开发目录及非法路径会产生错误。新版检查器已重新核对 0.2.1 实际发布包与公开下载内容。[分发回归与归档验证](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/DISTRIBUTION_VALIDATION.json)

### 5.6 阶段交付与技术难点应对

第一阶段巩固数值域和基础互操作。当前已解除满范围守卫、实现实际 MAXVAL 参数贯穿，并建立官方参考的双向矩阵。后续针对合法边界、扫描参数切换和交织组合继续补齐独立证据，完成条件是参数、码流字段与重建值均可复核。

第二阶段推进分量与扫描结构。增加 Plane、采样因子和扫描分组表达，复用现有预测与熵编码主体，逐项落实异采样行序、上下文复位和重启计数。现有同尺寸 Image 作为便捷入口保留，测试同时覆盖新分量模型及已有调用方式。

第三阶段补齐表状态、变换和标记语法。映射表按条目字节宽度保存，纯表与缩略图像共享显式的表安装状态。点变换分别记录编码域和逆变换输出，宽 DRI/DNL 与 LSE4 按规范位置解析。对缺表、错误续表、非法组合和延迟定义等情况加入有明确预期的测试。

第四阶段完成统一符合性验收。分别执行编码器和解码器过程，核查全部 12 组及专项机制结果，再更新完整标准状态。交付包括库与接口文档、文件工具和示例、测试与语料摘要、可复现的 CI，以及 Mooncakes 包和版本说明。

主要技术难点是不同参考实现的适用范围差异、近无损重建状态一致性及图像模型扩展。现有应对方式是记录每项外部证据的参数范围。旧官方程序对 MAXVAL=1/2 的限制由规范推导的短码字测试补充，低 MAXVAL 近无损采用显式合法阈值进行外部核验。接口扩展按功能逐步接入现有编解码入口，并以跨接口回归和独立解码共同检查。性能评估将记录编码耗时、压缩字节数和内存占用，按具体输入与参数报告测量值。

**6、是否为原创、移植或参考已有开源项目**

项目性质为“CharLS 算法移植、MoonBit 工程适配及基线能力补齐”。移植基础包括样本模型、预设参数、常规与游程上下文、邻域预测和样本重建的选定路径。MoonBit 的类型与错误模型、受限位流、容器处理、行回调、宿主文件接口、测试组织和工程文档在本项目中适配实现。

通用辅助脚本与宿主 I/O 结构沿用了本地 MoonDLT 工程中的通用工程代码，其来源、许可副本和修改告知在授权说明中披露。JPEG-LS 领域实现按 CharLS 与 T.87 组织，核心规模统计单独计算手写 MoonBit 生产代码。

开发使用 AI 辅助检索、移植适配、接口设计、测试和文档整理。算法与格式依据保留到标准条款和上游版本，产出通过类型检查、边界测试与独立互操作验证。项目文档解释上下文状态、位流边界、误差保证及待完成能力，便于参赛者说明和后续维护。[来源与适配范围](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/THIRD_PARTY.md)

**7、参考项目、来源链接与许可证**

核心移植依据为 CharLS 2.4.2，固定提交 `36dd3307e070d8fbc765c3ba890b7e681046fa39`，采用 BSD-3-Clause。MoonJLS 保留上游版权和完整许可，编解码核心及其 BSD 覆盖的新增工作使用同一许可证。[上游源码](https://github.com/team-charls/charls/tree/2.4.2) · [上游许可证](https://github.com/team-charls/charls/blob/2.4.2/LICENSE.md) · [本项目许可证](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/LICENSE)

开发验证另使用 imagecodecs 2026.11.11 所附 CharLS 2.4.5，以及 ITU-T T.87 附件中的 JPEG-LS Reference Software V1.00X。前者用于已有互操作矩阵，后者提供本轮 MAXVAL 和官方附件解码证据。Python、NumPy 和外部参考程序用于构造输入、运行独立工具及比较结果，发布后的编解码核心以 MoonBit 执行。

官方参考软件及图集按附带的符合性测试用途许可使用，原始程序、原文和图集保存在开发工作目录。公开 `fixtures` 为本项目定义的合成样本及验证结果，包含来源、参数和摘要。所涉及版本、依赖、AI 辅助和辅助脚本复用均在第三方说明中列明。[完整授权声明](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/THIRD_PARTY.md)

本次复审另外补齐 MoonDLT 衍生脚本的 Apache-2.0 分发材料。适用文件为 `scripts/count_loc.py`、`scripts/validate.py`、`scripts/moonjls.mjs`，来源固定到公开提交 `62a43f95125f39ed752f205c87a57d213f0d671c`。0.2.1 随包附上完整 Apache-2.0 文本、根 NOTICE、逐文件来源及修改说明。模块元数据为 `BSD-3-Clause AND Apache-2.0`，具体适用范围按文件声明确定。[Apache 许可副本](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/LICENSES/Apache-2.0.txt) · [归属说明](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/NOTICE) · [许可核查与来源链接](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/LICENSING.md)

此前分发材料确实漏附了该许可副本，0.2.1 通过新增修订补齐。许可证文件的逐字节摘要与原文对应，源码与分发 ZIP 使用新增检查器核对许可、归属、修改告知及开发目录排除情况，检查入口加入 CI。Mooncakes 0.2.1 已发布，实际发布包及公开下载安装后的许可材料均通过核验。[本次修复说明](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/LICENSE_REPAIR.md)

**8、GitHub 仓库链接及不少于十个有效提交的核查**

项目公开仓库为 [SUNhuixin-2007/MoonJLS](https://github.com/SUNhuixin-2007/MoonJLS)，默认分支为 main。Mooncakes 模块为 [SHX-ai-nb/moonjls](https://mooncakes.io/docs/SHX-ai-nb/moonjls)，保留账号改名前的命名空间。

本次从完整历史中选取十次非连续的实质工程提交，逐项核对实现、可执行测试、构建配置和分发修复。每项均有实际变更与不同的提交树，相关内容可由文件差异和证据文件定位。具体贡献如下。

| 提交 | 实际贡献 | 修改文件数 |
| --- | --- | --- |
| [9b4d188b](https://github.com/SUNhuixin-2007/MoonJLS/commit/9b4d188b8db1116cf193c0ac01517039d40aeca6) | 实现样本模型、预设参数及 JPEG-LS 零位填充/Golomb 位流基础 | 8 |
| [ecd5016c](https://github.com/SUNhuixin-2007/MoonJLS/commit/ecd5016c06d3e605499f37f5856af85c46b4dee1) | 实现常规/游程编解码、扫描组织、按行接口及整数图像适配 | 38 |
| [7a382b10](https://github.com/SUNhuixin-2007/MoonJLS/commit/7a382b1055276c5c04af2dd70c5e9de929ba7992) | 加入可执行的 CharLS 双向互操作与真实文件验证，以及固定黄金语料 | 11 |
| [c7a735a8](https://github.com/SUNhuixin-2007/MoonJLS/commit/c7a735a864b49629b0f923bcd7ed326818ce41f3) | 修复尺寸溢出、预算贯穿和超宽 PNM 边界，并补充回归测试 | 20 |
| [beebbecf](https://github.com/SUNhuixin-2007/MoonJLS/commit/beebbecf5225d8580be6b3e88e4b8513bf623f09) | 将模块从本地命名空间迁移到实际发布命名空间，并同步三个消费者导入 | 15 |
| [7fff375e](https://github.com/SUNhuixin-2007/MoonJLS/commit/7fff375e3f5cb931fc3d5af03ec06d036069e7b8) | 针对真实云端构建失败固定编译器和标准库版本，并增加版本输出 | 2 |
| [830c598e](https://github.com/SUNhuixin-2007/MoonJLS/commit/830c598e0bb043a5112f26a798b6b1e418af2342) | 修复扫描后 SPIFF/EOD 被接受的问题，并加入失败复现和正例 | 2 |
| [ae9d7f76](https://github.com/SUNhuixin-2007/MoonJLS/commit/ae9d7f76259fe72239cd961833020490c6451a36) | 拒绝行输出回调重入导致的状态修改，并加入独立回归 | 2 |
| [85830daa](https://github.com/SUNhuixin-2007/MoonJLS/commit/85830daab25208d9c55664a5a8b02d4b7e335012) | 解除 MAXVAL 满范围守卫，补充参数边界、官方参考互操作和文件用例 | 36 |
| [19510b54](https://github.com/SUNhuixin-2007/MoonJLS/commit/19510b54d443ef7b61c0cf0d4fc0aca2d8cf3d21) | 补齐 Apache-2.0 分发材料、来源与改动声明，并实现可执行分发检查及 CI 入口 | 17 |

两项边界修复各自保留了修改前失败、修改后通过的回归过程。本轮 MAXVAL 功能与独立证据也已作为实质功能变更提交。仅更新申报书或发布状态的提交另列，未纳入本组选取的十次样本。完整 SHA、文件清单、作者日期和实际贡献可由公开历史继续追溯。[提交历史](https://github.com/SUNhuixin-2007/MoonJLS/commits/main/) · [核查说明](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/COMMIT_AUDIT.md) · [机器可读核查](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/COMMIT_AUDIT.json)
