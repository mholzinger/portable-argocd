# portable-argocd

A portable, disposable Argo CD test harness for validating API behavior against a real cluster. Stands up a full Argo CD installation on a local Kubernetes cluster (via [kind](https://kind.sigs.k8s.io/)), deploys a sample application, and runs API-level tests — all in minutes, all teardown-safe.

## Why This Exists

The Argo CD documentation describes the Application refresh API as accepting `normal` and `hard` as parameter values. Testing against a live instance reveals that **only `hard` is a recognized token** — all other values (including `normal`) fall through to the default cached-manifest path. This harness was built to prove and document that behavior.

### Key Finding

```
GET /api/v1/applications/{name}?refresh={value}
```

| `refresh` value | Server behavior |
|---|---|
| `hard` | Cache bust — forces `git fetch`, re-renders manifests |
| `normal` | Cache hit — uses cached manifests (same as default) |
| `garbage` | Cache hit — no validation, same as default |
| `HARD` | Cache hit — comparison is case-sensitive |
| *(empty / omitted)* | Cache hit — default behavior |

The API never returns an error for unrecognized values. The server-side logic is effectively a boolean: **is it `"hard"` or is it not?**

## Prerequisites

| Tool | Purpose |
|---|---|
| [Docker](https://docs.docker.com/get-docker/) | Container runtime for kind nodes |
| [kind](https://kind.sigs.k8s.io/) | Kubernetes-in-Docker — runs the cluster |
| [kubectl](https://kubernetes.io/docs/tasks/tools/) | Kubernetes CLI |
| [argocd](https://argo-cd.readthedocs.io/en/stable/cli_installation/) | Argo CD CLI |
| [python3](https://www.python.org/) | JSON parsing in test output |
| [curl](https://curl.se/) | API calls |

Install on macOS:

```bash
brew install kind argocd kubectl python3
```

## Usage

### 1. Stand up the testbed

```bash
./setup.sh
```

This will:
- Create a single-node kind cluster (`argocd-test`)
- Install Argo CD from the stable manifest
- Wait for all deployments to become ready
- Retrieve and display the admin password
- Port-forward the Argo CD server to `localhost:8080`
- Log in via the `argocd` CLI
- Deploy the [guestbook](https://github.com/argoproj/argocd-example-apps/tree/master/guestbook) sample application with automated sync

### 2. Run the test suite

```bash
./test-refresh-api.sh
```

The test suite covers three areas:

**Test 1 — HTTP response codes:** Confirms that the API returns `200` for every `refresh` parameter value, including invalid ones. The server performs no input validation on this parameter.

**Test 2 — Cache behavior:** Inspects `argocd-repo-server` logs after each call to determine whether the manifest cache was used or busted. Only `refresh=hard` triggers a `git rev-parse` / git fetch cycle. All other values produce a `manifest cache hit`.

**Test 3 — Response payload fields:** Extracts `reconciledAt`, `sync.status`, `sync.revision`, and `health.status` from the API response for each refresh type to verify the returned application state.

### 3. Use it as a general-purpose testbed

With the cluster running, you have a fully functional Argo CD instance:

```bash
# Argo CD UI
open https://localhost:8080

# CLI (all commands need --grpc-web over the port-forward)
argocd app list --grpc-web
argocd app get guestbook --grpc-web
argocd app sync guestbook --grpc-web
argocd app diff guestbook --grpc-web
argocd proj list --grpc-web

# Direct API access
TOKEN=$(curl -sk https://localhost:8080/api/v1/session \
  -H "Content-Type: application/json" \
  -d '{"username":"admin","password":"<password>"}' \
  | python3 -c "import sys,json; print(json.load(sys.stdin)['token'])")

curl -sk "https://localhost:8080/api/v1/applications" \
  -H "Authorization: Bearer $TOKEN" | python3 -m json.tool
```

### 4. Tear down

```bash
./teardown.sh
```

Deletes the kind cluster and all associated Docker resources. Scripts are preserved — run `./setup.sh` to start fresh.

## Project Structure

```
.
├── README.md               # This file
├── setup.sh                # Provisions cluster + Argo CD + sample app
├── test-refresh-api.sh     # Refresh API parameter test suite
└── teardown.sh             # Destroys the cluster
```

## Extending

To add your own test scripts:

1. Use `setup.sh` to stand up the environment
2. Authenticate via the session API or reuse the `get_token()` pattern from `test-refresh-api.sh`
3. Hit any Argo CD API endpoint at `https://localhost:8080/api/v1/...`
4. Inspect cluster state with `kubectl` as needed
5. Tear down when done

The harness is intentionally minimal — add scripts for whatever API behavior you need to validate.

## License

MIT
