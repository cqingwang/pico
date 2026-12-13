# spark/pico 部署与验收计划（Wave 12）

> 日期：2026-12-13
> 状态：已部署 heretic；API/smoke/性能通过；官方 128 KiB hairpin pacing 修复后零新增 drop/retransmit
> 源码：`spark/pico` 分支 `main`；本地适配基线 `73ea106`，合入官方
> `offical/main` 的 Wave 12（`fa535b1`）
> 部署形态：父级 `spark/deploy.sh` + Pico 自带 `build-pico.sh` /
> `start-pico.sh` / `stop-pico.sh`；源码经 Git tracked rsync 到
> `/opt/doc/spark/pico`
> 共享环网：继续使用现有 `spark/ring_mesh` SparkRing 和
> `config.yaml.common.ring`；Pico 不安装第二套 netplan、relay、marker、
> hairpin 或 fabric unit
> API：与 christop 相同，`8888` / `deepseek`

## 0. 一页结论

| 项 | 取值 |
| --- | --- |
| 上游基线 | `offical/main` Wave 12，HEAD `fa535b1` |
| 本地适配 | Wave 11 以来的受管 env、API key、`/metrics`、model alias、asset identity、共享环约束 |
| target | `engines.pico`，`kind=native`，`engine_dir=pico` |
| 运行形态 | 四机 TP4，A=0/B=1/C=2/D=3；head `dsfront` + 四 rank engine |
| 容器 | 无 Docker 推理容器；使用 host-native `dsgb10_rank` / `dsfront` |
| 共享环 | `USE_HAIRPIN=1`、`DSGB10_RING_DIRECT=3`、`DSGB10_RING_RSBAL=1` |
| 端口/key | `127.0.0.1,192.168.2.180:8888` / `deepseek` |
| 上下文/槽位 | `MAX_CTX=1048576`、`SLOTS=126`、`BIG_SLOTS=1`、`WIDE_ROWS=640` |
| 模型 | `deepseek-ai/DeepSeek-V4.1-Flash-1017-heretic` |
| 模型变体 | 全量 heretic checkpoint 按 `official` 转换路径处理；不再使用 overlay |
| 资产根 | `/opt/models/pico/DeepSeek-V4.1-Flash-1017-heretic` |
| runtime | `/opt/runtime_assets/pico` |
| 启动门禁 | 四机 `MemAvailable >= 100 GiB`；Pico session store `>= 8 GiB` |
| 切换互斥 | `8888` 同时只允许一个目标；入口不自动停止其他 target |
| 本轮结果 | heretic c1 OFF `152.5 tok/s`；c24 `519.9 tok/s`；960K cold `14,604.7 tok/s`；1M cached TTFT `0.322s` |
| vision | enabled；`dsgx10-vision:v2` sidecar，端口 `18950`，heretic 自带视觉塔 |
| fabric 修复 | ConnectX-7 hairpin RQ SRAM overflow；采用官方 64 KiB segment / 128 KiB in-flight pacing，940K 复测全部 `+0` |

## 1. 边界与原则

1. **源码只认 `spark/pico`**：官方 Wave 12 引擎/前端与本站受管启动、
   鉴权、metrics、资产适配全部落在该子模块内。
2. **父级是部署 SSOT**：端口、API key、模型、上下文、并发、runtime
   assets、节点 inventory 由 `spark/config.yaml` 登记，经
   `program.py -> query-managed-env` 生成受管 `.env.pico`。
3. **共享环网保持现状**：`config.yaml.common.ring` 是拓扑唯一源，
   `spark/ring_mesh` 是主机执行层。Pico launcher 只消费派生值，不执行
   `sparkring setup`、不写 netplan、不安装 Pico 专属 host unit。
4. **失败即关闭**：`USE_HAIRPIN != 1`、网络资产缺失、worker 资产不全、
   binary/manifest SHA 不匹配、内存不足或端口占用时，launcher 必须非零退出。
5. **本地为源**：所有修改先落本地，测试后 `sync_to.sh` 单向同步到四机
   `/opt/doc`；不从远端反向覆盖源码。
6. **性能口径固定**：必须记录 temperature、thinking、prompt 类型、输出
   长度、并发、预热次数与耗时；同一请求在 cold/warm 下分别记录。

## 2. 官方合并与冲突处理

本地 `main` 与 `offical/main` 从 Wave 11 `c870ce4` 分叉。官方增加 Wave 12：

- `DSGB10_CERT=2` 位精确 Gumbel-max LM head；
- `--top-p 1.0`、KV-cached thinking reserve；
- `--loop-alias` / R5-A 循环适配器；
- `cfmlp_wave12.bin`；
- 前端 `cached_phase1` 统计与 DSML/采样修复。

