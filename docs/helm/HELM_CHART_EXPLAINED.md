# ShopFlow Helm chart explained: every action, every dot

This guide follows the style of your Udemy course: **Input** (template) → **values** → **Output** (rendered YAML).
All outputs are real: produced with `helm template shopflow ./shopflow-test-helm-chart -f values-local.yaml`
(release name `shopflow`, namespace `default`) unless stated otherwise.

What changed and how to test it: [HELM_CHART_CHANGES.md](HELM_CHART_CHANGES.md)

**Contents**

- Part A: Helm concepts used in this chart (A1 to A14)
- Part B: File-by-file walk-through (B1 to B11)
- Part C: Interview questions with short answers

---

# Part A: Helm concepts used in this chart

## A1. What Helm does when you run `helm install`

```
values.yaml ─┐
-f values-local.yaml ─┤ merged into ONE .Values object
--set key=value ──────┘                   │
                                          ▼
Chart.yaml ──► .Chart        templates/*.yaml ──► Go template engine ──► plain Kubernetes YAML ──► API server
release name, namespace ──► .Release
```

1. Helm **merges the values**. Later sources win:
   `values.yaml` (lowest) → `-f file1` → `-f file2` → `--set` (highest).
   So `values-local.yaml` only needs the differences.
2. Helm **renders** every file in `templates/` (except files starting with `_`) through the Go template engine.
3. Helm **sorts** the resulting objects by kind (StorageClass and ConfigMap before the StatefulSet; Ingress last)
   and sends them to Kubernetes.
4. Helm **records** the release (revision 1, 2, …) so you can `helm history`, `helm rollback`, `helm uninstall`.

`helm template` = steps 1 and 2 only: it prints the YAML. Use it to check every change.

---

## A2. Template Actions and Action Elements

Everything between `{{` and `}}` is a **template action**. Everything outside is copied as plain text.

```yaml
  name: {{ include "shopflow-test-helm-chart.fullname" . }}
  │     │  │       │                                  │ │
  │     │  │       │                                  │ └─ end of action
  │     │  │       │                                  └─── argument: the dot (current context)
  │     │  │       └────────────────────────────────────── argument: template name (a string)
  │     │  └────────────────────────────────────────────── function: include
  │     └───────────────────────────────────────────────── start of action
  └─────────────────────────────────────────────────────── plain text, copied as it is
```

The parts inside an action are the **action elements**:

| Element | Example in this chart | Meaning |
|---|---|---|
| Object path | `.Values.service.port` | read a value |
| Function + arguments | `quote .Values.app.environment` | call a function |
| Pipeline | `.Values.app.environment \| quote` | send the left result into the right function as its **last** argument |
| Variable | `$fullName`, `$i`, `$` | a named value |
| Control keyword | `if`, `else`, `with`, `range`, `define`, `end` | flow control |
| Literal | `"Prefix"`, `63`, `true` | a fixed value |
| Comment | `{{/* ... */}}` | removed from the output |

---

## A3. THE DOT: root object or current context

This is the most important idea in Helm templates. **`.` means "the current context".** What that context is
depends on where you are:

| Where you are | `.` means | `$` means |
|---|---|---|
| Top of any template file | the **root object** (has `.Values`, `.Release`, `.Chart`, `.Template`, `.Capabilities`, `.Files`) | the root object |
| Inside `{{ with X }}` … `{{ end }}` | **X** | still the root object |
| Inside `{{ range X }}` … `{{ end }}` | the **current element** of X | still the root object |
| Inside `{{ define "name" }}` (a named template) | **whatever was passed** to `include "name" <here>` | also what was passed (`$` restarts inside a named template) |

Rule of thumb for this chart:
- `.Values…` works only where `.` is the root. Inside `with`/`range`, use `$.Values…`.
- A named template that needs `.Values` or `.Release` must be called with the root: `include "x" .` (at top level)
  or `include "x" $` (inside `with`/`range`).

Example from `ingress.yaml` (you will see it again in B7):

```yaml
{{- range .Values.ingress.hosts }}       # from here, "." = one host entry {host, paths}
- host: {{ .host | quote }}              # .host = that entry's host
  http:
    paths:
      {{- range .paths }}                # from here, "." = one path entry {path, pathType}
      - path: {{ .path }}
        backend:
          service:
            port:
              number: {{ $.Values.service.port }}   # "." is only a path entry here, so "$" (the root) is needed
      {{- end }}
{{- end }}
```

---

## A4. Built-in objects used in this chart

| Object | Comes from | Example output (release `shopflow`) | Used in |
|---|---|---|---|
| `.Release.Name` | the name you type in `helm install shopflow` | `shopflow` | fullname, selector labels, NOTES |
| `.Release.Namespace` | `-n` flag (default `default`) | `default` | PV names, claimRef, StorageClass name, NOTES |
| `.Release.Service` | always | `Helm` | `app.kubernetes.io/managed-by` label |
| `.Release.Revision` | install = 1, each upgrade +1 | `1` | NOTES |
| `.Release.IsInstall` / `.Release.IsUpgrade` | type of operation | `true` / `false` | NOTES ("new install" or "upgrade") |
| `.Chart.Name` | Chart.yaml `name:` | `shopflow-test-helm-chart` | name, fullname, chart label |
| `.Chart.Version` | Chart.yaml `version:` | `0.4.0` | `helm.sh/chart` label |
| `.Chart.AppVersion` | Chart.yaml `appVersion:` | `1.0.0` | image tag fallback, version label |
| `.Values` | merged values (A1) | – | everywhere |
| `.Template.BasePath` | path of the templates folder | `shopflow-test-helm-chart/templates` | ConfigMap checksum |
| `.Capabilities` | the cluster's Kubernetes version and APIs | – | not used directly here; Helm itself uses the version to check `kubeVersion` in Chart.yaml |

Built-in objects always start with a **capital letter**. Your own values are under `.Values`.

---

