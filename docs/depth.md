# Strategic depth: a proposal for ruleset v2

Status: proposal 2026-12-09; built 2026-12-10, all four phases behind `"ruleset": "v2"` (v1 unchanged). Final measurement in §10. Tracking issue: #50 (extends #19).

The goal is a game in which the right next move is not obvious and several strategies can win. Then reading the opponent and planning ahead pay off, and a fixed script stops beating everything. That is the setting in which an LLM's planning should earn wins, and in which training can teach strategy rather than one build order.

## 1. What 9,000 league games say about v1

Source: league_v2a, league_v2b and league_v2c. That is 300 scripted variants in 10 archetypes plus the easy/normal/hard anchors, all on district_one. Every v1 number below can be reproduced with `harness/depth_report.py` (§5).

| finding | number |
|---|---|
| The default scripts beat every strategy in the pool | Equilibrium of the archetype meta-game with the anchors included: **99 % normal + hard, 1 % for all 300 variants** |
| `hard` has no counter | It wins 91 % against the field. Its worst matchup is rush, which still loses 68 % |
| `normal` (same 20-tick cadence as the fastest variants) | 73 % vs the field, 68 % vs variants that decide just as often |
| Reacting more slowly barely matters | `normal` wins 68 % vs variants deciding every 20 ticks and 79 % vs every 120 ticks: 6× slower costs about 10 points |
| Without the anchors, only aggression is in the equilibrium | tank 36 %, rush 36 %, all-in 22 %, hunter 5 %. **Boom, turtle, harasser, raider and forward: 0 %** |
| Greed loses | boom wins 38 % vs the field and beats only turtle and wild |
| The knobs barely matter | No strategy knob correlates with rating beyond \|r\| = 0.26; the strongest is harass at −0.26, so raiding hurts |
| Games are short and end at the HQ | median 6.7 min; 73 % end with an HQ kill |
| Most home brass goes unused | median brass gathered per player is 4,664, against the 12,000 at the four home nodes; only 10 % of players gather more than that |
| Faction balance | Suits win 54.6 % of decisive games |

In short, the diagnosis holds. v1 has one good plan: mine at home, build an army and walk it to the HQ. The best way to execute that plan is a fixed script. No information changes the plan, and no investment pays off later than the next fight.

## 2. Why: structural causes in the v1 rules

1. **The economy has one dial.** Only the HQ accepts brass, and any number of workers can share a node. The home nodes outlast a 7-minute game, so expanding gains nothing that stacking workers at home doesn't. There is no greed-versus-safety decision.
2. **There are no counters.** Each faction has three units, all with range 5 or 5.5, and there are no damage classes. The better army is simply the one with more value, so composition is not a reason to scout.
3. **There are no commitments.** With no tech, upgrades or exclusive choices, the opponent has no hidden plan to discover. Scouting is worth nothing, and "respond to new information" has nothing to respond to.
4. **Defence is weak.** The only static defence is the HQ turret, at 10 damage per second. A defender cannot trade efficiently, so attacking first is always right and turtling never pays.
5. **There is no map to fight over.** Apart from two contested nodes, nothing between the bases is worth holding. The only target is the HQ, so harassment and map control don't pay.
6. **The pop cap is a flat 40.** There is no supply tax on production, and armies max out quickly.

## 3. Design principles for v2

