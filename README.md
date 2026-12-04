# DeepSeek-V4.1-Flash-1017 on 4× NVIDIA DGX Spark (Pico v2 `spark-max`)

<p align="center">
  <img src="https://img.shields.io/badge/model-DeepSeek--V4.1--Flash--1017-0f172a?style=flat-square&labelColor=000000" alt="Model">
  <img src="https://img.shields.io/badge/hardware-4x%20NVIDIA%20DGX%20Spark%20(GB10)-76b900?style=flat-square&labelColor=000000" alt="Hardware">
  <img src="https://img.shields.io/badge/prefill-17.5K%20tok%2Fs%20cold%20%7C%203.49M%20cached-2563eb?style=flat-square&labelColor=000000" alt="Prefill">
  <img src="https://img.shields.io/badge/decode-257--282%201u%20%7C%201,860%20SLO%20%7C%202,015%20copies-16a34a?style=flat-square&labelColor=000000" alt="Decode">
  <img src="https://img.shields.io/badge/context-1M%20tokens%20(126%20slots,%200%20swap)-7c3aed?style=flat-square&labelColor=000000" alt="Context">
  <img src="https://img.shields.io/badge/API%20%2F%20AIME-150%2F150%20API%20%7C%2028%2F30%20AIME-0891b2?style=flat-square&labelColor=000000" alt="API & AIME">
  <img src="https://img.shields.io/badge/license-MIT-f59e0b?style=flat-square&labelColor=000000" alt="License">
</p>

Complete, reproducible **4× NVIDIA DGX Spark** recipe and standalone **Pico v2 (`spark-max` Wave 11)** fork for **`deepseek-ai/DeepSeek-V4.1-Flash-1017`** (official or Keys-abliterated `wo_b` L10–35 overlay) over a **switchless 200G ConnectX-7 RoCEv2 ring**:

- **17,190 tok/s** cold prefill at 36K (**17,549 tok/s** raw / **17,020 tok/s** std at 128K, **17,162 tok/s** at 198K, **16,643 tok/s** at 256K, **16,269 tok/s** at 512K, **15,273 tok/s** at 813K), and **14,640 tok/s** at **~1M (`960,944` tokens in 65.6 s)** via Blackwell `128×128×128` 3-stage MXFP4 GEMMs (`DSGB10_PF_DENSE_FP4=12`, `DSGB10_PF_MHC_R=16`) — **0.275 s cached TTFT** (`100.0%` prefix hit, **3.49M eff tok/s**, **238.4× speedup**) at bit-exact `0.02097` prefill KL!
- **2,015.3 tok/s** `bench_t copies 126` & **1,860.2 tok/s Goodput OFF @ `c=126`** (`17.6 tok/s` mean / `15.3` min, `1.28 s` TTFT p95 — **passing Goodput SLO at ALL 23 concurrency levels `1 → 126` streams!**) and **1,474.4 tok/s Goodput ON @ `c=104` SLO PASS (`1,549.1` peak @ `c=126`, `1.74 s` p95)** with 100% exact batch argmax (`DSGB10_RELAX_BATCH=0`, `DSGB10_WIDE=640`, `DSGB10_DRAFT_FP4=111`, `DSGB10_WIDE_FP4=15`, `DSGB10_WIDE_PIPE=4`)! Single-user decode reaches **244.2 tok/s** std OFF (**257.4 median / 281.6 peak** code), **520.6 tok/s** verbatim file edits & OpenAI `prediction` (`+62%`), and **199.6–211.3 tok/s** decode at **813K–961K context**.
- **150/150 (100.0%) OpenAI API, Tools, JSON & Logprobs Conformance (`a71a53a` + `079651a`):** Wired `logprobs`/`top_logprobs` (`0..=20`), `GET /v1/models/{id}` + strict `model` 400/404 validation, strict OpenAI schema validation, `parallel_tool_calls: false` enforcement, zero-buffering streaming + non-streaming markdown fence stripping (`JsonFenceFilter`), and wire `FLAG_EXACT` / device `kSampExact` forcing exact sampling on every `response_format: json_object` / `json_schema` request (`0` DSML leaks, `100%` valid JSON).
- **28/30 (93.3%) AIME 2025 & AIME 2024 Math @ `c=8` (`27/30` @ `c=1`) — Zero Wrong Answers Across 90 Solves (`bdff4b7`):** Per-slot GPU `DSGB10_THINK_EXACT=1` guard enforces exact argmax inside `<think>...</think>` while preserving full `MOE_PRUNE` + `OEA` speed — lifting AIME 2025 `c=8` from `23/30 → 28/30` (`407.3 tok/s`, matching the lossless 1120 recipe at 4× the concurrency!), AIME 2025 `c=1` `25/30 → 27/30` (`159.5 avg / 198.5 peak tok/s`), and AIME 2024 `c=8` `28/30` (`370.8 tok/s`) with `83/83 (100.0%)` accuracy on every completed solve (`0` errors).
- **126-Slot Concurrency, Dual-1M Profile & Collision-Free Vision Prefix Caching (`0d71887`):** Scales to `126` slots (`1× 1M + 125× 64K = 141 <= 144` units, `439.5–446.2 GiB` peak RAM, `0.0 MiB` swap & `10.6–12.9 GiB` OS `MemAvailable` @ `961K`), supports tunable **`SLOTS=82 BIG_SLOTS=2`** (`2× 1M + 80× 64K` verified with 2 simultaneous 77K requests in `9.00 s`), and adds collision-free multi-turn Vision Prefix Caching + inline ViT LRU cache (**`3.11×–7.63×`** faster warm image follow-ups, `0.135–0.141 s` TTFT, `0` hash collisions).
- **100%-Lossless Packed Cold + Warm-Prefix / Packed CED Burst Prefill (`ee83678` + `d33bb5e`):** Cuts 8-way mixed-length cold burst p99 TTFT **`6.64×`** (`5,175 → 783 ms`) and 16-agent 7.1K shared-system-prompt warm burst p95 TTFT **`4.40×`** (`3,261 → 742 ms`, `16/16` exact recall).
- **Hardware ConnectX-7 ASIC Hairpin (`DSGB10_RING_DIRECT=3`):** Eliminates CPU relays on a switchless 4-Spark ring (`2.30 µs` 2-hop RDMA latency, `13.0 GB/s` per domain, **0 drops / 0 software packets**).
- **Two one-line profiles in `.env`:** `PROFILE=max-speed` (default — Wave 11 `1,860.2` OFF @ 126u / `2,015` copies / `1,474.4` ON @ 104u, `17.5K` cold prefill, `150/150` API, `28/30` AIME, exact `0.0210` / `0.1061` nats KL) and `PROFILE=lossless` (strictly exact FP16/BF16 attention & decode, `0.0000` KL, keeping lossless ConnectX-7 hairpin, `HEAD_GEMM=1`, `WIDE_PIPE=4`, `WIDE_ATTN_PIPE=2`, `COPY=1` exact-solo, `DRAFT_FP4=111`, 126 slots / `WIDE=640`, vision prefix caching, and lossless packed cold + warm/CED burst prefill).

