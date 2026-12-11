#!/usr/bin/env bash
# Copyright (C) 2025-2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0
# =============================================================================
# Agent Toolkit Lite — single-node K3s with KServe, CloudNativePG, a model gateway
# (LiteLLM or agentgateway) and kagent. Settings: k3s/config.yaml
#
# Usage: ./k3s/atk-lite.sh <command> [options]
#   install           install or update everything
#   status            nodes, pods, model and endpoints
#   validate          chat through LiteLLM, then a prompt to the kagent "assistant" agent
#                     (and its trace in Tempo with tracing.enabled)
#   model deploy      deploy or switch the model only (model, gateway route, kagent ModelConfig)
#   model undeploy    remove the model, its gateway route and ModelConfig (weights are kept)
#   model status      the deployed models and the one in config.yaml: kind, engine, CPU,
#                     memory, pinned CPUs, deployed
#   uninstall         remove K3s and everything in it, including the database
#                     (keeps k3s/.secrets and the Docker stack's data)
#
# Options:
#   -y, --yes                 do not ask for confirmation
#   --purge                   model undeploy: also delete the downloaded weights
# Model options (install, model deploy; they override config.yaml model.*, not saved):
#   --id ID                   Hugging Face id, e.g. Qwen/Qwen3-8B
#   --engine iim|vllm|ovms    --kind llminferenceservice|inferenceservice
#                             (ovms: --id OpenVINO/<model>, e.g. OpenVINO/Qwen3-8B-int4-ov)
#   --cpu N                   --memory 64Gi            --storage 40Gi
#   --name NAME               --image IMAGE            --tool-parser hermes
#   --kv-cache-gb N           --dedicated-cpus true|false (or --no-dedicated-cpus)
#   --args "FLAGS"            extra engine flags, e.g. "--tensor-parallel-size=2" (replaces model.args)
#   --env KEY=VALUE           extra container env, repeatable (replaces model.env)
# Example: ./k3s/atk-lite.sh model deploy --id Qwen/Qwen3-8B --cpu 48 --memory 64Gi -y
# =============================================================================
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(dirname "${DIR}")"

# Command-line options, read before config.yaml. A model option sets the variable that
# an environment variable would (--cpu -> MODEL_CPU), so it wins over config.yaml.
ARGS=() YES=false HELP=false PURGE=false
model_env=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --*=*) set -- "${1%%=*}" "${1#*=}" "${@:2}"; continue ;;     # --cpu=48 -> --cpu 48
        -y|--yes) YES=true ;;
        -h|--help) HELP=true ;;
        --purge) PURGE=true ;;
        --no-dedicated-cpus) export MODEL_DEDICATED_CPUS=false ;;
        --id|--engine|--kind|--cpu|--memory|--storage|--name|--image|--tool-parser|--kv-cache-gb|--dedicated-cpus|--args|--env)
            [[ $# -ge 2 && -n "$2" ]] || { echo "$1 needs a value" >&2; exit 1; }
            if [[ "$1" == --env ]]; then
                [[ "$2" == ?*=* ]] || { echo "--env takes KEY=VALUE, got: $2" >&2; exit 1; }
                model_env+=("$2")
            else
                opt="${1#--}"; opt="${opt//-/_}"
                export "MODEL_${opt^^}=$2"           # --kv-cache-gb -> MODEL_KV_CACHE_GB
            fi
            shift ;;
        -*) echo "unknown option: $1 (see --help)" >&2; exit 1 ;;
        *) ARGS+=("$1") ;;
    esac
    shift
