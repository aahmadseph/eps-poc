# EPS Zero-Trust POC: Real Cart + Profile Services with Istio

This POC runs the **real** cart-service and profile-service on minikube with Istio service mesh, demonstrating EPS zero-trust authentication with header-based routing. No source code changes were made to either service.

## Architecture

```
  caller (e.g. mobile app, web BFF)
       │
       │  Authorization: Bearer <JWT>
       ▼
  cart-service (real, JDK 17)
       │
       │  sephora-auth-commons auto-propagates
       │  Authorization header via WebClientCustomizer
       │
       ▼  same URL: profile-service.eps-real-ns:8080
  Istio VirtualService
  checks Authorization header
       ┌──────────┴──────────┐
       │                     │
  Bearer present?        No header
       │                     │
       ▼                     ▼
  profile-service-secure   profile-service-legacy
  (enforcement ON)         (observe-only)
       │
  ┌────┴────┐
  │         │
  Istio     App layer
  JWT       sephora-auth-commons
  (mesh)    (defense-in-depth)

  ─────────────────────────────────
  test-client (curl pod) is just a
  tool to manually test any service
  from inside the mesh.
```

### Components

| Pod | Image | Purpose |
|-----|-------|---------|
| `profile-service-legacy` | `eps-poc/profile-service` (JDK 21) | Real profile service, auth enforcement OFF |
| `profile-service-secure` | `eps-poc/profile-service` (JDK 21) | Same image, auth enforcement ON |
| `cart-service` | `eps-poc/cart-service` (JDK 17) | Real cart service, calls profile via mesh |
| `jwks-server` | `nginx:1.27-alpine` | Serves JWKS public key for JWT validation |
| `mysql` | `mysql:8.0` | Database for profile service |
| `redis` | `redis:7-alpine` | Cache for both services |
| `test-client` | `curlimages/curl:8.7.1` | curl pod for manual testing inside the mesh |

### Istio Resources

| Resource | Purpose |
|----------|---------|
| `VirtualService` | Routes by `Authorization: Bearer` header presence |
| `RequestAuthentication` | Tells Istio how to validate JWTs (issuer, JWKS URI) |
| `AuthorizationPolicy` | Requires valid JWT to reach the secure endpoint |

## Prerequisites

- **minikube** running with profile `eps-zero-trust` (`minikube start --profile=eps-zero-trust`)
- **Istio** installed (`istioctl install --set profile=demo -y`)
- **JDK 17** at `/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home`
- **JDK 21** at `/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home`
- **sephora-auth-commons** installed in local Maven repo:
  ```bash
  cd /path/to/illuminate-services-common-service-libs/sephora-auth-commons
  JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home mvn clean install -DskipTests
  ```

## Setup

### 1. Generate JWT keys

```bash
bash scripts/generate-jwt.sh
```

### 2. Build Docker images

```bash
bash scripts/build-images.sh
```

### 3. Deploy

```bash
bash scripts/deploy.sh
```

Wait until all pods show `2/2 Running`:

```bash
kubectl get pods -n eps-real-ns -w
```

## Testing

### Test 1: No auth (routes to legacy)

```bash
kubectl exec deploy/test-client -n eps-real-ns -- \
  curl -s -w "\nHTTP: %{http_code}\n" \
  http://profile-service.eps-real-ns.svc.cluster.local:8080/actuator/health
```

Expected: **200**

### Test 2: Valid JWT (routes to secure)

```bash
TOKEN=$(cat keys/test-token.txt)

kubectl exec deploy/test-client -n eps-real-ns -- \
  curl -s -w "\nHTTP: %{http_code}\n" \
  -H "Authorization: Bearer $TOKEN" \
  http://profile-service.eps-real-ns.svc.cluster.local:8080/actuator/health
```

Expected: **200** (JWT validated by Istio + sephora-auth-commons)

### Test 3: Invalid JWT (rejected by Istio)

```bash
kubectl exec deploy/test-client -n eps-real-ns -- \
  curl -s -w "\nHTTP: %{http_code}\n" \
  -H "Authorization: Bearer invalid.token.here" \
  http://profile-service.eps-real-ns.svc.cluster.local:8080/actuator/health
```

Expected: **401**

### Test 4: Cart service with JWT propagation

```bash
TOKEN=$(cat keys/test-token.txt)

kubectl exec deploy/test-client -n eps-real-ns -- \
  curl -s -w "\nHTTP: %{http_code}\n" \
  -H "Authorization: Bearer $TOKEN" \
  http://cart-service.eps-real-ns.svc.cluster.local:8080/cart-service/actuator/health
```

