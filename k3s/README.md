# Intel® Agent Toolkit — K3s

A single-node Kubernetes setup: [K3s](https://k3s.io), [KServe](https://kserve.github.io) for the model, [CloudNativePG](https://cloudnative-pg.io) for PostgreSQL, the [LiteLLM](https://github.com/BerriAI/litellm) gateway, and [kagent](https://kagent.dev) for agents. Everything except K3s is installed from Helm charts by one script.

```
browser ─► kagent UI :8080 ─► kagent (agents in Substrate gVisor sandboxes)
                                  │ OpenAI API, own LiteLLM key
                                  ▼
client  ─► LiteLLM :4000 ───────► KServe InferenceService iim-qwen3-4b (IIM, vLLM on Xeon)
              │
              ▼
        PostgreSQL 16 (CloudNativePG): litellm db · kagent db (schemas kagent + substrate)
```

| Component | Version | Installed as | Namespace |
|---|---|---|---|
| K3s | v1.37.3+k3s1 | get.k3s.io (Traefik off) | — |
| cert-manager | v1.21.3 | Helm `oci://quay.io/jetstack/charts/cert-manager` | `cert-manager` |
| KServe | v0.21.0, Standard mode (no Knative/Istio) | Helm `kserve-crd`, `kserve-resources` | `kserve` |
| CloudNativePG | operator 1.31.0 (chart 0.30.0) + `cluster` chart 0.9.0 | Helm `cnpg/cloudnative-pg`, `cnpg/cluster` | `cnpg-system`, `postgres` |
| LiteLLM | 1.113.1, `LITELLM_RUST_FIRST=true` | Helm `oci://ghcr.io/berriai/litellm/chart/litellm` | `litellm` |
| Model | `iim-qwen3-4b` (IIM image) | InferenceService | `models` |
| kagent + Substrate | 1.0.1 + 1.0.0 | `kagent install` CLI (runs the kagent and Substrate Helm charts) | `kagent`, `ate-system`, `podcertificate-controller-system` |

## Prerequisites

- Ubuntu with `sudo`, `curl`, `openssl`, `python3`; Linux 5.12+ with cgroup v2 (gVisor sandboxes).
- Enough memory for the model (`MODEL_MEMORY`, 40 GiB by default) plus about 6 GiB for the platform.
- Optional: a Docker Hub login in `~/.docker/config.json` (`docker login`). It is reused for K3s image pulls and avoids Docker Hub's anonymous rate limit.

## Install

```bash
vi k3s/config.env          # versions, proxy, model, CPU/memory
./k3s/install.sh           # asks once, then installs everything (-y: no prompt)
./k3s/install.sh validate  # chat through LiteLLM, then a prompt to the kagent agent
```

`install.sh` first stops the Docker stack (`docker/agent-toolkit.sh down`; its data stays) so the two do not compete for ports and CPU. It is idempotent: run it again after changing `config.env`.

| Endpoint | Address |
|---|---|
| kagent UI | `http://localhost:8080` |
| LiteLLM API | `http://localhost:4000/v1` — key: `LITELLM_MASTER_KEY` in `k3s/.secrets` |
| LiteLLM dashboard | `http://localhost:4000/ui` — user `admin`, password `LITELLM_MASTER_KEY` |
| kubectl | `export KUBECONFIG=~/.kube/k3s.yaml` |

Both UIs use K3s's built-in load balancer on the host ports. Over SSH, forward 8080 and 4000.

## How the pieces fit

- **Model.** KServe's storage initializer downloads `hf://Qwen/Qwen3-4B` into `/mnt/models` (through the proxy, via the `hf-proxy` ClusterStorageContainer). The IIM launcher then serves it with the image's tuned profile. It is reachable in the cluster at `http://iim-qwen3-4b-predictor.models.svc.cluster.local/v1`.
- **LiteLLM** routes `iim-qwen3-4b` (and the alias `Qwen/Qwen3-4B`) to that URL, and keeps keys and spend in Postgres. With `LITELLM_RUST_FIRST=true`, a Rust gateway takes the requests first. In 1.113.1 it answers `POST /v1/messages` itself and hands every other route, including `/v1/chat/completions`, to the Python proxy.
- **kagent** uses LiteLLM as its OpenAI provider (`default-model-config`), with its own LiteLLM virtual key (alias `kagent`). Agents run in Substrate's gVisor sandboxes, which can only reach the URLs their egress policy allows. The model URL is allowed automatically; use full DNS names (`*.svc.cluster.local`). Agents cannot use the corporate proxy; LiteLLM makes any internet calls.
- **PostgreSQL.** One CloudNativePG cluster `postgres` (service `postgres-rw.postgres.svc.cluster.local`). The `litellm` database belongs to LiteLLM. The `kagent` database holds kagent's and Substrate's schemas, each with an owner and a read/write login, created with each project's own `setup.sql`.

## Agents

`manifests/test-agent.yaml` defines `assistant`. Create more in the kagent UI, or as YAML:

```yaml
apiVersion: api.kagent.dev/v1alpha3
kind: Agent
metadata: { name: my-agent, namespace: kagent }
spec:
  template:
    inline:
      modelConfig: { name: default-model-config }
      description: What it does
      systemPrompt: How it behaves
  harnessRef: { name: kagent-default }
```

Each running agent gets its own sandbox (1 CPU, 1 GiB by default; `config.runtimeDefaults` in `kagent/kagent-values.yaml`). The install uses kagent's `minimal` profile, which leaves out its ten sample agents.

## Files

| File | Purpose |
|---|---|
| `config.env` | All settings |
| `install.sh` | install, status, validate, uninstall |
| `values/cnpg-cluster.yaml` | PostgreSQL cluster, role and databases |
| `values/litellm.yaml` | LiteLLM chart values (routes are generated into `values/litellm-models.yaml`) |
| `kagent/config.yaml`, `kagent/kagent-values.yaml` | kagent CLI config and chart values (`model-values.yaml` and `atelet-values.yaml` are generated) |
| `manifests/test-agent.yaml` | The `assistant` agent |
| `.secrets` | Generated passwords and keys (mode 600, git-ignored); kept across runs |

## Notes

- Substrate's certificate authorities expire after one year and are not renewed automatically. See the kagent Helm README ("Pod Certificates") for replacing them.
- `install.sh uninstall` removes K3s and everything in it, including the database. `k3s/.secrets` stays.
- The model pod gets plain CPU and memory requests. NUMA pinning (kubelet static CPU manager) is not set up yet; the pod has `SYS_NICE` so vLLM can bind its memory.
