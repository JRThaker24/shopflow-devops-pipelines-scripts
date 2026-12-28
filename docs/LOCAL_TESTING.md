# ShopFlow: local testing guide (Phase 1)

Run every command from the repository root. You need Java 21, Maven and Docker Desktop (running),
and port 8080 must be free.

## 1. Build the JAR and run the tests

Compiles the code, runs all tests and creates `target/shopflow.jar`.

```bash
mvn verify
```

To run it without Docker (the default audit folder `/var/log/shopflow` is not writable on a Mac, so point it elsewhere):

```bash
AUDIT_LOG_PATH=logs/audit.log java -jar target/shopflow.jar
```

Stop it with Ctrl+C before step 3.

## 2. Build the Docker image

The first stage compiles and tests with Maven; the second keeps only a Java runtime and the JAR.
`APP_VERSION` is shown in the page and in every log line. `GIT_SHA` records which commit built the image.

```bash
docker build --build-arg APP_VERSION=1.0.0 --build-arg GIT_SHA=$(git rev-parse --short HEAD 2>/dev/null || echo uncommitted) -t shopflow:1.0.0 .
```

## 3. Run the container

`-p` publishes port 8080, `-e` sets environment variables, `-v` mounts a folder from your Mac
on the audit log folder, and `--memory` limits memory as Kubernetes would.

```bash
mkdir -p .local-logs
```

```bash
docker run -d --name shopflow -p 8080:8080 -e POD_NAME=shopflow-local-0 -e DEPLOYMENT_COLOR=blue --memory 512m -v "$PWD/.local-logs:/var/log/shopflow" shopflow:1.0.0
```

## 4. Open it in a browser

```bash
open http://localhost:8080
```

The shop starts at a login page. Type any user name and any password: a new name is registered by using it.
The password is not checked or saved, so do not type a real one. The header then shows who is signed in.
The strip at the top shows the version. The pod name and blue/green slot are in the logs only.

## 5. Test the routes

Each line should print `200`. The shop needs a login, so `-b` sends the demo user cookie.
Without it you get `302`, a redirect to `/login`. Later load tests and smoke tests need the same cookie.

```bash
for p in / /electronics /grocery /clothing; do curl -s -b shopflow_user=asha -o /dev/null -w "$p -> %{http_code}\n" "http://localhost:8080$p"; done
```

## 6. Test the 404 page

Each line should print `404`. `/home-appliances` is not released yet. Open one in the browser to see the page.

```bash
for p in /jewellery /books /random-page /home-appliances; do curl -s -o /dev/null -w "$p -> %{http_code}\n" "http://localhost:8080$p"; done
```

## 7. Test the health endpoints

Each should answer `"status":"UP"` with HTTP 200.

```bash
for p in /shopflow/isalive /shopflow/health /actuator/health; do echo "$p $(curl -s -w ' HTTP %{http_code}' http://localhost:8080$p)"; done
```

## 8. Test the metrics endpoint

This is the text Prometheus will scrape in Phase 4.

```bash
curl -s http://localhost:8080/actuator/prometheus | grep -E "^(shopflow_|jvm_memory_used_bytes|http_server_requests_seconds_count)"
```

## 9. Generate shopping activity

Use the browser, or these commands. `-c` and `-b` keep cookies, so they all act as one shopper, Asha.

```bash
curl -s -o /dev/null -c target/cookies.txt -d userName=asha -d password=demo http://localhost:8080/login
```

```bash
curl -s -o /dev/null -c target/cookies.txt -b target/cookies.txt http://localhost:8080/grocery
```

```bash
curl -s -o /dev/null -c target/cookies.txt -b target/cookies.txt -d productId=GRO-101 -d quantity=2 http://localhost:8080/cart/items
```

```bash
curl -s -o /dev/null -c target/cookies.txt -b target/cookies.txt -X POST http://localhost:8080/checkout
```

## 10. Read the JSON logs (stdout)

The same output `kubectl logs` will show. `userName` says which user did it. Add `-f` after `logs` to follow new lines (Ctrl+C to stop).

```bash
docker logs shopflow | grep '"eventType"'
```

