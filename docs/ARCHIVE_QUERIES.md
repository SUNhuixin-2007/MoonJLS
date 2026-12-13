# 合并区间、观测变化与抽帧导出

MoonJLS Archive 0.6.0 继续读写 MJLSAR01 v1。三个操作共用已有索引和掩码。JPEG-LS 瓦片由固定的 `ZSY2221/moon_jpegls@0.10.1` 提供编解码。抽帧只搬运已经压缩的字节。

## 在三帧样例上运行

在仓库根目录运行。首次运行需要联网准备工具链和依赖，已存在的输出请改用新的文件名。第一条命令会生成原始帧及四份请求文件。

```sh
python examples/archive/make_demo.py
node scripts/archive.mjs pack work/archive-demo/manifest.json work/archive-demo/stack.mjar
node scripts/archive.mjs ranges work/archive-demo/stack.mjar work/archive-demo/ranges.json work/archive-demo/merged.jsonl
node scripts/archive.mjs temporal work/archive-demo/stack.mjar work/archive-demo/temporal.json work/archive-demo/changes.json
node scripts/archive.mjs subset work/archive-demo/stack.mjar work/archive-demo/subset.json work/archive-demo/part.mjar
node scripts/archive.mjs verify work/archive-demo/part.mjar
```

第一份结果有四行，末行重复第一行的查询。四个窗口共选中六个不同的块，其中五块需要解码。第二份结果有 108 个像素的观测记录。最后一份归档按原始帧 2、0 的次序排列，共八块。复制过程解码零块，单独执行全量校验时解码八块。

## 何时使用哪种读取

| 场景 | 接口 | 资源与返回值 |
| --- | --- | --- |
| 少量请求，逐项处理即可 | `read_region` 或 CLI `batch` | 开档一次，逐区释放，重复瓦片会重复解码 |
| 多窗口有交集 | `read_regions` | 每个命中瓦片最多解码一次，同时保留所有输出 |
| 宿主按请求收费或有固定延迟 | `plan_ranges` 和 `read_regions_coalesced`，CLI `ranges` | 在共用瓦片的基础上合并相邻字节区间，并返回传输量与额外读取字节数 |
| 同一区域的多帧变化 | `temporal_region` 和 `stream_temporal_region` | 以空间块为单位合并观测，不必同时保留全部帧 |
| 筛选帧并打包原始压缩块 | `copy_subset` | 重建头、索引和尾部，保留选中块的原始 JPEG-LS 与掩码 |

### 多窗口与 HTTP

`ranges.json` 的最小形式为含有非空 `queries` 数组的对象。以下例子开启了可选的间隙读取。

```json
{
  "queries": [
    {"frame":1,"region":{"x":1,"y":1,"width":8,"height":8}},
    {"frame":1,"region":{"x":34,"y":1,"width":6,"height":8}}
  ],
  "policy":{"max_range_bytes":1048576,"max_gap_bytes":256,"max_overread_bytes":512,"max_ranges":100}
}
```

默认单段上限 1 MiB，最多 16,384 段，间隙与额外读取预算均为零。策略按偏移递增处理，只有能省下至少一次请求且两个预算均允许时才跨过间隙。大瓦片可以分段。间隙内的数据不参与解码和校验。CLI 的单段硬上限为 16 MiB。查询清单限 1 MiB、1 至 1,024 个窗口，帧号和坐标等索引字段使用非负十进制整数。输出、交集次数和唯一解码工作量均在读取载荷前检查。本地文件工具的 `crop` 和 `batch`、`ranges` 都以 4,194,304 个输出样本为上限，多窗口按所有输出之和计算。

`stats.range_reads` 是合并区间前的逻辑字段读取次数。每行的统计是单独读取该区域的成本。汇总中 `plan.ranges` 列出物理载荷请求，`fetched_bytes = payload_bytes + overread_bytes`。CLI 的 `host_reads` 和 `host_read_bytes` 还包括开档时的头、尾、元数据及完整索引，不计 HTTP 报头和查询文件。

`ranges` 的第一个路径也可使用固定对象的 HTTP(S) URL。Node 宿主先请求 64 字节头，再按 MoonBit 的开档请求获取其他结构。它在缓存中重放无副作用的规划过程，待 MoonBit 完成检查后按计划预取载荷，最后用同一份缓存读取和解码。整个过程中不向服务端上传图像。示例通过本地回环测试复现，无需自备云服务。