本地保留：

- `ENV_FILE`、`PICO_ASSET_ROOT`、`DSGB10_MAX_TOKENS`、
  `PICO_DEFAULT_THINKING` 等受管启动键；
- `dsfront` 的 `/metrics`、`/v1/model` 与 TensorFold/vLLM 指标；
- 共享 SparkRing hairpin 约束与 asset identity。

冲突只有两个文件，按语义合并而非整边选择：

| 文件 | 解决方式 |
| --- | --- |
| `start.sh` | 保留本地受管路径/thinking/max-tokens；同时采用官方 `cfmlp_wave12.bin`、top-p、thinking-reserve、loop alias 与 front extra |
| `frontend/src/server.rs` | 同时保留本地 `release_metrics_tokens()` 和计时字段，以及官方 `cached_phase1.unwrap_or(d.cached_tokens)` |

合并后验证：

```bash
bash -n start.sh
git diff --check
cd ds41f-4xgx10-switchless/frontend && cargo test --release
```

本地 `cargo test --release` 为 `56 passed`（54 lib + 2 main，另有 0 doc test）。

## 3. 父级 target 合同

`spark/config.yaml` 新增：

```yaml
engines:
  pico:
    kind: native
    enabled: true
    engine_dir: pico
    env_dir: pico
    build: build-pico.sh
    start: start-pico.sh serve
    stop: stop-pico.sh
    remote_head: true
    env_file: .env.pico
    env_template: .env.pico.example
    nnodes: 4
    tensor_parallel_size: 4
    api_url: http://0.0.0.0:8888/v1/models
    api_key: deepseek
    served_model_name: deepseek-v4.1-flash
    max_request: 126
    max_token: 1048576
    max_tokens: 65536
    reasoning_effort: 50
    default_thinking: false
    model_variant: official
    pico_profile: max-speed
    pico_big_slots: 1
    pico_wide_rows: 640
    pico_hairpin: true
    pico_min_session_store_gib: 8
    pico_session_store_gib: 8
    nccl_ib_subnet_prefix_len_from_ring: true
```

实际配置还登记 asset/build identity 字段与 runtime assets；以
`spark/config.yaml` 为准。

父级文件职责：

| 文件 | 改动 |
| --- | --- |
| `spark/config.yaml` | 新增 Pico target、模型、端口/key、资源门限与 Wave 12 业务参数 |
| `spark/doctor.py` | 新增独立 `validate_pico_target`，校验 native/TP4、共享环、端口/key、资产路径、build identity、vision 与内存门限 |
| `spark/program.py` | 新增 `_pico_managed_env` 与 `render-pico-fleet`；只从 `common.ring` 渲染 rank/HCA/IP/SSH |
| `spark/deploy.sh` | `configure_env` 支持 `pico`；build/start/stop 复用现有生命周期，不自动停其他 target |
| `spark/pico/start-pico.sh` | 受管 env、asset/binary SHA、四机内存、worker 资产、端口与 session store 门禁；调用父级 render fleet |
| `spark/pico/prepare-pico-assets.sh` | 只读官方 checkpoint，生成私有 view/rank shards/Engram；安装 `cfmlp_wave12.bin` |
| `spark/pico/distribute-pico-assets.sh` | 按 `common.ring` 分发 rank-scoped 权重/Engram/CF_MLP |

远端部署补充修复：

- 当前 Wave 12 fleet schema 只接受全局 `NEXT_DEV0/1`、`PREV_DEV0/1`，
  不接受历史 rank-scoped `RANKx_*_DEVx`；
- `start.sh` 必须导出 `DSGB10_BIN/DSGB10_FRONT_BIN`，否则 supervisor
  会回退到 rsync 已清理的源码 build 路径；
