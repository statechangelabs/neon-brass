# Notes behind release_watch.md

**Job:** an agent is woken in a running chat because the hourly release run of Neon Brass needs somebody. It finds out
what is wrong and brings about the one thing that lets the run go on, or hands the fault to whoever works on the game.
Read once per event, a few times a month at most. The agent knows the project's owner and workers, not the release command.

Source: Ray Deck's words of 2026-12-24 as given in the task (Orca task `task_87a92f57439f`): "Yes player releases should not
be on github. We can build them better in other environments", and his of 2026-12-18 on #104: "Important that your updater
check not trigger an agent unless there is some kind of problem". The rest is the writer's (Claude's) reading, 2026-12-24.

## Ideas

- **Players are not affected.** Until the last step they keep the version they have, and a failed last step puts it back. So
  this is never an emergency, and the pull to release by hand quickly is wrong. (Writer's inference; it is how
  `scripts/release.py` works.)
- **The run goes on by itself.** It tries again every hour. What helps is taking away the cause, not doing its work for it.
  It gives a failing commit three tries, so a fault in the game needs a new commit.
- **What was said decides who acts.** Waiting: a person has to unlock the Mac or switch on the PC. Failed: whoever works on
  the game reads the log. Refused: somebody switched releases on at GitHub again. Silent: the schedule died.
- **The person hears one plain sentence,** what they can do and what it is good for; not steps, names of files or logs.
- **Taking a version back is the owner's word.** It is in code only as a command, so the text says whose call it is and why:
  a game that has updated never goes down in number, so going back is a release of its own.
