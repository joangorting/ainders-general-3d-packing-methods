# One-Command Linux Cross-Verification & Asterisk-Conversion Kit
# Targets:
#   - Tao 102b v2.0.0 (Regular Octahedra,    <= 0.972854901, DOI 10.5281/zenodo.25448100, aiXiv:2612.07821)
#   - Tao 102c v2.0.0 (Regular Dodecahedra,  <= 0.936902555, DOI 10.5281/zenodo.25448104, aiXiv:2612.07820)
#   - Tao 102e v1.0.0 (Regular Cuboctahedra, <= 0.960157007, DOI 10.5281/zenodo.25485097, aiXiv:2612.08209)
# Zero hardcoded host paths; supports x86_64 and arm64 Linux.
# Note: Tracks Ubuntu 24.04 apt packages and elan installer while pinning Lean to leanprover/lean4:v4.33.1.

FROM ubuntu:24.04

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

ENV DEBIAN_FRONTEND=noninteractive \
    TZ=UTC \
    ELAN_HOME=/opt/elan \
    PATH=/opt/elan/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# 1. System toolchains: GCC 14, Clang 19 (via Ubuntu archive or LLVM apt repo), Python 3.12 + SymPy/mpmath/NumPy, binutils
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      gnupg \
      lsb-release \
      software-properties-common \
      build-essential \
      g++-14 \
      binutils \
      make \
      unzip \
      git \
      zstd \
      python3 \
      python3-pip \
      python3-sympy \
      python3-mpmath \
      python3-numpy \
    && (apt-get install -y --no-install-recommends clang-19 \
        || (curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key | gpg --dearmor -o /usr/share/keyrings/llvm-archive-keyring.gpg \
            && echo "deb [signed-by=/usr/share/keyrings/llvm-archive-keyring.gpg] http://apt.llvm.org/noble/ llvm-toolchain-noble-19 main" \
               > /etc/apt/sources.list.d/llvm-19.list \
            && apt-get update \
            && apt-get install -y --no-install-recommends clang-19)) \
    && rm -rf /var/lib/apt/lists/*

# 2. Install elan & pinned Lean v4.33.1 (includes built-in leanchecker)
RUN curl -fsSL https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh \
      | sh -s -- -y --no-modify-path --default-toolchain leanprover/lean4:v4.33.1 \
    && lean --version \
    && lake --version \
    && command -v leanchecker

# 3. Verify toolchain versions during image build (no silent pipe-truncation failures)
RUN g++-14 --version \
    && clang++-19 --version \
    && python3 --version \
    && python3 -c "import sympy, mpmath, numpy; print('sympy', sympy.__version__, 'mpmath', mpmath.__version__, 'numpy', numpy.__version__)"

COPY verify_released_v2.sh /usr/local/bin/verify_released_v2.sh
RUN chmod +x /usr/local/bin/verify_released_v2.sh \
    && /usr/local/bin/verify_released_v2.sh --self-test

WORKDIR /verify
ENTRYPOINT ["/usr/local/bin/verify_released_v2.sh"]
CMD ["--target", "all", "--compiler", "both", "--mode", "spot", "--slabs", "2"]
