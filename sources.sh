#!/bin/bash
# 源码版本控制 / 校验 / 下载 / 解包
# 被 build.sh 以 source 方式引入，不单独执行。
#
# 用法:
#   source ./sources.sh
#   download_all "${SOURCE}"
#   fetch <url> <sha256> <dir>
#   extract <archive> <dir>
#   ensure <url> <sha256> <dir> <expect>

# ---------------------------------------------------------------------------
# 版本与校验值
# ---------------------------------------------------------------------------
ZSTD_VERSION=1.6.0
ZSTD_SHA256=2ba599ae2a257976278e7e71e998433a387bfd18aa7b78678229fd5d84f5e9b8

GMP_VERSION=6.3.0
GMP_SHA256=a3c2b80201b89e68616f4ad30bc66aee4927c3ce50e33929ca819d5c43538898

MPFR_VERSION=4.2.2
MPFR_SHA256=b67ba0383ef7e8a8563734e2e889ef5ec3c3b898a01d00fa0a6869ad81c6ce01

MPC_VERSION=1.4.1
MPC_SHA256=91204cd32f164bd3b7c992d4a6a8ce6519511aadab30f78b6982d0bf8d73e931

ISL_VERSION=0.28.1
ISL_SHA256=e8cd19c1647f98eeb331542b057507e6ed7159288ae0012781d7a481992a16ff

GCC_VERSION=16.2.0
GCC_SHA256=e6738e29597f733270731aa90600f37ffdc045079dfc27ec7e8192cc81085c3e

# ---------------------------------------------------------------------------
# 下载 + 校验
# ---------------------------------------------------------------------------
function fetch()
{
  local url="$1" sha256="$2" dir="$3"
  local file="${url##*/}"
  local path="${dir}/${file}"

  mkdir -p "${dir}"

  if [ -f "${path}" ]; then
    if echo "${sha256}  ${path}" | sha256sum -c - >/dev/null 2>&1; then
      echo ">>> ${file} already present and verified" >&2
      echo "${path}"
      return 0
    else
      echo ">>> ${file} exists but SHA256 mismatch, re-downloading" >&2
      rm -f "${path}"
    fi
  fi

  echo ">>> downloading ${url}" >&2
  curl -fL --no-progress-meter --retry 3 --retry-delay 5 "${url}" -o "${path}" >&2

  if ! echo "${sha256}  ${path}" | sha256sum -c - >/dev/null 2>&1; then
    echo "!!! SHA256 mismatch after download: ${file}" >&2
    rm -f "${path}"
    exit 1
  fi

  echo ">>> ${file} downloaded and verified" >&2
  echo "${path}"
}

# ---------------------------------------------------------------------------
# 解包
# ---------------------------------------------------------------------------
function extract()
{
  local archive="$1" dir="$2"
  mkdir -p "${dir}"
  case "${archive##*.}" in
  gz|tgz)
    tar --warning=none -xzf "${archive}" -C "${dir}"
    ;;
  bz2)
    tar --warning=none -xjf "${archive}" -C "${dir}"
    ;;
  xz)
    tar --warning=none -xJf "${archive}" -C "${dir}"
    ;;
  *)
    echo "Unsupported archive type: ${archive}" >&2
    exit 1
    ;;
  esac
}

# ---------------------------------------------------------------------------
# 下载 + 校验 + 解包（幂等）
# ---------------------------------------------------------------------------
function ensure()
{
  local url="$1" sha256="$2" dir="$3" expect="$4"
  local archive
  archive="$(fetch "${url}" "${sha256}" "${dir}")"

  if [ -d "${dir}/${expect}" ]; then
    echo ">>> ${expect} already extracted" >&2
    return 0
  fi

  echo ">>> extracting ${archive##*/} -> ${dir}/${expect}" >&2
  extract "${archive}" "${dir}"

  if [ ! -d "${dir}/${expect}" ]; then
    echo "!!! expected directory ${dir}/${expect} not found after extraction" >&2
    exit 1
  fi
}

# ---------------------------------------------------------------------------
# 下载并解包全部源码到 $1
# ---------------------------------------------------------------------------
function download_all()
{
  local dir="$1"
  ensure https://github.com/facebook/zstd/releases/download/v${ZSTD_VERSION}/zstd-${ZSTD_VERSION}.tar.gz            ${ZSTD_SHA256}    "${dir}" "zstd-${ZSTD_VERSION}"
  ensure https://ftp.gnu.org/gnu/gmp/gmp-${GMP_VERSION}.tar.xz                                                      ${GMP_SHA256}     "${dir}" "gmp-${GMP_VERSION}"
  ensure https://ftp.gnu.org/gnu/mpfr/mpfr-${MPFR_VERSION}.tar.xz                                                   ${MPFR_SHA256}    "${dir}" "mpfr-${MPFR_VERSION}"
  ensure https://ftp.gnu.org/gnu/mpc/mpc-${MPC_VERSION}.tar.xz                                                      ${MPC_SHA256}     "${dir}" "mpc-${MPC_VERSION}"
  ensure https://libisl.sourceforge.io/isl-${ISL_VERSION}.tar.xz                                                    ${ISL_SHA256}     "${dir}" "isl-${ISL_VERSION}"
  ensure https://ftp.gnu.org/gnu/gcc/gcc-${GCC_VERSION}/gcc-${GCC_VERSION}.tar.xz                                   ${GCC_SHA256}     "${dir}" "gcc-${GCC_VERSION}"
}