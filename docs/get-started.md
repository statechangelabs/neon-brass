# Get started with the desktop game

Neon Brass is a real-time strategy game for two to four players, each alone or two against
two, and each of them can be you, a scripted bot or a language model. The desktop game does everything the game can do: model
players on your own machine or through an API key, your own bots, voice orders and the
drills. A browser tab can do none of that, because it cannot reach the model servers on your
computer.

## 1. Download and open it

**Windows and Linux** Keep the game in a folder of its own. If other files lie in that folder, do not press Update in versions up to 0.1.20: download the game again into a new folder, and leave your files where they are.

| System | Download | What you get |
|---|---|---|
| macOS 11 or later, Apple Silicon or Intel | [/download/mac](https://neon-brass.pages.dev/download/mac) | a .zip holding `Neon Brass.app` |
| Windows 10 or 11, 64-bit | [/download/windows](https://neon-brass.pages.dev/download/windows) | a .zip holding the `Neon Brass` folder |
| Linux, x86_64 | [/download/linux](https://neon-brass.pages.dev/download/linux) | a .tar.gz holding the `neon-brass` folder |

[/download/latest.json](https://neon-brass.pages.dev/download/latest.json) lists the current
version, file sizes and SHA-256 checksums. To check your download, run
`shasum -a 256 <file>` (macOS, Linux) or `certutil -hashfile <file> SHA256` (Windows).

Mac and Windows releases have no publisher signature yet. You may see an unknown publisher
warning on first launch, including on preview builds. Approve the game just once. With
[signing credentials](downloads.md#signing), releases will be signed and Mac apps notarized.
Signed releases need no such approval.

**macOS.** Safari usually unzips the download. If you see only a .zip, double-click it.
Move `Neon Brass.app` to Applications. From Downloads, macOS runs a read-only copy that
cannot update itself.

- **macOS 15 or later.** Double-click the app. If Apple says it cannot verify the app is
  free of malware, choose **Done** instead of **Move to Trash**. Open **System Settings ›
  Privacy & Security**. Scroll to "Neon Brass was blocked", click **Open Anyway** and
  confirm with your password.
- **macOS 14 or earlier.** Control-click or right-click the app. Choose **Open**, then
  **Open** again in the dialog.
- Or run `xattr -dr com.apple.quarantine "/Applications/Neon Brass.app"` in Terminal.

**Windows.** Right-click the .zip and choose **Extract All**. Open the extracted `Neon Brass`
folder outside the .zip and double-click `Neon Brass.exe`. If SmartScreen says "Windows
protected your PC", click **More info**, then **Run anyway**. `Neon Brass.console.exe` runs
the same game with a console window for command-line flags and logs.

**Linux.** Open a terminal in the folder containing the .tar.gz file. Run
`tar xzf neon-brass-*-linux-x86_64.tar.gz && ./neon-brass/neon-brass.x86_64`.
You need Vulkan or OpenGL 3.3 drivers. Without Vulkan, add `--rendering-driver opengl3`.

**Updates.** The game opens on the main menu. Your version is at bottom right. At startup
it checks the download site once for updates unless you're offline. It sends no identifiers,
not even your version. Turn off the check in
**Settings › Check for a newer version when the game starts**.

For new versions, a small "Update available" box offers **Update** or **Later**.
Nothing changes until you click **Update**. The game downloads your system's package, checks
its size and SHA-256 against the site's `latest.json`, installs it and restarts.
On Windows it closes for a few seconds to install. If the update fails, your game stays
unchanged and the box offers to open the download page.

**Play** starts a match against a scripted bot. **Spectate** lets you watch two bots compete.
Press F1 in a match for the controls.

**Depth** rules apply by default. They include depots, turrets, research, siege, drones
and Neon Masts on larger maps. In match setup, switch **Rules** to **Rush** for the original,
faster rules on the original map.

Depth has five sides. The **Hackers** and the **Corporate Suits** come first; the **Breakers**, the **Lamplighters** and the
**Caravan** are marked "(experiment)" in match setup, because how strong they are against the others has not been measured. Online
matches do not have these three yet. How they play: [breakers.md](breakers.md),
[lamplighters.md](lamplighters.md), [caravan.md](caravan.md).

The Hackers, the Suits and the Caravan can also build **airships** at the factory, once they have a lab. The checkbox
**Airships** in match setup turns them off. Online matches do not have them yet ([airships.md](airships.md)).

The checkbox **Overpressure** (off) gives every workshop, tank and gun tower a valve: open, it works a third faster, until it
bursts ([pressure.md](pressure.md)).

The last entry in the list of maps, **New map (experiment)**, makes a map from a seed: another match, other streets.
It shows a picture first, and **Another** makes the next one. The starts are not shown to be equally good, so choose it for
discovery and not to settle who is better ([generated-maps.md](generated-maps.md)).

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