## A5. Whitespace control and indentation: `{{-`, `-}}`, `indent`, `nindent`

- `{{-` removes all whitespace **and newlines to the left** of the action.
- `-}}` removes all whitespace **and newlines to the right** of the action.
- `indent N` adds N spaces in front of **every line**.
- `nindent N` = a **newline** first, then `indent N`.

Why the chart always writes `{{- … | nindent N }}`:

```yaml
Input:                                   Output:
  labels:                                  labels:
    {{- include "…labels" . | nindent 4 }}     helm.sh/chart: shopflow-test-helm-chart-0.4.0
                                               app.kubernetes.io/name: shopflow
                                               ...
```

Step by step:
1. `{{-` eats the newline and the 4 spaces before the action, so the action "sticks" to `labels:`.
2. `include` returns several lines with **no** indentation.
3. `nindent 4` adds a newline (so the first label starts on a new line) and indents every line by 4.

**How to pick N:** count the spaces in front of where the first line must start. `labels:` is at 2 spaces,
its children at 4 → `nindent 4`. In the pod template, `labels:` is at 6, children at 8 → `nindent 8`.

The trap: `{{ include … | indent 4 }}` **without** `-` keeps the original 4 spaces **and** adds 4 more → 8 spaces.

---

## A6. Functions and pipelines

A **pipeline** `A | f | g` means `g(f(A))`: the result on the left becomes the **last** argument on the right.

| Function | What it does | Example in this chart |
|---|---|---|
| `quote` | puts `"…"` around a value (makes it a string) | `{{ .Values.app.maintenanceEnabled \| quote }}` → `"false"` |
| `default X Y` | Y if Y is not empty, otherwise X | `default .Chart.AppVersion .Values.image.tag` → `1.0.0` (tag is `""`) |
| `toYaml` | turns a map/list from values into YAML text (keys sorted A→Z) | `toYaml .Values.resources` |
| `indent` / `nindent` | see A5 | `\| nindent 12` |
| `printf` | builds a string from a format | `printf "%s-%s" .Release.Name $name` |
| `trunc 63` | cut to 63 characters (DNS name limit) | fullname |
| `trimSuffix "-"` | remove a trailing `-` (after a cut) | fullname |
| `replace "+" "_"` | replace text | chart label |
| `contains A B` | true if string B contains A | `contains $name .Release.Name` |
| `splitList "/"` / `last` | split into a list / take the last item | image check |
| `int` | convert to integer | `gt (int .Values.replicaCount) 1` (NOTES) |
| `list` / `has` | make a list / is X in the list? | not used here now |
| `dict` | make a dictionary (map) | `.Values.resources \| default dict` (an empty one) |
| `dig` | safely read a nested key with a default | `dig "requests" "cpu" "" (…)` |
| `sha256sum` | hash of a string | ConfigMap checksum |
| `required "msg" X` | stop with "msg" if X is empty | image.repository |
| `fail "msg"` | stop rendering with "msg" | validateValues |
| `include "name" X` | render a named template, **returns a string** (can be piped) | everywhere |
| `print` | join values into a string | `print $.Template.BasePath "/configmap.yaml"` |
| `upper`, `lower` | change case | not used here (course example: `.Release.Service \| quote \| upper`) |

**`quote` vs plain:** ConfigMap values must be strings. `8080` without quotes is a number → Kubernetes rejects
the ConfigMap. `{{ .Values.app.httpPort | quote }}` → `"8080"`.

**`default` with a pipeline:** these two are the same:
```yaml
{{ default "Prefix" .pathType }}
{{ .pathType | default "Prefix" }}     # used in ingress.yaml
```

---

## A7. if / else if / else, with eq, ne, gt, and, or, not

```yaml
{{- if CONDITION }}
  …
{{- else if OTHER }}
  …
{{- else }}
  …
{{- end }}
```

**What counts as "false" (empty):** `false`, `0`, `""` (empty string), `nil` (missing key), empty list `[]`,
empty map `{}`. Everything else is true. So `{{ if .Values.ingress.tls }}` means "if the tls list is not empty".

| Operator | Meaning | In this chart |
|---|---|---|
| `eq A B` | A == B | `eq $type "tcpSocket"` (probe helper) |
| `ne A B` | A != B | not used here now |
| `gt A B` | A > B (same type!) | `gt (int .Values.replicaCount) 1` (NOTES) |
| `and A B` | both true | `and (eq .Values.service.type "NodePort") .Values.service.nodePort` (service.yaml) |
| `or A B` | at least one true | not used here now |
| `not A` | opposite | `if not .Values.autoscaling.enabled` (statefulset.yaml) |

Brackets `( … )` make a function call into one argument: `and (eq …) (not …)`.

Course comparison: the course used `if eq .Values.myapp.env "prod"` → replicas 4, `else if eq … "qa"` → 2,
`else` → 1. The `probe` helper here does the same kind of choice: `if eq $type "tcpSocket"` → tcpSocket,
`else` → httpGet.

---

## A8. `with`: change the dot to one object

`with X` does two things: (1) skips the block if X is empty, (2) sets `.` to X inside the block.

**Access a single object from a dictionary with `with`** (the probes):

```yaml
values.yaml:                      statefulset.yaml:
probes:                           {{- with .Values.probes.startup }}   # "." = the startup map
  startup:                        {{- if .enabled }}                    # .Values.probes.startup.enabled
    enabled: true                 startupProbe:
    port: 8080                      {{- include "…probe" . | nindent 12 }}   # pass only the startup map
    …                             {{- end }}
                                  {{- end }}
```

**Access the root object inside `with`** with `$` (A3 example: `include "…selectorLabels" $`).

**Course pattern used many times: optional block**

```yaml
{{- with .Values.service.annotations }}
annotations:
  {{- toYaml . | nindent 4 }}       # "." = the annotations map
{{- end }}
```
If `service.annotations` is `{}` (empty), the whole `annotations:` key disappears. In values-local.yaml it
has four Traefik keys, so they are printed.

