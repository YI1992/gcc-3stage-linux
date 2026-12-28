#!/bin/bash

# -e: 出错退出; -u: 未定义变量报错; -o pipefail: 管道中任一命令失败即失败
# 调试时可在命令行追加: bash -x build.sh ...
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/sources.sh"

# 显式三元组：build=host=target，Linux 原生
HOST_TRIPLET=x86_64-pc-linux-gnu

JOBS=${JOBS:-$(nproc 2>/dev/null || echo 4)}
BOOT_CFLAGS="${BOOT_CFLAGS:--O2}"
STAGE1_CFLAGS="${STAGE1_CFLAGS:--O2}"

function pushd_build()
{
  mkdir -p "$1" && pushd "$1"
}

function run_logged()
{
  local log="$1"; shift
  echo ">>> $* (log: ${log})"
  if ! "$@" >"${log}" 2>&1; then
    echo "!!! failed: $*" >&2
    echo "----- tail of ${log} -----" >&2
    tail -n 100 "${log}" >&2
    exit 1
  fi
}

OUTPUT="${OUTPUT:-$(pwd)}"
SOURCE="$(pwd)/source"
BUILD="$(pwd)/build"
PREFIX="$(pwd)/prefix"
STAGE1_PREFIX="$(pwd)/stage1-prefix"
STAGE2_PREFIX="$(pwd)/stage2-prefix"
STAGE3_PREFIX="$(pwd)/stage3-prefix"
FINAL="$(pwd)/gcc-${GCC_VERSION}-linux-x86_64"
LOG_DIR="$(pwd)/logs"
mkdir -p "${LOG_DIR}"

# ---------------------------------------------------------------------------
# 级联 BUILD_ID：每层包含前一层的 ID
# ---------------------------------------------------------------------------
CORE_ID="$(cat <<EOF | sha256sum | cut -d' ' -f1
GCC=${GCC_VERSION}
GMP=${GMP_VERSION}
MPFR=${MPFR_VERSION}
MPC=${MPC_VERSION}
ISL=${ISL_VERSION}
ZSTD=${ZSTD_VERSION}
HOST=${HOST_TRIPLET}
LANGUAGES=c,c++,lto
BOOT_CFLAGS=${BOOT_CFLAGS}
STAGE1_CFLAGS=${STAGE1_CFLAGS}
EOF
)"
STAGE1_ID="$(echo "stage1:${CORE_ID}" | sha256sum | cut -d' ' -f1)"
STAGE2_ID="$(echo "stage2:${STAGE1_ID}" | sha256sum | cut -d' ' -f1)"
STAGE3_ID="$(echo "stage3:${STAGE2_ID}" | sha256sum | cut -d' ' -f1)"

download_all "${SOURCE}"

# ---------------------------------------------------------------------------
# 依赖库：GMP/MPFR/MPC/ISL/ZSTD，系统 gcc 构建，装到 PREFIX
# ---------------------------------------------------------------------------
DEPS_STAMP="${PREFIX}/.deps-complete"
DEPS_READY=0
if [ -f "${DEPS_STAMP}" ] \
   && [ "$(cat "${DEPS_STAMP}")" = "${CORE_ID}" ] \
   && [ -d "${PREFIX}/lib" ]; then
  echo ">>> dependencies already built (core id match), skipping"
  DEPS_READY=1
fi

if [ "${DEPS_READY}" -eq 0 ]; then

pushd_build "${BUILD}/zstd"
run_logged "${LOG_DIR}/zstd-configure.log" \
  cmake "${SOURCE}/zstd-${ZSTD_VERSION}/build/cmake" \
  -G Ninja                                       \
  -DCMAKE_BUILD_TYPE=Release                     \
  -DCMAKE_INSTALL_PREFIX="${PREFIX}"             \
  -DZSTD_BUILD_STATIC=ON                         \
  -DZSTD_BUILD_SHARED=OFF                        \
  -DZSTD_BUILD_PROGRAMS=OFF                      \
  -DZSTD_BUILD_CONTRIB=OFF                       \
  -DZSTD_BUILD_TESTS=OFF
run_logged "${LOG_DIR}/zstd.log" ninja -j"${JOBS}"
run_logged "${LOG_DIR}/zstd-install.log" ninja install
popd

