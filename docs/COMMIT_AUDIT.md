# GitHub 有效提交核查

本次从 main 的完整历史中选取 **10 次具有实际实现、可执行测试、构建配置、发布配置或分发修复的提交**。样本按实际贡献选取，属于非连续历史提交。仅更新申报书或发布状态记录的提交未纳入这组样本。

每项均结合真实文件差异核查，十次均有实际变更，提交树互不相同。实现、测试和构建／分发工作在表中说明，具体文件、父提交、提交树和逐文件增删统计见 [COMMIT_AUDIT.json](COMMIT_AUDIT.json)。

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

`beebbecf` 修改了 moon.mod 的真实发布命名空间及三个命令消费者的导入。`7fff375e` 修改实际 CI 构建配置，固定已验证的编译器和标准库。`85830daa` 包含 MAXVAL 处理、独立参考脚本和回归用例。`19510b54` 包含完整许可、来源与修改告知、可执行分发检查器及 CI 调用。

SPIFF/EOD 位置校验与行回调重入修复分别保留复现和回归用例。前述提交各自形成完整的功能、修复或工程交付，核查基于实际内容。

核查执行了 `git show`、`git diff-tree --root --no-commit-id --numstat -r` 和祖先关系检查，确认样本均存在于核查时的 main 历史中。文件数和增删量用于定位审阅内容，有效贡献的最终认定由主办方审核。

2026-11-24 的旧核查表可从[历史快照](https://github.com/SUNhuixin-2007/MoonJLS/blob/a2e461c3135ff57db58ebfcaabbe1dcc2e9b20d2/docs/COMMIT_AUDIT.md)追溯。本次更新采用上述明确的非连续样本口径，后续提交继续保留在[公开历史](https://github.com/SUNhuixin-2007/MoonJLS/commits/main/)中。
