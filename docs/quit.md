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

## What was still running

With both games, both replay locks and the AI suite running together on an Intel Mac, the two-second version returned to the same engine hang in both games. The samples taken **during** the wait in the diagnostic build (`550799d1`) showed nine idle workers and three in Vulkan pipeline compilation, including a pipeline cache read. High-priority work ran throughout. [Background compilation](https://github.com/godotengine/godot/blob/ed1daf0bf/servers/rendering/renderer_rd/forward_mobile/render_forward_mobile.cpp#L3343) shares the low-priority queue.

| Diagnostic run | Time to drain | Low-priority markers still pending during shutdown |
|---|---|---|
| Depth | 15.252 s | 5, 4, 3, 1, 0 |
| Rush | 12.785 s | 27, 5, 4, 2, 0 |

Both games passed 22 checks and exited. Gaps between completed markers reached about nine seconds. An isolated Depth run with the cache off still took 4.439 s and showed three workers compiling. The load differed between runs, so this is not a cache speed comparison. The [Metal implementation](https://github.com/godotengine/godot/blob/ed1daf0bf/drivers/metal/rendering_device_driver_metal.cpp#L1558) disables this cache and the same wait was reproduced there. The game keeps the platform's normal cache settings.

## Why a single autoload

The [macOS delegate](https://github.com/godotengine/godot/blob/ed1daf0bf/platform/macos/godot_application_delegate.mm#L314-L329) delivers a termination request as a window-close event. [SceneTree](https://github.com/godotengine/godot/blob/ed1daf0bf/scene/main/scene_tree.cpp#L855-L891) handles both window close and programmatic quit. The [native, headless and embedded Mac paths](https://github.com/godotengine/godot/blob/ed1daf0bf/platform/macos/os_macos.mm#L1187-L1338) finalize the scene tree before engine cleanup.

On Windows, [the close button](https://github.com/godotengine/godot/blob/ed1daf0bf/platform/windows/display_server_windows.cpp#L5849-L5856) and [Alt+F4 while the mouse is captured](https://github.com/godotengine/godot/blob/ed1daf0bf/platform/windows/display_server_windows.cpp#L6793-L6797) send the same close request. The root window [connects it to the scene tree](https://github.com/godotengine/godot/blob/ed1daf0bf/scene/main/scene_tree.cpp#L2218), and the [Windows loop finalizes the tree](https://github.com/godotengine/godot/blob/ed1daf0bf/platform/windows/os_windows.cpp#L2358). The Windows helper uses [WaitForExit](https://learn.microsoft.com/en-us/dotnet/api/system.diagnostics.process.waitforexit?view=netframework-4.8.1) on the old game process. A process that is already gone needs no wait. Other wait errors stop the swap. There is no 60-second fall-through while the old program still has its files open.

1. On a quit request or an accepted close signal the game stops presentation and deactivates its root viewport. [Godot can still draw to flush pending resources](https://github.com/godotengine/godot/blob/ed1daf0bf/main/main.cpp#L5062-L5101). Removing the game viewport from that draw avoids requesting another frame of pipelines. Work already submitted to the driver can finish.
2. Settings are saved when changed. Leaving the match finishes the trace, replay and sidecar, including on window close. A successful update hands off its restart before requesting quit.
3. The first autoload exits after the game's other children, including in standalone SceneTree scripts. It mutes the game's Master bus and minimizes the native desktop window. Godot [does not allow hiding its root window](https://github.com/godotengine/godot/blob/ed1daf0bf/scene/main/window.cpp#L1006-L1018). When AppKit declines to minimize a borderless window, the game moves it left of all displays. Headless, embedded and browser runs leave the host window alone.
4. During play a native marker joins the [low-priority FIFO](https://github.com/godotengine/godot/blob/ed1daf0bf/core/object/worker_thread_pool.cpp#L248-L263) every half second. On exit a final marker follows the last submissions. When it runs, older queued jobs have reached workers. The engine can finish active jobs in the ordinary way. These markers measure queue progress. Individual driver calls are opaque to the game.
5. Each completed marker restarts the **30 seconds without progress** budget. There is no limit on total drain time. If no marker moves for that long, the last resort logs an error and ends only this game process, after the save and close callbacks. It does not hand a known backlog to the broken engine wait. A single opaque driver job longer than this budget can still look stalled.

Remove the marker shim and its emergency path when supported Godot builds fix [#126038](https://github.com/godotengine/godot/issues/126038) and the unprotected case passes reliably.

## Regression checks

```sh
python3 scripts/quit_check.py
python3 scripts/quit_check.py --limits
```

The default check starts 100 disposable headless processes with native work outstanding, alternating 50 direct quit requests and 50 root window close signals. Each must stop rendering, mute game audio, finish teardown and exit normally. The separate limits test runs a moving queue with three 11-second pauses and a permanently blocked queue. Only the second is expected to end its own test process. A timeout in the external test harness always fails the test.

On Apple silicon with Godot 4.7.2, the 100 loaded exits passed in 153.7 seconds. The moving queue finished normally in 34.6 seconds. The stalled child took the emergency path in 31.1 seconds including startup. Earlier controls reproduced the idle-count wait in two of two headless runs with queued low-priority work and in a native Metal window without a debugger. The empty and high-priority controls exited.

A forced draw on Metal distinguished presentation from rendering. After hiding a red rectangle and disabling presentation, a forced flush changed a sampled pixel from red to the clear color. Deactivating the viewport kept the pixel red on both direct quit and window close. An ordinary Mac window reported minimized on both routes. A borderless test window stayed in windowed mode and its final bounds intersected no screen.

The helper tests in [test_windows_swap.py](../harness/tests/test_windows_swap.py) include a live process with no game files open. Once the helper starts, the old pack must stay in place until that process exits. The other case starts the helper after the old process has already exited.
