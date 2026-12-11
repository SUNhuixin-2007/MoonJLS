# MJLSAR01 归档格式 v1

本文是 MoonJLS Archive 自有容器的公开格式说明，对应 `archive/format.mbt`。它不扩展或替换 ITU-T T.87；各非空瓦片载荷仍是独立标准 JPEG-LS 图像。文件扩展名示例为 `.mjar`。v1 不提供 TIFF、Zarr 或 DICOM 互换声明。

所有定长整数均为**大端无符号整数**。格式中的 32 位字段在当前实现中还须满足受检 Int 索引和部署预算。文件偏移、文件长度、索引偏移与索引长度使用 UInt64。拒绝未知版本、非零保留字段、未知 codec 或掩码类型，不静默猜测。

## 文件排列

```text
64-byte header
4-byte metadata CRC32
metadata bytes
(tile JPEG-LS bytes, encoded validity bytes) × tile count
56-byte index entry × tile count
40-byte footer
```

metadata 可为空，4 字节 CRC 字段仍存在。没有瓦片内附加记录头，没有任意块间填充。头和索引声明的全部范围须与文件长度精确一致；不接受尾随字节。

## 64 字节头

| 字节偏移 | 大小 | 字段 | v1 规则 |
| --- | --- | --- | --- |
| 0 | 8 | magic | ASCII `MJLSAR01` |
| 8 | 2 | version | 1 |
| 10 | 2 | flags | 0 |
| 12 | 4 | header_size | 64 |
| 16 | 4 | width | 正全帧宽度 |
| 20 | 4 | height | 正全帧高度 |
| 24 | 4 | frames | 正帧数，各帧同尺寸和通道布局 |
| 28 | 2 | channels | 1…4，像素内通道交织 |
| 30 | 2 | bits | 2…16，JPEG-LS 编码样本精度 |
| 32 | 4 | maximum | 1…2^bits−1，实际编码 MAXVAL |
| 36 | 4 | tile_width | 1…65535 |
| 40 | 4 | tile_height | 1…65535 |
| 44 | 2 | near | 0…min(255, floor(maximum/2)) |
| 46 | 2 | reserved | 0 |
| 48 | 4 | nodata | 0…65535，可大于编码 MAXVAL |
| 52 | 4 | codec_id | 1：JPEG-LS 瓦片 |
| 56 | 4 | metadata_length | 后续 metadata 的字节数，不含 CRC 字段 |
| 60 | 4 | header_crc32 | 头前 60 字节的 IEEE CRC-32 |

metadata 的 CRC 位于偏移 64，覆盖从偏移 68 开始的 metadata 原始字节。核心把 metadata 当作不透明 Bytes；命令行工具用 UTF-8 JSON 保存 manifest 的 metadata 对象。核心不检查单位、设备或校准信息的业务含义。

## 瓦片顺序与尺寸

```text
columns   = ceil(width / tile_width)
rows      = ceil(height / tile_height)
per_frame = columns × rows
count     = frames × per_frame
```

索引从零开始，顺序为 frame、瓦片行、瓦片列。第 i 项的帧号是 `i / per_frame`，帧内行列由余数求得；x、y 是该块在帧中的像素原点。右边界和下边界瓦片按剩余真实尺寸缩小，不向归档输出补上不存在的原始像素。

瓦片普通样本在其自身宽高内按行、像素内通道交织；validity 每像素一个状态，所有通道共享。有效样本必须处于 0…MAXVAL。无效位置在编码前屏蔽为零，读取时按掩码恢复为 nodata；无效位置原来的任意填充内容不被保留。

除全缺失块外，每个瓦片 JLS 的尺寸、精度、通道数、MAXVAL、NEAR 必须与声明一致，使用 Pt=0、无映射表、同尺寸分量。通道按 JPEG-LS 帧头中的分量顺序排列，可以使用非连续分量 ID，扫描出现的先后不改变通道顺序。实际上游适配器核对这些属性，避免从一个不相关的 JLS 静默得到错误栅格。`NEAR=0` 保证有效原值；NEAR>0 的有效样本绝对误差不超过声明值。任意合法数值即使等于 nodata，仍由 validity=true 与缺失身份区分。

## 有效性编码

