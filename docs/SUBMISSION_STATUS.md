# 源码候选版、注册表版本与申报状态

材料复核日期：2026 年 12 月 4 日。

## 本轮源码候选版

当前 `moon.mod` 为 0.3.0 源码候选版，项目范围调整为 **MoonJLS Archive：复用 JPEG-LS 的多帧分块归档与区域读取库**。新增归档层实际调用注册表 `ZSY2221/moon_jpegls@0.10.1`；固定版本用于复现，不代表当前最新版。净新增职责、同输入对照和最新上游公开职责核查见 [DIFFERENTIATION.md](DIFFERENTIATION.md)。

新增归档源码、CI 配置和材料已随[首次公开提交 a2e7d12](https://github.com/SUNhuixin-2007/MoonJLS/commit/a2e7d12adcdaa6d0e09c9eef4afcae9c509113bb)推送到 GitHub main，远端提交 SHA 与本地原始提交一致。**0.3.0 尚未发布到 Mooncakes，本次推送也不代表向组委会提交或获准范围调整。** 最终运行结果以 [LOCAL_VALIDATION.json](LOCAL_VALIDATION.json) 的状态、时间与源码指纹为准；归档证据另见 [ARCHIVE_UPSTREAM_VALIDATION.json](ARCHIVE_UPSTREAM_VALIDATION.json)、[ARCHIVE_FILE_VALIDATION.json](ARCHIVE_FILE_VALIDATION.json) 和 [ARCHIVE_REVIEW.md](ARCHIVE_REVIEW.md)。

根目录通用 JPEG-LS 基线实现完成了此前的本地补齐，保留为兼容接口和独立参考，完整矩阵见 [BASELINE_PLAN.md](BASELINE_PLAN.md)。这部分与现有生态重合的职责不作为新增归档层独有贡献。代码规模和归档净贡献分列于 [ARCHIVE_SCOPE.json](ARCHIVE_SCOPE.json)，不计外部依赖、测试和生成副本。

当前固定成功记录为工程提交 [dec5079](https://github.com/SUNhuixin-2007/MoonJLS/commit/dec5079130bbd753eb3b903acbc95aadc0e23b3a) 的 [run 47063331616](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/47063331616)，整轮结论为 success，涵盖根工程全目标测试（含 Linux native）、实际依赖归档、文件工具、分发及接口核对。早期两轮 Linux 权限和首次依赖安装顺序问题均已修复，并加入全新消费目录来源核验；历史保留在 [CI_BOOTSTRAP_FIX.md](CI_BOOTSTRAP_FIX.md)。

本机 Windows 缺 MSVC/SDK，本地 native 仍为 NOT_RUN；真实上游适配器在 Wasm-GC、JS 各运行2/2，适配器 native 尚未执行，经典 wasm 被原始依赖清单排除。根工程 native 通过不替代适配器的 native 运行。本次申报完善只更新文档，工程来源指纹与上述受验源码一致；后续状态可查[工作流页面](https://github.com/SUNhuixin-2007/MoonJLS/actions/workflows/check.yml)。

## 报名与范围调整

11 月 30 日已提交申报书的本地文件 `out/MoonJLS-项目申报书-复审提交版.md` 保留原样。此次另提供归档扩展整改稿，不改写已提交历史，不将 12 月新增工作描述成截止日前已经提交或审核通过。

本地工程整改验证实现与材料是否一致。逾期补充、新范围是否接收、是否消除组委会认定的生态重复及最终验收，须由组委会确认。不能从本地测试结果推断比赛已通过。

## 此前公开版本（历史证据）

此前核验的公开版本是 [SHX-ai-nb/moonjls@0.2.1](https://mooncakes.io/docs/SHX-ai-nb/moonjls)，内容为原编解码库，不能用于调用新增归档 API。原仓库为 [SUNhuixin-2007/MoonJLS](https://github.com/SUNhuixin-2007/MoonJLS)。Mooncakes 保留 GitHub 改名前的 SHX-ai-nb 命名空间，同一账号 GitHub 数字 ID 为 315030266；申请人为孙卉欣。

0.2.1 的完整 Apache 分发材料、包摘要和三个消费方验证见 [LICENSE_REPAIR_VERIFICATION.json](LICENSE_REPAIR_VERIFICATION.json)。历史 Ubuntu CI 的 50 项跨后端测试和互操作见 [REMOTE_CI.json](REMOTE_CI.json)，仅对应各报告所列历史源码。

十个实质提交的历史差异核查见 [COMMIT_AUDIT.md](COMMIT_AUDIT.md)。本轮不会用空提交、重复树或无意义拆分补次数。新稿见 [PROPOSAL.md](../PROPOSAL.md) 与 [PROPOSAL_DETAILED.md](PROPOSAL_DETAILED.md)；旧 [RESUBMISSION.md](RESUBMISSION.md) 属于此前两轮材料。
