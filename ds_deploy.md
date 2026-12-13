# spark/pico 部署与验收计划（Wave 12）

> 日期：2026-12-13
> 状态：本站适配完成，远端构建/部署/性能验收执行中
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
| 模型变体 | 默认 `official`；`abliterated` 仅作为显式 variant |
| 资产根 | `/opt/models/pico/DeepSeek-V4.1-Flash-1017` |
| runtime | `/opt/runtime_assets/pico` |
| 启动门禁 | 四机 `MemAvailable >= 100 GiB`；Pico session store `>= 8 GiB` |
| 切换互斥 | `8888` 同时只允许一个目标；入口不自动停止其他 target |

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

## 4. 模型与资产

默认使用官方上游：

```text
/opt/models/deepseek-ai/DeepSeek-V4.1-Flash-1017
```

Pico 自有资产：

```text
/opt/models/pico/DeepSeek-V4.1-Flash-1017/
├── checkpoint-view/          # 官方 metadata 私有复制 + safetensors 硬链接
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
  'cd /opt/doc/spark/pico && ./prepare-pico-assets.sh --variant official'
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

## 8. 当前证据边界

- 本地合并与父级合同已通过定向测试；不代表远端性能已达标。
- 远端构建、资产生成和实际 benchmark 完成后，必须在本文件回填命令、
  SHA、PID、请求样例与数字。
- 任何“零丢包/长 prefill/tool calling 通过”的结论，只以本轮现场日志和
  `sparkring fabric verify` 为准，不沿用历史 Pico Wave 11 数字。