- **P1. Trade-offs, not content.** Every mechanic must create a choice that one strategy wants and another doesn't. A new unit that is simply better adds nothing.
- **P2. Reward planning at an LLM's pace, not reflexes.** Models decide every 1–5 s. Avoid mechanics won by actions per minute: dodging, frame-tight abilities, kiting. Favour decisions that pay off 30 s to 5 min later: what to build, where to expand, when to attack, what to research, and what the enemy is up to.
- **P3. Hidden commitments plus scouting.** A big choice should take time and brass, and a scout should be able to see it. Reading the opponent should win games.
- **P4. Non-transitive at the strategy level.** Rush beats greed, greed beats defence and tech, and defence beats rush. Unit counters sit on top of that.
- **P5. Learnable by a 2B model.** The rules-only system prompt is about 1,040 tokens today; the v2 budget is 3,000 tokens (2,500 until #71) for every native-tools v2 prompt: plain, friction at every level, mechs, and mechs with friction. Tokens here are characters / 4; Gemma's tokenizer counts more (v2 is about 3,100 Gemma tokens, docs/data-v2.md). Observations stay under about 3k tokens. Prefer a few mechanics that interact deeply over many shallow ones.
- **P6. One action space.** Reuse `build`, `train` and `use_ability`. The only new tool is `research` (the README already lists it).
- **P7. Deterministic, integer-only sim,** as now.
- **P8. Behind a flag.** Match config gets `"ruleset": "v2"`. v1 stays frozen. Since 2026-12-17 (#95) Depth (v2) is the default a player gets (match setup, Quick Battle, `--play`, the browser build, online matches) and v1 is offered as "Rush"; a config without `"ruleset"`, and with it training, the harness, Halo evals and datasets, is still v1. Traces record the ruleset, and training sets never mix rulesets.

## 4. Mechanics, in phases

Each phase ends with a league round (about 3,000 games) and must move the §5 metrics before the next phase starts. Names are placeholders in our own setting. The binding interface and the current numbers are in `docs/spec-v2.md` and `game/data/v2/*.json`; where this section differs, they win.

### Phase A: greed versus safety (economy and defence; causes 1, 4, 6)

- **A1. Node saturation.** One worker mines a node at a time; others wait or move to a free node nearby. A 5-node base saturates at about 10 workers, so growth needs more bases.
- **A2. Depot** (Hackers *Relay Shack*, Suits *Branch Office*). A 3×3 building costing about 150 brass that accepts brass and adds +10 pop. The pop cap becomes 10 from the HQ plus 10 per depot, up to 60. Expansion and supply are the same building, so every depot is a choice between army now and economy later.
- **A3. Map rework** (`gen_maps.py`).
  - Home nodes hold about 7,000 in total and run dry at around 6–7 minutes at saturation.
  - A natural expansion of 3 nodes sits behind a choke.
  - Two thirds sit in the open.
  - A rich centre site holds 2 × 4,000.
- **A4. Static defence** (Hackers *Spark Coil*, Suits *Sentry Post*).
  - A 2×2 building costing about 100 brass, with about 400 hp, range 6 and about 12 damage per second. It requires a barracks.
  - It can only be placed within 8 tiles of your HQ or a depot.
  - It is efficient on defence and useless on offence, which makes turtling and holding an expansion viable.

Expected effect: boom and turtle archetypes enter the equilibrium, while a rush still kills an undefended boom.

### Phase B: composition counters (cause 2)

- **B1. Armour classes** `light | armoured | structure`, and a damage table per weapon class in integer percent:

  | weapon | light | armoured | structure |
  |---|---|---|---|
  | rifle | 100 | 50 | 50 |
  | cannon | 75 | 125 | 150 |
  | blast | 125 | 50 | 75 |
  | charge | 50 | 175 | 150 |
- **B2. One anti-armour infantry unit per faction**, trained at the barracks.
  - Hackers *Spanner*: cheap, range 3.5, a slow magnetic charge.
  - Suits *Liquidator*: rail rifle, range 6, slow.
  - Both are strong against tanks and buildings and weak against infantry.
- **B3. One siege unit per faction**, trained at the factory.
  - Range 9, minimum range 2, fragile and slow.
  - It outranges coils, posts and the HQ turret, which counters turtling. It dies to raids.
- **The resulting cycle:**
  - An infantry swarm loses to tank splash.
  - Tanks lose to anti-armour.
  - Anti-armour loses to infantry.
  - Static defence loses to siege.
  - Siege loses to fast raiders.

### Phase C: commitments and hidden information (cause 3)

- **C1. Tech building** (Hackers *Back Room*, Suits *R&D Floor*) and the `research` tool. A short list of upgrades: weapons +1, armour +1, gather speed +15 %, unit speed, depot +5 pop. They cost brass and time and give nothing now, which sets up the trade between army now and a stronger army later.
- **C2. One exclusive doctrine per game,** chosen at the tech building. It takes 60 s, and a scout can see it as a lit sign on the building.
  - Hackers *Swarm*: infantry −15 % cost, longer hijack range.
  - Hackers *Overclock*: tanks +20 % damage, and an EMP jam that disables a Spark Coil or Sentry Post for 10 s.
  - Suits *Fortress*: Sentry Posts +50 % hp and +2 range, and Enforcers gain armour.
  - Suits *Drone Wing*: unlocks a fast, fragile drone that flies over terrain, for scouting and harassment.
- **C3. Scouting you pay for.**
  - Suits *survey sweep*: reveals a 10-tile circle for 8 s, from the HQ, with a 45 s cooldown.
  - Hackers *tap*: a worker plants a hidden sensor that gives vision until an enemy unit stands next to it.

### Phase D: map control and the map pool (cause 5)

- **D1. Neon Masts.**
  - 3 to 5 neutral points. Units next to a mast for 15 s capture it, and any enemy unit in range contests it.
  - A held mast gives brass per minute and vision.
  - This gives fights away from the bases and gives raids a target.
- **D2. Optional second win condition:** hold a majority of the masts for 3 unbroken minutes. This rewards map control as its own plan, at the cost of more rules text. It is Akshay's decision; we can also try it as a league toggle and let the metrics decide.
- **D3. Map pool.** Three maps drawn by seed (open, chokes, long rush distance), so a memorised build order fails.

## 5. How we measure depth

`harness/depth_report.py <batch> <trace_dir> ...` produces the following scorecard on any league batch. The "today" column comes from the v1 league; v2 must reach the targets.

| metric | v1 today | v2 target |
|---|---|---|
| Archetypes with ≥ 5 % equilibrium weight (`nash_support`) | 3: tank, rush, all-in, all aggressive | ≥ 5, including at least one economic and one defensive archetype |
| Default scripts' share of the equilibrium when they join (`anchor_share_with_anchors`) | 0.99 | ≤ 0.5 |
| Best fixed strategy vs the field (`best_vs_field`) | hard 91 % | ≤ 65 % |
| Top-10 strategies without a counter that wins ≥ 60 % (`uncountered`) | hard, normal | none |
| **Value of information:** an adaptive bot (scouts, then picks the counter-archetype) minus the best fixed archetype | not measured; expected ≈ 0 | ≥ +10 points |
| The same bot with fog versus omniscient | not measured | ≥ 10 points apart |
| **Counter-pick value** (`counter_pick`): knowing which strategy the opponent drew from the equilibrium mix and picking its best observed counter, minus 50 % | not measured | ≥ +10 points |
| Median game length | 6.7 min | 10–15 min |
| Suits share of wins at normal | 54.6 % | 45–55 % |
| Rules prompt (characters / 4; Gemma's tokenizer counts more, P5) | ≈ 1,040 tokens | ≤ 3,000 |

The counter-pick value is the bot-independent version: it reads only the win matrix, so it says whether the game rewards knowing the opponent's plan even when no scripted bot reacts well. It collapses toward zero or below when an uncountered strategy holds equilibrium weight. The adaptive-bot test is the one that matters most. If a script that reads the opponent and switches plans cannot beat fixed scripts, the game still does not reward responding to information, and no model can learn to. The two "not measured" rows need that bot, plus an omniscient flag for the scripted bot. Phase A builds both, so v1 gets measured on them too.

## 6. Work plan

| lane | Phase A work |
|---|---|
| sim | `ruleset` in config; saturation, depot, coil/post, pop cap from buildings; v2 data files (`game/data/v2/`); selftest cases; determinism kept |
| data/map | `district_two` (v2 economy layout) in `gen_maps.py` |
| ai | the scripted bot builds depots, expands and places coils; new archetypes (expand, turtle-expand, timing); the adaptive bot; omniscient debug flag; rules text and `tools.json` per ruleset |
| harness | ruleset through batches and traces; league v2 batches; `depth_report.py` after each round |
| ui/render | placeholder models (recoloured Kenney kits), build-menu entries, pop display |

Rough size: Phase A takes about 3–4 agent-days including a league round. Phases B, C and D take about 2–3 each. A league round is about 3,000 games and 2–3 h of local CPU. Per the local-eval rule, it runs only when no Halo eval is running.

## 7. Risks

- **A small model may do worse before it does better.** More rules and a bigger state can lower Gemma E2B's win rate at first. Mitigations: gate each phase, hold to the prompt budget, and keep v1 as a curriculum stage (train on v1, then move to v2).
- **The scripted bot is the bottleneck.** League data, SFT rows and opponents all come from it. If it plays v2 badly, the data is bad. Bot work is the largest cost in every phase.
- **Balance will churn.** Every phase needs a balance round, and faction asymmetry multiplies the work.
- **Halo:** nothing in v1 changes before 2026-12-13.

## 8. Decisions for Akshay

1. Start Phase A now in this lane (v2 behind the flag, league runs only when no Halo eval is running), or after 2026-12-13?
2. Should the mast win condition (D2) be in or out, or tried as a league toggle and decided by the metrics?
3. After Halo, does v2 become the default for new training, or stay a curriculum stage after v1?

## 9. Balance log (ruleset v2 data)

Each change lists the measurement that motivated it. Faction batches are level-vs-level mirrors (scripted v2 bot), both seat orders, 8 seeds per map on the three pool maps, seeds 710000-710023: 48 games per level.

**2026-12-10: Hackers worker carry 8 → 10** (`game/data/v2/units.json`).
- Cause: v2 lets one worker mine a node at a time (`node_miners` 1), so a node's income is carry ÷ gather time. Suits workers carry 10 and Hackers workers carry 8 with the same 120-tick gather, so every Suits node paid 25% more. In v1, cheaper Hackers workers made up for it; in v2, workers past saturation only queue.
- Measured Suits win share at equal level:

| Hackers data | hard vs hard | normal vs normal |
|---|---|---|
| v2 as built | 71% | 94% |
| worker carry 10 | 52% | 46% |
| tank pop 3 → 2 | 56% | 75% |
| both | 50% | 33% |

- Carry 10 alone lands near 50% and matches income per node across factions; Hackers keep the cheaper, faster worker.
- Still open: map-level skew under mirror bots (long_haul favours Suits, district_two Hackers). The variant league measures it with diverse strategies before any map change.

**2026-12-10 (after the sim follow-up and bot round 2): Hackers worker carry 10 → 9, mast hold 3 → 4 minutes, Suits drone hp 60 → 80 and damage 5 → 6.**
- The sim follow-up gave v2 bots per-unit observations up to the pop cap (Hackers bots had lost unit state above 30 units in 46% of their decisions), and bot round 2 removed supply blocks (24.5% of league seats → 1.0%). Both had held Hackers back, so carry 10 overshot: Suits won 3% of normal mirrors.
- Balance suite (same seeds per copy: 64 mirror games, normal and hard, plus a 400-game mini-league of sampled variants):

| Hackers carry | Suits, normal mirrors | Suits, hard mirrors | Suits, mini-league |
|---|---|---|---|
| 10 | 3% | 53% | 40.5% |
| 9 | 50% | 41% | 47.9% |
| 8 | 75% | 25% | 59.4% |

- Mast hold and drones come from a paired test (the same 600 league pairings before and after, pre-fix code): mast endings 188 → 122, Drone Wing 28% → 36% vs the field, Suits 46% → 48%. The same test cut Overclock's bonuses (+20% → +10% tank damage, slow 100% → 50%) with no effect on the Overclock archetype (83% → 84%), so they stay as built; after the bot fixes that archetype is at 73% with carry 9.

**2026-12-11: balance round (code 2e6d7b7). Drone, Suits doctrines, four bot presets, placement rule in the prompt.** It targets the §10 follow-ups.

Kept changes:
- **Drone** (`units.json`): cost 70 → 55, range 3 → 4.5 tiles.
- **Fortress** (`tech.json`):
  - cost 200 → 150, research 1200 → 900 ticks;
  - the +1 armour now covers every army unit (was infantry only);
  - new: +25% hp for the HQ, depots, barracks, factory and lab.
- **Drone Wing:** cost 200 → 150, research 1200 → 900 ticks, new +25% drone hp.
- **Swarm and Overclock:** unchanged.
- **Bot presets** (`scripted_bot_v2.gd`, docs/ai.md). Each fix won in two separate seed groups on its own preset row (points vs the field):
  - turtle: second base at 3600, Fortress at 3000, barracks at 5 workers, attacks from 9000 at a 1.3× edge, meets attacks in the field (+10.8, +4.2);
  - boom: turret at 2400, home guard of 2, factory at 3600, attacks from 9000 (+9.4, +3.1);
  - fortress: meets attacks in the field (+3.3, +6.7);
  - drone_wing: lab at 3600, doctrine at 4200, harass from 6000. In the doctrine screen this moved Drone Wing from −24.4 to −4.4 in-plan and its row from 38% to 58%.
- **Placement rule in the rules prompt** (`game_rules.gd`, `prompt.gd`):
  - Why: in 40 league games, 73% of scripted builds stood on tiles the state does not list. That covers every sensor, 87% of turrets and about 60% of home buildings.
  - The prompt now states the rule (footprint inside the map, explored, no terrain, building or brass node) and says the listed spots are examples.
  - Bots never read the prompt, so their play is unchanged. E2 reproduces the earlier local run game for game.

How it was measured:
- Each candidate played the same 2,552 games on Hugging Face cpu-xl jobs (`harness/cloud/hf_batch.py`):
  - the hard preset round robin of §10 (1,368 games);
  - the four doctrine presets with doctrine `none` on the same pairings (720);
  - level mirrors, normal and hard, both seat orders (64, seeds 730000+);
  - a 400-game mini-league of sampled variants.
- Every candidate had 0 failed games and passed the local-vs-cloud determinism gate (18–24 canaries identical).
- **In-plan doctrine value** = the preset's win rate with its doctrine minus the same preset with doctrine `none`, on the same games. It is positive when the doctrine pays inside its own plan; 2se is about ±7.
- The choice rule was written before any result (scratch `choice_rule.md`):
  - guardrails: Suits 45–55% in the round robin and the mini-league; mirrors 8–24 of 32; equilibrium support ≥ 4; held-out counter-pick ≥ +10; best vs field ≤ 80%; 0 failures;
  - then, the doctrine values closest to a +5..+10 band.

| candidate | data vs d04d009 | Suits, round robin | Suits, mini-league | mirrors, Suits wins normal / hard (of 32) | equilibrium support | held-out counter-pick | best vs field | in-plan value Swarm / Overclock / Fortress / Drone Wing |
|---|---|---|---|---|---|---|---|---|
| d04d009 (§10) | | 44.9% | | | 5 | +19.6 | overclock 76% | not measured |
| E2 | drone, placement prompt | 46.5% | 49.9% | 16 / 13 | 4 | +17.6 | overclock 74% | −10.6 / −2.8 / 0.0 / −24.4 |
| C | E2 + bot presets | 48.0% | 49.9% | 16 / 13 | 4 | +14.4 | swarm 71% | −9.4 / −10.0 / −0.6 / −8.3 |
| **D, kept** | C + Fortress, Drone Wing | 52.0% | 53.1% | 23 / 16 | **5** | +16.5 | harass 68% | −12.2 / −9.4 / +2.2 / −4.4 |
| B | D + Swarm, Overclock 150 / 900 | 50.7% | 53.9% | 23 / 15 | 2 | +7.9 | overclock 71% | −8.9 / −4.4 / +5.0 / −3.9 |
| A | B + Swarm +20% infantry and antiarmor hp | 48.7% | 50.1% | 23 / 15 | 1 (swarm 0.98) | −5.9 | swarm 80% | +1.1 / −7.2 / +8.3 / −5.0 |

**A and B fail the depth guardrails.**
- A: +20% hp makes Swarm the whole equilibrium, and nothing counters it at 60%.
- B: cheaper Swarm and Overclock leave Swarm and masts without a 60% counter.

**C, D and E2 pass, and D is closest to the band** (sum of distances 43.8, against 48.3 for C and 57.8 for E2). Compared with d04d009:
- the presets are flatter: best vs field 68%, against 76%;
- Drone Wing goes from 29% to 59% vs the field, and turtle from 20% to 24%;
- the equilibrium keeps five strategies: overclock 0.39, rush 0.27, timing 0.14, fortress 0.10, mast 0.10;
- every top-10 preset still has a counter at 60% or better;
- held-out counter-pick is +16.5, median game length 10.1 min, and end reasons are HQ 89%, masts 9%, elimination 2%.

Still short after this round:
- **Doctrines are still not worth +5..+10 each in-plan.** Fortress (+2.2) and Drone Wing (−4.4) are now within noise of break-even. Swarm (−12.2) and Overclock (−9.4) presets would still win more without their doctrine. Both validated ways of making them pay (B cheaper, A cheaper and tougher) collapsed the counter web, because those two are already the strongest presets (67% vs the field). So they stay as built for Halo.
- **Suits win 23 of 32 normal mirrors** (72%, 2se ±16), inside the guardrail but high; hard mirrors are 16 of 32.
- **Rush (31%) and turtle (24%) remain weak presets,** and the adaptive bot is −12.7 points behind the best fixed preset.

## 10. Final measurement (2026-12-10, code d04d009)

Two runs on the balanced data in §9, both through `harness/depth_report.py`.

- **Sampled-variant league** (`harness/batches/league_v2r_g1.json`, 3,616 games): 120 variants sampled from the v2 archetype table (12 archetypes; knob ranges in `harness/variant_league.py`), the easy/normal/hard anchors, and 616 value-of-information games (adaptive and omniscient twins).
- **Hard preset round robin** (`presets_v2r_g1.json` and `presets_v2r_g2.json`, 1,368 games): the bot's 11 presets at level hard, every pair, cross-faction seat orders, 18 seeds per seat order on the three pool maps (doctrine presets play only their own faction). This asks whether competently played strategies counter each other, which the sampled league cannot: random knob draws are mostly worse than a tuned preset.

Run health: 4,984 games, 0 failures; every trace validates; 40 sampled replays re-run to the same hash. Seats stuck at the supply cap with 250+ brass for 30+ s: 0.6% (league) and 0.8% (presets), against 30% before bot round 2.

**Scorecard against §5**

| metric | v1 | target | sampled league | hard presets |
|---|---|---|---|---|
| Strategies with ≥ 5% equilibrium weight | 3, all aggressive | ≥ 5, incl. economic and defensive | 3: boom 77%, tech_overclock 15%, tech_fortress 7% | **5**: overclock 41%, rush 27%, masts 12%, timing 12%, fortress 6% |
| Default scripts' share of the equilibrium | 0.99 | ≤ 0.5 | 0.99 | (all players are the default script) |
| Best strategy vs the field | hard 91% | ≤ 65% | hard 95%; best sampled: boom 69% | overclock 76% |
| Top-10 strategies with no counter ≥ 60% | hard, normal | none | hard, normal | **none** |
| Counter-pick value (in-sample / held-out) | not measured | ≥ +10 points | **+9.3 / +10.1** | **+44.6 / +19.6** |
| Adaptive bot minus best fixed strategy | not measured | ≥ +10 points | −27.9 | −10.0 |
| Omniscient minus fogged twin | not measured | ≥ 10 points | +3.0 (198 pairs) | not run |
| Median game length | 6.7 min | 10–15 min | **10.8 min** | 9.7 min |
| Suits share of decisive cross-faction games | 54.6% | 45–55% | **50.0%** | 44.9% (54.5% when neither side is a doctrine preset) |
| End reasons | 73% HQ | | HQ 86%, elimination 7%, masts 6%, time cap 1% | HQ 91%, elimination 3%, masts 6% |
| Rules prompt (characters / 4; Gemma's tokenizer counts more, P5) | ≈ 1,040 tokens | ≤ 3,000 | 2,281 then; 2,420 now (docs/ai.md) | |

Held-out counter-pick: pick the equilibrium and each opponent's best counter on a random half of the games, then score those picks on the other half (random splits scored both ways: 80 for the presets, 20 for the league). It removes the upward bias of taking a maximum over noisy cells; the in-sample +44.6 for the presets is mostly that bias, the held-out +19.6 is the number to quote.

**What changed from v1**

- Played well, the game is now a web of counters, not one plan. Among the hard presets every strategy has a counter that wins ≥ 60%: rush beats overclock 18–0, fortress beats rush 17–1, overclock beats timing, boom and fortress 18–0 each, adaptive beats fortress and drone wing 18–0 and turtle 36–0. Five strategies share the equilibrium, including a defensive one (fortress) and a map-control one (masts). In v1 only aggression had weight and nothing countered `hard`.
- Knowing the opponent's plan now pays: +10 points held out in the sampled league and about +20 among the hard presets. This is the signal planning can exploit; in v1 it was absent.
- Games are longer (median 10.8 min in the league vs 6.7) and factions are even in the league (50.0%).

**What is still short of target**

- *The scripted bot does not cash in the value of information.* The adaptive preset (scout, then counter) is −10 points behind the best fixed preset, and seeing through fog is worth +3 points to the scripted bot. The counter-pick value says the information is worth +10 to +20 points to a player who maps it to the right counter; the scripted adaptive logic does not. That gap is what an LLM player can be measured on.
- *Tuned scripts still beat random knob draws:* hard wins 95% against the sampled field and takes 0.99 of the league equilibrium. This is about the sampled knob ranges (most draws are incoherent builds), not about one plan dominating, as the preset round robin shows.
- *Balance follow-ups:*
  - Overclock is the strongest preset, at 76% vs the field. Only rush (100%), swarm (50%) and masts (50%) hold it.
  - The Hackers doctrines (overclock 76%, swarm 72%) outclass the Suits ones (fortress 44%, drone wing 29%). That pulls Suits to 44.9% in the preset round robin, against 54.5% when neither side is a doctrine preset.
  - Turtle (20%) and drone wing (29%) are dead strategies.
  - Boom leads the sampled league but sits at 44% among hard presets, with only 2% equilibrium weight. The "economic" half of the support target is not met there.
  - Mast holds end only 6% of games (31% in the earlier diagnostic league, with the 3-minute hold and the pre-fix bot). The masts preset still wins 60% and has 12% equilibrium weight, so masts matter mainly as map control.

Reproduce: `python3 harness/depth_report.py harness/batches/league_v2r_g1.json traces/league_v2r_g1 --matrix` and `python3 harness/depth_report.py harness/batches/presets_v2r_g1.json traces/presets_v2r_g1 harness/batches/presets_v2r_g2.json traces/presets_v2r_g2 --min-games 18 --matrix`. Traces are kept as `.jsonl.gz`; every harness reader accepts them.

## 11. Beyond the tank rush (#89, 2026-12-17)

Ray's ask: a bigger map, remote resource sites, more units and buildings, so a tank rush is
one strategy among several. Built on v2; v1 untouched (`v1_lock.py check` 36/36).

**Baseline (clean `main`, e9c691e).** 912 games, hard presets round robin, three old maps,
two seeds (`harness/batches/rr_before.json`). Already covered: remote sites (depots, thirds,
a rich centre), antiarmor/siege/drone/turret/lab/sensor, v2 and its maps in match setup.
Missing: a large map, truly remote rich sites, a new unit and a new building, bots using them.
Vs the field: overclock (the tank archetype) 68%, swarm 67%, harass 65%, adaptive 60%,
drone_wing 58%, mast 56%, fortress 47%, timing 40%, rush 39%, boom 34%, turtle 17%.
Overclock lost only to rush (17%) and swarm (33%).

**Built.**
1. `frontier`, 112x112, selectable as "Frontier (large)" (`rules.extra_maps`, so the
   `map_pool` seed mapping is unchanged). Two remote depot sites per side, 3 nodes of 3000 at
   150%, rush path 130 tiles.
2. Raider (Skimmer / Repo Rider): fast barracks unit for hitting remote depots.
3. Bastion (Slag Spitter / Rail Nest): anti-armour static defence, needs a lab, anchored to
   an hq or depot, max 4.
4. Bots: `remote_at` knob, bastion knobs, presets `outpost`, `raiders`, `bulwark`; `boom`
   takes remotes.

**After, frontier** (`rr_after_frontier.json`, 272 games, 14 presets): swarm 89%, overclock
77%, outpost 73%, boom 64% (takes remotes), adaptive 60%, harass 58%, fortress/drone_wing 54%,
raiders 48%, timing 42%, mast 31%, turtle 25%, bulwark 17%, rush 10%. Rush dies on the long
path. Overclock now loses to outpost, bulwark and swarm. Equilibrium support: swarm 0.34,
overclock 0.32, boom 0.32.

**After, old maps** (`rr_after_new.json`, 360 games, new presets vs the old 11): overclock 83%
(n=18), swarm 78%, outpost 65%, harass 64%, raiders 64%, others 19-56%. Raiders beat overclock
67%, outpost beats the cheap archetypes.

**Tried for the tank answer.** First bastion (380/480 hp, 26/34 dmg, 130/160 cost) did not
help against overclock (outpost 12%). Raising hp alone and making the lab/bastion essential
fixed bulwark never building one, but not the result. Final 520/640 hp, 32/42 dmg, 90/110
cost: outpost vs overclock 12% -> 50%, bulwark 6% -> 31% (96-game dev batch).

**Verdict.** Tank still wins most often; on frontier it is no longer the single best reply
(swarm, outpost, boom share the equilibrium) and rush is dead there. Pure static defence
(bulwark) is weak. Cell samples are small (2-4 games). Next: a second building (refinery or
outpost), bulwark/turtle polish, Hackers vs Suits doctrine gap (Suits won 47% of decisive
frontier games). Rules prompt is 2,572 tokens (was 2,420; soft budget 2,500, hard 3,000).

## 12. A second building: the refinery (#92, 2026-12-17)

Ray's ask (#92): a second new v2 building that makes taking and holding remote sites worth
more. v1 untouched (`v1_lock.py check` 36/36).

**Design.** Two candidates from §11: an outpost (a forward base: supply, production or
healing) and a refinery (a bonus on remote income). The refinery won because it changes the
one number an expansion decision turns on, brass per trip, without a second pathing,
supply or production system, and because a scripted bot can judge it from state it already
reads (depots with nodes). Slag Still (Hackers) / Brass Exchange (Suits): 2x2, unarmed,
needs a barracks, must stand within 6 tiles of **a finished depot** (the hq is not an
anchor, so the bonus is for expanding, not for the main base), max 3. A load delivered to a
depot with a finished own refinery within 6 tiles pays +50% (`refine_pct`; the best refinery
counts, they do not stack); hq deliveries are plain. It is a structure that can be shot, so
a raid on a remote now costs the refinery and the bonus, not just the depot. Hackers 380 hp,
cost 100; Suits 480 hp, cost 125. Spec: `docs/spec-v2.md` §15.

**Bots.** Knobs `refineries` (per depot that has brass nodes) and `refinery_at`; built
before army and turrets unless the base is under attack. `boom` and `outpost` take one per
depot from 2400; new preset `tycoon` (4 bases and the remotes from 3000, refineries from
1800, logistics, 48 workers, a late tank and siege army).

**Measured.** Hard presets, seed 92000, one game per seat order and map and faction pairing,
all pairs with `boom`, `outpost`, `overclock` (and `tycoon` after) against the 14 older
presets: 424 games before (`harness/batches/rr_refinery_before.json`), 616 after
(`rr_refinery_after.json`). Win rate vs the 14-preset field (cells of 2-4 games, so about
+-7 points):

| preset | frontier before -> after | old maps before -> after | all four before -> after | brass/min before -> after (frontier / old) |
|---|---|---|---|---|
| boom | 65.4% -> 57.7% | 38.5% -> 46.2% | 45.2% -> 49.0% | 1235 -> 1428 / 1112 -> 1297 |
| outpost | 78.8% -> 73.1% | 71.8% -> 69.9% | 73.6% -> 70.7% | 1190 -> 1364 / 1113 -> 1279 |
| overclock | 73.1% -> 84.6% | 62.8% -> 66.7% | 65.4% -> 71.2% | 854 -> 877 / 804 -> 812 |
| tycoon (new) | 67.9% (n=48) | 41.1% (n=144) | 45% | 1499 / 1290 |

Gathered brass per game-minute is up 15-17% for the three presets that build refineries and
flat for overclock, which does not. That income does not convert into wins on its own: the
refinery presets are slower to an army, and **overclock beats them more often** (old maps:
vs boom 3/6 -> 6/6, vs tycoon 6/6, vs outpost 4/6 -> 4/6; frontier 0/4 -> 3/4 vs boom and
outpost). boom (the weakest expansion preset) gains most on the old maps; outpost, already
the strongest, gives back a few points. Nothing dominates: overclock stays the best of the
four (it did before) and tycoon is mid-table (45%). Equal-weight round robin means these
numbers move with the field, so read them as a before/after of the same 14 opponents.

**Tried first and dropped.** +30% for 110/135 brass, refinery always essential even while
defending: income only +3-6%, outpost 73.6% -> 59.1% (all four maps), boom 45.2% -> 43.3%:
a cost the bonus did not repay. +50% at the depot's own price, built only when the base is
not under attack, is the version above.

**Verdict.** The refinery does what was asked (remote and natural depots pay 15-20% more
brass per minute and a raid has something to kill) without making economy presets win by
default; the counter is the same one as before, an early tank push. Rules prompt 2,676
tokens (was 2,572; soft budget 2,500, hard 3,000). Not done: a refinery-aware raiders
preset (target refineries first), and a second effect (supply) for the same building.

## 13. Turtling and static defence (#93, 2026-12-17)

Ray's ask (#93): after #89 the defensive presets were the weakest strategies (bulwark 17%, turtle
25-31% vs the field on Frontier). v2 only, v1 untouched (`v1_lock.py check` 36/36); no rules,
data or prompt change, so the rules prompt stays 2,676 tokens (soft budget 2,500, hard 3,000).

**Why they lost** (88 games each, `b93_base_f`). Not weak guns: in one lost game turtle killed 160
units. The bots were starved. They gathered 8.3-8.7k brass a game against 13-14k for the
opponent, built 80 units against 110-170, and lost the economy to raids. Causes in the bot:
(1) two bases, no remote sites, 22 workers while every hard opponent takes three bases or
more; (2) bulwark bought its lab and all four bastions in the main by tick 3400, with 13
workers, and then expanded; (3) every gun was "essential", so brass was saved for turrets
(and for rebuilding them) ahead of the army (turtle built 56 units in a game, swarm 197);
(4) the main base filled up first, so the bastions stood where the fight was not; (5) the
transition to a win condition already existed (a wave once the army is strong, a counter-attack
when an assault breaks) but the army was too small to use it.

**Fix, in the bots first.** Presets `turtle` and `bulwark` expand from 1800/2000 to three
bases, take the remote sites from 3000, keep 30 workers and run 3 barracks and 2 factories;
bulwark starts its lab at 3600 and its bastions at 4800 (2 per base, 4 in all). New knobs
`def_spread` (the next turret or bastion goes to the base with the fewest, ties to the one
nearest the enemy, instead of filling the main first) and `def_core` (how many per base are
bought ahead of the army; the rest come out of what it leaves over). Both default to the old
behaviour, so no other preset moves.

**Measured** (hard presets, win rate vs the 14 other presets, each preset's games with the
other included; cells are small, about +-7 points). Before = main at 61b7639 (`b93_base_f`,
`b93_base_old`), after = this branch merged with the refinery (#96), 15 presets
(`b93_m_f`, `b93_m_old`, `b93_m_full`).

| | frontier before -> after | old maps before -> after |
|---|---|---|
| turtle | 31% (n=88) -> 57% (n=96) | 23% (n=132) -> 37% (n=144) |
| bulwark | 17% (n=88) -> 37% (n=96) | 21% (n=132) -> 40% (n=144) |

The full 15-preset round robin on Frontier (`b93_m_full`, 320 games, one game per seat order,
faction pairing and pair): tycoon 75%, overclock 71%, swarm 68%, outpost 67%, boom 62%,
harass 60%, fortress 57%, turtle 56%, adaptive 54%, drone_wing 50%, bulwark 42%, raiders 42%,
mast 31%, timing 31%, rush 2%. All 15 strategies are in the equilibrium support and no
preset has a counter at 60% or more among the top ten, so nothing became the single best
reply. Per opponent (frontier and old maps pooled): both lose to fortress (0 of 12 games
for each) and to outpost (turtle 6 of 24, bulwark 0 of 24); turtle also loses to overclock and
swarm on the old maps (0 of 6 each) but beats swarm on Frontier (4 of 4), and beats raiders
(20 of 24) and bulwark; bulwark beats rush and timing (18 of 24 each) and is level
with turtle. On the old maps turtle is at 37%, a little under the 40% goal: those maps have
no remote sites, so the extra bases are the natural and the third only.

**Tried.** Economy knobs alone (3 bases, remotes, 30 workers): turtle 19% -> 44%, bulwark
23% -> 16% (its bastions were still all in the main). Plus spreading the guns and a later
lab: bulwark 42-47%. A "float" rule that buys up to two extra guns per base when brass
idles (with 2 turrets per base all essential): bulwark 47% -> 22%, dropped. Making only the
first gun per base essential: turtle 33-39% -> 60-64% in the dev batch (which counted the old
bulwark in the field, so about 5 points high). Dev batches used seeds 93100-93101 on Frontier; the final ones 93000-93001 (Frontier), 94000 (old maps) and 95000 (full round robin).

**Verdict.** Both are real options now (turtle about the median, bulwark a little below it)
without winning by default. What still does not work: bulwark against swarm (2 of 12) and
both against fortress (siege out-ranging the nests), and a turtle that floats
a lot of brass once pop is maxed. Next: static defence that scales with brass, and a
siege-aware placement (guns behind the line a Fortress or Pipe Mortar can reach).

## 14. Hackers vs Suits across maps (#94, 2026-12-18)

Ray's ask (#94): §11 left "Suits won 47% of decisive Frontier games". Measure both factions on every v2 map and tune so neither
is favoured. v2 only; v1 untouched (`v1_lock.py check` 36/36).

**Method** (`harness/faction_balance.py`). Every Hackers-capable hard preset (the 11 free ones plus swarm and overclock) meets
every Suits-capable one (the 11 free plus fortress and drone_wing) on all four v2 maps (the pool and Frontier), in both seat
orders, so each free preset plays both factions: 1,352 games per seed. The measure is the Suits share of decisive games with a
95% Wilson interval. "Free" = no doctrine preset on either side. Before = `main` with #93 merged (da2ce35 + 4d28f3b), seeds
94200-94201, 2,704 games; after = the data below, the same seeds and pairings, 2,704 games; 0 failed games. The same
generator reproduces both: `python3 harness/faction_balance.py gen --id fb_x --seeds 2 --seed-base 94200 --out fb_x.json`, then
`run_batch.py` and `faction_balance.py report`.

| Suits share | before (n, 95% CI) | after (n, 95% CI) |
|---|---|---|
| district_two | 50.0% (676, 46.2-53.8) | 46.2% (676, 42.4-49.9) |
| canal_cross | 56.7% (676, 52.9-60.3) | 55.2% (676, 51.4-58.9) |
| long_haul | 45.9% (676, 42.1-49.6) | 44.4% (676, 40.7-48.1) |
| frontier | 49.5% (675, 45.7-53.2) | 49.9% (673, 46.2-53.7) |
| all maps | 50.5% (2,703, 48.6-52.4) | 48.9% (2,701, 47.0-50.8) |
| free presets only | 53.4% (1,935, 51.2-55.7) | 52.5% (1,933, 50.2-54.7) |
| Hackers doctrine vs free Suits | 34.7% (352) | 23.3% (352) |
| Suits doctrine vs free Hackers | 56.8% (352) | 61.1% (352) |
| seat order (Hackers in seat 0 / 1) | 51.2% / 49.8% | 49.6% / 48.2% |

**Where the gap comes from** (before):
1. *Frontier is not skewed any more* (49.5%). The 47% in §11 predates #92 and #93 and was a 14-preset-field result with doctrine
   presets pinned to one side; with every preset on both sides it is 50%.
2. *Two offsetting skews hide in the 50.5%.* Among free presets Suits win 53.4% (canal_cross 56.8%). The two Hackers doctrine
   presets are the strongest on the board: swarm and overclock win 66% / 71% as Hackers, and the Suits doctrines add almost nothing
   (fortress 54%, drone_wing 47% as Suits; doctrine vs doctrine, Suits win 14% of 64). Hackers doctrines cancel the Suits skew in
   the total, so the total can read "balanced" for a bad reason.
3. *Style, not map.* As Suits, economic and defensive presets do much better than as Hackers (turtle 62% vs 22%, boom 61% vs 44%,
   bulwark 47% vs 25%, tycoon 61% vs 37%); raiding presets the opposite (raiders 79% as Hackers vs 33% as Suits, harass 78% vs 35%).
   That is the identity (cheap fast raiders against sturdy buildings) and is kept.
4. *Maps tilt the same way every run.* canal_cross favours Suits (55-58% in every run), long_haul Hackers (44-46%); on canal_cross
   the mast preset wins about 90% for both factions, so what is measured there is mostly who holds the masts (mast preset 95% as Suits, 81% as Hackers in the before run).

**Tried** (676-game paired dev runs, then 1,352-game full-set runs on seed 94200; SE of one map cell is about 5 points, of the
total 2.7):

| candidate | all | district_two / canal_cross / long_haul / frontier |
|---|---|---|
| main (before) | 50.0 | 49.7 / 56.2 / 46.2 / 47.9 |
| Hackers carry 9 → 10 | 41.6 (dev run, 676) | 36 / 47 / 38 / 45 |
| Suits doctrines up (Fortress +10% army damage, Drone Wing hp +50%, damage +30%) | 55.6 (676) | 56 / 62 / 52 / 53 |
| both | 44.7 (676) | 39 / 49 / 44 / 47 |
| gather 114 + doctrines +15% / +60% hp, +40% dmg | 53.7 | 52 / 58 / 49 / 55 |
| carry 10 + the same doctrines | 47.0 | 40 / 52 / 45 / 51 |
| carry 10 + stronger doctrines (+20%, hp +75%, dmg +50%) | 48.5 | 42 / 53 / 45 / 54 |
| gather 111 + doctrines | 51.9 | 47 / 61 / 46 / 54 |
| gather 111 + doctrines + Suits turret and bastion armor 2 → 1 | 51.3 | 47 / 60 / 45 / 54 |
| **gather 108 + doctrines (kept; seed 94200 only, the table above has both seeds)** | 48.9 | 47 / 55 / 44 / 50 |

Carry 10 alone is too much (Hackers win the pool maps by 15-25 points); the Suits armour change did nothing measurable and was
dropped. The kept 108 is the income-per-node parity that §9 chose in the first round: Hackers 9 per 108 ticks = Suits 10 per
120 ticks.

**Kept** (`game/data/v2/`):
- Hackers worker `gather_ticks` 120 → 108 (a load of 9 in 5.4 s, so each node pays the same per second for both factions;
  Suits still carry more per trip and keep the sturdier, dearer worker).
- Fortress: new +15% damage for every army unit (on top of turret hp/range, +1 armour, +25% building hp).
- Drone Wing: drone hp +25% → +60%, new +40% drone damage.

**Result.** Both factions are even over the whole field (48.9%, CI 47.0-50.8) and on Frontier (49.9%); neither seat order
matters (49.6 / 48.2). Fortress rises from 54% to 60% as Suits and Suits doctrines gain about 4 points against free Hackers.

**What remains, and why.**
- canal_cross 55.2% (CI 51.4-58.9) and long_haul 44.4% (40.7-48.1) sit on the edge of the 45-55% band and district_two went from
  50.0% to 46.2%: a faction number moves all maps the same way, so lowering canal_cross by 5 points would push long_haul and
  district_two below 40%. A map-specific skew this size would have to come from the maps (the masts and paths on canal_cross),
  not from the faction data, so none of it was tuned here.
- The Hackers doctrines are still stronger than the Suits ones (Hackers doctrine presets win 77% against free Suits presets,
  Suits doctrine presets 61% against free Hackers). The faster Hackers income lifted both Hackers doctrines (swarm 66 → 75%,
  overclock 71 → 80% as Hackers), so the gap in doctrine strength did not close. Making it smaller means weakening Overclock or
  Swarm, which §9 found collapses the counter web (they are already the top presets); left for a depth round of its own.
- Rules prompt: 2,687 tokens (was 2,676; soft budget 2,500, hard 3,000), text tool protocol 3,337.
