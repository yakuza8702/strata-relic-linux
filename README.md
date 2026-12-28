# strata-relic-linux

Linux build of **strata-relic** — WarinThunder's performance patch over
[Niko1221/Strata](https://github.com/Niko1221/Strata) v0.2.37 (pinned revision
`7c98495a367b22cd968bb46f0a474058dbaf377b`, engine `0.1.89`) — built for RTX 30-series
(CUDA arch 86) exactly as the fork's
[patches/LINUX.md](https://github.com/KyokoTanaami/strata-relic/blob/main/patches/LINUX.md)
describes: both git-format patches applied, Ninja + CUDA 13.5.1, Release, and the documented
`STRATA_*` cmake flags.

The `docker-image` workflow builds it on every push to `main` (and on `v*` tags / manual
dispatch) and publishes to GHCR:

- `ghcr.io/yakuza8702/strata-relic-linux:v0.2.37` — the pinned upstream version number
- `ghcr.io/yakuza8702/strata-relic-linux:latest`

## Requirements on the server

- NVIDIA driver **r580+** (CUDA 13 minimum) and the NVIDIA Container Toolkit
- An RTX 3060 — the image is built for sm_86. Other Ampere cards work by rebuilding with a
  different `-DCMAKE_CUDA_ARCHITECTURES` in the Dockerfile.

## Files you need on the host

| What | Where it comes from | Flag |
|---|---|---|
| Trunk GGUF (Qwen4-35B-A3B) | your existing shard file, or ISTA-DASLab GSQ-RCO IQ3_XXS (14.03 GB) | `--native` + `--native-dense-gguf` (same file for both) |
| Engram/PLE table GGUF | Unsloth Q5_1 (15.36 GB); your BF16-based one works too, just heavier | `--ple-gguf` |
| DFlash2 drafter pack | [KyokoTanaami/Universal-Qwen4-35B-A3B-DFlash2](https://huggingface.co/KyokoTanaami/Universal-Qwen4-35B-A3B-DFlash2) (Apache-2.0) | `--draft-model` |
| Draft vocabulary | `draft_vocab_latin.bin` — what the author's Linux profile used | `--mtp-draft-vocab` |
| Expert profile | from the engine's component pack | `--expert-profile` |

## Run

```sh
docker pull ghcr.io/yakuza8702/strata-relic-linux:latest

docker run -d --gpus all --name strata \
  --ulimit memlock=-1:-1 --shm-size 2g --stop-timeout 120 \
  -v /path/to/models:/models:ro \
  ghcr.io/yakuza8702/strata-relic-linux:latest \
  --serve \
  --native /models/qwen4-iq3_xxs.gguf \
  --native-dense-gguf /models/qwen4-iq3_xxs.gguf \
  --ple-gguf /models/engram-q5_1.gguf \
  --ple-io direct --ple-ram-heads 0 \
  --kv q4_0 --kv-resident 16384 --max-context 262144 \
  --prefill 2048 --vram-reserve-mib 480 --resident-experts \
  --expert-cache auto --draft dflash2 \
  --draft-model /models/dflash2-pack \
  --mtp-draft-vocab /models/draft_vocab_latin.bin \
  --draft-conf 0.45 --spec 8 --draft-tap block-input
```

`configs/rtx3060-12gb-linux.json` (shipped inside the image at `/opt/strata/configs/`) is the
same launch as a reference file — the author's `rtx3060-12gb-best.json` adjusted for Linux.
Fill its `<MODEL_GGUF>` / `<ENGRAM_TABLE_GGUF>` / `<DRAFTER_PACK>` / `<EXPERT_PROFILE>` /
`<COMPONENTS_DIR>` placeholders with your paths.

Without `--serve` the engine runs in plain stdin/stdout mode (the v0.1.0 release form); pipe
prompts in and read tokens out. With `--serve` it starts server mode — check `strata --help`
for its listen flag/port and add `-p` to the docker run accordingly.

## Linux differences from the Windows profile

- `--ple-ram-heads` must be **0**: pinning Engram heads in RAM is Windows-only in this patch;
  on Linux the table is read straight off disk (`--ple-io direct`). The author's Linux bench
  kept 96% of overall speed that way with 0 GiB pinned.
- Ranked host memory, promotion/resident shadow buffers and the serve timer are no-ops on
  Linux (listed in the config for fidelity; they do nothing).
- The author's Linux profile ran `--max-context 65536` on a 16 GB machine. With 51 GB RAM you
  can start at 262144 and drop it if a run does not fit.

## Build by hand (optional — CI already does this)

```sh
docker build -t strata-relic-linux .
```

The builder stage clones Strata at the pinned revision, applies `patches/*.patch`, and runs
the exact cmake invocation from patches/LINUX.md with `-DCMAKE_CUDA_ARCHITECTURES=86`.