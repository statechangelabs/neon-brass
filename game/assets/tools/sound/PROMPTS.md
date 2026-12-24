# What the sound model was asked

The files in `game/assets/audio/sfx/neon_brass_generated/` come from these recordings, made on 2026-12-23 with OpenAI's sound model (the
Sound plugin, `audiogen` 1.0.24, in Codex 0.180.0; the plugin does not name the model's version). Codex (`gpt-6.3-astra`) turned each line
into the plugin's `caption` with a silent stretch between the takes. Nobody played or recorded them, and no person had listened to them when
they were added. `recipe.json` says which takes are used and `make_set.py` cuts them.

## Said before every list

Use your Sound plugin (skill generate-audio) to make the separate sound effects listed below for a real-time strategy game, and save each as a WAV file in the current folder under the given name. The game: a steampunk city at night, a grown-up war between machine crews, seen from about thirty metres up. Everything is heavy, mechanical and physical: brass, iron, steam, powder, high voltage. Nothing toy-like, no arcade or science-fiction bleeps, no synth sweeps. No music, no voices.
Each file holds several separate takes of the same event with silence between them, because I cut them apart afterwards. So each take must begin with a hard clean start, decay fully, and be followed by real silence before the next. The takes come from the same weapon or object in the same place, but each is a little different, as in real life. No background noise, no room tone between takes.
Make each file once, submit them at the same time, and use only the Sound plugin to create audio: do not synthesise with code. Ordinary tools may be used to download, measure and rename. End with, for each file: the exact tool arguments, sample rate, length, peak level.

## First batch

- laser.wav, 8 seconds: five separate single shots from a home-built coil rifle, one every 1.5 seconds. Each: a capacitor bank snaps with a hard electric crack, the slug leaves with a dry supersonic whip, a small brass coil rings for a moment. Each shot under half a second. Close, dry, outdoors, no echo.
- gunfire.wav, 8 seconds: five separate single shots from a heavy steam-assisted military rifle, one every 1.5 seconds. Each: a hard powder crack with weight in the chest, the bolt slams, a very short slap off a stone wall. Each shot under half a second. Close, mostly dry.
- hit_metal.wav, 8 seconds: five separate bullet hits on iron and brass armour plate, one every 1.5 seconds. Each: a sharp impact, a dull plate thud, a few bits of metal flying off. Not bell-like, no long ringing, under half a second each. Close, dry.
- hit_heavy.wav, 10 seconds: four separate hits of a cannon shell on thick riveted armour, one every 2.5 seconds. Each: a massive low blow, the plate buckles and groans, rivets and splinters scatter. About one second each. Close, dry.
- cannon.wav, 12 seconds: four separate shots of a steam tank's main gun, one every 3 seconds. Each: an immediate hard blast with deep low end, the brass breech recoils and clanks, a brief hiss of steam, a short echo off the houses. About one and a half seconds each. Medium close, outdoors.
- emp.wav, 12 seconds: four separate discharges of a tank-mounted high-voltage arc cannon, one every 3 seconds. Each: a violent crack of a big electric arc like a transformer blowing, raw buzzing current tearing through the air, sparks falling and dying out. About one second each. Close, dry, frightening, real electricity and not a science-fiction laser.
- explosion.wav, 16 seconds: four separate small explosions of a fighting machine being destroyed, one every 4 seconds. Each: a hard punch, a boiler bursts, torn metal and gears rain on cobblestones, a last puff of steam. About two seconds each. Medium close, outdoors.
- explosion_big.wav, 18 seconds: three separate very big explosions of an armoured building or a heavy tank, one every 6 seconds. Each: a huge low detonation that shakes the ground, a second blast inside, iron beams and masonry collapse, rubble settles. About four seconds each. Medium distance, city street, rolling echo.

## Second batch

Takes three to five of the second rifle are nearly one recording, and so are two of the explosions in each file, so not all are used.

- bang.wav, 12 seconds: four separate shots of a shoulder-fired anti-armour charge launcher, one every 3 seconds. Each: a blunt, violent launch blast with a hard pressure kick, a heavy steel spring and breech slam, burning charge fizzles out. Clearly different from a rifle: lower, shorter in the highs, brutal. About one second each. Close, mostly dry.
- laser_b.wav, 8 seconds: five separate single shots from a heavy home-built coil rifle, one every 1.5 seconds. Each: first a deep, solid thump of recoil that you feel in the chest, together with it the hard electric snap of a big capacitor bank, then a short dry crack of the slug and a trace of ringing brass. The low thump is as strong as the snap; not thin, not clicky. Each shot under half a second. Close, dry, outdoors, no echo.
- explosion_big_b.wav, 18 seconds: three separate very big explosions, one every 6 seconds, each about four seconds long, and each a different event: first, a factory boiler house goes up, a sharp crack, then a deep boom and roof iron crashing down. Second, a tall brick tower is blown at its foot, a dull double detonation, then long falling masonry. Third, an ammunition store, one hard detonation, then a ragged chain of smaller ones and burning debris. Medium distance, city street, rolling echo.
- train_done.wav, 8 seconds: two separate signals from a war factory that a machine is ready, the first at the start, the second at 4 seconds. Each: a heavy steel gate unlocks with a double clank, a short blast of released steam. No bell, no whistle, no tone, no melody. About one and a half seconds each. Medium close, dry.
- build_done.wav, 8 seconds: two separate signals that an iron building is finished, the first at the start, the second at 4 seconds. Each: a last rivet is hammered home with two hard blows, then a big boiler lights with a low whoomp and settles. No bell, no tone, no melody. About one and a half seconds each. Medium close, dry.

