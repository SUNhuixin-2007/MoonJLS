# 源码版本、注册表与申报状态

## 十二月赛

孙卉欣申报的 **MoonJLS Archive——复用 JPEG-LS 的多帧分块归档与区域读取库** 已通过十二月黑客松报名初审。依据为申请人提供的组委会通知。此处只记录初审结果，最终验收须另看组委会通知。公开仓库为 [SUNhuixin-2007/MoonJLS](https://github.com/SUNhuixin-2007/MoonJLS)，主分支为 `main`。

[报名时的八项申报书](../PROPOSAL.md)保留 0.3.0 当时的指标与待复验事项。[十二月验收说明](DECEMBER_ACCEPTANCE.md)汇总 0.7.1 的功能、复现命令、连续查询数据和平台限制。[发布历史](https://mooncakes.io/docs/SHX-ai-nb/moonjls)沿用账号改名前注册的包名。

## 归档版本 0.7.1

兼容性维护版本。编译器及标准库固定为 `1.0.0-rc3+59b6157b9`，真实适配器继续使用 `ZSY2221/moon_jpegls@0.10.1`。归档核心和格式沿用 0.7.0。项目的审核范围与报名时的 [PROPOSAL.md](../PROPOSAL.md) 一致。

核验时先在[公开 CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/workflows/check.yml)选择本次提交。工作流在生成测试报告之前打包，并在全新消费目录测试候选包。正式版可通过 [Mooncakes](https://mooncakes.io/docs/SHX-ai-nb/moonjls@0.7.1) 查询，运行 `python scripts/check_archive_consumer.py --version 0.7.1 --native` 可独立核对发行包、许可和调用结果。

## 归档版本 0.7.0

`Reader` 新增指定瓦片、逐批和整档分批验证。文件工具改进长整数元数据处理和逐帧读取，单次 `crop` 最多输出 4,194,304 个样本。三帧演示、稀疏索引和 8,320 个非空瓦片的检查方法见[复测记录](ARCHIVE_REVIEW_LOCAL.md)。沿用 `SHX-ai-nb/moonjls` 包名，GitHub 仓库所有者为 `SUNhuixin-2007`。

可通过[注册表](https://mooncakes.io/docs/SHX-ai-nb/moonjls@0.7.0)核对发行状态。运行 `python scripts/check_archive_consumer.py --version 0.7.0` 可在空白项目中验证分发包、上游依赖和 JS、Wasm-GC 的调用结果。

## 归档版本 0.6.0

2026 年 12 月 11 日，[Mooncakes 0.6.0](https://mooncakes.io/docs/SHX-ai-nb/moonjls@0.6.0) 发布成功。注册表构建通过，下载包与本地上传包逐字节一致。在空白项目安装后，JS 和 Wasm-GC 各通过 8/8，覆盖新区间、时序和子档接口。[PR #3](https://github.com/SUNhuixin-2007/MoonJLS/pull/3) · [发行源码](https://github.com/SUNhuixin-2007/MoonJLS/commit/476380c6886ab0bfd2afd1371b36ff5ca80cc7ce) · [CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/48740012337) · [安装与校验回执](RELEASE_VERIFICATION_0.6.0.json)

本版新增条件 HTTP 范围读取、时序误差区间和原始压缩块子档导出。[接口与实测](ARCHIVE_QUERIES.md) · [NASA/SDO 同输入结果](PUBLIC_QUERIES.json) · [离线演示生成器](../examples/archive/queries.py)

## 归档版本 0.5.0

2026 年 12 月 11 日，[Mooncakes 0.5.0](https://mooncakes.io/docs/SHX-ai-nb/moonjls@0.5.0) 已发布并构建成功。注册表下载包与本地候选包逐字节相同。空白项目安装后，在 JS 和 Wasm-GC 上各通过 6/6，包含按块停止、有效像素统计及跨帧查询。[发行源码](https://github.com/SUNhuixin-2007/MoonJLS/commit/885fe8cc53c47992a1b48a8d560172e93c1fe02a) · [安装回执与 SHA-256](RELEASE_VERIFICATION_0.5.0.json) · [发布前 CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/48733807535)

[Issue #1](https://github.com/SUNhuixin-2007/MoonJLS/issues/1) 与 [PR #2](https://github.com/SUNhuixin-2007/MoonJLS/pull/2) 记录本轮需求和变更。逐瓦片访问、有效像素分位数和文件统计沿用 v1 格式。可以核对[公开观测预览图](PUBLIC_DATA.md)、[实盘内存对照](ARCHIVE_BENCHMARK.md)和[可运行演示](../examples/archive/preview.py)。版本指向见 [Mooncakes](https://mooncakes.io/docs/SHX-ai-nb/moonjls) 和 [GitHub 检查记录](https://github.com/SUNhuixin-2007/MoonJLS/actions/workflows/check.yml)。

## 归档版本 0.4.0

2026 年 12 月 11 日，[SHX-ai-nb/moonjls@0.4.0](https://mooncakes.io/docs/SHX-ai-nb/moonjls@0.4.0) 发布成功。对应[发行源码](https://github.com/SUNhuixin-2007/MoonJLS/commit/3ed322d4ff1df83035f0f51c761586a20b4d12d4)。注册表构建成功，公开 ZIP 与本地上传包逐字节一致。空白消费项目从注册表安装后，在 JS 和 Wasm-GC 各通过 5/5，包括独立的跨帧重叠区域测试。[下载及安装核验](RELEASE_VERIFICATION_0.4.0.json)

发行包保留 186 个文件，含原始许可证和第三方来源。SHA-256 为 `e1e927ab84fb1dc0f1e3624f7369e71f450a71d49397a40eab5a05d7274d52e0`。本次升级收紧索引字段访问，迁移方法和 CLI 改动见 [README](../README.md#安装归档核心)。

| 工程记录 | 可复核的工作 |
| --- | --- |
| [a2e7d12](https://github.com/SUNhuixin-2007/MoonJLS/commit/a2e7d12adcdaa6d0e09c9eef4afcae9c509113bb) | 新建多帧索引、掩码、校验、预算与上游适配 |
| [f53107b](https://github.com/SUNhuixin-2007/MoonJLS/commit/f53107b3adc5888ccb18705f60aafaeba5074d36) 和 [dec5079](https://github.com/SUNhuixin-2007/MoonJLS/commit/dec5079130bbd753eb3b903acbc95aadc0e23b3a) | 修复 Linux 工具链权限和全新目录安装依赖的顺序 |
| [2c54ccf](https://github.com/SUNhuixin-2007/MoonJLS/commit/2c54ccff688499e83965901e1379338d5ccd51b3) | 跨帧多区域规划、共用瓦片解码、索引保护与提前拒绝超预算请求 |
| [f566581](https://github.com/SUNhuixin-2007/MoonJLS/commit/f5665818e9b30e0e83a4da83af58a4643e5b5941) | 文件批处理、同 Reader 连续查询实测与 JPEG-LS 分量互操作 |
| [105a663](https://github.com/SUNhuixin-2007/MoonJLS/commit/105a663054e39bfed50875f36e61bd526c4b9b7e) | 独立消费项目、真实样例、全目标构建与 Linux 原生适配测试 |

[十一月末至当前的差异](https://github.com/SUNhuixin-2007/MoonJLS/compare/0f5cf1e...main)用于核对本期工作。此前[十项实质提交核查](COMMIT_AUDIT.md)覆盖十一月的历史提交。十一月说明见[历史版本](https://github.com/SUNhuixin-2007/MoonJLS/blob/0ed6bcd96083f34a33981b28e08674cbf38fa08f/PROPOSAL.md)。

## 归档版本 0.3.0

`SHX-ai-nb/moonjls@0.3.0` 包含 **MoonJLS Archive 的多帧分块归档与区域读取接口**，归档包的导入路径是 `SHX-ai-nb/moonjls/archive`。归档示例的实际适配器调用 `ZSY2221/moon_jpegls@0.10.1`。 [Mooncakes 版本](https://mooncakes.io/docs/SHX-ai-nb/moonjls) · [净贡献与同输入对照](DIFFERENTIATION.md)

0.3.0 已于 2026 年 12 月 4 日发布。Mooncakes 构建成功，公开 ZIP 与上传包逐字节一致，许可检查通过。全新消费项目从注册表下载 0.3.0 后，与固定上游组合分别在 Wasm-GC 和 JS 通过 2 项测试。 [发布核查](RELEASE_VERIFICATION_0.3.0.json)

归档源码首次公开于提交 `a2e7d12`，工程和验收资料随 GitHub `main` 提供。运行结果按各报告的源码指纹、目标和日期核查。 [首次归档提交](https://github.com/SUNhuixin-2007/MoonJLS/commit/a2e7d12adcdaa6d0e09c9eef4afcae9c509113bb) · [本地验证](LOCAL_VALIDATION.json) · [真实依赖对照](ARCHIVE_UPSTREAM_VALIDATION.json) · [真实文件验证](ARCHIVE_FILE_VALIDATION.json)

根目录通用 JPEG-LS 基线实现完成了此前的本地补齐，保留为兼容接口和独立参考，完整矩阵见 [BASELINE_PLAN.md](BASELINE_PLAN.md)。这部分与现有生态重合的职责不作为新增归档层独有贡献。代码规模和归档净贡献分列于 [ARCHIVE_SCOPE.json](ARCHIVE_SCOPE.json)，不计外部依赖、测试和生成副本。

本节发布过程可查 [0ed6bcd 的 CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/47300703944) 和 [首次安装回归](CI_BOOTSTRAP_FIX.md)。历史 CI 只覆盖相应提交。

## 此前公开版本（历史证据）

此前核验的公开版本是 [SHX-ai-nb/moonjls@0.2.1](https://mooncakes.io/docs/SHX-ai-nb/moonjls)，内容为原编解码库，不能用于调用新增归档 API。原仓库为 [SUNhuixin-2007/MoonJLS](https://github.com/SUNhuixin-2007/MoonJLS)。Mooncakes 保留 GitHub 改名前的 SHX-ai-nb 命名空间，同一账号 GitHub 数字 ID 为 315030266；申请人为孙卉欣。

0.2.1 的完整 Apache 分发材料、包摘要和三个消费方验证见 [LICENSE_REPAIR_VERIFICATION.json](LICENSE_REPAIR_VERIFICATION.json)。历史 Ubuntu CI 的 50 项跨后端测试和互操作见 [REMOTE_CI.json](REMOTE_CI.json)，仅对应各报告所列历史源码。
