# ShopFlow test Helm chart: what changed, why, and how to test it

Chart folder: [`shopflow-test-helm-chart/`](../../shopflow-test-helm-chart/)
Line-by-line explanation of every template: [HELM_CHART_EXPLAINED.md](HELM_CHART_EXPLAINED.md)
Your questions answered with examples: [HELM_DOUBTS_ANSWERED.md](HELM_DOUBTS_ANSWERED.md)

## Chart 0.4.0: one storage flow for kind and AKS (2026-12-26)

```
StatefulSet ──► one PVC per pod ──► StorageClass ──► one PV per PVC
                                    kind: "standard" (built in)      → a folder on the kind node
                                    AKS:  created by storage-class.yaml → an Azure disk
```

| Removed | Why it is not needed |
|---|---|
| `pv.yaml`, `pvc.yaml` | The StorageClass creates the PV, and the StatefulSet creates the PVC |
| Init container | It only fixed the owner of the hand-made `hostPath` folder |
| Helpers `pvcName`, `pvName`, `staticVolumeCount` | Only the two files above used them |
| Values `storage.mode`, `storage.static`, `targetPlatform` | There is only one mode now, so nothing to choose |

## Chart 0.3.0: made simpler (2026-12-26)

| Removed | What you lose | When to add it back |
|---|---|---|
| `pdb.yaml` | Protection when nodes are drained: both pods could stop together | Before a real production AKS cluster |
| `topologySpreadConstraints` | The rule that spreads pods over zones (the scheduler still tries by default) | Before a real production AKS cluster |
| `httproute.yaml` | Gateway API routing; this project uses a Traefik Ingress | Only if the project moves to Gateway API |
| `templates/tests/` | `helm test`; use the `curl` checks in section 7 | Useful later as a pipeline step |

Their values were removed too. The rest of the rendered YAML is unchanged, apart from the chart version label and the
ConfigMap checksum. Sections 1 to 4 below describe the chart as first built (0.2.0) and are updated for the removals in 0.3.0 and 0.4.0.

---

## 1. Starting point (before this change)

You ran `helm create shopflow-test-helm-chart`, then:

- renamed `deployment.yaml` to `StatefulSet.yaml` and changed `kind: Deployment` to `kind: StatefulSet`
- set `image.repository: ghcr.io/jrthaker24/shopflow:1.0.0` in values.yaml
- set `appVersion: "1.0.0"` in Chart.yaml
- changed the Service to `NodePort` with `nodePort: 30080`

Problems found in that starting point:

| Problem | Effect |
|---|---|
| `image.repository` included `:1.0.0`, and the template adds `:{{ tag \| default appVersion }}` | Image became `ghcr.io/jrthaker24/shopflow:1.0.0:1.0.0`, so the pull fails |
| StatefulSet had no `serviceName` and no `volumeClaimTemplates` | No stable pod DNS names, no per-pod volume: just a Deployment with a different name |
| `containerPort: {{ .Values.service.port }}` = 80 | ShopFlow listens on 8080, so probes and traffic fail |
| Probes pointed to `/` on port `http` | `/` needs a login (302); the real probe paths are `/shopflow/isalive` and `/shopflow/health` |
| `hpa.yaml` targeted `kind: Deployment` | The HPA would scale nothing |
| No security context, no resources | Runs without limits; the HPA cannot calculate CPU % without requests |
| Service account token mounted | Not needed: ShopFlow never calls the Kubernetes API |

---

## 2. What the chart looks like now

