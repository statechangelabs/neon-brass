# In this moment it was decided

At the end of a match, use the numbered timeline or any of its rows to watch
the place where it happened. The replay starts four seconds before the event
and runs for another three seconds or to the end of the match. You hear the
battle from the replay camera. Space pauses it and Escape returns to the
result. The clock on a row marks the event. The
smaller time tells you when the seat chose the order. A model's plan and the
coach's words come from that decision. Open the replay for the recorded reply.

The timeline addresses the person who played as “you”. Spectators see faction
names. Buildings and units use the names on their command cards. A made map
with the place-name reader uses its landmarks and districts. Elsewhere the
description uses a nearby base or a direction. Moving a numbered button
aside for space leaves its dot at the actual event time. Hover over the order
in a replay for its decision number and position in the answer.

The title poses a question about the result. A hit on the tick a headquarters
fell does not establish who dealt the final blow. A loss in a fight links to
the order of the named casualty. The same order need not explain other losses.

## How to pick a scene

Keep the finish first. For a clock result or a stopped recording, the last
move or build gives the camera a place to look. Its order is context only.
Look next for a lasting change in army value, then the largest local loss,
a mast kept through the result, a site lost before completion or payback,
and a depot that recovered its cost in deposits. Use the site id to count
deposits once. Prefer a mast that changed hands to an uncontested one.
Keep scenes separated in time and show a second capture or expansion when
there is room. Isolated hits and early production fill gaps only when there
would otherwise be fewer than three moments. With too little evidence the
ordinary score page stands on its own.

Every five seconds and at the end, add up the costs of surviving fighters
on each side. Allies count together. For each pair, look for a period up to
a minute long in which a side lost at least three fighters, its army value
fell and the difference moved against it. How much of that change remained
even at the closest recovery during the next minute, or through the result
if sooner? Keep the largest remaining change, breaking ties by the size of
the initial swing. Centre the camera on the casualty with most lost value
within ten tiles. The replay gives the interval and how long the change was
observed. An even exchange or a full recovery does not qualify. A local
fight can still be worth watching in its own right.

A local loss counts fighters from one seat within ten tiles of a casualty
in the preceding twelve seconds. It can miss a battle strung out along a
road. For two sides, if one has at least twice the other's fighter value at
every sample after the first fighter death (at least three samples), say so
on the result. None of these viewing choices changes a reward.

## Where the work runs

The score page appears immediately. A background job reads the closed trace
and replay, checks the match id, ticks, actions, checkpoints and final hash,
and uses the same [order linker](../game/runner/order_links.gd) as the
[training record](training-record.md). The viewer keeps compact army samples
and event rows in memory. A second forward pass saves up to five starting
states. Each viewing plays a fresh copy with the normal replay driver in a
separate viewport. No Python, model call or network service is involved.

The ordinary match end is the only entry point. Drills use their own result.
For an online game, wait for the server to end the room. A dropped seat in
a three- or four-player game cannot open this view while the others play.
A local replay needs a matching trace alongside it or under the corresponding
traces directory. A missing recording, a mismatched replay, or an unsupported
thread environment leaves the original controls in place.

## Check it

```sh
godot --headless --path game -s res://ui/dev/moments_check.gd
godot --headless --path game -s res://ui/dev/moments_check.gd -- recordings/run_default.replay.json traces/run_default.jsonl
PYTHONPATH=harness/tests python3 -m unittest test_training_record test_atif_export
```

The optional second command needs a finished match with at least three
scenes. It compares each start and end state against a fresh replay seek,
including the last tick, and checks that viewing left the saved state intact.
