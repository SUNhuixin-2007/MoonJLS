> 历史材料。十二月赛请查阅[获初审通过的申报书](../PROPOSAL.md)与[当前验收说明](DECEMBER_ACCEPTANCE.md)。

# MoonJLS 邮件整改逐项本地验收记录

材料日期：2026 年 12 月 3 日。工程目录：D:/CodexProjects/MoonJLS。候选版本：0.3.0，源码已推送 GitHub，尚未发布 Mooncakes。

## 本地结论与实际交付范围

本地实现、统一回归、实际上游组合、独立解码和申报材料核对已完成。统一记录状态为 **PASS_WITH_LIMITATIONS**，执行完成时间为 2026-12-03T16:03:57.288498+08:00。该状态保留 Windows native 未运行及固定依赖不支持经典 wasm 的部署边界，不能简写成所有平台全部验证。

本次新增主职责是 **MoonJLS Archive：复用 JPEG-LS 的多帧分块归档与区域读取库**。实际消费者使用未修改的 ZSY2221/moon_jpegls@0.10.1；新增层负责瓦片组织、UInt64 索引、区域查询、NoData、CRC 和预算。根目录旧 codec 保留兼容和独立参考，不把重合算法再次当作新增项目价值。新稿不是只给旧 codec 改名：代码依赖、归档格式、读取行为和错误边界都有可运行证据。

本轮受验源码指纹：

    f37d4430dfe05176533f07f9661054c319b91be2d7f253b447429768a9943844

指纹范围包含生产代码、测试、配置、集成模板、脚本、固定语料和许可告知；排除报告、生成接口、构建与工作目录。报告产生时尚有未提交工作，内部记录的旧 git HEAD 是基准提交，不能替代文件指纹。执行后由导出脚本重新比较当前指纹，拒绝导出未经复验的改动。

## 三轮邮件问题的对应处理

| 邮件问题 | 本地实际整改 | 可核查证据 |
| --- | --- | --- |
| 仅承诺受限 MAXVAL，缺少完整基线目标和非满范围案例 | 保留并补齐完整 Part 1 通用入口：实际 MAXVAL、映射/续表、纯表/缩略、Pt、异采样、DNL、宽 DRI/DNL、LSE4 与标记次序；首版满范围限制不再被当成标准范围 | [基线矩阵](BASELINE_PLAN.md)、[MAXVAL 输入输出](MAXVAL_EVIDENCE.md)、[12组双向符合性](T87_BASELINE_CONFORMANCE.json)、语法与参数报告 |
| 复制 Apache 脚本未附完整许可 | 完整 Apache 文本、NOTICE、固定来源与修改告知继续随源码分发；新复用依赖另保留完整 BSD 许可、版权与边界，检查最终实际 ZIP | [许可说明](LICENSING.md)、根 LICENSES/、NOTICE、THIRD_PARTY.md；15项分发回归和导出 ZIP 检查 |
| 与 moon_jpegls 核心职责重合，缺少同输入对照与净贡献 | 真实调用同一发布库，不复制或修改它的生产 core；增加独立可寻址容器、有效性、范围查询及块级完整性。完整承认现有 codec/SDK/Native/栅格交换，不拿旧版缺口代表最新版 | [职责与五组对照](DIFFERENTIATION.md)、[真实依赖记录](ARCHIVE_UPSTREAM_VALIDATION.json)、[最新只读职责快照](ARCHIVE_ECOSYSTEM_SNAPSHOT.json)、[净贡献统计](ARCHIVE_SCOPE.json) |

固定依赖版本只为可复现；最新版只读文档核查与固定版本运行比较分开记录。没有执行最新版运行比较，也没有证明整个生态不存在其它归档方案。旧 C.5 小补丁保留为额外成果，不作为此次独立立项的主要依据，也不是归档运行前提。

## 最终源码的实际检查

| 检查范围 | 结果 |
| --- | --- |
| 全目标严格静态检查、格式、接口和示例 | 通过 |
| 根工程 Wasm / Wasm-GC / JS | 每个后端105/105，同一套测试不合并计算 |
| 其中归档核心 | 每个后端21/21，使用受控测试 codec 隔离存储层 |
| 未修改真实依赖适配器 | Wasm-GC 2/2、JS 2/2，纯 MoonBit 组合，不使用 JS Host 或替身编码器 |
| 实际归档与单幅 JLS 同输入场景 | 5/5，包含灰度、RGB、2通道和4通道 |
| 抽取真实 JLS 瓦片 | 10/10，上游、本项目保留参考核心、官方参考程序重建样本一致 |
| 损坏隔离、全缺失与预算 | 三主场景各5项，共15项通过 |
| 原始文件归档工具 | 7类场景通过：pack/inspect/crop/verify、不覆盖、损坏拒绝、失败清理 |
| 旧文件与通用基线文件工具 | 14类与7类分别通过 |
| T.87 Annex E | 编码器12/12、解码器12/12 |
| 语法与额外参数 | 82项；79组双向，另6组二通道sample输出；12组部分默认阈值双向 |
| 原有独立互操作 | CharLS 282组双向＋80组扩展；MAXVAL 144组双向 |
| 分发材料 | 15项回归通过，最终源码包再次检查完整许可与来源 |
| 检查期间源码稳定 | 前后指纹一致 |

原生 Windows 因缺少 MSVC C++ 工具链和 SDK 未运行。固定上游原清单不支持经典 wasm，实际适配器该项记录 NOT_SUPPORTED_BY_DEPENDENCY，未绕过清单。归档泛型核心可在经典 wasm 运行，不意味着固定上游组合也支持它。默认部署选择已调整为 wasm-gc。旧远程 CI 的 native 成功仅对应旧源码；本轮新 CI 等待用户推送后执行。

