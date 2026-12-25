<!-- notes: Players are not affected; The run goes on by itself -->
The hourly release run of Neon Brass on this Mac needs somebody. Players are not affected: they keep the version they
have. The run tries again every hour by itself, so your job is to take away what stops it, not to release by hand.

`python3 {checkout}/scripts/release.py status` says what happened; the logs and pictures of a run are in the newest folder
of `{checkout}/export/releases/runs`.

<!-- notes: What was said decides who acts; The person hears one plain sentence -->
- **It waits:** something has to be there that only a person can give, such as this Mac unlocked or the Windows PC switched
  on. Tell the owner in one plain sentence what to do and what it is good for.
- **It failed:** read the log of the step it names. A fault in the game or in the scripts goes to whoever works on Neon
  Brass, with the step and the message. After three tries it waits for a new commit on `main`; `--force` tries the same one
  again, which helps only when the cause lay outside, such as a full disk.
- **It is not allowed to go:** releases were switched on again at GitHub. Find out who did it and why before you change
  it, because two builds of one version would overwrite each other.
- **Nothing was heard of it:** `python3 {checkout}/scripts/release_schedule.py show` says whether the schedule is still on.

<!-- notes: Taking a version back is the owner's word -->
If players do have a bad version, `release.py back` offers the one before again. That goes out to everybody as a release of
its own, so it is the owner's decision; bring it with what is broken.