done
if (( ${#model_env[@]} )); then
    MODEL_ENV="$(python3 -I -c 'import json, sys; print(json.dumps(dict(a.split("=", 1) for a in sys.argv[1:])))' "${model_env[@]}")"
    export MODEL_ENV
fi
set -- "${ARGS[@]+"${ARGS[@]}"}"

# config.yaml -> shell variables; an environment variable of the same name wins.
load_config() {
    python3 - "${DIR}/config.yaml" <<'EOF'
import json, shlex, sys, yaml
c = yaml.safe_load(open(sys.argv[1]))
m, p, t = c["model"], c["proxy"], c.get("tracing") or {}
out = {
    "GATEWAY": c["gateway"], "DEPLOY_MODEL": m["deploy"], "MODEL_KIND": m.get("kind", "llminferenceservice"),
    "MODEL_NAME": m.get("name"), "MODEL_ID": m["id"], "MODEL_IMAGE": m.get("image"),
    "MODEL_ENGINE": m.get("engine", "iim"), "MODEL_DEDICATED_CPUS": m.get("dedicated_cpus", True),
    "MODEL_ARGS": json.dumps(m.get("args") or []), "MODEL_ENV": json.dumps(m.get("env") or {}),
    "MODEL_TOOL_PARSER": m["tool_parser"], "MODEL_CPU": m["cpu"], "MODEL_MEMORY": m["memory"],
    "MODEL_STORAGE": m.get("storage", "20Gi"),
    "MODEL_KV_CACHE_GB": m["kv_cache_gb"], "LITELLM_RUST_FIRST": c["litellm"]["rust_first"],
    "HTTP_PROXY_URL": p["http"], "HTTPS_PROXY_URL": p["https"], "NO_PROXY_LIST": p["no_proxy"],
    "DOCKERHUB_FROM_DOCKER_CONFIG": c["dockerhub_from_docker_config"],
    "CPU_PINNING": c.get("cpu", {}).get("pinning", False),
    "CPU_RESERVED_CORES_PER_NUMA": c.get("cpu", {}).get("reserved_cores_per_numa", 2),
    "TRACING": t.get("enabled", False), "TRACING_PORT": t.get("port", 3000),
    "TRACING_CAPTURE_CONTENT": t.get("capture_content", True), "TRACING_LOGIN": t.get("login", True),
    "TRACING_RETENTION": t.get("retention", "168h"), "TRACING_STORAGE": t.get("storage", "10Gi"),
}
out.update({f"{k.upper()}_VERSION": x for k, x in c["versions"].items()})
for k, x in out.items():
    x = str(x).lower() if isinstance(x, bool) else ("" if x is None else str(x))
    print(f'[[ -n "${{{k}:-}}" ]] || {k}={shlex.quote(x)}')
EOF
}
config="$(load_config)" || { echo "cannot read ${DIR}/config.yaml" >&2; exit 1; }
eval "${config}"
HF_TOKEN="${HF_TOKEN:-}"
# The engine's container settings: manifests/model/engines/<model.engine>.yaml.
ENGINE_FILE="${DIR}/manifests/model/engines/${MODEL_ENGINE}.yaml"
[[ -f "${ENGINE_FILE}" ]] || { echo "model.engine ${MODEL_ENGINE}: no ${ENGINE_FILE}" >&2; exit 1; }
# Name and image follow from the Hugging Face id and the engine unless set: Qwen/Qwen3-4B
# with engine iim -> iim-qwen3-4b and docker.io/intel/inference-xeon-qwen-qwen3-4b:0.1.0
# (the image: line of the engine file).
# shellcheck disable=SC2153  # MODEL_ID comes from load_config
model_slug="${MODEL_ID,,}"
MODEL_SLUG="${model_slug//\//-}"
[[ -n "${MODEL_NAME}" ]] || MODEL_NAME="${MODEL_ENGINE}-${model_slug##*/}"
if [[ -z "${MODEL_IMAGE}" ]]; then
    MODEL_IMAGE="$(sed -n 's/^image: *\([^ #]*\).*/\1/p' "${ENGINE_FILE}")"
    MODEL_IMAGE="${MODEL_IMAGE//'${MODEL_SLUG}'/${MODEL_SLUG}}"
fi
case "${MODEL_KIND}" in inferenceservice|llminferenceservice) ;; *) echo "model.kind must be inferenceservice or llminferenceservice" >&2; exit 1 ;; esac
# OVMS serves OpenVINO models only; it does not convert the original weights at start.
[[ "${MODEL_ENGINE}" != ovms || "${MODEL_ID}" == OpenVINO/* ]] || {
    echo "engine ovms needs an OpenVINO model id, e.g. --id OpenVINO/${MODEL_ID##*/}-int4-ov (see https://huggingface.co/OpenVINO/models): ${MODEL_ID}" >&2; exit 1; }
[[ "${MODEL_CPU}" =~ ^[0-9]+(\.[0-9]+)?$|^[0-9]+m$ ]] || { echo "model cpu must be a number, e.g. 32 or 500m: ${MODEL_CPU}" >&2; exit 1; }
[[ "${MODEL_MEMORY}" =~ ^[0-9]+(Ki|Mi|Gi|Ti)?$ ]] || { echo "model memory must be e.g. 40Gi: ${MODEL_MEMORY}" >&2; exit 1; }
[[ "${MODEL_STORAGE}" =~ ^[0-9]+(Ki|Mi|Gi|Ti)?$ ]] || { echo "model storage must be e.g. 20Gi: ${MODEL_STORAGE}" >&2; exit 1; }
[[ "${TRACING}" == true || "${TRACING}" == false ]] || { echo "tracing.enabled must be true or false: ${TRACING}" >&2; exit 1; }
[[ "${TRACING_LOGIN}" == true || "${TRACING_LOGIN}" == false ]] || { echo "tracing.login must be true or false: ${TRACING_LOGIN}" >&2; exit 1; }
GRAFANA_ANONYMOUS="$([[ "${TRACING_LOGIN}" == true ]] && echo false || echo true)"
[[ "${MODEL_DEDICATED_CPUS}" == true || "${MODEL_DEDICATED_CPUS}" == false ]] \
    || { echo "model dedicated_cpus must be true or false: ${MODEL_DEDICATED_CPUS}" >&2; exit 1; }
SECRETS_FILE="${DIR}/.secrets"
export KUBECONFIG="${KUBECONFIG:-${HOME}/.kube/k3s.yaml}"
export PATH="${HOME}/.local/bin:${PATH}"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
ok()   { echo -e "${GREEN}✔  $*${NC}"; }
warn() { echo -e "${YELLOW}⚠  $*${NC}" >&2; }
info() { echo -e "${CYAN}ℹ  $*${NC}"; }
step() { echo -e "\n${CYAN}━━ $* ━━${NC}"; }
die()  { echo -e "${RED}✘  $*${NC}" >&2; exit 1; }

confirm() {
    [[ "${YES}" == "true" ]] && return 0
    read -r -p "$1 [y/N] " reply
    [[ "${reply}" =~ ^[Yy]$ ]] || die "cancelled"
}

# --- Proxy -------------------------------------------------------------------
HTTP_PROXY_URL="${HTTP_PROXY_URL:-${http_proxy:-${HTTP_PROXY:-}}}"
HTTPS_PROXY_URL="${HTTPS_PROXY_URL:-${https_proxy:-${HTTPS_PROXY:-}}}"
NO_PROXY_LIST="${NO_PROXY_LIST:-${no_proxy:-${NO_PROXY:-localhost,127.0.0.1}}}"
# The node's own IP and the cluster CIDRs never go through the proxy.
for entry in "$(hostname -I | awk '{print $1}')" 10.42.0.0/16 10.43.0.0/16 .svc .cluster.local; do
    [[ -z "${entry}" || ",${NO_PROXY_LIST}," == *",${entry},"* ]] || NO_PROXY_LIST="${NO_PROXY_LIST},${entry}"
done
export HTTP_PROXY="${HTTP_PROXY_URL}" HTTPS_PROXY="${HTTPS_PROXY_URL}" NO_PROXY="${NO_PROXY_LIST}"
export http_proxy="${HTTP_PROXY_URL}" https_proxy="${HTTPS_PROXY_URL}" no_proxy="${NO_PROXY_LIST}"

# --- Secrets: generated once, kept across runs --------------------------------
secret_get() { grep -E "^$1=" "${SECRETS_FILE}" 2>/dev/null | head -1 | cut -d= -f2-; }
secret_set() {
    local tmp; tmp="$(mktemp)"
    grep -v -E "^$1=" "${SECRETS_FILE}" > "${tmp}" || true
    echo "$1=$2" >> "${tmp}"; chmod 600 "${tmp}"; mv "${tmp}" "${SECRETS_FILE}"
}
ensure_secrets() {
    local key value
    touch "${SECRETS_FILE}"; chmod 600 "${SECRETS_FILE}"
    for key in POSTGRES_ADMIN_PASSWORD LITELLM_DB_PASSWORD LITELLM_MASTER_KEY LITELLM_SALT_KEY \
               KAGENT_OWNER_PASSWORD KAGENT_READWRITE_PASSWORD \
               SUBSTRATE_OWNER_PASSWORD SUBSTRATE_READWRITE_PASSWORD \
               AGENTGATEWAY_ADMIN_KEY AGENTGATEWAY_KAGENT_KEY GRAFANA_ADMIN_PASSWORD; do
        [[ -n "$(secret_get "${key}")" ]] && continue
        case "${key}" in
            LITELLM_MASTER_KEY|AGENTGATEWAY_*_KEY) value="sk-$(openssl rand -hex 16)" ;;
            *)                  value="$(openssl rand -hex 16)" ;;   # hex: no URL escaping needed
        esac
        echo "${key}=${value}" >> "${SECRETS_FILE}"
    done
}

ns_apply() { kubectl create namespace "$1" --dry-run=client -o yaml | kubectl apply -f - >/dev/null; }

# Print a template with its ${VAR} placeholders filled in; unknown placeholders are an error.
TEMPLATE_VARS=(MODEL_NAME MODEL_ID MODEL_SLUG MODEL_IMAGE MODEL_CPU MODEL_MEMORY MODEL_STORAGE MODEL_TOOL_PARSER MODEL_KV_CACHE_GB
               MODEL_GATEWAY_URL KSERVE_VERSION HTTP_PROXY_URL HTTPS_PROXY_URL NO_PROXY_LIST
               TRACING_PORT TRACING_RETENTION TRACING_STORAGE TEMPO_VERSION GRAFANA_VERSION GRAFANA_ANONYMOUS)
MODEL_GATEWAY_URL=""   # set by install_kagent: the gateway's OpenAI URL
render() {
    local v args=()
    for v in "${TEMPLATE_VARS[@]}"; do args+=("${v}=${!v}"); done
    # shellcheck disable=SC2016  # ${...} is the placeholder pattern, not a shell expansion
    python3 -I -c '
import re, sys
path, vals = sys.argv[1], dict(a.split("=", 1) for a in sys.argv[2:])
def fill(m):
    if m.group(1) not in vals:
        sys.exit(f"{path}: unknown placeholder ${{{m.group(1)}}}")
    return vals[m.group(1)]
sys.stdout.write(re.sub(r"\$\{([A-Z_]+)\}", fill, open(path).read()))' "$1" "${args[@]}"
}

# A model template (inferenceservice.yaml or llminferenceservice.yaml) with the engine's
# command, args, env, securityContext and health path merged into its container, then
# model.args and model.env. Without dedicated CPUs the CPU limit goes, so the pod is Burstable and may
# span NUMA nodes (the topology manager holds a Guaranteed pod to one NUMA node).
render_model() {
    python3 -I -c '
import json, shlex, sys, yaml
doc, eng = yaml.safe_load(sys.argv[1]), yaml.safe_load(sys.argv[2])
extra_args = sys.argv[3].strip()
extra_args = json.loads(extra_args) if extra_args.startswith("[") else shlex.split(extra_args)
extra_env = json.loads(sys.argv[4] or "{}")
pod = doc["spec"]["predictor"] if doc["kind"] == "InferenceService" else doc["spec"]["template"]
c = pod["containers"][0]
for k in ("command", "args"):
    if k in eng:
        c[k] = eng[k]
c["args"] = c.get("args", []) + [str(a) for a in extra_args]
env = {e["name"]: e for e in c.get("env", []) + eng.get("env", [])}
env.update({k: {"name": k, "value": str(v)} for k, v in extra_env.items()})
c["env"] = list(env.values())
c.setdefault("securityContext", {}).update(eng.get("securityContext", {}))
if "health" in eng:                  # the engine'"'"'s health path for the probes (default /health)
    for p in ("startupProbe", "readinessProbe", "livenessProbe"):
        if "httpGet" in c.get(p, {}):
            c[p]["httpGet"]["path"] = eng["health"]
if sys.argv[5] != "true":
    c["resources"]["limits"].pop("cpu", None)
print(yaml.safe_dump(doc, sort_keys=False))' \
        "$(render "$1")" "$(render "${ENGINE_FILE}")" "${MODEL_ARGS}" "${MODEL_ENV}" "${MODEL_DEDICATED_CPUS}"
}

# Idempotent Secret: secret_apply NS NAME [--type=TYPE] key=value...
secret_apply() {
    local ns="$1" name="$2"; shift 2
    local args=() kv
    for kv in "$@"; do
        if [[ "${kv}" == --type=* ]]; then args+=("${kv}"); else args+=(--from-literal="${kv}"); fi
    done
    ns_apply "${ns}"
    kubectl -n "${ns}" create secret generic "${name}" "${args[@]}" --dry-run=client -o yaml \
        | kubectl apply -f - >/dev/null
}

helm_install() {   # helm_install RELEASE CHART NAMESPACE [helm args...]
    local release="$1" chart="$2" ns="$3"; shift 3
    helm upgrade --install "${release}" "${chart}" --namespace "${ns}" --create-namespace "$@"
}

# --- Steps ---------------------------------------------------------------------
stop_docker_stack() {
    step "Stopping the Docker stack (data is kept)"
    if [[ -x "${REPO}/docker/agent-toolkit.sh" && -f "${REPO}/docker/.env" ]]; then
        "${REPO}/docker/agent-toolkit.sh" down
    else
        info "no Docker stack deployed"
    fi
}

# Docker Hub credentials for K3s's containerd, from the Docker login on this host.
registries_yaml() {
    local auth
    [[ "${DOCKERHUB_FROM_DOCKER_CONFIG}" == "true" && -f "${HOME}/.docker/config.json" ]] || return 0
    auth="$(python3 -c 'import json,os;a=json.load(open(os.path.expanduser("~/.docker/config.json"))).get("auths",{});print(a.get("https://index.docker.io/v1/",{}).get("auth",""))')"
    [[ -n "${auth}" ]] || { warn "no Docker Hub login in ~/.docker/config.json; pulls are anonymous"; return 0; }
    sudo mkdir -p /etc/rancher/k3s
    printf 'configs:\n  "docker.io":\n    auth:\n      auth: "%s"\n' "${auth}" \
        | sudo install -m 600 /dev/stdin /etc/rancher/k3s/registries.yaml
    ok "Docker Hub login configured for K3s"
}

# Kubelet settings in /etc/rancher/k3s/config.yaml (config.yaml cpu.*). With pinning, the
# static CPU manager gives Guaranteed pods with whole CPUs their own physical cores on one
# NUMA node; the lowest cores of each node stay with the OS and K3s. Sets K3S_CPU_CHANGED.
k3s_config() {
    local want have
    want="$(python3 -I - "${CPU_PINNING}" "${CPU_RESERVED_CORES_PER_NUMA}" <<'EOF'
import glob, sys
pin, n = sys.argv[1] == "true", int(sys.argv[2])
args = []
if pin:
    reserved = []
    for node in sorted(glob.glob("/sys/devices/system/node/node[0-9]*")):
        cores = []
        for c in sorted(glob.glob(node + "/cpu[0-9]*"), key=lambda x: int(x.rsplit("cpu", 1)[1])):
            sib = open(c + "/topology/thread_siblings_list").read().strip()
            if sib not in cores:
                cores.append(sib)
        reserved += cores[:n]
    args = ["cpu-manager-policy=static", "reserved-cpus=" + ",".join(reserved),
            "cpu-manager-policy-options=full-pcpus-only=true",
            "topology-manager-policy=single-numa-node", "topology-manager-scope=pod"]
print("# Generated by atk-lite.sh from config.yaml (cpu.*) - do not edit.")
print("kubelet-arg:" + ("" if args else " []"))
for a in args:
    print(f'  - "{a}"')
EOF
)"
    have="$(sudo cat /etc/rancher/k3s/config.yaml 2>/dev/null || true)"
    K3S_CPU_CHANGED=false
    if [[ "${want}" != "${have}" ]]; then
        sudo mkdir -p /etc/rancher/k3s
        sudo install -m 644 /dev/stdin /etc/rancher/k3s/config.yaml <<<"${want}"
        K3S_CPU_CHANGED=true
    fi
    if [[ "${CPU_PINNING}" == "true" ]]; then
        info "CPU pinning on; reserved for the OS and K3s: $(grep -o 'reserved-cpus=[^"]*' <<<"${want}" | cut -d= -f2)"
    fi
}

