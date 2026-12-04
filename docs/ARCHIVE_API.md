# MoonJLS Archive 调用与文件接口

`archive/` 是归档核心，使用 MoonBit builtins，不依赖根目录旧 codec。实际 JPEG-LS 消费者以注册表 `ZSY2221/moon_jpegls@0.10.1` 为底层。固定上游适配、模块配置与 JS 导出模板见 [`integrations/zsy_archive/`](../integrations/zsy_archive/)，准备与验证脚本在 ignored work 中建立隔离消费者并核对复制的归档源码摘要。

实际适配的平台范围与通用核心分开：`archive/` 在经典 Wasm、Wasm-GC、JS 各21/21通过；`integrations/zsy_archive/smoke` 的纯MoonBit真实依赖消费在Wasm-GC、JS各2/2通过。固定0.10.1包的支持目标为 `+native+wasm-gc+js`，经典Wasm依赖图拒绝，记录 `NOT_SUPPORTED_BY_DEPENDENCY`，未修改对方manifest绕过限制。native未执行本轮运行测试。核心可插入其他Codec，但这不等于当前适配已支持其他目标。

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

消费者模块为 `SHX-ai-nb/moonjls_archive_consumer`，其 `moon.mod` 声明固定上游依赖。源码验证脚本将归档源码复制到 `work/archive-upstream-consumer`，保留摘要并运行模板。使用已打包的归档核心时，添加 `SHX-ai-nb/moonjls@0.3.0` 后导入 `SHX-ai-nb/moonjls/archive`。真实适配器还需添加固定上游依赖，并将适配模板中的 `@store` 导入指向这个归档包。 [Mooncakes 包页面](https://mooncakes.io/docs/SHX-ai-nb/moonjls)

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

按 `spec.tile_info(i)` 的 frame/瓦片行列顺序调用 push。每次 values 长度必须为该块真实 width×height×channels，valid 长度为 width×height。有效输入必须处于 MAXVAL；缺失位置替换为零后交给 codec，其原始任意填充值不参与误差核查。Writer 复制输入与掩码，回调不能改写正在核查的原值。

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
Reader::verify(codec)
```

open 只读取固定头、metadata CRC/metadata、固定尾和完整索引。读取回调必须精确返回请求长度，短读报错。分配索引前核查数量、字节预算和文件边界；随后核查校验、canonical 几何及无间隙的载荷范围。它不证明所有块熵数据有效。

frame 从零开始。Region 必须是帧内非空矩形。plan_region 先检查输出样本、查询块数和工作样本预算，再返回相交块条目；不读取任何块载荷。read_region 复用同一计划，只读所选 JLS/掩码、核对 CRC、调用 codec，然后复制 ROI 交集。返回值包含整数样本与独立有效性；全缺失块直接填 nodata，无载荷读也无解码调用。

open_stats 与 Block.stats 分开：前者为打开头/索引所花的范围读与字节，后者为本次查询块的成本。`compressed_bytes` 在 open_stats 中统计结构读取，在查询 stats 中统计所选载荷；比较实际文件 I/O 时应将所需的打开成本同时纳入。tiles_selected 包含全缺失块，tiles_decoded 不包含它们，decoded_samples 记录实际交 codec 的块样本数量，不能等同于最终 ROI 样本数。

verify 遍历并解码所有非空块，但不物化整帧；它仍受到 max_query_tiles 和 max_query_work_samples 控制。大归档超过默认全量工作预算时，需要明确调整预算或分区校验，而不是悄悄绕过限制。

## 异步范围来源

Source 是同步回调，不能直接等待 fetch。异步宿主可先取得头、尾和索引使 Reader 可打开，再用 plan_region 取得所需条目，完成异步范围获取后从缓存满足 read_region。该调用模型没有实现网络重试、HTTP Range 服务或云存储鉴权，不能把它写成已经完成的浏览器上传下载产品。

## Limits

| 字段 | 默认值 | 对应约束 |
| --- | --- | --- |
| max_tiles | 262144 | 总索引项数 |
| max_index_bytes | 16777216 | 索引字节 |
| max_metadata_bytes | 1048576 | metadata 字节 |
| max_tile_samples | 4194304 | 单块解码样本，包含通道 |
| max_tile_bytes | 16777216 | 单块 JLS 与编码掩码合计 |
| max_output_samples | 67108864 | 单次 ROI 输出样本，包含通道 |
| max_query_tiles | 8192 | 一次区域/verify 的块数 |
| max_query_work_samples | 268435456 | 一次实际块解码样本工作量 |
| max_archive_bytes | 1099511627776 | 归档字节，1 TiB 的部署上限表示 |

这些是逻辑预算，不是整个进程精确峰值内存保证。索引驻留；查询内存与输出 ROI、一个被处理瓦片规模和 codec 工作区有关；Writer 默认核验会同时持有输入副本、编码字节及重建数组。JSON 文件接口另有序列化成本。可按设备调低预算，但所有字段仍须满足受检索引范围。

## 文件 CLI

```sh
node scripts/archive.mjs pack manifest.json output.mjar
node scripts/archive.mjs inspect output.mjar
node scripts/archive.mjs crop output.mjar 0 20 30 64 48 region.json
node scripts/archive.mjs verify output.mjar
```

manifest 包含 spec、metadata 对象和 frames 数组。每项 frame 需要 path，可选 format（u8/u16le/u16be）和 validity（每像素 0/1 字节文件）。相对路径按 manifest 所在目录解释，文件大小必须与几何一致；非法 validity 值拒绝。全通道共用同一像素有效性。

pack 按瓦片源行读取 raw 数据；不要求整帧源数组。crop 输出 JSON 会物化 ROI。目标使用独占创建，已有文件不覆盖，普通失败删除本次创建的输出；意外终止可能留下缺少合法尾部的部分文件，Reader 会拒绝它。输入尺寸或修改时间在操作中改变也报错。

当前 profile 是同尺寸多帧无符号数据。被选中的单块仍需完整 JPEG-LS 解码；CRC 只检测意外损坏，不恢复坏像素。输入已损坏但未查询的块不自动被发现，全量检测需显式 verify。