```
shopflow-test-helm-chart/
├── Chart.yaml                 UPDATED  version 0.4.0, description, kubeVersion
├── values.yaml                REWRITTEN safe defaults for any cluster
├── values-local.yaml          NEW      kind: Traefik Ingress, sticky cookie
├── values-aks.yaml            NEW      AKS: own StorageClass (Azure Disk), HPA
├── .helmignore                unchanged
└── templates/
    ├── _helpers.tpl           UPDATED  + image, appVersion, headless name, storage, probe, validation helpers
    ├── statefulset.yaml       REWRITTEN (was StatefulSet.yaml)
    ├── service.yaml           UPDATED  NodePort -> ClusterIP (NodePort still possible)
    ├── headless-service.yaml  NEW      clusterIP: None, stable pod DNS
    ├── configmap.yaml         NEW      app settings as environment variables
    ├── ingress.yaml           UPDATED  catch-all "/" route, pathType default
    ├── hpa.yaml               UPDATED  targets the StatefulSet
    ├── serviceaccount.yaml    UPDATED  token not mounted
    ├── storage-class.yaml     NEW      AKS dynamic provisioning (Azure Disk CSI)
    └── NOTES.txt              REWRITTEN ShopFlow-specific instructions
```

Why `StatefulSet.yaml` became `statefulset.yaml`: the Helm convention is lowercase, dash-separated
file names (`headless-service.yaml`, `storage-class.yaml`). The file name does not affect Kubernetes.

---

## 3. File-by-file changes and the reason for each

### Chart.yaml
- `version: 0.4.0`: the **chart** version goes up whenever templates or values change.
- `appVersion: "1.0.0"`: the **application** version; used as the image tag when `image.tag` is empty.
- `kubeVersion: ">=1.32.0-0"`: this is a **minimum**, so 1.35 or 1.38 is fine too. The StatefulSet PVC retention
  policy became stable (GA) in 1.32.

### values.yaml (rewritten), values-local.yaml and values-aks.yaml (new)
One base file with **safe defaults**, and one small file per environment that lists only the differences.

| Setting | values.yaml (default) | values-local.yaml (kind) | values-aks.yaml (AKS) |
|---|---|---|---|
| StorageClass used | cluster default | cluster default (`standard`) | the chart's own |
| `storage.storageClass.create` | false | false | **true** (Azure Disk) |
| Ingress | off | **on**, class `traefik` | off (decided in Phase 3) |
| Sticky cookie | none | **Traefik Service annotations** | Phase 3 |
| HPA | off | off | **on**, 2 to 4 pods |

Install = `helm install shopflow ./shopflow-test-helm-chart -f <env file>`. Later files win.

Other important values:
- `image.repository` without the tag, `image.tag: ""`. The pipeline sets the tag.
- `nameOverride: "shopflow"`: resources are called `shopflow`, `shopflow-0`, `shopflow-headless`
  instead of `shopflow-shopflow-test-helm-chart-0`. A release called `shopflow-blue` gives `shopflow-blue-0`.
- `app.*`: settings that become environment variables through the ConfigMap.
- `probes.*`: exactly the structure in PROJECT_PLAN.md (`special`, `withPayload`, `writeToLog`).
  The `probe` helper translates it into a real Kubernetes probe.
- `podSecurityContext` / `securityContext`: user 10001 (from the Dockerfile), `fsGroup: 10001`
  (plan item 3: PVC permissions), read-only root filesystem, all Linux capabilities dropped.
- `resources`: requests 250m CPU / 512Mi, limits 1 CPU / 512Mi. Memory request = limit because the JVM
  sizes its heap from the limit (`MaxRAMPercentage=75`). Startup measured 34s at 0.25 core,
  so the CPU limit is 1 core.

### _helpers.tpl
Kept the `helm create` helpers (`name`, `fullname`, `chart`, `labels`, `selectorLabels`,
`serviceAccountName`) and added:

| Helper | Why |
|---|---|
| `appVersion` | `image.tag` or Chart `appVersion`: one place, used by image and version label |
| `image` | builds `repo:tag`; `required` if empty; `fail` if a tag is written inside the repository (your original bug) |
| `headlessServiceName` | `<fullname>-headless`, used by the StatefulSet and the Service |
| `storageClassName` | the chart's own class, or empty for the cluster default |
| `probe` | translates the PROJECT_PLAN probe structure into `httpGet` / `tcpSocket` |
| `validateValues` | stops the install with a clear error for wrong combinations |

