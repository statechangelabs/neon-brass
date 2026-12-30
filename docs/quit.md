# Exiting with work queued

[Issue #186](https://github.com/statechangelabs/neon-brass/issues/186) surfaced after a Depth match had written its trace, replay and passing result. A second Depth run and a short test of map labels hit the same wait. A passing result does not prove that the process exited.

## What the samples identify

The official Godot 4.7.2 universal executable contains both architectures. The published [build assets](https://github.com/godotengine/godot-builds/releases/tag/4.7.2-stable) list Android debug symbols but no macOS dSYM. In the local binary, each address below is the return address after a call, relative to the executable image. The two call sites of the condition-variable wait can be told apart by the next runlevel switch.

| Frame | Intel | Apple silicon |
|---|---|---|
| Embedded loop returning from cleanup | `0x7af1a0` | `0x6ea8ac` |
| `Main::cleanup` returning from the pool | `0x843f17` | `0x772a28` |
| First wait in `WorkerThreadPool::exit_languages_threads` | `0x542f34b` | `0x4de2c30` |

Godot has already [cleared threaded resource loads and deleted the main loop](https://github.com/godotengine/godot/blob/ed1daf0bf/main/main.cpp#L5241-L5273). It [waits for every worker to report idle](https://github.com/godotengine/godot/blob/ed1daf0bf/core/object/worker_thread_pool.cpp#L839-L858) before asking the threads to detach their script languages. The game hangs in the first wait.

The [worker loop](https://github.com/godotengine/godot/blob/ed1daf0bf/core/object/worker_thread_pool.cpp#L186-L218) can find no runnable task and go back to sleep while the low-priority queue still has entries. In that case it [withholds its idle acknowledgement](https://github.com/godotengine/godot/blob/ed1daf0bf/core/object/worker_thread_pool.cpp#L585-L609). The busy workers finish and promote more work, but clearing the backlog does not wake those sleeping workers to report idle. This is [Godot #126038](https://github.com/godotengine/godot/issues/126038).

Both rulesets use the same UI test, local scripted opponent, trace writer, audio and renderer. The test starts neither the menu updater nor a model or voice helper. Depth adds units, effects and UI, but the map-label case and a reproduction with just native tasks show no rule or game scene is required. The [mobile renderer can queue background pipeline work](https://github.com/godotengine/godot/blob/ed1daf0bf/servers/rendering/renderer_rd/forward_mobile/render_forward_mobile.cpp#L3343). The samples identify the pool wait but cannot recover which tasks had already finished.

## Why a single autoload

The [macOS delegate](https://github.com/godotengine/godot/blob/ed1daf0bf/platform/macos/godot_application_delegate.mm#L314-L329) delivers a termination request as a window-close event. [SceneTree](https://github.com/godotengine/godot/blob/ed1daf0bf/scene/main/scene_tree.cpp#L855-L891) handles both window close and programmatic quit. The [native, headless and embedded Mac paths](https://github.com/godotengine/godot/blob/ed1daf0bf/platform/macos/os_macos.mm#L1187-L1338) finalize the scene tree before engine cleanup.

On Windows, [the close button](https://github.com/godotengine/godot/blob/ed1daf0bf/platform/windows/display_server_windows.cpp#L5849-L5856) and [Alt+F4 while the mouse is captured](https://github.com/godotengine/godot/blob/ed1daf0bf/platform/windows/display_server_windows.cpp#L6793-L6797) send the same close request. The root window [connects it to the scene tree](https://github.com/godotengine/godot/blob/ed1daf0bf/scene/main/scene_tree.cpp#L2218), and the [Windows loop finalizes the tree](https://github.com/godotengine/godot/blob/ed1daf0bf/platform/windows/os_windows.cpp#L2358). The menu and the updater already call `SceneTree.quit()`. No updater code or swap timeout changes.

The first autoload exits after the other children, including in standalone SceneTree scripts that bypass the main scene. Its one low-priority marker follows work already in the [same FIFO](https://github.com/godotengine/godot/blob/ed1daf0bf/core/object/worker_thread_pool.cpp#L248-L263). Waiting for it lets earlier queued tasks reach workers while the pool is still in its normal runlevel. Running work can finish in the ordinary way. The marker uses a native callable and needs no further frame or GDScript callback. The shim polls for completion for at most two seconds and reclaims only a completed marker. On expiry it logs a warning and hands control back to Godot. This bounds the extra wait. It cannot guarantee engine exit if the pool itself is wedged or new work is submitted later. Remove the autoload and shim when the supported engine handles the idle transition and the unprotected case exits reliably.

## Check

```sh
python3 scripts/quit_check.py
```

The test starts 100 independent headless processes. It alternates a direct quit with the root window's close signal and submits native work as the scene leaves the tree. It requires a real exit, a successful status, the selected route and evidence that work was outstanding. Its subprocess watchdog counts a hang as a failure. The game has no watchdog.

To compare with the unprotected engine, use a disposable project copy without the autoload and run the same check with `--count 1`. The low-priority backlog is intentional. To isolate the queue from the amount of work, change only the test job priority to high in that copy. Keep each run under the test harness so a hung child is collected.

## Reproduction on 4.7.2

On Apple silicon, the test submitted 16 native jobs, each encoding a 1 MiB buffer. Only the priority or the marker changed between trials. The direct headless reproducer submitted them during finalization. The window and regression checks submitted them from a child leaving the tree, before the autoload.

| Test | Clean exits | Observation |
|---|---|---|
| Headless, empty or high-priority control | 2/2 | One each |
| Headless, low priority | 0/2 | All 765 and 778 main-thread samples hit the same idle wait as the embedded game |
| Headless, low priority and marker | 2/2 | Both returned normally |
| Native macOS Metal window, low priority, no debugger | 1/2 | The close signal exited. Direct quit hung with all 748 samples in the same wait through AppKit termination. |
| Same native display with the marker | 2/2 | Both direct quit and close signal exited |
| Bounded shim on the game project, headless | 100/100 | 50 direct quits and 50 close signals in 51.6 seconds total |

The native window test used the game engine's normal display driver in a minimal project. It isolates the shutdown path from match state. These samples do not measure how often an ordinary match leaves jobs queued.

For the ceiling check, native tasks waited on a semaphore. Only the root window's `tree_exiting` signal, after the autoload had exited, released them. The shim logged its warning and returned after 1,999,659 microseconds. The test released the jobs and the process exited normally. This exercises the branch where waiting for the marker without a deadline would itself have hung.

With no synthetic work, two otherwise identical minimal headless projects alternated, reversing order each pair. After a warm-up pair, 11 starts and exits per project gave medians of 277.5 ms without and 274.2 ms with the shim. The interval from the last test child's exit to the root's exit went from 0.002 to 0.197 ms. The extra work was about 0.2 ms and the overall timing did not show a slowdown. The comparison measures an idle queue on a shared machine.
