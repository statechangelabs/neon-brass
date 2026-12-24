# Get started with the desktop game

Neon Brass is a real-time strategy game for two players, and either player can be you, a
scripted bot or a language model. The desktop game does everything the game can do: model
players on your own machine or through an API key, your own bots, voice orders and the
drills. A browser tab can do none of that, because it cannot reach the model servers on your
computer.

## 1. Download and open it

| System | Download | What you get |
|---|---|---|
| macOS 11 or later, Apple Silicon or Intel | [/download/mac](https://neon-brass.pages.dev/download/mac) | a .zip holding `Neon Brass.app` |
| Windows 10 or 11, 64-bit | [/download/windows](https://neon-brass.pages.dev/download/windows) | a .zip holding the `Neon Brass` folder |
| Linux, x86_64 | [/download/linux](https://neon-brass.pages.dev/download/linux) | a .tar.gz holding the `neon-brass` folder |

The current version, file sizes and SHA-256 checksums are in
[/download/latest.json](https://neon-brass.pages.dev/download/latest.json). To check a download:
`shasum -a 256 <file>` (macOS, Linux) or `certutil -hashfile <file> SHA256` (Windows).

Releases are signed and notarized once the project's signing credentials are set up
([downloads.md](downloads.md#signing)); until then, and for preview builds, your system warns
the first time that it does not know the publisher. You only do this once, and not at all for a
signed release.

**macOS.** Unzip it and move `Neon Brass.app` to Applications. Then:
- macOS 14 or earlier: Control-click (or right-click) the app, choose **Open**, then **Open**
  again in the dialog.
- macOS 15 or later: double-click it, choose **Done** in the warning, then go to
  **System Settings › Privacy & Security**. Scroll to "Neon Brass was blocked" and choose
  **Open Anyway**, then confirm with your password.
- Or in Terminal: `xattr -dr com.apple.quarantine "/Applications/Neon Brass.app"`.

**Windows.** Unzip it (right-click › Extract All), open the `Neon Brass` folder and
double-click `Neon Brass.exe`. If SmartScreen says "Windows protected your PC", choose
**More info**, then **Run anyway**. `Neon Brass.console.exe` is the same game with a console
window, for command-line flags and logs.

**Linux.** `tar xzf neon-brass-*-linux-x86_64.tar.gz && ./neon-brass/neon-brass.x86_64`. It
needs Vulkan or OpenGL 3.3 drivers; without Vulkan, add `--rendering-driver opengl3`.

**Updates.** The main menu shows the version you are running (bottom right). When the game
starts it asks the download site once whether a newer version exists. If one does, a small
"Update available" box appears with **Update** and **Later**. Nothing changes until you click
Update: the game then downloads the package for your system, checks its size and SHA-256
against the site's `latest.json`, installs it and restarts. If anything goes wrong, your
current game is left exactly as it was and the box offers to open the download page instead.
The check sends no identifiers (not even your version), does nothing when you are offline and
can be turned off in **Settings › Check for a newer version when the game starts**. Two
details: on macOS, move `Neon Brass.app` to Applications first (macOS runs an app straight
from the Downloads folder from a read-only copy, which cannot be updated); on Windows the
game closes for a few seconds while the new version is put in place, then opens again.

The game opens on its main menu. **Play** is you against the scripted bot; **Spectate**
sets two bots against each other. Press F1 in a match for the controls.

Matches use the **Depth** rules by default: depots, turrets, research, siege, drones and
Neon Masts, on the larger Depth maps. In match setup, **Rules** switches to **Rush**, the
original, faster rules on the original map.

## 2. Connect a model

Pick **Local LLM**, **Remote API model** or **Bot profile** for a seat in the Play or
Spectate setup. The model's reasoning shows in a thinking panel beside the map, and every
second it thinks costs it game time.

**Ollama** (the easiest): install it from [ollama.com](https://ollama.com) and leave it
running. Under Local LLM the model list shows installed models first, and **Get model**
pulls one Ollama lacks. `qwen3:1.7b` (1.8 GB) is the default; `qwen3.5:4b` plays
better if your machine has the memory.

**llama-server** (llama.cpp): install it so the game can find it, from
`brew install llama.cpp` on macOS or Linux, or a release from
[github.com/ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp/releases) on the PATH.
The game looks on the PATH and in `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin` and
`~/.local/bin`. Pick a model with the llama-server backend: the game downloads its GGUF
from Hugging Face the first time, starts llama-server on a free port, and stops it after the
match. A `.gguf` you already have, or a link to one, works too: put it in the `models/local`
folder of the game's data folder (below) and it appears in the list.

**An API key** (paid per decision): choose Remote API model, then the provider your key is
from, and paste the key into the seat or type the name of the environment variable that
holds it. That is all you need: the **Model** list already has a model picked.

The list shows the provider's models by name. Once the key is in, it becomes the provider's
own list: the models your key can use that can play the game. To play another one, pick it
from the list. OpenRouter's list is long, so it is grouped by vendor and has a **Find** box.
For a model the list does not show, choose **Custom model id…** at the bottom and type its
id. If the provider's list cannot be loaded (a rejected key, say), the seat keeps the
built-in list and the line under the picker says why.

| Provider | Key variable | Model picked to start |
|---|---|---|
| Anthropic | `ANTHROPIC_API_KEY` | Claude Sonnet 5.5 |
| OpenAI | `OPENAI_API_KEY` | GPT-6.2 Sol |
| Google Gemini | `GEMINI_API_KEY` | Gemini 4 Hydrogen |
| OpenRouter | `OPENROUTER_API_KEY` | Claude Sonnet 5.5 (Anthropic) |

A pasted key stays in this run's memory only; traces and replays record the variable's
name, never the key. If the key is rejected, the model is unknown, you run out of credit
or you hit a rate limit, the seat's thinking panel says so in red. A game opened from the
Finder, the Dock or Explorer does not see variables you exported in a shell, so either
paste the key or start the game from that terminal:

```sh
"/Applications/Neon Brass.app/Contents/MacOS/Neon Brass"     # macOS
./neon-brass/neon-brass.x86_64                               # Linux
"Neon Brass\Neon Brass.console.exe"                          # Windows
```

## 3. Define your own bot

A bot is one small text file: a model plus your strategy, in plain words.

```markdown
---
name: gemma-turtle
model: gemma4-e2b
backend: llama_server
description: Gemma 4 E2B told to defend first and win late.
---
Defend first. Keep 12 workers on brass and build a second barracks before you attack.
Hold your army next to your hq until you have about 15 units, then attack their hq with all of it.
```

Save it as `<name>.md` (the name in the file, lowercase) in the `profiles` folder of the
game's data folder, and match setup lists it under **Bot profile**. The prompt is at most 600
characters and reaches the model as a player's orders; the rules prompt is the same for every
bot, so bots stay comparable. The model is a catalog id such as `qwen3-1.7b` or
`gemma4-e2b`, or `ollama:<tag>`, `local:<file.gguf>`, `openai_compat:<model>` with a
`base_url`, or `remote:<provider>:<model>` for a model behind an API key, such as
`remote:gemini:gemini-4-hydrogen`. [profiles.md](profiles.md) has every setting.

With a coding agent such as Claude Code, the **define-bot** skill in this repository
(`.claude/skills/define-bot/SKILL.md`) writes, validates and plays a bot for you: clone the
repository and ask for "a bot that rushes with tanks on qwen3". It also checks a profile
(`python3 harness/profiles.py validate <file>`) and plays profiles against each other by name.

The game's data folder, where your profiles, downloaded models, settings and the traces and
replays of your matches live:

| System | Folder |
|---|---|
| macOS | `~/Library/Application Support/Godot/app_userdata/Neon Brass/` |
| Windows | `%APPDATA%\Godot\app_userdata\Neon Brass\` |
| Linux | `~/.local/share/godot/app_userdata/Neon Brass/` |

## 4. Run the drills

The microscenarios are short drills that test one skill each: focus fire, holding a choke
point, mining under a raid, pulling back a wounded tank. Each ends in seconds with a win,
a loss or a timeout. Start one from a terminal (the commands of step 2, followed by the
flags):

```sh
... -- --spectate --scenario=hold_the_choke                 # watch the baseline bot try it
... -- --play --scenario=retreat_wounded                    # play it yourself
... -- --spectate --scenario=focus_fire --p0=llm:ollama:qwen3.5:4b   # a model in seat 0
... --headless -- --scenario=focus_fire --seed=3 --p0=scripted       # no window: prints the result as JSON
```

The four drills are `focus_fire`, `hold_the_choke`, `mining_under_raid` and
`retreat_wounded`. To score a bot over many seeds and compare bots, use
`python3 harness/scenarios.py` from a clone of the repository; [scenarios.md](scenarios.md)
explains the drills, the scores and how to write a new one.

## 5. Play someone online

Main menu › **Play Online** plays someone on another computer:

- **Create match**: pick your seat and the rules, and the game gives you a six-character code
  to send to the other player.
- **Join with code**: type the code you were sent.
- **Quick match**: play the next person who is also looking for a match, under the Depth rules.

Each of you picks your own seat on your own machine: yourself, a scripted bot, a local
model, a Remote API model or a bot profile. A model seat runs on its owner's computer with
their key; only its orders cross the network. Online matches run at normal speed and cannot
be paused, and leaving one forfeits it.

The game uses the project's match server, `online.neonbrass.rakheja.xyz`, and the Play
Online page says whether it answers. To run a server of your own, see
[online.md](online.md). That page also explains how online play works, what is sent, and what
happens when a connection drops.

## More

- Voice orders: talk to a coached model instead of typing ([voice.md](voice.md)). Checked on
  macOS, with whisper.cpp installed; Windows and Linux are untested.
- Coaching and player orders ([orders.md](orders.md)), the rules ([spec.md](spec.md)), and
  playing many matches headless to collect training data ([harness.md](harness.md)), which
  needs a clone of the repository and Godot 4.7 ([setup.md](setup.md)).
