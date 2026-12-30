# MoonJLS Archive

**复用 JPEG-LS 的多帧分块归档与区域读取库。** 本项目把整数图像序列切成独立 JPEG-LS 瓦片，保存可校验的偏移索引和显式 NoData 掩码。读取某一帧的小区域时，只读取相交瓦片的载荷，再从重建样本中提取请求范围。当区域覆盖所有瓦片时，仍会解码整帧。

新增的归档层位于 [`archive/`](archive/)，不实现第二套 JPEG-LS 算法。实际集成通过 [`integrations/zsy_archive/`](integrations/zsy_archive/) 使用注册表中固定的 **`ZSY2221/moon_jpegls@0.10.1`**。固定依赖和测试输入便于重现实验。对方库承担预测、上下文、熵编码与标准码流处理，本项目承担多帧瓦片寻址、区域计划、有效性掩码、校验、资源预算及文件交换。

## 快速体验

**0.7.1 固定 MoonBit 1.0.0-rc3+59b6157b9。** 归档格式仍为 MJLSAR01 v1，公开归档 API、图块编解码器与 0.7.0 一致。本次迁移更新编译配置、JS 导出和输入检查，补齐严格的双模式验证。[验收范围与复现](docs/DECEMBER_ACCEPTANCE.md#检查命令)

**0.7.0 新增[大归档分批校验](docs/ARCHIVE_API.md#大归档分批校验)。** 支持指定块范围、逐批推进和整档累计解码预算。文件导入保留长整数编号，按帧打开像素与掩码文件。原有 MJLSAR01 v1 归档可直接读取。[三轮复测记录](docs/ARCHIVE_REVIEW_LOCAL.md) · [8,320 块实测](docs/ARCHIVE_DENSE.json)

[十二月申报书](PROPOSAL.md) · [功能验证与复现](docs/DECEMBER_ACCEPTANCE.md) · [Mooncakes 0.7.1](https://mooncakes.io/docs/SHX-ai-nb/moonjls@0.7.1) · [安装核验脚本](scripts/check_archive_consumer.py) · [CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/workflows/check.yml)

**0.6.0 支持合并读取、跨帧分析和抽帧导出。** 在一份已有归档上，可以按窗口合并 HTTP Range 请求，跳过缺测像素判断首末观测的变化，也能按指定帧序导出压缩块。已有 MJLSAR01 v1 归档无需转换。[操作示例与限制](docs/ARCHIVE_QUERIES.md)

运行 `python examples/archive/queries.py`，打开 `out/MoonJLS-Archive-0.6.0-demo.html`。同一组 12 个合成窗口，逐区读取需要 109 次载荷请求。只合并连续区间后为 16 次，再允许多读 3,938 字节可降至 4 次。三个方案输出一致。页面可离线点选像素查看跨帧误差和缺测影响。

[三张 NASA/SDO 预览图](docs/PUBLIC_QUERIES.json)的 6 个窗口含开档从 26 次文件读取降至 12 次。抽取两帧后，8 块载荷共 23,568 字节逐字节一致。另一次[本机 HTTP 回环实测](docs/ARCHIVE_HTTP.json)对合成文件发出 7 次 GET，其中 5 次读取结构和索引，2 次读取载荷。

**0.5.0 逐块读取与统计。** 应用可以逐块消费大窗口，遇到目标样本后停止。只需了解有效像素分布时，`summarize_region` 返回逐通道频数、总和、最小值、最大值和精确分位数。它按掩码排除缺失像素，保留与 NoData 同值的有效样本。

运行 `python examples/archive/preview.py`，然后打开 `out/MoonJLS-Archive-0.5.0-demo.html`。切换三帧和四种窗口可对照选中范围、实际解码瓦片数、读取量和直方图。页面离线回放合成数据的 12 次实测，生成程序调用真实 JPEG-LS 依赖，并用独立排序核对分位数。

[三张 NASA/SDO 公开预览图](docs/PUBLIC_DATA.md)的 6 次无损窗口查询逐样本一致。64×64 分块将逻辑读取量从 1,700,268 降至 98,935 字节，文件增大 2.03%。另在 [64 MiB 合成帧栈](docs/ARCHIVE_BENCHMARK.md)上实测，整帧统计的进程峰值 RSS 中位数从 335.6 降至 134.7 MiB。该对照包含 Node 运行时和 JSON 桥接，不能外推到所有输入或平台。

在仓库根目录运行下列命令。示例生成三帧 10 位 RGB 数据，使用真实的 JPEG-LS 依赖。它检查四个跨帧请求的每个有效样本、缺失位置和读取字节，再执行整档校验。

```sh
python scripts/demo_regions.py
```

预期 JS 和 Wasm-GC 一致。一次打开读取 3,474 字节的结构与索引。四次逐区读取解码 9 块、载荷 1,975 字节。把相交瓦片合并后解码 5 块、载荷 1,021 字节。返回的样本和有效性逐项一致，最大有效样本误差为 3。数字按 Source 请求计量，不能推算物理磁盘速度。

示例和文件工具使用 Python 3.13、Node.js 22 或 24。首次运行需要联网获取已固定版本和摘要的 MoonBit 编译器、标准库与 JPEG-LS 依赖。脚本在 Windows x64 和 Linux x64 上将工具链安装到 `work/`，保留系统的默认安装。只调用归档核心无需 Python 或 Node.js。

## 安装归档核心

```sh
moon add SHX-ai-nb/moonjls@0.7.1
```

在消费方的 `moon.pkg` 中导入归档包。

```moonbit
import {
  "SHX-ai-nb/moonjls/archive" @store,
}
```

归档核心通过 `Codec` 回调接收瓦片编解码器。使用本文的 JPEG-LS 组合，还需添加 `ZSY2221/moon_jpegls@0.10.1` 并接入[适配器](integrations/zsy_archive/adapter/)。[接入步骤](docs/ARCHIVE_API.md)包含两个包的导入方式。[消费方检查脚本](scripts/check_archive_consumer.py)可在空目录中安装发布包及上游，运行实际调用。Mooncakes 的 `SHX-ai-nb` 是 GitHub 账号 `SUNhuixin-2007` 改名前的命名空间。

**从 0.3.0 升级。** 这些版本均读写 MJLSAR01 v1。0.4.0 新增 `plan_regions`、`read_regions` 和命令行 `batch`。Reader 和 Writer 的可变索引字段改为私有。读取索引副本用 `reader.entries()`，查看已写数量用 `writer.tiles_written()`。单区域方法签名保持不变。

## 为什么增加归档层

一幅普通 JPEG-LS 图像的预测状态使任意区域通常仍依赖此前扫描数据。把完整图像交给解码器，再只保留 ROI，可以减少输出数组，却没有减少相应扫描的解码工作。

MoonJLS Archive 将预测依赖限定在各独立瓦片内，并在文件尾保存经过校验的索引。`Reader::open` 读取头、元数据、尾和索引；`plan_region` 列出某帧区域所需的块，不读块载荷；`read_region` 只读、校验和解码这些块。NoData 由单独的每像素有效性掩码保留，近无损误差只约束有效样本。全缺失块省略压缩载荷。

这会增加瓦片头、索引和掩码开销，也会失去跨瓦片预测，不保证比单幅 JPEG-LS 更小。适用需求是多帧、局部读取、显式缺失值和按块校验；已有顺序 JPEG-LS 消费者可继续直接使用原库。完整职责与同输入证据见 [DIFFERENTIATION.md](docs/DIFFERENTIATION.md)。其中固定五组输入同时报告打开索引和查询成本，两个小图用例的首次读取字节高于普通 JLS；本项目据实保留这些结果。最新上游公开接口另按固定主线快照核查，不能把依赖 0.10.1 当作当前最新版本。

## 本地运行

使用 `python scripts/check_rc3.py` 可在 Windows x64 或 Linux x64 上运行完整主工程检查。Native 需要本机 C 工具链，Windows 请在带 Windows SDK 的 x64 MSVC 环境中执行。命令会核对编译器及标准库、检查格式、分别执行 Debug 和 Release 的全后端检查、构建与测试，再核对 `moon info`。使用已安装的相同工具链可加 `--moon-home SDK目录`。

```sh
python scripts/check_rc3.py
python scripts/test_archive_upstream.py --native
node scripts/test_bridge_exports.mjs
```

本地 RC3 复验中，主工程 JS、经典 Wasm、Wasm-GC 和 Native 在两种模式下均通过 156 项。上游 0.10.1 声明支持 JS、Wasm-GC 和 Native，三者的实际适配器测试在两种模式下均通过 8 项。经典 Wasm 覆盖通用核心。没有本机 C 工具链时可先运行 `python scripts/demo_regions.py` 体验 JS 和 Wasm-GC，完整矩阵见[公开 CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/workflows/check.yml)。[外部解码和连续查询](docs/ARCHIVE_UPSTREAM_VALIDATION.json) · [文件工具测试](docs/ARCHIVE_FILE_VALIDATION.json)

## 用真实文件归档和裁剪

文件工具接受 `u8`、`u16le` 或 `u16be` 原始像素。每帧尺寸和通道数相同，像素按行、通道交织；可另给每像素一个字节的 validity 文件，0 为缺失、1 为有效。所有通道共享该像素的有效性。

下面的例子会生成清单、三帧像素、掩码和查询列表。首次运行请确保输出路径不存在。再次运行可换用新的归档和结果文件名。

```sh
python examples/archive/make_demo.py
node scripts/archive.mjs pack work/archive-demo/manifest.json work/archive-demo/stack.mjar
node scripts/archive.mjs crop work/archive-demo/stack.mjar 1 14 10 12 9 work/archive-demo/region.json
node scripts/archive.mjs batch work/archive-demo/stack.mjar work/archive-demo/queries.json work/archive-demo/regions.jsonl
node scripts/archive.mjs summarize work/archive-demo/stack.mjar 0 0 0 96 64
node scripts/archive.mjs verify work/archive-demo/stack.mjar
node scripts/archive.mjs verify work/archive-demo/stack.mjar --batched 18176
```

`batch` 打开一次索引，按输入顺序写三行 JSONL。第一行应与上面的单次裁剪一致，第二行是全缺失区域，第三行是最后一帧的右下角。它逐请求释放输出，重复访问同一瓦片时会再次解码。文件工具的 [`ranges`、`temporal` 和 `subset`](docs/ARCHIVE_QUERIES.md) 可以直接使用上面生成的样例文件。需要在一次调用内合并瓦片的应用可用 [`Reader::read_regions`](docs/ARCHIVE_API.md#多个区域共用瓦片)，代价是同时保留所有区域的输出。

下例是另一份 manifest，描述两帧 512×256、MAXVAL=1000 的 10 位灰度数据，瓦片大小为 64×64。

```json
{
  "spec": {
    "width": 512, "height": 256, "channels": 1,
    "bits": 10, "maximum": 1000,
    "tile_width": 64, "tile_height": 64,
    "near": 0, "nodata": 65535
  },
  "metadata": {"unit": "counts"},
  "frames": [
    {"path": "frame0.u16le", "format": "u16le", "validity": "frame0.valid.u8"},
    {"path": "frame1.u16le", "format": "u16le", "validity": "frame1.valid.u8"}
  ]
}
```

路径相对 manifest 文件。将其保存为 `manifest.json`，并准备相应输入文件，再运行：

```sh
node scripts/archive.mjs pack manifest.json samples.mjar
node scripts/archive.mjs inspect samples.mjar
node scripts/archive.mjs crop samples.mjar 1 70 40 32 24 region.json
node scripts/archive.mjs verify samples.mjar
```

帧号从 0 开始。`crop` 输出整数样本、有效性、所选块数和读取统计。当前 CLI 的单次 JSON 裁剪上限为 4,194,304 个样本，通道计入总数。只需统计可用 `summarize`。目标文件必须不存在，普通失败会清理本次创建的输出。

`inspect` 只校验结构和索引。`verify` 还会解码每个非空瓦片。归档超过默认的单次 8,192 块限制时，用 `verify 输入文件 --batched 总样本预算` 进行整档校验。用 `--next 起始块号` 只验一批，结果中的 `reached_end` 表示这一批抵达尾部，`fully_verified` 表示本次操作覆盖整档。详见[命令示例和预算计算](docs/ARCHIVE_API.md#大归档分批校验)。

## 格式、接口和支持范围

- [归档格式 v1](docs/ARCHIVE_FORMAT.md)：`MJLSAR01` 头、独立 JPEG-LS 瓦片、CRC-32、56 字节索引项与尾部定位。它是本项目公开的自有容器格式，不是 JPEG-LS 标准的一部分。
- [归档 API](docs/ARCHIVE_API.md)：Writer、Source、Reader、区域预取计划、预算和失败语义。
- [十二月申报书](PROPOSAL.md) 和 [验收复现表](docs/DECEMBER_ACCEPTANCE.md) 列出三项承诺、本期新增功能和复核命令。

当前归档 profile 接受 2–16 位无符号编码样本、1–4 个同尺寸通道、同尺寸多帧、合法 MAXVAL 与 NEAR。NoData 输出值为 0…65535，可以超出有效编码样本的 MAXVAL；有效性由掩码决定，不能只比较数值。无效位置原来的任意填充值会被统一恢复为声明的 NoData，不承诺保存这些无效位置的原始垃圾值。

读取像素时，单个被选中的瓦片仍需完整 JPEG-LS 解码。`subset` 复制时只校验压缩载荷与掩码，完整地检查熵数据还需 `verify`。同步 `Source.read` 不直接等待浏览器网络；异步宿主可先用 `plan_region` 取得范围，完成预取后从缓存提供同步读。CRC-32 用于检测意外损坏，不是签名。当前不提供受损像素修复、原地追加/更新、每通道独立 NoData 或 TIFF/Zarr/DICOM 格式兼容。

## 历史编解码能力与来源

根目录原 JPEG-LS 实现保留为兼容接口与参考验证，不再将“纯 MoonBit、Wasm、完整 Part 1”作为新增归档层的独有贡献。其标准符合性和限制见 [基线记录](docs/BASELINE_ACCEPTANCE.md) 与 [BASELINE_API.md](docs/BASELINE_API.md)，历史报告对应其记录的源码指纹。

归档生产核心 1,900 行，既有兼容核心 5,814 行，共 7,714 行有效 `.mbt` 代码。另有上游适配器和宿主桥接模板，详见[分项统计](docs/ARCHIVE_SCOPE.json)。RC3 重新排版了模板，换行带来的计数变化不计作功能增量。统计剔除注释、空行、纯标点、测试、样例、依赖与生成副本。可运行 `python scripts/archive_scope.py` 复算。

原创归档代码适用 [BSD-3-Clause](LICENSE)。实际复用的上游保留 [完整 BSD 许可](LICENSES/moon_jpegls-BSD-3-Clause.txt)，旧 CharLS 来源保留[原许可](docs/CHARLS-LICENSE.md)。三份 MoonDLT 衍生脚本仍适用 [Apache-2.0](LICENSES/Apache-2.0.txt)，分发保留 [NOTICE](NOTICE) 与 [THIRD_PARTY.md](THIRD_PARTY.md)。项目没有把旧 C5 补丁当成运行归档扩展的前提，也未声称上游已经采纳该补丁。

统计依据最终标准格式化后的源码；换行会影响行数，代码行数只说明规模，不作为独立价值或功能增量的证明。
