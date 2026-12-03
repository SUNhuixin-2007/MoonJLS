# 通用 JPEG-LS 基线接口

通用入口处理分量独立尺寸、映射表、点变换、缩略格式、延迟高度和宽字段，与原有 Image 便捷接口共用预测、上下文和熵编码主体。本文说明当前本地源码；实际发布版本另查 [SUBMISSION_STATUS.md](SUBMISSION_STATUS.md)，不假定 v0.2.1 已包含新增 API。

## 数据模型

| 类型 | 含义 |
| --- | --- |
| `BaselineComponent` | SOF 分量标识及 horizontal_sampling / vertical_sampling，即 Hi/Vi |
| `BaselineFrame` | 全帧宽、高、P 和分量列表；`plane_dimensions(i)` 按采样比向上取整推导第 i 个分量的尺寸 |
| `Plane` | 一个分量自己的宽、高、按行排列的 Array[Int32]；各 Plane 可以不同尺寸 |
| `BaselineImage` | 帧与输入 Plane；编码前样本满足原始帧精度，配置 Pt 时编码器再进行整数预变换 |
| `BaselineScanOptions` | 按帧内索引选择分量，指定 NEAR、交织、preset、Pt、映射选择器、重启间隔和本扫描表定义 |
| `BaselineDecoded` | coded_image 为编码域重建；planes 为最终普通样本或原始映射字节；info 保存参数、偏移与元数据 |

帧含 1–255 分量，每扫描选 1–4 分量。none 扫描一个分量；line 按各 Vi 行组调度；sample 要求扫描内各分量同尺寸。每个帧分量恰好在一个扫描编码。未传 `options.scans` 时，编码器为每分量生成一个 none 扫描。

普通 `Image` 可用 `image.to_baseline()` 复制为 Hi=Vi=1 的 Plane。反向 `decoded.to_image()` 只接受 1–4 个同尺寸普通样本，并验证其数值仍处原 P 位域；映射、不同网格或超出原精度的 Pt 输出保留通用模型，不做隐式解释或截断。

## 编码和解码

导入模块 `SHX-ai-nb/moonjls`，以下 `@jls` 为模块别名：

```moonbit
let image : @jls.BaselineImage = {
  frame: {
    width: 3,
    height: 2,
    bits_per_sample: 10,
    components: [{ id: 1, horizontal_sampling: 1, vertical_sampling: 1, }],
  },
  planes: [{ width: 3, height: 2, samples: [0, 1000, 17, 8, 999, 31], }],
}
let options : @jls.BaselineEncodeOptions = {
  ..@jls.BaselineEncodeOptions::default(),
  scans: [@jls.BaselineScanOptions::new(
    [0],
    preset={ ..@jls.Preset::automatic(), maximum: 1000, },
  )],
}
let bytes = @jls.encode_baseline(image, options~)
let decoded = @jls.decode_baseline(bytes[:])
```

这些调用可能抛出 JlsError，由调用方错误边界处理。NEAR=0、Pt=0、无映射时，普通输出逐样本等于输入；近无损显式指定 near，不把它当成 JPEG 质量百分比。

`inspect_baseline` 解析结构、参数与扫描边界，不重建样本，成功只表示结构通过。完整 `decode_baseline` 检查熵码、重建值、结束填充与图像结尾，拒绝尾随数据。`BaselineInfo.consumed` 为结构检查消费位置；连续图像由宿主按边界处理，严格单图解码不悄悄接受尾随内容。

## 映射与外部表环境

MappingTable 包含 id、entry_width、data。Wt 为 1…255，data 按条目顺序保留字节。映射选择器 0 表示普通样本，非零引用表标识。大表自动分为 LSE2 与连续 LSE3，解码器按 SOS 时实际 MAXVAL 校验表完整性。

`encode_mapping_tables(tables)` 返回 SOI、表定义、EOI 组成的纯表流。需要外部表的图像使用有状态解码器：

```moonbit
let decoder = @jls.BaselineDecoder::new()
decoder.install(table_only_bytes[:])
let decoded = decoder.decode(abbreviated_image_bytes[:])
```

install 仅接受完整无帧纯表流；decode 要求图像。操作全部成功后才提交表状态；解析、熵数据或输出转换失败不污染此前环境。decoder.inspect 使用副本，不安装其中新表。

缩略编码设置 abbreviated=true，并在顶层 options.tables 提供初始外部表；这些表不写入图像。缩略图像不允许通过 scan.tables 偷换未写出的扫描间环境；扫描间重新定义表须使用带表定义的普通码流。

Mapped(MappedPlane) 提供宽、高、entry_width、data。库不假定 Wt=3 是 RGB，也不猜测条目的整数字节序。宿主按已知语义解释；任意映射输出不能直接承诺以 NEAR 表达的颜色误差。

