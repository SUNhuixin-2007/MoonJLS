# MoonJLS Archive 调用与文件接口

`archive/` 是归档核心，使用 MoonBit builtins，不依赖根目录旧 codec。实际 JPEG-LS 消费者以注册表 `ZSY2221/moon_jpegls@0.10.1` 为底层。固定上游适配、模块配置与 JS 导出模板见 [`integrations/zsy_archive/`](../integrations/zsy_archive/)，准备与验证脚本在不纳入 Git 的 `work/` 中建立隔离消费者并核对复制的归档源码摘要。

通用归档核心支持经典 Wasm、Wasm-GC、JS 和 native。固定上游清单只声明 native、Wasm-GC、JS。真实依赖的测试目标和运行结果分别见 [本地报告](ARCHIVE_UPSTREAM_VALIDATION.json) 与 [Linux CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/workflows/check.yml)。经典 Wasm 只验证通用核心。

## 0.6.0 的三种工作流

[合并区间、观测变化与抽帧导出](ARCHIVE_QUERIES.md)包含完整命令、JSON 格式、资源上限、误差计算和真实输入结果。MoonBit 入口为 `plan_ranges`、`read_regions_coalesced`、`temporal_region`、`stream_temporal_region` 与 `copy_subset`。可运行的完整调用见[消费方测试](../integrations/zsy_archive/smoke/smoke_test.mbt.template)。

## 数据模型

| 类型 | 用途 |
| --- | --- |
| Spec | 同尺寸多帧的宽高、通道、编码精度、MAXVAL/NEAR、瓦片尺寸、nodata 和不透明 metadata |
| TileInfo | 某一 canonical 瓦片的序号、帧、像素原点、真实边缘尺寸及编码参数 |
| Codec | 名称及 encode/decode 函数，负责 JPEG-LS 标准载荷及返回样本 |
| Source | UInt64 size 与精确 `(offset: UInt64, length: Int) -> Bytes` 读取回调 |
| Writer | 顺序瓦片生产器与尾索引发布 |
| Reader | 已检查的归档结构、索引、区域计划和载荷读取 |
| Block | ROI 的 width/height/channels、values、每像素 valid 及本次查询 stats |
| ReadStats | 实际 range_reads、tiles_selected、tiles_decoded、compressed_bytes、decoded_samples |

Spec 的 channels 为 1…4，所有帧同尺寸，每像素通道交织。valid 为每像素状态，不是每通道状态。nodata 允许 0…65535，即使高于 MAXVAL 也可以用于无效输出；有效性不能从值是否等于 nodata 推断。无效位置的任意源数值会被忽略，输出统一恢复声明值。

## 实际上游消费者

```sh
python scripts/test_archive_upstream.py --prepare-only
python scripts/test_archive_upstream.py
```

