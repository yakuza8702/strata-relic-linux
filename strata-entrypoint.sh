#!/bin/sh
# strata-relic entrypoint — reads the same .env key style as the polystrata image so
# llama-swap can drive it with --env-file. Mount over nothing: run the image with
#   --entrypoint /strata-entrypoint.sh  -v <this file>:/strata-entrypoint.sh:ro
# and pass --env-file /data/.env.<profile>.
#
# Environment (all optional except when drafting):
#   GGUF_DIR        folder holding the trunk GGUF (single file or first shard)   (default /models)
#   CONTEXT         max context tokens                                           (default 65536)
#   KV              fp16 | bf16 | int8 | fp8 | q4_0 | k8v4  (q8_0 is NOT accepted here)   (default q4_0)
#   KV_RESIDENT     attention-cache rows kept in VRAM, rest streams from RAM     (default 16384)
#   PLE_GGUF        engram/PLE table GGUF; absolute or relative to GGUF_DIR      (default: none)
#   DRAFT_MODEL     DFlash2 drafter pack dir; absolute or relative to GGUF_DIR   (default: none)
#   VISION          no | cpu | on — enable picture input (--vision). The encoder is the separate
#                   strata-vision component; this binary has no --vision-tokens or mmproj flag.
#   EXPERT_PROFILE  static expert-profile file for CPU-resident experts; when set, adds
#                   --mmap-experts --expert-profile FILE (the engine's guard requires both
#                   together with --resident-cpu-experts, so we never pass that alone).
#   EXTRA_SETUP_FLAGS / EXTRA_USER_ARGS
#                   extra strata flags, appended verbatim (same keys as polystrata .env files)
#   STRATA_DF2_HEAD set to "native" in the .env to draft without a vocab file;
#                   otherwise --draft dflash2 needs --mtp-draft-vocab FILE or an --mtp DIR
#                   containing draft_vocab.bin (engine: generate.cpp requires one of them).
set -eu

GGUF_DIR=${GGUF_DIR:-/models}
CONTEXT=${CONTEXT:-65536}
KV=${KV:-q4_0}
KV_RESIDENT=${KV_RESIDENT:-16384}
PLE_GGUF=${PLE_GGUF:-}
DRAFT_MODEL=${DRAFT_MODEL:-}
VISION=${VISION:-no}
EXPERT_PROFILE=${EXPERT_PROFILE:-}

# Find the trunk: first shard of the GGUF folder, like the polystrata entrypoint. The engine
# reads sibling shards itself; mmproj files are never the trunk.
SHARD=""
if [ -d "$GGUF_DIR" ]; then
  SHARD=$(find "$GGUF_DIR" -maxdepth 2 -name "*-00001-of-*.gguf" 2>/dev/null | sort | head -1 || true)
  [ -n "$SHARD" ] || SHARD=$(find "$GGUF_DIR" -maxdepth 2 -name "*.gguf" ! -name "mmproj*" 2>/dev/null | sort | head -1 || true)
fi
if [ -z "$SHARD" ]; then
  echo "strata-relic: no trunk .gguf in $GGUF_DIR" >&2
  echo "  Mount the model's folder at /models, e.g.:" >&2
  echo "    -v /srv/.../ai-models/Qwen4-35B-A3B-Unbound-Q6_K:/models:ro" >&2
  exit 1
fi

resolve() {
  case "$1" in
    /*) printf '%s' "$1" ;;
    *)  printf '%s/%s' "$GGUF_DIR" "$1" ;;
  esac
}

set -- --serve \
  --native "$SHARD" --native-dense-gguf "$SHARD" \
  --kv "$KV" --max-context "$CONTEXT" --kv-resident "$KV_RESIDENT" \
  --ple-io direct --ple-ram-heads 0 \
  --prefill 2048 --vram-reserve-mib 480 --expert-cache auto

if [ -n "$PLE_GGUF" ]; then
  set -- "$@" --ple-gguf "$(resolve "$PLE_GGUF")"
fi
if [ -n "$DRAFT_MODEL" ]; then
  set -- "$@" --draft dflash2 --draft-model "$(resolve "$DRAFT_MODEL")" \
    --draft-conf 0.45 --spec 8 --draft-tap block-input --draft-fallback none
fi

case "$VISION" in
  no|off|""|0) ;;
  *) set -- "$@" --vision ;;
esac

if [ -n "$EXPERT_PROFILE" ]; then
  set -- "$@" --mmap-experts --expert-profile "$(resolve "$EXPERT_PROFILE")"
fi

echo "strata-relic: trunk $(basename "$SHARD") ctx=$CONTEXT kv=$KV ple=${PLE_GGUF:-none} draft=${DRAFT_MODEL:-none} vision=$VISION"
# shellcheck disable=SC2086
exec /usr/local/bin/strata "$@" ${EXTRA_SETUP_FLAGS:-} ${EXTRA_USER_ARGS:-}