Full benchmark report & raw telemetry: [results/BENCHMARK_REPORT.md](results/BENCHMARK_REPORT.md) · [results/full-bench.json](results/full-bench.json) · [results/kl_comparison.json](results/kl_comparison.json).  
Upstream Pico v2 documentation: [docs/UPSTREAM_PICO_README.md](docs/UPSTREAM_PICO_README.md) · [ds41f-4xgx10-switchless/README.md](ds41f-4xgx10-switchless/README.md).

---

## Headline Performance Progression

| Workload | Pico v2 Base (`922dddb1`) | Wave 8 (`4364327`) | Wave 9 (`7cf112d`) | Wave 10 (`f1a4526`) | **Wave 11 `spark-max` (`079651a`)** | Gain vs v2 Base |
|---|---:|---:|---:|---:|---:|---:|
| Active slots / Dual-1M / Swap @ 961K | `16` / — | `60` + `COPY=1` | `72` + `COPY=1` | `96` (`0.0 MiB`) | **`126` (`141/144` u; or `82` w/ `2×1M`) / `0.0 MiB` swap** | **7.9× slots** |
| Cold prefill, 36K / 128K / 198K–256K | 10,293 / — / — | 16.6K / 16.0K / 16.0K | 16.4K / 15.4K / 15.4K | 16.4K / 16.2K / 16.1K | **17,190 / 17,549 (`17.0K` std) / 17,162 tok/s** | **+67.0%** |
| Cold / Cached prefill, ~1M (`961K`) | — | 14,525 / `0.280 s` | 14,538 / `0.277 s` | 14,552 / `0.277 s` | **14,640 (`65.6 s`) / `0.275 s` (3.49M eff, `199.6` dec)** | **238.4×** cached |
| 1-user Code / Std OFF / `COPY` edit | 147 / 84 / — | 258 / 258 / 485–493 | 259 / 259 / 485–510 | 256–267 / 249 / 489–521 | **257.4–281.6 / 244.2 / 489–521 tok/s** | **+75%–254%** |
| OpenAI API + Tools + JSON Suite | ~108/131 | ~108/131 | ~108/131 | 107/150 | **`150/150 (100.0%)`** (`FLAG_EXACT` + `JsonFenceFilter` + logprobs) | **100% API** |
| AIME 2025 `c=8` / `c=1` & AIME 2024 `c=8` | — | 23/30 / 25/30 | 23/30 / 25/30 | 23/30 / 25/30 | **`28/30` (`407 tok/s`) / `27/30` (`160 tok/s`) & `28/30` AIME24 (`0` wrong)** | **+5 pts @ `c=8`** |
| Vision Multi-Turn Follow-Up TTFT | cold (~1.0 s) | cold (~1.0 s) | cold (~1.0 s) | cold (~1.0 s) | **`0.135–0.141 s` (`3.11×–7.63×` faster, `0` hash collisions)** | **Up to 7.6×** |
| **Max Goodput OFF (`standard_bench` SLO PASS)** | — *(16-slot cap)* | 1,449.2 @ 56u | 1,562.3 @ 72u | 1,743.9 @ 96u | **`1,860.2` tok/s @ 126u (ALL 1..126 PASS, `1.28 s` p95; `2,015.3` copies 126)** | **7.9× cap / +116 vs W10** |
| **Max Goodput ON (`standard_bench` SLO PASS)** | — *(16-slot cap)* | 1,156.0 @ 60u | 1,289.3 @ 72u | 1,451.8 @ 96u | **`1,474.4` tok/s @ 104u SLO PASS (`1,549.1` peak @ 126u)** | **+22.6 vs W10** |
| Cold KL vs Lossless / IQ Suites | `0.0000` | `0.0210` / `0.1766` | `0.0210` / `0.1766` | `0.0210` / `0.1061` | **`0.0210` / `0.1061 nats` (`1.5636` PPL) · `83.0%` MMLU / `96.5%` GSM8K / `95.1%` HE** | Exact KL preserved |