`validateValues` stops the install when:
- the HPA is on but `resources.requests.cpu` is missing

### statefulset.yaml
- `serviceName: shopflow-headless`: links the StatefulSet to the headless Service (stable DNS names).
- `podManagementPolicy: Parallel`: both pods start together. ShopFlow pods do not depend on each other,
  so waiting for pod-0 first (OrderedReady) would only slow installs and scale-ups.
- `persistentVolumeClaimRetentionPolicy: Retain`: PVCs (audit history) survive scale-down and delete.
- `checksum/config` annotation: a hash of the rendered ConfigMap. When a setting changes, the hash
  changes, the pod template changes, and Kubernetes rolls the pods. Without it, pods keep old env values.
- Ports `http` 8080 and `management` 8081. `MANAGEMENT_SERVER_PORT=8081` moves `/actuator` off the
  public port (plan item 2). Tested: `/actuator/health` gives 404 on 8080 and 200 on 8081.
- `POD_NAME` from the **Downward API** (`metadata.name`), so logs show `shopflow-0` / `shopflow-1`.
- `envFrom: configMapRef`: every ConfigMap key becomes an environment variable.
- Three probes generated by the `probe` helper from your PROJECT_PLAN values.
- `/tmp` emptyDir, because the root filesystem is read-only and Tomcat needs a temp folder.
- `volumeClaimTemplates`: one PVC per pod, named `audit-logs-shopflow-0`, `audit-logs-shopflow-1`.

### service.yaml: NodePort → ClusterIP
The Ingress controller talks to the Service inside the cluster, so it does not need a node port.
NodePort on kind (Docker Desktop) is not reachable from your Mac anyway without extra port mappings.
`nodePort` is still supported if `service.type=NodePort` is set. `service.annotations` carries the
controller-specific sticky-cookie settings.

### headless-service.yaml (new)
`clusterIP: None`. DNS returns pod IPs and creates one name per pod:
`shopflow-0.shopflow-headless.<namespace>.svc.cluster.local`. Needed for the StatefulSet's stable
identity. It also lists the management port, so Prometheus (Phase 4) can scrape each pod by name.

### configmap.yaml (new)
`SERVER_PORT`, `MANAGEMENT_SERVER_PORT`, `APP_ENVIRONMENT`, `DEPLOYMENT_COLOR`,
`SHOPFLOW_MAINTENANCE_ENABLED`, `AUDIT_LOG_PATH`, plus anything in `app.extraConfig`
(range over a dictionary). Maintenance mode becomes `helm upgrade --set app.maintenanceEnabled=true`.

### ingress.yaml: paths
One rule: host `shopflow.local`, path `/`, `pathType: Prefix` → Service `shopflow` port 80.
Why a single catch-all path instead of one path per category:
- ShopFlow already answers unknown paths with its own 404 page (`/jewellery` → 404).
- The Home Appliances upgrade demo needs **no Ingress change**: the new image makes `/home-appliances`
  appear (PROJECT_PLAN open item 1).
- `/actuator` is not exposed because it is on port 8081, which the Service does not have.

### hpa.yaml
`scaleTargetRef.kind: StatefulSet`. When the HPA is on, the template leaves out `replicas` so Helm and
the HPA do not fight over it.

### serviceaccount.yaml
`automountServiceAccountToken: false` (least privilege), also set on the pod.

### storage-class.yaml (new, for AKS)
Renders only when `storage.storageClass.create=true` (values-aks.yaml).
- `provisioner: disk.csi.azure.com`: the Azure Disk CSI driver creates one Azure managed disk per PVC.
- `skuName: StandardSSD_LRS`.
- `reclaimPolicy: Retain`: the disk (audit evidence) is kept when its PVC is deleted.
- `volumeBindingMode: WaitForFirstConsumer`: the disk is created only after the pod is scheduled,
  in the same availability zone as the pod (Azure disks are zonal).
