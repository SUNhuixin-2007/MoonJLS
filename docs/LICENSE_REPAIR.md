# MoonJLS Apache-2.0 分发材料修复说明

本次复审针对 MoonDLT 衍生脚本漏附 Apache-2.0 许可的问题。核对后确认，原包已分发三份来源脚本，原 THIRD_PARTY.md 也写有复用，但分发材料遗漏了 Apache 许可全文。0.2.1 修订补齐如下内容。

1. 附 [LICENSES/Apache-2.0.txt](../LICENSES/Apache-2.0.txt)，与上游固定提交的 LICENSE 逐字节一致，SHA-256 为 `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`。
2. 为 [count_loc.py](../scripts/count_loc.py)、[validate.py](../scripts/validate.py)、[moonjls.mjs](../scripts/moonjls.mjs) 添加 Apache-2.0 标识、固定上游链接及具体修改告知。
3. 增加根 [NOTICE](../NOTICE)，保留 CharLS 版权与许可材料，并逐项记录 MoonDLT 来源和改动。源版本没有独立 NOTICE，本工程据实际复用编制归属说明。
4. 更新 LICENSE、THIRD_PARTY.md、README 和模块许可元数据。编解码核心适用 BSD-3-Clause，三份 MoonDLT 衍生脚本适用 Apache-2.0，分发元数据采用 `BSD-3-Clause AND Apache-2.0`。
5. 对源码目录和实际源码分发 ZIP 检查许可文件、脚本头、来源定位及开发目录排除情况，并将检查加入 CI。Mooncakes 0.2.1 已用原命名空间发布，实际包和公开下载内容通过同样检查。

来源固定为 MoonDLT 提交 `62a43f95125f39ed752f205c87a57d213f0d671c`。原仓库地址为 HYF-ai2006/MoonDLT，GitHub 当前解析到 Bzdsrw-05/MoonDLT。[固定上游许可](https://github.com/Bzdsrw-05/MoonDLT/blob/62a43f95125f39ed752f205c87a57d213f0d671c/LICENSE)

复审可从上述路径核对完整许可、归属和修改告知，再根据 [验证记录](LICENSE_REPAIR_VERIFICATION.json) 检查实际包和公开提交。详细范围及源码逐项链接见 [LICENSING.md](LICENSING.md)。

历史版本和公开历史保留原有状态。许可修复通过新增提交交付，0.2.1 为补齐分发材料的修订版本。
