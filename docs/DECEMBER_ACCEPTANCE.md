# MoonJLS Archive · 十二月验收与复现

**项目**　复用 JPEG-LS 的多帧分块归档与区域读取库

**申请人**　孙卉欣 · [SUNhuixin-2007/MoonJLS](https://github.com/SUNhuixin-2007/MoonJLS) · [SHX-ai-nb/moonjls](https://mooncakes.io/docs/SHX-ai-nb/moonjls)

**验收范围**　[十二月申报书](../PROPOSAL.md) 的三项应用场景和同一 Reader 的连续查询均有逐项记录。报名基础为 0.3.0，0.4.0 完成连续查询与重叠瓦片合并，0.5.0 增加流式读取和有效像素统计，0.6.0 支持 HTTP 合并读取、跨帧分析和无重编码抽帧。[开发记录与版本](SUBMISSION_STATUS.md) · [Issue #1](https://github.com/SUNhuixin-2007/MoonJLS/issues/1) · [PR #2](https://github.com/SUNhuixin-2007/MoonJLS/pull/2)

## 0.7.0 大归档校验

[三轮检查及复测](ARCHIVE_REVIEW_LOCAL.md)覆盖清单数字精度、逐帧读取、分批校验和报告来源。运行 `python scripts/test_archive_dense.py` 可生成两帧 12 位合成图，校验 8,320 个非空瓦片，再破坏最后一块检查定位结果。两批共解码 2,099,200 个样本。[命令与预算](ARCHIVE_API.md#大归档分批校验) · [实测记录](ARCHIVE_DENSE.json) · [0.7.0 安装页](https://mooncakes.io/docs/SHX-ai-nb/moonjls@0.7.0)

## 0.6.0 评审演示

2026 年 12 月 11 日，[Mooncakes 0.6.0](https://mooncakes.io/docs/SHX-ai-nb/moonjls@0.6.0) 发布成功。注册表构建通过，下载包与本地上传包逐字节一致。在空白项目安装后，JS 和 Wasm-GC 各通过 8/8，覆盖新区间、时序和子档接口。[PR #3](https://github.com/SUNhuixin-2007/MoonJLS/pull/3) · [发行源码](https://github.com/SUNhuixin-2007/MoonJLS/commit/476380c6886ab0bfd2afd1371b36ff5ca80cc7ce) · [CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/48740012337) · [安装与校验回执](RELEASE_VERIFICATION_0.6.0.json)

在仓库根目录运行 `python examples/archive/queries.py`，打开 `out/MoonJLS-Archive-0.6.0-demo.html`。页面可断网使用。所有像素来自本项目的合成帧。公开数据只展示验证数字。

1. **读取成本。** 切换同一组 12 个窗口的读取方式。逐区访问、只合并连续区间、允许额外读取三种方式分别请求载荷 109、16、4 次，实际载荷分别为 10,365、8,940、12,878 字节。三组输出逐项一致。请求最少的方案额外读了 3,938 字节。
2. **变化可信度。** 点选热图像素，比较有缺测和无缺测的首末观测。变化区间包含零时显示方向未定，有效观测不足两次时不返回差值。生成器核对四帧中 6,144 个位置的输出。
3. **抽帧导出。** 选择原始帧 3 和帧 1，检查它们在新档中的顺序。16 块压缩载荷直接复制，保留 NEAR，无需二次编码。验证新档时另行完整解码。

| 独立核验 | 结果 |
| --- | --- |
| [本机 HTTP 服务](ARCHIVE_HTTP.json) | 三个窗口只传输 5,736 / 26,563 字节响应体。5 次开档和 2 次载荷 GET 的起止位置全部与独立解析结果一致。拒绝文件变化、整档响应、错误范围、短读和损坏。 |
| [三张公开预览图](PUBLIC_QUERIES.json) | NASA/SDO RGB 加模拟缺测，NEAR=3。六个窗口含开档从 26 次读取降到 12 次。768 个位置中，1,944 个可比较通道的原始差值全部落在返回区间内。8 块子档载荷逐字节一致。 |

[运行命令、指标定义与限制](ARCHIVE_QUERIES.md) · [真实上游调用](../integrations/zsy_archive/smoke/smoke_test.mbt.template) · [本地全量验证记录](LOCAL_VALIDATION.json)

## 0.5.0 评审演示

2026 年 12 月 11 日，[Mooncakes 0.5.0](https://mooncakes.io/docs/SHX-ai-nb/moonjls@0.5.0) 已发布并构建成功。注册表下载包与本地候选包逐字节相同。空白项目安装后，在 JS 和 Wasm-GC 上各通过 6/6，包含按块停止、有效像素统计及跨帧查询。[发行源码](https://github.com/SUNhuixin-2007/MoonJLS/commit/885fe8cc53c47992a1b48a8d560172e93c1fe02a) · [安装回执与 SHA-256](RELEASE_VERIFICATION_0.5.0.json) · [发布前 CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/48733807535)

运行 `python examples/archive/preview.py`，打开 `out/MoonJLS-Archive-0.5.0-demo.html`。先选“跨四块”观察交集，再选“缺失区”检查零解码，最后切换“整帧”查看只解码 23 个非空块的统计。离线页面展示三帧合成输入的十二次实测记录。生成时使用真实 JPEG-LS 依赖，分别核对源读取、有效性、重建值及独立排序所得的分位数。

| 评审问题 | 实测与边界 |
| --- | --- |
| 能否处理超过整块输出预算的 ROI？ | [增量回调](../archive/stream.mbt)逐块交付，支持提前结束。单个交集受输出限制，整次请求受瓦片数与工作预算限制。全缺失区的[统计](../archive/summary.mbt)按交集面积计数，稀疏索引测试覆盖超过 2³² 像素的区域。 |
| 实际图像的查询结果是否一致？ | [NASA/SDO 公开预览帧](PUBLIC_DATA.md)共三张、六次无损查询，每种布局核对 19,983 个 RGB 通道值。分块后逻辑读取量从 1,700,268 降至 98,935 字节，归档大小增加 2.03%。预览图不随库发布。 |
| 大文件测试如何复现？ | [64 MiB 帧栈及 20 次独立实测](ARCHIVE_BENCHMARK.md)中，窗口查询从解码 64 块降到 4 块。整帧统计仍解码 64 块，进程峰值 RSS 中位数从 335.6 降至 134.7 MiB。该测试包含 Node 和 JSON 桥接，结果仅对应所列环境与数据。 |

## 最短复现

使用 Windows x64 或 Linux x64、Python 3.13 和 Node.js 22 或 24。在仓库根目录运行，首次会下载固定工具链及上游依赖。所有生成文件写入 `work/`。

```sh
python scripts/demo_regions.py
```

示例在三帧 35×26、10 位 RGB 数据上用相同的四个查询完成两种读取。前两个矩形部分重叠，第三个在另一帧且全缺失，最后一个触及边缘瓦片。程序逐像素检查有效性、NoData 和误差上界，并通过独立的 Source 计数验证统计值。任何断言失败都会使进程以失败状态退出。

| 观察项 | JS 与 Wasm-GC 的结果 |
| --- | ---: |
| 头、元数据、尾和全索引，只读一次 | 3,474 字节 |
| 同一个 Reader 依次执行 4 次 read_region | 9 次解码，1,975 字节载荷 |
| 一次 read_regions 共用重叠瓦片 | 5 次解码，1,021 字节载荷 |
| 最大有效样本误差 / 缺失像素 | 3 / 76 |
| 全量校验 | 60 块，其中 59 块有载荷 |

以上为逻辑字节，未测物理吞吐。逐项读取和合并读取的输出值与有效性完全相同。测试输入由[可执行源码](../integrations/zsy_archive/cmd/regions/main.mbt.template)确定生成。数值见[本地记录](LOCAL_VALIDATION.json)的 `archive_overlap_demo`。

## 申报承诺与验收证据

| 承诺 | 检验方式与结果 | 复核位置 |
| --- | --- | --- |
| 科研帧栈无损区域读取 | 四帧 256×192 灰度，16 位，取帧 2 的 11×9 区域。单帧 JLS 完整解码读 87,959 字节。归档首次含索引读 12,956 字节，只解码一块，逐样本一致。 | [五组原始记录](ARCHIVE_UPSTREAM_VALIDATION.json) 的 scenarios |
| 工业近无损与 NoData | 三帧 12 位 RGB，NEAR=3。有效样本最大误差 3，缺失点恢复 1000。数值同为 1000 的有效点依靠掩码区分。双通道和四通道另测。 | [对照与边界](DIFFERENTIATION.md) 和 [文件回归](ARCHIVE_FILE_VALIDATION.json) |
| 损坏隔离与完整性 | 改动另一帧的瓦片，健康区域仍可读，整档校验失败。改动命中瓦片则查询失败。晚发错误清理已部分写出的 JSONL。 | [损坏测试](../scripts/test_archive_upstream.py) 的 failure_isolation 和 [文件测试](../scripts/test_archive_file_cli.py) |
| 同一 Reader 连续查询 | 五组共 20 次。逐次比对重新打开的读取范围、像素、有效性和统计，并与原始输入核对。每组节省恰好三次打开开销。 | [逐组数据](DIFFERENTIATION.md#同一个-reader-的连续查询) 和 `scenarios[].repeated_queries` |
| 自定义原始帧 | 在 2 至 16 位的每一档各测一个文件配置，覆盖 1 至 4 通道、u8、u16le 和 u16be。15 组共 45 次查询，含跨块、整帧和边缘请求。每组均核对逐像素有效性和误差。 | [输入公式、归档摘要与实测](ARCHIVE_FILE_PROFILES.json) |
| 资源预算与接口质量 | 整批输出、瓦片交集数、唯一解码工作量在载荷读取前检查。索引不再暴露可变数组。失败后可重新发起合法读取。 | [多区域测试](../archive/regions_wbtest.mbt) 和 [预算测试](../archive/budget_wbtest.mbt) |
| JPEG-LS 生态复用 | 真实调用 ZSY2221/moon_jpegls@0.10.1，核对发布包和安装文件。抽检 10 个瓦片，历史解码器与 ITU 参考程序重建值一致。 | [适配器](../integrations/zsy_archive/adapter/codec.mbt.template) 和 [依赖记录](ARCHIVE_UPSTREAM_VALIDATION.json) |
| 分发与归属 | 原创归档层、既有 CharLS 移植、外部 JPEG-LS 依赖和 MoonDLT 衍生脚本分列。保留完整 BSD、Apache-2.0、NOTICE 及修改说明。 | [许可范围](LICENSING.md)、[来源与 AI](../THIRD_PARTY.md)、[分发检查](../scripts/check_distribution.py) |

## 从自己的数据开始

按 [README 的文件示例](../README.md#用真实文件归档和裁剪)准备原始帧和每像素一字节的掩码。可先运行 `python examples/archive/make_demo.py`，再执行它打印的命令。首次请用空的输出路径。示例清单输出 17,979 字节、72 个瓦片。单独 crop 的结果与 batch 的第一行一致，第二行全缺失且载荷读取为零，第三行位于另一帧右下角。全量 verify 应选中 72 块并解码 71 块。

两种批处理各有用途。`batch` 适合逐行写出，打开一次索引，逐项释放结果。`read_regions` 一次持有所有输出，先按帧和瓦片号合并请求，再把每块交集写回原请求对应的位置。不同帧即使坐标相同也不能共用。选中全缺失块不调用解码器。校验失败不会返回部分批次。详见[接口与预算](ARCHIVE_API.md)。

## 检查命令

主工程使用 moonc 0.10.17，实际适配器使用脚本固定的 0.10.22。下列命令分别检查主工程、真实上游、文件工具和许可。

```sh
moon fmt --check
moon check --target all --deny-warn
moon build --target js,wasm,wasm-gc --deny-warn
moon test --target js,wasm,wasm-gc --deny-warn
moon info
python scripts/test_archive_upstream.py
python scripts/test_archive_file_cli.py
python scripts/test_archive_inputs.py
python scripts/test_archive_verification.py
python scripts/test_archive_dense.py
python scripts/test_archive_preparation.py
python scripts/test_validation_evidence.py
python scripts/test_archive_http.py
python examples/archive/queries.py
python scripts/check_distribution.py
python scripts/test_distribution.py
```

[0.6.0 工程 CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/48739127217) 在 Linux 另行执行 `moon build --target all --deny-warn`、`moon test --target all --deny-warn` 和 `python scripts/test_archive_upstream.py --native`。根工程 JS、Wasm、Wasm-GC、Linux native 各通过 146 项。真实适配器在 JS、Wasm-GC 和 Linux native 通过。经典 Wasm 只覆盖通用核心，上游未声明该目标。Windows native 未在本机运行。

核验正式发行物可执行 `python scripts/check_archive_consumer.py --version 0.7.0`。它建立新消费目录，直接依赖注册表包，校验安装来源、随包许可及模板，另测合并读取、跨帧误差区间、子档导出、全缺失瓦片和三种分批校验入口。不会用仓库里的 archive 源码替代安装包。旧版可传 `--version 0.3.0`，只测其已有接口。

## 本期增量与边界

- [十二月变更](SUBMISSION_STATUS.md)保留提交历史。归档生产核心 1,900 行，适配器与文件桥接模板 473 行，共 2,373 行。历史兼容核心另列 5,814 行。全工程生产 `.mbt` 共 7,714 行，其中包含归档生产核心，不含模板。统计不含依赖、测试、样例和生成文件。[分项统计](ARCHIVE_SCOPE.json)
- 归档格式为 [MJLSAR01 v1](ARCHIVE_FORMAT.md)。查小区域仍需解码完整相交瓦片。两组小图的首次读取字节高于整图 JLS。索引驻留内存，CRC-32 用于发现意外损坏，不能恢复坏像素。
- 常规回归使用可重建的合成整数帧，另列三张公开预览图的核验。跨 4 GiB 的验证使用虚拟 Source 和实际 JPEG-LS 瓦片，不代表同等大小的实盘速度。ITU 参考程序和原图集仅限合规测试，未打入发布包。缺少授权参考程序的环境会明确标记未执行的独立核验。
- 资料依据[十二月官方验收说明](https://github.com/moonbitlang/Hackathon2026/blob/7d21879969c2b321d3f5deb37d631028272ef935/src/App.tsx#L213-L236)和报名初审通过通知整理。这里记录工程结果，赛事验收结论由组委会给出。