- `allowVolumeExpansion: true`: PVC size can grow later.
- Name `<namespace>-<fullname>-audit-sc`: a StorageClass is cluster-wide, so the name must be unique
  per release (blue and green releases each get their own).

### NOTES.txt
Prints release name, revision, install vs upgrade, image, how to watch pods and PVCs, how to open the shop,
and a sticky-session reminder.

---

## 4. Decisions you should be able to defend in an interview

| Question | Answer |
|---|---|
| Why a StatefulSet for a stateless shop? | Each pod writes its own audit log file and must get the **same** disk back after a restart. A StatefulSet gives stable names (`shopflow-0`) and one PVC per pod that follows that name. A Deployment would share one PVC or lose the link. |
| Why a headless Service **and** a ClusterIP Service? | Headless = stable per-pod DNS (required by the StatefulSet, used for per-pod scraping). ClusterIP = one load-balanced entry point for users through the Ingress. |
| Why sticky sessions? | The cart is in each pod's memory. Tested with 2 pods: with the cookie the cart showed 10/10 times; without it 5/10 requests lost the cart. |
| Why is /actuator safe with a catch-all Ingress? | It lives on port 8081 (`MANAGEMENT_SERVER_PORT`), which only the headless Service lists. The Ingress → ClusterIP Service path only reaches 8080. The route checks in section 7.6 prove it. |
| Why no PV or PVC files? | The StatefulSet creates one PVC per pod and the StorageClass creates the PV. The same flow works on kind (`standard`, a folder) and on AKS (an Azure disk). |
| Why Retain? | Audit logs are evidence. `helm uninstall` and scale-down keep the PVCs. On AKS the disk also stays if a PVC is deleted; on kind, deleting the PVC deletes the folder. |
| Why the ConfigMap checksum annotation? | Pods read env vars only at start. The checksum forces a rolling restart when settings change. |
| Why `fail` / `required` in templates? | Mistakes are caught at `helm template` / `helm install` time with a clear message, before anything reaches the cluster. |
| Why Traefik and not ingress-nginx? | The upstream ingress-nginx project was retired (no releases or security fixes after March 2026). Traefik is maintained and supports both Ingress and Gateway API. |

---

## 5. What was tested (on a temporary kind cluster, then deleted)

A throwaway cluster `shopflow-verify` (1 control-plane + 1 worker, Kubernetes 1.35, Helm 4.3,
Traefik chart 43.4.0) was used, so your `k8s-cluster` was not touched.