消费者模块为 `SHX-ai-nb/moonjls_archive_consumer`，其 `moon.mod` 声明固定上游依赖。源码验证脚本将归档源码复制到 `work/archive-upstream-consumer`，保留摘要并运行模板。使用已打包的归档核心时，添加 `SHX-ai-nb/moonjls@0.7.0` 后导入 `SHX-ai-nb/moonjls/archive`。真实适配器还需添加固定上游依赖，并将适配模板中的 `@store` 导入指向这个归档包。 [Mooncakes 包页面](https://mooncakes.io/docs/SHX-ai-nb/moonjls)

接入自己的项目时，在模块根目录运行 `moon add SHX-ai-nb/moonjls@0.7.0` 和 `moon add ZSY2221/moon_jpegls@0.10.1`。在工程内创建 `adapter/`，将随包 [codec.mbt.template](../integrations/zsy_archive/adapter/codec.mbt.template) 保存为 `adapter/codec.mbt`，在 `adapter/moon.pkg` 写入以下导入。

```moonbit
import {
  "ZSY2221/moon_jpegls/core" @codec,
  "SHX-ai-nb/moonjls/archive" @store,
}
```

若以下示例仅在黑盒测试中使用，请在使用方的 import 块后加 `for "test"`，以免生产包报告未使用的导入。在使用方包中导入 `"SHX-ai-nb/moonjls/archive" @store` 和自己模块下的 `adapter` 包并取别名 `@adapter`。可以运行 `python scripts/check_archive_consumer.py --version 0.7.0` 独立复现正式包消费。脚本从发行物取出适配器并检查安装来源。

下面示例使用该消费者中的 `@store` 和 `@adapter` 包别名。它可说明完整组合，`pack` 本身会物化整个小归档；大文件使用后述 Writer。

```moonbit
let spec : @store.Spec = {
  width: 4, height: 3, frames: 2, channels: 1,
  bits: 8, maximum: 255, tile_width: 2, tile_height: 2,
  near: 0, nodata: 65535, metadata: b"{}",
}
let codec = @adapter.codec()
let bytes = @store.pack(spec, codec, info => {
  let values = Array::makei(info.sample_count(), i => {
    info.frame * 40 + (info.y + i / info.width) * 4 + info.x + i % info.width
  })
  (values, Array::make(info.pixel_count(), true))
})
let reader = @store.Reader::from_bytes(bytes)
let area : @store.Region = { x: 1, y: 1, width: 2, height: 2 }
let result = reader.read_region(1, area, codec)
assert_eq(result.values, [45, 46, 49, 50])
```

API 可以抛出 ArchiveError，调用方需要设置自己的错误边界。Codec 回调是宿主受信任扩展点；库核验收到的大小和样本域，但不能限制恶意回调内部如何分配内存。

## 顺序写入

```text
Writer::new(spec, codec, sink, limits~, verify_on_write~ = true)
Writer::push(values, valid)
Writer::finish()
Writer::tiles_written()
Writer::bytes_written()
```

按 `spec.tile_info(i)` 的 frame/瓦片行列顺序调用 push。每次 values 长度必须为该块真实 width×height×channels，valid 长度为 width×height。有效输入必须处于 MAXVAL；缺失位置替换为零后交给 codec，其原始任意填充值不参与误差核查。Writer 向编码器传入单独的工作数组。打开写后核验时，另保留输入和有效性快照，回调不能改写核验依据。

默认 verify_on_write=true：每个非全缺失块编码后立即解码，核对完整数量、数值域，以及有效位置的误差不超过 NEAR。这会增加编码路径的校验成本。将其关闭属于宿主对编码器的信任选择，不能据此宣称 Writer 当次独立验证了误差界。全缺失块不调用 codec，也不写 JLS 或掩码字节。

sink 收到顺序字节块，事务和文件生命周期由宿主负责。Writer 预留最终索引和尾的空间，全部块接收成功后才 finish。缺块、回调失败、预算不足使当前写入失败并拒绝继续；重复 finish 和在回调中重入同一 Writer 也被拒绝。库不自动修复或删除宿主已经写出的字节。

`pack(spec,codec,tile_at,...) -> Bytes` 是内存便捷函数，完整输出受数组索引容量限制；它不等价于大文件顺序 sink 的内存行为。

## 打开、规划和裁剪

```text
Reader::open(source, limits~)
Reader::from_bytes(bytes, limits~)
Reader::spec()
Reader::entries()       // 返回索引数组副本
Reader::open_stats()
Reader::plan_region(frame, region)
Reader::read_region(frame, region, codec)
Reader::plan_regions(requests)
Reader::read_regions(requests, codec)
Reader::stream_region(frame, region, codec, visit)
Reader::summarize_region(frame, region, codec)
Reader::verify(codec)
```

open 只读取固定头、metadata CRC/metadata、固定尾和完整索引。读取回调必须精确返回请求长度，短读报错。分配索引前核查数量、字节预算和文件边界；随后核查校验、canonical 几何及无间隙的载荷范围。它不证明所有块熵数据有效。

frame 从零开始。Region 必须是帧内非空矩形。plan_region 先检查输出样本、查询块数和工作样本预算，再返回相交块条目；不读取任何块载荷。read_region 复用同一计划，只读所选 JLS/掩码、核对 CRC、调用 codec，然后复制 ROI 交集。返回值包含整数样本与独立有效性；全缺失块直接填 nodata，无载荷读也无解码调用。

open_stats 与 Block.stats 分开：前者为打开头/索引所花的范围读与字节，后者为本次查询块的成本。`compressed_bytes` 在 open_stats 中统计结构读取，在查询 stats 中统计所选载荷；比较实际文件 I/O 时应将所需的打开成本同时纳入。tiles_selected 包含全缺失块，tiles_decoded 不包含它们，decoded_samples 记录实际交 codec 的块样本数量，不能等同于最终 ROI 样本数。

`verify(codec)` 在一批内校验全部瓦片，不分配整帧。若总数超出 `max_query_tiles` 或解码样本超过 `max_query_work_samples`，读取第一块载荷前即报错。

## 大归档分批校验

以下三种方法和命令行选项从 0.7.0 开始提供。块序号从 0 开始，按帧号、块行、块列递增。每次校验都检查所选载荷的 CRC、掩码和可解码性。全缺失块计入选中块数，解码工作量为零。部分缺失块仍须解码全部通道和全部位置。

| 方法 | 用途 | 结果 |
| --- | --- | --- |
| `verify_tiles(first, count, codec)` | 精确复查一段。数量必须为正，整个区间必须在档内且能装入一批 | `ReadStats`，越界或超预算则整段失败 |
| `verify_next(first, codec)` | 从指定序号起，同时按块数和解码预算取能容纳的最长连续区间 | `VerificationBatch` 含 `first`、`next`、`total`、`stats`、`completed` |
| `verify_batched(codec, max_total_samples=预算)` | 一次调用检查整档。先对索引预检每块和累计预算，再按批遍历 | `(ReadStats, Int)` 返回累计统计与批数。解码预算是 UInt64 样本数 |

`verify_next` 成功覆盖半开区间 `[first, next)`，下一次从 `next` 开始。`completed` 只表示该批到达末尾。跨调用声称完整覆盖，须确保输入版本不变、从 0 开始并连续成功到末尾。若首块就超出预算，调用直接报错，不会返回停在原位的游标。失败时保留原错误类别并附上块号、帧号和左上角坐标。

若业务需要一次性确认整个文件，优先使用 `verify_batched`。默认单批最多 8,192 块、268,435,456 个解码样本。累计预算可按可信的帧数 × 宽 × 高 × 通道数设定上限。实际扣除的是每个非全缺失块的样本数，边缘块按真实尺寸计算。总预算不足时已读取头、尾、元数据和索引，未读取瓦片载荷。

按 [README 文件示例](../README.md#用真实文件归档和裁剪)准备 `stack.mjar`，执行下列命令。

```sh
node scripts/archive.mjs verify work/archive-demo/stack.mjar --tiles 0 1
node scripts/archive.mjs verify work/archive-demo/stack.mjar --next 48
node scripts/archive.mjs verify work/archive-demo/stack.mjar --batched 18176
```

该三帧样例有 72 块，每块 16 × 16 个单通道样本。第一块全缺失，第一条命令解码 0 块。第二条命令仅核验最后 24 块，`reached_end=true` 且 `fully_verified=false`。第三条命令实际解码 71 × 256 = 18,176 个样本，`fully_verified=true`。预算改为 18,175 时整档检查失败。CLI 每次运行重新打开文件，`host_read_bytes` 包含开档成本。多次运行 `--next` 时应自行固定文件版本。

[8,193 块回归](../scripts/test_archive_verification.py)使用真实编码的单像素载荷和独立构建的稀疏索引，覆盖两批之间的边界、尾块损坏、零工作量和 UInt64 参数范围。

## 多个区域共用瓦片

在同一个 Reader 上，多次 `read_region` 会复用索引。若已知道一批查询，`read_regions` 还能合并重复相交的瓦片。下面沿用上文的 4×3 双帧归档。

```moonbit
let queries : Array[@store.RegionRequest] = [
  { frame: 1, region: { x: 0, y: 0, width: 2, height: 2 } },
  { frame: 1, region: { x: 1, y: 1, width: 1, height: 1 } },
]
let tiles = reader.plan_regions(queries)
let batch = reader.read_regions(queries, codec)
assert_eq(tiles.length(), 1)
assert_eq(batch.stats.tiles_decoded, 1)
assert_eq(batch.blocks[0].values, [40, 41, 44, 45])
assert_eq(batch.blocks[1].values, [45])
```

- 计划由帧号及瓦片在帧中的位置确定。按文件顺序列出唯一索引项，含零长度的全缺失块。规划期间不读取载荷。不同帧的同一坐标对应不同瓦片。
- 请求列表必须非空。校验全部矩形后才读载荷。`max_output_samples` 按所有输出的样本数求和，`max_query_tiles` 统计合并前的相交次数，`max_query_work_samples` 只计唯一非空瓦片的解码样本。重复请求仍有输出和计划开销。
- 解码一块后复制到所有相交输出，随后释放该块。所有输出按原请求顺序保留，重复请求之间不共享可变数组。无跨调用缓存。任一所选载荷损坏时整次调用抛错，不返回部分结果。
- `batch.stats` 是去重后的载荷读取总成本。各 `block.stats` 按该块若单独查询时的成本记录，不能相加当作批次实际成本。需另加一次 `open_stats()` 才得到首次使用的总成本。
- 内部索引数组为私有。读者通过 `entries()` 获取副本，写入进度通过 `tiles_written()` 读取。若只想查看涉及的块，使用规划方法可免去复制整个索引。

[完整可运行示例](../integrations/zsy_archive/cmd/regions/main.mbt.template)通过 `python scripts/demo_regions.py` 执行，包含实际的 JPEG-LS、跨帧边界、缺失值以及独立的范围计数。

## 大区域逐块读取与统计

以下代码沿用开头的 4×3 双帧示例。输出坐标为从零开始的帧内绝对坐标。首次回调返回 false，后续块不会被读取。

```moonbit
let first = reader.stream_region(1, area, codec, (rect, block) => {
  println(rect.x)
  println(block.values[0])
  false
})
assert_false(first.completed)
assert_eq(first.output_samples, 1UL)
let summary = reader.summarize_region(1, area, codec)
let band = summary.bands[0]
assert_eq(summary.valid_pixels, 4UL)
assert_eq(band.sum, 190UL)
assert_eq(band.frequency(45), 1UL)
assert_eq(band.percentile(50), Some(46))
assert_eq(band.percentile(95), Some(50))
```

`stream_region` 在读取第一块载荷前核对整个请求的瓦片数与解码工作预算。输出上限按单个交集计算，常规 `read_region` 则按整个窗口计算。每次按瓦片行优先顺序交付一个裁好的独立 Block。调用者可以保留它，但保留所有块会抵消流式访问的内存收益。回调返回 true 继续，返回 false 停止，抛出 ArchiveError 则立即传播。已执行的回调不会撤销。要原子写出，请先写临时文件并在 completed 为真后提交。

返回的 `StreamResult` 记录实际交付的样本数（含缺失和通道）以及已处理瓦片的读取统计。最后一块返回 false 也算完整交付。全缺失块仍交付填好的 NoData 和掩码。相同请求下，`summarize_region` 只需将这种交集的面积计入缺失像素，无需创建占位数组。测试用稀疏索引覆盖超过 2³² 个像素的窗口。

统计使用解码重建值，近无损输入的结果可能与原始像素统计不同。每通道最多 `MAXVAL + 1` 个 UInt64 计数器。每个 BandSummary 的 `count`、`sum`、`minimum`、`maximum` 和 `frequency(value)` 只考虑有效位置。越界值的频数为零，求和超出 UInt64 则抛出 Limit。分位数参数 p 是 0 至 100 的整数，p=0 取最小值，其余取有序序列第 ⌈有效像素数 × p / 100⌉ 项，从 1 开始计。空分布的极值与分位数均为 None，合计为零。统计失败时不返回部分摘要。

## 异步范围来源

Source 是同步回调，不能直接等待 fetch。异步宿主可先取得头、尾和索引使 Reader 可打开，再用 plan_region 取得所需条目，完成异步范围获取后从缓存满足 read_region。[Node HTTP 宿主](../scripts/archive_http.mjs)已通过强 ETag 条件请求实现合并预取。网络重试、对象存储鉴权和浏览器界面留给应用层。

## Limits

| 字段 | 默认值 | 对应约束 |
| --- | --- | --- |
| max_tiles | 262144 | 总索引项数 |
| max_index_bytes | 16777216 | 索引字节 |
| max_metadata_bytes | 1048576 | metadata 字节 |
| max_tile_samples | 4194304 | 单块解码样本，包含通道 |
| max_tile_bytes | 16777216 | 单块 JLS 与编码掩码合计 |
| max_output_samples | 67108864 | 单次 ROI 输出样本，包含通道 |
| max_query_tiles | 8192 | 一次区域查询或单批校验的块数 |
| max_query_work_samples | 268435456 | 一次实际块解码样本工作量 |
| max_archive_bytes | 1099511627776 | 归档字节，1 TiB 的部署上限表示 |

这些是逻辑预算，不是整个进程精确峰值内存保证。索引驻留；查询内存与输出 ROI、一个被处理瓦片规模和 codec 工作区有关；Writer 默认核验会同时持有输入副本、编码字节及重建数组。JSON 文件接口另有序列化成本。可按设备调低预算，但所有字段仍须满足受检索引范围。

## 文件 CLI

```sh
node scripts/archive.mjs pack manifest.json output.mjar
node scripts/archive.mjs inspect output.mjar
node scripts/archive.mjs summarize output.mjar 0 20 30 64 48
node scripts/archive.mjs crop output.mjar 0 20 30 64 48 region.json
node scripts/archive.mjs batch output.mjar queries.json results.jsonl
node scripts/archive.mjs verify output.mjar
```

`queries.json` 是 UTF-8 JSON 数组，例如以下两项。

```json
[
  {"frame":0,"region":{"x":1,"y":1,"width":2,"height":2}},
  {"frame":1,"region":{"x":1,"y":1,"width":2,"height":2}}
]
```

文件 `batch` 使用同一 Reader 逐项执行 `read_region`，适合顺序消费。查询清单上限 1 MiB，1 至 1,024 项，累计输出至多 4,194,304 个样本，累计选中至多 8,192 块，累计解码至多 268,435,456 个样本。全部检查通过后才开始载荷读取。每行包含序号、帧号、坐标、尺寸、通道、样本、有效性及该次统计。命令行汇总另列开档与全部查询。后续请求失败时删除本次创建的结果文件。合并重复瓦片可用 MoonBit 的 `read_regions`，需要合并物理读取时用 `read_regions_coalesced` 或 CLI `ranges`。

`summarize` 和 `crop` 接受同样的帧号、原点、宽高。统计结果写到标准输出，不需要文件名。`bands` 中的 min、max、p50、p95 是整数或 null。valid_pixels、missing_pixels 和每通道 sum 用十进制字符串保留 UInt64 精度。open_stats 和 stats 分别记录开档和查询成本。

`pack` 清单使用 UTF-8，大小不超过 1 MiB。顶层字段为 `spec`、`frames` 和可选的 `metadata`。要求非空的帧数组，若另给 `spec.frames`，须与实际长度一致。几何字段使用非负十进制整数字面量，拒绝浮点数和指数写法。清单结构中的未知字段、重复键、非法 UTF-8 和过深嵌套都会被拒绝。自定义属性放在 `metadata` 中。数值词法按原值保留，长整数不会先转换成 JavaScript Number。读取端也应选用能保留整数精度的解析器。

每帧需要 `path`，可选 `format`（`u8`、`u16le`、`u16be`，默认 `u16le`）和 `validity`（每像素一字节，0 或 1）。相对路径按清单所在目录解释，文件大小必须与几何一致。全通道共用同一像素有效性。

`pack` 预检所有输入路径，按帧打开当前像素文件和可选掩码，按瓦片源行取样。切到下一帧前关闭上一帧。打开、关闭和完成时复查文件标识、大小和时间戳。该检查能发现常见的并发改动，调用方仍需保证源文件稳定。

0.7.0 CLI 为 `crop` 的 JSON 输出设置 4,194,304 个样本的上限，按宽 × 高 × 通道数计算。超过上限可拆成多个窗口，或使用 MoonBit `stream_region`。只需统计时可用 `summarize`。目标文件独占创建，普通失败会删除本次创建的输出，已有文件不覆盖。若写入中断，缺少合法尾部的归档将被 Reader 拒绝。

当前 profile 是同尺寸多帧无符号数据。被选中的单块仍需完整 JPEG-LS 解码；CRC 只检测意外损坏，不恢复坏像素。输入已损坏但未查询的块不自动被发现，全量检测需显式 verify。