install_k3s() {
    step "K3s ${K3S_VERSION}"
    local fresh=false
    if command -v k3s >/dev/null && grep -q "${K3S_VERSION}" <<<"$(k3s --version)"; then
        ok "K3s ${K3S_VERSION} already installed"
    else
        fresh=true
    fi
    registries_yaml
    k3s_config
    if [[ "${fresh}" == "true" ]]; then
        # The installer writes HTTP(S)_PROXY / NO_PROXY into /etc/systemd/system/k3s.service.env.
        curl -sfL https://get.k3s.io | sudo env INSTALL_K3S_VERSION="${K3S_VERSION}" \
            HTTP_PROXY="${HTTP_PROXY_URL}" HTTPS_PROXY="${HTTPS_PROXY_URL}" NO_PROXY="${NO_PROXY_LIST}" \
            sh -s - server --disable=traefik --write-kubeconfig-mode=600
    elif [[ "${K3S_CPU_CHANGED}" == "true" ]]; then
        # A new CPU manager policy needs a fresh kubelet CPU state; containers keep running.
        sudo systemctl stop k3s
        sudo rm -f /var/lib/kubelet/cpu_manager_state
        sudo systemctl start k3s
    else
        sudo systemctl restart k3s   # picks up registries.yaml changes
    fi
    mkdir -p "$(dirname "${KUBECONFIG}")"
    sudo install -m 600 -o "$(id -u)" -g "$(id -g)" /etc/rancher/k3s/k3s.yaml "${KUBECONFIG}"
    local _
    for _ in $(seq 1 60); do kubectl get nodes >/dev/null 2>&1 && break; sleep 3; done
    kubectl wait --for=condition=Ready node --all --timeout=180s >/dev/null
    if [[ "${fresh}" != "true" && "${K3S_CPU_CHANGED}" == "true" ]]; then
        # Running model pods get their dedicated cores only when they start again. Wait for
        # the KServe pod webhook first, or the ReplicaSet cannot recreate them.
        for _ in $(seq 1 60); do
            [[ -n "$(kubectl -n kserve get endpointslices -l kubernetes.io/service-name=kserve-webhook-server-service \
                -o jsonpath='{.items[*].endpoints[?(@.conditions.ready==true)].addresses[0]}' 2>/dev/null)" ]] && break
            sleep 5
        done
        kubectl -n models delete pod -l app.kubernetes.io/part-of=llminferenceservice --ignore-not-found >/dev/null 2>&1 || true
        kubectl -n models delete pod -l serving.kserve.io/inferenceservice --ignore-not-found >/dev/null 2>&1 || true
        info "CPU policy changed: model pods restarted to get their dedicated cores"
    fi
    ok "K3s ready (kubeconfig: ${KUBECONFIG})"
}

install_helm() {
    step "Helm ${HELM_VERSION}"
    if ! grep -q "^${HELM_VERSION}+" <<<"$(helm version --short 2>/dev/null)"; then
        curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-4 \
            | sudo env HTTPS_PROXY="${HTTPS_PROXY_URL}" DESIRED_VERSION="${HELM_VERSION}" bash
    fi
    ok "helm $(helm version --short)"
}

install_cert_manager() {
    step "cert-manager ${CERT_MANAGER_VERSION}"
    helm_install cert-manager oci://quay.io/jetstack/charts/cert-manager cert-manager \
        --version "${CERT_MANAGER_VERSION}" --set crds.enabled=true --wait --timeout 10m
    ok "cert-manager ready"
}

install_kserve() {
    step "KServe ${KSERVE_VERSION} (Standard mode: plain Deployments, no Knative/Istio)"
    helm_install kserve-crd oci://ghcr.io/kserve/charts/kserve-crd kserve \
        --version "${KSERVE_VERSION}" --wait
    helm_install kserve-resources oci://ghcr.io/kserve/charts/kserve-resources kserve \
        --version "${KSERVE_VERSION}" \
        --set kserve.version="${KSERVE_VERSION}" \
        --set kserve.controller.deploymentMode=Standard \
        --set kserve.controller.gateway.disableIngressCreation=true \
        --set kserve.controller.gateway.disableIstioVirtualHost=true \
        --wait --timeout 10m
    if [[ "${MODEL_KIND}" == "llminferenceservice" ]]; then
        # Shared objects (configmap, ClusterStorageContainer, issuer) come from kserve-resources.
        helm_install kserve-llmisvc-crd oci://ghcr.io/kserve/charts/kserve-llmisvc-crd kserve \
            --version "${KSERVE_VERSION}" --wait
        helm_install kserve-llmisvc-resources oci://ghcr.io/kserve/charts/kserve-llmisvc-resources kserve \
            --version "${KSERVE_VERSION}" --set kserve.version="${KSERVE_VERSION}" \
            --set kserve.createSharedResources=false --wait --timeout 10m
        # The presets (kserve-config-llm-*) that every LLMInferenceService is merged over.
        helm_install kserve-runtime-configs oci://ghcr.io/kserve/charts/kserve-runtime-configs kserve \
            --version "${KSERVE_VERSION}" --set kserve.version="${KSERVE_VERSION}" \
            --set kserve.llmisvcConfigs.enabled=true --wait \
            --force-conflicts   # the controller rewrites CPU quantities in the presets
        ok "KServe ready (with the LLMInferenceService controller)"
    else
        ok "KServe ready"
    fi
}

install_postgres() {
    step "PostgreSQL 16 via CloudNativePG (shared by LiteLLM, kagent and Substrate)"
    helm repo add cnpg https://cloudnative-pg.io/charts --force-update >/dev/null
    helm_install cnpg cnpg/cloudnative-pg cnpg-system \
        --version "${CNPG_OPERATOR_CHART_VERSION}" --wait --timeout 10m
    secret_apply postgres postgres-superuser --type=kubernetes.io/basic-auth \
        username=postgres "password=$(secret_get POSTGRES_ADMIN_PASSWORD)"
    secret_apply postgres litellm-db --type=kubernetes.io/basic-auth \
        username=litellm "password=$(secret_get LITELLM_DB_PASSWORD)"
    helm_install postgres cnpg/cluster postgres \
        --version "${CNPG_CLUSTER_CHART_VERSION}" -f "${DIR}/values/cnpg-cluster.yaml"
    local _
    for _ in $(seq 1 60); do kubectl -n postgres get cluster postgres >/dev/null 2>&1 && break; sleep 5; done
    kubectl -n postgres wait cluster/postgres --for=condition=Ready --timeout=10m >/dev/null
    for db in litellm kagent; do
        kubectl -n postgres wait "database/postgres-${db}" --for=jsonpath='{.status.applied}'=true \
            --timeout=5m >/dev/null
    done
    ok "PostgreSQL ready (postgres-rw.postgres.svc.cluster.local:5432)"
}