---

## Hardware Requirements & Ring Wiring

- **4× NVIDIA DGX Spark** (GB10 `sm_121a`, 128 GiB unified LPDDR5X each, CUDA 13.0+, Ubuntu / DGX OS).
- **4× 200G QSFP112 DAC/AOC cables** wired in a closed switchless ring across both ConnectX-7 domains (`rocep1s0f0`/`f1` and `roceP2p1s0f0`/`f1`) — **no switch required**:
  - `rank 0 f0 ↔ rank 1 f1`, `rank 1 f0 ↔ rank 2 f1`, `rank 2 f0 ↔ rank 3 f1`, `rank 3 f0 ↔ rank 0 f1` (on both Domain 0 and Domain 1).
- Passwordless SSH (`BatchMode=yes`) from rank 0 to ranks 1–3, plus `libibverbs-dev` / `libmlx5-dev` / `iproute2` / `ethtool` for hardware ConnectX-7 hairpin.
- ~200 GiB free NVMe on rank 0 (checkpoint + converted shards) and ~110 GiB free NVMe on ranks 1–3 (72 GiB `rank{r}.dsw` + 3 GiB Engram + 32 GiB spill reserve).

---

## Quick Start

Run every step from **rank 0** (`spark1`) unless noted otherwise.

### 1. Clone & Configure

```bash
git clone https://github.com/bonellisystems/DeepSeek-V4.1-Flash-Pico-4x-DGX-Spark.git
cd DeepSeek-V4.1-Flash-Pico-4x-DGX-Spark

cp .env.example .env
cp fleet.conf.example fleet.conf
```

Edit `fleet.conf` with your 4 hostnames, SSH targets (`RANK1_SSH`..`RANK3_SSH`), and ring IPs (`10.20.x.y`).  
Edit `.env` to pick your profile (`PROFILE=max-speed` or `PROFILE=lossless`) and checkpoint variant (`MODEL_VARIANT=official` or `abliterated`).

### 2. Build Engine, Front End & Hairpin Tagger

```bash
./build.sh              # host-native text serving
./build.sh --with-vision # also build the image/video encoder image
```

Builds `dsgb10_rank`, `dsw_convert`, `engram_pack`, `ring_test` (CUDA 13 `sm_121a`), `dsfront` (Rust OpenAI server), and `networking/cx7_tx_tag` (`mlx5dv` RDMA-TX tagger).

### 3. Download, Convert & Distribute Weights

```bash
# Official DeepSeek-V4.1-Flash-1017:
./prepare-weights.sh --official

# Or official + Keys abliterated wo_b L10-35 overlay (drowzeys/keys-DeepSeek-V4.1-Flash-1017-Abliterated):
./prepare-weights.sh --abliterated
```

This downloads the checkpoint, builds `rank0.dsw`–`rank3.dsw` (~72 GiB each), packs Engram shards (`engram-l1/l14`), installs `cfmlp_wave3.bin` + `cfmlp_cml.bin`, generates `$HOME/api-key` if absent, and distributes rank shards to ranks 1–3 over the 200G ring.

