# MoonJLS Archive

**复用 JPEG-LS 的多帧分块归档与区域读取库。** 本项目把整数图像序列切成独立 JPEG-LS 瓦片，保存可校验的偏移索引和显式 NoData 掩码。读取某一帧的小区域时，只读取相交瓦片并重建请求输出，不解码其它帧或整幅图像。

新增的归档层位于 [`archive/`](archive/)，不实现第二套 JPEG-LS 算法。实际集成通过 [`integrations/zsy_archive/`](integrations/zsy_archive/) 使用注册表中固定的 **`ZSY2221/moon_jpegls@0.10.1`**。该版本并非“最新版本”的断言；固定依赖和测试输入是为了复现。对方库承担预测、上下文、熵编码与标准码流处理，本项目承担多帧瓦片寻址、区域计划、有效性掩码、校验、资源预算及文件交换。

**0.3.0 包含新增的多帧归档 API。** Mooncakes 模块名延续 `SHX-ai-nb/moonjls`，GitHub 仓库归属 `SUNhuixin-2007`。归档源码可追溯至首次公开提交 `a2e7d12`。 [Mooncakes 包页面](https://mooncakes.io/docs/SHX-ai-nb/moonjls) · [发布和验证记录](docs/SUBMISSION_STATUS.md)

## 安装归档核心

在 MoonBit 项目中添加依赖，再在 `moon.pkg` 导入 `SHX-ai-nb/moonjls/archive`。

```sh
moon add SHX-ai-nb/moonjls@0.3.0
```

归档核心通过 `Codec` 回调接收瓦片编解码器。随包提供的集成模板使用 `ZSY2221/moon_jpegls@0.10.1`，示例和 CLI 准备脚本负责构建这个实际组合。 [归档 API 与集成](docs/ARCHIVE_API.md)

## 为什么增加归档层

一幅普通 JPEG-LS 图像的预测状态使任意区域通常仍依赖此前扫描数据。把完整图像交给解码器，再只保留 ROI，可以减少输出数组，却没有减少相应扫描的解码工作。

MoonJLS Archive 将预测依赖限定在各独立瓦片内，并在文件尾保存经过校验的索引。`Reader::open` 读取头、元数据、尾和索引；`plan_region` 列出某帧区域所需的块，不读块载荷；`read_region` 只读、校验和解码这些块。NoData 由单独的每像素有效性掩码保留，近无损误差只约束有效样本。全缺失块省略压缩载荷。

这会增加瓦片头、索引和掩码开销，也会失去跨瓦片预测，不保证比单幅 JPEG-LS 更小。适用需求是多帧、局部读取、显式缺失值和按块校验；已有顺序 JPEG-LS 消费者可继续直接使用原库。完整职责与同输入证据见 [DIFFERENTIATION.md](docs/DIFFERENTIATION.md)。其中固定五组输入同时报告打开索引和查询成本，两个小图用例的首次读取字节高于普通 JLS；本项目据实保留这些结果。最新上游公开接口另按固定主线快照核查，不能把依赖 0.10.1 当作当前最新版本。

## 本地运行

归档核心可用现有 MoonBit 工具链检查。真实上游依赖消费者由脚本在 `work/` 内使用隔离工具链建立，不覆盖全局安装，也不把依赖源码计入项目净增代码。

```sh
moon check archive --target all --deny-warn
moon test archive --target js --deny-warn
moon test archive --target wasm --deny-warn
moon test archive --target wasm-gc --deny-warn
python scripts/test_archive_upstream.py
```

归档核心三后端均有21/21用例通过。真实上游适配另有不修改依赖的 MoonBit smoke：Wasm-GC 与 JS 各2/2通过；固定依赖0.10.1仅声明 `+native+wasm-gc+js`，经典 Wasm 的依赖图拒绝构建，记为 `NOT_SUPPORTED_BY_DEPENDENCY`。因此经典 Wasm 的通过范围仅为通用归档核心，不能理解为实际 JPEG-LS 适配已支持该目标。实际上游适配器的 native 尚未运行；本机 Windows native 也未运行。工程基准 dec5079 的[完整云端检查](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/47063331616)已通过根工程全目标测试（含 Linux native），该结果与适配器测试分开记录。

首次准备需要读取固定工具链和注册表依赖。运行结果、受测源摘要、依赖版本、实际读取字节及样本比较见 [ARCHIVE_UPSTREAM_VALIDATION.json](docs/ARCHIVE_UPSTREAM_VALIDATION.json)。本地统一检查见 [LOCAL_VALIDATION.json](docs/LOCAL_VALIDATION.json)，远程完整成功记录固定到 [dec5079 / run 47063331616](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/47063331616)。早期 Linux 工具链权限及依赖安装顺序问题已修复，空消费目录回归用于防止已有缓存掩盖安装缺陷，历史经过保留在 [CI_BOOTSTRAP_FIX.md](docs/CI_BOOTSTRAP_FIX.md)。12月4日的申报完善与三轮意见核对见 [PROPOSAL.md](PROPOSAL.md) 和 [整改附件](docs/SCREENSHOT_REMEDIATION_2026-12-04.md)。

## 用真实文件归档和裁剪

文件工具接受 `u8`、`u16le` 或 `u16be` 原始像素。每帧尺寸和通道数相同，像素按行、通道交织；可另给每像素一个字节的 validity 文件，0 为缺失、1 为有效。所有通道共享该像素的有效性。

可先生成并处理仓库自带的合成例子，不需要另找输入文件：

```sh
python examples/archive/make_demo.py
node scripts/archive.mjs pack work/archive-demo/manifest.json work/archive-demo/demo.mjar
node scripts/archive.mjs crop work/archive-demo/demo.mjar 1 5 4 12 9 work/archive-demo/region.json
node scripts/archive.mjs verify work/archive-demo/demo.mjar
```

以下 manifest 展示将两帧 512×256 的 10 位、MAXVAL=1000 灰度数据按 64×64 瓦片归档：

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

帧号从 0 开始。`crop` 输出整数样本、validity、所选块数和读取统计；`inspect` 只校验结构与索引，`verify` 才遍历载荷并解码。目标文件必须不存在；普通失败会清理本次创建的输出。文件工具按瓦片源行取样，不把整幅源图转成像素数组；裁剪结果的 JSON 会物化请求区域。

## 格式、接口和支持范围

- [归档格式 v1](docs/ARCHIVE_FORMAT.md)：`MJLSAR01` 头、独立 JPEG-LS 瓦片、CRC-32、56 字节索引项与尾部定位。它是本项目公开的自有容器格式，不是 JPEG-LS 标准的一部分。
- [归档 API](docs/ARCHIVE_API.md)：Writer、Source、Reader、区域预取计划、预算和失败语义。
- [申报书](PROPOSAL.md) 与 [扩充说明](docs/PROPOSAL_DETAILED.md)：用途、复用关系、三个完整场景和验收。

当前归档 profile 接受 2–16 位无符号编码样本、1–4 个同尺寸通道、同尺寸多帧、合法 MAXVAL 与 NEAR。NoData 输出值为 0…65535，可以超出有效编码样本的 MAXVAL；有效性由掩码决定，不能只比较数值。无效位置原来的任意填充值会被统一恢复为声明的 NoData，不承诺保存这些无效位置的原始垃圾值。

单个被选中的瓦片仍需完整 JPEG-LS 解码。同步 `Source.read` 不直接等待浏览器网络；异步宿主可先用 `plan_region` 取得范围，完成预取后从缓存提供同步读。CRC-32 用于检测意外损坏，不是签名。当前不提供受损像素修复、原地追加/更新、每通道独立 NoData 或 TIFF/Zarr/DICOM 格式兼容。

## 历史编解码能力与来源

根目录原 JPEG-LS 实现保留为兼容接口与参考验证，不再将“纯 MoonBit、Wasm、完整 Part 1”作为新增归档层的独有贡献。其标准符合性和限制见 [基线记录](docs/BASELINE_ACCEPTANCE.md) 与 [BASELINE_API.md](docs/BASELINE_API.md)，历史报告对应其记录的源码指纹。

独立贡献统计区分旧编解码核心、新增 `archive/` 生产代码、上游适配和宿主工具；测试、依赖与生成输出另计。使用 `python scripts/archive_scope.py` 查看分列口径：新增归档核心 **982** 严格有效 MoonBit 行，上游适配 **90** 行、消费者桥 **150** 行，共 **1,222** 行；保留的旧 codec 为 **5,814** 行。直接 `.mbt` 生产核心合计 **6,796** 行，模板另计 240 行。`python scripts/count_loc.py` 给出全工程原口径；测试、依赖、生成输出不算新增生产行。不能把超过 4k 的总工程规模等同于此次全部新增工作量。

原创归档代码适用 [BSD-3-Clause](LICENSE)。实际复用的上游保留 [完整 BSD 许可](LICENSES/moon_jpegls-BSD-3-Clause.txt)，旧 CharLS 来源保留[原许可](docs/CHARLS-LICENSE.md)。三份 MoonDLT 衍生脚本仍适用 [Apache-2.0](LICENSES/Apache-2.0.txt)，分发保留 [NOTICE](NOTICE) 与 [THIRD_PARTY.md](THIRD_PARTY.md)。项目没有把旧 C5 补丁当成运行归档扩展的前提，也未声称上游已经采纳该补丁。

统计依据最终标准格式化后的源码；换行会影响行数，代码行数只说明规模，不作为独立价值或功能增量的证明。