# kagent and Substrate share the "kagent" database, each with its own schema and
# login users, created by each project's own setup.sql (password logins).
kagent_database() {
    local sql
    sql="$(mktemp -d)"
    curl -fsSL -o "${sql}/kagent.sql" \
        "https://raw.githubusercontent.com/kagent-dev/kagent/v${KAGENT_VERSION}/go/core/pkg/postgressetup/setup.sql"
    curl -fsSL -o "${sql}/substrate.sql" \
        "https://raw.githubusercontent.com/kagent-dev/substrate/v${SUBSTRATE_VERSION}/pkg/postgressetup/setup.sql"
    # \getenv reads the passwords from the environment, so they are not on the psql command line.
    kubectl -n postgres exec -i postgres-1 -c postgres -- env PGOPTIONS="-c client_min_messages=warning" \
        "KAGENT_OWNER_PASSWORD=$(secret_get KAGENT_OWNER_PASSWORD)" \
        "KAGENT_READWRITE_PASSWORD=$(secret_get KAGENT_READWRITE_PASSWORD)" \
        psql -d kagent --no-psqlrc --set=ON_ERROR_STOP=1 --single-transaction \
        --set=kagent_schema=kagent \
        --set=kagent_owner_role=kagent_owner --set=kagent_owner_user=kagent_owner_user \
        --set=kagent_readwrite_role=kagent_readwrite --set=kagent_readwrite_user=kagent_readwrite_user \
        --command='\getenv kagent_owner_password KAGENT_OWNER_PASSWORD' \
        --command='\getenv kagent_readwrite_password KAGENT_READWRITE_PASSWORD' \
        --file=/dev/stdin < "${sql}/kagent.sql" >/dev/null
    kubectl -n postgres exec -i postgres-1 -c postgres -- env PGOPTIONS="-c client_min_messages=warning" \
        "SUBSTRATE_OWNER_PASSWORD=$(secret_get SUBSTRATE_OWNER_PASSWORD)" \
        "SUBSTRATE_READWRITE_PASSWORD=$(secret_get SUBSTRATE_READWRITE_PASSWORD)" \
        psql -d kagent --no-psqlrc --set=ON_ERROR_STOP=1 --single-transaction \
        --set=substrate_schema=substrate \
        --set=substrate_owner_role=substrate_owner --set=substrate_owner_user=substrate_owner_user \
        --set=substrate_readwrite_role=substrate_readwrite --set=substrate_readwrite_user=substrate_readwrite_user \
        --command='\getenv substrate_owner_password SUBSTRATE_OWNER_PASSWORD' \
        --command='\getenv substrate_readwrite_password SUBSTRATE_READWRITE_PASSWORD' \
        --file=/dev/stdin < "${sql}/substrate.sql" >/dev/null
    rm -rf "${sql}"
    # CloudNativePG gives CONNECT only to a database's owner; the login users do not inherit roles.
    kubectl -n postgres exec postgres-1 -c postgres -- psql -q -d kagent -c \
        "GRANT CONNECT ON DATABASE kagent TO kagent_owner_user, kagent_readwrite_user, substrate_owner_user, substrate_readwrite_user"

    local db="postgres-rw.postgres.svc.cluster.local:5432/kagent?sslmode=disable"
    secret_apply kagent kagent-postgres-owner \
        "ownerConnectionString=postgresql://kagent_owner_user:$(secret_get KAGENT_OWNER_PASSWORD)@${db}"
    secret_apply kagent kagent-postgres-readwrite \
        "readWriteConnectionString=postgresql://kagent_readwrite_user:$(secret_get KAGENT_READWRITE_PASSWORD)@${db}"
    secret_apply ate-system substrate-postgres-owner \
        "ownerConnectionString=postgresql://substrate_owner_user:$(secret_get SUBSTRATE_OWNER_PASSWORD)@${db}"
    secret_apply ate-system substrate-postgres-readwrite \
        "readWriteConnectionString=postgresql://substrate_readwrite_user:$(secret_get SUBSTRATE_READWRITE_PASSWORD)@${db}"
    ok "kagent and Substrate schemas, roles and connection Secrets ready"
}

model_url() {
    if [[ "${MODEL_KIND}" == "llminferenceservice" ]]; then
        echo "http://${MODEL_NAME}-kserve-workload-svc.models.svc.cluster.local:8000/v1"
    else
        echo "http://${MODEL_NAME}-predictor.models.svc.cluster.local/v1"
    fi
}
model_resource() { if [[ "${MODEL_KIND}" == "llminferenceservice" ]]; then echo llminferenceservice; else echo isvc; fi; }

install_litellm() {
    step "LiteLLM ${LITELLM_VERSION} (Rust gateway: ${LITELLM_RUST_FIRST})"
    secret_apply litellm litellm-db username=litellm "password=$(secret_get LITELLM_DB_PASSWORD)"
    secret_apply litellm litellm-master-key "master-key=$(secret_get LITELLM_MASTER_KEY)"
    # Encrypts credentials LiteLLM stores in its database: never change it afterwards.
    secret_apply litellm litellm-env "LITELLM_SALT_KEY=$(secret_get LITELLM_SALT_KEY)"
    # No models in the config: the model is registered through LiteLLM's API and kept in its
    # database (litellm_route), so deploying or removing one needs no Helm upgrade.
    cat > "${DIR}/values/litellm-models.yaml" <<EOF
# Generated by atk-lite.sh from config.yaml — do not edit.
gateway:
  extraEnv:
    - { name: LITELLM_RUST_FIRST, value: "${LITELLM_RUST_FIRST}" }
    - { name: HTTP_PROXY,  value: "${HTTP_PROXY_URL}" }
    - { name: HTTPS_PROXY, value: "${HTTPS_PROXY_URL}" }
    - { name: NO_PROXY,    value: "${NO_PROXY_LIST}" }
  config:
    proxy_config:
      model_list: []
      general_settings:
        master_key: os.environ/LITELLM_MASTER_KEY
        store_model_in_db: true       # /model/new and /model/delete
EOF
    helm_install litellm oci://ghcr.io/berriai/litellm/chart/litellm litellm \
        --version "${LITELLM_VERSION}" --set image.tag="v${LITELLM_VERSION}" \
        -f "${DIR}/values/litellm.yaml" -f "${DIR}/values/litellm-models.yaml" \
        --wait --timeout 15m
    ok "LiteLLM ready (http://localhost:4000, dashboard /ui: admin + LITELLM_MASTER_KEY in k3s/.secrets)"
}