### 4. Enable ConnectX-7 Hardware ASIC Hairpin (Recommended, Lossless)

Auto-discover all 16 ConnectX-7 MACs & ring IPs from `fleet.conf`, copy the hairpin bundle to all 4 Sparks, and bring hardware hairpin up (see [docs/HAIRPIN.md](docs/HAIRPIN.md) for systemd persistence and `ring_test` verification):

```bash
bash networking/generate-hairpin-conf.sh ./fleet.conf

# Copy networking/{setup-nic-hairpin.sh,hairpin.conf,cx7_tx_tag} to ~/dsgb10/ on all 4 Sparks, then on each Spark:
sudo bash ~/dsgb10/setup-nic-hairpin.sh up
sudo bash ~/dsgb10/setup-nic-hairpin.sh status   # verify skip_sw in_hw rules + hairpin_queue_size=8192
```

The hosted `spark/pico` target reuses christop's shared host ring and its
hardware hairpin; it does not install or switch a Pico-specific ring profile.

### 5. Start & Verify

```bash
./start.sh
./status.sh
./smoke.sh
```

OpenAI-compatible endpoint: **`http://<RANK0_IP>:8888/v1`** (Bearer token in `$HOME/api-key`, served model ID `DeepSeek-V4.1-Flash-1017`, `1,048,576` max context, **126 concurrent slots** or `SLOTS=82 BIG_SLOTS=2` dual-1M profile).

Day-to-day controls:
- `./status.sh` — service health, `/v1/models`, 4-node unified RAM, ConnectX-7 hardware counters.
- `./stop.sh` (or `./stop.sh --forget` to clear kept KV sessions).
- `PROFILE=lossless ./start.sh` — switch to strictly exact FP16/BF16 mode without editing `.env`.

---

## Full 5-Section Local Benchmark & IQ Summary

All numbers below were measured on a 4× NVIDIA DGX Spark cluster running `PROFILE=max-speed` (**Wave 10**, commit `f1a4526` + self-distilled `dspark-ablit` + `cfmlp_wave3.bin` + `DSGB10_RING_DIRECT=3` + `DSGB10_RELAX_NOREP=2048` + 96-slot exact-solo `DSGB10_COPY=1`). Full details live in [results/BENCHMARK_REPORT.md](results/BENCHMARK_REPORT.md).

### 1. Run Configuration

| Field | Value |
|---|---|
| **Engine & Branch** | Pico v2 (`dsgb10_rank` + `dsfront`), `spark-max` Wave 10 commit `f1a4526` (32 commits on `Picom-code/pico-dgx-ds4@922dddb1`) |
| **Model & Weight Quant** | `DeepSeek-V4.1-Flash-1017` (Keys abliterated `wo_b` L10–35): **FP8 E4M3** (32×32 `ue8m0`) prefill dense + **MXFP4** `wo_b` prefill (`L=2..19`), startup GPU MSE-optimal **MXFP4 L3** decode dense across all `1..16` rows (`L=2..38`; `L=0,1,39` exact FP8) w/ fused `q_norm+wqb_4` + **MXFP4** wide decode (`WIDE_FP4=7`: `wqb+wob+gate_8`, zero extra VRAM) + **FP8-L1** decode/wide router gate (`L=2..38`) w/ fused `ffn_norm+gate_8`, **MXFP4 E2M1** routed MoE, **BF16** embed/head (single-read tiled BF16X GEMM `M=32..576`), **MXFP4** drafter head (`R<=16`), shared experts & batch `wq_b/wo_a/wo_b` (`DSGB10_DRAFT_FP4=47`) + **FP8** Markov head |
| **KV Cache Quantization** | **FP8 E4M3** sliding window (128 slots/layer) + **MXFP4** compressed KV + **FP4** indexer keys |
| **Wave 10 Prefill / Decode / Concurrency Flags** | `--slots 96 --big-slots 1` (`1× 1M + 95× 64K = 111 <= 112` units, 128-bit zero-overhead `ctl`, chunked wide Markov, 128-thread parallel batch gate), `BATCH_PREFILL=1024,4` (`WAIT_MS=6,5,35`, `PACKED=1` + `WARM=1` Packed CED lossless cold & warm burst prefill), `WIDE=576`, `WIDE_FP4=7`, `WIDE_THRESH=0.12`, `WIDE_COST=24,2.2,70,0.24`, `HEAD_GEMM=1`, `WIDE_PIPE=2`, `WIDE_ATTN_PIPE=2`, `WIDE_PIPE_BLOCKS=12`, fused `sparse_attn` FP8 epilogue, 1-read `rmsnorm_1280_mxf4`, wide compressor GEMM, dynamic short-ctx `index_dense`, `WIDE_ATTN_SPLITS=1`, `WIDE_BF16RS=1`, `WIDE_ACCEPT=1`, `COPY=1` (`EXACT_SOLO=136`, `WIDE_EXACT=95`, `NORM_EXACT=1`, `0.22 GiB`), `DSML_EXACT=1`, `PF_DP=1`, `PF_SH=1`, `PF_ATTN32=3`, `PF_WOA_FP8=1`, `PF_DENSE_FP4=4`, `PF_MOE_FP4=1`, `PF_MHC_PARTS=1`, `PF_MOE_AT=10`, `PF_RSB=16,8,8`, `DEC_FP4=15`, `DEC_FP4_SKIP=2`, `DEC_GATE=1`, `DRAFT_FP4=47`, MXFP4-tight `L2PF`, `CF_MLP=cfmlp_wave3.bin`, `CERT=1`, `RELAX_P=0.005` (`c=1` only; exact batch argmax `RELAX_BATCH=0`), `RELAX_TGAP=1.8`, `RELAX_NOREP=2048`, `MOE_PRUNE=0.14,4,1.0,1,0`, `OEA=1,24,9`, `MOE_PRUNE_WIDE=0.0,2,1`, `RING_DIRECT=3`, `RING_RSBAL=1` |
| **Sampling / Prefix Cache** | `t=0.0`, `top_p=1.0`, `top_k=0`, `min_p=N/A` · Prefix cache **ON** (`12.00 GiB`/rank RAM + `32.0 GiB`/rank NVMe spill; `96–99.96%` hit rate) |