**Trap: `with` and the number 0.** `0` is "empty", so `{{ with .initialDelaySeconds }}` would skip a 0. That is
why the probe helper writes `{{ .initialDelaySeconds | default 0 }}` instead of a `with`.

---

## A9. Variables

```yaml
{{- $fullName := include "shopflow-test-helm-chart.fullname" . -}}   # := creates
{{- $path = .path -}}                                                # =  changes an existing one
```

- A variable lives until the `{{ end }}` of the block where it was created, including nested blocks.
  So `$fullName`, created at the top of ingress.yaml, can be used inside the `range` loops.
- `$` alone is a special variable: the root object (A3).
- Why variables: inside `range`, `.` changes; a variable keeps a value from outside the loop.

---

## A10. `range` with a list

**Form 1: dot becomes each item** (ingress.yaml):
```yaml
{{- range .Values.ingress.hosts }}     # "." = one host map: {host: shopflow.local, paths: [...]}
- host: {{ .host | quote }}
  {{- range .paths }}                  # "." = one path map: {path: /, pathType: Prefix}
  - path: {{ .path }}
  {{- end }}
{{- end }}
```

**Form 2: a variable gets each item** (NOTES.txt, like the course's `$environments` example):
```yaml
{{- range $host := .Values.ingress.hosts }}   # $host = one host map
{{- range .paths }}                           # "." is now a path, but $host still remembers the host
   http://{{ $host.host }}{{ .path }}
{{- end }}
{{- end }}
```
With **one** variable on a list, the variable gets the **item**. With two variables, `range $index, $item := list`,
you get both the number and the item.

---

## A11. `range` with a dictionary

configmap.yaml:
```yaml
values.yaml:                                     Output:
app:                                               SPRING_LIFECYCLE_TIMEOUT_PER_SHUTDOWN_PHASE: "20s"
  extraConfig:
    SPRING_LIFECYCLE_TIMEOUT_PER_SHUTDOWN_PHASE: "20s"

Template:
  {{- range $key, $value := .Values.app.extraConfig }}
  {{ $key }}: {{ $value | quote }}
  {{- end }}
```
For a dictionary, `range $key, $value :=` gives each key and its value. Keys come **sorted A→Z**.
Add `MY_SETTING: "x"` under `extraConfig` and it appears in the ConfigMap with no template change.

---

## A12. Named templates, `_helpers.tpl`, include vs template

- **Declare** with `define`, in a file starting with `_` (Helm does not render it as a manifest):
  ```
  {{- define "shopflow-test-helm-chart.headlessServiceName" -}}
  {{- printf "%s-headless" (include "shopflow-test-helm-chart.fullname" .) | trunc 63 | trimSuffix "-" }}
  {{- end }}
  ```
- **Naming convention:** `<chart name>.<purpose>`. Names are **global**: if two charts (for example a parent and a
  subchart) define the same name, the last one loaded wins, so the chart-name prefix avoids clashes.
- **Call** with `include` (recommended) or `template`:

| | `template "x" .` | `include "x" .` |
|---|---|---|
| Output | written directly | **returned as a string** |
| Pipelines (`\| nindent 4`) | **not possible** | possible |
| Used in this chart | no | yes, always |

- **Pass the scope:** whatever you write after the name becomes `.` inside the template.
  - `include "x" .` at top level → root object
  - `include "x" $` inside `with`/`range` → root object
  - `include "…probe" .Values.probes.liveness` → only that map
  - to pass **two** things, pack them in a `dict`: `include "x" (dict "root" $ "number" 1)` (not used here now)
- **Named template inside a named template** ("template in template"): `headlessServiceName` calls `fullname`;
  `labels` calls `chart` and `selectorLabels`; `image` calls `appVersion`.
- **printf in named templates** (course "resourceName"): `fullname` uses `printf "%s-%s" .Release.Name $name`,
  `storageClassName` uses `printf "%s-%s-audit-sc" …`. `%s` = string, `%d` = whole number, `%q` = quoted string.

---

## A13. Other Helm features used here

| Feature | Where | One-line explanation |
|---|---|---|
| `NOTES.txt` | templates/NOTES.txt | rendered and printed after install/upgrade |
| Template comments | `{{/* */}}`, `{{- /* */ -}}` | never appear in the output |
| Checksum annotation | statefulset.yaml | rolls pods when the ConfigMap changes |
| `required` / `fail` | _helpers.tpl | stop with a clear message |
| Install order by kind | (automatic) | PV/PVC are created before the StatefulSet that uses them |
| Values overlays | values-local.yaml, values-aks.yaml | one chart, many environments |
| `version` vs `appVersion` | Chart.yaml | chart package version vs application (image) version |

## A14. Helm 4 notes (you have Helm 4.3)

- `--wait` now takes a strategy; `--wait` alone = `watcher`. Without `--wait`, Helm does not wait for pods.
- `--atomic` was renamed to `--rollback-on-failure`.
- New installs use Kubernetes **server-side apply**.
- `--dry-run=server` validates against the real API server without creating anything.

---

# Part B: File-by-file walk-through

Legend used in the tables:
- **Dot** = what `.` is at that point (Root = root object).
- **Comes from** = where the value is taken.

## B1. Chart.yaml (no template actions)

```yaml
apiVersion: v2                 # Helm 3/4 chart format
name: shopflow-test-helm-chart # → .Chart.Name
version: 0.4.0                 # → .Chart.Version (chart package version)
appVersion: "1.0.0"            # → .Chart.AppVersion (default image tag)
kubeVersion: ">=1.32.0-0"      # MINIMUM version: Helm refuses older clusters, accepts newer ("-0" also accepts versions with a suffix, such as v1.33.1-eks-1234)
type: application
```

## B2. _helpers.tpl

### name
```
{{- define "shopflow-test-helm-chart.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}
```
| Action | Dot | Comes from | Result |
|---|---|---|---|
| `default .Chart.Name .Values.nameOverride` | what the caller passed (always the root here) | Chart.yaml `name`, values `nameOverride: "shopflow"` | `shopflow` (nameOverride is not empty, so it wins) |
| `\| trunc 63 \| trimSuffix "-"` | – | – | `shopflow` |

### fullname
```
{{- define "shopflow-test-helm-chart.fullname" -}}
{{- if .Values.fullnameOverride }}                     # "" → false → skip
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}   # $name = "shopflow"
{{- if contains $name .Release.Name }}                 # does "shopflow" appear in "shopflow"? yes
{{- .Release.Name | trunc 63 | trimSuffix "-" }}       # → "shopflow"
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}   # e.g. "demo-shopflow"
{{- end }}
{{- end }}
{{- end }}
```
Every `.` here is what the caller passed. All callers pass the root (`.` or `$`), so `.Values` and `.Release` work.
Results: release `shopflow` → `shopflow`; `shopflow-blue` → `shopflow-blue`; `demo` → `demo-shopflow`.

### chart
`printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_"` → `shopflow-test-helm-chart-0.4.0`.
`+` is not allowed in a label value (versions like `1.0.0+build1`), so it becomes `_`.

### appVersion
`default .Chart.AppVersion .Values.image.tag | trunc 63` → tag `""` → `1.0.0`. The pipeline sets `image.tag=1.0.0-abc123` → `1.0.0-abc123`.

### image
```
{{- $repository := required "image.repository is required, …" .Values.image.repository -}}
{{- $lastPart := $repository | splitList "/" | last -}}
{{- if contains ":" $lastPart -}}
{{- fail (printf "image.repository %q contains a tag. …" $repository) -}}
{{- end -}}
{{- printf "%s:%s" $repository (include "shopflow-test-helm-chart.appVersion" .) }}
```
| Step | Value |
|---|---|
| `$repository` | `ghcr.io/jrthaker24/shopflow` (stops with the message if empty) |
| `splitList "/"` | `[ghcr.io jrthaker24 shopflow]` |
| `last` → `$lastPart` | `shopflow` |
| `contains ":" $lastPart` | false → no fail |
| `printf "%s:%s" …` | `ghcr.io/jrthaker24/shopflow:1.0.0` |

Why only the last part? A registry with a port (`localhost:5000/shopflow`) has a `:` that is not a tag. Your
original value `ghcr.io/jrthaker24/shopflow:1.0.0` has `:` in the last part → `fail`. Tested.

### labels and selectorLabels
```
{{- define "shopflow-test-helm-chart.labels" -}}
helm.sh/chart: {{ include "shopflow-test-helm-chart.chart" . }}
{{ include "shopflow-test-helm-chart.selectorLabels" . }}
app.kubernetes.io/version: {{ include "shopflow-test-helm-chart.appVersion" . | quote }}
app.kubernetes.io/part-of: shopflow
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "shopflow-test-helm-chart.selectorLabels" -}}
app.kubernetes.io/name: {{ include "shopflow-test-helm-chart.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}
```
Output:
```yaml
helm.sh/chart: shopflow-test-helm-chart-0.4.0
app.kubernetes.io/name: shopflow           # from selectorLabels
app.kubernetes.io/instance: shopflow       # from selectorLabels (.Release.Name)
app.kubernetes.io/version: "1.0.0"         # quoted: a label value must be a string
app.kubernetes.io/part-of: shopflow
app.kubernetes.io/managed-by: Helm         # .Release.Service
```
- **labels** = all labels, put on every object (metadata).
- **selectorLabels** = only the two labels that never change. They are used in selectors (Service → pods,
  StatefulSet → pods). A StatefulSet selector **cannot be changed** after install, so the
  version must never be in it, otherwise every new version would break `helm upgrade`.
- `{{ include "…selectorLabels" . }}` has **no** `-` and no indent: it sits at column 0 on its own line, which is
  exactly where those labels belong inside this block.

### serviceAccountName
```
{{- if .Values.serviceAccount.create }}                          # true
{{- default (include "shopflow-test-helm-chart.fullname" .) .Values.serviceAccount.name }}   # name "" → fullname "shopflow"
{{- else }}
{{- default "default" .Values.serviceAccount.name }}           # use an existing account, or "default"
{{- end }}
```

### headlessServiceName
`printf "%s-headless" (include "…fullname" .)` → `shopflow-headless`. A named template calling another one.

### storageClassName
```
{{- if .Values.storage.storageClass.create -}}
{{- default (printf "%s-%s-audit-sc" .Release.Namespace (include "…fullname" .)) .Values.storage.storageClass.name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- .Values.storage.storageClassName -}}                                 # "" = cluster default
{{- end -}}
```
| Values | Result |
|---|---|
| values-aks.yaml (`create: true`) | `default-shopflow-audit-sc` (namespace `default`) |
| values-local.yaml or defaults (`create: false`) | empty string → `storageClassName` line is left out (see B3) |

### probe: turning PROJECT_PLAN values into a Kubernetes probe
```
{{- define "shopflow-test-helm-chart.probe" -}}
{{- $type := default "httpGet" .probeType -}}     # startup has no probeType → "httpGet"
{{- $path := "/" -}}                              # fallback path
{{- with .special -}}                             # "." = special map {enabled: true, path: /shopflow/isalive}
{{- if .enabled -}}
{{- $path = .path -}}                             # "=" changes the outer variable
{{- end -}}
{{- end -}}
{{- if eq $type "tcpSocket" -}}
tcpSocket:
  port: {{ .port }}
{{- else -}}
httpGet:
  path: {{ $path }}
  port: {{ .port }}
{{- end }}
initialDelaySeconds: {{ .initialDelaySeconds | default 0 }}
periodSeconds: {{ .periodSeconds }}
timeoutSeconds: {{ .timeoutSeconds }}
successThreshold: {{ .successThreshold }}
failureThreshold: {{ .failureThreshold }}
{{- end }}
```
Called with `include "…probe" .` inside `with .Values.probes.startup`, so in this template:

| Action | Dot | Comes from | Startup result |
|---|---|---|---|
| `.probeType` | the startup map | `probes.startup.probeType` (missing) | `default "httpGet"` → `httpGet` |
| `with .special` | changes dot to `probes.startup.special` | – | – |
| `.enabled` / `.path` inside with | the special map | `special.enabled`, `special.path` | `$path = /shopflow/isalive` |
| `.port` (after `end`, dot is the startup map again) | startup map | `probes.startup.port` | `8080` |
| `.initialDelaySeconds \| default 0` | startup map | `60` | `60` (readiness: `0`) |

`withPayload` and `writeToLog` are simply never read, so they never reach Kubernetes (which would reject them).
Every action uses `{{-` / `-}}` so the output starts directly with `httpGet:` with no empty line.

### validateValues
```
{{- if and .Values.autoscaling.enabled (not (dig "requests" "cpu" "" (.Values.resources | default dict))) -}}
{{- fail "autoscaling.enabled=true needs resources.requests.cpu: …" -}}
{{- end -}}
```
- `not` flips the answer: "is the CPU request missing?"
- `dig "requests" "cpu" "" MAP` reads `MAP.requests.cpu`, or `""` if any level is missing. `.Values.resources | default dict`
  turns a `null` resources into an empty map first, because `dig` cannot read `null`.
- Every line uses `{{-` and `-}}`, so the helper prints **nothing** when all checks pass.

## B3. statefulset.yaml

```yaml
{{- include "shopflow-test-helm-chart.validateValues" . }}      # ① runs the checks; prints nothing
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: {{ include "shopflow-test-helm-chart.fullname" . }}     # ② shopflow
  labels:
    {{- include "shopflow-test-helm-chart.labels" . | nindent 4 }}   # ③
spec:
  serviceName: {{ include "shopflow-test-helm-chart.headlessServiceName" . }}   # ④ shopflow-headless
  {{- if not .Values.autoscaling.enabled }}                     # ⑤
  replicas: {{ .Values.replicaCount }}
  {{- end }}
  podManagementPolicy: {{ .Values.podManagementPolicy }}        # Parallel
  {{- with .Values.updateStrategy }}                            # ⑥
  updateStrategy:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .Values.persistentVolumeClaimRetentionPolicy }}
  persistentVolumeClaimRetentionPolicy:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  selector:
    matchLabels:
      {{- include "shopflow-test-helm-chart.selectorLabels" . | nindent 6 }}   # ⑦
```

| # | Dot | Comes from | Output / meaning |
|---|---|---|---|
| ① | Root | values | nothing, or the install stops with a message |
| ② | Root | release name + nameOverride | `name: shopflow` |
| ③ | Root | helpers | six labels, indented 4 (children of `labels:` at 2) |
| ④ | Root | helper | links to the headless Service; gives pods DNS names |
| ⑤ | Root | `autoscaling.enabled: false` | `not false` = true → `replicas: 2`. When the HPA is on, the line disappears so Helm does not reset the HPA's choice on every upgrade |
| ⑥ | inside `with`: `.` = `updateStrategy` map | values | `updateStrategy:` + `  type: RollingUpdate`. Empty map → whole block gone |
| ⑦ | Root | helper | the two stable labels; must match the pod labels below |

Pod template:

```yaml
  template:
    metadata:
      annotations:
        checksum/config: {{ include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}   # ⑧
        {{- with .Values.podAnnotations }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      labels:
        {{- include "shopflow-test-helm-chart.labels" . | nindent 8 }}
        {{- with .Values.podLabels }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
    spec:
      {{- with .Values.imagePullSecrets }}                       # [] → skipped
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      serviceAccountName: {{ include "shopflow-test-helm-chart.serviceAccountName" . }}   # shopflow
      automountServiceAccountToken: {{ .Values.serviceAccount.automount }}               # false
      terminationGracePeriodSeconds: {{ .Values.terminationGracePeriodSeconds }}         # 30
      {{- with .Values.podSecurityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}                               # ⑨
      {{- end }}
```

| # | Explanation |
|---|---|
| ⑧ | `print $.Template.BasePath "/configmap.yaml"` → `shopflow-test-helm-chart/templates/configmap.yaml`. `include` renders **that file** with the root (`.`), `sha256sum` hashes the text → `286cadbb…`. `$` and `.` are the same here (top level); `$` is the usual style in this pattern. Change any setting → new hash → new pod template → rolling restart |
| ⑨ | `toYaml` prints the map with keys sorted A→Z: `fsGroup`, `fsGroupChangePolicy`, `runAsGroup`, `runAsNonRoot`, `runAsUser`, `seccompProfile` |

Main container:

```yaml
      containers:
        - name: {{ include "shopflow-test-helm-chart.name" . }}             # shopflow
          image: {{ include "shopflow-test-helm-chart.image" . | quote }}   # "ghcr.io/jrthaker24/shopflow:1.0.0"
          imagePullPolicy: {{ .Values.image.pullPolicy }}                   # IfNotPresent
          ports:
            - name: http
              containerPort: {{ .Values.app.httpPort }}                     # 8080
              protocol: TCP
            - name: management
              containerPort: {{ .Values.app.managementPort }}               # 8081
              protocol: TCP
          env:
            - name: POD_NAME
              valueFrom:
                fieldRef:
                  fieldPath: metadata.name           # Downward API (Kubernetes fills it, not Helm)
          envFrom:
            - configMapRef:
                name: {{ include "shopflow-test-helm-chart.fullname" . }}   # ConfigMap "shopflow"
          {{- with .Values.securityContext }}
          securityContext:
            {{- toYaml . | nindent 12 }}
          {{- end }}
```
Note: `fieldPath: metadata.name` has no `{{ }}`. Helm does not know the pod name (`shopflow-0`): Kubernetes fills it
in when it creates each pod. That is the difference between **render time** (Helm) and **run time** (Kubernetes).

Probes (each block is the same pattern):

```yaml
          {{- with .Values.probes.startup }}           # dot = probes.startup map
          {{- if .enabled }}                           # probes.startup.enabled = true
          startupProbe:
            {{- include "shopflow-test-helm-chart.probe" . | nindent 12 }}   # pass the startup map
          {{- end }}
          {{- end }}
```
Output:
```yaml
          startupProbe:
            httpGet:
              path: /shopflow/isalive
              port: 8080
            initialDelaySeconds: 60
            periodSeconds: 20
            timeoutSeconds: 5
            successThreshold: 1
            failureThreshold: 20
```
`startupProbe:` is at 10 spaces, so its children use `nindent 12`.

Resources, volumes, scheduling:

```yaml
          {{- with .Values.resources }}
          resources:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          volumeMounts:
            - name: {{ .Values.storage.volumeName }}     # audit-logs
              mountPath: {{ .Values.app.auditLogDir }}   # /var/log/shopflow
            - name: tmp
              mountPath: /tmp
            {{- with .Values.extraVolumeMounts }}        # [] → nothing
            {{- toYaml . | nindent 12 }}
            {{- end }}
      volumes:
        - name: tmp
          emptyDir:
            sizeLimit: 100Mi
        {{- with .Values.extraVolumes }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      {{- with .Values.nodeSelector }} … {{- end }}
      {{- with .Values.affinity }} … {{- end }}
      {{- with .Values.tolerations }} … {{- end }}
```
Why there is no volume named `audit-logs` under `volumes:`: the StatefulSet creates it from `volumeClaimTemplates`.

volumeClaimTemplates:

```yaml
  volumeClaimTemplates:
    - metadata:
        name: {{ .Values.storage.volumeName }}                       # audit-logs
        labels:
          {{- include "shopflow-test-helm-chart.selectorLabels" . | nindent 10 }}
      spec:
        accessModes:
          {{- toYaml .Values.storage.accessModes | nindent 10 }}     # - ReadWriteOnce
        {{- with (include "shopflow-test-helm-chart.storageClassName" .) }}   # ⑪
        storageClassName: {{ . }}
        {{- end }}
        resources:
          requests:
            storage: {{ .Values.storage.size }}                       # 1Gi
```
⑪ `include` returns a **string**. `with` on a string: empty string → skip; otherwise `.` **becomes that string**, so
`{{ . }}` prints it. AKS: `default-shopflow-audit-sc`. Local: empty → the key is left out, and
Kubernetes uses the cluster's default StorageClass (`standard` on kind).

Only `selectorLabels` are used on the claim template because this whole block cannot be changed after install.
The full labels contain the version, which changes with every release, and that would break `helm upgrade`.

Kubernetes names each PVC `<template name>-<pod name>` = `audit-logs-shopflow-0`, `audit-logs-shopflow-1`.

## B4. service.yaml (ClusterIP)

```yaml
metadata:
  name: {{ include "shopflow-test-helm-chart.fullname" . }}          # Root → shopflow
  labels:
    {{- include "shopflow-test-helm-chart.labels" . | nindent 4 }}
  {{- with .Values.service.annotations }}                             # dot = annotations map
  annotations:
    {{- toYaml . | nindent 4 }}                                       # Traefik sticky keys (local)
  {{- end }}
spec:
  type: {{ .Values.service.type }}                                    # ClusterIP
  ports:
    - name: http
      port: {{ .Values.service.port }}                                # 80: the port clients use
      targetPort: http                                                # the container port NAMED http (8080)
      protocol: TCP
      {{- if and (eq .Values.service.type "NodePort") .Values.service.nodePort }}
      nodePort: {{ .Values.service.nodePort }}
      {{- end }}
  selector:
    {{- include "shopflow-test-helm-chart.selectorLabels" . | nindent 4 }}
```
- `targetPort: http` uses the **name** of the container port, so changing `app.httpPort` needs no change here.
- `and (eq type "NodePort") nodePort`: `nodePort` is printed only when the type is NodePort **and** a number is set.
  With ClusterIP, a `nodePort` field would be rejected by Kubernetes.
- Output for local values: the six labels, four `traefik.ingress.kubernetes.io/service.sticky.cookie*` annotations,
  `type: ClusterIP`, one port `80 → http`, and the two selector labels.

## B5. headless-service.yaml

```yaml
metadata:
  name: {{ include "shopflow-test-helm-chart.headlessServiceName" . }}   # shopflow-headless
spec:
  clusterIP: None                                                          # this makes it "headless"
  publishNotReadyAddresses: {{ .Values.headlessService.publishNotReadyAddresses }}   # false
  ports:
    - name: http
      port: {{ .Values.app.httpPort }}                                     # 8080
      targetPort: http
    - name: management
      port: {{ .Values.app.managementPort }}                               # 8081
      targetPort: management
  selector:
    {{- include "shopflow-test-helm-chart.selectorLabels" . | nindent 4 }}
```
All dots are Root. `clusterIP: None` = no virtual IP; DNS answers with pod IPs and creates
`shopflow-0.shopflow-headless.default.svc.cluster.local`. Same selector as the ClusterIP Service: two Services can
select the same pods.

## B6. configmap.yaml

```yaml
data:
  SERVER_PORT: {{ .Values.app.httpPort | quote }}                          # "8080"
  MANAGEMENT_SERVER_PORT: {{ .Values.app.managementPort | quote }}         # "8081"
  APP_ENVIRONMENT: {{ .Values.app.environment | quote }}                   # "kind"
  DEPLOYMENT_COLOR: {{ .Values.app.deploymentColor | quote }}              # "none"
  SHOPFLOW_MAINTENANCE_ENABLED: {{ .Values.app.maintenanceEnabled | quote }}   # "false"
  AUDIT_LOG_PATH: {{ printf "%s/audit.log" .Values.app.auditLogDir | quote }}  # "/var/log/shopflow/audit.log"
  {{- range $key, $value := .Values.app.extraConfig }}                    # range with a dictionary
  {{ $key }}: {{ $value | quote }}
  {{- end }}
```
- All dots are Root (no `with`/`range` around them), except inside `range`, where we use `$key`/`$value` and
  never need the dot.
- `quote` everywhere: ConfigMap values must be strings; `8080` and `false` would be a number and a boolean.
- `APP_ENVIRONMENT` is `"kind"` because values-local.yaml overrides `app.environment` (merging, A1).
- Spring Boot "relaxed binding": `SHOPFLOW_MAINTENANCE_ENABLED` → `shopflow.maintenance.enabled`,
  `MANAGEMENT_SERVER_PORT` → `management.server.port`.

## B7. ingress.yaml

```yaml
{{- if .Values.ingress.enabled -}}                                         # ① true locally
{{- $fullName := include "shopflow-test-helm-chart.fullname" . -}}        # ② $fullName = "shopflow"
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: {{ $fullName }}
  labels:
    {{- include "shopflow-test-helm-chart.labels" . | nindent 4 }}
  {{- with .Values.ingress.annotations }}                                  # {} → skipped
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  {{- with .Values.ingress.className }}                                   # ③ dot = "traefik"
  ingressClassName: {{ . }}
  {{- end }}
  {{- if .Values.ingress.tls }}                                            # [] → skipped
  tls:
    {{- range .Values.ingress.tls }}                                       # dot = one tls entry
    - hosts:
        {{- range .hosts }}                                                # dot = one host string
        - {{ . | quote }}
        {{- end }}
      secretName: {{ .secretName }}                                        # dot = the tls entry again
    {{- end }}
  {{- end }}
  rules:
    {{- range .Values.ingress.hosts }}                                     # ④ dot = {host, paths}
    - host: {{ .host | quote }}                                            # "shopflow.local"
      http:
        paths:
          {{- range .paths }}                                              # ⑤ dot = {path, pathType}
          - path: {{ .path }}                                              # /
            pathType: {{ .pathType | default "Prefix" }}                   # Prefix
            backend:
              service:
                name: {{ $fullName }}                                      # ⑥ variable from outside
                port:
                  number: {{ $.Values.service.port }}                      # ⑦ "$" = root → 80
          {{- end }}
    {{- end }}
{{- end }}
```

| # | Explanation |
|---|---|
| ① | the whole file is wrapped in `if`; `ingress.enabled: false` → the file renders to nothing |
| ② | variable created once at Root level, so it can be used inside the loops |
| ③ | `with` on a string: `.` becomes `"traefik"`; an empty className would drop the line |
| ④ | outer `range` over the list `ingress.hosts`; `.host` is that item's `host` |
| ⑤ | inner `range` over this host's `paths`; the dot changes again |
| ⑥ | inside two loops `.` is a path map, so `include "…fullname" .` would not work there; the variable keeps the value |
| ⑦ | `.Values` does not exist on a path map, so `$.Values` reaches the root |

`pathType: Prefix` with `/` = "every URL that starts with `/`" = everything. Kubernetes also accepts `Exact` and
`ImplementationSpecific`.

## B8. hpa.yaml

```yaml
{{- if .Values.autoscaling.enabled }}                                   # only on AKS values
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: StatefulSet
    name: {{ include "shopflow-test-helm-chart.fullname" . }}
  minReplicas: {{ .Values.autoscaling.minReplicas }}                    # 2
  maxReplicas: {{ .Values.autoscaling.maxReplicas }}                    # 4
  metrics:
    {{- if .Values.autoscaling.targetCPUUtilizationPercentage }}        # 70 → true
    - type: Resource
      resource:
        name: cpu
        target:
          type: Utilization
          averageUtilization: {{ .Values.autoscaling.targetCPUUtilizationPercentage }}
    {{- end }}
    {{- if .Values.autoscaling.targetMemoryUtilizationPercentage }}     # commented out → nil → skipped
    …
    {{- end }}
{{- end }}
```
All dots Root. 70% means "70% of the **request**" (250m), so it scales when the average pod uses about 175m CPU.
That is why `validateValues` insists on `resources.requests.cpu`.

## B9. serviceaccount.yaml

```yaml
{{- if .Values.serviceAccount.create -}}
metadata:
  name: {{ include "shopflow-test-helm-chart.serviceAccountName" . }}  # shopflow
  {{- with .Values.serviceAccount.annotations }}                       # {} → skipped
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
automountServiceAccountToken: {{ .Values.serviceAccount.automount }}  # false
{{- end }}
```

## B10. storage-class.yaml

```yaml
{{- if .Values.storage.storageClass.create }}                                # AKS: true, local: false
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: {{ include "shopflow-test-helm-chart.storageClassName" . }}           # default-shopflow-audit-sc
  labels:
    {{- include "shopflow-test-helm-chart.labels" . | nindent 4 }}
provisioner: {{ .Values.storage.storageClass.provisioner }}                   # disk.csi.azure.com
reclaimPolicy: {{ .Values.storage.storageClass.reclaimPolicy }}               # Retain
volumeBindingMode: {{ .Values.storage.storageClass.volumeBindingMode }}       # WaitForFirstConsumer
allowVolumeExpansion: {{ .Values.storage.storageClass.allowVolumeExpansion }} # true
{{- with .Values.storage.storageClass.parameters }}                           # dot = {skuName: StandardSSD_LRS}
parameters:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}
```
Same name helper as the StatefulSet's `storageClassName`, so the PVCs always ask for exactly this class.
`parameters:` is at column 0, so its children use `nindent 2`.

Dynamic provisioning, step by step (AKS):
1. The StatefulSet creates PVC `audit-logs-shopflow-0` with `storageClassName: default-shopflow-audit-sc`.
2. `WaitForFirstConsumer`: nothing happens until pod `shopflow-0` is scheduled to a node (in zone X).
3. The Azure Disk CSI driver creates a Standard SSD managed disk in zone X and a PV for it.
4. The PV binds to the PVC, and the disk is attached to the node and mounted at `/var/log/shopflow`.
5. Pod `shopflow-1` → its own PVC → its own disk and PV.

The same flow on kind (no StorageClass file needed): the PVC names no class → Kubernetes uses the default class
`standard` → the `rancher.io/local-path` provisioner creates a folder on the kind node and a PV for it.

Background for interviews, static or dynamic:

| | Static (you write PV and PVC files) | Dynamic (StorageClass) |
|---|---|---|
| Who creates the PV | you | the provisioner |
| Who creates the PVC | you | the StatefulSet's volumeClaimTemplates |
| Scaling to more pods | needs more PVs first | automatic |
| Used in this chart | no (removed in 0.4.0) | yes, on kind and AKS |

## B11. NOTES.txt

```
ShopFlow {{ include "shopflow-test-helm-chart.appVersion" . }} is installed.
  Release:   {{ .Release.Name }} (revision {{ .Release.Revision }}, {{ if .Release.IsInstall }}new install{{ else }}upgrade{{ end }})
…
{{- if .Values.ingress.enabled }}
{{- range $host := .Values.ingress.hosts }}            # $host = each host map (dot is also that map)
{{- range .paths }}                                    # dot = each path map of THIS host
   http{{ if $.Values.ingress.tls }}s{{ end }}://{{ $host.host }}{{ .path }}
{{- end }}
{{- end }}
{{- else }}
   kubectl port-forward … svc/{{ include "shopflow-test-helm-chart.fullname" . }} …
{{- end }}
…
{{- if .Values.ingress.enabled }}
{{- if gt (int .Values.replicaCount) 1 }}
Note: the cart lives in each pod's memory. …
{{- end }}
{{- end }}
```
- Inline `if` inside text: `http{{ if $.Values.ingress.tls }}s{{ end }}://` prints `https://` only with TLS.
- `$host.host`: inside the inner loop `.` is a path, so the variable is the only way to reach the host name.
- `gt (int .Values.replicaCount) 1`: `int` because values from YAML or `--set` may be different number types,
  and `gt` needs both sides to have the same type.
- Output on install: `Release:   shopflow (revision 1, new install)`; after `helm upgrade`: `(revision 2, upgrade)`.

---

# Part C: Interview questions with short answers

1. **What is the difference between `.` and `$`?** `.` is the current context and changes inside `with`, `range` and
   named templates. `$` is the root object (inside a named template: the value passed to it).
2. **Why `include` instead of `template`?** `include` returns a string, so it can be piped to `nindent`, `quote`,
   `sha256sum`. `template` cannot be piped.
3. **What does `{{-` do?** Removes whitespace and newlines on the left. `-}}` does the same on the right.
4. **`indent` vs `nindent`?** `nindent` adds a newline first. Used with `{{-` so the block starts on a new line with the right indentation.
5. **How do values get merged?** values.yaml < `-f` files (left to right) < `--set`.
6. **Why `toYaml`?** To copy a whole map or list from values into the manifest without listing every key.
7. **How do you make a block optional?** `{{- with .Values.x }} key: {{- toYaml . | nindent N }} {{- end }}`, or `if`.
8. **What is "empty" in an `if`?** false, 0, "", nil, empty list, empty map.
9. **How do you reach `.Values` inside `range`?** `$.Values…`, or save it in a variable before the loop.
10. **How do you pass two values to a named template?** `dict`: `include "x" (dict "root" $ "number" 1)`.
11. **Why must selector labels not contain the version?** A StatefulSet/Deployment selector cannot be changed, so every upgrade would fail.
12. **How do pods restart when a ConfigMap changes?** A `checksum/config` annotation with `sha256sum` of the rendered ConfigMap.
13. **How do you stop a bad configuration early?** `required` and `fail` in the templates (validateValues here). Also `values.schema.json`.
14. **Why a headless Service for a StatefulSet?** It gives each pod a fixed DNS name and is required in `spec.serviceName`.
15. **What happens to PVCs when you delete a StatefulSet?** Kept by default; here explicitly `persistentVolumeClaimRetentionPolicy: Retain`.
16. **Static vs dynamic provisioning?** Static: you create PVs. Dynamic: a StorageClass's provisioner creates a PV per PVC.
17. **Why `WaitForFirstConsumer`?** The disk is created in the zone where the pod was scheduled. Azure disks are zonal.
18. **Why `Retain`?** Audit logs must survive uninstall and scale-down.
19. **How does one chart work on kind and AKS?** The StatefulSet is the same. On kind the PVC uses the default StorageClass (a folder); on AKS the chart creates a StorageClass (an Azure disk).
20. **Why does the HPA template remove `replicas` from the StatefulSet?** Otherwise every `helm upgrade` would reset the replica count the HPA chose.
21. **What does `helm test` do?** Creates the pods annotated `helm.sh/hook: test` and reports whether they succeed. This chart has none; the checks are `curl` commands.
22. **`version` vs `appVersion`?** Chart package version vs the application version (default image tag).
23. **What does `helm template` not catch?** Anything the API server checks (unknown fields, immutable field changes). Use `--dry-run=server` for that.
24. **Why can't you change volumeClaimTemplates with `helm upgrade`?** Kubernetes only allows changes to replicas, ordinals, the pod template, updateStrategy, persistentVolumeClaimRetentionPolicy and minReadySeconds.
25. **Why is /actuator not exposed?** It runs on the management port 8081, which only the headless Service lists, never the Ingress backend.
26. **Ingress vs ingress controller?** The Ingress is the rule set; the controller (Traefik) is the pod that applies it.
27. **Ingress vs Gateway API?** Gateway API splits the entry point (Gateway) from routes (HTTPRoute), supports more protocols and features, and is where AKS is moving after ingress-nginx's retirement.