Expected: **200**

## How It Works (No Source Changes)

Both services are deployed from unmodified JARs. All configuration is done via environment variables in K8s manifests.

### Profile service overrides

Uses `SPRING_APPLICATION_JSON` to override hyphenated YAML properties that env vars cannot represent:

```json
{
  "sephora": {
    "eps": {
      "auth": {
        "enforcement": { "enabled": true },
        "issuers": {
          "auth-service": "https://eps-lab.sephora.local",
          "token-service": "https://eps-lab.sephora.local"
        },
        "jwks": {
          "auth-service": "http://jwks-server.eps-real-ns.svc.cluster.local:8080/.well-known/jwks.json",
          "token-service": "http://jwks-server.eps-real-ns.svc.cluster.local:8080/.well-known/jwks.json"
        }
      }
    }
  }
}
```

### Cart service overrides

| Env Var | Value | Why |
|---------|-------|-----|
| `INTEGRATION_PROFILE_SERVICE_URL` | `http://profile-service.eps-real-ns.svc.cluster.local:8080` | Route through Istio mesh instead of QA |
| `CONFIGHUB_SERVER_URI` | `http://localhost:9999` | Dummy URL, fails gracefully |
| `SPRING_CLOUD_BUS_ENABLED` | `false` | No Kafka bus needed |
| `SPRING_CLOUD_KUBERNETES_ENABLED` | `false` | Avoid K8s API RBAC errors |

### Defense-in-depth

When a request with a Bearer token hits the secure profile service:

1. **Istio mesh layer** — `RequestAuthentication` validates JWT signature, expiry, issuer, audience. `forwardOriginalToken: true` passes the token through.
2. **Istio policy layer** — `AuthorizationPolicy` requires `requestPrincipals: ["*"]`.
3. **App layer** — sephora-auth-commons `EpsSecurityAutoConfiguration` validates the JWT again inside the JVM.

## Issues Discovered During Setup

| Issue | Root Cause | Fix |
|-------|-----------|-----|
| Cart crash: missing `ConfigServicePropertySourceLocator` | `spring.cloud.config.enabled=false` removes a bean that `ConfigurationChangeScheduler` needs | Keep config enabled, point `CONFIGHUB_SERVER_URI` to dummy URL |
| Profile crash: `configMapPropertyChangeEventWatcher` | Spring Cloud K8s tries to watch ConfigMaps, service account lacks RBAC | Disable K8s config reload via env vars |
| JWT 401 despite valid token | Env vars can't represent hyphenated properties (`auth-service` != `authservice`) | Use `SPRING_APPLICATION_JSON` for structured overrides |
| JWT 401 from NimbusJwtDecoder | JWKS nginx `add_header Content-Type` duplicated the header | Changed to `default_type application/json` |

## Rebuild / Redeploy / Teardown

```bash
# Rebuild after source changes
bash scripts/build-images.sh
kubectl rollout restart deploy/cart-service deploy/profile-service-legacy deploy/profile-service-secure -n eps-real-ns

# Regenerate expired token
bash scripts/generate-jwt.sh
kubectl apply -f k8s/06-jwks-server.yaml
kubectl rollout restart deploy/jwks-server deploy/profile-service-legacy deploy/profile-service-secure -n eps-real-ns

# Teardown
bash scripts/teardown.sh
```

## Comparison with istio-lab

| | eps-istio-lab | eps-cart-profile-poc |
|---|---|---|
| Services | Mock nginx returning hardcoded JSON | Real Java services (cart + profile) |
| Auth library | None (Istio only) | sephora-auth-commons (app + mesh) |
| Database | None | MySQL 8 |
| Cache | None | Redis 7 |
| JWT validation | Istio only (1 layer) | Istio + sephora-auth-commons (2 layers) |
| Namespace | `eps-ns` | `eps-real-ns` |
| Source changes | N/A | None |

## EPS Story Mapping

| Component | EPS Story | What It Proves |
|-----------|-----------|----------------|
| Dual profile deployments | EPS-013 | Real service dual-endpoint without URL changes |
| Istio JWT validation | EPS-014 | Mesh-layer JWT validation with real JWKS |
| VirtualService header routing | EPS-015 | ADR-S10 no-URL-change migration with real services |
| sephora-auth-commons propagation | EPS-024 | Auth header auto-propagated by shared library |
| sephora-auth-commons enforcement | EPS-012 | App-layer enforcement toggle via config only |