### 2. Speed, Concurrency, Goodput & 0K → ~1M Context Scaling

#### Concurrency & Goodput — Thinking OFF (`max_tokens=512`, `t=0.0`, Exact Batch Argmax)

| Streams | Per-Stream Mean (Min) tok/s | Aggregate tok/s | Req/s | TTFT p50 / p95 / p99 (ms) | Event ITL p50 / p95 (ms) | Goodput SLO (`TTFT<2s` & `>15 tok/s`) |
|---:|---:|---:|---:|---|---|---:|
| 1 | 249.3 (249.3) | 231.5 | 0.452 | 147.2 / 147.2 / 147.2 | 3.35 / 6.39 | **PASS** |
| 2 | 130.7 (124.8) | 240.3 *(263.1 `bt`)* | 0.469 | 216.4 / 278.5 / 284.0 | 5.56 / 20.06 | **PASS** |
| 4 | 90.8 (87.5) | 333.8 *(353.4 `bt`)* | 0.652 | 277.0 / 277.4 / 277.4 | 8.95 / 29.29 | **PASS** |
| 8 | 70.9 (68.2) | 530.1 *(501.7 `bt`)* | 1.035 | 212.9 / 215.0 / 215.1 | 10.43 / 30.24 | **PASS** |
| 12 | 59.8 (57.6) | 672.4 | 1.313 | 243.2 / 245.1 / 245.4 | 12.03 / 35.80 | **PASS** |
| 16 | 51.7 (48.4) | 752.8 *(661.0 `bt`)* | 1.470 | 304.4 / 307.1 / 307.3 | 13.50 / 40.09 | **PASS** |
| 20 | 49.9 (47.1) | 915.3 | 1.788 | 321.3 / 325.8 / 325.8 | 14.90 / 43.17 | **PASS** |
| 24 | 45.3 (43.0) | 999.7 | 1.952 | 375.1 / 380.7 / 381.9 | 15.96 / 46.57 | **PASS** |
| 32 | 37.7 (35.6) | **1,103.3** *(991.3 `bt`)* | 2.155 | 491.0 / 496.5 / 496.9 | 18.71 / 55.53 | **PASS** |
| 40 | 34.5 (32.4) | **1,247.7** | 2.437 | 591.4 / 598.9 / 599.8 | 20.45 / 60.15 | **PASS** |
| 48 | 31.0 (28.9) | **1,344.5** *(1,238.2 `bt`)* | 2.626 | 573.6 / 583.9 / 584.8 | 22.82 / 65.70 | **PASS** |
| 56 | 28.1 (26.0) | **1,409.5** *(1,302.0 `bt`)* | 2.753 | 633.1 / 645.4 / 646.8 | 26.03 / 71.90 | **PASS** |
| 60 | 27.4 (25.4) | **1,477.5** *(1,323.7 `bt` / 1,544.8 copies)* | 2.886 | 660.1 / 672.4 / 673.9 | 25.86 / 75.89 | **PASS** |
| 64 | 26.4 (24.8) | **1,535.2** *(1,407.3 `bt`)* | 2.998 | 690.9 / 703.3 / 704.8 | 27.27 / 76.63 | **PASS** |
| 68 | 24.9 (22.9) | **1,509.3** *(1,422.5 `bt`)* | 2.948 | 737.1 / 751.6 / 753.1 | 29.52 / 81.62 | **PASS** |
| 72 | 24.3 (22.8) | **1,583.2** *(1,492.0 `bt` / 1,667.3 copies)* | 3.092 | 799.5 / 815.0 / 816.1 | 30.22 / 83.11 | **PASS** |
| 80 | 23.0 (20.9) | **1,616.9** *(1,519.2 `bt`)* | 3.158 | 794.5 / 810.9 / 813.2 | 31.59 / 88.89 | **PASS** |
| 88 | 21.1 (19.7) | **1,674.9** *(1,568.4 `bt`)* | 3.271 | 935.2 / 952.3 / 953.9 | 35.07 / 117.58 | **PASS** |
| **96** | **20.3 (18.8)** | **1,743.9** *(1,629.0 `bt` / **1,859.9** copies)* | **3.406** | **956.9 / 972.8 / 975.9** | **36.54 / 100.34** | **MAX GOODPUT (PASS)** |