## The guns again, and the arc

A model that hears (Gemini) was given old and new sounds on one tape without being told which is which. It called the first rifle, tank gun
and arc gun a clack, a breech and breaking glass, so they were asked for again with the blast in front. The rifles, the arc
gun and the small explosion in the game are laid together from two recordings each (`recipe.json`): the character of one over the low end
of another. The arc gun is the
punch of its second recording with a trace of the third: the third alone was taken for a flame, never for electricity.

Takes of one file must be clearly different from each other, not the same recording again. These are guns being fired: anyone who hears one take alone must say at once "a gun was fired". The muzzle blast is nearly everything one hears; the mechanism of the weapon is at most a faint trace afterwards, never a clack, a latch or a clang.

- gunfire_b.wav, 8 seconds: five separate single gunshots of a heavy large-bore military rifle, one every 1.6 seconds. Each: a loud, full powder blast with a sharp supersonic crack on top and a hard punch in the chest, then a very short slap of echo off stone houses. Each under half a second. Outdoors, about ten metres away.
- laser_c.wav, 8 seconds: five separate single shots of an electric coil rifle, one every 1.6 seconds. Each: a violent electric discharge like a small lightning strike at close range, thunderclap-hard, with a deep punch below it and the crack of a supersonic slug, a trace of sizzling current. Each under half a second. A dangerous weapon, no zap, no sweep, no tone. Outdoors, about ten metres away.
- cannon_b.wav, 12 seconds: four separate shots of a tank's main gun, one every 3 seconds. Each: an enormous muzzle blast, a wall of low pressure with a hard crack in front, air rushing, a short echo rolling off the houses. About one and a half seconds each. Outdoors, about thirty metres away. No metal clang.
- emp_b.wav, 12 seconds: four separate discharges of a tank-mounted high-voltage arc weapon, one every 3 seconds. Each: a deafening lightning crack with a deep thump, then raw high-voltage current buzzing and tearing through the air for half a second, sizzling out. About one second each. Outdoors. No breaking glass, no metal, no science-fiction sweep.

Takes of one file must be clearly different from each other, not the same recording again. A listener who hears one take alone must know at once what it is.

- emp_c.wav, 12 seconds: four separate discharges of a giant Tesla coil used as a weapon, one every 3 seconds. Each about one second: a sharp snap as the arc strikes, then the harsh, ragged, crackling buzz of a long high-voltage arc in open air, as in a high-voltage laboratory, ending in a few last crackles. Pure electricity. No metal, no gunshot, no horn, no note.

## Airships

Takes of one file must be clearly different from each other in rhythm, weight and debris, not the same recording again.
- bomb_drop.wav, 8 seconds: four separate releases of a heavy iron bomb from an airship, one every 2 seconds. Each: an iron latch snaps open, then a short falling whistle that drops in pitch and stops abruptly. Exactly 0.6 seconds each, no impact. Seen from above, dry.
- bomb_hit.wav, 12 seconds: three separate impacts of a heavy demolition bomb in a street, one every 4 seconds. First: hits cobblestones, hard crack, deep blast, stones rain down. Second: goes through a roof first, then bursts inside, beams splinter. Third: hits brass machinery, blast with torn metal. About two and a half seconds each. Medium distance, outdoors.
- airship_ignite.wav, 10 seconds: two separate moments when the gas cell of an airship catches fire, at 0 and at 5 seconds. First: a hiss of escaping gas, then a huge soft whoomp and roaring flames. Second: a burst of canvas, then the flame runs along the hull with a rising roar. About three seconds each, dying away at the end. Medium distance.
- airship_fall.wav, 10 seconds: two separate falls of a burning airship, at 0 and at 5 seconds, each exactly 3.5 seconds. Course of each: steel cables snap and the hull groans under load; at 1.7 seconds its back breaks with a loud bang and iron ribs tear; then rushing flames and wind grow louder until it stops abruptly at 3.5 seconds. No impact on the ground.
- airship_crash.wav, 18 seconds: two separate crashes of a burning airship into a city street, at 0 and at 9 seconds, each about seven seconds. Course of each: the bow hits at once with an enormous low blow; at half a second the middle slams down, at 0.86 seconds the stern; gas and ammunition go up in one giant blast; then iron ribs collapse, glass and brass rain down, fire crackles on. The biggest sound in the whole game. Medium distance, city street with rolling echo.
- airship_engine_suits.wav, 10 seconds, a loop: the engines of a very large armoured bomber airship, four slow deep steam engines with big propellers, a heavy even throb, menacing. Full level from the first instant, no fades, no changes over time, the last instant matches the first so that it repeats without a seam. Only the engines.
- airship_engine_hackers.wav, 10 seconds, a loop: the single engine of a patched smugglers' balloon, a light rattling old petrol motor with a loose tin cover and one propeller, uneven but steady. Full level from the first instant, no fades, the last instant matches the first so that it repeats without a seam. Only the engine.
- airship_fire_loop.wav, 10 seconds, a loop: a whole airship hull burning in the air, a wide roaring fire with crackling canvas and small bursts of gas. Full level from the first instant, no fades, the last instant matches the first so that it repeats without a seam. Only the fire.

