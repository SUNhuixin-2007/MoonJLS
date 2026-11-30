# 发布与申报状态

## 当前发布与材料

截至 2026-11-30，注册表当前修订为 0.2.1，已补齐 Apache-2.0 分发材料。后续完善的分发检查和复审材料保留在 main，具体源提交与结果见验证记录。[当前发布核验](RELEASE_VERIFICATION.json) · [分发检查](DISTRIBUTION_VALIDATION.json)

- GitHub 为 [SUNhuixin-2007/MoonJLS](https://github.com/SUNhuixin-2007/MoonJLS)，公开默认分支 main。
- Mooncakes 为 [SHX-ai-nb/moonjls@0.2.1](https://mooncakes.io/docs/SHX-ai-nb/moonjls)。GitHub 改名前为 SHX-ai-nb，Mooncakes 保留旧命名空间，账号对应的 GitHub 数字 ID 为 315030266。
- 申请人为孙卉欣。Git 作者使用 SUNhuixin-2007 与 noreply 邮箱，公开材料仅列报名所需的项目身份信息。
- 八项申报书、两轮补充说明与十次实质提交核查均已整理。[扩充申报书](PROPOSAL_DETAILED.md) · [统一复审入口](RESUBMISSION.md) · [提交核查](COMMIT_AUDIT.md)

## 已核验结果

- 0.2.1 发布返回 200 OK。包 checksum 与公开注册表相符，实际 ZIP 及重新下载的包均包含完整 Apache 许可、NOTICE 和脚本来源、修改告知。三个消费方测试通过。[许可修复与包证据](LICENSE_REPAIR_VERIFICATION.json)
- 云端 Ubuntu 执行 Wasm、Wasm-GC、JS、native 同一套 50 项测试，另执行严格检查、CharLS 双向 282 组及扩展 80 组、官方固定输入 144 组、14 类文件场景与接口核对。具体运行、提交和日志摘要见 [REMOTE_CI.json](REMOTE_CI.json)。
- 新增 13 项分发回归覆盖许可完整性、准确来源、修改告知、两种归档布局及异常路径，并对原 0.2.1 包重新核对。[分发回归结果](DISTRIBUTION_VALIDATION.json)
- Windows 官方参考现场双向共 144 组，含 90 组非满范围与 54 组对照。Linux CI 核对提交的参考输入，现场输出方向的结果另存。[MAXVAL 证据](MAXVAL_EVIDENCE.md)
- 官方附件解码 10 组通过、2 组异采样待完成，编码器符合性待验收。标准其余机制按矩阵继续实现。[附件状态](ANNEX_E_STATUS.md) · [最终基线范围](BASELINE_PLAN.md)

CI 固定已验证的编译器与标准库 `0.10.17+093cb8f9c`。本机 Windows 原生执行缺少 MSVC 环境，其本地记录为未运行；云端 Ubuntu 原生结果另有实际日志。[本地记录](LOCAL_VALIDATION.json)

## 历史与可追溯性

2026-11-26 的 0.2.0 交付了 MAXVAL 扩展和相应验证，发布核验保存在 [历史记录](RELEASE_VERIFICATION_0.2.0.json)。0.2.1 通过新增提交补齐此前漏附的 Apache 分发材料，旧版本与公开历史保留原状态。

本次实质贡献核查选取十个非连续样本，具体实现、测试、构建及分发工作逐项列明。旧核查表可以从文中的固定历史链接追溯，当前样本由实际差异核对。[提交核查](COMMIT_AUDIT.md)

申报目标为完整 T.87 基线符合性，当前待完成事项在功能矩阵中持续记录。比赛复审结果以主办方通知为准。
