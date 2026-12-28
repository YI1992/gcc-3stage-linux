# gcc-3stage-linux

在 Linux 上原生构建 GCC 的 3-stage bootstrap（`build=host=target=x86_64-pc-linux-gnu`），显式三元组，级联缓存，可通过 GitHub Actions 自动构建并发布。

## 设计说明

本项目由 **DeepSeek** 帮助设计和实现。构建脚本的工程化风格（`run_logged` 日志封装、显式三元组、级联 BUILD_ID、stamp 缓存）参考了作者现有的 MinGW-w64 交叉工具链构建方案，并针对 GCC 3-stage bootstrap 的特点做了调整。

## 什么是 3-stage bootstrap

GCC 的 3-stage bootstrap 是用编译器自身编译自身，分三个阶段：

1. **stage1**：用系统已有的 C/C++ 编译器（如 g++）编译整个 GCC 源码，生成 stage1 编译器。
2. **stage2**：用 stage1 编译器再次编译 GCC 源码，生成 stage2 编译器。
3. **stage3**：用 stage2 编译器第三次编译 GCC 源码，生成 stage3 编译器。

最后执行 `make compare`，比较 stage2 和 stage3 的目标文件是否一致。如果一致，说明编译器能正确编译自身，是“自举”成功的标志。

本项目显式指定三元组 `x86_64-pc-linux-gnu`（`--build`/`--host`/`--target` 都传），避免 `config.guess` 在 CI 容器里猜测错误导致构建不可复现。

## 构建内容

- **GCC 16.2.0**：`--enable-languages=c,c++,lto`，`--enable-checking=release`，`--enable-lto`，`--enable-tls`，`--enable-threads=posix`，`--enable-libgomp`。
- **依赖库**：GMP 6.3.0、MPFR 4.2.2、MPC 1.4.1、ISL 0.28.1、Zstd 1.6.0，用系统 gcc 构建，装到 `prefix/`。
- **3-stage bootstrap**：stage1/stage2/stage3 分别编译、安装，最后 `make compare` 验证一致性。

## 缓存策略

采用**级联 BUILD_ID**：
CORE_ID → STAGE1_ID → STAGE2_ID → STAGE3_ID

每层包含前一层的 ID。当核心组件版本或 configure 参数变化时，`CORE_ID` 变，`STAGE1_ID` 变，stage1 重建；stage1 重建后 `STAGE1_ID` 变，stage2 的 stamp 不匹配，自动重建；以此类推。级联失效保证不会出现“stage1 变了但 stage2 用旧缓存”的不一致。

GitHub Actions 缓存 `build/`（含各 stage 的产物和 stamp）和 `prefix/`（依赖库），key 用 `hashFiles('sources.sh', 'build.sh')`。缓存命中后，`build.sh` 的 stamp 判断决定哪些 stage 跳过，`make compare` 始终执行。

## 使用

### 本地构建

```bash
./build.sh
产物在 gcc-16.2.0-linux-x86_64/，打包为 gcc-16.2.0-linux-x86_64.7z。

GitHub Actions
push tag（gcc-*）触发构建并发布 draft release。

workflow_dispatch 手动触发，指定 tag 名。

环境变量
变量	默认值	说明
JOBS	nproc	并行编译数
BOOT_CFLAGS	-O2	stage2/stage3 的编译优化级别
STAGE1_CFLAGS	-O2	stage1 的编译优化级别
OUTPUT	当前目录	7z 包输出目录

文件	说明
build.sh	构建脚本：依赖库 → GCC 3-stage bootstrap → compare → 打包
sources.sh	源码版本、SHA256、下载、校验、解包
build-toolchain.yml	GitHub Actions workflow：构建、缓存、上传 artifact、发布 release

注意事项
构建时间：首次 3-stage bootstrap 可能 3-4 小时（取决于 JOBS 和 runner 性能）。缓存命中后大幅缩短（stage1/stage2/stage3 跳过，只执行 make compare + make all + make install）。

make compare 必须执行：这是 3-stage bootstrap 验证编译器正确性的核心步骤，不要跳过。如果比较失败，说明 stage2 编译器有 bug，构建不通过。

三元组显式化：--build/--host/--target 都传 x86_64-pc-linux-gnu，避免 config.guess 在 CI 容器里猜错。

缓存体积：build/ 含三个 stage 的产物，可能 1-2GB；prefix/ 含依赖库。GitHub Actions 缓存上限 10GB，注意监控用量。

timeout-minutes: 480：3-stage bootstrap 首次构建可能接近 4 小时，留足余量。

致谢
构建脚本的工程化风格（run_logged、stamp 缓存、显式三元组）参考了作者现有的 MinGW-w64 交叉工具链构建方案。

3-stage bootstrap 的流程和 make compare 验证机制来自 GCC 官方文档。

本项目的设计、实现和文档由 DeepSeek 协助完成。

许可证
MIT License