```sh
python scripts/test_archive_http.py
```

服务端必须返回准确的 206、Content-Range 和稳定的强 ETag。首次响应后每次请求均带 If-Match。拒绝重定向、压缩传输编码、返回整档、对象变化、长度不符及短读。每次请求最长 15 秒，取数总时间上限 120 秒。含开档最多 1,024 次 GET、64 MiB 响应体。该限制不包含解码与 JSON 序列化所用的工作内存。此宿主不提供云存储签名、自动重试或浏览器 UI。

### 时序与误差

```json
{"frames":[0,1,2],"region":{"x":14,"y":10,"width":12,"height":9}}
```

帧号必须严格递增。只统计掩码有效的重建样本，像素值等于 NoData 时仍以掩码为准。`counts`、`first_frames`、`last_frames` 按行优先逐像素排列。其余数组按像素和通道交织，`sums` 用十进制字符串保存 UInt64。没有有效观测时帧号为 −1，和为 0，最值与端点填 NoData。有效观测不足两次时 `changes` 对应项为 null。

设首末重建值为 a、b，误差上限为 N，最大合法值为 M。每个端点的源值区间为 [max(0, v−N), min(M, v+N)]。在编码端满足 NEAR 的条件下，原始末值减首值落入以下闭区间。

```text
delta = b - a
lower = max(0, b - N) - min(M, a + N)
upper = min(M, b + N) - max(0, a - N)
```

下界大于零才能确认增加，上界小于零才能确认减少。包含零时无法据此判断变化方向。首末样本来自各自第一个和最后一个有效帧，可能与请求列表两端不同。

每像素预算为 `3 + 6 × channels` 个 32 位存储槽，CLI 上限 4,194,304 个槽。流式 API 将输出预算应用到每个交付块，仍预检整次查询的瓦片数和解码工作量。回调返回 false 提前结束，调用者应检查 `completed`。

### 直接复制压缩块

```json
{"frames":[2,0],"region":{"x":16,"y":16,"width":32,"height":32}}
```

帧号不可重复，输出按指定顺序重新编号。省略 `region` 表示全幅。四边必须落在瓦片边界或原始图像边缘。重排会使旧的时间戳、地理坐标或帧名失效，因此默认清空元数据。调用者可以用 `metadata_hex` 提供新的不透明字节串。

复制逐块核对载荷 CRC 和掩码结构，不执行 JPEG-LS 解码或重编码。完整的熵数据核验请在新档上另行运行 `verify`。超过单次工作量上限时，0.7.0 可用[分批校验](ARCHIVE_API.md#大归档分批校验)。MoonBit 调用方须在异常时丢弃部分输出，CLI 独占创建并在普通失败时删除本次输出。接口和错误行为见[消费项目测试](../integrations/zsy_archive/smoke/smoke_test.mbt.template)。

## 同输入实测

- [真实 HTTP 请求记录](ARCHIVE_HTTP.json)使用三帧合成原始文件和本机回环服务。三个窗口从 9 次瓦片解码降为 6 次。12 个逻辑载荷字段合并为 2 次 GET，另有 5 次开档。26,563 字节文件共传输 5,736 字节响应体。每个区间都用 Python 独立解析索引复核，未推算公网时延。
- [公开图像验证](PUBLIC_QUERIES.json)使用与[无损对照](PUBLIC_DATA.md)相同的三张 NASA/SDO 预览图，在 RGB 上设置模拟缺测和 NEAR=3。六个窗口从逐区的 26 次文件读取降为 12 次，字节从 49,694 降为 46,445。另对 768 个像素检查时序结果，1,944 个可比较通道的源值差均落在报告区间。抽取两帧后，8 个瓦片的 23,568 字节载荷逐字节一致。
- 复现公开图像时按[数据准备说明](PUBLIC_DATA.md#复现)安装 Pillow，再执行 `python scripts/verify_public_queries.py`。已有缓存时可加 `--cache-only`。来源署名为 Courtesy of NASA/SDO and the AIA, EVE, and HMI science teams. 原始图片不随库发布。
