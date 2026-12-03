# 兼容性与验证范围

标准基准为 ITU-T T.87 / ISO/IEC 14495-1。本文描述当前本地通用基线源码；Mooncakes 已发布版本和远程 CI 对应版本见 [SUBMISSION_STATUS.md](SUBMISSION_STATUS.md)。新增实现不能借用旧版本的发布、消费方或云端测试记录。基线证据与最终门槛见 [BASELINE_PLAN.md](BASELINE_PLAN.md)，用法见 [BASELINE_API.md](BASELINE_API.md)。本项目没有取得官方机构认证。

## 通用基线入口

| 能力 | 本地实现范围 | 验证与使用边界 |
| --- | --- | --- |
| 精度与数值域 | 编码域为 2–16 位无符号样本；`1≤MAXVAL<2^P`，按实际 MAXVAL 推导参数 | v0.1.x 满范围限制已解除；官方 MAXVAL 合成矩阵与规范边界测试分别记录，不把灰度证据推广为全部分量组合证据 |
| 无损与近无损 | `NEAR=0` 编码域精确恢复；`0≤NEAR≤min(255,floor(MAXVAL/2))` | Pt=0 且无映射时，NEAR 也是原始整数样本的绝对误差界；Pt 和任意映射的输出语义另见下文 |
| 分量与扫描 | 帧 1–255 分量，扫描 1–4 分量，每分量恰好编码一次；各分量保存标识和 Hi/Vi | `BaselineImage`/`Plane` 保留独立尺寸；none 每扫描一个分量，line/sample 多分量；不假定全帧最多四个分量 |
| 交织与异采样 | none、line、sample；采样因子 1–4；line 按 Vi 行组，最后 MCU 按需补齐并在输出移去 | sample 扫描分量必须同尺寸；官方 E.7/E.8 异采样纳入 12 组两方向记录；其他组合由专项与参数矩阵明确列出 |
| preset | LSE1、自定义 T1/T2/T3/RESET、逐扫描参数状态与重置 | 合法范围与零字段默认语义检查；外部工具不支持某组合时不将其写成标准限制 |
| 映射与续表 | LSE2/LSE3、TID、Wt=1…255、跨段条目、覆盖与 SOS 表快照 | 原样输出 Wt 字节条目，没有隐含颜色空间、整数宽度或字节序；缺表、错误续表与不完整引用失败 |
| 纯表与缩略格式 | table-only 安装、abbreviated image 解码；解码器跨流保留已安装表 | 整图失败不提交表修改；依赖外部表时使用同一个 `BaselineDecoder`，无状态入口没有外部表环境 |
| point transform | Pt=0…15；非零 Pt 时映射选择器为 0；整数右移预处理、左移逆变换 | 默认 MAXVAL 来自 SOF.P；逆变换不截回原 P 位，输出可超过 65535，保留 Int32 可表达的标准结果 |
| 标记、尺寸 | SOI/SOF55/LSE/SOS/EOI、APP/COM；LSE4 合法位置，零高度及首扫描后的 DNL | 宽度在首 SOS 前确定，高度在规定时点确定；拒绝非法重定义和缺失扫描；inspect 只查结构，不验证熵样本 |
| 宽字段与重启 | LSE4、DRI、DNL 的 16/24/32 位字段；DRI 用 UInt64 保留原始值；按 MCU 计算 RST | 不将 DRI 一律解释为图像行数；覆盖循环、复位、极大间隔和错误边界，不提供损坏恢复 |
| 标准符合性 | 第 8 章两个方向与表 E.2 全 12 组 | [最小图集记录](T87_BASELINE_CONFORMANCE.json) 为两方向各 12/12；[专项记录](T87_SYNTAX_VALIDATION.json) 另测图集未覆盖机制；不等同于官方认证或全参数穷举 |

`BaselineDecoded.coded_image` 保留编码域重建 Plane；`BaselineDecoded.planes` 提供逆 Pt 或映射之后的输出。`Samples(Plane)` 表示整数样本，`Mapped(MappedPlane)` 表示 Wt 字节条目，两者不可混用。对普通原始整数输入，逆 Pt 后的误差上界可用 `point_transform_error_bound(NEAR,Pt) = NEAR·2^Pt + 2^Pt−1`；任意表映射不能用索引域 NEAR 推导输出字节或颜色误差。

## 原有便捷接口与附加能力