#### Concurrency & Goodput — Thinking ON (`max_tokens=768`, `t=0.0`, Exact Batch Argmax)

| Streams | Per-Stream Mean (Min) tok/s | Aggregate tok/s | Req/s | TTFT p50 / p95 / p99 (ms) | Event ITL p50 / p95 (ms) | Goodput SLO (`TTFT<2s` & `>15 tok/s`) |
|---:|---:|---:|---:|---|---|---:|
| 1 | 210.9 (210.9) | 200.7 | 0.261 | 174.9 / 174.9 / 174.9 | 3.99 / 8.50 | **PASS** |
| 2 | 106.8 (103.9) | 202.7 | 0.264 | 260.6 / 334.4 / 341.0 | 7.49 / 22.39 | **PASS** |
| 4 | 82.5 (76.4) | 294.2 | 0.383 | 384.8 / 385.7 / 385.9 | 9.52 / 33.85 | **PASS** |
| 8 | 53.2 (51.5) | 405.3 | 0.528 | 259.1 / 261.6 / 261.8 | 14.15 / 52.53 | **PASS** |
| 12 | 46.4 (44.5) | 525.1 | 0.684 | 298.9 / 300.8 / 300.9 | 16.66 / 60.29 | **PASS** |
| 16 | 40.9 (39.5) | 620.1 | 0.807 | 363.2 / 365.4 / 365.7 | 18.55 / 68.87 | **PASS** |
| 20 | 37.6 (35.9) | 703.6 | 0.916 | 422.4 / 426.5 / 427.1 | 20.06 / 75.29 | **PASS** |
| 24 | 35.0 (33.4) | 784.8 | 1.022 | 523.5 / 528.9 / 529.8 | 21.47 / 81.03 | **PASS** |
| 32 | 30.1 (28.6) | 898.7 | 1.170 | 546.8 / 552.7 / 554.2 | 25.87 / 91.81 | **PASS** |
| 40 | 27.1 (26.0) | **1,018.9** | 1.327 | 641.6 / 651.0 / 651.9 | 31.96 / 100.72 | **PASS** |
| 48 | 24.3 (23.2) | **1,084.5** | 1.419 | 747.0 / 756.8 / 757.5 | 35.42 / 109.63 | **PASS** |
| 56 | 22.4 (21.5) | **1,177.8** | 1.534 | 782.7 / 794.3 / 796.0 | 38.32 / 118.80 | **PASS** |
| 60 | 21.5 (20.6) | **1,206.9** | 1.571 | 863.8 / 877.1 / 878.2 | 39.67 / 121.19 | **PASS** |
| 64 | 21.1 (20.1) | **1,251.3** | 1.629 | 1,045.7 / 1,060.4 / 1,061.3 | 40.60 / 125.17 | **PASS** |
| 68 | 20.3 (19.3) | **1,282.0** | 1.669 | 924.2 / 938.6 / 940.4 | 41.85 / 129.07 | **PASS** |
| 72 | 19.7 (18.8) | **1,325.0** | 1.725 | 969.4 / 983.0 / 984.7 | 42.80 / 130.83 | **PASS** |
| 80 | 18.2 (17.3) | **1,354.6** | 1.764 | 1,075.8 / 1,092.4 / 1,094.6 | 46.28 / 139.89 | **PASS** |
| 88 | 17.1 (16.4) | **1,406.9** | 1.832 | 1,242.3 / 1,261.9 / 1,263.3 | 48.33 / 144.09 | **PASS** |
| **96** | **16.1 (15.5)** | **1,451.8** | **1.890** | **1,219.2 / 1,235.7 / 1,237.5** | **52.00 / 156.39** | **MAX GOODPUT (PASS)** |