# Run python inside the LiteLLM pod against its own API with the master key.
litellm_py() {
    kubectl -n litellm exec -i deploy/litellm -- env "KEY=$(secret_get LITELLM_MASTER_KEY)" python3 - "$@"
}
LITELLM_CLIENT='
import json, os, sys, urllib.request
def call(path, body=None, timeout=60):
    req = urllib.request.Request("http://127.0.0.1:4000" + path, method="POST" if body is not None else "GET",
        data=None if body is None else json.dumps(body).encode(),
        headers={"Authorization": "Bearer " + os.environ["KEY"], "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)
'

# A LiteLLM virtual key per client, kept in .secrets: litellm_key ALIAS
# The key is registered again (same value) when LiteLLM's database no longer has it,
# e.g. after an uninstall, which deletes the database but keeps .secrets.
litellm_key() {
    local env_key="LITELLM_KEY_${1^^}" key
    key="$(secret_get "${env_key}")"
    key="$(litellm_py "$1" "${key}" <<PY
${LITELLM_CLIENT}
alias, key = sys.argv[1], sys.argv[2]
if key:
    try:
        call("/key/info?key=" + key)
        print(key)
        sys.exit(0)
    except urllib.error.HTTPError:
        pass
try:
    call("/key/delete", {"key_aliases": [alias]})
except Exception:
    pass
body = {"key_alias": alias}
if key:
    body["key"] = key
print(call("/key/generate", body)["key"])
PY
)"
    [[ "${key}" == sk-* ]] || die "could not create the LiteLLM key ${1}"
    secret_set "${env_key}" "${key}"
    echo "${key}"
}

# The model's LiteLLM route, through LiteLLM's API (stored in its database): the model name
# and its Hugging Face id as an alias, both to the model's URL. Our entries carry ids
# atk-lite-*; others (made in the LiteLLM UI) are left alone.
#   litellm_route add      route MODEL_NAME (and remove our routes for other models)
#   litellm_route remove   remove our routes
#   litellm_route list     print our routes
litellm_route() {
    litellm_py "$1" "${MODEL_NAME}" "${MODEL_ID}" "$(model_url)" <<PY
${LITELLM_CLIENT}
import time
action, name, alias, base = sys.argv[1:5]
want = {} if action != "add" else {
    "atk-lite-" + name: name,
    "atk-lite-alias-" + name: alias,
}
have = {m["model_info"]["id"]: m for m in call("/model/info")["data"]
        if str((m.get("model_info") or {}).get("id", "")).startswith("atk-lite-")}
if action == "list":
    for i, m in sorted(have.items()):
        print(f'{m["model_name"]} -> {m["litellm_params"].get("api_base")}')
    sys.exit(0)
for i, m in have.items():
    if want.get(i) != m["model_name"] or m["litellm_params"].get("api_base") != base:
        call("/model/delete", {"id": i})
        print(f'removed route {m["model_name"]}')
for i, n in want.items():
    if i in have and have[i]["model_name"] == n and have[i]["litellm_params"].get("api_base") == base:
        continue
    call("/model/new", {"model_name": n, "model_info": {"id": i},
                        "litellm_params": {"model": "hosted_vllm/" + name, "api_base": base}})
    print(f"added route {n} -> {base}")
if action == "add":   # the router picks up database models after a moment
    start = time.time()
    while name not in [m["id"] for m in call("/v1/models")["data"]]:
        if time.time() - start > 120:
            sys.exit(f"LiteLLM does not list {name} after 120 s")
        time.sleep(2)
    print(f"LiteLLM routes {name} ({time.time() - start:.0f} s)")
PY
}

# The in-cluster OpenAI base URL of the active gateway (kagent and clients use it).
gateway_url() {
    case "${GATEWAY}" in
        litellm)      echo "http://litellm.litellm.svc.cluster.local:4000/v1" ;;
        agentgateway) echo "http://ai-gateway.ai-gateway.svc.cluster.local:4000/v1" ;;
    esac
}

install_agentgateway() {
    step "agentgateway ${AGENTGATEWAY_VERSION}"
    if ! kubectl get crd gateways.gateway.networking.k8s.io >/dev/null 2>&1; then
        kubectl apply --server-side -f \
            "https://github.com/kubernetes-sigs/gateway-api/releases/download/${GATEWAY_API_VERSION}/standard-install.yaml" >/dev/null
    fi
    helm_install agentgateway-crds oci://cr.agentgateway.dev/charts/agentgateway-crds agentgateway-system \
        --version "v${AGENTGATEWAY_VERSION}" --wait --timeout 5m
    local inference=false
    [[ "${MODEL_KIND}" == "llminferenceservice" ]] && inference=true   # routes to InferencePools
    helm_install agentgateway oci://cr.agentgateway.dev/charts/agentgateway agentgateway-system \
        --version "v${AGENTGATEWAY_VERSION}" --set inferenceExtension.enabled="${inference}" \
        --wait --timeout 5m
    ns_apply ai-gateway
    # API keys, one per client: the Bearer token is checked against this Secret.
    secret_apply ai-gateway ai-gateway-api-keys \
        "admin=$(secret_get AGENTGATEWAY_ADMIN_KEY)" "kagent=$(secret_get AGENTGATEWAY_KAGENT_KEY)"
    # The Gateway's data-plane Service (ai-gateway:4000) is a LoadBalancer: K3s ServiceLB
    # serves it on host port 4000. The policy copies "model" from the JSON body into a
    # header before routing, so each model's HTTPRoute can match on it.
    kubectl apply -f - >/dev/null <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata:
  name: agentgateway
spec:
  controllerName: agentgateway.dev/agentgateway
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: ai-gateway
  namespace: ai-gateway
spec:
  gatewayClassName: agentgateway
  listeners:
    - name: http
      protocol: HTTP
      port: 4000
      allowedRoutes:
        namespaces: { from: All }
---
apiVersion: agentgateway.dev/v1alpha1
kind: AgentgatewayPolicy
metadata:
  name: extract-model-header
  namespace: ai-gateway
spec:
  targetRefs:
    - { group: gateway.networking.k8s.io, kind: Gateway, name: ai-gateway }
  traffic:
    phase: PreRouting
    transformation:
      request:
        set:
          - name: X-Gateway-Base-Model-Name
            value: 'string(json(request.body).model)'
---
apiVersion: agentgateway.dev/v1alpha1
kind: AgentgatewayPolicy
metadata:
  name: api-key-auth
  namespace: ai-gateway
spec:
  targetRefs:
    - { group: gateway.networking.k8s.io, kind: Gateway, name: ai-gateway }
  traffic:
    phase: PreRouting               # check the key before routing: no key, no 404 for unknown models
    apiKeyAuthentication:
      mode: Strict
      secretRef: { name: ai-gateway-api-keys }
EOF
    kubectl -n ai-gateway wait gateway/ai-gateway --for=condition=Programmed --timeout=5m >/dev/null
    ok "agentgateway ready (http://localhost:4000/v1, key: AGENTGATEWAY_ADMIN_KEY in k3s/.secrets)"
}

# Install the selected gateway and remove the other one.
install_gateway() {
    case "${GATEWAY}" in
        litellm)
            if helm -n agentgateway-system status agentgateway >/dev/null 2>&1; then
                step "Removing agentgateway (GATEWAY=litellm)"
                kubectl delete namespace ai-gateway --ignore-not-found --wait=true >/dev/null
                kubectl -n models delete httproute "${MODEL_NAME}" --ignore-not-found >/dev/null 2>&1 || true
                helm -n agentgateway-system uninstall agentgateway agentgateway-crds >/dev/null
            fi
            install_litellm ;;
        agentgateway)
            if helm -n litellm status litellm >/dev/null 2>&1; then
                step "Removing LiteLLM (GATEWAY=agentgateway; its database is kept)"
                helm -n litellm uninstall litellm >/dev/null
            fi
            install_agentgateway ;;
        *) die "GATEWAY must be litellm or agentgateway (config.yaml)" ;;
    esac
}

# Download the weights into the PVC once (manifests/model/weights.yaml); skipped when
# that model's download Job has already succeeded.
model_weights() {
    local job="${MODEL_NAME}-download"
    if [[ "$(kubectl -n models get job "${job}" -o jsonpath='{.status.succeeded}' 2>/dev/null)" == "1" ]]; then
        ok "weights of ${MODEL_ID} already downloaded (pvc ${MODEL_NAME}-weights)"
        return
    fi
    kubectl -n models delete job "${job}" --ignore-not-found >/dev/null   # failed earlier: start again
    render "${DIR}/manifests/model/weights.yaml" | kubectl apply -f - >/dev/null
    info "downloading ${MODEL_ID} into pvc ${MODEL_NAME}-weights (${MODEL_STORAGE})..."
    kubectl -n models wait "job/${job}" --for=condition=Complete --timeout=60m >/dev/null \
        || die "download failed: kubectl -n models logs job/${job}"
    ok "weights of ${MODEL_ID} downloaded"
}

# Deploy the model from manifests/model/: an InferenceService or an LLMInferenceService.
# With agentgateway the model also gets an HTTPRoute (for an LLMInferenceService: through
# KServe's EPP scheduler and InferencePool).
install_model() {
    local t="${DIR}/manifests/model" other old
    step "Model ${MODEL_NAME} (${MODEL_ENGINE}, ${MODEL_KIND}, ${MODEL_CPU} CPU, ${MODEL_MEMORY})"
    ns_apply models
    if [[ "${MODEL_KIND}" == "llminferenceservice" ]]; then other=isvc; else other=llminferenceservice; fi
    kubectl -n models delete "${other}" "${MODEL_NAME}" --ignore-not-found >/dev/null 2>&1 || true
    # One model per stack: a model of another name (another id or engine) gives way. Its
    # weights PVC stays, so switching back does not download again.
    for old in $(kubectl -n models get isvc,llminferenceservice -o name 2>/dev/null); do
        [[ "${old##*/}" == "${MODEL_NAME}" ]] && continue
        info "removing ${old##*/}, replaced by ${MODEL_NAME}"
        kubectl -n models delete "${old}" --wait=false >/dev/null
        kubectl -n models delete httproute "${old##*/}" --ignore-not-found >/dev/null 2>&1 || true
    done
    if [[ "${GATEWAY}" != "agentgateway" ]]; then
        kubectl -n models delete httproute "${MODEL_NAME}" --ignore-not-found >/dev/null 2>&1 || true
    fi
    model_weights
    if [[ "${MODEL_KIND}" == "inferenceservice" ]]; then
        render_model "${t}/inferenceservice.yaml" | kubectl apply -f - >/dev/null
        [[ "${GATEWAY}" == "agentgateway" ]] && render "${t}/inferenceservice-route.yaml" | kubectl apply -f - >/dev/null
    elif [[ "${GATEWAY}" == "agentgateway" ]]; then
        # The base template plus the scheduler; the route must exist before the service.
        render "${t}/llminferenceservice-epp.yaml" | python3 -I -c '
import sys, yaml
docs = [d for d in yaml.safe_load_all(sys.stdin) if d]
print(yaml.safe_dump(docs[1]))' | kubectl apply -f - >/dev/null
        { render_model "${t}/llminferenceservice.yaml"; echo "---"; render "${t}/llminferenceservice-epp.yaml"; } | python3 -I -c '
import sys, yaml
base, extra = [d for d in yaml.safe_load_all(sys.stdin) if d][:2]
def merge(a, b):
    for k, v in b.items():
        a[k] = merge(a[k], v) if isinstance(v, dict) and isinstance(a.get(k), dict) else v
    return a
print(yaml.safe_dump(merge(base, extra)))' | kubectl apply -f - >/dev/null
    else
        render_model "${t}/llminferenceservice.yaml" | kubectl apply -f - >/dev/null
    fi
    info "loading ${MODEL_ID}..."
    kubectl -n models wait "$(model_resource)/${MODEL_NAME}" --for=condition=Ready --timeout=45m >/dev/null
    # LiteLLM's route through its API; agentgateway's HTTPRoute was applied above.
    if [[ "${GATEWAY}" == "litellm" ]]; then litellm_route add; fi
    ok "${MODEL_NAME} ready ($(model_url), via ${GATEWAY})"
}

