# Agent flow and agent security flow

How a prompt travels through the K3s stack, and what is checked at each step.
The model gateway is either **LiteLLM** or **agentgateway**: set `gateway` in
`config.yaml` and run `./k3s/atk-lite.sh install` again to switch.

## 1. Agent flow

```mermaid
flowchart TD
    U[User: browser or CLI] -->|1 prompt| UI[kagent UI :8080]
    UI --> C[kagent controller<br/>A2A API]
    C -->|2 session, agent| DB[(PostgreSQL<br/>CloudNativePG)]
    C -->|3 run agent| S[Substrate]
    S -->|4 start or resume| SB[gVisor sandbox<br/>agent runtime]
    SB -->|5 LLM or tool call| EG[Substrate egress gateway]
    EG -->|6 OpenAI API| GW{{Model gateway :4000<br/>LiteLLM or agentgateway}}
    GW -->|7 by model name| M[KServe InferenceService<br/>IIM vLLM on Xeon]
    M -.->|8 answer streams back| U
```

1. The user sends a prompt in the kagent UI.
2. The kagent controller loads the session and the agent from PostgreSQL.
3. It asks Substrate to run the agent.
4. Substrate starts or resumes the agent's own gVisor sandbox.
5. The agent runtime makes an LLM call (or a tool call).
6. Every outbound call leaves through Substrate's egress gateway.
7. The model gateway checks the API key and routes the call by model name to the model.
8. The answer streams back to the user and is saved in the session.

## 2. Agent security flow

```mermaid
flowchart TD
    U[User] -->|1 Entry| UI[kagent UI / API]
    UI -->|2 mTLS, pod identities| S[Substrate]
    S -->|3 Isolation| SB[gVisor sandbox per agent]
    SB -->|4 Egress allowlist + key injection| EG[Egress gateway]
    EG -->|5 API key| GW{{LiteLLM or agentgateway}}
    GW -->|6 cluster-internal| M[Model]
    UI -.->|7 own schema and logins| DB[(PostgreSQL)]
```

| Step | What protects it |
|---|---|
| 1. Entry | Reach the UI only locally (SSH tunnel or port forward). The default install has no login; add SSO (oauth2-proxy) before sharing it. |
| 2. Control | The kagent controller and Substrate talk over mTLS with pod-certificate identities. Substrate accepts only allow-listed identities. |
| 3. Isolation | Each agent runs in its own gVisor sandbox with CPU and memory limits. No API keys inside the sandbox. |
| 4. Egress | Deny by default: only allowed destinations (full DNS names). The egress gateway adds the agent's API key on the way out. |
| 5. Gateway | Every model call needs a key: LiteLLM virtual keys (with spend tracking) or agentgateway's per-client keys. |
| 6. Model | The model has no host port; it is reached through the gateway. |
| 7. Data | PostgreSQL is cluster-internal; each component has its own schema and logins. |

**In short:** the agent never holds a credential and cannot reach anything it was not allowed to. Every model call is authenticated at the gateway.

## Gateway switch

| | `GATEWAY="litellm"` | `GATEWAY="agentgateway"` |
|---|---|---|
| Endpoint | `http://localhost:4000/v1` | `http://localhost:4000/v1` |
| Keys | Master key + a virtual key per client (`kagent`) | Static keys per client (`admin`, `kagent`) |
| Extras | Spend tracking, budgets, dashboard (`/ui`) | Rust proxy, routes by `"model"` in the request body |
| Keys in `k3s/.secrets` | `LITELLM_MASTER_KEY` | `AGENTGATEWAY_ADMIN_KEY` |

Switching removes the inactive gateway (LiteLLM's database is kept) and points kagent at the active one.
