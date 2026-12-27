# What the sound model was asked

The files in `game/assets/audio/sfx/neon_brass_generated/` come from these recordings, made on 2026-12-23 and 2026-12-24 with OpenAI's sound model (the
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
of another. None of the
three arcs asked for here was taken for electricity; see "Electricity, and the workers".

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

What the listening model could not tell for what it is, asked for once more: (the falling bombs stayed a cartoon
whistle and are not used, a bomb is heard where it hits; the torch in the game is four pieces of `airship_fire_loop` over the pops of
`torch_b`)

- torch_b.wav, 8 seconds: five separate short bursts of a flame cutting torch, one every 1.6 seconds, each 0.6 seconds: a soft pop of ignition and a roaring gas flame with spitting sparks. Fire and gas, no metal clack, no motor, no grinder.
- airship_engine_hackers_b.wav, 10 seconds, a loop: a small old single-cylinder boat motor, putt-putt-putt at an easy idle about five beats a second, soft exhaust, a loose tin cover rattling quietly, a propeller whooshing round. Must not resemble gunfire. Full level from the first instant, no fades, the last instant matches the first so that it repeats without a seam.
- airship_engine_suits_b.wav, 10 seconds, a loop: heavy propeller engines of a huge old bomber airship passing slowly overhead, a deep beating drone, two engines slightly out of step so that the throb swells and falls. Full level from the first instant, no fades, the last instant matches the first so that it repeats without a seam. No turbine, no jet.
- bomb_drop_b.wav, 6 seconds: three separate falling bombs, one every 2 seconds, each exactly 0.6 seconds: only the whistle of a heavy iron bomb rushing down through the air, its pitch falling, stopping abruptly. No latch, no click, no impact, no toy slide whistle.
- crusher_b.wav, 12 seconds: four separate bites of the iron jaws of a scrapyard car crusher, one every 3 seconds. Each about one and a half seconds: a slow heavy crunch of a car body folding, thick sheet metal groaning and buckling, a deep final clamp. No electricity, no glass, no shot.
- airship_crash_b.wav, 18 seconds: two separate crashes of a huge burning airship into a city street, at 0 and at 9 seconds, each about seven seconds. Each: at once an enormous ground-shaking impact, two more slams at 0.5 and 0.86 seconds, one giant gas explosion, then a steel skeleton collapsing, bricks and glass raining down, crackling fire. Natural sounds only: no brass instruments, no chord, no note at the start.

## Electricity, and the workers

Asked for once more on 2026-12-24: an arc that is heard as electricity, and more takes for the rifles. The listener hears electricity in a
buzz and not in a crackle. Alone, `arc_zap` and `arc_buzz` are electric; in a fight they drowned. The arc gun is now the punch of `emp_b`
with one of them over it, and the mix makes room for it (`front`, docs/sound.md). More rifle takes (`gunfire_c`, `laser_d`) did not
help alone; giving each rifleman a place and a pitch of their own (`spread`) did, and some of the takes came in with it later. What is used: `gather`, `deposit`, `construction` and `construction_b` for the
workers, a dull blow of `gather_b` (its other pickaxes were taken for rifle shots), and one crackle of `arc_bolt`, which was taken for
splintering stone and is the crunch of a pickaxe.

A listener who hears one take alone must say at once what it is. The takes of one file must be clearly different recordings, as described take by take.

- arc_zap.wav, 12 seconds: four separate electric shocks from a huge high-voltage weapon, one every 3 seconds, each under one second. Everybody must think of electricity: a loud, low, harsh mains buzz like "bzzzzt", as when a high power line shorts out, with bright crackling sparks on top, cut off with a snap. Take one: one long steady buzz. Take two: two short buzzes. Take three: a stuttering buzz that breaks up. Take four: a buzz that ends in a bang.
- arc_short.wav, 12 seconds: four separate short circuits in a transformer station, one every 3 seconds, each about one second: a deep electric thud, then a violent humming and buzzing arc with flying sparks, dying in a few crackles. Different length and rhythm each time. Film-like, big, dangerous.
- arc_bolt.wav, 12 seconds: four separate strikes of an electric bolt between two metal poles ten metres apart, one every 3 seconds, each about 0.8 seconds: an ear-splitting whip crack, at once followed by fast crackling, fizzing electric discharge that jumps about. Different each time. No thunder, no gunshot, no steam, no fire.
- gunfire_c.wav, 12 seconds: seven separate single gunshots of a heavy large-bore military rifle outdoors in a stone street, one every 1.6 seconds, each under half a second, a full powder blast with weight. Take one: bright and very sharp. Take two: darker and heavier. Take three: with a clear slap from a wall on the left. Take four: a little farther away. Take five: very dry and hard. Take six: with a double echo. Take seven: short and barking.
- laser_d.wav, 12 seconds: seven separate single shots of a high-velocity coil rifle outdoors, one every 1.6 seconds, each under half a second, a hard supersonic crack with a punch below it and a trace of electric sizzle. Take one: very sharp. Take two: deeper. Take three: with a longer sizzle. Take four: farther away. Take five: dry and short. Take six: with a slap from a wall. Take seven: a heavier charge.