# Grafana Tempo and Grafana for kagent traces (manifests/tracing/tempo-grafana.yaml); with
# tracing.enabled false both are removed, traces included.
TRACING_OTLP_URL="http://tempo.tracing.svc.cluster.local:4318"
host_ip() { hostname -I | awk '{print $1}'; }
grafana_api() {   # grafana_api PATH -> GET as admin through the host port
    curl -sf --noproxy '*' --max-time 10 -u "admin:$(secret_get GRAFANA_ADMIN_PASSWORD)" "http://127.0.0.1:${TRACING_PORT}$1"
}
# Spans are batched, so a trace can take a few seconds to appear. Asks Tempo through
# Grafana's data source, so it also checks Grafana -> Tempo: tempo_has_service NAME
tempo_has_service() {
    local i
    for i in $(seq 12); do
        grafana_api "/api/datasources/proxy/uid/tempo/api/search?tags=service.name%3D$1&limit=1" \
            | python3 -c 'import json, sys; sys.exit(not json.load(sys.stdin).get("traces"))' && return 0
        sleep 5
    done
    return 1
}
install_tracing() {
    if [[ "${TRACING}" != "true" ]]; then
        if kubectl get namespace tracing >/dev/null 2>&1; then
            kubectl delete namespace tracing --wait=false >/dev/null
            info "tracing off: Tempo and Grafana removed (namespace tracing)"
        fi
        return
    fi
    step "Grafana Tempo ${TEMPO_VERSION} and Grafana ${GRAFANA_VERSION} (kagent traces)"
    secret_apply tracing grafana-admin "password=$(secret_get GRAFANA_ADMIN_PASSWORD)"
    render "${DIR}/manifests/tracing/tempo-grafana.yaml" | kubectl apply -f - >/dev/null
    kubectl -n tracing rollout status deploy/tempo --timeout=5m >/dev/null
    kubectl -n tracing rollout status deploy/grafana --timeout=5m >/dev/null
    ok "Tempo and Grafana ready (Grafana: http://$(host_ip):${TRACING_PORT}, OTLP: ${TRACING_OTLP_URL})"
}

install_kagent_cli() {
    local bin="${HOME}/.local/bin/kagent" url
    if [[ -x "${bin}" ]] && grep -q "${KAGENT_VERSION}" <<<"$("${bin}" version 2>/dev/null)"; then return; fi
    url="https://github.com/kagent-dev/kagent/releases/download/v${KAGENT_VERSION}/kagent-linux-amd64"
    mkdir -p "$(dirname "${bin}")"
    curl -fsSL -o "${bin}.tmp" "${url}"
    echo "$(curl -fsSL "${url}.sha256" | awk '{print $1}')  ${bin}.tmp" | sha256sum -c --quiet
    chmod 755 "${bin}.tmp" && mv "${bin}.tmp" "${bin}"
    ok "kagent CLI ${KAGENT_VERSION} (${bin})"
}

install_kagent() {
    step "kagent ${KAGENT_VERSION} (with Substrate ${SUBSTRATE_VERSION})"
    install_kagent_cli
    kagent_database
    # The installer config and the generated values go to a temporary directory; only
    # values/kagent.yaml and values/substrate.yaml live in the repo.
    local gen
    gen="$(mktemp -d)"
    # Atelet pulls agent images itself, so it needs the proxy too.
    cat > "${gen}/atelet.yaml" <<EOF
atelet:
  extraEnv:
    - { name: HTTP_PROXY,  value: "${HTTP_PROXY_URL}" }
    - { name: HTTPS_PROXY, value: "${HTTPS_PROXY_URL}" }
    - { name: NO_PROXY,    value: "${NO_PROXY_LIST}" }
EOF
    # The chart's default-model-config (for agents made in the UI). Full DNS name: the
    # sandboxes' egress policy only allows names, not IPs.
    cat > "${gen}/model.yaml" <<EOF
providers:
  openAI:
    model: "${MODEL_NAME}"
    config:
      baseUrl: "$(gateway_url)"
EOF
    # Traces of the controller and of every agent (model calls, tool calls, sub-agents)
    # to Tempo over OTLP/HTTP; empty telemetry blocks turn them off again. kagent posts to
    # the endpoint as given, so it includes the path /v1/traces.
    if [[ "${TRACING}" == "true" ]]; then
        cat > "${gen}/telemetry.yaml" <<EOF
config:
  telemetry:
    traces: { endpoint: "${TRACING_OTLP_URL}/v1/traces", protocol: http/protobuf }
  runtimeDefaults:
    telemetry:
      traces: { endpoint: "${TRACING_OTLP_URL}/v1/traces", protocol: http/protobuf }
      captureContent: ${TRACING_CAPTURE_CONTENT}
EOF
    else
        printf 'config:\n  telemetry: {}\n  runtimeDefaults:\n    telemetry: {}\n' > "${gen}/telemetry.yaml"
    fi
    cat > "${gen}/installer.yaml" <<EOF
connection:
  namespace: kagent
install:
  defaultModelProvider: OpenAI
  kagent:
    repository: oci://ghcr.io/kagent-dev/kagent/helm/
    version: "${KAGENT_VERSION}"
    valuesFiles: ["${DIR}/values/kagent.yaml", "${gen}/model.yaml", "${gen}/telemetry.yaml"]
  substrate:
    repository: oci://ghcr.io/kagent-dev/substrate/helm/
    version: "${SUBSTRATE_VERSION}"
    valuesFiles: ["${DIR}/values/substrate.yaml"]
  atelet:
    valuesFiles: ["${DIR}/values/substrate.yaml", "${gen}/atelet.yaml"]
EOF
    local key
    key="$(kagent_key)"
    # --profile minimal: none of the ten sample agents (each would be its own sandbox).
    OPENAI_API_KEY="${key}" kagent \
        --config "${gen}/installer.yaml" install --skip-database-setup --profile minimal
    rm -rf "${gen}"
    kagent_modelconfig "${key}"
    ok "kagent ready (UI: http://localhost:8080, ModelConfig ${MODEL_NAME})"
}

# kagent's own key on either gateway (the installer reads it as OPENAI_API_KEY).
kagent_key() {
    if [[ "${GATEWAY}" == "litellm" ]]; then litellm_key kagent; else secret_get AGENTGATEWAY_KAGENT_KEY; fi
}

# Our ModelConfig for the model (manifests/kagent/modelconfig.yaml), its key and the test
# agent; one of an earlier model gives way. The chart's default-model-config stays as the
# fallback for agents made in the UI: kagent_modelconfig KEY
kagent_modelconfig() {
    MODEL_GATEWAY_URL="$(gateway_url)"
    secret_apply kagent kagent-gateway-key "OPENAI_API_KEY=$1"
    render "${DIR}/manifests/kagent/modelconfig.yaml" | kubectl apply -f - >/dev/null
    kubectl -n kagent delete modelconfig -l app.kubernetes.io/managed-by=atk-lite \
        --field-selector "metadata.name!=${MODEL_NAME}" >/dev/null 2>&1 || true
    render "${DIR}/manifests/kagent/test-agent.yaml" | kubectl apply -f - >/dev/null
}