## The Breakers

Takes of one file must be clearly different from each other in rhythm, weight and debris, not the same recording again. These are the weapons and machines of the Breakers, crews of a scrapyard who take living machines apart: hydraulics, saws, torches, chains, iron on iron.
- torch.wav, 8 seconds: five separate short bursts of a big cutting torch into steel plate, one every 1.6 seconds. Each: a pop as the flame lights, a hard roaring jet with spitting molten metal, cut off sharply. About 0.6 seconds each. Close, dry.
- shears.wav, 10 seconds: four separate bites of a pair of large hydraulic shears through armour plate, one every 2.5 seconds. Each: a fast hydraulic push, steel screams and gives with a loud snap, the piece falls. About one second each. Close, dry.
- crusher.wav, 12 seconds: four separate bites of the iron jaws of a crushing machine as large as a tank, one every 3 seconds. Each: a massive clamp shuts with a boom, metal and pipes are crushed and burst, hydraulics let go. About one and a half seconds each. Close, frightening weight.
- slinger.wav, 12 seconds: four separate throws of a steam catapult that hurls scrap iron, one every 3 seconds. Each: a heavy arm swings with a steam blast and slams into its stop, chains rattle, a bundle of scrap flies off whirring. About one second each. Close, dry.
- grab.wav, 6 seconds: three separate grabs, a fast scrap rider snatches a load of brass bars from a cart, one every 2 seconds. Each: a hook catches, a chain jerks tight, brass bars clatter away. About 0.7 seconds each. Close, dry.
- crawler_loop.wav, 10 seconds, a loop: a rolling smelter as big as a house creeps along, slow iron tracks grinding on stone, a furnace roaring inside, molten metal bubbling. Full level from the first instant, no fades, the last instant matches the first so that it repeats without a seam.
- saw_loop.wav, 8 seconds, a loop: a big circular saw cuts steadily through the iron of a wreck, harsh grinding with a stream of sparks. Even, full level from the first instant, no fades, the last instant matches the first so that it repeats without a seam.
- seat_out.wav, 6 seconds: a whole district falls: far away one deep blast, then the power dies, a big generator runs down slowly and stops, relays drop one after the other, silence. No melody, no tone, no siren. Wide, distant.

## Airships and Breakers again

What the listening model could not tell for what it is, asked for once more:

- torch_b.wav, 8 seconds: five separate short bursts of a flame cutting torch, one every 1.6 seconds, each 0.6 seconds: a soft pop of ignition and a roaring gas flame with spitting sparks. Fire and gas, no metal clack, no motor, no grinder.
- airship_engine_hackers_b.wav, 10 seconds, a loop: a small old single-cylinder boat motor, putt-putt-putt at an easy idle about five beats a second, soft exhaust, a loose tin cover rattling quietly, a propeller whooshing round. Must not resemble gunfire. Full level from the first instant, no fades, the last instant matches the first so that it repeats without a seam.
- airship_engine_suits_b.wav, 10 seconds, a loop: heavy propeller engines of a huge old bomber airship passing slowly overhead, a deep beating drone, two engines slightly out of step so that the throb swells and falls. Full level from the first instant, no fades, the last instant matches the first so that it repeats without a seam. No turbine, no jet.
- bomb_drop_b.wav, 6 seconds: three separate falling bombs, one every 2 seconds, each exactly 0.6 seconds: only the whistle of a heavy iron bomb rushing down through the air, its pitch falling, stopping abruptly. No latch, no click, no impact, no toy slide whistle.
- crusher_b.wav, 12 seconds: four separate bites of the iron jaws of a scrapyard car crusher, one every 3 seconds. Each about one and a half seconds: a slow heavy crunch of a car body folding, thick sheet metal groaning and buckling, a deep final clamp. No electricity, no glass, no shot.
- airship_crash_b.wav, 18 seconds: two separate crashes of a huge burning airship into a city street, at 0 and at 9 seconds, each about seven seconds. Each: at once an enormous ground-shaking impact, two more slams at 0.5 and 0.86 seconds, one giant gas explosion, then a steel skeleton collapsing, bricks and glass raining down, crackling fire. Natural sounds only: no brass instruments, no chord, no note at the start.
