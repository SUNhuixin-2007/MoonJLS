# 2026 MoonBit 十二月黑客松项目申报书

| 申报信息 | 内容 |
| --- | --- |
| 申请人 | 孙卉欣 |
| GitHub ID | `SUNhuixin-2007` |
| GitHub 仓库 | [https://github.com/SUNhuixin-2007/MoonJLS](https://github.com/SUNhuixin-2007/MoonJLS) |
| Mooncakes 发布包 | [SHX-ai-nb/moonjls@0.3.0](https://mooncakes.io/docs/SHX-ai-nb/moonjls) |

**1、项目名称** MoonJLS Archive——复用 JPEG-LS 的多帧分块归档与区域读取库。

**2、项目简介** 科研栅格和工业采集数据常按帧提取局部区域。本项目将整数帧切为独立 JPEG-LS 瓦片，保存偏移、有效性和校验信息。按帧号和矩形查询时，只读取相交块的载荷，返回区域样本与有效性掩码。

**3、项目方向与通用性** 属于 MoonBit 数据存储与访问扩展。12 月 3 日公开的归档层通过适配器直接调用 `ZSY2221/moon_jpegls@0.10.1` 编解码，新增多帧索引、NoData、块级校验和资源预算。支持同尺寸多帧、1–4 通道、2–16 位无符号数据，可接本地文件或宿主缓存。 [实际适配器](https://github.com/SUNhuixin-2007/MoonJLS/blob/04bec417e7f936ec475238c2e446cd81e42f4848/integrations/zsy_archive/adapter/codec.mbt.template) · [五组同输入对照](https://github.com/SUNhuixin-2007/MoonJLS/blob/04bec417e7f936ec475238c2e446cd81e42f4848/docs/DIFFERENTIATION.md)

**4、三个预期使用场景**

- **科研帧栈分析。** 将高位深帧栈归档，按帧号及矩形返回整数样本。对同一组 256×192 的四帧 16 位灰度数据，两路都用上游 0.10.1 查询同一 11×9 区域。整帧解码后裁剪读取 87,959 字节，归档首次读取 12,956 字节，含完整索引。两路无损结果均与原始区域逐样本一致。
- **工业近无损归档。** 输入多通道像素、有效性和允许误差 NEAR，分别保存瓦片和掩码。读出后，有效样本误差不超过 NEAR，缺失点恢复指定 NoData，并与同值的有效像素区分。
- **局部读取与损坏核验。** 输入已有归档及区域请求，校验所选块后返回样本。未选块损坏时健康区域仍可读，查询受损块或执行全量校验时报告错误。

**5、拟实现的核心功能** 已实现顺序写块、UInt64 索引、区域查询、掩码恢复及 CRC-32。本期拟复验同一 Reader 的连续查询开销。0.3.0 已发布到 Mooncakes，在新消费项目中通过 Wasm-GC 和 JS 安装及归档测试。兼容层已解除首版满范围 MAXVAL 限制，Annex E 编码和解码各通过 12/12。 [Mooncakes](https://mooncakes.io/docs/SHX-ai-nb/moonjls) · [MAXVAL=1000 输入输出](https://github.com/SUNhuixin-2007/MoonJLS/blob/04bec417e7f936ec475238c2e446cd81e42f4848/docs/MAXVAL_EVIDENCE.md) · [通过的 CI](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/47149272255)

**6、项目性质** 既有 MoonJLS 上的原创归档扩展。归档核心新增 982 行，MoonBit 适配和桥接模板新增 240 行，合计 1,222 行。工程生产核心共 6,796 行，其中 5,814 行为保留的兼容编解码层。 [规模统计](https://github.com/SUNhuixin-2007/MoonJLS/blob/04bec417e7f936ec475238c2e446cd81e42f4848/docs/ARCHIVE_SCOPE.json)

**7、参考项目与许可证** 实际依赖 moon_jpegls 0.10.1，历史编解码器移植自 CharLS 2.4.2，均采用 BSD-3-Clause。MoonDLT 衍生脚本采用 Apache-2.0，源码随附完整许可、NOTICE 和来源声明。[moon_jpegls](https://github.com/ZSY2221/moon_jpegls) · [CharLS](https://github.com/team-charls/charls/tree/2.4.2) · [MoonDLT](https://github.com/Bzdsrw-05/MoonDLT/tree/62a43f95125f39ed752f205c87a57d213f0d671c) · [许可记录](https://github.com/SUNhuixin-2007/MoonJLS/blob/04bec417e7f936ec475238c2e446cd81e42f4848/docs/LICENSING.md)

**8、GitHub 仓库与提交** 公开默认分支为 `main`。已按实际差异核查十个实质提交，均有文件变更且提交树互异。12 月 3 日另有归档实现、Linux 安装修复和冷目录安装核验的工程记录。 [项目仓库](https://github.com/SUNhuixin-2007/MoonJLS) · [提交历史](https://github.com/SUNhuixin-2007/MoonJLS/commits/main/) · [十个实质提交核查](https://github.com/SUNhuixin-2007/MoonJLS/blob/04bec417e7f936ec475238c2e446cd81e42f4848/docs/COMMIT_AUDIT.md)
