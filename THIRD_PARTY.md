# 来源、移植与授权

## 原创归档扩展与实际生态依赖

本轮主要交付为 archive/ 的多帧索引、瓦片区域访问、NoData 有效性掩码及分块 CRC32。这些格式和调度代码为本项目新增，采用 BSD-3-Clause。它们不实现 JPEG-LS 熵编码，生产集成通过真实注册表依赖复用 [ZSY2221/moon_jpegls](https://github.com/ZSY2221/moon_jpegls) 固定版本 0.10.1、对应源码 dfdfaa9e05ecef1a77bdb8e80ac04f0880c97b25。固定版本用于可复现，并非声称它是当前最新版。

上游版权为 Copyright (c) 2026 ZSY2221，采用 BSD-3-Clause，完整许可逐字节保存在 [LICENSES/moon_jpegls-BSD-3-Clause.txt](LICENSES/moon_jpegls-BSD-3-Clause.txt)。集成声明和桥接源码位于 integrations/zsy_archive，scripts/test_archive_upstream.py 安装实际依赖、核对发布包 SHA 及已安装生产文件，再将本地 archive 源码原样组成消费者执行。上游源码不复制进本项目生产包，不计入独立代码量，也没有为集成修改或修补它的 codec。

本地准备的 C.5 部分默认阈值补丁是额外贡献，归档应用不需要该补丁；独立净贡献以真实复用之上的归档行为、源代码与同输入 I/O/像素证据说明，不以该单点修复证明整个 codec 应独立立项。[复用验证](docs/ARCHIVE_UPSTREAM_VALIDATION.json)

根目录既有 CharLS 移植核心作为兼容和标准参考保留，其来源和历史目标如下；不把这些已有重合职责冒充新的归档净贡献。官方参考程序、第三方依赖、生成的消费者、缓存、工具链与测试素材始终保留在忽略的 work 目录。

## 0.6.0 数据与演示

范围规划、时序统计和压缩块复制在本库实现。HTTP 宿主使用 Node.js 内置 fetch，本地测试服务使用 Python 标准库。离线演示只嵌入自行生成的合成观测和验证数字。

公开预览图署名为 Courtesy of NASA/SDO and the AIA, EVE, and HMI science teams. [使用说明](https://sdo.gsfc.nasa.gov/data/rules.php)和[输入摘要](docs/PUBLIC_QUERIES.json)供复核。原图及逐像素衍生文件均不进入仓库和分发包。人为设置的缺测掩码只用于测试程序。

## CharLS 的范围移植

本工程不是“全部原创算法”，也不是 libcharls 包装器。JPEG-LS 编码核心基于 [CharLS](https://github.com/team-charls/charls) **2.4.2** 的公开实现进行范围移植，固定上游提交为 `36dd3307e070d8fbc765c3ba890b7e681046fa39`。

CharLS 采用 BSD-3-Clause。原始版权与完整许可保存在 [docs/CHARLS-LICENSE.md](docs/CHARLS-LICENSE.md)，项目根 [LICENSE](LICENSE) 保留上游版权，并为 MoonJLS 核心与其 BSD 覆盖的新增工作使用相同许可。MoonDLT 衍生脚本按下节的 Apache-2.0 分发。各移植文件头应标注 CharLS 来源与 SPDX；不能删除上游版权或宣称得到其作者背书。

| 上游职责 | MoonBit 适配范围 |
| --- | --- |
| `default_traits.h` / 样本模型 | 精度、MAXVAL、NEAR、RANGE、误差量化与重建约束 |
| `jpegls_preset_coding_parameters.h` | 默认 T1/T2/T3、RESET 与显式参数验证 |
| regular-mode context | A/B/C/N 统计、Golomb 参数和预测偏差演化 |
| run-mode context | N/Nn/A 统计、run interruption 映射与更新 |
| `scan.h` / codec | 邻域预测、regular/run 切换、分量交织及样本重建的选定路径 |
| `jpeg_stream_writer.cpp` / `validate_spiff_header.cpp` | SPIFF v2 header、色彩空间/分量/分辨率校验与写出 |
| `color_transform.h` | 可逆整数域 HP1/HP2/HP3 变换公式 |

MoonBit 的数据类型、错误模型、受限位流、容器解析与写出、图像操作、JSON/PNM 交换、宿主适配、测试和文档属于本次工程工作。此表说明的是算法和设计来源，具体有效范围仍以 `docs/COMPATIBILITY.md`、源文件和测试为准；没有将 CharLS 所有代码和平台功能全量移植。

原仓库克隆在忽略目录 `work/charls`，不作为本项目源代码分发，不计入核心行数。若后续引入更多上游文件或改变移植范围，应更新本表和相应文件版权。

## MoonDLT 衍生脚本（Apache-2.0）

复用来源为 MoonDLT 公开提交 `62a43f95125f39ed752f205c87a57d213f0d671c`。原来源仓库 `HYF-ai2006/MoonDLT` 目前由 GitHub 解析为 [Bzdsrw-05/MoonDLT](https://github.com/Bzdsrw-05/MoonDLT)。三份分发脚本的具体范围如下。

| 本库文件 | 上游文件 | 修改说明 |
| --- | --- | --- |
| scripts/count_loc.py | scripts/count_loc.py | 保留可执行代码，新增来源与许可头 |
| scripts/validate.py | scripts/validate.py | 适配目标、检查命令、来源指纹和 MoonJLS 验证记录 |
| scripts/moonjls.mjs | scripts/moondlt.mjs | 适配参数、MoonBit 调用及 JPEG-LS 输出处理 |

上述材料适用 **Apache-2.0**。分发附上 [原许可全文](LICENSES/Apache-2.0.txt)、[归属与修改告知](NOTICE) 及每份脚本文件头。[许可范围与固定源码链接](docs/LICENSING.md) 给出原文摘要和核查方法。上游固定快照未提供独立 NOTICE，现有 NOTICE 由本项目编制以记录归属。2026-11-30 的 0.2.1 修订补齐了此前漏附的许可材料。

## 标准与验证依赖

- [ITU-T T.87](https://www.itu.int/rec/T-REC-T.87/en)，对应 ISO/IEC 14495-1:1999：用于核对 JPEG-LS baseline 的标记、预测和编码语义。仅引用链接，不把标准全文作为项目自有文档分发。
- T.87 官方附件 JPEG-LS Reference Software V1.00X（1999-03-04）：仅用于本项目的标准符合性测试，包含 HP/ISO/IEC/ITU 的测试用途许可，**不是 BSD 产品代码**。原始软件、许可、PDF 和官方图集保存在忽略的 `work/standards`，不随本库分发。`scripts/t87_interop.py` 记录官方来源及逐个 EXE 的摘要；公开 `fixtures/t87-maxval` 是本项目自建合成输入产生的验证向量。参考程序 MAXVAL=1/2 及低 MAXVAL 近无损隐式默认值的限制在 [MAXVAL_EVIDENCE.md](docs/MAXVAL_EVIDENCE.md) 单列。
- [imagecodecs](https://github.com/cgohlke/imagecodecs) **2026.11.11**：BSD-3-Clause，独立验证依赖；其 JPEG-LS 模块调用所附 CharLS。实际 CharLS 和 NumPy 版本由运行记录获取，不从版本名称猜测。
- NumPy：BSD-3-Clause，用于在独立验证脚本中构造和比较整数图像。
- MoonBit 标准库：Apache-2.0，以工具链随附版本及 `moon.pkg` 实际导入为准。
- MoonDLT 衍生脚本：Apache-2.0，适用文件、修改告知与分发副本见上节；辅助脚本单列于规模统计。

Python 与原生 CharLS 仅用于开发验证，不是编译后 MoonBit 核心的运行时依赖。安装内容位于忽略的 `work/pydeps`，不与核心源代码混计。

## 测试数据与 AI

`fixtures/` 使用本项目公开定义的合成样本：常量、渐变、棋盘、重复游程和确定性伪随机值。由独立 CharLS 或官方 T.87 参考程序编码生成码流，记录原样本、重建值及摘要；没有将官方符合性图集、患者数据、企业图像或外部真实日志并入公开向量。

AI 参与了检索、移植适配、接口、测试和文档。标准与上游实现才是算法依据；AI 输出仍须通过类型检查、标准字段核对和独立互操作。维护者应能够解释状态更新、位流边界、误差保证与不支持项，不把 AI 生成本身当作正确性证据。

原始图像交换格式依据 [Netpbm PNM](https://netpbm.sourceforge.net/doc/pnm.html) 与 [PAM](https://netpbm.sourceforge.net/doc/pam.html)。开发期间曾用本机 FFmpeg 对非满范围 MAXVAL 做探索性解码，结果未计入通过向量；项目没有复制其源码或分发 FFmpeg。