A listener who hears one take alone must say at once what it is. The takes of one file must be clearly different recordings, not the same again. This is hard manual work in a war, heard often, so nothing shrill or ringing.

- gather.wav, 10 seconds: six separate blows of a heavy pickaxe into rocky metal ore, one every 1.6 seconds, each about half a second: the pick bites with a dull crunch, a few stones and bits of ore break off and roll. Different strength and debris each time. Close, dry.
- deposit.wav, 8 seconds: four separate loads of rough ore tipped from a sack into an iron hopper, one every 2 seconds, each about 0.8 seconds: a rattling rush of heavy lumps on iron plate. Different amount each time. Close, dry.
- construction.wav, 12 seconds: five separate bits of heavy building work, one every 2.4 seconds, each about one second. First: two hard hammer blows on a hot rivet. Second: an iron beam is dropped into place with a boom. Third: a chain hoist rattles and stops. Fourth: a pneumatic riveter gives a short heavy burst, slow and dull so that it is not taken for a gun. Fifth: a big spanner tightens a bolt, a creak and a clank. Close, dry.

A listener who hears one take alone must say at once what it is. The takes of one file must be clearly different recordings, as described take by take.

- arc_buzz.wav, 14 seconds: six separate electric shocks from a huge high-voltage weapon, one every 2.3 seconds, each between 0.5 and 0.9 seconds. Everybody must think of electricity: a loud, harsh, low mains buzz, "bzzzzt", as when a high power line shorts out, the buzz clearly to be heard all through, with bright sparks on top, cut off with a snap. Never a hiss, never a flame, never a gun. Take one: one steady buzz. Take two: two short buzzes. Take three: three quick buzzes. Take four: a buzz that starts with a hard snap. Take five: a deep, slow, growling buzz. Take six: a short, very bright buzz.
- gather_b.wav, 12 seconds: six separate blows of a miner's pickaxe into rock, one every 2 seconds, each about half a second: the iron point bites into stone with a gritty crunch, then stones crumble and roll. Take one: a full blow. Take two: a glancing blow, stones skitter. Take three: a lump breaks off. Take four: a deep bite, gravel trickles. Take five: a light quick blow. Take six: a blow and one stone rolling away. No thump, no gunshot.
- construction_b.wav, 12 seconds: five separate bits of building work by hand, one every 2.4 seconds, each about one second, calm and slow, never a fast row of blows, so that nobody takes it for a gun. Take one: a blacksmith's hammer strikes iron twice, half a second apart. Take two: a heavy plank and an iron bar are laid down. Take three: a big spanner turns a bolt, it creaks and gives. Take four: a hand saw cuts wood, two strokes. Take five: a chain is pulled through a pulley, slowly.

## Signals

In place of a computer beep of five seconds for the Suits' sweep, which was the loudest sound in the game. The siren (`attack_alarm`) is not
used: the listener took it for an animal. The horn that sounds for a captured mast, and deeper for an attack, is a piece of
`airship_engine_suits_b` (last line of this page), played faster. The game's old steam whistle was heard as a cartoon by every listener.

A listener who hears one take alone must say at once what it is. The takes of one file must be clearly different recordings. These two are signals in a war at night in the rain: serious, heavy, mechanical; no beep, no computer, no bell, no melody.

- sweep.wav, 14 seconds: three separate sweeps of a huge old searchlight and listening station, one every 4.6 seconds, each about three seconds. Each: a heavy relay clunks, a big electric motor starts to turn an iron dish with a low growing hum, the hum swells once and sinks again as the dish passes, a last clunk. Deep and dark, in the distance.
- attack_alarm.wav, 9 seconds: three separate short bursts of a hand-cranked air-raid siren, one every 3 seconds, each about one and a half seconds: only the low growl as it winds up and falls away again, hoarse and mechanical, far away over roofs. It never reaches a high clean howl.

- airship_engine_suits_b.wav, 10 seconds, a loop: heavy propeller engines of a huge old bomber airship passing slowly overhead, a deep beating drone, two engines slightly out of step so that the throb swells and falls. Full level from the first instant, no fades, the last instant matches the first so that it repeats without a seam. No turbine, no jet.

## Rain

`game/assets/audio/ambience/neon_brass_generated/rain_soft.ogg`, 12 seconds asked for as a loop. It did not close (it began quieter than it ended), so
`make_loop.py <raw> <out> --lufs=-22` lays its end over its beginning and evens it out; 8.8 seconds are left.

- Seamless game ambience loop. Steady night rain patters on nearby slate roofs over the low, continuous rumble and soft steam hiss of a distant foundry. Fixed rooftop perspective. Already raining at full level on the first sample. Match the final instant to the opening in level, texture and space so the loop wraps invisibly. No fades, thunder, music or voices.
