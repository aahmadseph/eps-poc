# EPS Zero-Trust Istio Lab

Local Istio lab that simulates the EPS zero-trust header-based routing pattern (ADR-S10). Uses mock services to demonstrate how Istio VirtualService, RequestAuthentication, and AuthorizationPolicy work together.

## What This Simulates

```
cart-service  ──→  Istio Envoy Sidecar  ──→  VirtualService routing
                                                    │
                                         ┌──────────┴──────────┐
                                         │                     │
                                   Has Authorization?    No Authorization?
                                         │                     │
                                         ▼                     ▼
                               profile-service-secure   profile-service (legacy)
                               (JWT validated by Istio)  (no auth, open access)
```

This is the exact pattern from EPS-015 (VirtualService) and EPS-024 (Cart Service header propagation). Cart Service calls the same URL — Istio routes based on whether the `Authorization: Bearer` header is present.

## Prerequisites

- **Docker Desktop** — must be running (minikube runs inside Docker)
- **Homebrew** — for installing tools

### Install tools (one-time)

```bash
brew install minikube istioctl
```

`kubectl` comes bundled with minikube. If you already have it installed, that works too.

## Setup (one-time)

### 1. Start the minikube cluster

```bash
minikube start --driver=docker --cpus=4 --memory=7500 --kubernetes-version=v1.30.0 --profile=eps-zero-trust
```

### 2. Install Istio

```bash
istioctl install --set profile=demo -y
```

### 3. Create the namespace with sidecar injection

```bash
kubectl create namespace eps-ns --context eps-zero-trust
kubectl label namespace eps-ns istio-injection=enabled --context eps-zero-trust
```

### 4. Generate JWT keys

```bash
./scripts/generate-jwt.sh
```

### 5. Deploy the lab

```bash
./scripts/deploy.sh
```

## Testing

### Exec into cart-service

```bash
kubectl exec -it -n eps-ns --context eps-zero-trust deploy/cart-service -c cart -- sh
```

### Test 1: No Authorization header (routes to legacy)

```bash
curl -s http://profile-service.eps-ns.svc.cluster.local:8080/v3/accounts/123
```

Expected: `"source":"profile-service-LEGACY (no auth)"`

### Test 2: Valid JWT (routes to secure)

```bash
TOKEN=$(cat /path/to/eps-istio-lab/keys/test-token.txt)
curl -s -H "Authorization: Bearer $TOKEN" http://profile-service.eps-ns.svc.cluster.local:8080/v3/accounts/123
```

Expected: `"source":"profile-service-SECURE (JWT validated by Istio)"`

### Test 3: Invalid JWT (Istio rejects)

```bash
curl -s -w "\nHTTP Status: %{http_code}\n" -H "Authorization: Bearer invalid.token.here" http://profile-service.eps-ns.svc.cluster.local:8080/v3/accounts/123
```

Expected: `401`

## Lifecycle Commands

| Action | Command |
|--------|--------|
| Stop cluster | `minikube stop --profile eps-zero-trust` |
| Resume cluster | `minikube start --profile eps-zero-trust` |
| Redeploy | `./scripts/deploy.sh` |
| Tear down namespace | `./scripts/teardown.sh` |
| Delete cluster | `minikube delete --profile eps-zero-trust` |

## Directory Structure

```
eps-istio-lab/
  k8s/
    01-profile-service-legacy.yaml   # Unsecured mock (nginx)
    02-profile-service-secure.yaml   # Secured mock (nginx, Istio enforces JWT)
    03-profile-service-svc.yaml      # K8s Service (single DNS name)
    04-cart-service.yaml             # Mock caller (curl pod)
    05-jwks-server.yaml              # Serves public key for JWT validation
  istio/
    01-request-authentication.yaml   # JWT validation config
    02-authorization-policy.yaml     # Require JWT on secure endpoint
    03-virtual-service.yaml          # Header-based routing
  scripts/
    generate-jwt.sh                  # Generate keypair + test JWT
    deploy.sh                        # Deploy everything
    teardown.sh                      # Cleanup
```

## EPS Story Mapping

| Lab Component | EPS Story | What It Demonstrates |
|---------------|-----------|---------------------|
| Dual profile deployments | EPS-013 | Dual-endpoint: same image, different config |
| RequestAuthentication + AuthorizationPolicy | EPS-014 | Istio JWT validation at mesh layer |
| VirtualService header routing | EPS-015 | ADR-S10 no-URL-change migration |
| Cart-service with Authorization header | EPS-024 | Config-only header propagation |
| jwks-server | EPS-018 | Token Service JWKS endpoint |