| Test | Result |
|---|---|
| `helm lint --strict` with each values file | pass |
| Guards: static on AKS, tag in repository, empty repository, HPA without CPU request, bad mode, bad platform | each stops with its message |
| Install with values-local.yaml | 2/2 pods Ready after ~100s (startup probe waits 60s) |
| PV/PVC | `audit-logs-shopflow-0` → `default-shopflow-audit-0`, `-1` → `-1`, both Bound |
| `helm test` | 3/3 checks pass |
| Through Traefik: `/ /electronics /grocery /clothing /credits` | 200 (with demo cookie) |
| `/jewellery`, `/home-appliances`, `/actuator/health`, `/actuator/prometheus` | 404 |
| Without login | 302 to `/login` |
| Sticky cookie | `shopflow_route` set; cart 10/10 with cookie, 5/10 lost without |
| Delete `shopflow-0` | new pod reattached `audit-logs-shopflow-0`, audit line count unchanged |
| Security | runs as uid 10001; writing to `/` fails (read-only) |
| `helm upgrade --set app.maintenanceEnabled=true` | checksum changed, pods rolled, shop 503, `/shopflow/health` 200 |
| Dynamic mode + chart StorageClass (kind's local-path provisioner standing in for Azure Disk) | StorageClass created, PV created automatically with Retain |
| `helm uninstall` | dynamic: PVC + PV kept; static: Helm-made PV/PVC removed (folder stays on node) |

### Chart 0.4.0, one storage flow, tested on 2026-12-26 (temporary kind cluster, Kubernetes 1.35, then deleted)

| Test | Result |
|---|---|
| `helm lint --strict`, local and AKS values | pass |
| Install with values-local.yaml | 2/2 pods Ready after about 65 s, no init container |
| Storage | 2 PVCs Bound with class `standard`; the PVs were made automatically |
| Through Traefik | shop pages 200, `/books` and `/actuator/health` 404, cart 10/10 with the sticky cookie |
| `helm uninstall`, then install again | PVCs kept; the same audit lines were still there (3 and 2) |
| `helm package` | the `.tgz` renders the same YAML as the folder |

The two tables around this one are the results of older chart versions, which still had `pv.yaml` and `pvc.yaml`.

### Chart 0.3.0, tested again on 2026-12-26 (temporary kind cluster, Kubernetes 1.35, then deleted)

| Test | Result |
|---|---|
| `helm lint --strict`, local and AKS values | pass |
| Install with values-local.yaml | 2/2 pods Ready, PVCs Bound |
| Shop pages through Traefik | 200; unknown pages and `/actuator` 404; without login 302 |
| Cart, 10 requests | with sticky cookie 10/10 correct; without it 5 of 10 lost the cart |
| Delete `shopflow-0` | audit log kept (4 lines before, 4 after) |
| Maintenance on | every page 503, both probe addresses 200; `helm rollback` switches it off |
| Headless DNS | `shopflow-0.shopflow-headless…` gives the pod's own IP |
| AKS values, `--dry-run=server` on kind | all objects accepted (not a real AKS test) |
| `helm package` | the `.tgz` renders the same YAML as the folder |

Not tested: the AKS values against a real AKS cluster (Phase 3, costs money), HPA scaling (needs
metrics-server), and TLS.

---

## 6. Install the ingress controller (Traefik)

### 6.1 On your kind cluster

An **Ingress** is only a set of routing rules. An **ingress controller** is the program (a pod) that reads
those rules and actually forwards the traffic. Without a controller, an Ingress does nothing.

**Why Traefik:** the popular ingress-nginx project was retired by the Kubernetes community: best-effort
maintenance ended in March 2026, and there are no more releases or security fixes. Microsoft also time-limited
the AKS NGINX application-routing add-on (support until November 2026) and recommends the Gateway API
for new work. Traefik is maintained and understands both Ingress and Gateway API. Check these sources before
Phase 3, because the AKS side may have changed since:
[Kubernetes blog: Ingress NGINX retirement](https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/),
[AKS blog: Application Routing and Ingress-NGINX](https://blog.aks.azure.com/2025/11/13/ingress-nginx-update),
[Microsoft Learn: Application routing with Gateway API](https://learn.microsoft.com/azure/aks/app-routing-gateway-api).

**Your kind cluster has no host port mappings** (checked: only the API port is published), so a
LoadBalancer or hostPort controller cannot be reached from the Mac. The simplest way without rebuilding
the cluster: Traefik Service type `ClusterIP` + `kubectl port-forward`.

```bash
kubectl config use-context kind-k8s-cluster
```

```bash
helm repo add traefik https://traefik.github.io/charts
helm repo update
```

`--version` pins the chart, so the install is repeatable. `service.spec.type=ClusterIP` because a
LoadBalancer IP would stay `<pending>` on kind.

```bash
helm install traefik traefik/traefik --version 43.4.0 -n traefik --create-namespace --set service.spec.type=ClusterIP --wait
```

Check: an IngressClass called `traefik` must exist, and the pod must be Running.

```bash
kubectl get ingressclass
kubectl get pods,svc -n traefik
```

**Alternative (later, optional):** recreate kind with `extraPortMappings` (host 80/443 → node) and the
`ingress-ready=true` label, so you can browse `http://shopflow.local` without port-forward.
This **deletes the whole cluster**, including the existing `mypostgress` data in `default`, so only do it
if you are happy to lose that. See the [kind ingress guide](https://kind.sigs.k8s.io/docs/user/ingress/).

### 6.2 On AKS (Phase 3, not tested yet)

It is the same Helm chart. The difference is the Service type: on AKS you keep `LoadBalancer` (the Traefik default),
and Azure gives Traefik a **public IP address**.

**This costs money** (cluster nodes, load balancer, public IP) **and opens Traefik to the internet.** Do it only after the
AKS cluster is approved.

1. Point kubectl at the AKS cluster, and check the name before you continue:

```bash
az aks get-credentials --resource-group <resource-group> --name <aks-cluster>
kubectl config current-context
```

2. Install Traefik with two pods, so one can fail:

```bash
helm install traefik traefik/traefik --version 43.4.0 -n traefik --create-namespace --set deployment.replicas=2 --wait
```

3. Wait until `EXTERNAL-IP` shows an address:

```bash
kubectl get svc traefik -n traefik --watch
```

4. Create a DNS record for your host name that points to that IP.
5. In the ShopFlow AKS values, set `ingress.enabled: true`, `className: traefik`, your host name, a TLS secret, and the
   four sticky-cookie annotations from `values-local.yaml`. Traefik reads the same annotations on AKS.

For a private shop, add this so Azure gives an internal IP instead of a public one:
`--set-string 'service.annotations.service\.beta\.kubernetes\.io/azure-load-balancer-internal=true'`

---

## 7. Test the chart on your local kind cluster, step by step

Run from the repository root. Use a dedicated namespace `shopflow` to keep it apart from your other work.

### 7.1 Put the image inside kind
kind nodes cannot see Docker Desktop's images; `kind load` copies the image into the nodes.
(If the image is missing, build it first: see [docs/LOCAL_TESTING.md](../LOCAL_TESTING.md), then
`docker tag shopflow:1.0.0 ghcr.io/jrthaker24/shopflow:1.0.0`.)

```bash
kind load docker-image ghcr.io/jrthaker24/shopflow:1.0.0 --name k8s-cluster
```

### 7.2 Check the chart without installing
`lint` finds chart mistakes; `template` shows the final YAML; `--dry-run=server` also asks the API server to
validate every object, without creating anything.

```bash
helm lint ./shopflow-test-helm-chart -f ./shopflow-test-helm-chart/values-local.yaml
```

```bash
helm template shopflow ./shopflow-test-helm-chart -f ./shopflow-test-helm-chart/values-local.yaml -n shopflow | less
```

```bash
helm install shopflow ./shopflow-test-helm-chart -f ./shopflow-test-helm-chart/values-local.yaml -n shopflow --create-namespace --dry-run=server
```

See a guard work (this must fail with a message about `resources.requests.cpu`):

```bash
helm template shopflow ./shopflow-test-helm-chart -f ./shopflow-test-helm-chart/values-aks.yaml --set resources.requests.cpu=null
```

### 7.3 Install
`--wait` (Helm 4: the "watcher" strategy) waits until the pods are Ready. The startup probe waits 60s first,
so it takes about 2 minutes.

```bash
helm install shopflow ./shopflow-test-helm-chart -f ./shopflow-test-helm-chart/values-local.yaml -n shopflow --create-namespace --wait --timeout 6m
```

```bash
kubectl get sts,pods,pvc,svc,ingress -n shopflow
kubectl get pv | grep shopflow
```

Expected: `shopflow-0` and `shopflow-1` Running 1/1; PVCs `audit-logs-shopflow-0/1` Bound to PVs
named `pvc-<random id>` with StorageClass `standard`; Services `shopflow` (ClusterIP) and `shopflow-headless` (None).

### 7.4 Read the install notes again

Prints the same help text you saw after the install, with every helper's result:

```bash
helm get notes shopflow -n shopflow
```

### 7.5 Reach the shop through Traefik
Add the host name once (needs your Mac password):

```bash
echo "127.0.0.1 shopflow.local" | sudo tee -a /etc/hosts
```

Keep this running in its own terminal (it forwards Mac port 8088 to Traefik port 80):

```bash
kubectl port-forward -n traefik svc/traefik 8088:80
```

Open `http://shopflow.local:8088` in the browser and log in with any name.

### 7.6 Test the routes
Each should print 200:

```bash
for p in / /electronics /grocery /clothing /credits; do curl -s -b shopflow_user=asha -o /dev/null -w "$p -> %{http_code}\n" http://shopflow.local:8088$p; done
```

Each should print 404 (`/actuator` is closed because it is on port 8081):

```bash
for p in /jewellery /home-appliances /actuator/health /actuator/prometheus; do curl -s -o /dev/null -w "$p -> %{http_code}\n" http://shopflow.local:8088$p; done
```

The sticky cookie from Traefik (`shopflow_route`):

```bash
curl -s -D - -o /dev/null -b shopflow_user=asha http://shopflow.local:8088/grocery | grep -i set-cookie
```

### 7.7 Prove sticky sessions matter
Log in, add to cart, then read the cart 10 times with and without the Traefik cookie.

```bash
rm -f /tmp/sf.txt
curl -s -o /dev/null -c /tmp/sf.txt -b /tmp/sf.txt -d userName=asha -d password=demo http://shopflow.local:8088/login
curl -s -o /dev/null -c /tmp/sf.txt -b /tmp/sf.txt -d productId=GRO-101 -d quantity=2 http://shopflow.local:8088/cart/items
```

With the cookie, every line shows `2` (two matches for the product in the cart page):

```bash
for i in $(seq 10); do curl -s -b /tmp/sf.txt http://shopflow.local:8088/cart | grep -c GRO-101; done | sort | uniq -c
```

Without it, about half show `0` (the request went to the other pod):

```bash
grep -v shopflow_route /tmp/sf.txt > /tmp/sf-nosticky.txt
for i in $(seq 10); do curl -s -b /tmp/sf-nosticky.txt http://shopflow.local:8088/cart | grep -c GRO-101; done | sort | uniq -c
```

### 7.8 Prove each pod keeps its own audit file

```bash
kubectl exec -n shopflow shopflow-0 -c shopflow -- wc -l /var/log/shopflow/audit.log
kubectl exec -n shopflow shopflow-1 -c shopflow -- wc -l /var/log/shopflow/audit.log
```

Delete pod 0. The StatefulSet recreates it with the same name and the same PVC:

```bash
kubectl delete pod shopflow-0 -n shopflow
kubectl wait --for=condition=Ready pod/shopflow-0 -n shopflow --timeout=200s
kubectl exec -n shopflow shopflow-0 -c shopflow -- wc -l /var/log/shopflow/audit.log
```

The count is the same as before. Where the files really are (folders inside the kind worker container, made by the StorageClass):

```bash
docker exec k8s-cluster-worker sh -c 'ls -d /var/local-path-provisioner/*shopflow*'
```

### 7.9 Prove stable DNS names (headless Service)

```bash
kubectl run dns-test -n shopflow --rm -it --image=busybox:1.37 --restart=Never -- nslookup shopflow-0.shopflow-headless
```

### 7.10 Logs with pod name

```bash
kubectl logs -n shopflow shopflow-1 | grep '"eventType"' | tail -3
```

### 7.11 Upgrade, history, rollback
Turn on maintenance mode. The ConfigMap checksum changes, so the pods restart with the new value:

```bash
helm upgrade shopflow ./shopflow-test-helm-chart -f ./shopflow-test-helm-chart/values-local.yaml -n shopflow --set app.maintenanceEnabled=true --wait --timeout 8m
```

The shop gives 503 while the readiness address stays 200 (so Kubernetes does not restart the pods):

```bash
curl -s -b shopflow_user=asha -o /dev/null -w "%{http_code}\n" http://shopflow.local:8088/
curl -s -o /dev/null -w "%{http_code}\n" http://shopflow.local:8088/shopflow/health
```

Go back to revision 1:

```bash
helm history shopflow -n shopflow
helm rollback shopflow 1 -n shopflow --wait
```

### 7.12 See the storage flow
The PVC shows the class `standard`, and the PV was made automatically:

```bash
kubectl get storageclass
kubectl get pvc -n shopflow
kubectl get pv | grep shopflow
```

### 7.13 Clean up
Uninstall removes the pods but **keeps the PVCs** on purpose, so the audit logs are still there if you install again:

```bash
helm uninstall shopflow -n shopflow
```

Only when you no longer need the logs. On kind this **deletes the log files for good**:

```bash
kubectl delete pvc -n shopflow -l app.kubernetes.io/instance=shopflow
```

Traefik, when you no longer need it:

```bash
helm uninstall traefik -n traefik
```

### Common problems

| Symptom | Cause / fix |
|---|---|
| Pod `ErrImageNeverPull` / `ImagePullBackOff` | Image not in kind: run step 7.1 again |
| Pod `Pending`, PVC `Pending` | `kubectl describe pvc -n shopflow`; check that `kubectl get storageclass` shows one marked `(default)` |
| Pod `CrashLoopBackOff` with "Permission denied" on audit.log | The app user cannot write to the volume: check `fsGroup: 10001` is in `podSecurityContext` |
| Pods Running but 0/1 for over a minute | Normal: startup probe waits 60s. `kubectl describe pod` shows probe results |
| `curl` gives 404 for every path | Wrong host: use `shopflow.local`, not `localhost` (Ingress matches on host) |
| `curl` connection refused | The port-forward terminal (step 7.5) stopped |
| `helm upgrade` fails with "updates to statefulset spec ... forbidden" | You changed `volumeClaimTemplates`, `podManagementPolicy` or the selector. Uninstall and install again |

---

## 8. Next: presentation and Azure DevOps (not done yet, waits for your request)

These are the open points for Phase 3. Nothing below has been created.

**Chart polish for the presentation**
- Rename the chart from `shopflow-test-helm-chart` to `shopflow` (folder, `name:` in Chart.yaml, helper prefixes).
- Add `values.schema.json` so Helm validates value types (for example `replicaCount` must be an integer).
- Faster probe timings for demos (suggestions are in [docs/LOCAL_TESTING.md](../LOCAL_TESTING.md)).

**Azure DevOps pipeline outline**
1. Build and test the image on an amd64 agent (AKS nodes are amd64; images built on this Mac are arm64).
2. Push the image to ACR with an immutable tag (for example `1.0.0-<build id>`), never only `latest`.
3. `helm lint` and `helm template` with `values-aks.yaml` (also runs the `fail` guards).
4. `helm package` and `helm push` the chart to ACR as an OCI artifact.
5. `helm upgrade --install shopflow-<color> ... -f values-aks.yaml --set image.repository=<acr>.azurecr.io/shopflow --set image.tag=<tag> --set app.deploymentColor=<color> --wait --rollback-on-failure`
   (Helm 4 renamed `--atomic` to `--rollback-on-failure`).
6. Smoke test with `curl`, then switch traffic to the new color.

**Decisions needed in Phase 3**
- AKS routing: Traefik Ingress, the same as local (see 6.2).
- Blue/green: which Helm release owns the route, so deploying the inactive color does not move traffic
  (PROJECT_PLAN open item 5).
- StorageClass: the chart creates one per release, which needs cluster-level rights for the pipeline identity.
  Alternative: the platform team creates it once and the chart uses `storage.storageClass.create=false`
  with `storage.storageClassName=<name>`.
- Cost: each pod gets its own Azure managed disk, and `Retain` keeps disks after uninstall. Disks need
  cleaning up, and they cost money until then.
