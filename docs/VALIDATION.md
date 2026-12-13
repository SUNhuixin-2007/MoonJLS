# 验证方法与证据

本页说明当前本地扩展的检查入口。实际结果、执行时间、工具版本、日志和内容指纹见 [LOCAL_VALIDATION.json](LOCAL_VALIDATION.json)。代码通过测试与生态差异、注册表发布、比赛审核是不同结论，不能互相替代。

## 一键复验

```sh
python scripts/validate.py
```

脚本执行格式、全目标严格静态检查、Wasm/Wasm-GC/JS 测试、示例、接口生成、有效代码统计、分发许可及其回归、独立互操作和文件工具验证。若本机缺少 Windows MSVC 编译器与 SDK，native 记录为 NOT_RUN，不将静态检查当作原生运行通过。原有云端 native 记录属于当时源码，新增实现的远程状态另见 [SUBMISSION_STATUS.md](SUBMISSION_STATUS.md)。

报告开头写入 RUNNING，结束检查源码指纹未变。每个产生验证报告的步骤必须成功退出，并在本次执行期间写入与验证模式相符的成功报告。输出缺失、未更新、无法解析或模式不符均按失败处理。只回放黄金输入时，MAXVAL、参数和部分默认值的报告写到 `work/validation/`，历史现场结果不进入本次汇总。缺少官方图集时 Annex E 会标为未运行。请保留 Python 断言，勿使用 `-O`。源码规模排除测试、示例、依赖、生成接口和构建输出，并同时公开物理行、非空非注释行和严格有效行。

## 0.7.0 专项回归

```sh
python scripts/test_archive_inputs.py
python scripts/test_archive_verification.py
python scripts/test_archive_preparation.py
python scripts/test_validation_evidence.py
```

前两项调用实际文件工具和 JPEG-LS 适配器。后两项可离线执行，分别检查依赖缓存、源码和构建清单，以及每次验证的报告来源和结果。四项均已加入一键复验和 CI 工作流文件。CI 另执行 `python scripts/test_archive_dense.py`，检查 8,320 个非空瓦片，单独运行会在 `work/validation/archive-dense.json` 保存结果。各项输入和验收条件见[三轮复测记录](ARCHIVE_REVIEW_LOCAL.md)。

## 0.5.0 逐块统计与应用实测

一键检查会生成[离线演示](../examples/archive/preview.py)，核查合成帧的 12 次查询。为避免常规测试强制下载观测图或受机器负载影响，另外提供两项独立实验。[公开图像对照](PUBLIC_DATA.md)固定输入与解码像素摘要，[磁盘与进程内存基准](ARCHIVE_BENCHMARK.md)保存 20 次独立进程的逐项数据。两项均有独立验证路径，性能结果不作为 CI 速度阈值。

## 归档扩展与实际生态复用

归档层和原编解码器的证据分列。`archive/` 单元测试覆盖独立字节黄金、CRC、掩码、UInt64 范围、重入与失败状态、全部截断前缀以及资源预算；其中可控测试 codec 只用于隔离归档逻辑，不能替代实际 JPEG-LS 互操作。

`python scripts/test_archive_upstream.py` 在隔离消费者中安装真实 `ZSY2221/moon_jpegls@0.10.1`，检查注册表 ZIP 摘要、9 个生产源文件以及 `moon.mod` 和 `core/moon.pkg`，并逐字节复制本项目归档生产源码和包清单。构建前检查参与编译的目录，发现额外源码时保留原件并报错。下载缓存仅在摘要通过后替换。五组实际依赖场景覆盖科研帧栈、RGB 近无损/NoData、局部范围访问、二通道和四通道；十个真实瓦片交根目录参考解码器及可用的官方程序核对重建。另有十五项损坏隔离/预算测试，以及逻辑长度超过 4 GiB 的有效虚拟 Source。虚拟 Source 重复使用真实 JLS，不写入或分配 4 GiB，不是物理文件测速。

本地源码与未修改的真实依赖组合后，纯 MoonBit 测试另在 Wasm-GC、JS 各运行 8 项，覆盖二/四通道、非满范围 MAXVAL、NEAR、NoData、跨块 ROI、区间合并、时序、子档和分批校验。上游原始清单不支持经典 wasm，报告记录 `NOT_SUPPORTED_BY_DEPENDENCY`；该目标的归档核心测试通过不代表实际适配器支持它。本地未运行 Windows native，Linux native 的结果以对应提交的 CI 为准。准备脚本显式增量构建隔离标准库的 JS/Wasm-GC bundle，避免已有缓存掩盖干净环境错误。

同一源帧的单幅 JLS 作为 codec 对照。报告保留 `open_stats` 和 `query_stats`，首次查询字节必须相加；打开读取整个索引，之后同一 Reader 查询可摊销该成本。单幅 JLS 不含多帧归档、NoData 掩码与索引，不能拿其单帧大小和多帧归档总量宣称压缩率胜出。

