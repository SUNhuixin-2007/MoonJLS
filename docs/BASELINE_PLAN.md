# JPEG-LS 基线实现与验收矩阵

本页说明根目录保留的编解码兼容/参考子系统。新增归档主流程复用现有生态 codec，其独立职责与证据见 [DIFFERENTIATION.md](DIFFERENTIATION.md)，不以本页重合能力证明归档的新颖性。

本项目以 **ITU-T T.87 / ISO/IEC 14495-1 完整 JPEG-LS 基线编解码能力**为交付目标。当前本地源码已增加通用分量模型、映射表、点变换、缩略格式、延迟高度和扩展宽字段，并通过统一的 `encode_baseline` / `decode_baseline` 入口联测。本地集成不等同于 Mooncakes 已发布版本，公开发布状态以 [SUBMISSION_STATUS.md](SUBMISSION_STATUS.md) 和对应注册表记录为准。

当前已取得 [第 8 章与 Annex E 记录](T87_BASELINE_CONFORMANCE.json)：编码器 §8.2 为 12/12、解码器 §8.3 为 12/12；[机制专项记录](T87_SYNTAX_VALIDATION.json) 另列映射、Pt、尺寸和标记等验证。每份报告记录执行时间、源码指纹、工具和输入摘要。后续源码修改后必须重新运行相应检查；旧报告不能证明不同指纹的源码已经通过。最终完成判定还要核对统一回归、目标后端、公开接口与实际交付版本，不能只依赖最小图集。

## 数值域与标准边界