| 接口/能力 | 范围与约束 |
| --- | --- |
| `Image`、`encode`、`decode`、`inspect` | 保留 1–4 个同尺寸分量的像素交织模型与原有标记范围。异采样、映射、Pt、延迟高度或宽字段使用通用基线入口，不以旧便捷入口的限制定义整个项目边界 |
| 兼容转换 | `Image.to_baseline()` 复制为 Hi=Vi=1 的 Plane；`BaselineDecoded.to_image()` 只转换 1–4 个同尺寸普通样本，且数值可由原 P 位表达；不猜测映射含义、不重采样、不截断宽 Pt 输出 |
| 按行 API | `encode_rows`、`decode_rows`、`RowEncoder` 服务原有同尺寸模型；回调拥有输出行；RowEncoder 不支持需回访输入的多分量 none |
| 原始交换 | P2/P3/P5/P6、PAM P7 的 1–4 分量，8/16 位存储、无符号值与大端等。PNM/PAM 不强行表达任意映射条目、超精度 Pt 输出或异尺寸 Plane |
| 文件工具 | `scripts/baseline.mjs` 用 JSON 保存完整分量、扫描及输出；`scripts/moonjls.mjs` 提供 PNM/PAM 便捷转换；编解码均在 MoonBit 中运行 |
| SPIFF | v2.0 unprofiled JPEG-LS 头、EOD 和一致性校验；目录为 opaque APP8。通用入口检查已识别 SPIFF/HP 的受支持组合，不静默忽略改变图像含义的信息 |
| HP 扩展 | CharLS HP1/HP2/HP3，受支持的全范围 8/16 位、无损 RGB 组合；单列附加能力，不替代 T.87 验收 |
| 布局、ROI 与统计 | U8/U16BE/U16LE、行/平面 stride；ROI 仍解码全部相关扫描，仅减少保留输出；统计和误差工具沿其既有模型使用 |
| Framer | 完整压缩图到达后做结构检查，不是在线增量熵解码器，不提供压缩域随机访问 |

## 独立证据的适用范围

既有 imagecodecs/CharLS 双向矩阵与扩展用例是记录参数范围内的证据，满范围结果不能证明任意 MAXVAL。官方灰度 MAXVAL 矩阵、自建标准派生黄金、12 组符合性和补充参数矩阵分别记录来源与范围。每项以实际结果为准，未执行、被参考工具拒绝或仍需核查的组合不计通过。

旧官方参考拒绝 MAXVAL=1/2；低 MAXVAL 近无损的隐式阈值采用与最终 T.87 不同的默认值，相应独立用例显式设置合法阈值/RESET，MAXVAL=1/2 另用规范推导测试。旧官方 `locod` 也拒绝非零 Pt 和 H.12 映射示例；这些机制通过标准样例、独立编码域熵数据和规范派生结果核查。移去头部让参考只解码编码域，不构成参考已实现映射或 Pt 的证据。

CharLS/imagecodecs 包装对分量数、交织和非默认 RESET 有自己的边界。补充脚本为 `scripts/t87_parameter_matrix.py`，现场双向与固定输入重放分别标注；某工具的限制不能缩减本库基线目标。外部编码与外部解码是不同方向，不合并成模糊的“互操作通过”。

Part 2、完整 DICOM、浮点/有符号原始样本、损坏恢复和机构认证不在本次交付范围内。基线验收仍需核对 [BASELINE_PLAN.md](BASELINE_PLAN.md) 的全部机制与工程门槛。

## 内存、预算与失败语义

通用整图入口和 JSON 文件工具物化整图 Plane、压缩数据及必要转换输出；映射和逆 Pt 可能另分配输出。JSON 还需字符串与宿主数组内存，不是低内存按行接口。`encode_rows`/`decode_rows` 预测状态为两行及固定上下文，但压缩输出/输入仍保留；RowEncoder 按行排出完整熵字节并保留未满字节状态。

默认 Limits：16,777,216 帧像素、67,108,864 分量样本、268,435,456 压缩字节、1,048,576 元数据字节、4,096 段。分量样本按各 Plane 实际面积累加；映射结果另按输出字节预算累加。通用容器的共享元数据预算计入外部表环境、本流引入的映射条目及 APP/COM；旧表快照可能仍被早期扫描引用，不因后续覆盖而免计本流占用。段数包括 EOI 与 RST，SOI 不计。

部署可扩大预算，索引仍须在受检 Int 范围内；无符号 32 位字段合法不代表宿主可分配任意大小的图像。`Limit` 表示部署或地址约束；`Invalid`、`Truncated`、`Unsupported` 分别说明格式、截断和当前附加能力限制。

`BaselineDecoder.install` 与整图解码成功后才提交表环境，失败保留先前环境；inspect 使用副本，不安装输入中的表。按行回调可能在后续失败前写出部分结果，调用方应丢弃本次部分输出。RowEncoder/Framer 失败后拒绝复用，输出回调重入也会拒绝。

Node 文件工具独占创建输出，已有文件不覆盖；本次创建后失败的部分文件会清理。P5/P6 编码可以按行读入，PAM/ASCII 和既有文件解码物化整图，完整 Plane JSON 工具始终按整图使用。

后端运行、生产规模和发布结果以执行时报告为准，不在此页固定抄写会失效的测试数量。Windows native 需要 C 编译器、链接环境和 SDK；静态检查、其他平台 native 或旧版本 CI 不替代本轮最终源码的目标后端记录。
