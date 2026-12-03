# Linux 干净环境的隔离工具链安装修复

材料日期：2026-12-03。

首次公开提交 a2e7d12 的 [云端运行](https://github.com/SUNhuixin-2007/MoonJLS/actions/runs/47060505531) 在归档真实依赖步骤失败：执行隔离 bin/moon 时 PermissionError。此前格式、严格静态检查、包含 Linux native 的全目标测试、分发检查、CharLS 与标准黄金检查均已通过；不能将部分成功写成整个 CI 成功。

重新读取并核验固定官方 Linux tar：SHA-256 为 aeb78ded1d5e25185ed788328cacef5e843a9ab923145523b7652e8d082f74fb，与既有固定摘要完全一致。包内 bin 与 bin/internal 目录是0775，但 moon、moonc、moonrun 等 ELF，包括 bin/internal/tcc，原始权限均为0664。五个 wasm 载荷也为0664，后者不应被当成原生可执行程序。逐项模式和文件头见 [TOOLCHAIN_LINUX_PERMISSIONS.json](TOOLCHAIN_LINUX_PERMISSIONS.json)。

修复安装流程在 Linux 执行版本检查之前，递归限定于该 SDK 的 bin 目录，对 ELF 或 #! 脚本且当前不可执行的真实文件仅补用户执行位。跳过 symlink、校验解析后路径仍在 bin 内；不修改 wasm 或其它数据，不放宽写权限。首次解包和已有安装缓存都经过该步骤。Windows 分支、固定包内容/摘要和上游依赖源码保持原样。

这属于工具链准备缺陷修复，不新增或改写 JPEG-LS 算法与归档格式。Windows 复验继续覆盖实际依赖、文件工具及统一回归；Linux 干净安装的最终证明以修复提交对应的 [最新自动检查](https://github.com/SUNhuixin-2007/MoonJLS/actions/workflows/check.yml) 为准。此页不提前宣称尚未完成的新运行通过。