#### Prefill (Cold vs Prefix-Cached) & Decode at Depth (`0K → ~1M`, Thinking OFF)

| Context | Prompt Tokens | Cold Prefill (tok/s) | Cold TTFT (s) | Cache Hit | Cached TTFT (s) | Cached Eff. Prefill (tok/s) | Decode at Depth (tok/s) |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 0K | 37 | 292.4 | 0.127 | — | — | — | 192.8 |
| 16K | 13,794 | 12,737.1 | 1.083 | 96.5% | **0.215** | 64,032 | **241.5** *(197.9 cached)* |
| 32K | 27,655 | 15,044.2 | 1.838 | 96.3% | **0.252** | 109,865 | 193.9 *(211.3 cached)* |
| 64K | 55,477 | **15,271.0** *(16,326 ON)* | 3.633 | 99.7% | **0.192** | 288,929 | **234.0** *(193.5 ON)* |
| 128K | 110,800 | **16,197.5** | 6.841 | 99.8% | **0.197** | 563,716 | **206.1** |
| 256K | 221,580 | **16,142.6** | 13.726 | 99.8% | **0.222** | 996,136 | **220.1** |
| 512K | 443,622 | **15,780.5** | 28.112 | 99.95% | **0.225** | 1,976,200 | **223.7** |
| 813K | 812,771 | **14,893.5** | 54.572 | 99.91% | **0.293** | 2,774,025 | **211.5** |
| **~1M** | **960,944** | **14,551.7** | **66.037** | **99.96%** | **0.277** | **3,467,744** | **196.8** *(201.4 cached)* |

### 3. Reasoning / Thinking Overhead (`standard_bench` Solo + Paired MMLU-Pro 100)

| Metric | Thinking OFF | Thinking ON | Delta |
|---|---:|---:|---:|
| **Solo TTFT → TTFAT** | `119.4 ms` → `119.4 ms` | `155.8 ms` → **`3.770 s`** | +3.65 s |
| **Solo Thinking / Answer Tokens** | `0.0` / `540.2` | `668.6` / `211.0` | +668.6 think tok |
| **Solo Wall-Clock Time** | `2.559 s` | `4.824 s` | `1.89×` |
| **Paired MMLU-Pro 100 Accuracy** | **88.0%** (`88/100`, `1` cut) | **84.0%** (`84/100`, `12` cut) | `-4.0 pp` (`p=0.289`) |

### 4. Hardware & Memory Limits

| Step | Peak Cluster RAM (GiB / 512) | Swap Delta | OOM / Spill |
|---|---:|---:|---|
| Concurrency `1 → 96` (OFF & ON) | `451.5 – 452.4` *(**-6.0 GiB** vs W9)* | **0.0 MiB** | **None** (`--slots 96 --big-slots 1`, `111/112` units, `WIDE=576`, `COPY=1` exact-solo `0.22 GiB`) |
| Context `0K → 813K` | `452.3 – 453.9` | **0.0 MiB** | **None** |
| **Context `~1M` (`960,944` tok)** | **`456.94`** (~`114.2`/node, **-5.44 GiB** vs W9) | **0.0 MiB** | **ZERO OOM / ZERO layer or NVMe spill** (`12.00 GiB`/rank RAM store, `5.42 GiB` free VRAM on rank 0 at idle) |

### 5. Accuracy, IQ Grading & Quality

| Benchmark | Result |
|---|---|
| **MMLU-Pro (200 balanced, `t=0`, OFF)** | **82.5%** (`165/200` @ **`518.6 tok/s`**; paired 100: **`88.0%` OFF / `84.0%` ON**) |
| **GSM8K (200, `t=0`, OFF)** | **97.5%** (`195/200` @ **`601.9 tok/s`**, `60.7 s`) |
| **HumanEval (full 164, `t=0`, OFF)** | **96.3%** *(ALL-TIME HIGH!)* (`158/164` @ **`580.2 tok/s`**, `46.1 s`) |
| **RULER (`16K–256K`)** | **20/20 (100%)** Multi-Needle · **5/5 (100%)** QA · **15/15 (100%)** near-AGG (**88.9%** exact @ 32K, 128K, 256K) |
| **Exact KL & Perplexity vs Strictly Lossless** | **-40.0% Lower Matched Decode KL:** Prefill 1st-tok KL **`0.0210 nats`** · Matched-prefix decode KL **`0.1061 nats`** (down from `0.1766`) · PPL **`1.5636`** vs `1.1184` · Exact greedy prefix match **`11.9 tok`** (`+50.6%`) |
| **Structured JSON & Tool Calling (`DSGB10_DSML_EXACT=1`)** | **100% JSON (`12/12`) & 100% Tools (`8/8`)** across all 4 cells (`off/on × short/long`), **`0` leaked DSML / `0` invalid JSON** (preserving `0 / 764` BFCL v3 guarantee) |
| **Warm Burst, `COPY=1` File Edit, Spot & 4K Long-Out** | **16-agent 7.1K warm burst:** `741.7 ms` p95 (`4.40×` faster, `16/16` recall; `796.0 ms` p95 @ 9.3K) · **`COPY=1` 3.2K Verbatim File Edit (96 slots live):** **`520.6 tok/s` decode (`488.6–515.3` E2E, `63.6 ms` cached TTFT)** · **5/6** Spot OFF & **6/6** Spot ON · **4K Long-Out PASS** OFF (`253.4 tok/s`, `rep16=0.0006`) & ON (`237.2 tok/s`, `rep16=0.0067`) |

