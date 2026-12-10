#!/usr/bin/env bash
# Copyright (C) 2025-2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0
# =============================================================================
# Agent Toolkit Lite — single-node K3s with KServe, CloudNativePG, a model gateway
# (LiteLLM or agentgateway) and kagent. Settings: k3s/config.yaml
#
# Usage: ./k3s/atk-lite.sh <command> [-y]
#   install      install or update everything
#   status       nodes, pods, model and endpoints
#   validate     chat through LiteLLM, then a prompt to the kagent "assistant" agent
#   uninstall    remove K3s and everything in it, including the database
#                (keeps k3s/.secrets and the Docker stack's data)
#   -y, --yes    do not ask for confirmation
# =============================================================================
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(dirname "${DIR}")"

# config.yaml -> shell variables; an environment variable of the same name wins.
load_config() {
    python3 - "${DIR}/config.yaml" <<'EOF'
import shlex, sys, yaml
c = yaml.safe_load(open(sys.argv[1]))
m, p = c["model"], c["proxy"]
out = {
    "GATEWAY": c["gateway"], "DEPLOY_MODEL": m["deploy"],
    "MODEL_NAME": m["name"], "MODEL_ID": m["id"], "MODEL_IMAGE": m["image"],
    "MODEL_TOOL_PARSER": m["tool_parser"], "MODEL_CPU": m["cpu"], "MODEL_MEMORY": m["memory"],
    "MODEL_KV_CACHE_GB": m["kv_cache_gb"], "LITELLM_RUST_FIRST": c["litellm"]["rust_first"],
    "HTTP_PROXY_URL": p["http"], "HTTPS_PROXY_URL": p["https"], "NO_PROXY_LIST": p["no_proxy"],
    "DOCKERHUB_FROM_DOCKER_CONFIG": c["dockerhub_from_docker_config"],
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
SECRETS_FILE="${DIR}/.secrets"
export KUBECONFIG="${KUBECONFIG:-${HOME}/.kube/k3s.yaml}"
export PATH="${HOME}/.local/bin:${PATH}"
YES=false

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
               AGENTGATEWAY_ADMIN_KEY AGENTGATEWAY_KAGENT_KEY; do
        [[ -n "$(secret_get "${key}")" ]] && continue
        case "${key}" in
            LITELLM_MASTER_KEY|AGENTGATEWAY_*_KEY) value="sk-$(openssl rand -hex 16)" ;;
            *)                  value="$(openssl rand -hex 16)" ;;   # hex: no URL escaping needed
        esac
        echo "${key}=${value}" >> "${SECRETS_FILE}"
    done
}

ns_apply() { kubectl create namespace "$1" --dry-run=client -o yaml | kubectl apply -f - >/dev/null; }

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

