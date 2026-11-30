# MoonJLS 项目申报书

[扩充完整版](docs/PROPOSAL_DETAILED.md) · [Apache-2.0 分发修复](docs/LICENSE_REPAIR.md)

申请人：孙卉欣；GitHub：SUNhuixin-2007；Mooncakes：SHX-ai-nb/moonjls（GitHub 改名前的同一账号命名空间）；版本：v0.2.1；申报赛事：2026 MoonBit 十一月黑客松。

**1、项目名称**

MoonJLS——面向 MoonBit/Wasm 的 JPEG-LS 无损与近无损图像编解码库。

**2、项目简介**

面向科研与工业整数图像（2 至 16 位无符号样本），以纯 MoonBit 直接读写 JPEG-LS（SOF55）码流：`NEAR=0` 时逐样本精确恢复原始值，`NEAR>0` 时每个样本的绝对误差不超过 NEAR。项目最终目标为 **ITU-T T.87 / ISO/IEC 14495-1 完整 JPEG-LS 基线编解码符合性**，以标准第 8 章的编解码一致性、Annex E 全部 12 组符合性码流、基线机制专项矩阵三部分分别验收、互不替代。T.87 规定 `1≤MAXVAL<2^P`，满范围 `2^P−1` 只是该区间的一个端点；v0.1.x 为缩短首轮互操作校准路径把验证限定在该端点，属验证顺序安排，既非标准要求也非交付边界，v0.2.0 已解除：按实际 MAXVAL 推导 RANGE、bpp、qbpp、LIMIT 与默认阈值，保留真实 MAXVAL。核心不依赖 C++、Python 或 FFI。

**3、项目方向，通用性说明**