---

## Optional: 4-Spark DSpark Self-Distillation & Benchmarking

- **Self-Distill DSpark Drafter (`training/`):** If you serve an abliterated or fine-tuned checkpoint, `training/` provides the full 4-Spark parallel FP8-STE distillation and `cfmlp` recalibration pipeline (improving held-out exact & Wave-3 acceptance on the Keys abliterated checkpoint). See [training/README.md](training/README.md).
- **Re-run the 5-Section Benchmark (`bench/`):**
  ```bash
  FLEET=./fleet.conf python3 bench/full_bench.py --out results/my-bench.json --sections all
  ```

---

## Repository Map

| Path | Purpose |
|---|---|
| `.env.example`, `fleet.conf.example` | Cluster, profile (`max-speed` / `lossless`), and 4-Spark ring topology templates |
| `build.sh`, `prepare-weights.sh` | Compile engine/frontend/tagger; download, convert (`--official` / `--abliterated`), and distribute shards |
| `start.sh`, `stop.sh`, `status.sh`, `smoke.sh` | Cluster lifecycle, health/memory/hairpin status, and live smoke checks |
| `vision-enc.sh`, `vision.Dockerfile` | Optional multimodal image & video encoder sidecar (`dsgx10-vision:v2`) |
| `cfmlp_wave3.bin` | Recalibrated Wave-3 speculative confidence MLP gate (`Val BCE 0.592 → 0.371`) |
| `networking/` | ConnectX-7 hardware ASIC hairpin kit (`cx7_tx_tag.c`, `generate-hairpin-conf.sh`, `setup-nic-hairpin.sh`, `cx7-hairpin.service`) |
| `training/` | 4-Spark parallel FP8-STE DSpark drafter self-distillation & CF_MLP recalibration scripts |
| `bench/`, `results/` | 5-section local benchmark harness, GPU LM-head KL evaluator, and verified results |
| `docs/` | [PATCHES.md](docs/PATCHES.md) (`spark-max` commits), [HAIRPIN.md](docs/HAIRPIN.md), [TUNING.md](docs/TUNING.md), [UPSTREAM_PICO_README.md](docs/UPSTREAM_PICO_README.md) |
| `ds41f-4xgx10-switchless/` | Full Pico v2 C++/CUDA/Rust engine with all 32 `spark-max` commits (Waves 1–10) baked in |

---

## Troubleshooting

- **Rank 0 has less free RAM than ranks 1–3 (smaller session store):** Startup
  runs `sync` + `drop_caches` on all four ranks before the engine starts, then
  best-effort evicts model files, stopped targets' runtime caches, and the
  vision image's Docker overlay layers via `posix_fadvise(DONTNEED)`. GB10 CUDA
  allocates only from free pages, not from reclaimable cache; do not lower the
  session-store guard. File-scoped fadvise alone can miss Docker/source/spill
  cache on rank 0, so the global clean-cache drop is intentional.
- **Hairpin `status` shows 0 hardware packets or `ring_test` fails:** Verify `sudo bash setup-nic-hairpin.sh status` shows `in_hw`, `skip_sw`, `hairpin_queue_size=8192`, and `cx7_tx_tag` running on **all 4 Sparks**, and test with Pico stopped:
  ```bash
  cd ds41f-4xgx10-switchless
  DSGB10_RING_DIRECT=3 DSGB10_RING_RSBAL=1 FLEET=../fleet.conf engine/comm/run4.sh engine/build/comm/ring_test
  ```
- **Need bit-exact zero-KL reproducibility:** Run `PROFILE=lossless ./start.sh` (see [docs/TUNING.md](docs/TUNING.md)).

---

## Credits

See [CREDITS.md](CREDITS.md) and [NOTICE](NOTICE) for full upstream attribution (`Picom-code/pico-dgx-ds4`, DeepSeek AI, NVIDIA CUDA/mlx5dv, and the Keys abliteration overlay).