install_k3s() {
    step "K3s ${K3S_VERSION}"
    local fresh=false
    if command -v k3s >/dev/null && grep -q "${K3S_VERSION}" <<<"$(k3s --version)"; then
        ok "K3s ${K3S_VERSION} already installed"
    else
        fresh=true
    fi
    registries_yaml
    if [[ "${fresh}" == "true" ]]; then
        # The installer writes HTTP(S)_PROXY / NO_PROXY into /etc/systemd/system/k3s.service.env.
        curl -sfL https://get.k3s.io | sudo env INSTALL_K3S_VERSION="${K3S_VERSION}" \
            HTTP_PROXY="${HTTP_PROXY_URL}" HTTPS_PROXY="${HTTPS_PROXY_URL}" NO_PROXY="${NO_PROXY_LIST}" \
            sh -s - server --disable=traefik --write-kubeconfig-mode=600
    else
        sudo systemctl restart k3s   # picks up registries.yaml changes
    fi
    mkdir -p "$(dirname "${KUBECONFIG}")"
    sudo install -m 600 -o "$(id -u)" -g "$(id -g)" /etc/rancher/k3s/k3s.yaml "${KUBECONFIG}"
    local _
    for _ in $(seq 1 60); do kubectl get nodes >/dev/null 2>&1 && break; sleep 3; done
    kubectl wait --for=condition=Ready node --all --timeout=180s >/dev/null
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
    ok "KServe ready"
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

model_url() { echo "http://${MODEL_NAME}-predictor.models.svc.cluster.local/v1"; }

install_litellm() {
    step "LiteLLM ${LITELLM_VERSION} (Rust gateway: ${LITELLM_RUST_FIRST})"
    secret_apply litellm litellm-db username=litellm "password=$(secret_get LITELLM_DB_PASSWORD)"
    secret_apply litellm litellm-master-key "master-key=$(secret_get LITELLM_MASTER_KEY)"
    # Encrypts credentials LiteLLM stores in its database: never change it afterwards.
    secret_apply litellm litellm-env "LITELLM_SALT_KEY=$(secret_get LITELLM_SALT_KEY)"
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
      model_list:
        - model_name: ${MODEL_NAME}
          litellm_params:
            model: hosted_vllm/${MODEL_NAME}
            api_base: $(model_url)
      router_settings:
        model_group_alias: { "${MODEL_ID}": "${MODEL_NAME}" }
      general_settings:
        master_key: os.environ/LITELLM_MASTER_KEY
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

# A LiteLLM virtual key per client, created once and kept in .secrets: litellm_key ALIAS
litellm_key() {
    local env_key="LITELLM_KEY_${1^^}" key
    key="$(secret_get "${env_key}")"
    if [[ -z "${key}" ]]; then
        key="$(litellm_py "$1" <<PY
${LITELLM_CLIENT}
try:
    call("/key/delete", {"key_aliases": [sys.argv[1]]})
except Exception:
    pass
print(call("/key/generate", {"key_alias": sys.argv[1]})["key"])
PY
)"
        secret_set "${env_key}" "${key}"
    fi
    echo "${key}"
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
    helm_install agentgateway oci://cr.agentgateway.dev/charts/agentgateway agentgateway-system \
        --version "v${AGENTGATEWAY_VERSION}" --wait --timeout 5m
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
    apiKeyAuthentication:
      mode: Strict
      secretRef: { name: ai-gateway-api-keys }
EOF
    kubectl -n ai-gateway wait gateway/ai-gateway --for=condition=Programmed --timeout=5m >/dev/null
    ok "agentgateway ready (http://localhost:4000/v1, key: AGENTGATEWAY_ADMIN_KEY in k3s/.secrets)"
}

# Route a model through agentgateway: requests with "model": MODEL_NAME go to its predictor.
agentgateway_route() {
    kubectl apply -f - >/dev/null <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: ${MODEL_NAME}
  namespace: models
spec:
  parentRefs:
    - { group: gateway.networking.k8s.io, kind: Gateway, name: ai-gateway, namespace: ai-gateway, sectionName: http }
  rules:
    - matches:
        - headers:
            - { name: X-Gateway-Base-Model-Name, type: Exact, value: ${MODEL_NAME} }
      timeouts: { request: 600s }
      backendRefs:
        - { kind: Service, name: ${MODEL_NAME}-predictor, port: 80 }
EOF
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

install_model() {
    step "Model ${MODEL_NAME} (KServe InferenceService)"
    ns_apply models
    # The storage initializer downloads hf:// weights; it needs the proxy, which KServe
    # only takes from a ClusterStorageContainer (not from the model container's env).
    kubectl apply -f - >/dev/null <<EOF
apiVersion: serving.kserve.io/v1alpha1
kind: ClusterStorageContainer
metadata:
  name: hf-proxy
spec:
  workloadType: initContainer
  supportedUriFormats: [{ prefix: "hf://" }]
  container:
    name: storage-initializer
    image: kserve/storage-initializer:${KSERVE_VERSION}
    resources:
      requests: { cpu: 100m, memory: 512Mi }
      limits:   { cpu: "2", memory: 4Gi }
    env:
      - { name: HTTPS_PROXY, value: "${HTTPS_PROXY_URL}" }
      - { name: HTTP_PROXY,  value: "${HTTP_PROXY_URL}" }
      - { name: https_proxy, value: "${HTTPS_PROXY_URL}" }
      - { name: http_proxy,  value: "${HTTP_PROXY_URL}" }
      - { name: NO_PROXY,    value: "${NO_PROXY_LIST}" }
      - { name: no_proxy,    value: "${NO_PROXY_LIST}" }
      - { name: STORAGE_IGNORE_PATTERNS, value: '["original/*"]' }
      - { name: HF_HUB_ENABLE_HF_TRANSFER, value: "0" }
EOF
    kubectl apply -f - >/dev/null <<EOF
apiVersion: serving.kserve.io/v1beta1
kind: InferenceService
metadata:
  name: ${MODEL_NAME}
  namespace: models
  annotations:
    serving.kserve.io/deploymentMode: Standard
    serving.kserve.io/autoscalerClass: none
spec:
  predictor:
    minReplicas: 1
    maxReplicas: 1
    deploymentStrategy: { type: Recreate }      # one node: no room for a second copy
    storageContainerName: hf-proxy
    containers:
      - name: kserve-container                  # KServe requires this name
        image: ${MODEL_IMAGE}
        args: ["serve"]                         # entrypoint: python3 -m inference_runtime.cli
        env:
          - { name: STORAGE_URI, value: "hf://${MODEL_ID}" }   # KServe downloads to /mnt/models
          - { name: INFERENCE_MODEL_ID, value: "${MODEL_ID}" }
          - { name: HF_HUB_OFFLINE, value: "1" }
          - { name: VLLM_NO_USAGE_STATS, value: "1" }
          - { name: VLLM_CPU_KVCACHE_SPACE, value: "${MODEL_KV_CACHE_GB}" }
          - name: INFERENCE_ENGINE_ARGS
            value: '{"model":"/mnt/models","served-model-name":"${MODEL_NAME}","max-model-len":"auto","enable-auto-tool-choice":true,"tool-call-parser":"${MODEL_TOOL_PARSER}"}'
        ports:
          - { name: http, containerPort: 8000, protocol: TCP }
        startupProbe:   { httpGet: { path: /health, port: 8000 }, periodSeconds: 10, failureThreshold: 180 }
        readinessProbe: { httpGet: { path: /health, port: 8000 }, periodSeconds: 10, timeoutSeconds: 5 }
        livenessProbe:  { httpGet: { path: /health, port: 8000 }, periodSeconds: 30, timeoutSeconds: 10 }
        resources:
          requests: { cpu: "${MODEL_CPU}", memory: ${MODEL_MEMORY} }
          limits:   { cpu: "${MODEL_CPU}", memory: ${MODEL_MEMORY} }
        securityContext:
          runAsUser: 1001
          runAsGroup: 0
          allowPrivilegeEscalation: false
          capabilities: { add: ["SYS_NICE"] }    # lets vLLM bind memory to its NUMA node
        volumeMounts:
          - { name: dshm, mountPath: /dev/shm }
    volumes:
      - name: dshm
        emptyDir: { medium: Memory, sizeLimit: 8Gi }
EOF
    info "downloading ${MODEL_ID} and loading it (first time: several minutes)..."
    kubectl -n models wait "isvc/${MODEL_NAME}" --for=condition=Ready --timeout=45m >/dev/null
    [[ "${GATEWAY}" == "agentgateway" ]] && agentgateway_route
    ok "${MODEL_NAME} ready ($(model_url), via ${GATEWAY})"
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
    # Atelet pulls agent images itself, so it needs the proxy too.
    cat > "${DIR}/kagent/atelet-values.yaml" <<EOF
# Generated by atk-lite.sh from config.yaml — do not edit.
atelet:
  extraEnv:
    - { name: HTTP_PROXY,  value: "${HTTP_PROXY_URL}" }
    - { name: HTTPS_PROXY, value: "${HTTPS_PROXY_URL}" }
    - { name: NO_PROXY,    value: "${NO_PROXY_LIST}" }
EOF
    # Full DNS name: the sandboxes' egress policy only allows names, not IPs.
    printf '# Generated by atk-lite.sh from config.yaml — do not edit.\nproviders:\n  openAI:\n    model: "%s"\n    config:\n      baseUrl: "%s"\n' \
        "${MODEL_NAME}" "$(gateway_url)" > "${DIR}/kagent/model-values.yaml"
    cat > "${DIR}/kagent/installer.yaml" <<EOF
# Generated by atk-lite.sh from config.yaml — do not edit.
connection:
  namespace: kagent
install:
  defaultModelProvider: OpenAI
  kagent:
    repository: oci://ghcr.io/kagent-dev/kagent/helm/
    version: "${KAGENT_VERSION}"
    valuesFiles: [kagent-values.yaml, model-values.yaml]
  substrate:
    repository: oci://ghcr.io/kagent-dev/substrate/helm/
    version: "${SUBSTRATE_VERSION}"
  atelet:
    valuesFiles: [atelet-values.yaml]
EOF
    # kagent has its own key on either gateway; the installer reads it as OPENAI_API_KEY.
    local key
    if [[ "${GATEWAY}" == "litellm" ]]; then key="$(litellm_key kagent)"; else key="$(secret_get AGENTGATEWAY_KAGENT_KEY)"; fi
    # --profile minimal: none of the ten sample agents (each would be its own sandbox).
    OPENAI_API_KEY="${key}" kagent \
        --config "${DIR}/kagent/installer.yaml" install --skip-database-setup --profile minimal
    kubectl apply -f "${DIR}/manifests/test-agent.yaml" >/dev/null
    ok "kagent ready (UI: http://localhost:8080)"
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
    echo "  kubectl         : export KUBECONFIG=${KUBECONFIG}"
    echo "  Check           : ./k3s/atk-lite.sh validate"
}

# --- Commands --------------------------------------------------------------------
cmd_install() {
    echo "This installs K3s ${K3S_VERSION}, cert-manager ${CERT_MANAGER_VERSION}, KServe ${KSERVE_VERSION},"
    echo "CloudNativePG (PostgreSQL 16), the gateway ${GATEWAY},"
    echo "the model ${MODEL_NAME} and kagent ${KAGENT_VERSION}, using sudo for K3s."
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
    install_kagent
    summary
}

cmd_status() {
    kubectl get nodes -o wide
    echo; kubectl get isvc -A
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

cmd_validate() {
    local failed=0 sid
    check() { if "$@" >/dev/null 2>&1; then ok "${CHECK}"; else warn "FAIL: ${CHECK}"; failed=$(( failed + 1 )); fi; }
    CHECK="node ready"; check kubectl wait --for=condition=Ready node --all --timeout=10s
    CHECK="postgres ready"; check kubectl -n postgres wait cluster/postgres --for=condition=Ready --timeout=10s
    CHECK="${GATEWAY} rejects a wrong API key"; check test "$(gateway_chat sk-wrong 2>/dev/null)" = ""
    if [[ "${DEPLOY_MODEL}" == "true" ]]; then
        CHECK="model ${MODEL_NAME} ready"; check kubectl -n models wait "isvc/${MODEL_NAME}" --for=condition=Ready --timeout=10s
        CHECK="chat completion through ${GATEWAY} on localhost:4000 (${MODEL_NAME})"
        check gateway_chat
    else
        info "no model deployed (DEPLOY_MODEL=false): skipping the chat and agent prompt checks"
    fi
    CHECK="kagent agent 'assistant' ready"; check kubectl -n kagent wait agent/assistant --for=condition=Ready --timeout=10m
    [[ "${DEPLOY_MODEL}" == "true" ]] || { (( failed == 0 )) || die "${failed} check(s) failed"; ok "All checks passed"; return; }
    CHECK="prompt to the kagent agent 'assistant'"
    sid="$(kagent agent session create --agent assistant -o json 2>/dev/null \
        | python3 -c 'import json,sys;print(json.load(sys.stdin)["id"])' 2>/dev/null || true)"
    check test -n "${sid}"
    [[ -n "${sid}" ]] && kagent agent invoke --session "${sid}" --task "In one sentence: what is a NUMA node?" || true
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

usage() { sed -n '/^# Usage/,/^# ====/{/^# ====/d;s/^# \{0,1\}//;p}' "${BASH_SOURCE[0]}"; }

ARGS=()
for arg in "$@"; do
    case "${arg}" in
        -y|--yes) YES=true ;;
        -h|--help) usage; exit 0 ;;
        *) ARGS+=("${arg}") ;;
    esac
done
set -- "${ARGS[@]+"${ARGS[@]}"}"

case "${1:-}" in
    "")        usage; exit 1 ;;
    install)   cmd_install ;;
    status)    cmd_status ;;
    validate)  cmd_validate ;;
    uninstall) cmd_uninstall ;;
    *) die "unknown command: $1 (install | status | validate | uninstall)" ;;
esac