`python scripts/test_archive_file_cli.py` 使用真实原始输入文件完成 pack、inspect、crop、batch、summarize、verify，以及不覆盖旧输出、掩码非法和失败清理。`inspect` 不验证全部块载荷或 JPEG-LS 熵；`verify` 才遍历所有非缺失块。主机 I/O 由 Node 提供，归档、掩码、CRC 和 JPEG-LS 逻辑仍在 MoonBit。

净贡献统计运行 `python scripts/archive_scope.py`，将归档核心、上游适配、MoonBit 宿主桥与保留编解码器分开。上游最新公开职责核查独立记录，不将固定 0.10.1 的测试结果推定为最新版缺少某项功能。

## 兼容编解码器正确性证据

| 验证层 | 当前证据与含义 |
| --- | --- |
| MoonBit 核心与边界 | 三个本地运行后端使用同一套测试；各后端实际数量从最新总报告读取，不合并重复计数 |
| 第 8 章与 Annex E | [T87_BASELINE_CONFORMANCE.json](T87_BASELINE_CONFORMANCE.json)：全部 12 组分别执行编码器 §8.2 和解码器 §8.3；近无损比较官方参考重建全部样本 |
| 映射、Pt 与宽字段 | [T87_SYNTAX_VALIDATION.json](T87_SYNTAX_VALIDATION.json)：标准 H.12 完整样例、Pt=0…15、多精度输出、续表/缩略、DNL/DRI/LSE4 等独立或明确派生黄金 |
| 附加参数与分量 | [T87_PARAMETER_VALIDATION.json](T87_PARAMETER_VALIDATION.json)：79 组官方现场双向，另 6 组二分量 sample 输出独立解码；包含 81,920 样本大 RESET 缺陷修复前后证据 |
| 部分默认参数 | [T87_PARTIAL_DEFAULTS_VALIDATION.json](T87_PARTIAL_DEFAULTS_VALIDATION.json)：12 组 T2/T3 零值依实际前序阈值求默认，独立入向与输出现场解码 |
| 实际 MAXVAL | [T87_MAXVAL_VALIDATION.json](T87_MAXVAL_VALIDATION.json)：既有 144 组官方灰度双向，非满范围和满范围对照分列 |
| CharLS 互操作 | imagecodecs/CharLS 的 282 组双向及 80 组扩展，覆盖其实际可处理的满范围组合，不挪作任意 MAXVAL 或全部标准证据 |
| 真实文件 | 原 PNM/PAM 文件工具 14 类场景，以及 [BASELINE_FILE_VALIDATION.json](BASELINE_FILE_VALIDATION.json) 的 7 类分量 JSON 文件场景 |
| 许可与分发 | `check_distribution.py` 和 `test_distribution.py` 核对完整 BSD/Apache 文本、来源、修改告知、归档路径和失败情况 |

非默认 RESET 和两分量交织的旧 CharLS 包装限制，已通过另一份官方参考参数矩阵补充相应独立证据；仍准确保留每个参考程序自身范围。二分量 sample 的官方编码输入载体不支持，六组只计输出方向。四分量 sample 使用旧官方私有 P7 载体，它不是 PAM，适配器严格核对全部分量和栅格长度。

Annex E 第 9/10 组原图为实际存在的 TEST8BS2.PGM，旧“原图缺失”说明已纠正，详见 [ANNEX_E_STATUS.md](ANNEX_E_STATUS.md)。旧 [T87_ANNEX_E_VALIDATION.json](T87_ANNEX_E_VALIDATION.json) 是阶段历史，当前完整结果以新报告为准。

## 复现独立测试

```sh
python scripts/interop.py
python scripts/t87_interop.py --golden-only
python scripts/t87_syntax_vectors.py --check
python scripts/t87_parameter_matrix.py --golden-only
python scripts/t87_partial_defaults.py --golden-only
python scripts/test_file_cli.py
python scripts/test_baseline_cli.py
python scripts/test_archive_upstream.py
python scripts/test_archive_file_cli.py
```

Linux CI 无需分发官方原始图集或 EXE：它重放项目自建的独立黄金，不能写成现场运行了 Windows 参考程序。需要现场双向时，在 ignored work/standards 准备有测试用途授权且摘要固定的参考程序，运行不带 --golden-only 的参数脚本；准备完整官方图集后执行 `python scripts/t87_conformance.py`。官方原图和程序不随产品分发。

## 结果边界

最小图集、参数矩阵和机制专项都不是全参数穷举，也不构成机构认证。映射/Pt 使用的旧官方解码器明确不支持相应头与变换；剥除后核对码域只证明码域，输出变换另以规范预期检查。库的结构 inspect 不解码熵，成功必须明确标记 entropy_validated=false。

原 Image/行接口与 PNM/PAM 的表示限制不作为通用基线的格式限制。通用入口保留异采样 Plane、任意 Wt 字节及超原始精度的逆 Pt 数值，文件 JSON 工具物化整图，不承诺压缩域随机访问或流式输入时立即输出首行。资源预算、表状态事务、合法/非法标记次序、全部截断前缀和 255 分量边界均有对应回归。
