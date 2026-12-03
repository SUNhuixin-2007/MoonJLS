# 许可范围、来源与分发修订

## 本轮遗漏与修复

2026 年 11 月 30 日收到的初审意见指出：分发包包含 MoonDLT 的 Apache-2.0 脚本副本，但缺少 Apache 许可全文。核对确认，原工程虽在 THIRD_PARTY.md 写明了复用来源，仍漏附分发所需的许可副本。这一遗漏在 0.2.1 中补齐。

修订内容包括完整许可副本、文件级来源及修改告知、根 NOTICE、明确的许可适用范围，以及实际 ZIP 内容核验。依据 Apache-2.0 第 4 节整理对应材料。[Apache 官方许可](https://www.apache.org/licenses/LICENSE-2.0)

## 许可适用范围

| 分发内容 | 适用许可 | 随包材料 |
| --- | --- | --- |
| MoonJLS 编解码核心与其 BSD 覆盖的新增工作 | BSD-3-Clause | [LICENSE](../LICENSE) |
| CharLS 2.4.2 移植算法及来源声明 | BSD-3-Clause | [原许可](CHARLS-LICENSE.md)、源文件声明 |
| scripts/count_loc.py、scripts/validate.py、scripts/moonjls.mjs 中来自 MoonDLT 的材料 | Apache-2.0 | [完整许可副本](../LICENSES/Apache-2.0.txt)、[NOTICE](../NOTICE)、脚本文件头 |

模块元数据标为 `BSD-3-Clause AND Apache-2.0`，反映分发物中的两类许可。具体文件适用范围按上表和源文件声明确定。

## MoonDLT 可核实来源

原开发目录记录的远程地址为 `https://github.com/HYF-ai2006/MoonDLT`。2026 年 11 月 30 日通过 GitHub API 核验，其仓库地址解析为 `https://github.com/Bzdsrw-05/MoonDLT`。下面均固定到公开提交 `62a43f95125f39ed752f205c87a57d213f0d671c`。

| MoonJLS 文件 | 上游固定源码 | 保留与修改 |
| --- | --- | --- |
| scripts/count_loc.py | [原文件](https://github.com/Bzdsrw-05/MoonDLT/blob/62a43f95125f39ed752f205c87a57d213f0d671c/scripts/count_loc.py) | 可执行代码保留，新增来源及许可声明 |
| scripts/validate.py | [原文件](https://github.com/Bzdsrw-05/MoonDLT/blob/62a43f95125f39ed752f205c87a57d213f0d671c/scripts/validate.py) | 适配 MoonJLS 目标、检查命令、来源指纹和验证记录，新增声明 |
| scripts/moonjls.mjs | [原 moondlt.mjs](https://github.com/Bzdsrw-05/MoonDLT/blob/62a43f95125f39ed752f205c87a57d213f0d671c/scripts/moondlt.mjs) | 适配 CLI 参数、MoonBit 调用与 JPEG-LS 文件输出，新增声明 |

该提交的 [LICENSE 原文](https://github.com/Bzdsrw-05/MoonDLT/blob/62a43f95125f39ed752f205c87a57d213f0d671c/LICENSE) 为 Apache-2.0，11358 字节。随包副本逐字节保留，SHA-256 为 `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`。上游该快照未提供独立 NOTICE，三个脚本也未含单独版权头；本工程保留原许可全文及附录，并在本项目 NOTICE 记录归属和改动。

## 实际分发检查

以下命令检查源码目录和给定 ZIP 中的完整许可、固定上游来源和修改告知。检查器支持文件直接位于根目录的发布包，也支持 GitHub 源码 ZIP 的单一顶层目录。根 BSD 许可、Apache 许可和 CharLS 许可逐项核对，ZIP 中的开发目录、重复文件和非法路径会产生错误。

```sh
python scripts/check_distribution.py
python scripts/test_distribution.py
python scripts/check_distribution.py --archive out/MoonJLS-Archive-本地完整源码.zip
```

本次修订保留旧公开历史和旧版本的实际状态。此前复审使用许可修复提交、0.2.1 分发包与对应历史检查记录，见 [LICENSE_REPAIR_VERIFICATION.json](LICENSE_REPAIR_VERIFICATION.json)。已发布的 0.2.0 及更早版本曾缺少 Apache 材料；0.2.1 修复了当时所含文件。当前归档候选版的检查器还要求新增依赖的 BSD 许可，因此上述 ZIP 命令以新增本地源码包为对象，不把新增依赖要求倒套到不含该依赖的旧包。

此前 0.2.1 的 13 项分发回归覆盖缺少许可、删去 BSD 条款、截短 Apache 文本、错误来源版本与 URL、移除修改告知、不同 ZIP 布局及非法路径，历史结果见 [DISTRIBUTION_VALIDATION.json](DISTRIBUTION_VALIDATION.json)。本地归档候选版再增加上游 BSD 许可缺失与截短两项，共 15 项；当前执行结果见 [LOCAL_VALIDATION.json](LOCAL_VALIDATION.json)。


## 新增归档扩展的实际编解码依赖

archive/ 为本项目新增 BSD-3-Clause 代码。生产消费者真实依赖 ZSY2221/moon_jpegls@0.10.1，未修改其生产源码。上游完整 BSD-3-Clause 文本位于 [LICENSES/moon_jpegls-BSD-3-Clause.txt](../LICENSES/moon_jpegls-BSD-3-Clause.txt)，版权、固定版本和复用方式在根 NOTICE 与 THIRD_PARTY.md 保留。它与旧 CharLS 核心及 MoonDLT 的 Apache-2.0 脚本分别归属，原有分发条款继续适用。