pushd_build "${BUILD}/gmp"
run_logged "${LOG_DIR}/gmp-configure.log" \
  "${SOURCE}/gmp-${GMP_VERSION}/configure" \
  --build="${HOST_TRIPLET}"              \
  --host="${HOST_TRIPLET}"               \
  --prefix="${PREFIX}"                   \
  --disable-shared                       \
  --enable-static                        \
  --enable-fat                           \
  CC=gcc                                 \
  CFLAGS="-O2 -std=gnu17"
run_logged "${LOG_DIR}/gmp.log" make -j"${JOBS}"
run_logged "${LOG_DIR}/gmp-install.log" make install
popd

pushd_build "${BUILD}/mpfr"
run_logged "${LOG_DIR}/mpfr-configure.log" \
  "${SOURCE}/mpfr-${MPFR_VERSION}/configure" \
  --build="${HOST_TRIPLET}"              \
  --host="${HOST_TRIPLET}"               \
  --prefix="${PREFIX}"                   \
  --disable-shared                       \
  --enable-static                        \
  --with-gmp-build="${BUILD}/gmp"
run_logged "${LOG_DIR}/mpfr.log" make -j"${JOBS}"
run_logged "${LOG_DIR}/mpfr-install.log" make install
popd

pushd_build "${BUILD}/mpc"
run_logged "${LOG_DIR}/mpc-configure.log" \
  "${SOURCE}/mpc-${MPC_VERSION}/configure" \
  --build="${HOST_TRIPLET}"              \
  --host="${HOST_TRIPLET}"               \
  --prefix="${PREFIX}"                   \
  --disable-shared                       \
  --enable-static                        \
  --with-gmp="${PREFIX}"                 \
  --with-mpfr="${PREFIX}"
run_logged "${LOG_DIR}/mpc.log" make -j"${JOBS}"
run_logged "${LOG_DIR}/mpc-install.log" make install
popd

pushd_build "${BUILD}/isl"
run_logged "${LOG_DIR}/isl-configure.log" \
  "${SOURCE}/isl-${ISL_VERSION}/configure" \
  --build="${HOST_TRIPLET}"              \
  --host="${HOST_TRIPLET}"               \
  --prefix="${PREFIX}"                   \
  --disable-shared                       \
  --enable-static                        \
  --with-gmp-prefix="${PREFIX}"
run_logged "${LOG_DIR}/isl.log" make -j"${JOBS}"
run_logged "${LOG_DIR}/isl-install.log" make install
popd

echo "${CORE_ID}" > "${DEPS_STAMP}"
echo ">>> dependencies build complete"

fi

# ---------------------------------------------------------------------------
# GCC 3-stage bootstrap
# ---------------------------------------------------------------------------
GCC_BUILD_DIR="${BUILD}/gcc"

# 清理残留的 stage 目录，避免 stage1-start 冲突
# （上一次构建中断或缓存恢复后可能留下不完整的 stage 目录）
rm -rf "${GCC_BUILD_DIR}"/stage[123]-*

# ---- configure（显式三元组，不传 --disable-bootstrap）----
pushd_build "${GCC_BUILD_DIR}"
run_logged "${LOG_DIR}/gcc-configure.log" \
  "${SOURCE}/gcc-${GCC_VERSION}/configure" \
  --build="${HOST_TRIPLET}"              \
  --host="${HOST_TRIPLET}"               \
  --target="${HOST_TRIPLET}"             \
  --prefix="${FINAL}"                    \
  --with-gmp="${PREFIX}"                 \
  --with-mpfr="${PREFIX}"                \
  --with-mpc="${PREFIX}"                 \
  --with-isl="${PREFIX}"                 \
  --with-zstd="${PREFIX}"                \
  --enable-languages=c,c++,lto           \
  --disable-multilib                     \
  --disable-nls                          \
  --disable-werror                       \
  --enable-checking=release              \
  --enable-lto                           \
  --enable-tls                           \
  --enable-threads=posix                 \
  --enable-libgomp                       \
  --enable-libstdcxx-threads             \
  --disable-libstdcxx-pch                \
  --disable-libstdcxx-verbose            \
  BOOT_CFLAGS="${BOOT_CFLAGS}"           \
  STAGE1_CFLAGS="${STAGE1_CFLAGS}"