To see only one user, for example `asha`, in short form (`jq` reads JSON; install it with `brew install jq` if needed):

```bash
docker logs shopflow | grep '"eventType"' | jq -r 'select(.userName=="asha") | [.timestamp, .userName, .eventType, .productName, .quantity, .orderId] | map(. // "-") | join("  ")'
```

## 11. Read the audit file

Inside the container (like `kubectl exec`) and on your Mac through the mount. It is the same file.

```bash
docker exec shopflow tail -n 5 /var/log/shopflow/audit.log
```

```bash
tail -n 5 .local-logs/audit.log
```

## 12. Prove the file outlives the container

Count the lines, delete the container, create it again (command in step 3), then count again.
The old lines are still there.

```bash
wc -l .local-logs/audit.log
```

```bash
docker rm -f shopflow
```

Run step 3 again, then:

```bash
docker exec shopflow wc -l /var/log/shopflow/audit.log
```

When you are done:

```bash
docker rm -f shopflow
```

### This is not proof of Kubernetes persistence

| Docker folder mount | Kubernetes PVC (Phase 2) |
|---|---|
| A folder you choose on your Mac | A volume created by a StorageClass |
| You attach it again by typing the same path | The StatefulSet reattaches it to the pod with the same name |
| One machine | May need to follow the pod to another node |
| Docker Desktop is relaxed about file permissions | Needs `fsGroup: 10001` so the app can write |

Each pod gets its **own** PVC. It is not a shared log store, and nothing copies data between pods.
The cart and orders are in memory and are lost on every restart, PVC or not.

## Maintenance mode (application fallback)

```bash
docker run -d --name shopflow-maintenance -p 8081:8080 -e SHOPFLOW_MAINTENANCE_ENABLED=true --tmpfs /var/log/shopflow:uid=10001,gid=10001 shopflow:1.0.0
```

`http://localhost:8081` shows the maintenance page with HTTP 503, while `/shopflow/health` stays 200
so that Kubernetes does not restart the pod.

```bash
docker rm -f shopflow-maintenance
```

## The three probes

| Probe | Question Kubernetes asks | On failure | ShopFlow address |
|---|---|---|---|
| Startup | Has the application finished starting? | Restart, after all attempts | `/shopflow/isalive` |
| Liveness | Is it stuck and in need of a restart? | Restart the container | `/shopflow/isalive` |
| Readiness | Should it receive traffic now? | Remove from the Service, no restart | `/shopflow/health` |

Until the startup probe succeeds, Kubernetes runs neither of the other two. That protects a slow starter.
Probe requests are never written to the audit log.

### Measured startup time

Measured with this image on an Apple Silicon Mac. Cloud CPU cores are usually slower.

| CPU limit | Ready after |
|---|---|
| none | about 1 s |
| 1 core | about 3 s |
| 0.5 core | about 9 s |
| 0.25 core | about 34 s |

### Recommended timing changes

Your values work. These react faster:

| Probe | Yours | Suggested | Why |
|---|---|---|---|
| Startup | delay 60s, period 20s, 20 failures | delay 10s, period 5s, 30 failures | 60s slows every rollout; this still allows 160s |
| Liveness | period 20s, 20 failures | period 10s, 3 failures | A hung app now waits over 6 minutes for a restart |
| Readiness | period 30s, 1 failure, timeout 1s | period 10s, 3 failures, timeout 3s | One slow reply removes the pod; recovery takes up to 30s |

Also set the liveness `initialDelaySeconds` to 0: the startup probe already covers starting up.

## What to show in an interview now

1. Log in as a demo user, then show `userName`, `podName` and `deploymentColor` in the logs: who did it, and where.
2. `/jewellery`: a real 404 with status code, not a redirect to the home page.
3. Add to cart, then show the same event in `docker logs` and in `audit.log`.
4. Explain why it is written to both: stdout is for central collection, the file is the per-pod record.
5. Delete and recreate the container: the audit history survives, the cart does not. Say why.
6. `/actuator/prometheus`: show `shopflow_events_total`, and explain why customer IDs are not labels
   (every new value would create a new time series).
7. Liveness and readiness fail independently, and maintenance mode keeps the probes green.