属于标准图像编解码基础库，是成熟开源算法的跨平台移植。统一图像模型、错误分类与资源预算接口，供浏览器 Wasm、JS 文件工具与原生 MoonBit 程序复用；文件系统与采集设备 I/O 由宿主适配，不绑定某种设备或业务表结构。DCT JPEG、JPEG XL、JPEG 2000 属不同编码标准，DICOM 文档解析也不能替代 JPEG-LS 像素编解码，本项目不重做通用图像格式集合或 DICOM 文档系统。迁移价值在于消除 MoonBit/Wasm 项目的跨语言构建依赖，并保留整数样本语义；不要求成熟 C++ 用户整体迁移。[生态对照](https://github.com/SUNhuixin-2007/MoonJLS/blob/a2e461c3135ff57db58ebfcaabbe1dcc2e9b20d2/docs/DIFFERENTIATION.md) 列出已核查的相近项目职责与检索边界，不宣称生态中绝对不存在同类项目。

**4、至少 3 个完整的预期使用场景**

- **场景一，浏览器离线科研图像分析。** 研究人员导入其他工具产生的受支持 12/16 位灰度 JPEG-LS；宿主先检查尺寸、位深与资源预算，在 Wasm 中解码为整数数组交给分析程序，并由应用导出 PGM。验收逐样本对照外部解码结果；显示用 8 位预览由应用从原始样本另行生成，不计作无损证据；浏览器界面由使用该库的应用提供。
- **场景二，工业采集按行归档。** 采集宿主逐行送入 10 位灰度数据（例如样本上限 MAXVAL=1000 的校准图），RowEncoder 维持相邻重建行与预测上下文，压缩字节交宿主写入临时文件，`finish` 成功后提交归档为 `.jls`；默认 NEAR=0，仅在业务允许明确整数误差时配置。验收要求码流保留 `LSE1.MAXVAL=1000`，由官方参考程序独立解码后与原始样本逐样本比对；采集驱动、文件事务与硬件连接由宿主负责，不把合成图验证写成已完成设备集成。
- **场景三，跨语言原始图像批量转换。** 工程师将 C++/Python 工具产生的 JLS 交给本项目文件工具，完成结构检查与完整解码，输出保留样本精度的 PGM/PPM/PAM；也可反向将受支持 PNM/PAM 编码为 JLS 再交外部工具核对。验收覆盖 8/12/16 位、Alpha、近无损与超宽图像，以及截断、参数越界、预算超限的失败路径：失败退出、不覆盖已有文件、清理本次产生的部分文件。`inspect` 只做结构检查，不替代 `decode` 的熵数据验证。

**5、拟实现的核心功能**

**（1）完整基线功能（拟实现并逐项验收）**

- **编解码核心**：中值预测、梯度上下文与偏差修正、regular/run 两种模式、受限 Golomb 编解码；实际 MAXVAL 与 NEAR；自定义 T1/T2/T3 与 RESET（LSE1）。
- **码流与标记**：SOI、SOF55、LSE1–LSE4、SOS、DRI、DNL、EOI 及合法出现次序；映射表与续表（LSE2/LSE3）；table-only 与 abbreviated 格式；point transform。
- **分量与扫描**：含尺寸与 Hi/Vi 的分量 Plane、同尺寸与异采样、none/line/sample 三种交织、多扫描分组。
- **控制与接口**：按 MCU 计数的重启；16/24/32 位 DRI/DNL 字段；按行推送与整帧接口；PNM/PAM 交换；资源预算与错误分类；核心不含 C++ 或 FFI 依赖。

**（2）已交付的编码能力与当前发布**

上述编解码核心、LSE1/LSE4、同尺寸分量多扫描与交织、16 位 DRI/RST、按行接口、PNM/PAM、预算与错误保护已实现。生产核心 5,793 行 MoonBit（严格有效代码 4,115 行，口径见 [验证方法](https://github.com/SUNhuixin-2007/MoonJLS/blob/a2e461c3135ff57db58ebfcaabbe1dcc2e9b20d2/docs/VALIDATION.md)）。云端 CI 对 Wasm、Wasm-GC、JS、native 四个目标各 50 项测试通过（[run 45801454784](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/45801454784)），另有 CharLS 双向 282 组、扩展 80 组、官方参考 144 组、14 类真实文件场景；当前 Mooncakes 发布为 `SHX-ai-nb/moonjls@0.2.1`，补齐 Apache-2.0 分发材料；既有编码能力自 0.2.0 起提供。

**（3）待补齐**

异采样分量、映射表/续表与缩略格式、point transform、DNL、24/32 位 DRI/DNL 及部分合法标记次序。按 [基线范围与验收矩阵](https://github.com/SUNhuixin-2007/MoonJLS/blob/a2e461c3135ff57db58ebfcaabbe1dcc2e9b20d2/docs/BASELINE_PLAN.md) 分阶段实现，逐项验收通过后才更新状态。

**（4）非满范围 MAXVAL 的输入与输出案例**

17×9 灰度、`P=10`、`MAXVAL=1000`，共 153 个样本。输入前 17 个样本：`0,370,754,87,307,925,172,690,349,319,815,324,848,321,809,246,570`。本库输出 JLS 的 SHA-256 为 `125ea385…209c95`（332 字节，码流内 `SOF55.P=10`、`LSE1.MAXVAL=1000`）；官方参考程序解码该码流，重建 PGM 与输入文件 SHA-256 同为 `7b275d0d…`，153 个样本逐一相等。`NEAR=3` 时实测最大绝对误差 3，且与独立参考重建值逐样本一致。官方参考双向矩阵 144 组（90 组非满范围、54 组满范围对照）全部通过；自身往返不计入外部证据。文件与摘要见 [输入输出证据](https://github.com/SUNhuixin-2007/MoonJLS/blob/a2e461c3135ff57db58ebfcaabbe1dcc2e9b20d2/docs/MAXVAL_EVIDENCE.md)。

**（5）验收判据与当前差距**

判据为标准第 8 章编解码一致性、Annex E 12/12、专项机制矩阵三部分均有可复核记录，不以“能解码自制样本”或“与某一 CharLS 版本互通”替代全部符合性。当前 Annex E 解码 10/12，第 7、8 组（`T8SSE0/3`）因异采样尚未支持而明确拒绝并清理输出；编码器第 8.2 节符合性测试未运行。SPIFF 封装、CharLS HP1–HP3 扩展、ISO/IEC 14495-2（Part 2）单列，不计入基线验收。

**6、是否为原创项目、移植项目或参考已有开源项目**

移植项目。JPEG-LS 编解码核心移植自 CharLS，算法并非原创；MoonBit 侧的位流与标记处理、类型与错误模型、按行接口、文件宿主、资源预算、跨后端测试与基线机制补齐为本次工作。已完成的移植范围与最终标准目标分别记录，不以前者替代后者。来源、通用脚本复用与 AI 辅助见 [移植说明](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/THIRD_PARTY.md)。

**7、参考项目名称、来源链接和许可证**

参考项目：**CharLS 2.4.2**。来源：[https://github.com/team-charls/charls/tree/2.4.2](https://github.com/team-charls/charls/tree/2.4.2)，固定提交 `36dd3307e070d8fbc765c3ba890b7e681046fa39`。许可证：**BSD-3-Clause**，[许可证原文](https://github.com/team-charls/charls/blob/2.4.2/LICENSE.md)；本工程保留上游版权声明与许可，编解码核心及其 BSD 覆盖的新增工作采用同一许可证。移植 regular/run 编解码、预测与样本重建路径，并适配位流、标记与扩展。另：开发期互操作使用 imagecodecs 2026.11.11 / CharLS 2.4.5；符合性测试使用 [ITU T.87 附件参考程序](https://www.itu.int/rec/T-REC-T.87-199806-I/en)，仅用于测试，原始软件与官方图集不并入 BSD 分发。

**8、GitHub 仓库链接（不少于 10 个有效 commits）**

仓库：[https://github.com/SUNhuixin-2007/MoonJLS](https://github.com/SUNhuixin-2007/MoonJLS)，公开，默认分支 main。公开历史保留完整提交；已选取并逐条核查 **10 次非连续**实质工程提交，每次均有实际文件变更、提交树互不相同，无空提交、无重复提交树；SPIFF 位置校验与行回调重入两项修复各自附带复现与回归测试，未把同一修改拆分凑数；仅更新申报书或发布状态的提交未纳入这组样本。逐条 SHA、改动文件数与贡献见 [提交核查表](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/COMMIT_AUDIT.md)，提交历史见 [commits/main](https://github.com/SUNhuixin-2007/MoonJLS/commits/main/)。

许可补充（2026-11-30）：MoonJLS 编解码核心及 CharLS 移植适用 BSD-3-Clause。`scripts/count_loc.py`、`scripts/validate.py`、`scripts/moonjls.mjs` 含 MoonDLT 来源材料，按 Apache-2.0 分发。0.2.1 补齐 [许可全文](LICENSES/Apache-2.0.txt)、[NOTICE](NOTICE)、文件级来源与修改告知，固定来源和实际包检查见 [许可范围](docs/LICENSING.md)。模块元数据为 `BSD-3-Clause AND Apache-2.0`。
