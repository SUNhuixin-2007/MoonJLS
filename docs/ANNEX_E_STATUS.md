# Annex E 编码器与解码器符合性记录

统一基线入口已经实际运行 T.87 规范表 E.2 的全部 12 组：当前记录为 **编码器 §8.2 12/12、解码器 §8.3 12/12**，见 [T87_BASELINE_CONFORMANCE.json](T87_BASELINE_CONFORMANCE.json)。报告对应本地源码，保留执行时间、文件摘要、工具与源码指纹；不是对尚未发布版本的注册表核验，也不是官方认证。

| 组号 | 官方码流 | 源图与参数 | 当前记录 |
| --- | --- | --- | --- |
| 1 | T8C0E0.JLS | TEST8.PPM；NEAR=0，ILV=0 | 编码、解码通过 |
| 2 | T8C1E0.JLS | TEST8.PPM；NEAR=0，ILV=1 | 编码、解码通过 |
| 3 | T8C2E0.JLS | TEST8.PPM；NEAR=0，ILV=2 | 编码、解码通过 |
| 4 | T8C0E3.JLS | TEST8.PPM；NEAR=3，ILV=0 | 编码、解码通过 |
| 5 | T8C1E3.JLS | TEST8.PPM；NEAR=3，ILV=1 | 编码、解码通过 |
| 6 | T8C2E3.JLS | TEST8.PPM；NEAR=3，ILV=2 | 编码、解码通过 |
| 7 | T8SSE0.JLS | TEST8R/TEST8GR4/TEST8BS2.PGM；异采样，NEAR=0 | 编码、解码通过 |
| 8 | T8SSE3.JLS | 同上；异采样，NEAR=3 | 编码、解码通过 |
| 9 | T8NDE0.JLS | TEST8BS2.PGM；NEAR=0，ILV=0，T1=T2=T3=9，RESET=31 | 编码、解码通过 |
| 10 | T8NDE3.JLS | TEST8BS2.PGM；NEAR=3，其余非默认参数同上 | 编码、解码通过 |
| 11 | T16E0.JLS | TEST16.PGM；16 位，NEAR=0，ILV=0 | 编码、解码通过 |
| 12 | T16E3.JLS | TEST16.PGM；16 位，NEAR=3，ILV=0 | 编码、解码通过 |

第 7/8 组返回各分量的独立尺寸与样本，未将异采样强制转换成同尺寸 RGB。无损结果逐样本匹配源图；近无损结果同时核对误差界与标准指定的独立参考重建数组。

## 两个方向分别验证

编码器 §8.2：使用表 E.2 的原始源图和规定参数，经 MoonJLS 编码，再交官方独立解码器。无损重建必须等于原图；近无损重建必须等于参考解码相应测试 JLS 得到的数组。测试不插入重启标记、不使用映射表，Pt=0。报告还记录本库输出熵数据与官方 JLS 对应编码段的比较，标记段差异不直接作为熵编码失败依据。

解码器 §8.3：由 MoonJLS 解码官方 JLS；无损比较原始源图，近无损比较官方独立解码器重建，均比较全部分量和全部样本。某一方向通过不替代另一方向。

## 第 9/10 组源图更正

规范表 E.2 指定的是 **TEST8BS2.PGM**，该文件实际包含在官方 `jlsimgV100.zip` 内。图包 README 把这两组描述为 TEST8 RGB，与规范表不一致。此前文档中的“原始 PGM 缺失”判断有误，现予更正；没有缺失原图，也不能以此豁免编码器测试。统一脚本使用实际存在的 TEST8BS2.PGM，以及 T1=T2=T3=9、RESET=31 的规定配置。

旧 [T87_ANNEX_E_VALIDATION.json](T87_ANNEX_E_VALIDATION.json) 是旧同尺寸文件入口的历史阶段记录：当时解码 10/12、异采样 2 项缺口、编码器未运行。它不能代表新增通用基线入口的当前结果，也不能覆盖当前源码指纹。该历史保留供追溯，当前验收使用上述新报告和脚本。

## 复现与证据范围

从 [ITU 官方 T.87 附件](https://www.itu.int/rec/T-REC-T.87-199806-I/en) 私下准备官方软件与图包。按照 [MAXVAL_EVIDENCE.md](MAXVAL_EVIDENCE.md) 核验参考程序，将图包解压到 `work/standards/jlsimgV100`，保留旁边的原始 ZIP，运行：

```sh
python scripts/t87_conformance.py
```

可用 `--case 7 --case 8` 只复查异采样；只有完整执行时才报告 `PASS_ALL_12`。报告保留源图和 JLS 摘要、每组参数、两个方向的结果、输出摘要以及执行前后源码一致性。更改生产代码后应重新运行，再使用新记录验收。

官方原始程序和图像仅保存在忽略的 `work/standards`，不随源码包分发。Annex E 是最小符合性图集，未穷尽映射、点变换、缩略格式、DRI/RST、DNL 和全部合法标记次序。这些机制通过[专项记录](T87_SYNTAX_VALIDATION.json)和[基线矩阵](BASELINE_PLAN.md)另行验收，不能由本页的 12/12 推出全部参数组合已验证。