依据 [ITU 官方 T.87（1998）](https://www.itu.int/rec/T-REC-T.87-199806-I/en)：

- 帧精度 `2 ≤ P ≤ 16`；扫描实际上限 `1 ≤ MAXVAL < 2^P`。MAXVAL=0 是配置中的默认选择值，解析、编码和重建使用解析后的实际值。
- `0 ≤ NEAR ≤ min(255, floor(MAXVAL/2))`，自定义阈值与 RESET 按合法范围校验；`3 ≤ RESET ≤ max(255, MAXVAL)`。
- `RANGE = floor((MAXVAL + 2·NEAR)/(2·NEAR + 1)) + 1`，`qbpp = ceil(log2(RANGE))`，`bpp = max(2, ceil(log2(MAXVAL + 1)))`，`LIMIT = 2·(bpp + max(8,bpp))`。这些值按实际 MAXVAL 推导，不能直接用 SOF 精度替代。
- v0.1.x 的 `MAXVAL=2^P−1` 是首版工程限制，已自 v0.2.0 解除；它既非标准要求，也非最终交付边界。MAXVAL=1000 的输入、JLS 输出、独立重建和摘要见 [MAXVAL_EVIDENCE.md](MAXVAL_EVIDENCE.md)。
- 映射表、续表、table-only/abbreviated、point transform、异采样、DNL 和 LSE4 均在本次基线范围内，不归为 Part 2 排除。
- SPIFF 为可选封装，CharLS `mrfx` HP1/HP2/HP3 为附加兼容扩展；二者单独验证。Part 2、完整 DICOM、浮点/有符号原始样本、受损码流修复和第三方机构认证不在本次交付范围内。

资源预算限制一次部署可处理的图像大小、输出和元数据占用，不改变格式语义。字段先按规范的无符号宽度解析，再检查受检索引与调用方预算；超预算输入返回 `Limit`，不把整数溢出或缺失实现解释为标准限制。

## 实现、证据与剩余验收

| 基线事项 | 当前本地实现与接口 | 验证入口及完成判据 |
| --- | --- | --- |
| 预测、regular/run 与实际 MAXVAL | 预测、梯度上下文、偏差修正、误差量化/映射、受限 Golomb 和样本重建；按实际 MAXVAL 推导状态 | 既有 CharLS 矩阵、官方 MAXVAL 输入及现场双向检查；无损精确一致与近无损参考重建一致性分别验收 |
| preset 与扫描状态 | 每扫描保存解析后的 MAXVAL/阈值/RESET；扫描和重启初始化上下文，编码参数变化才输出定义 | 参数覆盖、扫描间变更及重置测试；补充参数矩阵保留真实独立结果，参考工具不支持的组合单列 |
| 分量、交织及异采样 | `BaselineFrame` 表达 1–255 分量及 Hi/Vi，`Plane` 表达实际尺寸；扫描 1–4 分量；sample 限同尺寸，line 按 Vi 行组及底部补齐调度 | 官方异采样 E.7/E.8 已纳入两方向符合性；分量预算、混合扫描组和重启边界另测；旧 `Image` 不是通用模型的格式边界 |
| 映射表与续表 | LSE2/LSE3、TID/Wt、分段与覆盖校验；每个 SOS 固定其表快照，映射保留 Wt 字节 | 标准 H.12 完整独立样例、跨段大表、任意条目宽度、覆盖前后输出、缺表/错误续表及预算反例 |
| table-only / abbreviated | `encode_mapping_tables`、有状态 `BaselineDecoder.install`；安装纯表后解码依赖外部表的图像；失败不提交表状态 | 安装、缩略图像、解析与熵失败回滚；纯表流不冒充图像；缩略编码初始外部表由 `options.tables` 明确提供 |
| point transform | Pt=0…15；非零 Pt 禁止映射表；默认 MAXVAL 由 SOF.P 决定，输出不静默截回 P 位 | 编码域黄金熵、规范派生头与逆变换输出；低/高 Pt、近无损和跨精度边界；分开记录编码域 NEAR 与输出误差 |
| 标记、尺寸与 DNL | SOI/SOF55/LSE/SOS/EOI、APP/COM；LSE4 前后位置、零高度及首扫描后定义；拒绝非法重定义、缺分量、重复分量和尾随图像数据 | 独立派生语法及容器正反例；宽度在首 SOS 前确定，高度在规范时点确定；结构和熵检查分开记录 |
| DRI/RST 与宽字段 | UInt64 保存 16/24/32 位 DRI；DNL 同样读取宽字段；按 MCU 分段，RST0…RST7 循环并重置状态 | 交织、Vi、补齐、极大间隔、填充、错误序号、缺失/多余重启专项；不提供损坏恢复 |
| 最小标准符合性 | 第 8 章两个过程，规范表 E.2 全 12 组 | [报告](T87_BASELINE_CONFORMANCE.json) 当前两方向各 12/12；重新运行后源码指纹一致，才能用于最终源码 |
| 接口与工程交付 | 通用 API、JSON 桥、多平面文件工具和兼容转换；旧按行接口继续服务其公开模型 | [接口说明](BASELINE_API.md)、示例、目标后端、分发检查及交付版本一致；新能力不套用旧版本 CI/安装结果 |

## 复现与最终完成门槛

Windows 现场验证需要按官方许可私下准备 `work/standards/jlsrefV100` 与 `work/standards/jlsimgV100`，保留原始 ZIP 供摘要核验。参考程序和官方图集不随项目分发。

```sh
python scripts/t87_conformance.py
python scripts/t87_syntax_vectors.py --check --require-reference
python scripts/t87_parameter_matrix.py
python scripts/t87_interop.py --require-reference
moon check --target all --deny-warn
moon test --target all --deny-warn
moon fmt --check
moon info
python scripts/count_loc.py --minimum 4000
python scripts/check_distribution.py
```

其他环境可运行 `python scripts/t87_parameter_matrix.py --golden-only` 和 `python scripts/t87_syntax_vectors.py --check`，重放提交的自建输入及独立期望。这不表示其他环境运行了现场外部解码器。具体后端结果由 [LOCAL_VALIDATION.json](LOCAL_VALIDATION.json) 及相应远程记录报告，不能把静态检查当作运行成功。

最终关闭本轮工作前，统一核对：承诺机制有可解释的正反例；要求的检查通过；报告源码指纹与待交付源码相符；文档、实际发布包及源码版本一致；许可证与来源材料随实际分发保留。只有这些条件同时满足，才把本轮完整基线实现和验证标为完成。最小图集和专项矩阵均不代表官方认证，也不是对全部可能参数组合的穷举证明。

## 独立参考的适用范围

T.87 §8.2/§8.3 的近无损检查要求逐样本匹配独立参考重建，不能仅检查最大误差。Annex E 指定无 sample mapping、Pt=0、无 RST，因此映射、Pt、缩略格式和重启必须另测。

旧官方 `locod` 对非零 Pt 和标准 H.12 映射样例会拒绝。相应专项使用标准发布样例，或使用官方程序生成/解码的原始编码域熵数据，再按规范派生标记与预期输出，并明确标识来源。为让旧参考只解码编码域而移去或改写头部，仅验证其余编码域熵数据，不表示参考解码器实际处理了被移去的机制。

官方原始许可限制软件用于符合性测试。本工程不将其二进制、PDF 或官方图集改为 BSD 分发；公开固定语料中的图像由本工程自建，保留工具、参数、SHA-256 与重建出处。[第三方来源](../THIRD_PARTY.md)与[许可范围](LICENSING.md)分别说明产品代码和测试工具。