## 点变换与输出数值

Pt=0…15；输入按 value >> Pt 编码，普通输出执行 coded_value << Pt。非零 Pt 的映射选择器必须全零。默认 MAXVAL 仍由原 SOF.P 得出，不自动改成 2^(P−Pt)−1；需要较小编码域 MAXVAL 时应显式配置，并保证编码域样本合法。

逆变换结果可能超出原始 P 位，库保持结果，不掩码或限幅回 P 位。coded_image.planes 保存逆变换前编码域值，planes 保存逆变换后值。

NEAR 保证适用于编码域。对普通整数输入，逆变换后的保守绝对误差界为：

```text
NEAR × 2^Pt + 2^Pt − 1
```

`point_transform_error_bound(near, point_transform)` 计算此值。Pt=0 时等于 NEAR；Pt 非零时即使 NEAR=0，预变换仍舍去低位，不能将原始输入过程称为逐样本无损。

## 尺寸与重启选项

BaselineEncodeOptions 的 dimension_bytes、restart_bytes、dnl_bytes 接受 0（自动）或 2/3/4 字节，必须容纳实际无符号值。dimensions_before_frame 控制扩展尺寸放在 SOF 前或后，deferred_height 通过零高度帧与首扫描后的 DNL 交付高度。解析器先读规范字段，再检查索引与预算。

restart_interval 为 UInt64，可表达 DRI 完整无符号 32 位域。单位是 MCU：none 为单行，sample 为每分量一行组成的一组，line 为各分量 Vi 行组成的一组。异采样时不能把间隔等同于帧行数。扫描信息保留原始间隔，超过全部 MCU 数也不缩成错误的有符号值。

## JSON 与文件工具

baseline_bridge(operation,input) 是宿主无关 JSON 适配器，支持 encode_baseline、decode_baseline、inspect_baseline、encode_mapping_tables。CLI 通过 JS 导出的 process_request 调用同一 MoonBit 核心，避免把大 JSON 放进 Windows 命令行。

将以下自建输入保存为 input.json：

```json
{
  "frame": {"width": 3, "height": 2, "bits": 10,
    "components": [{"id": 1, "h": 1, "v": 1}]},
  "planes": [{"width": 3, "height": 2,
    "samples": [0, 1000, 17, 8, 999, 31]}],
  "scans": [{"components": [0], "near": 0, "interleave": 0,
    "preset": {"maximum": 1000}, "pt": 0, "mapping": [0], "restart": "0"}]
}
```

在项目根目录运行：

```sh
node scripts/baseline.mjs encode input.json output.jls
node scripts/baseline.mjs inspect output.jls
node scripts/baseline.mjs decode output.jls reconstructed.json
node scripts/baseline.mjs decode abbreviated.jls reconstructed.json --table tables.jls
```

扫描 components 为帧内从 0 开始的索引，帧 id 为写入 JPEG-LS 的标识，二者不同。interleave 为 0/1/2。表格式为 `{"id":5,"width":3,"hex":"..."}`，置于顶层 tables 或普通码流的扫描 tables。重启值接受无符号 32 位数字或十进制字符串；结果扫描信息用字符串保留明确的无符号语义。

解码 JSON 提供 frame、planes、coded_planes、info 和顶层 entropy_validated=true。普通 Plane 为 {width,height,samples}；映射 Plane 为 {width,height,entry_width,hex}。嵌套 info 是结构描述，其 entropy_validated=false 不能单独当成完整解码结果；顶层标志说明该次操作是否完成熵解码。

无状态桥解码请求可用 `{"hex":"...","install_tables":["纯表流hex","另一纯表流hex"]}`，在同一个解码器中逐流安装；CLI 重复 --table 对应此步骤。纯表生成使用库函数或桥的 encode_mapping_tables 操作；CLI encode 仍要求完整图像。

文件工具物化压缩输入、样本、转换输出与 JSON，不是低内存逐行接口。目标文件存在时不覆盖，失败只清理本次新建的部分文件。不能为了导出 PNM/PAM 而隐式重采样分量、解释映射或截断 Pt 输出。

## 预算、验证与来源

通用入口接受 limits~，限制帧像素、Plane 样本总量、压缩字节、元数据和段数，映射输出另按字节预算累加。部署还应为 JSON 和宿主对象保留余量；样本预算不是整个进程的精确峰值内存保证。

复现与来源见 [验收矩阵](BASELINE_PLAN.md)、[最小图集](T87_BASELINE_CONFORMANCE.json)、[机制专项](T87_SYNTAX_VALIDATION.json)与[兼容性说明](COMPATIBILITY.md)。这些证据分别说明覆盖范围；旧参考无法直接处理的映射/Pt 不伪称为已由整套参考实现独立验证。
