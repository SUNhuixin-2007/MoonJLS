# MoonJLS Archive 0.7.0 复测记录

2026 年 12 月 13 日 · 基于 `eefc6a1` 的本地工作区 · MJLSAR01 v1

本轮沿用原有归档格式和 `ZSY2221/moon_jpegls@0.10.1`。[本地报告](LOCAL_VALIDATION.json)保留版本号更新前的测试快照。0.7.0 沿用受测的 MoonBit 源码和命令行实现，发布准备更新了版本号、安装核验脚本和 CI，加入可重复运行的非空瓦片测试。

## 第一轮　清单导入与文件生命周期

原来的清单经过 JavaScript 数值转换，采集编号 `9007199254740993` 会写成 `9007199254740992`。新路径先按 UTF-8 严格解码，再由 MoonBit 校验字段和数字，元数据中的数值以原始数字文本传递。几何参数不得使用指数或小数形式。扩展属性请放入 `metadata`。

[文件测试](../scripts/test_archive_inputs.py)从归档字节中独立读回编号和数字字符串，并逐帧核对样本与掩码。64 帧输入包含重复路径和无掩码帧，同时打开的像素或掩码文件最多 2 个。14 种异常输入均被拒绝，包括重复字段、拼错的可选字段、帧数冲突、错误 UTF-8、非法掩码以及已关闭的前一帧遭改写。测试确认普通失败没有留下本次创建的部分输出。

## 第二轮　超过单批上限的归档

原来的整档校验一次最多选择 8,192 块。现保留该上限，提供[指定范围、逐批推进和带累计预算的整档校验](ARCHIVE_API.md#大归档分批校验)。全缺失块占用索引名额但不触发解码。仅校验后缀时，即使到达文件末尾，CLI 的 `fully_verified` 仍为 `false`。

| 实测输入 | 核验结果 |
| --- | --- |
| 三帧示例，72 块 | 完整校验与分批校验均解码 71 块，读取 17,979 字节。解码预算 18,176 个样本恰好够用，少 1 个即拒绝 |
| [独立构造的稀疏归档](../scripts/test_archive_verification.py)，8,193 块 | 首批 8,192 块，末批 1 块。分批累计与一次整档调用的载荷统计相同。损坏末块只影响覆盖该块的请求 |
| [非空瓦片实测](ARCHIVE_DENSE.json)，两帧 1,025 × 1,024 的 12 位合成数据 | 8,320 个非空 JPEG-LS 块分两批校验，独立核对每项 CRC 和三个窗口的 567 个样本。共解码 2,099,200 个样本，含结构读取 3,341,770 字节。篡改末块后错误指向块 8319、帧 1、坐标 (1024, 1008) |
| [真实适配器测试](../integrations/zsy_archive/smoke/smoke_test.mbt.template)，8 块 | 人为缩小单批预算后分 5 批，累计成本与单次整档校验相同，末批损坏和越界另有[核心回归](../archive/verification_wbtest.mbt) |

本地 CLI 的 `crop` 上限为 4,194,304 个输出样本，通道计入数量。大窗口可分区导出，统计任务可用 `summarize`。上述块数用于验证边界和正确性，不代表吞吐量或峰值内存。

## 第三轮　从独立目录重建和核对证据

- [依赖准备测试](../scripts/test_archive_preparation.py)覆盖损坏缓存、重取失败、额外源码、包清单被改写、标准库不完整以及禁用断言等 9 项。替换缓存前先核对摘要。使用独立消费目录时检查 9 个上游生产文件和两份构建清单。
- [报告来源测试](../scripts/test_validation_evidence.py)覆盖 7 项。验证步骤必须成功退出并实际更新报告。现场双向验证和仅重放输入分开检查，未运行的项目不借用旧记录。
- 复制工作区源码到单独目录，准备固定版本编译器、依赖缓存和参考数据，从无项目构建产物、无消费方安装目录的状态运行[一键检查](VALIDATION.md)。报告的源码指纹覆盖生产代码、测试、脚本、工作流和许可文件。
- 另用固定的三张 [NASA/SDO 预览图](PUBLIC_DATA.md)重放窗口读取、时序和子档测试。同一组六次无损查询含开档读取 98,935 字节，整帧布局读取 1,700,268 字节。近无损抽帧导出的 8 个压缩块均与源载荷逐字节一致。[对照结果](PUBLIC_QUERIES.json)

## 复测入口

```sh
moon test archive --target js,wasm,wasm-gc --deny-warn
python scripts/validate.py
python scripts/test_archive_dense.py
```

单独重放公开数据可按[数据准备说明](PUBLIC_DATA.md#复现)安装 Pillow 并准备图像。已有固定缓存时可运行下列命令。

```sh
python scripts/verify_public_frames.py --cache-only
python scripts/verify_public_queries.py --cache-only
```

[本地完整报告](LOCAL_VALIDATION.json)记录各检查的退出状态和工具版本。经典 Wasm 仅覆盖通用归档核心，上游适配器实际运行于 JS 和 Wasm-GC。本机缺少 MSVC 与 Windows SDK，Windows native 未实跑。Linux native 结果以对应提交的 [GitHub Actions](https://github.com/SUNhuixin-2007/MoonJLS/actions/workflows/check.yml) 为准。
