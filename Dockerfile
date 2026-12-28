# syntax=docker/dockerfile:1
#
# strata-relic on Linux — WarinThunder's performance patch over Niko1221/Strata v0.2.37
# (pinned revision 7c98495a367b22cd968bb46f0a474058dbaf377b, engine 0.1.89), built exactly
# as the fork's patches/LINUX.md describes: both git-format patches applied, Ninja + CUDA
# arch 86 (RTX 30-series), Release, and the documented STRATA_* cmake flags.
#
#   builder stage : clone Strata at the pinned revision, apply patches/, cmake + ninja build
#   runtime stage : the strata binary on the matching CUDA 13.5.1 runtime base
#
# Run (host needs NVIDIA driver r580+ and the NVIDIA Container Toolkit):
#   docker run -d --gpus all \
#     --ulimit memlock=-1:-1 --shm-size 2g --stop-timeout 120 \
#     -v /path/to/models:/models:ro \
#     ghcr.io/yakuza8702/strata-relic-linux:latest \
#     --serve --native /models/qwen4-iq3_xxs.gguf ... (full flag list in README.md)

ARG CUDA_VERSION=13.5.1
ARG STRATA_REV=7c98495a367b22cd968bb46f0a474058dbaf377b

FROM nvidia/cuda:${CUDA_VERSION}-devel-ubuntu24.04 AS builder

# Stage-scoped re-declaration: ARGs declared before the first FROM are only visible
# to FROM lines, not inside build stages. Without this, ${STRATA_REV} expands empty
# and the fetch silently grabs the default branch tip instead of the pinned revision.
ARG STRATA_REV=7c98495a367b22cd968bb46f0a474058dbaf377b

RUN apt-get update && apt-get install -y --no-install-recommends \
        git cmake ninja-build ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
# Fetch exactly the pinned revision (shallow, by sha — GitHub allows fetching any sha).
RUN mkdir upstream && cd upstream \
    && git init -q \
    && git remote add origin https://github.com/Niko1221/Strata.git \
    && git fetch --depth 1 origin "${STRATA_REV}" \
    && git checkout -q FETCH_HEAD \
    && test "$(git rev-parse HEAD)" = "${STRATA_REV}"

# The fork's patches, vendored from KyokoTanaami/strata-relic@8e3fa15 (patches/LINUX.md).
COPY patches/custom-strata-vs-v0.2.37.patch patches/linux-gcc-build-fix.patch /src/patches/
RUN git -C upstream apply /src/patches/custom-strata-vs-v0.2.37.patch \
    && git -C upstream apply /src/patches/linux-gcc-build-fix.patch

# Exactly the cmake invocation from patches/LINUX.md (CUDA arch 86 = RTX 30-series).
RUN cmake -S upstream/engine -B build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release -DCMAKE_CUDA_ARCHITECTURES=86 \
      -DSTRATA_ENABLE_CUDA=ON -DSTRATA_PORTABLE=ON -DSTRATA_GEOMETRY=q4_lite \
      -DSTRATA_WINDOW_MAX_T=64 -DSTRATA_BUILD_TESTS=OFF -DSTRATA_Q4S=ON \
      -DSTRATA_Q6K_EXPERTS=ON -DSTRATA_NATIVE_EXPERTS=ON \
      -DSTRATA_OWN_CPU_QUANT=ON -DSTRATA_WERROR=OFF \
    && cmake --build build --target strata --parallel \
    && install -Dm755 "$(find build -type f -name strata -perm -u+x | head -n1)" /out/strata

FROM nvidia/cuda:${CUDA_VERSION}-runtime-ubuntu24.04

ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# The binary needs libcudart.so.13 / libcublas.so.13 (this base carries them) and
# libcuda.so.1 (the host NVIDIA driver, passed through by the container toolkit).
COPY --from=builder /out/strata /usr/local/bin/strata
COPY configs/ /opt/strata/configs/

ENTRYPOINT ["/usr/local/bin/strata"]
CMD ["--help"]