# ---- stage1 ----
STAGE1_STAMP="${GCC_BUILD_DIR}/.stage1-complete"
STAGE1_READY=0
if [ -f "${STAGE1_STAMP}" ] \
   && [ "$(cat "${STAGE1_STAMP}")" = "${STAGE1_ID}" ] \
   && [ -x "${GCC_BUILD_DIR}/stage1-gcc/xgcc" ]; then
  echo ">>> gcc stage1 already built (id match), skipping"
  STAGE1_READY=1
fi

if [ "${STAGE1_READY}" -eq 0 ]; then
  run_logged "${LOG_DIR}/gcc-stage1.log" make -j"${JOBS}" all-stage1
  run_logged "${LOG_DIR}/gcc-stage1-install.log" make -j"${JOBS}" install-stage1
  echo "${STAGE1_ID}" > "${STAGE1_STAMP}"
  echo ">>> gcc stage1 build complete"
fi

# ---- stage2 ----
STAGE2_STAMP="${GCC_BUILD_DIR}/.stage2-complete"
STAGE2_READY=0
if [ -f "${STAGE2_STAMP}" ] \
   && [ "$(cat "${STAGE2_STAMP}")" = "${STAGE2_ID}" ] \
   && [ -x "${GCC_BUILD_DIR}/stage2-gcc/xgcc" ]; then
  echo ">>> gcc stage2 already built (id match), skipping"
  STAGE2_READY=1
fi

if [ "${STAGE2_READY}" -eq 0 ]; then
  run_logged "${LOG_DIR}/gcc-stage2.log" make -j"${JOBS}" all-stage2
  run_logged "${LOG_DIR}/gcc-stage2-install.log" make -j"${JOBS}" install-stage2
  echo "${STAGE2_ID}" > "${STAGE2_STAMP}"
  echo ">>> gcc stage2 build complete"
fi

# ---- stage3 ----
STAGE3_STAMP="${GCC_BUILD_DIR}/.stage3-complete"
STAGE3_READY=0
if [ -f "${STAGE3_STAMP}" ] \
   && [ "$(cat "${STAGE3_STAMP}")" = "${STAGE3_ID}" ] \
   && [ -x "${GCC_BUILD_DIR}/stage3-gcc/xgcc" ]; then
  echo ">>> gcc stage3 already built (id match), skipping"
  STAGE3_READY=1
fi

if [ "${STAGE3_READY}" -eq 0 ]; then
  run_logged "${LOG_DIR}/gcc-stage3.log" make -j"${JOBS}" all-stage3
  run_logged "${LOG_DIR}/gcc-stage3-install.log" make -j"${JOBS}" install-stage3
  echo "${STAGE3_ID}" > "${STAGE3_STAMP}"
  echo ">>> gcc stage3 build complete"
fi

# ---- compare stage2 vs stage3（必须执行，验证编译器正确性）----
run_logged "${LOG_DIR}/gcc-compare.log" make compare

# ---- 用 stage3 构建运行时库并安装 ----
run_logged "${LOG_DIR}/gcc-runtime.log" make -j"${JOBS}" all
run_logged "${LOG_DIR}/gcc-install.log" make install
popd

# ---------------------------------------------------------------------------
# 打包
# ---------------------------------------------------------------------------
rm -rf "${FINAL}/share/info" "${FINAL}/share/man"

find "${FINAL}" -type f -name '*.la' -delete

find "${FINAL}" -type f -name '*.exe' -print0 | \
  xargs -0 -r strip --strip-unneeded 2>/dev/null || true

SEVENZ="$(command -v 7zr || command -v 7za || command -v 7zz || command -v 7z || true)"
if [ -z "${SEVENZ}" ]; then
  echo "7z/7za/7zr/7zz not found, skipping archive creation" >&2
else
  "${SEVENZ}" a -mx9 -mqs=on -mmt=on "${OUTPUT}/gcc-${GCC_VERSION}-linux-x86_64.7z" "${FINAL}" \
    -xr'!.*-complete'
fi

if [[ -v GITHUB_OUTPUT ]]; then
  echo "GCC_VERSION=${GCC_VERSION}" >>"${GITHUB_OUTPUT}"
  echo "STAGE1_ID=${STAGE1_ID}"     >>"${GITHUB_OUTPUT}"
  echo "STAGE2_ID=${STAGE2_ID}"     >>"${GITHUB_OUTPUT}"
  echo "STAGE3_ID=${STAGE3_ID}"     >>"${GITHUB_OUTPUT}"
fi