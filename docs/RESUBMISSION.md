# MoonJLS 复审补充说明

本次提交同时回应完整基线目标、非满范围 MAXVAL 证据，以及 Apache-2.0 分发材料两轮意见。项目仓库为 [SUNhuixin-2007/MoonJLS](https://github.com/SUNhuixin-2007/MoonJLS)，当前注册表版本为 [SHX-ai-nb/moonjls@0.2.1](https://mooncakes.io/docs/SHX-ai-nb/moonjls)。

## 完整基线目标与当前进度

最终交付目标为 ITU-T T.87 / ISO/IEC 14495-1 完整 JPEG-LS 基线编解码符合性。验收覆盖标准第 8 章、Annex E 全部 12 组及专项机制。映射表与续表、纯表和缩略格式、点变换、异采样分量、DNL、宽 DRI/DNL 及合法标记次序均在最终范围内，逐项状态与技术路线已列明。[完整基线计划](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/BASELINE_PLAN.md)

v0.1.x 的满范围 MAXVAL 限制已在 0.2.0 解除。公开案例为 17×9 灰度图、P=10、MAXVAL=1000，包含原始 PGM、官方与本库编码的 JLS、官方解码重建 PGM 和摘要。NEAR=0 时全部 153 个样本精确恢复，NEAR=3 时最大绝对误差为 3。官方参考矩阵共 144 组双向通过，其中非满范围 90 组、满范围对照 54 组。[案例与复现](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/MAXVAL_EVIDENCE.md)

当前官方附件解码通过 10 组，2 组异采样待完成，编码器符合性过程待验收。非默认参数图像的来源差异和后续核查要求保留在状态记录中。[附件状态](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/ANNEX_E_STATUS.md)

## Apache-2.0 分发修复

原包漏附了 MoonDLT 衍生脚本所需的 Apache-2.0 许可全文。0.2.1 补齐完整许可副本、根 NOTICE、三份脚本的固定来源和修改告知，并更新许可适用范围。编解码核心适用 BSD-3-Clause，MoonDLT 衍生脚本适用 Apache-2.0，模块元数据为 `BSD-3-Clause AND Apache-2.0`。[修复说明](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/LICENSE_REPAIR.md) · [许可范围](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/LICENSING.md)

Apache 许可副本为 11358 字节，与固定来源 `62a43f95125f39ed752f205c87a57d213f0d671c` 的原文逐字节一致。SHA-256 为 `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`。适用文件是 `scripts/count_loc.py`、`scripts/validate.py` 和 `scripts/moonjls.mjs`。[许可原文副本](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/LICENSES/Apache-2.0.txt) · [NOTICE](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/NOTICE)

实际 0.2.1 发布 ZIP 的 SHA-256 为 `6b91cdb582308fef8ca82edb924ab0da6948a1f831b7c4fe8ffbccc35812547c`，与公开注册表的 checksum 一致。重新下载安装后的许可内容通过核对，三个消费方测试通过。分发检查加入 CI，并增加 13 项回归，覆盖许可缺失或删改、来源错误及归档布局等情况。[发布包证据](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/LICENSE_REPAIR_VERIFICATION.json) · [后续分发回归](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/DISTRIBUTION_VALIDATION.json)

## 申报书与实质提交

扩充版保留八项申报内容，包含三个完整使用流程、核心算法、MAXVAL 参数推导、标准能力矩阵和阶段验收。[完整申报书](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/PROPOSAL_DETAILED.md)

本次从完整历史中选取十次非连续实质提交，逐项核查实际实现、可执行测试、构建配置与分发修复。每项列出 SHA、父提交、文件差异和证据文件，提交树均不相同。仅更新申报书或发布状态的提交另列。历史核查口径也可从固定快照追溯。[十次实质提交核查](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/COMMIT_AUDIT.md) · [机器可读记录](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/docs/COMMIT_AUDIT.json)
