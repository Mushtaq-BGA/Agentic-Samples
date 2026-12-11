# Agent Toolkit Lite (K3s)

A single-node Kubernetes setup: [K3s](https://k3s.io), [KServe](https://kserve.github.io) for the model, [CloudNativePG](https://cloudnative-pg.io) for PostgreSQL, a model gateway ([LiteLLM](https://github.com/BerriAI/litellm) or [agentgateway](https://agentgateway.dev), your choice), and [kagent](https://kagent.dev) for agents. Everything except K3s is installed from Helm charts by one script, `atk-lite.sh`.

```
browser ─► kagent UI :8080 ─► kagent (agents in Substrate gVisor sandboxes)
                                  │ OpenAI API, own LiteLLM key
                                  ▼
client  ─► gateway :4000 ───────► KServe InferenceService or LLMInferenceService iim-qwen3-4b (IIM, vLLM on Xeon)
           LiteLLM or agentgateway
              │
              ▼
        PostgreSQL 16 (CloudNativePG): litellm db · kagent db (schemas kagent + substrate)
```

| Component | Version | Installed as | Namespace |
|---|---|---|---|
| K3s | v1.37.3+k3s1 | get.k3s.io (Traefik off) | — |
| Helm | v4.3.3 | get-helm-4 | — |
| cert-manager | v1.21.3 | Helm `oci://quay.io/jetstack/charts/cert-manager` | `cert-manager` |
| KServe | v0.21.0, Standard mode (no Knative/Istio) | Helm `kserve-crd`, `kserve-resources` | `kserve` |
| CloudNativePG | operator 1.31.0 (chart 0.30.0) + `cluster` chart 0.9.0 | Helm `cnpg/cloudnative-pg`, `cnpg/cluster` | `cnpg-system`, `postgres` |
| LiteLLM (`GATEWAY=litellm`) | 1.113.1, `LITELLM_RUST_FIRST=true` | Helm `oci://ghcr.io/berriai/litellm/chart/litellm` | `litellm` |
| agentgateway (`GATEWAY=agentgateway`) | 1.8.1, Gateway API v1.7.0 | Helm `oci://cr.agentgateway.dev/charts/agentgateway` | `agentgateway-system`, `ai-gateway` |
| Model | `iim-qwen3-4b` (IIM image), weights in a PVC | InferenceService or LLMInferenceService (`model.kind`) | `models` |
| kagent + Substrate | 1.0.1 + 1.0.1 | `kagent install` CLI (runs the kagent and Substrate Helm charts) | `kagent`, `ate-system`, `podcertificate-controller-system` |

## Prerequisites

- Ubuntu with `sudo`, `curl`, `openssl`, `python3` with PyYAML; Linux 5.12+ with cgroup v2 (gVisor sandboxes).
- Enough memory for the model (`model.memory`, 40 GiB by default) plus about 6 GiB for the platform.
- Optional: a Docker Hub login in `~/.docker/config.json` (`docker login`). It is reused for K3s image pulls and avoids Docker Hub's anonymous rate limit.

## Install

```bash
vi k3s/config.yaml          # gateway, model, proxy, versions
./k3s/atk-lite.sh install   # asks once, then installs everything (-y: no prompt)
./k3s/atk-lite.sh validate  # chat through the gateway, then a prompt to the kagent agent
```

Environment variables override `config.yaml` (`GATEWAY`, `DEPLOY_MODEL`, `MODEL_ID`, `MODEL_KIND`, `MODEL_CPU`, `MODEL_MEMORY`, `KAGENT_VERSION`, …). To install the platform first and the model later: `DEPLOY_MODEL=false ./k3s/atk-lite.sh install`, then `./k3s/atk-lite.sh install` again.

### Models

The model comes from a fixed template in `manifests/model/` (one per `model.kind`) plus an engine file in `manifests/model/engines/` (`model.engine`) with the container's command, args and env:

```bash
DEPLOY_MODEL=true ./k3s/atk-lite.sh install                                     # what config.yaml says
MODEL_KIND=llminferenceservice ./k3s/atk-lite.sh install                         # the other KServe kind
MODEL_ID=Qwen/Qwen3-8B MODEL_CPU=48 MODEL_MEMORY=64Gi ./k3s/atk-lite.sh install  # another model and size
MODEL_ENGINE=vllm ./k3s/atk-lite.sh install                                      # upstream vLLM instead of IIM
```

| `model.engine` | Image (default) | Server |
|---|---|---|
| `iim` | `docker.io/intel/inference-xeon-<org>-<model>:0.1.0` | IIM launcher; picks a tuned vLLM profile for the CPU |
| `vllm` | `public.ecr.aws/q9t5s3a7/vllm-cpu-release-repo:v0.28.0` | `vllm serve /mnt/models` with the flags in `engines/vllm.yaml` |

`model.args` adds engine flags and `model.env` adds container env on top of the engine file. Another engine is one more file in `engines/` (`image:`, `command:`, `args:`, `env:`, `securityContext:`). A model that spans NUMA nodes (vLLM `--tensor-parallel-size` = NUMA nodes) needs `model.dedicated_cpus: false`. With CPU pinning, the topology manager admits a Guaranteed pod only on one NUMA node, so the pod runs without a CPU limit and vLLM binds each rank to a node itself. For example, Gemma 4 12B on both sockets:

```yaml
model:
  engine: vllm
  id: google/gemma-4-12B-it
  cpu: 8                        # request only; no limit with dedicated_cpus: false
  memory: 160Gi
  storage: 60Gi
  kv_cache_gb: 40
  dedicated_cpus: false
  tool_parser: gemma4
  args: ["--tensor-parallel-size=2", "--distributed-executor-backend=mp", "--block-size=128",
         "--max-num-batched-tokens=2048", "--max-num-seqs=256", "--trust-remote-code", "--language-model-only"]
  env: { VLLM_CPU_SGL_KERNEL: "0", VLLM_ALLOW_LONG_MAX_MODEL_LEN: "1", VLLM_ENGINE_ITERATION_TIMEOUT_S: "120", VLLM_RPC_TIMEOUT: "100000" }
```

The name and image follow from the Hugging Face id and the engine (`Qwen/Qwen3-8B` with `iim` → `iim-qwen3-8b`, `docker.io/intel/inference-xeon-qwen-qwen3-8b:0.1.0`) unless `model.name` / `model.image` are set. One model runs at a time: a model of another name (another id or engine) is removed on install, and its weights PVC stays. The weights are downloaded once into the PVC `<name>-weights` (`model.storage`) and mounted read-only at `/mnt/models`, so restarts and kind or gateway switches do not download again.

| `model.kind` | LiteLLM | agentgateway |
|---|---|---|
| `inferenceservice` | Service `<name>-predictor` | HTTPRoute to `<name>-predictor` |
| `llminferenceservice` | Service `<name>-kserve-workload-svc:8000`, no router | KServe's EPP scheduler and InferencePool `<name>-inference-pool`, our HTTPRoute to the pool |

With `llminferenceservice`, the install adds KServe's LLMInferenceService controller and presets (`kserve-llmisvc-*`, `kserve-runtime-configs`) and turns on agentgateway's Inference Extension.

`atk-lite.sh` first stops the Docker stack (`docker/agent-toolkit.sh down`; its data stays) so the two do not compete for ports and CPU. It is idempotent: run it again after changing `config.yaml`.

| Endpoint | Address |
|---|---|
| kagent UI | `http://localhost:8080` |
| Model API (either gateway) | `http://localhost:4000/v1` — key in `k3s/.secrets`: `LITELLM_MASTER_KEY` or `AGENTGATEWAY_ADMIN_KEY` |
| LiteLLM dashboard (`GATEWAY=litellm`) | `http://localhost:4000/ui` — user `admin`, password `LITELLM_MASTER_KEY` |
| kubectl | `export KUBECONFIG=~/.kube/k3s.yaml` |

Both UIs use K3s's built-in load balancer on the host ports. Over SSH, forward 8080 and 4000.

## Gateway: LiteLLM or agentgateway

`gateway` in `config.yaml` selects the model gateway. Both serve the OpenAI API on `http://localhost:4000/v1` and take `Authorization: Bearer <key>`, so clients and kagent only change their key.

| | `litellm` (default) | `agentgateway` |
|---|---|---|
| Keys | `LITELLM_MASTER_KEY`, plus a virtual key per client | `AGENTGATEWAY_ADMIN_KEY`; kagent has its own key |
| Extras | Spend tracking, budgets, dashboard at `/ui` | Lightweight Rust proxy; routes by the `"model"` field of the request |

To switch, change `gateway` and run `./k3s/atk-lite.sh install` again. It removes the other gateway (LiteLLM's database is kept) and points kagent at the new one. See [docs/agent-flows.md](docs/agent-flows.md) for the agent flow and the security checks at each step.

## How the pieces fit

- **Model.** A one-time Job downloads `hf://Qwen/Qwen3-4B` (through the proxy) into the PVC `iim-qwen3-4b-weights`. KServe mounts it at `/mnt/models` and the IIM launcher serves it with the image's tuned profile, at `http://iim-qwen3-4b-predictor.models.svc.cluster.local/v1` (InferenceService) or `http://iim-qwen3-4b-kserve-workload-svc.models.svc.cluster.local:8000/v1` (LLMInferenceService).
- **LiteLLM** routes `iim-qwen3-4b` (and the alias `Qwen/Qwen3-4B`) to that URL, and keeps keys and spend in Postgres. With `LITELLM_RUST_FIRST=true`, a Rust gateway takes the requests first. In 1.113.1 it answers `POST /v1/messages` itself and hands every other route, including `/v1/chat/completions`, to the Python proxy.
- **kagent** uses LiteLLM as its OpenAI provider through the ModelConfig `<model name>` (`manifests/kagent/modelconfig.yaml`), with its own LiteLLM virtual key (alias `kagent`, Secret `kagent-gateway-key`). The kagent chart also creates `default-model-config` from the same values, for agents created in the UI. Agents run in Substrate's gVisor sandboxes, which can only reach the URLs their egress policy allows. The model URL is allowed automatically; use full DNS names (`*.svc.cluster.local`). Agents cannot use the corporate proxy; LiteLLM makes any internet calls.
- **PostgreSQL.** One CloudNativePG cluster `postgres` (service `postgres-rw.postgres.svc.cluster.local`). The `litellm` database belongs to LiteLLM. The `kagent` database holds kagent's and Substrate's schemas, each with an owner and a read/write login, created with each project's own `setup.sql`.

## Agents

`manifests/kagent/test-agent.yaml` defines `assistant`, using the ModelConfig of the deployed model (`iim-qwen3-4b`). Create more in the kagent UI, or as YAML:

```yaml
apiVersion: api.kagent.dev/v1alpha3
kind: Agent
metadata: { name: my-agent, namespace: kagent }
spec:
  template:
    inline:
      modelConfig: { name: iim-qwen3-4b }   # the deployed model's ModelConfig
      description: What it does
      systemPrompt: How it behaves
  harnessRef: { name: kagent-default }
```

Each running agent gets its own sandbox (1 CPU, 1 GiB by default; `config.runtimeDefaults` in `values/kagent.yaml`). The install uses kagent's `minimal` profile, which leaves out its ten sample agents.

## Files

| File | Purpose |
|---|---|
| `config.yaml` | All settings |
| `atk-lite.sh` | install, status, validate, uninstall |
| `values/cnpg-cluster.yaml` | PostgreSQL cluster, role and databases |
| `values/litellm.yaml` | LiteLLM chart values (routes are generated into `values/litellm-models.yaml`) |
| `values/kagent.yaml` | kagent chart values (the installer config and the model and proxy values are generated into a temporary directory at install) |
| `manifests/model/` | Model templates: `weights.yaml` (PVC + download Job), `inferenceservice.yaml` (+ `-route.yaml`), `llminferenceservice.yaml` (+ `-epp.yaml`), `engines/<engine>.yaml` |
| `values/substrate.yaml` | Substrate and atelet CPU limits |
| `manifests/kagent/modelconfig.yaml` | kagent ModelConfig for the deployed model (gateway URL, key Secret) |
| `manifests/kagent/test-agent.yaml` | The `assistant` agent |
| `.secrets` | Generated passwords and keys (mode 600, git-ignored); kept across runs |

## Notes

- PostgreSQL: CloudNativePG gives CONNECT only to a database's owner, so the script grants it to kagent's and Substrate's login users.
- Substrate's certificate authorities expire after one year and are not renewed automatically. See the kagent Helm README ("Pod Certificates") for replacing them.
- `atk-lite.sh uninstall` removes K3s and everything in it, including the database. `k3s/.secrets` stays.
- The model pod gets plain CPU and memory requests. NUMA pinning (kubelet static CPU manager) is not set up yet; the pod has `SYS_NICE` so vLLM can bind its memory.