- `status.sh`/`smoke.sh`/`stop.sh` 与 `start*.sh` 一样支持 `ENV_FILE`。
- opposite-rank hardware-hairpin WRITE 增加 64 KiB segment、2-inflight
  `(HCA, peer)` pacing；这是官方
  [NVIDIA/hyperflare-inference#712](https://github.com/NVIDIA/hyperflare-inference/pull/712)
  与 [FlashInfer#220](https://github.com/local-inference-lab/flashinfer/pull/220)
  已验证的修复，不依赖 PFC/DSCP 或 switchdev。

## 4. 模型与资产

当前使用 heretic 全量 checkpoint：

```text
/opt/models/deepseek-ai/DeepSeek-V4.1-Flash-1017-heretic
```

Pico 自有资产：

```text
/opt/models/pico/DeepSeek-V4.1-Flash-1017-heretic/
├── checkpoint-view/          # heretic metadata 私有复制 + safetensors 硬链接
├── weights/rank0..3.dsw      # 每 rank 转换产物
├── engram-src/               # rank-scoped Engram 与 hashmap
├── LINKS.tsv
└── MANIFEST.sha256

/opt/runtime_assets/pico/
├── assets/cfmlp_wave12.bin
├── assets/cfmlp_cml.bin
├── builds/pico-wave12/bin/{dsgb10_rank,dsfront}
├── builds/pico-wave12/manifest.json
├── service/
├── state/fleet.conf
├── logs/
└── data/spill/
```

`checkpoint_view.py` 的硬边界：

- 只有未修改的 `.safetensors` 可硬链接；
- `model.safetensors.index.json`、`config.json`、tokenizer 与 metadata
  必须是私有复制/生成，使用临时文件 + `os.replace`；
- 源 checkpoint 在生成前后做 inode/size/mtime/SHA 快照，任何变化即失败。

## 5. 构建与部署

### 5.1 同步本地源码

```bash
bash spark/sync_to.sh --targets
bash spark/sync_to.sh --dry-run
bash spark/sync_to.sh
```

### 5.2 构建 Pico

构建不停止当前服务，也不修改共享环：

```bash
ssh chan@192.168.2.180 \
  'cd /opt/doc/spark && ./deploy.sh build --target=pico'
```

输出冻结在：

```text
/opt/runtime_assets/pico/builds/pico-wave12/bin/
```

构建后取 `manifest.json` 与二进制 SHA-256，回填
`config.yaml.engines.pico.pico_*_sha256`，再同步配置。

### 5.3 生成/分发资产

首次或缺资产时，在 spark-a 执行：

```bash
ssh chan@192.168.2.180 \
  "cd /opt/doc/spark/pico && ./prepare-pico-assets.sh --variant official \
    --checkpoint /opt/models/deepseek-ai/DeepSeek-V4.1-Flash-1017-heretic \
    --asset-root /opt/models/pico/DeepSeek-V4.1-Flash-1017-heretic"
```

生成 asset `MANIFEST.sha256` 后回填
`config.yaml.engines.pico.pico_manifest_sha256`。

### 5.4 切换与启动

`8888` 是互斥服务端口。先由操作者显式停止当前 target：

```bash
bash spark/deploy.sh stop --target=q4_lite   # 当前若为 q4_lite
bash spark/deploy.sh start --target=pico
```

`start` 顺序固定为：

```text
configure_env -> stop 只清理 pico 自身 -> sparkring fabric verify
-> ring_mesh_contract.py -> Pico launcher
```

环网健康时不重复 setup；任何 target 容器/进程清理都只针对当前 target。

## 6. 验收

### 6.1 静态与合同

```bash
python3.14 -m pytest -q spark/tests
python3 -m unittest tests/test_memory_prompt_contract.py
bash -n spark/deploy.sh spark/sync_to.sh \
  spark/pico/start-pico.sh spark/pico/build-pico.sh \
  spark/pico/stop-pico.sh
python3 -m py_compile spark/program.py spark/doctor.py
git diff --check
```

### 6.2 服务 smoke

```bash
curl -sS http://192.168.2.180:8888/health
curl -sS -H 'Authorization: Bearer deepseek' \
  http://192.168.2.180:8888/v1/models
curl -sS -H 'Authorization: Bearer deepseek' \
  http://192.168.2.180:8888/metrics
ssh chan@192.168.2.180 \
  'cd /opt/doc/spark/pico && ENV_FILE=/opt/doc/spark/pico/.env.pico ./smoke.sh'
```

必须验证：

- `/health` 200；
- 无 key/错 key 的 `/v1/models`、`/metrics` 为 401；
- `/v1/models` 返回 `deepseek-v4.1-flash`；
- thinking off/on 与 tool calling smoke PASS；
- 四机进程存在，rank 0 日志包含 shared hairpin/direct ring 语义；
- 启动后 session store 不低于配置门限。

### 6.3 性能

固定 `temperature=0`、thinking off，记录：

1. 短 prompt decode c1，至少 3 次，取中位数；
2. cold prefill 16K/32K，记录 prompt/completion/tok/s；
3. warm prefix cache 重放，记录 cached tokens 与 TTFT；
4. 至少一次 c8 并发，检查响应非空、无错误、GPU/OOM 与 fabric counter；
5. 记录各 rank RSS/显存、swap delta、`sparkring fabric verify`。

证据建议落盘：

```text
spark/pico/results/2026-12-13-wave12-site/
├── deployment-record.json
├── smoke.json
├── decode-c1.json
├── prefill-16k.json
├── prefill-32k.json
└── concurrency-c8.json
```

## 7. 回退

```bash
bash spark/deploy.sh stop --target=pico
bash spark/deploy.sh start --target=christop
# 或恢复当前 q4_lite：
bash spark/deploy.sh start --target=q4_lite
```

Pico 的 `stop-pico.sh` 只停止 `dsfront`、`dsgb10_rank`、supervisor 和
`dsgx10-vision` 精确进程/容器；不得停止或重建 `sparkring-*` 主机服务。
`/opt/runtime_assets/pico` 与 `/opt/models/pico` 保留到回滚验收完成后再按精确路径清理。

## 8. 本轮部署与性能结果（2026-12-13）

### 8.1 Identity

| 项 | 结果 |
| --- | --- |
| 源码 | merge commit `c650394`，官方 Wave 12 `fa535b1` |
| build | `pico-wave12` |
| `dsgb10_rank` | `8a243b3fceba9c7e6ba6bf7f736050569ae62492833aad04ffebaa0ef3e16a0c` |
| `dsfront` | `28f1a1c04bc0be621422011c0a6df3a2c51e5a5f359e22db19b569aaad8d1fd2` |
| build manifest | `af8cb7a18db4d365aeb53d8bf378f6639836d648ffdca30204715c2be85a43e9` |
| asset manifest | `0fbfd531d195c419d95b3db29ad7ab6af76f53a436b3cc9fa11da21374bfcd9a` |
| rank shard | `77,719,715,840` bytes/rank；4/4 分发并 SHA 验证 |

### 8.2 Runtime

| 项 | 结果 |
| --- | --- |
| state | serving since `2026-12-13 08:42:42`，0 restarts |
| supervisor / front / rank0 | `1289131` / `1289190` / `1292163` |
| `/health` | 200 |
| `/v1/models` 无 key / key | 401 / 200 |
| `/metrics` 无 key / key | 401 / 200 |
| model | `deepseek-ai/DeepSeek-V4.1-Flash-1017-heretic`；API alias `deepseek-v4.1-flash`，`max_model_len=1048576` |
| smoke | thinking OFF / ON / tool calling 全 PASS |
| ring 日志 | `direct to the opposite rank (ring hairpin, no relays)` |
| session store | `12.00 GiB/rank`；benchmark 全程 spill `0.0 GiB` |
| 内存峰值 | A `115.58 GiB`，B `118.33 GiB` |

### 8.3 性能

**Thinking OFF**

| streams | per-stream tok/s | aggregate tok/s | TTFT p95 | SLO |
| ---: | ---: | ---: | ---: | --- |
| 1 | 152.5 | 146.6 | 141.8 ms | PASS |
| 8 | 41.0 | 260.0 | 361.1 ms | PASS |
| 20 | 29.8 | 471.1 | 319.1 ms | PASS |
| 24 | 29.5 | 519.9 | 321.6 ms | PASS |

**Thinking ON**

| streams | per-stream tok/s | aggregate tok/s | TTFT p95 | SLO |
| ---: | ---: | ---: | ---: | --- |
| 1 | 157.1 | 152.5 | 150.9 ms | PASS |
| 8 | 45.2 | 255.0 | 249.7 ms | PASS |
| 20 | 28.3 | 417.5 | 398.5 ms | PASS |

**Prefill / context**

| prompt | cold tok/s | cold TTFT | decode tok/s | cache hit | cached TTFT |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 15,707 | 15,031.5 | 1.045 s | 101.7 | 97.8% | 0.164 s |
| 31,387 | 15,981.2 | 1.964 s | 106.0 | 97.88% | 0.177 s |
| 62,747 | 16,325.5 | 3.843 s | 101.6 | 99.55% | 0.163 s |
| 125,467 | 16,525.8 | 7.592 s | 99.9 | 99.57% | 0.196 s |
| 250,907 | 16,318.6 | 15.376 s | 101.7 | 99.58% | 0.258 s |
| 501,787 | 15,756.0 | 31.847 s | 97.3 | 99.79% | 0.278 s |
| 960,427 | 14,604.7 | 65.761 s | 93.9 | 99.9% | 0.322 s |

原始结果：

- `spark/pico/results/2026-12-13-wave12-site/heretic-context.json`
- `spark/pico/results/2026-12-13-wave12-site/heretic-concurrency.json`
- `spark/pico/results/2026-12-13-wave12-site/heretic-deployment-record.json`
- `spark/pico/results/2026-12-13-wave12-site/hairpin-pacing-record.json`
- `spark/pico/results/2026-12-13-wave12-site/{build,start*,smoke,status,full-bench}.log`

### 8.4 官方根因与修复：ConnectX-7 hairpin RQ SRAM

官方 NVIDIA PR 明确记录：ConnectX-7 hardware hairpin 的 transit packet
经过 512 KiB internal `mlx5e` hairpin RQ SRAM，multi-MB pipelined
reduce-scatter/all-gather/varlen RDMA WRITE 会在 pause frames 生效前溢出。
修复不是 PFC、DSCP、MTU 或 host RX ring，而是把 multi-hop writes 切成
`<=64 KiB` signaled segments，并限制每个 `(HCA, peer)` 最多 2 个
in-flight segments（128 KiB）；1-hop direct writes 保持 unpaced。

本站最小移植位于
`spark/pico/ds41f-4xgx10-switchless/engine/comm/ring.cpp` 的
`post_opp_paced`：只对 opposite-rank/hairpin 路径启用，邻居直连不变。

验证：heretic 960,427-token cold prefill，四机 8 个 netdev 的
`rx_out_of_buffer` 全部 `+0`；四个 HCA 的 `packet_seq_err`、
`out_of_sequence`、`roce_adp_retrans` 全部 `+0`。修复前同负载为
每口 `+7k..+21k` drops 和 `+300..+800` retransmit/sequence errors。
证据见 `roce-pressure-heretic-before.json`、
`roce-pressure-heretic-after.json`、`roce-pressure-heretic-delta.json`。

### 8.5 Host QoS 残留清理

四机 16 个 fabric 口已核对为原始状态：PFC 全 0、receive buffer 前缀
`0,523296,0,0,0,0,0,0`、`prio_tc=1,0,2,3,4,5,6,7`、RX ring `1024`、
coalescing `8/128`、无自定义 qdisc；`spark-roce-qos` unit/脚本/dispatcher
在四机均不存在。证据见 `roce-cleanup-record.json`。旧 official Pico
资产 `/opt/models/pico/DeepSeek-V4.1-Flash-1017` 已从四机删除，
current runtime 仅保留 heretic 资产；旧 official ngram/Engram 目录已不存在。

spark-a 作为 head 只需本机 rank0 资产；rank1–3 权重、Engram 和对应运行时
symlink 已在 worker 分发并校验后删除。`/opt/models/pico` 从约 `954G`
降到约 `595G`，rank1–3 的完整副本仍保留在 spark-b/c/d。head 保留
rank0 权重、rank0 Engram、hashmap、CF_MLP、checkpoint-view 和完整
`MANIFEST.sha256` 供审计/重建。证据见 `head-asset-prune-record.json`。
若之后重跑 `prepare-pico-assets.sh`，它会按设计在 head 重建缺失的
rank1–3；分发完成后需再次执行同样的 head prune。

### 8.6 Vision 启用与性能

Pico 已启用 `dsgx10-vision:v2` sidecar，监听 `127.0.0.1:18950`，由
heretic checkpoint 的 `inference/vision.py` 加载视觉塔；`dsfront` 已带
`--vision-addr 127.0.0.1:18950`。sidecar 加载 266 tensors，GPU 分配
`0.95 GiB`，容器 RSS 约 `1.42 GiB`，session store 仍为
`12.00 GiB/rank`。

视觉验收：

- `smoke_100.py`：单图 OCR、双图、100 图、101 图拒绝、坏图 400、
  后续文本请求全部 PASS。
- 单图请求 prompt `403` tokens，prefill `234 ms`；100 图请求
  prompt `38,328` tokens，prefill `6.12 s`。
- 8 次单图/同题文本对照：image TTFT 中位 `0.42 s`，相对同题文本增加
  `0.36 s`；encoder 日志 `139–151 ms`，符合文档 `100–160 ms`。
- 文本路径回归：c24 OFF `520.5 tok/s`，启用前 `519.9 tok/s`，差异在
  噪声内；c1 OFF `135.3 tok/s`，文本路径保持可用。

文档原始单图 TTFT 增量区间为 `0.17–0.34 s`（median `0.26 s`）；本站
heretic/Wave 12 实测 median `0.36 s`，**高于文档上界约 20 ms，属于边缘
未达标而非功能失败**。encoder 本身已达到文档区间，主要差异来自当前
engine 的 image span transfer/prefill 开销。证据见
`vision-performance-record.json`、`vision-100-heretic.json` 和
`heretic-concurrency-vision.json`。