summary() {
    echo
    echo "  kagent UI       : http://localhost:8080"
    if [[ "${GATEWAY}" == "litellm" ]]; then
        echo "  LiteLLM         : http://localhost:4000/v1   (dashboard /ui: admin + LITELLM_MASTER_KEY in k3s/.secrets)"
    else
        echo "  agentgateway    : http://localhost:4000/v1   (key: AGENTGATEWAY_ADMIN_KEY in k3s/.secrets)"
    fi
    echo "  Model           : ${MODEL_NAME} → $(model_url)"
    if [[ "${TRACING}" == "true" ]]; then
        echo "  Grafana (traces): http://$(host_ip):${TRACING_PORT}   ($([[ "${TRACING_LOGIN}" == true ]] && echo "login: " || echo "no login; admin at /login: ")admin + GRAFANA_ADMIN_PASSWORD in k3s/.secrets)"
    fi
    echo "  kubectl         : export KUBECONFIG=${KUBECONFIG}"
    echo "  Check           : ./k3s/atk-lite.sh validate"
}

# --- Commands --------------------------------------------------------------------
cmd_install() {
    echo "This installs K3s ${K3S_VERSION}, cert-manager ${CERT_MANAGER_VERSION}, KServe ${KSERVE_VERSION},"
    echo "CloudNativePG (PostgreSQL 16), the gateway ${GATEWAY},"
    echo "the model ${MODEL_NAME}, $([[ "${TRACING}" == true ]] && echo "Tempo ${TEMPO_VERSION}, Grafana ${GRAFANA_VERSION} and ")kagent ${KAGENT_VERSION}, using sudo for K3s."
    echo "It first stops the Docker stack (docker/agent-toolkit.sh down; its data is kept)."
    confirm "Continue?"
    ensure_secrets
    stop_docker_stack
    install_k3s
    install_helm
    install_cert_manager
    install_kserve
    install_postgres
    install_gateway
    if [[ "${DEPLOY_MODEL}" == "true" ]]; then install_model; else info "skipping the model (DEPLOY_MODEL=false)"; fi
    install_tracing
    install_kagent
    summary
}

# validate and status check what is deployed, which may differ from config.yaml
# (e.g. after GATEWAY=agentgateway ./k3s/atk-lite.sh install).
use_deployed_gateway() {
    local g=""
    if helm -n litellm status litellm >/dev/null 2>&1; then g=litellm
    elif helm -n agentgateway-system status agentgateway >/dev/null 2>&1; then g=agentgateway; fi
    if [[ -n "${g}" && "${g}" != "${GATEWAY}" ]]; then
        warn "config.yaml says gateway ${GATEWAY}, the cluster runs ${g}; using ${g}"
        GATEWAY="${g}"
    fi
}
use_deployed() {
    use_deployed_gateway
    DEPLOY_MODEL=false
    if kubectl -n models get isvc "${MODEL_NAME}" >/dev/null 2>&1; then DEPLOY_MODEL=true; MODEL_KIND=inferenceservice
    elif kubectl -n models get llminferenceservice "${MODEL_NAME}" >/dev/null 2>&1; then DEPLOY_MODEL=true; MODEL_KIND=llminferenceservice; fi
    info "gateway: ${GATEWAY}, model: ${MODEL_NAME} (${MODEL_KIND}), deployed: ${DEPLOY_MODEL}"
}

cmd_status() {
    use_deployed
    kubectl get nodes -o wide
    echo; kubectl get isvc,llminferenceservice -A 2>/dev/null || kubectl get isvc -A
    echo; kubectl get agents -A 2>/dev/null || true
    echo; kubectl get pods -A
}

# One chat completion through the active gateway's host port.
admin_key() {
    if [[ "${GATEWAY}" == "litellm" ]]; then secret_get LITELLM_MASTER_KEY; else secret_get AGENTGATEWAY_ADMIN_KEY; fi
}
gateway_chat() {   # gateway_chat [KEY]
    curl -sf --noproxy '*' --max-time 300 http://127.0.0.1:4000/v1/chat/completions \
        -H "Authorization: Bearer ${1-$(admin_key)}" \
        -H 'Content-Type: application/json' \
        -d "{\"model\": \"${MODEL_NAME}\", \"max_tokens\": 16, \"messages\": [{\"role\": \"user\", \"content\": \"Reply with the single word: ready\"}]}" \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)["choices"][0]["message"]["content"])'
}
gateway_code() {   # gateway_code [KEY] -> HTTP status of a chat request (no KEY: no Authorization header)
    local auth=()
    [[ -n "${1:-}" ]] && auth=(-H "Authorization: Bearer $1")
    curl -s --noproxy '*' --max-time 30 -o /dev/null -w '%{http_code}' "${auth[@]}" \
        -H 'Content-Type: application/json' -d "{\"model\": \"${MODEL_NAME}\", \"messages\": []}" \
        http://127.0.0.1:4000/v1/chat/completions
}

# The model container's exclusive CPUs from the kubelet's CPU manager state (empty: none).
model_cpus() {
    local uid
    uid="$(kubectl -n models get pod -l "app.kubernetes.io/name=${MODEL_NAME}" -o jsonpath='{.items[0].metadata.uid}' 2>/dev/null)"
    [[ -n "${uid}" ]] || uid="$(kubectl -n models get pod -l "serving.kserve.io/inferenceservice=${MODEL_NAME}" \
        -o jsonpath='{.items[0].metadata.uid}' 2>/dev/null)"
    [[ -n "${uid}" ]] || return 0
    sudo cat /var/lib/kubelet/cpu_manager_state 2>/dev/null | python3 -c '
import json, sys
e = json.load(sys.stdin).get("entries", {}).get(sys.argv[1], {})
print(" ".join(e.values()))' "${uid}"
}

cmd_validate() {
    local failed=0 sid answer
    check() { if "$@" >/dev/null 2>&1; then ok "${CHECK}"; else warn "FAIL: ${CHECK}"; failed=$(( failed + 1 )); fi; }
    use_deployed
    CHECK="node ready"; check kubectl wait --for=condition=Ready node --all --timeout=10s
    CHECK="postgres ready"; check kubectl -n postgres wait cluster/postgres --for=condition=Ready --timeout=10s
    CHECK="${GATEWAY} returns 401 without a key"; check test "$(gateway_code)" = 401
    CHECK="${GATEWAY} returns 401 for a wrong key"; check test "$(gateway_code sk-wrong)" = 401
    CHECK="kagent points at ${GATEWAY} ($(gateway_url))"
    check test "$(kubectl -n kagent get modelconfig default-model-config -o jsonpath='{.spec.openAI.baseUrl}')" = "$(gateway_url)"
    CHECK="ModelConfig ${MODEL_NAME} points at ${GATEWAY} ($(gateway_url))"
    check test "$(kubectl -n kagent get modelconfig "${MODEL_NAME}" -o jsonpath='{.spec.openAI.baseUrl}')" = "$(gateway_url)"
    CHECK="${GATEWAY} accepts kagent's key"
    check test "$(gateway_code "$(kubectl -n kagent get secret kagent-gateway-key -o jsonpath='{.data.OPENAI_API_KEY}' | base64 -d)")" != 401
    if [[ "${DEPLOY_MODEL}" == "true" ]]; then
        CHECK="model ${MODEL_NAME} ready"; check kubectl -n models wait "$(model_resource)/${MODEL_NAME}" --for=condition=Ready --timeout=10s
        if [[ "${CPU_PINNING}" == "true" && "${MODEL_DEDICATED_CPUS}" == "true" ]]; then
            CHECK="model ${MODEL_NAME} has dedicated CPUs ($(model_cpus))"; check test -n "$(model_cpus)"
        fi
        CHECK="chat completion through ${GATEWAY} on localhost:4000 (${MODEL_NAME})"
        check gateway_chat
    else
        info "no model deployed (DEPLOY_MODEL=false): skipping the chat and agent prompt checks"
    fi
    CHECK="kagent agent 'assistant' ready"; check kubectl -n kagent wait agent/assistant --for=condition=Ready --timeout=10m
    [[ "${DEPLOY_MODEL}" == "true" ]] || { (( failed == 0 )) || die "${failed} check(s) failed"; ok "All checks passed"; return; }
    CHECK="kagent session for 'assistant'"
    sid="$(kagent agent session create --agent assistant -o json 2>/dev/null \
        | python3 -c 'import json,sys;d=json.load(sys.stdin);print(d.get("session",d)["id"])' 2>/dev/null || true)"
    check test -n "${sid}"
    if [[ -n "${sid}" ]]; then
        CHECK="prompt to the kagent agent 'assistant' (through its sandbox and ${GATEWAY})"
        answer="$(kagent agent invoke --session "${sid}" --task "In one sentence: what is a NUMA node?" 2>&1 \
            | sed '/<think>/,/<\/think>/d' | grep -v '^\s*$' | tail -3 || true)"
        echo "    ${answer}"
        check test -n "${answer}" -a "${answer#*rror}" = "${answer}"
    fi
    if [[ "${TRACING}" == "true" ]]; then
        CHECK="Grafana admin login on http://$(host_ip):${TRACING_PORT}"
        check curl -sf --noproxy '*' --max-time 10 -o /dev/null -u "admin:$(secret_get GRAFANA_ADMIN_PASSWORD)" \
            "http://$(host_ip):${TRACING_PORT}/api/user"
        CHECK="Grafana $([[ "${TRACING_LOGIN}" == true ]] && echo "needs a login" || echo "opens without a login")"
        check test "$(curl -s --noproxy '*' --max-time 10 -o /dev/null -w '%{http_code}' "http://$(host_ip):${TRACING_PORT}/api/search")" \
            = "$([[ "${TRACING_LOGIN}" == true ]] && echo 401 || echo 200)"
        CHECK="agent traces in Tempo through Grafana (service assistant)"; check tempo_has_service assistant
    fi
    (( failed == 0 )) || die "${failed} check(s) failed"
    ok "All checks passed"
}

