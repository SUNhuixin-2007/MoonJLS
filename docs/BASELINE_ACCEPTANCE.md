> 这是 2026-12-02 根目录编解码器的阶段验收记录。新增归档职责和最新总测试数量另见 ARCHIVE_REVIEW.md、ARCHIVE_UPSTREAM_VALIDATION.json 与 LOCAL_VALIDATION.json；本页历史数字不代表当前归档测试或赛事批准。

# MoonJLS 本地基线功能验收记录

材料日期：2026 年 12 月 2 日。工程目录：D:\CodexProjects\MoonJLS。

## 当前结论

已完成通用基线接口的本地实现和当前统一功能验收矩阵。映射/续表、纯表与缩略格式、Pt、异采样、多扫描、宽 DRI/DNL、LSE4 与合法标记次序均进入实际编码、解码和测试入口。生产核心严格有效 MoonBit 代码为 **5,814 行**，不计测试、示例、依赖或生成接口。

本结论对应下述源码指纹，不代表项目已获赛事复审通过或官方认证。新增代码尚未在本轮推送或发布；已有公开包 0.2.1 不能代替本轮功能交付。

## 已完成的验证

| 检查 | 实际结果 |
| --- | --- |
| 格式、严格静态检查、接口生成、示例 | 全部通过；静态检查覆盖所有目标 |
| Wasm / Wasm-GC / JS | 各 84/84，同一套测试在三个后端执行，不叠加计数 |
| T.87 §8.2 编码器 | 官方 Annex E 全部 12/12，输出交官方参考解码；近无损与指定参考重建逐样本一致 |
| T.87 §8.3 解码器 | 官方 Annex E 全部 12/12，包含两组异采样及非默认参数 |
| 映射、Pt 与尺寸机制 | 82/82 独立或规范明确派生黄金；旧参考不支持的头与变换不谎称由其直接覆盖 |
| 附加参数 | 79/79 官方输入解码 + 79/79 本库输出官方解码；另二分量 sample 输出 6/6 独立解码 |
| 部分零默认阈值 | 12/12 独立双向；T2/T3 依实际前序阈值按 C.5 求默认 |
| 既有兼容性 | CharLS 282 组双向及 80 组扩展、官方 MAXVAL 144 组双向继续通过 |
| 真实文件 | 旧文件工具 14 类，新分量 JSON 文件工具 7 类通过，覆盖拒绝覆盖和失败不残留 |
| 许可与分发回归 | 完整文本、来源、修改说明及 13 项分发回归通过 |
| 检查期间源码稳定 | 完整检查和各符合性报告均核对运行前后指纹一致 |

## 本轮修复的实质问题

1. 合法 16 位大图在 RESET=65535 时的上下文累计值超过旧 2^24 阈值，被错误拒绝。81,920 样本的同一官方参考输入已验证修复前失败、修复后双向通过。
2. 仅部分 T1/T2/T3 字段指定、后续字段为零时，旧解析未依实际前序阈值顺序计算默认值。新增完整独立码流覆盖该规则。
3. DNL 对首扫描后非零 SOF 高度的合法重定义曾被拒绝；现按最终高度核查预算并解码。
4. SOI 和其他标记前的合法 FF 填充、扫描选择器依帧位置的顺序及大重启间隔的整数边界均补入回归。
5. 映射表与 APP/COM 共享预算，扫描固定表快照，解析或熵数据失败不污染此前已安装的表环境。

## 复现与证据

```sh
python scripts/validate.py
python scripts/t87_conformance.py
python scripts/t87_syntax_vectors.py --check --require-reference
python scripts/t87_parameter_matrix.py
python scripts/t87_partial_defaults.py
python scripts/test_baseline_cli.py
```

官方 EXE/图集须按原测试用途授权放在 ignored work/standards；它们不随产品分发。没有该参考环境时，Linux CI 重放项目自建黄金，不能记为现场运行了官方 EXE。

生产源码指纹：`80040600a7fd06b534be192edf2ff2a0e5d534f1124ea234f441e7e5aefe47c8`。

完整工程检查指纹：`159558dd5d2fc99e397ae17240042a72994e571632eaadecdc82c8699d25f109`。

机器记录见 [BASELINE_ACCEPTANCE.json](BASELINE_ACCEPTANCE.json)、[LOCAL_VALIDATION.json](LOCAL_VALIDATION.json)，各独立证据分别见 [12 组符合性](T87_BASELINE_CONFORMANCE.json)、[机制黄金](T87_SYNTAX_VALIDATION.json)、[参数矩阵](T87_PARAMETER_VALIDATION.json)、[部分默认参数](T87_PARTIAL_DEFAULTS_VALIDATION.json) 和 [文件工具](BASELINE_FILE_VALIDATION.json)。接口见 [BASELINE_API.md](BASELINE_API.md)。

## 当前限制与另行事项

本机缺少 MSVC/Windows SDK，新增实现的 native 运行未执行；已有旧云端记录不能替代新源码，后续推送时需执行新 CI。参数矩阵和专项不是全参数穷举，也不等于机构认证。

新审核意见指出与 ZSY2221/moon_jpegls 的直接重合。完成基线功能不能自动消除生态重复问题；需要固定对方版本、使用同一代表输入比较，并如实说明可复用修复或独立扩展贡献。相关对照另行整理，不能用纯 MoonBit、Wasm 或最小图集通过作为独有优势。

你 11 月 30 日已提交的 out/MoonJLS-项目申报书-复审提交版.md 保留原样，本轮未覆盖该历史提交文件。