| mask_kind | 含义 | JPEG-LS 长度 | 掩码载荷 |
| --- | --- | --- | --- |
| 0 | 全有效 | 大于零 | 空，长度和 CRC 为零 |
| 1 | 位图 | 大于零 | 每像素 1 位，像素 0 在第一个字节最低位 |
| 2 | 交替游程 | 大于零 | 初始状态字节及正长度游程 |
| 3 | 全缺失 | 零 | 空，两个载荷长度与 CRC 均为零 |

位图长度为 `ceil(width×height/8)`，最后一个字节未使用的高位必须为零。交替游程的首字节只能为 0 或 1；后接正长度的最短 unsigned base-128 小端组整数，每字节低七位为数据、高位为延续标志。长度在当前实现中不超过正 Int32，拒绝零长度、溢出、非最短编码、截断、超出像素数和多余末尾字节。游程状态在每个长度之后翻转，总长度须精确等于像素数。

Writer 对混合掩码选择实际字节数较小的位图或游程；相同长度选择位图。全有效和全缺失均省略掩码。全缺失块也不产生 JLS，不调用 codec；它在索引中仍有真实位置、尺寸与 sample_count。

## 56 字节索引项

| 项内偏移 | 大小 | 字段 |
| --- | --- | --- |
| 0 | 8 | offset：瓦片 JLS 起始偏移 |
| 8 | 4 | jls_length |
| 12 | 4 | mask_length |
| 16 | 4 | sample_count：width×height×channels |
| 20 | 4 | width |
| 24 | 4 | height |
| 28 | 4 | frame |
| 32 | 4 | x |
| 36 | 4 | y |
| 40 | 4 | mask_kind |
| 44 | 4 | jls_crc：完整 JLS 载荷的 IEEE CRC-32 |
| 48 | 4 | mask_crc：编码掩码载荷的 IEEE CRC-32 |
| 52 | 4 | reserved：0 |

第一项 offset 等于 `68 + metadata_length`。每项 offset 等于前项两段载荷的末尾；最后一项末尾等于 index_offset。全缺失块载荷长为零，因此相邻 offset 可以相同，不代表范围重叠。条目几何必须与 canonical i 的瓦片位置完全相符；不会仅因 CRC 正确就接受错帧、重复坐标、间隙或越界范围。

## 40 字节尾

| 尾内偏移 | 大小 | 字段 | v1 规则 |
| --- | --- | --- | --- |
| 0 | 8 | magic | ASCII `MJLSEND1` |
| 8 | 8 | index_offset | 索引首字节偏移 |
| 16 | 4 | entry_count | 与头推得的 count 相同且大于零 |
| 20 | 4 | entry_size | 56 |
| 24 | 8 | index_length | entry_count×56 |
| 32 | 4 | index_crc32 | 全部连续索引项字节的 CRC-32 |
| 36 | 4 | footer_crc32 | 尾前 36 字节的 CRC-32 |

必须满足 `index_offset + index_length + 40 = source.size`，并在相加前使用受检边界或减法关系避免 UInt64 溢出。Writer 在所有块成功后才输出索引与尾；缺少终尾的部分文件不能作为完整归档打开。

## 校验与读取语义

CRC 使用 IEEE CRC-32 的反射多项式 `0xEDB88320`、初值 `0xffffffff` 和末尾异或 `0xffffffff`；空字节串 CRC 为 0，`123456789` 的 CRC 为 `0xcbf43926`。独立 struct/zlib 黄金校验头、尾与索引的字节布局。

Reader 打开时核对头、元数据、尾、索引、所有块几何和连续范围，不读取块载荷。查询只为所选块核对 JLS 与掩码 CRC，再解码。未触及的损坏块不会自动被查询检测；`verify` 是显式遍历全部块的操作，也受查询工作预算约束。索引或元数据自身损坏会使打开失败。此设计提供按块检测与隔离，不提供坏像素修复、容错重建或身份认证。

## 当前 profile 和资源约束

当前实现不支持原地追加/修改、变尺寸帧、每通道独立掩码、浮点或有符号原始样本。整个帧可以大于一个 JPEG-LS 瓦片，单块宽高上限为 65535；所有帧和块的数量、字节、解码样本和输出仍须满足调用方 Limits。UInt64 偏移是寻址表示，不等于已经对所有大文件尺寸做了实物验收；实际测试规模以报告为准。
