# Shell scripts explained: from zero to master

This guide teaches the three scripts that release ShopFlow:

- `pipelines/scripts/release.sh`
- `pipelines/scripts/smoke-test.sh`
- `pipelines/scripts/switch-ingress.sh`

You need no shell scripting knowledge. If you can open a terminal and type `ls`, you can start.

**How to read it.** Go in order. Each module uses only words that earlier modules explained. New words are explained in brackets the first time. Every output shown here comes from a real run. The labs are safe: none of them touches a real cluster.

| Module | Topic | Script lines |
|---|---|---|
| [1](#module-1-the-big-picture) | The big picture | Opening lines of all three |
| [2](#module-2-boxes-and-labels) | Boxes and labels: variables | Examples from all three |
| [3](#module-3-thumbs-up-or-thumbs-down) | Thumbs up or thumbs down: errors | `release.sh` 1–12 |
| [4](#module-4-recipe-cards) | Recipe cards: functions and `case` | `release.sh` 14–28, 106–114 |
| [5](#module-5-choose-a-kitchen-and-cook) | Choose a kitchen and cook | `release.sh` 30–64 |
| [6](#module-6-inspect-and-sign) | Inspect and sign | `release.sh` 66–104 |
| [7](#module-7-the-food-taster) | The food taster | `smoke-test.sh` 1–37 |
| [8](#module-8-choose-where-the-sign-points) | Choose where the sign points | `switch-ingress.sh` 1–55 |
| [9](#module-9-turn-the-sign-safely) | Turn the sign safely | `switch-ingress.sh` 57–88 |
| [10](#module-10-master-level) | Master level: everything together | All |
| [Answers](#answers) | Exercises and challenges | |

---

# Module 1: The big picture

## Concept

A **shell** is the program that reads the commands you type in a terminal. **Bash** is one popular shell.

A **shell script** is a text file full of those same commands. The shell reads the file from top to bottom and runs each command, as if you were typing very fast and never making a typo.

## Why it exists

Imagine releasing a new version of a website by hand. You type 25 commands. On Monday you do it perfectly. On Friday evening you are tired, you skip command 14, and the website breaks.

A script removes that pain:

| By hand | With a script |
|---|---|
| Every person does it slightly differently | Same steps every time |
| Easy to forget a step | No step is forgotten |
| Nobody knows exactly what was typed | The file is the record |
| Slow and stressful | Fast and boring, which is what you want |

## When to use it, and when not to

**Use a shell script** to run other programs in order: copy files, start tools, check results, stop if something fails.

**Do not use one** for big programs, heavy maths, or complicated data. Python or Java is better there. A common guideline (a convention, not a rule): once a script passes a few hundred lines, consider another language.

## Real-life example

A **recipe card** in a kitchen. It says: wash the rice, boil the water, add the rice, wait 12 minutes, taste. Any cook who follows the card gets the same dish.

## Industry example

ShopFlow is an online shop. Releasing a new version must never disturb people who are shopping. So the team uses **blue-green deployment**: two complete copies of the shop, called blue and green. Only one serves customers. The new version goes into the other one.

## The one picture for this whole guide

**A restaurant with two kitchens, Blue and Green.** One kitchen feeds the guests. The new menu is cooked in the other kitchen and tasted there. Only then does the sign at the door turn.

```text
                      GUESTS (people using the website)
                                   |
                                   v
                        +---------------------+
                        |  SIGN AT THE DOOR   |   <-- switch-ingress.sh turns it
                        |  "Go to BLUE"       |
                        +---------------------+
                          |                 :
                 guests go here       nobody goes here yet
                          v                 :
                 +----------------+  +----------------+
                 |  BLUE KITCHEN  |  | GREEN KITCHEN  |  <-- release.sh cooks here
                 |  old menu      |  | new menu       |
                 +----------------+  +----------------+
                                            ^
                                            |
                                     +-------------+
                                     | FOOD TASTER |     <-- smoke-test.sh
                                     +-------------+
```

This table translates the restaurant into technical words. Come back to it whenever you need it.

| Restaurant | Technical word | Meaning |
|---|---|---|
| The building | **Cluster** | A group of computers that run your programs together, managed by **Kubernetes** |
| A cook | **Pod** | One running copy of the shop |
| A kitchen team with numbered cooks | **StatefulSet** | Keeps the right number of pods running; each keeps its own name, such as `shopflow-blue-0` |
| A cook's private fridge | **PVC** (persistent volume claim) | Storage that survives when the pod restarts |
| The kitchen's internal phone line | **Service** | One fixed address that reaches all the pods of one kitchen |
| The sign at the door | **Ingress** | The rule that sends visitors from the internet to one Service |
| A sealed box with recipe and ingredients | **Image** | The packed application |
| The sticker on the box | **Tag** | The version of the image, such as `1.0.5` |
| The warehouse for the boxes | **Registry** (here GHCR, GitHub's) | The online store for images |
| A sticky note | **Annotation** | A small `name: value` note attached to a Kubernetes object |
| The company that builds kitchens from a plan | **Helm** | Installs an application from a plan called a **chart** |
| The manager who hires cooks when it is busy | **HPA** (horizontal pod autoscaler) | Adds or removes pods depending on load |
| The restaurant manager with a checklist | **Pipeline** (Azure DevOps) | Runs the scripts in order |
| The worker who follows the cards | **Agent** | The computer on which the pipeline runs the scripts |
| The telephone to the building | **kubectl** | The command that talks to a Kubernetes cluster |

## The end-to-end flow

Two separate pipelines run the three scripts. They are separate on purpose: cooking new food and turning the sign are two different decisions.

```text
  RELEASE PIPELINE  (cook the new menu, guests notice nothing)
  ------------------------------------------------------------
  release.sh check-cluster   Am I in the right building?
        |
  release.sh resolve-tag     Which box (version)? Does it exist?
        |
  release.sh pick-slot       Which kitchen is free?
        |
  release.sh deploy          Cook the new menu there
        |
  release.sh verify          Are cooks and fridges fine?
        |
  smoke-test.sh slot ...     Taste the food directly in that kitchen
        |
  release.sh record          Put an "approved" sticky note on the kitchen

  SWITCH PIPELINE  (turn the sign, guests get the new menu)
  ------------------------------------------------------------
  release.sh check-cluster   Am I in the right building?
        |
  switch-ingress.sh latest   Check the approval, taste again, turn the sign,
                             taste at the front door, turn back if it is bad
```

If any step fails, the pipeline stops. The steps below it never run.

## Code: the opening lines

`release.sh`, lines 1–7:

```bash
#!/usr/bin/env bash

# Steps of the release pipeline. Usage: release.sh <step>
# Pipeline variables arrive as UPPERCASE environment variables (namespace -> NAMESPACE).
#
# Note on safety: always write  x=$(kubectl ...)  on its own line. Then "set -e" stops the script
# if kubectl fails. Inside [ -n "$(kubectl ...)" ] the failure would be silently ignored.
```

`smoke-test.sh`, lines 1–3:

```bash
#!/usr/bin/env bash
# smoke-test.sh slot <blue|green> <tag>   test one colour directly, without user traffic
# smoke-test.sh url  <base-url>   <tag>   test what users get through the Ingress
```

`switch-ingress.sh`, lines 1–3:

```bash
#!/usr/bin/env bash
# switch-ingress.sh <latest|blue|green>
# Points the one shared Ingress at a colour. Never changes or deletes a StatefulSet.
```

## Line by line

**`#!/usr/bin/env bash`** is called the **shebang**. It must be the very first line. It answers the question "which program should read this file?"

- `#!` is the special mark.
- `/usr/bin/env bash` means "find the program called `bash` on this computer and use it".

Here is what is really happening, and it surprises many people. There are two ways to start a script:

| How you start it | Who chooses the program? | Is the shebang used? |
|---|---|---|
| `./card.sh` | The shebang line | Yes |
| `bash card.sh` | You did, by typing `bash` | No, it is treated as a comment |

Our pipelines use the second way (`bash pipelines/scripts/release.sh deploy`). So today the shebang is only good manners. Keep it, because it tells people and editors that this is Bash.

**Lines starting with `#`** are **comments**. Bash ignores them. They are notes for humans.

**`Usage: release.sh <step>`** is a common way to write "how to call me". Words in `< >` are placeholders: you replace them. `<blue|green>` means "type blue or green".

**`Pipeline variables arrive as UPPERCASE...`** Azure DevOps gives settings to the script. A setting called `namespace` arrives as `NAMESPACE`. Module 2 explains this.

**`Note on safety...`** is a real trap in Bash. Module 3 explains it when you have the words for it.

## Output

Comments and shebangs print nothing. That is correct.

## Common errors

| Message | Exit code | Meaning | Fix |
|---|---|---|---|
| `permission denied: ./card.sh` | 126 | The file is not marked as runnable | `chmod +x card.sh`, or use `bash card.sh` |
| `kubectll: command not found` | 127 | A typo, or the program is not installed | Check the spelling, then install it |

(An **exit code** is a number that every command leaves behind when it finishes. Module 3 is all about it.)

## Best practices

- Start every script with the shebang and a one-line "what and how to call me".
- Comment the **why**. The code already shows the what.
- Give each script one job. Here: one releases, one tests, one switches.

## Interview tips

- **"Why separate release and switch pipelines?"** "Deploying and exposing are two decisions. I can deploy at 2 pm, test calmly, and switch at 6 pm. Rolling back means only turning the sign back."
- **"What is a shebang?"** "The first line that tells the system which program runs the file. It is ignored when you start the script with `bash file.sh`."

## Exercise

In your own words, write one sentence for each script: which job in the restaurant does it do?

## Mini lab

Make a folder for all the labs:

```bash
mkdir -p ~/shell-lab && cd ~/shell-lab
```

Create your first script. This block writes everything between the two `EOF` words into a file:

```bash
cat > card.sh <<'EOF'
#!/usr/bin/env bash
# My first recipe card
echo "Step 1: wash the rice"
echo "Step 2: boil the water"
EOF
```

Run it in both ways:

```bash
bash card.sh
```

```bash
./card.sh
```

The first works. The second says `permission denied`. Make the file runnable and try again:

```bash
chmod +x card.sh && ./card.sh
```

Expected output:

```text
Step 1: wash the rice
Step 2: boil the water
```

## Challenge

Look at the release flow above. Why is "taste the food" before "put an approved note", and not after?

## Summary

A script is a recipe card for the computer. `release.sh` cooks in the free kitchen, `smoke-test.sh` tastes, and `switch-ingress.sh` turns the sign.

> **One-Minute Mental Model**
>
> 1. Two kitchens: Blue and Green. One feeds the guests.
> 2. `release.sh` cooks the new menu in the free one.
> 3. `smoke-test.sh` tastes it.
> 4. `release.sh record` puts an "approved" note on it.
> 5. `switch-ingress.sh` turns the sign at the door.
> 6. Any failure stops the line. Guests stay with the old menu.

**Remember it like this:** *Cook, taste, sign the note, turn the sign.*

**If you forget everything else, remember this**

- A script is commands in a file, run from top to bottom.
- Never cook in the kitchen that is feeding guests.
- `release.sh` never moves guests. Only `switch-ingress.sh` does.

| People confuse | with | The difference |
|---|---|---|
| Shell script | Program in Java or Python | A script mostly runs other programs. A program does the work itself. |
| Release (deploy) | Switch | Release puts the new version in place. Switch sends users to it. |

---

# Module 2: Boxes and labels

## Concept

A **variable** is a labelled box that holds a piece of text. You put something in once and use the label many times.

```bash
slot=blue        # put "blue" into the box labelled slot
echo "$slot"     # $ means: open the box and use what is inside
```

## Why it exists

Without variables you would type `blue` in twenty places. To release green, you would edit twenty places and miss one. With a variable you change one line.

## When to use it, and when not to

**Use one** for anything that changes between runs (version, colour), anything used twice, and any answer you got from another command.

**Do not** put passwords in a variable written inside the script. Everyone who can read the file can read them.

## Real-life example

Jars in a kitchen labelled *salt* and *sugar*. The recipe says "add one spoon from the jar *salt*". You can refill the jar without rewriting the recipe.

## Industry example

One `release.sh` releases any version to either kitchen. The version is in `$TAG` and the kitchen is in `$SLOT`. The script never changes. Only the boxes do.

## Diagram: where a box gets its content

```text
   (1) written in the script        slot=blue                      ----+
                                                                       |
   (2) typed after the command      smoke-test.sh slot blue 1.0.5      |
       (arguments)                               |    |    |           |     +-----------+
                                                 $1   $2   $3      ----+---> |   $name   |
                                                                       |     +-----------+
   (3) given by the pipeline        NAMESPACE=shopflow             ----+
       (environment variables)                                         |
                                                                       |
   (4) the answer of a command      now=$(date)                    ----+
```

## Code: six small tools

All of these lines come from the real scripts.

```bash
mode=$1                                  # (a) argument                smoke-test.sh 6
here=$(dirname "$0")                     # (b) answer of a command     switch-ingress.sh 7
local tag=${REQUESTED_TAG:-latest-build} # (c) default value           release.sh 22
target=${1:?use latest, blue or green}   # (d) required value          switch-ingress.sh 6
version=${3%-*}                          # (e) cut off the end         smoke-test.sh 8
local release="shopflow-$SLOT" found     # (f) build text from parts   release.sh 49
```

## Line by line

**(a) `mode=$1`**

`$1` is the first **argument** (a word typed after the script's name). For `smoke-test.sh slot blue 1.0.5`:

| Name | Value |
|---|---|
| `$0` | the script itself, `smoke-test.sh` |
| `$1` | `slot` |
| `$2` | `blue` |
| `$3` | `1.0.5` |
| `$@` | all arguments, each kept separate |
| `$*` | all arguments, joined into one text |

There must be **no spaces around `=`**. This is a hard rule. If you write `tag = 1.0.5`, Bash thinks `tag` is a command and says `tag: command not found`.

**(b) `here=$(dirname "$0")`**

`$( ... )` means: run the command inside and give me its answer as text. This is called **command substitution**. It is like asking a colleague a question and writing the answer into your box.

`dirname` removes the last part of a path. For `pipelines/scripts/switch-ingress.sh`, the answer is `pipelines/scripts`. So the script knows its own folder and can find `smoke-test.sh`, its neighbour.

**(c) `${REQUESTED_TAG:-latest-build}`**

Read `:-` as **"or else"**. If the box `REQUESTED_TAG` has content, use it. If it is empty or missing, use `latest-build`.

A special case is `${1:-}`, "the first argument, or else nothing". It looks pointless, but Module 3 shows why it is needed.

**(d) `${1:?use latest, blue or green}`**

Read `:?` as **"or else stop"**. If the first argument is missing, the script stops with that message:

```text
sign.sh: line 3: 1: use latest, blue or green
```

**(e) `${3%-*}`**

Read `%` as **"cut from the end"**. It removes the shortest ending that matches `-*` (a dash and anything after it).

```text
   1.0.5-ab12cd3      cut from the last dash      1.0.5
        ^^^^^^^^  -------------------------->
   1.0.5              no dash, nothing to cut     1.0.5
```

Why it is needed: the tag may include a piece of the Git commit (`-ab12cd3`), but the web page prints only `1.0.5`.

**(f) `"shopflow-$SLOT"`**

If `SLOT` is `blue`, the result is `shopflow-blue`.

**The `local` word** in (c) and (f) belongs to functions. Module 4 explains it.

### Quotes: the most important habit in Bash

| You write | Bash does | Result when `dish="fried rice"` |
|---|---|---|
| `"$dish"` | Opens the box and keeps the text in one piece | one word: `fried rice` |
| `$dish` | Opens the box and splits the text at spaces | two words: `fried` and `rice` |
| `'$dish'` | Does not open the box | the text `$dish` |

**Double quotes** open boxes. **Single quotes** freeze everything. Without quotes, the text can fall into pieces.

**Rule for life:** always write `"$name"` with double quotes, unless you *want* splitting. Our scripts want it in exactly three places, and Modules 6 and 9 show you why.

**One exception you will see:** `mode=$1` has no quotes. Right after `=`, Bash never splits, so both ways are correct there.

### Environment variables: how the pipeline fills boxes

An **environment variable** is a box that a parent program gives to the programs it starts. Azure DevOps is the parent, and our script is the child.

```text
  pipelines/variables.yml            Azure DevOps                    release.sh
  +-------------------------+       makes it UPPERCASE       +--------------------+
  | namespace: shopflow     | ----------------------------> | $NAMESPACE         |
  | imageRepository: ghcr...| ----------------------------> | $IMAGEREPOSITORY   |
  | publicHost: shopflow... | ----------------------------> | $PUBLICHOST        |
  +-------------------------+                                +--------------------+
  Build.BuildId (built in)   -- dots become underscores ---> | $BUILD_BUILDID     |
                                                             +--------------------+
```

The table shows every box the scripts expect from outside:

| Box | Filled by | Example |
|---|---|---|
| `NAMESPACE` | `variables.yml` | `shopflow` (a **namespace** is a named area inside the cluster) |
| `IMAGEREPOSITORY` | `variables.yml` | `ghcr.io/<owner>/shopflow` |
| `CHARTVERSION` | `variables.yml` | `0.4.0` |
| `PUBLICHOST`, `PUBLICURL` | `variables.yml` | the website's name and address |
| `REQUESTED_TAG` | the person who starts the release | `latest-build` or `1.0.5` |
| `BUILD_RUN_NAME` | the build pipeline's run name | `1.0.5-ab12cd3` |
| `CHART_DIR` | `release.yml` | the folder with the downloaded chart |
| `BUILD_BUILDID` | Azure DevOps, built in | `101`, a number that always grows |
| `BUILD_ARTIFACTSTAGINGDIRECTORY` | Azure DevOps, built in | a folder for files to keep |
| `TAG`, `SLOT` | our own script, in an earlier step | `1.0.5`, `green` |

**Convention:** UPPERCASE names come from outside, and lowercase names belong to the script. Bash does not force this, but almost everyone does it.

## Output

You will see it in the lab.

## Common errors

| You wrote | What happens | Fix |
|---|---|---|
| `tag = 1.0.5` | `tag: command not found` | `tag=1.0.5` |
| `echo $TAG` with spaces inside | Text falls apart | `echo "$TAG"` |
| `echo '$TAG'` | Prints `$TAG` | Use double quotes |
| `[ $x = "a" ]` when `x` is empty | `[: =: unary operator expected` | `[ "$x" = "a" ]` |

## Best practices

- Quote every `"$variable"`.
- Give names a meaning: `live_version`, not `lv`.
- Use `:?` for required input and `:-` for optional input.

## Interview tips

- **"Difference between `$@` and `$*`?"** "In double quotes, `"$@"` keeps each argument separate. `"$*"` joins them into one text. I use `"$@"` to pass arguments on, and `"$*"` to print a message." Our scripts do both: `get()` uses `"$@"` and `fail()` uses `$*`.
- **"How does a pipeline pass values to a script?"** "As environment variables. Azure DevOps makes the names uppercase and turns dots into underscores."

## Exercise

What does each one print?

1. `tag=2.3.4-ff00aa1; echo "${tag%-*}"`
2. `echo "${colour:-red}"` when `colour` was never set
3. `colour=blue; echo '$colour'`

## Mini lab

```bash
cat > boxes.sh <<'EOF'
#!/usr/bin/env bash
set -u
dish=${1:-soup}
tag=${2:-1.0.5-ab12cd3}
short=${tag%-*}
today=$(date -u +%Y-%m-%d)
echo "dish  = $dish"
echo "tag   = $tag"
echo "short = $short"
echo "today = $today"
echo 'single quotes: $dish'
echo "double quotes: $dish"
EOF
```

```bash
bash boxes.sh
```

```text
dish  = soup
tag   = 1.0.5-ab12cd3
short = 1.0.5
today = 2026-12-27
single quotes: $dish
double quotes: soup
```

Now fill the boxes from outside. Notice the quotes around `fried rice`:

```bash
bash boxes.sh "fried rice" 2.0.0
```

```text
dish  = fried rice
tag   = 2.0.0
short = 2.0.0
today = 2026-12-27
single quotes: $dish
double quotes: fried rice
```

(Your date will be different.)

## Challenge

Run `bash boxes.sh fried rice` without quotes. Predict the values of `dish` and `tag` before you press Enter.

## Summary

Variables are labelled boxes. They are filled by the script, by arguments, by the pipeline, or by a command's answer.

> **One-Minute Mental Model**
>
> 1. `name=value` fills a box. No spaces.
> 2. `"$name"` opens it. Always quote.
> 3. `$1 $2 $3` are the words after the script's name.
> 4. `$(command)` is the answer of a command.
> 5. `UPPERCASE` came from the pipeline.
> 6. `:-` or else use this. `:?` or else stop. `%` cut the end.

**Remember it like this:** *Double quotes **d**o open the box. Single quotes **s**eal it.*

**If you forget everything else, remember this**

- No spaces around `=`.
- Always `"$name"` in double quotes.
- `$( )` means "run this and give me the answer".

| People confuse | with | The difference |
|---|---|---|
| `$(date)` | `${date}` | Round brackets run a command. Curly brackets open a box. |
| `${x:-a}` | `${x:?a}` | The first uses `a` and goes on. The second prints `a` and stops. |

---

# Module 3: Thumbs up or thumbs down

## Concept

When a command finishes, it leaves a number behind, the **exit code**.

- `0` means thumbs up: it worked.
- Anything from 1 to 255 means thumbs down: something went wrong.

You can see the last one with `$?`.

## Why it exists

A script cannot look at the screen and think "hmm, that looks wrong". It needs a clear signal. The exit code is that signal. Azure DevOps uses it too: a step is green if the script ends with 0, and red if it does not.

There is a dangerous default, though. **If a command fails, Bash normally continues with the next line.** Imagine a cook who drops the rice on the floor and still serves the plate.

## When to use it, and when not to

**Use strict mode** (`set -euo pipefail`, explained below) in every script that changes something real.

**Be careful** with commands whose thumbs down is normal. For example, `grep` gives 1 when it finds nothing. In strict mode you must say that this is fine.

## Real-life example

A kitchen where every cook shows a thumb after each step. Thumbs down stops the line, and the plate never reaches a guest.

## Industry example

`release.sh` asks GHCR whether an image exists. If the answer is a thumbs down, the script stops before it touches the cluster. Without that check, Kubernetes would try to start a version that does not exist.

## Diagram

```text
  WITHOUT strict mode                     WITH strict mode (set -e)

  command 1   ok                          command 1   ok
      |                                       |
  command 2   FAILS                       command 2   FAILS
      |                                       |
      v   (keeps going!)                      v
  command 3   works on broken data        script stops, exit code not 0
      |                                       |
  "Menu is ready!"   <-- a lie            pipeline step turns red
```

## Code: `release.sh` lines 8–12

```bash
set -euo pipefail

fail() { echo "ERROR: $*" >&2; exit 1; }
# Makes a value available to later pipeline steps.
set_var() { echo "##vso[task.setvariable variable=$1]$2"; }
```

## Line by line

### Line 8: `set -euo pipefail`

`set` changes how Bash behaves. This line turns on three safety switches. The same line is in all three scripts.

| Switch | In plain words | Without it |
|---|---|---|
| `-e` | Stop when a command fails | The script continues after errors |
| `-u` | Stop when I use a box that was never filled | A typo becomes empty text |
| `-o pipefail` | In `a \| b`, notice if `a` failed | Only the last command counts |

**Why `-u` matters.** Suppose you type `$NAMESPCE` by mistake. Without `-u`, it becomes nothing, and the command runs with an empty namespace. With `-u`:

```text
NOPE: unbound variable
```

This also explains `${1:-}` from Module 2. With `-u`, using a missing `$1` crashes with a confusing message. `${1:-}` says "or else empty", so the script can give its own clear message.

**About `pipefail`.** A **pipe** (`|`) sends the output of one command into the next. Our three scripts contain no pipes today. The switch is a safety habit, ready for the day someone adds one.

**When `-e` does NOT stop the script.** This is where even experienced people get caught. A failure is ignored when Bash is *asking a question*:

| Place | Example | Why |
|---|---|---|
| Inside `if` | `if cmd; then` | You asked about the result |
| Before `\|\|` or `&&` | `cmd \|\| fail "..."` | You already handle it |
| After `!` | `if ! cmd; then` | You asked about the result |

### The trap in the comment on lines 6–7

Now you can understand the warning at the top of `release.sh`. Here are three ways to store a command's answer. In each one, the command fails:

```bash
x=$(false)              # script stops. GOOD
local x=$(false)        # script continues! local itself says "thumbs up"
[ -n "$(false)" ]       # just says "empty". The failure is lost
```

(`false` is a tiny command that always fails, which makes it handy for tests. `[ -n ... ]` asks "is this not empty?".)

That is why our functions always use two lines:

```bash
local nodes                          # first create the empty box
nodes=$(kubectl get nodes -o name)   # then fill it, so a failure is noticed
```

### Line 10: `fail() { echo "ERROR: $*" >&2; exit 1; }`

This is a small **function** (a named mini-script; Module 4 covers them). It is our emergency brake. Piece by piece:

| Piece | Meaning |
|---|---|
| `fail()` | Create a command called `fail` |
| `{ ... }` | Its content |
| `echo "ERROR: $*"` | Print the message. `$*` is all the words given to `fail` |
| `>&2` | Send it to the error channel (see below) |
| `;` | Ends a command. The one before `}` is required on a single line |
| `exit 1` | Stop the whole script with thumbs down |

**Two output channels.** Every program can speak through two loudspeakers:

```text
                     +--> channel 1, "stdout": normal results   (goes into $( ))
   program ----------|
                     +--> channel 2, "stderr": errors           (still shown to you)
```

`>&2` means "say it through channel 2". This matters because `$( )` collects only channel 1. An error message on channel 2 stays visible instead of ending up inside a variable.

You will also meet:

| Code | Meaning |
|---|---|
| `>/dev/null` | Throw away normal output. `/dev/null` is a rubbish bin built into the system |
| `2>/dev/null` | Throw away error messages |
| `> file` | Write the output into a file |

### Lines 11–12: `set_var`

```bash
set_var() { echo "##vso[task.setvariable variable=$1]$2"; }
```

Each step of the pipeline is a new, separate Bash. When a step ends, all its boxes are gone. So how can step 3 tell step 4 which kitchen it picked?

Azure DevOps reads everything a step prints. When it sees a line that starts with `##vso[`, it treats it as an order. This one means "please remember this value for the next steps".

```text
  Step "pick-slot"                       Azure DevOps                Step "deploy"
  prints                                 remembers                   receives
  ##vso[...variable=slot]green   --->    slot = green       --->     $SLOT is "green"
```

Two facts to remember. The value is available only in **later** steps, not in the same one. And this works only inside Azure DevOps. In your own terminal it is just a strange line of text.

### Tests: `[ ]`, `[[ ]]` and `||`

`[ ... ]` is a command that checks something and gives thumbs up or down.

| Test | Question |
|---|---|
| `[ -n "$x" ]` | Is the text **n**ot empty? |
| `[ -z "$x" ]` | Is the text empty (**z**ero length)? |
| `[ "$a" = "$b" ]` | Are the texts equal? |
| `[ "$a" != "$b" ]` | Are they different? |
| `[ "$a" -gt "$b" ]` | Is the number **g**reater **t**han? |
| `[ "$a" -ge "$b" ]` | Is it **g**reater or **e**qual? |
| `[ "$a" -lt "$b" ]` | Is it **l**ess **t**han? |
| `[ -f name ]` | Does this file exist? |

The spaces inside the brackets are required.

`[[ ... ]]` is Bash's own improved version. It can also compare with patterns. We use it only when we need a pattern.

`A || B` means "do A, **or else** do B". Read it aloud and it makes sense:

```bash
[ -n "$phases" ] || fail "no PVC found"
```

"The text is not empty, or else fail."

```text
     [ test ]
      /    \
   true    false
    |        |
  go on    fail "message"  -->  script stops
```

`A && B` is the opposite: "do A, **and if it worked**, do B".

This **"check or else fail"** line appears again and again in our scripts. It is called a **guard**, like a guard at a door.

## Output

If `fail "no PVC found"` runs, you see this, and the pipeline step turns red:

```text
ERROR: no PVC found
```

## Common errors

| Mistake | Result | Fix |
|---|---|---|
| `[ -n "$x"]` | Bash complains about a missing `]` | Add a space before `]` |
| `local x=$(cmd)` | A failure is hidden | Two lines |
| `cmd \|\| true` everywhere | All failures are hidden | Use it only when a failure really is fine |
| `fail() { echo hi }` | `syntax error: unexpected end of file` | Add `;` before `}` |

## Best practices

- `set -euo pipefail` right after the opening comments.
- Fail early, with a message that says what to do next.
- Send errors to stderr (`>&2`).

## Interview tips

- **"What does `set -euo pipefail` do?"** "It stops on errors, on unset variables, and on failures hidden inside a pipe." Then add the part that impresses: "But `-e` is ignored inside `if`, before `||`, and it is hidden by `local x=$(cmd)`. So I declare and assign on separate lines."

## Exercise

Will `echo "reached"` run? Assume `set -e` is on.

1. `false; echo "reached"`
2. `false || true; echo "reached"`
3. `if false; then echo "yes"; fi; echo "reached"`

## Mini lab

A careless cook and a careful cook:

```bash
cat > careless.sh <<'EOF'
#!/usr/bin/env bash
cp missing-menu.txt menu.txt
echo "Menu is ready!"
EOF
cat > careful.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
fail() { echo "ERROR: $*" >&2; exit 1; }
[ -f missing-menu.txt ] || fail "missing-menu.txt does not exist"
cp missing-menu.txt menu.txt
echo "Menu is ready!"
EOF
```

```bash
bash careless.sh; echo "exit code: $?"
```

```text
cp: missing-menu.txt: No such file or directory
Menu is ready!
exit code: 0
```

It failed, lied, and reported success. (The exact wording of the `cp` message differs between Mac and Linux.) Now the careful one:

```bash
bash careful.sh; echo "exit code: $?"
```

```text
ERROR: missing-menu.txt does not exist
exit code: 1
```

## Challenge

Run `bash careful.sh 2>/dev/null; echo "exit code: $?"`. Why is the error message gone, but the exit code still 1?

## Summary

Exit codes are thumbs. Strict mode stops at the first thumbs down. Guards turn a bad situation into a clear message.

> **One-Minute Mental Model**
>
> 1. `0` is thumbs up. Everything else is thumbs down.
> 2. `set -e` stop on failure. `-u` stop on an empty label. `pipefail` watch the whole pipe.
> 3. `check || fail "why"` is a guard at the door.
> 4. Channel 1 is results. Channel 2 (`>&2`) is errors.
> 5. `##vso[...]` leaves a note for the next pipeline step.

**Remember it like this:** *`||` is "or else".*

**If you forget everything else, remember this**

- Zero is good.
- Start with `set -euo pipefail`.
- Declare `local x` first, then fill it with `x=$(...)`.

| People confuse | with | The difference |
|---|---|---|
| `exit 1` | `return 1` | `exit` stops the whole script. `return` leaves only the function. |
| `[ ]` | `[[ ]]` | `[ ]` is the classic test. `[[ ]]` is Bash only and also understands patterns. |

---

# Module 4: Recipe cards

## Concept

A **function** is a small script with a name, inside your script. You write it once and then use its name like a command.

A **`case`** is a sorting desk. It looks at one word and sends you to the matching section.

## Why it exists

`release.sh` has six jobs. Without functions, it would be one wall of 100 lines. You could not run only one job, and you could not see where one ends.

With functions, each job is one card with a title. The `case` at the bottom is the person who hands out the right card.

## When to use it, and when not to

**Use a function** when a group of lines has one clear purpose, or when you need the same lines twice.

**Do not** make one for a single simple command that you use once. That only hides it.

## Real-life example

A box of recipe cards. You say "soup", and someone takes out the card *soup*. The other cards stay in the box. Writing a card does not cook anything.

## Industry example

One file, six pipeline steps. Azure DevOps shows each step separately with its own name, time and colour. When something breaks, you see at once that "Verify pods" failed, and not only "the script failed".

## Diagram

```text
   bash release.sh pick-slot
                      |
                      v  $1
        +------------------------------+
        |   case "${1:-}" in           |     The bottom of the file: the sorting desk
        +------------------------------+
         |         |         |        \
  check-cluster  resolve-tag  pick-slot   anything else
         |         |         |              |
         v         v         v              v
  check_cluster resolve_tag pick_slot   fail "unknown step"
   (not run)     (not run)   RUNS
```

**The order Bash works in:** it reads the file from the top. At `check_cluster() { ... }` it only *stores* the card. At line 106 it reaches the `case`, and only then does something run. That is why the `case` must be at the bottom: the cards must exist before you ask for one.

## Code: the sorting desk, `release.sh` lines 106–114

```bash
case "${1:-}" in
  check-cluster) check_cluster ;;
  resolve-tag) resolve_tag ;;
  pick-slot) pick_slot ;;
  deploy) deploy ;;
  verify) verify ;;
  record) record ;;
  *) fail "unknown step '${1:-}'" ;;
esac
```

## Line by line

| Line | Code | Meaning |
|---|---|---|
| 106 | `case "${1:-}" in` | Look at the first argument, or at empty text if there is none |
| 107 | `check-cluster) check_cluster ;;` | If the word is `check-cluster`, run the function `check_cluster`. `;;` ends this section |
| 108–112 | the same pattern | One line per step |
| 113 | `*) fail ...` | `*` matches anything. It catches typos and a missing word |
| 114 | `esac` | The end. It is `case` spelled backwards. In the same way, `fi` ends `if` |

**Why `check-cluster` and `check_cluster`?** Convention: words typed by people use dashes, and function names use underscores.

## Code: `check_cluster`, lines 14–19

```bash
check_cluster() {
  local nodes
  nodes=$(kubectl get nodes -o name)
  [[ "$nodes" == node/aks-* ]] || fail "kubectl is not pointing at the AKS cluster"
  echo "Connected to AKS"
}
```

**The question it answers:** *Am I in the right building?* The same computer may know several clusters. Cooking in the wrong one is a disaster.

**Line 14** creates the card.

**Line 15, `local nodes`.** `local` means that this box exists only inside this function. Without it, a function could change a box with the same name elsewhere. Think of a private notepad that you throw away when the card is finished.

**Line 16** asks Kubernetes for the names of its computers (**nodes**). `-o name` means "short answer, only names". An answer looks like this:

```text
node/aks-pretend-0
```

If kubectl cannot reach a cluster, it gives thumbs down, and `set -e` stops the script here.

**Line 17** is a guard with a pattern. `*` means "any text here". So the question is: does the answer start with `node/aks-`? AKS (Azure's Kubernetes service) names its computers this way. A practice cluster on a laptop has other names, so it is refused.

An honest limit: this proves that it is *an* AKS cluster, not that it is *your* AKS cluster. The pipeline's login step decides which one.

**Line 18** tells the reader of the log that all is well. **Line 19** closes the card.

## Code: `resolve_tag`, lines 21–28

```bash
resolve_tag() {
  local tag=${REQUESTED_TAG:-latest-build}
  if [ "$tag" = "latest-build" ]; then tag=$BUILD_RUN_NAME; fi
  [[ "$tag" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9a-f]{7})?$ ]] || fail "'$tag' is not a tag like 1.0.5"
  docker manifest inspect "$IMAGEREPOSITORY:$tag" >/dev/null || fail "$IMAGEREPOSITORY:$tag not found in GHCR"
  echo "Image tag: $tag"
  set_var tag "$tag"
}
```

**The question it answers:** *Which box do I take from the warehouse, and is it really there?*

```text
   REQUESTED_TAG given?
      |            \
   "1.0.5"       "latest-build" or nothing
      |                \
      |            use the build pipeline's run name (1.0.5-ab12cd3)
      \                /
       v              v
   Does it look like 1.0.5 ?  ---no--->  ERROR, stop
              | yes
   Is it in the registry ?    ---no--->  ERROR, stop
              | yes
   Print it and remember it for the next steps
```

**Line 22.** Take what the person typed, or else `latest-build`.

**Line 23.** `if ...; then ...; fi` on one line. If the word is `latest-build`, replace it with the run name of the build pipeline. The build pipeline names each run after the image it made, so the name *is* the tag.

(Quotes are missing in `tag=$BUILD_RUN_NAME`. That is fine. Right after `=`, Bash does not split text. Everywhere else, use quotes.)

**Line 24** checks the shape of the tag with a **regular expression** (regex: a small language that describes what text must look like). `=~` means "matches this shape". Take it apart:

```text
   ^  [0-9]+  \.  [0-9]+  \.  [0-9]+  (-[0-9a-f]{7})?  $
   |    |      |    |      |    |            |          |
 start  1      .    0      .    5        -ab12cd3      end
```

| Piece | Meaning |
|---|---|
| `^` | The text starts here |
| `[0-9]+` | One or more digits |
| `\.` | A real dot. A dot alone would mean "any character" |
| `(-[0-9a-f]{7})` | A dash and exactly 7 characters from 0–9 or a–f. This is a short Git commit ID |
| `?` | The part before it is optional |
| `$` | The text ends here |

Tested results:

```text
ok   1.0.5
ok   1.0.5-ab12cd3
BAD  1.0
BAD  latest
BAD  1.0.5;rm
BAD  1.0.5-XYZ
```

This line is also a **security** check. A person types this value. By allowing only digits, dots and one short code, nobody can sneak in a command such as `;rm`. It also refuses `latest`, because "latest" can mean a different image tomorrow.

**Line 25** asks the registry about the image without downloading it. A **manifest** is the image's packing list. `>/dev/null` hides the long answer, because we need only the thumb. `|| fail` gives a clear message.

**Line 26** prints it for people. **Line 27** remembers it for the next steps, where it arrives as `$TAG`.

## Output

From a run against the pretend cluster (Module 10):

```text
=== release.sh check-cluster
Connected to AKS
=== release.sh resolve-tag
Image tag: 1.0.1
##vso[task.setvariable variable=tag]1.0.1
```

And when someone asks for `latest`:

```text
ERROR: 'latest' is not a tag like 1.0.5
```

## Common errors

| Mistake | Result | Fix |
|---|---|---|
| Calling a function above its definition | `command not found` | Put the calls at the bottom |
| Forgetting `;;` | Syntax error | End every section with `;;` |
| Quotes around the regex after `=~` | It is compared as plain text and does not match | Leave the regex unquoted |
| Forgetting `local` | Boxes leak into other functions | `local name` first |

## Best practices

- One function, one question.
- Always have a `*)` section that fails loudly.
- Check input from people before you use it.

## Interview tips

- **"How do you organise a long script?"** "One function per step and a `case` at the bottom that picks one. Then each pipeline step runs one function, and I can see exactly which one failed."
- **"How do you protect a script from bad input?"** "I check it against a strict allow-list with a regex before I use it."

## Exercise

Would these pass line 24? `10.20.30` , `v1.0.5` , `1.0.5-1234567` , `1.0.5-12345`

## Mini lab

```bash
cat > kitchen.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
fail() { echo "ERROR: $*" >&2; exit 1; }

check_tag() {
  local tag=${1:-}
  [[ "$tag" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9a-f]{7})?$ ]] || fail "'$tag' is not a tag like 1.0.5"
  echo "Good tag: $tag"
}
say_hello() { echo "Hello from the kitchen"; }

case "${1:-}" in
  hello) say_hello ;;
  check-tag) check_tag "${2:-}" ;;
  *) fail "unknown step '${1:-}'" ;;
esac
EOF
```

Try all of these:

```bash
bash kitchen.sh hello
bash kitchen.sh check-tag 1.0.5
bash kitchen.sh check-tag latest
bash kitchen.sh dance
```

```text
Hello from the kitchen
Good tag: 1.0.5
ERROR: 'latest' is not a tag like 1.0.5
ERROR: unknown step 'dance'
```

Notice that a function has its own `$1`. Inside `check_tag`, `$1` is the function's first word, not the script's.

## Challenge

Add a step `add` that prints the sum of two numbers: `bash kitchen.sh add 2 3` prints `5`. Hint: `$((a + b))` does maths.

## Summary

Functions are recipe cards. `case` is the desk that hands out the right one. Guards at the start of a card refuse bad input.

> **One-Minute Mental Model**
>
> 1. `name() { ... }` stores a card. Nothing runs yet.
> 2. `case "$1" in` at the bottom picks a card.
> 3. `*)` catches everything else.
> 4. `local` is a private notepad.
> 5. `==` with `*` is a simple pattern. `=~` is a strict shape.

**Remember it like this:** *Define on top, decide at the bottom.*

**If you forget everything else, remember this**

- Defining is not running.
- `esac` and `fi` are backwards words that close a block.
- Never trust a value that a person typed. Check it.

| People confuse | with | The difference |
|---|---|---|
| Pattern (`node/aks-*`) | Regex (`^[0-9]+$`) | In a pattern, `*` means "any text". In a regex, `*` means "the previous thing, zero or more times". |
| `if` | `case` | `if` asks a yes/no question. `case` sorts one word into many groups. |

---

# Module 5: Choose a kitchen and cook

## Concept

This module covers two functions. `pick_slot` finds the free kitchen, and `deploy` installs the new version there. A **slot** is one of the two places, blue or green.

## Why it exists

If you deploy on top of the version that is serving customers, they feel every problem. If you deploy into the free slot, they feel nothing. So before cooking, the script must answer one question without any guessing: *which kitchen is free?*

## When to use it, and when not to

**Use blue-green** when users must not notice a release and you want a fast way back.

**Think twice** when you cannot pay for two copies running at the same time, or when both versions would share one database that the new version changes. ShopFlow has no database, so that problem does not exist here.

## Real-life example

You look at the sign at the door. It says "Blue". So Green is free. If the sign is so dirty that you cannot read it, you do **not** guess. You stop and call someone.

## Industry example

This "stop when unsure" idea is called **fail safe**. A lift stops when its sensor is broken. It does not carry on and hope.

## Diagram: `pick_slot`

```text
             Is there a sign at the door? (Ingress)
                    /                  \
                  no                    yes
                  |                      |
         nobody is served yet     What does it say?
                  |               /      |        \
              use BLUE        "blue"  "green"   anything else
                                 |       |           |
                             use GREEN use BLUE   STOP, do not guess
```

## Code: `pick_slot`, lines 30–46

```bash
pick_slot() {
  local found live slot
  found=$(kubectl get ingress shopflow -n "$NAMESPACE" --ignore-not-found -o name)
  if [ -z "$found" ]; then
    slot=blue   # nothing is serving users yet
  else
    live=$(kubectl get ingress shopflow -n "$NAMESPACE" \
      -o jsonpath='{.metadata.annotations.shopflow\.io/active-slot}')
    case "$live" in
      blue) slot=green ;;
      green) slot=blue ;;
      *) fail "Ingress has no valid active-slot annotation; stopping so the live slot is not overwritten" ;;
    esac
  fi
  echo "Deploying to the inactive slot: $slot"
  set_var slot "$slot"
}
```

## Line by line: `pick_slot`

**Line 31.** Three private boxes: `found` (is there a sign?), `live` (what does it say?), `slot` (my answer).

**Line 32** asks "is there an Ingress called shopflow?"

| Piece | Meaning |
|---|---|
| `kubectl get ingress shopflow` | Show me the Ingress with this name |
| `-n "$NAMESPACE"` | Look in this named area of the cluster |
| `--ignore-not-found` | If it does not exist, answer with nothing. Do not treat it as an error |
| `-o name` | Answer with only the name |

`--ignore-not-found` is a clever detail. There are three possible answers, and each one is handled differently:

| Situation | Text | Thumb | What the script does |
|---|---|---|---|
| Sign exists | `ingress/shopflow` (the real name is a bit longer) | up | Reads the sign |
| No sign yet | empty | up | Uses blue |
| Cluster cannot be reached | empty | **down** | Stops, because of `set -e` |

Without this flag, "no sign yet" and "cluster is broken" would both be a thumbs down. You could not tell them apart.

**Line 33.** `-z` asks "is it empty?".

**Line 34.** The first release ever goes to blue. This is a choice (a convention). Green would work too.

**Line 36.** The `\` at the end means "this command continues on the next line". It must be the very last character. A space after it breaks the command.

**Line 37** reads the sticky note. `jsonpath` is a way to pick one value out of a big answer, like an address: `.metadata` → `.annotations` → `shopflow.io/active-slot`.

```text
  Ingress "shopflow"
   |-- metadata
   |     |-- name: shopflow
   |     |-- annotations
   |           |-- shopflow.io/active-slot: "blue"     <-- we want this
   |-- spec ...
```

In this address, a dot means "go one level deeper". But the note's name itself contains a dot (`shopflow.io`). `\.` says "this dot is part of the name, not a level". The single quotes keep Bash away from the special characters.

**Lines 38–42** choose the *other* kitchen. Note the last section, `*)`. If the sign says something strange, the script stops. A wrong guess here could overwrite the kitchen that is feeding guests. This is the most important safety line in the file.

**Line 43**, `fi`, closes the `if`. **Lines 44–45** print the answer and remember it as `$SLOT` for the next steps.

## Diagram: `deploy`

```text
     Has this kitchen been used before?
            | yes                 | no
   remove its old "approved"      |
   sticky notes                   |
            \                    /
             v                  v
     helm upgrade --install  (build or change the kitchen)
                    |
          wait until ready (max 10 minutes)
             /               \
          ready            not ready
            |                  |
        next step        thumbs down, pipeline stops
                         (the sign has not moved, guests are fine)
```

## Code: `deploy`, lines 48–64

```bash
deploy() {
  local release="shopflow-$SLOT" found
  # A slot that is being changed is no longer "verified".
  found=$(kubectl get statefulset "$release" -n "$NAMESPACE" --ignore-not-found -o name)
  if [ -n "$found" ]; then
    kubectl annotate statefulset "$release" -n "$NAMESPACE" \
      shopflow.io/deployment-sequence- shopflow.io/deployment-timestamp- shopflow.io/image-tag-
  fi
  helm upgrade --install "$release" "$CHART_DIR" \
    --namespace "$NAMESPACE" \
    -f values-aks.yaml \
    --set-string image.repository="$IMAGEREPOSITORY" \
    --set-string image.tag="$TAG" \
    --set-string app.deploymentColor="$SLOT" \
    --set ingress.enabled=false \
    --wait --timeout 10m
}
```

## Line by line: `deploy`

**Line 49.** Creates two private boxes in one line. `release` gets a value such as `shopflow-green`, and `found` stays empty. (A **release** in Helm language is one installed copy of a chart, with its own name.)

You may ask: "Module 3 said never fill a box on the `local` line!" The danger is only with `$(command)`, because a command can fail. Joining plain text cannot fail, so this is safe.

**Lines 50–55** remove the old approval. A StatefulSet is the kitchen team. If this kitchen was approved last week for version 1.0.4, that approval must not count for 1.0.5.

- `kubectl annotate ... name-` with a **dash at the end** means "remove this note".
- Three notes are removed: the job number, the time and the version.

Why do this *before* cooking? If the deployment fails halfway, the kitchen has no approval, and `switch-ingress.sh` will refuse to send guests there. If the notes were removed after cooking, a crash in between would leave a half-cooked kitchen with a valid-looking approval.

**Line 56, `helm upgrade --install`** means "if it exists, change it; if not, create it". One command covers both the first and the hundredth release. Doing the same thing twice and getting the same result is called **idempotent**. It is a favourite interview word.

| Line | Piece | Meaning |
|---|---|---|
| 56 | `"$release"` | The name of this copy: `shopflow-green` |
| 56 | `"$CHART_DIR"` | The folder with the building plan |
| 57 | `--namespace` | Which area of the cluster |
| 58 | `-f values-aks.yaml` | The settings for AKS. The path starts from the project folder, so the script must run from there. Azure DevOps does that by default |
| 59 | `--set-string image.repository=` | Which warehouse the box comes from |
| 60 | `--set-string image.tag=` | Which version |
| 61 | `--set-string app.deploymentColor=` | Tell the application its colour, for the logs |
| 62 | `--set ingress.enabled=false` | **Do not** let Helm create a sign. There is one shared sign, and only the switch script may touch it |
| 63 | `--wait --timeout 10m` | Wait until everything is ready, but no longer than 10 minutes |

**`--set` or `--set-string`?** `--set` may turn a value into a number or true/false. `--set-string` always keeps it as text. A version is text, so `--set-string` is the safe habit. For `ingress.enabled` we *want* a real false, so it uses `--set`.

**Order of settings:** the chart's own defaults come first, then the file (`-f`), then `--set`. The later one wins.

## Output

First release, on the pretend cluster:

```text
=== release.sh pick-slot
Deploying to the inactive slot: blue
##vso[task.setvariable variable=slot]blue
=== release.sh deploy
Release "shopflow-blue" has been upgraded
```

Second release, after blue went live:

```text
=== release.sh pick-slot
Deploying to the inactive slot: green
##vso[task.setvariable variable=slot]green
```

The real Helm prints a longer report.

## Common errors

| Message | Cause | Fix |
|---|---|---|
| `Ingress has no valid active-slot annotation` | Someone changed the Ingress by hand | Find out which kitchen is live, then repair the note |
| Helm stops after 10 minutes | Pods never became ready | `kubectl describe pod` and `kubectl logs`. The pipeline prints the pods and events for you |
| `open values-aks.yaml: no such file` | Wrong folder | Run from the project folder |
| `SLOT: unbound variable` | You ran `deploy` without `pick-slot` | In a terminal, set it yourself: `SLOT=green` |

## Best practices

- When unsure, stop. Never guess what is live.
- Remove an old approval before you change the thing it approved.
- Prefer commands you can safely run twice.

## Interview tips

- **"How does your pipeline know where to deploy?"** "It reads the active slot from an annotation on the Ingress and picks the other one. If the annotation is missing or invalid, it stops, so the live slot is never overwritten."
- **"Why `upgrade --install`?"** "It is idempotent: the same command creates or updates."

## Exercise

What does `pick_slot` do in each case? (1) no Ingress, (2) the note says `green`, (3) the note says `Blue` with a capital B, (4) the cluster is down.

## Mini lab

A text file plays the sign:

```bash
cat > pick.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
fail() { echo "ERROR: $*" >&2; exit 1; }
if [ ! -f sign.txt ]; then
  slot=blue
else
  live=$(cat sign.txt)
  case "$live" in
    blue) slot=green ;;
    green) slot=blue ;;
    *) fail "the sign says '$live', which is not a kitchen" ;;
  esac
fi
echo "Cook in: $slot"
EOF
```

```bash
rm -f sign.txt; bash pick.sh
echo blue > sign.txt; bash pick.sh
echo green > sign.txt; bash pick.sh
echo purple > sign.txt; bash pick.sh
```

```text
Cook in: blue
Cook in: green
Cook in: blue
ERROR: the sign says 'purple', which is not a kitchen
```

## Challenge

Change `pick.sh` so that `BLUE` and `Blue` are also accepted. Hint: a `case` section can list several words: `blue|Blue|BLUE)`. Then think: is that a good idea in the real script?

## Summary

`pick_slot` reads the sign and takes the other kitchen. `deploy` removes the old approval, installs with Helm, and waits.

> **One-Minute Mental Model**
>
> 1. No sign: use blue.
> 2. Sign says blue: use green. Sign says green: use blue.
> 3. Sign unreadable: stop.
> 4. Remove old approval notes.
> 5. `helm upgrade --install`, wait up to 10 minutes.
> 6. The sign has not moved. Guests notice nothing.

**Remember it like this:** *Read the sign, take the other kitchen, tear off the old approval, cook.*

**If you forget everything else, remember this**

- Never overwrite the live slot. Stop when unsure.
- A dash after an annotation name removes it.
- `upgrade --install` creates or changes.

| People confuse | with | The difference |
|---|---|---|
| Blue-green | Rolling update | Blue-green has two full copies and one switch. A rolling update replaces pods one by one, and users see both versions for a while. |
| Blue-green | Canary | Canary sends a small share of users (say 5%) to the new version first. Blue-green moves everyone at once. |

---

# Module 6: Inspect and sign

## Concept

A **loop** repeats lines. `for` does it once per item in a list. We use loops for two things: to **wait** for something, and to **check every item**.

`verify` inspects the new kitchen. `record` signs the approval.

## Why it exists

Helm said "ready". Why check again? Because "ready" once does not prove that all is well:

- There may be fewer cooks than you need at the start.
- A cook may have fainted and come back (a restart).
- A fridge may be missing.

And if an approval is not written down, nobody can trust it tomorrow.

## When to use it, and when not to

**Use a waiting loop** for things that take an unknown time. Always give it a limit.

**Do not** use one long `sleep 300` instead. It wastes time when things are fast and still fails when they are slow.

## Real-life example

A health inspector visits. Are at least two cooks at work? Does every fridge run? Did anyone faint today? Only when all answers are good does the inspector sign and date the certificate.

## Industry example

ShopFlow keeps an audit log for each pod on its own disk. If a disk is not connected, the shop may look fine while records are lost. So a check of the disks is part of every release.

## Diagram: `verify`

```text
     How many cooks do I need at least?  (HPA minimum, or else 1)
                     |
        +----------> |
        |   wait for the rollout
        |            |
        |   enough cooks ready? ---yes---> leave the loop
        |            | no
        |   was it try 30? ---yes---> STOP with an error
        |            | no
        +--- sleep 10 seconds
                     .
     after the loop: .
                     v
     every fridge "Bound"?   ---no---> STOP
                     | yes
     every restart count 0?  ---no---> STOP
                     | yes
     print the table: all good
```

## Code: `verify`, lines 66–90

```bash
verify() {
  local release="shopflow-$SLOT" selector min ready phases restarts value attempt
  selector="app.kubernetes.io/instance=$release"
  min=$(kubectl get hpa "$release" -n "$NAMESPACE" --ignore-not-found -o jsonpath='{.spec.minReplicas}')

  # Wait until all pods are updated and Ready (startup and readiness probes passed).
  for attempt in $(seq 1 30); do
    kubectl rollout status "statefulset/$release" -n "$NAMESPACE" --timeout=10m
    ready=$(kubectl get statefulset "$release" -n "$NAMESPACE" -o jsonpath='{.status.readyReplicas}')
    if [ "${ready:-0}" -ge "${min:-1}" ]; then break; fi
    [ "$attempt" -lt 30 ] || fail "only ${ready:-0} of ${min:-1} pods are ready"
    sleep 10
  done

  phases=$(kubectl get pvc -n "$NAMESPACE" -l "$selector" -o jsonpath='{.items[*].status.phase}')
  [ -n "$phases" ] || fail "no PVC found for $release"
  for value in $phases; do [ "$value" = "Bound" ] || fail "a PVC is $value, not Bound"; done

  # A restart means a startup or liveness probe failed, or the application crashed.
  restarts=$(kubectl get pods -n "$NAMESPACE" -l "$selector" \
    -o jsonpath='{.items[*].status.containerStatuses[*].restartCount}')
  for value in $restarts; do [ "$value" = "0" ] || fail "a container restarted $value time(s)"; done

  kubectl get pods,pvc -n "$NAMESPACE" -l "$selector"
}
```

## Line by line: `verify`

**Line 67.** One filled box and seven empty private ones.

**Line 68.** A **label** is a tag that Kubernetes objects carry, and a **selector** is a filter on labels. Helm marks everything it creates with the release name. So this filter means "only things that belong to `shopflow-green`".

**Line 69** asks the HPA (the manager who hires cooks) for the minimum number. If there is no HPA, the answer is empty, and later `${min:-1}` turns that into 1.

**Line 72, `for attempt in $(seq 1 30); do`.** `seq 1 30` prints the numbers 1 to 30. The loop runs once for each. `attempt` holds the current number.

**Line 73** waits until Kubernetes says that all pods run the new version and are ready. Ready means that the pod passed its **probes** (small health questions that Kubernetes asks each pod).

**Line 74** asks how many pods are ready *now*.

**Line 75.** "Enough? Then leave the loop." `-ge` means greater or equal. `break` jumps out of the loop. When no pod is ready, Kubernetes leaves this field out, so the answer is empty. `${ready:-0}` turns empty into 0. Without it, comparing empty text as a number gives an error.

Why is line 73 not enough? A new kitchen may start with one cook, and that one is ready, so the rollout is "complete". A moment later the HPA asks for two. This loop waits for the second.

**Line 76.** "This is try 1 to 29, **or else** fail." On try 30 the test is false, so `fail` runs.

**Line 77** waits 10 seconds. That gives about 5 minutes of waiting in total (29 pauses × 10 seconds), plus the waiting inside line 73. **Line 78**, `done`, closes the loop.

This shape is worth learning by heart. `smoke-test.sh` uses the same one:

```text
   for attempt in 1..N
       try
       success?     --> break
       last try?    --> fail
       sleep
```

**Line 80** gets the state of every fridge (PVC). `[*]` means "all items". The answer is one line of text, such as `Bound Bound`. **Bound** means "connected to a real disk".

**Line 81.** No fridge at all is also a problem. Without this guard, the loop on line 82 would have nothing to check and would silently pass.

**Line 82** checks each word. **Here the missing quotes are on purpose.** `$phases` without quotes splits at spaces, so the loop sees one word at a time:

```text
   for value in $phases       [Bound]  [Bound]  [Pending]    3 rounds
   for value in "$phases"     [Bound Bound Pending]          1 round, wrong
```

**Lines 84–87** do the same with restart counts. The answer looks like `0 0`. Any other number means that a container crashed or failed a health check, even if it looks fine now.

An honest limit: if the list were empty, line 87 would check nothing and pass. Here line 75 already proved that at least one pod is ready, so the list cannot normally be empty.

**Line 89** prints a table for the log. No decision depends on it.

## Diagram: `record`

```text
     All checks passed, the food was tasted
                     |
     now = 2026-12-27T14:53:58Z
                     |
        +------------+--------------+
        v                           v
  sticky notes on the kitchen   a small file, deployment.json
  (the switch script reads)     (people read it in Azure DevOps)
```

## Code: `record`, lines 92–104

```bash
record() {
  local release="shopflow-$SLOT" now
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  # Written only after every check passed. The switch pipeline trusts only these.
  kubectl annotate statefulset "$release" -n "$NAMESPACE" --overwrite \
    shopflow.io/deployment-sequence="$BUILD_BUILDID" \
    shopflow.io/deployment-timestamp="$now" \
    shopflow.io/image-tag="$TAG"
  printf '{"slot":"%s","imageTag":"%s","chartVersion":"%s","sequence":"%s","time":"%s"}\n' \
    "$SLOT" "$TAG" "$CHARTVERSION" "$BUILD_BUILDID" "$now" \
    > "$BUILD_ARTIFACTSTAGINGDIRECTORY/deployment.json"
  echo "$release verified. Users still see the old slot until you run a switch pipeline."
}
```

## Line by line: `record`

**Line 94** takes the time. `-u` means **UTC** (the world's reference time), so a team in India and a team in Germany read the same clock. The `+...` part is the format: year-month-day, `T`, hours:minutes:seconds. The final `Z` tells readers that it is UTC.

**Line 96** writes sticky notes on the kitchen team. `--overwrite` means "replace a note if it already exists".

| Line | Note | Why |
|---|---|---|
| 97 | `deployment-sequence` | Azure's job number. It always grows, so "newest" means "highest number" |
| 98 | `deployment-timestamp` | For people |
| 99 | `image-tag` | Exactly which version was approved |

Why is the number used to find the newest, and not the time? Numbers are easy and safe to compare, and two jobs never share one.

**Lines 100–102** write a small **JSON** file (a common text format for data). `printf` is like filling in a form. Each `%s` is a gap, and the words after it fill the gaps in order. `\n` ends the line. `>` writes the result into a file.

```text
  printf  '{"slot":"%s","imageTag":"%s", ...}'   "green"  "1.0.2" ...
                    ^              ^                |        |
                    +--------------|----------------+        |
                                   +-------------------------+
```

Why not `echo`? With JSON full of double quotes, `printf` stays readable, and the values stay apart from the form.

**Line 103** reminds the reader that guests still see the old menu.

## Output

From a real test on a temporary Kubernetes cluster (columns shortened):

```text
statefulset rolling update complete 2 pods at revision shopflow-blue-5bdfd8964...
NAME                  READY   STATUS    RESTARTS   AGE
pod/shopflow-blue-0   1/1     Running   0          80s
pod/shopflow-blue-1   1/1     Running   0          65s

NAME                                               STATUS   CAPACITY   AGE
persistentvolumeclaim/audit-logs-shopflow-blue-0   Bound    1Gi        80s
persistentvolumeclaim/audit-logs-shopflow-blue-1   Bound    1Gi        65s
```

```text
statefulset.apps/shopflow-blue annotated
shopflow-blue verified. Users still see the old slot until you run a switch pipeline.
```

The file `deployment.json`, from the pretend cluster:

```text
{"slot":"green","imageTag":"1.0.2","chartVersion":"0.4.0","sequence":"102","time":"2026-12-27T14:53:58Z"}
```

## Common errors

| Message | Meaning | Where to look |
|---|---|---|
| `only 1 of 2 pods are ready` | The second pod cannot start | `kubectl describe pod`, often not enough CPU or memory |
| `a PVC is Pending, not Bound` | No disk was connected | `kubectl describe pvc`, then the storage class |
| `a container restarted 3 time(s)` | A crash or a failed health check | `kubectl logs --previous` |

## Best practices

- Every waiting loop has a limit and a clear error.
- Check that a list is not empty before you loop over it.
- Record only after every check has passed.
- Use UTC in logs.

## Interview tips

- **"How do you know that a deployment is healthy?"** "I check four things: the rollout finished, the ready pods reach the HPA minimum, every PVC is Bound, and there are no restarts. Then a smoke test. Only then do I write the approval annotations."
- **"How do you wait for something in a script?"** "A bounded retry loop: try, break on success, fail on the last attempt, sleep."

## Exercise

1. How many times does the loop run if two pods are ready on the first try?
2. What is `"${ready:-0}"` when Kubernetes returns nothing?
3. Why does line 82 have no quotes around `$phases`?

## Mini lab

Cooks arrive one by one, then the fridges are checked, then the note is written:

```bash
cat > inspect.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
fail() { echo "ERROR: $*" >&2; exit 1; }
fridges=${1:-"Bound Bound"}

cooks=0
for attempt in $(seq 1 5); do
  echo "attempt $attempt: $cooks of 2 cooks are ready"
  if [ "$cooks" -ge 2 ]; then break; fi
  [ "$attempt" -lt 5 ] || fail "the cooks never arrived"
  cooks=$((cooks + 1))      # one more cook arrives
  sleep 1
done

for value in $fridges; do [ "$value" = "Bound" ] || fail "a fridge is $value, not Bound"; done

now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
printf '{"slot":"%s","time":"%s"}\n' "green" "$now" > record.json
cat record.json
EOF
```

```bash
bash inspect.sh
```

```text
attempt 1: 0 of 2 cooks are ready
attempt 2: 1 of 2 cooks are ready
attempt 3: 2 of 2 cooks are ready
{"slot":"green","time":"2026-12-27T14:51:19Z"}
```

Now with a broken fridge:

```bash
bash inspect.sh "Bound Pending"
```

```text
attempt 1: 0 of 2 cooks are ready
attempt 2: 1 of 2 cooks are ready
attempt 3: 2 of 2 cooks are ready
ERROR: a fridge is Pending, not Bound
```

## Challenge

Change the lab so that the cooks never arrive. Which line stops the script, and after how many attempts?

## Summary

`verify` waits with a limit, then checks every fridge and every cook. `record` writes the approval that the switch script will trust.

> **One-Minute Mental Model**
>
> 1. Try, success? break. Last try? fail. Sleep. Repeat.
> 2. Enough pods? (`-ge` the minimum)
> 3. Every PVC `Bound`?
> 4. Every restart count `0`?
> 5. Then write three notes: number, time, version.
> 6. No notes means no guests.

**Remember it like this:** *Wait with a limit. Check every item. Sign last.*

**If you forget everything else, remember this**

- A loop without a limit can hang forever.
- `for x in $list` without quotes goes word by word.
- The approval is written last, so it can be trusted.

| People confuse | with | The difference |
|---|---|---|
| `break` | `exit` | `break` leaves the loop. `exit` ends the script. |
| Running | Ready | Running means that the program started. Ready means that it can serve guests. |

---

# Module 7: The food taster

## Concept

A **smoke test** is a short, quick test of the most important things. The name comes from electronics: switch the device on and see whether smoke comes out. If it does, you do not need the detailed tests.

`smoke-test.sh` behaves like a real visitor. It opens the web page and checks that the right version answers.

## Why it exists

In Module 6, Kubernetes said "the pods are ready". That is the kitchen talking about itself. It does not prove that a guest gets the correct dish. Maybe the old version is still running. Maybe the page shows an error. Only tasting tells you.

## When to use it, and when not to

**Use one** after every deployment and after every switch.

**Do not** put long, detailed tests here. Those belong in the build pipeline, before the image is made. A smoke test should take seconds.

## Real-life example

The chef takes one spoon before the plate goes out. The chef does not eat the whole meal.

## Industry example

The same script is used twice, in two **modes**:

- `slot`: taste **inside the kitchen**, before any guest is involved.
- `url`: taste **at the guest's table**, through the front door, after the sign was turned.

## Diagram

```text
  MODE "slot"  (called by the release pipeline, and before a switch)

    agent                         cluster
   +--------------+   tunnel   +------------------------+
   | curl         |===========>| Service shopflow-green |---> pod
   | 127.0.0.1    |  (kubectl  +------------------------+
   | port 18080   |   port-forward)
   +--------------+            the front door is NOT used


  MODE "url"  (called after the sign was turned)

    agent                         cluster
   +--------------+  internet  +------+     +---------+     +-----+
   | curl         |----------->| door |---->| Service |---->| pod |
   +--------------+            | sign |     +---------+     +-----+
                               +------+
                               the same road that every guest takes
```

## Code, part 1: prepare (lines 4–18)

```bash
set -euo pipefail

mode=$1
where=$2
version=${3%-*}   # 1.0.5-ab12cd3 -> 1.0.5 (the version printed on the page)

if [ "$mode" = "slot" ]; then
  # A temporary tunnel from the agent to the slot's Service, through the Kubernetes API.
  kubectl port-forward -n "$NAMESPACE" "service/shopflow-$where" 18080:80 >/dev/null &
  tunnel=$!
  trap 'kill "$tunnel" 2>/dev/null || true' EXIT
  base=http://127.0.0.1:18080
else
  base=$where
fi
```

## Line by line, part 1

**Lines 6–8** put the three arguments into named boxes. `where` is a colour in `slot` mode and a web address in `url` mode. `%-*` cuts off the commit part (Module 2).

**Line 12** opens a tunnel.

| Piece | Meaning |
|---|---|
| `kubectl port-forward` | Connect a door on my computer to a door in the cluster |
| `service/shopflow-$where` | The kitchen's phone line, for example `shopflow-green` |
| `18080:80` | My port 18080 leads to their port 80. (A **port** is a numbered door on a computer) |
| `>/dev/null` | Hide its normal messages. Errors are still shown |
| `&` | Run in the **background** |

About `&`: normally Bash waits until a command ends. A tunnel never ends by itself, so Bash would wait forever. `&` says "start it and go on with the next line".

**Line 13.** `$!` is the number (**process ID**) of the program just started in the background. We keep it so that we can stop the tunnel later.

**Line 14, `trap '...' EXIT`** means "whenever this script ends, for any reason, run this first". It is a promise to clean up.

```text
   script ends normally   ---+
   fail "..." was called  ---+--->  the trap runs: kill the tunnel  --->  really end
   set -e stopped it      ---+
```

- `kill "$tunnel"` asks the tunnel to stop.
- `2>/dev/null || true` means "if it is already gone, that is fine, stay quiet".
- The single quotes matter. They keep the text frozen, and `$tunnel` is opened only when the trap runs.
- The exit code is kept. A failed test stays failed, even though the clean-up worked.

Without this line, every release would leave a forgotten tunnel on the agent. The next run could not open port 18080.

**Line 15.** `127.0.0.1` always means "this computer". **Lines 16–18.** In `url` mode there is no tunnel. The address is what you gave.

## Code, part 2: two helpers (lines 20–22)

```bash
fail() { echo "SMOKE TEST FAILED: $*" >&2; exit 1; }
# The demo user cookie skips the login page.
get() { curl -sS -m 10 -H 'Cookie: shopflow_user=asha' "$@"; }
```

**Line 20.** The same emergency brake as in Module 3, with a different text.

**Line 22** creates `get`, a short name for a long command. **curl** opens a web address from the terminal.

| Piece | Meaning |
|---|---|
| `-s` | Silent: no progress bar |
| `-S` | But still show errors |
| `-m 10` | Give up after 10 seconds |
| `-H 'Cookie: ...'` | Send this extra line. The shop sees a demo user and skips the login page. It is not a password |
| `"$@"` | Pass on everything that was given to `get`, each argument kept in one piece |

So `get -f "$base/"` becomes `curl -sS -m 10 -H '...' -f "$base/"`.

## Code, part 3: wait for the right version (lines 24–30)

```bash
# Retry: the tunnel needs a moment to open, and Traefik a moment to see a change.
for attempt in $(seq 1 20); do
  page=$(get -f "$base/" 2>/dev/null || true)
  if [[ "$page" == *">Version $version<"* ]]; then break; fi
  [ "$attempt" -lt 20 ] || fail "$base does not serve version $version"
  sleep 3
done
```

## Line by line, part 3

This is the retry shape from Module 6: try, break, fail on the last try, sleep.

**Line 26** downloads the page into the box `page`. `-f` tells curl to give thumbs down when the website answers with an error such as 500. At the start the tunnel is not open yet, so the first try often fails. That is normal, so `|| true` says "go on", and `2>/dev/null` keeps the log clean.

**Line 27** searches the page for the version. `*` on both sides means "anything before and after". The page's HTML contains something like `<span>Version 1.0.5</span>`.

Why `>Version 1.0.5<` with the brackets? Without them, looking for `1.0.5` would also match `1.0.50`. The `<` right after it makes sure that the number ends there.

**Line 28** gives up after 20 tries. **Line 29** waits 3 seconds. Together that is about one minute (19 pauses × 3 seconds). A measured failing run took 58 seconds.

## Code, part 4: the other checks (lines 32–37)

```bash
get -f -o /dev/null "$base/shopflow/health" || fail "readiness URL"
get -f -o /dev/null "$base/shopflow/isalive" || fail "liveness URL"
code=$(get -o /dev/null -w '%{http_code}' "$base/books")
[ "$code" = "404" ] || fail "unknown page returned $code, expected 404"

echo "Smoke test passed: $base serves version $version"
```

## Line by line, part 4

**Lines 32–33** open the two health addresses. `-o /dev/null` throws the page away, because we need only the thumb.

**Line 34** opens a page that does not exist. `-w '%{http_code}'` prints only the **status code**: 200 means fine, 404 means not found, 500 means that the server has an error. There is no `-f` here, because this time we *want* the 404.

**Line 35.** Why test a missing page? The shop promises to answer 404 for unknown pages. If it answered 200, some wrong server might be answering everything.

**Line 37** is reached only if every check passed.

## Output

```text
Smoke test passed: http://127.0.0.1:18080 serves version 1.0.1
```

A failure:

```text
SMOKE TEST FAILED: http://127.0.0.1:18099 does not serve version 2.0.0
```

## Common errors

| Symptom | Likely cause | Check |
|---|---|---|
| `does not serve version ...` in `slot` mode | The tunnel did not open, or the pod runs another version | The kubectl message just above it |
| `does not serve version ...` in `url` mode | The sign points elsewhere, or DNS is wrong | Open the address in a browser |
| `address already in use` | Port 18080 is taken | `lsof -i :18080` |

An honest limit: `port-forward` to a Service connects to **one** pod of that kitchen. So `slot` mode tastes one cook's food, not everyone's. Module 6 checked that all of them are ready.

## Best practices

- Test the version, not only "a page came back".
- Test one thing that must fail, such as the 404.
- Clean up with `trap`, right after you start something in the background.

## Interview tips

- **"How do you test a version before users see it?"** "I port-forward to the inactive slot's Service and smoke-test it there. After the switch I run the same test through the public URL."
- **"What does `trap ... EXIT` do?"** "It runs clean-up code whenever the script ends, also after an error, and it keeps the original exit code."

## Exercise

1. What would happen without the `&` on line 12?
2. Why does line 34 not use `-f`?
3. Which exit code does the script give if the test fails but the clean-up works?

## Mini lab

This lab runs the **real** `smoke-test.sh` against a tiny pretend shop on your own computer. You need the project folder and Python 3.

```bash
cat > ~/shell-lab/shop.py <<'EOF'
# A pretend shop. Usage: python3 shop.py <port> <version>
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
port, version = int(sys.argv[1]), sys.argv[2]
class Shop(BaseHTTPRequestHandler):
    def do_GET(self):
        good = self.path in ("/", "/shopflow/health", "/shopflow/isalive")
        self.send_response(200 if good else 404)
        self.end_headers()
        self.wfile.write(f"<p>Version {version}</p>".encode())
    def log_message(self, *args): pass
HTTPServer(("127.0.0.1", port), Shop).serve_forever()
EOF
```

Go to the project folder and start the shop in the background:

```bash
python3 ~/shell-lab/shop.py 18099 1.0.5 &
```

Taste it:

```bash
bash pipelines/scripts/smoke-test.sh url http://127.0.0.1:18099 1.0.5-ab12cd3
```

```text
Smoke test passed: http://127.0.0.1:18099 serves version 1.0.5
```

Now ask for a version that is not there. This takes about a minute, because the script really tries 20 times:

```bash
bash pipelines/scripts/smoke-test.sh url http://127.0.0.1:18099 2.0.0; echo "exit code: $?"
```

```text
SMOKE TEST FAILED: http://127.0.0.1:18099 does not serve version 2.0.0
exit code: 1
```

Stop the shop. In your terminal, `$!` still holds its number:

```bash
kill $!
```

## Challenge

Change `shop.py` so that it answers 200 for every page. Which line of `smoke-test.sh` notices, and what does it say?

## Summary

The smoke test opens the shop like a guest, waits up to a minute for the right version, checks the health pages, and checks that a wrong page gives 404. It always closes its tunnel.

> **One-Minute Mental Model**
>
> 1. Two modes: `slot` (inside the kitchen) and `url` (at the table).
> 2. `&` runs the tunnel in the background, and `$!` is its number.
> 3. `trap ... EXIT` promises to close it.
> 4. Up to 20 tries: does the page say `Version X`?
> 5. Health page, alive page, and a 404 page.

**Remember it like this:** *Open the tunnel, promise to close it, taste.*

**If you forget everything else, remember this**

- Ready is what the kitchen says. The smoke test is what the guest gets.
- Every `&` needs a `trap`.
- Check the exact version.

| People confuse | with | The difference |
|---|---|---|
| Smoke test | Health probe | A probe is Kubernetes asking one pod all day long. A smoke test is your pipeline asking the whole shop once. |
| `&` | `&&` | `&` runs in the background. `&&` means "and if that worked, then". |

---

# Module 8: Choose where the sign points

## Concept

The first half of `switch-ingress.sh` prepares the switch. It builds two helper cards and answers one question: *which kitchen should the sign point to?*

Its new idea is the **heredoc**: a way to write a whole document inside a script, with gaps that variables fill in.

## Why it exists

The Ingress is described in a YAML text (**YAML**: a simple text format for settings, where spaces show the structure). You could keep one file for blue and one for green. But then you have two almost equal files, and one day someone changes only one of them. A heredoc is one text with a gap for the colour.

## When to use it, and when not to

**Use a heredoc** for a short text with a few gaps.

**Do not** use it for large or complicated sets of files. That is what Helm is for.

## Real-life example

A certificate template: "This certifies that ______ has completed the course." One template, any name.

## Industry example

ShopFlow has three switch pipelines: latest, blue and green. All three call this same script and pass one different word.

## Diagram: how the target is chosen

```text
                    switch-ingress.sh  <word>
                             |
          +------------------+------------------+
          |                  |                  |
       "blue"             "latest"          "green"
          |                  |                  |
          |     read both job numbers           |
          |      blue=101   green=102           |
          |                  |                  |
          |        both empty? ---> STOP        |
          |                  |                  |
          |       the higher number wins        |
          |                  |                  |
          +-----------> new = ... <-------------+
```

## Code, part 1: start (lines 4–8)

```bash
set -euo pipefail

target=${1:?use latest, blue or green}
here=$(dirname "$0")
fail() { echo "ERROR: $*" >&2; exit 1; }
```

**Line 6** requires one word, or else stops. **Line 7** remembers the script's own folder, so that it can find `smoke-test.sh`. **Line 8** is the emergency brake.

## Code, part 2: read a sticky note (lines 10–14)

```bash
# annotation <kind> <name> <key>  -> value of shopflow.io/<key>, empty if missing
annotation() {
  kubectl get "$1" "$2" -n "$NAMESPACE" --ignore-not-found \
    -o jsonpath="{.metadata.annotations.shopflow\.io/$3}"
}
```

This is a helper that reads any sticky note. Its three words are the kind of object, its name, and the note's name.

```text
   annotation  statefulset  shopflow-blue  image-tag
                   $1            $2           $3
        "On the kitchen team shopflow-blue, read the note image-tag"
```

**Line 13** uses double quotes, because `$3` must be opened. In `pick_slot` (Module 5) the address was fixed, so single quotes were right there.

The function prints its answer, and `$( )` collects it. That is how a Bash function "returns" text.

If the object or the note does not exist, the answer is empty and the thumb is up. If the cluster cannot be reached, the thumb is down and the script stops.

## Code, part 3: write the sign (lines 16–40)

```bash
# Creates the shared Ingress, or changes the Service it points to.
apply_ingress() {
  kubectl apply -f - <<EOF
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: shopflow
  namespace: $NAMESPACE
  annotations:
    shopflow.io/active-slot: "$1"
spec:
  ingressClassName: traefik
  rules:
    - host: $PUBLICHOST
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: shopflow-$1
                port:
                  number: 80
EOF
}
```

## Line by line, part 3

**Line 18** has three parts:

| Piece | Meaning |
|---|---|
| `kubectl apply` | "Make the cluster look like this description". It creates the object, or changes it |
| `-f -` | Read the description from a file. `-` means "not a real file, I will hand it to you directly" |
| `<<EOF` | Hand over all following lines, until a line that says only `EOF` |

`EOF` is just a word (it stands for "end of file"). Any word works. The closing word must stand alone at the very start of its line. That is why line 39 is not indented.

**Quoted or not?** This small detail matters a lot:

| You write | Are the gaps filled? |
|---|---|
| `<<EOF` | Yes: `$NAMESPACE` becomes `shopflow` |
| `<<'EOF'` | No: the text stays exactly as typed |

This script needs filled gaps. Our labs use `<<'EOF'`, because there the `$` signs must land in the new file unchanged.

**Lines 19–38** are the sign itself:

| Line | Text | Meaning |
|---|---|---|
| 19–20 | `apiVersion`, `kind` | Which type of object this is |
| 22–23 | `name`, `namespace` | Its name and area |
| 25 | `active-slot: "$1"` | **The note.** `pick_slot` reads it in the next release |
| 27 | `ingressClassName: traefik` | Which doorman handles this sign. **Traefik** is the program that receives visitors |
| 29 | `host` | Only for this website name |
| 32–33 | `path: /`, `Prefix` | All pages that start with `/`, so every page |
| 36 | `name: shopflow-$1` | **The arrow.** The Service that gets the guests |
| 38 | `number: 80` | The Service's port |

`$1` appears twice, in the note and in the arrow. Both change in **one** command. So the note and the arrow can never disagree, not even for a second. This is the best design decision in the file.

## Code, part 4: read today's situation (lines 42–44)

```bash
live=$(annotation ingress shopflow active-slot)
live_version=$(annotation ingress shopflow active-version)
previous_version=$(annotation ingress shopflow previous-version)
```

Before changing anything, the script writes down how things are now. `live` is needed to turn back if something goes wrong. The two versions are needed for the history. At the very first switch, all three are empty.

## Code, part 5: choose the new kitchen (lines 46–55)

```bash
case "$target" in
  blue|green) new=$target ;;
  latest)
    blue=$(annotation statefulset shopflow-blue deployment-sequence)
    green=$(annotation statefulset shopflow-green deployment-sequence)
    [ -n "$blue$green" ] || fail "no verified deployment yet; run the release pipeline first"
    if [ "${blue:-0}" -gt "${green:-0}" ]; then new=blue; else new=green; fi
    ;;
  *) fail "use latest, blue or green" ;;
esac
```

## Line by line, part 5

**Line 47.** Inside a `case`, a single `|` means "or". For `blue` or `green`, simply use that word.

**Lines 49–50** read the job number that `record` wrote on each kitchen (Module 6). A kitchen that was never approved has no number.

**Line 51.** `"$blue$green"` glues both texts together. If the result is empty, both were empty. It is a short way to ask "is there at least one?".

**Line 52.** `${blue:-0}` turns "no number" into 0, and `-gt` compares. The higher number is the newer approved deployment.

| blue | green | Result |
|---|---|---|
| 101 | (empty) | 101 > 0, so blue |
| 101 | 102 | 101 > 102 is false, so green |
| 103 | 102 | blue |
| (empty) | (empty) | stopped at line 51 |

**Line 54** catches everything else.

## Output

If no kitchen was ever approved:

```text
ERROR: no verified deployment yet; run the release pipeline first
```

If you forget the word:

```text
pipelines/scripts/switch-ingress.sh: line 6: 1: use latest, blue or green
```

## Common errors

| Mistake | Result | Fix |
|---|---|---|
| Spaces before the closing `EOF` | Bash does not see the end | Put `EOF` at the start of the line |
| `<<'EOF'` when you need gaps filled | The cluster receives the text `$NAMESPACE` | Use `<<EOF` |
| Comparing empty text with `-gt` | `integer expression expected` | `${x:-0}` |

## Best practices

- Read the current state before you change it.
- Change things that belong together in one command.
- Let one script accept a word, instead of keeping three copies.

## Interview tips

- **"What is the 'latest' deployment in your setup?"** "The slot with the highest deployment sequence annotation. It is the pipeline's build ID, and it is written only after all checks passed. An unverified slot has no number, so it can never win."
- **"Why is the active slot stored on the Ingress?"** "The Ingress is what really decides where traffic goes. Keeping the note there, and changing both in one apply, means they cannot drift apart."

## Exercise

1. What does `annotation ingress shopflow active-slot` print when no Ingress exists?
2. blue has number 98 and green has 101. What does `latest` choose?
3. Why is `EOF` on line 39 not indented?

## Mini lab

```bash
cat > sign.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
target=${1:?use latest, blue or green}
fail() { echo "ERROR: $*" >&2; exit 1; }
# label <kitchen> -> the job number written on that kitchen, empty if missing
label() { cat "$1.number" 2>/dev/null || true; }

make_sign() {
  cat <<END
WELCOME TO THE RESTAURANT
Please go to the kitchen: $1
END
}

case "$target" in
  blue|green) new=$target ;;
  latest)
    blue=$(label blue)
    green=$(label green)
    [ -n "$blue$green" ] || fail "no kitchen is approved yet"
    if [ "${blue:-0}" -gt "${green:-0}" ]; then new=blue; else new=green; fi
    ;;
  *) fail "use latest, blue or green" ;;
esac
make_sign "$new"
EOF
```

```bash
bash sign.sh latest
echo 101 > blue.number; bash sign.sh latest
echo 102 > green.number; bash sign.sh latest
```

```text
ERROR: no kitchen is approved yet
WELCOME TO THE RESTAURANT
Please go to the kitchen: blue
WELCOME TO THE RESTAURANT
Please go to the kitchen: green
```

## Challenge

In `make_sign`, change `<<END` to `<<'END'` and run it again. What changes, and why?

## Summary

One helper reads notes and one writes the sign from a template. Then the script notes the current state and picks the new kitchen: by name, or by the highest approved number.

> **One-Minute Mental Model**
>
> 1. `annotation` reads one sticky note.
> 2. `apply_ingress` fills the sign template: note and arrow together.
> 3. Write down what is live now.
> 4. `blue` or `green`: use that word.
> 5. `latest`: the highest approved number wins.
> 6. No approval anywhere: stop.

**Remember it like this:** *Note and arrow, one command.*

**If you forget everything else, remember this**

- `<<EOF` fills the gaps. `<<'EOF'` does not.
- "Latest" means the latest **approved**, not the latest attempted.
- Write down the old state before you change it.

| People confuse | with | The difference |
|---|---|---|
| Ingress | Service | The Service is a kitchen's phone line inside the building. The Ingress is the sign for guests from outside. |
| `<<` | `<` | `<<EOF` takes the text that follows in the script. `< file` takes the text from a file. |

---

# Module 9: Turn the sign safely

## Concept

The second half of `switch-ingress.sh` does the one thing that guests feel. It follows a pattern you can use for any risky change:

**check → change → check again → undo if bad → write it down**

## Why it exists

Hours may pass between the release and the switch. A cook may have become ill in the meantime. So "it was fine this morning" is not enough. And even if everything looks good inside, the road from the front door may have a problem. So the script checks both before and after.

## When to use it, and when not to

**Use this pattern** for every change that users can feel: traffic, DNS, settings.

**It is not enough** when a change cannot be undone, such as deleting data. There you need a backup first.

## Real-life example

You repaint the sign at the door. You watch the first guest walk in. If the guest comes back confused, you turn the sign back at once, and only then look for the reason.

## Industry example

This is an **automatic rollback**. Nobody has to wake up at night to turn the sign back. The script needs about a minute to notice, and then turns it back by itself.

## Diagram

```text
   BEFORE THE SWITCH (guests feel nothing)
   +------------------------------------------------+
   | 1. Is there an approval note?          58-59   |
   | 2. Is the approved version running?    60-63   |
   | 3. Is the rollout complete?            64      |----- any "no" ---> STOP
   | 4. Does the phone line reach ready             |       sign not touched
   |    cooks of the right kitchen?         65-68   |
   | 5. Smoke test inside the kitchen       69      |
   +------------------------------------------------+
                       | all yes
                       v
   THE SWITCH           apply_ingress "$new"                 72
                       |
                       v
   AFTER THE SWITCH    smoke test through the front door     74
              /                          \
           good                          bad
            |                             |
   write the history   84-87      turn the sign back          76
   "Live: green ..."   88         and end with an error       79
```

## Code, part 1: check before (lines 57–69)

```bash
# Check the new colour before any user reaches it.
sequence=$(annotation statefulset "shopflow-$new" deployment-sequence)
[ -n "$sequence" ] || fail "shopflow-$new has no verified deployment"
tag=$(annotation statefulset "shopflow-$new" image-tag)
image=$(kubectl get statefulset "shopflow-$new" -n "$NAMESPACE" \
  -o jsonpath='{.spec.template.spec.containers[0].image}')
[ "$image" = "$IMAGEREPOSITORY:$tag" ] || fail "shopflow-$new runs $image, expected tag $tag"
kubectl rollout status "statefulset/shopflow-$new" -n "$NAMESPACE" --timeout=2m
pods=$(kubectl get endpointslices -n "$NAMESPACE" -l "kubernetes.io/service-name=shopflow-$new" \
  -o jsonpath='{.items[*].endpoints[?(@.conditions.ready==true)].targetRef.name}')
[ -n "$pods" ] || fail "Service shopflow-$new has no ready pod"
for pod in $pods; do [[ "$pod" == "shopflow-$new-"* ]] || fail "Service selects the wrong pod: $pod"; done
bash "$here/smoke-test.sh" slot "$new" "$tag"
```

## Line by line, part 1

**Lines 58–59: is there an approval?** `record` wrote it, and `deploy` removes it at the start of every change. So a half-finished kitchen has none and is refused here. This also protects you when someone chooses `blue` by hand.

**Lines 60–63: is the approved version really running?**

- Line 60 reads the approved version from the note, for example `1.0.2`.
- Lines 61–62 ask which image the kitchen uses. `containers[0]` means "the first container". Computers count from 0.
- Line 63 compares them. If someone changed the image by hand after the approval, they differ, and the script stops.

**Line 64** waits up to 2 minutes for all pods. If they are not ready, kubectl gives thumbs down, and `set -e` stops the script. No `|| fail` is needed.

**Lines 65–66: who really answers the phone line?** An **EndpointSlice** is Kubernetes' list of the pods behind a Service. The part `[?(@.conditions.ready==true)]` is a filter: "only those that are ready".

```text
   Service shopflow-green
        |
   EndpointSlice:   shopflow-green-0   ready: true    <-- kept
                    shopflow-green-1   ready: false   <-- filtered out
```

**Line 67** refuses an empty list. **Line 68** checks that each pod belongs to the right kitchen: the name must start with `shopflow-green-`. If the green phone line rang in the blue kitchen, the switch would look fine and change nothing. As in Module 6, `$pods` has no quotes, so that the loop goes word by word.

**A true story.** While making this guide, the pretend kubectl in Module 10 had a bug and returned `get-0` as a pod name. Line 68 stopped the switch:

```text
ERROR: Service selects the wrong pod: get-0
```

That is exactly what guards are for. They catch the mistakes you did not expect.

**Line 69** runs the smoke test inside the new kitchen. `$here` finds the neighbour script. If it fails, `set -e` stops the script, and the sign has not moved.

## Code, part 2: switch, check, undo (lines 71–80)

```bash
echo "Switching traffic: ${live:-nothing} -> $new (version $tag)"
apply_ingress "$new"

if ! bash "$here/smoke-test.sh" url "$PUBLICURL" "$tag"; then
  if [ -n "$live" ] && [ "$live" != "$new" ]; then
    apply_ingress "$live"
    echo "Switched back to $live"
  fi
  fail "the public URL did not serve $tag"
fi
```

## Line by line, part 2

**Line 71** says what will happen. `${live:-nothing}` prints `nothing` at the very first switch.

**Line 72** turns the sign. From this moment, guests go to the new kitchen. Nothing is stopped or deleted. The old kitchen keeps running, which is why turning back is so fast.

**Line 74.** `!` turns the thumb around. Read it as "if the taster does **not** succeed". Because the test stands inside an `if`, `set -e` does not stop the script here. We want to stay alive so that we can turn the sign back.

**A master-level detail.** Why `bash smoke-test.sh` and not a function? Inside an `if`, Bash switches `set -e` off for the whole function that you call there. A failing line in the middle would be ignored. A separate `bash` is its own program with its own `set -e`. Both were tested:

```text
   if ! my_function      false in the middle  -->  "still running", "looks ok"   WRONG
   if ! bash child.sh    false in the middle  -->  stops, "failed, handled"      RIGHT
```

**Line 75** asks two questions. `&&` means that both must be true: there was an old kitchen, **and** it is a different one. At the first switch ever, there is nothing to go back to.

**Line 76** is the whole rollback: the same function with the old colour.

**Line 79** still fails, even after a successful turn back. The switch did not work, so the pipeline must be red. A green result would be a lie.

An honest limit: if the very first switch fails, the sign stays on the new kitchen, because there is no old one.

## Code, part 3: write the history (lines 82–88)

```bash
# Remember what was live before, for the rollback pipeline.
if [ -n "$live_version" ] && [ "$live_version" != "$tag" ]; then previous_version=$live_version; fi
kubectl annotate ingress shopflow -n "$NAMESPACE" --overwrite \
  shopflow.io/active-version="$tag" \
  shopflow.io/previous-version="$previous_version" \
  shopflow.io/switched-at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "Live: $new, version $tag (previous: ${previous_version:-none})"
```

## Line by line, part 3

**Line 83** decides what "previous" means. If the version really changed, the old live version becomes the previous one. If you switch to the same version again, the older history stays. Otherwise "previous" would become equal to "current", and a rollback would go nowhere.

| Live before | New | Previous note before | Previous note after |
|---|---|---|---|
| (none) | 1.0.1 | (none) | (none) |
| 1.0.1 | 1.0.2 | (none) | 1.0.1 |
| 1.0.2 | 1.0.2 | 1.0.1 | 1.0.1 (kept) |

**Lines 84–87** write three notes on the sign. The rollback pipeline mentioned in the comment is planned but not written yet. These notes are ready for it.

You may wonder: does `apply_ingress` delete these notes at the next switch, because they are not in its template? No. `kubectl apply` changes only the fields that it set itself. Notes added by `kubectl annotate` stay.

**Line 88** is the final report.

## Output

From the real test on a temporary Kubernetes cluster:

```text
Smoke test passed: http://127.0.0.1:18080 serves version 1.0.2
Switching traffic: blue -> green (version 1.0.2)
Smoke test passed: http://shopflow.localhost:18081 serves version 1.0.2
Live: green, version 1.0.2 (previous: 1.0.1)
```

And with a public address that was broken on purpose:

```text
Switching traffic: blue -> green (version 1.0.2)
SMOKE TEST FAILED: http://127.0.0.1:1 does not serve version 1.0.2
Switched back to blue
ERROR: the public URL did not serve 1.0.2
```

## Common errors

| Message | Meaning | What to do |
|---|---|---|
| `has no verified deployment` | The release did not finish | Run the release pipeline again |
| `runs ..., expected tag ...` | Someone changed the image by hand | Release again, so that the approval matches |
| `has no ready pod` | All pods are unhealthy | Look at the pods and their logs |
| `the public URL did not serve ...` | DNS, load balancer or Traefik problem | The old kitchen serves again. Investigate calmly |

## Best practices

- Check again right before the change, even if it was fine earlier.
- Test through the same road that users take.
- Undo first, investigate later.
- A rolled-back change is still a failed change. Report it as red.

## Interview tips

- **"How do you roll back?"** "The old slot keeps running, so rollback is one change on the Ingress. The switch script also does it automatically: it smoke-tests the public URL after the switch and switches back if that fails."
- **"What happens to users during the switch?"** "New requests go to the new slot once the proxy sees the change." For ShopFlow, add honestly: "The cart lives in the pod's memory, so carts are lost at a switch. In production I would keep sessions in a shared store such as Redis."

## Exercise

1. Which lines change something that guests can feel?
2. Why does the script end with an error although it turned the sign back?
3. `live=green`, and someone switches to `green` again. The public test fails. Does line 76 run?

## Mini lab

A sign, a taster, and an automatic turn back:

```bash
cat > taster.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[ "$(cat "$1.food")" = "good" ]
echo "Taster: $1 is good"
EOF
cat > turn.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
new=${1:?which kitchen?}
fail() { echo "ERROR: $*" >&2; exit 1; }
live=$(cat sign.txt)
echo "Turning the sign: $live -> $new"
echo "$new" > sign.txt
if ! bash taster.sh "$new"; then
  echo "$live" > sign.txt
  echo "Turned the sign back to $live"
  fail "guests did not get good food from $new"
fi
echo "Live: $new"
EOF
```

```bash
echo blue > sign.txt; echo good > green.food; echo burnt > blue.food
bash turn.sh green
bash turn.sh blue
cat sign.txt
```

```text
Turning the sign: blue -> green
Taster: green is good
Live: green
Turning the sign: green -> blue
Turned the sign back to green
ERROR: guests did not get good food from blue
green
```

## Challenge

`turn.sh` tastes only after turning the sign. Add a taste **before** it, like line 69 in the real script. What is better for the guests now?

## Summary

Check five things, turn the sign, test at the front door, turn back if it is bad, and write the history.

> **One-Minute Mental Model**
>
> 1. Approved? Right version? Ready? Right cooks? Tastes good?
> 2. Turn the sign (one command).
> 3. Taste at the front door.
> 4. Bad: turn back and report red.
> 5. Good: write active, previous and time.

**Remember it like this:** *Check, change, check, undo, record.*

**If you forget everything else, remember this**

- The old kitchen keeps running, so going back is fast.
- `if ! command` means "if it did not work".
- A successful undo is still a failed change.

| People confuse | with | The difference |
|---|---|---|
| Switch back | Redeploy the old version | Switching back moves the sign and takes seconds. Redeploying cooks again and takes minutes. |
| `!` in `if ! cmd` | `!=` | `!` turns a thumb around. `!=` compares two texts. |

---

# Module 10: Master level

## Concept

You now know every line. A master does one more thing: follows one value through the whole system and can say what happens when any part breaks.

## Why it matters

At work, nobody asks "what does line 52 do?". They ask "the release is red, are customers affected?". To answer in ten seconds, you need the whole picture in your head.

## When to use this module

Read it when Modules 1 to 9 feel familiar. Come back before an interview, and when a pipeline turns red.

## Real-life example

A new cook knows the recipes. The head chef knows what happens to the whole evening if the oven breaks at eight o'clock.

## Industry example: one release from start to finish

Blue serves version `1.0.1`. We release `1.0.2` with job number `102`, and then switch.

| # | Step | What it reads | What it decides or does | What it leaves behind |
|---|---|---|---|---|
| 1 | `check-cluster` | Node names | Starts with `aks-`: go on | Nothing |
| 2 | `resolve-tag` | The requested tag, the registry | `1.0.2` has a good shape and exists | `$TAG=1.0.2` |
| 3 | `pick-slot` | The note on the sign: `blue` | The free kitchen is green | `$SLOT=green` |
| 4 | `deploy` | `$TAG`, `$SLOT`, the chart | Removes green's old approval, installs `shopflow-green` | Green runs `1.0.2` |
| 5 | `verify` | Pods, PVCs, restarts | All fine | A table in the log |
| 6 | `smoke-test.sh slot` | The page through the tunnel | It says `Version 1.0.2` | Nothing, and the tunnel is closed |
| 7 | `record` | `$TAG`, the job number | Everything passed, so sign it | Notes on green: `102`, time, `1.0.2` |
| | **Guests still get 1.0.1 from blue** | | | |
| 8 | `switch-ingress.sh latest` | Numbers: blue 101, green 102 | Green is newer | `new=green` |
| 9 | the same script | Notes, image, pods, page | All five checks pass | Nothing |
| 10 | the same script | The sign template | Turns the sign | Sign: green |
| 11 | `smoke-test.sh url` | The page through the front door | It says `Version 1.0.2` | Nothing |
| 12 | the same script | The versions | Writes the history | active `1.0.2`, previous `1.0.1` |

## Diagram: how the scripts talk to each other

The scripts never call each other across pipelines. They leave **sticky notes** on Kubernetes objects. This is the hidden skeleton of the whole design:

```text
   release.sh                KUBERNETES                    switch-ingress.sh
   ----------                ----------                    -----------------

   deploy   --removes--> +--------------------------+
   record   --writes---> | StatefulSet shopflow-*   | --reads--> choose "latest",
                         |  deployment-sequence     |            check the approval
                         |  deployment-timestamp    |
                         |  image-tag               |
                         +--------------------------+

   pick-slot <--reads--- +--------------------------+
                         | Ingress shopflow         | <--writes-- apply_ingress
                         |  active-slot             |
                         |  active-version          | <--writes-- history (84-87)
                         |  previous-version        |
                         |  switched-at             |
                         +--------------------------+
```

Read it as a circle: `record` writes what the switch reads, and the switch writes what the next `pick-slot` reads.

Inside one pipeline, the steps pass values with `##vso[task.setvariable ...]`. Between pipelines, only the notes in Kubernetes remain.

## The complete mind map

```text
                              SHOPFLOW RELEASE
                                     |
      +------------------------------+------------------------------+
      |                              |                              |
 release.sh                    smoke-test.sh                switch-ingress.sh
 "cook in the free kitchen"    "taste"                      "turn the sign"
      |                              |                              |
      +-- check-cluster              +-- slot: tunnel               +-- choose
      |     right building?          |     & , $! , trap            |     blue | green | latest
      +-- resolve-tag                +-- url: front door            +-- check before
      |     shape + exists           +-- 20 tries: version          |     note, image, rollout,
      +-- pick-slot                  +-- health, isalive            |     endpoints, taste
      |     the other kitchen        +-- unknown page = 404         +-- apply_ingress
      +-- deploy                                                    |     note + arrow together
      |     remove notes, helm                                      +-- check after
      +-- verify                                                    |     bad? turn back, red
      |     pods, PVCs, restarts                                    +-- write history
      +-- record
            write notes, last

 SHARED IDEAS:  set -euo pipefail  |  guard: check || fail  |  retry with a limit
                read before change  |  sign last             |  stop when unsure
```

## The failure map: are customers affected?

| What breaks | Who notices | Exact place | Are guests affected? |
|---|---|---|---|
| Wrong cluster | `check_cluster` | `release.sh` 17 | No |
| Typo in the version | `resolve_tag` | `release.sh` 24 | No |
| Image does not exist | `resolve_tag` | `release.sh` 25 | No |
| Sign note is damaged | `pick_slot` | `release.sh` 41 | No |
| New version crashes | Helm `--wait`, `verify` | `release.sh` 63, 87 | No |
| Disk not connected | Helm `--wait`, `verify` | `release.sh` 63, 82 | No |
| Wrong version in the kitchen | Smoke test, `slot` mode | `smoke-test.sh` 28 | No |
| Switch without a release | Approval check | `switch-ingress.sh` 51, 59 | No |
| Broken road from outside | Smoke test, `url` mode | `switch-ingress.sh` 74 | **Yes, for about a minute**, then the sign turns back |

Only one row says yes. That is the whole purpose of these 239 lines.

## Code: your dictionary of symbols

| Symbol | Say it like this | Module |
|---|---|---|
| `#!` | "Read this file with..." | 1 |
| `#` | "Note for humans" | 1 |
| `$x`, `"$x"` | "Open the box x" | 2 |
| `$1`, `$2` | "First word, second word" | 2 |
| `"$@"` | "All words, each in one piece" | 2 |
| `$*` | "All words as one text" | 2 |
| `$0` | "The script itself" | 2 |
| `$(cmd)` | "The answer of cmd" | 2 |
| `${x:-a}` | "x, or else a" | 2 |
| `${x:?a}` | "x, or else stop and say a" | 2 |
| `${x%-*}` | "x without its last dash part" | 2 |
| `$?` | "Thumb of the last command" | 3 |
| `\|\|` | "or else" | 3 |
| `&&` | "and if that worked" | 3 |
| `!` | "turn the thumb around" | 9 |
| `>` | "write into a file" | 3 |
| `>/dev/null` | "throw the output away" | 3 |
| `2>/dev/null` | "throw the errors away" | 3 |
| `>&2` | "say it as an error" | 3 |
| `[ -n ]`, `[ -z ]` | "not empty", "empty" | 3 |
| `-gt`, `-ge`, `-lt` | "greater", "greater or equal", "less" | 3 |
| `==` with `*` | "looks like" | 4 |
| `=~` | "has exactly this shape" | 4 |
| `;;` | "end of this case section" | 4 |
| `\` at the end of a line | "continues below" | 5 |
| `&` | "in the background" | 7 |
| `$!` | "number of the background program" | 7 |
| `<<EOF` | "take the text below" | 8 |

## Line by line: how to debug any script

**1. Check the grammar without running anything:**

```bash
bash -n release.sh
```

No output means that the grammar is fine. For a script with a missing `fi` you get:

```text
broken.sh: line 4: syntax error: unexpected end of file
```

**2. Watch it think.** `-x` prints each command after the boxes are opened:

```bash
bash -x kitchen.sh check-tag 1.0.5
```

```text
+ set -euo pipefail
+ case "${1:-}" in
+ check_tag 1.0.5
+ local tag=1.0.5
+ [[ 1.0.5 =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9a-f]{7})?$ ]]
+ echo 'Good tag: 1.0.5'
Good tag: 1.0.5
```

Be careful in a real pipeline: `-x` can print secrets into the log. These three scripts contain none.

**3. Let a tool read it.** [ShellCheck](https://www.shellcheck.net/) finds missing quotes and many classic mistakes. It is not part of this project yet.

**4. Ask three questions when a pipeline is red:**

1. Which step is red? That tells you the function.
2. What does the line starting with `ERROR:` say? That tells you the guard.
3. Has the sign moved? If the red step is in the release pipeline, it has not.

## Output

See the mini lab below, where you run the whole system yourself.

## Common errors, and honest limits of these scripts

A master knows what the code does **not** do:

| Limit | Risk | Possible improvement |
|---|---|---|
| `check_cluster` accepts any AKS cluster | Two AKS clusters could be mixed up | Compare with an exact cluster name |
| The `slot` smoke test reaches one pod | One bad pod could be missed | Test each pod in a loop |
| Port 18080 is fixed | Two runs on one computer disturb each other | Choose a free port |
| Two releases at the same time could pick the same kitchen | One overwrites the other | Allow only one run at a time in Azure DevOps |
| The first switch ever has no way back | Guests would see the problem | Do the first switch in a quiet hour |
| Carts live in the pod's memory | Carts are lost at a switch | A shared store, such as Redis |

**What has been tested?** The blue-green logic was tested on a temporary Kubernetes cluster, and again with the pretend cluster below. The Azure DevOps steps around the scripts, the download from GHCR and the public address on AKS had not been tested when this guide was written (27 December 2026).

## Best practices: ten rules to take to every job

1. Start with `set -euo pipefail`.
2. Quote every `"$variable"`.
3. Declare `local x` first, then fill it with `x=$(...)`.
4. Guard: `check || fail "clear message"`.
5. Every wait has a limit.
6. Every background program has a `trap`.
7. Check input from people.
8. Read the state before you change it.
9. When unsure, stop.
10. Write "done" only when it is really done.

Rules 1 to 4 are very widely used conventions, not laws of the language. Some experts dislike `set -e` because of its exceptions (Module 3). Knowing those exceptions is what matters.

## Interview tips: ten questions with short answers

1. **Walk me through your release.** "Check the cluster, resolve and validate the image tag, pick the inactive slot from the Ingress annotation, deploy with Helm, verify pods, PVCs and restarts, smoke-test through a port-forward, then record the approval. A separate pipeline switches traffic."
2. **Why blue-green?** "Users never touch an unverified version, and going back is one Ingress change."
3. **How do you prevent a half-finished release from going live?** "Deploy removes the approval annotations first, and record writes them last. The switch refuses a slot without them."
4. **What is idempotent?** "Running it twice gives the same result, such as `helm upgrade --install` or `kubectl apply`."
5. **How do you handle errors in Bash?** "`set -euo pipefail`, guards with clear messages on stderr, and `trap` for clean-up."
6. **Where does `set -e` not work?** "Inside `if`, before `||` and `&&`, after `!`, and it is hidden by `local x=$(cmd)`."
7. **How do pipeline steps share values?** "In Azure DevOps I print `##vso[task.setvariable ...]`. Later steps get it as an environment variable."
8. **How do you avoid the `latest` tag?** "A regex allows only version tags, and I check that the exact tag exists in the registry."
9. **Why a retry loop and not one long sleep?** "It continues as soon as it works, and it has a limit."
10. **What would you improve?** Pick two rows from the limits table. Interviewers like people who know the weak points of their own work.

## Exercise

Blue is live with `1.0.4` (number 98). You release `1.0.5` with number 102 to green. The pods crash and `verify` fails. A colleague then runs the switch pipeline with `latest`. What happens, line by line? Do the guests notice?

## Mini lab: run the whole system on your computer

The folder `docs/pipelines-docs/shell-lab/` holds a **pretend cluster**. It runs your three **real** scripts, unchanged. Only `kubectl`, `helm`, `docker` and `sleep` are replaced by small imitations that keep notes in text files.

```text
   azure.sh  (pretend Azure DevOps)
      |
      +--> your real release.sh, smoke-test.sh, switch-ingress.sh
                |
                +--> pretend kubectl, helm, docker  -->  text files in ~/shell-lab/state
```

It is safe. It puts the pretend tools first, hides your real cluster settings from the scripts, and stops if it finds the real `kubectl`. You need Python 3 and the free ports 18080 and 18081.

Run each block **from the project folder**.

**1. Try to switch before any release.** What do you expect?

```bash
bash docs/pipelines-docs/shell-lab/azure.sh switch latest
```

```text
=== switch-ingress.sh latest
ERROR: no verified deployment yet; run the release pipeline first
STEP FAILED: the pipeline stops here
```

**2. First release:**

```bash
bash docs/pipelines-docs/shell-lab/azure.sh release 1.0.1 101
```

```text
=== release.sh check-cluster
Connected to AKS
=== release.sh resolve-tag
Image tag: 1.0.1
##vso[task.setvariable variable=tag]1.0.1
=== release.sh pick-slot
Deploying to the inactive slot: blue
##vso[task.setvariable variable=slot]blue
=== release.sh deploy
Release "shopflow-blue" has been upgraded
=== release.sh verify
rolling update complete
2 pods Running, 2 PVCs Bound
=== smoke-test.sh slot blue 1.0.1
Smoke test passed: http://127.0.0.1:18080 serves version 1.0.1
=== release.sh record
statefulset/shopflow-blue annotated
shopflow-blue verified. Users still see the old slot until you run a switch pipeline.
```

**3. Turn the sign, then release and switch again:**

```bash
bash docs/pipelines-docs/shell-lab/azure.sh switch latest
bash docs/pipelines-docs/shell-lab/azure.sh release 1.0.2 102
bash docs/pipelines-docs/shell-lab/azure.sh switch latest
```

The last lines of the third command:

```text
Switching traffic: blue -> green (version 1.0.2)
ingress/shopflow configured
Smoke test passed: http://127.0.0.1:18081 serves version 1.0.2
ingress/shopflow annotated
Live: green, version 1.0.2 (previous: 1.0.1)
```

**4. Go back by hand:**

```bash
bash docs/pipelines-docs/shell-lab/azure.sh switch blue
```

**5. Break the front door and watch the automatic turn back:**

```bash
PUBLICURL=http://127.0.0.1:1 bash docs/pipelines-docs/shell-lab/azure.sh switch green
```

```text
Switching traffic: blue -> green (version 1.0.2)
ingress/shopflow configured
SMOKE TEST FAILED: http://127.0.0.1:1 does not serve version 1.0.2
ingress/shopflow configured
ERROR: the public URL did not serve 1.0.2
Switched back to blue
STEP FAILED: the pipeline stops here
```

(Two of these lines may appear in a different order. Errors and normal text use two different channels, as you learned in Module 3.)

**6. Look at the sticky notes.** They are ordinary text files:

```bash
head ~/shell-lab/state/*.*.*
```

**7. Try to break it:**

```bash
bash docs/pipelines-docs/shell-lab/azure.sh release latest 103
bash docs/pipelines-docs/shell-lab/azure.sh release 9.9.9 104
echo purple > ~/shell-lab/state/ingress.shopflow.active-slot
bash docs/pipelines-docs/shell-lab/azure.sh release 1.0.3 105
```

Each one stops. Find the guard that stopped it.

**To start again from zero**, remove the lab's notes:

```bash
rm -r ~/shell-lab/state
```

## Challenge: write your own script

Write `~/shell-lab/status.sh`. It changes nothing. It prints one line per kitchen with its version and job number, and marks the live one:

```text
blue version=1.0.1 job=101 <-- live
green version=1.0.2 job=102
```

Hints: copy the `annotation` function, use `for slot in blue green; do`, and use `${x:-none}` for missing notes. When it works, you have used functions, loops, variables, tests and defaults without help. That is the real exam.

## Summary

Three scripts, 239 lines, one idea: **prepare in secret, check, switch, check again, undo if needed, and write everything down.**

> **One-Minute Mental Model of the whole system**
>
> 1. Right building? Right box?
> 2. Find the free kitchen. If unsure, stop.
> 3. Tear off the old approval and cook.
> 4. Inspect cooks and fridges. Taste. Sign.
> 5. Later: check the approval, taste again, turn the sign.
> 6. Taste at the front door. Bad? Turn back.
> 7. The scripts talk through sticky notes.

**Remember it like this:** *Cook in secret. Sign last. Turn once. Be ready to turn back.*

**If you forget everything else, remember this**

- `release.sh` can fail a hundred times, and guests never notice.
- The approval notes are the bridge between the two pipelines.
- When a script is unsure, the right answer is to stop.

| People confuse | with | The difference |
|---|---|---|
| Continuous delivery | Continuous deployment | Delivery: always ready to go live, and a person decides. Deployment: goes live by itself. This project is **delivery**. |
| Knowing commands | Knowing scripting | Commands do the work. Scripting is deciding what happens when a command fails. |

## Where to check facts

Tools change. For exact and current behaviour, use the official sources:

- [Bash manual](https://www.gnu.org/software/bash/manual/)
- [Kubernetes documentation](https://kubernetes.io/docs/)
- [Helm documentation](https://helm.sh/docs/)
- [Azure Pipelines documentation](https://learn.microsoft.com/azure/devops/pipelines/)

---

# Answers

## Module 1

**Exercise.** `release.sh` cooks the new menu in the free kitchen and approves it. `smoke-test.sh` tastes. `switch-ingress.sh` turns the sign.

**Challenge.** The note means "guests may come". If it were written before tasting, a bad kitchen would be approved for a while.

## Module 2

**Exercise.** (1) `2.3.4` (2) `red` (3) `$colour`, because single quotes do not open the box.

**Challenge.** `dish` is `fried` and `tag` is `rice`. Without quotes, Bash sees two words.

## Module 3

**Exercise.** (1) No. (2) Yes, the failure was handled by `|| true`. (3) Yes, a failure inside `if` is only an answer to a question.

**Challenge.** `2>/dev/null` throws away channel 2, where `fail` speaks. The exit code is not text, so it is not affected.

## Module 4

**Exercise.** `10.20.30` passes. `v1.0.5` fails because of the `v`. `1.0.5-1234567` passes, because digits are allowed among the 7 characters. `1.0.5-12345` fails, because it has only 5.

**Challenge.** Add a function and one line in the `case`:

```bash
add() { echo "$(( $1 + $2 ))"; }
```

```bash
  add) add "${2:-0}" "${3:-0}" ;;
```

## Module 5

**Exercise.** (1) Uses blue. (2) Uses blue. (3) Stops, because `Blue` and `blue` are different texts. (4) Stops at line 32, because `kubectl` fails and `set -e` is on.

**Challenge.** `blue|Blue|BLUE) slot=green ;;`. In the real script it is not a good idea. Only the switch script writes this note, always in small letters. Another spelling means that somebody changed it by hand, and then stopping is right.

## Module 6

**Exercise.** (1) Once. (2) `0`. (3) So that the loop gets one word at a time.

**Challenge.** Remove the line `cooks=$((cooks + 1))`. The guard `[ "$attempt" -lt 5 ] || fail ...` stops the script on attempt 5.

## Module 7

**Exercise.** (1) Bash would wait at line 12 forever, because the tunnel does not end by itself. (2) We want the 404. With `-f`, curl would give thumbs down, and `set -e` would stop the script. (3) 1. The trap does not change it.

**Challenge.** Line 35: `SMOKE TEST FAILED: unknown page returned 200, expected 404`.

## Module 8

**Exercise.** (1) Nothing, an empty text. (2) Green. (3) The closing word must stand at the very start of its line.

**Challenge.** It prints `$1` as text, because a quoted `'END'` does not fill gaps.

## Module 9

**Exercise.** (1) Lines 72 and 76. (2) The goal was the new version, and it was not reached. (3) No. `live` and `new` are equal, so there is nothing to go back to. The script only reports the error.

**Challenge.** Add `bash taster.sh "$new"` before the line `echo "Turning the sign..."`. Now the sign never moves to a bad kitchen, so guests are not affected at all.

## Module 10

**Exercise.**

1. `deploy` removes green's approval notes and installs `1.0.5`.
2. Helm's `--wait` or `verify` fails. The pipeline is red. `record` never runs, so green has no number.
3. The colleague's `latest` compares blue 98 with green, which counts as 0. Blue wins.
4. The script checks blue and "switches" from blue to blue.
5. The guests notice nothing. The bad version never had a chance.

**Challenge.** One possible solution:

```bash
#!/usr/bin/env bash
set -euo pipefail

annotation() {
  kubectl get "$1" "$2" -n "$NAMESPACE" --ignore-not-found \
    -o jsonpath="{.metadata.annotations.shopflow\.io/$3}"
}

live=$(annotation ingress shopflow active-slot)
for slot in blue green; do
  version=$(annotation statefulset "shopflow-$slot" image-tag)
  number=$(annotation statefulset "shopflow-$slot" deployment-sequence)
  mark=""
  if [ "$slot" = "$live" ]; then mark=" <-- live"; fi
  echo "$slot version=${version:-none} job=${number:-none}$mark"
done
```

Run it against the pretend cluster, from the project folder:

```bash
export LAB="$PWD/docs/pipelines-docs/shell-lab" STATE="$HOME/shell-lab/state" NAMESPACE=shopflow
PATH="$LAB/bin:$PATH" KUBECONFIG=/dev/null bash ~/shell-lab/status.sh
```
