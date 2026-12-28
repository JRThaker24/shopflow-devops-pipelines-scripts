# Your Helm questions, answered with examples

> **Chart 0.4.0 update:** you chose dynamic storage for kind and AKS. `pv.yaml`, `pvc.yaml`, the init container and three
> helpers are gone. Sections 3, 9 and 17 are short now and keep only what is useful in an interview.

Every output below is a real result. "Tested" means it was tried on a temporary kind cluster on 2026-12-26.

**Contents**

- [0. Three rules to read any template](#0-three-rules-to-read-any-template)
- Helpers: [1 fullname](#1-fullname-and-why-three-end) · [2 storageClassName](#2-storageclassname) · [3 PVC names](#3-pvc-names) · [4 probe](#4-probe) · [5 HPA check](#5-the-autoscaling-check) · [6 trunc, %q, printf](#6-trunc-trimsuffix-q-and-printf)
- StatefulSet: [7 checksum](#7-checksumconfig) · [8 securityContext](#8-securitycontext) · [9 init container](#9-the-init-container-removed) · [10 management port](#10-the-management-port-8081) · [11 env and envFrom](#11-env-and-envfrom) · [12 volumes and /tmp](#12-volumes-and-tmp) · [13 volumeClaimTemplates](#13-volumeclaimtemplates-local-and-aks)
- Routing: [14 Ingress tls](#14-the-ingress-tls-block) · [15 one path, 404 and 503](#15-one-path-for-every-page-404-and-503) · [16 sticky cookie](#16-the-sticky-cookie-annotations)
- Storage and settings: [17 manual PV and PVC](#17-manual-pv-and-pvc-removed) · [18 ConfigMap](#18-the-configmap-values)
- [19 Keep or remove?](#19-keep-or-remove) · [20 Kubernetes 1.32 or 1.38?](#20-why-kubernetes-132-and-not-138) · [21 Install Traefik and test](#21-install-traefik-and-test-locally)

---

## 0. Three rules to read any template

**Rule 1. Helm is a text machine.** It reads the template from top to bottom, replaces every `{{ }}` with text, and only
then is the result read as YAML.

**Rule 2. A dash eats empty space.**

| You write | What it eats |
|---|---|
| `{{- x }}` | spaces and new lines **before** it |
| `{{ x -}}` | spaces and new lines **after** it |
| `{{- x -}}` | both sides |

In a helper, the dashes stop the `if` and `else` lines from leaving empty lines in the output.

**Rule 3. Every block that opens must close.** `define`, `if`, `with` and `range` each need one `{{- end }}`.
`else` and `else if` need none, because they belong to their `if`.

The spaces **inside a helper** are only for human eyes. The real YAML indentation comes from `nindent N` where the helper is used.

---

# Helpers (`_helpers.tpl`)

## 1. `fullname`, and why three `end`

Same code, indented so you can see the boxes:

```
{{- define "...fullname" -}}                          ┐ box 1: define
  {{- if .Values.fullnameOverride }}                  │ ┐ box 2: outer if
    use fullnameOverride                              │ │
  {{- else }}                                         │ │
    {{- $name := default .Chart.Name .Values.nameOverride }}
    {{- if contains $name .Release.Name }}            │ │ ┐ box 3: inner if
      use the release name                            │ │ │
    {{- else }}                                       │ │ │
      use release name + "-" + $name                  │ │ │
    {{- end }}                                        │ │ ┘ closes the inner if
  {{- end }}                                          │ ┘ closes the outer if
{{- end }}                                            ┘ closes the define
```

**Three boxes opened, so three `end`.** The last opened is the first closed, like brackets: `( ( ( ) ) )`.

**What each line asks**

| Line | Question | With our values |
|---|---|---|
| `if .Values.fullnameOverride` | Did someone force a full name? | `""` is empty, so no |
| `$name := default .Chart.Name .Values.nameOverride` | Which short name? `nameOverride`, or the chart name if empty | `shopflow` |
| `contains $name .Release.Name` | Is `shopflow` already inside the release name? | see below |
| `printf "%s-%s"` | If not, join both | `demo-shopflow` |

**Real results**

| Command | Name | Path taken |
|---|---|---|
| `helm install shopflow .` | `shopflow` | release name already contains it |
| `helm install shopflow-blue .` | `shopflow-blue` | release name already contains it |
| `helm install demo .` | `demo-shopflow` | joined |
| `helm install demo . --set fullnameOverride=myshop` | `myshop` | forced |

**Mental model:** "Forced name? Use it. Already in the release name? Do not repeat it. Otherwise join them."

## 2. `storageClassName`

One `if` with two roads, so **two** `end`: one for the `if`, one for the `define`.

| Road | Condition | Result |
|---|---|---|
| AKS | `storageClass.create: true` | `shopflow-shopflow-audit-sc` |
| kind | `storageClass.create: false` | `storage.storageClassName`; it is `""`, which means "cluster default" (`standard` on kind) |

The long line, from the inside out:

```
default (printf "%s-%s-audit-sc" NAMESPACE FULLNAME)  .Values.storage.storageClass.name  | trunc 63 | trimSuffix "-"
        └── 1. build a backup name ───────────────┘   └── 2. use this if it is not empty    └── 3. keep it legal
```

`default BACKUP VALUE` means "use VALUE; if it is empty, use BACKUP".

**Why `-}}` on every line here?** When no class is chosen, the result must be **completely empty**. A leftover new line
would count as text, and the StatefulSet would print a broken `storageClassName:` line.

## 3. PVC names

The old `pvcName` helper is gone. Kubernetes builds the name itself, always with the same rule:

```
<claim template name>-<StatefulSet name>-<pod number>
     audit-logs      -     shopflow     -     0        =  audit-logs-shopflow-0
```

The number is why pod 0 always gets **its own** disk back after a restart.

**Still a good interview topic:** a helper accepts only **one** input. To pass two, pack them into one box with `dict`:
`include "x" (dict "root" $ "number" 1)`. Inside the helper you read `.root` and `.number`.

## 4. `probe`

The input is one probe from `values.yaml`, so here `.` means, for example, `.Values.probes.liveness`.

| Step | Code | Meaning | Liveness |
|---|---|---|---|
| 1 | `$type := default "httpGet" .probeType` | type, or `httpGet` if missing | `httpGet` |
| 2 | `$path := "/"` | start with a backup path | `/` |
| 3 | `with .special` | step inside `special`, if it exists | `.` is now `special` |
| 4 | `if .enabled` then `$path = .path` | replace the backup path | `/shopflow/isalive` |
| 5 | two `end` | leave the `if`, then the `with` | `.` is the probe again |
| 6 | `if eq $type "tcpSocket"` … `else` | print one of two shapes | the `httpGet` shape |
| 7 | last lines | print the timings | `60`, `20`, `5`, `1`, `20` |

**`:=` or `=`?** `:=` **creates** a variable, `=` **changes** it. With `:=` in step 4, the new path would be lost at `end`.

**Why does `{{- end }}` before `initialDelaySeconds` have no right dash?** We need that new line. With `-}}`, the output
would become `port: 8080initialDelaySeconds: 60`, which is broken.

**Output:** the helper starts at column 0, and `nindent 12` in `statefulset.yaml` moves every line 12 spaces to the right.

```yaml
          livenessProbe:
            httpGet:
              path: /shopflow/isalive
              port: 8080
            initialDelaySeconds: 60
```

With `probeType: tcpSocket` you get `tcpSocket:` and `port: 8080`, with no path. TCP only asks "is the port open?".

## 5. The autoscaling check

```
if and  .Values.autoscaling.enabled   (not (dig "requests" "cpu" "" (.Values.resources | default dict)))
        └─ is the HPA on?              └─ is the CPU request missing?
```

Read the brackets from the inside out:

| Part | Meaning |
|---|---|
| `.Values.resources \| default dict` | the resources, or an empty map if there are none |
| `dig "requests" "cpu" "" MAP` | walk to `requests`, then `cpu`; give `""` if any step is missing, instead of an error |
| `not (…)` | true when that result is empty |
| `and A B` | true only when both are true |
| `fail "…"` | stop Helm and show this message |

| HPA | CPU request | Result |
|---|---|---|
| off | any | continue |
| on | `250m` | continue |
| on | missing | **stops with the message** |

**Why?** The HPA works with a percentage: used CPU ÷ requested CPU. With no request there is nothing to divide by.

The last `{{- end }}` closes the `define` of `validateValues`. The one before it closes this `if`.

## 6. `trunc`, `trimSuffix`, `%q` and `printf`

### `| trunc 63 | trimSuffix "-"`

`|` sends the left result into the next function. `trunc 63` keeps the first 63 characters. `trimSuffix "-"` removes one
`-` at the end. Kubernetes allows 63 characters in many names and labels, and they must not end with `-`.

Small numbers make it easy to see:

| Code | Result | Why |
|---|---|---|
| `"shopflow" \| trunc 63` | `shopflow` | already short, nothing changes |
| `"shopflow-blue" \| trunc 5` | `shopf` | cut at 5 |
| `"shopflow-blue" \| trunc 9` | `shopflow-` | ends with `-`: not allowed |
| `"shopflow-blue" \| trunc 9 \| trimSuffix "-"` | `shopflow` | fixed |
| `"shop--" \| trimSuffix "-"` | `shop-` | removes only **one** dash |

**Mental model:** scissors first, then clean the edge.

### `%q`: put quotes around the text

| Code | Result |
|---|---|
| `printf "%s" "aks"` | `aks` |
| `printf "%q" "aks"` | `"aks"` |
| `printf "%q" ""` | `""` |
| `printf "%q" "aks "` | `"aks "` |

We use it in the image check. In `image.repository "shopflow:1.0.0 " contains a tag` you can **see** the extra space at
the end. With `%s` it would be invisible.

### `printf "%s-%s-%d"`: a form with blanks

`%s` is a blank for text and `%d` is a blank for a whole number. The blanks are filled from left to right.

| Code | Result |
|---|---|
| `printf "%s-%s-%d" "audit-logs" "shopflow" 0` | `audit-logs-shopflow-0` |
| `printf "%s-%s-%d" "audit-logs" "shopflow-blue" 3` | `audit-logs-shopflow-blue-3` |
| `printf "%d" "2"` | `%!d(string=2)` (wrong: `"2"` is text) |
| `printf "%d" (int "2")` | `2` |

The last two rows show why you must turn text into a number with `int` before using `%d`.

---

# StatefulSet

## 7. `checksum/config`

```
include (print $.Template.BasePath "/configmap.yaml") .  |  sha256sum
└── 1. render configmap.yaml as text ─────────────────┘     └── 2. turn the text into a fingerprint
```

**The problem it solves:** a pod reads environment variables **only when it starts**. If you change the ConfigMap, running
pods keep the old values.

**How it helps:** ConfigMap changes → fingerprint changes → pod template changes → Kubernetes restarts the pods.

**Tested, switching maintenance mode on:**

| | With the line | Without the line |
|---|---|---|
| ConfigMap says | `true` | `true` |
| Pod restarted | yes | **no** |
| Value inside the pod | `true` | **`false`** |
| Shop page | 503 | **200, still open** |

**Can you remove it?** Yes, the chart still installs. But then you must run this after every settings change:

```bash
kubectl rollout restart statefulset shopflow -n shopflow
```

**My advice: keep it.** It is one line, and a good interview answer:
*"Pods read environment variables only at start. I put a hash of the ConfigMap on the pod, so changing a setting restarts the pods."*

The block below it, `{{- with .Values.podAnnotations }}`, adds your own annotations. It is `{}` today, so it prints nothing.

## 8. `securityContext`

There are two: one for the **pod**, one for the **container**.

**Pod level**

| Field | Simple meaning |
|---|---|
| `runAsNonRoot: true` | Refuse to start if the user is root |
| `runAsUser: 10001` | Run as user 10001, the same user as in the Dockerfile |
| `runAsGroup: 10001` | Main group of that user |
| `fsGroup: 10001` | **Give the mounted disk to group 10001, so the app can write to it** |
| `fsGroupChangePolicy: OnRootMismatch` | Change the disk's owner only if it is wrong (faster start) |
| `seccompProfile: RuntimeDefault` | Block rare, dangerous Linux system calls |

**Container level**

| Field | Simple meaning |
|---|---|
| `allowPrivilegeEscalation: false` | A process cannot get more rights than it started with |
| `readOnlyRootFilesystem: true` | Nobody can change files inside the container; only mounted folders are writable |
| `capabilities: drop: ALL` | Remove every special Linux power |

**Can it run without them?** On local kind, **yes, tested**. The image already uses user 10001.

**On AKS you need `fsGroup`.** A new Azure disk belongs to root. Without `fsGroup`, user 10001 cannot write `audit.log`, and
ShopFlow stops at startup. (This is known Kubernetes behaviour; not tested on AKS yet.)

**My advice: keep both.** They are plain settings in `values.yaml`, not template logic. Interview answer:
*"The container runs as a normal user with a read-only filesystem and no special rights. fsGroup lets it write to its disk."*

## 9. The init container (removed)

An **init container** runs first, does one job, and stops. Then the main container starts.

**Why the chart had one:** the hand-made PV used a `hostPath` folder. Kubernetes creates that folder as root, and `fsGroup`
does not work on `hostPath`. User 10001 could not write, so the app crashed (tested: `audit.log (Permission denied)`).
The init container changed the owner with `chown`.

**Why it is gone:** the volume is now made by a StorageClass. On kind, the folder is writable for everybody (tested). On AKS,
`fsGroup: 10001` gives the app access to the Azure disk.

The volume was always mounted directly into the main application. The init container only fixed the permission.

**Interview answer:** *"I had an init container for hostPath permissions. I moved to dynamic storage in every environment, so I
could delete it. fsGroup now handles the permission."*

## 10. The management port (8081)

Spring Boot has technical pages under `/actuator`: health and metrics. They are for monitoring, not for customers.

| Port | Who uses it | What is there |
|---|---|---|
| 8080 `http` | customers, through the Ingress | shop pages and the two probe addresses |
| 8081 `management` | Prometheus, inside the cluster | `/actuator/health`, `/actuator/prometheus` |

**The line in `values.yaml`** means: "Set `MANAGEMENT_SERVER_PORT=8081`. Spring Boot then moves `/actuator` from 8080 to
8081. The Ingress sends traffic only to 8080, so the internet cannot open `/actuator`."

**What happens without it? Tested:**

| | `/actuator/prometheus` on the shop port |
|---|---|
| With port 8081 | 404 |
| Without it | **200: every visitor can read your metrics** |

The shop itself works either way. **My advice: keep it.** It costs a few lines and Phase 4 (Prometheus) needs it.

**In the StatefulSet**, `containerPort: 8081` with `name: management` gives the port a name. A Service can then say
`targetPort: management`.

**In the headless Service**, 8081 is listed so Prometheus can later read **each pod by name**, for example
`shopflow-1.shopflow-headless:8081` (tested, it answers). The normal Service lists only port 80 → 8080, so it cannot leak
`/actuator`. The headless Service has no public address and no Ingress.

## 11. `env` and `envFrom`

Two ways to give a container environment variables:

| Block | Gives | From |
|---|---|---|
| `env: POD_NAME` | one variable | Kubernetes: `fieldPath: metadata.name` is the pod's own name |
| `envFrom: configMapRef` | **all** ConfigMap keys at once | `configmap.yaml`, see [section 18](#18-the-configmap-values) |

- **`envFrom`: keep it.** Without it the pod gets none of your settings.
- **`POD_NAME`: you can remove it.** Tested: the logs still show `"podName":"shopflow-0"`, because the app falls back to
  `HOSTNAME`, which Kubernetes sets to the pod name. It stays for now because "Downward API" is a common interview topic.

The `securityContext` block after it is the container-level one from [section 8](#8-securitycontext). `with` prints it only
if it has a value, and `nindent 12` puts its lines 12 spaces in, under `securityContext:` at 10.

## 12. `volumes` and `/tmp`

```yaml
volumes:
  - name: tmp
    emptyDir:
      sizeLimit: 100Mi
```

`emptyDir` is an empty folder that lives as long as the pod. It is mounted at `/tmp`.

**Why?** The container filesystem is read-only, but Tomcat (the web server inside ShopFlow) needs a temporary folder.
**Tested without it:** `Unable to create tempDir … Read-only file system`, and the pod crashes.

So these two belong together: remove `readOnlyRootFilesystem`, and you can remove `/tmp` too.

`extraVolumes` is `[]`, so that block prints nothing. The audit disk is not in this list because
`volumeClaimTemplates` adds it.

## 13. `volumeClaimTemplates`, local and AKS

You were right: the StatefulSet makes the PVC, and the StorageClass makes the PV. It is now the same flow everywhere:

```
Pod shopflow-0 needs PVC "audit-logs-shopflow-0". Does it exist?
│
├─ NO  (first start): StatefulSet creates the PVC ──► StorageClass creates the PV
└─ YES (restart, or reinstall): the pod uses the same PVC again, so its old logs are still there
```

| | kind | AKS |
|---|---|---|
| `storage.storageClass.create` | `false` | `true` |
| StorageClass | `standard`, already in kind | `shopflow-shopflow-audit-sc`, from `storage-class.yaml` |
| Provisioner (the program that makes the storage) | `rancher.io/local-path` | `disk.csi.azure.com` |
| What it makes | a folder on the kind node | an Azure disk |

**The line `storageClassName: {{ . }}`**

```yaml
        {{- with (include "shopflow-test-helm-chart.storageClassName" .) }}
        storageClassName: {{ . }}
        {{- end }}
```

1. `include` runs the helper and gets text, for example `shopflow-shopflow-audit-sc`.
2. `with` asks: is it empty? If yes, skip the block.
3. If not, `.` **becomes that text**, so `{{ . }}` prints it.

| Values | Output |
|---|---|
| AKS | `storageClassName: shopflow-shopflow-audit-sc` |
| kind | no line; Kubernetes uses the default class, `standard` |

---

# Routing

## 14. The Ingress `tls` block

TLS means HTTPS. This block says: "for these host names, use the certificate in this Secret".

| Line | Meaning |
|---|---|
| `if .Values.ingress.tls` | The list is `[]` today, so nothing is printed |
| `range .Values.ingress.tls` | For each certificate; `.` is now one entry |
| `range .hosts` | For each host name in it; `.` is now one name |
| `{{ . \| quote }}` | Print the name in quotes |
| first `end` | Leaves the host loop, so `.secretName` works again |
| second `end`, third `end` | Close the certificate loop, then the `if` |

Values on the left, real output on the right:

```yaml
tls:                              tls:
  - secretName: shopflow-tls        - hosts:
    hosts:                              - "shopflow.local"
      - shopflow.local                secretName: shopflow-tls
```

You need this on AKS, not on your laptop.

## 15. One path for every page, 404 and 503

`path: /` with `pathType: Prefix` means "every address that starts with `/`", which is **everything**. The Ingress does not
know the word "grocery". It passes the full address to the app, and the **app** decides.

```
Browser: http://shopflow.local:8088/grocery
   │
Traefik          "Host is shopflow.local, path starts with / → Service shopflow"
   │
Service          "Send it to one ready pod"
   │
ShopFlow (Java)  /grocery → 200      /books → 404      maintenance on → 503
```

| Case | Who answers | Result (tested) |
|---|---|---|
| `/electronics`, `/grocery`, `/clothing` | ShopFlow | 200 |
| `/jewellery`, `/books` | ShopFlow: "not in my category list" | 404, ShopFlow page |
| Wrong host, for example `localhost` | **Traefik**: no rule matches | 404, plain text `404 page not found` |
| Maintenance on | ShopFlow's `MaintenanceFilter` | 503, maintenance page |

**The mental model:** Traefik is the building's reception. ShopFlow is the office that knows the rooms.

**Switch maintenance on:**

```bash
helm upgrade shopflow ./shopflow-test-helm-chart -f ./shopflow-test-helm-chart/values-local.yaml -n shopflow --set app.maintenanceEnabled=true --wait --timeout 8m
```

What happens: value → ConfigMap → new checksum → pods restart one by one → every page gives 503. The Ingress does not
change; it only passes on the 503 from the app. `/shopflow/isalive` and `/shopflow/health` still give 200 (tested), so
Kubernetes does not restart the pods.

Each pod needs about a minute to start, so for a short time one pod is open and the other is in maintenance.

**Switch it off:** run the same command without `--set app.maintenanceEnabled=true`.

## 16. The sticky-cookie annotations

The cart lives in the memory of **one** pod. If your next click goes to the other pod, your cart looks empty.
A sticky cookie makes Traefik send the same browser to the same pod every time.

| Annotation (short) | Meaning |
|---|---|
| `sticky.cookie: "true"` | Switch it on |
| `sticky.cookie.name: shopflow_route` | The cookie's name |
| `sticky.cookie.httponly: "true"` | JavaScript in the page cannot read it |
| `sticky.cookie.samesite: lax` | Other websites cannot send it with hidden requests |

They are on the **Service**, because Traefik chooses the pod from the Service's list of pods. The real header:
`Set-Cookie: shopflow_route=9db34f790b3eaf7c; Path=/; HttpOnly; SameSite=Lax`

**Tested, 10 cart requests:** with the cookie 10 of 10 correct. Without it, 5 of 10 showed an empty cart.

**Limit to mention in an interview:** if that pod restarts, the cart is lost. A real shop would keep carts in Redis or a database.

---

# Storage and settings

## 17. Manual PV and PVC (removed)

`pv.yaml` and `pvc.yaml` are gone, and so is their `range` loop. You only need the idea for an interview:

| | Static: you write PV and PVC files | Dynamic: a StorageClass |
|---|---|---|
| Who creates the PV | you | the provisioner |
| More pods | you must add PVs first | automatic |
| When to use it | storage that already exists, such as an old NFS share | almost always |

## 18. The ConfigMap values

| Key | What it does in ShopFlow |
|---|---|
| `SERVER_PORT: "8080"` | Port of the shop |
| `MANAGEMENT_SERVER_PORT: "8081"` | Moves `/actuator` to a private port |
| `APP_ENVIRONMENT: "kind"` | Written in every log line, so you know where the log came from |
| `DEPLOYMENT_COLOR: "none"` | Also in the logs; becomes `blue` or `green` in Phase 3 |
| `SHOPFLOW_MAINTENANCE_ENABLED: "false"` | `true` shows the maintenance page with 503 |
| `AUDIT_LOG_PATH: "/var/log/shopflow/audit.log"` | Audit file, on the pod's own disk |
| `SPRING_LIFECYCLE_TIMEOUT_PER_SHUTDOWN_PHASE: "20s"` | On stop, wait up to 20 s to finish open requests. It is less than the pod's 30 s limit, so Kubernetes does not kill the app too early |

**Why quotes?** ConfigMap values must be text. `8080` without quotes is a number, and Kubernetes rejects it.

**Interview answer:** *"The ConfigMap holds non-secret settings. The same image runs everywhere; only the ConfigMap changes.
Passwords would go in a Secret or Azure Key Vault. ShopFlow has none."*

---

# Decisions

## 19. Keep or remove?

| Part | Removed now? | What happens without it | Advice |
|---|---|---|---|
| Topology spread | yes | Zone spreading is not guaranteed | Fine for a demo |
| PodDisruptionBudget | yes | Both pods can stop together during AKS node maintenance | Fine for a demo; know what it is |
| `httproute.yaml` | yes | Nothing. It is the Gateway API version of an Ingress, and you use a Traefik Ingress | Good to remove |
| `helm test` pod | yes | Nothing; use `curl` | Fine |
| Init container, `pv.yaml`, `pvc.yaml` | yes (0.4.0) | Nothing. The StorageClass does this work (tested) | Good to remove |
| `checksum/config` | no | Settings change but pods do not restart (tested) | **Keep** |
| Pod `securityContext` | no | On AKS the app cannot write its log | **Keep** |
| Container `securityContext` + `/tmp` | no | App runs, with less protection | Keep |
| Management port | no | Metrics are public (tested) | **Keep** |
| `POD_NAME` | no | Nothing changes (tested) | Your choice |

**Interview line:** *"I left out a PodDisruptionBudget and topology spread to keep the demo small. In production I would add both."*

## 20. Why Kubernetes 1.32 and not 1.38?

`kubeVersion: ">=1.32.0-0"` is the **minimum**, like "age 18 or older". It is not the version we run.

| Kubernetes | Chart (tested with `helm template --kube-version`) |
|---|---|
| 1.31 | refused |
| 1.35 (your kind cluster) | accepted |
| 1.38 | accepted |

- **Why 1.32?** The chart uses `persistentVolumeClaimRetentionPolicy`, which became stable in 1.32.
- **Why not require 1.38?** It was released on [16 December 2026](https://kubernetes.io/blog/2026/12/16/kubernetes-v1-38-release/).
  Your own cluster runs 1.35, so the chart would refuse to install on it.
- **On AKS**, new versions arrive later. Microsoft's calendar planned general availability of 1.38 for about February 2027. Check the
  [AKS version page](https://learn.microsoft.com/azure/aks/supported-kubernetes-versions) before creating the cluster, and
  choose a version it lists as generally available. Do not create a new cluster on 1.32: it is old.

## 21. Install Traefik and test locally

The full steps, with an explanation for each command, are in [HELM_CHART_CHANGES.md](HELM_CHART_CHANGES.md):

| Step | Section |
|---|---|
| Install Traefik on kind | 6.1 |
| Install Traefik on AKS (later; costs money) | 6.2 |
| Load the image, check, install the chart | 7.1 to 7.4 |
| Open the shop, test pages, 404 and sticky cookie | 7.5 to 7.7 |
| Audit log, DNS, maintenance, rollback | 7.8 to 7.11 |
| Clean up | 7.13 |

**Package the chart** (the pipeline will do the same). `target/` is ignored by Git:

```bash
helm package ./shopflow-test-helm-chart --destination target/helm
```

This makes `target/helm/shopflow-test-helm-chart-0.4.0.tgz`, one file with the whole chart. You can install that file
instead of the folder. Tested: both give the same YAML.