最小符合性图集与专项矩阵不等于全参数穷举或官方认证。旧官方程序不支持某些映射/Pt 机制，对应报告分开标记规范黄金、编码域重建与输出变换，不把移去头部后解码说成参考程序支持被移去的机制。

## 读取收益、代价和证据边界

三个主要同输入场景的首次归档查询总读取为12,956、15,342、24,979字节，均已计入头、元数据、尾和整个索引；对应单幅 JLS 为87,959、40,743、178,394字节。实际解码样本与请求范围逐项记录，证明只处理相交块。两组小图首次读取反而比单幅 JLS 更多，完整保留为反例，不宣传所有输入都更小或更快。整幅与多帧归档体积不直接比较压缩率，进程启动和 JSON 时间不拿来排名 codec 吞吐量。

超过4 GiB的记录是逻辑长度4,296,964,608字节的有效虚拟 Source，末帧块在UInt64偏移4,295,028,652处读取真实 JLS；没有写出同等大小的实盘文件，不能作为物理吞吐量验收。同步 Source 与 plan_region 可供宿主做异步预取，本轮没有实现完整 HTTP 客户端或浏览器产品。

NoData 由显式有效性保留，合法值恰等于 NoData 时仍可区分；无效源填充值归一恢复声明值，有效样本按 NEAR 验收。读端单凭归档不能重新证明相对原始输入的误差，默认写后核验和独立源样本比较分别记录。CRC 用于检测意外损坏，不是签名，不恢复坏像素。

## 工作量、提交与原稿保护

直接手写 MoonBit 生产核心共6,796严格有效行：归档核心982行，保留编解码器5,814行；上游适配90行与消费者桥150行模板另列，新增 MoonBit 净贡献合计1,222行。测试、脚本、文档、依赖、生成物和 work 副本不混入该生产口径。最终标准格式的换行会影响行数，行数不证明独立价值；工程超过4k与新增净贡献是两种事实，旧核心不冒称新增工作量。

已重新核对 [COMMIT_AUDIT.json](COMMIT_AUDIT.json) 所列十次实质历史提交：均在当前历史中、实际文件差异非空、树摘要与记录相符，无需用空提交或重复树补数。这些历史提交也不冒称全部属于新增归档。

11月30日原提交文件 out/MoonJLS-项目申报书-复审提交版.md 保留原样，SHA-256：

    d8b9e5d5f77f948f76d8e5f9dd3f7eba78312e8bab7943733c28b37485bcc29b

新增八项申报书见 [PROPOSAL.md](../PROPOSAL.md)，扩充稿见 [PROPOSAL_DETAILED.md](PROPOSAL_DETAILED.md)。本轮已按用户授权推送 GitHub；未发布 Mooncakes 或联系组委会。材料形成于12月3日，逾期补充、范围调整和生态差异是否获得认可，须由组委会决定，本地验收不能保证通过。

## 复验和本地导出

~~~sh
python scripts/validate.py
python scripts/export_local.py
python scripts/check_distribution.py --archive out/MoonJLS-Archive-本地完整源码.zip
~~~

完整机器记录：[LOCAL_VALIDATION.json](LOCAL_VALIDATION.json)。归档接口与格式：[ARCHIVE_API.md](ARCHIVE_API.md)、[ARCHIVE_FORMAT.md](ARCHIVE_FORMAT.md)。独立审查：[ARCHIVE_REVIEW.md](ARCHIVE_REVIEW.md)。分发 ZIP 不含工作缓存、依赖源码、官方原图/EXE、登录材料或个人联系方式。

统一检查逐项状态如下，NOT_RUN与不支持项不计作通过：

| 检查名 | 实际状态 |
| --- | --- |
| format | PASS |
| compile_all | PASS |
| test_wasm | PASS |
| test_wasm_gc | PASS |
| test_js | PASS |
| demo | PASS |
| interfaces | PASS |
| source_scale | PASS |
| archive_contribution_scale | PASS |
| distribution_license | PASS |
| distribution_regressions | PASS |
| independent_interop | PASS |
| t87_maxval | PASS |
| t87_syntax | PASS |
| t87_parameters | PASS |
| t87_partial_defaults | PASS |
| file_cli | PASS |
| baseline_file_cli | PASS |
| archive_upstream_reuse | PASS |
| archive_file_cli | PASS |
| t87_conformance | PASS |
| test_native | NOT_RUN |
| source_unchanged_during_validation | PASS |

## 推送后的 Linux 安装整改

首次源码提交已公开。首轮云端根工程测试（含 Linux native）通过，但整轮因固定 SDK 原始 ELF 权限0664而失败；实际适配器 native 仍未运行。已按真实包的目录、模式和 ELF/wasm 文件头补齐限定安装修复，见 [CI_BOOTSTRAP_FIX.md](CI_BOOTSTRAP_FIX.md)。本页本地完整复验已覆盖修复后源码；修复提交的云端最终状态见 [最新工作流](https://github.com/SUNhuixin-2007/MoonJLS/actions/workflows/check.yml)，不把首轮部分成功当作整轮通过。

新增冷消费者回归已随本轮完整复验执行：全新模块起始无依赖目录和构建输出，首次构建后全部九个生产源码逐字节核对固定发布包；随后真实适配器、五组场景与七类文件工具继续通过。全局下载缓存可能复用，不将其描述为全新机器。该回归用于防止首次构建前误查未安装源码被暖缓存掩盖。