cmd_uninstall() {
    warn "This removes K3s and everything in it: models, LiteLLM, kagent and the PostgreSQL data."
    confirm "Uninstall K3s?"
    if [[ -x /usr/local/bin/k3s-uninstall.sh ]]; then sudo /usr/local/bin/k3s-uninstall.sh; fi
    rm -f "${KUBECONFIG}"
    ok "K3s removed. k3s/.secrets is kept; start the Docker stack again with ./docker/agent-toolkit.sh up"
}

# --- model deploy | undeploy | status: the model only, on a running stack ---------------
need_cluster() {
    kubectl get nodes >/dev/null 2>&1 || die "no cluster (KUBECONFIG=${KUBECONFIG}): run ./k3s/atk-lite.sh install first"
    kubectl get crd inferenceservices.serving.kserve.io >/dev/null 2>&1 || die "KServe is not installed: run ./k3s/atk-lite.sh install first"
    use_deployed_gateway
}
deployed_models() { kubectl -n models get isvc,llminferenceservice -o name 2>/dev/null || true; }

cmd_model_deploy() {
    need_cluster
    if [[ "${MODEL_KIND}" == "llminferenceservice" ]] && ! kubectl get crd llminferenceservices.serving.kserve.io >/dev/null 2>&1; then
        die "the LLMInferenceService controller is not installed: run ./k3s/atk-lite.sh install --kind llminferenceservice"
    fi
    if [[ "${MODEL_DEDICATED_CPUS}" == "true" && ! "${MODEL_CPU}" =~ ^[0-9]+$ ]]; then
        warn "cpu ${MODEL_CPU} is not a whole number: the model gets no dedicated cores"
    fi
    local current
    current="$(deployed_models | sed 's|.*/||' | paste -sd, -)"
    echo "Model ${MODEL_NAME}: ${MODEL_ID}, engine ${MODEL_ENGINE}, ${MODEL_KIND}, ${MODEL_CPU} CPU, ${MODEL_MEMORY}"
    echo "  image ${MODEL_IMAGE}, dedicated CPUs: ${MODEL_DEDICATED_CPUS}${MODEL_ARGS:+, args: ${MODEL_ARGS}}"
    [[ -z "${current}" || "${current}" == "${MODEL_NAME}" ]] || echo "  replaces: ${current}"
    confirm "Deploy?"
    ensure_secrets
    install_model
    # install_model also routed the gateway to it. Then kagent's ModelConfig; UI-made agents
    # use default-model-config: point it here too (the next install sets it from config.yaml).
    kagent_modelconfig "$(kagent_key)"
    kubectl -n kagent patch modelconfig default-model-config --type merge \
        -p "{\"spec\":{\"model\":\"${MODEL_NAME}\"}}" >/dev/null 2>&1 || true
    ok "kagent ModelConfig ${MODEL_NAME} (agents: modelConfig: { name: ${MODEL_NAME} })"
    summary
}

cmd_model_undeploy() {
    need_cluster
    local models pvcs r
    models="$(deployed_models)"
    pvcs="$(kubectl -n models get pvc -o name 2>/dev/null | grep -- '-weights$' || true)"
    [[ -n "${models}" || ( "${PURGE}" == "true" && -n "${pvcs}" ) ]] || { info "no model deployed"; return; }
    [[ -z "${models}" ]] || echo "Removes: $(sed 's|.*/||' <<<"${models}" | paste -sd, -), its ${GATEWAY} route and kagent ModelConfig"
    if [[ "${PURGE}" == "true" && -n "${pvcs}" ]]; then
        echo "and the downloaded weights: $(sed 's|.*/||' <<<"${pvcs}" | paste -sd, -)"
    fi
    confirm "Undeploy?"
    for r in ${models}; do
        kubectl -n models delete "${r}" --wait=true --timeout=5m >/dev/null
        kubectl -n models delete httproute "${r##*/}" --ignore-not-found >/dev/null 2>&1 || true
        ok "removed ${r##*/}"
    done
    if [[ "${GATEWAY}" == "litellm" ]]; then litellm_route remove; fi
    kubectl -n kagent delete modelconfig -l app.kubernetes.io/managed-by=atk-lite --ignore-not-found >/dev/null 2>&1 || true
    if [[ "${PURGE}" == "true" && -n "${pvcs}" ]]; then
        for r in ${pvcs}; do   # <name>-weights and its download Job <name>-download
            r="${r##*/}"
            kubectl -n models delete job "${r%-weights}-download" --ignore-not-found >/dev/null
            kubectl -n models delete pvc "${r}" --wait=true --timeout=5m >/dev/null
            ok "deleted the weights ${r}"
        done
    fi
    warn "Agents that use the model's ModelConfig (e.g. assistant) wait until: ./k3s/atk-lite.sh model deploy"
}

# One row per model: the deployed ones (InferenceService / LLMInferenceService) and the
# one in config.yaml if it is not deployed. One kubectl call plus the kubelet's CPU manager
# state, so it stays fast.
cmd_model_status() {
    local objs cpus
    objs="$(kubectl -n models get isvc,llminferenceservice,pods -o json 2>/dev/null \
        || kubectl -n models get isvc,pods -o json 2>/dev/null)" \
        || die "no cluster (KUBECONFIG=${KUBECONFIG})"
    cpus="$(sudo -n cat /var/lib/kubelet/cpu_manager_state 2>/dev/null || echo '{}')"
    python3 -I -c '
import json, sys
items, state = json.loads(sys.argv[1])["items"], json.loads(sys.argv[2]).get("entries", {})
kinds = {"InferenceService": "isvc", "LLMInferenceService": "llmisvc"}
pods = [p for p in items if p["kind"] == "Pod" and p["status"].get("phase") == "Running"]
def pinned(name):
    for p in pods:
        lab = p["metadata"].get("labels", {})
        if name in (lab.get("app.kubernetes.io/name"), lab.get("serving.kserve.io/inferenceservice")):
            return " ".join(state.get(p["metadata"]["uid"], {}).values()) or "-"
    return "-"
rows, names = [], set()
for d in (x for x in items if x["kind"] in kinds):
    name = d["metadata"]["name"]
    pod = d["spec"]["predictor"] if d["kind"] == "InferenceService" else d["spec"]["template"]
    c = pod["containers"][0]
    cmd = " ".join(c.get("command") or [])
    engine = ("iim" if "inference_runtime" in cmd or "inference-xeon" in c["image"] else
              "ovms" if "ovms" in cmd or "model_server" in c["image"] else "vllm" if cmd.startswith("vllm") else "?")
    req = c.get("resources", {}).get("requests", {})
    names.add(name)
    rows.append((name, kinds[d["kind"]], engine, req.get("cpu", "-"), req.get("memory", "-"), pinned(name), "yes"))
name, kind, engine, cpu, memory = sys.argv[3:8]          # config.yaml (or options)
if name not in names:
    rows.append((name, "llmisvc" if kind == "llminferenceservice" else "isvc", engine, cpu, memory, "-", "no"))
head = ("MODEL", "KIND", "ENGINE", "CPU", "MEMORY", "PINNED CPUS", "DEPLOYED")
w = [max(len(r[i]) for r in [head] + rows) for i in range(len(head))]
for r in [head] + sorted(rows, key=lambda r: (r[-1] != "yes", r[0])):
    print("  ".join(v.ljust(w[i]) for i, v in enumerate(r)).rstrip())' \
        "${objs}" "${cpus}" "${MODEL_NAME}" "${MODEL_KIND}" "${MODEL_ENGINE}" "${MODEL_CPU}" "${MODEL_MEMORY}"
}

cmd_model() {
    case "${1:-}" in
        deploy)   cmd_model_deploy ;;
        undeploy) cmd_model_undeploy ;;
        status)   cmd_model_status ;;
        *) die "usage: ./k3s/atk-lite.sh model deploy|undeploy|status [options] (see --help)" ;;
    esac
}

usage() { sed -n '/^# Usage/,/^# ====/{/^# ====/d;s/^# \{0,1\}//;p}' "${BASH_SOURCE[0]}"; }

[[ "${HELP}" == "true" ]] && { usage; exit 0; }
case "${1:-}" in
    "")        usage; exit 1 ;;
    install)   cmd_install ;;
    status)    cmd_status ;;
    validate)  cmd_validate ;;
    model)     cmd_model "${2:-}" ;;
    uninstall) cmd_uninstall ;;
    *) die "unknown command: $1 (install | status | validate | model | uninstall)" ;;
esac
